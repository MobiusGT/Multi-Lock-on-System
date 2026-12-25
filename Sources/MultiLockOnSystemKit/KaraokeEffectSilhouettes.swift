import CoreGraphics
import Foundation

// MARK: - 19q The drawings that take turns

private typealias Art = KaraokeIconArt

/// Original drawings for `\p1` in one color, CC0. Each fills a box of 200 by 200 with its longer side and starts at its own corner, so a
/// player puts its middle on its place.
extension KaraokeSilhouetteDeck {
    public var drawings: [String] { Self.all[self] ?? [] }

    /// A brushstroke and a blade are laid along something, so their height counts too.
    static func size(of drawing: String) -> CGSize {
        let numbers = drawing.split(separator: " ").compactMap { Double($0) }
        return CGSize(width: stride(from: 0, to: numbers.count, by: 2).map { numbers[$0] }.max() ?? 0, height: stride(from: 1, to: numbers.count, by: 2).map { numbers[$0] }.max() ?? 0)
    }

    private static let all = Dictionary(uniqueKeysWithValues: allCases.map { deck in
        let drawings = switch deck {
        case .bolts: Drawings.bolts
        case .blasts: Drawings.blasts
        case .flames: Drawings.flames
        case .petals: Drawings.petals
        case .hearts: Drawings.hearts
        case .stars: Drawings.stars
        case .notes: Drawings.notes
        case .splashes: Drawings.splashes
        case .inkBlots: Drawings.inkBlots
        case .inkStrokes: Drawings.inkStrokes
        case .shards: Drawings.shards
        case .snowflakes: Drawings.snowflakes
        case .puffs: Drawings.puffs
        case .glints: Drawings.glints
        case .blades: Drawings.blades
        case .rings: Drawings.rings
        case .blossoms: Drawings.blossoms
        case .feathers: Drawings.feathers
        case .leaves: Drawings.leaves
        case .bubbles: Drawings.bubbles
        case .confetti: Drawings.confetti
        case .paws: Drawings.paws
        case .sigils: Drawings.sigils
        case .wisps: Drawings.wisps
        }
        return (deck, drawings.map(fitted))
    })

    private static func fitted(_ contours: [Art.Contour]) -> String {
        let outline = VectorOutline(contours: contours), box = outline.path.boundingBoxOfPath, scale = Double(CompositeVectorIcon.side) / max(box.width, box.height)
        return KaraokeLineAnimator.fromCorner(outline.map { CGPoint(x: ($0.x - box.midX) * scale, y: ($0.y - box.midY) * scale) }.rounded(within: CompositeVectorIcon.side / 2).drawing)
    }
}

private enum Drawings {
    // MARK: Electricity

    static let bolts: [[Art.Contour]] = [
        [Art.poly([(14, -100), (-58, 10), (-8, 6), (-26, 100), (58, -18), (8, -12), (46, -100)])],
        [
            Art.poly([(6, -100), (-38, -22), (-10, -24), (-34, 32), (-6, 26), (-24, 100), (30, 6), (4, 10), (28, -40), (0, -36), (38, -100)]),
            Art.poly([(16, -12), (58, 22), (40, 26), (76, 78), (18, 34), (36, 28), (4, 8)]),
        ],
        [Art.poly([(-16, -100), (-34, -28), (-2, -36), (-26, 34), (4, 26), (-12, 100), (32, 6), (4, 12), (28, -56), (-4, -46), (12, -100)])],
        [0.0, 118, 236].map { turn in Art.turned([(-9, 6), (-20, -44), (0, -40), (-10, -100), (26, -30), (6, -34), (11, 6)], turn) },
        [Art.poly([(-30, -92), (-70, 4), (-18, -8), (-46, 92), (74, -30), (16, -16), (44, -92)])],
    ]

    // MARK: Explosions

    static let blasts: [[Art.Contour]] = [
        [Art.spikes([100, 44, 82, 50, 96, 40, 72, 48, 100, 46, 86, 42, 92, 50, 70, 44, 98, 48, 78, 42])],
        [Art.spikes([96, 58, 100, 60, 88, 62, 100, 56, 94, 60, 100, 62, 86, 58, 98, 60], round: true)],
        // Clouds of smoke that burst out of a flash.
        [Art.disc(0, 8, 52), Art.disc(-48, -8, 32), Art.disc(48, -4, 34), Art.disc(-22, -44, 34), Art.disc(26, -46, 32), Art.disc(-40, 38, 30), Art.disc(38, 42, 30)]
            + [-62.0, -20, 24, 66].map { Art.wedge(66, 104, 9, $0) } + [Art.wedge(66, 100, 8, 150), Art.wedge(66, 98, 8, 206)],
        [Art.spikes([100, 66, 90, 64, 100, 68, 86, 64, 98, 66, 92, 62, 100, 66, 88, 64, 96, 68, 90, 62]), Art.spikes([44, 34, 48, 36, 42, 34, 46, 32, 44, 36, 48, 34], isHole: true)],
        // A ball of fire with its tongues behind it.
        [Art.soft([(-46, 60), (-58, 10), (-86, -36), (-46, -22), (-44, -84), (-12, -34), (8, -100), (24, -34), (62, -76), (52, -14), (88, -18), (58, 26), (46, 62), (0, 88)])],
    ]

    static let flames: [[Art.Contour]] = [
        [Art.flame(100, 62)],
        [Art.soft([(0, 100), (-52, 78), (-60, 20), (-44, -26), (-26, 6), (-14, -100), (18, -34), (30, -4), (44, -46), (62, 22), (50, 78)])],
        [Art.soft([(-4, 100), (-50, 66), (-46, 4), (-8, -34), (-22, -100), (40, -44), (30, 6), (56, 10), (44, 74)])],
        [Art.flame(100, 40), Art.disc(-44, -30, 9), Art.disc(42, -62, 7)],
    ]

    // MARK: Flowers

    static let petals: [[Art.Contour]] = [
        [Art.petal(44, notch: 26)],
        [Art.petal(30, notch: 16)],
        Art.blossom(0, 0, 100, 0),
        [Art.petal(24, notch: 14, length: 74, turn: -38, x: -14, y: 0), Art.petal(24, notch: 14, length: 74, turn: 42, x: 16, y: 6)],
        // One that is rolled in at its side.
        [Art.soft([(10, 100), (-30, 58), (-56, -4), (-50, -66), (-24, -98), (-6, -72), (18, -100), (44, -58), (34, -10), (4, 30), (22, 70)])],
    ]

    // MARK: Hearts, stars and notes

    static let hearts: [[Art.Contour]] = [
        [Art.heart(0, 0, 100, dip: 46)],
        [Art.heart(0, 0, 100, dip: 30, wide: 1.16)],
        [Art.heart(0, 0, 100, dip: 60, wide: 0.82)],
        [Art.heart(-18, 18, 80, dip: 46), Art.heart(78, -66, 30, dip: 46)],
    ]

    static let stars: [[Art.Contour]] = [
        [Art.star(5, 100, 40)],
        [Art.star(5, 100, 56)],
        [Art.star(5, 84, 34, x: -12, y: 12), Art.star(5, 28, 12, x: 72, y: -66, turn: 20)],
        [Art.star(5, 100, 46), Art.star(5, 48, 20, isHole: true)],
    ]

    static let notes: [[Art.Contour]] = [
        [Art.oval(-26, 70, 36, 26, -20), Art.poly([(-2, 66), (-2, -100), (12, -100), (12, 66)]), Art.soft([(4, -104), (18, -66), (62, -40), (46, 14), (40, -16), (4, -44)])],
        [Art.oval(-62, 66, 30, 22, -20), Art.oval(42, 52, 30, 22, -20), Art.poly([(-46, 62), (-46, -78), (-34, -78), (-34, 62)]), Art.poly([(58, 48), (58, -92), (70, -92), (70, 48)]), Art.poly([(-46, -78), (70, -92), (70, -58), (-46, -44)])],
        [Art.oval(-16, 68, 40, 28, -20), Art.poly([(10, 64), (10, -100), (24, -100), (24, 64)])],
        [
            Art.oval(-26, 72, 34, 24, -20), Art.poly([(-4, 68), (-4, -100), (9, -100), (9, 68)]), Art.soft([(2, -104), (16, -74), (58, -52), (46, -8), (38, -34), (2, -56)]),
            Art.soft([(2, -58), (16, -30), (54, -8), (42, 34), (34, 8), (2, -12)]),
        ],
    ]

    // MARK: Water and ink

    static let splashes: [[Art.Contour]] = [
        [Art.tear(0, 0, 100, 58)],
        // A crown of water, with two drops above it.
        [
            Art.soft([(-96, 34), (-70, 26), (-82, -40), (-44, 14), (-34, -78), (-4, 8), (30, -88), (38, 12), (84, -36), (68, 28), (98, 36), (60, 66), (0, 78), (-60, 66)]),
            Art.tear(-66, -72, 17, 11), Art.tear(66, -70, 19, 12),
        ],
        [Art.tear(-34, 26, 70, 42), Art.tear(44, -34, 46, 27), Art.tear(58, 62, 27, 16)],
        [Art.soft([(-94, 54), (-80, -8), (-34, -64), (36, -76), (86, -46), (40, -44), (-2, -12), (-28, 40), (-60, 74)]), Art.disc(62, 2, 14), Art.disc(28, 38, 10), Art.disc(90, 34, 8)],
    ]

    static let inkBlots: [[Art.Contour]] = [
        [Art.blob([70, 46, 92, 50, 62, 44, 78, 48, 58, 42, 88, 46]), Art.disc(78, -70, 11), Art.disc(-84, 50, 14), Art.disc(-58, 86, 7), Art.disc(92, 38, 8)],
        [Art.blob([58, 66, 44, 52, 90, 40, 60, 74, 46, 62, 80, 42, 56, 50]), Art.disc(-74, -74, 16), Art.disc(-96, -40, 7), Art.disc(70, 80, 12)],
        // It runs down the wall.
        [
            Art.soft([(-70, -56), (-20, -90), (44, -84), (78, -40), (56, -4), (50, 62), (36, 66), (30, 6), (10, 10), (4, 100), (-14, 100), (-16, 8), (-34, 6), (-40, 40), (-54, 40), (-58, -2), (-84, -22)]),
            Art.disc(88, -84, 9),
        ],
        [Art.soft([(-100, 24), (-52, -20), (-26, -58), (6, -30), (52, -44), (36, -8), (98, -22), (52, 16), (22, 50), (-10, 26), (-54, 44), (-46, 22)]), Art.disc(70, 34, 10), Art.disc(46, 62, 7), Art.disc(-66, -52, 8)],
    ]

    /// Along the text, about three times as wide as high.
    static let inkStrokes: [[Art.Contour]] = [
        [Art.soft([(-100, 14), (-60, -26), (20, -34), (92, -22), (74, -8), (100, 0), (66, 10), (84, 22), (0, 32), (-70, 32)])],
        [Art.soft([(-100, -6), (-70, -32), (0, -22), (98, -34), (80, -14), (96, -4), (40, 14), (-10, 34), (-76, 26)]), Art.soft([(-20, 36), (60, 20), (94, 16), (70, 30), (10, 42)])],
        [Art.soft([(-96, 24), (-88, -16), (-20, -36), (60, -26), (100, -34), (90, -8), (72, 24), (20, 20), (-30, 36)]), Art.disc(94, 18, 6)],
    ]

    // MARK: Crystals

    static let shards: [[Art.Contour]] = [
        [Art.poly([(-8, -100), (28, -56), (34, 28), (4, 100), (-30, 36), (-34, -44)])],
        [
            Art.poly([(0, -100), (22, -62), (20, 60), (0, 84), (-20, 60), (-22, -62)]), Art.poly([(58, -52), (72, -24), (44, 62), (22, 74), (22, 40), (36, -28)]),
            Art.poly([(-62, -34), (-40, -14), (-22, 44), (-24, 74), (-46, 62), (-74, -8)]),
        ],
        [Art.poly([(0, -100), (56, -28), (0, 100), (-56, -28)])],
        [Art.poly([(-34, -100), (-2, -40), (-10, 48), (-44, 84), (-62, -10)]), Art.poly([(40, -58), (62, 10), (30, 100), (10, 22)])],
    ]

    static let snowflakes: [[Art.Contour]] = [
        stride(from: 0.0, to: 180, by: 60).map { Art.spoke($0, -100, 100, 5) } + stride(from: 0.0, to: 360, by: 60).flatMap { [Art.barb($0, 48, 84, 38), Art.barb($0, 48, 84, -38)] },
        stride(from: 0.0, to: 180, by: 60).map { Art.spoke($0, -100, 100, 6) } + [Art.poly((0..<6).map { Art.point(46, Double($0) * 60) }), Art.poly((0..<6).map { Art.point(24, Double($0) * 60) }, isHole: true)],
        [Art.star(6, 100, 30)] + stride(from: 30.0, to: 390, by: 60).map { Art.star(4, 16, 7, at: 74, $0) },
    ]

    // MARK: Mist

    static let puffs: [[Art.Contour]] = [
        [Art.disc(-34, 14, 46), Art.disc(24, -16, 54), Art.disc(58, 28, 34), Art.disc(-4, 38, 40), Art.disc(-72, 30, 26)],
        [Art.disc(-52, 12, 40), Art.disc(2, -8, 56), Art.disc(54, 16, 38), Art.disc(10, 26, 40)],
        [Art.soft([(-100, 20), (-70, -26), (-20, -20), (4, -58), (52, -44), (60, -6), (100, 4), (84, 36), (24, 30), (-10, 50), (-52, 34)])],
        [Art.disc(0, 26, 50), Art.disc(-40, -14, 40), Art.disc(36, -28, 46), Art.disc(-4, -52, 32)],
    ]

    // MARK: Light and steel

    static let glints: [[Art.Contour]] = [
        [Art.glint(100, 100, 14)],
        [Art.glint(100, 46, 11)],
        [Art.glint(100, 100, 10), Art.star(4, 44, 13, turn: 45)],
        [Art.glint(82, 82, 13, x: -14, y: 12), Art.glint(30, 30, 6, x: 68, y: -66)],
    ]

    /// 200 long and about 6 high, to be made as thick as a cut.
    static let blades: [[Art.Contour]] = [
        [Art.poly([(-100, 0), (0, -3), (100, 0), (0, 3)])],
        [Art.poly([(-100, 0), (56, -3), (100, 0), (56, 3)])],
        [Art.poly([(-100, 1), (-10, -3), (100, -1), (14, 2)]), Art.poly([(-52, 3), (20, 2), (64, 3)])],
    ]

    // MARK: 19r Where a guide lands

    /// Waves of pressure: each has a broken edge of its own.
    static let rings: [[Art.Contour]] = [
        Art.ring(100, 9),
        [10.0, 130, 250].map { Art.band(100, 86, $0, $0 + 96) } + [70.0, 190, 310].map { Art.band(76, 70, $0, $0 + 64) },
        Art.ring(82, 8) + stride(from: 0.0, to: 360, by: 45).map { Art.wedge(100, 86, 5, $0) },
        [20.0, 200].map { Art.band(100, 88, $0, $0 + 140) } + Art.ring(66, 5),
    ]

    static let blossoms: [[Art.Contour]] = [
        Art.blossom(0, 0, 100, 0) + [Art.disc(0, 0, 15, isHole: true)],
        // A daisy
        (0..<6).map { Art.oval(Art.point(58, Double($0) * 60).x, Art.point(58, Double($0) * 60).y, 21, 42, Double($0) * 60) } + [Art.disc(0, 0, 22)],
        // Round petals, as of a plum
        (0..<5).map { Art.disc(Art.point(54, Double($0) * 72).x, Art.point(54, Double($0) * 72).y, 42) } + [Art.star(5, 30, 11, isHole: true)],
        // A lily with six tips
        (0..<3).map { Art.glint(100, 26, 20, turn: Double($0) * 60) },
    ]

    static let feathers: [[Art.Contour]] = [
        [Art.poly([
            (2, -100), (22, -78), (33, -44), (35, -14), (19, -6), (34, 2), (29, 26), (15, 31), (23, 42), (5, 62), (3, 100), (-3, 100), (-4, 62), (-21, 46), (-31, 16), (-17, 8), (-33, -2), (-32, -36), (-20, -72),
        ])],
        // One with a gap between its barbs
        [Art.poly([(6, -100), (34, -62), (38, -18), (14, -10), (34, 2), (22, 44), (3, 62), (2, 100), (-3, 100), (-3, 60), (-24, 36), (-30, -10), (-24, -58)])],
        [Art.soft([(30, -100), (44, -46), (24, 14), (-6, 54), (-20, 58), (-30, 40), (-22, -8), (0, -58)]), Art.poly([(-18, 46), (-12, 50), (-34, 100), (-38, 97)])],
        // One with an eye
        [
            Art.soft([(0, -100), (30, -78), (40, -36), (27, 6), (5, 36), (-5, 36), (-27, 6), (-40, -36), (-30, -78)]), Art.disc(0, -44, 15, isHole: true),
            Art.poly([(-3, 26), (3, 26), (5, 100), (0, 100)]),
        ],
    ]

    static let leaves: [[Art.Contour]] = [
        [Art.soft([(0, -100), (44, -46), (46, 12), (0, 68), (-46, 12), (-44, -46)]), Art.poly([(-3, 52), (3, 52), (4, 100), (-2, 100)])],
        // Maple
        [Art.poly([
            (0, -100), (18, -58), (42, -72), (38, -30), (86, -44), (72, -8), (92, 8), (48, 34), (54, 54), (6, 44), (5, 100), (-5, 100), (-6, 44), (-54, 54), (-48, 34), (-92, 8), (-72, -8), (-86, -44), (-38, -30),
            (-42, -72), (-18, -58),
        ])],
        [Art.soft([(30, -100), (40, -30), (14, 44), (-22, 92), (-34, 88), (-38, 20), (-14, -50)])],
        // Ginkgo
        [Art.soft([(-88, -40), (-46, -78), (-6, -72), (0, -34), (6, -72), (46, -78), (88, -40), (50, 6), (8, 34), (-8, 34), (-50, 6)]), Art.poly([(-4, 22), (4, 22), (8, 96), (2, 98)])],
    ]

    static let bubbles: [[Art.Contour]] = [
        Art.ring(100, 11) + [Art.oval(-44, -44, 18, 10, 45)],
        Art.ring(100, 8) + [Art.band(78, 66, 200, 262), Art.disc(48, 48, 8)],
        Art.ring(78, 9) + [Art.oval(-32, -32, 13, 8, 45), Art.disc(82, -64, 24), Art.disc(82, -64, 17, isHole: true)],
        Art.ring(100, 14) + [Art.band(74, 58, 300, 330), Art.band(74, 58, 338, 348)],
    ]

    static let confetti: [[Art.Contour]] = [
        [Art.poly([(-44, -92), (44, -100), (44, 92), (-44, 100)])],
        // Streamers
        [Art.soft([(-30, -100), (34, -66), (-22, -18), (36, 32), (-18, 100), (-34, 92), (4, 36), (-46, -14), (4, -64), (-44, -92)])],
        [Art.poly([(0, -92), (88, 70), (4, 54), (-92, 66)])],
        [Art.disc(0, 0, 100)],
        [Art.poly([(-96, -30), (-40, -52), (10, -18), (60, -40), (98, -14), (60, 24), (8, 38), (-42, 10), (-84, 34)])],
    ]

    static let paws: [[Art.Contour]] = [
        Art.paw(0),
        Art.paw(8),
        [Art.oval(0, 34, 50, 40, 0), Art.oval(-62, -12, 18, 24, -24), Art.oval(-22, -50, 18, 27, -8), Art.oval(22, -50, 18, 27, 8), Art.oval(62, -12, 18, 24, 24)],
    ]

    /// Circles with signs that belong to no story but the one of the song.
    static let sigils: [[Art.Contour]] = [
        Art.ring(100, 6) + Art.frame(3, 90, 80) + Art.frame(3, 90, 80, turn: 60),
        Art.ring(100, 5) + Art.ring(84, 4) + Art.frame(4, 78, 70) + [Art.star(4, 40, 12)],
        Art.ring(100, 7) + stride(from: 0.0, to: 360, by: 60).map { Art.star(4, 16, 6, at: 78, $0) } + Art.frame(6, 56, 49),
        [0.0, 90, 180, 270].map { Art.band(100, 92, $0 + 8, $0 + 82) } + Art.ring(74, 5) + [Art.star(8, 58, 28)] + [Art.star(8, 40, 18, isHole: true)],
    ]

    static let wisps: [[Art.Contour]] = [
        [Art.soft([(8, -100), (32, -52), (10, -20), (52, 16), (44, 70), (0, 96), (-44, 70), (-48, 18), (-14, -18), (-22, -54)])],
        [Art.soft([(-30, -100), (22, -66), (4, -28), (50, 6), (54, 58), (14, 94), (-34, 84), (-50, 36), (-20, 2), (-30, -40), (-4, -72)])],
        [Art.soft([(34, -96), (24, -48), (44, -4), (42, 56), (4, 92), (-40, 72), (-46, 24), (-18, -16), (-12, -64)]), Art.disc(-44, -46, 9)],
        [Art.soft([(0, -88), (26, -34), (46, 20), (34, 72), (0, 90), (-34, 72), (-46, 20), (-22, -26)]), Art.disc(0, 34, 17, isHole: true)],
    ]
}

// MARK: - More of what drawings are made of

extension KaraokeIconArt {
    /// A closed curve that is pulled by these points without going through them.
    static func soft(_ points: [(Double, Double)], isHole: Bool = false) -> Contour {
        // As a polygon first, so it runs the same way as all the others.
        let shape = poly(points.map { CGPoint(x: $0.0, y: $0.1) }, isHole: isHole), corners = [shape.start] + shape.steps.flatMap(\.points), last = corners.count - 1
        func middle(_ one: CGPoint, _ other: CGPoint) -> CGPoint { CGPoint(x: (one.x + other.x) / 2, y: (one.y + other.y) / 2) }
        return Contour(start: middle(corners[last], corners[0]), steps: corners.indices.map { place in
            let from = middle(corners[place == 0 ? last : place - 1], corners[place]), to = middle(corners[place], corners[place == last ? 0 : place + 1]), pull = corners[place]
            // 0.8 instead of the 2/3 of a square curve, so tips stay tips. // grid: ok a share of a curve
            func toward(_ end: CGPoint) -> CGPoint { CGPoint(x: end.x + (pull.x - end.x) * 0.8, y: end.y + (pull.y - end.y) * 0.8) }
            return .curve(toward(from), toward(to), to)
        })
    }

    static func turned(_ points: [(Double, Double)], _ degrees: Double, x: Double = 0, y: Double = 0) -> Contour {
        let turn = degrees * .pi / 180
        return poly(points.map { CGPoint(x: x + $0.0 * cos(turn) - $0.1 * sin(turn), y: y + $0.0 * sin(turn) + $0.1 * cos(turn)) })
    }

    /// Points at these distances from the middle, one after the other around it.
    static func spikes(_ radii: [Double], isHole: Bool = false, round: Bool = false) -> Contour {
        let points = radii.enumerated().map { point($0.element, Double($0.offset) * 360 / Double(radii.count)) }
        return round ? soft(points.map { ($0.x, $0.y) }, isHole: isHole) : poly(points, isHole: isHole)
    }

    static func star(_ points: Int, _ outer: Double, _ inner: Double, isHole: Bool) -> Contour {
        poly((0..<(2 * points)).map { point($0.isMultiple(of: 2) ? outer : inner, Double($0) * 180 / Double(points)) }, isHole: isHole)
    }

    /// A petal that points down, with a notch at its wide end.
    static func petal(_ half: Double, notch: Double, length: Double = 100, turn degrees: Double = 0, x: Double = 0, y: Double = 0) -> Contour {
        let turn = degrees * .pi / 180
        func at(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: x + px * cos(turn) - py * sin(turn), y: y + px * sin(turn) + py * cos(turn)) }
        return Contour(start: at(0, -length + notch), steps: [
            .line(at(0.42 * half, -length)), .curve(at(1.5 * half, -0.62 * length), at(1.2 * half, 0.4 * length), at(0, length)),
            .curve(at(-1.2 * half, 0.4 * length), at(-1.5 * half, -0.62 * length), at(-0.42 * half, -length)),
        ])
    }

    static func heart(_ x: Double, _ y: Double, _ size: Double, dip: Double, wide: Double = 1) -> Contour {
        func at(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: x + px * size / 100 * wide, y: y + py * size / 100) }
        return Contour(start: at(0, -90 + dip), steps: [
            .curve(at(14, -100), at(100, -108), at(98, -30)), .curve(at(96, 22), at(38, 54), at(0, 94)), .curve(at(-38, 54), at(-96, 22), at(-98, -30)),
            .curve(at(-100, -108), at(-14, -100), at(0, -90 + dip)),
        ])
    }

    /// A drop with its tip on top.
    static func tear(_ x: Double, _ y: Double, _ high: Double, _ half: Double) -> Contour {
        func at(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: x + px * half, y: y + py * high) }
        return Contour(start: at(0, -1), steps: [
            .curve(at(0.24, -0.42), at(1, 0), at(1, 0.42)), .curve(at(1, 0.82), at(0.55, 1), at(0, 1)), .curve(at(-0.55, 1), at(-1, 0.82), at(-1, 0.42)), .curve(at(-1, 0), at(-0.24, -0.42), at(0, -1)),
        ])
    }

    /// Four tips with hollow sides between them.
    static func glint(_ high: Double, _ wide: Double, _ waist: Double, x: Double = 0, y: Double = 0, turn degrees: Double = 0) -> Contour {
        let (cosine, sine) = (cos(degrees * .pi / 180), sin(degrees * .pi / 180))
        func at(_ px: Double, _ py: Double) -> CGPoint { degrees == 0 ? CGPoint(x: x + px, y: y + py) : CGPoint(x: x + px * cosine - py * sine, y: y + px * sine + py * cosine) }
        return Contour(start: at(0, -high), steps: [
            .curve(at(waist * 0.4, -waist), at(waist, -waist * 0.4), at(wide, 0)), .curve(at(waist, waist * 0.4), at(waist * 0.4, waist), at(0, high)),
            .curve(at(-waist * 0.4, waist), at(-waist, waist * 0.4), at(-wide, 0)), .curve(at(-waist, -waist * 0.4), at(-waist * 0.4, -waist), at(0, -high)),
        ])
    }

    /// A line through the middle, from one distance to another.
    static func spoke(_ degrees: Double, _ from: Double, _ to: Double, _ half: Double) -> Contour {
        let (one, other) = (point(from, degrees), point(to, degrees))
        return poly(barCorners(one, other, half))
    }

    /// A short line that leaves such a spoke to its side.
    static func barb(_ degrees: Double, _ from: Double, _ to: Double, _ lean: Double) -> Contour { poly(barCorners(point(from, degrees), point(to, degrees + lean * 0.7), 4.5)) } // grid: ok half of a line in units of a drawing

    private static func barCorners(_ one: CGPoint, _ other: CGPoint, _ half: Double) -> [CGPoint] {
        let length = hypot(other.x - one.x, other.y - one.y), side = CGPoint(x: -(other.y - one.y) / length * half, y: (other.x - one.x) / length * half)
        return [CGPoint(x: one.x + side.x, y: one.y + side.y), CGPoint(x: other.x + side.x, y: other.y + side.y), CGPoint(x: other.x - side.x, y: other.y - side.y), CGPoint(x: one.x - side.x, y: one.y - side.y)]
    }
}
