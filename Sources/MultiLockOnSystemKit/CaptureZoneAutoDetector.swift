import Foundation

/// Crop Zone suggestion from Vision text boxes sampled across one video.
public struct CaptureZoneDetection: Equatable, Sendable {
    /// `nil` when no text recurs in that band.
    public var bottomZone: NormalizedRect?
    public var topZone: NormalizedRect?
    /// Frames that showed text in the recurring row of each band.
    public var bottomFrameCount: Int
    public var topFrameCount: Int
    public var sampledFrameCount: Int

    public init(
        bottomZone: NormalizedRect? = nil,
        topZone: NormalizedRect? = nil,
        bottomFrameCount: Int = 0,
        topFrameCount: Int = 0,
        sampledFrameCount: Int = 0
    ) {
        self.bottomZone = bottomZone
        self.topZone = topZone
        self.bottomFrameCount = bottomFrameCount
        self.topFrameCount = topFrameCount
        self.sampledFrameCount = sampledFrameCount
    }

    public var foundSubtitles: Bool { bottomZone != nil || topZone != nil }

    /// One-line result shown beside the zone controls.
    public var summary: String {
        let total = sampledFrameCount
        return switch (bottomZone != nil, topZone != nil) {
        case (true, true):
            "Detected bottom zone from \(bottomFrameCount)/\(total) frames and top zone from \(topFrameCount)/\(total)"
        case (true, false):
            "Detected bottom zone from \(bottomFrameCount)/\(total) frames"
        case (false, true):
            "Detected top zone from \(topFrameCount)/\(total) frames. Bottom zone unchanged"
        case (false, false):
            "No recurring subtitles found — adjust manually"
        }
    }
}

/// How densely Auto-Detect Zones samples a video.
public enum CaptureZoneScanMode: CaseIterable, Sendable {
    /// One frame every 10 seconds, up to 120 frames. Longer videos space the 120 frames evenly.
    case standard
    /// One frame every second of the whole video.
    case full

    private static let standardMaximum = 120
    /// Short clips still need enough frames to tell a recurring row from a single one.
    private static let minimumCount = 10

    /// Sample times in seconds, each in the middle of an equal share of the video.
    public func sampleTimes(duration: Double) -> [Double] {
        guard duration.isFinite, duration > 0 else { return [] }
        let count = switch self {
        case .standard: min(Self.standardMaximum, max(Self.minimumCount, Int(duration / 10)))
        case .full: max(Self.minimumCount, Int(duration))
        }
        let interval = duration / Double(count)
        return (0..<count).map { (Double($0) + 0.5) * interval }
    }
}

/// Finds the rows where burned-in subtitles recur and sizes Crop Zones around them.
///
/// Dialogue returns to the same row again and again. Scene text appears once, and channel logos sit in a
/// corner, so both are ignored. The result depends only on the input boxes and their times.
public enum CaptureZoneAutoDetector: Sendable {
    /// Text on one row counts as seen again only after this many seconds, so a sign or title card that stays up
    /// for a few seconds counts once no matter how densely the video was sampled.
    private static let sightingSpacing = 10.0
    /// Sightings a row needs, as a share of the most it could have. More samples meet more unrelated scene text.
    private static let recurrenceShare = 0.025
    /// The upper limit keeps the few top lines of a long movie detectable.
    private static let recurrenceLimits = 2...8

    private static let lowerBandStart = 0.60
    private static let upperBandEnd = 0.35
    /// Text that stays within this distance of the left or right edge is a corner logo or clock.
    private static let cornerWidth = 0.28
    private static let textHeight = 0.015...0.16
    private static let minimumTextWidth = 0.02
    /// Distance between the baselines of two subtitle lines, in text heights. Vision boxes are tighter than the
    /// font size, so this is larger than typical line spacing.
    private static let lineSpacing = 1.6
    /// Largest gap between two lines of one subtitle, in text heights.
    private static let maximumLineGap = 1.4

    private enum Band { case lower, upper }

    /// - Parameters:
    ///   - frames: Text boxes of each readable sample, in full-frame coordinates. Keep empty arrays for
    ///     frames without text, and leave out blank frames.
    ///   - times: Time of each sample in seconds, in ascending order. Without it, every frame counts as a
    ///     separate sighting.
    ///   - exclusionMasks: Masked areas whose text is ignored.
    public static func detect(
        frames: [[NormalizedTextBox]], times: [Double]? = nil, exclusionMasks: [NormalizedRect] = []
    ) -> CaptureZoneDetection {
        let rows = frames.map { textRows(in: $0, masks: exclusionMasks) }
        let sightings = Sightings(times: times, frameCount: frames.count)
        let bottom = zone(in: rows, band: .lower, sightings: sightings)
        let top = zone(in: rows, band: .upper, sightings: sightings)
        return CaptureZoneDetection(
            bottomZone: bottom?.rect,
            topZone: top?.rect,
            bottomFrameCount: bottom?.frames ?? 0,
            topFrameCount: top?.frames ?? 0,
            sampledFrameCount: frames.count
        )
    }

    // MARK: - Recurrence

    private struct Sightings {
        private let times: [Double]
        private let spacing: Double
        /// Sightings that make a row recurring.
        let required: Int

        init(times: [Double]?, frameCount: Int) {
            let separate = (0..<frameCount).map(Double.init)
            if let times, times.count == frameCount, let first = times.first, let last = times.last, last > first {
                self.times = times
                // A clip shorter than about 90 seconds has less time between separate lines.
                spacing = min(sightingSpacing, (last - first) / 9) - 1e-6
            } else {
                self.times = separate
                spacing = 1
            }
            let span = (self.times.last ?? 0) - (self.times.first ?? 0)
            let possible = min(frameCount, Int(span / spacing) + 1)
            let share = Int((recurrenceShare * Double(possible)).rounded(.up))
            required = min(max(share, recurrenceLimits.lowerBound), recurrenceLimits.upperBound)
        }

        /// Counts separate sightings. `frames` must be in ascending order and may repeat a frame.
        func count(_ frames: some Sequence<Int>) -> Int {
            var count = 0
            var last = -Double.infinity
            for frame in frames where times[frame] - last >= spacing {
                count += 1
                last = times[frame]
            }
            return count
        }

        /// The outermost value that enough of the recurring text reaches. One noisy frame among hundreds must not
        /// stretch a zone. With few samples, a single frame is enough.
        func outermost(_ values: [(frame: Int, value: Double)], by isFartherOut: (Double, Double) -> Bool) -> Double? {
            let sorted = values.sorted { isFartherOut($0.value, $1.value) }
            var frames: [Int] = []
            for (frame, value) in sorted {
                frames.insert(frame, at: frames.firstIndex { $0 > frame } ?? frames.endIndex)
                if count(frames) >= required - 1 { return value }
            }
            return sorted.last?.value
        }
    }

    // MARK: - Rows

    /// Drops noise and corner marks, then joins the pieces Vision found on one line.
    private static func textRows(in boxes: [NormalizedTextBox], masks: [NormalizedRect]) -> [NormalizedTextBox] {
        let usable = boxes.filter { box in
            guard [box.x, box.y, box.width, box.height].allSatisfy(\.isFinite),
                  textHeight.contains(box.height), box.width >= minimumTextWidth,
                  box.maxX > cornerWidth, box.x < 1 - cornerWidth
            else { return false }
            return !masks.contains {
                $0.x <= midX(box) && midX(box) <= $0.maxX && $0.y <= midY(box) && midY(box) <= $0.maxY
            }
        }
        var rows: [NormalizedTextBox] = []
        for box in usable.sorted(by: { ($0.y, $0.x, $0.width) < ($1.y, $1.x, $1.width) }) {
            if let index = rows.firstIndex(where: { abs(midY($0) - midY(box)) < 0.5 * min($0.height, box.height) }) {
                rows[index] = union(rows[index], box)
            } else {
                rows.append(box)
            }
        }
        return rows
    }

    // MARK: - Zone

    private static func zone(
        in frames: [[NormalizedTextBox]], band: Band, sightings: Sightings
    ) -> (rect: NormalizedRect, frames: Int)? {
        let candidates = frames.enumerated().flatMap { index, rows in
            rows.filter { isInside($0, band) }.map { (frame: index, row: $0) }
        }

        // The row seen most often is the dialogue line. On a tie, take the one nearest the frame edge,
        // which one-line and two-line subtitles have in common.
        var core: [(frame: Int, row: NormalizedTextBox)] = []
        var coreCount = 0
        for seed in candidates.sorted(by: { edgeDistance($0.row, band) < edgeDistance($1.row, band) }) {
            let tolerance = max(0.015, 0.5 * seed.row.height)
            let members = candidates.lazy.filter { abs(midY($0.row) - midY(seed.row)) <= tolerance }
            let count = sightings.count(members.map(\.frame))
            if count > coreCount { (core, coreCount) = (Array(members), count) }
        }
        guard coreCount >= sightings.required else { return nil }
        let coreFrames = Dictionary(grouping: core, by: \.frame)

        // Add the other lines of multi-line subtitles from the same frames.
        var blocks: [(frame: Int, rows: [NormalizedTextBox])] = []
        for (frame, members) in coreFrames.sorted(by: { $0.key < $1.key }) {
            var block = members.map(\.row)
            var others = frames[frame].filter { !block.contains($0) && isNearHalf($0, band) }
            while let index = others.firstIndex(where: { row in block.contains { isNextLine(row, $0) } }) {
                block.append(others.remove(at: index))
            }
            blocks.append((frame, block))
        }
        func edge(
            _ value: (NormalizedTextBox) -> Double, by isFartherOut: @escaping (Double, Double) -> Bool
        ) -> Double? {
            sightings.outermost(blocks.compactMap { block in
                block.rows.map(value).min(by: isFartherOut).map { (block.frame, $0) }
            }, by: isFartherOut)
        }

        let heights = core.map(\.row.height).sorted()
        let lineHeight = heights[heights.count / 2]
        let coreTop = core.map(\.row.y).min() ?? 0
        let coreBottom = core.map(\.row.maxY).max() ?? 1
        var top = min(coreTop, edge(\.y, by: <) ?? coreTop)
        var bottom = max(coreBottom, edge(\.maxY, by: >) ?? coreBottom)
        // Always leave room for a second line, even if every sample had only one.
        switch band {
        case .lower: top = min(top, coreTop - lineSpacing * lineHeight)
        case .upper: bottom = max(bottom, coreBottom + lineSpacing * lineHeight)
        }
        top -= max(0.01, 0.4 * lineHeight)
        // Vision often cuts descenders and outlines, so pad the lower edge as well.
        bottom += max(0.015, 0.5 * lineHeight)

        // Subtitles are centered and the longest line was probably not sampled. Never go narrower than the default zone.
        let reach = edge({ max(0.5 - $0.x, $0.maxX - 0.5) }, by: >) ?? 0
        let halfWidth = min(0.5, max(band == .lower ? 0.42 : 0.33, reach + 0.03))
        top = max(0, top)
        bottom = min(1, bottom)
        return (
            NormalizedRect(x: 0.5 - halfWidth, y: top, width: 2 * halfWidth, height: bottom - top).clamped(),
            coreFrames.count
        )
    }

    private static func isInside(_ row: NormalizedTextBox, _ band: Band) -> Bool {
        band == .lower ? midY(row) >= lowerBandStart : midY(row) <= upperBandEnd
    }

    private static func isNearHalf(_ row: NormalizedTextBox, _ band: Band) -> Bool {
        band == .lower ? midY(row) > 0.5 : midY(row) < 0.5
    }

    private static func edgeDistance(_ row: NormalizedTextBox, _ band: Band) -> Double {
        band == .lower ? 1 - midY(row) : midY(row)
    }

    private static func isNextLine(_ a: NormalizedTextBox, _ b: NormalizedTextBox) -> Bool {
        let gap = max(a.y, b.y) - min(a.maxY, b.maxY)
        return gap <= maximumLineGap * min(a.height, b.height) && a.x < b.maxX && b.x < a.maxX
    }

    private static func midX(_ box: NormalizedTextBox) -> Double { box.x + box.width / 2 }
    private static func midY(_ box: NormalizedTextBox) -> Double { box.y + box.height / 2 }

    private static func union(_ a: NormalizedTextBox, _ b: NormalizedTextBox) -> NormalizedTextBox {
        let x = min(a.x, b.x), y = min(a.y, b.y)
        return NormalizedTextBox(x: x, y: y, width: max(a.maxX, b.maxX) - x, height: max(a.maxY, b.maxY) - y)
    }
}
