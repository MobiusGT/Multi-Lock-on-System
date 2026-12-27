import Foundation

/// Errors raised while extracting an audio track into 16 kHz mono PCM WAV for Stage 1.5 STT.
public enum AudioTrackExtractionError: Error, LocalizedError, Sendable {
    case missingFFmpeg
    case missingSourceVideo(String)
    case ffmpegFailed(Int32, String)
    case invalidOutputWAV

    public var errorDescription: String? {
        switch self {
        case .missingFFmpeg:
            "Install or locate ffmpeg in Settings > Dependencies to extract audio for Stage 1.5."
        case .missingSourceVideo(let path):
            "Source video not found at \(path)."
        case .ffmpegFailed(let code, let detail):
            detail.isEmpty
                ? "ffmpeg audio extraction failed with exit status \(code)."
                : "ffmpeg audio extraction failed (\(code)): \(detail)"
        case .invalidOutputWAV:
            "Extracted audio WAV file was empty or malformed."
        }
    }
}

/// Builds and runs deterministic `ffmpeg` audio extraction commands mapping `selectedAudioTrackIndex`
/// (`-map 0:a:<idx>`) into 16 kHz mono 16-bit PCM WAV under `jobs/<jobID>/stage15/audio.wav`.
public enum AudioTrackExtractor: Sendable {
    public static let japaneseDefaultMLXModel = ASRModelCapabilities.kotobaV22RepoID
    public static let multilingualFallbackMLXModel = ASRModelCapabilities.whisperLargeV3TurboRepoID

    /// Recommends the best local Apple Silicon ASR model for the show's source language:
    /// Japanese audio defaults to `kotoba-tech/kotoba-whisper-v2.2`; all other languages use `whisper-large-v3-turbo`.
    public static func recommendedMLXWhisperModel(for sourceLanguage: String) -> String {
        if ISO639Language.canonical(sourceLanguage) == "jpn" {
            return japaneseDefaultMLXModel
        }
        return multilingualFallbackMLXModel
    }

    /// Maps ISO 639-2/3 codes (e.g. `jpn`, `zho`, `kor`, `eng`) to Whisper's 2-letter language codes.
    public static func whisperLanguageCode(for sourceLanguage: String) -> String {
        switch ISO639Language.canonical(sourceLanguage) {
        case "jpn": "ja"
        case "zho": "zh"
        case "kor": "ko"
        case "eng": "en"
        case "spa": "es"
        case "fra": "fr"
        case "deu": "de"
        case "ita": "it"
        case "por": "pt"
        case "rus": "ru"
        default:
            String(sourceLanguage.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().prefix(2))
        }
    }

    /// Builds exact `ffmpeg` arguments extracting audio stream `0:a:<audioTrackIndex>` to 16 kHz mono PCM WAV.
    public static func extractWavArguments(
        videoPath: String,
        audioTrackIndex: Int,
        outputWavPath: String
    ) -> [String] {
        let safeIndex = max(0, audioTrackIndex)
        return [
            "-hide_banner",
            "-loglevel", "error",
            "-y",
            "-nostdin", "-protocol_whitelist", "file",
            "-i", videoPath,
            "-map", "0:a:\(safeIndex)",
            "-vn", "-sn", "-dn",
            "-af", "aresample=async=1:first_pts=0",
            "-ac", "1",
            "-ar", "16000",
            "-c:a", "pcm_s16le",
            outputWavPath,
        ]
    }

    public static func sourceID(videoPath: String, track: Int) -> String {
        "v2\n\(track)\n\(videoPath)"
    }

    public static let vocalStemDirectoryMarkerFileName = "vocal_stem.source"

    public static func matchesSource(_ wav: URL, videoPath: String, track: Int) -> Bool {
        let marker = wav.deletingLastPathComponent().appending(path: "audio.source")
        guard let data = try? SafeFiles.read(marker, limit: 64 * 1024),
              String(decoding: data, as: UTF8.self) == sourceID(videoPath: videoPath, track: track)
        else { return false }
        return SafeFiles.regular(wav, limit: Int.max) && isValidWaveFile(at: wav)
    }

    /// Computes a deterministic fingerprint for the audio input backing cached `vocal_isolated` stems
    /// (combining video path + track index with the input WAV's canonical path, byte size, and mtime).
    public static func vocalStemSourceFingerprint(
        inputWavURL: URL,
        videoPath: String? = nil,
        track: Int? = nil
    ) -> String {
        let stdPath = inputWavURL.standardizedFileURL.path
        let attrs = try? FileManager.default.attributesOfItem(atPath: stdPath)
        let byteSize = (attrs?[.size] as? NSNumber)?.int64Value ?? -1
        let mtimeMs = ((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0) * 1000.0
        let trackPart = track.map(String.init) ?? ""
        let videoPart = videoPath ?? ""
        return "v1\n\(trackPart)\n\(videoPart)\n\(stdPath)\n\(byteSize)\n\(Int64(mtimeMs.rounded()))"
    }

    public static func vocalStemMarkerURL(for stemWavURL: URL) -> URL {
        stemWavURL.deletingLastPathComponent()
            .appending(path: "\(stemWavURL.lastPathComponent).source", directoryHint: .notDirectory)
    }

    public static func vocalIsolatedDirectoryMarkerURL(in directory: URL) -> URL {
        directory.appending(path: vocalStemDirectoryMarkerFileName, directoryHint: .notDirectory)
    }

    /// Verifies that a cached vocal stem WAV exists, is a valid RIFF/WAVE file, and matches its source fingerprint.
    public static func matchesVocalStemSource(
        _ stemWavURL: URL,
        expectedFingerprint: String
    ) -> Bool {
        guard !expectedFingerprint.isEmpty else { return false }
        let marker = vocalStemMarkerURL(for: stemWavURL)
        guard let data = try? SafeFiles.read(marker, limit: 64 * 1024),
              String(decoding: data, as: UTF8.self) == expectedFingerprint
        else { return false }
        return SafeFiles.regular(stemWavURL, limit: Int.max) && isValidWaveFile(at: stemWavURL)
    }

    public static func writeVocalStemSourceMarker(
        for stemWavURL: URL,
        fingerprint: String
    ) throws {
        let marker = vocalStemMarkerURL(for: stemWavURL)
        try FileManager.default.createDirectory(
            at: marker.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try fingerprint.write(to: marker, atomically: true, encoding: .utf8)
    }

    public static func matchesVocalIsolatedDirectory(
        _ directory: URL,
        expectedFingerprint: String
    ) -> Bool {
        guard !expectedFingerprint.isEmpty else { return false }
        let marker = vocalIsolatedDirectoryMarkerURL(in: directory)
        guard let data = try? SafeFiles.read(marker, limit: 64 * 1024),
              String(decoding: data, as: UTF8.self) == expectedFingerprint
        else { return false }
        return true
    }

    public static func writeVocalIsolatedDirectoryMarker(
        in directory: URL,
        fingerprint: String
    ) throws {
        let marker = vocalIsolatedDirectoryMarkerURL(in: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try fingerprint.write(to: marker, atomically: true, encoding: .utf8)
    }

    /// Removes stale cached stems and markers from a `vocal_isolated` directory.
    public static func invalidateVocalIsolatedDirectory(_ directory: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return }
        try? fm.removeItem(at: directory)
    }

    /// Reads the duration in seconds of a RIFF/WAVE file from its `fmt ` and `data` headers in O(1).
    public static func waveDurationSeconds(at url: URL) -> Double? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let fileSizeU64 = try? handle.seekToEnd(), fileSizeU64 >= 44 else { return nil }
        let fileSize = Int(min(fileSizeU64, UInt64(Int.max)))
        try? handle.seek(toOffset: 0)
        guard let riff = try? handle.read(upToCount: 12),
              riff.count == 12,
              riff.prefix(4) == Data("RIFF".utf8),
              riff.subdata(in: 8..<12) == Data("WAVE".utf8)
        else { return nil }

        var offset = 12
        var byteRate: UInt32 = 0
        var dataSize: UInt32 = 0
        var foundData = false

        func readLE32(_ d: Data, at i: Int) -> UInt32 {
            UInt32(d[d.startIndex + i])
                | (UInt32(d[d.startIndex + i + 1]) << 8)
                | (UInt32(d[d.startIndex + i + 2]) << 16)
                | (UInt32(d[d.startIndex + i + 3]) << 24)
        }

        while offset + 8 <= fileSize {
            try? handle.seek(toOffset: UInt64(offset))
            guard let chunk = try? handle.read(upToCount: 8), chunk.count == 8 else { break }
            let id = String(data: chunk.subdata(in: 0..<4), encoding: .ascii) ?? ""
            let size = Int(readLE32(chunk, at: 4))
            let bodyStart = offset + 8
            let bodyEnd = min(fileSize, bodyStart + size)
            if id == "fmt " && bodyEnd - bodyStart >= 16 {
                guard let fmt = try? handle.read(upToCount: 16), fmt.count == 16 else { break }
                byteRate = readLE32(fmt, at: 8)
            } else if id == "data" {
                dataSize = UInt32(max(0, bodyEnd - bodyStart))
                foundData = true
                break
            }
            offset = bodyStart + size + (size % 2)
        }

        guard foundData, byteRate > 0 else { return nil }
        return Double(dataSize) / Double(byteRate)
    }

    /// Sample-accurately slices `[startMs, endMs]` from a PCM RIFF/WAVE file into a standalone WAV
    /// anchored to original PCM sample positions, returning the exact sliced `(actualStartMs, actualEndMs)`.
    public static func slicePCM16Wave(
        from wavURL: URL,
        startMs: Int,
        endMs: Int,
        to outputURL: URL
    ) throws -> (actualStartMs: Int, actualEndMs: Int)? {
        guard endMs > startMs, let handle = try? FileHandle(forReadingFrom: wavURL) else { return nil }
        defer { try? handle.close() }
        guard let fileSizeU64 = try? handle.seekToEnd(), fileSizeU64 >= 44 else { return nil }
        let fileSize = Int(min(fileSizeU64, UInt64(Int.max)))
        try handle.seek(toOffset: 0)
        guard let riff = try handle.read(upToCount: 12),
              riff.count == 12,
              riff.prefix(4) == Data("RIFF".utf8),
              riff.subdata(in: 8..<12) == Data("WAVE".utf8)
        else { return nil }

        func readLE16(_ d: Data, at i: Int) -> UInt16 {
            UInt16(d[d.startIndex + i]) | (UInt16(d[d.startIndex + i + 1]) << 8)
        }
        func readLE32(_ d: Data, at i: Int) -> UInt32 {
            UInt32(d[d.startIndex + i])
                | (UInt32(d[d.startIndex + i + 1]) << 8)
                | (UInt32(d[d.startIndex + i + 2]) << 16)
                | (UInt32(d[d.startIndex + i + 3]) << 24)
        }

        var offset = 12
        var channels: UInt16 = 0
        var sampleRate: UInt32 = 0
        var bitsPerSample: UInt16 = 0
        var blockAlign: UInt16 = 0
        var dataOffset = 0
        var dataSize = 0
        var foundFmt = false
        var foundData = false

        while offset + 8 <= fileSize {
            try handle.seek(toOffset: UInt64(offset))
            guard let chunk = try handle.read(upToCount: 8), chunk.count == 8 else { break }
            let id = String(data: chunk.subdata(in: 0..<4), encoding: .ascii) ?? ""
            let size = Int(readLE32(chunk, at: 4))
            let bodyStart = offset + 8
            let bodyEnd = min(fileSize, bodyStart + size)
            if id == "fmt " && bodyEnd - bodyStart >= 16 {
                guard let fmt = try handle.read(upToCount: 16), fmt.count == 16 else { break }
                let audioFormat = readLE16(fmt, at: 0)
                guard audioFormat == 1 else { return nil }
                channels = readLE16(fmt, at: 2)
                sampleRate = readLE32(fmt, at: 4)
                blockAlign = readLE16(fmt, at: 12)
                bitsPerSample = readLE16(fmt, at: 14)
                foundFmt = true
            } else if id == "data" {
                dataOffset = bodyStart
                dataSize = max(0, bodyEnd - bodyStart)
                foundData = true
                break
            }
            offset = bodyStart + size + (size % 2)
        }

        let frameBytes = Int(blockAlign)
        let expectedBlockAlign = Int(channels) * Int(bitsPerSample / 8)
        guard foundFmt, foundData, sampleRate > 0, channels > 0, bitsPerSample >= 8, bitsPerSample % 8 == 0,
              frameBytes > 0, frameBytes == expectedBlockAlign, dataSize >= frameBytes
        else { return nil }
        let totalFrames = dataSize / frameBytes
        let clampedStartMs = max(0, startMs)
        let clampedEndMs = max(clampedStartMs, endMs)
        let startFrame = max(0, min(totalFrames, Int((Double(clampedStartMs) * Double(sampleRate) / 1_000.0).rounded())))
        let endFrame = max(startFrame, min(totalFrames, Int((Double(clampedEndMs) * Double(sampleRate) / 1_000.0).rounded())))
        guard endFrame > startFrame else { return nil }

        let byteCount = (endFrame - startFrame) * frameBytes
        try handle.seek(toOffset: UInt64(dataOffset + startFrame * frameBytes))
        guard let rawPCM = try handle.read(upToCount: byteCount), !rawPCM.isEmpty else { return nil }
        let alignedFrames = rawPCM.count / frameBytes
        guard alignedFrames > 0 else { return nil }
        let pcm = alignedFrames * frameBytes == rawPCM.count ? rawPCM : rawPCM.prefix(alignedFrames * frameBytes)

        var wav = Data()
        wav.reserveCapacity(44 + pcm.count)
        func appendLE16(_ v: UInt16) {
            wav.append(UInt8(v & 0xFF))
            wav.append(UInt8((v >> 8) & 0xFF))
        }
        func appendLE32(_ v: UInt32) {
            wav.append(UInt8(v & 0xFF))
            wav.append(UInt8((v >> 8) & 0xFF))
            wav.append(UInt8((v >> 16) & 0xFF))
            wav.append(UInt8((v >> 24) & 0xFF))
        }
        let pcmCount = UInt32(pcm.count)
        let byteRate = sampleRate * UInt32(frameBytes)
        wav.append(contentsOf: "RIFF".utf8)
        appendLE32(36 + pcmCount)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        appendLE32(16)
        appendLE16(1) // PCM
        appendLE16(channels)
        appendLE32(sampleRate)
        appendLE32(byteRate)
        appendLE16(blockAlign)
        appendLE16(bitsPerSample)
        wav.append(contentsOf: "data".utf8)
        appendLE32(pcmCount)
        wav.append(pcm)

        try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try wav.write(to: outputURL, options: .atomic)
        let actualStartMs = Int((Double(startFrame) * 1_000.0 / Double(sampleRate)).rounded())
        let actualEndMs = Int((Double(startFrame + alignedFrames) * 1_000.0 / Double(sampleRate)).rounded())
        return (actualStartMs, actualEndMs)
    }

    /// Computes a duration-scaled deadline in seconds for vocal separation / Auto-Time alignment,
    /// keeping a sensible minimum floor (600 s with vocal isolation, 180 s without) while scaling
    /// proportionally for long episodes and feature films.
    public static func autoTimeTimeoutSeconds(
        audioDurationSeconds: Double,
        isolatesVocals: Bool
    ) -> Int {
        let safeDuration = audioDurationSeconds.isFinite ? max(0, audioDurationSeconds) : 0
        let raw: Double = if isolatesVocals {
            max(600.0, 180.0 + safeDuration * 0.75)
        } else {
            max(180.0, 120.0 + safeDuration * 0.10)
        }
        return min(14_400, Int(raw.rounded(.up)))
    }

    /// Verifies that a file on disk begins with a valid `RIFF....WAVE` header and has PCM payload bytes.
    public static func isValidWaveFile(at url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 44), header.count >= 44 else { return false }
        let riff = Data("RIFF".utf8)
        let wave = Data("WAVE".utf8)
        guard header.prefix(4) == riff, header.subdata(in: 8..<12) == wave else { return false }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue ?? 0
        return fileSize > 44
    }

    /// Extracts the selected audio track synchronously (call from a background/detached task) into `outputWavURL`.
    public static func extractWav(
        ffmpegPath: String,
        videoPath: String,
        audioTrackIndex: Int,
        outputWavURL: URL,
        onProcessStarted: (@Sendable (Process) -> Void)? = nil,
        onProcessFinished: (@Sendable (Process) -> Void)? = nil
    ) throws -> URL {
        guard FileManager.default.isExecutableFile(atPath: ffmpegPath) else {
            throw AudioTrackExtractionError.missingFFmpeg
        }
        guard FileManager.default.fileExists(atPath: videoPath) else {
            throw AudioTrackExtractionError.missingSourceVideo(videoPath)
        }

        let parent = outputWavURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)

        let tempWavURL = parent.appending(
            path: ".\(outputWavURL.lastPathComponent).tmp-\(UUID().uuidString).wav",
            directoryHint: .notDirectory
        )
        var committed = false
        defer {
            if !committed {
                try? FileManager.default.removeItem(at: tempWavURL)
            }
        }

        let args = extractWavArguments(
            videoPath: videoPath,
            audioTrackIndex: audioTrackIndex,
            outputWavPath: tempWavURL.path
        )

        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpegPath)
        process.arguments = args
        process.environment = localEnvironment(ProcessInfo.processInfo.environment)
        let errPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errPipe

        try process.run()
        onProcessStarted?(process)
        defer {
            if process.isRunning {
                process.terminate()
            }
            onProcessFinished?(process)
        }
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        try Task.checkCancellation()

        guard process.terminationStatus == 0 else {
            let detail = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw AudioTrackExtractionError.ffmpegFailed(process.terminationStatus, detail)
        }

        guard isValidWaveFile(at: tempWavURL) else {
            throw AudioTrackExtractionError.invalidOutputWAV
        }

        let fm = FileManager.default
        if fm.fileExists(atPath: outputWavURL.path) {
            _ = try fm.replaceItemAt(outputWavURL, withItemAt: tempWavURL)
        } else {
            try fm.moveItem(at: tempWavURL, to: outputWavURL)
        }
        committed = true

        return outputWavURL
    }

    package static func localEnvironment(_ environment: [String: String]) -> [String: String] {
        let allowed = ["PATH", "HOME", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE", "LC_MESSAGES", "TZ"]
        return environment.filter { allowed.contains($0.key) }
    }
}
