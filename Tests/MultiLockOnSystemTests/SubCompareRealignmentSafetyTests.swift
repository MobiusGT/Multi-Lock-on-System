import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("12-10b · Edit-safe Sub Compare realignment")
struct SubCompareRealignmentSafetyTests {
    private func tracks() -> [SubCompareTrack] {
        [0, 1].map { slot in
            SubCompareTrack(slotIndex: slot, label: "Track \(slot)", cues: [
                .init(index: 1, startMs: 1_000, endMs: 2_000, text: "First \(slot)"),
                .init(index: 2, startMs: 4_000, endMs: 6_000, text: "Second \(slot)")
            ])
        }
    }

    @MainActor
    private func fixture() throws -> AppModel {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let model = AppModel(container: container, audioOutputEnabled: false)
        model.subCompareOnSessionMutated = nil
        model.subCompareTracks = tracks()
        model.realignSubCompareTracks(autoEstimateOffsets: false)
        return model
    }

    @MainActor
    @Test("A comparison saved by an older version gets character marks once and keeps its edits")
    func olderComparisonGetsCharacterMarks() async throws {
        let model = try fixture()
        let id = try #require(model.subCompareRows.first?.id)
        model.updateSubCompareMasterText(rowID: id, text: "Hand edited")
        let current = model.subCompareRows
        #expect(current.contains { $0.cells[1]?.wordDiff?.contains { $0.isExact == true } == true })

        // Older versions marked whole words only.
        for i in current.indices {
            for slot in current[i].cells.keys {
                model.subCompareRows[i].cells[slot]?.wordDiff = current[i].cells[slot]?.wordDiff?.map {
                    var segment = $0
                    segment.isExact = nil
                    return segment
                }
            }
        }
        #expect(model.subCompareRows != current)
        await model.refreshComparisonDiff(ignoreNoise: false)
        #expect(model.subCompareRows == current)

        let revision = model.exportRevision
        await model.refreshComparisonDiff(ignoreNoise: false)
        #expect(model.exportRevision == revision)
        await model.teardownAllPlaybackControllers()
    }

    @MainActor
    @Test("Each alignment action is a single reversible step and earlier undo remains live")
    func undoRedo() async throws {
        let model = try fixture()
        let undo = UndoManager()
        undo.groupsByEvent = false
        let id = try #require(model.subCompareRows.last?.id)
        model.selectTrackForSubCompareRow(rowID: id, slot: 1)
        model.applySubCompareRowTimingOverride(rowID: id, source: .manual, customStartMs: 4_123, customEndMs: 5_987)
        model.toggleSubCompareBookmark(rowID: id)
        model.toggleSubCompareTextApproval(rowID: id)
        model.toggleSubCompareTimingApproval(rowID: id)
        model.toggleSubCompareMasterItalic(rowID: id)
        let pick = model.subCompareRows.last?.masterText
        undo.beginUndoGrouping()
        model.updateSubCompareMasterText(rowID: id, text: "Hand edited", undoManager: undo)
        undo.endUndoGrouping()

        func snapshot() -> SubCompareSession {
            var session = model.makeCurrentSubCompareSessionSnapshot()
            session.createdAt = .distantPast
            session.updatedAt = .distantPast
            return session
        }

        for action in 0..<3 {
            let before = snapshot()
            undo.beginUndoGrouping()
            switch action {
            case 0:
                model.renameSubCompareTrack(slot: 1, label: "Track 1")
                model.setSubCompareAnchor(slot: 1, undoManager: undo)
            case 1: model.setSubCompareManualOffset(slot: 0, offsetMs: 425, undoManager: undo)
            default: model.setSubCompareAlignmentMode(.strictTime, undoManager: undo)
            }
            await model.subCompareAlignmentTask?.value
            undo.endUndoGrouping()
            let after = snapshot()
            #expect(after != before)
            #expect(after.anchorSlotIndex == 1)
            if action > 0 { #expect(after.tracks.first?.manualOffsetMs == 425) }
            if action == 2 { #expect(after.alignmentMode == .strictTime) }
            let row = try #require(after.rows.first { $0.id == id })
            #expect(row.masterText == "Hand edited")
            #expect(row.masterStartMs == 4_123 && row.masterEndMs == 5_987)
            #expect(row.selectedTrackSlot == 1 && row.masterIsItalic)
            #expect(row.userApprovedText && row.userApprovedTiming && row.isBookmarked && row.isReviewed)
            #expect(row.userModifiedText && row.userModifiedTiming && !row.needsRealignmentReview)
            #expect(after.selectedRowID == id)
            #expect(model.subCompareRealignmentSummary?.preservedEditCount == 1)
            #expect(model.subCompareRealignmentSummary?.unmatchedRetainedCount == 0)
            #expect(undo.undoActionName == "Realign Sub Compare")
            undo.undo()
            #expect(snapshot() == before)
            #expect(undo.canRedo)
            undo.redo()
            #expect(snapshot() == after)
        }
        for _ in 0..<3 { undo.undo() }
        #expect(model.subCompareRows.last?.masterText == "Hand edited")
        undo.undo()
        #expect(model.subCompareRows.last?.masterText == pick)
        #expect(!undo.canUndo)
        await model.teardownAllPlaybackControllers()
    }

    @Test("A changed row number follows the selected UUID, a missing UUID stays reviewable")
    func unmatched() throws {
        var input = tracks()
        var previous = SubCompareAligner.align(tracks: input, autoEstimateOffsets: false).rows
        let id = try #require(previous.last?.id)
        let index = try #require(previous.indices.last)
        previous[index].selectedTrackSlot = 1
        previous[index].masterText = "Keep me"
        previous[index].userModifiedText = true
        previous[index].isBookmarked = true
        let manual = SubCompareRow(rowIndex: 3, cells: [:], status: .minorDiff, masterText: "Inserted",
                                   masterStartMs: 9_000, masterEndMs: 10_000, timingSource: .manual)
        previous.append(manual)
        input[1].cues.insert(.init(index: 7, startMs: 10, endMs: 400, text: "Extra"), at: 0)
        let shifted = SubCompareAligner.align(tracks: input, anchorSlotIndex: 1, autoEstimateOffsets: false).rows
        let (rows, summary) = SubCompareAligner.preservingMasterEdits(from: previous, onto: shifted)
        let kept = try #require(rows.first { $0.id == id })
        #expect(kept.rowIndex != previous[index].rowIndex)
        #expect(kept.masterText == "Keep me" && kept.isBookmarked && !kept.needsRealignmentReview)
        #expect(summary.preservedEditCount == 1 && summary.unmatchedRetainedCount == 1)
        #expect(summary.totalRowCount == shifted.count + 1)
        #expect(rows.last?.id == manual.id && rows.last?.needsRealignmentReview == true)

        // An unrelated replacement has the same slot, index, text and timestamps.
        input[1].cues[2].id = UUID()
        let fresh = SubCompareAligner.align(tracks: input, autoEstimateOffsets: false).rows
        let result = SubCompareAligner.preservingMasterEdits(from: rows, onto: fresh)
        #expect(result.summary.preservedEditCount == 0 && result.summary.unmatchedRetainedCount == 2)
        #expect(result.summary.totalRowCount == fresh.count + 2)
        let orphan = try #require(result.rows.first { $0.id == id })
        #expect(orphan.needsRealignmentReview && orphan.cells.isEmpty && orphan.isBookmarked)
        #expect(orphan.masterText == "Keep me")
        let repeated = SubCompareAligner.preservingMasterEdits(from: result.rows, onto: fresh)
        #expect(repeated.rows == result.rows)
        #expect(repeated.summary == result.summary)
    }

    @Test("Two edits claiming one target are both retained, never last-writer wins")
    func collision() throws {
        let input = tracks()
        let aligned = SubCompareAligner.align(tracks: input).rows
        var a = try #require(aligned.first)
        a.masterText = "Version A"
        a.userModifiedText = true
        var b = a
        b.id = UUID()
        b.masterText = "Version B"
        let (rows, summary) = SubCompareAligner.preservingMasterEdits(from: [a, b], onto: aligned)
        #expect(rows.filter(\.needsRealignmentReview).map(\.masterText) == ["Version A", "Version B"])
        #expect(summary.unmatchedRetainedCount == 2 && summary.preservedEditCount == 0)
    }

    @Test("Pre-migration JSON synthesizes stable cue identities on each decode")
    func legacy() throws {
        let input = tracks()
        let rows = SubCompareAligner.align(tracks: input).rows
        let saved = SubCompareSession(tracks: input, rows: rows)
        let data = try JSONEncoder().encode(saved)
        var object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        var legacy = try #require(object["rows"] as? [[String: Any]])
        for i in legacy.indices {
            legacy[i].removeValue(forKey: "sourceCueIdentities")
            legacy[i].removeValue(forKey: "needsRealignmentReview")
        }
        object["rows"] = legacy
        let bytes = try JSONSerialization.data(withJSONObject: object)
        let loaded = try JSONDecoder().decode(SubCompareSession.self, from: bytes)
        #expect(!loaded.rows.isEmpty && loaded.rows.allSatisfy { !$0.sourceCueIdentities.isEmpty })
        #expect(loaded.rows == rows)
        #expect(try JSONDecoder().decode(SubCompareSession.self, from: bytes).rows == loaded.rows)
        #expect(try JSONDecoder().decode(SubCompareSession.self, from: JSONEncoder().encode(loaded)).rows == rows)
    }
}
