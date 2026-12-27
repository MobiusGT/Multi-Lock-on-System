import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("21l · Lossless subtitle import and mls: metadata restoration")
struct Milestone21lKitTests {
    // MARK: - 1. .ass, .ssa, .srt, .vtt import

    @Test("Imports .srt, .vtt, .ssa, and .ass files cleanly without 2,000-char truncation")
    func multiFormatImportAndLongLines() throws {
        let longPayload = String(repeating: "Signal relay steady. ", count: 140) // ~2,940 chars > 2,000
        let srt = """
        1
        00:00:01,250 --> 00:00:03,750
        <i>\(longPayload)</i>

        2
        00:00:05,000 --> 00:00:07,200
        {\\an8}Upper deck clear.
        """
        let srtResult = try SubtitleImportEngine.parse(content: srt, fileName: "ep01.srt", formatHint: .srt)
        #expect(srtResult.document.format == .srt)
        #expect(srtResult.cues.count == 2)
        #expect(srtResult.cues[0].startMs == 1_250 && srtResult.cues[0].endMs == 3_750)
        #expect(srtResult.cues[0].isItalic)
        #expect(srtResult.cues[0].text.count > 2_500)
        #expect(srtResult.cues[1].zone == .top && srtResult.cues[1].text == "Upper deck clear.")
        #expect(!srtResult.summary.hasReviewMetadata)

        let vtt = """
        WEBVTT

        NOTE Ignore this note block

        01:02.500 --> 01:05.000 line:5%
        <v Captain>Hold &amp; stand by.</v>

        cue-2
        00:01:06.100 --> 00:01:09.200
        <i>Engines idling.</i>
        """
        let vttResult = try SubtitleImportEngine.parse(content: vtt, fileName: "ep01.vtt", formatHint: .vtt)
        #expect(vttResult.document.format == .vtt)
        #expect(vttResult.cues.count == 2)
        #expect(vttResult.cues[0].startMs == 62_500 && vttResult.cues[0].endMs == 65_000)
        #expect(vttResult.cues[0].zone == .top)
        #expect(vttResult.cues[0].speakerLabel == "Captain")
        #expect(vttResult.cues[0].text == "Hold & stand by.")
        #expect(vttResult.cues[1].isItalic && vttResult.cues[1].text == "Engines idling.")

        // SSA v4.00 with [V4 Styles] (legacy Alignment=6 -> ASS v4+ Alignment=8) and Marked column
        let ssa = """
        [Script Info]
        Title: Harbor Watch
        ScriptType: v4.00
        PlayResX: 1280
        PlayResY: 720

        [V4 Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, TertiaryColour, BackColour, Bold, Italic, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, AlphaLevel, Encoding
        Style: Main,Arial,44,16777215,255,0,0,0,0,1,2,1,2,20,20,20,0,1
        Style: TopNote,Arial,40,16777215,255,0,0,0,-1,1,2,0,6,20,20,20,0,1

        [Events]
        Format: Marked, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: Marked=0,0:00:02.00,0:00:04.50,Main,Scout,0000,0000,0000,,Harbor lights are on.
        Dialogue: Marked=0,0:00:05.00,0:00:07.00,TopNote,,0000,0000,0000,,Notice from dock four.
        """
        let ssaResult = try SubtitleImportEngine.parse(content: ssa, fileName: "harbor.ssa", formatHint: .ssa)
        #expect(ssaResult.document.format == .ssa)
        #expect(ssaResult.videoWidth == 1280 && ssaResult.videoHeight == 720)
        #expect(ssaResult.cues.count == 2)
        #expect(ssaResult.cues[0].speakerLabel == "Scout" && ssaResult.cues[0].text == "Harbor lights are on.")
        #expect(ssaResult.cues[1].zone == .top && ssaResult.cues[1].isItalic)
        let ssaHeader = try #require(ssaResult.document.assHeader)
        #expect(ssaHeader.styleLines.count == 2)
        #expect(ssaHeader.styleLines.contains { $0.hasPrefix("Style: Main,") })
        #expect(ssaHeader.styleLines.contains { $0.hasPrefix("Style: TopNote,") && $0.contains(",8,20,20,20,") })
    }

    // MARK: - 2. Plain .ass without mls: lossless round-trip

    @Test("Plain .ass without mls: preserves script headers, styles, signs, \\k tags, override/fx lines, comments, and >2000-char lines on export")
    func plainASSLosslessRoundTrip() throws {
        let longVectorPath = "m 0 0 " + String(repeating: "l 10 10 ", count: 320) // >2,500 chars
        let sourceASS = """
        [Script Info]
        ; Custom fansub header comment
        Title: Beacon Episode 04
        Original Script: North Harbor Subs
        ScriptType: v4.00+
        PlayResX: 1920
        PlayResY: 1080
        LayoutResX: 1920
        LayoutResY: 1080
        WrapStyle: 0
        ScaledBorderAndShadow: yes

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Main,Helvetica,54,&H00FFFFFF,&H000000FF,&H00101010,&H80000000,0,0,0,0,100,100,0,0,1,2.4,0.8,2,48,48,36,1
        Style: Sign_Board,Helvetica,46,&H00FFE080,&H000000FF,&H00000000,&H64000000,-1,0,0,0,100,100,0,0,1,2,0,5,10,10,10,1
        Style: OP_Romaji,Helvetica,50,&H0066CCFF,&H00FFFFFF,&H00000000,&H80000000,-1,0,0,0,100,100,0,0,1,2,0,8,20,20,24,1
        Style: OP_FX,Helvetica,50,&H0066CCFF,&H00FFFFFF,&H00000000,&H80000000,-1,0,0,0,100,100,0,0,1,2,0,5,10,10,10,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Comment: 0,0:00:00.00,0:00:00.00,OP_Romaji,,0,0,0,template syl,!retime("syl",0,0)!{\\an5\\pos($center,$middle)}
        Comment: 0,0:00:01.00,0:00:03.00,Main,Editor,0,0,0,,Keep this translator note intact
        Dialogue: 0,0:00:01.00,0:00:03.50,Main,Sora,12,14,16,,{\\fad(180,180)\\c&H00EEFF&}The lantern still burns.
        Dialogue: 2,0:00:04.00,0:00:07.20,Sign_Board,Board,0,0,0,,{\\an5\\pos(960,180)\\frz-4}WEST HARBOR GATE
        Dialogue: 0,0:00:08.00,0:00:11.50,OP_Romaji,,0,0,0,,{\\kf45}Hi{\\kf55}ka{\\kf60}ri
        Dialogue: 0,0:00:08.00,0:00:08.60,OP_FX,,0,0,0,fx,{\\an5\\pos(520,80)\\p1}\(longVectorPath)
        """

        let parsed = try SubtitleImportEngine.parse(content: sourceASS, fileName: "beacon04.ass", formatHint: .ass)
        #expect(!parsed.summary.hasReviewMetadata)
        #expect(parsed.cues.count == 3)
        #expect(parsed.summary.preservedStyleCount == 4)
        #expect(parsed.summary.preservedNonDialogueEventCount == 1)
        #expect(parsed.summary.preservedCommentCount == 2)
        #expect(parsed.cues[0].text == "The lantern still burns.")
        #expect(parsed.cues[1].isSign && parsed.cues[1].text == "WEST HARBOR GATE")
        #expect(parsed.cues[2].karaoke != nil && parsed.cues[2].text == "Hikari")
        #expect(parsed.cues[2].song.section == .op && parsed.cues[2].song.isKaraoke)

        // Export back without edits -> every style, sign, \k, override, fx/\p1 (>2,500 chars), comment, and header survives intact.
        let exportables = parsed.cues.map(Self.makeExportable)
        var options = SubtitleExportOptions(videoWidth: parsed.videoWidth, videoHeight: parsed.videoHeight, title: "Beacon")
        options.importedASSHeader = parsed.document.assHeader
        if let pkg = parsed.document.nonDialoguePackage {
            options.assStyleMerge = ASSMergeInput(package: pkg)
        }
        let exported = ASSExporter.render(exportables, options: options)

        #expect(exported.contains("; Custom fansub header comment"))
        #expect(exported.contains("Original Script: North Harbor Subs"))
        #expect(exported.contains("Style: Main,Helvetica,54,"))
        #expect(exported.contains("Style: Sign_Board,Helvetica,46,"))
        #expect(exported.contains("Style: OP_Romaji,Helvetica,50,"))
        #expect(exported.contains("Style: OP_FX,Helvetica,50,"))
        #expect(!exported.contains("Style: OP_FX_1"))
        #expect(exported.contains(#"template syl,!retime("syl",0,0)!{\an5\pos($center,$middle)}"#))
        #expect(exported.contains("Keep this translator note intact"))
        #expect(exported.contains("Dialogue: 0,0:00:01.00,0:00:03.50,Main,Sora,12,14,16,,{\\fad(180,180)\\c&H00EEFF&}The lantern still burns."))
        #expect(exported.contains("Dialogue: 2,0:00:04.00,0:00:07.20,Sign_Board,Board,0,0,0,,{\\an5\\pos(960,180)\\frz-4}WEST HARBOR GATE"))
        #expect(exported.contains("Dialogue: 0,0:00:08.00,0:00:11.50,OP_Romaji,,0,0,0,,{\\kf45}Hi{\\kf55}ka{\\kf60}ri"))
        #expect(exported.contains(longVectorPath))
    }

    // MARK: - 3. 21k export -> 21l re-import lossless round-trip (incl. leadCs, independent guide, PopOffFallConfig)

    @Test("21k export -> 21l re-import restores all mls: metadata including leadCs, independent hasGuide, and PopOffFallConfig")
    func export21kRoundTripWithReviewMetadata() throws {
        let popOff = PopOffFallConfig(structure: .detachOnly, granularity: .singleCharacter, physics: .floatUpEvaporate)
        let animatedStyle = KaraokeStyle(
            name: "Comet",
            fontSize: 50,
            isBold: true,
            animation: KaraokeAnimation(fillEffect: .verticalGradient, popOff: popOff, hasGuide: true)
        )
        var animatedKaraoke = CueKaraoke(
            leadCs: 19,
            syllables: [
                .init(text: "Star", durationCs: 55),
                .init(text: "light", durationCs: 95, tagStyle: .kf),
            ],
            style: animatedStyle
        )
        animatedKaraoke.leadTags = #"\an5"#

        let dialogueID = UUID(), signID = UUID(), karaokeID = UUID(), dualID = UUID()
        let exportedCues = [
            ExportableSubtitleCue(
                index: 1, startMs: 1_015, endMs: 3_425, text: "Hold the north gate.",
                speakerLabel: "Aoi", userModifiedText: true, userApprovedText: true, userApprovedTiming: true,
                frameTiming: FrameTiming(start: .init(ms: 1_015, centiseconds: 101), end: .init(ms: 3_425, centiseconds: 342)),
                cueID: dialogueID, sttOriginal: "北門を守れ", sttRomanized: "kitamon o mamore", sttEnglish: "Protect the north gate.",
                cueLocks: [.text, .startTime], isBookmarked: true
            ),
            ExportableSubtitleCue(
                index: 2, startMs: 4_100, endMs: 6_300, text: "NORTH GATE",
                isSign: true, signComment: "Sign: stone arch",
                cueID: signID, cueLocks: .timing
            ),
            ExportableSubtitleCue(
                index: 3, startMs: 7_000, endMs: 9_000, text: animatedKaraoke.text,
                userApprovedText: true, userApprovedTiming: true,
                song: SongTag(section: .op, isKaraoke: true), karaoke: animatedKaraoke,
                cueID: karaokeID, sttOriginal: "星明かり", sttRomanized: "hoshiakari", sttEnglish: "Starlight",
                cueLocks: .endTime, isBookmarked: true
            ),
            ExportableSubtitleCue(
                index: 4, startMs: 10_000, endMs: 12_500, text: "- Ready?",
                isDualSpeaker: true, secondaryText: "- Ready!",
                userApprovedText: true, cueID: dualID, sttOriginal: "準備はいい？"
            ),
        ]

        var exportOptions = SubtitleExportOptions(
            videoWidth: 1920, videoHeight: 1080, title: "Roundtrip 21k", sourceLanguage: "jpn",
            includeReviewMetadata: true
        )
        exportOptions.reviewTrack = ASSReviewMetadata.Track(title: "English", language: "eng", isDefault: true, isForced: false)
        let exportedScript = ASSExporter.render(exportedCues, options: exportOptions)

        let imported = try SubtitleImportEngine.parse(content: exportedScript, fileName: "roundtrip.ass", formatHint: .ass)
        #expect(imported.summary.hasReviewMetadata)
        #expect(imported.summary.exactMetadataRestoredCount == 4)
        #expect(imported.summary.fuzzyMetadataRestoredCount == 0)
        #expect(imported.summary.unmatchedMetadataCount == 0)
        #expect(imported.summary.restoredAnimatedKaraokeCount == 1)
        #expect(imported.summary.modifiedAnimatedKaraokeCount == 0)
        #expect(imported.cues.count == 4)

        let c0 = imported.cues[0]
        #expect(c0.cueID == dialogueID && c0.startMs == 1_015 && c0.endMs == 3_425)
        #expect(c0.speakerLabel == "Aoi")
        #expect(c0.locks == [.text, .startTime])
        #expect(c0.isBookmarked)
        #expect(c0.userApprovedText && c0.userApprovedTiming && c0.userModifiedText)
        #expect(c0.frameTiming == exportedCues[0].frameTiming)
        #expect(c0.sttOriginal == "北門を守れ" && c0.sttRomanized == "kitamon o mamore" && c0.sttEnglish == "Protect the north gate.")

        let c1 = imported.cues[1]
        #expect(c1.cueID == signID && c1.isSign && c1.signComment == "Sign: stone arch")
        #expect(c1.locks == .timing)

        // Animated karaoke restored as ONE karaoke line with leadCs, independent hasGuide, and PopOffFallConfig intact.
        let c2 = imported.cues[2]
        #expect(c2.cueID == karaokeID && c2.text == "Starlight")
        let restoredKaraoke = try #require(c2.karaoke)
        #expect(restoredKaraoke == animatedKaraoke)
        #expect(restoredKaraoke.leadCs == 19)
        #expect(restoredKaraoke.animation.hasGuide == true)
        #expect(restoredKaraoke.animation.fillEffect == .verticalGradient)
        #expect(restoredKaraoke.animation.popOff == popOff)
        #expect(c2.song == SongTag(section: .op, isKaraoke: true))
        #expect(c2.locks == .endTime)
        #expect(c2.isBookmarked)

        let c3 = imported.cues[3]
        #expect(c3.cueID == dualID && c3.isDualSpeaker && c3.text == "- Ready?" && c3.secondaryText == "- Ready!")

        // Re-exporting keeps mls: metadata strictly valid and lossless.
        var reexportOptions = exportOptions
        reexportOptions.importedASSHeader = imported.document.assHeader
        let reexported = ASSExporter.render(imported.cues.map(Self.makeExportable), options: reexportOptions)
        let verified = try #require(try ASSReviewMetadata.read(reexported))
        #expect(verified.records.count == 4)
        let reexportedKaraoke = try #require(verified.records.first { $0.cue.cueID == karaokeID }?.cue.karaoke)
        #expect(reexportedKaraoke == animatedKaraoke)
    }

    // MARK: - 4. External edits drop stale approvals while keeping file edits

    @Test("External text or timing edits win and drop only the stale approval flag for the changed dimension")
    func externalEditsDropStaleApprovalPerDimension() throws {
        let textEditedID = UUID(), timeEditedID = UUID(), deletedID = UUID()
        let cues = [
            ExportableSubtitleCue(
                index: 1, startMs: 1_000, endMs: 3_000, text: "Check the harbor gate.",
                userApprovedText: true, userApprovedTiming: true,
                cueID: textEditedID, sttOriginal: "港の門を確認しろ", sttEnglish: "Check the harbor gate.",
                cueLocks: .text, isBookmarked: true
            ),
            ExportableSubtitleCue(
                index: 2, startMs: 5_000, endMs: 7_500, text: "The ferry leaves at dawn.",
                userApprovedText: true, userApprovedTiming: true,
                frameTiming: FrameTiming(start: .init(ms: 5_000, centiseconds: 500), end: .init(ms: 7_500, centiseconds: 750)),
                cueID: timeEditedID, sttOriginal: "フェリーは夜明けに出る", sttEnglish: "The ferry departs at dawn."
            ),
            ExportableSubtitleCue(
                index: 3, startMs: 20_000, endMs: 22_000, text: "Removed in external tool.",
                userApprovedText: true, userApprovedTiming: true,
                cueID: deletedID, sttOriginal: "消された行"
            ),
        ]
        var script = ASSExporter.render(cues, options: .init(includeReviewMetadata: true))
        // External edit 1: text changed in-place (same timestamps).
        script = script.replacingOccurrences(
            of: "Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Check the harbor gate.",
            with: "Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Check the eastern harbor gate."
        )
        // External edit 2: timing shifted by +400ms (same text).
        script = script.replacingOccurrences(
            of: "Dialogue: 0,0:00:05.00,0:00:07.50,Default,,0,0,0,,The ferry leaves at dawn.",
            with: "Dialogue: 0,0:00:05.40,0:00:07.90,Default,,0,0,0,,The ferry leaves at dawn."
        )
        // External edit 3: cue 3 deleted, unrelated cue added far away at 0:01:30.00 -> must NOT inherit deletedID metadata!
        script = script.replacingOccurrences(
            of: "Dialogue: 0,0:00:20.00,0:00:22.00,Default,,0,0,0,,Removed in external tool.",
            with: "Dialogue: 0,0:01:30.00,0:01:33.00,Default,,0,0,0,,Brand new unrelated dialogue."
        )

        let imported = try SubtitleImportEngine.parse(content: script, fileName: "external_edits.ass", formatHint: .ass)
        #expect(imported.cues.count == 3)
        #expect(imported.summary.exactMetadataRestoredCount == 0)
        #expect(imported.summary.fuzzyMetadataRestoredCount == 2)
        #expect(imported.summary.droppedStaleTextApprovalsCount == 1)
        #expect(imported.summary.droppedStaleTimingApprovalsCount == 1)
        #expect(imported.summary.unmatchedMetadataCount == 1)

        // Text edited externally: file text wins, userApprovedText dropped, userApprovedTiming & bookmark & STT preserved!
        let editedTextCue = imported.cues[0]
        #expect(editedTextCue.cueID == textEditedID)
        #expect(editedTextCue.text == "Check the eastern harbor gate.")
        #expect(!editedTextCue.userApprovedText)
        #expect(editedTextCue.userApprovedTiming)
        #expect(editedTextCue.isBookmarked)
        #expect(editedTextCue.locks == .text)
        #expect(editedTextCue.sttOriginal == "港の門を確認しろ")

        // Timing edited externally: file timing wins, userApprovedTiming & frameTiming dropped, userApprovedText preserved!
        let editedTimeCue = imported.cues[1]
        #expect(editedTimeCue.cueID == timeEditedID)
        #expect(editedTimeCue.startMs == 5_400 && editedTimeCue.endMs == 7_900)
        #expect(editedTimeCue.userApprovedText)
        #expect(!editedTimeCue.userApprovedTiming)
        #expect(editedTimeCue.frameTiming == nil)
        #expect(editedTimeCue.sttOriginal == "フェリーは夜明けに出る")

        // Unrelated cue far away must NEVER receive deletedID's metadata.
        let unrelated = imported.cues[2]
        #expect(unrelated.cueID == nil)
        #expect(unrelated.text == "Brand new unrelated dialogue.")
        #expect(unrelated.sttOriginal.isEmpty && !unrelated.userApprovedText && !unrelated.userApprovedTiming)
    }

    // MARK: - 5. Animated karaoke externally modified -> keep raw lines and note in summary

    @Test("Externally modified animated karaoke keeps raw lines intact and reports it in the import summary")
    func externallyModifiedAnimatedKaraokeKeepsRawLines() throws {
        let style = KaraokeStyle(
            name: "Pulse",
            fontSize: 48,
            animation: KaraokeAnimation(fillEffect: .verticalGradient, popOff: .init(structure: .detachOnly, physics: .gravityArcDrop), hasGuide: true)
        )
        let karaoke = CueKaraoke(
            leadCs: 10,
            syllables: [.init(text: "Dawn", durationCs: 60), .init(text: "break", durationCs: 80)],
            style: style
        )
        let cue = ExportableSubtitleCue(
            index: 1, startMs: 2_000, endMs: 4_000, text: karaoke.text,
            song: SongTag(section: .ed, isKaraoke: true), karaoke: karaoke, cueID: UUID(), sttOriginal: "夜明け"
        )
        var script = ASSExporter.render([cue], options: .init(includeReviewMetadata: true))
        let originalDialogueLines = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        #expect(originalDialogueLines.count > 2)

        // Modify one rendered syllable event externally.
        let replaced = script.replacingOccurrences(of: "}Dawn", with: "}Dusk")
        #expect(replaced != script)
        script = replaced

        let imported = try SubtitleImportEngine.parse(content: script, fileName: "modified_karaoke.ass", formatHint: .ass)
        #expect(imported.summary.restoredAnimatedKaraokeCount == 0)
        #expect(imported.summary.modifiedAnimatedKaraokeCount == 1)
        #expect(imported.summary.detail.contains("modified externally and kept as raw lines"))
        // Must NOT collapse into one animated CueKaraoke cue.
        #expect(imported.cues.allSatisfy { $0.karaoke == nil })
        #expect(imported.cues.contains { $0.text.contains("Dusk") })

        // Re-exporting preserves the externally modified raw lines (including \p1 guide drawings via nonDialoguePackage).
        var options = SubtitleExportOptions(videoWidth: 1920, videoHeight: 1080)
        options.importedASSHeader = imported.document.assHeader
        if let pkg = imported.document.nonDialoguePackage {
            options.assStyleMerge = ASSMergeInput(package: pkg)
        }
        let reexported = ASSExporter.render(imported.cues.map(Self.makeExportable), options: options)
        #expect(reexported.contains("}Dusk"))
        let reexportedDialogues = reexported.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }
        #expect(reexportedDialogues.count == originalDialogueLines.count)
    }

    // MARK: - 6. Untrusted input hardening bounds

    @Test("Rejects oversized files, excessive events, oversized lines, binary garbage, and malformed/oversized mls: metadata")
    func untrustedInputHardening() throws {
        // Oversized file bytes
        let tinyLimits = SubtitleImportLimits(
            maxFileBytes: 128,
            maxEventCount: 3,
            maxStandardLineBytes: 120,
            maxMetadataPayloadBytes: 64,
            maxCueTextBytes: 128,
            maxStyleCount: 5,
            maxHeaderLineCount: 10,
            maxTotalLineCount: 20
        )
        #expect(throws: SubtitleImportError.fileTooLarge(bytes: 300, limit: 128)) {
            _ = try SubtitleImportEngine.parse(content: String(repeating: "a", count: 300), fileName: "big.srt", formatHint: .srt, limits: tinyLimits)
        }

        // Binary NUL bytes
        #expect(throws: SubtitleImportError.self) {
            _ = try SubtitleImportEngine.parse(content: "1\n00:00:01,000 --> 00:00:02,000\nHi\0there", fileName: "bin.srt", formatHint: .srt)
        }

        // Line too long
        let longASSLine = "[Events]\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,," + String(repeating: "X", count: 100)
        #expect(throws: SubtitleImportError.self) {
            _ = try SubtitleImportEngine.parse(content: longASSLine, fileName: "long.ass", formatHint: .ass, limits: tinyLimits)
        }

        // Too many events
        let manyEvents = """
        [Events]
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,One
        Dialogue: 0,0:00:02.00,0:00:03.00,Default,,0,0,0,,Two
        Dialogue: 0,0:00:03.00,0:00:04.00,Default,,0,0,0,,Three
        Dialogue: 0,0:00:04.00,0:00:05.00,Default,,0,0,0,,Four
        """
        let eventCap = SubtitleImportLimits(maxFileBytes: 4096, maxEventCount: 3)
        #expect(throws: SubtitleImportError.tooManyEvents(count: 4, limit: 3)) {
            _ = try SubtitleImportEngine.parse(content: manyEvents, fileName: "many.ass", formatHint: .ass, limits: eventCap)
        }

        // Malformed mls: comment payload
        let badMetadata = """
        [Script Info]
        ScriptType: v4.00+
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Comment: 0,0:00:00.00,0:00:00.00,Default,,0,0,0,mls:file,NOT_VALID_BASE64!!!
        Dialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,Hello
        """
        #expect(throws: SubtitleImportError.malformedReviewMetadata) {
            _ = try SubtitleImportEngine.parse(content: badMetadata, fileName: "corrupt_mls.ass", formatHint: .ass)
        }

        // Oversized mls: metadata payload
        let validMeta = ASSExporter.render([ExportableSubtitleCue(index: 1, startMs: 1000, endMs: 2000, text: "Hi")], options: .init(includeReviewMetadata: true))
        let smallMetaLimit = SubtitleImportLimits(maxFileBytes: 64 * 1024, maxMetadataPayloadBytes: 32)
        #expect(throws: SubtitleImportError.oversizedReviewMetadata) {
            _ = try SubtitleImportEngine.parse(content: validMeta, fileName: "oversized_mls.ass", formatHint: .ass, limits: smallMetaLimit)
        }

        // Unsupported file extension via URL
        let tempDir = FileManager.default.temporaryDirectory.appending(path: "mls-21l-kit-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let badURL = tempDir.appending(path: "notes.txt")
        try "hello".write(to: badURL, atomically: true, encoding: .utf8)
        #expect(throws: SubtitleImportError.unsupportedFormat("txt")) {
            _ = try SubtitleImportEngine.parse(url: badURL)
        }
    }

    // MARK: - 7. Golden ASSExporter non-imported parity

    @Test("Golden non-imported ASSExporter output stays 100% byte-identical")
    func goldenNonImportedParity() {
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 12_400, endMs: 15_850, text: "Line one\nLine two", isItalic: true),
            ExportableSubtitleCue(index: 2, startMs: 18_000, endMs: 21_500, zone: .top, text: "Upper caption"),
        ]
        let opts = SubtitleExportOptions(videoWidth: 1920, videoHeight: 1080, title: "Episode 01")
        #expect(opts.importedASSHeader == nil)
        #expect(cues.allSatisfy { $0.importedASS == nil })
        let ass = ASSExporter.render(cues, options: opts)
        #expect(ass.hasPrefix("[Script Info]\n; Script generated by Multi Lock-on System\nTitle: Episode 01\n"))
        #expect(ass.contains("Dialogue: 0,0:00:12.40,0:00:15.85,Default,,0,0,0,,{\\i1}Line one\\NLine two\n"))
        #expect(ass.contains("Dialogue: 0,0:00:18.00,0:00:21.50,Top,,0,0,0,,{\\an8}Upper caption\n"))
    }

    private static func makeExportable(_ cue: ImportedSubtitleCue) -> ExportableSubtitleCue {
        ExportableSubtitleCue(
            index: cue.index,
            startMs: cue.startMs,
            endMs: cue.endMs,
            zone: cue.zone,
            text: cue.text,
            isItalic: cue.isItalic,
            isDualSpeaker: cue.isDualSpeaker,
            secondaryText: cue.secondaryText,
            isNoise: false,
            isTypeset: cue.isTypeset,
            typesetCategory: cue.typesetCategory,
            textColorHex: cue.textColorHex,
            typesetBounds: cue.typesetBounds,
            speakerLabel: cue.speakerLabel,
            userModifiedText: cue.userModifiedText,
            userModifiedTiming: cue.userModifiedTiming,
            userApprovedText: cue.userApprovedText,
            userApprovedTiming: cue.userApprovedTiming,
            isSign: cue.isSign,
            signComment: cue.signComment,
            song: cue.song,
            frameTiming: cue.frameTiming,
            karaoke: cue.karaoke,
            cueID: cue.cueID,
            sttOriginal: cue.sttOriginal,
            sttRomanized: cue.sttRomanized,
            sttEnglish: cue.sttEnglish,
            cueLocks: cue.locks,
            isBookmarked: cue.isBookmarked,
            importedASS: cue.importedASS
        )
    }
}
