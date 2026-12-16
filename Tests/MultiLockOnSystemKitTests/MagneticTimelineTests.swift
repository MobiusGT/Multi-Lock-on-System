import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("12-12 Magnetic Timeline: speech edges, snap priority and multi-cue drags")
struct MagneticTimelineTests {
    private static let bucketMs = AudioWaveformDetailWindow.defaultBucketDurationMs

    /// 4 ms RMS buckets: a deterministic low noise floor with `blocks` of speech and `clicks` spikes.
    private static func levels(
        durationMs: Int,
        blocks: [(startMs: Int, endMs: Int, level: Float)],
        clicks: [(atMs: Int, buckets: Int, level: Float)] = []
    ) -> [Float] {
        let count = Int(Double(durationMs) / bucketMs)
        var out = (0..<count).map { 0.01 + 0.004 * Float(($0 * 7) % 5) / 4 }
        for block in blocks {
            let lo = Int(Double(block.startMs) / bucketMs)
            let hi = min(count, Int(Double(block.endMs) / bucketMs))
            for index in lo..<hi {
                // Syllable ripple so speech is not a flat plateau.
                out[index] = block.level * (0.75 + 0.25 * Float(abs(sin(Double(index) * 0.35))))
            }
        }
        for click in clicks {
            let lo = Int(Double(click.atMs) / bucketMs)
            for index in lo..<min(count, lo + click.buckets) { out[index] = click.level }
        }
        return out
    }

    private static func cue(
        _ start: Int, _ end: Int, lane: MagneticTimelineLane = .bottom, id: UUID = UUID()
    ) -> MagneticTimelineCue {
        MagneticTimelineCue(id: id, startMs: start, endMs: end, lane: lane, label: "line")
    }

    // MARK: RMS Speech Edges

    @Test("Speech onset and offset land on the block edges from 4 ms RMS buckets")
    func speechEdgesFromBuckets() {
        let levels = Self.levels(durationMs: 6_000, blocks: [(1_000, 2_000, 0.5), (3_500, 4_400, 0.4)])
        let edges = MagneticSpeechEdgeDetector.edges(levels: levels, bucketDurationMs: Self.bucketMs, startMs: 10_000)
        let onsets = edges.filter(\.isOnset).map(\.ms)
        let offsets = edges.filter { !$0.isOnset }.map(\.ms)
        #expect(onsets.count == 2)
        #expect(offsets.count == 2)
        for (found, expected) in zip(onsets, [11_000, 13_500]) { #expect(abs(found - expected) <= 8) }
        for (found, expected) in zip(offsets, [12_000, 14_400]) { #expect(abs(found - expected) <= 8) }
    }

    @Test("Micro-clicks and the noise floor never produce edges")
    func clicksAndNoiseIgnored() {
        let levels = Self.levels(
            durationMs: 6_000, blocks: [(2_000, 3_000, 0.5)],
            clicks: [(500, 2, 0.9), (4_500, 3, 0.8), (5_200, 1, 1.0)]
        )
        let edges = MagneticSpeechEdgeDetector.edges(levels: levels, bucketDurationMs: Self.bucketMs, startMs: 0)
        #expect(edges.count == 2)
        #expect(edges.allSatisfy { abs($0.ms - 2_000) <= 8 || abs($0.ms - 3_000) <= 8 })

        let silence = Self.levels(durationMs: 4_000, blocks: [])
        #expect(MagneticSpeechEdgeDetector.edges(levels: silence, bucketDurationMs: Self.bucketMs, startMs: 0).isEmpty)
    }

    @Test("Short dips inside a phrase are bridged instead of splitting the speech run")
    func shortDipsBridged() {
        let levels = Self.levels(durationMs: 5_000, blocks: [(1_000, 1_800, 0.5), (1_840, 2_600, 0.5)])
        let edges = MagneticSpeechEdgeDetector.edges(levels: levels, bucketDurationMs: Self.bucketMs, startMs: 0)
        #expect(edges.map(\.isOnset) == [true, false])
    }

    @Test("Detail windows feed the detector without re-decoding audio")
    func detailWindowEdges() {
        let rms = Self.levels(durationMs: 4_000, blocks: [(1_000, 2_500, 0.6)])
        let window = AudioWaveformDetailWindow(
            startMs: 20_000, endMs: 24_000, bucketDurationMs: Self.bucketMs, peaks: rms.map { min(1, $0 * 1.4) },
            rms: rms, sourceKind: .synthetic, mediaIdentity: "test"
        )
        let edges = MagneticSpeechEdgeDetector.edges(in: window)
        #expect(edges.count == 2)
        #expect(abs((edges.first?.ms ?? 0) - 21_000) <= 8)
    }

    // MARK: Snap Resolution

    @Test("Closest target wins; equal distances follow shotCut > chapter > neighbor > speechEdge")
    func snapPriority() {
        let settings = MagneticSnapSettings()
        let tied = [
            MagneticSnapTarget(kind: .speechEdge, ms: 1_050),
            MagneticSnapTarget(kind: .neighbor, ms: 950),
            MagneticSnapTarget(kind: .chapter, ms: 1_050),
            MagneticSnapTarget(kind: .shotCut, ms: 950),
        ]
        #expect(MagneticTimelineEngine.resolve(rawMs: 1_000, targets: tied, settings: settings).appliedTarget?.kind == .shotCut)
        let withoutCut = tied.filter { $0.kind != .shotCut }
        #expect(MagneticTimelineEngine.resolve(rawMs: 1_000, targets: withoutCut, settings: settings).appliedTarget?.kind == .chapter)
        let neighborOrSpeech = tied.filter { $0.kind == .neighbor || $0.kind == .speechEdge }
        #expect(MagneticTimelineEngine.resolve(rawMs: 1_000, targets: neighborOrSpeech, settings: settings).appliedTarget?.kind == .neighbor)

        let closer = [MagneticSnapTarget(kind: .shotCut, ms: 1_100), MagneticSnapTarget(kind: .speechEdge, ms: 1_020)]
        let result = MagneticTimelineEngine.resolve(rawMs: 1_000, targets: closer, settings: settings)
        #expect(result == MagneticSnapResult(snappedMs: 1_020, appliedTarget: closer[1], deltaMs: 20))
    }

    @Test("Disabled classes and out-of-radius targets stay free; neighbors reach 150 ms")
    func snapFilteringAndRadius() {
        let targets = [MagneticSnapTarget(kind: .shotCut, ms: 1_080), MagneticSnapTarget(kind: .speechEdge, ms: 1_100)]
        let noCuts = MagneticSnapSettings(enabledKinds: [.speechEdge, .neighbor, .chapter])
        #expect(MagneticTimelineEngine.resolve(rawMs: 1_000, targets: targets, settings: noCuts).snappedMs == 1_100)
        let none = MagneticSnapSettings(enabledKinds: [])
        #expect(MagneticTimelineEngine.resolve(rawMs: 1_000, targets: targets, settings: none) == .free(1_000))

        let far = [MagneticSnapTarget(kind: .shotCut, ms: 1_140), MagneticSnapTarget(kind: .neighbor, ms: 1_140)]
        #expect(MagneticTimelineEngine.resolve(rawMs: 1_000, targets: far, settings: MagneticSnapSettings()).appliedTarget?.kind == .neighbor)
        let tooFar = [MagneticSnapTarget(kind: .neighbor, ms: 1_151)]
        #expect(MagneticTimelineEngine.resolve(rawMs: 1_000, targets: tooFar, settings: MagneticSnapSettings()).appliedTarget == nil)
    }

    @Test("Option bypass returns the exact unsnapped milliseconds")
    func optionBypass() {
        let targets = [MagneticSnapTarget(kind: .shotCut, ms: 1_003)]
        let bypassed = MagneticTimelineEngine.resolve(rawMs: 1_000, targets: targets, settings: MagneticSnapSettings(), bypass: true)
        #expect(bypassed.snappedMs == 1_000)
        #expect(bypassed.appliedTarget == nil)
        #expect(bypassed.isBypassed)

        let cue = Self.cue(2_000, 3_000)
        let context = MagneticSnapContext(shotCutMs: [1_990])
        let trim = MagneticTimelineEngine.trimStart(cue, proposedStartMs: 1_973, context: context,
                                                    settings: MagneticSnapSettings(), bypass: true)
        #expect(trim.updates.first?.startMs == 1_973)
        #expect(trim.snap.isBypassed)
    }

    // MARK: Trim

    @Test("Start and end trims snap to targets and clamp to 100 ms minimum duration and >= 0")
    func trimSnapAndClamp() {
        let cue = Self.cue(1_000, 2_000)
        let context = MagneticSnapContext(shotCutMs: [880], speechEdgeMs: [2_210])
        let settings = MagneticSnapSettings()

        let start = MagneticTimelineEngine.trimStart(cue, proposedStartMs: 900, context: context, settings: settings)
        #expect(start.updates == [MagneticCueUpdate(id: cue.id, startMs: 880, endMs: 2_000)])
        #expect(start.snap.appliedTarget?.kind == .shotCut)

        let end = MagneticTimelineEngine.trimEnd(cue, proposedEndMs: 2_250, context: context, settings: settings)
        #expect(end.updates == [MagneticCueUpdate(id: cue.id, startMs: 1_000, endMs: 2_210)])
        #expect(end.snap.appliedTarget?.kind == .speechEdge)

        let collapsed = MagneticTimelineEngine.trimStart(cue, proposedStartMs: 1_990, context: context, settings: settings)
        #expect(collapsed.updates.first?.startMs == 1_900)
        let collapsedEnd = MagneticTimelineEngine.trimEnd(cue, proposedEndMs: 600, context: context, settings: settings)
        #expect(collapsedEnd.updates.first?.endMs == 1_100)

        let early = Self.cue(300, 900)
        let negative = MagneticTimelineEngine.trimStart(early, proposedStartMs: -400, context: MagneticSnapContext(), settings: settings)
        #expect(negative.updates.first?.startMs == 0)
    }

    @Test("Trims never overlap a same-lane neighbor but may cross a Top \\an8 cue")
    func trimLaneClamping() {
        let previous = Self.cue(0, 950)
        let top = Self.cue(500, 1_800, lane: .top)
        let cue = Self.cue(1_000, 2_000)
        let next = Self.cue(2_400, 3_000)
        let context = MagneticSnapContext(cues: [previous, top, cue, next])
        let settings = MagneticSnapSettings(enabledKinds: [])

        let start = MagneticTimelineEngine.trimStart(cue, proposedStartMs: 600, context: context, settings: settings)
        #expect(start.updates.first?.startMs == 950)
        let end = MagneticTimelineEngine.trimEnd(cue, proposedEndMs: 2_900, context: context, settings: settings)
        #expect(end.updates.first?.endMs == 2_400)

        let topTrim = MagneticTimelineEngine.trimStart(top, proposedStartMs: 100, context: context, settings: settings)
        #expect(topTrim.updates.first?.startMs == 100)
    }

    @Test("Neighbor snapping closes a micro-gap on the same lane only")
    func neighborSnapClosesMicroGap() {
        let previous = Self.cue(0, 900)
        let cue = Self.cue(1_000, 2_000)
        let topNeighbor = Self.cue(0, 980, lane: .top)
        let context = MagneticSnapContext(cues: [previous, cue, topNeighbor])
        let result = MagneticTimelineEngine.trimStart(cue, proposedStartMs: 1_020, context: context, settings: MagneticSnapSettings())
        #expect(result.updates.first?.startMs == 900)
        #expect(result.snap.appliedTarget == MagneticSnapTarget(kind: .neighbor, ms: 900))
    }

    // MARK: Move Block

    @Test("Whole-block move keeps the exact duration while snapping the closer edge")
    func moveSnapsLeadingOrTrailing() {
        let cue = Self.cue(1_000, 2_300)
        let settings = MagneticSnapSettings()

        let leading = MagneticTimelineEngine.move(cue, deltaMs: 500, context: MagneticSnapContext(shotCutMs: [1_530, 2_900]), settings: settings)
        #expect(leading.updates == [MagneticCueUpdate(id: cue.id, startMs: 1_530, endMs: 2_830)])
        #expect(leading.guideMs == 1_530)

        let trailing = MagneticTimelineEngine.move(cue, deltaMs: 500, context: MagneticSnapContext(speechEdgeMs: [2_810]), settings: settings)
        #expect(trailing.updates == [MagneticCueUpdate(id: cue.id, startMs: 1_510, endMs: 2_810)])
        #expect(trailing.snap.appliedTarget?.kind == .speechEdge)

        let both = MagneticTimelineEngine.move(cue, deltaMs: 500, context: MagneticSnapContext(shotCutMs: [1_560], speechEdgeMs: [2_790]), settings: settings)
        #expect(both.updates.first.map { $0.endMs - $0.startMs } == 1_300)
        #expect(both.updates.first?.endMs == 2_790)
    }

    @Test("Moves clamp inside same-lane neighbors and >= 0 while preserving duration")
    func moveClamping() {
        let previous = Self.cue(0, 800)
        let cue = Self.cue(1_000, 1_500)
        let next = Self.cue(2_000, 2_600)
        let top = Self.cue(1_600, 2_400, lane: .top)
        let context = MagneticSnapContext(cues: [previous, cue, next, top])
        let settings = MagneticSnapSettings(enabledKinds: [])

        let later = MagneticTimelineEngine.move(cue, deltaMs: 900, context: context, settings: settings)
        #expect(later.updates == [MagneticCueUpdate(id: cue.id, startMs: 1_500, endMs: 2_000)])
        let earlier = MagneticTimelineEngine.move(cue, deltaMs: -900, context: context, settings: settings)
        #expect(earlier.updates == [MagneticCueUpdate(id: cue.id, startMs: 800, endMs: 1_300)])

        let lone = Self.cue(200, 700)
        let floor = MagneticTimelineEngine.move(lone, deltaMs: -1_000, context: MagneticSnapContext(cues: [lone]), settings: settings)
        #expect(floor.updates == [MagneticCueUpdate(id: lone.id, startMs: 0, endMs: 500)])
    }

    // MARK: Chained Boundary

    @Test("⇧-chained trim moves previous end and next start together without gaps or overlap")
    func chainedBoundaryTrim() throws {
        let previous = Self.cue(0, 1_000)
        let next = Self.cue(1_080, 2_000)
        let other = Self.cue(1_000, 1_500, lane: .top)
        let cues = [previous, next, other]

        let pair = try #require(MagneticTimelineEngine.chainPair(for: next, edge: .start, cues: cues))
        #expect(pair.previous.id == previous.id && pair.next.id == next.id)
        #expect(MagneticTimelineEngine.chainPair(for: previous, edge: .end, cues: cues)?.next.id == next.id)
        #expect(MagneticTimelineEngine.chainPair(for: Self.cue(5_000, 6_000), edge: .start, cues: cues) == nil)

        let context = MagneticSnapContext(shotCutMs: [1_210], cues: cues)
        let result = MagneticTimelineEngine.solve(
            mode: .chainedBoundary, cue: next, chain: pair, deltaMs: 250, context: context,
            settings: MagneticSnapSettings(), bypass: false
        )
        #expect(result.updates == [
            MagneticCueUpdate(id: previous.id, startMs: 0, endMs: 1_210),
            MagneticCueUpdate(id: next.id, startMs: 1_210, endMs: 2_000),
        ])
        #expect(result.snap.appliedTarget?.kind == .shotCut)

        let clamped = MagneticTimelineEngine.chainedTrim(
            previous: previous, next: next, proposedBoundaryMs: 5_000, context: MagneticSnapContext(),
            settings: MagneticSnapSettings()
        )
        #expect(clamped.updates.last == MagneticCueUpdate(id: next.id, startMs: 1_900, endMs: 2_000))
        #expect(clamped.updates.first?.endMs == 1_900)
    }

    // MARK: Hit Testing & Commit

    @Test("Hit testing maps edges to trims and the middle to a move on the matching lane")
    func hitTesting() {
        let cue = Self.cue(1_000, 2_000)
        let viewport = WaveformViewport(startMs: 0, spanMs: 4_000)
        let width = 400.0
        #expect(MagneticTimelineEngine.hit(x: 101, lane: .bottom, cues: [cue], viewport: viewport, width: width)?.mode == .trimStart)
        #expect(MagneticTimelineEngine.hit(x: 198, lane: .bottom, cues: [cue], viewport: viewport, width: width)?.mode == .trimEnd)
        #expect(MagneticTimelineEngine.hit(x: 150, lane: .bottom, cues: [cue], viewport: viewport, width: width)?.mode == .move)
        #expect(MagneticTimelineEngine.hit(x: 150, lane: .top, cues: [cue], viewport: viewport, width: width) == nil)
        #expect(MagneticTimelineEngine.hit(x: 300, lane: .bottom, cues: [cue], viewport: viewport, width: width) == nil)
        #expect(viewport.deltaMs(forPoints: 25, width: width) == 250)
    }

    @Test("Only changed cues are committed")
    func changedUpdatesOnly() {
        let a = Self.cue(0, 1_000)
        let b = Self.cue(1_000, 2_000)
        let result = MagneticEditResult(
            updates: [MagneticCueUpdate(id: a.id, startMs: 0, endMs: 1_000), MagneticCueUpdate(id: b.id, startMs: 1_100, endMs: 2_000)],
            snap: .free(1_100), guideMs: 1_100
        )
        #expect(MagneticTimelineEngine.changedUpdates(result, original: [a, b]) == [MagneticCueUpdate(id: b.id, startMs: 1_100, endMs: 2_000)])
    }

    @Test("Chapter boundaries flatten to unique sorted snap targets")
    func chapterBoundaries() {
        let chapters = [
            MediaChapter(id: 0, title: "Opening", startMs: 0, endMs: 90_000),
            MediaChapter(id: 1, title: "Part A", startMs: 90_000, endMs: 600_000),
        ]
        #expect(MagneticSnapContext.chapterBoundaries(chapters) == [0, 90_000, 600_000])
    }
}
