import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 18h A long list that scrolls at 120 Hz

/// What a row shows. A line keeps the same object for as long as it is that line.
protocol ReusedLine: AnyObject { var uid: UUID { get } }

extension SubtitleCue: ReusedLine {}

/// The rows of Sub Review and Sub Compare, in an AppKit scroll view.
///
/// SwiftUI needs 40 ms and more to build a card with its 25 buttons, which is five frames at 120 Hz, but only a few milliseconds to
/// show another line in a card that is there already. So this list builds the rows that fit into the window with some above and
/// below, and from then on moves the ones that scrolled out to the other end. They never leave the window, because that would make
/// SwiftUI start over. A row goes on to its next line before it comes into sight, with one `RowPart` in each frame.
///
/// It is not an `NSTableView`, which would take the clicks, the focus and the arrow keys that belong to the rows and the page.
///
/// A row looks up everything but its line by itself, in objects that it observes. A change of the page never redraws the rows.
struct ReusedRowList<Line: ReusedLine, Row: View, Header: View>: View {
    let lines: [Line]
    let spacing: CGFloat
    /// The height of a row that was not measured yet.
    let estimatedHeight: CGFloat
    /// All rows have the estimated height, so none of them has to be measured.
    var hasFixedHeight = false
    /// How the work of a row is divided over its steps.
    var costs = RowCosts.even
    /// Above the first row.
    var topMargin = Space.md
    /// For the layout check of the snapshots.
    /// Nil where the view around the list marks its place on the grid.
    let probe: String?
    /// The line to bring into view, once.
    let reveal: CueReveal?
    let didReveal: @MainActor (CueReveal) -> Void
    /// Lets the rows slide along when the line to bring into view is near.
    var slidesToLines = false
    /// Which parts a line has. A row goes on to a line with the same ones if it can.
    let shape: @MainActor (Line) -> RowShape
    @ViewBuilder let header: Header
    @ViewBuilder let row: @MainActor (Line) -> Row
    @State private var place = ReusedRowPlace()

    /// A line that a filter hides stays where it is asked for until the list has it.
    private var target: CueReveal? { reveal.flatMap { reveal in lines.contains { $0.uid == reveal.uid } ? reveal : nil } }

    var body: some View {
        // A row that changes tells every view around it to measure itself again. What is in an overlay never decides the size of
        // the page, so the page stays out of it.
        Color.clear.overlay { ReusedRowArea(list: self, place: place) }
            .onChange(of: target, initial: true) {
                guard let target else { return }
                place.rows?.reveal(target, slides: slidesToLines)
                didReveal(target)
            }
    }
}

/// The rows of a list, for the view around them.
private final class ReusedRowPlace { weak var rows: ReusedRows? }

private struct ReusedRowArea<Line: ReusedLine, Row: View, Header: View>: NSViewRepresentable {
    let list: ReusedRowList<Line, Row, Header>
    let place: ReusedRowPlace

    func makeNSView(context: Context) -> ReusedRowScrollView {
        let hasHeader = Header.self != EmptyView.self
        let rows = ReusedRows(
            spacing: list.spacing, estimatedHeight: list.estimatedHeight, costs: list.costs, topMargin: list.topMargin, probe: list.probe,
            header: hasHeader ? NSHostingController(rootView: list.header) : nil,
            shape: { [shape = list.shape] in ($0 as? Line).map(shape) ?? [] }
        ) { [row = list.row, height = list.hasFixedHeight ? list.estimatedHeight : nil] in
            // The list has no other lines.
            HostedRow(line: $0, width: $1, fixedHeight: height) { row($0 as! Line) }
        }
        place.rows = rows
        return ReusedRowScrollView(rows: rows)
    }

    func updateNSView(_ view: ReusedRowScrollView, context: Context) {
        view.rows.show(list.lines, animates: context.transaction.animation != nil)
    }

    /// Always the room it is offered.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ReusedRowScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

/// A part of a row that is drawn again only when its value changes, so most buttons of a row do not notice that it went on to
/// another line. `content` must use nothing but its arguments, because it is not compared. `actions` always knows the line.
struct SteadyPart<Value: Equatable, Content: View>: View {
    private let part: Part

    init(_ value: Value, _ actions: LineActions, @ViewBuilder content: @escaping @MainActor (Value, LineActions) -> Content) {
        part = Part(value: value, actions: actions, content: content)
    }

    var body: some View { part.equatable() }

    private struct Part: View, Equatable {
        let value: Value
        let actions: LineActions
        let content: @MainActor (Value, LineActions) -> Content

        static func == (one: Self, other: Self) -> Bool { one.value == other.value && one.actions === other.actions }

        var body: some View { content(value, actions) }
    }
}

/// Which parts of a row have gone on to its line. A row that is not in sight takes one step in each frame, because all of it at once
/// takes longer than a frame, above all when the Mac saves power while little happens. The first step is the row itself.
@Observable
final class RowSteps {
    static let count = 9
    @ObservationIgnored fileprivate var done = count
    private let gates = (0...count).map { _ in Gate() }

    /// One for each step. With a single number, every step would draw all parts of the row again.
    @Observable
    fileprivate final class Gate { var isOpen = true }

    fileprivate func isDone(_ step: Int) -> Bool { gates[step].isOpen }

    func start(with first: Int) {
        done = first
        for (step, gate) in gates.enumerated() where gate.isOpen != (step <= first) { gate.isOpen = step <= first }
    }

    func takeNext() {
        guard done < Self.count else { return }
        done += 1
        gates[done].isOpen = true
    }
}

/// How long the main thread works for each step of a row, in milliseconds as measured with 460 lines. Only the relation between them
/// counts: every frame gets about the same work, and no frame gets two long steps.
nonisolated struct RowCosts {
    let steps: [Double]
    /// What a line with a part needs more in one of the steps.
    var extras: [(part: RowShape, step: Int, cost: Double)] = []

    var total: Double { steps.reduce(0, +) }

    func cost(of step: Int, for shape: RowShape) -> Double {
        extras.reduce(steps[step - 1]) { $1.step == step && shape.contains($1.part) ? $0 + $1.cost : $0 }
    }

    func total(for shape: RowShape) -> Double { extras.reduce(total) { shape.contains($1.part) ? $0 + $1.cost : $0 } }

    /// All steps take about as long as the others.
    static let even = RowCosts(steps: [3, 3, 1, 1, 4, 3, 3, 3, 3])
    /// The cards of **Detailed**. The fifth step has the text box.
    static let cards = RowCosts(
        steps: [2.4, 2.1, 0.4, 0.4, 2.4, 1.4, 0.5, 2.5, 1.1],
        extras: [(.warning, 5, 1), (.sign, 5, 2.2), (.sign, 7, 1.4), (.song, 7, 2.4), (.top, 7, 1.5), (.verified, 2, 0.9)]
    )
    /// The table of **Compact** has fewer parts.
    static let table = RowCosts(
        steps: [1.1, 0.6, 0, 0, 1.6, 0.3, 0.4, 0, 1.1],
        extras: [(.warning, 6, 0.4), (.sign, 5, 0.8), (.sign, 8, 1.1), (.song, 2, 0.6), (.song, 7, 1)]
    )
    /// A row of **Classic** has just one step.
    static let whole = RowCosts(steps: [1, 0, 0, 0, 0, 0, 0, 0, 0])
}

/// What a part of a row showed last. Changing it draws nothing.
private final class LastShown<Value> {
    var value: Value?
    var version = 0
}

/// A part of a row that keeps showing the line before until its step comes. Its content is one view: two would lie on top of each other.
struct RowPart<Content: View>: View {
    @Environment(RowSteps.self) private var steps: RowSteps?
    let step: Int
    @ViewBuilder let content: Content
    @State private var last = LastShown<Content>()

    private struct Version: View, Equatable {
        let version: Int
        let content: Content

        static func == (one: Self, other: Self) -> Bool { one.version == other.version }

        var body: some View { content }
    }

    var body: some View {
        if last.value == nil || steps?.isDone(step) ?? true {
            last.value = content
            last.version += 1
        }
        return Version(version: last.version, content: last.value ?? content).equatable()
    }
}

/// A part of a row that some lines have and others do not. It is built for the first line that has it. After that it stays while the
/// row shows a line without it, far beside the list, where the scroll view cuts it off: SwiftUI needs longer to build a badge or a
/// warning than to show the rest of the row, and throws away what has no opacity. Belongs in a `KeptStack` or a `WrappingRow`,
/// which leave no gap for it.
struct KeptPart<Value: Equatable, Content: View>: View {
    private let value: Value?
    private let actions: LineActions
    private let content: @MainActor (Value, LineActions) -> Content
    @State private var last = LastShown<Value>()

    init(_ value: Value?, _ actions: LineActions, @ViewBuilder content: @escaping @MainActor (Value, LineActions) -> Content) {
        (self.value, self.actions, self.content) = (value, actions, content)
    }

    var body: some View {
        let isAbsent = value == nil
        let _ = value.map { last.value = $0 }
        if let shown = last.value {
            Place(isAbsent: isAbsent) {
                SteadyPart(shown, actions, content: content)
                    .disabled(isAbsent)
                    .allowsHitTesting(!isAbsent)
                    .accessibilityHidden(isAbsent)
            }
        }
    }

    /// Takes no room for a line without the part. The part itself keeps its size, so there is nothing to do when it comes back.
    ///
    /// The size says so, and not a layout value for the stack around it: SwiftUI arranges a stack again only for a new size.
    private nonisolated struct Place: PlainLayout {
        let isAbsent: Bool

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            isAbsent ? .zero : subviews.first?.sizeThatFits(proposal) ?? .zero
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
            if isAbsent { subviews.first?.placeOutOfSight(proposal) } else { subviews.first?.place(at: bounds.origin, proposal: proposal) }
        }
    }
}

nonisolated extension LayoutSubview {
    /// Far beside everything that can be seen.
    func placeOutOfSight(_ proposal: ProposedViewSize) { place(at: CGPoint(x: -10_000, y: 0), proposal: proposal) }
}

/// A layout without lines of its own to align with. Otherwise, SwiftUI asks every view in it for them, through all of its levels and
/// several times for each change of a row.
nonisolated protocol PlainLayout: Layout {}

nonisolated extension PlainLayout {
    func explicitAlignment(
        of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGFloat? { nil }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) -> CGFloat? { nil }
}

/// A `VStack` with a leading edge that has no gap for a view without a height, such as a `KeptPart` without a value.
nonisolated struct KeptStack: PlainLayout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.init(width: proposal.width, height: nil)) }.filter { $0.height > 0 }
        return CGSize(
            width: sizes.map(\.width).max() ?? 0,
            height: sizes.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, sizes.count - 1))
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        let width = ProposedViewSize(width: bounds.width, height: nil)
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.minX, y: y), proposal: width)
            let height = subview.sizeThatFits(width).height
            if height > 0 { y += height + spacing }
        }
    }
}

/// Rounds the height of a row up to whole points, so a row that makes room for a dragged one moves exactly as far as the next row
/// is away.
nonisolated struct WholeHeight: PlainLayout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews.first?.sizeThatFits(proposal) ?? .zero
        return CGSize(width: size.width, height: size.height.rounded(.up))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: .init(width: bounds.width, height: proposal.height))
    }
}

/// The parts of a row that SwiftUI has to build or to throw away when the row goes on to a line that differs in them.
nonisolated struct RowShape: OptionSet {
    let rawValue: Int

    static let warning = RowShape(rawValue: 1 << 0)
    static let review = RowShape(rawValue: 1 << 1)
    static let sign = RowShape(rawValue: 1 << 2)
    static let transcripts = RowShape(rawValue: 1 << 3)
    static let song = RowShape(rawValue: 1 << 4)
    static let top = RowShape(rawValue: 1 << 5)
    static let verified = RowShape(rawValue: 1 << 6)
    static let reasons = RowShape(rawValue: 1 << 7)
    static let speaker = RowShape(rawValue: 1 << 8)
    /// A row that already is as tall as the next line needs keeps its size, which saves a layout.
    static let twoLines = RowShape(rawValue: 1 << 9)

    private static let large: RowShape = [.warning, .review, .sign, .transcripts]

    /// How much work it is to turn one into the other. The large parts have buttons.
    func distance(to other: RowShape) -> Int {
        let changes = symmetricDifference(other)
        return changes.rawValue.nonzeroBitCount + 3 * changes.intersection(Self.large).rawValue.nonzeroBitCount
    }
}

/// One row that can show any line.
protocol ReusedRow: AnyObject {
    var view: NSView { get }
    var line: any ReusedLine { get }
    /// How tall the line is at the width it was shown with.
    var height: CGFloat { get }
    /// Called with the new height when the row grows or shrinks by itself, as when someone types.
    var resized: ((CGFloat) -> Void)? { get set }
    /// Shows a line, or only the first step of it.
    func show(_ line: any ReusedLine, width: CGFloat, inSteps: Bool)
    /// Takes the next step and returns whether it was the last one.
    func takeStep() -> Bool
    var stepsDone: Int { get }
}

private final class HostedRow<Content: View>: ReusedRow {
    private struct Line: View {
        let line: any ReusedLine
        let width: CGFloat
        let steps: RowSteps
        let fixedHeight: CGFloat?
        let content: @MainActor (any ReusedLine) -> Content
        let resized: @MainActor (CGFloat) -> Void

        var body: some View {
            let content = content(line)
                .environment(steps)
                // Another line is not a change to animate.
                .transaction(value: line.uid) {
                    $0.animation = nil
                    $0.disablesAnimations = true
                }
            if let fixedHeight {
                content.frame(width: width, height: fixedHeight, alignment: .top)
            } else {
                content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resized($0) }
                .frame(width: width)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    /// 20o: a row that scrolls gets other insets from AppKit with every step, and SwiftUI then updates the whole row to find out that
    /// it does not use them. A row never lies under anything but the edge of the list.
    private final class Host: NSHostingView<Line> {
        override var safeAreaInsets: NSEdgeInsets { NSEdgeInsetsZero }

        // 21v (S-187): rows that pass under the pointer look up no help, cursor or hover. The list makes up for it when it rests.
        private var restsHover: Bool { (superview as? ReusedRows)?.isLiveScrolling == true }

        override func updateTrackingAreas() {
            guard let rows = superview as? ReusedRows, rows.isLiveScrolling else { return super.updateTrackingAreas() }
            rows.updateTrackingLater(of: self)
        }

        override func mouseEntered(with event: NSEvent) { if !restsHover { super.mouseEntered(with: event) } }
        override func mouseMoved(with event: NSEvent) { if !restsHover { super.mouseMoved(with: event) } }
        override func cursorUpdate(with event: NSEvent) { if !restsHover { super.cursorUpdate(with: event) } }
    }

    private(set) var line: any ReusedLine
    var resized: ((CGFloat) -> Void)?
    private let host: Host
    private let fixedHeight: CGFloat?
    private let steps = RowSteps()
    private let content: @MainActor (any ReusedLine) -> Content
    private var report: @MainActor (CGFloat) -> Void = { _ in }

    init(line: any ReusedLine, width: CGFloat, fixedHeight: CGFloat?, content: @escaping @MainActor (any ReusedLine) -> Content) {
        (self.line, self.fixedHeight, self.content) = (line, fixedHeight, content)
        host = Host(rootView: Line(line: line, width: width, steps: steps, fixedHeight: fixedHeight, content: content, resized: { _ in }))
        host.sizingOptions = fixedHeight == nil ? .intrinsicContentSize : []
        // A row under the toolbar has no use for its insets.
        host.safeAreaRegions = []
        report = { [weak self] in self?.resized?($0) }
        show(line, width: width, inSteps: false)
    }

    var view: NSView { host }
    var stepsDone: Int { steps.done }
    var height: CGFloat { fixedHeight ?? host.intrinsicContentSize.height.rounded(.up) }

    func show(_ line: any ReusedLine, width: CGFloat, inSteps: Bool) {
        self.line = line
        steps.start(with: inSteps ? 1 : RowSteps.count)
        host.rootView = Line(line: line, width: width, steps: steps, fixedHeight: fixedHeight, content: content, resized: report)
    }

    func takeStep() -> Bool {
        steps.takeNext()
        return steps.done == RowSteps.count
    }
}

final class ReusedRowScrollView: NSScrollView {
    let rows: ReusedRows

    init(rows: ReusedRows) {
        self.rows = rows
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        horizontalScrollElasticity = .none
        // The controls above the list are part of the page, so nothing covers its top.
        automaticallyAdjustsContentInsets = false
        contentView.postsBoundsChangedNotifications = true
        documentView = rows
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func tile() {
        super.tile()
        if documentView === rows { rows.clipResized() }
    }
}

/// The document of the list. It decides which rows exist and where they are.
final class ReusedRows: NSView {
    private let makeRow: (any ReusedLine, CGFloat) -> any ReusedRow
    private let shape: (any ReusedLine) -> RowShape
    private let header: NSViewController?
    private let probe: String?
    private let spacing: CGFloat
    private let estimatedHeight: CGFloat
    private let costs: RowCosts
    private let topMargin: CGFloat

    private var lines: [any ReusedLine] = []
    /// The IDs of the lines. Asking a line in the database for its ID takes much longer.
    private var ids: [UUID] = []
    private var places: [UUID: Int] = [:]
    private var stack = RowStackLayout()
    private var shown: [UUID: any ReusedRow] = [:]
    /// What the rows were built for or changed to last.
    private var shapes: [ObjectIdentifier: RowShape] = [:]
    /// Rows without a line, only while the list changes.
    private var spare: [any ReusedRow] = []
    /// Shown rows that were measured for another width.
    private var stale: Set<UUID> = []
    private var rowWidth: CGFloat = 0
    private var headerHeight: CGFloat = 0
    private var pending: CueReveal?
    /// The row that is on its way to its next line.
    private var changing: (any ReusedRow)?
    /// What the last frame had left for the next one, because a step can't be divided.
    private var saved = 0.0
    /// What the last lines needed.
    private var averageCost: Double
    private var isBusy = false
    private var lastOffset: CGFloat = 0
    private var isScrollingUp = false
    private var lastScroll = ContinuousClock.now
    private var preparing: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []
    /// The window can change while the list stays in its scroll view.
    private var windowObservers: [any NSObjectProtocol] = []
    private let owner = UUID()

    /// 21v (S-187): someone scrolls with a trackpad or a wheel right now, or did so a moment ago. Jumps and drags don't count.
    private(set) var isLiveScrolling = false
    /// AppKit announced the end of this scrolling. A wheel with notches only reports its single steps.
    private var hasLiveEnd = false
    private var resting: Task<Void, Never>?
    /// 20q (S-189): AppKit can leave out the end, such as when a sheet, another app or a Space takes the window away.
    private var watching: Task<Void, Never>?
    private var lastLiveStep = ContinuousClock.now
    private let waiting = NSHashTable<NSView>.weakObjects()
    /// How long the list rests before the row under the pointer gets its hover back.
    nonisolated static let hoverDelay = Duration.milliseconds(150)
    /// How long a scrolling without a step may miss its end before the rows get their hover back anyway.
    nonisolated static let endlessDelay = Duration.milliseconds(750)

    /// How many rows were built since the list opened. The rest of the time it uses them again.
    private(set) var builtCount = 0

    init(
        spacing: CGFloat, estimatedHeight: CGFloat, costs: RowCosts, topMargin: CGFloat, probe: String?, header: NSViewController?,
        shape: @escaping (any ReusedLine) -> RowShape, makeRow: @escaping (any ReusedLine, CGFloat) -> any ReusedRow
    ) {
        (self.spacing, self.estimatedHeight, self.probe, self.header) = (spacing, estimatedHeight, probe, header)
        (self.shape, self.makeRow, self.topMargin) = (shape, makeRow, topMargin)
        (self.costs, averageCost) = (costs, costs.total)
        super.init(frame: .zero)
        if let header { addSubview(header.view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override class var isCompatibleWithResponsiveScrolling: Bool { true }
    private var clip: NSClipView? { enclosingScrollView?.contentView }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        func observer(_ name: Notification.Name, _ object: AnyObject, _ action: @escaping @MainActor (ReusedRows) -> Void) -> any NSObjectProtocol {
            NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { if let self { action(self) } }
            }
        }
        if let window, windowObservers.isEmpty {
            windowObservers = [
                observer(NSWindow.didResignKeyNotification, window) { $0.restoreHover() },
                observer(NSApplication.didResignActiveNotification, NSApplication.shared) { $0.restoreHover() },
            ]
        }
        guard observers.isEmpty, let clip, let scrollView = enclosingScrollView else { return }
        func observe(_ name: Notification.Name, _ object: NSView, _ action: @escaping @MainActor (ReusedRows) -> Void) {
            observers.append(observer(name, object, action))
        }
        observe(NSView.boundsDidChangeNotification, clip) { $0.scrolled() }
        observe(NSScrollView.willStartLiveScrollNotification, scrollView) { $0.liveScrollStarted(hasEnd: true) }
        observe(NSScrollView.didLiveScrollNotification, scrollView) { $0.liveScrollStepped() }
        observe(NSScrollView.didEndLiveScrollNotification, scrollView) { $0.restoreHoverLater() }
    }

    override func removeFromSuperview() {
        super.removeFromSuperview()
        close()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        stopObservingWindow()
        if newWindow == nil { close() } else { restoreHover() }
    }

    private func stopObservingWindow() {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
    }

    isolated deinit {
        resting?.cancel()
        watching?.cancel()
        (observers + windowObservers).forEach(NotificationCenter.default.removeObserver)
    }

    private func close() {
        preparing?.cancel()
        preparing = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        stopObservingWindow()
        restoreHover()
        if let probe { GridProbes.shared.remove(kind: .probe, name: probe, owner: owner) }
    }

    /// Rows are used again in any order, and VoiceOver reads them from the top.
    override func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: subviews.sorted { $0.frame.minY < $1.frame.minY })
    }

    // MARK: Hover while scrolling

    private func liveScrollStarted(hasEnd: Bool) {
        (isLiveScrolling, hasLiveEnd) = (true, hasEnd)
        if hasEnd {
            resting?.cancel()
            resting = nil
            lastLiveStep = .now
            if watching == nil { watching = Task { [weak self] in await self?.watchForMissingEnd() } }
        } else {
            restoreHoverLater()
        }
    }

    /// Runs with every frame of a scrolling, so it only notes the time.
    private func liveScrollStepped() {
        if hasLiveEnd { lastLiveStep = .now } else { liveScrollStarted(hasEnd: false) }
    }

    /// One task for a whole scrolling. It sleeps again when there was a step meanwhile.
    private func watchForMissingEnd() async {
        while hasLiveEnd {
            let end = lastLiveStep + Self.endlessDelay
            if ContinuousClock.now >= end { return restoreHover() }
            guard (try? await Task.sleep(until: end)) != nil, !Task.isCancelled else { return }
        }
        watching = nil
    }

    private func restoreHoverLater() {
        hasLiveEnd = false
        resting?.cancel()
        resting = Task { [weak self] in
            guard (try? await Task.sleep(for: Self.hoverDelay)) != nil else { return }
            self?.restoreHover()
        }
    }

    fileprivate func updateTrackingLater(of row: NSView) { waiting.add(row) }

    /// Rows that still have the tracking areas from before the scrolling.
    var waitingRowCount: Int { waiting.allObjects.count }

    /// Brings help, cursors and hover up to date, also for the row that now lies under a pointer that did not move.
    private func restoreHover() {
        resting?.cancel()
        watching?.cancel()
        (resting, watching) = (nil, nil)
        guard isLiveScrolling else { return }
        (isLiveScrolling, hasLiveEnd) = (false, false)
        let rows = waiting.allObjects
        waiting.removeAllObjects()
        for row in rows where row.superview === self { row.updateTrackingAreas() }
        guard let window, window.isVisible, let clip else { return }
        window.resetCursorRects()
        let pointer = window.mouseLocationOutsideOfEventStream
        guard window.isKeyWindow, NSMouseInRect(clip.convert(pointer, from: nil), clip.bounds, clip.isFlipped),
              let row = subviews.first(where: { $0.frame.contains(convert(pointer, from: nil)) }),
              let event = NSEvent.mouseEvent(
                  with: .mouseMoved, location: pointer, modifierFlags: NSEvent.modifierFlags, timestamp: ProcessInfo.processInfo.systemUptime,
                  windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0
              ) else { return }
        row.mouseMoved(with: event)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { hitTest(point, for: window?.currentEvent?.type) }

    /// While the list scrolls, only hovering ends at the list. A click, a drag or a menu always finds its row.
    func hitTest(_ point: NSPoint, for event: NSEvent.EventType?) -> NSView? {
        switch event {
        case .mouseMoved, .mouseEntered, .cursorUpdate:
            if isLiveScrolling { return frame.contains(point) ? self : nil }
        default: break
        }
        return super.hitTest(point)
    }

    // MARK: The lines

    /// Shows a list with lines that came, went or moved. The scroll position stays.
    func show(_ next: [any ReusedLine], animates: Bool) {
        guard next.count != lines.count || zip(next, lines).contains(where: { $0 !== $1 }) else { return }
        if let changing { finish(changing) }
        let before = shown.mapValues(\.view.frame.minY)
        let heights = Dictionary(zip(ids, stack.heights), uniquingKeysWith: { first, _ in first })
        (lines, ids) = (next, next.map(\.uid))
        places = Dictionary(ids.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let estimate = heights.isEmpty ? estimatedHeight : (heights.values.reduce(0, +) / CGFloat(heights.count)).rounded()
        stack = RowStackLayout(heights: ids.map { heights[$0] ?? estimate }, margin: topMargin + headerHeight, spacing: spacing)
        // After an undo, a line can be a new object with the same ID.
        for (uid, row) in shown {
            guard let place = places[uid] else {
                shown[uid] = nil
                stale.remove(uid)
                spare.append(row)
                continue
            }
            guard row.line !== next[place] else { continue }
            row.show(next[place], width: rowWidth, inSteps: false)
            stale.insert(uid)
        }
        arrange()
        settleOffset()
        fill()
        // A row must not hold on to a line that was deleted.
        for row in spare {
            row.view.removeFromSuperview()
            shapes[ObjectIdentifier(row)] = nil
        }
        spare = []
        guard animates else { return }
        for (uid, row) in shown {
            if let old = before[uid], old != row.view.frame.minY { Self.slide(row.view, by: old - row.view.frame.minY) }
        }
    }

    /// Lets a row that has a new place slide there, like `KitMotion.snappy`.
    private static func slide(_ view: NSView, by distance: CGFloat) {
        let slide = CASpringAnimation(perceptualDuration: 0.3, bounce: 0.15)
        slide.keyPath = "position.y"
        slide.isAdditive = true
        slide.fromValue = distance
        slide.toValue = 0
        slide.duration = slide.settlingDuration
        view.layer?.add(slide, forKey: "slide")
    }

    // MARK: Scrolling

    private func scrolled() {
        guard let clip else { return }
        let offset = clip.bounds.minY, distance = abs(offset - lastOffset)
        if distance > 0 { isScrollingUp = offset < lastOffset }
        lastOffset = offset
        lastScroll = .now
        guard !isBusy else { return }
        if !fill() { prepareRows(for: distance) }
        prepareLater()
    }

    /// Shows every row in sight and returns whether one was missing. The rows that are in sight already stay where they are on the
    /// screen, also when one above them turns out to be taller than expected.
    @discardableResult
    private func fill() -> Bool {
        guard !isBusy, rowWidth > 0, !lines.isEmpty, let clip else { return false }
        isBusy = true
        defer { isBusy = false }
        var hasShown = false
        // Rows that are smaller than expected bring more of them into sight.
        for _ in 0..<8 {
            let sight = clip.bounds, rows = stack.rows(from: sight.minY, to: sight.maxY)
            if let changing, rows.contains(where: { ids[$0] == changing.line.uid }) {
                finish(changing)
                hasShown = true
            }
            let missing = rows.filter { isMissing($0) }
            if missing.isEmpty { break }
            hasShown = true
            keepInPlace(rows.first { !isMissing($0) } ?? rows.lowerBound) {
                for place in missing { show(place) }
            }
        }
        return hasShown
    }

    private func isMissing(_ place: Int) -> Bool {
        let uid = ids[place]
        return shown[uid] == nil || stale.contains(uid)
    }

    /// Takes as few steps in this frame as the speed of the scrolling allows, so every frame has about the same work.
    ///
    /// 20o: some lines need twice as long as others. The rows that are ready bridge that: with fewer of them the list does a little
    /// more in each frame, and with more a little less, and at a steady speed it stays at half a page.
    private func prepareRows(for distance: CGFloat) {
        let budget = Double(distance / averageHeight) * averageCost * (1.25 - 0.5 * min(readyPages, 1.25)) + saved
        var spent = 0.0
        while spent == 0 || spent < budget {
            let next = changing == nil ? nextMissing : nil
            guard let line = changing?.line ?? next.map({ lines[$0] }) else { break }
            let shape = shape(line), total = costs.total(for: shape)
            // At flick speed a whole row often fits into the frame, and then its steps would only make more work.
            let whole = changing == nil && spent + total <= budget, cost = whole ? total : costs.cost(of: (changing?.stepsDone ?? 0) + 1, for: shape)
            guard spent == 0 || spent + cost <= budget, prepareRow(next, inSteps: !whole) else { break }
            if next != nil { averageCost += (total - averageCost) / 8 }
            spent += cost
        }
        saved = max(0, min(budget - spent, costs.total / 12))
    }

    /// How far the rows are ready beyond the ones in sight, on the side that the list scrolls to.
    private var readyPages: CGFloat {
        guard let sight = clip?.bounds, sight.height > 0 else { return 0 }
        let rows = stack.rows(from: sight.minY, to: sight.maxY), reach = reach
        func isReady(_ place: Int) -> Bool { !isMissing(place) && ids[place] != changing?.line.uid }
        let end = isScrollingUp
            ? (min(reach.lowerBound, rows.lowerBound)..<rows.lowerBound).last { !isReady($0) }.map { sight.minY - stack.bottom(of: $0) }
            : (rows.upperBound..<max(rows.upperBound, reach.upperBound)).first { !isReady($0) }.map { stack.top(of: $0) - sight.maxY }
        guard let end else { return 1.25 }
        // The part of the next row that is done counts, too.
        let done = changing.map { CGFloat($0.stepsDone) / CGFloat(RowSteps.count) * averageHeight } ?? 0
        return max(0, end + done) / sight.height
    }

    /// The usual distance from one row to the next.
    private var averageHeight: CGFloat { lines.isEmpty ? estimatedHeight : stack.end / CGFloat(lines.count) }

    /// Enough rows for everything that stays ready, and some more to choose one with the right parts from. They are built before
    /// the scrolling starts, because that takes longer than a frame.
    private var wantedCount: Int {
        min(lines.count, Int(((clip?.bounds.height ?? 0) * 2.75 / averageHeight).rounded(.up)) + 5)
    }

    /// The rows around the ones in sight that stay ready.
    private var reach: Range<Int> {
        guard let sight = clip?.bounds else { return 0..<0 }
        let ahead = sight.height * 1.25, behind = sight.height * 0.5
        return stack.rows(from: sight.minY - (isScrollingUp ? ahead : behind), to: sight.maxY + (isScrollingUp ? behind : ahead))
    }

    /// Takes all the steps that are left.
    private func finish(_ row: any ReusedRow) {
        while !row.takeStep() {}
        hasFinished(row)
    }

    private func hasFinished(_ row: any ReusedRow) {
        if changing === row { changing = nil }
        guard let place = places[row.line.uid], let sight = clip?.bounds else { return }
        let wasBusy = isBusy
        isBusy = true
        keepInPlace(min(stack.rows(from: sight.minY, to: sight.maxY).lowerBound, lines.count - 1)) { stack.setHeight(row.height, of: place) }
        isBusy = wasBusy
    }

    /// The closest line without a row that is ready, first on the side that the list scrolls to.
    private var nextMissing: Int? {
        guard rowWidth > 0, !lines.isEmpty, let sight = clip?.bounds else { return nil }
        let rows = stack.rows(from: sight.minY, to: sight.maxY), reach = reach
        let below = (rows.upperBound..<max(rows.upperBound, reach.upperBound)).first { isMissing($0) }
        let above = (min(reach.lowerBound, rows.lowerBound)..<rows.lowerBound).last { isMissing($0) }
        return isScrollingUp ? above ?? below : below ?? above
    }

    /// Takes the next step to get a row ready that is not in sight yet: the one that is on its way, or else one for `next`. Returns
    /// false when there is nothing to do.
    @discardableResult
    private func prepareRow(_ next: Int?, inSteps: Bool = true) -> Bool {
        if let changing {
            if changing.takeStep() { hasFinished(changing) }
            return true
        }
        // Without a row to use again, a new one has to wait until nothing scrolls.
        guard !isBusy, let next, let sight = clip?.bounds, !isScrolling || freeRow(for: lines[next]) != nil else { return false }
        isBusy = true
        defer { isBusy = false }
        keepInPlace(min(stack.rows(from: sight.minY, to: sight.maxY).lowerBound, lines.count - 1)) {
            show(next, inSteps: inSteps)
        }
        return true
    }

    /// Prepares the other rows while nothing scrolls.
    private func prepareLater() {
        guard preparing == nil else { return }
        preparing = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(10))
                guard let self, !Task.isCancelled else { return }
                if isScrolling { continue }
                guard prepareRow(changing == nil ? nextMissing : nil) || buildRow() else { break }
            }
            self?.preparing = nil
        }
    }

    private var isScrolling: Bool { ContinuousClock.now - lastScroll < .milliseconds(60) }

    /// Builds one more row, for a line near the ones that are ready. Returns false when there are enough.
    private func buildRow() -> Bool {
        guard !isBusy, rowWidth > 0, shown.count < wantedCount, let sight = clip?.bounds else { return false }
        let reach = reach
        guard let next = (reach.upperBound..<lines.count).first(where: { isMissing($0) }) ?? (0..<reach.lowerBound).last(where: { isMissing($0) }) else { return false }
        isBusy = true
        defer { isBusy = false }
        keepInPlace(min(stack.rows(from: sight.minY, to: sight.maxY).lowerBound, lines.count - 1)) {
            let row = makeRow(for: lines[next])
            shown[ids[next]] = row
            stack.setHeight(row.height, of: next)
        }
        return true
    }

    /// Runs changes to the heights of rows. The row at `place` stays where it is on the screen.
    private func keepInPlace(_ place: Int, _ change: () -> Void) {
        let before = stack.top(of: place)
        change()
        arrange()
        settleOffset(by: stack.top(of: place) - before)
    }

    /// Puts a line into a row and measures it. A row far from the ones in sight is used again before a new one is built.
    private func show(_ place: Int, inSteps: Bool = false) {
        let line = lines[place]
        let row: any ReusedRow
        if let known = shown[line.uid] {
            row = known
            // The window has another width.
            if stale.contains(line.uid) { row.show(line, width: rowWidth, inSteps: false) }
            if changing === row { changing = nil }
        } else {
            row = takeRow(for: line, inSteps: inSteps)
        }
        shown[line.uid] = row
        shapes[ObjectIdentifier(row)] = shape(line)
        stale.remove(line.uid)
        // Halfway to its line, a row still has parts of another height.
        if changing !== row { stack.setHeight(row.height, of: place) }
    }

    private func takeRow(for line: any ReusedLine, inSteps: Bool) -> any ReusedRow {
        // For a hole in sight, one that waits for the scrolling to come back is still better than a new one.
        if let row = spare.popLast() ?? freeRow(for: line) ?? (isScrolling ? freeRow(for: line, isUrgent: true) : nil) {
            stale.remove(row.line.uid)
            if shown[row.line.uid] === row { shown[row.line.uid] = nil }
            // The row takes its text box along, so the typing in it ends here.
            if let editor = window?.firstResponder as? NSView, editor.isDescendant(of: row.view) { window?.makeFirstResponder(nil) }
            row.show(line, width: rowWidth, inSteps: inSteps)
            if inSteps { changing = row } else if changing === row { changing = nil }
            return row
        }
        return makeRow(for: line)
    }

    private func makeRow(for line: any ReusedLine) -> any ReusedRow {
        let row = makeRow(line, rowWidth)
        builtCount += 1
        shapes[ObjectIdentifier(row)] = shape(line)
        row.resized = { [weak self, weak row] height in
            guard let self, let row else { return }
            resize(row, to: height.rounded(.up))
        }
        addSubview(row.view)
        return row
    }

    /// The row that needs the least work to show a line, and of those the farthest from the ones in sight. Rows that stay ready are
    /// not free, unless it is urgent.
    private func freeRow(for line: any ReusedLine, isUrgent: Bool = false) -> (any ReusedRow)? {
        guard let sight = clip?.bounds else { return nil }
        let kept = isUrgent ? stack.rows(from: sight.minY, to: sight.maxY) : reach, wanted = shape(line)
        var best: (row: any ReusedRow, work: Int, distance: Int)?
        for (uid, row) in shown {
            let distance = places[uid].map { $0 < kept.lowerBound ? kept.lowerBound - $0 : $0 >= kept.upperBound ? $0 - kept.upperBound + 1 : 0 } ?? .max
            guard distance > 0 else { continue }
            let work = shapes[ObjectIdentifier(row)]?.distance(to: wanted) ?? .max
            if let best, (best.work, -best.distance) <= (work, -distance) { continue }
            best = (row, work, distance)
        }
        return best?.row
    }

    // MARK: Places

    /// A row that grew while someone typed in it, or that lost its warning.
    private func resize(_ row: any ReusedRow, to height: CGFloat) {
        guard !isBusy, changing !== row, shown[row.line.uid] === row, let place = places[row.line.uid], abs(stack.heights[place] - height) > 0.5,
              let sight = clip?.bounds else { return }
        isBusy = true
        let first = min(stack.rows(from: sight.minY, to: sight.maxY).lowerBound, lines.count - 1)
        keepInPlace(first) { stack.setHeight(height, of: place) }
        isBusy = false
        fill()
        prepareLater()
    }

    private func arrange() {
        guard let clip else { return }
        let size = CGSize(width: clip.bounds.width, height: max(stack.end + Space.margin, 1))
        if frame.size != size { setFrameSize(size) }
        header?.view.frame = CGRect(x: Space.margin, y: topMargin, width: rowWidth, height: max(0, headerHeight - spacing))
        for (uid, row) in shown {
            guard let place = places[uid] else { continue }
            // Another size makes SwiftUI lay the whole row out again. One that is not ready yet waits for its true height, which often is
            // the one that it has.
            let isReady = row !== changing, height = isReady ? stack.heights[place] : row.view.frame.height
            // 21c: such a row above the ones in sight ends where the next one starts. Its line can be much taller than it was when it was
            // measured last, as after **Show Speech on Signs**, and must not cover the rows in sight.
            let top = isReady || stack.top(of: place) >= clip.bounds.minY ? stack.top(of: place) : stack.bottom(of: place) - height
            let frame = CGRect(x: Space.margin, y: top, width: rowWidth, height: height)
            if row.view.frame != frame { row.view.frame = frame }
        }
        if GridProbes.enabled { updateProbe() }
    }

    /// Moves the list along with rows that changed their height, and keeps it inside of its ends.
    private func settleOffset(by distance: CGFloat = 0) {
        guard let clip else { return }
        let offset = min(max(0, clip.bounds.minY + distance), max(0, frame.height - clip.bounds.height))
        // Past an end the list springs back by itself.
        if distance != 0 || clip.bounds.minY > offset, offset != clip.bounds.minY { scroll(toOffset: offset) }
    }

    private func scroll(toOffset offset: CGFloat) {
        guard let scrollView = enclosingScrollView else { return }
        scrollView.contentView.scroll(to: CGPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// The window or the scroll bar changed the width of the rows, or how many of them fit.
    func clipResized() {
        guard let clip, clip.bounds.width > 0, clip.bounds.height > 0, !isBusy else { return }
        let width = max(1, clip.bounds.width - 2 * Space.margin)
        if width != rowWidth {
            isBusy = true
            let hadWidth = rowWidth > 0, sight = clip.bounds
            rowWidth = width
            if let header {
                let size = header.view.fittingSize(forWidth: width)
                headerHeight = size.height.rounded(.up) + spacing
                stack = RowStackLayout(heights: stack.heights, margin: topMargin + headerHeight, spacing: spacing)
            }
            stale = Set(shown.keys)
            if hadWidth, !lines.isEmpty {
                let rows = stack.rows(from: sight.minY, to: sight.maxY)
                keepInPlace(min(rows.lowerBound, lines.count - 1)) {
                    for place in rows where shown[ids[place]] != nil { show(place) }
                }
            } else {
                arrange()
            }
            isBusy = false
        }
        fill()
        revealPending()
        prepareLater()
    }

    // MARK: Jumps

    /// Brings a line into view, as soon as the list has a size.
    func reveal(_ target: CueReveal, slides: Bool = false) {
        pending = target
        let before = clip?.bounds
        revealPending()
        // The rows are at their places already and only seem to come there, so there is nothing to lay out on the way.
        guard slides, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let before, let now = clip?.bounds, pending == nil,
              now.minY != before.minY, abs(now.minY - before.minY) < before.height else { return }
        Self.slide(self, by: now.minY - before.minY)
    }

    private func revealPending() {
        guard rowWidth > 0, let clip, clip.bounds.height > 0, let target = pending, let place = places[target.uid] else { return }
        pending = nil
        // The rows around it get their true heights on the way, so the first answer can be a little off.
        for _ in 0..<4 {
            if isMissing(place) {
                isBusy = true
                show(place)
                arrange()
                isBusy = false
            }
            let sight = clip.bounds, top = stack.top(of: place), bottom = stack.bottom(of: place)
            let wanted = if target.isCentered {
                (top + bottom - sight.height) / 2
            } else {
                top < sight.minY ? top : bottom > sight.maxY ? min(top, bottom - sight.height) : sight.minY
            }
            let offset = min(max(0, wanted), max(0, frame.height - sight.height)).rounded()
            if abs(offset - sight.minY) < 1 { break }
            scroll(toOffset: offset)
        }
    }

    // MARK: Checks

    /// Where the list is right now. Scrolling alone does not report it.
    func updateProbe() {
        guard let probe, let window, let height = window.contentView?.bounds.height else { return }
        let area = convert(CGRect(x: Space.margin, y: topMargin, width: rowWidth, height: max(0, stack.end - topMargin)), to: nil)
        GridProbes.shared.update(
            .init(
                kind: .probe, name: probe, area: "page", edge: "lead", inset: 0, x: area.minX, y: height - area.maxY, width: area.width,
                height: area.height, scrolls: false
            ),
            owner: owner
        )
    }
}

private extension NSView {
    /// How tall a SwiftUI view is at a width.
    func fittingSize(forWidth width: CGFloat) -> CGSize {
        setFrameSize(CGSize(width: width, height: frame.height))
        layoutSubtreeIfNeeded()
        return fittingSize
    }
}
