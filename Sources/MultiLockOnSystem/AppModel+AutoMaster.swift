import AppKit
import Foundation
import MultiLockOnSystemKit
import Observation
import PsychoFrame
import SwiftData
import UniformTypeIdentifiers

// MARK: - 12-15b-2 Season Auto-Master Queue & Thermal/Battery-Aware Batching

/// Dedicated off-main SwiftData reader for Season Auto-Master Dry Run and Post-Dry-Run Revalidation.
@ModelActor
private actor AutoMasterCueReader {
    func read(jobUIDs: [UUID]) throws -> [UUID: AutoMasterCueDigest] {
        var out: [UUID: AutoMasterCueDigest] = [:]
        for jobUID in jobUIDs {
            try Task.checkCancellation()
            let descriptor = FetchDescriptor<SubtitleCue>(
                predicate: #Predicate { $0.jobUID == jobUID },
                sortBy: [SortDescriptor(\.index)]
            )
            let records = try modelContext.fetch(descriptor)
            let table = ExportCueTable(records)
            try Task.checkCancellation()
            var flagged = 0
            var unapprovedText = 0
            var unapprovedTiming = 0
            for cue in records {
                if cue.isFlagged { flagged += 1 }
                guard !cue.isNoise else { continue }
                let hasLowText = !cue.engineBText.isEmpty && Stage2ConfidenceTier(score: cue.textConfidence) == .low
                if hasLowText && !(cue.userModifiedText || cue.userApprovedText) {
                    unapprovedText += 1
                }
                if cue.hasLowTimingConfidence && !(cue.userModifiedTiming || cue.userApprovedTiming) {
                    unapprovedTiming += 1
                }
            }
            out[jobUID] = AutoMasterCueDigest(
                table: table,
                flaggedCount: flagged,
                unapprovedTextCount: unapprovedText,
                unapprovedTimingCount: unapprovedTiming
            )
        }
        return out
    }
}

nonisolated struct AutoMasterCueDigest: Sendable {
    let table: ExportCueTable
    let flaggedCount: Int
    let unapprovedTextCount: Int
    let unapprovedTimingCount: Int
}

/// Output format for multi-episode season release documentation (`12-15b-2`).
nonisolated enum SeasonReleaseReportFormat: String, CaseIterable, Sendable {
    case markdown
    case json

    var fileExtension: String {
        switch self {
        case .markdown: "md"
        case .json: "json"
        }
    }

    var title: String {
        switch self {
        case .markdown: "Markdown (.md)"
        case .json: "JSON (.json)"
        }
    }

    var utType: UTType {
        switch self {
        case .markdown: UTType(filenameExtension: "md") ?? .plainText
        case .json: .json
        }
    }
}

/// User-configurable options for one Season Auto-Master Dry Run / Queue run.
nonisolated struct SeasonAutoMasterConfig: Equatable, Sendable {
    var policy: MasteringPolicy = .standard
    var includeASS: Bool = true
    var includeSRT: Bool = false
    var includeVTT: Bool = false
    var includeReleaseNotes: Bool = false
    var includeMKVMux: Bool = true
    var verifyStagedMKV: Bool = true
    var includeAudioQC: Bool = false
    var includeDualHonorifics: Bool = true
    var skipAlreadyVerified: Bool = true
    var pauseOnLowPowerMode: Bool = true
    var requireAllTextApprovedInStrict: Bool = false
    var requireAllTimingApprovedInStrict: Bool = false
    /// When `nil`, each episode outputs beside its own source video.
    var customDestinationDirectory: URL? = nil

    var effectiveFormat: SubtitleExportFormat {
        includeMKVMux ? .mkv : .combined
    }
}

/// Main-actor snapshot of one queued job used by Dry Run and Post-Dry-Run Revalidation.
nonisolated struct AutoMasterJobSnapshot: Sendable {
    let jobID: UUID
    let title: String
    let presetID: UUID?
    let presetName: String
    let context: ExportContext
    let phase: EpisodeJobPhase
    let cacheInputs: StageCacheInputs
    let explicitlyStale: Set<PipelineStage>
    let runsStage2: Bool
}

/// Observable state of the Season Auto-Master sheet & sequential off-main queue.
@MainActor
@Observable
final class SeasonAutoMasterSession: Identifiable {
    let id = UUID()
    var presetFilterID: UUID?
    var config = SeasonAutoMasterConfig()

    var dryRunPlan: SeasonDryRunPlan?
    var isBuildingDryRun = false
    var isRunning = false
    var isPausedForThermalOrBattery = false
    var thermalStatusBanner: String?
    var currentEpisodeTitle: String?
    var currentEpisodeIndex = 0
    var totalQueuedCount = 0
    var progressDetail = ""
    var runSummary: SeasonAutoMasterRunSummary?
    var reportExportNotice: String?
    var errorMessage: String?

    @ObservationIgnored var thermalResumeRequested = false
    @ObservationIgnored var dryRunTask: Task<Void, Never>?
    @ObservationIgnored var queueTask: Task<Void, Never>?
    @ObservationIgnored var dryRunGeneration: UInt64 = 0

    init(presetFilterID: UUID? = nil) {
        self.presetFilterID = presetFilterID
    }

    func cancelTasks() {
        dryRunTask?.cancel()
        dryRunTask = nil
        queueTask?.cancel()
        queueTask = nil
    }
}

extension AppModel {
    // MARK: Open / Close / Cancel

    func openSeasonAutoMaster(presetFilterID: UUID? = nil) {
        guard flushPendingCueEdits() else { return }
        if let existing = seasonAutoMasterSession {
            existing.presetFilterID = presetFilterID ?? existing.presetFilterID
            if !existing.isRunning {
                refreshSeasonAutoMasterDryRun()
            }
            return
        }
        let session = SeasonAutoMasterSession(presetFilterID: presetFilterID ?? seasonProgressPresetFilter)
        seasonAutoMasterSession = session
        refreshSeasonAutoMasterDryRun()
    }

    func closeSeasonAutoMaster() {
        guard let session = seasonAutoMasterSession, !session.isRunning else { return }
        session.cancelTasks()
        seasonAutoMasterSession = nil
    }

    func cancelSeasonAutoMaster() {
        guard let session = seasonAutoMasterSession else { return }
        session.cancelTasks()
        session.isBuildingDryRun = false
        session.isRunning = false
        session.isPausedForThermalOrBattery = false
        session.thermalStatusBanner = nil
    }

    func resumeSeasonAutoMasterFromThermalPause() {
        guard let session = seasonAutoMasterSession else { return }
        session.thermalResumeRequested = true
        session.isPausedForThermalOrBattery = false
        session.thermalStatusBanner = nil
    }

    // MARK: Zero-Side-Effect Season Dry Run

    func refreshSeasonAutoMasterDryRun() {
        guard let session = seasonAutoMasterSession, !session.isRunning else { return }
        guard flushPendingCueEdits() else { return }
        session.dryRunTask?.cancel()
        session.dryRunGeneration &+= 1
        let generation = session.dryRunGeneration
        session.dryRunPlan = nil
        session.isBuildingDryRun = true
        session.errorMessage = nil

        let snapshots = autoMasterJobSnapshots(presetFilterID: session.presetFilterID)
        let config = session.config
        let container = container
        let root = presetAssetsRootDirectory

        let run = activity("Season Auto-Master", page: .captureQueue, step: "Checking export plan…") { [weak session] in session?.isBuildingDryRun = false }
        session.dryRunTask = run.task { [weak self, weak session] in
            do {
                await self?.waitForCacheWrites()
                try Task.checkCancellation()
                let digests = try await AutoMasterCueReader(modelContainer: container)
                    .read(jobUIDs: snapshots.map(\.jobID))
                try Task.checkCancellation()
                let plan = try await Self.buildDryRunOffMain(
                    snapshots: snapshots,
                    digests: digests,
                    config: config,
                    rootDirectory: root
                )
                guard let self, let session, !Task.isCancelled,
                      self.seasonAutoMasterSession === session,
                      session.dryRunGeneration == generation else { return }
                session.dryRunPlan = plan
                session.isBuildingDryRun = false
                session.dryRunTask = nil
            } catch is CancellationError {
                return
            } catch {
                guard let session, session.dryRunGeneration == generation else { return }
                run.fail(error)
                session.errorMessage = error.localizedDescription
                session.isBuildingDryRun = false
                session.dryRunTask = nil
            }
        }
    }

    // MARK: Sequential Auto-Master Queue Execution

    /// Runs the Season Auto-Master queue sequentially off `@MainActor`.
    /// Never launches OCR, STT, QA, or LLM inference implicitly; revalidates each episode right before
    /// mastering; uses staged MKV pre-promotion verification; monitors macOS thermal & Low Power state.
    func startSeasonAutoMaster(retryOnlyJobIDs: Set<UUID>? = nil) {
        guard let session = seasonAutoMasterSession, !session.isRunning else { return }
        guard let dryRun = session.dryRunPlan else { return }
        guard flushPendingCueEdits() else { return }

        let targetEpisodes: [SeasonDryRunEpisodePlan]
        if let retryIDs = retryOnlyJobIDs {
            targetEpisodes = dryRun.episodes.filter { retryIDs.contains($0.jobID) }
        } else {
            targetEpisodes = dryRun.episodes
        }
        guard !targetEpisodes.isEmpty else { return }

        session.dryRunTask?.cancel()
        session.queueTask?.cancel()
        session.isRunning = true
        session.isPausedForThermalOrBattery = false
        session.thermalStatusBanner = nil
        session.thermalResumeRequested = false
        session.errorMessage = nil
        session.currentEpisodeIndex = 0
        session.totalQueuedCount = targetEpisodes.count
        session.progressDetail = "Starting Season Auto-Master…"

        let startedAtMs = EpisodeCheckpoint.milliseconds(since1970: .now)
        let config = session.config
        let mkvmergePath = dependencies.probes[.mkvmerge]?.executablePath
        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath
        let root = presetAssetsRootDirectory
        let container = container

        // Preserve non-retried results when retrying failed episodes.
        var priorPreserved: [UUID: SeasonAutoMasterEpisodeResult] = [:]
        if let retryIDs = retryOnlyJobIDs, let previous = session.runSummary {
            for res in previous.results where !retryIDs.contains(res.jobID) {
                priorPreserved[res.jobID] = res
            }
        }
        let preserved = priorPreserved

        let run = activity("Season Auto-Master", page: .captureQueue, step: session.progressDetail)
        session.queueTask = run.task { [weak self, weak session] in
            var resultsByJob = preserved
            var wasCancelled = false

            defer {
                if let self, let session, self.seasonAutoMasterSession === session {
                    let ordered = dryRun.episodes.compactMap { resultsByJob[$0.jobID] }
                    let failures = ordered.compactMap { result -> String? in
                        guard case .failed(let reason) = result.outcome else { return nil }
                        return "\(result.episodeTitle) — \(reason)"
                    }
                    if !failures.isEmpty { run.finish(error: failures.joined(separator: "\n")) }
                    session.runSummary = SeasonAutoMasterRunSummary(
                        startedAtMs: startedAtMs,
                        finishedAtMs: EpisodeCheckpoint.milliseconds(since1970: .now),
                        policy: config.policy,
                        wasCancelled: wasCancelled,
                        results: ordered
                    )
                    session.isRunning = false
                    session.isPausedForThermalOrBattery = false
                    session.thermalStatusBanner = nil
                    session.currentEpisodeTitle = nil
                    session.progressDetail = wasCancelled ? "Stopped — completed episodes preserved." : "Auto-Master complete."
                    session.queueTask = nil
                    self.exportHistoryRevision &+= 1
                    self.refreshSeasonProgress()
                }
            }

            for (offset, dryRunEpisode) in targetEpisodes.enumerated() {
                if Task.isCancelled {
                    wasCancelled = true
                    break
                }
                guard let self, let session, self.seasonAutoMasterSession === session else {
                    wasCancelled = true
                    break
                }

                // A retry only narrows the approved batch. It cannot authorize a blocked plan.
                if !dryRunEpisode.action.isWillMaster {
                    resultsByJob[dryRunEpisode.jobID] = SeasonAutoMasterEpisodeResult(
                        jobID: dryRunEpisode.jobID,
                        episodeTitle: dryRunEpisode.episodeTitle,
                        presetName: dryRunEpisode.presetName,
                        outcome: .skipped(reasons: dryRunEpisode.action.skipReasons),
                        outputFilenames: [],
                        masteringFingerprint: dryRunEpisode.masteringFingerprint
                    )
                    continue
                }

                run.report("Checking \(dryRunEpisode.episodeTitle)…", fraction: Double(offset) / Double(targetEpisodes.count))
                // 1. Thermal & Low Power Mode pacing before starting this episode.
                do {
                    try await self.waitForThermalAndBatteryClearance(session: session, config: config)
                } catch is CancellationError {
                    wasCancelled = true
                    break
                } catch {
                    wasCancelled = true
                    break
                }

                session.currentEpisodeIndex = offset + 1
                session.currentEpisodeTitle = dryRunEpisode.episodeTitle
                session.progressDetail = "Revalidating \(dryRunEpisode.episodeTitle)…"

                // 2. Post-Dry-Run Revalidation right before mastering this episode.
                guard let liveSnapshot = self.autoMasterJobSnapshots(presetFilterID: session.presetFilterID)
                    .first(where: { $0.jobID == dryRunEpisode.jobID })
                else {
                    resultsByJob[dryRunEpisode.jobID] = SeasonAutoMasterEpisodeResult(
                        jobID: dryRunEpisode.jobID,
                        episodeTitle: dryRunEpisode.episodeTitle,
                        presetName: dryRunEpisode.presetName,
                        outcome: .skipped(reasons: ["Episode was removed from the Queue after Dry Run."]),
                        masteringFingerprint: dryRunEpisode.masteringFingerprint
                    )
                    continue
                }

                do {
                    let liveDigests = try await AutoMasterCueReader(modelContainer: container)
                        .read(jobUIDs: [liveSnapshot.jobID])
                    try Task.checkCancellation()
                    guard let liveDigest = liveDigests[liveSnapshot.jobID] else {
                        resultsByJob[dryRunEpisode.jobID] = SeasonAutoMasterEpisodeResult(
                            jobID: dryRunEpisode.jobID,
                            episodeTitle: dryRunEpisode.episodeTitle,
                            presetName: dryRunEpisode.presetName,
                            outcome: .skipped(reasons: ["Could not read current cues for revalidation."]),
                            masteringFingerprint: dryRunEpisode.masteringFingerprint
                        )
                        continue
                    }

                    let (liveInput, context) = try await Self.buildSingleAutoMasterInputOffMain(
                        snapshot: liveSnapshot,
                        digest: liveDigest,
                        config: config,
                        rootDirectory: root
                    )
                    try Task.checkCancellation()

                    let destinationsChanged = await BackgroundIO.run {
                        let plan = MasteringOperationsEngine.buildExportPlan(liveInput.planRequest)
                        return plan.hasBlockingCollisions || plan.resolvedDestinations != dryRunEpisode.approvedDestinations
                    }
                    if dryRunEpisode.masteringFingerprint.isEmpty ||
                        liveInput.masteringFingerprint != dryRunEpisode.masteringFingerprint ||
                        destinationsChanged
                    {
                        resultsByJob[dryRunEpisode.jobID] = SeasonAutoMasterEpisodeResult(
                            jobID: dryRunEpisode.jobID,
                            episodeTitle: dryRunEpisode.episodeTitle,
                            presetName: dryRunEpisode.presetName,
                            outcome: .skipped(reasons: ["Episode changed since Dry Run — re-run Dry Run before mastering."]),
                            masteringFingerprint: liveInput.masteringFingerprint
                        )
                        continue
                    }

                    let liveReadiness = MasteringOperationsEngine.evaluateAutoMasterReadiness(liveInput, policy: config.policy)
                    if !liveReadiness.isReady {
                        resultsByJob[dryRunEpisode.jobID] = SeasonAutoMasterEpisodeResult(
                            jobID: dryRunEpisode.jobID,
                            episodeTitle: dryRunEpisode.episodeTitle,
                            presetName: dryRunEpisode.presetName,
                            outcome: .skipped(reasons: liveReadiness.blockingReasons),
                            masteringFingerprint: liveInput.masteringFingerprint
                        )
                        continue
                    }

                    // 3. Deterministic local mastering + staged MKV pre-promotion verification (ZERO AI!).
                    session.progressDetail = config.includeMKVMux && config.verifyStagedMKV
                        ? "Mastering & verifying \(dryRunEpisode.episodeTitle)…"
                        : "Mastering \(dryRunEpisode.episodeTitle)…"

                    run.report(session.progressDetail)
                    let epResult = try await Self.executeSingleEpisodeAutoMasterOffMain(
                        snapshot: liveSnapshot,
                        digest: liveDigest,
                        input: liveInput,
                        context: context,
                        approvedDestinations: dryRunEpisode.approvedDestinations,
                        currentSources: { [weak self] in
                            guard let self else { throw CancellationError() }
                            return try self.container.mainContext.fetch(FetchDescriptor<ExtractionJob>())
                                .flatMap(\.exportInputPaths)
                        },
                        config: config,
                        rootDirectory: root,
                        mkvmergePath: mkvmergePath,
                        ffmpegPath: ffmpegPath,
                        ffprobePath: ffprobePath
                    )
                    resultsByJob[dryRunEpisode.jobID] = epResult

                    // Live summary update so partial progress is immediately visible even if cancelled next.
                    let partialOrdered = dryRun.episodes.compactMap { resultsByJob[$0.jobID] }
                    session.runSummary = SeasonAutoMasterRunSummary(
                        startedAtMs: startedAtMs,
                        finishedAtMs: EpisodeCheckpoint.milliseconds(since1970: .now),
                        policy: config.policy,
                        wasCancelled: false,
                        results: partialOrdered
                    )
                    self.exportHistoryRevision &+= 1
                } catch is CancellationError {
                    wasCancelled = true
                    break
                } catch MKVMuxError.cancelled {
                    wasCancelled = true
                    break
                } catch VerifiedMasterError.cancelled {
                    wasCancelled = true
                    break
                } catch {
                    resultsByJob[dryRunEpisode.jobID] = SeasonAutoMasterEpisodeResult(
                        jobID: dryRunEpisode.jobID,
                        episodeTitle: dryRunEpisode.episodeTitle,
                        presetName: dryRunEpisode.presetName,
                        outcome: .failed(reason: error.localizedDescription),
                        masteringFingerprint: dryRunEpisode.masteringFingerprint
                    )
                }
            }
        }
    }

    func stopSeasonAutoMaster() {
        seasonAutoMasterSession?.queueTask?.cancel()
    }

    // MARK: Multi-Episode Release Report Export (Markdown + Deterministic JSON)

    func exportSeasonReleaseReport(
        format: SeasonReleaseReportFormat,
        fromAutoMasterSession session: SeasonAutoMasterSession
    ) {
        guard !session.isRunning else { return }
        session.errorMessage = nil
        session.reportExportNotice = nil

        let presets = fetchPresets()
        let seasonTitle: String = {
            if let filterID = session.presetFilterID,
               let preset = presets.first(where: { $0.uid == filterID })
            {
                return preset.name
            }
            let uniqueNames = Set(session.dryRunPlan?.episodes.map(\.presetName) ?? [])
            if uniqueNames.count == 1, let sole = uniqueNames.first {
                return sole
            }
            return "Season Release"
        }()

        if let summary = session.runSummary {
            let report = SeasonReleaseReportGenerator.buildReport(
                seasonTitle: seasonTitle,
                from: summary
            )
            saveSeasonReleaseReportWithPanel(
                report,
                format: format,
                onSuccess: { [weak session] savedURL in
                    session?.reportExportNotice = "Saved \(savedURL.lastPathComponent)."
                },
                onFailure: { [weak session] message in
                    session?.errorMessage = message
                }
            )
            return
        }

        // Before a run completes, fall back to persisted export history for the scoped episodes.
        exportSeasonReleaseReportFromProgressMatrix(
            format: format,
            presetFilterID: session.presetFilterID,
            onSuccess: { [weak session] savedURL in
                session?.reportExportNotice = "Saved \(savedURL.lastPathComponent)."
            },
            onFailure: { [weak session] message in
                session?.errorMessage = message
            }
        )
    }

    func exportSeasonReleaseReportFromProgressMatrix(
        format: SeasonReleaseReportFormat,
        presetFilterID: UUID? = nil,
        onSuccess: ((URL) -> Void)? = nil,
        onFailure: ((String) -> Void)? = nil
    ) {
        let effectiveFilter = presetFilterID ?? seasonProgressPresetFilter
        let full = seasonProgressSummary ?? .empty
        let filtered = full.filtered(presetID: effectiveFilter)
        let presets = fetchPresets()
        let seasonTitle: String = {
            if let effectiveFilter,
               let preset = presets.first(where: { $0.uid == effectiveFilter })
            {
                return preset.name
            }
            if filtered.presets.count == 1 {
                return filtered.presets[0].name
            }
            return "Season Release"
        }()

        // Snapshot job IDs on MainActor; if summary hasn't loaded yet, build minimal fallback rows.
        let rows: SeasonProgressSummary
        if !filtered.rows.isEmpty {
            rows = filtered
        } else {
            let snapshots = autoMasterJobSnapshots(presetFilterID: effectiveFilter)
            let fallbackInputs = snapshots.map { snap in
                EpisodeProgressInput(
                    jobID: snap.jobID,
                    episodeTitle: snap.title,
                    presetID: snap.presetID,
                    presetName: snap.presetName,
                    phase: snap.phase
                )
            }
            rows = SeasonProgressSummary(rows: fallbackInputs.map(SeasonProgressMatrixEngine.evaluate))
        }

        let jobIDs = rows.rows.map(\.jobID)
        let root = presetAssetsRootDirectory

        let run = activity("Season Release Report", page: .captureQueue, step: "Reading episode exports…")
        _ = run.task { [weak self] in
            do {
                let effectiveRecords: [UUID: EpisodeExportRecord] = try await BackgroundIO.run {
                    var map: [UUID: EpisodeExportRecord] = [:]
                    for jobID in jobIDs {
                        try Task.checkCancellation()
                        let records = (try? EpisodeExportRecordStore.forJob(jobID, rootDirectory: root).list()) ?? []
                        if let effective = EpisodeExportRecordStore.resolveEffectiveRecord(from: records) {
                            map[jobID] = effective
                        }
                    }
                    return map
                }
                guard let self, !Task.isCancelled else { return }
                let report = SeasonReleaseReportGenerator.buildReport(
                    seasonTitle: seasonTitle,
                    from: rows,
                    effectiveRecordsByJob: effectiveRecords
                )
                run.finish()
                self.saveSeasonReleaseReportWithPanel(
                    report,
                    format: format,
                    onSuccess: { savedURL in
                        onSuccess?(savedURL)
                    },
                    onFailure: { [weak self] message in
                        if let onFailure {
                            onFailure(message)
                        } else {
                            self?.seasonProgressErrorMessage = message
                        }
                    }
                )
            } catch is CancellationError {
                return
            } catch {
                run.fail(error)
                let message = "Could not build release report: \(error.localizedDescription)"
                if let onFailure {
                    onFailure(message)
                } else {
                    self?.seasonProgressErrorMessage = message
                }
            }
        }
    }

    private func saveSeasonReleaseReportWithPanel(
        _ report: SeasonReleaseReport,
        format: SeasonReleaseReportFormat,
        onSuccess: @escaping (URL) -> Void,
        onFailure: @escaping (String) -> Void
    ) {
        let panel = NSSavePanel()
        panel.title = "Export Season Release Report (\(format.title))"
        panel.allowedContentTypes = [format.utType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = SeasonReleaseReportGenerator.suggestedFilename(
            seasonTitle: report.seasonTitle,
            fileExtension: format.fileExtension
        )

        guard panel.runModal() == .OK, let destination = panel.url else { return }

        let run = activity("Season Release Report", page: .captureQueue, step: "Writing report…")
        _ = run.task {
            do {
                try await BackgroundIO.run {
                    let payload: Data
                    switch format {
                    case .markdown:
                        payload = Data(SeasonReleaseReportGenerator.renderMarkdown(report).utf8)
                    case .json:
                        payload = try SeasonReleaseReportGenerator.renderJSONData(report)
                    }
                    try Task.checkCancellation()
                    try payload.write(to: destination, options: .atomic)
                }
                onSuccess(destination)
            } catch {
                guard !Task.isCancelled else { return }
                run.fail(error)
                onFailure("Could not save release report to \(destination.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }

    // MARK: Thermal & Battery Pacing

    private func waitForThermalAndBatteryClearance(
        session: SeasonAutoMasterSession,
        config: SeasonAutoMasterConfig
    ) async throws {
        while true {
            try Task.checkCancellation()
            if session.thermalResumeRequested {
                session.thermalResumeRequested = false
                session.isPausedForThermalOrBattery = false
                session.thermalStatusBanner = nil
                return
            }
            let decision = MasteringOperationsEngine.thermalBatchDecision(
                thermalState: ProcessInfo.processInfo.thermalState,
                isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
                pauseOnLowPowerMode: config.pauseOnLowPowerMode
            )
            switch decision {
            case .proceed:
                session.isPausedForThermalOrBattery = false
                session.thermalStatusBanner = nil
                return
            case .cooldown(let seconds, let reason):
                session.isPausedForThermalOrBattery = false
                session.thermalStatusBanner = reason
                for remaining in stride(from: seconds, through: 1, by: -1) {
                    try Task.checkCancellation()
                    if session.thermalResumeRequested {
                        session.thermalResumeRequested = false
                        session.thermalStatusBanner = nil
                        return
                    }
                    session.progressDetail = "Thermal cool-down (\(remaining)s remaining)…"
                    try await Task.sleep(for: .seconds(1))
                }
                session.thermalStatusBanner = nil
                return
            case .pauseForThermalCritical(let reason), .pauseForLowPowerMode(let reason):
                session.isPausedForThermalOrBattery = true
                session.thermalStatusBanner = reason
                session.progressDetail = "Paused — waiting for thermal/power clearance…"
                try await Task.sleep(for: .seconds(2))
            }
        }
    }

    // MARK: Snapshotting & Off-Main Helpers

    private func autoMasterJobSnapshots(presetFilterID: UUID?) -> [AutoMasterJobSnapshot] {
        let presets = fetchPresets()
        let jobs = orderedQueueJobs().sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
        // The filter controls which episodes run, never which sources are protected.
        let protectedPaths = Array(Set(jobs.flatMap(\.exportInputPaths)))
        return jobs.compactMap { job -> AutoMasterJobSnapshot? in
            let preset = job.presetUID.flatMap { uid in presets.first { $0.uid == uid } }
                ?? presets.first { $0.name == job.presetName } ?? presets.first
            if let filter = presetFilterID, preset?.uid != filter {
                return nil
            }
            let plan = bitmapPipelinePlan(for: job)
            var context = jobExportContext(job, preset: preset)
            context.additionalInputPaths = protectedPaths
            return AutoMasterJobSnapshot(
                jobID: job.uid,
                title: job.title,
                presetID: preset?.uid,
                presetName: preset?.name ?? job.presetName,
                context: context,
                phase: EpisodeJobPhase(job.status),
                cacheInputs: stageCacheInputs(for: job),
                explicitlyStale: job.staleStages,
                runsStage2: plan.runsStage2VLM
            )
        }
    }

    @concurrent
    private nonisolated static func buildDryRunOffMain(
        snapshots: [AutoMasterJobSnapshot],
        digests: [UUID: AutoMasterCueDigest],
        config: SeasonAutoMasterConfig,
        rootDirectory: URL
    ) async throws -> SeasonDryRunPlan {
        var inputs: [AutoMasterEpisodeInput] = []
        inputs.reserveCapacity(snapshots.count)
        for snapshot in snapshots {
            try Task.checkCancellation()
            let digest = digests[snapshot.jobID] ?? AutoMasterCueDigest(
                table: ExportCueTable([]),
                flaggedCount: 0,
                unapprovedTextCount: 0,
                unapprovedTimingCount: 0
            )
            let (input, _) = try await buildSingleAutoMasterInputOffMain(
                snapshot: snapshot,
                digest: digest,
                config: config,
                rootDirectory: rootDirectory
            )
            inputs.append(input)
        }
        try Task.checkCancellation()
        return MasteringOperationsEngine.buildSeasonDryRunPlan(episodes: inputs, policy: config.policy)
    }

    @concurrent
    private nonisolated static func buildSingleAutoMasterInputOffMain(
        snapshot: AutoMasterJobSnapshot,
        digest: AutoMasterCueDigest,
        config: SeasonAutoMasterConfig,
        rootDirectory: URL
    ) async throws -> (AutoMasterEpisodeInput, ExportContext) {
        try Task.checkCancellation()
        var context = try snapshot.context.masteringSnapshot(table: digest.table, injectTemplates: config.includeASS)
        context.options.exportASS = config.includeASS
        context.options.exportSRT = config.includeSRT
        context.options.exportVTT = config.includeVTT
        context.options.exportReleaseNotes = config.includeReleaseNotes
        let fm = FileManager.default
        let cache = StageCacheManager(rootDirectory: rootDirectory)
        let stageStates = cache.evaluateStates(
            jobUID: snapshot.jobID,
            inputs: snapshot.cacheInputs,
            explicitlyStale: snapshot.explicitlyStale
        )

        var requiredStages: [PipelineStage] = [.stage1CueDetection]
        if snapshot.runsStage2 { requiredStages.append(.stage2VisionOCR) }

        var staleRequired: [PipelineStage] = []
        var incompleteRequired: [PipelineStage] = []
        for stage in requiredStages {
            switch stageStates[stage] {
            case .cached:
                break
            case .stale:
                staleRequired.append(stage)
            case .disabled:
                break
            case .running, .pending, nil:
                if snapshot.phase != .completed || digest.table.exportable == 0 {
                    incompleteRequired.append(stage)
                }
            }
        }

        // Strict readability checks on Projects/<id>/ stores (never silently treat corrupt JSON as satisfied).
        var openTheaterNotes = 0
        var theaterUnreadable = false
        do {
            let notes = try TheaterQCNoteStore.forJob(snapshot.jobID, rootDirectory: rootDirectory).load()
            openTheaterNotes = notes.count { !$0.isResolved }
        } catch {
            theaterUnreadable = true
        }

        var checkpointsUnreadable = false
        do {
            _ = try EpisodeCheckpointStore.forJob(snapshot.jobID, rootDirectory: rootDirectory).list()
        } catch {
            checkpointsUnreadable = true
        }

        var exportHistoryUnreadable = false
        var exportRecords: [EpisodeExportRecord] = []
        do {
            exportRecords = try EpisodeExportRecordStore.forJob(snapshot.jobID, rootDirectory: rootDirectory).list()
        } catch {
            exportHistoryUnreadable = true
        }

        let qcReport = SubtitleQCLinter.lint(
            cues: digest.table.inputs,
            assStyle: context.options.assStyle
        )

        let honorificsEngine = HonorificsExportEngine(
            policy: context.policy,
            customHonorifics: context.customHonorifics,
            glossary: context.glossaryEntries
        )
        let honorificAnalysis = (config.includeDualHonorifics && (config.includeASS || config.includeVTT) && digest.table.exportable > 0)
            ? (try honorificsEngine.analyze(digest.table.honorifics))
            : nil
        let dualTracks = (honorificAnalysis?.hasHonorificVariants == true) ? (honorificAnalysis?.tracks ?? []) : []

        let trimmedMedia = context.mediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceVideoURL = trimmedMedia.isEmpty ? nil : URL(fileURLWithPath: trimmedMedia)
        let sourceReadable: Bool = {
            guard let sourceVideoURL else { return false }
            return fm.fileExists(atPath: sourceVideoURL.path) && fm.isReadableFile(atPath: sourceVideoURL.path)
        }()
        let sourceByteSize: Int64 = {
            guard sourceReadable, let sourceVideoURL,
                  let attrs = try? fm.attributesOfItem(atPath: sourceVideoURL.path),
                  let size = (attrs[.size] as? NSNumber)?.int64Value
            else { return 0 }
            return size
        }()

        let targetDir: URL = {
            if let custom = config.customDestinationDirectory { return custom }
            if !context.sourcePath.isEmpty {
                return URL(fileURLWithPath: context.sourcePath).deletingLastPathComponent()
            }
            return fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        }()

        let stem = SubtitleExporter.baseFilenameStem(forVideoPath: context.sourcePath, fallbackTitle: snapshot.title)
        context.muxSource = sourceVideoURL
        let planRequest = MasteringExportPlanRequest(
            directory: targetDir,
            protectedInputURLs: context.protectedInputs,
            sourceVideoURL: sourceVideoURL,
            format: config.effectiveFormat,
            includeASS: config.includeASS,
            includeSRT: config.includeSRT,
            includeVTT: config.includeVTT,
            includeReleaseNotes: config.includeReleaseNotes,
            includeMKVMux: config.includeMKVMux,
            dualHonorificTracks: dualTracks,
            stem: stem,
            showName: snapshot.presetName,
            episodeTitle: snapshot.title,
            episodeNumber: ExportFilenameContext.inferEpisodeNumber(from: snapshot.title, fallbackStem: stem),
            staffCredits: context.options.staffCredits,
            filenameTemplate: context.filenameTemplate,
            fontAttachmentPaths: [],
            assStyleProfile: context.options.assStyleProfile,
            speakerStyleOverrides: context.options.speakerStyleOverrides ?? [:],
            defaultASSFontName: context.options.assStyle.assFontName,
            policy: config.policy
        )

        let fingerprint = context.computeMasteringFingerprint(
            dualHonorifics: dualTracks.count >= 2,
            defaultTrackLanguage: dualTracks.first(where: \.isDefault)?.languageCode
        ).fingerprint.hex

        let effectiveBaseline = EpisodeExportRecordStore.resolveEffectiveRecord(
            from: exportRecords,
            currentMasteringFingerprint: fingerprint,
            currentSubtitleRevision: digest.table.subtitleRevision
        )
        let alreadyVerified: Bool = {
            guard config.skipAlreadyVerified, let record = effectiveBaseline else { return false }
            return record.verificationStatus.isVerified
                && record.matchesCurrentState(masteringFingerprint: fingerprint, subtitleRevision: digest.table.subtitleRevision)
                && record.recordedOutputExistsOnDisk()
        }()

        let readiness = MasteringReadinessSnapshot(
            exportableCueCount: digest.table.exportable,
            flaggedCueCount: digest.flaggedCount,
            openTheaterQCNotes: openTheaterNotes,
            preExportQCErrors: qcReport.errorCount,
            preExportQCWarnings: qcReport.warningCount,
            missingFontCount: 0,
            hasSourceVideo: sourceVideoURL != nil
        )

        let input = AutoMasterEpisodeInput(
            jobID: snapshot.jobID,
            episodeTitle: snapshot.title,
            presetName: snapshot.presetName,
            planRequest: planRequest,
            readiness: readiness,
            sourceVideoReadable: sourceReadable,
            sourceVideoByteSize: sourceByteSize,
            theaterQCStoreUnreadable: theaterUnreadable,
            checkpointsStoreUnreadable: checkpointsUnreadable,
            exportHistoryStoreUnreadable: exportHistoryUnreadable,
            staleRequiredStages: staleRequired,
            incompleteRequiredStages: incompleteRequired,
            unapprovedTextCueCount: digest.unapprovedTextCount,
            unapprovedTimingCueCount: digest.unapprovedTimingCount,
            requireAllTextApprovedInStrict: config.requireAllTextApprovedInStrict,
            requireAllTimingApprovedInStrict: config.requireAllTimingApprovedInStrict,
            masteringFingerprint: fingerprint,
            alreadyVerifiedMatchingFingerprint: alreadyVerified
        )
        return (input, context)
    }

    @concurrent
    private nonisolated static func executeSingleEpisodeAutoMasterOffMain(
        snapshot: AutoMasterJobSnapshot,
        digest: AutoMasterCueDigest,
        input: AutoMasterEpisodeInput,
        context frozen: ExportContext,
        approvedDestinations: [String],
        currentSources: @escaping @MainActor @Sendable () throws -> [String],
        config: SeasonAutoMasterConfig,
        rootDirectory: URL,
        mkvmergePath: String?,
        ffmpegPath: String?,
        ffprobePath: String?
    ) async throws -> SeasonAutoMasterEpisodeResult {
        try Task.checkCancellation()
        let plan = MasteringOperationsEngine.buildExportPlan(input.planRequest)
        let destination = input.planRequest.directory
        @Sendable func validateDestinations() async throws -> [String] {
            let sources = try await currentSources()
            guard !plan.hasBlockingCollisions, plan.resolvedDestinations == approvedDestinations else {
                throw SubtitleExportError.writeFailed(fileName: snapshot.title, reason: "Destinations changed. Run Dry Run again.")
            }
            try ExportFileSafety.validate(plan.targets.map(\.url), protecting: sources.map { URL(fileURLWithPath: $0) })
            return sources
        }
        var context = frozen
        context.additionalInputPaths = try await validateDestinations()
        context.approvedDestinations = approvedDestinations
        let dual = input.planRequest.dualHonorificTracks
        let fpPack = context.computeMasteringFingerprint(
            dualHonorifics: dual.count >= 2, defaultTrackLanguage: dual.first(where: \.isDefault)?.languageCode
        )
        guard fpPack.fingerprint.hex == input.masteringFingerprint else {
            throw SubtitleExportError.writeFailed(fileName: snapshot.title, reason: "Inputs changed. Run Dry Run again.")
        }
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let theaterStore = TheaterQCNoteStore.forJob(snapshot.jobID, rootDirectory: rootDirectory)
        if config.includeReleaseNotes && context.includeTheaterQCNotes,
           let notes = try? theaterStore.load(), !notes.isEmpty {
            context.options.releaseNotesAppendix = TheaterQCEngine.formatMarkdownSection(notes: notes)
        }

        context.readSongs()
        // Deterministic local mastering only — strictly zero AI / zero worker inference!
        let mastering = ExportMasteringRequest(
            launch: nil,
            dualHonorifics: config.includeDualHonorifics,
            honorificsEngine: HonorificsExportEngine(
                policy: context.policy,
                customHonorifics: context.customHonorifics,
                glossary: context.glossaryEntries
            ),
            snapFrames: false,
            collectFonts: false,
            excludeSystemFonts: true,
            hygiene: false,
            hygieneMergePaths: []
        )

        let outcome = try await context.exportMastered(
            to: destination,
            format: config.effectiveFormat,
            injectTemplates: false,
            includeKaraoke: false,
            mastering: mastering,
            purgeCache: nil
        )
        try Task.checkCancellation()

        var writtenPaths = outcome.allWrittenURLs.map(\.path)
        let muxTracks = outcome.assSidecars.isEmpty ? outcome.vttSidecars : outcome.assSidecars
        let singleSub = outcome.result.assURL ?? outcome.result.srtURL ?? outcome.result.vttURL
        // Optional lightweight 3-state font portability classification on the first written ASS script.
        var portabilityState: FontPortabilityState?
        if let firstASS = outcome.assURLs.first,
           let scriptText = try? String(contentsOf: firstASS, encoding: .utf8), !scriptText.isEmpty
        {
            if let report = try? await FontPortabilitySimulator.simulateWithPsychoFrame(
                script: scriptText,
                canvasWidth: context.options.videoWidth,
                canvasHeight: context.options.videoHeight,
                fontSources: [],
                attachedFontNames: [],
                times: .midpoints
            ) {
                portabilityState = report.overallState
            }
        }
        try Task.checkCancellation()

        if config.includeMKVMux, let source = context.muxSource, singleSub != nil || !muxTracks.isEmpty {
            guard let outputURL = plan.mkvTarget?.url else {
                throw SubtitleExportError.writeFailed(fileName: snapshot.title, reason: "Missing MKV destination. Run Dry Run again.")
            }
            let subtitleInputs: [MKVSubtitleTrackInput] = if muxTracks.isEmpty, let singleSub {
                [MKVSubtitleTrackInput(url: singleSub, title: "English (Multi Lock-on)", languageCode: "eng", isDefault: true, isForced: false)]
            } else {
                muxTracks.map { $0.track.muxInput(url: $0.url) }
            }
            let muxOptions = MKVMuxOptions(
                trackTitle: subtitleInputs[0].title,
                languageCode: subtitleInputs[0].languageCode,
                isDefaultTrack: subtitleInputs[0].isDefault,
                isForcedTrack: subtitleInputs[0].isForced,
                fontAttachmentPaths: [],
                chapters: nil,
                allowOrderedChapterOverwrite: false,
                outputURL: outputURL
            )

            if config.verifyStagedMKV {
                let timestamps = VerifiedMasterEngine.representativeSampleTimestampsMs(
                    from: digest.table.cues,
                    globalTimingOffsetMs: context.options.assStyle.globalTimingOffsetMs
                )
                let inventory = try await VerifiedMasterEngine.probeMKVWithPsychoFrame(source, ffprobePath: ffprobePath)
                let renderChecks = try ExpectedASSRenderCheck.required(outcome.assURLs, timestamps: timestamps)
                let maxCueEndMs = digest.table.cues
                    .filter { !$0.isNoise }
                    .map { max(0, $0.endMs + context.options.assStyle.globalTimingOffsetMs) }
                    .max() ?? 0
                let expectation = MasterVerificationExpectation(
                    outputFilename: outputURL.lastPathComponent,
                    sourceVideoInfo: context.sourceVideoInfo,
                    sourceSubtitleTracks: inventory.subtitleTracks,
                    expectedSubtitleTracks: subtitleInputs.map(ExpectedMKVSubtitleTrack.init),
                    expectedFontAttachmentFilenames: [],
                    expectedChapters: [],
                    maxCueEndMs: maxCueEndMs,
                    assRenderChecks: renderChecks,
                    canvasWidth: context.options.videoWidth,
                    canvasHeight: context.options.videoHeight,
                    fontAttachmentPaths: [],
                    runAudioQC: config.includeAudioQC
                )

                do {
                    let (muxed, report) = try await MKVMuxer.muxAndVerify(
                        sourceVideoURL: source,
                        subtitleTracks: subtitleInputs,
                        options: muxOptions,
                        mkvmergePath: mkvmergePath,
                        ffmpegPath: ffmpegPath,
                        ffprobePath: ffprobePath,
                        sourceHasOrderedChapters: context.hasOrderedChapters,
                        validatePromotion: { _ = try await validateDestinations() }
                    ) { stagedURL, _ in
                        try await VerifiedMasterEngine.verifyStagedMKVWithPsychoFrame(
                            at: stagedURL,
                            expectation: expectation,
                            ffprobePath: ffprobePath
                        )
                    }
                    // Promotion commits the export. Complete its history even if Stop just arrived.
                    writtenPaths.append(muxed.outputURL.path)
                    try context.recordAutoMasterHistory(
                        format: .mkv, paths: writtenPaths, fonts: plan.fontDependencies,
                        policy: config.policy, status: .verified, report: report, inputs: fpPack
                    )
                    return SeasonAutoMasterEpisodeResult(
                        jobID: snapshot.jobID,
                        episodeTitle: snapshot.title,
                        presetName: snapshot.presetName,
                        outcome: .verified,
                        outputFilenames: writtenPaths.map { URL(fileURLWithPath: $0).lastPathComponent },
                        masteringFingerprint: fpPack.fingerprint.hex,
                        verificationReport: report,
                        fontPortabilityState: portabilityState
                    )
                } catch let err as VerifiedMasterError {
                    if let report = err.report {
                        try context.recordAutoMasterHistory(
                            format: .mkv, paths: writtenPaths, fonts: plan.fontDependencies,
                            policy: config.policy, status: .verificationFailed(report.summary), report: report, inputs: fpPack
                        )
                        return SeasonAutoMasterEpisodeResult(
                            jobID: snapshot.jobID,
                            episodeTitle: snapshot.title,
                            presetName: snapshot.presetName,
                            outcome: .failed(reason: err.localizedDescription),
                            outputFilenames: writtenPaths.map { URL(fileURLWithPath: $0).lastPathComponent },
                            masteringFingerprint: fpPack.fingerprint.hex,
                            verificationReport: report,
                            fontPortabilityState: portabilityState
                        )
                    }
                    throw err
                }
            } else {
                let (muxed, _) = try await MKVMuxer.muxAndVerify(
                    sourceVideoURL: source,
                    subtitleTracks: subtitleInputs,
                    options: muxOptions,
                    mkvmergePath: mkvmergePath,
                    ffmpegPath: ffmpegPath,
                    ffprobePath: ffprobePath,
                    sourceHasOrderedChapters: context.hasOrderedChapters,
                    validatePromotion: { _ = try await validateDestinations() }
                ) { _, _ in () }
                writtenPaths.append(muxed.outputURL.path)
            }
        }

        // Unverified MKV or sidecar-only export.
        let recordedFormat: SubtitleExportFormat = config.includeMKVMux ? .mkv : .combined
        try context.recordAutoMasterHistory(
            format: recordedFormat, paths: writtenPaths, fonts: plan.fontDependencies,
            policy: config.policy, status: .unverifiedExported, report: nil, inputs: fpPack
        )
        return SeasonAutoMasterEpisodeResult(
            jobID: snapshot.jobID,
            episodeTitle: snapshot.title,
            presetName: snapshot.presetName,
            outcome: .exportedUnverified,
            outputFilenames: writtenPaths.map { URL(fileURLWithPath: $0).lastPathComponent },
            masteringFingerprint: fpPack.fingerprint.hex,
            verificationReport: nil,
            fontPortabilityState: portabilityState
        )
    }
}

extension ExportContext {
    /// This synchronous commit must run even when the promoting task was just cancelled.
    nonisolated func recordAutoMasterHistory(
        format: SubtitleExportFormat, paths: [String], fonts: [String], policy: MasteringPolicy,
        status: ExportVerificationStatus, report: MasterVerificationReport?,
        inputs: (fingerprint: MasteringFingerprint, sourceFingerprint: String?, summary: MasteringExportInputsSummary)
    ) throws {
        do {
            guard try recordExportHistory(
                format: format, destinationPaths: paths, fontDependencies: fonts, masteringPolicy: policy,
                verificationStatus: status, masteringFingerprint: inputs.fingerprint.hex,
                sourceFingerprintOverride: inputs.sourceFingerprint, verificationReport: report,
                masteringInputsSummary: inputs.summary
            ) != nil else { throw CocoaError(.fileNoSuchFile) }
        } catch {
            let outcome = status.failureReason.map { "Verification failed. \($0)" }
                ?? (format == .mkv ? "The MKV was promoted." : "The sidecars were exported.")
            throw SubtitleExportError.writeFailed(
                fileName: "Export history", reason: "\(outcome) Could not save export history. \(error.localizedDescription)"
            )
        }
    }
}
