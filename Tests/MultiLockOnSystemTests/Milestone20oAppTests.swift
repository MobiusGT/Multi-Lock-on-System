import AppKit
import MultiLockOnSystemKit
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// What a list draws in the background or shares between its rows, so a frame at 120 Hz is long enough.
@Suite("20o Pictures of text, shared rows and the menu bar", .serialized, .onScreen)
@MainActor
struct Milestone20oAppTests {
    // MARK: - Pictures of text

    /// Whether a view shows a picture with something in it.
    private func isPainted(_ view: NSView) -> Bool {
        guard let contents = view.layer?.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return false }
        let bitmap = NSBitmapImageRep(cgImage: contents as! CGImage)
        return (0..<bitmap.pixelsHigh).contains { y in (0..<bitmap.pixelsWide).contains { bitmap.colorAt(x: $0, y: y)?.alphaComponent ?? 0 > 0.5 } }
    }

    @Test("A text box that nobody types in is a picture of its text, and VoiceOver, the menus and a click get the real one")
    func restingBox() async throws {
        let page = try Page(lines: 2, mode: .compact)
        defer { page.close() }
        _ = try await page.list()
        let box = try #require(try await page.field("Line 1") as? SubtitleField), cell = try #require(box.cell)
        let face = try #require(box.subviews.compactMap { $0 as? PaintedView }.first)
        try await page.wait("The picture") { isPainted(face) }
        #expect(!face.isHidden && box.attributedStringValue.string == "Line 1")
        #expect(cell.accessibilityValue() as? String == "Line 1" && cell.accessibilityNumberOfCharacters() == 6)
        #expect(cell.accessibilityString(for: NSRange(location: 0, length: 4)) == "Line" && cell.accessibilityString(for: NSRange(location: 5, length: 9)) == nil)
        #expect(box.menu(for: try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )))?.items.isEmpty != false)

        page.window.makeFirstResponder(box)
        #expect(page.editor?.string == "Line 1" && face.isHidden, "Never two texts on top of each other")
        #expect(page.editor?.textLayoutManager == nil, "One line needs no TextKit 2")
        page.editor?.insertText("My ", replacementRange: NSRange(location: 0, length: 0))
        page.window.makeFirstResponder(nil)
        try await page.wait("A picture again") { !face.isHidden && box.stringValue == "My Line 1" && isPainted(face) }
        #expect(page.cues[0].editedText == "My Line 1")

        page.cues[0].editedText = ""
        try await page.wait("An empty box says what it is for") { box.stringValue.isEmpty && box.placeholderString?.isEmpty == false }
        #expect(face.layer?.contents == nil)
        page.cues[0].editedText = "Back"
        try await page.wait("The hint makes room") { box.stringValue == "Back" && box.placeholderString == nil }
    }

    @Test("Frames get as much of their numbers as there is room for")
    func paintedText() {
        let text = PaintedText(texts: ["F 25 → F 46 · 22 frames", "F 25 → F 46", "F 25"], font: .caption2)
        let widths = text.texts.map { text.size(of: $0).width }
        #expect(widths == widths.sorted(by: >) && Set(widths).count == 3)
        #expect(text.text(in: .infinity) == text.texts[0] && text.text(in: widths[0]) == text.texts[0])
        #expect(text.text(in: widths[0] - 1) == text.texts[1] && text.text(in: widths[2]) == text.texts[2])
        #expect(text.text(in: 0) == text.texts[2], "The shortest, when none fits")
        #expect(text.size(of: "F 99") == text.size(of: "F 25"), "Digits of one width are measured once")
    }

    @Test("A row of Classic has a picture, and VoiceOver finds its number, its times and its text")
    func classicFace() async throws {
        let page = try Page(lines: 3, mode: .classic)
        defer { page.close() }
        page.cues[1].editedText = "Two\nlines"
        _ = try await page.list()
        try await page.wait("Pictures") {
            let faces = page.views(ClassicRowFaceView.self, in: page.window.contentView)
            return faces.count >= 3 && faces.prefix(3).allSatisfy(isPainted)
        }
        let face = try #require(page.views(ClassicRowFaceView.self, in: page.window.contentView).first { $0.content?.index == 2 })
        let parts = (face.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        #expect(parts.first?.accessibilityLabel() == "Move line 2" && parts.first?.accessibilityCustomActions()?.map(\.name) == ["Move Up", "Move Down"])
        #expect(parts.dropFirst().map { $0.accessibilityValue() as? String } == ["002", face.content?.start, face.content?.end, "Two lines"])
    }

    @Test("The transcripts of a row in the Table are one picture, and VoiceOver finds each of them where it is")
    func transcripts() async throws {
        let page = try Page(lines: 2, mode: .compact)
        defer { page.close() }
        for cue in page.cues { (cue.sttOriginal, cue.sttRomanized, cue.sttEnglish) = ("これは試験です", "kore wa shiken desu", "This is a test") }
        _ = try await page.list()
        func faces() -> [PaintedParagraphsView] { page.views(PaintedParagraphsView.self, in: page.window.contentView) }
        try await page.wait("Pictures") { faces().count >= 2 && faces().allSatisfy(isPainted) }
        let face = try #require(faces().first)
        let parts = (face.accessibilityChildren() ?? []).compactMap { $0 as? NSAccessibilityElement }
        #expect(parts.map { $0.accessibilityValue() as? String } == ["これは試験です", "kore wa shiken desu", "This is a test"])
        let frames = parts.map { $0.accessibilityFrame() }, own = face.accessibilityFrame()
        #expect(zip(frames, frames.dropFirst()).allSatisfy { $0.minY >= $1.maxY }, "Below each other: \(frames)")
        #expect(frames.allSatisfy { own.insetBy(dx: -1, dy: -1).contains($0) }, "\(frames) in \(own)")
        #expect(frames[2].width < frames[0].width, "Room for the button")
    }

    // MARK: - Work for a frame

    @Test("A line with more parts counts as more work, and its steps add up to the row", arguments: ["cards", "table", "whole", "even"])
    func rowCosts(name: String) {
        let costs: RowCosts = switch name { case "cards": .cards; case "table": .table; case "whole": .whole; default: .even }
        #expect(costs.steps.count == RowSteps.count)
        for shape in [RowShape(), .sign, [.sign, .song, .warning], [.top, .verified, .speaker]] {
            let steps = (1...RowSteps.count).map { costs.cost(of: $0, for: shape) }
            #expect(abs(steps.reduce(0, +) - costs.total(for: shape)) < 0.001 && costs.total(for: shape) >= costs.total)
        }
        if name == "cards" || name == "table" { #expect(costs.total(for: .sign) > costs.total) }
    }

    @Test("The object of a row in Sub Compare stays when its row changes, and a new order keeps them all")
    func subCompareLines() {
        func row(_ index: Int) -> SubCompareRow { SubCompareRow(rowIndex: index, cells: [:], status: .identical, masterText: "Row \(index)", masterStartMs: index, masterEndMs: index + 1) }
        let list = SubCompareList()
        var rows = (0..<4).map(row)
        list.show(rows)
        let lines = list.lines
        rows[1].masterText = "Changed"
        list.show(rows)
        #expect(zip(list.lines, lines).allSatisfy { $0 === $1 } && list.lines[1].row.masterText == "Changed")
        list.show(rows.reversed())
        #expect(zip(list.lines.reversed(), lines).allSatisfy { $0 === $1 } && list.ids == rows.reversed().map(\.id))
        list.show([rows[2]])
        #expect(list.lines.count == 1 && list.lines[0] === lines[2])
    }

    @Test("The suggestions for a row in Sub Compare are below its approval buttons, never over them")
    func subCompareSuggestions() throws {
        let page = try Page(lines: 1, mode: .compact)
        defer { page.close() }
        let row = SubCompareRow(rowIndex: 1, cells: [:], status: .identical, masterText: "Row", masterStartMs: 0, masterEndMs: 2_000)
        func height(_ count: Int) -> CGFloat {
            let card = SubCompareRowCard(
                row: row, focus: FocusState<Bool>().projectedValue, signReason: nil, tracks: [], verdict: nil, showAIAssist: false, isSelected: false,
                isNearDuplicate: false, combineCount: 1, combineIssue: nil, isNarrow: false, showOriginalCC: false, showRomaji: false,
                showAITranslation: false, suggestions: (0..<count).map { LinePolishSuggestion(text: "Text \($0)", note: "Note") },
                isPolishing: false, undoManager: nil, onSelect: {}
            )
            return NSHostingController(rootView: card.environment(page.model)).sizeThatFits(in: CGSize(width: 900, height: 2_000)).height
        }
        let heights = (0...2).map(height)
        #expect(heights[1] - heights[0] >= heights[2] - heights[1] - 1 && heights[2] > heights[1], "\(heights)")
    }

    @Test("The menu bar shows a symbol while nothing runs, and the progress of a capture")
    func menuBarLabel() {
        typealias Label = MenuBarMonitorItem.Label
        #expect(Label(isActive: false, isPaused: false, fraction: 0.4) == Label(isActive: false, isPaused: false, fraction: 0.9), "Nothing to draw again")
        let running = Label(isActive: true, isPaused: false, fraction: 0.426), paused = Label(isActive: true, isPaused: true, fraction: 0.5)
        #expect(running.title == "43%" && running.value == "43 percent complete")
        #expect(running == Label(isActive: true, isPaused: false, fraction: 0.4299), "Only a whole percent is news")
        #expect(paused.title == "Paused" && paused.symbol != running.symbol && Label(isActive: true, isPaused: false, fraction: 7).title == "100%")
    }
}
