import CoreGraphics
import Foundation

// MARK: - 20n-QA2 / 20n-QA3 The stage at the top of the Karaoke page

/// How the stage of the Karaoke page shares its width: the video has exactly the shape of its picture, so nothing of the stage is a black
/// bar, and the tools beside it take everything that is left. 20n-QA3 adds Classic-style aspect-coupled drag resizing and persistence.
public struct KaraokeStageSolver: Equatable, Sendable {
    public enum Divider: Equatable, Sendable {
        /// Between the video and the tools beside it (left-right drag).
        case side
        /// Below the stage row (up-down drag).
        case height
    }

    public struct Layout: Equatable, Sendable {
        public var video: CGRect
        public var tools: CGRect
        public var videoDivider: CGRect
        public var size: CGSize

        public var isSideBySide: Bool { tools.minY == 0 }

        public init(video: CGRect, tools: CGRect, videoDivider: CGRect = .zero, size: CGSize) {
            (self.video, self.tools, self.videoDivider, self.size) = (video, tools, videoDivider, size)
        }
    }

    public static let defaultVideoHeight: CGFloat = 288
    public static let minVideoHeight: CGFloat = 160
    public static let maxVideoHeight: CGFloat = 540
    public static let bottomDividerThickness: CGFloat = ClassicWorkspaceLayoutSolver.dividerThickness
    public static let videoHeightStorageKey = "karaoke.stage.videoHeight"

    /// Width divided by height, as the video is shown. Nil without a video: its place is then as small as the tools allow.
    public var aspectRatio: Double?
    public var maxVideoHeight: CGFloat
    /// Of the row while there is no video.
    public var emptyHeight: CGFloat
    public var minToolsWidth: CGFloat
    /// The tools are below a video that would be narrower than this beside them.
    public var minVideoWidth: CGFloat
    /// Of the tools below the video.
    public var toolsHeight: CGFloat
    public var spacing: CGFloat

    public init(
        aspectRatio: Double?, maxVideoHeight: CGFloat, emptyHeight: CGFloat, minToolsWidth: CGFloat, minVideoWidth: CGFloat = 160, toolsHeight: CGFloat = 200, spacing: CGFloat = 12
    ) {
        self.aspectRatio = aspectRatio.flatMap { $0.isFinite && $0 > 0 ? min(max($0, 0.25), 4) : nil }
        (self.maxVideoHeight, self.emptyHeight, self.minToolsWidth) = (maxVideoHeight, emptyHeight, minToolsWidth)
        (self.minVideoWidth, self.toolsHeight, self.spacing) = (minVideoWidth, toolsHeight, spacing)
    }

    /// Clamps a user-chosen video height to sensible bounds and snaps it onto the 4 pt layout grid.
    public static func clampedVideoHeight(_ height: CGFloat, maxHeight: CGFloat = Self.maxVideoHeight) -> CGFloat {
        guard height.isFinite else { return defaultVideoHeight }
        let upper = max(minVideoHeight, min(Self.maxVideoHeight, maxHeight))
        let clamped = min(max(height, minVideoHeight), upper)
        return max(minVideoHeight, min(upper, (clamped / 4).rounded() * 4))
    }

    /// Computes the new aspect-coupled video height after dragging either stage divider by `distance` points
    /// from the layout represented by `self` (mirroring Classic Mode's coupled divider behavior).
    public func resizedHeight(
        moving divider: Divider,
        by distance: CGFloat,
        in containerWidth: CGFloat,
        maxHeight: CGFloat = Self.maxVideoHeight
    ) -> CGFloat {
        let width = max(1, containerWidth)
        let current = layout(width: width)
        let upper = max(Self.minVideoHeight, min(Self.maxVideoHeight, maxHeight))

        switch divider {
        case .height:
            let wanted = current.video.height + distance
            if let aspectRatio, current.isSideBySide {
                let beside = max(minVideoWidth, width - minToolsWidth - spacing)
                let sideCap = max(Self.minVideoHeight, min(upper, beside / aspectRatio))
                return Self.clampedVideoHeight(min(wanted, sideCap), maxHeight: upper)
            }
            return Self.clampedVideoHeight(wanted, maxHeight: upper)
        case .side:
            guard current.isSideBySide else {
                return Self.clampedVideoHeight(maxVideoHeight, maxHeight: upper)
            }
            let maxVideoWidth = max(minVideoWidth, width - minToolsWidth - spacing)
            let wantedWidth = min(max(current.video.width + distance, minVideoWidth), maxVideoWidth)
            if let aspectRatio {
                return Self.clampedVideoHeight(wantedWidth / aspectRatio, maxHeight: upper)
            }
            return Self.clampedVideoHeight(current.video.height + distance / (16.0 / 9.0), maxHeight: upper)
        }
    }

    public static func loadVideoHeight(from defaults: UserDefaults?) -> CGFloat {
        guard let raw = defaults?.object(forKey: videoHeightStorageKey) as? Double else { return defaultVideoHeight }
        return clampedVideoHeight(CGFloat(raw))
    }

    public static func saveVideoHeight(_ height: CGFloat, to defaults: UserDefaults?) {
        defaults?.set(Double(clampedVideoHeight(height)), forKey: videoHeightStorageKey)
    }

    public func layout(width: CGFloat) -> Layout {
        let width = max(1, width), beside = width - minToolsWidth - spacing
        guard let aspectRatio else {
            guard beside >= minVideoWidth else { return stacked(CGSize(width: width, height: emptyHeight), width) }
            // The place of the video takes what a button and a line of text need, and the design preview gets the rest.
            let video = CGSize(width: min(beside, (minToolsWidth / 4).rounded(.down) * 4), height: emptyHeight)
            return trailing(video, width)
        }
        let fitting = min(maxVideoHeight * aspectRatio, beside)
        // A portrait video is narrow because of its shape, and still has the tools beside it.
        guard beside >= min(minVideoWidth, maxVideoHeight * aspectRatio) else { return stacked(Self.picture(within: width, maxVideoHeight, aspectRatio), width) }
        return trailing(Self.picture(within: fitting, maxVideoHeight, aspectRatio), width)
    }

    private func trailing(_ video: CGSize, _ width: CGFloat) -> Layout {
        let x = video.width + spacing
        return Layout(
            video: CGRect(origin: .zero, size: video),
            tools: CGRect(x: x, y: 0, width: width - x, height: video.height),
            videoDivider: CGRect(x: video.width, y: 0, width: spacing, height: video.height),
            size: CGSize(width: width, height: video.height)
        )
    }

    private func stacked(_ video: CGSize, _ width: CGFloat) -> Layout {
        let y = video.height + spacing
        return Layout(
            video: CGRect(origin: .zero, size: video),
            tools: CGRect(x: 0, y: y, width: width, height: toolsHeight),
            videoDivider: .zero,
            size: CGSize(width: width, height: y + toolsHeight)
        )
    }

    /// The largest picture of this shape whose edges are on whole pixels of a Retina display, so the player adds no bar to round it off.
    /// Among the widths close to the largest one it takes the one that needs the least rounding.
    static func picture(within width: CGFloat, _ height: CGFloat, _ aspectRatio: Double) -> CGSize {
        let widest = max(4, (min(width, height * aspectRatio) / 4).rounded(.down) * 4)
        var best = CGSize(width: widest, height: 1), least = CGFloat.infinity
        for step in 0..<16 {
            let width = widest - CGFloat(step) * 4
            guard width >= 4 else { break }
            let exact = width / aspectRatio, rounded = max(1, (exact * 2).rounded() / 2), error = abs(exact - rounded)
            if error < least - 0.001 { (best, least) = (CGSize(width: width, height: rounded), error) }
            if error < 0.005 { break }
        }
        return best
    }
}
