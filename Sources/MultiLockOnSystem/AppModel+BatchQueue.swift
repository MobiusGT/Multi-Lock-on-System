import Foundation
import MultiLockOnSystemKit
import SwiftData

private nonisolated struct ImportProbe: Sendable {
    let item: DiscoveredBatchItem
    let info: ProbedMediaInfo?
    let fingerprint: ZGMFXMediaFingerprint?
    let error: String?
}

extension ExtractionJob {
    /// Offline sample episodes (e.g. *Rooftop Signal*) ship seeded cues for UI/review exploration
    /// and have no source media file to extract.
    var isOfflineSample: Bool {
        videoCodec == "offline"
    }
}

/// S-027 Batch Queue orchestration, folder import enqueueing, queue reordering,
/// sequential execution with resumable per-stage cache reuse, rate-limit pause/resume,
/// single-job failure isolation, and optional Auto-Export on completion.
extension AppModel {
    func requestAddFolderPanel() {
        sidebar = .captureQueue
        addFolderTriggerCount += 1
    }

    /// Returns all jobs in explicit sequential batch queue order (`queueOrder` ascending, then `createdAt` ascending).
    func orderedQueueJobs() -> [ExtractionJob] {
        fetchJobs().sorted { lhs, rhs in
            if lhs.queueOrder != rhs.queueOrder {
                return lhs.queueOrder < rhs.queueOrder
            }
            return lhs.createdAt < rhs.createdAt
        }
    }

    /// Existing standardized media/subtitle paths already present in the Queue for folder deduplication.
    func existingQueuedPaths() -> Set<String> {
        var paths: Set<String> = []
        for job in fetchJobs() {
            if !job.sourcePath.isEmpty {
                paths.insert(URL(fileURLWithPath: job.sourcePath).standardizedFileURL.path)
            }
            if !job.companionVideoPath.isEmpty {
                paths.insert(URL(fileURLWithPath: job.companionVideoPath).standardizedFileURL.path)
            }
        }
        return paths
    }

    /// Enqueues selected `DiscoveredBatchItem` records from the Batch Folder Import sheet (or drag-and-drop),
    /// probing video/audio streams via `ffprobe` off the main actor, auto-matching the preset's language audio track,
    /// preserving natural order via `queueOrder`, and registering `⌘Z` Undo.
    @discardableResult
    func enqueueBatchItems(
        _ items: [DiscoveredBatchItem],
        preset: ShowPreset? = nil,
        autoExport: Bool = false,
        undoManager: UndoManager? = nil
    ) async -> [UUID] {
        guard !items.isEmpty, !Task.isCancelled else { return [] }

        probeErrorMessage = nil
        activeImportCount += 1
        defer { activeImportCount -= 1 }

        let presetID = preset?.uid ?? selectedPresetUID
        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath
        let results = await Self.probeImports(items, ffprobePath: ffprobePath)
        // Commit only a complete import. Cancellation cannot leave half the jobs inserted.
        guard !Task.isCancelled else { return [] }
        let presets = fetchPresets()
        let chosenPreset = presets.first(where: { $0.uid == presetID }) ?? presets.first
        var last = FetchDescriptor<ExtractionJob>(sortBy: [SortDescriptor(\.queueOrder, order: .reverse)])
        last.fetchLimit = 1
        var nextOrder = ((try? container.mainContext.fetch(last).first?.queueOrder) ?? 0) + 1
        var addedUIDs: [UUID] = []

        for result in results {
            let item = result.item
            // A file that belongs to a series brings its Show Preset along.
            let activePreset = preset == nil ? seriesPreset(ofFile: item.primaryPath) ?? chosenPreset : chosenPreset
            let job = ExtractionJob(
                title: item.displayName,
                sourcePath: item.primaryPath,
                status: .queued,
                presetUID: activePreset?.uid,
                presetName: activePreset?.name ?? "Default"
            )
            job.queueOrder = nextOrder
            nextOrder += 1
            job.autoExportOnCompletion = autoExport
            job.inputSourceKind = item.sourceKind
            job.companionVideoPath = item.companionVideoPath ?? ""
            job.companionIFOPath = item.companionIFOPath ?? ""
            job.companionSubPath = item.companionSubPath ?? ""
            job.enableStage2VLM = true
            job.enableAudioCrossCheck = item.hasCompanionAudioOrVideo

            if let error = result.error { probeErrorMessage = error }
            if let info = result.info {
                job.applyProbedInfo(info, preferredLanguage: activePreset?.sourceLanguage)
            } else if item.companionVideoPath == nil && item.sourceKind == .pgsSup {
                job.selectedAudioTrackLabel = "Standalone Blu-ray PGS (No Companion Audio)"
                job.videoWidth = 1920
                job.videoHeight = 1080
                job.videoResolution = "1920×1080"
                job.enableAudioCrossCheck = false
            } else if item.companionVideoPath == nil && item.sourceKind == .vobSubPair {
                job.selectedAudioTrackLabel = "Standalone VobSub (No Companion Audio)"
                job.videoWidth = 720
                job.videoHeight = 480
                job.videoResolution = "720×480"
                job.enableAudioCrossCheck = false
            }

            if item.sourceKind == .dvdVideoTS {
                job.mediaSourceDescriptor = .dvdTitle(videoTSPath: item.primaryPath, titleIndex: job.dvdTitleNumber)
            } else {
                let effectivePath = job.effectiveMediaPath
                if !effectivePath.isEmpty {
                    job.mediaSourceDescriptor = .file(
                        path: URL(fileURLWithPath: effectivePath).standardizedFileURL.path,
                        provenance: result.fingerprint.map { fp in
                            .init(
                                fingerprintSummary: MediaSourceDescriptor.formatFingerprintSummary(fp),
                                mediaFingerprint: fp
                            )
                        }
                    )
                }
            }

            container.mainContext.insert(job)
            addedUIDs.append(job.uid)
            mediaStatusByJobUID[job.uid] = .available
        }

        try? container.mainContext.save()
        if let first = addedUIDs.first {
            selectedJobUID = first
        }
        persistBatchQueueStateIfNeeded()
        cacheRevision &+= 1
        syncMenuState()

        if !addedUIDs.isEmpty {
            undoManager?.registerUndo(withTarget: self) { [addedUIDs] model in
                for uid in addedUIDs {
                    model.deleteJob(uid: uid)
                }
            }
            undoManager?.setActionName(addedUIDs.count == 1 ? "Add Job to Queue" : "Add \(addedUIDs.count) Jobs to Queue")
        }
        return addedUIDs
    }

    // MARK: - Queue Reordering & Cleanup

    func moveJobInQueue(uid: UUID, offset: Int) {
        var ordered = orderedQueueJobs()
        guard let idx = ordered.firstIndex(where: { $0.uid == uid }) else { return }
        let targetIdx = max(0, min(ordered.count - 1, idx + offset))
        guard targetIdx != idx else { return }
        let moved = ordered.remove(at: idx)
        ordered.insert(moved, at: targetIdx)
        for (i, job) in ordered.enumerated() {
            job.queueOrder = i + 1
        }
        try? container.mainContext.save()
        persistBatchQueueStateIfNeeded()
        cacheRevision &+= 1
    }

    func removeCompletedJobs() {
        let completed = fetchJobs().filter { $0.status == .completed }
        guard !completed.isEmpty else { return }
        for job in completed {
            deleteJob(uid: job.uid)
        }
    }

    func removePendingJobs() {
        guard !isBatchRunning else { return }
        let pending = fetchJobs().filter { $0.status == .queued || $0.status == .failed }
        guard !pending.isEmpty else { return }
        for job in pending {
            deleteJob(uid: job.uid)
        }
    }

    /// Empties the Queue, including each episode's subtitles, QC notes and caches. Source videos and
    /// exported files stay. A job whose files another copy of the app holds stays too.
    @discardableResult
    func clearQueue() -> Int {
        guard !isBatchRunning, !isExtracting else { return 0 }
        let uids = fetchJobs().map(\.uid)
        if let session = theaterQC, session.scope.isJob { closeTheaterQC() }
        let removed = uids.count(where: deleteJob)
        if removed > 0 {
            isBatchPausedAfterCurrent = false
            isBatchPausedRateLimited = false
            batchJobUIDs = []
            interruptedBatchBannerMessage = nil
            interruptedBatchJobUIDs = []
            writeBatchQueueState(nil)
            syncMenuState()
        }
        return removed
    }

    func toggleAutoExport(for jobUID: UUID) {
        guard let job = fetchJob(uid: jobUID) else { return }
        job.autoExportOnCompletion.toggle()
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    // MARK: - Sequential Batch Execution

    /// True when this job is busy with extraction, a running batch queue, or active Sub Review / Auto-Time
    /// background tools so orphan temp-file scanners and cleanups never delete live temporary files.
    func isJobBusyForCacheCleanup(_ jobUID: UUID) -> Bool {
        let isRunningThisJob = isExtracting && extractionJobUID == jobUID
        return isRunningThisJob || isBatchRunning || subReviewTools.activity != nil
    }

    /// Computes the ordered job UIDs to enqueue when resuming `jobUID`, preserving any remaining
    /// queued non-offline episodes from a paused multi-episode batch so the rest of the batch continues.
    func resumeQueueJobUIDs(startingAt jobUID: UUID) -> [UUID] {
        guard let anchor = fetchJob(uid: jobUID), !anchor.isOfflineSample else { return [] }
        let wasPausedInBatch = capturePipeline.pausedAfterStageByJob[jobUID] != nil
            || (batchJobUIDs.count > 1 && batchJobUIDs.contains(jobUID))
            || (interruptedBatchJobUIDs.count > 1 && interruptedBatchJobUIDs.contains(jobUID))

        let trailingCandidates: [UUID]
        if let idx = batchJobUIDs.firstIndex(of: jobUID), idx + 1 < batchJobUIDs.count {
            trailingCandidates = Array(batchJobUIDs[(idx + 1)...])
        } else if let idx = interruptedBatchJobUIDs.firstIndex(of: jobUID), idx + 1 < interruptedBatchJobUIDs.count {
            trailingCandidates = Array(interruptedBatchJobUIDs[(idx + 1)...])
        } else if wasPausedInBatch && batchJobUIDs.isEmpty {
            trailingCandidates = orderedQueueJobs()
                .filter { $0.uid != jobUID && !$0.isOfflineSample && ($0.status == .queued || $0.status == .pausedRateLimited) }
                .map(\.uid)
        } else {
            trailingCandidates = []
        }

        var queue: [UUID] = [jobUID]
        var seen: Set<UUID> = [jobUID]
        for uid in trailingCandidates {
            guard !seen.contains(uid),
                  let job = fetchJob(uid: uid),
                  !job.isOfflineSample,
                  job.status == .queued || job.status == .pausedRateLimited
            else { continue }
            seen.insert(uid)
            queue.append(uid)
        }
        return queue
    }

    /// Starts sequential batch extraction across pending/paused/failed jobs (or an explicit `jobUIDs` list),
    /// reusing valid per-stage caches, isolating single-job errors, pausing cleanly on daily quota limits,
    /// and optionally auto-exporting `.srt` and styled `.ass` upon completion.
    func startBatchQueue(
        jobUIDs: [UUID]? = nil,
        includeCompleted: Bool = false
    ) {
        guard !isBatchRunning, !isExtracting else { return }

        let ordered = orderedQueueJobs()
        let targets: [ExtractionJob]
        if let jobUIDs {
            let byUID = Dictionary(uniqueKeysWithValues: ordered.map { ($0.uid, $0) })
            var seen: Set<UUID> = []
            targets = jobUIDs.compactMap { uid -> ExtractionJob? in
                guard seen.insert(uid).inserted, let job = byUID[uid], !job.isOfflineSample else { return nil }
                return job
            }
        } else {
            targets = ordered.filter { job in
                guard !job.isOfflineSample else { return false }
                return includeCompleted
                    ? true
                    : (job.status == .queued || job.status == .pausedRateLimited || job.status == .failed)
            }
        }
        guard !targets.isEmpty else { return }

        capturePipeline.cancelPauseAfterCurrentStage()
        batchJobUIDs = targets.map(\.uid)
        batchTotalCount = targets.count
        batchCurrentIndex = 0
        batchCompletedCount = 0
        batchFailedCount = 0
        isBatchPausedAfterCurrent = false
        isBatchPausedRateLimited = false
        isBatchRunning = true
        interruptedBatchBannerMessage = nil
        interruptedBatchJobUIDs = []
        pipelineIssue = nil
        extractionErrorMessage = nil
        persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "")

        let targetUIDs = batchJobUIDs
        let runs = targets.map { job in
            let uid = job.uid
            return activityCenter.start("Batch Queue", page: .captureQueue, jobUID: uid, episode: job.title,
                                 waiting: "Queued") { [weak self] in
                guard let self else { return }
                batchJobUIDs.removeAll { $0 == uid }
                if extractionJobUID == uid { stopExtraction() }
                persistBatchQueueState(wasRunningOrPaused: true)
            }
        }
        activityCenter.batch = Dictionary(uniqueKeysWithValues: zip(targetUIDs, runs))
        batchTask = Task { [weak self] in
            guard let self else { return }
            await self.runSequentialBatchLoop(targetUIDs, runs: runs)
        }
    }

    /// Resumes a rate-limit-paused or user-paused batch right from the remaining unfinished jobs.
    func resumeBatchQueue() {
        guard !isBatchRunning, !isExtracting else { return }
        let ordered = orderedQueueJobs()
        let byUID = Dictionary(uniqueKeysWithValues: ordered.map { ($0.uid, $0) })
        let remaining: [UUID]
        let fromSavedBatch = batchJobUIDs.compactMap { byUID[$0] }
            .filter { !$0.isOfflineSample && ($0.status == .pausedRateLimited || $0.status == .queued) }
            .map(\.uid)
        if !fromSavedBatch.isEmpty {
            remaining = fromSavedBatch
        } else {
            remaining = ordered
                .filter { !$0.isOfflineSample && ($0.status == .pausedRateLimited || $0.status == .queued) }
                .map(\.uid)
        }
        guard !remaining.isEmpty else { return }
        for uid in remaining where capturePipeline.pausedDuringStage[uid] == nil {
            capturePipeline.clearPausedState(for: uid)
        }
        startBatchQueue(jobUIDs: remaining)
    }

    /// Resumes a job safely from its last completed cached stage (skipping valid upstream caches),
    /// and continues any remaining queued episodes if the pause happened inside a multi-episode batch.
    func resumeJobFromLastCompletedStage(for jobUID: UUID) {
        guard !isBatchRunning, !isExtracting else { return }
        let queue = resumeQueueJobUIDs(startingAt: jobUID)
        guard !queue.isEmpty else { return }
        for uid in queue where capturePipeline.pausedDuringStage[uid] == nil {
            capturePipeline.clearPausedState(for: uid)
        }
        startBatchQueue(jobUIDs: queue, includeCompleted: true)
    }

    /// Lets the currently running job finish cleanly, then pauses the batch before starting the next job.
    func pauseBatchAfterCurrentJob() {
        guard isBatchRunning else { return }
        isBatchPausedAfterCurrent = true
        persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "Paused after current job")
    }

    /// Immediately cancels the active extraction + worker subprocess tree and stops the batch queue cleanly.
    func stopBatchQueue() {
        isBatchPausedAfterCurrent = false
        isBatchPausedRateLimited = false
        capturePipeline.cancelPauseAfterCurrentStage()
        batchTask?.cancel()
        activityCenter.closeBatch()
        batchTask = nil
        stopExtraction()
        isBatchRunning = false
        batchJobUIDs = []
        interruptedBatchBannerMessage = nil
        interruptedBatchJobUIDs = []
        writeBatchQueueState(nil)
        syncMenuState()
    }

    // MARK: - M7 Part B.6 Relaunch-Safe Batch Queue Recovery

    func persistBatchQueueState(wasRunningOrPaused: Bool, pauseReason: String = "") {
        let uids = batchJobUIDs.isEmpty
            ? orderedQueueJobs().filter { !$0.isOfflineSample && $0.status != .completed }.map(\.uid)
            : batchJobUIDs
        guard !uids.isEmpty else {
            writeBatchQueueState(nil)
            return
        }
        let state = StageCacheManager.PersistedBatchQueueState(
            orderedJobUIDs: uids,
            currentIndex: max(1, batchCurrentIndex),
            totalCount: max(uids.count, batchTotalCount),
            completedCount: batchCompletedCount,
            failedCount: batchFailedCount,
            wasRunningOrPaused: wasRunningOrPaused,
            pauseReason: pauseReason
        )
        writeBatchQueueState(state)
    }

    private func writeBatchQueueState(_ state: StageCacheManager.PersistedBatchQueueState?) {
        batchRecoveryTask?.cancel()
        batchRecoveryTask = nil
        enqueueCacheWrite { cache in
            if let state { try? cache.saveBatchQueueState(state) }
            else { cache.clearBatchQueueState() }
        }
    }

    private func persistBatchQueueStateIfNeeded() {
        if isBatchRunning || isBatchPausedRateLimited || isBatchPausedAfterCurrent {
            persistBatchQueueState(
                wasRunningOrPaused: true,
                pauseReason: isBatchPausedRateLimited ? "Paused on rate limit" : (isBatchPausedAfterCurrent ? "Paused after current job" : "")
            )
        }
    }

    /// Restores any interrupted or paused batch state from `jobs/batch_queue_state.json` on relaunch,
    /// resetting stuck `.extracting` jobs safely back to `.queued` and surfacing a non-blocking
    /// recovery banner without automatically spending API credits.
    func restoreInterruptedBatchStateIfNeeded() {
        guard !isBatchRunning, !isExtracting else { return }
        let interrupted = JobStatus.extracting.rawValue
        let descriptor = FetchDescriptor<ExtractionJob>(predicate: #Predicate { $0.statusRaw == interrupted })
        let stuck = (try? container.mainContext.fetch(descriptor)) ?? []
        for job in stuck {
            job.status = .queued
            job.activeStageSummary = "Interrupted — ready to resume"
        }
        if !stuck.isEmpty { try? container.mainContext.save() }

        if Store.isOverridden {
            applyInterruptedBatchState(stageCache.loadBatchQueueState())
            return
        }
        batchRecoveryTask?.cancel()
        batchRecoveryTask = Task { [weak self, stageCache] in
            await self?.waitForCacheWrites()
            guard !Task.isCancelled else { return }
            let saved = await BackgroundIO.run { stageCache.loadBatchQueueState() }
            guard let self, !Task.isCancelled else { return }
            self.batchRecoveryTask = nil
            self.applyInterruptedBatchState(saved)
        }
    }

    private func applyInterruptedBatchState(_ saved: StageCacheManager.PersistedBatchQueueState?) {
        guard let saved, saved.wasRunningOrPaused
        else {
            interruptedBatchBannerMessage = nil
            interruptedBatchJobUIDs = []
            return
        }

        let uids = saved.orderedJobUIDs
        let descriptor = FetchDescriptor<ExtractionJob>(predicate: #Predicate { uids.contains($0.uid) })
        guard let jobs = try? container.mainContext.fetch(descriptor) else { return }
        let unfinished = Set(jobs.filter { !$0.isOfflineSample && $0.status != .completed }.map(\.uid))
        let remainingUIDs = uids.filter { unfinished.contains($0) }

        guard !remainingUIDs.isEmpty else {
            writeBatchQueueState(nil)
            interruptedBatchBannerMessage = nil
            interruptedBatchJobUIDs = []
            return
        }

        let total = max(saved.totalCount, remainingUIDs.count)
        let resumePos = min(total, max(1, total - remainingUIDs.count + 1))
        let reasonSuffix = saved.pauseReason.isEmpty ? "" : " (\(saved.pauseReason))"
        interruptedBatchJobUIDs = remainingUIDs
        interruptedBatchBannerMessage = "Resume Interrupted Batch (Job \(resumePos) of \(total))\(reasonSuffix) — paused cleanly so no API credits are spent automatically."
    }

    func resumeInterruptedBatch() {
        let uids = interruptedBatchJobUIDs.filter { fetchJob(uid: $0)?.isOfflineSample != true }
        interruptedBatchBannerMessage = nil
        interruptedBatchJobUIDs = []
        guard !uids.isEmpty else {
            writeBatchQueueState(nil)
            return
        }
        for uid in uids {
            capturePipeline.clearPausedState(for: uid)
        }
        startBatchQueue(jobUIDs: uids)
    }

    func dismissInterruptedBatchBanner() {
        interruptedBatchBannerMessage = nil
        interruptedBatchJobUIDs = []
        writeBatchQueueState(nil)
    }

    func waitForBatchCompletion() async {
        await batchTask?.value
    }

    private func runSequentialBatchLoop(_ targetUIDs: [UUID], runs: [ActivityCenter.Run]) async {
        // 18g: a GPU memory limit that one episode needs stays for the next ones, so a queue asks for the password once.
        await MetalWiredLimitLeaseManager.keepingLimit { await runBatchJobs(targetUIDs, runs: runs) }
    }

    private func runBatchJobs(_ targetUIDs: [UUID], runs: [ActivityCenter.Run]) async {
        defer {
            // A stopped batch may already have been replaced while the old task unwinds.
            if !Task.isCancelled {
                capturePipeline.cancelPauseAfterCurrentStage()
                isBatchRunning = false
                isBatchPausedAfterCurrent = false
                batchTask = nil
                syncMenuState()
            }
        }

        defer {
            for (uid, run) in zip(targetUIDs, runs) {
                run.finish()
                if activityCenter.batch[uid] === run { activityCenter.batch[uid] = nil }
            }
        }
        for (idx, jobUID) in targetUIDs.enumerated() {
            if Task.isCancelled { break }
            if isBatchPausedAfterCurrent && idx > 0 {
                break
            }

            let run = runs[idx]
            guard !run.stopped, let job = fetchJob(uid: jobUID) else { continue }
            run.beginStep("Batch Queue", step: "Checking source…")
            batchCurrentIndex = idx + 1
            selectedJobUID = job.uid
            let title = job.title
            job.lastErrorMessage = ""
            try? container.mainContext.save()
            persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "")

            var outcome = BatchSingleJobOutcome.cancelled
            let episode = run.task {
                guard !Task.isCancelled else { return }
                outcome = await self.runSingleJobInBatch(jobUID: jobUID)
                if case .failed(let message) = outcome, !Task.isCancelled { run.finish(error: message) }
            }
            await withTaskCancellationHandler { await episode.value } onCancel: { episode.cancel() }
            if Task.isCancelled { break }
            if run.stopped { continue }

            switch outcome {
            case .completed:
                batchCompletedCount += 1
                capturePipeline.clearPausedState(for: jobUID)
                persistBatchQueueState(wasRunningOrPaused: true, pauseReason: isBatchPausedAfterCurrent ? "Paused after current job" : "")
            case .skippedOfflineSample:
                capturePipeline.clearPausedState(for: jobUID)
                continue
            case .pausedAfterStage(let stage):
                if let pausedJob = fetchJob(uid: jobUID) {
                    pausedJob.status = .queued
                    pausedJob.activeStageSummary = "Paused after \(stage.title) — ready to resume"
                    try? container.mainContext.save()
                }
                cacheRevision &+= 1
                persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "Paused after \(stage.title)")
                return
            case .rateLimitedPaused:
                isBatchPausedRateLimited = true
                persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "Rate limited")
                NotificationService.shared.notifyRateLimitPaused(
                    jobTitle: title,
                    detail: rateLimitStatusMessage ?? "Daily quota reached. Checkpoints saved on disk."
                )
                return
            case .failed(let message):
                if pipelineIssue != nil {
                    persistBatchQueueState(wasRunningOrPaused: true, pauseReason: message)
                    return
                }
                batchFailedCount += 1
                if let failedJob = fetchJob(uid: jobUID) {
                    failedJob.status = .failed
                    failedJob.lastErrorMessage = message
                    failedJob.activeStageSummary = "Failed"
                    try? container.mainContext.save()
                }
                persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "")
            case .cancelled:
                return
            }

            if isBatchPausedAfterCurrent {
                persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "Paused after current job")
                break
            }
        }

        if !Task.isCancelled && !isBatchPausedRateLimited && !isBatchPausedAfterCurrent {
            batchJobUIDs = []
            writeBatchQueueState(nil)
        }

        if !Task.isCancelled && !isBatchPausedRateLimited && (batchCompletedCount > 0 || batchFailedCount > 0) {
            NotificationService.shared.notifyBatchCompleted(
                completedCount: batchCompletedCount,
                failedCount: batchFailedCount
            )
        }
    }

    private enum BatchSingleJobOutcome {
        case completed
        case skippedOfflineSample
        case pausedAfterStage(PipelineStage)
        case rateLimitedPaused
        case failed(String)
        case cancelled
    }

    /// Runs all enabled stages sequentially for one job in the batch while respecting its resumable per-stage cache.
    private func runSingleJobInBatch(jobUID: UUID) async -> BatchSingleJobOutcome {
        guard let job = fetchJob(uid: jobUID) else {
            return .failed("Job was removed before execution.")
        }
        if job.isOfflineSample {
            return .skippedOfflineSample
        }
        let hasImportedLines = job.hasImportedSubtitleSource && hasCues(for: jobUID)
        if hasImportedLines && !job.hasAudioMedia {
            return .completed
        }
        let sourcePath = job.sourcePath

        // Verify primary source exists before spawning tools so bad paths fail fast without stalling the batch.
        let exists = await BackgroundIO.run { FileManager.default.fileExists(atPath: sourcePath) }
        guard !Task.isCancelled else { return .cancelled }
        if !exists { return .failed("Source file not found at \(sourcePath)") }

        let paused = capturePipeline.pausedDuringStage[jobUID]
        func needs(_ stage: PipelineStage) -> Bool {
            guard let paused, let start = PipelineStage.allCases.firstIndex(of: paused),
                  let current = PipelineStage.allCases.firstIndex(of: stage) else { return true }
            return current >= start
        }
        // 1. Stage 1 (video scan or bitmap subtitle decode; never silently overwrites imported subtitle lines)
        if !hasImportedLines && needs(.stage1CueDetection) {
            extractionErrorMessage = nil
            startStage1Extraction(for: jobUID, forceRerun: false)
            await waitForExtraction()
            if Task.isCancelled { return .cancelled }
            if let err = extractionErrorMessage {
                return .failed(err)
            }
            if capturePipeline.consumePauseAfterStageIfRequested(completedStage: .stage1CueDetection, jobUID: jobUID) {
                return .pausedAfterStage(.stage1CueDetection)
            }
        }

        guard let jobAfterS1 = fetchJob(uid: jobUID) else {
            return .failed("Job missing after Stage 1.")
        }

        // 2. Stage 1.5 Audio STT (skipped automatically when disabled or standalone VobSub with no companion media)
        let shouldRunAudio = jobAfterS1.enableAudioCrossCheck
            && jobAfterS1.hasAudioMedia
            && engines.configuration.stage15Engine != .disabled
        if shouldRunAudio && needs(.stage15AudioSTT) {
            extractionErrorMessage = nil
            startStage15Extraction(for: jobUID, forceRerun: false)
            await waitForExtraction()
            if Task.isCancelled { return .cancelled }
            if rateLimitPausedJobUID == jobUID {
                return .rateLimitedPaused
            }
            if let err = extractionErrorMessage {
                // Non-fatal audio missing? Only fail if audio extraction actually errored unexpectedly.
                return .failed(err)
            }
            if capturePipeline.consumePauseAfterStageIfRequested(completedStage: .stage15AudioSTT, jobUID: jobUID) {
                return .pausedAfterStage(.stage15AudioSTT)
            }
        }

        // 3. Stage 2 Vision OCR (optional per job; defaults ON; never silently overwrites imported subtitle lines)
        if !hasImportedLines && needs(.stage2VisionOCR), fetchJob(uid: jobUID)?.enableStage2VLM == true {
            let hasStage1Cues = await BackgroundIO.run { [stageCache] in
                stageCache.loadStage1Cues(jobUID: jobUID)?.isEmpty == false
            }
            guard !Task.isCancelled else { return .cancelled }
            if hasStage1Cues {
                extractionErrorMessage = nil
                startStage2Extraction(for: jobUID, forceRerun: false)
                await waitForExtraction()
                if Task.isCancelled { return .cancelled }
                if rateLimitPausedJobUID == jobUID {
                    return .rateLimitedPaused
                }
                if let err = extractionErrorMessage {
                    return .failed(err)
                }
                if capturePipeline.consumePauseAfterStageIfRequested(completedStage: .stage2VisionOCR, jobUID: jobUID) {
                    return .pausedAfterStage(.stage2VisionOCR)
                }
            }
        }

        // 4. Stage 2.5 Enrichment (when Stage 1.5 audio segments exist and Romanizer/Translator enabled)
        let hasAudioSTT = await BackgroundIO.run { [stageCache] in
            stageCache.loadStage15STT(jobUID: jobUID)?.isEmpty == false
        }
        guard !Task.isCancelled else { return .cancelled }
        if needs(.stage25Enrichment) && shouldRunAudio && hasAudioSTT && (engines.configuration.romanizerEngine != .disabled || engines.configuration.translatorEngine != .disabled) {
            extractionErrorMessage = nil
            startStage25Extraction(for: jobUID, forceRerun: false)
            await waitForExtraction()
            if Task.isCancelled { return .cancelled }
            if rateLimitPausedJobUID == jobUID {
                return .rateLimitedPaused
            }
            if let err = extractionErrorMessage {
                return .failed(err)
            }
            if capturePipeline.consumePauseAfterStageIfRequested(completedStage: .stage25Enrichment, jobUID: jobUID) {
                return .pausedAfterStage(.stage25Enrichment)
            }
        }

        // 5. Stage 3 Deterministic Cleanup & Multi-Signal Cross-Check, then the season's opening and ending
        if paused != .stage35TranslationQA {
            runStage3Cleanup(for: jobUID)
            if let batchJob = fetchJob(uid: jobUID), let batchPreset = seriesPreset(for: batchJob),
               !batchPreset.series.audioSignatures.isEmpty
               || !zgmfxStore.loadSignatures(presetUID: batchPreset.uid).isEmpty
               || batchPreset.series.karaokeBundles.contains(where: { batchPreset.series.applyAutomatically(for: $0.slot) }) {
                _ = await runPostExtractionSongScan(for: jobUID, undoManager: mainUndoManager)
                if Task.isCancelled { return .cancelled }
            } else {
                autoApplySeasonThemes(to: jobUID)
            }
        }

        // 6. Optional Stage 3.5 Translation QA (only when opted in per job AND audio STT exists)
        if fetchJob(uid: jobUID)?.enableTranslationQA == true && shouldRunAudio && hasAudioSTT && engines.configuration.stage35Engine != .disabled {
            extractionErrorMessage = nil
            startStage35Extraction(for: jobUID, forceRerun: false)
            await waitForExtraction()
            if Task.isCancelled { return .cancelled }
            if rateLimitPausedJobUID == jobUID {
                return .rateLimitedPaused
            }
            if let err = extractionErrorMessage {
                return .failed(err)
            }
            if capturePipeline.consumePauseAfterStageIfRequested(completedStage: .stage35TranslationQA, jobUID: jobUID) {
                isBatchPausedAfterCurrent = true
            }
        }

        // 7. Optional Auto-Export (.srt + styled .ass + _release_notes.md if revisions exist)
        guard let autoExport = fetchJob(uid: jobUID)?.autoExportOnCompletion else { return .cancelled }
        var summary: String?
        if autoExport {
            activityCenter.batch[jobUID]?.beginStep("Export", step: "Writing subtitles…")
            do {
                let snapshot = try makeExportContext(jobUID: jobUID)
                var request = try await snapshot.prepare(container: container)
                try Task.checkCancellation()
                guard fetchJob(uid: jobUID) != nil else { return .cancelled }
                request.options.exportReleaseNotes = !request.revisions.isEmpty
                _ = try await request.export(
                    to: request.directory ?? FileManager.default.temporaryDirectory,
                    format: .combined, injectTemplates: false,
                    purgeCache: autoPurgeHeavyCacheAfterExport ? stageCache : nil
                )
                summary = "Completed & Exported"
            } catch {
                activityCenter.batch[jobUID]?.fail(error)
                summary = "Completed (Export error: \(error.localizedDescription))"
            }
        }
        guard !Task.isCancelled, let finalJob = fetchJob(uid: jobUID) else { return .cancelled }
        finalJob.status = .completed
        finalJob.lastErrorMessage = ""
        finalJob.activeStageSummary = summary ?? "Completed (\(finalJob.cueCount) cues)"
        if let missing = capturePipeline.missingLines[jobUID]?.count {
            finalJob.activeStageSummary += " · \(missing) transcript \(missing == 1 ? "line" : "lines") without an answer"
        }
        try? container.mainContext.save()
        cacheRevision &+= 1

        return .completed
    }

    @concurrent
    private nonisolated static func probeImports(_ items: [DiscoveredBatchItem], ffprobePath: String?) async -> [ImportProbe] {
        var results: [ImportProbe] = []
        for item in items {
            guard !Task.isCancelled else { return [] }
            let path: String? = switch item.sourceKind {
            case .burnedInVideo, .mkvEmbeddedBitmap, .vobIfoSingle: item.primaryPath
            case .pgsSup, .vobSubPair: item.companionVideoPath
            case .dvdVideoTS: firstTitleVOB(inVideoTS: URL(fileURLWithPath: item.primaryPath))?.path
            case .bdmvDisc: nil
            }
            var info: ProbedMediaInfo?
            var message: String?
            if let path, !path.isEmpty, let ffprobePath {
                do {
                    info = try await MediaProbeService.probe(videoURL: URL(fileURLWithPath: path), ffprobePath: ffprobePath)
                } catch {
                    if item.sourceKind == .burnedInVideo {
                        message = "Could not probe \(item.displayName): \(error.localizedDescription)"
                    }
                }
            }
            var fingerprint: ZGMFXMediaFingerprint? = nil
            if let path, !path.isEmpty, item.sourceKind != .dvdVideoTS && item.sourceKind != .bdmvDisc {
                let durMs = Int(((info?.durationSeconds ?? 0) * 1000.0).rounded())
                fingerprint = try? ZGMFXMediaFingerprint.make(fileURL: URL(fileURLWithPath: path), durationMs: durMs)
            }
            results.append(ImportProbe(item: item, info: info, fingerprint: fingerprint, error: message))
        }
        return results
    }

    @concurrent
    nonisolated static func scanImportURLs(_ urls: [URL], queued: Set<String>) async -> [DiscoveredBatchItem] {
        guard !Task.isCancelled else { return [] }
        return BatchFolderScanner.resolveIndividualURLs(urls, existingQueuedPaths: queued)
    }

    private nonisolated static func firstTitleVOB(inVideoTS folder: URL) -> URL? {
        let children = (try? FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return children
            .filter {
                let upper = $0.lastPathComponent.uppercased()
                return upper.hasPrefix("VTS_") && upper.hasSuffix(".VOB") && !upper.hasSuffix("_0.VOB")
            }
            .sorted { BatchFolderScanner.naturalCompare($0.lastPathComponent, $1.lastPathComponent) }
            .first
    }
}
