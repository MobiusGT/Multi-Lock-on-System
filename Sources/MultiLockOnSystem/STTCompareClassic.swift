import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 18m Classic

/// Sub Review as three panes, like Aegisub: the video of the active line at the top left, its waveform and editor at the top
/// right, and every line in a dense list across the page below them. Both dividers can be dragged. In a narrow page the waveform
/// goes below the controls of the video.
///
/// The parts are those of the other modes: the video and the editor of the Gallery, the waveform of the review pages, and the
/// list that also shows the cards and the table.
struct STTCompareClassic<Memory: View>: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let cue: SubtitleCue
    @Bindable var list: STTCompareList
    let layers: STTLayerVisibility
    @Binding var track: HonorificTrack
    /// What there is to know about the episode.
    let notices: [EpisodeNotice]
    let lineActions: CueLineActions
    /// What earlier episodes say for this line.
    @ViewBuilder let memory: Memory
    /// The panes when the drag of a divider began.
    @State private var dragStart: ClassicWorkspaceLayoutSolver?

    var body: some View {
        GeometryReader { proxy in
            let solver = ClassicWorkspaceLayoutSolver(
                containerSize: CGSize(width: proxy.size.width - 2 * Space.margin, height: proxy.size.height),
                aspectRatio: model.lineVideoAspectRatio(of: cue), controlsHeight: LayoutMetric.galleryTransportHeight,
                splits: model.classicSplits, hasSpectrogram: model.subReviewTools.showsSpectrogram
            )
            let layout = solver.layout
            // Every pane keeps its place in the tree, so the waveform keeps its sound when it moves from one side to the other.
            ClassicPanes(layout: layout, margin: Space.margin) {
                LineVideoView(cue: cue, size: layout.picture, probe: "classic-picture", area: "page")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .gridProbe("classic-video", area: "page")
                    .classicPane(\.video)
                divider(.editor, solver).classicPane(\.editorDivider)
                waveform(height: layout.waveform.height).classicPane(\.waveform)
                editor(height: layout.editor.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .gridProbe("classic-editor", area: "page", edge: "classic-editor")
                    .classicPane(\.editor)
                divider(.list, solver).classicPane(\.listDivider)
                STTCompareRowList(list: list)
                    .background { Color.clear.gridProbe("stt-classic-list", area: "page").padding(.horizontal, Space.margin) }
                    .classicPane(\.list, isFullWidth: true)
            }
        }
        // The sheet of the full frame takes the player, and gives it back when it closes.
        .modifier(LineVideoOwner(cue: list.showsFrame ? nil : cue))
        // Next and Previous below the video leave the row that someone typed in.
        .onChange(of: cue.uid) { if list.inline.cueUID != cue.uid { list.inline.end(model, undoManager) } }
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
            model.classicSplits = ClassicWorkspaceLayoutSolver.usualSplits
            model.saveClassicSplits()
        }
        .gridProbe(divider == .list ? "classic-list-divider" : "classic-editor-divider", area: "", edge: divider == .list ? "=classic-list-divider" : "=classic-editor-divider")
    }

    // MARK: The waveform and the editor

    private func waveform(height: CGFloat) -> some View {
        let canSeek = model.isGalleryVideoReady
        let seek: @MainActor (Int) -> Void = { [model] in model.scrubGalleryVideo(toMs: $0, isFinal: true) }
        let showsSpectrogram = model.subReviewTools.showsSpectrogram, parts = ClassicWorkspaceLayoutSolver.strips(in: height)
        // It stays when the line changes, and with it the sound that it read already.
        return CueWaveformPanel(
            cue: cue, neighbors: list.index.neighbors[cue.uid] ?? [], stripHeight: showsSpectrogram ? parts.waveform : height, showsPreview: false,
            showsFrames: true, player: canSeek ? model.galleryPlayer : nil, seek: canSeek ? seek : nil,
            sceneCutMs: model.sceneCuts(of: cue.jobUID), spectrogramHeight: showsSpectrogram ? parts.spectrogram : nil
        )
        .gridProbe("classic-waveform", area: "", edge: "=classic-waveform")
    }

    private func editor(height: CGFloat) -> some View {
        let isTight = height < LayoutMetric.classicRoomyEditorHeight
        return ClassicLineEditor(
            cue: cue, layers: layers, hygiene: list.hygiene, track: $track, focus: $list.focusedCueUID,
            spelling: list.spelling, notices: notices, lineActions: lineActions, isTight: isTight, spacing: isTight ? Space.xs : Space.sm
        ) { memory }
        // A new line starts with its own text. Nothing typed over the last one can reach it.
        .id(cue.uid)
    }
}

// MARK: - 19c The places of the panes

/// Puts every pane where the solver has it. Only the list goes to both edges of the page, where its scroll bar belongs.
private struct ClassicPanes: Layout {
    typealias Place = KeyPath<ClassicWorkspaceLayoutSolver.Layout, CGRect> & Sendable

    struct Pane: LayoutValueKey {
        static let defaultValue: (place: Place, isFullWidth: Bool)? = nil
    }

    let layout: ClassicWorkspaceLayoutSolver.Layout
    let margin: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            guard let pane = view[Pane.self] else { continue }
            var frame = layout[keyPath: pane.place]
            if pane.isFullWidth { (frame.origin.x, frame.size.width) = (-margin, bounds.width) }
            view.place(
                at: CGPoint(x: bounds.minX + margin + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading, proposal: ProposedViewSize(frame.size)
            )
        }
    }
}

private extension View {
    func classicPane(_ place: ClassicPanes.Place, isFullWidth: Bool = false) -> some View {
        layoutValue(key: ClassicPanes.Pane.self, value: (place, isFullWidth))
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
    let hygiene: CueHygieneIndex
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
                cue: cue, warning: nil, track: $track, focus: $focus, spelling: spelling, isTight: isTight, isCompact: isTight,
                showsWarning: false
            )
            // The text box never gives way to the notes.
            .layoutPriority(1)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HygieneCallout(hygiene.warning(for: cue), of: cue, model: model, undoManager: undoManager, isTight: isTight)
                    if let foreign = cue.foreignReferenceText, !foreign.isEmpty {
                        ForeignReferenceContextRow(
                            cueUID: cue.uid,
                            foreignText: foreign,
                            isCoverageFlagged: cue.hasForeignOCRCoverageIssue,
                            isTextLocked: !cue.cueLocks.canMutateText,
                            isCompact: isTight
                        ) {
                            _ = model.fillCueFromForeignReference(cueUID: cue.uid, undoManager: undoManager)
                        }
                    }
                    let sign = SignTag(cue, model: model, undoManager: undoManager)
                    if sign.isSign { SignCommentField(tag: sign) }
                    if !notices.isEmpty { EpisodeNoticeCard(notices: notices) }
                    let layers = layers.on(cue, model)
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
        let showsFrames = model.sttCompareTimingDisplay == .frames
        HStack(spacing: Space.xs) {
            Text(cue.numberLabel)
                .font(.callout.weight(.semibold))
                .monospacedDigit()
                .fixedSize()
            if showsFrames {
                ViewThatFits(in: .horizontal) {
                    FrameRangeEditor(cue: cue)
                    FrameRangeEditor(cue: cue, size: .compact)
                }
            } else {
                field(isEnd: false)
                Image(systemName: "arrow.right")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                field(isEnd: true)
            }
            Spacer(minLength: 0)
            HStack(spacing: Space.sm) {
                // Frames have their count beside them.
                if !showsFrames {
                    Text(verbatim: String(format: "%.2f s", Double(length) / 1_000))
                        .foregroundStyle(.secondary)
                        .help("How long the line shows")
                        .accessibilityLabel("Duration")
                        .accessibilityValue(Text(verbatim: String(format: "%.2f seconds", Double(length) / 1_000)))
                }
                ClassicReadingSpeed(cue: cue)
            }
            .font(.caption)
            .monospacedDigit()
            .fixedSize()
        }
        .controlSize(.small)
        .modifier(FrameTimingNoteOverlay(cueUID: cue.uid))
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

/// The only part of the bar that follows each letter.
private struct ClassicReadingSpeed: View {
    let cue: SubtitleCue

    var body: some View {
        let speed = DialogueContextClipper.charactersPerSecond(text: cue.editedText, durationMs: max(0, cue.endMs - cue.startMs))
        let isFast = !cue.isSign && speed > SubtitleQCLinter.warningCPSThreshold
        Text(verbatim: String(format: "%.0f CPS", speed))
            .foregroundStyle(isFast ? Surface.warning : .secondary)
            .help(isFast ? "Characters per second. More than \(Int(SubtitleQCLinter.warningCPSThreshold)) is hard to read in time" : "Characters per second")
    }
}

/// One time of a line, which can be typed or moved by 50 ms.
struct ClassicTimeField: View {
    let title: String
    let ms: Int
    let isLocked: Bool
    let move: @MainActor (Int) -> Void

    var body: some View {
        HStack(spacing: 2) {
            TimingTextField(
                title: title, text: Self.text(ms), width: LayoutMetric.classicTimeFieldWidth,
                help: isLocked ? "Unlock the timing to change it" : "\(title) of the line, as minutes:seconds.milliseconds (undo with ⌘Z)"
            ) {
                if let time = SubtitleFileParser.parseTimestampMs($0), time != ms { move(time - ms) }
            }
            Stepper(title) { move(50) } onDecrement: { move(-50) }
                .labelsHidden()
                .help(isLocked ? "Unlock the timing to change it" : "Move the \(title.lowercased()) by 50 ms (undo with ⌘Z)")
        }
        .disabled(isLocked)
        .fixedSize()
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
            SignTagButton(tag: SignTag(cue, model: model, undoManager: undoManager), isCompact: true)
            SongTagPicker(tags: LineTagButtons(cue, model: model, undoManager: undoManager), isCompact: true)
            LineToolButtons(cue: cue)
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
            // The grip behind a row gets the pointer everywhere but over the tags, which have their help and a grip of their own.
            Group {
                handle.frame(width: Space.xxl)
                number.frame(width: LayoutMetric.classicNumberWidth, alignment: .leading)
                start.frame(width: LayoutMetric.classicTimeWidth, alignment: .leading)
                end.frame(width: LayoutMetric.classicTimeWidth, alignment: .leading)
            }
            .allowsHitTesting(false)
            tags.frame(width: LayoutMetric.classicTagsWidth, alignment: .leading)
            line.frame(maxWidth: .infinity, alignment: .leading)
        }
        .lineLimit(1)
        .padding(.horizontal, Space.xs)
    }
}

private extension LayoutMetric {
    /// Where the text of a row starts, after the other five columns.
    static let classicTextInset = Space.xs + Space.xxl + classicNumberWidth + 2 * classicTimeWidth + classicTagsWidth + 5 * Space.sm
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
            time(line.times.start)
        } end: {
            time(line.times.end)
        } tags: {
            ClassicTags(line: line, handle: handle) { [actions] in actions.editInRow() }
        } line: {
            ClassicLine(cue: cue, list: list)
        }
        .frame(height: LayoutMetric.classicRowHeight)
        // Nothing in the row can be clicked by itself, so all of it selects the line, drags it and opens its text box. 18p: the grip
        // is behind the tags, because no help shows through it.
        .background {
            RowGrip(handle: handle, cutOff: .init(inset: LayoutMetric.classicTextInset) { [actions] in actions.cutOffText(in: $0 - Space.xs) }) { [actions] in
                actions.editInRow()
            }
        }
        .background { SteadyPart(line.uid, actions) { _, actions in Ground(isActive: actions.isActive, isSelected: actions.isSelected) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "Line \(line.index)"))
        .accessibilityAction(named: "Select") { [actions] in actions.click([]) }
        .accessibilityAction(named: "Edit Text") { [actions] in actions.editInRow() }
        .accessibilityAction(named: "Open Frame & Subtitle") { [actions] in actions.openFrame() }
    }

    private func time(_ text: String) -> some View {
        Text(verbatim: text)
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
    }

    /// Whether a row with so much room cuts the text off.
    static func isCutOff(_ text: String, isItalic: Bool, in width: CGFloat) -> Bool {
        let line = NSAttributedString(
            string: text.replacingOccurrences(of: "\n", with: " "), attributes: [.font: SubtitleTextField.font(.callout, isItalic: isItalic)]
        )
        return line.size().width.rounded(.up) > width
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

/// What the line is, what was done with it and what is wrong with it, as symbols of the same width with their help.
private struct ClassicTags: View {
    let line: CompareLine
    let handle: RowHandle
    let open: @MainActor () -> Void

    var body: some View {
        HStack(spacing: 2) {
            // By their places: a row that goes on to another line keeps the views and changes only the symbols.
            let marks = line.marks
            ForEach(marks.indices, id: \.self) { place in
                LineMarkPill(mark: marks[place]).overlay { grip(marks[place].help) }
            }
            if let warning = line.warning, !warning.findings.isEmpty {
                let help = warning.findings.map(\.message).joined(separator: " · ")
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption2)
                    .foregroundStyle(Surface.warning)
                    .frame(width: LayoutMetric.markWidth, height: LayoutMetric.markHeight)
                    .accessibilityLabel(Text(verbatim: help))
                    .overlay { grip(help) }
            }
        }
        .fixedSize()
    }

    /// Selects, drags and opens the line like the rest of the row, and has the help of the symbol below it.
    private func grip(_ help: String) -> some View {
        RowGrip(handle: handle, hasHand: false, open: open)
            .accessibilityHidden(true)
            .help(Text(verbatim: help))
    }
}
