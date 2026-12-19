import MultiLockOnSystemKit
import Testing

@Suite("12-10b · Missing dialogue under signs")
struct MissingLineDetectorSignSplitTests {
    private let speech = CachedSTTSegment(startMs: 1_000, endMs: 5_000, language: "jpn", text: "待って")
    private let sign = CachedStage1Cue(index: 1, startMs: 0, endMs: 8_000, rawText: "Title", isTypeset: true)

    @Test("Signs and sweep probes annotate gaps, noise does not cover them")
    func signs() throws {
        let sweep = CachedStage1Cue(index: 2, startMs: 2_000, endMs: 3_000, rawText: "Shop", isTypesetSweepProbe: true)
        let noise = CachedStage1Cue(index: 3, startMs: 0, endMs: 8_000, rawText: "", isNoise: true)
        let gaps = MissingLineDetector.detectGaps(sttSegments: [speech], ocrCues: [sign, sweep, noise])
        let gap = try #require(gaps.first)
        #expect(gaps.count == 1)
        #expect(gap.startMs == speech.startMs && gap.endMs == speech.endMs)
        #expect(gap.maskedBySignCount == 2)
        #expect(MissingLineDetector.detectGaps(sttSegments: [speech], ocrCues: [noise]).first?.maskedBySignCount == 0)
    }

    @Test("Genuine dialogue subtracts only its own interval")
    func dialogue() {
        var dialogue = CachedStage1Cue(index: 2, startMs: 1_000, endMs: 5_000, rawText: "Wait")
        #expect(MissingLineDetector.detectGaps(sttSegments: [speech], ocrCues: [sign, dialogue]).isEmpty)
        dialogue.endMs = 3_000
        let gap = MissingLineDetector.detectGaps(sttSegments: [speech], ocrCues: [sign, dialogue]).first
        #expect(gap?.startMs == 3_150)
        #expect(gap?.maskedBySignCount == 1)
    }
}
