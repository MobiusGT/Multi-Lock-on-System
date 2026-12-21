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
                let hasLowText = !cue.engineBText.isEmpty && Stage2ConfidenceTier(score: cue.stage2Confidence) == .low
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
    var inputPaths: [String] = []
    let sourcePath: String
    let mediaPath: String
    let videoWidth: Int
    let videoHeight: Int
    let durationMs: Int
    let hasOrderedChapters: Bool
    let chapters: [MultiLockOnSystemKit.MediaChapter]
    let sourceVideoInfo: ProbedMediaInfo
    let phase: EpisodeJobPhase
    let cacheInputs: StageCacheInputs
    let explicitlyStale: Set<PipelineStage>
    let runsStage2: Bool
    let assStyleOptions: ASSStyleOptions
    let assStyleProfile: ShowPresetASSStyleProfile?
    let speakerStyleOverrides: [String: CharacterDialogueStyleOverride]
    let staffCredits: ShowStaffCredits?
    let filenameTemplate: ExportFilenameTemplate?
    let honorificsPolicy: HonorificsPolicy
    let customHonorifics: [CustomHonorificRule]
    let glossaryEntries: [ShowGlossaryEntry]
    let openingTemplatePath: String?
    let endingTemplatePath: String?
    let revisions: [TranslationRevisionEntry]
    let includeTheaterQCNotes: Bool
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
        session.isBuildingDryRun = true
        session.errorMessage = nil

        let snapshots = autoMasterJobSnapshots(presetFilterID: session.presetFilterID)
        let config = session.config
        let container = container
        let root = presetAssetsRootDirectory

        session.dryRunTask = Task { [weak self, weak session] in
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

        session.queueTask = Task { [weak self, weak session] in
            var resultsByJob = preserved
            var wasCancelled = false

            defer {
                if let self, let session, self.seasonAutoMasterSession === session {
                    let ordered = dryRun.episodes.compactMap { resultsByJob[$0.jobID] }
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

                // Already marked skip during Dry Run (unless explicitly retrying a failed episode).
                if retryOnlyJobIDs == nil, !dryRunEpisode.action.isWillMaster {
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
                guard let liveSnapshot = self.autoMasterJobSnapshots(presetFilterID: nil)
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

                    let liveInput = try await Self.buildSingleAutoMasterInputOffMain(
                        snapshot: liveSnapshot,
                        digest: liveDigest,
                        config: config,
                        rootDirectory: root
                    )
                    try Task.checkCancellation()

                    // If mastering inputs drifted since Dry Run (and this isn't an explicit retry), skip cleanly!
                    if retryOnlyJobIDs == nil,
                       !dryRunEpisode.masteringFingerprint.isEmpty,
                       liveInput.masteringFingerprint != dryRunEpisode.masteringFingerprint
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

                    let epResult = try await Self.executeSingleEpisodeAutoMasterOffMain(
                        snapshot: liveSnapshot,
                        digest: liveDigest,
                        input: liveInput,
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

        Task { [weak self] in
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
                guard let self else { return }
                let report = SeasonReleaseReportGenerator.buildReport(
                    seasonTitle: seasonTitle,
                    from: rows,
                    effectiveRecordsByJob: effectiveRecords
                )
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

        Task {
            do {
                try await BackgroundIO.run {
                    let payload: Data
                    switch format {
                    case .markdown:
                        payload = Data(SeasonReleaseReportGenerator.renderMarkdown(report).utf8)
                    case .json:
                        payload = try SeasonReleaseReportGenerator.renderJSONData(report)
                    }
                    try payload.write(to: destination, options: .atomic)
                }
                onSuccess(destination)
            } catch {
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
        return jobs.compactMap { job -> AutoMasterJobSnapshot? in
            let preset = job.presetUID.flatMap { uid in presets.first { $0.uid == uid } }
                ?? presets.first { $0.name == job.presetName } ?? presets.first
            if let filter = presetFilterID, preset?.uid != filter {
                return nil
            }
            let plan = bitmapPipelinePlan(for: job)
            return AutoMasterJobSnapshot(
                jobID: job.uid,
                title: job.title,
                presetID: preset?.uid,
                presetName: preset?.name ?? job.presetName,
                inputPaths: job.exportInputPaths,
                sourcePath: job.sourcePath,
                mediaPath: job.effectiveMediaPath,
                videoWidth: max(1, job.videoWidth),
                videoHeight: max(1, job.videoHeight),
                durationMs: max(0, Int((job.durationSeconds * 1_000).rounded())),
                hasOrderedChapters: job.hasOrderedChapters,
                chapters: job.probedChapters,
                sourceVideoInfo: job.probedMediaInfo,
                phase: EpisodeJobPhase(job.status),
                cacheInputs: stageCacheInputs(for: job),
                explicitlyStale: job.staleStages,
                runsStage2: plan.runsStage2VLM,
                assStyleOptions: preset?.assStyleOptions ?? .default,
                assStyleProfile: preset?.assStyleProfile,
                speakerStyleOverrides: preset?.characterSheet.speakerDialogueStyleOverrides ?? [:],
                staffCredits: preset.flatMap { $0.staffCredits.isEmpty ? nil : $0.staffCredits },
                filenameTemplate: preset?.resolvedExportFilenameTemplate,
                honorificsPolicy: preset?.honorificsPolicy ?? .flagMismatches,
                customHonorifics: preset?.customHonorifics ?? [],
                glossaryEntries: preset?.glossaryEntries ?? [],
                openingTemplatePath: preset?.openingTemplateASSPath,
                endingTemplatePath: preset?.endingTemplateASSPath,
                revisions: job.translationRevisions,
                includeTheaterQCNotes: theaterQCIncludeInReleaseNotes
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
            let input = try await buildSingleAutoMasterInputOffMain(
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
    ) async throws -> AutoMasterEpisodeInput {
        try Task.checkCancellation()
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
            assStyle: snapshot.assStyleOptions
        )

        let honorificsEngine = HonorificsExportEngine(
            policy: snapshot.honorificsPolicy,
            customHonorifics: snapshot.customHonorifics,
            glossary: snapshot.glossaryEntries
        )
        let honorificAnalysis = (config.includeDualHonorifics && digest.table.exportable > 0)
            ? (try? honorificsEngine.analyze(digest.table.honorifics))
            : nil
        let dualTracks = (honorificAnalysis?.hasHonorificVariants == true) ? (honorificAnalysis?.tracks ?? []) : []

        let trimmedMedia = snapshot.mediaPath.trimmingCharacters(in: .whitespacesAndNewlines)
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
            if !snapshot.sourcePath.isEmpty {
                return URL(fileURLWithPath: snapshot.sourcePath).deletingLastPathComponent()
            }
            return fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        }()

        let stem = SubtitleExporter.baseFilenameStem(forVideoPath: snapshot.sourcePath, fallbackTitle: snapshot.title)
        let planRequest = MasteringExportPlanRequest(
            directory: targetDir,
            protectedInputURLs: snapshot.inputPaths.map { URL(fileURLWithPath: $0) },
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
            staffCredits: snapshot.staffCredits,
            filenameTemplate: snapshot.filenameTemplate,
            fontAttachmentPaths: [],
            assStyleProfile: snapshot.assStyleProfile,
            speakerStyleOverrides: snapshot.speakerStyleOverrides,
            defaultASSFontName: snapshot.assStyleOptions.assFontName,
            policy: config.policy
        )

        let sourceFP: String? = {
            guard sourceReadable, let sourceVideoURL else { return nil }
            return (try? ZGMFXMediaFingerprint.make(fileURL: sourceVideoURL, durationMs: snapshot.durationMs))?.partialHash
        }()
        let defaultTrackLang = dualTracks.first(where: \.isDefault)?.languageCode
            ?? ((dualTracks.count >= 2 && snapshot.honorificsPolicy == .keep) ? "enm" : "eng")
        let fpInput = MasteringFingerprintInput(
            subtitleRevision: digest.table.subtitleRevision,
            assStyleOptions: snapshot.assStyleOptions,
            assStyleProfile: snapshot.assStyleProfile,
            staffCredits: snapshot.staffCredits,
            chapters: snapshot.chapters.map(MasteringChapterInput.init),
            fontAttachments: [],
            honorifics: MasteringHonorificsInput(
                dualTracksEnabled: dualTracks.count >= 2,
                policy: snapshot.honorificsPolicy,
                defaultTrackLanguage: defaultTrackLang,
                customHonorifics: snapshot.customHonorifics
            ),
            sourceMediaFingerprint: sourceFP,
            speakerStyleOverrides: snapshot.speakerStyleOverrides
        )
        let fingerprint = MasteringOperationsEngine.computeMasteringFingerprint(fpInput).hex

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

        return AutoMasterEpisodeInput(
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
    }

    @concurrent
    private nonisolated static func executeSingleEpisodeAutoMasterOffMain(
        snapshot: AutoMasterJobSnapshot,
        digest: AutoMasterCueDigest,
        input: AutoMasterEpisodeInput,
        config: SeasonAutoMasterConfig,
        rootDirectory: URL,
        mkvmergePath: String?,
        ffmpegPath: String?,
        ffprobePath: String?
    ) async throws -> SeasonAutoMasterEpisodeResult {
        try Task.checkCancellation()
        let plan = MasteringOperationsEngine.buildExportPlan(input.planRequest)
        let destination = input.planRequest.directory
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        var exportOptions = SubtitleExportOptions(
            videoWidth: snapshot.videoWidth,
            videoHeight: snapshot.videoHeight,
            title: snapshot.title,
            presetName: snapshot.presetName,
            sourceLanguage: snapshot.cacheInputs.preset.sourceLanguage,
            assStyle: snapshot.assStyleOptions,
            assStyleProfile: snapshot.assStyleProfile,
            speakerStyleOverrides: snapshot.speakerStyleOverrides.isEmpty ? nil : snapshot.speakerStyleOverrides,
            staffCredits: snapshot.staffCredits,
            filenameTemplate: snapshot.filenameTemplate
        )
        exportOptions.exportASS = config.includeASS
        exportOptions.exportSRT = config.includeSRT
        exportOptions.exportVTT = config.includeVTT
        exportOptions.exportReleaseNotes = config.includeReleaseNotes

        let theaterStore = TheaterQCNoteStore.forJob(snapshot.jobID, rootDirectory: rootDirectory)
        if config.includeReleaseNotes && snapshot.includeTheaterQCNotes,
           let notes = try? theaterStore.load(), !notes.isEmpty
        {
            exportOptions.releaseNotesAppendix = TheaterQCEngine.formatMarkdownSection(notes: notes)
        }

        var context = ExportContext(
            id: snapshot.jobID,
            isComparison: false,
            sourcePath: snapshot.sourcePath,
            mediaPath: snapshot.mediaPath,
            trackPath: nil,
            revisions: snapshot.revisions,
            chapters: snapshot.chapters,
            hasOrderedChapters: snapshot.hasOrderedChapters,
            durationMs: snapshot.durationMs,
            honorificsPolicy: snapshot.honorificsPolicy.rawValue,
            glossary: [],
            presetUID: snapshot.presetID,
            glossaryEntries: snapshot.glossaryEntries,
            sceneBoundaries: [],
            sceneCutsCacheDirectory: nil,
            opening: snapshot.openingTemplatePath,
            ending: snapshot.endingTemplatePath,
            options: exportOptions,
            table: digest.table
        )
        context.templates = ChapterHelper.matchedTemplates(
            chapters: snapshot.chapters,
            openingTemplatePath: snapshot.openingTemplatePath,
            endingTemplatePath: snapshot.endingTemplatePath
        )
        context.additionalInputPaths = snapshot.inputPaths
        context.muxSource = input.planRequest.sourceVideoURL
        context.exportRecordStore = EpisodeExportRecordStore.forJob(snapshot.jobID, rootDirectory: rootDirectory)
        context.filenameTemplate = snapshot.filenameTemplate
        context.sourceVideoInfo = snapshot.sourceVideoInfo
        context.customHonorifics = snapshot.customHonorifics

        // Deterministic local mastering only — strictly zero AI / zero worker inference!
        let mastering = ExportMasteringRequest(
            launch: nil,
            dualHonorifics: config.includeDualHonorifics,
            honorificsEngine: HonorificsExportEngine(
                policy: snapshot.honorificsPolicy,
                customHonorifics: snapshot.customHonorifics,
                glossary: snapshot.glossaryEntries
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
            injectTemplates: config.includeASS && !context.templates.isEmpty,
            includeKaraoke: false,
            mastering: mastering,
            purgeCache: nil
        )
        try Task.checkCancellation()

        var writtenPaths = outcome.allWrittenURLs.map(\.path)
        let muxTracks = outcome.assSidecars
        let singleSub = outcome.result.assURL ?? outcome.result.srtURL ?? outcome.result.vttURL
        let defaultLang = muxTracks.first(where: { $0.track.isDefault })?.track.languageCode ?? "eng"
        let fpPack = context.computeMasteringFingerprint(
            dualHonorifics: !muxTracks.isEmpty,
            defaultTrackLanguage: defaultLang,
            chapters: nil,
            fontAttachmentPaths: []
        )

        // Optional lightweight 3-state font portability classification on the first written ASS script.
        var portabilityState: FontPortabilityState?
        if let firstASS = outcome.assURLs.first,
           let scriptText = try? String(contentsOf: firstASS, encoding: .utf8), !scriptText.isEmpty
        {
            if let report = try? await FontPortabilitySimulator.simulateWithPsychoFrame(
                script: scriptText,
                canvasWidth: snapshot.videoWidth,
                canvasHeight: snapshot.videoHeight,
                fontSources: [],
                attachedFontNames: [],
                times: .midpoints
            ) {
                portabilityState = report.overallState
            }
        }
        try Task.checkCancellation()

        if config.includeMKVMux, let source = context.muxSource, singleSub != nil || !muxTracks.isEmpty {
            let outputURL = plan.mkvTarget?.url ?? MKVMuxer.defaultOutputURL(
                forSourceVideo: source,
                inDirectory: destination,
                stem: context.stem(for: .mkv)
            )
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
                    globalTimingOffsetMs: snapshot.assStyleOptions.globalTimingOffsetMs
                )
                let renderChecks: [ExpectedASSRenderCheck] = outcome.assURLs.compactMap { url in
                    guard let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else { return nil }
                    return ExpectedASSRenderCheck(label: url.lastPathComponent, script: text, sampleTimestampsMs: timestamps)
                }
                let maxCueEndMs = digest.table.cues
                    .filter { !$0.isNoise }
                    .map { max(0, $0.endMs + snapshot.assStyleOptions.globalTimingOffsetMs) }
                    .max() ?? 0
                let expectation = MasterVerificationExpectation(
                    outputFilename: outputURL.lastPathComponent,
                    sourceVideoInfo: snapshot.sourceVideoInfo,
                    expectedSubtitleTracks: subtitleInputs.map(ExpectedMKVSubtitleTrack.init),
                    expectedFontAttachmentFilenames: [],
                    expectedChapters: [],
                    maxCueEndMs: maxCueEndMs,
                    assRenderChecks: renderChecks,
                    canvasWidth: snapshot.videoWidth,
                    canvasHeight: snapshot.videoHeight,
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
                        sourceHasOrderedChapters: snapshot.hasOrderedChapters
                    ) { stagedURL, _ in
                        try await VerifiedMasterEngine.verifyStagedMKVWithPsychoFrame(
                            at: stagedURL,
                            expectation: expectation,
                            ffprobePath: ffprobePath
                        )
                    }
                    try Task.checkCancellation()
                    writtenPaths.append(muxed.outputURL.path)
                    _ = try context.recordExportHistory(
                        format: .mkv,
                        destinationPaths: writtenPaths,
                        fontDependencies: plan.fontDependencies,
                        masteringPolicy: config.policy,
                        verificationStatus: .verified,
                        masteringFingerprint: fpPack.fingerprint.hex,
                        sourceFingerprintOverride: fpPack.sourceFingerprint,
                        verificationReport: report,
                        masteringInputsSummary: fpPack.summary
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
                        _ = try? context.recordExportHistory(
                            format: .mkv,
                            destinationPaths: writtenPaths,
                            fontDependencies: plan.fontDependencies,
                            masteringPolicy: config.policy,
                            verificationStatus: .verificationFailed(report.summary),
                            masteringFingerprint: fpPack.fingerprint.hex,
                            sourceFingerprintOverride: fpPack.sourceFingerprint,
                            verificationReport: report,
                            masteringInputsSummary: fpPack.summary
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
                let muxed = try await MKVMuxer.mux(
                    sourceVideoURL: source,
                    subtitleTracks: subtitleInputs,
                    options: muxOptions,
                    mkvmergePath: mkvmergePath,
                    ffmpegPath: ffmpegPath,
                    ffprobePath: ffprobePath,
                    sourceHasOrderedChapters: snapshot.hasOrderedChapters
                )
                try Task.checkCancellation()
                writtenPaths.append(muxed.outputURL.path)
            }
        }

        // Unverified MKV or sidecar-only export.
        let recordedFormat: SubtitleExportFormat = config.includeMKVMux ? .mkv : .combined
        _ = try context.recordExportHistory(
            format: recordedFormat,
            destinationPaths: writtenPaths,
            fontDependencies: plan.fontDependencies,
            masteringPolicy: config.policy,
            verificationStatus: .unverifiedExported,
            masteringFingerprint: fpPack.fingerprint.hex,
            sourceFingerprintOverride: fpPack.sourceFingerprint,
            masteringInputsSummary: fpPack.summary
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
