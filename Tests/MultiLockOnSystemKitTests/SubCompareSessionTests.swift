import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("S-036 Persistent Sub Compare Sessions, Consensus Auto-Fill & Conflict Stepping")
struct SubCompareSessionTests {
    @Test("SubCompareSessionStore saves, reloads, lists, tracks last active, and deletes sessions atomically")
    func sessionStoreRoundTrip() throws {
        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("mlos-subcompare-session-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let store = SubCompareSessionStore(rootDirectory: tmpRoot)
        let track1 = SubCompareTrack(
            slotIndex: 0,
            label: "Blu-ray",
            cues: [SubCompareCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Target locked on.")]
        )
        let track2 = SubCompareTrack(
            slotIndex: 1,
            label: "Fansub A",
            cues: [SubCompareCue(index: 1, startMs: 1_050, endMs: 3_050, text: "Target locked!")]
        )
        let (norm, rows) = SubCompareAligner.align(tracks: [track1, track2], anchorSlotIndex: 0, mode: .autoHybrid, autoEstimateOffsets: false)

        let sessionA = SubCompareSession(
            title: "Episode 01",
            tracks: norm,
            anchorSlotIndex: 0,
            alignmentMode: .autoHybrid,
            timingMode: .autoTiming,
            rows: rows,
            selectedRowID: rows.first?.id,
            attachedVideoPath: "/tmp/ep01.mkv",
            originalCCSourceLabel: "Embedded ASS (jpn)",
            sceneCutMs: [1_000, 4_200],
            recommendedTimingSlot: 0
        )
        let sessionB = SubCompareSession(
            title: "Episode 02",
            tracks: [track1],
            rows: rows
        )

        try store.save(sessionA, markAsLastActive: true)
        try store.save(sessionB, markAsLastActive: true)

        let loadedA = try store.load(id: sessionA.id)
        #expect(loadedA.title == "Episode 01")
        #expect(loadedA.tracks.count == 2)
        #expect(loadedA.rows.count == 1)
        #expect(loadedA.timingMode == .autoTiming)
        #expect(loadedA.sceneCutMs == [1_000, 4_200])

        let lastActive = try #require(store.loadLastActive())
        #expect(lastActive.id == sessionB.id)

        let summaries = store.listSummaries()
        #expect(summaries.count == 2)
        #expect(summaries.contains { $0.id == sessionA.id && $0.trackCount == 2 })

        try store.delete(id: sessionB.id)
        #expect(store.listSummaries().count == 1)
        #expect(store.loadLastActive()?.id == sessionA.id)
    }

    @Test("Consensus Auto-Fill fills matching rows (modulo punctuation/whitespace) and preserves disagreements")
    func consensusAutoFillAndConflictStepping() {
        let t0 = SubCompareTrack(
            slotIndex: 0,
            label: "Blu-ray",
            cues: [
                SubCompareCue(index: 1, startMs: 1_000, endMs: 3_000, text: "Lockon Stratos, sniping the targets!"),
                SubCompareCue(index: 2, startMs: 4_000, endMs: 6_000, text: "Ptolemaios is entering the combat zone."),
                SubCompareCue(index: 3, startMs: 7_000, endMs: 9_000, text: "All GN Drives at full output."),
                SubCompareCue(index: 4, startMs: 10_000, endMs: 12_000, text: "Haro, switch to evasive pattern Delta."),
            ]
        )
        let t1 = SubCompareTrack(
            slotIndex: 1,
            label: "Fansub A",
            cues: [
                SubCompareCue(index: 1, startMs: 1_020, endMs: 3_010, text: "Lockon Stratos sniping the targets."), // punctuation-only diff -> consensus!
                SubCompareCue(index: 2, startMs: 4_020, endMs: 6_010, text: "The ship is entering the battle sector."), // wording diff -> conflict!
                // Missing cue 3 -> conflict!
                SubCompareCue(index: 3, startMs: 10_010, endMs: 12_000, text: "Haro, switch to evasive pattern Delta!"), // consensus!
            ]
        )

        let (_, aligned) = SubCompareAligner.align(tracks: [t0, t1], anchorSlotIndex: 0, mode: .autoHybrid, autoEstimateOffsets: false)
        #expect(aligned.count == 4)

        let (filledRows, count) = SubCompareConsensusEngine.autoFillConsensusRows(
            in: aligned,
            loadedSlots: [0, 1],
            preferredSlot: 0
        )
        #expect(count == 2)
        #expect(filledRows[0].isReviewed == true)
        #expect(filledRows[0].masterText == "Lockon Stratos, sniping the targets!")
        #expect(filledRows[1].isReviewed == false)
        #expect(filledRows[2].isReviewed == false)
        #expect(filledRows[3].isReviewed == true)

        // Conflict stepping skips rows 0 and 3, moving strictly between rows 1 and 2 and wrapping cleanly
        let firstConflict = SubCompareConsensusEngine.stepConflictRowID(in: filledRows, currentRowID: filledRows[0].id, direction: 1)
        #expect(firstConflict == filledRows[1].id)

        let secondConflict = SubCompareConsensusEngine.stepConflictRowID(in: filledRows, currentRowID: filledRows[1].id, direction: 1)
        #expect(secondConflict == filledRows[2].id)

        let wrappedConflict = SubCompareConsensusEngine.stepConflictRowID(in: filledRows, currentRowID: filledRows[2].id, direction: 1)
        #expect(wrappedConflict == filledRows[1].id)

        let prevConflict = SubCompareConsensusEngine.stepConflictRowID(in: filledRows, currentRowID: filledRows[1].id, direction: -1)
        #expect(prevConflict == filledRows[2].id)
    }
}
