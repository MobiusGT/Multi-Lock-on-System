import AppKit
import SwiftUI

// MARK: - 20o Text of a list as a picture

/// Everything that a picture depends on, so any thread can draw it.
nonisolated protocol PaintedPicture: Sendable {
    var size: CGSize { get }
    /// Draws with the origin at the top.
    func paint()
    /// How much of the width the picture needs. The rest stays clear and takes no memory.
    var paintedWidth: CGFloat { get }
}

nonisolated extension PaintedPicture {
    var paintedWidth: CGFloat { size.width }

    fileprivate func image(scale: CGFloat, space: CGColorSpace?) -> CGImage? {
        guard let canvas = CGContext(
            data: nil, width: Int((min(paintedWidth, size.width) * scale).rounded(.up)), height: Int((size.height * scale).rounded(.up)), bitsPerComponent: 8,
            bytesPerRow: 0, space: space.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        canvas.translateBy(x: 0, y: CGFloat(canvas.height))
        canvas.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: true)
        paint()
        return canvas.makeImage()
    }
}

/// Shows a picture that is drawn in the background when nobody can see the view yet, and at once otherwise. A row of a list gets its
/// next line long before it comes into sight.
class PaintedView: NSView {
    /// Counts what was drawn, so a picture that comes too late is dropped.
    private var version = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        layerContentsPlacement = .topLeft
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    /// What to show now. AppKit asks in the appearance of the window.
    func picture() -> (any PaintedPicture)? { nil }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    /// What lies around the picture gets the pointer.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { needsDisplay = true }
        super.setFrameSize(newSize)
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    /// Whether someone could see the view before a picture from the background is there.
    private var isNearSight: Bool {
        guard let clip = enclosingScrollView?.contentView else { return true }
        let frame = convert(bounds, to: clip), sight = clip.bounds
        return frame.maxY > sight.minY - sight.height / 4 && frame.minY < sight.maxY + sight.height / 4
    }

    override func updateLayer() {
        version += 1
        guard bounds.width > 0, bounds.height > 0, let picture = picture() else {
            layer?.contents = nil
            return
        }
        let scale = window?.backingScaleFactor ?? 2, space = window?.colorSpace?.cgColorSpace
        layer?.contentsScale = scale
        guard !isNearSight else {
            layer?.contents = picture.image(scale: scale, space: space)
            return
        }
        layer?.contents = nil
        Task { [version] in
            let image = await Painter.shared.draw(picture, scale: scale, space: space)
            if self.version == version { layer?.contents = image }
        }
    }
}

/// Draws one picture after the other. Core Text gets slow when several threads ask it for fonts.
private actor Painter {
    static let shared = Painter()

    func draw(_ picture: any PaintedPicture, scale: CGFloat, space: CGColorSpace?) -> CGImage? { picture.image(scale: scale, space: space) }
}

// MARK: - Short texts

/// The number or the time of a row. With several texts, it shows the first one that fits, like `ViewThatFits` but without building
/// and measuring all of them for every line.
struct PaintedText: NSViewRepresentable {
    /// The longest first. Only the first may be shown where nobody says how much room there is.
    let texts: [String]
    let font: Font
    var isSecondary = false
    /// What VoiceOver says instead of the text.
    var spoken: String?

    /// Digits of one width, so a text is as wide as every other one with the same shape.
    enum Font: Hashable {
        case caption, caption2

        fileprivate var native: NSFont {
            switch self {
            case .caption: .monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .semibold)
            case .caption2: .monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .caption2).pointSize, weight: .medium)
            }
        }
    }

    private struct Shape: Hashable {
        let text: String
        let font: Font
    }

    private static var sizes: [Shape: CGSize] = [:]

    func size(of text: String) -> CGSize {
        let shape = Shape(text: String(text.map { $0.isNumber ? "0" : $0 }), font: font)
        if let known = Self.sizes[shape] { return known }
        let size = NSAttributedString(string: shape.text, attributes: [.font: font.native]).size()
        let whole = CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
        Self.sizes[shape] = whole
        return whole
    }

    func text(in width: CGFloat) -> String { texts.first { size(of: $0).width <= width + 0.5 } ?? texts.last ?? "" }

    func makeNSView(context: Context) -> PaintedTextView { PaintedTextView() }

    func updateNSView(_ view: PaintedTextView, context: Context) {
        view.choose = { text(in: $0) }
        view.style = .init(font: font.native, color: isSecondary ? .secondaryLabelColor : .labelColor)
        view.texts = texts
        view.spoken = spoken
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PaintedTextView, context: Context) -> CGSize? {
        size(of: text(in: proposal.width ?? .infinity))
    }
}

final class PaintedTextView: PaintedView {
    fileprivate struct Style: Equatable {
        var font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        var color = NSColor.labelColor
    }

    fileprivate var spoken: String?
    fileprivate var choose: (CGFloat) -> String = { _ in "" }
    fileprivate var style = Style() {
        didSet { if style != oldValue { needsDisplay = true } }
    }
    fileprivate var texts: [String] = [] {
        didSet { if texts != oldValue { needsDisplay = true } }
    }

    private nonisolated struct Picture: PaintedPicture, @unchecked Sendable {
        /// Never changes after it was made.
        let text: NSAttributedString
        let size: CGSize

        func paint() { text.draw(at: .zero) }
    }

    override func picture() -> (any PaintedPicture)? {
        let color = NSColor(cgColor: style.color.cgColor) ?? style.color
        return Picture(text: NSAttributedString(string: choose(bounds.width), attributes: [.font: style.font, .foregroundColor: color]), size: bounds.size)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityLabel() -> String? { spoken }
    override func accessibilityValue() -> Any? { spoken == nil ? choose(bounds.width) : nil }
}

// MARK: - Texts of several lines

/// Texts below each other that wrap, like a `VStack` of them.
nonisolated struct PaintedParagraphs: Equatable, @unchecked Sendable {
    enum Font { case caption, caption2 }

    struct Text: Equatable {
        let text: String
        let font: Font
        /// May be another one in light and dark.
        let color: NSColor

        fileprivate func attributed(_ color: NSColor) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [
                .font: NSFont.preferredFont(forTextStyle: font == .caption ? .caption1 : .caption2), .foregroundColor: color,
            ])
        }
    }

    var texts: [Text] = []
    var spacing: CGFloat = 0
    /// Free room on the right of the last text, for a button.
    var trailing: CGFloat = 0

    func places(in width: CGFloat) -> [CGRect] {
        var y: CGFloat = 0
        return texts.indices.map { index in
            let width = max(1, width - (index == texts.count - 1 ? trailing : 0))
            let height = texts[index].attributed(texts[index].color).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin
            ).height.rounded(.up)
            defer { y += height + spacing }
            return CGRect(x: 0, y: y, width: width, height: height)
        }
    }
}

/// Always as large as the layout around it says.
struct PaintedParagraphsPicture: NSViewRepresentable {
    let paragraphs: PaintedParagraphs

    func makeNSView(context: Context) -> PaintedParagraphsView { PaintedParagraphsView() }

    func updateNSView(_ view: PaintedParagraphsView, context: Context) { view.paragraphs = paragraphs }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PaintedParagraphsView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

final class PaintedParagraphsView: PaintedView {
    fileprivate(set) var paragraphs = PaintedParagraphs() {
        didSet { if paragraphs != oldValue { needsDisplay = true } }
    }

    private nonisolated struct Picture: PaintedPicture, @unchecked Sendable {
        /// With colors that are the same in every appearance.
        let paragraphs: PaintedParagraphs
        let size: CGSize

        func paint() {
            for (text, place) in zip(paragraphs.texts, paragraphs.places(in: size.width)) {
                text.attributed(text.color).draw(with: place, options: .usesLineFragmentOrigin)
            }
        }
    }

    override func picture() -> (any PaintedPicture)? {
        guard !paragraphs.texts.isEmpty else { return nil }
        var fixed = paragraphs
        fixed.texts = fixed.texts.map { .init(text: $0.text, font: $0.font, color: NSColor(cgColor: $0.color.cgColor) ?? $0.color) }
        return Picture(paragraphs: fixed, size: bounds.size)
    }

    /// Made when VoiceOver asks for them.
    override func accessibilityChildren() -> [Any]? {
        zip(paragraphs.texts, paragraphs.places(in: bounds.width)).map { text, place in
            let element = NSAccessibilityElement()
            element.setAccessibilityRole(.staticText)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(CGRect(x: place.minX, y: bounds.height - place.maxY, width: place.width, height: place.height))
            element.setAccessibilityValue(text.text)
            return element
        }
    }

    override func isAccessibilityElement() -> Bool { false }
}
