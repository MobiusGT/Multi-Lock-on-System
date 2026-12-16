import Accelerate
import Foundation

/// Source used to produce a windowed audio waveform peak array.
public enum AudioWaveformSourceKind: String, Codable, Equatable, Sendable {
    case cachedWAV = "cached_wav"
    case ffmpegSlice = "ffmpeg_slice"
    case psychoFramePeaks = "psychoframe_peaks"
    case synthetic = "synthetic"
}

/// Downsampled amplitude envelope for an 8–10 second audio window centered on a subtitle cue.
public struct AudioWaveformWindow: Equatable, Codable, Sendable {
    public var windowStartMs: Int
    public var windowEndMs: Int
    /// Normalized peak amplitudes in `0...1`.
    public var peaks: [Float]
    public var bucketDurationMs: Double
    public var sourceKind: AudioWaveformSourceKind

    public var durationMs: Int {
        max(1, windowEndMs - windowStartMs)
    }

    public init(
        windowStartMs: Int,
        windowEndMs: Int,
        peaks: [Float],
        bucketDurationMs: Double,
        sourceKind: AudioWaveformSourceKind = .cachedWAV
    ) {
        self.windowStartMs = max(0, windowStartMs)
        self.windowEndMs = max(self.windowStartMs + 1, windowEndMs)
        self.peaks = peaks
        self.bucketDurationMs = max(1.0, bucketDurationMs)
        self.sourceKind = sourceKind
    }

    /// Deterministic speech-like waveform envelope used in `KitGallery` and offline previews.
    public static func syntheticPreview(
        windowStartMs: Int,
        windowEndMs: Int,
        bucketCount: Int = 260
    ) -> AudioWaveformWindow {
        let count = max(32, bucketCount)
        let durMs = max(1000, windowEndMs - windowStartMs)
        var peaks: [Float] = []
        peaks.reserveCapacity(count)
        for i in 0..<count {
            let t = Double(i) / Double(count)
            // Two quiet margins with realistic vocal energy bursts across the active cue span
            let env: Double
            if t < 0.22 || t > 0.80 {
                env = 0.08 + 0.06 * abs(sin(t * 42.0))
            } else {
                let syllable = 0.45 + 0.55 * abs(sin(t * 58.0) * cos(t * 23.0))
                let pauseDip = (t > 0.49 && t < 0.54) ? 0.16 : 1.0
                env = syllable * pauseDip
            }
            peaks.append(Float(min(1.0, max(0.03, env))))
        }
        return AudioWaveformWindow(
            windowStartMs: windowStartMs,
            windowEndMs: windowEndMs,
            peaks: peaks,
            bucketDurationMs: Double(durMs) / Double(count),
            sourceKind: .synthetic
        )
    }
}

public enum AudioWaveformExtractionError: Error, LocalizedError, Sendable {
    case missingMedia
    case missingFFmpeg
    case invalidWAVHeader
    case ffmpegFailed(Int32, String)

    public var errorDescription: String? {
        switch self {
        case .missingMedia:
            "No cached audio WAV or attached video file is available for waveform preview."
        case .missingFFmpeg:
            "ffmpeg is required to extract an on-demand audio waveform slice."
        case .invalidWAVHeader:
            "Cached WAV file header could not be parsed as PCM audio."
        case .ffmpegFailed(let code, let detail):
            detail.isEmpty
                ? "ffmpeg waveform extraction failed (exit \(code))."
                : "ffmpeg waveform extraction failed (\(code)): \(detail)"
        }
    }
}

/// Fast, cancellation-safe windowed PCM peak extractor supporting:
/// 1. Zero-subprocess direct byte-offset seeking into a cached 16 kHz mono WAV (`stage15/audio.wav`), and
/// 2. On-demand 8 kHz mono `s16le` FFmpeg pipe extraction (`~80 KB` in `< 50 ms`) when no WAV exists yet.
public enum AudioWaveformExtractor: Sendable {
    public static let defaultBucketCount: Int = 260
    public static let defaultPaddingMs: Int = 3_000

    /// Computes a clean 8–10 s window around `[cueStartMs, cueEndMs]` clamped to media bounds.
    public static func computeWindowRange(
        cueStartMs: Int,
        cueEndMs: Int,
        mediaDurationMs: Int? = nil,
        paddingMs: Int = defaultPaddingMs
    ) -> (startMs: Int, endMs: Int) {
        let safeStart = max(0, cueStartMs)
        let safeEnd = max(safeStart + 200, cueEndMs)
        let pad = max(1_000, paddingMs)

        var winStart = max(0, safeStart - pad)
        var winEnd = safeEnd + pad

        // Ensure at least an 8-second window for comfortable visual context
        let minSpan = 8_000
        if winEnd - winStart < minSpan {
            let deficit = minSpan - (winEnd - winStart)
            let before = min(winStart, deficit / 2)
            winStart = max(0, winStart - before)
            winEnd = winStart + minSpan
        }

        if let dur = mediaDurationMs, dur > 0 {
            if winEnd > dur {
                let overflow = winEnd - dur
                winEnd = dur
                winStart = max(0, winStart - overflow)
            }
            if winEnd <= winStart {
                winEnd = max(winStart + 1_000, dur)
            }
        }

        return (winStart, winEnd)
    }

    /// Downsamples raw little-endian 16-bit signed PCM (`s16le`) bytes into `bucketCount` normalized peaks (`0...1`).
    public static func downsampleInt16PCM(
        data: Data,
        channels: Int = 1,
        bucketCount: Int = defaultBucketCount
    ) -> [Float] {
        let ch = max(1, channels)
        let bytesPerFrame = 2 * ch
        let totalFrames = data.count / bytesPerFrame
        let count = max(16, bucketCount)
        guard totalFrames > 0 else {
            return Array(repeating: 0, count: count)
        }

        var rawPeaks = Array(repeating: Float(0), count: count)
        let framesPerBucket = Double(totalFrames) / Double(count)

        data.withUnsafeBytes { rawBuffer in
            let bytes = rawBuffer.bindMemory(to: UInt8.self)
            for b in 0..<count {
                let fStart = Int((Double(b) * framesPerBucket).rounded(.down))
                let fEnd = min(totalFrames, max(fStart + 1, Int((Double(b + 1) * framesPerBucket).rounded(.down))))
                guard fStart < fEnd else { continue }

                var maxAbs: Int32 = 0
                for frame in fStart..<fEnd {
                    let base = frame * bytesPerFrame
                    // Read first channel (or max across channels) safely without alignment assumptions
                    for c in 0..<ch {
                        let off = base + c * 2
                        guard off + 1 < bytes.count else { break }
                        let lo = UInt16(bytes[off])
                        let hi = UInt16(bytes[off + 1]) << 8
                        let sample = Int16(bitPattern: lo | hi)
                        let mag = abs(Int32(sample))
                        if mag > maxAbs {
                            maxAbs = mag
                        }
                    }
                }
                rawPeaks[b] = Float(maxAbs) / 32768.0
            }
        }

        // Gently boost quiet dialogue windows so speech envelopes remain visually clear while pure silence stays flat
        let globalMax = rawPeaks.max() ?? 0
        if globalMax > 0.025 && globalMax < 0.85 {
            let gain = min(4.0, 0.92 / globalMax)
            for i in rawPeaks.indices {
                rawPeaks[i] = min(1.0, rawPeaks[i] * gain)
            }
        }
        return rawPeaks
    }

    /// Fast path (zero subprocess): seeks directly into a cached PCM WAV file and reads only `[windowStartMs, windowEndMs]`.
    public static func extractFromCachedWAV(
        wavURL: URL,
        windowStartMs: Int,
        windowEndMs: Int,
        bucketCount: Int = defaultBucketCount
    ) throws -> AudioWaveformWindow {
        try Task.checkCancellation()
        let handle = try FileHandle(forReadingFrom: wavURL)
        defer { try? handle.close() }

        guard let headerData = try handle.read(upToCount: 4096), headerData.count >= 44 else {
            throw AudioWaveformExtractionError.invalidWAVHeader
        }
        let info = try parseWAVHeader(headerData)

        let bytesPerSample = max(1, info.bitsPerSample / 8)
        let bytesPerFrame = info.channels * bytesPerSample
        guard info.bitsPerSample == 16, info.sampleRate > 0, bytesPerFrame > 0 else {
            throw AudioWaveformExtractionError.invalidWAVHeader
        }

        let startFrame = max(0, Int((Double(max(0, windowStartMs)) / 1000.0) * Double(info.sampleRate)))
        let endFrame = max(startFrame + 1, Int((Double(max(windowStartMs + 1, windowEndMs)) / 1000.0) * Double(info.sampleRate)))
        let startByteOffset = UInt64(startFrame * bytesPerFrame)
        let requestedBytes = (endFrame - startFrame) * bytesPerFrame

        let clampedOffset = min(startByteOffset, UInt64(info.dataSize))
        let availableBytes = max(0, Int(UInt64(info.dataSize) - clampedOffset))
        let readCount = min(requestedBytes, availableBytes)

        try Task.checkCancellation()
        let pcmData: Data
        if readCount > 0 {
            try handle.seek(toOffset: UInt64(info.dataOffset) + clampedOffset)
            pcmData = (try handle.read(upToCount: readCount)) ?? Data()
        } else {
            pcmData = Data()
        }

        try Task.checkCancellation()
        let count = max(16, bucketCount)
        let peaks = downsampleInt16PCM(data: pcmData, channels: info.channels, bucketCount: count)
        let durMs = max(1, windowEndMs - windowStartMs)
        return AudioWaveformWindow(
            windowStartMs: windowStartMs,
            windowEndMs: windowEndMs,
            peaks: peaks,
            bucketDurationMs: Double(durMs) / Double(count),
            sourceKind: .cachedWAV
        )
    }

    /// On-demand FFmpeg path: extracts only the requested 8–10 s slice as 8 kHz mono `s16le` via stdout pipe.
    /// Automatically terminates `ffmpeg` immediately if the calling Task is cancelled during rapid row stepping.
    public static func extractViaFFmpeg(
        ffmpegPath: String,
        mediaURL: URL,
        audioTrackIndex: Int = 0,
        windowStartMs: Int,
        windowEndMs: Int,
        bucketCount: Int = defaultBucketCount
    ) async throws -> AudioWaveformWindow {
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath) else {
            throw AudioWaveformExtractionError.missingFFmpeg
        }
        guard FileManager.default.fileExists(atPath: mediaURL.path) else {
            throw AudioWaveformExtractionError.missingMedia
        }

        let startSec = Double(max(0, windowStartMs)) / 1000.0
        let durSec = max(0.5, Double(max(500, windowEndMs - windowStartMs)) / 1000.0)
        let safeTrack = max(0, audioTrackIndex)

        let args = [
            "-hide_banner",
            "-loglevel", "error",
            "-ss", String(format: "%.3f", startSec),
            "-t", String(format: "%.3f", durSec),
            "-nostdin", "-protocol_whitelist", "file,pipe",
            "-i", mediaURL.path,
            "-map", "0:a:\(safeTrack)?",
            "-vn", "-sn", "-dn",
            "-ac", "1",
            "-ar", "8000",
            "-f", "s16le",
            "pipe:1",
        ]

        let output = try await LocalProcessBox().run(executable: ffmpegPath, arguments: args)
        guard output.status == 0, !output.stdout.isEmpty else {
            throw AudioWaveformExtractionError.ffmpegFailed(
                output.status, String(decoding: output.stderr, as: UTF8.self)
            )
        }
        let pcmData = output.stdout
        try Task.checkCancellation()
        let count = max(16, bucketCount)
        let peaks = downsampleInt16PCM(data: pcmData, channels: 1, bucketCount: count)
        let durMs = max(1, windowEndMs - windowStartMs)
        return AudioWaveformWindow(
            windowStartMs: windowStartMs,
            windowEndMs: windowEndMs,
            peaks: peaks,
            bucketDurationMs: Double(durMs) / Double(count),
            sourceKind: .ffmpegSlice
        )
    }

    // MARK: - 12-6b Mono PCM Window Reads (Detailed / Super Detailed + Spectrogram)

    /// Byte-offset seek into a cached 16-bit PCM WAV, returning mono `-1...1` floats (channels averaged).
    public static func readCachedWAVSamples(
        wavURL: URL,
        windowStartMs: Int,
        windowEndMs: Int
    ) throws -> (samples: [Float], sampleRate: Int) {
        try Task.checkCancellation()
        let handle = try FileHandle(forReadingFrom: wavURL)
        defer { try? handle.close() }
        guard let headerData = try handle.read(upToCount: 4096), headerData.count >= 44 else {
            throw AudioWaveformExtractionError.invalidWAVHeader
        }
        let info = try parseWAVHeader(headerData)
        let bytesPerFrame = info.channels * 2
        guard info.bitsPerSample == 16, info.sampleRate > 0, info.channels > 0 else {
            throw AudioWaveformExtractionError.invalidWAVHeader
        }
        let startFrame = Int(Double(max(0, windowStartMs)) / 1000 * Double(info.sampleRate))
        let endFrame = max(startFrame + 1, Int(Double(max(windowStartMs + 1, windowEndMs)) / 1000 * Double(info.sampleRate)))
        let offset = min(UInt64(startFrame * bytesPerFrame), UInt64(info.dataSize))
        let readCount = min((endFrame - startFrame) * bytesPerFrame, max(0, Int(UInt64(info.dataSize) - offset)))
        guard readCount > 0 else { return ([], info.sampleRate) }
        try handle.seek(toOffset: UInt64(info.dataOffset) + offset)
        let data = (try handle.read(upToCount: readCount)) ?? Data()
        try Task.checkCancellation()
        return (monoFloats(fromInt16LE: data, channels: info.channels), info.sampleRate)
    }

    /// On-demand padded PCM slice as mono `s16le` at `sampleRate` over a stdout pipe (cancellable).
    public static func extractPCMViaFFmpeg(
        ffmpegPath: String,
        mediaURL: URL,
        audioTrackIndex: Int = 0,
        windowStartMs: Int,
        windowEndMs: Int,
        sampleRate: Int = 16_000
    ) async throws -> [Float] {
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath) else {
            throw AudioWaveformExtractionError.missingFFmpeg
        }
        guard FileManager.default.fileExists(atPath: mediaURL.path) else {
            throw AudioWaveformExtractionError.missingMedia
        }
        let startSec = Double(max(0, windowStartMs)) / 1000
        let durSec = Double(max(100, windowEndMs - windowStartMs)) / 1000
        let args = [
            "-hide_banner", "-loglevel", "error",
            "-ss", String(format: "%.3f", startSec),
            "-t", String(format: "%.3f", durSec),
            "-nostdin", "-protocol_whitelist", "file,pipe",
            "-i", mediaURL.path,
            "-map", "0:a:\(max(0, audioTrackIndex))?",
            "-vn", "-sn", "-dn",
            "-ac", "1",
            "-ar", String(max(8_000, sampleRate)),
            "-f", "s16le",
            "pipe:1",
        ]
        let output = try await LocalProcessBox().run(executable: ffmpegPath, arguments: args)
        guard output.status == 0, !output.stdout.isEmpty else {
            throw AudioWaveformExtractionError.ffmpegFailed(output.status, String(decoding: output.stderr, as: UTF8.self))
        }
        try Task.checkCancellation()
        return monoFloats(fromInt16LE: output.stdout, channels: 1)
    }

    /// Interleaved little-endian `s16le` bytes → mono `-1...1` floats via `vDSP`.
    public static func monoFloats(fromInt16LE data: Data, channels: Int) -> [Float] {
        let ch = max(1, channels)
        let sampleCount = data.count / 2
        let frames = sampleCount / ch
        guard frames > 0 else { return [] }
        var ints = [Int16](repeating: 0, count: frames * ch)
        ints.withUnsafeMutableBytes { destination in
            data.withUnsafeBytes { source in
                destination.copyMemory(from: UnsafeRawBufferPointer(rebasing: source[0..<(frames * ch * 2)]))
            }
        }
        var floats = [Float](repeating: 0, count: frames * ch)
        vDSP.convertElements(of: ints, to: &floats)
        if ch == 1 {
            vDSP.multiply(1 / 32_768, floats, result: &floats)
            return floats
        }
        var mono = [Float](repeating: 0, count: frames)
        for frame in 0..<frames {
            var sum: Float = 0
            for c in 0..<ch { sum += floats[frame * ch + c] }
            mono[frame] = sum / Float(ch) / 32_768
        }
        return mono
    }

    /// Linear resample used when a cached WAV is not already 16 kHz.
    public static func resampleLinear(_ samples: [Float], from source: Int, to target: Int) -> [Float] {
        guard source > 0, target > 0, source != target, samples.count > 1 else { return samples }
        let count = max(1, Int((Double(samples.count) * Double(target) / Double(source)).rounded()))
        let step = Double(source) / Double(target)
        var out = [Float](repeating: 0, count: count)
        for index in 0..<count {
            let position = Double(index) * step
            let i0 = min(samples.count - 1, Int(position))
            let i1 = min(samples.count - 1, i0 + 1)
            let frac = Float(position - Double(i0))
            out[index] = samples[i0] + (samples[i1] - samples[i0]) * frac
        }
        return out
    }

    // MARK: - WAV Chunk Parser

    private struct WAVHeaderInfo {
        let channels: Int
        let sampleRate: Int
        let bitsPerSample: Int
        let dataOffset: Int
        let dataSize: Int
    }

    private static func parseWAVHeader(_ data: Data) throws -> WAVHeaderInfo {
        guard data.count >= 44 else { throw AudioWaveformExtractionError.invalidWAVHeader }
        let riff = String(decoding: data[0..<4], as: UTF8.self)
        let wave = String(decoding: data[8..<12], as: UTF8.self)
        guard riff == "RIFF" && wave == "WAVE" else {
            throw AudioWaveformExtractionError.invalidWAVHeader
        }

        var offset = 12
        var channels = 1
        var sampleRate = 16_000
        var bitsPerSample = 16
        var foundFmt = false
        var dataOffset = 44
        var dataSize = 0
        var foundData = false

        while offset + 8 <= data.count {
            let chunkID = String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
            let chunkSize = Int(readUInt32LE(data, at: offset + 4))
            let bodyStart = offset + 8

            if chunkID == "fmt " && bodyStart + 16 <= data.count {
                channels = Int(readUInt16LE(data, at: bodyStart + 2))
                sampleRate = Int(readUInt32LE(data, at: bodyStart + 4))
                bitsPerSample = Int(readUInt16LE(data, at: bodyStart + 14))
                foundFmt = true
            } else if chunkID == "data" {
                dataOffset = bodyStart
                dataSize = chunkSize
                foundData = true
                break
            }

            let paddedSize = chunkSize + (chunkSize % 2)
            if paddedSize < 0 || bodyStart + paddedSize <= offset { break }
            offset = bodyStart + paddedSize
        }

        guard foundFmt && foundData else {
            throw AudioWaveformExtractionError.invalidWAVHeader
        }
        return WAVHeaderInfo(
            channels: channels,
            sampleRate: sampleRate,
            bitsPerSample: bitsPerSample,
            dataOffset: dataOffset,
            dataSize: dataSize
        )
    }

    private static func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}

/// Bounded in-memory LRU cache (default 24 windows) for extracted audio waveform cue windows.
public actor AudioWaveformWindowCache {
    public struct CacheKey: Hashable, Sendable {
        public var mediaPath: String
        public var audioTrackIndex: Int
        public var windowStartMs: Int
        public var windowEndMs: Int
        public var bucketCount: Int

        public init(
            mediaPath: String,
            audioTrackIndex: Int,
            windowStartMs: Int,
            windowEndMs: Int,
            bucketCount: Int
        ) {
            self.mediaPath = mediaPath
            self.audioTrackIndex = audioTrackIndex
            self.windowStartMs = windowStartMs
            self.windowEndMs = windowEndMs
            self.bucketCount = bucketCount
        }
    }

    private let capacity: Int
    private var storage: [CacheKey: AudioWaveformWindow] = [:]
    private var lruOrder: [CacheKey] = []

    public init(capacity: Int = 24) {
        self.capacity = max(4, capacity)
    }

    public func cachedWindow(for key: CacheKey) -> AudioWaveformWindow? {
        guard let value = storage[key] else { return nil }
        touch(key)
        return value
    }

    public func insert(_ window: AudioWaveformWindow, for key: CacheKey) {
        storage[key] = window
        touch(key)
        while lruOrder.count > capacity {
            let evicted = lruOrder.removeFirst()
            storage.removeValue(forKey: evicted)
        }
    }

    public func clear() {
        storage.removeAll()
        lruOrder.removeAll()
    }

    /// Resolves a cue's 8–10 s waveform window from cache, cached 16 kHz WAV (zero subprocess), or on-demand FFmpeg.
    public func loadWindow(
        cachedWavURL: URL?,
        videoURL: URL?,
        audioTrackIndex: Int = 0,
        ffmpegPath: String?,
        cueStartMs: Int,
        cueEndMs: Int,
        mediaDurationMs: Int? = nil,
        bucketCount: Int = AudioWaveformExtractor.defaultBucketCount
    ) async throws -> AudioWaveformWindow {
        try Task.checkCancellation()

        let range = AudioWaveformExtractor.computeWindowRange(
            cueStartMs: cueStartMs,
            cueEndMs: cueEndMs,
            mediaDurationMs: mediaDurationMs
        )

        let hasCachedWAV = cachedWavURL.map { AudioTrackExtractor.isValidWaveFile(at: $0) } ?? false
        let mediaIdentity: String
        if hasCachedWAV, let wavPath = cachedWavURL?.path {
            mediaIdentity = "wav:\(wavPath)"
        } else if let vidPath = videoURL?.path {
            mediaIdentity = "vid:\(vidPath)"
        } else {
            throw AudioWaveformExtractionError.missingMedia
        }

        let key = CacheKey(
            mediaPath: mediaIdentity,
            audioTrackIndex: hasCachedWAV ? 0 : max(0, audioTrackIndex),
            windowStartMs: range.startMs,
            windowEndMs: range.endMs,
            bucketCount: bucketCount
        )

        if let hit = cachedWindow(for: key) {
            return hit
        }

        let extracted: AudioWaveformWindow
        if hasCachedWAV, let wavURL = cachedWavURL {
            extracted = try AudioWaveformExtractor.extractFromCachedWAV(
                wavURL: wavURL,
                windowStartMs: range.startMs,
                windowEndMs: range.endMs,
                bucketCount: bucketCount
            )
        } else if let videoURL, let ffmpegPath {
            extracted = try await AudioWaveformExtractor.extractViaFFmpeg(
                ffmpegPath: ffmpegPath,
                mediaURL: videoURL,
                audioTrackIndex: audioTrackIndex,
                windowStartMs: range.startMs,
                windowEndMs: range.endMs,
                bucketCount: bucketCount
            )
        } else if videoURL != nil {
            throw AudioWaveformExtractionError.missingFFmpeg
        } else {
            throw AudioWaveformExtractionError.missingMedia
        }

        insert(extracted, for: key)
        return extracted
    }

    private func touch(_ key: CacheKey) {
        if let idx = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(key)
    }
}
