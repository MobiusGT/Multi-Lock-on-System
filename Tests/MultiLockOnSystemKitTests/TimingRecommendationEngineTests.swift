import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Timing Recommendation & Auto-Timing Engine")
struct TimingRecommendationEngineTests {
    @Test("Scores clean speech-aligned track higher than overlapping/flash track")
    func scoresCleanTrackHigher() throws {
        let speech = [
            SpeechInterval(startMs: 1_000, endMs: 3_000, text: "Line one"),
            SpeechInterval(startMs: 4_000, endMs: 6_200, text: "Line two"),
            SpeechInterval(startMs: 7_500, endMs: 9_800, text: "Line three"),
        ]
        let cuts = [1_000, 4_000, 7_500]

        let cleanTrack = SubCompareTrack(
            slotIndex: 0,
            label: "Blu-ray",
            cues: [
                SubCompareCue(index: 1, startMs: 1_000, endMs: 3_050, text: "Target locked on."),
                SubCompareCue(index: 2, startMs: 4_000, endMs: 6_250, text: "Fire when ready."),
                SubCompareCue(index: 3, startMs: 7_500, endMs: 9_850, text: "Direct hit confirmed."),
            ]
        )

        let sloppyTrack = SubCompareTrack(
            slotIndex: 1,
            label: "Sloppy Rip",
            cues: [
                SubCompareCue(index: 1, startMs: 1_140, endMs: 4_250, text: "Target locked on."), // bleeds cut + overlaps next
                SubCompareCue(index: 2, startMs: 3_880, endMs: 4_250, text: "Fire when ready."),  // flash cue 370 ms + overlaps
                SubCompareCue(index: 3, startMs: 8_150, endMs: 8_550, text: "Direct hit confirmed."), // flash 400 ms + late
            ]
        )

        let result = TimingRecommendationEngine.scoreTracks(
            [cleanTrack, sloppyTrack],
            speechIntervals: speech,
            sceneCutMs: cuts
        )
        #expect(result.recommendedSlotIndex == 0)
        #expect(result.scores.count == 2)
        let blurayScore = try #require(result.scores.first { $0.slotIndex == 0 })
        let sloppyScore = try #require(result.scores.first { $0.slotIndex == 1 })
        #expect(blurayScore.totalScore > sloppyScore.totalScore + 25)
        #expect(blurayScore.overlapCount == 0)
        #expect(blurayScore.flashCueCount == 0)
        #expect(sloppyScore.overlapCount >= 1)
        #expect(sloppyScore.flashCueCount >= 2)
        #expect(sloppyScore.shotBleedCount >= 1)
    }

    @Test("Best-per-line mode selects the best timed track cell on each individual row")
    func bestPerLineSelectsStrongerCellPerRow() {
        let speech = [
            SpeechInterval(startMs: 1_000, endMs: 3_000),
            SpeechInterval(startMs: 5_000, endMs: 7_000),
        ]
        // Track 0 is great on row 1, terrible on row 2; Track 1 is terrible on row 1, great on row 2
        let t0 = SubCompareTrack(
            slotIndex: 0,
            label: "Track A",
            cues: [
                SubCompareCue(index: 1, startMs: 1_000, endMs: 3_000, text: "First line."),
                SubCompareCue(index: 2, startMs: 5_900, endMs: 6_250, text: "Second line."), // flash + late
            ]
        )
        let t1 = SubCompareTrack(
            slotIndex: 1,
            label: "Track B",
            cues: [
                SubCompareCue(index: 1, startMs: 1_850, endMs: 2_200, text: "First line."), // flash + late
                SubCompareCue(index: 2, startMs: 5_000, endMs: 7_000, text: "Second line."),
            ]
        )

        let (norm, aligned) = SubCompareAligner.align(tracks: [t0, t1], anchorSlotIndex: 0, mode: .autoHybrid, autoEstimateOffsets: false)
        let timed = TimingRecommendationEngine.applyTimingMode(
            .bestPerLine,
            rows: aligned,
            tracks: norm,
            recommendedSlot: 0,
            speechIntervals: speech
        )
        #expect(timed.count == 2)
        #expect(timed[0].timingSource == .track(0))
        #expect(timed[0].masterStartMs == 1_000)
        #expect(timed[1].timingSource == .track(1))
        #expect(timed[1].masterStartMs == 5_000)
    }

    @Test("Auto-Timing refines cues with -80ms/+200ms speech padding, snaps ±150ms to scene cuts, and prevents overlaps")
    func autoTimingRefinesSpeechSnapsCutsAndPreventsOverlaps() {
        let speech = [
            SpeechInterval(startMs: 1_000, endMs: 2_800),
            SpeechInterval(startMs: 2_900, endMs: 4_800),
        ]
        // Cut at 950 ms is within ±150 ms of (1000 - 80 = 920 ms) -> snaps start to 950 ms!
        // Cut at 5_080 ms is within ±150 ms of (4800 + 200 = 5000 ms) -> snaps end to 5_080 ms!
        let cuts = [950, 5_080]

        let track = SubCompareTrack(
            slotIndex: 0,
            label: "Rough",
            cues: [
                SubCompareCue(index: 1, startMs: 1_120, endMs: 2_750, text: "Watch out!"),
                SubCompareCue(index: 2, startMs: 2_980, endMs: 4_700, text: "Incoming missiles!"),
            ]
        )

        let (norm, aligned) = SubCompareAligner.align(tracks: [track], anchorSlotIndex: 0, mode: .autoHybrid, autoEstimateOffsets: false)
        let autoTimed = TimingRecommendationEngine.applyTimingMode(
            .autoTiming,
            rows: aligned,
            tracks: norm,
            recommendedSlot: 0,
            speechIntervals: speech,
            sceneCutMs: cuts
        )
        #expect(autoTimed.count == 2)
        #expect(autoTimed[0].timingSource == .autoTimed)
        #expect(autoTimed[1].timingSource == .autoTimed)
        // Row 0 start snapped cleanly to scene cut at 950 ms
        #expect(autoTimed[0].masterStartMs == 950)
        // Row 1 end snapped cleanly to scene cut at 5_080 ms
        #expect(autoTimed[1].masterEndMs == 5_080)
        // Zero overlap between adjacent dialogue rows (row 0 end <= row 1 start)
        #expect(autoTimed[0].masterEndMs <= autoTimed[1].masterStartMs)
    }

    @Test("Per-line timing override & nudge preserve manual overrides across global timing mode changes")
    func perLineTimingOverrideAndNudgeWorkCleanly() {
        let t0 = SubCompareTrack(
            slotIndex: 0,
            label: "T1",
            cues: [SubCompareCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Hello.")]
        )
        let t1 = SubCompareTrack(
            slotIndex: 1,
            label: "T2",
            cues: [SubCompareCue(index: 1, startMs: 1_200, endMs: 3_300, text: "Hello.")]
        )
        let (norm, aligned) = SubCompareAligner.align(tracks: [t0, t1], anchorSlotIndex: 0, mode: .autoHybrid, autoEstimateOffsets: false)
        var row = aligned[0]

        // Override to T2
        row = TimingRecommendationEngine.applyRowTimingOverride(row: row, source: .track(1))
        #expect(row.timingSource == .track(1))
        #expect(row.masterStartMs == 1_200)
        #expect(row.masterEndMs == 3_300)

        // Nudge start by -50 ms -> becomes .manual
        row = TimingRecommendationEngine.nudgeRowTiming(row: row, deltaStartMs: -50, deltaEndMs: 0)
        #expect(row.timingSource == .manual)
        #expect(row.masterStartMs == 1_150)
        #expect(row.masterEndMs == 3_300)

        // Global timing mode update preserves manual row override
        let preserved = TimingRecommendationEngine.applyTimingMode(
            .recommendedTrack,
            pinnedSlot: 0,
            rows: [row],
            tracks: norm,
            recommendedSlot: 0,
            preserveManualOverrides: true
        )
        #expect(preserved[0].timingSource == .manual)
        #expect(preserved[0].masterStartMs == 1_150)
    }

    @Test("SceneCutDetector parses FFmpeg showinfo pts_time and deduplicates closely spaced cuts")
    func sceneCutDetectorParsesShowinfo() {
        let stderr = """
        [Parsed_showinfo_1 @ 0x60000012] n:   0 pts:  12012 pts_time:0.5005  duration:1001
        [Parsed_showinfo_1 @ 0x60000012] n:   1 pts:  13013 pts_time:0.5422  duration:1001
        [Parsed_showinfo_1 @ 0x60000012] n:   2 pts: 300300 pts_time:12.5125 duration:1001
        [Parsed_showinfo_1 @ 0x60000012] n:   3 pts: 720720 pts_time:30.03   duration:1001
        """
        let cuts = SceneCutDetector.parseShowinfoOutput(stderr)
        #expect(cuts == [500, 12_513, 30_030])

        // Detection samples every cut at 0.20 and prints lavfi.scene_score; majors are classified later
        // against FansubAutoTimingEngine.majorSceneCutScoreThreshold (0.30).
        let args = SceneCutDetector.ffmpegArguments(videoURL: URL(fileURLWithPath: "/tmp/ep01.mkv"))
        #expect(args.contains("-vf"))
        #expect(args.contains("select='gte(scene,0.20)',showinfo,metadata=mode=print:key=lavfi.scene_score"))
        #expect(args.contains("-protocol_whitelist"))
        let strict = SceneCutDetector.ffmpegArguments(videoURL: URL(fileURLWithPath: "/tmp/ep01.mkv"), threshold: 0.30)
        #expect(strict.contains("select='gte(scene,0.30)',showinfo,metadata=mode=print:key=lavfi.scene_score"))
    }
}
