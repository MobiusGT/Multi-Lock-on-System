import CoreGraphics

/// 18c: places the editor of a line below or to the right of its picture, whichever leaves the picture larger.
///
/// The picture always has the exact shape of its video, so nothing pads it with black bars. Bars that are part of the
/// video stay. `layout.content` is only as large as the two need, so a sheet of that size has no empty margins either.
public struct FrameLightboxLayoutSolver: Equatable, Sendable {
    public enum Placement: Equatable, Sendable {
        /// The editor is below the picture.
        case below
        /// The editor is to the right of the picture.
        case trailing
    }

    public struct Layout: Equatable, Sendable {
        public var placement: Placement
        public var media: CGSize
        public var editor: CGSize
        /// Both of them with the space between them.
        public var content: CGSize
    }

    /// The most room there is.
    public var containerSize: CGSize
    /// Width divided by height, as the video is shown.
    public var mediaAspectRatio: Double
    public var minEditorHeight: CGFloat
    public var minEditorWidth: CGFloat
    /// An editor beside the picture stays readable up to this width.
    public var maxEditorWidth: CGFloat
    public var spacing: CGFloat

    public init(
        containerSize: CGSize, mediaAspectRatio: Double, minEditorHeight: CGFloat, minEditorWidth: CGFloat,
        maxEditorWidth: CGFloat = .infinity, spacing: CGFloat = 16
    ) {
        // Whole steps of the grid, so rounding a part up never goes past the edge.
        self.containerSize = CGSize(width: Self.grid(containerSize.width, .down), height: Self.grid(containerSize.height, .down))
        self.mediaAspectRatio = Self.usable(mediaAspectRatio)
        self.minEditorHeight = minEditorHeight
        self.minEditorWidth = minEditorWidth
        self.maxEditorWidth = max(minEditorWidth, maxEditorWidth)
        self.spacing = spacing
    }

    public var placement: Placement {
        mediaSize(.below).width > mediaSize(.trailing).width ? .below : .trailing
    }

    /// The largest picture that leaves the editor its smallest size.
    public func mediaSize(_ placement: Placement) -> CGSize {
        let room = switch placement {
        case .below: CGSize(width: containerSize.width, height: containerSize.height - minEditorHeight - spacing)
        case .trailing: CGSize(width: containerSize.width - minEditorWidth - spacing, height: containerSize.height)
        }
        return Self.fitted(mediaAspectRatio, in: room)
    }

    public var layout: Layout {
        let placement = placement, media = mediaSize(placement), editor: CGSize, content: CGSize
        switch placement {
        case .below:
            // The media never gets wider than the room, so a narrow one leaves the editor its own smallest width.
            let width = max(media.width, min(minEditorWidth, containerSize.width))
            let height = Self.grid(min(containerSize.height, media.height + spacing + minEditorHeight), .up)
            editor = CGSize(width: width, height: height - media.height - spacing)
            content = CGSize(width: width, height: height)
        case .trailing:
            let width = Self.grid(min(containerSize.width - media.width - spacing, maxEditorWidth), .down)
            let height = Self.grid(max(media.height, min(minEditorHeight, containerSize.height)), .up)
            editor = CGSize(width: width, height: height)
            content = CGSize(width: media.width + spacing + width, height: height)
        }
        return Layout(placement: placement, media: media, editor: editor, content: content)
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
