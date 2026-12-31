import CoreGraphics
import CoreText
import Foundation

// MARK: - S-057 Bilingual Karaoke Models

/// Song cut for karaoke alignment. `auto` lets the worker classify TV vs. Full size.
public enum KaraokeCutMode: String, CaseIterable, Codable, Sendable {
    case auto, tvSize, fullSize
}

/// Karaoke timing tag: `\k` highlights each syllable at once, `\kf` sweeps it left to right, and `\ko` is `\k` with the outline
/// of a syllable hidden until then.
public enum KaraokeTagStyle: String, CaseIterable, Codable, Sendable {
    case k, kf, ko

    public var tag: String { "\\" + rawValue }
}

/// Classic Fansub (Romaji top, Japanese bottom) or vertical Japanese columns at the left or right edge.
public enum KaraokeLayoutMode: String, CaseIterable, Codable, Sendable {
    case classicFansub, verticalLeft, verticalRight

    public var isVertical: Bool { self != .classicFansub }
}

/// `ruby` and `ateji` come from lyric markup (`漢字(かな)`, `｜base《reading》`); `ateji` differs from
/// the dictionary reading. `reading` is an implicit dictionary reading for a kanji word.
public enum KaraokeRubyKind: String, CaseIterable, Codable, Sendable {
    case ruby, ateji, reading
}

public enum KaraokeTimingSource: String, CaseIterable, Codable, Sendable {
    case provided, asrWords, asrSegment, estimated
    /// 19d: every syllable was found in the sound by a forced aligner.
    case aligned
    /// A take or a manual edit of the syllables.
    case manual
}

/// One timed karaoke unit: a mora (or a `っ` geminate pair) with its ASCII Modified Hepburn Romaji.
/// Punctuation and spaces have `moraCount == 0` and attach to the neighboring syllable.
public struct KaraokeSyllable: Equatable, Codable, Sendable {
    public var text: String
    public var romaji: String
    public var moraCount: Int
    public var durationCs: Int
    public var rubyIndex: Int?
    public var spaceBefore: Bool
    /// Pronunciation for forced alignment only. Renderers use the original lyrics and Romaji.
    public var sungReading: String? = nil {
        didSet { sungReading = Self.normalizedReading(sungReading) }
    }

    public var alignmentText: String { sungReading ?? (romaji.isEmpty ? text : romaji) }

    private static func normalizedReading(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    public init(
        text: String,
        romaji: String,
        moraCount: Int = 1,
        durationCs: Int = 0,
        rubyIndex: Int? = nil,
        spaceBefore: Bool = false,
        sungReading: String? = nil
    ) {
        self.text = text
        self.romaji = romaji
        self.moraCount = max(0, moraCount)
        self.durationCs = max(0, durationCs)
        self.rubyIndex = rubyIndex
        self.spaceBefore = spaceBefore
        self.sungReading = Self.normalizedReading(sungReading)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        text = try values.decode(String.self, forKey: .text)
        romaji = try values.decode(String.self, forKey: .romaji)
        moraCount = try values.decode(Int.self, forKey: .moraCount)
        durationCs = try values.decode(Int.self, forKey: .durationCs)
        rubyIndex = try values.decodeIfPresent(Int.self, forKey: .rubyIndex)
        spaceBefore = try values.decode(Bool.self, forKey: .spaceBefore)
        sungReading = Self.normalizedReading(try values.decodeIfPresent(String.self, forKey: .sungReading))
    }

    /// Untimed punctuation or spacing that renders inside the neighboring `\k` block.
    var attaches: Bool { moraCount == 0 && durationCs == 0 }
}

/// A base that renders once on the Japanese line while its reading syllables carry timing and Romaji.
public struct KaraokeRubySpan: Equatable, Codable, Sendable {
    public var base: String
    public var reading: String
    public var kind: KaraokeRubyKind
    public var firstSyllable: Int
    public var syllableCount: Int

    public init(base: String, reading: String, kind: KaraokeRubyKind = .ruby, firstSyllable: Int, syllableCount: Int) {
        self.base = base
        self.reading = reading
        self.kind = kind
        self.firstSyllable = max(0, firstSyllable)
        self.syllableCount = max(0, syllableCount)
    }
}

public struct KaraokeLine: Identifiable, Equatable, Codable, Sendable {
    public var id: Int { index }
    public var index: Int
    public var sourceIndex: Int
    public var stanza: Int
    public var startMs: Int
    public var endMs: Int
    /// Lyric line as entered, including ruby markup.
    public var text: String
    /// Display text with ruby markup removed.
    public var japanese: String
    public var romaji: String
    public var translation: String
    public var syllables: [KaraokeSyllable]
    public var rubySpans: [KaraokeRubySpan]
    public var timingSource: KaraokeTimingSource
    public var anchorScore: Double?
    /// 20n-QA5 (S-161): Optional silence in centiseconds before the first syllable (absent = 0).
    /// Keeps a linked line's `startMs` pinned to its cue while syllables begin when vocals enter.
    public var leadCs: Int?

    /// 22e (S-197): who sings the line, for a song where two voices sing at once. Nil in a song with one lane, and then not in the file.
    public var vocalLane: String? = nil {
        didSet { vocalLane = Self.normalizedLane(vocalLane) }
    }

    /// A lane without spaces around it. An empty one is none.
    static func normalizedLane(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// Silence before the first syllable in centiseconds (0 when absent).
    public var effectiveLeadCs: Int { max(0, leadCs ?? 0) }

    public init(
        index: Int,
        sourceIndex: Int? = nil,
        stanza: Int = 0,
        startMs: Int,
        endMs: Int,
        text: String,
        japanese: String? = nil,
        romaji: String,
        translation: String = "",
        syllables: [KaraokeSyllable],
        rubySpans: [KaraokeRubySpan] = [],
        timingSource: KaraokeTimingSource = .provided,
        anchorScore: Double? = nil,
        leadCs: Int? = nil,
        vocalLane: String? = nil
    ) {
        self.index = index
        self.sourceIndex = sourceIndex ?? index
        self.stanza = stanza
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.japanese = japanese ?? text
        self.romaji = romaji
        self.translation = translation
        self.syllables = syllables
        self.rubySpans = rubySpans
        self.timingSource = timingSource
        self.anchorScore = anchorScore
        self.leadCs = leadCs.flatMap { $0 > 0 ? $0 : nil }
        self.vocalLane = Self.normalizedLane(vocalLane)
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        index = try values.decode(Int.self, forKey: .index)
        sourceIndex = try values.decode(Int.self, forKey: .sourceIndex)
        stanza = try values.decode(Int.self, forKey: .stanza)
        startMs = try values.decode(Int.self, forKey: .startMs)
        endMs = try values.decode(Int.self, forKey: .endMs)
        text = try values.decode(String.self, forKey: .text)
        japanese = try values.decode(String.self, forKey: .japanese)
        romaji = try values.decode(String.self, forKey: .romaji)
        translation = try values.decode(String.self, forKey: .translation)
        syllables = try values.decode([KaraokeSyllable].self, forKey: .syllables)
        rubySpans = try values.decode([KaraokeRubySpan].self, forKey: .rubySpans)
        timingSource = try values.decode(KaraokeTimingSource.self, forKey: .timingSource)
        anchorScore = try values.decodeIfPresent(Double.self, forKey: .anchorScore)
        leadCs = try values.decodeIfPresent(Int.self, forKey: .leadCs)
        vocalLane = Self.normalizedLane(try values.decodeIfPresent(String.self, forKey: .vocalLane))
    }
}

/// Result of the zero-AI `align_karaoke` worker command and the input to `KaraokeEngine`.
public struct KaraokeDocument: Equatable, Codable, Sendable {
    public var requestedCutMode: KaraokeCutMode
    public var detectedCutMode: KaraokeCutMode
    public var resolvedCutMode: KaraokeCutMode
    /// Whether the pasted lyrics look like TV-size or Full-size lyrics.
    public var lyricsCoverage: KaraokeCutMode
    public var detectionConfidence: Double
    public var detectionReason: String
    public var songStartMs: Int
    public var songEndMs: Int
    public var sourceLineCount: Int
    public var selectedLineIndices: [Int]
    public var asrAnchoredLineCount: Int
    public var romanizationBackend: String
    public var warnings: [String]
    public var lines: [KaraokeLine]
    /// 19k: how loud the song is, in times of the video, for an animation that follows it. Nil until something does.
    public var sound: KaraokeSoundEnvelope?

    public init(
        requestedCutMode: KaraokeCutMode = .auto,
        detectedCutMode: KaraokeCutMode = .tvSize,
        resolvedCutMode: KaraokeCutMode = .tvSize,
        lyricsCoverage: KaraokeCutMode = .tvSize,
        detectionConfidence: Double = 0,
        detectionReason: String = "",
        songStartMs: Int = 0,
        songEndMs: Int = 0,
        sourceLineCount: Int? = nil,
        selectedLineIndices: [Int]? = nil,
        asrAnchoredLineCount: Int = 0,
        romanizationBackend: String = "",
        warnings: [String] = [],
        lines: [KaraokeLine]
    ) {
        self.requestedCutMode = requestedCutMode
        self.detectedCutMode = detectedCutMode
        self.resolvedCutMode = resolvedCutMode
        self.lyricsCoverage = lyricsCoverage
        self.detectionConfidence = detectionConfidence
        self.detectionReason = detectionReason
        self.songStartMs = songStartMs
        self.songEndMs = songEndMs
        self.sourceLineCount = sourceLineCount ?? lines.count
        self.selectedLineIndices = selectedLineIndices ?? lines.map(\.sourceIndex)
        self.asrAnchoredLineCount = asrAnchoredLineCount
        self.romanizationBackend = romanizationBackend
        self.warnings = warnings
        self.lines = lines
    }
}

/// Presentation for `KaraokeEngine`. Font sizes are in 1080p reference pixels and scale with `videoHeight`.
public struct KaraokeRenderConfig: Equatable, Codable, Sendable {
    public var layout: KaraokeLayoutMode = .classicFansub
    public var tagStyle: KaraokeTagStyle = .k
    public var videoWidth: Int = 1920
    public var videoHeight: Int = 1080
    public var romajiFontName: String = "Arial"
    public var japaneseFontName: String = "Hiragino Sans"
    public var romajiFontSize: Double = 52
    public var japaneseFontSize: Double = 60
    public var translationFontSize: Double = 46
    public var rubyScale: Double = 0.5
    public var showRomaji = true
    public var showJapanese = true
    public var showTranslation = true
    public var showRuby = true
    /// Also show implicit dictionary readings (furigana) over every kanji, not just lyric ruby.
    public var showReadingRuby = false
    /// Sung (highlighted) and unsung syllable colors, `#RRGGBB`.
    public var highlightColorHex = "#5EC8FF"
    public var baseColorHex = "#FFFFFF"
    public var outlineColorHex = "#141414"
    /// 19d: the rest of a `KaraokeStyle`. Without a color there is no glow.
    public var glowColorHex = ""
    public var glowSize: Double = 0
    public var outlineWidth: Double = 2.5
    public var shadowDepth: Double = 1
    public var isBold = false
    public var isItalic = false
    /// 19d-2: how the lines and syllables move. Settings from before have none.
    public var animation = KaraokeAnimation.none
    /// Advance of one full-width glyph as a fraction of the ASS font size. libass and VSFilter size
    /// fonts by their OS/2 win cell, so Hiragino Sans draws at 0.81× `\fs` and Arial at about 0.9×.
    public var japaneseAdvanceRatio: Double = 0.81
    public var latinAdvanceRatio: Double = 0.9
    /// Title-safe inset on every edge, as a fraction of the frame.
    public var safeAreaFraction: Double = 0.05
    public var title = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = KaraokeRenderConfig()
        layout = try c.decodeIfPresent(KaraokeLayoutMode.self, forKey: .layout) ?? d.layout
        tagStyle = try c.decodeIfPresent(KaraokeTagStyle.self, forKey: .tagStyle) ?? d.tagStyle
        videoWidth = try c.decodeIfPresent(Int.self, forKey: .videoWidth) ?? d.videoWidth
        videoHeight = try c.decodeIfPresent(Int.self, forKey: .videoHeight) ?? d.videoHeight
        romajiFontName = try c.decodeIfPresent(String.self, forKey: .romajiFontName) ?? d.romajiFontName
        japaneseFontName = try c.decodeIfPresent(String.self, forKey: .japaneseFontName) ?? d.japaneseFontName
        romajiFontSize = try c.decodeIfPresent(Double.self, forKey: .romajiFontSize) ?? d.romajiFontSize
        japaneseFontSize = try c.decodeIfPresent(Double.self, forKey: .japaneseFontSize) ?? d.japaneseFontSize
        translationFontSize = try c.decodeIfPresent(Double.self, forKey: .translationFontSize) ?? d.translationFontSize
        rubyScale = try c.decodeIfPresent(Double.self, forKey: .rubyScale) ?? d.rubyScale
        showRomaji = try c.decodeIfPresent(Bool.self, forKey: .showRomaji) ?? d.showRomaji
        showJapanese = try c.decodeIfPresent(Bool.self, forKey: .showJapanese) ?? d.showJapanese
        showTranslation = try c.decodeIfPresent(Bool.self, forKey: .showTranslation) ?? d.showTranslation
        showRuby = try c.decodeIfPresent(Bool.self, forKey: .showRuby) ?? d.showRuby
        showReadingRuby = try c.decodeIfPresent(Bool.self, forKey: .showReadingRuby) ?? d.showReadingRuby
        highlightColorHex = try c.decodeIfPresent(String.self, forKey: .highlightColorHex) ?? d.highlightColorHex
        baseColorHex = try c.decodeIfPresent(String.self, forKey: .baseColorHex) ?? d.baseColorHex
        outlineColorHex = try c.decodeIfPresent(String.self, forKey: .outlineColorHex) ?? d.outlineColorHex
        glowColorHex = try c.decodeIfPresent(String.self, forKey: .glowColorHex) ?? d.glowColorHex
        glowSize = try c.decodeIfPresent(Double.self, forKey: .glowSize) ?? d.glowSize
        outlineWidth = try c.decodeIfPresent(Double.self, forKey: .outlineWidth) ?? d.outlineWidth
        shadowDepth = try c.decodeIfPresent(Double.self, forKey: .shadowDepth) ?? d.shadowDepth
        isBold = try c.decodeIfPresent(Bool.self, forKey: .isBold) ?? d.isBold
        isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? d.isItalic
        animation = (try? c.decodeIfPresent(KaraokeAnimation.self, forKey: .animation)) ?? .none
        japaneseAdvanceRatio = try c.decodeIfPresent(Double.self, forKey: .japaneseAdvanceRatio) ?? d.japaneseAdvanceRatio
        latinAdvanceRatio = try c.decodeIfPresent(Double.self, forKey: .latinAdvanceRatio) ?? d.latinAdvanceRatio
        safeAreaFraction = try c.decodeIfPresent(Double.self, forKey: .safeAreaFraction) ?? d.safeAreaFraction
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? d.title
    }
}

/// Styles and events for one karaoke render; `KaraokeEngine.script` and `mergePackage` share it.
public struct KaraokeRender: Equatable, Sendable {
    public var playResX: Int
    public var playResY: Int
    public var styleLines: [String]
    public var events: [ASSNonDialogueEvent]
}

// MARK: - Engine

/// Deterministic `.ass` rendering for S-057 Bilingual Karaoke. Pure values in and out, so it runs
/// off the main actor for both `PsychoFrame` live preview and export.
public enum KaraokeEngine: Sendable {
    // Style names contain "Karaoke" so `ASSStyleMerger` keeps them as non-dialogue on re-import.
    public static let romajiStyle = "Karaoke-Romaji"
    public static let japaneseStyle = "Karaoke-Japanese"
    public static let rubyStyle = "Karaoke-Ruby"
    public static let translationStyle = "Karaoke-Translation"
    /// 19d: ends the name of the style that draws the glow of another one.
    public static let glowSuffix = "-Glow"

    /// Centiseconds as `ASSExporter.formatTimestamp` rounds them, so `\k` sums match each event.
    public static func centiseconds(_ ms: Int) -> Int {
        (max(0, SubtitleTime.clamp(ms)) + 5) / 10
    }

    /// Durations that sum to `totalCs` exactly: unchanged when they already do, otherwise rescaled
    /// with cumulative rounding (by duration, or by mora when untimed). Untimed punctuation stays zero.
    public static func fittedDurations(_ syllables: [KaraokeSyllable], totalCs: Int) -> [Int] {
        guard !syllables.isEmpty else { return [] }
        let total = max(0, totalCs)
        let current = syllables.map { max(0, $0.durationCs) }
        if current.reduce(0, +) == total { return current }
        var weights = current
        if weights.allSatisfy({ $0 == 0 }) { weights = syllables.map { max(0, $0.moraCount) } }
        let sum = weights.reduce(0, +)
        guard sum > 0 else { return syllables.indices.map { $0 == syllables.count - 1 ? total : 0 } }
        var result: [Int] = []
        var accumulated = 0
        var previous = 0
        for weight in weights {
            accumulated += weight
            let bound = (accumulated * total + sum / 2) / sum
            result.append(bound - previous)
            previous = bound
        }
        return result
    }

    /// Resolved lead and syllable durations for rendering or writing back one `KaraokeLine`.
    /// When `leadCs > 0` or `timingSource == .aligned` and the syllable sum fits inside the remaining
    /// span (`totalCs - leadCs`), exact syllable durations are preserved so both leading silence and
    /// trailing silence after the last syllable survive preview, export, and write-back.
    /// Otherwise, `fittedDurations` rescales syllables to fill the event exactly (byte-identical to before).
    public static func resolvedTiming(for line: KaraokeLine) -> (leadCs: Int, durations: [Int]) {
        let totalCs = max(0, centiseconds(eventEnd(line)) - centiseconds(line.startMs))
        let lead = min(totalCs, line.effectiveLeadCs)
        let room = max(0, totalCs - lead)
        let current = line.syllables.map { max(0, $0.durationCs) }
        let sum = current.reduce(0, +)
        if (lead > 0 || line.timingSource == .aligned), sum > 0, sum <= room {
            return (lead, current)
        }
        return (lead, fittedDurations(line.syllables, totalCs: room))
    }

    /// Returns `line.syllables` spaced evenly across `[line.startMs, line.endMs]` (one equal share per
    /// sung syllable with `moraCount > 0`; zero for spaces/punctuation).
    public static func evenlySpacedSyllables(for line: KaraokeLine) -> [KaraokeSyllable] {
        guard !line.syllables.isEmpty else { return [] }
        let total = max(0, centiseconds(eventEnd(line)) - centiseconds(line.startMs))
        let weights = line.syllables.map { $0.moraCount > 0 ? 1 : 0 }
        let sum = weights.reduce(0, +)
        guard sum > 0 else {
            return line.syllables.enumerated().map { idx, syl in
                var copy = syl
                copy.durationCs = idx == line.syllables.count - 1 ? total : 0
                return copy
            }
        }
        var accumulated = 0
        var previous = 0
        return line.syllables.enumerated().map { idx, syl in
            var copy = syl
            accumulated += weights[idx]
            let bound = (accumulated * total + sum / 2) / sum
            copy.durationCs = bound - previous
            previous = bound
            return copy
        }
    }

    /// `@`-prefixed vertical font family (never `@@`).
    public static func verticalFontName(_ name: String) -> String {
        var family = fontField(name)
        while family.hasPrefix("@") { family.removeFirst() }
        family = family.trimmingCharacters(in: .whitespaces)
        return "@" + (family.isEmpty ? KaraokeRenderConfig().japaneseFontName : family)
    }

    /// Vertical-safe forms for `@`-font text rotated by `\frz-90`: punctuation, brackets, dashes and
    /// ellipses map to vertical presentation forms; ASCII becomes upright full-width.
    public static func verticalForms(_ text: String) -> String {
        String(text.map { ch -> Character in
            if let mapped = verticalMap[ch] { return mapped }
            guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1,
                  (0x21...0x7E).contains(scalar.value),
                  let wide = Unicode.Scalar(scalar.value + 0xFEE0) else { return ch }
            return Character(wide)
        })
    }

    /// 22e (S-197): the row of each line while singers of different vocal lanes sing at once: 0 for the usual one. Every lane of such a
    /// passage keeps one row, and the lane that comes first in the song is on the usual one. Without two lanes every line is on row 0.
    static func duetRows(_ lines: [KaraokeLine]) -> [Int] {
        var rows = Array(repeating: 0, count: lines.count), order: [String: Int] = [:]
        let times = lines.map { centiseconds($0.startMs)..<max(centiseconds($0.startMs), centiseconds(eventEnd($0))) }
        let voices = lines.indices.filter { lines[$0].vocalLane != nil }.sorted { (times[$0].lowerBound, $0) < (times[$1].lowerBound, $1) }
        for number in voices { if let lane = lines[number].vocalLane, order[lane] == nil { order[lane] = order.count } }
        guard order.count > 1 else { return rows }
        /// Lines that are on screen without a break between them.
        var passage: [Int] = [], end = Int.min
        func settle() {
            let lanes = Set(passage.compactMap { lines[$0].vocalLane }).sorted { order[$0, default: 0] < order[$1, default: 0] }
            for number in passage { rows[number] = lanes.firstIndex { $0 == lines[number].vocalLane } ?? 0 }
        }
        for number in voices {
            if times[number].lowerBound >= end {
                settle()
                passage = []
            }
            passage.append(number)
            end = max(end, times[number].upperBound)
        }
        settle()
        return rows
    }

    /// 22e (S-197): the rows of duet lines, and how far each text is from its usual place there. Nothing moves in a song with one lane.
    private struct DuetStage {
        let rows: [Int]
        let romajiStep: Double
        let japaneseStep: Double
        /// One translation with the space above it.
        let translationStep: Int
        /// What all translations need together, for the whole song.
        let translationRoom: Int

        init(_ rows: [Int], translationLines: Int, translates: (Int) -> Bool, romajiLines: (Int) -> Int, rubyLane: Bool, metrics m: Metrics) {
            self.rows = rows
            let sharing = rows.contains { $0 > 0 }
            romajiStep = CueKaraokeStyles.laneStep(Double(m.romajiSize * (sharing ? rows.indices.map(romajiLines).max() ?? 1 : 1)))
            japaneseStep = CueKaraokeStyles.laneStep(Double(m.japaneseSize + (rubyLane ? m.rubySize : 0)))
            translationStep = translationLines == 0 ? 0 : translationLines * m.translationSize + m.gap
            translationRoom = translationStep * (1 + (rows.indices.filter(translates).map { rows[$0] }.max() ?? 0))
        }

        /// The lower edge of the Japanese text of a line.
        func bottom(_ number: Int, metrics m: Metrics) -> Int {
            m.height - m.marginY - translationRoom - rows[number] * Int(japaneseStep)
        }
    }

    /// How many lines Romaji of a duet takes in the picture, when it is too long for one.
    private static func wrappedLines(_ blocks: [Block], available: Double, metrics m: Metrics) -> Int {
        max(1, Int((advance(blocks) * Double(m.romajiSize) * m.latinRatio / max(1, available)).rounded(.up)))
    }

    public static func render(_ document: KaraokeDocument, config: KaraokeRenderConfig = KaraokeRenderConfig()) -> KaraokeRender {
        let m = Metrics(config)
        let prepared = document.lines.map { line -> (leadCs: Int, durations: [Int], blocks: [Block]) in
            let resolved = resolvedTiming(for: line)
            return (resolved.leadCs, resolved.durations, japaneseBlocks(line, durations: resolved.durations, config: config))
        }
        let drawsJapanese = config.showJapanese && prepared.contains { !$0.blocks.isEmpty }
        let rubyLane = drawsJapanese && document.lines.contains { $0.rubySpans.contains { displaysRuby($0, config) } }

        // Lanes are document-wide so Romaji and translation never jump between lines.
        var frame: VerticalFrame?
        var region = (left: m.marginX, right: m.marginX)
        // 22e: the two rows of a choreography go first.
        let rows = config.animation.choreography?.hasLanes == true && !(drawsJapanese && config.layout.isVertical)
            ? document.lines.map { _ in 0 } : duetRows(document.lines)
        if drawsJapanese, config.layout.isVertical {
            let columns = prepared.map { columnCount($0.blocks, metrics: m) }.max() ?? 1
            let built = VerticalFrame(layout: config.layout, columns: columns, rows: 1 + (rows.max() ?? 0), rubyLane: rubyLane, metrics: m)
            region = built.textRegion
            frame = built
        }
        let available = Double(m.width - region.left - region.right)
        let translations = document.lines.map { line -> (text: String, lines: Int, size: Int) in
            let text = config.showTranslation ? assText(line.translation) : ""
            return text.isEmpty ? ("", 0, m.translationSize) : fitTranslation(text, available: available, metrics: m)
        }
        let duet = DuetStage(
            rows, translationLines: translations.map(\.lines).max() ?? 0, translates: { !translations[$0].text.isEmpty },
            romajiLines: { config.showRomaji && document.lines[$0].vocalLane != nil ? wrappedLines(romajiBlocks(document.lines[$0], durations: prepared[$0].durations), available: available, metrics: m) : 1 },
            rubyLane: rubyLane, metrics: m
        )
        // 19i: a column has no second row to go to.
        let choreography = config.animation.choreography, hasLanes = choreography?.hasLanes == true && frame == nil
        // 19n: Romaji pushes Romaji away, and Japanese pushes Japanese, so each has lengths of its own.
        func places(_ length: (Int) -> Double, text: (Int) -> String) -> [KaraokeLinePlace] {
            choreography == nil ? [] : KaraokeLinePlace.places(of: document.lines.enumerated().map { number, line in
                KaraokeLinePlace.Span(startMs: centiseconds(line.startMs) * 10, endMs: centiseconds(eventEnd(line)) * 10, hasLanes: hasLanes || rows[number] > 0, length: length(number), text: text(number), choreography: choreography)
            })
        }
        let touches = choreography?.transition?.hasHandoff == true
        let sharesLetters = choreography?.transition?.sharesLetters == true
        let romajiPlaces = places({ touches && config.showRomaji ? min(available, advance(romajiBlocks(document.lines[$0], durations: prepared[$0].durations)) * Double(m.romajiSize) * m.latinRatio) : 0 }, text: { sharesLetters ? document.lines[$0].romaji : "" })
        let japanesePlaces = places({ !touches ? 0 : min(frame == nil ? Double(m.width - 2 * m.marginX) : m.columnLength, advance(prepared[$0].blocks) * m.unit(m.japaneseSize)) }, text: { sharesLetters ? document.lines[$0].japanese : "" })

        // 20e: every line has the same scene, so it goes from one line to the next where they share the screen.
        let scenes: [KaraokeScenePlan] = config.animation.staged == nil ? [] : KaraokeScenePlan.plans(document.lines.enumerated().map { number, line in
            let sung = centiseconds(line.startMs) * 10..<max(centiseconds(line.startMs), centiseconds(eventEnd(line))) * 10
            let leads: (inMs: Int, outMs: Int) = choreography?.leads(at: (drawsJapanese ? japanesePlaces : romajiPlaces)[number], startMs: sung.lowerBound, usesLanes: hasLanes) ?? (0, 0)
            return .init(sungMs: sung, shownMs: sung.lowerBound - leads.inMs..<sung.upperBound + leads.outMs, staged: config.animation.staged)
        })

        // 21i: when one line of the song has particles, the texts of every line are above them.
        let isOverParticles = config.animation.drawsParticles(at: .alone) && choreography == nil
            || (drawsJapanese ? japanesePlaces : []).contains { config.animation.drawsParticles(at: $0) } || (config.showRomaji ? romajiPlaces : []).contains { config.animation.drawsParticles(at: $0) }

        var events: [(order: Int, event: ASSNonDialogueEvent)] = []
        for (n, line) in document.lines.enumerated() {
            let start = line.startMs
            let end = eventEnd(line)
            let (leadCs, durations, blocks) = prepared[n], row = Double(rows[n])
            func emit(_ layer: Int, _ style: String, _ text: String, _ margins: (left: Int, right: Int)? = nil, marginV: Int = 0) {
                if config.hasGlow, style != translationStyle, !style.hasSuffix(glowSuffix) {
                    emit(0, style + glowSuffix, m.glowTag + text, margins, marginV: marginV)
                }
                let event = ASSNonDialogueEvent(
                    layer: layer, startMs: start, endMs: end, style: style,
                    marginL: String(margins?.left ?? 0), marginR: String(margins?.right ?? 0), marginV: String(marginV), rawText: text
                )
                events.append((events.count, event))
            }
            var parts: [(part: Part, margins: (left: Int, right: Int)?)] = []
            /// 19d-2: a part of the line that stands still, or its events with the effects of the page.
            func emit(_ part: Part, _ margins: (left: Int, right: Int)? = nil) {
                guard !config.animation.isEmpty else {
                    return emit(part.layer, part.style, part.text(config.tagStyle), margins, marginV: part.laneShift > 0 ? m.marginY + Int(part.laneShift) : 0)
                }
                var part = part
                if config.animation.needsSound { part.sound = document.sound?.from(centiseconds(start) * 10) }
                if let choreography {
                    var place = part.style == romajiStyle ? romajiPlaces[n] : japanesePlaces[n]
                    // Two lines of the song are no pair, only the two texts of one.
                    place.pair = config.showRomaji && drawsJapanese && !blocks.isEmpty && part.isSung
                        ? choreography.pairedFX.flatMap { $0.isEmpty ? nil : KaraokeTrackPair(config: $0, isSecond: part.style != romajiStyle) } : nil
                    part.stage(choreography, at: place, startMs: centiseconds(start) * 10, hasLanes: hasLanes, metrics: m, hasRuby: rubyLane)
                }
                if !scenes.isEmpty { part.linePlace.scene = scenes[n] }
                parts.append((part, margins))
            }

            if drawsJapanese, !blocks.isEmpty {
                if let frame {
                    appendVertical(line, blocks: blocks, durations: durations, leadCs: leadCs, frame: frame, row: rows[n],
                                   config: config, metrics: m, emit: { emit($0) })
                } else {
                    appendClassic(line, blocks: blocks, durations: durations, leadCs: leadCs, bottom: duet.bottom(n, metrics: m),
                                  config: config, metrics: m, emit: { emit($0) })
                }
            }
            let margins = frame == nil ? nil : region
            if config.showRomaji {
                let romaji = romajiBlocks(line, durations: durations)
                if romaji.contains(where: { !$0.display.trimmingCharacters(in: .whitespaces).isEmpty }) {
                    emit(Part(
                        layer: 1, style: romajiStyle, blocks: romaji, delayCs: leadCs, size: m.romajiSize, place: .top, laneShift: row * duet.romajiStep, hasLanes: row > 0
                    ), margins)
                }
            }
            let translation = translations[n]
            if !translation.text.isEmpty {
                let fs = translation.size == m.translationSize ? "" : "\\fs\(translation.size)"
                let words = translation.text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
                emit(Part(
                    layer: 0, style: translationStyle, tags: fs, isSung: false,
                    blocks: words.enumerated().map { Block(cs: 0, body: $1, trail: $0 < words.count - 1 ? " " : "") }, size: translation.size, place: .bottom,
                    laneShift: row * Double(duet.translationStep), hasLanes: row > 0
                ), margins)
            }
            // 19h: together they stay within what one line may draw.
            let from = centiseconds(start)
            for (part, animated) in zip(parts, animated(parts, totalCs: max(1, centiseconds(end) - from), config: config, metrics: m, isOverParticles: isOverParticles)) {
                for (style, event) in animated {
                    let from = from - part.part.leads.inCs
                    events.append((events.count, ASSNonDialogueEvent(
                        layer: event.layer, startMs: (from + event.startCs) * 10, endMs: (from + event.endCs) * 10, style: style,
                        marginL: String(part.margins?.left ?? 0), marginR: String(part.margins?.right ?? 0), rawText: event.text
                    )))
                }
            }
        }

        let ordered = events.sorted { ($0.event.startMs, $0.order) < ($1.event.startMs, $1.order) }
        return KaraokeRender(playResX: m.width, playResY: m.height,
                             styleLines: styleLines(config, metrics: m), events: ordered.map(\.event))
    }

    /// Standalone `.ass` karaoke script for `PsychoFrame` preview and direct export. `LayoutResX/Y`
    /// match `PlayResX/Y` so libass scales positions and vertical columns identically at any video size.
    public static func script(_ document: KaraokeDocument, config: KaraokeRenderConfig = KaraokeRenderConfig()) -> String {
        script(render(document, config: config), title: config.title)
    }

    public static func script(_ rendered: KaraokeRender, title rawTitle: String) -> String {
        let title = fontField(rawTitle).isEmpty ? "Karaoke" : fontField(rawTitle)
        var lines = [
            "[Script Info]",
            "; Script generated by Multi Lock-on System (S-057 Bilingual Karaoke)",
            "Title: \(title)",
            "ScriptType: v4.00+",
            "WrapStyle: 0",
            "ScaledBorderAndShadow: yes",
            "YCbCr Matrix: TV.709",
            "PlayResX: \(rendered.playResX)",
            "PlayResY: \(rendered.playResY)",
            "LayoutResX: \(rendered.playResX)",
            "LayoutResY: \(rendered.playResY)",
            "",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
        ]
        lines += rendered.styleLines
        lines += ["", "[Events]", "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"]
        for event in rendered.events {
            let start = ASSExporter.formatTimestamp(event.startMs)
            let end = ASSExporter.formatTimestamp(event.endMs)
            lines.append("Dialogue: \(event.layer),\(start),\(end),\(event.style),\(event.name),\(event.marginL),\(event.marginR),\(event.marginV),\(event.effect),\(event.rawText)")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Merge-ready `[V4+ Styles]` and `Dialogue:` blocks for `SubtitleExportOptions.extraASSBundles`.
    /// Render with the export's video size so positions share the master script's `PlayRes`.
    public static func mergePackage(_ document: KaraokeDocument, config: KaraokeRenderConfig = KaraokeRenderConfig()) -> ASSNonDialoguePackage {
        let rendered = render(document, config: config)
        return ASSNonDialoguePackage(playResX: rendered.playResX, playResY: rendered.playResY,
                                     rawStyleLines: rendered.styleLines, events: rendered.events)
    }

    /// 21f: standalone `.ass` script rendering only `line` at rest (no motion, departure, arrival, particles,
    /// or scene graphics) while preserving vertical column metrics and dual-row lane placement from `neighbors`.
    public static func restingScript(
        for line: KaraokeLine,
        neighbors: [KaraokeLine] = [],
        config: KaraokeRenderConfig = KaraokeRenderConfig()
    ) -> String {
        let choreography = config.animation.choreography
        var staticConfig = config
        staticConfig.animation = .none
        staticConfig.tagStyle = .k

        let allLines = (neighbors + [line]).sorted { ($0.startMs, $0.index) < ($1.startMs, $1.index) }
        let targetIndex = allLines.firstIndex { $0.index == line.index && $0.startMs == line.startMs } ?? 0
        let m = Metrics(staticConfig)
        let prepared = allLines.map { item -> (leadCs: Int, durations: [Int], blocks: [Block]) in
            let resolved = resolvedTiming(for: item)
            return (resolved.leadCs, resolved.durations, japaneseBlocks(item, durations: resolved.durations, config: staticConfig))
        }
        let drawsJapanese = staticConfig.showJapanese && prepared.contains { !$0.blocks.isEmpty }
        let rubyLane = drawsJapanese && allLines.contains { $0.rubySpans.contains { displaysRuby($0, staticConfig) } }

        var frame: VerticalFrame?
        var region = (left: m.marginX, right: m.marginX)
        let rows = choreography?.hasLanes == true && !(drawsJapanese && staticConfig.layout.isVertical) ? allLines.map { _ in 0 } : duetRows(allLines)
        if drawsJapanese, staticConfig.layout.isVertical {
            let columns = prepared.map { columnCount($0.blocks, metrics: m) }.max() ?? 1
            let built = VerticalFrame(layout: staticConfig.layout, columns: columns, rows: 1 + (rows.max() ?? 0), rubyLane: rubyLane, metrics: m)
            region = built.textRegion
            frame = built
        }
        let available = Double(m.width - region.left - region.right)
        let translations = allLines.map { item -> (text: String, lines: Int, size: Int) in
            let text = staticConfig.showTranslation ? assText(item.translation) : ""
            return text.isEmpty ? ("", 0, m.translationSize) : fitTranslation(text, available: available, metrics: m)
        }
        let duet = DuetStage(
            rows, translationLines: translations.map(\.lines).max() ?? 0, translates: { !translations[$0].text.isEmpty },
            romajiLines: { staticConfig.showRomaji && allLines[$0].vocalLane != nil ? wrappedLines(romajiBlocks(allLines[$0], durations: prepared[$0].durations), available: available, metrics: m) : 1 },
            rubyLane: rubyLane, metrics: m
        )

        let hasLanes = choreography?.hasLanes == true && frame == nil
        var romajiLaneShift = Double(rows[targetIndex]) * duet.romajiStep
        var japaneseLaneShift = 0.0
        if hasLanes, let choreography {
            let places = KaraokeLinePlace.places(of: allLines.map { item in
                KaraokeLinePlace.Span(
                    startMs: centiseconds(item.startMs) * 10,
                    endMs: centiseconds(eventEnd(item)) * 10,
                    hasLanes: true,
                    choreography: choreography
                )
            })
            if places.indices.contains(targetIndex), choreography.lane(at: places[targetIndex]) == 1 {
                romajiLaneShift = CueKaraokeStyles.laneStep(Double(m.romajiSize))
                japaneseLaneShift = CueKaraokeStyles.laneStep(Double(m.japaneseSize + (rubyLane ? m.rubySize : 0)))
            }
        }

        let target = allLines[targetIndex]
        let start = target.startMs
        let end = eventEnd(target)
        let (leadCs, durations, blocks) = prepared[targetIndex]
        var events: [ASSNonDialogueEvent] = []
        func emit(_ layer: Int, _ style: String, _ text: String, _ margins: (left: Int, right: Int)? = nil, marginV: Int = 0) {
            if staticConfig.hasGlow, style != translationStyle, !style.hasSuffix(glowSuffix) {
                emit(0, style + glowSuffix, m.glowTag + text, margins, marginV: marginV)
            }
            events.append(ASSNonDialogueEvent(
                layer: layer, startMs: start, endMs: end, style: style,
                marginL: String(margins?.left ?? 0), marginR: String(margins?.right ?? 0),
                marginV: String(marginV), rawText: text
            ))
        }

        if drawsJapanese, !blocks.isEmpty {
            if let frame {
                appendVertical(target, blocks: blocks, durations: durations, leadCs: leadCs, frame: frame, row: rows[targetIndex],
                               config: staticConfig, metrics: m) { part in
                    emit(part.layer, part.style, part.text(.k))
                }
            } else {
                let bottom = duet.bottom(targetIndex, metrics: m) - Int(japaneseLaneShift.rounded())
                appendClassic(target, blocks: blocks, durations: durations, leadCs: leadCs, bottom: bottom,
                              config: staticConfig, metrics: m) { part in
                    emit(part.layer, part.style, part.text(.k))
                }
            }
        }
        let margins = frame == nil ? nil : region
        if staticConfig.showRomaji {
            let romaji = romajiBlocks(target, durations: durations)
            if romaji.contains(where: { !$0.display.trimmingCharacters(in: .whitespaces).isEmpty }) {
                let part = Part(layer: 1, style: romajiStyle, blocks: romaji, delayCs: leadCs, size: m.romajiSize, place: .top)
                let marginV = romajiLaneShift > 0 ? m.marginY + Int(romajiLaneShift.rounded()) : 0
                emit(part.layer, part.style, part.text(.k), margins, marginV: marginV)
            }
        }

        let title = fontField(staticConfig.title).isEmpty ? "Karaoke" : fontField(staticConfig.title)
        var lines = [
            "[Script Info]",
            "; Script generated by Multi Lock-on System (S-057 Bilingual Karaoke)",
            "Title: \(title)",
            "ScriptType: v4.00+",
            "WrapStyle: 0",
            "ScaledBorderAndShadow: yes",
            "YCbCr Matrix: TV.709",
            "PlayResX: \(m.width)",
            "PlayResY: \(m.height)",
            "LayoutResX: \(m.width)",
            "LayoutResY: \(m.height)",
            "",
            "[V4+ Styles]",
            "Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding",
        ]
        lines += styleLines(staticConfig, metrics: m)
        lines += ["", "[Events]", "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text"]
        for event in events {
            let startStamp = ASSExporter.formatTimestamp(event.startMs)
            let endStamp = ASSExporter.formatTimestamp(event.endMs)
            lines.append("Dialogue: \(event.layer),\(startStamp),\(endStamp),\(event.style),\(event.name),\(event.marginL),\(event.marginR),\(event.marginV),\(event.effect),\(event.rawText)")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

// MARK: - Measured font metrics

extension KaraokeEngine {
    /// Estimated ratios `KaraokeRenderConfig` defaults to and Core Text measurement falls back to.
    public static let fallbackJapaneseAdvanceRatio = 0.81
    public static let fallbackLatinAdvanceRatio = 0.9

    /// Full-width hiragana, katakana and common lyric kanji, one UTF-16 unit each.
    static let japaneseAdvanceSample = "あいうえおかきくさしすたちつなにのはまやゆよらりるをんアイウカキクサシスタチツナニ日本語愛夢心空光君歌声"

    /// Average full-width Japanese advance as a fraction of the ASS `\fs`, the meaning of
    /// `KaraokeRenderConfig.japaneseAdvanceRatio`. Core Text advances are divided by the cell libass
    /// sizes fonts by, so Hiragino Sans measures about 0.81. Falls back to `fallbackJapaneseAdvanceRatio`
    /// when `fontName` (a leading vertical `@` is ignored) is not installed or lacks any sample glyph.
    public static func measuredJapaneseAdvanceRatio(fontName: String, fontSize: Double) -> Double {
        measuredAdvanceRatio(fontName: fontName, fontSize: fontSize, sample: japaneseAdvanceSample)
            ?? fallbackJapaneseAdvanceRatio
    }

    /// One em as a fraction of the ASS `\fs`, the scale the em estimates of `advance(_:)` need for Romaji
    /// and translation text (`KaraokeRenderConfig.latinAdvanceRatio`). Arial measures about 0.9. Falls
    /// back to `fallbackLatinAdvanceRatio` when `fontName` is not installed.
    public static func measuredLatinAdvanceRatio(fontName: String, fontSize: Double) -> Double {
        measuredAdvanceRatio(fontName: fontName, fontSize: fontSize, sample: nil) ?? fallbackLatinAdvanceRatio
    }

    /// Core Text objects stay inside one call, so only the `Double` crosses isolation boundaries.
    /// `fontSize` only selects the optical size; the ratio is otherwise size-independent.
    private static func boundedFontSize(_ value: Double, fallback: Double) -> Double {
        value.isFinite && value > 0 ? min(value, 400) : fallback
    }

    static func measuredAdvanceRatio(fontName: String, fontSize: Double, sample: String?) -> Double? {
        let requested = String(fontName.trimmingCharacters(in: .whitespaces).drop { $0 == "@" })
            .trimmingCharacters(in: .whitespaces)
        guard !requested.isEmpty else { return nil }
        let font = SystemFonts.ask { CTFontCreateWithName(requested as CFString, CGFloat(boundedFontSize(fontSize, fallback: 100)), nil) }
        // `CTFontCreateWithName` silently substitutes a default face for an unknown name.
        let names = [CTFontCopyFamilyName(font), CTFontCopyPostScriptName(font), CTFontCopyFullName(font), CTFontCopyDisplayName(font)]
        guard names.contains(where: { ($0 as String).caseInsensitiveCompare(requested) == .orderedSame }),
              let cell = libassCellEm(font)
        else { return nil }

        var advanceEm = 1.0
        if let sample {
            let characters = Array(sample.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            guard !characters.isEmpty,
                  CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count),
                  !glyphs.contains(0)
            else { return nil }
            let total = Double(CTFontGetAdvancesForGlyphs(font, .horizontal, glyphs, nil, glyphs.count))
            advanceEm = total / Double(glyphs.count) / Double(CTFontGetSize(font))
        }
        let ratio = advanceEm / cell
        return ratio.isFinite && (0.5...1.2).contains(ratio) ? ratio : nil
    }

    /// Height in em of the cell libass sizes `\fs` by: OS/2 `usWinAscent + usWinDescent` read as signed
    /// shorts, as libass `set_font_metrics` does, else Core Text's ascent + descent.
    static func libassCellEm(_ font: CTFont) -> Double? { libassCell(font).map { $0.ascent + $0.descent } }

    /// The two parts of that cell, above and below the baseline.
    static func libassCell(_ font: CTFont) -> (ascent: Double, descent: Double)? {
        let unitsPerEm = Double(CTFontGetUnitsPerEm(font))
        if unitsPerEm > 0, let table = CTFontCopyTable(font, CTFontTableTag(kCTFontTableOS2), []) {
            let bytes = [UInt8](table as Data)
            if bytes.count >= 78 {
                func short(_ offset: Int) -> Int {
                    Int(Int16(bitPattern: UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])))
                }
                if short(74) + short(76) > 0 { return (Double(short(74)) / unitsPerEm, Double(short(76)) / unitsPerEm) }
            }
        }
        let size = Double(CTFontGetSize(font)), ascent = Double(CTFontGetAscent(font)) / size, descent = Double(CTFontGetDescent(font)) / size
        return size > 0 && ascent.isFinite && descent.isFinite && ascent + descent > 0 ? (ascent, descent) : nil
    }
}

extension KaraokeRenderConfig {
    /// Opt-in: replaces the estimated advance ratios with Core Text measurements of the chosen fonts,
    /// keeping 0.81 / 0.9 for any font that cannot be measured.
    public mutating func applyMeasuredAdvanceRatios() {
        japaneseAdvanceRatio = KaraokeEngine.measuredJapaneseAdvanceRatio(fontName: japaneseFontName, fontSize: japaneseFontSize)
        latinAdvanceRatio = KaraokeEngine.measuredLatinAdvanceRatio(fontName: romajiFontName, fontSize: romajiFontSize)
    }
}

// MARK: - Layout

extension KaraokeEngine {
    struct Metrics {
        let width: Int
        let height: Int
        let romajiSize: Int
        let japaneseSize: Int
        let translationSize: Int
        let rubySize: Int
        let japaneseRatio: Double
        let latinRatio: Double
        let marginX: Int
        let marginY: Int
        let gap: Int
        let outline: Double
        let shadow: Double
        let glow: Double
        let glowBlur: Double

        init(_ config: KaraokeRenderConfig) {
            width = min(16_384, max(320, config.videoWidth))
            height = min(16_384, max(240, config.videoHeight))
            let scale = Double(height) / 1080
            func size(_ value: Double, _ fallback: Double) -> Int {
                max(8, Int(exactly: (boundedFontSize(value, fallback: fallback) * scale).rounded()) ?? 8)
            }
            func clamped(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double) -> Double {
                value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
            }
            romajiSize = size(config.romajiFontSize, 52)
            japaneseSize = size(config.japaneseFontSize, 60)
            translationSize = size(config.translationFontSize, 46)
            rubySize = max(8, Int((Double(japaneseSize) * clamped(config.rubyScale, 0.3...0.8, 0.5)).rounded()))
            japaneseRatio = clamped(config.japaneseAdvanceRatio, 0.5...1.2, 0.81)
            latinRatio = clamped(config.latinAdvanceRatio, 0.5...1.2, 0.9)
            let safe = clamped(config.safeAreaFraction, 0...0.2, 0.05)
            marginX = Int((Double(width) * safe).rounded())
            marginY = Int((Double(height) * safe).rounded())
            gap = max(2, Int((6 * scale).rounded()))
            outline = clamped(config.outlineWidth, 0...24, 2.5) * scale
            shadow = clamped(config.shadowDepth, 0...24, 1) * scale
            glow = clamped(config.glowSize, 0...24, 0) * scale
            // 20b: as wide as a player still draws it. 4K doubles what the settings say.
            glowBlur = min(KaraokeAnimation.maxBlur, glow)
        }

        /// Pixels per em of Japanese text at an ASS font size.
        func unit(_ size: Int) -> Double { Double(size) * japaneseRatio }
        var columnLength: Double { Double(height - 2 * marginY) }
        var glowTag: String { String(format: "{\\blur%.1f}", glowBlur) }
    }

    /// Document-wide vertical column block: columns read right to left, each with a ruby lane on its right.
    struct VerticalFrame {
        let layout: KaraokeLayoutMode
        let laneWidth: Int
        let pitch: Int
        let columnGap: Int
        let blockWidth: Int
        /// 22e: from the columns of one singer to those of the next one.
        let rowPitch: Int
        let metrics: Metrics

        init(layout: KaraokeLayoutMode, columns: Int, rows: Int = 1, rubyLane: Bool, metrics m: Metrics) {
            self.layout = layout
            metrics = m
            laneWidth = rubyLane ? m.rubySize + m.gap : 0
            columnGap = Int(Double(m.japaneseSize) * 0.35)
            pitch = m.japaneseSize + laneWidth + columnGap
            rowPitch = max(1, columns) * pitch
            blockWidth = max(1, rows) * rowPitch - columnGap
        }

        /// Right edge of a line's first column; left placement hugs the safe edge for short lines.
        func blockRight(columns: Int, row: Int = 0) -> Int {
            layout == .verticalRight
                ? metrics.width - metrics.marginX - row * rowPitch
                : metrics.marginX + max(1, columns) * pitch - columnGap + row * rowPitch
        }

        /// Horizontal margins that keep Romaji and translation clear of the widest column block.
        var textRegion: (left: Int, right: Int) {
            layout == .verticalRight
                ? (metrics.marginX, metrics.marginX + blockWidth + metrics.gap)
                : (metrics.marginX + blockWidth + metrics.gap, metrics.marginX)
        }
    }

    /// One `\k` block: `lead` and `trail` hold attached punctuation or spacing, `span` marks a ruby base.
    struct Block {
        var cs: Int
        var lead = ""
        var body: String
        var trail = ""
        var span: Int?
        /// Starts a Hepburn word, so a vertical column may begin here.
        var wordStart = false

        var display: String { lead + body + trail }
    }

    static func eventEnd(_ line: KaraokeLine) -> Int { max(line.endMs, line.startMs + 10) }

    static func displaysRuby(_ span: KaraokeRubySpan, _ config: KaraokeRenderConfig) -> Bool {
        config.showRuby && span.syllableCount > 0 && span.base != span.reading
            && (span.kind != .reading || config.showReadingRuby)
    }

    static func romajiBlocks(_ line: KaraokeLine, durations: [Int]) -> [Block] {
        var blocks: [Block] = []
        var lead = ""
        for (k, syllable) in line.syllables.enumerated() {
            let text = assText(syllable.romaji)
            let space = syllable.spaceBefore ? " " : ""
            if syllable.attaches {
                if blocks.isEmpty { lead += (lead.isEmpty ? "" : space) + text } else { blocks[blocks.count - 1].trail += space + text }
                continue
            }
            if !space.isEmpty, !blocks.isEmpty { blocks[blocks.count - 1].trail += space }
            blocks.append(Block(cs: durations[k], lead: lead, body: text))
            lead = ""
        }
        if !lead.isEmpty { blocks.append(Block(cs: 0, body: lead)) }
        return blocks
    }

    static func japaneseBlocks(_ line: KaraokeLine, durations: [Int], config: KaraokeRenderConfig) -> [Block] {
        if config.showRomaji, config.showJapanese,
           !line.japanese.contains(/[\p{Hiragana}\p{Katakana}\p{Han}]/),
           line.japanese.filter({ !$0.isWhitespace }).lowercased() == line.romaji.filter({ !$0.isWhitespace }).lowercased() {
            return []
        }
        let vertical = config.layout.isVertical
        let shape: (String) -> String = vertical ? { verticalForms(assText($0)) } : { assText($0) }
        var blocks: [Block] = []
        var lead = ""
        var k = 0
        while k < line.syllables.count {
            let syllable = line.syllables[k]
            let wordStart = syllable.spaceBefore || !lead.isEmpty || !(blocks.last?.trail.isEmpty ?? true)
            if let r = syllable.rubyIndex, line.rubySpans.indices.contains(r),
               line.rubySpans[r].firstSyllable == k, line.rubySpans[r].syllableCount > 0 {
                let end = min(line.syllables.count, k + line.rubySpans[r].syllableCount)
                blocks.append(Block(cs: durations[k..<end].reduce(0, +), lead: lead,
                                    body: shape(line.rubySpans[r].base), span: r, wordStart: wordStart))
                lead = ""
                k = end
                continue
            }
            if syllable.attaches {
                if blocks.isEmpty { lead += shape(syllable.text) } else { blocks[blocks.count - 1].trail += shape(syllable.text) }
            } else {
                blocks.append(Block(cs: durations[k], lead: lead, body: shape(syllable.text), wordStart: wordStart))
                lead = ""
            }
            k += 1
        }
        if !lead.isEmpty { blocks.append(Block(cs: 0, body: lead)) }
        return blocks
    }

    /// 19d-2: one text of a line and its place, before anybody knows whether it moves.
    struct Part {
        enum Place {
            /// The lanes of Romaji and the translation, which only their styles and margins decide.
            case top, bottom
            case center(x: Int, bottom: Int)
            case column(x: Int, top: Int)
            case columnCenter(x: Int, y: Int)

            var tags: String {
                switch self {
                case .top, .bottom: ""
                case .center(let x, let bottom): "\\an2\\pos(\(x),\(bottom))"
                case .column(let x, let top): "\\an4\\pos(\(x),\(top))\\frz-90"
                case .columnCenter(let x, let y): "\\an5\\pos(\(x),\(y))\\frz-90"
                }
            }
        }

        var layer: Int
        var style: String
        /// After those of the place.
        var tags = ""
        var isSung = true
        var blocks: [Block]
        var delayCs = 0
        var size: Int
        var place: Place
        /// The text whose curtain this one shares.
        var curtain: CGRect?
        // 19i
        /// Hundredths of a second that the text is there before and after its line.
        var leads = (inCs: 0, outCs: 0)
        var linePlace = KaraokeLinePlace.alone
        /// Of a translation that comes and goes with the line.
        var companion: KaraokeLineChoreography?
        /// 19k: of the line, from its start.
        var sound: KaraokeSoundEnvelope?
        /// Pixels to the other row, and whether there is one.
        var laneShift = 0.0
        var hasLanes = false

        /// Gives the text its time around the line and its row.
        mutating func stage(_ choreography: KaraokeLineChoreography, at place: KaraokeLinePlace, startMs: Int, hasLanes: Bool, metrics m: Metrics, hasRuby: Bool) {
            guard let own = isSung ? choreography : choreography.paired else { return }
            let ms = own.leads(at: place, startMs: startMs, usesLanes: isSung && hasLanes)
            (leads, linePlace, companion) = ((ms.inMs / 10, ms.outMs / 10), place, isSung ? nil : own)
            guard isSung, hasLanes else { return }
            self.hasLanes = true
            let row = style == romajiStyle ? m.romajiSize : m.japaneseSize + (hasRuby ? m.rubySize : 0)
            if own.lane(at: place) == 1 { laneShift = CueKaraokeStyles.laneStep(Double(row)) }
        }

        func text(_ fill: KaraokeTagStyle) -> String {
            let head = place.tags + tags
            return (head.isEmpty ? "" : "{\(head)}") + (isSung ? karaokeText(blocks, fill, delayCs: delayCs) : blocks.map(\.display).joined())
        }
    }

    static func karaokeText(_ blocks: [Block], _ style: KaraokeTagStyle, delayCs: Int = 0) -> String {
        let delay = delayCs > 0 ? "{\(style.tag)\(delayCs)}" : ""
        return delay + blocks.map { "{\(style.tag)\($0.cs)}\($0.display)" }.joined()
    }

    /// Estimated advance in em: full-width CJK and kana are 1, ASCII a little over half (conservative).
    static func advance(_ text: String) -> Double {
        text.unicodeScalars.reduce(0) { total, scalar in
            let v = scalar.value
            if scalar.properties.generalCategory == .nonspacingMark { return total }
            if v < 0x80 { return total + (v == 0x20 ? 0.33 : 0.58) }
            if (0xFF61...0xFFDC).contains(v) { return total + 0.5 }
            return total + (v >= 0x1100 ? 1.0 : 0.6)
        }
    }

    static func advance(_ blocks: [Block]) -> Double { blocks.reduce(0) { $0 + advance($1.display) } }

    /// Translation stays within two lines, shrinking down to half size before it would wrap a third time.
    static func fitTranslation(_ text: String, available: Double, metrics m: Metrics) -> (text: String, lines: Int, size: Int) {
        let width = advance(text) * Double(m.translationSize) * m.latinRatio
        guard available > 0, width > available else { return (text, 1, m.translationSize) }
        guard width > 2 * available else { return (text, 2, m.translationSize) }
        let size = max(m.translationSize / 2, Int(Double(m.translationSize) * 1.9 * available / width))
        return (text, 2, size)
    }

    static func columnCount(_ blocks: [Block], metrics m: Metrics) -> Int {
        let capacity = m.columnLength / m.unit(m.japaneseSize)
        return min(3, max(1, Int((advance(blocks) / capacity).rounded(.up))))
    }

    /// Balanced column breaks that prefer word starts and never start a column with a small kana,
    /// `ー`, an iteration mark or closing punctuation (kinsoku).
    static func splitColumns(_ blocks: [Block], count: Int) -> [[Block]] {
        guard count > 1, blocks.count > 1 else { return [blocks] }
        var offsets = [0.0]
        for block in blocks { offsets.append(offsets[offsets.count - 1] + advance(block.display)) }
        let column = offsets[offsets.count - 1] / Double(count)
        func cost(_ index: Int, _ ideal: Double) -> Double {
            let block = blocks[index]
            let penalty = block.wordStart ? 0 : (block.display.first.map(kinsokuStart.contains) ?? false) ? column : column / 4
            return abs(offsets[index] - ideal) + penalty
        }
        var cuts: [Int] = []
        for k in 1..<count {
            let first = (cuts.last ?? 0) + 1
            let last = blocks.count - (count - k)  // leave at least one block per remaining column
            guard first <= last else { break }
            let ideal = column * Double(k)
            cuts.append((first...last).min { cost($0, ideal) < cost($1, ideal) } ?? first)
        }
        return zip([0] + cuts, cuts + [blocks.count]).map { Array(blocks[$0..<$1]) }
    }

    static let kinsokuStart: Set<Character> = Set("ぁぃぅぇぉっゃゅょゎゕゖァィゥェォッャュョヮヵヶーｰ々ゝゞヽヾ、。，．・：；！？）」』】〕〉》｝︑︒︐︓︔︕︖︶﹂﹄︼︺︾﹀︸﹈")

    /// Japanese bottom-center with `\pos` and no wrapping, so ruby can sit exactly over each base.
    static func appendClassic(
        _ line: KaraokeLine,
        blocks: [Block],
        durations: [Int],
        leadCs: Int = 0,
        bottom: Int,
        config: KaraokeRenderConfig,
        metrics m: Metrics,
        emit: (Part) -> Void
    ) {
        let em = advance(blocks)
        let available = Double(m.width - 2 * m.marginX)
        let natural = em * m.unit(m.japaneseSize)
        let size = natural > available
            ? max(m.japaneseSize / 2, Int(Double(m.japaneseSize) * available / natural))
            : m.japaneseSize
        let fs = size == m.japaneseSize ? "" : "\\fs\(size)"
        let centerX = m.width / 2
        let whole = CGRect(x: Double(centerX) - em * m.unit(size) / 2, y: Double(bottom - size), width: em * m.unit(size), height: Double(size))
        emit(Part(layer: 1, style: japaneseStyle, tags: "\\q2\(fs)", blocks: blocks, delayCs: leadCs, size: size, place: .center(x: centerX, bottom: bottom)))

        let rubySize = max(8, size * m.rubySize / m.japaneseSize)
        let rubyFs = rubySize == m.rubySize ? "" : "\\fs\(rubySize)"
        let rubyBottom = bottom - size  // top of the base line's cell; the ruby's own descent is the gap
        let unit = m.unit(size)
        let rubyUnit = m.unit(rubySize)
        var cursor = whole.minX
        var lastRight = -Double.infinity
        for block in blocks {
            defer { cursor += advance(block.display) * unit }
            guard let r = block.span, displaysRuby(line.rubySpans[r], config) else { continue }
            let span = line.rubySpans[r]
            let reading = rubySyllables(line, span: span, durations: durations, vertical: false)
            let half = advance(reading) * rubyUnit / 2
            var x = cursor + advance(block.lead) * unit + advance(block.body) * unit / 2
            x = max(x, lastRight + Double(m.gap) + half)  // never overlap the previous ruby
            x = min(max(x, Double(m.marginX) + half), Double(m.width - m.marginX) - half)
            lastRight = x + half
            let delay = leadCs + durations[..<min(durations.count, span.firstSyllable)].reduce(0, +)
            emit(Part(
                layer: 2, style: rubyStyle, tags: "\\q2\(rubyFs)", blocks: reading, delayCs: delay, size: rubySize,
                place: .center(x: Int(x.rounded()), bottom: rubyBottom), curtain: whole
            ))
        }
    }

    /// Vertical Japanese columns inside the safe area. Each column starts at the safe top with
    /// `\an4\pos` + `\frz-90`; later columns carry a leading `\k` delay so the sweep runs in reading order.
    static func appendVertical(
        _ line: KaraokeLine,
        blocks: [Block],
        durations: [Int],
        leadCs: Int = 0,
        frame: VerticalFrame,
        row: Int = 0,
        config: KaraokeRenderConfig,
        metrics m: Metrics,
        emit: (Part) -> Void
    ) {
        let columns = splitColumns(blocks, count: columnCount(blocks, metrics: m))
        let natural = (columns.map { advance($0) }.max() ?? 0) * m.unit(m.japaneseSize)
        let size = natural > m.columnLength
            ? max(8, Int(Double(m.japaneseSize) * m.columnLength / natural))
            : m.japaneseSize
        let fs = size == m.japaneseSize ? "" : "\\fs\(size)"
        let rubySize = max(8, size * m.rubySize / m.japaneseSize)
        let rubyFs = rubySize == m.rubySize ? "" : "\\fs\(rubySize)"
        let unit = m.unit(size)
        let rubyUnit = m.unit(rubySize)
        let top = Double(m.marginY)
        let bottom = Double(m.height - m.marginY)
        let blockRight = frame.blockRight(columns: columns.count, row: row)

        var delay = leadCs
        for (c, column) in columns.enumerated() {
            let laneRight = blockRight - c * frame.pitch
            let columnX = laneRight - frame.laneWidth - m.japaneseSize / 2
            let whole = CGRect(x: Double(columnX) - Double(size) / 2, y: top, width: Double(size), height: advance(column) * unit)
            emit(Part(
                layer: 1, style: japaneseStyle, tags: "\\q2\(fs)", blocks: column, delayCs: delay, size: size, place: .column(x: columnX, top: m.marginY)
            ))

            if frame.laneWidth > 0 {
                var cursor = top
                var lastBottom = -Double.infinity
                for block in column {
                    defer { cursor += advance(block.display) * unit }
                    guard let r = block.span, displaysRuby(line.rubySpans[r], config) else { continue }
                    let span = line.rubySpans[r]
                    let reading = rubySyllables(line, span: span, durations: durations, vertical: true)
                    let half = advance(reading) * rubyUnit / 2
                    var y = cursor + advance(block.lead) * unit + advance(block.body) * unit / 2
                    y = max(y, lastBottom + Double(m.gap) + half)  // never overlap the previous ruby
                    y = min(max(y, top + half), bottom - half)
                    lastBottom = y + half
                    let lead = leadCs + durations[..<min(durations.count, span.firstSyllable)].reduce(0, +)
                    emit(Part(
                        layer: 2, style: rubyStyle, tags: "\\q2\(rubyFs)", blocks: reading, delayCs: lead, size: rubySize,
                        place: .columnCenter(x: laneRight - m.rubySize / 2, y: Int(y.rounded())), curtain: whole
                    ))
                }
            }
            delay += column.reduce(0) { $0 + $1.cs }
        }
    }

    static func rubySyllables(_ line: KaraokeLine, span: KaraokeRubySpan, durations: [Int], vertical: Bool) -> [Block] {
        let end = min(line.syllables.count, span.firstSyllable + span.syllableCount)
        guard span.firstSyllable < end else { return [] }
        return (span.firstSyllable..<end).map { k in
            let text = assText(line.syllables[k].text)
            return Block(cs: durations[k], body: vertical ? verticalForms(text) : text)
        }
    }

    // MARK: 19d-2 Animation

    /// 19h: the events of all texts of one line. When they are too many together, ruby and the translation get less than the lyrics.
    private static func animated(
        _ parts: [(part: Part, margins: (left: Int, right: Int)?)], totalCs: Int, config: KaraokeRenderConfig, metrics: Metrics, isOverParticles: Bool
    ) -> [[(style: String, event: KaraokeAnimatedEvent)]] {
        func events(_ limit: (Part) -> Int) -> [[(style: String, event: KaraokeAnimatedEvent)]] {
            parts.map { part, margins in
                animated(part, totalCs: totalCs, margins: margins, config: config, metrics: metrics,
                         particleLimit: part.style == rubyStyle ? 0 : limit(part), eventLimit: limit(part), isOverParticles: isOverParticles)
            }
        }
        let limit = KaraokeAnimation.maxEventsPerLine
        var all = events { _ in limit }
        if all.reduce(0, { $0 + $1.count }) > limit {
            func weight(_ part: Part) -> Int { !part.isSung ? 1 : part.style == rubyStyle ? 2 : 6 }
            let whole = parts.reduce(0) { $0 + weight($1.part) }
            all = events { limit * weight($0) / max(1, whole) }
        }
        return onStage(all, parts, totalCs: totalCs, config: config, metrics: metrics, isOverParticles: isOverParticles)
    }

    /// 20e: adds the scene of the line, once for all of its texts. It stands around the Japanese text with all of its columns, or around
    /// Romaji without one, and only gets what the texts leave.
    private static func onStage(
        _ events: [[(style: String, event: KaraokeAnimatedEvent)]], _ parts: [(part: Part, margins: (left: Int, right: Int)?)], totalCs: Int, config: KaraokeRenderConfig, metrics m: Metrics,
        isOverParticles: Bool
    ) -> [[(style: String, event: KaraokeAnimatedEvent)]] {
        guard let staged = config.animation.staged, let style = [japaneseStyle, romajiStyle].first(where: { style in parts.contains { $0.part.style == style } }),
              let first = parts.firstIndex(where: { $0.part.style == style }) else { return events }
        let laid = parts.map { layout($0.part, totalCs: totalCs, margins: $0.margins, config: config, metrics: m) }, main = parts.indices.filter { parts[$0].part.style == style }, part = parts[first].part
        let stage = KaraokeSceneStage(
            staged, pieces: main.flatMap { laid[$0].layout.pieces }, box: main.reduce(.null) { $0.union(laid[$1].layout.box) }, texts: laid.map(\.layout.box), canvas: CGSize(width: m.width, height: m.height),
            fontSize: Double(part.size), durationMs: (totalCs + part.leads.inCs + part.leads.outCs) * 10, isVertical: laid[first].isVertical, plan: part.linePlace.scene
        )
        let room = KaraokeEventBudget.sceneRoom(staged, beside: events.reduce(0) { $0 + $1.count }), drawn = stage.events(limit: room, top: (parts.map(\.part.layer).max() ?? 0) + 3 + KaraokeLayerOrder.room(hasStage: true, hasParticles: isOverParticles))
        var events = events
        events[first] = drawn.below.map { (style, $0) } + events[first] + drawn.above.map { (style, $0) }
        return events
    }

    /// A text of a line at its place.
    struct LaidOut {
        var syllables: [KaraokeTimedText]
        var animation: KaraokeAnimation
        var layout: KaraokeLineLayout
        var point: CGPoint
        var alignment: String
        var isFixed: Bool
        var isVertical: Bool
    }

    /// 20e: where a text of the line is, and when each of its syllables is sung.
    private static func layout(_ part: Part, totalCs: Int, margins: (left: Int, right: Int)?, config: KaraokeRenderConfig, metrics m: Metrics) -> LaidOut {
        let totalCs = totalCs + part.leads.inCs + part.leads.outCs, lane = part.laneShift
        let syllables = part.companion == nil ? KaraokeTimedText.timeline(part.blocks.map { ($0.display, $0.cs) }, leadCs: part.leads.inCs + part.delayCs, totalCs: totalCs)
            : part.blocks.map { KaraokeTimedText(text: $0.display, startCs: totalCs / 2, endCs: totalCs / 2) }
        let isJapanese = part.style == japaneseStyle || part.style == rubyStyle, japanese = fontField(config.japaneseFontName), latin = fontField(config.romajiFontName)
        let measure = RenderedWidthMeasureConfig(
            fontName: isJapanese ? (japanese.isEmpty ? KaraokeRenderConfig().japaneseFontName : japanese) : latin, fontSize: Double(part.size),
            bold: config.isBold, italic: config.isItalic, playResX: m.width, playResY: m.height
        )
        let animation = part.isSung ? config.animation : part.companion.map { KaraokeAnimation(choreography: $0) } ?? config.animation.unsung
        let left = Double(margins?.left ?? m.marginX), right = max(left + 1, Double(m.width - (margins?.right ?? m.marginX)))
        func row(_ alignment: Int, _ x: Double, _ y: Double, _ span: ClosedRange<Double>, wraps: Bool) -> (KaraokeLineLayout, CGPoint) {
            (.horizontal(syllables, config: measure, alignment: alignment, span: span, y: y, wraps: wraps, hasLetters: animation.needsLetters, hasInk: animation.needsInk), CGPoint(x: x, y: y))
        }
        let layout: KaraokeLineLayout, point: CGPoint, alignment: String
        var isFixed = true, isVertical = false
        switch part.place {
        case .top:
            ((layout, point), alignment, isFixed) = (row(8, (left + right) / 2, Double(m.marginY) + lane, left...right, wraps: true), "", part.hasLanes)
        case .bottom:
            ((layout, point), alignment, isFixed) = (row(2, (left + right) / 2, Double(m.height - m.marginY) - lane, left...right, wraps: true), "", part.hasLanes)
        case .center(let x, let bottom):
            ((layout, point), alignment) = (row(2, Double(x), Double(bottom) - lane, Double(x)...Double(x), wraps: false), "\\an2")
        case .column(let x, let top):
            isVertical = true
            (layout, point, alignment) = (
                .vertical(syllables, config: measure, x: Double(x), top: Double(top), hasLetters: animation.needsLetters, hasInk: animation.needsInk), CGPoint(x: x, y: top), "\\an4"
            )
        case .columnCenter(let x, let y):
            isVertical = true
            let length = KaraokeLineLayout.vertical(syllables, config: measure, x: Double(x), top: 0).box.height
            (layout, point) = (
                .vertical(syllables, config: measure, x: Double(x), top: Double(y) - length / 2, hasLetters: animation.needsLetters, hasInk: animation.needsInk), CGPoint(x: x, y: y)
            )
            alignment = "\\an5"
        }
        return LaidOut(syllables: syllables, animation: animation, layout: layout, point: point, alignment: alignment, isFixed: isFixed, isVertical: isVertical)
    }

    /// The events of one text with its glow. The translation is not sung, so it only comes in and goes out with the others.
    /// - Parameters:
    ///   - particleLimit: 19g: how many events the shapes of this text may have.
    ///   - eventLimit: 19h: how many it may have in all.
    ///   - isOverParticles: 21i: whether anything of the song draws particles.
    static func animated(
        _ part: Part, totalCs: Int, margins: (left: Int, right: Int)?, config: KaraokeRenderConfig, metrics m: Metrics, particleLimit: Int, eventLimit: Int,
        isOverParticles: Bool
    ) -> [(style: String, event: KaraokeAnimatedEvent)] {
        let laid = layout(part, totalCs: totalCs, margins: margins, config: config, metrics: m), totalCs = totalCs + part.leads.inCs + part.leads.outCs, lane = part.laneShift
        let (syllables, animation, layout) = (laid.syllables, laid.animation, laid.layout)
        let splits = (part.isSung || part.companion != nil) && KaraokeLineAnimator.splits(animation, layout), text = part.isSung ? "" : part.blocks.map(\.display).joined()
        var looks = [KaraokeLineAnimator.Look(
            colors: KaraokeLineAnimator.colors(
                sung: part.isSung ? config.highlightColorHex : config.baseColorHex, next: config.baseColorHex, outline: config.outlineColorHex, glow: config.hasGlow ? config.glowColorHex : ""
            ),
            outline: m.outline, shadow: m.shadow, blur: 0, layer: part.layer
        )]
        let hasGlow = config.hasGlow && part.isSung
        if hasGlow { looks.insert(.init(outline: m.outline + m.glow / 2, shadow: 0, blur: m.glow, layer: 0), at: 0) }
        var animator = KaraokeLineAnimator(
            animation: animation, fill: config.tagStyle, durationCs: totalCs, box: part.curtain.map { layout.box.union($0.offsetBy(dx: 0, dy: -lane)) } ?? layout.box, isVertical: laid.isVertical,
            canvas: CGSize(width: m.width, height: m.height), fontSize: Double(part.size),
            tags: [part.tags].filter { !$0.isEmpty }, alignment: laid.alignment, seed: KaraokeDice.seed(part.blocks.map(\.display).joined()),
            particleLimit: particleLimit, eventLimit: eventLimit, splits: splits, place: part.linePlace
        )
        animator.preventsAutoWrap = !animation.isEmpty && !layout.hasSoftWrap
        if part.companion != nil { (animator.isSung, animator.plainText) = (false, text) }
        // 19n: ruby goes around the middle of its letters.
        animator.wholeBox = part.curtain?.offsetBy(dx: 0, dy: -lane)
        animator.sound = part.sound?.from(-part.leads.inCs * 10)
        (animator.drawsScene, animator.isOnStage, animator.isOverParticles) = (false, config.animation.staged != nil, isOverParticles)
        let events = animator.events(
            part.isSung || part.companion != nil ? syllables : [], layout: layout, anchor: .init(point: laid.point, isFixed: laid.isFixed), looks: looks
        )
        return zip(events, hasGlow ? [part.style + glowSuffix, part.style] : [part.style]).flatMap { events, style in
            events.map { event in
                var event = event
                if part.companion == nil { event.text += text }
                return (style, event)
            }
        }
    }

    // MARK: Styles and text safety

    static func styleLines(_ config: KaraokeRenderConfig, metrics m: Metrics) -> [String] {
        let highlight = styleColor(config.highlightColorHex, fallback: "&H00FFC85E")
        let base = styleColor(config.baseColorHex, fallback: "&H00FFFFFF")
        let outlineColor = styleColor(config.outlineColorHex, fallback: "&H00141414")
        let outline = String(format: "%.1f", m.outline)
        let shadow = String(format: "%.1f", m.shadow)
        let face = "\(config.isBold ? -1 : 0),\(config.isItalic ? -1 : 0)"
        let romajiFont = fontField(config.romajiFontName).isEmpty ? "Arial" : fontField(config.romajiFontName)
        let japaneseFont = config.layout.isVertical
            ? verticalFontName(config.japaneseFontName)
            : (fontField(config.japaneseFontName).isEmpty ? KaraokeRenderConfig().japaneseFontName : fontField(config.japaneseFontName))
        func style(_ name: String, _ font: String, _ size: Int, _ primary: String, _ alignment: Int) -> String {
            // PrimaryColour fills sung syllables; SecondaryColour shows them before the \k reaches them.
            "Style: \(name),\(font),\(size),\(primary),\(base),\(outlineColor),&H80000000,\(face),0,0,100,100,0,0,1,"
                + "\(outline),\(shadow),\(alignment),\(m.marginX),\(m.marginX),\(m.marginY),1"
        }
        // 19d: the glow is the same text in one color, blurred and in a layer below.
        func glow(_ name: String, _ font: String, _ size: Int, _ alignment: Int) -> String {
            let color = styleColor(config.glowColorHex, fallback: "&H00FFFFFF"), width = String(format: "%.1f", m.outline + m.glow / 2)
            return "Style: \(name)\(glowSuffix),\(font),\(size),\(color),\(color),\(color),&HFF000000,\(face),0,0,100,100,0,0,1,"
                + "\(width),0.0,\(alignment),\(m.marginX),\(m.marginX),\(m.marginY),1"
        }
        let glows = config.hasGlow ? [
            glow(romajiStyle, romajiFont, m.romajiSize, 8), glow(japaneseStyle, japaneseFont, m.japaneseSize, 2),
            glow(rubyStyle, japaneseFont, m.rubySize, 2),
        ] : []
        return [
            style(romajiStyle, romajiFont, m.romajiSize, highlight, 8),
            style(japaneseStyle, japaneseFont, m.japaneseSize, highlight, 2),
            style(rubyStyle, japaneseFont, m.rubySize, highlight, 2),
            style(translationStyle, romajiFont, m.translationSize, base, 2),
        ] + glows
    }

    static func styleColor(_ hex: String, fallback: String) -> String {
        guard let code = ASSExporter.assColorCode(fromHex: hex) else { return fallback }
        return "&H00" + code.dropFirst(2).dropLast()
    }

    /// Single line with control characters as spaces.
    static func singleLine(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator: scalars.append(" ")
            default: scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    static func fontField(_ text: String) -> String {
        singleLine(text).replacingOccurrences(of: ",", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// Lyric text can never open an override block or a line break.
    static func assText(_ text: String) -> String {
        singleLine(text)
            .replacingOccurrences(of: "\\", with: "＼")
            .replacingOccurrences(of: "{", with: "｛")
            .replacingOccurrences(of: "}", with: "｝")
    }

    /// Punctuation and brackets map to Unicode vertical presentation forms. `ー` and `〜` stay as they
    /// are: libass and VSFilter apply the font's `vert` substitution to `@` fonts.
    static let verticalMap: [Character: Character] = [
        "、": "︑", "。": "︒", "，": "︐", ",": "︐", "．": "︒", ".": "︒", "：": "︓", ":": "︓",
        "；": "︔", ";": "︔", "！": "︕", "!": "︕", "？": "︖", "?": "︖", "〖": "︗", "〗": "︘",
        "…": "︙", "‥": "︰", "—": "︱", "―": "︱", "–": "︲", "‐": "︲", "-": "︲", "＿": "︳", "_": "︳",
        "（": "︵", "(": "︵", "）": "︶", ")": "︶", "｛": "︷", "｝": "︸", "〔": "︹", "〕": "︺",
        "【": "︻", "】": "︼", "《": "︽", "》": "︾", "〈": "︿", "〉": "﹀", "「": "﹁", "」": "﹂",
        "『": "﹃", "』": "﹄", "［": "﹇", "[": "﹇", "］": "﹈", "]": "﹈", "“": "﹁", "”": "﹂",
        "‘": "﹃", "’": "﹄", " ": "　",
    ]
}

extension KaraokeEngine {
    /// S-057 source indices count sung lines. An empty line advances the stanza once, including for CRLF pastes.
    public static func lyricInputs(lyrics: String, translations: String = "") -> [WorkerKaraokeLyricInput] {
        let translated = translations.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var inputs: [WorkerKaraokeLyricInput] = []
        var stanza = 0
        var stanzaHasLines = false
        for raw in lyrics.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let text = raw.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else {
                if stanzaHasLines {
                    stanza += 1
                    stanzaHasLines = false
                }
                continue
            }
            stanzaHasLines = true
            let translation = translated.indices.contains(inputs.count) ? translated[inputs.count] : ""
            inputs.append(WorkerKaraokeLyricInput(text: text, translation: translation, stanza: stanza))
        }
        return inputs
    }

}
