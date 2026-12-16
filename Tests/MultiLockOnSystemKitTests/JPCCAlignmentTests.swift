import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("12-6a Two-Tier JP CC ↔ English Pairing")
struct JPCCAlignmentTests {
    private static let japanese = [
        "おはようございます、先輩", "今日はいい天気ですね", "行くぞ、みんな！", "そんなこと言わないで",
        "早く逃げろ！", "ここはどこだ？", "信じてくれ", "約束したじゃないか", "まだ終わってない",
        "ありがとう、本当に", "絶対に負けない", "また明日会おう", "時間がないんだ", "それでも僕は行く",
    ]
    private static let english = [
        "Good morning, senpai.", "Nice weather today, huh?", "Let's go, everyone!", "Don't say that.",
        "Run, hurry!", "Where is this?", "Believe me.", "Didn't we promise?", "It's not over yet.",
        "Thank you, really.", "I won't lose.", "See you tomorrow.", "We're out of time.", "Even so, I'm going.",
    ]
    /// Irregular video-timeline spans: eight lines before a long gap, six after.
    private static let videoSpans: [(Int, Int)] = [
        (10_000, 12_400), (13_100, 16_000), (17_900, 19_300), (21_000, 24_700), (25_200, 26_400),
        (29_800, 32_100), (33_000, 35_900), (38_400, 40_000),
        (120_000, 122_900), (124_300, 125_600), (128_100, 131_500), (132_000, 134_200), (137_700, 139_000), (141_500, 144_800),
    ]

    private static func rows() -> [SubCompareRow] {
        videoSpans.enumerated().map { index, span in
            SubCompareRow(rowIndex: index + 1, cells: [:], status: .identical, masterText: english[index],
                          masterStartMs: span.0, masterEndMs: span.1)
        }
    }

    /// CC on a broadcast timeline: part A runs 1.85 s early; part B also loses a 90 s commercial block.
    private static func broadcastCues(extra: [SubCompareCue] = []) -> [SubCompareCue] {
        let dialogue = videoSpans.enumerated().map { index, span in
            let shift = index < 8 ? -1_850 : -1_850 + 90_000
            return SubCompareCue(index: index + 1, startMs: span.0 + shift, endMs: span.1 + shift, text: japanese[index])
        }
        return dialogue + extra
    }

    private static func expectOneToOne(_ pairing: JPCCPairing, rows: [SubCompareRow], cues: [SubCompareCue]) {
        for (index, row) in rows.enumerated() {
            #expect(pairing.rowCueIDs[row.id] == [cues[index].id], "row \(index + 1) paired with the wrong cue")
        }
    }

    // MARK: Tier A

    @Test("Tier A inherits Stage 1.5 timestamps across a mid-episode commercial cut")
    func asrAnchorSurvivesCommercialCut() {
        let rows = Self.rows()
        let cues = Self.broadcastCues()
        // Video-locked transcript with ASR-style wording drift and no punctuation.
        var asr = Self.videoSpans.enumerated().map { index, span in
            CachedSTTSegment(startMs: span.0 + 80, endMs: span.1 - 60, language: "jpn",
                             text: Self.japanese[index].filter { !"、！？".contains($0) } + (index == 3 ? "よ" : ""))
        }
        // ASR splits line 2 into two segments; the CC cue spans both (1:2).
        let line2 = Self.videoSpans[1]
        asr.replaceSubrange(1...1, with: [
            CachedSTTSegment(startMs: line2.0 + 80, endMs: line2.0 + 1_400, language: "jpn", text: "今日はいい"),
            CachedSTTSegment(startMs: line2.0 + 1_500, endMs: line2.1 - 60, language: "jpn", text: "天気ですね"),
        ])
        let pairing = JPCCAligner.align(rows: rows, cues: cues, asrSegments: asr)
        #expect(pairing.report.method == .asrAnchored)
        #expect(pairing.report.segmentCount == 2)
        #expect(pairing.report.matchedPercent == 100)
        #expect(pairing.report.unpairedCount == 0)
        Self.expectOneToOne(pairing, rows: rows, cues: cues)
        // Matched cues take the transcript span exactly.
        let retimed = Dictionary(uniqueKeysWithValues: pairing.retimedCues.map { ($0.id, $0) })
        #expect(retimed[cues[9].id]?.startMs == Self.videoSpans[9].0 + 80)
        #expect(retimed[cues[9].id]?.endMs == Self.videoSpans[9].1 - 60)
        #expect(retimed[cues[1].id]?.startMs == line2.0 + 80)
        #expect(retimed[cues[1].id]?.endMs == line2.1 - 60)
    }

    @Test("Tier A falls back to Tier B when the transcript belongs to another video")
    func unrelatedTranscriptFallsBack() {
        let rows = Self.rows()
        let cues = Self.broadcastCues()
        let asr = (0..<10).map { CachedSTTSegment(startMs: $0 * 4_000, endMs: $0 * 4_000 + 3_000, language: "jpn", text: "ぜんぜんちがうないようです") }
        let pairing = JPCCAligner.align(rows: rows, cues: cues, asrSegments: asr)
        #expect(pairing.report.method == .offsetDP)
        Self.expectOneToOne(pairing, rows: rows, cues: cues)
    }

    // MARK: 12-13 Shifted timing scorer

    @Test("Timing scores use JP CC intervals shifted onto the video timeline, not raw CC timestamps")
    func shiftedIntervalsFeedTimingScores() throws {
        let rows = Self.rows()
        let cues = Self.broadcastCues()
        let pairing = JPCCAligner.align(rows: rows, cues: cues)
        let shifted = JPCCAligner.speechIntervals(for: pairing)
        let raw = SpeechInterval.fromCues(cues)
        #expect(shifted.count == Self.videoSpans.count)
        #expect(shifted == JPCCAligner.speechIntervals(retimedCues: pairing.retimedCues))
        // After the eyecatch/commercial cut the raw CC is 88 s off; shifted lines sit on the video.
        for (interval, span) in zip(shifted, Self.videoSpans) {
            #expect(abs(interval.startMs - span.0) <= 100, "shifted CC should start near \(span.0)")
        }
        #expect(abs(raw[10].startMs - Self.videoSpans[10].0) > 80_000)

        let track = SubCompareTrack(
            slotIndex: 0, label: "Video-timed English",
            cues: Self.videoSpans.enumerated().map { index, span in
                SubCompareCue(index: index + 1, startMs: span.0, endMs: span.1, text: Self.english[index])
            }
        )
        let shiftedScore = try #require(TimingRecommendationEngine.scoreTracks([track], speechIntervals: shifted).scores.first)
        let rawScore = try #require(TimingRecommendationEngine.scoreTracks([track], speechIntervals: raw).scores.first)
        #expect(shiftedScore.hasSpeechReference)
        #expect(shiftedScore.speechAlignmentScore > rawScore.speechAlignmentScore)

        // SDH and ♪-only cues never become speech intervals.
        let extra = [
            SubCompareCue(index: 90, startMs: 50_000, endMs: 52_000, text: "（ドアの音）"),
            SubCompareCue(index: 91, startMs: 60_000, endMs: 62_000, text: "♪～"),
        ]
        let withSDH = JPCCAligner.align(rows: rows, cues: Self.broadcastCues(extra: extra))
        #expect(JPCCAligner.speechIntervals(for: withSDH).count == Self.videoSpans.count)
    }

    // MARK: Tier B

    @Test("Tier B recovers the global shift and re-solves after a commercial gap")
    func globalAndPiecewiseOffset() {
        let rows = Self.rows()
        let cues = Self.broadcastCues()
        let pairing = JPCCAligner.align(rows: rows, cues: cues)
        #expect(pairing.report.method == .offsetDP)
        #expect(abs(pairing.report.estimatedOffsetMs - 1_850) <= 50)
        #expect(pairing.report.segmentCount == 2)
        #expect(pairing.report.matchedPercent == 100)
        #expect(pairing.report.pillTitle.hasPrefix("Offset +1.8"))
        Self.expectOneToOne(pairing, rows: rows, cues: cues)
    }

    @Test("Tier B splits at an English-only gap when the CC has no matching silence")
    func englishSideGapSplit() {
        let rows = Self.rows()
        // The CC keeps the eyecatch short (3 s), so only the English side has a 15 s+ gap.
        let cues = Self.videoSpans.enumerated().map { index, span in
            let shift = index < 8 ? 600 : 600 - 75_000
            return SubCompareCue(index: index + 1, startMs: span.0 + shift, endMs: span.1 + shift, text: Self.japanese[index])
        }
        let pairing = JPCCAligner.align(rows: rows, cues: cues)
        #expect(pairing.report.segmentCount == 2)
        Self.expectOneToOne(pairing, rows: rows, cues: cues)
    }

    @Test("Bracketed SDH and ♪-only cues stay Unpaired without stealing adjacent dialogue")
    func sdhStaysUnpaired() {
        let rows = Self.rows()
        // A sigh between rows 1 and 2 that overlaps row 2's start once shifted, plus music and a drawing.
        let sigh = SubCompareCue(index: 90, startMs: 12_300 - 1_850, endMs: 13_600 - 1_850, text: "（ため息）")
        let music = SubCompareCue(index: 91, startMs: 26_500 - 1_850, endMs: 29_500 - 1_850, text: "♪～")
        let sign = SubCompareCue(index: 92, startMs: 33_000 - 1_850, endMs: 35_000 - 1_850, text: "看板", styleName: "Sign")
        let cues = Self.broadcastCues(extra: [sigh, music, sign])
        #expect(JPCCAligner.isNonDialogue(sigh))
        #expect(JPCCAligner.isNonDialogue(music))
        #expect(JPCCAligner.isNonDialogue(sign))
        #expect(!JPCCAligner.isNonDialogue(SubCompareCue(index: 1, startMs: 0, endMs: 1, text: "（太郎）そうだね")))

        let pairing = JPCCAligner.align(rows: rows, cues: cues)
        Self.expectOneToOne(pairing, rows: rows, cues: Array(cues.prefix(rows.count)))
        #expect(Set(pairing.unpairedCueIDs) == [sigh.id, music.id, sign.id])
        #expect(pairing.report.unpairedCount == 3)
        #expect(pairing.report.nonDialogueCueCount == 3)
        #expect(pairing.report.matchedPercent == 100)
        // Unpaired cues keep their original text for display.
        #expect(pairing.unpairedCues.map(\.text).contains("（ため息）"))

        let applied = JPCCAligner.apply(pairing, to: rows)
        #expect(applied[1].originalCC == Self.japanese[1])
        #expect(!applied.contains { $0.originalCC.contains("ため息") })
    }

    @Test("1:2 and 2:1 splits pair without cascading drift into later rows")
    func splitAndMergedLines() {
        let lines: [(String, Int, Int)] = [
            ("Where are you going?", 1_000, 3_000),
            ("I told you already, I'm going to the station to meet her before the last train.", 3_500, 7_500),
            ("Wait.", 8_000, 9_500),
            ("Take me with you.", 9_600, 11_000),
            ("Fine.", 12_000, 14_000),
            ("Hurry up then.", 14_500, 16_000),
        ]
        let rows = lines.enumerated().map { index, line in
            SubCompareRow(rowIndex: index + 1, cells: [:], status: .identical, masterText: line.0,
                          masterStartMs: line.1, masterEndMs: line.2)
        }
        let cues = [
            SubCompareCue(index: 1, startMs: 1_000, endMs: 3_000, text: "どこに行くの？"),
            SubCompareCue(index: 2, startMs: 3_500, endMs: 5_400, text: "もう言っただろ、駅に行くんだ"),
            SubCompareCue(index: 3, startMs: 5_500, endMs: 7_500, text: "終電の前に彼女に会うために"),
            SubCompareCue(index: 4, startMs: 8_000, endMs: 11_000, text: "待って、私も連れて行って"),
            SubCompareCue(index: 5, startMs: 12_000, endMs: 14_000, text: "いいよ"),
            SubCompareCue(index: 6, startMs: 14_500, endMs: 16_000, text: "じゃあ急いで"),
        ]
        let pairing = JPCCAligner.align(rows: rows, cues: cues)
        #expect(pairing.rowCueIDs[rows[0].id] == [cues[0].id])
        #expect(pairing.rowCueIDs[rows[1].id] == [cues[1].id, cues[2].id])
        #expect(pairing.rowCueIDs[rows[2].id] == [cues[3].id])
        #expect(pairing.rowCueIDs[rows[3].id] == [cues[3].id])
        #expect(pairing.rowCueIDs[rows[4].id] == [cues[4].id])
        #expect(pairing.rowCueIDs[rows[5].id] == [cues[5].id])
        #expect(pairing.report.unpairedCount == 0)

        let applied = JPCCAligner.apply(pairing, to: rows)
        #expect(applied[1].originalCC == "もう言っただろ、駅に行くんだ 終電の前に彼女に会うために")
    }

    @Test("Offset Nudge shifts every retimed cue and is reported separately")
    func manualNudge() {
        let rows = Self.rows()
        let cues = Self.broadcastCues()
        let base = JPCCAligner.align(rows: rows, cues: cues)
        let nudged = JPCCAligner.align(rows: rows, cues: cues, nudgeMs: 200)
        #expect(nudged.report.manualNudgeMs == 200)
        #expect(nudged.report.effectiveOffsetMs == base.report.estimatedOffsetMs + 200)
        let baseStarts = Dictionary(uniqueKeysWithValues: base.retimedCues.map { ($0.id, $0.startMs) })
        #expect(nudged.retimedCues.allSatisfy { $0.startMs == baseStarts[$0.id]! + 200 })
        Self.expectOneToOne(nudged, rows: rows, cues: cues)
    }

    @Test("Pill copy and signed seconds formatting")
    func pillCopy() {
        let report = JPCCAlignmentReport(method: .offsetDP, estimatedOffsetMs: 1_850, manualNudgeMs: 0, segmentCount: 1,
                                         matchedPercent: 94, unpairedCount: 2, dialogueCueCount: 30, nonDialogueCueCount: 2)
        #expect(report.pillTitle == "Offset +1.85 s · 94%")
        #expect(JPCCAlignmentReport.formatSeconds(-400) == "-0.40 s")
        let asr = JPCCAlignmentReport(method: .asrAnchored, estimatedOffsetMs: 0, manualNudgeMs: 0, segmentCount: 1,
                                      matchedPercent: 97, unpairedCount: 0, dialogueCueCount: 30, nonDialogueCueCount: 0)
        #expect(asr.pillTitle == "Paired via ASR · 97%")
    }
}

@Suite("12-6a Split Audio-Only vs. Audio + Video Section Playback")
struct SectionPlaybackStateTests {
    private let row = UUID()

    @Test("Audio-only pauses a playing video first and plays exact bounds")
    func audioOnlyPausesVideo() {
        var state = SectionPlaybackState()
        let commands = state.toggle(.audioOnly, rowID: row, startMs: 5_000, endMs: 7_000,
                                    audioPlaying: false, videoPlaying: true, videoAvailable: true, videoPaneVisible: false)
        #expect(commands == [.pauseVideo, .stopAudio, .playAudio(startMs: 5_000, endMs: 7_000)])
        #expect(state.mode == .audioOnly && state.rowID == row)
        #expect(state.isPlaying(.audioOnly, rowID: row, audioPlaying: true, videoPlaying: false))
    }

    @Test("Audio + video stops the clip and reveals a collapsed pane")
    func audioVideoStopsClip() {
        var state = SectionPlaybackState()
        _ = state.toggle(.audioOnly, rowID: row, startMs: 5_000, endMs: 7_000,
                         audioPlaying: false, videoPlaying: false, videoAvailable: true, videoPaneVisible: false)
        let commands = state.toggle(.audioVideo, rowID: row, startMs: 5_000, endMs: 7_000,
                                    audioPlaying: true, videoPlaying: false, videoAvailable: true, videoPaneVisible: false)
        #expect(commands == [.stopAudio, .playVideo(startMs: 5_000, endMs: 7_000, revealVideo: true)])
        #expect(state.mode == .audioVideo)
        #expect(!state.isPlaying(.audioOnly, rowID: row, audioPlaying: true, videoPlaying: true))
    }

    @Test("Toggling the playing section stops it; a finished clip restarts on the next press")
    func toggleOffAndRestart() {
        var state = SectionPlaybackState()
        _ = state.toggle(.audioOnly, rowID: row, startMs: 0, endMs: 1_000,
                         audioPlaying: false, videoPlaying: false, videoAvailable: false, videoPaneVisible: false)
        let stop = state.toggle(.audioOnly, rowID: row, startMs: 0, endMs: 1_000,
                                audioPlaying: true, videoPlaying: false, videoAvailable: false, videoPaneVisible: false)
        #expect(stop == [.stopAudio])
        #expect(state.mode == nil)

        _ = state.toggle(.audioOnly, rowID: row, startMs: 0, endMs: 1_000,
                         audioPlaying: false, videoPlaying: false, videoAvailable: false, videoPaneVisible: false)
        // The clip ended at endMs on its own: the live player reports idle, so the press plays again.
        let restart = state.toggle(.audioOnly, rowID: row, startMs: 0, endMs: 1_000,
                                   audioPlaying: false, videoPlaying: false, videoAvailable: false, videoPaneVisible: false)
        #expect(restart == [.stopAudio, .playAudio(startMs: 0, endMs: 1_000)])
    }

    @Test("Stop-bound state, minimum section, teardown and unavailable video")
    func boundsAndTeardown() {
        var state = SectionPlaybackState()
        #expect(state.toggle(.audioVideo, rowID: row, startMs: 0, endMs: 1_000, audioPlaying: false,
                             videoPlaying: false, videoAvailable: false, videoPaneVisible: true).isEmpty)
        _ = state.toggle(.audioVideo, rowID: row, startMs: 4_000, endMs: 4_000, audioPlaying: false,
                         videoPlaying: false, videoAvailable: true, videoPaneVisible: true)
        #expect(state.startMs == 4_000 && state.endMs == 4_000 + SectionPlaybackState.minimumSectionMs)
        #expect(!state.hasReachedEnd(playheadMs: 4_050))
        #expect(state.hasReachedEnd(playheadMs: 4_100))
        state.finished(.audioOnly)
        #expect(state.mode == .audioVideo)
        state.finished(.audioVideo)
        #expect(state.mode == nil)

        _ = state.toggle(.audioOnly, rowID: row, startMs: 0, endMs: 900, audioPlaying: false,
                         videoPlaying: false, videoAvailable: true, videoPaneVisible: true)
        #expect(state.stop(audioPlaying: true, videoPlaying: true) == [.stopAudio, .pauseVideo])
        #expect(state.mode == nil && state.rowID == nil)
    }

}
