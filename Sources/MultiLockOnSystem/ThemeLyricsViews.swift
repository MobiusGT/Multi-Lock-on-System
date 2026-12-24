import AppKit
import MultiLockOnSystemKit
import SwiftUI

private extension ShowSeries {
    var lyricSlots: [ThemeSlot] {
        [SongSection.op, .ed].flatMap { section in slotNumbers(section).map { ThemeSlot(section, $0) } }
    }
}

private struct ReferenceLyricsEditor: View {
    @Binding var lyrics: ThemeLyrics
    var inSheet = false
    var onLeave: () -> Void = {}
    @State private var language = Language.japanese
    @FocusState private var focused: Bool

    private enum Language: String, CaseIterable {
        case japanese = "Japanese", romaji = "Romaji", english = "English"

        var field: WritableKeyPath<ThemeLyrics, String> {
            switch self {
            case .japanese: \.japaneseLyrics
            case .romaji: \.romajiLyrics
            case .english: \.englishLyrics
            }
        }
    }

    private func count(_ text: String) -> Int {
        text.split(whereSeparator: \.isNewline).count { !$0.allSatisfy(\.isWhitespace) }
    }

    var body: some View {
        let field = language.field
        VStack(alignment: .leading, spacing: Space.sm) {
            Picker("Lyrics language", selection: $language) {
                ForEach(Language.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .help("Choose which lyrics to edit")
            let text = Binding(get: { lyrics[keyPath: field] }, set: { lyrics[keyPath: field] = $0 })
            Group {
                if inSheet {
                    // A sheet cannot grow past the window, so this box scrolls.
                    TextEditor(text: text)
                        .focused($focused)
                        .font(.body)
                        .autocorrectionDisabled()
                        .scrollContentBackground(.hidden)
                        .accessibilityLabel("\(language.rawValue) lyrics")
                        .frame(height: 176)
                } else {
                    ExpandingLyricsText(text: text, label: "\(language.rawValue) lyrics", minHeight: 104, onLeave: onLeave)
                }
            }
            .id(language)
            .padding(Space.xs)
            .background(Surface.logBackground, in: RoundedRectangle(cornerRadius: Radius.sm))
            .overlay(RoundedRectangle(cornerRadius: Radius.sm).strokeBorder(Surface.hairline))
            Text("JP \(count(lyrics.japaneseLyrics)) · Romaji \(count(lyrics.romajiLyrics)) · EN \(count(lyrics.englishLyrics))")
                .font(.caption.monospacedDigit().weight(.medium))
                .padding(.horizontal, Space.sm)
                .padding(.vertical, 2)
                .background(Surface.control, in: Capsule())
                .help("Lines in each language, excluding blank lines")
            Text("Paste full-size or TV-size lyrics — MLS automatically aligns full-size songs to TV-size cuts.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: focused) { if !focused { onLeave() } }
        .onDisappear(perform: onLeave)
    }
}

/// 19e: a text box as tall as its text. It has no scroll view of its own, so the page scrolls over it and follows the cursor.
private struct ExpandingLyricsText: NSViewRepresentable {
    @Binding var text: String
    let label: String
    let minHeight: CGFloat
    let onLeave: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        // Lyrics keep the exact characters pasted.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.font = .preferredFont(forTextStyle: .body)
        view.textColor = .labelColor
        view.isHorizontallyResizable = false
        view.isVerticallyResizable = false
        view.textContainerInset = .zero
        view.textContainer?.widthTracksTextView = true
        view.string = text
        view.setAccessibilityLabel(label)
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        context.coordinator.parent = self
        guard view.string != text else { return }
        view.string = text
        context.coordinator.typing.removeAllActions()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0,
              let container = view.textContainer, let layout = view.layoutManager else { return nil }
        let current = container.size
        defer { if container.size != current { container.size = current } }
        let measured = CGSize(width: width, height: .greatestFiniteMagnitude)
        if current != measured { container.size = measured }
        layout.ensureLayout(for: container)
        let height = max(layout.usedRect(for: container).maxY, layout.extraLineFragmentRect.maxY)
        return CGSize(width: width, height: max(minHeight, height.rounded(.up)))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ExpandingLyricsText
        /// Typing has its own history. The saved lyrics are one step in the window's.
        let typing = UndoManager()

        init(_ parent: ExpandingLyricsText) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { typing }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }

        func textDidEndEditing(_ notification: Notification) {
            typing.removeAllActions()
            parent.onLeave()
        }
    }
}

struct PresetThemeLyrics: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let preset: ShowPreset

    var body: some View {
        let series = preset.series
        SectionCard {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack {
                    Label("OP/ED Lyrics", systemImage: "music.note.list").font(.headline)
                    Spacer()
                    Menu("Add Song", systemImage: "plus") {
                        ForEach([SongSection.op, .ed], id: \.self) { section in
                            let slot = ThemeSlot(section, (series.slotNumbers(section).last ?? 0) + 1)
                            Button("Add \(slot.title)") {
                                model.savePresetDrafts()
                                var updated = preset.series
                                updated.themes.setLyrics(ThemeLyrics(), for: slot)
                                model.updatePresetSeries(updated, for: preset.uid, actionName: "Add \(slot.title)", undoManager: undoManager)
                                model.expandedLyricsSlot = slot
                            }
                        }
                    }
                    .labelStyle(.iconOnly)
                    // 18q: with its arrow, one button looked like two.
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Add OP or ED song slot")
                }
                ForEach(series.lyricSlots, id: \.self) { slot in
                    Divider()
                    PresetLyricsRow(preset: preset, slot: slot, song: series.themes[slot])
                }
            }
        }
    }
}

private struct PresetLyricsRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let preset: ShowPreset
    let slot: ThemeSlot
    let song: AnimeTheme?
    @State private var draft: ThemeLyrics?

    var body: some View {
        let stored = song?.lyrics ?? ThemeLyrics()
        let key = PresetDrafts.Key.lyrics(slot, in: preset)
        DisclosureGroup(isExpanded: Binding(
            get: { model.expandedLyricsSlot == slot },
            set: { model.expandedLyricsSlot = $0 ? slot : nil }
        )) {
            ReferenceLyricsEditor(lyrics: Binding(get: { draft ?? stored }, set: { pasted in
                draft = pasted
                model.holdThemeLyrics(pasted, for: slot, preset: preset, undoManager: undoManager)
            })) {
                model.savePresetDraft(key)
                draft = nil
            }
            .padding(.top, Space.sm)
        } label: {
            HStack(spacing: Space.sm) {
                Text(slot.title).font(.callout.bold()).foregroundStyle(slot.section.tone.foreground)
                Text("Reference Lyrics").fixedSize()
                if let song, song.title != slot.title {
                    Text(song.title)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help([song.title, song.artist, EpisodeSpan.summary(song.episodes)].compactMap { $0 }.joined(separator: " · "))
                }
            }
        }
        .onChange(of: stored) { draft = nil }
    }
}

struct ThemeLyricsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var request: ThemeLyricsRequest
    let undoManager: UndoManager?
    @State private var slot: ThemeSlot
    @State private var drafts: [ThemeSlot: ThemeLyrics] = [:]
    @State private var promoting: Set<ThemeSlot> = []
    @State private var chooseSong = false
    @State private var busy = false
    @State private var message: String?

    init(request: ThemeLyricsRequest, undoManager: UndoManager?) {
        _request = State(initialValue: request)
        self.undoManager = undoManager
        _slot = State(initialValue: request.initial)
    }

    private var assigned: Bool { request.assigned[slot.section]?.slot == slot || chooseSong }

    var body: some View {
        let selected = slot
        let lyrics = Binding(get: { drafts[selected] ?? request.lyrics(selected) }, set: { drafts[selected] = $0 })
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(spacing: Space.sm) {
                Label("OP/ED Lyrics", systemImage: "music.note.list").font(.headline)
                Spacer()
                Text(request.destination).foregroundStyle(.secondary).lineLimit(1).help(request.destination)
            }
            .gridProbe("lyrics-header", area: "lyrics-sheet")
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker("Song", options: request.series.lyricSlots, selection: $slot,
                                     help: "Select an opening or ending", closedLabel: { $0.title }) { $0.title }
                    .fixedSize()
                let song = request.series.themes[slot].map(\.title).flatMap { $0 == slot.title ? nil : $0 }
                    ?? (slot.section == .op ? "Opening" : "Ending")
                StatusBadge(title: song, symbol: "music.note", tone: slot.section.tone).help(song)
                Spacer(minLength: 0)
                if request.presetID != nil, assigned, let local = request.local[slot.section.rawValue], !promoting.contains(slot) {
                    Button("Use Episode Lyrics") {
                        lyrics.wrappedValue = local
                        promoting.insert(slot)
                    }
                    .help("Load the episode copy here. Save to move it to this Show Preset.")
                }
            }
            .gridProbe("lyrics-slot", area: "lyrics-sheet")
            ReferenceLyricsEditor(lyrics: lyrics, inSheet: true)
                .id(slot)
                .gridProbe("lyrics-editor", area: "lyrics-sheet")
            if let message {
                Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
            } else if request.assigned[slot.section] == .unknown {
                Toggle("Use \(slot.title) for this episode", isOn: $chooseSong)
                    .help("No episode range identifies this song. Save this choice with the Show Preset.")
            } else if !assigned {
                Text("Choose this song for the episode in Edit Series before using Auto-Fix.").font(.callout)
            }
            HStack(spacing: Space.sm) {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button(request.presetID == nil ? "Save to Episode" : "Save to Preset") {
                    if save() { dismiss() }
                }
                .keyboardShortcut("s")
                Button("Auto-Fix OP/ED Subs") {
                    if save() { busy = true }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!assigned || lyrics.wrappedValue.isEmpty)
                .help("Save lyrics and fix only confident matches for \(slot.title). Undo with ⌘Z.")
            }
            .gridProbe("lyrics-actions", area: "lyrics-sheet")
        }
        .disabled(busy)
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("lyrics-sheet")
        .onChange(of: slot) { message = nil; chooseSong = false }
        .task(id: busy) {
            guard busy else { return }
            defer { busy = false }
            do {
                if let result = try await model.fixThemeLyrics(slot, in: request.id, undoManager: undoManager) {
                    if result.after.isEmpty { message = result.title } else { dismiss() }
                } else { message = "The episode changed. Reopen OP/ED Lyrics and try again." }
            } catch is CancellationError {
                return
            } catch { message = error.localizedDescription }
        }
    }

    private func save() -> Bool {
        guard model.saveThemeLyrics(drafts, request: request, promoting: promoting, choosing: chooseSong ? slot : nil) else {
            message = "Couldn’t save the lyrics. Check the linked preset and try again."
            return false
        }
        for (song, lyrics) in drafts { request.series.themes.setLyrics(lyrics, for: song) }
        if chooseSong {
            request.assigned[slot.section] = .slot(slot)
            chooseSong = false
        }
        return true
    }
}
