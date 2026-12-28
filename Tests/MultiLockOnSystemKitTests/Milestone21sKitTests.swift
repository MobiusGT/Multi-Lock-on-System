import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Milestone 21s (S-183) Foreign Reference Guide Engine (Kit)")
struct Milestone21sKitTests {
    // MARK: - 1. Event Classifier & Constant Offset

    @Test("Classifier separates Dialogue, Signs (\\pos/Sign style), and Romaji \\k Karaoke cleanly with offsetMs")
    func classifierSeparatesDialogueSignsAndRomajiKaraoke() throws {
        let ass = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1280
        PlayResY: 720

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,44,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,24,1
        Style: Sign_Board,Arial,36,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,5,20,20,24,1
        Style: OP_Romaji,Arial,38,&H00FFFFFF,&H0000FFFF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,8,20,20,20,1
        Style: OP_ES,Arial,38,&H00FFFFFF,&H0000FFFF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,2,20,20,20,1
        Style: Title_Ep,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,5,20,20,24,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,Haruka,0,0,0,,Buenos días, Akira.
        Dialogue: 0,0:00:03.50,0:00:05.50,Default,Akira,0,0,0,,{\\i1\\an8}¿Dónde está el mapa?
        Dialogue: 0,0:00:06.00,0:00:08.50,Sign_Board,,0,0,0,,Estación Norte
        Dialogue: 0,0:00:09.00,0:00:11.00,Default,,0,0,0,,{\\pos(640,180)}Café Mirador
        Dialogue: 0,0:00:11.50,0:00:13.00,Title_Ep,,0,0,0,,Episodio 1: Amanecer
        Dialogue: 0,0:00:14.00,0:00:16.50,Default,,0,0,0,,{\\move(100,100,200,100)}Salida
        Dialogue: 0,0:00:17.00,0:00:19.00,Default,,0,0,0,,{\\org(640,360)\\frz15}Aviso
        Dialogue: 0,0:00:20.00,0:00:23.00,OP_Romaji,,0,0,0,,{\\kf40}hi{\\kf40}ka{\\kf40}ri {\\kf50}wo {\\kf60}sa{\\kf70}ga{\\kf70}su
        Dialogue: 0,0:00:23.50,0:00:26.00,OP_Romaji,,0,0,0,,{\\k30}yo{\\k30}zo{\\k40}ra {\\k50}ni {\\k50}ma{\\k50}u
        Dialogue: 0,0:00:20.00,0:00:23.00,OP_ES,,0,0,0,,{\\kf80}Buscando {\\kf80}la {\\kf80}luz
        Dialogue: 0,0:00:23.50,0:00:26.00,Default,,0,0,0,,{\\kf50}光{\\kf50}を{\\kf50}探{\\kf50}す
        """

        let track = try ForeignReferenceGuideEngine.parseAndClassify(
            content: ass,
            fileName: "episode_es.ass",
            formatHint: .ass,
            offsetMs: 500
        )

        // Dialogue excludes signs, Romaji \k, and non-Romaji \k karaoke.
        #expect(track.dialogue.count == 2)
        #expect(track.dialogue[0].startMs == 1_500)
        #expect(track.dialogue[0].endMs == 3_500)
        #expect(track.dialogue[0].actor == "Haruka")
        #expect(track.dialogue[0].isItalic == false)
        #expect(track.dialogue[0].isTopZone == false)

        #expect(track.dialogue[1].startMs == 4_000)
        #expect(track.dialogue[1].endMs == 6_000)
        #expect(track.dialogue[1].actor == "Akira")
        #expect(track.dialogue[1].isItalic == true)
        #expect(track.dialogue[1].isTopZone == true)
        #expect(track.dialogue[1].zone == .top)

        // Signs capture Sign_Board, \pos, Title_Ep, \move, and \org with shifted timings and preserved importedASS.
        #expect(track.signs.count == 5)
        #expect(track.signs[0].startMs == 6_500 && track.signs[0].endMs == 9_000)
        #expect(track.signs[1].typesetBounds != nil)
        #expect(track.signs[1].importedASS != nil)
        #expect(track.signs[1].importedASS?.events.first?.startMs == 9_500)

        // Romaji \k karaoke captures only Japanese Romaji \k/\kf lines (rejecting Spanish & Kanji \k).
        #expect(track.romajiKaraoke.count == 2)
        #expect(track.romajiKaraoke[0].startMs == 20_500 && track.romajiKaraoke[0].endMs == 23_500)
        #expect(track.romajiKaraoke[0].romajiText == "hikari wo sagasu")
        #expect(track.romajiKaraoke[1].romajiText == "yozora ni mau")
        #expect(track.excludedOtherKaraokeCount == 2)

        // Default config turns sign import, Romaji karaoke harvest, and Latin proper-noun hint ON.
        let cfg = track.defaultConfig(filePath: "/tmp/episode_es.ass")
        #expect(cfg.mode == .windowedScan)
        #expect(cfg.importPositionedSigns == true)
        #expect(cfg.harvestRomajiKaraoke == true)
        #expect(cfg.hintProperNouns == true)
        #expect(cfg.offsetMs == 500)
    }

    @Test("Negative offsetMs shifts cleanly, clamps crossing cues to 0, and drops pre-zero events")
    func negativeOffsetClamping() throws {
        let srt = """
        1
        00:00:00,200 --> 00:00:00,800
        Dropped before zero.

        2
        00:00:00,700 --> 00:00:02,200
        Partially shifted across zero.

        3
        00:00:05,000 --> 00:00:07,000
        Normally shifted.
        """
        let track = try ForeignReferenceGuideEngine.parseAndClassify(
            content: srt,
            fileName: "ep.srt",
            formatHint: .srt,
            offsetMs: -1_000
        )
        #expect(track.dialogue.count == 2)
        #expect(track.dialogue[0].startMs == 0 && track.dialogue[0].endMs == 1_200)
        #expect(track.dialogue[1].startMs == 4_000 && track.dialogue[1].endMs == 6_000)
    }

    // MARK: - 2. Exact Timing Overlay Sampling, Deduplication & Truncation Detection

    @Test("Exact Timing Overlay samples [start+20%, mid, end-20%] and clamps short cues cleanly")
    func exactOverlaySamplingTimestamps() {
        let normal = ForeignReferenceGuideEngine.exactOverlaySampleTimestampsMs(startMs: 1_000, endMs: 3_000)
        #expect(normal == [1_400, 2_000, 2_600])

        let shortCue = ForeignReferenceGuideEngine.exactOverlaySampleTimestampsMs(startMs: 500, endMs: 540)
        #expect(shortCue == [520])

        let clamped = ForeignReferenceGuideEngine.exactOverlaySampleTimestampsMs(
            startMs: 9_000,
            endMs: 12_000,
            maxVideoMs: 10_000
        )
        #expect(clamped.allSatisfy { $0 >= 9_000 && $0 <= 10_000 })
        #expect(clamped == [9_200, 9_500, 9_800])
    }

    @Test("Adjacent duplicate OCR deduplication merges split foreign cues while keeping empty-OCR cues separate")
    func adjacentDuplicateDeduplicationAndEmptyPreservation() {
        let items: [ExactOverlayCueCandidate] = [
            ExactOverlayCueCandidate(
                startMs: 1_000, endMs: 2_000, zone: .bottom,
                ocrText: "We have to leave now.", confidence: 0.91,
                cropFilename: "cue_0001.png", foreignReferenceText: "Tenemos que irnos ahora.",
                actor: "Ren", isItalic: false
            ),
            ExactOverlayCueCandidate(
                startMs: 2_050, endMs: 3_100, zone: .bottom,
                ocrText: "We have to  leave now.", confidence: 0.96,
                cropFilename: "cue_0002.png", foreignReferenceText: "Antes de que sea tarde.",
                actor: "", isItalic: true
            ),
            // Two consecutive empty-OCR cues must NEVER merge or be dropped.
            ExactOverlayCueCandidate(
                startMs: 4_000, endMs: 5_000, zone: .bottom,
                ocrText: "", confidence: 0.0,
                cropFilename: "cue_0003.png", foreignReferenceText: "¿Me escuchas bien?"
            ),
            ExactOverlayCueCandidate(
                startMs: 5_100, endMs: 6_200, zone: .bottom,
                ocrText: "", confidence: 0.0,
                cropFilename: "cue_0004.png", foreignReferenceText: "¡Responde por favor!"
            ),
        ]

        let deduped = ForeignReferenceGuideEngine.deduplicateAdjacentExactOverlayCues(items)
        #expect(deduped.count == 3)
        #expect(deduped[0].startMs == 1_000 && deduped[0].endMs == 3_100)
        #expect(deduped[0].cropFilename == "cue_0002.png")
        #expect(deduped[0].actor == "Ren")
        #expect(deduped[0].isItalic == true)
        #expect(deduped[0].foreignReferenceText == "Tenemos que irnos ahora.\nAntes de que sea tarde.")
        #expect(deduped[1].ocrText.isEmpty && deduped[1].foreignReferenceText == "¿Me escuchas bien?")
        #expect(deduped[2].ocrText.isEmpty && deduped[2].foreignReferenceText == "¡Responde por favor!")
    }

    @Test("Empty-OCR and <30% truncation detector catches dropped/half-cut reads while ignoring legitimate short replies")
    func emptyAndTruncatedOCRDetector() {
        // Empty OCR with foreign line is always flagged.
        #expect(
            ForeignReferenceGuideEngine.detectOCRCoverageIssue(
                ocrText: "",
                foreignReferenceText: "Espera un segundo."
            ) == .emptyOCR
        )

        // Multi-word foreign line with severely truncated (< 30%) OCR is flagged.
        let truncated = ForeignReferenceGuideEngine.detectOCRCoverageIssue(
            ocrText: "We can",
            foreignReferenceText: "Nosotros podemos llegar a la estación antes del amanecer."
        )
        if case .truncatedOCR(let ratio) = truncated {
            #expect(ratio < 0.30)
        } else {
            Issue.record("Expected .truncatedOCR, got \(String(describing: truncated))")
        }

        // Legitimate short replies are NOT falsely flagged.
        #expect(ForeignReferenceGuideEngine.detectOCRCoverageIssue(ocrText: "Yes.", foreignReferenceText: "Sí.") == nil)
        #expect(ForeignReferenceGuideEngine.detectOCRCoverageIssue(ocrText: "OK", foreignReferenceText: "I see.") == nil)
        #expect(ForeignReferenceGuideEngine.detectOCRCoverageIssue(ocrText: "Sure", foreignReferenceText: "Claro.") == nil)
        #expect(ForeignReferenceGuideEngine.detectOCRCoverageIssue(ocrText: "No", foreignReferenceText: "はい") == nil)

        // Normal full-length read is NOT flagged.
        #expect(
            ForeignReferenceGuideEngine.detectOCRCoverageIssue(
                ocrText: "We can reach the station before sunrise.",
                foreignReferenceText: "Nosotros podemos llegar a la estación antes del amanecer."
            ) == nil
        )
        // Cue with no foreign reference is never flagged.
        #expect(ForeignReferenceGuideEngine.detectOCRCoverageIssue(ocrText: "", foreignReferenceText: nil) == nil)
    }

    // MARK: - 3. Windowed Scan ±1.0 s Range Merger & Pre-OCR Sync Probe

    @Test("Windowed Scan ±1.0 s range merger produces sorted, clamped, non-overlapping brackets")
    func windowedScanRangeMerger() {
        let dialogue: [ForeignReferenceDialogueCue] = [
            ForeignReferenceDialogueCue(index: 1, startMs: 10_000, endMs: 12_000, text: "Late cue"),
            ForeignReferenceDialogueCue(index: 2, startMs: 400, endMs: 1_500, text: "Near start"),
            ForeignReferenceDialogueCue(index: 3, startMs: 2_800, endMs: 4_000, text: "Adjacent within 2s"),
            ForeignReferenceDialogueCue(index: 4, startMs: 19_500, endMs: 22_000, text: "Near end"),
        ]

        let ranges = ForeignReferenceGuideEngine.windowedScanRanges(
            for: dialogue,
            expandMs: 1_000,
            maxDurationMs: 20_000
        )

        #expect(ranges == [0...5_000, 9_000...13_000, 18_500...20_000])

        // Verify FFmpegStage1Pipeline keeps empty-range args unchanged and adds select/pts/passthrough when windowed.
        let unwindowedArgs = FFmpegStage1Pipeline.streamArguments(
            videoPath: "/tmp/a.mkv", zone: .defaultBottomZone, exclusionMasks: [], codedWidth: 1280, codedHeight: 720
        )
        #expect(!unwindowedArgs.contains("-fps_mode"))
        let windowedArgs = FFmpegStage1Pipeline.streamArguments(
            videoPath: "/tmp/a.mkv", zone: .defaultBottomZone, exclusionMasks: [], codedWidth: 1280, codedHeight: 720,
            ranges: ranges
        )
        #expect(windowedArgs.contains("-fps_mode"))
        #expect(windowedArgs.contains { $0.contains("between(t,0.000,5.000)") && $0.contains("mls.t") })
    }

    @Test("Pre-OCR Sync Probe selects 8–10 evenly spread cues and warns strictly above 30% blank rate")
    func syncProbeSelectionAndThreshold() {
        let twenty = (1...20).map {
            ForeignReferenceDialogueCue(index: $0, startMs: $0 * 2_000, endMs: $0 * 2_000 + 1_200, text: "Line \($0)")
        }
        let sampled = ForeignReferenceGuideEngine.selectSyncProbeCues(from: twenty)
        #expect(sampled.count == 10)
        #expect(sampled.first!.index <= 3 && sampled.last!.index >= 18)

        let few = Array(twenty.prefix(4))
        #expect(ForeignReferenceGuideEngine.selectSyncProbeCues(from: few).count == 4)

        // 7 of 10 visible -> 30% blank -> passes cleanly (threshold is strictly > 30%).
        let borderlinePass = ForeignReferenceGuideEngine.evaluateSyncProbe(probedCount: 10, visibleTextCount: 7)
        #expect(!borderlinePass.shouldWarn)
        #expect(borderlinePass.summaryText == "7 of 10 cues had visible text")

        // 6 of 10 visible -> 40% blank -> warns.
        let warn = ForeignReferenceGuideEngine.evaluateSyncProbe(probedCount: 10, visibleTextCount: 6)
        #expect(warn.shouldWarn)
        #expect(warn.summaryText == "6 of 10 cues had visible text")
    }

    // MARK: - 4. Metadata Transfer, Proper-Noun Extractor & Romaji \k Harvest

    @Test("Metadata transfer copies Actor, \\i1, and \\an8 via exact match and temporal overlap while respecting CueLockFlags.text")
    func metadataTransferAndLockRespect() {
        let dialogue = [
            ForeignReferenceDialogueCue(
                index: 1, startMs: 1_000, endMs: 3_000,
                text: "Mira hacia arriba.", actor: "Sora", isItalic: true, isTopZone: true
            ),
            ForeignReferenceDialogueCue(
                index: 2, startMs: 3_100, endMs: 5_000,
                text: "Ya viene el tren.", actor: "Kaito", isItalic: false, isTopZone: false
            ),
        ]

        let overlap = ForeignReferenceGuideEngine.matchOverlappingForeignCues(
            startMs: 1_150, endMs: 2_900, in: dialogue
        )
        #expect(overlap?.primary.actor == "Sora")

        let unlocked = ForeignReferenceGuideEngine.applyMetadataTransfer(
            existingSpeaker: "",
            existingIsItalic: false,
            existingZone: .bottom,
            locks: [],
            matchedForeign: overlap!.primary,
            combinedForeignText: overlap!.combinedForeignText
        )
        #expect(unlocked.speakerLabel == "Sora")
        #expect(unlocked.isItalic == true)
        #expect(unlocked.zone == .top)
        #expect(unlocked.foreignReferenceText == "Mira hacia arriba.")
        #expect(unlocked.didMutateMetadata == true)

        // Text-locked cue must never overwrite speaker, italic, or zone.
        let locked = ForeignReferenceGuideEngine.applyMetadataTransfer(
            existingSpeaker: "Original",
            existingIsItalic: false,
            existingZone: .bottom,
            locks: [.text],
            matchedForeign: overlap!.primary,
            combinedForeignText: overlap!.combinedForeignText
        )
        #expect(locked.speakerLabel == "Original")
        #expect(locked.isItalic == false)
        #expect(locked.zone == .bottom)
        #expect(locked.didMutateMetadata == false)
    }

    @Test("Latin proper-noun extractor pulls repeated capitalized names while ignoring sentence-initial stopwords")
    func properNounExtractorFiltersStopwords() {
        let dialogue = [
            ForeignReferenceDialogueCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Pero donde está Valdris hoy?"),
            ForeignReferenceDialogueCue(index: 2, startMs: 4_000, endMs: 6_000, text: "Pero creo que Valdris fue a Neo Solaria."),
            ForeignReferenceDialogueCue(index: 3, startMs: 7_000, endMs: 9_000, text: "Entonces buscamos a Maribel en Neo Solaria."),
            ForeignReferenceDialogueCue(index: 4, startMs: 10_000, endMs: 12_000, text: "Entonces dile a Maribel que espere."),
            ForeignReferenceDialogueCue(index: 5, startMs: 13_000, endMs: 15_000, text: "Mira esto ahora."),
            ForeignReferenceDialogueCue(index: 6, startMs: 16_000, endMs: 18_000, text: "Mira eso también."),
        ]

        let extracted = ForeignReferenceGuideEngine.extractProperNouns(from: dialogue)
        #expect(extracted.contains("Valdris"))
        #expect(extracted.contains("Maribel"))
        #expect(extracted.contains("Neo Solaria"))
        #expect(!extracted.contains("Pero"))
        #expect(!extracted.contains("Entonces"))
        #expect(!extracted.contains("Mira"))

        let combined = ForeignReferenceGuideEngine.supplementedCustomWords(
            base: ["Valdris", "Shiro"],
            foreignHints: extracted
        )
        #expect(combined.filter { $0.caseInsensitiveCompare("Valdris") == .orderedSame }.count == 1)
        #expect(combined.contains("Maribel"))
    }

    @Test("Romaji \\k Karaoke harvester populates KaraokeDocument and preserves 21p aligned/manual lines")
    func romajiKaraokeHarvesterRespects21pProtection() throws {
        let ass = """
        [Script Info]
        ScriptType: v4.00+
        PlayResX: 1920
        PlayResY: 1080

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: OP_Romaji,Arial,44,&H00FFFFFF,&H0000FFFF,&H00000000,&H64000000,0,0,0,0,100,100,0,0,1,2,1,8,20,20,24,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:10.00,0:00:13.00,OP_Romaji,,0,0,0,,{\\kf40}hi{\\kf50}ka{\\kf60}ri {\\kf50}wo
        Dialogue: 0,0:00:13.50,0:00:16.50,OP_Romaji,,0,0,0,,{\\kf45}to{\\kf55}bi{\\kf50}ko{\\kf50}e{\\kf50}te
        """
        let track = try ForeignReferenceGuideEngine.parseAndClassify(content: ass, fileName: "op.ass", formatHint: .ass)
        #expect(track.romajiKaraoke.count == 2)

        // Fresh harvest populates both lines and song span.
        let fresh = try #require(ForeignReferenceGuideEngine.buildHarvestedKaraokeDocument(from: track.romajiKaraoke))
        #expect(fresh.harvestedLineCount == 2)
        #expect(fresh.preservedProtectedLineCount == 0)
        #expect(fresh.songStartMs == 10_000 && fresh.songEndMs == 16_500)
        #expect(fresh.document.lines.count == 2)
        #expect(fresh.document.lines[0].syllables.map(\.durationCs) == [40, 50, 60, 50])

        // Re-harvesting when line 0 has aligned timing (protected by 21p) and line 1 is an unaligned
        // uniform estimate preserves line 0 untouched while populating line 1 from the foreign \k track.
        var existingDoc = fresh.document
        existingDoc.lines[0].timingSource = .aligned
        existingDoc.lines[0].syllables[0].durationCs = 77
        existingDoc.lines[0].leadCs = 12
        existingDoc.lines[1].timingSource = .estimated
        existingDoc.lines[1].syllables = existingDoc.lines[1].syllables.map { syl in
            var copy = syl
            copy.moraCount = 1
            copy.durationCs = 50
            return copy
        }

        let protected = try #require(
            ForeignReferenceGuideEngine.buildHarvestedKaraokeDocument(
                from: track.romajiKaraoke,
                existingDocument: existingDoc
            )
        )
        #expect(protected.preservedProtectedLineCount == 1)
        #expect(protected.harvestedLineCount == 1)
        #expect(protected.document.lines[0].timingSource == .aligned)
        #expect(protected.document.lines[0].syllables[0].durationCs == 77)
        #expect(protected.document.lines[0].leadCs == 12)
    }

    // MARK: - 5. ASSReviewMetadata Round-Trip, Zero Path Leakage & Golden Byte-Parity

    @Test("ASSReviewMetadata round-trips foreignReferenceText with zero path leakage and keeps Clean Copy / default-OFF byte-identical")
    func assReviewMetadataRoundTripAndByteParity() throws {
        let cueID = UUID()
        let plainCue = ExportableSubtitleCue(
            index: 1, startMs: 1_000, endMs: 3_000, text: "Good morning!", cueID: cueID
        )
        let refCue = ExportableSubtitleCue(
            index: 1, startMs: 1_000, endMs: 3_000, text: "Good morning!", cueID: cueID,
            foreignReferenceText: "Buenos días!"
        )
        let leakyPathCue = ExportableSubtitleCue(
            index: 2, startMs: 3_500, endMs: 5_000, text: "Over here.", cueID: UUID(),
            foreignReferenceText: "/Users/alice/Desktop/secret_episode.ass"
        )

        // Default-OFF (Clean Copy): byte-identical regardless of foreignReferenceText.
        let defaultOffOptions = SubtitleExportOptions()
        #expect(defaultOffOptions.includeReviewMetadata == false)
        let renderedPlain = ASSExporter.render([plainCue], options: defaultOffOptions)
        let renderedWithRefOff = ASSExporter.render([refCue], options: defaultOffOptions)
        #expect(renderedPlain == renderedWithRefOff)
        #expect(!renderedWithRefOff.contains("Buenos"))
        #expect(!renderedWithRefOff.contains("mls:"))

        // Opt-in review metadata ON: round-trips clean foreignReferenceText and strips local paths!
        var metadataOptions = SubtitleExportOptions()
        metadataOptions.includeReviewMetadata = true
        let renderedMeta = ASSExporter.render([refCue, leakyPathCue], options: metadataOptions)
        #expect(!renderedMeta.contains("/Users/alice"))

        let readBack = try #require(try ASSReviewMetadata.read(renderedMeta))
        #expect(readBack.records.count == 2)
        #expect(readBack.records[0].cue.foreignReferenceText == "Buenos días!")
        #expect(readBack.records[1].cue.foreignReferenceText == nil)

        // SubtitleImportEngine restores foreignReferenceText from mls:data losslessly.
        let imported = try SubtitleImportEngine.parse(content: renderedMeta, fileName: "roundtrip.ass", formatHint: .ass)
        #expect(imported.cues.count == 2)
        #expect(imported.cues[0].foreignReferenceText == "Buenos días!")
        #expect(imported.cues[1].foreignReferenceText == nil)
    }
}
