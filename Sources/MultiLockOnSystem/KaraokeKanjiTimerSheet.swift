import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19j The Kanji Timer

/// Opens the Kanji Timer for a lyric in romaji or kana that has its times.
struct KaraokeKanjiButton: View {
    @Environment(AppModel.self) private var model
    let song: UUID
    let episode: UUID
    let line: ImportedKaraokeLine
    /// All that is sung at the same time.
    let lines: [ImportedKaraokeLine]

    var body: some View {
        // Once for each lyric, beside the line that has the reading.
        if line.isTimed, lines.first(where: { $0.isTimed && !KaraokeKanjiTimer.hasKanji($0.text) })?.id == line.id {
            Button("Kanji Timer", systemImage: "textformat.superscript") { model.subReviewTools.songs.kanji = .init(song: song, episode: episode, line: line.id) }
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .disabled(model.subReviewTools.songs.working != nil)
                .help("Give the kanji of this lyric the times of these syllables, with the readings above them")
        }
    }
}

/// Links the syllables of a timed lyric to its kanji, with the arrow keys and Return. The song changes only with **Apply**, in one step.
struct KaraokeKanjiTimerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let request: KaraokeSongShelf.KanjiRequest
    let undoManager: UndoManager?
    @State private var text = ""
    @State private var target = AppModel.KanjiTarget.newLine
    @State private var timer: KaraokeKanjiTimer?
    @FocusState private var focus: Field?

    private enum Field { case kanji, work }

    var body: some View {
        let block = model.karaokeSong(request.song, of: request.episode), source = block?.lines.first { $0.id == request.line }
        VStack(alignment: .leading, spacing: Space.lg) {
            HStack(spacing: Space.sm) {
                Text("Kanji Timer")
                    .font(.headline)
                InfoPopoverButton(
                    title: "Kanji Timer",
                    message: "The next letters and the syllables that are sung on them are suggested. Press Return when they are right.\n\n→ and ← take one syllable more or less.\n⇧→ and ⇧← take one letter more or less.\nReturn links them and goes on.\n⌫ takes the last link back.\n\nKanji get their reading above them, and one highlight for each syllable (# in Aegisub). Click linked kanji to choose where the reading starts."
                )
                Spacer(minLength: 0)
                Button("Play Line", systemImage: "play.fill") { play(source) }
                    .controlSize(.small)
                    .disabled(model.karaokePreviewPlayer.loadedVideoURL == nil)
                    .help(model.karaokePreviewPlayer.loadedVideoURL == nil ? "Attach a video to hear this line" : "Play this line in the preview")
            }
            if let block, let source {
                VStack(alignment: .leading, spacing: Space.sm) {
                    TextField("Kanji", text: $text, prompt: Text("The same lyric in kanji and kana"))
                        .textFieldStyle(.roundedBorder)
                        .font(.title3)
                        .focused($focus, equals: .kanji)
                        .onSubmit { focus = .work }
                        .help("The lyric as it is written. Changing it starts the links over")
                    AdaptiveOptionPicker("Put Into", options: targets(in: block), selection: $target, help: "The line of the song that gets these kanji") { title(of: $0, in: block) }
                        .fixedSize()
                        .controlSize(.small)
                }
                if let timer, !timer.letters.isEmpty {
                    work(timer)
                    keys(timer)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        KaraokeSlotNote("In Aegisub")
                        Text(timer.karaoke().sourceText)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    KaraokeSongNote("Type or paste the kanji of “\(source.text)”.")
                }
            }
            HStack(spacing: Space.sm) {
                Button("Link Suggestions", systemImage: "wand.and.sparkles") { change { $0.linkSuggestions() } }
                    .disabled(timer?.pending == nil)
                    .help("Link all that is left as it is suggested. Take links back with ⌫ where they are wrong")
                Spacer(minLength: 0)
                if let timer, !timer.links.isEmpty, !timer.isComplete { KaraokeSongNote("Not everything is linked yet.", isWarning: true) }
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help("Close without a change (Esc)")
                Button("Apply") {
                    if let timer { model.setSongKanji(timer.karaoke(), from: request.line, to: target, in: request.song, of: request.episode, undoManager: undoManager) }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                // Return links the next letters.
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(timer?.links.isEmpty != false)
                .help("Give the line these times and readings (⌘Return). Then draw the song again (undo with ⌘Z)")
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("kanji-timer")
        .onAppear(perform: start)
        .onChange(of: text) { if let source { timer = KaraokeKanjiTimer(source: source.karaoke, text: text.trimmingCharacters(in: .whitespacesAndNewlines)) } }
    }

    // MARK: Where the kanji are

    private func group(in block: ImportedKaraokeBlock) -> [ImportedKaraokeLine] {
        block.pairedLines.first { $0.contains { $0.id == request.line } }?.filter { $0.id != request.line } ?? []
    }

    private func start() {
        guard timer == nil, let block = model.karaokeSong(request.song, of: request.episode), let source = block.lines.first(where: { $0.id == request.line }) else { return }
        if let kanji = group(in: block).first(where: { KaraokeKanjiTimer.hasKanji($0.text) }) { (target, text) = (.line(kanji.id), kanji.text) }
        timer = KaraokeKanjiTimer(source: source.karaoke, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        focus = text.isEmpty ? .kanji : .work
    }

    private func targets(in block: ImportedKaraokeBlock) -> [AppModel.KanjiTarget] { group(in: block).map { .line($0.id) } + [.newLine, .source] }

    private func title(of target: AppModel.KanjiTarget, in block: ImportedKaraokeBlock) -> String {
        switch target {
        case .line(let id): block.lines.first { $0.id == id }.map { "“\($0.text)” (\($0.event.style))" } ?? "Line"
        case .newLine: "A New Line at the Other Edge"
        case .source: "This Line, in Place of the Romaji"
        }
    }

    private func change(_ make: (inout KaraokeKanjiTimer) -> Void) {
        guard var new = timer else { return }
        make(&new)
        if new != timer { timer = new }
    }

    private func play(_ line: ImportedKaraokeLine?) {
        guard let line, line.endMs > line.startMs else { return }
        model.ensureKaraokeVideoLoaded()
        model.karaokePreviewPlayer.playRange(startMs: line.startMs, endMs: line.endMs, preRollMs: 0)
    }

    // MARK: The work

    private func work(_ timer: KaraokeKanjiTimer) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous), isActive = focus == .work, pending = timer.pending
        return VStack(alignment: .leading, spacing: Space.md) {
            WrappingRow(spacing: Space.xs) {
                ForEach(Array(timer.links.enumerated()), id: \.offset) { place, link in linked(link, at: place, in: timer) }
                if let pending { piece(timer.text(of: pending), above: timer.reading(of: pending), isNext: true) }
                let rest = String(timer.letters[(pending?.letters.upperBound ?? timer.nextLetter)...])
                if !rest.isEmpty { piece(rest, above: "", isNext: false).opacity(0.6) }
            }
            Divider()
            WrappingRow(spacing: Space.xs) {
                ForEach(Array(timer.syllables.enumerated()), id: \.offset) { place, syllable in
                    let isNext = pending?.syllables.contains(place) == true
                    Text(syllable.text)
                        .font(.callout)
                        .foregroundStyle(isNext ? Palette.accentText : place < timer.nextSyllable ? .secondary : .primary)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, 2)
                        .background(isNext ? Palette.accentSoft : Surface.card, in: Capsule())
                        .overlay { Capsule().strokeBorder(isNext ? Palette.accent : Surface.hairline) }
                }
            }
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.control, in: shape)
        .overlay { shape.strokeBorder(isActive ? Palette.accent : Surface.hairline) }
        .contentShape(shape)
        .onTapGesture { focus = .work }
        .focusable()
        .focusEffectDisabled()
        .focused($focus, equals: .work)
        .onKeyPress(phases: [.down, .repeat], action: press)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Letters and syllables")
        .accessibilityValue(pending.map { "Next: \(timer.text(of: $0)), sung as \(timer.reading(of: $0))" } ?? (timer.isComplete ? "Everything is linked" : ""))
        .help("Press Return to link the marked letters and syllables. The arrow keys take more or fewer")
    }

    private func press(_ press: KeyPress) -> KeyPress.Result {
        let isLetters = press.modifiers.contains(.shift)
        // The arrow keys have flags of their own.
        guard press.modifiers.isDisjoint(with: [.command, .option, .control]) else { return .ignored }
        switch press.key {
        case .leftArrow: change { if isLetters { $0.takeLetters(-1) } else { $0.takeSyllables(-1) } }
        case .rightArrow: change { if isLetters { $0.takeLetters(1) } else { $0.takeSyllables(1) } }
        case .return: change { $0.link() }
        case .delete: change { $0.unlink() }
        default: return .ignored
        }
        return .handled
    }

    private func piece(_ text: String, above: String, isNext: Bool) -> some View {
        VStack(spacing: 0) {
            Text(above.isEmpty ? " " : above)
                .font(.caption)
                .foregroundStyle(isNext ? Palette.accentText : .secondary)
            Text(text)
                .font(.title2)
        }
        .padding(.horizontal, Space.xs)
        .background(isNext ? Palette.accentSoft : .clear, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
    }

    /// Linked letters. Kanji have a menu for the place of their reading.
    @ViewBuilder
    private func linked(_ link: KaraokeKanjiTimer.Link, at place: Int, in timer: KaraokeKanjiTimer) -> some View {
        let text = timer.text(of: link)
        if KaraokeKanjiTimer.hasKanji(text) {
            Menu {
                Picker("Reading", selection: Binding(get: { link.flow }, set: { flow in change { $0.setFlow(flow, ofLink: place) } })) {
                    Text("Automatic").tag(KaraokeRubyFlow?.none)
                    ForEach(KaraokeRubyFlow.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
                .pickerStyle(.inline)
            } label: {
                piece(text, above: timer.reading(of: link), isNext: false)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("\(text), sung as \(timer.reading(of: link))")
            .help("Choose where the reading of \(text) starts. Readings never cover each other")
        } else {
            piece(text, above: "", isNext: false)
        }
    }

    /// The same steps for the mouse.
    private func keys(_ timer: KaraokeKanjiTimer) -> some View {
        WrappingRow(spacing: Space.sm) {
            key("Fewer Syllables", "minus.circle", "One syllable less (←)") { $0.takeSyllables(-1) }
            key("More Syllables", "plus.circle", "One syllable more (→)") { $0.takeSyllables(1) }
            key("Fewer Letters", "minus.square", "One letter less (⇧←)") { $0.takeLetters(-1) }
            key("More Letters", "plus.square", "One letter more (⇧→)") { $0.takeLetters(1) }
            Button("Link", systemImage: "link") { change { $0.link() } }
                .disabled(timer.pending == nil)
                .help("Link the marked letters and syllables, and go on (Return)")
            Button("Take Back", systemImage: "delete.left") { change { $0.unlink() } }
                .disabled(timer.links.isEmpty)
                .help("Take the last link back (⌫)")
        }
        .controlSize(.small)
        .buttonRepeatBehavior(.enabled)
    }

    private func key(_ title: String, _ symbol: String, _ help: String, _ make: @escaping (inout KaraokeKanjiTimer) -> Void) -> some View {
        Button(title, systemImage: symbol) { change(make) }
            .disabled(timer?.pending == nil)
            .help(help)
    }
}

extension KaraokeRubyFlow {
    var title: String {
        switch self {
        case .joined: "Go On From the Last Reading"
        case .breaks: "Start at These Letters (!)"
        case .spills: "Center Above These Letters (<)"
        }
    }
}
