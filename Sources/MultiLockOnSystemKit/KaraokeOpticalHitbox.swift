import CoreGraphics
import CoreText
import Foundation

// MARK: - 19q Where a guide and a letter really touch

/// The painted part of an icon. All icons share one box of 200 by 200, but a cloud fills only the middle of it. With this, the lowest
/// painted point of a guide lands on a letter, also when it is turned or flat, and not the edge of its box.
public struct KaraokeOpticalHitbox: Equatable, Sendable {
    /// Around everything that can be seen, in units of a drawing around the point 0, 0. The vertical axis points down.
    public let bounds: CGRect
    /// The corners of the smallest shape without dents around all of it. Nothing else can touch a straight line first.
    private let hull: [CGPoint]

    /// Of all layers that leave any color on the video. Nil when there is none.
    public init?(_ icon: CompositeVectorIcon) {
        self.init(icon.layers.filter { (0..<0xFF).contains(255 * (1 - min(1, max(0, $0.opacity)))) }.map(\.outline))
    }

    /// The ball, which is a drawing of 20 by 20.
    static let ball = Self([VectorOutline(drawing: KaraokeParticleShape.bokeh.drawing)])

    init?(_ outlines: [VectorOutline]) {
        // The points that pull a curve are outside of it, so only the way itself counts.
        let points = outlines.flatMap(\.contours).flatMap(\.corners)
        let x = points.map(\.x), y = points.map(\.y)
        guard let left = x.min(), let right = x.max(), let top = y.min(), let bottom = y.max() else { return nil }
        (bounds, hull) = (CGRect(x: left, y: top, width: right - left, height: bottom - top), Self.hull(of: points))
    }

    /// How far the paint reaches below the point 0, 0 of the icon: what is between the place of a guide and the letter that it touches.
    /// - Parameters:
    ///   - impactAngle: `\frz`, in degrees.
    ///   - scaleY: `\fscy`, 1 for its own size. A player changes the size first, and turns it then.
    public func bottomInkExtentY(at impactAngle: Double = 0, scaleY: Double = 1, scaleX: Double = 1) -> Double {
        extent(toward: CGVector(dx: 0, dy: 1), at: impactAngle, scale: CGSize(width: scaleX, height: scaleY))
    }

    /// The same for any side. Beside a column, a guide touches the letters with its left edge.
    func extent(toward side: CGVector, at angle: Double, scale: CGSize) -> Double {
        let turn = angle * .pi / 180, (c, s) = (cos(turn), sin(turn))
        return hull.map { point in
            let (x, y) = (point.x * scale.width, point.y * scale.height)
            return (x * c + y * s) * side.dx + (y * c - x * s) * side.dy
        }.max() ?? 0
    }

    /// Andrew's monotone chain.
    private static func hull(of points: [CGPoint]) -> [CGPoint] {
        let sorted = points.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        guard sorted.count > 2 else { return sorted }
        func half(_ points: some Sequence<CGPoint>) -> [CGPoint] {
            var chain: [CGPoint] = []
            for point in points {
                while chain.count > 1 {
                    let (a, b) = (chain[chain.count - 2], chain[chain.count - 1])
                    guard (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x) <= 0 else { break }
                    chain.removeLast()
                }
                chain.append(point)
            }
            return chain
        }
        return half(sorted).dropLast() + half(sorted.reversed()).dropLast()
    }
}

// MARK: - Letters

extension KaraokeOpticalHitbox {
    /// Less than this share of the font size above the baseline is no letter to land on, such as an underline.
    private static let lowest = 0.2

    /// Whether a syllable has something to land on. A guide goes on in its arc over spaces and punctuation.
    static func hasLetters(_ text: String) -> Bool { text.contains { !$0.isWhitespace && !$0.isPunctuation } }

    /// How far the ink of each syllable reaches from the middle of its text toward the guide, in pixels of the script and without its
    /// outline: up from a row, and to the right of a column. Nil for a syllable without a letter.
    static func reaches(_ sizes: [RenderedSyllableMeasurement], config: RenderedWidthMeasureConfig, isVertical: Bool = false) -> [Double?] {
        var fonts = LibassFontMatcher(fontName: config.fontName, bold: config.bold, italic: config.italic)
        return sizes.map { size in
            guard hasLetters(size.text) else { return nil }
            // libass turns letters from this one on upright in a column. The others lie on their side, with their tops to the right.
            func isUpright(_ letter: Character) -> Bool { isVertical && (letter.unicodeScalars.first?.value ?? 0) >= 0x02F1 }
            let middle = (size.ascent - size.descent) / 2
            return size.text.filter { !$0.isWhitespace }.compactMap { letter -> Double? in
                guard let ink = ink(of: letter, font: fonts.font(for: letter), fontSize: config.fontSize) else { return nil }
                if isUpright(letter) { return ink.box.maxX - ink.advance / 2 }
                return ink.box.maxY >= lowest * config.fontSize ? ink.box.maxY - middle : nil
            }.max()
        }
    }

    /// The box of what a letter paints, from its place on the baseline with the vertical axis pointing up, and how far the next one is
    /// away from it. Nil for a letter that paints nothing.
    static func ink(of letter: Character, font: CTFont, fontSize: Double) -> (box: CGRect, advance: Double)? {
        guard let string = CFAttributedStringCreate(kCFAllocatorDefault, String(letter) as CFString, [kCTFontAttributeName: font] as CFDictionary) else { return nil }
        let line = CTLineCreateWithAttributedString(string), box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds), advance = CTLineGetTypographicBounds(line, nil, nil, nil)
        guard box.width > 0, box.height > 0, box.width.isFinite, box.height.isFinite, advance.isFinite, let cell = KaraokeEngine.libassCell(font), cell.ascent + cell.descent > 0 else { return nil }
        // libass scales a font until its ascent and descent fill the size of the style.
        let scale = fontSize / (cell.ascent + cell.descent) / Double(CTFontGetSize(font))
        return (CGRect(x: box.minX * scale, y: box.minY * scale, width: box.width * scale, height: box.height * scale), advance * scale)
    }

    /// The same with a value for the syllables without a letter too. The middle of a text moves with the height of its font, such as one
    /// for Japanese, so their way is measured from the baseline that all of them share.
    static func leveled(_ reaches: [Double?], _ sizes: [RenderedSyllableMeasurement]) -> [Double?] {
        guard reaches.contains(where: { $0 == nil }), reaches.contains(where: { $0 != nil }) else { return reaches }
        let middles = sizes.map { ($0.ascent - $0.descent) / 2 }
        return zip(smooth(zip(reaches, middles).map { reach, middle in reach.map { $0 + middle } }, usual: 0), middles).map { $0 - $1 }
    }

    /// A height for every syllable. One without a letter lies on the straight way between its neighbors, so the guide never falls down
    /// to the baseline there.
    /// - Parameter usual: For a line without any letter.
    static func smooth(_ reaches: [Double?], usual: Double) -> [Double] {
        reaches.indices.map { place in
            if let own = reaches[place] { return own }
            let before = reaches[..<place].lastIndex { $0 != nil }, after = reaches[place...].firstIndex { $0 != nil }
            switch (before.flatMap { reaches[$0] }, after.flatMap { reaches[$0] }) {
            case (let one?, let next?): return one + (next - one) * Double(place - before!) / Double(after! - before!)
            case (let one?, nil): return one
            case (nil, let next?): return next
            case (nil, nil): return usual
            }
        }
    }
}
