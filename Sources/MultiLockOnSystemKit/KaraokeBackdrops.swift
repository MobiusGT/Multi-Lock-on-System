import CoreGraphics
import Foundation

// MARK: - 19h Shapes behind a syllable

/// Drawings for the layer below the text: all of `KaraokeParticleShape`, and some that only make sense there. Original, CC0.
public enum KaraokeBackdropShape: String, CaseIterable, Codable, Sendable {
    case sparkle, star, heart, sakuraPetal, bokeh, musicNote, diamond, feather, ember, lightning, bubble, confetti
    case snowflake, raindrop, flameWisp, butterfly, crescentMoon, pixelSquare
    case hollowRing, hexagon, underlineBar, brushstroke, lensFlare

    /// The one that also flies around syllables. Nil for those that do not.
    public var particle: KaraokeParticleShape? { KaraokeParticleShape(rawValue: rawValue) }

    public var drawing: String {
        switch self {
        case .hollowRing: "m 0 -10 b 6 -10 10 -6 10 0 b 10 6 6 10 0 10 b -6 10 -10 6 -10 0 b -10 -6 -6 -10 0 -10"
        case .hexagon: "m 0 -10 l 9 -5 l 9 5 l 0 10 l -9 5 l -9 -5"
        case .underlineBar: "m -10 -1 l 10 -1 l 10 1 l -10 1"
        case .brushstroke: "m -14 2 b -6 -4 6 -5 14 -2 b 8 4 -4 5 -14 2"
        case .lensFlare: "m 0 -14 l 1 -1 l 14 0 l 1 1 l 0 14 l -1 1 l -14 0 l -1 -1"
        default: particle?.drawing ?? ""
        }
    }
}

extension KaraokeLineAnimator {
    /// The same drawing with its top left corner on the point 0, 0. libass and VSFilter measure a drawing from its corner to its
    /// opposite corner and put it down from the point 0, 0, so one that is drawn around that point would stand half its size too far
    /// up and to the left. That is a lot for a shape as large as a syllable.
    static func fromCorner(_ drawing: String) -> String {
        let words = drawing.split(separator: " "), numbers = words.compactMap { Int($0) }
        guard let left = stride(from: 0, to: numbers.count, by: 2).map({ numbers[$0] }).min(), let top = stride(from: 1, to: numbers.count, by: 2).map({ numbers[$0] }).min() else { return drawing }
        var place = 0
        return words.map { word in
            guard let number = Int(word) else { return String(word) }
            defer { place += 1 }
            return String(number - (place.isMultiple(of: 2) ? left : top))
        }.joined(separator: " ")
    }

    /// 20n: a part of a drawing in a square of 100 units, from its own corner, and how far its middle is from the middle of the square.
    static func partOfSquare(_ drawing: String) -> (path: String, x: Double, y: Double) {
        let numbers = drawing.split(separator: " ").compactMap { Double($0) }
        func middle(_ first: Int) -> Double {
            let own = stride(from: first, to: numbers.count, by: 2).map { numbers[$0] }
            return ((own.min() ?? 0) + (own.max() ?? 100) - 100) / 200
        }
        return (fromCorner(drawing), middle(0), middle(1))
    }
}

/// What the shape does while its syllable is sung.
public enum BackdropPopVariant: String, CaseIterable, Codable, Sendable {
    /// Hollow shapes that spread out one after the other.
    case hollowExpandingRipple
    case solidStampPop
    /// Two hollow shapes close behind each other.
    case doubleRingShockwave
    /// Turns while it spreads out.
    case rotatingShapeBloom
    /// Stays until the line ends.
    case popAndHold
    /// Closes in on the syllable before it is sung.
    case preSyllableAnticipation
    case glowingUnderlineBar
    /// `\clip`, along the syllable.
    case brushstrokeWipe
    /// For a moment, at the corner of the syllable.
    case lensFlareGlint
    case equalizerBars
    case spotlightBeam
    /// Flickers for as long as the syllable is sung.
    case auraFlameBackdrop

    /// Whether it draws the shape that was chosen. The others have one of their own.
    public var usesShape: Bool {
        switch self {
        case .glowingUnderlineBar, .brushstrokeWipe, .lensFlareGlint, .equalizerBars, .spotlightBeam: false
        default: true
        }
    }

    /// For one syllable, when the line has room for all of them.
    var eventsEach: Int {
        switch self {
        case .hollowExpandingRipple, .equalizerBars: 4
        case .doubleRingShockwave: 2
        default: 1
        }
    }
}

/// The fifth slot of an animation: one shape behind each syllable, below everything else.
public struct BehindSyllableBackdrop: Codable, Equatable, Hashable, Sendable {
    public static let scaleRange = 0.5...2.0
    public static let opacityRange = 0.1...1.0
    public static let speedRange = 0.5...3.0

    public var shape: KaraokeBackdropShape
    public var variant: BackdropPopVariant
    /// Of the usual size, which grows with the syllable.
    public var scale: Double
    public var opacity: Double
    public var speed: Double
    /// `#RRGGBB`. Empty follows the colors of the line.
    public var primaryHex: String
    public var accentHex: String
    /// 19j: a picture of its own in place of `shape`, for the variants that draw one. Nil without one, as in everything that was saved
    /// before.
    public var icon: CompositeVectorIcon?

    public init(
        shape: KaraokeBackdropShape = .hollowRing, variant: BackdropPopVariant = .hollowExpandingRipple, scale: Double = 1, opacity: Double = 0.7, speed: Double = 1,
        primaryHex: String = "", accentHex: String = "", icon: CompositeVectorIcon? = nil
    ) {
        (self.shape, self.variant, self.scale, self.opacity, self.speed) = (shape, variant, scale, opacity, speed)
        (self.primaryHex, self.accentHex, self.icon) = (primaryHex, accentHex, icon)
    }

    /// The icon that is drawn.
    var shownIcon: CompositeVectorIcon? { variant.usesShape ? icon : nil }

    /// Also for values from a file that someone edited.
    var safe: Self {
        func clamped(_ value: Double, _ range: ClosedRange<Double>, _ usual: Double) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : usual
        }
        var copy = self
        (copy.scale, copy.opacity, copy.speed) = (clamped(scale, Self.scaleRange, 1), clamped(opacity, Self.opacityRange, 0.7), clamped(speed, Self.speedRange, 1))
        return copy
    }

    /// A shape or variant that this version does not know is an error, and the animation then has no backdrop.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys, _ usual: Double) -> Double { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? usual }
        func text(_ key: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: key)) ?? "" }
        self.init(
            shape: try c.decode(KaraokeBackdropShape.self, forKey: .shape), variant: try c.decode(BackdropPopVariant.self, forKey: .variant), scale: number(.scale, 1),
            opacity: number(.opacity, 0.7), speed: number(.speed, 1), primaryHex: text(.primaryHex), accentHex: text(.accentHex),
            icon: try? c.decodeIfPresent(CompositeVectorIcon.self, forKey: .icon)
        )
        self = safe
    }
}

// MARK: - Their events

extension KaraokeLineAnimator {
    static let backdropLayer = 0

    /// Ruby is too small for shapes, so a text without room for particles has none of these either.
    var hasBackdrop: Bool { animation.backdrop != nil && particleLimit > 0 }

    /// One event of a backdrop. Times are hundredths of a second of the line.
    private struct Shape {
        var startCs: Int
        var endCs: Int
        var place: String
        var tags: String
        var drawing: String
        /// As on a number pad.
        var alignment = 5
    }

    /// The shapes behind a line, in the order of its syllables. They end with the line at the latest.
    func backdropEvents(_ pieces: [KaraokeLineLayout.Piece], look: Look, limit: Int) -> [KaraokeAnimatedEvent] {
        guard hasBackdrop, let backdrop = animation.backdrop?.safe, let colors = look.colors, limit > 0 else { return [] }
        let sung = pieces.enumerated().filter { $0.element.endCs > $0.element.startCs }, inks = backdrop.shownIcon?.inks() ?? []
        let each = min(backdrop.variant.eventsEach, max(1, limit / max(1, sung.count * max(1, inks.count))))
        let hues = (ASSExporter.assColorCode(fromHex: backdrop.primaryHex) ?? colors.flashOutline, ASSExporter.assColorCode(fromHex: backdrop.accentHex) ?? colors.sung)
        let settled = settled(pieces)
        /// 19k: a loud syllable has a larger and clearer shape behind it.
        func own(_ piece: KaraokeLineLayout.Piece) -> BehindSyllableBackdrop {
            var copy = backdrop
            let gain = gain(.backdrop, of: piece)
            (copy.scale, copy.opacity) = (backdrop.scale * gain, min(1, backdrop.opacity * gain))
            return copy
        }
        guard inks.isEmpty else {
            // 19j: the layers of an icon one after the other, so each one is on top of the one before it.
            var events: [KaraokeAnimatedEvent] = []
            let step = max(1, Int((Double(sung.count * each * inks.count) / Double(limit)).rounded(.up)))
            for (number, item) in sung.enumerated() where number.isMultiple(of: step) {
                let layers = inks.map { shapes(own(item.element), behind: item.element, number: item.offset, count: each, colors: hues, settled: settled, ink: $0) }
                for place in layers[0].indices {
                    let end = min(durationCs, layers[0][place].endCs)
                    guard layers[0][place].startCs >= 0, end - layers[0][place].startCs >= 6, events.count + layers.count <= limit else { continue }
                    events += layers.map { layer in
                        let shape = layer[place]
                        return KaraokeAnimatedEvent(
                            startCs: shape.startCs, endCs: end, layer: Self.backdropLayer, text: "{\\an\(shape.alignment)\(shape.place)\\shad0\(shape.tags)\\p1}\(shape.drawing){\\p0}"
                        )
                    }
                }
            }
            return events
        }
        // 19q: another drawing of the same thing behind the next syllable.
        let variety = variety, deck = KaraokeSilhouetteDeck(backdrop)
        let events = sung.enumerated().flatMap { order, item in
            let (place, piece) = item, draw = deck.flatMap { variety?.draw($0, syllable: order) }
            return shapes(own(piece), behind: piece, number: place, count: each, colors: hues, settled: settled, draw: draw).compactMap { shape -> KaraokeAnimatedEvent? in
                let end = min(durationCs, shape.endCs)
                guard shape.startCs >= 0, end - shape.startCs >= 6 else { return nil }
                return KaraokeAnimatedEvent(
                    startCs: shape.startCs, endCs: end, layer: Self.backdropLayer, text: "{\\an\(shape.alignment)\(shape.place)\\shad0\(shape.tags)\\p1}\(draw?.drawing ?? Self.fromCorner(shape.drawing)){\\p0}"
                )
            }
        }
        return Array(events.prefix(limit))
    }

    private func shapes(
        _ backdrop: BehindSyllableBackdrop, behind piece: KaraokeLineLayout.Piece, number: Int, count: Int, colors: (primary: String, accent: String), settled: Range<Int>,
        ink: CompositeVectorIcon.Ink? = nil, draw: KaraokeEffectVariationEngine.Draw? = nil
    ) -> [Shape] {
        let px = unit, center = piece.center, start = piece.startCs, length = piece.endCs - piece.startCs, sung = max(30, length)
        // A shape is 20 pixels wide. At this size it is as high as the text, or a little wider for a long syllable.
        let usual = 5 * min(1.5 * fontSize, max(fontSize, 0.9 * piece.length)) * backdrop.scale / (ink == nil ? 1 : CompositeVectorIcon.sizeFactor) * (draw?.factor ?? 1)
        func time(_ cs: Double) -> Int { max(6, Int((cs / backdrop.speed / (draw?.speed ?? 1)).rounded())) }
        // 19q: how it stands, and how far it spreads out.
        let turn = draw?.turn ?? "", tilt = draw?.tilt ?? 0, spread = draw?.spread ?? 1
        func point(_ x: Double, _ y: Double) -> String { "\(Self.pixels(x)),\(Self.pixels(y))" }
        /// Along the direction of reading, and away from the line.
        func beside(_ along: Double, _ away: Double) -> CGPoint { isVertical ? CGPoint(x: center.x + away, y: center.y + along) : CGPoint(x: center.x + along, y: center.y - away) }
        func still(_ point: CGPoint) -> String { "\\pos(\(Self.pixels(point.x)),\(Self.pixels(point.y)))" }
        func size(_ part: Double) -> String { "\\fscx\(Self.pixels(usual * part))\\fscy\(Self.pixels(usual * part))" }
        /// From 0, which cannot be seen, to 1.
        func alpha(_ part: Double) -> String { String(format: "&H%02X&", Int((255 * (1 - min(1, max(0, part)))).rounded())) }
        // What follows the singing takes longer when it is slow, but never longer than the line.
        let sweep = min(durationCs - start, max(6, Int(Double(length) / backdrop.speed)))
        let opaque = alpha(backdrop.opacity), blur = { (value: Double) in Self.blurTag(value * px) }
        /// Only its edges, or all of it. A ring is never full.
        /// 19j: a layer of an icon is always full, because its colors are areas.
        func paint(_ color: String, isHollow: Bool, width: Double = 2) -> String {
            if let ink { return "\\1c\(ink.color ?? color)\\1a\(ink.alpha(backdrop.opacity))\\bord0" }
            return isHollow || backdrop.shape == .hollowRing ? "\\1a&HFF&\\3c\(color)\\3a\(opaque)\\bord\(Self.pixels(width * px))" : "\\1c\(color)\\1a\(opaque)\\bord0"
        }
        func gone(isHollow: Bool) -> String { ink == nil && (isHollow || backdrop.shape == .hollowRing) ? "\\3a&HFF&" : "\\1a&HFF&" }
        let drawing = ink?.drawing ?? backdrop.shape.drawing
        switch backdrop.variant {
        case .hollowExpandingRipple:
            let life = time(65), step = min(time(14), max(6, sung / count))
            return (0..<count).map { ring in
                Shape(startCs: start + ring * step, endCs: start + ring * step + life, place: still(center),
                      tags: "\(paint(ring.isMultiple(of: 2) ? colors.primary : colors.accent, isHollow: true, width: 1.8))\(turn)\(blur(0.6))\(size(0.1))\\t(\(size(2 * spread))\(gone(isHollow: true)))", drawing: drawing) // grid: ok a line width in the script
            }
        case .doubleRingShockwave:
            let life = time(50)
            return (0..<count).map { ring in
                Shape(startCs: start + 9 * ring, endCs: start + 9 * ring + life, place: still(center),
                      tags: "\(paint(ring == 0 ? colors.primary : colors.accent, isHollow: true, width: 2.5))\(turn)\(blur(1.5))\(size(0.2))\\t(0,\(life * 10),0.6,\(size(2.2 * spread))\(gone(isHollow: true)))", drawing: drawing) // grid: ok a line width in the script
            }
        case .solidStampPop:
            let life = time(Double(min(90, max(45, length + 20)))), hit = life * 2
            return [Shape(startCs: start, endCs: start + life, place: still(center),
                          tags: "\(paint(colors.primary, isHollow: false))\(turn)\(blur(0.8))\(size(0.05))\\t(0,\(hit),\(size(1.35)))\\t(\(hit),\(hit * 2),\(size(1.1)))\\t(\(life * 6),\(life * 10),\(gone(isHollow: false)))", drawing: drawing)]
        case .rotatingShapeBloom:
            let life = time(Double(min(110, max(50, length + 25)))), way = number.isMultiple(of: 2) ? 120 : -120
            return [Shape(startCs: start, endCs: start + life, place: still(center),
                          tags: "\(paint(colors.primary, isHollow: false))\(blur(1.2))\(size(0.2))\(draw?.isMirrored == true ? "\\fry180" : "")\\frz\(Self.pixels(tilt))\\t(\(size(1.8 * spread))\\frz\(Self.pixels(Double(way) + tilt))\(gone(isHollow: false)))", drawing: drawing)]
        case .popAndHold:
            let end = max(piece.endCs, settled.upperBound / 10), hit = 10 * time(9)
            return [Shape(startCs: start, endCs: end, place: still(center),
                          tags: "\(paint(colors.primary, isHollow: false))\(turn)\(blur(0.8))\(size(0.05))\\fad(0,200)\\t(0,\(hit),\(size(1.3)))\\t(\(hit),\(hit * 2),\(size(1.05)))", drawing: drawing)]
        case .preSyllableAnticipation:
            let early = min(start, time(15)), stays = time(16)
            return [Shape(startCs: start - early, endCs: start + stays, place: still(center),
                          tags: "\(paint(colors.primary, isHollow: true, width: 2.2))\(turn)\(blur(0.8))\(size(2.4))\\fad(\(early * 6),\(stays * 8))\\t(0,\(max(10, early * 10)),\(size(0.9)))\\t(\(max(10, early * 10)),\((early + stays) * 10),\(size(1.1)))", drawing: drawing)] // grid: ok a line width in the script
        case .glowingUnderlineBar:
            let wide = Self.pixels(5 * piece.length), high = Self.pixels(150 * px * backdrop.scale), turned = isVertical ? "\\frz-90" : ""
            return [Shape(startCs: start, endCs: start + max(length, sweep) + 20, place: still(beside(0, -0.56 * fontSize)),
                          tags: "\\1c\(colors.primary)\\1a\(opaque)\\3c\(colors.primary)\\3a\(alpha(backdrop.opacity / 2))\\bord\(Self.pixels(px))\(blur(2))\(turned)\\fscx0\\fscy\(high)\\fad(0,200)\\t(0,\(sweep * 10),\\fscx\(wide))",
                          drawing: KaraokeBackdropShape.underlineBar.drawing)]
        case .brushstrokeWipe:
            let life = length + 45, half = 0.64 * piece.length + 6 * px, high = 0.7 * fontSize * backdrop.scale, drawn = min(length * 10, 10 * time(22))
            func clip(_ part: Double) -> String {
                let (low, end) = isVertical ? (center.y - half, center.y - half + 2 * half * part) : (center.x - half, center.x - half + 2 * half * part), side = isVertical ? center.x : center.y
                let (a, b, c, d) = (Int(low.rounded()), Int(end.rounded()), Int((side - high).rounded()), Int((side + high).rounded()))
                return isVertical ? "\\clip(\(c),\(a),\(d),\(b))" : "\\clip(\(a),\(c),\(b),\(d))"
            }
            // The drawing is 28 pixels wide and 9 high.
            let stroke = draw.map { KaraokeSilhouetteDeck.size(of: $0.drawing) } ?? CGSize(width: 28, height: 9) // grid: ok the size of the drawing of a brushstroke
            return [Shape(startCs: start, endCs: start + life, place: still(center),
                          tags: "\\1c\(colors.primary)\\1a\(opaque)\\bord0\(blur(0.8))\(draw?.isMirrored == true ? "\\fry180" : "")\(draw == nil && !isVertical ? "" : "\\frz\(Self.pixels(tilt - (isVertical ? 90 : 0)))")\\fscx\(Self.pixels(100 * 2 * half / stroke.width))\\fscy\(Self.pixels(100 * high / stroke.height))\\fad(0,250)\(clip(0))\\t(0,\(max(60, drawn)),\(clip(1)))",
                          drawing: KaraokeBackdropShape.brushstroke.drawing)]
        case .lensFlareGlint:
            let life = time(38), middle = life * 4, corner = beside(0.42 * piece.length, 0.34 * fontSize), large = 0.75
            return [Shape(startCs: start, endCs: start + life, place: still(corner),
                          tags: "\\1c&HFFFFFF&\\1a\(opaque)\\3c\(colors.primary)\\3a\(alpha(backdrop.opacity / 2))\\bord\(Self.pixels(1.5 * px))\(blur(3))\(size(0.1))\\frz\(Self.pixels(tilt))\\t(0,\(middle),\(size(large)))\\t(\(middle),\(life * 10),\(size(0.1)))\\t(\\frz\(Self.pixels(45 + tilt)))",
                          drawing: KaraokeBackdropShape.lensFlare.drawing)]
        case .equalizerBars:
            // They stand on the foot of the text and go up and down, each in its own way.
            let span = max(piece.length, 0.6 * fontSize), wide = 0.6 * span / Double(count), life = length + 15
            return (0..<count).map { bar in
                var dice = KaraokeDice(seed: seed, syllable: number, particle: 2_000 + bar)
                let along = span * ((Double(bar) + 0.5) / Double(count) - 0.5), foot = beside(along, -0.5 * fontSize), beats = min(6, max(2, life / time(14))), step = life * 10 / beats
                func high(_ part: Double) -> String { "\\fscy\(Self.pixels(100 * fontSize * backdrop.scale * part / 20))" }
                let pulses = (0..<beats).map { "\\t(\($0 * step),\(($0 + 1) * step),\(high(dice.between(0.3, 1.15))))" }.joined()
                return Shape(startCs: start, endCs: start + life, place: still(foot),
                             tags: "\\1c\(bar.isMultiple(of: 2) ? colors.primary : colors.accent)\\1a\(opaque)\\bord0\(blur(0.6))\(isVertical ? "\\frz-90" : "")\\fscx\(Self.pixels(100 * wide / 20))\(high(0.15))\\fad(60,150)\(pulses)",
                             drawing: "m -10 0 l 10 0 l 10 20 l -10 20", alignment: 2)
            }
        case .spotlightBeam:
            let life = max(length, sweep) + 20, reach = 0.5 * piece.length + 4 * px, from = beside(-reach, 0), to = beside(reach, 0), high = 100 * 2.6 * fontSize * backdrop.scale / 20
            return [Shape(startCs: start, endCs: start + life, place: "\\move(\(point(from.x, from.y)),\(point(to.x, to.y)),0,\(sweep * 10))",
                          tags: "\\1c\(colors.primary)\\1a\(alpha(0.45 * backdrop.opacity))\\bord0\(blur(4))\\fscx\(Self.pixels(100 * 0.8 * fontSize / 20))\\fscy\(Self.pixels(high))\\frz\(isVertical ? 72 : -18)\\fad(120,200)",
                          drawing: "m -5 0 l 5 0 l 10 20 l -10 20")]
        case .auraFlameBackdrop:
            var dice = KaraokeDice(seed: seed, syllable: number, particle: 3_000)
            let life = length + 25, beats = min(8, max(3, life / time(9))), step = life * 10 / beats
            let flicker = (0..<beats).map { beat in
                "\\t(\(beat * step),\((beat + 1) * step),\\fscx\(Self.pixels(usual * dice.between(1.1, 1.45)))\\fscy\(Self.pixels(usual * dice.between(1.25, 1.85))))"
            }.joined()
            return [Shape(startCs: start, endCs: start + life, place: still(center),
                          tags: "\(paint(colors.primary, isHollow: false))\(turn)\(blur(4))\(size(0.8))\\fad(100,250)\(flicker)", drawing: drawing)]
        }
    }
}
