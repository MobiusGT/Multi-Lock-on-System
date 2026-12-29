import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// The list of STT Compare with a few rows that show one line after another.
@Suite("18h STT Compare on screen: a long list", .serialized, .onScreen)
@MainActor
struct STTCompareScrollTests {
    /// Counts what is looked up in the dictionary of macOS.
    @MainActor
    private final class Dictionary {
        private(set) var words = 0

        var counted: SpellingDictionary {
            SpellingDictionary(
                unknown: { words, _ in
                    self.words += words.count
                    return words.filter { $0.hasPrefix("Ych") }
                },
                guesses: { _, _ in [] }, languages: { ["en"] }
            )
        }
    }

    /// Lines that differ in everything a row can show.
    private func page(_ dictionary: Dictionary, mode: STTCompareViewMode, lines: Int = 300) throws -> Page {
        let page = try Page(lines: lines, mode: mode)
        for (place, cue) in page.cues.enumerated() {
            var text = "Line \(place + 1) \(place % 4 == 1 ? "Ychko , wait" : "for the harbor")"
            if place % 5 == 2 { text += "\nand a second row" }
            cue.editedText = text
            if place % 3 == 0 { cue.isVerified = true }
            if place % 6 == 3 { cue.flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue }
            cue.sttEnglish = place % 9 == 4 ? "Transcript \(place + 1), which is long enough to wrap in both layouts of the page" : "Transcript"
            if place % 7 == 5 { (cue.isSignMarked, cue.signComment) = (true, "Sign: note \(place + 1)") }
        }
        try page.container.mainContext.save()
        page.model.spellingDictionary = dictionary.counted
        page.show(STTComparePage())
        return page
    }

    /// The rows in sight from the top: their lines and the texts in their boxes.
    private func rows(_ list: Page.List, _ page: Page) -> [(line: Int, texts: [String], frame: CGRect)] {
        page.window.contentView?.layoutSubtreeIfNeeded()
        guard let document = list.scrollView.documentView else { return [] }
        return document.subviews.compactMap { row in
            guard row.frame.intersects(list.scrollView.contentView.bounds),
                  let handle = page.views(RowHandle.HandleView.self, in: row).first,
                  let line = page.cues.firstIndex(where: { $0.uid == handle.rowID }) else { return nil }
            // Parts that a line does not have are far beside the list.
            let texts = page.views(NSTextField.self, in: row).filter { row.convert($0.bounds, from: $0).minX >= 0 }.map(\.stringValue)
            return (line, texts, row.frame)
        }
        .sorted { $0.frame.minY < $1.frame.minY }
    }

    private func scroll(_ list: Page.List, to offset: CGFloat) {
        let clip = list.scrollView.contentView
        clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: CGPoint(x: 0, y: offset), size: clip.bounds.size)).origin)
        list.scrollView.reflectScrolledClipView(clip)
    }

    @Test("Scrolling shows every line whole and in order, builds no row and asks the dictionary for nothing", arguments: Page.editableModes)
    func scrolls(_ mode: STTCompareViewMode) async throws {
        let dictionary = Dictionary(), page = try page(dictionary, mode: mode)
        defer { page.close() }
        let list = try await page.list(), reused = try #require((list.scrollView as? ReusedRowScrollView)?.rows)
        try await page.wait("Every line was checked") { dictionary.words > 0 }
        try await page.settle()
        try await page.settle()
        let looked = dictionary.words, built = reused.builtCount
        #expect(built < 40, "\(built) rows for \(page.cues.count) lines")

        var seen: Set<Int> = []
        // Slow, fast, and jumps of several pages, down and up again.
        for (step, count) in [(24, 60), (90, 60), (700, 12), (2_600, 100), (-90, 40), (-1_900, 100)] as [(CGFloat, Int)] {
            for number in 0..<count {
                let before = list.offset
                scroll(list, to: before + step)
                // Other tests share the main thread.
                try await Task.sleep(for: .milliseconds(number % 4 == 0 ? 4 : 1))
                let rows = rows(list, page), sight = list.scrollView.contentView.bounds
                try #require(!rows.isEmpty)
                #expect(rows.map(\.line) == Array(rows[0].line..<rows[0].line + rows.count), "No line is missing or twice")
                let wrong = rows.filter { $0.texts.first != page.cues[$0.line].editedText }
                #expect(wrong.isEmpty, "A row in sight shows its own text, not \(wrong) at \(sight) after \(step)")
                #expect(rows.allSatisfy { row in
                    row.texts.dropFirst().filter { $0.hasPrefix("Sign:") } == (page.cues[row.line].isSignMarked ? [page.cues[row.line].signComment] : [])
                }, "And its own note")
                #expect(rows[0].line == 0 || rows[0].frame.minY <= sight.minY + 12)
                #expect(rows.last!.line == page.cues.count - 1 || rows.last!.frame.maxY >= sight.maxY - 12)
                seen.formUnion(rows.map(\.line))
                if list.offset == before { break }
            }
        }
        #expect(seen.contains(0) && seen.contains(page.cues.count - 1))
        #expect(dictionary.words == looked, "Lines that were checked are never checked again")
        #expect(reused.builtCount - built <= 6, "Rows are used again: \(built), then \(reused.builtCount)")

        // A line that changed is.
        page.model.updateCueText(uid: page.cues[0].uid, newText: "Ychle for the harbor", undoManager: nil)
        try await page.wait("The new word was checked") { dictionary.words == looked + 1 }
    }

    @Test("Rows that were used again drag, select, tag and open their menu for the line they show", arguments: Page.editableModes)
    func usesReusedRows(_ mode: STTCompareViewMode) async throws {
        let page = try page(Dictionary(), mode: mode, lines: 80), uids = page.cues.map(\.uid), model = page.model
        defer { page.close() }
        let list = try await page.list()
        for _ in 0..<30 { scroll(list, to: list.offset + 200) }
        model.goToCue(uids[40])
        try await page.wait("The jump arrives") { rows(list, page).contains { $0.line == 40 } }
        try await page.settle()

        page.drag(from: try list.handle(uids[40]), at: Space.sm, to: nil)
        #expect(model.selectedCueUID == uids[40])
        page.drag(from: try list.handle(uids[41]), to: nil, flags: .shift)
        #expect(model.lineSelection.ids == [uids[40], uids[41]])

        let row = try #require(list.scrollView.documentView?.subviews.first { page.views(RowHandle.HandleView.self, in: $0).first?.rowID == uids[40] })
        let click = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: try list.handle(uids[40]).middle, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: page.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let titles = row.menu(for: click)?.items.map(\.title) ?? []
        #expect(titles.contains("Move Up") && titles.contains("Combine Selected Lines") && titles.contains("Delete Line"), "\(titles)")

        model.clickCue(uids[40], in: uids, modifiers: [])
        page.drag(from: try list.handle(uids[40]), to: try list.handle(uids[41]).middle)
        var next = uids
        next.swapAt(40, 41)
        try await page.wait("The line is one further down") { model.sttCompareRows == next }
        try await page.settle()
        #expect(rows(list, page).allSatisfy { $0.texts.first == model.fetchCue(uid: next[$0.line])?.editedText || $0.line == 40 || $0.line == 41 })
    }

    /// Counts how often the parts of a row are drawn.
    @MainActor
    private final class Drawn { var parts = [Int](repeating: 0, count: RowSteps.count + 1) }

    private struct SteppedRow: View {
        let text: String
        let drawn: Drawn

        private struct Part: View {
            let step: Int
            let text: String
            let drawn: Drawn

            var body: some View {
                let _ = drawn.parts[step] += 1
                Text("\(text) \(step)")
            }
        }

        var body: some View {
            VStack { ForEach(1..<RowSteps.count + 1, id: \.self) { step in RowPart(step: step) { Part(step: step, text: text, drawn: drawn) } } }
        }
    }

    @Test("19c: each step of a row draws its own part and no other")
    func stepsDrawTheirPart() throws {
        let steps = RowSteps(), drawn = Drawn()
        func root(_ text: String) -> some View { SteppedRow(text: text, drawn: drawn).environment(steps) }
        let host = NSHostingView(rootView: root("One")), window = NSWindow(contentRect: CGRect(x: -5_000, y: -5_000, width: 200, height: 300), styleMask: [], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        #expect(drawn.parts.dropFirst().allSatisfy { $0 == 1 })

        steps.start(with: 1)
        host.rootView = root("Two")
        host.layoutSubtreeIfNeeded()
        #expect(drawn.parts.dropFirst() == [2, 1, 1, 1, 1, 1, 1, 1, 1], "The others still show the line before")
        for step in 2...RowSteps.count {
            let before = drawn.parts
            steps.takeNext()
            host.layoutSubtreeIfNeeded()
            let changed = drawn.parts.indices.filter { drawn.parts[$0] != before[$0] }
            #expect(changed == [step], "Step \(step) drew \(changed)")
        }
    }

    @Test("19c: a row keeps its size until it is ready for its next line", arguments: Page.editableModes)
    func keepsSize(mode: STTCompareViewMode) async throws {
        let page = try page(Dictionary(), mode: mode)
        defer { page.close() }
        let list = try await page.list(), document = try #require(list.scrollView.documentView)
        try await page.settle()
        func frames() -> [ObjectIdentifier: CGRect] { document.subviews.reduce(into: [:]) { $0[ObjectIdentifier($1)] = $1.frame } }
        var lines = 0, sizes = 0
        for _ in 0..<240 {
            let before = frames()
            scroll(list, to: list.offset + 24)
            for (row, frame) in frames() {
                guard let old = before[row] else { continue }
                // Rows come from the other end of the list.
                if abs(frame.minY - old.minY) > 300 { lines += 1 }
                if frame.size != old.size { sizes += 1 }
            }
        }
        // Another size makes SwiftUI lay out the whole row, which takes half a frame.
        #expect(lines > 8, "\(lines) rows went on to another line")
        #expect(sizes <= lines, "\(sizes) other sizes for \(lines) lines")
    }

    @Test("Parts that a line does not have leave no gap, whether the row had them before or not")
    func leavesNoGaps() async throws {
        let page = try Page(lines: 40, mode: .detailed)
        defer { page.close() }
        for (place, cue) in page.cues.enumerated() { (cue.editedText, cue.sttEnglish) = (place % 2 == 0 ? "Plain" : "Wait , now", "Transcript") }
        page.show(STTComparePage())
        let list = try await page.list()
        func heights() -> [Int: CGFloat] {
            rows(list, page).reduce(into: [:]) { $0[$1.line] = $1.frame.height }
        }
        let fresh = try #require(heights()[0])
        for _ in 0..<20 { scroll(list, to: list.offset + 400); try await Task.sleep(for: .milliseconds(8)) }
        scroll(list, to: 0)
        try await page.settle()
        #expect(heights()[0] == fresh, "A row that showed a warning before is as tall as a new one")

        // Nor is a line that loses its warning taller than one that never had any.
        page.model.dismissHygiene(uid: page.cues[1].uid)
        try await page.wait("The warning takes no room any more") { heights()[1] == fresh }
        page.model.restoreDismissedHygiene(for: page.cues[1].jobUID)
        try await page.wait("It is back with its room") { heights()[1].map { $0 > fresh + 20 } == true }

        // Several badges, and none again.
        page.cues[0].isVerified = true
        page.cues[0].flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue
        try await page.settle()
        page.cues[0].isVerified = false
        page.cues[0].flagReasonsRaw = ""
        try await page.wait("The badges take no room any more") { heights()[0] == fresh }
    }

    /// The width of the page in a window of 1160 and of 880 points, beside the sidebar.
    @Test("18i: a line of the table is two rows tall, and grows only for what it has to show", arguments: [940, 660] as [CGFloat])
    func tableRows(width: CGFloat) async throws {
        let page = try Page(lines: 8, mode: .compact), isWide = width > 800
        defer { page.close() }
        page.window.setContentSize(CGSize(width: width, height: 700))
        let long = "This line is long enough that no page of any width can show it in one row, so it has to wrap in its box as before."
        for cue in page.cues { cue.sttEnglish = "Transcript" }
        (page.cues[1].isVerified, page.cues[1].zoneRaw) = (true, ZoneKind.top.rawValue)
        (page.cues[5].isKaraoke, page.cues[5].zoneRaw) = (true, ZoneKind.top.rawValue)
        (page.cues[2].engineBText, page.cues[2].stage2Confidence) = ("Line 3", 0.6)
        (page.cues[2].timingWarningReason, page.cues[2].hasLowTimingConfidence) = ("Check the start", true)
        page.cues[3].editedText = long
        page.cues[4].editedText = "Wait , now"
        page.show(STTComparePage(), size: CGSize(width: width, height: 700))
        let list = try await page.list(), names = ["Approve Text", "Approve Timing", "Mark as Sign", "Opening", "Ending", "Karaoke"]
        try await page.wait("The warning is there") { !page.frames("Fix").isEmpty }
        try await page.settle()
        let heights = rows(list, page).reduce(into: [Int: CGFloat]()) { $0[$1.line] = $1.frame.height }, plain = try #require(heights[0])

        // Before, the number, the time, the badges and the buttons were four rows, and a line was 104 points tall.
        #expect(plain <= (isWide ? 68 : 88), "\(plain)")
        #expect(heights[1] == plain, "Neither the check mark nor the Top badge needs another row: \(String(describing: heights[1]))")
        if isWide { #expect(heights[5] == plain, "Nor does a song at the top: \(String(describing: heights[5]))") }
        #expect(heights[2].map { isWide ? $0 == plain : $0 >= plain } == true, "The scores fit as symbols: \(String(describing: heights[2]))")
        #expect(heights[3].map { $0 >= plain + 12 } == true, "The box grows with its text")
        #expect(heights[4].map { $0 >= plain + 16 } == true, "The warning gets a row of its own")

        // Every button is there, next to each other, inside of the page and not cut off.
        let buttons: [CGRect] = try names.map { name in try #require(page.frames(name).min { $0.minY < $1.minY }, "\(name)") }
        let lines = Set(buttons.map { frame in Int((frame.midY / 6).rounded()) })
        #expect(isWide ? lines.count == 1 : lines.count == 2, "\(buttons)")
        #expect(buttons.allSatisfy { $0.minX > 0 && $0.maxX < width })
        if isWide { #expect(zip(buttons, buttons.dropFirst()).allSatisfy { $0.maxX <= $1.minX }) }
        // And so are the three small ones, below the number and the time.
        let labels = ["Play audio clip for cue #1", "Verify cue #1 and advance", "Polish cue #1"]
        let small: [CGRect] = try labels.map { label in try #require(page.frames(label).first, "\(label)") }
        #expect(small.allSatisfy { frame in abs(frame.midY - small[0].midY) < 1 })
        #expect(small[0].minY > buttons[0].minY - 24 && small[0].maxY <= buttons[0].maxY + 12, "The second rows of both columns are side by side")
    }

    @Test("The squiggles of a line are made once, and again only when it changes")
    func keepsSquiggles() async throws {
        let dictionary = Dictionary(), page = try page(dictionary, mode: .detailed, lines: 40), index = SpellcheckIndex(dictionary: dictionary.counted)
        defer { page.close() }
        let job = page.cues[0].jobUID
        index.readPresets(of: [job], model: page.model)
        await index.refresh(page.cues, model: page.model)
        let made = index.drawnLineCount, looked = dictionary.words
        for _ in 0..<5 {
            #expect(index.squiggles(in: page.cues[1].editedText, of: page.cues[1]).count == 2)
            for cue in page.cues { _ = index.squiggles(in: cue.editedText, of: cue) }
        }
        #expect(index.drawnLineCount == made && dictionary.words == looked)
        page.cues[1].editedText = "Ychko is here"
        #expect(index.squiggles(in: page.cues[1].editedText, of: page.cues[1]).count == 1 && index.drawnLineCount == made + 1)
    }
}
