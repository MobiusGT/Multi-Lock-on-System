import Foundation

/// Opt-in timing pass over one dialogue track. Split cues retain the source index
/// so callers can associate every piece with its original review record.
public struct FansubAutoTimingEngine: Sendable {
    public let leadInMs: Int
    public let leadOutMs: Int
    public let snapToleranceMs: Int
    public let closeGapBelowMs: Int

    public init(leadInMs: Int = 100, leadOutMs: Int = 200, snapToleranceMs: Int = 300, closeGapBelowMs: Int = 200) {
        self.leadInMs = max(0, SubtitleTime.clamp(leadInMs))
        self.leadOutMs = max(0, SubtitleTime.clamp(leadOutMs))
        self.snapToleranceMs = max(0, SubtitleTime.clamp(snapToleranceMs))
        self.closeGapBelowMs = max(0, SubtitleTime.clamp(closeGapBelowMs))
    }

    /// Padding and snapping apply only to outer turn boundaries. Internal splits
    /// share a timestamp and never receive a second round of padding.
    @concurrent
    public func polish(
        _ cues: [ExportableSubtitleCue], sceneCutsMs: [Int] = []
    ) async throws -> [ExportableSubtitleCue] {
        try Task.checkCancellation()
        let cuts = SceneCuts(sceneCutsMs)
        var track = cues.filter { !$0.isNoise && !$0.isTypeset }.sorted { $0.startMs < $1.startMs }
        var latestEnd = 0
        var dashed = Set<Int>()
        for index in track.indices {
            try Task.checkCancellation()
            var cue = track[index]
            let start = min(SubtitleTime.limit - 1, max(0, cue.startMs))
            let end = max(start + 1, SubtitleTime.clamp(cue.endMs))
            let nextStart = index + 1 < track.count ? SubtitleTime.clamp(track[index + 1].startMs) : SubtitleTime.limit

            // Existing overlaps may shrink, but neither edge can extend into a neighbor.
            let floor = min(start, latestEnd)
            let ceiling = max(end, nextStart)
            let latestStart = max(start, min(nextStart, end - 1))
            cue.startMs = cuts.nearest(to: start, within: snapToleranceMs, allowed: floor...latestStart)
                ?? max(floor, start - leadInMs)
            cue.endMs = cuts.nearest(to: end, within: snapToleranceMs, allowed: (cue.startMs + 1)...ceiling)
                ?? min(ceiling, end + leadOutMs)

            if index > 0 {
                let previous = index - 1
                let gap = cue.startMs - track[previous].endMs
                if gap > 0 && gap < closeGapBelowMs {
                    if latestEnd == track[previous].endMs && cuts.contains(latestEnd) {
                        cue.startMs = track[previous].endMs
                    } else {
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
            latestEnd = max(latestEnd, cue.endMs)
            track[index] = cue
        }

        var result = cues.filter { $0.isNoise || $0.isTypeset }
        result.reserveCapacity(cues.count)
        for index in track.indices {
            try Task.checkCancellation()
            result.append(contentsOf: split(track[index], dashed: dashed.contains(index)))
        }
        result.sort { $0.startMs < $1.startMs }
        try score(&result, cuts: cuts)
        return result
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
            } else if Self.exceedsCPS(25, text: cue.text, duration: duration) {
                reason = "Reading speed exceeds 25 characters per second."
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
        let fast = Self.exceedsCPS(22, text: turn.text, duration: duration)
        guard fast || original.count > 2 || original.contains(where: { $0.count > 42 }) else { return [turn] }
        var lines = original.flatMap(Self.wrap)
        if lines.count == 1, let pair = Self.bisect(lines[0]) {
            lines = [pair.0, pair.1]
        }
        let linesPerCue = lines.count == 2 ? 1 : 2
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

    /// Keep an unbreakable word intact even if it alone exceeds the line budget.
    private static func wrap(_ line: String) -> [String] {
        guard line.count > 42 else { return [line] }
        var lines: [String] = []
        var current = ""
        for word in line.split(whereSeparator: \.isWhitespace) {
            if !current.isEmpty && current != "-" && current.count + 1 + word.count > 42 {
                lines.append(current)
                current = ""
            }
            if !current.isEmpty { current += " " }
            current.append(contentsOf: word)
        }
        if !current.isEmpty { lines.append(current) }
        // Balance the tail to avoid a one-word flash after a full line.
        if lines.count >= 2 {
            let last = lines.count - 1
            let tail = lines[last - 1] + " " + lines[last]
            if let (left, right) = bisect(tail), left.count <= 42, right.count <= 42 {
                lines[last - 1] = left
                lines[last] = right
            }
        }
        return lines
    }

    private static func bisect(_ line: String) -> (String, String)? {
        let middle = line.count / 2
        var best: String.Index?
        var distance = Int.max
        for (offset, index) in line.indices.enumerated() where line[index].isWhitespace {
            if line[..<index] == "-" { continue }
            if abs(offset - middle) < distance {
                best = index
                distance = abs(offset - middle)
            }
        }
        guard let best else { return nil }
        return (line[..<best].trimmingCharacters(in: .whitespaces),
                line[best...].trimmingCharacters(in: .whitespaces))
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
