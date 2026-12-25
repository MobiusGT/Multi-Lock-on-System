import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("19d Timing tools")
struct CueTimingToolsTests {
    private static func line(_ start: Int, _ end: Int, locks: CueLockFlags = [], isDialogue: Bool = true) -> CueTimingSpan {
        CueTimingSpan(id: UUID(), startMs: start, endMs: end, locks: locks, isDialogue: isDialogue)
    }

    private static let film = VideoFrameTimeline(rate: .film)
    /// Ten frames of 40 ms, then ten of 20 ms.
    private static let variable = VideoFrameTimeline(
        frameStartTimes: (0..<10).map { Double($0) * 0.04 } + (0..<10).map { 0.4 + Double($0) * 0.02 }, lastFrameEndTime: 0.6
    )!

    // MARK: Scene cuts

    @Test("Only cuts from 0.30 on count, and a cut without a score is a hard one")
    func majorCuts() {
        let cuts = SceneCutSnapper.majorCuts([
            SceneCutBoundary(timestampMs: 900, visualChangeScore: 0.3), SceneCutBoundary(timestampMs: 200, visualChangeScore: 0.29),
            SceneCutBoundary(timestampMs: 400), SceneCutBoundary(timestampMs: 900, visualChangeScore: 0.8),
        ])
        #expect(cuts == [400, 900])
    }

    @Test("Lead-in and lead-out reach farther on the side where the line gets longer", arguments: [
        // start, end, cut, expected
        (1_000, 3_000, 620, 620...3_000), (1_000, 3_000, 580, 1_000...3_000),
        (1_000, 3_000, 1_290, 1_290...3_000), (1_000, 3_000, 1_310, 1_000...3_000),
        (1_000, 3_000, 3_490, 1_000...3_490), (1_000, 3_000, 3_510, 1_000...3_000),
        (1_000, 3_000, 2_710, 1_000...2_710), (1_000, 3_000, 2_690, 1_000...3_000),
    ])
    func windows(_ start: Int, _ end: Int, _ cut: Int, _ expected: ClosedRange<Int>) {
        let line = Self.line(start, end), plan = SceneCutSnapper().plan([line], selected: [line.id], cutsMs: [cut])
        #expect(plan.changes[line.id] ?? start...end == expected)
    }

    @Test("Snapping again changes nothing")
    func snapTwice() {
        var line = Self.line(1_050, 2_900)
        let cuts = [900, 1_100, 3_050, 3_300]
        let once = SceneCutSnapper().plan([line], selected: [line.id], cutsMs: cuts)
        #expect(once.changes[line.id] == 1_100...3_050)
        (line.startMs, line.endMs) = (1_100, 3_050)
        #expect(SceneCutSnapper().plan([line], selected: [line.id], cutsMs: cuts).changes.isEmpty)
    }

    @Test("A line never moves over its neighbors, and signs do not count as such")
    func neighbors() {
        let before = Self.line(0, 1_000), line = Self.line(1_100, 2_000), after = Self.line(2_050, 3_000)
        let plan = SceneCutSnapper().plan([before, line, after], selected: [line.id], cutsMs: [950, 2_100])
        #expect(plan.changes.isEmpty)
        let signs = [before, after].map { Self.line($0.startMs, $0.endMs, isDialogue: false) }
        #expect(SceneCutSnapper().plan(signs + [line], selected: [line.id], cutsMs: [950, 2_100]).changes[line.id] == 950...2_100)
    }

    @Test("Two lines that touch move to the cut between them together")
    func sharedCut() {
        let first = Self.line(0, 1_100), second = Self.line(1_100, 2_500)
        for cut in [1_050, 1_160] {
            let plan = SceneCutSnapper().plan([second, first], selected: [first.id, second.id], cutsMs: [cut])
            #expect(plan.changes == [first.id: 0...cut, second.id: cut...2_500])
        }
    }

    @Test("A short line does not get shorter")
    func shortLine() {
        let short = Self.line(1_000, 1_400)
        #expect(SceneCutSnapper().plan([short], selected: [short.id], cutsMs: [1_200]).changes.isEmpty)
        let line = Self.line(1_000, 1_700)
        #expect(SceneCutSnapper().plan([line], selected: [line.id], cutsMs: [1_250]).changes.isEmpty)
    }

    @Test("Lines with a timing lock stay and are counted, also by a shift", arguments: [CueLockFlags.startTime, .endTime, .timing, .all])
    func locks(_ locks: CueLockFlags) {
        let locked = Self.line(1_000, 2_000, locks: locks), open = Self.line(5_000, 6_000, locks: .text), other = Self.line(9_000, 9_900, locks: locks)
        let track = [locked, open, other], picked: Set = [locked.id, open.id]
        let snap = SceneCutSnapper().plan(track, selected: picked, cutsMs: [950, 4_900])
        #expect(snap == CueTimingPlan(changes: [open.id: 4_900...6_000], skippedLocked: 1))
        let shift = CueShift.milliseconds(100).plan(track, selected: picked, timeline: Self.film)
        #expect(shift == CueTimingPlan(changes: [open.id: 5_100...6_100], skippedLocked: 1))
    }

    // MARK: Shift

    @Test("Lines keep their distances when the first one reaches the start of the video")
    func shiftStopsTogether() {
        let first = Self.line(300, 900), second = Self.line(1_000, 2_000), all: Set = [first.id, second.id]
        let back = CueShift.milliseconds(-500).plan([first, second], selected: all, timeline: Self.film)
        #expect(back.changes == [first.id: 0...600, second.id: 700...1_700])
        let start = Self.line(0, 500)
        #expect(CueShift.milliseconds(-500).plan([start], selected: [start.id], timeline: Self.film).changes.isEmpty)
        #expect(CueShift.milliseconds(0).plan([first], selected: all, timeline: Self.film).changes.isEmpty)
    }

    @Test("A shift by frames counts the real frames of a video whose frame rate changes")
    func shiftFrames() {
        // Frames 8 and 9 take 40 ms each. Two frames later they are frames 10 and 11 with 20 ms each.
        let line = Self.line(320, 400)
        #expect(CueShift.frames(2).plan([line], selected: [line.id], timeline: Self.variable).changes[line.id] == 400...440)
        #expect(CueShift.frames(-3).plan([line], selected: [line.id], timeline: Self.variable).changes[line.id] == 200...280)
        // The last frame of the video is frame 19.
        #expect(CueShift.frames(50).plan([line], selected: [line.id], timeline: Self.variable).changes[line.id] == 560...600)
        #expect(CueShift.frames(-50).plan([line], selected: [line.id], timeline: Self.variable).changes[line.id] == 0...80)
    }

    @Test("Names of a shift", arguments: [
        (CueShift.milliseconds(250), "+250 ms"), (.milliseconds(-40), "−40 ms"), (.frames(1), "+1 frame"), (.frames(-3), "−3 frames"),
    ])
    func labels(_ shift: CueShift, _ label: String) { #expect(shift.label == label) }

    // MARK: Split

    @Test("The frame on screen starts the second half, at the word that fits its time")
    func split() throws {
        let cue = IntelligentCueSplitInput(startMs: 1_000, endMs: 5_000, text: "Wait here until I come back for you")
        let early = try PlayheadSplit.preview(cue, atMs: 1_990, timeline: Self.film).get()
        let late = try PlayheadSplit.preview(cue, atMs: 4_010, timeline: Self.film).get()
        let first = try #require(early.firstHalf), second = try #require(early.secondHalf)
        #expect(first.startMs == 1_000 && second.endMs == 5_000 && first.endMs == second.startMs)
        #expect(first.endMs == Self.film.startMs(ofFrame: Self.film.frameIndex(atMs: 1_990)))
        #expect("\(first.text) \(second.text)" == cue.text)
        #expect(first.text.count < (late.firstHalf?.text.count ?? 0))
    }

    @Test("The end of a sentence close to the moment comes before a word right at it")
    func splitAtSentence() throws {
        let cue = IntelligentCueSplitInput(startMs: 0, endMs: 4_000, text: "I know. We should go home now")
        let halves = try PlayheadSplit.preview(cue, atMs: 1_400, timeline: Self.film).get()
        #expect(halves.firstHalf?.text == "I know.")
        #expect(halves.secondHalf?.text == "We should go home now")
    }

    @Test("Override tags stay whole, and a single word is in both halves")
    func splitTagsAndWords() throws {
        let tagged = IntelligentCueSplitInput(startMs: 0, endMs: 4_000, text: #"{\an8}Stay close and keep quiet"#)
        let halves = try PlayheadSplit.preview(tagged, atMs: 2_000, timeline: Self.film).get()
        #expect(halves.firstHalf?.text.hasPrefix(#"{\an8}"#) == true && halves.secondHalf?.text.hasPrefix(#"{\an8}"#) == true)
        let word = try PlayheadSplit.preview(.init(startMs: 0, endMs: 4_000, text: "A"), atMs: 2_000, timeline: Self.film).get()
        #expect(word.firstHalf?.text == "A" && word.secondHalf?.text == "A")
    }

    @Test("Nothing is split outside of a line, close to its ends, or with a lock")
    func splitIssues() {
        func issue(_ ms: Int, _ locks: CueLockFlags = []) -> PlayheadSplit.Issue? {
            let cue = IntelligentCueSplitInput(startMs: 1_000, endMs: 3_000, text: "One two", locks: locks)
            guard case .failure(let issue) = PlayheadSplit.preview(cue, atMs: ms, timeline: Self.film) else { return nil }
            return issue
        }
        #expect(issue(500) == .outside && issue(1_050) == .outside && issue(2_970) == .outside && issue(9_000) == .outside)
        #expect(issue(2_000) == nil)
        #expect([CueLockFlags.text, .startTime, .endTime].allSatisfy { issue(2_000, $0) == .locked })
    }
}
