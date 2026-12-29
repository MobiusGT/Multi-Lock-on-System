import Foundation

public protocol KaraokeSearchableItem: Identifiable, Sendable where ID == String {
    var title: String { get }
    var subtitle: String { get }
    var groupTitle: String { get }
    var themeBucket: KaraokeSearchTheme { get }
    var keywords: [String] { get }
}

public struct KaraokeSearchResult<Item: KaraokeSearchableItem>: Identifiable, Sendable {
    public let item: Item
    public let score: Int
    /// Only a label from the display taxonomy. Never echo query, imported tags or expansion text.
    public let matchedTag: String?
    public var id: String { item.id }
}

/// Immutable postings, in catalog order. A word shared by hundreds of items gets one spelling check.
public struct KaraokeSearchIndex<Item: KaraokeSearchableItem>: Sendable {
    fileprivate struct Posting: Sendable {
        let offset: Int
        let inTitle: Bool
    }

    public let items: [Item]
    fileprivate let titles: [String]
    fileprivate let postings: [String: [Posting]]
    fileprivate let vocabulary: [SearchWord]
    /// The items of each alias family, and whether a concept of it is the whole title of the item.
    fileprivate let concepts: [[(offset: Int, isTitle: Bool)]]

    public init(_ items: [Item]) {
        self.items = items
        var titles: [String] = []
        var postings: [String: [Posting]] = [:]
        let families = KaraokeSearchAliases.families
        var concepts = Array(repeating: [(offset: Int, isTitle: Bool)](), count: families.count)
        for (offset, item) in items.enumerated() {
            let title = KaraokeSearchEngine.tokens(item.title)
            titles.append(title.joined(separator: " "))
            let fields = [item.subtitle, item.groupTitle, item.themeBucket.rawValue] + item.keywords
            let tags = KaraokeSearchEngine.tokens(fields.joined(separator: " "))
            let titleWords = Set(title)
            let words = titleWords.union(tags)
            for word in words {
                postings[word, default: []].append(Posting(offset: offset, inTitle: titleWords.contains(word)))
            }
            let tokens = title + tags
            var matched = Set<Int>()
            for (position, token) in tokens.enumerated() {
                guard let candidates = KaraokeSearchEngine.conceptsByFirstWord[token] else { continue }
                for candidate in candidates where tokens[(position + 1)...].starts(with: candidate.tail) {
                    matched.insert(candidate.family)
                }
            }
            for index in matched {
                concepts[index].append((offset, families[index].concepts.contains(titles[offset])))
            }
        }
        self.titles = titles
        self.postings = postings
        self.vocabulary = postings.keys.map(SearchWord.init)
        self.concepts = concepts
    }
}

public enum KaraokeSearchEngine {
    private static let locale = Locale(identifier: "en_US_POSIX")

    // Compile the fixed vocabulary once. A pack item only checks phrases beginning
    // at one of its tokens, including the same trailing-s variants as a single word.
    fileprivate static let conceptsByFirstWord: [String: [(family: Int, tail: [String])]] = {
        var lookup = [String: [(family: Int, tail: [String])]]()
        for (index, family) in KaraokeSearchAliases.families.enumerated() {
            for concept in family.concepts {
                for spelling in [concept, concept + "s"] {
                    let words = spelling.split(separator: " ").map(String.init)
                    if let first = words.first { lookup[first, default: []].append((index, Array(words.dropFirst()))) }
                }
            }
        }
        return lookup
    }()

    public static func tokens(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: locale)
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    public static func search<Item>(query: String, in items: [Item]) -> [KaraokeSearchResult<Item>] {
        search(query: query, in: KaraokeSearchIndex(items))
    }

    /// What an alias is worth for an item with one of its concepts, and for the item whose whole title is that concept.
    private static let phrasePoints = 28, titlePoints = 36
    private static let triggers = KaraokeSearchAliases.families.map { $0.triggers.map(SearchWord.init) }

    public static func search<Item>(query: String, in index: KaraokeSearchIndex<Item>) -> [KaraokeSearchResult<Item>] {
        let tokens = tokens(query)
        guard !tokens.isEmpty else { return index.items.map { .init(item: $0, score: 0, matchedTag: nil) } }
        let phrase = tokens.joined(separator: " ")
        let count = index.items.count
        var totals = Array(repeating: 0, count: count)
        var coverage = totals
        var best = totals
        var scores = totals
        for (position, token) in tokens.enumerated() {
            let needle = SearchWord(token)
            // 20n: a catalog number such as "g143" is one edit from a dozen others, so it is never a typo of them.
            let isCode = token.contains(where: \.isNumber)
            // An existing spelling still allows a nearby typo, but two edits from an
            // exact word can change the subject entirely (for example, sakura and aura).
            let known = index.postings[token] != nil
            for word in index.vocabulary {
                let direct = word.text.hasPrefix(token)
                guard direct || needle.isNear(word, limit: known ? 1 : 2) else { continue }
                for hit in index.postings[word.text] ?? [] {
                    let points = direct ? (hit.inTitle ? (token == word.text ? 60 : 55) : 40) : (hit.inTitle ? 16 : 12)
                    scores[hit.offset] = max(scores[hit.offset], points)
                }
            }
            // A phrase trigger is evidence for both words, without making either word a standalone alias.
            for (family, aliases) in triggers.enumerated() {
                var points = 0
                for alias in aliases {
                    if alias.text == token
                        || (position > 0 && alias.text == tokens[position - 1] + " " + token)
                        || (position + 1 < tokens.count && alias.text == token + " " + tokens[position + 1]) {
                        points = phrasePoints
                        break
                    }
                    if !known, !isCode, !alias.text.contains(" "), needle.isNear(alias) { points = 10 }
                }
                if points > 0 {
                    // 20n: the item that an alias names comes before the ones that only share a part of its name.
                    for hit in index.concepts[family] {
                        scores[hit.offset] = max(scores[hit.offset], hit.isTitle && points == phrasePoints ? titlePoints : points)
                    }
                }
            }
            for i in scores.indices where scores[i] > 0 {
                coverage[i] += 1
                totals[i] += scores[i]
                best[i] = max(best[i], scores[i])
                scores[i] = 0
            }
        }

        let complete = coverage.contains(tokens.count)
        var results: [KaraokeSearchResult<Item>] = []
        for i in totals.indices where coverage[i] > 0 {
            // Keep strong partials only when nothing covers the whole query.
            guard coverage[i] == tokens.count || (!complete && best[i] >= phrasePoints && coverage[i] * 2 >= tokens.count) else { continue }
            let title = index.titles[i]
            let bonus = title == phrase ? 100 : title.hasPrefix(phrase) ? 80 : 0
            let item = index.items[i]
            let score = coverage[i] * 100 + totals[i] + bonus
            results.append(.init(item: item, score: score, matchedTag: best[i] <= 40 ? item.themeBucket.rawValue : nil))
        }
        // Swift's stable sort preserves the supplied catalog order on a tie.
        return results.sorted { $0.score > $1.score }
    }
}

private struct SearchWord: Sendable {
    let text: String
    let letters: [Character]
    let mask: UInt64

    init(_ text: String) {
        self.text = text
        letters = Array(text)
        mask = text.unicodeScalars.reduce(0) { $0 | (1 &<< $1.value) }
    }

    /// Bounded Damerau-Levenshtein with adjacent transpositions. A subsequence within
    /// the length bound can be accepted directly, without allocating the distance rows.
    func isNear(_ other: Self, limit maximum: Int = 2) -> Bool {
        let n = letters.count, m = other.letters.count
        guard n >= 4 else { return false }
        let limit = n < 6 ? 1 : maximum
        guard abs(n - m) <= limit, (mask ^ other.mask).nonzeroBitCount <= limit * 2 else { return false }
        let short = n <= m ? letters : other.letters
        let long = n <= m ? other.letters : letters
        var next = 0
        for char in long where char == short[next] {
            next += 1
            if next == short.count { return true }
        }
        var previous = Array(0...m)
        var row = Array(repeating: limit + 1, count: m + 1)
        var older = row
        for i in 1...n {
            let low = max(1, i - limit), high = min(m, i + limit)
            row[low - 1] = low == 1 ? i : limit + 1
            if high < m { row[high + 1] = limit + 1 }
            var minimum = limit + 1
            for j in low...high {
                let substitution = letters[i - 1] == other.letters[j - 1] ? 0 : 1
                row[j] = min(row[j - 1] + 1, previous[j] + 1, previous[j - 1] + substitution)
                if i > 1, j > 1, letters[i - 1] == other.letters[j - 2], letters[i - 2] == other.letters[j - 1] {
                    row[j] = min(row[j], older[j - 2] + 1)
                }
                minimum = min(minimum, row[j])
            }
            if minimum > limit { return false }
            swap(&older, &previous)
            swap(&previous, &row)
        }
        return previous[m] <= limit
    }
}
