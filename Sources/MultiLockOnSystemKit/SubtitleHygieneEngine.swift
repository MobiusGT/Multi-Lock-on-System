import Foundation

// MARK: - 18b Subtitle Hygiene

/// One punctuation or spacing rule of Pre-Export Subtitle QC. The raw value is the rule's ID. It is stored with a
/// dismissal, so it never changes.
public enum SubtitleHygieneRule: String, CaseIterable, Codable, Identifiable, Sendable {
    case emptyText = "empty-text"
    case unclosedItalics = "unclosed-italics"
    case japanesePunctuation = "japanese-punctuation"
    case repeatedPunctuation = "repeated-punctuation"
    case ellipsis
    case quotes
    case spaceBeforePunctuation = "space-before-punctuation"
    case extraSpaces = "extra-spaces"
    /// 18d.
    case missingSpace = "missing-space"

    public var id: String { rawValue }

    public var category: SubtitleQCCategory { self == .japanesePunctuation ? .japanesePunctuation : .punctuationHygiene }

    public var severity: SubtitleQCSeverity {
        switch self {
        case .emptyText, .unclosedItalics, .japanesePunctuation: .error
        case .repeatedPunctuation, .ellipsis, .quotes, .spaceBeforePunctuation, .extraSpaces, .missingSpace: .warning
        }
    }

    /// Nil when only a person can tell what the line should say.
    public var fixKind: SubtitleQCFixKind? {
        switch self {
        case .emptyText: nil
        case .unclosedItalics: .repairItalics
        case .japanesePunctuation: .normalizeJapanesePunctuation
        case .repeatedPunctuation: .removeRepeatedPunctuation
        case .ellipsis: .repairEllipses
        case .quotes: .repairQuotes
        case .spaceBeforePunctuation: .removeSpacesBeforePunctuation
        case .extraSpaces: .collapseSpaces
        case .missingSpace: .addMissingSpaces
        }
    }

    /// Sign text repeats what is on screen, so its punctuation and spacing are left as they are.
    var appliesToSigns: Bool { self == .emptyText || self == .unclosedItalics }
}

/// One problem in one cue.
public struct SubtitleHygieneFinding: Identifiable, Equatable, Sendable {
    public var cueID: UUID
    public var rule: SubtitleHygieneRule
    /// What is wrong, for people: `Space before “?”`.
    public var message: String
    /// The part of the text that is wrong: `??!`.
    public var excerpt: String
    /// The cue text after this one fix. Nil when only a person can fix it.
    public var suggestedFix: String?

    public var id: String { "\(rule.rawValue)-\(cueID.uuidString)" }
    public var ruleID: String { rule.rawValue }
    public var isAutoFixable: Bool { suggestedFix != nil }

    public init(cueID: UUID, rule: SubtitleHygieneRule, message: String, excerpt: String, suggestedFix: String? = nil) {
        self.cueID = cueID
        self.rule = rule
        self.message = message
        self.excerpt = excerpt
        self.suggestedFix = suggestedFix
    }
}

/// The warnings of a whole workspace.
public struct SubtitleHygieneReport: Equatable, Sendable {
    /// Only cues with a warning that nobody dismissed.
    public var findings: [UUID: [SubtitleHygieneFinding]] = [:]
    /// Cues that **Auto-Fix Hygiene** can change.
    public var fixableCount = 0
    /// Cues it would change if their text were not locked.
    public var lockedCount = 0
    /// Dismissed warnings that still apply.
    public var dismissedCount = 0

    public init() {}
}

/// What **Auto-Fix Hygiene** changes.
public struct SubtitleHygieneBatch: Equatable, Sendable {
    public var fixes: [SubtitleQCFixResolution] = []
    /// Cues with a problem that stays because their text is locked.
    public var skippedLockedCount = 0
}

/// 18d: a punctuation mistake at one place in a line, to underline there and to fix alone.
public struct SubtitlePunctuationSpan: Equatable, Sendable {
    public var rule: SubtitleHygieneRule
    /// The part to underline, in the raw text.
    public var range: NSRange
    /// What the mark looks like once it is fixed: `, `.
    public var replacement: String
    public var message: String
    /// The whole line after this one fix.
    public var fixedText: String
}

/// The punctuation and spacing checks behind the warnings in STT Compare, Pre-Export Subtitle QC and **Auto-Fix Hygiene**.
///
/// Every rule is a fixed pattern. A fix changes only spaces, punctuation marks and missing italic closers outside `{…}` and
/// `<i>` tags, never a word. What can be correct is never reported: abbreviations, times, file names, `.45`, `?!`, `!!`,
/// smileys, a sentence that starts with an ellipsis, a quote that opens in one cue and closes in another, `[ SOUNDS ]`
/// and Japanese lines, where `……` is the normal ellipsis.
public enum SubtitleHygieneEngine {
    /// What is wrong with one cue, in the order of `SubtitleHygieneRule`. Noise is never exported, so it has no findings.
    public static func findings(for cue: SubtitleQCCueInput, includingDismissed: Bool = false) -> [SubtitleHygieneFinding] {
        guard !cue.isNoise else { return [] }
        let isEmpty = SubtitleQCLinter.extractVisibleLines(from: cue.text).isEmpty
        let visible = VisibleText(cue.text)
        return SubtitleHygieneRule.allCases.compactMap { rule in
            guard rule == .emptyText ? isEmpty : !isEmpty,
                  rule.appliesToSigns || !cue.isTypeset,
                  includingDismissed || !cue.dismissedRuleIDs.contains(rule.rawValue),
                  let problem = problem(rule, in: cue.text, visible) else { return nil }
            let fixed = cue.isTypeset ? cue.text : applying(rule, to: cue.text)
            return SubtitleHygieneFinding(
                cueID: cue.id, rule: rule, message: problem.message, excerpt: problem.excerpt,
                suggestedFix: fixed == cue.text ? nil : fixed
            )
        }
    }

    /// The warnings of a whole workspace, and what **Auto-Fix Hygiene** can do about them.
    public static func report(for cues: [SubtitleQCCueInput]) -> SubtitleHygieneReport {
        var report = SubtitleHygieneReport()
        for cue in cues {
            if Task.isCancelled { break }
            let all = findings(for: cue, includingDismissed: true)
            let shown = all.filter { !cue.dismissedRuleIDs.contains($0.ruleID) }
            report.dismissedCount += all.count - shown.count
            if !shown.isEmpty { report.findings[cue.id] = shown }
            guard shown.contains(where: \.isAutoFixable) else { continue }
            if cue.locks.canMutateText { report.fixableCount += 1 } else { report.lockedCount += 1 }
        }
        return report
    }

    /// Every safe fix of every cue. Dismissed warnings, signs, noise and text-locked cues stay as they are.
    public static func batch(for cues: [SubtitleQCCueInput]) -> SubtitleHygieneBatch {
        var batch = SubtitleHygieneBatch()
        for cue in cues {
            if Task.isCancelled { break }
            guard let fix = fix(for: cue) else { continue }
            if cue.locks.canMutateText { batch.fixes.append(fix) } else { batch.skippedLockedCount += 1 }
        }
        return batch
    }

    /// Everything that can be fixed in one cue, as one change. Nil when there is nothing to do. Doesn't look at the lock.
    public static func fix(for cue: SubtitleQCCueInput) -> SubtitleQCFixResolution? {
        var cue = cue
        let original = cue.text
        var kinds: [SubtitleQCFixKind] = []
        // A fix can uncover another one: 「 、」 is a space before a comma only after it is an English comma.
        for _ in 0..<4 {
            let rules = findings(for: cue).filter(\.isAutoFixable).map(\.rule)
            if rules.isEmpty { break }
            for kind in SubtitleQCFixKind.textOrder where rules.contains(where: { $0.fixKind == kind }) {
                cue.text = SubtitleQCFixEngine.applying(kind, to: cue.text)
                if !kinds.contains(kind) { kinds.append(kind) }
            }
        }
        guard cue.text != original else { return nil }
        return SubtitleQCFixResolution(cueID: cue.id, originalText: original, updatedText: cue.text, moveToTopZone: false, kinds: kinds)
    }

    /// 18d: where a space is missing or too many around a punctuation mark. Nothing else is underlined: the other rules are
    /// about more than one place, or need a look at the whole line.
    public static func punctuationSpans(in text: String) -> [SubtitlePunctuationSpan] {
        let visible = VisibleText(text)
        return [SubtitleHygieneRule.spaceBeforePunctuation, .missingSpace].flatMap { rule in
            edits(for: rule, in: visible).map { edit in
                // `Hello , world` is wrong from the space before the comma to the one after it.
                let hasSpaceAfter = visible[edit.range.upperBound] == " "
                let end = edit.range.upperBound + (hasSpaceAfter || rule == .missingSpace ? 1 : 0)
                return SubtitlePunctuationSpan(
                    rule: rule, range: visible.rawRange(edit.range.lowerBound..<end),
                    replacement: edit.replacement + (hasSpaceAfter ? " " : ""), message: edit.message,
                    fixedText: visible.applying([edit])
                )
            }
        }.sorted { $0.range.location < $1.range.location }
    }

    /// The text after one rule's fix. Text without that problem comes back unchanged.
    public static func applying(_ rule: SubtitleHygieneRule, to text: String) -> String {
        switch rule {
        case .emptyText:
            return text
        case .unclosedItalics:
            return SubtitleQCFixEngine.closingItalics(in: text)
        case .japanesePunctuation:
            return SubtitleQCFixEngine.normalizingJapanesePunctuation(in: text)
        case .repeatedPunctuation, .ellipsis, .quotes, .spaceBeforePunctuation, .extraSpaces, .missingSpace:
            // One fix can uncover another of the same kind, like the space inside a doubled quote.
            var text = text
            for _ in 0..<4 {
                let visible = VisibleText(text)
                let edits = edits(for: rule, in: visible)
                if edits.isEmpty { break }
                text = visible.applying(edits)
            }
            return text
        }
    }

    private static func problem(
        _ rule: SubtitleHygieneRule, in text: String, _ visible: VisibleText
    ) -> (message: String, excerpt: String)? {
        switch rule {
        case .emptyText:
            return ("Empty subtitle text", "0 chars")
        case .unclosedItalics:
            return SubtitleQCLinter.unclosedItalics(in: text).map { ($0.summary, $0.token) }
        case .japanesePunctuation:
            let leaked = SubtitleQCLinter.leakedJapanesePunctuation(in: text)
            guard !leaked.isEmpty else { return nil }
            return (
                "Full-width Japanese punctuation in English dialogue",
                leaked.map { $0 == "\u{3000}" ? "ideographic space" : String($0) }.joined(separator: " ")
            )
        case .repeatedPunctuation, .ellipsis, .quotes, .spaceBeforePunctuation, .extraSpaces, .missingSpace:
            return edits(for: rule, in: visible).first.map { ($0.message, $0.excerpt) }
        }
    }

    /// Replaces `range` of the visible characters.
    fileprivate struct Edit {
        var range: Range<Int>
        var replacement: String
        var message: String
        var excerpt: String
    }

    /// A hard space (`\h`) is there on purpose, so nothing that would change one counts.
    private static func edits(for rule: SubtitleHygieneRule, in text: VisibleText) -> [Edit] {
        let edits = switch rule {
        case .emptyText, .unclosedItalics, .japanesePunctuation: [Edit]()
        case .repeatedPunctuation: repeatedPunctuation(in: text)
        case .ellipsis: ellipses(in: text)
        case .quotes: quotes(in: text)
        case .spaceBeforePunctuation: spacesBeforePunctuation(in: text)
        case .extraSpaces: extraSpaces(in: text)
        case .missingSpace: missingSpaces(in: text)
        }
        return edits.filter { $0.range.allSatisfy(text.isEditable) }
    }

    // MARK: Rules

    /// `,,` and `, ,` become `,`. A run of marks with `??!` or `!!?` in it becomes `?!` or `!?`. `!!`, `??` and `?!` are fine.
    private static func repeatedPunctuation(in text: VisibleText) -> [Edit] {
        var edits: [Edit] = []
        var index = 0
        while index < text.count {
            var end = index + 1
            switch text[index] {
            case ",":
                while true {
                    if text[end] == "," {
                        end += 1
                    } else if text[end] == " ", text[end + 1] == "," {
                        end += 2
                    } else {
                        break
                    }
                }
                if end > index + 1 {
                    let run = text.string(index..<end)
                    edits.append(Edit(range: index..<end, replacement: ",", message: "Repeated punctuation (“\(run)”)", excerpt: run))
                }
            case "?", "!":
                while text[end] == "?" || text[end] == "!" { end += 1 }
                let run = text.string(index..<end)
                if run.contains("??!") || run.contains("!!?") {
                    edits.append(Edit(
                        range: index..<end, replacement: text[index] == "?" ? "?!" : "!?",
                        message: "Repeated punctuation (“\(run)”)", excerpt: run
                    ))
                }
            default:
                break
            }
            index = end
        }
        return edits
    }

    /// `..`, `....`, `. . .` and `……` become one ellipsis. After an abbreviation, `..` is one period too many.
    private static func ellipses(in text: VisibleText) -> [Edit] {
        var edits: [Edit] = []
        var index = 0
        while index < text.count {
            guard text[index] == "." || text[index] == "…" else {
                index += 1
                continue
            }
            var end = index + 1
            while text[end] == "." || text[end] == "…" { end += 1 }
            if end == index + 1, text[index] == "." {
                // Dots with one space between them. `. ...` is a period before an ellipsis, and `. .45` is not one either.
                while text[end] == " ", text[end + 1] == ".", text[end + 2] != ".", text[end + 2] != "…" { end += 2 }
                if end == index + 3, text[end]?.isLetter == true || text[end]?.isNumber == true { end = index + 1 }
            }
            if let fix = ellipsisFix(for: index..<end, in: text) { edits.append(fix) }
            index = end
        }
        return edits
    }

    /// Nil when the run of dots is fine: `...`, `…`, a range like `1..10`, a path like `../folder`, or `……` on a Japanese line.
    private static func ellipsisFix(for range: Range<Int>, in text: VisibleText) -> Edit? {
        let run = text.string(range)
        guard range.count > 1, run != "..." else { return nil }
        let before = text[range.lowerBound - 1], after = text[range.upperBound]
        if before?.isNumber == true, after?.isNumber == true { return nil }
        if before == "/" || before == "\\" || after == "/" || after == "\\" { return nil }
        let message = "Broken ellipsis (“\(run)”)"
        if run.contains("…") {
            return text.isEnglish(at: range.lowerBound) ? Edit(range: range, replacement: "…", message: message, excerpt: run) : nil
        }
        if run == "..", text.endsWithAbbreviation(at: range.lowerBound) {
            return Edit(range: range, replacement: ".", message: "Double period (“..”)", excerpt: run)
        }
        return Edit(range: range, replacement: "...", message: message, excerpt: run)
    }

    /// Doubled, mixed and spaced quotes, and a backtick used as an apostrophe. An odd number of quotes is not a problem: the
    /// other one can be in the cue before or after. Returns one kind of problem at a time.
    private static func quotes(in text: VisibleText) -> [Edit] {
        func positions(of character: Character) -> [Int] { (0..<text.count).filter { text[$0] == character } }
        /// Nil when there is nothing to change, or when a Japanese line would change.
        func edits(_ ranges: [Range<Int>], _ replacement: String, _ message: String) -> [Edit]? {
            guard !ranges.isEmpty, ranges.allSatisfy({ text.isEnglish(at: $0.lowerBound) }) else { return nil }
            return ranges.map { Edit(range: $0, replacement: replacement, message: message, excerpt: text.string($0)) }
        }

        let ticks = (0..<text.count).filter { index in
            guard text[index] == "`" || text[index] == "´" else { return false }
            return text[index - 1]?.isLetter == true && text[index + 1]?.isLetter == true
        }
        if let first = ticks.first,
           let edits = edits(ticks.map { $0..<($0 + 1) }, "'", "“\(text.string(first..<(first + 1)))” instead of an apostrophe") {
            return edits
        }

        let straight = positions(of: "\""), opening = positions(of: "“"), closing = positions(of: "”")

        // Two apostrophes on both sides of a phrase stand for one quote each.
        let pairs = (0..<text.count).filter { index in
            guard text[index] == "'", text[index + 1] == "'" else { return false }
            return text[index - 1] != "'" && text[index + 2] != "'"
        }
        if straight.isEmpty, pairs.count == 2, text.opens(at: pairs[0], length: 2), text.closes(at: pairs[1], length: 2),
           let edits = edits(pairs.map { $0..<($0 + 2) }, "\"", "Two apostrophes instead of a quote") {
            return edits
        }

        // `""Hello""`. In `"She said "hi""` both quotes at the end belong there, so what is left must still pair up.
        var runs: [Range<Int>] = []
        for index in straight {
            if let last = runs.last, last.upperBound == index {
                runs[runs.count - 1] = last.lowerBound..<(index + 1)
            } else {
                runs.append(index..<(index + 1))
            }
        }
        if runs.count.isMultiple(of: 2), let edits = edits(runs.filter { $0.count > 1 }, "\"", "Doubled quotes") { return edits }

        // One curly quote and one straight one, or two that face the same way.
        var mixed: (index: Int, replacement: String)?
        switch (straight.count, opening.count, closing.count) {
        case (1, 1, 0) where opening[0] < straight[0] && text.closes(at: straight[0]) && text[straight[0] - 1]?.isNumber != true:
            mixed = (straight[0], "”")
        case (1, 0, 1) where straight[0] < closing[0] && text.opens(at: straight[0]):
            mixed = (straight[0], "“")
        case (0, 0, 2) where text.opens(at: closing[0]) && text.closes(at: closing[1]):
            mixed = (closing[0], "“")
        case (0, 2, 0) where text.opens(at: opening[0]) && text.closes(at: opening[1]):
            mixed = (opening[1], "”")
        default:
            break
        }
        if let mixed, let edits = edits([mixed.index..<(mixed.index + 1)], mixed.replacement, "Quotes don’t match") { return edits }

        // Spaces just inside one clean pair.
        var pair: (open: Int, close: Int)?
        switch (straight.count, opening.count, closing.count) {
        case (2, 0, 0) where text.isOutside(before: straight[0]) && text.isOutside(after: straight[1]): pair = (straight[0], straight[1])
        case (0, 1, 1) where opening[0] < closing[0]: pair = (opening[0], closing[0])
        default: break
        }
        guard let pair else { return [] }
        var first = pair.open + 1, last = pair.close
        while text[first] == " " { first += 1 }
        while last > first, text[last - 1] == " " { last -= 1 }
        guard first < last else { return [] }
        return edits([(pair.open + 1)..<first, last..<pair.close].filter { !$0.isEmpty }, "", "Space inside quotes") ?? []
    }

    /// `What ?` becomes `What?` and `Well ,yes` becomes `Well, yes`. `.45`, `:)`, `3 : 2`, ` ...` and a mark after a dialogue dash stay.
    private static func spacesBeforePunctuation(in text: VisibleText) -> [Edit] {
        var edits: [Edit] = []
        var index = 0
        while index < text.count {
            guard text[index] == " " else {
                index += 1
                continue
            }
            var end = index + 1
            while text[end] == " " { end += 1 }
            if let mark = text[end], text.endsPhrase(at: index - 1), isStray(mark, at: end, after: index - 1, in: text) {
                let splitsWords = mark == "," && text[end + 1]?.isLetter == true
                edits.append(Edit(
                    range: index..<(end + 1), replacement: splitsWords ? ", " : String(mark),
                    message: "Space before “\(mark)”", excerpt: " \(mark)"
                ))
            }
            index = end
        }
        return edits
    }

    /// Whether the space before `mark` is a mistake. `previous` is the last character before the space.
    private static func isStray(_ mark: Character, at index: Int, after previous: Int, in text: VisibleText) -> Bool {
        let before = text[previous], next = text[index + 1]
        let endsWord = next.map { " \"'”’)]".contains($0) } ?? true
        let isBetweenNumbers = before?.isNumber == true && text.character(from: index + 1)?.isNumber == true
        switch mark {
        case ",":
            return before != "," && (endsWord || next?.isLetter == true)
        case ".":
            // `. . .` is a broken ellipsis.
            if before == "." || before == "," || (next == " " && text[index + 2] == ".") { return false }
            return endsWord && !isBetweenNumbers
        case "!", "?":
            return endsWord || next == "!" || next == "?"
        case ";", ":":
            return (next == nil || next == " ") && !isBetweenNumbers
        default:
            return false
        }
    }

    /// 18d: `Well,yes` becomes `Well, yes` and `Stop.Now` becomes `Stop. Now`. Only where nothing else can be meant: a comma
    /// between two letters, or the end of a sentence before a capitalized word. `Ph.D`, `1,000`, `U.S.A` and addresses stay.
    private static func missingSpaces(in text: VisibleText) -> [Edit] {
        (0..<text.count).compactMap { index in
            guard let mark = text[index], ",;.!?".contains(mark), let before = text[index - 1], let after = text[index + 1],
                  before.isLetter, after.isLetter, text.isEnglish(at: index), !text.isInAddress(at: index) else { return nil }
            if ".!?".contains(mark) {
                guard before.isLowercase, text[index - 2]?.isLetter == true, after.isUppercase else { return nil }
                // `I` and `A` are words of one letter.
                let next = text[index + 2]
                guard next?.isLowercase == true || ("IA".contains(after) && next.map { " '’".contains($0) } == true) else { return nil }
            }
            return Edit(
                range: index..<(index + 1), replacement: "\(mark) ", message: "Missing space after “\(mark)”",
                excerpt: text.string((index - 1)..<(index + 2))
            )
        }
    }

    /// Two or more spaces become one, and none at the start or end of a line.
    private static func extraSpaces(in text: VisibleText) -> [Edit] {
        var edits: [Edit] = []
        var index = 0
        while index < text.count {
            var end = index
            while text[end] == " " { end += 1 }
            if end >= index + 2 {
                let isEdge = text[index - 1] == nil || text[end] == nil
                edits.append(Edit(
                    range: index..<end, replacement: isEdge ? "" : " ",
                    message: isEdge ? "Extra spaces at the \(text[index - 1] == nil ? "start" : "end") of a line" : "Double space", excerpt: "double space"
                ))
            }
            index = max(end, index + 1)
        }
        return edits
    }
}

// MARK: - Visible text

/// What a viewer reads in one cue, without `{…}` and `<i>` tags, and the way back to the raw text.
private struct VisibleText {
    private enum Script { case english, japanese, unknown }

    /// The raw text in pieces: one per visible character, line break or tag.
    private var pieces: [String] = []
    /// The piece of each visible character. A line break counts as one character.
    private var positions: [Int] = []
    private var characters: [Character?] = []
    private var editable: [Bool] = []
    /// One per visual line.
    private var scripts: [Script] = []
    /// The visual line of each visible character.
    private var lines: [Int] = []
    private var line = 0

    var count: Int { characters.count }

    init(_ text: String) {
        for segment in ASSTextLexer.segments(text) {
            switch segment.kind {
            case .overrideBlock:
                pieces.append(segment.text)
            case .escape:
                pieces.append(segment.text)
                show(segment.isLineBreak ? nil : segment.text == "\\h" ? " " : segment.text.last, isEditable: false)
            case .text:
                var rest = Substring(segment.text)
                while let character = rest.first {
                    if character == "<", let tag = rest.prefixMatch(of: /<\/?[a-zA-Z][^<>]{0,256}>/) {
                        pieces.append(String(tag.output))
                        rest = rest[tag.range.upperBound...]
                        continue
                    }
                    pieces.append(String(character))
                    show(character.isNewline ? nil : character, isEditable: !character.isNewline)
                    rest = rest.dropFirst()
                }
            }
        }
        scripts = ASSTextLexer.visibleLines(text).map { line in
            if SubtitleQCLinter.isLatinDominant(line) { return .english }
            return SubtitleQCLinter.hasJapaneseLetters(line) ? .japanese : .unknown
        }
        // A line of marks belongs to the language around it.
        if !scripts.contains(.japanese), scripts.contains(.english) { scripts = scripts.map { _ in .english } }
    }

    /// Adds a character for the piece that was added last. Nil is a line break.
    private mutating func show(_ character: Character?, isEditable: Bool) {
        positions.append(pieces.count - 1)
        lines.append(line)
        characters.append(character)
        editable.append(isEditable)
        if character == nil { line += 1 }
    }

    /// Nil at both ends of a visual line.
    subscript(index: Int) -> Character? { characters.indices.contains(index) ? characters[index] : nil }

    func string(_ range: Range<Int>) -> String { String(range.compactMap { self[$0] }) }

    func isEditable(_ index: Int) -> Bool { editable.indices.contains(index) && editable[index] }

    func isEnglish(at index: Int) -> Bool {
        lines.indices.contains(index) && scripts.indices.contains(lines[index]) && scripts[lines[index]] == .english
    }

    /// The first character that isn't a space, on the same line.
    func character(from index: Int) -> Character? {
        var index = index
        while self[index] == " " { index += 1 }
        return self[index]
    }

    /// The place of visible characters in the raw text, with the tags between them.
    func rawRange(_ range: Range<Int>) -> NSRange {
        let first = positions[range.lowerBound], last = positions[range.upperBound - 1]
        let start = pieces[..<first].reduce(0) { $0 + $1.utf16.count }
        return NSRange(location: start, length: pieces[first...last].reduce(0) { $0 + $1.utf16.count })
    }

    /// `www.Example.Com`, `a/b.Txt` and `me@site`: whatever is between two spaces and looks like an address or a file.
    func isInAddress(at index: Int) -> Bool {
        var start = index, end = index + 1
        while let character = self[start - 1], character != " " { start -= 1 }
        while let character = self[end], character != " " { end += 1 }
        let token = string(start..<end).lowercased()
        return token.contains { "/@\\_".contains($0) } || token.contains("www.")
            || token.firstMatch(of: /\.(?:com|net|org|tv|jp|io)\b/) != nil
    }

    /// Nothing, a space or an opening bracket or dash is before it.
    func isOutside(before index: Int) -> Bool { self[index - 1].map { " ([{-–—".contains($0) } ?? true }

    /// Nothing, a space or punctuation is after it.
    func isOutside(after index: Int) -> Bool { self[index + 1].map { " )]}.,!?;:…-–—".contains($0) } ?? true }

    /// A quote that starts a phrase: outside before it, and a word after it.
    func opens(at index: Int, length: Int = 1) -> Bool {
        isOutside(before: index) && self[index + length].map { $0 != " " } == true
    }

    /// A quote that ends a phrase: a word before it, and outside after it.
    func closes(at index: Int, length: Int = 1) -> Bool {
        self[index - 1].map { $0 != " " } == true && isOutside(after: index + length - 1)
    }

    /// The character ends a word, a number, a sentence or a quote.
    func endsPhrase(at index: Int) -> Bool {
        guard let character = self[index] else { return false }
        if character == "\"" || character == "'" { return self[index - 1].map { $0 != " " } == true }
        return character.isLetter || character.isNumber || ".,!?…%)]”’".contains(character)
    }

    private static let abbreviations: Set<String> = ["etc", "jr", "sr", "inc", "ltd", "mr", "mrs", "ms", "dr", "vs", "prof", "approx"]

    /// `etc`, `p.m` or `U.S` comes right before the character.
    func endsWithAbbreviation(at index: Int) -> Bool {
        var start = index
        while let character = self[start - 1], character.isLetter || character == "." { start -= 1 }
        let word = string(start..<index)
        return Self.abbreviations.contains(word.lowercased()) || word.wholeMatch(of: /(?:[A-Za-z]\.)+[A-Za-z]/) != nil
    }

    /// The raw text with the edits. Tags, line breaks and escapes stay where they are.
    func applying(_ edits: [SubtitleHygieneEngine.Edit]) -> String {
        var pieces = pieces
        for edit in edits {
            for index in edit.range { pieces[positions[index]] = "" }
            pieces[positions[edit.range.lowerBound]] = edit.replacement
        }
        return pieces.joined()
    }
}
