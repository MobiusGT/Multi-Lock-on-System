import AppKit
import Foundation
import MultiLockOnSystemKit
import Observation
import SwiftData

// MARK: - 21m (S-177) Show Songs UI State (Kept out of Models.swift)

enum SaveToSongsSource: Equatable, Hashable {
    case karaokePage
    case songBlock(UUID)
    case subReview
}

struct SaveToSongsSheetRequest: Identifiable, Equatable {
    let id = UUID()
    let source: SaveToSongsSource
    let jobUID: UUID
    let jobTitle: String
    let initialPresetUID: UUID?
    let initialSlot: ThemeSlot
}

struct FixOPEDSheetRequest: Identifiable, Equatable {
    let id = UUID()
    let jobUID: UUID
    let presetUID: UUID
    let initialSlot: ThemeSlot?
    let sourcePage: SidebarItem
    var initialAudioMatch: ShowSongAudioMatch? = nil
}

struct ShowSongStatusNotice: Equatable {
    let id = UUID()
    let text: String
    let isError: Bool
}

/// Owned by `SubReviewTools` so UI-only sheet/task/banner state stays completely out of `Models.swift`.
@MainActor
@Observable
final class ShowSongsUIState {
    var saveSheet: SaveToSongsSheetRequest?
    var fixSheet: FixOPEDSheetRequest?
    var notice: ShowSongStatusNotice?
    /// 21n (S-178): Non-intrusive post-extraction detection banners keyed by episode `jobUID`.
    private(set) var banners: [UUID: [ShowSongAutoBanner]] = [:]
    /// Most recently updated episode with an active banner (shown when another page/episode is active).
    private(set) var latestBannerJobUID: UUID?
    /// Incremented after Songs mutations so Songs cards refresh signatures and episode Song Blocks.
    private(set) var revision: UInt64 = 0
    @ObservationIgnored var activeTask: Task<Void, Never>?
    @ObservationIgnored private var scanTasks: [UUID: (id: UUID, task: Task<Void, Never>)] = [:]

    func bumpRevision() {
        revision &+= 1
    }

    func setBanners(_ list: [ShowSongAutoBanner], for jobUID: UUID) {
        if list.isEmpty {
            banners.removeValue(forKey: jobUID)
            if latestBannerJobUID == jobUID {
                latestBannerJobUID = banners.keys.first
            }
        } else {
            banners[jobUID] = list
            latestBannerJobUID = jobUID
        }
    }

    func activeBanners(for selectedJobUID: UUID?) -> [ShowSongAutoBanner] {
        if let selectedJobUID, let list = banners[selectedJobUID], !list.isEmpty {
            return list
        }
        if let latest = latestBannerJobUID, let list = banners[latest], !list.isEmpty {
            return list
        }
        return []
    }

    func setScanTask(_ task: Task<Void, Never>, id: UUID, for jobUID: UUID) {
        scanTasks[jobUID]?.task.cancel()
        scanTasks[jobUID] = (id, task)
    }

    /// 21v (S-187): an episode has one scan at a time, and a scan that is no longer it changes nothing.
    func isCurrentScan(_ id: UUID, for jobUID: UUID) -> Bool { scanTasks[jobUID]?.id == id }

    func clearScanTask(_ id: UUID, for jobUID: UUID) {
        if isCurrentScan(id, for: jobUID) { scanTasks.removeValue(forKey: jobUID) }
    }

    /// Without an `id` it stops whichever scan the episode has.
    func cancelScan(_ id: UUID? = nil, for jobUID: UUID) {
        guard let scan = scanTasks[jobUID], id == nil || scan.id == id else { return }
        scan.task.cancel()
        scanTasks.removeValue(forKey: jobUID)
    }

    func clearJob(_ jobUID: UUID) {
        cancelScan(for: jobUID)
        setBanners([], for: jobUID)
    }

    func cancel() {
        activeTask?.cancel()
        activeTask = nil
        for scan in scanTasks.values { scan.task.cancel() }
        scanTasks.removeAll()
    }
}

// MARK: - Catalog, Legacy Surfacing & Metadata Updates

extension AppModel {
    /// Builds the unified `ShowSongCatalog` synchronously from currently loaded in-memory state.
    func showSongCatalogSync(
        for preset: ShowPreset,
        legacySignatures: [AcousticThemeSignature]? = nil,
        episodeSongBlocks: [ShowSongEpisodeBlockRef]? = nil
    ) -> ShowSongCatalog.Result {
        let signatures = legacySignatures ?? zgmfxStore.loadSignatures(presetUID: preset.uid)
        let blocks = episodeSongBlocks ?? loadedEpisodeSongBlocks(for: preset)
        return ShowSongCatalog.build(
            series: preset.series,
            marks: preset.seasonSongMarks,
            legacySignatures: signatures,
            openingTemplatePath: preset.openingTemplateASSPath,
            endingTemplatePath: preset.endingTemplateASSPath,
            perSlotTemplatePaths: preset.songTemplateASSPaths,
            episodeSongBlocks: blocks
        )
    }

    /// Loads legacy `AcousticThemeSignature`s and episode `ImportedKaraokeBlock`s off the main actor
    /// and returns the complete unified `ShowSongCatalog.Result` with zero data loss.
    func loadShowSongCatalog(for preset: ShowPreset) async -> ShowSongCatalog.Result {
        let presetUID = preset.uid
        let series = preset.series
        let marks = preset.seasonSongMarks
        let openingPath = preset.openingTemplateASSPath
        let endingPath = preset.endingTemplateASSPath
        let perSlotPaths = preset.songTemplateASSPaths
        let store = zgmfxStore
        let files = sessionFiles

        let jobsInfo: [(uid: UUID, title: String, sourcePath: String, loadedBlocks: [ImportedKaraokeBlock]?)] = seriesJobs(of: preset).map { job in
            let loaded = subReviewTools.songs.isLoaded(job.uid) ? karaokeSongs(of: job.uid) : nil
            return (job.uid, job.title, job.sourcePath, loaded)
        }

        let (signatures, blockRefs) = await BackgroundIO.run { () -> ([AcousticThemeSignature], [ShowSongEpisodeBlockRef]) in
            files.sync {}
            let sigs = store.loadSignatures(presetUID: presetUID)
            var refs: [ShowSongEpisodeBlockRef] = []
            for info in jobsInfo {
                let blocks = info.loadedBlocks ?? store.loadKaraokeState(jobUID: info.uid)?.importedBlocks ?? []
                let fileName = (info.sourcePath as NSString).lastPathComponent
                let epNum = series.episode(atPath: info.sourcePath)?.number ?? EpisodeNumberParser.number(in: fileName)
                for block in blocks {
                    let inferred = ShowSongMigration.inferredSlot(for: block) { section in
                        series.theme(section, fileName: fileName, episode: epNum).slot
                    }
                    refs.append(ShowSongEpisodeBlockRef(
                        episodeID: info.uid,
                        episodeTitle: info.title,
                        block: block,
                        inferredSlot: inferred
                    ))
                }
            }
            return (sigs, refs)
        }

        return ShowSongCatalog.build(
            series: series,
            marks: marks,
            legacySignatures: signatures,
            openingTemplatePath: openingPath,
            endingTemplatePath: endingPath,
            perSlotTemplatePaths: perSlotPaths,
            episodeSongBlocks: blockRefs
        )
    }

    private func loadedEpisodeSongBlocks(for preset: ShowPreset) -> [ShowSongEpisodeBlockRef] {
        let series = preset.series
        var refs: [ShowSongEpisodeBlockRef] = []
        for job in seriesJobs(of: preset) {
            let blocks = subReviewTools.songs.isLoaded(job.uid)
                ? karaokeSongs(of: job.uid)
                : (zgmfxStore.loadKaraokeState(jobUID: job.uid)?.importedBlocks ?? [])
            let fileName = (job.sourcePath as NSString).lastPathComponent
            let epNum = seriesEpisodeNumber(of: job, in: series)
            for block in blocks {
                let inferred = ShowSongMigration.inferredSlot(for: block) { section in
                    series.theme(section, fileName: fileName, episode: epNum).slot
                }
                refs.append(ShowSongEpisodeBlockRef(
                    episodeID: job.uid,
                    episodeTitle: job.title,
                    block: block,
                    inferredSlot: inferred
                ))
            }
        }
        return refs
    }

    /// True if `jobUID`'s Show Preset has any song with timed lines, legacy marks, or saved karaoke.
    func hasFixableSongs(for jobUID: UUID) -> Bool {
        _ = seasonMemoryRevision
        _ = subReviewTools.showSongs.revision
        guard let job = fetchJob(uid: jobUID), let preset = seriesPreset(for: job) else { return false }
        let series = preset.series
        if !series.templates.isEmpty || !series.karaokeBundles.isEmpty { return true }
        if !preset.seasonSongMarks.isEmpty { return true }
        return false
    }

    /// Updates a song's title, optional artist, and episode range in one `⌘Z` step without altering its lyrics or karaoke.
    func updateShowSongMetadata(
        title: String,
        artist: String?,
        episodesText: String,
        for slot: ThemeSlot,
        in presetUID: UUID,
        undoManager: UndoManager?
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        var series = preset.series
        let spans = EpisodeSpan.parse(episodesText)
        series.themes.setMetadata(title: title, artist: artist, episodes: spans, for: slot)
        inOneUndoStep(undoManager) {
            updatePresetSeries(series, for: presetUID, actionName: "Edit \(slot.title) Details", undoManager: undoManager)
        }
        subReviewTools.showSongs.bumpRevision()
    }

    /// Sets or clears the local `.ass` chapter automation template for one song slot in one `⌘Z` step.
    /// Keeps `OP1` synced with `openingTemplateASSPath` and `ED1` synced with `endingTemplateASSPath`.
    func updateShowSongTemplateASSPath(
        _ path: String?,
        for slot: ThemeSlot,
        in presetUID: UUID,
        undoManager: UndoManager?
    ) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        if slot == ThemeSlot(.op, 1) {
            updatePresetOPEDAutomation(
                skipOPEDChaptersInOCR: preset.skipOPEDChaptersInOCR,
                openingTemplateASSPath: path,
                endingTemplateASSPath: preset.endingTemplateASSPath,
                for: presetUID,
                undoManager: undoManager
            )
            subReviewTools.showSongs.bumpRevision()
            return
        }
        if slot == ThemeSlot(.ed, 1) {
            updatePresetOPEDAutomation(
                skipOPEDChaptersInOCR: preset.skipOPEDChaptersInOCR,
                openingTemplateASSPath: preset.openingTemplateASSPath,
                endingTemplateASSPath: path,
                for: presetUID,
                undoManager: undoManager
            )
            subReviewTools.showSongs.bumpRevision()
            return
        }
        let previous = preset.templateASSPath(for: slot)
        let cleaned = path?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        guard previous != cleaned else { return }
        preset.setTemplateASSPath(cleaned, for: slot)
        try? container.mainContext.save()
        invalidateExportContext()
        subReviewTools.showSongs.bumpRevision()
        inOneUndoStep(undoManager) {
            undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
                model.updateShowSongTemplateASSPath(previous, for: slot, in: presetUID, undoManager: undoManager)
            }
            undoManager?.setActionName("Update \(slot.title) .ass Template")
        }
    }

    /// Clears only the saved karaoke bundle of one song slot in one `⌘Z` step, keeping its lyrics and lines.
    func clearShowSongKaraoke(for slot: ThemeSlot, in presetUID: UUID, undoManager: UndoManager?) {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return }
        var series = preset.series
        guard series.karaokeBundle(slot) != nil else { return }
        series.setKaraokeBundle(nil, for: slot)
        inOneUndoStep(undoManager) {
            updatePresetSeries(series, for: presetUID, actionName: "Clear \(slot.title) Karaoke", undoManager: undoManager)
        }
        subReviewTools.showSongs.bumpRevision()
    }

    /// Losslessly consolidates legacy `SeasonSongMarks`, `AcousticThemeSignature`s, and episode Song Blocks into `ShowSeries`.
    @discardableResult
    func consolidateLegacySongs(for presetUID: UUID, undoManager: UndoManager?) async -> Bool {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return false }
        let catalog = await loadShowSongCatalog(for: preset)
        let legacySignatures = catalog.songs.compactMap { $0.audioSignatureIsLegacy ? $0.audioSignature : nil }
        let blocks = catalog.songs.flatMap(\.episodeSongBlocks)
        let consolidated = ShowSongMigration.consolidate(
            series: preset.series,
            marks: preset.seasonSongMarks,
            legacySignatures: legacySignatures,
            episodeSongBlocks: blocks
        )
        guard consolidated != preset.series else { return false }
        inOneUndoStep(undoManager) {
            updatePresetSeries(consolidated, for: presetUID, actionName: "Consolidate Legacy Songs", undoManager: undoManager)
        }
        subReviewTools.showSongs.bumpRevision()
        return true
    }

    // MARK: - Save to Songs (Requirement 3)

    /// Opens the **Save to Songs** sheet from the Karaoke page, a Song Block card, or Sub Review.
    func openSaveToSongs(
        source: SaveToSongsSource,
        jobUID: UUID? = nil,
        preferredSection: SongSection? = nil
    ) {
        guard flushPendingCueEdits() else { return }
        let resolvedJobUID: UUID? = switch source {
        case .karaokePage, .songBlock:
            jobUID ?? karaokeJobUID ?? selectedJobUID
        case .subReview:
            jobUID ?? selectedJobUID
        }
        guard let resolvedJobUID, let job = fetchJob(uid: resolvedJobUID) else { return }
        let preset = seriesPreset(for: job) ?? resolvedPreset(for: job)
        let series = preset?.series ?? .empty

        let detectedSection: SongSection = {
            if let preferredSection, preferredSection != .none { return preferredSection }
            switch source {
            case .songBlock(let blockID):
                if let block = karaokeSong(blockID, of: resolvedJobUID) {
                    if let parsed = ThemeSlot.parse(label: block.name) { return parsed.section }
                    if block.section != .none { return block.section }
                }
            case .karaokePage:
                if let importedSection = karaokeCues.imported?.section, importedSection != .none { return importedSection }
                if let chapter = karaokeSongChapterPresets.first(where: {
                    abs($0.startMs - karaokeSongStartMs) <= 5_000
                }) {
                    return chapter.kind == .ending ? .ed : .op
                }
            case .subReview:
                let selected = subReviewTargets.compactMap { fetchCue(uid: $0) }
                if let sec = selected.lazy.map(\.song.section).first(where: { $0 != .none }) { return sec }
                let cues = fetchCues(for: resolvedJobUID)
                if cues.contains(where: { !$0.isNoise && !$0.isSign && $0.song.section == .op }) { return .op }
                if cues.contains(where: { !$0.isNoise && !$0.isSign && $0.song.section == .ed }) { return .ed }
            }
            return .op
        }()

        let initialSlot: ThemeSlot = {
            if case .songBlock(let blockID) = source,
               let block = karaokeSong(blockID, of: resolvedJobUID),
               let parsed = ThemeSlot.parse(label: block.name) {
                return parsed
            }
            return themeAssignment(detectedSection, of: job, in: series).slot ?? ThemeSlot(detectedSection, 1)
        }()

        subReviewTools.showSongs.saveSheet = SaveToSongsSheetRequest(
            source: source,
            jobUID: resolvedJobUID,
            jobTitle: job.title,
            initialPresetUID: preset?.uid,
            initialSlot: initialSlot
        )
    }

    /// Builds a `ShowSongSaveCandidate` from the active episode's Karaoke page, Song Block, or Sub Review cues.
    func buildSaveToSongsCandidate(
        source: SaveToSongsSource,
        jobUID: UUID,
        slot: ThemeSlot,
        title: String,
        artist: String? = nil,
        episodes: [EpisodeSpan] = [],
        includeKaraoke: Bool = true,
        audioSignature: AcousticThemeSignature? = nil,
        fullAudioSignature: ShowSongAudioSignature? = nil
    ) -> ShowSongSaveCandidate? {
        guard let job = fetchJob(uid: jobUID) else { return nil }
        let preset = seriesPreset(for: job)
        let epNumber = preset.flatMap { seriesEpisodeNumber(of: job, in: $0.series) }
            ?? EpisodeNumberParser.number(in: (job.sourcePath as NSString).lastPathComponent)

        switch source {
        case .karaokePage:
            let doc = karaokeJobUID == jobUID ? karaokeDocument : zgmfxStore.loadKaraokeState(jobUID: jobUID)?.document
            let config = karaokeJobUID == jobUID ? karaokeRenderConfig : (zgmfxStore.loadKaraokeState(jobUID: jobUID)?.renderConfig ?? KaraokeRenderConfig())
            let beats = karaokeJobUID == jobUID ? karaokeBeatGrid : zgmfxStore.loadKaraokeState(jobUID: jobUID)?.beatGrid
            let rawJP = karaokeJobUID == jobUID ? karaokeLyricsText : (zgmfxStore.loadKaraokeState(jobUID: jobUID)?.rawLyrics ?? "")
            let rawEN = karaokeJobUID == jobUID ? karaokeTranslationText : (zgmfxStore.loadKaraokeState(jobUID: jobUID)?.rawTranslation ?? "")

            let episodeBlocks = karaokeSongs(of: jobUID)
            let matchingBlock = episodeBlocks.first {
                ThemeSlot.parse(label: $0.name) == slot || $0.section == slot.section
            } ?? (episodeBlocks.count == 1 ? episodeBlocks.first : nil)

            // Also capture any matching Sub Review CueKaraoke lines for this section.
            let subCues = fetchCues(for: jobUID).filter { !$0.isNoise && !$0.isSign && $0.song.section == slot.section }
            let sortedSub = subCues.sorted { ($0.startMs, $0.zoneRaw == "top" ? 0 : 1) < ($1.startMs, $1.zoneRaw == "top" ? 0 : 1) }
            let cueTimings: [ShowSongKaraokeBundle.CueTiming] = {
                guard let firstStart = sortedSub.first?.startMs else { return [] }
                let originCs = ShowSongTiming.snapMsToCs(firstStart)
                return sortedSub.enumerated().compactMap { idx, cue in
                    guard let k = cue.karaoke, k.fits(cue.editedText) else { return nil }
                    let relStart = max(0, ShowSongTiming.snapMsToCs(cue.startMs) - originCs)
                    let relEnd = max(relStart + 1, ShowSongTiming.snapMsToCs(cue.endMs) - originCs)
                    return ShowSongKaraokeBundle.CueTiming(
                        lineIndex: idx,
                        relativeStartCs: relStart,
                        relativeEndCs: relEnd,
                        text: cue.editedText,
                        song: cue.song,
                        zone: ZoneKind(rawValue: cue.zoneRaw) ?? .bottom,
                        karaoke: k
                    )
                }
            }()

            let bundle: ShowSongKaraokeBundle? = includeKaraoke
                ? ShowSongKaraokeBundle.fromKaraokePage(
                    slot: slot,
                    document: doc,
                    renderConfig: config,
                    songBlock: matchingBlock,
                    cueTimings: cueTimings,
                    beatGrid: beats,
                    sourceEpisodeID: jobUID,
                    sourceEpisodeTitle: job.title
                )
                : nil

            let lyrics: ThemeLyrics = {
                if let doc, !doc.lines.isEmpty {
                    let jp = doc.lines.map(\.japanese).filter { !$0.isEmpty }.joined(separator: "\n")
                    let ro = doc.lines.map(\.romaji).filter { !$0.isEmpty }.joined(separator: "\n")
                    let en = doc.lines.map(\.translation).filter { !$0.isEmpty && $0 != KaraokeCueBlock.noTranslation }.joined(separator: "\n")
                    return ThemeLyrics(
                        japaneseLyrics: jp.isEmpty ? rawJP : jp,
                        romajiLyrics: ro,
                        englishLyrics: en.isEmpty ? rawEN : en
                    )
                }
                return ThemeLyrics(japaneseLyrics: rawJP, romajiLyrics: "", englishLyrics: rawEN)
            }()

            let template: SeasonThemeTemplate? = {
                if let lines = SeasonThemeTemplateEngine.lines(of: slot.section, in: themeCues(of: jobUID)), !lines.isEmpty {
                    return SeasonThemeTemplate(
                        slot: slot, episodeID: jobUID, episodeTitle: job.title,
                        episodeNumber: epNumber, lines: lines, savedAt: .now, isExplicitlySaved: true
                    )
                }
                if let bundle, let synthesized = ShowSongMigration.template(from: bundle) {
                    return synthesized
                }
                if let doc, !doc.lines.isEmpty,
                   let tempBundle = ShowSongKaraokeBundle.fromKaraokePage(
                       slot: slot, document: doc, renderConfig: config, songBlock: matchingBlock,
                       sourceEpisodeID: jobUID, sourceEpisodeTitle: job.title
                   ) {
                    return ShowSongMigration.template(from: tempBundle)
                }
                return nil
            }()

            guard !lyrics.isEmpty || template != nil || bundle != nil else { return nil }
            var summaryParts: [String] = ["Karaoke Page"]
            if let doc, !doc.lines.isEmpty { summaryParts.append("\(doc.lines.count) lines") }
            if let bundle { summaryParts.append(ShowSongSaveDiff.karaokeSummary(bundle)) }
            return ShowSongSaveCandidate(
                slot: slot,
                title: title,
                artist: artist,
                episodes: episodes,
                lyrics: lyrics.isEmpty ? nil : lyrics,
                template: template,
                karaokeBundle: bundle,
                audioSignature: audioSignature,
                fullAudioSignature: fullAudioSignature,
                sourceSummary: summaryParts.joined(separator: " · ")
            )

        case .songBlock(let blockID):
            guard let block = karaokeSong(blockID, of: jobUID) else { return nil }
            let bundle = includeKaraoke ? ShowSongKaraokeBundle.fromSubReviewCues(
                slot: slot,
                songStartMs: SeasonThemeTemplateEngine.start(of: block),
                timedCues: [],
                songBlock: block,
                sourceEpisodeID: jobUID,
                sourceEpisodeTitle: job.title
            ) : nil
            let template = ShowSongMigration.template(from: block, slot: slot, episodeID: jobUID, episodeTitle: job.title).map { tpl in
                var copy = tpl
                copy.isExplicitlySaved = true
                return copy
            }
            let lyricTexts = block.lines.map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            let hasJP = lyricTexts.contains(where: ShowSongMigration.containsJapaneseScript)
            let lyrics = lyricTexts.isEmpty ? nil : ThemeLyrics(
                japaneseLyrics: hasJP ? lyricTexts.joined(separator: "\n") : "",
                romajiLyrics: hasJP ? "" : lyricTexts.joined(separator: "\n"),
                englishLyrics: ""
            )
            return ShowSongSaveCandidate(
                slot: slot,
                title: title,
                artist: artist,
                episodes: episodes,
                lyrics: lyrics,
                template: template,
                karaokeBundle: bundle,
                audioSignature: audioSignature,
                fullAudioSignature: fullAudioSignature,
                sourceSummary: "Song Block “\(block.name)” · \(block.lines.count) lines · \(block.effects.count) fx rows"
            )

        case .subReview:
            let allCues = fetchCues(for: jobUID).filter { !$0.isNoise && !$0.isSign }
            let taggedCues = allCues.filter { $0.song.section == slot.section }
            let sourceCues: [SubtitleCue] = {
                if !taggedCues.isEmpty { return taggedCues }
                let selected = subReviewTargets.compactMap { id in allCues.first { $0.uid == id } }
                return selected
            }()
            let sorted = sourceCues.filter { $0.endMs > $0.startMs }
                .sorted { ($0.startMs, $0.zoneRaw == "top" ? 0 : 1) < ($1.startMs, $1.zoneRaw == "top" ? 0 : 1) }
            guard let firstStart = sorted.first?.startMs else { return nil }

            let templateLines: [SeasonThemeLine]
            if !taggedCues.isEmpty,
               let clustered = SeasonThemeTemplateEngine.lines(of: slot.section, in: themeCues(of: jobUID)),
               !clustered.isEmpty {
                templateLines = clustered
            } else {
                templateLines = sorted.map { cue in
                    SeasonThemeLine(
                        relativeStart: cue.startMs - firstStart,
                        relativeEnd: cue.endMs - firstStart,
                        text: cue.editedText,
                        secondaryText: cue.secondaryText,
                        isDualSpeaker: cue.isDualSpeaker,
                        honorificsJSON: cue.sttHonorificsJSON,
                        song: cue.song.section == .none ? SongTag(section: slot.section, isKaraoke: cue.karaoke != nil || KaraokeCueImport.isRomaji(cue.editedText)) : cue.song,
                        zone: ZoneKind(rawValue: cue.zoneRaw) ?? .bottom,
                        isItalic: cue.isItalic,
                        bounds: cue.typesetBounds
                    )
                }
            }
            guard !templateLines.isEmpty else { return nil }

            let template = SeasonThemeTemplate(
                slot: slot,
                episodeID: jobUID,
                episodeTitle: job.title,
                episodeNumber: epNumber,
                lines: templateLines,
                savedAt: .now,
                isExplicitlySaved: true
            )

            // Collect timed CueKaraoke entries and matching Song Block if present.
            let timedEntries: [(lineIndex: Int?, startMs: Int, endMs: Int, text: String, song: SongTag, zone: ZoneKind, karaoke: CueKaraoke)] = sorted.compactMap { cue in
                guard let k = cue.karaoke, k.fits(cue.editedText) else { return nil }
                let lineIdx = templateLines.firstIndex {
                    $0.text == cue.editedText && abs((firstStart + $0.relativeStart) - cue.startMs) <= 20
                }
                return (lineIdx, cue.startMs, cue.endMs, cue.editedText, cue.song, ZoneKind(rawValue: cue.zoneRaw) ?? .bottom, k)
            }
            let matchingBlock = karaokeSongs(of: jobUID).first {
                ThemeSlot.parse(label: $0.name) == slot || $0.section == slot.section
            }
            let bundle: ShowSongKaraokeBundle? = includeKaraoke
                ? ShowSongKaraokeBundle.fromSubReviewCues(
                    slot: slot,
                    songStartMs: firstStart,
                    timedCues: timedEntries,
                    songBlock: matchingBlock,
                    sourceEpisodeID: jobUID,
                    sourceEpisodeTitle: job.title
                )
                : nil

            // Group lyrics into Japanese / Romaji / English cleanly.
            var jpLines: [String] = [], roLines: [String] = [], enLines: [String] = []
            for line in templateLines {
                let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                if ShowSongMigration.containsJapaneseScript(text) {
                    jpLines.append(text)
                } else if line.song.isKaraoke || KaraokeCueImport.isRomaji(text) {
                    roLines.append(text)
                } else {
                    enLines.append(text)
                }
            }
            let lyrics = ThemeLyrics(
                japaneseLyrics: jpLines.joined(separator: "\n"),
                romajiLyrics: roLines.joined(separator: "\n"),
                englishLyrics: enLines.joined(separator: "\n")
            )

            var summaryParts = ["Sub Review", "\(templateLines.count) \(templateLines.count == 1 ? "line" : "lines")"]
            if !timedEntries.isEmpty { summaryParts.append("\(timedEntries.count) syllable-timed") }
            if let matchingBlock, includeKaraoke { summaryParts.append("Song Block “\(matchingBlock.name)”") }

            return ShowSongSaveCandidate(
                slot: slot,
                title: title,
                artist: artist,
                episodes: episodes,
                lyrics: lyrics.isEmpty ? nil : lyrics,
                template: template,
                karaokeBundle: bundle,
                audioSignature: audioSignature,
                fullAudioSignature: fullAudioSignature,
                sourceSummary: summaryParts.joined(separator: " · ")
            )
        }
    }

    /// Commits a `ShowSongSaveCandidate` into the Show Preset's `ShowSeries` in one atomic `⌘Z` step.
    /// Never wipes an existing saved karaoke bundle unless `candidate.karaokeBundle` supplies a replacement
    /// or `keepExistingKaraoke` is explicitly `false`.
    @discardableResult
    func saveSongCandidate(
        _ candidate: ShowSongSaveCandidate,
        to presetUID: UUID,
        keepExistingKaraoke: Bool = true,
        assignPresetToJob jobUID: UUID? = nil,
        undoManager: UndoManager?
    ) -> Bool {
        guard let preset = fetchPresets().first(where: { $0.uid == presetUID }) else { return false }
        var series = preset.series
        let slot = candidate.slot

        let resolvedTitle = candidate.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (series.themes[slot]?.title ?? slot.title)
            : candidate.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedEpisodes = candidate.episodes.isEmpty ? (series.themes[slot]?.episodes ?? []) : candidate.episodes
        let resolvedArtist = candidate.artist ?? series.themes[slot]?.artist
        series.themes.setMetadata(title: resolvedTitle, artist: resolvedArtist, episodes: resolvedEpisodes, for: slot)

        if let lyrics = candidate.lyrics, !lyrics.isEmpty {
            series.themes.setLyrics(lyrics, for: slot)
        }

        if var template = candidate.template {
            template.slot = slot
            template.isExplicitlySaved = true
            series.setTemplate(template, for: slot)
        }

        if var bundle = candidate.karaokeBundle, !bundle.isEmpty {
            bundle.slot = slot
            series.setKaraokeBundle(bundle, for: slot)
        } else if !keepExistingKaraoke {
            series.setKaraokeBundle(nil, for: slot)
        }

        let resolvedSigRecord = candidate.fullAudioSignature
            ?? candidate.audioSignature.map { ShowSongAudioSignature(slot: slot, signature: $0) }
        if let sigRecord = resolvedSigRecord {
            series.setAudioSignatureRecord(sigRecord, for: slot)
        }

        let actionName = "Save \(slot.title) to Songs"
        inOneUndoStep(undoManager) {
            if let jobUID, let job = fetchJob(uid: jobUID), job.presetUID != presetUID {
                assignPreset(preset, to: jobUID, undoManager: undoManager)
            }
            updatePresetSeries(series, for: presetUID, actionName: actionName, undoManager: undoManager)
            undoManager?.setActionName(actionName)
        }

        if let sigRecord = resolvedSigRecord {
            let store = zgmfxStore
            let coarse = sigRecord.signature
            Task {
                _ = await BackgroundIO.run { try? store.mergeSignatures([coarse], presetUID: presetUID) }
            }
        }
        subReviewTools.showSongs.bumpRevision()
        subReviewTools.showSongs.notice = ShowSongStatusNotice(
            text: "Saved \(slot.title) (\(resolvedTitle)) to “\(preset.name)” Songs.",
            isError: false
        )
        return true
    }

    /// 21n (S-178): Automatically captures the song's `ShowSongAudioSignature` (coarse + compact fine-alignment
    /// reference) off `@MainActor` when episode audio is available, then commits everything in ONE `⌘Z` step.
    @discardableResult
    func saveSongCandidateCapturingAudio(
        _ candidate: ShowSongSaveCandidate,
        source: SaveToSongsSource,
        from jobUID: UUID,
        to presetUID: UUID,
        keepExistingKaraoke: Bool = true,
        undoManager: UndoManager?,
        pcmLoader: (@Sendable (_ startMs: Int, _ endMs: Int) async throws -> [Float]?)? = nil
    ) async -> Bool {
        var enriched = candidate
        if let span = resolveSongSpan(for: candidate.slot, source: source, in: jobUID, template: candidate.template) {
            let run = activity("Save to Songs", page: source == .subReview ? .sttCompare : .karaoke, jobUID: jobUID, step: "Capturing \(candidate.slot.title) audio signature…")
            defer { run.finish() }
            if let captured = await captureSongAudioSignature(
                for: jobUID,
                slot: candidate.slot,
                linesStartMs: span.linesStartMs,
                linesEndMs: span.linesEndMs,
                preferredChapter: span.chapter,
                pcmLoader: pcmLoader
            ) {
                enriched.fullAudioSignature = captured
                enriched.audioSignature = captured.signature
            }
        }
        guard !Task.isCancelled else { return false }
        return saveSongCandidate(
            enriched,
            to: presetUID,
            keepExistingKaraoke: keepExistingKaraoke,
            assignPresetToJob: jobUID,
            undoManager: undoManager
        )
    }

    // MARK: - Fix OP/ED Preview & Atomic Apply (Requirements 4 & 5)

    /// Opens the **Fix OP/ED** sheet from Sub Review or from the **Songs** section in Presets & Glossary.
    func openFixOPED(for jobUID: UUID, slot: ThemeSlot? = nil, sourcePage: SidebarItem = .sttCompare) {
        guard flushPendingCueEdits(), let job = fetchJob(uid: jobUID), let preset = seriesPreset(for: job) else { return }
        subReviewTools.showSongs.fixSheet = FixOPEDSheetRequest(
            jobUID: jobUID,
            presetUID: preset.uid,
            initialSlot: slot,
            sourcePage: sourcePage
        )
    }

    /// Collects the dictionary of known words (macOS spellchecker + Show Preset glossary & character names)
    /// on `@MainActor` so off-main `ShowSongFixEngine.preview` calls stay strictly `Sendable`.
    func knownDialogueWords(for cues: [SubtitleCue], preset: ShowPreset?) -> Set<String> {
        let texts = cues.map(\.editedText)
        let isKnown = dictionaryCheck(for: texts)
        var words = Set<String>()
        for text in texts {
            for token in GlossarySpellcheckSupport.words(in: text) {
                if isKnown(token.text) {
                    words.insert(token.text.lowercased())
                }
            }
        }
        if let preset {
            for entry in preset.glossaryEntries {
                for token in GlossarySpellcheckSupport.words(in: entry.term) {
                    words.insert(token.text.lowercased())
                }
            }
            for character in preset.characterSheet.characters {
                for token in GlossarySpellcheckSupport.words(in: character.canonicalName) {
                    words.insert(token.text.lowercased())
                }
            }
        }
        return words
    }

    func fixCues(for jobUID: UUID) -> [ShowSongFixCue] {
        fetchCues(for: jobUID).filter { !$0.isNoise }.map { cue in
            ShowSongFixCue(
                id: cue.uid,
                startMs: cue.startMs,
                endMs: cue.endMs,
                text: cue.editedText,
                secondaryText: cue.secondaryText,
                isDualSpeaker: cue.isDualSpeaker,
                honorificsJSON: cue.sttHonorificsJSON,
                song: cue.song,
                zone: ZoneKind(rawValue: cue.zoneRaw) ?? .bottom,
                isItalic: cue.isItalic,
                bounds: cue.typesetBounds,
                locks: cue.cueLocks,
                isSign: cue.isSign,
                karaoke: cue.karaoke
            )
        }
    }

    /// Synchronous preview helper (used for instant offset nudges and unit tests).
    func fixOPEDPreviewSync(
        song: ShowSong,
        for jobUID: UUID,
        startOffsetMs: Int = 0,
        customStartMs: Int? = nil,
        includeKaraoke: Bool = false,
        audioMatch: ShowSongAudioMatch? = nil
    ) -> ShowSongFixPreview? {
        guard let job = fetchJob(uid: jobUID) else { return nil }
        let preset = seriesPreset(for: job)
        let rawCues = fetchCues(for: jobUID)
        let knownWords = knownDialogueWords(for: rawCues, preset: preset)
        let cues = fixCues(for: jobUID)
        let existingBlockNames = Set(karaokeSongs(of: jobUID).map(\.name))
        return ShowSongFixEngine.preview(
            song: song,
            cues: cues,
            chapters: job.probedChapters,
            durationMs: durationMs(of: job),
            startOffsetMs: startOffsetMs,
            customStartMs: customStartMs,
            includeKaraoke: includeKaraoke,
            audioMatch: audioMatch,
            existingSongBlockNames: existingBlockNames,
            splitsMorae: karaokePipeline.splitsMorae,
            isKnownWord: { knownWords.contains($0.lowercased()) }
        )
    }

    /// Computes a **Fix OP/ED** preview off `@MainActor` (audio first, then lyrics, then chapter),
    /// routing progress strictly through `ActivityCenter` with zero live progress state on `AppModel`.
    func computeFixOPEDPreview(
        song: ShowSong,
        for jobUID: UUID,
        startOffsetMs: Int = 0,
        customStartMs: Int? = nil,
        includeKaraoke: Bool = false,
        precomputedAudioMatch: ShowSongAudioMatch? = nil,
        episodeIndex: AcousticEpisodeIndex? = nil,
        resolveAudio: Bool = true,
        sourcePage: SidebarItem = .sttCompare
    ) async -> (preview: ShowSongFixPreview, episodeIndex: AcousticEpisodeIndex?)? {
        guard let job = fetchJob(uid: jobUID) else { return nil }
        await loadKaraokeSongs(of: jobUID)
        guard !Task.isCancelled else { return nil }
        let preset = seriesPreset(for: job)
        let rawCues = fetchCues(for: jobUID)
        let knownWords = knownDialogueWords(for: rawCues, preset: preset)
        let cues = fixCues(for: jobUID)
        let chapters = job.probedChapters
        let duration = durationMs(of: job)
        let existingBlockNames = Set(karaokeSongs(of: jobUID).map(\.name))
        let splitsMorae = karaokePipeline.splitsMorae

        let run = activity(
            "Fix OP/ED",
            page: sourcePage,
            jobUID: jobUID,
            step: song.hasAudioSignature && precomputedAudioMatch == nil && resolveAudio
                ? "Matching \(song.label) by audio…"
                : "Matching \(song.label)…"
        )
        defer { run.finish() }

        var cachedIndex = episodeIndex
        var resolvedAudioMatch = precomputedAudioMatch
        if resolvedAudioMatch == nil, resolveAudio, let sigRecord = song.fullAudioSignature {
            do {
                if cachedIndex == nil, let pcm = try await decodeEpisodePCM16k(for: jobUID), !pcm.isEmpty {
                    run.report("Indexing episode audio…", fraction: 0.35)
                    cachedIndex = try await AcousticEpisodeIndex.make(samples: pcm)
                }
                if let index = cachedIndex {
                    run.report("Aligning \(song.label) audio…", fraction: 0.70)
                    resolvedAudioMatch = try await ShowSongAudioMatcher.match(songSignature: sigRecord, in: index)
                }
            } catch is CancellationError {
                return nil
            } catch {
                // Fall back gracefully to lyrics / chapter matching if audio decoding fails.
            }
        }
        guard !Task.isCancelled else { return nil }

        let finalAudioMatch = resolvedAudioMatch
        let preview: ShowSongFixPreview? = await BackgroundIO.run {
            guard !Task.isCancelled else { return nil }
            return ShowSongFixEngine.preview(
                song: song,
                cues: cues,
                chapters: chapters,
                durationMs: duration,
                startOffsetMs: startOffsetMs,
                customStartMs: customStartMs,
                includeKaraoke: includeKaraoke,
                audioMatch: finalAudioMatch,
                existingSongBlockNames: existingBlockNames,
                splitsMorae: splitsMorae,
                isKnownWord: { knownWords.contains($0.lowercased()) }
            )
        }
        guard !Task.isCancelled, let preview else { return nil }
        return (preview, cachedIndex)
    }

    /// Convenience overload preserving `21m` call sites returning `ShowSongFixPreview?`.
    func computeFixOPEDPreview(
        song: ShowSong,
        for jobUID: UUID,
        startOffsetMs: Int = 0,
        customStartMs: Int? = nil,
        includeKaraoke: Bool = false,
        sourcePage: SidebarItem = .sttCompare
    ) async -> ShowSongFixPreview? {
        await computeFixOPEDPreview(
            song: song,
            for: jobUID,
            startOffsetMs: startOffsetMs,
            customStartMs: customStartMs,
            includeKaraoke: includeKaraoke,
            precomputedAudioMatch: nil,
            episodeIndex: nil,
            resolveAudio: true,
            sourcePage: sourcePage
        )?.preview
    }

    /// Applies a **Fix OP/ED** preview in ONE atomic `⌘Z` step:
    /// - Corrects misread lines, adds missing song lines, and removes split OCR fragments.
    /// - Strictly preserves locked lines (`CueLockFlags.text` / `.timing`), signs, and overlapping dialogue.
    /// - When `preview.includeKaraoke` is ON, also applies centisecond-snapped `CueKaraoke`,
    ///   carries the Song Block via `SeasonThemeTemplateEngine.carried(_:toStartMs:offsetMs:)`,
    ///   and restores the shifted Karaoke page lines (`leadCs` + 21g `hasGuide`/`PopOffFallConfig`).
    @discardableResult
    func applyFixOPED(
        _ preview: ShowSongFixPreview,
        to jobUID: UUID,
        presetUID: UUID,
        undoManager: UndoManager?
    ) -> Bool {
        guard preview.hasChanges, flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return false }
        let context = container.mainContext
        let existingCues = fetchCues(for: jobUID)
        let live = Dictionary(existingCues.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        let previous = CueBatchState(job, cues: existingCues, selection: selectedCueUID, chapters: true)

        let actionName = preview.includeKaraoke ? "Fix \(preview.songLabel) with Karaoke" : "Fix \(preview.songLabel)"
        var firstChangedCue: UUID?
        var appliedCueMutation = false

        // 1. Delete split OCR fragments (strictly unlocked, non-sign).
        for removal in preview.removals {
            guard let cue = live[removal.cueID], !cue.isSign, cue.cueLocks.permits(structural: true) else { continue }
            context.delete(cue)
            appliedCueMutation = true
        }

        // 2. Apply corrections (strictly unlocked, non-sign).
        for correction in preview.corrections {
            guard let cue = live[correction.cueID], !cue.isSign, cue.cueLocks.permits(structural: true) else { continue }
            let line = correction.line
            (cue.startMs, cue.endMs) = (correction.afterStartMs, correction.afterEndMs)
            (cue.editedText, cue.secondaryText, cue.isDualSpeaker) = (line.text, line.secondaryText, line.isDualSpeaker)
            (cue.song, cue.zoneRaw, cue.isItalic) = (line.song, line.zone.rawValue, line.isItalic)
            cue.sttHonorificsJSON = line.honorificsJSON
            cue.typesetBounds = line.bounds
            (cue.flagReasonsRaw, cue.isVerified, cue.isMissingLineProbe, cue.isTextClipped) = ("", true, false, false)
            (cue.hasLowTimingConfidence, cue.timingWarningReason) = (false, nil)
            (cue.userModifiedText, cue.userModifiedTiming) = (true, true)
            if preview.includeKaraoke, let karaoke = correction.karaoke {
                cue.karaoke = karaoke
            }
            if firstChangedCue == nil { firstChangedCue = cue.uid }
            appliedCueMutation = true
        }

        // 3. Insert missing song lines.
        for addition in preview.additions {
            let line = addition.line
            let cue = SubtitleCue(
                jobUID: jobUID,
                index: 0,
                startMs: addition.startMs,
                endMs: addition.endMs,
                engineAText: "",
                engineBText: "",
                editedText: line.text
            )
            (cue.secondaryText, cue.isDualSpeaker) = (line.secondaryText, line.isDualSpeaker)
            (cue.song, cue.zoneRaw, cue.isItalic) = (line.song, line.zone.rawValue, line.isItalic)
            cue.sttHonorificsJSON = line.honorificsJSON
            cue.typesetBounds = line.bounds
            (cue.flagReasonsRaw, cue.isVerified, cue.isMissingLineProbe, cue.isTextClipped) = ("", true, false, false)
            (cue.hasLowTimingConfidence, cue.timingWarningReason) = (false, nil)
            (cue.userModifiedText, cue.userModifiedTiming) = (true, true)
            if preview.includeKaraoke, let karaoke = addition.karaoke {
                cue.karaoke = karaoke
            }
            context.insert(cue)
            if firstChangedCue == nil { firstChangedCue = cue.uid }
            appliedCueMutation = true
        }

        if let selected = selectedCueUID, preview.removals.contains(where: { $0.cueID == selected }) {
            selectedCueUID = firstChangedCue
        }
        if appliedCueMutation {
            reindexCues(for: jobUID)
        }
        lastBatchSkippedLockedCount = preview.skippedLockedCount

        // Capture pre-apply karaoke state BEFORE mutating Song Blocks so single-step ⌘Z restores cleanly.
        let previousKaraokeState: ZGMFXKaraokeState? = (preview.includeKaraoke && preview.shiftedDocument != nil)
            ? ((karaokeJobUID == jobUID) ? currentKaraokeState() : zgmfxStore.loadKaraokeState(jobUID: jobUID))
            : nil

        var saved = true
        inOneUndoStep(undoManager) {
            if appliedCueMutation {
                saved = finishCueBatch(previous, name: actionName, manager: undoManager)
            }
            guard saved else { return }

            // 4. Optional Karaoke assets (ONLY when With Karaoke is ON).
            if preview.includeKaraoke {
                if let carriedBlock = preview.shiftedSongBlock {
                    let kept = karaokeSongs(of: jobUID).filter { $0.name != carriedBlock.name }
                    let updated = (kept + [carriedBlock]).sorted { ($0.startMs, $0.name) < ($1.startMs, $1.name) }
                    setKaraokeSongs(updated, of: jobUID, name: actionName, undoManager: undoManager)
                }
                if let shiftedDoc = preview.shiftedDocument {
                    let currentBlocks = karaokeSongs(of: jobUID)
                    let rawJP = shiftedDoc.lines.map(\.japanese).joined(separator: "\n")
                    let rawEN = shiftedDoc.lines.map(\.translation)
                        .contains(where: { !$0.isEmpty })
                        ? shiftedDoc.lines.map { $0.translation.isEmpty ? KaraokeCueBlock.noTranslation : $0.translation }.joined(separator: "\n")
                        : ""
                    let nextState = ZGMFXKaraokeState(
                        rawLyrics: rawJP,
                        rawTranslation: rawEN,
                        requestedCutMode: .tvSize,
                        songStartMs: shiftedDoc.songStartMs,
                        songEndMs: shiftedDoc.songEndMs,
                        renderConfig: preview.shiftedRenderConfig ?? previousKaraokeState?.renderConfig ?? KaraokeRenderConfig(),
                        document: shiftedDoc,
                        importedBlocks: currentBlocks.isEmpty ? previousKaraokeState?.importedBlocks : currentBlocks,
                        beatGrid: preview.shiftedBeatGrid ?? previousKaraokeState?.beatGrid,
                        cueLinks: previousKaraokeState?.cueLinks
                    )
                    applyEpisodeKaraokeState(nextState, restoring: previousKaraokeState, for: jobUID, actionName: actionName, undoManager: undoManager)
                }
            }

            // Record slot choice on the series if this episode picked a different song slot than listed.
            if let preset = fetchPresets().first(where: { $0.uid == presetUID }) {
                var series = preset.series
                let fileName = (job.sourcePath as NSString).lastPathComponent
                if themeAssignment(preview.slot.section, of: job, in: series).slot != preview.slot {
                    series.choose(preview.slot.number, for: preview.slot.section, fileName: fileName)
                    updatePresetSeries(series, for: presetUID, actionName: actionName, undoManager: undoManager)
                }
            }

            undoManager?.setActionName(actionName)
        }

        if saved {
            subReviewTools.showSongs.bumpRevision()
        }
        return saved
    }

    /// Replaces one episode's `ZGMFXKaraokeState` (page document/config/beats) with full undo support.
    @discardableResult
    func applyEpisodeKaraokeState(
        _ next: ZGMFXKaraokeState?,
        restoring previous: ZGMFXKaraokeState?,
        for jobUID: UUID,
        actionName: String,
        undoManager: UndoManager?
    ) -> Bool {
        let store = zgmfxStore
        let active = karaokeJobUID == jobUID
        var resolved = next
        if active {
            if resolved == nil { resolved = ZGMFXKaraokeState(rawLyrics: "", songStartMs: 0, songEndMs: 0) }
            resolved?.importedBlocks = karaokeSongs(of: jobUID).nilIfEmpty
        }
        do {
            try sessionFiles.sync { try store.saveKaraokeState(resolved, jobUID: jobUID, isActive: active) }
        } catch {
            karaokeErrorMessage = error.localizedDescription
            return false
        }
        if active, let resolved { applyKaraokeState(resolved) }
        invalidateExportContext()

        let needsGroup = undoManager.map { !$0.groupsByEvent && $0.groupingLevel == 0 } ?? false
        if needsGroup { undoManager?.beginUndoGrouping() }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.applyEpisodeKaraokeState(previous, restoring: next, for: jobUID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
        if needsGroup { undoManager?.endUndoGrouping() }
        return true
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

private extension Array {
    var nilIfEmpty: Self? { isEmpty ? nil : self }
}
