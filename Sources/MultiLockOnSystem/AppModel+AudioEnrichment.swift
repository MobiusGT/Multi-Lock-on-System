import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Stage 1.5 Audio Speech-to-Text and Stage 2.5 STT Romanization / Translation Enrichment lifecycles.
extension AppModel {
    func stageWorkerLaunch(native: Bool, override: WorkerLaunchConfiguration?) -> WorkerLaunchConfiguration? {
        guard !native else { return nil }
        if override == nil { workerSync.syncSourcesOnLaunch() }
        var launch = override ?? workerSync.makeLaunchConfiguration(uvPath: dependencies.probes[.uv]?.executablePath)
        launch?.clearEndpointCredentials()
        return launch
    }

    /// The cues that Stage 1.5 transcribes: all but noise, with the times they have now.
    func transcriptCueSpans(for jobUID: UUID) -> [WorkerSubtitleCueSpan] { transcriptCueSpans(of: fetchCues(for: jobUID)) }

    func transcriptCueSpans(of cues: [SubtitleCue]) -> [WorkerSubtitleCueSpan] {
        cues.filter { !$0.isNoise && $0.endMs > $0.startMs }.map {
            WorkerSubtitleCueSpan(
                cueID: $0.uid.uuidString, startMs: $0.startMs, endMs: $0.endMs,
                isMusic: ($0.song.section != .none || $0.song.isKaraoke) ? true : nil
            )
        }
    }

    // MARK: - S-019 Stage 1.5 Audio STT Lifecycle

    func startStage15Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockChunkResponses: [String]? = nil
    ) {
        prepareStage(.stage15AudioSTT, jobUID: jobUID, forceRerun: forceRerun) { model, prepared in
            model.launchStage15(jobUID: jobUID, prepared: prepared,
                launchOverride: launchOverride, mockChunkResponses: mockChunkResponses)
        }
    }

    private func launchStage15(
        jobUID: UUID, prepared: StagePreparation, launchOverride: WorkerLaunchConfiguration?,
        mockChunkResponses: [String]?
    ) {
        guard let job = fetchJob(uid: jobUID) else { return }

        extractionErrorMessage = nil
        rateLimitStatusMessage = nil
        if rateLimitPausedJobUID == jobUID {
            rateLimitPausedJobUID = nil
        }

        // S-028 / S-176: Standalone VobSub, video-optional imported subtitles, or disabled audio cross-check skip Stage 1.5 cleanly.
        guard job.enableAudioCrossCheck, let effectiveAudioPath = prepared.audioPath else {
            if prepared.audioPath == nil {
                job.activeStageSummary = job.hasImportedSubtitleSource
                    ? "Skipped Stage 1.5 (No Video Attached)"
                    : "Skipped Stage 1.5 (Standalone Bitmap)"
            } else {
                job.activeStageSummary = "Skipped Stage 1.5 (Audio Cross-Check Off)"
            }
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        let inputs = prepared.inputs
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)

        if let cachedSTT = prepared.stt {
            attachStage15(cachedSTT, to: job, transcriptCues: prepared.transcriptCues)
            setOutdatedTranscript(nil, for: jobUID)
            job.speakerCentroids = prepared.speakerCentroids ?? []
            job.status = .completed
            job.activeStageSummary = "Reused Stage 1.5 STT cache (\(cachedSTT.count) segments)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        let native = inputs.engines.usesAppleEngine(for: .stage15AudioSTT)
        var launch = stageWorkerLaunch(native: native, override: launchOverride)
        guard native || launch != nil else {
            extractionErrorMessage = Stage15RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }

        let remoteServer = inputs.engines.stage15Engine == .remoteLAN
            ? engines.remoteServer(id: inputs.engines.stage15RemoteServerID)
            : nil
        let resolvedBaseURL: String? = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        if !native && mockChunkResponses == nil {
            do {
                let secrets = try Stage15Runner.secretEnvironment(
                    for: inputs.engines.stage15Engine,
                    model: inputs.engines.stage15Model,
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
        if inputs.engines.stage15Engine == .cloudSTT,
           inputs.engines.stage15Model.isEmpty || inputs.engines.stage15Model.lowercased().hasPrefix("gemini"),
           inputs.engines.geminiDailyQuotaAction == .fallbackLocalOrLAN {
            if let lan = engines.remoteServer(id: inputs.engines.geminiFallbackRemoteServerID),
               lan.kind.supportsAudioSTT {
                fallbackEngine = Stage15STTEngine.remoteLAN.rawValue
                fallbackModel = lan.discoveredModels.first ?? Stage15STTEngine.remoteLAN.recommendedModels.first
                fallbackBaseURL = RemoteServerDiscovery.inferenceBaseURL(for: lan)
                do {
                    let env = try WorkerEndpointRole.fallback.remoteEnvironment(lan, token: engines.readRemoteServerToken(for: lan))
                    try launch?.setEndpointEnvironment(env, for: .fallback)
                } catch {
                    extractionErrorMessage = error.localizedDescription
                    return
                }
            } else {
                fallbackEngine = Stage15STTEngine.mlxWhisper.rawValue
                fallbackModel = modelCache.localReference(AudioTrackExtractor.recommendedMLXWhisperModel(for: inputs.preset.sourceLanguage))
            }
        }

        let mossResolved: Stage15AuxiliaryTargets
        do {
            if var worker = launch, mockChunkResponses == nil {
                mossResolved = try resolveStage15MossAndTieBreaker(for: inputs.engines, launch: &worker)
                launch = worker
            } else {
                mossResolved = Stage15AuxiliaryTargets()
            }
        } catch {
            extractionErrorMessage = error.localizedDescription
            return
        }

        let jobCues = transcriptCueSpans(for: job.uid)
        let subtitleCues: [WorkerSubtitleCueSpan] = if !jobCues.isEmpty {
            jobCues
        } else if let stage1 = prepared.stage1, !stage1.isEmpty {
            stage1.filter { $0.endMs > $0.startMs }.map { WorkerSubtitleCueSpan(cueID: $0.id.uuidString, startMs: $0.startMs, endMs: $0.endMs) }
        } else {
            []
        }

        let request = Stage15RunRequest(
            jobUID: job.uid,
            videoPath: effectiveAudioPath,
            selectedAudioTrackIndex: inputs.selectedAudioTrackIndex,
            audioLanguageTag: inputs.audioLanguageTag,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath,
            preset: inputs.preset,
            engines: modelCache.executionConfiguration(inputs.engines, language: inputs.preset.sourceLanguage),
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: fallbackEngine,
            fallbackModel: fallbackModel,
            fallbackBaseURL: fallbackBaseURL,
            mossModel: mossResolved.mossModel,
            mossBaseURL: mossResolved.mossBaseURL,
            tieBreakerEngine: mossResolved.tieBreakerEngine,
            tieBreakerModel: mossResolved.tieBreakerModel,
            tieBreakerBaseURL: mossResolved.tieBreakerBaseURL,
            launchConfiguration: launch,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage15Fingerprint: fingerprints.stage15,
            subtitleCues: subtitleCues,
            keepsUnchangedCues: !job.staleStages.contains(.stage15AudioSTT),
            mockChunkResponses: mockChunkResponses
        )

        extractionRunToken &+= 1
        let token = extractionRunToken
        extractionJobUID = jobUID
        isExtracting = true
        activeRunningStage = .stage15AudioSTT
        activityCenter.extraction?.report("Preparing Stage 1.5 Audio STT…")
        capturePipeline.beginStage(.stage15AudioSTT, jobUID: jobUID)
        activityCenter.extraction?.report(fraction: capturePipeline.stageFraction, estimate: false)
        job.status = .extracting
        job.activeStageSummary = "Running Stage 1.5 Audio STT…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = workerProcessBox
        let ffmpegBox = extractionProcessBox
        let progressHandler: @Sendable (Stage15ProgressUpdate) -> Void = { [weak self] update in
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
                    try await Stage15Runner.run(
                        request: request,
                        processBox: processBox,
                        ffmpegProcessBox: ffmpegBox,
                        onProgress: progressHandler
                    )
                }
                let outcome = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateTreeAndClear()
                    ffmpegBox.terminateAndClear()
                }
                guard let self, self.extractionRunToken == token else { return }
                self.finishStage15Extraction(jobUID: jobUID, outcome: outcome, error: nil)
            } catch is CancellationError {
                guard let self, self.extractionRunToken == token else { return }
                self.finishStage15Extraction(
                    jobUID: jobUID,
                    outcome: Stage15RunOutcome(
                        segments: [],
                        audioWavURL: nil,
                        chunksProcessed: 0,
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
                self.engines.recordAuthenticationFailure(error, stage: .stage15AudioSTT,
                                                         config: inputs.engines, revision: credentialRevision)
                self.finishStage15Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    func finishStage15Extraction(
        jobUID: UUID,
        outcome: Stage15RunOutcome?,
        error: Error?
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
            capturePipeline.finishStage(.stage15AudioSTT, jobUID: jobUID, succeeded: false, failed: true, clearPendingPause: !isBatchRunning)
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 1.5 STT failed"
        } else if let outcome {
            if outcome.wasCancelled {
                capturePipeline.finishStage(.stage15AudioSTT, jobUID: jobUID, succeeded: false, failed: false, clearPendingPause: !isBatchRunning)
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else if outcome.pausedRateLimited {
                capturePipeline.finishStage(.stage15AudioSTT, jobUID: jobUID, succeeded: false, failed: false, clearPendingPause: !isBatchRunning)
                job.status = .pausedRateLimited
                let savedMsg = "Paused after \(outcome.chunksProcessed) / \(outcome.totalBatches) audio chunks (saved on disk). Resume whenever quota resets."
                job.activeStageSummary = "Paused (Rate Limited — \(outcome.chunksProcessed)/\(outcome.totalBatches) chunks)"
                rateLimitStatusMessage = savedMsg
                rateLimitPausedJobUID = job.uid
                rateLimitPausedStage = .stage15AudioSTT
            } else {
                capturePipeline.finishStage(.stage15AudioSTT, jobUID: jobUID, succeeded: true, failed: false, clearPendingPause: !isBatchRunning)
                var remainingStale = job.staleStages
                remainingStale.remove(.stage15AudioSTT)
                job.staleStages = remainingStale
                attachStage15(outcome.segments, to: job, transcriptCues: outcome.transcriptCues)
                setOutdatedTranscript(nil, for: jobUID)
                job.speakerCentroids = outcome.speakerCentroids
                job.status = .completed
                let stitchingNote = outcome.speakerStitching.map { " · \($0.summaryText)" } ?? ""
                let vocalNote = outcome.vocalIsolationApplied ? " · Vocal Focus (\(outcome.vocalIsolationBackend))" : ""
                job.activeStageSummary = "Stage 1.5 STT complete (\(outcome.segments.count) segments)\(stitchingNote)\(vocalNote)"
            }
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()
    }

    /// Gives each cue the speech that was heard in it. Only STT fields change: a cue with the same speech as before keeps its
    /// translation, and one with other speech loses what Stage 2.5 made of the old. Text, approvals, locks and times stay.
    func attachStage15(_ segments: [CachedSTTSegment], to job: ExtractionJob, transcriptCues: [WorkerSubtitleCueSpan]? = nil) {
        let cues = fetchCues(for: job.uid)
        guard !cues.isEmpty else { return }
        let durationMs = job.durationSeconds > 0 ? Int((job.durationSeconds * 1_000.0).rounded()) : nil
        let alignedByID = Stage15SubtitleWindowAligner.align(
            cues: transcriptCues ?? transcriptCueSpans(of: cues),
            segments: segments,
            mediaDurationMs: durationMs
        )
        for cue in cues {
            let match = alignedByID[cue.uid.uuidString] ?? AlignedSTTContext()
            guard cue.sttOriginal != match.original else {
                if cue.sttRomanized.isEmpty { cue.sttRomanized = match.romanized }
                continue
            }
            cue.sttOriginal = match.original
            cue.sttRomanized = match.romanized
            cue.sttEnglish = ""
            cue.sttPrimaryDialogueText = match.primaryDialogueText
            cue.sttMossDialogueText = match.mossDialogueText
            cue.sttReconciliationSource = match.reconciliationSource
            cue.sttReconciliationNote = match.reconciliationNote
            cue.flagReasonsRaw = cue.flagReasons.filter { $0 != CueFlagReason.sttMeaningDivergence.rawValue }.joined(separator: "|")
        }
        job.flaggedCount = cues.count(where: \.isFlagged)
    }

    // MARK: - S-021 Stage 2.5 STT Enrichment & Timestamp Alignment Lifecycle

    func startStage25Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        prepareStage(.stage25Enrichment, jobUID: jobUID, forceRerun: forceRerun) { model, prepared in
            model.launchStage25(jobUID: jobUID, prepared: prepared,
                launchOverride: launchOverride, mockBatchResponses: mockBatchResponses)
        }
    }

    private func launchStage25(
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
            job.activeStageSummary = (prepared.audioPath == nil && job.hasImportedSubtitleSource)
                ? "Skipped Stage 2.5 (No Video Attached)"
                : "Skipped Stage 2.5 (Standalone Bitmap)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        let inputs = prepared.inputs
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)

        if let cachedEnriched = prepared.enrichment {
            applyStage25Enrichment(cachedEnriched, to: job, transcriptCues: prepared.transcriptCues)
            job.status = .completed
            job.activeStageSummary = "Reused Stage 2.5 enrichment cache (\(cachedEnriched.count) segments)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        guard let sttSegments = prepared.stt, !sttSegments.isEmpty else {
            extractionErrorMessage = Stage25RunnerError.missingStage15Segments.localizedDescription
            return
        }

        let native = inputs.engines.usesAppleEngine(for: .stage25Enrichment)
        var launch = stageWorkerLaunch(native: native, override: launchOverride)
        guard native || launch != nil else {
            extractionErrorMessage = Stage25RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }

        let remoteServer = inputs.engines.translatorEngine == .remoteLAN
            ? engines.remoteServer(id: inputs.engines.stage25RemoteServerID)
            : nil
        let resolvedBaseURL: String? = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        if !native && mockBatchResponses == nil {
            do {
                let secrets = try Stage25Runner.secretEnvironment(
                    for: inputs.engines.translatorEngine,
                    romanizer: inputs.engines.romanizerEngine,
                    model: inputs.engines.translatorModel,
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
        if inputs.engines.translatorEngine == .cloudLLM,
           inputs.engines.translatorModel.isEmpty || inputs.engines.translatorModel.lowercased().hasPrefix("gemini"),
           inputs.engines.geminiDailyQuotaAction == .fallbackLocalOrLAN {
            if let lan = engines.remoteServer(id: inputs.engines.geminiFallbackRemoteServerID),
               lan.kind.supportsVisionAndLLM {
                fallbackEngine = TranslatorEngine.remoteLAN.rawValue
                fallbackModel = lan.discoveredModels.first ?? TranslatorEngine.remoteLAN.recommendedModels.first
                fallbackBaseURL = RemoteServerDiscovery.inferenceBaseURL(for: lan)
                do {
                    let env = try WorkerEndpointRole.fallback.remoteEnvironment(lan, token: engines.readRemoteServerToken(for: lan))
                    try launch?.setEndpointEnvironment(env, for: .fallback)
                } catch {
                    extractionErrorMessage = error.localizedDescription
                    return
                }
            } else {
                fallbackEngine = TranslatorEngine.localLLM.rawValue
                fallbackModel = modelCache.localReference(modelCache.recommendedLocalLLMModelID)
            }
        }

        let request = Stage25RunRequest(
            jobUID: job.uid,
            sttSegments: sttSegments,
            preset: inputs.preset,
            honorificsPolicy: resolvedPreset(for: job)?.honorificsPolicy ?? .flagMismatches,
            engines: modelCache.executionConfiguration(inputs.engines, language: inputs.preset.sourceLanguage),
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: fallbackEngine,
            fallbackModel: fallbackModel,
            fallbackBaseURL: fallbackBaseURL,
            launchConfiguration: launch,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage25Fingerprint: fingerprints.stage25,
            mockBatchResponses: mockBatchResponses
        )

        extractionRunToken &+= 1
        let token = extractionRunToken
        extractionJobUID = jobUID
        isExtracting = true
        activeRunningStage = .stage25Enrichment
        activityCenter.extraction?.report("Preparing Stage 2.5 STT Enrichment…")
        let checkpoint = capturePipeline.appleCheckpoint(.stage25Enrichment, jobUID: jobUID, fingerprint: fingerprints.stage25)
        capturePipeline.beginStage(.stage25Enrichment, jobUID: jobUID)
        activityCenter.extraction?.report(fraction: capturePipeline.stageFraction, estimate: false)
        job.status = .extracting
        job.activeStageSummary = "Running Stage 2.5 STT Enrichment…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = workerProcessBox
        let progressHandler: @Sendable (Stage25ProgressUpdate) -> Void = { [weak self] update in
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

        let credentialRevision = engines.credentialRevision, transcriptCues = prepared.transcriptCues
        let asked = Dictionary(fetchCues(for: jobUID).map { ($0.uid, CueSpeech($0)) }, uniquingKeysWith: { first, _ in first })
        extractionTask = Task { [weak self] in
            guard !Task.isCancelled, self?.extractionRunToken == token else { return }
            do {
                let detached = Task.detached(priority: .userInitiated) {
                    try await Stage25Runner.run(
                        request: request,
                        processBox: processBox, checkpoint: checkpoint,
                        isCurrent: { [weak self] in self?.extractionRunToken == token && self?.isExtracting == true },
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
                self.finishStage25Extraction(jobUID: jobUID, outcome: outcome, error: nil, transcriptCues: transcriptCues, asked: asked)
            } catch is CancellationError {
                guard let self, self.extractionRunToken == token else { return }
                self.finishStage25Extraction(
                    jobUID: jobUID,
                    outcome: Stage25RunOutcome(
                        segments: [],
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
                self.engines.recordAuthenticationFailure(error, stage: .stage25Enrichment,
                                                         config: inputs.engines, revision: credentialRevision)
                self.finishStage25Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    func finishStage25Extraction(
        jobUID: UUID,
        outcome: Stage25RunOutcome?,
        error: Error?,
        transcriptCues: [WorkerSubtitleCueSpan]? = nil,
        asked: [UUID: CueSpeech]? = nil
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
            capturePipeline.finishStage(.stage25Enrichment, jobUID: jobUID, succeeded: false, failed: true, clearPendingPause: !isBatchRunning)
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 2.5 Enrichment failed"
        } else if let outcome {
            if outcome.wasCancelled {
                capturePipeline.finishStage(.stage25Enrichment, jobUID: jobUID, succeeded: false, failed: false, clearPendingPause: !isBatchRunning)
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else if outcome.pausedRateLimited {
                capturePipeline.finishStage(.stage25Enrichment, jobUID: jobUID, succeeded: false, failed: false, clearPendingPause: !isBatchRunning)
                if !outcome.segments.isEmpty {
                    applyStage25Enrichment(outcome.segments, to: job, transcriptCues: transcriptCues, asked: asked)
                }
                job.status = .pausedRateLimited
                let savedMsg = "Paused after \(outcome.batchesProcessed) / \(outcome.totalBatches) enrichment batches (saved on disk). Resume whenever quota resets."
                job.activeStageSummary = "Paused (Rate Limited — \(outcome.batchesProcessed)/\(outcome.totalBatches) batches)"
                rateLimitStatusMessage = savedMsg
                rateLimitPausedJobUID = job.uid
                rateLimitPausedStage = .stage25Enrichment
            } else {
                capturePipeline.finishStage(.stage25Enrichment, jobUID: jobUID, succeeded: true, failed: false, clearPendingPause: !isBatchRunning)
                applyStage25Enrichment(outcome.segments, to: job, transcriptCues: transcriptCues, asked: asked)
                var remainingStale = job.staleStages
                remainingStale.remove(.stage25Enrichment)
                job.staleStages = remainingStale
                job.status = .completed
                let missing = outcome.missingLines.count
                job.activeStageSummary = "Stage 2.5 complete (\(outcome.segments.count - missing) enriched segments\(missing == 0 ? "" : ", \(missing) without an answer"))"
                capturePipeline.missingLines[jobUID] = missing == 0 ? nil : outcome.missingLines
            }
        }
        saveStage25Changes()
        cacheRevision &+= 1
        syncMenuState()
    }

    /// Clears the episode's transcripts, mismatch flags and cached transcription. Cue text, timing,
    /// edits, locks and assigned speaker names stay, and so do the honorifics that `enm` exports use.
    /// `⌘Z` brings the rows back. The cached transcription is gone either way.
    @discardableResult
    func clearSTTResults(for jobUID: UUID, undoManager: UndoManager? = nil) -> Bool {
        guard extractionJobUID != jobUID, flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return false }
        let cues = fetchCues(for: jobUID)
        let before = CueBatchState(job, cues: cues, selection: selectedCueUID)
        let diarized = Set(job.speakerCentroids.map(\.speakerID))
        for cue in cues {
            cue.sttOriginal = ""
            cue.sttRomanized = ""
            cue.sttEnglish = ""
            cue.sttPrimaryDialogueText = ""
            cue.sttMossDialogueText = ""
            cue.sttReconciliationSource = ""
            cue.sttReconciliationNote = ""
            // A diarizer's own label is a result. A name someone gave a speaker is an edit.
            if diarized.contains(cue.sttSpeakerLabel) || MOSSSpeakerMappingEngine.canonicalSource(for: cue.sttSpeakerLabel) == cue.sttRawSpeakerTag
                || MOSSSpeakerMappingEngine.isUnresolvedTag(cue.sttSpeakerLabel) {
                cue.sttSpeakerLabel = ""
            }
            cue.sttRawSpeakerTag = ""
            cue.flagReasonsRaw = cue.flagReasons.filter { $0 != CueFlagReason.sttMeaningDivergence.rawValue }
                .joined(separator: "|")
        }
        forgetTranscription(of: job)
        guard finishCueBatch(before, name: "Clear STT Results", manager: undoManager) else { return false }
        audioClipPlayer.stop()
        clearCachedSTTResults(for: jobUID)
        return true
    }

    /// Clears what the episode itself keeps of its transcription. The caller saves.
    func forgetTranscription(of job: ExtractionJob) {
        job.speakerCentroids = []
        job.mossSpeakerMappings = []
        job.staleStages.subtract([.stage15AudioSTT, .stage25Enrichment])
    }

    func clearCachedSTTResults(for jobUID: UUID) {
        capturePipeline.missingLines[jobUID] = nil
        enqueueCacheWrite { [weak self] cache in
            do {
                try cache.clearSTTResults(for: jobUID)
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in self?.extractionErrorMessage = "Couldn’t clear the cached transcription: \(message)" }
            }
            Task { @MainActor in self?.cacheRevision &+= 1 }
        }
    }

    /// What a cue knew about its speech when Stage 2.5 was asked.
    struct CueSpeech: Equatable {
        let original: String, romanized: String, english: String, honorifics: String

        init(_ cue: SubtitleCue) {
            (original, romanized, english, honorifics) = (cue.sttOriginal, cue.sttRomanized, cue.sttEnglish, cue.sttHonorificsJSON)
        }
    }

    /// Gives every `SubtitleCue` the enriched segments of its own speech, by the rules of `attachStage15`, and flags obvious
    /// OCR-vs-STT meaning divergences with `"STT Meaning Divergence"`. A verified cue gets them too and stays verified.
    /// 21v (S-187): a field changes only when every segment of the cue has an answer for it. A cue without segments, one that a
    /// paused run did not reach and one whose transcript changed since it was `asked` for keep what they have.
    func applyStage25Enrichment(
        _ segments: [CachedEnrichedSTTSegment], to job: ExtractionJob, transcriptCues: [WorkerSubtitleCueSpan]? = nil,
        asked: [UUID: CueSpeech]? = nil
    ) {
        let cues = fetchCues(for: job.uid)
        let mappings = job.mossSpeakerMappings
        let durationMs = job.durationSeconds > 0 ? Int((job.durationSeconds * 1_000.0).rounded()) : nil
        let alignedByID = Stage15SubtitleWindowAligner.align(
            cues: transcriptCues ?? transcriptCueSpans(of: cues), enriched: segments, mediaDurationMs: durationMs
        )
        let byID = Dictionary(segments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for cue in cues {
            guard let aligned = alignedByID[cue.uid.uuidString], !aligned.matchedSegmentIDs.isEmpty else { continue }
            if let asked, asked[cue.uid] != CueSpeech(cue) { continue }
            let spoken = aligned.matchedSegmentIDs.compactMap { byID[$0] }.filter { !$0.text.allSatisfy(\.isWhitespace) }
            func isAnswered(_ field: KeyPath<CachedEnrichedSTTSegment, String>) -> Bool {
                !spoken.isEmpty && spoken.allSatisfy { !$0[keyPath: field].allSatisfy(\.isWhitespace) }
            }

            // Other words than before: what belonged to those is gone, as in `attachStage15`.
            if !cue.sttOriginal.isEmpty, !aligned.original.isEmpty,
               cue.sttOriginal.filter({ !$0.isWhitespace }) != aligned.original.filter({ !$0.isWhitespace }) {
                (cue.sttRomanized, cue.sttEnglish, cue.sttHonorificsJSON) = ("", "", "")
            }
            if !aligned.original.isEmpty { cue.sttOriginal = aligned.original }
            if isAnswered(\.romanized) { cue.sttRomanized = aligned.romanized }
            if isAnswered(\.englishTranslation) {
                if let evidence = CueHonorificEvidence(aligned)?.encoded() {
                    cue.sttHonorificsJSON = evidence
                } else if cue.sttEnglish != aligned.english {
                    cue.sttHonorificsJSON = ""
                }
                cue.sttEnglish = aligned.english
            }
            // The tag is always the one of this run, and the names that the user gave the speakers stay with them.
            // A line with locked text keeps its name, but never gets a new one.
            let name = MOSSSpeakerMappingEngine.mappedLabel(for: aligned.speakerLabel, mappings: mappings)
            cue.sttSpeakerLabel = cue.cueLocks.canMutateText || cue.sttSpeakerLabel == name ? name : aligned.speakerLabel
            cue.sttRawSpeakerTag = MOSSSpeakerMappingEngine.canonicalSource(for: aligned.speakerLabel) ?? ""
            if ![aligned.primaryDialogueText, aligned.mossDialogueText, aligned.reconciliationSource, aligned.reconciliationNote]
                .allSatisfy(\.isEmpty) {
                cue.sttPrimaryDialogueText = aligned.primaryDialogueText
                cue.sttMossDialogueText = aligned.mossDialogueText
                cue.sttReconciliationSource = aligned.reconciliationSource
                cue.sttReconciliationNote = aligned.reconciliationNote
            }

            let ocrText = cue.editedText.isEmpty ? (cue.engineBText.isEmpty ? cue.engineAText : cue.engineBText) : cue.editedText
            let diverged = !cue.isNoise && STTTimestampAligner.detectMeaningDivergence(
                ocrEnglish: ocrText,
                sttEnglish: cue.sttEnglish
            )
            var reasons = cue.flagReasons.filter { $0 != "STT Meaning Divergence" }
            if diverged { reasons.append("STT Meaning Divergence") }
            cue.flagReasonsRaw = reasons.joined(separator: "|")
        }
        job.flaggedCount = cues.filter(\.isFlagged).count
        saveStage25Changes()
    }

    private func saveStage25Changes() {
        do {
            try container.mainContext.save()
        } catch {
            extractionErrorMessage = "Couldn’t save the transcript of Stage 2.5: \(error.localizedDescription)"
        }
    }

    /// Resolves optional 2nd-pass MOSS Remote LAN server URL/token and single-shot LLM tie-breaker provider
    /// for Stage 1.5 without embedding any secrets in JSON payloads.
    struct Stage15AuxiliaryTargets {
        var mossModel: String?
        var mossBaseURL: String?
        var tieBreakerEngine: String?
        var tieBreakerModel: String?
        var tieBreakerBaseURL: String?
    }

    func resolveStage15MossAndTieBreaker(
        for cfg: EngineConfiguration, launch: inout WorkerLaunchConfiguration
    ) throws -> Stage15AuxiliaryTargets {
        var result = Stage15AuxiliaryTargets()
        guard cfg.stage15EnableMossSecondPass,
              !cfg.usesNativeDiarization
        else { return result }

        result.mossModel = modelCache.localReference(ASRModelCapabilities.mossDiarizeRepoID)
        if cfg.stage15MossExecutionMode == .remoteLAN {
            guard let server = engines.remoteServer(id: cfg.stage15MossRemoteServerID), server.kind.supportsAudioSTT else {
                throw Stage15RunnerError.missingRemoteServer
            }
            result.mossModel = ASRModelCapabilities.mossDiarizeServerModelID
            result.mossBaseURL = RemoteServerDiscovery.inferenceBaseURL(for: server)
            let env = try WorkerEndpointRole.moss.remoteEnvironment(server, token: engines.readRemoteServerToken(for: server))
            try launch.setEndpointEnvironment(env, for: .moss)
        }
        guard cfg.stage15MossReconciliationMode == .autoPlusLLMTieBreaker else { return result }

        let env: [String: String]
        switch cfg.translatorEngine {
        case .cloudLLM:
            let model = cfg.translatorModel.isEmpty ? GeminiModelCatalog.defaultVisionModelID : cfg.translatorModel
            result.tieBreakerModel = model
            let gemini = model.lowercased().hasPrefix("gemini")
            let account: APIKeyAccount = gemini ? .gemini : .openAICustom
            guard let key = try engines.secretStore.read(account: account)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !key.isEmpty else { throw Stage15RunnerError.missingAPIKey(account.label) }
            env = try WorkerEndpointRole.tieBreaker.environment(provider: gemini ? .gemini : .openai, key: key)
        case .remoteLAN:
            guard let server = engines.remoteServer(id: cfg.stage25RemoteServerID), server.kind.supportsVisionAndLLM else {
                throw Stage25RunnerError.missingRemoteServer
            }
            result.tieBreakerModel = cfg.translatorModel.isEmpty ? (server.discoveredModels.first ?? "") : cfg.translatorModel
            result.tieBreakerBaseURL = RemoteServerDiscovery.inferenceBaseURL(for: server)
            env = try WorkerEndpointRole.tieBreaker.remoteEnvironment(server, token: engines.readRemoteServerToken(for: server))
        case .localLLM:
            result.tieBreakerModel = modelCache.localReference(cfg.translatorModel.isEmpty ? modelCache.recommendedLocalLLMModelID : cfg.translatorModel)
            env = [:]
        case .appleFoundationModels:
            throw Stage15RunnerError.unsupportedLocalModel("Choose automatic reconciliation without the MOSS LLM tie-breaker.")
        case .deepl, .disabled:
            return result
        }
        result.tieBreakerEngine = cfg.translatorEngine.rawValue
        try launch.setEndpointEnvironment(env, for: .tieBreaker)
        return result
    }
}

extension SubtitleCue {
    /// Transcript text or a mismatch flag from an audio comparison.
    var hasSTTResults: Bool {
        !sttOriginal.isEmpty || !sttRomanized.isEmpty || !sttEnglish.isEmpty
            || flagReasons.contains(CueFlagReason.sttMeaningDivergence.rawValue)
    }
}
