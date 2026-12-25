import Foundation

// MARK: - 19j Times from the reading to the kanji

/// Gives a line of kanji the times of the same line in romaji or kana. Someone links the next few syllables to the next few letters,
/// again and again until both lines are at their end. What comes next is suggested, so most lines only need Return.
///
/// The result is a line for karaskel: `{\k5}明日|あ{\k10}#|し{\k5}#|た`, with a reading above the kanji and one highlight for each of its
/// syllables.
public struct KaraokeKanjiTimer: Equatable, Sendable {
    /// A syllable of the timed line.
    public struct Sung: Equatable, Sendable {
        /// As it is in that line, without spaces.
        public var text: String
        /// In hiragana.
        public var reading: String
        public var durationCs: Int
        /// The silence after it.
        public var restCs: Int
    }

    /// Letters that are sung with some syllables.
    public struct Link: Equatable, Sendable {
        /// Of `letters`.
        public var letters: Range<Int>
        /// Of `syllables`.
        public var syllables: Range<Int>
        /// Nil lets the width of the reading decide.
        public var flow: KaraokeRubyFlow?

        public init(letters: Range<Int>, syllables: Range<Int>, flow: KaraokeRubyFlow? = nil) { (self.letters, self.syllables, self.flow) = (letters, syllables, flow) }
    }

    public let syllables: [Sung]
    public let letters: [Character]
    public private(set) var links: [Link] = []
    /// What Return links: how many syllables, and how many letters.
    public private(set) var syllableCount = 0
    public private(set) var letterCount = 0
    private let leadCs: Int
    private let tagStyle: KaraokeTagStyle

    /// - Parameters:
    ///   - source: The line whose times are right.
    ///   - text: The same line in kanji and kana.
    public init(source: CueKaraoke, text: String) {
        var sung: [Sung] = [], lead = source.leadCs
        for syllable in source.syllables {
            let letters = syllable.text.trimmingCharacters(in: Self.unsung)
            if letters.isEmpty, syllable.joinsLast != true || sung.isEmpty {
                if sung.isEmpty { lead += syllable.durationCs } else { sung[sung.count - 1].restCs += syllable.durationCs }
                continue
            }
            // A line that has a reading already can also be the source.
            let own = syllable.furigana.map { KaraokeRubyFlow.split($0).text } ?? letters
            sung.append(Sung(text: own, reading: Self.kana(own), durationCs: syllable.durationCs, restCs: 0))
        }
        (syllables, leadCs, tagStyle) = (sung, lead, source.tagStyle)
        letters = Array(text)
        suggestNext()
    }

    private static let unsung = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).union(.symbols)
    static func isSung(_ letter: Character) -> Bool { letter.isLetter || letter.isNumber || letter == "ー" || letter == "々" }
    static func isKanji(_ letter: Character) -> Bool { letter == "々" || letter == "ヶ" || letter.unicodeScalars.contains { $0.properties.isIdeographic } }

    /// Whether a line is one that needs readings.
    public static func hasKanji(_ text: String) -> Bool { text.contains(where: isKanji) }

    // MARK: Where it is

    public var nextLetter: Int { links.last?.letters.upperBound ?? 0 }
    public var nextSyllable: Int { links.last?.syllables.upperBound ?? 0 }
    /// Whether every letter has its syllables. Marks after the last word need none.
    public var isComplete: Bool { !links.isEmpty && nextSyllable == syllables.count && !letters[nextLetter...].contains(where: Self.isSung) }
    /// The letters and syllables that Return links.
    public var pending: Link? {
        syllableCount > 0 && letterCount > 0 ? Link(letters: nextLetter..<nextLetter + letterCount, syllables: nextSyllable..<nextSyllable + syllableCount) : nil
    }

    public func text(of link: Link) -> String { String(letters[link.letters]) }
    public func reading(of link: Link) -> String { syllables[link.syllables].map(\.reading).joined() }

    // MARK: Keys

    /// `→` and `←`: one syllable more or less.
    public mutating func takeSyllables(_ change: Int) { syllableCount = min(max(syllableCount + change, min(1, syllables.count - nextSyllable)), syllables.count - nextSyllable) }

    /// `⇧→` and `⇧←`: one letter more or less. Marks go along with the letter before them.
    public mutating func takeLetters(_ change: Int) {
        let left = letters.count - nextLetter
        var count = min(max(letterCount + change.signum(), min(1, left)), left)
        while change > 0, nextLetter + count < letters.count, !Self.isSung(letters[nextLetter + count]) { count += 1 }
        while change < 0, count > 1, !Self.isSung(letters[nextLetter + count - 1]) { count -= 1 }
        letterCount = count
    }

    /// Return: links what is chosen and goes on to the next letters.
    @discardableResult public mutating func link() -> Bool {
        guard let pending else { return false }
        links.append(pending)
        suggestNext()
        return true
    }

    /// Backspace: takes the last link away and has it ready again.
    public mutating func unlink() {
        guard let last = links.popLast() else { return }
        (syllableCount, letterCount) = (last.syllables.count, last.letters.count)
    }

    public mutating func setFlow(_ flow: KaraokeRubyFlow?, ofLink place: Int) { if links.indices.contains(place) { links[place].flow = flow } }

    /// Links all that is left as suggested.
    public mutating func linkSuggestions() {
        links += suggestions()
        suggestNext()
    }

    private mutating func suggestNext() {
        let next = suggestions().first
        (syllableCount, letterCount) = (next?.syllables.count ?? 0, next?.letters.count ?? 0)
        // Something can always be chosen while both lines go on.
        if next == nil, nextLetter < letters.count, nextSyllable < syllables.count { (syllableCount, letterCount) = (1, 1) }
    }

    // MARK: Suggestions

    /// A piece of the kanji line that is linked as one: kanji in a row, a mora of kana, or a word of another language.
    private struct Unit {
        var letters: Range<Int>
        var kanjiCount: Int
        /// In hiragana. Nil for kanji.
        var reading: String?
    }

    /// Links for what is left of both lines. Kana in the line of kanji say how far the reading of the kanji between them goes.
    public func suggestions() -> [Link] {
        let units = units(from: nextLetter), start = nextSyllable, count = syllables.count - start
        guard !units.isEmpty, count > 0 else { return [] }
        // The cheapest way to give each unit some syllables. `best[u][s]`: the first u units took s syllables.
        var best = Array(repeating: Array(repeating: Double.infinity, count: count + 1), count: units.count + 1)
        var taken = Array(repeating: Array(repeating: 0, count: count + 1), count: units.count + 1)
        best[0][0] = 0
        for (number, unit) in units.enumerated() {
            for used in 0...count where best[number][used] < .infinity {
                for more in 0...min(count - used, unit.kanjiCount > 0 ? 6 * unit.kanjiCount : 4) {
                    let cost = best[number][used] + cost(unit, reading: syllables[(start + used)..<(start + used + more)])
                    if cost < best[number + 1][used + more] { (best[number + 1][used + more], taken[number + 1][used + more]) = (cost, more) }
                }
            }
        }
        // Syllables that no unit takes are worse than a reading that is too long.
        let ends = best[units.count].enumerated().map { used, cost -> Double in cost + 4 * Double(count - used) }
        guard var used = ends.indices.min(by: { ends[$0] < ends[$1] }) else { return [] }
        var links: [Link] = []
        for number in units.indices.reversed() {
            let more = taken[number + 1][used]
            if more > 0 {
                links.insert(Link(letters: units[number].letters, syllables: (start + used - more)..<(start + used)), at: 0)
            } else if links.isEmpty {
                // Letters without a syllable go to those after them, or to the last ones.
                links.insert(Link(letters: units[number].letters, syllables: (start + used)..<(start + used)), at: 0)
            } else {
                links[0].letters = units[number].letters.lowerBound..<links[0].letters.upperBound
            }
            used -= more
        }
        if links.count > 1, links[links.count - 1].syllables.isEmpty {
            let last = links.removeLast()
            links[links.count - 1].letters = links[links.count - 1].letters.lowerBound..<last.letters.upperBound
        }
        if let last = links.last, last.syllables.upperBound < syllables.count { links[links.count - 1].syllables = last.syllables.lowerBound..<syllables.count }
        return links.filter { !$0.syllables.isEmpty }
    }

    private func units(from start: Int) -> [Unit] {
        var units: [Unit] = [], place = start
        while place < letters.count {
            let first = place
            while place < letters.count, !Self.isSung(letters[place]) { place += 1 }
            guard place < letters.count else {
                // Marks at the end belong to the last word.
                if !units.isEmpty { units[units.count - 1].letters = units[units.count - 1].letters.lowerBound..<letters.count }
                break
            }
            let opening = place
            if Self.isKanji(letters[place]) {
                while place < letters.count, Self.isKanji(letters[place]) { place += 1 }
                units.append(Unit(letters: first..<place, kanjiCount: place - opening, reading: nil))
            } else {
                var end = place
                while end < letters.count, Self.isSung(letters[end]), !Self.isKanji(letters[end]) { end += 1 }
                for part in KaraokeSyllabifier.split(String(letters[place..<end])) {
                    let from = place == opening ? first : place
                    place += part.count
                    units.append(Unit(letters: from..<place, kanjiCount: 0, reading: Self.kana(part)))
                }
                place = end
            }
            let last = place
            // Marks and spaces go with the word before them, except for a bracket that opens the next one.
            while place < letters.count, !Self.isSung(letters[place]), !"「『（【〈《“(".contains(letters[place]) { place += 1 }
            if place > last, !units.isEmpty { units[units.count - 1].letters = units[units.count - 1].letters.lowerBound..<place }
        }
        return units
    }

    private func cost(_ unit: Unit, reading: ArraySlice<Sung>) -> Double {
        guard let wanted = unit.reading else {
            // Most kanji are read in two morae, and none in less than one syllable.
            guard !reading.isEmpty else { return 12 }
            return 0.4 * abs(Double(reading.count) - 2 * Double(unit.kanjiCount)) + (reading.count < unit.kanjiCount ? 1.5 : 0)
        }
        guard !reading.isEmpty else { return 6 }
        let sung = reading.map(\.reading).joined()
        return Self.sounds(sung) == Self.sounds(wanted) ? 0 : 3 + 2 * Double(reading.count - 1)
    }

    /// Hiragana for romaji, katakana and hiragana. Anything else stays as it is.
    static func kana(_ text: String) -> String {
        let plain = text.trimmingCharacters(in: unsung.subtracting(CharacterSet(charactersIn: "'’ー"))).lowercased().replacing("’", with: "'")
        // Foundation reads `tch` as something else.
        let latin = plain.replacing("tch", with: "cch")
        return latin.applyingTransform(.latinToHiragana, reverse: false).map { $0.applyingTransform(.hiraganaToKatakana, reverse: true) ?? $0 }?.replacing("'", with: "") ?? plain
    }

    /// Particles are sung as they are written in romaji, and a long vowel has more than one spelling.
    private static func sounds(_ kana: String) -> String {
        let rows = ["あかがさざただなはばぱまやらわぁゃ", "いきぎしじちぢにひびぴみりぃ", "うくぐすずつづぬふぶぷむゆるぅゅ", "えけげせぜてでねへべぺめれぇ", "おこごそぞとどのほぼぽもよろをぉょ"]
        var sounds = ""
        for letter in kana {
            switch letter {
            case "は": sounds.append("わ")
            case "へ": sounds.append("え")
            case "を": sounds.append("お")
            case "ぢ": sounds.append("じ")
            case "づ": sounds.append("ず")
            case "ー":
                guard let row = kana.last(where: { $0 != "ー" }).flatMap({ last in rows.firstIndex { $0.contains(last) } }) else { continue }
                sounds.append(["あ", "い", "う", "え", "う"][row])
            default: sounds.append(letter)
            }
        }
        // `kou`, `koo` and `kō`.
        return sounds.replacing(/([おこごそぞとどのほぼぽもよろょ])お/) { "\($0.output.1)う" }
    }

    // MARK: The line

    /// The line of kanji with its times. Letters that are not linked yet stay behind the last link without a time of their own.
    public func karaoke(style: KaraokeStyle = KaraokeStyle()) -> CueKaraoke {
        var result: [CueKaraoke.Syllable] = [], lastHasRuby = false
        for (number, link) in links.enumerated() {
            let own = Array(syllables[link.syllables]), text = Array(letters[link.letters])
            let isKanji = text.contains(where: Self.isKanji), end = text.lastIndex(where: Self.isSung).map { $0 + 1 } ?? text.count
            let marks = String(text[end...]), word = String(text[..<end]), pieces = isKanji ? [] : KaraokeSyllabifier.split(word)
            var rest = 0
            for (place, syllable) in own.enumerated() {
                let isLast = place == own.count - 1, duration = syllable.durationCs + (isLast ? 0 : syllable.restCs)
                if isLast { rest = syllable.restCs }
                if !isKanji, pieces.count == own.count {
                    // Kana show their own syllables.
                    result.append(.init(text: pieces[place], durationCs: duration))
                    continue
                }
                let flow = place > 0 || !isKanji ? .joined : link.flow ?? automaticFlow(reading: own.map(\.reading).joined(), letters: word, follows: lastHasRuby)
                result.append(.init(text: place == 0 ? word : "", durationCs: duration, furigana: isKanji ? flow.mark + syllable.reading : nil, joinsLast: place > 0))
            }
            lastHasRuby = isKanji
            // The reading stands above the kanji alone, so marks get a syllable without a time. A space can stay with the letters.
            if !marks.isEmpty {
                if !isKanji || marks.allSatisfy(\.isWhitespace), let word = result.lastIndex(where: { $0.joinsLast != true }) { result[word].text += marks } else {
                    result.append(.init(text: marks, durationCs: 0))
                    lastHasRuby = false
                }
            }
            if rest > 0, number < links.count - 1 || nextSyllable < syllables.count { result.append(.init(text: "", durationCs: rest)) }
        }
        let left = String(letters[nextLetter...])
        if !left.isEmpty { result.append(.init(text: left, durationCs: 0)) }
        return CueKaraoke(leadCs: leadCs, syllables: result, tagStyle: tagStyle, style: style)
    }

    /// Two readings in a row that are both wider than their kanji would move away from them if they went on from each other.
    private func automaticFlow(reading: String, letters: String, follows: Bool) -> KaraokeRubyFlow {
        guard Double(reading.count) * KaraokeRubyLayout.scale > Double(letters.count) else { return follows ? .breaks : .joined }
        return follows ? .breaks : .spills
    }
}

// MARK: - The line in its song

extension ImportedKaraokeBlock {
    static let kanjiSuffix = " Kanji"

    /// Gives a line of kanji its times and readings, and its style the smaller one for the readings. Tags at its start stay.
    /// - Parameter source: The line that the times are from. It can start at another moment.
    public mutating func setKanji(_ karaoke: CueKaraoke, line: UUID, from source: UUID) {
        guard let place = lines.firstIndex(where: { $0.id == line }), let start = lines.first(where: { $0.id == source })?.startMs else { return }
        var new = start == lines[place].startMs ? karaoke : karaoke.moved(startByMs: lines[place].startMs - start)
        new.leadTags = lines[place].karaoke.leadTags
        lines[place].karaoke = new
        addFuriganaStyles()
    }

    /// Adds the kanji to a line in romaji, sung at the same times. It has a style of its own, at the other edge of the picture.
    /// - Returns: The `id` of the new line.
    @discardableResult public mutating func addKanji(_ karaoke: CueKaraoke, to line: UUID) -> UUID? {
        guard let place = lines.firstIndex(where: { $0.id == line }), let base = styles.lazy.compactMap({ KaraokeScriptStyle(line: $0) }).first(where: { $0.name == lines[place].event.style }) else { return nil }
        let name = base.name + Self.kanjiSuffix
        if !styles.contains(where: { KaraokeScriptStyle(line: $0)?.name == name }) {
            var style = base
            style.name = name
            style.fields[1] = KaraokeRenderConfig().japaneseFontName
            style.fields[18] = String(base.alignment > 3 ? (base.alignment - 1) % 3 + 1 : base.alignment + 6)
            styles.append(style.line)
            // The template of the song draws it too.
            templates += templates.filter { $0.style == base.name && !$0.isCodeOnce && !$0.isForAllStyles }.map { row in
                var row = row
                row.style = name
                return row
            }
        }
        var new = ImportedKaraokeLine(event: lines[place].event)
        new.event.style = name
        new.karaoke = karaoke
        lines.insert(new, at: place + 1)
        if let singers = cast?.assignments[line]?.singers, !singers.isEmpty { cast?.assign(singers, to: [new.id]) }
        lineChoreographyOverrides[new.id] = lineChoreographyOverrides[line]
        addFuriganaStyles()
        return new.id
    }
}
