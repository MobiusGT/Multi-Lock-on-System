import Foundation

// MARK: - 18e Clean song lines for the rest of the season

/// One line of a saved opening or ending. Its times count from the first line, because every episode starts the song somewhere
/// else.
public struct SeasonThemeLine: Codable, Equatable, Hashable, Sendable {
    public var relativeStart: Int
    public var relativeEnd: Int
    /// The line as it is stored: the `enm` text, with honorifics.
    public var text: String
    public var secondaryText: String
    public var isDualSpeaker: Bool
    /// What the `eng` track hides, as the cue has it.
    public var honorificsJSON: String
    public var song: SongTag
    public var zone: ZoneKind
    public var isItalic: Bool
    public var bounds: NormalizedRect?

    public init(
        relativeStart: Int, relativeEnd: Int, text: String, secondaryText: String = "", isDualSpeaker: Bool = false,
        honorificsJSON: String = "", song: SongTag, zone: ZoneKind = .bottom, isItalic: Bool = false, bounds: NormalizedRect? = nil
    ) {
        self.relativeStart = relativeStart
        self.relativeEnd = relativeEnd
        self.text = text
        self.secondaryText = secondaryText
        self.isDualSpeaker = isDualSpeaker
        self.honorificsJSON = honorificsJSON
        self.song = song
        self.zone = zone
        self.isItalic = isItalic
        self.bounds = bounds
    }
}

/// The clean opening or ending of one episode, for every other episode with the same song.
public struct SeasonThemeTemplate: Codable, Equatable, Identifiable, Sendable {
    public var slot: ThemeSlot
    public var episodeID: UUID
    public var episodeTitle: String
    public var episodeNumber: Int?
    public var lines: [SeasonThemeLine]
    public var savedAt: Date
    /// 21m: True when saved explicitly via **Save to Songs**. Nil for automatically synced templates so
    /// legacy JSON encodes identically and automatic lyric sync never clobbers an explicitly saved song.
    public var isExplicitlySaved: Bool?

    public init(
        slot: ThemeSlot, episodeID: UUID, episodeTitle: String, episodeNumber: Int? = nil, lines: [SeasonThemeLine],
        savedAt: Date = .now, isExplicitlySaved: Bool? = nil
    ) {
        self.slot = slot
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.episodeNumber = episodeNumber
        self.lines = lines
        self.savedAt = savedAt
        self.isExplicitlySaved = isExplicitlySaved
    }

    public var id: ThemeSlot { slot }
    public var durationMs: Int { lines.map(\.relativeEnd).max() ?? 0 }
    /// `Ep 1`, or the title when the number is not known.
    public var episodeLabel: String { episodeNumber.map { "Ep \($0)" } ?? episodeTitle }
}

/// A cue as the theme tools see it.
public struct SeasonThemeCue: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var secondaryText: String
    public var isDualSpeaker: Bool
    public var honorificsJSON: String
    public var song: SongTag
    public var zone: ZoneKind
    public var isItalic: Bool
    public var bounds: NormalizedRect?
    public var locks: CueLockFlags

    public init(
        id: UUID = UUID(), startMs: Int, endMs: Int, text: String, secondaryText: String = "", isDualSpeaker: Bool = false,
        honorificsJSON: String = "", song: SongTag = SongTag(), zone: ZoneKind = .bottom, isItalic: Bool = false,
        bounds: NormalizedRect? = nil, locks: CueLockFlags = []
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.secondaryText = secondaryText
        self.isDualSpeaker = isDualSpeaker
        self.honorificsJSON = honorificsJSON
        self.song = song
        self.zone = zone
        self.isItalic = isItalic
        self.bounds = bounds
        self.locks = locks
    }

    var middle: Int { (startMs + endMs) / 2 }
}

/// Where a saved song starts in another episode, and how sure that is.
public struct SeasonThemeAnchor: Equatable, Sendable {
    public var startMs: Int
    /// 0 to 1: how well the lyrics read like the saved ones, and how many of the cuts between lines fall on the same places.
    public var confidence: Double
    /// Saved lines whose words are there.
    public var matchedLines: Int
    /// Good enough to change an episode without asking.
    public var isCertain: Bool
}

/// What putting a saved song into an episode changes.
public struct SeasonThemePlan: Equatable, Sendable {
    /// A saved line at its place in this episode. With a cue, that cue becomes the line, so its picture and transcript stay.
    public struct Line: Equatable, Sendable {
        public var cueID: UUID?
        public var line: SeasonThemeLine
        public var startMs: Int
        public var endMs: Int
    }

    public var startMs: Int
    public var endMs: Int
    public var lines: [Line] = []
    /// The rest of a lyric that the scan split into several cues.
    public var removals: [UUID] = []
    /// Locked cues inside the song. They stay, and the lines they stand for are left out.
    public var skippedLocked = 0
    /// Dialogue over the song. It stays.
    public var keptDialogue = 0

    public var isEmpty: Bool { lines.isEmpty && removals.isEmpty }
}

/// Saves the clean opening and ending of an episode and finds the same song in the others, wherever it starts there.
public enum SeasonThemeTemplateEngine: Sendable {
    /// Below this, only a person can apply a song.
    public static let certainConfidence = 0.6
    /// A pause this long between two tagged lines is not one song.
    static let longestPauseMs = 45_000
    /// Two scans of the same line start a few frames apart.
    static let toleranceMs = 600
    static let cutToleranceMs = 250

    // MARK: Save

    /// The tagged lines of one section, counted from the first one. A stray tag far from the song is left out. Nil without any.
    public static func lines(of section: SongSection, in cues: [SeasonThemeCue]) -> [SeasonThemeLine]? {
        let tagged = cues.filter { $0.song.section == section && section != .none && $0.endMs > $0.startMs && !letters($0.text).isEmpty }
            .sorted { ($0.startMs, $0.zone == .top ? 0 : 1) < ($1.startMs, $1.zone == .top ? 0 : 1) }
        var blocks: [[SeasonThemeCue]] = [], end = 0
        for cue in tagged {
            if blocks.isEmpty || cue.startMs - end > longestPauseMs { blocks.append([]) }
            blocks[blocks.count - 1].append(cue)
            end = max(end, cue.endMs)
        }
        guard let block = blocks.max(by: { $0.count < $1.count }), let start = block.first?.startMs else { return nil }
        return block.map { cue in
            SeasonThemeLine(
                relativeStart: cue.startMs - start, relativeEnd: cue.endMs - start, text: cue.text, secondaryText: cue.secondaryText,
                isDualSpeaker: cue.isDualSpeaker, honorificsJSON: cue.honorificsJSON, song: cue.song, zone: cue.zone,
                isItalic: cue.isItalic, bounds: cue.bounds
            )
        }
    }

    // MARK: Find

    /// Finds the saved song by its lyrics and the rhythm of its lines. OCR may have garbled the words or split a line in two,
    /// and the episode may open with any scene. Nil when the song is not there.
    public static func anchor(of template: SeasonThemeTemplate, in cues: [SeasonThemeCue], durationMs: Int = 0) -> SeasonThemeAnchor? {
        let lines = template.lines.map(Lyric.init).filter { $0.letters.count >= 2 }
        let scanned = cues.filter { $0.endMs > $0.startMs }.sorted { $0.startMs < $1.startMs }.map(Scan.init)
        guard !lines.isEmpty, !scanned.isEmpty else { return nil }

        // Every cue that shares letters with a line says where the song would start. Half a line still has one end in place.
        var votes: [(start: Int, line: Int)] = []
        for (index, line) in lines.enumerated() where line.letters.count >= 4 {
            for scan in scanned where scan.letters.count >= 3 && line.shares(scan) >= 0.45 {
                votes.append((scan.cue.startMs - line.start, index))
                votes.append((scan.cue.endMs - line.end, index))
            }
        }
        votes.sort { $0.start < $1.start }
        var candidates: [(start: Int, support: Int)] = [], from = 0
        for (index, vote) in votes.enumerated() {
            while vote.start - votes[from].start > toleranceMs { from += 1 }
            let window = votes[from...index]
            candidates.append((window[window.startIndex + window.count / 2].start, Set(window.map(\.line)).count))
        }
        var tried: [Int] = []
        for candidate in candidates.sorted(by: { ($0.support, -$0.start) > ($1.support, -$1.start) }) {
            guard tried.count < 8 else { break }
            if !tried.contains(where: { abs($0 - candidate.start) <= toleranceMs }) { tried.append(candidate.start) }
        }
        let found = tried.compactMap { start in
            measured(start, lines: lines, scanned: scanned, template: template, durationMs: durationMs)
        }
        return found.max { $0.confidence < $1.confidence }.flatMap { $0.confidence >= 0.25 ? $0 : nil }
    }

    /// How well the song fits when it starts there. The start then moves to where the matched lines really are.
    private static func measured(
        _ guess: Int, lines: [Lyric], scanned: [Scan], template: SeasonThemeTemplate, durationMs: Int
    ) -> SeasonThemeAnchor? {
        var words = 0.0, weights = 0.0, matched = 0, offsets: [Int] = []
        for line in lines {
            let start = guess + line.start, end = guess + line.end, weight = Double(min(line.letters.count, 40))
            let pieces = scanned.filter { scan in
                scan.cue.startMs < end + toleranceMs && scan.cue.endMs > start - toleranceMs
                    && (start - toleranceMs...end + toleranceMs).contains(scan.cue.middle) && line.shares(scan) >= 0.3
            }
            let similarity = pieces.isEmpty ? 0 : ratio(pieces.flatMap(\.letters), line.letters)
            weights += weight
            words += weight * similarity
            guard similarity >= 0.5, let first = pieces.first, let last = pieces.last else { continue }
            matched += 1
            offsets += [first.cue.startMs - start, last.cue.endMs - end].filter { abs($0) <= toleranceMs }
        }
        guard matched > 0, weights > 0 else { return nil }
        let start = max(0, guess + (offsets.isEmpty ? 0 : offsets.sorted()[offsets.count / 2]))
        guard durationMs <= 0 || start + template.durationMs <= durationMs + 2_000 else { return nil }

        let cuts = Set(scanned.flatMap { [$0.cue.startMs, $0.cue.endMs] }).sorted()
        let expected = Set(lines.flatMap { [start + $0.start, start + $0.end] })
        let rhythm = Double(expected.count { cut in cuts.contains { abs($0 - cut) <= cutToleranceMs } }) / Double(expected.count)
        let likeness = words / weights, confidence = 0.65 * likeness + 0.35 * rhythm
        // Two lines are a coincidence unless they read almost the same.
        let isEnough = matched >= 3 ? likeness >= 0.42 : matched == 2 && likeness >= 0.75
        return SeasonThemeAnchor(
            startMs: start, confidence: confidence, matchedLines: matched,
            isCertain: confidence >= certainConfidence && isEnough && matched * 2 >= lines.count
        )
    }

    // MARK: Apply

    /// Puts the saved lines where the song starts and takes out what the scan read there. Locked cues, signs and dialogue over
    /// the song stay. `isKnownWord` asks a dictionary, to tell dialogue from garbled lyrics.
    public static func plan(
        _ template: SeasonThemeTemplate, startMs: Int, cues: [SeasonThemeCue], durationMs: Int = 0, isKnownWord: (String) -> Bool
    ) -> SeasonThemePlan {
        let limit = durationMs > 0 ? durationMs : Int.max
        var plan = SeasonThemePlan(startMs: startMs, endMs: min(limit, startMs + template.durationMs))
        let lyrics = template.lines.map(Lyric.init)
        let window = (startMs - toleranceMs)...(startMs + template.durationMs + toleranceMs)

        func overlap(_ cue: SeasonThemeCue, _ line: Lyric) -> Double {
            let shared = min(cue.endMs, startMs + line.end) - max(cue.startMs, startMs + line.start)
            return Double(max(0, shared)) / Double(max(1, min(cue.endMs - cue.startMs, line.end - line.start)))
        }
        var claimed: [Int: [(cue: SeasonThemeCue, overlap: Double)]] = [:], isTaken = Set<Int>()
        for scan in cues.filter({ $0.endMs > $0.startMs && window.contains($0.middle) }).map(Scan.init) {
            let cue = scan.cue
            let fits = lyrics.indices.map { (line: $0, shared: lyrics[$0].shares(scan), overlap: overlap(cue, lyrics[$0])) }
                .filter { $0.overlap > 0 }
            // Dialogue over the song can share a few letters with a lyric.
            let isDialogue = readsAsDialogue(cue.text, isKnownWord)
            let byWords = fits.filter { $0.shared >= (isDialogue ? 0.7 : 0.35) }.max { ($0.shared, $0.overlap) < ($1.shared, $1.overlap) }
            let byPlace = fits.filter { $0.overlap >= 0.6 && lyrics[$0.line].line.zone == cue.zone }.max { $0.overlap < $1.overlap }
            guard cue.locks.permits(structural: true) else {
                plan.skippedLocked += 1
                if let line = (byWords ?? byPlace)?.line { isTaken.insert(line) }
                continue
            }
            if let fit = byWords ?? (isDialogue ? nil : byPlace) {
                claimed[fit.line, default: []].append((cue, fit.overlap))
            } else {
                plan.keptDialogue += 1
            }
        }
        for (index, line) in template.lines.enumerated() {
            let start = max(0, startMs + line.relativeStart), end = min(limit, startMs + line.relativeEnd)
            guard !isTaken.contains(index), end > start else { continue }
            let parts = (claimed[index] ?? []).sorted { ($0.overlap, -$0.cue.startMs) > ($1.overlap, -$1.cue.startMs) }
            plan.removals += parts.dropFirst().map(\.cue.id)
            if let cue = parts.first?.cue, isSame(cue, line, start, end) { continue }
            plan.lines.append(.init(cueID: parts.first?.cue.id, line: line, startMs: start, endMs: end))
        }
        return plan
    }

    private static func isSame(_ cue: SeasonThemeCue, _ line: SeasonThemeLine, _ start: Int, _ end: Int) -> Bool {
        cue.startMs == start && cue.endMs == end && cue.text == line.text && cue.secondaryText == line.secondaryText
            && cue.song == line.song && cue.zone == line.zone && cue.isItalic == line.isItalic
    }

    /// Two or more words that a dictionary knows, and few that it does not. Garbled lyrics and romaji are neither.
    private static func readsAsDialogue(_ text: String, _ isKnownWord: (String) -> Bool) -> Bool {
        let words = GlossarySpellcheckSupport.words(in: text).map(\.text)
        let known = words.count(where: isKnownWord)
        return known >= 2 && known * 3 >= words.count * 2
    }

    // MARK: 19d-3b Songs with an effect

    /// The lyrics of a song with an effect as a theme, to find the same song in another episode. Nil for a song that has only the rows
    /// of its effect, or no section of its own.
    public static func theme(of song: ImportedKaraokeBlock, episodeID: UUID, episodeTitle: String, episodeNumber: Int? = nil) -> SeasonThemeTemplate? {
        let sung = song.lines.filter { $0.endMs > $0.startMs && !letters($0.text).isEmpty }.sorted { $0.startMs < $1.startMs }
        guard let start = sung.first?.startMs else { return nil }
        // A song without a name still has to be some slot. Only its lines are looked at.
        let section = song.section == .none ? SongSection.op : song.section
        return SeasonThemeTemplate(
            slot: ThemeSlot(section, 1), episodeID: episodeID, episodeTitle: episodeTitle, episodeNumber: episodeNumber,
            lines: sung.map {
                SeasonThemeLine(relativeStart: $0.startMs - start, relativeEnd: $0.endMs - start, text: $0.text, song: SongTag(section: section))
            }
        )
    }

    /// Where a song starts for `carried`: at its first lyric line, because an effect often begins a little before that.
    public static func start(of song: ImportedKaraokeBlock) -> Int { song.lines.map(\.startMs).min() ?? song.startMs }

    /// The same song for another episode, with its lyrics, template and rows. It is a copy, so a change to one of them stays there.
    /// - Parameters:
    ///   - startMs: Where the song starts in the other episode.
    ///   - offsetMs: What someone added by ear.
    public static func carried(_ song: ImportedKaraokeBlock, toStartMs startMs: Int, offsetMs: Int = 0) -> ImportedKaraokeBlock {
        var copy = song
        copy.id = UUID()
        copy.lineChoreographyOverrides = [:]
        for index in copy.lines.indices {
            copy.lines[index].id = UUID()
            // 19i: a chorus keeps its own choreography there too.
            copy.lineChoreographyOverrides[copy.lines[index].id] = song.lineChoreographyOverrides[song.lines[index].id]
        }
        // 19j: and every vocalist keeps their lines.
        if var cast = song.cast {
            let singers = cast.assignments
            cast.assignments = Dictionary(uniqueKeysWithValues: zip(song.lines, copy.lines).compactMap { old, new in singers[old.id].map { (new.id, $0) } })
            copy.cast = cast
        }
        copy.needsReapply = song.needsReapply
        copy.shift(byMs: startMs + offsetMs - start(of: song))
        return copy
    }

    // MARK: Letters

    private struct Lyric {
        let line: SeasonThemeLine
        let letters: [Character]
        let pairs: Set<String>
        var start: Int { line.relativeStart }
        var end: Int { line.relativeEnd }

        init(_ line: SeasonThemeLine) {
            self.line = line
            letters = SeasonThemeTemplateEngine.letters(line.text)
            pairs = SeasonThemeTemplateEngine.pairs(letters)
        }

        /// How much of the shorter text is in the longer one. Half a lyric is all in the whole one.
        func shares(_ scan: Scan) -> Double {
            guard !pairs.isEmpty, !scan.pairs.isEmpty else { return letters == scan.letters && !letters.isEmpty ? 1 : 0 }
            return Double(pairs.intersection(scan.pairs).count) / Double(min(pairs.count, scan.pairs.count))
        }
    }

    private struct Scan {
        let cue: SeasonThemeCue
        let letters: [Character]
        let pairs: Set<String>

        init(_ cue: SeasonThemeCue) {
            self.cue = cue
            letters = SeasonThemeTemplateEngine.letters(cue.text)
            pairs = SeasonThemeTemplateEngine.pairs(letters)
        }
    }

    /// The letters of a line without tags, case, accents and spaces. Characters that OCR mixes up count as one.
    static func letters(_ text: String) -> [Character] {
        let plain = ASSTextLexer.segments(text).filter { $0.kind == .text }.map(\.text).joined(separator: " ")
        return plain.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).compactMap { character in
            switch character {
            case "0": "o"
            case "1", "|", "l", "!": "i"
            case "5": "s"
            case "8": "b"
            default: character.isLetter || character.isNumber ? character : nil
            }
        }
    }

    private static func pairs(_ letters: [Character]) -> Set<String> {
        Set(zip(letters, letters.dropFirst()).map { String([$0, $1]) })
    }

    static func ratio(_ lhs: [Character], _ rhs: [Character]) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        return 1 - Double(GlossarySpellcheckSupport.editDistance(lhs, rhs)) / Double(max(lhs.count, rhs.count))
    }
}
