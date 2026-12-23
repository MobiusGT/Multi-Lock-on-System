import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// Lines are named 1…8 here, and `active` is the anchor, as on the page.
@Suite("18d Selecting lines as in Finder")
struct LineSelectionTests {
    private static let order = (1...8).map { _ in UUID() }

    private struct Clicks {
        var selection = LineSelection()
        var active: UUID?

        mutating func click(_ line: Int, _ modifier: LineSelection.Modifier = .none, shown: [UUID] = order) {
            active = selection.click(order[line - 1], active: active, order: shown, modifier: modifier)
        }

        /// The selected lines. Only the active one while nothing else is picked.
        var lines: [Int] {
            let ids = selection.ids.isEmpty ? Set([active].compactMap(\.self)) : selection.ids
            return order.indices.filter { ids.contains(order[$0]) }.map { $0 + 1 }
        }
        var anchor: Int? { active.flatMap(order.firstIndex(of:)).map { $0 + 1 } }
    }

    @Test("A plain click selects only that line and is the new anchor")
    func plainClick() {
        var clicks = Clicks()
        clicks.click(3)
        #expect(clicks.lines == [3] && clicks.anchor == 3 && clicks.selection.ids.isEmpty)
        clicks.click(5, .range)
        clicks.click(8, .toggle)
        clicks.click(2)
        #expect(clicks.lines == [2] && clicks.anchor == 2 && clicks.selection == LineSelection())
    }

    @Test("A ⇧-click takes every line from the anchor on, both ways, and the next one starts at the same anchor")
    func ranges() {
        var clicks = Clicks()
        clicks.click(3)
        clicks.click(6, .range)
        #expect(clicks.lines == [3, 4, 5, 6] && clicks.anchor == 3)
        clicks.click(1, .range)
        #expect(clicks.lines == [1, 2, 3] && clicks.anchor == 3)
        clicks.click(4, .range)
        #expect(clicks.lines == [3, 4])
        clicks.click(3, .range)
        #expect(clicks.lines == [3] && clicks.selection.ids.isEmpty)
    }

    @Test("A ⌘-click adds or removes one line and leaves the others alone")
    func toggles() {
        var clicks = Clicks()
        clicks.click(1)
        clicks.click(3, .toggle)
        #expect(clicks.lines == [1, 3] && clicks.anchor == 3)
        clicks.click(7, .toggle)
        clicks.click(3, .toggle)
        #expect(clicks.lines == [1, 7] && [1, 7].contains(clicks.anchor), "The anchor is always a selected line")
        clicks.click(7, .toggle)
        #expect(clicks.lines == [1] && clicks.selection.ids.isEmpty && clicks.anchor == 1)
    }

    @Test("⌘ and ⇧ mix: the range starts at the line picked last, and lines picked before stay")
    func mixes() {
        var clicks = Clicks()
        clicks.click(1)
        clicks.click(4, .toggle)
        clicks.click(6, .range)
        #expect(clicks.lines == [1, 4, 5, 6] && clicks.anchor == 4)
        clicks.click(5, .toggle)
        #expect(clicks.lines == [1, 4, 6])
        clicks.click(8, .toggle)
        clicks.click(7, .range)
        #expect(clicks.lines == [1, 4, 6, 7, 8] && clicks.anchor == 8)
    }

    @Test("A range follows the order on screen, also after lines were moved or hidden")
    func followsOrder() {
        let o = Self.order, shown = [o[4], o[0], o[2], o[1]]
        var clicks = Clicks()
        clicks.click(5, shown: shown)
        clicks.click(3, .range, shown: shown)
        #expect(clicks.lines == [1, 3, 5])
        // The anchor is behind a filter, so the click is a plain one.
        clicks.click(8, shown: o)
        clicks.click(1, .range, shown: shown)
        #expect(clicks.lines == [1] && clicks.anchor == 1)
        var first = Clicks()
        first.click(2, .toggle)
        #expect(first.lines == [2], "Without an anchor there is nothing to add to")
    }
}
