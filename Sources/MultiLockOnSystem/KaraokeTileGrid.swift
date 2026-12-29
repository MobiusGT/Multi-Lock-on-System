import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// The Library and Transitions have many shelves in one scroll view. Keep the
/// outer document at its full height and recycle the tiles crossing its edges.
struct KaraokeTileGrid<Item>: View {
    @Environment(AppModel.self) private var model
    let style: KaraokeTileLayout.Style
    let shelves: [(String, [Item])]
    let face: @MainActor (Item) -> KaraokeTileFace

    init(_ style: KaraokeTileLayout.Style, shelves: [(String, [Item])], face: @escaping @MainActor (Item) -> KaraokeTileFace) {
        (self.style, self.shelves, self.face) = (style, shelves, face)
    }

    var body: some View {
        let animations = model.subReviewTools.animations
        // Only the tiles follow the accent and the stars. The page around them has nothing to do with either.
        KaraokeTileArea(
            layout: KaraokeTileLayout(style: style, shelves: shelves.map { ($0.0, $0.1.count) }), theme: ThemeStore.shared.theme.id,
            favorites: style == .preset ? animations.pins.favorites : [], gallery: animations.gallery, pins: style == .preset ? animations.pins : nil
        ) { shelf, index in face(shelves[shelf].1[index]) }
    }
}

/// Where the titles and the tiles are at a width.
struct KaraokeTileLayout {
    enum Style { case preset, option }

    let style: Style
    /// Titles and how many tiles each has.
    let shelves: [(title: String, count: Int)]

    struct Row {
        let shelf: Int
        /// Empty for the title of the shelf.
        let indices: Range<Int>
        let frame: CGRect
        let stride: CGFloat
    }

    var minimum: CGFloat {
        style == .preset ? LayoutMetric.karaokeCardWidth : LayoutMetric.karaokeOptionPicture.width + 2 * Space.xs
    }

    func columns(_ width: CGFloat) -> Int {
        max(1, Int((width + Space.sm) / (minimum + Space.sm)))
    }

    /// Options have the size of the ones in the other galleries, in the middle of their column.
    func tile(_ column: Int, of row: Row) -> CGRect {
        let room = CGRect(x: CGFloat(column) * row.stride, y: row.frame.minY, width: row.stride - Space.sm, height: row.frame.height)
        return style == .preset ? room : CGRect(x: (room.midX - minimum / 2).rounded(), y: room.minY, width: minimum, height: room.height)
    }

    func rows(_ width: CGFloat) -> [Row] {
        let columns = columns(width)
        let step = (width + Space.sm) / CGFloat(columns)
        let picture = style == .preset
            ? (step - Space.sm - 2 * Space.xs) * CGFloat(KaraokePreviewSample.tileHeight) / CGFloat(KaraokePreviewSample.tileWidth)
            : LayoutMetric.karaokeOptionPicture.height
        let height = ceil(picture) + 3 * Space.xs + Space.lg
        var rows = [Row](), y: CGFloat = 0
        for (shelf, (title, count)) in shelves.enumerated() where count > 0 {
            if y > 0 { y += style == .preset ? Space.md : Space.sm }
            if !title.isEmpty {
                rows.append(Row(shelf: shelf, indices: 0..<0, frame: CGRect(x: 0, y: y, width: width, height: Space.lg), stride: 0))
                y += Space.lg + (style == .preset ? Space.xs : Space.sm)
            }
            for start in stride(from: 0, to: count, by: columns) {
                if start > 0 { y += Space.sm }
                rows.append(Row(shelf: shelf, indices: start..<min(start + columns, count), frame: CGRect(x: 0, y: y, width: width, height: height), stride: step))
                y += height
            }
        }
        return rows
    }
}

private struct KaraokeTileArea: NSViewRepresentable {
    let layout: KaraokeTileLayout
    let theme: String
    let favorites: [String]
    let gallery: KaraokeGallery
    let pins: KaraokePins?
    let face: @MainActor (Int, Int) -> KaraokeTileFace

    func makeNSView(context: Context) -> KaraokeTileGridView { KaraokeTileGridView(gallery: gallery, pins: pins) }

    func updateNSView(_ view: KaraokeTileGridView, context: Context) { view.show(layout, theme: theme, face: face) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: KaraokeTileGridView, context: Context) -> CGSize? {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? layout.minimum
        return CGSize(width: width, height: nsView.height(width))
    }
}

/// The tiles in sight. Nothing in here is a SwiftUI view, so a row that comes into sight never makes the page lay itself out.
final class KaraokeTileGridView: NSView {
    private let gallery: KaraokeGallery
    private let pins: KaraokePins?
    private var arrangement = KaraokeTileLayout(style: .preset, shelves: [])
    private var face: (@MainActor (Int, Int) -> KaraokeTileFace)?
    private var theme = ""
    private var colors: KaraokeTile.Colors?
    private var isStale = true
    /// For the last width that SwiftUI asked for, and for the one it chose.
    private var measured: (width: CGFloat, rows: [KaraokeTileLayout.Row])?
    private var rows: [KaraokeTileLayout.Row] = []
    private var width: CGFloat = 0
    private var shown: Range<Int>?
    private var tiles: [Int: KaraokeTile] = [:]
    private var spare: [KaraokeTile] = []
    private var titles: [Int: NSTextField] = [:]
    private weak var clip: NSClipView?
    private weak var hovered: KaraokeTile?
    /// Where the pointer is in the window. Nil while it is somewhere else.
    private var pointer: CGPoint?
    /// Tests run in an app that is never in front.
    var isAppActive: @MainActor () -> Bool = { NSApp.isActive }
    private var settling: Task<Void, Never>?

    init(gallery: KaraokeGallery, pins: KaraokePins?) {
        (self.gallery, self.pins) = (gallery, pins)
        super.init(frame: .zero)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    func show(_ next: KaraokeTileLayout, theme: String, face: @escaping @MainActor (Int, Int) -> KaraokeTileFace) {
        if self.theme != theme { (self.theme, colors) = (theme, nil) }
        if next.style != arrangement.style || !next.shelves.elementsEqual(arrangement.shelves, by: ==) {
            arrangement = next
            (measured, rows, shown) = (nil, [], nil)
        }
        self.face = face
        isStale = true
        needsLayout = true
    }

    private func rows(for width: CGFloat) -> [KaraokeTileLayout.Row] {
        if let measured, measured.width == width { return measured.rows }
        let rows = arrangement.rows(width)
        measured = (width, rows)
        return rows
    }

    func height(_ width: CGFloat) -> CGFloat { rows(for: width).last?.frame.maxY ?? 0 }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        if let clip { center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: clip) }
        center.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        center.removeObserver(self, name: NSApplication.didResignActiveNotification, object: nil)
        point(at: nil)
        if let window {
            center.addObserver(self, selector: #selector(lostFocus), name: NSWindow.didResignKeyNotification, object: window)
            center.addObserver(self, selector: #selector(lostFocus), name: NSApplication.didResignActiveNotification, object: nil)
        }
        clip = window == nil ? nil : enclosingScrollView?.contentView
        if let clip {
            clip.postsBoundsChangedNotifications = true
            center.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
        } else {
            settling?.cancel()
            for tile in tiles.values { tile.rest() }
            spare += tiles.values
            (tiles, shown) = ([:], nil)
        }
        needsLayout = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        (colors, isStale) = (nil, true)
        needsLayout = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        isStale = true
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard bounds.width > 0 else { return }
        if rows.isEmpty || width != bounds.width {
            width = bounds.width
            (rows, shown, isStale) = (rows(for: width), nil, true)
        }
        fill()
        // Nothing is left of the search.
        if rows.isEmpty { point(at: nil) }
    }

    @objc private func lostFocus() { point(at: nil) }

    @objc private func scrolled() {
        fill()
        settling?.cancel()
        settling = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            // The tiles moved below a pointer that rests.
            self?.point(at: self?.window?.mouseLocationOutsideOfEventStream)
        }
    }

    private func fill() {
        guard let face, !rows.isEmpty, window != nil, width == bounds.width else { return }
        let sight = visibleRect, columns = arrangement.columns(width)
        let first = rows.partitioningIndex { $0.frame.maxY > sight.minY }
        let end = rows[first...].firstIndex { $0.frame.minY >= sight.maxY } ?? rows.count
        let range = sight.isEmpty ? 0..<0 : first..<end
        guard range != shown || isStale else { return }
        let refreshes = isStale
        (shown, isStale) = (range, false)
        let colors = colors ?? KaraokeTile.Colors(effectiveAppearance)
        self.colors = colors
        for (key, tile) in tiles where !range.contains(key / columns) || refreshes && !rows[key / columns].indices.contains(rows[key / columns].indices.lowerBound + key % columns) {
            if window?.firstResponder === tile { window?.makeFirstResponder(nil) }
            if hovered === tile { hovered = nil }
            tile.rest()
            spare.append(tile)
            tiles[key] = nil
        }
        for (number, title) in titles where !range.contains(number) || !rows[number].indices.isEmpty {
            title.removeFromSuperview()
            titles[number] = nil
        }
        for number in range {
            let row = rows[number]
            if row.indices.isEmpty {
                let title = titles[number] ?? makeTitle()
                titles[number] = title
                title.stringValue = arrangement.shelves[row.shelf].title
                title.frame = row.frame
            }
            for (column, index) in row.indices.enumerated() {
                let key = number * columns + column, known = tiles[key]
                guard known == nil || refreshes else { continue }
                let tile = known ?? spare.popLast() ?? makeTile()
                tiles[key] = tile
                let frame = arrangement.tile(column, of: row)
                if tile.frame != frame { tile.frame = frame }
                tile.show(face(row.shelf, index), colors: colors, gallery: gallery, pins: pins)
                if tile.isHidden { tile.isHidden = false }
                tile.needsLayout = true
            }
        }
        // The tiles got other items or places below a pointer that rests.
        if refreshes { point(at: pointer) }
    }

    private func makeTile() -> KaraokeTile {
        let tile = KaraokeTile()
        addSubview(tile)
        return tile
    }

    private func makeTitle() -> NSTextField {
        let title = NSTextField(labelWithString: "")
        title.font = .preferredFont(forTextStyle: .caption1)
        title.textColor = .secondaryLabelColor
        title.setAccessibilityRole(.init(rawValue: "AXHeading"))
        addSubview(title)
        return title
    }

    // MARK: The pointer

    override func mouseEntered(with event: NSEvent) { point(at: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { point(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { point(at: nil) }

    private func point(at location: CGPoint?) {
        pointer = location
        let place = location.map { convert($0, from: nil) }
        let next = place.flatMap { place in visibleRect.contains(place) && isAppActive() ? tiles.values.first { $0.frame.contains(place) } : nil }
        if next !== hovered { hovered?.isHovered = false }
        // Also for the same tile, because one that shows another item starts without a pointer.
        next?.isHovered = true
        hovered = next
    }

    // MARK: VoiceOver

    /// Tiles are used again in any order, and VoiceOver reads them from the top.
    override func accessibilityChildren() -> [Any]? {
        let texts = titles.values.map { ($0.frame.minY, $0.frame.minX, $0 as NSView) }
        let buttons = tiles.values.map { ($0.frame.minY, $0.frame.minX, $0 as NSView) }
        return NSAccessibility.unignoredChildren(from: (texts + buttons).sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2))
    }
}

private extension Array {
    /// The first index for which `isAfter` is true. It is false for all before.
    func partitioningIndex(where isAfter: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if isAfter(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}
