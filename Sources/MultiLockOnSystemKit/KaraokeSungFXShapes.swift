import CoreGraphics
import Foundation

extension CGSize {
    /// How far a drawing is stretched along the text and up, or how far it leans over each axis. Never a size in the interface.
    static func by(_ across: Double, _ up: Double) -> Self { Self(width: across, height: up) }
}

// MARK: - 20j Drawings of the sung effects

/// Original CC0 drawings. Outer edges run clockwise and holes the other way, and every path starts at `0 0`, so a player puts it where
/// it belongs at any anchor. Letters, digits and signs are drawn too, so no effect needs a font.
enum SungShape {
    typealias Contour = VectorOutline.Contour
    typealias Art = KaraokeSceneArt
    typealias Icon = KaraokeIconArt

    // MARK: Building

    /// Moves a drawing into the corner. Its longer side is `side` drawing units long.
    static func art(_ contours: [Contour], side: Double = 200) -> Art {
        let outline = VectorOutline(contours: contours), box = outline.path.boundingBoxOfPath, scale = side / max(1, box.width, box.height)
        let moved = outline.map { CGPoint(x: ($0.x - box.midX) * scale, y: ($0.y - box.midY) * scale) }.rounded(within: Int(side / 2))
        return Art(path: KaraokeLineAnimator.fromCorner(moved.drawing), width: max(1, (box.width * scale).rounded()), height: max(1, (box.height * scale).rounded()))
    }

    static func poly(_ points: [(Double, Double)], isHole: Bool = false) -> Contour { Icon.poly(points.map { CGPoint(x: $0.0, y: $0.1) }, isHole: isHole) }

    /// A rectangle around a point, with round corners.
    static func box(_ x: Double, _ y: Double, _ wide: Double, _ high: Double, _ round: Double = 0, isHole: Bool = false) -> Contour {
        let (left, right, top, low) = (x - wide / 2, x + wide / 2, y - high / 2, y + high / 2), r = min(round, wide / 2, high / 2)
        guard r > 0 else { return poly([(left, top), (right, top), (right, low), (left, low)], isHole: isHole) }
        let corners: [(Double, Double, Double)] = [(right - r, top + r, 0), (right - r, low - r, 90), (left + r, low - r, 180), (left + r, top + r, 270)]
        return Icon.poly(corners.flatMap { corner in [0.0, 30, 60, 90].map { Icon.point(r, corner.2 + $0, corner.0, corner.1) } }, isHole: isHole)
    }

    /// A smooth line through the points.
    static func smooth(_ points: [CGPoint], isClosed: Bool, steps: Int = 5) -> [CGPoint] {
        guard points.count > 2 else { return points }
        let last = points.count - 1
        func at(_ place: Int) -> CGPoint { isClosed ? points[(place + points.count) % points.count] : points[min(last, max(0, place))] }
        let curve = (0..<(isClosed ? points.count : last)).flatMap { place -> [CGPoint] in
            let (a, b, c, d) = (at(place - 1), at(place), at(place + 1), at(place + 2))
            return (0..<steps).map { step in
                let t = Double(step) / Double(steps)
                func value(_ p: Double, _ q: Double, _ r: Double, _ s: Double) -> Double {
                    let first = 2 * q + (r - p) * t, second = (2 * p - 5 * q + 4 * r - s) * t * t, third = (3 * q - p - 3 * r + s) * t * t * t
                    return (first + second + third) / 2
                }
                return CGPoint(x: value(a.x, b.x, c.x, d.x), y: value(a.y, b.y, c.y, d.y))
            }
        }
        return isClosed ? curve : curve + [points[last]]
    }

    /// A round shape through some points.
    static func soft(_ points: [(Double, Double)], isHole: Bool = false) -> Contour { Icon.poly(smooth(points.map { CGPoint(x: $0.0, y: $0.1) }, isClosed: true), isHole: isHole) }

    /// A stroke along some points, each with half of its width.
    static func stroke(_ points: [(Double, Double, Double)], steps: Int = 5) -> Contour {
        let line = smooth(points.map { CGPoint(x: $0.0, y: $0.1) }, isClosed: false, steps: steps), widths = smooth(points.map { CGPoint(x: $0.2, y: 0) }, isClosed: false, steps: steps).map { max(0.2, $0.x) }
        func side(_ way: Double) -> [CGPoint] {
            line.indices.map { place in
                let from = line[max(0, place - 1)], to = line[min(line.count - 1, place + 1)], length = max(0.001, hypot(to.x - from.x, to.y - from.y))
                return CGPoint(x: line[place].x - (to.y - from.y) / length * widths[place] * way, y: line[place].y + (to.x - from.x) / length * widths[place] * way)
            }
        }
        return Icon.poly(side(1) + side(-1).reversed())
    }

    static func moved(_ contours: [Contour], x: Double = 0, y: Double = 0, scale: Double = 1, turn: Double = 0) -> [Contour] {
        let angle = turn * .pi / 180
        return VectorOutline(contours: contours).map { p in
            CGPoint(x: x + scale * (p.x * cos(angle) - p.y * sin(angle)), y: y + scale * (p.x * sin(angle) + p.y * cos(angle)))
        }.contours
    }

    // MARK: Letters, digits and signs

    private typealias Bars = [(Double, Double, Double, Double)]

    /// In a box of 60 by 100.
    private static let letters: [Character: Bars] = [
        "H": [(8, 0, 8, 100), (52, 0, 52, 100), (8, 50, 52, 50)], "E": [(8, 0, 8, 100), (8, 7, 56, 7), (8, 50, 48, 50), (8, 93, 56, 93)],
        "Y": [(3, 0, 30, 52), (57, 0, 30, 52), (30, 46, 30, 100)], "!": [(30, 0, 30, 64), (30, 84, 30, 100)],
        "R": [(8, 0, 8, 100), (8, 7, 48, 7), (8, 52, 48, 52), (50, 4, 50, 55), (26, 52, 54, 100)], "C": [(8, 3, 8, 97), (8, 7, 56, 7), (8, 93, 56, 93)],
        "Z": [(2, 7, 58, 7), (52, 9, 8, 91), (2, 93, 58, 93)],
    ]
    /// Signs of no script at all.
    private static let signs: [Bars] = [
        [(8, 0, 8, 100), (8, 22, 52, 22), (52, 16, 52, 62)], [(30, 0, 30, 100), (4, 36, 56, 36), (14, 82, 46, 82)], [(4, 7, 56, 7), (54, 9, 10, 91), (22, 50, 56, 50)],
        [(8, 0, 8, 60), (52, 40, 52, 100), (2, 50, 58, 50)], [(4, 50, 30, 6), (30, 6, 56, 50), (56, 50, 30, 94), (30, 94, 4, 50)], [(4, 7, 56, 7), (30, 7, 30, 66), (10, 66, 50, 66), (4, 93, 56, 93)],
        [(4, 100, 30, 2), (30, 2, 56, 100), (30, 54, 30, 100)], [(8, 7, 52, 7), (8, 0, 8, 100), (52, 7, 52, 46), (8, 93, 40, 93), (30, 40, 30, 70)],
    ]

    private static func strokes(_ bars: Bars, _ half: Double) -> [Contour] { bars.map { Icon.bar($0.0, $0.1, $0.2, $0.3, half) } }

    static func word(_ text: String, half: Double = 8) -> Art {
        art(text.enumerated().flatMap { place, letter in moved(strokes(letters[letter] ?? [], half), x: Double(place) * 76) }, side: 300)
    }

    /// Some signs in a row.
    static func cipher(_ numbers: [Int]) -> Art { art(numbers.enumerated().flatMap { place, number in moved(strokes(signs[number % signs.count], 6), x: Double(place) * 78) }, side: 300) }

    /// A number as on a small display.
    static func number(_ value: Int, digits: Int) -> Art {
        var rest = value, contours: [Contour] = []
        for place in (0..<digits).reversed() {
            contours += moved(VectorOutline(drawing: KaraokeHandoffShape.vectorDigit(rest % 10)).contours, x: Double(place) * 92)
            rest /= 10
        }
        // A thin line below has the same width for every number, so the digits stay where they are.
        return art(contours + [box(Double(digits - 1) * 46 + 46, 112, Double(digits) * 92, 5)], side: 300)
    }

    static let hey = word("HEY!", half: 10)
    static let rec = word("REC", half: 7)
    static let snore = word("Z", half: 9)

    /// Signs around a circle with a thin line outside of them.
    static let runeRing: Art = {
        let signs = (0..<12).flatMap { place -> [Contour] in
            let turn = Double(place) * 30, at = Icon.point(84, turn), sign = strokes(Self.signs[(place * 5) % Self.signs.count], 7)
            return moved(moved(sign, x: -30, y: -50), x: at.x, y: at.y, scale: 0.2, turn: turn)
        }
        return art(Icon.ring(100, 1.6) + signs, side: 400)
    }()

    static let runeRingInner: Art = {
        let dots = (0..<6).map { place -> Contour in
            let at = Icon.point(82, Double(place) * 60 + 30)
            return Icon.disc(at.x, at.y, 5)
        }
        return art(Icon.ring(100, 2.4) + Icon.frame(3, 96, 91) + Icon.frame(3, 96, 91, turn: 60) + dots, side: 300)
    }()

    // MARK: Battle

    static let fist = art([box(-30, 0, 78, 88, 22), box(-86, 0, 40, 52, 8)] + [-34.0, -11, 12, 34].map { box(36, $0, 66, 20, 10) } + [stroke([(-34, 34, 9), (6, 44, 12), (34, 26, 10)])])
    static let burst = art([Icon.star(9, 100, 42)])
    static let softBurst = art([Icon.star(12, 100, 66, turn: 9)])
    static let rocks = [
        art([poly([(-90, 10), (-60, -48), (-4, -66), (58, -44), (92, 4), (60, 52), (-8, 62), (-66, 46)]), poly([(-46, -20), (-4, -40), (24, -22), (-18, -8)], isHole: true)]),
        art([poly([(-96, 22), (-70, -34), (0, -50), (80, -28), (98, 20), (40, 48), (-50, 46)]), poly([(10, -26), (56, -14), (40, 2), (6, -6)], isHole: true)]),
        art([poly([(-70, 40), (-82, -22), (-30, -72), (36, -66), (78, -12), (58, 58), (-10, 74)]), poly([(-34, -30), (6, -46), (18, -28), (-20, -10)], isHole: true)]),
    ]
    static let slab = art([poly([(-100, 14), (-78, -26), (30, -34), (100, -12), (84, 24), (-20, 34)]), poly([(-60, -8), (20, -18), (62, -8), (-10, 4)], isHole: true)])
    /// Cracks in the ground, seen from the front.
    static let groundCracks: Art = {
        func crack(_ points: [(Double, Double)], _ half: Double) -> Contour { stroke(points.enumerated().map { ($1.0, $1.1, half * (1 - Double($0) / Double(points.count) * 0.94)) }, steps: 1) }
        return art([
            crack([(0, 0), (-32, 5), (-46, -3), (-80, 7), (-120, 1)], 5), crack([(0, 0), (30, -3), (52, 7), (84, 0), (124, 9)], 5), crack([(0, 0), (-16, 14), (-40, 18), (-62, 32)], 4),
            crack([(0, 0), (14, 12), (22, 26), (52, 34)], 4), crack([(0, 0), (-10, -9), (-34, -13), (-52, -23)], 3), crack([(0, 0), (14, -9), (40, -11), (58, -21)], 3), crack([(0, 0), (2, 18), (-8, 38)], 3),
            crack([(-46, -3), (-64, -12)], 2), crack([(52, 7), (72, 18)], 2),
        ], side: 300)
    }()
    static let slash = art([stroke([(-100, 22, 0.4), (-40, 9, 2.6), (20, -4, 3.6), (100, -22, 0.4)])], side: 300)
    static let blade = art([poly([(-66, -5), (78, -4), (100, 0), (78, 4), (-66, 5)]), box(-72, 0, 6, 28, 2), box(-88, 0, 28, 8, 3)], side: 300)
    static let bladeLight = art([poly([(-66, -2.4), (80, -1.8), (96, 0), (80, 1.8), (-66, 2.4)])], side: 300)
    static let plate = art([poly([(-52, -30), (52, -30), (84, 46), (-84, 46)]), poly([(-34, -10), (34, -10), (42, 8), (-42, 8)], isHole: true), box(0, -54, 48, 10, 4), box(-20, -42, 9, 26), box(20, -42, 9, 26)])
    static let gust = art([stroke([(-20, -100, 0.6), (18, -52, 4), (32, 0, 6), (18, 52, 4), (-20, 100, 0.6)]), stroke([(-50, -62, 0.6), (-22, -32, 3), (-14, 0, 4), (-22, 32, 3), (-50, 62, 0.6)])])
    static let bandages = [
        art([soft([(-100, -8), (-50, -17), (0, -12), (50, -18), (100, -10), (97, 11), (50, 6), (0, 13), (-50, 8), (-98, 15)])]),
        art([soft([(-100, -14), (-40, -10), (20, -18), (100, -6), (92, 13), (30, 7), (-30, 15), (-94, 9)])]),
        art([soft([(-98, -10), (-54, -18), (6, -9), (56, -14), (100, -16), (99, 7), (46, 12), (-6, 15), (-60, 5), (-100, 13)])]),
    ]
    static let scanner = art(Icon.corners(100, 60, 26, 5) + [poly([(-112, -7), (-100, 0), (-112, 7)]), poly([(112, -7), (100, 0), (112, 7)])], side: 300)

    // MARK: Mecha & Cyber

    static let louver = art([poly([(-100, -8), (92, -8), (100, 8), (-92, 8)])])
    static let steam = [
        art([Icon.disc(-52, 6, 30), Icon.disc(-12, -8, 42), Icon.disc(36, 4, 36), Icon.disc(74, 12, 24), Icon.disc(8, 22, 34)]),
        art([Icon.disc(-60, 10, 26), Icon.disc(-24, -4, 34), Icon.disc(18, -14, 40), Icon.disc(58, 6, 32), Icon.disc(4, 20, 30), Icon.disc(84, 18, 18)]),
        art([Icon.disc(-46, -4, 32), Icon.disc(-4, 12, 38), Icon.disc(30, -12, 34), Icon.disc(66, 8, 28), Icon.disc(-74, 14, 20)]),
    ]
    static let armorTop = art([poly([(-100, 14), (-76, -14), (76, -14), (100, 14), (62, 14), (50, 4), (-50, 4), (-62, 14)]), box(0, -6, 26, 5, 0, isHole: true)], side: 300)
    static let armorSide = art([poly([(-16, -80), (12, -100), (16, -50), (4, -30), (4, 30), (16, 50), (12, 100), (-16, 80)]), box(-6, 0, 5, 40, 0, isHole: true)])
    static let cable = art([stroke([(-100, -26, 7), (-62, 10, 7), (-14, 24, 7), (34, 4, 7), (76, -16, 7)]), box(88, -20, 24, 26, 4), box(104, -20, 10, 14, 2)])
    /// One piece of a wave, thin all the way.
    static func wave(turns: Double, wide: Double, high: Double, half: Double) -> Art {
        let count = Int(turns * 12)
        return art([stroke((0...count).map { place in
            let share = Double(place) / Double(count), envelope = 0.35 + 0.65 * sin(.pi * share)
            return ((share - 0.5) * wide, -sin(share * turns * 2 * .pi) * high / 2 * envelope, half)
        }, steps: 1)], side: 400)
    }
    static let dimension = art([box(0, 0, 200, 1.6), poly([(-100, 0), (-88, -5), (-88, 5)]), poly([(100, 0), (88, -5), (88, 5)]), box(-100, 0, 1.6, 22), box(100, 0, 1.6, 22)] + (-4...4).map { box(Double($0) * 20, -4, 1.2, 7) }, side: 400)
    static let cross = art([box(0, 0, 100, 4), box(0, 0, 4, 100)] + Icon.ring(26, 4))
    static let drone = art([poly([(100, 0), (-30, -46), (-74, -40), (-46, -8), (-86, 0), (-46, 8), (-74, 40), (-30, 46)]), poly([(40, 0), (-14, -18), (-26, 0), (-14, 18)], isHole: true)])
    /// The edges of a solid with six corners around its middle, seen from one side.
    static let wireframe = art([
        Icon.poly([(0, -100), (74, -46), (74, 46), (0, 100), (-74, 46), (-74, -46)].map { CGPoint(x: $0.0, y: $0.1) }),
            Icon.poly([(0, -95), (70, -43.4), (70, 43.4), (0, 95), (-70, 43.4), (-70, -43.4)].map { CGPoint(x: $0.0, y: $0.1) }, isHole: true),
        Icon.bar(-72, -46, 72, -46, 1.8), Icon.bar(-72, 46, 72, 46, 1.8),
    ])
    static let turntable = art([Icon.oval(0, 0, 100, 18, 0), Icon.oval(0, 0, 95, 15, 0, isHole: true), Icon.oval(0, 0, 60, 9, 0), Icon.oval(0, 0, 56, 7, 0, isHole: true)], side: 300)

    // MARK: Magical & Shoujo

    static let ribbonStrand = art([stroke([(-100, 20, 1.5), (-56, -14, 8), (-8, 8, 10), (42, -10, 8), (100, 12, 2)])])
    static let bow = art([
        soft([(-6, -2), (-46, -46), (-92, -40), (-98, 0), (-92, 34), (-46, 38), (-8, 8)]), soft([(6, -2), (46, -46), (92, -40), (98, 0), (92, 34), (46, 38), (8, 8)]),
        soft([(-30, -4), (-56, -20), (-74, -14), (-74, 12), (-54, 16)], isHole: true), soft([(30, -4), (56, -20), (74, -14), (74, 12), (54, 16)], isHole: true),
        poly([(-8, 6), (-52, 88), (-34, 82), (-22, 98), (4, 16)]), poly([(8, 6), (52, 88), (34, 82), (22, 98), (-4, 16)]), box(0, 2, 30, 32, 11),
    ])
    static let knot = art([box(0, 0, 30, 34, 11)])
    static let compactLid = art([Icon.disc(0, 0, 88)] + (0..<16).map { Icon.disc(88 * sin(Double($0) * .pi / 8), -88 * cos(Double($0) * .pi / 8), 12) })
    static let mirror = art([Icon.disc(0, 0, 80), Icon.poly([(-46, 14), (14, -46), (30, -34), (-34, 30)].map { CGPoint(x: $0.0, y: $0.1) }, isHole: true)])
    static let lightBeam = art([poly([(-14, 100), (14, 100), (70, -100), (-70, -100)])])
    static let sparkle = art([Icon.star(4, 100, 18)])
    static let heart = art([Contour(start: CGPoint(x: 0, y: -40), steps: [
        .curve(CGPoint(x: 18, y: -88), CGPoint(x: 96, y: -84), CGPoint(x: 96, y: -26)), .curve(CGPoint(x: 96, y: 26), CGPoint(x: 34, y: 56), CGPoint(x: 0, y: 92)),
        .curve(CGPoint(x: -34, y: 56), CGPoint(x: -96, y: 26), CGPoint(x: -96, y: -26)), .curve(CGPoint(x: -96, y: -84), CGPoint(x: -18, y: -88), CGPoint(x: 0, y: -40)),
    ])])
    /// Lace around a box, with a hole for the word and small holes along the edge.
    static func lace(_ wide: Double, _ high: Double, deep: Double) -> Art {
        let across = max(4, Int((wide / deep / 1.6).rounded())), down = max(1, Int((high / deep / 1.6).rounded())), stepX = wide / Double(across), stepY = high / Double(down), round = deep * 0.92
        var edge: [CGPoint] = (0..<across).map { CGPoint(x: -wide / 2 + (Double($0) + 0.5) * stepX, y: -high / 2) } + (0..<down).map { CGPoint(x: wide / 2, y: -high / 2 + (Double($0) + 0.5) * stepY) }
        edge += edge.map { CGPoint(x: -$0.x, y: -$0.y) }
        let corners = [(-1.0, -1.0), (1, -1), (1, 1), (-1, 1)].map { Icon.disc($0.0 * wide / 2, $0.1 * high / 2, round) }
        return art([box(0, 0, wide, high, deep * 0.4), box(0, 0, wide - deep * 0.9, high - deep * 0.9, deep * 0.4, isHole: true)] + edge.map { Icon.disc($0.x, $0.y, round) } + corners
            + edge.map { Icon.disc($0.x * (1 + deep * 0.7 / wide), $0.y * (1 + deep * 0.7 / high), deep * 0.26, isHole: true) }, side: 500)
    }

    // MARK: Comedy

    static let sweat = art([Contour(start: CGPoint(x: 0, y: -100), steps: [
        .curve(CGPoint(x: 16, y: -52), CGPoint(x: 62, y: -8), CGPoint(x: 62, y: 38)), .curve(CGPoint(x: 62, y: 76), CGPoint(x: 34, y: 100), CGPoint(x: 0, y: 100)),
        .curve(CGPoint(x: -34, y: 100), CGPoint(x: -62, y: 76), CGPoint(x: -62, y: 38)), .curve(CGPoint(x: -62, y: -8), CGPoint(x: -16, y: -52), CGPoint(x: 0, y: -100)),
    ])])
    static let gloss = art([stroke([(-14, -40, 2), (-32, 4, 8), (-24, 44, 6), (-6, 58, 2)])])
    /// Four curved strokes around a cross that nobody draws.
    static let vein = art((0..<4).flatMap { moved([stroke([(14, -96, 9), (20, -44, 11), (44, -20, 11), (96, -14, 9)])], turn: Double($0) * 90) })
    static let shade = art([poly([(-3, -100), (3, -100), (1, 100), (-1, 100)])])
    static let gloomCloud = art([Icon.oval(-52, 6, 48, 18, 0), Icon.oval(8, -4, 54, 22, 0), Icon.oval(60, 8, 40, 16, 0)])
    static let pupil = art([Icon.disc(0, 0, 100), Icon.disc(-34, -36, 26, isHole: true)])
    static let star = art([Icon.star(5, 100, 46)])
    static let swirl = art([stroke((0...22).map { place in
        let share = Double(place) / 22, angle = share * 4.4 * .pi, radius = 8 + 88 * share
        return (radius * cos(angle), radius * sin(angle), 3 + 4 * share)
    }, steps: 2)])
    static let ghost = art([
        soft([(0, -96), (44, -78), (58, -30), (50, 20), (34, 58), (44, 92), (10, 76), (-26, 98), (-24, 62), (-50, 24), (-58, -30), (-44, -78)]),
        Icon.oval(-20, -36, 8, 13, 0, isHole: true), Icon.oval(20, -36, 8, 13, 0, isHole: true), Icon.oval(0, 0, 10, 15, 0, isHole: true),
    ])
    static let puffs = [
        art([Icon.disc(0, 0, 58), Icon.disc(-50, 14, 40), Icon.disc(48, 20, 42), Icon.disc(-24, -42, 38), Icon.disc(32, -36, 40), Icon.disc(0, 42, 36)]),
        art([Icon.disc(6, 6, 56), Icon.disc(-46, -10, 42), Icon.disc(54, -8, 38), Icon.disc(-12, 46, 36), Icon.disc(20, -46, 40), Icon.disc(-58, 28, 28)]),
        art([Icon.disc(-6, 0, 54), Icon.disc(46, 6, 44), Icon.disc(-52, 18, 36), Icon.disc(-30, -38, 42), Icon.disc(18, -44, 34), Icon.disc(20, 44, 38)]),
    ]
    static let roundBubbles = [
        art([Icon.oval(0, 0, 100, 62, 0), soft([(-34, 48), (-10, 56), (-18, 78), (-44, 96), (-32, 72)])]),
        art([soft([(-96, -8), (-70, -48), (-10, -62), (58, -54), (96, -14), (88, 30), (40, 56), (-30, 60), (-84, 34)]), soft([(20, 48), (44, 46), (42, 74), (64, 94), (28, 80)])]),
        art([box(0, 0, 200, 116, 50), soft([(-10, 50), (18, 50), (8, 76), (-16, 94), (-10, 72)])]),
    ]
    static let spikyBubbles: [Art] = [(14, 100.0, 72.0, 0.0), (17, 100, 66, 7), (12, 100, 70, 12)].map { points, outer, inner, turn in
        art([Icon.poly((0..<(2 * points)).map { place in
            // Every other point is longer, as if somebody drew them quickly.
            let radius = place.isMultiple(of: 2) ? outer * (place % 4 == 0 ? 1 : 0.86) : inner, at = Icon.point(radius, Double(place) * 180 / Double(points) + turn)
            return CGPoint(x: at.x, y: at.y * 0.66)
        })])
    }
    static let bubble = art([Icon.disc(0, 0, 100), Icon.disc(0, 0, 90, isHole: true), stroke([(-66, -20, 3), (-46, -52, 7), (-16, -68, 3)]), Icon.disc(50, 50, 9)])
    /// `ドン`, `ゴゴゴ` and `バン` as strokes of a wide brush.
    static let sounds: [Art] = {
        typealias Stroke = [(Double, Double, Double)]
        let marks: [Stroke] = [[(70, -96, 5), (84, -70, 11)], [(94, -106, 5), (108, -80, 11)]]
        let don: [Stroke] = [[(10, -90, 13), (14, 0, 15), (6, 96, 8)], [(18, -20, 13), (72, 14, 6)]] + marks
        let n: [Stroke] = [[(-60, -62, 6), (-22, -36, 14)], [(-64, 70, 16), (10, 40, 13), (76, -54, 4)]]
        let go: [Stroke] = [[(-60, -56, 11), (56, -64, 14), (52, 6, 12), (46, 70, 9)], [(-72, 66, 8), (52, 58, 14)]] + marks
        let ba: [Stroke] = [[(-22, -40, 9), (-40, 20, 13), (-84, 70, 4)], [(26, -52, 7), (52, 6, 14), (74, 72, 9)]] + marks
        func sign(_ parts: [Stroke], _ x: Double, _ y: Double = 0, _ size: Double = 1) -> [Contour] { moved(parts.map { stroke($0) }, x: x, y: y, scale: size) }
        return [art(sign(don, -70) + sign(n, 90, 14)), art(sign(go, -190, 26, 0.86) + sign(go, 0) + sign(go, 200, -26, 1.12)), art(sign(ba, -90) + sign(n, 100, 14))]
    }()
    static let rush = art([poly([(-100, -3), (100, 0), (-100, 3)])])

    // MARK: Horror & Supernatural

    static let eyelids = art([soft([(-100, 0), (-54, -36), (0, -48), (54, -38), (100, 4), (52, 30), (0, 38), (-54, 30)])])
    static let slit = art([Icon.disc(0, 0, 100), Icon.oval(0, 0, 22, 84, 0, isHole: true)])
    static let hands: [Art] = {
        func hand(_ tips: [(Double, Double)], thumb: (Double, Double)) -> Art {
            let palm = soft([(-34, 0), (-38, -40), (-22, -62), (22, -64), (38, -42), (32, 0), (24, 60), (30, 150), (-30, 150), (-24, 60)])
            let fingers = zip([-28.0, -10, 10, 27], tips).map { root, tip in stroke([(root, -46, 11), ((root + tip.0) / 2 + 3, (tip.1 - 46) / 2 - 4, 9.5), (tip.0, tip.1, 4)]) }
            return art([palm, stroke([(30, -14, 12), (52, -34, 10), (thumb.0, thumb.1, 4)])] + fingers, side: 260)
        }
        return [hand([(-58, -126), (-20, -150), (18, -146), (50, -116)], thumb: (80, -58)), hand([(-46, -104), (-30, -142), (8, -152), (44, -132)], thumb: (74, -76)),
            hand([(-66, -108), (-26, -136), (24, -138), (62, -96)], thumb: (84, -40))]
    }()
    static let puppetBar = art([box(0, 0, 160, 14, 6), box(0, -4, 16, 60, 6), Icon.disc(0, -40, 10)])
    /// A thread that hangs between its two ends.
    static func thread(_ wide: Double, _ sag: Double, half: Double) -> Art {
        art([stroke((0...10).map { place in
            let share = Double(place) / 10
            return ((share - 0.5) * wide, 4 * sag * share * (1 - share), half)
        }, steps: 1)], side: 500)
    }
    static let web: Art = {
        let spokes = [0.0, 24, 48, 72, 90]
        let rings = [34.0, 58, 82].map { radius in stroke(spokes.flatMap { angle -> [(Double, Double, Double)] in
            let at = Icon.point(radius, 90 + angle), dip = Icon.point(radius * 0.88, 90 + angle + 12)
            return angle == 90 ? [(at.x, at.y, 0.9)] : [(at.x, at.y, 0.9), (dip.x, dip.y, 0.9)]
        }, steps: 1) }
        return art(spokes.map { angle in
            let at = Icon.point(100, 90 + angle)
            return Icon.bar(0, 0, at.x, at.y, 1.1)
        } + rings, side: 300)
    }()
    static let veins: [Art] = [
        [[(-100, 0, 9), (-50, -9, 7), (0, 5, 5), (50, -7, 3.4), (100, 3, 0.8)], [(-40, -8, 5), (-14, -34, 3.4), (22, -46, 0.8)], [(6, 5, 4), (32, 30, 2.8), (66, 42, 0.8)], [(52, -7, 3), (72, -24, 0.8)]],
        [[(-100, 0, 9), (-56, 10, 7), (-8, -2, 5), (42, 13, 3.4), (98, 0, 0.8)], [(-52, 9, 5), (-28, 34, 3.4), (4, 50, 0.8)], [(-6, -2, 4), (16, -30, 2.8), (50, -36, 0.8)], [(16, -28, 2.4), (22, -48, 0.8)]],
        [[(-100, 0, 9), (-44, -4, 7), (12, 9, 5), (60, -3, 3), (100, -13, 0.8)], [(-20, 0, 5), (2, -26, 3.4), (40, -42, 0.8)], [(-34, -3, 4), (-18, 22, 2.8), (20, 40, 0.8)], [(56, -2, 3), (80, 18, 0.8)]],
    ].map { parts in art(parts.map { stroke($0) }) }
    static let flame = art([Icon.flame(100, 52)])
    static let candle = art([box(0, 10, 46, 100, 7), soft([(-26, -34), (0, -46), (26, -34), (24, -14), (16, 2), (12, -16), (-6, -18), (-12, 8), (-20, -10)])])
    static let wisp = art([stroke([(4, 100, 1), (-16, 58, 5), (16, 14, 7), (-14, -36, 6), (12, -100, 1)])])
    static let gate = art([
        stroke([(-112, -104, 9), (-60, -92, 9), (0, -88, 9), (60, -92, 9), (112, -104, 9)]), box(0, -74, 186, 9), box(0, -40, 158, 11), box(0, -57, 13, 26),
        poly([(-72, -74), (-56, -74), (-62, 100), (-82, 100)]), poly([(72, -74), (56, -74), (62, 100), (82, 100)]),
    ], side: 300)

    // MARK: Old Japan

    /// A curtain in two halves below its rod.
    static func noren(_ wide: Double, _ high: Double) -> Art {
        let half = wide / 2, gap = max(0.6, wide * 0.012)
        return art([poly([(-half, 0), (-gap, 0), (-gap * 1.6, high), (-half * 0.98, high * 0.97)]), poly([(half, 0), (gap, 0), (gap * 1.6, high), (half * 0.98, high * 0.97)])], side: 400)
    }
    static let crest = art(Icon.ring(100, 12) + [Icon.disc(0, -36, 24), Icon.disc(-32, 20, 24), Icon.disc(32, 20, 24)])
    static let makeup: [Art] = [
        [[(-100, 34, 2), (-56, -14, 13), (0, -36, 17), (60, -32, 12), (100, -56, 2)]], [[(-96, 48, 2), (-46, 16, 16), (10, 6, 15), (54, 22, 9), (98, 14, 1.5)]],
        [[(-100, 10, 2), (-60, -26, 11), (-10, -22, 17), (44, 6, 13), (76, 40, 7), (70, 62, 1.5)]],
    ].map { parts in art(parts.map { stroke($0) }) }
    /// The wood of a paper screen, two bars across and as many upright ones as fit.
    static func lattice(_ wide: Double, _ high: Double, half: Double) -> Art {
        let columns = max(2, Int((wide / 17).rounded()))
        let upright = (1..<columns).map { box(-wide / 2 + wide * Double($0) / Double(columns), 0, half * 1.2, high) }, across = [-1.0, 1].map { box(0, $0 * high / 6, wide, half * 1.2) }
        return art([box(0, 0, wide, high), box(0, 0, wide - 4 * half, high - 4 * half, 0, isHole: true)] + upright + across, side: 500)
    }
    static let waves: Art = {
        // Rows of fans, each half a fan to the side of the one below it. Only the upper part of a fan can be seen.
        let fans = [(-50.0, 100.0), (50, 100), (0, 70), (-100, 70), (100, 70), (-50, 40), (50, 40)]
        return art(fans.flatMap { x, y in [46.0, 32, 18].map { radius -> Contour in
            let arc = (0...8).map { Icon.point(radius, -52 + Double($0) * 13, x, y) }, inner = (0...8).map { Icon.point(radius - 6, 52 - Double($0) * 13, x, y) }
            return Icon.poly(arc + inner)
        } })
    }()
    static let hempLeaf = art((0..<6).flatMap { place -> [Contour] in
        let angle = Double(place) * 60, tip = Icon.point(100, angle), side = Icon.point(57.7, angle + 30), other = Icon.point(57.7, angle - 30)
        return [Icon.bar(0, 0, tip.x, tip.y, 2.4), Icon.bar(0, 0, side.x, side.y, 2.4), Icon.bar(side.x, side.y, tip.x, tip.y, 2.4), Icon.bar(other.x, other.y, tip.x, tip.y, 2.4)]
    })
    static let arrowFeather: Art = {
        func vane(_ side: Double, _ y: Double) -> Contour { poly([(side * 5, y - 10), (side * 62, y - 44), (side * 62, y - 10), (side * 5, y + 24)]) }
        let vanes = [-64.0, 0, 64].flatMap { [vane(-1, $0), vane(1, $0)] }
        return art(vanes + [box(0, 0, 4, 200)])
    }()
    /// Bars with round ends that lie over each other, as painted clouds.
    static func clouds(_ pattern: Int) -> Art {
        let rows: [(Double, Double, Double)] = [
            [(-60, 0, 280), (40, 20, 340), (-20, 40, 240)], [(50, 0, 220), (-30, 20, 360), (70, 40, 260), (-60, 60, 160)], [(-40, 0, 300), (60, 20, 220), (-10, 40, 340)],
        ][pattern % 3]
        return art(rows.map { box($0.0, $0.1, $0.2, 19, 9.5) }, side: 600)
    }

    // MARK: Stage, Game & Everyday

    /// Loops of a pen, from one end to the other.
    static func loops(_ count: Int, wide: Double, high: Double, half: Double) -> Art {
        let points = max(8, count * 12)
        return art([stroke((0...points).map { place in
            let share = Double(place) / Double(points), angle = share * Double(count) * 2 * .pi
            return ((share - 0.5) * wide + sin(angle) * wide / Double(count) * 0.42, (cos(angle) - 1) * high / 2, half * (0.6 + 0.4 * sin(angle + 1)))
        }, steps: 1)], side: 500)
    }
    static let nib = art([poly([(-86, 100), (-60, 20), (10, -60), (60, -10), (-20, 60)]), poly([(16, -66), (44, -94), (94, -44), (66, -16)]), Icon.disc(-18, 22, 10, isHole: true), Icon.bar(-80, 94, -26, 32, 2)])
    /// The white border of an instant photo, wider below.
    static func photo(_ wide: Double, _ high: Double, edge: Double) -> Art {
        art([box(0, edge * 0.8, wide + 2 * edge, high + 3.6 * edge, 1.5), box(0, 0, wide, high, 0, isHole: true)], side: 400)
    }
    static let flake = art((0..<6).flatMap { place in moved([Icon.bar(0, 0, 0, -100, 5), Icon.bar(0, -52, 24, -76, 4), Icon.bar(0, -52, -24, -76, 4), Icon.bar(0, -30, 14, -44, 3.4),
        Icon.bar(0, -30, -14, -44, 3.4)], turn: Double(place) * 60) })
    /// Half of a glass bowl, as a thin edge.
    static func dome(_ wide: Double, _ high: Double, half: Double) -> Art {
        let outer = (0...24).map { place in
            let angle = Double.pi * (1 - Double(place) / 24)
            return CGPoint(x: wide / 2 * cos(angle), y: -high * sin(angle))
        }
        let inner = (0...24).reversed().map { place in
            let angle = Double.pi * (1 - Double(place) / 24)
            return CGPoint(x: (wide / 2 - half * 2) * cos(angle), y: -(high - half * 2) * sin(angle))
        }
        return art([Icon.poly(outer + inner)], side: 1_000)
    }
    static func domeFill(_ wide: Double, _ high: Double) -> Art {
        art([Icon.poly((0...24).map { place in
            let angle = Double.pi * (1 - Double(place) / 24)
            return CGPoint(x: wide / 2 * cos(angle), y: -high * sin(angle))
        })], side: 600)
    }
    static let base = art([poly([(-96, -14), (96, -14), (100, 0), (92, 14), (-92, 14), (-100, 0)])], side: 400)
    static let stage = art([poly([(-84, -20), (84, -20), (100, 20), (-100, 20)])])
    static let camera = art(Icon.corners(100, 100, 40, 9))

    // Charms and flowers

    static let charms: [Art] = [
        star, heart, art([Icon.crescent(92)]), art([Icon.star(4, 100, 30)]), art([Icon.disc(0, -48, 46), Icon.disc(0, -48, 24, isHole: true), box(0, 40, 18, 108, 4), box(22, 60, 32, 14, 3), box(20, 86, 28, 14, 3)]),
        art([Icon.oval(0, 14, 70, 78, 0), box(0, -78, 26, 24, 6), Icon.oval(0, 44, 12, 18, 0, isHole: true)]),
    ]
    static let chainLinks = Art(path: "m 20 0 l 80 0 b 107 0 107 100 80 100 l 20 100 b -7 100 -7 0 20 0 m 22 26 b 8 26 8 74 22 74 l 78 74 b 92 74 92 26 78 26", width: 100, height: 100)
    /// A chain that hangs between two ends, as one drawing.
    static func chain(_ wide: Double, _ sag: Double, link: Double) -> Art {
        let count = max(4, min(90, Int(wide / (link * 0.74))))
        return art((0...count).flatMap { place -> [Contour] in
            let share = Double(place) / Double(count), x = (share - 0.5) * wide, y = 4 * sag * share * (1 - share), turn = atan2(4 * sag * (1 - 2 * share), wide) * 180 / .pi
            let own = place.isMultiple(of: 2) ? [Icon.oval(0, 0, link / 2, link * 0.32, 0), Icon.oval(0, 0, link * 0.3, link * 0.14, 0, isHole: true)] : [box(0, 0, link * 0.9, link * 0.2, link * 0.1)]
            return moved(own, x: x, y: y, turn: turn)
        }, side: 1_600)
    }
    static let rosePetals = art((0..<6).map { place in moved([soft([(0, 0), (-40, -34), (-36, -84), (0, -98), (36, -84), (40, -34)])], turn: Double(place) * 60)[0] })
    static let roseHeart = art([stroke((0...16).map { place in
        let share = Double(place) / 16, angle = share * 3.4 * .pi, radius = 12 + 84 * share
        return (radius * cos(angle), radius * sin(angle) * 0.92, 5 + 6 * share)
    }, steps: 2)])
    static let thorns = art([stroke([(-100, 30, 1.4), (-50, 4, 4), (0, 12, 4.6), (50, -6, 4), (100, -26, 1.4)]), poly([(-60, 6), (-46, -16), (-42, 4)]), poly([(-8, 14), (2, 36), (12, 12)]), poly([(36, 2), (52, -24), (54, -4)])], side: 300)
    static let leaf = art([Icon.poly(smooth([CGPoint(x: -100, y: 0), CGPoint(x: -40, y: -36), CGPoint(x: 30, y: -30), CGPoint(x: 100, y: 0), CGPoint(x: 30, y: 30), CGPoint(x: -40, y: 36)],
        isClosed: true)), Icon.poly([CGPoint(x: -80, y: -2), CGPoint(x: 70, y: -1.4), CGPoint(x: 70, y: 1.4), CGPoint(x: -80, y: 2)], isHole: true)])
    static let petal = art([soft([(0, -90), (46, -40), (40, 40), (0, 92), (-40, 40), (-46, -40)])])
}
