import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftUI

// MARK: - 17b Theater QC Letterbox Bands & Click-to-Edit Cues

/// Room the floating HUDs take from the stage, so bands sit between them and the picture.
struct TheaterQCBandInsets: Equatable {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    /// Width of the window's buttons while a band shares the top edge with them.
    var windowControls: CGFloat = 0
}

/// Lays the video between two dark bands. Top lines and signs read above it, dialogue below it, and
/// the burned-in text stays uncovered.
struct TheaterQCBandedStage<Video: View>: View {
    let session: TheaterQCSession
    let insets: TheaterQCBandInsets
    let onHoverBand: (VerticalEdge, Bool) -> Void
    @ViewBuilder let video: Video

    static func bandHeight(stageHeight: CGFloat) -> CGFloat {
        let ideal = (stageHeight * 0.1 / Space.xs).rounded() * Space.xs
        return min(LayoutMetric.theaterBandMaxHeight, max(LayoutMetric.theaterBandMinHeight, ideal))
    }

    var body: some View {
        GeometryReader { geo in
            let height = session.showsBands ? Self.bandHeight(stageHeight: geo.size.height) : 0
            // The viewport keeps its identity in both layouts, so switching never reloads the video.
            VStack(spacing: 0) {
                TheaterQCBand(session: session, edge: .top, windowControls: insets.windowControls)
                    .frame(height: height)
                    .onHover { onHoverBand(.top, $0) }
                    .opacity(session.showsBands ? 1 : 0)
                video
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                TheaterQCBand(session: session, edge: .bottom, windowControls: insets.windowControls)
                    .frame(height: height)
                    .onHover { onHoverBand(.bottom, $0) }
                    .opacity(session.showsBands ? 1 : 0)
            }
            // In both layouts, so a visible bar never covers a line.
            .padding(.top, insets.top)
            .padding(.bottom, insets.bottom)
        }
    }
}

private struct TheaterQCBand: View {
    let session: TheaterQCSession
    let edge: VerticalEdge
    let windowControls: CGFloat

    private var lines: [TheaterQCCueLine] {
        guard session.showsBands, session.subtitlesVisible else { return [] }
        return session.visibleCues.flatMap(\.lines)
            .filter { ($0.placement == .bottom) == (edge == .bottom) }
            .sorted { ($0.placement.horizontal, $0.startMs) < ($1.placement.horizontal, $1.startMs) }
    }

    var body: some View {
        let lines = lines
        // Signs keep their left-to-right order. Stacked dialogue shares the band's height.
        let layout = edge == .top
            ? AnyLayout(HStackLayout(alignment: .center, spacing: Space.lg))
            : AnyLayout(VStackLayout(spacing: 0))
        layout {
            ForEach(lines) { line in
                TheaterQCBandLine(session: session, line: line)
            }
        }
        // Both sides, so centered lines stay centered.
        .padding(.horizontal, edge == .top && windowControls > 0 ? windowControls + Space.md : Space.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Surface.videoCanvas)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(edge == .top ? "Top subtitles and signs" : "Dialogue subtitles")
    }
}

private struct TheaterQCBandLine: View {
    @Environment(AppModel.self) private var model
    let session: TheaterQCSession
    let line: TheaterQCCueLine
    @State private var isHovered = false

    var body: some View {
        if session.inlineEdit?.line.id == line.id {
            TheaterQCInlineEditor(session: session)
                .frame(maxWidth: LayoutMetric.sheetWide, maxHeight: .infinity)
                .padding(.vertical, Space.xs)
        } else {
            editButton
                .onHover { isHovered = $0 }
        }
    }

    private var editButton: some View {
        Button {
            model.beginTheaterQCInlineEdit(line)
        } label: {
            HStack(spacing: Space.sm) {
                if session.refusedLockedCueID != nil, session.refusedLockedCueID == line.cueID {
                    TheaterQCLockBadge()
                }
                Text(line.visibleText)
                    .font(.title2.weight(.medium))
                    .italic(line.isItalic)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
            }
            .padding(.horizontal, Space.sm)
            .frame(maxHeight: .infinity)
            .background(
                isHovered ? Surface.cardHover : .clear,
                in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Click to edit this subtitle")
        .accessibilityHint("Edits this subtitle")
    }
}

/// Click targets over the subtitles drawn on the picture. Only this leaf reads the rendered regions.
struct TheaterQCCueTargets: View {
    @Environment(AppModel.self) private var model
    let session: TheaterQCSession
    let player: PsychoFramePlayerController
    /// The fitted video rectangle, in this view's coordinates.
    let videoRect: CGRect

    var body: some View {
        if !session.showsBands, session.subtitlesVisible, videoRect.width > 0 {
            if let edit = session.inlineEdit {
                editor(for: edit)
            } else {
                let lines = session.visibleCues.flatMap(\.lines)
                let areas = TheaterQCEngine.clickAreas(
                    for: lines, rendered: player.engine.renderedSubtitleRects.map(\.normalizedRect)
                )
                ForEach(Array(zip(lines, areas)), id: \.0.id) { line, area in
                    TheaterQCCueTarget(
                        line: line,
                        isLocked: session.refusedLockedCueID != nil && session.refusedLockedCueID == line.cueID
                    ) {
                        model.beginTheaterQCInlineEdit(line, area: area)
                    }
                    .frame(
                        width: max(Space.xxl, area.width * videoRect.width + Space.md),
                        height: max(Space.xxl, area.height * videoRect.height + Space.sm)
                    )
                    .position(point(area)) // grid: ok over the cue in the video
                }
            }
        }
    }

    private func editor(for edit: TheaterQCInlineEdit) -> some View {
        let area = edit.area ?? CGRect(x: 0.2, y: 0.82, width: 0.6, height: 0.12) // grid: ok share of the frame
        let textWidth = area.width * videoRect.width + Space.section + TheaterQCInlineEditor.sideWidth * 2
        let width = min(videoRect.width, max(LayoutMetric.sheetCompact, textWidth))
        let height = min(videoRect.height, max(LayoutMetric.theaterBandMinHeight, area.height * videoRect.height + Space.lg))
        let center = point(area)
        // Signs near an edge keep the whole editor inside the picture.
        return TheaterQCInlineEditor(session: session)
            .frame(width: width, height: height)
            .position( // grid: ok over the cue in the video
                x: min(max(center.x, videoRect.minX + width / 2), videoRect.maxX - width / 2),
                y: min(max(center.y, videoRect.minY + height / 2), videoRect.maxY - height / 2)
            )
    }

    private func point(_ area: CGRect) -> CGPoint {
        CGPoint(x: videoRect.minX + area.midX * videoRect.width, y: videoRect.minY + area.midY * videoRect.height)
    }
}

private struct TheaterQCCueTarget: View {
    let line: TheaterQCCueLine
    let isLocked: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(isHovered ? Palette.accent : .clear, lineWidth: 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) {
            if isLocked { TheaterQCLockBadge() }
        }
        .help("Click to edit this subtitle")
        .accessibilityLabel(line.visibleText)
        .accessibilityHint("Edits this subtitle")
        .onHover { isHovered = $0 }
    }
}

private struct TheaterQCLockBadge: View {
    var body: some View {
        StatusBadge(title: "Locked", symbol: "lock.fill", tone: .warning)
            .fixedSize()
            .help("This cue is locked, so nothing was changed")
    }
}

/// The line being typed over, with its delete button. Only this editor offers to delete, so nothing sits beside the
/// subtitles while an episode plays.
private struct TheaterQCInlineEditor: View {
    @Environment(AppModel.self) private var model
    /// What the delete button takes at the end. The start gets as much, so the text stays where the line was.
    static let sideWidth = TheaterQCDeleteLineButton.width + Space.xs

    let session: TheaterQCSession

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        let line = session.inlineEdit?.line
        let isLocked = session.refusedLockedCueID != nil && session.refusedLockedCueID == line?.cueID
        HStack(spacing: Space.xs) {
            if isLocked { TheaterQCLockBadge() }
            TheaterQCCueTextView(
                text: Binding(
                    get: { session.inlineEdit?.text ?? "" },
                    set: { session.inlineEdit?.text = $0 }
                ),
                onCommit: { model.commitTheaterQCInlineEdit() },
                onCancel: { model.cancelTheaterQCInlineEdit() }
            )
            .accessibilityLabel("Edit subtitle")
            if let line { TheaterQCDeleteLineButton(line: line) }
        }
        .padding(.leading, isLocked ? 0 : Self.sideWidth)
        .padding(.horizontal, Space.xs)
        .background(KitInk.opaqueChrome, in: shape)
        .overlay { shape.strokeBorder(Palette.accent, lineWidth: 2) }
        .clipShape(shape)
    }
}

/// Deletes the open line in one click.
private struct TheaterQCDeleteLineButton: View {
    @Environment(AppModel.self) private var model
    static let width = LayoutMetric.theaterBarButtonHeight

    let line: TheaterQCCueLine
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        Button {
            model.deleteTheaterQCLine()
        } label: {
            Label("Delete Line", systemImage: "trash")
                .labelStyle(.iconOnly)
                .font(.body.weight(.medium))
                .foregroundStyle(isHovered ? Surface.danger : .primary)
                .frame(width: Self.width)
                // Two speakers share the height of one band.
                .frame(minHeight: Space.lg, maxHeight: Self.width)
                .background(isHovered ? Surface.cardHover : .clear, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .kitMotion(.snappy, value: isHovered)
        .help("Delete this line (⌘Z to undo)")
        .accessibilityLabel("Delete line: \(line.visibleText)")
    }
}

/// AppKit text view, because `Return`, `Shift-Return` and `Esc` each mean something different here.
struct TheaterQCCueTextView: NSViewRepresentable {
    @Binding var text: String
    let onCommit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Takes the keyboard once it is in a window, with the whole line selected.
    private final class TextView: NSTextView {
        private var isNew = true

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard isNew, window != nil else { return }
            isNew = false
            // SwiftUI is still adding the view here.
            Task { [weak self] in
                guard let self, self.window?.makeFirstResponder(self) == true else { return }
                self.selectAll(nil)
            }
        }
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = TextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.delegate = context.coordinator
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        // Subtitles keep the exact characters typed.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.font = .preferredFont(forTextStyle: .title2)
        view.textColor = .labelColor
        view.alignment = .center
        view.string = text
        view.setAccessibilityLabel("Subtitle text")
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if let view = scroll.documentView as? NSTextView, view.string != text { view.string = text }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: TheaterQCCueTextView
        /// Typing has its own history. The saved edit is one step in the window's.
        private let typing = UndoManager()

        init(_ parent: TheaterQCCueTextView) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { typing }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }

        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            handle(selector, shift: NSApp.currentEvent?.modifierFlags.contains(.shift) == true, in: textView)
        }

        func handle(_ selector: Selector, shift: Bool, in textView: NSTextView) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)):
                if shift {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    parent.onCommit()
                }
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onCancel()
            default:
                return false
            }
            return true
        }
    }
}
