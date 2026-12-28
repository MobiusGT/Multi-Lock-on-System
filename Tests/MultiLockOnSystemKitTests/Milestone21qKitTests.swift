import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("21q Whole-song protocol, overlap/suspect detection & retry availability")
struct Milestone21qKitTests {
    // MARK: - Protocol Backward Compatibility & Whole-Song Round-Trip

    @Test func wholeSongProtocolRoundTripAndBackwardCompatibility() throws {
        // Legacy payload without wholeSong fields decodes with nil values.
        let legacyPayload = WorkerAlignKaraokeSyllablesPayload(
            audioPath: "/tmp/song.wav", startMs: 1_000, endMs: 3_000, text: "kumo", model: .mmsKaraokeJapanese
        )
        let legacyData = try WorkerProtocol.encodeNDJSONLine(.alignKaraokeSyllables(legacyPayload))
        let decodedLegacy = try #require(JSONDecoder().decode(WorkerRequest.self, from: legacyData).alignKaraokeSyllables)
        #expect(decodedLegacy == legacyPayload)
        #expect(decodedLegacy.wholeSong == nil && decodedLegacy.songStartMs == nil && decodedLegacy.songEndMs == nil)

        // Legacy result without startMs/endMs decodes cleanly.
        let legacyResultJSON = Data(#"{"model":"mock","syllables":[]}"#.utf8)
        let decodedLegacyResult = try JSONDecoder().decode(WorkerAlignKaraokeSyllablesResult.self, from: legacyResultJSON)
        #expect(decodedLegacyResult.startMs == nil && decodedLegacyResult.endMs == nil)

        // Additive whole-song payload & per-line result with derived bounds round-trip identically.
        var wholePayload = legacyPayload
        wholePayload.wholeSong = true
        wholePayload.songStartMs = 10_000
        wholePayload.songEndMs = 98_000
        wholePayload.lines = [
            .init(id: "0", startMs: 0, endMs: 0, text: "kumo", syllables: ["ku", "mo"]),
            .init(id: "1", startMs: 0, endMs: 0, text: "sora", syllables: ["so", "ra"]),
        ]
        let wholeData = try WorkerProtocol.encodeNDJSONLine(.alignKaraokeSyllables(wholePayload))
        let decodedWhole = try #require(JSONDecoder().decode(WorkerRequest.self, from: wholeData).alignKaraokeSyllables)
        #expect(decodedWhole == wholePayload)
        #expect(decodedWhole.wholeSong == true && decodedWhole.songStartMs == 10_000 && decodedWhole.songEndMs == 98_000)

        var derivedResult = WorkerAlignKaraokeSyllablesResult(
            model: KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            syllables: [
                .init(index: 0, text: "ku", startSeconds: 12.10, endSeconds: 12.40, confidence: 0.91),
                .init(index: 1, text: "mo", startSeconds: 12.40, endSeconds: 12.80, confidence: 0.89),
            ],
            startMs: 12_100,
            endMs: 12_800
        )
        derivedResult.id = "0"
        let encodedResult = try JSONEncoder().encode(derivedResult)
        let decodedResult = try JSONDecoder().decode(WorkerAlignKaraokeSyllablesResult.self, from: encodedResult)
        #expect(decodedResult == derivedResult)
        #expect(decodedResult.startMs == 12_100 && decodedResult.endMs == 12_800)
    }

    // MARK: - Overlap Detector

    @Test func overlapDetectorFlagsTrueOverlapsAndIgnoresTouchingAndZeroWidthEdges() {
        let spans: [KaraokeTimedSpan<Int>] = [
            // Touching back-to-back lines: endMs == next.startMs (NOT overlapping)
            .init(id: 0, startMs: 1_000, endMs: 3_000, orderIndex: 0),
            .init(id: 1, startMs: 3_000, endMs: 5_000, orderIndex: 1),
            // Zero-width span sitting on edge or inside (NOT overlapping)
            .init(id: 2, startMs: 4_000, endMs: 4_000, orderIndex: 2),
            // Staggered dual-singer overlap (3 & 4 overlap by 800 ms)
            .init(id: 3, startMs: 6_000, endMs: 9_000, orderIndex: 3),
            .init(id: 4, startMs: 8_200, endMs: 11_000, orderIndex: 4),
            // Identical simultaneous duet (5 & 6 share exact span)
            .init(id: 5, startMs: 12_000, endMs: 15_000, orderIndex: 5),
            .init(id: 6, startMs: 12_000, endMs: 15_000, orderIndex: 6),
            // Nested overlap: 8 inside 7, and 9 also overlaps 7 while touching 8
            .init(id: 7, startMs: 16_000, endMs: 22_000, orderIndex: 7),
            .init(id: 8, startMs: 17_000, endMs: 19_000, orderIndex: 8),
            .init(id: 9, startMs: 19_000, endMs: 21_000, orderIndex: 9),
            // Clean trailing line touching 7's end
            .init(id: 10, startMs: 22_000, endMs: 25_000, orderIndex: 10),
        ]
        let overlaps = KaraokeTimingReviewEngine.overlappingIDs(in: spans)
        #expect(overlaps == [3, 4, 5, 6, 7, 8, 9])
        #expect(!overlaps.contains(0) && !overlaps.contains(1) && !overlaps.contains(2) && !overlaps.contains(10))
    }

    // MARK: - Suspect Line Classification & Outlier Word ("Check lyrics or reading")

    @Test func outlierWordBetweenStrongNeighborsFlagsCheckReading() {
        // Simulates anime ateji: "kimi no unmei wo koete" where "unmei" (sung "sadame") drops to ~16% between ~85% neighbors.
        let result = WorkerAlignKaraokeSyllablesResult(
            model: KaraokeAlignerModel.mmsKaraokeJapanese.rawValue,
            syllables: [
                .init(index: 0, text: "ki", startSeconds: 1.0, endSeconds: 1.2, confidence: 0.88),
                .init(index: 1, text: "mi", startSeconds: 1.2, endSeconds: 1.4, confidence: 0.86),
                .init(index: 2, text: "no", startSeconds: 1.4, endSeconds: 1.6, confidence: 0.84),
                .init(index: 3, text: "u", startSeconds: 1.6, endSeconds: 1.75, confidence: 0.14),
                .init(index: 4, text: "n", startSeconds: 1.75, endSeconds: 1.9, confidence: 0.18),
                .init(index: 5, text: "me", startSeconds: 1.9, endSeconds: 2.05, confidence: 0.16),
                .init(index: 6, text: "i", startSeconds: 2.05, endSeconds: 2.2, confidence: 0.15),
                .init(index: 7, text: "wo", startSeconds: 2.2, endSeconds: 2.4, confidence: 0.82),
                .init(index: 8, text: "ko", startSeconds: 2.4, endSeconds: 2.6, confidence: 0.87),
                .init(index: 9, text: "e", startSeconds: 2.6, endSeconds: 2.8, confidence: 0.85),
                .init(index: 10, text: "te", startSeconds: 2.8, endSeconds: 3.0, confidence: 0.89),
            ]
        )
        let durations = [20, 20, 20, 15, 15, 15, 15, 20, 20, 20, 20]
        let rawWords = KaraokeSyllabifier.split("kimi no unmei wo koete", splitsMorae: true)
        let groups = KaraokeTimingReviewEngine.wordGroups(forRawSyllables: rawWords)
        #expect(groups == [[0, 1], [2], [3, 4, 5, 6], [7], [8, 9, 10]])

        let diagnostic = KaraokeTimingReviewEngine.evaluateAlignment(result: result, durations: durations, wordGroups: groups)
        #expect(diagnostic.isSuspect)
        #expect(diagnostic.reasons == [.outlierWord])
        #expect(diagnostic.outlierWordText == "unmei")
        #expect(diagnostic.detail.contains("Check lyrics or reading"))
    }

    @Test func suspectEvaluationDistinguishesCleanLowConfidenceCollapsedAndMultipleWeakWords() {
        // 1. Clean strong line -> not suspect.
        let clean = WorkerAlignKaraokeSyllablesResult(
            model: "mock",
            syllables: [
                .init(index: 0, text: "so", startSeconds: 1.0, endSeconds: 1.3, confidence: 0.84),
                .init(index: 1, text: "ra", startSeconds: 1.3, endSeconds: 1.6, confidence: 0.81),
                .init(index: 2, text: "ni", startSeconds: 1.6, endSeconds: 2.0, confidence: 0.89),
            ]
        )
        let cleanDiag = KaraokeTimingReviewEngine.evaluateAlignment(result: clean, durations: [30, 30, 40], wordGroups: [[0, 1], [2]])
        #expect(!cleanDiag.isSuspect)

        // 2. Low line confidence (mean 0.36 < 0.50) + collapsed syllable -> flags both.
        let shaky = WorkerAlignKaraokeSyllablesResult(
            model: "mock",
            syllables: [
                .init(index: 0, text: "so", startSeconds: 1.0, endSeconds: 1.4, confidence: 0.42),
                .init(index: 1, text: "ra", startSeconds: 1.4, endSeconds: 1.4, confidence: 0.28),
                .init(index: 2, text: "ni", startSeconds: 1.4, endSeconds: 1.9, confidence: 0.38),
            ]
        )
        let shakyDiag = KaraokeTimingReviewEngine.evaluateAlignment(result: shaky, durations: [40, 0, 50], wordGroups: [[0, 1], [2]])
        #expect(shakyDiag.reasons.contains(.lowConfidence))
        #expect(shakyDiag.reasons.contains(.collapsedSyllables))
        #expect(!shakyDiag.reasons.contains(.outlierWord))

        // 3. Two separate low-confidence words -> not a "single outlier word" (avoids noisy heuristics).
        let multiWeak = WorkerAlignKaraokeSyllablesResult(
            model: "mock",
            syllables: [
                .init(index: 0, text: "a", startSeconds: 1.0, endSeconds: 1.2, confidence: 0.85),
                .init(index: 1, text: "b", startSeconds: 1.2, endSeconds: 1.4, confidence: 0.15),
                .init(index: 2, text: "c", startSeconds: 1.4, endSeconds: 1.6, confidence: 0.85),
                .init(index: 3, text: "d", startSeconds: 1.6, endSeconds: 1.8, confidence: 0.18),
                .init(index: 4, text: "e", startSeconds: 1.8, endSeconds: 2.0, confidence: 0.85),
            ]
        )
        let multiDiag = KaraokeTimingReviewEngine.evaluateAlignment(
            result: multiWeak, durations: [20, 20, 20, 20, 20], wordGroups: [[0], [1], [2], [3], [4]]
        )
        #expect(!multiDiag.reasons.contains(.outlierWord))
    }

    @Test func orderedFlagsAndJumpSteppingRespectOrderDismissalAndWrapping() {
        let spans: [KaraokeTimedSpan<Int>] = [
            .init(id: 0, startMs: 1_000, endMs: 3_000, orderIndex: 0),
            .init(id: 1, startMs: 2_500, endMs: 5_000, orderIndex: 1), // overlaps 0
            .init(id: 2, startMs: 6_000, endMs: 8_000, orderIndex: 2), // clean
            .init(id: 3, startMs: 9_000, endMs: 11_000, orderIndex: 3), // suspect
        ]
        let diagnostics: [Int: KaraokeLineAlignmentDiagnostic] = [
            3: KaraokeTimingReviewEngine.failedDiagnostic(reason: "low confidence", keptEarlierTiming: true),
        ]
        let flags = KaraokeTimingReviewEngine.orderedFlags(spans: spans, diagnostics: diagnostics, dismissed: [])
        #expect(flags.map(\.id) == [0, 1, 3])
        #expect(flags[0].badgeTitle == "Overlap" && flags[2].badgeTitle == "Suspect")

        // Stepping forward wraps cleanly from 3 -> 0; stepping backward from 0 -> 3.
        #expect(KaraokeTimingReviewEngine.nextTarget(in: flags, from: 0, step: 1) == 1)
        #expect(KaraokeTimingReviewEngine.nextTarget(in: flags, from: 1, step: 1) == 3)
        #expect(KaraokeTimingReviewEngine.nextTarget(in: flags, from: 3, step: 1) == 0)
        #expect(KaraokeTimingReviewEngine.nextTarget(in: flags, from: 0, step: -1) == 3)

        // Stepping from an unflagged middle line (id 2 at 6_000 ms) lands on next/previous by song time.
        #expect(KaraokeTimingReviewEngine.nextTarget(in: flags, from: 2, currentPosition: (6_000, 2), step: 1) == 3)
        #expect(KaraokeTimingReviewEngine.nextTarget(in: flags, from: 2, currentPosition: (6_000, 2), step: -1) == 1)

        // Dismissing line 1 removes it from the queue.
        let afterDismiss = KaraokeTimingReviewEngine.orderedFlags(spans: spans, diagnostics: diagnostics, dismissed: [1])
        #expect(afterDismiss.map(\.id) == [0, 3])
    }

    // MARK: - Retry Availability & One-Off Override (Never Mutates Global Config)

    @Test func retryOverrideAndAvailabilityNeverMutateGlobalPipeline() throws {
        let mmsSpec = try #require(LocalModelSpec.catalog.first { $0.repoID == KaraokeAlignerModel.mmsKaraokeJapanese.rawValue })
        let qwenSpec = try #require(LocalModelSpec.catalog.first { $0.repoID == KaraokeAlignerModel.qwen3.rawValue })
        let kimSpec = try #require(LocalModelSpec.catalog.first { $0.repoID == KaraokeVocalIsolationModel.kimVocal2.rawValue })

        let stubURL = URL(fileURLWithPath: "/tmp/model-stub")
        let onlyMMS = [LocalModelStatus(spec: mmsSpec, directoryURL: stubURL, presence: .verified, sizeBytes: 1_000, fileCount: 2)]
        let allReady = [
            LocalModelStatus(spec: mmsSpec, directoryURL: stubURL, presence: .verified, sizeBytes: 1_000, fileCount: 2),
            LocalModelStatus(spec: qwenSpec, directoryURL: stubURL, presence: .verified, sizeBytes: 1_000, fileCount: 2),
            LocalModelStatus(spec: kimSpec, directoryURL: stubURL, presence: .verified, sizeBytes: 1_000, fileCount: 2),
        ]

        let global = KaraokePipelineConfiguration()
        #expect(global.aligner == .mmsKaraokeJapanese && global.vocalIsolation == .rawMix)

        // When only MMS is installed: Qwen3 and Isolated Vocals show (Not Installed) and are disabled.
        let limited = global.retryAvailability(for: ["sora ni"], language: "ja", statuses: onlyMMS, hasExistingDryStem: false)
        #expect(limited.activeAligner == .mmsKaraokeJapanese && limited.otherAligner == .qwen3)
        #expect(!limited.isOtherAlignerInstalled && limited.otherAlignerMenuTitle.contains("(Not Installed)"))
        #expect(!limited.canRetryOnIsolatedVocals && limited.isolatedVocalsMenuTitle.contains("(Not Installed)"))
        #expect(limited.showsRetryOnIsolatedVocals && !limited.showsRetryOnRawMix)

        // With existing episode dry stem (even without separator weights), Isolated Vocals is enabled.
        let cachedStem = global.retryAvailability(for: ["sora ni"], language: "ja", statuses: onlyMMS, hasExistingDryStem: true)
        #expect(cachedStem.canRetryOnIsolatedVocals && !cachedStem.isolatedVocalsMenuTitle.contains("(Not Installed)"))

        // Applying one-off overrides produces effective copy without altering global settings.
        let withOther = global.applying(.init(aligner: .qwen3), texts: ["sora ni"], language: "ja")
        #expect(withOther.aligner == .qwen3 && withOther.vocalIsolation == .rawMix)

        let installedSeps = KaraokePipelineConfiguration.installedVocalSeparators(in: allReady)
        let withVocals = global.applying(
            .init(isolatesVocals: true), texts: ["sora ni"], language: "ja",
            fallbackSeparator: installedSeps.first
        )
        #expect(withVocals.vocalIsolation == .kimVocal2 && !withVocals.comparesRawAndDry)

        var globalIsolated = global
        globalIsolated.vocalIsolation = .kimVocal2
        let withRaw = globalIsolated.applying(.init(isolatesVocals: false), texts: ["sora ni"], language: "ja")
        #expect(withRaw.vocalIsolation == .rawMix && withRaw.dereverb == nil && !withRaw.comparesRawAndDry)
        #expect(global.aligner == .mmsKaraokeJapanese && global.vocalIsolation == .rawMix)
    }
}
