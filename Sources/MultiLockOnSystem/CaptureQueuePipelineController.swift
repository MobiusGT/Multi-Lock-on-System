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
    @ObservationIgnored private(set) var currentETASeconds: Double? = nil
    var pauseAfterCurrentStage: Bool = false
    private(set) var pausedAfterStageByJob: [UUID: PipelineStage] = [:]
    private(set) var failedStageByJob: [UUID: PipelineStage] = [:]
    private(set) var orphanReportByJob: [UUID: CacheOrphanReport] = [:]
    private(set) var workspaceOrphanFolders: [OrphanCacheArtifact] = []
    private(set) var isScanningOrphans: Bool = false
    private(set) var isCleaningOrphans: Bool = false
    private(set) var lastCleanupNotice: String? = nil

    /// Lines that Stage 2.5 finished without, until a stage that brings new ones starts.
    var missingLines: [UUID: [WorkerStage25MissingLine]] = [:]
    /// 21s (S-183): Transient foreign reference track parse/probe/fill UI state (kept off `Models.swift`).
    let foreignReference = ForeignReferenceUIState()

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
        prepareProgress(stage, jobUID: jobUID)
        pausedDuringStage[jobUID] = nil
        pausedFraction[jobUID] = nil
        lastCompleted = 0
        activeModel = nil
        secondsPerCue = nil
        activeStageStartTime = now
        currentETASeconds = nil
        pausedAfterStageByJob[jobUID] = nil
        failedStageByJob[jobUID] = nil
        if stage == .stage15AudioSTT || stage == .stage25Enrichment { missingLines[jobUID] = nil }
    }

    func prepareProgress(_ stage: PipelineStage, jobUID: UUID) {
        stageFraction = pausedDuringStage[jobUID] == stage ? pausedFraction[jobUID] ?? 0 : 0
        currentETASeconds = nil
    }

    @ObservationIgnored private var appleBatches: [UUID: AppleBatchCheckpoint] = [:]

    func appleCheckpoint(_ stage: PipelineStage, jobUID: UUID, fingerprint: String) -> AppleBatchCheckpoint {
        if pausedDuringStage[jobUID] == stage, let saved = appleBatches[jobUID], saved.fingerprint == fingerprint {
            return saved
        }
        let checkpoint = AppleBatchCheckpoint(fingerprint)
        appleBatches[jobUID] = checkpoint
        return checkpoint
    }

    @ObservationIgnored private(set) var stageFraction = 0.0
    private(set) var pausedDuringStage: [UUID: PipelineStage] = [:]
    @ObservationIgnored var stage1Baselines: [UUID: Stage1Baseline] = [:]
    @ObservationIgnored var visionCheckpoints: [UUID: VisionCheckpoint] = [:]
    private var pausedFraction: [UUID: Double] = [:]
    @ObservationIgnored private var lastCompleted = 0
    @ObservationIgnored private var activeModel: String?
    @ObservationIgnored private var secondsPerCue: Double?

    @discardableResult
    func observeProgress(_ fraction: Double?, completion: CueCompletion? = nil) -> Double {
        if let fraction, fraction.isFinite {
            stageFraction = max(stageFraction, min(1, fraction))
        }
        guard let sample = completion, sample.completed > lastCompleted, sample.completed <= sample.total else {
            return stageFraction
        }
        lastCompleted = sample.completed
        if activeModel != sample.modelID {
            secondsPerCue = nil
            activeModel = sample.modelID
        }
        let count = sample.count ?? sample.cues.count
        if sample.seconds.isFinite, sample.seconds > 0, count > 0 {
            let latency = sample.seconds / Double(count)
            secondsPerCue = secondsPerCue.map { $0 * 0.75 + latency * 0.25 } ?? latency
        }
        currentETASeconds = secondsPerCue.map { $0 * Double(sample.total - sample.completed) }
        return stageFraction
    }

    func pause(_ stage: PipelineStage, jobUID: UUID) {
        pausedDuringStage[jobUID] = stage
        pausedFraction[jobUID] = stageFraction
        currentETASeconds = nil
        pauseAfterCurrentStage = false
    }

    func finishStage(
        _ stage: PipelineStage,
        jobUID: UUID,
        succeeded: Bool,
        failed: Bool,
        clearPendingPause: Bool = false,
        now: Double = ProcessInfo.processInfo.systemUptime
    ) {
        if pausedDuringStage[jobUID] == nil { appleBatches[jobUID] = nil }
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
        stage1Baselines[jobUID] = nil
        visionCheckpoints[jobUID] = nil
        appleBatches[jobUID] = nil
        pausedDuringStage[jobUID] = nil
        pausedFraction[jobUID] = nil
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
        foreignReference.cancelAll()
    }
}
