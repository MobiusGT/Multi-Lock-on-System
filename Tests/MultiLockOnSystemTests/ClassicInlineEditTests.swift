import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// Classic in a window off the screen. The keys and clicks go the way of real ones.
@Suite("19c Typing in a row of Classic, and the text that a row cuts off", .serialized, .onScreen)
@MainActor
struct ClassicInlineEditTests {
    private static let size = CGSize(width: 940, height: 708)

    private func page(lines: Int = 8, prepare: (Page) -> Void = { _ in }) async throws -> (Page, Page.List, UndoManager) {
        let page = try Page(lines: lines, mode: .classic)
        prepare(page)
        try page.container.mainContext.save()
        page.model.selectedCueUID = page.cues[0].uid
        page.window.setContentSize(Self.size)
        page.show(STTComparePage(), size: Self.size)
        let list = try await page.list()
        QuietKeys.shared.cover(page.window)
        page.window.makeFirstResponder(nil)
        return (page, list, try #require(page.window.undoManager))
    }

    /// The text box in the list. The one of the editor above is not in it.
    private func box(_ page: Page, _ list: Page.List) -> SubtitleField? { page.views(SubtitleField.self, in: list.scrollView).first }

    private func open(_ line: Int, _ page: Page, _ list: Page.List, byKey: Bool = false) async throws -> NSTextView {
        if byKey {
            page.model.stepToCue(page.cues[line].uid)
            try await page.settle()
            page.press(.enter)
        } else {
            page.drag(from: try list.handle(page.cues[line].uid), to: nil, clicks: 2)
        }
        let text = ClassicInlineEdit.shown(page.cues[line].editedText)
        try await page.wait("The box of line \(line + 1) has the focus") {
            page.editor?.isDescendant(of: list.scrollView) == true && page.editor?.string == text && box(page, list)?.stringValue == text
        }
        #expect(page.model.selectedCueUID == page.cues[line].uid)
        return try #require(page.editor)
    }

    private func type(_ text: String, at place: Int = 0, in editor: NSTextView) {
        editor.insertText(text, replacementRange: NSRange(location: place, length: 0))
    }

    /// What every other action does before it uses a line. The text gets there by itself at a pause.
    private func store(_ page: Page) { page.model.flushPendingCueEdits(keepsOneStep: true) }

    @Test("Return or a double-click opens the box, the editor above shows what is typed, and pauses do not make a second undo step", arguments: [true, false])
    func editsInRow(byKey: Bool) async throws {
        let (page, list, undo) = try await page(), cue = page.cues[2], beeps = QuietKeys.shared.caught, offset = list.offset
        defer { page.close() }
        let editor = try await open(2, page, list, byKey: byKey)
        for word in ["Now ", "right ", "here: "] {
            type(word, at: editor.string.count, in: editor)
            #expect(!cue.editedText.hasSuffix(word), "20o: a letter changes only the box")
            try await page.wait("Stored at the pause") { cue.editedText.hasSuffix(word) && !page.container.mainContext.hasChanges }
        }
        #expect(cue.editedText == "Line 3Now right here: " && page.editor === editor)
        let main = page.views(SubtitleField.self, in: page.window.contentView).filter { !$0.isDescendant(of: list.scrollView) }
        try await page.wait("The editor above has the same text") { main.contains { $0.stringValue == "Line 3Now right here: " } }
        page.press(.enter)
        try await page.wait("Return closes the box") { box(page, list) == nil && page.editor == nil }
        #expect(cue.editedText == "Line 3Now right here: " && list.offset == offset)
        undo.undo()
        #expect(cue.editedText == "Line 3" && !undo.canUndo, "One step for all of it")
        undo.redo()
        #expect(cue.editedText == "Line 3Now right here: ")
        page.press(.down)
        #expect(page.model.selectedCueUID == page.cues[3].uid && QuietKeys.shared.caught == beeps, "The review keys work at once")
    }

    @Test("20q: Split Cue shows the letters that are still on their way to the line")
    func splitHasPendingText() async throws {
        let (page, list, _) = try await page(), cue = page.cues[2]
        defer { page.close() }
        let editor = try await open(2, page, list)
        type("Oh, ", in: editor)
        #expect(cue.editedText == "Line 3" && page.model.storeTyping != nil, "The pause of 300 ms is not over")
        page.model.openSplit(cue)
        guard case .split(let request) = page.model.workspaceSheet else { return #expect(Bool(false), "Split Cue opens") }
        #expect(request.cue.text == "Oh, Line 3" && request.cue.id == cue.uid)
        #expect(cue.editedText == "Oh, Line 3" && cue.userModifiedText)
        #expect(page.model.storeTyping == nil && page.model.pendingCueEdit == nil && !page.container.mainContext.hasChanges)
        page.model.workspaceSheet = nil
    }

    /// The text box of an editor on its own, for one track of a line.
    private struct Editor: View {
        let cue: SubtitleCue
        let spelling: SpellcheckIndex
        @State var track: HonorificTrack
        @State private var focus: UUID?

        var body: some View {
            VStack { CueStageText(cue: cue, warning: nil, track: $track, focus: $focus, spelling: spelling, isTight: false) }
        }
    }

    @Test("Each track of a line keeps what is typed, eng leaves the honorific in the line, and a change from outside shows")
    func followsTracks() async throws {
        let page = try Page(lines: 2, mode: .classic), cue = page.cues[0]
        defer { page.close() }
        cue.editedText = "Good morning, Tanaka-san."
        let spelling = SpellcheckIndex(dictionary: page.model.spellingDictionary)
        func editor(of text: String) async throws -> NSTextView {
            let field = try await page.field(text)
            page.window.makeFirstResponder(field)
            return try #require(page.editor)
        }

        page.show(Editor(cue: cue, spelling: spelling, track: .eng))
        let eng = try await editor(of: "Good morning, Tanaka.")
        for (letter, place) in zip("Oh, ", 0...) { type(String(letter), at: place, in: eng) }
        try await page.settle()
        #expect(eng.string == "Oh, Good morning, Tanaka." && cue.editedText == "Oh, Good morning, Tanaka-san.")
        page.window.makeFirstResponder(nil)
        cue.editedText = "Good night, Tanaka-san."
        _ = try await page.field("Good night, Tanaka.")

        page.show(Editor(cue: cue, spelling: spelling, track: .enm))
        let enm = try await editor(of: "Good night, Tanaka-san.")
        type("Oh, ", in: enm)
        try await page.settle()
        #expect(enm.string == "Oh, Good night, Tanaka-san." && cue.editedText == enm.string)
        cue.editedText = "Hello."
        _ = try await page.field("Hello.")
    }

    @Test("What is typed in the editor above shows in the row, and typing there ends the typing in the row")
    func followsEditor() async throws {
        let (page, list, undo) = try await page(), cue = page.cues[1]
        defer { page.close() }
        type("A ", in: try await open(1, page, list))
        try await page.wait("The editor above has it") { page.views(SubtitleField.self, in: page.window.contentView).count { $0.stringValue == "A Line 2" } == 2 }
        let main = try #require(page.views(SubtitleField.self, in: page.window.contentView).first { !$0.isDescendant(of: list.scrollView) })
        page.window.makeFirstResponder(main)
        try await page.wait("The row is a row again") { box(page, list) == nil && page.editor != nil }
        type("B ", in: try #require(page.editor))
        try await page.wait("The row shows it") { cue.editedText == "B A Line 2" && page.describes("B A Line 2") }
        page.window.makeFirstResponder(nil)
        undo.undo()
        #expect(cue.editedText == "A Line 2")
        undo.undo()
        #expect(cue.editedText == "Line 2" && !undo.canUndo)
    }

    @Test("Esc brings the old text back, and typing that changed nothing leaves nothing to undo")
    func escapes() async throws {
        let (page, list, undo) = try await page(), cue = page.cues[1]
        defer { page.close() }
        var editor = try await open(1, page, list)
        type("Not this ", in: editor)
        try await page.wait("Stored at the pause") { cue.editedText == "Not this Line 2" }
        type("or that ", in: editor)
        #expect(editor.string == "or that Not this Line 2" && cue.editedText == "Not this Line 2")
        page.press(.escape)
        try await page.wait("The box is closed") { box(page, list) == nil && page.editor == nil }
        #expect(cue.editedText == "Line 2" && !undo.canUndo && !cue.userModifiedText && page.model.selectedCueUID == cue.uid)

        editor = try await open(1, page, list)
        type("x", in: editor)
        editor.insertText("", replacementRange: NSRange(location: 0, length: 1))
        store(page)
        #expect(cue.editedText == "Line 2")
        page.press(.enter)
        #expect(!undo.canUndo)
        _ = try await open(1, page, list)
        page.press(.enter)
        #expect(!undo.canUndo, "Nor does a box that nobody typed in")
    }

    @Test("⌘Z takes back the typing in the box first, and the line after that")
    func undoesTyping() async throws {
        let (page, list, undo) = try await page(), cue = page.cues[1]
        defer { page.close() }
        let editor = try await open(1, page, list)
        type("New ", in: editor)
        editor.undoManager?.undo()
        store(page)
        #expect(cue.editedText == "Line 2" && editor.string == "Line 2")
        try await page.settle()
        #expect(cue.editedText == "Line 2" && editor.string == "Line 2" && page.editor === editor, "It stays that way, and so does the box")
        editor.undoManager?.redo()
        store(page)
        #expect(cue.editedText == "New Line 2")
        editor.undoManager?.undo()
        type("Other ", in: editor)
        page.press(.enter)
        try await page.wait("The box is closed") { page.editor == nil }
        #expect(cue.editedText == "Other Line 2")
        undo.undo()
        #expect(cue.editedText == "Line 2" && !undo.canUndo)
    }

    @Test("A line with locked text gets no box, and a lock closes the open one and keeps what was typed until then")
    func respectsLocks() async throws {
        let (page, list, undo) = try await page { $0.cues[1].cueLocks = [.text] }, model = page.model
        defer { page.close() }
        page.drag(from: try list.handle(page.cues[1].uid), to: nil, clicks: 2)
        try await page.settle()
        #expect(page.editor == nil && box(page, list) == nil && model.selectedCueUID == page.cues[1].uid)
        page.press(.enter)
        try await page.settle()
        #expect(page.editor == nil && box(page, list) == nil && page.cues[1].editedText == "Line 2" && !undo.canUndo)

        page.cues[2].cueLocks = [.timing]
        let editor = try await open(2, page, list)
        type("Mine ", in: editor)
        model.toggleCueTextLock(uid: page.cues[2].uid, undoManager: undo)
        try await page.wait("The lock closes the box") { box(page, list) == nil && page.editor == nil }
        #expect(page.cues[2].editedText == "Mine Line 3")
        let inline = ClassicInlineEdit()
        #expect(!inline.begin(page.cues[2], model, undo) && inline.cueUID == nil)
        inline.type("Never", in: page.cues[2], model, undo)
        #expect(page.cues[2].editedText == "Mine Line 3")
        undo.undo()
        #expect(page.cues[2].cueLocks == [.timing])
        undo.undo()
        #expect(page.cues[2].editedText == "Line 3" && !undo.canUndo)
    }

    @Test("A line break is a sign in the box, ⌥Return adds one, and the text keeps them all")
    func keepsLineBreaks() async throws {
        let (page, list, undo) = try await page { $0.cues[1].editedText = "Wait for me,\nAkari!" }, cue = page.cues[1]
        defer { page.close() }
        let editor = try await open(1, page, list)
        #expect(editor.string == "Wait for me,↵Akari!")
        type("Please ", in: editor)
        store(page)
        #expect(cue.editedText == "Please Wait for me,\nAkari!")
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))
        editor.doCommand(by: #selector(NSResponder.insertNewlineIgnoringFieldEditor))
        type("Now!", at: editor.string.utf16.count, in: editor)
        store(page)
        #expect(cue.editedText == "Please Wait for me,\nAkari!\nNow!" && page.editor === editor)
        editor.insertText("", replacementRange: NSRange(location: ("Please Wait for me," as NSString).length, length: 1))
        store(page)
        #expect(cue.editedText == "Please Wait for me,Akari!\nNow!")
        #expect(try #require(box(page, list)).frame.height <= LayoutMetric.classicRowHeight, "The row stays as low as it was")
        page.press(.enter)
        undo.undo()
        #expect(cue.editedText == "Wait for me,\nAkari!" && !undo.canUndo)
    }

    @Test("A click on another line, the filter and a scroll that takes the row away store what was typed")
    func storesOnLeaving() async throws {
        let (page, list, undo) = try await page(lines: 300), model = page.model
        defer { page.close() }
        type("One ", in: try await open(1, page, list))
        page.drag(from: try list.handle(page.cues[3].uid), at: Space.xl, to: nil)
        try await page.wait("The box is closed") { box(page, list) == nil && page.editor == nil }
        #expect(page.cues[1].editedText == "One Line 2" && model.selectedCueUID == page.cues[3].uid && !page.container.mainContext.hasChanges)

        type("Two ", in: try await open(3, page, list))
        type("Three ", in: try await open(4, page, list))
        store(page)
        #expect(page.cues[3].editedText == "Two Line 4" && page.cues[4].editedText == "Three Line 5", "From one box to the next")
        model.searchText = "Line 20"
        try await page.wait("The filter hides the line") { !model.sttCompareRows.contains(page.cues[4].uid) && box(page, list) == nil }
        model.searchText = ""
        try await page.wait("Every line is back") { model.sttCompareRows.count == 300 }

        type("Four ", in: try await open(6, page, list))
        let clip = list.scrollView.contentView
        for step in 1...40 {
            clip.scroll(to: CGPoint(x: 0, y: CGFloat(step) * 120))
            list.scrollView.reflectScrolledClipView(clip)
            try await Task.sleep(for: .milliseconds(2))
        }
        try await page.wait("The row shows another line") { box(page, list) == nil && page.editor == nil }
        #expect(page.cues[6].editedText == "Four Line 7")
        page.press(.enter)
        try await page.wait("Return brings the line back into sight") { page.editor?.string == "Four Line 7" && page.editor?.isDescendant(of: list.scrollView) == true }
        page.press(.escape)
        for line in [6, 4, 3, 1] {
            undo.undo()
            #expect(page.cues[line].editedText == "Line \(line + 1)")
        }
        #expect(!undo.canUndo)
    }

    @Test("The menu of a row still opens Frame & Subtitle")
    func opensSheetFromMenu() async throws {
        let (page, list, _) = try await page()
        defer { page.close() }
        let grip = try list.handle(page.cues[2].uid), point = grip.convert(CGPoint(x: grip.bounds.midX, y: grip.bounds.midY), to: nil)
        let click = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: page.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let menu = try #require(grip.menu(for: click)), item = try #require(menu.items.firstIndex { $0.title == "Open Frame & Subtitle" })
        menu.performActionForItem(at: item)
        try await page.wait("The sheet") { page.window.shownSheet != nil }
        #expect(page.model.selectedCueUID == page.cues[2].uid)
    }

    // MARK: - Text that is cut off

    private static let long = "I was going to tell you about the letter, but the harbor was already closed when the last boat came in, and nobody knew where you were."

    @Test("The pointer gets all of the text over a row that cuts it off, and nothing over the others")
    func showsCutOffText() async throws {
        let (page, list, _) = try await page {
            $0.cues[1].editedText = Self.long
            $0.cues[2].editedText = "Two short\nlines"
        }
        defer { page.close() }
        func help(_ line: Int) throws -> String {
            let grip = try list.handle(page.cues[line].uid)
            return grip.view(grip, stringForToolTip: 0, point: .zero, userData: nil)
        }
        #expect(try help(0) == "" && help(2) == "")
        #expect(try help(1) == Self.long)
        let grip = try list.handle(page.cues[1].uid)
        let area = try #require(grip.trackingAreas.first { !$0.options.contains(.cursorUpdate) }, "The pointer is followed there")
        #expect(area.rect.minX > 300 && area.rect.maxX == grip.bounds.maxX, "Only over the text: \(area.rect)")
        page.cues[1].editedText = "Short"
        #expect(try help(1) == "", "It is looked up when the pointer rests there")
    }

    @Test("A text box in Compact and Detailed does the same for text with too many lines", arguments: Page.editableModes)
    func showsCutOffTextInBoxes(mode: STTCompareViewMode) async throws {
        let page = try Page(lines: 4, mode: mode), long = Array(repeating: Self.long, count: 6).joined(separator: " ")
        defer { page.close() }
        page.cues[1].editedText = long
        _ = try await page.list()
        func help(_ text: String) async throws -> String {
            let field = try #require(try await page.field(text) as? SubtitleField)
            return field.view(field, stringForToolTip: 0, point: .zero, userData: nil)
        }
        #expect(try await help(long) == long)
        #expect(try await help("Line 1").hasPrefix("Edit "))
    }

    // MARK: - Speed

    @Test("Typing in a row of a long list looks at no other line")
    func typesFast() async throws {
        let (page, list, _) = try await page(lines: 400), clock = ContinuousClock()
        defer { page.close() }
        let editor = try await open(5, page, list)
        try await page.settle()
        var times: [Duration] = []
        for _ in 0..<60 {
            let start = clock.now
            type("a", in: editor)
            // What the page does with the letter comes after it, in the next turns of the run loop.
            for _ in 0..<3 {
                await withCheckedContinuation { next in RunLoop.main.perform(inModes: [.common]) { next.resume() } }
                page.window.contentView?.layoutSubtreeIfNeeded()
                CATransaction.flush()
            }
            times.append(clock.now - start)
            try await Task.sleep(for: .milliseconds(8))
        }
        times.sort()
        store(page)
        // Without optimization. Reading all 400 lines for a letter took 140 ms.
        #expect(times[30] < .milliseconds(40), "\(times[30]), and \(times[56]) for one in twenty")
        #expect(page.cues[5].editedText == String(repeating: "a", count: 60) + "Line 6")
    }
}
