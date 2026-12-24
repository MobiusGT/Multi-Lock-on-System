import CoreGraphics
import Foundation

/// 18m: where the panes of STT Compare's **Classic** mode are.
///
/// The video is at the top left, the waveform and the editor at the top right, and the list of lines takes the full width below
/// them. Two dividers can be dragged: one between the top and the list, and one between the video and the editor. Both keep
/// their share when the window changes its size, and no pane gets smaller than its minimum. A page too small for the minimums of
/// both sides shares its room between them in that proportion, so nothing overlaps or leaves the page.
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

        public static let defaultTop = 0.53
        public static let defaultVideo = 0.48

        private static func usable(_ share: Double, or fallback: Double) -> Double { share > 0 && share < 1 ? share : fallback }
    }

    public enum Divider: Equatable, Sendable {
        /// Between the top and the list. It moves up and down.
        case list
        /// Between the video and the editor. It moves left and right.
        case editor
    }

    public struct Layout: Equatable, Sendable {
        public var video: CGRect
        public var editor: CGRect
        public var list: CGRect
        public var editorDivider: CGRect
        public var listDivider: CGRect
    }

    public static let minTopHeight: CGFloat = 240
    public static let minListHeight: CGFloat = 150
    /// With the editor and the divider, exactly the page of the smallest window beside its sidebar.
    public static let minVideoWidth: CGFloat = 272
    public static let minEditorWidth: CGFloat = 340
    public static let dividerThickness: CGFloat = 8

    public var containerSize: CGSize
    public var splits: Splits

    public init(containerSize: CGSize, splits: Splits = Splits()) {
        self.containerSize = CGSize(width: max(0, containerSize.width), height: max(0, containerSize.height))
        self.splits = splits
    }

    public var layout: Layout {
        let thickness = Self.dividerThickness, width = containerSize.width, height = containerSize.height
        let top = Self.leading(of: height, share: splits.top, least: (Self.minTopHeight, Self.minListHeight))
        let video = Self.leading(of: width, share: splits.video, least: (Self.minVideoWidth, Self.minEditorWidth))
        let listTop = min(height, top + thickness), editorLeft = min(width, video + thickness)
        return Layout(
            video: CGRect(x: 0, y: 0, width: video, height: top),
            editor: CGRect(x: editorLeft, y: 0, width: width - editorLeft, height: top),
            list: CGRect(x: 0, y: listTop, width: width, height: height - listTop),
            editorDivider: CGRect(x: video, y: 0, width: editorLeft - video, height: top),
            listDivider: CGRect(x: 0, y: top, width: width, height: listTop - top)
        )
    }

    /// The largest picture of a shape that fits above the controls of the video pane. It is never cut off or distorted.
    public func picture(aspectRatio: Double, controlsHeight: CGFloat) -> CGSize {
        let pane = layout.video
        return FrameLightboxLayoutSolver.fitted(
            FrameLightboxLayoutSolver.usable(aspectRatio), in: CGSize(width: pane.width, height: max(0, pane.height - controlsHeight))
        )
    }

    // MARK: Dragging

    /// The shares after a divider was dragged by `distance` from where this layout has it. It stops at the minimums, so a drag
    /// that went too far starts to come back at once.
    public func splits(moving divider: Divider, by distance: CGFloat) -> Splits {
        var splits = splits
        switch divider {
        case .list:
            splits.top = Self.share(
                of: containerSize.height, leading: layout.video.height + distance, least: (Self.minTopHeight, Self.minListHeight)
            ) ?? splits.top
        case .editor:
            splits.video = Self.share(
                of: containerSize.width, leading: layout.video.width + distance, least: (Self.minVideoWidth, Self.minEditorWidth)
            ) ?? splits.video
        }
        return splits
    }

    /// The shares with one divider back where it was at first.
    public func splits(resetting divider: Divider) -> Splits {
        var splits = splits
        switch divider {
        case .list: splits.top = Splits.defaultTop
        case .editor: splits.video = Splits.defaultVideo
        }
        return splits
    }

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
