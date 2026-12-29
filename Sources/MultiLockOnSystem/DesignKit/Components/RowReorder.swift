import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18b Drag to reorder

/// Moves rows of a scrolling list by a handle. Only the handle starts a drag, so the text fields and buttons of a row keep
/// working. The list decides what a move means. This only knows where the rows are and where the pointer is.
///
/// 18d: the whole row lifts and follows the pointer, and the rows it passes slide out of its way, so the list shows the new
/// order before the mouse button is released. The rows only look moved: their places in the list stay as they are until
/// then, which keeps the measuring steady while they slide.
@Observable
final class RowReorder {
    /// The rows being dragged. Empty at any other time.
    private(set) var dragged: Set<UUID> = []
    /// The row whose handle was grabbed. Its picture follows the pointer, and the row itself is hidden until it has settled.
    private(set) var lead: UUID?
    /// How many rows are above the place the lifted row would go to, counted in `rows`. Its own place while nothing moves.
    private(set) var gap: Int?
    /// The lifted row and the room that is open for it, in the window, measured from its top left corner like SwiftUI's
    /// global space.
    private(set) var card = CGRect.zero
    private(set) var slot = CGRect.zero
    @ObservationIgnored private(set) var picture: NSImage?
    /// The mouse button was released, and the row goes down.
    private(set) var isLanding = false

    /// The rows to drop between, in the order on screen, also those that a lazy list has not made yet.
    @ObservationIgnored private var rows: [UUID] = []
    @ObservationIgnored private var places: [UUID: Int] = [:]
    /// While the page changes from cards to the table, a row is there twice.
    @ObservationIgnored private var markers: [UUID: [WeakView]] = [:]
    /// The gap between two rows of the list.
    @ObservationIgnored var spacing: CGFloat = 0
    /// How rows slide. Nil under Reduce Motion.
    @ObservationIgnored var animation: Animation?
    @ObservationIgnored private var settling: Task<Void, Never>?

    enum Outcome: Equatable {
        case click
        case cancelled
        case moved(CueListDestination)
    }

    private struct WeakView {
        weak var view: NSView?
    }

    func register(_ view: NSView, for id: UUID) {
        if markers[id]?.contains(where: { $0.view === view }) != true { markers[id, default: []].append(WeakView(view: view)) }
    }

    func unregister(_ view: NSView, for id: UUID) {
        markers[id]?.removeAll { $0.view == nil || $0.view === view }
        if markers[id]?.isEmpty == true { markers[id] = nil }
    }

    private func marker(of id: UUID) -> NSView? { markers[id]?.last { $0.view?.window != nil }?.view }

    /// Where the dragged rows go when the mouse button is released. Nil when a single row is over its own place.
    var destination: CueListDestination? {
        guard let gap, let lead, let last = rows.last, dragged.count > 1 || gap != places[lead] else { return nil }
        return gap < rows.count ? .before(rows[gap]) : .after(last)
    }

    /// How far a row makes room for the lifted one.
    func shift(of id: UUID) -> CGFloat {
        guard let gap, let lead, let home = places[lead], let place = places[id], place != home else { return 0 }
        let room = card.height + spacing
        if place > home, place < gap { return -room }
        return place < home && place >= gap ? room : 0
    }

    // MARK: The drag

    /// Follows the mouse until its button is released. The loop owns the drag, so it goes on when the row it started from
    /// scrolls out of the list. Escape ends it without a move.
    func track(_ down: NSEvent, from handle: NSView, of lead: UUID, moving ids: Set<UUID>, among rows: [UUID]) -> Outcome {
        guard let window = handle.window else { return .cancelled }
        NSEvent.startPeriodicEvents(afterDelay: 0.1, withPeriod: 1 / 60)
        defer { NSEvent.stopPeriodicEvents() }
        return track(down, from: handle, of: lead, moving: ids, among: rows) {
            window.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp, .keyDown, .periodic], until: .distantFuture, inMode: .eventTracking, dequeue: true
            )
        }
    }

    /// After `.moved`, the caller changes the list and calls `settle(didMove:)`.
    func track(
        _ down: NSEvent, from handle: NSView, of lead: UUID, moving ids: Set<UUID>, among rows: [UUID], events nextEvent: () -> NSEvent?
    ) -> Outcome {
        let window = handle.window, scrollView = handle.enclosingScrollView, start = down.locationInWindow
        finish()
        self.rows = rows
        places = Dictionary(rows.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        guard let home = frame(of: lead) else { return .cancelled }
        /// From the top of the row to the pointer.
        let grip = top(of: start, in: window) - home.minY
        var point = start
        defer { if !dragged.isEmpty { NSCursor.pop() } }
        while let event = nextEvent() {
            switch event.type {
            case .leftMouseUp:
                guard !dragged.isEmpty else { return .click }
                follow(event.locationInWindow, grip: grip, in: window)
                if let destination { return .moved(destination) }
                settle(didMove: false)
                return .cancelled
            case .keyDown where event.keyCode == 53:
                if !dragged.isEmpty { settle(didMove: false) }
                return .cancelled
            case .leftMouseDragged:
                point = event.locationInWindow
                if dragged.isEmpty {
                    guard hypot(point.x - start.x, point.y - start.y) >= 4 else { continue }
                    lift(lead, with: ids, at: home, in: scrollView?.documentView ?? window?.contentView)
                    NSCursor.closedHand.push()
                }
                follow(point, grip: grip, in: window)
            case .periodic where !dragged.isEmpty:
                if let scrollView, Self.scroll(scrollView, toward: point) { follow(point, grip: grip, in: window) }
            default:
                continue
            }
        }
        if !dragged.isEmpty { settle(didMove: false) }
        return .cancelled
    }

    private func lift(_ id: UUID, with ids: Set<UUID>, at home: CGRect, in list: NSView?) {
        if let list, let row = marker(of: id) {
            let frame = row.convert(row.bounds, to: list)
            if let image = list.bitmapImageRepForCachingDisplay(in: frame) {
                list.cacheDisplay(in: frame, to: image)
                picture = NSImage(size: frame.size)
                picture?.addRepresentation(image)
            }
        }
        (card, slot, gap) = (home, home, places[id])
        lead = id
        dragged = ids
    }

    private func follow(_ point: NSPoint, grip: CGFloat, in window: NSWindow?) {
        card.origin.y = top(of: point, in: window) - grip
        guard let (next, top) = place(forTop: card.minY) else { return }
        if next == gap {
            slot.origin.y = top
        } else {
            withAnimation(animation) {
                gap = next
                slot.origin.y = top
            }
        }
    }

    /// The gap closest to a lifted row whose top edge is at `top`, and the top of the room there. The lifted row passes another
    /// one when it covers half of it.
    private func place(forTop top: CGFloat) -> (gap: Int, top: CGFloat)? {
        guard let lead, let home = places[lead] else { return nil }
        // Where the rows would be without the lifted one.
        let shown = markers.keys.compactMap { id -> (place: Int, frame: CGRect)? in
            guard id != lead, let place = places[id], let frame = frame(of: id) else { return nil }
            return (place, frame.offsetBy(dx: 0, dy: place > home ? -(card.height + spacing) : 0))
        }.sorted { $0.place < $1.place }
        guard let last = shown.last else { return (home, slot.minY) }
        guard let next = shown.first(where: { top <= $0.frame.midY }) else {
            return (last.place == home - 1 ? home : last.place + 1, last.frame.maxY + spacing)
        }
        return (next.place == home + 1 ? home : next.place, next.frame.minY)
    }

    /// Where a row is in the list, whether or not it looks moved. Nil for a row that a lazy list has not made.
    private func frame(of id: UUID) -> CGRect? {
        guard let view = marker(of: id), let window = view.window else { return nil }
        let frame = view.convert(view.bounds, to: nil)
        return CGRect(x: frame.minX, y: top(of: CGPoint(x: 0, y: frame.maxY), in: window), width: frame.width, height: frame.height)
    }

    /// The distance from the top of the window. Window coordinates grow upward.
    private func top(of point: CGPoint, in window: NSWindow?) -> CGFloat { (window?.contentView?.bounds.height ?? 0) - point.y }

    // MARK: The end of a drag

    /// Lets the lifted row down into the room that is open for it, or back to where it came from. The rows around it keep their
    /// places until the list has its new order.
    func settle(didMove: Bool) {
        guard let lead, let home = places[lead] else { return }
        let landing = landing(from: home)
        withAnimation(animation) {
            isLanding = true
            if didMove {
                slot.origin.y = landing
            } else {
                gap = home
                slot = frame(of: lead) ?? slot
                dragged = []
            }
            card = slot
        }
        settling?.cancel()
        // The row itself shows again once the picture has arrived, and never before the list has its new order.
        settling = Task { [isInstant = animation == nil && !didMove] in
            if !isInstant { try? await Task.sleep(for: .milliseconds(320)) }
            if !Task.isCancelled { finish() }
        }
    }

    /// Where the lifted row ends up. The others that move along leave their places above the room, and those that come before
    /// it in the list go into the room first.
    private func landing(from home: Int) -> CGFloat {
        dragged.reduce(into: slot.minY) { top, id in
            guard let place = places[id], let gap, place != home else { return }
            let height = (frame(of: id)?.height ?? card.height) + spacing
            if place < gap { top -= height }
            if place < home { top += height }
        }
    }

    /// Changes the list to its new order. From then on no row has to look moved. For one row the two cancel out, so nothing on
    /// screen moves. Several rows spread out from the deck.
    func whileLanding(_ changeList: () -> Void) {
        guard lead != nil, settling != nil, gap != nil else { return changeList() }
        withAnimation(dragged.count > 1 ? animation : nil) {
            changeList()
            gap = nil
            dragged = []
        }
    }

    private func finish() {
        settling?.cancel()
        settling = nil
        guard lead != nil else { return }
        dragged = []
        gap = nil
        lead = nil
        picture = nil
        isLanding = false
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let id: UUID
    let label: String
    let reorder: RowReorder
    /// The gap between two rows of the list.
    let spacing: CGFloat
    var height = LayoutMetric.rowActionSize
    /// The rows that move together: the selection when this row is part of it.
    let moving: @MainActor () -> Set<UUID>
    /// The rows this one can go between, in the order on screen.
    let rows: @MainActor () -> [UUID]
    /// A click, with the ⌘ or ⇧ it was made with.
    let select: @MainActor (NSEvent.ModifierFlags) -> Void
    /// Returns whether the list got another order.
    let move: @MainActor (Set<UUID>, CueListDestination) -> Bool
    let step: @MainActor (Int) -> Void

    static let help = "Drag it to move the line in the list, for example next to the line to combine it with. A selected line takes the whole selection along. Times never change. Move Up (⌥⌘[) and Move Down (⌥⌘]) do the same"

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .font(.callout.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(width: Space.xxl, height: height)
            .overlay { RowGrip(handle: self) }
            .help(Self.help)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAction(named: "Move Up") { step(-1) }
            .accessibilityAction(named: "Move Down") { step(1) }
    }

    fileprivate func mouseDown(_ event: NSEvent, in view: HandleView, open: (@MainActor () -> Void)?) {
        // The row can move while the mouse button is down.
        let place = view.convert(event.locationInWindow, from: nil).x
        let ids = moving()
        reorder.spacing = spacing
        reorder.animation = KitMotion.snappy.animation(reduceMotion: reduceMotion)
        let outcome = if let events = view.events {
            reorder.track(event, from: view, of: id, moving: ids, among: rows(), events: events)
        } else {
            reorder.track(event, from: view, of: id, moving: ids, among: rows())
        }
        switch outcome {
        case .click:
            let isPlain = event.modifierFlags.isDisjoint(with: [.shift, .command])
            // The first click has selected the line already.
            if let open, isPlain, event.clickCount == 2 {
                open()
            } else if let column = view.textColumn, isPlain, place >= column.inset {
                column.click(event.locationInWindow)
            } else {
                select(event.modifierFlags)
            }
        case .moved(let destination): reorder.settle(didMove: move(ids, destination))
        case .cancelled: break
        }
    }

    final class HandleView: NSView, NSViewToolTipOwner {
        fileprivate var handle: RowHandle?
        /// What a double-click does. Only a grip over a whole row has it.
        fileprivate var open: (@MainActor () -> Void)?
        fileprivate var hasHand = true
        /// 19c: the text of the row, which may be cut off.
        fileprivate var textColumn: RowGrip.TextColumn?
        var rowID: UUID? { handle?.id }
        /// The events of a drag in tests, where AppKit's own event loop cannot run.
        var events: (() -> NSEvent?)?

        override func mouseDown(with event: NSEvent) { handle?.mouseDown(event, in: self, open: open) }
        /// Does what a double-click does, for snapshots.
        func openForTests() { open?() }
        override func resetCursorRects() {
            // 21v (S-187): the list resets the cursors when it rests.
            if (enclosingScrollView as? ReusedRowScrollView)?.rows.isLiveScrolling == true { return }
            guard hasHand else { return }
            addCursorRect(open == nil ? bounds : CGRect(x: 0, y: 0, width: Space.xxl + Space.sm, height: bounds.height), cursor: .openHand)
        }
        /// The text is looked up and measured only when the pointer rests on it, so a list that scrolls does nothing for it.
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            removeAllToolTips()
            if let textColumn, bounds.width > textColumn.inset {
                addToolTip(CGRect(x: textColumn.inset, y: 0, width: bounds.width - textColumn.inset, height: bounds.height), owner: self, userData: nil)
            }
        }
        func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
            textColumn.flatMap { $0.cutOff(bounds.width - $0.inset) } ?? ""
        }
        /// The menu belongs to the row below.
        override func menu(for event: NSEvent) -> NSMenu? {
            sequence(first: self as NSView, next: \.superview).dropFirst().lazy.compactMap { $0.menu(for: event) }.first
        }
        override var mouseDownCanMoveWindow: Bool { false }
    }
}

/// The part of a row that takes its clicks and drags: the handle, or the whole row where nothing else in it can be clicked.
struct RowGrip: NSViewRepresentable {
    let handle: RowHandle
    /// 18p: whether the pointer turns into a hand over it. Over a symbol inside of a row it does not.
    var hasHand = true
    var textColumn: TextColumn? = nil
    /// What a double-click on the row does.
    var open: (@MainActor () -> Void)? = nil

    /// 19c: the text of a row, from this distance to its left edge on.
    struct TextColumn {
        let inset: CGFloat
        /// Gets the width of the column, and answers with all of the text where the row cuts it off.
        let cutOff: @MainActor (_ width: CGFloat) -> String?
        /// 20s: a click on the text without ⇧ or ⌘, at this point of the window. It is no click when it turns into a drag.
        let click: @MainActor (NSPoint) -> Void
    }

    func makeNSView(context: Context) -> RowHandle.HandleView {
        let view = RowHandle.HandleView()
        view.textColumn = textColumn
        return view
    }
    func updateNSView(_ view: RowHandle.HandleView, context: Context) { (view.handle, view.open, view.hasHand) = (handle, open, hasHand) }
}

extension View {
    /// Makes a view one row that a `RowHandle` can move.
    func reorderRow(_ id: UUID, in reorder: RowReorder) -> some View {
        modifier(ReorderRow(id: id, reorder: reorder))
    }

    /// Shows the lifted row above the list and the room for it behind the rows. Belongs on the `ScrollView`. `radius` is that
    /// of a row.
    func liftsRows(of reorder: RowReorder, radius: CGFloat) -> some View {
        background { ReorderSlot(reorder: reorder, radius: radius) }
            .overlay { LiftedRow(reorder: reorder, radius: radius) }
    }
}

private struct ReorderRow: ViewModifier {
    let id: UUID
    let reorder: RowReorder

    func body(content: Content) -> some View {
        content
            // The lifted row is above the list. The others that move along wait, dimmed, where they are.
            .opacity(reorder.lead == id ? 0 : reorder.dragged.contains(id) ? 0.4 : 1)
            .offset(y: reorder.shift(of: id)) // grid: ok makes room for the lifted row
            // Behind the offset, so it stays where the list put the row.
            .background { Marker(id: id, reorder: reorder) }
    }

    private struct Marker: NSViewRepresentable {
        let id: UUID
        let reorder: RowReorder

        func makeNSView(context: Context) -> NSView { NSView() }
        func updateNSView(_ view: NSView, context: Context) { context.coordinator.attach(view, id: id, reorder: reorder) }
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

/// The room that is open for the lifted row.
private struct ReorderSlot: View {
    let reorder: RowReorder
    let radius: CGFloat

    var body: some View {
        GeometryReader { proxy in
            if reorder.lead != nil {
                let page = proxy.frame(in: .global).origin, slot = reorder.slot
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                shape.fill(Palette.accentSoft)
                    .strokeBorder(Palette.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [Space.xs, Space.xs]))
                    .frame(width: slot.width, height: slot.height)
                    .gridProbe("drag-slot", area: "", edge: "=drag-slot")
                    .offset(x: slot.minX - page.x, y: slot.minY - page.y) // grid: ok goes where the list has room
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}

/// The row under the pointer: its picture on an opaque card, a little larger, with a shadow. More than one row is a deck that
/// says how many there are.
private struct LiftedRow: View {
    let reorder: RowReorder
    let radius: CGFloat

    var body: some View {
        GeometryReader { proxy in
            if reorder.lead != nil {
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous), count = reorder.dragged.count
                Card(picture: reorder.picture, shape: shape, count: count, isLanding: reorder.isLanding)
                    .modifier(FollowsPointer(reorder: reorder, page: proxy.frame(in: .global)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Card: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        let picture: NSImage?
        let shape: RoundedRectangle
        let count: Int
        let isLanding: Bool
        @State private var hasRisen = false

        private var isLifted: Bool { hasRisen && !isLanding }

        var body: some View {
            ZStack {
                if let picture { Image(nsImage: picture).resizable() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Surface.canvas, in: shape)
            .overlay(shape.strokeBorder(Palette.accent, lineWidth: 2))
            .background {
                if count > 1 { sheet(at: Space.xs) }
            }
            .background {
                if count > 2 { sheet(at: Space.sm) }
            }
            .overlay(alignment: .topTrailing) {
                if count > 1 {
                    Label("\(count) lines", systemImage: "square.stack.fill")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Palette.onAccent)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, Space.xs)
                        .background(Palette.accent, in: Capsule())
                        .fixedSize()
                        .padding(Space.sm)
                }
            }
            .compositingGroup()
            .shadow(color: KitInk.scrim.opacity(0.4), radius: isLifted ? Space.md : 0, y: isLifted ? Space.xs : 0)
            .scaleEffect(isLifted ? 1.01 : 1)
            .gridProbe("drag-card", area: "", edge: "=drag-card")
            .onAppear { withAnimation(KitMotion.snappy.animation(reduceMotion: reduceMotion)) { hasRisen = true } }
        }

        /// The edge of another row in the deck.
        private func sheet(at depth: CGFloat) -> some View {
            shape.fill(Surface.canvas)
                .strokeBorder(Palette.accent.opacity(0.6), lineWidth: 1)
                .padding(.horizontal, depth)
                .padding(.bottom, -depth)
        }
    }

    /// Only this part changes while the pointer moves.
    private struct FollowsPointer: ViewModifier {
        let reorder: RowReorder
        let page: CGRect

        func body(content: Content) -> some View {
            let card = reorder.card
            // It stays on the page when the pointer leaves it.
            let top = min(max(card.minY, page.minY - Space.sm), max(page.minY, page.maxY - LayoutMetric.dragScrollEdge))
            content
                .frame(width: card.width, height: card.height)
                .offset(x: card.minX - page.minX, y: top - page.minY) // grid: ok follows the pointer
        }
    }
}
