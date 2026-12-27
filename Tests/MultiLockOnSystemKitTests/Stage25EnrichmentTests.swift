import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("S-021 Stage 2.5 STT Enrichment & Timestamp Alignment")
struct Stage25EnrichmentTests {
    @Test("STTTimestampAligner attaches overlapping Original, Romanized, and English STT to cues cleanly")
    func timestampAlignmentAndPersistence() throws {
        let seg1 = CachedEnrichedSTTSegment(
            startMs: 500,
            endMs: 2_300,
            language: "jpn",
            text: "目標を駆逐する。",
            romanized: "Mokuhyou o kuchiku suru.",
            englishTranslation: "Eliminating the target."
        )
        let seg2 = CachedEnrichedSTTSegment(
            startMs: 2_400,
            endMs: 4_100,
            language: "jpn",
            text: "全リレー稼働！",
            romanized: "Zen rirei kadou!",
            englishTranslation: "All relays online!"
        )
        let seg3 = CachedEnrichedSTTSegment(
            startMs: 10_000,
            endMs: 12_000,
            language: "jpn",
            text: "撤退する。",
            romanized: "Tettai suru.",
            englishTranslation: "We're pulling back."
        )

        let aligned1 = (Stage15SubtitleWindowAligner.align(cues: [.init(cueID: "cue", startMs: 450, endMs: 2_200)], enriched: [seg1, seg2, seg3])["cue"] ?? AlignedSTTContext())
        #expect(aligned1.original == "目標を駆逐する。")
        #expect(aligned1.romanized == "Mokuhyou o kuchiku suru.")
        #expect(aligned1.english == "Eliminating the target.")
        #expect(aligned1.matchedSegmentIDs == [seg1.id])

        // Multi-segment overlap spanning seg1 & seg2 concatenates chronologically
        let alignedSpan = (Stage15SubtitleWindowAligner.align(cues: [.init(cueID: "cue", startMs: 600, endMs: 4_000)], enriched: [seg1, seg2, seg3])["cue"] ?? AlignedSTTContext())
        #expect(alignedSpan.matchedSegmentIDs == [seg1.id, seg2.id])
        #expect(alignedSpan.english == "Eliminating the target. All relays online!")

        // Unmatched gap returns empty
        let alignedEmpty = (Stage15SubtitleWindowAligner.align(cues: [.init(cueID: "cue", startMs: 6_000, endMs: 7_500)], enriched: [seg1, seg2, seg3])["cue"] ?? AlignedSTTContext())
        #expect(alignedEmpty.isEmpty)

        // StageCacheManager saves & reloads jobs/<jobID>/stage25/enrich.json cleanly
        let tmpRoot = FileManager.default.temporaryDirectory
            .appending(path: "mlos-s021-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let cache = StageCacheManager(rootDirectory: tmpRoot)
        let jobUID = UUID()
        try cache.saveStage25Enrichment([seg1, seg2, seg3], fingerprint: "fp-s25", jobUID: jobUID)
        #expect(FileManager.default.fileExists(atPath: cache.stage25EnrichURL(for: jobUID).path))
        let reloaded = try #require(cache.loadStage25Enrichment(jobUID: jobUID))
        #expect(reloaded == [seg1, seg2, seg3])
    }

    @Test("Meaning divergence flags opposite negation and completely mismatched translations without false positives")
    func meaningDivergenceDetection() {
        // Matching paraphrases must NOT trigger divergence
        #expect(!STTTimestampAligner.detectMeaningDivergence(
            ocrEnglish: "All targeting relays are online now.",
            sttEnglish: "Every targeting relay is online."
        ))
        // Short interjections must NOT false-positive
        #expect(!STTTimestampAligner.detectMeaningDivergence(
            ocrEnglish: "Wait!",
            sttEnglish: "Hold on!"
        ))
        // Opposite negation polarity on same subject MUST trigger divergence
        #expect(STTTimestampAligner.detectMeaningDivergence(
            ocrEnglish: "Fire the orbital cannon at sector seven!",
            sttEnglish: "Do not fire the orbital cannon at sector seven!"
        ))
        // Zero overlapping content words on substantial lines MUST trigger divergence
        #expect(STTTimestampAligner.detectMeaningDivergence(
            ocrEnglish: "The weather forecast predicts heavy rainfall tomorrow morning.",
            sttEnglish: "Emergency reactor containment breach detected inside propulsion bay."
        ))
    }
}
