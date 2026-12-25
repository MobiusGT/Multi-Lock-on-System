import Foundation

// MARK: - 19i Lines of karaoke that change without losing their timing

extension CueKaraoke {
    /// Both parts of a line that is cut in front of a syllable. Every syllable keeps its duration to the hundredth of a second, and the
    /// second line starts exactly when its first syllable is sung. Nil at an end, or when one of the parts would have no letters.
    /// - Returns: `offsetMs` is where the second line starts, from the start of the first one.
    public func split(beforeSyllable index: Int) -> (first: CueKaraoke, second: CueKaraoke, offsetMs: Int)? {
        guard index > 0, index < syllables.count else { return nil }
        let offset = boundaries[index] * 10
        var first = self, second = self
        first.syllables = Array(syllables[..<index])
        (second.syllables, second.leadCs) = (Array(syllables[index...]), 0)
        second.sound = sound?.from(offset)
        // Nothing before it is left to be sung on.
        second.syllables[0].joinsLast = nil
        // The space at the cut belongs to neither line.
        while let last = first.syllables.lastIndex(where: { !$0.text.isEmpty }), first.syllables[last].text.last?.isWhitespace == true { first.syllables[last].text.removeLast() }
        while let next = second.syllables.firstIndex(where: { !$0.text.isEmpty }), second.syllables[next].text.first?.isWhitespace == true {
            second.syllables[next].text.removeFirst()
            second.syllables[next].overrides = second.syllables[next].overrides?.map { .init(offset: max(0, $0.offset - 1), tags: $0.tags) }
        }
        guard !first.text.isEmpty, !second.text.isEmpty else { return nil }
        // Times in tags count from the start of their line. A fade belongs to the end that it is at.
        let later: (Double) -> Double = { $0 - Double(offset) }
        first.changeTags { KaraokeTagTimes.mapped($0, time: { $0 }, fade: { start, _ in (start, 0) }) }
        second.changeTags { KaraokeTagTimes.mapped($0, time: later, fade: { _, end in (0, end) }) }
        return (first, second, offset)
    }

    /// One line out of two. The pause between them is a syllable without letters, so every other one stays at its moment. Nil when the
    /// other line starts before the last syllable of this one ends.
    /// - Parameters:
    ///   - offsetMs: Where the other line starts, from the start of this one.
    ///   - separator: What is between both texts.
    public func merged(with next: CueKaraoke, offsetMs: Int, separator: String = " ") -> CueKaraoke? {
        let pause = Int((Double(offsetMs) / 10).rounded()) + next.leadCs - durationCs
        guard !syllables.isEmpty, !next.syllables.isEmpty, pause >= 0 else { return nil }
        var merged = self, other = next
        other.changeTags { KaraokeTagTimes.mapped($0, time: { $0 + Double(offsetMs) }, fade: { ($0, $1) }) }
        if let last = merged.syllables.lastIndex(where: { !$0.text.isEmpty }) { merged.syllables[last].text += separator }
        if pause > 0 { merged.syllables.append(Syllable(text: "", durationCs: pause)) }
        if let sound, let second = next.sound { merged.sound = sound.joined(with: second.from(-offsetMs)) }
        merged.syllables += other.syllables.map { syllable in
            var syllable = syllable
            let tag = syllable.tagStyle ?? next.tagStyle
            syllable.tagStyle = tag == tagStyle ? nil : tag
            return syllable
        }
        return merged
    }

    /// Every tag of the line that is no `\k`.
    mutating func changeTags(_ change: (String) -> String) {
        leadTags = leadTags.map(change)
        for index in syllables.indices { syllables[index].overrides = syllables[index].overrides?.map { .init(offset: $0.offset, tags: change($0.tags)) } }
    }
}

// MARK: - Breath before a line

/// Starts lines of karaoke a little earlier, so they have time to come in before the first syllable is sung. That one stays where it is.
public enum KaraokeLeadInNormalizer {
    public static let usualLeadMs = 350
    public static let leadRange = 100...1_000

    /// A line on screen.
    public struct Line: Sendable {
        public var startMs: Int
        public var endMs: Int
        /// Nil for a line without syllables, or one that must stay. Others still have to wait for it.
        public var karaoke: CueKaraoke?
        /// Only lines of the same one share the space.
        public var zone: Int

        public init(startMs: Int, endMs: Int, karaoke: CueKaraoke?, zone: Int = 0) { (self.startMs, self.endMs, self.karaoke, self.zone) = (startMs, endMs, karaoke, zone) }
    }

    /// The new start and syllables of the lines that change, by their place.
    public static func plan(_ lines: [Line], leadMs: Int = usualLeadMs) -> [Int: (startMs: Int, karaoke: CueKaraoke)] {
        let wanted = min(max(leadMs, leadRange.lowerBound), leadRange.upperBound)
        var plan: [Int: (startMs: Int, karaoke: CueKaraoke)] = [:]
        for (place, line) in lines.enumerated() {
            guard let karaoke = line.karaoke, !karaoke.syllables.isEmpty else { continue }
            var free = line.startMs
            for other in lines.indices where other != place && lines[other].zone == line.zone && lines[other].startMs < line.startMs {
                // A line of the same moment, such as a translation, is no neighbor.
                let own = KaraokeLinePlace.Span(startMs: line.startMs, endMs: line.endMs), last = KaraokeLinePlace.Span(startMs: lines[other].startMs, endMs: lines[other].endMs)
                if !KaraokeLinePlace.isPaired(own, last) { free = min(free, max(0, line.startMs - lines[other].endMs - KaraokeLineChoreography.clearanceMs)) }
            }
            let earlier = min(wanted - karaoke.pauseBeforeMs, free) / 10 * 10
            if earlier > 0 { plan[place] = (line.startMs - earlier, karaoke.moved(startByMs: -earlier)) }
        }
        return plan
    }
}

extension CueKaraoke {
    /// Until the first letter is sung: the lead of the line, and syllables without letters.
    public var pauseBeforeMs: Int { (leadCs + syllables.prefix { $0.text.isEmpty }.reduce(0) { $0 + $1.durationCs }) * 10 }
}

// MARK: - Another frame rate

/// Lines for a video that runs faster or slower: all times are multiplied by the same number. Each is rounded on its own and never
/// added up, so a song does not drift.
public struct KaraokeResync: Equatable, Hashable, Sendable {
    public static let ratioRange = 0.5...2.0

    /// How much longer everything takes.
    public let ratio: Double
    /// What stays where it is, in milliseconds.
    public var anchorMs = 0

    public init?(ratio: Double, anchorMs: Int = 0) {
        guard ratio.isFinite, Self.ratioRange.contains(ratio) else { return nil }
        (self.ratio, self.anchorMs) = (ratio, anchorMs)
    }

    /// From the frame rate that the lines were timed for to the one of the video.
    public init?(fromFPS: Double, toFPS: Double, anchorMs: Int = 0) {
        guard fromFPS.isFinite, toFPS.isFinite, fromFPS > 0, toFPS > 0 else { return nil }
        self.init(ratio: fromFPS / toFPS, anchorMs: anchorMs)
    }

    public static let filmFPS = 24_000.0 / 1_001
    /// Lines of a PAL release, for a video at 23.976 frames a second.
    public static let palToFilm = Self(checked: 25 / filmFPS)
    public static let filmToPAL = Self(checked: filmFPS / 25)

    private init(checked ratio: Double) { self.ratio = ratio }

    private func scaled(_ ms: Double) -> Double { Double(anchorMs) + (ms - Double(anchorMs)) * ratio }

    public func time(_ ms: Int) -> Int { min(max(0, Int(scaled(Double(ms)).rounded())), SubtitleTime.limit) }

    /// The syllables of a line that starts at a time of the old video. Each of them starts at its moment of the new one.
    public func karaoke(_ karaoke: CueKaraoke, startMs: Int) -> CueKaraoke {
        let start = time(startMs), places = karaoke.boundaries.map { Int((place(Double($0 * 10), from: startMs, to: start) / 10).rounded()) }
        var copy = karaoke
        copy.leadCs = max(0, places[0])
        for index in copy.syllables.indices { copy.syllables[index].durationCs = max(0, places[index + 1] - places[index]) }
        copy.changeTags { tags($0, startMs: startMs, newStartMs: start) }
        return copy
    }

    /// A moment of a line, from its start.
    private func place(_ ms: Double, from startMs: Int, to newStartMs: Int) -> Double { scaled(Double(startMs) + ms) - Double(newStartMs) }

    fileprivate func tags(_ text: String, startMs: Int, newStartMs: Int) -> String {
        KaraokeTagTimes.mapped(text, time: { place($0, from: startMs, to: newStartMs) }, fade: { ($0 * ratio, $1 * ratio) })
    }

    /// 19k: the beats at the speed of the new video.
    func grid(_ grid: KaraokeBeatGrid) -> KaraokeBeatGrid {
        KaraokeBeatGrid(bpm: grid.bpm / ratio, offsetMs: scaled(grid.offsetMs), subdivision: grid.subdivision)
    }

    /// A row of a script with all times in it. A script counts in hundredths of a second.
    func event(_ event: KaraokeScriptEvent) -> KaraokeScriptEvent {
        var copy = event
        (copy.startMs, copy.endMs) = ((time(event.startMs) + 5) / 10 * 10, (time(event.endMs) + 5) / 10 * 10)
        copy.text = tags(event.text, startMs: event.startMs, newStartMs: copy.startMs)
        return copy
    }
}

extension ImportedKaraokeBlock {
    /// Moves everything of the song: its lyrics with their syllables, and the rows of its effect with what moves in them.
    public mutating func resync(_ resync: KaraokeResync) {
        let isStale = needsReapply
        lines = lines.map { line in
            var line = line
            line.event = resync.event(line.event)
            return line
        }
        effects = effects.map(resync.event)
        if var waiting = resting {
            waiting.effects = waiting.effects.map(resync.event)
            resting = waiting
        }
        beatGrid = beatGrid.map(resync.grid)
        // The rows changed with the lyrics, so they still belong together.
        needsReapply = isStale
    }

    /// Starts the lyrics a little earlier where there is time for it. The effect has to be applied again after that.
    /// - Returns: How many lines changed.
    @discardableResult
    public mutating func normalizeLeadIns(leadMs: Int = KaraokeLeadInNormalizer.usualLeadMs, except locked: Set<UUID> = []) -> Int {
        // Lines of another style have a place of their own in a script.
        let names = Array(Set(lines.map(\.event.style))).sorted()
        let plan = KaraokeLeadInNormalizer.plan(lines.map { line in
            .init(startMs: line.startMs, endMs: line.endMs, karaoke: line.isTimed && !locked.contains(line.id) ? line.karaoke : nil, zone: names.firstIndex(of: line.event.style) ?? 0)
        }, leadMs: leadMs)
        for (index, change) in plan { lines[index].setTimes(startMs: change.startMs, endMs: lines[index].endMs) }
        return plan.count
    }
}

// MARK: - Times in tags

/// Changes the times in the tags of a line: `\t(100,250,…)`, `\move(…,0,300)`, `\fad(200,150)`, `\fade(…)` and `\k20`. Everything
/// else is written as it was.
enum KaraokeTagTimes {
    /// - Parameters:
    ///   - time: From a moment of the line to its new one, in milliseconds.
    ///   - fade: The new lengths of `\fad`, in and out.
    static func mapped(_ text: String, time: (Double) -> Double, fade: (Double, Double) -> (Double, Double)) -> String {
        guard text.contains("\\") else { return text }
        var result = "", place = text.startIndex, sungCs = 0.0
        func number(_ text: Substring) -> Double? { Double(text.trimmingCharacters(in: .whitespaces)) }
        func whole(_ value: Double) -> String { ASSNumber.format(max(0, value.rounded()), maxFractionDigits: 0) }
        while let slash = text[place...].firstIndex(of: "\\") {
            result += text[place..<slash]
            let name = text[text.index(after: slash)...].prefix { $0.isLetter && $0.isASCII }, after = name.endIndex
            place = after
            result += "\\\(name)"
            if ["k", "K", "kf", "ko"].contains(name) {
                // Each syllable from its place in the line, so what was rounded is never added up.
                let digits = text[after...].prefix(while: \.isNumber)
                guard let cs = Double(digits) else { continue }
                result += whole(((time((sungCs + cs) * 10)) / 10).rounded() - (time(sungCs * 10) / 10).rounded())
                (sungCs, place) = (sungCs + cs, digits.endIndex)
                continue
            }
            guard ["t", "move", "fad", "fade"].contains(name), after < text.endIndex, text[after] == "(", let end = closing(text, after) else { continue }
            var values = parts(text[text.index(after: after)..<end])
            func change(_ places: Range<Int>) { for place in places { if let value = number(values[place]) { values[place] = Substring(whole(time(value))) } } }
            switch (name, values.count) {
            // `\t(style)` and `\t(accel,style)` have no times. In `\t(t1,t2,style)` the style comes last, with all of its commas.
            case ("t", 3...) where number(values[0]) != nil && number(values[1]) != nil: change(0..<2)
            case ("move", 6): change(4..<6)
            case ("fade", 7): change(3..<7)
            case ("fad", 2), ("fade", 2):
                if let first = number(values[0]), let last = number(values[1]) {
                    let new = fade(first, last)
                    values = [Substring(whole(new.0)), Substring(whole(new.1))]
                }
            default: break
            }
            result += "(" + values.joined(separator: ",") + ")"
            place = text.index(after: end)
        }
        return result + text[place...]
    }

    /// The end of a parenthesis, also with others inside.
    private static func closing(_ text: String, _ open: String.Index) -> String.Index? {
        var depth = 0
        for place in text[open...].indices {
            switch text[place] {
            case "(": depth += 1
            case ")":
                depth -= 1
                if depth == 0 { return place }
            case "}": return nil
            default: break
            }
        }
        return nil
    }

    /// Divided at the commas that are in no other parenthesis.
    private static func parts(_ text: Substring) -> [Substring] {
        var parts: [Substring] = [], start = text.startIndex, depth = 0
        for place in text.indices {
            if text[place] == "(" { depth += 1 } else if text[place] == ")" { depth -= 1 } else if text[place] == ",", depth == 0 {
                parts.append(text[start..<place])
                start = text.index(after: place)
            }
        }
        return parts + [text[start...]]
    }
}
