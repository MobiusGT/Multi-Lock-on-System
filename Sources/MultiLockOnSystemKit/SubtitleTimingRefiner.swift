import Foundation

/// Finds the exact first and last frame of every cue in one sequential pass over the video.
///
/// Each cue is followed by its own strokes (`SubtitleStrokeTemplate`), so a moving background, a scene cut or a
/// camera pan behind a still subtitle never moves its times or splits it. Readings of one subtitle that OCR
/// spelled differently show the same strokes and become one cue. No seeking takes place, so files with sparse
/// keyframes keep their real frame times, and each frame brings its own time, so a variable frame rate does too.
///
/// Pass every decoded frame of one Crop Zone to `consume` in order, then call `finish`.
public struct SubtitleTimingRefiner {
    /// Tells whether a cue can be read in a frame. Only used for cues without steady strokes, such as moving text.
    public typealias Reader = (ClusteredCue, SubtitleLumaFrame) -> Bool

    /// A subtitle shows up to this long before and after the first and last sample that read it.
    private static let reachMs = 3_000
    private static let longestReachMs = 15_000
    /// Contrast above this means the subtitle is on screen.
    private static let visible = 0.6
    /// A fade can be followed this many frames past the last clear one.
    private static let fadeFrames = 4
    /// An edge this close to a major shot cut belongs on the cut, unless the strokes say otherwise.
    private static let cutToleranceMs = 120

    private struct Pending {
        var cue: ClusteredCue
        var firstMs: Int
        var lastMs: Int
        var referenceTimes: [Int]
        var limitMs: Int
    }

    private struct Track {
        var cue: ClusteredCue
        var template: SubtitleStrokeTemplate?
        var references: [SubtitleLumaFrame] = []
    }

    private var pending: [Pending]
    private var frames: [SubtitleLumaFrame] = []
    private var tracks: [Track] = []
    private let frameMs: Double
    private let similarityThreshold: Double
    private let reader: Reader
    private let onResolve: (Int) -> Void

    public private(set) var resolvedCount = 0
    /// True once every cue has its times. The rest of the video does not matter.
    public var isComplete: Bool { pending.isEmpty }

    /// - Parameters:
    ///   - cues: Cues of one Crop Zone from `CueClusterer`.
    ///   - fps: Rate of the frames passed to `consume`.
    ///   - similarityThreshold: Text similarity that joins cues whose strokes cannot be compared.
    ///   - onResolve: Called after every cue with the number resolved so far. One call to `consume` or `finish` can
    ///     resolve a long backlog, so callers that report progress cannot rely on those returning quickly.
    public init(
        cues: [ClusteredCue], fps: Double, similarityThreshold: Double = 0.85,
        onResolve: @escaping (Int) -> Void = { _ in }, reader: @escaping Reader = { _, _ in false }
    ) {
        self.onResolve = onResolve
        frameMs = 1_000 / FFmpegFrameCommand.sanitizedFPS(fps)
        self.similarityThreshold = similarityThreshold
        self.reader = reader
        pending = cues.map { cue in
            let times = cue.sampleTimestampsMs.isEmpty ? [cue.startMs] : cue.sampleTimestampsMs.sorted()
            return Pending(
                cue: cue, firstMs: times[0], lastMs: times[times.count - 1],
                referenceTimes: Self.referenceTimes(times), limitMs: times[times.count - 1] + Self.reachMs
            )
        }.sorted { $0.firstMs < $1.firstMs }
    }

    public mutating func consume(_ frame: SubtitleLumaFrame) {
        if isNeeded(frame) { frames.append(frame) }
        while let next = pending.first, frame.timestampMs >= next.limitMs, resolveNext(atEnd: false) {}
    }

    /// Resolves the cues that are left and returns all of them in time order.
    public mutating func finish() -> [ClusteredCue] {
        while !pending.isEmpty { _ = resolveNext(atEnd: true) }
        return tracks.map(\.cue)
    }

    // MARK: - Frames

    /// Times that surely show the subtitle, away from its fades. Up to 12.
    private static func referenceTimes(_ samples: [Int]) -> [Int] {
        guard samples.count > 1 else { return samples }
        var times = samples
        if samples.count < 8 {
            let step = zip(samples, samples.dropFirst()).map { $1 - $0 }.min() ?? 0
            for (from, to) in zip(samples, samples.dropFirst()) where to - from <= step * 3 / 2 {
                times += [1, 2, 3].map { from + (to - from) * $0 / 4 }
            }
            times.sort()
        }
        let inset = min(500, (times[times.count - 1] - times[0]) / 5)
        let inner = times.filter { $0 >= times[0] + inset && $0 <= times[times.count - 1] - inset }
        return evenly(inner.isEmpty ? times : inner, 12)
    }

    private static func evenly<Element>(_ values: [Element], _ count: Int) -> [Element] {
        guard values.count > count else { return values }
        return (0..<count).map { values[$0 * (values.count - 1) / (count - 1)] }
    }

    private func isNeeded(_ frame: SubtitleLumaFrame) -> Bool {
        for item in pending {
            if item.firstMs - Self.reachMs > lastMs(of: frame) { return false }
            if isNeeded(frame, by: item) { return true }
        }
        return false
    }

    /// The middle of a long cue is only needed at its reference times.
    private func isNeeded(_ frame: SubtitleLumaFrame, by item: Pending) -> Bool {
        let from = frame.timestampMs, to = lastMs(of: frame)
        guard to >= item.firstMs - Self.reachMs, from <= item.limitMs else { return false }
        return from <= item.firstMs + 400 || to >= item.lastMs - 400
            || item.referenceTimes.contains { $0 >= from - Int(frameMs) && $0 <= to + Int(frameMs) }
    }

    /// The last millisecond that shows the frame. A file without repeated frames can hold one for seconds.
    private func lastMs(of frame: SubtitleLumaFrame) -> Int {
        max(frame.timestampMs, (frame.endMs ?? frame.timestampMs) - 1)
    }

    /// Index of the frame on screen at `time`.
    private func index(at time: Int, in window: [SubtitleLumaFrame]) -> Int? {
        window.lastIndex { $0.timestampMs <= time + 1 } ?? (window.isEmpty ? nil : 0)
    }

    // MARK: - One cue

    /// Returns false when the cue is still visible at the end of its window and needs more frames.
    private mutating func resolveNext(atEnd: Bool) -> Bool {
        let item = pending[0]
        let window = frames.filter { isNeeded($0, by: item) }
        var track = Track(cue: item.cue)

        if let (template, references, span) = follow(item, in: window) {
            if span.upperBound == window.count - 1, !atEnd, item.limitMs - item.lastMs < Self.longestReachMs {
                pending[0].limitMs += Self.reachMs
                return false
            }
            track.template = template
            track.references = references
            let exact = onShotCuts(withFades(span, template, in: window), template, in: window)
            track.cue.setExactTimes(window[exact.lowerBound].timestampMs, endTime(of: exact.upperBound, in: window))
        } else if let span = search(item, in: window) {
            track.cue.setExactTimes(window[span.lowerBound].timestampMs, endTime(of: span.upperBound, in: window))
        }
        if !item.cue.readings.isEmpty { track.cue.representativeText = Self.text(of: item.cue.readings) }
        append(track, window: window)
        pending.removeFirst()
        resolvedCount += 1
        onResolve(resolvedCount)
        frames = frames.filter { isNeeded($0) }
        return true
    }

    private func endTime(of index: Int, in window: [SubtitleLumaFrame]) -> Int {
        if let end = window[index].endMs { return end }
        let time = Double(window[index].timestampMs) + frameMs
        guard index + 1 < window.count, Double(window[index + 1].timestampMs) < time + frameMs / 2 else { return Int(time.rounded()) }
        return window[index + 1].timestampMs
    }

    /// Follows the strokes outward from the frames known to show the subtitle.
    private func follow(
        _ item: Pending, in window: [SubtitleLumaFrame]
    ) -> (SubtitleStrokeTemplate, [SubtitleLumaFrame], ClosedRange<Int>)? {
        let known = Set(item.referenceTimes.compactMap { index(at: $0, in: window) }).sorted()
        let readings = item.cue.readings.map(\.textBoxes)
        var references = known.map { window[$0] }
        guard var template = SubtitleStrokeTemplate(frames: references, readings: readings),
              var span = span(of: template, item, in: window) else { return nil }
        // A short cue gives few reference frames. The span found with them supplies more.
        if references.count < 8 {
            let inset = span.count / 6
            let inner = Self.evenly(Array(span.dropFirst(inset).dropLast(inset)), 12).map { window[$0] }
            if inner.count > references.count,
               let better = SubtitleStrokeTemplate(frames: inner, readings: readings),
               let betterSpan = self.span(of: better, item, in: window) {
                (template, references, span) = (better, inner, betterSpan)
            }
        }
        return (template, references, span)
    }

    private func span(
        of template: SubtitleStrokeTemplate, _ item: Pending, in window: [SubtitleLumaFrame]
    ) -> ClosedRange<Int>? {
        let scores = window.map { template.visibility(in: $0).presence }
        let slack = Int(frameMs) + 1
        let sampled = window.indices.filter {
            lastMs(of: window[$0]) >= item.firstMs - slack && window[$0].timestampMs <= item.lastMs + slack && scores[$0] >= Self.visible
        }
        guard let first = sampled.first, let last = sampled.last else { return nil }
        return Self.edge(from: first, step: -1, scores)...Self.edge(from: last, step: 1, scores)
    }

    /// Walks from a visible frame to the last frame in that direction that still shows the subtitle.
    private static func edge(from start: Int, step: Int, _ scores: [Double]) -> Int {
        var edge = start, probe = start + step
        // Up to three frames may be disturbed by a flash or by compression.
        while scores.indices.contains(probe), abs(probe - edge) <= 4 {
            if scores[probe] >= visible { edge = probe }
            probe += step
        }
        // A fade loses contrast frame by frame. A cut drops at once, and what is left stays the same.
        probe = edge + step
        while scores.indices.contains(probe), scores[probe] > 0.12, scores[edge] - scores[probe] > 0.02 {
            let next = scores.indices.contains(probe + step) ? scores[probe + step] : 0
            guard scores[probe] - next > 0.02 else { break }
            edge = probe
            probe += step
        }
        return edge
    }

    /// Adds the first and last frames of a fade, which are too faint for `edge` to see letter by letter.
    ///
    /// All strokes of the subtitle's own template together must stand out from the frames beyond the fade and lose
    /// strength step by step. A cut loses it at once. The walk stays inside the shot, because the level of another
    /// background says nothing.
    private func withFades(
        _ span: ClosedRange<Int>, _ template: SubtitleStrokeTemplate, in window: [SubtitleLumaFrame]
    ) -> ClosedRange<Int> {
        func walk(from start: Int, step: Int) -> Int {
            var strengths: [Double] = []
            var index = start
            while strengths.count <= Self.fadeFrames + 5, window.indices.contains(index) {
                strengths.append(template.strength(in: window[index]))
                // Going back, the first frame of a shot is the last one of interest. Going on, it is the first of no interest.
                if step < 0, window[index].startsShot { break }
                index += step
                if step > 0, window.indices.contains(index), window[index].startsShot { break }
            }
            let beyond = strengths.dropFirst(Self.fadeFrames + 1).sorted()
            guard beyond.count >= 3 else { return start }
            let floor = beyond[beyond.count / 2], needed = max(0.05, beyond[beyond.count - 1] - beyond[0])
            var edge = 0
            while edge < Self.fadeFrames {
                let last = strengths[edge] - floor, next = strengths[edge + 1] - floor
                guard next > needed, next >= 0.35 * last, last - next > 0.02 else { break }
                edge += 1
            }
            return start + step * edge
        }
        return walk(from: span.lowerBound, step: -1)...walk(from: span.upperBound, step: 1)
    }

    /// Moves an edge onto a major shot cut nearby when the frames in between do not contradict it. Compression blurs
    /// the first frames of a shot, and a new background can look like faint strokes, so both can shift an edge.
    private func onShotCuts(
        _ span: ClosedRange<Int>, _ template: SubtitleStrokeTemplate, in window: [SubtitleLumaFrame]
    ) -> ClosedRange<Int> {
        /// `boundary` is the first frame of what follows: of the subtitle at its start, of the empty screen at its end.
        func snapped(_ boundary: Int, isStart: Bool) -> Int {
            let time = window[boundary].timestampMs
            let nearby = window.indices.filter { window[$0].startsShot && abs(window[$0].timestampMs - time) <= Self.cutToleranceMs }
            guard let cut = nearby.min(by: { abs(window[$0].timestampMs - time) < abs(window[$1].timestampMs - time) }),
                  cut != boundary else { return boundary }
            let between = (min(cut, boundary)..<max(cut, boundary)).map { template.strength(in: window[$0]) }
            let losesFrames = isStart == (cut > boundary)
            // Clear strokes stay, and frames without any trace of the subtitle are not added.
            return between.allSatisfy { losesFrames ? $0 < 0.35 : $0 >= 0.2 } ? cut : boundary
        }
        let start = snapped(span.lowerBound, isStart: true)
        let end = span.upperBound + 1 < window.count ? snapped(span.upperBound + 1, isStart: false) - 1 : span.upperBound
        return start <= end ? start...end : span
    }

    /// Reads the frames between the samples around each end when there are no steady strokes to follow.
    private func search(_ item: Pending, in window: [SubtitleLumaFrame]) -> ClosedRange<Int>? {
        guard let first = index(at: item.firstMs, in: window), let last = index(at: item.lastMs, in: window),
              reader(item.cue, window[first]) else { return nil }
        /// The frame closest to `absent` that can be read, assuming the cue changes once in between.
        func boundary(present: Int, absent: Int) -> Int {
            var present = present, absent = absent
            while abs(present - absent) > 1 {
                let middle = (present + absent) / 2
                if reader(item.cue, window[middle]) { present = middle } else { absent = middle }
            }
            return present
        }
        let before = min(first, index(at: item.cue.startBracketLowMs, in: window) ?? 0)
        let after = max(last, index(at: item.cue.endBracketHighMs, in: window) ?? last)
        let start = before < first ? boundary(present: first, absent: before) : first
        let end = after > last ? boundary(present: last, absent: after) : last
        return start <= end ? start...end : nil
    }

    // MARK: - Neighbors

    private mutating func append(_ next: Track, window: [SubtitleLumaFrame]) {
        guard var previous = tracks.last else { return tracks.append(next) }
        if isSameSubtitle(previous, next) {
            tracks[tracks.count - 1] = joined(previous, next)
            return
        }
        var next = next
        if previous.cue.endMs > next.cue.startMs {
            separate(&previous, &next, window: window)
        } else if Double(next.cue.startMs - previous.cue.endMs) <= frameMs * 1.5 {
            // One blended frame between two lines belongs to the first.
            previous.cue.endMs = next.cue.startMs
        }
        tracks[tracks.count - 1] = previous
        tracks.append(next)
    }

    private func isSameSubtitle(_ previous: Track, _ next: Track) -> Bool {
        guard let firstSample = previous.cue.sampleTimestampsMs.first, let lastSample = next.cue.sampleTimestampsMs.last,
              Double(next.cue.startMs - previous.cue.endMs) <= frameMs * 4 else { return false }
        let similarity = CueClusterer.textSimilarity(previous.cue.representativeText, next.cue.representativeText)
        let isAlike = similarity >= similarityThreshold
            && !CueCoalescingEngine.changesMeaning(previous.cue.representativeText, next.cue.representativeText)
        guard let first = previous.template, let second = next.template else { return isAlike }

        let forward = first.visibility(in: next.references), backward = second.visibility(in: previous.references)
        let presence = min(forward.presence, backward.presence), weakest = min(forward.weakest, backward.weakest)
        if presence >= Self.visible, similarity == 1 || weakest >= 0.45 {
            // A template that misses a row cannot tell one line from two.
            return (first.coversEveryRow && second.coversEveryRow) || similarity >= 0.7
        }
        // One of them was read during a fade, so its strokes are faint.
        let covers = next.cue.startMs <= firstSample || previous.cue.endMs > lastSample
        return presence >= 0.2 && (isAlike || (covers && similarity >= 0.5))
    }

    private func joined(_ previous: Track, _ next: Track) -> Track {
        var track = previous.references.count >= next.references.count ? previous : next
        let readings = previous.cue.readings + next.cue.readings
        let counts = (Double(previous.cue.sampleTimestampsMs.count), Double(next.cue.sampleTimestampsMs.count))
        track.cue = previous.cue
        track.cue.startMs = min(previous.cue.startMs, next.cue.startMs)
        track.cue.endMs = max(previous.cue.endMs, next.cue.endMs)
        track.cue.endBracketHighMs = max(previous.cue.endBracketHighMs, next.cue.endBracketHighMs)
        track.cue.sampleTimestampsMs += next.cue.sampleTimestampsMs
        track.cue.clippedEdges.formUnion(next.cue.clippedEdges)
        track.cue.readings = readings
        track.cue.hasExactTimes = previous.cue.hasExactTimes || next.cue.hasExactTimes
        track.cue.confidence = (previous.cue.confidence * counts.0 + next.cue.confidence * counts.1) / max(1, counts.0 + counts.1)
        if !readings.isEmpty { track.cue.representativeText = Self.text(of: readings) }
        return track
    }

    private static func text(of readings: [Stage1FrameSample]) -> String {
        CueCoalescingEngine.cleanestText(readings.map { ($0.rawText, max(0.05, $0.confidence)) })
    }

    /// Two lines cannot share the screen area. The first ends on the frame where the second becomes the clearer one.
    private func separate(_ previous: inout Track, _ next: inout Track, window: [SubtitleLumaFrame]) {
        let from = previous.cue.sampleTimestampsMs.last ?? previous.cue.startMs
        let to = max(from, next.cue.sampleTimestampsMs.first ?? next.cue.startMs)
        var cut = min(max(next.cue.startMs, from), to)
        if let first = previous.template, let second = next.template {
            let shared = window.filter { $0.timestampMs > from && $0.timestampMs <= to + 1 }
            let gains = shared.map { second.visibility(in: $0).presence - first.visibility(in: $0).presence }
            // The best cut leaves the frames that favor each line on its own side.
            var total = -gains.reduce(0, +), best = -Double.infinity
            for (index, frame) in shared.enumerated() {
                if -total > best { (best, cut) = (-total, frame.timestampMs) }
                total += 2 * gains[index]
            }
        } else if previous.template != nil {
            cut = min(previous.cue.endMs, to)
        }
        previous.cue.endMs = max(previous.cue.startMs + 1, min(previous.cue.endMs, cut))
        next.cue.startMs = min(next.cue.endMs - 1, max(next.cue.startMs, cut))
    }
}

private extension ClusteredCue {
    mutating func setExactTimes(_ start: Int, _ end: Int) {
        (startMs, endMs, hasExactTimes) = (start, end, true)
    }
}
