import CoreGraphics

// MARK: - 20n-QA2 The stage at the top of the Karaoke page

/// How the stage of the Karaoke page shares its width: the video has exactly the shape of its picture, so nothing of the stage is a black
/// bar, and the tools beside it take everything that is left.
public struct KaraokeStageSolver: Equatable, Sendable {
    public struct Layout: Equatable, Sendable {
        public var video: CGRect
        public var tools: CGRect
        public var size: CGSize
    }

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
            video: CGRect(origin: .zero, size: video), tools: CGRect(x: x, y: 0, width: width - x, height: video.height), size: CGSize(width: width, height: video.height)
        )
    }

    private func stacked(_ video: CGSize, _ width: CGFloat) -> Layout {
        let y = video.height + spacing
        return Layout(
            video: CGRect(origin: .zero, size: video), tools: CGRect(x: 0, y: y, width: width, height: toolsHeight), size: CGSize(width: width, height: y + toolsHeight)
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
