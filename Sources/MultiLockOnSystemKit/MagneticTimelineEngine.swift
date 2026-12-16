import Foundation

// MARK: - 12-12 Magnetic Timeline: Snap Targets

/// The four magnetic target classes a dragged cue edge can lock onto.
/// `CaseIterable` order is the deterministic tie-break priority: shot cut, chapter, neighbor, speech edge.
public enum MagneticSnapKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case shotCut
    case chapter
    case neighbor
    case speechEdge

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .shotCut: "Shot Cut"
        case .chapter: "Chapter"
        case .neighbor: "Neighbor"
        case .speechEdge: "Speech Edge"
        }
    }

    /// Plural label for the Snap Settings checkboxes.
    public var settingsTitle: String {
        switch self {
        case .shotCut: "Shot Cuts"
        case .chapter: "Chapters"
        case .neighbor: "Neighbors"
        case .speechEdge: "Speech Edges"
        }
    }

    /// Lower wins when two targets sit at the same distance.
    public var priority: Int {
        switch self {
        case .shotCut: 0
        case .chapter: 1
        case .neighbor: 2
        case .speechEdge: 3
        }
    }
}

public struct MagneticSnapTarget: Equatable, Hashable, Sendable {
    public var kind: MagneticSnapKind
    public var ms: Int

    public init(kind: MagneticSnapKind, ms: Int) {
        self.kind = kind
        self.ms = ms
    }
}

/// The outcome of one snap query. `appliedTarget == nil` means the edge stayed free (no target in
/// range, a disabled class, a clamp that rejected the target, or the Option bypass).
public struct MagneticSnapResult: Equatable, Sendable {
    public var snappedMs: Int
    public var appliedTarget: MagneticSnapTarget?
    /// `snappedMs − rawMs`.
    public var deltaMs: Int
    public var isBypassed: Bool

    public init(snappedMs: Int, appliedTarget: MagneticSnapTarget?, deltaMs: Int, isBypassed: Bool = false) {
        self.snappedMs = snappedMs
        self.appliedTarget = appliedTarget
        self.deltaMs = deltaMs
        self.isBypassed = isBypassed
    }

    public static func free(_ ms: Int, bypassed: Bool = false) -> MagneticSnapResult {
        MagneticSnapResult(snappedMs: ms, appliedTarget: nil, deltaMs: 0, isBypassed: bypassed)
    }
}

/// Which classes are on and how far each one reaches.
public struct MagneticSnapSettings: Equatable, Codable, Sendable {
    public static let defaultRadiusMs = 120
    /// Neighbor edges reach a little further so `< 150 ms` micro-gaps close in one gesture.
    public static let defaultNeighborRadiusMs = 150

    public var enabledKinds: Set<MagneticSnapKind>
    public var radiusMs: Int
    public var neighborRadiusMs: Int

    public init(
        enabledKinds: Set<MagneticSnapKind> = Set(MagneticSnapKind.allCases),
        radiusMs: Int = defaultRadiusMs,
        neighborRadiusMs: Int = defaultNeighborRadiusMs
    ) {
        self.enabledKinds = enabledKinds
        self.radiusMs = max(0, radiusMs)
        self.neighborRadiusMs = max(0, neighborRadiusMs)
    }

    public func isEnabled(_ kind: MagneticSnapKind) -> Bool { enabledKinds.contains(kind) }

    public func radius(for kind: MagneticSnapKind) -> Int {
        kind == .neighbor ? neighborRadiusMs : radiusMs
    }
}

// MARK: - Timeline Cues & Lanes

/// Cues on different lanes never clamp against each other (`Bottom` dialogue vs. `Top \an8` / signs).
public enum MagneticTimelineLane: String, CaseIterable, Codable, Sendable {
    case bottom
    case top

    public var title: String {
        switch self {
        case .bottom: "Bottom"
        case .top: "Top (\\an8)"
        }
    }
}

public struct MagneticTimelineCue: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var lane: MagneticTimelineLane
    public var label: String
    public var isWarning: Bool

    public init(
        id: UUID,
        startMs: Int,
        endMs: Int,
        lane: MagneticTimelineLane = .bottom,
        label: String = "",
        isWarning: Bool = false
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = max(startMs, endMs)
        self.lane = lane
        self.label = label
        self.isWarning = isWarning
    }

    public var durationMs: Int { max(0, endMs - startMs) }

    /// Visible characters per second (whitespace and line breaks excluded).
    public var charactersPerSecond: Double {
        guard durationMs > 0 else { return 0 }
        let count = label.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        return Double(count) / (Double(durationMs) / 1000)
    }
}

/// One committed cue range from a drag. Hosts apply every update of a gesture as one undo step.
public struct MagneticCueUpdate: Equatable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int

    public init(id: UUID, startMs: Int, endMs: Int) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
    }
}

public enum MagneticTimelineEditMode: String, Equatable, Sendable {
    case trimStart
    case trimEnd
    case move
    /// `⇧`-drag on a shared or near-touching boundary: previous end and next start move as one edge.
    case chainedBoundary

    public var title: String {
        switch self {
        case .trimStart: "Trim Start"
        case .trimEnd: "Trim End"
        case .move: "Move Block"
        case .chainedBoundary: "Chained Boundary"
        }
    }
}

/// The live (and final) state of one drag: the cue ranges to draw and the snap to show.
public struct MagneticEditResult: Equatable, Sendable {
    public var updates: [MagneticCueUpdate]
    public var snap: MagneticSnapResult
    /// The edge position the guide line is drawn at.
    public var guideMs: Int

    public init(updates: [MagneticCueUpdate], snap: MagneticSnapResult, guideMs: Int) {
        self.updates = updates
        self.snap = snap
        self.guideMs = guideMs
    }
}

/// Every candidate the solver may snap to, gathered once per drag.
public struct MagneticSnapContext: Equatable, Sendable {
    public var shotCutMs: [Int]
    public var speechEdgeMs: [Int]
    public var chapterBoundaryMs: [Int]
    public var cues: [MagneticTimelineCue]

    public init(
        shotCutMs: [Int] = [],
        speechEdgeMs: [Int] = [],
        chapterBoundaryMs: [Int] = [],
        cues: [MagneticTimelineCue] = []
    ) {
        self.shotCutMs = shotCutMs
        self.speechEdgeMs = speechEdgeMs
        self.chapterBoundaryMs = chapterBoundaryMs
        self.cues = cues
    }

    /// Flattens chapter starts and ends into unique boundary timestamps.
    public static func chapterBoundaries(_ chapters: [MediaChapter]) -> [Int] {
        Array(Set(chapters.flatMap { [$0.startMs, $0.endMs] }.filter { $0 >= 0 })).sorted()
    }
}

// MARK: - RMS Speech Onset / Offset Edges

public struct MagneticSpeechEdge: Equatable, Sendable {
    public var ms: Int
    public var isOnset: Bool

    public init(ms: Int, isOnset: Bool) {
        self.ms = ms
        self.isOnset = isOnset
    }
}

/// Deterministic speech-energy edges straight from the `~4 ms` Peak + RMS buckets of
/// ``AudioWaveformDetailWindow`` (no extra audio decode). A centered moving average, an adaptive
/// noise floor (low percentile) and a two-threshold hysteresis keep micro-clicks and room tone out.
public enum MagneticSpeechEdgeDetector {
    public struct Configuration: Equatable, Sendable {
        /// Centered moving-average width.
        public var smoothingMs: Double
        /// Percentile of smoothed energy treated as the noise floor.
        public var floorPercentile: Double
        /// Percentile treated as the loud speech reference.
        public var peakPercentile: Double
        /// Rising threshold as a fraction of `peak − floor` above the floor.
        public var onsetRatio: Float
        /// Falling threshold (lower than onset: hysteresis).
        public var offsetRatio: Float
        /// A window whose loud reference sits this close to the floor has no speech.
        public var minimumDynamicRange: Float
        /// Runs shorter than this are clicks, not speech.
        public var minimumSpeechMs: Double
        /// Dips shorter than this inside a phrase are bridged.
        public var minimumGapMs: Double

        public init(
            smoothingMs: Double = 20,
            floorPercentile: Double = 0.2,
            peakPercentile: Double = 0.95,
            onsetRatio: Float = 0.25,
            offsetRatio: Float = 0.12,
            minimumDynamicRange: Float = 0.03,
            minimumSpeechMs: Double = 80,
            minimumGapMs: Double = 80
        ) {
            self.smoothingMs = max(0, smoothingMs)
            self.floorPercentile = min(max(0, floorPercentile), 1)
            self.peakPercentile = min(max(0, peakPercentile), 1)
            self.onsetRatio = onsetRatio
            self.offsetRatio = min(offsetRatio, onsetRatio)
            self.minimumDynamicRange = max(0, minimumDynamicRange)
            self.minimumSpeechMs = max(0, minimumSpeechMs)
            self.minimumGapMs = max(0, minimumGapMs)
        }
    }

    /// Edges for a cached detail window. Peak-only windows (coarse fallback) read their peaks.
    public static func edges(
        in window: AudioWaveformDetailWindow,
        configuration: Configuration = Configuration()
    ) -> [MagneticSpeechEdge] {
        edges(
            levels: window.hasRMS ? window.rms : window.peaks,
            bucketDurationMs: window.bucketDurationMs,
            startMs: window.startMs,
            configuration: configuration
        )
    }

    public static func edges(
        levels: [Float],
        bucketDurationMs: Double,
        startMs: Int,
        configuration: Configuration = Configuration()
    ) -> [MagneticSpeechEdge] {
        guard !levels.isEmpty, bucketDurationMs > 0, bucketDurationMs.isFinite else { return [] }
        let radius = max(0, Int((configuration.smoothingMs / bucketDurationMs / 2).rounded()))
        let smoothed = smooth(levels, radius: radius)
        let sorted = smoothed.sorted()
        let floor = percentile(sorted, configuration.floorPercentile)
        let loud = percentile(sorted, configuration.peakPercentile)
        let range = loud - floor
        guard range >= configuration.minimumDynamicRange else { return [] }
        let onThreshold = floor + configuration.onsetRatio * range
        let offThreshold = floor + configuration.offsetRatio * range

        // Hysteresis runs over [startBucket, endBucket).
        var runs: [(start: Int, end: Int)] = []
        var runStart: Int?
        for (index, level) in smoothed.enumerated() {
            if let start = runStart {
                if level < offThreshold {
                    runs.append((start, index))
                    runStart = nil
                }
            } else if level >= onThreshold {
                // Walk back to where energy left the falling threshold, so the onset is not late.
                var back = index
                while back > 0, smoothed[back - 1] >= offThreshold, runs.last.map({ back - 1 >= $0.end }) ?? true {
                    back -= 1
                }
                runStart = back
            }
        }
        if let start = runStart { runs.append((start, smoothed.count)) }

        // Bridge short dips, then drop click-length runs.
        let minGap = Int((configuration.minimumGapMs / bucketDurationMs).rounded())
        var merged: [(start: Int, end: Int)] = []
        for run in runs {
            if let last = merged.last, run.start - last.end < minGap {
                merged[merged.count - 1].end = run.end
            } else {
                merged.append(run)
            }
        }
        let minRun = Int((configuration.minimumSpeechMs / bucketDurationMs).rounded(.up))
        let raw = levels.map { $0.isFinite ? max(0, $0) : 0 }
        let reach = 2 * radius + 1
        var edges: [MagneticSpeechEdge] = []
        for run in merged where run.end - run.start >= minRun {
            // Smoothing blurs a step by `radius` buckets each way; the first and last raw buckets
            // above the falling threshold inside that blur put the edge back on the true step.
            let onsetBucket = (run.start..<min(run.end, run.start + reach)).first { raw[$0] >= offThreshold } ?? run.start
            let lastLoud = (max(run.start, run.end - reach)..<run.end).last { raw[$0] >= offThreshold }
            let offsetBucket = lastLoud.map { $0 + 1 } ?? run.end
            let onset = startMs + Int((Double(onsetBucket) * bucketDurationMs).rounded())
            let offset = startMs + Int((Double(offsetBucket) * bucketDurationMs).rounded())
            if run.start > 0 { edges.append(MagneticSpeechEdge(ms: onset, isOnset: true)) }
            if run.end < smoothed.count { edges.append(MagneticSpeechEdge(ms: offset, isOnset: false)) }
        }
        return edges
    }

    private static func smooth(_ levels: [Float], radius: Int) -> [Float] {
        guard radius > 0, levels.count > 1 else { return levels.map { $0.isFinite ? max(0, $0) : 0 } }
        let clean = levels.map { $0.isFinite ? max(0, $0) : 0 }
        var prefix = [Double](repeating: 0, count: clean.count + 1)
        for (index, value) in clean.enumerated() { prefix[index + 1] = prefix[index] + Double(value) }
        return clean.indices.map { index in
            let lo = max(0, index - radius)
            let hi = min(clean.count, index + radius + 1)
            return Float((prefix[hi] - prefix[lo]) / Double(hi - lo))
        }
    }

    private static func percentile(_ sorted: [Float], _ fraction: Double) -> Float {
        guard !sorted.isEmpty else { return 0 }
        let index = Int((Double(sorted.count - 1) * fraction).rounded())
        return sorted[min(max(0, index), sorted.count - 1)]
    }
}

// MARK: - Shared Time Axis Helpers

public extension WaveformViewport {
    /// Unclamped milliseconds for a pointer travel of `points` across `width` (drag deltas).
    func deltaMs(forPoints points: Double, width: Double) -> Int {
        guard width > 0, points.isFinite else { return 0 }
        return Int((points / width * Double(spanMs)).rounded())
    }
}

/// What a press on the lane landed on.
public struct MagneticTimelineHit: Equatable, Sendable {
    public var cueID: UUID
    public var mode: MagneticTimelineEditMode
}

// MARK: - Solver

/// Pure, hardware-free magnetic snap and multi-cue drag solver on the normalized 0-based timeline.
public enum MagneticTimelineEngine {
    public static let minimumCueDurationMs = 100
    /// Boundaries at most this far apart chain under `⇧`-drag.
    public static let chainToleranceMs = 150
    /// Edge grab zone in points (clamped to a third of narrow blocks).
    public static let edgeHandleWidthPt: Double = 6

    // MARK: Snap Resolution

    /// Closest enabled target inside its class radius; equal distances fall back to
    /// `shotCut > chapter > neighbor > speechEdge`, then the earlier timestamp. `bypass` (Option) returns `rawMs`.
    public static func resolve(
        rawMs: Int,
        targets: [MagneticSnapTarget],
        settings: MagneticSnapSettings,
        bypass: Bool = false
    ) -> MagneticSnapResult {
        guard !bypass else { return .free(rawMs, bypassed: true) }
        var best: (target: MagneticSnapTarget, distance: Int)?
        for target in targets where settings.isEnabled(target.kind) {
            let distance = abs(target.ms - rawMs)
            guard distance <= settings.radius(for: target.kind) else { continue }
            if let current = best {
                let better = distance < current.distance
                    || (distance == current.distance && target.kind.priority < current.target.kind.priority)
                    || (distance == current.distance && target.kind == current.target.kind && target.ms < current.target.ms)
                if !better { continue }
            }
            best = (target, distance)
        }
        guard let best else { return .free(rawMs) }
        return MagneticSnapResult(snappedMs: best.target.ms, appliedTarget: best.target, deltaMs: best.target.ms - rawMs)
    }

    public enum Edge: Sendable {
        case start
        case end
    }

    /// Targets for one edge of `cue`: shot cuts, speech edges, chapters, and the same-lane neighbor
    /// boundary that edge meets (start → previous end, end → next start). `excluding` drops cues
    /// moving in the same gesture.
    public static func targets(
        for cue: MagneticTimelineCue,
        edge: Edge,
        context: MagneticSnapContext,
        excluding: Set<UUID> = []
    ) -> [MagneticSnapTarget] {
        var targets = context.shotCutMs.map { MagneticSnapTarget(kind: .shotCut, ms: $0) }
        targets += context.chapterBoundaryMs.map { MagneticSnapTarget(kind: .chapter, ms: $0) }
        targets += context.speechEdgeMs.map { MagneticSnapTarget(kind: .speechEdge, ms: $0) }
        let skip = excluding.union([cue.id])
        let bounds = neighborBounds(for: cue, in: context.cues, excluding: skip)
        switch edge {
        case .start:
            if let previous = bounds.previousEnd { targets.append(MagneticSnapTarget(kind: .neighbor, ms: previous)) }
        case .end:
            if let next = bounds.nextStart { targets.append(MagneticSnapTarget(kind: .neighbor, ms: next)) }
        }
        return targets
    }

    /// Same-lane previous end and next start around `cue`. Pre-existing overlaps never force a jump:
    /// a previous end past the cue start reports the cue start, and likewise for the next start.
    public static func neighborBounds(
        for cue: MagneticTimelineCue,
        in cues: [MagneticTimelineCue],
        excluding: Set<UUID> = []
    ) -> (previousEnd: Int?, nextStart: Int?) {
        var previousEnd: Int?
        var nextStart: Int?
        for other in cues where other.lane == cue.lane && other.id != cue.id && !excluding.contains(other.id) {
            if other.startMs < cue.startMs || (other.startMs == cue.startMs && other.endMs <= cue.startMs) {
                previousEnd = max(previousEnd ?? Int.min, min(other.endMs, cue.startMs))
            } else {
                nextStart = min(nextStart ?? Int.max, max(other.startMs, cue.endMs))
            }
        }
        return (previousEnd, nextStart)
    }

    // MARK: Trim

    public static func trimStart(
        _ cue: MagneticTimelineCue,
        proposedStartMs: Int,
        context: MagneticSnapContext,
        settings: MagneticSnapSettings,
        bypass: Bool = false
    ) -> MagneticEditResult {
        let snap = resolve(rawMs: proposedStartMs, targets: targets(for: cue, edge: .start, context: context),
                           settings: settings, bypass: bypass)
        let bounds = neighborBounds(for: cue, in: context.cues)
        let lower = max(0, bounds.previousEnd ?? 0)
        let upper = cue.endMs - minimumCueDurationMs
        guard lower <= upper else { return unchanged(cue, guideMs: cue.startMs, bypass: bypass) }
        let clamped = min(max(snap.snappedMs, lower), upper)
        let applied = clamped == snap.snappedMs ? snap : .free(clamped, bypassed: bypass)
        return MagneticEditResult(
            updates: [MagneticCueUpdate(id: cue.id, startMs: clamped, endMs: cue.endMs)],
            snap: applied, guideMs: clamped
        )
    }

    public static func trimEnd(
        _ cue: MagneticTimelineCue,
        proposedEndMs: Int,
        context: MagneticSnapContext,
        settings: MagneticSnapSettings,
        bypass: Bool = false
    ) -> MagneticEditResult {
        let snap = resolve(rawMs: proposedEndMs, targets: targets(for: cue, edge: .end, context: context),
                           settings: settings, bypass: bypass)
        let bounds = neighborBounds(for: cue, in: context.cues)
        let lower = cue.startMs + minimumCueDurationMs
        let upper = bounds.nextStart ?? Int.max
        guard lower <= upper else { return unchanged(cue, guideMs: cue.endMs, bypass: bypass) }
        let clamped = min(max(snap.snappedMs, lower), upper)
        let applied = clamped == snap.snappedMs ? snap : .free(clamped, bypassed: bypass)
        return MagneticEditResult(
            updates: [MagneticCueUpdate(id: cue.id, startMs: cue.startMs, endMs: clamped)],
            snap: applied, guideMs: clamped
        )
    }

    // MARK: Move Block

    /// Shifts the whole cue by `deltaMs`, keeping its exact duration. The leading or trailing edge,
    /// whichever lands closer to an enabled target, snaps; the shift then clamps inside the same-lane
    /// neighbors and `>= 0`. A clamp that breaks the snap reports the block as free.
    public static func move(
        _ cue: MagneticTimelineCue,
        deltaMs: Int,
        context: MagneticSnapContext,
        settings: MagneticSnapSettings,
        bypass: Bool = false
    ) -> MagneticEditResult {
        let duration = cue.durationMs
        let proposedStart = cue.startMs + deltaMs
        let proposedEnd = cue.endMs + deltaMs
        let lead = resolve(rawMs: proposedStart, targets: targets(for: cue, edge: .start, context: context),
                           settings: settings, bypass: bypass)
        let trail = resolve(rawMs: proposedEnd, targets: targets(for: cue, edge: .end, context: context),
                            settings: settings, bypass: bypass)

        var snap = MagneticSnapResult.free(proposedStart, bypassed: bypass)
        var shift = deltaMs
        var guide = proposedStart
        switch (lead.appliedTarget, trail.appliedTarget) {
        case (.some, .none):
            snap = lead; shift += lead.deltaMs; guide = lead.snappedMs
        case (.none, .some):
            snap = trail; shift += trail.deltaMs; guide = trail.snappedMs
        case (.some(let a), .some(let b)):
            let leadWins = abs(lead.deltaMs) < abs(trail.deltaMs)
                || (abs(lead.deltaMs) == abs(trail.deltaMs) && a.kind.priority <= b.kind.priority)
            let chosen = leadWins ? lead : trail
            snap = chosen; shift += chosen.deltaMs; guide = chosen.snappedMs
        case (.none, .none):
            break
        }

        let bounds = neighborBounds(for: cue, in: context.cues)
        let minShift = max(0, bounds.previousEnd ?? 0) - cue.startMs
        let maxShift = bounds.nextStart.map { $0 - cue.endMs } ?? Int.max
        guard minShift <= maxShift else { return unchanged(cue, guideMs: cue.startMs, bypass: bypass) }
        let clampedShift = min(max(shift, minShift), maxShift)
        if clampedShift != shift {
            snap = .free(cue.startMs + clampedShift, bypassed: bypass)
            guide = cue.startMs + clampedShift
        }
        let start = cue.startMs + clampedShift
        return MagneticEditResult(
            updates: [MagneticCueUpdate(id: cue.id, startMs: start, endMs: start + duration)],
            snap: snap, guideMs: guide
        )
    }

    // MARK: Chained Boundary Trim

    /// The same-lane cue sharing (within ``chainToleranceMs``) the boundary `edge` of `cue` grabs,
    /// returned as `(previous, next)` around that boundary.
    public static func chainPair(
        for cue: MagneticTimelineCue,
        edge: Edge,
        cues: [MagneticTimelineCue]
    ) -> (previous: MagneticTimelineCue, next: MagneticTimelineCue)? {
        let sameLane = cues.filter { $0.lane == cue.lane && $0.id != cue.id }
        switch edge {
        case .start:
            let candidates = sameLane.filter { $0.startMs < cue.startMs && abs(cue.startMs - $0.endMs) <= chainToleranceMs }
            guard let previous = candidates.min(by: { abs(cue.startMs - $0.endMs) < abs(cue.startMs - $1.endMs) })
            else { return nil }
            return (previous, cue)
        case .end:
            let candidates = sameLane.filter { $0.endMs > cue.endMs && abs($0.startMs - cue.endMs) <= chainToleranceMs }
            guard let next = candidates.min(by: { abs($0.startMs - cue.endMs) < abs($1.startMs - cue.endMs) })
            else { return nil }
            return (cue, next)
        }
    }

    /// Moves `previous.endMs` and `next.startMs` together to one magnetic boundary: no gap, no overlap.
    /// Both cues keep `>= minimumCueDurationMs`; neighbors of the pair are not snap targets.
    public static func chainedTrim(
        previous: MagneticTimelineCue,
        next: MagneticTimelineCue,
        proposedBoundaryMs: Int,
        context: MagneticSnapContext,
        settings: MagneticSnapSettings,
        bypass: Bool = false
    ) -> MagneticEditResult {
        var targets = context.shotCutMs.map { MagneticSnapTarget(kind: .shotCut, ms: $0) }
        targets += context.chapterBoundaryMs.map { MagneticSnapTarget(kind: .chapter, ms: $0) }
        targets += context.speechEdgeMs.map { MagneticSnapTarget(kind: .speechEdge, ms: $0) }
        let snap = resolve(rawMs: proposedBoundaryMs, targets: targets, settings: settings, bypass: bypass)
        let lower = max(0, previous.startMs + minimumCueDurationMs)
        let upper = next.endMs - minimumCueDurationMs
        guard lower <= upper else {
            return MagneticEditResult(
                updates: [
                    MagneticCueUpdate(id: previous.id, startMs: previous.startMs, endMs: previous.endMs),
                    MagneticCueUpdate(id: next.id, startMs: next.startMs, endMs: next.endMs),
                ],
                snap: .free(previous.endMs, bypassed: bypass), guideMs: previous.endMs
            )
        }
        let boundary = min(max(snap.snappedMs, lower), upper)
        let applied = boundary == snap.snappedMs ? snap : .free(boundary, bypassed: bypass)
        return MagneticEditResult(
            updates: [
                MagneticCueUpdate(id: previous.id, startMs: previous.startMs, endMs: boundary),
                MagneticCueUpdate(id: next.id, startMs: boundary, endMs: next.endMs),
            ],
            snap: applied, guideMs: boundary
        )
    }

    // MARK: Gesture Dispatch

    /// Solves one drag frame for `mode` with a pointer travel of `deltaMs` from the press.
    /// Chained mode needs the pair from ``chainPair(for:edge:cues:)``.
    public static func solve(
        mode: MagneticTimelineEditMode,
        cue: MagneticTimelineCue,
        chain: (previous: MagneticTimelineCue, next: MagneticTimelineCue)? = nil,
        deltaMs: Int,
        context: MagneticSnapContext,
        settings: MagneticSnapSettings,
        bypass: Bool
    ) -> MagneticEditResult {
        switch mode {
        case .trimStart:
            return trimStart(cue, proposedStartMs: cue.startMs + deltaMs, context: context, settings: settings, bypass: bypass)
        case .trimEnd:
            return trimEnd(cue, proposedEndMs: cue.endMs + deltaMs, context: context, settings: settings, bypass: bypass)
        case .move:
            return move(cue, deltaMs: deltaMs, context: context, settings: settings, bypass: bypass)
        case .chainedBoundary:
            guard let chain else {
                return trimStart(cue, proposedStartMs: cue.startMs + deltaMs, context: context, settings: settings, bypass: bypass)
            }
            return chainedTrim(
                previous: chain.previous, next: chain.next, proposedBoundaryMs: chain.previous.endMs + deltaMs,
                context: context, settings: settings, bypass: bypass
            )
        }
    }

    /// Only the updates that actually changed a cue, for one atomic commit.
    public static func changedUpdates(_ result: MagneticEditResult, original cues: [MagneticTimelineCue]) -> [MagneticCueUpdate] {
        let byID = Dictionary(cues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return result.updates.filter { update in
            guard let cue = byID[update.id] else { return false }
            return cue.startMs != update.startMs || cue.endMs != update.endMs
        }
    }

    // MARK: Hit Testing

    /// Maps a press at `x` on `lane` to a cue part: outer `edgeHandleWidthPt` edges trim, the middle moves.
    /// Selected cues win overlapping hits so a stacked block stays grabbable.
    public static func hit(
        x: Double,
        lane: MagneticTimelineLane,
        cues: [MagneticTimelineCue],
        viewport: WaveformViewport,
        width: Double,
        selectedID: UUID? = nil
    ) -> MagneticTimelineHit? {
        guard width > 0 else { return nil }
        var best: (hit: MagneticTimelineHit, score: Int)?
        for cue in cues where cue.lane == lane {
            let x0 = viewport.x(forMs: cue.startMs, width: width)
            let x1 = viewport.x(forMs: cue.endMs, width: width)
            let handle = min(edgeHandleWidthPt, max(1, (x1 - x0) / 3))
            guard x >= x0 - handle, x <= x1 + handle else { continue }
            let mode: MagneticTimelineEditMode
            if x <= x0 + handle, x - x0 <= x1 - x {
                mode = .trimStart
            } else if x >= x1 - handle {
                mode = .trimEnd
            } else {
                mode = .move
            }
            let inside = x >= x0 && x <= x1
            let score = (cue.id == selectedID ? 0 : 2) + (inside ? 0 : 1)
            if let current = best, current.score <= score { continue }
            best = (MagneticTimelineHit(cueID: cue.id, mode: mode), score)
        }
        return best?.hit
    }

    private static func unchanged(_ cue: MagneticTimelineCue, guideMs: Int, bypass: Bool) -> MagneticEditResult {
        MagneticEditResult(
            updates: [MagneticCueUpdate(id: cue.id, startMs: cue.startMs, endMs: cue.endMs)],
            snap: .free(guideMs, bypassed: bypass), guideMs: guideMs
        )
    }
}
