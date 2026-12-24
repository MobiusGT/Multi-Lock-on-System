import Foundation

/// A tagged cue and its two independent readings. The slot comes from the episode, never from a text match.
public struct ThemeLyricCue: Equatable, Sendable {
    public let cue: SeasonThemeCue
    public let original: String
    public let romanized: String
    public let isSign: Bool

    public init(_ cue: SeasonThemeCue, original: String = "", romanized: String = "", isSign: Bool = false) {
        self.cue = cue
        self.original = original
        self.romanized = romanized
        self.isSign = isSign
    }
}

public struct ThemeLyricPlan: Equatable, Sendable {
    public var changes: [UUID: String] = [:]
    public var skipped = 0
    public var locked = 0
    public init(skipped: Int = 0) { self.skipped = skipped }
}

extension SeasonThemeTemplateEngine {
    /// S-057 selects the TV cut. Its estimated times and the order of the paste are never sufficient to replace text.
    /// When Karaoke is unavailable, only independently verified text and transcript matches are usable.
    @concurrent
    public static func lyricPlan(
        _ lyrics: ThemeLyrics, slot: ThemeSlot, assignment: ThemeAssignment, cues: [ThemeLyricCue],
        align: @Sendable (WorkerAlignKaraokePayload) async throws -> KaraokeDocument?
    ) async throws -> ThemeLyricPlan {
        guard slot.section != .none, assignment.slot == slot else { return ThemeLyricPlan() }
        let lines = cues.filter {
            !$0.isSign && $0.cue.song.section == slot.section && $0.cue.endMs > $0.cue.startMs
        }.sorted { $0.cue.startMs < $1.cue.startMs }
        guard let start = lines.first?.cue.startMs, let end = lines.map(\.cue.endMs).max() else { return ThemeLyricPlan() }

        var tracks = Track.allCases.map { Reference($0, lyrics) }.filter { !$0.lines.isEmpty }
        guard !tracks.isEmpty else { return ThemeLyricPlan(skipped: lines.count) }
        // 19e: one sheet can be the TV cut and another the full song. Sheets of one structure share a cut, as long as
        // the episode does not show them apart, and every other sheet finds its own cut.
        let sheets = LyricLinks(try readings(of: lines, in: tracks))
        var groups: [[Int]] = []
        for i in tracks.indices {
            if let g = groups.firstIndex(where: { $0.allSatisfy { sheets.isParallel(tracks[$0], tracks[i]) } }) {
                groups[g].append(i)
            } else { groups.append([i]) }
        }
        var timed: [(line: KaraokeLine, source: Reference)] = []
        for group in groups {
            let source = group.map { tracks[$0] }.max { lhs, rhs in
                lines.count { !lhs.signal($0).isEmpty } < lines.count { !rhs.signal($0).isEmpty }
            } ?? tracks[group[0]]
            var anchors: [WorkerKaraokeASRSegment] = []
            for line in lines {
                let text = source.signal(line)
                guard !text.isEmpty, anchors.last?.startMs != line.cue.startMs else { continue }
                anchors.append(.init(startMs: line.cue.startMs, endMs: line.cue.endMs, text: text))
            }
            // Without a reading in its language, a further sheet has nothing to align.
            guard groups.count == 1 || !anchors.isEmpty else { continue }
            try Task.checkCancellation()
            let cut = try await align(.init(lyrics: source.lines, asrSegments: anchors, songStartMs: start, songEndMs: end, cutMode: .tvSize))
            try Task.checkCancellation()
            let indices = Set(cut?.selectedLineIndices ?? [])
            // S-057 may fill short gaps with estimated lines. Restrict each parallel language to its selected
            // source indices when ASR supports the cut, then verify individual lines (never zip the estimates).
            if let cut, cut.sourceLineCount == source.lines.count, cut.asrAnchoredLineCount >= 2, !indices.isEmpty {
                for i in group { tracks[i].selected = indices }
            }
            timed += (cut?.lines ?? []).filter {
                indices.contains($0.sourceIndex) && ($0.anchorScore ?? 0) >= 0.9 && $0.timingSource != .estimated
                    && source.lines.indices.contains($0.sourceIndex)
            }.map { ($0, source) }
        }
        // The cuts tell repeated lines apart, so read the episode again before linking sheets of different lengths.
        var placed = try readings(of: lines, in: tracks)
        for line in lines {
            for anchor in timed where coincides(line.cue, anchor.line.startMs, anchor.line.endMs) {
                placed.append(Reading(track: anchor.source.track, index: anchor.line.sourceIndex, cue: line.cue))
            }
        }
        let links = LyricLinks(placed)

        // First establish the sung positions, including clean and locked lines. Another language may use a
        // position only when both sheets have the same structure or the episode links the two lines, and the
        // time spans cover each other.
        var evidence: [Evidence] = []
        var direct: [UUID: Match] = [:]
        for line in lines {
            try Task.checkCancellation()
            let cue = line.cue
            if let hit = bestReading(cue, tracks: tracks) {
                direct[cue.id] = hit
                if hit.reference.track != .english { evidence.append(Evidence(cue: cue, match: hit, transcript: false)) }
            }
            for ref in tracks where ref.track != .english {
                let signal = ref.track == .japanese ? line.original : line.romanized
                if let hit = ref.match(signal, minimum: 0.9) {
                    evidence.append(Evidence(cue: cue, match: hit, transcript: true))
                }
            }
            for (anchor, source) in timed where coincides(cue, anchor.startMs, anchor.endMs) {
                let hit = Match(reference: source, index: anchor.sourceIndex, score: anchor.anchorScore ?? 0)
                evidence.append(Evidence(cue: cue, match: hit, transcript: false, timed: true))
            }
        }

        let maps = Dictionary(uniqueKeysWithValues: tracks.map { ref in
            (ref.track, Dictionary(uniqueKeysWithValues: tracks.map { ($0.track, links.map(from: $0, to: ref)) }))
        })
        var plan = ThemeLyricPlan()
        var solved = Set<UUID>(), conflicted = Set<UUID>()
        func resolve(_ cue: SeasonThemeCue, _ text: String) {
            guard let replacement = preservingTags(of: cue.text, replacingWith: text) else { return }
            solved.insert(cue.id)
            if cue.text != replacement { plan.changes[cue.id] = replacement }
        }
        for line in lines {
            try Task.checkCancellation()
            let cue = line.cue
            guard cue.locks.canMutateText else { plan.locked += 1; continue }
            guard !cue.isDualSpeaker else { continue }
            let reading = direct[cue.id]
            let track = reading?.reference.track ?? Track.expected(cue)
            guard let ref = tracks.first(where: { $0.track == track }) else { continue }
            let supports = evidence.compactMap { item -> (evidence: Evidence, index: Int)? in
                guard coincides(cue, item.cue.startMs, item.cue.endMs),
                      let index = maps[track]?[item.match.reference.track]?[item.match.index],
                      ref.selected?.contains(index) ?? true else { return nil }
                return (item, index)
            }
            let positions = Set(supports.map(\.index))
            guard positions.count <= 1 else { conflicted.insert(cue.id); continue }
            if let reading {
                guard positions.first == nil || positions.first == reading.index else { continue }
                resolve(cue, reading.text)
            } else if let index = positions.first {
                // For unreadable OCR require an unambiguous transcript, or two corroborating readings.
                let score = ref.similarity(cue.text, at: index)
                let transcript = supports.contains { $0.evidence.transcript && $0.evidence.match.score >= 0.95 }
                let anchored = supports.contains { $0.evidence.timed && $0.evidence.match.score >= 0.9 }
                let paired = supports.contains { $0.evidence.cue.id != cue.id && $0.evidence.match.score >= 0.9 }
                if transcript || (paired && score >= 0.45) || (anchored && score >= 0.72) {
                    resolve(cue, ref.lines[index].text)
                }
            }
        }

        // A scan can join two adjacent lines or divide one in two. Keep the number and times of cues fixed.
        for ref in tracks {
            let lane = lines.map(\.cue).filter { Track.expected($0) == ref.track }
            func available(_ c: SeasonThemeCue) -> Bool {
                c.locks.canMutateText && !c.isDualSpeaker && !solved.contains(c.id) && direct[c.id] == nil && !conflicted.contains(c.id)
            }
            for (i, cue) in lane.enumerated() where available(cue) {
                try Task.checkCancellation()
                if let merged = ref.match(cue.text, minimum: 0.93, join: true) {
                    resolve(cue, merged.text)
                    continue
                }
                guard i + 1 < lane.count else { continue }
                let next = lane[i + 1]
                guard available(next), (0...cutToleranceMs).contains(next.startMs - cue.endMs),
                      let whole = ref.match(cue.text + " " + next.text, minimum: 0.93),
                      let halves = ref.split(whole.text, between: cue, and: next),
                      preservingTags(of: next.text, replacingWith: halves.1) != nil,
                      preservingTags(of: cue.text, replacingWith: halves.0) != nil else { continue }
                resolve(cue, halves.0)
                resolve(next, halves.1)
            }
        }
        plan.skipped = lines.count - solved.count
        return plan
    }

    private enum Track: CaseIterable {
        case japanese, romaji, english

        static func expected(_ cue: SeasonThemeCue) -> Self {
            if SubtitleQCLinter.hasJapaneseLetters(ASSTextLexer.visibleLines(cue.text).joined()) { return .japanese }
            return cue.song.isKaraoke ? .romaji : .english
        }

        func normalized(_ text: String) -> [Character] {
            guard self != .japanese else {
                // Folding diacritics would conflate voiced and unvoiced kana.
                return ASSTextLexer.visibleLines(text).joined().precomposedStringWithCanonicalMapping.filter { $0.isLetter || $0.isNumber }
            }
            guard self == .romaji else { return letters(text) }
            let plain = text.lowercased().replacing("ō", with: "ou").replacing("ū", with: "uu")
                .replacing("oo", with: "ou").replacing("wo", with: "o")
            return letters(plain)
        }
    }

    /// One line of a sheet that the episode shows or sings at the time of a cue.
    private struct Reading {
        let track: Track
        let index: Int
        let cue: SeasonThemeCue
    }

    private static func readings(of lines: [ThemeLyricCue], in tracks: [Reference]) throws -> [Reading] {
        var result: [Reading] = []
        for line in lines {
            try Task.checkCancellation()
            if let hit = bestReading(line.cue, tracks: tracks) {
                result.append(Reading(track: hit.reference.track, index: hit.index, cue: line.cue))
            }
            for ref in tracks where ref.track != .english {
                if let hit = ref.match(ref.track == .japanese ? line.original : line.romanized, minimum: 0.9) {
                    result.append(Reading(track: ref.track, index: hit.index, cue: line.cue))
                }
            }
        }
        return result
    }

    /// Which lines of two sheets are the same sung line. Only readings at the same time in the episode decide that,
    /// never equal line numbers: a TV cut and a full song number their lines differently.
    private struct LyricLinks {
        private struct Pair: Hashable {
            let from: Int
            let to: Int
        }
        private var pairs: [Track: [Track: Set<Pair>]] = [:]

        init(_ readings: [Reading]) {
            for a in readings {
                for b in readings where a.track != b.track && coincides(a.cue, b.cue.startMs, b.cue.endMs) {
                    pairs[a.track, default: [:]][b.track, default: []].insert(Pair(from: a.index, to: b.index))
                }
            }
        }

        /// Equal stanzas are parallel, unless most of the lines that the episode shows together have other numbers.
        func isParallel(_ a: Reference, _ b: Reference) -> Bool {
            guard a.stanzas == b.stanzas else { return false }
            let seen = pairs[a.track]?[b.track] ?? [], apart = seen.count { $0.from != $0.to }
            return apart < 2 || apart <= seen.count - apart
        }

        /// The number in `b` of each line of `a` that is known to be the same line.
        func map(from a: Reference, to b: Reference) -> [Int: Int] {
            if a.track == b.track || isParallel(a, b) {
                return Dictionary(uniqueKeysWithValues: a.lines.indices.map { ($0, $0) })
            }
            let seen = pairs[a.track]?[b.track] ?? []
            let from = Dictionary(grouping: seen, by: \.from), to = Dictionary(grouping: seen, by: \.to)
            let sure = seen.filter { from[$0.from]?.count == 1 && to[$0.to]?.count == 1 }.sorted { $0.from < $1.from }
            // One pair can be chance, and a crossing pair means that a reading is wrong.
            guard sure.count >= 2, zip(sure, sure.dropFirst()).allSatisfy({ $0.to < $1.to }) else { return [:] }
            var map = Dictionary(uniqueKeysWithValues: sure.map { ($0.from, $0.to) })
            for (first, last) in zip(sure, sure.dropFirst()) where last.from - first.from == last.to - first.to {
                let steps = 0...(last.from - first.from)
                // Between two sure lines, as many lines with the same breaks are the same passage.
                guard steps.allSatisfy({ a.stanza(first.from + $0, since: first.from) == b.stanza(first.to + $0, since: first.to) })
                else { continue }
                for step in steps { map[first.from + step] = first.to + step }
            }
            return map
        }
    }

    private struct Evidence {
        let cue: SeasonThemeCue
        let match: Match
        let transcript: Bool
        var timed = false
    }

    private struct Match {
        let reference: Reference
        let index: Int
        let score: Double
        var joined = false
        var text: String {
            let first = reference.lines[index].text
            return joined ? first + "\n" + reference.lines[index + 1].text : first
        }
    }

    private struct Reference {
        let track: Track
        let lines: [WorkerKaraokeLyricInput]
        let stanzas: [Int?]
        let keys: [[Character]]
        var selected: Set<Int>?

        init(_ track: Track, _ lyrics: ThemeLyrics) {
            self.track = track
            let text = switch track {
            case .japanese: lyrics.japaneseLyrics
            case .romaji: lyrics.romajiLyrics
            case .english: lyrics.englishLyrics
            }
            lines = KaraokeEngine.lyricInputs(lyrics: text)
            stanzas = lines.map(\.stanza)
            keys = lines.map { track.normalized($0.text) }
        }

        func signal(_ line: ThemeLyricCue) -> String {
            if track == .japanese && !line.original.isEmpty { return line.original }
            if track == .romaji && !line.romanized.isEmpty { return line.romanized }
            return Track.expected(line.cue) == track ? ASSTextLexer.visibleLines(line.cue.text).joined(separator: " ") : ""
        }

        func stanza(_ index: Int, since first: Int) -> Int { (stanzas[index] ?? 0) - (stanzas[first] ?? 0) }

        func similarity(_ text: String, at index: Int) -> Double {
            let key = track.normalized(text)
            guard max(key.count, keys[index].count) <= 256 else { return 0 }
            return ratio(key, keys[index])
        }

        func match(_ text: String, minimum: Double, join: Bool = false) -> Match? {
            guard !text.isEmpty else { return nil }
            let key = track.normalized(text)
            let minLength = track == .japanese ? 4 : 6
            guard (minLength...256).contains(key.count) else { return nil }
            var best: Match?, second = 0.0
            for i in lines.indices {
                if let selected, !selected.contains(i) || (join && !selected.contains(i + 1)) { continue }
                if join && (i + 1 == lines.count || stanzas[i] != stanzas[i + 1]) { continue }
                if Task.isCancelled { return nil }
                let target = join ? keys[i] + keys[i + 1] : keys[i]
                let length = max(target.count, key.count)
                guard length <= 256, Double(min(target.count, key.count)) >= (minimum - 0.08) * Double(length) else { continue }
                let score = ratio(key, target)
                if score > best?.score ?? 0 {
                    second = best?.score ?? 0
                    best = Match(reference: self, index: i, score: score, joined: join)
                } else { second = max(second, score) }
            }
            guard let best, best.score >= minimum, best.score - second >= 0.08 else { return nil }
            return best
        }

        func split(_ text: String, between first: SeasonThemeCue, and last: SeasonThemeCue) -> (String, String)? {
            let a = track.normalized(first.text), b = track.normalized(last.text)
            guard min(a.count, b.count) >= 5, text.count <= 256 else { return nil }
            var result: (String, String)?
            for i in text.indices where text[i].isWhitespace || track == .japanese {
                let left = String(text[..<i]).trimmingCharacters(in: .whitespaces)
                let right = String(text[i...]).trimmingCharacters(in: .whitespaces)
                guard ratio(a, track.normalized(left)) >= 0.85, ratio(b, track.normalized(right)) >= 0.85 else { continue }
                guard result == nil else { return nil }
                result = (left, right)
            }
            return result
        }
    }

    private static func bestReading(_ cue: SeasonThemeCue, tracks: [Reference]) -> Match? {
        let expected = Track.expected(cue)
        let hits = tracks.compactMap { ref -> Match? in
            guard ref.track == expected || (expected == .english && ref.track == .romaji) else { return nil }
            return ref.match(cue.text, minimum: ref.track == expected ? 0.82 : 0.9)
        }.sorted { $0.score > $1.score }
        if hits.count > 1 && hits[0].score - hits[1].score < 0.08 { return nil }
        return hits.first
    }

    private static func coincides(_ cue: SeasonThemeCue, _ start: Int, _ end: Int) -> Bool {
        let common = min(cue.endMs, end) - max(cue.startMs, start)
        return Double(common) >= 0.8 * Double(max(cue.endMs - cue.startMs, end - start))
    }

    /// Never accept markup from a paste or move a syllable tag across visible characters.
    private static func preservingTags(of original: String, replacingWith text: String) -> String? {
        guard !text.contains(where: { "{}\\".contains($0) }) else { return nil }
        let parts = ASSTextLexer.segments(original)
        let runs = parts.filter { $0.kind == .text }
        guard !runs.isEmpty else { return nil }
        if runs.count == 1 { return parts.map { $0.kind == .text ? text : $0.text }.joined() }
        let rows = text.split(whereSeparator: \.isNewline)
        if rows.count == 2 && runs.count == 2 && parts.contains(where: \.isLineBreak) {
            var iterator = rows.makeIterator()
            return parts.map { $0.kind == .text ? String(iterator.next() ?? "") : $0.text }.joined()
        }
        guard !parts.contains(where: { $0.kind == .escape }), runs.map(\.text).joined().count == text.count else { return nil }
        var remaining = text[...]
        return parts.map { part in
            guard part.kind == .text else { return part.text }
            defer { remaining = remaining.dropFirst(part.text.count) }
            return String(remaining.prefix(part.text.count))
        }.joined()
    }
}
