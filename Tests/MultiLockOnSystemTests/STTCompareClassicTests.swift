import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// Classic in a window off the screen: the video, the waveform, the editor and the list always show the same line.
@Suite("18m STT Compare: four modes, and the panes of Classic", .serialized, .onScreen)
@MainActor
struct STTCompareClassicTests {
    /// The page in a window of 880×560 and of 1160×760, without the sidebar and the toolbar.
    private static let small = CGSize(width: 660, height: 508), regular = CGSize(width: 940, height: 708)

    private func page(lines: Int = 12, size: CGSize = regular, video: URL? = nil, prepare: (Page) -> Void = { _ in }) async throws -> Page {
        let page = try Page(lines: lines, mode: .classic, video: video)
        prepare(page)
        try page.container.mainContext.save()
        page.model.selectedCueUID = page.cues[0].uid
        page.window.setContentSize(size)
        page.show(STTComparePage(), size: size)
        _ = try await page.list()
        _ = try await page.field(page.cues[0].editedText)
        QuietKeys.shared.cover(page.window)
        page.window.makeFirstResponder(nil)
        return page
    }

    /// The lines in sight, from the top.
    private func rows(_ page: Page, _ list: Page.List) -> [(line: Int, frame: CGRect)] {
        page.window.contentView?.layoutSubtreeIfNeeded()
        let stored = page.model.sttCompareRows, sight = list.scrollView.contentView.bounds
        return (list.scrollView.documentView?.subviews ?? []).compactMap { row in
            guard row.frame.intersects(sight), let uid = page.views(RowHandle.HandleView.self, in: row).first?.rowID,
                  let line = stored.firstIndex(of: uid) else { return nil }
            return (line, row.frame)
        }
        .sorted { $0.frame.minY < $1.frame.minY }
    }

    /// Left of the text, where a click only selects.
    private func click(_ line: Int, _ page: Page, _ list: Page.List, _ flags: NSEvent.ModifierFlags = []) throws {
        page.drag(from: try list.handle(page.cues[line].uid), at: Space.xl, to: nil, flags: flags)
    }

    /// The words of a line in the list. They are texts, not text boxes.
    private func listShows(_ text: String, _ page: Page) -> Bool { page.describes(text) }

    private nonisolated static let ffmpeg = DependencyResolver.resolve(tool: .ffmpeg).executablePath

    /// A video with a tone, 16 seconds long.
    private func makeClip(_ size: String = "320x240") async throws -> URL {
        let clip = FileManager.default.temporaryDirectory.appending(path: "mls-18m-\(UUID().uuidString).mkv")
        let output = try await LocalProcessBox().run(executable: try #require(Self.ffmpeg), arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc=s=\(size):r=25:d=16", "-f", "lavfi", "-i", "sine=f=330:d=16",
            "-c:v", "ffv1", "-c:a", "pcm_s16le", clip.path,
        ])
        try #require(output.status == 0, "\(output.detail)")
        return clip
    }

    private func closeVideo(_ page: Page) async throws {
        page.model.sttCompareViewMode = .compact
        try await page.wait("The video is closed") { page.model.galleryVideo == nil }
        await page.model.galleryTeardownTask?.value
        #expect(!page.model.galleryPlayer.isFileLoaded)
    }

    // MARK: - Modes

    @Test("Going through all four modes keeps the line, the filter, the search and what was typed, without a beep")
    func switchesModes() async throws {
        let page = try Page(lines: 12, mode: .detailed), model = page.model
        defer { page.close() }
        for cue in page.cues where cue.index % 2 == 0 { cue.isBookmarked = true }
        for cue in page.cues.prefix(8) { cue.editedText += " here" }
        try page.container.mainContext.save()
        _ = try await page.list()
        QuietKeys.shared.cover(page.window)
        try await page.press("Bookmarked 6") { model.sttCompareRows.count == 6 }
        model.searchText = "here"
        try await page.wait("Both filters") { model.sttCompareRows == [1, 3, 5, 7].map { page.cues[$0].uid } }
        let cue = page.cues[3], shown = model.sttCompareRows, undo = try #require(page.window.undoManager)
        model.selectedCueUID = cue.uid
        let beeps = QuietKeys.shared.caught

        for mode in [STTCompareViewMode.compact, .gallery, .classic, .detailed, .classic, .compact] {
            let before = cue.editedText, field = try await page.field(before)
            page.window.makeFirstResponder(field)
            try await page.wait("The text box has the focus") { page.editor != nil }
            try #require(page.editor).insertText("\(mode.title) ", replacementRange: NSRange(location: 0, length: 0))
            try await page.wait("The line has the new text") { cue.editedText == "\(mode.title) \(before)" }
            model.sttCompareViewMode = mode
            #expect(!page.container.mainContext.hasChanges, "What was typed is stored before \(mode) takes over")
            _ = try await page.field(cue.editedText)
            #expect(model.selectedCueUID == cue.uid && model.sttCompareRows == shown && model.searchText == "here", "\(mode)")
            try await page.wait("The filter is still on in \(mode)") { page.buttons("Bookmarked 4").count == 1 }
            try await page.settle()
            #expect(page.editor == nil, "The review keys work at once in \(mode)")
            page.press(.j)
            #expect(model.selectedCueUID == page.cues[5].uid, "\(mode)")
            page.press(.k)
            #expect(model.selectedCueUID == cue.uid, "\(mode)")
        }
        #expect(QuietKeys.shared.caught == beeps)
        for _ in 0..<6 { undo.undo() }
        #expect(cue.editedText == "Line 4 here" && !undo.canUndo, "One undo for each time something was typed")
    }

    @Test("The mode is saved when it changes, and a store for tests saves nothing")
    func savesMode() throws {
        let name = "mls-18m-\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name)), page = try Page(lines: 1, mode: .detailed)
        defer { store.removePersistentDomain(forName: name); page.close() }
        #expect(page.model.sttCompareDefaults == nil)
        page.model.sttCompareDefaults = store
        page.model.sttCompareViewMode = .classic
        #expect(STTCompareViewMode.load(from: store) == .classic)
        page.model.classicSplits = .init(top: 0.6, video: 0.4)
        #expect(ClassicWorkspaceLayoutSolver.Splits.load(from: store) == .init(), "Not while a divider still moves")
        page.model.saveClassicSplits()
        #expect(ClassicWorkspaceLayoutSolver.Splits.load(from: store) == .init(top: 0.6, video: 0.4))
    }

    // MARK: - One line in three panes

    @Test(
        "A click or an arrow key shows the line in the video, the waveform and the editor, and the list never jumps",
        .enabled(if: Self.ffmpeg != nil), .timeLimit(.minutes(1))
    )
    func followsLine() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try await page(lines: 14, video: clip), model = page.model, player = model.galleryPlayer, list = try await page.list()
        defer { page.close() }

        func check(_ line: Int, _ how: Comment) async throws {
            let cue = page.cues[line]
            #expect(model.selectedCueUID == cue.uid, how)
            _ = try await page.field(cue.editedText)
            _ = try await page.field(String(SubtitleCue.formatMs(cue.startMs).dropFirst(3)))
            _ = try await page.field(String(SubtitleCue.formatMs(cue.endMs).dropFirst(3)))
            try await page.wait("The waveform marks line \(line + 1). \(how)") {
                page.describes("Active cue \(SubtitleCue.formatMs(cue.startMs)) to \(SubtitleCue.formatMs(cue.endMs))")
            }
            try await page.wait("The video is paused at line \(line + 1). \(how)") {
                model.isGalleryVideoReady && !player.isPlaying && abs(player.currentPlayheadMs() - cue.startMs) <= 2
            }
        }
        try await check(0, "It opens there")
        let before = list.offset, beeps = QuietKeys.shared.caught
        try click(3, page, list)
        try await check(3, "A click")
        try await page.settle()
        #expect(list.offset == before, "A click leaves the list where it is")
        page.press(.down)
        try await check(4, "↓")
        page.press(.up)
        page.press(.up)
        try await check(2, "↑ ↑")
        #expect(list.offset == before, "So does a step to a line in sight")
        page.press(.space)
        try await page.wait("Space plays the video") { player.isPlaying }
        page.press(.down)
        try await check(3, "↓ while it plays")
        page.press(.period)
        try await page.wait("Period steps one frame") { player.currentPlayheadMs() >= page.cues[3].startMs + 38 }
        for _ in 0..<20 { page.press(.down, isRepeat: true) }
        try await check(13, "↓ held down stops at the last line")
        #expect(rows(page, list).contains { $0.line == 13 }, "The list came along")
        #expect(QuietKeys.shared.caught == beeps, "No key went past the page")

        try await closeVideo(page)
    }

    @Test("Without its video, Classic says so and everything else still works")
    func offline() async throws {
        let page = try await page(video: URL(filePath: "/Volumes/Away/Sample Show - 01.mkv")), cue = page.cues[1]
        defer { page.close() }
        try await page.wait("The panel instead of a picture") {
            page.describes("Media Offline. Source video unavailable. Sample Show - 01.mkv")
        }
        page.press(.down)
        #expect(page.model.selectedCueUID == cue.uid)
        _ = try await page.field("Line 2")
        try await page.press("Mark as Sign") { cue.isTaggedSign }
        try await page.wait("The list shows the tag") { self.listShows(LineMark.sign(comment: "").help, page) }
        try await page.press("Approve Timing") { cue.userApprovedTiming }
    }

    @Test("Typing, a tag and Trash change the list at once, each in one undo step")
    func editsLine() async throws {
        let page = try await page(lines: 6), model = page.model, undo = try #require(page.window.undoManager), list = try await page.list()
        defer { page.close() }
        let uids = page.cues.map(\.uid), cue = page.cues[1], start = page.cues.map(CueEditState.init)
        try click(1, page, list)
        let field = try await page.field("Line 2")
        page.window.makeFirstResponder(field)
        try #require(page.editor).insertText("Now ", replacementRange: NSRange(location: 0, length: 0))
        try await page.wait("The list shows what is typed") { cue.editedText == "Now Line 2" && self.listShows("Now Line 2", page) }
        page.press(.down)
        #expect(model.selectedCueUID == uids[1] && page.editor != nil, "↓ belongs to the text box")
        page.window.makeFirstResponder(nil)
        undo.undo()
        try await page.wait("One undo takes the typing back") { cue.editedText == "Line 2" && !undo.canUndo }

        try await page.press("Karaoke") { cue.song.isKaraoke }
        try await page.wait("The list shows the tag") { self.listShows(LineMark.karaoke.help, page) }
        undo.undo()
        #expect(page.cues.map(CueEditState.init) == start && !undo.canUndo)

        try await page.press("Delete line 2") { model.sttCompareRows == uids.filter { $0 != uids[1] } }
        #expect(model.selectedCueUID == uids[2], "Trash goes on to the next line")
        _ = try await page.field("Line 3")
        undo.undo()
        try await page.wait("One undo brings it back to its place") { model.sttCompareRows == uids }
        #expect(!undo.canUndo && page.model.fetchCues().map(\.editedText) == (1...6).map { "Line \($0)" })

        try click(3, page, list)
        try await page.press("Combine with Next") { model.fetchCues().count == 5 }
        undo.undo()
        #expect(model.fetchCues().count == 6 && !undo.canUndo)
    }

    @Test("The times can be typed. Nonsense goes back, a lock holds, and ⌘Z takes one change back")
    func typesTimes() async throws {
        let page = try await page(lines: 4), cue = page.cues[0], undo = try #require(page.window.undoManager)
        defer { page.close() }
        func type(_ text: String, over shown: String) async throws -> NSTextView {
            page.window.makeFirstResponder(try await page.field(shown))
            try await page.settle()
            let editor = try #require(page.editor)
            editor.insertText(text, replacementRange: NSRange(location: 0, length: shown.count))
            try await page.settle()
            return editor
        }
        #expect(cue.startMs == 1_000 && cue.endMs == 1_900)
        _ = try await type("0:01.250", over: "00:01.000")
        #expect(cue.startMs == 1_000, "Not while someone types")
        page.window.makeFirstResponder(nil)
        try await page.wait("The start moves, and the end stays") { cue.startMs == 1_250 && cue.endMs == 1_900 }
        try await page.wait("The list shows it") { self.listShows("00:00:01.250", page) }
        #expect(page.describes("0.65 seconds"))
        try await type("soon", over: "00:01.900").doCommand(by: #selector(NSResponder.insertNewline(_:)))
        _ = try await page.field("00:01.900")
        #expect(cue.endMs == 1_900)
        undo.undo()
        #expect(cue.startMs == 1_000 && !undo.canUndo)

        _ = try await type("0:01.800", over: "00:01.900")
        page.model.stepToCue(page.cues[1].uid)
        try await page.wait("A click on another line takes the time too") { cue.endMs == 1_800 && page.cues[1].endMs == 2_900 }
        undo.undo()
        page.model.stepToCue(cue.uid)
        page.window.makeFirstResponder(nil)

        cue.cueLocks = [.timing]
        let end = try await page.field("00:01.900")
        try await page.wait("Locked times cannot be typed over") { !end.isEnabled }
        #expect(try await !page.field("00:01.000").isEnabled)
    }

    @Test("⇧ and ⌘ select lines, the bar works on all of them, Esc ends it, and a row can be dragged")
    func selectsLines() async throws {
        let page = try await page(lines: 8), model = page.model, undo = try #require(page.window.undoManager), list = try await page.list()
        defer { page.close() }
        let uids = page.cues.map(\.uid), beeps = QuietKeys.shared.caught
        try click(1, page, list)
        try click(4, page, list, .shift)
        #expect(model.lineSelection.ids == Set(uids[1...4]))
        try click(2, page, list, .command)
        try click(6, page, list, .command)
        #expect(model.lineSelection.ids == [uids[1], uids[3], uids[4], uids[6]])
        try await page.wait("The bar counts them") { page.describes("4 lines selected") }
        page.press(.escape)
        #expect(model.lineSelection.ids.isEmpty && QuietKeys.shared.caught == beeps)

        try click(1, page, list)
        try click(3, page, list, .shift)
        try await page.wait("The bar is there") { page.describes("3 lines selected") }
        try await page.press("Ending") { page.cues[1...3].allSatisfy { $0.song.section == .ed } }
        #expect(page.cues.count { $0.song.section == .ed } == 3)
        undo.undo()
        #expect(page.cues.allSatisfy { $0.song == SongTag() } && !undo.canUndo)
        try await page.press("Combine Selected") { model.fetchCues().map(\.uid) == Array(uids[...1]) + Array(uids[4...]) }
        undo.undo()
        try await page.wait("They are lines of their own again") { model.sttCompareRows == uids }
        try click(5, page, list)
        try click(6, page, list, .shift)
        try await page.press("Delete Selected Lines") { model.fetchCues().map(\.uid) == Array(uids[...4]) + [uids[7]] }
        undo.undo()
        try await page.wait("Trash is undone in one step") { model.sttCompareRows == uids && !undo.canUndo }

        try click(0, page, list)
        try await page.settle()
        page.drag(from: try list.handle(uids[0]), to: try list.handle(uids[2]).middle)
        try await page.wait("The first line is the third") { model.sttCompareRows == [uids[1], uids[2], uids[0]] + uids[3...] }
        undo.undo()
        try await page.wait("And the first again") { model.sttCompareRows == uids }
        #expect(QuietKeys.shared.caught == beeps)
    }

    @Test("All of a row can be clicked, dragged and right-clicked, and a double-click left of the text opens its text box instead of a sheet")
    func gripsRow() async throws {
        let page = try await page(lines: 6), list = try await page.list(), uids = page.cues.map(\.uid)
        defer { page.close() }
        let grip = try list.handle(uids[2])
        #expect(grip.bounds.width == Self.regular.width - 2 * Space.margin && grip.bounds.height == LayoutMetric.classicRowHeight)
        let hit = try #require(page.window.contentView).hitTest(CGPoint(x: grip.middle.x + 200, y: grip.middle.y))
        #expect(hit === grip, "A click on the text reaches the row: \(String(describing: hit))")
        let click = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: grip.middle, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: page.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        ))
        let titles = grip.menu(for: click)?.items.map(\.title) ?? []
        #expect(titles.contains("Open Frame & Subtitle") && titles.contains("Delete Line"), "\(titles)")

        page.drag(from: grip, at: Space.xl, to: nil)
        try await page.settle()
        #expect(page.model.selectedCueUID == uids[2] && page.window.shownSheet == nil && page.editor == nil)
        page.drag(from: grip, to: nil, flags: .command, clicks: 2)
        try await page.settle()
        #expect(page.editor == nil, "Two quick ⌘-clicks only select")
        page.model.lineSelection = LineSelection()
        page.drag(from: grip, at: Space.xl, to: nil, clicks: 2)
        try await page.wait("The text box in the row") { page.editor?.isDescendant(of: list.scrollView) == true }
        #expect(page.model.selectedCueUID == uids[2] && page.window.shownSheet == nil)
    }

    // MARK: - The list

    @Test("The list shows every line in one low row, builds no new ones, and asks the dictionary for nothing while it scrolls")
    func scrolls() async throws {
        var words = 0
        let page = try await page(lines: 400) { page in
            for (place, cue) in page.cues.enumerated() {
                cue.editedText = "Line \(place + 1) \(place % 4 == 1 ? "Ychko , wait" : "for the harbor")" + (place % 5 == 2 ? "\nand a second row" : "")
                cue.isVerified = place % 3 == 0
                if place % 7 == 5 { (cue.isSignMarked, cue.signComment) = (true, "Sign: note") }
                if place % 6 == 0 { cue.song = SongTag(section: .op, isKaraoke: true) }
            }
            page.model.spellingDictionary = SpellingDictionary(
                unknown: { list, _ in
                    words += list.count
                    return list.filter { $0.hasPrefix("Ych") }
                },
                guesses: { _, _ in [] }, languages: { ["en"] }
            )
        }
        defer { page.close() }
        let list = try await page.list(), reused = try #require((list.scrollView as? ReusedRowScrollView)?.rows)
        try await page.wait("Every line was checked") { words > 0 }
        try await page.settle()
        try await page.settle()
        let looked = words, built = reused.builtCount
        #expect(rows(page, list).count >= 8 && built < 60, "\(built) rows for 400 lines")
        #expect(page.views(NSTextField.self, in: list.scrollView).isEmpty, "The one text box is in the editor")

        var seen: Set<Int> = []
        for (step, count) in [(20, 60), (90, 60), (600, 30), (-1_300, 20)] as [(CGFloat, Int)] {
            for _ in 0..<count {
                let clip = list.scrollView.contentView, before = list.offset
                clip.scroll(to: clip.constrainBoundsRect(CGRect(origin: CGPoint(x: 0, y: before + step), size: clip.bounds.size)).origin)
                list.scrollView.reflectScrolledClipView(clip)
                try await Task.sleep(for: .milliseconds(1))
                let rows = rows(page, list)
                try #require(!rows.isEmpty)
                #expect(rows.map(\.line) == Array(rows[0].line..<rows[0].line + rows.count), "No line is missing or twice")
                #expect(rows.allSatisfy { $0.frame.height == LayoutMetric.classicRowHeight }, "Whatever a line has, its row is one line tall")
                seen.formUnion(rows.map(\.line))
                if list.offset == before { break }
            }
        }
        #expect(seen.contains(0) && seen.contains(399))
        #expect(words == looked && reused.builtCount - built <= 6, "\(built), then \(reused.builtCount)")
    }

    @Test("What is wrong in a line is underlined in the list as in the editor, also after a line break")
    func marksText() {
        let text = "Wait ,\nYchko", marks = SubtitleHygieneEngine.punctuationSpans(in: text).map { SubtitleSquiggle(range: $0.range, kind: .punctuation($0)) }
            + [SubtitleSquiggle(range: NSRange(location: 7, length: 5), kind: .spelling(word: "Ychko"))]
        let colors = SquiggleColors(spelling: .systemRed, punctuation: .systemOrange, ground: .systemYellow)
        func underlined(_ line: NSAttributedString) -> [String] {
            var found: [String] = []
            line.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: line.length)) { style, range, _ in
                if style != nil { found.append(line.attributedSubstring(from: range).string) }
            }
            return found
        }
        let line = ClassicText.marked(text, with: marks, colors)
        #expect(line.string == "Wait , Ychko" && underlined(line) == [" ,", "Ychko"])
        #expect(underlined(ClassicText.marked("Hi", with: marks, colors)).isEmpty, "Marks of an older text are left out")
    }

    // MARK: - Room

    struct Place: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let size: CGSize
        let shape: String
        var splits = ClassicWorkspaceLayoutSolver.Splits()
    }

    nonisolated static let places: [Place] = [
        ("880×560", CGSize(width: 660, height: 508)), ("1160×760", CGSize(width: 940, height: 708)),
    ].flatMap { name, size in
        ["16:9", "4:3"].flatMap { shape in
            [
                Place(testDescription: "\(name), \(shape)", size: size, shape: shape),
                Place(testDescription: "\(name), \(shape), small panes at the top", size: size, shape: shape, splits: .init(top: 0.1, video: 0.1)),
                Place(testDescription: "\(name), \(shape), small editor", size: size, shape: shape, splits: .init(top: 0.9, video: 0.9)),
            ]
        }
    }

    @Test("Wherever the dividers are, no button, time or text box is cut off, and only the notes and the list scroll", .enabled(if: Self.ffmpeg != nil), arguments: places)
    func fits(_ place: Place) async throws {
        let clip = try await makeClip(place.shape == "16:9" ? "320x180" : "320x240")
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try await page(size: place.size, video: clip) { page in
            let cue = page.cues[0]
            (cue.editedText, cue.zoneRaw, cue.isVerified) = ("Akari-san ,  wait for me!!", "top", true)
            // A list with transcripts leaves out the lines without one.
            for cue in page.cues { cue.sttEnglish = "Transcript" }
            (cue.sttOriginal, cue.sttRomanized, cue.sttEnglish) = (
                "灯さん、門が閉まる前に待って！", "Akari-san, mon ga shimaru mae ni matte!", "Akari, wait for me before the gate closes!"
            )
            (cue.startMs, cue.endMs) = (1_120, 3_480)
            page.model.fetchJob(uid: cue.jobUID)?.displayAspectRatio = place.shape
            page.model.classicSplits = place.splits
        }
        defer { page.close() }
        let cue = page.cues[0]
        try await page.wait("The video") { page.model.isGalleryVideoReady && !page.buttons("Replay Line").isEmpty }
        try await page.wait("The warning and the transcripts") { !page.buttons("Fix").isEmpty && !page.buttons("Copy to Editor").isEmpty }
        try await check(page, place, ["Approve Text", "Approve Timing", "Mark as Sign"])
        // The longest words that the buttons can have, and the note of a sign.
        (cue.userApprovedText, cue.userApprovedTiming, cue.isSignMarked, cue.signComment) = (true, true, true, "Sign: STORE ROOM 03")
        try await page.wait("The approvals") { !page.buttons("Timing Approved").isEmpty }
        // Times past one hour are the widest ones.
        (cue.startMs, cue.endMs) = (4_350_120, 4_352_480)
        try await check(page, place, ["Text Approved", "Timing Approved", "Marked as Sign"])
        try await closeVideo(page)
    }

    private func check(_ page: Page, _ place: Place, _ names: [String]) async throws {
        try await page.settle()
        let cue = page.cues[0], over = page.overflows()
        #expect(over.count { !($0 is ReusedRowScrollView) } <= 1, "\(over.map(\.frame))")
        let field = try await page.field(cue.editedText), box = field.convert(field.bounds, to: nil)
        #expect(field.fittingSize.height <= field.bounds.height + 1, "The text is whole")
        let list = try await page.list(), listTop = list.scrollView.convert(list.scrollView.bounds, to: nil).maxY
        #expect(box.minY > listTop, "The text box is above the list")

        let names = names + ["Opening", "Ending", "Karaoke", "Combine with Next", "Delete line 1", "Replay Line"]
        let bottom = place.size.height - listTop
        var frames: [CGRect] = []
        for name in names {
            let frame = try #require(page.frames(name).filter { $0.minY > 100 }.min { $0.minY < $1.minY }, "\(name)")
            #expect(frame.width >= 12 && frame.minX >= Space.margin - 1 && frame.maxX <= place.size.width - Space.margin + 1, "\(name): \(frame)")
            #expect(frame.maxY <= bottom, "\(name) is above the list: \(frame), \(bottom)")
            frames.append(frame)
        }
        for (one, frame) in frames.enumerated() {
            for (two, other) in frames.enumerated() where two > one { #expect(!frame.insetBy(dx: 1, dy: 1).intersects(other), "\(names[one]) and \(names[two])") }
        }
        // Both times are as wide as what they say.
        for time in [cue.startMs, cue.endMs] {
            let field = try await page.field(ClassicTimeField.text(time))
            #expect(field.fittingSize.width <= field.bounds.width + 1, "\(field.fittingSize.width) in \(field.bounds.width)")
        }
    }

    @Test("The dividers can be moved without a mouse, are saved, and the list gives way and keeps its lines")
    func movesDividers() async throws {
        let page = try await page(), model = page.model
        defer { page.close() }
        let usual = ClassicWorkspaceLayoutSolver.Splits(), name = "mls-18m-\(UUID().uuidString)", store = try #require(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        model.sttCompareDefaults = store
        for (divider, isAcross) in [("Height of the video and editor", false), ("Width of the video", true)] {
            let start = try #require(page.frame(describedAs: divider))
            for (up, distance) in [(true, 20), (false, 0)] as [(Bool, CGFloat)] {
                try page.adjust(divider, up: up)
                try await page.wait("\(divider) is \(distance) points away") {
                    page.frame(describedAs: divider).map { (isAcross ? $0.midX - start.midX : $0.midY - start.midY) == distance } == true
                }
                #expect(ClassicWorkspaceLayoutSolver.Splits.load(from: store) == model.classicSplits, "Saved once it stands still")
            }
        }
        model.classicSplits = usual
        func height() throws -> CGFloat { try #require(page.views(ReusedRowScrollView.self, in: page.window.contentView).first).frame.height }
        page.window.contentView?.layoutSubtreeIfNeeded()
        let before = try height()
        model.classicSplits.top = 0.7
        try await page.wait("The list is lower") { (try? height()).map { $0 < before - 40 } == true }
        #expect(model.classicSplits != usual)
        let list = try await page.list()
        #expect(rows(page, list).map(\.line).first == 0)
        model.classicSplits = usual
        try await page.wait("The list is as before") { (try? height()) == before }
    }
}
