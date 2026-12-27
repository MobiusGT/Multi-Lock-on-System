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

        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart + 250, endMs)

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
                let data = await Task.detached(priority: .userInitiated) {
                    Self.extractSnippetWithFFmpeg(
                        ffmpegPath: ffmpegPath,
                        videoPath: videoPath,
                        audioTrackIndex: audioTrackIndex,
                        startMs: safeStart,
                        endMs: safeEnd
                    )
                }.value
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

    /// Slices `[startMs, endMs]` out of a standard PCM RIFF/WAVE file into a standalone in-memory WAV buffer.
    nonisolated static func slicePCM16Wave(at url: URL, startMs: Int, endMs: Int) -> Data? {
        guard let raw = try? Data(contentsOf: url, options: .mappedIfSafe),
              raw.count > 44
        else { return nil }

        guard raw.prefix(4) == Data("RIFF".utf8),
              raw.subdata(in: 8..<12) == Data("WAVE".utf8)
        else { return nil }

        // Parse fmt and data chunks safely (handles extended headers cleanly).
        var offset = 12
        var channels: UInt16 = 1
        var sampleRate: UInt32 = 16_000
        var bitsPerSample: UInt16 = 16
        var dataRange: Range<Int>? = nil

        while offset + 8 <= raw.count {
            let chunkID = String(data: raw.subdata(in: offset..<(offset + 4)), encoding: .ascii) ?? ""
            let chunkSize = Int(readUInt32LE(raw, at: offset + 4))
            let bodyStart = offset + 8
            let bodyEnd = min(raw.count, bodyStart + chunkSize)

            if chunkID == "fmt " && bodyEnd - bodyStart >= 16 {
                channels = readUInt16LE(raw, at: bodyStart + 2)
                sampleRate = readUInt32LE(raw, at: bodyStart + 4)
                bitsPerSample = readUInt16LE(raw, at: bodyStart + 14)
            } else if chunkID == "data" {
                dataRange = bodyStart..<bodyEnd
                break
            }
            offset = bodyStart + chunkSize + (chunkSize % 2)
        }

        guard let range = dataRange, channels > 0, sampleRate > 0, bitsPerSample >= 8 else { return nil }
        let blockAlign = Int(channels) * Int(bitsPerSample / 8)
        guard blockAlign > 0 else { return nil }

        let totalFrames = (range.upperBound - range.lowerBound) / blockAlign
        let startFrame = min(totalFrames, max(0, Int((Double(startMs) / 1000.0) * Double(sampleRate))))
        let endFrame = min(totalFrames, max(startFrame, Int((Double(endMs) / 1000.0) * Double(sampleRate))))
        guard endFrame > startFrame else { return nil }

        let pcmStart = range.lowerBound + startFrame * blockAlign
        let pcmEnd = range.lowerBound + endFrame * blockAlign
        let pcmSlice = raw.subdata(in: pcmStart..<pcmEnd)
        return buildWaveContainer(pcm: pcmSlice, sampleRate: sampleRate, channels: channels, bitsPerSample: bitsPerSample)
    }

    nonisolated static func extractSnippetWithFFmpeg(
        ffmpegPath: String,
        videoPath: String,
        audioTrackIndex: Int,
        startMs: Int,
        endMs: Int
    ) -> Data? {
        let startSec = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), Double(startMs) / 1000.0)
        let durSec = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), max(0.25, Double(endMs - startMs) / 1000.0))

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = [
            "-hide_banner", "-loglevel", "error",
            "-ss", startSec,
            "-t", durSec,
            "-nostdin", "-protocol_whitelist", "file,pipe",
            "-i", videoPath,
            "-map", "0:a:\(max(0, audioTrackIndex))",
            "-vn", "-sn", "-dn",
            "-ac", "1", "-ar", "16000",
            // FFmpeg can't go back in a pipe to write the length into a WAV header, so it only sends samples.
            "-f", "s16le", "-c:a", "pcm_s16le",
            "pipe:1",
        ]
        let outPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let pcm = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard proc.terminationStatus == 0, !pcm.isEmpty else { return nil }
        return buildWaveContainer(pcm: pcm, sampleRate: 16_000, channels: 1, bitsPerSample: 16)
    }

    nonisolated static func synthesizeQuietPreviewTone(durationMs: Int) -> Data? {
        let sampleRate: UInt32 = 16_000
        let frameCount = max(1600, Int(Double(durationMs) / 1000.0 * Double(sampleRate)))
        let pcm = Data(count: frameCount * 2) // 16-bit silent PCM buffer
        return buildWaveContainer(pcm: pcm, sampleRate: sampleRate, channels: 1, bitsPerSample: 16)
    }

    private nonisolated static func buildWaveContainer(
        pcm: Data,
        sampleRate: UInt32,
        channels: UInt16,
        bitsPerSample: UInt16
    ) -> Data {
        let byteRate = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcm.count)
        let riffSize = UInt32(36) + dataSize

        var header = Data(capacity: 44 + pcm.count)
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
        header.append(pcm)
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
