import CoreGraphics
import Foundation

/// 18m: where the panes of STT Compare's **Classic** mode are.
///
/// The video is at the top left, the waveform and the editor at the top right, and the list of lines takes the full width below
/// them. Two dividers can be dragged: one between the top and the list, and one between the video and the editor. Both keep
/// their share when the window changes its size, and no pane gets smaller than its minimum. A page too small for the minimums of
/// both sides shares its room between them in that proportion, so nothing overlaps or leaves the page.
///
/// 19c: both shares are the most that the video may take, and its pane is never larger than its picture with the controls right
/// below it. What the picture leaves goes to the editor and the list. In a narrow page, where the top would stay taller than the
/// picture, the waveform moves from above the editor to below the controls and fills that place. A drag of one divider takes the
/// other one along, because the shape of the picture ties the height of its pane to the width.
///
/// 19d: the spectrogram is a part of the waveform's pane, right below the waveform. The pane then gets more height, and the top is
/// taller by the least that the spectrogram needs, so the editor keeps its room.
public struct ClassicWorkspaceLayoutSolver: Equatable, Sendable {
    /// The shares that the dividers were dragged to.
    public struct Splits: Equatable, Sendable {
        /// Of the height, for the video and the editor.
        public var top: Double
        /// Of the width, for the video.
        public var video: Double

        public init(top: Double = Self.defaultTop, video: Double = Self.defaultVideo) {
            (self.top, self.video) = (Self.usable(top, or: Self.defaultTop), Self.usable(video, or: Self.defaultVideo))
        }

        public static let defaultTop = 0.48
        /// More than a usual video needs at that height, so the height decides.
        public static let defaultVideo = 0.6

        private static func usable(_ share: Double, or fallback: Double) -> Double { share > 0 && share < 1 ? share : fallback }
    }

    public enum Divider: Equatable, Sendable {
        /// Between the top and the list. It moves up and down.
        case list
        /// Between the video and the editor. It moves left and right.
        case editor
    }

    public struct Layout: Equatable, Sendable {
        /// The picture with its controls.
        public var video: CGRect
        /// How large the picture is. It is never cut off or distorted.
        public var picture: CGSize
        public var waveform: CGRect
        public var editor: CGRect
        public var list: CGRect
        public var editorDivider: CGRect
        public var listDivider: CGRect

        public var isWaveformBelowVideo: Bool { waveform.minX < editor.minX }
    }

    public static let minTopHeight: CGFloat = 240
    public static let minListHeight: CGFloat = 150
    /// With the editor and the divider, exactly the page of the smallest window beside its sidebar.
    public static let minVideoWidth: CGFloat = 272
    public static let minEditorWidth: CGFloat = 340
    public static let dividerThickness: CGFloat = 8
    /// The waveform above the editor takes a share of the height between these.
    public static let waveformHeights: ClosedRange<CGFloat> = 44...120
    /// The spectrogram below the waveform, and the space between them.
    public static let spectrogramHeights: ClosedRange<CGFloat> = 44...88
    public static let spectrogramGap: CGFloat = 4
    /// Between the controls of the video and the waveform below them.
    public static let waveformGap: CGFloat = 8
    /// Too little to see. The picture then keeps its size instead of giving way to the waveform.
    private static let slack: CGFloat = 8

    public var containerSize: CGSize
    public var splits: Splits
    /// Width divided by height of the video.
    public var aspectRatio: Double
    /// The controls below the picture with the space above them.
    public var controlsHeight: CGFloat
    public var hasSpectrogram: Bool

    public init(
        containerSize: CGSize, aspectRatio: Double = 16 / 9, controlsHeight: CGFloat = 32, splits: Splits = Splits(),
        hasSpectrogram: Bool = false
    ) {
        self.containerSize = CGSize(width: max(0, containerSize.width), height: max(0, containerSize.height))
        self.aspectRatio = FrameLightboxLayoutSolver.usable(aspectRatio)
        self.controlsHeight = controlsHeight
        self.splits = splits
        self.hasSpectrogram = hasSpectrogram
    }

    /// How tall the pane of the waveform may be, with the spectrogram in it.
    private var stripHeights: ClosedRange<CGFloat> {
        guard hasSpectrogram else { return Self.waveformHeights }
        return Self.waveformHeights.lowerBound + Self.spectrogramGap + Self.spectrogramHeights.lowerBound
            ... Self.waveformHeights.upperBound + Self.spectrogramGap + Self.spectrogramHeights.upperBound
    }

    private var minTop: CGFloat {
        Self.minTopHeight + (hasSpectrogram ? Self.spectrogramGap + Self.spectrogramHeights.lowerBound : 0)
    }

    /// How a pane of this height is divided. Both parts are on the grid and show the same time.
    public static func strips(in height: CGFloat) -> (waveform: CGFloat, spectrogram: CGFloat) {
        let room = max(0, height - spectrogramGap)
        let spectrogram = min(spectrogramHeights.upperBound, (room * 0.5 / 4).rounded() * 4)
        return (room - spectrogram, spectrogram)
    }

    public var layout: Layout {
        let width = containerSize.width, height = containerSize.height
        let most = Self.leading(of: height, share: splits.top, least: (minTop, Self.minListHeight))
        let widest = Self.leading(of: width, share: splits.video, least: (Self.minVideoWidth, Self.minEditorWidth))
        let least = min(most, minTop), below = Self.waveformGap + stripHeights.lowerBound
        let whole = picture(in: CGSize(width: widest, height: most)), room = most - pane(whole)

        var picture = whole, top = min(most, max(pane(whole), least)), isBelow = room >= below
        if !isBelow, pane(whole) < least - Self.slack {
            // The editor needs more height than the picture has. The waveform fills the place if the picture gives it a little more.
            let smaller = self.picture(in: CGSize(width: widest, height: most - below))
            if smaller.width >= Self.minVideoWidth { (picture, isBelow) = (smaller, true) }
        }
        let video = CGRect(x: 0, y: 0, width: max(picture.width, min(widest, Self.minVideoWidth)), height: min(most, pane(picture)))
        let left = min(width, video.width + Self.dividerThickness)
        var waveform = CGRect.zero, editor = CGRect(x: left, y: 0, width: width - left, height: 0)
        if isBelow {
            let strip = min(most - video.height - Self.waveformGap, stripHeights.upperBound)
            waveform = CGRect(x: 0, y: video.height + Self.waveformGap, width: video.width, height: strip)
            top = waveform.maxY
            editor.size.height = top
        } else {
            let share = FrameLightboxLayoutSolver.grid(top * (hasSpectrogram ? 0.36 : 0.2), .toNearestOrAwayFromZero), gap = min(top, top < 360 ? 4 : 8)
            let strip = min(max(share, stripHeights.lowerBound), stripHeights.upperBound, top - gap)
            waveform = CGRect(x: left, y: 0, width: width - left, height: strip)
            editor = CGRect(x: left, y: strip + gap, width: width - left, height: top - strip - gap)
        }
        let listTop = min(height, top + Self.dividerThickness)
        return Layout(
            video: video, picture: picture, waveform: waveform, editor: editor,
            list: CGRect(x: 0, y: listTop, width: width, height: height - listTop),
            editorDivider: CGRect(x: video.width, y: 0, width: left - video.width, height: top),
            listDivider: CGRect(x: 0, y: top, width: width, height: listTop - top)
        )
    }

    /// The largest picture with its controls that fits.
    private func picture(in room: CGSize) -> CGSize {
        FrameLightboxLayoutSolver.fitted(aspectRatio, in: CGSize(width: room.width, height: max(0, room.height - controlsHeight)))
    }

    /// The height of a picture with its controls, on the grid.
    private func pane(_ picture: CGSize) -> CGFloat { FrameLightboxLayoutSolver.grid(picture.height + controlsHeight, .up) }

    // MARK: Dragging

    /// The shares after a divider was dragged by `distance` from where this layout has it. It stops at the minimums, so a drag
    /// that went too far starts to come back at once.
    public func splits(moving divider: Divider, by distance: CGFloat) -> Splits {
        let now = layout, below = Self.waveformGap + stripHeights.lowerBound
        var splits = splits
        func moveTop(to top: CGFloat) {
            splits.top = Self.share(of: containerSize.height, leading: top, least: (minTop, Self.minListHeight)) ?? splits.top
        }
        func moveVideo(to width: CGFloat) {
            splits.video = Self.share(of: containerSize.width, leading: width, least: (Self.minVideoWidth, Self.minEditorWidth)) ?? splits.video
        }
        switch divider {
        case .list:
            let top = now.listDivider.minY + distance
            moveTop(to: top)
            // The picture grows with its pane, as far as the editor leaves it room.
            let taken = now.isWaveformBelowVideo ? controlsHeight + Self.waveformGap + stripHeights.upperBound : controlsHeight
            let wanted = FrameLightboxLayoutSolver.grid((top - taken) * aspectRatio, .up)
            if wanted > Self.leading(of: containerSize.width, share: splits.video, least: (Self.minVideoWidth, Self.minEditorWidth)) {
                moveVideo(to: wanted)
            }
        case .editor:
            let room = containerSize.width - Self.dividerThickness - Self.minEditorWidth
            guard room > Self.minVideoWidth else { return splits }
            let width = FrameLightboxLayoutSolver.grid(min(max(now.video.width + distance, Self.minVideoWidth), room), .toNearestOrAwayFromZero)
            moveVideo(to: width)
            let height = pane(CGSize(width: width, height: width / aspectRatio))
            if now.isWaveformBelowVideo {
                moveTop(to: max(now.listDivider.minY, height + below))
            } else {
                moveTop(to: height < minTop - Self.slack ? height + below : height)
            }
        }
        return splits
    }

    /// The shares as they were at first. The picture ties both dividers together, so a double-click on one puts back both.
    public static let usualSplits = Splits()

    /// How large the first of two panes is.
    private static func leading(of length: CGFloat, share: Double, least: (CGFloat, CGFloat)) -> CGFloat {
        let room = max(0, length - dividerThickness)
        guard room > least.0 + least.1 else {
            return min(room, FrameLightboxLayoutSolver.grid(room * least.0 / (least.0 + least.1), .toNearestOrAwayFromZero))
        }
        let wanted = FrameLightboxLayoutSolver.grid(room * share, .toNearestOrAwayFromZero)
        return min(max(wanted, least.0), room - least.1)
    }

    /// Nil when both panes are at their minimum, where a drag changes nothing.
    private static func share(of length: CGFloat, leading: CGFloat, least: (CGFloat, CGFloat)) -> Double? {
        let room = length - dividerThickness
        guard room > least.0 + least.1 else { return nil }
        return min(max(leading, least.0), room - least.1) / room
    }
}

// MARK: - The saved dividers

extension ClassicWorkspaceLayoutSolver.Splits {
    public static let topKey = "sttCompare.classic.topShare"
    public static let videoKey = "sttCompare.classic.videoShare"

    /// A nil store keeps tests, snapshots and the self-test on the default.
    public static func load(from defaults: UserDefaults?) -> Self {
        Self(
            top: defaults?.object(forKey: topKey) as? Double ?? defaultTop,
            video: defaults?.object(forKey: videoKey) as? Double ?? defaultVideo
        )
    }

    public func save(to defaults: UserDefaults?) {
        defaults?.set(top, forKey: Self.topKey)
        defaults?.set(video, forKey: Self.videoKey)
    }
}
