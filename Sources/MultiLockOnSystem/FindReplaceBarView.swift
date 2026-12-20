import MultiLockOnSystemKit
import SwiftUI

/// Inline Find & Replace bar (`⌥⌘F`) shared by `Flagged Review`, `STT Compare` and `Sub Compare`.
/// 12-18: ASS-tag-safe (`{…}` override blocks and `\N`/`\h` escapes are never matched or rewritten while
/// **Preserve ASS Tags** is on), Plain Text or Regex with `$1` capture groups, Whole Word and Case
/// Sensitive, Current Episode/Session or All Completed Episodes in Season scope, and a Before → After
/// preview with per-cue checkboxes. Nothing changes until **Replace Selected**, which commits every
/// checked cue as one `⌘Z` undo step (with redo).
struct FindReplaceBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    /// The episode (job) or Sub Compare session this workspace edits. Nil disables the bar.
    let source: CueRewriteSource?
    /// Selects a cue of the current episode or session in the host workspace.
    let onReveal: (UUID) -> Void

    @State private var items: [FindReplaceItem] = []
    @State private var itemsRevision = 0
    @State private var preview = FindReplacePreview.empty
    @State private var deselected: Set<UUID> = []
    @State private var lastSummary: String? = nil

    private static let previewMaxHeight: CGFloat = 192

    private var options: FindReplaceOptions {
        FindReplaceOptions(
            caseSensitive: model.findCaseSensitive,
            wholeWord: model.findWholeWord,
            useRegex: model.findUseRegex,
            preserveASSTags: model.findPreserveASSTags
        )
    }

    private var isSubCompare: Bool {
        if case .subCompare = source { true } else { false }
    }

    private var currentEpisodeID: UUID? {
        switch source {
        case let .job(uid): uid
        case let .subCompare(sessionID): sessionID
        case nil: nil
        }
    }

    private var selectedProposals: [FindReplaceMatchProposal] {
        preview.proposals.filter { !deselected.contains($0.id) }
    }

    private nonisolated struct ItemsKey: Equatable {
        let source: CueRewriteSource?
        let scope: FindReplaceScope
        let revision: UInt64
        let isActive: Bool
    }

    private nonisolated struct QueryKey: Equatable {
        let query: String
        let replacement: String
        let options: FindReplaceOptions
    }

    private nonisolated struct PreviewKey: Equatable {
        let itemsRevision: Int
        let query: QueryKey
    }

    var body: some View {
        @Bindable var model = model
        let queryKey = QueryKey(query: model.findQuery, replacement: model.replaceQuery, options: options)

        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                TextField(isSubCompare ? "Find in Master text…" : "Find in episode cues…", text: $model.findQuery)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 144, idealWidth: 184, maxWidth: 240)
                    .accessibilityLabel(isSubCompare ? "Find text in Master subtitles" : "Find text in episode cues")
                    .help(model.findUseRegex ? "ICU regular expression, searched in visible dialogue text" : "Text to find in visible dialogue")

                TextField("Replace with…", text: $model.replaceQuery)
                    .textFieldStyle(.roundedBorder)
                    .frame(minWidth: 144, idealWidth: 184, maxWidth: 240)
                    .accessibilityLabel("Replacement text")
                    .help(model.findUseRegex ? "Replacement template: $1, $2… insert capture groups, \\$ is a literal dollar sign" : "Replacement text, used literally")

                optionTogglePill(title: "Aa", isOn: $model.findCaseSensitive, accessibilityLabel: "Case Sensitive", help: "Match exact letter casing")
                optionTogglePill(title: "Word", isOn: $model.findWholeWord, accessibilityLabel: "Whole Word", help: "Match whole words only")
                optionTogglePill(title: ".*", isOn: $model.findUseRegex, accessibilityLabel: "Regex", help: "Treat the query as a regular expression with $1 capture groups")
                optionTogglePill(
                    title: "{ }", isOn: $model.findPreserveASSTags, accessibilityLabel: "Preserve ASS Tags",
                    help: "Never match or change {…} override tags or \\N and \\h escapes (recommended)"
                )

                Spacer(minLength: Space.xs)

                InfoPopoverButton(
                    title: "Find & Replace",
                    message: "Nothing changes until you click Replace Selected, and every checked cue changes together as one ⌘Z undo step.\n\n• Preserve ASS Tags (on by default) searches only visible dialogue. {…} override tags such as {\\an8\\pos(100,200)\\i1} and \\N or \\h escapes are skipped, and each stretch of text between them is searched on its own.\n• Regex uses ICU syntax. $1 and $2 in the replacement insert capture groups.\n• All Completed Episodes in Season adds every completed Extraction Job that shares this Show Preset."
                )

                Button {
                    model.showFindReplaceBar = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Close Find and Replace")
                .help("Hide Find & Replace bar (⌥⌘F)")
            }

            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker(
                    "Scope",
                    options: FindReplaceScope.allCases,
                    selection: $model.findScope,
                    help: "Search this \(isSubCompare ? "session" : "episode") only, or every completed episode that shares its Show Preset"
                ) { $0.title(isSubCompare: isSubCompare) }
                    .fixedSize()

                statusLabel

                Spacer(minLength: Space.xs)

                if !preview.proposals.isEmpty {
                    Button("Select All") { deselected.removeAll() }
                        .controlSize(.small)
                        .disabled(deselected.isEmpty)
                        .help("Check every previewed cue")
                    Button("Select None") { deselected = Set(preview.proposals.map(\.id)) }
                        .controlSize(.small)
                        .disabled(selectedProposals.isEmpty)
                        .help("Uncheck every previewed cue")
                }

                Button("Replace Selected") { replaceSelected() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(source == nil || selectedProposals.isEmpty)
                    .help("Replace in \(selectedProposals.count) checked \(selectedProposals.count == 1 ? "cue" : "cues") as one ⌘Z undo step")
            }

            if !model.findQuery.isEmpty, !preview.proposals.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.xs) {
                        ForEach(preview.proposals) { proposal in
                            FindReplacePreviewRow(
                                proposal: proposal,
                                showsEpisode: model.findScope == .season,
                                canReveal: proposal.episodeID == currentEpisodeID,
                                isSelected: binding(for: proposal.id),
                                onReveal: { onReveal(proposal.cueID) }
                            )
                        }
                    }
                }
                .frame(maxHeight: Self.previewMaxHeight)
            }
        }
        .padding(.horizontal, Space.margin)
        .padding(.vertical, Space.sm)
        .background(Surface.card)
        .task(id: ItemsKey(source: source, scope: model.findScope, revision: model.exportRevision, isActive: !model.findQuery.isEmpty)) {
            await reloadItems()
        }
        .task(id: PreviewKey(itemsRevision: itemsRevision, query: queryKey)) {
            await recomputePreview(queryKey)
        }
        .onChange(of: queryKey) { _, _ in
            deselected.removeAll()
            lastSummary = nil
        }
    }

    @ViewBuilder private var statusLabel: some View {
        if model.findQuery.isEmpty {
            Text(lastSummary ?? "Enter query")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else if let error = preview.error {
            Label(error.message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(Surface.danger)
                .lineLimit(1)
                .help(error.message)
        } else {
            let matches = preview.totalMatches
            Text(matchSummary)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(matches > 0 ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .background(matches > 0 ? Palette.accentSoft : Surface.card, in: Capsule())
                .lineLimit(1)
                .help(preview.totalSkippedTagMatches > 0
                    ? "Matches inside {…} override tags or escapes are left unchanged while Preserve ASS Tags is on"
                    : "Visible dialogue matches")
        }
    }

    private var matchSummary: String {
        let matches = preview.totalMatches
        let cues = preview.proposals.count
        var parts = ["\(matches) \(matches == 1 ? "match" : "matches") in \(cues) \(cues == 1 ? "cue" : "cues")"]
        if model.findScope == .season, preview.episodeCount > 1 { parts.append("\(preview.episodeCount) episodes") }
        if preview.totalSkippedTagMatches > 0 { parts.append("\(preview.totalSkippedTagMatches) in tags skipped") }
        if preview.skippedLockedCount > 0 { parts.append("\(preview.skippedLockedCount) locked skipped") }
        return parts.joined(separator: " · ")
    }

    private func binding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { !deselected.contains(id) },
            set: { isOn in
                if isOn { deselected.remove(id) } else { deselected.insert(id) }
            }
        )
    }

    private func optionTogglePill(
        title: String,
        isOn: Binding<Bool>,
        accessibilityLabel: String,
        help: String
    ) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text(title)
                .font(.caption.weight(isOn.wrappedValue ? .semibold : .regular))
                .foregroundStyle(isOn.wrappedValue ? Palette.accentText : .secondary)
                .padding(.horizontal, Space.sm)
                .padding(.vertical, Space.xs)
                .background(
                    isOn.wrappedValue ? Palette.accentSoft : Surface.card,
                    in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .strokeBorder(isOn.wrappedValue ? Palette.accent : Surface.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .kitMotion(.snappy, value: isOn.wrappedValue)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isOn.wrappedValue ? "On" : "Off")
        .help(help)
    }

    // MARK: Engine

    private func reloadItems() async {
        guard !model.findQuery.isEmpty, let source else {
            if !items.isEmpty {
                items = []
                itemsRevision &+= 1
            }
            return
        }
        do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
        guard let loaded = try? await model.findReplaceItems(for: source, scope: model.findScope), !Task.isCancelled else { return }
        items = loaded
        itemsRevision &+= 1
    }

    private func recomputePreview(_ key: QueryKey) async {
        guard !key.query.isEmpty, !items.isEmpty else {
            preview = .empty
            return
        }
        do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
        let result = await Self.preview(items, key: key)
        if !Task.isCancelled { preview = result }
    }

    @concurrent
    private nonisolated static func preview(_ items: [FindReplaceItem], key: QueryKey) async -> FindReplacePreview {
        ASSTagSafeReplaceEngine.preview(items, query: key.query, replacement: key.replacement, options: key.options)
    }

    private func replaceSelected() {
        guard let source else { return }
        let chosen = selectedProposals
        guard !chosen.isEmpty else { return }
        let changed = model.applyFindReplace(chosen, source: source, undoManager: undoManager)
        let matches = chosen.reduce(0) { $0 + $1.matchCount }
        lastSummary = changed == 0
            ? "Nothing replaced: the previewed cues changed"
            : "Replaced \(matches) \(matches == 1 ? "match" : "matches") in \(changed) \(changed == 1 ? "cue" : "cues")"
        deselected.removeAll()
    }
}

// MARK: - Preview Row

private struct FindReplacePreviewRow: View {
    let proposal: FindReplaceMatchProposal
    let showsEpisode: Bool
    let canReveal: Bool
    @Binding var isSelected: Bool
    let onReveal: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: Space.sm) {
            Toggle("Replace in this cue", isOn: $isSelected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help(isSelected ? "Leave this cue unchanged" : "Replace in this cue")

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Space.xs) {
                    Button("#\(proposal.cueIndex)", action: onReveal)
                        .buttonStyle(.link)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .disabled(!canReveal)
                        .help(canReveal ? "Select cue #\(proposal.cueIndex)" : "This cue is in another episode")
                    Text(WaveformTimeFormat.clock(proposal.startMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if showsEpisode, let title = proposal.episodeTitle {
                        Text(title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if proposal.matchCount > 1 {
                        StatusBadge(title: "×\(proposal.matchCount)", symbol: "number", tone: .neutral)
                            .help("\(proposal.matchCount) matches in this cue")
                    }
                    if proposal.skippedTagCount > 0 {
                        StatusBadge(title: "\(proposal.skippedTagCount) in tags kept", symbol: "curlybraces", tone: .info)
                            .help("Matches inside {…} override tags or escapes are left unchanged")
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(proposal.beforeText)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("becomes")
                    Text(proposal.afterText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout.monospaced())
                .lineLimit(2)
                .textSelection(.enabled)
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(isSelected ? Palette.accent : Surface.hairline, lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
    }
}
