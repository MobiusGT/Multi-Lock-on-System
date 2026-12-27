import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Milestone 21m (S-177) Unified Show Songs, Save Diff & Fix OP/ED (Kit)")
struct Milestone21mKitTests {
    // MARK: - Fixtures

    private static let verses: [(romaji: String, japanese: String, english: String, start: Int, end: Int, leadCs: Int)] = [
        ("Kaze no naka de kikoeru", "風の中で聞こえる", "I can hear it in the wind", 0, 4_200, 18),
        ("Tooi umi no koe ga", "遠い海の声が", "The voice of a distant sea", 4_500, 9_000, 12),
        ("Mada minu asa e to", "まだ見ぬ朝へと", "Toward a morning still unseen", 9_800, 13_900, 0),
        ("Hashiri tsuzukeru bokura", "走り続ける僕ら", "We keep on running", 14_000, 18_700, 15),
        ("Kizutsuita tsubasa demo", "傷ついた翼でも", "Even with these wounded wings", 21_000, 25_600, 0),
        ("Itsuka todoku hazu sa", "いつか届くはずさ", "Someday we are sure to reach it", 25_700, 30_400, 10),
    ]

    private static let dictionary: Set<String> = Set(
        "previously on this show good morning everyone you are late again we have to leave now the gate is open wait for me where did they go i told not come here stay behind and hold it what was that sound nothing just wind".split(separator: " ").map(String.init)
    )

    private static func isKnownWord(_ word: String) -> Bool {
        dictionary.contains(word.lowercased())
    }

    private static func make21gAnimation() -> KaraokeAnimation {
        KaraokeAnimation(
            entrances: [.fade: KaraokeEffectAmount()],
            exits: [.fade: KaraokeEffectAmount()],
            fillEffect: .verticalGradient,
            popOff: PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate),
            hasGuide: true
        )
    }

    private static func makeSampleSignature(label: String = "OP1") -> AcousticThemeSignature {
        AcousticThemeSignature(
            label: label,
            sampleRate: AcousticThemeFingerprint.sampleRate,
            frameLength: AcousticThemeFingerprint.frameLength,
            hopLength: AcousticThemeFingerprint.hopLength,
            bandCount: AcousticThemeFingerprint.bandCount,
            frameCount: 4,
            durationMs: 90_000,
            scale: 0.25,
            quantizedFrames: Data(repeating: 42, count: 4 * AcousticThemeFingerprint.bandCount)
        )
    }

    private static func makeSongBlock(name: String = "OP 1", section: SongSection = .op, startMs: Int = 12_000) -> ImportedKaraokeBlock {
        let lines = verses.enumerated().map { idx, v in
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
        let fx = verses.map { v in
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

    private static func makeSampleKaraokeDocument(originMs: Int = 12_000) -> KaraokeDocument {
        let lines: [KaraokeLine] = verses.enumerated().map { idx, v in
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
                anchorScore: 0.96,
                leadCs: v.leadCs > 0 ? v.leadCs : nil
            )
        }
        return KaraokeDocument(
            songStartMs: originMs,
            songEndMs: originMs + 30_400,
            lines: lines
        )
    }

    private static func makeTemplate(slot: ThemeSlot = ThemeSlot(.op, 1), episodeID: UUID = UUID()) -> SeasonThemeTemplate {
        let lines: [SeasonThemeLine] = verses.flatMap { v in
            [
                SeasonThemeLine(relativeStart: v.start, relativeEnd: v.end, text: v.romaji, song: SongTag(section: slot.section, isKaraoke: true), zone: .top),
                SeasonThemeLine(relativeStart: v.start, relativeEnd: v.end, text: v.english, song: SongTag(section: slot.section, isKaraoke: false), zone: .bottom),
            ]
        }
        return SeasonThemeTemplate(
            slot: slot,
            episodeID: episodeID,
            episodeTitle: "Episode 1",
            episodeNumber: 1,
            lines: lines,
            isExplicitlySaved: true
        )
    }

    // MARK: - 1. Unified ShowSeries Model & Backward Compatibility

    @Test("ShowSeries omits 21m fields when empty, decodes legacy JSON, and round-trips 21g karaoke bundle + audio signature")
    func showSeriesUnifiedRoundTrip() throws {
        // Legacy JSON without 21m keys must decode cleanly.
        let legacyJSON = #"{"title":"Sample Show","themes":{"openings":[{"title":"First OP","episodes":[{"first":1,"last":12}]}],"endings":[]}}"#
        let decodedLegacy = try JSONDecoder().decode(ShowSeries.self, from: Data(legacyJSON.utf8))
        #expect(decodedLegacy.title == "Sample Show")
        #expect(decodedLegacy.karaokeBundles.isEmpty)
        #expect(decodedLegacy.audioSignatures.isEmpty)

        // Encoding a ShowSeries with empty 21m collections omits them from JSON.
        let encodedLegacy = String(decoding: try JSONEncoder().encode(decodedLegacy), as: UTF8.self)
        #expect(!encodedLegacy.contains("karaokeBundles"))
        #expect(!encodedLegacy.contains("audioSignatures"))

        // Full 21m unified song round-trip preserving leadCs, 21g hasGuide + PopOffFallConfig, Song Block, and audio signature.
        let slot = ThemeSlot(.op, 1)
        var config = KaraokeRenderConfig()
        config.tagStyle = .kf
        config.animation = Self.make21gAnimation()
        let block = Self.makeSongBlock()
        let doc = Self.makeSampleKaraokeDocument()
        let bundle = try #require(ShowSongKaraokeBundle.fromKaraokePage(
            slot: slot,
            document: doc,
            renderConfig: config,
            songBlock: block,
            sourceEpisodeID: UUID(),
            sourceEpisodeTitle: "Episode 1"
        ))
        var series = decodedLegacy
        series.setTemplate(Self.makeTemplate(slot: slot), for: slot)
        series.setKaraokeBundle(bundle, for: slot)
        series.setAudioSignature(Self.makeSampleSignature(label: "OP1"), for: slot)

        let data = try JSONEncoder().encode(series)
        let roundTripped = try JSONDecoder().decode(ShowSeries.self, from: data)
        #expect(roundTripped == series)

        let restoredBundle = try #require(roundTripped.karaokeBundle(slot))
        #expect(restoredBundle.hasGuide)
        #expect(restoredBundle.renderConfig?.animation.fillEffect == .verticalGradient)
        #expect(restoredBundle.popOff == PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate))
        #expect(restoredBundle.pageLines.first?.line.leadCs == 18)
        #expect(restoredBundle.songBlock?.name == "OP 1")
        #expect(roundTripped.audioSignature(slot)?.label == "OP1")
    }

    // MARK: - 2. Lossless Migration from Every Legacy Source

    @Test("Lossless migration surfaces SeasonThemeTemplate, SeasonSongMarks, ThemeLyrics, AcousticThemeSignature, .ass templates, and Song Blocks")
    func losslessLegacyMigration() throws {
        let ep1 = UUID(), ep2 = UUID()
        var series = ShowSeries(title: "Legacy Show")
        // Source 1: ThemeLyrics on OP1 and ED2
        series.themes.setMetadata(title: "Dawn Horizon", artist: "Band A", episodes: [EpisodeSpan(first: 1, last: 12)], for: ThemeSlot(.op, 1))
        series.themes.setLyrics(ThemeLyrics(japaneseLyrics: "風の中で", romajiLyrics: "Kaze no naka de", englishLyrics: "In the wind"), for: ThemeSlot(.op, 1))
        series.themes.setLyrics(ThemeLyrics(japaneseLyrics: "夜の星", romajiLyrics: "Yoru no hoshi", englishLyrics: "Night stars"), for: ThemeSlot(.ed, 2))
        // Source 2: SeasonThemeTemplate on OP1
        series.setTemplate(Self.makeTemplate(slot: ThemeSlot(.op, 1), episodeID: ep1), for: ThemeSlot(.op, 1))

        // Source 3: Legacy SeasonSongMarks on ED1 (no SeasonThemeTemplate yet!)
        let edMark = try #require(SeasonSongMark(
            kind: .ending,
            episodeID: ep1,
            episodeTitle: "Episode 01",
            startMs: 1_200_000,
            endMs: 1_290_000,
            lines: [
                SeasonSongLine(offsetMs: 500, durationMs: 3_500, text: "Sayonara no ato de"),
                SeasonSongLine(offsetMs: 4_500, durationMs: 3_500, text: "After saying goodbye"),
            ]
        ))
        let marks = SeasonSongMarks([edMark])

        // Source 4: Legacy AcousticThemeSignatures (including a custom unmatched label!)
        let opSig = Self.makeSampleSignature(label: "OP1")
        let ed2Sig = Self.makeSampleSignature(label: "ED2")
        let customSig = Self.makeSampleSignature(label: "InsertSong")

        // Source 5: Legacy Episode Song Block
        let edBlock = Self.makeSongBlock(name: "ED 1", section: .ed, startMs: 1_200_000)
        let blockRef = ShowSongEpisodeBlockRef(episodeID: ep2, episodeTitle: "Episode 02", block: edBlock, inferredSlot: ThemeSlot(.ed, 1))

        // Source 6: Existing .ass chapter automation templates
        let catalog = ShowSongCatalog.build(
            series: series,
            marks: marks,
            legacySignatures: [opSig, ed2Sig, customSig],
            openingTemplatePath: "/tmp/op1.ass",
            endingTemplatePath: "/tmp/ed1.ass",
            episodeSongBlocks: [blockRef]
        )

        #expect(catalog.unmatchedSignatures == [customSig], "Unmatched custom signatures are preserved with zero loss")

        let op1 = try #require(catalog.songs.first { $0.slot == ThemeSlot(.op, 1) })
        #expect(op1.title == "Dawn Horizon")
        #expect(op1.episodes == [EpisodeSpan(first: 1, last: 12)])
        #expect(op1.lyrics.japaneseLyrics == "風の中で")
        #expect(op1.template?.lines.count == 12)
        #expect(op1.audioSignature == opSig && op1.audioSignatureIsLegacy)
        #expect(op1.assTemplatePath == "/tmp/op1.ass")

        let ed1 = try #require(catalog.songs.first { $0.slot == ThemeSlot(.ed, 1) })
        #expect(ed1.legacyMarks == [edMark])
        #expect(ed1.effectiveTemplate?.lines.map(\.text) == ["Sayonara no ato de", "After saying goodbye"])
        #expect(ed1.episodeSongBlocks == [blockRef])
        #expect(ed1.assTemplatePath == "/tmp/ed1.ass")

        let ed2 = try #require(catalog.songs.first { $0.slot == ThemeSlot(.ed, 2) })
        #expect(ed2.lyrics.romajiLyrics == "Yoru no hoshi")
        #expect(ed2.audioSignature == ed2Sig && ed2.audioSignatureIsLegacy)

        // Consolidate into ShowSeries is lossless, idempotent, and preserves existing OP1 template.
        let consolidated = ShowSongMigration.consolidate(
            series: series,
            marks: marks,
            legacySignatures: [opSig, ed2Sig, customSig],
            episodeSongBlocks: [blockRef]
        )
        #expect(consolidated.template(ThemeSlot(.op, 1)) == series.template(ThemeSlot(.op, 1)))
        #expect(consolidated.template(ThemeSlot(.ed, 1))?.lines.count == 2)
        #expect(consolidated.audioSignature(ThemeSlot(.op, 1)) == opSig)
        #expect(consolidated.audioSignature(ThemeSlot(.ed, 2)) == ed2Sig)
        #expect(consolidated.karaokeBundle(ThemeSlot(.ed, 1))?.songBlock?.name == "ED 1")
        #expect(ShowSongMigration.consolidate(
            series: consolidated, marks: marks, legacySignatures: [opSig, ed2Sig, customSig], episodeSongBlocks: [blockRef]
        ) == consolidated)
    }

    // MARK: - 3. Save to Songs Diff-Before-Overwrite

    @Test("Save to Songs diff reports occupied slot field and line changes and protects existing karaoke by default")
    func saveDiffPreview() throws {
        let slot = ThemeSlot(.op, 1)
        var config = KaraokeRenderConfig()
        config.animation = Self.make21gAnimation()
        let savedBundle = try #require(ShowSongKaraokeBundle.fromKaraokePage(
            slot: slot,
            document: Self.makeSampleKaraokeDocument(),
            renderConfig: config,
            songBlock: Self.makeSongBlock()
        ))
        let existingSong = ShowSong(
            slot: slot,
            label: "OP1",
            title: "Dawn Horizon",
            episodes: [EpisodeSpan(first: 1, last: 12)],
            lyrics: ThemeLyrics(japaneseLyrics: "風の中で", romajiLyrics: "Kaze no naka de"),
            template: Self.makeTemplate(slot: slot),
            karaokeBundle: savedBundle
        )

        var newTemplate = Self.makeTemplate(slot: slot)
        newTemplate.lines[0].text = "Kaze no naka de hibiku"
        let incoming = ShowSongSaveCandidate(
            slot: slot,
            title: "Dawn Horizon (TV Ver.)",
            episodes: [EpisodeSpan(first: 1, last: 13)],
            lyrics: ThemeLyrics(japaneseLyrics: "風の中で響く", romajiLyrics: "Kaze no naka de hibiku"),
            template: newTemplate,
            karaokeBundle: nil
        )

        let unoccupied = ShowSongSaveDiff.compare(existing: nil, incoming: incoming)
        #expect(!unoccupied.isOccupied)

        let diff = ShowSongSaveDiff.compare(existing: existingSong, incoming: incoming, keepExistingKaraokeIfIncomingEmpty: true)
        #expect(diff.isOccupied)
        #expect(diff.existingHasKaraoke && !diff.incomingHasKaraoke)
        #expect(diff.preservesExistingKaraokeByDefault)
        #expect(diff.fieldChanges.map(\.field).contains("Title"))
        #expect(diff.fieldChanges.map(\.field).contains("Episodes"))
        #expect(diff.fieldChanges.map(\.field).contains("Lyrics"))
        #expect(diff.fieldChanges.map(\.field).contains("Song Lines"))
        #expect(!diff.fieldChanges.map(\.field).contains("Karaoke"), "Preserved existing karaoke is not flagged as removed")
        #expect(diff.lineChanges.contains { $0.kind == .modified && $0.index == 0 })
    }

    // MARK: - 4. Fix OP/ED Matching (Lyrics First, Then Chapter), Safety, Offset & Karaoke

    @Test("Fix OP/ED matches by lyrics first, then falls back to chapter, then manual")
    func fixMatchingPrecedence() {
        let slot = ThemeSlot(.op, 1)
        let song = ShowSong(slot: slot, label: "OP1", title: "Dawn Horizon", template: Self.makeTemplate(slot: slot))
        let chapter = MediaChapter(id: 0, title: "Opening", startMs: 5_000, endMs: 95_000, kind: .opening)

        // Case A: Lyrics are at 95_000 ms while chapter says 5_000 ms -> lyrics win!
        let lyricCues: [ShowSongFixCue] = Self.verses.flatMap { v in
            [
                ShowSongFixCue(startMs: 95_000 + v.start, endMs: 95_000 + v.end, text: v.romaji, zone: .top),
                ShowSongFixCue(startMs: 95_000 + v.start, endMs: 95_000 + v.end, text: v.english, zone: .bottom),
            ]
        }
        let byLyrics = ShowSongFixEngine.detectMatch(for: song, cues: lyricCues, chapters: [chapter], durationMs: 1_420_000)
        if case .lyrics(_, let matched, let isCertain) = byLyrics.basis {
            #expect(isCertain && matched >= 6)
        } else {
            Issue.record("Expected lyrics match, got \(byLyrics.basis)")
        }
        #expect(abs(byLyrics.startMs - 95_000) <= 20)

        // Case B: Unrelated dialogue cues only -> falls back to chapter at 5_000 ms!
        let dialogueOnly = [
            ShowSongFixCue(startMs: 2_000, endMs: 4_000, text: "Good morning, everyone."),
            ShowSongFixCue(startMs: 100_000, endMs: 103_000, text: "We have to leave now."),
        ]
        let byChapter = ShowSongFixEngine.detectMatch(for: song, cues: dialogueOnly, chapters: [chapter], durationMs: 1_420_000)
        #expect(byChapter.basis == .chapter(title: "Opening") && byChapter.startMs == 5_000)

        // Case C: No matching lyrics and no chapter -> manual start at 0 ms!
        let manual = ShowSongFixEngine.detectMatch(for: song, cues: dialogueOnly, chapters: [], durationMs: 1_420_000)
        #expect(manual.basis == .manual && manual.startMs == 0)
    }

    @Test("Fix OP/ED fixes garbled, split, and missing lines while strictly preserving locked lines, signs, and overlapping dialogue")
    func fixPreviewSafetyAndWithKaraokeToggle() throws {
        let slot = ThemeSlot(.op, 1)
        let songStart = 95_000
        var config = KaraokeRenderConfig()
        config.tagStyle = .kf
        config.animation = Self.make21gAnimation()
        let bundle = try #require(ShowSongKaraokeBundle.fromKaraokePage(
            slot: slot,
            document: Self.makeSampleKaraokeDocument(originMs: 12_000),
            renderConfig: config,
            songBlock: Self.makeSongBlock(name: "OP 1", section: .op, startMs: 12_000)
        ))
        let song = ShowSong(
            slot: slot,
            label: "OP1",
            title: "Dawn Horizon",
            template: Self.makeTemplate(slot: slot),
            karaokeBundle: bundle
        )

        func at(_ ms: Int) -> Int { songStart + ms }
        let lockedTextCue = ShowSongFixCue(startMs: at(4_520), endMs: at(9_000), text: "Thc voicc of a distant sca", zone: .bottom, locks: .text)
        let lockedTimingCue = ShowSongFixCue(startMs: at(21_000), endMs: at(25_600), text: "Evcn with thcsc woundcd winqs", zone: .bottom, locks: .timing)
        let signCue = ShowSongFixCue(startMs: at(5_000), endMs: at(8_500), text: "Episode Title Card", zone: .top, isSign: true)
        let dialogueCue = ShowSongFixCue(startMs: at(18_800), endMs: at(20_900), text: "Stay behind and hold it!", zone: .bottom)
        let overlappingDialogue = ShowSongFixCue(startMs: at(21_000), endMs: at(25_600), text: "What was that sound?", zone: .bottom)

        let cues: [ShowSongFixCue] = [
            // Garbled line 0 (top + bottom)
            ShowSongFixCue(startMs: at(40), endMs: at(4_160), text: "Kaze n0 naka dc kikocru", zone: .top),
            ShowSongFixCue(startMs: at(40), endMs: at(4_160), text: "I can hcar it in thc wind", zone: .bottom),
            // Split line 1 (top in two fragments!)
            ShowSongFixCue(startMs: at(4_500), endMs: at(6_700), text: "Tooi umi", zone: .top),
            ShowSongFixCue(startMs: at(6_700), endMs: at(9_000), text: "no koc qa", zone: .top),
            lockedTextCue,
            signCue,
            // Garbled line 2
            ShowSongFixCue(startMs: at(9_800), endMs: at(13_880), text: "Mada rninu asa c to", zone: .top),
            ShowSongFixCue(startMs: at(9_800), endMs: at(13_900), text: "Toward a rnorning still unsccn", zone: .bottom),
            // Missing top romaji for line 3 ("Hashiri tsuzukeru bokura" omitted!)
            ShowSongFixCue(startMs: at(14_000), endMs: at(18_700), text: "Wc kccp on runninq", zone: .bottom),
            dialogueCue,
            // Line 4 (top unlocked, bottom timing-locked, plus overlapping dialogue)
            ShowSongFixCue(startMs: at(21_000), endMs: at(25_600), text: "Kizutsuila tsubasa dcmo", zone: .top),
            lockedTimingCue,
            overlappingDialogue,
            // Line 5
            ShowSongFixCue(startMs: at(25_700), endMs: at(30_400), text: "ltsuka todoku hazu sa", zone: .top),
            ShowSongFixCue(startMs: at(25_700), endMs: at(30_360), text: "Somcday wc arc surc to rcach il", zone: .bottom),
        ]

        // 1. With Karaoke OFF (default)
        let previewOff = ShowSongFixEngine.preview(
            song: song,
            cues: cues,
            chapters: [],
            durationMs: 1_420_000,
            startOffsetMs: 0,
            includeKaraoke: false,
            isKnownWord: Self.isKnownWord
        )
        #expect(!previewOff.includeKaraoke)
        #expect(previewOff.hasSavedKaraoke)
        #expect(previewOff.additions.map(\.line.text) == ["Hashiri tsuzukeru bokura"])
        #expect(previewOff.removals.count == 1, "Second half of split line removed")
        #expect(previewOff.corrections.count == 9)
        #expect(previewOff.corrections.allSatisfy { !$0.appliesKaraoke })
        #expect(previewOff.additions.allSatisfy { !$0.appliesKaraoke })
        #expect(previewOff.shiftedSongBlock == nil)
        #expect(previewOff.shiftedPageLines.isEmpty)

        // Protected cues NEVER appear in corrections or removals and DO appear in untouched!
        let protectedIDs = Set([lockedTextCue.id, lockedTimingCue.id, signCue.id, dialogueCue.id, overlappingDialogue.id])
        #expect(previewOff.corrections.allSatisfy { !protectedIDs.contains($0.cueID) })
        #expect(previewOff.removals.allSatisfy { !protectedIDs.contains($0.cueID) })
        #expect(previewOff.skippedLockedCount == 2)
        #expect(previewOff.keptSignsCount == 1)
        #expect(previewOff.keptDialogueCount == 2)
        #expect(previewOff.untouched.contains { $0.cueID == lockedTextCue.id && $0.reason == .locked(.text) })
        #expect(previewOff.untouched.contains { $0.cueID == lockedTimingCue.id && $0.reason == .locked(.timing) })
        #expect(previewOff.untouched.contains { $0.cueID == signCue.id && $0.reason == .sign })
        #expect(previewOff.untouched.contains { $0.cueID == dialogueCue.id && $0.reason == .dialogue })
        #expect(previewOff.untouched.contains { $0.cueID == overlappingDialogue.id && $0.reason == .dialogue })

        // 2. With Karaoke ON + user-adjusted offset (+253 ms -> snapped to whole centiseconds!)
        let previewOn = ShowSongFixEngine.preview(
            song: song,
            cues: cues,
            chapters: [],
            durationMs: 1_420_000,
            startOffsetMs: 253,
            includeKaraoke: true,
            isKnownWord: Self.isKnownWord
        )
        #expect(previewOn.includeKaraoke)
        #expect(previewOn.effectiveStartMs % 10 == 0, "Effective start snapped cleanly to whole centiseconds")
        #expect(abs(previewOn.effectiveStartMs - (previewOff.detectedStartMs + 250)) <= 10)
        // Protected lines stay strictly untouched even with Karaoke ON.
        #expect(previewOn.corrections.allSatisfy { !protectedIDs.contains($0.cueID) })
        #expect(previewOn.removals.allSatisfy { !protectedIDs.contains($0.cueID) })

        // Shifted Karaoke-page lines preserve exact whole-centisecond bounds, leadCs, and syllable durations.
        #expect(previewOn.shiftedPageLines.count == 6)
        for (idx, line) in previewOn.shiftedPageLines.enumerated() {
            #expect(line.startMs % 10 == 0 && line.endMs % 10 == 0)
            let expectedLead = Self.verses[idx].leadCs
            #expect(line.effectiveLeadCs == expectedLead)
            #expect(line.syllables.map(\.durationCs) == bundle.pageLines[idx].line.syllables.map(\.durationCs))
        }

        // 21g independent hasGuide + PopOffFallConfig preserved on renderConfig and applied CueKaraoke.
        #expect(previewOn.shiftedRenderConfig?.animation.hasGuide == true)
        #expect(previewOn.shiftedRenderConfig?.animation.fillEffect == .verticalGradient)
        #expect(previewOn.shiftedRenderConfig?.animation.popOff == PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate))

        let timedCorrections = previewOn.corrections.filter(\.appliesKaraoke)
        #expect(!timedCorrections.isEmpty)
        for c in timedCorrections {
            #expect(c.afterStartMs % 10 == 0 && c.afterEndMs % 10 == 0)
            #expect(c.karaoke?.animation.hasGuide == true)
            #expect(c.karaoke?.animation.fillEffect == .verticalGradient)
            #expect(c.karaoke?.animation.popOff == PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate))
        }

        // Carried Song Block shifted cleanly to centisecond start via SeasonThemeTemplateEngine.carried.
        let carriedBlock = try #require(previewOn.shiftedSongBlock)
        #expect(carriedBlock.startMs == previewOn.effectiveStartMs)
        #expect(carriedBlock.startMs % 10 == 0)
        #expect(carriedBlock.lines.count == 6 && carriedBlock.effects.count == 6)
    }

    // MARK: - 5. Guardrail: All 619 Curated Presets Intact

    @Test("All 619 curated karaoke presets remain intact")
    func curatedPresetsCountGuardrail() {
        #expect(KaraokeAnimationPreset.curated.count == 619)
    }
}
