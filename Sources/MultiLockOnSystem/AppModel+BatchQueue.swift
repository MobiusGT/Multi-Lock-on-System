import Foundation
import MultiLockOnSystemKit
import SwiftData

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
        guard !items.isEmpty else { return [] }

        probeErrorMessage = nil
        isProbingVideo = true
        defer { isProbingVideo = false }

        let presets = fetchPresets()
        let activePreset = preset
            ?? presets.first(where: { $0.uid == selectedPresetUID })
            ?? presets.first
        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath

        let existingMaxOrder = fetchJobs().map(\.queueOrder).max() ?? 0
        var nextOrder = existingMaxOrder + 1
        var created: [ExtractionJob] = []

        for item in items {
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

            // Probe companion video/audio or primary video/VOB streams off the main actor
            let probePath: String? = switch item.sourceKind {
            case .burnedInVideo, .mkvEmbeddedBitmap, .vobIfoSingle:
                item.primaryPath
            case .pgsSup, .vobSubPair:
                item.companionVideoPath
            case .dvdVideoTS:
                firstTitleVOB(inVideoTS: URL(fileURLWithPath: item.primaryPath))?.path
            }

            if let probePath, !probePath.isEmpty {
                if let ffprobePath {
                    do {
                        let info = try await MediaProbeService.probe(
                            videoURL: URL(fileURLWithPath: probePath),
                            ffprobePath: ffprobePath
                        )
                        job.applyProbedInfo(info, preferredLanguage: activePreset?.sourceLanguage)
                    } catch {
                        if item.sourceKind == .burnedInVideo {
                            probeErrorMessage = "Could not probe \(item.displayName): \(error.localizedDescription)"
                        }
                    }
                }
            } else if item.sourceKind == .pgsSup {
                job.selectedAudioTrackLabel = "Standalone Blu-ray PGS (No Companion Audio)"
                job.videoWidth = 1920
                job.videoHeight = 1080
                job.videoResolution = "1920×1080"
                job.enableAudioCrossCheck = false
            } else if item.sourceKind == .vobSubPair {
                job.selectedAudioTrackLabel = "Standalone VobSub (No Companion Audio)"
                job.videoWidth = 720
                job.videoHeight = 480
                job.videoResolution = "720×480"
                job.enableAudioCrossCheck = false
            }

            container.mainContext.insert(job)
            created.append(job)
        }

        try? container.mainContext.save()
        if let first = created.first {
            selectedJobUID = first.uid
        }
        persistBatchQueueStateIfNeeded()
        cacheRevision &+= 1
        syncMenuState()

        let addedUIDs = created.map(\.uid)
        if !addedUIDs.isEmpty {
            undoManager?.registerUndo(withTarget: self) { model in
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

    func toggleAutoExport(for jobUID: UUID) {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { return }
        job.autoExportOnCompletion.toggle()
        try? container.mainContext.save()
        cacheRevision &+= 1
    }

    // MARK: - Sequential Batch Execution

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
            let set = Set(jobUIDs)
            targets = ordered.filter { set.contains($0.uid) }
        } else {
            targets = ordered.filter { job in
                includeCompleted
                    ? true
                    : (job.status == .queued || job.status == .pausedRateLimited || job.status == .failed)
            }
        }
        guard !targets.isEmpty else { return }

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
        extractionErrorMessage = nil
        persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "")

        batchTask = Task { [weak self] in
            guard let self else { return }
            await self.runSequentialBatchLoop()
        }
    }

    /// Resumes a rate-limit-paused or user-paused batch right from the remaining unfinished jobs.
    func resumeBatchQueue() {
        guard !isBatchRunning, !isExtracting else { return }
        let remaining = orderedQueueJobs()
            .filter { $0.status == .pausedRateLimited || $0.status == .queued }
            .map(\.uid)
        guard !remaining.isEmpty else { return }
        startBatchQueue(jobUIDs: remaining)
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
        batchTask?.cancel()
        batchTask = nil
        stopExtraction()
        isBatchRunning = false
        interruptedBatchBannerMessage = nil
        interruptedBatchJobUIDs = []
        stageCache.clearBatchQueueState()
        syncMenuState()
    }

    // MARK: - M7 Part B.6 Relaunch-Safe Batch Queue Recovery

    func persistBatchQueueState(wasRunningOrPaused: Bool, pauseReason: String = "") {
        let uids = batchJobUIDs.isEmpty
            ? orderedQueueJobs().filter { $0.status != .completed }.map(\.uid)
            : batchJobUIDs
        guard !uids.isEmpty else {
            stageCache.clearBatchQueueState()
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
        try? stageCache.saveBatchQueueState(state)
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
        var resetAnyStuckJob = false
        for job in fetchJobs() where job.status == .extracting {
            job.status = .queued
            job.activeStageSummary = "Interrupted — ready to resume"
            resetAnyStuckJob = true
        }
        if resetAnyStuckJob {
            try? container.mainContext.save()
        }

        guard let saved = stageCache.loadBatchQueueState(),
              saved.wasRunningOrPaused
        else {
            interruptedBatchBannerMessage = nil
            interruptedBatchJobUIDs = []
            return
        }

        let jobsByUID = Dictionary(fetchJobs().map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        let remainingUIDs = saved.orderedJobUIDs.filter { uid in
            guard let job = jobsByUID[uid] else { return false }
            return job.status != .completed
        }

        guard !remainingUIDs.isEmpty else {
            stageCache.clearBatchQueueState()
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
        let uids = interruptedBatchJobUIDs
        interruptedBatchBannerMessage = nil
        interruptedBatchJobUIDs = []
        guard !uids.isEmpty else {
            stageCache.clearBatchQueueState()
            return
        }
        startBatchQueue(jobUIDs: uids)
    }

    func dismissInterruptedBatchBanner() {
        interruptedBatchBannerMessage = nil
        interruptedBatchJobUIDs = []
        stageCache.clearBatchQueueState()
    }

    func waitForBatchCompletion() async {
        await batchTask?.value
    }

    private func runSequentialBatchLoop() async {
        defer {
            isBatchRunning = false
            isBatchPausedAfterCurrent = false
            batchTask = nil
            syncMenuState()
        }

        let targetUIDs = batchJobUIDs
        for (idx, jobUID) in targetUIDs.enumerated() {
            if Task.isCancelled { break }
            if isBatchPausedAfterCurrent && idx > 0 {
                break
            }

            guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else { continue }
            batchCurrentIndex = idx + 1
            selectedJobUID = job.uid
            job.lastErrorMessage = ""
            try? container.mainContext.save()
            persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "")

            let outcome = await runSingleJobInBatch(jobUID: jobUID)
            if Task.isCancelled { break }

            switch outcome {
            case .completed:
                batchCompletedCount += 1
                persistBatchQueueState(wasRunningOrPaused: true, pauseReason: isBatchPausedAfterCurrent ? "Paused after current job" : "")
            case .rateLimitedPaused:
                isBatchPausedRateLimited = true
                persistBatchQueueState(wasRunningOrPaused: true, pauseReason: "Rate limited")
                NotificationService.shared.notifyRateLimitPaused(
                    jobTitle: job.title,
                    detail: rateLimitStatusMessage ?? "Daily quota reached. Checkpoints saved on disk."
                )
                return
            case .failed(let message):
                batchFailedCount += 1
                if let failedJob = fetchJobs().first(where: { $0.uid == jobUID }) {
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
            stageCache.clearBatchQueueState()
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
        case rateLimitedPaused
        case failed(String)
        case cancelled
    }

    /// Runs all enabled stages sequentially for one job in the batch while respecting its resumable per-stage cache.
    private func runSingleJobInBatch(jobUID: UUID) async -> BatchSingleJobOutcome {
        guard let job = fetchJobs().first(where: { $0.uid == jobUID }) else {
            return .failed("Job was removed before execution.")
        }

        // Verify primary source exists before spawning tools so bad paths fail fast without stalling the batch.
        if !FileManager.default.fileExists(atPath: job.sourcePath) {
            return .failed("Source file not found at \(job.sourcePath)")
        }

        // 1. Stage 1 (video scan or bitmap subtitle decode)
        extractionErrorMessage = nil
        startStage1Extraction(for: jobUID, forceRerun: false)
        await waitForExtraction()
        if Task.isCancelled { return .cancelled }
        if let err = extractionErrorMessage {
            return .failed(err)
        }

        guard let jobAfterS1 = fetchJobs().first(where: { $0.uid == jobUID }) else {
            return .failed("Job missing after Stage 1.")
        }

        // 2. Stage 1.5 Audio STT (skipped automatically when disabled or standalone VobSub with no companion media)
        let shouldRunAudio = jobAfterS1.enableAudioCrossCheck
            && jobAfterS1.hasAudioMedia
            && engines.configuration.stage15Engine != .disabled
        if shouldRunAudio {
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
        }

        // 3. Stage 2 Vision OCR (optional per job; defaults ON)
        if jobAfterS1.enableStage2VLM {
            let hasStage1Cues = !(stageCache.loadStage1Cues(jobUID: jobUID)?.isEmpty ?? true)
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
            }
        }

        // 4. Stage 2.5 Enrichment (when Stage 1.5 audio segments exist and Romanizer/Translator enabled)
        let hasAudioSTT = !(stageCache.loadStage15STT(jobUID: jobUID)?.isEmpty ?? true)
        if shouldRunAudio && hasAudioSTT && (engines.configuration.romanizerEngine != .disabled || engines.configuration.translatorEngine != .disabled) {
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
        }

        // 5. Stage 3 Deterministic Cleanup & Multi-Signal Cross-Check
        runStage3Cleanup(for: jobUID)

        // 6. Optional Stage 3.5 Translation QA (only when opted in per job AND audio STT exists)
        if jobAfterS1.enableTranslationQA && shouldRunAudio && hasAudioSTT && engines.configuration.stage35Engine != .disabled {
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
        }

        // 7. Optional Auto-Export (.srt + styled .ass + _release_notes.md if revisions exist)
        if let finalJob = fetchJobs().first(where: { $0.uid == jobUID }) {
            finalJob.status = .completed
            finalJob.lastErrorMessage = ""
            if finalJob.autoExportOnCompletion {
                let targetDir = defaultExportDirectory(for: finalJob)
                do {
                    _ = try exportJobSubtitles(
                        for: jobUID,
                        to: targetDir,
                        includeSRT: true,
                        includeASS: true,
                        includeReleaseNotes: !finalJob.translationRevisions.isEmpty
                    )
                    finalJob.activeStageSummary = "Completed & Exported"
                } catch {
                    finalJob.activeStageSummary = "Completed (Export error: \(error.localizedDescription))"
                }
            } else {
                finalJob.activeStageSummary = "Completed (\(finalJob.cueCount) cues)"
            }
            try? container.mainContext.save()
            cacheRevision &+= 1
        }

        return .completed
    }

    private func firstTitleVOB(inVideoTS folder: URL) -> URL? {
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
