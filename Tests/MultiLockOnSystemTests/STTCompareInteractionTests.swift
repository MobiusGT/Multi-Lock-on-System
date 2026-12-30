import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// The real page in a window off the screen. Every click, drag and key is an event made for that window only, so nothing
/// moves the pointer or reaches another app.
@Suite("18b STT Compare on screen: dragging, scrolling, gallery and full frame", .serialized, .onScreen)
@MainActor
struct STTCompareInteractionTests {
    // MARK: - Scrolling

    @Test("Typing in a line leaves the list where it is, and a jump brings the line into view", arguments: Page.editableModes)
    func scrollsOnlyForJumps(_ mode: STTCompareViewMode) async throws {
        let page = try Page(lines: 40, mode: mode)
        defer { page.close() }
        page.cues[29].flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue
        let list = try await page.list()

        // A line at the bottom edge is where a list that centers would jump.
        let edge = try #require(list.fields.last { $0.midY(in: list) < list.scrollView.bounds.height })
        let cue = try #require(page.cues.first { $0.editedText == edge.stringValue }), before = list.offset
        #expect(cue.uid != page.model.selectedCueUID)
        page.window.makeFirstResponder(edge)
        try await page.wait("The line with the focus is selected") { page.model.selectedCueUID == cue.uid }
        try #require(page.editor).insertText("!", replacementRange: NSRange(location: 0, length: 0))
        try await page.wait("The text is typed") { cue.editedText.hasPrefix("!") }
        try await page.settle()
        #expect(list.offset == before, "Typing never scrolls the list")
        #expect(page.editor != nil, "The text box keeps the focus")

        page.window.makeFirstResponder(nil)
        try page.drag(from: list.handle(page.cues[0].uid), to: nil)
        #expect(page.model.selectedCueUID == page.cues[0].uid, "A click on the handle selects the line, as one on its row does")
        try await page.settle()
        #expect(list.offset == before, "Selecting a line never scrolls the list")

        page.model.goToCue(page.cues[34].uid)
        try await page.wait("The jump arrives") { list.shows(page.cues[34]) }
        #expect(page.model.cueToReveal == nil && page.model.selectedCueUID == page.cues[34].uid)
        page.model.goToCue(page.cues[0].uid)
        try await page.wait("The list is back at its top") { list.shows(page.cues[0]) }
        #expect(page.model.goToMismatch(by: 1) && page.model.selectedCueUID == page.cues[29].uid)
        try await page.wait("Next Mismatch arrives") { list.shows(page.cues[29]) }
    }

    // MARK: - Dragging

    @Test("Dragging a handle moves its line and nothing else, and the window's undo takes it back")
    func dragsRow() async throws {
        let page = try Page(lines: 5, mode: .compact)
        defer { page.close() }
        let list = try await page.list(), uids = page.cues.map(\.uid), times = page.times
        #expect(page.model.sttCompareRows == uids)

        // The lifted row covers the second one, so it takes that place.
        try page.drag(from: list.handle(uids[0]), to: list.handle(uids[1]).middle)
        try await page.wait("Line 1 is below line 2") { page.model.sttCompareRows == [uids[1], uids[0], uids[2], uids[3], uids[4]] }
        #expect(page.times == times && page.window.undoManager?.undoActionName == "Move Line")

        try await page.settle()
        try page.drag(from: list.handle(uids[4]), to: list.handle(uids[1]).middle)
        try await page.wait("Line 5 is on top") { page.model.sttCompareRows == [uids[4], uids[1], uids[0], uids[2], uids[3]] }
        page.window.undoManager?.undo()
        try await page.wait("Only the last move is undone") { page.model.sttCompareRows == [uids[1], uids[0], uids[2], uids[3], uids[4]] }
        page.window.undoManager?.undo()
        try await page.wait("The order of the times is back") { page.model.sttCompareRows == uids }
        #expect(page.times == times && !page.container.mainContext.hasChanges)
    }

    @Test("Without a selected episode, a dragged line stops at the end of its own episode")
    func dragsInsideEpisode() async throws {
        let page = try Page(lines: 3, mode: .compact, episodes: 2)
        defer { page.close() }
        // Both were saved together, so either one can come first.
        let list = try await page.list(), uids = page.model.sttCompareRows
        let one = page.cues.prefix(3).map(\.uid), two = page.cues.suffix(3).map(\.uid)
        #expect(page.model.selectedJobUID == nil && [one + two, two + one].contains(uids))
        try page.drag(from: list.handle(uids[0]), to: list.handle(uids[5]).middle)
        try await page.wait("The first line is the last one of its episode") {
            page.model.sttCompareRows == [uids[1], uids[2], uids[0], uids[3], uids[4], uids[5]]
        }
        try await page.settle()
        try page.drag(from: list.handle(uids[5]), to: list.handle(uids[1]).middle)
        try await page.wait("The last line is the first one of its episode") {
            page.model.sttCompareRows == [uids[1], uids[2], uids[0], uids[5], uids[3], uids[4]]
        }
        page.window.undoManager?.undo()
        page.window.undoManager?.undo()
        try await page.wait("The order of the times is back") { page.model.sttCompareRows == uids }
    }

    @Test("A click on a handle selects lines like one on the row, and Escape or a drop in place moves nothing")
    func cancelsDrag() async throws {
        let page = try Page(lines: 5, mode: .compact)
        defer { page.close() }
        let list = try await page.list(), uids = page.cues.map(\.uid)
        try page.drag(from: list.handle(uids[3]), to: nil)
        #expect(page.model.selectedCueUID == uids[3] && page.model.lineSelection.ids.isEmpty)
        try page.drag(from: list.handle(uids[1]), to: nil, flags: .shift)
        #expect(page.model.selectedCueUID == uids[3] && page.model.lineSelection.ids == Set(uids[1...3]))
        try page.drag(from: list.handle(uids[2]), to: nil, flags: .command)
        #expect(page.model.lineSelection.ids == [uids[1], uids[3]])
        try page.drag(from: list.handle(uids[3]), to: nil)
        try page.drag(from: list.handle(uids[0]), to: list.handle(uids[3]).middle, escape: true)
        // Less than half of the next row.
        let handle = try list.handle(uids[1])
        page.drag(from: handle, to: CGPoint(x: handle.middle.x, y: handle.middle.y - 16))
        #expect(page.model.sttCompareRows == uids && page.cues.allSatisfy { $0.listOrder == 0 })
        #expect(page.window.undoManager?.canUndo == false)
    }

    @Test("Holding a row at the bottom edge scrolls the list, so a line can go to any place")
    func scrollsWhileDragging() async throws {
        let page = try Page(lines: 30, mode: .compact)
        defer { page.close() }
        let list = try await page.list(), uids = page.cues.map(\.uid)
        let edge = list.scrollView.convert(CGPoint(x: 40, y: list.scrollView.isFlipped ? list.scrollView.bounds.maxY - 2 : 2), to: nil)
        try page.drag(from: list.handle(uids[0]), to: edge, ticks: 60)
        #expect(list.offset > 300, "The list followed the pointer")
        try await page.wait("The line is far below the rows that were in sight") {
            page.model.sttCompareRows.firstIndex(of: uids[0]).map { $0 > 8 } == true
        }
        #expect(page.model.sttCompareRows.filter { $0 != uids[0] } == Array(uids.dropFirst()))
    }

    // MARK: - Buttons

    @Test("The new buttons of a line change that line only, each in one undo step", arguments: ["cards", "table", "gallery"])
    func pressesLineButtons(_ view: String) async throws {
        let page = try Page(lines: 4, mode: view == "table" ? .compact : .detailed)
        defer { page.close() }
        page.model.sttCompareViewMode = view == "gallery" ? .gallery : view == "table" ? .compact : .detailed
        let line = page.cues[0], others = page.cues.dropFirst().map(CueEditState.init)
        line.editedText = "Two  spaces"
        page.model.selectedCueUID = line.uid
        let start = CueEditState(line), undo = try #require(page.window.undoManager)

        try await page.press("Fix") { line.editedText == "Two spaces" }
        #expect(undo.undoActionName == "Fix Formatting")
        undo.undo()
        try await page.press("Dismiss warning") { line.dismissedHygieneRuleIDs == ["extra-spaces"] }
        try await page.wait("The warning is gone") { page.buttons("Fix").isEmpty }
        #expect(line.editedText == "Two  spaces")
        undo.undo()
        try await page.press("Mark as Sign") { line.isTaggedSign && line.signComment == "Sign" }
        try await page.press("Marked as Sign") { !line.isTaggedSign && line.signComment.isEmpty }
        undo.undo()
        undo.undo()
        #expect(CueEditState(line) == start && page.cues.dropFirst().map(CueEditState.init) == others && !undo.canUndo)

        guard view != "table" else { return }
        let uids = page.cues.map(\.uid), stored = { page.model.fetchCues().map(\.uid) }
        try await page.press("Combine with Next") { stored() == [uids[0], uids[2], uids[3]] }
        #expect(line.editedText == "Two  spaces" && [line.startMs, line.endMs] == [1_000, 2_900])
        undo.undo()
        #expect(stored() == uids && !undo.canUndo)
        try await page.press(view == "gallery" ? "Delete line 1" : "Delete cue #1") { stored() == Array(uids.dropFirst()) }
        undo.undo()
        #expect(stored() == uids && !undo.canUndo)
    }

    @Test("Without a selected episode, the buttons above the list work on the episode of the selected line")
    func headerFollowsLine() async throws {
        let page = try Page(lines: 3, mode: .compact, episodes: 2)
        defer { page.close() }
        for place in [1, 4, 5] { page.cues[place].editedText = "Line  \(place)" }
        _ = try await page.list()
        page.model.selectedCueUID = page.cues[1].uid
        try await page.wait("The count of the first episode") { !page.buttons("Fix Formatting (1)").isEmpty }
        page.model.selectedCueUID = page.cues[3].uid
        try await page.press("Fix Formatting (2)") { page.cues[4].editedText == "Line 4" }
        #expect(page.cues.map(\.editedText) == ["Line 1", "Line  1", "Line 3", "Line 1 of episode 2", "Line 4", "Line 5"])
    }

    @Test("Fix Formatting in the export sheet fixes the lines it counts, and the undo of the window takes it back")
    func fixesFromExport() async throws {
        let page = try Page(lines: 4, mode: .detailed)
        defer { page.close() }
        for (cue, text) in zip(page.cues, ["Two  spaces", "Really..", "Locked  text", "Kept  this way"]) { cue.editedText = text }
        page.cues[2].cueLocks = [.text]
        page.model.dismissHygiene(uid: page.cues[3].uid)
        let undo = try #require(page.window.undoManager), before = page.cues.map(CueEditState.init)
        page.show(ExportSheetView(mainUndoManager: undo))
        try await page.press("Fix Formatting (2)") { page.cues[1].editedText == "Really..." }
        #expect(page.cues.map(\.editedText) == ["Two spaces", "Really...", "Locked  text", "Kept  this way"])
        try await page.wait("Nothing is left to fix") { !page.buttons("Fix Formatting").isEmpty }
        try await page.press("Restore 1 Dismissed") { page.cues[3].dismissedHygieneRuleIDs.isEmpty }
        try await page.wait("The restored warning can be fixed") { !page.buttons("Fix Formatting (1)").isEmpty }
        undo.undo()
        undo.undo()
        #expect(page.cues.map(CueEditState.init) == before && !undo.canUndo)
    }

    // MARK: - Gallery

    @Test("Gallery shows the selected line, steps with the arrow keys, and leaves them alone while someone types")
    func gallerySteps() async throws {
        let page = try Page(lines: 30, mode: .detailed)
        defer { page.close() }
        let list = try await page.list()
        page.model.selectedCueUID = page.cues[20].uid
        page.press(.right)
        #expect(page.model.selectedCueUID == page.cues[20].uid, "The list has no use for ← and →")
        #expect(!list.shows(page.cues[20]))

        page.model.sttCompareViewMode = .gallery
        let field = try await page.field("Line 21")
        #expect(page.model.selectedCueUID == page.cues[20].uid)
        page.press(.right)
        #expect(page.model.selectedCueUID == page.cues[21].uid)
        page.press(.left)
        page.press(.left)
        #expect(page.model.selectedCueUID == page.cues[19].uid)
        _ = field

        let editor = try await page.field("Line 20")
        page.window.makeFirstResponder(editor)
        try #require(page.editor).insertText("Typed", replacementRange: NSRange(location: 0, length: 7))
        try await page.wait("The text is saved") { page.cues[19].editedText == "Typed" }
        for key in [Page.Key.left, .right, .j, .k] { page.press(key) }
        #expect(page.model.selectedCueUID == page.cues[19].uid, "Keys belong to the text box")
        page.window.makeFirstResponder(nil)
        page.window.undoManager?.undo()
        try await page.wait("One undo restores the text") { page.cues[19].editedText == "Line 20" }
        page.press(.right)
        #expect(page.model.selectedCueUID == page.cues[20].uid)

        page.model.sttCompareViewMode = .detailed
        let again = try await page.list()
        try await page.wait("The list opens at the line that the gallery showed") { again.shows(page.cues[20]) }
        #expect(page.model.selectedCueUID == page.cues[20].uid)
    }

    @Test("Locked text cannot be typed over in the gallery")
    func galleryLocks() async throws {
        let page = try Page(lines: 3, mode: .detailed)
        defer { page.close() }
        page.cues[0].cueLocks = [.text]
        page.model.sttCompareViewMode = .gallery
        let field = try await page.field("Line 1")
        #expect(!field.isEnabled || !field.isEditable)
        page.press(.right)
        let next = try await page.field("Line 2")
        #expect(next.isEnabled && next.isEditable)
    }

    // MARK: - Full frame

    @Test("The full frame edits its line, steps to the next one, and undoes with the window")
    func fullFrameEdits() async throws {
        let page = try Page(lines: 4, mode: .detailed)
        defer { page.close() }
        _ = try await page.list()
        page.cues[1].cueLocks = [.text]
        let index = CueReviewIndex(followsListOrder: true)
        index.rebuild(page.cues)
        index.refresh(filter: nil, search: "", chip: nil)
        page.show(CueFrameSheet(
            index: index, hygiene: CueHygieneIndex(), spelling: SpellcheckIndex(), layers: STTLayerVisibility(), window: CGSize(width: 1_160, height: 760),
            track: .constant(.enm)
        ))
        let field = try await page.field("Line 1")
        // A sheet opens without a focused text box, so wait until that is done.
        try await page.settle()
        page.window.makeFirstResponder(field)
        try #require(page.editor).insertText("Now ", replacementRange: NSRange(location: 0, length: 0))
        try await page.wait("The cue has the new text") { page.cues[0].editedText == "Now Line 1" }
        page.press(.right)
        #expect(page.model.selectedCueUID == page.cues[0].uid)

        page.window.makeFirstResponder(nil)
        page.press(.right)
        #expect(page.model.selectedCueUID == page.cues[1].uid && page.cues[0].editedText == "Now Line 1")
        let locked = try await page.field("Line 2")
        #expect(!locked.isEnabled || !locked.isEditable)
        page.window.undoManager?.undo()
        try await page.wait("The typing is undone") { page.cues[0].editedText == "Line 1" }

        page.press(.left)
        #expect(page.model.selectedCueUID == page.cues[0].uid)
        try await page.press("Mark as Sign") { page.cues[0].isTaggedSign }
        page.press(.right)
        #expect(page.model.selectedCueUID == page.cues[1].uid)
        #expect(page.cues.map(\.isTaggedSign) == [true, false, false, false])
    }

    @Test("Without its video, the full frame says so, and its line can still be edited, tagged and stepped through")
    func offlineFullFrame() async throws {
        let drawsSamples = AppModel.drawsSampleFrames
        defer { AppModel.drawsSampleFrames = drawsSamples }
        AppModel.drawsSampleFrames = false
        let page = try Page(lines: 3, mode: .detailed, video: URL(filePath: "/Volumes/Away/Sample Show - 01.mkv"))
        defer { page.close() }
        _ = try await page.list()
        page.cues[1].cueLocks = [.text]
        let index = CueReviewIndex(followsListOrder: true)
        index.rebuild(page.cues)
        index.refresh(filter: nil, search: "", chip: nil)
        page.show(CueFrameSheet(
            index: index, hygiene: CueHygieneIndex(), spelling: SpellcheckIndex(), layers: STTLayerVisibility(), window: CGSize(width: 880, height: 560),
            track: .constant(.enm)
        ))
        let offline = "Media Offline. Source video unavailable. Sample Show - 01.mkv"
        let field = try await page.field("Line 1")
        try await page.wait("The panel instead of a picture") { page.describes(offline) }
        #expect(await page.model.loadFullFrame(for: page.cues[0]) == nil, "No sample picture stands in for a real video")

        try await page.settle()
        page.window.makeFirstResponder(field)
        try #require(page.editor).insertText("Now ", replacementRange: NSRange(location: 0, length: 0))
        try await page.wait("The cue has the new text") { page.cues[0].editedText == "Now Line 1" }
        page.window.makeFirstResponder(nil)
        page.window.undoManager?.undo()
        try await page.wait("The typing is undone") { page.cues[0].editedText == "Line 1" }
        try await page.press("Mark as Sign") { page.cues[0].isTaggedSign }

        page.press(.right)
        #expect(page.model.selectedCueUID == page.cues[1].uid)
        let locked = try await page.field("Line 2")
        #expect(!locked.isEnabled || !locked.isEditable)
        try await page.wait("The panel for the next line") { page.describes(offline) }
        page.press(.right)
        #expect(try await page.field("Line 3").isEditable)
    }

    @Test("A source that is there but has no picture is not called offline")
    func unreadableFrame() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "mls-18f-\(UUID().uuidString).sup")
        try Data("PG".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let page = try Page(lines: 1, mode: .detailed, video: file)
        defer { page.close() }
        let frame = await page.model.missingFrame(for: page.cues[0])
        #expect(!frame.isOffline && frame.title == "No Frame" && frame.filename == file.lastPathComponent)

        let empty = try Page(lines: 1, mode: .detailed)
        defer { empty.close() }
        let none = await empty.model.missingFrame(for: empty.cues[0])
        #expect(none.isOffline && none.folder == nil && none.filename == "No source file is set for this episode")
    }

    // MARK: - Layout

    /// The parts of a line that take room in the narrow column beside a 16:9 video.
    struct FullLine: CustomTestStringConvertible, Sendable {
        let testDescription: String
        var isTop = false, isVerified = false
        var text = "The key is under the lamp.."
        let english: String
    }

    @Test("In the smallest window, a locked line with a badge, a warning and transcripts fits beside a 16:9 video", arguments: [
        FullLine(testDescription: "one badge", english: "The key is already gone."),
        FullLine(testDescription: "wrapped transcript", english: "The key is already gone, and so is the lamp."),
        FullLine(testDescription: "two badges", isVerified: true, english: "The key is already gone, and so is the lamp."),
        FullLine(testDescription: "three badges", isTop: true, isVerified: true, english: "The key is already gone, and so is the lamp."),
        FullLine(
            testDescription: "three badges and two tracks", isTop: true, isVerified: true, text: "Akari-san ,  wait for me!!",
            english: "Akari, wait for me before the gate closes!"
        ),
    ])
    func fitsLockedGallery(line: FullLine) async throws {
        let page = try Page(lines: 3, mode: .detailed), cue = page.cues[0]
        defer { page.close() }
        (cue.editedText, cue.cueLocks, cue.isVerified) = (line.text, [.text], line.isVerified)
        cue.flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue
        if line.isTop { cue.zoneRaw = "top" }
        (cue.sttOriginal, cue.sttRomanized, cue.sttEnglish) = ("鍵はもう無い。", "Kagi wa mou nai.", line.english)
        page.model.sttCompareViewMode = .gallery
        page.show(STTComparePage(), size: CGSize(width: 660, height: 508))
        let list = try #require(try await page.field(cue.editedText).enclosingScrollView)
        try await page.wait("The warning and the transcripts") { !page.buttons("Fix").isEmpty && !page.buttons("Copy to Editor").isEmpty }
        try await page.settle()
        let height = try #require(list.documentView).frame.height, room = list.contentView.bounds.height
        #expect(height <= room, "\(height) in \(room)")
    }

    @Test("In the smallest window, the gallery shows a line with its warning and transcripts without cutting anything off")
    func fitsGallery() async throws {
        let page = try Page(lines: 3, mode: .detailed), cue = page.cues[0]
        defer { page.close() }
        (cue.editedText, cue.zoneRaw) = ("Akari-san ,  wait for me!!", "top")
        (cue.sttOriginal, cue.sttRomanized, cue.sttEnglish) = ("灯さん、待って！", "Akari-san, matte!", "Akari, wait!")
        page.model.sttCompareViewMode = .gallery
        // 880×560 without the sidebar and the toolbar.
        page.show(STTComparePage(), size: CGSize(width: 660, height: 508))
        let list = try #require(try await page.field(cue.editedText).enclosingScrollView)
        try await page.wait("The warning and the transcripts") { !page.buttons("Fix").isEmpty && !page.buttons("Copy to Editor").isEmpty }
        try await page.settle()
        let height = try #require(list.documentView).frame.height, room = list.contentView.bounds.height
        #expect(height <= room)
        try await page.press("Copy to Editor") { cue.editedText == "Akari, wait!" }
    }

    @Test("The sheet stays inside its window, and the frame gets the most of it", arguments: [4.0 / 3, 16.0 / 9, 2.39])
    func arrangesSheet(aspect: Double) {
        for window in [CGSize(width: 880, height: 560), CGSize(width: 1_160, height: 760), CGSize(width: 2_560, height: 1_440)] {
            let most = CueFrameSheet.fitting(window), layout = CueFrameSheet.layout(in: window, aspectRatio: aspect)
            #expect(most.width < window.width && most.height < window.height)
            let sheet = CueFrameSheet.size(in: window, aspectRatio: aspect)
            #expect(sheet.width <= most.width && sheet.height <= most.height)
            #expect(layout.media.width * layout.media.height > layout.editor.width * layout.editor.height * 0.9)
            #expect(layout.editor.width >= LayoutMetric.stageEditorMinWidth)
            #expect(layout.fits && layout.editor.height >= FrameStageLayout.usualHeight(layout.placement))
        }
    }
}

// MARK: - A page to click on

/// Hosted windows share focus and AXEnhancedUserInterface. Scope just the window tests in mixed suites.
struct OnScreenTrait: SuiteTrait, TestTrait, TestScoping {
    @MainActor private static var isBusy = false

    @MainActor
    func provideScope(for test: Test, testCase: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        while Self.isBusy { try await Task.sleep(for: .milliseconds(20)) }
        Self.isBusy = true
        defer { Self.isBusy = false }
        try await function()
    }
}

extension Trait where Self == OnScreenTrait {
    static var onScreen: Self { Self() }
}

@MainActor
final class Page {
    final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
        override var canBecomeKey: Bool { true }

        /// 18g: a sheet that a page asked for. It stays off the screen, because its animation would stop the loop of the tests.
        private(set) var shownSheet: NSWindow?
        private var sheetEnded: ((NSApplication.ModalResponse) -> Void)?

        override func beginSheet(_ sheet: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
            (shownSheet, sheetEnded) = (sheet, handler)
        }

        override func endSheet(_ sheet: NSWindow, returnCode: NSApplication.ModalResponse) {
            let ended = sheetEnded
            (shownSheet, sheetEnded) = (nil, nil)
            ended?(returnCode)
        }

        override func endSheet(_ sheet: NSWindow) { endSheet(sheet, returnCode: .stop) }
    }

    enum Key: CaseIterable {
        case left, right, j, k, space, comma, period, leftBracket, rightBracket, escape, up, down, x, t, b, enter

        var code: UInt16 {
            switch self {
            case .left: 123
            case .right: 124
            case .j: 38
            case .k: 40
            case .space: 49
            case .comma: 43
            case .period: 47
            case .leftBracket: 33
            case .rightBracket: 30
            case .escape: 53
            case .up: 126
            case .down: 125
            case .x: 7
            case .t: 17
            case .b: 11
            case .enter: 36
            }
        }
        var characters: String {
            switch self {
            case .left: "\u{F702}"
            case .right: "\u{F703}"
            case .j: "j"
            case .k: "k"
            case .space: " "
            case .comma: ","
            case .period: "."
            case .leftBracket: "["
            case .rightBracket: "]"
            case .escape: "\u{1B}"
            case .up: "\u{F700}"
            case .down: "\u{F701}"
            case .x: "x"
            case .t: "t"
            case .b: "b"
            case .enter: "\r"
            }
        }
    }

    /// Where the buttons with this name are in the window, from its top.
    func frames(_ name: String) -> [CGRect] {
        buttons(name).compactMap { button in
            let frame: NSRect? = (button as AnyObject).accessibilityFrame?()
            guard let inWindow = frame.map(window.convertFromScreen) else { return nil }
            return CGRect(x: inWindow.minX, y: window.contentLayoutRect.height - inWindow.maxY, width: inWindow.width, height: inWindow.height)
        }
    }

    /// Where the element with this description is, measured like the buttons.
    func frame(describedAs text: String) -> CGRect? {
        isDescribed = true
        func find(in node: NSObject) -> NSObject? {
            _ = node.ask("accessibilityRole")
            if ["accessibilityLabel", "accessibilityValue"].contains(where: { node.ask($0) as? String == text }) { return node }
            return (node.ask("accessibilityChildren") as? [NSObject] ?? []).lazy.compactMap(find).first
        }
        let frame: NSRect? = window.contentView.flatMap(find).flatMap { ($0 as AnyObject).accessibilityFrame?() }
        guard let inWindow = frame.map(window.convertFromScreen) else { return nil }
        return CGRect(x: inWindow.minX, y: window.contentLayoutRect.height - inWindow.maxY, width: inWindow.width, height: inWindow.height)
    }

    /// Every element with this label or value, from the top left of the content.
    func frames(describedAs text: String) -> [CGRect] {
        isDescribed = true
        func find(in node: NSObject) -> [NSObject] {
            _ = node.ask("accessibilityRole")
            if ["accessibilityLabel", "accessibilityValue"].contains(where: { node.ask($0) as? String == text }) { return [node] }
            return (node.ask("accessibilityChildren") as? [NSObject] ?? []).flatMap(find)
        }
        return (window.contentView.map(find) ?? []).compactMap { node in
            guard let frame: NSRect = (node as AnyObject).accessibilityFrame?() else { return nil }
            let inWindow = window.convertFromScreen(frame)
            return CGRect(x: inWindow.minX, y: window.contentLayoutRect.height - inWindow.maxY, width: inWindow.width, height: inWindow.height)
        }
    }

    /// Moves a slider or divider up or down one step, as VoiceOver does it.
    func adjust(_ name: String, up: Bool) throws {
        isDescribed = true
        func find(in node: NSObject) -> NSObject? {
            _ = node.ask("accessibilityRole")
            if node.ask("accessibilityLabel") as? String == name { return node }
            return (node.ask("accessibilityChildren") as? [NSObject] ?? []).lazy.compactMap(find).first
        }
        guard let node = window.contentView.flatMap(find) else { throw Failure(description: "No “\(name)” to move") }
        _ = node.perform(NSSelectorFromString(up ? "accessibilityPerformIncrement" : "accessibilityPerformDecrement"))
    }

    /// The areas that someone would have to scroll down in.
    func overflows() -> [NSScrollView] {
        window.contentView?.layoutSubtreeIfNeeded()
        func all(in view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(all) }
        return (window.contentView.map(all) ?? []).filter { ($0.documentView?.frame.height ?? 0) > $0.contentView.bounds.height + 0.5 }
    }

    struct Failure: Error, CustomStringConvertible { let description: String }

    let container: ModelContainer
    let model: AppModel
    let window: KeyWindow
    private(set) var cues: [SubtitleCue] = []
    private let assets = FileManager.default.temporaryDirectory.appending(path: "mls-18b-page-\(UUID().uuidString)", directoryHint: .isDirectory)

    /// The modes with a text box in every row.
    nonisolated static let editableModes = [STTCompareViewMode.detailed, .compact]

    /// With more than one episode none is selected, so the page lists them all.
    init(lines: Int, mode: STTCompareViewMode, episodes: Int = 1, video: URL? = nil) throws {
        _ = NSApplication.shared
        container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: assets)
        let jobs = (1...episodes).map { ExtractionJob(title: "Episode \($0)", sourcePath: video?.path ?? "", status: .completed) }
        for (place, job) in jobs.enumerated() {
            container.mainContext.insert(job)
            for number in 1...lines {
                let text = place == 0 ? "Line \(number)" : "Line \(number) of episode \(place + 1)"
                let cue = SubtitleCue(
                    jobUID: job.uid, index: number, startMs: number * 1_000, endMs: number * 1_000 + 900,
                    engineAText: text, engineBText: "", editedText: text
                )
                container.mainContext.insert(cue)
                cues.append(cue)
            }
        }
        try container.mainContext.save()
        model.sidebar = .sttCompare
        model.sttCompareViewMode = mode
        model.selectedJobUID = episodes == 1 ? jobs[0].uid : nil
        window = KeyWindow(
            contentRect: CGRect(x: -5_000, y: -5_000, width: 900, height: 600), styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        // The animation of a window that opens or closes ends by stopping the main run loop. An app starts it again, but here
        // it is the loop of the tests, so the run would end early.
        window.animationBehavior = .none
        show(STTComparePage())
        window.orderFrontRegardless()
    }

    func show(_ view: some View, size: CGSize = CGSize(width: 900, height: 600)) {
        window.contentView = NSHostingView(
            rootView: view.environment(model).modelContainer(container).frame(width: size.width, height: size.height)
        )
    }

    func close() {
        isDescribed = false
        window.contentView = nil
        window.close()
        try? FileManager.default.removeItem(at: assets)
    }

    var times: [[Int]] { cues.map { [$0.startMs, $0.endMs] } }
    /// The field editor of the text box that has the focus.
    var editor: NSTextView? { window.firstResponder as? NSTextView }

    func wait(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw Failure(description: "Never happened: \(what)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// Time enough for a scroll that should not come.
    func settle() async throws { try await Task.sleep(for: .milliseconds(300)) }

    func views<Kind: NSView>(_ kind: Kind.Type, in root: NSView?) -> [Kind] {
        guard let root else { return [] }
        return (root as? Kind).map { [$0] } ?? root.subviews.flatMap { views(kind, in: $0) }
    }

    func field(_ text: String) async throws -> NSTextField {
        var found: NSTextField?
        try await wait("A text box with “\(text)”") {
            found = views(NSTextField.self, in: window.contentView).first { $0.stringValue == text }
            return found != nil
        }
        return found!
    }

    func list() async throws -> List {
        var handle: RowHandle.HandleView?
        try await wait("The list has rows") {
            handle = views(RowHandle.HandleView.self, in: window.contentView).first { $0.enclosingScrollView != nil }
            return handle != nil
        }
        try await settle()
        return List(page: self, scrollView: handle!.enclosingScrollView!)
    }

    // MARK: Buttons

    /// SwiftUI describes its views only for an assistive app, which asks for it with this attribute.
    private var isDescribed = false {
        didSet {
            guard isDescribed != oldValue else { return }
            NSApplication.shared.perform(
                NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: isDescribed as NSNumber, with: "AXEnhancedUserInterface"
            )
        }
    }

    /// The buttons and link buttons with this name or help, in the order of the page and then of the sheet over it. They are found and
    /// pressed as VoiceOver does it.
    func buttons(_ name: String, role: NSAccessibility.Role = .button) -> [NSObject] {
        isDescribed = true
        // The role comes first. SwiftUI looks it up to answer for the name, and for some elements that never ends otherwise.
        func all(in node: NSObject) -> [NSObject] {
            let isMatch = [role, .link].contains { node.ask("accessibilityRole") as? String == $0.rawValue }
                && ["accessibilityLabel", "accessibilityTitle", "accessibilityHelp"].contains { node.ask($0) as? String == name }
            return (isMatch ? [node] : []) + (node.ask("accessibilityChildren") as? [NSObject] ?? []).flatMap(all)
        }
        return [window, window.shownSheet].compactMap { $0?.contentView }.flatMap(all)
    }

    /// Whether the first button with this name can be pressed. Nil without such a button.
    func isEnabled(_ name: String) -> Bool? {
        buttons(name).first.map { ($0 as AnyObject).isAccessibilityEnabled?() ?? false }
    }

    /// Whether an element of the page has this description, or is a text with these words.
    func describes(_ text: String) -> Bool {
        isDescribed = true
        func isThere(in node: NSObject) -> Bool {
            _ = node.ask("accessibilityRole")
            return ["accessibilityLabel", "accessibilityValue", "accessibilityValueDescription"].contains { node.ask($0) as? String == text }
                || (node.ask("accessibilityChildren") as? [NSObject] ?? []).contains(where: isThere)
        }
        return [window, window.shownSheet].compactMap { $0?.contentView }.contains(where: isThere)
    }

    /// Presses the first button with this name once it is there, and waits for what it does. Not for **Previous Line** and
    /// **Next Line**: they are a segmented control, and AppKit waits for events to press one, which would end the run early.
    func press(_ name: String, _ isDone: () -> Bool) async throws {
        try await wait("A button “\(name)”") { !buttons(name).isEmpty }
        _ = buttons(name)[0].perform(NSSelectorFromString("accessibilityPerformPress"))
        try await wait("“\(name)” does its work", isDone)
    }

    // MARK: Events for this window

    private func mouse(_ type: NSEvent.EventType, _ point: CGPoint, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1
        )!
    }

    private func key(_ code: UInt16, _ characters: String, isRepeat: Bool = false) -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: isRepeat, keyCode: code
        )!
    }

    func event(_ key: Key, isRepeat: Bool = false) -> NSEvent { self.key(key.code, key.characters, isRepeat: isRepeat) }

    /// Goes the way of a real key: first to the key monitors of the page, and what they leave to the window. An app that is
    /// not in front gives its keys to no window and beeps instead, so nothing goes through `NSApplication`.
    func press(_ key: Key, isRepeat: Bool = false) {
        let event = event(key, isRepeat: isRepeat)
        if views(KeyMonitorView.self, in: window.contentView).contains(where: { $0.receives(KeyDown(event)) }) { return }
        QuietKeys.shared.cover(window)
        window.sendEvent(event)
    }

    /// Presses the handle, moves to a point and releases, or presses Escape instead. Without a point it is a click.
    /// `ticks` are the timer events that a real drag gets 60 times a second. `held` runs before the release, once every row
    /// has slid to its place.
    /// The events go to the handle directly. AppKit's event loop must not run here: it ends by stopping the run loop of the
    /// tests, and the run would end early without a failure.
    /// `x` is the distance to the left edge of the handle. In **Classic** the middle is on the text, where a click opens its box.
    func drag(
        from handle: RowHandle.HandleView, at x: CGFloat? = nil, to point: CGPoint?, ticks: Int = 0, escape: Bool = false, flags: NSEvent.ModifierFlags = [],
        clicks: Int = 1, held: (() -> Void)? = nil
    ) {
        let start = x.map { handle.convert(CGPoint(x: $0, y: handle.bounds.midY), to: nil) } ?? handle.middle, end = point ?? start
        var events: [NSEvent] = []
        if point != nil {
            events = (1...10).map { step in
                let part = CGFloat(step) / 10
                return mouse(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part))
            }
        }
        events += (0..<ticks).map { _ in
            NSEvent.otherEvent(
                with: .periodic, location: end, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, subtype: 0, data1: 0, data2: 0
            )!
        }
        events.append(escape ? key(53, "\u{1B}") : mouse(.leftMouseUp, end))
        var next = events.makeIterator(), left = events.count
        handle.events = {
            // The page draws between two events, as it does in a real drag.
            RunLoop.main.run(mode: .eventTracking, before: .now + 0.002)
            left -= 1
            if left == 0, let held {
                let settled = Date.now + 0.5
                while Date.now < settled { RunLoop.main.run(mode: .eventTracking, before: .now + 0.01) }
                held()
            }
            return next.next()
        }
        handle.mouseDown(with: mouse(.leftMouseDown, start, flags, clicks: clicks))
        handle.events = nil
    }

    // MARK: The list

    @MainActor
    struct List {
        let page: Page
        let scrollView: NSScrollView

        var offset: CGFloat { scrollView.contentView.bounds.origin.y }
        var fields: [NSTextField] {
            page.views(NSTextField.self, in: scrollView).filter { $0.stringValue.hasPrefix("Line ") }
                .sorted { $0.midY(in: self) < $1.midY(in: self) }
        }

        func handle(_ uid: UUID) throws -> RowHandle.HandleView {
            try #require(page.views(RowHandle.HandleView.self, in: scrollView).first { $0.rowID == uid })
        }

        /// Whether the text box of a line is inside the list and not above or below it.
        func shows(_ cue: SubtitleCue) -> Bool {
            fields.contains { $0.stringValue == cue.editedText && (0...scrollView.bounds.height).contains($0.midY(in: self)) }
        }
    }
}

extension NSObject {
    /// What a method without arguments returns. The accessibility elements of SwiftUI declare no Swift protocol.
    @MainActor func ask(_ method: String) -> Any? {
        let selector = NSSelectorFromString(method)
        return responds(to: selector) ? perform(selector)?.takeUnretainedValue() : nil
    }
}

extension NSView {
    /// The middle in window coordinates.
    @MainActor var middle: CGPoint { convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil) }

    /// The middle of a view, measured down from the top of the list.
    @MainActor func midY(in list: Page.List) -> CGFloat {
        let point = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: list.scrollView)
        return list.scrollView.isFlipped ? point.y : list.scrollView.bounds.height - point.y
    }

}
