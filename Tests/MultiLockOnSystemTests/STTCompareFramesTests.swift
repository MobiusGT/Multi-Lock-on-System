import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// The frames of the lines in a window off the screen. The videos have 25 frames a second, so the lines of `Page`, from full
/// seconds to 0.9 seconds later, have the frames 25 to 46, 50 to 71 and so on.
@Suite("18o STT Compare: Time | Frames", .serialized, .onScreen)
@MainActor
struct STTCompareFramesTests {
    private nonisolated static let small = CGSize(width: 660, height: 508), regular = CGSize(width: 940, height: 708)
    private nonisolated static let ffmpeg = DependencyResolver.resolve(tool: .ffmpeg).executablePath
    private nonisolated static let hasTools = ffmpeg != nil && DependencyResolver.resolve(tool: .ffprobe).executablePath != nil

    private func page(
        lines: Int = 6, _ mode: STTCompareViewMode = .classic, size: CGSize = regular, video: URL? = nil, display: STTCompareTimingDisplay = .frames,
        prepare: (Page) -> Void = { _ in }
    ) async throws -> Page {
        let page = try Page(lines: lines, mode: mode, video: video)
        page.model.fetchJob(uid: page.cues[0].jobUID)?.frameRate = 25
        page.model.sttCompareTimingDisplay = display
        prepare(page)
        try page.container.mainContext.save()
        page.model.selectedCueUID = page.cues[0].uid
        page.window.setContentSize(size)
        page.show(STTComparePage(), size: size)
        if mode != .gallery { _ = try await page.list() }
        _ = try await page.field(page.cues[0].editedText)
        QuietKeys.shared.cover(page.window)
        page.window.makeFirstResponder(nil)
        return page
    }

    /// 16 seconds with 25 frames each, or a video that shows every frame after the 75th for twice as long.
    private func makeClip(_ size: String = "320x240", isVariable: Bool = false) async throws -> URL {
        let clip = FileManager.default.temporaryDirectory.appending(path: "mls-18o-\(UUID().uuidString).mkv")
        let variable = isVariable ? ["-vf", "setpts='round(if(lt(N,75),N/25,3+(N-75)/12.5)/TB)'", "-fps_mode", "passthrough"] : []
        let output = try await LocalProcessBox().run(executable: try #require(Self.ffmpeg), arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc=s=\(size):r=25:d=16", "-f", "lavfi", "-i", "sine=f=330:d=16",
        ] + variable + ["-c:v", "ffv1", "-c:a", "pcm_s16le", "-t", "16", clip.path])
        try #require(output.status == 0, "\(output.detail)")
        return clip
    }

    private func closeVideo(_ page: Page) async throws {
        page.model.sttCompareViewMode = .compact
        try await page.wait("The video is closed") { page.model.galleryVideo == nil }
        await page.model.galleryTeardownTask?.value
    }

    private func waitForVideo(_ page: Page, at frame: Int) async throws {
        let player = page.model.galleryPlayer
        try await page.wait("The video is paused at frame \(frame)") {
            page.model.isGalleryVideoReady && page.model.galleryVideo?.isAtLine == true && !player.isPlaying && !player.isTransporting
                && page.model.galleryFrame(of: page.cues[0].jobUID) == frame
        }
    }

    private func type(_ text: String, over shown: String, _ page: Page) async throws -> NSTextView {
        let field = try await page.field(shown)
        page.window.makeFirstResponder(field)
        try await page.settle()
        let editor = try #require(page.editor)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: shown.count))
        try await page.settle()
        return editor
    }

    // MARK: - The toggle

    @Test("Time or Frames is saved when it changes, and starts with times")
    func savesDisplay() throws {
        let name = "mls-18o-\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name)), page = try Page(lines: 1, mode: .detailed)
        defer { store.removePersistentDomain(forName: name); page.close() }
        #expect(page.model.sttCompareDefaults == nil && page.model.sttCompareTimingDisplay == .time)
        #expect(STTCompareTimingDisplay.load(from: store) == .time)
        page.model.sttCompareDefaults = store
        page.model.sttCompareTimingDisplay = .frames
        #expect(STTCompareTimingDisplay.load(from: store) == .frames)
        page.model.sttCompareTimingDisplay = .time
        #expect(STTCompareTimingDisplay.load(from: store) == .time)
        store.set("something newer", forKey: STTCompareTimingDisplay.defaultsKey)
        #expect(STTCompareTimingDisplay.load(from: store) == .time)
    }

    @Test("Every view writes the first and last frame of a line, and no row changes its height", arguments: STTCompareViewMode.allCases)
    func showsFrames(_ mode: STTCompareViewMode) async throws {
        let page = try await page(mode, display: .time), model = page.model
        defer { page.close() }
        func heights() -> [CGFloat] {
            page.window.contentView?.layoutSubtreeIfNeeded()
            return page.views(RowHandle.HandleView.self, in: page.window.contentView)
                .filter { $0.enclosingScrollView != nil }.map { $0.superview?.frame.height ?? 0 }
        }
        let time = mode == .classic ? "00:01.000" : mode == .gallery ? "00:00:01.000 → 00:00:01.900" : "00:00:01.000"
        if mode == .classic { _ = try await page.field(time) } else { try await page.wait("The time") { page.describes(time) } }
        try await page.settle()
        let before = heights()
        model.sttCompareTimingDisplay = .frames
        switch mode {
        case .detailed:
            try await page.wait("Both frames and their count") { page.describes("F 25") && page.describes("F 46") && page.describes("Frame 25 to 46, 22 frames") }
        case .compact:
            try await page.wait("The range") { page.describes("Frame 25 to 46, 22 frames") && page.describes("Frame 50 to 71, 22 frames") }
        case .classic:
            try await page.wait("The columns") { ["F 25", "F 46", "F 50", "F 71"].allSatisfy(page.describes) }
        case .gallery: break
        }
        if mode.showsVideo {
            for frame in ["25", "46"] {
                let field = try await page.field(frame)
                #expect(field.isEditable && field.isEnabled)
            }
            #expect(page.describes("Frame 25 to 46, 22 frames"))
        }
        #expect(!page.describes("00:00:01.000"), "No view mixes both")
        try await page.settle()
        #expect(heights() == before && (mode == .gallery || !before.isEmpty))
        // A line that changes takes its numbers along.
        page.cues[0].endMs = 1_800
        try await page.wait("The new end") { page.describes("Frame 25 to 44, 20 frames") }
        model.sttCompareTimingDisplay = .time
        let end = time.replacing("1.900", with: "1.800")
        if mode == .classic { _ = try await page.field(time) } else { try await page.wait("The time again") { page.describes(end) } }
    }

    @Test("18q: in both window sizes, everything above the list is in one row, also after lines were moved, dismissed and fixed", arguments: [small, regular])
    func fitsHeader(_ size: CGSize) async throws {
        let page = try await page(lines: 12, .compact, size: size) { page in
            page.cues[1].editedText = "Wait  there"
            for (place, cue) in page.cues.enumerated() { cue.listOrder = place + 1 }
        }
        defer { page.close() }
        #expect(page.model.dismissHygiene(uid: page.cues[1].uid))
        try await page.settle()
        for count in [10, 0] {
            // Ten more lines to fix make the button as wide as it gets here. Then its message takes the room that is left.
            if count > 0 {
                for cue in page.cues.dropFirst(2) { cue.editedText = "What  now" }
                try await page.wait("The count") { !page.buttons("Fix Formatting (\(count))").isEmpty }
            } else {
                try await page.press("Fix Formatting (10)") { page.cues[2].editedText == "What now" }
                try await page.wait("The message") { page.describes("Fixed 10 lines") }
                try await page.wait("Nothing is left") { !page.buttons("Fix Formatting").isEmpty }
            }
            try await page.settle()
            let picker = try #require(page.views(NSSegmentedControl.self, in: page.window.contentView).first { $0.segmentCount == 4 })
            let modes = picker.convert(picker.bounds, to: nil), top = page.window.contentLayoutRect.height - modes.maxY
            let frames = [CGRect(x: modes.minX, y: top, width: modes.width, height: modes.height)] + [
                try #require(page.frame(describedAs: "Timing")), try #require(page.menuFrame("Display")),
                try #require(page.frames(count > 0 ? "Fix Formatting (\(count))" : "Fix Formatting").first), try #require(page.frames("Clear All").first),
            ]
            #expect(frames.allSatisfy { abs($0.midY - frames[0].midY) <= 2 }, "One row: \(frames)")
            #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.maxX + Space.xs <= $1.minX }, "Nothing overlaps: \(frames)")
            #expect(frames[0].minX >= Space.margin - 1 && frames[4].maxX <= size.width - Space.margin + 1, "Nothing is cut: \(frames)")
        }
        for name in ["Original STT", "Romanized", "English STT", "Sort by Time", "Restore 1 Dismissed"] {
            #expect(page.buttons(name).isEmpty, "\(name) is in the menu")
        }
    }

    @Test("The rows of Compact stay as low as with times, however long the numbers are and whatever marks a line has", arguments: [small, regular])
    func keepsRowsLow(_ size: CGSize) async throws {
        let page = try await page(.compact, size: size, display: .time) { page in
            for (place, cue) in page.cues.enumerated() { (cue.startMs, cue.endMs) = (7_350_000 + place * 5_000, 7_354_800 + place * 5_000) }
            (page.cues[1].isSignMarked, page.cues[1].signComment) = (true, "Sign: note")
            page.cues[2].zoneRaw = "top"
            page.cues[3].song = SongTag(section: .op, isKaraoke: true)
            (page.cues[4].isVerified, page.cues[4].isBookmarked) = (true, true)
        }
        defer { page.close() }
        func heights() -> [UUID?: CGFloat] {
            page.window.contentView?.layoutSubtreeIfNeeded()
            return Dictionary(page.views(RowHandle.HandleView.self, in: page.window.contentView).map { ($0.rowID, $0.superview?.frame.height ?? 0) }) { max($0, $1) }
        }
        try await page.settle()
        let times = heights()
        #expect(times.count >= 5)
        page.model.sttCompareTimingDisplay = .frames
        // 2 hours at 25 frames a second.
        try await page.wait("The frames") { page.describes("Frame 183750 to 183869, 120 frames") }
        try await page.settle()
        #expect(heights() == times)
    }

    // MARK: - Editing

    @Test("The first and last frame can be typed or moved by one. The start never passes the end, and ⌘Z takes one change back")
    func typesFrames() async throws {
        let page = try await page(), model = page.model, cue = page.cues[0], undo = try #require(page.window.undoManager)
        defer { page.close() }
        #expect(cue.startMs == 1_000 && cue.endMs == 1_900 && cue.frameTiming == nil)
        _ = try await type("30", over: "25", page)
        #expect(cue.startMs == 1_000, "Not while someone types")
        page.window.makeFirstResponder(nil)
        try await page.wait("Frame 30 starts at 1.2 seconds, and frame 46 ends at 1.88") { page.times[0] == [1_200, 1_880] }
        #expect(cue.frameTiming?.start?.centiseconds == 118 && cue.frameTiming?.end?.centiseconds == 186, "Between two frames for .ass")
        try await page.wait("The list shows it") { page.describes("F 30") && page.describes("Frame 30 to 46, 17 frames") }
        try await type("later", over: "46", page).doCommand(by: #selector(NSResponder.insertNewline(_:)))
        _ = try await page.field("46")
        #expect(page.times[0] == [1_200, 1_880])
        undo.undo()
        #expect(page.times[0] == [1_000, 1_900] && cue.frameTiming == nil && !undo.canUndo)

        // Past the end it stops there, and a line keeps at least one frame.
        _ = try await type("F 900", over: "25", page)
        page.window.makeFirstResponder(nil)
        try await page.wait("One frame is left") { page.times[0] == [1_840, 1_880] }
        #expect(page.describes("Frame 46 to 46, 1 frame"))
        #expect(!model.nudgeFrame(by: 1, .start, of: cue.uid, undoManager: undo) && !model.nudgeFrame(by: -1, .end, of: cue.uid, undoManager: undo))
        undo.undo()
        #expect(page.times[0] == [1_000, 1_900] && !undo.canUndo, "What changed nothing left no step")

        for (name, times) in [
            ("Move the start one frame earlier", [960, 1_880]), ("Move the start one frame later", [1_000, 1_880]),
            ("Move the end one frame later", [1_000, 1_920]), ("Move the end one frame earlier", [1_000, 1_880]),
        ] { try await page.press(name) { page.times[0] == times } }
        #expect(page.cues[1].startMs == 2_000, "Other lines stay")
        for _ in 0..<4 { undo.undo() }
        #expect(page.times[0] == [1_000, 1_900] && !undo.canUndo)
    }

    @Test("Snap to Frames moves starts up and ends down in one undo step, skips locked lines and says so")
    func snapsLines() async throws {
        let page = try await page { page in
            for (cue, times) in zip(page.cues, [[1_001, 1_919], [2_000, 2_010], [3_039, 3_400], [4_013, 4_777]]) { (cue.startMs, cue.endMs) = (times[0], times[1]) }
            page.cues[2].cueLocks = [.timing]
        }
        defer { page.close() }
        let model = page.model, undo = try #require(page.window.undoManager), uids = page.cues.map(\.uid), before = page.times
        #expect(model.lineSelection.click(uids[3], active: uids[0], order: uids, modifier: .range) == uids[0])
        try await page.press("Snap Selected to Frames") { page.cues[0].startMs == 1_040 }
        // The second line has no whole frame, so it gets the one it starts on.
        #expect(Array(page.times[...3]) == [[1_040, 1_880], [2_000, 2_040], [3_039, 3_400], [4_040, 4_760]])
        #expect(page.times[4...] == before[4...] && page.cues[2].frameTiming == nil && page.cues[3].frameTiming != nil)
        try await page.wait("The bar says what it skipped") { page.describes("1 line with locked timing skipped") }
        undo.undo()
        #expect(page.times == before && page.cues.allSatisfy { $0.frameTiming == nil } && !undo.canUndo, "One step for all of them")
        undo.redo()
        #expect(page.cues[3].startMs == 4_040 && page.cues[3].frameTiming?.start?.ms == 4_040)
        let again = model.snapToFrames([uids[3]], undoManager: undo)
        #expect(again == FrameSnapResult() && again.message == "Already on frames")
        // Moving the line by hand later makes the mark void, and `.ass` gets the plain time.
        page.cues[3].startMs += 7
        #expect(page.cues[3].frameTiming?.start?.ms != page.cues[3].startMs)
    }

    @Test("With locked timing nothing moves, the fields are off, and the line says why")
    func keepsLocks() async throws {
        let page = try await page { $0.cues[0].cueLocks = [.timing] }, model = page.model, cue = page.cues[0]
        defer { page.close() }
        let undo = try #require(page.window.undoManager), before = page.times, start = try await page.field("25"), end = try await page.field("46")
        #expect(!start.isEnabled && !end.isEnabled && page.isEnabled("Snap to Frames") == false)
        #expect(page.isEnabled("Move the end one frame later") == false)
        #expect(!model.setFrame(30, as: .start, of: cue.uid, undoManager: undo) && !model.nudgeFrame(by: 1, .end, of: cue.uid, undoManager: undo))
        try await page.wait("The note") { page.describes("Timing locked") }
        model.dropFrameEdge(.end, atMs: 1_800, of: cue.uid, undoManager: undo)
        model.snapLineToFrames(cue.uid, undoManager: undo)
        #expect(page.times == before && cue.frameTiming == nil && !undo.canUndo)
        try await page.wait("The note goes by itself") { model.frameTimingNote == nil }

        cue.cueLocks = []
        try await page.wait("Unlocked") { start.isEnabled }
        #expect(model.nudgeFrame(by: 1, .end, of: cue.uid, undoManager: undo) && cue.endMs == 1_920)
    }

    @Test("A handle of the waveform dropped between two frames goes to the nearest one, in one undo step")
    func dropsHandle() async throws {
        let page = try await page(), model = page.model, cue = page.cues[0], undo = try #require(page.window.undoManager)
        defer { page.close() }
        let frames = model.episodeFrames(of: cue.jobUID).timeline
        let start = try #require(frames.draggedStart(toMs: 1_213, floorMs: 0, endMs: cue.endMs))
        #expect(start == 1_200)
        model.dropFrameEdge(.start, atMs: start, of: cue.uid, undoManager: undo)
        #expect(page.times[0] == [1_200, 1_880] && cue.frameTiming?.start?.ms == 1_200)
        let end = try #require(frames.draggedEnd(toMs: 1_707, startMs: cue.startMs, ceilingMs: 2_000))
        #expect(end == 1_720)
        model.dropFrameEdge(.end, atMs: end, of: cue.uid, undoManager: undo)
        #expect(page.times[0] == [1_200, 1_720] && model.frameRange(of: cue) == FrameRange(start: 30, end: 42))
        undo.undo()
        undo.undo()
        #expect(page.times[0] == [1_000, 1_900] && !undo.canUndo)
    }

    // MARK: - With the video

    @Test(
        "[ and ] set the start and end at the frame of the video, bring the other end along and never type or beep",
        .enabled(if: Self.hasTools), .timeLimit(.minutes(1)), arguments: [STTCompareViewMode.classic, .gallery]
    )
    func setsEdges(_ mode: STTCompareViewMode) async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try await page(mode, video: clip), model = page.model, cue = page.cues[0], undo = try #require(page.window.undoManager)
        defer { page.close() }
        try await page.wait("ffprobe has read the frames") { model.frameTimelines[cue.jobUID]?.state == .exact }
        #expect(model.episodeFrames(of: cue.jobUID).timeline.label == "25 CFR" && model.episodeFrames(of: cue.jobUID).timeline.frameCount == 400)
        try await waitForVideo(page, at: 25)
        let beeps = QuietKeys.shared.caught

        // The keys come faster than the video steps.
        for key in [Page.Key.period, .period, .period, .leftBracket] { page.press(key) }
        try await page.wait("The line starts three frames later") { page.times[0] == [1_120, 1_880] }
        #expect(cue.frameTiming?.start?.centiseconds == 110)
        for key in [Page.Key.comma, .comma, .rightBracket] { page.press(key) }
        try await page.wait("An end before the start takes the start along") { page.times[0] == [1_040, 1_080] }
        undo.undo()
        #expect(page.times[0] == [1_120, 1_880])
        undo.undo()
        #expect(page.times[0] == [1_000, 1_900] && !undo.canUndo, "Each key is one step")

        try await waitForVideo(page, at: 26)
        try await page.press("Set End") { page.times[0] == [1_000, 1_080] }
        page.press(.period)
        page.press(.period)
        try await waitForVideo(page, at: 28)
        try await page.press("Set Start") { page.times[0] == [1_120, 1_160] }
        undo.undo()
        undo.undo()

        // In a text box they are characters.
        let field = try await page.field("Line 1")
        page.window.makeFirstResponder(field)
        try await page.wait("The text box has the focus") { page.editor != nil }
        for key in [Page.Key.leftBracket, .rightBracket, .comma, .period] { page.press(key) }
        try await page.wait("They were typed") { ["[", "]", ",", "."].allSatisfy(cue.editedText.contains) }
        #expect(page.times[0] == [1_000, 1_900])
        page.window.makeFirstResponder(nil)
        undo.undo()

        cue.cueLocks = [.timing]
        try await page.settle()
        page.press(.leftBracket)
        page.press(.rightBracket)
        #expect(page.times[0] == [1_000, 1_900] && model.frameTimingNote?.text == "Timing locked" && page.isEnabled("Set Start") == false)
        cue.cueLocks = []

        // With times on screen the keys work too, and the end that nobody touched keeps its time.
        model.sttCompareTimingDisplay = .time
        try await waitForVideo(page, at: 28)
        page.press(.leftBracket)
        try await page.wait("Only the start moves") { page.times[0] == [1_120, 1_900] }
        #expect(QuietKeys.shared.caught == beeps)
        try await closeVideo(page)
    }

    @Test("Without a video the frame keys do nothing, also no beep", arguments: STTCompareViewMode.allCases)
    func staysQuiet(_ mode: STTCompareViewMode) async throws {
        let page = try await page(mode, video: URL(filePath: "/Volumes/MLS Away/Sample Show - 01.mkv")), beeps = QuietKeys.shared.caught
        defer { page.close() }
        let before = page.times
        for key in [Page.Key.leftBracket, .rightBracket, .comma, .period] { page.press(key) }
        #expect(page.times == before && QuietKeys.shared.caught == beeps)
        #expect(page.model.episodeFrames(of: page.cues[0].jobUID).state == .estimated)
        // The frames are there all the same.
        #expect(page.model.nudgeFrame(by: 1, .start, of: page.cues[0].uid) && page.cues[0].startMs == 1_040)
    }

    @Test("A video with a variable rate has the frames of its file, and a line waits on its first whole one", .enabled(if: Self.hasTools), .timeLimit(.minutes(1)))
    func readsVariableRate() async throws {
        let clip = try await makeClip(isVariable: true)
        defer { try? FileManager.default.removeItem(at: clip) }
        // Frames 75, 76 and 77 start at 3, 3.08 and 3.16 seconds.
        let page = try await page(video: clip) { ($0.cues[2].startMs, $0.cues[2].endMs) = (3_100, 3_500) }, model = page.model, cue = page.cues[2]
        defer { page.close() }
        try await page.wait("ffprobe has read the frames") { model.frameTimelines[cue.jobUID]?.state == .exact }
        let frames = model.episodeFrames(of: cue.jobUID)
        #expect(frames.timeline.isVariable && frames.timeline.label.hasSuffix("VFR") && frames.path == clip.path)
        page.press(.down)
        page.press(.down)
        try await waitForVideo(page, at: 77)
        try await page.wait("The list and the editor") { page.describes("F 77") && page.describes("Frame 77 to 80, 4 frames") }
        #expect(abs(model.galleryPlayer.currentPlayheadMs() - 3_160) <= 2)
        page.press(.period)
        try await waitForVideo(page, at: 78)
        page.press(.leftBracket)
        try await page.wait("The start is that of frame 78") { cue.startMs == 3_240 && cue.endMs == 3_480 }

        // Coming back to the page reads nothing again.
        try await closeVideo(page)
        await model.readFrames(of: cue.jobUID)
        #expect(model.frameTimelines[cue.jobUID] == frames)
    }

    @Test("What was changed in Frame & Subtitle can be undone after it is closed, one step at a time", .enabled(if: Self.hasTools), .timeLimit(.minutes(1)))
    func undoesSheet() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try await page(.detailed, video: clip), model = page.model, cue = page.cues[0]
        defer { page.close() }
        try await page.press("Inspect full video frame at 00:00:01.000") { page.window.shownSheet != nil }
        try await waitForVideo(page, at: 25)
        try await page.press("Next Frame") { model.galleryFrame(of: cue.jobUID) == 26 }
        try await page.press("Set Start") { page.times[0] == [1_040, 1_880] }
        // Each click is an event of its own, and so is its step.
        try await page.settle()
        try await page.press("Move the end one frame later") { page.times[0] == [1_040, 1_920] }
        try await waitForVideo(page, at: 47)
        try await page.press("Done") { page.window.shownSheet == nil && model.galleryVideo == nil }
        await model.galleryTeardownTask?.value
        let undo = try #require(page.window.undoManager)
        try await page.wait("The window has both steps") { undo.undoActionName == "Change End Frame" }
        undo.undo()
        #expect(page.times[0] == [1_040, 1_880])
        undo.undo()
        #expect(page.times[0] == [1_000, 1_900] && cue.frameTiming == nil && !undo.canUndo)
        undo.redo()
        #expect(page.times[0] == [1_040, 1_880] && cue.frameTiming?.start?.ms == 1_040)
    }

    // MARK: - Room

    struct Place: CustomTestStringConvertible, Sendable {
        let mode: STTCompareViewMode
        let size: CGSize
        let shape: String
        var testDescription: String { "\(mode.title), \(Int(size.width))×\(Int(size.height)), \(shape)" }
    }

    nonisolated static let places = [STTCompareViewMode.classic, .gallery].flatMap { mode in
        [CGSize(width: 660, height: 508), CGSize(width: 940, height: 708)].flatMap { size in
            ["320x180", "320x240"].map { Place(mode: mode, size: size, shape: $0) }
        }
    }

    @Test("The frame controls fit beside the video with the numbers of a film after two hours", .enabled(if: Self.hasTools), .timeLimit(.minutes(1)), arguments: places)
    func fits(_ place: Place) async throws {
        let clip = try await makeClip(place.shape)
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try await page(place.mode, size: place.size, video: clip), model = page.model, cue = page.cues[0]
        defer { page.close() }
        try await page.wait("The video") { model.isGalleryVideoReady && model.frameTimelines[cue.jobUID]?.state == .exact }
        (cue.startMs, cue.endMs) = (7_350_120, 7_358_480)
        model.frameTimelines[cue.jobUID] = EpisodeFrames(timeline: VideoFrameTimeline(rate: FrameRate(25), duration: 7_400), state: .exact, path: clip.path)
        for number in ["183753", "183961"] {
            let field = try await page.field(number)
            #expect(field.fittingSize.width <= field.bounds.width + 1, "\(field.fittingSize.width) in \(field.bounds.width)")
        }
        try await page.settle()
        // The list of Classic has the number too, but without the sign.
        #expect(try #require(page.frame(describedAs: "#001")).width >= 28, "The number of the line is whole")
        let names = ["Play", "Replay Line", "Set Start", "Set End", "Snap to Frames"]
        var frames: [CGRect] = []
        for name in names {
            let frame = try #require(page.frames(name).first, "\(name)")
            #expect(frame.width >= 12 && frame.minX >= Space.margin - 1 && frame.maxX <= place.size.width - Space.margin + 1, "\(name): \(frame)")
            frames.append(frame)
        }
        for (one, frame) in frames.enumerated() {
            for (two, other) in frames.enumerated() where two > one { #expect(!frame.insetBy(dx: 1, dy: 1).intersects(other), "\(names[one]) and \(names[two])") }
        }
        #expect(page.overflows().count { !($0 is ReusedRowScrollView) } <= (place.mode == .classic ? 1 : 0))
        try await closeVideo(page)
    }
}
