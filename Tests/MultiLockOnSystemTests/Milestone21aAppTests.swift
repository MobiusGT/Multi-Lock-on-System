import AVFoundation
import Foundation
@testable import MultiLockOnSystem
@testable import MultiLockOnSystemKit
import Testing

@MainActor
@Suite("21a (S-165) • The sound that FFmpeg cuts out has a true WAV header", .enabled(if: DependencyResolver.resolve(tool: .ffmpeg).executablePath != nil))
struct Milestone21aAppTests {
    /// What `44` bytes of a WAV header say, and the samples after them.
    private struct Header {
        let riff, rate, dataLength: UInt32
        let channels, bits: UInt16
        let samples: Data

        init(_ wav: Data) throws {
            try #require(wav.count > 44)
            func value<T: FixedWidthInteger>(_ offset: Int, _: T.Type) -> T {
                wav[(wav.startIndex + offset)...].prefix(MemoryLayout<T>.size).reversed().reduce(0) { $0 << 8 | T($1) }
            }
            #expect(wav.prefix(4) == Data("RIFF".utf8) && wav.dropFirst(8).prefix(8) == Data("WAVEfmt ".utf8))
            #expect(wav.dropFirst(36).prefix(4) == Data("data".utf8))
            (riff, rate, dataLength) = (value(4, UInt32.self), value(24, UInt32.self), value(40, UInt32.self))
            (channels, bits, samples) = (value(22, UInt16.self), value(34, UInt16.self), Data(wav.dropFirst(44)))
        }
    }

    private func withMedia(_ check: (_ ffmpeg: String, _ folder: URL, _ media: URL) async throws -> Void) async throws {
        let ffmpeg = try #require(DependencyResolver.resolve(tool: .ffmpeg).executablePath)
        let folder = FileManager.default.temporaryDirectory.appending(path: "mls-21a-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Two tracks, so a wrong one is heard: 440 Hz and 880 Hz in stereo at 48 kHz.
        let media = folder.appending(path: "episode.mka")
        _ = try await LocalProcessBox().run(executable: ffmpeg, arguments: [
            "-hide_banner", "-loglevel", "error", "-nostdin", "-f", "lavfi", "-i", "sine=440:r=48000:d=6", "-f", "lavfi", "-i", "sine=880:r=48000:d=6",
            "-map", "0:a", "-map", "1:a", "-ac", "2", "-c:a", "pcm_s16le", media.path,
        ])
        try await check(ffmpeg, folder, media)
    }

    @Test("The header has the exact length, the samples are those of a WAV that FFmpeg writes to a file, and it plays", arguments: [0, 1])
    func snippetHeader(track: Int) async throws {
        try await withMedia { ffmpeg, folder, media in
            let wav = try #require(AudioClipPlayerService.extractSnippetWithFFmpeg(
                ffmpegPath: ffmpeg, videoPath: media.path, audioTrackIndex: track, startMs: 1_000, endMs: 3_500
            ))
            let header = try Header(wav)
            #expect(Int(header.dataLength) == wav.count - 44 && Int(header.riff) == wav.count - 8)
            #expect(header.channels == 1 && header.rate == 16_000 && header.bits == 16)
            #expect(abs(header.samples.count - 2 * 40_000) <= 4)

            let file = folder.appending(path: "file.wav")
            _ = try await LocalProcessBox().run(executable: ffmpeg, arguments: [
                "-hide_banner", "-loglevel", "error", "-nostdin", "-ss", "1.000", "-t", "2.500", "-i", media.path, "-map", "0:a:\(track)",
                "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", "-fflags", "+bitexact", "-flags:a", "+bitexact", "-map_metadata", "-1", file.path,
            ])
            #expect(try Header(Data(contentsOf: file)).samples == header.samples)

            let player = try AVAudioPlayer(data: wav)
            #expect(player.prepareToPlay() && abs(player.duration - 2.5) < 0.01)
        }
    }

    @Test("The sound of a song and of a line on disk has the exact length, for the worker") func songAndSyllableSound() async throws {
        try await withMedia { ffmpeg, _, media in
            let source = AudioPCMSource(cachedWavURL: nil, videoURL: media, audioTrackIndex: 1, ffmpegPath: ffmpeg)
            let song = try #require(await KaraokeSongSound.make(of: 2_000 ... 4_000, from: source))
            defer { song.remove() }
            let line = try await SyllableSound.make(for: SyllableRequest(target: .line(0), text: "sora", syllables: ["so", "ra"], startMs: 1_000, endMs: 2_000), from: source)
            defer { line.remove() }
            for (url, seconds) in [(song.sound.url, 4), (line.url, 1)] {
                let wav = try Data(contentsOf: url), header = try Header(wav)
                #expect(Int(header.dataLength) == wav.count - 44)
                #expect(abs(header.samples.count - seconds * 32_000) <= 4)
            }
        }
    }

    @Test("A time after the end has no sound, and a file that isn't media fails") func nothingToRead() async throws {
        try await withMedia { ffmpeg, folder, media in
            #expect(AudioClipPlayerService.extractSnippetWithFFmpeg(ffmpegPath: ffmpeg, videoPath: media.path, audioTrackIndex: 0, startMs: 60_000, endMs: 61_000) == nil)
            let text = folder.appending(path: "notes.txt")
            try Data("not media".utf8).write(to: text)
            #expect(AudioClipPlayerService.extractSnippetWithFFmpeg(ffmpegPath: ffmpeg, videoPath: text.path, audioTrackIndex: 0, startMs: 0, endMs: 1_000) == nil)
        }
    }

    @Test("Playing a line from the video still opens the clip without an error") func playback() async throws {
        try await withMedia { ffmpeg, _, media in
            let service = AudioClipPlayerService(), cue = UUID()
            service.audioOutputEnabled = false
            defer { service.stop() }
            service.togglePlay(cueUID: cue, startMs: 0, endMs: 1_000, stage15AudioWavURL: nil, videoPath: media.path, ffmpegPath: ffmpeg)
            try await Task.sleep(for: .seconds(1.5))
            #expect(service.isPlaying && service.playingCueUID == cue && service.lastError == nil)
        }
    }
}
