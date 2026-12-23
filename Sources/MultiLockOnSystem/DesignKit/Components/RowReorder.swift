import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18b Drag to reorder

/// Moves rows of a scrolling list by a handle. Only the handle starts a drag, so the text fields and buttons of a row keep
/// working. The list decides what a move means. This only knows where the rows are and where the pointer is.
@Observable
final class RowReorder {
    /// The rows being dragged. Empty at any other time.
    private(set) var dragged: Set<UUID> = []
    /// The gap the rows go to when the mouse button is released.
    private(set) var destination: CueListDestination?
    /// The pointer in the window, measured from its top left corner like SwiftUI's global space.
    private(set) var pointer: CGPoint?
    private(set) var title = ""

    /// The rows to drop between, in the order on screen, also those that a lazy list has not made yet.
    @ObservationIgnored private var rows: [UUID] = []
    @ObservationIgnored private var markers: [UUID: WeakView] = [:]

    enum Outcome: Equatable {
        case click
        case cancelled
        case moved(CueListDestination)
    }

    private struct WeakView {
        weak var view: NSView?
    }

    func register(_ view: NSView, for id: UUID) { markers[id] = WeakView(view: view) }

    func unregister(_ view: NSView, for id: UUID) {
        if markers[id]?.view === view { markers[id] = nil }
    }

    /// Follows the mouse until its button is released. The loop owns the drag, so it goes on when the row it started from
    /// scrolls out of the list. Escape ends it without a move.
    func track(_ down: NSEvent, from handle: NSView, moving ids: Set<UUID>, among rows: [UUID], title: String) -> Outcome {
        guard let window = handle.window else { return .cancelled }
        NSEvent.startPeriodicEvents(afterDelay: 0.1, withPeriod: 1 / 60)
        defer { NSEvent.stopPeriodicEvents() }
        return track(down, from: handle, moving: ids, among: rows, title: title) {
            window.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp, .keyDown, .periodic], until: .distantFuture, inMode: .eventTracking, dequeue: true
            )
        }
    }

    func track(
        _ down: NSEvent, from handle: NSView, moving ids: Set<UUID>, among rows: [UUID], title: String, events nextEvent: () -> NSEvent?
    ) -> Outcome {
        let window = handle.window, scrollView = handle.enclosingScrollView, start = down.locationInWindow
        self.rows = rows
        var point = start
        defer {
            if !dragged.isEmpty { NSCursor.pop() }
            dragged = []
            destination = nil
            pointer = nil
        }
        while let event = nextEvent() {
            switch event.type {
            case .leftMouseUp:
                guard !dragged.isEmpty else { return .click }
                follow(event.locationInWindow, in: window)
                return destination.map(Outcome.moved) ?? .cancelled
            case .keyDown where event.keyCode == 53:
                return .cancelled
            case .leftMouseDragged:
                point = event.locationInWindow
                if dragged.isEmpty {
                    guard hypot(point.x - start.x, point.y - start.y) >= 4 else { continue }
                    dragged = ids
                    self.title = title
                    NSCursor.closedHand.push()
                }
                follow(point, in: window)
            case .periodic where !dragged.isEmpty:
                if let scrollView, Self.scroll(scrollView, toward: point) { follow(point, in: window) }
            default:
                continue
            }
        }
        return .cancelled
    }

    private func follow(_ point: NSPoint, in window: NSWindow?) {
        // The list's scroll view reaches under the sidebar, so only the window knows where the pointer is on the page.
        pointer = window?.contentView.map { CGPoint(x: point.x, y: $0.bounds.height - point.y) }
        let next = gap(at: point)
        if destination != next { destination = next }
    }

    /// The gap under a point in the window. Nil where the dragged rows already are.
    func gap(at point: NSPoint) -> CueListDestination? {
        let places = Dictionary(rows.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let shown = markers.compactMap { id, marker -> (place: Int, middle: CGFloat)? in
            guard let place = places[id], let view = marker.view, view.window != nil else { return nil }
            return (place, view.convert(view.bounds, to: nil).midY)
        }.sorted { $0.place < $1.place }
        guard let last = shown.last else { return nil }
        // Window coordinates grow upward.
        let place = shown.first { $0.middle < point.y }?.place ?? last.place + 1
        let above = place > 0 ? rows[place - 1] : nil, below = place < rows.count ? rows[place] : nil
        if dragged.count == 1, [above, below].contains(where: { $0.map(dragged.contains) == true }) { return nil }
        return below.map(CueListDestination.before) ?? above.map(CueListDestination.after)
    }

    /// Scrolls while the pointer is near the top or bottom edge, faster the closer it gets. Returns whether anything moved.
    private static func scroll(_ scrollView: NSScrollView, toward point: NSPoint) -> Bool {
        let clip = scrollView.contentView, edge = LayoutMetric.dragScrollEdge
        let y = scrollView.convert(point, from: nil).y, height = scrollView.bounds.height
        let distance = scrollView.isFlipped ? y : height - y
        let step = distance < edge ? (distance - edge) / 4 : distance > height - edge ? (distance - height + edge) / 4 : 0
        guard step != 0 else { return false }
        var bounds = clip.bounds
        bounds.origin.y += (clip.isFlipped ? 1 : -1) * min(max(step, -edge), edge)
        let target = clip.constrainBoundsRect(bounds).origin
        guard target != clip.bounds.origin else { return false }
        clip.scroll(to: target)
        scrollView.reflectScrolledClipView(clip)
        return true
    }
}

/// The handle that moves a line of STT Compare. Without a mouse, **Move Up** and **Move Down** do the same.
struct RowHandle: View {
    let id: UUID
    let label: String
    let title: String
    let reorder: RowReorder
    /// The rows that move together: the selection when this row is part of it.
    let moving: @MainActor () -> Set<UUID>
    /// The rows this one can go between, in the order on screen.
    let rows: @MainActor () -> [UUID]
    /// A click, with the ⌘ or ⇧ it was made with.
    let select: @MainActor (NSEvent.ModifierFlags) -> Void
    let move: @MainActor (Set<UUID>, CueListDestination) -> Void
    let step: @MainActor (Int) -> Void

    static let help = "Drag this handle to move the line in the list, for example next to the line to combine it with. Times never change. Move Up (⌥⌘[) and Move Down (⌥⌘]) do the same"

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(width: Space.xxl, height: LayoutMetric.rowActionSize)
            .overlay { MouseArea(handle: self) }
            .help(Self.help)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAction(named: "Move Up") { step(-1) }
            .accessibilityAction(named: "Move Down") { step(1) }
    }

    fileprivate func mouseDown(_ event: NSEvent, in view: HandleView) {
        let ids = moving(), title = ids.count > 1 ? "\(ids.count) lines" : title
        let outcome = if let events = view.events {
            reorder.track(event, from: view, moving: ids, among: rows(), title: title, events: events)
        } else {
            reorder.track(event, from: view, moving: ids, among: rows(), title: title)
        }
        switch outcome {
        case .click: select(event.modifierFlags)
        case .moved(let destination): move(ids, destination)
        case .cancelled: break
        }
    }

    private struct MouseArea: NSViewRepresentable {
        let handle: RowHandle

        func makeNSView(context: Context) -> HandleView { HandleView() }
        func updateNSView(_ view: HandleView, context: Context) { view.handle = handle }
    }

    final class HandleView: NSView {
        fileprivate var handle: RowHandle?
        var rowID: UUID? { handle?.id }
        /// The events of a drag in tests, where AppKit's own event loop cannot run.
        var events: (() -> NSEvent?)?

        override func mouseDown(with event: NSEvent) { handle?.mouseDown(event, in: self) }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        override var mouseDownCanMoveWindow: Bool { false }
    }
}

extension View {
    /// Makes a view one row that a `RowHandle` can move. `spacing` is the gap between rows, where the drop line shows.
    func reorderRow(_ id: UUID, in reorder: RowReorder, spacing: CGFloat) -> some View {
        modifier(ReorderRow(id: id, reorder: reorder, spacing: spacing))
    }

    /// Names the dragged rows beside the pointer. Belongs on the `ScrollView`.
    func reorderPointer(_ reorder: RowReorder) -> some View {
        overlay(alignment: .topLeading) { ReorderPointer(reorder: reorder) }
    }
}

private struct ReorderRow: ViewModifier {
    let id: UUID
    let reorder: RowReorder
    let spacing: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(reorder.dragged.contains(id) ? 0.4 : 1)
            .background { Marker(id: id, reorder: reorder) }
            .overlay(alignment: reorder.destination == .after(id) ? .bottom : .top) {
                if reorder.destination == .before(id) || reorder.destination == .after(id) {
                    Capsule()
                        .fill(Palette.accent)
                        .frame(height: 4)
                        .padding(reorder.destination == .before(id) ? .top : .bottom, -(spacing + 4) / 2)
                        .accessibilityHidden(true)
                }
            }
    }

    private struct Marker: NSViewRepresentable {
        let id: UUID
        let reorder: RowReorder

        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) {
            context.coordinator.attach(view, id: id, reorder: reorder)
        }
        static func dismantleNSView(_ view: NSView, coordinator: Registration) { coordinator.detach(view) }
        func makeCoordinator() -> Registration { Registration() }
    }

    final class Registration {
        private var current: (id: UUID, reorder: RowReorder)?

        func attach(_ view: NSView, id: UUID, reorder: RowReorder) {
            if let current, current.id != id || current.reorder !== reorder { detach(view) }
            current = (id, reorder)
            reorder.register(view, for: id)
        }

        func detach(_ view: NSView) {
            if let current { current.reorder.unregister(view, for: current.id) }
            current = nil
        }
    }
}

private struct ReorderPointer: View {
    let reorder: RowReorder

    var body: some View {
        GeometryReader { proxy in
            if let pointer = reorder.pointer {
                let page = proxy.frame(in: .global).origin
                let place = CGSize(width: (pointer.x - page.x).rounded() + Space.lg, height: (pointer.y - page.y).rounded() + Space.sm)
                Label(reorder.title, systemImage: "line.3.horizontal")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, Space.xs)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.accent, lineWidth: 1))
                    .frame(maxWidth: LayoutMetric.sheetCompact, alignment: .leading)
                    .fixedSize()
                    .gridProbe("drag-label", area: "", edge: "=drag-label")
                    .offset(place) // grid: ok follows the pointer
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
