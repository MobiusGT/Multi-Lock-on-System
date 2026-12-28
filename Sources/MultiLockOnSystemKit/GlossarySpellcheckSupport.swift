import Foundation
import NaturalLanguage

// MARK: - 18d Glossary-aware spell check

/// One word of a subtitle, without the `'s` at its end.
public struct SubtitleWord: Equatable, Sendable {
    public var text: String
    /// Its place in the raw text, tags included.
    public var range: NSRange

    public init(text: String, range: NSRange) {
        self.text = text
        self.range = range
    }
}

/// A better spelling for a word, and who knows it.
public struct SpellingSuggestion: Equatable, Hashable, Sendable {
    public enum Source: Equatable, Hashable, Sendable {
        case glossary, characterSheet, dictionary
    }

    public var text: String
    public var source: Source

    public init(text: String, source: Source) {
        self.text = text
        self.source = source
    }

    /// `Yohko (Glossary)`, as in the menu of a word.
    public var title: String {
        switch source {
        case .glossary: "\(text) (Glossary)"
        case .characterSheet: "\(text) (Character Sheet)"
        case .dictionary: text
        }
    }
}

/// The names and terms of one Show Preset. The dictionary of macOS knows none of them, so they are never a mistake.
public struct SpellingVocabulary: Equatable, Sendable {
    private struct Name: Equatable, Sendable {
        var text: String
        var source: SpellingSuggestion.Source
    }

    /// Every accepted spelling in lowercase, word by word.
    private var known: Set<String> = []
    /// What to suggest, the Glossary first.
    private var names: [Name] = []

    public init(glossary: [ShowGlossaryEntry] = [], characters: [CharacterSheetEntry] = []) {
        func add(_ phrase: String, from source: SpellingSuggestion.Source?) {
            for word in phrase.split(whereSeparator: { !$0.isLetter && !Self.isApostrophe($0) }).map(String.init) {
                let isNew = known.insert(Self.folded(word)).inserted
                if let source, isNew, word.count > 2 { names.append(Name(text: word, source: source)) }
            }
        }
        for entry in glossary { add(entry.term, from: .glossary) }
        for character in characters {
            for name in [character.canonicalName] + character.aliases { add(name, from: .characterSheet) }
        }
        // A reading is a correct spelling, but the term is the one to suggest.
        for entry in glossary { add(entry.readingOrAlias, from: nil) }
    }

    /// Whether the word is a name or term, in any case and also as `Yohko's`.
    public func contains(_ word: String) -> Bool { known.contains(Self.folded(word)) }

    /// The names and terms, word by word.
    var nameWords: [String] { names.map(\.text) }

    /// The names that the word is probably meant to be, the closest one first. `Ychko` finds `Yohko`, and also `Youko`, because
    /// that is the same name in another romanization.
    public func suggestions(for word: String, limit: Int = 3) -> [SpellingSuggestion] {
        suggestions(for: word, limit: limit, including: { _ in true })
    }

    func suggestions(for word: String, limit: Int, including: (String) -> Bool) -> [SpellingSuggestion] {
        let wanted = Array(Self.folded(word))
        guard wanted.count > 2 else { return [] }
        let found = names.enumerated().compactMap { place, name -> (rank: [Int], name: Name)? in
            guard including(name.text) else { return nil }
            let letters = Array(Self.folded(name.text))
            // One mistake in a short word, two in most, three in a long one.
            let allowed = switch max(letters.count, wanted.count) {
            case ...4: 1
            case ...8: 2
            default: 3
            }
            guard abs(letters.count - wanted.count) <= allowed else { return nil }
            var distance = GlossarySpellcheckSupport.editDistance(wanted, letters)
            if distance > 1, wanted.count > 3,
               GlossaryRomanizationResolver.distance(word, toName: name.text) <= GlossaryRomanizationResolver.certainDistance(wanted.count) {
                distance = 1
            }
            guard distance <= allowed else { return nil }
            return ([distance, letters.first == wanted.first ? 0 : 1, abs(letters.count - wanted.count), place], name)
        }
        let isUppercase = word.count > 1 && word == word.uppercased()
        return found.sorted { $0.rank.lexicographicallyPrecedes($1.rank) }.prefix(limit).map {
            SpellingSuggestion(text: isUppercase ? $0.name.text.uppercased() : $0.name.text, source: $0.name.source)
        }
    }

    static func isApostrophe(_ character: Character) -> Bool { character == "'" || character == "’" }

    private static func folded(_ word: String) -> String {
        let plain = word.lowercased().replacing("’", with: "'")
        return plain.hasSuffix("'s") ? String(plain.dropLast(2)) : plain
    }
}

/// Something underlined in a subtitle: a misspelled word, or a punctuation mark in the wrong place.
public struct SubtitleSquiggle: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case spelling(word: String)
        case punctuation(SubtitlePunctuationSpan)
    }

    public var range: NSRange
    public var kind: Kind

    public init(range: NSRange, kind: Kind) {
        self.range = range
        self.kind = kind
    }

    public var isSpelling: Bool { if case .spelling = kind { true } else { false } }
}

/// Finds the words of a subtitle to check, and puts corrections back without touching tags. The dictionary itself belongs
/// to the app, because only AppKit has one.
public enum GlossarySpellcheckSupport {
    // MARK: Words

    /// The words worth checking. Leaves out tags, Japanese, numbers, web addresses, single letters, honorifics such as `-san`
    /// and the first half of a stutter such as `Th-that`.
    public static func words(in text: String) -> [SubtitleWord] {
        var words: [SubtitleWord] = []
        var offset = 0
        for segment in ASSTextLexer.segments(text) {
            if segment.kind == .text { words += self.words(inPlain: segment.text, at: offset) }
            offset += segment.text.utf16.count
        }
        return words
    }

    private static func words(inPlain text: String, at offset: Int) -> [SubtitleWord] {
        let characters = Array(text)
        /// Where each character starts, in UTF-16 units.
        let places = characters.reduce(into: [offset]) { $0.append($0[$0.count - 1] + $1.utf16.count) }
        func at(_ index: Int) -> Character? { characters.indices.contains(index) ? characters[index] : nil }

        var words: [SubtitleWord] = []
        var index = 0
        while index < characters.count {
            if characters[index] == "<", let end = characters[index...].firstIndex(of: ">"),
               at(index + 1).map({ $0.isLetter || $0 == "/" }) == true {
                index = end + 1
                continue
            }
            guard isWordCharacter(characters[index]) else {
                index += 1
                continue
            }
            let start = index
            while let next = at(index), isWordCharacter(next)
                || (SpellingVocabulary.isApostrophe(next) && at(index + 1).map(isWordCharacter) == true) { index += 1 }
            // `R2D2`, `5th`, `name@example.com`, `#tag` and `google.com` are not words of a language.
            if let before = at(start - 1), before.isNumber || "@/#_\\".contains(before) { continue }
            if let after = at(index), after.isNumber || "@/_\\".contains(after) { continue }
            if at(index) == ".", at(index + 1)?.isLowercase == true { continue }
            if at(start - 1) == ".", at(start - 2)?.isLetter == true, characters[start].isLowercase { continue }

            var end = index
            if end - start > 2, SpellingVocabulary.isApostrophe(characters[end - 2]), "sS".contains(characters[end - 1]) { end -= 2 }
            let word = String(characters[start..<end])
            guard word.count > 1 else { continue }
            if at(start - 1) == "-", HonorificsSourceMatchEngine.standard.contains(word.lowercased()) { continue }
            if at(index) == "-", word.count < 4 {
                let rest = characters[(index + 1)...].prefix(word.count)
                if String(rest).lowercased() == word.lowercased() { continue }
            }
            words.append(SubtitleWord(text: word, range: NSRange(location: places[start], length: places[end] - places[start])))
        }
        return words
    }

    /// Two words with one space between them.
    struct SpacedPair {
        var first: String
        var second: String
        /// Both, with the space.
        var word: SubtitleWord
    }

    /// The neighbors in a line that may be one word with a stray space in it. No tag and no line break is between them.
    static func spacedPairs(in text: String) -> [SpacedPair] {
        guard text.contains(where: { $0 == " " || $0 == "\u{A0}" }) else { return [] }
        var pairs: [SpacedPair] = [], offset = 0
        for segment in ASSTextLexer.segments(text) {
            if segment.kind == .text { pairs += spacedPairs(inPlain: segment.text, at: offset) }
            offset += segment.text.utf16.count
        }
        return pairs
    }

    private static func spacedPairs(inPlain text: String, at offset: Int) -> [SpacedPair] {
        let characters = Array(text)
        func at(_ index: Int) -> Character? { characters.indices.contains(index) ? characters[index] : nil }
        var runs: [Range<Int>] = [], index = 0
        while index < characters.count {
            let start = index
            while let next = at(index), isWordCharacter(next) { index += 1 }
            if index > start { runs.append(start..<index) } else { index += 1 }
        }
        return zip(runs, runs.dropFirst()).compactMap { first, second in
            guard first.upperBound + 1 == second.lowerBound, characters[first.upperBound] == " " || characters[first.upperBound] == "\u{A0}"
            else { return nil }
            // Not a part of `R2D2`, `name@example.com` or `don't`. A possessive ending is fine.
            if let before = at(first.lowerBound - 1), before.isNumber || SpellingVocabulary.isApostrophe(before) || "@/#_\\".contains(before) { return nil }
            if let after = at(second.upperBound) {
                if after.isNumber || "@/_\\".contains(after) { return nil }
                if SpellingVocabulary.isApostrophe(after), let ending = at(second.upperBound + 1), isWordCharacter(ending),
                   !"sS".contains(ending) || at(second.upperBound + 2).map(isWordCharacter) == true { return nil }
            }
            let form = String(characters[first.lowerBound..<second.upperBound])
            let start = offset + characters[..<first.lowerBound].reduce(0) { $0 + $1.utf16.count }
            return SpacedPair(
                first: String(characters[first]), second: String(characters[second]),
                word: SubtitleWord(text: form, range: NSRange(location: start, length: form.utf16.count))
            )
        }
    }

    /// Where a word is in the line, spelled exactly like this. It can also be a name with a stray space, such as `Y ohko`, or with
    /// a digit, such as `Ak1ra`.
    private static func places(of word: String, in text: String) -> [SubtitleWord] {
        // Most lines do not have it, and this is a much faster answer.
        guard text.contains(word) else { return [] }
        let found = word.contains(where: \.isWhitespace) ? spacedPairs(in: text).map(\.word)
            : word.contains(where: \.isNumber) ? GlossaryRomanizationResolver.words(in: text) : words(in: text)
        // `KO KO KO` has `KO KO` once.
        return found.filter { $0.text == word }.reduce(into: []) { places, place in
            if place.range.location >= places.last?.range.upperBound ?? 0 { places.append(place) }
        }
    }

    /// A letter of an alphabet. Kana, kanji and hangul have no spelling to check.
    private static func isWordCharacter(_ character: Character) -> Bool {
        guard character.isLetter, let scalar = character.unicodeScalars.first?.value else { return false }
        return scalar < 0x2E80 && !(0x1100...0x11FF).contains(scalar)
    }

    // MARK: Language

    /// The dictionary for the lines of an episode, found from what they say. The source language of a Show Preset is the spoken
    /// one, and most subtitles are a translation of it. A few words say too little, and count as English.
    public static func language(of lines: [String], among available: [String]) -> String {
        let sample = stride(from: 0, to: lines.count, by: max(1, lines.count / 100)).flatMap { words(in: lines[$0]).map(\.text) }
        guard sample.count >= 12 else { return SpellcheckLanguageResolver.defaultLanguage }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(sample.joined(separator: " "))
        let best = recognizer.languageHypotheses(withMaximum: 1).first { $0.value >= 0.9 }
        return SpellcheckLanguageResolver.resolve(best?.key.rawValue, availableLanguages: available)
    }

    // MARK: Underlines

    /// What to underline in one line. `misspelled` holds the words that the dictionary does not know. A dismissed rule, and
    /// the punctuation of a sign, are left alone. 18h: so are the words of a karaoke line, which are Romaji or cut into syllables.
    public static func squiggles(
        in text: String, misspelled: Set<String>, vocabulary: SpellingVocabulary, dismissedRuleIDs: Set<String> = [], isSign: Bool = false,
        isKaraoke: Bool = false
    ) -> [SubtitleSquiggle] {
        var found = isKaraoke ? [] : words(in: text).filter { misspelled.contains($0.text) && !vocabulary.contains($0.text) }
            .map { SubtitleSquiggle(range: $0.range, kind: .spelling(word: $0.text)) }
        if !isSign {
            found += SubtitleHygieneEngine.punctuationSpans(in: text).filter { !dismissedRuleIDs.contains($0.rule.rawValue) }
                .map { SubtitleSquiggle(range: $0.range, kind: .punctuation($0)) }
        }
        return found.sorted { $0.range.location < $1.range.location }
    }

    // MARK: Corrections

    /// The line with one word replaced. Nil when the text is no longer what was checked.
    public static func replacing(_ word: SubtitleWord, in text: String, with correction: String) -> String? {
        guard let range = Range(word.range, in: text), text[range] == word.text else { return nil }
        return text.replacingCharacters(in: range, with: correction)
    }

    /// How often the word is in the line, spelled exactly like this.
    public static func count(of word: String, in text: String) -> Int {
        places(of: word, in: text).count
    }

    /// The line with every occurrence of the word replaced. Nil when it has none.
    public static func replacingAll(_ word: String, in text: String, with correction: String) -> String? {
        let found = places(of: word, in: text)
        guard !found.isEmpty else { return nil }
        return found.reversed().reduce(text) { replacing($1, in: $0, with: correction) ?? $0 }
    }

    /// Damerau-Levenshtein: how many letters to add, remove, change or swap with their neighbor.
    public static func editDistance(_ lhs: [Character], _ rhs: [Character]) -> Int {
        guard !lhs.isEmpty, !rhs.isEmpty else { return max(lhs.count, rhs.count) }
        var beforeLast: [Int] = [], last = Array(0...rhs.count)
        for row in 1...lhs.count {
            var current = [row]
            for column in 1...rhs.count {
                var best = min(last[column] + 1, current[column - 1] + 1, last[column - 1] + (lhs[row - 1] == rhs[column - 1] ? 0 : 1))
                if row > 1, column > 1, lhs[row - 1] == rhs[column - 2], lhs[row - 2] == rhs[column - 1] {
                    best = min(best, beforeLast[column - 2] + 1)
                }
                current.append(best)
            }
            beforeLast = last
            last = current
        }
        return last[rhs.count]
    }
}

/// How often a misspelled word is in the lines that may change.
public struct MisspellingCount: Equatable, Sendable {
    public var occurrences = 0
    public var lines = 0

    public init() {}

    public mutating func add(_ occurrences: Int) {
        guard occurrences > 0 else { return }
        self.occurrences += occurrences
        lines += 1
    }

    /// **Replace All** is there only when it does more than replacing the one word.
    public var offersReplaceAll: Bool { occurrences > 1 }

    /// `Replace All “Ychko” (3 lines)`.
    public func replaceAllTitle(for word: String) -> String {
        "Replace All “\(word)” (\(lines) \(lines == 1 ? "line" : "lines"))"
    }
}
