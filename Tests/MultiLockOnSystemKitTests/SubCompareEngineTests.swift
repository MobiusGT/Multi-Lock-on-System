import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("S-032 Multi-Track Subtitle Parser & 4-Track Hybrid Aligner")
struct SubCompareEngineTests {
    @Test("SubtitleFileParser parses SRT, ASS (preserving \\an8 and italics), and WebVTT cleanly")
    func parsesAllSubtitleFormats() {
        let srt = """
        1
        00:00:01,500 --> 00:00:04,200
        <i>Hold position until signal.</i>

        2
        00:00:05,000 --> 00:00:07,800
        {\\an8}SECTOR SEVEN
        """
        let srtCues = SubtitleFileParser.parse(content: srt, formatHint: "srt")
        #expect(srtCues.count == 2)
        #expect(srtCues[0].startMs == 1_500 && srtCues[0].endMs == 4_200)
        #expect(srtCues[0].text == "Hold position until signal.")
        #expect(srtCues[0].isItalic == true)
        #expect(srtCues[1].isTopZone == true)
        #expect(srtCues[1].text == "SECTOR SEVEN")

        let ass = """
        [Script Info]
        ScriptType: v4.00+

        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,64,64,36,1
        Style: TopSign,Arial,42,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,8,64,64,36,1

        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Comment: 0,0:00:00.00,0:00:01.00,Default,,0,0,0,,Ignored comment
        Dialogue: 0,0:00:02.10,0:00:04.85,Default,,0,0,0,,{\\i1}Target locked.\\NReady to fire.
        Dialogue: 1,0:00:06.00,0:00:08.00,TopSign,,0,0,0,,{\\pos(960,120)}ORBITAL ELEVATOR
        Dialogue: 0,0:00:09.00,0:00:10.00,Default,,0,0,0,,{\\p1}m 0 0 l 100 0 100 100{\\p0}
        """
        let assCues = SubtitleFileParser.parse(content: ass, formatHint: "ass")
        // Comment skipped; the vector drawing stays as a placeholder row so Sub Compare can align and coalesce it.
        #expect(assCues.count == 3)
        #expect(assCues[0].startMs == 2_100 && assCues[0].endMs == 4_850)
        #expect(assCues[0].isItalic == true)
        #expect(assCues[0].text == "Target locked.\nReady to fire.")
        #expect(assCues[1].isTopZone == true)
        #expect(assCues[1].text == "ORBITAL ELEVATOR")
        #expect(assCues[2].startMs == 9_000 && assCues[2].text == "[Vector Drawing]")

        let vtt = """
        WEBVTT

        NOTE Ignore this note block

        00:01.250 --> 00:03.750 line:10%
        <v Lockon><i>All vectors locked.</i></v>
        """
        let vttCues = SubtitleFileParser.parse(content: vtt, formatHint: "vtt")
        #expect(vttCues.count == 1)
        #expect(vttCues[0].startMs == 1_250 && vttCues[0].endMs == 3_750)
        #expect(vttCues[0].isItalic == true)
        #expect(vttCues[0].isTopZone == true)
        #expect(vttCues[0].text == "All vectors locked.")
    }

    @Test("Auto-offset estimator detects constant ±ms shift and PAL/NTSC FPS drift accurately")
    func estimatesConstantOffsetAndFPSRatio() {
        let anchor = (0..<10).map { i in
            SubCompareCue(
                index: i + 1,
                startMs: 10_000 + i * 5_000,
                endMs: 12_500 + i * 5_000,
                text: "Dialogue line number \(i + 1) targeting vector alpha."
            )
        }
        // Track B shifted +3500 ms later -> estimated offset should be ~-3500 ms to match Anchor!
        let shiftedLater = anchor.map { cue in
            SubCompareCue(index: cue.index, startMs: cue.startMs + 3_500, endMs: cue.endMs + 3_500, text: cue.text)
        }
        let estShift = SubCompareOffsetEstimator.estimate(anchor: anchor, target: shiftedLater)
        #expect(abs(estShift.offsetMs - (-3_500)) <= 50)
        #expect(abs(estShift.fpsScaleFactor - 1.0) < 0.001)

        // Track C PAL speedup (25 fps vs 23.976 fps -> timestamps compressed by 0.95904, needs *1.04271 scale)
        let palRatio = (24000.0 / 1001.0) / 25.0
        let palSpeedup = (0..<12).map { i in
            let s = 30_000 + i * 40_000
            return SubCompareCue(
                index: i + 1,
                startMs: Int((Double(s) * palRatio).rounded()),
                endMs: Int((Double(s + 2_500) * palRatio).rounded()),
                text: "Mission telemetry sequence \(i + 1) confirmed online."
            )
        }
        let anchorLong = (0..<12).map { i in
            let s = 30_000 + i * 40_000
            return SubCompareCue(
                index: i + 1,
                startMs: s,
                endMs: s + 2_500,
                text: "Mission telemetry sequence \(i + 1) confirmed online."
            )
        }
        let estPAL = SubCompareOffsetEstimator.estimate(anchor: anchorLong, target: palSpeedup)
        #expect(estPAL.fpsScaleFactor > 1.03 && estPAL.fpsScaleFactor < 1.05)
    }

    @Test("4-track hybrid aligner handles 1-to-2 split lines, missing cues, and all 3 alignment modes")
    func hybridAlignmentAndSplitLines() {
        let t1 = SubCompareTrack(
            slotIndex: 0,
            label: "Blu-ray",
            cues: [
                SubCompareCue(index: 1, startMs: 1_000, endMs: 4_000, text: "Target locked. Commencing armed intervention now."),
                SubCompareCue(index: 2, startMs: 5_000, endMs: 7_500, text: "All GN condensers are at full output."),
                SubCompareCue(index: 3, startMs: 9_000, endMs: 11_000, text: "Hold position until signal."),
            ]
        )
        // Track 2 splits cue 1 into two separate cues (1-to-2), has a minor diff on cue 2, and misses cue 3!
        let t2 = SubCompareTrack(
            slotIndex: 1,
            label: "Fansub A",
            cues: [
                SubCompareCue(index: 1, startMs: 1_000, endMs: 2_300, text: "Target locked."),
                SubCompareCue(index: 2, startMs: 2_350, endMs: 4_000, text: "Commencing armed intervention now."),
                SubCompareCue(index: 3, startMs: 5_050, endMs: 7_450, text: "All GN condensers at full output."),
            ]
        )
        // Track 3 matches identical text on cue 1 & 3, major paraphrase on cue 2
        let t3 = SubCompareTrack(
            slotIndex: 2,
            label: "Streaming",
            cues: [
                SubCompareCue(index: 1, startMs: 1_020, endMs: 3_980, text: "Target locked. Commencing armed intervention now."),
                SubCompareCue(index: 2, startMs: 5_000, endMs: 7_500, text: "Our particle storage tanks reached maximum capacity!"),
                SubCompareCue(index: 3, startMs: 9_050, endMs: 11_000, text: "Hold position until signal."),
            ]
        )

        let (_, rows) = SubCompareAligner.align(tracks: [t1, t2, t3], anchorSlotIndex: 0, mode: .autoHybrid)
        #expect(rows.count == 3)

        // Row 1 grouped Track 2's 2 split cues into one cell matching Anchor's single sentence!
        #expect(rows[0].cells[0]?.cueIndices == [1])
        #expect(rows[0].cells[1]?.cueIndices == [1, 2])
        #expect(rows[0].cells[2]?.cueIndices == [1])
        #expect(rows[0].status == .identical)

        // Row 2 has Track 3's major paraphrase aligned via time overlap -> majorDiff + non-empty diff spans
        #expect(rows[1].cells.count == 3)
        #expect(rows[1].status == .majorDiff)
        #expect(rows[1].cells[2]?.diffSpans.contains(where: { $0.kind != .equal }) == true)

        // Row 3 is missing in Track 2 -> missingInTrack
        #expect(rows[2].cells[1] == nil)
        #expect(rows[2].status == .missingInTrack)

        // Dialogue-Only mode aligns identical lines even across a 120-second commercial recap offset!
        let commercialShifted = SubCompareTrack(
            slotIndex: 1,
            label: "Broadcast",
            cues: [
                SubCompareCue(index: 1, startMs: 125_000, endMs: 128_000, text: "All GN condensers are at full output."),
                SubCompareCue(index: 2, startMs: 132_000, endMs: 134_000, text: "Hold position until signal."),
            ]
        )
        let (_, dlgRows) = SubCompareAligner.align(
            tracks: [t1, commercialShifted],
            anchorSlotIndex: 0,
            mode: .dialogueOnly,
            autoEstimateOffsets: false
        )
        let matchedRow2 = dlgRows.first(where: { $0.cells[0]?.cueIndices == [2] })
        #expect(matchedRow2?.cells[1]?.text == "All GN condensers are at full output.")
    }

    @Test("Trailing missing cue in a secondary track stays Missing in Track instead of falsely merging 2-to-1")
    func trailingMissingCueNotFalselyMerged() {
        let t0 = SubCompareTrack(
            slotIndex: 0,
            label: "Blu-ray",
            cues: [
                SubCompareCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Lockon Stratos, sniping the targets!"),
                SubCompareCue(index: 2, startMs: 4_000, endMs: 6_200, text: "Ptolemaios is entering the combat zone."),
                SubCompareCue(index: 3, startMs: 7_500, endMs: 9_800, text: "All GN Drives are at full output."),
            ]
        )
        let t1 = SubCompareTrack(
            slotIndex: 1,
            label: "Streaming",
            cues: [
                SubCompareCue(index: 1, startMs: 1_200, endMs: 2_950, text: "Lockon Stratos, sniping the targets!"),
                SubCompareCue(index: 2, startMs: 4_300, endMs: 5_900, text: "Ptolemaios entering combat sector."),
            ]
        )
        let (_, rows) = SubCompareAligner.align(tracks: [t0, t1], anchorSlotIndex: 0, mode: .autoHybrid, autoEstimateOffsets: true)
        #expect(rows.count == 3)
        #expect(rows[2].status == .missingInTrack)
        #expect(rows[2].cells[1] == nil)
    }

    // MARK: 12-13 Stage 2.5 honorific span parity

    // swiftlint:disable:next force_try
    private static let span = try! JSONDecoder().decode(WorkerHonorificSpan.self, from: Data("""
        {"start":6,"end":14,"name":"Rin","suffix":"chan","canonicalSuffix":"chan","tier":"standard",
         "action":"strip","source":"lexicon","glossaryName":false}
        """.utf8))

    @Test("SubCompareRow decodes older sessions without honorific fields and round-trips new ones")
    func rowHonorificFieldsAreBackwardCompatible() throws {
        var row = SubCompareRow(rowIndex: 1, cells: [:], status: .identical, masterText: "Thanks, Rin.",
                                masterStartMs: 1_000, masterEndMs: 2_000)
        var legacy = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(row)) as? [String: Any])
        #expect(legacy["honorificSpans"] == nil)
        legacy.removeValue(forKey: "englishWithHonorifics")
        let decodedLegacy = try JSONDecoder().decode(SubCompareRow.self, from: JSONSerialization.data(withJSONObject: legacy))
        #expect(decodedLegacy.englishWithHonorifics == nil)
        #expect(decodedLegacy.honorificSpans == nil)
        #expect(decodedLegacy.honorificsSourceText == nil)
        #expect(decodedLegacy.applicableHonorificEvidence == nil)

        row.englishWithHonorifics = "Thanks, Rin-chan."
        row.honorificSpans = [Self.span]
        row.honorificsSourceText = "Thanks, Rin."
        let decoded = try JSONDecoder().decode(SubCompareRow.self, from: JSONEncoder().encode(row))
        #expect(decoded == row)
        #expect(decoded.applicableHonorificEvidence?.englishWithHonorifics == "Thanks, Rin-chan.")

        // An edit to Master text falls back to visible-text detection.
        var edited = decoded
        edited.masterText = "Thank you, Rin."
        #expect(edited.applicableHonorificEvidence == nil)
    }

    @Test("Job-track and enriched-reference evidence attach to rows; unambiguous sources only")
    func honorificEvidenceAttaches() throws {
        let jobTrackID = UUID()
        var jobCue = SubCompareCue(index: 1, startMs: 1_000, endMs: 2_000, text: "Thanks, Rin.")
        jobCue.reference = CachedEnrichedSTTSegment(
            startMs: 1_000, endMs: 2_000, language: "jpn", text: "ありがとう、凛ちゃん", englishTranslation: "Thanks, Rin.",
            englishWithHonorifics: "Thanks, Rin-chan.", honorificSpans: [Self.span]
        )
        let jobTrack = SubCompareTrack(id: jobTrackID, slotIndex: 0, label: "OCR", sourceJobUID: UUID(), cues: [jobCue])
        let fileTrack = SubCompareTrack(slotIndex: 1, label: "Fansub", cues: [
            SubCompareCue(index: 1, startMs: 1_000, endMs: 2_000, text: "Thank you, Rin."),
        ])
        let row = SubCompareRow(
            rowIndex: 1,
            cells: [
                0: SubCompareTrackCell(trackID: jobTrackID, slotIndex: 0, cueIndices: [1], startMs: 1_000, endMs: 2_000, text: "Thanks, Rin."),
                1: SubCompareTrackCell(trackID: fileTrack.id, slotIndex: 1, cueIndices: [1], startMs: 1_000, endMs: 2_000, text: "Thank you, Rin."),
            ],
            status: .minorDiff, selectedTrackSlot: 0, masterText: "Thanks, Rin.", masterStartMs: 1_000, masterEndMs: 2_000
        )
        let attached = try #require(SubCompareHonorificEvidence.attach(to: [row], tracks: [jobTrack, fileTrack], referenceCues: []).first)
        #expect(attached.honorificSpans == [Self.span])
        #expect(attached.honorificsSourceText == "Thanks, Rin.")
        #expect(attached.applicableHonorificEvidence != nil)

        // Picking the file track's wording keeps the evidence but it no longer applies.
        var picked = attached
        picked.masterText = "Thank you, Rin."
        #expect(picked.applicableHonorificEvidence == nil)

        // A paired enriched reference whose English is the row's AI EN layer also counts.
        var reference = SubCompareCue(index: 1, startMs: 1_000, endMs: 2_000, text: "ありがとう、凛ちゃん")
        reference.reference = jobCue.reference
        var plain = SubCompareRow(rowIndex: 1, cells: [:], status: .identical, masterText: "Thanks, Rin.",
                                  masterStartMs: 1_000, masterEndMs: 2_000, aiTranslation: "Thanks, Rin.")
        plain = try #require(SubCompareHonorificEvidence.attach(to: [plain], tracks: [fileTrack], referenceCues: [reference]).first)
        #expect(plain.englishWithHonorifics == "Thanks, Rin-chan.")

        // Without any source, stale evidence is cleared.
        let cleared = try #require(SubCompareHonorificEvidence.attach(to: [attached], tracks: [fileTrack], referenceCues: []).first)
        #expect(cleared.honorificSpans == nil)
    }
}
