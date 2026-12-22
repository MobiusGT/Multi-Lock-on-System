import Foundation

// MARK: - 17e Find & Replace across `eng` and `enm`

/// Which subtitle track a Find & Replace searches. Both tracks come from one stored line, so a corrected
/// name changes in both; only the text that is searched differs.
public enum FindReplaceTrack: String, CaseIterable, Codable, Identifiable, Sendable {
    /// The line without honorifics.
    case eng
    /// The line with honorifics.
    case enm
    case both

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .eng: "eng"
        case .enm: "enm"
        case .both: "Both"
        }
    }
}

/// A stretch of previewed text: kept as it is, or replaced.
public struct FindReplacePiece: Equatable, Sendable {
    public var before: String
    public var after: String
    public var isMatch: Bool
    /// The match does not start or end inside a word.
    public var isWholeWord: Bool

    public init(before: String, after: String, isMatch: Bool = true, isWholeWord: Bool = true) {
        self.before = before
        self.after = after
        self.isMatch = isMatch
        self.isWholeWord = isWholeWord
    }

    public static func kept(_ text: String) -> FindReplacePiece {
        FindReplacePiece(before: text, after: text, isMatch: false)
    }
}

/// The two exported texts of one stored line.
public struct FindReplaceTrackTexts: Equatable, Sendable {
    public var eng: String
    public var enm: String
    /// Stage 2.5 evidence: the stored line hides honorifics that `enm` shows.
    public var hasHiddenHonorifics: Bool
    public var englishWithHonorifics: String?
    public var spans: [WorkerHonorificSpan]

    /// Reads both texts exactly as the export does. Nil when the line does not export.
    public init?(_ cue: HonorificsExportCue, engine: HonorificsExportEngine) {
        guard let analysis = try? engine.analyze([cue]), let plain = analysis.tracks.first?.cues.first else { return nil }
        eng = plain.text
        hasHiddenHonorifics = cue.englishWithHonorifics?.isEmpty == false
        // Without evidence the stored line is what `enm` is written from, also when a custom rule rewrites it.
        enm = hasHiddenHonorifics ? (analysis.tracks.last?.cues.first?.text ?? cue.cue.text) : cue.cue.text
        englishWithHonorifics = cue.englishWithHonorifics
        spans = cue.honorificSpans
    }
}

extension ASSTagSafeReplaceEngine {
    struct TrackMatch {
        /// What to store.
        var text: String
        /// What to show: the searched track's own text.
        var pieces: [FindReplacePiece]
        var count: Int
        var skippedTags: Int
    }

    /// Searches one cue's primary text in `track` and maps the result back to the line both tracks share.
    static func match(
        _ item: FindReplaceItem, track: FindReplaceTrack, matcher: Matcher, engine: HonorificsExportEngine
    ) -> TrackMatch {
        let stored = matcher.pieces(item.text)
        let direct = TrackMatch(text: stored.after, pieces: stored.pieces, count: stored.count, skippedTags: stored.skippedTags)
        guard let texts = item.trackTexts else { return direct }

        func searchEng() -> TrackMatch {
            guard texts.eng != item.text || texts.hasHiddenHonorifics else { return direct }
            let shown = matcher.pieces(texts.eng)
            guard shown.count > 0 else {
                return TrackMatch(text: item.text, pieces: shown.pieces, count: 0, skippedTags: shown.skippedTags)
            }
            // The same words in the stored line keep every honorific between and beside them.
            if !texts.hasHiddenHonorifics, shown.count == direct.count {
                return TrackMatch(text: direct.text, pieces: shown.pieces, count: shown.count, skippedTags: shown.skippedTags)
            }
            let cue = HonorificsExportCue(
                ExportableSubtitleCue(index: item.cueIndex, startMs: item.startMs, endMs: item.startMs + 1, text: item.text),
                englishWithHonorifics: texts.englishWithHonorifics, honorificSpans: texts.spans
            )
            return TrackMatch(
                text: engine.sourceText(forEditedPlain: shown.after, of: cue),
                pieces: shown.pieces, count: shown.count, skippedTags: shown.skippedTags
            )
        }
        func searchEnm() -> TrackMatch {
            guard texts.hasHiddenHonorifics else { return direct }
            let shown = matcher.pieces(texts.enm)
            return TrackMatch(
                text: shown.count > 0 ? shown.after : item.text,
                pieces: shown.pieces, count: shown.count, skippedTags: shown.skippedTags
            )
        }

        switch track {
        case .eng: return searchEng()
        case .enm: return searchEnm()
        case .both:
            // Hidden honorifics are only put back by the `eng` path, so it goes first when there are any.
            let first = texts.hasHiddenHonorifics ? searchEng() : searchEnm()
            guard first.count == 0 else { return first }
            let second = texts.hasHiddenHonorifics ? searchEnm() : searchEng()
            return second.count > 0 ? second : first
        }
    }
}
