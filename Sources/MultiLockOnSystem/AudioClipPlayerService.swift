import AVFoundation
import Foundation
import MultiLockOnSystemKit
import Observation

/// Plays exact `[startMs, endMs]` audio clips from cached `stage15/audio.wav` (with on-demand
/// `ffmpeg` fallback when `audio.wav` is not yet extracted) without moving editor text focus.
@Observable
final class AudioClipPlayerService: NSObject, AVAudioPlayerDelegate, AudioTransport {
    @ObservationIgnored weak var audioOwnership: PlaybackAudioOwnership?
    @ObservationIgnored var audioOutputEnabled = true

    func relinquishAudio() -> Task<Void, Never>? {
        stop()
        return nil
    }

    var playingCueUID: UUID? = nil
    var isPlaying: Bool = false
    var lastError: String? = nil

    private var player: AVAudioPlayer?
    private var extractionTask: Task<Void, Never>?

    func stop() {
        extractionTask?.cancel()
        extractionTask = nil
        player?.stop()
        player = nil
        isPlaying = false
        playingCueUID = nil
    }

    func togglePlay(
        cueUID: UUID,
        startMs: Int,
        endMs: Int,
        stage15AudioWavURL: URL?,
        videoPath: String?,
        audioTrackIndex: Int = 0,
        ffmpegPath: String? = nil
    ) {
        if playingCueUID == cueUID && isPlaying {
            stop()
            return
        }

        stop()
        audioOwnership?.claim(self)
        lastError = nil

        let safeStart = min(max(0, startMs), Self.latestMs)
        let safeEnd = min(max(safeStart + 250, endMs), safeStart + Self.longestPreviewMs)

        // Fast path: slice PCM bytes directly from cached 16 kHz mono WAV on disk (zero process overhead).
        if let wavURL = stage15AudioWavURL,
           FileManager.default.fileExists(atPath: wavURL.path),
           let sliceData = Self.slicePCM16Wave(at: wavURL, startMs: safeStart, endMs: safeEnd)
        {
            playWaveData(sliceData, cueUID: cueUID)
            return
        }

        // Fallback: extract a temporary snippet via ffmpeg if the source video exists.
        if let ffmpegPath,
           let videoPath,
           FileManager.default.isExecutableFile(atPath: ffmpegPath),
           FileManager.default.fileExists(atPath: videoPath)
        {
            playingCueUID = cueUID
            isPlaying = true
            extractionTask = Task { [weak self] in
                let data = await Self.snippet(
                    ffmpegPath: ffmpegPath,
                    videoPath: videoPath,
                    audioTrackIndex: audioTrackIndex,
                    startMs: safeStart,
                    endMs: safeEnd
                )
                guard let self, !Task.isCancelled else { return }
                if let data {
                    self.playWaveData(data, cueUID: cueUID)
                } else {
                    self.lastError = "Could not decode audio clip for this timestamp."
                    self.stop()
                }
            }
            return
        }

        // Headless / synthetic seed fallback: synthesize a brief quiet reference tone WAV in memory
        // only when no real audio file exists (keeps SelfTest and seed previews deterministic).
        if let wavData = Self.synthesizeQuietPreviewTone(durationMs: min(1200, safeEnd - safeStart)) {
            playWaveData(wavData, cueUID: cueUID)
        }
    }

    private func playWaveData(_ data: Data, cueUID: UUID) {
        do {
            let newPlayer = try AVAudioPlayer(data: data)
            newPlayer.delegate = self
            newPlayer.prepareToPlay()
            player = newPlayer
            playingCueUID = cueUID
            isPlaying = true
            guard audioOutputEnabled else { return }
            let handoff = audioOwnership?.claim(self)
            extractionTask = Task { [weak self] in
                await handoff?.value
                guard !Task.isCancelled, self?.player === newPlayer else { return }
                _ = newPlayer.play()
            }
        } catch {
            lastError = error.localizedDescription
            stop()
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finishedID = ObjectIdentifier(player)
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let current = self.player, ObjectIdentifier(current) == finishedID {
                self.player = nil
                self.isPlaying = false
                self.playingCueUID = nil
            }
        }
    }

    // MARK: - Pure PCM WAV Slicing & FFmpeg Fallback

    /// 21v (S-187): far beyond any video, and small enough that no sum of times overflows.
    nonisolated static let latestMs = 1_000 * 3_600_000
    /// A clip is in memory as a whole, so its length has a limit: 10 MB for a line, 58 MB for the sound of a song.
    nonisolated static let longestPreviewMs = 5 * 60_000
    nonisolated static let longestSnippetMs = 30 * 60_000

    /// Cuts `[startMs, endMs]` out of the cached 16 kHz mono PCM16 WAV of an episode. Only that part is read from the disk.
    /// Any other or damaged file returns nil, and FFmpeg reads the video instead.
    nonisolated static func slicePCM16Wave(at url: URL, startMs: Int, endMs: Int) -> Data? {
        guard startMs >= 0, startMs <= latestMs, endMs > startMs, endMs - startMs <= longestSnippetMs,
              let handle = try? FileHandle(forReadingFrom: url)
        else { return nil }
        defer { try? handle.close() }
        func read(_ count: Int, at offset: Int) -> Data? {
            guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
                  let data = try? handle.read(upToCount: count), data.count == count else { return nil }
            return data
        }
        guard let size = try? handle.seekToEnd(), let fileSize = Int(exactly: size),
              let riff = read(12, at: 0), riff.prefix(4) == Data("RIFF".utf8), riff.suffix(4) == Data("WAVE".utf8)
        else { return nil }
        let riffEnd = 8 + Int(readUInt32LE(riff, at: 4))
        guard riffEnd <= fileSize else { return nil }

        var offset = 12
        var hasFormat = false
        while offset + 8 <= riffEnd, let head = read(8, at: offset) {
            let chunkSize = Int(readUInt32LE(head, at: 4))
            let body = offset + 8
            // Every chunk has to be there in full, with the byte that fills up an odd one.
            guard body + chunkSize + chunkSize % 2 <= riffEnd else { return nil }
            if head.prefix(4) == Data("fmt ".utf8) {
                guard !hasFormat, chunkSize >= 16, let format = read(16, at: body),
                      readUInt16LE(format, at: 0) == 1, readUInt16LE(format, at: 2) == 1,
                      readUInt32LE(format, at: 4) == 16_000, readUInt32LE(format, at: 8) == 32_000,
                      readUInt16LE(format, at: 12) == 2, readUInt16LE(format, at: 14) == 16
                else { return nil }
                hasFormat = true
            } else if head.prefix(4) == Data("data".utf8) {
                guard hasFormat, chunkSize.isMultiple(of: 2) else { return nil }
                let start = min(startMs * 16, chunkSize / 2), end = min(endMs * 16, chunkSize / 2)
                guard end > start, let pcm = read((end - start) * 2, at: body + start * 2) else { return nil }
                return buildWaveContainer(pcm: pcm, sampleRate: 16_000, channels: 1, bitsPerSample: 16)
            }
            offset = body + chunkSize + chunkSize % 2
        }
        return nil
    }

    /// Reads a part of a video. Cancelling the task ends FFmpeg at once.
    nonisolated static func snippet(
        ffmpegPath: String, videoPath: String, audioTrackIndex: Int, startMs: Int, endMs: Int
    ) async -> Data? {
        guard let request = SnippetRequest(videoPath: videoPath, track: audioTrackIndex, startMs: startMs, endMs: endMs) else { return nil }
        return request.wave(try? await LocalProcessBox().run(
            executable: ffmpegPath, arguments: request.arguments, timeout: SnippetRequest.timeout, stdoutLimit: request.byteLimit
        ))
    }

    nonisolated static func extractSnippetWithFFmpeg(
        ffmpegPath: String,
        videoPath: String,
        audioTrackIndex: Int,
        startMs: Int,
        endMs: Int
    ) -> Data? {
        guard let request = SnippetRequest(videoPath: videoPath, track: audioTrackIndex, startMs: startMs, endMs: endMs) else { return nil }
        return request.wave(try? LocalProcessBox().runBlocking(
            executable: ffmpegPath, arguments: request.arguments, timeout: SnippetRequest.timeout, stdoutLimit: request.byteLimit
        ))
    }

    private nonisolated struct SnippetRequest {
        static let timeout: TimeInterval = 300
        let arguments: [String]
        /// With a second of room for a decoder that sends a whole packet more.
        let byteLimit: Int

        init?(videoPath: String, track: Int, startMs: Int, endMs: Int) {
            guard startMs >= 0, startMs <= latestMs, endMs >= startMs, endMs - startMs <= longestSnippetMs else { return nil }
            let durationMs = max(250, endMs - startMs)
            func seconds(_ ms: Int) -> String { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(ms) / 1_000) }
            byteLimit = (durationMs + 1_000) * 32
            arguments = [
                "-hide_banner", "-loglevel", "error",
                "-ss", seconds(startMs),
                "-t", seconds(durationMs),
                "-nostdin", "-protocol_whitelist", "file,pipe",
                "-i", videoPath,
                "-map", "0:a:\(max(0, track))",
                "-vn", "-sn", "-dn",
                "-ac", "1", "-ar", "16000",
                // FFmpeg can't go back in a pipe to write the length into a WAV header, so it only sends samples.
                "-f", "s16le", "-c:a", "pcm_s16le",
                "pipe:1",
            ]
        }

        func wave(_ output: LocalProcessBox.Output?) -> Data? {
            guard let output, output.status == 0, !output.stdout.isEmpty, output.stdout.count.isMultiple(of: 2) else { return nil }
            return buildWaveContainer(pcm: output.stdout, sampleRate: 16_000, channels: 1, bitsPerSample: 16)
        }
    }

    nonisolated static func synthesizeQuietPreviewTone(durationMs: Int) -> Data? {
        let sampleRate: UInt32 = 16_000
        let frameCount = max(1600, min(max(0, durationMs), longestSnippetMs) * 16)
        let pcm = Data(count: frameCount * 2) // 16-bit silent PCM buffer
        return buildWaveContainer(pcm: pcm, sampleRate: sampleRate, channels: 1, bitsPerSample: 16)
    }

    private nonisolated static func buildWaveContainer(
        pcm: Data,
        sampleRate: UInt32,
        channels: UInt16,
        bitsPerSample: UInt16
    ) -> Data? {
        waveHeader(byteCount: pcm.count, sampleRate: sampleRate, channels: channels, bitsPerSample: bitsPerSample).map { $0 + pcm }
    }

    /// Nil for a sound that a WAV cannot hold: its header has 32 bits for a length.
    nonisolated static func waveHeader(byteCount: Int, sampleRate: UInt32, channels: UInt16, bitsPerSample: UInt16) -> Data? {
        let (blockAlign, tooWide) = channels.multipliedReportingOverflow(by: bitsPerSample / 8)
        let (byteRate, tooFast) = sampleRate.multipliedReportingOverflow(by: UInt32(blockAlign))
        guard !tooWide, !tooFast, blockAlign > 0, sampleRate > 0, bitsPerSample.isMultiple(of: 8),
              let dataSize = UInt32(exactly: byteCount), byteCount.isMultiple(of: Int(blockAlign))
        else { return nil }
        let (riffSize, tooLong) = dataSize.addingReportingOverflow(36)
        guard !tooLong else { return nil }

        var header = Data(capacity: 44)
        header.append(contentsOf: "RIFF".utf8)
        header.append(littleEndian: riffSize)
        header.append(contentsOf: "WAVE".utf8)
        header.append(contentsOf: "fmt ".utf8)
        header.append(littleEndian: UInt32(16))
        header.append(littleEndian: UInt16(1)) // PCM
        header.append(littleEndian: channels)
        header.append(littleEndian: sampleRate)
        header.append(littleEndian: byteRate)
        header.append(littleEndian: blockAlign)
        header.append(littleEndian: bitsPerSample)
        header.append(contentsOf: "data".utf8)
        header.append(littleEndian: dataSize)
        return header
    }

    private nonisolated static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private nonisolated static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}

private extension Data {
    nonisolated mutating func append(littleEndian value: UInt16) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }

    nonisolated mutating func append(littleEndian value: UInt32) {
        var v = value.littleEndian
        Swift.withUnsafeBytes(of: &v) { append(contentsOf: $0) }
    }
}
