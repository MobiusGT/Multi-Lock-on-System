import Foundation

/// Lines picked together as in Finder. Empty while only the active line is selected.
///
/// The active line is the anchor. A plain click and a ⌘-click move it, and a ⇧-click leaves it where it is, so the next
/// ⇧-click starts from the same line again.
public struct LineSelection: Equatable, Sendable {
    public enum Modifier: Equatable, Sendable {
        /// A plain click: this line only.
        case none
        /// ⇧: every line from the anchor to this one.
        case range
        /// ⌘: this line in or out, and no other.
        case toggle
    }

    public private(set) var ids: Set<UUID> = []
    /// Lines picked with ⌘ before the anchor moved to the last one. A ⇧-click keeps them.
    private var kept: Set<UUID> = []

    public init() {}

    /// Applies a click on `id` and returns the line that is active afterwards. `order` lists the lines as they are shown.
    public mutating func click(_ id: UUID, active: UUID?, order: [UUID], modifier: Modifier = .none) -> UUID {
        switch modifier {
        case .range:
            guard let active, let from = order.firstIndex(of: active), let to = order.firstIndex(of: id) else { break }
            let picked = kept.union(order[min(from, to)...max(from, to)])
            ids = picked.count > 1 ? picked : []
            return active
        case .toggle:
            guard let active else { break }
            var picked = ids.isEmpty ? [active] : ids
            if picked.remove(id) == nil { picked.insert(id) }
            ids = picked.count > 1 ? picked : []
            kept = ids
            return picked.contains(id) ? id : picked.contains(active) ? active : order.first(where: picked.contains) ?? id
        case .none:
            break
        }
        self = LineSelection()
        return id
    }
}
