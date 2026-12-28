import Foundation
import MultiLockOnSystemKit
import SwiftData

/// FFmpeg scan and recrop readers use blocking pipe APIs. Give those runs and their
/// structured child tasks a concurrent Dispatch queue, separate from Swift's shared pool.
nonisolated final class MediaScanExecutor: TaskExecutor {
    static let shared = MediaScanExecutor()
    private let queue = DispatchQueue(label: "com.mobiusgt.multi-lock-on-system.media", qos: .userInitiated, attributes: .concurrent)

    func enqueue(_ job: consuming ExecutorJob) {
        let pending = UnownedJob(job)
        queue.async { pending.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}

/// Stage 1 cue detection lifecycle, cancellation, unified stage re-run dispatch,
/// rate-limit resume routing, and initial SwiftData cue sync.
extension AppModel {
    // MARK: - S-014 / S-015 Stage 1 Extraction Lifecycle

    func startExtractionForSelectedJob(forceStage1: Bool = false) {
        guard let uid = selectedJobUID ?? firstJob()?.uid,
              fetchJob(uid: uid)?.isOfflineSample != true
        else { return }
        startStage1Extraction(for: uid, forceRerun: forceStage1)
    }

    func startStage1Extraction(
        for jobUID: UUID,
        forceRerun: Bool = false,
        launchOverride: WorkerLaunchConfiguration? = nil,
        allowOverwriteImportedLines: Bool = false
    ) {
        if let job = fetchJob(uid: jobUID), job.hasImportedSubtitleSource, !job.hasAudioMedia {
            extractionErrorMessage = "Attach a video file before running Stage 1 extraction."
            return
        }
        if guardStageAgainstOverwritingImportedLines(
            stage: .stage1CueDetection,
            jobUID: jobUID,
            allowOverwriteImportedLines: allowOverwriteImportedLines,
            proceed: { [weak self] in
                self?.startStage1Extraction(
                    for: jobUID,
                    forceRerun: forceRerun,
                    launchOverride: launchOverride,
                    allowOverwriteImportedLines: true
                )
            }
        ) {
            return
        }
        prepareStage(.stage1CueDetection, jobUID: jobUID, forceRerun: forceRerun) { model, prepared in
            model.launchStage1(jobUID: jobUID, prepared: prepared,
                launchOverride: launchOverride)
        }
    }

    private func launchStage1(
        jobUID: UUID, prepared: StagePreparation, launchOverride: WorkerLaunchConfiguration?
    ) {
        guard let job = fetchJob(uid: jobUID) else { return }

        extractionRunToken &+= 1
        let token = extractionRunToken
        extractionErrorMessage = nil
        let inputs = prepared.inputs
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)

        // Reuse valid cached Stage 1 cues immediately without spawning ffmpeg/worker unless forced.
        if let cachedCues = prepared.stage1 {
            // Replaying upstream caches must not destroy a partially reviewed episode.
            if !hasCues(for: job.uid) { syncSubtitleCues(from: cachedCues, for: job) }
            job.status = .completed
            job.activeStageSummary = "Reused Stage 1 cache (\(cachedCues.count) cues)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        let checkpoint = capturePipeline.visionCheckpoints[jobUID].flatMap {
            $0.fingerprint == fingerprints.stage1 && capturePipeline.pausedDuringStage[jobUID] == .stage1CueDetection ? $0 : nil
        } ?? VisionCheckpoint(fingerprints.stage1)
        capturePipeline.visionCheckpoints[jobUID] = checkpoint

        // S-028: DVD VobSub / VOB+IFO / VIDEO_TS bitmap subtitle inputs bypass FFmpeg video frame
        // scanning completely — decode SPU bitmaps directly + Apple Vision Engine A.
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
                subtitleTrackLanguage: job.resolvedBitmapSubtitleLanguage,
                subtitleTrackLabel: job.dvdSubtitleTrackLabel.isEmpty ? nil : job.dvdSubtitleTrackLabel,
                presetOCRLanguage: inputs.preset.subtitleOCRLanguage,
                customWords: Stage1VisionSupport.buildCustomWords(from: inputs.preset),
                titleNumber: job.dvdTitleNumber,
                forcedOnly: job.forcedSubtitlesOnly,
                ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath,
                launchConfiguration: launch,
                cacheRootDirectory: presetAssetsRootDirectory,
                stage1Fingerprint: fingerprints.stage1
            )

            isExtracting = true
            activeRunningStage = .stage1CueDetection
            activityCenter.extraction?.report("Decoding DVD bitmap subtitles…")
            capturePipeline.beginStage(.stage1CueDetection, jobUID: jobUID)
            activityCenter.extraction?.report(fraction: capturePipeline.stageFraction, estimate: false)
            job.status = .extracting
            job.activeStageSummary = "Decoding DVD bitmaps…"
            try? container.mainContext.save()
            cacheRevision &+= 1

            extractionJobUID = jobUID
            let processBox = workerProcessBox
            let progressHandler: @Sendable (Stage1ProgressUpdate) -> Void = { [weak self] update in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.extractionRunToken == token, self.isExtracting else { return }
                    self.reportExtraction(update.message, fraction: update.fraction, completion: update.completion)
                }
            }
            extractionTask = Task { [weak self] in
                guard !Task.isCancelled, self?.extractionRunToken == token else { return }
                do {
                    let detached = Task.detached(priority: .userInitiated) {
                        try await Stage1BitmapRunner.run(
                            request: bitmapRequest,
                            processBox: processBox,
                            checkpoint: checkpoint, onProgress: progressHandler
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
        activityCenter.extraction?.report("Preparing Stage 1 scan…")
        capturePipeline.beginStage(.stage1CueDetection, jobUID: jobUID)
        activityCenter.extraction?.report(fraction: capturePipeline.stageFraction, estimate: false)
        job.status = .extracting
        job.activeStageSummary = "Scanning Stage 1…"
        try? container.mainContext.save()
        cacheRevision &+= 1

        extractionJobUID = jobUID
        extractionProcessBox = ActiveProcessBox()
        let processBox = extractionProcessBox
        startScanWatchdog(token: token, usesVision: request.engines.stage1Engine == .appleVision)
        let progressHandler: @Sendable (Stage1ProgressUpdate) -> Void = { [weak self] update in
            DispatchQueue.main.async { [weak self] in
                self?.receiveScanProgress(update, token: token)
            }
        }
        extractionTask = Task { [weak self] in
            guard !Task.isCancelled, self?.extractionRunToken == token else { return }
            do {
                let detached = Task.detached(executorPreference: MediaScanExecutor.shared, priority: .userInitiated) {
                    try await Stage1Runner.run(
                        request: request,
                        processBox: processBox,
                        checkpoint: checkpoint, onProgress: progressHandler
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

    func receiveScanProgress(_ update: Stage1ProgressUpdate, token: UInt64) {
        guard extractionRunToken == token, isExtracting else { return }
        let previous = scanTimeout?.deadline
        scanTimeout?.observe(update.watchdogEvent, now: .now)
        // The first real frame or cue shortens the startup sleep. Later progress can extend the existing timer
        // without creating a task for every frame.
        if let previous, let deadline = scanTimeout?.deadline, deadline < previous { armScanWatchdog(token: token) }
        reportExtraction(update.message, fraction: update.fraction, completion: update.completion)
    }

    func startScanWatchdog(token: UInt64, usesVision: Bool) {
        scanTimeout = Stage1Watchdog(now: .now, usesVision: usesVision, limits: scanTimeLimits)
        armScanWatchdog(token: token)
    }

    private func armScanWatchdog(token: UInt64) {
        scanWatchdog?.cancel()
        scanWatchdog = Task { [weak self] in
            while let deadline = self?.scanTimeout?.deadline {
                do {
                    try await Task.sleep(until: deadline, clock: .suspending)
                    if let pause = self?.scanTimeout?.lastCheck { try await Task.sleep(for: pause, clock: .suspending) }
                } catch { return }
                guard !Task.isCancelled, let self, self.extractionRunToken == token,
                      let timer = self.scanTimeout else { return }
                // Progress during the pause moved the deadline, so wait for the new one.
                guard timer.deadline == deadline, timer.expired(now: .now) else { continue }
                self.extractionErrorMessage = "Stage 1 stopped after \(timer.allowance.components.seconds) seconds without scan progress."
                self.stopExtraction()
                return
            }
        }
    }

    private func cancelScanWatchdog() {
        scanWatchdog?.cancel()
        scanWatchdog = nil
        scanTimeout?.cancel()
        scanTimeout = nil
    }

    func pauseExtraction() {
        guard isExtracting, let uid = extractionJobUID, let stage = activeRunningStage,
              let job = fetchJob(uid: uid) else { return }
        capturePipeline.pause(stage, jobUID: uid)
        if isBatchRunning {
            batchTask?.cancel()
            activityCenter.closeBatch()
            batchTask = nil
            isBatchRunning = false
            isBatchPausedAfterCurrent = false
            persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "Paused during \(stage.title)")
        }
        // All worker completions follow an atomic checkpoint write. Invalidate
        // callbacks before cancellation. prepareStage awaits this task on resume.
        stopExtraction()
        job.status = .queued
        job.activeStageSummary = "Paused during \(stage.title)"
        extractionErrorMessage = nil
        try? container.mainContext.save()
        syncMenuState()
    }

    func stopExtraction() {
        cancelScanWatchdog()
        extractionRunToken &+= 1
        let stoppedJobUID = extractionJobUID ?? selectedJobUID
        extractionJobUID = nil
        extractionTask?.cancel()
        extractionProcessBox.terminateAndClear()
        workerProcessBox.terminateTreeAndClear()
        extractionProcessBox = ActiveProcessBox()
        workerProcessBox = WorkerProcessBox()
        isRateLimitWaiting = false
        if isExtracting {
            if let stage = activeRunningStage, let uid = stoppedJobUID {
                capturePipeline.finishStage(stage, jobUID: uid, succeeded: false, failed: false)
            }
            capturePipeline.cancelPauseAfterCurrentStage()
            isExtracting = false
            activeRunningStage = nil
            endExtractionActivity()
            if let uid = stoppedJobUID, let job = fetchJob(uid: uid), job.status == .extracting {
                job.status = .queued
                job.activeStageSummary = "Stopped"
                try? container.mainContext.save()
            }
            cacheRevision &+= 1
        }
    }

    func waitForExtraction() async {
        // Cache preparation hands off to a runner, or completes directly on a cache hit.
        while let task = extractionTask {
            await task.value
            if task.isCancelled || Task.isCancelled { return }
        }
    }

    private func finishStage1Extraction(
        jobUID: UUID,
        outcome: Stage1RunOutcome?,
        error: Error?
    ) {
        cancelScanWatchdog()
        capturePipeline.visionCheckpoints[jobUID] = nil
        extractionRunToken &+= 1
        extractionJobUID = nil
        extractionTask = nil
        isExtracting = false
        activeRunningStage = nil
        defer { endExtractionActivity() }

        guard let job = fetchJob(uid: jobUID) else {
            cacheRevision &+= 1
            return
        }

        if let error {
            capturePipeline.finishStage(.stage1CueDetection, jobUID: jobUID, succeeded: false, failed: true, clearPendingPause: !isBatchRunning)
            extractionErrorMessage = error.localizedDescription
            job.status = .failed
            job.activeStageSummary = "Stage 1 failed"
        } else if let outcome {
            if outcome.wasCancelled {
                capturePipeline.finishStage(.stage1CueDetection, jobUID: jobUID, succeeded: false, failed: false, clearPendingPause: !isBatchRunning)
                job.status = .queued
                job.activeStageSummary = "Stopped"
            } else {
                capturePipeline.finishStage(.stage1CueDetection, jobUID: jobUID, succeeded: true, failed: false, clearPendingPause: !isBatchRunning)
                syncSubtitleCues(from: outcome.cues, for: job)
                var remainingStale = job.staleStages
                remainingStale.remove(.stage1CueDetection)
                job.staleStages = remainingStale
                job.status = .completed
                let expandedCount = outcome.cues.filter(\.wasAutoExpanded).count
                var details = ["\(outcome.cues.count) cues"]
                if expandedCount > 0 { details.append("\(expandedCount) auto-expanded") }
                if outcome.filteredNoiseCount > 0 { details.append("\(outcome.filteredNoiseCount) noise filtered") }
                job.activeStageSummary = "Stage 1 complete (\(details.joined(separator: ", ")))"
            }
        }
        try? container.mainContext.save()
        cacheRevision &+= 1
        syncMenuState()
        // With Stage 2, its text decides.
        if !isBatchRunning, job.status == .completed, !job.enableStage2VLM { handlePostExtractionSongDetection(for: jobUID) }
    }

    func syncSubtitleCues(from cached: [CachedStage1Cue], for job: ExtractionJob) {
        flushPendingCueEdits()
        seasonThemeNotices[job.uid] = nil
        themeLyricsNotices[job.uid] = nil
        subReviewTools.showSongs.clearJob(job.uid)
        let existing = fetchCues(for: job.uid)
        for cue in existing {
            container.mainContext.delete(cue)
        }
        job.importedSubtitleDocument = nil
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
            if !job.inputSourceKind.isBitmapSubtitle {
                cue.stage2Confidence = item.confidence
                cue.visionDraft = job.enableStage2VLM && !item.rawText.isEmpty
                if !job.enableStage2VLM { cue.flagLowVisionConfidence() }
            }
            cue.isTypesetSweepProbe = item.isTypesetSweepProbe
            cue.typesetBounds = item.typesetBounds
            cue.isForced = item.isForced
            if item.isTypeset || item.isTypesetSweepProbe {
                cue.isTypeset = true
            }
            container.mainContext.insert(cue)
        }
        job.cueCount = cached.count
        suppressShowNoise(in: job)
        checkOCRText(for: job.uid)
        job.flaggedCount = fetchCues(for: job.uid).count { $0.isFlagged || ($0.isTextClipped && !$0.isNoise) }
        try? container.mainContext.save()
        syncMenuState()
    }

    // MARK: - Unified Stage Re-Run & Rate-Limit Resume Dispatchers

    func rerunFromStage(_ stage: PipelineStage, for jobUID: UUID) {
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
