import Foundation
import MultiLockOnSystemKit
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
        let page = try Page(lines: 6, layout: .cards, video: clip), player = page.model.galleryPlayer
        defer { page.close() }
        page.model.selectedCueUID = page.cues[1].uid
        page.model.sttCompareMode = .gallery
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
        page.model.sttCompareMode = .list
        try? await page.wait("The gallery is gone") { page.model.galleryVideo == nil }
        await page.model.galleryTeardownTask?.value
        #expect(page.model.galleryPlayer.loadedSource == nil && !page.model.galleryPlayer.isFileLoaded)
    }

    @Test("Only one player is heard, and leaving the gallery releases its video", .timeLimit(.minutes(1)))
    func ownsAudio() async throws {
        let clip = try await makeClip()
        defer { try? FileManager.default.removeItem(at: clip) }
        let page = try Page(lines: 4, layout: .cards, video: clip), model = page.model
        defer { page.close() }
        #expect(model.playbackControllers.contains { $0 === model.galleryPlayer })
        let other = model.popOutPlayer
        other.openVideo(url: clip)
        try await page.wait("The other player has its video") { other.isFileLoaded && !other.isLoadingMedia }
        model.sttCompareMode = .gallery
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
        model.sttCompareMode = .list
        try await page.wait("The gallery is gone") { model.galleryVideo == nil }
        model.sttCompareMode = .gallery
        try await waitForPause(page, at: 0, "Open again")
        page.show(Text("Another tab"))
        try await page.wait("Another tab closes it too") { model.galleryVideo == nil }
        await model.galleryTeardownTask?.value
        #expect(model.galleryPlayer.loadedSource == nil && model.audioOwnership.owner !== model.galleryPlayer)
        await model.teardownAllPlaybackControllers()
    }

    @Test("Without its file the gallery shows still frames, and it finds the video when the file is back", .timeLimit(.minutes(1)))
    func missingFile() async throws {
        let clip = try await makeClip(), away = clip.appendingPathExtension("away")
        defer { for url in [clip, away] { try? FileManager.default.removeItem(at: url) } }
        try FileManager.default.moveItem(at: clip, to: away)
        let page = try Page(lines: 3, layout: .cards, video: clip)
        defer { page.close() }
        page.model.sttCompareMode = .gallery
        try await page.wait("The video is missing") { page.model.galleryVideo?.state == .missing }
        #expect(page.model.galleryPlayer.loadedSource == nil)
        page.press(.right)
        #expect(page.model.selectedCueUID == page.cues[1].uid)
        try FileManager.default.moveItem(at: away, to: clip)
        page.press(.right)
        try await waitForPause(page, at: 2, "The file is back")
        await tearDown(page)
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
