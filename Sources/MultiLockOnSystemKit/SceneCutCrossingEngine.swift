/// How far a dialogue line reaches into the scene before or after it.
public struct SceneCutCrossing: Equatable, Hashable, Sendable {
    public struct Edge: Equatable, Hashable, Sendable {
        public let cutMs: Int
        public let frames: Int
        public let overshootMs: Int

        fileprivate var distance: String {
            "\(frames) \(frames == 1 ? "frame" : "frames") (\(overshootMs) ms)"
        }
    }

    public let start: Edge?
    public let end: Edge?

    public var badgeTitle: String {
        switch (start, end) {
        case let (start?, end?): "Cut +\(start.frames)f/+\(end.frames)f"
        case let (start?, nil): "Start +\(start.frames)f"
        case let (nil, end?): "End +\(end.frames)f"
        case (nil, nil): ""
        }
    }

    public var helpText: String {
        [start.map { "The line starts \($0.distance) before a scene cut." },
         end.map { "The line ends \($0.distance) after a scene cut." }]
            .compactMap(\.self).joined(separator: "\n")
    }

    public func snappedTimes(
        startMs: Int, endMs: Int, minStartMs: Int, maxEndMs: Int, minDurationMs: Int = 100
    ) -> (startMs: Int, endMs: Int)? {
        let lower = max(startMs, minStartMs, start?.cutMs ?? startMs)
        let upper = min(endMs, maxEndMs, end?.cutMs ?? endMs)
        guard lower < upper, upper - lower >= minDurationMs, lower != startMs || upper != endMs else { return nil }
        return (lower, upper)
    }
}

public enum SceneCutCrossingEngine {
    public static let defaultMaxFrames = 5

    /// Shared by the list snapshot and the fresh check before a timing edit.
    public static func dialogueRange(
        startMs: Int, endMs: Int, isTaggedSign: Bool, isTypeset: Bool, isNoise: Bool
    ) -> Range<Int>? {
        guard !isTaggedSign, !isTypeset, !isNoise, endMs > startMs else { return nil }
        return startMs..<endMs
    }

    /// Pass the sorted times from SceneCutSnapper.majorCuts. Only the first and last interior cuts can qualify.
    public static func crossing(
        startMs: Int, endMs: Int, majorCutsMs: [Int], timeline: VideoFrameTimeline, maxFrames: Int = defaultMaxFrames
    ) -> SceneCutCrossing? {
        guard endMs > startMs, !majorCutsMs.isEmpty, maxFrames > 0 else { return nil }
        func normalized(_ cut: Int) -> Int {
            timeline.isExact ? timeline.startMs(ofFrame: timeline.nearestStart(toMs: cut)) : cut
        }
        func partition(_ belongsBefore: (Int) -> Bool) -> Int {
            var low = 0, high = majorCutsMs.count
            while low < high {
                let mid = low + (high - low) / 2
                if belongsBefore(majorCutsMs[mid]) { low = mid + 1 } else { high = mid }
            }
            return low
        }
        var first = partition { $0 <= startMs }
        var limit = partition { $0 < endMs }
        guard first < limit else { return nil }
        // FFmpeg may round several cuts onto a boundary. Only then search the normalized times.
        if timeline.isExact {
            if normalized(majorCutsMs[first]) <= startMs { first = partition { normalized($0) <= startMs } }
            if normalized(majorCutsMs[limit - 1]) >= endMs { limit = partition { normalized($0) < endMs } }
        }
        guard first < limit else { return nil }

        func edge(_ index: Int, from boundary: Int) -> SceneCutCrossing.Edge? {
            let cut = normalized(majorCutsMs[index]), delta = abs(cut - boundary)
            let frames: Int
            if timeline.isExact {
                frames = abs(timeline.frameIndex(atMs: cut) - timeline.nearestStart(toMs: boundary))
            } else {
                let frameMs = 1_000 / timeline.rate.fps
                let count = (Double(delta) / frameMs).rounded()
                guard count <= Double(maxFrames) else { return nil }
                frames = Int(count) // Less than half a frame is rounding of the times, not a crossing.
            }
            guard (1...maxFrames).contains(frames) else { return nil }
            return .init(cutMs: cut, frames: frames, overshootMs: delta)
        }
        var start = edge(first, from: startMs), end = edge(limit - 1, from: endMs)
        if let a = start, let b = end, a.cutMs == b.cutMs {
            if a.overshootMs <= b.overshootMs { end = nil } else { start = nil }
        }
        guard start != nil || end != nil else { return nil }
        return SceneCutCrossing(start: start, end: end)
    }
}
