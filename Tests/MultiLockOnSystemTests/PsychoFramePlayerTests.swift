import AVFoundation
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("PsychoFrame viewer")
@MainActor
struct PsychoFramePlayerTests {
    private final class TransportSpy: AudioTransport {
        var active = false
        var stopped = 0
        func relinquishAudio() -> Task<Void, Never>? {
            Task {
                await Task.yield()
                self.active = false
                self.stopped += 1
            }
        }
    }

    @Test func popOutTransitionsAndExclusiveAudio() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "playback-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try ModelContainer(for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        let job = ExtractionJob(title: "Episode", sourcePath: root.appending(path: "offline.mkv").path)
        container.mainContext.insert(job)
        try container.mainContext.save()
        let inline = model.subComparePlayer
        let video = model.popOutPlayer
        inline.setPreviewState(videoTitle: "inline.mkv")
        video.setPreviewState(videoTitle: "pop-out.mkv")
        model.popOutMonitorMode = .videoPlayer(title: job.title, activeCueText: nil)
        inline.play()
        video.playRange(startMs: 10, endMs: 500)
        #expect(video.isPlaying && !inline.isPlaying)
        model.voiceClipAudition.audioOwnership?.claim(model.voiceClipAudition)
        model.voiceClipAudition.isPlaying = true
        #expect(!video.isPlaying)
        inline.playRange(startMs: 100, endMs: 700)
        #expect(!model.voiceClipAudition.isPlaying && inline.isPlaying)
        video.play()
        #expect(!inline.isPlaying && video.isPlaying)

        let first = TransportSpy()
        let second = TransportSpy()
        await model.audioOwnership.claim(first)?.value
        first.active = true
        await model.audioOwnership.claim(second)?.value
        second.active = true
        #expect(!first.active && first.stopped == 1 && !video.isPlaying)
        model.preparePopOutTheaterQC(scope: .job(job.uid))
        await model.popOutTeardownTask?.value
        #expect(model.popOutMonitorMode == .theaterQC)
        #expect(model.theaterQC != nil)
        #expect(!video.isFileLoaded && video.loadedVideoURL == nil)
        model.theaterQCPlayer.setPreviewState(videoTitle: "theater.mkv")
        model.theaterQCPlayer.play()
        await model.audioOwnership.claim(model.theaterQCPlayer)?.value
        #expect(second.stopped == 1 && !second.active)
        model.handlePopOutMonitorWindowClosed()
        await model.popOutTeardownTask?.value
        #expect(model.popOutMonitorMode == nil && model.theaterQC == nil)
        #expect(!model.theaterQCPlayer.isFileLoaded && !model.theaterQCPlayer.isPlaying)
        model.preparePopOutVideoPlayer(title: "Superseded", source: .file(URL(fileURLWithPath: job.sourcePath)))
        model.preparePopOutTheaterQC(scope: .job(job.uid))
        model.handlePopOutMonitorWindowClosed()
        await model.popOutTeardownTask?.value
        #expect(model.popOutMonitorMode == nil && !video.isLoadingMedia)
        await model.teardownAllPlaybackControllers()
    }

    @Test func volumeClampsAndMuteRestoresIt() {
        let player = PsychoFramePlayerController(audioOutputEnabled: false)
        player.setVolume(1.7)
        #expect(player.volume == 1)
        player.setVolume(-3)
        #expect(player.volume == 0 && player.isSilent)
        player.setVolume(.nan)
        #expect(player.volume == 0)

        player.setVolume(0.35)
        player.toggleMute()
        #expect(player.isMuted && player.isSilent && player.volume == 0.35)
        player.toggleMute()
        #expect(!player.isMuted && player.volume == 0.35)

        // Dragging to zero is silent too, and unmuting returns to the last audible level.
        player.setVolume(0)
        player.toggleMute()
        #expect(!player.isSilent && player.volume == 0.35)
        player.toggleMute()
        player.setVolume(0.6)
        #expect(!player.isMuted && player.volume == 0.6)
    }

    @Test(.enabled(if: DependencyResolver.resolve(tool: .ffmpeg).executablePath != nil))
    func speedChangesKeepPlaybackLoopAndAudioOwner() async throws {
        let ffmpeg = try #require(DependencyResolver.resolve(tool: .ffmpeg).executablePath)
        let clip = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mkv")
        defer { try? FileManager.default.removeItem(at: clip) }
        let output = try await LocalProcessBox().run(executable: ffmpeg, arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc=s=160x96:r=24:d=30", "-c:v", "ffv1", clip.path
        ])
        try #require(output.status == 0, "\(output.detail)")

        let player = PsychoFramePlayerController(audioOutputEnabled: false)
        let ownership = PlaybackAudioOwnership()
        player.audioOwnership = ownership
        player.openVideo(url: clip)
        for _ in 0..<200 where !player.isFileLoaded || player.isLoadingMedia { try await Task.sleep(for: .milliseconds(25)) }
        try #require(player.isFileLoaded)
        player.setVolume(0.4)
        player.setABLoop(startMs: 1_000, endMs: 20_000)
        for _ in 0..<200 where !player.isPlaying { try await Task.sleep(for: .milliseconds(25)) }
        try #require(player.isPlaying)

        var last = player.currentPlayheadMs()
        for speed in PsychoFramePlayerController.speedOptions {
            await player.setSpeed(speed).value
            #expect(player.playbackSpeed == speed)
            #expect(player.isPlaying && player.abLoopEnabled && ownership.owner === player)
            try await Task.sleep(for: .milliseconds(80))
            let now = player.currentPlayheadMs()
            #expect(now >= last && now < last + 2_000, "The playhead moved from \(last) to \(now)")
            last = now
        }
        await player.setSpeed(9).value
        #expect(player.playbackSpeed == 2)
        await player.setSpeed(0.1).value
        #expect(player.playbackSpeed == 0.5 && player.volume == 0.4)
        await player.teardown()
    }

    @Test func versionCapabilitiesAndViewerPreferences() async throws {
        #expect(PsychoFrame.version == "0.4.2")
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
            // 12-15b-2: .bdmvCatalog + .assBatchInspection enabled; deferred wave capabilities stay disabled.
            #expect(config.isEnabled(.bdmvCatalog))
            #expect(config.isEnabled(.assBatchInspection))
            #expect(!config.isEnabled(.autoAlignment))
            #expect(!config.isEnabled(.hdrStillExport))
            #expect(!config.isEnabled(.videoScopes))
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

    @Test func packetIndexCacheConfinedToBackupExcludedCacheDirectory() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(component: "mls-packet-cache-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }

        let layout = ProjectStorageLayout(baseURL: root)
        let projectID = UUID()
        let humanFile = try layout.project(projectID).directory(for: .checkpoints, create: true)
            .appending(component: "keep.json")
        try Data("human".utf8).write(to: humanFile)

        let cacheDir = try layout.packetIndexCacheDirectory(create: true)
        #expect(cacheDir.path.hasPrefix(layout.cacheRoot.path + "/"))
        #expect(cacheDir.lastPathComponent == "packet_index")
        #expect(try cacheDir.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try layout.projectsRoot.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true)

        let cache = try #require(AppModel.makePacketIndexCache(in: layout))
        let stats = try await cache.statistics()
        #expect(stats.totalBytes == 0)

        // StageCacheManager cache purge clears Cache/packet_index/ while keeping Projects/ intact.
        let stageCache = StageCacheManager(rootDirectory: root)
        _ = stageCache.purgeAllHeavyCaches()
        #expect(!FileManager.default.fileExists(atPath: cacheDir.path))
        #expect(try Data(contentsOf: humanFile) == Data("human".utf8))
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

    @Test func dvdSelectionsStillLeaveCurrentPreviewAloneWhileBDMVPlaylistIsAccepted() async {
        let player = PsychoFramePlayerController(audioOutputEnabled: false)
        player.setPreviewState(videoTitle: "Current.m2ts")
        let original = player.loadedVideoURL

        // DVD titles remain rejected before cancelling current preview.
        let dvdFolder = URL(fileURLWithPath: "/tmp/VIDEO_TS", isDirectory: true)
        player.openVideo(source: .dvdTitle(folderURL: dvdFolder, titleIndex: 1))
        #expect(player.statusNote?.contains("DVD") == true)
        #expect(player.loadedVideoURL == original)
        #expect(player.isFileLoaded && !player.isLoadingMedia)

        // Raw BDMV folder without a playlist ID prompts the user to pick a playlist without disrupting playback.
        let rawBDMV = URL(fileURLWithPath: "/tmp/BDMV", isDirectory: true)
        player.openVideo(source: .file(rawBDMV))
        #expect(player.statusNote?.contains("Blu-ray") == true)
        #expect(player.loadedVideoURL == original)
        #expect(player.isFileLoaded && !player.isLoadingMedia)

        // Explicit .bdmvPlaylist lifts the 12-2 rejection guard and begins loading via .bdmvCatalog.
        let playlistSource = MediaSource.bdmvPlaylist(folderURL: rawBDMV, playlistID: 7, angle: 2)
        player.openVideo(source: playlistSource)
        #expect(player.loadedSource == playlistSource)
        #expect(player.loadedSourceLabel == "00007.mpls · Angle 2")
        await player.teardown()
    }

    @Test(arguments: [
        (PsychoFrameError.invalidBDMVFolder("detail"), "folder"),
        (.bdmvPlaylistNotFound(7), "7"),
        (.encryptedBDMV("detail"), "decrypted"),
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
