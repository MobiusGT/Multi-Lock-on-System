import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Pipeline extraction lifecycle (Stage 1, Stage 1.5, Stage 2, Stage 2.5, Stage 3.5),
/// cancellation, rate-limit pause/resume, and SwiftData cue synchronization.
extension AppModel {
    // MARK: - S-014 / S-015 Stage 1 Extraction Lifecycle

    func startExtractionForSelectedJob(forceStage1: Bool = false) {
        guard let uid = selectedJobUID ?? fetchJobs().first?.uid else { return }
        startStage1Extraction(for: uid, forceRerun: forceStage1)
    }

    func startStage1Extraction(for jobUID: UUID, forceRerun: Bool = false) {
        guard !isExtracting else { return }
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }

        extractionErrorMessage = nil
        let inputs = stageCacheInputs(for: job)
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let currentStates = stageCacheStates(for: job)

        // Reuse valid cached Stage 1 cues immediately without spawning ffmpeg unless forced.
        if !forceRerun,
           currentStates[.stage1CueDetection] == .cached,
           let cachedCues = stageCache.loadStage1Cues(jobUID: jobUID)
        {
            syncSubtitleCues(from: cachedCues, for: job)
            job.status = .completed
            job.activeStageSummary = "Reused Stage 1 cache (\(cachedCues.count) cues)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        guard let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath else {
            extractionErrorMessage = "Install or locate ffmpeg in Settings > Dependencies to run Stage 1 extraction."
            return
        }

        let request = Stage1RunRequest(
            jobUID: job.uid,
            videoPath: job.sourcePath,
            codedWidth: max(2, job.videoWidth),
            codedHeight: max(2, job.videoHeight),
            sampleAspectRatio: job.sampleAspectRatio,
            frameRate: job.frameRate,
            durationSeconds: job.durationSeconds,
            preset: inputs.preset,
            engines: inputs.engines,
            ffmpegPath: ffmpegPath,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage1Fingerprint: fingerprints.stage1
        )

        isExtracting = true
        activeRunningStage = .stage1CueDetection
        extractionProgressFraction = 0
        extractionProgressText = "Preparing Stage 1 scan…"
        job.status = .extracting
        job.activeStageSummary = "Scanning Stage 1…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = extractionProcessBox
        let progressHandler: @Sendable (Stage1ProgressUpdate) -> Void = { [weak self] update in
            Task { @MainActor in
                guard let self, self.isExtracting else { return }
                self.extractionProgressFraction = update.fraction
                self.extractionProgressText = update.message
            }
        }
        extractionTask = Task { [weak self] in
            do {
                let detached = Task.detached(priority: .userInitiated) {
                    try await Stage1Runner.run(
                        request: request,
                        processBox: processBox,
                        onProgress: progressHandler
                    )
                }
                let outcome = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateAndClear()
                }

                guard let self else { return }
                self.finishStage1Extraction(jobUID: jobUID, outcome: outcome, error: nil)
            } catch is CancellationError {
                guard let self else { return }
                self.finishStage1Extraction(
                    jobUID: jobUID,
                    outcome: Stage1RunOutcome(cues: [], scannedFrames: 0, usedCache: false, wasCancelled: true),
                    error: nil
                )
            } catch {
                guard let self else { return }
                self.finishStage1Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    func stopExtraction() {
        extractionTask?.cancel()
        extractionProcessBox.terminateAndClear()
        workerProcessBox.terminateTreeAndClear()
        isRateLimitWaiting = false
        if isExtracting {
            isExtracting = false
            activeRunningStage = nil
            extractionProgressText = ""
            extractionProgressFraction = 0
            if let uid = selectedJobUID, let job = fetchJobs().first(where: { $0.uid == uid }), job.status == .extracting {
                job.status = .queued
                job.activeStageSummary = "Stopped"
                try? container.mainContext.save()
            }
            cacheRevision &+= 1
        }
    }

    func waitForExtraction() async {
        await extractionTask?.value
    }

    private func finishStage1Extraction(
        jobUID: UUID,
        outcome: Stage1RunOutcome?,
        error: Error?
    ) {
        extractionTask = nil
        isExtracting = false
        activeRunningStage = nil
        extractionProgressText = ""
        extractionProgressFraction = 0

        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else {
            cacheRevision &+= 1
            return
        }

        if let error {
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 1 failed"
        } else if let outcome {
            if outcome.wasCancelled {
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else {
                syncSubtitleCues(from: outcome.cues, for: job)
                var remainingStale = job.staleStages
                remainingStale.remove(.stage1CueDetection)
                job.staleStages = remainingStale
                job.status = .completed
                let expandedCount = outcome.cues.filter(\.wasAutoExpanded).count
                job.activeStageSummary = expandedCount > 0
                    ? "Stage 1 complete (\(outcome.cues.count) cues, \(expandedCount) auto-expanded)"
                    : "Stage 1 complete (\(outcome.cues.count) cues)"
            }
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()
    }

    func syncSubtitleCues(from cached: [CachedStage1Cue], for job: ExtractionJob) {
        let existing = fetchCues().filter { $0.jobUID == job.uid }
        for cue in existing {
            container.mainContext.delete(cue)
        }
        for item in cached {
            let edges = item.clippedEdges.compactMap { CropEdge(rawValue: $0) }
            let cue = SubtitleCue(
                uid: item.id,
                jobUID: job.uid,
                index: item.index,
                startMs: item.startMs,
                endMs: item.endMs,
                zoneRaw: item.zone.rawValue,
                engineAText: item.rawText,
                engineBText: "",
                editedText: item.rawText,
                cropFilename: item.cropFilename ?? "",
                effectiveCropRect: item.effectiveCropRect,
                wasAutoExpanded: item.wasAutoExpanded,
                clippedEdges: edges,
                isTextClipped: item.isTextClipped
            )
            cue.isTypesetSweepProbe = item.isTypesetSweepProbe
            cue.typesetBounds = item.typesetBounds
            if item.isTypesetSweepProbe {
                cue.isTypeset = true
            }
            container.mainContext.insert(cue)
        }
        job.cueCount = cached.count
        job.flaggedCount = cached.filter { $0.isTextClipped }.count
        try? container.mainContext.save()
    }

    // MARK: - Unified Stage Re-Run Dispatcher

    func rerunFromStage(_ stage: PipelineStage, for jobUID: UUID) {
        invalidateStageCache(from: stage, for: jobUID)
        switch stage {
        case .stage1CueDetection:
            startStage1Extraction(for: jobUID, forceRerun: true)
        case .stage15AudioSTT:
            startStage15Extraction(for: jobUID, forceRerun: true)
        case .stage2VisionOCR:
            startStage2Extraction(for: jobUID, forceRerun: true)
        case .stage25Enrichment:
            startStage25Extraction(for: jobUID, forceRerun: true)
        case .stage35TranslationQA:
            startStage35Extraction(for: jobUID, forceRerun: true)
        }
    }

    // MARK: - S-019 Stage 1.5 Audio STT Lifecycle

    func startStage15Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockChunkResponses: [String]? = nil
    ) {
        guard !isExtracting else { return }
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }

        extractionErrorMessage = nil
        rateLimitStatusMessage = nil
        if rateLimitPausedJobUID == jobUID {
            rateLimitPausedJobUID = nil
        }

        let inputs = stageCacheInputs(for: job)
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let currentStates = stageCacheStates(for: job)

        if !forceRerun,
           currentStates[.stage15AudioSTT] == .cached,
           let cachedSTT = stageCache.loadStage15STT(jobUID: jobUID)
        {
            job.status = .completed
            job.activeStageSummary = "Reused Stage 1.5 STT cache (\(cachedSTT.count) segments)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }

        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            extractionErrorMessage = Stage15RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }

        let remoteServer = inputs.engines.stage15Engine == .remoteLAN
            ? engines.remoteServer(id: inputs.engines.stage15RemoteServerID)
            : nil
        let resolvedBaseURL: String? = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        if mockChunkResponses == nil {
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
                for (k, v) in secrets {
                    launch.environmentOverrides[k] = v
                }
            } catch {
                extractionErrorMessage = error.localizedDescription
                return
            }
        }

        var fallbackEngine: String? = nil
        var fallbackModel: String? = nil
        var fallbackBaseURL: String? = nil
        if inputs.engines.stage15Engine == .cloudSTT && inputs.engines.geminiDailyQuotaAction == .fallbackLocalOrLAN {
            if let lan = engines.remoteServersForAudioSTT.first {
                fallbackEngine = Stage15STTEngine.remoteLAN.rawValue
                fallbackModel = lan.discoveredModels.first ?? Stage15STTEngine.remoteLAN.recommendedModels.first
                fallbackBaseURL = RemoteServerDiscovery.inferenceBaseURL(for: lan)
                if let token = engines.readRemoteServerToken(for: lan), !token.isEmpty {
                    launch.environmentOverrides["REMOTE_LAN_API_KEY"] = token
                }
            } else {
                fallbackEngine = Stage15STTEngine.mlxWhisper.rawValue
                fallbackModel = AudioTrackExtractor.recommendedMLXWhisperModel(for: inputs.preset.sourceLanguage)
            }
        }

        let request = Stage15RunRequest(
            jobUID: job.uid,
            videoPath: job.sourcePath,
            selectedAudioTrackIndex: job.selectedAudioTrackIndex,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath,
            preset: inputs.preset,
            engines: inputs.engines,
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: fallbackEngine,
            fallbackModel: fallbackModel,
            fallbackBaseURL: fallbackBaseURL,
            launchConfiguration: launch,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage15Fingerprint: fingerprints.stage15,
            mockChunkResponses: mockChunkResponses
        )

        isExtracting = true
        activeRunningStage = .stage15AudioSTT
        extractionProgressFraction = 0
        extractionProgressText = "Preparing Stage 1.5 Audio STT…"
        job.status = .extracting
        job.activeStageSummary = "Running Stage 1.5 Audio STT…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = workerProcessBox
        let progressHandler: @Sendable (Stage15ProgressUpdate) -> Void = { [weak self] update in
            Task { @MainActor in
                guard let self, self.isExtracting else { return }
                self.extractionProgressFraction = update.fraction
                self.extractionProgressText = update.message
                let longWait = update.isRateLimited && ((update.retryAfterSeconds ?? 0) >= 10 || update.quotaScope == "daily")
                self.isRateLimitWaiting = longWait
            }
        }

        extractionTask = Task { [weak self] in
            do {
                let detached = Task.detached(priority: .userInitiated) {
                    try await Stage15Runner.run(
                        request: request,
                        processBox: processBox,
                        onProgress: progressHandler
                    )
                }
                let outcome = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateTreeAndClear()
                }
                guard let self else { return }
                self.finishStage15Extraction(jobUID: jobUID, outcome: outcome, error: nil)
            } catch is CancellationError {
                guard let self else { return }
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
                guard let self else { return }
                self.finishStage15Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    private func finishStage15Extraction(
        jobUID: UUID,
        outcome: Stage15RunOutcome?,
        error: Error?
    ) {
        extractionTask = nil
        isRateLimitWaiting = false
        isExtracting = false
        activeRunningStage = nil
        extractionProgressText = ""
        extractionProgressFraction = 0

        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else {
            cacheRevision &+= 1
            return
        }

        if let error {
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 1.5 STT failed"
        } else if let outcome {
            if outcome.wasCancelled {
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else if outcome.pausedRateLimited {
                job.status = .pausedRateLimited
                let savedMsg = "Paused after \(outcome.chunksProcessed) / \(outcome.totalBatches) audio chunks (saved on disk). Resume whenever quota resets."
                job.activeStageSummary = "Paused (Rate Limited — \(outcome.chunksProcessed)/\(outcome.totalBatches) chunks)"
                rateLimitStatusMessage = savedMsg
                rateLimitPausedJobUID = job.uid
                rateLimitPausedStage = .stage15AudioSTT
            } else {
                var remainingStale = job.staleStages
                remainingStale.remove(.stage15AudioSTT)
                job.staleStages = remainingStale
                job.status = .completed
                job.activeStageSummary = "Stage 1.5 STT complete (\(outcome.segments.count) segments)"
            }
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()
    }

    // MARK: - S-018 Stage 2 Vision OCR Lifecycle (with Rate-Limit Checkpointing & Clipped Re-Crop Safety Net)

    func resumeRateLimitedExtraction(for jobUID: UUID) {
        let stage = rateLimitPausedStage ?? .stage2VisionOCR
        rateLimitStatusMessage = nil
        rateLimitPausedJobUID = nil
        rateLimitPausedStage = nil
        switch stage {
        case .stage15AudioSTT:
            startStage15Extraction(for: jobUID, forceRerun: false)
        case .stage2VisionOCR:
            startStage2Extraction(for: jobUID, forceRerun: false)
        case .stage25Enrichment:
            startStage25Extraction(for: jobUID, forceRerun: false)
        case .stage35TranslationQA:
            startStage35Extraction(for: jobUID, forceRerun: false)
        case .stage1CueDetection:
            startStage1Extraction(for: jobUID, forceRerun: false)
        }
    }

    func startStage2Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil,
        mockRecropResponses: [String]? = nil
    ) {
        guard !isExtracting else { return }
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }

        extractionErrorMessage = nil
        rateLimitStatusMessage = nil
        rateLimitPausedJobUID = nil
        isRateLimitWaiting = false
        workerSync.syncSourcesOnLaunch()

        let inputs = stageCacheInputs(for: job)
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let currentStates = stageCacheStates(for: job)

        if !forceRerun,
           currentStates[.stage2VisionOCR] == .cached,
           let cachedOCR = stageCache.loadStage2OCR(jobUID: jobUID)
        {
            applyStage2Outputs(cachedOCR, to: job)
            job.status = .completed
            job.activeStageSummary = "Reused Stage 2 cache (\(cachedOCR.count) cues)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        guard let stage1Cues = stageCache.loadStage1Cues(jobUID: jobUID), !stage1Cues.isEmpty else {
            extractionErrorMessage = Stage2RunnerError.missingStage1Cues.localizedDescription
            return
        }

        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            extractionErrorMessage = Stage2RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }

        let remoteServer = inputs.engines.stage2Engine == .remoteLAN
            ? engines.remoteServer(id: inputs.engines.stage2RemoteServerID)
            : nil
        let resolvedBaseURL: String? = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        if mockBatchResponses == nil {
            do {
                let secrets = try Stage2Runner.secretEnvironment(
                    for: inputs.engines.stage2Engine,
                    remoteServer: remoteServer,
                    readSecret: { [weak self] account in
                        (try? self?.engines.secretStore.read(account: account)) ?? nil
                    },
                    readRemoteToken: { [weak self] server in
                        self?.engines.readRemoteServerToken(for: server)
                    }
                )
                for (k, v) in secrets {
                    launch.environmentOverrides[k] = v
                }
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
            if let lan = engines.remoteServersForVisionLLM.first {
                fallbackEngine = Stage2VisionEngine.remoteLAN.rawValue
                fallbackModel = lan.discoveredModels.first ?? Stage2VisionEngine.remoteLAN.recommendedModels.first
                fallbackBaseURL = RemoteServerDiscovery.inferenceBaseURL(for: lan)
                if let token = engines.readRemoteServerToken(for: lan), !token.isEmpty {
                    launch.environmentOverrides["REMOTE_LAN_API_KEY"] = token
                }
            } else {
                fallbackEngine = Stage2VisionEngine.mlxVLM.rawValue
                fallbackModel = modelCache.recommendedVisionModelID
            }
        }

        let sttSegments = stageCache.loadStage15STT(jobUID: jobUID) ?? []
        let request = Stage2RunRequest(
            jobUID: job.uid,
            presetUID: resolvedPreset(for: job)?.uid,
            videoPath: job.sourcePath,
            codedWidth: max(2, job.videoWidth),
            codedHeight: max(2, job.videoHeight),
            sampleAspectRatio: job.sampleAspectRatio,
            durationSeconds: job.durationSeconds,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath,
            stage1Cues: stage1Cues,
            sttSegments: sttSegments,
            preset: inputs.preset,
            engines: inputs.engines,
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: fallbackEngine,
            fallbackModel: fallbackModel,
            fallbackBaseURL: fallbackBaseURL,
            launchConfiguration: launch,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage2Fingerprint: fingerprints.stage2,
            mockBatchResponses: mockBatchResponses,
            mockRecropResponses: mockRecropResponses
        )

        isExtracting = true
        activeRunningStage = .stage2VisionOCR
        extractionProgressFraction = 0
        extractionProgressText = "Preparing Stage 2 Vision OCR…"
        job.status = .extracting
        job.activeStageSummary = "Running Stage 2 Vision OCR…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = workerProcessBox
        let progressHandler: @Sendable (Stage2ProgressUpdate) -> Void = { [weak self] update in
            Task { @MainActor in
                guard let self, self.isExtracting else { return }
                self.extractionProgressFraction = update.fraction
                self.extractionProgressText = update.message
                // Switch Dock icon back to standby during prolonged rate-limit waits.
                let longWait = update.isRateLimited && ((update.retryAfterSeconds ?? 0) >= 10 || update.quotaScope == "daily")
                self.isRateLimitWaiting = longWait
            }
        }

        extractionTask = Task { [weak self] in
            do {
                let detached = Task.detached(priority: .userInitiated) {
                    try await Stage2Runner.run(
                        request: request,
                        processBox: processBox,
                        onProgress: progressHandler
                    )
                }
                let outcome = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateTreeAndClear()
                }
                guard let self else { return }
                self.finishStage2Extraction(jobUID: jobUID, outcome: outcome, error: nil)
            } catch is CancellationError {
                guard let self else { return }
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
                guard let self else { return }
                self.finishStage2Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    private func finishStage2Extraction(
        jobUID: UUID,
        outcome: Stage2RunOutcome?,
        error: Error?
    ) {
        extractionTask = nil
        isRateLimitWaiting = false
        isExtracting = false
        activeRunningStage = nil
        extractionProgressText = ""
        extractionProgressFraction = 0

        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else {
            cacheRevision &+= 1
            return
        }

        if let error {
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 2 failed"
        } else if let outcome {
            if outcome.wasCancelled {
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else if outcome.pausedRateLimited {
                if !outcome.cues.isEmpty {
                    applyStage2Outputs(outcome.cues, to: job)
                }
                job.status = .pausedRateLimited
                let savedMsg = "Paused after \(outcome.batchesProcessed) / \(outcome.totalBatches) sheets (saved on disk). Resume whenever quota resets."
                job.activeStageSummary = "Paused (Rate Limited — \(outcome.batchesProcessed)/\(outcome.totalBatches) sheets)"
                rateLimitStatusMessage = savedMsg
                rateLimitPausedJobUID = job.uid
                rateLimitPausedStage = .stage2VisionOCR
            } else {
                if let updatedStage1 = outcome.updatedStage1Cues {
                    syncUpdatedRecrops(updatedStage1, for: job)
                }
                applyStage2Outputs(outcome.cues, to: job)
                var remainingStale = job.staleStages
                remainingStale.remove(.stage2VisionOCR)
                job.staleStages = remainingStale
                job.status = .completed
                let noiseCount = outcome.cues.filter(\.isSourceHardsubOrNoise).count
                let typesetCount = outcome.cues.filter(\.isTypeset).count
                var details = ["\(outcome.cues.count) cues"]
                if typesetCount > 0 { details.append("\(typesetCount) typeset") }
                if noiseCount > 0 { details.append("\(noiseCount) noise") }
                if outcome.recroppedCueCount > 0 { details.append("\(outcome.recroppedCueCount) re-cropped") }
                if outcome.confirmedProbeCount > 0 { details.append("\(outcome.confirmedProbeCount) missed recovered") }
                job.activeStageSummary = "Stage 2 complete (\(details.joined(separator: ", ")))"
            }
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()
    }

    private func syncUpdatedRecrops(_ updatedStage1: [CachedStage1Cue], for job: ExtractionJob) {
        let cues = fetchCues().filter { $0.jobUID == job.uid }
        let byID = Dictionary(uniqueKeysWithValues: cues.map { ($0.uid, $0) })
        for item in updatedStage1 {
            if let cue = byID[item.id] {
                cue.index = item.index
                if let filename = item.cropFilename, !filename.isEmpty {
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
                    cropFilename: item.cropFilename ?? "",
                    effectiveCropRect: item.effectiveCropRect,
                    wasAutoExpanded: item.wasAutoExpanded
                )
                container.mainContext.insert(newCue)
            }
        }
        job.cueCount = updatedStage1.count
    }

    func applyStage2Outputs(_ outputs: [CachedStage2Cue], to job: ExtractionJob) {
        let cues = fetchCues().filter { $0.jobUID == job.uid }
        let byID = Dictionary(uniqueKeysWithValues: cues.map { ($0.uid.uuidString, $0) })

        for output in outputs {
            guard let cue = byID[output.id] else { continue }
            cue.engineBText = output.text
            cue.editedText = output.text
            cue.isItalic = output.italic
            cue.isDualSpeaker = output.isDualSpeaker
            cue.secondaryText = output.secondaryText ?? ""
            cue.isNoise = output.isSourceHardsubOrNoise
            cue.noiseReason = output.noiseReason ?? ""
            cue.isTextClipped = output.isTextClipped
            cue.isTypeset = output.isTypeset
            cue.typesetCategory = output.typesetCategory ?? ""
            cue.textColorHex = output.textColorHex ?? ""
            cue.stage2Confidence = output.confidence

            var reasons: [String] = []
            if cue.isMissingLineProbe {
                reasons.append("Missed-Line Probe")
            }
            if output.isDualSpeaker {
                reasons.append("Dual Speaker")
            }
            if output.isSourceHardsubOrNoise {
                reasons.append("Source Hardsub / Noise")
            }
            if output.isTextClipped {
                reasons.append("Clipped Text")
            }
            let sim = CueClusterer.textSimilarity(cue.engineAText, output.text)
            if !cue.engineAText.isEmpty && !output.text.isEmpty && sim < 0.85 && !output.isSourceHardsubOrNoise {
                reasons.append("OCR Mismatch")
            }
            cue.flagReasonsRaw = reasons.joined(separator: "|")
            cue.isVerified = reasons.isEmpty && output.confidence >= 0.90 && !output.isSourceHardsubOrNoise
        }

        job.flaggedCount = cues.filter(\.isFlagged).count
        try? container.mainContext.save()
    }

    // MARK: - S-021 Stage 2.5 STT Enrichment & Timestamp Alignment Lifecycle

    func startStage25Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        guard !isExtracting else { return }
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }

        extractionErrorMessage = nil
        rateLimitStatusMessage = nil
        if rateLimitPausedJobUID == jobUID {
            rateLimitPausedJobUID = nil
        }

        let inputs = stageCacheInputs(for: job)
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let currentStates = stageCacheStates(for: job)

        if !forceRerun,
           currentStates[.stage25Enrichment] == .cached,
           let cachedEnriched = stageCache.loadStage25Enrichment(jobUID: jobUID)
        {
            applyStage25Enrichment(cachedEnriched, to: job)
            job.status = .completed
            job.activeStageSummary = "Reused Stage 2.5 enrichment cache (\(cachedEnriched.count) segments)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        guard let sttSegments = stageCache.loadStage15STT(jobUID: jobUID), !sttSegments.isEmpty else {
            extractionErrorMessage = Stage25RunnerError.missingStage15Segments.localizedDescription
            return
        }

        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }

        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            extractionErrorMessage = Stage25RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }

        let remoteServer = inputs.engines.translatorEngine == .remoteLAN
            ? engines.remoteServer(id: inputs.engines.stage25RemoteServerID)
            : nil
        let resolvedBaseURL: String? = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        if mockBatchResponses == nil {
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
                for (k, v) in secrets {
                    launch.environmentOverrides[k] = v
                }
            } catch {
                extractionErrorMessage = error.localizedDescription
                return
            }
        }

        var fallbackEngine: String? = nil
        var fallbackModel: String? = nil
        var fallbackBaseURL: String? = nil
        if inputs.engines.translatorEngine == .cloudLLM && inputs.engines.geminiDailyQuotaAction == .fallbackLocalOrLAN {
            if let lan = engines.remoteServersForVisionLLM.first {
                fallbackEngine = TranslatorEngine.remoteLAN.rawValue
                fallbackModel = lan.discoveredModels.first ?? TranslatorEngine.remoteLAN.recommendedModels.first
                fallbackBaseURL = RemoteServerDiscovery.inferenceBaseURL(for: lan)
                if let token = engines.readRemoteServerToken(for: lan), !token.isEmpty {
                    launch.environmentOverrides["REMOTE_LAN_API_KEY"] = token
                }
            } else {
                fallbackEngine = TranslatorEngine.localLLM.rawValue
                fallbackModel = modelCache.recommendedVisionModelID
            }
        }

        let request = Stage25RunRequest(
            jobUID: job.uid,
            sttSegments: sttSegments,
            preset: inputs.preset,
            engines: inputs.engines,
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: fallbackEngine,
            fallbackModel: fallbackModel,
            fallbackBaseURL: fallbackBaseURL,
            launchConfiguration: launch,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage25Fingerprint: fingerprints.stage25,
            mockBatchResponses: mockBatchResponses
        )

        isExtracting = true
        activeRunningStage = .stage25Enrichment
        extractionProgressFraction = 0
        extractionProgressText = "Preparing Stage 2.5 STT Enrichment…"
        job.status = .extracting
        job.activeStageSummary = "Running Stage 2.5 STT Enrichment…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = workerProcessBox
        let progressHandler: @Sendable (Stage25ProgressUpdate) -> Void = { [weak self] update in
            Task { @MainActor in
                guard let self, self.isExtracting else { return }
                self.extractionProgressFraction = update.fraction
                self.extractionProgressText = update.message
                let longWait = update.isRateLimited && ((update.retryAfterSeconds ?? 0) >= 10 || update.quotaScope == "daily")
                self.isRateLimitWaiting = longWait
            }
        }

        extractionTask = Task { [weak self] in
            do {
                let detached = Task.detached(priority: .userInitiated) {
                    try await Stage25Runner.run(
                        request: request,
                        processBox: processBox,
                        onProgress: progressHandler
                    )
                }
                let outcome = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateTreeAndClear()
                }
                guard let self else { return }
                self.finishStage25Extraction(jobUID: jobUID, outcome: outcome, error: nil)
            } catch is CancellationError {
                guard let self else { return }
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
                guard let self else { return }
                self.finishStage25Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    private func finishStage25Extraction(
        jobUID: UUID,
        outcome: Stage25RunOutcome?,
        error: Error?
    ) {
        extractionTask = nil
        isRateLimitWaiting = false
        isExtracting = false
        activeRunningStage = nil
        extractionProgressText = ""
        extractionProgressFraction = 0

        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else {
            cacheRevision &+= 1
            return
        }

        if let error {
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 2.5 Enrichment failed"
        } else if let outcome {
            if outcome.wasCancelled {
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else if outcome.pausedRateLimited {
                if !outcome.segments.isEmpty {
                    applyStage25Enrichment(outcome.segments, to: job)
                }
                job.status = .pausedRateLimited
                let savedMsg = "Paused after \(outcome.batchesProcessed) / \(outcome.totalBatches) enrichment batches (saved on disk). Resume whenever quota resets."
                job.activeStageSummary = "Paused (Rate Limited — \(outcome.batchesProcessed)/\(outcome.totalBatches) batches)"
                rateLimitStatusMessage = savedMsg
                rateLimitPausedJobUID = job.uid
                rateLimitPausedStage = .stage25Enrichment
            } else {
                applyStage25Enrichment(outcome.segments, to: job)
                var remainingStale = job.staleStages
                remainingStale.remove(.stage25Enrichment)
                job.staleStages = remainingStale
                job.status = .completed
                job.activeStageSummary = "Stage 2.5 complete (\(outcome.segments.count) enriched segments)"
            }
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()
    }

    /// Aligns enriched Stage 2.5 STT segments to every `SubtitleCue` by timestamp and flags obvious
    /// OCR-vs-STT meaning divergences with `"STT Meaning Divergence"`.
    func applyStage25Enrichment(_ segments: [CachedEnrichedSTTSegment], to job: ExtractionJob) {
        let cues = fetchCues().filter { $0.jobUID == job.uid }
        for cue in cues {
            let aligned = STTTimestampAligner.align(
                cueStartMs: cue.startMs,
                cueEndMs: cue.endMs,
                segments: segments
            )
            cue.sttOriginal = aligned.original
            cue.sttRomanized = aligned.romanized
            cue.sttEnglish = aligned.english

            let ocrText = cue.editedText.isEmpty ? (cue.engineBText.isEmpty ? cue.engineAText : cue.engineBText) : cue.editedText
            let diverged = !cue.isNoise && STTTimestampAligner.detectMeaningDivergence(
                ocrEnglish: ocrText,
                sttEnglish: aligned.english
            )
            var reasons = cue.flagReasons.filter { $0 != "STT Meaning Divergence" }
            if diverged {
                reasons.append("STT Meaning Divergence")
                cue.isVerified = false
            }
            cue.flagReasonsRaw = reasons.joined(separator: "|")
        }
        job.flaggedCount = cues.filter(\.isFlagged).count
        try? container.mainContext.save()
    }

    // MARK: - S-022 Optional Stage 3.5 Translation / Idiom QA & Release Notes

    func startStage35Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        guard !isExtracting else { return }
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }

        extractionErrorMessage = nil
        rateLimitStatusMessage = nil
        if rateLimitPausedJobUID == jobUID {
            rateLimitPausedJobUID = nil
        }

        let inputs = stageCacheInputs(for: job)
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let currentStates = stageCacheStates(for: job)

        if !forceRerun,
           currentStates[.stage35TranslationQA] == .cached,
           let cachedQA = stageCache.loadStage35QA(jobUID: jobUID)
        {
            applyStage35QASuggestions(cachedQA, to: job)
            job.status = .completed
            job.activeStageSummary = "Reused Stage 3.5 QA cache (\(cachedQA.count) advisory notes)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        let jobCues = fetchCues()
            .filter { $0.jobUID == jobUID && !$0.isNoise }
            .sorted { $0.index < $1.index }
        guard !jobCues.isEmpty else {
            extractionErrorMessage = Stage35RunnerError.missingCues.localizedDescription
            return
        }

        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }

        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            extractionErrorMessage = Stage35RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }

        let remoteServer = inputs.engines.stage35Engine == .remoteLAN
            ? engines.remoteServer(id: inputs.engines.stage35RemoteServerID)
            : nil
        let resolvedBaseURL: String? = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        if mockBatchResponses == nil {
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
                for (k, v) in secrets {
                    launch.environmentOverrides[k] = v
                }
            } catch {
                extractionErrorMessage = error.localizedDescription
                return
            }
        }

        var fallbackEngine: String? = nil
        var fallbackModel: String? = nil
        var fallbackBaseURL: String? = nil
        if inputs.engines.stage35Engine == .geminiAPI && inputs.engines.geminiDailyQuotaAction == .fallbackLocalOrLAN {
            if let lan = engines.remoteServersForVisionLLM.first {
                fallbackEngine = Stage35QAEngine.remoteLAN.rawValue
                fallbackModel = lan.discoveredModels.first ?? Stage35QAEngine.remoteLAN.recommendedModels.first
                fallbackBaseURL = RemoteServerDiscovery.inferenceBaseURL(for: lan)
                if let token = engines.readRemoteServerToken(for: lan), !token.isEmpty {
                    launch.environmentOverrides["REMOTE_LAN_API_KEY"] = token
                }
            } else {
                fallbackEngine = Stage35QAEngine.localLLM.rawValue
                fallbackModel = modelCache.recommendedVisionModelID
            }
        }

        let qaInputs = jobCues.map { cue in
            WorkerQACueInput(
                id: cue.uid.uuidString,
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                ocrText: cue.editedText.isEmpty ? (cue.engineBText.isEmpty ? cue.engineAText : cue.engineBText) : cue.editedText,
                sttOriginal: cue.sttOriginal,
                sttRomanized: cue.sttRomanized,
                sttEnglish: cue.sttEnglish
            )
        }

        let request = Stage35RunRequest(
            jobUID: job.uid,
            cues: qaInputs,
            preset: inputs.preset,
            engines: inputs.engines,
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: fallbackEngine,
            fallbackModel: fallbackModel,
            fallbackBaseURL: fallbackBaseURL,
            launchConfiguration: launch,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage35Fingerprint: fingerprints.stage35,
            mockBatchResponses: mockBatchResponses
        )

        isExtracting = true
        activeRunningStage = .stage35TranslationQA
        extractionProgressFraction = 0
        extractionProgressText = "Preparing Stage 3.5 Translation QA…"
        job.status = .extracting
        job.activeStageSummary = "Running Stage 3.5 Translation QA…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        let processBox = workerProcessBox
        let progressHandler: @Sendable (Stage35ProgressUpdate) -> Void = { [weak self] update in
            Task { @MainActor in
                guard let self, self.isExtracting else { return }
                self.extractionProgressFraction = update.fraction
                self.extractionProgressText = update.message
                let longWait = update.isRateLimited && ((update.retryAfterSeconds ?? 0) >= 10 || update.quotaScope == "daily")
                self.isRateLimitWaiting = longWait
            }
        }

        extractionTask = Task { [weak self] in
            do {
                let detached = Task.detached(priority: .userInitiated) {
                    try await Stage35Runner.run(
                        request: request,
                        processBox: processBox,
                        onProgress: progressHandler
                    )
                }
                let outcome = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateTreeAndClear()
                }
                guard let self else { return }
                self.finishStage35Extraction(jobUID: jobUID, outcome: outcome, error: nil)
            } catch is CancellationError {
                guard let self else { return }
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
                guard let self else { return }
                self.finishStage35Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    private func finishStage35Extraction(
        jobUID: UUID,
        outcome: Stage35RunOutcome?,
        error: Error?
    ) {
        extractionTask = nil
        isRateLimitWaiting = false
        isExtracting = false
        activeRunningStage = nil
        extractionProgressText = ""
        extractionProgressFraction = 0

        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else {
            cacheRevision &+= 1
            return
        }

        if let error {
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 3.5 QA failed"
        } else if let outcome {
            if outcome.wasCancelled {
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else if outcome.pausedRateLimited {
                if !outcome.suggestions.isEmpty {
                    applyStage35QASuggestions(outcome.suggestions, to: job)
                }
                job.status = .pausedRateLimited
                let savedMsg = "Paused after \(outcome.batchesProcessed) / \(outcome.totalBatches) QA batches (saved on disk). Resume whenever quota resets."
                job.activeStageSummary = "Paused (Rate Limited — \(outcome.batchesProcessed)/\(outcome.totalBatches) batches)"
                rateLimitStatusMessage = savedMsg
                rateLimitPausedJobUID = job.uid
                rateLimitPausedStage = .stage35TranslationQA
            } else {
                applyStage35QASuggestions(outcome.suggestions, to: job)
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
    func applyStage35QASuggestions(_ suggestions: [CachedStage35QASuggestion], to job: ExtractionJob) {
        let cues = fetchCues().filter { $0.jobUID == job.uid }
        let byCueID = Dictionary(uniqueKeysWithValues: suggestions.map { ($0.cueID, $0) })

        for cue in cues {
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

    /// Explicitly accepts a user-approved translation edit (either the AI QA suggestion or a manual revision),
    /// updates `cue.editedText`, and logs `(timestamp, original, revised, audioContext, rationale)` for
    /// `<filename>_release_notes.md`.
    @discardableResult
    func acceptQASuggestion(
        for cueUID: UUID,
        in jobUID: UUID,
        revisedTextOverride: String? = nil,
        rationaleOverride: String? = nil
    ) -> TranslationRevisionEntry? {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }),
              let cue = fetchCues().first(where: { $0.uid == cueUID && $0.jobUID == jobUID })
        else { return nil }

        let originalText = cue.editedText
        let revisedText = (revisedTextOverride ?? cue.qaSuggestion).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !revisedText.isEmpty, revisedText != originalText else { return nil }

        let rationale = (rationaleOverride ?? (cue.qaFlagReason.isEmpty ? "User-approved translation revision" : cue.qaFlagReason))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let audioContext = [cue.sttOriginal, cue.sttEnglish]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " / ")

        let entry = TranslationRevisionEntry(
            cueID: cue.uid,
            timestampMs: cue.startMs,
            originalText: originalText,
            revisedText: revisedText,
            audioContext: audioContext,
            rationale: rationale
        )

        cue.editedText = revisedText
        cue.qaFlagReason = ""
        cue.qaSuggestion = ""
        cue.qaSuggestionIsAI = false
        cue.qaNote = ""
        cue.flagReasonsRaw = cue.flagReasons.filter { $0 != "Translation QA" }.joined(separator: "|")

        var revisions = job.translationRevisions
        revisions.append(entry)
        job.translationRevisions = revisions
        job.flaggedCount = fetchCues().filter { $0.jobUID == jobUID && $0.isFlagged }.count

        try? stageCache.saveTranslationRevisions(revisions, jobUID: jobUID)
        try? container.mainContext.save()
        return entry
    }

    func renderReleaseNotesMarkdown(for jobUID: UUID) -> String {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return "" }
        let preset = resolvedPreset(for: job)
        return ReleaseNotesBuilder.renderMarkdown(
            jobTitle: job.title,
            presetName: preset?.name ?? job.presetName,
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            revisions: job.translationRevisions
        )
    }
}
