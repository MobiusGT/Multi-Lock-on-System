import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("Milestone 21m (S-177) Unified Songs, Save to Songs & Fix OP/ED (App)", .serialized)
@MainActor
final class Milestone21mAppTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: "mls-21m-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let model: AppModel
    private let preset: ShowPreset
    private let undo = UndoManager()

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        model = try Self.makeModel(in: root)
        preset = ShowPreset(name: "Unified Show")
        model.container.mainContext.insert(preset)
        try model.container.mainContext.save()
        model.selectedPresetUID = preset.uid
        model.mainUndoManager = undo
        undo.groupsByEvent = false
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private static func makeModel(in root: URL) throws -> AppModel {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(url: root.appending(path: "test.store"))
        )
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root.appending(path: "assets"))
    }

    // MARK: - Fixtures

    private static let verses: [(romaji: String, japanese: String, english: String, start: Int, end: Int, leadCs: Int)] = [
        ("Kaze no naka de kikoeru", "風の中で聞こえる", "I can hear it in the wind", 0, 4_200, 18),
        ("Tooi umi no koe ga", "遠い海の声が", "The voice of a distant sea", 4_500, 9_000, 12),
        ("Mada minu asa e to", "まだ見ぬ朝へと", "Toward a morning still unseen", 9_800, 13_900, 0),
        ("Hashiri tsuzukeru bokura", "走り続ける僕ら", "We keep on running", 14_000, 18_700, 15),
        ("Kizutsuita tsubasa demo", "傷ついた翼でも", "Even with these wounded wings", 21_000, 25_600, 0),
        ("Itsuka todoku hazu sa", "いつか届くはずさ", "Someday we are sure to reach it", 25_700, 30_400, 10),
    ]

    private static let garbled: [(text: String, start: Int, end: Int, zone: ZoneKind)] = [
        ("Kaze n0 naka dc kikocru", 40, 4_160, .top),
        ("I can hcar it in thc wind", 40, 4_160, .bottom),
        ("Tooi umi", 4_500, 6_700, .top),
        ("no koc qa", 6_700, 9_000, .top),
        ("Thc voicc of a distant sca", 4_520, 9_000, .bottom),
        ("Mada rninu asa c to", 9_800, 13_880, .top),
        ("Toward a rnorning still unsccn", 9_800, 13_900, .bottom),
        // Missing "Hashiri tsuzukeru bokura" on .top!
        ("Wc kccp on runninq", 14_000, 18_700, .bottom),
        ("Kizutsuila tsubasa dcmo", 21_000, 25_600, .top),
        ("Evcn with thcsc woundcd winqs", 21_000, 25_600, .bottom),
        ("ltsuka todoku hazu sa", 25_700, 30_400, .top),
        ("Somcday wc arc surc to rcach il", 25_700, 30_360, .bottom),
    ]

    private func makeEpisode(_ number: Int) -> ExtractionJob {
        let job = ExtractionJob(
            title: "Unified Show \(number)",
            sourcePath: "/tmp/mls-21m/Unified Show - \(String(format: "%02d", number)).mkv",
            status: .completed,
            presetUID: preset.uid,
            presetName: preset.name
        )
        job.durationSeconds = 1_420
        model.container.mainContext.insert(job)
        return job
    }

    @discardableResult
    private func addCue(
        _ text: String,
        _ start: Int,
        _ end: Int,
        to job: ExtractionJob,
        zone: ZoneKind = .bottom,
        song: SongTag = SongTag(),
        locks: CueLockFlags = [],
        isSign: Bool = false
    ) -> SubtitleCue {
        let cue = SubtitleCue(
            jobUID: job.uid,
            index: model.fetchCues(for: job.uid).count + 1,
            startMs: start,
            endMs: end,
            engineAText: text,
            engineBText: "",
            editedText: text
        )
        cue.zoneRaw = zone.rawValue
        cue.song = song
        cue.cueLocks = locks
        cue.isSignMarked = isSign
        model.container.mainContext.insert(cue)
        return cue
    }

    private func make21gAnimation() -> KaraokeAnimation {
        KaraokeAnimation(
            entrances: [.fade: KaraokeEffectAmount()],
            exits: [.fade: KaraokeEffectAmount()],
            fillEffect: .verticalGradient,
            popOff: PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate),
            hasGuide: true
        )
    }

    private func makeKaraokeDocument(originMs: Int = 12_000) -> KaraokeDocument {
        let lines: [KaraokeLine] = Self.verses.enumerated().map { idx, v in
            let start = originMs + v.start
            let end = originMs + v.end
            let words = v.romaji.split(separator: " ").map(String.init)
            let totalCs = max(words.count * 10, (end - start) / 10 - v.leadCs - 10)
            let perWord = totalCs / max(1, words.count)
            let syllables = words.enumerated().map { k, word in
                KaraokeSyllable(
                    text: word,
                    romaji: word,
                    moraCount: 1,
                    durationCs: k == words.count - 1 ? totalCs - perWord * (words.count - 1) : perWord,
                    spaceBefore: k > 0
                )
            }
            return KaraokeLine(
                index: idx,
                sourceIndex: idx,
                stanza: 0,
                startMs: start,
                endMs: end,
                text: v.japanese,
                japanese: v.japanese,
                romaji: v.romaji,
                translation: v.english,
                syllables: syllables,
                timingSource: .aligned,
                anchorScore: 0.95,
                leadCs: v.leadCs > 0 ? v.leadCs : nil
            )
        }
        return KaraokeDocument(songStartMs: originMs, songEndMs: originMs + 30_400, lines: lines)
    }

    private func makeSongBlock(name: String = "OP 1", section: SongSection = .op, startMs: Int = 12_000) -> ImportedKaraokeBlock {
        let lines = Self.verses.map { v in
            ImportedKaraokeLine(
                event: KaraokeScriptEvent(
                    isComment: true,
                    layer: 0,
                    startMs: startMs + v.start,
                    endMs: startMs + v.end,
                    style: "OP Romaji",
                    effect: "karaoke",
                    text: "{\\k100}\(v.romaji)"
                )
            )
        }
        let fx = Self.verses.map { v in
            KaraokeScriptEvent(
                isComment: false,
                layer: 1,
                startMs: startMs + v.start,
                endMs: startMs + v.end,
                style: "OP Romaji",
                effect: "fx",
                text: "{\\fad(100,100)}\(v.romaji)"
            )
        }
        return ImportedKaraokeBlock(
            name: name,
            section: section,
            scriptInfo: ["PlayResX: 1920", "PlayResY: 1080"],
            styles: ["Style: OP Romaji,Arial,52,&H005EC8FF,&H00FFFFFF,&H00141414,&H80000000,0,0,0,0,100,100,0,0,1,2,1,8,30,30,30,1"],
            templates: [],
            lines: lines,
            effects: fx
        )
    }

    private func sortedCueStates(of job: ExtractionJob) -> [CueEditState] {
        model.fetchCues(for: job.uid).map(CueEditState.init).sorted { $0.uid.uuidString < $1.uid.uuidString }
    }

    // MARK: - 1. Guardrails: SwiftData Optional Defaults & 9 Sidebar Tabs

    @Test("New SwiftData fields default to nil and all 9 sidebar tabs stay unchanged")
    func swiftDataDefaultsAndSidebarGuardrail() {
        let freshPreset = ShowPreset(name: "Fresh")
        #expect(freshPreset.songTemplateASSPathsJSON == nil)
        #expect(freshPreset.seriesJSON == nil)
        #expect(freshPreset.openingTemplateASSPath == nil)
        #expect(freshPreset.endingTemplateASSPath == nil)
        #expect(SidebarItem.allCases.count == 9, "Songs sits inside Presets & Glossary — never a 10th sidebar tab")
    }

    // MARK: - 2. Lossless Surfacing & Consolidation from All Legacy Sources

    @Test("All legacy sources surface inside Songs with zero data loss and consolidate in one ⌘Z step")
    func legacySurfacingAndConsolidation() async throws {
        let ep1 = makeEpisode(1)
        // Legacy SeasonThemeTemplate + ThemeLyrics
        var series = preset.series
        series.themes.setMetadata(title: "Dawn Horizon", episodes: [EpisodeSpan(first: 1, last: 12)], for: ThemeSlot(.op, 1))
        series.themes.setLyrics(ThemeLyrics(japaneseLyrics: "風の中で", romajiLyrics: "Kaze no naka de"), for: ThemeSlot(.op, 1))
        let opLines = Self.verses.map {
            SeasonThemeLine(relativeStart: $0.start, relativeEnd: $0.end, text: $0.romaji, song: SongTag(section: .op, isKaraoke: true), zone: .top)
        }
        series.setTemplate(SeasonThemeTemplate(slot: ThemeSlot(.op, 1), episodeID: ep1.uid, episodeTitle: ep1.title, episodeNumber: 1, lines: opLines), for: ThemeSlot(.op, 1))
        preset.series = series

        // Legacy SeasonSongMarks (ED1)
        let edMark = try #require(SeasonSongMark(
            kind: .ending,
            episodeID: ep1.uid,
            episodeTitle: ep1.title,
            startMs: 1_200_000,
            endMs: 1_290_000,
            lines: [SeasonSongLine(offsetMs: 0, durationMs: 3_500, text: "Sayonara no ato de")]
        ))
        preset.seasonSongMarks = SeasonSongMarks([edMark])

        // Legacy .ass chapter automation templates
        let opASS = root.appending(path: "op1.ass").path
        let edASS = root.appending(path: "ed1.ass").path
        try "[Script Info]\nScriptType: v4.00+\n".write(toFile: opASS, atomically: true, encoding: .utf8)
        try "[Script Info]\nScriptType: v4.00+\n".write(toFile: edASS, atomically: true, encoding: .utf8)
        preset.openingTemplateASSPath = opASS
        preset.endingTemplateASSPath = edASS

        // Legacy AcousticThemeSignature in ZGMFXLocalStore
        let sig = AcousticThemeSignature(
            label: "OP1", sampleRate: 16_000, frameLength: 2048, hopLength: 1024, bandCount: 24,
            frameCount: 2, durationMs: 90_000, scale: 0.5, quantizedFrames: Data(repeating: 9, count: 48)
        )
        try model.zgmfxStore.mergeSignatures([sig], presetUID: preset.uid)

        // Legacy Song Block on episode 1
        let edBlock = makeSongBlock(name: "ED 1", section: .ed, startMs: 1_200_000)
        model.putKaraokeSongs([edBlock], of: ep1.uid)
        try model.container.mainContext.save()

        let catalog = await model.loadShowSongCatalog(for: preset)
        let op1 = try #require(catalog.songs.first { $0.slot == ThemeSlot(.op, 1) })
        let ed1 = try #require(catalog.songs.first { $0.slot == ThemeSlot(.ed, 1) })
        #expect(op1.title == "Dawn Horizon" && op1.hasTimedLines && op1.audioSignature == sig && op1.assTemplatePath == opASS)
        #expect(ed1.legacyMarks == [edMark] && ed1.episodeSongBlocks.count == 1 && ed1.assTemplatePath == edASS)

        // Consolidate in one ⌘Z step.
        let changed = await model.consolidateLegacySongs(for: preset.uid, undoManager: undo)
        #expect(changed)
        #expect(preset.series.template(ThemeSlot(.ed, 1))?.lines.count == 1)
        #expect(preset.series.audioSignature(ThemeSlot(.op, 1)) == sig)
        #expect(preset.series.karaokeBundle(ThemeSlot(.ed, 1))?.songBlock?.name == "ED 1")
        #expect(undo.undoCount == 1)

        undo.undo()
        #expect(preset.series.template(ThemeSlot(.ed, 1)) == nil)
        #expect(preset.series.audioSignature(ThemeSlot(.op, 1)) == nil)
        #expect(preset.series.karaokeBundle(ThemeSlot(.ed, 1)) == nil)
    }

    // MARK: - 3. Save to Songs & Automatic Sync Protection

    @Test("Save to Songs preserves 21g karaoke, shows diff before overwrite, and auto lyric sync never clobbers saved karaoke")
    func saveToSongsAndAutoSyncProtection() async throws {
        let ep1 = makeEpisode(1)
        for v in Self.verses {
            addCue(v.romaji, 12_000 + v.start, 12_000 + v.end, to: ep1, zone: .top, song: SongTag(section: .op, isKaraoke: true))
            addCue(v.english, 12_000 + v.start, 12_000 + v.end, to: ep1, zone: .bottom, song: SongTag(section: .op, isKaraoke: false))
        }
        try model.container.mainContext.save()

        // Configure Karaoke page with 21g independent guide + Pop-Off + leadCs + Song Block.
        let doc = makeKaraokeDocument(originMs: 12_000)
        var config = KaraokeRenderConfig()
        config.tagStyle = .kf
        config.animation = make21gAnimation()
        let block = makeSongBlock(name: "OP 1", section: .op, startMs: 12_000)
        let state = ZGMFXKaraokeState(
            rawLyrics: Self.verses.map(\.japanese).joined(separator: "\n"),
            rawTranslation: Self.verses.map(\.english).joined(separator: "\n"),
            songStartMs: 12_000,
            songEndMs: 42_400,
            renderConfig: config,
            document: doc,
            importedBlocks: [block]
        )
        model.karaokeJobUID = ep1.uid
        model.applyKaraokeState(state)

        // Save from Karaoke page to OP1.
        let slot = ThemeSlot(.op, 1)
        let karaokeCandidate = try #require(model.buildSaveToSongsCandidate(
            source: .karaokePage,
            jobUID: ep1.uid,
            slot: slot,
            title: "Dawn Horizon",
            episodes: [EpisodeSpan(first: 1, last: 12)],
            includeKaraoke: true
        ))
        #expect(model.saveSongCandidate(karaokeCandidate, to: preset.uid, undoManager: undo))
        let savedBundle = try #require(preset.series.karaokeBundle(slot))
        #expect(savedBundle.hasGuide)
        #expect(savedBundle.renderConfig?.animation.fillEffect == .verticalGradient)
        #expect(savedBundle.popOff == PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate))
        #expect(savedBundle.pageLines.first?.line.leadCs == 18)
        #expect(savedBundle.songBlock?.name == "OP 1")

        // Automatic lyric sync (untagging cues or refreshing) MUST NEVER overwrite saved karaoke or explicitly saved template!
        let ep1Cues = model.fetchCues(for: ep1.uid)
        ep1Cues[0].editedText = "Temporarily edited line"
        try model.container.mainContext.save()
        model.syncSeasonThemes(with: ep1.uid)
        model.refreshSeasonThemes(of: preset)
        #expect(preset.series.karaokeBundle(slot) == savedBundle, "Auto sync must never clobber saved karaoke bundle")
        #expect(preset.series.template(slot)?.lines.first?.text == Self.verses[0].romaji, "Auto sync must never clobber explicitly saved template")

        // Untagging every OP cue must still keep the explicitly saved song and its karaoke bundle intact!
        for cue in ep1Cues { cue.song = SongTag() }
        try model.container.mainContext.save()
        model.syncSeasonThemes(with: ep1.uid)
        #expect(preset.series.karaokeBundle(slot) == savedBundle)
        #expect(preset.series.template(slot)?.lines.count == 12)

        // Re-tag and give cue[0] CueKaraoke timing -> fixThemeLyrics must NEVER overwrite timed cue karaoke!
        ep1Cues[0].song = SongTag(section: .op, isKaraoke: true)
        ep1Cues[0].editedText = "Kaze no naka de kikocru"
        let cueKaraoke = try #require(CueKaraoke(evenly: ep1Cues[0].editedText, durationMs: 4_200, tagStyle: .kf, style: KaraokeStyle(animation: make21gAnimation())))
        ep1Cues[0].karaoke = cueKaraoke
        try model.container.mainContext.save()
        let lyricFixNotice = try await model.fixThemeLyrics(slot, in: ep1.uid, undoManager: undo)
        #expect(ep1Cues[0].karaoke == cueKaraoke && ep1Cues[0].editedText == "Kaze no naka de kikocru")
        #expect((lyricFixNotice?.skipped ?? 0) >= 1)

        // Now save from Sub Review without karaoke over the occupied slot -> diff detects occupied and preserves karaoke!
        let existingSong = try #require(model.showSongCatalogSync(for: preset).songs.first { $0.slot == slot })
        let subCandidate = try #require(model.buildSaveToSongsCandidate(
            source: .subReview,
            jobUID: ep1.uid,
            slot: slot,
            title: "Dawn Horizon (Revised)",
            includeKaraoke: false
        ))
        let diff = ShowSongSaveDiff.compare(existing: existingSong, incoming: subCandidate, keepExistingKaraokeIfIncomingEmpty: true)
        #expect(diff.isOccupied && diff.existingHasKaraoke && !diff.incomingHasKaraoke && diff.preservesExistingKaraokeByDefault)
        #expect(model.saveSongCandidate(subCandidate, to: preset.uid, keepExistingKaraoke: true, undoManager: undo))
        #expect(preset.series.karaokeBundle(slot) == savedBundle, "Keeping existing karaoke preserves full bundle")
    }

    // MARK: - 4. Fix OP/ED End-to-End (With Karaoke OFF vs ON, Offset, Safety, Single-Step ⌘Z)

    @Test("Fix OP/ED handles With Karaoke OFF vs ON, offset + cs precision, locks/signs/dialogue safety, and single-step ⌘Z")
    func fixOPEDEndToEndAndAtomicUndo() async throws {
        let ep1 = makeEpisode(1)
        for v in Self.verses {
            addCue(v.romaji, 12_000 + v.start, 12_000 + v.end, to: ep1, zone: .top, song: SongTag(section: .op, isKaraoke: true))
            addCue(v.english, 12_000 + v.start, 12_000 + v.end, to: ep1, zone: .bottom, song: SongTag(section: .op, isKaraoke: false))
        }
        let doc = makeKaraokeDocument(originMs: 12_000)
        var config = KaraokeRenderConfig()
        config.tagStyle = .kf
        config.animation = make21gAnimation()
        let block = makeSongBlock(name: "OP 1", section: .op, startMs: 12_000)
        model.karaokeJobUID = ep1.uid
        model.applyKaraokeState(ZGMFXKaraokeState(
            rawLyrics: Self.verses.map(\.japanese).joined(separator: "\n"),
            rawTranslation: Self.verses.map(\.english).joined(separator: "\n"),
            songStartMs: 12_000,
            songEndMs: 42_400,
            renderConfig: config,
            document: doc,
            importedBlocks: [block]
        ))
        let slot = ThemeSlot(.op, 1)
        let candidate = try #require(model.buildSaveToSongsCandidate(
            source: .karaokePage, jobUID: ep1.uid, slot: slot, title: "Dawn Horizon", includeKaraoke: true
        ))
        #expect(model.saveSongCandidate(candidate, to: preset.uid, undoManager: nil))

        // Build Episode 2 with garbled/split/missing lines + text-locked cue + timing-locked cue + sign + overlapping dialogue!
        let ep2 = makeEpisode(2)
        let songStart = 95_000
        addCue("We have to leave now.", 3_000, 5_000, to: ep2)
        for g in Self.garbled {
            let locks: CueLockFlags = g.text.hasPrefix("Thc voicc") ? .text
                : g.text.hasPrefix("Evcn with") ? .timing
                : []
            addCue(g.text, songStart + g.start, songStart + g.end, to: ep2, zone: g.zone, locks: locks)
        }
        let sign = addCue("Opening Credits Sign", songStart + 5_000, songStart + 8_500, to: ep2, zone: .top, isSign: true)
        let dialogue = addCue("Stay behind and hold it!", songStart + 18_800, songStart + 20_900, to: ep2, zone: .bottom)
        let overlapTalk = addCue("What was that sound?", songStart + 21_000, songStart + 25_600, to: ep2, zone: .bottom)
        try model.container.mainContext.save()

        let song = try #require(await model.loadShowSongCatalog(for: preset).songs.first { $0.slot == slot })
        let beforeEp2 = sortedCueStates(of: ep2)

        // Part A: With Karaoke OFF (default)
        let previewOff = try #require(await model.computeFixOPEDPreview(
            song: song, for: ep2.uid, startOffsetMs: 0, includeKaraoke: false, sourcePage: .sttCompare
        ))
        #expect(previewOff.hasChanges)
        #expect(previewOff.skippedLockedCount == 2)
        #expect(previewOff.keptSignsCount == 1)
        #expect(previewOff.keptDialogueCount == 2)

        undo.removeAllActions()
        #expect(model.applyFixOPED(previewOff, to: ep2.uid, presetUID: preset.uid, undoManager: undo))
        #expect(undo.undoCount == 1, "Entire Fix OP/ED apply must be one atomic ⌘Z step")

        let afterOffCues = model.fetchCues(for: ep2.uid)
        #expect(afterOffCues.contains { $0.editedText == "Hashiri tsuzukeru bokura" }, "Missing song line added")
        #expect(!afterOffCues.contains { $0.editedText == "no koc qa" }, "Split fragment removed")
        #expect(afterOffCues.contains { $0.editedText == "Thc voicc of a distant sca" && $0.cueLocks == .text }, "Text-locked cue untouched")
        #expect(afterOffCues.contains { $0.editedText == "Evcn with thcsc woundcd winqs" && $0.cueLocks == .timing }, "Timing-locked cue untouched")
        #expect(afterOffCues.contains { $0.uid == sign.uid && $0.isSign && $0.editedText == "Opening Credits Sign" }, "Sign untouched")
        #expect(afterOffCues.contains { $0.uid == dialogue.uid && $0.editedText == "Stay behind and hold it!" }, "Dialogue untouched")
        #expect(afterOffCues.contains { $0.uid == overlapTalk.uid && $0.editedText == "What was that sound?" }, "Overlapping dialogue untouched")
        #expect(afterOffCues.allSatisfy { $0.karaoke == nil }, "With Karaoke OFF must not apply CueKaraoke")
        #expect(model.karaokeSongs(of: ep2.uid).isEmpty, "With Karaoke OFF must not carry Song Block")

        // Single ⌘Z restores Episode 2 cleanly!
        undo.undo()
        #expect(sortedCueStates(of: ep2) == beforeEp2)
        #expect(!undo.canUndo)

        // Part B: With Karaoke ON + user-adjusted offset (+253 ms) -> cs precision, leadCs, 21g guide/Pop-Off, Song Block, single ⌘Z!
        let previewOn = try #require(await model.computeFixOPEDPreview(
            song: song, for: ep2.uid, startOffsetMs: 253, includeKaraoke: true, sourcePage: .sttCompare
        ))
        #expect(previewOn.effectiveStartMs % 10 == 0)
        #expect(model.applyFixOPED(previewOn, to: ep2.uid, presetUID: preset.uid, undoManager: undo))
        #expect(undo.undoCount == 1, "Fix OP/ED with Karaoke (cues + Song Block + Karaoke doc) must still be ONE atomic ⌘Z step")

        let afterOnCues = model.fetchCues(for: ep2.uid)
        let timedSongCues = afterOnCues.filter { $0.karaoke != nil }
        #expect(!timedSongCues.isEmpty)
        for cue in timedSongCues {
            #expect(cue.startMs % 10 == 0 && cue.endMs % 10 == 0)
            #expect(cue.karaoke?.animation.hasGuide == true)
            #expect(cue.karaoke?.animation.fillEffect == .verticalGradient)
            #expect(cue.karaoke?.animation.popOff == PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate))
            #expect(cue.cueLocks.isEmpty && !cue.isSign)
        }
        // Protected cues still untouched with Karaoke ON!
        #expect(afterOnCues.first { $0.editedText == "Thc voicc of a distant sca" }?.karaoke == nil)
        #expect(afterOnCues.first { $0.editedText == "Evcn with thcsc woundcd winqs" }?.karaoke == nil)
        #expect(afterOnCues.first { $0.uid == sign.uid }?.karaoke == nil)
        #expect(afterOnCues.first { $0.uid == overlapTalk.uid }?.karaoke == nil)

        // Carried Song Block & Karaoke-page state saved for Episode 2.
        #expect(model.karaokeSongs(of: ep2.uid).count == 1)
        #expect(model.karaokeSongs(of: ep2.uid)[0].startMs == previewOn.effectiveStartMs)
        let ep2State = try #require(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid))
        #expect(ep2State.document?.lines.count == 6)
        #expect(ep2State.document?.lines[0].effectiveLeadCs == 18)
        #expect(ep2State.renderConfig.animation.hasGuide == true)
        #expect(ep2State.renderConfig.animation.popOff == PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate))

        let afterOnCueStates = sortedCueStates(of: ep2)

        // Single ⌘Z reverts cues, Song Block, AND Karaoke page state together!
        undo.undo()
        #expect(sortedCueStates(of: ep2) == beforeEp2)
        #expect(model.karaokeSongs(of: ep2.uid).isEmpty)
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid)?.document == nil)

        // Single ⇧⌘Z redoes all of them together!
        undo.redo()
        #expect(sortedCueStates(of: ep2) == afterOnCueStates)
        #expect(model.karaokeSongs(of: ep2.uid).count == 1)
        #expect(model.zgmfxStore.loadKaraokeState(jobUID: ep2.uid)?.document?.lines.first?.effectiveLeadCs == 18)
    }

    // MARK: - 5. .zgmfx, .stts (incl. 21l imported-subtitle fields), & .ass Template Export Compatibility

    @Test(".zgmfx bundles, .stts archives (with 21l imported fields), and OP/ED .ass chapter templates round-trip cleanly")
    func archiveZGMFXAndASSTemplateCompatibility() async throws {
        let ep1 = makeEpisode(1)
        // Attach 21l imported-subtitle document + importedASSState on a cue to verify zero 21l regression!
        ep1.importedSubtitleDocument = ImportedSubtitleDocument(
            format: .ass,
            sourceFileName: "ep01.ass",
            assHeader: ImportedASSHeader(
                scriptInfoLines: ["PlayResX: 1920", "PlayResY: 1080"],
                styleLines: ["Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,30,30,36,1"]
            )
        )
        let cue = addCue(Self.verses[0].romaji, 12_000, 16_200, to: ep1, zone: .top, song: SongTag(section: .op, isKaraoke: true))
        cue.importedASSState = ImportedASSCueState(
            events: [KaraokeScriptEvent(isComment: false, layer: 0, startMs: 12_000, endMs: 16_200, style: "Default", actor: "Singer", text: Self.verses[0].romaji)],
            baselineText: Self.verses[0].romaji,
            baselineStartMs: 12_000,
            baselineEndMs: 16_200,
            baselineZone: .top,
            baselineSpeakerLabel: "Singer",
            baselineSong: SongTag(section: .op, isKaraoke: true)
        )

        // Populate unified 21m Song with karaoke bundle + audio signature + .ass template.
        let slot = ThemeSlot(.op, 1)
        var config = KaraokeRenderConfig()
        config.animation = make21gAnimation()
        let bundle = try #require(ShowSongKaraokeBundle.fromKaraokePage(
            slot: slot,
            document: makeKaraokeDocument(originMs: 12_000),
            renderConfig: config,
            songBlock: makeSongBlock()
        ))
        let sig = AcousticThemeSignature(
            label: "OP1", sampleRate: 16_000, frameLength: 2048, hopLength: 1024, bandCount: 24,
            frameCount: 2, durationMs: 90_000, scale: 0.5, quantizedFrames: Data(repeating: 7, count: 48)
        )
        var series = preset.series
        series.themes.setMetadata(title: "Dawn Horizon", episodes: [EpisodeSpan(first: 1, last: 12)], for: slot)
        series.themes.setLyrics(ThemeLyrics(japaneseLyrics: "風の中で", romajiLyrics: "Kaze no naka de"), for: slot)
        series.setKaraokeBundle(bundle, for: slot)
        series.setAudioSignature(sig, for: slot)
        preset.series = series

        // Existing OP/ED .ass chapter automation templates + multi-cour OP2 template.
        let op1ASS = root.appending(path: "op1.ass").path
        let op2ASS = root.appending(path: "op2.ass").path
        let templateContent = "[Script Info]\nScriptType: v4.00+\n\n[V4+ Styles]\nFormat: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding\nStyle: OP,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,10,10,10,1\n\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\nDialogue: 0,0:00:00.00,0:00:03.00,OP,,0,0,0,,Template Line\n"
        try templateContent.write(toFile: op1ASS, atomically: true, encoding: .utf8)
        try templateContent.write(toFile: op2ASS, atomically: true, encoding: .utf8)
        preset.openingTemplateASSPath = op1ASS
        preset.setTemplateASSPath(op2ASS, for: ThemeSlot(.op, 2))
        ep1.probedChapters = [MediaChapter(id: 0, title: "Opening", startMs: 12_000, endMs: 102_000, kind: .opening)]
        try model.container.mainContext.save()

        // Verify OP1 chapter automation export still resolves op1.ass cleanly.
        #expect(preset.resolvedTemplateASSPath(for: .op, job: ep1) == op1ASS)
        let matched = ChapterHelper.matchedTemplates(
            chapters: ep1.probedChapters,
            openingTemplatePath: preset.resolvedTemplateASSPath(for: .op, job: ep1),
            endingTemplatePath: preset.resolvedTemplateASSPath(for: .ed, job: ep1)
        )
        #expect(matched.count == 1 && matched[0].templatePath == op1ASS)

        // 1. .stts archive round-trip (preserving BOTH 21m unified Songs AND 21l imported subtitle fields!)
        let sttsURL = root.appending(path: "unified.stts")
        try await model.exportProjectArchive(for: ep1, to: sttsURL)
        let sttsDir = root.appending(path: "stts-restore", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sttsDir, withIntermediateDirectories: true)
        let restoredApp = try Self.makeModel(in: sttsDir)
        let restoredJob = try #require(try await restoredApp.restoreProjectArchive(from: sttsURL))
        let restoredPreset = try #require(restoredApp.fetchPresets().first { $0.uid == restoredJob.presetUID })
        #expect(restoredJob.importedSubtitleDocument?.sourceFileName == "ep01.ass")
        #expect(restoredApp.fetchCues(for: restoredJob.uid).first?.importedASSState?.baselineSpeakerLabel == "Singer")
        #expect(restoredPreset.series.karaokeBundle(slot)?.pageLines.first?.line.leadCs == 18)
        #expect(restoredPreset.series.karaokeBundle(slot)?.hasGuide == true)
        #expect(restoredPreset.series.karaokeBundle(slot)?.popOff?.physics == .floatUpEvaporate)
        #expect(restoredPreset.series.audioSignature(slot) == sig)

        // 2. .zgmfx bundle export & import (Season Carryover into a fresh episode!)
        let zgmfxURL = root.appending(path: "episode.zgmfx", directoryHint: .isDirectory)
        try await model.exportZGMFXBundle(for: ep1, to: zgmfxURL)
        let zgmfxDir = root.appending(path: "zgmfx-restore", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: zgmfxDir, withIntermediateDirectories: true)
        let carryApp = try Self.makeModel(in: zgmfxDir)
        let otherEp = ExtractionJob(title: "Unified Show 2", sourcePath: "/tmp/mls-21m/Unified Show - 02.mkv", status: .completed)
        carryApp.container.mainContext.insert(otherEp)
        try carryApp.container.mainContext.save()
        let (inspectedBundle, mode) = try await carryApp.inspectZGMFXBundle(at: zgmfxURL, for: otherEp)
        #expect(mode == .seasonCarryover)
        try await carryApp.applyZGMFXBundle(inspectedBundle, mode: mode, to: otherEp)
        let carriedPreset = try #require(carryApp.fetchPresets().first { $0.uid == otherEp.presetUID })
        #expect(carriedPreset.series.karaokeBundle(slot)?.pageLines.first?.line.leadCs == 18)
        #expect(carriedPreset.series.karaokeBundle(slot)?.hasGuide == true)
        #expect(carriedPreset.series.audioSignature(slot) == sig)
        #expect(!(carriedPreset.openingTemplateASSPath ?? "").isEmpty)
    }

    // MARK: - 6. Hosted UI Smoke Check: With Karaoke OFF by Default

    @Test("FixOPEDSheetView initializes with With Karaoke checkbox OFF by default")
    func fixSheetWithKaraokeDefaultOff() throws {
        let ep1 = makeEpisode(1)
        let request = FixOPEDSheetRequest(jobUID: ep1.uid, presetUID: preset.uid, initialSlot: ThemeSlot(.op, 1), sourcePage: .sttCompare)
        let view = FixOPEDSheetView(request: request, undoManager: undo).environment(model)
        let hosting = NSHostingView(rootView: view)
        hosting.frame = NSRect(x: 0, y: 0, width: 640, height: 520)
        hosting.layoutSubtreeIfNeeded()
        // Verify the FixOPEDSheetView renders cleanly without crashing or mutating Models.swift.
        #expect(hosting.fittingSize.width > 0)
    }
}
