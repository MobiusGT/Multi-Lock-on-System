import Foundation

// MARK: - 19u Drawings of the elements

/// Original CC0 paths in a box of 100 by 100, like those of `IconicShape`. Every deck has three drawings or more, so two syllables next
/// to each other never have the same one.
enum ElementalShape {
    typealias Point = (x: Double, y: Double)

    // MARK: Tools

    static func outline(_ points: [Point]) -> String {
        let spots = points.map { "\(Int($0.x.rounded())) \(Int($0.y.rounded()))" }
        return "m \(spots.first ?? "0 0") l " + spots.dropFirst().joined(separator: " ")
    }

    /// A ribbon along a jagged line, thin at both ends.
    static func jagged(_ line: [Point], _ thick: Double, upright: Bool = true) -> String {
        func side(_ sign: Double) -> [Point] {
            line.enumerated().map { place, point in
                let half = sign * thick * (0.2 + sin(.pi * Double(place) / Double(line.count - 1))) / 2
                return upright ? (point.x + half, point.y) : (point.x, point.y + half)
            }
        }
        return outline(side(-1) + side(1).reversed())
    }

    private static func polar(_ radius: Double, _ angle: Double) -> Point { (50 + radius * cos(angle), 50 + radius * sin(angle)) }

    /// A closed line around the middle. An inner one runs the other way, so it is a hole.
    static func loop(_ count: Int, isHole: Bool = false, _ radius: (Int) -> Double) -> String {
        let points = (0..<count).map { polar(radius($0), 2 * .pi * Double($0) / Double(count)) }
        return outline(isHole ? points.reversed() : points)
    }

    /// A thin bar from one radius to another.
    private static func spoke(_ angle: Double, _ from: Double, _ to: Double, _ thick: Double, origin: Point = (50, 50)) -> String {
        let (dx, dy) = (cos(angle), sin(angle)), half = thick / 2
        return outline([
            (origin.x + from * dx - half * dy, origin.y + from * dy + half * dx), (origin.x + to * dx - half * dy, origin.y + to * dy + half * dx),
            (origin.x + to * dx + half * dy, origin.y + to * dy - half * dx), (origin.x + from * dx + half * dy, origin.y + from * dy - half * dx),
        ])
    }

    private static func spikes(_ count: Int, _ outer: Double, _ inner: Double, hole: Double) -> String {
        loop(2 * count) { $0.isMultiple(of: 2) ? outer - Double($0 % 3) * 4 : inner } + (hole > 0 ? " " + loop(20, isHole: true) { _ in hole } : "")
    }

    private static func ring(_ inner: Double, _ outer: Double = 50) -> String { loop(28) { _ in outer } + " " + loop(28, isHole: true) { _ in inner } }

    /// Many small stones in one drawing, so a cloud of them is one event.
    private static func grains(_ count: Int, seed: Int) -> String {
        var dice = KaraokeDice(seed: 0x6772_6169, syllable: seed, particle: 0)
        return (0..<count).map { _ in
            let x = dice.between(3, 97), y = dice.between(5, 95), size = dice.between(0.8, 2.6)
            return outline([(x - 1.6 * size, y), (x, y - size), (x + 1.6 * size, y), (x, y + size)])
        }.joined(separator: " ")
    }

    // MARK: Fire

    static let flames = [
        "m 50 100 b 18 100 8 74 22 50 b 30 36 34 22 30 4 b 48 14 56 30 54 44 b 62 38 64 28 62 18 b 82 36 92 62 82 82 b 76 94 64 100 50 100",
        "m 48 100 b 14 98 10 66 30 44 b 44 28 48 14 44 0 b 66 16 74 36 66 54 b 74 50 78 42 78 34 b 92 58 90 96 48 100",
        "m 52 100 b 22 100 12 80 18 62 b 22 48 36 40 34 20 b 46 28 50 40 48 50 b 58 40 62 20 56 2 b 80 22 92 52 86 76 b 82 92 70 100 52 100",
        "m 50 100 b 26 98 14 82 20 60 b 26 40 46 30 52 0 b 58 22 76 34 82 58 b 88 82 74 100 50 100",
    ]
    static let flameCore = "m 50 100 b 28 100 20 76 34 56 b 42 42 50 30 50 6 b 56 32 68 42 72 60 b 80 82 70 100 50 100"
    static let cinders = [
        "m 20 8 l 78 0 100 46 66 100 12 82 0 38", "m 0 30 l 44 0 100 20 84 76 40 100 10 74",
        "m 10 0 l 70 14 100 60 58 100 0 70", "m 34 0 l 100 34 80 100 20 90 0 40",
    ]
    static let jets = [
        "m 50 0 b 62 26 74 52 72 78 b 70 94 60 100 50 100 b 40 100 30 94 28 78 b 26 52 38 26 50 0",
        "m 50 0 b 56 20 80 40 78 70 b 76 92 64 100 50 100 b 36 100 24 92 22 70 b 20 40 44 20 50 0",
        "m 46 0 b 66 30 66 56 70 80 b 68 96 60 100 50 100 b 40 100 32 96 30 80 b 34 56 34 30 46 0",
    ]
    static let shockDiamonds = "m 50 4 l 62 18 50 34 38 18 m 50 36 l 64 52 50 68 36 52 m 50 70 l 62 82 50 96 38 82"
    static let fireRings = [spikes(15, 50, 41, hole: 33), spikes(18, 50, 42, hole: 35), spikes(12, 50, 39, hole: 31)]

    // MARK: Water

    static let inkWaves = [
        "m 0 100 b 4 60 20 24 54 10 b 74 2 94 8 100 26 b 94 20 84 20 78 26 b 88 28 92 36 90 44 b 82 36 72 36 66 42 b 74 46 76 54 72 60 b 62 52 50 56 46 66 b 42 78 46 92 60 100",
        "m 0 100 b 0 54 26 14 62 6 b 82 0 98 12 98 32 b 90 22 80 24 76 32 b 84 34 86 42 82 50 b 74 42 64 44 60 52 b 66 58 66 66 60 72 b 52 66 44 72 44 82 b 44 90 50 96 58 100",
        "m 0 100 b 10 66 14 34 46 14 b 66 2 90 2 100 18 b 90 16 82 20 80 28 b 90 32 94 42 88 50 b 80 40 70 42 66 50 b 72 56 70 66 64 70 b 56 62 46 68 46 80 b 46 90 54 96 66 100",
    ]
    /// The light stripes inside a wave.
    static let waveStripes = "m 8 98 b 14 62 30 34 58 22 b 38 40 26 66 24 98 m 32 98 b 32 74 40 56 52 46 b 44 62 40 80 42 98"
    static let bubbles = [
        ring(43) + " m 24 34 b 28 22 38 16 48 16 b 38 22 32 28 30 38", ring(45) + " m 66 26 b 76 34 80 46 78 56 b 74 44 70 38 62 32",
        ring(41) + " m 28 28 l 38 22 40 30 32 36",
    ]
    static let ripples = [ring(44), ring(47), ring(46) + " " + ring(30, 33)]
    static let splashes = [
        "m 4 88 b 10 70 8 40 0 14 b 16 30 22 50 26 66 b 28 40 34 16 44 0 b 44 24 46 46 50 62 b 56 40 66 22 80 8 b 74 32 72 52 74 68 b 82 54 90 44 100 36 b 94 60 94 82 96 88 b 78 104 22 104 4 88",
        "m 2 88 b 6 76 4 52 2 34 b 14 44 20 56 24 70 b 24 44 26 22 32 4 b 40 22 42 44 44 64 b 52 38 60 16 70 0 b 70 26 68 48 70 66 b 78 46 88 32 98 24 b 92 52 92 80 94 88 b 78 104 22 104 2 88",
        "m 6 88 b 8 66 0 44 0 26 b 14 36 24 50 30 68 b 34 40 44 18 56 2 b 54 28 56 46 60 64 b 68 48 80 34 94 20 b 88 46 86 72 98 88 b 78 104 22 104 6 88",
    ]
    /// 20b: from their corner, because one that hangs is not placed by its middle.
    static let drops = [
        "m 50 0 b 60 30 92 50 92 70 b 92 88 74 100 50 100 b 26 100 8 88 8 70 b 8 50 40 30 50 0",
        "m 50 0 b 56 34 84 48 84 72 b 84 90 70 100 50 100 b 30 100 16 90 16 72 b 16 48 44 34 50 0",
        "m 44 0 b 58 26 96 46 92 72 b 88 90 70 100 50 100 b 28 100 6 86 10 66 b 14 46 40 30 44 0",
    ].map(KaraokeLineAnimator.fromCorner)

    // MARK: Lightning

    static let skyBolts = [
        jagged([(56, 0), (40, 18), (58, 34), (36, 54), (54, 68), (42, 86), (50, 100)], 9) + " " + jagged([(58, 34), (76, 46), (70, 58), (90, 72)], 5),
        jagged([(44, 0), (60, 16), (42, 32), (62, 50), (46, 66), (56, 82), (50, 100)], 9) + " " + jagged([(42, 32), (24, 42), (30, 56), (8, 70)], 5),
        jagged([(50, 0), (34, 20), (52, 30), (44, 52), (64, 64), (44, 80), (50, 100)], 9) + " " + jagged([(44, 52), (22, 60), (28, 74), (12, 88)], 5) + " " + jagged([(52, 30), (74, 36), (84, 50)], 4),
        jagged([(60, 0), (50, 14), (64, 26), (38, 44), (52, 60), (36, 78), (50, 100)], 9) + " " + jagged([(64, 26), (84, 34), (92, 52)], 5),
    ]
    static let sparks = [
        jagged([(0, 60), (18, 30), (34, 66), (52, 24), (70, 62), (84, 34), (100, 50)], 16, upright: false),
        jagged([(0, 40), (14, 64), (32, 28), (50, 70), (66, 34), (86, 66), (100, 44)], 16, upright: false),
        jagged([(0, 50), (24, 22), (40, 58), (58, 40), (76, 74), (100, 42)], 16, upright: false),
        jagged([(0, 44), (16, 26), (36, 72), (54, 34), (72, 48), (88, 20), (100, 56)], 16, upright: false),
    ]
    static let railArcs = [
        jagged([(0, 50), (12, 20), (25, 74), (38, 30), (52, 80), (66, 26), (80, 66), (90, 36), (100, 50)], 13, upright: false),
        jagged([(0, 50), (10, 72), (24, 26), (40, 70), (55, 18), (70, 74), (84, 34), (100, 50)], 13, upright: false),
        jagged([(0, 50), (16, 34), (30, 80), (46, 22), (60, 60), (74, 16), (88, 70), (100, 50)], 13, upright: false),
    ]
    static let crackles = [spikes(9, 50, 25, hole: 20), spikes(11, 50, 28, hole: 23), spikes(8, 50, 22, hole: 17)]

    // MARK: Wind

    static let ribbons = [
        "m 0 58 b 20 12 72 4 100 36 b 70 20 34 28 14 60 b 34 84 74 88 96 66 b 78 100 16 104 0 58",
        "m 0 44 b 14 96 80 104 100 60 b 76 84 34 80 16 46 b 30 14 66 10 88 26 b 66 -8 6 -4 0 44",
        "m 0 70 b 10 20 60 0 100 14 b 64 14 30 36 20 72 b 44 90 78 84 100 58 b 86 104 20 110 0 70",
    ]
    static let leaves = [
        "m 0 100 b 6 60 30 10 100 0 b 92 62 54 92 14 88 l 4 100", "m 0 92 b 0 40 44 0 100 6 b 100 60 58 100 12 84 l 6 100",
        "m 4 100 b 12 70 12 24 78 0 b 104 40 74 88 20 90", "m 0 96 b 18 50 50 22 100 0 b 82 54 60 90 16 84",
    ]
    static let airBlades = [
        "m 6 100 b -10 48 22 4 100 0 b 50 20 28 54 6 100", "m 0 90 b 2 40 40 0 96 6 b 100 6 60 26 40 48 b 24 66 14 84 0 90", "m 10 100 b -12 60 6 12 90 0 b 54 24 24 46 26 74 b 24 90 20 96 10 100",
    ]
    private static func seed(_ rays: Int) -> String {
        let crown = (0..<rays).map { ray in spoke(-.pi + .pi * (Double(ray) + 0.5) / Double(rays), 0, 44, 2.4, origin: (50, 46)) }
        return (crown + [spoke(.pi / 2, 0, 44, 2.4, origin: (50, 46)), "m 46 82 l 54 82 56 92 50 100 44 92"]).joined(separator: " ")
    }
    static let dandelions = [seed(7), seed(9), seed(5)]

    // MARK: Ice

    static let hexShards = [
        "m 50 0 l 78 20 72 80 50 100 26 78 22 22", "m 44 0 l 76 30 66 100 30 94 18 34", "m 56 0 l 80 26 82 74 60 100 28 86 34 20", "m 50 0 l 68 14 62 100 40 100 32 18",
    ]
    private static func flake(_ branch: Double, _ length: Double, tip: Double) -> String {
        (0..<6).map { arm in
            let angle = .pi / 3 * Double(arm), fork = polar(branch, angle)
            return ([spoke(angle, 0, tip, 5)] + [-1.0, 1].map { spoke(angle + $0 * .pi / 3.4, 0, length, 4, origin: fork) }).joined(separator: " ")
        }.joined(separator: " ")
    }
    static let flakes = [flake(26, 18, tip: 50), flake(18, 22, tip: 47), flake(34, 13, tip: 50)]
    static let glassShards = [
        "m 0 0 l 100 28 32 100", "m 20 0 l 100 40 60 100 0 62", "m 0 40 l 70 0 100 100", "m 40 0 l 100 86 0 100", "m 0 10 l 84 0 100 70 30 100",
    ]
    static let iceCracks = jagged([(0, 30), (30, 44), (52, 36), (74, 60), (100, 54)], 4, upright: false) + " " + jagged([(52, 36), (60, 12), (54, 0)], 4) + " " + jagged([(30, 44), (24, 74), (34, 100)], 4)
    static let veils = [
        "m 0 100 b 6 64 0 34 8 10 b 22 28 28 2 42 14 b 56 26 62 0 76 8 b 92 16 96 52 100 100 b 78 84 66 96 50 86 b 32 78 18 96 0 100",
        "m 0 100 b 2 52 12 26 22 4 b 34 22 44 12 54 2 b 64 24 78 16 88 8 b 98 34 96 66 100 100 b 84 90 70 80 54 92 b 36 100 16 82 0 100",
        "m 0 100 b 8 70 2 40 14 18 b 26 0 36 26 48 8 b 60 -6 70 22 84 12 b 96 28 94 72 100 100 b 86 78 60 92 46 82 b 28 74 14 90 0 100",
    ]

    // MARK: Earth

    static let seams = [
        jagged([(0, 52), (14, 34), (28, 60), (44, 40), (58, 66), (74, 42), (88, 58), (100, 48)], 26, upright: false) + " " + jagged([(44, 40), (50, 16), (46, 0)], 7),
        jagged([(0, 46), (18, 64), (34, 40), (50, 62), (64, 36), (82, 58), (100, 50)], 26, upright: false) + " " + jagged([(64, 36), (58, 14), (66, 0)], 7),
        jagged([(0, 50), (12, 62), (30, 36), (46, 58), (62, 44), (80, 68), (100, 46)], 26, upright: false) + " " + jagged([(30, 36), (24, 14), (30, 0)], 7),
    ]
    static let rocks = [
        "m 24 0 l 72 6 100 40 86 86 44 100 6 74 0 30", "m 40 0 l 90 18 100 62 66 100 18 90 0 44", "m 14 10 l 60 0 96 26 100 70 60 100 10 84 0 46", "m 34 0 l 84 10 100 54 74 94 24 100 0 60",
    ]
    static let facets = "m 24 8 l 66 12 50 44 16 40 m 58 48 l 88 40 80 74 56 84"
    static let sand = [grains(20, seed: 1), grains(18, seed: 2), grains(22, seed: 3)]
    static let sandRibbon = "m 0 56 b 26 20 60 40 100 18 b 70 52 40 44 0 56 m 10 88 b 40 60 66 78 96 60 b 68 88 44 80 10 88"
    static let crystals = [
        "m 40 100 l 32 34 46 0 60 30 58 100 m 30 100 l 6 58 8 34 24 48 38 100 m 62 100 l 78 50 94 40 92 64 72 100", "m 42 100 l 36 22 52 0 64 26 60 100 m 34 100 l 14 66 0 44 22 46 40 100 m 64 100 l 74 38 88 22 90 48 74 100",
        "m 36 100 l 26 28 38 4 54 32 56 100 m 28 100 l 4 72 6 52 20 60 34 100 m 60 100 l 66 26 82 10 86 38 72 100",
    ]
    static let shell = "m 0 0 b 40 -4 86 14 100 50 b 86 86 40 104 0 100 l 14 80 4 62 18 48 6 30 16 14"

    // MARK: Blossom

    static let petals = [
        "m 50 100 b 10 76 -4 30 30 4 l 50 20 70 4 b 104 30 90 76 50 100", "m 44 100 b 0 70 8 20 40 0 l 54 18 76 8 b 104 44 84 86 44 100", "m 56 100 b 16 88 -4 44 24 8 l 44 18 60 0 b 92 20 100 72 56 100",
    ]
    static let blossom = (0..<5).map { leaf in
        let angle = 2 * .pi * Double(leaf) / 5 - .pi / 2
        func at(_ radius: Double, _ turn: Double) -> String { let point = polar(radius, angle + turn); return "\(Int(point.x.rounded())) \(Int(point.y.rounded()))" }
        return "m \(at(6, 0)) b \(at(24, -0.72)) \(at(46, -0.5)) \(at(50, -0.2)) l \(at(43, 0)) \(at(50, 0.2)) b \(at(46, 0.5)) \(at(24, 0.72)) \(at(6, 0))"
    }.joined(separator: " ")
    static let vines = [
        "m 0 60 b 18 20 34 24 50 54 b 66 84 84 80 100 40 b 88 96 62 100 46 66 b 32 38 18 36 0 60 m 20 34 l 14 14 28 30 m 58 68 l 70 52 66 76 m 82 74 l 92 92 76 80", "m 0 40 b 20 84 36 78 50 46 b 64 14 82 18 100 56 b 84 6 60 0 44 38 b 30 66 18 66 0 40 m 22 66 l 14 86 30 70 m 54 36 l 66 50 62 28 m 80 24 l 92 8 76 18",
        "m 0 52 b 14 14 40 10 54 44 b 66 72 86 70 100 30 b 92 88 60 96 44 58 b 32 30 16 30 0 52 m 24 26 l 22 6 34 24 m 50 60 l 38 74 56 68 m 84 66 l 98 78 78 74",
    ]
    static let lights = [IconicShape.disc, IconicShape.glint, "m 50 0 b 84 10 84 90 50 100 b 16 90 16 10 50 0"]
    static let maples = [
        "m 48 100 l 48 78 26 84 30 72 2 54 12 48 6 28 24 32 28 22 40 36 36 10 44 14 50 0 56 14 64 10 60 36 72 22 76 32 94 28 88 48 98 54 70 72 74 84 52 78 53 100",
        "m 44 100 l 48 76 22 80 28 68 0 46 14 44 12 24 28 32 34 20 42 40 42 12 52 0 58 16 58 40 72 18 74 32 96 30 86 46 100 60 70 68 76 82 52 76 50 100",
        "m 54 100 l 50 80 30 90 30 74 4 62 12 52 0 34 22 36 24 24 40 40 34 16 42 16 46 0 56 12 62 8 60 38 78 26 78 36 100 38 88 52 96 62 72 72 70 86 54 80 60 100",
    ]
    static let grass = "m 0 100 b 12 60 14 30 6 0 b 24 34 26 70 20 100 m 30 100 b 40 66 50 40 66 20 b 58 50 50 78 46 100 m 60 100 b 72 60 84 40 100 34 b 88 58 80 80 76 100"

    // MARK: Light and void

    static let beams = ["m 40 0 l 60 0 100 100 0 100", "m 36 0 l 58 0 100 100 12 100", "m 42 0 l 64 0 88 100 0 100"]
    static let coronas = [spikes(12, 50, 34, hole: 29), spikes(16, 50, 35, hole: 30), spikes(10, 50, 33, hole: 28)]
    private static func spiral(_ arms: Int, _ turns: Double) -> String {
        (0..<arms).map { arm in
            func edge(_ width: Double) -> [Point] {
                (0...9).map { step in
                    let share = Double(step) / 9, angle = 2 * .pi * (Double(arm) / Double(arms) + turns * share)
                    return polar(6 + 44 * share, angle + width * sin(.pi * share))
                }
            }
            return outline(edge(0) + edge(0.75).reversed())
        }.joined(separator: " ")
    }
    static let vortices = [spiral(3, 0.7), spiral(4, 0.55), spiral(2, 0.9)]
    static let rifts = [
        "m 50 0 l 60 16 54 30 78 44 70 58 84 66 58 82 50 100 40 84 46 70 20 60 32 48 14 34 42 20", "m 46 0 l 58 20 70 28 62 42 90 54 64 64 70 80 52 100 44 82 30 76 38 60 8 48 36 36 32 20", "m 54 0 l 56 18 80 32 66 46 78 60 60 72 62 86 48 100 46 80 22 70 36 54 18 42 44 28",
    ]
}
