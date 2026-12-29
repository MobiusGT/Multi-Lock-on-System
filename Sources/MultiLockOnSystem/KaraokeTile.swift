import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// 20o: what a tile of `KaraokeTileGrid` shows and does. Texts that only help or VoiceOver asks for are made when it asks.
@MainActor
struct KaraokeTileFace {
    struct Badge {
        let title: String
        let tone: StatusTone
        let help: String
    }

    let title: String
    let isOn: Bool
    let help: @MainActor () -> String
    var badge: Badge?
    /// Finds out about the badge when nobody knows it yet. The rest of the tile shows without waiting for it.
    var findBadge: (@MainActor () async -> Badge?)?
    /// A symbol in place of the badge, and what it says.
    var symbol: (name: String, label: String)?
    /// Option tiles mark their choice with a checkmark, too.
    var hasCheckmark = false
    /// The preset that the star is for.
    var favorite: String?
    /// The chosen card of the Library moves without a pointer.
    var movesWhenChosen = false
    /// Which pictures the tile has.
    let look: AnyHashable
    let still: @MainActor () async throws -> CGImage
    let frames: @MainActor () async throws -> [CGImage]
    var menu: (@MainActor () -> NSMenu)?
    let press: @MainActor () -> Void
}

/// A preset or an option with its picture, drawn with a few layers.
///
/// SwiftUI needs 1 to 3 ms to show another preset in a card that is there already, and five of them come with each row. At the speed
/// of a flick that alone is more than a frame at 120 Hz.
final class KaraokeTile: NSView, NSViewToolTipOwner {
    /// The colors of all tiles, looked up once for each appearance and accent.
    struct Colors {
        let card, hover, chosen, line, chosenLine, canvas: CGColor

        @MainActor
        init(_ appearance: NSAppearance) {
            func color(_ color: Color) -> CGColor {
                var found = CGColor(gray: 0, alpha: 0)
                appearance.performAsCurrentDrawingAppearance { found = NSColor(color).cgColor }
                return found
            }
            (card, hover, chosen) = (color(Surface.card), color(Surface.cardHover), color(Palette.accentSoft))
            (line, chosenLine, canvas) = (color(Surface.hairline), color(Palette.accent), color(Surface.videoCanvas))
        }
    }

    private(set) var face: KaraokeTileFace?
    private weak var gallery: KaraokeGallery?
    private weak var pins: KaraokePins?
    private var colors: Colors?
    private let picture = CALayer(), caption = CALayer(), painter = Painter()
    private var star: NSHostingView<KaraokeFavoriteStar>?
    private var check: NSImageView?
    private var loading: Task<Void, Never>?
    private var counting: Task<Void, Never>?
    private var moving: Task<Void, Never>?
    private var still: CGImage?
    private var toolTipSize = CGSize.zero
    private var isPressed = false { didSet { if isPressed != oldValue { alphaValue = isPressed ? 0.75 : 1 } } }
    var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            paint()
            updateStar()
            updateMotion()
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        guard let layer else { return }
        layer.cornerCurve = .continuous
        layer.borderWidth = 1
        picture.masksToBounds = true
        picture.cornerCurve = .continuous
        picture.contentsGravity = .resizeAspectFill
        for part in [picture, caption] {
            part.delegate = painter
            layer.addSublayer(part)
        }
        caption.needsDisplayOnBoundsChange = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    // MARK: What it shows

    func show(_ next: KaraokeTileFace, colors: Colors, gallery: KaraokeGallery, pins: KaraokePins?) {
        let isSame = face?.look == next.look
        (face, self.colors, self.gallery, self.pins) = (next, colors, gallery, pins)
        if !isSame {
            loading?.cancel()
            moving?.cancel()
            moving = nil
            isHovered = false
            isPressed = false
            still = nil
            picture.contents = nil
        }
        (painter.face, painter.view) = (next, self)
        caption.setNeedsDisplay()
        caption.contentsScale = window?.backingScaleFactor ?? 2
        paint()
        updateStar()
        updateCheckmark()
        if !isSame { load(next) }
        counting?.cancel()
        if next.badge == nil, let find = next.findBadge {
            counting = Task { [weak self] in
                guard let badge = await find(), !Task.isCancelled, let self else { return }
                face?.badge = badge
                painter.face = face
                caption.setNeedsDisplay()
            }
        }
        updateMotion()
    }

    /// Ends all work for a tile that waits for its next preset.
    func rest() {
        loading?.cancel()
        counting?.cancel()
        moving?.cancel()
        moving = nil
        isHovered = false
        face = nil
        still = nil
        isHidden = true
    }

    private func paint() {
        guard let layer, let face, let colors else { return }
        layer.backgroundColor = face.isOn ? colors.chosen : isHovered && !face.hasCheckmark ? colors.hover : colors.card
        layer.borderColor = face.isOn ? colors.chosenLine : colors.line
        picture.backgroundColor = colors.canvas
        picture.borderColor = colors.line
    }

    override func layout() {
        super.layout()
        guard let face, let layer else { return }
        let inside = bounds.insetBy(dx: Space.xs, dy: Space.xs)
        layer.cornerRadius = face.hasCheckmark ? Radius.sm : Radius.md
        picture.cornerRadius = face.hasCheckmark ? Radius.xs : Radius.sm
        picture.borderWidth = face.hasCheckmark ? 1 : 0
        let height = inside.width * CGFloat(KaraokePreviewSample.tileHeight) / CGFloat(KaraokePreviewSample.tileWidth)
        picture.frame = CGRect(x: inside.minX, y: inside.minY, width: inside.width, height: height)
        let top = picture.frame.maxY + Space.xs
        caption.frame = CGRect(x: inside.minX, y: top, width: inside.width, height: max(0, inside.maxY - top))
        star?.frame = CGRect(x: bounds.maxX - Space.sm - Space.xxl, y: Space.sm, width: Space.xxl, height: Space.xxl)
        check?.frame = CGRect(x: picture.frame.maxX - Space.xs - Space.md, y: picture.frame.minY + Space.xs, width: Space.md, height: Space.md)
        guard toolTipSize != bounds.size else { return }
        toolTipSize = bounds.size
        removeAllToolTips()
        addToolTip(bounds, owner: self, userData: nil)
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        if let badge = face?.badge, painter.badgeFrame.offsetBy(dx: caption.frame.minX, dy: caption.frame.minY).contains(point) { return badge.help }
        return face?.help() ?? ""
    }

    // MARK: Pictures

    private func load(_ face: KaraokeTileFace) {
        let known = still != nil
        loading = Task { [weak self] in
            // A color that someone drags through its shades is drawn once it rests.
            if known { do { try await Task.sleep(for: .milliseconds(300)) } catch { return } }
            guard let image = try? await face.still(), !Task.isCancelled, let self else { return }
            still = image
            if moving == nil { picture.contents = image }
        }
    }

    private func updateMotion() {
        guard let face, isHovered || (face.isOn && face.movesWhenChosen), !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            // It stops as it was drawn at first.
            moving?.cancel()
            moving = nil
            if still != nil { picture.contents = still }
            return
        }
        guard moving == nil else { return }
        moving = Task { [weak self] in
            // Not for a card that the pointer only passes.
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            guard let strip = try? await face.frames(), !strip.isEmpty else { return }
            var place = KaraokePreviewSample.restFrame
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(KaraokePreviewSample.frameMs)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                // None of them moves while the cards scroll.
                let rests = gallery?.isScrolling == true
                place = rests ? KaraokePreviewSample.restFrame : (place + 1) % strip.count
                picture.contents = rests ? still : strip[min(place, strip.count - 1)]
            }
        }
    }

    // MARK: Star and checkmark

    /// The star is only there under a pointer, and stays on a favorite.
    private func updateStar() {
        guard let name = face?.favorite, let pins, isHovered || pins.isFavorite(name) else {
            star?.removeFromSuperview()
            star = nil
            return
        }
        let next = KaraokeFavoriteStar(name: name, pins: pins, isShown: isHovered)
        if let star { return star.rootView = next }
        let host = NSHostingView(rootView: next)
        host.sizingOptions = []
        host.safeAreaRegions = []
        addSubview(host)
        star = host
        needsLayout = true
    }

    private func updateCheckmark() {
        guard let face, face.isOn, face.hasCheckmark else {
            check?.removeFromSuperview()
            check = nil
            return
        }
        // A checkmark that is there already gets the accent and appearance of now, too.
        let image = NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(textStyle: .caption2).applying(.init(paletteColors: [NSColor(Surface.videoCanvas), NSColor(Palette.accent)])))
        if let check { return check.image = image }
        let view = NSImageView()
        view.image = image
        view.setAccessibilityElement(false)
        addSubview(view)
        check = view
        needsLayout = true
    }

    // MARK: Mouse and keys

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === check ? self : hit
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }
    override func mouseDown(with event: NSEvent) { isPressed = true }
    override func mouseDragged(with event: NSEvent) { isPressed = bounds.contains(convert(event.locationInWindow, from: nil)) }

    override func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        face?.press()
    }

    override func menu(for event: NSEvent) -> NSMenu? { face?.menu?() }

    /// With **Keyboard navigation** in System Settings, like every button.
    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled }
    override var canBecomeKeyView: Bool { super.canBecomeKeyView && NSApp.isFullKeyboardAccessEnabled }
    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: Radius.md, yRadius: Radius.md).fill()
    }

    override func becomeFirstResponder() -> Bool {
        scrollToVisible(bounds.insetBy(dx: 0, dy: -Space.sm))
        return super.becomeFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        guard [" ", "\r"].contains(event.charactersIgnoringModifiers), event.modifierFlags.isDisjoint(with: [.command, .option, .control]) else {
            return super.keyDown(with: event)
        }
        if !event.isARepeat { face?.press() }
    }

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { face != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { face?.title }
    override func accessibilityValue() -> Any? { face?.badge?.title }
    override func accessibilityHelp() -> String? { face?.help() }
    override func isAccessibilitySelected() -> Bool { face?.isOn == true }
    override func isAccessibilityEnabled() -> Bool { true }

    override func accessibilityPerformPress() -> Bool {
        guard let face else { return false }
        face.press()
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        guard let menu = face?.menu?() else { return false }
        return menu.popUp(positioning: nil, at: CGPoint(x: bounds.midX, y: bounds.midY), in: self)
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let name = face?.favorite, let pins else { return nil }
        return [NSAccessibilityCustomAction(name: pins.isFavorite(name) ? "Remove from Favorites" : "Add to Favorites") {
            pins.toggleFavorite(name)
            return true
        }]
    }
}

private extension KaraokeTile {
    /// Draws the row below the picture: the name, and the badge or the symbol at its end.
    final class Painter: NSObject, CALayerDelegate {
        var face: KaraokeTileFace?
        weak var view: KaraokeTile?
        private(set) var badgeFrame = CGRect.zero
        private static let font = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .medium)
        private static let badgeFont = NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .medium)
        private static let truncated = {
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            return style
        }()

        /// Nothing of a tile fades when it goes on to another preset.
        func action(for layer: CALayer, forKey event: String) -> (any CAAction)? { NSNull() }

        func draw(_ layer: CALayer, in context: CGContext) {
            guard let face, let view else { return }
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            // The layer of a flipped view has its origin at the top already.
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            view.effectiveAppearance.performAsCurrentDrawingAppearance { draw(face, in: layer.bounds) }
        }

        private func draw(_ face: KaraokeTileFace, in bounds: CGRect) {
            var end = bounds.maxX
            badgeFrame = .zero
            if let badge = face.badge {
                let text = NSAttributedString(string: badge.title, attributes: [.font: Self.badgeFont, .foregroundColor: NSColor(badge.tone.foreground)])
                let size = text.size(), box = CGSize(width: ceil(size.width) + 2 * Space.xs, height: ceil(size.height))
                badgeFrame = CGRect(x: end - box.width, y: ((bounds.height - box.height) / 2).rounded(), width: box.width, height: box.height)
                NSColor(badge.tone.fill).setFill()
                NSBezierPath(roundedRect: badgeFrame, xRadius: box.height / 2, yRadius: box.height / 2).fill()
                text.draw(at: CGPoint(x: badgeFrame.minX + Space.xs, y: badgeFrame.minY))
                end = badgeFrame.minX - Space.xs
            } else if let symbol = face.symbol, let image = NSImage(systemSymbolName: symbol.name, accessibilityDescription: symbol.label)?
                .withSymbolConfiguration(.init(textStyle: .caption2).applying(.init(hierarchicalColor: .secondaryLabelColor))) {
                let place = CGRect(x: end - image.size.width, y: (bounds.height - image.size.height) / 2, width: image.size.width, height: image.size.height)
                image.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                end = place.minX - Space.xs
            }
            let color: NSColor = face.isOn && face.hasCheckmark ? NSColor(Palette.accentText) : .labelColor
            let text = NSAttributedString(string: face.title, attributes: [.font: Self.font, .foregroundColor: color, .paragraphStyle: Self.truncated])
            let height = ceil(Self.font.ascender - Self.font.descender + Self.font.leading)
            text.draw(with: CGRect(x: 0, y: ((bounds.height - height) / 2).rounded(), width: max(0, end), height: height), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
    }
}

extension KaraokeTileFace.Badge {
    init(_ complexity: KaraokeComplexity) { self.init(title: complexity.title, tone: complexity.tone, help: complexity.help) }
}
