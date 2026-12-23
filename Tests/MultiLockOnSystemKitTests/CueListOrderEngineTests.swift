import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("18b Manual row order")
struct CueListOrderEngineTests {
    private let ids = (0..<5).map { _ in UUID() }

    private func items(_ orders: [Int] = [0, 0, 0, 0, 0]) -> [CueListItem] {
        orders.enumerated().map { CueListItem(id: ids[$0], index: $0 + 1, startMs: 1_000 * $0, order: $1) }
    }

    private func apply(_ places: [UUID: Int]?, to items: [CueListItem]) -> [CueListItem] {
        items.map { var item = $0; item.order = places?[$0.id] ?? $0.order; return item }
    }

    private func numbers(_ items: [CueListItem]) -> [Int] {
        CueListOrderEngine.ordered(items).compactMap { ids.firstIndex(of: $0).map { $0 + 1 } }
    }

    @Test("Without a saved place, rows follow their numbers")
    func automatic() {
        #expect(numbers(items().reversed()) == [1, 2, 3, 4, 5])
        #expect(CueListOrderEngine.ordered([]).isEmpty)
    }

    @Test("A row moves before or after another one, and the rest keeps its order")
    func moving() {
        let first = apply(CueListOrderEngine.moving([ids[0]], to: .before(ids[2]), in: items()), to: items())
        #expect(numbers(first) == [2, 1, 3, 4, 5])
        let second = apply(CueListOrderEngine.moving([ids[4]], to: .after(ids[1]), in: first), to: first)
        #expect(numbers(second) == [2, 5, 1, 3, 4])
        let end = apply(CueListOrderEngine.moving([ids[1]], to: .after(ids[3]), in: second), to: second)
        #expect(numbers(end) == [5, 1, 3, 4, 2])
        #expect(Set(end.map(\.order)) == Set(1...5) && end.map(\.startMs) == items().map(\.startMs))
    }

    @Test("Several rows move together in the order they show")
    func movingSeveral() {
        #expect(numbers(apply(CueListOrderEngine.moving([ids[3], ids[0]], to: .before(ids[2]), in: items()), to: items())) == [2, 1, 4, 3, 5])
        // Dropped on one of themselves.
        #expect(numbers(apply(CueListOrderEngine.moving([ids[0], ids[2]], to: .before(ids[2]), in: items()), to: items())) == [2, 1, 3, 4, 5])
    }

    @Test("A move that changes nothing saves nothing")
    func noChange() {
        #expect(CueListOrderEngine.moving([ids[0]], to: .before(ids[1]), in: items()) == nil)
        #expect(CueListOrderEngine.moving([ids[0]], to: .after(ids[0]), in: items()) == nil)
        #expect(CueListOrderEngine.moving([UUID()], to: .after(ids[0]), in: items()) == nil)
        #expect(CueListOrderEngine.moving([ids[0]], to: .after(UUID()), in: items()) == nil)
        #expect(CueListOrderEngine.moving(Set(ids), to: .after(ids[0]), in: items()) == nil)
    }

    @Test("A new line comes after the one before it, and both halves of a split stay together")
    func newRows() {
        // 3 was moved to the top. 4 is new.
        #expect(numbers(items([2, 3, 1, 0, 4])) == [3, 4, 1, 2, 5])
        // A new first line has nothing before it.
        #expect(numbers(items([0, 2, 1, 3, 4])) == [1, 3, 2, 4, 5])
        // 2 and 3 were one cue.
        #expect(numbers(items([1, 4, 4, 2, 3])) == [1, 4, 5, 2, 3])
    }
}
