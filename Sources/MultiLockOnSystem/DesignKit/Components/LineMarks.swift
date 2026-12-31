import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18p What a line is, as symbols

/// What a line is or what was done with it, with one symbol and one name for every view of STT Compare. **Detailed** writes the
/// name in a `StatusBadge`. The other views have less room, so they show a `LineMarkPill` or `LineMarkToggle` with it as the help.
enum LineMark: Hashable {
    case top
    case sign(comment: String)
    case op, ed, karaoke
    case locked(CueLockFlags)
    case verified, visionDraft

    /// Nil for **OP** and **ED**, which are their own two letters.
    var symbol: String? {
        switch self {
        case .top: "arrow.up.to.line"
        case .sign: "signpost.right.fill"
        case .op, .ed: nil
        case .karaoke: "music.mic"
        case .locked(let locks): locks.isTextLocked ? locks.isTimingLocked ? "lock.fill" : "lock.doc.fill" : "lock.badge.clock.fill"
        case .visionDraft: "text.viewfinder"
        case .verified: "checkmark.circle.fill"
        }
    }

    var outlineSymbol: String? { if case .sign = self { "signpost.right" } else { symbol } }

    /// The help, and what VoiceOver says.
    var help: String {
        switch self {
        case .top: "Top (\\an8) — positioned at top of frame"
        case .sign(let comment):
            "Sign — onscreen text / typesetting" + (comment.isEmpty || comment == AppModel.defaultSignComment ? "" : "\n\(comment)")
        case .op: "Opening theme"
        case .ed: "Ending theme"
        case .karaoke: "Karaoke — romaji lyrics (spell-check skipped)"
        case .locked(let locks):
            locks.isTextLocked ? locks.isTimingLocked ? "Both Text & Timing Locked" : "Text Locked" : "Timing Locked"
        case .visionDraft: "Vision Draft — Stage 1 Apple Vision text awaiting Stage 2 OCR"
        case .verified: "Verified — approved line"
        }
    }

    var tone: StatusTone {
        switch self {
        case .top: .info
        case .sign: .sign
        case .op: .opening
        case .ed: .ending
        case .karaoke: .karaoke
        case .locked, .visionDraft: .warning
        case .verified: .ready
        }
    }
}

extension SongTag {
    var marks: [LineMark] { (section == .op ? [.op] : section == .ed ? [.ed] : []) + (isKaraoke ? [.karaoke] : []) }
}

extension CompareLine {
    /// All of them, in the order of the list of **Classic**.
    var marks: [LineMark] {
        (isTop ? [.top] : []) + (isSign ? [.sign(comment: signComment)] : []) + song.marks + (locks.isEmpty ? [] : [.locked(locks)])
            + (visionDraft ? [.visionDraft] : []) + (isVerified ? [.verified] : [])
    }
}

/// The symbol or the letters alone, in the font and color of what is around them.
struct LineMarkGlyph: View {
    let mark: LineMark
    /// Without its fill, for a tag that is off. Only the sign has one.
    var isOutline = false

    var body: some View {
        if let symbol = isOutline ? mark.outlineSymbol : mark.symbol {
            Image(systemName: symbol)
        } else {
            Text(verbatim: mark == .op ? "OP" : "ED").fixedSize()
        }
    }
}

/// Says one thing about a line. All pills are equally wide, so they form columns and nothing moves under the pointer. It has no
/// outline, because it cannot be clicked.
struct LineMarkPill: View {
    let mark: LineMark

    var body: some View {
        LineMarkGlyph(mark: mark)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(mark.tone.foreground)
            .frame(width: LayoutMetric.markWidth, height: LayoutMetric.markHeight)
            .background(mark.tone.fill, in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: mark.help))
            .help(Text(verbatim: mark.help))
    }
}

/// The song of a line: **OP** or **ED**, and karaoke.
struct SongMarks: View {
    let song: SongTag

    var body: some View {
        HStack(spacing: 2) { ForEach(song.marks, id: \.self) { LineMarkPill(mark: $0) } }
    }
}

/// How a tag looks that a click puts on or takes off. It always has an outline, and the color comes with the tag. Beside `.mini`
/// buttons it is as low as they are, so no row of **Compact** gets taller for it.
struct LineMarkToggle: View {
    @Environment(\.controlSize) private var controlSize
    let mark: LineMark
    let isOn: Bool

    var body: some View {
        LineMarkGlyph(mark: mark, isOutline: !isOn)
            .font(.caption2.weight(isOn ? .semibold : .regular))
            .foregroundStyle(isOn ? mark.tone.foreground : .secondary)
            .frame(width: LayoutMetric.markToggleWidth, height: controlSize == .mini ? LayoutMetric.markToggleRowHeight : LayoutMetric.markToggleHeight)
            .background(isOn ? mark.tone.fill : Surface.control, in: Capsule())
            .overlay(Capsule().strokeBorder(isOn ? mark.tone.foreground : Surface.hairline, lineWidth: 1))
    }
}

extension CompareLine {
    var cutBadge: SceneCutCrossingBadge.Value? {
        cutCrossing.map { .init(uid: uid, crossing: $0, start: startMs, end: endMs, locked: locks.isTimingLocked) }
    }
}

/// Keep the badge like the other marks. An open popover must never follow a reused row.
struct CutCrossingPart: View {
    let line: CompareLine
    let actions: LineActions

    var body: some View {
        KeptPart(line.cutBadge, actions) { value, actions in
            SceneCutCrossingBadge(value: value, iconOnly: false) {
                actions.snapToSceneCutCrossing(for: value.uid)
            }
            .id(value.uid)
        }
    }
}

/// The timing controls of the selected line share the list's results, including in the sheet's own undo history.
struct CueCutCrossingBadge: View {
    @Environment(SceneCutCrossingIndex.self) private var index: SceneCutCrossingIndex?
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    var iconOnly = false

    var body: some View {
        if let crossing = index?.crossing(for: cue) {
            let value = SceneCutCrossingBadge.Value(
                uid: cue.uid, crossing: crossing, start: cue.startMs, end: cue.endMs, locked: cue.cueLocks.isTimingLocked
            )
            SceneCutCrossingBadge(value: value, iconOnly: iconOnly) {
                model.snapCueToSceneCutCrossing(uid: value.uid, undoManager: undoManager)
            }
            .id(value.uid)
        }
    }
}

struct SceneCutCrossingBadge: View {
    struct Value: Equatable {
        let uid: UUID
        let crossing: SceneCutCrossing
        let start, end: Int
        let locked: Bool

        var reason: String? {
            if locked { return "Unlock timing to snap this line." }
            if crossing.snappedTimes(startMs: start, endMs: end, minStartMs: start, maxEndMs: end) == nil {
                return "Snapping would leave less than 100 ms."
            }
            return nil
        }
    }

    let value: Value
    let iconOnly: Bool
    let snap: @MainActor () -> Void
    @State private var presented = false

    var body: some View {
        Button { presented.toggle() } label: {
            ViewThatFits(in: .horizontal) {
                if !iconOnly {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "scissors")
                        Text(verbatim: value.crossing.badgeTitle)
                    }
                    .padding(.horizontal, Space.sm)
                    .fixedSize()
                }
                Image(systemName: "scissors")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(Surface.warning)
            .frame(minWidth: LayoutMetric.markWidth, minHeight: LayoutMetric.markHeight)
            .background(StatusTone.warning.fill, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: value.crossing.helpText))
        .help(Text(verbatim: value.crossing.helpText))
        .popover(isPresented: $presented) {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text("Scene Cut").font(.headline)
                Text(verbatim: value.crossing.helpText)
                if let reason = value.reason {
                    Text(reason).foregroundStyle(.secondary)
                }
                Button("Snap to Cut") {
                    presented = false
                    snap()
                }
                .disabled(value.reason != nil)
            }
            .font(.callout)
            .fixedSize()
            .padding(Space.lg)
        }
    }
}
