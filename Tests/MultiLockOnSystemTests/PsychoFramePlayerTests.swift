import AVFoundation
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import Testing
@testable import MultiLockOnSystem

@Suite("PsychoFrame viewer")
@MainActor
struct PsychoFramePlayerTests {
    @Test func versionAndViewerPreferences() async throws {
        #expect(PsychoFrame.version == "0.2.0")
        let suite = "MLS-Viewer-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        var viewer = ViewerPreferences(defaults: defaults)
        #expect(viewer.hdrOutputEnabled)
        let first = viewer.makePlayer(audioOutputEnabled: false)
        let second = viewer.makePlayer(audioOutputEnabled: false)
        let players = [first, second]
        for player in players {
            let config = player.engine.configuration
            #expect(config.hdrOutputEnabled)
            #expect(!config.audioOutputEnabled)
            #expect(config.embeddedSubtitlePolicy == .off)
            #expect(config.decoderPolicy == .automatic)
            #expect(!config.isEnabled(.bdmvCatalog))
            #expect(player.engine.hdrOutputMode == .standardDynamicRange)
        }

        viewer.setHDROutputEnabled(false, for: players)
        #expect(players.allSatisfy { !$0.engine.hdrOutputEnabled })
        let restored = ViewerPreferences(defaults: defaults).makePlayer(audioOutputEnabled: false)
        #expect(!restored.engine.configuration.hdrOutputEnabled)
        #expect(!restored.engine.hdrOutputEnabled)
        viewer.setHDROutputEnabled(true, for: players)
        #expect(players.allSatisfy { $0.engine.hdrOutputEnabled })
        #expect(ViewerPreferences(defaults: defaults).hdrOutputEnabled)
        for player in players + [restored] { await player.teardown() }
    }

    @Test(.enabled(if: DependencyResolver.resolve(tool: .ffmpeg).executablePath != nil))
    func liveHDRPreservesPositionAndSubtitleWhite() async throws {
        let ffmpeg = try #require(DependencyResolver.resolve(tool: .ffmpeg).executablePath)
        let clip = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mkv")
        defer { try? FileManager.default.removeItem(at: clip) }
        // Tag the frames themselves so FFV1 preserves PQ in the Matroska track metadata.
        let source = "color=gray:s=160x96:r=24:d=3,format=yuv420p10le,"
            + "setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc:range=limited"
        let output = try await LocalProcessBox().run(executable: ffmpeg, arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", source, "-c:v", "ffv1", clip.path
        ])
        try #require(output.status == 0, "\(output.detail)")

        var viewer = ViewerPreferences(defaults: nil)
        let player = viewer.makePlayer(audioOutputEnabled: false)
        let engine = player.engine
        let video = AVSampleBufferDisplayLayer()
        let subtitles = CALayer()
        engine.attach(displayLayer: video)
        engine.attach(subtitleLayer: subtitles)
        do {
            try await engine.open(.file(clip))
            try await engine.seek(CMTime(value: 1, timescale: 2))
        } catch {
            await player.teardown()
            throw error
        }
        let pausedState = engine.playbackState
        let position = player.currentPlayheadMs()
        let generation = await player.clock.generation
        #expect(engine.hdrOutputMode == .extendedDynamicRange)
        #expect(video.preferredDynamicRange == .high)
        #expect(engine.subtitleDynamicRangePolicy.isVideoHDR)
        #expect(engine.subtitleDynamicRangePolicy.referenceWhiteNits == SubtitleDynamicRangePolicy.bt2408ReferenceWhiteNits)
        #expect(subtitles.preferredDynamicRange == .standard)
        #expect(subtitles.contentsHeadroom == 1)

        viewer.setHDROutputEnabled(false, for: [player])
        #expect(engine.hdrOutputMode == .toneMappedToSDR)
        #expect(video.preferredDynamicRange == .standard)
        #expect(video.toneMapMode == .ifSupported)
        #expect(!engine.subtitleDynamicRangePolicy.isVideoHDR)
        #expect(engine.subtitleDynamicRangePolicy.linearLuminanceScale == 1)
        #expect(engine.playbackState == pausedState)
        #expect(await player.clock.generation == generation)
        #expect(player.currentPlayheadMs() == position)

        await engine.play()
        viewer.setHDROutputEnabled(true, for: [player])
        #expect(engine.playbackState == .playing)
        #expect(engine.hdrOutputMode == .extendedDynamicRange)
        #expect(await player.clock.generation == generation)
        await player.teardown()
    }

    @Test func bluRaySelectionsLeaveCurrentPreviewAlone() async {
        let player = PsychoFramePlayerController(audioOutputEnabled: false)
        player.setPreviewState(videoTitle: "Current.m2ts")
        let original = player.loadedVideoURL
        let folder = URL(fileURLWithPath: "/tmp/BDMV", isDirectory: true)
        let sources: [MediaSource] = [
            .bdmvPlaylist(folderURL: folder, playlistID: 7, angle: 2),
            .file(folder), .file(folder.appending(path: "PLAYLIST/00007.MPLS"))
        ]
        for source in sources {
            player.openVideo(source: source)
            #expect(player.statusNote?.contains("Blu-ray") == true)
            #expect(player.loadedVideoURL == original)
            #expect(player.isFileLoaded && !player.isLoadingMedia)
        }
        await player.teardown()
    }

    @Test(arguments: [
        (PsychoFrameError.invalidBDMVFolder("detail"), "folder"),
        (.bdmvPlaylistNotFound(7), "7"),
        (.encryptedBDMV("detail"), "Encrypted"),
        (.bdmvReadFailed("detail"), "read"),
        (.bdmvAngleOutOfRange(requested: 3, available: 2), "angle 3"),
        (.bdmvChapterRangeInvalid(requested: 2...5, available: 3), "chapter range")
    ])
    func bluRayErrorDescriptions(error: PsychoFrameError, reason: String) {
        let message = PsychoFramePlayerController.playbackMessage(for: error)
        #expect(message.contains("Blu-ray"))
        #expect(message.contains(reason))
        #expect(!message.contains("detail"))
    }
}
