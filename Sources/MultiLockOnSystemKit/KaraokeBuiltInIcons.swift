import CoreGraphics
import Foundation

// MARK: - 19l The icons of the app

private typealias Art = KaraokeIconArt

extension CompositeVectorIcon {
    /// Original drawings in several colors for guides, particles and the shapes behind syllables, CC0. None of them is the sign of a
    /// series, a game or a brand. A layer without a color follows the one of the line, so a penlight has the color of its singer.
    public static let builtIn: [CompositeVectorIcon] = [
        captureCapsule, amberOrb, reticle, starWand, magicCircle, catPaw, penlight, spiritWisp, talisman, paperPlane, manaCrystal, thunderBolt, spinningSeal,
        guildCrest, firework, crown, crossSlash, mechaWings, pixelHeart, sakuraCluster, elementalCrest, beamHilt, crescentHalo,
    ]

    /// Frames and bursts for the shapes behind syllables, which would be hard to read on a guide. Original as well, CC0.
    public static let settings: [CompositeVectorIcon] = [
        hudBrackets, hazardFrame, statusWindow, lightPillar, speedlines, halftoneDots, horizonGrid, bloodMoon, inkSplash, kintsugi, woodblockSeal,
    ]

    // MARK: Drawings

    static let captureCapsule = Art.icon("Capture Capsule Orb", [
        Art.layer("#16303A", [Art.capsule(0, -100, 100, 64)]),
        Art.layer("#F4EEDD", [Art.capsule(0, -91, 91, 55)]),
        Art.layer("#1FB5A8", [Art.dome(-91, 0, 55)]),
        Art.layer("#16303A", [Art.poly([(-60, -13), (60, -13), (60, 13), (-60, 13)])]),
        Art.layer("#9FF2E6", [Art.oval(-24, -58, 8, 21, 24)], opacity: 0.85),
        Art.layer("#FFC640", [Art.star(6, 27, 23.4)]),
    ], turn: 24)

    static let amberOrb = Art.icon("4-Star Amber Orb", [
        Art.layer("#7A3200", [Art.disc(0, 0, 100)]),
        Art.layer("#E87400", [Art.disc(0, 0, 91)]),
        Art.layer("#FFA62B", [Art.disc(-7, -9, 77)]),
        Art.layer("#FFF6D8", [Art.star(4, 27, 9, x: 0, y: -40), Art.star(4, 27, 9, x: 40), Art.star(4, 27, 9, x: 0, y: 40), Art.star(4, 27, 9, x: -40)]),
        Art.layer("#FFFFFF", [Art.oval(-46, -56, 20, 9, -45)], opacity: 0.7),
    ])

    static let reticle = Art.icon("Multi-Lock-On Reticle", [
        Art.layer("#40E0FF", [45.0, 135, 225, 315].map { Art.band(100, 84, $0 - 32, $0 + 32) }),
        Art.layer("#C6F7FF", Art.ring(54, 5) + [0.0, 90, 180, 270].map { Art.wedge(98, 66, 9, $0) }),
        Art.layer("#FF3030", [45.0, 135, 225, 315].map { Art.band(74, 64, $0 - 12, $0 + 12) } + [Art.disc(0, 0, 17)]),
    ])

    static let starWand = Art.icon("Prism Star Wand", [
        Art.layer("#B8860B", [Art.bar(-84, 84, 20, -20, 10)]),
        Art.layer("#FFD75E", [Art.bar(-81, 81, 20, -20, 5)]),
        Art.layer("#FF66AA", [Art.oval(-36, -10, 34, 14, 30), Art.oval(10, 36, 34, 14, 60), Art.disc(-9, 9, 15)]),
        Art.layer("#C98A00", [Art.star(5, 62, 28, x: 34, y: -36, turn: 12)]),
        Art.layer("#FFE54A", [Art.star(5, 52, 24, x: 34, y: -36, turn: 12)]),
        Art.layer("#FFFFFF", [Art.star(5, 24, 11, x: 34, y: -36, turn: 12)]),
    ])

    static let magicCircle = Art.icon("Arcane Magic Circle", [
        Art.layer("#46B8FF", Art.ring(100, 6) + Art.ring(58, 4)),
        Art.layer("#80E8FF", Art.frame(3, 90, 80) + Art.frame(3, 90, 80, turn: 180)),
        Art.layer("#FFFFFF", (0..<6).map { Art.star(4, 9, 4, at: 74, Double($0) * 60 + 30) } + [Art.star(8, 26, 11)]),
    ])

    static let catPaw = Art.icon("Cat Paw Stamp", [
        Art.layer("#8A5A44", Art.paw(14)),
        Art.layer("#FFF3E0", Art.paw(9)),
        Art.layer("#FFA9B8", Art.paw(0)),
    ])

    static let penlight = Art.icon("Concert Penlight", [
        Art.layer("", [Art.capsule(4, -100, 30, 27)], opacity: 0.4),
        Art.layer("", [Art.capsule(4, -88, 24, 17)]),
        Art.layer("#FFFFFF", [Art.capsule(4, -74, 6, 6)], opacity: 0.85),
        Art.layer("#3A3F4B", [Art.poly([(-16, 24), (24, 24), (20, 100), (-12, 100)])]),
        Art.layer("#F5F5F5", [Art.poly([(-18, 20), (26, 20), (24, 38), (-16, 38)]), Art.poly([(-3, 52), (11, 52), (11, 64), (-3, 64)])]),
    ], turn: 20)

    static let spiritWisp = Art.icon("Spirit Wisp", [
        Art.layer("#4FC8FF", [Art.flame(100, 60)], opacity: 0.55),
        Art.layer("#A8F0FF", [Art.flame(74, 44, y: 16)], opacity: 0.85),
        Art.layer("#FFFFFF", [Art.flame(44, 26, y: 34)]),
    ])

    static let talisman = Art.icon("Paper Talisman", [
        Art.layer("#A81C2B", [Art.poly([(-46, -100), (46, -100), (46, 100), (-46, 100)])]),
        Art.layer("#F8EFD8", [Art.poly([(-38, -92), (38, -92), (38, 92), (-38, 92)])]),
        Art.layer("#A81C2B", Art.frame(4, 30, 21, y: -56) + [Art.disc(0, -56, 7), Art.poly([(-24, 72), (24, 72), (24, 80), (-24, 80)])]),
        Art.layer("#2B2324", [
            Art.poly([(-4, -26), (5, -28), (4, 60), (-5, 60)]), Art.poly([(-26, -14), (27, -19), (25, -9), (-25, -5)]), Art.poly([(-22, 12), (24, 8), (22, 17), (-21, 21)]),
            Art.poly([(-8, 24), (-24, 50), (-28, 45), (-14, 22)]), Art.poly([(8, 24), (24, 50), (28, 45), (14, 22)]),
        ]),
    ], turn: 8)

    static let paperPlane = Art.icon("Paper Plane", [
        Art.layer("#33506E", [Art.poly([(100, -78), (-100, -4), (-40, 24), (-30, 82), (-4, 44), (44, 68)])]),
        Art.layer("#8FBEE3", [Art.poly([(86, -66), (-32, 24), (-25, 66), (-8, 34)])]),
        Art.layer("#FFFFFF", [Art.poly([(84, -68), (-82, -5), (-36, 17)]), Art.poly([(90, -62), (-6, 32), (40, 56)])]),
        Art.layer("#CFE4F5", [Art.poly([(84, -68), (-36, 17), (-52, 9)])]),
    ])

    static let manaCrystal = Art.icon("Floating Mana Crystal", [
        Art.layer("#102F7A", [Art.poly([(0, -100), (46, -34), (38, 34), (0, 100), (-38, 34), (-46, -34)])]),
        Art.layer("#4DEBFF", [Art.poly([(-3, -88), (-3, 84), (-32, 31), (-39, -32)])]),
        Art.layer("#1F5FFF", [Art.poly([(3, -88), (39, -32), (32, 31), (3, 84)])]),
        Art.layer("#C9FBFF", [Art.poly([(-3, -88), (-3, -28), (-39, -32)]), Art.poly([(-70, -58), (-60, -38), (-70, -18), (-80, -38)])]),
        Art.layer("#7FB0FF", [Art.poly([(3, -88), (39, -32), (3, -28)]), Art.poly([(68, 22), (78, 44), (68, 66), (58, 44)])]),
    ])

    static let thunderBolt = Art.icon("Thunder Bolt Emblem", [
        Art.layer("#3A2500", [Art.poly([(34, -100), (-58, 18), (-10, 18), (-36, 100), (62, -26), (12, -26), (50, -100)])]),
        Art.layer("#FFD91A", [Art.poly([(31, -89), (-41, 9), (4, 9), (-13, 66), (44, -17), (-3, -17), (35, -89)])]),
        Art.layer("#FFFBE0", [Art.poly([(24, -78), (-22, -13), (-10, -13)])]),
    ])

    static let spinningSeal = Art.icon("3-Petal Spinning Seal", [
        Art.layer("#F2C14E", [Art.disc(0, 0, 100)]),
        Art.layer("#262A6B", [Art.disc(0, 0, 90)]),
        Art.layer("#F2C14E", (0..<3).map { Art.comma(Double($0) * 120) }),
        Art.layer("#FFF3CF", [Art.disc(0, 0, 9)]),
    ])

    static let guildCrest = Art.icon("Guild Crest Shield", [
        Art.layer("#4A5563", [Art.shield(100)]),
        Art.layer("#D3DCE6", [Art.shield(90)]),
        Art.layer("#2B57C4", [Art.shield(72)]),
        Art.layer("#4C7DF0", [Art.poly([(-49, -58), (0, -58), (0, 74), (-24, 52), (-46, 16)])]),
        Art.layer("#FFCF3F", [Art.star(5, 40, 17, y: -4)]),
    ])

    static let firework = Art.icon("Summer Firework Burst", [
        Art.layer("#FF5FA2", (0..<8).map { Art.drop(Double($0) * 45, 38, 100, 11) }),
        Art.layer("#FFD24A", (0..<8).map { Art.drop(Double($0) * 45 + 22.5, 28, 74, 9) }),
        Art.layer("#FFFFFF", [Art.star(8, 24, 10)]),
    ])

    static let crown = Art.icon("Crown Jewel", [
        Art.layer("#7A4A00", [Art.poly([(-100, -52), (-50, -6), (0, -78), (50, -6), (100, -52), (84, 74), (-84, 74)]), Art.disc(0, -78, 14), Art.disc(-92, -52, 12), Art.disc(92, -52, 12)]),
        Art.layer("#FFC83A", [Art.poly([(-84, -28), (-47, 10), (0, -56), (47, 10), (84, -28), (75, 34), (-75, 34)]), Art.disc(0, -78, 8), Art.disc(-92, -52, 6), Art.disc(92, -52, 6)]),
        Art.layer("#E59A1A", [Art.poly([(-74, 42), (74, 42), (72, 65), (-72, 65)])]),
        Art.layer("#E0264B", [Art.star(4, 17, 12, y: 6), Art.disc(-44, 53, 7), Art.disc(44, 53, 7)]),
        Art.layer("#2E6BFF", [Art.disc(0, 53, 8), Art.star(4, 10, 7, x: -52, y: 22), Art.star(4, 10, 7, x: 52, y: 22)]),
    ])

    static let crossSlash = Art.icon("Katana Cross-Slash", [
        Art.layer("#4FD8FF", [Art.streak(45, 100, 15)], opacity: 0.6),
        Art.layer("#FF3B5C", [Art.streak(-45, 100, 15)], opacity: 0.6),
        Art.layer("#FFFFFF", [Art.streak(45, 94, 6), Art.streak(-45, 94, 6)]),
    ])

    static let mechaWings = Art.icon("Mecha Wing Emblem", [
        Art.layer("#10286E", Art.both([(8, 34), (100, -52), (92, -14), (74, -2), (78, 14), (52, 24), (50, 40), (16, 62)])),
        Art.layer("#2F66F2", Art.both([(12, 32), (88, -38), (82, -18), (18, 42)]) + Art.both([(18, 50), (68, 6), (68, 10), (46, 20), (22, 54)])),
        Art.layer("#FFFFFF", Art.both([(6, 22), (74, -46), (62, -20), (8, 34)]) + Art.both([(16, 45), (66, -2), (56, 13), (18, 50)])),
        Art.layer("#FFC93C", [Art.poly([(0, -8), (13, 28), (0, 72), (-13, 28)])]),
    ])

    static let pixelHeart = Art.icon("Pixel Heart", fits: false, [
        Art.layer("#1B1B24", Art.pixels(["..###...###..", ".#####.#####.", "#############", "#############", "#############", ".###########.", "..#########..", "...#######...", "....#####....", ".....###.....", "......#......"])),
        Art.layer("#F0304A", Art.pixels([".............", "..###...###..", ".#####.#####.", ".###########.", ".###########.", "..#########..", "...#######...", "....#####....", ".....###.....", "......#......", "............."])),
        Art.layer("#FFFFFF", Art.pixels([".............", ".............", "..##.........", "..#..........", ".............", ".............", ".............", ".............", ".............", ".............", "............."])),
    ])

    static let sakuraCluster = Art.icon("Sakura Cluster", [
        Art.layer("#C2527F", Art.blossom(-18, 14, 82, 0) + Art.blossom(66, -58, 42, 36)),
        Art.layer("#FFB9D6", Art.blossom(-18, 14, 74, 0) + Art.blossom(66, -58, 35, 36)),
        Art.layer("#FF7FAE", [Art.star(5, 34, 9, x: -18, y: 14), Art.star(5, 16, 4, x: 66, y: -58, turn: 36)]),
        Art.layer("#FFD24A", [Art.disc(-18, 14, 9), Art.disc(66, -58, 5)]),
    ])

    static let elementalCrest = Art.icon("Elemental Crest", [
        Art.layer("#23262F", [Art.disc(0, 0, 100)]),
        Art.layer("#FF5A3C", [Art.slice(88, 272, 358)]),
        Art.layer("#3FA9FF", [Art.slice(88, 2, 88)]),
        Art.layer("#4CD07D", [Art.slice(88, 92, 178)]),
        Art.layer("#F2B84B", [Art.slice(88, 182, 268)]),
        Art.layer("#23262F", [Art.star(4, 44, 31)]),
        Art.layer("#FFFFFF", [Art.star(4, 34, 12)]),
    ])

    static let beamHilt = Art.icon("Beam Hilt", [
        Art.layer("", [Art.capsule(0, -100, 32, 16)], opacity: 0.45),
        Art.layer("", [Art.capsule(0, -94, 32, 10)], opacity: 0.9),
        Art.layer("#FFFFFF", [Art.capsule(0, -88, 32, 5)]),
        Art.layer("#2C3140", [Art.poly([(-17, 26), (17, 26), (13, 100), (-13, 100)])]),
        Art.layer("#B9C3D2", [Art.poly([(-20, 24), (20, 24), (16, 40), (-16, 40)]), Art.poly([(-10, 50), (10, 50), (9, 58), (-9, 58)]), Art.poly([(-9, 66), (9, 66), (8, 74), (-8, 74)])]),
        Art.layer("#FF4A4A", [Art.disc(0, 86, 5)]),
    ], turn: 40)

    static let crescentHalo = Art.icon("Crescent Halo", [
        Art.layer("#1C2350", [Art.disc(0, 0, 96)], opacity: 0.55),
        Art.layer("#FFE9A8", Art.ring(100, 5)),
        Art.layer("#FFD75E", [Art.crescent(80)]),
        Art.layer("#FFFFFF", [Art.star(4, 22, 7, x: 34, y: -24), Art.star(4, 13, 4, x: 56, y: 22), Art.star(4, 9, 3, x: 14, y: 14)]),
    ])

    // MARK: Behind a syllable

    static let hudBrackets = Art.icon("HUD Brackets", [
        Art.layer("#0E3A4A", [Art.poly([(-88, -52), (88, -52), (88, 52), (-88, 52)])], opacity: 0.4),
        Art.layer("#40E0FF", Art.corners(100, 62, 36, 9)),
        Art.layer("#C6F7FF", [Art.poly([(-58, -62), (-14, -62), (-18, -55), (-58, -55)]), Art.poly([(18, 55), (58, 55), (58, 62), (14, 62)]), Art.poly([(-100, -8), (-92, 0), (-100, 8)]), Art.poly([(100, -8), (92, 0), (100, 8)])]),
    ])

    static let hazardFrame = Art.icon("Hazard Frame", [
        Art.layer("#1A1A1A", [Art.poly([(-100, -66), (100, -66), (100, -42), (-100, -42)]), Art.poly([(-100, 42), (100, 42), (100, 66), (-100, 66)])]),
        Art.layer("#FFC81E", [-54.0, 54].flatMap { y in (0..<6).map { number in
            let x = -88 + 32 * Double(number)
            return Art.poly([(x - 2, y + 9), (x + 10, y - 9), (x + 26, y - 9), (x + 14, y + 9)].map { (min(97, $0.0), $0.1) })
        } }),
        Art.layer("#FF3B30", [-1.0, 1].flatMap { side in [Art.poly([(side * 100, -30), (side * 82, 0), (side * 100, 30)])] }),
    ])

    static let statusWindow = Art.icon("Status Window", [
        Art.layer("#0B2A66", [Art.poly([(-100, -58), (100, -58), (100, 58), (-100, 58)])], opacity: 0.7),
        Art.layer("#7FD4FF", [Art.poly([(-100, -58), (100, -58), (100, -53), (-100, -53)]), Art.poly([(-100, 53), (100, 53), (100, 58), (-100, 58)]), Art.poly([(-100, -58), (-95, -58), (-95, 58), (-100, 58)]), Art.poly([(95, -58), (100, -58), (100, 58), (95, 58)])]),
        Art.layer("#E8F7FF", [-1.0, 1].flatMap { x in [-1.0, 1].map { y in Art.star(4, 14, 8, x: x * 95, y: y * 53) } } + [Art.poly([(-34, -64), (34, -64), (26, -48), (-26, -48)])]),
    ])

    static let lightPillar = Art.icon("Light Pillar", [
        Art.layer("#6FC8FF", [Art.poly([(-30, -100), (30, -100), (46, 84), (-46, 84)]), Art.oval(0, 84, 70, 16, 0)], opacity: 0.35),
        Art.layer("#BFE9FF", [Art.poly([(-17, -100), (17, -100), (26, 84), (-26, 84)]), Art.oval(0, 84, 44, 10, 0)], opacity: 0.55),
        Art.layer("#FFFFFF", [Art.poly([(-6, -100), (6, -100), (9, 86), (-9, 86)])], opacity: 0.8),
    ])

    static let speedlines = Art.icon("Speedlines", [
        Art.layer("#101014", (0..<18).map { Art.wedge(100, [44.0, 58, 50][$0 % 3], 7, Double($0) * 20) }),
        Art.layer("#FFFFFF", (0..<18).map { Art.wedge(100, [52.0, 46, 62][$0 % 3], 5, Double($0) * 20 + 10) }),
    ])

    static let halftoneDots = Art.icon("Halftone Dots", [
        Art.layer("#FFE23C", [Art.star(12, 92, 74)]),
        Art.layer("#FF4F6D", (-2...2).flatMap { row in (-2...2).compactMap { column in
            let (x, y) = (Double(column) * 30, Double(row) * 30), far = hypot(x, y)
            return far > 68 ? nil : Art.star(3, 14.5 - far * 0.13, 14.5 - far * 0.13, x: x, y: y)
        } }),
    ])

    static let horizonGrid = Art.icon("Horizon Grid", [
        Art.layer("#FF4FA8", [Art.slice(62, 270, 450, y: 6)]),
        Art.layer("#FFB13C", [Art.slice(62, 300, 420, y: 6, isFlat: true)]),
        Art.layer("#2A1048", [-10.0, 0, 7].map { y in Art.poly([(-62, y - 5), (62, y - 5), (62, y - 2), (-62, y - 2)]) } + [Art.poly([(-100, 6), (100, 6), (100, 62), (-100, 62)])]),
        Art.layer("#5CF2FF", [6.0, 14, 27, 44, 59].map { y in Art.poly([(-100, y), (100, y), (100, y + 3), (-100, y + 3)]) }
            + (-3...3).map { line in Art.bar(Double(line) * 14, 8, Double(line) * 32, 60, 1.6) }),
    ])

    static let bloodMoon = Art.icon("Blood Moon", [
        Art.layer("#FF5A3C", [Art.disc(0, 0, 100)], opacity: 0.35),
        Art.layer("#B0142A", [Art.disc(0, 0, 84)]),
        Art.layer("#E8402E", [Art.crescent(84)]),
        Art.layer("#7A0A1E", [Art.oval(-6, -30, 15, 11, 0), Art.oval(20, 24, 19, 13, 20), Art.disc(34, -34, 8)], opacity: 0.6),
    ])

    static let inkSplash = Art.icon("Ink Splash", [
        Art.layer("#16161C", [Art.blob([62, 50, 74, 48, 58, 78, 52, 60, 46, 70, 54, 66])] + [(78.0, -44.0, 9.0), (-80, -30, 7), (-66, 60, 10), (52, 74, 7), (92, 22, 5), (-22, -90, 6)].map { Art.disc($0.0, $0.1, $0.2) }),
        Art.layer("#3A3A48", [Art.oval(-18, -20, 26, 11, -30)], opacity: 0.8),
    ])

    static let kintsugi = Art.icon("Kintsugi Cracks", [
        Art.layer("#8A5A00", Art.cracks(6)),
        Art.layer("#FFD24A", Art.cracks(3.4)),
        Art.layer("#FFF6C8", [Art.star(4, 13, 5, x: -8, y: -4), Art.star(4, 8, 3, x: 46, y: 26)]),
    ])

    static let woodblockSeal = Art.icon("Woodblock Seal", [
        Art.layer("#B3261E", [Art.poly([(-88, -100), (90, -96), (100, -84), (96, 92), (84, 100), (-92, 96), (-100, 86), (-97, -90)])]),
        Art.layer("#F6E7C8", Art.frame(4, 118, 108, turn: 45)),
        // Two hills and a sun over a wave.
        Art.layer("#F6E7C8", [Art.poly([(-62, 24), (-22, -34), (4, 4), (22, -18), (62, 24)]), Art.disc(34, -40, 15), Art.poly([(-62, 36), (62, 36), (62, 44), (-62, 44)]), Art.poly([(-62, 52), (62, 52), (62, 58), (-62, 58)])]),
    ])
}

// MARK: - What they are made of

/// Contours for the icons above, in units of an icon. Angles are degrees from the top, clockwise. All contours run the same way, so two
/// of one layer never cut a hole into each other, and holes run the other way.
/// 19q: the bounce guides and the shapes that take turns are made of them too.
enum KaraokeIconArt {
    typealias Contour = VectorOutline.Contour
    typealias Draft = (hex: String, contours: [Contour], opacity: Double, part: String?)

    static func layer(_ hex: String, _ contours: [Contour], opacity: Double = 1) -> Draft { (hex, contours, opacity, nil) }

    /// Puts a drawing into the middle of the box and makes it as large as the box.
    /// - Parameter fits: False for squares that have to stay whole numbers.
    static func icon(_ name: String, fits: Bool = true, _ layers: [Draft], turn: Double = 0) -> CompositeVectorIcon {
        let angle = turn * .pi / 180
        let turned = layers.map { layer in
            VectorOutline(contours: layer.contours).map { CGPoint(x: $0.x * cos(angle) - $0.y * sin(angle), y: $0.x * sin(angle) + $0.y * cos(angle)) }
        }
        let box = turned.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }, scale = fits ? Double(CompositeVectorIcon.side) / max(box.width, box.height) : 1
        let drawn = zip(turned, layers).compactMap { outline, layer in
            CompositeVectorIcon.Layer(outline.map { CGPoint(x: ($0.x - box.midX) * scale, y: ($0.y - box.midY) * scale) }, colorHex: layer.hex, opacity: layer.opacity, partLabel: layer.part)
        }
        guard let icon = CompositeVectorIcon(name: name, layers: drawn) else { preconditionFailure("The icon \(name) has no layers.") }
        return icon
    }

    static func point(_ radius: Double, _ degrees: Double, _ x: Double = 0, _ y: Double = 0) -> CGPoint {
        CGPoint(x: x + radius * sin(degrees * .pi / 180), y: y - radius * cos(degrees * .pi / 180))
    }

    static func poly(_ points: [(Double, Double)]) -> Contour { poly(points.map { CGPoint(x: $0.0, y: $0.1) }) }

    static func poly(_ points: [CGPoint], isHole: Bool = false) -> Contour {
        let area = points.indices.reduce(0.0) { $0 + points[$1].x * points[($1 + 1) % points.count].y - points[($1 + 1) % points.count].x * points[$1].y }
        let ordered = (area > 0) == isHole ? points.reversed() : points
        return Contour(start: ordered[0], steps: ordered.dropFirst().map { .line($0) })
    }

    /// The same shape on both sides of the middle.
    static func both(_ points: [(Double, Double)]) -> [Contour] { [poly(points), poly(points.map { (-$0.0, $0.1) })] }

    static func disc(_ x: Double, _ y: Double, _ radius: Double, isHole: Bool = false) -> Contour { oval(x, y, radius, radius, 0, isHole: isHole) }

    static func oval(_ x: Double, _ y: Double, _ wide: Double, _ high: Double, _ degrees: Double, isHole: Bool = false) -> Contour {
        // Four curves come closer to a circle than anyone can see.
        let k = 0.5523, angle = degrees * .pi / 180, way = isHole ? -1.0 : 1
        func at(_ a: Double, _ b: Double) -> CGPoint {
            let (px, py) = (a * wide, b * high * way)
            return CGPoint(x: x + px * cos(angle) - py * sin(angle), y: y + px * sin(angle) + py * cos(angle))
        }
        return Contour(start: at(0, -1), steps: [
            .curve(at(k, -1), at(1, -k), at(1, 0)), .curve(at(1, k), at(k, 1), at(0, 1)), .curve(at(-k, 1), at(-1, k), at(-1, 0)), .curve(at(-1, -k), at(-k, -1), at(0, -1)),
        ])
    }

    static func ring(_ radius: Double, _ width: Double) -> [Contour] { [disc(0, 0, radius), disc(0, 0, radius - width, isHole: true)] }

    /// The edges of a shape with equal sides.
    static func frame(_ corners: Int, _ outer: Double, _ inner: Double, y: Double = 0, turn: Double = 0) -> [Contour] {
        func points(_ radius: Double) -> [CGPoint] { (0..<corners).map { point(radius, Double($0) * 360 / Double(corners) + turn, 0, y) } }
        return [poly(points(outer)), poly(points(inner), isHole: true)]
    }

    static func star(_ points: Int, _ outer: Double, _ inner: Double, x: Double = 0, y: Double = 0, turn: Double = 0) -> Contour {
        poly((0..<(2 * points)).map { point($0.isMultiple(of: 2) ? outer : inner, Double($0) * 180 / Double(points) + turn, x, y) })
    }

    static func star(_ points: Int, _ outer: Double, _ inner: Double, at radius: Double, _ degrees: Double) -> Contour {
        let place = point(radius, degrees)
        return star(points, outer, inner, x: place.x, y: place.y, turn: degrees)
    }

    /// Points along a circle, close enough to look round.
    private static func arc(_ radius: Double, _ from: Double, _ to: Double, _ x: Double = 0, _ y: Double = 0) -> [CGPoint] {
        let steps = max(2, Int(abs(to - from) / 11.5))
        return (0...steps).map { point(radius, from + (to - from) * Double($0) / Double(steps), x, y) }
    }

    /// A piece of a cake, or of a circle that is cut straight.
    static func slice(_ radius: Double, _ from: Double, _ to: Double, x: Double = 0, y: Double = 0, isFlat: Bool = false) -> Contour {
        let middle = point(3, (from + to) / 2, x, y)
        return poly(arc(radius, from, to, x, y) + (isFlat || to - from >= 170 ? [] : [middle]))
    }

    /// A piece of a ring.
    static func band(_ outer: Double, _ inner: Double, _ from: Double, _ to: Double) -> Contour { poly(arc(outer, from, to) + arc(inner, to, from)) }

    /// A triangle that points to the middle.
    static func wedge(_ outer: Double, _ inner: Double, _ half: Double, _ degrees: Double) -> Contour {
        let base = point(outer, degrees), side = CGPoint(x: half * cos(degrees * .pi / 180), y: half * sin(degrees * .pi / 180))
        return poly([CGPoint(x: base.x - side.x, y: base.y - side.y), CGPoint(x: base.x + side.x, y: base.y + side.y), point(inner, degrees)])
    }

    /// A handle from one point to another, with a width.
    static func bar(_ x: Double, _ y: Double, _ toX: Double, _ toY: Double, _ half: Double) -> Contour {
        let length = hypot(toX - x, toY - y), side = CGPoint(x: -(toY - y) / length * half, y: (toX - x) / length * half)
        return poly([(x + side.x, y + side.y), (toX + side.x, toY + side.y), (toX - side.x, toY - side.y), (x - side.x, y - side.y)])
    }

    /// A tube with round ends, from top to bottom.
    static func capsule(_ x: Double, _ top: Double, _ bottom: Double, _ half: Double) -> Contour {
        let k = 0.5523 * half, high = top + half, low = bottom - half
        func at(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: x + px, y: py) }
        return Contour(start: at(-half, high), steps: [
            .curve(at(-half, high - k), at(-k, top), at(0, top)), .curve(at(k, top), at(half, high - k), at(half, high)), .line(at(half, low)),
            .curve(at(half, low + k), at(k, bottom), at(0, bottom)), .curve(at(-k, bottom), at(-half, low + k), at(-half, low)),
        ])
    }

    /// The upper half of such a tube, cut straight at the bottom.
    static func dome(_ top: Double, _ bottom: Double, _ half: Double) -> Contour {
        let k = 0.5523 * half, high = top + half
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        return Contour(start: at(-half, high), steps: [.curve(at(-half, high - k), at(-k, top), at(0, top)), .curve(at(k, top), at(half, high - k), at(half, high)), .line(at(half, bottom)), .line(at(-half, bottom))])
    }

    /// Thin at both ends, through the middle.
    static func streak(_ degrees: Double, _ length: Double, _ half: Double) -> Contour {
        let (one, other) = (point(length, degrees), point(length, degrees + 180)), (left, right) = (point(half, degrees - 90), point(half, degrees + 90))
        return Contour(start: one, steps: [.curve(right, right, other), .curve(left, left, one)])
    }

    /// A drop that flies away from the middle, with its round end outside.
    static func drop(_ degrees: Double, _ from: Double, _ to: Double, _ half: Double) -> Contour {
        let turn = degrees * .pi / 180, wide = to - half * 1.4
        func at(_ away: Double, _ side: Double) -> CGPoint { CGPoint(x: away * sin(turn) + side * cos(turn), y: -away * cos(turn) + side * sin(turn)) }
        return Contour(start: at(from, 0), steps: [.curve(at(from + 8, -1), at(wide - half, -half), at(wide, -half)), .curve(at(to + 2, -half), at(to + 2, half), at(wide, half)), .curve(at(wide - half, half), at(from + 8, 1), at(from, 0))])
    }

    /// A flame that leans a little, around the point 0, y.
    static func flame(_ high: Double, _ half: Double, y: Double = 0) -> Contour {
        func at(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: px * half, y: y + py * high) }
        return Contour(start: at(0.35, -1), steps: [
            .curve(at(0.2, -0.45), at(1, -0.2), at(1, 0.38)), .curve(at(1, 0.8), at(0.55, 1), at(0, 1)), .curve(at(-0.55, 1), at(-1, 0.8), at(-1, 0.38)),
            .curve(at(-1, -0.1), at(-0.3, -0.3), at(0.35, -1)),
        ])
    }

    /// A comma of the old pattern with three of them: a round head and a tail that follows the circle.
    static func comma(_ degrees: Double) -> Contour {
        let turn = degrees * .pi / 180
        func at(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: px * cos(turn) - py * sin(turn), y: px * sin(turn) + py * cos(turn)) }
        return Contour(start: at(0, -20), steps: [
            .curve(at(-16, -20), at(-26, -32), at(-26, -46)), .curve(at(-26, -64), at(-10, -76), at(8, -74)), .curve(at(40, -70), at(68, -44), at(72, -4)),
            .curve(at(56, -28), at(40, -36), at(26, -40)), .curve(at(22, -26), at(14, -20), at(0, -20)),
        ])
    }

    static func shield(_ size: Double) -> Contour {
        func at(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: px * size / 100, y: py * size / 100) }
        return Contour(start: at(0, -100), steps: [
            .curve(at(26, -84), at(56, -78), at(84, -78)), .curve(at(88, -10), at(72, 62), at(0, 100)), .curve(at(-72, 62), at(-88, -10), at(-84, -78)),
            .curve(at(-56, -78), at(-26, -84), at(0, -100)),
        ])
    }

    /// The pads of a paw, each a little larger for the edge around them.
    static func paw(_ edge: Double) -> [Contour] {
        func at(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: px * (1 + edge / 48), y: 38 + (py - 38) * (1 + edge / 40)) }
        return [
            Contour(start: at(0, 0), steps: [
                .curve(at(24, 0), at(52, 34), at(50, 58)), .curve(at(48, 82), at(22, 74), at(0, 74)), .curve(at(-22, 74), at(-48, 82), at(-50, 58)), .curve(at(-52, 34), at(-24, 0), at(0, 0)),
            ]),
            oval(-70, -4, 17 + edge, 23 + edge, -24), oval(-27, -44, 18 + edge, 26 + edge, -8), oval(27, -44, 18 + edge, 26 + edge, 8), oval(70, -4, 17 + edge, 23 + edge, 24),
        ]
    }

    /// Five petals with a notch each.
    static func blossom(_ x: Double, _ y: Double, _ radius: Double, _ degrees: Double) -> [Contour] {
        (0..<5).map { number in
            let turn = (degrees + Double(number) * 72) * .pi / 180
            func at(_ px: Double, _ py: Double) -> CGPoint {
                let (dx, dy) = (px * radius, py * radius)
                return CGPoint(x: x + dx * cos(turn) - dy * sin(turn), y: y + dx * sin(turn) + dy * cos(turn))
            }
            return Contour(start: at(0, 0.04), steps: [
                .curve(at(-0.42, -0.24), at(-0.5, -0.72), at(-0.16, -1)), .line(at(0, -0.84)), .line(at(0.16, -1)), .curve(at(0.5, -0.72), at(0.42, -0.24), at(0, 0.04)),
            ])
        }
    }

    /// A moon that is open to the right.
    static func crescent(_ radius: Double) -> Contour {
        let hole = radius * 0.8, shift = radius * 0.42
        // Where both circles meet.
        let x = (radius * radius - hole * hole + shift * shift) / (2 * shift), y = (radius * radius - x * x).squareRoot()
        let outer = 90 + atan2(y, x) * 180 / .pi, inner = 90 + atan2(y, x - shift) * 180 / .pi
        return poly(arc(radius, outer, 540 - outer) + arc(hole, 540 - inner, inner, shift))
    }

    /// The four corners of a frame.
    static func corners(_ wide: Double, _ high: Double, _ length: Double, _ width: Double) -> [Contour] {
        [-1.0, 1].flatMap { x in [-1.0, 1].map { y in
            poly([(x * wide, y * high), (x * (wide - length), y * high), (x * (wide - length), y * (high - width)), (x * (wide - width), y * (high - width)), (x * (wide - width), y * (high - length)), (x * wide, y * (high - length))])
        } }
    }

    /// A soft shape through points that are more or less far from the middle.
    static func blob(_ radii: [Double]) -> Contour {
        let points = radii.enumerated().map { point($0.element, Double($0.offset) * 360 / Double(radii.count)) }
        func middle(_ one: CGPoint, _ other: CGPoint) -> CGPoint { CGPoint(x: (one.x + other.x) / 2, y: (one.y + other.y) / 2) }
        let last = points.count - 1
        return Contour(start: middle(points[last], points[0]), steps: points.indices.map { number in
            let end = middle(points[number], points[number == last ? 0 : number + 1])
            return .curve(points[number], points[number], end)
        })
    }

    /// Lines that branch like the cracks of a bowl.
    static func cracks(_ half: Double) -> [Contour] {
        let lines: [[(Double, Double)]] = [
            [(-100, -46), (-58, -30), (-36, -44), (-8, -4), (20, 4), (46, 26), (70, 20), (100, 44)], [(-8, -4), (-22, 28), (-8, 52), (-24, 92)], [(20, 4), (32, -30), (22, -58), (44, -96)], [(46, 26), (54, 58), (48, 88)],
        ]
        return lines.flatMap { line in zip(line, line.dropFirst()).map { bar($0.0, $0.1, $1.0, $1.1, half) } }
    }

    /// `#` for a square of 14 by 14, in rows that are joined where they are the same.
    static func pixels(_ rows: [String]) -> [Contour] {
        let cell = 14, left = -(rows.map(\.count).max() ?? 0) * cell / 2, top = -rows.count * cell / 2
        return KaraokePixelRuns.rectangles(rows.map { row in row.map { $0 == "#" } }).map { run in
            poly([
                CGPoint(x: left + run.x * cell, y: top + run.y * cell), CGPoint(x: left + (run.x + run.width) * cell, y: top + run.y * cell),
                CGPoint(x: left + (run.x + run.width) * cell, y: top + (run.y + run.height) * cell), CGPoint(x: left + run.x * cell, y: top + (run.y + run.height) * cell),
            ])
        }
    }
}
