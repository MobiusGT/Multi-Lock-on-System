import Foundation
import MultiLockOnSystemKit
import Observation

// MARK: - 19p Capture & Queue Focused Observable Pipeline Controller

/// Focused `@Observable` UI state helper (kept outside `Models.swift`) managing Capture & Queue's
/// EWMA ETA estimation, Pause After Current Stage control, and Orphan Cache Cleanup & Clean Resume.
@MainActor
@Observable
final class CaptureQueuePipelineController {
    private(set) var etaEstimator = EWMAETAEstimator()
    private(set) var currentETASeconds: Double? = nil
    var pauseAfterCurrentStage: Bool = false
    private(set) var pausedAfterStageByJob: [UUID: PipelineStage] = [:]
    private(set) var failedStageByJob: [UUID: PipelineStage] = [:]
    private(set) var orphanReportByJob: [UUID: CacheOrphanReport] = [:]
    private(set) var workspaceOrphanFolders: [OrphanCacheArtifact] = []
    private(set) var isScanningOrphans: Bool = false
    private(set) var isCleaningOrphans: Bool = false
    private(set) var lastCleanupNotice: String? = nil

    @ObservationIgnored private var activeStageStartTime: Double? = nil
    @ObservationIgnored private var orphanScanTask: Task<Void, Never>? = nil

    var formattedETA: String {
        EWMAETAEstimator.formatETA(currentETASeconds)
    }

    func beginStage(
        _ stage: PipelineStage,
        jobUID: UUID,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) {
        etaEstimator.resetForNewStage(initialProgress: 0, at: now)
        activeStageStartTime = now
        currentETASeconds = nil
        pausedAfterStageByJob[jobUID] = nil
        failedStageByJob[jobUID] = nil
    }

    func observeProgress(
        _ fraction: Double,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) {
        etaEstimator.observe(progress: fraction, at: now)
        currentETASeconds = etaEstimator.estimatedRemainingSeconds(currentProgress: fraction)
    }

    func finishStage(
        _ stage: PipelineStage,
        jobUID: UUID,
        succeeded: Bool,
        failed: Bool,
        clearPendingPause: Bool = false,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) {
        if succeeded, let start = activeStageStartTime {
            etaEstimator.observeCompletedStage(stage, durationSeconds: max(0.05, now - start))
        }
        if failed {
            failedStageByJob[jobUID] = stage
        } else if succeeded {
            failedStageByJob[jobUID] = nil
        }
        if clearPendingPause {
            pauseAfterCurrentStage = false
        }
        activeStageStartTime = nil
        currentETASeconds = nil
    }

    func requestPauseAfterCurrentStage() {
        pauseAfterCurrentStage = true
    }

    func cancelPauseAfterCurrentStage() {
        pauseAfterCurrentStage = false
    }

    /// Consumes a pending Pause-After-Stage request at a clean stage boundary.
    /// Returns `true` when execution should pause right after `completedStage`.
    @discardableResult
    func consumePauseAfterStageIfRequested(completedStage: PipelineStage, jobUID: UUID) -> Bool {
        guard pauseAfterCurrentStage else { return false }
        pauseAfterCurrentStage = false
        pausedAfterStageByJob[jobUID] = completedStage
        currentETASeconds = nil
        return true
    }

    func clearPausedState(for jobUID: UUID) {
        pausedAfterStageByJob[jobUID] = nil
        failedStageByJob[jobUID] = nil
    }

    func totalOrphanCount(for jobUID: UUID) -> Int {
        (orphanReportByJob[jobUID]?.artifacts.count ?? 0) + workspaceOrphanFolders.count
    }

    func totalOrphanBytes(for jobUID: UUID) -> Int64 {
        (orphanReportByJob[jobUID]?.totalBytes ?? 0) + workspaceOrphanFolders.reduce(0) { $0 + $1.sizeBytes }
    }

    func scanOrphans(
        for jobUID: UUID,
        stageStates: [PipelineStage: StageCacheState],
        knownJobUIDs: Set<UUID>,
        isJobBusy: Bool,
        cache: StageCacheManager
    ) {
        orphanScanTask?.cancel()
        isScanningOrphans = true
        orphanScanTask = Task { [weak self] in
            let result = await BackgroundIO.run {
                let jobReport = StageCacheOrphanScanner.scanJob(
                    jobUID,
                    in: cache,
                    stageStates: stageStates,
                    isJobBusy: isJobBusy
                )
                let workspaceOrphans = StageCacheOrphanScanner.scanWorkspaceOrphanJobFolders(
                    in: cache,
                    knownJobUIDs: knownJobUIDs
                )
                return (jobReport, workspaceOrphans)
            }
            guard let self, !Task.isCancelled else { return }
            self.orphanReportByJob[jobUID] = result.0
            self.workspaceOrphanFolders = result.1
            self.isScanningOrphans = false
        }
    }

    @discardableResult
    func cleanOrphans(
        for jobUID: UUID,
        stageStates: [PipelineStage: StageCacheState],
        knownJobUIDs: Set<UUID>,
        isJobBusy: Bool = false,
        cache: StageCacheManager
    ) async -> OrphanCleanupOutcome {
        guard !isCleaningOrphans, !isJobBusy else { return OrphanCleanupOutcome(removedCount: 0, freedBytes: 0) }
        isCleaningOrphans = true
        defer { isCleaningOrphans = false }

        let targets = (orphanReportByJob[jobUID]?.artifacts ?? []) + workspaceOrphanFolders
        let outcome = await BackgroundIO.run {
            StageCacheOrphanScanner.cleanup(targets, in: cache)
        }
        let refreshed = await BackgroundIO.run {
            (
                StageCacheOrphanScanner.scanJob(jobUID, in: cache, stageStates: stageStates, isJobBusy: isJobBusy),
                StageCacheOrphanScanner.scanWorkspaceOrphanJobFolders(in: cache, knownJobUIDs: knownJobUIDs)
            )
        }
        orphanReportByJob[jobUID] = refreshed.0
        workspaceOrphanFolders = refreshed.1
        if outcome.removedCount > 0 {
            let itemWord = outcome.removedCount == 1 ? "item" : "items"
            lastCleanupNotice = "Cleaned \(outcome.removedCount) orphan cache \(itemWord) (\(ModelCacheScanner.formatByteCount(outcome.freedBytes)) freed)."
        } else {
            lastCleanupNotice = "Cache is already clean."
        }
        return outcome
    }

    func dismissCleanupNotice() {
        lastCleanupNotice = nil
    }

    func cancelTasks() {
        orphanScanTask?.cancel()
        orphanScanTask = nil
        isScanningOrphans = false
    }
}
