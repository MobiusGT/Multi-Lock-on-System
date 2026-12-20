import Foundation

// MARK: - 12-19b Season Progress Matrix
//
// Pure, deterministic season readiness. The app snapshots each Extraction Job, its cues, Stage Cache states,
// Theater QC notes, Pre-Export Subtitle QC counts and export evidence into plain values (never SwiftData
// models), then calls `SeasonProgressMatrixEngine.evaluate(inputs:)` off the main actor.

/// The eight columns of the matrix, in pipeline order.
public enum SeasonProgressStage: String, CaseIterable, Identifiable, Codable, Sendable {
    case bitmap
    case audioSTT
    case ocrEnrichment
    case review
    case chapters
    case theaterQC
    case preExportQC
    case export

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .bitmap: "Stage 1 / Bitmap"
        case .audioSTT: "Stage 1.5 STT"
        case .ocrEnrichment: "Stage 2 / 2.5"
        case .review: "Review"
        case .chapters: "OP/ED & Chapters"
        case .theaterQC: "Theater QC"
        case .preExportQC: "Pre-Export QC"
        case .export: "Dual eng/enm & Export"
        }
    }

    public var symbol: String {
        switch self {
        case .bitmap: "rectangle.dashed"
        case .audioSTT: "waveform"
        case .ocrEnrichment: "text.viewfinder"
        case .review: "checklist.checked"
        case .chapters: "list.number"
        case .theaterQC: "theatermasks"
        case .preExportQC: "checkmark.shield"
        case .export: "square.and.arrow.up"
        }
    }

    /// Every stage but Export must be satisfied before an episode is ready to master.
    public var gatesMastering: Bool { self != .export }
}

/// Semantic tone for a cell. The app maps it to its status colors and always pairs it with `symbol` and text.
public enum SeasonStageTone: String, Sendable {
    case success
    case warning
    case error
    case attention
    case progress
    case neutral
}

public enum SeasonStageCellState: Hashable, Sendable {
    case done
    /// Short visible summary, such as `3 flagged` or `2 errors`.
    case warning(String)
    case stale
    case inProgress
    case notRun
    case notApplicable

    public var title: String {
        switch self {
        case .done: "Done"
        case .warning(let summary): summary
        case .stale: "Stale"
        case .inProgress: "In Progress"
        case .notRun: "Not Run"
        case .notApplicable: "Not Applicable"
        }
    }

    public var symbol: String {
        switch self {
        case .done: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .stale: "clock.arrow.circlepath"
        case .inProgress: "arrow.trianglehead.2.clockwise"
        case .notRun: "circle.dashed"
        case .notApplicable: "minus.circle"
        }
    }

    public var tone: SeasonStageTone {
        switch self {
        case .done: .success
        case .warning: .warning
        case .stale: .attention
        case .inProgress: .progress
        case .notRun, .notApplicable: .neutral
        }
    }
}

/// One stage of one episode. `isSatisfied` decides completion and readiness; advisory warnings
/// (QC warnings, stale caches, OP/ED hints) stay satisfied, blocking ones do not.
public struct SeasonStageCell: Hashable, Identifiable, Sendable {
    public var id: SeasonProgressStage { stage }
    public let stage: SeasonProgressStage
    public let state: SeasonStageCellState
    public let detail: String
    public let isSatisfied: Bool

    public init(stage: SeasonProgressStage, state: SeasonStageCellState, detail: String, isSatisfied: Bool) {
        self.stage = stage
        self.state = state
        self.detail = detail
        self.isSatisfied = isSatisfied
    }

    public var isApplicable: Bool { state != .notApplicable }

    /// Tooltip text: stage, state and the plain-English detail.
    public var helpText: String {
        detail.isEmpty ? "\(stage.title): \(state.title)" : "\(stage.title): \(state.title). \(detail)"
    }

    /// VoiceOver label that never relies on color.
    public var accessibilityDescription: String { helpText }
}

/// The one next step for an episode, in strict priority order.
public enum SeasonNextActionKind: String, CaseIterable, Identifiable, Comparable, Sendable {
    case extract
    case reviewFlagged
    case resolveTheaterQC
    case fixPreExportQC
    case exportMaster
    case ready

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .extract: "Extract"
        case .reviewFlagged: "Review"
        case .resolveTheaterQC: "Theater QC"
        case .fixPreExportQC: "Fix QC"
        case .exportMaster: "Export"
        case .ready: "Ready"
        }
    }

    public var symbol: String {
        switch self {
        case .extract: "play.circle"
        case .reviewFlagged: "checklist.checked"
        case .resolveTheaterQC: "theatermasks"
        case .fixPreExportQC: "checkmark.shield"
        case .exportMaster: "square.and.arrow.up"
        case .ready: "checkmark.seal.fill"
        }
    }

    public var detail: String {
        switch self {
        case .extract: "Finish extraction in Capture & Queue"
        case .reviewFlagged: "Clear the flagged cues in Flagged Review"
        case .resolveTheaterQC: "Resolve the open notes in Theater QC Mode"
        case .fixPreExportQC: "Fix the Pre-Export Subtitle QC errors in the export sheet"
        case .exportMaster: "Export the master subtitles"
        case .ready: "Mastered and exported"
        }
    }

    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rank < rhs.rank }
}

/// Extraction Job lifecycle without the app's SwiftData type.
public enum EpisodeJobPhase: String, CaseIterable, Codable, Sendable {
    case queued
    case extracting
    case paused
    case completed
    case failed
}

/// Whether a Show Preset OP or ED `.ass` template is set and present on disk.
public enum EpisodeTemplateStatus: String, Codable, Sendable {
    case none
    case missingFile
    case ready
}

/// Post-gating export lifecycle states (plus `.notReady` while upstream blockers exist).
public enum EpisodeExportReadinessState: String, CaseIterable, Codable, Equatable, Sendable {
    /// Upstream extraction, review, Theater QC, or Pre-Export QC blockers remain.
    case notReady
    /// Zero blockers, not exported yet.
    case ready
    /// Exported matching the current mastering inputs, not yet MKV-verified.
    case exported
    /// Verified MKV master matching the current mastering inputs.
    case verified
    /// Latest MKV verification attempt failed for the current mastering inputs.
    case verificationFailed
    /// Exported previously, but mastering inputs (cues, typography, credits, chapters, fonts, honorifics, or source media) changed.
    case outdated
    /// Recorded master output path no longer exists on disk.
    case missingOutput

    public var title: String {
        switch self {
        case .notReady: "Not Ready"
        case .ready: "Ready"
        case .exported: "Exported (Unverified)"
        case .verified: "Verified"
        case .verificationFailed: "Verification Failed"
        case .outdated: "Outdated"
        case .missingOutput: "Missing Output"
        }
    }

    public var symbol: String {
        switch self {
        case .notReady: "circle.dashed"
        case .ready: "square.and.arrow.up"
        case .exported: "checkmark.circle.fill"
        case .verified: "checkmark.seal.fill"
        case .verificationFailed: "xmark.seal.fill"
        case .outdated: "clock.arrow.circlepath"
        case .missingOutput: "questionmark.folder.fill"
        }
    }

    public var tone: SeasonStageTone {
        switch self {
        case .notReady: .neutral
        case .ready: .progress
        case .exported, .verified: .success
        case .verificationFailed: .error
        case .outdated, .missingOutput: .warning
        }
    }
}

/// One episode's value snapshot. Defaults describe a queued burned-in video with nothing extracted yet.
public struct EpisodeProgressInput: Equatable, Identifiable, Sendable {
    public var id: UUID { jobID }

    public var jobID: UUID
    public var episodeTitle: String
    public var presetID: UUID?
    public var presetName: String
    public var phase: EpisodeJobPhase
    /// The stage running right now, when this job is extracting.
    public var runningStage: PipelineStage?
    /// `StageCacheManager.evaluateStates` for this job. A missing key reads as pending.
    public var stageStates: [PipelineStage: StageCacheState]
    public var isBitmapSource: Bool
    /// A bitmap source with no companion video or audio: Stage 1.5 cannot run.
    public var isStandaloneBitmap: Bool
    /// `BitmapPipelinePlan` routing. A stage the plan skips with nothing cached is not applicable.
    public var runsAudioSTT: Bool
    public var runsStage2: Bool
    public var runsStage25: Bool

    // Review
    public var cueCount: Int
    /// Cues that are not noise, the denominator of the approval ratios.
    public var reviewableCueCount: Int
    public var flaggedCueCount: Int
    public var approvedTextCount: Int
    public var approvedTimingCount: Int

    // OP/ED & Chapters
    public var chapterCount: Int
    public var hasOpeningChapter: Bool
    public var hasEndingChapter: Bool
    public var openingTemplate: EpisodeTemplateStatus
    public var endingTemplate: EpisodeTemplateStatus
    /// Acoustic OP/ED theme signatures saved for this Show Preset.
    public var themeSignatureCount: Int

    // Theater QC
    public var openTheaterQCNotes: Int
    public var resolvedTheaterQCNotes: Int
    public var theaterQCNotesUnreadable: Bool
    /// 12-20a-2 persisted Theater QC viewing completion (`>= 95%` watched or explicitly marked complete).
    public var hasCompletedFullViewing: Bool
    /// 12-20a-2 watched fraction (`0...1`) from `Projects/<id>/theater_qc/viewing_progress.json`.
    public var watchedFraction: Double

    // Pre-Export Subtitle QC
    public var preExportQCErrors: Int
    public var preExportQCWarnings: Int

    // Dual eng/enm & Export
    /// Cues whose `enm` text differs from `eng`. Nil when not analyzed.
    public var honorificVariantCueCount: Int?
    /// An exported subtitle or muxed video found beside the source, newer than the job.
    /// Used only as a backward-compatible fallback when `latestExportRecord` is `nil`.
    public var exportedFilename: String?
    /// 12-15b-1 newest persisted export record from `Projects/<id>/export_history/`.
    public var latestExportRecord: EpisodeExportRecord?
    /// 12-15b-2 full persisted export history (newest-first) for Sidecar-vs-MKV Verified baseline protection.
    /// When non-empty, takes precedence over `latestExportRecord`.
    public var exportRecords: [EpisodeExportRecord]
    /// 12-15b-1 deterministic subtitle revision hash of the episode's current cues.
    public var currentSubtitleRevision: Int?
    /// 12-15b-2 deterministic `MasteringFingerprint.hex` of the episode's current output-affecting mastering inputs.
    public var currentMasteringFingerprint: String?
    /// 12-15b-2 whether the resolved export record's recorded output path still exists on disk (`nil` skips disk check).
    public var recordedOutputExistsOnDisk: Bool?

    public init(
        jobID: UUID = UUID(),
        episodeTitle: String,
        presetID: UUID? = nil,
        presetName: String = "Default",
        phase: EpisodeJobPhase = .queued,
        runningStage: PipelineStage? = nil,
        stageStates: [PipelineStage: StageCacheState] = [:],
        isBitmapSource: Bool = false,
        isStandaloneBitmap: Bool = false,
        runsAudioSTT: Bool = true,
        runsStage2: Bool = true,
        runsStage25: Bool = true,
        cueCount: Int = 0,
        reviewableCueCount: Int? = nil,
        flaggedCueCount: Int = 0,
        approvedTextCount: Int = 0,
        approvedTimingCount: Int = 0,
        chapterCount: Int = 0,
        hasOpeningChapter: Bool = false,
        hasEndingChapter: Bool = false,
        openingTemplate: EpisodeTemplateStatus = .none,
        endingTemplate: EpisodeTemplateStatus = .none,
        themeSignatureCount: Int = 0,
        openTheaterQCNotes: Int = 0,
        resolvedTheaterQCNotes: Int = 0,
        theaterQCNotesUnreadable: Bool = false,
        hasCompletedFullViewing: Bool = false,
        watchedFraction: Double = 0,
        preExportQCErrors: Int = 0,
        preExportQCWarnings: Int = 0,
        honorificVariantCueCount: Int? = nil,
        exportedFilename: String? = nil,
        latestExportRecord: EpisodeExportRecord? = nil,
        exportRecords: [EpisodeExportRecord] = [],
        currentSubtitleRevision: Int? = nil,
        currentMasteringFingerprint: String? = nil,
        recordedOutputExistsOnDisk: Bool? = nil
    ) {
        self.jobID = jobID
        self.episodeTitle = episodeTitle
        self.presetID = presetID
        self.presetName = presetName
        self.phase = phase
        self.runningStage = runningStage
        self.stageStates = stageStates
        self.isBitmapSource = isBitmapSource
        self.isStandaloneBitmap = isStandaloneBitmap
        self.runsAudioSTT = runsAudioSTT
        self.runsStage2 = runsStage2
        self.runsStage25 = runsStage25
        self.cueCount = max(0, cueCount)
        self.reviewableCueCount = max(0, reviewableCueCount ?? cueCount)
        self.flaggedCueCount = max(0, flaggedCueCount)
        self.approvedTextCount = max(0, approvedTextCount)
        self.approvedTimingCount = max(0, approvedTimingCount)
        self.chapterCount = max(0, chapterCount)
        self.hasOpeningChapter = hasOpeningChapter
        self.hasEndingChapter = hasEndingChapter
        self.openingTemplate = openingTemplate
        self.endingTemplate = endingTemplate
        self.themeSignatureCount = max(0, themeSignatureCount)
        self.openTheaterQCNotes = max(0, openTheaterQCNotes)
        self.resolvedTheaterQCNotes = max(0, resolvedTheaterQCNotes)
        self.theaterQCNotesUnreadable = theaterQCNotesUnreadable
        self.hasCompletedFullViewing = hasCompletedFullViewing
        self.watchedFraction = min(1.0, max(0.0, watchedFraction))
        self.preExportQCErrors = max(0, preExportQCErrors)
        self.preExportQCWarnings = max(0, preExportQCWarnings)
        self.honorificVariantCueCount = honorificVariantCueCount.map { max(0, $0) }
        self.exportedFilename = exportedFilename
        self.latestExportRecord = latestExportRecord
        self.exportRecords = exportRecords
        self.currentSubtitleRevision = currentSubtitleRevision
        self.currentMasteringFingerprint = currentMasteringFingerprint
        self.recordedOutputExistsOnDisk = recordedOutputExistsOnDisk
    }
}

/// One matrix row.
public struct EpisodeProgressRow: Equatable, Identifiable, Sendable {
    public var id: UUID { jobID }
    public let jobID: UUID
    public let episodeTitle: String
    public let presetID: UUID?
    public let presetName: String
    public let isStandaloneBitmap: Bool
    /// One cell per `SeasonProgressStage`, in `allCases` order.
    public let cells: [SeasonStageCell]
    public let flaggedCueCount: Int
    public let openTheaterQCNotes: Int
    public let hasCompletedTheaterViewing: Bool
    public let preExportQCErrors: Int
    public let preExportQCWarnings: Int
    /// Satisfied applicable stages over applicable stages, rounded down, `0...100`.
    public let completionPercent: Int
    public let isReadyToMaster: Bool
    public let exportReadiness: EpisodeExportReadinessState
    public let nextAction: SeasonNextActionKind

    public var preExportQCIssueCount: Int { preExportQCErrors + preExportQCWarnings }

    public func cell(_ stage: SeasonProgressStage) -> SeasonStageCell {
        cells.first { $0.stage == stage }
            ?? SeasonStageCell(stage: stage, state: .notApplicable, detail: "", isSatisfied: true)
    }

    public var bitmap: SeasonStageCell { cell(.bitmap) }
    public var audioSTT: SeasonStageCell { cell(.audioSTT) }
    public var ocrEnrichment: SeasonStageCell { cell(.ocrEnrichment) }
    public var review: SeasonStageCell { cell(.review) }
    public var chapters: SeasonStageCell { cell(.chapters) }
    public var theaterQC: SeasonStageCell { cell(.theaterQC) }
    public var preExportQC: SeasonStageCell { cell(.preExportQC) }
    public var export: SeasonStageCell { cell(.export) }
}

/// A Show Preset present in the matrix, for the preset filter.
public struct SeasonPresetOption: Hashable, Identifiable, Sendable {
    public let id: UUID
    public let name: String
    public let episodeCount: Int
}

/// Season rollup plus naturally ordered rows (`Ep 2` before `Ep 10`).
public struct SeasonProgressSummary: Equatable, Sendable {
    public let rows: [EpisodeProgressRow]

    public init(rows: [EpisodeProgressRow]) {
        self.rows = rows.sorted(by: SeasonProgressMatrixEngine.naturalOrder)
    }

    public static let empty = SeasonProgressSummary(rows: [])

    public var totalEpisodes: Int { rows.count }
    public var readyToMasterCount: Int { rows.count(where: \.isReadyToMaster) }
    public var totalFlaggedCues: Int { rows.reduce(0) { $0 + $1.flaggedCueCount } }
    public var totalOpenTheaterQCNotes: Int { rows.reduce(0) { $0 + $1.openTheaterQCNotes } }
    public var totalPreExportQCIssues: Int { rows.reduce(0) { $0 + $1.preExportQCIssueCount } }
    public var totalPreExportQCErrors: Int { rows.reduce(0) { $0 + $1.preExportQCErrors } }

    /// Show Presets with at least one episode, ordered by name.
    public var presets: [SeasonPresetOption] {
        var counts: [UUID: Int] = [:]
        var names: [UUID: String] = [:]
        for row in rows {
            guard let id = row.presetID else { continue }
            counts[id, default: 0] += 1
            if names[id] == nil { names[id] = row.presetName }
        }
        return counts.keys
            .map { SeasonPresetOption(id: $0, name: names[$0] ?? "", episodeCount: counts[$0] ?? 0) }
            .sorted { lhs, rhs in
                lhs.name == rhs.name
                    ? lhs.id.uuidString < rhs.id.uuidString
                    : lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    /// Rows of one Show Preset with totals recomputed. Nil keeps every row.
    public func filtered(presetID: UUID?) -> SeasonProgressSummary {
        guard let presetID else { return self }
        return SeasonProgressSummary(rows: rows.filter { $0.presetID == presetID })
    }
}

public enum SeasonProgressMatrixEngine {
    public static func evaluate(inputs: [EpisodeProgressInput]) -> SeasonProgressSummary {
        SeasonProgressSummary(rows: inputs.map(evaluate))
    }

    public static func evaluate(_ input: EpisodeProgressInput) -> EpisodeProgressRow {
        let bitmap = bitmapCell(input)
        let audio = audioCell(input)
        let ocr = ocrEnrichmentCell(input)
        let extracted = input.cueCount > 0 && [bitmap, audio, ocr].allSatisfy(\.isSatisfied)

        let review = reviewCell(input, extracted: extracted)
        let chapters = chaptersCell(input)
        let theater = theaterQCCell(input, extracted: extracted)
        let preExport = preExportCell(input, extracted: extracted)
        let gating = [bitmap, audio, ocr, review, chapters, theater, preExport]
        let isReady = extracted && gating.allSatisfy(\.isSatisfied)
        let (export, exportReadiness) = exportCell(input, gatesPassed: isReady)
        let cells = gating + [export]

        let applicable = cells.filter(\.isApplicable)
        let satisfied = applicable.count(where: \.isSatisfied)
        let percent = applicable.isEmpty ? 0 : satisfied * 100 / applicable.count

        let next: SeasonNextActionKind = if !extracted {
            .extract
        } else if !review.isSatisfied {
            .reviewFlagged
        } else if !theater.isSatisfied {
            .resolveTheaterQC
        } else if !preExport.isSatisfied {
            .fixPreExportQC
        } else if !export.isSatisfied {
            .exportMaster
        } else {
            .ready
        }

        return EpisodeProgressRow(
            jobID: input.jobID,
            episodeTitle: input.episodeTitle,
            presetID: input.presetID,
            presetName: input.presetName,
            isStandaloneBitmap: input.isStandaloneBitmap,
            cells: cells,
            flaggedCueCount: input.flaggedCueCount,
            openTheaterQCNotes: input.openTheaterQCNotes,
            hasCompletedTheaterViewing: input.hasCompletedFullViewing,
            preExportQCErrors: input.preExportQCErrors,
            preExportQCWarnings: input.preExportQCWarnings,
            completionPercent: min(100, max(0, percent)),
            isReadyToMaster: isReady,
            exportReadiness: exportReadiness,
            nextAction: next
        )
    }

    /// Natural alphanumeric episode order, then Show Preset, then job ID for a stable tie-break.
    static func naturalOrder(_ lhs: EpisodeProgressRow, _ rhs: EpisodeProgressRow) -> Bool {
        let title = lhs.episodeTitle.localizedStandardCompare(rhs.episodeTitle)
        if title != .orderedSame { return title == .orderedAscending }
        let preset = lhs.presetName.localizedStandardCompare(rhs.presetName)
        if preset != .orderedSame { return preset == .orderedAscending }
        return lhs.jobID.uuidString < rhs.jobID.uuidString
    }

    /// Files the export sheet writes into its default folder (the source's parent), newest naming first:
    /// combined `.ass`/`.srt`, dual `eng`/`enm` sidecars, muxed `.mkv`, and standalone `.en` sidecars.
    public static func exportCandidateFilenames(sourcePath: String, mediaPath: String, title: String) -> [String] {
        let combined = SubtitleExporter.baseFilenameStem(forVideoPath: sourcePath, fallbackTitle: title)
        let standalone = SubtitleExporter.baseFilenameStem(
            forVideoPath: mediaPath.isEmpty ? sourcePath : mediaPath, fallbackTitle: title
        ) + ".en"
        var names = [
            "\(combined).ass", "\(combined).srt", "\(combined).vtt",
            "\(combined).eng.ass", "\(combined).enm.ass",
            "\(combined).eng.vtt", "\(combined).enm.vtt",
            "\(combined).muxed.mkv", "\(combined).subtitled.mkv",
            "\(standalone).ass", "\(standalone).srt", "\(standalone).vtt",
        ]
        var seen: Set<String> = []
        names.removeAll { !seen.insert($0).inserted }
        return names
    }

    // MARK: - Extraction stages

    private enum PipelineEvaluation {
        case notApplicable(String)
        case running
        case done(String)
        case stale
        case pending
        /// Completed without a cache record for an optional stage.
        case missing
        case failed
    }

    private static func evaluate(_ stage: PipelineStage, _ input: EpisodeProgressInput, required: Bool, routed: Bool) -> PipelineEvaluation {
        if input.phase == .extracting, input.runningStage == stage { return .running }
        switch input.stageStates[stage] {
        case .running:
            return .running
        case .disabled:
            return .notApplicable("Off in Engines settings")
        case .cached:
            return .done("Cached")
        case .stale:
            return .stale
        case .pending, nil:
            if !routed { return .notApplicable("Not part of this episode’s pipeline") }
            if input.phase == .completed, input.cueCount > 0 {
                return required ? .done("Completed") : .missing
            }
            if input.phase == .failed { return .failed }
            return .pending
        }
    }

    private static func cell(_ stage: SeasonProgressStage, _ evaluation: PipelineEvaluation, name: String) -> SeasonStageCell {
        switch evaluation {
        case .notApplicable(let reason):
            SeasonStageCell(stage: stage, state: .notApplicable, detail: reason, isSatisfied: true)
        case .running:
            SeasonStageCell(stage: stage, state: .inProgress, detail: "\(name) is running now.", isSatisfied: false)
        case .done(let detail):
            SeasonStageCell(stage: stage, state: .done, detail: "\(name): \(detail).", isSatisfied: true)
        case .stale:
            SeasonStageCell(
                stage: stage, state: .stale,
                detail: "\(name) no longer matches the Show Preset or engines. Use Re-run from Stage… to refresh it.",
                isSatisfied: true
            )
        case .pending:
            SeasonStageCell(stage: stage, state: .notRun, detail: "\(name) has not run yet.", isSatisfied: false)
        case .missing:
            SeasonStageCell(
                stage: stage, state: .warning("Not cached"),
                detail: "Extraction finished without a cached \(name) result.", isSatisfied: true
            )
        case .failed:
            SeasonStageCell(
                stage: stage, state: .warning("Failed"),
                detail: "Extraction failed before \(name) finished. Extract again from Capture & Queue.", isSatisfied: false
            )
        }
    }

    private static func bitmapCell(_ input: EpisodeProgressInput) -> SeasonStageCell {
        let name = input.isBitmapSource ? "Bitmap decode" : "Cue detection"
        let evaluation = evaluate(.stage1CueDetection, input, required: true, routed: true)
        if case .done(let detail) = evaluation, input.cueCount > 0 {
            return cell(.bitmap, .done("\(detail) · \(count(input.cueCount, "cue"))"), name: name)
        }
        return cell(.bitmap, evaluation, name: name)
    }

    private static func audioCell(_ input: EpisodeProgressInput) -> SeasonStageCell {
        guard !input.isStandaloneBitmap else {
            return SeasonStageCell(
                stage: .audioSTT, state: .notApplicable,
                detail: "Standalone bitmap subtitles have no companion audio.", isSatisfied: true
            )
        }
        return cell(.audioSTT, evaluate(.stage15AudioSTT, input, required: false, routed: input.runsAudioSTT), name: "Stage 1.5 STT")
    }

    private static func ocrEnrichmentCell(_ input: EpisodeProgressInput) -> SeasonStageCell {
        let parts: [(String, PipelineEvaluation)] = [
            ("Stage 2", evaluate(.stage2VisionOCR, input, required: true, routed: input.runsStage2)),
            ("Stage 2.5", evaluate(.stage25Enrichment, input, required: false, routed: input.runsStage25)),
        ]
        let applicable = parts.filter {
            if case .notApplicable = $0.1 { return false }
            return true
        }
        guard !applicable.isEmpty else {
            return SeasonStageCell(
                stage: .ocrEnrichment, state: .notApplicable,
                detail: "Vision OCR and enrichment are not part of this episode’s pipeline.", isSatisfied: true
            )
        }
        let cells = applicable.map { cell(.ocrEnrichment, $0.1, name: $0.0) }
        let detail = cells.map(\.detail).joined(separator: " ")
        let satisfied = cells.allSatisfy(\.isSatisfied)
        // Most urgent state first: running, blocking warning, not run, advisory warning, stale, done.
        let state: SeasonStageCellState =
            if let running = cells.first(where: { $0.state == .inProgress }) { running.state }
            else if let blocking = cells.first(where: { !$0.isSatisfied && $0.state != .notRun }) { blocking.state }
            else if cells.contains(where: { $0.state == .notRun }) { .notRun }
            else if let advisory = cells.first(where: { if case .warning = $0.state { true } else { false } }) { advisory.state }
            else if cells.contains(where: { $0.state == .stale }) { .stale }
            else { .done }
        return SeasonStageCell(stage: .ocrEnrichment, state: state, detail: detail, isSatisfied: satisfied)
    }

    // MARK: - Review, chapters, Theater QC and Pre-Export QC

    private static func reviewCell(_ input: EpisodeProgressInput, extracted: Bool) -> SeasonStageCell {
        guard extracted else {
            return SeasonStageCell(stage: .review, state: .notRun, detail: "Review opens after extraction finishes.", isSatisfied: false)
        }
        let ratios = "\(percent(input.approvedTextCount, of: input.reviewableCueCount))% text and "
            + "\(percent(input.approvedTimingCount, of: input.reviewableCueCount))% timing approved."
        if input.flaggedCueCount > 0 {
            return SeasonStageCell(
                stage: .review, state: .warning("\(input.flaggedCueCount) flagged"),
                detail: "\(count(input.flaggedCueCount, "flagged cue")) to review. \(ratios)", isSatisfied: false
            )
        }
        return SeasonStageCell(stage: .review, state: .done, detail: "No flagged cues left. \(ratios)", isSatisfied: true)
    }

    private static func chaptersCell(_ input: EpisodeProgressInput) -> SeasonStageCell {
        let hasTemplates = input.openingTemplate != .none || input.endingTemplate != .none
        guard input.chapterCount > 0 || hasTemplates || input.themeSignatureCount > 0 else {
            return SeasonStageCell(
                stage: .chapters, state: .notApplicable,
                detail: "No chapters, OP/ED templates or saved theme signatures.", isSatisfied: true
            )
        }
        var problems: [(short: String, long: String)] = []
        for (label, status, hasChapter) in [
            ("OP", input.openingTemplate, input.hasOpeningChapter),
            ("ED", input.endingTemplate, input.hasEndingChapter),
        ] {
            switch status {
            case .none: break
            case .missingFile: problems.append(("\(label) template missing", "The \(label) template file is missing."))
            case .ready where !hasChapter: problems.append(("No \(label) chapter", "No \(label) chapter matches the \(label) template."))
            case .ready: break
            }
        }
        var parts = [input.chapterCount > 0 ? count(input.chapterCount, "chapter") : "No chapters"]
        if input.openingTemplate == .ready, input.hasOpeningChapter { parts.append("OP template matched") }
        if input.endingTemplate == .ready, input.hasEndingChapter { parts.append("ED template matched") }
        if input.themeSignatureCount > 0 {
            parts.append("\(count(input.themeSignatureCount, "theme signature")) saved for acoustic OP/ED matching")
        }
        let summary = parts.joined(separator: " · ") + "."
        guard !problems.isEmpty else {
            return SeasonStageCell(stage: .chapters, state: .done, detail: summary, isSatisfied: true)
        }
        let short = problems.count == 1 ? problems[0].short : "\(problems.count) issues"
        return SeasonStageCell(
            stage: .chapters, state: .warning(short),
            detail: problems.map(\.long).joined(separator: " ") + " " + summary, isSatisfied: true
        )
    }

    private static func theaterQCCell(_ input: EpisodeProgressInput, extracted: Bool) -> SeasonStageCell {
        if input.theaterQCNotesUnreadable {
            return SeasonStageCell(
                stage: .theaterQC, state: .warning("Unreadable"),
                detail: "The Theater QC notes file could not be read.", isSatisfied: true
            )
        }
        let total = input.openTheaterQCNotes + input.resolvedTheaterQCNotes
        if input.openTheaterQCNotes > 0 {
            return SeasonStageCell(
                stage: .theaterQC, state: .warning("\(input.openTheaterQCNotes) open"),
                detail: "\(input.openTheaterQCNotes) of \(count(total, "QC note")) unresolved.", isSatisfied: false
            )
        }
        if total > 0 {
            let viewingDetail = input.hasCompletedFullViewing
                ? "Full viewing completed. All \(count(total, "QC note")) resolved."
                : "0 open notes (not fully watched). All \(count(total, "QC note")) resolved."
            return SeasonStageCell(stage: .theaterQC, state: .done, detail: viewingDetail, isSatisfied: true)
        }
        guard extracted else {
            return SeasonStageCell(stage: .theaterQC, state: .notRun, detail: "Theater QC opens after extraction finishes.", isSatisfied: false)
        }
        let detail: String = if input.hasCompletedFullViewing {
            "Full viewing completed. No open QC notes."
        } else if input.watchedFraction > 0 {
            "0 open notes (not fully watched — \(Int((input.watchedFraction * 100).rounded()))% watched)."
        } else {
            "0 open notes (not fully watched)."
        }
        return SeasonStageCell(stage: .theaterQC, state: .done, detail: detail, isSatisfied: true)
    }

    private static func preExportCell(_ input: EpisodeProgressInput, extracted: Bool) -> SeasonStageCell {
        guard extracted else {
            return SeasonStageCell(stage: .preExportQC, state: .notRun, detail: "Subtitle QC runs after extraction finishes.", isSatisfied: false)
        }
        let errors = input.preExportQCErrors
        let warnings = input.preExportQCWarnings
        if errors > 0 {
            return SeasonStageCell(
                stage: .preExportQC, state: .warning(count(errors, "error")),
                detail: "\(count(errors, "error")) and \(count(warnings, "warning")). Errors block mastering.", isSatisfied: false
            )
        }
        if warnings > 0 {
            return SeasonStageCell(
                stage: .preExportQC, state: .warning(count(warnings, "warning")),
                detail: "\(count(warnings, "advisory warning")). Warnings don’t block mastering.", isSatisfied: true
            )
        }
        return SeasonStageCell(stage: .preExportQC, state: .done, detail: "0 issues.", isSatisfied: true)
    }

    // MARK: - Export

    private static func exportCell(_ input: EpisodeProgressInput, gatesPassed: Bool) -> (SeasonStageCell, EpisodeExportReadinessState) {
        let tracks: String? = input.honorificVariantCueCount.map {
            $0 > 0
                ? "Dual eng/enm available (\(count($0, "cue")) with honorifics)."
                : "Single track: no honorific variants."
        }
        let resolvedRecord: EpisodeExportRecord? = if !input.exportRecords.isEmpty {
            EpisodeExportRecordStore.resolveEffectiveRecord(
                from: input.exportRecords,
                currentMasteringFingerprint: input.currentMasteringFingerprint,
                currentSubtitleRevision: input.currentSubtitleRevision
            )
        } else {
            input.latestExportRecord
        }

        if let record = resolvedRecord {
            let file = record.primaryFilename ?? "export"
            let matchesCurrent = record.matchesCurrentState(
                masteringFingerprint: input.currentMasteringFingerprint,
                subtitleRevision: input.currentSubtitleRevision
            )
            if !matchesCurrent {
                let detail = [
                    "Outdated: mastering inputs changed since \(file) was exported. Export again to update.",
                    tracks,
                ].compactMap { $0 }.joined(separator: " ")
                return (
                    SeasonStageCell(stage: .export, state: .warning("Outdated"), detail: detail, isSatisfied: false),
                    .outdated
                )
            }
            switch record.verificationStatus {
            case .verificationFailed(let reason):
                let detail = ["Verification failed for \(file): \(reason)", tracks].compactMap { $0 }.joined(separator: " ")
                return (
                    SeasonStageCell(stage: .export, state: .warning("Verification failed"), detail: detail, isSatisfied: false),
                    .verificationFailed
                )
            case .verified:
                if input.recordedOutputExistsOnDisk == false {
                    let detail = [
                        "Missing output: recorded verified master \(file) no longer exists on disk.",
                        tracks,
                    ].compactMap { $0 }.joined(separator: " ")
                    return (
                        SeasonStageCell(stage: .export, state: .warning("Missing output"), detail: detail, isSatisfied: false),
                        .missingOutput
                    )
                }
                let detail = ["Verified master \(file).", tracks].compactMap { $0 }.joined(separator: " ")
                return (
                    SeasonStageCell(stage: .export, state: .done, detail: detail, isSatisfied: true),
                    .verified
                )
            case .unverifiedExported:
                if input.recordedOutputExistsOnDisk == false {
                    let detail = [
                        "Missing output: recorded export \(file) no longer exists on disk.",
                        tracks,
                    ].compactMap { $0 }.joined(separator: " ")
                    return (
                        SeasonStageCell(stage: .export, state: .warning("Missing output"), detail: detail, isSatisfied: false),
                        .missingOutput
                    )
                }
                let detail = ["Exported \(file) (Unverified).", tracks].compactMap { $0 }.joined(separator: " ")
                return (
                    SeasonStageCell(stage: .export, state: .done, detail: detail, isSatisfied: true),
                    .exported
                )
            }
        }
        if let file = input.exportedFilename {
            let detail = ["Exported \(file) beside the source (Unverified).", tracks].compactMap { $0 }.joined(separator: " ")
            return (
                SeasonStageCell(stage: .export, state: .done, detail: detail, isSatisfied: true),
                .exported
            )
        }
        let status = gatesPassed ? "Ready to export." : "Export after the earlier stages pass."
        let detail = [status, tracks].compactMap { $0 }.joined(separator: " ")
        return (
            SeasonStageCell(stage: .export, state: .notRun, detail: detail, isSatisfied: false),
            gatesPassed ? .ready : .notReady
        )
    }

    // MARK: - Formatting

    private static func percent(_ part: Int, of whole: Int) -> Int {
        whole > 0 ? min(100, part * 100 / whole) : 0
    }

    private static func count(_ value: Int, _ noun: String) -> String {
        "\(value) \(noun)\(value == 1 ? "" : "s")"
    }
}
