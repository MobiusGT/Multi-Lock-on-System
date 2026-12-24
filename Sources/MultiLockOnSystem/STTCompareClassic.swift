import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 18m Classic

/// STT Compare as three panes, like Aegisub: the video of the active line at the top left, its waveform and editor at the top
/// right, and every line in a dense list across the page below them. Both dividers can be dragged.
///
/// The parts are those of the other modes: the video and the editor of the Gallery, the waveform of the review pages, and the
/// list that also shows the cards and the table.
struct STTCompareClassic<Memory: View>: View {
    @Environment(AppModel.self) private var model
    let cue: SubtitleCue
    @Bindable var list: STTCompareList
    let layers: STTLayerVisibility
    @Binding var track: HonorificTrack
    /// What there is to know about the episode.
    let notices: [EpisodeNotice]
    let lineActions: CueLineActions
    /// What earlier episodes say for this line.
    @ViewBuilder let memory: Memory
    @State private var stillAspect: Double?
    /// The panes when the drag of a divider began.
    @State private var dragStart: ClassicWorkspaceLayoutSolver?

    /// The shape of the open video. Until it is open, or without one, the still frame decides.
    private var aspectRatio: Double {
        model.galleryAspectRatio ?? stillAspect ?? model.fetchJob(uid: cue.jobUID)?.probedMediaInfo.displayAspectRatioValue ?? 16 / 9
    }

    var body: some View {
        GeometryReader { proxy in
            let solver = ClassicWorkspaceLayoutSolver(
                containerSize: CGSize(width: proxy.size.width - 2 * Space.margin, height: proxy.size.height), splits: model.classicSplits
            )
            let layout = solver.layout
            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 0) {
                    video(size: solver.picture(aspectRatio: aspectRatio, controlsHeight: LayoutMetric.galleryTransportHeight))
                        .frame(width: layout.video.width, height: layout.video.height, alignment: .top)
                        .gridProbe("classic-video", area: "page")
                    divider(.editor, solver)
                        .frame(width: layout.editorDivider.width, height: layout.editorDivider.height)
                    editor(height: layout.editor.height)
                        .frame(width: layout.editor.width, height: layout.editor.height, alignment: .top)
                        .gridProbe("classic-editor", area: "page", edge: "classic-editor")
                }
                .padding(.horizontal, Space.margin)
                divider(.list, solver)
                    .frame(width: layout.listDivider.width, height: layout.listDivider.height)
                // As wide as the page, so its scroll bar is at the edge of the window.
                STTCompareRowList(list: list)
                    .frame(width: proxy.size.width, height: layout.list.height)
                    .background { Color.clear.gridProbe("stt-classic-list", area: "page").padding(.horizontal, Space.margin) }
            }
        }
        // The sheet of the full frame takes the player, and gives it back when it closes.
        .modifier(LineVideoOwner(cue: list.showsFrame ? nil : cue))
    }

    private func video(size: CGSize) -> some View {
        LineVideoView(cue: cue, next: list.index.visible.element(after: cue), size: size, probe: "classic-picture", area: "page") {
            stillAspect = $0
        }
    }

    // MARK: The dividers

    private func divider(_ divider: ClassicWorkspaceLayoutSolver.Divider, _ solver: ClassicWorkspaceLayoutSolver) -> some View {
        SplitDivider(
            movement: divider == .list ? .upDown : .leftRight,
            label: divider == .list ? "Height of the video and editor" : "Width of the video"
        ) { distance in
            let start = dragStart ?? solver
            dragStart = start
            model.classicSplits = start.splits(moving: divider, by: distance)
        } settle: {
            dragStart = nil
            model.saveClassicSplits()
        } reset: {
            dragStart = nil
            model.classicSplits = solver.splits(resetting: divider)
            model.saveClassicSplits()
        }
        .gridProbe(divider == .list ? "classic-list-divider" : "classic-editor-divider", area: "", edge: divider == .list ? "=classic-list-divider" : "=classic-editor-divider")
    }

    // MARK: The waveform and the editor

    private func editor(height: CGFloat) -> some View {
        let isTight = height < LayoutMetric.classicRoomyEditorHeight, spacing = isTight ? Space.xs : Space.sm
        let canSeek = model.isGalleryVideoReady
        let seek: @MainActor (Int) -> Void = { [model] in model.scrubGalleryVideo(toMs: $0, isFinal: true) }
        return VStack(alignment: .leading, spacing: spacing) {
            // It stays when the line changes, and with it the sound that it read already.
            CueWaveformPanel(
                cue: cue, neighbors: list.index.neighbors[cue.uid] ?? [], stripHeight: Self.waveformHeight(in: height), showsPreview: false,
                player: canSeek ? model.galleryPlayer : nil, seek: canSeek ? seek : nil
            )
            .gridProbe("classic-waveform", area: "", edge: "=classic-waveform")
            ClassicLineEditor(
                cue: cue, layers: layers, warning: list.hygiene.warning(for: cue), track: $track, focus: $list.focusedCueUID,
                spelling: list.spelling, notices: notices, lineActions: lineActions, isTight: isTight, spacing: spacing
            ) { memory }
            // A new line starts with its own text. Nothing typed over the last one can reach it.
            .id(cue.uid)
        }
    }

    static func waveformHeight(in height: CGFloat) -> CGFloat {
        let share = (height * 0.2 / 4).rounded() * 4
        return min(max(share, LayoutMetric.classicWaveformMinHeight), LayoutMetric.classicWaveformMaxHeight)
    }
}

extension AppModel {
    /// Keeps the dividers of **Classic** where they are for the next time.
    func saveClassicSplits() { classicSplits.save(to: sttCompareDefaults) }
}

// MARK: - The editor of the active line

/// The times, the text and the tags of the active line. The rows of buttons and the text always show. What is said about the line
/// is between them and scrolls where there is not enough room for it.
private struct ClassicLineEditor<Memory: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let layers: STTLayerVisibility
    let warning: CueHygieneIndex.Warning?
    @Binding var track: HonorificTrack
    @Binding var focus: UUID?
    let spelling: SpellcheckIndex
    let notices: [EpisodeNotice]
    let lineActions: CueLineActions
    let isTight: Bool
    let spacing: CGFloat
    @ViewBuilder let memory: Memory

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            ClassicTimingBar(cue: cue)
                .gridProbe("classic-timing", area: "", edge: "=classic-timing")
            CueStageText(
                cue: cue, warning: warning, track: $track, focus: $focus, spelling: spelling, isTight: isTight, isCompact: isTight,
                showsWarning: false
            )
            // The text box never gives way to the notes.
            .layoutPriority(1)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HygieneCallout(warning, of: cue, model: model, undoManager: undoManager, isTight: isTight)
                    let sign = SignTag(cue, model: model, undoManager: undoManager)
                    if sign.isSign { SignCommentField(tag: sign) }
                    if !notices.isEmpty { EpisodeNoticeCard(notices: notices) }
                    if !CueSpeech.isEmpty(cue, layers) {
                        CueSpeech(cue: cue, layers: layers, isTight: isTight)
                            .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    }
                    memory
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: .infinity)
            .gridProbe("classic-notes", area: "", edge: "=classic-notes")
            ClassicActionStrip(cue: cue, lineActions: lineActions, isTight: isTight)
                .layoutPriority(1)
                .gridProbe("classic-actions", area: "", edge: "=classic-actions")
        }
    }
}

/// The number of the line with its times, which can be typed or stepped, and how fast it has to be read.
private struct ClassicTimingBar: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue

    var body: some View {
        let length = max(0, cue.endMs - cue.startMs)
        let speed = DialogueContextClipper.charactersPerSecond(text: cue.editedText, durationMs: length)
        let isFast = !cue.isSign && speed > SubtitleQCLinter.warningCPSThreshold
        HStack(spacing: Space.xs) {
            Text(cue.numberLabel)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .fixedSize()
            field(isEnd: false)
            Image(systemName: "arrow.right")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            field(isEnd: true)
            Spacer(minLength: 0)
            HStack(spacing: Space.sm) {
                Text(verbatim: String(format: "%.2f s", Double(length) / 1_000))
                    .foregroundStyle(.secondary)
                    .help("How long the line shows")
                    .accessibilityLabel("Duration")
                    .accessibilityValue(Text(verbatim: String(format: "%.2f seconds", Double(length) / 1_000)))
                Text(verbatim: String(format: "%.0f CPS", speed))
                    .foregroundStyle(isFast ? Surface.warning : .secondary)
                    .help(isFast ? "Characters per second. More than \(Int(SubtitleQCLinter.warningCPSThreshold)) is hard to read in time" : "Characters per second")
            }
            .font(.caption)
            .monospacedDigit()
            .fixedSize()
        }
        .controlSize(.small)
    }

    private func field(isEnd: Bool) -> some View {
        ClassicTimeField(
            title: isEnd ? "End" : "Start", ms: isEnd ? cue.endMs : cue.startMs,
            isLocked: !(isEnd ? cue.cueLocks.canMutateEnd : cue.cueLocks.canMutateStart)
        ) { [uid = cue.uid] delta in
            model.nudgeCueTiming(uid: uid, deltaStartMs: isEnd ? 0 : delta, deltaEndMs: isEnd ? delta : 0, undoManager: undoManager)
        }
    }
}

/// One time of a line. Return, Tab and a click somewhere else take what was typed, and anything that is no time goes back.
struct ClassicTimeField: View {
    let title: String
    let ms: Int
    let isLocked: Bool
    let move: @MainActor (Int) -> Void
    @State private var draft: String?
    @FocusState private var isEditing: Bool

    var body: some View {
        HStack(spacing: 2) {
            // A text box also reports the text that it was given.
            TextField(title, text: Binding { draft ?? Self.text(ms) } set: { if $0 != draft ?? Self.text(ms) { draft = $0 } })
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .monospacedDigit()
                .multilineTextAlignment(.center)
                .focused($isEditing)
                .frame(width: LayoutMetric.classicTimeFieldWidth)
                .accessibilityLabel(title)
                .help(isLocked ? "Unlock the timing to change it" : "\(title) of the line, as minutes:seconds.milliseconds (undo with ⌘Z)")
            Stepper(title) { move(50) } onDecrement: { move(-50) }
                .labelsHidden()
                .help(isLocked ? "Unlock the timing to change it" : "Move the \(title.lowercased()) by 50 ms (undo with ⌘Z)")
        }
        .disabled(isLocked)
        .fixedSize()
        .onSubmit {
            commit()
            isEditing = false
        }
        .onChange(of: isEditing) { if !isEditing { commit() } }
        // Another line can become active while someone types.
        .onDisappear(perform: commit)
        .onChange(of: ms) { draft = nil }
    }

    private func commit() {
        guard let draft else { return }
        self.draft = nil
        if let time = SubtitleFileParser.parseTimestampMs(draft.trimmingCharacters(in: .whitespaces)), time != ms { move(time - ms) }
    }

    /// Without hours that are zero, so both times fit next to each other.
    static func text(_ ms: Int) -> String {
        let text = SubtitleCue.formatMs(ms)
        return text.hasPrefix("00:") ? String(text.dropFirst(3)) : text
    }
}

/// The approvals, the tags and what changes the list of lines. One row, or two in a narrow pane.
private struct ClassicActionStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let lineActions: CueLineActions
    let isTight: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.sm) {
                approvals
                tags
                Spacer(minLength: 0)
                changes
            }
            rows { changes }
            // Both approvals are given, which takes longer words.
            rows { changes.labelStyle(.iconOnly) }
        }
        .controlSize(isTight ? .mini : .small)
    }

    private func rows(@ViewBuilder changes: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                approvals
                Spacer(minLength: 0)
                changes()
            }
            tags
        }
    }

    private var approvals: some View {
        HStack(spacing: Space.xs) {
            KitApprovalButton(subject: .text, isApproved: cue.userApprovedText) {
                model.toggleCueTextApproval(uid: cue.uid, undoManager: undoManager)
            }
            KitApprovalButton(subject: .timing, isApproved: cue.userApprovedTiming) {
                model.toggleCueTimingApproval(uid: cue.uid, undoManager: undoManager)
            }
        }
        .labelStyle(.titleOnly)
        .font(.caption)
        .buttonStyle(.bordered)
        .fixedSize()
    }

    private var tags: some View {
        HStack(spacing: Space.xs) {
            SignTagButton(tag: SignTag(cue, model: model, undoManager: undoManager))
            SongTagPicker(tags: LineTagButtons(cue, model: model, undoManager: undoManager))
        }
        .fixedSize()
    }

    private var changes: some View {
        HStack(spacing: Space.xs) {
            CombineLinesButton(
                selectedCount: lineActions.combineCount, issue: lineActions.combineIssue, next: lineActions.next, action: lineActions.combine
            )
            DeleteLineButton(cue: cue, delete: lineActions.delete)
        }
        .fixedSize()
    }
}

// MARK: - The list of lines

/// The columns of the list, for the header and every row.
private struct ClassicColumns<Handle: View, Number: View, Start: View, End: View, Tags: View, Line: View>: View {
    @ViewBuilder let handle: Handle
    @ViewBuilder let number: Number
    @ViewBuilder let start: Start
    @ViewBuilder let end: End
    @ViewBuilder let tags: Tags
    @ViewBuilder let line: Line

    var body: some View {
        HStack(spacing: Space.sm) {
            handle.frame(width: Space.xxl)
            number.frame(width: LayoutMetric.classicNumberWidth, alignment: .leading)
            start.frame(width: LayoutMetric.classicTimeWidth, alignment: .leading)
            end.frame(width: LayoutMetric.classicTimeWidth, alignment: .leading)
            tags.frame(width: LayoutMetric.classicTagsWidth, alignment: .leading)
            line.frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1)
        .padding(.horizontal, Space.xs)
    }
}

struct ClassicHeader: View {
    var body: some View {
        ClassicColumns {
            Color.clear.frame(height: 0)
        } number: {
            Text("#")
        } start: {
            Text("Start")
        } end: {
            Text("End")
        } tags: {
            Text("Tags")
        } line: {
            Text("Subtitle")
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .frame(height: Space.xl)
        .overlay(alignment: .bottom) { Divider() }
    }
}

/// One line of the subtitles in one line of the list. The editor above has everything to change it with.
struct ClassicRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    let list: STTCompareList
    @State private var actions = LineActions()

    var body: some View {
        let _ = actions.follow(cue, in: list, model: model, undoManager: undoManager)
        let line = list.values(of: cue, model), handle = RowHandle(cue, in: list, model: model, undoManager: undoManager)
        ClassicColumns {
            handle
        } number: {
            Text(verbatim: String(format: "%03d", line.index))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
        } start: {
            time(line.startMs)
        } end: {
            time(line.endMs)
        } tags: {
            ClassicTags(line: line)
        } line: {
            ClassicText(cue: cue, spelling: list.spelling)
        }
        .frame(height: LayoutMetric.classicRowHeight)
        .background { SteadyPart(line.uid, actions) { _, actions in Ground(isActive: actions.isActive, isSelected: actions.isSelected) } }
        // Nothing in the row can be clicked by itself, so all of it selects the line, drags it and opens its frame.
        .overlay { RowGrip(handle: handle) { [actions] in actions.openFrame() } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "Line \(line.index)"))
        .accessibilityAction(named: "Select") { [actions] in actions.click([]) }
        .accessibilityAction(named: "Open Frame & Subtitle") { [actions] in actions.openFrame() }
    }

    private func time(_ ms: Int) -> some View {
        Text(verbatim: SubtitleCue.formatMs(ms))
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }

    /// The color and outline of the row, which are all that a selection changes.
    private struct Ground: View {
        let isActive: Bool
        let isSelected: Bool

        var body: some View {
            if isSelected {
                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                    .fill(Palette.accentSoft)
                    .strokeBorder(isActive ? Palette.accent : .clear, lineWidth: 1)
            } else {
                Surface.hairline
                    .frame(height: 1)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }
}

/// The text of a line with what is wrong in it underlined, as in the editor. The spelling was looked up in the background.
struct ClassicText: View {
    let cue: SubtitleCue
    let spelling: SpellcheckIndex

    var body: some View {
        let text = cue.editedText
        Text(Self.marked(text, with: spelling.squiggles(of: cue)))
            .font(cue.isItalic ? .callout.italic() : .callout)
            .foregroundStyle(cue.isNoise ? .secondary : .primary)
            .truncationMode(.tail)
            .help(Text(verbatim: text))
    }

    static func marked(_ text: String, with marks: [SubtitleSquiggle]) -> AttributedString {
        // A space is as long as a line break, so every mark stays at its word.
        var line = AttributedString(text.replacingOccurrences(of: "\n", with: " "))
        for mark in marks {
            guard let range = Range(mark.range, in: line) else { continue }
            line[range].underlineStyle = mark.isSpelling ? .init(pattern: .dot, color: Surface.danger) : .init(pattern: .solid, color: Surface.warning)
            if !mark.isSpelling { line[range].backgroundColor = Surface.warningFill }
        }
        return line
    }
}

/// The tags of a line as short words, and what was done with it or is wrong with it as symbols.
private struct ClassicTags: View {
    let line: CompareLine

    var body: some View {
        HStack(spacing: 2) {
            if line.isTop { tag("Top", Surface.info, Surface.infoFill, "Shown at the top of the picture (\\an8)") }
            if line.isSign { tag("Sign", Surface.sign, Surface.signFill, line.signComment.isEmpty ? "On-screen text" : line.signComment) }
            if let song = line.song.shortLabel { tag(song, Surface.song, Surface.songFill, line.song.label ?? "") }
            if !line.locks.isEmpty { symbol("lock.fill", .secondary, "Locked") }
            if line.isVerified { symbol("checkmark.circle.fill", Surface.success, "Verified") }
            if let warning = line.warning, !warning.findings.isEmpty {
                symbol("exclamationmark.triangle.fill", Surface.warning, warning.findings.map(\.message).joined(separator: " · "))
            }
        }
        .fixedSize()
    }

    private func tag(_ title: String, _ ink: Color, _ fill: Color, _ help: String) -> some View {
        Text(verbatim: title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, Space.xs)
            .padding(.vertical, 1)
            .background(fill, in: Capsule())
            .help(Text(verbatim: help))
    }

    private func symbol(_ name: String, _ ink: Color, _ help: String) -> some View {
        Image(systemName: name)
            .font(.caption2)
            .foregroundStyle(ink)
            .help(Text(verbatim: help))
            .accessibilityLabel(Text(verbatim: help))
    }
}

private extension SongTag {
    /// `OP`, `ED` and `K`, alone or together.
    var shortLabel: String? {
        switch section {
        case .op: isKaraoke ? "OP K" : "OP"
        case .ed: isKaraoke ? "ED K" : "ED"
        case .none: isKaraoke ? "K" : nil
        }
    }
}
