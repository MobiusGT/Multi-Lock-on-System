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
            // In both layouts, so a visible bar never covers a line or its buttons.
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
            // Two buttons side by side, so a click on one never reaches the other.
            HStack(spacing: Space.xs) {
                editButton
                TheaterQCDeleteLineButton(line: line, isLineHovered: isHovered)
            }
            // Dialogue stays centered under the picture.
            .padding(.leading, line.placement == .bottom ? TheaterQCDeleteLineButton.width + Space.xs : 0)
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

/// Deletes the line it sits beside. Quiet until the pointer is near, and always in the same place.
private struct TheaterQCDeleteLineButton: View {
    @Environment(AppModel.self) private var model
    static let width = LayoutMetric.theaterBarButtonHeight

    let line: TheaterQCCueLine
    let isLineHovered: Bool
    /// On the picture the glyph needs a backing of its own.
    var overVideo = false
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        Button {
            model.deleteTheaterQCLine(line)
        } label: {
            Label("Delete Line", systemImage: "trash")
                .labelStyle(.iconOnly)
                .font(.body.weight(.medium))
                .foregroundStyle(isHovered ? Surface.danger : .primary)
                .opacity(isHovered || isLineHovered ? 1 : 0.6)
                .frame(width: Self.width)
                .frame(minHeight: Space.lg, maxHeight: Self.width)
                .background(isHovered ? Surface.cardHover : .clear, in: shape)
                .background(overVideo ? KitInk.opaqueChrome : .clear, in: shape)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .kitMotion(.snappy, value: isHovered || isLineHovered)
        .help("Delete this line (⌘Z to undo)")
        .accessibilityLabel("Delete line: \(line.visibleText)")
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
                    let size = targetSize(area)
                    TheaterQCCueTarget(
                        line: line,
                        isLocked: session.refusedLockedCueID != nil && session.refusedLockedCueID == line.cueID,
                        deletesFromLeading: !hasRoomAfter(area, width: size.width)
                    ) {
                        model.beginTheaterQCInlineEdit(line, area: area)
                    }
                    .frame(width: size.width, height: size.height)
                    .position(point(area)) // grid: ok over the cue in the video
                }
            }
        }
    }

    private func targetSize(_ area: CGRect) -> CGSize {
        CGSize(
            width: max(Space.xxl, area.width * videoRect.width + Space.md),
            height: max(Space.xxl, area.height * videoRect.height + Space.sm)
        )
    }

    /// The delete button follows the line, or comes before it when the line ends at the edge of the picture.
    private func hasRoomAfter(_ area: CGRect, width: CGFloat) -> Bool {
        point(area).x + width / 2 + Space.xs + TheaterQCDeleteLineButton.width <= videoRect.maxX
    }

    private func editor(for edit: TheaterQCInlineEdit) -> some View {
        let area = edit.area ?? CGRect(x: 0.2, y: 0.82, width: 0.6, height: 0.12) // grid: ok share of the frame
        let width = min(videoRect.width, max(LayoutMetric.sheetCompact, area.width * videoRect.width + Space.section))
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
    let deletesFromLeading: Bool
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
        // Beside the edit target, not in it, so a click on one never reaches the other.
        .overlay(alignment: deletesFromLeading ? .leading : .trailing) {
            TheaterQCDeleteLineButton(line: line, isLineHovered: isHovered, overVideo: true)
                .offset(x: (TheaterQCDeleteLineButton.width + Space.xs) * (deletesFromLeading ? -1 : 1)) // grid: ok 28 pt button plus one 4 pt step
        }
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

private struct TheaterQCInlineEditor: View {
    @Environment(AppModel.self) private var model
    let session: TheaterQCSession

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        TheaterQCCueTextView(
            text: Binding(
                get: { session.inlineEdit?.text ?? "" },
                set: { session.inlineEdit?.text = $0 }
            ),
            onCommit: { model.commitTheaterQCInlineEdit() },
            onCancel: { model.cancelTheaterQCInlineEdit() }
        )
        .padding(.horizontal, Space.xs)
        .background(KitInk.opaqueChrome, in: shape)
        .overlay { shape.strokeBorder(Palette.accent, lineWidth: 2) }
        .clipShape(shape)
        .accessibilityLabel("Edit subtitle")
    }
}

/// AppKit text view, because `Return`, `Shift-Return` and `Esc` each mean something different here.
struct TheaterQCCueTextView: NSViewRepresentable {
    @Binding var text: String
    let onCommit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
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
        Task { @MainActor [weak view] in
            guard let view, view.window?.makeFirstResponder(view) == true else { return }
            view.selectAll(nil)
        }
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
