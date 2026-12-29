import Foundation

extension ProjectArchiveEngine {
    /// Undo and change detection keep their original records. Only the bytes sent to the ZIP are portable.
    static func portableSnapshot(_ source: ProjectArchiveStateSnapshot) -> ProjectArchiveStateSnapshot {
        var copy = source
        if var job = copy.job {
            job.sourcePath = basename(job.sourcePath)
            job.companionVideoPath = basename(job.companionVideoPath)
            job.companionIFOPath = basename(job.companionIFOPath)
            job.companionSubPath = basename(job.companionSubPath)
            job.mediaSourceDescriptor = job.mediaSourceDescriptor.map(portableDescriptor)
            job.foreignReferenceConfig?.filePath = ""
            copy.job = job
        }
        copy.showPreset?.series = source.showPreset?.series?.shared
        if var session = copy.subCompareSession {
            session.attachedVideoPath = nil
            session.mediaSourceDescriptor = session.mediaSourceDescriptor.map(portableDescriptor)
            for i in session.tracks.indices { session.tracks[i].sourcePath = nil }
            copy.subCompareSession = session
        }
        return copy
    }

    private static func portableDescriptor(_ descriptor: MediaSourceDescriptor) -> MediaSourceDescriptor {
        var result = descriptor
        result.provenance?.originalBDMVRootPath = nil
        switch descriptor.kind {
        case .file(let path):
            result.kind = .file(path: basename(path))
        case .dvdTitle(let path, let title):
            result.kind = .dvdTitle(videoTSPath: basename(path), titleIndex: title)
        case .bdmvPlaylist(let path, let playlist, let angle, let chapters):
            result.kind = .bdmvPlaylist(bdmvRootPath: basename(path), playlistID: playlist, angle: angle, chapterRange: chapters)
        }
        return result
    }

    private static func basename(_ value: String) -> String {
        let name = value.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        return name == "." || name == ".." || name.contains(":") ? "" : name
    }

    /// Headers and diagnostics name files, so anything that could be a path counts as one.
    private static let anyPath = try! NSRegularExpression(
        pattern: #"(?i)\bfile:\s*[/\\]|[a-z]:[/\\]|\\\\[^\\\s]+\\|(?<![\p{L}\p{N}_])(?:~?|\.\.?)/[^\s]"#
    )
    /// Everywhere else there can be subtitle text and template code. `Run:\N`, `/whispers/` and `"\\an5\\pos"` are no paths,
    /// so only a folder of this Mac, a home folder, a drive, a server or a `file:` address counts.
    ///
    /// After a drive, `\N` and `\h` can also be the line break and hard space of ASS (`Plan B:\NGo`). They start a folder only when
    /// a later backslash starts something else (`C:\NewFolder\ep01.mkv`) or when a media file follows (`D:\NAS\Naru.mkv`).
    static let localPath = try! NSRegularExpression(
        pattern: #"(?i)\bfile:/|(?<![\p{L}\p{N}_])[a-z]:(?:/|\\(?!(?-i:[Nh])(?!"# + pathAfterBreak + #")))[^\s/\\]|\\\\[^\\\s]+\\[^\\\s]"#
            + #"|(?<![\p{L}\p{N}_/])(?:/(?:Users|Volumes|home|private|tmp|var|opt|usr|mnt|Library|Applications|System)|~)/[^\s]"#
    )
    private static let pathAfterBreak = #"[^{}\r\n]*(?:\\(?!(?-i:[Nnh]))|"#
        + #"\.(?:mkv|mp4|m4v|mov|avi|m2ts|ts|vob|ifo|ass|ssa|srt|vtt|sub|idx|sup|wav|flac|mka|m4a|aac|ac3|mp3|ttf|otf|ttc|png|jpe?g|json|txt)(?![\p{L}\p{N}]))"#
    private static let diagnosticKeys: Set<String> = ["scriptInfoLines", "scriptInfo", "lastErrorMessage", "activeStageSummary"]

    /// Walk decoded values, including legacy JSON strings inside checkpoints and conflict records.
    /// Leave byte-identical data alone where possible and fail closed on ambiguous keys or excessive nesting.
    static func portableJSON(_ data: Data) throws -> Data {
        let invalid = ProjectArchiveError.corruptSnapshot("Local path in project metadata.")
        func containsPath(_ text: String, key: String = "") -> Bool {
            (diagnosticKeys.contains(key) ? anyPath : localPath).firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
        }
        func walk(_ value: Any, key: String, depth: Int, validate: Bool) throws -> Any {
            guard depth <= 64 else { throw invalid }
            if let fields = value as? [String: Any] {
                var result = [String: Any]()
                for (name, item) in fields {
                    guard !containsPath(name) else { throw invalid }
                    result[name] = try walk(item, key: name, depth: depth + 1, validate: validate)
                }
                return result
            }
            if let items = value as? [Any] {
                return try items.map { try walk($0, key: key, depth: depth + 1, validate: validate) }
            }
            guard let text = value as? String, !text.isEmpty else { return value }
            // Binary audio samples are Base64, which often includes consecutive slashes.
            if (key == "quantizedFrames" || key == "quantizedSamples"),
               Data(base64Encoded: text) != nil { return text }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if (trimmed.hasPrefix("{") || trimmed.hasPrefix("[")),
               let nested = try? JSONSerialization.jsonObject(with: Data(text.utf8)) {
                let cleaned = try walk(nested, key: "", depth: depth + 1, validate: validate)
                if !(nested as AnyObject).isEqual(cleaned) {
                    let bytes = try JSONSerialization.data(withJSONObject: cleaned, options: [.sortedKeys, .withoutEscapingSlashes])
                    return String(decoding: bytes, as: UTF8.self)
                }
                return text
            }
            if validate {
                guard !containsPath(text, key: key) else { throw invalid }
                return text
            }
            switch key {
            case "relativeFolderPath":
                let parts = text.split(separator: "/", omittingEmptySubsequences: false)
                return text.contains("\\") || text.contains(":") || parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) ? "" : text
            case "sourceFileName", "fileName", "filename", "cropFilename", "destinationPaths", "fontAttachmentPaths":
                return basename(text)
            // A font is a family name or a file. No family name has a separator, so any folder is a private one.
            case "fontDependencies" where text.contains(where: { $0 == "/" || $0 == "\\" }):
                return basename(text)
            default:
                guard containsPath(text, key: key) else { return text }
                // Strip only the affected header or diagnostic line, including paths containing spaces.
                return text.components(separatedBy: "\n").map { containsPath($0, key: key) ? "" : $0 }.joined(separator: "\n")
            }
        }
        let object = try JSONSerialization.jsonObject(with: data)
        let cleaned = try walk(object, key: "", depth: 0, validate: false)
        _ = try walk(cleaned, key: "", depth: 0, validate: true)
        if (object as AnyObject).isEqual(cleaned) { return data }
        return try JSONSerialization.data(withJSONObject: cleaned, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}
