import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Stage 1 cue detection lifecycle, cancellation, unified stage re-run dispatch,
/// rate-limit resume routing, and initial SwiftData cue sync.
extension AppModel {
    // MARK: - S-014 / S-015 Stage 1 Extraction Lifecycle

    func startExtractionForSelectedJob(forceStage1: Bool = false) {
        guard let uid = selectedJobUID ?? fetchJobs().first?.uid else { return }
        startStage1Extraction(for: uid, forceRerun: forceStage1)
    }

    func startStage1Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil
    ) {
        guard !isExtracting else { return }
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }

        extractionRunToken &+= 1
        let token = extractionRunToken
        let previousTask = extractionTask
        extractionErrorMessage = nil
        let inputs = stageCacheInputs(for: job)
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let currentStates = stageCacheStates(for: job)

        // Reuse valid cached Stage 1 cues immediately without spawning ffmpeg/worker unless forced.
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

        // S-028: DVD VobSub / VOB+IFO / VIDEO_TS bitmap subtitle inputs bypass FFmpeg video frame
        // scanning & BoundaryRefiner completely — decode SPU bitmaps directly + Apple Vision Engine A.
        if job.inputSourceKind.isBitmapSubtitle {
            if launchOverride == nil {
                workerSync.syncSourcesOnLaunch()
            }
            let uvPath = dependencies.probes[.uv]?.executablePath
            guard let launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
                extractionErrorMessage = Stage1BitmapRunnerError.workerEnvironmentUnavailable.localizedDescription
                return
            }

            let bitmapRequest = Stage1BitmapRunRequest(
                jobUID: job.uid,
                sourceKind: job.inputSourceKind,
                sourcePath: job.sourcePath,
                companionSubPath: job.companionSubPath.isEmpty ? nil : job.companionSubPath,
                companionIFOPath: job.companionIFOPath.isEmpty ? nil : job.companionIFOPath,
                subtitleStreamID: job.dvdSubtitleStreamID,
                subtitleTrackIndex: job.selectedSubtitleTrackIndex,
                subtitleCodec: job.selectedSubtitleCodec,
                titleNumber: job.dvdTitleNumber,
                forcedOnly: job.forcedSubtitlesOnly,
                ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath,
                launchConfiguration: launch,
                cacheRootDirectory: presetAssetsRootDirectory,
                stage1Fingerprint: fingerprints.stage1
            )

            isExtracting = true
            activeRunningStage = .stage1CueDetection
            extractionProgressFraction = 0
            extractionProgressText = "Decoding DVD bitmap subtitles…"
            job.status = .extracting
            job.activeStageSummary = "Decoding DVD bitmaps…"
            try? container.mainContext.save()
            cacheRevision &+= 1

            stage1JobUID = jobUID
            workerProcessBox = WorkerProcessBox()
            let processBox = workerProcessBox
            let progressHandler: @Sendable (Stage1ProgressUpdate) -> Void = { [weak self] update in
                Task { @MainActor in
                    guard let self, self.extractionRunToken == token, self.isExtracting else { return }
                    self.extractionProgressFraction = update.fraction
                    self.extractionProgressText = update.message
                }
            }
            extractionTask = Task { [weak self] in
                await previousTask?.value
                guard !Task.isCancelled, self?.extractionRunToken == token else { return }
                do {
                    let detached = Task.detached(priority: .userInitiated) {
                        try await Stage1BitmapRunner.run(
                            request: bitmapRequest,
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
                    guard let self, self.extractionRunToken == token else { return }
                    self.finishStage1Extraction(jobUID: jobUID, outcome: outcome, error: nil)
                } catch is CancellationError {
                    guard let self, self.extractionRunToken == token else { return }
                    self.finishStage1Extraction(
                        jobUID: jobUID,
                        outcome: Stage1RunOutcome(cues: [], scannedFrames: 0, usedCache: false, wasCancelled: true),
                        error: nil
                    )
                } catch {
                    guard let self, self.extractionRunToken == token else { return }
                    self.finishStage1Extraction(jobUID: jobUID, outcome: nil, error: error)
                }
            }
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
            stage1Fingerprint: fingerprints.stage1,
            probedChapters: job.probedChapters
        )

        isExtracting = true
        activeRunningStage = .stage1CueDetection
        extractionProgressFraction = 0
        extractionProgressText = "Preparing Stage 1 scan…"
        job.status = .extracting
        job.activeStageSummary = "Scanning Stage 1…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        stage1JobUID = jobUID
        extractionProcessBox = ActiveProcessBox()
        let processBox = extractionProcessBox
        let progressHandler: @Sendable (Stage1ProgressUpdate) -> Void = { [weak self] update in
            Task { @MainActor in
                guard let self, self.extractionRunToken == token, self.isExtracting else { return }
                self.extractionProgressFraction = update.fraction
                self.extractionProgressText = update.message
            }
        }
        extractionTask = Task { [weak self] in
            await previousTask?.value
            guard !Task.isCancelled, self?.extractionRunToken == token else { return }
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

                guard let self, self.extractionRunToken == token else { return }
                self.finishStage1Extraction(jobUID: jobUID, outcome: outcome, error: nil)
            } catch is CancellationError {
                guard let self, self.extractionRunToken == token else { return }
                self.finishStage1Extraction(
                    jobUID: jobUID,
                    outcome: Stage1RunOutcome(cues: [], scannedFrames: 0, usedCache: false, wasCancelled: true),
                    error: nil
                )
            } catch {
                guard let self, self.extractionRunToken == token else { return }
                self.finishStage1Extraction(jobUID: jobUID, outcome: nil, error: error)
            }
        }
    }

    func stopExtraction() {
        extractionRunToken &+= 1
        let stoppedJobUID = stage1JobUID ?? selectedJobUID
        stage1JobUID = nil
        extractionTask?.cancel()
        extractionProcessBox.terminateAndClear()
        workerProcessBox.terminateTreeAndClear()
        extractionProcessBox = ActiveProcessBox()
        workerProcessBox = WorkerProcessBox()
        isRateLimitWaiting = false
        if isExtracting {
            isExtracting = false
            activeRunningStage = nil
            extractionProgressText = ""
            extractionProgressFraction = 0
            if let uid = stoppedJobUID, let job = fetchJobs().first(where: { $0.uid == uid }), job.status == .extracting {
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
        extractionRunToken &+= 1
        stage1JobUID = nil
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
            cue.isForced = item.isForced
            if item.isTypeset || item.isTypesetSweepProbe {
                cue.isTypeset = true
            }
            container.mainContext.insert(cue)
        }
        job.cueCount = cached.count
        job.flaggedCount = cached.filter { $0.isTextClipped }.count
        try? container.mainContext.save()
    }

    // MARK: - Unified Stage Re-Run & Rate-Limit Resume Dispatchers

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
}
