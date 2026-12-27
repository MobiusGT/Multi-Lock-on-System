import Foundation

// MARK: - 20n-QA2 The songs of an episode as lyrics

/// A subtitle line, with what Stage 1.5 heard in its place.
public struct KaraokeCueLine: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var startMs: Int
    public var endMs: Int
    public var text: String
    /// The second line of a bilingual subtitle.
    public var secondary: String
    /// Stage 1.5 in the spoken language, in Romaji and in English.
    public var heard: String
    public var heardRomaji: String
    public var heardEnglish: String
    public var tag: SongTag
    /// Its syllables are timed already.
    public var isTimed: Bool

    public init(
        id: UUID = UUID(), startMs: Int, endMs: Int, text: String, secondary: String = "", heard: String = "", heardRomaji: String = "", heardEnglish: String = "",
        tag: SongTag = SongTag(), isTimed: Bool = false
    ) {
        (self.id, self.startMs, self.endMs, self.text, self.secondary) = (id, startMs, endMs, text, secondary)
        (self.heard, self.heardRomaji, self.heardEnglish, self.tag, self.isTimed) = (heard, heardRomaji, heardEnglish, tag, isTimed)
    }

    /// Strictly tagged as both OP/ED and Karaoke (`Opening Karaoke` or `Ending Karaoke`).
    public var isOPEDKaraoke: Bool { tag.section != .none && tag.isKaraoke }
    /// Tagged as an OP/ED translation line (not Karaoke); paired separately as English translation.
    public var isOPEDTranslation: Bool { tag.section != .none && !tag.isKaraoke }
    /// Importable sung karaoke lyric cue (strictly both OP/ED and Karaoke).
    public var isSung: Bool { isOPEDKaraoke }
}

/// The lines of one song: what is sung, what it means, and when.
public struct KaraokeCueBlock: Identifiable, Equatable, Sendable {
    /// Where the lyrics come from. Romaji from OP/ED + Karaoke cues comes first, never Stage 1.5 STT.
    public enum Lane: Int, CaseIterable, Comparable, Sendable {
        case romaji, japanese, primary

        public var title: String {
            switch self {
            case .romaji: "Romaji"
            case .japanese: "Japanese"
            case .primary: "Primary Text"
            }
        }

        public static func < (left: Self, right: Self) -> Bool { left.rawValue < right.rawValue }
    }

    public struct Row: Equatable, Sendable {
        /// The subtitle lines that show the lyrics. They get the syllables.
        public var cues: [UUID]
        public var startMs: Int
        public var endMs: Int
        public var lyric: String
        /// Empty without one.
        public var translation: String
        public var lane: Lane
    }

    public var section: SongSection
    /// **Opening**, **Ending** or **Karaoke**, with a number from the second one on.
    public var title: String
    public var rows: [Row]

    public var id: String { "\(title)-\(startMs)" }
    public var startMs: Int { rows.map(\.startMs).min() ?? 0 }
    public var endMs: Int { rows.map(\.endMs).max() ?? 0 }
    /// What most rows are in.
    public var lane: Lane { Lane.allCases.max { left, right in rows.count { $0.lane == left } < rows.count { $0.lane == right } } ?? .primary }
    public var translatedCount: Int { rows.count { !$0.translation.isEmpty } }

    /// A row that has no translation keeps its place with this.
    public static let noTranslation = "–"
    /// A pause as long as this starts a new verse.
    static let verseGapMs = 5_000

    /// For the lyrics box. An empty row is between two verses.
    public var lyrics: String {
        var text = "", last: Row?
        for row in rows {
            if let last { text += row.startMs - last.endMs >= Self.verseGapMs ? "\n\n" : "\n" }
            text += row.lyric
            last = row
        }
        return text
    }

    /// For the translation box, a row for each lyric. Empty when nothing is translated.
    public var translations: String { translatedCount == 0 ? "" : rows.map { $0.translation.isEmpty ? Self.noTranslation : $0.translation }.joined(separator: "\n") }
}

// MARK: - Finding the songs

public enum KaraokeCueImport {
    /// Two lines of a song with more than this between them are parts of two songs, when someone talks in between.
    static let dialogueGapMs = 10_000
    /// The same without dialogue, for an instrumental part.
    static let instrumentalGapMs = 45_000

    /// The songs of an episode in the order of the video, strictly from cues tagged BOTH OP/ED and Karaoke.
    /// Paired OP/ED translation lines in the same section are attached separately as translations.
    public static func blocks(in lines: [KaraokeCueLine], spans: [(section: SongSection, range: ClosedRange<Int>)] = []) -> [KaraokeCueBlock] {
        let valid = lines
            .filter { $0.endMs > $0.startMs && !plain($0.text).isEmpty }
            .sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
        let pairedTranslations = valid.filter(\.isOPEDTranslation)

        var songs: [[KaraokeCueLine]] = [], end = 0, section = SongSection.none, hasDialogue = false
        for line in valid {
            if line.isOPEDTranslation { continue }
            guard line.isOPEDKaraoke else {
                hasDialogue = true
                continue
            }
            let gap = line.startMs - end, isOther = section != .none && line.tag.section != section
            if songs.isEmpty || isOther || gap > (hasDialogue ? dialogueGapMs : instrumentalGapMs) {
                songs.append([])
                (end, section) = (line.endMs, line.tag.section)
            }
            songs[songs.count - 1].append(line)
            end = max(end, line.endMs)
            hasDialogue = false
        }
        var counts: [String: Int] = [:]
        return songs.compactMap { song in
            guard let blockSection = song.lazy.map(\.tag.section).first(where: { $0 != .none }) else { return nil }
            let sectionTranslations = pairedTranslations.filter { $0.tag.section == blockSection }
            let rows = rows(of: song, pairedTranslations: sectionTranslations)
            guard !rows.isEmpty else { return nil }
            let name = switch blockSection {
            case .op: "Opening"
            case .ed: "Ending"
            case .none: "Karaoke"
            }
            counts[name, default: 0] += 1
            return KaraokeCueBlock(section: blockSection, title: counts[name] == 1 ? name : "\(name) \(counts[name] ?? 1)", rows: rows)
        }
    }

    // MARK: Rows

    private enum Script { case romaji, japanese, other }

    /// Lines that are on screen together, such as Romaji and Japanese lyrics of the same moment.
    private struct Group {
        var startMs: Int
        var endMs: Int
        var lines: [(line: KaraokeCueLine, script: Script)]

        func has(_ script: Script) -> Bool { lines.contains { $0.script == script } }

        func isWith(_ line: KaraokeCueLine) -> Bool {
            let shared = min(endMs, line.endMs) - max(startMs, line.startMs)
            return shared * 10 >= min(endMs - startMs, line.endMs - line.startMs) * 6
        }
    }

    private static func rows(of song: [KaraokeCueLine], pairedTranslations: [KaraokeCueLine]) -> [KaraokeCueBlock.Row] {
        var groups: [Group] = []
        for line in song {
            let script = script(of: plain(line.text), isTranslation: false)
            if let place = groups.indices.suffix(4).last(where: { groups[$0].isWith(line) && !groups[$0].has(script) }) {
                groups[place].lines.append((line, script))
                (groups[place].startMs, groups[place].endMs) = (min(groups[place].startMs, line.startMs), max(groups[place].endMs, line.endMs))
            } else {
                groups.append(Group(startMs: line.startMs, endMs: line.endMs, lines: [(line, script)]))
            }
        }
        // One lane for the whole song, preferring tagged Romaji first and never substituting Stage 1.5 STT.
        let found = groups.map(lyrics), best = [KaraokeCueBlock.Lane.romaji, .japanese].first { lane in found.count { $0[lane] != nil } * 2 >= groups.count }
        return zip(groups, found).compactMap { group, lyrics in
            let lanes = ([best].compactMap(\.self) + KaraokeCueBlock.Lane.allCases)
            guard let lane = lanes.first(where: { lyrics[$0] != nil }), let lyric = lyrics[lane] else { return nil }
            let matchedTranslations = pairedTranslations.filter { group.isWith($0) }
            return KaraokeCueBlock.Row(
                cues: group.lines.map(\.line.id),
                startMs: group.lines.map(\.line.startMs).min() ?? group.startMs,
                endMs: group.lines.map(\.line.endMs).max() ?? group.endMs,
                lyric: lyric,
                translation: translation(of: group, pairedTranslations: matchedTranslations, besides: lyric, lane: lane),
                lane: lane
            )
        }
    }

    /// What a group has in each lane strictly from the OP/ED + Karaoke cues' own text (never Stage 1.5 STT).
    private static func lyrics(of group: Group) -> [KaraokeCueBlock.Lane: String] {
        func first(_ script: Script, _ texts: [(KaraokeCueLine) -> String]) -> String? {
            for text in texts {
                if let found = group.lines.lazy.map({ plain(text($0.line)) }).first(where: { !$0.isEmpty && self.script(of: $0) == script }) { return found }
            }
            return nil
        }
        var lanes: [KaraokeCueBlock.Lane: String] = [:]
        lanes[.romaji] = first(.romaji, [\.text, \.secondary])
        lanes[.japanese] = first(.japanese, [\.text, \.secondary])
        lanes[.primary] = group.lines.lazy.map { plain($0.line.text) }.first { !$0.isEmpty }
        return lanes
    }

    private static func translation(
        of group: Group,
        pairedTranslations: [KaraokeCueLine],
        besides lyric: String,
        lane: KaraokeCueBlock.Lane
    ) -> String {
        let paired = pairedTranslations.map(\.text)
        let secondary = group.lines.map(\.line.secondary)
        let heard = group.lines.map(\.line.heardEnglish)
        return (paired + secondary + heard).lazy.map(plain).first { !$0.isEmpty && $0 != lyric && script(of: $0) == .other } ?? ""
    }

    // MARK: Text

    /// One row without tags.
    static func plain(_ text: String) -> String {
        text.replacing(/\{[^}]*\}/, with: "").replacing("\\N", with: " ").replacing("\\n", with: " ").replacing("\\h", with: " ").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func script(of text: String, isTranslation: Bool = false) -> Script {
        if text.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value) || (0xFF66...0xFF9F).contains($0.value) }) { return .japanese }
        return !isTranslation && isRomaji(text) ? .romaji : .other
    }

    /// Whether a line can be sung aloud as Japanese. `You are here to see me` nearly can, so its words count against it.
    public static func isRomaji(_ text: String) -> Bool {
        let words = text.lowercased().split { !($0.isLetter || $0 == "'" || $0 == "’") }.map(String.init).filter { $0.contains(where: \.isLetter) }
        guard !words.isEmpty else { return false }
        let sung = words.count { KaraokeSyllabifier.morae(of: $0) != nil }
        return sung * 5 >= words.count * 4 && words.count(where: englishWords.contains) * 2 < words.count
    }

    /// Short words of English that read as Romaji or are in nearly every line.
    private static let englishWords: Set<String> = [
        "a", "i", "am", "an", "and", "are", "be", "can", "do", "for", "go", "he", "her", "here", "him", "i'm", "in", "is", "it", "me", "my", "no", "of", "on", "one", "so",
        "see", "she", "the", "they", "time", "to", "too", "we", "you", "your", "make", "take", "home", "same", "name", "some", "come", "hope", "note", "sure", "more",
    ]

    // MARK: Times

    /// Gives the lyrics the times of the lines they came from. Rows that someone added in between have none, so they are placed by what is sung.
    /// - Returns: The rows by the place of their lyric.
    public static func link(_ inputs: inout [WorkerKaraokeLyricInput], to block: KaraokeCueBlock) -> [Int: KaraokeCueBlock.Row] {
        var links: [Int: KaraokeCueBlock.Row] = [:], next = 0
        for place in inputs.indices {
            if inputs[place].translation == KaraokeCueBlock.noTranslation { inputs[place].translation = "" }
            // A corrected lyric stays in its place as long as no row was added or removed.
            let row = inputs.count == block.rows.count ? place : block.rows[next...].firstIndex { $0.lyric == inputs[place].text }
            guard let row else { continue }
            (inputs[place].startMs, inputs[place].endMs) = (block.rows[row].startMs, block.rows[row].endMs)
            links[place] = block.rows[row]
            next = row + 1
        }
        return links
    }

    /// The same lengths for another number of syllables, such as those of Romaji for the kanji of the line. Their sum stays.
    public static func durations(_ durations: [Int], over count: Int) -> [Int] {
        guard count > 0, !durations.isEmpty else { return [] }
        guard count != durations.count else { return durations }
        let edges = durations.reduce(into: [0]) { $0.append(($0.last ?? 0) + $1) }
        func time(_ part: Int) -> Int {
            let place = Double(part * durations.count) / Double(count), whole = min(Int(place), durations.count - 1)
            return edges[whole] + Int((Double(durations[whole]) * (place - Double(whole))).rounded())
        }
        return (0..<count).map { time($0 + 1) - time($0) }
    }

    /// The syllables of a subtitle line, timed as the line of the Karaoke page is. Nil for a line without any, or one that was moved away.
    public static func karaoke(
        for text: String,
        startMs: Int,
        endMs: Int,
        from line: KaraokeLine,
        tagStyle: KaraokeTagStyle,
        style: KaraokeStyle,
        splitsMorae: Bool = true
    ) -> CueKaraoke? {
        let parts = KaraokeSyllabifier.split(text, splitsMorae: splitsMorae), sung = line.syllables.filter { !$0.attaches }.map(\.durationCs)
        guard !parts.isEmpty, sung.reduce(0, +) > 0, line.startMs < endMs, line.endMs > startMs else { return nil }
        let shift = (line.startMs - startMs) / 10, room = (endMs - startMs) / 10
        // The words never start before their line and never end after it.
        func fit(_ time: Int) -> Int { min(max(time, 0), room) }
        var time = shift, last = fit(shift)
        let lead = last
        let syllables = zip(parts, durations(sung, over: parts.count)).map { part, duration in
            time += duration
            defer { last = fit(time) }
            return CueKaraoke.Syllable(text: part, durationCs: fit(time) - last)
        }
        return CueKaraoke(leadCs: lead, syllables: syllables, tagStyle: tagStyle, style: style)
    }
}

extension KaraokeLine {
    /// Every word of a Romaji lyric in its syllables: `kimi` as `ki` and `mi`. The time of the word is shared between them.
    public var splittingRomaji: KaraokeLine {
        // A reading above kanji counts the syllables before it.
        guard rubySpans.isEmpty else { return self }
        var line = self
        line.syllables = syllables.flatMap { syllable -> [KaraokeSyllable] in
            guard syllable.rubyIndex == nil, syllable.text == syllable.romaji, let parts = KaraokeSyllabifier.morae(of: syllable.text), parts.count > 1 else { return [syllable] }
            return parts.indices.map { place in
                var part = syllable
                (part.text, part.romaji, part.moraCount) = (parts[place], parts[place], 1)
                part.durationCs = syllable.durationCs * (place + 1) / parts.count - syllable.durationCs * place / parts.count
                if place > 0 { part.spaceBefore = false }
                return part
            }
        }
        return line
    }
}
