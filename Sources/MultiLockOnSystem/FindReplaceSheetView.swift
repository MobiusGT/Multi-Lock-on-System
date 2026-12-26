import MultiLockOnSystemKit
import SwiftUI

/// Find & Replace (`⌥⌘F`), shared by `Flagged Review`, `STT Compare`, `Sub Compare` and Theater QC.
/// `{…}` override blocks and `\N`/`\h` escapes are never matched while **Preserve ASS Tags** is on. Every match is
/// previewed with a checkbox, nothing changes until **Replace All**, and each run is one `⌘Z` step. 17e: a sheet with
/// `eng`, `enm` or both tracks, and an opt-in rule for the rest of the season.
struct FindReplaceSheetView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// The episode (job) or Sub Compare session to edit. Nil when there is none.
    let source: CueRewriteSource?
    /// The presenting window's undo manager. A sheet has its own, which `⌘Z` in the workspace would not reach.
    let undoManager: UndoManager?
    /// Selects a cue of the current episode or session in the host workspace.
    let onReveal: (UUID) -> Void

    @State private var items: [FindReplaceItem] = []
    @State private var itemsKey: ItemsKey?
    @State private var preview = FindReplacePreview.empty
    /// What `preview` was made from. A click never applies a preview of something typed before.
    @State private var previewedKey: PreviewKey?
    @State private var deselected: Set<UUID> = []
    @State private var savesToSeasonMemory = false
    @State private var lastSummary: String?
    /// Only then `⌘Z` in this sheet is about the cues.
    @State private var hasReplaced = false
    @FocusState private var isQueryFocused: Bool

    private static let listHeight: CGFloat = 160

    private nonisolated struct ItemsKey: Equatable {
        let source: CueRewriteSource?
        let scope: FindReplaceScope
        let revision: UInt64
    }

    private nonisolated struct PreviewKey: Equatable {
        let items: ItemsKey?
        let query: String
        let replacement: String
        let options: FindReplaceOptions
        let track: FindReplaceTrack
    }

    private var currentItemsKey: ItemsKey {
        ItemsKey(source: source, scope: model.findScope, revision: model.exportRevision)
    }

    private var previewKey: PreviewKey {
        PreviewKey(
            items: itemsKey, query: model.findQuery, replacement: model.replaceQuery,
            options: FindReplaceOptions(
                caseSensitive: model.findCaseSensitive, wholeWord: model.findWholeWord,
                useRegex: model.findUseRegex, preserveASSTags: model.findPreserveASSTags
            ),
            track: model.findTrack
        )
    }

    private var isPreviewCurrent: Bool { previewedKey == previewKey && itemsKey == currentItemsKey }

    private var isSubCompare: Bool {
        if case .subCompare = source { true } else { false }
    }

    private var currentEpisodeID: UUID? {
        switch source {
        case .job(let uid): uid
        case .subCompare(let sessionID): sessionID
        case nil: nil
        }
    }

    private var selectedProposals: [FindReplaceMatchProposal] {
        preview.proposals.filter { !deselected.contains($0.id) }
    }

    private var preset: ShowPreset? { source.flatMap { model.findReplacePreset(for: $0) } }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: Space.md) {
            header
            fields
            WrappingRow(spacing: Space.lg) {
                Toggle("Case-Sensitive", isOn: $model.findCaseSensitive)
                    .help("Match upper and lower case exactly")
                Toggle("Whole Word", isOn: $model.findWholeWord)
                    .help("Skip matches inside longer words")
                Toggle("Regex", isOn: $model.findUseRegex)
                    .help("Read the text to find as a regular expression. $1 inserts a capture group")
                Toggle("Preserve ASS Tags", isOn: $model.findPreserveASSTags)
                    .help("Never match or change {…} override tags or \\N and \\h escapes (recommended)")
            }
            .toggleStyle(.checkbox)
            WrappingRow(spacing: Space.lg) {
                AdaptiveOptionPicker(
                    "Track", options: FindReplaceTrack.allCases, selection: $model.findTrack,
                    help: "Search the text without honorifics (eng), with honorifics (enm) or both.\nBoth tracks come from the same line, so a corrected name changes in both"
                ) { $0.title }
                    .pickerStyle(.segmented)
                    .fixedSize()
                AdaptiveOptionPicker(
                    "Scope", options: FindReplaceScope.allCases, selection: $model.findScope,
                    help: "Search this \(isSubCompare ? "session" : "episode") only, or every completed episode that shares its Show Preset"
                ) { $0.title(isSubCompare: isSubCompare) }
                    .fixedSize()
            }
            results
            seasonMemoryToggle
            footer
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("find-replace-sheet")
        .sheetUndoRouting(parentUndoManager: hasReplaced ? undoManager : nil)
        .onAppear { isQueryFocused = true }
        .task(id: currentItemsKey) { await reloadItems(currentItemsKey) }
        .task(id: previewKey) { await recomputePreview(previewKey) }
        .onChange(of: [model.findQuery, model.replaceQuery]) {
            deselected.removeAll()
            lastSummary = nil
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Space.sm) {
            Label("Find & Replace", systemImage: "text.magnifyingglass")
                .font(.headline)
            Spacer(minLength: Space.sm)
            InfoPopoverButton(
                title: "Find & Replace",
                message: "Nothing changes until you click Replace All. Every checked cue changes together, and one ⌘Z brings it all back. Cues with locked text are skipped.\n\n• Track: eng is the line without honorifics and enm the line with them. Both come from the same line, so a corrected name changes in both.\n• Preserve ASS Tags searches only visible dialogue. {…} override tags and \\N or \\h escapes are skipped.\n• Regex uses ICU syntax. $1 and $2 in the replacement insert capture groups.\n• All Completed Episodes in Season adds every completed Extraction Job that shares this Show Preset."
            )
        }
        .gridProbe("find-replace-header", area: "find-replace-sheet")
    }

    private var fields: some View {
        @Bindable var model = model
        return Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Space.sm, verticalSpacing: Space.sm) {
            GridRow {
                Text("Find")
                TextField("Text to find", text: $model.findQuery)
                    .focused($isQueryFocused)
                    .accessibilityLabel(isSubCompare ? "Find text in Master subtitles" : "Find text in episode cues")
            }
            GridRow {
                Text("Replace with")
                TextField("New text", text: $model.replaceQuery)
                    .accessibilityLabel("Replacement text")
            }
        }
        .textFieldStyle(.roundedBorder)
        .gridProbe("find-replace-fields", area: "find-replace-sheet")
    }

    // MARK: Results

    private var results: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                statusLabel
                Spacer(minLength: Space.sm)
                Button("Select All") { deselected.removeAll() }
                    .disabled(deselected.isEmpty)
                    .help("Check every previewed cue")
                Button("Select None") { deselected = Set(preview.proposals.map(\.id)) }
                    .disabled(selectedProposals.isEmpty)
                    .help("Uncheck every previewed cue")
            }
            .controlSize(.small)

            Group {
                if preview.proposals.isEmpty {
                    Text(emptyMessage)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: Space.xs) {
                            ForEach(preview.proposals) { proposal in
                                FindReplacePreviewRow(
                                    proposal: proposal,
                                    showsEpisode: model.findScope == .season,
                                    canReveal: proposal.episodeID == currentEpisodeID,
                                    isSelected: binding(for: proposal.id)
                                ) {
                                    dismiss()
                                    onReveal(proposal.cueID)
                                }
                            }
                        }
                        .padding(Space.sm)
                    }
                }
            }
            .frame(height: Self.listHeight)
            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
        }
        .gridProbe("find-replace-results", area: "find-replace-sheet")
    }

    private var emptyMessage: String {
        if source == nil || (itemsKey == currentItemsKey && items.isEmpty) { return "There are no cues to search." }
        if model.findQuery.isEmpty { return "Matching cues appear here." }
        if lastSummary != nil { return "No more matches." }
        if !isPreviewCurrent { return "Searching…" }
        return preview.skippedLockedCount > 0 ? "Every matching cue is locked." : "No matches."
    }

    @ViewBuilder private var statusLabel: some View {
        if let lastSummary {
            Label(lastSummary, systemImage: "checkmark.circle.fill")
                .foregroundStyle(Surface.success)
        } else if model.findQuery.isEmpty {
            Text("Type the text to find")
                .foregroundStyle(.secondary)
        } else if let error = preview.error {
            Label(error.message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Surface.danger)
        } else {
            Text(matchSummary)
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(preview.totalMatches > 0 ? Palette.accentText : .secondary)
        }
    }

    private var matchSummary: String {
        var parts = [Self.count(preview.totalMatches, preview.proposals.count)]
        if model.findScope == .season, preview.episodeCount > 1 { parts.append("\(preview.episodeCount) episodes") }
        if preview.totalSkippedTagMatches > 0 { parts.append("\(preview.totalSkippedTagMatches) in tags kept") }
        if preview.skippedLockedCount > 0 { parts.append("\(preview.skippedLockedCount) locked") }
        return parts.joined(separator: " · ")
    }

    private static func count(_ matches: Int, _ cues: Int) -> String {
        "\(matches) \(matches == 1 ? "match" : "matches") in \(cues) \(cues == 1 ? "cue" : "cues")"
    }

    private func binding(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { !deselected.contains(id) },
            set: { if $0 { deselected.remove(id) } else { deselected.insert(id) } }
        )
    }

    // MARK: Season OCR Memory

    /// A regex can depend on its surroundings, which a saved rule does not know.
    private var canSaveToSeasonMemory: Bool { preset != nil && !model.findUseRegex }

    private var seasonMemoryToggle: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Toggle("Also save to Season OCR Memory", isOn: $savesToSeasonMemory)
                .toggleStyle(.checkbox)
                .disabled(!canSaveToSeasonMemory)
            Text(seasonMemoryNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, Space.xl)
        }
        .gridProbe("find-replace-memory", area: "find-replace-sheet")
    }

    private var seasonMemoryNote: String {
        guard let preset else { return "Choose a Show Preset for this \(isSubCompare ? "session" : "episode") to save fixes for the season." }
        return model.findUseRegex ? "A Regex search can’t be saved as a rule."
            : "New episodes that use “\(preset.name)” get this fix as they are read."
    }

    // MARK: Footer

    private var footer: some View {
        let chosen = selectedProposals.count
        return HStack(spacing: Space.sm) {
            Spacer(minLength: 0)
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Close Find & Replace (Esc)")
            Button(deselected.isEmpty ? "Replace All" : "Replace Selected") { replaceAll() }
                .buttonStyle(.borderedProminent)
                .disabled(source == nil || chosen == 0 || !isPreviewCurrent)
                .help("Replace in \(chosen) checked \(chosen == 1 ? "cue" : "cues") as one ⌘Z step")
        }
    }

    // MARK: Engine

    private func reloadItems(_ key: ItemsKey) async {
        guard let source else {
            items = []
            itemsKey = key
            return
        }
        guard let loaded = try? await model.findReplaceItems(for: source, scope: key.scope), !Task.isCancelled else { return }
        items = loaded
        // Saving a pending edit first can move the revision on. The next run then loads again.
        itemsKey = key
    }

    private func recomputePreview(_ key: PreviewKey) async {
        guard let source, key.items != nil else { return }
        guard !key.query.isEmpty else {
            preview = .empty
            previewedKey = key
            return
        }
        do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
        let result = await Self.preview(items, key: key, engine: model.findReplaceEngine(for: source))
        guard !Task.isCancelled else { return }
        preview = result
        previewedKey = key
    }

    @concurrent
    private nonisolated static func preview(
        _ items: [FindReplaceItem], key: PreviewKey, engine: HonorificsExportEngine
    ) async -> FindReplacePreview {
        ASSTagSafeReplaceEngine.preview(
            items, query: key.query, replacement: key.replacement, options: key.options, track: key.track, engine: engine
        )
    }

    private func replaceAll() {
        let chosen = selectedProposals
        guard let source, !chosen.isEmpty, isPreviewCurrent else { return }
        let skipped = preview.skippedLockedCount
        let result = model.replaceAll(
            chosen, source: source, savesToSeasonMemory: savesToSeasonMemory && canSaveToSeasonMemory,
            wholeWord: model.findWholeWord, undoManager: undoManager
        )
        if result.changed > 0 { hasReplaced = true }
        if result.changed == 0 {
            lastSummary = "Nothing was replaced. The cues changed since the preview"
        } else {
            var parts = ["Replaced \(Self.count(chosen.reduce(0) { $0 + $1.matchCount }, result.changed))"]
            let locked = skipped + model.lastBatchSkippedLockedCount
            if locked > 0 { parts.append("\(locked) locked \(locked == 1 ? "cue" : "cues") skipped") }
            if savesToSeasonMemory {
                parts.append(result.savedRules > 0 ? "saved for the season" : "not saved for the season, as it would also change correct text")
            }
            lastSummary = parts.joined(separator: " · ")
        }
        deselected.removeAll()
        savesToSeasonMemory = false
    }
}

// MARK: - Buttons and presentation

/// The visible way in, next to the other review controls.
struct FindReplaceButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Find & Replace", systemImage: "text.magnifyingglass")
        }
        .fixedSize()
        .help("Replace a word or name in every cue at once, with a preview (⌥⌘F)")
    }
}

extension View {
    /// Shows Find & Replace over a review workspace.
    func findReplaceSheet(source: CueRewriteSource?, onReveal: @escaping (UUID) -> Void) -> some View {
        modifier(FindReplacePresenter(source: source, onReveal: onReveal))
    }
}

private struct FindReplacePresenter: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let source: CueRewriteSource?
    let onReveal: (UUID) -> Void

    func body(content: Content) -> some View {
        @Bindable var model = model
        content.sheet(isPresented: $model.isFindReplacePresented) {
            FindReplaceSheetView(source: source, undoManager: undoManager, onReveal: onReveal)
                .environment(model)
                .sheetCanvas()
        }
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
            Toggle("Replace in cue \(proposal.cueIndex)", isOn: $isSelected)
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help(isSelected ? "Leave this cue unchanged" : "Replace in this cue")

            VStack(alignment: .leading, spacing: 2) {
                WrappingRow(spacing: Space.sm) {
                    Button("#\(proposal.cueIndex)", action: onReveal)
                        .buttonStyle(.link)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .disabled(!canReveal)
                        .help(canReveal ? "Close and go to cue #\(proposal.cueIndex)" : "This cue is in another episode")
                    Text(WaveformTimeFormat.clock(proposal.startMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if showsEpisode, let title = proposal.episodeTitle {
                        Text(title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if proposal.skippedTagCount > 0 {
                        StatusBadge(title: "\(proposal.skippedTagCount) in tags kept", symbol: "curlybraces", tone: .info)
                            .help("Matches inside {…} override tags or escapes are left unchanged")
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(styled(\.before))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("becomes")
                    Text(styled(\.after))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Strikes out what goes and highlights what replaces it.
    private func styled(_ text: KeyPath<FindReplacePiece, String>) -> AttributedString {
        proposal.pieces.reduce(into: AttributedString()) { result, piece in
            let raw = piece[keyPath: text]
            // Line breaks read as line breaks, unless they are what changes.
            var part = AttributedString(piece.isMatch ? raw : raw.replacing("\\N", with: "\n"))
            if piece.isMatch {
                if text == \.before {
                    part.strikethroughStyle = .single
                } else {
                    part.foregroundColor = Palette.accentText
                    part.backgroundColor = Palette.accentSoft
                    part.font = .callout.weight(.semibold)
                }
            }
            result += part
        }
    }
}
