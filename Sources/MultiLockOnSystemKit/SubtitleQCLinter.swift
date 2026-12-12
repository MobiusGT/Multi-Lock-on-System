import Foundation

// MARK: - Pre-Export Aegisub-Style Subtitle QC Linter (S-040)

public enum SubtitleQCSeverity: String, CaseIterable, Codable, Sendable {
    case error
    case warning

    public var title: String {
        switch self {
        case .error: "Error"
        case .warning: "Warning"
        }
    }

    public var symbol: String {
        switch self {
        case .error: "exclamationmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        }
    }
}

public enum SubtitleQCCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case readingSpeed = "reading_speed"
    case lineLength = "line_length"
    case flashDuration = "flash_duration"
    case overlap = "overlap"
    case punctuationHygiene = "punctuation_hygiene"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .readingSpeed: "Reading Speed (CPS)"
        case .lineLength: "Line Length & Row Count"
        case .flashDuration: "Flash / Duration"
        case .overlap: "Unintended Overlap"
        case .punctuationHygiene: "Punctuation & Hygiene"
        }
    }

    public var symbol: String {
        switch self {
        case .readingSpeed: "gauge.with.needle.fill"
        case .lineLength: "text.alignleft"
        case .flashDuration: "bolt.fill"
        case .overlap: "square.on.square"
        case .punctuationHygiene: "textformat.abc.dottedunderline"
        }
    }
}

/// Pure value-type subtitle cue input consumed by `SubtitleQCLinter` (works for both Extraction Jobs and Sub Compare Master Tracks).
public struct SubtitleQCCueInput: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zone: ZoneKind
    public var text: String
    public var isTypeset: Bool
    public var isNoise: Bool

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: ZoneKind = .bottom,
        text: String,
        isTypeset: Bool = false,
        isNoise: Bool = false
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.zone = zone
        self.text = text
        self.isTypeset = isTypeset
        self.isNoise = isNoise
    }

    public init(id: UUID = UUID(), exportable: ExportableSubtitleCue) {
        self.id = id
        self.index = exportable.index
        self.startMs = exportable.startMs
        self.endMs = exportable.endMs
        self.zone = exportable.zone
        self.text = exportable.text
        self.isTypeset = exportable.isTypeset
        self.isNoise = exportable.isNoise
    }
}

/// Single categorized pre-export QC finding with jump target metadata.
public struct SubtitleQCIssue: Identifiable, Equatable, Sendable {
    public var id: String
    public var severity: SubtitleQCSeverity
    public var category: SubtitleQCCategory
    public var cueIndex: Int
    public var cueID: UUID
    public var timecodeLabel: String
    public var summary: String
    public var measuredValue: String

    public init(
        id: String,
        severity: SubtitleQCSeverity,
        category: SubtitleQCCategory,
        cueIndex: Int,
        cueID: UUID,
        timecodeLabel: String,
        summary: String,
        measuredValue: String
    ) {
        self.id = id
        self.severity = severity
        self.category = category
        self.cueIndex = cueIndex
        self.cueID = cueID
        self.timecodeLabel = timecodeLabel
        self.summary = summary
        self.measuredValue = measuredValue
    }
}

/// Aggregated result returned by `SubtitleQCLinter.lint(...)`.
public struct SubtitleQCReport: Equatable, Sendable {
    public var issues: [SubtitleQCIssue]

    public var errorCount: Int {
        issues.filter { $0.severity == .error }.count
    }

    public var warningCount: Int {
        issues.filter { $0.severity == .warning }.count
    }

    public var isClean: Bool {
        issues.isEmpty
    }

    public var presentCategories: [SubtitleQCCategory] {
        SubtitleQCCategory.allCases.filter { cat in
            issues.contains { $0.category == cat }
        }
    }

    public func issues(in category: SubtitleQCCategory) -> [SubtitleQCIssue] {
        issues.filter { $0.category == category }
    }

    public init(issues: [SubtitleQCIssue] = []) {
        self.issues = issues
    }
}

/// Fast pure-Swift pre-export Aegisub-style QC linter checking reading speed (CPS),
/// line length & row count, sub-minimum flash duration, same-zone overlaps, and punctuation/tag hygiene.
public enum SubtitleQCLinter: Sendable {
    public static let warningCPSThreshold: Double = 22.0
    public static let errorCPSThreshold: Double = 28.0
    public static let maxVisualLines: Int = 2
    public static let maxLineCharacters: Int = 42
    public static let minDurationMs: Int = 500

    public static func lint(
        cues: [SubtitleQCCueInput],
        assStyle: ASSStyleOptions
    ) -> SubtitleQCReport {
        lint(cues: cues, globalTimingOffsetMs: assStyle.globalTimingOffsetMs)
    }

    public static func lint(
        cues: [SubtitleQCCueInput],
        globalTimingOffsetMs: Int = 0
    ) -> SubtitleQCReport {
        let activeCues = cues.filter { !$0.isNoise }
        guard !activeCues.isEmpty else { return SubtitleQCReport(issues: []) }

        var issues: [SubtitleQCIssue] = []

        struct ShiftedCue {
            let cue: SubtitleQCCueInput
            let shiftedStart: Int
            let shiftedEnd: Int
            let timecode: String
        }

        var shiftedDialogueByZone: [ZoneKind: [ShiftedCue]] = [:]

        let offset = SubtitleTime.clamp(globalTimingOffsetMs)
        for cue in activeCues {
            let shiftedStart = max(0, SubtitleTime.clamp(cue.startMs) + offset)
            let shiftedEnd = SubtitleTime.clamp(cue.endMs) + offset
            let durationMs = shiftedEnd - shiftedStart
            let timecode = "\(formatShortTimecode(shiftedStart)) → \(formatShortTimecode(max(0, shiftedEnd)))"

            if !cue.isTypeset {
                shiftedDialogueByZone[cue.zone, default: []].append(
                    ShiftedCue(cue: cue, shiftedStart: shiftedStart, shiftedEnd: shiftedEnd, timecode: timecode)
                )
            }

            let rawText = String(decoding: cue.text.utf16.prefix(2000), as: UTF16.self)
            let visibleLines = extractVisibleLines(from: rawText)
            let visibleFlat = visibleLines.joined(separator: " ")
            let visibleCharCount = visibleLines.reduce(0) { $0 + $1.count }

            // Rule 5a: Empty text
            if visibleCharCount == 0 {
                issues.append(
                    SubtitleQCIssue(
                        id: "qc-empty-\(cue.id.uuidString)",
                        severity: .error,
                        category: .punctuationHygiene,
                        cueIndex: cue.index,
                        cueID: cue.id,
                        timecodeLabel: timecode,
                        summary: "Empty subtitle text",
                        measuredValue: "0 chars"
                    )
                )
            }

            // Rule 3: Sub-minimum flash / zero-or-negative duration
            if durationMs <= 0 {
                issues.append(
                    SubtitleQCIssue(
                        id: "qc-negdur-\(cue.id.uuidString)",
                        severity: .error,
                        category: .flashDuration,
                        cueIndex: cue.index,
                        cueID: cue.id,
                        timecodeLabel: timecode,
                        summary: "Zero or negative duration",
                        measuredValue: "\(durationMs) ms"
                    )
                )
            } else if durationMs < minDurationMs {
                issues.append(
                    SubtitleQCIssue(
                        id: "qc-flash-\(cue.id.uuidString)",
                        severity: .warning,
                        category: .flashDuration,
                        cueIndex: cue.index,
                        cueID: cue.id,
                        timecodeLabel: timecode,
                        summary: "Sub-minimum flash cue (< \(minDurationMs) ms)",
                        measuredValue: "\(durationMs) ms"
                    )
                )
            }

            // Rule 1: Reading speed spike (> 22.0 CPS warning, > 28.0 CPS error)
            if durationMs > 0 && visibleCharCount > 0 {
                let cps = Double(visibleCharCount) / (Double(durationMs) / 1000.0)
                if cps > errorCPSThreshold {
                    issues.append(
                        SubtitleQCIssue(
                            id: "qc-cps-err-\(cue.id.uuidString)",
                            severity: .error,
                            category: .readingSpeed,
                            cueIndex: cue.index,
                            cueID: cue.id,
                            timecodeLabel: timecode,
                            summary: "Extreme reading speed (> \(Int(errorCPSThreshold)) CPS)",
                            measuredValue: String(format: "%.1f CPS", cps)
                        )
                    )
                } else if cps > warningCPSThreshold {
                    issues.append(
                        SubtitleQCIssue(
                            id: "qc-cps-warn-\(cue.id.uuidString)",
                            severity: .warning,
                            category: .readingSpeed,
                            cueIndex: cue.index,
                            cueID: cue.id,
                            timecodeLabel: timecode,
                            summary: "Fast reading speed (> \(Int(warningCPSThreshold)) CPS)",
                            measuredValue: String(format: "%.1f CPS", cps)
                        )
                    )
                }
            }

            // Rule 2: Line length / visual row count (skipping isTypeset signs)
            if !cue.isTypeset && visibleCharCount > 0 {
                if visibleLines.count > maxVisualLines {
                    issues.append(
                        SubtitleQCIssue(
                            id: "qc-rows-\(cue.id.uuidString)",
                            severity: .warning,
                            category: .lineLength,
                            cueIndex: cue.index,
                            cueID: cue.id,
                            timecodeLabel: timecode,
                            summary: "More than \(maxVisualLines) visual lines",
                            measuredValue: "\(visibleLines.count) lines"
                        )
                    )
                }
                if let longest = visibleLines.map(\.count).max(), longest > maxLineCharacters {
                    issues.append(
                        SubtitleQCIssue(
                            id: "qc-maxlen-\(cue.id.uuidString)",
                            severity: .warning,
                            category: .lineLength,
                            cueIndex: cue.index,
                            cueID: cue.id,
                            timecodeLabel: timecode,
                            summary: "Single line exceeds \(maxLineCharacters) characters",
                            measuredValue: "\(longest) chars"
                        )
                    )
                }
            }

            // Rule 5b: Punctuation & tag hygiene
            if visibleCharCount > 0 {
                if let tagProblem = detectUnclosedTags(in: rawText) {
                    issues.append(
                        SubtitleQCIssue(
                            id: "qc-tags-\(cue.id.uuidString)",
                            severity: .error,
                            category: .punctuationHygiene,
                            cueIndex: cue.index,
                            cueID: cue.id,
                            timecodeLabel: timecode,
                            summary: tagProblem.summary,
                            measuredValue: tagProblem.token
                        )
                    )
                }

                if let punctProblem = detectPunctuationGlitch(in: visibleFlat, rawText: rawText) {
                    issues.append(
                        SubtitleQCIssue(
                            id: "qc-punct-\(cue.id.uuidString)",
                            severity: .warning,
                            category: .punctuationHygiene,
                            cueIndex: cue.index,
                            cueID: cue.id,
                            timecodeLabel: timecode,
                            summary: punctProblem.summary,
                            measuredValue: punctProblem.token
                        )
                    )
                }
            }
        }

        // Rule 4: Unintended same-zone dialogue overlaps after timing offset
        for (zone, list) in shiftedDialogueByZone {
            let sorted = list.sorted { lhs, rhs in
                if lhs.shiftedStart != rhs.shiftedStart { return lhs.shiftedStart < rhs.shiftedStart }
                if lhs.shiftedEnd != rhs.shiftedEnd { return lhs.shiftedEnd < rhs.shiftedEnd }
                return lhs.cue.index < rhs.cue.index
            }
            guard sorted.count >= 2 else { continue }
            var prev = sorted[0]
            for idx in 1..<sorted.count {
                let curr = sorted[idx]
                if curr.shiftedStart < prev.shiftedEnd {
                    let overlapMs = prev.shiftedEnd - curr.shiftedStart
                    issues.append(
                        SubtitleQCIssue(
                            id: "qc-overlap-\(curr.cue.id.uuidString)-\(prev.cue.index)",
                            severity: .warning,
                            category: .overlap,
                            cueIndex: curr.cue.index,
                            cueID: curr.cue.id,
                            timecodeLabel: curr.timecode,
                            summary: "Overlaps cue #\(prev.cue.index) (\(zone.rawValue) zone)",
                            measuredValue: "\(overlapMs) ms"
                        )
                    )
                }
                if curr.shiftedEnd > prev.shiftedEnd {
                    prev = curr
                }
            }
        }

        issues.sort { lhs, rhs in
            if lhs.severity != rhs.severity {
                return lhs.severity == .error
            }
            if lhs.cueIndex != rhs.cueIndex { return lhs.cueIndex < rhs.cueIndex }
            return lhs.id < rhs.id
        }

        return SubtitleQCReport(issues: issues)
    }

    // MARK: - Inspection Helpers

    /// Strips `{...}` ASS override blocks and HTML tags, splitting on `\N` and `\n`.
    public static func extractVisibleLines(from rawText: String) -> [String] {
        var working = String(decoding: rawText.utf16.prefix(2000), as: UTF16.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")
        working = working.replacingOccurrences(of: #"\{[^{}]{0,256}\}"#, with: "", options: .regularExpression)
        working = working.replacingOccurrences(of: #"</?[a-zA-Z][^<>]{0,256}>"#, with: "", options: .regularExpression)
        return working
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    private static func detectUnclosedTags(in rawText: String) -> (summary: String, token: String)? {
        let rawText = String(decoding: rawText.utf16.prefix(2000), as: UTF16.self)
        // Check mismatched HTML <i>...</i>
        let openI = countMatches(of: #"<i\b[^<>]{0,256}>"#, in: rawText, caseInsensitive: true)
        let closeI = countMatches(of: #"</i\s*>"#, in: rawText, caseInsensitive: true)
        if openI != closeI {
            return ("Unclosed <i> italic tag", "<i>")
        }

        // Check unbalanced ASS override braces `{` vs `}`
        var braceDepth = 0
        for ch in rawText {
            if ch == "{" { braceDepth += 1 }
            else if ch == "}" {
                braceDepth -= 1
                if braceDepth < 0 {
                    return ("Stray closing ASS override brace", "}")
                }
            }
        }
        if braceDepth != 0 {
            return ("Unclosed ASS override tag brace", "{")
        }

        // Check mid-line {\i1} without a closing {\i0} or {\r} (leading whole-cue {\i1} is standard ASS)
        if let range = rawText.range(of: #"\{\\[^{}]{0,256}i1[^{}]{0,256}\}"#, options: .regularExpression) {
            let prefixVisible = extractVisibleLines(from: String(rawText[..<range.lowerBound])).joined()
            let suffix = String(rawText[range.upperBound...])
            let hasCloser = suffix.range(of: #"\{\\[^{}]{0,256}(?:i0|r\b)[^{}]{0,256}\}"#, options: .regularExpression) != nil
            if !prefixVisible.isEmpty && !hasCloser {
                return ("Unclosed inline {\\i1} italic tag", "{\\i1}")
            }
        }
        return nil
    }

    private static func detectPunctuationGlitch(in visibleFlat: String, rawText: String) -> (summary: String, token: String)? {
        let visibleFlat = String(decoding: visibleFlat.utf16.prefix(2000), as: UTF16.self)
        // Double period `..` excluding valid ellipses `...`
        if visibleFlat.range(of: #"(?<!\.)\.\.(?!\.)"#, options: .regularExpression) != nil {
            return ("Accidental double period ('..')", "..")
        }
        if visibleFlat.contains(",,") {
            return ("Accidental double comma (',,')", ",,")
        }
        if visibleFlat.range(of: #"\?\?!|!!\?"#, options: .regularExpression) != nil {
            return ("Malformed repeated punctuation ('??!' / '!!?')", "??!")
        }
        if visibleFlat.contains("  ") {
            return ("Repeated consecutive spaces", "double space")
        }
        let rawLines = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\\N", with: "\n")
            .components(separatedBy: "\n")
        if rawLines.contains(where: { $0.hasPrefix("  ") || $0.hasSuffix("  ") }) {
            return ("Leading or trailing double spaces", "whitespace")
        }
        return nil
    }

    private static func countMatches(of pattern: String, in text: String, caseInsensitive: Bool) -> Int {
        guard let re = try? NSRegularExpression(
            pattern: pattern,
            options: caseInsensitive ? [.caseInsensitive] : []
        ) else { return 0 }
        return re.numberOfMatches(in: text, options: [], range: NSRange(location: 0, length: (text as NSString).length))
    }

    private static func formatShortTimecode(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let totalSec = clamped / 1000
        let minutes = totalSec / 60
        let seconds = totalSec % 60
        let tenths = (clamped % 1000) / 100
        return String(format: "%02ld:%02ld.%ld", minutes, seconds, tenths)
    }
}
