import Foundation

// MARK: - 12-18 ASS Text Lexer

/// What one lexed piece of a cue string is.
public enum ASSTextSegmentKind: String, Equatable, Sendable {
    /// Visible dialogue text. The only kind Find & Replace and the QC fixes may change.
    case text
    /// A `{…}` override block such as `{\an8\pos(100,200)\i1}`, or an unterminated `{…` tail.
    case overrideBlock
    /// `\N`, `\n`, `\h`, `\{` or `\}`.
    case escape
}

public struct ASSTextSegment: Equatable, Sendable {
    public var kind: ASSTextSegmentKind
    public var text: String

    public init(kind: ASSTextSegmentKind, text: String) {
        self.kind = kind
        self.text = text
    }

    /// `\N` and `\n` start a new visual line.
    public var isLineBreak: Bool { kind == .escape && (text == "\\N" || text == "\\n") }
}

/// Splits ASS event text into visible text runs, override blocks and escapes.
/// Joining the segments in order always reproduces the input exactly.
public enum ASSTextLexer {
    private static let escapedCharacters: Set<Character> = ["N", "n", "h", "{", "}"]

    public static func segments(_ text: String) -> [ASSTextSegment] {
        var segments: [ASSTextSegment] = []
        var run = ""
        var index = text.startIndex

        func flushRun() {
            guard !run.isEmpty else { return }
            segments.append(ASSTextSegment(kind: .text, text: run))
            run = ""
        }

        while index < text.endIndex {
            let character = text[index]
            if character == "\\" {
                let next = text.index(after: index)
                if next < text.endIndex, escapedCharacters.contains(text[next]) {
                    flushRun()
                    segments.append(ASSTextSegment(kind: .escape, text: String(text[index...next])))
                    index = text.index(after: next)
                    continue
                }
            } else if character == "{" {
                flushRun()
                // libass ends a block at the first `}`; a block with no `}` runs to the end of the event.
                var end = text.index(after: index)
                while end < text.endIndex, text[end] != "}" {
                    end = text.index(after: end)
                }
                if end < text.endIndex { end = text.index(after: end) }
                segments.append(ASSTextSegment(kind: .overrideBlock, text: String(text[index..<end])))
                index = end
                continue
            }
            run.append(character)
            index = text.index(after: index)
        }
        flushRun()
        return segments
    }

    /// Visible text per visual line (`\N`, `\n` and real newlines split lines, `\h` is a space,
    /// override blocks are dropped).
    public static func visibleLines(_ text: String) -> [String] {
        var lines = [""]
        for segment in segments(text) {
            switch segment.kind {
            case .overrideBlock:
                continue
            case .escape:
                if segment.isLineBreak {
                    lines.append("")
                } else if segment.text == "\\h" {
                    lines[lines.count - 1].append(" ")
                } else {
                    lines[lines.count - 1].append(segment.text == "\\{" ? "{" : "}")
                }
            case .text:
                for character in segment.text {
                    if character.isNewline { lines.append("") } else { lines[lines.count - 1].append(character) }
                }
            }
        }
        return lines
    }

    /// Rewrites only visible text characters. `transform` receives each character with its visual line
    /// and its original neighbours on that line (`\h` reads as a space and escaped braces as braces;
    /// override blocks are invisible) and returns the replacement, or nil to keep it. Override blocks
    /// and escapes always pass through untouched.
    public static func mapVisibleCharacters(
        _ text: String,
        transform: (ASSVisibleCharacter) -> String?
    ) -> String {
        let pieces = segments(text)

        // Pass 1: the visible stream with line numbers, for neighbour lookups.
        var stream: [(character: Character, line: Int)] = []
        var line = 0
        for segment in pieces {
            switch segment.kind {
            case .overrideBlock:
                continue
            case .escape:
                if segment.isLineBreak {
                    line += 1
                } else {
                    stream.append((segment.text == "\\h" ? " " : (segment.text == "\\{" ? "{" : "}"), line))
                }
            case .text:
                for character in segment.text {
                    if character.isNewline { line += 1 } else { stream.append((character, line)) }
                }
            }
        }

        // Pass 2: rebuild, transforming only characters that came from text runs.
        var output = ""
        output.reserveCapacity(text.utf8.count)
        var cursor = 0
        line = 0
        for segment in pieces {
            switch segment.kind {
            case .overrideBlock:
                output += segment.text
            case .escape:
                if segment.isLineBreak { line += 1 } else { cursor += 1 }
                output += segment.text
            case .text:
                for character in segment.text {
                    if character.isNewline {
                        output.append(character)
                        line += 1
                        continue
                    }
                    let previous = cursor > 0 && stream[cursor - 1].line == line ? stream[cursor - 1].character : nil
                    let next = cursor + 1 < stream.count && stream[cursor + 1].line == line ? stream[cursor + 1].character : nil
                    let context = ASSVisibleCharacter(character: character, line: line, previous: previous, next: next)
                    output += transform(context) ?? String(character)
                    cursor += 1
                }
            }
        }
        return output
    }
}

/// One visible character handed to `ASSTextLexer.mapVisibleCharacters`, with its original neighbours
/// on the same visual line (nil at a line edge).
public struct ASSVisibleCharacter: Equatable, Sendable {
    public var character: Character
    public var line: Int
    public var previous: Character?
    public var next: Character?
}

// MARK: - 12-18 ASS-Tag-Safe Find & Replace

/// Why a Find & Replace query can't run. Shown inline next to the fields; nothing throws past the engine.
public enum FindReplacePatternError: Error, Equatable, Sendable {
    case emptyQuery
    case invalidRegex
    case missingCaptureGroup(reference: Int, available: Int)

    public var message: String {
        switch self {
        case .emptyQuery:
            "Enter text to find"
        case .invalidRegex:
            "Invalid regular expression. Check brackets, parentheses and escapes."
        case let .missingCaptureGroup(reference, available):
            available == 0
                ? "Replacement uses $\(reference), but the pattern has no capture groups"
                : "Replacement uses $\(reference), but the pattern has only \(available) capture \(available == 1 ? "group" : "groups")"
        }
    }
}

/// One cue or Master row offered to `ASSTagSafeReplaceEngine.preview`.
public struct FindReplaceItem: Identifiable, Equatable, Sendable {
    /// `SubtitleCue.uid` or `SubCompareRow.id`.
    public var id: UUID
    public var cueIndex: Int
    public var startMs: Int
    public var text: String
    /// Extraction Job (or Sub Compare session) the cue belongs to. Set for season scope.
    public var episodeID: UUID?
    public var episodeTitle: String?
    /// 12-21b independent per-cue locks; items with `.text` locked are skipped and counted.
    public var locks: CueLockFlags

    public init(
        id: UUID, cueIndex: Int, startMs: Int, text: String,
        episodeID: UUID? = nil, episodeTitle: String? = nil,
        locks: CueLockFlags = []
    ) {
        self.id = id
        self.cueIndex = cueIndex
        self.startMs = startMs
        self.text = text
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.locks = locks
    }
}

/// A previewed rewrite of one cue. Nothing is written until the host applies it.
public struct FindReplaceMatchProposal: Identifiable, Equatable, Sendable {
    public var id: UUID { cueID }
    public var cueID: UUID
    public var cueIndex: Int
    public var startMs: Int
    public var episodeID: UUID?
    public var episodeTitle: String?
    public var beforeText: String
    public var afterText: String
    public var matchCount: Int
    /// Matches found inside `{…}` override blocks or escapes and left alone.
    public var skippedTagCount: Int

    public init(
        cueID: UUID, cueIndex: Int, startMs: Int, episodeID: UUID? = nil, episodeTitle: String? = nil,
        beforeText: String, afterText: String, matchCount: Int, skippedTagCount: Int
    ) {
        self.cueID = cueID
        self.cueIndex = cueIndex
        self.startMs = startMs
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.beforeText = beforeText
        self.afterText = afterText
        self.matchCount = matchCount
        self.skippedTagCount = skippedTagCount
    }
}

/// Deterministic preview for a query: proposals in input order plus totals, or an inline error.
public struct FindReplacePreview: Equatable, Sendable {
    public var proposals: [FindReplaceMatchProposal]
    public var totalMatches: Int
    /// Tag and escape matches skipped across every scanned cue, including cues with no visible match.
    public var totalSkippedTagMatches: Int
    /// 12-21b cues that matched the query but were skipped because `.text` is locked.
    public var skippedLockedCount: Int
    public var error: FindReplacePatternError?

    public init(
        proposals: [FindReplaceMatchProposal] = [], totalMatches: Int = 0,
        totalSkippedTagMatches: Int = 0, skippedLockedCount: Int = 0, error: FindReplacePatternError? = nil
    ) {
        self.proposals = proposals
        self.totalMatches = totalMatches
        self.totalSkippedTagMatches = totalSkippedTagMatches
        self.skippedLockedCount = skippedLockedCount
        self.error = error
    }

    public static let empty = FindReplacePreview()

    public var episodeCount: Int {
        Set(proposals.compactMap(\.episodeID)).count
    }
}

/// Result of rewriting one string.
public struct ASSReplaceOutcome: Equatable, Sendable {
    public var text: String
    public var replacements: Int
    public var skippedTagMatches: Int

    public init(text: String, replacements: Int, skippedTagMatches: Int) {
        self.text = text
        self.replacements = replacements
        self.skippedTagMatches = skippedTagMatches
    }
}

/// Find & Replace that, with `preserveASSTags` on, matches and rewrites only visible dialogue text.
/// `{…}` override blocks and `\N`, `\n`, `\h`, `\{`, `\}` escapes are never matched or changed, and each
/// stretch of text between them is searched on its own (so `^`, `$` and word boundaries also apply
/// beside a tag or line break). Plain Text treats the query and replacement literally; Regex accepts
/// ICU syntax with `$1`… capture references. Never runs on its own: callers preview, then apply.
public enum ASSTagSafeReplaceEngine {
    /// Nil when the query and replacement can run with these options.
    public static func validate(query: String, replacement: String = "", options: FindReplaceOptions) -> FindReplacePatternError? {
        do {
            _ = try Matcher(query: query, replacement: replacement, options: options)
            return nil
        } catch {
            return error
        }
    }

    /// Visible matches across `texts`, or 0 when the query is empty or invalid.
    public static func countMatches(in texts: [String], query: String, options: FindReplaceOptions) -> Int {
        guard let matcher = try? Matcher(query: query, replacement: "", options: options) else { return 0 }
        return texts.reduce(0) { $0 + matcher.count($1).matches }
    }

    /// Rewrites every visible match in `text`.
    public static func replace(
        in text: String,
        query: String,
        replacement: String,
        options: FindReplaceOptions
    ) throws(FindReplacePatternError) -> ASSReplaceOutcome {
        try Matcher(query: query, replacement: replacement, options: options).apply(text)
    }

    /// Before → After proposals for every item with at least one visible match whose text changes.
    public static func preview(
        _ items: [FindReplaceItem],
        query: String,
        replacement: String,
        options: FindReplaceOptions
    ) -> FindReplacePreview {
        let matcher: Matcher
        do {
            matcher = try Matcher(query: query, replacement: replacement, options: options)
        } catch {
            return FindReplacePreview(error: error)
        }
        var preview = FindReplacePreview()
        for item in items {
            if Task.isCancelled { break }
            let outcome = matcher.apply(item.text)
            preview.totalSkippedTagMatches += outcome.skippedTagMatches
            guard outcome.replacements > 0, outcome.text != item.text else { continue }
            if !item.locks.canMutateText {
                preview.skippedLockedCount += 1
                continue
            }
            preview.totalMatches += outcome.replacements
            preview.proposals.append(FindReplaceMatchProposal(
                cueID: item.id, cueIndex: item.cueIndex, startMs: item.startMs,
                episodeID: item.episodeID, episodeTitle: item.episodeTitle,
                beforeText: item.text, afterText: outcome.text,
                matchCount: outcome.replacements, skippedTagCount: outcome.skippedTagMatches
            ))
        }
        return preview
    }

    // MARK: Matcher

    /// One compiled query. Built once per preview, never shared across tasks.
    private struct Matcher {
        let regex: NSRegularExpression
        let template: String
        let preserveTags: Bool

        init(query: String, replacement: String, options: FindReplaceOptions) throws(FindReplacePatternError) {
            guard !query.isEmpty else { throw .emptyQuery }
            var pattern = options.useRegex ? query : NSRegularExpression.escapedPattern(for: query)
            if options.wholeWord {
                pattern = "(?<!\\w)(?:\(pattern))(?!\\w)"
            }
            var regexOptions: NSRegularExpression.Options = []
            if !options.caseSensitive { regexOptions.insert(.caseInsensitive) }
            if options.useRegex { regexOptions.insert(.anchorsMatchLines) }
            guard let compiled = try? NSRegularExpression(pattern: pattern, options: regexOptions) else {
                throw .invalidRegex
            }
            if options.useRegex, let reference = Self.highestCaptureReference(in: replacement),
               reference > compiled.numberOfCaptureGroups {
                throw .missingCaptureGroup(reference: reference, available: compiled.numberOfCaptureGroups)
            }
            regex = compiled
            template = options.useRegex ? replacement : NSRegularExpression.escapedTemplate(for: replacement)
            preserveTags = options.preserveASSTags
        }

        /// The largest single-digit `$n` the template refers to (ICU reads `$12` as `$1` then `2`
        /// when there are fewer than 12 groups). `\$` is a literal dollar sign.
        static func highestCaptureReference(in template: String) -> Int? {
            var highest: Int?
            var escaped = false
            var previousWasDollar = false
            for character in template {
                if escaped {
                    escaped = false
                    previousWasDollar = false
                    continue
                }
                if character == "\\" {
                    escaped = true
                    previousWasDollar = false
                    continue
                }
                if previousWasDollar, let digit = character.wholeNumberValue, character.isASCII {
                    highest = max(highest ?? 0, digit)
                }
                previousWasDollar = character == "$"
            }
            return highest
        }

        func count(_ text: String) -> (matches: Int, skipped: Int) {
            guard preserveTags else { return (Self.matchCount(regex, text), 0) }
            var matches = 0
            var skipped = 0
            for segment in ASSTextLexer.segments(text) {
                if segment.kind == .text {
                    matches += Self.matchCount(regex, segment.text)
                } else {
                    skipped += Self.matchCount(regex, segment.text)
                }
            }
            return (matches, skipped)
        }

        func apply(_ text: String) -> ASSReplaceOutcome {
            guard preserveTags else {
                let (rewritten, count) = replaceRun(text)
                return ASSReplaceOutcome(text: rewritten, replacements: count, skippedTagMatches: 0)
            }
            var output = ""
            output.reserveCapacity(text.utf8.count)
            var replacements = 0
            var skipped = 0
            for segment in ASSTextLexer.segments(text) {
                if segment.kind == .text {
                    let (rewritten, count) = replaceRun(segment.text)
                    output += rewritten
                    replacements += count
                } else {
                    output += segment.text
                    skipped += Self.matchCount(regex, segment.text)
                }
            }
            return ASSReplaceOutcome(text: output, replacements: replacements, skippedTagMatches: skipped)
        }

        private func replaceRun(_ run: String) -> (String, Int) {
            let range = NSRange(run.startIndex..<run.endIndex, in: run)
            let count = regex.numberOfMatches(in: run, options: [], range: range)
            guard count > 0 else { return (run, 0) }
            return (regex.stringByReplacingMatches(in: run, options: [], range: range, withTemplate: template), count)
        }

        private static func matchCount(_ regex: NSRegularExpression, _ text: String) -> Int {
            regex.numberOfMatches(in: text, options: [], range: NSRange(text.startIndex..<text.endIndex, in: text))
        }
    }
}
