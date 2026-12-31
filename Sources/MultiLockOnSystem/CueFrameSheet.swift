import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18b Full frame

/// The sheet behind a row's thumbnail: the video at its line, the line to edit, and the lines before and after it.
///
/// 18k: the picture is the player of the gallery. It opens paused at the start of the line and follows every step to another one.
/// 19c: only the live video shows, and **Media Offline** for one that is away.
///
/// 18h: the editor is a strip below the frame or a column beside it, wherever it shows all of the line without scrolling and
/// the frame gets larger. The sheet is only as large as the two of them.
struct CueFrameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager
    let index: CueReviewIndex
    let hygiene: CueHygieneIndex
    let spelling: SpellcheckIndex
    let layers: STTLayerVisibility
    /// The window behind the sheet, which stays visible around it.
    let window: CGSize
    @Binding var track: HonorificTrack
    /// Hands over the undo history of the sheet, which would otherwise be gone with it.
    let keepHistory: @MainActor (UndoManager?) -> Void
    @State private var focus: UUID?
    /// 20s: whether the line is on the picture or above and below it. A player that shows it elsewhere always has it on the picture.
    @AppStorage(Self.layoutKey) private var subtitleLayout = TheaterQCSubtitleLayout.overlay
    static let layoutKey = "sttCompare.frameSheetSubtitleLayout"
    /// The shape of the video while it is not open. Without one, what is known about the file decides.
    let aspect: Double?

    init(
        index: CueReviewIndex, hygiene: CueHygieneIndex, spelling: SpellcheckIndex, layers: STTLayerVisibility, window: CGSize,
        track: Binding<HonorificTrack>, aspect: Double? = nil, keepHistory: @escaping @MainActor (UndoManager?) -> Void = { _ in }
    ) {
        self.keepHistory = keepHistory
        (self.index, self.hygiene, self.spelling, self.layers, self.window) = (index, hygiene, spelling, layers, window)
        _track = track
        self.aspect = aspect
    }

    var body: some View {
        let cue = shownCue
        let aspect = model.galleryAspectRatio ?? aspect ?? model.lineVideoAspectRatio(of: cue)
        let solver = Self.solver(in: window, aspectRatio: aspect), isTight = solver.containerSize.height < Self.roomyHeight
        FrameStageLayout(solver: solver, gap: isTight ? Space.xs : Space.sm) {
            header(cue)
                .gridProbe("frame-header", area: "frame-sheet")
                .stagePart(.header)
            if let cue {
                let layers = layers.on(cue, model)
                LineVideoView(
                    cue: cue, probe: "frame-picture", area: "frame-sheet", bandTrack: subtitleLayout == .bands ? track : nil
                )
                    .stagePart(.picture)
                // A new line starts with its own text. Nothing typed over the last one can reach it.
                ForEach([cue], id: \.uid) { cue in
                    CueStageText(
                        cue: cue, warning: hygiene.warning(for: cue), track: $track, focus: $focus, spelling: spelling, isTight: isTight
                    )
                    CueSpeechPanel(cue: cue, layers: layers)
                        .stagePart(CueSpeech.isEmpty(cue, layers) ? .noSpeech : .speech)
                    CueStageTags(cue: cue) { delete(cue) }
                        .stagePart(.tags)
                }
            } else {
                ContentUnavailableView("No Line", systemImage: "photo", description: Text("Every line was removed."))
                    .stagePart(.picture)
            }
        }
        // The sheet follows this size when the shape of the video turns out to be another one. `presentationSizing(.fitted)`
        // would keep the size it opened with.
        .padding(Space.xl)
        .gridArea("frame-sheet")
        .noInitialFocus()
        .background { ReviewKeyMonitor(tab: .sttCompare, handle: handle) }
        // 20n-QA2: what was typed is saved first, like with **Done**.
        .closesOnClickAway(close)
        .modifier(LineVideoOwner(cue: cue))
        .modifier(KaraokeAnimationSheetHost())
        .onChange(of: undoManager.map(ObjectIdentifier.init), initial: true) { if let undoManager { keepHistory(undoManager) } }
        .onChange(of: focus) { if focus == nil { model.flushPendingCueEdits() } }
    }

    /// The title of the sheet, and which line it shows. That leaves the editor to the line itself.
    private func header(_ cue: SubtitleCue?) -> some View {
        HStack(spacing: Space.md) {
            Text("Frame & Subtitle")
                .font(.headline)
                .fixedSize()
            if let cue {
                CueLineTimes(cue: cue)
                CueCutCrossingBadge(cue: cue)
            }
            Spacer(minLength: 0)
            if cue != nil { layoutPicker }
            if let cue { CueLineSteps(cue: cue, rows: index.visible, step: step) }
            Button("Done", action: close)
                .keyboardShortcut(.cancelAction)
                .controlSize(.small)
                .fixedSize()
                .help("Close the full frame (Esc). A click outside it does the same")
        }
    }

    private var layoutPicker: some View {
        Picker("Subtitle Layout", selection: $subtitleLayout) {
            ForEach([TheaterQCSubtitleLayout.overlay, .bands]) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .disabled(model.galleryVideo?.state == .missing)
        .help("Overlay: the subtitle on the picture as exported\nBands: the subtitle above or below a smaller picture, clear of burned-in text")
    }

    // MARK: Size

    /// The parts of the editor move closer together in a sheet that is lower than this.
    private static let roomyHeight: CGFloat = 480

    static func solver(in window: CGSize, aspectRatio: Double) -> FrameLightboxLayoutSolver {
        let most = fitting(window)
        return FrameLightboxLayoutSolver(
            containerSize: CGSize(width: most.width - 2 * Space.xl, height: most.height - 2 * Space.xl - FrameStageLayout.headerHeight),
            mediaAspectRatio: aspectRatio, minEditorWidth: LayoutMetric.stageEditorMinWidth,
            maxEditorWidth: LayoutMetric.stageEditorMaxWidth, transportHeight: LayoutMetric.galleryTransportHeight, spacing: Space.lg
        )
    }

    /// The sizes for every line that needs no more room than one with a warning, a lock, three badges and three transcripts.
    static func layout(in window: CGSize, aspectRatio: Double) -> FrameLightboxLayoutSolver.Layout {
        solver(in: window, aspectRatio: aspectRatio).layout { placement, _ in FrameStageLayout.usualHeight(placement) }
    }

    /// The whole sheet with its header and margins.
    static func size(in window: CGSize, aspectRatio: Double) -> CGSize {
        let content = layout(in: window, aspectRatio: aspectRatio).content
        return CGSize(width: content.width + 2 * Space.xl, height: content.height + FrameStageLayout.headerHeight + 2 * Space.xl)
    }

    /// The whole window of a page that ends at the Activity Bar, which is part of the window too.
    nonisolated static func window(behind page: CGRect) -> CGSize {
        CGSize(width: page.maxX, height: page.maxY + LayoutMetric.activityBarHeight)
    }

    /// As large as the window allows with some of it left to see. The window of a full screen on a MacBook is used whole.
    static func fitting(_ window: CGSize) -> CGSize {
        func side(_ length: CGFloat, _ range: ClosedRange<CGFloat>) -> CGFloat {
            (min(max(length - 2 * Space.section, range.lowerBound), range.upperBound) / 4).rounded(.down) * 4
        }
        return CGSize(width: side(window.width, 720...1680), height: side(window.height, 440...1080))
    }

    // MARK: Actions

    /// The line in view. Right after the last one was deleted, the list still has it for a moment, but nothing may read it.
    private var shownCue: SubtitleCue? {
        index.selected(model.selectedCueUID).flatMap { $0.modelContext == nil || $0.isDeleted ? nil : $0 }
    }

    private func step(_ delta: Int) {
        focus = nil
        model.goToCue(index.step(from: shownCue?.uid, by: delta))
    }

    /// Goes on with the next line of the list, or the one before the last. Without any line left, the sheet closes.
    private func delete(_ cue: SubtitleCue) {
        focus = nil
        let uid = cue.uid, next = index.visible.element(after: cue) ?? index.visible.element(before: cue)
        model.deleteCue(uid: uid, undoManager: undoManager)
        // It stays when it is locked or can't be saved.
        guard model.fetchCue(uid: uid) == nil else { return }
        if let next { model.goToCue(next.uid) } else { close() }
    }

    /// The sheet takes a moment to slide away, and its video must not be heard while it does.
    private func close() {
        focus = nil
        model.flushPendingCueEdits()
        model.galleryPlayer.pause()
        dismiss()
    }

    /// The sheet has no approvals, so it takes the other review keys without a use for them.
    private func handle(_ key: ReviewKey) -> Bool {
        switch key {
        case .step(let delta), .side(let delta): step(delta)
        case .play: model.toggleGalleryPlayback()
        case .frame(let delta): model.stepGalleryFrame(by: delta)
        case .frameEdge(let edge):
            if let cue = shownCue { model.setEdgeToVideoFrame(edge, of: cue.uid, undoManager: undoManager) }
        case .edit: focus = shownCue?.uid
        // Escape closes the sheet.
        case .clearSelection: return false
        default: break
        }
        return true
    }
}

// MARK: - 18h Where the parts go

/// A part of the sheet. A stack ignores it.
nonisolated enum CueStagePart {
    case header
    /// The video with its controls below it.
    case picture
    /// The tracks, locks and badges.
    case status
    case text, warning, speech
    /// A line without transcripts. The strip keeps their place, and the column has none.
    case noSpeech
    case tags

    fileprivate struct Key: LayoutValueKey { static let defaultValue: CueStagePart? = nil }
}

extension View {
    func stagePart(_ part: CueStagePart) -> some View { layoutValue(key: CueStagePart.Key.self, value: part) }
}

/// Measures the parts of the editor as they are, so the solver knows what they need, and puts each of them in its place.
///
/// Beside the picture they are one column. Below it, the row with the locks and badges goes across, and under it are the text,
/// its warning and tags on the left and the transcripts on the right.
nonisolated struct FrameStageLayout: Layout {
    let solver: FrameLightboxLayoutSolver
    /// Between two parts of the editor.
    let gap: CGFloat

    static let titleHeight = Space.xxl
    static let headerHeight = titleHeight + Space.md

    static func usualHeight(_ placement: FrameLightboxLayoutSolver.Placement) -> CGFloat {
        placement == .below ? LayoutMetric.frameStripHeight : LayoutMetric.frameEditorHeight
    }

    struct Cache {
        fileprivate var layout: FrameLightboxLayoutSolver.Layout?
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    /// The same for every proposal, like a view with a fixed frame.
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let content = layout(of: subviews, cache: &cache).content
        return CGSize(width: content.width, height: content.height + Self.headerHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let layout = layout(of: subviews, cache: &cache), parts = Parts(subviews)
        func place(_ part: CueStagePart, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
            parts[part]?.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(width: width, height: height))
        }
        place(.header, x: 0, y: 0, width: layout.content.width, height: Self.titleHeight)
        let top = Self.headerHeight
        // Without a line, there is only the note that says so.
        guard parts[.text] != nil else { return place(.picture, x: 0, y: top, width: layout.content.width, height: layout.content.height) }
        let picture = layout.media.height + solver.transportHeight
        place(.picture, x: 0, y: top, width: layout.media.width, height: picture)

        /// Text and warning from the top, and the tags at the bottom, in the same place for every line.
        func column(x: CGFloat, from start: CGFloat, width: CGFloat, to end: CGFloat, with middle: [CueStagePart]) {
            let tags = parts.height(.tags, width)
            place(.tags, x: x, y: end - tags, width: width, height: tags)
            var y = start
            for part in middle where parts[part] != nil {
                // Only the transcripts can scroll, so they take less when there is too little for all.
                let left = end - tags - gap - y, height = parts.height(part, width)
                place(part, x: x, y: y, width: width, height: part == .speech ? max(0, min(height, left)) : height)
                y += height + gap
            }
        }
        switch layout.placement {
        case .trailing:
            parts[.noSpeech]?.placeOutOfSight(.unspecified)
            column(
                x: layout.media.width + solver.spacing, from: top, width: layout.editor.width, to: top + layout.editor.height,
                with: [.status, .text, .warning, .speech]
            )
        case .below:
            let start = top + picture + solver.spacing, end = start + layout.editor.height
            let status = parts.height(.status, layout.editor.width), width = columnWidth(layout.editor.width)
            place(.status, x: 0, y: start, width: layout.editor.width, height: status)
            column(x: 0, from: start + status + gap, width: width, to: end, with: [.text, .warning])
            for part in [CueStagePart.speech, .noSpeech] {
                place(part, x: width + solver.spacing, y: start + status + gap, width: layout.editor.width - width - solver.spacing, height: end - start - status - gap)
            }
        }
    }

    private func columnWidth(_ strip: CGFloat) -> CGFloat { ((strip - solver.spacing) / 8).rounded(.down) * 4 }

    private func layout(of subviews: Subviews, cache: inout Cache) -> FrameLightboxLayoutSolver.Layout {
        if let known = cache.layout { return known }
        let parts = Parts(subviews)
        func stack(_ stacked: [CueStagePart], _ width: CGFloat) -> CGFloat {
            let heights = stacked.filter { parts[$0] != nil }.map { parts.height($0, width) }
            return heights.reduce(0, +) + gap * CGFloat(max(0, heights.count - 1))
        }
        let layout = solver.layout { placement, width in
            let needed: CGFloat
            switch placement {
            case .trailing:
                needed = stack([.status, .text, .warning, .speech, .tags], width)
            case .below:
                let left = columnWidth(width)
                needed = parts.height(.status, width) + gap
                    + max(stack([.text, .warning, .tags], left), parts.height(.speech, width - left - solver.spacing))
            }
            return max(needed, Self.usualHeight(placement))
        }
        cache.layout = layout
        return layout
    }

    private struct Parts {
        let views: [CueStagePart: LayoutSubview]

        init(_ subviews: Subviews) {
            views = Dictionary(subviews.compactMap { view in view[CueStagePart.Key.self].map { ($0, view) } }, uniquingKeysWith: { first, _ in first })
        }

        subscript(part: CueStagePart) -> LayoutSubview? { views[part] }

        func height(_ part: CueStagePart, _ width: CGFloat) -> CGFloat {
            views[part]?.sizeThatFits(ProposedViewSize(width: width, height: nil)).height.rounded(.up) ?? 0
        }
    }
}
