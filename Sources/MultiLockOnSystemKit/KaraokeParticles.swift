import CoreGraphics
import Foundation

// MARK: - 19g Shapes that fly around a syllable

/// Original drawings for `\p1`, CC0. Each is around the point 0, 0 in a box of 20 by 20.
public enum KaraokeParticleShape: String, CaseIterable, Codable, Sendable {
    case sparkle, star, heart, sakuraPetal, bokeh, musicNote, diamond, feather, ember, lightning, bubble, confetti
    // 19h
    case snowflake, raindrop, flameWisp, butterfly, crescentMoon, pixelSquare

    public var drawing: String {
        switch self {
        case .sparkle: "m 0 -10 b 1 -2 2 -1 10 0 b 2 1 1 2 0 10 b -1 2 -2 1 -10 0 b -2 -1 -1 -2 0 -10"
        case .star: "m 0 -10 l 3 -3 l 10 -3 l 4 2 l 6 9 l 0 5 l -6 9 l -4 2 l -10 -3 l -3 -3"
        case .heart: "m 0 9 b -10 2 -12 -6 -6 -9 b -2 -11 0 -7 0 -4 b 0 -7 2 -11 6 -9 b 12 -6 10 2 0 9"
        case .sakuraPetal: "m 0 10 b -7 4 -9 -4 -4 -10 l 0 -6 l 4 -10 b 9 -4 7 4 0 10"
        case .bokeh: "m 0 -10 b 6 -10 10 -6 10 0 b 10 6 6 10 0 10 b -6 10 -10 6 -10 0 b -10 -6 -6 -10 0 -10"
        case .musicNote: "m -3 8 b -7 8 -9 5 -8 2 b -7 0 -3 -1 -1 1 l -1 -10 l 7 -8 l 7 -4 l 1 -6 l 1 5 b 1 7 -1 8 -3 8"
        case .diamond: "m 0 -10 l 7 0 l 0 10 l -7 0"
        case .feather: "m 0 -10 b 6 -5 7 3 0 10 b -7 3 -6 -5 0 -10"
        case .ember: "m 0 -10 b 4 -4 6 2 3 8 b 1 10 -1 10 -3 8 b -6 2 -4 -4 0 -10"
        case .lightning: "m 2 -10 l -6 1 l 0 1 l -2 10 l 6 -1 l 0 -1"
        case .bubble: "m 0 -9 b 5 -9 9 -5 9 0 b 9 5 5 9 0 9 b -5 9 -9 5 -9 0 b -9 -5 -5 -9 0 -9"
        case .confetti: "m -6 -3 l 6 -3 l 5 3 l -5 3"
        case .snowflake: "m 0 -10 l 1 -2 l 8 -6 l 2 0 l 8 6 l 1 2 l 0 10 l -1 2 l -8 6 l -2 0 l -8 -6 l -1 -2"
        case .raindrop: "m 0 -10 b 3 -4 6 1 6 4 b 6 8 3 10 0 10 b -3 10 -6 8 -6 4 b -6 1 -3 -4 0 -10"
        case .flameWisp: "m 0 -11 b 5 -5 8 1 5 7 b 3 10 -3 10 -5 7 b -8 1 -5 -5 0 -11"
        case .butterfly: "m 0 -2 b -5 -10 -11 -6 -8 1 b -10 7 -4 10 0 4 b 4 10 10 7 8 1 b 11 -6 5 -10 0 -2"
        case .crescentMoon: "m 2 -10 b -6 -9 -10 -2 -8 5 b -5 10 2 11 7 7 b 1 8 -3 4 -3 -1 b -3 -6 0 -9 2 -10"
        case .pixelSquare: "m -5 -5 l 5 -5 l 5 5 l -5 5"
        }
    }

    /// Large, soft shapes go below the text, so it stays easy to read.
    var isBehind: Bool { self == .bokeh || self == .bubble }
    /// Thin shapes turn around as they fall.
    var tumbles: Bool { self == .confetti || self == .sakuraPetal || self == .butterfly }
}

/// How the shapes of a syllable move.
public enum KaraokeParticlePath: String, CaseIterable, Codable, Sendable {
    /// `\org` and `\frz`: around the syllable.
    case orbitingAura
    case risingFloat
    case fallingDrift
    /// Out of the middle of the syllable, all at once.
    case radialBurst
    /// Along the syllable as it is sung, and gone behind the sweep.
    case syllableTrail
    /// Along the syllable in a wave: three moves, so three events each.
    case sineRibbon
    /// Still, around the edge of the syllable.
    case twinkleHalo
    // 19h
    /// One goes up, and then the others fly out of it and fall.
    case fireworksBurst
    /// Slowly down and to the side.
    case snowfallDrift
    /// Fast across the syllable, with a long tail.
    case cometStreak
    /// Straight down in columns.
    case matrixRain

    /// At full density, and never more than `KaraokeParticleLayer.maxPerSyllable`.
    var usualCount: Int {
        switch self {
        case .orbitingAura, .fallingDrift, .snowfallDrift: 6
        case .risingFloat, .twinkleHalo, .matrixRain: 8
        case .fireworksBurst: 9
        case .cometStreak: 3
        case .radialBurst, .syllableTrail: 12
        case .sineRibbon: 4
        }
    }

    var eventsEach: Int { self == .sineRibbon ? 3 : 1 }
}

/// The fourth slot of an animation: one shape on one path.
public struct KaraokeParticleLayer: Codable, Equatable, Hashable, Sendable {
    public static let densityRange = 0.25...1.0
    public static let scaleRange = 0.5...2.0
    /// What libass still draws at 120 Hz. Effects that are drawn on the same syllable share it.
    public static let maxPerSyllable = 12

    public var shape: KaraokeParticleShape
    public var path: KaraokeParticlePath
    public var density: Double
    /// Of the usual size, which grows with the video.
    public var scale: Double
    /// `#RRGGBB`. Empty follows the colors of the line.
    public var primaryHex: String
    public var accentHex: String
    /// 19j: a picture of its own in place of `shape`, in its own colors. Nil without one, as in everything that was saved before.
    public var icon: CompositeVectorIcon?

    public init(
        shape: KaraokeParticleShape = .sparkle, path: KaraokeParticlePath = .syllableTrail, density: Double = 0.5, scale: Double = 1, primaryHex: String = "",
        accentHex: String = "", icon: CompositeVectorIcon? = nil
    ) {
        (self.shape, self.path, self.density, self.scale, self.primaryHex, self.accentHex) = (shape, path, density, scale, primaryHex, accentHex)
        self.icon = icon
    }

    /// Also for values from a file that someone edited.
    var safe: Self {
        func clamped(_ value: Double, _ range: ClosedRange<Double>, _ usual: Double) -> Double {
            value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : usual
        }
        var copy = self
        (copy.density, copy.scale) = (clamped(density, Self.densityRange, 0.5), clamped(scale, Self.scaleRange, 1))
        return copy
    }

    /// A shape or path that this version does not know is an error, and the animation then has no particles.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            shape: try c.decode(KaraokeParticleShape.self, forKey: .shape), path: try c.decode(KaraokeParticlePath.self, forKey: .path),
            density: (try? c.decodeIfPresent(Double.self, forKey: .density)) ?? 0.5, scale: (try? c.decodeIfPresent(Double.self, forKey: .scale)) ?? 1,
            primaryHex: (try? c.decodeIfPresent(String.self, forKey: .primaryHex)) ?? "", accentHex: (try? c.decodeIfPresent(String.self, forKey: .accentHex)) ?? "",
            icon: try? c.decodeIfPresent(CompositeVectorIcon.self, forKey: .icon)
        )
        self = safe
    }

    /// How many shapes each syllable has. A line with very many syllables has fewer on each, so all of them get some.
    /// - Parameter gain: 19k: how many more of them a loud syllable gets. The limits stay.
    func count(syllables: Int, limit: Int, gain: Double = 1) -> Int {
        let wanted = min(Self.maxPerSyllable, max(1, Int((Double(path.usualCount) * safe.density * gain).rounded())))
        return min(wanted, max(1, limit / max(1, syllables * path.eventsEach * (icon?.layers.count ?? 1))))
    }
}

/// Numbers that look random and are the same every time: in the preview, in the export, and on every Mac.
struct KaraokeDice {
    private var state: UInt64

    init(seed: UInt64, syllable: Int, particle: Int) {
        state = seed &+ UInt64(truncatingIfNeeded: syllable) &* 0x9E37_79B9_7F4A_7C15 &+ UInt64(truncatingIfNeeded: particle) &* 0xC2B2_AE3D_27D4_EB4F
        _ = roll()
    }

    /// The text of a line, as a number (FNV-1a).
    static func seed(_ text: String) -> UInt64 { text.utf8.reduce(0xCBF2_9CE4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01B3 } }

    /// From 0 up to 1 (SplitMix64).
    mutating func roll() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((mixed ^ (mixed >> 31)) >> 11) / Double(UInt64(1) << 53)
    }

    mutating func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * roll() }
}

// MARK: - Their events

extension KaraokeLineAnimator {
    /// Pixels of a 720p video in pixels of the script.
    var unit: Double { canvas.height / 720 }

    /// The shapes of a line, in the order of its syllables. They end with the line at the latest.
    /// - Parameter limit: 19h: how many events they may have.
    func particleEvents(_ pieces: [KaraokeLineLayout.Piece], look: Look, limit: Int) -> [KaraokeAnimatedEvent] {
        guard let layer = animation.particles?.safe, let colors = look.colors, limit > 0 else { return [] }
        let sung = pieces.enumerated().filter { $0.element.endCs > $0.element.startCs }
        // 19k: a loud syllable has more and larger ones.
        let gains = sung.map { gain(.particles, of: $0.element) }, counts = gains.map { layer.count(syllables: sung.count, limit: limit, gain: $0) }
        let hues = (ASSExporter.assColorCode(fromHex: layer.primaryHex) ?? colors.sung, ASSExporter.assColorCode(fromHex: layer.accentHex) ?? colors.flashOutline)
        if let icon = layer.icon { return iconEvents(icon, layer, sung, gains: gains, counts: counts, hue: hues.0, depth: look.layer + 2, limit: limit) }
        let depth = layer.shape.isBehind ? look.layer : look.layer + 2
        // 19q: other drawings of the same thing. They change nothing about how many there are and when.
        let variety = variety, deck = KaraokeSilhouetteDeck(layer.shape)
        let events = zip(sung.enumerated(), zip(gains, counts)).flatMap { item, amount in
            let (order, (place, piece)) = item, (gain, count) = amount
            return (0..<count).flatMap { number in
                var dice = KaraokeDice(seed: seed, syllable: place, particle: number)
                let draw = deck.flatMap { variety?.draw($0, syllable: order, particle: number) }
                let isAccent = dice.roll() < 0.4, size = 100 * unit * layer.scale * dice.between(0.6, 1) * gain * (draw?.factor ?? 1)
                return flights(layer.path, of: piece, number: number, count: count, dice: &dice, tumbles: layer.shape.tumbles, draw: draw).compactMap { flight -> KaraokeAnimatedEvent? in
                    let end = min(durationCs, flight.endCs)
                    // What is left of it would only flash up.
                    guard flight.startCs >= 0, end - flight.startCs >= 6 else { return nil }
                    let head = ["\\an5", flight.place(end - flight.startCs)] + Self.paint(layer.shape, isAccent ? hues.1 : hues.0, unit: unit)
                        + ["\\fscx\(Self.pixels(size))\\fscy\(Self.pixels(size))"] + flight.tags(size)
                    return KaraokeAnimatedEvent(startCs: flight.startCs, endCs: end, layer: depth, text: "{\(head.joined())\\p1}\(draw?.drawing ?? Self.fromCorner(layer.shape.drawing)){\\p0}")
                }
            }
        }
        return Array(events.prefix(limit))
    }

    /// 19j: the same flights with an icon. Each of its colors is an event, so an icon is there with all of them or not at all.
    private func iconEvents(
        _ icon: CompositeVectorIcon, _ layer: KaraokeParticleLayer, _ sung: [(offset: Int, element: KaraokeLineLayout.Piece)], gains: [Double], counts: [Int], hue: String,
        depth: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let inks = icon.inks(), each = max(1, (counts.max() ?? 1) * layer.path.eventsEach * inks.count)
        // When not even one on each syllable fits, some syllables in between have none.
        let step = max(1, Int((Double(sung.count * each) / Double(limit)).rounded(.up)))
        var events: [KaraokeAnimatedEvent] = []
        for (number, item) in sung.enumerated() where number.isMultiple(of: step) {
            let count = counts[number]
            for particle in 0..<count {
                var dice = KaraokeDice(seed: seed, syllable: item.offset, particle: particle)
                _ = dice.roll()
                let size = 100 * unit * layer.scale * dice.between(0.6, 1) * gains[number] / CompositeVectorIcon.sizeFactor
                for flight in flights(layer.path, of: item.element, number: particle, count: count, dice: &dice, tumbles: false) {
                    let end = min(durationCs, flight.endCs)
                    guard flight.startCs >= 0, end - flight.startCs >= 6, events.count + inks.count <= limit else { continue }
                    events += inks.map { ink in
                        let head = ["\\an5", flight.place(end - flight.startCs), "\\1c\(ink.color ?? hue)"] + (ink.opacity < 1 ? ["\\1a\(ink.alpha())"] : [])
                            + ["\\bord0\\shad0\\fscx\(Self.pixels(size))\\fscy\(Self.pixels(size))"] + flight.tags(size)
                        return KaraokeAnimatedEvent(startCs: flight.startCs, endCs: end, layer: depth, text: "{\(head.joined())\\p1}\(ink.drawing){\\p0}")
                    }
                }
            }
        }
        return events
    }

    private static func paint(_ shape: KaraokeParticleShape, _ color: String, unit: Double) -> [String] {
        switch shape {
        case .bubble: ["\\1c\(color)\\1a&HC0&\\3c&HFFFFFF&\\bord\(pixels(1.5 * unit))\\shad0"]
        case .bokeh: ["\\1c\(color)\\1a&H70&\\bord0\\shad0\(blurTag(2 * unit))"]
        default: ["\\1c\(color)\\bord0\\shad0\(blurTag(0.6 * unit))"]
        }
    }

    /// One event of a shape, without its colors.
    private struct Flight {
        var startCs: Int
        var endCs: Int
        /// `\pos` or `\move`, for the hundredths of a second that are left of it.
        var place: (Int) -> String
        /// For the size of the shape in percent.
        var tags: (Double) -> [String]
    }

    private func flights(
        _ path: KaraokeParticlePath, of piece: KaraokeLineLayout.Piece, number: Int, count: Int, dice: inout KaraokeDice, tumbles: Bool,
        draw: KaraokeEffectVariationEngine.Draw? = nil
    ) -> [Flight] {
        let px = unit, center = piece.center, half = piece.length / 2, across = fontSize / 2, length = piece.endCs - piece.startCs, share = (Double(number) + 0.5) / Double(count)
        func point(_ x: Double, _ y: Double) -> String { "\(Self.pixels(x)),\(Self.pixels(y))" }
        /// A place beside the middle of the syllable: along the direction of reading, and up from it or to the right of a column.
        func beside(_ along: Double, _ away: Double) -> CGPoint {
            isVertical ? CGPoint(x: center.x + away, y: center.y + along) : CGPoint(x: center.x + along, y: center.y - away)
        }
        func move(_ from: CGPoint, _ to: CGPoint, _ life: Int) -> (Int) -> String {
            { left in
                // An event that the end of the line cuts off stops on the way.
                let part = min(1, Double(left) / Double(max(1, life)))
                return "\\move(\(point(from.x, from.y)),\(point(from.x + (to.x - from.x) * part, from.y + (to.y - from.y) * part)))"
            }
        }
        // 19q: a turn of its own is a part of the one that the path has. With `\org` a mirror would throw the shape to the other side.
        let turn = dice.between(-40, 40) + (draw?.tilt ?? 0), sway = dice.between(60, 160) * (dice.roll() < 0.5 ? -1 : 1), flip = draw?.isMirrored == true ? "\\fry180" : "", still = draw?.turn ?? ""
        let spin = "\(flip)\\frz\(Self.pixels(turn))\\t(\\frz\(Self.pixels(turn + sway))\(tumbles ? "\\fry\(Self.pixels(sway * 3 + (flip.isEmpty ? 0 : 180)))" : ""))"
        let spread = draw?.spread ?? 1, haste = draw?.speed ?? 1
        switch path {
        case .orbitingAura:
            let away = across + dice.between(6, 14) * px, start = piece.startCs + Int(dice.between(0, 6)), life = min(140, max(48, length + 28))
            let radius = min(half, 60 * px) * 0.5 + away, angle = 360 * share + dice.between(-12, 12), way = number.isMultiple(of: 2) ? 1.0 : -1
            return [Flight(startCs: start, endCs: start + life, place: { _ in "\\pos(\(point(center.x + radius, center.y)))\\org(\(point(center.x, center.y)))" }) { _ in
                ["\\fad(100,180)\\frz\(Self.pixels(angle))\\t(\\frz\(Self.pixels(angle + 360 * way)))"]
            }]
        case .risingFloat:
            let start = piece.startCs + Int(Double(length) * dice.between(0, 0.6)), life = Int(dice.between(70, 110)), dx = dice.between(-1, 1) * (isVertical ? across : half)
            let from = CGPoint(x: center.x + dx, y: center.y + 6 * px + (isVertical ? dice.between(-half, half) : 0))
            let to = CGPoint(x: center.x + dx * 1.4, y: from.y - 48 * px)
            return [Flight(startCs: start, endCs: start + life, place: move(from, to, life)) { _ in ["\\fad(80,220)", spin] }]
        case .fallingDrift:
            let start = piece.startCs + Int(Double(length) * dice.between(0, 0.6)), life = Int(dice.between(80, 130)), dx = dice.between(-1, 1) * (isVertical ? across : half)
            let from = CGPoint(x: center.x + dx, y: center.y - 34 * px + (isVertical ? dice.between(-half, half) : 0))
            return [Flight(startCs: start, endCs: start + life, place: move(from, CGPoint(x: from.x + 18 * px, y: from.y + 62 * px), life)) { _ in ["\\fad(100,200)", spin] }]
        case .radialBurst:
            let start = piece.startCs + Int(dice.between(0, 4)), life = Int(dice.between(30, 55) / haste), angle = 2 * .pi * share + dice.between(-0.2, 0.2)
            let reach = min(half, 60 * px) + dice.between(24, 44) * px * spread
            return [Flight(startCs: start, endCs: start + life, place: move(center, CGPoint(x: center.x + cos(angle) * reach, y: center.y + sin(angle) * reach), life)) { _ in
                ["\\fad(0,\(life * 5))", spin]
            }]
        case .syllableTrail:
            let start = piece.startCs + Int(Double(length) * share), life = Int(dice.between(35, 65)), from = beside(half * (2 * share - 1), dice.between(-0.8, 0.8) * across)
            let to = isVertical ? CGPoint(x: from.x, y: from.y - 14 * px) : CGPoint(x: from.x - 14 * px, y: from.y + dice.between(-6, 10) * px)
            return [Flight(startCs: start, endCs: start + life, place: move(from, to, life)) { size in
                ["\\fad(40,\(life * 6))", "\(flip)\\frz\(Self.pixels(turn))\\t(\\fscx\(Self.pixels(size * 0.4))\\fscy\(Self.pixels(size * 0.4)))"]
            }]
        case .sineRibbon:
            let step = max(10, (length + 30) / 3), start = piece.startCs + Int(Double(length) * share / 2), side = number.isMultiple(of: 2) ? 1.0 : -1, reach = half + 10 * px
            let heights = [0, 12 * px * side, -12 * px * side, 0], base = dice.between(-0.4, 0.4) * across
            return (0..<3).map { leg in
                let from = beside(-reach + 2 * reach * Double(leg) / 3, base + heights[leg]), to = beside(-reach + 2 * reach * Double(leg + 1) / 3, base + heights[leg + 1])
                return Flight(startCs: start + leg * step, endCs: start + (leg + 1) * step, place: move(from, to, step)) { _ in
                    ["\\fad(\(leg == 0 ? 100 : 0),\(leg == 2 ? 160 : 0))\(still)"]
                }
            }
        case .twinkleHalo:
            let angle = 2 * .pi * share + dice.between(-0.25, 0.25), place = beside(cos(angle) * (half + 8 * px), sin(angle) * (across + 6 * px)), life = min(140, max(40, length + 20))
            let start = piece.startCs + Int(Double(min(length, 40)) * dice.between(0, 0.6)), middle = life * 5
            return [Flight(startCs: start, endCs: start + life, place: { _ in "\\pos(\(point(place.x, place.y)))" }) { size in
                func grown(_ part: Double) -> String { "\\fscx\(Self.pixels(size * part))\\fscy\(Self.pixels(size * part))" }
                return ["\(still)\(Self.blurTag(2 * px))\\fad(80,160)\\t(0,\(middle),\(grown(1.35)))\\t(\(middle),\(life * 10),\(grown(0.6)))"]
            }]
        case .fireworksBurst:
            let top = CGPoint(x: center.x, y: center.y - 30 * px), rise = 18
            guard number > 0 else {
                // The first one is the rocket.
                return [Flight(startCs: piece.startCs, endCs: piece.startCs + rise, place: move(CGPoint(x: center.x, y: center.y + 4 * px), top, rise)) { size in
                    ["\\fscx\(Self.pixels(size * 0.4))\\fscy\(Self.pixels(size * 0.9))"]
                }]
            }
            // A move is straight. Turned around a point far above, it bends down like a spark.
            let angle = 2 * .pi * Double(number) / Double(max(1, count - 1)) + dice.between(-0.25, 0.25), reach = dice.between(30, 52) * px * spread, life = Int(dice.between(45, 70) / haste)
            let end = CGPoint(x: top.x + cos(angle) * reach, y: top.y + sin(angle) * reach + 6 * px), bend = cos(angle) < 0 ? 5.0 : -5, start = piece.startCs + rise
            return [Flight(startCs: start, endCs: start + life, place: { left in
                "\(move(top, end, life)(left))\\org(\(point(top.x, top.y - 90 * px)))"
            }) { size in
                ["\\fad(0,\(life * 6))\\frz0\\t(\\frz\(Self.pixels(bend))\\fscx\(Self.pixels(size * 0.5))\\fscy\(Self.pixels(size * 0.5)))"]
            }]
        case .snowfallDrift:
            let start = piece.startCs + Int(Double(length) * dice.between(0, 0.7)), life = Int(dice.between(120, 180)), dx = dice.between(-1, 1) * (isVertical ? across : half)
            let from = CGPoint(x: center.x + dx, y: center.y - 30 * px + (isVertical ? dice.between(-half, half) : 0))
            return [Flight(startCs: start, endCs: start + life, place: move(from, CGPoint(x: from.x + 12 * px, y: from.y + 48 * px), life)) { _ in
                ["\\fad(200,400)\(flip)\\frz\(Self.pixels(turn))\\t(\\frz\(Self.pixels(turn + sway / 2)))"]
            }]
        case .cometStreak:
            let start = piece.startCs + Int(Double(length) * 0.6 * share), life = Int(dice.between(28, 42)), away = min(half, 80 * px) + 30 * px, high = dice.between(16, 34) * px
            let from = CGPoint(x: center.x - away, y: center.y - high), to = CGPoint(x: center.x + away, y: center.y + high * 0.6)
            let slope = -atan2(to.y - from.y, to.x - from.x) * 180 / .pi
            return [Flight(startCs: start, endCs: start + life, place: move(from, to, life)) { size in
                ["\\fscx\(Self.pixels(size * 1.8))\\fscy\(Self.pixels(size * 0.5))\(Self.blurTag(2 * px))\\frz\(Self.pixels(slope))\\fad(40,\(life * 5))"]
            }]
        case .matrixRain:
            let start = piece.startCs + Int(Double(length) * dice.between(0, 0.7)), life = Int(dice.between(45, 80)), wide = isVertical ? across : half
            let x = center.x + wide * (2 * share - 1), y = center.y + (isVertical ? dice.between(-half, half) : 0)
            return [Flight(startCs: start, endCs: start + life, place: move(CGPoint(x: x, y: y - 24 * px), CGPoint(x: x, y: y + 36 * px), life)) { size in
                ["\\fscx\(Self.pixels(size * 0.5))\\fscy\(Self.pixels(size * 0.9))\\blur0\\fad(30,\(life * 4))"]
            }]
        }
    }
}
