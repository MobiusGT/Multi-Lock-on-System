import Foundation

// MARK: - 20n-QA7 (S-163) Names for words that come close

/// A word that is probably a listed name, and which names it may be. Nothing changes until a person picks one.
public struct MisreadName: Equatable, Identifiable, Sendable {
    /// Exactly as the line has it, such as `Yehko` or `Y ohko`, without a possessive ending or a suffix such as `-san`.
    public var word: SubtitleWord
    /// At most three, the best one first.
    public var names: [SpellingSuggestion]

    public init(word: SubtitleWord, names: [SpellingSuggestion]) { (self.word, self.names) = (word, names) }

    public var id: String { word.text }
    /// Whether a stray space parts the name.
    public var isSplit: Bool { word.text.contains(where: \.isWhitespace) }
}

extension GlossaryRomanizationResolver {
    /// The listed names that a word is probably meant to be, the best one first. Unlike `finding(for:isKnownWord:)`, which Stage 3
    /// follows without asking, this also answers for words that can be read as Romaji and for other spellings of a name.
    public func suggestions(for word: String, limit: Int = 3, isKnownWord: (String) -> Bool) -> [SpellingSuggestion] {
        guard !vocabulary.contains(word) else { return [] }
        return ranked(word, limit: limit, isKnownWord: isKnownWord)?.names ?? []
    }

    /// The words of a line that come close to a name, in the order of the line. Romaji lyrics have none.
    public func misreadNames(in text: String, isKnownWord: (String) -> Bool) -> [MisreadName] {
        misreadNames(in: text, isKnownWord: isKnownWord) { ranked($0, isKnownWord: isKnownWord) }
    }

    typealias Ranked = (names: [SpellingSuggestion], distance: Double)

    func misreadNames(in text: String, isKnownWord: (String) -> Bool, ranked: (String) -> Ranked?) -> [MisreadName] {
        guard !isEmpty else { return [] }
        let words = Self.words(in: text)
        var found: [(name: MisreadName, distance: Double)] = words.compactMap { word in
            // Names have a capital.
            guard word.text.first?.isUppercase == true, !vocabulary.contains(word.text), let best = ranked(word.text) else { return nil }
            return (MisreadName(word: word, names: best.names), best.distance)
        }
        for pair in GlossarySpellcheckSupport.spacedPairs(in: text) where mayBeSplit(pair, isKnownWord: isKnownWord) {
            guard let best = ranked(pair.first + pair.second) else { continue }
            // `Hakuhoin a` is a name and a word.
            let parts = found.indices.filter { NSIntersectionRange(found[$0].name.word.range, pair.word.range).length > 0 }
            guard parts.allSatisfy({ best.distance < found[$0].distance }) else { continue }
            for part in parts.reversed() { found.remove(at: part) }
            found.append((MisreadName(word: pair.word, names: best.names), best.distance))
        }
        guard !found.isEmpty else { return [] }
        let isLyric = readsAsLyrics(words.filter { word in
            !found.contains { NSIntersectionRange($0.name.word.range, word.range).length > 0 }
        }.map(\.text), of: words.count, isKnownWord)
        return isLyric ? [] : found.map(\.name).sorted { $0.word.range.location < $1.word.range.location }
    }

    /// `Y ohko` and `Hakuho in`, and never two words that are both fine, such as `I ran`.
    private func mayBeSplit(_ pair: GlossarySpellcheckSupport.SpacedPair, isKnownWord: (String) -> Bool) -> Bool {
        let (first, second) = (pair.first, pair.second)
        guard first.first?.isUppercase == true, first.count + second.count >= 4,
              second == second.lowercased() || (first + second) == (first + second).uppercased() else { return false }
        let parts = [first, second].filter { $0.count > 1 }
        return !parts.contains(where: vocabulary.contains)
            && parts.contains { !Self.commonWords.contains($0.lowercased()) && !isKnownWord($0.lowercased()) }
    }

    /// The names that a word is close to, and how far the best one is.
    func ranked(_ word: String, limit: Int = 3, isKnownWord: (String) -> Bool) -> Ranked? {
        let lower = word.lowercased()
        guard limit > 0, word.count >= 3, !Self.commonWords.contains(lower), !isKnownWord(lower), !isKeptApart(word) else { return nil }
        let isRomaji = Self.isRomaji(word), sound = Self.sound(word)
        let letters = Array(lower.folding(options: .diacriticInsensitive, locale: nil))
        let distances = Dictionary(names.map { name in
            let isSame = isRomaji && name.sound == sound && Self.isRomaji(name.text)
            return (name.text.lowercased(), isSame ? 0 : Self.distance(letters, to: name.spellings))
        }, uniquingKeysWith: min)
        // A short name is close to many others, so only another spelling of it counts, or one look-alike in a word that nobody can read.
        let allowed: Double = switch word.count {
        case ...3: 0
        case 4: isRomaji ? 0 : Self.similar
        default: Self.certainDistance(word.count)
        }
        guard let best = distances.values.min(), best <= allowed else { return nil }
        // macOS knows some names only with their capital, and takes every word in capitals for an acronym.
        if best > 0, isKnownWord(word == word.uppercased() ? word.capitalized : word) { return nil }

        // Another spelling of a name is that name. Otherwise one more mistake is allowed than in the best one.
        let limitOfOthers = best == 0 ? 0 : word.count <= 4 ? best : best + 1.001
        func distance(_ suggestion: SpellingSuggestion) -> Double { distances[suggestion.text.lowercased()] ?? .infinity }
        // Rerank only plausible spellings. A zero sound distance need not be a zero OCR distance,
        // so let the vocabulary compute that tie-breaker for alternate romanizations.
        let uppercase = word == word.uppercased()
        var close = vocabulary.suggestions(for: word, limit: .max) { name in
            let key = uppercase ? name.uppercased().lowercased() : name.lowercased()
            return (distances[key] ?? .infinity) <= limitOfOthers
        }
        // A long name can sound the same and still have many other letters.
        for name in names where distances[name.text.lowercased()] == best && !close.contains(where: { $0.text.lowercased() == name.text.lowercased() }) {
            close += vocabulary.suggestions(for: word == word.uppercased() ? name.text.uppercased() : name.text, limit: 1)
        }
        let sorted = close.enumerated().filter { distance($0.element) <= limitOfOthers }
            .sorted { (distance($0.element), $0.offset) < (distance($1.element), $1.offset) }
        return sorted.isEmpty ? nil : (sorted.prefix(limit).map(\.element), best)
    }
}

/// The names of one episode. It remembers every word, because an episode says the same ones again and again.
public final class GlossaryNameSuggester {
    public let resolver: GlossaryRomanizationResolver
    private let isKnownWord: (String) -> Bool
    private var known: [String: GlossaryRomanizationResolver.Ranked?] = [:]

    public init(resolver: GlossaryRomanizationResolver, isKnownWord: @escaping (String) -> Bool) {
        (self.resolver, self.isKnownWord) = (resolver, isKnownWord)
    }

    /// Like the same function of the resolver.
    public func misreadNames(in text: String) -> [MisreadName] {
        resolver.misreadNames(in: text, isKnownWord: isKnownWord) { word in
            if let answer = known[word] { return answer }
            let answer = resolver.ranked(word, isKnownWord: isKnownWord)
            known[word] = .some(answer)
            return answer
        }
    }
}
