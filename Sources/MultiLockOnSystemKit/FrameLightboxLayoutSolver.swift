import CoreGraphics

/// Places the editor of a line below or to the right of its picture.
///
/// 18h: the editor says how much height it needs at a width, and a place where it shows everything without scrolling always
/// wins. Among those, the one with the larger picture does. The picture always has the exact shape of its video, so nothing pads
/// it with black bars. Bars that are part of the video stay. `Layout.content` is only as large as the two need, so a sheet of
/// that size has no empty margins either.
///
/// 18k: the controls of the video go right below the picture and take their height from it, never from the editor.
public struct FrameLightboxLayoutSolver: Equatable, Sendable {
    public enum Placement: Equatable, Sendable {
        /// The editor is a strip of two columns below the picture, and as wide as it.
        case below
        /// The editor is one column to the right of the picture.
        case trailing
    }

    public struct Layout: Equatable, Sendable {
        public var placement: Placement
        public var media: CGSize
        public var editor: CGSize
        /// Both of them with the space between them, and the controls below the picture.
        public var content: CGSize
        /// Whether the editor shows everything without scrolling.
        public var fits: Bool
    }

    /// The most room there is.
    public var containerSize: CGSize
    /// Width divided by height, as the video is shown.
    public var mediaAspectRatio: Double
    public var minEditorWidth: CGFloat
    /// An editor beside the picture stays readable up to this width.
    public var maxEditorWidth: CGFloat
    /// The two columns of the strip need this much.
    public var minStripWidth: CGFloat
    /// The controls of the video with the space above them. Zero for a picture without any.
    public var transportHeight: CGFloat
    public var spacing: CGFloat

    public init(
        containerSize: CGSize, mediaAspectRatio: Double, minEditorWidth: CGFloat, maxEditorWidth: CGFloat = .infinity,
        minStripWidth: CGFloat? = nil, transportHeight: CGFloat = 0, spacing: CGFloat = 16
    ) {
        // Whole steps of the grid, so rounding a part up never goes past the edge.
        self.containerSize = CGSize(width: Self.grid(containerSize.width, .down), height: Self.grid(containerSize.height, .down))
        self.mediaAspectRatio = Self.usable(mediaAspectRatio)
        self.minEditorWidth = minEditorWidth
        self.maxEditorWidth = max(minEditorWidth, maxEditorWidth)
        self.minStripWidth = minStripWidth ?? 2 * minEditorWidth + spacing
        self.transportHeight = transportHeight
        self.spacing = spacing
    }

    /// `editorHeight` answers how tall the editor is at a width when it shows everything.
    public func layout(editorHeight: (Placement, CGFloat) -> CGFloat) -> Layout {
        let trailing = trailing { editorHeight(.trailing, $0) }
        guard let below = below({ editorHeight(.below, $0) }) else { return trailing }
        guard below.fits == trailing.fits else { return below.fits ? below : trailing }
        return below.media.width > trailing.media.width ? below : trailing
    }

    private func trailing(_ need: (CGFloat) -> CGFloat) -> Layout {
        let most = containerSize.height
        var least = minEditorWidth
        // Wider lines are fewer lines.
        while need(least) > most, least + 8 <= maxEditorWidth { least += 8 }
        // A line that never fits scrolls, and takes nothing from the picture for it.
        if need(least) > most { least = minEditorWidth }
        let media = Self.fitted(mediaAspectRatio, in: CGSize(
            width: containerSize.width - least - spacing, height: most - transportHeight
        ))
        let width = Self.grid(min(containerSize.width - media.width - spacing, maxEditorWidth), .down), needed = need(width)
        let height = Self.grid(max(media.height + transportHeight, min(needed, most)), .up)
        return Layout(
            placement: .trailing, media: media, editor: CGSize(width: width, height: height),
            content: CGSize(width: media.width + spacing + width, height: height), fits: needed <= most
        )
    }

    /// Nil when the picture would be too narrow for the two columns below it. A wider strip would leave gaps beside the picture.
    private func below(_ need: (CGFloat) -> CGFloat) -> Layout? {
        var width = containerSize.width
        while width >= minStripWidth {
            let editor = Self.grid(need(width), .up)
            let media = Self.fitted(mediaAspectRatio, in: CGSize(
                width: width, height: containerSize.height - editor - spacing - transportHeight
            ))
            // The strip is as wide as the picture, and a narrower one can need more height, which makes the picture smaller again.
            guard media.width == width else {
                width = media.width
                continue
            }
            let picture = media.height + transportHeight, height = Self.grid(picture + spacing + editor, .up)
            return Layout(
                placement: .below, media: media, editor: CGSize(width: width, height: height - picture - spacing),
                content: CGSize(width: width, height: height), fits: true
            )
        }
        return nil
    }

    /// The whole width is on the 4 pt grid, and the height follows from it, so the shape stays exact.
    static func fitted(_ aspect: Double, in room: CGSize) -> CGSize {
        let width = grid(max(0, min(room.width, room.height * aspect)), .down)
        return CGSize(width: width, height: width / aspect)
    }

    static func grid(_ length: CGFloat, _ rule: FloatingPointRoundingRule) -> CGFloat {
        (length / 4).rounded(rule) * 4
    }

    /// A file that was never probed, or a broken one, counts as 16:9.
    static func usable(_ aspect: Double) -> Double {
        aspect.isFinite && aspect > 0 ? min(max(aspect, 0.25), 4) : 16.0 / 9.0
    }
}
