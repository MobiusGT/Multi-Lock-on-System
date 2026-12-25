import AppKit
import AVFoundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

/// The gallery of STT Compare with a real video in a window off the screen, without sound.
@Suite("18c Gallery video", .serialized, .onScreen, .enabled(if: DependencyResolver.resolve(tool: .ffmpeg).executablePath != nil))
@MainActor
struct STTGalleryVideoTests {
    private func makeClip(_ size: String = "320x240") async throws -> URL {
        let ffmpeg = try #require(DependencyResolver.resolve(tool: .ffmpeg).executablePath)
        let clip = FileManager.default.temporaryDirectory.appending(path: "mls-18c-\(UUID().uuidString).mkv")
        let output = try await LocalProcessBox().run(executable: ffmpeg, arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc=s=\(size):r=25:d=8", "-c:v", "ffv1", clip.path,
        ])
        try #require(output.status == 0, "\(output.detail)")
        return clip
    }

    private func waitForPause(_ page: Page, at line: Int, _ comment: Comment = "") async throws {
        let player = page.model.galleryPlayer, cue = page.cues[line]
        try await page.wait("Line \(line + 1) is in view and paused at its start. \(comment)") {
            page.model.selectedCueUID == cue.uid && page.model.isGalleryVideoReady && !player.isPlaying
                && abs(player.currentPlayheadMs() - cue.startMs) <= 2
        }
        // Neither a late seek nor a late start may follow.
        try await Task.sleep(for: .milliseconds(200))
        #expect(!player.isPlaying && abs(player.currentPlayheadMs() - cue.startMs) <= 2, comment)
    }

    @Test("Every way to another line pauses the video at that line's start", .timeLimit(.minutes(1)))
    func holdsAtLine() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 6, mode: .detailed, video: clip), player = page.model.galleryPlayer
        defer { page.close() }
        page.model.selectedCueUID = page.cues[1].uid
        page.model.sttCompareViewMode = .gallery
        try await waitForPause(page, at: 1, "It opens there")

        page.press(.space)
        try await page.wait("Space plays the line") { player.isPlaying && player.currentPlayheadMs() > 2_100 }
        page.press(.right)
        try await waitForPause(page, at: 2, "→ while it plays")
        page.press(.period)
        try await page.wait("Period steps one frame") { player.currentPlayheadMs() >= 3_038 }
        page.press(.comma)
        try await page.wait("Comma steps back") { player.currentPlayheadMs() <= 3_002 }
        page.press(.space)
        try await page.wait("It plays again") { player.isPlaying }
        page.press(.space)
        try await page.wait("Space pauses") { !player.isPlaying }
        page.press(.left)
        page.press(.left)
        try await waitForPause(page, at: 0, "← ← in a quick row")
        for _ in 0..<4 { page.press(.right, isRepeat: true) }
        try await waitForPause(page, at: 4, "→ held down")

        try await page.press("Replay Line") { player.isPlaying }
        try await page.wait("It stops at the end of the line") { !player.isPlaying }
        #expect(abs(player.currentPlayheadMs() - page.cues[4].endMs) < 120)
        // A click on a picture of the filmstrip.
        try await page.press("Line 3: Line 3") { page.model.selectedCueUID == page.cues[2].uid }
        try await waitForPause(page, at: 2, "A click in the filmstrip")
        await tearDown(page)
    }

    private func tearDown(_ page: Page) async {
        page.model.sttCompareViewMode = .detailed
        try? await page.wait("The gallery is gone") { page.model.galleryVideo == nil }
        await page.model.galleryTeardownTask?.value
        #expect(page.model.galleryPlayer.loadedSource == nil && !page.model.galleryPlayer.isFileLoaded)
    }

    @Test("Only one player is heard, and leaving the gallery releases its video", .timeLimit(.minutes(1)))
    func ownsAudio() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 4, mode: .detailed, video: clip), model = page.model
        defer { page.close() }
        #expect(model.playbackControllers.contains { $0 === model.galleryPlayer })
        let other = model.popOutPlayer
        other.openVideo(url: clip)
        try await page.wait("The other player has its video") { other.isFileLoaded && !other.isLoadingMedia }
        model.sttCompareViewMode = .gallery
        model.selectedCueUID = page.cues[0].uid
        try await waitForPause(page, at: 0)

        other.play()
        try await page.wait("The other one plays") { other.isPlaying }
        page.press(.space)
        try await page.wait("The gallery plays and the other one stops") { model.galleryPlayer.isPlaying && !other.isPlaying }
        #expect(model.audioOwnership.owner === model.galleryPlayer)
        other.play()
        try await page.wait("And the other way round") { other.isPlaying && !model.galleryPlayer.isPlaying }
        other.pause()

        // To the list and back at once: the first close must not take the second video away.
        model.sttCompareViewMode = .detailed
        try await page.wait("The gallery is gone") { model.galleryVideo == nil }
        model.sttCompareViewMode = .gallery
        try await waitForPause(page, at: 0, "Open again")
        page.show(Text("Another tab"))
        try await page.wait("Another tab closes it too") { model.galleryVideo == nil }
        await model.galleryTeardownTask?.value
        #expect(model.galleryPlayer.loadedSource == nil && model.audioOwnership.owner !== model.galleryPlayer)
        await model.teardownAllPlaybackControllers()
    }

    @Test("Without its file the gallery says Media Offline and shows no still frame, and it finds the video when the file is back", .timeLimit(.minutes(1)))
    func missingFile() async throws {
        let clip = try await makeClip(), away = clip.appendingPathExtension("away")
        defer { for url in [clip, away] { try? FileManager.default.removeItem(at: url) } }
        try FileManager.default.moveItem(at: clip, to: away)
        let page = try Page(lines: 3, mode: .detailed, video: clip)
        defer { page.close() }
        page.model.sttCompareViewMode = .gallery
        try await page.wait("The video is missing") { page.model.galleryVideo?.state == .missing }
        #expect(page.model.galleryPlayer.loadedSource == nil)
        try await page.wait("Media Offline") { page.describes("Media Offline. Source video unavailable. \(clip.lastPathComponent)") }
        page.press(.right)
        #expect(page.model.selectedCueUID == page.cues[1].uid && !page.describes("Video frame of line 2"))
        try FileManager.default.moveItem(at: away, to: clip)
        page.press(.right)
        try await waitForPause(page, at: 2, "The file is back")
        await tearDown(page)
    }

    // MARK: - 18k Frame & Subtitle

    /// The sheet with the list that its page keeps up to date.
    private struct Sheet: View {
        @Query(sort: \SubtitleCue.index) private var cues: [SubtitleCue]
        let index: CueReviewIndex
        let window: CGSize

        var body: some View {
            CueFrameSheet(
                index: index, hygiene: CueHygieneIndex(), spelling: SpellcheckIndex(), layers: STTLayerVisibility(), window: window,
                track: .constant(.enm)
            )
            .onChange(of: cues.map(\.uid), initial: true) {
                index.rebuild(cues)
                index.refresh(filter: nil, search: "", chip: nil)
            }
        }
    }

    private func openSheet(_ page: Page, at line: Int = 0, window: CGSize = CGSize(width: 1_160, height: 760)) -> CueReviewIndex {
        let index = CueReviewIndex(followsListOrder: true)
        index.rebuild(page.cues)
        index.refresh(filter: nil, search: "", chip: nil)
        page.model.sttCompareRows = index.visible.map(\.uid)
        page.model.selectedCueUID = page.cues[line].uid
        page.show(Sheet(index: index, window: window), size: CueFrameSheet.fitting(window))
        return index
    }

    @Test("Frame & Subtitle opens the live video paused at its line, follows every step, and closes it with the sheet", .timeLimit(.minutes(1)))
    func playsInSheet() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 6, mode: .detailed, video: clip), model = page.model, player = model.galleryPlayer
        defer { page.close() }
        _ = openSheet(page, at: 1)
        try await page.wait("The sheet asks for the video") { model.galleryVideo != nil }
        #expect(model.galleryVideo?.isAtLine == false, "The picture is dark until the player is there")
        try await waitForPause(page, at: 1, "It opens there")
        try await page.wait("The video shows") { model.galleryVideo?.isAtLine == true && page.describes("Video at line 2") }
        #expect(!page.describes("Video frame of line 2"), "No still frame stands in for it")

        page.press(.right)
        try await waitForPause(page, at: 2, "→")
        try await page.wait("The player is there") { model.galleryVideo?.isAtLine == true }
        page.press(.space)
        try await page.wait("Space plays the line") { player.isPlaying && player.currentPlayheadMs() > 3_100 }
        page.press(.left)
        try await waitForPause(page, at: 1, "← while it plays")
        page.press(.period)
        try await page.wait("Period steps one frame") { player.currentPlayheadMs() >= 2_038 }
        page.press(.comma)
        try await page.wait("Comma steps back") { player.currentPlayheadMs() <= 2_002 }
        try await page.press("Forward 5 Seconds") { player.currentPlayheadMs() >= 6_900 }
        try await page.press("Back 5 Seconds") { player.currentPlayheadMs() <= 2_100 }
        try await page.press("Replay Line") { player.isPlaying }

        page.show(Text("The sheet is closed"))
        try await page.wait("The sheet takes its video along") { model.galleryVideo == nil }
        await model.galleryTeardownTask?.value
        #expect(player.loadedSource == nil && !player.isPlaying && model.galleryHoldTask == nil)
    }

    @Test("The sheet shows the whole video, its controls and the line without scrolling in both window sizes", .timeLimit(.minutes(1)), arguments: [
        CGSize(width: 880, height: 560), CGSize(width: 1_160, height: 760),
    ], ["320x180", "320x240"])
    func fitsSheet(window: CGSize, video: String) async throws {
        let clip = try await makeClip(video), aspect = video == "320x180" ? 16.0 / 9 : 4.0 / 3
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 3, mode: .detailed, video: clip), line = page.cues[0]
        defer { page.close() }
        (line.editedText, line.zoneRaw, line.isVerified) = ("Akari-san ,  wait for me!!", "top", true)
        (line.sttOriginal, line.sttRomanized, line.sttEnglish) = (
            "灯さん、門が閉まる前に待って！", "Akari-san, mon ga shimaru mae ni matte!", "Akari, wait for me before the gate closes!"
        )
        _ = openSheet(page, window: window)
        try await waitForPause(page, at: 0)
        try await page.settle()
        // The sheet is as large as its content, in the middle of the window that the test gives it.
        let size = CueFrameSheet.size(in: window, aspectRatio: aspect), room = CueFrameSheet.fitting(window)
        #expect(size.width <= room.width && size.height <= room.height)
        let sheet = CGRect(x: (room.width - size.width) / 2, y: (room.height - size.height) / 2, width: size.width, height: size.height)
            .insetBy(dx: Space.xl - 1, dy: Space.xl - 1)
        #expect(page.overflows().isEmpty)
        for name in ["Play", "Replay Line", "Back 5 Seconds", "Forward 5 Seconds", "Copy to Editor", "Mark as Sign", "Karaoke", "Delete line 1"] {
            let frames = page.frames(name)
            #expect(frames.count == 1 && frames.allSatisfy { sheet.contains($0) && $0.height > 8 }, "\(name) at \(frames) in \(sheet)")
        }
        // The controls are right below the picture, which has the shape of the video.
        let media = CueFrameSheet.layout(in: window, aspectRatio: aspect).media, play = try #require(page.frames("Play").first)
        #expect(abs(media.width / media.height - aspect) < 0.001)
        #expect(play.minY >= sheet.minY + FrameStageLayout.headerHeight + media.height, "\(play) under \(media)")
        page.show(Text("Closed"))
        try await page.wait("Closed") { page.model.galleryVideo == nil }
        await page.model.galleryTeardownTask?.value
    }

    @Test("Without its video, the sheet says Media Offline and the line can still be edited, stepped through and deleted")
    func worksOffline() async throws {
        let away = URL(filePath: "/Volumes/MLS Away/Sample Show - 01.mkv"), page = try Page(lines: 3, mode: .detailed, video: away), model = page.model
        defer { page.close() }
        _ = openSheet(page)
        let offline = "Media Offline. Source video unavailable. Sample Show - 01.mkv"
        try await page.wait("Media Offline") { page.describes(offline) }
        #expect(model.galleryVideo?.state == .missing && page.describes("Video not found.") && page.buttons("Play").isEmpty)
        page.press(.right)
        let field = try await page.field("Line 2")
        #expect(field.isEditable && field.isEnabled)
        try await page.wait("The next line says so too") { page.model.selectedCueUID == page.cues[1].uid && page.describes(offline) }
        page.press(.space)
        #expect(!model.galleryPlayer.isPlaying && model.galleryPlayer.loadedSource == nil)
        try await page.press("Karaoke") { page.cues[1].song.isKaraoke }
        try await page.press("Delete line 2") { model.fetchCues().count == 2 }
        try await page.wait("The next line") { model.selectedCueUID == page.cues[2].uid }
    }

    @Test("Only the live video shows: no still frame is read, and on the way to a line the last picture is out of sight", .timeLimit(.minutes(1)))
    func showsOnlyLiveVideo() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 3, mode: .detailed, video: clip), model = page.model
        defer { page.close() }
        let decodes = Decodes()
        model.cueStills = CueStillLoader { _, _, _ in
            decodes.count += 1
            return nil
        }
        page.show(Text("No list, which has pictures of its own"))
        _ = openSheet(page)
        try await page.wait("The player is there") { model.galleryVideo?.isAtLine == true }
        for line in [1, 2, 0] {
            model.showGalleryVideo(for: page.cues[line], owner: try #require(model.galleryVideo?.owner))
            #expect(model.galleryVideo?.isAtLine == false, "The picture of the last line is out of sight at once")
            try await page.wait("The player is there again") { model.galleryVideo?.isAtLine == true }
            #expect(abs(model.galleryPlayer.currentPlayheadMs() - page.cues[line].startMs) <= 2, "It shows at the exact start of the line")
        }
        try await page.settle()
        #expect(decodes.count == 0 && !page.describes("Video frame of line 1"))
        try await closeSheet(page)
    }

    private nonisolated final class Decodes: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private func closeSheet(_ page: Page) async throws {
        page.show(Text("Closed"))
        try await page.wait("Closed") { page.model.galleryVideo == nil }
        await page.model.galleryTeardownTask?.value
    }

    @Test("Frame steps of Sub Review are silent, and those of Theater QC and every other player keep their sound")
    func stepsInSilence() throws {
        let page = try Page(lines: 1, mode: .detailed), model = page.model
        defer { page.close() }
        #expect(!model.galleryPlayer.engine.configuration.isEnabled(.frameStepAudioBurst))
        #expect(model.theaterQCPlayer.engine.configuration.isEnabled(.frameStepAudioBurst))
        for player in model.playbackControllers where player !== model.galleryPlayer {
            #expect(player.engine.configuration.isEnabled(.frameStepAudioBurst))
        }
        let video = model.galleryPlayer.engine.configuration
        #expect(video.embeddedSubtitlePolicy == .off && video.decoderPolicy == .automatic && video.hdrOutputEnabled == model.theaterQCPlayer.engine.configuration.hdrOutputEnabled)
    }

    // MARK: - 19c Zoom and the subtitle on the video

    /// The layers of the open video: its picture and the subtitles on it.
    private func layers(_ page: Page) -> (picture: CGRect, subtitles: CGRect)? {
        func find(_ view: NSView) -> (CGRect, CGRect)? {
            if let layers = view.layer?.sublayers, let video = layers.firstIndex(where: { $0 is AVSampleBufferDisplayLayer }), video + 1 < layers.count {
                return (layers[video].frame, layers[video + 1].frame)
            }
            return view.subviews.lazy.compactMap(find).first
        }
        return page.window.contentView.flatMap(find)
    }

    @Test("A pinch, the scroll wheel and a drag move the picture and the subtitle on it together, and Reset or another line shows all of it", .timeLimit(.minutes(1)))
    func zooms() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 3, mode: .detailed, video: clip), model = page.model, engine = model.galleryPlayer.engine
        defer { page.close() }
        _ = openSheet(page)
        try await waitForPause(page, at: 0)
        let surface = try #require(page.views(VideoZoomSurface.Surface.self, in: page.window.contentView).first), zoom = try #require(surface.zoom)
        try await page.wait("The line is on the video") { engine.renderedSubtitleRects.count == 1 }
        #expect(engine.viewportTransform == .identity && page.buttons("Reset Zoom").isEmpty, "Nothing to reset")
        let whole = try #require(layers(page))
        #expect(whole.picture == whole.subtitles && abs(whole.picture.width - surface.bounds.width) < 1)

        zoom.magnify(by: 3, at: CGPoint(x: 20, y: 30))
        try await page.wait("Reset is there") { page.buttons("Reset Zoom").count == 1 }
        let near = try #require(layers(page))
        #expect(near.picture == near.subtitles && abs(near.picture.width - whole.picture.width * 3) < 0.01, "In lockstep")
        #expect(abs(near.picture.minX - (20 - 20 * 3)) < 0.01 && abs(near.picture.minY - (30 - 30 * 3)) < 0.01, "What was at the pointer stays there")

        func drag(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(
                with: type, location: surface.convert(CGPoint(x: x, y: y), to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: page.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            )!
        }
        surface.mouseDown(with: drag(.leftMouseDown, 100, 100))
        surface.mouseDragged(with: drag(.leftMouseDragged, 90, 95))
        var moved = try #require(layers(page))
        #expect(moved.picture == moved.subtitles && abs(moved.picture.minX - near.picture.minX + 10) < 0.01 && abs(moved.picture.minY - near.picture.minY + 5) < 0.01)
        surface.mouseDragged(with: drag(.leftMouseDragged, 9_000, 9_000))
        moved = try #require(layers(page))
        #expect(moved.picture.minX == 0 && moved.picture.minY == 0 && moved.picture == moved.subtitles, "It stops at the edge of the picture")
        surface.mouseUp(with: drag(.leftMouseUp, 9_000, 9_000))

        try await page.press("Reset Zoom") { engine.viewportTransform == .identity }
        #expect(layers(page)?.picture == whole.picture && layers(page)?.subtitles == whole.picture)
        try await page.wait("Reset is gone") { page.buttons("Reset Zoom").isEmpty }
        surface.mouseDown(with: drag(.leftMouseDown, 100, 100))
        surface.mouseDragged(with: drag(.leftMouseDragged, 200, 200))
        #expect(engine.viewportTransform == .identity, "The whole picture has nowhere to go")

        zoom.magnify(by: 100)
        #expect(engine.viewportTransform.zoom == 8)
        page.press(.right)
        try await page.wait("Another line opens with the whole picture") { engine.viewportTransform == .identity && !zoom.isChanged }
        try await waitForPause(page, at: 1)
        zoom.magnify(by: 2)
        try await closeSheet(page)
        #expect(engine.viewportTransform == .identity, "The zoom goes with the view")
    }

    @Test("The line on the video follows its text, its tags and its times at once, and can be turned off", .timeLimit(.minutes(1)))
    func drawsLine() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 3, mode: .detailed, video: clip), model = page.model, engine = model.galleryPlayer.engine
        defer {
            UserDefaults.standard.removeObject(forKey: LineSubtitles.storageKey)
            page.close()
        }
        // In the middle of a frame. The video waits at the start of that frame, and the line has to be there.
        page.cues[0].startMs = 1_030
        _ = openSheet(page)
        try await waitForPause(page, at: 0)
        func rects() -> [RenderedSubtitleRect] { engine.renderedSubtitleRects }
        try await page.wait("The line") { rects().count == 1 }
        let short = try #require(rects().first).normalizedRect
        #expect(short.minY > 0.5, "At the bottom of the picture")
        page.cues[0].editedText = "A line that is a lot longer than it was"
        try await page.wait("Its text") { (rects().first?.normalizedRect.width ?? 0) > short.width * 2 }
        page.cues[0].zoneRaw = ZoneKind.top.rawValue
        try await page.wait("At the top") { (rects().first?.normalizedRect.maxY ?? 1) < 0.5 }
        page.cues[0].isNoise = true
        try await page.wait("Noise is not exported") { rects().isEmpty }
        page.cues[0].isNoise = false
        try await page.wait("Back") { rects().count == 1 }
        UserDefaults.standard.set(false, forKey: LineSubtitles.storageKey)
        try await page.wait("Turned off") { rects().isEmpty }
        UserDefaults.standard.set(true, forKey: LineSubtitles.storageKey)
        try await page.wait("Turned on") { rects().count == 1 }
        page.press(.comma)
        try await page.wait("One frame before the line, there is no line") { model.galleryPlayer.currentPlayheadMs() < 1_020 && rects().isEmpty }
        page.press(.right)
        try await waitForPause(page, at: 1)
        try await page.wait("The next line") { rects().count == 1 }
        try await closeSheet(page)
    }

    @Test("A line on its video looks as its export does, and brings the karaoke of the video along")
    func rendersAsExport() async throws {
        let page = try Page(lines: 2, mode: .detailed, video: URL(filePath: "/tmp/mls-19c.mkv")), model = page.model, cue = page.cues[0]
        defer { page.close() }
        cue.song = SongTag(section: .op, isKaraoke: true)
        let times = model.lineSubtitleTimes(of: cue)
        #expect(times.lowerBound <= cue.startMs && times.lowerBound >= cue.startMs - 52 && times.lowerBound % 10 == 0 && times.upperBound == cue.endMs)
        let options = try #require(model.lineSubtitleOptions(of: cue.jobUID)), exported = ExportableSubtitleCue(record: cue)
        let style = try #require(cue.song.label)
        let script = try #require(await LineSubtitle(cue: exported, options: options).script())
        #expect(script == ASSExporter.render([exported], options: options) && script.contains(",\(style),") && script.contains("Line 1"))
        #expect(options.assStyle.globalTimingOffsetMs == 0 && model.lineKaraoke(of: cue.jobUID) == nil)
        var silent = exported
        silent.text = "  "
        #expect(await LineSubtitle(cue: silent, options: options).script() == nil)
        var sung = options
        sung.assStyleMerge = ASSMergeInput(package: ASSNonDialoguePackage(
            rawStyleLines: ["Style: Karaoke Romaji,Arial,40,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,0,8,10,10,10,1"], events: []
        ))
        #expect(await LineSubtitle(cue: silent, options: sung).script() != nil, "Karaoke shows without a line")
    }

    @Test("A held arrow key seeks to the line where it stops and to none on the way, and Space then plays from there", .timeLimit(.minutes(1)))
    func debouncesSteps() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 7, mode: .detailed, video: clip), model = page.model, player = model.galleryPlayer
        defer { page.close() }
        _ = openSheet(page)
        try await waitForPause(page, at: 0)
        var seen: Set<Int> = []
        for _ in 0..<5 {
            page.press(.right, isRepeat: true)
            try await Task.sleep(for: .milliseconds(25))
            seen.insert(player.currentPlayheadMs())
        }
        #expect(model.selectedCueUID == page.cues[5].uid)
        // Pressed before the player is there.
        page.press(.space)
        #expect(!player.isPlaying || player.currentPlayheadMs() >= page.cues[5].startMs)
        try await page.wait("It plays the line where the key stopped") {
            if player.currentPlayheadMs() < page.cues[5].startMs { seen.insert(player.currentPlayheadMs()) }
            return player.isPlaying && player.currentPlayheadMs() > page.cues[5].startMs
        }
        // The first press seeks at once. The lines after it only pass by.
        #expect(seen.allSatisfy { ms in page.cues[0...2].contains { abs($0.startMs - ms) <= 2 } }, "\(seen)")
        page.show(Text("Closed"))
        try await page.wait("Closed") { model.galleryVideo == nil }
        await model.galleryTeardownTask?.value
    }

    @Test("Trash deletes the line, goes on with the next one and seeks there. ⌘Z brings it back, and a locked line stays", .timeLimit(.minutes(1)))
    func deletesInSheet() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 4, mode: .detailed, video: clip), model = page.model
        defer { page.close() }
        let uids = page.cues.map(\.uid), stored = { model.fetchCues().map(\.uid) }, undo = try #require(page.window.undoManager)
        let index = openSheet(page, at: 1)
        try await waitForPause(page, at: 1)

        try await page.press("Delete line 2") { stored() == [uids[0], uids[2], uids[3]] }
        try await waitForPause(page, at: 2, "The next line")
        #expect(undo.undoActionName == "Delete Cue")
        undo.undo()
        #expect(stored() == uids && !undo.canUndo && model.selectedCueUID == uids[1], "One undo, back at the line")
        try await page.wait("The list has it again") { index.visible.map(\.uid) == uids }
        try await page.wait("The player goes back") { abs(model.galleryPlayer.currentPlayheadMs() - 2_000) <= 2 }

        // The last line: the one before it is the new last one.
        page.press(.right)
        page.press(.right)
        try await waitForPause(page, at: 3)
        try await page.press("Delete line 4") { stored() == Array(uids[..<3]) }
        try await waitForPause(page, at: 2, "The new last line")

        page.cues[2].cueLocks = [.timing]
        try await page.wait("The button of a locked line") { page.isEnabled("Delete line 3") == false }
        _ = page.buttons("Delete line 3").first?.perform(NSSelectorFromString("accessibilityPerformPress"))
        #expect(stored() == Array(uids[..<3]) && model.selectedCueUID == uids[2])
        page.show(Text("Closed"))
        try await page.wait("Closed") { model.galleryVideo == nil }
        await model.galleryTeardownTask?.value
    }

    @Test("Deleting the only line closes the sheet and its video", .timeLimit(.minutes(1)))
    func closesWithoutLines() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 1, mode: .detailed, video: clip), model = page.model
        defer { page.close() }
        _ = try await page.list()
        try await page.press("Inspect full video frame at 00:00:01.000") { page.window.shownSheet != nil }
        try await waitForPause(page, at: 0)
        try await page.press("Delete line 1") { model.fetchCues().isEmpty }
        try await page.wait("The sheet is closed") { page.window.shownSheet == nil && model.galleryVideo == nil }
        await model.galleryTeardownTask?.value
        #expect(model.selectedCueUID == nil && model.galleryPlayer.loadedSource == nil)
        // The sheet had a history of its own, which the window goes on with.
        let undo = try #require(page.window.undoManager)
        try await page.wait("The window has its step") { undo.undoActionName == "Delete Cue" }
        undo.undo()
        #expect(model.fetchCues().count == 1 && model.selectedCueUID == page.cues[0].uid && !undo.canUndo)
        undo.redo()
        #expect(model.fetchCues().isEmpty && !undo.canRedo)
        undo.undo()
        #expect(model.fetchCues().count == 1)
    }

    @Test("A window goes on with the steps of a closed sheet one by one, after its own, and can redo them")
    func takesSteps() {
        final class Log { var lines: [String] = [] }
        let log = Log(), window = UndoManager(), sheet = UndoManager()
        func add(_ line: String, to manager: UndoManager, isUndo: Bool = false) {
            if isUndo { log.lines.removeAll { $0 == line } } else { log.lines.append(line) }
            manager.registerUndo(withTarget: log) { [weak manager] _ in
                MainActor.assumeIsolated { if let manager { add(line, to: manager, isUndo: !isUndo) } }
            }
            manager.setActionName(line)
        }
        for manager in [window, sheet] { manager.groupsByEvent = false }
        for (line, manager) in [("before", window), ("one", sheet), ("two", sheet), ("three", sheet)] {
            manager.beginUndoGrouping()
            add(line, to: manager)
            manager.endUndoGrouping()
        }
        window.takeSteps(ofClosed: sheet, name: "Edit")
        #expect(window.undoCount == 4 && window.undoActionName == "three")
        window.undo()
        #expect(log.lines == ["before", "one", "two"] && window.undoActionName == "Edit" && window.redoActionName == "three")
        window.undo()
        window.redo()
        window.redo()
        #expect(log.lines == ["before", "one", "two", "three"] && !window.canRedo)
        for _ in 0..<4 { window.undo() }
        #expect(log.lines.isEmpty && !window.canUndo)
        // Nothing happened in the next sheet.
        window.takeSteps(ofClosed: UndoManager(), name: "Edit")
        window.takeSteps(ofClosed: nil, name: "Edit")
        #expect(!window.canUndo && window.canRedo)
    }

    @Test("The page gives the video its own shape in both window sizes", arguments: [("320x240", 4.0 / 3), ("320x180", 16.0 / 9)])
    func fillsPage(_ size: String, aspect: Double) async throws {
        // The page less its margins, below one or two rows of controls.
        for page in [CGSize(width: 620, height: 380), CGSize(width: 900, height: 580)] {
            let layout = STTCompareGallery.layout(in: page, aspectRatio: aspect)
            #expect(abs(layout.media.width / aspect - layout.media.height) < 0.001)
            #expect(layout.media.width + Space.md + layout.editor.width == page.width)
        }
    }
}
