import CoreGraphics
import Foundation

// MARK: - 19i A line in the look of a style

/// Draws a line with a choreography as a style of its script says, for the lyrics of a song and for the translation beside them.
struct KaraokeStyledLine {
    /// With what the tags of the line change in it.
    private(set) var style: KaraokeScriptStyle
    /// As on a number pad, like `\an`.
    private(set) var alignment: Int
    /// `\pos`. Nil for a line whose margins say where it is.
    private(set) var position: CGPoint?
    /// Those that are true for all of the line.
    private(set) var tags: [String] = []
    private(set) var blur = 0.0
    var margins: (left: Double, right: Double, vertical: Double)
    let canvas: CGSize
    var layoutRes = (x: 0, y: 0)
    /// How far the line stays from the edge that it belongs to, on top of its margin.
    var away = 0.0

    /// - Parameter leadTags: `{\an8\pos(320,40)\bord3}`. A tag that moves, fades or hides the line makes room for its choreography.
    init(style: KaraokeScriptStyle, leadTags: String = "", canvas: CGSize) {
        (self.style, alignment, margins, self.canvas) = (style, style.alignment, style.margins, canvas)
        for block in leadTags.matches(of: /\{([^}]*)\}/) {
            for tag in CueKaraoke.tags(in: String(block.output.1)) where tag.hasPrefix("\\") { read(tag) }
        }
    }

    private mutating func read(_ tag: String) {
        func number(_ name: String) -> Double? { tag.hasPrefix("\\" + name) ? Double(tag.dropFirst(name.count + 1)) : nil }
        for name in ["move", "pos", "fad", "org", "clip", "iclip", "t("] where tag.hasPrefix("\\" + name) {
            // Where the line ends up is its place.
            let values = tag.drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
            if name == "pos", values.count >= 2 { position = CGPoint(x: values[0], y: values[1]) }
            if name == "move", values.count >= 4 { position = CGPoint(x: values[2], y: values[3]) }
            return
        }
        if let value = number("an") {
            alignment = min(9, max(1, Int(value)))
            return
        }
        // The columns of `[V4+ Styles]`.
        for (name, column) in [("fscx", 11), ("fscy", 12), ("fsp", 13), ("fs", 2), ("bord", 16), ("shad", 17), ("b", 7), ("i", 8)] {
            if let value = number(name), value.isFinite { style.fields[column] = ASSNumber.format(value) }
        }
        if let value = number("blur") {
            blur = max(0, value)
            return
        }
        if tag.hasPrefix("\\fn"), tag.count > 3 { style.fields[1] = String(tag.dropFirst(3)) }
        for (name, column) in [("\\c&", 3), ("\\1c&", 3), ("\\2c&", 4), ("\\3c&", 5)] where tag.hasPrefix(name) {
            style.fields[column] = "&H00" + tag.drop { $0 != "&" }.filter(\.isHexDigit).suffix(6)
        }
        tags.append(tag)
    }

    /// 19j: what the letters of a font are measured with at the place of the line.
    func config(_ look: ScriptTextMeasurer.Style) -> RenderedWidthMeasureConfig {
        RenderedWidthMeasureConfig(
            fontName: look.fontName, fontSize: look.fontSize, bold: look.bold, italic: look.italic, playResX: Int(canvas.width), playResY: Int(canvas.height),
            marginL: Int(margins.left), marginR: Int(margins.right), scaleX: look.scaleX, spacing: look.spacing, layoutResX: layoutRes.x, layoutResY: layoutRes.y
        )
    }

    /// The point that the place of the line is counted from, and what its margins leave.
    var room: (point: CGPoint, span: ClosedRange<Double>) {
        let side = alignment > 6 ? 1.0 : -1
        let edge: Double = alignment > 6 ? margins.vertical : alignment > 3 ? canvas.height / 2 : canvas.height - margins.vertical
        let y = position.map { Double($0.y) } ?? edge, shifted = y + side * away, span = position.map { Double($0.x)...Double($0.x) } ?? margins.left...max(margins.left + 1, canvas.width - margins.right)
        let x = switch alignment % 3 {
        case 1: span.lowerBound
        case 2: (span.lowerBound + span.upperBound) / 2
        default: span.upperBound
        }
        return (CGPoint(x: x, y: shifted), span)
    }

    /// Where the line is, and the point that its place is counted from.
    func layout(_ syllables: [KaraokeTimedText], hasLetters: Bool = false, hasInk: Bool = false) -> (layout: KaraokeLineLayout, point: CGPoint) {
        let (point, span) = room
        let layout = KaraokeLineLayout.horizontal(syllables, config: config(style.text), alignment: alignment, span: span, y: point.y, wraps: position == nil, hasLetters: hasLetters, hasInk: hasInk)
        return (layout, point)
    }

    /// The font size of the script, which the rows of a line are counted in.
    var fontSize: Double { style.text.fontSize }

    /// - Parameters:
    ///   - plainText: For a line without syllables: all of it as `.ass` writes it.
    ///   - isFixed: Whether the line has a point of its own even while nothing moves. A player then leaves it there.
    ///   - isOverParticles: 21i: whether anything of the song or the file draws particles. Nil when only this line counts.
    func events(
        _ syllables: [KaraokeTimedText], plainText: String? = nil, fill: KaraokeTagStyle, animation: KaraokeAnimation, place: KaraokeLinePlace, durationCs: Int, isFixed: Bool,
        isOverParticles: Bool? = nil, escape: (String) -> String
    ) -> [KaraokeAnimatedEvent] {
        let (layout, point) = layout(syllables, hasLetters: animation.needsLetters, hasInk: animation.needsInk), look = style.text
        var animator = KaraokeLineAnimator(
            animation: animation, fill: fill, durationCs: durationCs, box: layout.box, canvas: canvas, fontSize: look.fontSize, tags: tags, alignment: alignment == style.alignment ? "" : "\\an\(alignment)",
            seed: KaraokeDice.seed(syllables.map(\.text).joined()), splits: KaraokeLineAnimator.splits(animation, layout), place: place
        )
        animator.preventsAutoWrap = !animation.isEmpty && !layout.hasSoftWrap
        (animator.fontScale, animator.fontSpacing) = (CGSize(width: look.scaleX / 100, height: look.scaleY / 100), look.spacing)
        (animator.isSung, animator.plainText) = (plainText == nil, plainText)
        animator.isOverParticles = isOverParticles
        let colors = KaraokeLineAnimator.colors(sung: style.primaryHex, next: plainText == nil ? style.secondaryHex : style.primaryHex, outline: style.outlineHex, glow: "")
        return animator.events(
            syllables, layout: layout, anchor: .init(point: point, isFixed: isFixed || position != nil || away > 0),
            looks: [.init(colors: colors, outline: style.outline, shadow: style.shadow, blur: blur, layer: 0)], escape: escape
        ).flatMap(\.self)
    }

    /// The words of a line without syllables, for the ways that treat them one by one. All of them change hands in the middle.
    static func words(_ text: String, durationCs: Int) -> [KaraokeTimedText] {
        KaraokeSyllabifier.split(text, splitsMorae: false).map { KaraokeTimedText(text: $0, startCs: durationCs / 2, endCs: durationCs / 2) }
    }
}
