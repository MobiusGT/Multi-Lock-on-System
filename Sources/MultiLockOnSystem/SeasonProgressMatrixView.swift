import MultiLockOnSystemKit
import SwiftUI

/// Fixed matrix metrics on the 4 pt grid.
private enum SeasonMatrixMetric {
    static let pillWidth: CGFloat = Space.xxl + Space.xs
    static let pillHeight: CGFloat = Space.xl
    static let pillSpacing: CGFloat = Space.xs
    static let percentWidth: CGFloat = Space.section + Space.sm
    static let actionWidth: CGFloat = Space.section * 3 + Space.lg
    static let episodeMinWidth: CGFloat = Space.section * 4
    static var pillsWidth: CGFloat {
        let count = CGFloat(SeasonProgressStage.allCases.count)
        return pillWidth * count + pillSpacing * (count - 1)
    }

    /// Below this width each episode wraps its stage pills onto a second line.
    static var wideLayoutMinWidth: CGFloat {
        episodeMinWidth + pillsWidth + percentWidth + actionWidth + Space.md * 3
    }
}

extension SeasonStageTone {
    var statusTone: StatusTone {
        switch self {
        case .success: .ready
        case .warning: .warning
        case .error: .error
        case .attention, .progress: .info
        case .neutral: .neutral
        }
    }
}

/// 12-19b Season Progress Matrix, the second view of the Capture & Queue Season panel. The summary is computed off
/// the main actor (`AppModel.refreshSeasonProgress`); this view only reads it and filters by Show Preset.
struct SeasonProgressMatrixView: View {
    @Environment(AppModel.self) private var model
    let jobs: [ExtractionJob]
    let presets: [ShowPreset]

    @State private var availableWidth: CGFloat = 0

    /// Re-check when job progress, Stage Cache revisions or Show Preset OP/ED templates change.
    private var progressKey: [String] {
        jobs.map {
            "\($0.uid)|\($0.title)|\($0.cueCount)|\($0.flaggedCount)|\($0.statusRaw)|\($0.staleStagesRaw)|\($0.presetUID?.uuidString ?? $0.presetName)"
        }
        + presets.map {
            "\($0.uid)|\($0.name)|\($0.openingTemplateASSPath ?? "")|\($0.endingTemplateASSPath ?? "")|\($0.assStyleProfileJSON ?? "")|\($0.staffCreditsJSON ?? "")|\($0.honorificsPolicyRaw)|\($0.customHonorificsJSON)"
        }
        + ["\(model.cacheRevision)|\(model.exportRevision)|\(model.exportHistoryRevision)|\(model.theaterQCViewingRevision)|\(model.isExtracting)|\(model.activeRunningStage?.rawValue ?? "")"]
    }

    var body: some View {
        let full = model.seasonProgressSummary
        let summary = (full ?? .empty).filtered(presetID: model.seasonProgressPresetFilter)

        VStack(alignment: .leading, spacing: Space.md) {
            header
            if let message = model.seasonProgressErrorMessage {
                InlineBanner(
                    symbol: "exclamationmark.triangle.fill",
                    title: "Season Progress Issue",
                    detail: message,
                    tone: .error,
                    actionTitle: "Refresh",
                    actionHelp: "Check every episode’s progress again"
                ) {
                    model.refreshSeasonProgress()
                }
            }
            if let full {
                if full.rows.isEmpty {
                    Label("Add episodes to the Queue to track season progress.", systemImage: "tray")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    rollup(summary)
                    presetFilter(full)
                    matrix(summary.rows, showsPreset: model.seasonProgressPresetFilter == nil && full.presets.count > 1)
                }
            } else {
                HStack(spacing: Space.sm) {
                    ProgressView().controlSize(.small)
                    Text("Checking season progress…")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { model.refreshSeasonProgress() }
        .onChange(of: progressKey) { _, _ in model.refreshSeasonProgress(debounce: true) }
        .onDisappear { model.cancelSeasonProgress() }
        .kitMotion(.gentle, value: model.isComputingSeasonProgress)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
            Label("Season Progress", systemImage: "square.grid.3x3.topleft.filled")
                .font(.headline)
            InfoPopoverButton(
                title: "Season Progress",
                message: "Tracks every episode in the Queue from extraction through review, Theater QC, Pre-Export Subtitle QC and export. Each pill is one stage: a checkmark is done, a triangle needs attention, a clock is a stale Stage Cache, arrows are running, a dashed circle has not run and a minus does not apply.\n\nFlagged cues, open Theater QC notes and Subtitle QC errors block mastering. Subtitle QC warnings, stale caches and OP/ED hints are advisory. Export lifecycle tracks Ready → Exported → Verified → Outdated using persisted export history regardless of output folder.\n\nNext Action selects the episode and opens the place that finishes its next step. Nothing runs automatically."
            )
            if model.isComputingSeasonProgress {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Checking season progress")
            }
            Spacer(minLength: Space.sm)
            Button("Auto-Master Season…", systemImage: "film.stack") {
                model.openSeasonAutoMaster(presetFilterID: model.seasonProgressPresetFilter)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(jobs.isEmpty)
            .help("Run a zero-side-effect Season Dry Run and sequentially master & verify ready episodes")
            .accessibilityLabel("Open Season Auto-Master")

            Menu {
                Button("Markdown (.md)…", systemImage: "doc.richtext") {
                    model.exportSeasonReleaseReportFromProgressMatrix(format: .markdown)
                }
                Button("JSON (.json)…", systemImage: "curlybraces") {
                    model.exportSeasonReleaseReportFromProgressMatrix(format: .json)
                }
            } label: {
                Label("Release Report…", systemImage: "doc.text.magnifyingglass")
            }
            .menuStyle(.borderedButton)
            .controlSize(.small)
            .disabled(jobs.isEmpty)
            .help("Export multi-episode release documentation as Markdown or deterministic JSON")
            .accessibilityLabel("Export Season Release Report")

            Button("Refresh", systemImage: "arrow.clockwise") {
                model.refreshSeasonProgress()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isComputingSeasonProgress)
            .help("Check every episode’s stages, QC notes and export status again")
        }
        .gridProbe("season-progress-header", area: "season-consistency")
    }

    // MARK: Rollup

    private func rollup(_ summary: SeasonProgressSummary) -> some View {
        let ready = StatusBadge(
            title: "\(summary.readyToMasterCount) / \(summary.totalEpisodes) Ready to Master",
            symbol: "checkmark.seal.fill",
            tone: summary.totalEpisodes > 0 && summary.readyToMasterCount == summary.totalEpisodes ? .ready : .neutral
        )
        .help("Episodes whose extraction, review, Theater QC and Pre-Export Subtitle QC all pass")
        let flagged = StatusBadge(
            title: "\(summary.totalFlaggedCues) Flagged",
            symbol: "flag.fill",
            tone: summary.totalFlaggedCues > 0 ? .warning : .neutral
        )
        .help("Flagged cues still waiting in Flagged Review")
        let notes = StatusBadge(
            title: "\(summary.totalOpenTheaterQCNotes) Open QC \(summary.totalOpenTheaterQCNotes == 1 ? "Note" : "Notes")",
            symbol: "theatermasks.fill",
            tone: summary.totalOpenTheaterQCNotes > 0 ? .warning : .neutral
        )
        .help("Unresolved Theater QC notes")
        let issues = StatusBadge(
            title: "\(summary.totalPreExportQCIssues) Pre-Export \(summary.totalPreExportQCIssues == 1 ? "Issue" : "Issues")",
            symbol: summary.totalPreExportQCIssues > 0 ? "exclamationmark.shield.fill" : "checkmark.shield.fill",
            tone: summary.totalPreExportQCErrors > 0 ? .error : (summary.totalPreExportQCIssues > 0 ? .warning : .neutral)
        )
        .help("Pre-Export Subtitle QC errors and warnings (\(summary.totalPreExportQCErrors) blocking)")

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.sm) { ready; flagged; notes; issues }
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) { ready; flagged }
                HStack(spacing: Space.sm) { notes; issues }
            }
        }
        .gridProbe("season-progress-rollup", area: "season-consistency")
    }

    // MARK: Show Preset filter

    private func presetFilter(_ full: SeasonProgressSummary) -> some View {
        let presets = full.presets
        // AdaptiveOptionPicker shows a static label when only one Show Preset is present.
        let options: [UUID?] = presets.count > 1 ? [nil] + presets.map(\.id) : (presets.isEmpty ? [nil] : presets.map(\.id))
        return AdaptiveOptionPicker(
            "Show Preset",
            options: options,
            selection: Binding(
                get: { model.seasonProgressPresetFilter },
                set: { model.seasonProgressPresetFilter = $0 }
            ),
            help: "Show every episode, or only the episodes of one Show Preset"
        ) { id in
            guard let id, let option = presets.first(where: { $0.id == id }) else {
                return presets.count == 1 ? presets[0].name : "All Show Presets (\(full.totalEpisodes))"
            }
            return presets.count > 1 ? "\(option.name) (\(option.episodeCount))" : option.name
        }
        .fixedSize()
        .gridProbe("season-progress-preset", area: "season-consistency")
    }

    // MARK: Matrix

    private func matrix(_ rows: [EpisodeProgressRow], showsPreset: Bool) -> some View {
        Group {
            if availableWidth >= SeasonMatrixMetric.wideLayoutMinWidth {
                wideMatrix(rows, showsPreset: showsPreset)
            } else {
                compactMatrix(rows, showsPreset: showsPreset)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            availableWidth = width
        }
        .gridProbe("season-progress-matrix", area: "season-consistency")
    }

    /// One row per episode. The flexible Episode column fills the card so the pills, percent and
    /// Next Action stay flush with its right edge.
    private func wideMatrix(_ rows: [EpisodeProgressRow], showsPreset: Bool) -> some View {
        Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
            GridRow {
                Text("Episode")
                    .frame(maxWidth: .infinity, alignment: .leading)
                stageHeader
                Text("Done")
                    .frame(width: SeasonMatrixMetric.percentWidth, alignment: .trailing)
                Text("Next Action")
                    .frame(width: SeasonMatrixMetric.actionWidth, alignment: .trailing)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)

            Divider().gridCellUnsizedAxes(.horizontal)

            ForEach(rows) { row in
                GridRow {
                    episodeLabel(row, showsPreset: showsPreset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    stagePills(row)
                    completion(row)
                    nextAction(row)
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    /// Narrow cards: the episode, percent and Next Action share a line and the pills wrap below.
    private func compactMatrix(_ rows: [EpisodeProgressRow], showsPreset: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            stageHeader
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            Divider()
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        episodeLabel(row, showsPreset: showsPreset)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        completion(row)
                        nextAction(row)
                    }
                    stagePills(row)
                }
                .accessibilityElement(children: .contain)
            }
        }
    }

    private var stageHeader: some View {
        HStack(spacing: SeasonMatrixMetric.pillSpacing) {
            ForEach(SeasonProgressStage.allCases) { stage in
                Image(systemName: stage.symbol)
                    .frame(width: SeasonMatrixMetric.pillWidth)
                    .help(stage.title)
                    .accessibilityLabel(stage.title)
            }
        }
        .fixedSize()
    }

    private func episodeLabel(_ row: EpisodeProgressRow, showsPreset: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(row.episodeTitle, systemImage: row.isStandaloneBitmap ? SidebarItem.bitmapSubs.symbol : "film")
                .font(.callout)
                .lineLimit(1)
                .truncationMode(.middle)
            if showsPreset {
                Text(row.presetName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .help("\(row.episodeTitle) · \(row.presetName)")
    }

    private func stagePills(_ row: EpisodeProgressRow) -> some View {
        HStack(spacing: SeasonMatrixMetric.pillSpacing) {
            ForEach(row.cells) { cell in
                SeasonStagePill(cell: cell)
            }
        }
        .fixedSize()
    }

    private func completion(_ row: EpisodeProgressRow) -> some View {
        Text("\(row.completionPercent)%")
            .font(.callout.monospacedDigit())
            .foregroundStyle(row.completionPercent == 100 ? StatusTone.ready.foreground : .secondary)
            .contentTransition(.numericText())
            .frame(width: SeasonMatrixMetric.percentWidth, alignment: .trailing)
            .help("\(row.completionPercent)% of this episode’s stages are done")
            .accessibilityLabel("\(row.completionPercent) percent complete")
    }

    @ViewBuilder
    private func nextAction(_ row: EpisodeProgressRow) -> some View {
        let action = row.nextAction
        Group {
            if action == .ready {
                let isVerified = row.exportReadiness == .verified
                let labelTitle = isVerified ? "Verified" : "Exported"
                let labelSymbol = isVerified ? "checkmark.seal.fill" : "checkmark.circle.fill"
                Label(labelTitle, systemImage: labelSymbol)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(StatusTone.ready.foreground)
                    .help(isVerified
                        ? "\(row.episodeTitle) has a verified MKV master matching the current mastering inputs"
                        : "\(row.episodeTitle) is exported (unverified) and matches the current mastering inputs")
                    .accessibilityLabel("\(row.episodeTitle) is \(row.exportReadiness.title.lowercased())")
            } else {
                let buttonTitle: String = {
                    guard action == .exportMaster else { return action.title }
                    switch row.exportReadiness {
                    case .outdated: return "Re-Export"
                    case .verificationFailed: return "Retry Verify"
                    case .missingOutput: return "Re-Export"
                    default: return action.title
                    }
                }()
                let buttonSymbol: String = {
                    guard action == .exportMaster else { return action.symbol }
                    switch row.exportReadiness {
                    case .outdated: return "clock.arrow.circlepath"
                    case .verificationFailed: return "xmark.seal.fill"
                    case .missingOutput: return "questionmark.folder.fill"
                    default: return action.symbol
                    }
                }()
                Button(buttonTitle, systemImage: buttonSymbol) {
                    model.performSeasonNextAction(action, jobID: row.jobID)
                }
                .controlSize(.small)
                .help(nextActionHelp(action, row: row))
                .accessibilityLabel("\(buttonTitle): \(row.episodeTitle)")
            }
        }
        .fixedSize()
        .frame(width: SeasonMatrixMetric.actionWidth, alignment: .trailing)
    }

    private func nextActionHelp(_ action: SeasonNextActionKind, row: EpisodeProgressRow) -> String {
        switch action {
        case .extract: "Select \(row.episodeTitle) in Capture & Queue to finish extraction (⌘R)"
        case .reviewFlagged: "Open \(row.episodeTitle)’s \(row.flaggedCueCount) flagged cues in Flagged Review"
        case .resolveTheaterQC: "Open \(row.episodeTitle) in Theater QC Mode to resolve \(row.openTheaterQCNotes) open notes"
        case .fixPreExportQC: "Open the export sheet for \(row.episodeTitle) to fix its Pre-Export Subtitle QC errors"
        case .exportMaster:
            switch row.exportReadiness {
            case .outdated:
                "Mastering inputs changed since the last export of \(row.episodeTitle). Open the export sheet to re-export."
            case .verificationFailed:
                "Last MKV master verification failed for \(row.episodeTitle). Open the export sheet to inspect and retry."
            case .missingOutput:
                "The recorded master file for \(row.episodeTitle) is missing on disk. Open the export sheet to re-export."
            default:
                "Open the export sheet for \(row.episodeTitle)"
            }
        case .ready: action.detail
        }
    }
}

/// Compact fixed-width stage status pill: a state symbol on a tinted capsule, with a tooltip and a
/// VoiceOver label so state never relies on color alone.
private struct SeasonStagePill: View {
    let cell: SeasonStageCell

    var body: some View {
        let tone = cell.state.tone.statusTone
        Image(systemName: cell.state.symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tone.foreground)
            .frame(width: SeasonMatrixMetric.pillWidth, height: SeasonMatrixMetric.pillHeight)
            .background(tone.fill, in: Capsule())
            .overlay { Capsule().strokeBorder(Surface.hairline, lineWidth: 1) }
            .help(cell.helpText)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(cell.accessibilityDescription)
            .kitMotion(.snappy, value: cell.state)
    }
}
