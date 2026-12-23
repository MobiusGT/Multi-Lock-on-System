import MultiLockOnSystemKit
import SwiftUI

/// 12-19b: the Season panel's two views. Consistency Drift is the default every time the panel opens.
enum SeasonPanelMode: String, CaseIterable, Identifiable {
    case consistencyDrift
    case progressMatrix

    var id: String { rawValue }

    var title: String {
        switch self {
        case .consistencyDrift: "Consistency Drift"
        case .progressMatrix: "Progress Matrix"
        }
    }
}

/// S-055 (11C-2b) Season Consistency panel inside Capture & Queue. The audit runs off the main actor
/// (`AppModel.refreshSeasonConsistency`); this view only reads the finished `SeasonConsistencyReport`.
/// 12-19b adds the Progress Matrix as a second view of the same panel.
struct SeasonConsistencyPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let jobs: [ExtractionJob]
    let presets: [ShowPreset]

    @State private var mode: SeasonPanelMode = opensMatrixInSnapshots ? .progressMatrix : .consistencyDrift
    static var opensMatrixInSnapshots = false
    @State private var showFixGroups = true
    @State private var collapsedCategories: Set<SeasonFindingCategory> = []
    @State private var showSemanticSearch = false
    @State private var showRecapsSection = false
    @State private var showOPEDClustersSection = false
    @State private var expandedRecapSpanIDs: Set<String> = []

    /// Re-audit when the queue's settled episodes or their Show Presets change.
    private var auditKey: [String] {
        jobs.map { "\($0.uid)|\($0.cueCount)|\($0.statusRaw)|\($0.presetUID?.uuidString ?? $0.presetName)" }
    }

    var body: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: Space.md) {
                AdaptiveOptionPicker(
                    "Season View",
                    options: SeasonPanelMode.allCases,
                    selection: $mode,
                    help: "Switch between cross-episode Consistency Drift and the season Progress Matrix"
                ) { $0.title }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .gridProbe("season-mode", area: "season-consistency")

                switch mode {
                case .consistencyDrift:
                    consistencyDrift
                case .progressMatrix:
                    SeasonProgressMatrixView(jobs: jobs, presets: presets)
                }
            }
        }
        .gridArea("season-consistency", inset: Space.lg)
        .onAppear {
            if mode == .consistencyDrift { model.refreshSeasonConsistency() }
        }
        .onChange(of: auditKey) { _, _ in
            if mode == .consistencyDrift { model.refreshSeasonConsistency() }
        }
        .onChange(of: mode) { _, newMode in
            if newMode == .consistencyDrift { model.refreshSeasonConsistency() }
        }
        .kitMotion(.gentle, value: model.isAuditingSeason)
        .kitMotion(.smooth, value: mode)
        .sheet(
            item: Binding(
                get: { model.seasonAutoMasterSession },
                set: { next in
                    if next == nil { model.closeSeasonAutoMaster() }
                }
            )
        ) { session in
            SeasonAutoMasterSheetView(session: session)
                .environment(model)
                .sheetCanvas()
        }
    }

    // MARK: Consistency Drift

    @ViewBuilder
    private var consistencyDrift: some View {
        let choices = model.seasonScopeChoices(jobs: jobs, presets: presets)
        let scope = model.resolvedSeasonScope(in: choices, jobs: jobs, presets: presets)

        VStack(alignment: .leading, spacing: Space.md) {
            header(report: model.seasonConsistencyReport)

            if choices.count > 1, let scope {
                AdaptiveOptionPicker(
                    "Season",
                    options: choices,
                    selection: Binding(
                        get: { scope },
                        set: { choice in
                            model.seasonConsistencyAnchorPresetUID = choice.id
                            model.refreshSeasonConsistency()
                        }
                    ),
                    help: "Show Presets that share a Show Glossary term are audited together as one season"
                ) { $0.title }
                .gridProbe("season-scope", area: "season-consistency")
            }

            if let message = model.seasonConsistencyErrorMessage {
                InlineBanner(
                    symbol: "exclamationmark.triangle.fill",
                    title: "Season Audit Issue",
                    detail: message,
                    tone: .error,
                    actionTitle: "Re-run Audit",
                    actionHelp: "Audit every episode in this season again"
                ) {
                    model.refreshSeasonConsistency()
                }
            }

            content(report: model.seasonConsistencyReport)

            SeasonSongsSection(jobs: seasonJobs(model.seasonConsistencyReport))
        }
    }

    // MARK: Header

    private func header(report: SeasonConsistencyReport?) -> some View {
        WrappingRow(spacing: Space.sm) {
            Label("Season Consistency", systemImage: "rectangle.stack.badge.person.crop")
                .font(.headline)
            InfoPopoverButton(
                title: "Season Consistency",
                message: "Audits every completed episode that shares a Show Glossary: glossary spelling drift, Honorifics Policy mismatches, timing and QC outliers, and .ass font or style drift. Fixes apply to every episode at once and undo in one step (Command-Z)."
            )
            if model.isAuditingSeason {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Auditing season")
            } else if let report {
                Text(summary(report))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Button("Auto-Master Season…", systemImage: "film.stack") {
                model.openSeasonAutoMaster(presetFilterID: model.seasonConsistencyAnchorPresetUID)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(jobs.isEmpty)
            .help("Open Season Auto-Master for Dry Run, policy gating, and verified batch mastering")
            .accessibilityLabel("Open Season Auto-Master")
            .rowTrailing()

            Button("Re-run Audit", systemImage: "arrow.clockwise") {
                model.refreshSeasonConsistency()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(model.isAuditingSeason)
            .help("Audit every episode in this season again")

            if let report, !report.glossaryFixGroups.isEmpty {
                let fixes = report.findings(in: .glossary).filter(\.isFixable)
                Button("Fix All Glossary Drift (\(fixes.count))") {
                    model.applySeasonFixes(fixes, actionName: "Batch Glossary Fix", undoManager: undoManager)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.isAuditingSeason)
                .help("Replace every drifted glossary spelling with its canonical Show Glossary term across all episodes in one undoable step (Command-Z)")
            }
        }
        .gridProbe("season-header", area: "season-consistency")
    }

    private func summary(_ report: SeasonConsistencyReport) -> String {
        let episodes = "\(report.episodes.count) \(report.episodes.count == 1 ? "episode" : "episodes")"
        guard !report.isClean else { return "\(episodes) · no drift found" }
        return "\(episodes) · \(report.findings.count) \(report.findings.count == 1 ? "finding" : "findings")"
    }

    // MARK: Content

    @ViewBuilder
    private func content(report: SeasonConsistencyReport?) -> some View {
        if let report {
            if report.episodes.isEmpty {
                Label("Complete at least one extraction or open a Sub Compare session to audit the season.", systemImage: "tray")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                episodeOverview(report)
                if !report.glossaryFixGroups.isEmpty {
                    fixGroups(report)
                }
                if report.isClean {
                    StatusBadge(title: "Consistent across the season", symbol: "checkmark.seal.fill", tone: .ready)
                } else {
                    ForEach(SeasonFindingCategory.allCases) { category in
                        let findings = report.findings(in: category)
                        if !findings.isEmpty {
                            categorySection(category, findings: findings)
                        }
                    }
                }
                semanticSearchSection(report)
                recapsSection
                opedClustersSection
            }
        } else {
            HStack(spacing: Space.sm) {
                ProgressView().controlSize(.small)
                Text("Auditing season…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// The audited season's episodes, or the whole queue before its first audit.
    private func seasonJobs(_ report: SeasonConsistencyReport?) -> [ExtractionJob] {
        guard let report, !report.episodes.isEmpty else { return jobs }
        let ids = Set(report.episodes.map(\.id))
        return jobs.filter { ids.contains($0.uid) }
    }

    // MARK: Episode overview

    private func episodeOverview(_ report: SeasonConsistencyReport) -> some View {
        Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
            // The flexible Episode column fills the card, so counts and Jump stay flush with its right edge.
            GridRow {
                Text("Episode")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("Show Preset")
                Text("Median CPS")
                    .fixedSize()
                ForEach(SeasonFindingCategory.allCases) { category in
                    Image(systemName: category.symbol)
                        .help(category.title)
                        .accessibilityLabel(category.title)
                        .gridColumnAlignment(.trailing)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)

            Divider().gridCellUnsizedAxes(.horizontal)

            ForEach(report.episodes) { episode in
                GridRow {
                    Label(episode.title, systemImage: episode.source == .comparisonSession ? SidebarItem.subCompare.symbol : "film")
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(episode.presetName) · \(episode.honorificsPolicy.shortTitle)")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(episode.medianCPS.map { String(format: "%.1f", $0) } ?? "—")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .fixedSize()
                    ForEach(SeasonFindingCategory.allCases) { category in
                        let count = episode.count(category)
                        Text("\(count)")
                            .monospacedDigit()
                            .fixedSize()
                            .foregroundStyle(count == 0 ? StatusTone.neutral.foreground : StatusTone.warning.foreground)
                            .gridColumnAlignment(.trailing)
                            .accessibilityLabel("\(category.title): \(count)")
                    }
                    Button("Jump to Episode", systemImage: "arrow.right.circle") {
                        model.jumpToSeasonEpisode(episode.id, source: episode.source)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .fixedSize()
                    .help("Open \(episode.title) in \(episode.source == .comparisonSession ? "Sub Compare" : "STT Compare")")
                    .accessibilityLabel("Jump to \(episode.title)")
                }
                .font(.callout)
            }
        }
        .gridProbe("season-episodes", area: "season-consistency")
    }

    // MARK: Batch Glossary Fix

    private func fixGroups(_ report: SeasonConsistencyReport) -> some View {
        FullRowDisclosure(
            "Batch Glossary Fix",
            collapsedTitle: "Batch Glossary Fix (\(report.glossaryFixGroups.count))",
            help: "Fix one drifted spelling everywhere it appears this season",
            isExpanded: $showFixGroups
        ) {
            VStack(alignment: .leading, spacing: Space.sm) {
                ForEach(report.glossaryFixGroups) { group in
                    let findings = report.findings.filter { group.findingIDs.contains($0.id) }
                    HStack(spacing: Space.sm) {
                        Text("\(group.variant) → \(group.canonical)")
                            .font(.callout.weight(.medium))
                        Text("\(group.findingIDs.count) \(group.findingIDs.count == 1 ? "line" : "lines") in \(group.episodeIDs.count) \(group.episodeIDs.count == 1 ? "episode" : "episodes")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: Space.sm)
                        Button("Fix") {
                            model.applySeasonFixes(findings, actionName: "Batch Glossary Fix", undoManager: undoManager)
                        }
                        .controlSize(.small)
                        .disabled(model.isAuditingSeason)
                        .help("Replace \(group.variant) with \(group.canonical) in every episode in one undoable step (Command-Z)")
                    }
                }
            }
            .padding(.top, Space.xs)
        }
        .gridProbe("season-fix-groups", area: "season-consistency")
    }

    // MARK: Findings

    private func categorySection(_ category: SeasonFindingCategory, findings: [SeasonConsistencyFinding]) -> some View {
        FullRowDisclosure(
            category.title,
            collapsedTitle: "\(category.title) (\(findings.count))",
            help: "Show or hide \(category.title) findings",
            isExpanded: Binding(
                get: { !collapsedCategories.contains(category) },
                set: { expanded in
                    if expanded { collapsedCategories.remove(category) } else { collapsedCategories.insert(category) }
                }
            )
        ) {
            LazyVStack(alignment: .leading, spacing: Space.sm) {
                ForEach(findings) { finding in
                    SeasonFindingRow(
                        finding: finding,
                        isBusy: model.isAuditingSeason,
                        onJump: { model.jumpToSeasonFinding(finding) },
                        onFix: {
                            model.applySeasonFixes(
                                [finding],
                                actionName: category == .glossary ? "Batch Glossary Fix" : "Apply Canonical Fix",
                                undoManager: undoManager
                            )
                        },
                        onOpenPreset: { model.openSeasonFindingPreset(finding) }
                    )
                }
            }
            .padding(.top, Space.xs)
        }
        .gridProbe("season-\(category.rawValue)", area: "season-consistency")
    }

    // MARK: 12-20a-2 Season Intelligence Sections

    private func semanticSearchSection(_ report: SeasonConsistencyReport) -> some View {
        let countLabel = model.seasonSearchResults.isEmpty
            ? "Local Semantic Subtitle Search"
            : "Local Semantic Subtitle Search (\(model.seasonSearchResults.count) matches)"
        return FullRowDisclosure(
            "Local Semantic Subtitle Search",
            collapsedTitle: countLabel,
            help: "Search all indexed cues across this season on-device using NaturalLanguage embeddings and BM25 fallback",
            isExpanded: $showSemanticSearch
        ) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(spacing: Space.sm) {
                    TextField(
                        "Search dialogue by meaning or keyword…",
                        text: Binding(
                            get: { model.seasonSearchQuery },
                            set: { next in
                                model.seasonSearchQuery = next
                                model.runSeasonSemanticSearch()
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .help("100% on-device semantic search across all episodes in this season")

                    TextField(
                        "Speaker (optional)",
                        text: Binding(
                            get: { model.seasonSearchSpeakerFilter },
                            set: { next in
                                model.seasonSearchSpeakerFilter = next
                                model.runSeasonSemanticSearch()
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 140)

                    Toggle(
                        "Approved Only",
                        isOn: Binding(
                            get: { model.seasonSearchApprovedOnly },
                            set: { next in
                                model.seasonSearchApprovedOnly = next
                                model.runSeasonSemanticSearch()
                            }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .fixedSize()
                }

                if report.episodes.count > 1 {
                    let episodeOptions: [UUID?] = [nil] + report.episodes.map(\.id)
                    AdaptiveOptionPicker(
                        "Episode",
                        options: episodeOptions,
                        selection: Binding(
                            get: { model.seasonSearchEpisodeFilter },
                            set: { next in
                                model.seasonSearchEpisodeFilter = next
                                model.runSeasonSemanticSearch()
                            }
                        ),
                        help: "Limit search results to a single episode or search the whole season"
                    ) { epID in
                        guard let epID, let ep = report.episodes.first(where: { $0.id == epID }) else {
                            return "All Episodes (\(report.episodes.count))"
                        }
                        return ep.title
                    }
                    .controlSize(.small)
                    .fixedSize()
                }

                if model.seasonSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Indexed \(model.seasonSearchDocuments.count) cues locally. Type a phrase or concept to search on-device.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if model.seasonSearchResults.isEmpty {
                    Text("No matching dialogue found for “\(model.seasonSearchQuery)”.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    LazyVStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(model.seasonSearchResults.prefix(20)) { result in
                            let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                            HStack(alignment: .top, spacing: Space.sm) {
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    Text(result.matchedText)
                                        .font(.callout)
                                        .lineLimit(2)
                                    HStack(spacing: Space.xs) {
                                        Text("\(result.episodeTitle) · \(SeasonTranslationMemoryEngine.formatCompactTimestamp(result.timestampMs))")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                        if let speaker = result.speakerLabel, !speaker.isEmpty {
                                            StatusBadge(title: speaker, symbol: "person", tone: .neutral)
                                        }
                                        Text("\(Int((result.score * 100).rounded()))%")
                                            .font(.caption.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: Space.sm)
                                Button("Jump") {
                                    model.jumpToSeasonEpisode(
                                        result.episodeID,
                                        source: result.source,
                                        cueID: result.cueID
                                    )
                                }
                                .controlSize(.small)
                                .help("Jump to this cue in \(result.episodeTitle)")
                            }
                            .padding(Space.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Surface.card, in: shape)
                            .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
                        }
                    }
                }
            }
            .padding(.top, Space.xs)
        }
        .gridProbe("season-semantic-search", area: "season-consistency")
    }

    private var recapsSection: some View {
        let count = model.seasonIntelligenceRecaps.count
        return FullRowDisclosure(
            "Recap & Repeated Scenes",
            collapsedTitle: count == 0 ? "Recap & Repeated Scenes (None)" : "Recap & Repeated Scenes (\(count))",
            help: "Detects contiguous multi-line repeated dialogue sequences across prior episodes. Apply reviewed prior-episode translations strictly opt-in (⌘Z).",
            isExpanded: $showRecapsSection
        ) {
            VStack(alignment: .leading, spacing: Space.sm) {
                if model.seasonIntelligenceRecaps.isEmpty {
                    Text("No repeated 3+ line recap or flashback sequences detected across this season.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(model.seasonIntelligenceRecaps) { span in
                        recapSpanCard(span)
                    }
                }
            }
            .padding(.top, Space.xs)
        }
        .gridProbe("season-recaps", area: "season-consistency")
    }

    private func recapSpanCard(_ span: RecapMatchSpan) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        let diffCount = span.proposedTranslations.count { $0.currentText != $0.proposedText }
        let isExpanded = expandedRecapSpanIDs.contains(span.id)
        return VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .top, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text("\(span.targetEpisodeTitle) @ \(SeasonTranslationMemoryEngine.formatCompactTimestamp(span.targetStartMs)) ← \(span.sourceEpisodeTitle) @ \(SeasonTranslationMemoryEngine.formatCompactTimestamp(span.sourceTimestampMs))")
                        .font(.callout.weight(.medium))
                    HStack(spacing: Space.xs) {
                        StatusBadge(
                            title: "\(span.targetCueIDs.count) lines · \(Int((span.averageSimilarity * 100).rounded()))%",
                            symbol: "arrow.triangle.2.circlepath",
                            tone: .info
                        )
                        if span.acousticCorroborated {
                            StatusBadge(title: "Audio Match", symbol: "waveform", tone: .ready)
                        }
                    }
                }
                Spacer(minLength: Space.sm)
                HStack(spacing: Space.xs) {
                    Button(isExpanded ? "Hide Preview" : "Preview") {
                        if isExpanded { expandedRecapSpanIDs.remove(span.id) } else { expandedRecapSpanIDs.insert(span.id) }
                    }
                    .controlSize(.small)
                    .help("Inspect Before → After translations for this repeated sequence")

                    Button("Apply Reviewed (\(diffCount))") {
                        _ = model.applyRecapSpanTranslations(span, undoManager: undoManager)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(diffCount == 0)
                    .help(
                        diffCount == 0
                            ? "All lines in this recap already match the prior episode"
                            : "Apply \(diffCount) prior-episode translations in one atomic Command-Z undo step"
                    )
                }
                .fixedSize()
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(span.proposedTranslations) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("#\(item.targetCueIndex) · \(SeasonTranslationMemoryEngine.formatCompactTimestamp(item.targetStartMs))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if item.currentText != item.proposedText {
                                Text(item.currentText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .strikethrough()
                                Text(item.proposedText)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(StatusTone.ready.foreground)
                            } else {
                                Text(item.currentText)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(.top, Space.xs)
            }
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }

    private var opedClustersSection: some View {
        let report = model.seasonIntelligenceOPEDReport
        let clusterCount = report.clusters.count
        return FullRowDisclosure(
            "OP / ED Version Clusters",
            collapsedTitle: clusterCount == 0 ? "OP / ED Version Clusters (None)" : "OP / ED Version Clusters (\(clusterCount))",
            help: "Read-only version clusters across season OP and ED chapters using acoustic theme signatures and lyric similarity",
            isExpanded: $showOPEDClustersSection
        ) {
            VStack(alignment: .leading, spacing: Space.sm) {
                if report.isEmpty {
                    Text("No OP or ED chapters detected across episodes in this season.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(report.clusters) { cluster in
                        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                        VStack(alignment: .leading, spacing: Space.xs) {
                            HStack(spacing: Space.xs) {
                                Text(cluster.label)
                                    .font(.callout.weight(.medium))
                                if cluster.isMajorityCluster {
                                    StatusBadge(title: "Primary", symbol: "checkmark.seal", tone: .ready)
                                } else {
                                    StatusBadge(title: "Divergent Version", symbol: "exclamationmark.triangle", tone: .warning)
                                }
                                Spacer(minLength: 0)
                                Text("\(cluster.episodeIDs.count) \(cluster.episodeIDs.count == 1 ? "ep" : "eps")")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }

                            ForEach(cluster.lyricVariations) { variation in
                                HStack(spacing: Space.xs) {
                                    StatusBadge(
                                        title: variation.label,
                                        symbol: "text.badge.star",
                                        tone: .warning
                                    )
                                    Text("\(Int((variation.lyricSimilarity * 100).rounded()))% lyric match")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(Space.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Surface.card, in: shape)
                        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
                    }
                }
            }
            .padding(.top, Space.xs)
        }
        .gridProbe("season-oped-clusters", area: "season-consistency")
    }
}

/// One finding: severity, episode and cue, explanation, and its 1-click actions.
private struct SeasonFindingRow: View {
    let finding: SeasonConsistencyFinding
    let isBusy: Bool
    let onJump: () -> Void
    let onFix: () -> Void
    let onOpenPreset: () -> Void

    private var tone: StatusTone { finding.severity == .error ? .error : .warning }

    private var location: String {
        var parts = [finding.episodeTitle]
        if let index = finding.cueIndex { parts.append("Cue \(index)") }
        if let start = finding.startMs { parts.append(SubtitleCue.formatMs(start)) }
        return parts.joined(separator: " · ")
    }

    private var opensPreset: Bool {
        finding.category == .fontStyle || (finding.category == .honorifics && finding.cueID == nil)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
        HStack(alignment: .top, spacing: Space.sm) {
            Image(systemName: finding.severity == .error ? "xmark.octagon.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(tone.foreground)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Space.xs) {
                Text(finding.title)
                    .font(.callout.weight(.medium))
                Text(location)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(finding.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let suggested = finding.suggestedText, finding.isFixable {
                    Text(suggested)
                        .font(.caption)
                        .foregroundStyle(StatusTone.ready.foreground)
                        .lineLimit(2)
                        .accessibilityLabel("Suggested text: \(suggested)")
                }
            }

            Spacer(minLength: Space.sm)

            // Actions keep their size; the text column wraps first at minimum window widths.
            HStack(spacing: Space.xs) {
                if finding.isFixable {
                    Button("Apply Fix", action: onFix)
                        .controlSize(.small)
                        .disabled(isBusy)
                        .help("Replace \(finding.offendingSnippet) with \(finding.canonicalLabel) in this cue (Command-Z to undo)")
                }
                if opensPreset {
                    Button("Open Show Preset", action: onOpenPreset)
                        .controlSize(.small)
                        .help("Open this episode's Show Preset in Presets & Glossary")
                }
                Button(finding.cueID == nil ? "Jump to Episode" : "Jump to Cue", action: onJump)
                    .controlSize(.small)
                    .help(finding.source == .comparisonSession
                        ? "Select this line in Sub Compare"
                        : "Select this cue in STT Compare")
            }
            .fixedSize()
        }
        .padding(Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .accessibilityElement(children: .contain)
    }
}
