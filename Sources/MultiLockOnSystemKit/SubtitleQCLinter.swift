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
    // 12-18 anime release checks
    case japanesePunctuation = "japanese_punctuation"
    case assTagSyntax = "ass_tag_syntax"
    case missingStyle = "missing_style"
    case hangingDialogue = "hanging_dialogue"
    case zoneCollision = "zone_collision"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .readingSpeed: "Reading Speed (CPS)"
        case .lineLength: "Line Length & Row Count"
        case .flashDuration: "Flash / Duration"
        case .overlap: "Unintended Overlap"
        case .punctuationHygiene: "Punctuation & Hygiene"
        case .japanesePunctuation: "Leaked Japanese Punctuation"
        case .assTagSyntax: "ASS Tag Braces"
        case .missingStyle: "Missing Style"
        case .hangingDialogue: "Hanging Dialogue (> 7 s)"
        case .zoneCollision: "Same-Zone Collision"
        }
    }

    public var symbol: String {
        switch self {
        case .readingSpeed: "gauge.with.needle.fill"
        case .lineLength: "text.alignleft"
        case .flashDuration: "bolt.fill"
        case .overlap: "square.on.square"
        case .punctuationHygiene: "textformat.abc.dottedunderline"
        case .japanesePunctuation: "quote.opening"
        case .assTagSyntax: "curlybraces"
        case .missingStyle: "textformat"
        case .hangingDialogue: "hourglass"
        case .zoneCollision: "arrow.up.to.line"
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
    /// 12-18: the event's ASS style when it is known (imported tracks). Nil means the style the
    /// exporter writes for this cue: `Typeset`, `Top` or `Default`.
    public var styleName: String?
    /// 12-21b independent per-cue locks; cues with `.text` locked are skipped by mechanical text fixes.
    public var locks: CueLockFlags

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: ZoneKind = .bottom,
        text: String,
        isTypeset: Bool = false,
        isNoise: Bool = false,
        styleName: String? = nil,
        locks: CueLockFlags = []
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.zone = zone
        self.text = text
        self.isTypeset = isTypeset
        self.isNoise = isNoise
        self.styleName = styleName
        self.locks = locks
    }

    /// The `[V4+ Styles]` name this event uses.
    public var effectiveStyleName: String {
        styleName ?? (isTypeset ? "Typeset" : (zone == .top ? "Top" : "Default"))
    }

    public init(id: UUID = UUID(), exportable: ExportableSubtitleCue, locks: CueLockFlags = []) {
        self.id = id
        self.index = exportable.index
        self.startMs = exportable.startMs
        self.endMs = exportable.endMs
        self.zone = exportable.zone
        self.text = exportable.text
        self.isTypeset = exportable.isTypeset
        self.isNoise = exportable.isNoise
        self.locks = locks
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
    /// 12-18: set when `SubtitleQCFixEngine` can propose a mechanical, wording-preserving fix.
    public var fixKind: SubtitleQCFixKind?

    public init(
        id: String,
        severity: SubtitleQCSeverity,
        category: SubtitleQCCategory,
        cueIndex: Int,
        cueID: UUID,
        timecodeLabel: String,
        summary: String,
        measuredValue: String,
        fixKind: SubtitleQCFixKind? = nil
    ) {
        self.id = id
        self.severity = severity
        self.category = category
        self.cueIndex = cueIndex
        self.cueID = cueID
        self.timecodeLabel = timecodeLabel
        self.summary = summary
        self.measuredValue = measuredValue
        self.fixKind = fixKind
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

    /// 12-18: issues the manual QC Fix-It drawer can propose a fix for.
    public var fixableIssueCount: Int {
        issues.count { $0.fixKind != nil }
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
/// 12-18 adds anime release checks: leaked full-width Japanese punctuation, malformed `{…}` braces,
/// undefined style references, hanging (> 7 s) dialogue and same-zone collisions a Top flip can fix.
/// Linting never changes a cue; fixes are proposed separately by `SubtitleQCFixEngine`.
public enum SubtitleQCLinter: Sendable {
    public static let warningCPSThreshold: Double = 22.0
    public static let errorCPSThreshold: Double = 28.0
    public static let maxVisualLines: Int = 2
    public static let maxLineCharacters: Int = 42
    public static let minDurationMs: Int = 500
    /// 12-18: a single dialogue cue on screen longer than this is flagged as hanging.
    public static let maxDialogueDurationMs: Int = 7_000
    /// 12-18: shorter same-zone overlaps are timing slips (see Unintended Overlap), not collisions.
    public static let minCollisionOverlapMs: Int = 500
    /// 12-18: full-width punctuation that should not survive into English dialogue.
    public static let leakedJapanesePunctuation: Set<Character> = ["「", "」", "『", "』", "。", "、", "！", "？", "\u{3000}"]

    /// `availableStyleNames` turns on the missing-style check; pass the `[V4+ Styles]` names the export
    /// writes (see `styleNames(inASS:)`). Nil skips it.
    public static func lint(
        cues: [SubtitleQCCueInput],
        assStyle: ASSStyleOptions,
        availableStyleNames: Set<String>? = nil
    ) -> SubtitleQCReport {
        lint(cues: cues, globalTimingOffsetMs: assStyle.globalTimingOffsetMs, availableStyleNames: availableStyleNames)
    }

    public static func lint(
        cues: [SubtitleQCCueInput],
        globalTimingOffsetMs: Int = 0,
        availableStyleNames: Set<String>? = nil
    ) -> SubtitleQCReport {
        let definedStyles = availableStyleNames.map { Set($0.map(normalizedStyleName)) }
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
                            measuredValue: tagProblem.token,
                            fixKind: !cue.isTypeset && italicRepairNeeded(in: rawText) ? .repairItalics : nil
                        )
                    )
                }

                if let punctProblem = detectPunctuationGlitch(in: visibleFlat, rawText: rawText) {
                    let isSpacing = punctProblem.token == "double space" || punctProblem.token == "whitespace"
                    issues.append(
                        SubtitleQCIssue(
                            id: "qc-punct-\(cue.id.uuidString)",
                            severity: .warning,
                            category: .punctuationHygiene,
                            cueIndex: cue.index,
                            cueID: cue.id,
                            timecodeLabel: timecode,
                            summary: punctProblem.summary,
                            measuredValue: punctProblem.token,
                            fixKind: isSpacing && !cue.isTypeset && SubtitleQCFixEngine.collapsingSpaces(in: rawText) != rawText ? .collapseSpaces : nil
                        )
                    )
                }
            }

            // 12-18 Rule 6: leaked full-width Japanese punctuation in English dialogue (outside `{…}`).
            if !cue.isTypeset {
                let leaked = leakedJapanesePunctuation(in: rawText)
                if !leaked.isEmpty {
                    issues.append(
                        SubtitleQCIssue(
                            id: "qc-jpunct-\(cue.id.uuidString)",
                            severity: .error,
                            category: .japanesePunctuation,
                            cueIndex: cue.index,
                            cueID: cue.id,
                            timecodeLabel: timecode,
                            summary: "Full-width Japanese punctuation in English dialogue",
                            measuredValue: leaked.map { $0 == "\u{3000}" ? "ideographic space" : String($0) }.joined(separator: " "),
                            fixKind: .normalizeJapanesePunctuation
                        )
                    )
                }
            }

            // 12-18 Rule 7: malformed `{…}` override braces (escape-aware: `\{` and `\}` are literal braces).
            if let braceProblem = overrideBraceProblem(in: rawText) {
                issues.append(
                    SubtitleQCIssue(
                        id: "qc-braces-\(cue.id.uuidString)",
                        severity: .error,
                        category: .assTagSyntax,
                        cueIndex: cue.index,
                        cueID: cue.id,
                        timecodeLabel: timecode,
                        summary: braceProblem.summary,
                        measuredValue: braceProblem.token
                    )
                )
            }

            // 12-18 Rule 8: style references missing from `[V4+ Styles]` (only when the names are known).
            if let definedStyles {
                let missing = styleReferences(of: cue).filter { !definedStyles.contains($0) }
                if let first = missing.first {
                    issues.append(
                        SubtitleQCIssue(
                            id: "qc-style-\(cue.id.uuidString)",
                            severity: .error,
                            category: .missingStyle,
                            cueIndex: cue.index,
                            cueID: cue.id,
                            timecodeLabel: timecode,
                            summary: "Style “\(first)” is not defined in [V4+ Styles]",
                            measuredValue: missing.joined(separator: ", ")
                        )
                    )
                }
            }

            // 12-18 Rule 9: hanging dialogue. Signs legitimately stay up longer.
            if !cue.isTypeset && visibleCharCount > 0 && durationMs > maxDialogueDurationMs {
                issues.append(
                    SubtitleQCIssue(
                        id: "qc-hanging-\(cue.id.uuidString)",
                        severity: .warning,
                        category: .hangingDialogue,
                        cueIndex: cue.index,
                        cueID: cue.id,
                        timecodeLabel: timecode,
                        summary: "Dialogue stays on screen longer than \(maxDialogueDurationMs / 1_000) s",
                        measuredValue: String(format: "%.1f s", Double(durationMs) / 1_000)
                    )
                )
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

        // 12-18 Rule 10: same-zone collisions that a Top (\an8) flip resolves cleanly.
        for collision in zoneCollisions(cues: cues, globalTimingOffsetMs: globalTimingOffsetMs) {
            guard let cue = activeCues.first(where: { $0.id == collision.promotedCueID }) else { continue }
            let start = max(0, SubtitleTime.clamp(cue.startMs) + offset)
            let end = SubtitleTime.clamp(cue.endMs) + offset
            issues.append(
                SubtitleQCIssue(
                    id: "qc-collision-\(cue.id.uuidString)",
                    severity: .warning,
                    category: .zoneCollision,
                    cueIndex: cue.index,
                    cueID: cue.id,
                    timecodeLabel: "\(formatShortTimecode(start)) → \(formatShortTimecode(max(0, end)))",
                    summary: "Stacks on cue #\(collision.partnerCueIndex) in the Bottom zone; Top (\\an8) is free",
                    measuredValue: "\(collision.overlapMs) ms",
                    fixKind: .moveToTopZone
                )
            )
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
        if htmlItalicBalance(in: rawText) != 0 {
            return ("Unclosed <i> italic tag", "<i>")
        }

        // 12-18: unbalanced `{`/`}` braces moved to the escape-aware ASS Tag Braces check (`overrideBraceProblem`).

        // Check mid-line {\i1} without a closing {\i0} or {\r} (leading whole-cue {\i1} is standard ASS)
        if hasUnclosedInlineASSItalic(in: rawText) {
            return ("Unclosed inline {\\i1} italic tag", "{\\i1}")
        }
        return nil
    }

    /// `<i>` openers minus `</i>` closers.
    static func htmlItalicBalance(in rawText: String) -> Int {
        countMatches(of: #"<i\b[^<>]{0,256}>"#, in: rawText, caseInsensitive: true)
            - countMatches(of: #"</i\s*>"#, in: rawText, caseInsensitive: true)
    }

    /// A mid-line `{\i1}` with no later `{\i0}` or `{\r}`.
    static func hasUnclosedInlineASSItalic(in rawText: String) -> Bool {
        guard let range = rawText.range(of: #"\{\\[^{}]{0,256}i1[^{}]{0,256}\}"#, options: .regularExpression) else {
            return false
        }
        let prefixVisible = extractVisibleLines(from: String(rawText[..<range.lowerBound])).joined()
        let suffix = String(rawText[range.upperBound...])
        let hasCloser = suffix.range(of: #"\{\\[^{}]{0,256}(?:i0|r\b)[^{}]{0,256}\}"#, options: .regularExpression) != nil
        return !prefixVisible.isEmpty && !hasCloser
    }

    /// True when closing the italics at the end of the cue resolves the tag finding without any visible
    /// change (missing `</i>` closers or a trailing unclosed `{\i1}`). Stray closers are ambiguous and left alone.
    static func italicRepairNeeded(in rawText: String) -> Bool {
        let rawText = String(decoding: rawText.utf16.prefix(2000), as: UTF16.self)
        return htmlItalicBalance(in: rawText) > 0 || hasUnclosedInlineASSItalic(in: rawText)
    }

    // MARK: - 12-18 Anime Release Helpers

    /// Leaked full-width punctuation, in order of first appearance, on visual lines that read as English
    /// (more Latin than Japanese/CJK letters). Pure Japanese lines and `{…}` tags are ignored.
    public static func leakedJapanesePunctuation(in rawText: String) -> [Character] {
        let lines = ASSTextLexer.visibleLines(rawText)
        var found: [Character] = []
        for line in lines where isLatinDominant(line) {
            for character in line where leakedJapanesePunctuation.contains(character) && !found.contains(character) {
                found.append(character)
            }
        }
        return found
    }

    /// More Latin letters than kana, kanji or hangul. A line with no Latin letters never qualifies.
    public static func isLatinDominant(_ line: String) -> Bool {
        var latin = 0
        var cjk = 0
        for scalar in line.unicodeScalars {
            switch scalar.value {
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F:
                if scalar.properties.isAlphabetic { latin += 1 }
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,
                 0xFF66...0xFF9F, 0x1100...0x11FF, 0xAC00...0xD7AF:
                cjk += 1
            default:
                continue
            }
        }
        return latin > 0 && latin > cjk
    }

    /// The first unclosed `{`, stray `}` or nested `{` inside an override block. `\{` and `\}` outside a
    /// block are literal braces and never count.
    public static func overrideBraceProblem(in rawText: String) -> (summary: String, token: String)? {
        var inBlock = false
        var index = rawText.startIndex
        while index < rawText.endIndex {
            let character = rawText[index]
            if character == "\\", !inBlock {
                let next = rawText.index(after: index)
                if next < rawText.endIndex, rawText[next] == "{" || rawText[next] == "}" {
                    index = rawText.index(after: next)
                    continue
                }
            } else if character == "{" {
                if inBlock { return ("Nested { inside an ASS override block", "{") }
                inBlock = true
            } else if character == "}" {
                if !inBlock { return ("Stray } outside an ASS override block", "}") }
                inBlock = false
            }
            index = rawText.index(after: index)
        }
        return inBlock ? ("Unclosed { ASS override block", "{") : nil
    }

    /// `[V4+ Styles]` (or `[V4 Styles]`) names in a rendered script, normalized like libass
    /// (trimmed, leading `*` dropped).
    public static func styleNames(inASS ass: String) -> Set<String> {
        var names: Set<String> = []
        var inStyles = false
        for rawLine in ass.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") {
                let header = line.lowercased()
                inStyles = header == "[v4+ styles]" || header == "[v4 styles]"
                continue
            }
            guard inStyles, line.lowercased().hasPrefix("style:") else { continue }
            let body = line.dropFirst("style:".count)
            let name = normalizedStyleName(String(body.prefix { $0 != "," }))
            if !name.isEmpty { names.insert(name) }
        }
        return names
    }

    static func normalizedStyleName(_ name: String) -> String {
        var trimmed = name.trimmingCharacters(in: .whitespaces)
        while trimmed.hasPrefix("*") { trimmed.removeFirst() }
        return trimmed
    }

    /// The event style plus every `\r<Style>` reset inside override blocks, normalized and deduplicated.
    static func styleReferences(of cue: SubtitleQCCueInput) -> [String] {
        var references = [normalizedStyleName(cue.effectiveStyleName)]
        for segment in ASSTextLexer.segments(cue.text) where segment.kind == .overrideBlock {
            for tag in segment.text.split(separator: "\\").dropFirst() {
                guard tag.first == "r" else { continue }
                let name = normalizedStyleName(String(tag.dropFirst().prefix { $0 != "}" && $0 != "{" }))
                if !name.isEmpty, !references.contains(name) { references.append(name) }
            }
        }
        return references
    }

    /// Bottom-zone dialogue pairs overlapping by at least `minCollisionOverlapMs` where moving one cue to
    /// Top (`\an8`) clears the collision: the moved cue (the shorter one, else the later one) must carry no
    /// position or alignment override and must not overlap any Top dialogue or another moved cue.
    /// Greedy in start order, so the result is deterministic.
    public static func zoneCollisions(
        cues: [SubtitleQCCueInput],
        globalTimingOffsetMs: Int = 0
    ) -> [SubtitleQCZoneCollision] {
        struct Span {
            let cue: SubtitleQCCueInput
            let start: Int
            let end: Int
            var duration: Int { end - start }
        }
        let offset = SubtitleTime.clamp(globalTimingOffsetMs)
        let dialogue = cues.filter { !$0.isNoise && !$0.isTypeset }.map { cue in
            Span(cue: cue, start: max(0, SubtitleTime.clamp(cue.startMs) + offset), end: SubtitleTime.clamp(cue.endMs) + offset)
        }
        let bottom = dialogue.filter { $0.cue.zone == .bottom && $0.end > $0.start }.sorted {
            if $0.start != $1.start { return $0.start < $1.start }
            if $0.end != $1.end { return $0.end < $1.end }
            return $0.cue.index < $1.cue.index
        }
        var occupiedTop = dialogue.filter { $0.cue.zone == .top }.map { ($0.start, $0.end) }
        var moved: Set<UUID> = []
        var collisions: [SubtitleQCZoneCollision] = []

        func canMove(_ span: Span) -> Bool {
            !hasPositionOverride(span.cue.text) && !occupiedTop.contains { $0.0 < span.end && span.start < $0.1 }
        }

        for (offsetA, first) in bottom.enumerated() {
            for second in bottom[(offsetA + 1)...] {
                guard second.start < first.end else { break }
                let overlap = min(first.end, second.end) - second.start
                guard overlap >= minCollisionOverlapMs,
                      !moved.contains(first.cue.id), !moved.contains(second.cue.id) else { continue }
                // Prefer the shorter cue; on a tie, the later (secondary) one.
                let preferred = second.duration <= first.duration ? (second, first) : (first, second)
                for (candidate, partner) in [preferred, (preferred.1, preferred.0)] where canMove(candidate) {
                    moved.insert(candidate.cue.id)
                    occupiedTop.append((candidate.start, candidate.end))
                    collisions.append(SubtitleQCZoneCollision(
                        promotedCueID: candidate.cue.id, promotedCueIndex: candidate.cue.index,
                        partnerCueID: partner.cue.id, partnerCueIndex: partner.cue.index, overlapMs: overlap
                    ))
                    break
                }
            }
        }
        return collisions
    }

    /// `\pos`, `\move`, `\an` or legacy `\a` overrides pin an event, so a zone flip would not move it.
    static func hasPositionOverride(_ text: String) -> Bool {
        ASSTextLexer.segments(text).contains { segment in
            segment.kind == .overrideBlock
                && segment.text.range(of: #"\\(?:pos|move|an?\d)"#, options: .regularExpression) != nil
        }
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

/// 12-18: a same-zone stack that moving `promotedCueID` to Top (`\an8`) resolves.
public struct SubtitleQCZoneCollision: Equatable, Sendable {
    public var promotedCueID: UUID
    public var promotedCueIndex: Int
    public var partnerCueID: UUID
    public var partnerCueIndex: Int
    public var overlapMs: Int

    public init(promotedCueID: UUID, promotedCueIndex: Int, partnerCueID: UUID, partnerCueIndex: Int, overlapMs: Int) {
        self.promotedCueID = promotedCueID
        self.promotedCueIndex = promotedCueIndex
        self.partnerCueID = partnerCueID
        self.partnerCueIndex = partnerCueIndex
        self.overlapMs = overlapMs
    }
}
