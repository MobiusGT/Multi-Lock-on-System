import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Stage 2 Vision OCR and optional Stage 3.5 Translation / Idiom QA & Release Notes lifecycles.
extension AppModel {
    // MARK: - S-018 Stage 2 Vision OCR Lifecycle (with Rate-Limit Checkpointing & Clipped Re-Crop Safety Net)

    func startStage2Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil,
        mockRecropResponses: [String]? = nil,
        allowOverwriteImportedLines: Bool = false
    ) {
        if guardStageAgainstOverwritingImportedLines(
            stage: .stage2VisionOCR,
            jobUID: jobUID,
            allowOverwriteImportedLines: allowOverwriteImportedLines,
            proceed: { [weak self] in
                self?.startStage2Extraction(
                    for: jobUID,
                    forceRerun: forceRerun,
                    launchOverride: launchOverride,
                    mockBatchResponses: mockBatchResponses,
                    mockRecropResponses: mockRecropResponses,
                    allowOverwriteImportedLines: true
                )
            }
        ) {
            return
        }
        prepareStage(.stage2VisionOCR, jobUID: jobUID, forceRerun: forceRerun) { model, prepared in
            model.launchStage2(jobUID: jobUID, prepared: prepared,
                launchOverride: launchOverride, mockBatchResponses: mockBatchResponses, mockRecropResponses: mockRecropResponses)
        }
    }

    private func launchStage2(
        jobUID: UUID, prepared: StagePreparation, launchOverride: WorkerLaunchConfiguration?,
        mockBatchResponses: [String]?,
        mockRecropResponses: [String]?
    ) {
        guard let job = fetchJob(uid: jobUID) else { return }

        extractionErrorMessage = nil
        rateLimitStatusMessage = nil
        rateLimitPausedJobUID = nil
        isRateLimitWaiting = false
        workerSync.syncSourcesOnLaunch()

        let inputs = prepared.inputs
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)

        if let cachedOCR = prepared.ocr {
            applyStage2Outputs(cachedOCR, to: job, stage1Cues: prepared.stage1 ?? [])
            if !isBatchRunning { handlePostExtractionSongDetection(for: jobUID) }
            job.status = .completed
            job.activeStageSummary = "Reused Stage 2 cache (\(cachedOCR.count) cues)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        guard let stage1Cues = prepared.stage1, !stage1Cues.isEmpty else {
            extractionErrorMessage = Stage2RunnerError.missingStage1Cues.localizedDescription
            return
        }

        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            extractionErrorMessage = Stage2RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }
        launch.clearEndpointCredentials()

        let remoteServer = inputs.engines.stage2Engine == .remoteLAN
            ? engines.remoteServer(id: inputs.engines.stage2RemoteServerID)
            : nil
        func visionBaseURL(_ provider: Stage2VisionEngine, server: RemoteServerProfile?) -> String? {
            switch provider {
            case .remoteLAN: return server.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }
            case .openAICustomVision, .ollamaLlamaCpp:
                let custom = inputs.engines.stage2CustomBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                return custom.isEmpty ? nil : custom
            default: return nil
            }
        }
        let resolvedBaseURL = visionBaseURL(inputs.engines.stage2Engine, server: remoteServer)

        if mockBatchResponses == nil {
            do {
                let secrets = try Stage2Runner.secretEnvironment(
                    for: inputs.engines.stage2Engine,
                    model: inputs.engines.stage2Model,
                    baseURL: resolvedBaseURL,
                    remoteServer: remoteServer,
                    readSecret: { [weak self] account in
                        (try? self?.engines.secretStore.read(account: account)) ?? nil
                    },
                    readRemoteToken: { [weak self] server in
                        self?.engines.readRemoteServerToken(for: server)
                    }
                )
                try launch.setEndpointEnvironment(secrets, for: .primary)
            } catch {
                extractionErrorMessage = error.localizedDescription
                return
            }
        }

        // Optional fallback target when Gemini hits daily quota and user selected Fall Back to Local / LAN Model.
        var fallbackEngine: String? = nil
        var fallbackModel: String? = nil
        var fallbackBaseURL: String? = nil
        if inputs.engines.stage2Engine == .geminiAPI && inputs.engines.geminiDailyQuotaAction == .fallbackLocalOrLAN {
            if let lan = engines.remoteServer(id: inputs.engines.geminiFallbackRemoteServerID),
               lan.kind.supportsVisionAndLLM {
                fallbackEngine = Stage2VisionEngine.remoteLAN.rawValue
                fallbackModel = lan.discoveredModels.first ?? Stage2VisionEngine.remoteLAN.recommendedModels.first
                fallbackBaseURL = RemoteServerDiscovery.inferenceBaseURL(for: lan)
                do {
                    let env = try WorkerEndpointRole.fallback.remoteEnvironment(lan, token: engines.readRemoteServerToken(for: lan))
                    try launch.setEndpointEnvironment(env, for: .fallback)
                } catch {
                    extractionErrorMessage = error.localizedDescription
                    return
                }
            } else {
                fallbackEngine = Stage2VisionEngine.mlxVLM.rawValue
                fallbackModel = modelCache.localReference(modelCache.recommendedVisionModelID)
            }
        }

        // S-044: Resolve optional Stage 2 low-confidence escalation target URL and secret env vars.
        var escalationBaseURL: String? = nil
        if inputs.engines.enableStage2Escalation {
            let escProvider = inputs.engines.stage2EscalationProvider
            let server = escProvider == .remoteLAN
                ? engines.remoteServer(id: inputs.engines.stage2EscalationRemoteServerID) : nil
            escalationBaseURL = visionBaseURL(escProvider, server: server)
            if mockBatchResponses == nil {
                do {
                    let env = try Stage2Runner.secretEnvironment(
                        for: escProvider, model: inputs.engines.stage2EscalationModel,
                        baseURL: escalationBaseURL, role: .escalation, remoteServer: server,
                        readSecret: { try? self.engines.secretStore.read(account: $0) },
                        readRemoteToken: { self.engines.readRemoteServerToken(for: $0) }
                    )
                    try launch.setEndpointEnvironment(env, for: .escalation)
                } catch {
                    extractionErrorMessage = error.localizedDescription
                    return
                }
            }
        }

        let sttSegments = prepared.stt ?? []
        let request = Stage2RunRequest(
            jobUID: job.uid,
            presetUID: resolvedPreset(for: job)?.uid,
            videoPath: job.inputSourceKind.isBitmapSubtitle ? "" : job.sourcePath,
            codedWidth: max(2, job.videoWidth),
            codedHeight: max(2, job.videoHeight),
            sampleAspectRatio: job.sampleAspectRatio,
            durationSeconds: job.durationSeconds,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath,
            stage1Cues: stage1Cues,
            sttSegments: sttSegments,
            preset: inputs.preset,
            engines: modelCache.executionConfiguration(inputs.engines, language: inputs.preset.sourceLanguage),
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: fallbackEngine,
            fallbackModel: fallbackModel,
            fallbackBaseURL: fallbackBaseURL,
            escalationBaseURL: escalationBaseURL,
            launchConfiguration: launch,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage2Fingerprint: fingerprints.stage2,
            isBitmapInput: job.inputSourceKind.isBitmapSubtitle,
            mockBatchResponses: mockBatchResponses,
            mockRecropResponses: mockRecropResponses
        )

        extractionRunToken &+= 1
        let token = extractionRunToken
        extractionJobUID = jobUID
        isExtracting = true
        activeRunningStage = .stage2VisionOCR
        activityCenter.extraction?.report("Preparing Stage 2 Vision OCR…")
        capturePipeline.beginStage(.stage2VisionOCR, jobUID: jobUID)
        activityCenter.extraction?.report(fraction: capturePipeline.stageFraction, estimate: false)
        job.status = .extracting
        job.activeStageSummary = "Running Stage 2 Vision OCR…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = workerProcessBox
        let progressHandler: @Sendable (Stage2ProgressUpdate) -> Void = { [weak self] update in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.extractionRunToken == token, self.isExtracting else { return }
                self.reportExtraction(update.message, fraction: update.fraction, completion: update.completion)
                if let rows = update.completion?.cues, !rows.isEmpty {
                    self.applyOCRCheckpoint(rows, jobUID: jobUID)
                }
                // Switch Dock icon back to standby during prolonged rate-limit waits.
                let longWait = update.isRateLimited && ((update.retryAfterSeconds ?? 0) >= 10 || update.quotaScope == "daily")
                if self.isRateLimitWaiting != longWait {
                    self.isRateLimitWaiting = longWait
                    self.activityCenter.extraction?.wait(longWait ? update.message : nil)
                }
            }
        }

        let credentialRevision = engines.credentialRevision
        extractionTask = Task { [weak self] in
            guard !Task.isCancelled, self?.extractionRunToken == token else { return }
            do {
                let detached = Task.detached(executorPreference: MediaScanExecutor.shared, priority: .userInitiated) {
                    let result = try await Stage2Runner.keepingWiredLimit(
                        request: request,
                        processBox: processBox,
                        onProgress: progressHandler
                    )
                    let cache = StageCacheManager(rootDirectory: request.cacheRootDirectory)
                    let crops = cache.stage1CropsDirectory(for: jobUID)
                    var safeNames = Set<String>()
                    for item in result.updatedStage1Cues ?? [] {
                        try Task.checkCancellation()
                        if let name = item.cropFilename, CropPathResolver.resolve(cropsDir: crops, filename: name) != nil {
                            safeNames.insert(name)
                        }
                    }
                    return (result, safeNames)
                }
                let (outcome, safeNames) = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateTreeAndClear()
                }
                guard let self, self.extractionRunToken == token else { return }
                self.finishStage2Extraction(
                    jobUID: jobUID, outcome: outcome, error: nil, safeNames: safeNames, stage1Cues: stage1Cues
                )
            } catch is CancellationError {
                guard let self, self.extractionRunToken == token else { return }
                self.finishStage2Extraction(
                    jobUID: jobUID,
                    outcome: Stage2RunOutcome(
                        cues: [],
                        updatedStage1Cues: nil,
                        sheetPaths: [],
                        batchesProcessed: 0,
                        totalBatches: 0,
                        retriesUsed: 0,
                        recroppedCueCount: 0,
                        confirmedProbeCount: 0,
                        discardedProbeCount: 0,
                        memoryReleased: true,
                        pausedRateLimited: false,
                        retryAfterSeconds: nil,
                        quotaScope: nil,
                        usedCache: false,
                        wasCancelled: true
                    ),
                    error: nil
                )
            } catch {
                guard let self, self.extractionRunToken == token else { return }
                self.engines.recordAuthenticationFailure(error, stage: .stage2VisionOCR,
                                                         config: inputs.engines, revision: credentialRevision)
                self.finishStage2Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    private func finishStage2Extraction(
        jobUID: UUID,
        outcome: Stage2RunOutcome?,
        error: Error?,
        safeNames: Set<String> = [],
        stage1Cues: [CachedStage1Cue] = []
    ) {
        extractionTask = nil
        extractionJobUID = nil
        isRateLimitWaiting = false
        isExtracting = false
        activeRunningStage = nil
        defer { endExtractionActivity() }

        guard let job = fetchJob(uid: jobUID) else {
            cacheRevision &+= 1
            return
        }

        if let error {
            capturePipeline.finishStage(.stage2VisionOCR, jobUID: jobUID, succeeded: false, failed: true, clearPendingPause: !isBatchRunning)
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 2 failed"
        } else if let outcome {
            if outcome.wasCancelled {
                capturePipeline.finishStage(.stage2VisionOCR, jobUID: jobUID, succeeded: false, failed: false, clearPendingPause: !isBatchRunning)
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else if outcome.pausedRateLimited {
                capturePipeline.finishStage(.stage2VisionOCR, jobUID: jobUID, succeeded: false, failed: false, clearPendingPause: !isBatchRunning)
                if !outcome.cues.isEmpty {
                    applyStage2Outputs(outcome.cues, to: job, stage1Cues: stage1Cues)
                }
                job.status = .pausedRateLimited
                let savedMsg = "Paused after \(outcome.batchesProcessed) / \(outcome.totalBatches) sheets (saved on disk). Resume whenever quota resets."
                job.activeStageSummary = "Paused (Rate Limited — \(outcome.batchesProcessed)/\(outcome.totalBatches) sheets)"
                rateLimitStatusMessage = savedMsg
                rateLimitPausedJobUID = job.uid
                rateLimitPausedStage = .stage2VisionOCR
                if !isBatchRunning {
                    NotificationService.shared.notifyRateLimitPaused(jobTitle: job.title, detail: savedMsg)
                }
            } else {
                capturePipeline.finishStage(.stage2VisionOCR, jobUID: jobUID, succeeded: true, failed: false, clearPendingPause: !isBatchRunning)
                if let updatedStage1 = outcome.updatedStage1Cues {
                    syncUpdatedRecrops(updatedStage1, for: job, safeNames: safeNames)
                }
                let tidied = applyStage2Outputs(outcome.cues, to: job, stage1Cues: stage1Cues)
                var remainingStale = job.staleStages
                remainingStale.remove(.stage2VisionOCR)
                job.staleStages = remainingStale
                job.status = .completed
                let typesetCount = outcome.cues.filter(\.isTypeset).count
                let escalatedCount = outcome.cues.filter(\.wasEscalated).count
                var details = ["\(outcome.cues.count) cues"]
                if typesetCount > 0 { details.append("\(typesetCount) typeset") }
                if tidied.noise > 0 { details.append("\(tidied.noise) noise") }
                if tidied.combined > 0 { details.append("\(tidied.combined) repeats combined") }
                if outcome.recroppedCueCount > 0 { details.append("\(outcome.recroppedCueCount) re-cropped") }
                if escalatedCount > 0 { details.append("\(escalatedCount) escalated") }
                if outcome.confirmedProbeCount > 0 { details.append("\(outcome.confirmedProbeCount) missed recovered") }
                job.activeStageSummary = "Stage 2 complete (\(details.joined(separator: ", ")))"
            }
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()
        if !isBatchRunning, job.status == .completed { handlePostExtractionSongDetection(for: jobUID) }
    }

    /// Publish only the rows in this checkpoint. Coalescing, classification
    /// and cleanup need the complete stage and must not run per crop.
    func applyOCRCheckpoint(_ rows: [CachedStage2Cue], jobUID: UUID) {
        for row in rows {
            guard let uid = UUID(uuidString: row.id), let cue = fetchCue(uid: uid), cue.jobUID == jobUID else { continue }
            let hasText = !SubtitleNoiseFilter.isNoise(row.text)
            cue.engineBText = hasText ? row.text : ""
            cue.stage2Confidence = row.confidence
            cue.visionDraft = false
            // The doubts were about the draft. The whole stage is checked at its end.
            cue.setTextFindings([])
            if hasText, !cue.keepsSongText, !cue.shouldSuppressLowTextConfidenceComment, cue.cueLocks.canMutateText {
                cue.editedText = row.text
            }
        }
    }

    func syncUpdatedRecrops(_ updatedStage1: [CachedStage1Cue], for job: ExtractionJob, safeNames: Set<String>) {
        let cues = fetchCues(for: job.uid)
        let byID = Dictionary(cues.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        // A combined cue still covers the ones it took in.
        var seen = Set(Self.absorbedCues(updatedStage1, in: cues).values.joined().map(\.id))
        for item in updatedStage1 where seen.insert(item.id).inserted {
            let safeName = item.cropFilename.flatMap { safeNames.contains($0) ? $0 : nil }
            if let cue = byID[item.id] {
                cue.index = item.index
                if let filename = safeName {
                    cue.cropFilename = filename
                }
                if let rect = item.effectiveCropRect {
                    cue.effectiveCropRect = rect
                }
                cue.wasAutoExpanded = item.wasAutoExpanded
                cue.isMissingLineProbe = item.isMissingLineProbe
            } else {
                // Newly confirmed S-020 Missing-Line Probe cue — insert into SwiftData so applyStage2Outputs populates it.
                let newCue = SubtitleCue(
                    uid: item.id,
                    jobUID: job.uid,
                    index: item.index,
                    startMs: item.startMs,
                    endMs: item.endMs,
                    zoneRaw: item.zone.rawValue,
                    engineAText: item.rawText,
                    engineBText: "",
                    editedText: item.rawText,
                    isMissingLineProbe: item.isMissingLineProbe,
                    cropFilename: safeName ?? "",
                    effectiveCropRect: item.effectiveCropRect,
                    wasAutoExpanded: item.wasAutoExpanded
                )
                container.mainContext.insert(newCue)
            }
        }
        job.cueCount = seen.count
    }

    /// Stage 1 cues that are gone because another cue took them in, by the cue that covers them now.
    private static func absorbedCues(_ stage1Cues: [CachedStage1Cue], in cues: [SubtitleCue]) -> [UUID: [CachedStage1Cue]] {
        let present = Set(cues.map(\.uid))
        let originalEnds = Dictionary(stage1Cues.map { ($0.id, $0.endMs) }, uniquingKeysWith: { first, _ in first })
        var absorbed: [UUID: [CachedStage1Cue]] = [:]
        for item in stage1Cues where !present.contains(item.id) && !item.isTypeset && !item.isTypesetSweepProbe {
            let middle = (item.startMs + item.endMs) / 2
            let owner = cues.first { cue in
                cue.zoneRaw == item.zone.rawValue && !cue.isSign && cue.startMs <= middle && middle < cue.endMs
                    && originalEnds[cue.uid].map { $0 <= middle } == true
            }
            if let owner { absorbed[owner.uid, default: []].append(item) }
        }
        return absorbed
    }

    /// Copies Stage 2 results into the cues, marks phantom cues and the noise of the show as noise and combines cues that repeat one line.
    /// `stage1Cues` tells which cues an earlier run combined, so their text is not lost.
    @discardableResult
    func applyStage2Outputs(
        _ outputs: [CachedStage2Cue], to job: ExtractionJob, stage1Cues: [CachedStage1Cue] = []
    ) -> (noise: Int, combined: Int) {
        let cues = fetchCues(for: job.uid)
        let byID = Dictionary(cues.map { ($0.uid.uuidString, $0) }, uniquingKeysWith: { first, _ in first })
        let outputsByID = Dictionary(outputs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let stage1ByID = Dictionary(stage1Cues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let absorbed = Self.absorbedCues(stage1Cues, in: cues)
        let seasonFixes = seasonOCRFixes(for: job)

        var noise = 0
        var seen = Set<String>()
        for item in outputs where seen.insert(item.id).inserted {
            guard let cue = byID[item.id] else { continue }
            var output = item
            if let parts = absorbed[cue.uid], let own = stage1ByID[cue.uid] {
                let readings = ([own] + parts).compactMap { part in
                    outputsByID[part.id.uuidString].map {
                        CoalescingCue(id: part.id, startMs: part.startMs, endMs: part.endMs, text: $0.text, confidence: $0.confidence)
                    }
                }
                if let combination = CueCoalescingEngine.combine(readings),
                   let source = outputsByID[combination.sourceIDs[0].uuidString] {
                    output = source
                    output.text = combination.text
                }
            }
            let foundNoText = SubtitleNoiseFilter.isNoise(output.text)
            cue.visionDraft = false
            cue.engineBText = foundNoText ? "" : output.text
            if cue.keepsSongText { continue }
            // A text lock keeps the reviewed line. The fresh OCR stays available as engine evidence.
            if cue.cueLocks.canMutateText, !cue.shouldSuppressLowTextConfidenceComment {
                if !foundNoText {
                    cue.editedText = output.text
                } else if !cue.userModifiedText {
                    cue.editedText = cue.engineAText
                }
            }
            let isKept = !cue.isNoise && cue.noiseReason == SubtitleCue.keptNoiseReason
            cue.isItalic = output.italic
            cue.isDualSpeaker = output.isDualSpeaker
            cue.secondaryText = OCRCorrectionMemoryEngine.corrected(output.secondaryText ?? "", rules: seasonFixes)
            // An empty image confirms that a stray letter was never a subtitle. Real words that only Stage 1 read
            // stay visible and get a flag.
            cue.isNoise = output.isSourceHardsubOrNoise
                || (foundNoText && cue.isUntouched && SubtitleNoiseFilter.isDoubtful(cue.engineAText))
            let reason = output.noiseReason ?? ""
            cue.noiseReason = foundNoText && (!output.isSourceHardsubOrNoise || reason.isEmpty) ? SubtitleCue.noTextReason : reason
            // A line that somebody restored stays out of the show's noise.
            if isKept, !cue.isNoise { cue.noiseReason = SubtitleCue.keptNoiseReason }
            if cue.isNoise { noise += 1 }
            cue.isTextClipped = output.isTextClipped
            // A sign found outside the Crop Zones stays a sign, or it would lose its place on the picture.
            cue.isTypeset = output.isTypeset || cue.isTypesetSweepProbe
            cue.typesetCategory = output.typesetCategory ?? ""
            cue.textColorHex = output.textColorHex ?? ""
            cue.stage2Confidence = output.confidence
            cue.wasEscalated = output.wasEscalated
            cue.escalatedByModel = output.escalatedByModel
        }

        noise += suppressShowNoise(in: job)
        let combined = combineRepeatedCues(for: job)
        // S-023: Run deterministic Subtitle Edit-style cleanup and multi-signal cross-check.
        runStage3Cleanup(for: job.uid)
        return (noise, combined)
    }

    /// Fixes saved for the whole season from Find & Replace. They correct the text of a cue. Its raw readings stay.
    private func seasonOCRFixes(for job: ExtractionJob) -> [OCRCorrectionRule] {
        guard let preset = resolvedPreset(for: job) else { return [] }
        return OCRCorrectionMemoryEngine.automaticRules(
            in: preset.ocrCorrectionMemory, activeScope: activeOCRCorrectionScope(for: job, preset: preset)
        )
    }

    /// Runs S-023 deterministic OCR cleanup and multi-signal A/B cross-checking across all cues belonging to
    /// `jobUID` using the job's Show Preset timing rules & Show Glossary.
    ///
    /// `polishesTiming` stretches short cues and closes small gaps. That moves cues off the frames where the
    /// subtitle appears and disappears, so only the **Run Cleanup** button asks for it.
    func runStage3Cleanup(for jobUID: UUID, checkUnknownTerms: Bool = true, polishesTiming: Bool = false) {
        guard let job = fetchJob(uid: jobUID) else { return }
        let preset = resolvedPreset(for: job)
        let rules = preset?.timingRules ?? .default
        let glossary = preset?.glossaryEntries ?? []
        let seasonFixes = seasonOCRFixes(for: job)

        let cues = fetchCues(for: jobUID)
            .sorted { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return lhs.index < rhs.index
            }
        guard !cues.isEmpty else { return }

        let run = activityCenter.batch[jobUID] ?? activity("Stage 3 Cleanup", page: .captureQueue, jobUID: jobUID)
        run.beginStep("Stage 3 Cleanup", step: "Checking cues…")
        defer { if activityCenter.batch[jobUID] == nil { run.finish() } }

        // 1. Polish cue timings per zone (min display time, micro-gap snap, overlap resolution).
        let windows = cues.map { cue in
            TimingCueWindow(
                id: cue.uid,
                zone: ZoneKind(rawValue: cue.zoneRaw) ?? .bottom,
                startMs: cue.startMs,
                endMs: cue.endMs,
                isNoise: cue.isNoise || cue.isSign
            )
        }
        let polished = polishesTiming ? SubtitleCleanupEngine.polishTimings(windows, rules: rules) : []
        let polishedByID = Dictionary(polished.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // 2. Clean text & run multi-signal A/B cross-check using macOS NSSpellChecker + the names of the Show Preset.
        let lines = cues.filter { !$0.isNoise && !$0.song.isKaraoke }.map(\.editedText)
        let wordValidator = checkUnknownTerms ? knownWordCheck(for: jobUID, lines: lines) : nil

        // 18e: garbled names are corrected first, so that they raise no flag. Two valid spellings of a name wait for a person.
        let names = preset.map(nameResolver) ?? GlossaryRomanizationResolver(vocabulary: SpellingVocabulary())
        let isWord = names.isEmpty && glossary.isEmpty ? { _ in true } : dictionaryCheck(for: lines)
        func named(_ text: String) -> String { names.corrected(text, isKnownWord: isWord) ?? text }
        var nameFixes: [NameFix] = []

        var skippedLocked = 0
        for (idx, cue) in cues.enumerated() {
            cue.index = idx + 1
            let locks = cue.cueLocks
            var blocked = false
            if let window = polishedByID[cue.uid] {
                // Check the final pair so a locked boundary never leaves an inverted cue.
                let start = locks.canMutateStart ? window.startMs : cue.startMs
                let end = locks.canMutateEnd ? window.endMs : cue.endMs
                blocked = window.startMs != start || window.endMs != end
                if start < end, start != cue.startMs || end != cue.endMs {
                    cue.startMs = start
                    cue.endMs = end
                }
            }

            var input = CueClassificationInput(
                engineAText: OCRCorrectionMemoryEngine.corrected(cue.engineAText, rules: seasonFixes),
                engineBText: OCRCorrectionMemoryEngine.corrected(
                    cue.engineBText.isEmpty ? cue.editedText : cue.engineBText, rules: seasonFixes
                ),
                stage2Confidence: cue.stage2Confidence,
                isMissingLineProbe: cue.isMissingLineProbe,
                isDualSpeaker: cue.isDualSpeaker,
                isNoise: cue.isNoise,
                isTypeset: cue.isTypeset,
                isTypesetSweepProbe: cue.isTypesetSweepProbe,
                isTextClipped: cue.isTextClipped,
                sttEnglish: cue.sttEnglish,
                qaSuggestion: cue.qaSuggestion
            )
            input.stage2FoundNoText = cue.noiseReason == SubtitleCue.noTextReason
            if cue.keepsSongText {
                if blocked { skippedLocked += 1 }
                continue
            }
            func classified(_ input: CueClassificationInput) -> CueClassificationResult {
                SubtitleCleanupEngine.classifyCue(
                    input, rules: rules, glossary: glossary, isKnownWord: cue.song.isKaraoke ? nil : wordValidator,
                    isDictionaryWord: isWord
                )
            }
            let asRead = input
            if !cue.isNoise, !cue.isSign, !cue.song.isKaraoke {
                (input.engineAText, input.engineBText) = (named(input.engineAText), named(input.engineBText))
                let secondary = named(cue.secondaryText)
                if locks.canMutateText, secondary != cue.secondaryText {
                    nameFixes.append(NameFix(cueID: cue.uid, isSecondary: true, old: cue.secondaryText, new: secondary))
                    cue.secondaryText = secondary
                }
            }
            let classification = classified(input)
            if locks.canMutateText, cue.editedText != classification.cleanedText,
               input.engineAText != asRead.engineAText || input.engineBText != asRead.engineBText {
                let old = classified(asRead).cleanedText
                if old != classification.cleanedText {
                    nameFixes.append(NameFix(cueID: cue.uid, isSecondary: false, old: old, new: classification.cleanedText))
                }
            }
            if locks.canMutateText, !cue.shouldSuppressLowTextConfidenceComment {
                cue.editedText = classification.cleanedText
            } else if cue.editedText != classification.cleanedText {
                blocked = true
            }
            if blocked { skippedLocked += 1 }
            cue.flagReasonsRaw = classification.reasons.map(\.rawValue).joined(separator: "|")
            cue.isVerified = classification.isVerified
            if !job.enableStage2VLM, !job.inputSourceKind.isBitmapSubtitle { cue.flagLowVisionConfidence() }
        }
        lastBatchSkippedLockedCount = skippedLocked
        checkOCRText(for: jobUID)

        job.cueCount = cues.count
        job.flaggedCount = cues.filter(\.isFlagged).count
        try? container.mainContext.save()
        registerNameFixes(nameFixes, undoManager: mainUndoManager)
    }

    // MARK: - S-022 Optional Stage 3.5 Translation / Idiom QA & Release Notes

    func startStage35Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        prepareStage(.stage35TranslationQA, jobUID: jobUID, forceRerun: forceRerun) { model, prepared in
            model.launchStage35(jobUID: jobUID, prepared: prepared,
                launchOverride: launchOverride, mockBatchResponses: mockBatchResponses)
        }
    }

    private func launchStage35(
        jobUID: UUID, prepared: StagePreparation, launchOverride: WorkerLaunchConfiguration?,
        mockBatchResponses: [String]?
    ) {
        guard let job = fetchJob(uid: jobUID) else { return }

        extractionErrorMessage = nil
        rateLimitStatusMessage = nil
        if rateLimitPausedJobUID == jobUID {
            rateLimitPausedJobUID = nil
        }

        if !job.enableAudioCrossCheck || prepared.audioPath == nil {
            job.activeStageSummary = "Skipped Stage 3.5 QA (Standalone Bitmap)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        let inputs = prepared.inputs
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)

        if let cachedQA = prepared.qa {
            applyStage35QASuggestions(cachedQA, to: job, preserveVerified: inputs.engines.stage35Engine == .appleFoundationModels)
            job.status = .completed
            job.activeStageSummary = "Reused Stage 3.5 QA cache (\(cachedQA.count) advisory notes)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        let jobCues = fetchCues(for: jobUID).filter { !$0.isNoise }
            .sorted { $0.index < $1.index }
        guard !jobCues.isEmpty else {
            extractionErrorMessage = Stage35RunnerError.missingCues.localizedDescription
            return
        }

        let native = inputs.engines.usesAppleEngine(for: .stage35TranslationQA)
        var launch = stageWorkerLaunch(native: native, override: launchOverride)
        guard native || launch != nil else {
            extractionErrorMessage = Stage35RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }

        let remoteServer = inputs.engines.stage35Engine == .remoteLAN
            ? engines.remoteServer(id: inputs.engines.stage35RemoteServerID)
            : nil
        let resolvedBaseURL: String? = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        if !native && mockBatchResponses == nil {
            do {
                let secrets = try Stage35Runner.secretEnvironment(
                    for: inputs.engines.stage35Engine,
                    remoteServer: remoteServer,
                    readSecret: { [weak self] account in
                        (try? self?.engines.secretStore.read(account: account)) ?? nil
                    },
                    readRemoteToken: { [weak self] server in
                        self?.engines.readRemoteServerToken(for: server)
                    }
                )
                try launch?.setEndpointEnvironment(secrets, for: .primary)
            } catch {
                extractionErrorMessage = error.localizedDescription
                return
            }
        }

        var fallbackEngine: String? = nil
        var fallbackModel: String? = nil
        var fallbackBaseURL: String? = nil
        if inputs.engines.stage35Engine == .geminiAPI && inputs.engines.geminiDailyQuotaAction == .fallbackLocalOrLAN {
            if let lan = engines.remoteServer(id: inputs.engines.geminiFallbackRemoteServerID),
               lan.kind.supportsVisionAndLLM {
                fallbackEngine = Stage35QAEngine.remoteLAN.rawValue
                fallbackModel = lan.discoveredModels.first ?? Stage35QAEngine.remoteLAN.recommendedModels.first
                fallbackBaseURL = RemoteServerDiscovery.inferenceBaseURL(for: lan)
                do {
                    let env = try WorkerEndpointRole.fallback.remoteEnvironment(lan, token: engines.readRemoteServerToken(for: lan))
                    try launch?.setEndpointEnvironment(env, for: .fallback)
                } catch {
                    extractionErrorMessage = error.localizedDescription
                    return
                }
            } else {
                fallbackEngine = Stage35QAEngine.localLLM.rawValue
                fallbackModel = modelCache.localReference(modelCache.recommendedLocalLLMModelID)
            }
        }

        let qaInputs = jobCues.map { cue in
            let speaker = cue.sttSpeakerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            return WorkerQACueInput(
                id: cue.uid.uuidString,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                ocrText: cue.editedText.isEmpty ? (cue.engineBText.isEmpty ? cue.engineAText : cue.engineBText) : cue.editedText,
                sttOriginal: cue.sttOriginal,
                sttRomanized: cue.sttRomanized,
                sttEnglish: cue.sttEnglish,
                speakerLabel: speaker.isEmpty ? nil : speaker
            )
        }

        let request = Stage35RunRequest(
            jobUID: job.uid,
            cues: qaInputs,
            preset: inputs.preset,
            engines: modelCache.executionConfiguration(inputs.engines, language: inputs.preset.sourceLanguage),
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: fallbackEngine,
            fallbackModel: fallbackModel,
            fallbackBaseURL: fallbackBaseURL,
            launchConfiguration: launch,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage35Fingerprint: fingerprints.stage35,
            mockBatchResponses: mockBatchResponses
        )

        extractionRunToken &+= 1
        let token = extractionRunToken
        extractionJobUID = jobUID
        isExtracting = true
        activeRunningStage = .stage35TranslationQA
        activityCenter.extraction?.report("Preparing Stage 3.5 Translation QA…")
        let checkpoint = capturePipeline.appleCheckpoint(.stage35TranslationQA, jobUID: jobUID, fingerprint: fingerprints.stage35)
        capturePipeline.beginStage(.stage35TranslationQA, jobUID: jobUID)
        activityCenter.extraction?.report(fraction: capturePipeline.stageFraction, estimate: false)
        job.status = .extracting
        job.activeStageSummary = "Running Stage 3.5 Translation QA…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = workerProcessBox
        let progressHandler: @Sendable (Stage35ProgressUpdate) -> Void = { [weak self] update in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.extractionRunToken == token, self.isExtracting else { return }
                self.reportExtraction(update.message, fraction: update.fraction, completion: update.completion)
                let longWait = update.isRateLimited && ((update.retryAfterSeconds ?? 0) >= 10 || update.quotaScope == "daily")
                if self.isRateLimitWaiting != longWait {
                    self.isRateLimitWaiting = longWait
                    self.activityCenter.extraction?.wait(longWait ? update.message : nil)
                }
            }
        }

        let credentialRevision = engines.credentialRevision
        extractionTask = Task { [weak self] in
            guard !Task.isCancelled, self?.extractionRunToken == token else { return }
            do {
                let detached = Task.detached(priority: .userInitiated) {
                    try await Stage35Runner.run(
                        request: request,
                        processBox: processBox, checkpoint: checkpoint,
                        onProgress: progressHandler
                    )
                }
                let outcome = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateTreeAndClear()
                }
                guard let self, self.extractionRunToken == token else { return }
                self.finishStage35Extraction(jobUID: jobUID, outcome: outcome, error: nil, preserveVerified: native)
            } catch is CancellationError {
                guard let self, self.extractionRunToken == token else { return }
                self.finishStage35Extraction(
                    jobUID: jobUID,
                    outcome: Stage35RunOutcome(
                        suggestions: [],
                        batchesProcessed: 0,
                        totalBatches: 0,
                        memoryReleased: true,
                        pausedRateLimited: false,
                        retryAfterSeconds: nil,
                        quotaScope: nil,
                        usedCache: false,
                        wasCancelled: true
                    ),
                    error: nil
                )
            } catch {
                guard let self, self.extractionRunToken == token else { return }
                self.engines.recordAuthenticationFailure(error, stage: .stage35TranslationQA,
                                                         config: inputs.engines, revision: credentialRevision)
                self.finishStage35Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    private func finishStage35Extraction(
        jobUID: UUID,
        outcome: Stage35RunOutcome?,
        error: Error?,
        preserveVerified: Bool = false
    ) {
        extractionTask = nil
        extractionJobUID = nil
        isRateLimitWaiting = false
        isExtracting = false
        activeRunningStage = nil
        defer { endExtractionActivity() }

        guard let job = fetchJob(uid: jobUID) else {
            cacheRevision &+= 1
            return
        }

        if let error {
            capturePipeline.finishStage(.stage35TranslationQA, jobUID: jobUID, succeeded: false, failed: true, clearPendingPause: !isBatchRunning)
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 3.5 QA failed"
        } else if let outcome {
            if outcome.wasCancelled {
                capturePipeline.finishStage(.stage35TranslationQA, jobUID: jobUID, succeeded: false, failed: false, clearPendingPause: !isBatchRunning)
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else if outcome.pausedRateLimited {
                capturePipeline.finishStage(.stage35TranslationQA, jobUID: jobUID, succeeded: false, failed: false, clearPendingPause: !isBatchRunning)
                if !outcome.suggestions.isEmpty {
                    applyStage35QASuggestions(outcome.suggestions, to: job, preserveVerified: preserveVerified)
                }
                job.status = .pausedRateLimited
                let savedMsg = "Paused after \(outcome.batchesProcessed) / \(outcome.totalBatches) QA batches (saved on disk). Resume whenever quota resets."
                job.activeStageSummary = "Paused (Rate Limited — \(outcome.batchesProcessed)/\(outcome.totalBatches) batches)"
                rateLimitStatusMessage = savedMsg
                rateLimitPausedJobUID = job.uid
                rateLimitPausedStage = .stage35TranslationQA
            } else {
                capturePipeline.finishStage(.stage35TranslationQA, jobUID: jobUID, succeeded: true, failed: false, clearPendingPause: !isBatchRunning)
                applyStage35QASuggestions(outcome.suggestions, to: job, preserveVerified: preserveVerified)
                var remainingStale = job.staleStages
                remainingStale.remove(.stage35TranslationQA)
                job.staleStages = remainingStale
                job.status = .completed
                job.activeStageSummary = "Stage 3.5 QA complete (\(outcome.suggestions.count) advisory notes)"
            }
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()
    }

    /// Applies advisory-only Stage 3.5 Translation QA suggestions to cues.
    /// STRICT INVARIANT: NEVER mutates `cue.editedText` — only writes advisory QA fields marked as AI-generated.
    func applyStage35QASuggestions(_ suggestions: [CachedStage35QASuggestion], to job: ExtractionJob, preserveVerified: Bool) {
        let cues = fetchCues(for: job.uid)
        let byCueID = Dictionary(suggestions.map { ($0.cueID, $0) }, uniquingKeysWith: { first, _ in first })

        for cue in cues where !preserveVerified || !cue.isVerified {
            if let suggestion = byCueID[cue.uid.uuidString] {
                cue.qaFlagReason = suggestion.rationale
                cue.qaSuggestion = suggestion.suggestedRevision
                cue.qaSuggestionIsAI = suggestion.isAIGenerated
                cue.qaNote = "AI QA Suggestion: \(suggestion.suggestedRevision) — \(suggestion.rationale)"
                var reasons = cue.flagReasons.filter { $0 != "Translation QA" }
                reasons.append("Translation QA")
                cue.flagReasonsRaw = reasons.joined(separator: "|")
                cue.isVerified = false
            } else {
                cue.qaFlagReason = ""
                cue.qaSuggestion = ""
                cue.qaSuggestionIsAI = false
                cue.qaNote = ""
                let reasons = cue.flagReasons.filter { $0 != "Translation QA" }
                cue.flagReasonsRaw = reasons.joined(separator: "|")
            }
        }
        job.flaggedCount = cues.filter(\.isFlagged).count
        try? container.mainContext.save()
    }

    func renderReleaseNotesMarkdown(for jobUID: UUID) -> String {
        guard let job = fetchJob(uid: jobUID) else { return "" }
        let preset = resolvedPreset(for: job)
        return ReleaseNotesBuilder.renderMarkdown(
            jobTitle: job.title,
            presetName: preset?.name ?? job.presetName,
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            revisions: job.translationRevisions
        )
    }
}
