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
    /// One frame every second of the whole video.
    case standard
    /// One frame every 10 seconds, for a quick look or a slow network drive.
    case light
    /// Every frame.
    case deep

    /// Short clips still need enough frames to tell a recurring row from a single one.
    private static let minimumCount = 10

    /// Dense samples share keyframes, so decoding from start to end is faster than seeking to each one.
    public var decodesSequentially: Bool { self != .light }

    /// Sample times in seconds, each in the middle of an equal share of the video. In a Deep Scan every share is
    /// one frame.
    public func sampleTimes(duration: Double, frameRate: Double) -> [Double] {
        guard duration.isFinite, duration > 0 else { return [] }
        let count = switch self {
        case .standard: duration
        case .light: duration / 10
        case .deep: (duration * FFmpegFrameCommand.sanitizedFPS(frameRate)).rounded()
        }
        let interval = duration / Double(max(Self.minimumCount, Int(count)))
        return (0..<max(Self.minimumCount, Int(count))).map { (Double($0) + 0.5) * interval }
    }
}

/// Finds the rows where burned-in subtitles recur and sizes Crop Zones around them.
///
/// Dialogue returns to the same row again and again. Scene text appears once, channel logos sit in a corner, and
/// production credits stand beside the center or run in long stacks, so none of them shape a zone. The result
/// depends only on the input boxes and their times.
public enum CaptureZoneAutoDetector: Sendable {
    /// Text on one row counts as seen again only after this many seconds, so a sign or title card that stays up
    /// for a few seconds counts once no matter how densely the video was sampled.
    private static let sightingSpacing = 10.0
    /// Sightings a row needs, as a share of the most it could have. More samples meet more unrelated scene text.
    private static let recurrenceShare = 0.025
    /// The upper limit keeps the few top lines of a long movie detectable.
    private static let recurrenceLimits = 2...8

    /// Subtitles keep to the outer parts of the frame. Opening and ending credits fill the middle.
    private static let lowerBandStart = 0.65
    private static let upperBandEnd = 0.25
    /// Text that stays within this distance of the left or right edge is a corner logo or clock.
    private static let cornerWidth = 0.28
    private static let textHeight = 0.015...0.16
    private static let minimumTextWidth = 0.02
    /// Vision splits a line at wide word gaps. Pieces farther apart than this are separate texts.
    private static let maximumWordGap = 0.1
    /// A line this long is a subtitle wherever it starts, such as a lyric set from the left edge.
    private static let longLineWidth = 0.45
    /// Every zone reaches this far from the center, because the longest line of an episode is easy to miss.
    private static let minimumHalfWidth = 0.47
    /// Distance between the baselines of two subtitle lines, in text heights. Vision boxes are tighter than the
    /// font size, so this is larger than typical line spacing.
    private static let lineSpacing = 1.6
    /// Largest gap between two lines of one subtitle, in text heights.
    private static let maximumLineGap = 1.4
    private static let maximumLines = 3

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

    /// Drops noise, corner marks and vertical text, then joins the pieces Vision found on one line.
    private static func textRows(in boxes: [NormalizedTextBox], masks: [NormalizedRect]) -> [NormalizedTextBox] {
        let usable = boxes.filter { box in
            guard [box.x, box.y, box.width, box.height].allSatisfy(\.isFinite),
                  textHeight.contains(box.height), box.width >= minimumTextWidth, box.height <= 2 * box.width,
                  box.maxX > cornerWidth, box.x < 1 - cornerWidth
            else { return false }
            return !masks.contains {
                $0.x <= midX(box) && midX(box) <= $0.maxX && $0.y <= midY(box) && midY(box) <= $0.maxY
            }
        }
        var rows: [NormalizedTextBox] = []
        // From left to right, each piece meets the end of its line.
        for box in usable.sorted(by: { ($0.x, $0.y, $0.width) < ($1.x, $1.y, $1.width) }) {
            if let index = rows.firstIndex(where: {
                abs(midY($0) - midY(box)) < 0.5 * min($0.height, box.height) && box.x - $0.maxX <= maximumWordGap
            }) {
                rows[index] = union(rows[index], box)
            } else {
                rows.append(box)
            }
        }
        return rows
    }

    /// True for a centered or long line. Most credits and signs are neither.
    private static func isSubtitleLike(_ row: NormalizedTextBox) -> Bool {
        row.width >= longLineWidth || abs(midX(row) - 0.5) <= max(0.05, 0.15 * row.width)
    }

    // MARK: - Zone

    private static func zone(
        in frames: [[NormalizedTextBox]], band: Band, sightings: Sightings
    ) -> (rect: NormalizedRect, frames: Int)? {
        let candidates = frames.enumerated().flatMap { index, rows in
            rows.filter { isInside($0, band) }.map { (frame: index, row: $0) }
        }

        guard let core = coreRow(candidates, band: band, sightings: sightings) else { return nil }
        let coreFrames = Dictionary(grouping: core, by: \.frame)

        // Add the other lines of multi-line subtitles from the same frames.
        var blocks: [(frame: Int, rows: [NormalizedTextBox])] = []
        for (frame, members) in coreFrames.sorted(by: { $0.key < $1.key }) {
            var block = members.map(\.row)
            let center = midY(block[0]), limit = block.count + maximumLines - 1
            var others = frames[frame]
                .filter { !block.contains($0) && isSubtitleLike($0) && isNear($0, band) }
                .sorted { (abs(midY($0) - center), $0.y) < (abs(midY($1) - center), $1.y) }
            while block.count < limit, let index = others.firstIndex(where: { row in block.contains { isNextLine(row, $0) } }) {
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

        // A clipped line loses text, so one long dialogue line is enough to widen the zone.
        func reach(_ row: NormalizedTextBox) -> Double { max(0.5 - row.x, row.maxX - 0.5) }
        let longest = core.map(\.row).filter(isSubtitleLike).map(reach).max() ?? 0
        let halfWidth = min(0.5, max(minimumHalfWidth, max(longest, edge(reach, by: >) ?? 0) + 0.03))
        top = max(0, top)
        bottom = min(1, bottom)
        return (
            NormalizedRect(x: 0.5 - halfWidth, y: top, width: 2 * halfWidth, height: bottom - top).clamped(),
            coreFrames.count
        )
    }

    /// The row that recurs most among centered or long lines. Credits may recur as often as a lyric, so a row nearer
    /// the frame edge wins with half of the sightings. One-line and two-line subtitles have that row in common.
    private static func coreRow(
        _ candidates: [(frame: Int, row: NormalizedTextBox)], band: Band, sightings: Sightings
    ) -> [(frame: Int, row: NormalizedTextBox)]? {
        func members(_ seed: NormalizedTextBox) -> [(frame: Int, row: NormalizedTextBox)] {
            candidates.filter { isSameRow($0.row, seed) }
        }
        // Boxes of one row differ by a pixel or two, so one seed per 1/500 of the frame height stands for all of them.
        var known = Set<Int>()
        let seeds = candidates.map(\.row)
            .sorted { (edgeDistance($0, band), $0.height) < (edgeDistance($1, band), $1.height) }
            .filter { known.insert(Int(midY($0) * 500) * 1_000 + Int($0.height * 500)).inserted }
        let scores = seeds.map { seed in
            let row = members(seed)
            let seen = sightings.count(row.map(\.frame))
            let clear = sightings.count(row.lazy.filter { isSubtitleLike($0.row) }.map(\.frame))
            return seen >= sightings.required && 2 * clear >= sightings.required ? seen + clear : 0
        }
        guard let best = scores.max(), best > 0, let outer = scores.firstIndex(where: { 2 * $0 >= best }) else { return nil }
        // The outermost box may be a stray one at the fringe of the row.
        let near = seeds.indices.filter { isSameRow(seeds[$0], seeds[outer]) }
        return near.max { (scores[$0], $1) < (scores[$1], $0) }.map { members(seeds[$0]) }
    }

    private static func isSameRow(_ row: NormalizedTextBox, _ seed: NormalizedTextBox) -> Bool {
        abs(midY(row) - midY(seed)) <= max(0.015, 0.5 * seed.height)
    }

    private static func isInside(_ row: NormalizedTextBox, _ band: Band) -> Bool {
        band == .lower ? midY(row) >= lowerBandStart : midY(row) <= upperBandEnd
    }

    /// Other lines of a subtitle may reach a little farther in than its main row.
    private static func isNear(_ row: NormalizedTextBox, _ band: Band) -> Bool {
        band == .lower ? midY(row) >= lowerBandStart - 0.05 : midY(row) <= upperBandEnd + 0.05
    }

    private static func edgeDistance(_ row: NormalizedTextBox, _ band: Band) -> Double {
        band == .lower ? 1 - midY(row) : midY(row)
    }

    private static func isNextLine(_ a: NormalizedTextBox, _ b: NormalizedTextBox) -> Bool {
        let gap = max(a.y, b.y) - min(a.maxY, b.maxY)
        let small = min(a.height, b.height), large = max(a.height, b.height)
        return gap <= maximumLineGap * small && large <= 1.7 * small && a.x < b.maxX && b.x < a.maxX
    }

    private static func midX(_ box: NormalizedTextBox) -> Double { box.x + box.width / 2 }
    private static func midY(_ box: NormalizedTextBox) -> Double { box.y + box.height / 2 }

    private static func union(_ a: NormalizedTextBox, _ b: NormalizedTextBox) -> NormalizedTextBox {
        let x = min(a.x, b.x), y = min(a.y, b.y)
        return NormalizedTextBox(x: x, y: y, width: max(a.maxX, b.maxX) - x, height: max(a.maxY, b.maxY) - y)
    }
}
