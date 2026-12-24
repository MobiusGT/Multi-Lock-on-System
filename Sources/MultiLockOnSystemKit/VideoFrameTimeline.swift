import Foundation

/// 18o: a frame rate as a fraction, so that frame 34,000 of a 23.976 video is still at the exact time.
public struct FrameRate: Equatable, Hashable, Sendable {
    public let numerator: Int
    public let denominator: Int

    public init(_ numerator: Int, _ denominator: Int = 1) {
        self.numerator = max(1, numerator)
        self.denominator = max(1, denominator)
    }

    public static let film = FrameRate(24_000, 1_001)
    static let common = [
        film, FrameRate(24), FrameRate(25), FrameRate(30_000, 1_001), FrameRate(30), FrameRate(48_000, 1_001), FrameRate(48),
        FrameRate(50), FrameRate(60_000, 1_001), FrameRate(60), FrameRate(120_000, 1_001), FrameRate(120),
    ]

    /// The exact rate behind a rounded one such as 23.976 or 29.97. Without a usable number it is 23.976, the rate of most anime.
    public init(nominal fps: Double) {
        guard fps.isFinite, fps >= 1, fps <= 1_000 else { self = .film; return }
        // 24 and 23.976 are 0.1 % apart, so half of that tells them apart.
        let nearest = Self.common.min { abs($0.fps - fps) < abs($1.fps - fps) } ?? .film
        self = abs(nearest.fps - fps) / fps < 0.000_5 ? nearest : FrameRate(Int((fps * 1_000).rounded()), 1_000)
    }

    public var fps: Double { Double(numerator) / Double(denominator) }

    /// `23.976`, `29.97` or `25`.
    public var label: String {
        var text = String(format: "%.3f", fps)
        while text.hasSuffix("0") { text.removeLast() }
        return text.hasSuffix(".") ? String(text.dropLast()) : text
    }
}

/// 18o: the frames a line is on screen, the first and the last one included. `100 → 100` is one whole frame.
public struct FrameRange: Equatable, Hashable, Sendable {
    public var start: Int
    public var end: Int

    /// A range has at least one frame.
    public init(start: Int, end: Int) {
        self.start = max(0, start)
        self.end = max(self.start, end)
    }

    public var count: Int { end - start + 1 }

    /// `F 2001`
    public static func label(_ frame: Int) -> String { "F \(frame)" }
    /// `64f`
    public var countLabel: String { "\(count)f" }
    /// `F 2001 → 2064 · 64f`
    public var label: String { labels[0] }

    /// The label and what is left of it in ever less room, down to the start alone.
    public var labels: [String] {
        let range = "\(start) → \(end)"
        return ["F \(range) · \(countLabel)", "F \(range)", range, Self.label(start)]
    }
    /// The same for VoiceOver.
    public var spokenLabel: String { "Frame \(start) to \(end), \(count == 1 ? "1 frame" : "\(count) frames")" }
}

/// 18o: marks a line whose times were set on frames, with the centiseconds `.ass` needs to show it on exactly these frames.
///
/// Each edge remembers the time it belongs to. Once anything else moves that edge, its mark no longer counts and the exporter
/// rounds it as it does for every other line.
public struct FrameTiming: Codable, Equatable, Hashable, Sendable {
    public struct Edge: Codable, Equatable, Hashable, Sendable {
        public var ms: Int
        public var centiseconds: Int

        public init(ms: Int, centiseconds: Int) {
            self.ms = ms
            self.centiseconds = centiseconds
        }
    }

    public var start: Edge?
    public var end: Edge?

    public init(start: Edge?, end: Edge?) {
        self.start = start
        self.end = end
    }

    /// `83417:8340|86086:8607`. A missing edge is empty, and a mark without edges is an empty string.
    public init?(rawValue: String) {
        func edge(_ text: Substring) -> Edge? {
            let parts = text.split(separator: ":").compactMap { Int($0) }
            return parts.count == 2 ? Edge(ms: parts[0], centiseconds: parts[1]) : nil
        }
        let parts = rawValue.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        self.init(start: edge(parts[0]), end: edge(parts[1]))
        if start == nil, end == nil { return nil }
    }

    public var rawValue: String {
        guard start != nil || end != nil else { return "" }
        return [start, end].map { $0.map { "\($0.ms):\($0.centiseconds)" } ?? "" }.joined(separator: "|")
    }

    /// The time `.ass` gets for the start of a line at `ms`, or nil when its start is not on a frame any more.
    func assStartMs(at ms: Int) -> Int? { start.flatMap { $0.ms == ms ? $0.centiseconds * 10 : nil } }
    func assEndMs(at ms: Int) -> Int? { end.flatMap { $0.ms == ms ? $0.centiseconds * 10 : nil } }
}

/// 18o: when each frame of a video starts and ends.
///
/// The exact kind has the time of every frame from the file, so it is right for a variable frame rate too. The other kind counts
/// with a constant rate. It is there at once, and also when the video is offline. Time 0 is the start of the file, as it is for
/// cues, ffmpeg and mpv, and the first frame is frame 0.
public struct VideoFrameTimeline: Equatable, Sendable {
    private enum Backing: Equatable, Sendable {
        case table([Double], end: Double)
        case constant(frameCount: Int?)
    }

    private let backing: Backing
    /// The rate of the video, or its most common one when the rate varies.
    public let rate: FrameRate
    public let isVariable: Bool
    /// The player counts from the first frame of the video, not from the start of the file. This is where that frame is.
    public let playerOffset: Double

    /// Cue times are whole milliseconds, so they can be half a millisecond away from their frame. A bit more keeps
    /// floating-point errors out.
    public static let tolerance = 0.000_6

    // MARK: Making one

    /// Counts with a constant rate. `duration` gives the number of frames, if it is known.
    public init(rate: FrameRate = .film, duration: Double? = nil) {
        self.rate = rate
        isVariable = false
        playerOffset = 0
        let count = duration.flatMap { $0.isFinite && $0 > 0 ? Int(($0 * rate.fps - 0.01).rounded(.up)) : nil }
        backing = .constant(frameCount: count.map { max(1, $0) })
    }

    /// The times of all frames in ascending order. Nil without frames, or when they are not in order.
    public init?(frameStartTimes times: [Double], lastFrameEndTime: Double? = nil, playerOffset: Double? = nil) {
        guard let first = times.first, let last = times.last, times.allSatisfy(\.isFinite) else { return nil }
        let steps = zip(times.dropFirst(), times).map { $0 - $1 }
        guard steps.allSatisfy({ $0 > 0 }) else { return nil }
        let median = steps.isEmpty ? 1 / FrameRate.film.fps : steps.sorted()[steps.count / 2]
        // Matroska rounds to whole milliseconds, so the steps of a constant rate differ by one.
        let usual = steps.filter { abs($0 - median) <= 0.002 }
        isVariable = usual.count < steps.count
        let step = usual.isEmpty ? median : usual.reduce(0, +) / Double(usual.count)
        rate = FrameRate(nominal: 1 / step)
        self.playerOffset = playerOffset ?? first
        backing = .table(times, end: lastFrameEndTime.flatMap { $0 > last ? $0 : nil } ?? last + step)
    }

    // MARK: Facts

    /// Whether the times come from the file and not from a rate.
    public var isExact: Bool { if case .table = backing { true } else { false } }

    /// The number of frames, unless nothing about the length of the video is known.
    public var frameCount: Int? {
        switch backing {
        case .table(let times, _): times.count
        case .constant(let count): count
        }
    }

    /// The end of the last frame, for a video with exact times.
    public var endTime: Double? { if case .table(_, let end) = backing { end } else { nil } }

    /// The last frame there is. A constant rate can go on, since its length is only an estimate.
    private var lastFrame: Int { if case .table(let times, _) = backing { times.count - 1 } else { .max / 1_000_000 } }

    /// `23.976 VFR`
    public var label: String { "\(rate.label) \(isVariable ? "VFR" : "CFR")" }

    public func clamp(_ frame: Int) -> Int { min(lastFrame, max(0, frame)) }

    // MARK: Frames and times

    public func startTime(ofFrame frame: Int) -> Double {
        let frame = clamp(frame)
        return switch backing {
        case .table(let times, _): times[frame]
        case .constant: Double(frame) * Double(rate.denominator) / Double(rate.numerator)
        }
    }

    /// The start of the next frame, so that two lines on frames next to each other meet without a gap.
    public func endTime(ofFrame frame: Int) -> Double {
        let frame = clamp(frame)
        if case .table(let times, let end) = backing, frame == times.count - 1 { return end }
        return startTime(ofFrame: frame + 1)
    }

    public func startMs(ofFrame frame: Int) -> Int { Int((startTime(ofFrame: frame) * 1_000).rounded()) }
    public func endMs(ofFrame frame: Int) -> Int { Int((endTime(ofFrame: frame) * 1_000).rounded()) }

    /// The frame on screen at a time: the last one that has started. The first frame also covers everything before it.
    public func frameIndex(at time: Double, tolerance: Double = Self.tolerance) -> Int {
        guard time.isFinite else { return 0 }
        let time = time + tolerance
        switch backing {
        case .table(let times, _):
            var low = 0, high = times.count
            while low < high {
                let middle = (low + high) / 2
                if times[middle] <= time { low = middle + 1 } else { high = middle }
            }
            return max(0, low - 1)
        case .constant:
            var frame = clamp(Int(min(Double(lastFrame), max(0, time * rate.fps))))
            // The division can be off by one next to a boundary.
            while startTime(ofFrame: frame + 1) <= time { frame += 1 }
            while frame > 0, startTime(ofFrame: frame) > time { frame -= 1 }
            return frame
        }
    }

    public func frameIndex(atMs ms: Int) -> Int { frameIndex(at: Double(ms) / 1_000) }

    // MARK: Snapping

    /// The first frame that starts at or after a time. Rounding up never shows a line before its scene.
    public func snapStart(_ time: Double) -> Int {
        let frame = frameIndex(at: time)
        return startTime(ofFrame: frame) >= time - Self.tolerance ? frame : clamp(frame + 1)
    }

    /// The last frame that ends at or before a time. Rounding down never leaves a line on the next scene.
    public func snapEnd(_ time: Double) -> Int {
        let frame = frameIndex(at: time)
        return endTime(ofFrame: frame) <= time + Self.tolerance ? frame : max(0, frame - 1)
    }

    /// The whole frames inside a time range. A range shorter than a frame gets the first one.
    public func snapRange(startTime: Double, endTime: Double) -> FrameRange {
        FrameRange(start: snapStart(startTime), end: snapEnd(endTime))
    }

    public func snapRange(startMs: Int, endMs: Int) -> FrameRange {
        snapRange(startTime: Double(startMs) / 1_000, endTime: Double(endMs) / 1_000)
    }

    /// The frame whose start is closest to a time, for a dragged start.
    public func nearestStart(toMs ms: Int) -> Int {
        let time = Double(ms) / 1_000, frame = frameIndex(at: time)
        return endTime(ofFrame: frame) - time < time - startTime(ofFrame: frame) ? clamp(frame + 1) : frame
    }

    /// The frame whose end is closest to a time, for a dragged end.
    public func nearestEnd(toMs ms: Int) -> Int {
        let time = Double(ms) / 1_000, frame = frameIndex(at: time)
        return endTime(ofFrame: frame) - time <= time - startTime(ofFrame: frame) ? frame : max(0, frame - 1)
    }

    /// Where a dragged start stops: at the start of the nearest frame, not before `floor` and with a frame left before the end.
    /// Nil without room for a frame.
    public func draggedStart(toMs ms: Int, floorMs: Int, endMs: Int) -> Int? {
        let first = snapStart(Double(floorMs) / 1_000), last = snapEnd(Double(endMs) / 1_000)
        guard first <= last else { return nil }
        return startMs(ofFrame: min(max(first, nearestStart(toMs: ms)), last))
    }

    /// Where a dragged end stops: at the end of the nearest frame, not after `ceiling` and with a frame left after the start.
    public func draggedEnd(toMs ms: Int, startMs: Int, ceilingMs: Int) -> Int? {
        let first = snapStart(Double(startMs) / 1_000), last = snapEnd(Double(ceilingMs) / 1_000)
        guard first <= last else { return nil }
        return endMs(ofFrame: min(max(first, nearestEnd(toMs: ms)), last))
    }

    // MARK: Centiseconds for `.ass`

    /// `.ass` has only centiseconds, and a player shows a line on a frame when `start <= frame < end`. Both edges therefore go
    /// between two frames, as far from either as they can: the start before its frame, the end after its frame.
    public func assStartCentiseconds(ofFrame frame: Int) -> Int {
        let frame = clamp(frame)
        guard frame > 0 else { return 0 }
        return Self.centiseconds(after: startTime(ofFrame: frame - 1), upTo: startTime(ofFrame: frame), roundsUp: true)
    }

    public func assEndCentiseconds(ofFrame frame: Int) -> Int {
        Self.centiseconds(after: startTime(ofFrame: frame), upTo: endTime(ofFrame: frame), roundsUp: false)
    }

    private static func centiseconds(after previous: Double, upTo next: Double, roundsUp: Bool) -> Int {
        // Players round the time of a frame to a millisecond, which can be later than the frame itself.
        let low = max(previous * 1_000, (previous * 1_000).rounded()), high = next * 1_000, noise = 0.000_001
        let middle = (previous + next) * 50
        let first = Int(((low + noise) / 10).rounded(.down)) + 1
        let last = Int(((high + noise) / 10).rounded(.down))
        // Above 100 fps there may be no centisecond between two frames. Then the line keeps all of its own frames.
        guard first <= last else { return max(0, roundsUp ? last : first) }
        return min(last, max(first, Int(roundsUp ? (middle - noise).rounded(.up) : (middle + noise).rounded(.down))))
    }

    /// The mark of a line that is on these frames.
    public func timing(of range: FrameRange) -> FrameTiming {
        FrameTiming(
            start: .init(ms: startMs(ofFrame: range.start), centiseconds: assStartCentiseconds(ofFrame: range.start)),
            end: .init(ms: endMs(ofFrame: range.end), centiseconds: assEndCentiseconds(ofFrame: range.end))
        )
    }

    // MARK: The player

    /// The time in the player for a time in the file, and the other way round.
    public func playerMs(forMs ms: Int) -> Int { max(0, ms - Int((playerOffset * 1_000).rounded())) }
    public func frameIndex(atPlayerMs ms: Int) -> Int { frameIndex(at: Double(ms) / 1_000 + playerOffset) }
}
