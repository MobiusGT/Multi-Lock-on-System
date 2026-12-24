import CoreGraphics

/// 18c: gives every part of the gallery in STT Compare its size, so the video is as large as it can be and the parts around
/// it take up all the room that is left.
///
/// The video has the exact shape of its source. Beside it stands the editor, or below it when that makes the video larger
/// and leaves no gap at its sides. Room under a video that is as wide as it can be first takes the number and times of the
/// line, which gives the editor more room too. The pictures of the filmstrip grow into the rest, and when there is more of
/// it, a panel shows the transcripts of the line.
///
/// 18k: a notice about the episode stands in the editor. It takes its height from the filmstrip's growth first. A page too low
/// for both has a wider editor instead, where the text wraps less, so nothing in it scrolls.
public struct GalleryLayoutSolver: Equatable, Sendable {
    public struct Layout: Equatable, Sendable {
        public var placement: FrameLightboxLayoutSolver.Placement
        public var media: CGSize
        public var editor: CGSize
        /// The number and times of the line stand under the video instead of in the editor.
        public var hasCaption: Bool
        /// The transcripts under the video. Zero keeps them in the editor.
        public var panelHeight: CGFloat
        /// How much taller than their smallest size the filmstrip and its pictures are.
        public var filmstripGrowth: CGFloat
    }

    /// The gallery without its margins.
    public var containerSize: CGSize
    public var mediaAspectRatio: Double
    public var minEditorWidth: CGFloat
    public var minEditorHeight: CGFloat
    /// The notice with the space around it. Zero without one.
    public var noticeHeight: CGFloat
    /// How wide the editor is at least when a notice leaves too little height for the line.
    public var noticeEditorWidth: CGFloat
    /// The controls under the video with the space above them.
    public var transportHeight: CGFloat
    /// The number and times of the line with the space above them.
    public var captionHeight: CGFloat
    /// The filmstrip at its smallest.
    public var filmstripHeight: CGFloat
    public var maxFilmstripGrowth: CGFloat
    /// Between all of the parts.
    public var spacing: CGFloat

    public init(
        containerSize: CGSize, mediaAspectRatio: Double, minEditorWidth: CGFloat, minEditorHeight: CGFloat,
        noticeHeight: CGFloat = 0, noticeEditorWidth: CGFloat? = nil, transportHeight: CGFloat, captionHeight: CGFloat, filmstripHeight: CGFloat, maxFilmstripGrowth: CGFloat, spacing: CGFloat
    ) {
        self.containerSize = containerSize
        self.mediaAspectRatio = FrameLightboxLayoutSolver.usable(mediaAspectRatio)
        self.minEditorWidth = minEditorWidth
        self.minEditorHeight = minEditorHeight
        self.noticeHeight = noticeHeight
        self.noticeEditorWidth = max(minEditorWidth, noticeEditorWidth ?? minEditorWidth)
        self.transportHeight = transportHeight
        self.captionHeight = captionHeight
        self.filmstripHeight = filmstripHeight
        self.maxFilmstripGrowth = maxFilmstripGrowth
        self.spacing = spacing
    }

    /// 18h: the original, its romanization and two lines of English, close together. With less room, the editor shows them.
    static let minPanelHeight: CGFloat = 72

    /// What the video, its controls and the editor share while the filmstrip has its smallest size.
    private var stageHeight: CGFloat { max(0, containerSize.height - filmstripHeight - spacing) }

    public var layout: Layout {
        let trailing = trailing
        guard let below, below.media.width > trailing.media.width else { return trailing }
        return below
    }

    /// What the editor needs at its smallest width.
    private var neededHeight: CGFloat { minEditorHeight + noticeHeight }

    private var trailing: Layout {
        let editorWidth = noticeHeight > 0 && stageHeight < neededHeight ? noticeEditorWidth : minEditorWidth
        let media = FrameLightboxLayoutSolver.fitted(mediaAspectRatio, in: CGSize(
            width: containerSize.width - editorWidth - spacing, height: stageHeight - transportHeight
        ))
        var free = max(0, stageHeight - transportHeight - media.height)
        let hasCaption = free >= captionHeight
        if hasCaption { free -= captionHeight }
        // The editor loses what the filmstrip gains, but never more than it can spare.
        let spare = max(0, stageHeight - neededHeight + (hasCaption ? captionHeight : 0))
        let most = min(maxFilmstripGrowth, spare)
        var growth = FrameLightboxLayoutSolver.grid(min(free, most), .down), panel: CGFloat = 0
        // Two or three lines of transcripts need no more than this. The pictures take the rest.
        let room = FrameLightboxLayoutSolver.grid(free - spacing, .down)
        if free > most, room >= Self.minPanelHeight {
            growth = FrameLightboxLayoutSolver.grid(min(most, max(0, room - 2 * maxFilmstripGrowth)), .down)
            panel = room - growth
        }
        return Layout(
            placement: .trailing, media: media,
            editor: CGSize(width: containerSize.width - spacing - media.width, height: stageHeight - growth),
            hasCaption: hasCaption, panelHeight: panel, filmstripGrowth: growth
        )
    }

    /// Nil when the editor would not fit, or when a gap would stay beside the video.
    private var below: Layout? {
        let media = CGSize(width: containerSize.width, height: containerSize.width / mediaAspectRatio)
        let free = stageHeight - transportHeight - media.height - spacing
        guard free >= neededHeight else { return nil }
        let growth = FrameLightboxLayoutSolver.grid(min(maxFilmstripGrowth, (free - neededHeight) / 2), .down)
        return Layout(
            placement: .below, media: media, editor: CGSize(width: containerSize.width, height: free - growth),
            hasCaption: false, panelHeight: 0, filmstripGrowth: growth
        )
    }
}
