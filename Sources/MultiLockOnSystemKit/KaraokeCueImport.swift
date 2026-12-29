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
    public enum Lane: Int, CaseIterable, Comparable, Codable, Sendable {
        case romaji, japanese, primary

        public var title: String {
            switch self {
            case .romaji: "Romaji"
            case .japanese: "Japanese"
            case .primary: "Primary Text"
            }
        }

        private var storageName: String {
            switch self {
            case .romaji: "romaji"
            case .japanese: "japanese"
            case .primary: "primary"
            }
        }

        public init(from decoder: Decoder) throws {
            let single = try decoder.singleValueContainer()
            if let name = try? single.decode(String.self) {
                switch name.lowercased() {
                case "romaji": self = .romaji
                case "japanese": self = .japanese
                default: self = .primary
                }
            } else if let raw = try? single.decode(Int.self), let parsed = Self(rawValue: raw) {
                self = parsed
            } else {
                self = .primary
            }
        }

        public func encode(to encoder: Encoder) throws {
            var single = encoder.singleValueContainer()
            try single.encode(storageName)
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

        public init(
            cues: [UUID],
            startMs: Int,
            endMs: Int,
            lyric: String,
            translation: String = "",
            lane: Lane
        ) {
            self.cues = cues
            self.startMs = startMs
            self.endMs = endMs
            self.lyric = lyric
            self.translation = translation
            self.lane = lane
        }
    }

    public var section: SongSection
    /// **Opening**, **Ending** or **Karaoke**, with a number from the second one on.
    public var title: String
    public var rows: [Row]

    public init(section: SongSection, title: String, rows: [Row]) {
        self.section = section
        self.title = title
        self.rows = rows
    }

    /// Reconstructs a cue block from persisted `ZGMFXKaraokeState.cueLinks`.
    public init(links: [KaraokeCueLink], section: SongSection = .none, title: String = "Imported Cues") {
        self.section = section
        self.title = title
        self.rows = links.map(\.row)
    }

    /// Minimal persisted form of the row-to-cue links for `ZGMFXKaraokeState`.
    public var cueLinks: [KaraokeCueLink] { rows.map(KaraokeCueLink.init(row:)) }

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

/// 20n-QA5 (S-161): Persisted link between one imported lyric row and its episode cues (`ZGMFXKaraokeState.cueLinks`).
public struct KaraokeCueLink: Codable, Equatable, Sendable {
    public var cues: [UUID]
    public var startMs: Int
    public var endMs: Int
    public var lyric: String
    public var lane: KaraokeCueBlock.Lane
    /// Last imported value, distinct from edits in the translation box. Absent in older sessions.
    public var translation: String?

    public init(cues: [UUID], startMs: Int, endMs: Int, lyric: String, lane: KaraokeCueBlock.Lane) {
        self.cues = cues
        self.startMs = startMs
        self.endMs = endMs
        self.lyric = lyric
        self.lane = lane
    }

    public init(row: KaraokeCueBlock.Row) {
        self.init(cues: row.cues, startMs: row.startMs, endMs: row.endMs, lyric: row.lyric, lane: row.lane)
        translation = row.translation
    }

    public var row: KaraokeCueBlock.Row {
        KaraokeCueBlock.Row(cues: cues, startMs: startMs, endMs: endMs, lyric: lyric, translation: translation ?? "", lane: lane)
    }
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

    /// Keep the original UUID group and lane even if an edit changes the song-wide script vote.
    public static func refreshed(_ row: KaraokeCueBlock.Row, from live: [KaraokeCueLine], translations: [KaraokeCueLine]) -> KaraokeCueBlock.Row {
        var result = row
        result.cues = live.map(\.id)
        guard let start = live.map(\.startMs).min(), let end = live.map(\.endMs).max(), end > start else { return result }
        let group = Group(startMs: start, endMs: end, lines: live.map { ($0, script(of: plain($0.text))) })
        let lanes = lyrics(of: group)
        result.startMs = start
        result.endMs = end
        // A corrected Romaji line may contain enough English to stop passing the language heuristic.
        result.lyric = lanes[row.lane] ?? lanes[.primary] ?? row.lyric
        let paired = translations.filter { $0.tag.section == live.first?.tag.section && group.isWith($0) }
        result.translation = translation(of: group, pairedTranslations: paired, besides: result.lyric, lane: row.lane)
        return result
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

    /// Minimum normalized character similarity required to treat a lightly edited lyric row as the same cue row.
    public static let minimumRowMatchSimilarity: Double = 0.60

    /// Gives the lyrics the times of the lines they came from using order-preserving sequence alignment.
    /// Tolerates deleted, added, and lightly edited rows as well as repeated choruses; a deleted row never
    /// unlinks the remaining rows.
    /// - Returns: The matched cue rows keyed by lyric input index.
    public static func link(_ inputs: inout [WorkerKaraokeLyricInput], to block: KaraokeCueBlock) -> [Int: KaraokeCueBlock.Row] {
        for place in inputs.indices where inputs[place].translation == KaraokeCueBlock.noTranslation {
            inputs[place].translation = ""
        }
        let matches = matchRowIndices(lyrics: inputs.map(\.text), rows: block.rows.map(\.lyric))
        var links: [Int: KaraokeCueBlock.Row] = [:]
        for (inputIndex, rowIndex) in matches {
            let row = block.rows[rowIndex]
            inputs[inputIndex].startMs = row.startMs
            inputs[inputIndex].endMs = row.endMs
            links[inputIndex] = row
        }
        return links
    }

    /// Rebuilds the cue-block link for a saved state that has no persisted `cueLinks`, using the same
    /// order-preserving matcher across all detected song blocks in the episode.
    public static func bestMatchingBlock(forLyrics rawLyrics: String, in blocks: [KaraokeCueBlock]) -> KaraokeCueBlock? {
        let lyrics = KaraokeEngine.lyricInputs(lyrics: rawLyrics).map(\.text)
        guard !lyrics.isEmpty, !blocks.isEmpty else { return nil }
        var best: (block: KaraokeCueBlock, matched: Int, similarity: Double)?
        for block in blocks where !block.rows.isEmpty {
            let matches = matchRowIndices(lyrics: lyrics, rows: block.rows.map(\.lyric))
            guard !matches.isEmpty else { continue }
            let smaller = min(lyrics.count, block.rows.count)
            // Require at least 2 matches (or 100% for a 1-line block) and >= 40% of the smaller side
            // so unrelated pasted lyrics never link accidentally on a single shared chorus phrase.
            let minimumNeeded = smaller == 1 ? 1 : max(2, (smaller * 2 + 4) / 5)
            guard matches.count >= minimumNeeded else { continue }
            let totalSimilarity = matches.reduce(0.0) { partial, pair in
                partial + rowSimilarity(lyrics[pair.key], block.rows[pair.value].lyric)
            }
            if let current = best {
                if matches.count > current.matched || (matches.count == current.matched && totalSimilarity > current.similarity) {
                    best = (block, matches.count, totalSimilarity)
                }
            } else {
                best = (block, matches.count, totalSimilarity)
            }
        }
        return best?.block
    }

    /// Monotonic sequence alignment between lyric inputs (`0..<M`) and cue rows (`0..<N`).
    /// Maximizes: (1) number of valid matched pairs (`similarity >= minimumRowMatchSimilarity`),
    /// (2) total text similarity, (3) contiguous diagonal runs (anchoring repeated choruses to
    /// their surrounding verses), and (4) closest relative index.
    public static func matchRowIndices(lyrics: [String], rows: [String]) -> [Int: Int] {
        let m = lyrics.count, n = rows.count
        guard m > 0, n > 0 else { return [:] }

        let normLyrics = lyrics.map(normalizedMatchKey)
        let normRows = rows.map(normalizedMatchKey)

        // Precompute valid pair similarities (`-1` means below threshold and ineligible to match).
        var sims = [[Double]](repeating: [Double](repeating: -1, count: n), count: m)
        for i in 0..<m where !normLyrics[i].isEmpty {
            for j in 0..<n where !normRows[j].isEmpty {
                let sim = normalizedSimilarity(normLyrics[i], normRows[j])
                if sim >= minimumRowMatchSimilarity {
                    sims[i][j] = sim
                }
            }
        }

        // DP state:
        //   bestMatched[i][j]: best score over prefixes lyrics[0..<i], rows[0..<j] ENDING with match (i-1, j-1)
        //   best[i][j]:        best score over prefixes lyrics[0..<i], rows[0..<j] (any ending)
        //   action[i][j]:      0 = skip lyric (i-1), 1 = skip row (j-1), 2 = match (i-1, j-1) extending non-diagonal,
        //                      3 = match (i-1, j-1) extending diagonal match (i-2, j-2)
        let cols = n + 1
        var best = [Double](repeating: 0, count: (m + 1) * cols)
        var bestMatch = [Double](repeating: -.infinity, count: (m + 1) * cols)
        var action = [UInt8](repeating: 0, count: (m + 1) * cols)

        let baseMatchWeight = 10.0
        let diagonalBonus = 0.001
        let positionBonusScale = 0.0001
        let invM = Double(max(1, m))
        let invN = Double(max(1, n))

        for i in 1...m {
            let rowOffset = i * cols
            let prevRowOffset = (i - 1) * cols
            for j in 1...n {
                let idx = rowOffset + j
                // Option 0: skip lyric i-1
                var score = best[prevRowOffset + j]
                var act: UInt8 = 0
                // Option 1: skip cue row j-1
                let skipRow = best[rowOffset + j - 1]
                if skipRow > score {
                    score = skipRow
                    act = 1
                }
                // Option 2/3: match (i-1, j-1)
                let sim = sims[i - 1][j - 1]
                if sim >= 0 {
                    let posDelta = abs(Double(i - 1) / invM - Double(j - 1) / invN)
                    let gain = baseMatchWeight + sim + positionBonusScale * (1.0 - posDelta)
                    let prevAny = best[prevRowOffset + j - 1] + gain
                    let prevDiag = bestMatch[prevRowOffset + j - 1] + gain + diagonalBonus
                    let matchScore: Double
                    let matchAct: UInt8
                    if prevDiag >= prevAny {
                        matchScore = prevDiag
                        matchAct = 3
                    } else {
                        matchScore = prevAny
                        matchAct = 2
                    }
                    bestMatch[idx] = matchScore
                    if matchScore > score {
                        score = matchScore
                        act = matchAct
                    }
                }
                best[idx] = score
                action[idx] = act
            }
        }

        // Backtrack to recover strictly increasing (inputIndex -> rowIndex) pairs.
        var result: [Int: Int] = [:]
        var i = m, j = n
        var mustUseMatch = false
        while i > 0 && j > 0 {
            let idx = i * cols + j
            let act = mustUseMatch ? (bestMatch[idx] > -.infinity ? actionForMatch(i: i, j: j, cols: cols, best: best, bestMatch: bestMatch, sims: sims, invM: invM, invN: invN, baseMatchWeight: baseMatchWeight, diagonalBonus: diagonalBonus, positionBonusScale: positionBonusScale) : 0) : action[idx]
            switch act {
            case 2:
                result[i - 1] = j - 1
                i -= 1
                j -= 1
                mustUseMatch = false
            case 3:
                result[i - 1] = j - 1
                i -= 1
                j -= 1
                mustUseMatch = true
            case 1:
                j -= 1
                mustUseMatch = false
            default:
                i -= 1
                mustUseMatch = false
            }
        }
        return result
    }

    private static func actionForMatch(
        i: Int, j: Int, cols: Int, best: [Double], bestMatch: [Double], sims: [[Double]],
        invM: Double, invN: Double, baseMatchWeight: Double, diagonalBonus: Double, positionBonusScale: Double
    ) -> UInt8 {
        let prevIdx = (i - 1) * cols + (j - 1)
        let sim = sims[i - 1][j - 1]
        let posDelta = abs(Double(i - 1) / invM - Double(j - 1) / invN)
        let gain = baseMatchWeight + sim + positionBonusScale * (1.0 - posDelta)
        return bestMatch[prevIdx] + gain + diagonalBonus >= best[prevIdx] + gain ? 3 : 2
    }

    static func normalizedMatchKey(_ text: String) -> String {
        let stripped = plain(text).precomposedStringWithCompatibilityMapping.lowercased()
        var out = ""
        var needsSpace = false
        for ch in stripped {
            if ch.isLetter || ch.isNumber {
                if needsSpace, !out.isEmpty { out.append(" ") }
                out.append(ch)
                needsSpace = false
            } else if ch.isWhitespace {
                needsSpace = true
            }
        }
        return out
    }

    static func rowSimilarity(_ a: String, _ b: String) -> Double {
        normalizedSimilarity(normalizedMatchKey(a), normalizedMatchKey(b))
    }

    private static func normalizedSimilarity(_ a: String, _ b: String) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1.0 }
        let lhs = Array(a), rhs = Array(b)
        let maxLen = max(lhs.count, rhs.count)
        // Very short 1–2 char lines require an exact normalized match to avoid accidental cross-linking.
        if maxLen <= 2 { return 0 }
        let dist = levenshteinDistance(lhs, rhs)
        return max(0, 1.0 - Double(dist) / Double(maxLen))
    }

    private static func levenshteinDistance(_ a: [Character], _ b: [Character]) -> Int {
        let m = a.count, n = b.count
        if m == 0 { return n }
        if n == 0 { return m }
        var prev = Array(0...n)
        var curr = [Int](repeating: 0, count: n + 1)
        for i in 1...m {
            curr[0] = i
            let ca = a[i - 1]
            for j in 1...n {
                let cost = ca == b[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[n]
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
        let shift = (line.startMs - startMs) / 10 + line.effectiveLeadCs, room = (endMs - startMs) / 10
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
    /// Retain compatible timing and all locked timing slots. A changed reading invalidates ruby and ASR evidence.
    public mutating func replaceLyric(_ lyric: String, splitsMorae: Bool, timingLocked: Bool) {
        guard text != lyric else { return }
        let durations = syllables.filter { $0.moraCount > 0 }.map(\.durationCs)
        var parts = KaraokeSyllabifier.split(lyric, splitsMorae: splitsMorae)
        if parts.isEmpty { parts = [lyric] }
        if timingLocked, !durations.isEmpty, durations.count != parts.count {
            let units = parts
            parts = durations.indices.map { i in
                let start = i * units.count / durations.count
                let end = (i + 1) * units.count / durations.count
                return units[start..<end].joined()
            }
        }
        (text, japanese, romaji) = (lyric, lyric, lyric)
        rubySpans = []
        anchorScore = nil
        let fits = parts.count == durations.count
        // The worker gives spaces their own unsung slot and marks the next Romaji word.
        syllables = []
        var newWord = false
        for (i, part) in parts.enumerated() {
            let word = part.trimmingCharacters(in: .whitespaces)
            syllables.append(KaraokeSyllable(text: word, romaji: word, durationCs: fits ? durations[i] : 0, spaceBefore: newWord))
            newWord = part.last?.isWhitespace == true
            if newWord { syllables.append(KaraokeSyllable(text: " ", romaji: "", moraCount: 0)) }
        }
        if !fits {
            leadCs = nil
            timingSource = .estimated
            syllables = KaraokeEngine.evenlySpacedSyllables(for: self)
        }
    }

    /// Splits Romaji words word by word into morae (`kimi` -> `ki`, `mi`) while keeping English words whole
    /// (`DOOR`, `KNOCK`, `On`, `JUMP`). The time of each split word is shared across its morae.
    public var splittingRomaji: KaraokeLine {
        // A reading above kanji counts the syllables before it.
        guard rubySpans.isEmpty else { return self }
        var candidateIndices: [Int] = []
        var candidateWords: [String] = []
        for idx in syllables.indices {
            let s = syllables[idx]
            if s.rubyIndex == nil, s.moraCount > 0, s.text == s.romaji, s.text.contains(where: \.isLetter) {
                candidateIndices.append(idx)
                candidateWords.append(s.text)
            }
        }
        guard !candidateWords.isEmpty else { return self }
        let moraeByCandidate = KaraokeSyllabifier.wordMorae(in: candidateWords)
        var splitMap: [Int: [String]] = [:]
        for (offset, idx) in candidateIndices.enumerated() {
            if let parts = moraeByCandidate[offset], parts.count > 1 {
                splitMap[idx] = parts
            }
        }
        guard !splitMap.isEmpty else { return self }
        var line = self
        line.syllables = syllables.enumerated().flatMap { idx, syllable -> [KaraokeSyllable] in
            guard let parts = splitMap[idx] else { return [syllable] }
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
