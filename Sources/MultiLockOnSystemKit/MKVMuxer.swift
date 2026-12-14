import Darwin
import Foundation

/// Underlying CLI backend used to perform non-destructive Matroska (`.mkv`) muxing.
public enum MKVMuxEngine: String, Equatable, Codable, Sendable {
    case mkvmerge = "mkvmerge"
    case ffmpegFallback = "ffmpeg"

    public var displayLabel: String {
        switch self {
        case .mkvmerge: "mkvmerge (MKVToolNix)"
        case .ffmpegFallback: "ffmpeg (-c copy fallback)"
        }
    }
}

/// User-configured track flags, font attachments, and non-destructive destination URL for MKV muxing.
public struct MKVMuxOptions: Equatable, Sendable {
    public var trackTitle: String
    public var languageCode: String
    public var isDefaultTrack: Bool
    public var isForcedTrack: Bool
    public var fontAttachmentPaths: [String]
    public var outputURL: URL

    public init(
        trackTitle: String = "English (Multi Lock-on)",
        languageCode: String = "eng",
        isDefaultTrack: Bool = true,
        isForcedTrack: Bool = false,
        fontAttachmentPaths: [String] = [],
        outputURL: URL
    ) {
        self.trackTitle = trackTitle
        self.languageCode = languageCode
        self.isDefaultTrack = isDefaultTrack
        self.isForcedTrack = isForcedTrack
        self.fontAttachmentPaths = fontAttachmentPaths
        self.outputURL = outputURL
    }
}

/// Completed non-destructive MKV muxing summary.
public struct MKVMuxResult: Equatable, Sendable {
    public var outputURL: URL
    public var engineUsed: MKVMuxEngine
    public var attachedFontCount: Int

    public init(
        outputURL: URL,
        engineUsed: MKVMuxEngine,
        attachedFontCount: Int
    ) {
        self.outputURL = outputURL
        self.engineUsed = engineUsed
        self.attachedFontCount = attachedFontCount
    }
}

/// Actionable errors raised during MKV muxing.
public enum MKVMuxError: Error, LocalizedError, Equatable, Sendable {
    case missingSourceVideo(String)
    case missingSubtitleFile(String)
    case inPlaceOverwriteRefused(String)
    case noMuxerAvailable
    case muxFailed(engine: MKVMuxEngine, exitCode: Int32, detail: String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .missingSourceVideo(let path):
            "Source video file not found at '\(path)'."
        case .missingSubtitleFile(let path):
            "Exported subtitle file not found at '\(path)'."
        case .inPlaceOverwriteRefused(let path):
            "Refused to overwrite the original video file '\(path)'. Multi Lock-on System always writes a separate non-destructive .mkv copy."
        case .noMuxerAvailable:
            "Neither mkvmerge (mkvtoolnix) nor ffmpeg is installed. Install mkvtoolnix or ffmpeg in Settings > Dependencies."
        case .muxFailed(let engine, let code, let detail):
            detail.isEmpty
                ? "\(engine.displayLabel) failed with exit code \(code)."
                : "\(engine.displayLabel) failed (\(code)): \(detail)"
        case .cancelled:
            "MKV muxing was cancelled."
        }
    }
}

/// Non-destructive, lossless MKV subtitle & font muxer using `mkvmerge` (MKVToolNix) when installed,
/// with automatic `ffmpeg -c copy` fallback and cancellation-safe partial-file cleanup.
public enum MKVMuxer: Sendable {
    public static let supportedFontExtensions: Set<String> = ["ttf", "otf", "ttc"]

    /// Computes a safe non-destructive output path (`<stem>.muxed.mkv`) that can never equal `sourceVideoURL`.
    public static func defaultOutputURL(
        forSourceVideo sourceVideoURL: URL,
        inDirectory directory: URL,
        stem: String
    ) -> URL {
        let safeStem = stem
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = safeStem.isEmpty ? "video" : safeStem
        let primary = directory.appending(path: "\(base).muxed.mkv", directoryHint: .notDirectory)
        if isSameFilePath(primary, sourceVideoURL) {
            return directory.appending(path: "\(base).subtitled.mkv", directoryHint: .notDirectory)
        }
        return primary
    }

    /// Resolves standard Matroska font attachment MIME types for `.ttf`, `.otf`, and `.ttc`.
    public static func fontMIMEType(forPath path: String) -> String {
        switch URL(fileURLWithPath: path).pathExtension.lowercased() {
        case "ttf", "ttc": "application/x-truetype-font"
        case "otf": "application/vnd.ms-opentype"
        default: "application/octet-stream"
        }
    }

    /// Builds deterministic `mkvmerge` arguments preserving all existing video, audio, subtitle, chapter,
    /// and attachment streams while appending the new subtitle track and optional font attachments.
    public static func buildMkvmergeArguments(
        sourceVideoURL: URL,
        subtitleURL: URL,
        options: MKVMuxOptions,
        outputPathOverride: String? = nil
    ) -> [String] {
        let lang = normalizedLanguageCode(options.languageCode)
        let title = options.trackTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "English (Multi Lock-on)"
            : options.trackTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        var args: [String] = [
            "-o", outputPathOverride ?? options.outputURL.path,
            sourceVideoURL.path,
            "--language", "0:\(lang)",
            "--track-name", "0:\(title)",
            "--default-track-flag", "0:\(options.isDefaultTrack ? "yes" : "no")",
            "--forced-display-flag", "0:\(options.isForcedTrack ? "yes" : "no")",
            subtitleURL.path,
        ]

        for fontPath in deduplicatedFontPaths(options.fontAttachmentPaths) {
            args.append(contentsOf: [
                "--attachment-mime-type", fontMIMEType(forPath: fontPath),
                "--attach-file", fontPath,
            ])
        }
        return args
    }

    /// Builds deterministic `ffmpeg -c copy` fallback arguments when `mkvmerge` is not installed.
    public static func buildFFmpegFallbackArguments(
        sourceVideoURL: URL,
        subtitleURL: URL,
        existingSubtitleStreamCount: Int = 0,
        existingAttachmentStreamCount: Int = 0,
        options: MKVMuxOptions,
        outputPathOverride: String? = nil
    ) -> [String] {
        let lang = normalizedLanguageCode(options.languageCode)
        let title = options.trackTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "English (Multi Lock-on)"
            : options.trackTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let subIndex = max(0, existingSubtitleStreamCount)
        let attBase = max(0, existingAttachmentStreamCount)

        var dispositionParts: [String] = []
        if options.isDefaultTrack { dispositionParts.append("default") }
        if options.isForcedTrack { dispositionParts.append("forced") }
        let dispositionValue = dispositionParts.isEmpty ? "0" : dispositionParts.joined(separator: "+")

        var args: [String] = [
            "-hide_banner",
            "-loglevel", "error",
            "-y",
            "-nostdin", "-protocol_whitelist", "file",
            "-i", sourceVideoURL.path,
            "-nostdin", "-protocol_whitelist", "file",
            "-i", subtitleURL.path,
            "-map", "0",
            "-map", "1:0",
            "-c", "copy",
            "-metadata:s:s:\(subIndex)", "language=\(lang)",
            "-metadata:s:s:\(subIndex)", "title=\(title)",
            "-disposition:s:\(subIndex)", dispositionValue,
        ]

        for (offset, fontPath) in deduplicatedFontPaths(options.fontAttachmentPaths).enumerated() {
            args.append(contentsOf: [
                "-attach", fontPath,
                "-metadata:s:t:\(attBase + offset)", "mimetype=\(fontMIMEType(forPath: fontPath))",
            ])
        }

        args.append(outputPathOverride ?? options.outputURL.path)
        return args
    }

    /// Executes non-destructive MKV muxing off the main actor, writing to a temporary `.partial.mkv`
    /// and atomically promoting it to `options.outputURL` on success (or removing partial output on cancel/failure).
    public static func mux(
        sourceVideoURL: URL,
        subtitleURL: URL,
        options: MKVMuxOptions,
        mkvmergePath: String?,
        ffmpegPath: String?,
        existingSubtitleStreamCount: Int = 0,
        existingAttachmentStreamCount: Int? = nil,
        ffprobePath: String? = nil
    ) async throws -> MKVMuxResult {
        try Task.checkCancellation()

        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceVideoURL.path) else {
            throw MKVMuxError.missingSourceVideo(sourceVideoURL.path)
        }
        guard fm.fileExists(atPath: subtitleURL.path) else {
            throw MKVMuxError.missingSubtitleFile(subtitleURL.path)
        }
        _ = try checkDestination(options.outputURL, source: sourceVideoURL)

        let chosenEngine: MKVMuxEngine
        let executablePath: String
        if let mkv = mkvmergePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !mkv.isEmpty,
           fm.isExecutableFile(atPath: mkv)
        {
            chosenEngine = .mkvmerge
            executablePath = mkv
        } else if let ff = ffmpegPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !ff.isEmpty,
                  fm.isExecutableFile(atPath: ff)
        {
            chosenEngine = .ffmpegFallback
            executablePath = ff
        } else {
            throw MKVMuxError.noMuxerAvailable
        }

        let candidates = options.fontAttachmentPaths.compactMap(validatedFont)
        var source: ProbedMediaInfo?
        if !candidates.isEmpty {
            let sibling = URL(fileURLWithPath: executablePath).deletingLastPathComponent().appendingPathComponent("ffprobe")
            let probe = ffprobePath ?? sibling.path
            if fm.isExecutableFile(atPath: probe) {
                let result = try await LocalProcessBox().run(
                    executable: probe, arguments: FFprobeParser.arguments(for: sourceVideoURL.path), timeout: 30
                )
                if result.status == 0 { source = try? FFprobeParser.parse(jsonData: result.stdout) }
                try Task.checkCancellation()
            }
            if chosenEngine == .ffmpegFallback, source == nil, existingAttachmentStreamCount == nil {
                throw MKVMuxError.muxFailed(engine: chosenEngine, exitCode: -1,
                    detail: "Couldn’t count existing attachments. Check ffprobe or remove the new fonts.")
            }
        }
        let attachments = source?.attachmentFilenames ?? []
        let validFonts = deduplicatedFontPaths(candidates, excluding: attachments.compactMap { $0 })
        var cleanedOptions = options
        cleanedOptions.fontAttachmentPaths = validFonts
        let outputDir = cleanedOptions.outputURL.deletingLastPathComponent()
        try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let partialURL = outputDir.appending(
            path: ".\(cleanedOptions.outputURL.deletingPathExtension().lastPathComponent).\(UUID().uuidString).partial.mkv",
            directoryHint: .notDirectory
        )

        let arguments: [String]
        switch chosenEngine {
        case .mkvmerge:
            arguments = buildMkvmergeArguments(
                sourceVideoURL: sourceVideoURL,
                subtitleURL: subtitleURL,
                options: cleanedOptions,
                outputPathOverride: partialURL.path
            )
        case .ffmpegFallback:
            arguments = buildFFmpegFallbackArguments(
                sourceVideoURL: sourceVideoURL,
                subtitleURL: subtitleURL,
                existingSubtitleStreamCount: source?.subtitleTracks.count ?? existingSubtitleStreamCount,
                existingAttachmentStreamCount: source == nil ? (existingAttachmentStreamCount ?? 0) : attachments.count,
                options: cleanedOptions,
                outputPathOverride: partialURL.path
            )
        }

        do {
            let output = try await LocalProcessBox().run(
                executable: executablePath, arguments: arguments, stdoutLimit: 32_768
            )
            let exitCode = output.status
            let detail = output.detail

            // mkvmerge exits 0 on clean success and 1 on success with non-fatal warnings; ffmpeg exits 0.
            let isSuccessCode = (chosenEngine == .mkvmerge) ? (exitCode == 0 || exitCode == 1) : (exitCode == 0)
            let attrs = try? fm.attributesOfItem(atPath: partialURL.path)
            let fileSize = (attrs?[.size] as? NSNumber)?.int64Value ?? 0

            guard isSuccessCode, attrs?[.type] as? FileAttributeType == .typeRegular, fileSize > 0 else {
                try? fm.removeItem(at: partialURL)
                throw MKVMuxError.muxFailed(engine: chosenEngine, exitCode: exitCode, detail: detail)
            }

            try Task.checkCancellation()
            if try checkDestination(cleanedOptions.outputURL, source: sourceVideoURL) {
                _ = try fm.replaceItemAt(cleanedOptions.outputURL, withItemAt: partialURL)
            } else {
                try fm.moveItem(at: partialURL, to: cleanedOptions.outputURL)
            }

            return MKVMuxResult(
                outputURL: cleanedOptions.outputURL,
                engineUsed: chosenEngine,
                attachedFontCount: validFonts.count
            )
        } catch is CancellationError {
            try? fm.removeItem(at: partialURL)
            throw MKVMuxError.cancelled
        } catch {
            try? fm.removeItem(at: partialURL)
            throw error
        }
    }

    // MARK: - Helpers

    /// Re-read metadata immediately before promotion. lstat also catches dangling symlinks.
    private static func checkDestination(_ destination: URL, source: URL) throws -> Bool {
        let refused = MKVMuxError.inPlaceOverwriteRefused(destination.path)
        guard destination.isFileURL, !isSameFilePath(destination, source) else { throw refused }
        var info = stat()
        guard lstat(destination.path, &info) == 0 else {
            if errno == ENOENT { return false }
            throw refused
        }
        let target = try URL(fileURLWithPath: destination.path).resourceValues(forKeys: [.isRegularFileKey, .fileResourceIdentifierKey])
        let original = try source.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey])
        guard (info.st_mode & S_IFMT) == S_IFREG, target.isRegularFile == true,
              let targetID = target.fileResourceIdentifier, let originalID = original.fileResourceIdentifier,
              !targetID.isEqual(originalID) else { throw refused }
        return true
    }

    public static func validatedFont(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { return nil }
        let url = URL(fileURLWithPath: path)
        guard (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == false else { return nil }
        let resolved = url.resolvingSymlinksInPath()
        guard supportedFontExtensions.contains(resolved.pathExtension.lowercased()),
              let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, let size = values.fileSize, size <= 50 * 1024 * 1024,
              let file = try? FileHandle(forReadingFrom: resolved) else { return nil }
        defer { try? file.close() }
        let magic = [Data([0, 1, 0, 0]), Data("OTTO".utf8), Data("ttcf".utf8), Data("true".utf8)]
        guard let header = try? file.read(upToCount: 4), magic.contains(header) else { return nil }
        return resolved.path
    }

    private static func isSameFilePath(_ a: URL, _ b: URL) -> Bool {
        a.standardizedFileURL.resolvingSymlinksInPath().path == b.standardizedFileURL.resolvingSymlinksInPath().path
    }

    private static func normalizedLanguageCode(_ raw: String) -> String {
        ISO639Language.canonical(raw) ?? "eng"
    }

    private static func deduplicatedFontPaths(_ paths: [String], excluding existing: [String] = []) -> [String] {
        func name(_ path: String) -> String {
            (path.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent.lowercased()
        }
        var seen = Set(existing.map(name))
        var result: [String] = []
        for raw in paths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let ext = URL(fileURLWithPath: trimmed).pathExtension.lowercased()
            guard supportedFontExtensions.contains(ext) else { continue }
            if seen.insert(name(trimmed)).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}
