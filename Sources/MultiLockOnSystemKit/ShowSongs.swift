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
            guard let number = match.output.1.isEmpty ? 1 : Int(match.output.1), (1...1_000).contains(number) else { return nil }
            return ThemeSlot(.op, number)
        }
        if let match = trimmed.wholeMatch(of: /(?:ed|ending)\s*#?\s*(\d*)/.ignoresCase()) {
            guard let number = match.output.1.isEmpty ? 1 : Int(match.output.1), (1...1_000).contains(number) else { return nil }
            return ThemeSlot(.ed, number)
        }
        return nil
    }
}

/// Optional acoustic fingerprint + compact fine-alignment reference attached to one `ThemeSlot` inside `ShowSeries`.
public struct ShowSongAudioSignature: Codable, Hashable, Identifiable, Sendable {
    public var slot: ThemeSlot
    public var signature: AcousticThemeSignature
    /// 21n (S-178): Compact 8 kHz anchor snippets per section for `<= 10 ms` sample-level fine alignment.
    /// Omitted on encode when `nil` so legacy `21m` JSON remains byte-identical.
    public var fineReference: ShowSongFineAudioReference?
    /// 21n (S-178): Signed offset in ms from audio signature `0 ms` to the first saved lyric line (`SeasonThemeTemplate` `0 ms`).
    /// Omitted on encode when `nil` or `0`.
    public var lyricOriginOffsetMs: Int?

    public var id: ThemeSlot { slot }
    public var hasFineAlignment: Bool { !(fineReference?.anchors.isEmpty ?? true) }

    private enum CodingKeys: String, CodingKey {
        case slot, signature, fineReference, lyricOriginOffsetMs
    }

    public init(
        slot: ThemeSlot,
        signature: AcousticThemeSignature,
        fineReference: ShowSongFineAudioReference? = nil,
        lyricOriginOffsetMs: Int? = nil
    ) {
        self.slot = slot
        self.signature = signature
        self.fineReference = fineReference
        self.lyricOriginOffsetMs = (lyricOriginOffsetMs == 0) ? nil : lyricOriginOffsetMs
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        slot = try c.decode(ThemeSlot.self, forKey: .slot)
        signature = try c.decode(AcousticThemeSignature.self, forKey: .signature)
        fineReference = try? c.decodeIfPresent(ShowSongFineAudioReference.self, forKey: .fineReference)
        let offset = try? c.decodeIfPresent(Int.self, forKey: .lyricOriginOffsetMs)
        lyricOriginOffsetMs = (offset == 0) ? nil : offset
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(slot, forKey: .slot)
        try c.encode(signature, forKey: .signature)
        if let fineReference {
            try c.encode(fineReference, forKey: .fineReference)
        }
        if let lyricOriginOffsetMs, lyricOriginOffsetMs != 0 {
            try c.encode(lyricOriginOffsetMs, forKey: .lyricOriginOffsetMs)
        }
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

    /// 21n (S-178): Shifts ONLY the Karaoke-page lines belonging to matched sections of a shortened or extended
    /// `ShowSongAudioMatch`, snapping cleanly to whole centiseconds while preserving `leadCs` and syllable durations.
    public func shiftedPageLines(matching audioMatch: ShowSongAudioMatch, startOffsetMs: Int = 0) -> [KaraokeLine] {
        guard audioMatch.isPartialMatch || audioMatch.isExtendedVersion else {
            return shiftedPageLines(toStartMs: audioMatch.lyricStartMs, offsetMs: startOffsetMs)
        }
        var placed: [KaraokeLine] = []
        for entry in pageLines {
            let relMidMs = (entry.relativeStartCs + entry.relativeEndCs) * 5
            guard let sectionOrigin = audioMatch.templateOriginMs(forTemplateMidpointMs: relMidMs, startOffsetMs: startOffsetMs) else {
                continue
            }
            let originCs = ShowSongTiming.snapMsToCs(sectionOrigin)
            var copy = entry.line
            copy.index = placed.count
            copy.startMs = (originCs + entry.relativeStartCs) * 10
            copy.endMs = (originCs + entry.relativeEndCs) * 10
            copy.leadCs = entry.line.leadCs.flatMap { $0 > 0 ? $0 : nil }
            placed.append(copy)
        }
        return placed
    }

    /// 21n (S-178): Reconstructs a `KaraokeDocument` containing ONLY matched-section lines for shortened/extended audio matches.
    public func shiftedDocument(matching audioMatch: ShowSongAudioMatch, startOffsetMs: Int = 0) -> KaraokeDocument? {
        guard audioMatch.isPartialMatch || audioMatch.isExtendedVersion else {
            return shiftedDocument(toStartMs: audioMatch.lyricStartMs, offsetMs: startOffsetMs)
        }
        let lines = shiftedPageLines(matching: audioMatch, startOffsetMs: startOffsetMs)
        guard !lines.isEmpty else { return nil }
        let firstMs = lines.map(\.startMs).min() ?? ShowSongTiming.snapMs(max(0, audioMatch.lyricStartMs + startOffsetMs))
        let lastMs = lines.map(\.endMs).max() ?? firstMs
        return KaraokeDocument(
            requestedCutMode: .tvSize,
            detectedCutMode: .tvSize,
            resolvedCutMode: .tvSize,
            lyricsCoverage: .tvSize,
            detectionConfidence: audioMatch.confidence,
            detectionReason: "Matched by audio (\(audioMatch.matchedSectionCount)/\(audioMatch.totalSections) sections)",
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

    /// 21n (S-178): Shifts a saved Song Block for a shortened or extended `ShowSongAudioMatch`, keeping ONLY
    /// lines and `fx` rows belonging to matched sections with whole-centisecond snapping.
    public func shiftedSongBlock(matching audioMatch: ShowSongAudioMatch, startOffsetMs: Int = 0) -> ImportedKaraokeBlock? {
        guard audioMatch.isPartialMatch || audioMatch.isExtendedVersion else {
            return shiftedSongBlock(toStartMs: audioMatch.lyricStartMs, offsetMs: startOffsetMs)
        }
        guard let block = songBlock else { return nil }
        let blockOrigin = ShowSongTiming.snapMs(SeasonThemeTemplateEngine.start(of: block))

        var newLines: [ImportedKaraokeLine] = []
        var newOverrides: [UUID: KaraokeLineChoreography] = [:]
        var newAssignments: [UUID: KaraokeVocalistAssignment] = [:]

        for line in block.lines {
            let relMidMs = ((line.startMs + line.endMs) / 2) - blockOrigin
            guard let targetOrigin = audioMatch.templateOriginMs(forTemplateMidpointMs: relMidMs, startOffsetMs: startOffsetMs) else {
                continue
            }
            let deltaMs = ShowSongTiming.snapMs(targetOrigin) - blockOrigin
            var copy = line
            copy.id = UUID()
            copy.event.startMs = ShowSongTiming.snapMs(max(0, line.startMs + deltaMs))
            copy.event.endMs = max(copy.event.startMs + 10, ShowSongTiming.snapMs(max(0, line.endMs + deltaMs)))
            if let override = block.lineChoreographyOverrides[line.id] {
                newOverrides[copy.id] = override
            }
            if let singer = block.cast?.assignments[line.id] {
                newAssignments[copy.id] = singer
            }
            newLines.append(copy)
        }

        var newEffects: [KaraokeScriptEvent] = []
        for fx in block.effects {
            let relMidMs = ((fx.startMs + fx.endMs) / 2) - blockOrigin
            guard let targetOrigin = audioMatch.templateOriginMs(forTemplateMidpointMs: relMidMs, startOffsetMs: startOffsetMs) else {
                continue
            }
            let deltaMs = ShowSongTiming.snapMs(targetOrigin) - blockOrigin
            var copy = fx
            copy.startMs = ShowSongTiming.snapMs(max(0, fx.startMs + deltaMs))
            copy.endMs = max(copy.startMs + 10, ShowSongTiming.snapMs(max(0, fx.endMs + deltaMs)))
            newEffects.append(copy)
        }

        guard !newLines.isEmpty || !newEffects.isEmpty else { return nil }
        var copy = block
        copy.id = UUID()
        copy.lines = newLines
        copy.effects = newEffects
        copy.lineChoreographyOverrides = newOverrides
        if var cast = block.cast {
            cast.assignments = newAssignments
            copy.cast = cast
        }
        copy.needsReapply = block.needsReapply
        return copy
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
    /// 21n (S-178): Full audio signature record including compact fine-alignment reference and lyric origin offset.
    public var fullAudioSignature: ShowSongAudioSignature?
    /// True when `audioSignature` was surfaced from legacy `signatures.json` rather than `ShowSeries`.
    public var audioSignatureIsLegacy: Bool
    /// 21n (S-178): Per-song **Apply Automatically** karaoke switch (default `false`; requires master **Auto-Apply Season OP/ED**).
    public var applyAutomatically: Bool
    /// Local chapter automation `.ass` template path (`openingTemplateASSPath`, `endingTemplateASSPath`, or per-slot).
    public var assTemplatePath: String?
    /// Legacy `SeasonSongMark` records surfaced from `ShowPreset.seasonSongMarks`.
    public var legacyMarks: [SeasonSongMark]
    /// Episode Song Blocks matching this slot, surfaced from queued episodes.
    public var episodeSongBlocks: [ShowSongEpisodeBlockRef]

    public var id: ThemeSlot { slot }

    public var hasLyrics: Bool { !lyrics.isEmpty }
    public var hasSavedKaraoke: Bool { karaokeBundle.map { !$0.isEmpty } ?? false }
    public var hasAudioSignature: Bool { audioSignature != nil || fullAudioSignature != nil }
    public var hasFineAudioAlignment: Bool { fullAudioSignature?.hasFineAlignment == true }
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
        fullAudioSignature: ShowSongAudioSignature? = nil,
        audioSignatureIsLegacy: Bool = false,
        applyAutomatically: Bool = false,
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
        self.audioSignature = audioSignature ?? fullAudioSignature?.signature
        self.fullAudioSignature = fullAudioSignature ?? audioSignature.map { ShowSongAudioSignature(slot: slot, signature: $0) }
        self.audioSignatureIsLegacy = audioSignatureIsLegacy
        self.applyAutomatically = applyAutomatically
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
            let seriesSigRecord = series.audioSignatureRecord(slot)
            let legacySig = legacySigBySlot[slot]
            let resolvedFullSig = seriesSigRecord ?? legacySig.map { ShowSongAudioSignature(slot: slot, signature: $0) }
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
                audioSignature: resolvedFullSig?.signature,
                fullAudioSignature: resolvedFullSig,
                audioSignatureIsLegacy: seriesSigRecord == nil && legacySig != nil,
                applyAutomatically: series.applyAutomatically(for: slot),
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
    /// 21n (S-178): Full audio signature record including fine alignment reference and lyric origin offset.
    public var fullAudioSignature: ShowSongAudioSignature?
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
        fullAudioSignature: ShowSongAudioSignature? = nil,
        sourceSummary: String = ""
    ) {
        self.slot = slot
        self.title = title
        self.artist = artist
        self.episodes = episodes
        self.lyrics = lyrics
        self.template = template
        self.karaokeBundle = karaokeBundle
        self.audioSignature = audioSignature ?? fullAudioSignature?.signature
        self.fullAudioSignature = fullAudioSignature ?? audioSignature.map { ShowSongAudioSignature(slot: slot, signature: $0) }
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

        let incomingFullSig = incoming.fullAudioSignature ?? incoming.audioSignature.map { ShowSongAudioSignature(slot: incoming.slot, signature: $0) }
        if let incomingFullSig, existing.fullAudioSignature != incomingFullSig {
            let oldDesc = existing.fullAudioSignature.map {
                "\($0.signature.label) (\($0.signature.durationMs / 1_000) s\($0.hasFineAlignment ? " · Exact" : ""))"
            } ?? "None"
            let newDesc = "\(incomingFullSig.signature.label) (\(incomingFullSig.signature.durationMs / 1_000) s\(incomingFullSig.hasFineAlignment ? " · Exact" : ""))"
            fields.append(.init(
                field: "Audio Signature",
                existingSummary: oldDesc,
                incomingSummary: newDesc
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
        /// 21n (S-178): Audio-first match with coarse confidence, optional fine correlation, and Explicit Exact/Approximate precision.
        case audio(
            confidence: Double,
            fineConfidence: Double?,
            precision: ShowSongMatchPrecision,
            matchedSections: Int,
            totalSections: Int,
            isExtended: Bool
        )
        case lyrics(confidence: Double, matchedLines: Int, isCertain: Bool)
        case chapter(title: String)
        case manual

        public var precision: ShowSongMatchPrecision {
            switch self {
            case .audio(_, _, let precision, _, _, _): precision
            case .lyrics, .chapter, .manual: .approximate
            }
        }

        public var confidence: Double? {
            switch self {
            case .audio(let confidence, _, _, _, _, _): confidence
            case .lyrics(let confidence, _, _): confidence
            case .chapter, .manual: nil
            }
        }

        public var methodName: String {
            switch self {
            case .audio: "Audio"
            case .lyrics: "Lyrics"
            case .chapter: "Chapter"
            case .manual: "Manual"
            }
        }
    }

    /// 21n (S-178): One section of a saved song omitted in a shortened/TV-cut episode.
    public struct OmittedSection: Equatable, Identifiable, Sendable {
        public var id: Int { sectionIndex }
        public var sectionIndex: Int
        public var totalSections: Int
        public var startMs: Int
        public var endMs: Int
        public var omittedLineCount: Int
        public var omittedLineTexts: [String]

        public init(
            sectionIndex: Int,
            totalSections: Int,
            startMs: Int,
            endMs: Int,
            omittedLineCount: Int,
            omittedLineTexts: [String]
        ) {
            self.sectionIndex = sectionIndex
            self.totalSections = totalSections
            self.startMs = startMs
            self.endMs = endMs
            self.omittedLineCount = omittedLineCount
            self.omittedLineTexts = omittedLineTexts
        }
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
    /// 21n (S-178): Sections of the saved song absent in a shortened/TV-cut episode.
    public var omittedSections: [OmittedSection] = []
    /// 21n (S-178): Audio match record when Fix OP/ED matched by audio.
    public var audioMatch: ShowSongAudioMatch? = nil

    /// Shifted Song Block via `SeasonThemeTemplateEngine.carried(_:toStartMs:offsetMs:)` (or matched-section shift) when `includeKaraoke` is ON.
    public var shiftedSongBlock: ImportedKaraokeBlock?
    public var songBlockReplacesExisting: Bool
    /// Shifted Karaoke-page lines (whole-centisecond `leadCs` & syllable durations) when `includeKaraoke` is ON.
    public var shiftedPageLines: [KaraokeLine]
    public var shiftedDocument: KaraokeDocument?
    public var shiftedRenderConfig: KaraokeRenderConfig?
    public var shiftedBeatGrid: KaraokeBeatGrid?

    public var precision: ShowSongMatchPrecision { matchBasis.precision }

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
/// Matches by **audio first**, then lyrics, then chapter, then manual.
/// Reuses `SeasonThemeTemplateEngine.plan` and `SeasonThemeTemplateEngine.carried(_:toStartMs:offsetMs:)`,
/// and supports section-verified shortened/extended audio matches (`21n`).
public enum ShowSongFixEngine: Sendable {
    /// Detects where `song` starts in an episode: audio first, then lyrics, then chapter, else manual (`0 ms`).
    public static func detectMatch(
        for song: ShowSong,
        cues: [ShowSongFixCue],
        chapters: [MediaChapter],
        durationMs: Int = 0,
        audioMatch: ShowSongAudioMatch? = nil
    ) -> (basis: ShowSongFixPreview.MatchBasis, startMs: Int) {
        if let audioMatch {
            return (
                .audio(
                    confidence: audioMatch.confidence,
                    fineConfidence: audioMatch.fineConfidence,
                    precision: audioMatch.precision,
                    matchedSections: audioMatch.matchedSectionCount,
                    totalSections: audioMatch.totalSections,
                    isExtended: audioMatch.isExtendedVersion
                ),
                audioMatch.lyricStartMs
            )
        }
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
        audioMatch: ShowSongAudioMatch? = nil,
        existingSongBlockNames: Set<String> = [],
        splitsMorae: Bool = true,
        isKnownWord: (String) -> Bool
    ) -> ShowSongFixPreview {
        let detected = detectMatch(for: song, cues: cues, chapters: chapters, durationMs: durationMs, audioMatch: audioMatch)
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
                omittedSections: [],
                audioMatch: audioMatch,
                shiftedSongBlock: nil,
                songBlockReplacesExisting: false,
                shiftedPageLines: [],
                shiftedDocument: nil,
                shiftedRenderConfig: nil,
                shiftedBeatGrid: nil
            )
        }

        // Section-aware planning for shortened/TV-cut or extended audio matches (when user hasn't set a manual custom start).
        if let audioMatch, customStartMs == nil, (audioMatch.isPartialMatch || audioMatch.isExtendedVersion) {
            return sectionAwarePreview(
                song: song,
                template: template,
                audioMatch: audioMatch,
                detected: detected,
                cues: cues,
                durationMs: durationMs,
                startOffsetMs: startOffsetMs,
                includeKaraoke: includeKaraoke,
                bundle: bundle,
                existingSongBlockNames: existingSongBlockNames,
                splitsMorae: splitsMorae,
                isKnownWord: isKnownWord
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
            omittedSections: [],
            audioMatch: audioMatch,
            shiftedSongBlock: shiftedBlock,
            songBlockReplacesExisting: shiftedBlock.map { existingSongBlockNames.contains($0.name) } ?? false,
            shiftedPageLines: shiftedPages,
            shiftedDocument: shiftedDoc,
            shiftedRenderConfig: shiftedConfig,
            shiftedBeatGrid: shiftedBeats
        )
    }

    /// 21n (S-178): Places ONLY lines belonging to matched sections (supporting shortened/TV-cut and extended
    /// versions) while listing every unmatched/omitted section clearly in `preview.omittedSections`.
    private static func sectionAwarePreview(
        song: ShowSong,
        template: SeasonThemeTemplate,
        audioMatch: ShowSongAudioMatch,
        detected: (basis: ShowSongFixPreview.MatchBasis, startMs: Int),
        cues: [ShowSongFixCue],
        durationMs: Int,
        startOffsetMs: Int,
        includeKaraoke: Bool,
        bundle: ShowSongKaraokeBundle?,
        existingSongBlockNames: Set<String>,
        splitsMorae: Bool,
        isKnownWord: (String) -> Bool
    ) -> ShowSongFixPreview {
        let applyKaraoke = includeKaraoke && bundle != nil
        let limit = durationMs > 0 ? durationMs : Int.max
        let cuesByID = Dictionary(cues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let nonSignCues = cues.filter { !$0.isSign }

        // Bucket every template line into either its matched section's origin group or its omitted section.
        struct PlacedGroup {
            let originMs: Int // episode template origin (`section.originMs + lyricOriginOffsetMs + startOffsetMs`)
            var items: [(templateIndex: Int, line: SeasonThemeLine)]
        }

        var originGroups: [PlacedGroup] = []
        var omittedLinesBySection: [Int: [String]] = [:]

        for (idx, line) in template.lines.enumerated() {
            let relMidMs = (line.relativeStart + line.relativeEnd) / 2
            let audioRelMs = audioMatch.lyricOriginOffsetMs + relMidMs
            if let section = audioMatch.matchedSection(forAudioRelativeMs: audioRelMs) {
                let rawOrigin = max(0, section.originMs + audioMatch.lyricOriginOffsetMs + startOffsetMs)
                let origin = applyKaraoke ? ShowSongTiming.snapMs(rawOrigin) : rawOrigin
                if let gIdx = originGroups.firstIndex(where: { abs($0.originMs - origin) <= 20 }) {
                    originGroups[gIdx].items.append((idx, line))
                } else {
                    originGroups.append(PlacedGroup(originMs: origin, items: [(idx, line)]))
                }
            } else if let omitted = audioMatch.omittedSections.first(where: { audioRelMs >= $0.sectionStartMs && audioRelMs < $0.sectionEndMs })
                ?? audioMatch.omittedSections.min(by: {
                    min(abs(audioRelMs - $0.sectionStartMs), abs(audioRelMs - $0.sectionEndMs))
                        < min(abs(audioRelMs - $1.sectionStartMs), abs(audioRelMs - $1.sectionEndMs))
                }) {
                omittedLinesBySection[omitted.sectionIndex, default: []].append(line.text)
            }
        }

        let omittedSections: [ShowSongFixPreview.OmittedSection] = audioMatch.omittedSections.map { sec in
            let texts = omittedLinesBySection[sec.sectionIndex] ?? []
            return ShowSongFixPreview.OmittedSection(
                sectionIndex: sec.sectionIndex,
                totalSections: audioMatch.totalSections,
                startMs: sec.sectionStartMs,
                endMs: sec.sectionEndMs,
                omittedLineCount: texts.count,
                omittedLineTexts: texts
            )
        }

        var corrections: [ShowSongFixPreview.Correction] = []
        var additions: [ShowSongFixPreview.Addition] = []
        var removals: [ShowSongFixPreview.Removal] = []
        var untouched: [ShowSongFixPreview.Untouched] = []
        var touchedCueIDs = Set<UUID>()
        var untouchedCueIDs = Set<UUID>()
        var minPlacedStart = Int.max
        var maxPlacedEnd = 0

        for group in originGroups where !group.items.isEmpty {
            let baseRelStart = group.items.map(\.line.relativeStart).min() ?? 0
            let subOriginMs = max(0, group.originMs + baseRelStart)
            let subLines: [SeasonThemeLine] = group.items.map { item in
                var copy = item.line
                copy.relativeStart = max(0, item.line.relativeStart - baseRelStart)
                copy.relativeEnd = max(copy.relativeStart + 10, item.line.relativeEnd - baseRelStart)
                return copy
            }
            let subTemplate = SeasonThemeTemplate(
                slot: template.slot,
                episodeID: template.episodeID,
                episodeTitle: template.episodeTitle,
                episodeNumber: template.episodeNumber,
                lines: subLines,
                savedAt: template.savedAt,
                isExplicitlySaved: template.isExplicitlySaved
            )
            let plan = SeasonThemeTemplateEngine.plan(
                subTemplate,
                startMs: subOriginMs,
                cues: nonSignCues.map(\.themeCue),
                durationMs: durationMs,
                isKnownWord: isKnownWord
            )

            var usedSub = Set<Int>()
            func originalIndex(for placed: SeasonThemePlan.Line) -> Int {
                if let matchPos = subLines.indices.first(where: { !usedSub.contains($0) && subLines[$0] == placed.line }) {
                    usedSub.insert(matchPos)
                    return group.items[matchPos].templateIndex
                }
                return group.items.first?.templateIndex ?? 0
            }

            for placed in plan.lines {
                let origIdx = originalIndex(for: placed)
                let origLine = template.lines[origIdx]
                let snappedStart = applyKaraoke ? ShowSongTiming.snapMs(placed.startMs) : placed.startMs
                let snappedEnd = applyKaraoke ? min(limit, max(snappedStart + 10, ShowSongTiming.snapMs(placed.endMs))) : placed.endMs
                minPlacedStart = min(minPlacedStart, snappedStart)
                maxPlacedEnd = max(maxPlacedEnd, snappedEnd)

                let resolvedKaraoke: CueKaraoke? = applyKaraoke
                    ? bundle?.cueKaraoke(
                        forLineIndex: origIdx,
                        text: origLine.text,
                        placedStartMs: snappedStart,
                        placedEndMs: snappedEnd,
                        songStartMs: group.originMs,
                        offsetMs: 0,
                        splitsMorae: splitsMorae
                    )
                    : nil

                if let cueID = placed.cueID, let existing = cuesByID[cueID], !touchedCueIDs.contains(cueID) {
                    guard !existing.isSign, existing.locks.permits(structural: true) else { continue }
                    touchedCueIDs.insert(cueID)
                    corrections.append(.init(
                        cueID: cueID,
                        templateLineIndex: origIdx,
                        beforeText: existing.text,
                        afterText: origLine.text,
                        beforeStartMs: existing.startMs,
                        beforeEndMs: existing.endMs,
                        afterStartMs: snappedStart,
                        afterEndMs: snappedEnd,
                        line: origLine,
                        karaoke: resolvedKaraoke
                    ))
                } else if placed.cueID == nil {
                    additions.append(.init(
                        templateLineIndex: origIdx,
                        startMs: snappedStart,
                        endMs: snappedEnd,
                        line: origLine,
                        karaoke: resolvedKaraoke
                    ))
                }
            }

            let removalSet = Set(plan.removals)
            for id in plan.removals {
                guard !touchedCueIDs.contains(id), let existing = cuesByID[id], !existing.isSign, existing.locks.permits(structural: true) else { continue }
                touchedCueIDs.insert(id)
                removals.append(.init(cueID: id, text: existing.text, startMs: existing.startMs, endMs: existing.endMs))
            }

            let tolerance = SeasonThemeTemplateEngine.toleranceMs
            let window = (subOriginMs - tolerance)...(subOriginMs + subTemplate.durationMs + tolerance)
            for cue in cues where cue.endMs > cue.startMs && window.contains(cue.middle) {
                if touchedCueIDs.contains(cue.id) || removalSet.contains(cue.id) || untouchedCueIDs.contains(cue.id) { continue }
                if cue.isSign {
                    untouchedCueIDs.insert(cue.id)
                    untouched.append(.init(cueID: cue.id, text: cue.text, startMs: cue.startMs, endMs: cue.endMs, reason: .sign))
                } else if !cue.locks.permits(structural: true) {
                    untouchedCueIDs.insert(cue.id)
                    untouched.append(.init(cueID: cue.id, text: cue.text, startMs: cue.startMs, endMs: cue.endMs, reason: .locked(cue.locks)))
                } else if let matchingPos = group.items.firstIndex(where: { item in
                    let expectedStart = max(0, group.originMs + item.line.relativeStart)
                    let expectedEnd = min(limit, group.originMs + item.line.relativeEnd)
                    return cue.startMs == expectedStart && cue.endMs == expectedEnd && cue.text == item.line.text
                        && cue.secondaryText == item.line.secondaryText && cue.song == item.line.song
                        && cue.zone == item.line.zone && cue.isItalic == item.line.isItalic
                }) {
                    let matched = group.items[matchingPos]
                    if applyKaraoke,
                       let resolvedKaraoke = bundle?.cueKaraoke(
                           forLineIndex: matched.templateIndex,
                           text: matched.line.text,
                           placedStartMs: cue.startMs,
                           placedEndMs: cue.endMs,
                           songStartMs: group.originMs,
                           offsetMs: 0,
                           splitsMorae: splitsMorae
                       ),
                       cue.karaoke != resolvedKaraoke {
                        let snappedStart = ShowSongTiming.snapMs(cue.startMs)
                        let snappedEnd = min(limit, max(snappedStart + 10, ShowSongTiming.snapMs(cue.endMs)))
                        touchedCueIDs.insert(cue.id)
                        corrections.append(.init(
                            cueID: cue.id,
                            templateLineIndex: matched.templateIndex,
                            beforeText: cue.text,
                            afterText: matched.line.text,
                            beforeStartMs: cue.startMs,
                            beforeEndMs: cue.endMs,
                            afterStartMs: snappedStart,
                            afterEndMs: snappedEnd,
                            line: matched.line,
                            karaoke: resolvedKaraoke
                        ))
                    } else {
                        untouchedCueIDs.insert(cue.id)
                        untouched.append(.init(cueID: cue.id, text: cue.text, startMs: cue.startMs, endMs: cue.endMs, reason: .alreadyMatches))
                    }
                } else {
                    untouchedCueIDs.insert(cue.id)
                    untouched.append(.init(cueID: cue.id, text: cue.text, startMs: cue.startMs, endMs: cue.endMs, reason: .dialogue))
                }
            }
        }

        let rawEffectiveStart = max(0, detected.startMs + startOffsetMs)
        let effectiveStartMs = applyKaraoke ? ShowSongTiming.snapMs(rawEffectiveStart) : rawEffectiveStart
        let resolvedEndMs = maxPlacedEnd > 0 ? maxPlacedEnd : effectiveStartMs

        let shiftedBlock = applyKaraoke ? bundle?.shiftedSongBlock(matching: audioMatch, startOffsetMs: startOffsetMs) : nil
        let shiftedPages = applyKaraoke ? (bundle?.shiftedPageLines(matching: audioMatch, startOffsetMs: startOffsetMs) ?? []) : []
        let shiftedDoc = applyKaraoke ? bundle?.shiftedDocument(matching: audioMatch, startOffsetMs: startOffsetMs) : nil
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
            effectiveEndMs: resolvedEndMs,
            includeKaraoke: includeKaraoke,
            hasSavedKaraoke: bundle != nil,
            hasTimedTemplate: true,
            corrections: corrections.sorted { ($0.afterStartMs, $0.line.zone == .top ? 0 : 1) < ($1.afterStartMs, $1.line.zone == .top ? 0 : 1) },
            additions: additions.sorted { ($0.startMs, $0.line.zone == .top ? 0 : 1) < ($1.startMs, $1.line.zone == .top ? 0 : 1) },
            removals: removals.sorted { $0.startMs < $1.startMs },
            untouched: untouched.sorted { ($0.startMs, $0.text) < ($1.startMs, $1.text) },
            omittedSections: omittedSections,
            audioMatch: audioMatch,
            shiftedSongBlock: shiftedBlock,
            songBlockReplacesExisting: shiftedBlock.map { existingSongBlockNames.contains($0.name) } ?? false,
            shiftedPageLines: shiftedPages,
            shiftedDocument: shiftedDoc,
            shiftedRenderConfig: shiftedConfig,
            shiftedBeatGrid: shiftedBeats
        )
    }
}
