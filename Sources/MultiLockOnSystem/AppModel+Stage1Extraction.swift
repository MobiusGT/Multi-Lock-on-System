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
        allowOverwriteImportedLines: Bool = false,
        skipForeignSyncProbe: Bool = false,
        resumingProbe: Bool = false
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
                    allowOverwriteImportedLines: true,
                    skipForeignSyncProbe: skipForeignSyncProbe,
                    resumingProbe: resumingProbe
                )
            }
        ) {
            return
        }
        guard !isExtracting, let job = fetchJob(uid: jobUID), flushPendingCueEdits() else { return }
        if job.sourcePath.isEmpty, job.mediaSourceDescriptor?.primaryPath.hasPrefix("/") == false {
            extractionErrorMessage = "Relink the episode media before extraction."
            return
        }
        if let config = job.foreignReferenceConfig, !config.filePath.hasPrefix("/") {
            extractionErrorMessage = "Relink or remove the foreign reference before extraction."
            return
        }
        capturePipeline.foreignReference.cancelOffsetEstimate()
        let resume = resumingProbe || (!forceRerun && capturePipeline.pausedDuringStage[jobUID] == .stage1CueDetection)
        let saved = resume ? capturePipeline.stage1Baselines[jobUID] : nil
        if resumingProbe && saved == nil {
            rejectStage1Replacement(job)
            return
        }
        let baseline = saved ?? Stage1Baseline(model: self, job: job, replaceImported: allowOverwriteImportedLines)
        prepareStage(.stage1CueDetection, jobUID: jobUID, forceRerun: forceRerun, stage1Baseline: baseline) { model, prepared in
            model.launchStage1(
                jobUID: jobUID,
                prepared: prepared,
                baseline: baseline,
                launchOverride: launchOverride,
                forceRerun: forceRerun,
                allowOverwriteImportedLines: allowOverwriteImportedLines,
                skipForeignSyncProbe: skipForeignSyncProbe
            )
        }
    }

    private func launchStage1(
        jobUID: UUID,
        prepared: StagePreparation,
        baseline: Stage1Baseline,
        launchOverride: WorkerLaunchConfiguration?,
        forceRerun: Bool = false,
        allowOverwriteImportedLines: Bool = false,
        skipForeignSyncProbe: Bool = false
    ) {
        guard let job = fetchJob(uid: jobUID) else { return }

        extractionRunToken &+= 1
        let token = extractionRunToken
        extractionErrorMessage = nil
        let inputs = prepared.inputs
        let cueLocks = baseline.locks
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let foreignConfig = job.foreignReferenceConfig
        let cachedForeignTrack: ForeignReferenceTrack? = foreignConfig.flatMap { cfg in
            if let existing = capturePipeline.foreignReference.loadedTracks[jobUID],
               existing.offsetMs == cfg.offsetMs,
               existing.contentDigest == cfg.contentDigest
            {
                return existing
            }
            return nil
        }

        // Reuse valid cached Stage 1 cues immediately without spawning ffmpeg/worker unless forced.
        if let cachedCues = prepared.stage1 {
            // Replaying upstream caches must not destroy a partially reviewed episode.
            capturePipeline.stage1Baselines[jobUID] = nil
            if !hasCues(for: job.uid) || baseline.replaceImported {
                guard syncSubtitleCues(from: cachedCues, for: job, baseline: baseline) else { return }
            }
            job.status = .completed
            job.activeStageSummary = "Reused Stage 1 cache (\(cachedCues.count) cues)"
            try? container.mainContext.save()
            cacheRevision &+= 1
            return
        }

        var running = baseline
        running.fingerprint = fingerprints.stage1
        capturePipeline.stage1Baselines[jobUID] = running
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

            let baseCustomWords = Stage1VisionSupport.buildCustomWords(from: inputs.preset)
            let jobSourceKind = job.inputSourceKind
            let jobSourcePath = job.sourcePath
            let jobCompanionSub = job.companionSubPath.isEmpty ? nil : job.companionSubPath
            let jobCompanionIFO = job.companionIFOPath.isEmpty ? nil : job.companionIFOPath
            let jobStreamID = job.dvdSubtitleStreamID
            let jobSubTrackIdx = job.selectedSubtitleTrackIndex
            let jobSubCodec = job.selectedSubtitleCodec
            let jobSubLang = job.resolvedBitmapSubtitleLanguage
            let jobSubLabel = job.dvdSubtitleTrackLabel.isEmpty ? nil : job.dvdSubtitleTrackLabel
            let jobTitleNum = job.dvdTitleNumber
            let jobForcedOnly = job.forcedSubtitlesOnly
            let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
            let assetsRoot = presetAssetsRootDirectory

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
                    let detached = Task.detached(priority: .userInitiated) { () async throws -> (Stage1RunOutcome, ForeignReferenceTrack?) in
                        let resolvedTrack: ForeignReferenceTrack?
                        if let cfg = foreignConfig {
                            if let cachedForeignTrack {
                                resolvedTrack = cachedForeignTrack
                            } else {
                                resolvedTrack = try ForeignReferenceGuideEngine.loadAndClassify(
                                    url: URL(fileURLWithPath: cfg.filePath),
                                    offsetMs: cfg.offsetMs
                                )
                            }
                        } else {
                            resolvedTrack = nil
                        }
                        let hints = (foreignConfig?.hintProperNouns == true && resolvedTrack != nil)
                            ? ForeignReferenceGuideEngine.extractProperNouns(from: resolvedTrack!.dialogue)
                            : []
                        let words = ForeignReferenceGuideEngine.supplementedCustomWords(
                            base: baseCustomWords,
                            foreignHints: hints
                        )
                        let bitmapRequest = Stage1BitmapRunRequest(
                            jobUID: jobUID,
                            sourceKind: jobSourceKind,
                            sourcePath: jobSourcePath,
                            companionSubPath: jobCompanionSub,
                            companionIFOPath: jobCompanionIFO,
                            subtitleStreamID: jobStreamID,
                            subtitleTrackIndex: jobSubTrackIdx,
                            subtitleCodec: jobSubCodec,
                            subtitleTrackLanguage: jobSubLang,
                            subtitleTrackLabel: jobSubLabel,
                            presetOCRLanguage: inputs.preset.subtitleOCRLanguage,
                            customWords: words,
                            titleNumber: jobTitleNum,
                            forcedOnly: jobForcedOnly,
                            ffmpegPath: ffmpegPath,
                            launchConfiguration: launch,
                            cacheRootDirectory: assetsRoot,
                            stage1Fingerprint: fingerprints.stage1,
                            foreignReferenceTrack: resolvedTrack,
                            foreignReferenceConfig: foreignConfig
                        )
                        let outcome = try await Stage1Runner.$sourceLocks.withValue(cueLocks) {
                            try await Stage1BitmapRunner.run(
                                request: bitmapRequest,
                                processBox: processBox,
                                checkpoint: checkpoint,
                                onProgress: progressHandler
                            )
                        }
                        return (outcome, resolvedTrack)
                    }
                    let (outcome, resolvedTrack) = try await withTaskCancellationHandler {
                        try await detached.value
                    } onCancel: {
                        detached.cancel()
                        processBox.terminateTreeAndClear()
                    }
                    guard let self, self.extractionRunToken == token else { return }
                    if let resolvedTrack {
                        self.capturePipeline.foreignReference.loadedTracks[jobUID] = resolvedTrack
                    }
                    self.finishStage1Extraction(
                        jobUID: jobUID,
                        outcome: outcome,
                        error: nil,
                        foreignTrack: resolvedTrack
                    )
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

        let jobVideoPath = job.sourcePath
        let jobTitle = job.title
        let jobWidth = max(2, job.videoWidth)
        let jobHeight = max(2, job.videoHeight)
        let jobSAR = job.sampleAspectRatio
        let jobFPS = job.frameRate
        let jobDuration = job.durationSeconds
        let jobChapters = job.probedChapters
        let assetsRoot = presetAssetsRootDirectory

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
        startScanWatchdog(token: token, usesVision: inputs.engines.stage1Engine == .appleVision)
        let progressHandler: @Sendable (Stage1ProgressUpdate) -> Void = { [weak self] update in
            DispatchQueue.main.async { [weak self] in
                self?.receiveScanProgress(update, token: token)
            }
        }
        extractionTask = Task { [weak self] in
            guard !Task.isCancelled, self?.extractionRunToken == token else { return }
            do {
                enum GuidedStage1Result: Sendable {
                    case completed(Stage1RunOutcome, ForeignReferenceTrack?)
                    case syncProbePaused(ForeignSyncProbeResult, ForeignReferenceTrack)
                }

                let detached = Task.detached(executorPreference: MediaScanExecutor.shared, priority: .userInitiated) { () async throws -> GuidedStage1Result in
                    let resolvedTrack: ForeignReferenceTrack?
                    if let cfg = foreignConfig {
                        if let cachedForeignTrack {
                            resolvedTrack = cachedForeignTrack
                        } else {
                            resolvedTrack = try ForeignReferenceGuideEngine.loadAndClassify(
                                url: URL(fileURLWithPath: cfg.filePath),
                                offsetMs: cfg.offsetMs
                            )
                        }
                    } else {
                        resolvedTrack = nil
                    }

                    let hints = (foreignConfig?.hintProperNouns == true && resolvedTrack != nil)
                        ? ForeignReferenceGuideEngine.extractProperNouns(from: resolvedTrack!.dialogue)
                        : []

                    let maxVideoMs = max(1, Int((max(0.1, jobDuration) * 1_000.0).rounded()))
                    let windowRanges: [ClosedRange<Int>]
                    if let cfg = foreignConfig, let track = resolvedTrack, cfg.mode == .windowedScan {
                        windowRanges = ForeignReferenceGuideEngine.windowedScanRanges(
                            for: track.dialogue,
                            maxDurationMs: maxVideoMs
                        )
                    } else {
                        windowRanges = []
                    }

                    // Stage1Runner saves discovery before returning. Defer metadata and mark that
                    // intermediate record unusable until gap rescue and sign import both finish.
                    let needsRescue = resolvedTrack != nil && foreignConfig?.mode != .exactTimingOverlay
                    let request = Stage1RunRequest(
                        jobUID: jobUID,
                        videoPath: jobVideoPath,
                        codedWidth: jobWidth,
                        codedHeight: jobHeight,
                        sampleAspectRatio: jobSAR,
                        frameRate: jobFPS,
                        durationSeconds: jobDuration,
                        preset: inputs.preset,
                        engines: inputs.engines,
                        ffmpegPath: ffmpegPath,
                        cacheRootDirectory: assetsRoot,
                        stage1Fingerprint: needsRescue ? "pending-foreign-rescue" : fingerprints.stage1,
                        probedChapters: jobChapters,
                        foreignReferenceTrack: needsRescue ? nil : resolvedTrack,
                        foreignReferenceConfig: foreignConfig,
                        scanWindowRanges: windowRanges,
                        extraCustomWords: hints,
                        skipSyncProbe: skipForeignSyncProbe
                    )

                    // 21s Requirement 3: Pre-OCR Sync Probe before Exact Timing Overlay.
                    if let cfg = foreignConfig,
                       let track = resolvedTrack,
                       cfg.mode == .exactTimingOverlay,
                       !skipForeignSyncProbe,
                       !track.dialogue.isEmpty
                    {
                        let probe = try await Stage1Runner.runForeignSyncProbe(
                            request: request,
                            track: track,
                            processBox: processBox,
                            onProgress: progressHandler
                        )
                        if probe.shouldWarn {
                            return .syncProbePaused(probe, track)
                        }
                    }

                    let outcome = try await Stage1Runner.$sourceLocks.withValue(cueLocks) {
                        let scan = try await Stage1Runner.run(
                            request: request, processBox: processBox, checkpoint: checkpoint
                        ) { update in
                            if !needsRescue || update.fraction != 1 { progressHandler(update) }
                        }
                        guard needsRescue, !scan.wasCancelled, let track = resolvedTrack, let config = foreignConfig
                        else { return scan }
                        return try await Stage1Runner.finalizeForeignScan(
                            scan, request: request, track: track, config: config, fingerprint: fingerprints.stage1,
                            processBox: processBox, onProgress: progressHandler
                        )
                    }
                    return .completed(outcome, resolvedTrack)
                }
                let result = try await withTaskCancellationHandler {
                    try await detached.value
                } onCancel: {
                    detached.cancel()
                    processBox.terminateAndClear()
                }

                guard let self, self.extractionRunToken == token else { return }
                switch result {
                case .syncProbePaused(let probe, let track):
                    self.capturePipeline.foreignReference.loadedTracks[jobUID] = track
                    self.pauseStage1ForSyncProbeWarning(
                        jobUID: jobUID,
                        jobTitle: jobTitle,
                        probe: probe,
                        currentOffsetMs: foreignConfig?.offsetMs ?? 0,
                        forceRerun: forceRerun,
                        allowOverwriteImportedLines: allowOverwriteImportedLines
                    )
                case .completed(let outcome, let resolvedTrack):
                    if let resolvedTrack {
                        self.capturePipeline.foreignReference.loadedTracks[jobUID] = resolvedTrack
                    }
                    self.finishStage1Extraction(
                        jobUID: jobUID,
                        outcome: outcome,
                        error: nil,
                        foreignTrack: resolvedTrack
                    )
                }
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

    private func pauseStage1ForSyncProbeWarning(
        jobUID: UUID,
        jobTitle: String,
        probe: ForeignSyncProbeResult,
        currentOffsetMs: Int,
        forceRerun: Bool,
        allowOverwriteImportedLines: Bool
    ) {
        cancelScanWatchdog()
        extractionRunToken &+= 1
        extractionJobUID = nil
        extractionTask = nil
        isExtracting = false
        activeRunningStage = nil
        defer { endExtractionActivity() }

        capturePipeline.finishStage(.stage1CueDetection, jobUID: jobUID, succeeded: false, failed: false, clearPendingPause: !isBatchRunning)
        if let job = fetchJob(uid: jobUID) {
            job.status = .queued
            job.activeStageSummary = "Paused: Sync Probe (\(probe.summaryText))"
            try? container.mainContext.save()
        }
        capturePipeline.foreignReference.pendingSyncProbeWarning = PendingForeignSyncProbeWarning(
            jobUID: jobUID,
            jobTitle: jobTitle,
            probeResult: probe,
            currentOffsetMs: currentOffsetMs,
            forceRerun: forceRerun,
            allowOverwriteImportedLines: allowOverwriteImportedLines
        )
        cacheRevision &+= 1
        syncMenuState()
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
        if let stoppedJobUID, capturePipeline.pausedDuringStage[stoppedJobUID] != .stage1CueDetection {
            capturePipeline.stage1Baselines[stoppedJobUID] = nil
        }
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

    func finishStage1Extraction(
        jobUID: UUID,
        outcome: Stage1RunOutcome?,
        error: Error?,
        foreignTrack: ForeignReferenceTrack? = nil
    ) {
        cancelScanWatchdog()
        capturePipeline.visionCheckpoints[jobUID] = nil
        let baseline = capturePipeline.stage1Baselines.removeValue(forKey: jobUID)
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
                guard let baseline,
                      baseline.fingerprint == StageCacheManager.computeFingerprints(inputs: stageCacheInputs(for: job)).stage1
                else {
                    rejectStage1Replacement(job)
                    return
                }
                let track = foreignTrack ?? capturePipeline.foreignReference.loadedTracks[jobUID]
                guard syncSubtitleCues(from: outcome.cues, for: job, baseline: baseline, foreignTrack: track) else { return }
                capturePipeline.finishStage(.stage1CueDetection, jobUID: jobUID, succeeded: true, failed: false, clearPendingPause: !isBatchRunning)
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

    func rejectStage1Replacement(_ job: ExtractionJob, message: String? = nil) {
        capturePipeline.clearPausedState(for: job.uid)
        capturePipeline.finishStage(.stage1CueDetection, jobUID: job.uid, succeeded: false, failed: true)
        job.status = .failed
        job.activeStageSummary = "Stage 1 kept the current lines"
        extractionErrorMessage = message ?? "Stage 1 kept the current lines because they changed, are protected, or the scan returned no lines."
        invalidateStageCache(from: .stage1CueDetection, for: job.uid)
        syncMenuState()
    }

    @discardableResult
    func syncSubtitleCues(
        from cached: [CachedStage1Cue], for job: ExtractionJob,
        baseline: Stage1Baseline? = nil, foreignTrack: ForeignReferenceTrack? = nil
    ) -> Bool {
        guard flushPendingCueEdits() else {
            rejectStage1Replacement(job, message: extractionErrorMessage)
            return false
        }
        let existing = fetchCues(for: job.uid)
        let previous = CueBatchState(job, cues: existing, selection: selectedCueUID, importedDocument: true)
        let authorized = baseline?.replaceImported == true && job.hasImportedSubtitleSource
        guard baseline?.matches(previous) != false,
              (!cached.isEmpty || (existing.isEmpty && !job.hasImportedSubtitleSource)),
              Set(cached.map(\.id)).count == cached.count,
              existing.allSatisfy({ $0.cueLocks.permits(structural: true) }),
              authorized || (!job.hasImportedSubtitleSource && existing.allSatisfy({
                  $0.isUntouched && !$0.isVerified && $0.karaokeRaw.isEmpty && $0.song.section == .none
              })) else {
            rejectStage1Replacement(job)
            return false
        }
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
                isItalic: item.isItalic,
                cropFilename: item.cropFilename ?? "",
                effectiveCropRect: item.effectiveCropRect,
                wasAutoExpanded: item.wasAutoExpanded,
                clippedEdges: edges,
                isTextClipped: item.isTextClipped
            )
            if !job.inputSourceKind.isBitmapSubtitle {
                cue.stage2Confidence = item.confidence
                cue.visionDraft = job.enableStage2VLM && !item.rawText.isEmpty
                if !job.enableStage2VLM && !item.rawText.isEmpty { cue.flagLowVisionConfidence() }
            }
            cue.isMissingLineProbe = item.isMissingLineProbe
            cue.isTypesetSweepProbe = item.isTypesetSweepProbe
            cue.typesetBounds = item.typesetBounds
            cue.isForced = item.isForced
            if item.isTypeset || item.isTypesetSweepProbe || item.isSign {
                cue.isTypeset = true
            }
            if item.isSign {
                cue.isSignMarked = true
                cue.signComment = item.signComment
            }
            if !item.speakerLabel.isEmpty {
                cue.sttSpeakerLabel = item.speakerLabel
            }
            cue.importedASSState = item.importedASS
            cue.foreignReferenceText = item.foreignReferenceText
            cue.refreshForeignOCRCoverageFlags()
            container.mainContext.insert(cue)
        }
        job.cueCount = cached.count
        suppressShowNoise(in: job)
        checkOCRText(for: job.uid)
        if let selectedCueUID, previous.cues[selectedCueUID] != nil { self.selectedCueUID = cached.first?.id }
        let manager = mainUndoManager
        let saved = finishCueBatch(previous, name: "Replace Stage 1 Lines", manager: manager) {
            guard let baseline, let foreignTrack, !foreignTrack.romajiKaraoke.isEmpty,
                  job.foreignReferenceConfig?.harvestRomajiKaraoke == true,
                  harvestState(for: job.uid) == baseline.karaoke else { return }
            harvestForeignRomajiKaraoke(from: foreignTrack, for: job, undoManager: manager)
        }
        guard saved else {
            selectedCueUID = previous.selection
            rejectStage1Replacement(job, message: extractionErrorMessage)
            return false
        }
        seasonThemeNotices[job.uid] = nil
        themeLyricsNotices[job.uid] = nil
        subReviewTools.showSongs.clearJob(job.uid)
        return true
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
