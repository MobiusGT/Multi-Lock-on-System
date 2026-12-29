import AppKit
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// A video of eight seconds without sound.
private func makeClip(_ size: String = "320x240") async throws -> URL {
    let ffmpeg = try #require(DependencyResolver.resolve(tool: .ffmpeg).executablePath)
    let clip = FileManager.default.temporaryDirectory.appending(path: "mls-20s-\(UUID().uuidString).mkv")
    let output = try await LocalProcessBox().run(executable: ffmpeg, arguments: [
        "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc=s=\(size):r=25:d=8", "-c:v", "ffv1", clip.path,
    ])
    try #require(output.status == 0, "\(output.detail)")
    return clip
}

private nonisolated let hasFFmpeg = DependencyResolver.resolve(tool: .ffmpeg).executablePath != nil

// MARK: - Overlay and Bands

@Suite("20s Overlay and Bands in Frame & Subtitle", .serialized, .onScreen, .enabled(if: hasFFmpeg))
@MainActor
final class Milestone20sBandsTests {
    private let stored = UserDefaults.standard.string(forKey: CueFrameSheet.layoutKey)

    init() { UserDefaults.standard.removeObject(forKey: CueFrameSheet.layoutKey) }
    deinit { UserDefaults.standard.set(stored, forKey: "sttCompare.frameSheetSubtitleLayout") }

    private func open(_ page: Page, window: CGSize = CGSize(width: 1_160, height: 760), track: HonorificTrack = .enm) async throws {
        let index = CueReviewIndex(followsListOrder: true)
        index.rebuild(page.cues)
        index.refresh(filter: nil, search: "", chip: nil)
        page.model.sttCompareRows = index.visible.map(\.uid)
        page.model.selectedCueUID = page.cues[0].uid
        page.show(
            CueFrameSheet(
                index: index, hygiene: CueHygieneIndex(), spelling: SpellcheckIndex(), layers: STTLayerVisibility(), window: window,
                track: .constant(track)
            ),
            size: CueFrameSheet.fitting(window)
        )
        try await page.wait("The video is at the line") { page.model.galleryVideo?.isAtLine == true }
    }

    private func close(_ page: Page) async throws {
        page.show(Text("Closed"))
        try await page.wait("Closed") { page.model.galleryVideo == nil }
        await page.model.galleryTeardownTask?.value
    }

    private func picture(_ page: Page) throws -> CGRect {
        page.window.contentView?.layoutSubtreeIfNeeded()
        let surface = try #require(page.views(VideoZoomSurface.Surface.self, in: page.window.contentView).first)
        let frame = surface.convert(surface.bounds, to: nil)
        return CGRect(x: frame.minX, y: page.window.contentLayoutRect.height - frame.maxY, width: frame.width, height: frame.height)
    }

    private func picker(_ page: Page) throws -> NSSegmentedControl {
        try #require(page.views(NSSegmentedControl.self, in: page.window.contentView).first { $0.segmentCount == 2 && $0.label(forSegment: 1) == "Bands" })
    }

    /// Like a click on the segment. AppKit would wait for the mouse in a real one.
    private func choose(_ layout: TheaterQCSubtitleLayout, _ page: Page) throws {
        let picker = try picker(page)
        picker.selectedSegment = layout == .overlay ? 0 : 1
        picker.sendAction(picker.action, to: picker.target)
    }

    @Test("Bands take the subtitle off the video at once, Overlay brings it back, and the choice is saved", .timeLimit(.minutes(1)))
    func switches() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 3, mode: .detailed, video: clip), engine = page.model.galleryPlayer.engine
        defer { page.close() }
        // The text box shows the tag and the band does not.
        page.cues[0].editedText = #"{\b1}Wait for me!"#
        try await open(page)
        try await page.wait("Overlay is the default") { engine.renderedSubtitleRects.count == 1 }
        #expect(try picker(page).selectedSegment == 0 && !page.describes("Wait for me!"))
        let whole = try picture(page), source = page.model.galleryPlayer.loadedSource

        try choose(.bands, page)
        try await page.wait("Nothing is on the video") { engine.renderedSubtitleRects.isEmpty && page.describes("Wait for me!") }
        let small = try picture(page), band = LineBandLayout.bandHeight(in: whole.height)
        #expect(small.width == whole.width && abs(small.height - (whole.height - 2 * band)) < 1 && abs(small.midY - whole.midY) < 1)
        #expect(try #require(page.frame(describedAs: "Wait for me!")).minY >= small.maxY - 1, "Below the picture")
        #expect(UserDefaults.standard.string(forKey: CueFrameSheet.layoutKey) == "bands")
        #expect(page.model.galleryPlayer.loadedSource == source && page.model.galleryVideo?.isAtLine == true, "The video stays open")

        try choose(.overlay, page)
        try await page.wait("The subtitle is on the video again") { engine.renderedSubtitleRects.count == 1 }
        #expect(try picture(page) == whole && !page.describes("Wait for me!"))

        try choose(.bands, page)
        try await page.wait("Bands again") { engine.renderedSubtitleRects.isEmpty }
        try await close(page)
        try await open(page)
        try await page.wait("The sheet opens with Bands") { page.describes("Wait for me!") }
        #expect(try picker(page).selectedSegment == 1 && engine.renderedSubtitleRects.isEmpty)
        try await close(page)

        // Every other video of a line keeps the subtitle on the picture.
        page.show(STTComparePage())
        page.model.sttCompareViewMode = .gallery
        try await page.wait("The gallery has it on the video") { page.model.galleryVideo?.isAtLine == true && engine.renderedSubtitleRects.count == 1 }
        page.model.sttCompareViewMode = .detailed
        try await page.wait("Closed") { page.model.galleryVideo == nil }
        await page.model.galleryTeardownTask?.value
    }

    @Test("A line at the top is in the upper band, both speakers show, and the honorifics follow the track", .timeLimit(.minutes(1)))
    func placesLines() async throws {
        UserDefaults.standard.set("bands", forKey: CueFrameSheet.layoutKey)
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 1, mode: .detailed, video: clip), cue = page.cues[0]
        defer { page.close() }
        (cue.editedText, cue.isDualSpeaker, cue.secondaryText) = (#"{\b1}Wait, Akari-san!"#, true, #"{\b1}I am here."#)
        try await open(page)
        try await page.wait("Both speakers") { page.describes("Wait, Akari-san!") && page.describes("I am here.") }
        let first = try #require(page.frame(describedAs: "Wait, Akari-san!")), second = try #require(page.frame(describedAs: "I am here."))
        #expect(first.minY >= (try picture(page)).maxY - 1 && second.minY >= first.maxY - 1, "\(first) above \(second)")

        cue.isDualSpeaker = false
        cue.zoneRaw = "top"
        try await page.wait("Above the picture") {
            guard let frame = page.frame(describedAs: "Wait, Akari-san!"), let picture = try? self.picture(page) else { return false }
            return frame.maxY <= picture.minY + 1
        }
        cue.zoneRaw = "bottom"
        cue.editedText = #"{\an8}Wait, Akari-san!"#
        try await page.wait("The tag says so too") {
            guard let frame = page.frame(describedAs: "Wait, Akari-san!"), let picture = try? self.picture(page) else { return false }
            return frame.maxY <= picture.minY + 1
        }
        try await close(page)

        cue.editedText = #"{\b1}Wait, Akari-san!"#
        try await open(page, track: .eng)
        try await page.wait("Without the honorific") { page.describes("Wait, Akari!") }
        #expect(!page.describes("Wait, Akari-san!"))
        try await close(page)
    }

    @Test("The header has room for the choice, and the sheet is as large as without bands", .timeLimit(.minutes(1)), arguments: [
        CGSize(width: 880, height: 560), CGSize(width: 1_160, height: 760),
    ], ["320x180", "320x240"])
    func fitsHeader(window: CGSize, video: String) async throws {
        UserDefaults.standard.set("bands", forKey: CueFrameSheet.layoutKey)
        let clip = try await makeClip(video), aspect = video == "320x180" ? 16.0 / 9 : 4.0 / 3
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 2, mode: .detailed, video: clip)
        defer { page.close() }
        try await open(page, window: window)
        try await page.settle()
        #expect(page.overflows().isEmpty)
        let picker = try picker(page), done = try #require(page.frames("Done").first), title = try #require(page.frame(describedAs: "Frame & Subtitle"))
        let choice = picker.convert(picker.bounds, to: nil), room = CueFrameSheet.fitting(window), size = CueFrameSheet.size(in: window, aspectRatio: aspect)
        #expect(choice.width >= picker.intrinsicContentSize.width - 1 && choice.minX > title.maxX && choice.maxX < done.minX, "\(title) \(choice) \(done)")
        #expect(done.maxX <= (room.width + size.width) / 2 - Space.xl + 1)
        let wanted = (title: NSFont.preferredFont(forTextStyle: .headline), text: "Frame & Subtitle" as NSString)
        #expect(title.width >= wanted.text.size(withAttributes: [.font: wanted.title]).width - 2, "The title is not cut off")
        let media = CueFrameSheet.layout(in: window, aspectRatio: aspect).media, small = try picture(page)
        #expect(abs(small.width - media.width) < 1 && abs(small.height - (media.height - 2 * LineBandLayout.bandHeight(in: media.height))) < 1)
        try await close(page)
    }
}

// MARK: - A click on the text in Classic

@Suite("20s A click on the text of a Classic row", .serialized, .onScreen)
@MainActor
struct Milestone20sClassicClickTests {
    private static let size = CGSize(width: 940, height: 708), text = LayoutMetric.classicTextInset

    private func page(prepare: (Page) -> Void = { _ in }) async throws -> (Page, Page.List) {
        let page = try Page(lines: 8, mode: .classic)
        prepare(page)
        try page.container.mainContext.save()
        page.model.selectedCueUID = page.cues[0].uid
        page.window.setContentSize(Self.size)
        page.show(STTComparePage(), size: Self.size)
        let list = try await page.list()
        QuietKeys.shared.cover(page.window)
        page.window.makeFirstResponder(nil)
        return (page, list)
    }

    private func boxes(_ page: Page, _ list: Page.List) -> [SubtitleField] { page.views(SubtitleField.self, in: list.scrollView) }

    @Test("One click selects the line and puts the cursor where the click was, and only that row has a text box")
    func opens() async throws {
        let (page, list) = try await page { $0.cues[2].editedText = "Wait for me at the harbor, Akari!" }, cue = page.cues[2]
        defer { page.close() }
        #expect(boxes(page, list).isEmpty, "Rows at rest have no text box")
        let undo = try #require(page.window.undoManager)
        page.drag(from: try list.handle(cue.uid), at: Self.text + 60, to: nil)
        #expect(page.model.selectedCueUID == cue.uid)
        try await page.wait("The box has the focus") { page.editor?.isDescendant(of: list.scrollView) == true }
        try await page.settle()
        let editor = try #require(page.editor), place = editor.selectedRange()
        #expect(boxes(page, list).count == 1 && editor.string == cue.editedText)
        #expect(place.length == 0 && (4...14).contains(place.location), "A letter must not replace the line: \(place)")
        editor.insertText("X", replacementRange: place)
        page.press(.enter)
        try await page.wait("The box is closed") { boxes(page, list).isEmpty && page.editor == nil }
        #expect(cue.editedText.count == 34 && cue.editedText.contains("X"))
        undo.undo()
        #expect(cue.editedText == "Wait for me at the harbor, Akari!" && !undo.canUndo)

        // From one line to the next with one click each.
        page.drag(from: try list.handle(page.cues[4].uid), at: Self.text, to: nil)
        try await page.wait("Line 5") { page.editor?.string == "Line 5" }
        #expect(boxes(page, list).count == 1 && page.model.selectedCueUID == page.cues[4].uid)
        // Past the end of the words.
        page.drag(from: try list.handle(page.cues[5].uid), at: Self.text + 300, to: nil)
        try await page.wait("Line 6") { page.editor?.string == "Line 6" }
        try await page.settle()
        #expect(page.editor?.selectedRange() == NSRange(location: 6, length: 0))
        page.press(.escape)
        try await page.wait("Closed") { boxes(page, list).isEmpty }
    }

    @Test("A click left of the text only selects, and a double-click there opens the box", arguments: 0..<3)
    func leavesOtherColumns(column: Int) async throws {
        let x = [Space.xl, LayoutMetric.classicTagsInset - Space.md, Self.text - 1][column]
        let (page, list) = try await page()
        defer { page.close() }
        page.drag(from: try list.handle(page.cues[3].uid), at: x, to: nil)
        try await page.settle()
        #expect(page.model.selectedCueUID == page.cues[3].uid && boxes(page, list).isEmpty && page.editor == nil)
        page.drag(from: try list.handle(page.cues[3].uid), at: x, to: nil, clicks: 2)
        try await page.wait("The box") { page.editor?.string == "Line 4" }
        #expect(page.editor?.selectedRange() == NSRange(location: 0, length: 6), "All of the text is selected, as before")
    }

    @Test("⌘ and ⇧ on the text pick lines, and a drag from the text moves the line, without a text box")
    func picksAndDrags() async throws {
        let (page, list) = try await page(), uids = page.cues.map(\.uid), model = page.model
        defer { page.close() }
        page.drag(from: try list.handle(uids[1]), at: Space.xl, to: nil)
        page.drag(from: try list.handle(uids[3]), at: Self.text + 20, to: nil, flags: .shift)
        #expect(model.lineSelection.ids == Set(uids[1...3]))
        page.drag(from: try list.handle(uids[5]), at: Self.text + 20, to: nil, flags: .command)
        #expect(model.lineSelection.ids == Set(uids[1...3] + [uids[5]]))
        try await page.settle()
        #expect(boxes(page, list).isEmpty && page.editor == nil)

        page.drag(from: try list.handle(uids[0]), at: Space.xl, to: nil)
        try await page.settle()
        page.drag(from: try list.handle(uids[0]), at: Self.text + 20, to: try list.handle(uids[2]).middle)
        try await page.wait("The first line is the third") { model.sttCompareRows == [uids[1], uids[2], uids[0]] + uids[3...] }
        try await page.settle()
        #expect(boxes(page, list).isEmpty && page.editor == nil)
    }

    @Test("A line with locked text is only selected")
    func respectsLock() async throws {
        let (page, list) = try await page { $0.cues[1].cueLocks = [.text] }
        defer { page.close() }
        for clicks in [1, 2] {
            page.drag(from: try list.handle(page.cues[1].uid), at: Self.text + 20, to: nil, clicks: clicks)
            try await page.settle()
            #expect(page.model.selectedCueUID == page.cues[1].uid && boxes(page, list).isEmpty && page.editor == nil)
        }
        #expect(page.cues[1].editedText == "Line 2" && page.window.undoManager?.canUndo == false)
    }
}

// MARK: - Theater QC

@Suite("20s Theater QC with any video", .serialized)
@MainActor
final class Milestone20sTheaterQCTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "mls-20s-theater-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let container: ModelContainer
    private let model: AppModel

    init() throws {
        container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func job(_ title: String, path: String? = nil, lines: Int = 0) throws -> ExtractionJob {
        let job = ExtractionJob(title: title, sourcePath: path ?? "/tmp/mls-20s-\(title).mkv")
        container.mainContext.insert(job)
        for number in 0..<lines {
            container.mainContext.insert(SubtitleCue(
                jobUID: job.uid, index: number + 1, startMs: 1_000 * number, endMs: 1_000 * number + 900,
                engineAText: "", engineBText: "", editedText: "Line"
            ))
        }
        job.cueCount = lines
        try container.mainContext.save()
        model.invalidateExportContext()
        model.syncMenuState()
        return job
    }

    private func until(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<800 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(), what)
    }

    @Test("Every workspace finds a video, first the one in view, and none of them needs a line")
    func findsEpisode() throws {
        // The menu state is shared by every model of the tests.
        model.syncMenuState()
        #expect(model.defaultTheaterQCScope == nil && !TheaterQCMenuState.shared.canOpen)
        let away = try job("No video", path: "")
        model.selectedJobUID = away.uid
        #expect(model.defaultTheaterQCScope == nil && !TheaterQCMenuState.shared.canOpen)
        let empty = try job("Empty")
        #expect(model.defaultTheaterQCScope == .job(empty.uid) && TheaterQCMenuState.shared.canOpen, "Any episode with a video")
        let extracted = try job("Extracted", lines: 2)
        #expect(model.defaultTheaterQCScope == .job(extracted.uid), "The one that Export uses comes before the others")

        for page in SidebarItem.allCases {
            model.sidebar = page
            model.selectedJobUID = empty.uid
            #expect(model.defaultTheaterQCScope == .job(empty.uid) && TheaterQCMenuState.shared.canOpen, "\(page)")
        }
        let song = try job("Song")
        model.sidebar = .karaoke
        model.karaokeJobUID = song.uid
        #expect(model.defaultTheaterQCScope == .job(song.uid))
        model.karaokeJobUID = away.uid
        #expect(model.defaultTheaterQCScope == .job(empty.uid), "Without a video, the selected episode")
        model.karaokeJobUID = song.uid
        model.sidebar = .sttCompare
        #expect(model.defaultTheaterQCScope == .job(empty.uid))
        // A review page without a selected episode lists all of them.
        model.selectedJobUID = nil
        model.selectedCueUID = model.fetchCues(for: extracted.uid).first?.uid
        #expect(model.defaultTheaterQCScope == .job(extracted.uid))
    }

    @Test("The song of the Karaoke page alone turns the menu and the toolbar on")
    func followsSong() throws {
        let song = try job("Song", path: "")
        model.sidebar = .karaoke
        #expect(!TheaterQCMenuState.shared.canOpen)
        song.sourcePath = "/tmp/mls-20s-song.mkv"
        model.karaokeJobUID = song.uid
        #expect(TheaterQCMenuState.shared.canOpen, "The change of the song says so")
        model.openTheaterQC()
        #expect(model.theaterQC?.scope == .job(song.uid) && !TheaterQCMenuState.shared.canOpen)
        #expect(model.theaterQC?.mediaMissing == true)
        model.closeTheaterQC()
        #expect(TheaterQCMenuState.shared.canOpen)
    }

    @Test("⌘K offers Theater QC for a video without lines")
    func commandPalette() throws {
        var context = CommandPaletteContext(hasActiveJob: true, hasVideoSource: true, hasCues: false)
        #expect(CommandPaletteEngine.availability(for: .theaterQC, context: context) == .available)
        context.hasVideoSource = false
        #expect(CommandPaletteEngine.availability(for: .theaterQC, context: context) != .available)
        context.hasTheaterQCVideo = true
        #expect(CommandPaletteEngine.availability(for: .theaterQC, context: context) == .available)
        context.isTheaterQCActive = true
        #expect(CommandPaletteEngine.availability(for: .theaterQC, context: context) != .available)
    }

    @Test("Without its file, an episode without lines says that the video is away")
    func missingVideo() async throws {
        let empty = try job("Empty")
        model.openTheaterQC()
        let session = try #require(model.theaterQC)
        try await until("Prepared") { !session.isPreparingSlots }
        #expect(session.scope == .job(empty.uid) && session.mediaMissing && session.statusMessage != AppModel.theaterQCNoCuesMessage)
        model.closeTheaterQC()
        await model.theaterQCTeardownTask?.value
    }

    @Test("An episode without lines plays, and takes notes with a frame, an opening and an ending", .enabled(if: hasFFmpeg), .timeLimit(.minutes(1)))
    func playsWithoutLines() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let empty = try job("Empty", path: clip.path), preset = ShowPreset(name: "Harbor"), undo = UndoManager()
        container.mainContext.insert(preset)
        (empty.presetUID, empty.presetName, empty.durationSeconds) = (preset.uid, preset.name, 8)
        try container.mainContext.save()
        model.openTheaterQC()
        let session = try #require(model.theaterQC), player = model.theaterQCPlayer
        session.undoManager = undo
        try await until("The video is open") { player.isFileLoaded && !player.isLoadingMedia && session.notesLoaded && !session.isPreparingSlots }
        #expect(session.slots == nil && !session.mediaMissing && session.statusMessage == AppModel.theaterQCNoCuesMessage)
        model.toggleTheaterQCPlayback()
        try await until("It plays") { player.currentPlayheadMs() > 200 }

        // What needs a line does nothing.
        model.flipTheaterQCTrack()
        model.toggleTheaterQCSubtitles()
        model.setTheaterQCLayout(.bands)
        model.setTheaterQCLayout(.overlay)
        model.toggleTheaterQCLoopCurrentCue()
        model.stepTheaterQCCueOrRange(delta: 1)
        model.openTheaterQCFindReplace()
        session.showsFindReplace = false
        #expect(session.visibleCues.isEmpty && session.loopedCueRange == nil)

        model.beginTheaterQCNote()
        try await until("A note pauses the video") { !player.isPlaying }
        #expect(session.draft != nil && session.draft?.cueID == nil)
        session.draft?.note = "The logo flickers"
        try await until("The frame is in the note") { session.draft?.frameRelativePath != nil }
        model.saveTheaterQCNote(undoManager: undo)
        #expect(session.notes.map(\.note) == ["The logo flickers"] && session.notes.first?.frameSnapshotRelativePath != nil)
        #expect(model.quickMarkTheaterQCNote(undoManager: undo) != nil && session.notes.count == 2)

        for (kind, start, end) in [(OPEDKind.opening, 1_000, 3_000), (.ending, 5_000, 7_000)] {
            model.setTheaterQCSong(kind, .start, atMs: start)
            model.setTheaterQCSong(kind, .end, atMs: end)
            let mark = model.seasonSongMarks(for: session.scope).mark(kind, episodeID: empty.uid)
            #expect(mark?.startMs == start && mark?.endMs == end && session.songDrafts[kind] == nil)
        }
        model.closeTheaterQC()
        #expect(model.theaterQC == nil && TheaterQCMenuState.shared.canOpen)
        await model.theaterQCTeardownTask?.value
    }

    @Test("The toolbar button is in the window of every workspace, before Settings and the inspector, and on no page a second time")
    func toolbar() throws {
        let sources = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/MultiLockOnSystem")
        func source(_ file: String) throws -> String { try String(contentsOf: sources.appending(path: file), encoding: .utf8) }
        let content = try source("ContentView.swift")
        let button = try #require(content.range(of: "TheaterQCToolbarButton()")), settings = try #require(content.range(of: "openSettings()"))
        #expect(button.lowerBound < settings.lowerBound)
        for page in ["FlaggedReviewView.swift", "STTCompareView.swift", "SubCompareView.swift"] {
            #expect(try !source(page).contains("TheaterQCLaunchButton"), "\(page)")
        }
    }
}
