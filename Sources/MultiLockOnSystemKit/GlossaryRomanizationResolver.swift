import Foundation

// MARK: - 18e Garbled names and names with two spellings

/// What someone decided about a name that the subtitles and the cast spell differently.
public struct NameSpellingChoice: Codable, Equatable, Hashable, Sendable {
    /// The spelling of the series from now on.
    public var spelling: String
    /// Other spellings, which become that one.
    public var replaced: [String]
    /// Both are right, because they are two names. Nothing changes, and nobody is asked again.
    public var keepsBoth: Bool

    public init(spelling: String, replaced: [String], keepsBoth: Bool = false) {
        self.spelling = spelling
        self.replaced = replaced
        self.keepsBoth = keepsBoth
    }
}

/// A name that the subtitles write in another valid way than the cast does. Only a person can say which one is right.
public struct NameSpellingConflict: Equatable, Hashable, Identifiable, Sendable {
    /// `Yohko`, as the subtitles have it.
    public var inSubtitles: String
    /// `Youko`, as the Glossary or the Character Sheet has it.
    public var listed: String
    /// Lines with the spelling of the subtitles.
    public var lines: Int

    public init(inSubtitles: String, listed: String, lines: Int) {
        self.inSubtitles = inSubtitles
        self.listed = listed
        self.lines = lines
    }

    public var id: String { "\(inSubtitles)|\(listed)" }
}

/// Tells a name that OCR garbled, such as `Ychko`, from another romanization of the same name, such as `Yohko` for `Youko`. The
/// first is corrected. The second is asked about once. English words are never touched.
public struct GlossaryRomanizationResolver: Equatable, Sendable {
    public enum Finding: Equatable, Sendable {
        /// OCR damage, or a spelling that a person already replaced. Holds what it should say.
        case correction(String)
        /// A valid spelling of this listed name.
        case alternate(of: String)
    }

    struct Name: Equatable, Sendable {
        let text: String
        let sound: String
        /// The name in each romanization, because OCR reads what the subtitles say and not what the cast says.
        let spellings: [[Character]]
    }

    public let vocabulary: SpellingVocabulary
    let names: [Name]
    /// By the spelling that a person replaced, in lowercase.
    private let replacements: [String: String]
    /// Pairs that a person said are two names.
    private let settled: Set<String>

    public init(vocabulary: SpellingVocabulary, choices: [NameSpellingChoice] = []) {
        self.vocabulary = vocabulary
        // The Glossary wins over an older choice when somebody has changed it since.
        var replacements: [String: String] = [:], settled = Set<String>()
        for choice in choices {
            for other in choice.replaced where !choice.keepsBoth && vocabulary.contains(choice.spelling) && !vocabulary.contains(other) {
                replacements[other.lowercased()] = choice.spelling
            }
            if choice.keepsBoth { for other in choice.replaced { settled.insert(Self.pair(choice.spelling, other)) } }
        }
        self.replacements = replacements
        self.settled = settled
        names = vocabulary.nameWords.filter { $0.count >= 3 }.map { word in
            Name(text: word, sound: Self.sound(word), spellings: Self.spellings(of: word).map { Array($0) })
        }
    }

    public init(glossary: [ShowGlossaryEntry], characters: [CharacterSheetEntry] = [], choices: [NameSpellingChoice] = []) {
        self.init(vocabulary: SpellingVocabulary(glossary: glossary, characters: characters), choices: choices)
    }

    public var isEmpty: Bool { names.isEmpty }

    // MARK: Words

    /// What is wrong with one word, or nil when it is fine or not known. `isKnownWord` asks a dictionary.
    public func finding(for word: String, isKnownWord: (String) -> Bool) -> Finding? {
        guard word.count >= 3, !vocabulary.contains(word) else { return nil }
        if let spelling = replacements[word.lowercased()] { return .correction(Self.cased(spelling, like: word)) }
        // Names have a capital. A lowercase word is a word of some language, and so are `Ran`, `May` and `Ten`.
        guard word.first?.isUppercase == true, !Self.commonWords.contains(word.lowercased()), !isKnownWord(word.lowercased()) else { return nil }

        let sound = Self.sound(word), isRomaji = Self.isRomaji(word)
        if isRomaji, let name = names.first(where: { $0.sound == sound && Self.isRomaji($0.text) }) {
            return settled.contains(Self.pair(name.text, word)) ? nil : .alternate(of: name.text)
        }
        // A word that can be read aloud as Japanese may be a name that is missing from the list.
        guard word.count >= 4, !isRomaji, !isKnownWord(word) else { return nil }
        let found = names.map { (name: $0.text, distance: Self.distance(word, to: $0.spellings)) }.sorted { $0.distance < $1.distance }
        guard let best = found.first, best.distance <= Self.certainDistance(word.count),
              found.dropFirst().first(where: { $0.name.lowercased() != best.name.lowercased() }).map({ $0.distance - best.distance >= 0.3 }) ?? true
        else { return nil }
        return .correction(Self.cased(best.name, like: word))
    }

    /// The line with its garbled names corrected, or nil when there are none. Tags stay, and so do romaji lyrics.
    public func corrected(_ text: String, isKnownWord: (String) -> Bool) -> String? {
        guard !isEmpty else { return nil }
        let words = Self.words(in: text), fixes = words.compactMap { word -> (SubtitleWord, String)? in
            guard case .correction(let name) = finding(for: word.text, isKnownWord: isKnownWord), name != word.text else { return nil }
            return (word, name)
        }
        guard !fixes.isEmpty, !readsAsLyrics(words.map(\.text), isKnownWord) else { return nil }
        return fixes.reversed().reduce(text) { GlossarySpellcheckSupport.replacing($1.0, in: $0, with: $1.1) ?? $0 }
    }

    /// The names that the lines write in another valid way than the list, the most frequent one first.
    public func conflicts(in lines: [String], isKnownWord: (String) -> Bool) -> [NameSpellingConflict] {
        guard !isEmpty else { return [] }
        // `YOHKO` in a shout is the same spelling as `Yohko`.
        var counts: [String: (name: String, lines: Int, first: Int)] = [:], findings: [String: Finding?] = [:]
        for (index, line) in lines.enumerated() {
            let words = Self.words(in: line).map(\.text)
            for word in Set(words) {
                let known = findings[word]
                let finding = known ?? finding(for: word, isKnownWord: isKnownWord)
                if known == nil { findings[word] = .some(finding) }
                guard case .alternate(let name) = finding, !readsAsLyrics(words, isKnownWord) else { continue }
                counts[name == name.uppercased() ? word : word.capitalized, default: (name, 0, index)].lines += 1
            }
        }
        return counts.sorted { ($1.value.lines, $0.value.first) < ($0.value.lines, $1.value.first) }
            .map { NameSpellingConflict(inSubtitles: $0.key, listed: $0.value.name, lines: $0.value.lines) }
    }

    /// Four or more words, and most of them in no dictionary and on no list: a song in romaji, whose words look like names.
    private func readsAsLyrics(_ words: [String], _ isKnownWord: (String) -> Bool) -> Bool {
        readsAsLyrics(words, of: words.count, isKnownWord)
    }

    /// The same for a line of `count` words, without the ones that are known to be a name.
    func readsAsLyrics(_ words: [String], of count: Int, _ isKnownWord: (String) -> Bool) -> Bool {
        guard count >= 4 else { return false }
        return words.count { !vocabulary.contains($0) && !isKnownWord($0.lowercased()) } * 2 > count
    }

    /// The words of a line, with the ones that have a digit in place of a letter, such as `Ak1ra`.
    static func words(in text: String) -> [SubtitleWord] {
        var words = GlossarySpellcheckSupport.words(in: text), offset = 0
        for segment in ASSTextLexer.segments(text) {
            if segment.kind == .text {
                for match in segment.text.matches(of: /[A-Za-z][A-Za-z01]*[A-Za-z01]/) where match.output.contains(where: \.isNumber) {
                    guard match.output.count(where: \.isLetter) >= 3 else { continue }
                    let range = NSRange(match.range, in: segment.text)
                    words.append(SubtitleWord(text: String(match.output), range: NSRange(location: offset + range.location, length: range.length)))
                }
            }
            offset += segment.text.utf16.count
        }
        return words.sorted { $0.range.location < $1.range.location }
    }

    // MARK: Romanization

    /// How a name sounds, the same for every romanization: `Youko`, `Yohko`, `Yōko` and `Yoko` are all `yoko`.
    static func sound(_ word: String) -> String {
        var text = word.lowercased().replacing("’", with: "'").folding(options: .diacriticInsensitive, locale: nil)
        for (from, to) in [("sya", "sha"), ("syu", "shu"), ("syo", "sho"), ("tya", "cha"), ("tyu", "chu"), ("tyo", "cho"), ("cch", "tch"),
                           ("zya", "ja"), ("zyu", "ju"), ("zyo", "jo"), ("jya", "ja"), ("jyu", "ju"), ("jyo", "jo"), ("dzu", "zu"), ("du", "zu"),
                           ("zi", "ji"), ("di", "ji"), ("tu", "tsu"), ("n'", "n")] {
            text = text.replacing(from, with: to)
        }
        text = text.replacing(/(^|[^cs])hu/) { "\($0.output.1)fu" }
            .replacing(/si/, with: "shi").replacing(/ti/, with: "chi")
            .replacing(/m(?=[bpm])/, with: "n")
            // An `h` after a vowel makes it long, unless another vowel follows.
            .replacing(/([aiueo])h(?![aiueoy])/) { "\($0.output.1)" }
        return text.replacing("ou", with: "o").replacing("ei", with: "e").replacing(/([aiueo])\1/) { "\($0.output.1)" }
    }

    /// Whether the word can be read aloud as Japanese. `Yohko` can, and `Ychko` cannot.
    static func isRomaji(_ word: String) -> Bool {
        let text = word.lowercased().replacing("’", with: "'").folding(options: .diacriticInsensitive, locale: nil)
        let syllable = /(?:(?:kk|ss|tt|pp|gg|dd|bb|zz|jj|tch|cch)(?=[aiueoyhs])|)(?:(?:[kgnhbpmr]y|[sc]h|sy|ty|zy|jy|dy|ts|dz|[kgsztdnhbpmyrwfjv])?[aiueo]h?(?![aiueo]*h[^aiueoy])|n'?|m(?=[bpm]))/
        var rest = text[...]
        guard rest.contains(where: { "aiueo".contains($0) }) else { return false }
        while !rest.isEmpty {
            if let match = rest.prefixMatch(of: syllable), !match.output.isEmpty {
                rest = rest[match.range.upperBound...]
            } else if let first = rest.first, let second = rest.dropFirst().first, first == second, "ksptgdbzj".contains(first) {
                rest = rest.dropFirst()
            } else {
                return false
            }
        }
        return true
    }

    /// The name itself and the ways other people write it.
    static func spellings(of name: String) -> [String] {
        let rules: [(String, [String])] = [
            ("ou", ["oh", "o"]), ("oh", ["ou", "o"]), ("oo", ["ou", "oh", "o"]), ("uu", ["u"]), ("ei", ["e"]), ("shi", ["si"]), ("chi", ["ti"]),
            ("tsu", ["tu"]), ("fu", ["hu"]), ("ji", ["zi"]), ("n'", ["n"]), ("nb", ["mb"]), ("np", ["mp"]), ("nm", ["mm"]), ("mb", ["nb"]),
            ("mp", ["np"]),
        ]
        let word = name.lowercased().replacing("’", with: "'").folding(options: .diacriticInsensitive, locale: nil)
        var found = [word], index = 0
        while index < found.count, found.count < 32 {
            for (from, others) in rules {
                for range in found[index].ranges(of: from) {
                    for other in others {
                        let next = found[index].replacingCharacters(in: range, with: other)
                        if !found.contains(next) { found.append(next) }
                    }
                }
            }
            index += 1
        }
        // A short `o` in the list can be long in the subtitles: `Yoko` for `Yohko`.
        for (place, character) in zip(word.indices, word) where character == "o" && isRomaji(word) {
            let next = word.index(after: place)
            guard next == word.endIndex || !"aiueoh".contains(word[next]) else { continue }
            for long in ["oh", "ou"] { found.append(word.replacingCharacters(in: place..<next, with: long)) }
        }
        return Array(found.prefix(40))
    }

    // MARK: OCR

    /// How far a word may be from a name to be that name without asking: one or two letters that look alike in a short one.
    static func certainDistance(_ letters: Int) -> Double { min(1, 0.16 * Double(letters)) }

    /// The distance to the closest spelling of a name. For the menu of an underlined word.
    static func distance(_ word: String, toName name: String) -> Double {
        distance(word, to: spellings(of: name).map { Array($0) })
    }

    static func distance(_ word: String, to spellings: [[Character]]) -> Double {
        distance(Array(word.lowercased().folding(options: .diacriticInsensitive, locale: nil)), to: spellings)
    }

    static func distance(_ letters: [Character], to spellings: [[Character]]) -> Double {
        return spellings.lazy.filter { abs($0.count - letters.count) <= 3 }.map { confusionDistance(letters, $0) }.min() ?? .infinity
    }

    static let similar = 0.3

    /// Each bit represents a group of letters OCR confuses. An h belongs to two groups.
    private static func confusionGroup(_ letter: Character) -> UInt8 {
        switch letter {
        case "c", "o", "e", "0": 1
        case "l", "i", "1": 2
        case "b": 4
        case "n": 8
        case "h": 4 | 8
        default: 0
        }
    }

    /// Two letters that look like one. Avoid constructing a string in each cell of the matrix.
    private static func ligature(_ first: Character, _ second: Character) -> Character? {
        switch (first, second) {
        case ("r", "n"): "m"
        case ("c", "l"): "d"
        case ("v", "v"): "w"
        default: nil
        }
    }

    /// Edit distance in which letters that OCR mixes up cost little.
    static func confusionDistance(_ lhs: [Character], _ rhs: [Character]) -> Double {
        let groups = rhs.map(confusionGroup)
        let pairs = rhs.indices.map { $0 > 0 ? ligature(rhs[$0 - 1], rhs[$0]) : nil }
        var previous = (0...rhs.count).map(Double.init)
        var older = previous, current = previous
        for i in lhs.indices {
            let letter = lhs[i], group = confusionGroup(letter)
            let pair = i > 0 ? ligature(lhs[i - 1], letter) : nil
            current[0] = Double(i + 1)
            for j in rhs.indices {
                let cost: Double = letter == rhs[j] ? 0 : group & groups[j] != 0 ? similar : 1
                var best = min(previous[j + 1] + 1, current[j] + 1, previous[j] + cost)
                if pair == rhs[j] { best = min(best, older[j] + similar) }
                if pairs[j] == letter { best = min(best, previous[j - 1] + similar) }
                current[j + 1] = best
            }
            swap(&older, &previous)
            swap(&previous, &current)
        }
        return previous[rhs.count]
    }

    // MARK: Shared

    /// Whether a person said that this word and a listed name are two names.
    func isKeptApart(_ word: String) -> Bool { !settled.isEmpty && names.contains { settled.contains(Self.pair($0.text, word)) } }

    private static func pair(_ lhs: String, _ rhs: String) -> String { [lhs.lowercased(), rhs.lowercased()].sorted().joined(separator: "|") }

    /// `YCHKO` becomes `YOUKO`.
    private static func cased(_ name: String, like word: String) -> String {
        word.count > 1 && word == word.uppercased() && word.contains(where: \.isLetter) ? name.uppercased() : name
    }

    /// Words that are also names, or close to one. They stay even where no dictionary answers.
    static let commonWords: Set<String> = [
        "are", "ate", "ban", "cake", "came", "can", "cane", "care", "check", "chin", "china", "choke", "come", "day", "die", "dim", "don",
        "eve", "hear", "here", "hero", "ice", "keen", "ken", "kin", "kind", "king", "kite", "like", "line", "live", "lone", "long", "main",
        "make", "man", "may", "mean", "men", "mike", "min", "mine", "name", "nice", "none", "note", "once", "one", "our", "out", "over",
        "own", "pan", "ran", "ray", "rice", "rise", "rose", "run", "same", "sane", "say", "sin", "son", "sun", "take", "tan", "ten", "toe",
        "tone", "van", "way", "yes", "yet", "yoke", "yolk", "you", "your",
    ]
}
