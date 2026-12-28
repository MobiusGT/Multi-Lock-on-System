import AppKit
import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20o What a row of Classic shows

/// The handle, the number, the times and the text of a row, drawn into one picture.
///
/// A flick shows three more rows in every frame. SwiftUI measures each of these texts and gives it a view and a layer of its own,
/// which for three rows is most of a frame at 120 Hz. A row gets its next line long before it comes into sight, so its picture is
/// made in the background. What can be clicked, has help or is typed in stays SwiftUI.
struct ClassicRowFace: NSViewRepresentable {
    nonisolated struct Content: Equatable, Sendable {
        let index: Int
        let start: String
        let end: String
        /// Nil while the text is edited in its row.
        let text: String?
        let marks: [SubtitleSquiggle]
        let isItalic: Bool
        let isNoise: Bool
    }

    let content: Content
    /// For VoiceOver, which can move the line without a mouse.
    let step: @MainActor (Int) -> Void

    func makeNSView(context: Context) -> ClassicRowFaceView { ClassicRowFaceView() }

    func updateNSView(_ view: ClassicRowFaceView, context: Context) {
        view.step = step
        view.content = content
    }

    /// Always the room of the row.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ClassicRowFaceView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 0, height: LayoutMetric.classicRowHeight))
    }
}

final class ClassicRowFaceView: PaintedView {
    var content: ClassicRowFace.Content? {
        didSet {
            guard content != oldValue else { return }
            elements = nil
            needsDisplay = true
        }
    }
    var step: (@MainActor (Int) -> Void)?
    private var elements: [NSAccessibilityElement]?

    override func setFrameSize(_ newSize: NSSize) {
        if newSize != frame.size { elements = nil }
        super.setFrameSize(newSize)
    }

    override func picture() -> (any PaintedPicture)? {
        content.map { ClassicRowPicture(content: $0, columns: .init(bounds.size), size: bounds.size, scale: window?.backingScaleFactor ?? 2, style: .now) }
    }

    // MARK: VoiceOver

    /// Made when VoiceOver asks for them, so a list that scrolls does nothing for it.
    override func accessibilityChildren() -> [Any]? {
        if let elements { return elements }
        guard let content else { return [] }
        let columns = ClassicRowPicture.Columns(bounds.size)
        func element(_ role: NSAccessibility.Role, in frame: CGRect) -> NSAccessibilityElement {
            let element = NSAccessibilityElement()
            element.setAccessibilityRole(role)
            element.setAccessibilityParent(self)
            element.setAccessibilityFrameInParentSpace(CGRect(x: frame.minX, y: bounds.height - frame.maxY, width: frame.width, height: frame.height))
            return element
        }
        let handle = element(.image, in: columns.handle)
        handle.setAccessibilityLabel("Move line \(content.index)")
        handle.setAccessibilityCustomActions([("Move Up", -1), ("Move Down", 1)].map { name, distance in
            NSAccessibilityCustomAction(name: name) { [weak self] in
                self?.step?(distance)
                return true
            }
        })
        let texts = [
            (String(format: "%03d", content.index), columns.number), (content.start, columns.start), (content.end, columns.end),
            (content.text.map(ClassicText.oneLine) ?? "", columns.text),
        ].filter { !$0.0.isEmpty }.map { text, frame in
            let element = element(.staticText, in: frame)
            element.setAccessibilityValue(text)
            return element
        }
        elements = [handle] + texts
        return elements
    }

    override func isAccessibilityElement() -> Bool { false }
}

/// Everything that the picture of a row depends on.
private nonisolated struct ClassicRowPicture: PaintedPicture {
    struct Columns: Sendable {
        let handle, number, start, end, text: CGRect

        @MainActor init(_ size: CGSize) {
            var x = Space.xs
            func next(_ width: CGFloat) -> CGRect {
                defer { x += width + Space.sm }
                return CGRect(x: x, y: 0, width: width, height: size.height)
            }
            handle = next(Space.xxl)
            number = next(LayoutMetric.classicNumberWidth)
            start = next(LayoutMetric.classicTimeWidth)
            end = next(LayoutMetric.classicTimeWidth)
            text = CGRect(x: LayoutMetric.classicTextInset, y: 0, width: max(0, size.width - LayoutMetric.classicTextInset - Space.xs), height: size.height)
        }
    }

    /// The fonts, and the colors and the symbol in the appearance of the window. Nothing changes them once they are made, so any
    /// thread can draw with them.
    struct Style: @unchecked Sendable {
        let numberFont, timeFont, textFont, italicFont: NSFont
        let cutOff: NSParagraphStyle
        let primary, secondary: NSColor
        let marks: SquiggleColors
        /// Opaque, because a symbol would take the opacity of its color twice.
        let handle: CGImage?
        let handleSize: CGSize
        /// The part of the picture that SwiftUI puts in the middle, from its bottom.
        let handleShape: CGRect

        @MainActor private static var known: [NSAppearance.Name: Style] = [:]

        /// For the appearance that AppKit draws with at the moment.
        @MainActor static var now: Style {
            let name = NSAppearance.currentDrawing().name
            if let style = known[name] { return style }
            let style = Style()
            known[name] = style
            return style
        }

        @MainActor private init() {
            let small = NSFont.preferredFont(forTextStyle: .caption1).pointSize, style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            cutOff = style
            numberFont = .monospacedDigitSystemFont(ofSize: small, weight: .semibold)
            timeFont = .monospacedDigitSystemFont(ofSize: small, weight: .regular)
            (textFont, italicFont) = (SubtitleTextField.font(.callout, isItalic: false), SubtitleTextField.font(.callout, isItalic: true))
            func fixed(_ color: NSColor) -> NSColor { NSColor(cgColor: color.cgColor) ?? color }
            (primary, secondary) = (fixed(.labelColor), fixed(.secondaryLabelColor))
            marks = SquiggleColors(spelling: fixed(NSColor(Surface.danger)), punctuation: fixed(NSColor(Surface.warning)), ground: fixed(NSColor(Surface.warningFill)))
            let image = NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil)?.withSymbolConfiguration(
                .init(pointSize: textFont.pointSize, weight: .medium).applying(.init(paletteColors: [secondary.withAlphaComponent(1)]))
            )
            (handleSize, handleShape) = (image?.size ?? .zero, image?.alignmentRect ?? .zero)
            // Sharp on every screen.
            var frame = CGRect(origin: .zero, size: handleSize)
            handle = image?.cgImage(forProposedRect: &frame, context: nil, hints: [.ctm: AffineTransform(scale: 2)])
        }
    }

    let content: ClassicRowFace.Content
    let columns: Columns
    let size: CGSize
    let scale: CGFloat
    let style: Style

    private var font: NSFont { content.isItalic ? style.italicFont : style.textFont }

    /// Nil while the text is edited in its row.
    private var line: NSAttributedString? {
        content.text.map { text in
            let marked = ClassicText.marked(text, with: content.marks, style.marks)
            marked.addAttributes(
                [.font: font, .foregroundColor: content.isNoise ? style.secondary : style.primary, .paragraphStyle: style.cutOff],
                range: NSRange(location: 0, length: marked.length)
            )
            return marked
        }
    }

    /// The picture ends with its text. Italic letters lean out of their line a little.
    var paintedWidth: CGFloat {
        line.map { columns.text.minX + min($0.size().width.rounded(.up) + Space.xs, columns.text.width) } ?? columns.end.maxX
    }

    func paint() {
        if let handle = style.handle, let canvas = NSGraphicsContext.current?.cgContext {
            let shape = style.handleShape
            let place = CGPoint(
                x: columns.handle.midX - shape.midX, y: (size.height - shape.height) / 2 - (style.handleSize.height - shape.maxY)
            )
            canvas.saveGState()
            // A picture is drawn from its bottom.
            canvas.translateBy(x: (place.x * scale).rounded() / scale, y: (place.y * scale).rounded() / scale + style.handleSize.height)
            canvas.scaleBy(x: 1, y: -1)
            canvas.setAlpha(style.secondary.alphaComponent)
            canvas.draw(handle, in: CGRect(origin: .zero, size: style.handleSize))
            canvas.restoreGState()
        }
        draw(String(format: "%03d", content.index), style.numberFont, style.primary, in: columns.number)
        draw(content.start, style.timeFont, style.secondary, in: columns.start)
        draw(content.end, style.timeFont, style.secondary, in: columns.end)
        if let line { draw(line, in: columns.text) }
    }

    private func draw(_ text: String, _ font: NSFont, _ color: NSColor, in column: CGRect) {
        draw(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style.cutOff]), in: column)
    }

    /// In the middle of the row, like SwiftUI.
    private func draw(_ line: NSAttributedString, in column: CGRect) {
        let height = line.size().height.rounded(.up)
        line.draw(
            with: CGRect(x: column.minX, y: ((column.height - height) / 2 * scale).rounded() / scale, width: column.width, height: height),
            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine]
        )
    }
}

/// The text of a line in one row, with what is wrong in it underlined as in the editor. The spelling was looked up in the background.
nonisolated enum ClassicText {
    /// A space is as long as a line break, so every mark stays at its word.
    static func oneLine(_ text: String) -> String { text.replacingOccurrences(of: "\n", with: " ") }

    /// Whether a row with so much room cuts the text off.
    static func isCutOff(_ text: String, isItalic: Bool, in width: CGFloat) -> Bool {
        let line = NSAttributedString(string: oneLine(text), attributes: [.font: SubtitleTextField.font(.callout, isItalic: isItalic)])
        return line.size().width.rounded(.up) > width
    }

    static func marked(_ text: String, with marks: [SubtitleSquiggle], _ colors: SquiggleColors) -> NSMutableAttributedString {
        let line = NSMutableAttributedString(string: oneLine(text))
        for mark in marks where mark.range.upperBound <= line.length { line.addAttributes(colors.line(of: mark), range: mark.range) }
        return line
    }
}
