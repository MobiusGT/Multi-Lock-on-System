import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite(.serialized, .onScreen)
@MainActor
struct Milestone22uAppTests {
    @Test func dialogueOnlyAndUndo() throws {
        let bench = try Bench(["Top", "Here", "Next", "Sign", "Artwork", "Noise"])
        defer { bench.close() }
        let model = bench.model, cue = bench.cues[1], undo = bench.undo
        bench.useVariableFrames()
        bench.cues[0].endMs = cue.startMs
        bench.cues[2].startMs = cue.endMs
        bench.cues[3].isSignMarked = true
        bench.cues[4].isTypeset = true
        bench.cues[5].isNoise = true
        for excluded in bench.cues.suffix(3) {
            (excluded.startMs, excluded.endMs) = (cue.startMs, cue.endMs)
        }
        bench.tools.setSceneCuts(.init(path: "", times: [3_199, 3_901]), of: bench.job.uid)
        let original = bench.times
        for excluded in bench.cues.suffix(3) {
            #expect(!model.snapCueToSceneCutCrossing(uid: excluded.uid, undoManager: undo))
        }
        for lock in [CueLockFlags.startTime, .endTime, .timing] {
            cue.cueLocks = lock
            #expect(!model.snapCueToSceneCutCrossing(uid: cue.uid, undoManager: undo))
        }
        #expect(bench.times == original && !undo.canUndo)
        cue.cueLocks = .text
        #expect(model.snapCueToSceneCutCrossing(uid: cue.uid, undoManager: undo))
        #expect(cue.startMs == 3_200 && cue.endMs == 3_900 && cue.userModifiedTiming)
        #expect(cue.frameTiming?.start?.ms == 3_200 && cue.frameTiming?.end?.ms == 3_900)
        #expect(cue.startMs >= bench.cues[0].endMs && cue.endMs <= bench.cues[2].startMs)
        #expect(undo.undoActionName == "Snap to Cut")
        #expect(!model.snapCueToSceneCutCrossing(uid: cue.uid, undoManager: undo))
        undo.undo()
        #expect(bench.times == original && !undo.canUndo && !cue.userModifiedTiming)
    }

    @Test func indexFollowsTimingAndVideo() async throws {
        let page = try Page(lines: 4, mode: .compact)
        defer { page.close() }
        let cues = page.cues, first = cues[0], job = first.jobUID
        cues[1].isSignMarked = true
        cues[2].isTypeset = true
        cues[3].isNoise = true
        let list = STTCompareList(), index = list.cutCrossings
        let observation = Task { await index.follow(cues, model: page.model) }
        defer { observation.cancel() }
        try await page.wait("The workspace has loaded") { page.model.sttCompareRows.count > 0 }
        #expect(list.values(of: first, page.model).cutCrossing == nil)
        page.model.subReviewTools.setSceneCuts(.init(path: "", times: [1_200, 2_100, 3_100, 4_100]), of: job)
        try await page.wait("The stored row observes newly loaded cuts") {
            list.values(of: first, page.model).cutCrossing?.start?.frames == 5
        }
        #expect(cues.dropFirst().allSatisfy { index.crossing(for: $0) == nil })
        page.model.frameTimelines[job] = EpisodeFrames(timeline: try #require(VideoFrameTimeline(
            frameStartTimes: (0...50).map { Double($0) / 10 })), state: .exact)
        try await page.wait("Exact frame data replaces the estimate") { index.crossing(for: first)?.start?.frames == 2 }
        first.startMs = 1_200
        try await page.wait("Alignment clears the mark") { index.crossing(for: first) == nil }
        cues[1].isSignMarked = false
        try await page.wait("A former sign is dialogue again") { index.crossing(for: cues[1]) != nil }
        page.model.subReviewTools.setSceneCuts(nil, of: job)
        try await page.wait("Removing cuts clears the index") { index.crossing(for: cues[1]) == nil }
    }

    @Test(arguments: STTCompareViewMode.allCases)
    func hosted(_ mode: STTCompareViewMode) async throws {
        let page = try Page(lines: 2, mode: mode)
        defer { page.close() }
        let cue = page.cues[0], size = CGSize(width: 880, height: 560)
        page.model.selectedCueUID = cue.uid
        page.show(STTComparePage(), size: size)
        try await page.wait("The episode has loaded") { page.model.sttCompareRows.count == 2 }
        try await page.settle()
        page.model.subReviewTools.setSceneCuts(.init(path: "", times: [1_080, 1_780]), of: cue.jobUID)
        let help = "The line starts 2 frames (80 ms) before a scene cut.\nThe line ends 3 frames (120 ms) after a scene cut."
        try await page.wait("The timing mark appears in \(mode)") { page.buttons(help).count >= (mode == .classic ? 2 : 1) }
        for frame in page.frames(help) {
            #expect(frame.width > 0 && frame.minX >= 0 && frame.maxX <= page.window.frame.width)
        }
        try await snap(in: page, help: help)
        try await page.wait("The mark clears after snapping") { page.buttons(help).isEmpty }
        page.window.undoManager?.undo()
        try await page.wait("Undo restores the badge") { !page.buttons(help).isEmpty }
        guard mode == .detailed else { return }

        let list = STTCompareList()
        list.index.rebuild(page.cues)
        list.index.refresh(filter: nil, search: "", chip: nil)
        let observation = Task { await list.cutCrossings.follow(page.cues, model: page.model) }
        defer { observation.cancel() }
        page.show(CueFrameSheet(index: list.index, hygiene: list.hygiene, spelling: list.spelling,
            layers: .init(), window: size, track: .constant(.enm)).environment(list.cutCrossings), size: size)
        try await page.wait("Frame & Subtitle shows the same mark") { !page.buttons(help).isEmpty && page.describes("Frame & Subtitle") }
        try await snap(in: page, help: help)
    }

    @Test func lockedPopover() async throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let cue = page.cues[0]
        cue.cueLocks = .endTime
        _ = try await page.list()
        page.model.subReviewTools.setSceneCuts(.init(path: "", times: [1_080]), of: cue.jobUID)
        let button = try await snapButton(in: page, help: "The line starts 2 frames (80 ms) before a scene cut.")
        #expect((button as AnyObject).isAccessibilityEnabled?() == false)
        #expect(page.times[0] == [1_000, 1_900])
    }

    /// SwiftUI hosts a popover in a separate window. Press the actual button through its accessibility element.
    private func snapButton(in page: Page, help: String) async throws -> NSObject {
        func button(in node: NSObject) -> NSObject? {
            if node.ask("accessibilityRole") as? String == NSAccessibility.Role.button.rawValue,
               node.ask("accessibilityLabel") as? String == "Snap to Cut" { return node }
            for child in node.ask("accessibilityChildren") as? [NSObject] ?? [] {
                if let found = button(in: child) { return found }
            }
            return nil
        }
        var snap: NSObject?
        try await page.press(help) {
            for window in NSApp.windows where window !== page.window && window.isVisible {
                if let root = window.contentView, let found = button(in: root) {
                    snap = found
                    return true
                }
            }
            return false
        }
        return try #require(snap)
    }

    private func snap(in page: Page, help: String) async throws {
        let action = try await snapButton(in: page, help: help)
        _ = action.perform(NSSelectorFromString("accessibilityPerformPress"))
        try await page.wait("Snap to Cut tightens both times") { page.times[0] == [1_080, 1_780] }
    }
}
