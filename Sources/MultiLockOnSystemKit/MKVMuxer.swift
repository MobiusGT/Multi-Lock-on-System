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

/// One external subtitle file. Track flags are independent of any streams in the source.
public struct MKVSubtitleTrackInput: Equatable, Sendable {
    public var url: URL
    public var title: String
    public var languageCode: String
    public var isDefault: Bool
    public var isForced: Bool

    public init(url: URL, title: String, languageCode: String, isDefault: Bool, isForced: Bool = false) {
        self.url = url
        self.title = title
        self.languageCode = languageCode
        self.isDefault = isDefault
        self.isForced = isForced
    }

    fileprivate init(url: URL, options: MKVMuxOptions) {
        self.init(url: url, title: options.trackTitle, languageCode: options.languageCode,
                  isDefault: options.isDefaultTrack, isForced: options.isForcedTrack)
    }

    fileprivate var language: String { ISO639Language.canonical(languageCode) ?? "eng" }

    fileprivate var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "English (Multi Lock-on)" : trimmed
    }

    fileprivate var disposition: String {
        switch (isDefault, isForced) {
        case (true, true): "default+forced"
        case (true, false): "default"
        case (false, true): "forced"
        case (false, false): "0"
        }
    }
}

/// User-configured track flags, font attachments, optional chapters, and non-destructive destination URL for MKV muxing.
public struct MKVMuxOptions: Equatable, Sendable {
    public var trackTitle: String
    public var languageCode: String
    public var isDefaultTrack: Bool
    public var isForcedTrack: Bool
    public var fontAttachmentPaths: [String]
    /// Optional edited/generated chapters written via a temporary `FFMETADATA1` file (`-map_chapters`).
    public var chapters: [ChapterDraft]?
    /// Explicit user unlock required before replacing chapters on an MKV with Matroska Ordered Chapters / linked segments.
    public var allowOrderedChapterOverwrite: Bool
    public var outputURL: URL

    public init(
        trackTitle: String = "English (Multi Lock-on)",
        languageCode: String = "eng",
        isDefaultTrack: Bool = true,
        isForcedTrack: Bool = false,
        fontAttachmentPaths: [String] = [],
        chapters: [ChapterDraft]? = nil,
        allowOrderedChapterOverwrite: Bool = false,
        outputURL: URL
    ) {
        self.trackTitle = trackTitle
        self.languageCode = languageCode
        self.isDefaultTrack = isDefaultTrack
        self.isForcedTrack = isForcedTrack
        self.fontAttachmentPaths = fontAttachmentPaths
        self.chapters = chapters
        self.allowOrderedChapterOverwrite = allowOrderedChapterOverwrite
        self.outputURL = outputURL
    }
}

/// Completed non-destructive MKV muxing summary.
public struct MKVMuxResult: Equatable, Sendable {
    public var outputURL: URL
    public var engineUsed: MKVMuxEngine
    public var attachedFontCount: Int
    public var muxedChapterCount: Int

    public init(
        outputURL: URL,
        engineUsed: MKVMuxEngine,
        attachedFontCount: Int,
        muxedChapterCount: Int = 0
    ) {
        self.outputURL = outputURL
        self.engineUsed = engineUsed
        self.attachedFontCount = attachedFontCount
        self.muxedChapterCount = muxedChapterCount
    }
}

/// Actionable errors raised during MKV muxing.
public enum MKVMuxError: Error, LocalizedError, Equatable, Sendable {
    case missingSourceVideo(String)
    case noSubtitleTracks
    case missingSubtitleFile(String)
    case inPlaceOverwriteRefused(String)
    case orderedChaptersProtected
    case noMuxerAvailable
    case muxFailed(engine: MKVMuxEngine, exitCode: Int32, detail: String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .missingSourceVideo(let path):
            "Source video file not found at '\(path)'."
        case .noSubtitleTracks:
            "Select at least one subtitle track."
        case .missingSubtitleFile(let path):
            "Exported subtitle file not found at '\(path)'."
        case .inPlaceOverwriteRefused(let path):
            "Refused to overwrite the original video file '\(path)'. Multi Lock-on System always writes a separate non-destructive .mkv copy."
        case .orderedChaptersProtected:
            "This MKV uses Matroska Ordered Chapters or linked segments. Unlock chapter replacement explicitly in the Export sheet before overwriting its chapters."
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

    public static func buildMkvmergeArguments(
        sourceVideoURL: URL,
        subtitleURL: URL,
        options: MKVMuxOptions,
        outputPathOverride: String? = nil
    ) -> [String] {
        buildMkvmergeArguments(
            sourceVideoURL: sourceVideoURL, subtitleTracks: [.init(url: subtitleURL, options: options)],
            options: options, outputPathOverride: outputPathOverride
        )
    }

    public static func buildMkvmergeArguments(
        sourceVideoURL: URL,
        subtitleTracks: [MKVSubtitleTrackInput],
        options: MKVMuxOptions,
        outputPathOverride: String? = nil
    ) -> [String] {
        var args = ["-o", outputPathOverride ?? options.outputURL.path, sourceVideoURL.path]
        // mkvmerge numbers tracks within each input file, so every ASS file starts at zero.
        for track in subtitleTracks {
            args += [
                "--language", "0:\(track.language)",
                "--track-name", "0:\(track.displayTitle)",
                "--default-track-flag", "0:\(track.isDefault ? "yes" : "no")",
                "--forced-display-flag", "0:\(track.isForced ? "yes" : "no")",
                track.url.path,
            ]
        }
        for path in deduplicatedFontPaths(options.fontAttachmentPaths) {
            args += ["--attachment-mime-type", fontMIMEType(forPath: path), "--attach-file", path]
        }
        return args
    }

    public static func buildFFmpegFallbackArguments(
        sourceVideoURL: URL,
        subtitleURL: URL,
        existingSubtitleStreamCount: Int = 0,
        existingAttachmentStreamCount: Int = 0,
        options: MKVMuxOptions,
        chaptersMetadataPath: String? = nil,
        outputPathOverride: String? = nil
    ) -> [String] {
        buildFFmpegFallbackArguments(
            sourceVideoURL: sourceVideoURL, subtitleTracks: [.init(url: subtitleURL, options: options)],
            existingSubtitleStreamCount: existingSubtitleStreamCount, existingAttachmentStreamCount: existingAttachmentStreamCount,
            options: options, chaptersMetadataPath: chaptersMetadataPath, outputPathOverride: outputPathOverride
        )
    }

    public static func buildFFmpegFallbackArguments(
        sourceVideoURL: URL,
        subtitleTracks: [MKVSubtitleTrackInput],
        existingSubtitleStreamCount: Int = 0,
        existingAttachmentStreamCount: Int = 0,
        options: MKVMuxOptions,
        chaptersMetadataPath: String? = nil,
        outputPathOverride: String? = nil
    ) -> [String] {
        let chapters = chaptersMetadataPath?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var inputs = [sourceVideoURL.path] + subtitleTracks.map(\.url.path)
        if !chapters.isEmpty { inputs.append(chapters) }
        var args = ["-hide_banner", "-loglevel", "error", "-y", "-nostdin"]
        for path in inputs {
            args += ["-protocol_whitelist", "file", "-i", path]
        }

        args += ["-map", "0"]
        for offset in subtitleTracks.indices {
            args += ["-map", "\(offset + 1):0"]
        }
        if !chapters.isEmpty { args += ["-map_chapters", "\(subtitleTracks.count + 1)"] }
        args += ["-c", "copy"]

        // Metadata and dispositions use output indices within each stream type.
        for (offset, track) in subtitleTracks.enumerated() {
            let index = max(0, existingSubtitleStreamCount) + offset
            args += [
                "-metadata:s:s:\(index)", "language=\(track.language)",
                "-metadata:s:s:\(index)", "title=\(track.displayTitle)",
                "-disposition:s:\(index)", track.disposition,
            ]
        }
        for (offset, path) in deduplicatedFontPaths(options.fontAttachmentPaths).enumerated() {
            let index = max(0, existingAttachmentStreamCount) + offset
            args += ["-attach", path, "-metadata:s:t:\(index)", "mimetype=\(fontMIMEType(forPath: path))"]
        }
        args.append(outputPathOverride ?? options.outputURL.path)
        return args
    }

    public static func mux(
        sourceVideoURL: URL,
        subtitleURL: URL,
        options: MKVMuxOptions,
        mkvmergePath: String?,
        ffmpegPath: String?,
        existingSubtitleStreamCount: Int = 0,
        existingAttachmentStreamCount: Int? = nil,
        ffprobePath: String? = nil,
        sourceHasOrderedChapters: Bool = false
    ) async throws -> MKVMuxResult {
        try await mux(
            sourceVideoURL: sourceVideoURL, subtitleTracks: [.init(url: subtitleURL, options: options)],
            options: options, mkvmergePath: mkvmergePath, ffmpegPath: ffmpegPath,
            existingSubtitleStreamCount: existingSubtitleStreamCount, existingAttachmentStreamCount: existingAttachmentStreamCount,
            ffprobePath: ffprobePath, sourceHasOrderedChapters: sourceHasOrderedChapters
        )
    }

    /// Stage the complete mux in a partial file, checking the destination again before promotion.
    @concurrent
    public static func mux(
        sourceVideoURL: URL,
        subtitleTracks: [MKVSubtitleTrackInput],
        options: MKVMuxOptions,
        mkvmergePath: String?,
        ffmpegPath: String?,
        existingSubtitleStreamCount: Int? = nil,
        existingAttachmentStreamCount: Int? = nil,
        ffprobePath: String? = nil,
        sourceHasOrderedChapters: Bool = false
    ) async throws -> MKVMuxResult {
        try await muxAndVerify(
            sourceVideoURL: sourceVideoURL,
            subtitleTracks: subtitleTracks,
            options: options,
            mkvmergePath: mkvmergePath,
            ffmpegPath: ffmpegPath,
            existingSubtitleStreamCount: existingSubtitleStreamCount,
            existingAttachmentStreamCount: existingAttachmentStreamCount,
            ffprobePath: ffprobePath,
            sourceHasOrderedChapters: sourceHasOrderedChapters,
            verifyStaged: { _, _ in () }
        ).mux
    }

    /// Stage the complete mux in a hidden partial `.mkv` in the destination folder, run `verifyStaged`
    /// against that staged file BEFORE touching or replacing `options.outputURL`, and atomically promote
    /// only when verification succeeds and the task is not cancelled.
    /// On verification failure or cancellation, deletes the staged temp file and preserves any existing
    /// prior master at `options.outputURL` completely untouched.
    @concurrent
    public static func muxAndVerify<VerificationOutput: Sendable>(
        sourceVideoURL: URL,
        subtitleTracks: [MKVSubtitleTrackInput],
        options: MKVMuxOptions,
        mkvmergePath: String?,
        ffmpegPath: String?,
        existingSubtitleStreamCount: Int? = nil,
        existingAttachmentStreamCount: Int? = nil,
        ffprobePath: String? = nil,
        sourceHasOrderedChapters: Bool = false,
        validatePromotion: @Sendable () async throws -> Void = {},
        verifyStaged: @Sendable (URL, MKVMuxEngine) async throws -> VerificationOutput
    ) async throws -> (mux: MKVMuxResult, verification: VerificationOutput) {
        try Task.checkCancellation()

        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceVideoURL.path) else {
            throw MKVMuxError.missingSourceVideo(sourceVideoURL.path)
        }
        guard !subtitleTracks.isEmpty else { throw MKVMuxError.noSubtitleTracks }
        for track in subtitleTracks where !fm.fileExists(atPath: track.url.path) {
            throw MKVMuxError.missingSubtitleFile(track.url.path)
        }
        _ = try checkDestination(options.outputURL, source: sourceVideoURL)

        let normalizedChapters: [ChapterDraft] = {
            guard let supplied = options.chapters, !supplied.isEmpty else { return [] }
            return ChapterMetadataEngine.normalizeChapters(supplied)
        }()
        let wantsChapterMux = !normalizedChapters.isEmpty

        if wantsChapterMux && sourceHasOrderedChapters && !options.allowOrderedChapterOverwrite {
            throw MKVMuxError.orderedChaptersProtected
        }

        let resolvedMkvmerge = mkvmergePath?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedFFmpeg = ffmpegPath?.trimmingCharacters(in: .whitespacesAndNewlines)

        let chosenEngine: MKVMuxEngine
        let executablePath: String
        if wantsChapterMux {
            // FFMETADATA1 chapter injection uses `ffmpeg -i <metadata> -map_chapters <idx>`.
            if let ff = resolvedFFmpeg, !ff.isEmpty, fm.isExecutableFile(atPath: ff) {
                chosenEngine = .ffmpegFallback
                executablePath = ff
            } else {
                throw MKVMuxError.muxFailed(
                    engine: .ffmpegFallback,
                    exitCode: -1,
                    detail: "ffmpeg is required to write FFMETADATA1 chapters into MKV. Install ffmpeg in Settings > Dependencies."
                )
            }
        } else if let mkv = resolvedMkvmerge, !mkv.isEmpty, fm.isExecutableFile(atPath: mkv) {
            chosenEngine = .mkvmerge
            executablePath = mkv
        } else if let ff = resolvedFFmpeg, !ff.isEmpty, fm.isExecutableFile(atPath: ff) {
            chosenEngine = .ffmpegFallback
            executablePath = ff
        } else {
            throw MKVMuxError.noMuxerAvailable
        }

        let candidates = options.fontAttachmentPaths.compactMap(validatedFont)
        var source: ProbedMediaInfo?
        let needsSubtitleCount = chosenEngine == .ffmpegFallback && existingSubtitleStreamCount == nil
        if !candidates.isEmpty || wantsChapterMux || needsSubtitleCount {
            let sibling = URL(fileURLWithPath: executablePath).deletingLastPathComponent().appendingPathComponent("ffprobe")
            let probe = ffprobePath ?? sibling.path
            if fm.isExecutableFile(atPath: probe) {
                let result = try await LocalProcessBox().run(
                    executable: probe, arguments: FFprobeParser.arguments(for: sourceVideoURL.path), timeout: 30
                )
                if result.status == 0 { source = try? FFprobeParser.parse(jsonData: result.stdout) }
                try Task.checkCancellation()
            }
            if needsSubtitleCount && source == nil {
                throw MKVMuxError.muxFailed(engine: chosenEngine, exitCode: -1,
                    detail: "Couldn’t count existing subtitles. Check ffprobe or supply the subtitle stream count.")
            }
            if !candidates.isEmpty, chosenEngine == .ffmpegFallback, source == nil, existingAttachmentStreamCount == nil {
                throw MKVMuxError.muxFailed(engine: chosenEngine, exitCode: -1,
                    detail: "Couldn’t count existing attachments. Check ffprobe or remove the new fonts.")
            }
        }

        if wantsChapterMux, (sourceHasOrderedChapters || source?.hasOrderedChapters == true),
           !options.allowOrderedChapterOverwrite
        {
            throw MKVMuxError.orderedChaptersProtected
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

        var tempMetadataURL: URL?
        defer {
            if let tempMetadataURL {
                try? fm.removeItem(at: tempMetadataURL)
            }
        }
        if wantsChapterMux {
            let durationMs = source.map { Int(($0.durationSeconds * 1_000).rounded()) }
            let ffmetadata = ChapterMetadataEngine.serializeFFMetadata(
                chapters: normalizedChapters,
                durationMs: (durationMs ?? 0) > 0 ? durationMs : nil
            )
            let metaURL = outputDir.appending(
                path: ".\(cleanedOptions.outputURL.deletingPathExtension().lastPathComponent).\(UUID().uuidString).ffmetadata.txt",
                directoryHint: .notDirectory
            )
            try Data(ffmetadata.utf8).write(to: metaURL, options: .atomic)
            tempMetadataURL = metaURL
        }

        let arguments: [String]
        switch chosenEngine {
        case .mkvmerge:
            arguments = buildMkvmergeArguments(
                sourceVideoURL: sourceVideoURL,
                subtitleTracks: subtitleTracks,
                options: cleanedOptions,
                outputPathOverride: partialURL.path
            )
        case .ffmpegFallback:
            arguments = buildFFmpegFallbackArguments(
                sourceVideoURL: sourceVideoURL,
                subtitleTracks: subtitleTracks,
                existingSubtitleStreamCount: source?.subtitleTracks.count ?? existingSubtitleStreamCount ?? 0,
                existingAttachmentStreamCount: source == nil ? (existingAttachmentStreamCount ?? 0) : attachments.count,
                options: cleanedOptions,
                chaptersMetadataPath: tempMetadataURL?.path,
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
            // Run pre-promotion verification against the staged temp file BEFORE touching options.outputURL.
            let verification = try await verifyStaged(partialURL, chosenEngine)
            try await validatePromotion()
            try Task.checkCancellation()
            if try checkDestination(cleanedOptions.outputURL, source: sourceVideoURL) {
                _ = try fm.replaceItemAt(cleanedOptions.outputURL, withItemAt: partialURL)
            } else {
                try fm.moveItem(at: partialURL, to: cleanedOptions.outputURL)
            }

            let muxResult = MKVMuxResult(
                outputURL: cleanedOptions.outputURL,
                engineUsed: chosenEngine,
                attachedFontCount: validFonts.count,
                muxedChapterCount: normalizedChapters.count
            )
            return (muxResult, verification)
        } catch is CancellationError {
            try? fm.removeItem(at: partialURL)
            throw MKVMuxError.cancelled
        } catch let err as VerifiedMasterError where err == .cancelled {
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

    private static func deduplicatedFontPaths(_ paths: [String], excluding existing: [String] = []) -> [String] {
        func name(_ path: String) -> String {
            (path.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent.lowercased()
        }
        var seen = Set(existing.map { name($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
        var result: [String] = []
        for raw in paths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let url = URL(fileURLWithPath: trimmed).standardizedFileURL
            let ext = url.pathExtension.lowercased()
            guard supportedFontExtensions.contains(ext) else { continue }
            if seen.insert(name(url.path)).inserted {
                result.append(trimmed.hasPrefix("/") ? url.path : trimmed)
            }
        }
        return result
    }
}
