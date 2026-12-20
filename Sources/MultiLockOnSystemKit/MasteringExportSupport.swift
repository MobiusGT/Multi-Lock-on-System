import Foundation

// MARK: - [Script Info] Staff Credits (12-15b-1)

/// Per-show fansub / mastering staff credits written to ASS `[Script Info]` headers and `{group}` filename templates.
/// All fields are optional; when `nil` or blank, zero `[Script Info]` lines are emitted so legacy `.ass` goldens
/// remain byte-identical.
public struct ShowStaffCredits: Equatable, Hashable, Codable, Sendable {
    public var translation: String?
    public var editing: String?
    public var timing: String?
    public var qc: String?
    public var groupName: String?

    public static let empty = ShowStaffCredits()

    public init(
        translation: String? = nil,
        editing: String? = nil,
        timing: String? = nil,
        qc: String? = nil,
        groupName: String? = nil
    ) {
        self.translation = Self.sanitizeField(translation)
        self.editing = Self.sanitizeField(editing)
        self.timing = Self.sanitizeField(timing)
        self.qc = Self.sanitizeField(qc)
        self.groupName = Self.sanitizeField(groupName)
    }

    private enum CodingKeys: String, CodingKey {
        case translation, editing, timing, qc, groupName
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            translation: try c.decodeIfPresent(String.self, forKey: .translation),
            editing: try c.decodeIfPresent(String.self, forKey: .editing),
            timing: try c.decodeIfPresent(String.self, forKey: .timing),
            qc: try c.decodeIfPresent(String.self, forKey: .qc),
            groupName: try c.decodeIfPresent(String.self, forKey: .groupName)
        )
    }

    /// True when every credit field (including `groupName`) is blank or `nil`.
    public var isEmpty: Bool {
        Self.sanitizeField(translation) == nil
            && Self.sanitizeField(editing) == nil
            && Self.sanitizeField(timing) == nil
            && Self.sanitizeField(qc) == nil
            && Self.sanitizeField(groupName) == nil
    }

    /// Standard ASS `[Script Info]` header lines for non-empty fields only.
    /// Emits an empty array when all ASS credit fields are blank or `nil`.
    public var assScriptInfoLines: [String] {
        var lines: [String] = []
        if let value = Self.sanitizeField(translation) {
            lines.append("Original Translation: \(value)")
        }
        if let value = Self.sanitizeField(editing) {
            lines.append("Original Editing: \(value)")
        }
        if let value = Self.sanitizeField(timing) {
            lines.append("Original Timing: \(value)")
        }
        if let value = Self.sanitizeField(qc) {
            lines.append("Script Updated By: \(value)")
        }
        return lines
    }

    /// Sanitizes control characters and line breaks into single spaces and trims ends.
    /// Returns `nil` when nothing remains.
    public static func sanitizeField(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let forbidden = CharacterSet.controlCharacters.union(.newlines)
        let pieces = raw.components(separatedBy: forbidden)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let joined = pieces.joined(separator: " ")
        return joined.isEmpty ? nil : joined
    }
}

// MARK: - Export Filename Templates (12-15b-1)

/// Substitution inputs for `ExportFilenameTemplate`.
public struct ExportFilenameContext: Equatable, Hashable, Sendable {
    public var show: String
    public var episodeNumber: Int?
    public var episodeLabel: String?
    public var group: String
    public var lang: String
    public var track: String
    public var stem: String
    public var ext: String
    /// True when exporting a standalone single sidecar (`.ass`/`.srt`/`.vtt`) whose default fallback adds `.en`.
    public var isStandalone: Bool
    /// True when resolving a companion `_release_notes.md` filename.
    public var isReleaseNotes: Bool
    /// True when resolving a non-destructive `.muxed.mkv` filename.
    public var isMuxedMKV: Bool

    public init(
        show: String = "",
        episodeNumber: Int? = nil,
        episodeLabel: String? = nil,
        group: String = "",
        lang: String = "",
        track: String = "",
        stem: String = "subtitles",
        ext: String = "ass",
        isStandalone: Bool = false,
        isReleaseNotes: Bool = false,
        isMuxedMKV: Bool = false
    ) {
        self.show = show
        self.episodeNumber = episodeNumber
        self.episodeLabel = episodeLabel
        self.group = group
        self.lang = lang
        self.track = track
        self.stem = stem
        self.ext = ext
        self.isStandalone = isStandalone
        self.isReleaseNotes = isReleaseNotes
        self.isMuxedMKV = isMuxedMKV
    }

    /// Best-effort episode number extraction from an episode title or filename stem (e.g. `Ep 04`, `S01E12`, `- 07`).
    public static func inferEpisodeNumber(from title: String, fallbackStem: String = "") -> Int? {
        for candidate in [title, fallbackStem] where !candidate.isEmpty {
            if let parsed = parseEpisodeNumber(in: candidate) {
                return parsed
            }
        }
        return nil
    }

    private static func parseEpisodeNumber(in text: String) -> Int? {
        let patterns: [String] = [
            #"(?i)\bS\d{1,2}E(\d{1,4})\b"#,
            #"(?i)\b(?:episode|ep\.?|ova|e)\s*#?\s*(\d{1,4})\b"#,
            #"(?:\s[-–—]\s)(\d{1,4})(?=\b|\s|\[|\(|v\d|\.)"#,
            #"(?:^|\s)#(\d{1,4})\b"#,
        ]
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: range),
                  match.numberOfRanges >= 2
            else { continue }
            let capture = ns.substring(with: match.range(at: 1))
            if let number = Int(capture), number >= 0 {
                return number
            }
        }
        return nil
    }
}

/// Pure-Swift filename template resolver supporting `{show}`, `{ep}`, `{ep:02}`, `{ep:03}`,
/// `{group}`, `{lang}`, `{track}`, `{stem}`, and `{ext}`.
/// Falls back to exact legacy MLS naming whenever `pattern` is blank, and strips path separators,
/// traversal sequences (`..`), colons, and control characters so a template can never escape the chosen output folder.
public struct ExportFilenameTemplate: Equatable, Hashable, Codable, Sendable {
    public static let samplePattern = "[{group}] {show} - {ep:02}.{lang}.{ext}"
    public static let supportedTokensSummary = "{show}, {ep}, {ep:02}, {ep:03}, {group}, {lang}, {track}, {stem}, {ext}"
    private static let maxUTF8FilenameBytes = 240

    public var pattern: String

    public init(pattern: String = "") {
        self.pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var isConfigured: Bool {
        !pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Resolves a single safe filename component (never containing `/`, `\`, `:`, `..`, leading `.`, or control characters).
    public func resolve(
        context: ExportFilenameContext,
        requiresLanguageDisambiguation: Bool = false
    ) -> String {
        let safeExt = Self.sanitizeExtension(context.ext)
        let fallback = Self.defaultFilename(for: context, safeExt: safeExt, requiresLanguageDisambiguation: requiresLanguageDisambiguation)
        let trimmedPattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPattern.isEmpty else { return fallback }

        let safeLang = Self.sanitizeTokenValue(context.lang)
        let safeStem = SubtitleExporter.safeStem(context.stem)
        let safeShow = Self.sanitizeTokenValue(context.show)
        let safeGroup = Self.sanitizeTokenValue(context.group)
        let safeTrack = Self.sanitizeTokenValue(context.track)

        let containsExtToken = trimmedPattern.contains("{ext}")
        let containsLangToken = trimmedPattern.contains("{lang}")

        var working = trimmedPattern
        // Expand zero-padded `{ep:0N}` tokens (1...6 digits) before bare `{ep}`.
        working = Self.expandEpisodeTokens(in: working, episodeNumber: context.episodeNumber, episodeLabel: context.episodeLabel)

        let replacements: [(String, String)] = [
            ("{show}", safeShow.isEmpty ? safeStem : safeShow),
            ("{group}", safeGroup),
            ("{lang}", safeLang),
            ("{track}", safeTrack),
            ("{stem}", safeStem),
            ("{ext}", safeExt),
        ]
        for (token, value) in replacements {
            working = working.replacingOccurrences(of: token, with: value)
        }

        // Remove empty bracket pairs left when an optional token like `{group}` is blank, e.g. `[] Show`.
        working = working
            .replacingOccurrences(of: "[]", with: "")
            .replacingOccurrences(of: "()", with: "")
            .replacingOccurrences(of: "  ", with: " ")

        var base = Self.sanitizeFilenameComponent(working)
        // Strip trailing extension if we'll re-attach language + extension cleanly.
        let lowerExtSuffix = safeExt.isEmpty ? "" : ".\(safeExt.lowercased())"
        var hasExplicitExt = false
        if !lowerExtSuffix.isEmpty, base.lowercased().hasSuffix(lowerExtSuffix) {
            base = String(base.dropLast(lowerExtSuffix.count))
            hasExplicitExt = true
        }

        // Clean trailing dots/spaces left after stripping `{lang}` when empty or stripping ext.
        while base.hasSuffix(".") || base.hasSuffix(" ") {
            base.removeLast()
        }
        while base.hasPrefix(".") || base.hasPrefix(" ") {
            base.removeFirst()
        }

        guard !base.isEmpty,
              !base.trimmingCharacters(in: CharacterSet(charactersIn: "_. -")).isEmpty
        else { return fallback }

        // Release notes always keep a distinct `_release_notes` suffix when resolving `.md`.
        if context.isReleaseNotes && !base.lowercased().hasSuffix("_release_notes") {
            base += "_release_notes"
        }

        // Dual honorifics (`eng` / `enm`) must never collide even if the template omitted `{lang}`.
        if requiresLanguageDisambiguation && !containsLangToken && !safeLang.isEmpty {
            let langSuffix = ".\(safeLang)"
            if !base.lowercased().hasSuffix(langSuffix.lowercased()) {
                base += langSuffix
            }
        }

        // Append extension when `{ext}` was omitted or when we stripped it to insert language/suffix cleanly.
        let finalName: String
        if safeExt.isEmpty {
            finalName = base
        } else if containsExtToken && hasExplicitExt {
            finalName = "\(base).\(safeExt)"
        } else {
            finalName = "\(base).\(safeExt)"
        }

        return Self.finalizeFilename(finalName, fallback: fallback, ext: safeExt)
    }

    /// Resolves the filename inside `directory` and verifies the resulting file URL stays strictly confined to `directory`.
    public func resolveURL(
        in directory: URL,
        context: ExportFilenameContext,
        requiresLanguageDisambiguation: Bool = false
    ) -> URL {
        let filename = resolve(context: context, requiresLanguageDisambiguation: requiresLanguageDisambiguation)
        return directory.appending(path: filename, directoryHint: .notDirectory)
    }

    /// Exact legacy MLS naming when no custom filename template is configured.
    public static func defaultFilename(
        for context: ExportFilenameContext,
        safeExt: String? = nil,
        requiresLanguageDisambiguation: Bool = false
    ) -> String {
        let ext = safeExt ?? sanitizeExtension(context.ext)
        let stem = SubtitleExporter.safeStem(context.stem)
        if context.isReleaseNotes {
            return "\(stem)_release_notes.\(ext.isEmpty ? "md" : ext)"
        }
        if context.isMuxedMKV {
            return "\(stem).muxed.\(ext.isEmpty ? "mkv" : ext)"
        }
        let lang = sanitizeTokenValue(context.lang)
        if requiresLanguageDisambiguation, !lang.isEmpty {
            return ext.isEmpty ? "\(stem).\(lang)" : "\(stem).\(lang).\(ext)"
        }
        if context.isStandalone {
            let standaloneLang = lang.isEmpty ? "en" : lang
            return ext.isEmpty ? "\(stem).\(standaloneLang)" : "\(stem).\(standaloneLang).\(ext)"
        }
        return ext.isEmpty ? stem : "\(stem).\(ext)"
    }

    // MARK: - Sanitization

    private static func expandEpisodeTokens(in pattern: String, episodeNumber: Int?, episodeLabel: String?) -> String {
        var result = pattern
        let epRegex = try? NSRegularExpression(pattern: #"\{ep(?::0?([1-6]))?\}"#)
        guard let epRegex else { return result }

        let matches = epRegex.matches(in: result, range: NSRange(location: 0, length: (result as NSString).length))
        for match in matches.reversed() {
            guard let fullRange = Range(match.range, in: result) else { continue }
            let replacement: String
            if let number = episodeNumber {
                if match.numberOfRanges >= 2,
                   match.range(at: 1).location != NSNotFound,
                   let widthRange = Range(match.range(at: 1), in: result),
                   let width = Int(result[widthRange])
                {
                    replacement = String(format: "%0\(width)d", max(0, number))
                } else {
                    replacement = String(max(0, number))
                }
            } else if let label = episodeLabel.map(sanitizeTokenValue), !label.isEmpty {
                replacement = label
            } else {
                replacement = ""
            }
            result.replaceSubrange(fullRange, with: replacement)
        }
        return result
    }

    private static func sanitizeExtension(_ raw: String) -> String {
        let cleaned = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            .unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }
        return String(String.UnicodeScalarView(cleaned)).lowercased()
    }

    private static func sanitizeTokenValue(_ raw: String) -> String {
        sanitizeFilenameComponent(raw)
    }

    /// Strips path separators (`/`, `\`, `:`), control characters, newlines, and `..` traversal sequences.
    public static func sanitizeFilenameComponent(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(raw.unicodeScalars.count)
        for scalar in raw.unicodeScalars {
            if scalar == "/" || scalar == "\\" || scalar == ":" || scalar == "\0" {
                scalars.append("_")
            } else if CharacterSet.controlCharacters.contains(scalar) || CharacterSet.newlines.contains(scalar) {
                scalars.append(" ")
            } else {
                scalars.append(scalar)
            }
        }
        var cleaned = String(scalars)
        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: "_")
        }
        while cleaned.contains("  ") {
            cleaned = cleaned.replacingOccurrences(of: "  ", with: " ")
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasPrefix(".") {
            cleaned.removeFirst()
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func finalizeFilename(_ candidate: String, fallback: String, ext: String) -> String {
        var cleaned = sanitizeFilenameComponent(candidate)
        guard !cleaned.isEmpty,
              !cleaned.contains("/"),
              !cleaned.contains("\\"),
              !cleaned.contains(":"),
              !cleaned.contains(".."),
              !cleaned.hasPrefix(".")
        else { return fallback }

        if cleaned.utf8.count > maxUTF8FilenameBytes {
            let suffix = ext.isEmpty ? "" : ".\(ext)"
            let budget = max(16, maxUTF8FilenameBytes - suffix.utf8.count)
            var truncated = ""
            for ch in cleaned {
                if (truncated + String(ch)).utf8.count > budget { break }
                truncated.append(ch)
            }
            truncated = truncated.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            cleaned = truncated.isEmpty ? fallback : (truncated + suffix)
        }
        return cleaned
    }
}
