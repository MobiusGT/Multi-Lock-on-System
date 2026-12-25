import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18d Openings, endings and karaoke

extension SongSection {
    /// 18q: the color of an opening or an ending, for its badge, its label and its button.
    var tone: StatusTone { self == .ed ? .ending : .opening }
}

/// Names the song tag of a line in the color of its opening or ending. The microphone of a sung line has the color of karaoke.
struct SongBadge: View {
    let song: SongTag

    var body: some View {
        if let label = song.label {
            StatusBadge(title: label, symbol: song.isKaraoke ? "music.mic" : "music.note",
                        tone: song.section == .none ? .karaoke : song.section.tone, symbolTone: song.isKaraoke ? .karaoke : nil)
                .fixedSize()
                .help("In .ass this line uses the “\(label)” style. It belongs to the Signs & Songs track")
        }
    }
}

/// The tags of one line, or of every selected line, with what a click does.
struct LineTagButtons {
    /// The tags that every line has.
    let active: Set<LineTag>
    let isLocked: Bool
    /// How many lines a click changes, for the help.
    var count = 1
    let toggle: @MainActor (LineTag) -> Void

    static let song: [LineTag] = [.op, .ed, .karaoke]
}

extension LineTagButtons {
    init(_ cue: SubtitleCue, model: AppModel, undoManager: UndoManager?) {
        let uid = cue.uid
        self.init(
            active: Set(LineTag.allCases.filter { $0.isOn(cue) }), isLocked: !cue.cueLocks.canMutateText,
            toggle: { model.toggleTag($0, on: [uid], undoManager: undoManager) }
        )
    }
}

/// **OP**, **ED** and **Karaoke**. Karaoke goes with either one, and with none.
struct SongTagPicker: View {
    let tags: LineTagButtons
    var isCompact = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(LineTagButtons.song, id: \.self) { LineTagButton(tag: $0, tags: tags, isCompact: isCompact) }
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Song")
    }
}

struct LineTagButton: View {
    let tag: LineTag
    let tags: LineTagButtons
    /// 18p: symbols instead of **Karaoke** and **Sign**, everywhere but in **Detailed**.
    var isCompact = false

    var body: some View {
        let isOn = tags.active.contains(tag), tone = mark.tone
        Button { tags.toggle(tag) } label: {
            if isCompact {
                LineMarkToggle(mark: mark, isOn: isOn)
            } else {
                Text(tag.title)
                    .font(.caption2.weight(isOn ? .semibold : .regular))
                    .foregroundStyle(isOn ? tone.foreground : .secondary)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(isOn ? tone.fill : Surface.control, in: Capsule())
                    .overlay(Capsule().strokeBorder(isOn ? tone.foreground : Surface.hairline, lineWidth: 1))
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(tags.isLocked)
        .accessibilityLabel(tag.name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(help(isOn))
    }

    private var mark: LineMark {
        switch tag {
        case .op: .op
        case .ed: .ed
        case .karaoke: .karaoke
        case .sign: .sign(comment: "")
        }
    }

    private func help(_ isOn: Bool) -> String {
        if tags.isLocked { return "Unlock the text to change its tags" }
        // The help of a symbol names it first. For several lines it says what the click does to them.
        if isCompact, tags.count == 1 {
            switch tag {
            case .op, .ed: return "\(mark.help) — click to \(isOn ? "take this line out" : "add this line")"
            case .karaoke: return "Toggle \(mark.help)"
            case .sign: break
            }
        }
        let lines = tags.count == 1 ? "this line" : "every selected line"
        return switch tag {
        case .op, .ed:
            isOn ? "Take \(lines) out of the \(tag.name.lowercased())"
                : "Mark \(lines) as part of the \(tag.name.lowercased()). With Karaoke it is the sung text, and without it the translation"
        case .karaoke: isOn ? "Remove the karaoke tag from \(lines)" : "Mark \(lines) as karaoke, alone or with OP or ED"
        case .sign: isOn ? "Remove the sign tag and its comment from \(lines)" : "Tag \(lines) as on-screen text"
        }
    }
}

/// The tags in the context menu of a row. They go to the whole selection when the row is part of it.
struct LineTagMenuItems: View {
    let cue: SubtitleCue
    let targets: Set<UUID>
    let toggle: @MainActor (LineTag, Set<UUID>) -> Void

    var body: some View {
        // A selection can have open lines while this one is locked.
        let isDisabled = targets.count < 2 && !cue.cueLocks.canMutateText
        Menu("Song Tag", systemImage: "music.note") {
            ForEach(LineTagButtons.song, id: \.self) { tag in
                Toggle(tag.name, isOn: Binding(get: { tag.isOn(cue) }, set: { _ in toggle(tag, targets) }))
            }
        }
        .disabled(isDisabled)
        Button(cue.isTaggedSign ? "Remove Sign Tag" : "Mark as Sign", systemImage: "signpost.right") { toggle(.sign, targets) }
            .disabled(isDisabled)
    }
}

// MARK: - 18d Several selected lines

/// What to do with the selected lines of STT Compare. It takes the place of the buttons above the list while there are some, so
/// the rows never move.
struct LineSelectionBar: View {
    let count: Int
    let tags: LineTagButtons
    let combineIssue: CueCoalescingEngine.CombineIssue?
    /// What the last action left out.
    let note: String?
    /// How many of the lines can be deleted, because they have no lock.
    let deletable: Int
    /// Whether every line has locked times.
    var isTimingLocked = false
    /// 18p: the tags are symbols, as in the lines below.
    var isCompact = false
    /// 19d: timing and karaoke.
    var tools: LineToolsMenu? = nil
    let combine: @MainActor () -> Void
    var snapToFrames: @MainActor () -> Void = {}
    let delete: @MainActor () -> Void
    let clear: @MainActor () -> Void

    var body: some View {
        WrappingRow(spacing: Space.sm) {
            Text("\(count) lines selected")
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .fixedSize()
                .accessibilityAddTraits(.updatesFrequently)
            HStack(spacing: Space.xs) {
                SongTagPicker(tags: tags, isCompact: isCompact)
                LineTagButton(tag: .sign, tags: tags, isCompact: isCompact)
            }
            if let note {
                Label(note, systemImage: note.contains("locked") ? "lock.fill" : "checkmark")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            HStack(spacing: Space.sm) {
                tools
                Button("Snap Selected to Frames", systemImage: "rectangle.split.3x1", action: snapToFrames)
                    .labelStyle(.iconOnly)
                    .disabled(isTimingLocked)
                    .help(isTimingLocked ? "Unlock the timing of these lines to change it"
                        : "Snap to Frames: put the starts and ends of \(count) lines on whole frames, so none of them shows on the scene before or after (undo with ⌘Z)")
                Button("Combine Selected", systemImage: "arrow.triangle.merge", action: combine)
                    .disabled(combineIssue != nil)
                    .help(CombineLinesCopy.help(selected: count, issue: combineIssue, next: ""))
                Button(role: .destructive, action: delete) {
                    Image(systemName: "trash")
                        .foregroundStyle(deletable == 0 ? AnyShapeStyle(.tertiary) : AnyShapeStyle(Surface.danger))
                }
                .disabled(deletable == 0)
                .accessibilityLabel("Delete Selected Lines")
                .help(deleteHelp)
                Button("Clear Selection", action: clear)
                    .help("Select only one line again (Esc)")
            }
            .fixedSize()
            .rowTrailing()
        }
        .controlSize(.small)
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .frame(minHeight: LayoutMetric.selectionBarHeight)
        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous).strokeBorder(Palette.accent, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selected lines")
    }

    private var deleteHelp: String {
        guard deletable > 0 else { return "Unlock these lines to delete them" }
        let locked = count - deletable
        return "Delete \(deletable == 1 ? "1 line" : "\(deletable) lines") (undo with ⌘Z)" + (locked > 0 ? ". \(locked) locked \(locked == 1 ? "line stays" : "lines stay")" : "")
    }
}
