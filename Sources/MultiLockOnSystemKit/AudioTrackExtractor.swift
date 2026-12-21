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
            "-ac", "1",
            "-ar", "16000",
            "-c:a", "pcm_s16le",
            outputWavPath,
        ]
    }

    public static func sourceID(videoPath: String, track: Int) -> String {
        "\(track)\n\(videoPath)"
    }

    public static func matchesSource(_ wav: URL, videoPath: String, track: Int) -> Bool {
        let marker = wav.deletingLastPathComponent().appending(path: "audio.source")
        guard let data = try? SafeFiles.read(marker, limit: 64 * 1024),
              String(decoding: data, as: UTF8.self) == sourceID(videoPath: videoPath, track: track)
        else { return false }
        return SafeFiles.regular(wav, limit: Int.max) && isValidWaveFile(at: wav)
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

        let args = extractWavArguments(
            videoPath: videoPath,
            audioTrackIndex: audioTrackIndex,
            outputWavPath: outputWavURL.path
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

        guard process.terminationStatus == 0 else {
            let detail = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw AudioTrackExtractionError.ffmpegFailed(process.terminationStatus, detail)
        }

        guard isValidWaveFile(at: outputWavURL) else {
            throw AudioTrackExtractionError.invalidOutputWAV
        }

        return outputWavURL
    }

    package static func localEnvironment(_ environment: [String: String]) -> [String: String] {
        let allowed = ["PATH", "HOME", "TMPDIR", "LANG", "LC_ALL", "LC_CTYPE", "LC_MESSAGES", "TZ"]
        return environment.filter { allowed.contains($0.key) }
    }
}
