import Foundation

// MARK: - 19d-3b Syllables by hand

/// Moves, divides and joins the syllables of a line. The text of the line and everything around it stay as they are, so a line that
/// was changed here still fits its cue.
extension CueKaraoke {
    /// When each syllable starts, and when the last one ends, in hundredths of a second from the start of the line. The first of them
    /// is the end of the pause before the song.
    public var boundaries: [Int] {
        var time = leadCs, places = [time]
        for syllable in syllables {
            time += syllable.durationCs
            places.append(time)
        }
        return places
    }

    /// When a syllable is sung, from the start of the line.
    public func span(of index: Int) -> Range<Int>? {
        guard syllables.indices.contains(index) else { return nil }
        let places = boundaries
        return places[index]..<places[index + 1]
    }

    /// The boundary next to a time, and only if it is close enough.
    public func boundary(nearCs time: Double, reach: Double) -> Int? {
        let near = boundaries.enumerated().map { (index: $0.offset, distance: abs(Double($0.element) - time)) }.min { $0.distance < $1.distance }
        return near.flatMap { $0.distance <= reach ? $0.index : nil }
    }

    /// Where a boundary can go. The two syllables next to it share their time, so no other one moves, and each keeps a hundredth of a
    /// second. A syllable without any time, as an imported line can have, keeps none.
    /// - Parameter totalCs: How long the line is, for the end of its last syllable.
    public func range(ofBoundary index: Int, totalCs: Int) -> ClosedRange<Int>? {
        let places = boundaries
        guard places.indices.contains(index) else { return nil }
        let first = index == 0 ? 0 : places[index - 1] + min(1, syllables[index - 1].durationCs)
        let last = index == places.count - 1 ? max(places[index], totalCs) : places[index + 1] - min(1, syllables[index].durationCs)
        return min(first, places[index])...max(last, places[index])
    }

    /// The same line with one boundary somewhere else.
    public func movingBoundary(_ index: Int, toCs time: Int, totalCs: Int) -> Self {
        guard let range = range(ofBoundary: index, totalCs: totalCs) else { return self }
        let delta = min(max(time, range.lowerBound), range.upperBound) - boundaries[index]
        guard delta != 0 else { return self }
        var copy = self
        if index == 0 { copy.leadCs += delta } else { copy.syllables[index - 1].durationCs += delta }
        if index < syllables.count { copy.syllables[index].durationCs -= delta }
        return copy
    }

    // MARK: Split

    /// Divides a syllable into two: `kimi` into `ki` and `mi`. Each gets the time of its share of the morae. Nil for one that has only
    /// a single letter or no time for two.
    public func splittingSyllable(_ index: Int) -> Self? {
        guard syllables.indices.contains(index), syllables[index].durationCs >= 2, let pieces = Self.pieces(of: syllables[index].text) else { return nil }
        let syllable = syllables[index], half = (pieces.count + 1) / 2
        let text = pieces[..<half].joined(), count = text.count
        let time = min(max(1, syllable.durationCs * half / pieces.count), syllable.durationCs - 1)
        var first = syllable, second = syllable
        (first.text, first.durationCs) = (text, time)
        (second.text, second.durationCs) = (pieces[half...].joined(), syllable.durationCs - time)
        second.furigana = nil
        // Tags go with the letters that they are in front of.
        let tags = syllable.overrides ?? []
        let before = tags.filter { $0.offset < count }, after = tags.filter { $0.offset >= count }.map { Syllable.Override(offset: $0.offset - count, tags: $0.tags) }
        (first.overrides, second.overrides) = (before.isEmpty ? nil : before, after.isEmpty ? nil : after)
        var copy = self
        copy.syllables.replaceSubrange(index...index, with: [first, second])
        return copy
    }

    /// Morae if there are some, else letters. Spaces and punctuation stay with what is before them.
    private static func pieces(of text: String) -> [String]? {
        let morae = KaraokeSyllabifier.split(text)
        if morae.count > 1, morae.joined() == text { return morae }
        var letters: [String] = [], opening = ""
        for character in text {
            if character.isLetter || character.isNumber {
                letters.append(opening + String(character))
                opening = ""
            } else if letters.isEmpty {
                opening.append(character)
            } else {
                letters[letters.count - 1].append(character)
            }
        }
        return letters.count > 1 ? letters : nil
    }

    // MARK: Merge

    /// Joins a syllable with the one after it. Nil for the last one.
    public func mergingSyllable(_ index: Int) -> Self? {
        guard syllables.indices.contains(index), syllables.indices.contains(index + 1) else { return nil }
        var first = syllables[index]
        let second = syllables[index + 1], count = first.text.count
        if first.furigana != nil || second.furigana != nil {
            // A reading stands above all letters of its syllable, so the other one needs its own letters there.
            let mark: (String) -> String = { $0.hasPrefix("!") || $0.hasPrefix("<") ? String($0.dropFirst()) : $0 }
            first.furigana = (first.furigana ?? first.text.trimmingCharacters(in: .whitespaces))
                + (second.furigana.map(mark) ?? second.text.trimmingCharacters(in: .whitespaces))
        }
        first.text += second.text
        first.durationCs += second.durationCs
        let tags = (first.overrides ?? []) + (second.overrides ?? []).map { .init(offset: $0.offset + count, tags: $0.tags) }
        first.overrides = tags.isEmpty ? nil : tags
        // A mark of `#` only means something on a syllable without letters of its own.
        if !first.text.isEmpty { first.joinsLast = nil }
        var copy = self
        copy.syllables.replaceSubrange(index...index + 1, with: [first])
        return copy
    }
}

// MARK: - Songs of a script

extension ImportedKaraokeLine {
    /// Changes the syllables of the line, for example with `CueKaraoke.movingBoundary`. Its text and times stay.
    public mutating func setSyllables(_ karaoke: CueKaraoke) {
        guard karaoke.text == text else { return }
        self.karaoke = karaoke
    }
}
