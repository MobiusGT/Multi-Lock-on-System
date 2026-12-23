import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18b Full frame

/// The sheet behind a row's thumbnail: the full frame, its line to edit, and the lines before and after it.
///
/// 18h: the editor is a strip below the frame or a column beside it, wherever it shows all of the line without scrolling and
/// the frame gets larger. The sheet is only as large as the two of them.
struct CueFrameSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let index: CueReviewIndex
    let hygiene: CueHygieneIndex
    let spelling: SpellcheckIndex
    let layers: STTLayerVisibility
    /// The window behind the sheet, which stays visible around it.
    let window: CGSize
    @Binding var track: HonorificTrack
    @State private var focus: UUID?
    /// The shape of the loaded frame.
    @State private var stillAspect: Double?

    init(
        index: CueReviewIndex, hygiene: CueHygieneIndex, spelling: SpellcheckIndex, layers: STTLayerVisibility, window: CGSize,
        track: Binding<HonorificTrack>, aspect: Double? = nil
    ) {
        (self.index, self.hygiene, self.spelling, self.layers, self.window) = (index, hygiene, spelling, layers, window)
        _track = track
        _stillAspect = State(initialValue: aspect)
    }

    var body: some View {
        let cue = index.selected(model.selectedCueUID)
        let probed = cue.flatMap { model.fetchJob(uid: $0.jobUID) }?.probedMediaInfo.displayAspectRatioValue
        let solver = Self.solver(in: window, aspectRatio: stillAspect ?? probed ?? 16 / 9), isTight = solver.containerSize.height < Self.roomyHeight
        FrameStageLayout(solver: solver, gap: isTight ? Space.xs : Space.sm) {
            header(cue)
                .gridProbe("frame-header", area: "frame-sheet")
                .stagePart(.header)
            if let cue {
                CueStillFrame(cue: cue, next: index.visible.element(after: cue)) { stillAspect = $0 }
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
                    .gridProbe("frame-picture", area: "frame-sheet", edge: "=frame-picture")
                    .stagePart(.picture)
                // A new line starts with its own text. Nothing typed over the last one can reach it.
                ForEach([cue], id: \.uid) { cue in
                    CueStageText(
                        cue: cue, warning: hygiene.warning(for: cue), track: $track, focus: $focus, spelling: spelling, isTight: isTight
                    )
                    CueSpeechPanel(cue: cue, layers: layers)
                        .stagePart(CueSpeech.isEmpty(cue, layers) ? .noSpeech : .speech)
                    CueStageTags(cue: cue)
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
        .onChange(of: focus) { if focus == nil { model.flushPendingCueEdits() } }
    }

    /// The title of the sheet, and which line it shows. That leaves the editor to the line itself.
    private func header(_ cue: SubtitleCue?) -> some View {
        HStack(spacing: Space.md) {
            Text("Frame & Subtitle")
                .font(.headline)
                .fixedSize()
            if let cue { CueLineTimes(cue: cue) }
            Spacer(minLength: 0)
            if let cue { CueLineSteps(cue: cue, rows: index.visible, step: step) }
            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .controlSize(.small)
                .fixedSize()
                .help("Close the full frame (Esc)")
        }
    }

    // MARK: Size

    /// The parts of the editor move closer together in a sheet that is lower than this.
    private static let roomyHeight: CGFloat = 480

    static func solver(in window: CGSize, aspectRatio: Double) -> FrameLightboxLayoutSolver {
        let most = fitting(window)
        return FrameLightboxLayoutSolver(
            containerSize: CGSize(width: most.width - 2 * Space.xl, height: most.height - 2 * Space.xl - FrameStageLayout.headerHeight),
            mediaAspectRatio: aspectRatio, minEditorWidth: LayoutMetric.stageEditorMinWidth,
            maxEditorWidth: LayoutMetric.stageEditorMaxWidth, spacing: Space.lg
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

    /// As large as the window allows with some of it left to see. The window of a full screen on a MacBook is used whole.
    static func fitting(_ window: CGSize) -> CGSize {
        func side(_ length: CGFloat, _ range: ClosedRange<CGFloat>) -> CGFloat {
            (min(max(length - 2 * Space.section, range.lowerBound), range.upperBound) / 4).rounded(.down) * 4
        }
        return CGSize(width: side(window.width, 720...1680), height: side(window.height, 440...1080))
    }

    // MARK: Keys

    private func step(_ delta: Int) {
        focus = nil
        model.goToCue(index.step(from: index.selected(model.selectedCueUID)?.uid, by: delta))
    }

    /// The sheet has no sound and no approvals, so it takes the other review keys without a use for them.
    private func handle(_ key: ReviewKey) -> Bool {
        switch key {
        case .step(let delta), .side(let delta): step(delta)
        case .edit: focus = index.selected(model.selectedCueUID)?.uid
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
    case header, picture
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
        place(.picture, x: 0, y: top, width: layout.media.width, height: layout.media.height)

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
            let start = top + layout.media.height + solver.spacing, end = start + layout.editor.height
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
