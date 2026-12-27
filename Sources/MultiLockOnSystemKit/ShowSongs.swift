import Foundation

// MARK: - 21m (S-177) Unified Show Songs, Save Diff & Fix OP/ED Engine

/// Centisecond snapping helpers matching `KaraokeEngine.centiseconds(_:)`.
public enum ShowSongTiming: Sendable {
    /// Rounds a millisecond timestamp half-up to whole centiseconds (`cs`).
    public static func snapMsToCs(_ ms: Int) -> Int {
        KaraokeEngine.centiseconds(ms)
    }

    /// Snaps a millisecond timestamp to the nearest whole centisecond (`10 ms`).
    public static func snapMs(_ ms: Int) -> Int {
        snapMsToCs(ms) * 10
    }

    /// Snaps a signed millisecond delta to the nearest whole centisecond (`10 ms`).
    public static func snapDeltaMs(_ deltaMs: Int) -> Int {
        Int((Double(deltaMs) / 10.0).rounded()) * 10
    }
}

extension ThemeSlot {
    /// Parses a slot label such as `"OP1"`, `"OP"`, `"Opening 2"`, `"ED2"`, or `"Ending"`.
    public static func parse(label: String) -> ThemeSlot? {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let match = trimmed.wholeMatch(of: /(?:op|opening)\s*#?\s*(\d*)/.ignoresCase()) {
            let number = Int(match.output.1) ?? 1
            guard (1...1_000).contains(number) else { return nil }
            return ThemeSlot(.op, number)
        }
        if let match = trimmed.wholeMatch(of: /(?:ed|ending)\s*#?\s*(\d*)/.ignoresCase()) {
            let number = Int(match.output.1) ?? 1
            guard (1...1_000).contains(number) else { return nil }
            return ThemeSlot(.ed, number)
        }
        return nil
    }
}

/// Optional acoustic fingerprint attached to one `ThemeSlot` inside `ShowSeries`.
public struct ShowSongAudioSignature: Codable, Hashable, Identifiable, Sendable {
    public var slot: ThemeSlot
    public var signature: AcousticThemeSignature

    public var id: ThemeSlot { slot }

    public init(slot: ThemeSlot, signature: AcousticThemeSignature) {
        self.slot = slot
        self.signature = signature
    }
}

/// Saved karaoke timing, style, animation (preserving `21g` independent `hasGuide` and `PopOffFallConfig`),
/// and optional Song Block for one `ThemeSlot` inside `ShowSeries`.
/// All line offsets are stored relative to song start (`0 cs`) in whole hundredths of a second (`cs`).
public struct ShowSongKaraokeBundle: Codable, Equatable, Identifiable, Sendable {
    /// One Sub Review cue's saved karaoke timing relative to the song's start.
    public struct CueTiming: Codable, Equatable, Hashable, Sendable {
        public var lineIndex: Int?
        public var relativeStartCs: Int
        public var relativeEndCs: Int
        public var text: String
        public var song: SongTag
        public var zone: ZoneKind
        public var karaoke: CueKaraoke

        public init(
            lineIndex: Int? = nil,
            relativeStartCs: Int,
            relativeEndCs: Int,
            text: String,
            song: SongTag = SongTag(),
            zone: ZoneKind = .bottom,
            karaoke: CueKaraoke
        ) {
            self.lineIndex = lineIndex
            self.relativeStartCs = max(0, relativeStartCs)
            self.relativeEndCs = max(self.relativeStartCs + 1, relativeEndCs)
            self.text = text
            self.song = song
            self.zone = zone
            self.karaoke = karaoke
        }
    }

    /// One Karaoke-page `KaraokeLine` stored relative to the song's start, preserving `KaraokeLine.leadCs`
    /// and exact centisecond syllable durations.
    public struct PageLine: Codable, Equatable, Sendable {
        public var relativeStartCs: Int
        public var relativeEndCs: Int
        public var line: KaraokeLine

        public init(relativeStartCs: Int, relativeEndCs: Int, line: KaraokeLine) {
            let startCs = max(0, relativeStartCs)
            let endCs = max(startCs + 1, relativeEndCs)
            var normalized = line
            normalized.startMs = startCs * 10
            normalized.endMs = endCs * 10
            self.relativeStartCs = startCs
            self.relativeEndCs = endCs
            self.line = normalized
        }
    }

    public var slot: ThemeSlot
    public var savedAt: Date
    public var sourceEpisodeID: UUID?
    public var sourceEpisodeTitle: String?
    public var renderConfig: KaraokeRenderConfig?
    public var style: KaraokeStyle?
    public var cueTimings: [CueTiming]
    public var pageLines: [PageLine]
    public var songBlock: ImportedKaraokeBlock?
    public var beatGrid: KaraokeBeatGrid?

    public var id: ThemeSlot { slot }

    public var isEmpty: Bool {
        cueTimings.isEmpty && pageLines.isEmpty && songBlock == nil
    }

    public var effectiveAnimation: KaraokeAnimation {
        if let anim = renderConfig?.animation, !anim.isEmpty { return anim }
        if let anim = style?.animation, !anim.isEmpty { return anim }
        if let anim = cueTimings.first(where: { !$0.karaoke.animation.isEmpty })?.karaoke.animation { return anim }
        return .none
    }

    public var hasGuide: Bool {
        renderConfig?.animation.hasGuide == true
            || style?.animation.hasGuide == true
            || cueTimings.contains { $0.karaoke.animation.hasGuide }
    }

    public var popOff: PopOffFallConfig? {
        renderConfig?.animation.popOff
            ?? style?.animation.popOff
            ?? cueTimings.lazy.compactMap(\.karaoke.animation.popOff).first
    }

    public var timedLineCount: Int {
        max(cueTimings.count, max(pageLines.count, songBlock?.lines.count ?? 0))
    }

    public var durationCs: Int {
        let cueMax = cueTimings.map(\.relativeEndCs).max() ?? 0
        let pageMax = pageLines.map(\.relativeEndCs).max() ?? 0
        let blockMax = songBlock.map { max(0, ShowSongTiming.snapMsToCs($0.endMs) - ShowSongTiming.snapMsToCs(SeasonThemeTemplateEngine.start(of: $0))) } ?? 0
        return max(cueMax, max(pageMax, blockMax))
    }

    public init(
        slot: ThemeSlot,
        savedAt: Date = .now,
        sourceEpisodeID: UUID? = nil,
        sourceEpisodeTitle: String? = nil,
        renderConfig: KaraokeRenderConfig? = nil,
        style: KaraokeStyle? = nil,
        cueTimings: [CueTiming] = [],
        pageLines: [PageLine] = [],
        songBlock: ImportedKaraokeBlock? = nil,
        beatGrid: KaraokeBeatGrid? = nil
    ) {
        self.slot = slot
        self.savedAt = savedAt
        self.sourceEpisodeID = sourceEpisodeID
        self.sourceEpisodeTitle = sourceEpisodeTitle
        self.renderConfig = renderConfig
        self.style = style
        self.cueTimings = cueTimings
        self.pageLines = pageLines
        self.songBlock = songBlock
        self.beatGrid = beatGrid
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slot = try c.decode(ThemeSlot.self, forKey: .slot)
        savedAt = (try? c.decodeIfPresent(Date.self, forKey: .savedAt)) ?? .distantPast
        sourceEpisodeID = try? c.decodeIfPresent(UUID.self, forKey: .sourceEpisodeID)
        sourceEpisodeTitle = try? c.decodeIfPresent(String.self, forKey: .sourceEpisodeTitle)
        renderConfig = try? c.decodeIfPresent(KaraokeRenderConfig.self, forKey: .renderConfig)
        style = try? c.decodeIfPresent(KaraokeStyle.self, forKey: .style)
        cueTimings = (try? c.decodeIfPresent([CueTiming].self, forKey: .cueTimings)) ?? []
        pageLines = (try? c.decodeIfPresent([PageLine].self, forKey: .pageLines)) ?? []
        songBlock = try? c.decodeIfPresent(ImportedKaraokeBlock.self, forKey: .songBlock)
        beatGrid = try? c.decodeIfPresent(KaraokeBeatGrid.self, forKey: .beatGrid)
    }

    // MARK: Builders

    /// Builds a centisecond-snapped karaoke bundle from Karaoke page state (document, render config,
    /// optional Song Block, and optional beat grid).
    public static func fromKaraokePage(
        slot: ThemeSlot,
        document: KaraokeDocument?,
        renderConfig: KaraokeRenderConfig,
        songBlock: ImportedKaraokeBlock? = nil,
        cueTimings: [CueTiming] = [],
        beatGrid: KaraokeBeatGrid? = nil,
        sourceEpisodeID: UUID? = nil,
        sourceEpisodeTitle: String? = nil,
        savedAt: Date = .now
    ) -> ShowSongKaraokeBundle? {
        let sortedLines = (document?.lines ?? []).filter { $0.endMs > $0.startMs }.sorted { ($0.startMs, $0.index) < ($1.startMs, $1.index) }
        guard !sortedLines.isEmpty || songBlock != nil || !cueTimings.isEmpty else { return nil }

        let originMs: Int = {
            if let firstLine = sortedLines.first?.startMs { return firstLine }
            if let block = songBlock { return SeasonThemeTemplateEngine.start(of: block) }
            return document?.songStartMs ?? 0
        }()
        let originCs = ShowSongTiming.snapMsToCs(originMs)

        let relativePages: [PageLine] = sortedLines.enumerated().map { idx, line in
            let relStartCs = max(0, ShowSongTiming.snapMsToCs(line.startMs) - originCs)
            let relEndCs = max(relStartCs + 1, ShowSongTiming.snapMsToCs(line.endMs) - originCs)
            var copy = line
            copy.index = idx
            // Preserve exact leadCs and whole-centisecond syllable durations.
            copy.leadCs = line.leadCs.flatMap { $0 > 0 ? $0 : nil }
            return PageLine(relativeStartCs: relStartCs, relativeEndCs: relEndCs, line: copy)
        }

        let normalizedBlock: ImportedKaraokeBlock? = songBlock.map { block in
            let snappedStart = ShowSongTiming.snapMs(SeasonThemeTemplateEngine.start(of: block))
            return SeasonThemeTemplateEngine.carried(block, toStartMs: snappedStart, offsetMs: 0)
        }

        let relativeBeatGrid = beatGrid?.moved(byMs: Double(-originCs * 10))
        return ShowSongKaraokeBundle(
            slot: slot,
            savedAt: savedAt,
            sourceEpisodeID: sourceEpisodeID,
            sourceEpisodeTitle: sourceEpisodeTitle,
            renderConfig: renderConfig,
            style: renderConfig.style(named: slot.title),
            cueTimings: cueTimings,
            pageLines: relativePages,
            songBlock: normalizedBlock,
            beatGrid: relativeBeatGrid
        )
    }

    /// Builds a centisecond-snapped karaoke bundle from Sub Review cues and an optional Song Block.
    public static func fromSubReviewCues(
        slot: ThemeSlot,
        songStartMs: Int,
        timedCues: [(lineIndex: Int?, startMs: Int, endMs: Int, text: String, song: SongTag, zone: ZoneKind, karaoke: CueKaraoke)],
        songBlock: ImportedKaraokeBlock? = nil,
        sourceEpisodeID: UUID? = nil,
        sourceEpisodeTitle: String? = nil,
        savedAt: Date = .now
    ) -> ShowSongKaraokeBundle? {
        guard !timedCues.isEmpty || songBlock != nil else { return nil }
        let originCs = ShowSongTiming.snapMsToCs(songStartMs)
        let timings: [CueTiming] = timedCues.map { item in
            let relStart = max(0, ShowSongTiming.snapMsToCs(item.startMs) - originCs)
            let relEnd = max(relStart + 1, ShowSongTiming.snapMsToCs(item.endMs) - originCs)
            return CueTiming(
                lineIndex: item.lineIndex,
                relativeStartCs: relStart,
                relativeEndCs: relEnd,
                text: item.text,
                song: item.song,
                zone: item.zone,
                karaoke: item.karaoke
            )
        }
        let normalizedBlock: ImportedKaraokeBlock? = songBlock.map { block in
            let snappedStart = ShowSongTiming.snapMs(SeasonThemeTemplateEngine.start(of: block))
            return SeasonThemeTemplateEngine.carried(block, toStartMs: snappedStart, offsetMs: 0)
        }
        return ShowSongKaraokeBundle(
            slot: slot,
            savedAt: savedAt,
            sourceEpisodeID: sourceEpisodeID,
            sourceEpisodeTitle: sourceEpisodeTitle,
            renderConfig: nil,
            style: timings.first?.karaoke.style,
            cueTimings: timings,
            pageLines: [],
            songBlock: normalizedBlock,
            beatGrid: nil
        )
    }

    // MARK: Shifting (Whole-Centisecond Precision)

    /// Shifts saved Karaoke-page lines to `startMs + offsetMs`, snapped cleanly to whole centiseconds
    /// while preserving every syllable's exact `durationCs` and `KaraokeLine.leadCs`.
    public func shiftedPageLines(toStartMs startMs: Int, offsetMs: Int = 0) -> [KaraokeLine] {
        let originCs = ShowSongTiming.snapMsToCs(max(0, startMs + offsetMs))
        return pageLines.enumerated().map { idx, entry in
            var copy = entry.line
            copy.index = idx
            copy.startMs = (originCs + entry.relativeStartCs) * 10
            copy.endMs = (originCs + entry.relativeEndCs) * 10
            copy.leadCs = entry.line.leadCs.flatMap { $0 > 0 ? $0 : nil }
            return copy
        }
    }

    /// Reuses `SeasonThemeTemplateEngine.carried(_:toStartMs:offsetMs:)` with whole-centisecond snapping.
    public func shiftedSongBlock(toStartMs startMs: Int, offsetMs: Int = 0) -> ImportedKaraokeBlock? {
        guard var block = songBlock else { return nil }
        let blockOrigin = SeasonThemeTemplateEngine.start(of: block)
        let snappedBlockOrigin = ShowSongTiming.snapMs(blockOrigin)
        if blockOrigin != snappedBlockOrigin {
            block.shift(byMs: snappedBlockOrigin - blockOrigin)
        }
        let snappedTarget = ShowSongTiming.snapMs(max(0, startMs + offsetMs))
        return SeasonThemeTemplateEngine.carried(block, toStartMs: snappedTarget, offsetMs: 0)
    }

    /// Shifts the saved beat grid to `startMs + offsetMs` (snapped to whole centiseconds).
    public func shiftedBeatGrid(toStartMs startMs: Int, offsetMs: Int = 0) -> KaraokeBeatGrid? {
        guard let beatGrid else { return nil }
        let snappedStart = ShowSongTiming.snapMs(max(0, startMs + offsetMs))
        return beatGrid.moved(byMs: Double(snappedStart))
    }

    /// Resolves a centisecond-snapped `CueKaraoke` for one song line at its placed times in a target episode.
    /// Preserves `leadCs`, syllable `durationCs`, `tagStyle`, `style`, `21g` independent `hasGuide`, and `PopOffFallConfig`.
    public func cueKaraoke(
        forLineIndex lineIndex: Int?,
        text: String,
        placedStartMs: Int,
        placedEndMs: Int,
        songStartMs: Int,
        offsetMs: Int = 0,
        splitsMorae: Bool = true
    ) -> CueKaraoke? {
        let snappedStartMs = ShowSongTiming.snapMs(placedStartMs)
        let snappedEndMs = max(snappedStartMs + 10, ShowSongTiming.snapMs(placedEndMs))
        let targetKey = KaraokeCueImport.normalizedMatchKey(text)

        // 1. Direct match from saved Sub Review CueTimings.
        if let lineIndex,
           let direct = cueTimings.first(where: { $0.lineIndex == lineIndex && $0.karaoke.fits(text) }) {
            return direct.karaoke
        }
        if let byText = cueTimings.first(where: { $0.karaoke.fits(text) }) {
            return byText.karaoke
        }
        if !targetKey.isEmpty,
           let byNormalized = cueTimings.first(where: { KaraokeCueImport.normalizedMatchKey($0.text) == targetKey }) {
            let resolvedStyle = byNormalized.karaoke.style
            let tag = byNormalized.karaoke.tagStyle
            let parts = KaraokeSyllabifier.split(text, splitsMorae: splitsMorae)
            let sung = byNormalized.karaoke.syllables.map(\.durationCs)
            if !parts.isEmpty, sung.reduce(0, +) > 0 {
                let durations = KaraokeCueImport.durations(sung, over: parts.count)
                let syllables = zip(parts, durations).map { CueKaraoke.Syllable(text: $0, durationCs: $1) }
                var rebuilt = CueKaraoke(leadCs: byNormalized.karaoke.leadCs, syllables: syllables, tagStyle: tag, style: resolvedStyle)
                rebuilt.sound = byNormalized.karaoke.sound
                return rebuilt
            }
        }

        // 2. Convert from shifted Karaoke-page lines (preserving leadCs, syllable durationCs, style & 21g animation).
        let shiftedPages = shiftedPageLines(toStartMs: songStartMs, offsetMs: offsetMs)
        guard !shiftedPages.isEmpty else { return nil }
        let matchedPage: KaraokeLine? = shiftedPages.first { line in
            let jpKey = KaraokeCueImport.normalizedMatchKey(line.japanese)
            let romajiKey = KaraokeCueImport.normalizedMatchKey(line.romaji)
            let rawKey = KaraokeCueImport.normalizedMatchKey(line.text)
            return !targetKey.isEmpty && (targetKey == jpKey || targetKey == romajiKey || targetKey == rawKey)
        } ?? shiftedPages.first { line in
            let common = min(line.endMs, snappedEndMs) - max(line.startMs, snappedStartMs)
            return common > 0 && common * 2 >= min(line.endMs - line.startMs, snappedEndMs - snappedStartMs)
        }
        guard let pageLine = matchedPage else { return nil }
        let resolvedStyle = style ?? renderConfig?.style(named: slot.title) ?? KaraokeStyle()
        let tag = renderConfig?.tagStyle ?? .kf
        return KaraokeCueImport.karaoke(
            for: text,
            startMs: snappedStartMs,
            endMs: snappedEndMs,
            from: pageLine,
            tagStyle: tag,
            style: resolvedStyle,
            splitsMorae: splitsMorae
        )
    }

    /// Reconstructs a `KaraokeDocument` shifted to `startMs + offsetMs` (whole centiseconds) when `pageLines` exist.
    public func shiftedDocument(toStartMs startMs: Int, offsetMs: Int = 0) -> KaraokeDocument? {
        let lines = shiftedPageLines(toStartMs: startMs, offsetMs: offsetMs)
        guard !lines.isEmpty else { return nil }
        let firstMs = lines.map(\.startMs).min() ?? ShowSongTiming.snapMs(max(0, startMs + offsetMs))
        let lastMs = lines.map(\.endMs).max() ?? firstMs
        return KaraokeDocument(
            requestedCutMode: .tvSize,
            detectedCutMode: .tvSize,
            resolvedCutMode: .tvSize,
            lyricsCoverage: .tvSize,
            detectionConfidence: 1.0,
            detectionReason: "Loaded from Show Songs (\(slot.title))",
            songStartMs: firstMs,
            songEndMs: lastMs,
            sourceLineCount: lines.count,
            selectedLineIndices: lines.map(\.sourceIndex),
            asrAnchoredLineCount: lines.count { $0.timingSource == .aligned || $0.timingSource == .asrSegment || $0.timingSource == .asrWords },
            romanizationBackend: "saved",
            warnings: [],
            lines: lines
        )
    }
}

// MARK: - Unified Show Song Projection & Lossless Migration

/// Summary of a Song Block living inside one episode of a show, surfaced inside **Songs**.
public struct ShowSongEpisodeBlockRef: Equatable, Identifiable, Sendable {
    public var id: String { "\(episodeID.uuidString)-\(blockID.uuidString)" }
    public var episodeID: UUID
    public var episodeTitle: String
    public var blockID: UUID
    public var blockName: String
    public var section: SongSection
    public var inferredSlot: ThemeSlot?
    public var lineCount: Int
    public var fxRowCount: Int
    public var startMs: Int
    public var endMs: Int
    public var block: ImportedKaraokeBlock

    public init(
        episodeID: UUID,
        episodeTitle: String,
        block: ImportedKaraokeBlock,
        inferredSlot: ThemeSlot?
    ) {
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.blockID = block.id
        self.blockName = block.name
        self.section = block.section
        self.inferredSlot = inferredSlot
        self.lineCount = block.lines.count
        self.fxRowCount = block.effects.count
        self.startMs = block.startMs
        self.endMs = block.endMs
        self.block = block
    }
}

/// Consolidated view of one show song under `ShowSeries` + `ThemeSlot`, surfacing all legacy sources
/// (`SeasonThemeTemplate`, `SeasonSongMarks`, `ThemeLyrics`, `AcousticThemeSignature`, `.ass` chapter
/// automation templates, and episode Song Blocks) with zero data loss.
public struct ShowSong: Equatable, Identifiable, Sendable {
    public var slot: ThemeSlot
    public var label: String
    public var title: String
    public var artist: String?
    public var episodes: [EpisodeSpan]
    public var lyrics: ThemeLyrics
    /// Direct `SeasonThemeTemplate` stored in `ShowSeries.templates`.
    public var template: SeasonThemeTemplate?
    /// Saved karaoke bundle stored in `ShowSeries.karaokeBundles`.
    public var karaokeBundle: ShowSongKaraokeBundle?
    /// Acoustic audio signature (from `ShowSeries.audioSignatures` or surfaced from legacy `ZGMFXLocalStore`).
    public var audioSignature: AcousticThemeSignature?
    /// True when `audioSignature` was surfaced from legacy `signatures.json` rather than `ShowSeries`.
    public var audioSignatureIsLegacy: Bool
    /// Local chapter automation `.ass` template path (`openingTemplateASSPath`, `endingTemplateASSPath`, or per-slot).
    public var assTemplatePath: String?
    /// Legacy `SeasonSongMark` records surfaced from `ShowPreset.seasonSongMarks`.
    public var legacyMarks: [SeasonSongMark]
    /// Episode Song Blocks matching this slot, surfaced from queued episodes.
    public var episodeSongBlocks: [ShowSongEpisodeBlockRef]

    public var id: ThemeSlot { slot }

    public var hasLyrics: Bool { !lyrics.isEmpty }
    public var hasSavedKaraoke: Bool { karaokeBundle.map { !$0.isEmpty } ?? false }
    public var hasAudioSignature: Bool { audioSignature != nil }
    public var hasASSTemplate: Bool { !(assTemplatePath?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) }

    /// The best available timed template for Fix OP/ED: direct `SeasonThemeTemplate`, else losslessly migrated
    /// from a legacy `SeasonSongMark`, else synthesized from `karaokeBundle` (page lines or Song Block),
    /// else from a surfaced episode Song Block.
    public var effectiveTemplate: SeasonThemeTemplate? {
        if let template, !template.lines.isEmpty { return template }
        if let mark = legacyMarks.max(by: { ($0.lines.count, $0.savedAt) < ($1.lines.count, $1.savedAt) }),
           let migrated = ShowSongMigration.template(from: mark, slot: slot) {
            return migrated
        }
        if let bundle = karaokeBundle,
           let synthesized = ShowSongMigration.template(from: bundle) {
            return synthesized
        }
        if let blockRef = episodeSongBlocks.first,
           let synthesized = ShowSongMigration.template(from: blockRef.block, slot: slot, episodeID: blockRef.episodeID, episodeTitle: blockRef.episodeTitle) {
            return synthesized
        }
        return nil
    }

    public var hasTimedLines: Bool { effectiveTemplate != nil }
    public var lineCount: Int { effectiveTemplate?.lines.count ?? 0 }
    public var durationMs: Int { effectiveTemplate?.durationMs ?? ((karaokeBundle?.durationCs ?? 0) * 10) }

    /// True if overwriting this slot should show a diff preview and ask before overwriting.
    public var isOccupied: Bool {
        hasLyrics || template != nil || hasSavedKaraoke || !legacyMarks.isEmpty
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? slot.title : trimmed
    }

    public init(
        slot: ThemeSlot,
        label: String,
        title: String,
        artist: String? = nil,
        episodes: [EpisodeSpan] = [],
        lyrics: ThemeLyrics = ThemeLyrics(),
        template: SeasonThemeTemplate? = nil,
        karaokeBundle: ShowSongKaraokeBundle? = nil,
        audioSignature: AcousticThemeSignature? = nil,
        audioSignatureIsLegacy: Bool = false,
        assTemplatePath: String? = nil,
        legacyMarks: [SeasonSongMark] = [],
        episodeSongBlocks: [ShowSongEpisodeBlockRef] = []
    ) {
        self.slot = slot
        self.label = label
        self.title = title
        self.artist = artist
        self.episodes = episodes
        self.lyrics = lyrics
        self.template = template
        self.karaokeBundle = karaokeBundle
        self.audioSignature = audioSignature
        self.audioSignatureIsLegacy = audioSignatureIsLegacy
        self.assTemplatePath = assTemplatePath
        self.legacyMarks = legacyMarks
        self.episodeSongBlocks = episodeSongBlocks
    }
}

/// Pure lossless migration and catalog builders uniting all legacy OP/ED sources onto `ShowSeries` + `ThemeSlot`.
public enum ShowSongMigration: Sendable {
    /// Whether `text` contains Japanese kana or CJK ideographs.
    public static func containsJapaneseScript(_ text: String) -> Bool {
        SubtitleQCLinter.hasJapaneseLetters(text)
    }

    /// Losslessly converts a legacy `SeasonSongMark` into a `SeasonThemeTemplate` for `slot`.
    public static func template(from mark: SeasonSongMark, slot: ThemeSlot) -> SeasonThemeTemplate? {
        let section: SongSection = mark.kind == .opening ? .op : .ed
        let resolvedSlot = slot.section == .none ? ThemeSlot(section, max(1, slot.number)) : slot
        let lines = mark.lines
            .filter { $0.durationMs > 0 && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.offsetMs < $1.offsetMs }
            .map { line in
                SeasonThemeLine(
                    relativeStart: line.offsetMs,
                    relativeEnd: line.offsetMs + line.durationMs,
                    text: line.text,
                    song: SongTag(section: resolvedSlot.section, isKaraoke: KaraokeCueImport.isRomaji(line.text))
                )
            }
        guard !lines.isEmpty else { return nil }
        let base = lines[0].relativeStart
        let normalized = base == 0 ? lines : lines.map { line in
            var copy = line
            copy.relativeStart = max(0, line.relativeStart - base)
            copy.relativeEnd = max(copy.relativeStart + 1, line.relativeEnd - base)
            return copy
        }
        return SeasonThemeTemplate(
            slot: resolvedSlot,
            episodeID: mark.episodeID,
            episodeTitle: mark.episodeTitle,
            episodeNumber: EpisodeNumberParser.number(in: mark.episodeTitle),
            lines: normalized,
            savedAt: mark.savedAt
        )
    }

    /// Synthesizes a `SeasonThemeTemplate` from a saved `ShowSongKaraokeBundle` (cue timings, page lines, or Song Block).
    public static func template(from bundle: ShowSongKaraokeBundle) -> SeasonThemeTemplate? {
        let epID = bundle.sourceEpisodeID ?? UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
        let epTitle = bundle.sourceEpisodeTitle ?? bundle.slot.title

        if !bundle.cueTimings.isEmpty {
            let lines = bundle.cueTimings
                .sorted { ($0.relativeStartCs, $0.zone == .top ? 0 : 1) < ($1.relativeStartCs, $1.zone == .top ? 0 : 1) }
                .map { item in
                    SeasonThemeLine(
                        relativeStart: item.relativeStartCs * 10,
                        relativeEnd: item.relativeEndCs * 10,
                        text: item.text,
                        song: item.song.section == .none ? SongTag(section: bundle.slot.section, isKaraoke: true) : item.song,
                        zone: item.zone
                    )
                }
            return SeasonThemeTemplate(
                slot: bundle.slot, episodeID: epID, episodeTitle: epTitle,
                episodeNumber: EpisodeNumberParser.number(in: epTitle), lines: lines, savedAt: bundle.savedAt, isExplicitlySaved: true
            )
        }

        if !bundle.pageLines.isEmpty {
            var lines: [SeasonThemeLine] = []
            for entry in bundle.pageLines.sorted(by: { $0.relativeStartCs < $1.relativeStartCs }) {
                let start = entry.relativeStartCs * 10
                let end = entry.relativeEndCs * 10
                let sungText = entry.line.romaji.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? entry.line.japanese : entry.line.romaji
                if !sungText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lines.append(SeasonThemeLine(
                        relativeStart: start, relativeEnd: end, text: sungText,
                        song: SongTag(section: bundle.slot.section, isKaraoke: true), zone: .top
                    ))
                }
                let translation = entry.line.translation.trimmingCharacters(in: .whitespacesAndNewlines)
                if !translation.isEmpty && translation != KaraokeCueBlock.noTranslation {
                    lines.append(SeasonThemeLine(
                        relativeStart: start, relativeEnd: end, text: translation,
                        song: SongTag(section: bundle.slot.section, isKaraoke: false), zone: .bottom
                    ))
                }
            }
            guard !lines.isEmpty else { return nil }
            return SeasonThemeTemplate(
                slot: bundle.slot, episodeID: epID, episodeTitle: epTitle,
                episodeNumber: EpisodeNumberParser.number(in: epTitle), lines: lines, savedAt: bundle.savedAt, isExplicitlySaved: true
            )
        }

        if let block = bundle.songBlock {
            return template(from: block, slot: bundle.slot, episodeID: epID, episodeTitle: epTitle, savedAt: bundle.savedAt)
        }
        return nil
    }

    /// Synthesizes a `SeasonThemeTemplate` from an `ImportedKaraokeBlock` Song Block for a target `ThemeSlot`.
    public static func template(
        from block: ImportedKaraokeBlock,
        slot: ThemeSlot,
        episodeID: UUID,
        episodeTitle: String,
        savedAt: Date = .now
    ) -> SeasonThemeTemplate? {
        guard var base = SeasonThemeTemplateEngine.theme(
            of: block, episodeID: episodeID, episodeTitle: episodeTitle,
            episodeNumber: EpisodeNumberParser.number(in: episodeTitle)
        ) else { return nil }
        base.slot = slot
        base.savedAt = savedAt
        base.lines = base.lines.map { line in
            var copy = line
            copy.song = SongTag(section: slot.section, isKaraoke: true)
            return copy
        }
        return base
    }

    /// Infers a `ThemeSlot` for a Song Block from its name (`"OP 2"`, `"ED1"`), section, and optional episode assignment.
    public static func inferredSlot(
        for block: ImportedKaraokeBlock,
        episodeAssignment: (SongSection) -> ThemeSlot? = { _ in nil }
    ) -> ThemeSlot? {
        if let parsed = ThemeSlot.parse(label: block.name) { return parsed }
        if block.section != .none {
            return episodeAssignment(block.section) ?? ThemeSlot(block.section, 1)
        }
        return nil
    }

    /// Losslessly consolidates legacy `SeasonSongMarks`, `AcousticThemeSignature`s, and optional episode
    /// `ImportedKaraokeBlock` Song Blocks into `ShowSeries` without overwriting any existing saved data.
    /// Idempotent: calling twice yields the exact same `ShowSeries`.
    public static func consolidate(
        series: ShowSeries,
        marks: SeasonSongMarks = .empty,
        legacySignatures: [AcousticThemeSignature] = [],
        episodeSongBlocks: [ShowSongEpisodeBlockRef] = []
    ) -> ShowSeries {
        var result = series

        // 1. Migrate legacy SeasonSongMarks into slots lacking a template (never clobbering existing templates/karaoke).
        for mark in marks.marks {
            let section: SongSection = mark.kind == .opening ? .op : .ed
            let slot = ThemeSlot(section, 1)
            if result.template(slot) == nil, let migrated = template(from: mark, slot: slot) {
                result.setTemplate(migrated, for: slot)
            }
        }

        // 2. Migrate legacy AcousticThemeSignatures whose labels map to a ThemeSlot.
        for signature in legacySignatures {
            guard let slot = ThemeSlot.parse(label: signature.label) else { continue }
            if result.audioSignature(slot) == nil {
                result.setAudioSignature(signature, for: slot)
            }
        }

        // 3. Migrate unattached Song Blocks into slots lacking a saved karaoke bundle.
        for ref in episodeSongBlocks {
            guard let slot = ref.inferredSlot, result.karaokeBundle(slot) == nil else { continue }
            if let bundle = ShowSongKaraokeBundle.fromSubReviewCues(
                slot: slot,
                songStartMs: SeasonThemeTemplateEngine.start(of: ref.block),
                timedCues: [],
                songBlock: ref.block,
                sourceEpisodeID: ref.episodeID,
                sourceEpisodeTitle: ref.episodeTitle
            ) {
                result.setKaraokeBundle(bundle, for: slot)
            }
        }

        return result
    }
}

/// Builds the complete list of unified `ShowSong`s for a `ShowPreset`, surfacing every legacy source
/// with zero data loss.
public enum ShowSongCatalog: Sendable {
    public struct Result: Equatable, Sendable {
        public var songs: [ShowSong]
        /// Any legacy `AcousticThemeSignature` whose label did not map to an `OP#` / `ED#` slot.
        public var unmatchedSignatures: [AcousticThemeSignature]

        public init(songs: [ShowSong] = [], unmatchedSignatures: [AcousticThemeSignature] = []) {
            self.songs = songs
            self.unmatchedSignatures = unmatchedSignatures
        }
    }

    public static func build(
        series: ShowSeries,
        marks: SeasonSongMarks = .empty,
        legacySignatures: [AcousticThemeSignature] = [],
        openingTemplatePath: String? = nil,
        endingTemplatePath: String? = nil,
        perSlotTemplatePaths: [String: String] = [:],
        episodeSongBlocks: [ShowSongEpisodeBlockRef] = []
    ) -> Result {
        // Group legacy signatures by parsed slot; preserve any custom-labeled signature in `unmatchedSignatures`.
        var legacySigBySlot: [ThemeSlot: AcousticThemeSignature] = [:]
        var unmatched: [AcousticThemeSignature] = []
        for sig in legacySignatures {
            if let slot = ThemeSlot.parse(label: sig.label) {
                legacySigBySlot[slot] = sig
            } else {
                unmatched.append(sig)
            }
        }

        // Group legacy marks by slot (OP -> OP1, ED -> ED1, or episode's assigned slot when known).
        var marksBySlot: [ThemeSlot: [SeasonSongMark]] = [:]
        for mark in marks.marks {
            let section: SongSection = mark.kind == .opening ? .op : .ed
            let epNum = EpisodeNumberParser.number(in: mark.episodeTitle)
            let assigned = series.theme(section, fileName: mark.episodeTitle, episode: epNum).slot
            let slot = assigned ?? ThemeSlot(section, 1)
            marksBySlot[slot, default: []].append(mark)
        }

        // Group episode Song Blocks by inferred slot.
        var blocksBySlot: [ThemeSlot: [ShowSongEpisodeBlockRef]] = [:]
        for ref in episodeSongBlocks {
            if let slot = ref.inferredSlot {
                blocksBySlot[slot, default: []].append(ref)
            }
        }

        // Collect all slots across all sources.
        var slotsBySection: [SongSection: Set<Int>] = [
            .op: Set(series.slotNumbers(.op)),
            .ed: Set(series.slotNumbers(.ed)),
        ]
        for slot in legacySigBySlot.keys { slotsBySection[slot.section, default: []].insert(slot.number) }
        for slot in marksBySlot.keys { slotsBySection[slot.section, default: []].insert(slot.number) }
        for slot in blocksBySlot.keys { slotsBySection[slot.section, default: []].insert(slot.number) }
        for key in perSlotTemplatePaths.keys {
            if let slot = ThemeSlot.parse(label: key) { slotsBySection[slot.section, default: []].insert(slot.number) }
        }
        if !(openingTemplatePath?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            slotsBySection[.op, default: []].insert(1)
        }
        if !(endingTemplatePath?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            slotsBySection[.ed, default: []].insert(1)
        }

        let orderedSlots: [ThemeSlot] = [SongSection.op, .ed].flatMap { section in
            (slotsBySection[section] ?? [1]).sorted().map { ThemeSlot(section, $0) }
        }

        let songs: [ShowSong] = orderedSlots.map { slot in
            let theme = series.themes[slot]
            let template = series.template(slot)
            let karaoke = series.karaokeBundle(slot)
            let seriesSig = series.audioSignature(slot)
            let legacySig = legacySigBySlot[slot]
            let assPath: String? = {
                if slot == ThemeSlot(.op, 1) { return openingTemplatePath ?? perSlotTemplatePaths[slot.title] }
                if slot == ThemeSlot(.ed, 1) { return endingTemplatePath ?? perSlotTemplatePaths[slot.title] }
                return perSlotTemplatePaths[slot.title]
            }()
            let countInSection = slotsBySection[slot.section]?.count ?? 1
            let label = countInSection > 1 ? slot.title : slot.section.shortTitle
            return ShowSong(
                slot: slot,
                label: label,
                title: theme?.title ?? slot.title,
                artist: theme?.artist,
                episodes: theme?.episodes ?? [],
                lyrics: theme?.lyrics ?? ThemeLyrics(),
                template: template,
                karaokeBundle: karaoke,
                audioSignature: seriesSig ?? legacySig,
                audioSignatureIsLegacy: seriesSig == nil && legacySig != nil,
                assTemplatePath: assPath,
                legacyMarks: marksBySlot[slot] ?? [],
                episodeSongBlocks: blocksBySlot[slot] ?? []
            )
        }

        return Result(songs: songs, unmatchedSignatures: unmatched)
    }
}

// MARK: - Save to Songs Candidate & Diff Preview

/// What **Save to Songs** is about to store in one `ThemeSlot`.
public struct ShowSongSaveCandidate: Equatable, Sendable {
    public var slot: ThemeSlot
    public var title: String
    public var artist: String?
    public var episodes: [EpisodeSpan]
    public var lyrics: ThemeLyrics?
    public var template: SeasonThemeTemplate?
    public var karaokeBundle: ShowSongKaraokeBundle?
    public var audioSignature: AcousticThemeSignature?
    public var sourceSummary: String

    public init(
        slot: ThemeSlot,
        title: String,
        artist: String? = nil,
        episodes: [EpisodeSpan] = [],
        lyrics: ThemeLyrics? = nil,
        template: SeasonThemeTemplate? = nil,
        karaokeBundle: ShowSongKaraokeBundle? = nil,
        audioSignature: AcousticThemeSignature? = nil,
        sourceSummary: String = ""
    ) {
        self.slot = slot
        self.title = title
        self.artist = artist
        self.episodes = episodes
        self.lyrics = lyrics
        self.template = template
        self.karaokeBundle = karaokeBundle
        self.audioSignature = audioSignature
        self.sourceSummary = sourceSummary
    }
}

/// Clear before/after diff shown before overwriting an already-occupied `ThemeSlot`.
public struct ShowSongSaveDiff: Equatable, Sendable {
    public struct FieldChange: Equatable, Identifiable, Sendable {
        public var id: String { field }
        public var field: String
        public var existingSummary: String
        public var incomingSummary: String

        public init(field: String, existingSummary: String, incomingSummary: String) {
            self.field = field
            self.existingSummary = existingSummary
            self.incomingSummary = incomingSummary
        }
    }

    public struct LineChange: Equatable, Identifiable, Sendable {
        public enum Kind: String, Equatable, Sendable {
            case added, modified, removed
        }
        public var id: String { "\(kind.rawValue)-\(index)-\(before ?? "")-\(after ?? "")" }
        public var index: Int
        public var kind: Kind
        public var before: String?
        public var after: String?
    }

    public var isOccupied: Bool
    public var fieldChanges: [FieldChange]
    public var lineChanges: [LineChange]
    public var existingHasKaraoke: Bool
    public var incomingHasKaraoke: Bool
    public var preservesExistingKaraokeByDefault: Bool

    public var hasDifferences: Bool {
        !fieldChanges.isEmpty || !lineChanges.isEmpty
    }

    public static func compare(
        existing: ShowSong?,
        incoming: ShowSongSaveCandidate,
        keepExistingKaraokeIfIncomingEmpty: Bool = true
    ) -> ShowSongSaveDiff {
        guard let existing, existing.isOccupied else {
            return ShowSongSaveDiff(
                isOccupied: false,
                fieldChanges: [],
                lineChanges: [],
                existingHasKaraoke: false,
                incomingHasKaraoke: incoming.karaokeBundle.map { !$0.isEmpty } ?? false,
                preservesExistingKaraokeByDefault: false
            )
        }

        var fields: [FieldChange] = []

        let oldTitle = existing.displayTitle
        let newTitle = incoming.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? incoming.slot.title : incoming.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if oldTitle != newTitle {
            fields.append(.init(field: "Title", existingSummary: oldTitle, incomingSummary: newTitle))
        }

        let oldEp = EpisodeSpan.summary(existing.episodes)
        let newEp = EpisodeSpan.summary(incoming.episodes)
        if oldEp != newEp && !newEp.isEmpty {
            fields.append(.init(field: "Episodes", existingSummary: oldEp.isEmpty ? "Any" : oldEp, incomingSummary: newEp))
        }

        if let incomingLyrics = incoming.lyrics, !incomingLyrics.isEmpty, incomingLyrics != existing.lyrics {
            fields.append(.init(
                field: "Lyrics",
                existingSummary: lyricsSummary(existing.lyrics),
                incomingSummary: lyricsSummary(incomingLyrics)
            ))
        }

        let oldLines = existing.effectiveTemplate?.lines ?? []
        let newLines = incoming.template?.lines ?? []
        var lineDiffs: [LineChange] = []
        if !newLines.isEmpty && oldLines.map(\.text) != newLines.map(\.text) {
            fields.append(.init(
                field: "Song Lines",
                existingSummary: oldLines.isEmpty ? "None" : "\(oldLines.count) lines (\(formatCompact(existing.durationMs)))",
                incomingSummary: "\(newLines.count) lines (\(formatCompact(incoming.template?.durationMs ?? 0)))"
            ))
            let maxCount = max(oldLines.count, newLines.count)
            for idx in 0..<maxCount {
                let before = idx < oldLines.count ? oldLines[idx].text : nil
                let after = idx < newLines.count ? newLines[idx].text : nil
                if before == after { continue }
                if let before, let after {
                    lineDiffs.append(.init(index: idx, kind: .modified, before: before, after: after))
                } else if let after {
                    lineDiffs.append(.init(index: idx, kind: .added, before: nil, after: after))
                } else if let before {
                    lineDiffs.append(.init(index: idx, kind: .removed, before: before, after: nil))
                }
            }
        } else if !newLines.isEmpty && oldLines != newLines {
            fields.append(.init(
                field: "Line Timings",
                existingSummary: "\(oldLines.count) lines (\(formatCompact(existing.durationMs)))",
                incomingSummary: "\(newLines.count) lines (\(formatCompact(incoming.template?.durationMs ?? 0)))"
            ))
        }

        let existingHasKaraoke = existing.hasSavedKaraoke
        let incomingHasKaraoke = incoming.karaokeBundle.map { !$0.isEmpty } ?? false
        let preservesExisting = existingHasKaraoke && !incomingHasKaraoke && keepExistingKaraokeIfIncomingEmpty

        if incomingHasKaraoke {
            let oldKaraokeDesc = existing.karaokeBundle.map(karaokeSummary) ?? "None"
            let newKaraokeDesc = incoming.karaokeBundle.map(karaokeSummary) ?? "None"
            if existing.karaokeBundle != incoming.karaokeBundle {
                fields.append(.init(field: "Karaoke", existingSummary: oldKaraokeDesc, incomingSummary: newKaraokeDesc))
            }
        } else if existingHasKaraoke && !preservesExisting {
            fields.append(.init(
                field: "Karaoke",
                existingSummary: existing.karaokeBundle.map(karaokeSummary) ?? "Saved",
                incomingSummary: "Removed"
            ))
        }

        if let incomingSig = incoming.audioSignature, existing.audioSignature != incomingSig {
            fields.append(.init(
                field: "Audio Signature",
                existingSummary: existing.audioSignature.map { "\($0.label) (\($0.durationMs / 1_000) s)" } ?? "None",
                incomingSummary: "\(incomingSig.label) (\(incomingSig.durationMs / 1_000) s)"
            ))
        }

        return ShowSongSaveDiff(
            isOccupied: true,
            fieldChanges: fields,
            lineChanges: lineDiffs,
            existingHasKaraoke: existingHasKaraoke,
            incomingHasKaraoke: incomingHasKaraoke,
            preservesExistingKaraokeByDefault: preservesExisting
        )
    }

    private static func lyricsSummary(_ lyrics: ThemeLyrics) -> String {
        func count(_ text: String) -> Int {
            text.split(whereSeparator: \.isNewline).count { !$0.allSatisfy(\.isWhitespace) }
        }
        let jp = count(lyrics.japaneseLyrics), ro = count(lyrics.romajiLyrics), en = count(lyrics.englishLyrics)
        if jp == 0 && ro == 0 && en == 0 { return "None" }
        return "JP \(jp) · Romaji \(ro) · EN \(en)"
    }

    public static func karaokeSummary(_ bundle: ShowSongKaraokeBundle) -> String {
        var parts: [String] = []
        if !bundle.pageLines.isEmpty {
            parts.append("\(bundle.pageLines.count) karaoke \(bundle.pageLines.count == 1 ? "line" : "lines")")
        } else if !bundle.cueTimings.isEmpty {
            parts.append("\(bundle.cueTimings.count) timed \(bundle.cueTimings.count == 1 ? "cue" : "cues")")
        }
        if bundle.hasGuide { parts.append("Bouncing Guide") }
        if bundle.popOff != nil { parts.append("Pop-Off") }
        if let block = bundle.songBlock {
            parts.append("Song Block “\(block.name)” (\(block.effects.count) fx)")
        }
        return parts.isEmpty ? "Saved karaoke" : parts.joined(separator: " · ")
    }

    private static func formatCompact(_ ms: Int) -> String {
        SeasonTranslationMemoryEngine.formatCompactTimestamp(max(0, ms))
    }
}

// MARK: - Fix OP/ED Preview & Plan Engine

/// Episode cue as seen by `ShowSongFixEngine` (includes sign/typeset flag and current karaoke state).
public struct ShowSongFixCue: Equatable, Identifiable, Sendable {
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
    public var isSign: Bool
    public var karaoke: CueKaraoke?

    public init(
        id: UUID = UUID(),
        startMs: Int,
        endMs: Int,
        text: String,
        secondaryText: String = "",
        isDualSpeaker: Bool = false,
        honorificsJSON: String = "",
        song: SongTag = SongTag(),
        zone: ZoneKind = .bottom,
        isItalic: Bool = false,
        bounds: NormalizedRect? = nil,
        locks: CueLockFlags = [],
        isSign: Bool = false,
        karaoke: CueKaraoke? = nil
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
        self.isSign = isSign
        self.karaoke = karaoke
    }

    var middle: Int { (startMs + endMs) / 2 }

    var themeCue: SeasonThemeCue {
        SeasonThemeCue(
            id: id, startMs: startMs, endMs: endMs, text: text, secondaryText: secondaryText,
            isDualSpeaker: isDualSpeaker, honorificsJSON: honorificsJSON, song: song, zone: zone,
            isItalic: isItalic, bounds: bounds, locks: locks
        )
    }
}

/// Complete, deterministic preview and execution plan for **Fix OP/ED**.
public struct ShowSongFixPreview: Equatable, Sendable {
    public enum MatchBasis: Equatable, Sendable {
        case lyrics(confidence: Double, matchedLines: Int, isCertain: Bool)
        case chapter(title: String)
        case manual
    }

    public struct Correction: Equatable, Identifiable, Sendable {
        public var id: UUID { cueID }
        public var cueID: UUID
        public var templateLineIndex: Int
        public var beforeText: String
        public var afterText: String
        public var beforeStartMs: Int
        public var beforeEndMs: Int
        public var afterStartMs: Int
        public var afterEndMs: Int
        public var line: SeasonThemeLine
        public var karaoke: CueKaraoke?

        public var appliesKaraoke: Bool { karaoke != nil }
    }

    public struct Addition: Equatable, Identifiable, Sendable {
        public var id: String { "add-\(templateLineIndex)-\(startMs)-\(endMs)" }
        public var templateLineIndex: Int
        public var startMs: Int
        public var endMs: Int
        public var line: SeasonThemeLine
        public var karaoke: CueKaraoke?

        public var appliesKaraoke: Bool { karaoke != nil }
    }

    public struct Removal: Equatable, Identifiable, Sendable {
        public var id: UUID { cueID }
        public var cueID: UUID
        public var text: String
        public var startMs: Int
        public var endMs: Int
    }

    public enum UntouchedReason: Equatable, Sendable {
        case locked(CueLockFlags)
        case sign
        case dialogue
        case alreadyMatches
    }

    public struct Untouched: Equatable, Identifiable, Sendable {
        public var id: UUID { cueID }
        public var cueID: UUID
        public var text: String
        public var startMs: Int
        public var endMs: Int
        public var reason: UntouchedReason
    }

    public var slot: ThemeSlot
    public var songLabel: String
    public var songTitle: String
    public var matchBasis: MatchBasis
    public var detectedStartMs: Int
    public var startOffsetMs: Int
    public var effectiveStartMs: Int
    public var effectiveEndMs: Int
    public var includeKaraoke: Bool
    public var hasSavedKaraoke: Bool
    public var hasTimedTemplate: Bool

    public var corrections: [Correction]
    public var additions: [Addition]
    public var removals: [Removal]
    public var untouched: [Untouched]

    /// Shifted Song Block via `SeasonThemeTemplateEngine.carried(_:toStartMs:offsetMs:)` when `includeKaraoke` is ON.
    public var shiftedSongBlock: ImportedKaraokeBlock?
    public var songBlockReplacesExisting: Bool
    /// Shifted Karaoke-page lines (whole-centisecond `leadCs` & syllable durations) when `includeKaraoke` is ON.
    public var shiftedPageLines: [KaraokeLine]
    public var shiftedDocument: KaraokeDocument?
    public var shiftedRenderConfig: KaraokeRenderConfig?
    public var shiftedBeatGrid: KaraokeBeatGrid?

    public var skippedLockedCount: Int {
        untouched.count { if case .locked = $0.reason { true } else { false } }
    }

    public var keptSignsCount: Int {
        untouched.count { $0.reason == .sign }
    }

    public var keptDialogueCount: Int {
        untouched.count { $0.reason == .dialogue }
    }

    public var hasChanges: Bool {
        !corrections.isEmpty || !additions.isEmpty || !removals.isEmpty
            || shiftedSongBlock != nil || !shiftedPageLines.isEmpty
    }
}

/// Pure Fix OP/ED matching and preview engine.
/// Matches by lyrics first, then by chapter (audio matching arrives in `21n`).
/// Reuses `SeasonThemeTemplateEngine.plan` and `SeasonThemeTemplateEngine.carried(_:toStartMs:offsetMs:)`.
public enum ShowSongFixEngine: Sendable {
    /// Detects where `song` starts in an episode: lyrics first, then chapter, else manual (`0 ms`).
    public static func detectMatch(
        for song: ShowSong,
        cues: [ShowSongFixCue],
        chapters: [MediaChapter],
        durationMs: Int = 0
    ) -> (basis: ShowSongFixPreview.MatchBasis, startMs: Int) {
        if let template = song.effectiveTemplate {
            let nonSignCues = cues.filter { !$0.isSign }.map(\.themeCue)
            if let anchor = SeasonThemeTemplateEngine.anchor(of: template, in: nonSignCues, durationMs: durationMs) {
                return (
                    .lyrics(confidence: anchor.confidence, matchedLines: anchor.matchedLines, isCertain: anchor.isCertain),
                    anchor.startMs
                )
            }
        }
        let chapterKind: MediaChapterKind = song.slot.section == .ed ? .ending : .opening
        if let chapter = chapters.first(where: { $0.kind == chapterKind }) {
            return (.chapter(title: chapter.title), max(0, chapter.startMs))
        }
        return (.manual, 0)
    }

    /// Computes a full Fix OP/ED preview without mutating any state.
    public static func preview(
        song: ShowSong,
        cues: [ShowSongFixCue],
        chapters: [MediaChapter],
        durationMs: Int = 0,
        startOffsetMs: Int = 0,
        customStartMs: Int? = nil,
        includeKaraoke: Bool = false,
        existingSongBlockNames: Set<String> = [],
        splitsMorae: Bool = true,
        isKnownWord: (String) -> Bool
    ) -> ShowSongFixPreview {
        let detected = detectMatch(for: song, cues: cues, chapters: chapters, durationMs: durationMs)
        let baseStartMs = customStartMs ?? detected.startMs
        let rawStartMs = max(0, baseStartMs + startOffsetMs)
        let bundle = song.karaokeBundle.flatMap { $0.isEmpty ? nil : $0 }
        let applyKaraoke = includeKaraoke && bundle != nil

        // When With Karaoke is ON, snap the song start cleanly to whole centiseconds (`cs`).
        let effectiveStartMs = applyKaraoke ? ShowSongTiming.snapMs(rawStartMs) : rawStartMs

        guard let template = song.effectiveTemplate, !template.lines.isEmpty else {
            return ShowSongFixPreview(
                slot: song.slot,
                songLabel: song.label,
                songTitle: song.displayTitle,
                matchBasis: detected.basis,
                detectedStartMs: detected.startMs,
                startOffsetMs: startOffsetMs,
                effectiveStartMs: effectiveStartMs,
                effectiveEndMs: effectiveStartMs,
                includeKaraoke: includeKaraoke,
                hasSavedKaraoke: bundle != nil,
                hasTimedTemplate: false,
                corrections: [],
                additions: [],
                removals: [],
                untouched: [],
                shiftedSongBlock: nil,
                songBlockReplacesExisting: false,
                shiftedPageLines: [],
                shiftedDocument: nil,
                shiftedRenderConfig: nil,
                shiftedBeatGrid: nil
            )
        }

        // Signs are excluded before planning so they are NEVER modified or removed.
        let nonSignCues = cues.filter { !$0.isSign }
        let plan = SeasonThemeTemplateEngine.plan(
            template,
            startMs: effectiveStartMs,
            cues: nonSignCues.map(\.themeCue),
            durationMs: durationMs,
            isKnownWord: isKnownWord
        )

        let cuesByID = Dictionary(cues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let limit = durationMs > 0 ? durationMs : Int.max

        // Map each placed line back to its template index so karaoke timings align cleanly.
        var usedTemplateIndices = Set<Int>()
        func templateIndex(for placed: SeasonThemePlan.Line) -> Int {
            if let exact = template.lines.indices.first(where: { idx in
                !usedTemplateIndices.contains(idx) && template.lines[idx] == placed.line
            }) {
                usedTemplateIndices.insert(exact)
                return exact
            }
            return template.lines.firstIndex(of: placed.line) ?? 0
        }

        var corrections: [ShowSongFixPreview.Correction] = []
        var additions: [ShowSongFixPreview.Addition] = []
        var touchedCueIDs = Set<UUID>()

        for placed in plan.lines {
            let lineIdx = templateIndex(for: placed)
            let snappedStart = applyKaraoke ? ShowSongTiming.snapMs(placed.startMs) : placed.startMs
            let snappedEnd = applyKaraoke ? min(limit, max(snappedStart + 10, ShowSongTiming.snapMs(placed.endMs))) : placed.endMs
            let resolvedKaraoke: CueKaraoke? = applyKaraoke
                ? bundle?.cueKaraoke(
                    forLineIndex: lineIdx,
                    text: placed.line.text,
                    placedStartMs: snappedStart,
                    placedEndMs: snappedEnd,
                    songStartMs: effectiveStartMs,
                    offsetMs: 0,
                    splitsMorae: splitsMorae
                )
                : nil

            if let cueID = placed.cueID, let existing = cuesByID[cueID] {
                // Defensive guard: never modify locked cues or signs.
                guard !existing.isSign, existing.locks.permits(structural: true) else { continue }
                touchedCueIDs.insert(cueID)
                corrections.append(.init(
                    cueID: cueID,
                    templateLineIndex: lineIdx,
                    beforeText: existing.text,
                    afterText: placed.line.text,
                    beforeStartMs: existing.startMs,
                    beforeEndMs: existing.endMs,
                    afterStartMs: snappedStart,
                    afterEndMs: snappedEnd,
                    line: placed.line,
                    karaoke: resolvedKaraoke
                ))
            } else {
                additions.append(.init(
                    templateLineIndex: lineIdx,
                    startMs: snappedStart,
                    endMs: snappedEnd,
                    line: placed.line,
                    karaoke: resolvedKaraoke
                ))
            }
        }

        let removalSet = Set(plan.removals)
        let removals: [ShowSongFixPreview.Removal] = plan.removals.compactMap { id in
            guard let existing = cuesByID[id], !existing.isSign, existing.locks.permits(structural: true) else { return nil }
            touchedCueIDs.insert(id)
            return .init(cueID: id, text: existing.text, startMs: existing.startMs, endMs: existing.endMs)
        }

        // Check already-matching cues in the song window:
        // - If With Karaoke is ON and an unlocked already-matching cue needs saved karaoke, promote it to a correction!
        // - Otherwise classify every remaining cue in the song window into `untouched` with its exact reason.
        let tolerance = SeasonThemeTemplateEngine.toleranceMs
        let window = (effectiveStartMs - tolerance)...(effectiveStartMs + template.durationMs + tolerance)
        var untouched: [ShowSongFixPreview.Untouched] = []

        for cue in cues.sorted(by: { ($0.startMs, $0.zone == .top ? 0 : 1) < ($1.startMs, $1.zone == .top ? 0 : 1) }) {
            guard cue.endMs > cue.startMs, window.contains(cue.middle) else { continue }
            if touchedCueIDs.contains(cue.id) || removalSet.contains(cue.id) { continue }

            if cue.isSign {
                untouched.append(.init(cueID: cue.id, text: cue.text, startMs: cue.startMs, endMs: cue.endMs, reason: .sign))
                continue
            }
            if !cue.locks.permits(structural: true) {
                untouched.append(.init(cueID: cue.id, text: cue.text, startMs: cue.startMs, endMs: cue.endMs, reason: .locked(cue.locks)))
                continue
            }

            // Did this unlocked cue already match a template line verbatim?
            if let matchingIdx = template.lines.indices.first(where: { idx in
                let line = template.lines[idx]
                let expectedStart = max(0, effectiveStartMs + line.relativeStart)
                let expectedEnd = min(limit, effectiveStartMs + line.relativeEnd)
                return cue.startMs == expectedStart && cue.endMs == expectedEnd && cue.text == line.text
                    && cue.secondaryText == line.secondaryText && cue.song == line.song
                    && cue.zone == line.zone && cue.isItalic == line.isItalic
            }) {
                let line = template.lines[matchingIdx]
                if applyKaraoke,
                   let resolvedKaraoke = bundle?.cueKaraoke(
                       forLineIndex: matchingIdx,
                       text: line.text,
                       placedStartMs: cue.startMs,
                       placedEndMs: cue.endMs,
                       songStartMs: effectiveStartMs,
                       offsetMs: 0,
                       splitsMorae: splitsMorae
                   ),
                   cue.karaoke != resolvedKaraoke {
                    let snappedStart = ShowSongTiming.snapMs(cue.startMs)
                    let snappedEnd = min(limit, max(snappedStart + 10, ShowSongTiming.snapMs(cue.endMs)))
                    corrections.append(.init(
                        cueID: cue.id,
                        templateLineIndex: matchingIdx,
                        beforeText: cue.text,
                        afterText: line.text,
                        beforeStartMs: cue.startMs,
                        beforeEndMs: cue.endMs,
                        afterStartMs: snappedStart,
                        afterEndMs: snappedEnd,
                        line: line,
                        karaoke: resolvedKaraoke
                    ))
                    touchedCueIDs.insert(cue.id)
                    continue
                }
                untouched.append(.init(cueID: cue.id, text: cue.text, startMs: cue.startMs, endMs: cue.endMs, reason: .alreadyMatches))
                continue
            }

            untouched.append(.init(cueID: cue.id, text: cue.text, startMs: cue.startMs, endMs: cue.endMs, reason: .dialogue))
        }

        // Shift Song Block & Karaoke-page lines ONLY when With Karaoke is ON.
        let shiftedBlock = applyKaraoke ? bundle?.shiftedSongBlock(toStartMs: effectiveStartMs, offsetMs: 0) : nil
        let shiftedPages = applyKaraoke ? (bundle?.shiftedPageLines(toStartMs: effectiveStartMs, offsetMs: 0) ?? []) : []
        let shiftedDoc = applyKaraoke ? bundle?.shiftedDocument(toStartMs: effectiveStartMs, offsetMs: 0) : nil
        let shiftedConfig = applyKaraoke ? bundle?.renderConfig : nil
        let shiftedBeats = applyKaraoke ? bundle?.shiftedBeatGrid(toStartMs: effectiveStartMs, offsetMs: 0) : nil

        return ShowSongFixPreview(
            slot: song.slot,
            songLabel: song.label,
            songTitle: song.displayTitle,
            matchBasis: detected.basis,
            detectedStartMs: detected.startMs,
            startOffsetMs: startOffsetMs,
            effectiveStartMs: effectiveStartMs,
            effectiveEndMs: plan.endMs,
            includeKaraoke: includeKaraoke,
            hasSavedKaraoke: bundle != nil,
            hasTimedTemplate: true,
            corrections: corrections.sorted { ($0.afterStartMs, $0.line.zone == .top ? 0 : 1) < ($1.afterStartMs, $1.line.zone == .top ? 0 : 1) },
            additions: additions.sorted { ($0.startMs, $0.line.zone == .top ? 0 : 1) < ($1.startMs, $1.line.zone == .top ? 0 : 1) },
            removals: removals.sorted { $0.startMs < $1.startMs },
            untouched: untouched,
            shiftedSongBlock: shiftedBlock,
            songBlockReplacesExisting: shiftedBlock.map { existingSongBlockNames.contains($0.name) } ?? false,
            shiftedPageLines: shiftedPages,
            shiftedDocument: shiftedDoc,
            shiftedRenderConfig: shiftedConfig,
            shiftedBeatGrid: shiftedBeats
        )
    }
}
