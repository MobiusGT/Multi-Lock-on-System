import Foundation

// MARK: - 19d-3a Karaoke lines of a script

extension CueKaraoke {
    /// Reads `{\kf40}{\kf26}Wa{\kf30\-fx1}ra {\kf0}` with everything that a template can see: syllables without text or time,
    /// `漢|かん` and `#` of karaskel, `\-fx` marks and notes. `sourceText` writes the same line again.
    public init(sourceText text: String, style: KaraokeStyle = KaraokeStyle()) {
        var syllables: [Syllable] = [], leadTags = "", hasTag = false
        var current = Syllable(text: "", durationCs: 0), overrides: [Syllable.Override] = []
        func finish() {
            current.overrides = overrides.isEmpty ? nil : overrides
            current.readMarks()
            syllables.append(current)
            overrides = []
        }
        func note(_ tags: String) {
            if !hasTag, current.text.isEmpty {
                leadTags += "{\(tags)}"
            } else if let last = overrides.last, last.offset == current.text.count, last.tags.hasPrefix("\\"), tags.hasPrefix("\\") {
                overrides[overrides.count - 1].tags += tags
            } else {
                overrides.append(.init(offset: current.text.count, tags: tags))
            }
        }
        for segment in ASSTextLexer.segments(text) {
            switch segment.kind {
            case .text: current.text += segment.text
            // Aegisub has no escaped braces, so they can't come from a karaoke line of it.
            case .escape: current.text += segment.isLineBreak ? "\n" : segment.text == "\\h" ? "\u{A0}" : String(segment.text.dropFirst())
            case .overrideBlock:
                let block = segment.text.dropFirst().drop(while: \.isWhitespace)
                let inside = String(segment.text.hasSuffix("}") ? block.dropLast() : block)
                guard inside.contains("\\") else {
                    note(inside)
                    continue
                }
                var others = ""
                for tag in Self.tags(in: inside) {
                    guard let (kind, duration) = Self.karaokeTag(tag) else {
                        others += tag
                        continue
                    }
                    if !others.isEmpty { note(others) }
                    others = ""
                    if hasTag || !current.text.isEmpty { finish() }
                    hasTag = true
                    current = Syllable(text: "", durationCs: duration, tagStyle: kind)
                }
                if !others.isEmpty { note(others) }
            }
        }
        finish()
        // The tag that most syllables have is the one of the line.
        let kinds = Dictionary(grouping: syllables.compactMap(\.tagStyle)) { $0 }.mapValues(\.count)
        let kind = KaraokeTagStyle.allCases.max { kinds[$0, default: 0] < kinds[$1, default: 0] } ?? .kf
        for index in syllables.indices where syllables[index].tagStyle == kind { syllables[index].tagStyle = nil }
        self.init(syllables: syllables, tagStyle: kinds.isEmpty ? .kf : kind, style: style)
        if !leadTags.isEmpty { self.leadTags = leadTags }
    }

    /// The line for the `Comment: … karaoke` row that a template is applied to.
    public var sourceText: String {
        let lead = leadCs > 0 ? "{\\k\(leadCs)}" : ""
        // A line without any time has no tags either.
        if lead.isEmpty, syllables.count == 1, syllables[0].durationCs == 0, syllables[0].tagStyle == nil {
            return (leadTags ?? "") + syllables[0].sourceText(tag: "")
        }
        return (leadTags ?? "") + lead + syllables.map { $0.sourceText(tag: "\(($0.tagStyle ?? tagStyle).tag)\($0.durationCs)") }.joined()
    }

    /// Divides `\kf20\t(0,100,\fscx120)` at the backslashes that are not in parentheses.
    static func tags(in block: String) -> [String] {
        var tags: [String] = [], depth = 0
        for character in block {
            if character == "\\", depth <= 0 || tags.isEmpty { tags.append("") }
            if tags.isEmpty { tags.append("") }
            tags[tags.count - 1].append(character)
            if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
        }
        return tags
    }

    private static func karaokeTag(_ tag: String) -> (KaraokeTagStyle, Int)? {
        guard let match = tag.wholeMatch(of: /\\(k[fo]?|K[fo]?)\s*(\d*)[^\\]*/) else { return nil }
        // `\K` is `\kf`, and `\kt` is something else.
        guard match.output.2.isEmpty == false || tag.count <= match.output.1.count + 1 else { return nil }
        let kind: KaraokeTagStyle = switch match.output.1 {
        case "K", "kf", "Kf": .kf
        case "ko", "Ko": .ko
        default: .k
        }
        return (kind, min(Int(match.output.2) ?? 0, SubtitleTime.limit / 10))
    }
}

private extension CueKaraoke.Syllable {
    /// Takes the furigana and the `#` out of the text.
    mutating func readMarks() {
        let start = text.prefix { $0 == " " || $0 == "\t" }.count
        if let mark = text.dropFirst(start).first, mark == "#" || mark == "＃" {
            joinsLast = true
            text.remove(at: text.index(text.startIndex, offsetBy: start))
        }
        if let bar = text.firstIndex(where: { $0 == "|" || $0 == "｜" }) {
            let after = text[text.index(after: bar)...], space = String(after.reversed().prefix { $0 == " " || $0 == "\t" })
            furigana = String(after.dropLast(space.count))
            text = text[..<bar] + space
        }
        let count = text.count
        overrides = overrides?.map { .init(offset: min(count, $0.offset), tags: $0.tags) }
    }

    func sourceText(tag: String) -> String {
        var overrides = overrides ?? [], head = tag
        // `{\kf20\-fx1}`, as people write it
        if !tag.isEmpty, let first = overrides.first, first.offset == 0, first.tags.hasPrefix("\\") {
            head += first.tags
            overrides.removeFirst()
        }
        // These two mean something at this place, and they don't stand for themselves in this syllable.
        var letters = text.map { letter -> String in
            switch letter {
            case "|", "｜": "│"
            case "{": "("
            case "}": ")"
            case "\u{A0}": "\\h"
            default: letter.isNewline ? "\\N" : String(letter)
            }
        }
        let start = text.prefix(while: \.isWhitespace).count, end = text.reversed().prefix(while: \.isWhitespace).count
        if joinsLast == true {
            letters.insert("#", at: min(start, letters.count))
            for index in overrides.indices where overrides[index].offset > start { overrides[index].offset += 1 }
        } else if start < letters.count, letters[start] == "#" || letters[start] == "＃" {
            // libass and karaskel take the first letter for another one, and nobody sees it.
            letters[start] = "\u{2060}" + letters[start]
        }
        if let furigana {
            let place = max(0, letters.count - (start == text.count ? 0 : end))
            letters.insert("|" + furigana, at: place)
            for index in overrides.indices where overrides[index].offset > place { overrides[index].offset += 1 }
        }
        var line = head.isEmpty ? "" : "{\(head)}"
        for place in 0...letters.count {
            for item in overrides where min(item.offset, letters.count) == place { line += "{\(item.tags)}" }
            if place < letters.count { line += letters[place] }
        }
        return line
    }
}

// MARK: - Another text for the same times

extension CueKaraoke {
    /// Puts another text on the syllables. Words that stay keep their syllables, and a changed word goes on the time of the old one.
    public mutating func setText(_ new: String) {
        guard new != text else { return }
        syllables = KaraokeTextFitter(syllables, text: new).syllables
    }
}

private struct KaraokeTextFitter {
    private enum Place: Hashable {
        /// Letters of a syllable that stays
        case syllable(Int)
        /// Syllables of changed words, to be divided again
        case region(Int)
        /// New words
        case added(Int)
        /// Marks before the first letter that stays
        case start
    }

    private(set) var syllables: [CueKaraoke.Syllable]
    private var letters: [(character: Character, place: Place)] = []
    private var regions: [ClosedRange<Int>] = []
    private var addedCount = 0

    init(_ syllables: [CueKaraoke.Syllable], text: String) {
        self.syllables = syllables
        guard !syllables.isEmpty else {
            self.syllables = [.init(text: text, durationCs: 0)]
            return
        }
        guard syllables.contains(where: { !$0.text.isEmpty }) else {
            // Only pauses: the longest one takes the text.
            let longest = syllables.indices.max { syllables[$0].durationCs < syllables[$1].durationCs } ?? 0
            let pieces = Self.pieces(text), shares = Self.shares(syllables[longest].durationCs, pieces.count)
            self.syllables.replaceSubrange(longest...longest, with: zip(pieces, shares).map { .init(text: $0, durationCs: $1, tagStyle: syllables[longest].tagStyle) })
            return
        }
        match(text)
        settle()
        write()
    }

    private static func isWord(_ letter: Character) -> Bool { letter.isLetter || letter.isNumber }

    /// Words, spaces, and single letters of a script without spaces.
    private static func tokens(_ text: [Character]) -> [Range<Int>] {
        func kind(_ letter: Character) -> Int {
            if letter.isWhitespace { return 0 }
            guard isWord(letter) || letter == "'" || letter == "’" else { return 1 }
            return letter.unicodeScalars.allSatisfy { $0.value < 0x2E80 } ? 2 : 1
        }
        var tokens: [Range<Int>] = []
        for (place, letter) in text.enumerated() {
            if let last = tokens.last, kind(letter) != 1, kind(text[last.lowerBound]) == kind(letter) {
                tokens[tokens.count - 1] = last.lowerBound..<place + 1
            } else {
                tokens.append(place..<place + 1)
            }
        }
        return tokens
    }

    // MARK: What stays

    private typealias Old = (character: Character, owner: Int)

    private mutating func match(_ text: String) {
        let old: [Old] = syllables.enumerated().flatMap { index, syllable in syllable.text.map { ($0, index) } }
        let new = Array(text), oldCharacters = old.map(\.character)
        let oldTokens = Self.tokens(oldCharacters), newTokens = Self.tokens(new)
        let change = newTokens.map { String(new[$0]) }.difference(from: oldTokens.map { String(oldCharacters[$0]) })
        var removed: Set<Int> = [], inserted: Set<Int> = []
        for step in change {
            switch step {
            case .remove(let offset, _, _): removed.insert(offset)
            case .insert(let offset, _, _): inserted.insert(offset)
            }
        }
        var (o, n) = (0, 0)
        while o < oldTokens.count || n < newTokens.count {
            var gone: [Old] = [], came: [Character] = []
            while o < oldTokens.count, removed.contains(o) {
                gone += old[oldTokens[o]]
                o += 1
            }
            while n < newTokens.count, inserted.contains(n) {
                came += new[newTokens[n]]
                n += 1
            }
            if !gone.isEmpty { replace(gone, with: came) } else if !came.isEmpty { add(came) }
            if o < oldTokens.count, n < newTokens.count, !removed.contains(o), !inserted.contains(n) {
                keep(old[oldTokens[o]])
                (o, n) = (o + 1, n + 1)
            }
        }
    }

    private mutating func keep(_ old: ArraySlice<Old>) { letters += old.map { ($0.character, .syllable($0.owner)) } }

    private mutating func add(_ came: [Character]) {
        // Marks and spaces go to the syllable before them.
        let marks = came.contains(where: Self.isWord) ? came.prefix(while: \.isWhitespace) : came[...]
        let place = letters.last?.place ?? .start
        letters += marks.map { ($0, place) }
        guard marks.count < came.count else { return }
        letters += came[marks.endIndex...].map { ($0, .added(addedCount)) }
        addedCount += 1
    }

    private mutating func replace(_ gone: [Old], with came: [Character]) {
        let start = zip(gone, came).prefix { $0.character == $1 }.count
        let end = zip(gone.dropFirst(start).reversed(), came.dropFirst(start).reversed()).prefix { $0.character == $1 }.count
        keep(gone[..<start])
        let middle = gone[start..<gone.count - end], change = came[start..<came.count - end]
        // A word that only goes leaves its syllables as pauses.
        if !change.isEmpty, let first = middle.first?.owner, let last = middle.last?.owner {
            if first < last {
                if let known = regions.last, known.upperBound >= first {
                    regions[regions.count - 1] = known.lowerBound...last
                } else {
                    regions.append(first...last)
                }
            }
            letters += change.map { ($0, first == last ? .syllable(first) : .region(regions.count - 1)) }
        } else if !change.isEmpty {
            let owner = (start > 0 ? gone[start - 1] : gone[start]).owner
            letters += change.map { ($0, .syllable(owner)) }
        }
        keep(gone[(gone.count - end)...])
    }

    /// Gives every letter its final place.
    private mutating func settle() {
        for index in letters.indices {
            if case .syllable(let owner) = letters[index].place, let region = regions.firstIndex(where: { $0.contains(owner) }) {
                letters[index].place = .region(region)
            }
        }
        if let first = letters.first(where: { $0.place != .start })?.place {
            for index in letters.indices.prefix(while: { letters[$0].place == .start }) { letters[index].place = first }
        }
        // A new word in the middle of a syllable: the space after it goes along, but letters keep the word where it is.
        var anchor: Place?, index = 0
        while index < letters.count {
            guard case .added = letters[index].place else {
                anchor = letters[index].place
                index += 1
                continue
            }
            let end = letters[index...].firstIndex { if case .added = $0.place { false } else { true } } ?? letters.count
            guard let anchor else {
                index = end
                continue
            }
            let tail = letters[end...].prefix { $0.place == anchor }, stays = letters[end...].contains { $0.place == anchor && Self.isWord($0.character) }
            for place in stays ? index..<end : end..<tail.endIndex { letters[place].place = stays ? anchor : letters[index].place }
            index = max(end, tail.endIndex)
        }
    }

    // MARK: The new syllables

    private mutating func write() {
        var texts: [Place: String] = [:], added: [Place: String] = [:], anchor = Place.start
        for (character, place) in letters {
            if case .added = place {
                added[anchor, default: ""].append(character)
            } else {
                texts[place, default: ""].append(character)
                anchor = place
            }
        }
        var result: [CueKaraoke.Syllable] = [], index = 0, opening = 0..<0
        let first = syllables.firstIndex { !$0.text.isEmpty } ?? 0
        /// New words share the time of the syllable that they follow.
        func add(after place: Place) {
            guard let words = added[place], let lender = result.lastIndex(where: { !$0.text.isEmpty && $0.joinsLast != true }) else { return }
            let pieces = Self.pieces(words), shares = Self.shares(result[lender].durationCs, pieces.count + 1), kind = result[lender].tagStyle
            result[lender].durationCs = shares[0]
            result.insert(contentsOf: zip(pieces, shares.dropFirst()).map { .init(text: $0, durationCs: $1, tagStyle: kind) }, at: lender + 1)
        }
        while index < syllables.count {
            if index == first, let words = added[.start] {
                let pieces = Self.pieces(words)
                opening = result.count..<result.count + pieces.count
                result += pieces.map { .init(text: $0, durationCs: 0) }
            }
            if let region = regions.firstIndex(where: { $0.lowerBound == index }) {
                result += Self.divide(texts[.region(region)] ?? "", over: Array(syllables[regions[region]]))
                index = regions[region].upperBound + 1
                add(after: .region(region))
            } else {
                result.append(syllables[index].with(text: texts[.syllable(index)] ?? ""))
                index += 1
                add(after: .syllable(index - 1))
            }
        }
        // At the start of a line they share the time of what comes next.
        if !opening.isEmpty, let lender = result.indices.first(where: { $0 >= opening.upperBound && result[$0].durationCs > 0 }) {
            let shares = Self.shares(result[lender].durationCs, opening.count + 1)
            for (place, share) in zip(Array(opening) + [lender], shares) {
                result[place].durationCs = share
                result[place].tagStyle = result[lender].tagStyle
            }
        }
        syllables = result
    }

    private static func pieces(_ text: String) -> [String] {
        let pieces = KaraokeSyllabifier.split(text)
        return pieces.joined() == text && !pieces.isEmpty ? pieces : [text]
    }

    private static func shares(_ total: Int, _ count: Int) -> [Int] { (0..<count).map { ($0 + 1) * total / count - $0 * total / count } }

    /// The new text of some syllables in a row.
    private static func divide(_ text: String, over old: [CueKaraoke.Syllable]) -> [CueKaraoke.Syllable] {
        // Pauses and joined syllables stay where they are when there is a piece for every other one.
        let sung = old.indices.filter { !old[$0].text.isEmpty }, pieces = text.isEmpty ? [] : pieces(text)
        if pieces.isEmpty || pieces.count == sung.count {
            var next = pieces.makeIterator()
            return old.map { $0.text.isEmpty ? $0 : $0.with(text: next.next() ?? "") }
        }
        // Everything else belongs to the syllable before it.
        var whole: [CueKaraoke.Syllable] = [], lead: [CueKaraoke.Syllable] = []
        for syllable in old {
            if !syllable.text.isEmpty { whole.append(syllable) } else if whole.isEmpty { lead.append(syllable) } else { whole[whole.count - 1].durationCs += syllable.durationCs }
        }
        let (many, few) = (pieces.count, whole.count)
        if many > few {
            return lead + whole.indices.flatMap { index in
                let own = pieces.indices.filter { $0 * few / many == index }
                return zip(own, shares(whole[index].durationCs, own.count)).map { place, share in
                    var syllable = place == own[0] ? whole[index].with(text: pieces[place]) : .init(text: pieces[place], durationCs: 0, tagStyle: whole[index].tagStyle)
                    syllable.durationCs = share
                    return syllable
                }
            }
        }
        return lead + pieces.indices.map { place in
            let own = whole.indices.filter { $0 * many / few == place }
            var syllable = whole[own[0]].with(text: pieces[place])
            syllable.durationCs = own.reduce(0) { $0 + whole[$1].durationCs }
            return syllable
        }
    }
}

private extension CueKaraoke.Syllable {
    func with(text new: String) -> Self {
        guard new != text else { return self }
        let count = new.count
        var copy = self
        copy.text = new
        copy.overrides = overrides?.map { .init(offset: min(count, $0.offset), tags: $0.tags) }
        // The reading belongs to a kanji. Another kanji may well be a corrected one with the same reading.
        if furigana != nil, !new.unicodeScalars.contains(where: { $0.properties.isIdeographic }) { copy.furigana = nil }
        return copy
    }
}
