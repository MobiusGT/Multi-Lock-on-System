import Foundation

public enum SoftsubExtractError: Error, LocalizedError, Sendable {
    case ffmpegMissing
    case extractionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .ffmpegMissing:
            "Install or locate ffmpeg in Settings > Dependencies to extract embedded subtitles."
        case .extractionFailed(let detail):
            "Could not extract embedded subtitle track: \(detail)"
        }
    }
}

/// Pure `ffmpeg` command builder and off-main extractor for embedded text softsubs (`ass`, `ssa`,
/// `subrip`, `webvtt`, `mov_text`) found in `.mkv` / `.mp4` containers.
public enum SoftsubExtractor: Sendable {
    /// Returns exact `ffmpeg` arguments: uses `-c:s copy` when the target extension matches native
    /// `.ass`/`.ssa`/`.srt`, and converts (`-c:s ass` / `-c:s srt`) for `mov_text`, `tx3g`, or `webvtt`.
    public static func ffmpegArguments(
        inputPath: String,
        track: SubtitleTrackInfo,
        outputPath: String
    ) -> [String] {
        let targetExt = URL(fileURLWithPath: outputPath).pathExtension.lowercased()
        let srcCodec = track.codecName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let codecArg: String
        if (targetExt == "ass" && (srcCodec == "ass" || srcCodec == "ssa"))
            || (targetExt == "ssa" && (srcCodec == "ssa" || srcCodec == "ass"))
            || (targetExt == "srt" && (srcCodec == "subrip" || srcCodec == "srt"))
        {
            codecArg = "copy"
        } else if targetExt == "ass" {
            codecArg = "ass"
        } else {
            codecArg = "srt"
        }

        return [
            "-y", "-v", "error",
            "-nostdin", "-protocol_whitelist", "file",
            "-i", inputPath,
            "-map", "0:s:\(max(0, track.subtitleIndex))",
            "-c:s", codecArg,
            outputPath,
        ]
    }

    public static func extract(
        ffmpegPath: String,
        inputPath: String,
        track: SubtitleTrackInfo,
        outputURL: URL
    ) throws -> URL {
        guard !ffmpegPath.isEmpty else {
            throw SoftsubExtractError.ffmpegMissing
        }
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: ffmpegPath)
        proc.arguments = ffmpegArguments(
            inputPath: inputPath,
            track: track,
            outputPath: outputURL.path
        )
        let errPipe = Pipe()
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe

        try proc.run()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0, FileManager.default.fileExists(atPath: outputURL.path) else {
            let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw SoftsubExtractError.extractionFailed(msg.isEmpty ? "ffmpeg exited with status \(proc.terminationStatus)" : msg)
        }
        return outputURL
    }
}
