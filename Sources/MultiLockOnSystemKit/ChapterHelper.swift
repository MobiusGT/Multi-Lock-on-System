import Foundation

/// Alias unifying `S-039` (`ASSNonDialoguePackage`) and `S-043` (`ASSNonDialogueBundle`) for `ASSStyleMerger`.
public typealias ASSNonDialogueBundle = ASSNonDialoguePackage

/// Semantic chapter classification used for OP/ED OCR skipping and `.ass` template injection.
public enum MediaChapterKind: String, CaseIterable, Codable, Hashable, Sendable {
    case opening
    case ending
    case preview
    case other

    public var displayTitle: String {
        switch self {
        case .opening: "Opening (OP)"
        case .ending: "Ending (ED)"
        case .preview: "Preview"
        case .other: "Chapter"
        }
    }
}

/// Probed container chapter metadata decoded from `ffprobe -show_chapters`.
public struct MediaChapter: Identifiable, Hashable, Codable, Sendable {
    public var id: Int
    public var title: String
    public var startMs: Int
    public var endMs: Int
    public var kind: MediaChapterKind

    public var durationMs: Int {
        max(0, endMs - startMs)
    }

    public var formattedRange: String {
        "\(Self.formatClock(startMs))–\(Self.formatClock(endMs))"
    }

    public init(
        id: Int,
        title: String,
        startMs: Int,
        endMs: Int,
        kind: MediaChapterKind? = nil
    ) {
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart, endMs)
        self.id = id
        self.title = title
        self.startMs = safeStart
        self.endMs = safeEnd
        self.kind = kind ?? ChapterHelper.classify(title: title, durationMs: safeEnd - safeStart)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int.self, forKey: .id) ?? 0
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        startMs = max(0, try c.decodeIfPresent(Int.self, forKey: .startMs) ?? 0)
        endMs = max(startMs, try c.decodeIfPresent(Int.self, forKey: .endMs) ?? startMs)
        if let decodedKind = try c.decodeIfPresent(MediaChapterKind.self, forKey: .kind) {
            kind = decodedKind
        } else {
            kind = ChapterHelper.classify(title: title, durationMs: endMs - startMs)
        }
    }

    private static func formatClock(_ ms: Int) -> String {
        let totalSec = max(0, ms) / 1000
        let h = totalSec / 3600
        let m = (totalSec % 3600) / 60
        let s = totalSec % 60
        if h > 0 {
            return String(format: "%ld:%02ld:%02ld", h, m, s)
        }
        return String(format: "%02ld:%02ld", m, s)
    }
}

/// Summary of a matched chapter + template pair ready for shifted `.ass` export injection.
public struct MatchedChapterTemplate: Identifiable, Equatable, Sendable {
    public var id: String { "\(chapter.id)-\(chapter.kind.rawValue)" }
    public var chapter: MediaChapter
    public var templatePath: String

    public var filename: String {
        URL(fileURLWithPath: templatePath).lastPathComponent
    }

    public init(chapter: MediaChapter, templatePath: String) {
        self.chapter = chapter
        self.templatePath = templatePath
    }
}

/// Pure-Swift MKV chapter classifier, OP/ED OCR skip interval calculator, and 0:00-anchored `.ass` template shifter.
public enum ChapterHelper: Sendable {
    /// Sanity duration bounds preventing misnamed 10–25 minute episode acts from being skipped.
    public static let opEdDurationBoundsMs: ClosedRange<Int> = 45_000...150_000
    public static let previewDurationBoundsMs: ClosedRange<Int> = 5_000...45_000

    private static let previewPattern = #"(?i)(?:^|\b)(?:next\s+episode\s+preview|episode\s+preview|next\s+time\s+preview|preview|pv|teaser)(?:\b|$)"#
    private static let openingPattern = #"(?i)(?:^|\b)(?:opening(?:\s+theme|\s+credits|\s+song)?|op(?:\s*\d+)?|intro)(?:\b|$)"#
    private static let endingPattern = #"(?i)(?:^|\b)(?:ending(?:\s+theme|\s+credits|\s+song)?|ed(?:\s*\d+)?|outro)(?:\b|$)"#
    private static let nonThemeExclusionPattern = #"(?i)\b(?:post[\-\s]?opening|pre[\-\s]?opening|post[\-\s]?ending|part\s+[ab12]|act\s+[123]|episode)\b"#

    /// Classifies an MKV chapter title + duration into `.opening`, `.ending`, `.preview`, or `.other`
    /// while enforcing strict sanity duration bounds (`45–150 s` for OP/ED, `5–45 s` for Preview).
    public static func classify(title: String, durationMs: Int) -> MediaChapterKind {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, durationMs > 0 else { return .other }

        if previewDurationBoundsMs.contains(durationMs),
           matches(pattern: previewPattern, in: cleaned)
        {
            return .preview
        }

        guard opEdDurationBoundsMs.contains(durationMs) else {
            return .other
        }
        if matches(pattern: nonThemeExclusionPattern, in: cleaned) {
            return .other
        }
        if matches(pattern: openingPattern, in: cleaned) {
            return .opening
        }
        if matches(pattern: endingPattern, in: cleaned) {
            return .ending
        }
        return .other
    }

    /// Returns sorted, non-overlapping `[startMs...endMs]` intervals for `.opening` and `.ending` chapters.
    public static func skipIntervalsMs(from chapters: [MediaChapter]) -> [ClosedRange<Int>] {
        let raw = chapters
            .filter { ($0.kind == .opening || $0.kind == .ending) && $0.endMs > $0.startMs }
            .sorted { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return lhs.endMs < rhs.endMs
            }
        guard !raw.isEmpty else { return [] }

        var merged: [ClosedRange<Int>] = []
        for ch in raw {
            let range = ch.startMs...ch.endMs
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound...max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    /// Returns `true` when `timestampMs` lies inside any OP/ED skip interval.
    public static func shouldSkip(timestampMs: Int, skipIntervals: [ClosedRange<Int>]) -> Bool {
        for range in skipIntervals {
            if timestampMs < range.lowerBound { return false }
            if range.contains(timestampMs) { return true }
        }
        return false
    }

    /// Formats a concise Stage 1 progress log note when OP/ED chapter skipping is active.
    public static func formatSkipSummary(from chapters: [MediaChapter]) -> String? {
        let opEds = chapters
            .filter { ($0.kind == .opening || $0.kind == .ending) && $0.endMs > $0.startMs }
            .sorted { $0.startMs < $1.startMs }
        guard !opEds.isEmpty else { return nil }
        let ranges = opEds.map(\.formattedRange).joined(separator: ", ")
        let noun = opEds.count == 1 ? "interval" : "intervals"
        return "Skipping \(opEds.count) OP/ED chapter \(noun) (\(ranges))"
    }

    /// Resolves which Show Preset OP/ED templates match detected chapters on the current video.
    public static func matchedTemplates(
        chapters: [MediaChapter],
        openingTemplatePath: String?,
        endingTemplatePath: String?
    ) -> [MatchedChapterTemplate] {
        let fm = FileManager.default
        var matches: [MatchedChapterTemplate] = []

        if let rawOP = openingTemplatePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawOP.isEmpty,
           fm.fileExists(atPath: rawOP),
           let opChapter = chapters.first(where: { $0.kind == .opening })
        {
            matches.append(MatchedChapterTemplate(chapter: opChapter, templatePath: rawOP))
        }

        if let rawED = endingTemplatePath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawED.isEmpty,
           fm.fileExists(atPath: rawED),
           let edChapter = chapters.first(where: { $0.kind == .ending })
        {
            matches.append(MatchedChapterTemplate(chapter: edChapter, templatePath: rawED))
        }

        return matches.sorted { $0.chapter.startMs < $1.chapter.startMs }
    }

    /// Loads and shifts all matched OP/ED `.ass` template files to their respective chapter start times.
    public static func loadMatchedTemplateBundles(
        chapters: [MediaChapter],
        openingTemplatePath: String?,
        endingTemplatePath: String?
    ) -> [ASSNonDialogueBundle] {
        let matched = matchedTemplates(
            chapters: chapters,
            openingTemplatePath: openingTemplatePath,
            endingTemplatePath: endingTemplatePath
        )
        return matched.compactMap { item in
            loadTemplateBundle(fromPath: item.templatePath, offsetMs: item.chapter.startMs)
        }
    }

    /// Reads an `.ass` template file from disk and shifts all `Dialogue:` events forward by `offsetMs`.
    public static func loadTemplateBundle(fromPath path: String, offsetMs: Int) -> ASSNonDialogueBundle? {
        let url = URL(fileURLWithPath: path)
        guard let data = try? Data(contentsOf: url) else { return nil }
        let rawASS: String
        if let utf8 = String(data: data, encoding: .utf8) {
            rawASS = utf8
        } else if let utf16 = String(data: data, encoding: .utf16) {
            rawASS = utf16
        } else if let latin1 = String(data: data, encoding: .isoLatin1) {
            rawASS = latin1
        } else {
            rawASS = String(decoding: data, as: UTF8.self)
        }
        let bundle = shiftASSTemplateEvents(rawASS: rawASS, offsetMs: offsetMs)
        return bundle.isEmpty ? nil : bundle
    }

    /// Parses a 0:00-anchored `.ass` OP/ED template, shifts every `Dialogue:` start/end timestamp
    /// forward by `offsetMs` (clamped `>= 0`), and extracts all `[V4+ Styles]` and shifted events
    /// into an `ASSNonDialogueBundle` compatible with `ASSStyleMerger`.
    public static func shiftASSTemplateEvents(
        rawASS: String,
        offsetMs: Int
    ) -> ASSNonDialogueBundle {
        let normalized = rawASS
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var section = ""
        var playResX: Int?
        var playResY: Int?
        var styleFormat: [String] = []
        var eventFormat: [String] = []
        var styleLineByNameLower: [String: String] = [:]
        var orderedStyleNames: [String] = []
        var events: [ASSNonDialogueEvent] = []
        var usedStyleNamesLower: Set<String> = []

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = line.lowercased()
                continue
            }

            if section == "[script info]" {
                let lower = line.lowercased()
                if lower.hasPrefix("playresx:") {
                    playResX = Int(line.dropFirst(9).trimmingCharacters(in: .whitespaces))
                } else if lower.hasPrefix("playresy:") {
                    playResY = Int(line.dropFirst(9).trimmingCharacters(in: .whitespaces))
                }
            } else if section == "[v4+ styles]" || section == "[v4 styles]" {
                let lower = line.lowercased()
                if lower.hasPrefix("format:") {
                    styleFormat = splitCommaFields(String(line.dropFirst(7))).map { $0.lowercased() }
                } else if lower.hasPrefix("style:") {
                    let fields = splitCommaFields(String(line.dropFirst(6)))
                    let nameIndex = styleFormat.firstIndex(of: "name") ?? 0
                    if nameIndex < fields.count {
                        let name = fields[nameIndex].trimmingCharacters(in: .whitespaces)
                        let key = name.lowercased()
                        if !key.isEmpty && styleLineByNameLower[key] == nil {
                            styleLineByNameLower[key] = line
                            orderedStyleNames.append(key)
                        }
                    }
                }
            } else if section == "[events]" {
                let lower = line.lowercased()
                if lower.hasPrefix("format:") {
                    eventFormat = splitCommaFields(String(line.dropFirst(7))).map { $0.lowercased() }
                } else if lower.hasPrefix("dialogue:") {
                    let payload = String(line.dropFirst(9)).trimmingCharacters(in: .whitespaces)
                    let keys = eventFormat.isEmpty
                        ? ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
                        : eventFormat
                    let fields = splitCommaFields(payload, maxSplit: max(10, keys.count) - 1)
                    var map: [String: String] = [:]
                    for (idx, k) in keys.enumerated() where idx < fields.count {
                        map[k] = fields[idx]
                    }
                    guard let startStr = map["start"],
                          let endStr = map["end"],
                          let rawStartMs = parseASSTimestampMs(startStr),
                          let rawEndMs = parseASSTimestampMs(endStr),
                          let rawText = map["text"]
                    else { continue }

                    let shiftedStart = max(0, rawStartMs + offsetMs)
                    let shiftedEnd = max(shiftedStart + 10, rawEndMs + offsetMs)
                    let styleName = map["style"] ?? "Default"
                    usedStyleNamesLower.insert(styleName.lowercased())

                    events.append(
                        ASSNonDialogueEvent(
                            layer: Int(map["layer"] ?? "0") ?? 0,
                            startMs: shiftedStart,
                            endMs: shiftedEnd,
                            style: styleName,
                            name: map["name"] ?? "",
                            marginL: map["marginl"] ?? "0",
                            marginR: map["marginr"] ?? "0",
                            marginV: map["marginv"] ?? "0",
                            effect: map["effect"] ?? "",
                            rawText: rawText
                        )
                    )
                }
            }
        }

        // Preserve all styles referenced by the template's events (or all template styles if non-empty)
        let keptStyles: [String] = orderedStyleNames.compactMap { key in
            guard usedStyleNamesLower.isEmpty || usedStyleNamesLower.contains(key) else { return nil }
            return styleLineByNameLower[key]
        }

        return ASSNonDialogueBundle(
            playResX: playResX,
            playResY: playResY,
            rawStyleLines: keptStyles,
            events: events
        )
    }

    // MARK: - Helpers

    private static func matches(pattern: String, in text: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return false }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return re.firstMatch(in: text, options: [], range: range) != nil
    }

    private static func splitCommaFields(_ input: String, maxSplit: Int? = nil) -> [String] {
        var result: [String] = []
        var current = ""
        var splits = 0
        for ch in input {
            if ch == "," && (maxSplit == nil || splits < maxSplit!) {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                splits += 1
            } else {
                current.append(ch)
            }
        }
        result.append(current.trimmingCharacters(in: .whitespaces))
        return result
    }

    private static func parseASSTimestampMs(_ raw: String) -> Int? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = cleaned.split(separator: ":")
        guard parts.count == 3,
              let hours = Int(parts[0]),
              let minutes = Int(parts[1])
        else { return nil }
        let secParts = parts[2].split(separator: ".")
        guard let seconds = Int(secParts[0]) else { return nil }
        let fracStr = secParts.count > 1 ? String(secParts[1]) : "0"
        let ms: Int
        if fracStr.count == 2, let cs = Int(fracStr) {
            ms = cs * 10
        } else if let rawFrac = Int(fracStr.padding(toLength: 3, withPad: "0", startingAt: 0).prefix(3)) {
            ms = rawFrac
        } else {
            ms = 0
        }
        return max(0, ((hours * 3600 + minutes * 60 + seconds) * 1000) + ms)
    }
}
