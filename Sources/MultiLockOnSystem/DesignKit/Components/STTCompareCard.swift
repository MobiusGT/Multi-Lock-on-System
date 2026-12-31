import MultiLockOnSystemKit
import SwiftUI

/// Toggleable visibility options for the 3 synchronized Audio STT layers inside `STTCompareCard`.
struct STTLayerVisibility: Equatable, Sendable {
    var showOriginal: Bool = true
    var showRomanized: Bool = true
    var showEnglish: Bool = true

    static let none = STTLayerVisibility(showOriginal: false, showRomanized: false, showEnglish: false)
}

/// Everything that a row of STT Compare shows of its line. 18h: plain values, so SwiftUI can tell which parts of a row look the same
/// for another line and leaves those alone.
struct CompareLine: Equatable {
    var uid = UUID()
    let index: Int
    let startMs: Int
    let endMs: Int
    var isItalic = false
    var isTop = false
    var isDualSpeaker = false
    var isTypeset = false
    var visionDraft = false
    var isVerified = false
    var isBookmarked = false
    var reasons: [String] = []
    var original = ""
    var romanized = ""
    var english = ""
    var speaker = ""
    var speakerHelp = ""
    var isNearDuplicate = false
    var isSign = false
    var signComment = ""
    var song = SongTag()
    var locks: CueLockFlags = []
    /// A `\p` vector drawing has no words to polish.
    var isDrawing = false
    var width: RenderedCueWidthReport? = nil
    var warning: CueHygieneIndex.Warning? = nil
    var cutCrossing: SceneCutCrossing? = nil
    var review: KitCueReviewControls.Values? = nil
    var hasTwoLines = false
    /// 21s (S-183): optional matched foreign reference dialogue line shown subtly when selected or flagged.
    var foreignReferenceText: String? = nil

    /// 18o: the times as the rows show them. Made once for a line, so a row that scrolls into sight formats nothing.
    var labels: Times? = nil

    struct Times: Equatable {
        let start: String
        let end: String
        /// What the **Compact** table shows in its narrow column, the longest first. As a time, it has room only for the start.
        let places: [String]
        /// `64f`. Nil while times are shown.
        var count: String? = nil
        var spoken: String? = nil

        init(startMs: Int, endMs: Int) {
            (start, end) = (SubtitleCue.formatMs(startMs), SubtitleCue.formatMs(endMs))
            places = [start]
        }

        init(_ range: FrameRange) {
            (start, end, places) = (FrameRange.label(range.start), FrameRange.label(range.end), range.labels)
            (count, spoken) = (range.countLabel, range.spokenLabel)
        }
    }

    var times: Times { labels ?? Times(startMs: startMs, endMs: endMs) }

    /// The Sign badge says it already.
    fileprivate var shownReasons: [String] { isSign ? reasons.filter { $0 != CueFlagReason.typeset.rawValue } : reasons }
}

/// Custom DesignKit Component #3 (`design/KIT.md`):
/// 4-Layer Aligned STT Compare & Inline Edit Card displaying:
/// 1. Visual & Audio Anchor (cropped cue frame, timestamps with `-50ms`/`+50ms` nudges, badges, audio clip play),
/// 2. Always-Editable Live OCR Text (inline multi-line editor, live CPS, formatting & structural actions),
/// 3. Synchronized Original STT, Romanized STT, and English STT sub-rows with `Copy to Editor` / `Insert Below`.
///
/// 18h: a card of the list goes on to another line while it scrolls. Every button is a `SteadyPart`, so only those that look
/// different are touched.
struct STTCompareCard: View {
    @Environment(\.kitForcedState) private var forcedState

    let line: CompareLine
    @Binding var text: String
    let layers: STTLayerVisibility
    var actions = LineActions()
    /// The line that is edited. A sample in the Component Gallery has none, and shows a picture instead.
    var source: Source? = nil
    var sample: CGImage? = nil

    struct Source {
        let cue: SubtitleCue
        let focus: Binding<UUID?>
        let spelling: SpellcheckIndex
        let handle: RowHandle
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

        VStack(alignment: .leading, spacing: Space.md) {
            // LAYER 1 — Visual & Audio Anchor
            HStack(alignment: .center, spacing: Space.sm) {
                source?.handle
                Header(line: line, actions: actions, source: source, sample: sample)
            }

            // LAYER 2 — Always-Editable Live OCR Text + CPS + Quick Controls
            KeptStack(spacing: Space.xs) {
                RowPart(step: 4) { EditorTitle(line: line, text: text, actions: actions, isSample: source == nil) }
                RowPart(step: 5) { Editor(line: line, text: $text, actions: actions, source: source) }
                RowPart(step: 6) { HygieneRow(line: line, actions: actions) }
                RowPart(step: 6) { ForeignRefRow(line: line, actions: actions) }
                RowPart(step: 6) {
                    WrappingRow(spacing: Space.sm) {
                        KeptPart(line.review, actions) { review, actions in KitCueReviewControls(review, actions) }
                        CutCrossingPart(line: line, actions: actions)
                    }
                }
                RowPart(step: 7) { Tags(line: line, actions: actions, isSample: source == nil) }
                RowPart(step: 7) {
                    KeptPart(line.isSign && source != nil ? SignNote(line) : nil, actions) { note, actions in
                        SignCommentField(tag: SignTag(note.part, actions), line: note.uid)
                    }
                }
            }

            // LAYERS 3–5 — Synchronized Audio STT Sub-Rows
            if layers.showsAny(of: line) {
                Divider()
                VStack(alignment: .leading, spacing: Space.xs) {
                    if layers.showOriginal && !line.original.isEmpty {
                        RowPart(step: 8) { TranscriptRow(label: "Original STT", symbol: "waveform", text: line.original) }
                    }
                    if layers.showRomanized && !line.romanized.isEmpty {
                        RowPart(step: 8) { TranscriptRow(label: "Romanized", symbol: "character.phonetic", text: line.romanized, isDimmed: true) }
                    }
                    if layers.showEnglish && !line.english.isEmpty {
                        RowPart(step: 9) {
                            TranscriptRow(
                                label: "English STT", symbol: "sparkles", text: line.english,
                                isHighlighted: line.reasons.contains(CueFlagReason.sttMeaningDivergence.rawValue), actions: actions
                            )
                        }
                    }
                }
            }
        }
        .padding(Space.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay {
            SteadyPart(line.uid, actions) { _, actions in Outline(isSelected: actions.isSelected) }
        }
        .opacity(forcedState == .disabled ? 0.55 : 1.0)
        .contentShape(shape)
        .onTapGesture { actions.click(NSEvent.modifierFlags) }
    }

    // MARK: Parts

    /// The color of the edge, which is all that a selection changes.
    private struct Outline: View {
        @Environment(\.appearsActive) private var appearsActive
        @Environment(\.kitForcedState) private var forcedState
        let isSelected: Bool

        var body: some View {
            let isForced = forcedState == .selected || forcedState == .focused
            let isMarked = forcedState == nil ? isSelected : isForced
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .strokeBorder(isForced || (isMarked && appearsActive) ? Palette.accent : Surface.hairline, lineWidth: isMarked ? 2 : 1)
        }
    }

    private struct Header: View {
        let line: CompareLine
        let actions: LineActions
        let source: Source?
        let sample: CGImage?

        var body: some View {
            CardHeader {
                RowPart(step: 2) { cropButton }
                RowPart(step: 2) { timing }
                RowPart(step: 2) { buttons }
                RowPart(step: 3) { Badges(line: line, actions: actions) }
            }
        }

        private var cropButton: some View {
            Button { actions.openFrame() } label: {
                ZStack {
                    Surface.videoCanvas
                    if let source {
                        STTCueCrop(cue: source.cue)
                    } else if let sample {
                        Image(decorative: sample, scale: 1.0)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Image(systemName: "photo")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(width: CueStillLoader.Part.rowSize.width, height: CueStillLoader.Part.rowSize.height)
                .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                        .strokeBorder(Surface.hairline, lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .help(Text(verbatim: "Inspect full video frame at \(SubtitleCue.formatMs(line.startMs))"))
        }

        private var timing: some View {
            let times = line.times
            return HStack(spacing: Space.xs) {
                Text(verbatim: "#\(String(format: "%03d", line.index))")
                    .font(.callout.weight(.semibold))
                    .monospacedDigit()
                NudgeGroup(text: times.start, edge: .start, frameLock: times.count == nil ? nil : CueEdge.start.isLocked(line.locks), actions: actions)
                Text(verbatim: "→")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                NudgeGroup(text: times.end, edge: .end, frameLock: times.count == nil ? nil : CueEdge.end.isLocked(line.locks), actions: actions)
                if let count = times.count {
                    Text(verbatim: count)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text(verbatim: times.spoken ?? count))
                }
            }
            .lineLimit(1)
            .fixedSize()
        }

        private var buttons: some View {
            HStack(spacing: Space.sm) {
                if source != nil {
                    SteadyPart(line.isBookmarked, actions) { isMarked, actions in
                        ReviewBookmarkButton(marked: isMarked) { actions.toggleBookmark() }
                    }
                    SteadyPart(line.locks, actions) { locks, actions in
                        CueLockControls(
                            locks: locks, onToggleTextLock: { actions.toggleTextLock() }, onToggleTimingLock: { actions.toggleTimingLock() }
                        )
                    }
                }
                SteadyPart(line.uid, actions) { _, actions in PlayButton(isPlaying: actions.isPlaying, actions: actions) }
                SteadyPart(line.isVerified, actions) { isVerified, actions in
                    Button { actions.verify() } label: {
                        Label(isVerified ? "Verified" : "Verify", systemImage: "checkmark.circle.fill")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Mark cue verified and jump cursor to next cue (⌘Return)")
                }
            }
            .fixedSize()
        }
    }

    private struct NudgeGroup: View {
        let text: String
        let edge: CueEdge
        /// Whether this end is locked, while the card shows frames. Nil for times.
        let frameLock: Bool?
        let actions: LineActions

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
            HStack(spacing: 2) {
                button(Nudge(edge: edge, step: -1, frameLock: frameLock))
                Text(verbatim: text)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.primary)
                button(Nudge(edge: edge, step: 1, frameLock: frameLock))
            }
            .padding(.horizontal, Space.xs)
            .padding(.vertical, 2)
            .background(Surface.card, in: shape)
            .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        }

        private struct Nudge: Equatable {
            let edge: CueEdge
            let step: Int
            let frameLock: Bool?

            var title: String { frameLock == nil ? (step < 0 ? "-50" : "+50") : FrameStep.title(step) }
            var help: String {
                switch frameLock {
                case nil: "Nudge cue \(edge.title.lowercased()) 50ms \(step < 0 ? "earlier" : "later")"
                case true?: "Unlock the timing to change it"
                case false?: "\(FrameStep.help(step, edge)) (undo with ⌘Z)"
                }
            }
        }

        private func button(_ nudge: Nudge) -> some View {
            SteadyPart(nudge, actions) { nudge, actions in
                Button(nudge.title) {
                    if nudge.frameLock == nil {
                        actions.nudge(isEnd: nudge.edge == .end, by: nudge.step * 50)
                    } else {
                        actions.nudgeFrame(nudge.edge, by: nudge.step)
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .disabled(nudge.frameLock == true)
                .help(nudge.help)
            }
        }
    }

    private struct Badges: View {
        let line: CompareLine
        let actions: LineActions

        var body: some View {
            let reasons = line.shownReasons
            WrappingRow(spacing: Space.xs) {
                KeptPart(line.isNearDuplicate ? true : nil, actions) { _, _ in NearDuplicateMark() }
                KeptPart(line.visionDraft ? true : nil, actions) { _, _ in
                    StatusBadge(title: "Vision Draft", symbol: "text.viewfinder", tone: .warning)
                        .help(LineMark.visionDraft.help)
                }
                KeptPart(line.isVerified ? true : nil, actions) { _, _ in
                    StatusBadge(title: "Verified", symbol: "checkmark.circle.fill", tone: .ready)
                }
                SpeakerPart(line: line, actions: actions)
                KeptPart(line.isTop ? true : nil, actions) { _, _ in
                    StatusBadge(title: "Top", symbol: "arrow.up.to.line", tone: .info)
                        .accessibilityLabel(LineMark.top.help)
                        .help(LineMark.top.help)
                }
                KeptPart(line.isSign ? line.signComment : nil, actions) { comment, _ in SignBadge(comment: comment) }
                KeptPart(line.song.isEmpty ? nil : line.song, actions) { song, _ in SongBadge(song: song) }
                ForEach(0..<3, id: \.self) { place in
                    KeptPart(reasons.indices.contains(place) ? reasons[place] : nil, actions) { reason, _ in
                        let parsed = CueFlagReason(rawValue: reason)
                        let isWarning = parsed == .sttMeaningDivergence
                            || parsed == .missingOCRFromForeign
                            || parsed == .truncatedOCRFromForeign
                        StatusBadge(
                            title: reason,
                            symbol: parsed?.symbol ?? "exclamationmark.triangle.fill",
                            tone: isWarning ? .warning : .info
                        )
                    }
                }
            }
        }
    }

    private struct PlayButton: View {
        let isPlaying: Bool
        let actions: LineActions

        var body: some View {
            Button { actions.togglePlaying() } label: {
                Label(isPlaying ? "Stop" : "Play", systemImage: isPlaying ? "stop.fill" : "waveform")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .tint(isPlaying ? Palette.accent : nil)
            .controlSize(.small)
            .help("Play or pause this cue’s audio clip. Space previews with 1.5 seconds of pre-roll outside the editor.")
        }
    }

    /// The name of the box, the length and speed of its text and **Polish Line**.
    private struct EditorTitle: View {
        let line: CompareLine
        let text: String
        let actions: LineActions
        let isSample: Bool

        private var cps: Double {
            let sec = max(0.25, Double(max(1, line.endMs - line.startMs)) / 1000.0)
            return Double(text.replacingOccurrences(of: "\n", with: "").count) / sec
        }

        var body: some View {
            HStack(alignment: .firstTextBaseline) {
                Label("OCR Subtitle (Live Edit)", systemImage: "text.cursor")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: "\(text.count) chars • \(String(format: "%.1f", cps)) CPS")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(cps > 22 ? Surface.warning : .secondary)

                RenderedWidthOverflowPill(report: line.width)

                if !isSample {
                    SteadyPart(line.isDrawing, actions) { isDrawing, actions in
                        Button { actions.polish() } label: {
                            Label("Polish Line", systemImage: "sparkles")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .disabled(isDrawing)
                        .help(
                            isDrawing
                                ? "Disabled for \\p[1-9] vector drawing cues"
                                : "Open the Single-Line AI Dialogue Polisher with surrounding context and Japanese ground truth (⇧⌘P)"
                        )
                    }
                }
            }
        }
    }

    private struct Editor: View {
        let line: CompareLine
        @Binding var text: String
        let actions: LineActions
        let source: Source?

        var body: some View {
            Group {
                if let source {
                    SpelledTextField(
                        title: "Edit subtitle text", text: $text, cue: source.cue, spelling: source.spelling, help: Self.help, focus: source.focus,
                        onClick: { [actions] in actions.click($0) }
                    )
                } else {
                    SubtitleTextField(title: "Edit subtitle text", text: $text, isItalic: line.isItalic, help: Self.help)
                }
            }
            .kitConfidenceOutline(line.review?.confidence, radius: Radius.xs)
        }

        private static let help = "Edit OCR subtitle text directly inline (⌘↓ / ⌘↑ move between cue editors; ⌥Space plays audio)"
    }

    private struct Tags: View {
        let line: CompareLine
        let actions: LineActions
        let isSample: Bool

        var body: some View {
            WrappingRow(spacing: Space.xs) {
                if !isSample {
                    SteadyPart(SignPart(line), actions) { part, actions in SignTagButton(tag: SignTag(part, actions)) }
                    SteadyPart(SongPart(line), actions) { part, actions in SongTagPicker(tags: LineTagButtons(part, actions)) }
                }
                ForEach(CueToggle.allCases, id: \.self) { toggle in
                    SteadyPart(TogglePart(toggle: toggle, isOn: toggle.isOn(line), isSign: line.isSign), actions) { TogglePill(part: $0, actions: $1) }
                }

                HStack(spacing: Space.sm) {
                    SteadyPart(true, actions) { _, actions in
                        Button { actions.split() } label: {
                            Label("Split", systemImage: "scissors")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help("Split cue cleanly at its midpoint (⌥⇧⌘S)")
                    }

                    SteadyPart(line.uid, actions) { _, actions in actions.combineButton }
                        .buttonStyle(.borderless)

                    SteadyPart(true, actions) { _, actions in
                        Button(role: .destructive) { actions.delete() } label: {
                            Image(systemName: "trash")
                                .font(.title3)
                                .frame(width: LayoutMetric.rowActionSize, height: LayoutMetric.rowActionSize)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.borderless)
                        .help("Delete cue (⌘⌫, undoable with ⌘Z)")
                    }
                    .accessibilityLabel(Text(verbatim: "Delete cue #\(line.index)"))
                }
                .rowTrailing()
            }
        }
    }

    private enum CueToggle: CaseIterable {
        case italic, top, dualSpeaker, typeset

        func isOn(_ line: CompareLine) -> Bool {
            switch self {
            case .italic: line.isItalic
            case .top: line.isTop
            case .dualSpeaker: line.isDualSpeaker
            case .typeset: line.isTypeset
            }
        }
    }

    private struct TogglePart: Equatable {
        let toggle: CueToggle
        let isOn: Bool
        let isSign: Bool
    }

    private struct TogglePill: View {
        let part: TogglePart
        let actions: LineActions

        var body: some View {
            switch part.toggle {
            case .italic: pill("Italic", symbol: "italic", help: "Toggle italic (⌘I)") { actions.toggleItalic() }
            case .top:
                pill("Top", symbol: "arrow.up.to.line", help: LineMark.top.help) { actions.toggleTop() }
                    .accessibilityLabel(LineMark.top.help)
            case .dualSpeaker: pill("Dual", symbol: "person.2", help: "Toggle Dual Speaker") { actions.toggleDualSpeaker() }
            case .typeset:
                pill(
                    "Typeset", symbol: "textformat.alt",
                    help: part.isSign ? "Remove the sign tag to change the Typeset style" : "Toggle Typeset sign style"
                ) { actions.toggleTypeset() }
                .disabled(part.isSign)
            }
        }

        private func pill(_ title: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
            Button(action: action) {
                Label(title, systemImage: symbol)
                    .font(.caption2.weight(part.isOn ? .semibold : .regular))
                    .foregroundStyle(part.isOn ? Palette.accentText : .secondary)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(part.isOn ? Palette.accentSoft : Color.clear, in: Capsule())
                    .overlay(Capsule().strokeBorder(part.isOn ? Palette.accent : Surface.hairline, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help(help)
        }
    }

    private struct ForeignRefRow: View {
        let line: CompareLine
        let actions: LineActions

        private var isCoverageFlagged: Bool {
            line.reasons.contains(CueFlagReason.missingOCRFromForeign.rawValue)
                || line.reasons.contains(CueFlagReason.truncatedOCRFromForeign.rawValue)
        }

        var body: some View {
            if let foreign = line.foreignReferenceText,
               !foreign.isEmpty,
               (actions.isSelected || isCoverageFlagged)
            {
                ForeignReferenceContextRow(
                    cueUID: line.uid,
                    foreignText: foreign,
                    isCoverageFlagged: isCoverageFlagged,
                    isTextLocked: !line.locks.canMutateText
                ) {
                    actions.fillFromForeignSub()
                }
            }
        }
    }

    private struct TranscriptRow: View {
        let label: String
        let symbol: String
        let text: String
        var isDimmed = false
        var isHighlighted = false
        /// Puts the text into the editor. Only the translation can go there.
        var actions: LineActions? = nil

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Label(label, systemImage: symbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isHighlighted ? Surface.warning : .secondary)
                    .frame(width: 108, alignment: .leading)

                Text(verbatim: text)
                    .font(.callout)
                    .foregroundStyle(isDimmed ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let actions {
                    SteadyPart(true, actions) { _, actions in
                        HStack(spacing: Space.xs) {
                            Button("Copy to Editor") { actions.copyTranscript("Copied aligned English STT translation into editor") }
                                .help("Replace the OCR text editor with this English STT translation")
                            Button("Insert Below") { actions.insertTranscriptBelow() }
                                .help("Append this English STT line below the current subtitle text")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(isHighlighted ? Surface.warningFill : Color.clear, in: shape)
            .overlay(shape.strokeBorder(isHighlighted ? Surface.warning.opacity(0.45) : Color.clear, lineWidth: 1))
        }
    }
}

private extension STTLayerVisibility {
    func showsAny(of line: CompareLine) -> Bool {
        (showOriginal && !line.original.isEmpty) || (showRomanized && !line.romanized.isEmpty) || (showEnglish && !line.english.isEmpty)
    }
}

/// The picture, the times, the buttons and the badges of a card, if it has any. Narrow cards move the buttons under the times, so
/// neither is ever squeezed. 18h: `ViewThatFits` would build and update every button once for each of the two.
private nonisolated struct CardHeader: PlainLayout {
    private struct Parts {
        let picture: CGSize
        let times: CGSize
        let buttons: CGSize
        /// Without a size when the line has none.
        let badges: CGSize

        init(_ subviews: Subviews) {
            let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
            (picture, times, buttons, badges) = (sizes[0], sizes[1], sizes[2], sizes[3])
        }

        /// The width with everything in one row.
        var wide: CGFloat { picture.width + max(times.width, badges.width) + buttons.width + 3 * Space.md + Space.sm }
        var hasBadges: Bool { badges.height > 0 }
    }

    /// The parts in the order of the subviews.
    private func frames(_ subviews: Subviews, width: CGFloat?) -> [CGRect] {
        let parts = Parts(subviews), left = parts.picture.width + Space.md, isWide = width.map { parts.wide <= $0 + 0.5 } ?? true
        let room = max(0, (width ?? parts.wide) - left)
        // Beside the times the badges are in one row, and under the buttons they wrap.
        let badges = !parts.hasBadges || isWide ? parts.badges : subviews[3].sizeThatFits(.init(width: room, height: nil))
        var column = isWide ? [(1, parts.times)] : [(1, parts.times), (2, parts.buttons)]
        if parts.hasBadges { column.append((3, badges)) }
        let gap = isWide ? Space.xs : Space.sm
        let tall = column.map(\.1.height).reduce(0, +) + gap * CGFloat(column.count - 1)
        let height = max(parts.picture.height, tall, isWide ? parts.buttons.height : 0)
        func middle(_ size: CGSize, x: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: (height - size.height) / 2), size: size) }
        var frames = [CGRect](repeating: .zero, count: subviews.count)
        frames[0] = middle(parts.picture, x: 0)
        if isWide { frames[2] = middle(parts.buttons, x: (width ?? parts.wide) - parts.buttons.width) }
        var y = (height - tall) / 2
        for (place, size) in column {
            frames[place] = CGRect(origin: CGPoint(x: left, y: y), size: size)
            y += size.height + gap
        }
        return frames
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(subviews, width: proposal.width.flatMap { $0.isFinite ? $0 : nil })
        let size = frames.reduce(CGRect.zero) { $0.union($1) }.size
        return CGSize(width: max(size.width, proposal.replacingUnspecifiedDimensions(by: .zero).width.isFinite ? proposal.width ?? 0 : 0), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size))
        }
    }
}

private struct STTCueCrop: View {
    @Environment(AppModel.self) private var model
    @Environment(\.displayScale) private var displayScale
    let cue: SubtitleCue

    var body: some View {
        CueStillImage(descriptor: model.stillDescriptor(for: cue), part: .row(scale: displayScale)) {
            Image(systemName: "photo").foregroundStyle(.secondary)
        }
    }
}
