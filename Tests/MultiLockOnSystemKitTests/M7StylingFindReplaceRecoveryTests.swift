import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("M7 ASS Styling, Timing Offset, Find & Replace, and Batch Recovery")
struct M7StylingFindReplaceRecoveryTests {
    @Test("Custom ASSStyleOptions render custom Fontname, Fontsize, Outline, Shadow, and MarginV")
    func customASSStyling() {
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_500, zone: .bottom, text: "Target locked."),
            ExportableSubtitleCue(index: 2, startMs: 4_000, endMs: 6_000, zone: .top, text: "Top sign"),
        ]
        let style = ASSStyleOptions(
            assFontName: "Helvetica Neue",
            assFontSize: 56,
            assOutlineWidth: 3.5,
            assShadowDepth: 2.0,
            assMarginV: 48,
            globalTimingOffsetMs: 0
        )
        let options = SubtitleExportOptions(
            videoWidth: 1920,
            videoHeight: 1080,
            title: "Episode 01",
            assStyle: style
        )

        let ass = ASSExporter.render(cues, options: options)
        #expect(ass.contains("Style: Default,Helvetica Neue,56,"))
        #expect(ass.contains(",3.5,2.0,2,64,64,48,1"))
        #expect(ass.contains("Style: Top,Helvetica Neue,50,"))
        #expect(ass.contains(",3.5,2.0,8,64,64,48,1"))
    }

    @Test("Global ±ms timing offset shifts both SRT and ASS and clamps strictly at 0 ms")
    func globalTimingOffsetAndZeroClamp() {
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 100, endMs: 1_100, text: "Early cue"),
            ExportableSubtitleCue(index: 2, startMs: 2_000, endMs: 4_000, text: "Second cue"),
        ]

        // Positive +500 ms shift
        let srtPlus = SRTExporter.render(cues, timingOffsetMs: 500)
        #expect(srtPlus.contains("00:00:00,600 --> 00:00:01,600"))
        #expect(srtPlus.contains("00:00:02,500 --> 00:00:04,500"))

        // Negative -500 ms shift clamps cue 1 start cleanly to 00:00:00,000 while keeping end = 600 ms
        let srtMinus = SRTExporter.render(cues, timingOffsetMs: -500)
        #expect(srtMinus.contains("00:00:00,000 --> 00:00:00,600"))
        #expect(srtMinus.contains("00:00:01,500 --> 00:00:03,500"))

        // Extreme negative -5000 ms clamps both start and end to >= 0 ms (end >= start + 100 ms when duration > 0)
        let assMinus = ASSExporter.render(
            cues,
            options: SubtitleExportOptions(
                assStyle: ASSStyleOptions(globalTimingOffsetMs: -5_000)
            )
        )
        #expect(assMinus.contains("Dialogue: 0,0:00:00.00,0:00:00.01,Default"))
        #expect(!assMinus.contains("Dialogue: 0,-"))
    }

    @Test("FindReplaceEngine handles case-sensitivity, whole-word boundaries, and regex metacharacters safely")
    func findAndReplaceEngine() {
        let texts = [
            "Lockon locked on to the target.",
            "LOCKON fired $100 worth of rounds (test).",
            "Unlocking the hatch.",
        ]

        // Case-insensitive substring: Lockon, locked? No, "lockon" matches Lockon and LOCKON (2)
        #expect(FindReplaceEngine.countMatches(in: texts, query: "lockon") == 2)

        // Case-sensitive
        #expect(
            FindReplaceEngine.countMatches(
                in: texts,
                query: "Lockon",
                options: FindReplaceOptions(caseSensitive: true, wholeWord: false)
            ) == 1
        )

        // Whole word excludes "locked" and "Unlocking"
        #expect(
            FindReplaceEngine.countMatches(
                in: texts,
                query: "lock",
                options: FindReplaceOptions(caseSensitive: false, wholeWord: true)
            ) == 0
        )

        // Regex metacharacters in query and $1 in replacement are treated strictly literally
        let literalResult = FindReplaceEngine.replaceAll(
            in: "Cost is $100 (test).",
            query: "$100 (test)",
            replacement: "$1.00 [ok]"
        )
        #expect(literalResult.replacements == 1)
        #expect(literalResult.text == "Cost is $1.00 [ok].")
    }

    @Test("PersistedBatchQueueState saves, reloads, and clears cleanly under jobs/batch_queue_state.json")
    func batchQueueStatePersistence() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mlos-batch-recovery-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }

        let cache = StageCacheManager(rootDirectory: root)
        let uid1 = UUID()
        let uid2 = UUID()
        let state = StageCacheManager.PersistedBatchQueueState(
            orderedJobUIDs: [uid1, uid2],
            currentIndex: 2,
            totalCount: 2,
            completedCount: 1,
            failedCount: 0,
            wasRunningOrPaused: true,
            pauseReason: "Rate limited"
        )

        try cache.saveBatchQueueState(state)
        #expect(FileManager.default.fileExists(atPath: cache.batchQueueStateURL.path))
        #expect(cache.batchQueueStateURL.lastPathComponent == "batch_queue_state.json")

        let loaded = try #require(cache.loadBatchQueueState())
        #expect(loaded.orderedJobUIDs == [uid1, uid2])
        #expect(loaded.currentIndex == 2)
        #expect(loaded.totalCount == 2)
        #expect(loaded.wasRunningOrPaused == true)
        #expect(loaded.pauseReason == "Rate limited")

        cache.clearBatchQueueState()
        #expect(cache.loadBatchQueueState() == nil)
    }
}
