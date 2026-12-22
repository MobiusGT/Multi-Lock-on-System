import Foundation

// MARK: - 17d Season OP / ED marks

/// One subtitle line inside a marked OP or ED, timed from the start of the song.
public struct SeasonSongLine: Codable, Equatable, Hashable, Sendable {
    public var offsetMs: Int
    public var durationMs: Int
    public var text: String

    public init(offsetMs: Int, durationMs: Int, text: String) {
        self.offsetMs = max(0, offsetMs)
        self.durationMs = max(0, durationMs)
        self.text = text
    }
}

/// An OP or ED that a person marked in one episode, saved with its Show Preset for the rest of the season.
public struct SeasonSongMark: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var kind: OPEDKind
    public var episodeID: UUID
    public var episodeTitle: String
    public private(set) var startMs: Int
    public private(set) var endMs: Int
    public var lines: [SeasonSongLine]
    public var savedAt: Date

    public var durationMs: Int { endMs - startMs }

    /// Nil unless the range ends after it starts.
    public init?(
        id: UUID = UUID(), kind: OPEDKind, episodeID: UUID, episodeTitle: String,
        startMs: Int, endMs: Int, lines: [SeasonSongLine] = [], savedAt: Date = .now
    ) {
        guard startMs >= 0, endMs > startMs else { return nil }
        self.id = id
        self.kind = kind
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.startMs = startMs
        self.endMs = endMs
        self.lines = lines
        self.savedAt = savedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(OPEDKind.self, forKey: .kind)
        episodeID = try c.decode(UUID.self, forKey: .episodeID)
        episodeTitle = try c.decodeIfPresent(String.self, forKey: .episodeTitle) ?? ""
        startMs = try c.decode(Int.self, forKey: .startMs)
        endMs = try c.decode(Int.self, forKey: .endMs)
        lines = try c.decodeIfPresent([SeasonSongLine].self, forKey: .lines) ?? []
        savedAt = try c.decodeIfPresent(Date.self, forKey: .savedAt) ?? .distantPast
        guard startMs >= 0, endMs > startMs else {
            throw DecodingError.dataCorruptedError(forKey: .endMs, in: c, debugDescription: "The range must end after it starts.")
        }
    }
}

/// Every marked OP and ED of a season: at most one of each per episode.
public struct SeasonSongMarks: Codable, Equatable, Sendable {
    public private(set) var marks: [SeasonSongMark]

    public static let empty = SeasonSongMarks()
    public var isEmpty: Bool { marks.isEmpty }

    public init(_ marks: [SeasonSongMark] = []) {
        self.marks = []
        for mark in marks { upsert(mark) }
    }

    public func mark(_ kind: OPEDKind, episodeID: UUID) -> SeasonSongMark? {
        marks.first { $0.kind == kind && $0.episodeID == episodeID }
    }

    /// The newest mark of another episode: what **Apply Season OP** offers.
    public func latest(_ kind: OPEDKind, excluding episodeID: UUID) -> SeasonSongMark? {
        marks.filter { $0.kind == kind && $0.episodeID != episodeID }.max { $0.savedAt < $1.savedAt }
    }

    public mutating func upsert(_ mark: SeasonSongMark) {
        remove(mark.kind, episodeID: mark.episodeID)
        marks.append(mark)
        marks.sort {
            if $0.kind != $1.kind { return $0.kind == .opening }
            return ($0.episodeTitle.localizedStandardCompare($1.episodeTitle)) == .orderedAscending
        }
    }

    public mutating func remove(_ kind: OPEDKind, episodeID: UUID) {
        marks.removeAll { $0.kind == kind && $0.episodeID == episodeID }
    }

    /// Season Carryover keeps local marks and adds the ones they lack.
    public func mergingCarryover(from other: SeasonSongMarks) -> SeasonSongMarks {
        var merged = self
        for mark in other.marks where self.mark(mark.kind, episodeID: mark.episodeID) == nil { merged.upsert(mark) }
        return merged
    }
}

/// The two ends of a range while it is being marked at the playhead.
public struct SeasonSongRangeDraft: Equatable, Sendable {
    public enum Edge: Sendable {
        case start
        case end
    }

    public var startMs: Int?
    public var endMs: Int?

    public init(startMs: Int? = nil, endMs: Int? = nil) {
        self.startMs = startMs
        self.endMs = endMs
    }

    /// Start and end once both are set in the right order.
    public var range: Range<Int>? {
        guard let startMs, let endMs, endMs > startMs else { return nil }
        return startMs..<endMs
    }

    /// Returns false, and changes nothing, for an end at or before the start. A new start after the old end begins
    /// a new range instead.
    public mutating func set(_ edge: Edge, atMs ms: Int) -> Bool {
        let ms = max(0, ms)
        switch edge {
        case .start:
            startMs = ms
            if let end = endMs, end <= ms { endMs = nil }
        case .end:
            if let start = startMs, ms <= start { return false }
            endMs = ms
        }
        return true
    }
}

/// A cue as the OP/ED tools see it.
public struct SeasonSongCue: Equatable, Sendable {
    public let id: UUID
    public let startMs: Int
    public let endMs: Int
    public let text: String
    public let locks: CueLockFlags

    public init(id: UUID, startMs: Int, endMs: Int, text: String, locks: CueLockFlags = []) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.locks = locks
    }
}

/// What **Apply Season OP / ED** would change in one episode.
public struct SeasonSongPlan: Equatable, Sendable {
    /// How the song was found in the episode.
    public enum Basis: Equatable, Sendable {
        case lyrics
        case chapter
        case sameTime
    }

    public struct TextChange: Equatable, Sendable {
        public let cueID: UUID
        public let text: String
    }

    public struct NewCue: Equatable, Sendable {
        public let startMs: Int
        public let endMs: Int
        public let text: String
    }

    public let basis: Basis
    public let startMs: Int
    public let endMs: Int
    public var textChanges: [TextChange] = []
    public var newCues: [NewCue] = []
    public var skippedLocked = 0
}

public enum SeasonSongEngine: Sendable {
    /// Chapters this close to a mark already describe it.
    public static let chapterToleranceMs = 500
    /// Lines sung a little early or late still agree on where the song starts.
    static let lyricToleranceMs = 600

    /// The lines sung inside `range`: those with their middle in it, cut to the range.
    public static func lines(in range: Range<Int>, from cues: [SeasonSongCue]) -> [SeasonSongLine] {
        cues.filter { $0.endMs > $0.startMs && range.contains(($0.startMs + $0.endMs) / 2) && !SeasonTranslationMemoryEngine.normalize($0.text).isEmpty }
            .sorted { $0.startMs < $1.startMs }
            .map { cue in
                let start = max(cue.startMs, range.lowerBound), end = min(cue.endMs, range.upperBound)
                return SeasonSongLine(offsetMs: start - range.lowerBound, durationMs: end - start, text: cue.text)
            }
    }

    /// The first start and the last end of the selected cues, or nil when that is no range.
    public static func range(of cues: [SeasonSongCue]) -> Range<Int>? {
        guard let start = cues.map(\.startMs).min(), let end = cues.map(\.endMs).max(), start >= 0, end > start else { return nil }
        return start..<end
    }

    /// Puts the marked song into the episode's chapters. Its own chapter moves to the new range, or a new one is
    /// added, and the chapters beside it give way, so nothing overlaps.
    public static func chapters(_ chapters: [MediaChapter], marking kind: OPEDKind, _ range: Range<Int>) -> [MediaChapter] {
        let chapterKind = chapterKind(kind)
        let existing = chapters.first { $0.kind == chapterKind }
        if let existing, abs(existing.startMs - range.lowerBound) <= chapterToleranceMs,
           abs(existing.endMs - range.upperBound) <= chapterToleranceMs { return chapters }

        var result: [MediaChapter] = []
        for chapter in chapters where chapter.id != existing?.id || chapter.kind != chapterKind {
            let before = chapter.startMs < range.lowerBound, after = chapter.endMs > range.upperBound
            guard chapter.startMs < range.upperBound, chapter.endMs > range.lowerBound else {
                result.append(chapter)
                continue
            }
            if before {
                var part = chapter
                part.endMs = range.lowerBound
                result.append(part)
            }
            if after {
                var part = chapter
                part.startMs = range.upperBound
                result.append(part)
            }
        }
        result.append(MediaChapter(
            id: 0, title: existing?.title ?? (kind == .opening ? "Opening" : "Ending"),
            startMs: range.lowerBound, endMs: range.upperBound, kind: chapterKind
        ))
        return renumbered(result)
    }

    /// Takes out the chapter of a cleared mark. One that the mark does not match stays.
    public static func chapters(_ chapters: [MediaChapter], clearing mark: SeasonSongMark) -> [MediaChapter] {
        let kind = chapterKind(mark.kind)
        guard let index = chapters.firstIndex(where: {
            $0.kind == kind && $0.startMs == mark.startMs && $0.endMs == mark.endMs
        }) else { return chapters }
        var result = chapters
        result.remove(at: index)
        return renumbered(result)
    }

    public static func chapterKind(_ kind: OPEDKind) -> MediaChapterKind { kind == .opening ? .opening : .ending }

    private static func renumbered(_ chapters: [MediaChapter]) -> [MediaChapter] {
        chapters.sorted { $0.startMs < $1.startMs }.enumerated().map { index, chapter in
            var chapter = chapter
            chapter.id = index
            return chapter
        }
    }

    // MARK: Apply to another episode

    /// Finds the song in an episode by its lyrics, then by the episode's own chapter, then at the same time.
    /// Existing lines are corrected only when they already read like the lyric, so dialogue over the song stays,
    /// and new lines go only where the episode has none. Locked text is never changed. Nil when the song does not fit.
    public static func plan(
        _ mark: SeasonSongMark, cues: [SeasonSongCue], chapters: [MediaChapter], durationMs: Int, addsMissingLines: Bool
    ) -> SeasonSongPlan? {
        let cues = cues.filter { $0.endMs > $0.startMs }.sorted { $0.startMs < $1.startMs }
        let basis: SeasonSongPlan.Basis, start: Int
        if let found = lyricStart(of: mark, in: cues) {
            (basis, start) = (.lyrics, found)
        } else if let chapter = chapters.first(where: { $0.kind == chapterKind(mark.kind) }) {
            (basis, start) = (.chapter, chapter.startMs)
        } else {
            (basis, start) = (.sameTime, mark.startMs)
        }
        guard start >= 0, durationMs <= 0 || start + mark.durationMs <= durationMs + chapterToleranceMs else { return nil }

        var plan = SeasonSongPlan(
            basis: basis, startMs: start,
            endMs: durationMs > 0 ? min(durationMs, start + mark.durationMs) : start + mark.durationMs
        )
        var used: Set<UUID> = []
        for line in mark.lines where line.durationMs > 0 {
            let from = start + line.offsetMs, to = min(plan.endMs, from + line.durationMs)
            guard to > from else { continue }
            let overlapping = cues.filter { !used.contains($0.id) && $0.startMs < to && $0.endMs > from }
            let match = overlapping.map { ($0, SeasonTranslationMemoryEngine.similarity($0.text, line.text)) }
                .filter { $0.1 >= 0.5 }.max { $0.1 < $1.1 }?.0
            if let match {
                used.insert(match.id)
                guard match.text != line.text else { continue }
                if match.locks.canMutateText {
                    plan.textChanges.append(.init(cueID: match.id, text: line.text))
                } else {
                    plan.skippedLocked += 1
                }
            } else if addsMissingLines, !cues.contains(where: { $0.startMs < to && $0.endMs > from }) {
                plan.newCues.append(.init(startMs: from, endMs: to, text: line.text))
            }
        }
        return plan
    }

    /// Every lyric found in the episode votes for a start. Two lines that agree are enough, or the only one there is.
    private static func lyricStart(of mark: SeasonSongMark, in cues: [SeasonSongCue]) -> Int? {
        let lyrics = mark.lines.filter { SeasonTranslationMemoryEngine.normalize($0.text).count >= 4 }
        guard !lyrics.isEmpty else { return nil }
        var votes: [Int] = []
        for cue in cues {
            for line in lyrics where SeasonTranslationMemoryEngine.similarity(cue.text, line.text) >= 0.8 { votes.append(cue.startMs - line.offsetMs) }
        }
        let groups = votes.map { vote in votes.filter { abs($0 - vote) <= lyricToleranceMs }.sorted() }
        guard let best = groups.max(by: { $0.count < $1.count }), best.count >= min(2, lyrics.count) else { return nil }
        return max(0, best[best.count / 2])
    }
}
