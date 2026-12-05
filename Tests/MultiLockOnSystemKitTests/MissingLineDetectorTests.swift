import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("S-020 MissingLineDetector")
struct MissingLineDetectorTests {
    @Test("Filters non-speech music markers, silence tags, and Whisper hallucinations")
    func filtersNonSpeechAndHallucinations() {
        #expect(MissingLineDetector.isNonSpeechOrHallucination(""))
        #expect(MissingLineDetector.isNonSpeechOrHallucination("   "))
        #expect(MissingLineDetector.isNonSpeechOrHallucination("♪"))
        #expect(MissingLineDetector.isNonSpeechOrHallucination("♪ ♪ ♫"))
        #expect(MissingLineDetector.isNonSpeechOrHallucination("[music]"))
        #expect(MissingLineDetector.isNonSpeechOrHallucination("(BGM)"))
        #expect(MissingLineDetector.isNonSpeechOrHallucination("（音楽）"))
        #expect(MissingLineDetector.isNonSpeechOrHallucination("[BLANK_AUDIO]"))
        #expect(MissingLineDetector.isNonSpeechOrHallucination("ご視聴ありがとうございました"))
        #expect(MissingLineDetector.isNonSpeechOrHallucination("Thank you for watching!"))
        #expect(MissingLineDetector.isNonSpeechOrHallucination("あああああああ"))

        // Real spoken dialogue must NOT be filtered out
        #expect(!MissingLineDetector.isNonSpeechOrHallucination("目標を駆逐する。"))
        #expect(!MissingLineDetector.isNonSpeechOrHallucination("All relays are online."))
        #expect(!MissingLineDetector.isNonSpeechOrHallucination("♪ We fight for tomorrow ♪"))
    }

    @Test("Detects spoken windows >= thresholdMs with zero OCR overlap, merges adjacent gaps, and ignores covered or short segments")
    func detectGapsAndMergeAdjacent() throws {
        let stt: [CachedSTTSegment] = [
            // Covered by cue 1 (500..2200) -> NOT a gap
            CachedSTTSegment(startMs: 600, endMs: 2_100, language: "jpn", text: "全リレー稼働"),
            // Music marker -> ignored
            CachedSTTSegment(startMs: 3_000, endMs: 6_000, language: "jpn", text: "♪"),
            // Short spoken grunt (600ms < 1000ms threshold) -> ignored
            CachedSTTSegment(startMs: 6_500, endMs: 7_100, language: "jpn", text: "くっ！"),
            // Two adjacent uncovered spoken fragments (8000..8800 and 9000..9900, 200ms apart <= 350ms mergeTolerance) -> merged into 1900ms gap!
            CachedSTTSegment(startMs: 8_000, endMs: 8_800, language: "jpn", text: "待ってくれ、"),
            CachedSTTSegment(startMs: 9_000, endMs: 9_900, language: "jpn", text: "まだ終わっていない！"),
            // Covered by cue 2 (12000..15000) -> NOT a gap
            CachedSTTSegment(startMs: 12_100, endMs: 14_800, language: "jpn", text: "トランザム起動"),
        ]

        let ocrCues: [CachedStage1Cue] = [
            CachedStage1Cue(index: 1, startMs: 500, endMs: 2_200, rawText: "All relays online."),
            CachedStage1Cue(index: 2, startMs: 12_000, endMs: 15_000, rawText: "Trans-Am activated!"),
        ]

        let gaps = MissingLineDetector.detectGaps(
            sttSegments: stt,
            ocrCues: ocrCues,
            thresholdMs: 1_000
        )

        #expect(gaps.count == 1)
        let gap = try #require(gaps.first)
        #expect(gap.startMs == 8_000)
        #expect(gap.endMs == 9_900)
        #expect(gap.durationMs == 1_900)
        #expect(gap.midpointMs == 8_950)
        #expect(gap.sttText == "待ってくれ、 まだ終わっていない！")
        #expect(gap.segmentIDs.count == 2)
    }

    @Test("Keeps confirmed Missing-Line Probes and cleanly discards empty or noise probes after Stage 2")
    func filterProbeStage2Results() {
        let normalID = UUID()
        let confirmedProbeID = UUID()
        let emptyProbeID = UUID()
        let noiseProbeID = UUID()

        let stage1: [CachedStage1Cue] = [
            CachedStage1Cue(id: normalID, index: 1, startMs: 500, endMs: 2_000, rawText: "Line 1"),
            CachedStage1Cue(id: confirmedProbeID, index: 2, startMs: 4_000, endMs: 5_500, rawText: "", isMissingLineProbe: true),
            CachedStage1Cue(id: emptyProbeID, index: 3, startMs: 7_000, endMs: 8_500, rawText: "", isMissingLineProbe: true),
            CachedStage1Cue(id: noiseProbeID, index: 4, startMs: 10_000, endMs: 11_500, rawText: "", isMissingLineProbe: true),
        ]

        let stage2: [CachedStage2Cue] = [
            CachedStage2Cue(id: normalID.uuidString, sheetLabel: "#001", text: "Line 1", confidence: 0.99),
            CachedStage2Cue(id: confirmedProbeID.uuidString, sheetLabel: "#002", text: "Wait, it's not over yet!", confidence: 0.94),
            CachedStage2Cue(id: emptyProbeID.uuidString, sheetLabel: "#003", text: "   ", confidence: 0.50),
            CachedStage2Cue(id: noiseProbeID.uuidString, sheetLabel: "#004", text: "TV TOKYO", isSourceHardsubOrNoise: true, noiseReason: "Watermark", confidence: 0.90),
        ]

        let result = MissingLineDetector.filterProbeStage2Results(stage1Cues: stage1, stage2Outputs: stage2)
        #expect(result.confirmedProbeCount == 1)
        #expect(result.discardedProbeCount == 2)
        #expect(result.confirmedStage1.map(\.id) == [normalID, confirmedProbeID])
        #expect(result.confirmedStage1.map(\.index) == [1, 2])
        #expect(result.confirmedStage2.map(\.id) == [normalID.uuidString, confirmedProbeID.uuidString])
        #expect(result.confirmedStage1[1].isMissingLineProbe == true)
    }
}
