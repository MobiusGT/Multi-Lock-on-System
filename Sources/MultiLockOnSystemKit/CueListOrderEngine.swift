import Foundation

// MARK: - 18b Manual row order in STT Compare

/// One row of the list. Its times are only read, so moving a row can never change them.
public struct CueListItem: Equatable, Identifiable, Sendable {
    public var id: UUID
    /// The cue number, which follows time.
    public var index: Int
    public var startMs: Int
    /// The saved place in the list. 0 means automatic: in the order of the cue numbers.
    public var order: Int

    public init(id: UUID, index: Int, startMs: Int, order: Int = 0) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.order = order
    }
}

/// Where moved rows go.
public enum CueListDestination: Equatable, Sendable {
    case before(UUID)
    case after(UUID)
}

/// The order of STT Compare's rows. Dragging, **Move Up** and **Move Down** all go through `moving`.
public enum CueListOrderEngine {
    /// Rows with a saved place come in that order, and rows that share one by number. A row without a place, such as a new
    /// line, comes right after the row with the number before it.
    public static func ordered(_ items: [CueListItem]) -> [UUID] {
        let byNumber = items.sorted(by: isEarlier)
        var result = byNumber.filter { $0.order > 0 }.sorted { $0.order != $1.order ? $0.order < $1.order : isEarlier($0, $1) }.map(\.id)
        guard !result.isEmpty else { return byNumber.map(\.id) }
        for (offset, item) in byNumber.enumerated() where item.order <= 0 {
            let previous = offset == 0 ? nil : result.firstIndex(of: byNumber[offset - 1].id)
            result.insert(item.id, at: previous.map { $0 + 1 } ?? 0)
        }
        return result
    }

    /// The new place of every row, starting at 1. Nil when nothing moves.
    public static func moving(_ ids: Set<UUID>, to destination: CueListDestination, in items: [CueListItem]) -> [UUID: Int]? {
        let current = ordered(items)
        let moved = current.filter(ids.contains)
        var target: UUID
        var isAfter: Bool
        switch destination {
        case .before(let id): (target, isAfter) = (id, false)
        case .after(let id): (target, isAfter) = (id, true)
        }
        guard !moved.isEmpty, let start = current.firstIndex(of: target) else { return nil }
        // Next to a row that moves along, the place is the closest row that stays.
        if ids.contains(target) {
            if let next = current[start...].first(where: { !ids.contains($0) }) {
                (target, isAfter) = (next, false)
            } else if let previous = current[..<start].last(where: { !ids.contains($0) }) {
                (target, isAfter) = (previous, true)
            } else {
                return nil
            }
        }
        var result = current.filter { !ids.contains($0) }
        guard let place = result.firstIndex(of: target) else { return nil }
        result.insert(contentsOf: moved, at: isAfter ? place + 1 : place)
        guard result != current else { return nil }
        return Dictionary(uniqueKeysWithValues: result.enumerated().map { ($1, $0 + 1) })
    }

    private static func isEarlier(_ lhs: CueListItem, _ rhs: CueListItem) -> Bool {
        if lhs.index != rhs.index { return lhs.index < rhs.index }
        if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
