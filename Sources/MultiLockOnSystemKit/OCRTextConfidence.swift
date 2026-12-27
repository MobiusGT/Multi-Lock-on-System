import Foundation

// MARK: - 20n-QA2 (S-158) Doubtful words and punctuation

/// Knows the words of a language. The app asks macOS, and a test brings its own list.
public protocol OCRWordChecker {
    func isKnownWord(_ word: String) -> Bool
}

/// One kind of doubt about what was read, and where it is in the line.
public struct OCRTextFinding: Equatable, Sendable {
    public var kind: CueFlagReason
    /// The words, or the words around a mark.
    public var excerpts: [String]

    public init(_ kind: CueFlagReason, _ excerpts: [String]) { (self.kind, self.excerpts) = (kind, excerpts) }

    /// `Possible Misspelling: “Helo”, “wrold”`, as it is stored with the other flags of a cue.
    public var reason: String {
        let quoted = excerpts.map { "“\($0.replacing("|", with: "/").replacing("“", with: "").replacing("”", with: ""))”" }
        return "\(kind.rawValue): \(quoted.joined(separator: ", "))"
    }
}

/// Reads an English line again without AI, after Stage 1 and after Stage 2, and finds what OCR often gets wrong: words that no
/// dictionary and no Show Preset knows, a period where a comma belongs and the other way round.
///
/// It changes no text. A finding is a flag, and the confidence follows the flags of a line (`confidence(_:reasons:text:)`), so
/// checking a line twice never lowers it twice.
public struct OCRTextConfidence {
    /// Between a line that ends with a comma and the next one. Shorter pauses are inside a sentence.
    public static let noticeablePauseMs = 800
    /// The kinds that this check adds and takes away.
    public static let kinds: Set<CueFlagReason> = [.possibleMisspelling, .periodInsteadOfComma, .commaInsteadOfPeriod, .strayPunctuation]

    /// The line that follows on screen.
    public struct NextLine: Equatable, Sendable {
        public var text: String
        public var pauseMs: Int

        public init(text: String, pauseMs: Int) { (self.text, self.pauseMs) = (text, pauseMs) }
    }

    private let vocabulary: SpellingVocabulary
    private let words: any OCRWordChecker
    /// The rules for commas and periods are those of English.
    private let checksPunctuation: Bool
    /// 20n-QA7: finds words that come close to a name of the show, also when a dictionary has nothing against them.
    private let names: GlossaryNameSuggester?

    public init(vocabulary: SpellingVocabulary, words: any OCRWordChecker, checksPunctuation: Bool = true, names: GlossaryNameSuggester? = nil) {
        (self.vocabulary, self.words, self.checksPunctuation, self.names) = (vocabulary, words, checksPunctuation, names)
    }

    public func findings(in text: String, next: NextLine? = nil) -> [OCRTextFinding] {
        var findings: [OCRTextFinding] = []
        func add(_ kind: CueFlagReason, _ excerpts: [String]) {
            if !excerpts.isEmpty { findings.append(OCRTextFinding(kind, excerpts)) }
        }
        add(.possibleMisspelling, misspelledWords(in: text))
        guard checksPunctuation else { return findings }
        let tokens = Self.tokens(in: text)
        add(.periodInsteadOfComma, periodsInsteadOfCommas(in: tokens))
        add(.commaInsteadOfPeriod, commasInsteadOfPeriods(in: tokens, next: next))
        add(.strayPunctuation, strayMarks(in: tokens))
        return findings
    }

    // MARK: Confidence

    /// Whether a stored flag is one of these findings.
    public static func isFinding(_ reason: String) -> Bool { CueFlagReason(reason: reason).map(kinds.contains) ?? false }

    /// How sure a line is with its findings. It is always under the 0.88 that counts as high, falls with the share of doubtful
    /// words, and never below 60% of what was read, so two lines with the same doubts keep their order.
    public static func confidence(_ read: Double, reasons: [String], text: String) -> Double {
        let doubts = reasons.filter(isFinding).reduce(0) { $0 + $1.count { $0 == "“" } }
        guard doubts > 0 else { return read }
        let share = min(1, Double(doubts) / Double(max(1, GlossarySpellcheckSupport.words(in: text).count)))
        return read * 0.87 * (1 - 0.3 * share)
    }

    // MARK: Words

    /// Each doubtful word once, in the order of the line. A name with a stray space in it is one word.
    public func misspelledWords(in text: String) -> [String] {
        let found = GlossarySpellcheckSupport.words(in: text), plain = text as NSString
        let isShouted = found.allSatisfy { $0.text == $0.text.uppercased() }
        let misread = names?.misreadNames(in: text).map(\.word) ?? []
        let doubtful = found.filter { word in
            guard !misread.contains(where: { NSIntersectionRange($0.range, word.range).length > 0 }) else { return false }
            let after = word.range.upperBound < plain.length ? plain.substring(with: NSRange(location: word.range.upperBound, length: 1)) : ""
            return !isAccepted(word.text, before: after, isShouted: isShouted)
        }
        var seen: Set<String> = []
        return (doubtful + misread).sorted { $0.range.location < $1.range.location }.map(\.text).filter { seen.insert($0.lowercased()).inserted }
    }

    private func isAccepted(_ word: String, before after: String, isShouted: Bool) -> Bool {
        if vocabulary.contains(word) { return true }
        // `SDF`, `HQ`. A whole line in capitals has words of its own.
        if word == word.uppercased(), !isShouted || word.count <= 4 { return true }
        let plain = word.replacing("’", with: "'"), lower = plain.lowercased()
        if words.isKnownWord(plain) || words.isKnownWord(lower) || Self.interjections.contains(lower) { return true }
        // `Nothin'`
        if after == "'" || after == "’", lower.hasSuffix("in"), words.isKnownWord(lower + "g") { return true }
        // `Nooo`, `Whaaat`, `Hmmmm`
        return Self.unstretched(lower).contains { words.isKnownWord($0) || Self.interjections.contains($0) || vocabulary.contains($0) }
    }

    private static let interjections: Set<String> = [
        "ah", "aah", "agh", "argh", "aw", "aww", "eek", "eh", "er", "erm", "geh", "gah", "grr", "guh", "ha", "haa", "hah", "heh", "hey", "hm", "hmm",
        "hmph", "huh", "hya", "mm", "mmm", "mhm", "nah", "ngh", "oh", "ooh", "oof", "ow", "oww", "pfft", "phew", "psst", "shh", "tch", "tsk", "ugh", "uh",
        "um", "umm", "urgh", "whew", "whoa", "wah", "yah", "yay", "yeah", "yep", "yikes", "yo", "yup", "gonna", "wanna", "gotta", "kinda", "sorta",
        "lemme", "gimme", "dunno", "ya", "y'all", "c'mon", "ma'am", "o'clock", "'em", "'cause", "cuz", "til",
    ]

    /// A word with a letter three times or more in a row, with that letter once and twice.
    private static func unstretched(_ word: String) -> [String] {
        var runs: [(letter: Character, count: Int)] = []
        for letter in word {
            if runs.last?.letter == letter { runs[runs.count - 1].count += 1 } else { runs.append((letter, 1)) }
        }
        guard runs.contains(where: { $0.count > 2 }) else { return [] }
        return [1, 2].map { most in runs.map { String(repeating: $0.letter, count: $0.count > 2 ? most : $0.count) }.joined() }
    }

    // MARK: Punctuation

    /// What stands between two spaces, without tags. A line break is a space.
    private static func tokens(in text: String) -> [Substring] {
        ASSTextLexer.visibleLines(text).flatMap { $0.replacing(#/<\/?[A-Za-z][^>]*>/#, with: "").split(whereSeparator: \.isWhitespace) }
    }

    /// `Wait. what`. A sentence starts with a capital letter, so this period is probably a comma.
    private func periodsInsteadOfCommas(in tokens: [Substring]) -> [String] {
        zip(tokens, tokens.dropFirst()).compactMap { token, next in
            guard token.hasSuffix("."), !token.hasSuffix(".."), !token.hasSuffix(",."), token.contains(where: \.isLetter) || token.contains(where: \.isNumber),
                  !Self.isAbbreviation(token), next.first?.isLowercase == true, next.dropFirst().first?.isUppercase != true
            else { return nil }
            return "\(token) \(next.trimmingSuffix(while: \.isPunctuation))"
        }
    }

    /// `Let's go, They are waiting`, and a line that ends with a comma although the next one starts a sentence much later.
    private func commasInsteadOfPeriods(in tokens: [Substring], next line: NextLine?) -> [String] {
        var found = tokens.indices.dropLast().compactMap { place -> String? in
            // A name at the end is spoken to: `Thanks, Will.`
            guard tokens[place].last == ",", place + 2 < tokens.count || tokens[place + 1].last?.isPunctuation != true,
                  startsSentence(tokens[place + 1])
            else { return nil }
            return "\(tokens[place]) \(tokens[place + 1].trimmingSuffix(while: \.isPunctuation))"
        }
        if let last = tokens.last, last.last == ",", let line, line.pauseMs >= Self.noticeablePauseMs,
           let start = Self.tokens(in: line.text).first, startsSentence(start) {
            found.append("\(last) \(start.trimmingSuffix(while: \.isPunctuation))")
        }
        return found
    }

    /// A common first word with a capital letter that is no name of the show. `I`, days and months have one inside a sentence too.
    private func startsSentence(_ token: Substring) -> Bool {
        let word = token.trimmingSuffix(while: { $0.isPunctuation }).replacing("’", with: "'")
        return word.first?.isUppercase == true && Self.sentenceStarters.contains(word.lowercased()) && !vocabulary.contains(word)
    }

    /// `.,` and `,.` and two periods. Three are an ellipsis, and `etc.,` is an abbreviation before a comma.
    private func strayMarks(in tokens: [Substring]) -> [String] {
        tokens.compactMap { token in
            for run in token.split(whereSeparator: { $0 != "." && $0 != "," }) where run.count > 1 {
                if run == ".." { return String(token) }
                guard run.contains(","), run.contains(".") else { continue }
                if run.hasPrefix("..."), run.dropFirst(3).allSatisfy({ $0 == "," }) { continue }
                if run == ".,", token.endIndex == run.endIndex, Self.isAbbreviation(token.dropLast()) { continue }
                return String(token)
            }
            return nil
        }
    }

    /// `Mr.`, `etc.`, `a.m.` and `U.S.`. `No.` is a number only before a digit, and before a word it is an answer.
    private static func isAbbreviation(_ token: Substring) -> Bool {
        let word = token.trimmingPrefix(while: { !$0.isLetter }).lowercased()
        return abbreviations.contains(word) || word.wholeMatch(of: #/(?:\p{L}\.){2,}/#) != nil
    }

    private static let abbreviations: Set<String> = [
        "mr.", "mrs.", "ms.", "dr.", "jr.", "sr.", "vs.", "etc.", "st.", "prof.", "gen.", "col.", "capt.", "cmdr.", "lt.", "sgt.", "cpl.", "pvt.", "maj.",
        "adm.", "rev.", "hon.", "gov.", "sen.", "rep.", "inc.", "ltd.", "co.", "corp.", "dept.", "ave.", "blvd.", "rd.", "mt.", "ft.", "approx.", "est.",
        "vol.", "ch.", "ep.", "fig.", "ph.d.",
    ]

    private static let sentenceStarters: Set<String> = [
        "a", "after", "all", "an", "and", "are", "aren't", "as", "at", "because", "before", "but", "by", "can", "can't", "could", "couldn't", "did",
        "didn't", "do", "does", "doesn't", "don't", "even", "every", "everyone", "for", "from", "get", "go", "had", "has", "have", "he", "he'll", "he's",
        "her", "here", "here's", "his", "how", "how's", "if", "in", "is", "isn't", "it", "it'll", "it's", "its", "just", "leave", "let", "let's", "look",
        "maybe", "my", "never", "no", "nobody", "not", "nothing", "now", "of", "oh", "okay", "on", "once", "one", "only", "or", "our", "please", "she",
        "she'll", "she's", "should", "so", "some", "someone", "something", "stop", "take", "that", "that's", "the", "their", "then", "there", "there's",
        "these", "they", "they'll", "they're", "they've", "this", "those", "to", "today", "tomorrow", "wait", "was", "wasn't", "we", "we'll", "we're",
        "we've", "well", "were", "what", "what's", "when", "where", "where's", "which", "while", "who", "who's", "why", "will", "with", "won't", "would",
        "wouldn't", "yes", "yesterday", "you", "you'll", "you're", "you've", "your",
    ]
}

extension CueFlagReason {
    /// The kind of a stored flag. A finding names its words after a colon.
    public init?(reason: String) {
        self.init(rawValue: reason.firstRange(of: ": “").map { String(reason[..<$0.lowerBound]) } ?? reason)
    }
}

private extension StringProtocol {
    func trimmingPrefix(while isOut: (Character) -> Bool) -> SubSequence { drop(while: isOut) }

    func trimmingSuffix(while isOut: (Character) -> Bool) -> String {
        var text = String(self)
        while let last = text.last, isOut(last) { text.removeLast() }
        return text
    }
}
