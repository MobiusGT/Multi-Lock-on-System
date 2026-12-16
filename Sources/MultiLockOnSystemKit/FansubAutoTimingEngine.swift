import Foundation

/// An unscored boundary is a hard cut, including every legacy timestamp.
public struct SceneCutBoundary: Equatable, Sendable, Codable {
    public let timestampMs: Int
    public let visualChangeScore: Double?

    public init(timestampMs: Int, visualChangeScore: Double? = nil) {
        self.timestampMs = timestampMs
        self.visualChangeScore = visualChangeScore
    }

    func isMajor(threshold: Double) -> Bool {
        guard let score = visualChangeScore, score.isFinite else { return true }
        return score >= threshold
    }
}

/// Reading-speed presets feeding overlap-free reading leeway (capped at +1,000 ms,
/// blocked by `>= 0.30` major scene cuts and dialogue overlaps) and CPS audit thresholds.
public enum ReadingSpeedPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case relaxed = "relaxed_17"
    case standard = "standard_20"
    case fast = "fast_24"

    public var id: String { rawValue }

    public var targetCPS: Int {
        switch self {
        case .relaxed: 17
        case .standard: 20
        case .fast: 24
        }
    }

    public var warningCPS: Double {
        switch self {
        case .relaxed: 19
        case .standard: 22
        case .fast: 26
        }
    }

    public var poorCPS: Double {
        switch self {
        case .relaxed: 22
        case .standard: 25
        case .fast: 29
        }
    }

    public var title: String {
        switch self {
        case .relaxed: "Relaxed (17 CPS)"
        case .standard: "Standard (20 CPS)"
        case .fast: "Fast (24 CPS)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .relaxed: "17 CPS"
        case .standard: "20 CPS"
        case .fast: "24 CPS"
        }
    }
}

/// Opt-in timing pass over one dialogue track. Split cues retain the source index
/// so callers can associate every piece with its original review record.
public struct FansubAutoTimingEngine: Sendable {
    public let leadInMs: Int
    public let leadOutMs: Int
    public let snapToleranceMs: Int
    public let closeGapBelowMs: Int
    public let majorSceneCutScoreThreshold: Double
    public let readingSpeedPreset: ReadingSpeedPreset

    public init(
        leadInMs: Int = 100, leadOutMs: Int = 200, snapToleranceMs: Int = 300,
        closeGapBelowMs: Int = 200, majorSceneCutScoreThreshold: Double = 0.30,
        readingSpeedPreset: ReadingSpeedPreset = .standard
    ) {
        self.majorSceneCutScoreThreshold = majorSceneCutScoreThreshold.isFinite
            ? min(1, max(0, majorSceneCutScoreThreshold)) : 0.30
        self.leadInMs = max(0, SubtitleTime.clamp(leadInMs))
        self.leadOutMs = max(0, SubtitleTime.clamp(leadOutMs))
        self.snapToleranceMs = max(0, SubtitleTime.clamp(snapToleranceMs))
        self.closeGapBelowMs = max(0, SubtitleTime.clamp(closeGapBelowMs))
        self.readingSpeedPreset = readingSpeedPreset
    }

    /// Padding and snapping apply only to outer turn boundaries. Internal splits
    /// share a timestamp and never receive a second round of padding.
    @concurrent
    public func polish(
        _ cues: [ExportableSubtitleCue], sceneCutsMs: [Int] = []
    ) async throws -> [ExportableSubtitleCue] {
        try Task.checkCancellation()
        return try await polish(cues, sceneBoundaries: sceneCutsMs.map { SceneCutBoundary(timestampMs: $0) })
    }

    @concurrent
    public func polish(
        _ cues: [ExportableSubtitleCue], sceneBoundaries: [SceneCutBoundary]
    ) async throws -> [ExportableSubtitleCue] {
        try Task.checkCancellation()
        let cuts = SceneCuts(sceneBoundaries.compactMap {
            $0.isMajor(threshold: majorSceneCutScoreThreshold) ? $0.timestampMs : nil
        })
        var track: [ExportableSubtitleCue] = []
        var excluded: [ExportableSubtitleCue] = []
        for cue in cues {
            try Task.checkCancellation()
            if cue.isNoise || cue.isTypeset || (!cue.text.isEmpty &&
                SubtitleTimingAuditEngine.signReason(for: TimingAuditCueInput(cue)) != nil) {
                excluded.append(cue)
            } else {
                track.append(cue)
            }
        }
        track.sort { $0.startMs < $1.startMs }
        var latestEnd = 0
        var previousLimit = SubtitleTime.limit
        var dashed = Set<Int>()
        for index in track.indices {
            try Task.checkCancellation()
            var cue = track[index]
            let start = min(SubtitleTime.limit - 1, max(0, cue.startMs))
            let end = max(start + 1, SubtitleTime.clamp(cue.endMs))
            let nextStart = index + 1 < track.count ? SubtitleTime.clamp(track[index + 1].startMs) : SubtitleTime.limit

            // Existing overlaps may shrink, but neither edge can extend into a neighbor.
            let before = cuts.lowerBound(start + 1)
            let after = cuts.lowerBound(end)
            let floor = max(min(start, latestEnd), before > 0 ? cuts.times[before - 1] : 0)
            let shotEnd = after < cuts.times.count ? cuts.times[after] : SubtitleTime.limit
            let canExtend = latestEnd <= start && nextStart >= end && !cuts.crosses(start: start, end: end)
            let ceiling = canExtend ? min(nextStart, shotEnd) : end
            let latestStart = max(start, min(nextStart, end - 1))
            cue.startMs = cuts.nearest(to: start, within: snapToleranceMs, allowed: floor...latestStart)
                ?? max(floor, start - leadInMs)
            cue.endMs = cuts.nearest(to: end, within: snapToleranceMs, allowed: (cue.startMs + 1)...ceiling)
                ?? min(ceiling, end + leadOutMs)

            let visible = cue.text.contains("\\") ? TimingAuditCueInput(cue).text : cue.text
            let extra = Self.readingLeewayMs(text: visible, durationMs: end - start, preset: readingSpeedPreset)
            let limit = extra > 0 ? min(ceiling, end + 1000) : ceiling
            if extra > 0, canExtend {
                cue.endMs = min(limit, max(cue.endMs, end + extra))
            }

            if index > 0 {
                let previous = index - 1
                let gap = cue.startMs - track[previous].endMs
                if gap > 0 && gap < closeGapBelowMs && !cuts.crosses(start: track[previous].endMs, end: cue.startMs) {
                    if latestEnd == track[previous].endMs && cuts.contains(latestEnd) && !cuts.contains(cue.startMs) {
                        cue.startMs = track[previous].endMs
                    } else if cue.startMs <= previousLimit && !cuts.contains(track[previous].endMs) {
                        track[previous].endMs = cue.startMs
                    }
                }
                let other = track[previous]
                if gap < 0, gap >= -300 || cue.startMs - other.startMs <= 300,
                   !cue.speakerLabel.isEmpty, !other.speakerLabel.isEmpty, cue.speakerLabel != other.speakerLabel {
                    dashed.insert(previous)
                    dashed.insert(index)
                }
            }
            previousLimit = limit
            latestEnd = max(latestEnd, cue.endMs)
            track[index] = cue
        }

        var result: [ExportableSubtitleCue] = []
        result.reserveCapacity(cues.count)
        for index in track.indices {
            try Task.checkCancellation()
            result.append(contentsOf: split(track[index], dashed: dashed.contains(index)))
        }
        result.sort { $0.startMs < $1.startMs }
        try score(&result, cuts: cuts)
        guard !excluded.isEmpty else { return result }
        result.append(contentsOf: excluded)
        return result.sorted { $0.startMs < $1.startMs }
    }

    /// Score the final intervals. Track the furthest end so a long cue that
    /// spans several shorter ones is still considered for every overlap.
    private func score(_ cues: inout [ExportableSubtitleCue], cuts: SceneCuts) throws {
        var longest: Int?
        for index in cues.indices {
            try Task.checkCancellation()
            let cue = cues[index]
            guard !cue.isNoise, !cue.isTypeset else { continue }
            let duration = cue.endMs - cue.startMs
            let reason: String?
            if duration < 500 {
                reason = "This line appears for less than 500 ms."
            } else if Self.exceedsCPS(Int(readingSpeedPreset.poorCPS), text: cue.text, duration: duration) {
                reason = "Reading speed exceeds \(Int(readingSpeedPreset.poorCPS)) characters per second."
            } else if cuts.crosses(start: cue.startMs, end: cue.endMs) {
                reason = "This line crosses a scene cut."
            } else {
                reason = nil
            }
            cues[index].timingWarningReason = reason
            cues[index].hasLowTimingConfidence = reason != nil
            if let previous = longest {
                if min(cues[previous].endMs, cue.endMs) - cue.startMs > 300 {
                    for affected in [previous, index] where !cues[affected].hasLowTimingConfidence {
                        cues[affected].hasLowTimingConfidence = true
                        cues[affected].timingWarningReason = "Dialogue overlaps by more than 300 ms."
                    }
                }
                if cues[previous].endMs >= cue.endMs { continue }
            }
            longest = index
        }
    }

    /// Visible dialogue only. Aim for the target reading speed preset (default 20 CPS) and reserve
    /// an extra beat for long or multi-line text, capped strictly at +1,000 ms.
    public static func readingLeewayMs(
        text: String,
        durationMs: Int,
        preset: ReadingSpeedPreset = .standard
    ) -> Int {
        let visible = text.lazy.filter { !$0.isNewline }.count
        let long = visible >= 50 || text.contains(where: \.isNewline)
        let msPerChar = 1000.0 / Double(max(1, preset.targetCPS))
        let targetDurationMs = Int((Double(visible) * msPerChar).rounded())
        let deficit = targetDurationMs - max(0, durationMs)
        return min(1000, max(long ? 400 : 0, deficit))
    }

    private static func exceedsCPS(_ limit: Int, text: String, duration: Int) -> Bool {
        Double(text.lazy.filter { !$0.isNewline }.count) * 1000 > Double(duration) * Double(limit)
    }

    private func split(_ cue: ExportableSubtitleCue, dashed: Bool) -> [ExportableSubtitleCue] {
        var turn = cue
        if turn.isDualSpeaker {
            let (first, second) = ASSExporter.splitDualSpeakerLines(primaryText: turn.text, secondaryText: turn.secondaryText)
            if let second {
                turn.text = Self.dash(first) + "\n" + Self.dash(second)
                turn.secondaryText = Self.dash(second)
            }
        } else if dashed {
            turn.text = Self.dash(turn.text)
        }

        let duration = turn.endMs - turn.startMs
        let original = turn.text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !original.isEmpty else { return [turn] }
        // Splitting alone cannot lower the average CPS. Preserve the full time
        // budget and score the actual reading speed of each resulting piece.
        let fast = Self.exceedsCPS(20, text: turn.text, duration: duration)
        let canReflow = original.count == 2 && !turn.isDualSpeaker && !original.contains { $0.hasPrefix("- ") }
        if canReflow, let pair = Self.bisect(original.joined(separator: " ")) {
            turn.text = pair.0 + "\n" + pair.1
            return [turn]
        }
        guard fast || original.count > 2 || original.contains(where: { $0.count > 42 }) else { return [turn] }
        var lines = original.flatMap(Self.wrap)
        if lines.count == 1, let pair = Self.bisect(lines[0]) {
            lines = [pair.0, pair.1]
        }
        if lines.count == 2 {
            turn.text = lines.joined(separator: "\n")
            return [turn]
        }
        let linesPerCue = 2
        let pages = stride(from: 0, to: lines.count, by: linesPerCue).map { start in
            lines[start..<min(start + linesPerCue, lines.count)].joined(separator: "\n")
        }
        guard pages.count > 1, duration >= pages.count else { return [turn] }

        let weights = pages.map { $0.lazy.filter { !$0.isNewline }.count }
        let total = weights.reduce(0, +)
        let romaji = turn.romajiComment?.split(whereSeparator: \.isWhitespace) ?? []
        var word = 0
        var elapsed = 0
        var start = turn.startMs
        return pages.enumerated().map { index, text in
            elapsed += weights[index]
            let fraction = Double(elapsed) / Double(total)
            let remaining = pages.count - index - 1
            var piece = turn
            piece.text = text
            piece.isDualSpeaker = false
            piece.secondaryText = ""
            piece.startMs = start
            let boundary = turn.startMs + Int((fraction * Double(duration)).rounded())
            piece.endMs = min(turn.endMs - remaining, max(start + 1, boundary))
            start = piece.endMs
            let lastWord = Int((fraction * Double(romaji.count)).rounded())
            piece.romajiComment = lastWord > word ? romaji[word..<lastWord].joined(separator: " ") : nil
            word = lastWord
            return piece
        }
    }

    private static func dash(_ line: String) -> String {
        line.hasPrefix("- ") ? line : "- " + line
    }

    /// Consider only word boundaries. Strong punctuation can outweigh a small
    /// imbalance, but never split an honorific or leave a speaker dash alone.
    public static func balancedWrap(_ text: String) -> String {
        guard let pair = bisect(text) else { return text }
        return pair.0 + "\n" + pair.1
    }

    private static func wrap(_ line: String) -> [String] {
        guard line.count > 42 else { return [line] }
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        return wrapRanges(words).map { words[$0].joined(separator: " ") }
    }

    private static func bisect(_ line: String) -> (String, String)? {
        let words = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let split = bisectIndex(words) else { return nil }
        return (words[..<split].joined(separator: " "), words[split...].joined(separator: " "))
    }

    /// Greedy fill to `limit` visible columns, then each consecutive pair rebalanced by
    /// `bisectIndex`. `words` are visible text only; the result indexes into them.
    static func wrapRanges(_ words: [String], limit: Int = 42) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var start = 0
        var width = 0
        for (index, word) in words.enumerated() {
            let dashOnly = index - start == 1 && words[start] == "-"
            if index > start && !dashOnly && width + 1 + word.count > limit {
                ranges.append(start..<index)
                start = index
            }
            width = index == start ? word.count : width + 1 + word.count
        }
        if start < words.count { ranges.append(start..<words.count) }
        for pair in stride(from: 0, to: ranges.count - 1, by: 2) {
            let lower = ranges[pair].lowerBound
            let upper = ranges[pair + 1].upperBound
            if let split = bisectIndex(Array(words[lower..<upper]), limit: limit) {
                ranges[pair] = lower..<(lower + split)
                ranges[pair + 1] = (lower + split)..<upper
            }
        }
        return ranges
    }

    /// The word index that starts the second line of a bottom-heavy syntactic split, or nil.
    /// Strong punctuation and clause openers pull the break; weak line ends push it away.
    static func bisectIndex(_ words: [String], limit: Int = 42) -> Int? {
        guard words.count > 1 else { return nil }
        let weakEnds: Set<String> = ["a", "an", "the", "to", "of", "in", "for", "with", "and", "but", "or"]
        let clauses: Set<String> = ["and", "but", "or", "because", "when", "if", "while", "so"]
        let width = words.reduce(words.count - 1) { $0 + $1.count }
        var left = -1
        var best: (index: Int, cost: Int)?
        for i in 1..<words.count {
            let word = words[i - 1]
            left += 1 + word.count
            let right = width - left - 1
            guard left <= limit, right <= limit, word != "-" else { continue }
            var cost = abs(left - right) + (left > right ? 5 : 0)
            if weakEnds.contains(word.lowercased()) { cost += 48 }
            if let last = word.last, ".,!?;:…。！？、".contains(last) { cost -= 12 }
            if clauses.contains(words[i].lowercased()) { cost -= 6 }
            if cost < (best?.cost ?? .max) { best = (i, cost) }
        }
        return best?.index
    }
}

/// Sorted once per track. Only the two cuts bracketing an edge can be nearest.
private struct SceneCuts {
    let times: [Int]

    init(_ times: [Int]) {
        self.times = times.filter { (0...SubtitleTime.limit).contains($0) }.sorted()
    }

    func lowerBound(_ time: Int) -> Int {
        var low = 0
        var high = times.count
        while low < high {
            let mid = (low + high) / 2
            if times[mid] < time { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func nearest(to time: Int, within tolerance: Int, allowed: ClosedRange<Int>) -> Int? {
        let index = lowerBound(time)
        return times[max(0, index - 1)..<min(times.count, index + 1)]
            .filter { allowed.contains($0) && abs($0 - time) <= tolerance }
            .min { abs($0 - time) < abs($1 - time) }
    }

    func contains(_ time: Int) -> Bool {
        let index = lowerBound(time)
        return index < times.count && times[index] == time
    }

    func crosses(start: Int, end: Int) -> Bool {
        let index = lowerBound(start + 1)
        return index < times.count && times[index] < end
    }
}
