import Foundation

// MARK: - 19d Timing tools of Sub Review

/// The times of a line for a timing tool, and whether it may change them.
public struct CueTimingSpan: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var startMs: Int
    public var endMs: Int
    public var isLocked: Bool
    /// Dialogue never overlaps other dialogue. Signs and noise may show together with anything.
    public var isDialogue: Bool

    /// One locked time is reason enough to leave the whole line alone.
    public init(id: UUID, startMs: Int, endMs: Int, locks: CueLockFlags = [], isDialogue: Bool = true) {
        self.id = id
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        isLocked = locks.isTimingLocked
        self.isDialogue = isDialogue
    }
}

/// What a timing tool wants to change. Nothing happens until someone installs it.
public struct CueTimingPlan: Equatable, Sendable {
    /// Only the lines that move, with their new times.
    public var changes: [UUID: ClosedRange<Int>] = [:]
    /// Selected lines that were left alone because of a timing lock.
    public var skippedLocked = 0

    public init(changes: [UUID: ClosedRange<Int>] = [:], skippedLocked: Int = 0) {
        (self.changes, self.skippedLocked) = (changes, skippedLocked)
    }
}

// MARK: Snap to scene cuts

/// Snaps the ends of lines to the scene cuts next to them, by the rules of the Timing Post-Processor of Aegisub that anime
/// fansubs use: a line may show a little before it is spoken (lead-in) and stay a little after it (lead-out), so a cut on that
/// side pulls its end from farther away than a cut on the other side.
///
/// An end without a cut in reach keeps its time, so using it twice changes nothing more.
public struct SceneCutSnapper: Equatable, Sendable {
    public var leadInMs: Int
    public var leadOutMs: Int
    /// How far a cut may be away in both directions, before lead-in and lead-out.
    public var toleranceMs: Int
    /// No line gets shorter than this.
    public var minDurationMs: Int

    /// The same lead-in, lead-out and tolerance as in `FansubAutoTimingEngine`.
    public init(leadInMs: Int = 100, leadOutMs: Int = 200, toleranceMs: Int = 300, minDurationMs: Int = 500) {
        (self.leadInMs, self.leadOutMs) = (max(0, leadInMs), max(0, leadOutMs))
        (self.toleranceMs, self.minDurationMs) = (max(0, toleranceMs), max(1, minDurationMs))
    }

    /// The times of the cuts that count, in order. A cut without a score is a hard one.
    public static func majorCuts(_ boundaries: [SceneCutBoundary], threshold: Double = 0.30) -> [Int] {
        Set(boundaries.lazy.filter { $0.isMajor(threshold: threshold) && $0.timestampMs >= 0 }.map(\.timestampMs)).sorted()
    }

    /// - Parameters:
    ///   - track: Every line of the episode. The selected ones never move over another line of dialogue.
    ///   - cutsMs: In order.
    public func plan(_ track: [CueTimingSpan], selected: Set<UUID>, cutsMs: [Int]) -> CueTimingPlan {
        var plan = CueTimingPlan(skippedLocked: track.count { selected.contains($0.id) && $0.isLocked })
        guard !cutsMs.isEmpty else { return plan }
        var lines = track.sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
        let original = lines, dialogue = lines.indices.filter { lines[$0].isDialogue }
        // The neighbor of a line may have to move out of the way first, so a second round reaches the rest.
        for _ in 0..<2 {
            for index in lines.indices where selected.contains(lines[index].id) && !lines[index].isLocked {
                let old = original[index], place = dialogue.firstIndex(of: index)
                let least = min(minDurationMs, old.endMs - old.startMs)
                // Lines that overlap already may stay so, but never get closer.
                let floor = place.flatMap { $0 > 0 ? min(lines[dialogue[$0 - 1]].endMs, lines[index].startMs) : nil } ?? 0
                let ceiling = place.flatMap { $0 + 1 < dialogue.count ? max(lines[dialogue[$0 + 1]].startMs, lines[index].endMs) : nil } ?? .max
                if let cut = Self.nearest(to: old.startMs, in: cutsMs, before: toleranceMs + leadInMs, after: toleranceMs),
                   cut >= floor, cut <= lines[index].endMs - least {
                    lines[index].startMs = cut
                }
                if let cut = Self.nearest(to: old.endMs, in: cutsMs, before: toleranceMs, after: toleranceMs + leadOutMs),
                   cut <= ceiling, cut >= lines[index].startMs + least {
                    lines[index].endMs = cut
                }
            }
        }
        for (line, old) in zip(lines, original) where line != old { plan.changes[line.id] = line.startMs...line.endMs }
        return plan
    }

    static func nearest(to time: Int, in cuts: [Int], before: Int, after: Int) -> Int? {
        var low = 0, high = cuts.count
        while low < high {
            let middle = (low + high) / 2
            if cuts[middle] < time { low = middle + 1 } else { high = middle }
        }
        return cuts[max(0, low - 1)..<min(cuts.count, low + 1)]
            .filter { $0 >= time - before && $0 <= time + after }
            .min { abs($0 - time) < abs($1 - time) }
    }
}

// MARK: Shift

/// Moves lines together by a time or by frames.
public enum CueShift: Equatable, Sendable {
    case milliseconds(Int)
    case frames(Int)

    public var isZero: Bool {
        switch self {
        case .milliseconds(let amount), .frames(let amount): amount == 0
        }
    }

    /// `+250 ms` or `−1 frame`.
    public var label: String {
        func signed(_ amount: Int) -> String { (amount < 0 ? "−" : "+") + String(amount.magnitude) }
        return switch self {
        case .milliseconds(let amount): "\(signed(amount)) ms"
        case .frames(let amount): "\(signed(amount)) \(amount.magnitude == 1 ? "frame" : "frames")"
        }
    }

    /// The new times of the selected lines. They keep their distances: when the first one would start before the video, or the last
    /// one would end after it, all of them stop there together. Frames are those of the video, also when their lengths differ.
    public func plan(_ track: [CueTimingSpan], selected: Set<UUID>, timeline: VideoFrameTimeline) -> CueTimingPlan {
        let picked = track.filter { selected.contains($0.id) }, open = picked.filter { !$0.isLocked }
        var plan = CueTimingPlan(skippedLocked: picked.count - open.count)
        guard !isZero, !open.isEmpty else { return plan }
        switch self {
        case .milliseconds(let amount):
            let first = open.map(\.startMs).min() ?? 0, last = open.map(\.endMs).max() ?? 0
            let amount = min(max(amount, -first), max(0, SubtitleTime.limit - 10 - last))
            guard amount != 0 else { return plan }
            for line in open { plan.changes[line.id] = line.startMs + amount...line.endMs + amount }
        case .frames(let amount):
            let ranges = open.map { ($0, timeline.snapRange(startMs: $0.startMs, endMs: $0.endMs)) }
            let first = ranges.map(\.1.start).min() ?? 0, last = ranges.map(\.1.end).max() ?? 0
            let room = timeline.frameCount.map { max(0, $0 - 1 - last) } ?? .max
            let amount = min(max(amount, -first), room)
            guard amount != 0 else { return plan }
            for (line, range) in ranges {
                let start = timeline.startMs(ofFrame: range.start + amount), end = timeline.endMs(ofFrame: range.end + amount)
                if start < end { plan.changes[line.id] = start...end }
            }
        }
        return plan
    }
}

// MARK: Split at the playhead

/// Splits a line where the video is. The frame on screen is the first one of the second half, and the text is divided at the
/// word or the end of a clause that fits that moment best.
public enum PlayheadSplit {
    public enum Issue: Error, Equatable, Sendable {
        case locked, outside
    }

    /// Shorter halves are a slip of the hand.
    public static let minPartMs = 100

    public static func preview(
        _ cue: IntelligentCueSplitInput, atMs playhead: Int, timeline: VideoFrameTimeline
    ) -> Result<CueSplitPreview, Issue> {
        guard cue.locks.permits(structural: true) else { return .failure(.locked) }
        let frame = timeline.frameIndex(atMs: playhead), cut = timeline.startMs(ofFrame: frame)
        guard cut >= cue.startMs + minPartMs, cut <= cue.endMs - minPartMs else { return .failure(.outside) }
        let share = Double(cut - cue.startMs) / Double(cue.endMs - cue.startMs)
        // A single word stays in both halves, as with Split Cue.
        let text = IntelligentCueSplitEngine.textHalves(of: cue.text, at: share) ?? (cue.text, cue.text)
        return .success(CueSplitPreview(
            originalCue: cue, firstHalf: SplitCueHalf(startMs: cue.startMs, endMs: cut, text: text.first),
            secondHalf: SplitCueHalf(startMs: cut, endMs: cue.endMs, text: text.second)
        ))
    }
}
