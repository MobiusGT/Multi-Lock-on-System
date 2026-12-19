import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("12-10b · Cue mutation transactions")
struct CueMutationEngineTests {
    private let first = MutableCueRecord(startMs: 20, endMs: 900, text: "One", secondaryText: "I",
                                         speakerLabel: "A", zone: .top, isTypeset: true, isVerified: true)
    private let second = MutableCueRecord(startMs: 1_000, endMs: 2_000, text: "Two", secondaryText: "II")

    @Test("Nested batches edit only requested fields and report net changes")
    func batch() throws {
        let original = [first, second]
        let result = try CueMutationEngine.apply(.batch([
            .replaceText(id: first.id, text: "New"),
            .updateTiming(id: first.id, startMs: 50, endMs: 800),
            .batch([.setSpeaker(id: first.id, label: "B"), .setApproval(id: first.id, text: true, timing: true)]),
            .setApproval(id: second.id, timing: true), .setApproval(id: second.id, timing: false)
        ]), to: original)
        var expected = first
        expected.text = "New"
        expected.startMs = 50
        expected.endMs = 800
        expected.speakerLabel = "B"
        expected.textApproved = true
        expected.timingApproved = true
        #expect(result.afterSnapshot == [expected, second])
        #expect(result.changedCueIDs == [first.id])
        #expect(result.skippedLockedCueIDs.isEmpty)
        #expect(result.inverse.afterSnapshot == original)
        #expect(result.inverse.inverse == result)
    }

    @Test("Split retains identity and metadata, merge preserves both text layers, insert and delete keep order")
    func structural() throws {
        let id = UUID()
        let split = try CueMutationEngine.apply(
            .split(id: first.id, atMs: 500, firstText: "A", secondText: "B", secondID: id), to: [first])
        #expect(split.changedCueIDs == [first.id, id])
        #expect(split.afterSnapshot.map(\.id) == [first.id, id])
        #expect(split.afterSnapshot.map(\.text) == ["A", "B"])
        #expect(split.afterSnapshot.map(\.startMs) == [20, 500])
        #expect(split.afterSnapshot.map(\.endMs) == [500, 900])
        #expect(split.afterSnapshot.allSatisfy { $0.zone == .top && $0.isTypeset && $0.isVerified })
        #expect(split.inverse.afterSnapshot == [first])
        #expect(split.inverse.inverse.afterSnapshot == split.afterSnapshot)
        let merge = try CueMutationEngine.apply(.merge(firstID: first.id, secondID: second.id), to: [first, second])
        var merged = first
        merged.endMs = second.endMs
        merged.text = "One\nTwo"
        merged.secondaryText = "I\nII"
        #expect(merge.afterSnapshot == [merged])
        #expect(merge.changedCueIDs == [first.id, second.id])
        #expect(merge.inverse.afterSnapshot == [first, second])
        let insert = try CueMutationEngine.apply(.insert(first, at: 0), to: [second])
        #expect(insert.afterSnapshot == [first, second])
        #expect(insert.changedCueIDs == [first.id])
        let delete = try CueMutationEngine.apply(.delete(id: first.id), to: insert.afterSnapshot)
        #expect(delete == insert.inverse)
    }

    @Test("Locks are independent and skipped operations cannot partially split or merge")
    func locks() throws {
        #expect(try JSONDecoder().decode(CueLockFlags.self, from: JSONEncoder().encode(CueLockFlags.all)) == .all)
        var a = first, b = second
        a.locks = [.startTime, .text]
        b.locks = .endTime
        let result = try CueMutationEngine.apply(.batch([
            .replaceText(id: a.id, text: "No"), .setSpeaker(id: a.id, label: nil),
            .updateTiming(id: a.id, startMs: 0, endMs: 750),
            .updateTiming(id: a.id, startMs: a.startMs, endMs: 850),
            .updateTiming(id: b.id, endMs: 2_500), .updateTiming(id: b.id, startMs: 950),
            .delete(id: b.id), .merge(firstID: a.id, secondID: b.id),
            .split(id: a.id, atMs: 500, firstText: "No", secondText: "No"),
            .setApproval(id: a.id, text: true)
        ]), to: [a, b])
        #expect(result.skippedLockedCueIDs == [a.id, b.id])
        a.endMs = 850
        a.textApproved = true
        b.startMs = 950
        #expect(result.afterSnapshot == [a, b])
        let override = try CueMutationEngine.apply(.delete(id: a.id), to: [a], respectLocks: false)
        #expect(override.afterSnapshot.isEmpty)
        #expect(override.inverse.afterSnapshot == [a])
        let merge = try CueMutationEngine.apply(.merge(firstID: first.id, secondID: b.id), to: [first, b])
        #expect(merge.skippedLockedCueIDs == [b.id])
        #expect(merge.afterSnapshot == [first, b])
    }

    @Test("Invalid edits fail atomically")
    func invalid() throws {
        let edits: [CueMutationOperation] = [
            .updateTiming(id: first.id, startMs: -1), .updateTiming(id: first.id, endMs: first.startMs),
            .split(id: first.id, atMs: first.endMs, firstText: "a", secondText: "b"),
            .insert(.init(startMs: 1, endMs: 0, text: ""), at: 0), .insert(first, at: 1),
            .insert(second, at: -1), .delete(id: UUID()), .merge(firstID: second.id, secondID: first.id)
        ]
        for edit in edits {
            #expect(throws: CueMutationError.self) {
                try CueMutationEngine.apply(.batch([.replaceText(id: first.id, text: "draft"), edit]), to: [first, second])
            }
        }
        #expect(throws: CueMutationError.duplicateID(first.id)) { try CueMutationEngine.apply(.batch([]), to: [first, first]) }
    }

    @Test("Out-of-order overlapping cues preserve the full span and respect the earlier boundary")
    func overlap() throws {
        var a = MutableCueRecord(startMs: 500, endMs: 2_000, text: "A", locks: .startTime)
        let b = MutableCueRecord(startMs: 0, endMs: 700, text: "B")
        let merge = CueMutationOperation.merge(firstID: a.id, secondID: b.id)
        #expect(try CueMutationEngine.apply(merge, to: [a, b]).skippedLockedCueIDs == [a.id])
        a.locks = []
        let result = try CueMutationEngine.apply(merge, to: [a, b])
        #expect(result.afterSnapshot.first?.startMs == 0)
        #expect(result.afterSnapshot.first?.secondaryText == nil)
    }
}
