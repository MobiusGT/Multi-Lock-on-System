import Foundation

// MARK: - 19p Capture & Queue Unified 1 -> 3.5 Stepper, EWMA ETA, Pause-After-Stage & Orphan Cleanup

/// Ordered extraction stages shown in Capture & Queue's unified `1 -> 3.5` pipeline stepper.
public enum CapturePipelineStep: String, CaseIterable, Identifiable, Codable, Sendable {
    case stage1 = "1"
    case stage15 = "1.5"
    case stage2 = "2"
    case stage25 = "2.5"
    case stage3 = "3"
    case stage35 = "3.5"

    public var id: String { rawValue }

    public var badgeNumber: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .stage1: "Cue Scan"
        case .stage15: "Audio STT"
        case .stage2: "Vision OCR"
        case .stage25: "Enrich"
        case .stage3: "Cleanup"
        case .stage35: "QA"
        }
    }

    public var fullTitle: String {
        switch self {
        case .stage1: "Stage 1 — Cue Detection"
        case .stage15: "Stage 1.5 — Audio Speech-to-Text"
        case .stage2: "Stage 2 — Vision OCR"
        case .stage25: "Stage 2.5 — Romanizer & STT Translator"
        case .stage3: "Stage 3 — Deterministic Cleanup & Cross-Check"
        case .stage35: "Stage 3.5 — Translation QA"
        }
    }

    public var pipelineStage: PipelineStage? {
        switch self {
        case .stage1: .stage1CueDetection
        case .stage15: .stage15AudioSTT
        case .stage2: .stage2VisionOCR
        case .stage25: .stage25Enrichment
        case .stage3: nil
        case .stage35: .stage35TranslationQA
        }
    }

    public init(stage: PipelineStage) {
        switch stage {
        case .stage1CueDetection: self = .stage1
        case .stage15AudioSTT: self = .stage15
        case .stage2VisionOCR: self = .stage2
        case .stage25Enrichment: self = .stage25
        case .stage35TranslationQA: self = .stage35
        }
    }
}

public enum CapturePipelineStepState: String, Equatable, Codable, Sendable {
    case completed
    case running
    case paused
    case stale
    case pending
    case disabled
    case failed

    public var label: String {
        switch self {
        case .completed: "Done"
        case .running: "Running"
        case .paused: "Paused"
        case .stale: "Stale"
        case .pending: "Pending"
        case .disabled: "Skipped"
        case .failed: "Failed"
        }
    }

    public var symbol: String {
        switch self {
        case .completed: "checkmark.circle.fill"
        case .running: "arrow.trianglehead.2.clockwise"
        case .paused: "pause.circle.fill"
        case .stale: "exclamationmark.triangle.fill"
        case .pending: "circle"
        case .disabled: "minus.circle"
        case .failed: "xmark.circle.fill"
        }
    }
}

public struct CapturePipelineStepItem: Identifiable, Equatable, Sendable {
    public let step: CapturePipelineStep
    public let state: CapturePipelineStepState
    public let itemCount: Int?
    public let detail: String

    public var id: CapturePipelineStep { step }

    public init(step: CapturePipelineStep, state: CapturePipelineStepState, itemCount: Int? = nil, detail: String = "") {
        self.step = step
        self.state = state
        self.itemCount = itemCount
        self.detail = detail
    }
}

/// Pure-Swift view model snapshot for Capture & Queue's unified `1 -> 3.5` pipeline stepper and Resume routing.
public struct CapturePipelineStepperModel: Equatable, Sendable {
    public let steps: [CapturePipelineStepItem]
    public let completedCount: Int
    public let enabledCount: Int
    public let overallProgress: Double
    public let activeStep: CapturePipelineStep?
    public let lastCompletedStage: PipelineStage?
    public let nextResumeStage: PipelineStage?
    public let pausedAfterStage: PipelineStage?

    public var canResume: Bool {
        nextResumeStage != nil && (lastCompletedStage != nil || pausedAfterStage != nil)
    }

    public var resumeActionTitle: String {
        guard let next = nextResumeStage else { return "Resume" }
        let step = CapturePipelineStep(stage: next)
        return "Resume from Stage \(step.badgeNumber)"
    }

    public static func build(
        stageStates: [PipelineStage: StageCacheState],
        manifest: StageCacheManifest? = nil,
        activeStage: PipelineStage? = nil,
        activeFraction: Double = 0,
        pausedAfterStage: PipelineStage? = nil,
        failedStage: PipelineStage? = nil,
        stage3Completed: Bool = false
    ) -> CapturePipelineStepperModel {
        var items: [CapturePipelineStepItem] = []
        var completed = 0
        var enabled = 0
        var progressSum = 0.0
        var lastCompleted: PipelineStage?
        var nextResume: PipelineStage?

        let stage1State = stageStates[.stage1CueDetection] ?? .pending
        let stage2State = stageStates[.stage2VisionOCR] ?? .pending
        let stage3Done = stage3Completed || (stage1State == .cached && (stage2State == .cached || stage2State == .disabled))

        for step in CapturePipelineStep.allCases {
            let state: CapturePipelineStepState
            let count: Int?
            let detail: String

            if let stage = step.pipelineStage {
                let cacheState = stageStates[stage] ?? .pending
                count = manifest?.record(for: stage)?.itemCount
                if activeStage == stage || cacheState == .running {
                    state = .running
                    detail = "In progress"
                } else if failedStage == stage {
                    state = .failed
                    detail = "Failed — retry from Stage \(step.badgeNumber)"
                    if nextResume == nil { nextResume = stage }
                } else if cacheState == .disabled {
                    state = .disabled
                    detail = "Disabled for this job"
                } else if cacheState == .cached {
                    if pausedAfterStage == stage {
                        state = .completed
                        detail = count.map { "\($0) cached · paused after this stage" } ?? "Cached · paused after this stage"
                    } else {
                        state = .completed
                        detail = count.map { "\($0) cached" } ?? "Cached"
                    }
                    lastCompleted = stage
                } else if cacheState == .stale {
                    state = .stale
                    detail = "Inputs changed — needs re-run"
                    if nextResume == nil { nextResume = stage }
                } else {
                    if pausedAfterStage != nil && nextResume == nil {
                        state = .paused
                        detail = "Waiting to resume"
                    } else {
                        state = .pending
                        detail = "Not run yet"
                    }
                    if nextResume == nil { nextResume = stage }
                }
            } else {
                // Stage 3 deterministic cleanup
                count = nil
                if stage3Done {
                    state = .completed
                    detail = "Cleanup & cross-check applied"
                } else if stage1State == .disabled && stage2State == .disabled {
                    state = .disabled
                    detail = "Skipped"
                } else {
                    state = .pending
                    detail = "Runs automatically after OCR"
                }
            }

            if state != .disabled {
                enabled += 1
                switch state {
                case .completed:
                    completed += 1
                    progressSum += 1.0
                case .running:
                    progressSum += min(1.0, max(0.0, activeFraction))
                default:
                    break
                }
            }

            items.append(CapturePipelineStepItem(step: step, state: state, itemCount: count, detail: detail))
        }

        let overall = enabled > 0 ? min(1.0, max(0.0, progressSum / Double(enabled))) : 0.0
        return CapturePipelineStepperModel(
            steps: items,
            completedCount: completed,
            enabledCount: enabled,
            overallProgress: overall,
            activeStep: activeStage.map(CapturePipelineStep.init(stage:)),
            lastCompletedStage: lastCompleted,
            nextResumeStage: nextResume,
            pausedAfterStage: pausedAfterStage
        )
    }
}

// MARK: - EWMA ETA Estimator

/// Smoothly estimates remaining time for an active extraction stage/chunk stream using an
/// Exponentially Weighted Moving Average (EWMA) with warmup and outlier damping to prevent wild jitter.
public struct EWMAETAEstimator: Equatable, Sendable {
    public let alpha: Double
    public let minProgressDelta: Double
    public let minElapsedSeconds: Double
    public let warmupSamples: Int

    public private(set) var smoothedRatePerSecond: Double?
    public private(set) var lastProgress: Double = 0
    public private(set) var lastTimestamp: Double?
    public private(set) var sampleCount: Int = 0
    public private(set) var stageDurationEWMA: [PipelineStage: Double] = [:]

    public init(
        alpha: Double = 0.25,
        minProgressDelta: Double = 0.005,
        minElapsedSeconds: Double = 0.25,
        warmupSamples: Int = 2
    ) {
        self.alpha = min(0.95, max(0.05, alpha))
        self.minProgressDelta = max(1e-5, minProgressDelta)
        self.minElapsedSeconds = max(0.01, minElapsedSeconds)
        self.warmupSamples = max(1, warmupSamples)
    }

    /// Starts tracking a fresh stage or chunk stream (retains cross-stage `stageDurationEWMA` history).
    public mutating func resetForNewStage(initialProgress: Double = 0, at timestampSeconds: Double? = nil) {
        smoothedRatePerSecond = nil
        lastProgress = min(1.0, max(0.0, initialProgress))
        lastTimestamp = timestampSeconds
        sampleCount = 0
    }

    /// Records a monotonic progress observation (`0.0...1.0`) at `timestampSeconds`.
    public mutating func observe(progress: Double, at timestampSeconds: Double) {
        let clamped = min(1.0, max(0.0, progress))
        guard timestampSeconds.isFinite else { return }

        guard let prevTime = lastTimestamp else {
            lastTimestamp = timestampSeconds
            lastProgress = clamped
            return
        }

        let dt = timestampSeconds - prevTime
        let dp = clamped - lastProgress
        guard dt >= minElapsedSeconds, dp >= minProgressDelta else { return }

        var instantRate = dp / dt
        guard instantRate.isFinite, instantRate > 0 else { return }

        if let current = smoothedRatePerSecond {
            // Damp single-interval spikes (e.g. model load warmup or disk pause) to [0.25x, 4.0x].
            let lower = current * 0.25
            let upper = current * 4.0
            instantRate = min(upper, max(lower, instantRate))
            smoothedRatePerSecond = alpha * instantRate + (1.0 - alpha) * current
        } else {
            smoothedRatePerSecond = instantRate
        }

        lastTimestamp = timestampSeconds
        lastProgress = clamped
        sampleCount += 1
    }

    /// Updates the historical EWMA duration for a completed stage (used to improve multi-stage estimates).
    public mutating func observeCompletedStage(_ stage: PipelineStage, durationSeconds: Double) {
        guard durationSeconds.isFinite, durationSeconds > 0 else { return }
        if let existing = stageDurationEWMA[stage] {
            stageDurationEWMA[stage] = alpha * durationSeconds + (1.0 - alpha) * existing
        } else {
            stageDurationEWMA[stage] = durationSeconds
        }
    }

    /// Returns smoothed remaining seconds for the active stage, or `nil` while still warming up.
    public func estimatedRemainingSeconds(currentProgress: Double? = nil) -> Double? {
        let p = min(1.0, max(0.0, currentProgress ?? lastProgress))
        if p >= 1.0 { return 0 }
        guard sampleCount >= warmupSamples, let rate = smoothedRatePerSecond, rate > 1e-9 else {
            return nil
        }
        let remaining = (1.0 - p) / rate
        guard remaining.isFinite else { return nil }
        return min(86_400.0, max(0.0, remaining))
    }

    /// Formats remaining seconds concisely for Capture & Queue UI.
    public static func formatETA(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite else { return "Estimating…" }
        let rounded = Int(seconds.rounded())
        if rounded <= 0 { return "Finishing…" }
        if rounded < 10 { return "< 10s left" }
        if rounded < 60 { return "~\(rounded)s left" }
        let minutes = rounded / 60
        let remSec = rounded % 60
        if minutes < 60 {
            return String(format: "~%dm %02ds left", minutes, remSec)
        }
        let hours = minutes / 60
        let remMin = minutes % 60
        return String(format: "~%dh %02dm left", hours, remMin)
    }
}

// MARK: - Orphan Cache Artifact Detection & Safe Cleanup

public enum OrphanArtifactKind: String, Equatable, Codable, Sendable {
    case partialTempFile = "partial_temp_file"
    case staleCheckpointDir = "stale_checkpoint_dir"
    case abandonedScratchDir = "abandoned_scratch_dir"
    case orphanedJobCacheDir = "orphaned_job_cache_dir"

    public var title: String {
        switch self {
        case .partialTempFile: "Partial Temporary File"
        case .staleCheckpointDir: "Stale Stage Checkpoint"
        case .abandonedScratchDir: "Abandoned Scratch Folder"
        case .orphanedJobCacheDir: "Orphaned Job Cache"
        }
    }
}

public struct OrphanCacheArtifact: Identifiable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let kind: OrphanArtifactKind
    public let sizeBytes: Int64
    public let reason: String

    public init(url: URL, kind: OrphanArtifactKind, sizeBytes: Int64, reason: String) {
        self.id = url.standardizedFileURL.path
        self.url = url.standardizedFileURL
        self.kind = kind
        self.sizeBytes = max(0, sizeBytes)
        self.reason = reason
    }
}

public struct CacheOrphanReport: Equatable, Sendable {
    public let jobUID: UUID
    public let artifacts: [OrphanCacheArtifact]

    public var hasOrphans: Bool { !artifacts.isEmpty }
    public var totalBytes: Int64 { artifacts.reduce(0) { $0 + $1.sizeBytes } }

    public var summaryText: String {
        guard !artifacts.isEmpty else { return "Cache clean" }
        let countLabel = artifacts.count == 1 ? "1 orphan item" : "\(artifacts.count) orphan items"
        return "\(countLabel) (\(ModelCacheScanner.formatByteCount(totalBytes)))"
    }

    public init(jobUID: UUID, artifacts: [OrphanCacheArtifact]) {
        self.jobUID = jobUID
        self.artifacts = artifacts
    }
}

public struct OrphanCleanupOutcome: Equatable, Sendable {
    public let removedCount: Int
    public let freedBytes: Int64
    public let skippedCount: Int

    public init(removedCount: Int, freedBytes: Int64, skippedCount: Int = 0) {
        self.removedCount = removedCount
        self.freedBytes = freedBytes
        self.skippedCount = skippedCount
    }
}

/// Detects and safely cleans stale partial artifacts under backup-excluded `Cache/` without
/// ever touching `Projects/`, valid completed stage artifacts, or source media.
public enum StageCacheOrphanScanner: Sendable {
    private static let tempExtensions: Set<String> = ["tmp", "part", "incomplete", "download"]
    private static let checkpointFolders: [(stage: PipelineStage, relativePath: String)] = [
        (.stage15AudioSTT, "stage15/checkpoints"),
        (.stage2VisionOCR, "stage2/checkpoints"),
        (.stage25Enrichment, "stage25/checkpoints"),
        (.stage35TranslationQA, "stage35/checkpoints"),
    ]
    private static let scratchSubfolders = ["reextract", "shootout"]

    /// Scans one job's `Cache/<jobUID>/` directory for stale partial files, leftover checkpoints
    /// of already-completed stages, and abandoned scratch run directories.
    public static func scanJob(
        _ jobUID: UUID,
        in cache: StageCacheManager,
        stageStates: [PipelineStage: StageCacheState],
        isJobBusy: Bool = false
    ) -> CacheOrphanReport {
        guard !isJobBusy else { return CacheOrphanReport(jobUID: jobUID, artifacts: []) }
        let jobDir = cache.jobDirectory(for: jobUID).standardizedFileURL
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: jobDir.path, isDirectory: &isDir), isDir.boolValue else {
            return CacheOrphanReport(jobUID: jobUID, artifacts: [])
        }

        var found: [OrphanCacheArtifact] = []
        var coveredDirs: [String] = []

        // 1. Leftover checkpoints inside stages that are already cleanly cached (or disabled).
        for (stage, relPath) in checkpointFolders {
            let state = stageStates[stage] ?? .pending
            guard state == .cached || state == .disabled else { continue }
            let cpDir = jobDir.appending(path: relPath, directoryHint: .isDirectory).standardizedFileURL
            if isRealDirectory(cpDir, fileManager: fm) {
                let bytes = measureBytes(at: cpDir, fileManager: fm)
                found.append(
                    OrphanCacheArtifact(
                        url: cpDir,
                        kind: .staleCheckpointDir,
                        sizeBytes: bytes,
                        reason: "Completed \(stage.title) left behind temporary checkpoints."
                    )
                )
                coveredDirs.append(cpDir.path + "/")
            }
        }

        // 2. Abandoned selective re-extraction / shootout scratch run folders when idle.
        for sub in scratchSubfolders {
            let subRoot = jobDir.appending(path: sub, directoryHint: .isDirectory).standardizedFileURL
            guard isRealDirectory(subRoot, fileManager: fm),
                  let children = try? fm.contentsOfDirectory(
                      at: subRoot,
                      includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                      options: [.skipsHiddenFiles]
                  )
            else { continue }
            for child in children {
                let std = child.standardizedFileURL
                if isSymlink(std) { continue }
                let bytes = measureBytes(at: std, fileManager: fm)
                found.append(
                    OrphanCacheArtifact(
                        url: std,
                        kind: .abandonedScratchDir,
                        sizeBytes: bytes,
                        reason: "Abandoned \(sub) scratch artifact."
                    )
                )
                coveredDirs.append(std.path + "/")
            }
        }

        // 3. Partial / temporary files anywhere else inside Cache/<jobUID>/.
        if let enumerator = fm.enumerator(
            at: jobDir,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey],
            options: []
        ) {
            for case let fileURL as URL in enumerator {
                let std = fileURL.standardizedFileURL
                if coveredDirs.contains(where: { std.path.hasPrefix($0) }) { continue }
                if isSymlink(std) { continue }
                let name = std.lastPathComponent
                let ext = std.pathExtension.lowercased()
                let isPartial = tempExtensions.contains(ext) || name.hasPrefix(".mls-")
                guard isPartial else { continue }
                let size = measureBytes(at: std, fileManager: fm)
                found.append(
                    OrphanCacheArtifact(
                        url: std,
                        kind: .partialTempFile,
                        sizeBytes: size,
                        reason: "Incomplete temporary file (\(name))."
                    )
                )
            }
        }

        found.sort { $0.url.path < $1.url.path }
        return CacheOrphanReport(jobUID: jobUID, artifacts: found)
    }

    /// Scans `Cache/` for orphaned `<UUID>/` job folders whose job no longer exists in SwiftData.
    /// Never flags `packet_index/`, `karaoke_previews/`, or anything under `Projects/`.
    public static func scanWorkspaceOrphanJobFolders(
        in cache: StageCacheManager,
        knownJobUIDs: Set<UUID>
    ) -> [OrphanCacheArtifact] {
        let root = cache.jobsDirectory.standardizedFileURL
        let fm = FileManager.default
        guard isRealDirectory(root, fileManager: fm),
              let entries = try? fm.contentsOfDirectory(
                  at: root,
                  includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
                  options: [.skipsHiddenFiles]
              )
        else { return [] }

        var orphans: [OrphanCacheArtifact] = []
        for entry in entries {
            let std = entry.standardizedFileURL
            guard isRealDirectory(std, fileManager: fm),
                  let uid = UUID(uuidString: std.lastPathComponent),
                  !knownJobUIDs.contains(uid)
            else { continue }
            let bytes = measureBytes(at: std, fileManager: fm)
            orphans.append(
                OrphanCacheArtifact(
                    url: std,
                    kind: .orphanedJobCacheDir,
                    sizeBytes: bytes,
                    reason: "Cache folder for removed job \(uid.uuidString.prefix(8))."
                )
            )
        }
        return orphans.sorted { $0.url.path < $1.url.path }
    }

    /// Safely deletes detected orphan artifacts after re-verifying strict confinement inside `Cache/`.
    @discardableResult
    public static func cleanup(
        _ artifacts: [OrphanCacheArtifact],
        in cache: StageCacheManager
    ) -> OrphanCleanupOutcome {
        let cacheRootPath = cache.jobsDirectory.standardizedFileURL.path
        let confinedPrefix = cacheRootPath.hasSuffix("/") ? cacheRootPath : cacheRootPath + "/"
        let fm = FileManager.default

        var removed = 0
        var freed: Int64 = 0
        var skipped = 0

        for artifact in artifacts {
            let path = artifact.url.standardizedFileURL.path
            guard path.hasPrefix(confinedPrefix),
                  !path.contains("/Projects/"),
                  !isSymlink(artifact.url),
                  fm.fileExists(atPath: path)
            else {
                skipped += 1
                continue
            }
            let bytes = measureBytes(at: artifact.url, fileManager: fm)
            do {
                try fm.removeItem(at: artifact.url)
                removed += 1
                freed += bytes
            } catch {
                skipped += 1
            }
        }
        return OrphanCleanupOutcome(removedCount: removed, freedBytes: freed, skippedCount: skipped)
    }

    private static func isSymlink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    private static func isRealDirectory(_ url: URL, fileManager fm: FileManager) -> Bool {
        guard !isSymlink(url) else { return false }
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func measureBytes(at url: URL, fileManager fm: FileManager) -> Int64 {
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: []
        ) else { return 0 }
        var sum: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true,
               let size = values.fileSize
            {
                sum += Int64(size)
            }
        }
        return sum
    }
}
