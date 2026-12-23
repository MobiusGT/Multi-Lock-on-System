import AppKit
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

/// The same page as in `STTCompareInteractionTests`, with events made for its window only.
@Suite("18d STT Compare on screen: underlines, several lines and the lifted row", .serialized, .onScreen)
@MainActor
struct STTCompareEditingScreenTests {
    private static func page(_ texts: [String], layout: STTCompareLayoutMode = .splitTable, lines: Int? = nil) throws -> Page {
        let page = try Page(lines: lines ?? texts.count, layout: layout), context = page.container.mainContext
        for (cue, text) in zip(page.cues, texts) { cue.editedText = text }
        let preset = ShowPreset(name: "Show", glossaryEntries: [ShowGlossaryEntry(term: "Yohko"), ShowGlossaryEntry(term: "Kagariya")])
        context.insert(preset)
        page.model.selectedJobUID.flatMap(page.model.fetchJob)?.presetUID = preset.uid
        try context.save()
        return page
    }

    private func box(_ cue: SubtitleCue, on page: Page) async throws -> SubtitleField {
        try #require(try await page.field(cue.editedText) as? SubtitleField)
    }

    /// The underlined parts of the text that is on screen now.
    private func underlined(_ text: NSAttributedString) -> [String] {
        var found: [String] = []
        text.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if value != nil { found.append((text.string as NSString).substring(with: range)) }
        }
        return found
    }

    private func click(_ view: NSView, at point: CGPoint? = nil, _ flags: NSEvent.ModifierFlags = [], type: NSEvent.EventType = .leftMouseDown) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: point ?? view.middle, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!
    }

    // MARK: - Underlines

    @Test("Rows underline a misspelled name and a wrong comma, with and without the focus, and never a Glossary name", arguments: STTCompareLayoutMode.allCases)
    func underlines(_ layout: STTCompareLayoutMode) async throws {
        let page = try Self.page(["Ychko , wait for Yohko at Kagariya.", "Yohko's here."], layout: layout), cue = page.cues[0]
        defer { page.close() }
        let box = try await box(cue, on: page), other = try await self.box(page.cues[1], on: page)
        try await page.wait("The row underlines both") { underlined(box.attributedStringValue) == ["Ychko", " , "] }
        #expect(underlined(other.attributedStringValue).isEmpty)
        let colors = [0, 6].map { box.attributedStringValue.attribute(.underlineColor, at: $0, effectiveRange: nil) as? NSColor }
        #expect(colors[0] != nil && colors[0] != colors[1], "A word and a comma look different")

        page.window.makeFirstResponder(box)
        let editor = try #require(page.editor), storage = try #require(editor.textStorage)
        try await page.wait("The text box underlines both") { underlined(storage) == ["Ychko", " , "] }
        #expect(!editor.isContinuousSpellCheckingEnabled && !editor.isGrammarCheckingEnabled, "macOS would underline every name")
        editor.insertText("Yohko", replacementRange: NSRange(location: 0, length: 5))
        try await page.wait("The word is right now") { cue.editedText == "Yohko , wait for Yohko at Kagariya." && underlined(storage) == [" , "] }
        #expect(page.editor === editor && editor.selectedRange().location == 5, "The caret stays where it was")
        page.window.makeFirstResponder(nil)
        try await page.wait("The row is only drawn again") { underlined(box.attributedStringValue) == [" , "] && page.editor == nil }
    }

    @Test("A right-click on an underlined word opens its menu in a row that has no focus, and corrects it in one step")
    func opensMenu() async throws {
        let page = try Self.page(["Ychko , wait!", "Is Ychko there?"]), cue = page.cues[0]
        defer { page.close() }
        let box = try await box(cue, on: page), undo = try #require(page.window.undoManager)
        try await page.wait("The row underlines both") { underlined(box.attributedStringValue) == ["Ychko", " , "] }
        func menu(_ place: CGPoint) -> [String] {
            (box.menu(for: click(box, at: place, type: .rightMouseDown))?.items ?? []).filter { !$0.isSeparatorItem }.map(\.title)
        }
        let marks = page.model.fetchCue(uid: cue.uid).map { _ in SpellcheckMarks(box) }
        let word = try #require(marks?.middle(of: "Ychko")), comma = try #require(marks?.middle(of: " , "))
        #expect(menu(word) == ["Yohko (Glossary)", "Replace All “Ychko” (2 lines)", "Add “Ychko” to Glossary"])
        #expect(menu(comma) == ["Fix Punctuation: “, ”", "Dismiss Warning"])
        #expect(!menu(CGPoint(x: box.convert(box.bounds, to: nil).maxX - 8, y: word.y)).contains { $0.contains("Glossary") })
        #expect(page.editor == nil && page.model.lineSelection.ids.isEmpty)

        let shown = try #require(box.menu(for: click(box, at: word, type: .rightMouseDown)))
        shown.performActionForItem(at: 0)
        try await page.wait("The name is right") { cue.editedText == "Yohko , wait!" && underlined(box.attributedStringValue) == [" , "] }
        #expect(undo.undoActionName == "Correct Spelling")
        undo.undo()
        try await page.wait("One undo brings it back") { box.stringValue == "Ychko , wait!" }

        // While the line is being typed in, the menu of the text box has the same items on top.
        page.window.makeFirstResponder(box)
        let editor = try #require(page.editor)
        let items = box.textView(editor, menu: NSMenu(), for: click(box, type: .rightMouseDown), at: 2)?.items.map(\.title) ?? []
        #expect(items.first == "Yohko (Glossary)" && items.contains("Add “Ychko” to Glossary"))
        editor.insertText("!", replacementRange: NSRange(location: 13, length: 0))
        try await page.settle()
        box.textView(editor, menu: NSMenu(), for: click(box, type: .rightMouseDown), at: 2)?.performActionForItem(at: 0)
        try await page.wait("Typing and the correction are both there") { editor.string == "Yohko , wait!!" && cue.editedText == "Yohko , wait!!" }
        editor.undoManager?.undo()
        try await page.wait("⌘Z in the text box takes back the correction first") { editor.string == "Ychko , wait!!" }
        editor.undoManager?.undo()
        try await page.wait("And then the typing") { editor.string == "Ychko , wait!" }
    }

    @Test("A word added to the Glossary loses its underline in every row at once")
    func addsToGlossary() async throws {
        let page = try Self.page(["Ychko one", "Ychko two", "Ychko's three"])
        defer { page.close() }
        var boxes: [SubtitleField] = []
        for cue in page.cues { boxes.append(try await box(cue, on: page)) }
        try await page.wait("Every row underlines it") { boxes.allSatisfy { underlined($0.attributedStringValue) == ["Ychko"] } }
        page.model.addSpellingToGlossary("Ychko", for: page.cues[0].jobUID, undoManager: page.window.undoManager)
        try await page.wait("No row does any more") { boxes.allSatisfy { underlined($0.attributedStringValue).isEmpty } }
        page.window.undoManager?.undo()
        try await page.wait("Undo brings the underlines back") { boxes.allSatisfy { underlined($0.attributedStringValue) == ["Ychko"] } }
    }

    @Test("A list of 400 lines has no text editor until someone types, and then one")
    func hasOneEditor() async throws {
        let page = try Self.page(["Ychko , wait!"], lines: 400)
        defer { page.close() }
        let list = try await page.list(), box = try await box(page.cues[0], on: page)
        func editors() -> Int { page.views(NSTextView.self, in: page.window.contentView).count }
        #expect(editors() == 0 && page.views(SubtitleField.self, in: list.scrollView).count < 40, "Only the rows in sight exist")
        page.window.makeFirstResponder(box)
        #expect(page.editor != nil)
        page.window.makeFirstResponder(nil)
        #expect(editors() == 0)
    }

    // MARK: - Several lines

    @Test("⇧-click and ⌘-click on the text of rows pick lines without typing, and a plain click types", arguments: STTCompareLayoutMode.allCases)
    func picksLines(_ layout: STTCompareLayoutMode) async throws {
        let page = try Page(lines: 3, layout: layout), uids = page.cues.map(\.uid), model = page.model
        defer { page.close() }
        let list = try await page.list()
        func box(_ line: Int) throws -> NSTextField { try #require(list.fields.first { $0.stringValue == page.cues[line].editedText }) }
        page.window.makeFirstResponder(try box(0))
        try await page.wait("Line 1 has the focus") { model.selectedCueUID == uids[0] && page.editor != nil }
        try box(1).mouseDown(with: click(box(1), .shift))
        #expect(model.lineSelection.ids == Set(uids[0...1]) && model.selectedCueUID == uids[0])
        try await page.wait("Picking lines ends the typing") { page.editor == nil }
        try box(0).mouseDown(with: click(box(0), .command))
        #expect(model.lineSelection.ids.isEmpty && model.selectedCueUID == uids[1])
        #expect(page.cues.map(\.editedText) == ["Line 1", "Line 2", "Line 3"])
    }

    @Test("The bar over the filters tags, combines and clears the selection, and the rows stay where they are")
    func usesSelectionBar() async throws {
        let page = try Page(lines: 4, layout: .splitTable), uids = page.cues.map(\.uid), model = page.model
        defer { page.close() }
        let list = try await page.list(), undo = try #require(page.window.undoManager), top = try list.handle(uids[0]).middle
        #expect(page.buttons("Clear Selection").isEmpty)
        model.clickCue(uids[0], in: uids, modifiers: [])
        model.clickCue(uids[2], in: uids, modifiers: .command)
        page.cues[2].cueLocks = [.text]
        try await page.wait("The bar") { !page.buttons("Clear Selection").isEmpty }
        // The first button with this name is the one in the bar.
        try await page.press("Opening") { page.cues[0].song == SongTag(section: .op) }
        #expect(page.cues.map(\.song.section) == [.op, .none, .none, .none] && undo.undoActionName == "Mark as OP")
        page.cues[2].cueLocks = []
        try await page.press("Karaoke") { page.cues[2].song.isKaraoke }
        #expect(page.cues.map(\.song.label) == ["Opening Karaoke", nil, "Karaoke", nil] && page.cues[1].song.isEmpty)
        #expect(try list.handle(uids[0]).middle == top, "Nothing moved under the pointer")
        try await page.press("Combine Selected") { model.fetchCues().count == 3 }
        #expect(model.fetchCues().map(\.editedText) == ["Line 1", "Line 2", "Line 4"] && page.cues[0].endMs == 3_900)
        undo.undo()
        #expect(model.fetchCues().map(\.uid) == uids)
        model.clickCue(uids[1], in: uids, modifiers: [])
        model.clickCue(uids[3], in: uids, modifiers: .shift)
        try await page.press("Clear Selection") { model.lineSelection.ids.isEmpty }
        #expect(model.selectedCueUID == uids[1])
    }

    @Test("Escape ends a selection and is used up, so macOS has nothing to beep about")
    func escapes() async throws {
        let page = try Page(lines: 3, layout: .cards), uids = page.cues.map(\.uid), model = page.model
        defer { page.close() }
        _ = try await page.list()
        model.clickCue(uids[0], in: uids, modifiers: [])
        model.clickCue(uids[2], in: uids, modifiers: .shift)
        let monitors = page.views(ReviewKeyMonitor.Host.self, in: page.window.contentView)
        let isUsed = { monitors.contains { $0.receives(KeyDown(page.event(.escape))) } }
        #expect(isUsed() && model.lineSelection.ids.isEmpty && model.selectedCueUID == uids[0])
        #expect(!isUsed(), "Without a selection the key goes on")
    }

    // MARK: - The lifted row

    @Test("While a row is dragged, the rows it passes slide out of its way, and they are where the drop puts them", arguments: STTCompareLayoutMode.allCases)
    func liftsRow(_ layout: STTCompareLayoutMode) async throws {
        let page = try Page(lines: 4, layout: layout), uids = page.cues.map(\.uid), times = page.times
        defer { page.close() }
        // Cards are so tall that only two of them are there.
        let list = try await page.list(), handles = try uids.prefix(layout == .cards ? 2 : 4).map { try list.handle($0) }
        let places = handles.map(\.middle.y)
        var held: [CGFloat] = []
        page.drag(from: handles[0], to: handles[1].middle) { held = handles.map(\.middle.y) }
        // The second row has gone up into the first place. The ones below have not moved.
        #expect(abs(held[1] - places[0]) < 1 && zip(held, places).dropFirst(2).allSatisfy { abs($0 - $1) < 1 })
        try await page.wait("The new order") { page.model.sttCompareRows == [uids[1], uids[0], uids[2], uids[3]] }
        try await page.settle()
        #expect(try abs(list.handle(uids[1]).middle.y - places[0]) < 1 && abs(list.handle(uids[0]).middle.y - places[1]) < 1)
        #expect(page.times == times && page.window.undoManager?.undoActionName == "Move Line")

        // Up again, and Escape puts everything back.
        page.drag(from: try list.handle(uids[0]), to: try list.handle(uids[1]).middle, escape: true) { held = handles.map(\.middle.y) }
        #expect(abs(held[1] - places[1]) < 1, "The first row made room")
        try await page.settle()
        #expect(try abs(list.handle(uids[1]).middle.y - places[0]) < 1 && page.model.sttCompareRows == [uids[1], uids[0], uids[2], uids[3]])
        page.window.undoManager?.undo()
        try await page.wait("One undo") { page.model.sttCompareRows == uids }
        #expect(page.window.undoManager?.canUndo == false)
    }

    @Test("Dragging one of several selected rows takes all of them along as one block, with one undo step", arguments: [[0, 1], [0, 2], [2, 0]])
    func dragsBlock(_ picked: [Int]) async throws {
        let page = try Page(lines: 5, layout: .splitTable), uids = page.cues.map(\.uid), times = page.times, model = page.model
        defer { page.close() }
        let list = try await page.list(), undo = try #require(page.window.undoManager)
        model.clickCue(uids[picked[0]], in: uids, modifiers: [])
        model.clickCue(uids[picked[1]], in: uids, modifiers: .command)
        let block = picked.sorted().map { uids[$0] }, rest = uids.filter { !block.contains($0) }
        try page.drag(from: list.handle(uids[picked[0]]), to: list.handle(uids[4]).middle)
        try await page.wait("The block is at the end") { model.sttCompareRows == rest + block }
        #expect(page.times == times && undo.undoActionName == "Move Lines" && model.lineSelection.ids == Set(block))
        try await page.settle()
        undo.undo()
        try await page.wait("One undo") { model.sttCompareRows == uids }
        #expect(!undo.canUndo && page.times == times)
    }
}

/// Where the underlined parts of a text box are in its window.
@MainActor
private struct SpellcheckMarks {
    let box: SubtitleField

    init(_ box: SubtitleField) { self.box = box }

    func middle(of text: String) -> CGPoint? {
        let range = (box.stringValue as NSString).range(of: text)
        guard let frame = box.frames(of: SubtitleSquiggle(range: range, kind: .spelling(word: text))).first else { return nil }
        return box.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
    }
}
