import CoreGraphics
import Foundation

// MARK: - 19q Guides for the genres of anime

private typealias Art = KaraokeIconArt

/// 31 more icons that hop from syllable to syllable. Original drawings, CC0: each is about a kind of thing, in colors of its own, and
/// never the sign or the colors of a series, a game or a brand. Every layer has the name of its part, so people can color it.
public enum KaraokeGuideTheme: String, CaseIterable, Sendable {
    case mechaSciFi, captureCapsules, battleShonen, magicalFantasy, supernaturalRetro

    public var title: String {
        switch self {
        case .mechaSciFi: "Mecha & Sci-Fi"
        case .captureCapsules: "Monster Tamer & Capture Capsules"
        case .battleShonen: "Classic & Battle Shonen"
        case .magicalFantasy: "Card Duel, Fantasy & Magical Girl"
        case .supernaturalRetro: "Supernatural, Slice of Life & Retro"
        }
    }

    public var icons: [CompositeVectorIcon] {
        switch self {
        case .mechaSciFi: Guides.mechaSciFi
        case .captureCapsules: Guides.captureCapsules
        case .battleShonen: Guides.battleShonen
        case .magicalFantasy: Guides.magicalFantasy
        case .supernaturalRetro: Guides.supernaturalRetro
        }
    }
}

extension CompositeVectorIcon {
    /// All of them, by theme.
    public static let bounceGuides: [CompositeVectorIcon] = KaraokeGuideTheme.allCases.flatMap(\.icons)
}

private enum Guides {
    // The large areas come first: a long line has no room for the last layers of an icon.

    // MARK: Machines

    static let mechaSciFi = [vFinCrest, buddyBot, monoEye, solarCone]

    private static let vFinCrest = {
        let fins = Art.both([(8, 36), (20, -8), (98, -94), (72, -30), (32, 26), (10, 54)]), inner = Art.both([(6, 16), (18, -30), (56, -92), (44, -28), (22, 18)])
        let crest = Art.poly([(-25, -34), (0, -80), (25, -34), (20, 36), (0, 88), (-20, 36)])
        return Art.icon("V-Fin Crown Crest", [
            Art.part("Outline", "#141C2E", Art.edge(fins + inner + [crest], 7)), Art.part("Fins", "#2BB3C0", fins), Art.part("Inner Fins", "#9CE8E4", inner), Art.part("Crest", "#E9EDF5", [crest]),
            Art.part("Crest Shade", "#A9B5CB", [Art.poly([(0, -80), (25, -34), (20, 36), (0, 88)])]), Art.part("Gem", "#FFA23A", [Art.poly([(0, -22), (14, 2), (0, 28), (-14, 2)])]),
        ])
    }()

    private static let buddyBot = {
        let head = Art.slab(0, 18, 72, 62, 30), ears = [Art.slab(-80, 18, 11, 26, 9), Art.slab(80, 18, 11, 26, 9)], wire = Art.bar(0, -40, 0, -76, 4), light = Art.disc(0, -84, 12)
        return Art.icon("Buddy Bot", [
            Art.part("Outline", "#20283A", Art.edge([head, wire, light] + ears, 7)), Art.part("Shell", "#8FD3B6", [head, wire]), Art.part("Ears", "#F08A5D", ears),
            Art.part("Screen", "#1D2B3A", [Art.slab(0, 14, 54, 36, 20)]),
            Art.part("Face", "#8CF5FF", [Art.oval(-24, 6, 9, 13, 0), Art.oval(24, 6, 9, 13, 0), Art.soft([(-20, 28), (0, 42), (20, 28), (0, 34)])]), Art.part("Antenna Light", "#FFD166", [light]),
        ])
    }()

    private static let monoEye = {
        let helmet = Art.soft([(-92, 6), (-88, -66), (-34, -98), (34, -98), (88, -66), (92, 6), (78, 62), (34, 92), (-34, 92), (-78, 62)]), fin = Art.poly([(-10, -76), (0, -116), (10, -76)])
        return Art.icon("Mono-Eye Visor", [
            Art.part("Outline", "#161A26", Art.edge([helmet, fin], 7)), Art.part("Helmet", "#6E7FA8", [helmet, fin]), Art.part("Visor", "#0E1220", [Art.slab(0, -8, 79, 20, 17)]),
            Art.part("Eye", "#FFB020", [Art.disc(22, -8, 15)]), Art.part("Vents", "#39456A", Art.mirrored([Art.slab(34, 34, 20, 4, 4), Art.slab(32, 48, 17, 4, 4), Art.slab(30, 62, 14, 4, 4)])),
            Art.part("Helmet Shine", "#A9B9E0", [Art.oval(-40, -58, 24, 9, -30)]), Art.part("Eye Shine", "#FFF2C8", [Art.disc(27, -13, 5)]),
        ])
    }()

    private static let solarCone = {
        let cone = Art.poly([(-15, -96), (15, -96), (56, 32), (-56, 32)]), collars = [Art.slab(0, -46, 36, 9, 8), Art.slab(0, -8, 50, 9, 8), Art.slab(0, 32, 68, 12, 10)]
        return Art.icon("Solar Drive Cone", [
            Art.part("Exhaust", "#BFF4FF", [Art.poly([(-52, 48), (-26, 48), (-46, 88)]), Art.poly([(-20, 48), (20, 48), (0, 108)]), Art.poly([(26, 48), (52, 48), (46, 88)])]),
            Art.part("Outline", "#1A2233", Art.edge([cone] + collars, 7)), Art.part("Cone", "#C9722E", [cone]), Art.part("Collars", "#F0D9B8", collars),
            Art.part("Core", "#6FE4FF", [Art.poly([(-6, -84), (6, -84), (9, -60), (-9, -60)]), Art.poly([(-10, -34), (10, -34), (13, -20), (-13, -20)]), Art.poly([(-15, 4), (15, 4), (18, 17), (-18, 17)])]),
            Art.part("Shine", "#FFFFFF", [Art.poly([(-14, -88), (-9, -88), (-36, 14), (-44, 14)])], opacity: 0.45),
        ])
    }()

    // MARK: Capsules and crests

    static let captureCapsules = [twoTone, striped, dualBump, tailBolt, pocketCrest]

    private static let twoTone = Art.icon("Two-Tone Capture Capsule", [
        Art.part("Outline", "#1C2233", [Art.disc(0, 0, 100)]), Art.part("Bottom Shell", "#EFE6D2", [Art.disc(0, 0, 91)]), Art.part("Top Dome", "#F0852D", [Art.slice(91, -90, 90, isFlat: true)]),
        Art.part("Band", "#2B3550", [Art.poly([(-91, -9), (91, -9), (91, 9), (-91, 9)]), Art.poly((0..<6).map { Art.point(34, Double($0) * 60) })]),
        Art.part("Button", "#36C9BE", [Art.poly((0..<6).map { Art.point(22, Double($0) * 60) })]), Art.part("Dome Shine", "#FFD2A6", [Art.oval(-42, -52, 24, 10, -42)]),
    ])

    private static let striped = {
        let stripes = Art.both([(16, -89), (42, -80), (74, -12), (46, -12)])
        return Art.icon("High-Tier Striped Capsule", [
            Art.part("Outline", "#1B2A2E", [Art.disc(0, 0, 100)]), Art.part("Bottom Shell", "#ECE8F4", [Art.disc(0, 0, 91)]), Art.part("Top Dome", "#23795F", [Art.slice(91, -90, 90, isFlat: true)]),
            Art.part("Stripes", "#F5D76E", stripes), Art.part("Band", "#1B2A2E", [Art.poly([(-91, -9), (91, -9), (91, 9), (-91, 9)]), Art.disc(0, 0, 32)]),
            Art.part("Button", "#FF9E7A", [Art.poly((0..<3).map { Art.point(24, Double($0) * 120, 0, 3) })]), Art.part("Dome Shine", "#C9F2E2", [Art.oval(-2, -62, 13, 7, 0)]),
        ])
    }()

    private static let dualBump = {
        let bumps = [Art.disc(-52, -66, 25), Art.disc(52, -66, 25)]
        return Art.icon("Master-Tier Dual-Bump Capsule", [
            Art.part("Outline", "#101828", [Art.disc(0, 0, 100)] + Art.edge(bumps, 8)), Art.part("Bottom Shell", "#DCE6EE", [Art.disc(0, 0, 91)]), Art.part("Bumps", "#E6B64C", bumps),
            Art.part("Top Dome", "#23456F", [Art.soft([(-92, -6), (-86, -46), (-40, -92), (40, -92), (86, -46), (92, -6), (60, -8), (-60, -8)])]),
            Art.part("Band", "#101828", [Art.poly([(-91, -9), (91, -9), (91, 9), (-91, 9)]), Art.poly([(0, -38), (38, 0), (0, 38), (-38, 0)])]), Art.part("Button", "#7CE7FF", [Art.poly([(0, -24), (24, 0), (0, 24), (-24, 0)])]),
            Art.part("Crown Mark", "#E6B64C", [Art.poly([(-20, -46), (-24, -70), (-11, -58), (0, -76), (11, -58), (24, -70), (20, -46)])]),
        ])
    }()

    private static let tailBolt = {
        let tail = Art.poly([(-48, 100), (-22, 100), (-10, 56), (28, 60), (22, 10), (68, 14), (94, -100), (-30, -66), (-8, -30), (-54, -24), (-30, 22), (-72, 26)])
        return Art.icon("Lightning Tail Bolt", [
            Art.part("Outline", "#16203C", Art.edge([tail], 8)), Art.part("Tail", "#49D8F0", [tail]), Art.part("Tail Base", "#3458B0", [Art.poly([(-48, 100), (-22, 100), (-10, 56), (28, 60), (26, 44), (-66, 44)])]),
            Art.part("Shine", "#E4FCFF", [Art.poly([(82, -84), (-10, -60), (-2, -48), (76, -66)])]),
        ])
    }()

    private static let pocketCrest = {
        let wings = Art.mirrored([Art.soft([(40, 20), (62, -40), (108, -66), (98, -26), (104, -14), (88, 6), (90, 22), (62, 34)])]), crest = Art.shield(74), inner = Art.shield(54)
        return Art.icon("Pocket Crest Core", [
            Art.part("Outline", "#221A36", Art.edge(wings + [crest], 7)), Art.part("Wings", "#EDE7F8", wings), Art.part("Crest", "#3E7BD6", [crest]), Art.part("Inner Crest", "#F6D36B", [inner]),
            Art.part("Core", "#F2608A", [Art.disc(0, -6, 24)]), Art.part("Core Shine", "#FFE3EA", [Art.oval(-8, -14, 8, 5, -35)]),
        ])
    }()

    // MARK: Heroes

    static let battleShonen = [strawHat, amberSphere, nimbus, commaEye, shuriken, kunai, haori, flameGuard, sovereignKey]

    private static let strawHat = {
        let brim = Art.oval(0, 42, 100, 30, 0), crown = Art.soft([(-60, 44), (-58, -26), (-44, -66), (0, -74), (44, -66), (58, -26), (60, 44), (0, 52)])
        let weave: [Art.Contour] = Art.mirrored([Art.bar(25, -46, 34, 2, 2), Art.bar(9, -46, 12, 2, 2), Art.bar(76, 38, 83, 56, 2), Art.bar(48, 38, 53, 56, 2)]) + [Art.bar(-42, -26, 42, -26, 2)]
        return Art.icon("Woven Straw Hat", [
            Art.part("Outline", "#4A3214", Art.edge([brim, crown], 7)), Art.part("Brim", "#E8BE62", [brim]), Art.part("Crown", "#F5D58A", [crown]),
            Art.part("Band", "#2F7FA8", [Art.soft([(-60, 6), (0, 18), (60, 6), (62, 34), (0, 46), (-62, 34)])]), Art.part("Weave", "#C4923A", weave),
        ])
    }()

    private static let amberSphere = Art.icon("4-Star Amber Sphere", [
        Art.part("Outline", "#5B3206", [Art.disc(0, 0, 100)]), Art.part("Glass", "#DE9318", [Art.disc(0, 0, 91)]), Art.part("Glow", "#FFC857", [Art.disc(8, 12, 68)]),
        Art.part("Stars", "#27316B", [Art.star(4, 24, 9, x: -26, y: -20), Art.star(4, 24, 9, x: 30, y: -30), Art.star(4, 24, 9, x: 40, y: 30), Art.star(4, 24, 9, x: -18, y: 42)]),
        Art.part("Shine", "#FFFDF0", [Art.oval(-48, -54, 22, 10, -42), Art.disc(-68, -24, 5)]),
    ])

    private static let nimbus = {
        let puffs = [Art.disc(-38, 4, 36), Art.disc(8, -20, 46), Art.disc(56, 4, 34), Art.disc(12, 22, 38), Art.soft([(-24, 40), (-70, 42), (-109, 27), (-109, 18), (-84, 14), (-66, -8), (-30, 0)])]
        return Art.icon("Nimbus Cloud", [
            Art.part("Outline", "#6A4A78", Art.edge(puffs, 7)), Art.part("Cloud", "#FFE9DC", puffs), Art.part("Shade", "#F5B8B5", [Art.soft([(-92, 24), (-44, 22), (0, 38), (40, 28), (84, 10), (72, 34), (36, 52), (12, 60), (-20, 50), (-50, 36), (-76, 36)])]),
            Art.part("Swirl", "#D98FA8", [Art.spiral(12, -18, 4, 27, turns: 1.4, half: 3.6), Art.spiral(-38, 6, 3, 18, turns: 1.2, half: 3.2)]),
        ])
    }()

    private static let commaEye = Art.icon("Three-Comma Eye Emblem", [
        Art.part("Outline", "#120F26", [Art.disc(0, 0, 100)]), Art.part("Iris", "#5C46C9", [Art.disc(0, 0, 91)]), Art.part("Commas", "#FFD98A", [Art.comma(0), Art.comma(120), Art.comma(240)]),
        Art.part("Pupil", "#120F26", [Art.disc(0, 0, 16)]), Art.part("Ring", "#9C8BFF", Art.ring(86, 5)), Art.part("Shine", "#FFFFFF", [Art.oval(-46, -58, 18, 8, -40)], opacity: 0.8),
    ])

    private static let shuriken = {
        let turns = [0.0, 90, 180, 270], blades = turns.map { Art.turned([(-24, -16), (-30, -50), (12, -100), (26, -46), (18, -16)], $0) }, hub = Art.disc(0, 0, 30)
        return Art.icon("Spinning 4-Blade Shuriken", [
            Art.part("Outline", "#171C28", Art.edge(blades + [hub], 7)), Art.part("Blades", "#7E8CA6", blades + [hub]), Art.part("Blade Edges", "#D3DCEB", turns.map { Art.turned([(12, -100), (26, -46), (18, -20), (4, -28)], $0) }),
            Art.part("Hub", "#F0A73A", [Art.disc(0, 0, 19)]), Art.part("Hub Hole", "#171C28", [Art.disc(0, 0, 9)]), Art.part("Spin Lines", "#BFE9FF", turns.map { Art.arcBand(0, 0, 90, 84, $0 + 34, $0 + 68) }),
        ])
    }()

    private static let kunai = {
        let blade = Art.poly([(0, 100), (-31, 18), (-11, -6), (11, -6), (31, 18)]), grip = Art.slab(0, -28, 9, 28, 4), ring = [Art.disc(0, -76, 23), Art.disc(0, -76, 12, isHole: true)]
        let ribbon = Art.soft([(8, -58), (34, -74), (56, -52), (88, -64), (70, -40), (86, -24), (54, -30), (34, -48), (10, -44)])
        return Art.icon("Ringed Kunai", [
            Art.part("Outline", "#151A26", Art.edge([blade, grip, ribbon] + ring, 6)), Art.part("Blade", "#8592AB", [blade]), Art.part("Ribbon", "#E0603C", [ribbon]), Art.part("Ring", "#B4BFD2", ring), Art.part("Grip", "#6A5748", [grip]),
            Art.part("Blade Shine", "#DCE4F0", [Art.poly([(0, 100), (0, -6), (11, -6), (31, 18)])]), Art.part("Grip Wrap", "#E6D3AE", [-46.0, -30, -14].map { Art.bar(-8, $0 + 5, 8, $0 - 5, 3) }),
        ])
    }()

    private static let haori = {
        let coat = Art.poly([(-28, -84), (-88, -56), (-100, 26), (-62, 30), (-56, 4), (-56, 90), (56, 90), (56, 4), (62, 30), (100, 26), (88, -56), (28, -84), (0, -64)])
        // Every second square of five by five, and two on each sleeve.
        let side = 22.4 // grid: ok squares in units of a drawing
        let squares = stride(from: 0, to: 25, by: 2).map { number -> Art.Contour in
            let x = -56 + side * Double(number % 5), y = -22 + side * Double(number / 5)
            return Art.poly([(x, y), (x + side, y), (x + side, y + side), (x, y + side)])
        }
        let checks = squares + Art.both([(64, -40), (84, -44), (88, -20), (66, -18)]) + Art.both([(68, 4), (92, 2), (95, 22), (72, 24)])
        return Art.icon("Checkered Haori Emblem", [
            Art.part("Outline", "#2A1B24", Art.edge([coat], 7)), Art.part("Cloth", "#F6E8D2", [coat]), Art.part("Checks", "#3C6E9E", checks),
            Art.part("Collar", "#B8483E", Art.both([(28, -84), (12, -78), (5, 0), (8, 90), (20, 90), (18, 0), (36, -78)]) + [Art.poly([(-20, -78), (0, -66), (20, -78), (14, -60), (0, -50), (-14, -60)])]),
            Art.part("Cord", "#F0B64A", [Art.slab(0, 12, 22, 5, 4), Art.disc(0, 12, 9)]),
        ])
    }()

    private static let flameGuard = {
        func ring(_ low: Double, _ high: Double) -> Art.Contour {
            Art.soft(stride(from: 0.0, to: 360, by: 45).flatMap { start -> [(Double, Double)] in
                let points: [CGPoint] = [Art.point(low, start), Art.point(high * 0.86, start + 13), Art.point(high * 1.14, start + 36), Art.point(low * 1.02, start + 27)]
                return points.map { (Double($0.x), Double($0.y)) }
            })
        }
        let flames = ring(66, 100)
        return Art.icon("Flame Sword Guard", [
            Art.part("Outline", "#1B1626", Art.edge([flames], 7)), Art.part("Flames", "#5E6BF2", [flames]), Art.part("Inner Flames", "#B9C4FF", [ring(54, 74)]), Art.part("Guard", "#B87A3D", [Art.disc(0, 0, 54)]),
            Art.part("Guard Rim", "#F0C68A", [Art.disc(0, 0, 54), Art.disc(0, 0, 46, isHole: true)]), Art.part("Blade Slot", "#1B1626", [Art.slab(0, 0, 9, 27, 7), Art.oval(-28, 0, 7, 13, 0), Art.oval(28, 0, 7, 13, 0)]),
        ])
    }()

    private static let sovereignKey = {
        let crown = Art.poly([(-44, -40), (-54, -90), (-24, -66), (0, -104), (24, -66), (54, -90), (44, -40)]), bow = [Art.disc(0, -12, 30), Art.disc(0, -12, 14, isHole: true)]
        let shaft = Art.slab(0, 54, 8, 48, 6), teeth = Art.poly([(6, 58), (36, 58), (36, 72), (22, 72), (22, 80), (36, 80), (36, 94), (6, 94)])
        return Art.icon("Sovereign Key Crest", [
            Art.part("Outline", "#1D2438", Art.edge([crown, shaft, teeth] + bow, 7)), Art.part("Key", "#C7D0E0", [shaft, teeth] + bow), Art.part("Crown", "#EBC15A", [crown]),
            Art.part("Jewels", "#2FCF97", [Art.disc(-52, -88, 9), Art.disc(0, -100, 10), Art.disc(52, -88, 9), Art.poly([(0, -64), (10, -53), (0, -42), (-10, -53)])]),
            Art.part("Crown Rim", "#FFF0C2", [Art.poly([(-42, -46), (-16, -46), (-16, -40), (-42, -40)]), Art.poly([(16, -46), (42, -46), (42, -40), (16, -40)])]), Art.part("Key Shine", "#FFFFFF", [Art.bar(-4, 26, -4, 92, 1.8)]), // grid: ok half of a line in units of a drawing
        ])
    }()

    // MARK: Spells and jewels

    static let magicalFantasy = [pyramid, slime, moonBrooch, teardropGem, transmutationRing]

    private static let pyramid = {
        let left = Art.poly([(0, -66), (18, 74), (-92, 74)]), right = Art.poly([(0, -66), (92, 74), (18, 74)]), loop = [Art.disc(0, -82, 19), Art.disc(0, -82, 9, isHole: true)]
        return Art.icon("Pyramid Pendant", [
            Art.part("Outline", "#20302C", Art.edge([left, right] + loop, 7)), Art.part("Left Face", "#5DBFA2", [left]), Art.part("Right Face", "#2F8A73", [right]), Art.part("Loop", "#F2D488", loop),
            Art.part("Bands", "#F2D488", [Art.poly([(-76, 50), (15, 50), (16, 59), (-82, 59)]), Art.poly([(15, 50), (76, 50), (82, 59), (16, 59)]), Art.poly([(-26, -26), (5, -26), (6, -18), (-31, -18)]), Art.poly([(5, -26), (26, -26), (31, -18), (6, -18)])]),
            Art.part("Gem", "#FF8FA8", [Art.poly([(4, -10), (22, 14), (8, 40), (-14, 14)])]), Art.part("Gem Shine", "#FFE1E8", [Art.poly([(4, -10), (6, 14), (-14, 14)])]),
        ])
    }()

    private static let slime = {
        let body = Art.soft([(-100, 62), (-104, 14), (-66, -42), (-22, -60), (-4, -100), (18, -92), (16, -62), (62, -46), (104, 10), (100, 62), (50, 76), (-50, 76)])
        return Art.icon("Translucent Bouncing Slime", [
            Art.part("Body", "#7BE0B0", [body], opacity: 0.7), Art.part("Core", "#FFE27A", [Art.star(4, 26, 12, x: 34, y: 24)], opacity: 0.85), Art.part("Outline", "#1F6B55", Art.edge([body], 5) + [Art.hole(body)]),
            Art.part("Eyes", "#123B33", [Art.oval(-34, 4, 10, 15, 0), Art.oval(10, 4, 10, 15, 0), Art.soft([(-22, 30), (-12, 40), (-2, 30), (-12, 34)])]),
            Art.part("Shine", "#FFFFFF", [Art.oval(-56, -22, 20, 8, -38), Art.disc(-31, -2, 4), Art.disc(13, -2, 4)], opacity: 0.85),
        ])
    }()

    private static let moonBrooch = {
        func wings(_ s: Double) -> [Art.Contour] {
            let points: [(Double, Double)] = [(26, 26), (30, -14), (62, -62), (108, -74), (96, -44), (106, -30), (88, -14), (94, 2), (72, 12), (74, 28), (48, 36)]
            return Art.mirrored([Art.soft(points.map { point -> (Double, Double) in (24 + (point.0 - 24) * s, 10 + (point.1 - 10) * s) })])
        }
        let moon = Art.crescentUp(0, 2, 48)
        return Art.icon("Winged Moon Brooch", [
            Art.part("Outline", "#3A2A52", Art.edge(wings(1) + [moon], 7)), Art.part("Wings", "#F4F0FF", wings(1)), Art.part("Wing Shade", "#C3B4EC", wings(0.62)), Art.part("Moon", "#FFD76A", [moon]),
            Art.part("Star Gem", "#3FB2E8", [Art.star(5, 27, 13, x: 0, y: -24)]), Art.part("Gem Shine", "#E2F6FF", [Art.star(5, 13, 6, x: 0, y: -24)]),
        ])
    }()

    private static let teardropGem = {
        let gem = Art.tear(0, 14, 74, 46), frame = Art.tear(0, 14, 88, 58), curls = Art.mirrored([Art.disc(56, 66, 17), Art.disc(56, 66, 8, isHole: true)]), loop = [Art.disc(0, -80, 14), Art.disc(0, -80, 6, isHole: true)]
        return Art.icon("Filigree Teardrop Gem", [
            Art.part("Outline", "#2E2238", Art.edge([frame] + curls + loop, 6)), Art.part("Frame", "#D9B25F", [frame] + curls + loop), Art.part("Gem", "#2FA7A0", [gem]),
            Art.part("Facets", "#8FE8DA", [Art.poly([(0, -42), (16, 14), (0, 40), (-16, 14)]), Art.poly([(22, 26), (36, 44), (12, 72), (6, 52)])]), Art.part("Filigree", "#FFF0C4", Art.mirrored([Art.arcBand(0, 30, 56, 52, 40, 110)]) + [Art.star(4, 13, 5, x: 0, y: 101)]),
            Art.part("Shine", "#FFFFFF", [Art.oval(-20, 8, 13, 5, -65)], opacity: 0.85),
        ])
    }()

    private static let transmutationRing = Art.icon("Transmutation Ring", [
        Art.part("Outer Ring", "#FF9D5C", Art.ring(100, 6) + Art.ring(84, 3)), Art.part("Geometry", "#FFC98A", Art.frame(4, 84, 78, turn: 45) + Art.frame(3, 84, 76)), Art.part("Inner Ring", "#FF9D5C", Art.ring(38, 4)),
        Art.part("Nodes", "#FFF1D2", [0.0, 120, 240].map { degrees in
            let place = Art.point(82, degrees)
            return Art.disc(place.x, place.y, 11)
        }), Art.part("Core", "#FFF1D2", [Art.star(6, 26, 12)]), Art.part("Runes", "#FF9D5C", [60.0, 180, 300].map { Art.star(4, 13, 5, at: 62, $0) }),
    ])

    // MARK: Spirits, snacks and old games

    static let supernaturalRetro = [butterfly, foxMask, sootSprite, narutomaki, onigiri, dango, pixelHeart, oneUpCap]

    private static let butterfly = {
        let wings = Art.mirrored([Art.soft([(4, 2), (12, -54), (52, -104), (110, -92), (98, -34), (54, 6)]), Art.soft([(4, 0), (52, 8), (88, 30), (76, 78), (44, 104), (34, 70), (14, 48)])])
        let light = Art.mirrored([Art.soft([(18, -14), (30, -52), (62, -80), (88, -72), (76, -36), (46, -10)]), Art.soft([(18, 14), (48, 22), (66, 40), (54, 66), (34, 50)])])
        return Art.icon("Luminous Ink Butterfly", [
            Art.part("Glow", "#4FE3FF", Art.edge(wings, 10), opacity: 0.4), Art.part("Wings", "#1A1F3D", wings), Art.part("Wing Light", "#57E0F5", light), Art.part("Body", "#0E1126", [Art.capsule(0, -46, 56, 7), Art.bar(-3, -40, -26, -80, 2), Art.bar(3, -40, 26, -80, 2)]),
            Art.part("Wing Veins", "#1A1F3D", Art.mirrored([Art.bar(20, -16, 80, -68, 2), Art.bar(24, -14, 78, -44, 2), Art.bar(20, 16, 58, 58, 2)])), Art.part("Sparks", "#E2FCFF", Art.mirrored([Art.disc(92, -80, 4), Art.disc(70, 74, 4)])),
        ])
    }()

    private static let foxMask = {
        let face = Art.poly([(-62, -34), (-80, -104), (-40, -74), (0, -64), (40, -74), (80, -104), (62, -34), (64, 4), (44, 44), (18, 72), (0, 90), (-18, 72), (-44, 44), (-64, 4)])
        return Art.icon("Porcelain Fox Mask", [
            Art.part("Outline", "#2C2230", Art.edge([face], 7)), Art.part("Mask", "#FBF6EE", [face]), Art.part("Ears", "#D9482F", Art.both([(70, -86), (46, -66), (58, -44)])), Art.part("Eyes", "#2C2230", Art.both([(16, 0), (34, -20), (54, -24), (42, -6), (26, 4)])),
            Art.part("Markings", "#D9482F", [Art.poly([(0, -56), (9, -36), (0, -12), (-9, -36)])] + Art.both([(62, 6), (36, 14), (60, 18)]) + Art.both([(54, 26), (32, 28), (48, 37)])),
            Art.part("Gold Trim", "#E8B44A", Art.both([(18, -52), (24, -34), (18, -22), (14, -36)]) + [Art.disc(0, 28, 5)]), Art.part("Nose", "#2C2230", [Art.poly([(-9, 60), (9, 60), (0, 72)])]),
        ])
    }()

    private static let sootSprite = {
        let fuzz = Art.spikes((0..<52).map { $0.isMultiple(of: 2) ? [92, 84, 96, 88, 94, 82, 98][($0 / 2) % 7] : 70 }), leaf = [Art.turned([(0, 0), (14, -16), (10, -40), (0, -52), (-10, -40), (-14, -16)], 38, x: 2, y: -74), Art.turned([(0, 0), (12, -14), (8, -34), (0, -44), (-8, -34), (-12, -14)], -42, x: -2, y: -74)]
        return Art.icon("Fuzzy Soot Sprite", [
            Art.part("Fuzz", "#33283F", [fuzz]), Art.part("Eyes", "#FFF7E6", [Art.oval(-27, -4, 20, 24, 0), Art.oval(27, -4, 20, 24, 0)]), Art.part("Pupils", "#1C1526", [Art.disc(-22, -1, 8), Art.disc(22, -1, 8)]),
            Art.part("Sprout", "#7FC46A", leaf), Art.part("Cheeks", "#E58AA0", [Art.oval(-46, 28, 10, 6, 0), Art.oval(46, 28, 10, 6, 0)]),
        ])
    }()

    private static let narutomaki = {
        let cake = Art.spikes((0..<24).map { $0.isMultiple(of: 2) ? 96 : 84 }, round: true)
        return Art.icon("Narutomaki Swirl", [
            Art.part("Outline", "#5A3B45", Art.edge([cake], 6)), Art.part("Fish Cake", "#FFF8EE", [cake]), Art.part("Swirl", "#F27A9C", [Art.spiral(0, 0, 8, 64, turns: 2.1, half: 7)]),
            Art.part("Shine", "#FFFFFF", [Art.oval(-50, -56, 14, 6, -42)], opacity: 0.8),
        ])
    }()

    private static let onigiri = {
        let rice = Art.soft([(-22, -98), (22, -98), (62, -34), (104, 40), (92, 82), (0, 86), (-92, 82), (-104, 40), (-62, -34)])
        return Art.icon("Plump Onigiri", [
            Art.part("Outline", "#3B3340", Art.edge([rice], 7)), Art.part("Rice", "#FFFDF6", [rice]), Art.part("Seaweed", "#24483C", [Art.poly([(-34, 24), (34, 24), (38, 82), (-38, 82)])]),
            Art.part("Rice Shade", "#E3DDD2", [Art.oval(-60, 40, 9, 5, 20), Art.oval(60, 44, 9, 5, -20), Art.oval(-20, -62, 9, 5, -40), Art.oval(30, -44, 9, 5, 30), Art.oval(-70, 62, 9, 5, -10)]),
            Art.part("Face", "#3B3340", [Art.oval(-20, -8, 5, 8, 0), Art.oval(20, -8, 5, 8, 0), Art.soft([(-10, 3), (0, 11), (10, 3), (0, 6)])]), Art.part("Cheeks", "#F6A9A0", [Art.oval(-36, 5, 8, 5, 0), Art.oval(36, 5, 8, 5, 0)]),
        ])
    }()

    private static let dango = {
        let balls = [Art.disc(0, -66, 32), Art.disc(0, -4, 32), Art.disc(0, 58, 32)], stick = Art.slab(0, 76, 5, 36, 4)
        return Art.icon("Tri-Color Dango", [
            Art.part("Outline", "#4A3440", Art.edge(balls + [stick], 6)), Art.part("Stick", "#C79A5B", [stick]), Art.part("Top Dumpling", "#F7A6B8", [balls[0]]), Art.part("Middle Dumpling", "#FFF6E8", [balls[1]]),
            Art.part("Bottom Dumpling", "#9CCB86", [balls[2]]), Art.part("Shine", "#FFFFFF", [-78.0, -16, 46].map { Art.oval(-11, $0, 9, 5, -35) }, opacity: 0.85),
        ], turn: 24)
    }()

    private static let pixelHeart = Art.icon("Retro Pixel Heart", fits: false, [
        Art.part("Outline", "#2B1B3D", Art.pixels(["..###...###..", ".#####.#####.", "#############", "#############", "#############", "#############", ".###########.", "..#########..", "...#######...", "....#####....", ".....###.....", "......#......"])),
        Art.part("Heart", "#F2557F", Art.pixels([".............", "..###...###..", ".#####.#####.", ".###########.", ".###########.", ".###########.", "..#########..", "...#######...", "....#####....", ".....###.....", "......#......", "............."])),
        Art.part("Shade", "#B8336A", Art.pixels([".............", ".............", "...........#.", "...........#.", "...........#.", "..........##.", ".........##..", "........##...", ".......##....", "......##.....", "......#......", "............."])),
        Art.part("Shine", "#FFE3EC", Art.pixels([".............", "..##.........", ".##..........", ".#...........", ".............", ".............", ".............", ".............", ".............", ".............", ".............", "............."])),
    ])

    private static let oneUpCap = Art.icon("Retro 1-Up Cap", fits: false, [
        Art.part("Outline", "#1F1A38", Art.pixels(["....######....", "..##########..", ".############.", ".############.", "##############", "##############", "##############", "##############", ".############.", "..##########..", "..##########..", "..##########..", "...########..."])),
        Art.part("Cap", "#5B5BD6", Art.pixels(["..............", "....######....", "..##########..", "..##########..", ".############.", ".############.", ".############.", ".###......###.", "..............", "..............", "..............", "..............", ".............."])),
        Art.part("Spots", "#FFE08A", Art.pixels(["..............", "......##......", "..##.####.##..", "..##.####.##..", ".###..##..###.", ".##........##.", "..............", "..............", "..............", "..............", "..............", "..............", ".............."])),
        Art.part("Stem", "#FBEBD3", Art.pixels(["..............", "..............", "..............", "..............", "..............", "..............", "..............", "....######....", "...########...", "...########...", "...########...", "....######....", ".............."])),
        Art.part("Stem Shade", "#D9B99B", Art.pixels(["..............", "..............", "..............", "..............", "..............", "..............", "..............", "..............", "..........#...", "..........#...", ".........##...", "....######....", ".............."])),
    ])
}

// MARK: - More of what icons are made of

extension KaraokeIconArt {
    /// A layer with the name of its part.
    static func part(_ name: String, _ hex: String, _ contours: [Contour], opacity: Double = 1) -> Draft { (hex, contours, opacity, name) }

    /// The same shapes, larger by a distance to all sides, for an outline that lies below them. Holes get smaller.
    static func edge(_ contours: [Contour], _ width: Double) -> [Contour] {
        contours.map { contour in
            // The points that pull a curve move with it.
            var points = [contour.start] + contour.steps.flatMap(\.points)
            let old = points, count = points.count
            func neighbor(_ place: Int, _ step: Int) -> CGPoint {
                for away in 1..<max(2, count) {
                    let other = old[(place + step * away + count * 2) % count]
                    if hypot(other.x - old[place].x, other.y - old[place].y) > 0.01 { return other }
                }
                return old[place]
            }
            for place in points.indices {
                let (before, here, after) = (neighbor(place, -1), old[place], neighbor(place, 1))
                let (one, two) = (hypot(here.x - before.x, here.y - before.y), hypot(after.x - here.x, after.y - here.y))
                guard one > 0, two > 0 else { continue }
                // Out of a shape that runs clockwise.
                let first = CGVector(dx: (here.y - before.y) / one, dy: -(here.x - before.x) / one), second = CGVector(dx: (after.y - here.y) / two, dy: -(after.x - here.x) / two)
                let sum = CGVector(dx: first.dx + second.dx, dy: first.dy + second.dy), length = hypot(sum.dx, sum.dy)
                guard length > 0.01 else { continue }
                // A sharp tip gets longer, but not endlessly.
                let reach = min(2.2 * width, 2 * width / length)
                points[place] = CGPoint(x: here.x + sum.dx / length * reach, y: here.y + sum.dy / length * reach)
            }
            var rest = points.dropFirst()
            return Contour(start: points[0], steps: contour.steps.map { step in
                switch step {
                case .line: return .line(rest.removeFirst())
                case .curve: return .curve(rest.removeFirst(), rest.removeFirst(), rest.removeFirst())
                }
            })
        }
    }

    /// The same shape the other way around, which cuts it out of the others of its layer.
    static func hole(_ contour: Contour) -> Contour {
        let ends = [contour.start] + contour.steps.map { $0.points[$0.points.count - 1] }
        return Contour(start: ends[ends.count - 1], steps: contour.steps.indices.reversed().map { place in
            switch contour.steps[place] {
            case .line: .line(ends[place])
            case .curve(let first, let second, _): .curve(second, first, ends[place])
            }
        })
    }

    /// Shapes on the right, and again on the left.
    static func mirrored(_ contours: [Contour]) -> [Contour] {
        contours + contours.map { contour in
            hole(VectorOutline(contours: [contour]).map { CGPoint(x: -$0.x, y: $0.y) }.contours[0])
        }
    }

    /// A box with round corners, from its middle.
    static func slab(_ x: Double, _ y: Double, _ wide: Double, _ high: Double, _ radius: Double) -> Contour {
        let r = min(radius, wide, high), k = r * 0.4477
        func at(_ px: Double, _ py: Double) -> CGPoint { CGPoint(x: x + px, y: y + py) }
        return Contour(start: at(-wide + r, -high), steps: [
            .line(at(wide - r, -high)), .curve(at(wide - k, -high), at(wide, -high + k), at(wide, -high + r)), .line(at(wide, high - r)), .curve(at(wide, high - k), at(wide - k, high), at(wide - r, high)),
            .line(at(-wide + r, high)), .curve(at(-wide + k, high), at(-wide, high - k), at(-wide, high - r)), .line(at(-wide, -high + r)), .curve(at(-wide, -high + k), at(-wide + k, -high), at(-wide + r, -high)),
        ])
    }

    /// A piece of a ring around any point.
    static func arcBand(_ x: Double, _ y: Double, _ outer: Double, _ inner: Double, _ from: Double, _ to: Double) -> Contour {
        let steps = max(2, Int(abs(to - from) / 11.5)), angles = (0...steps).map { from + (to - from) * Double($0) / Double(steps) } // grid: ok degrees
        return poly(angles.map { point(outer, $0, x, y) } + angles.reversed().map { point(inner, $0, x, y) })
    }

    /// A line that winds out from the middle.
    static func spiral(_ x: Double, _ y: Double, _ from: Double, _ to: Double, turns: Double, half: Double) -> Contour {
        let count = max(8, Int(turns * 21)), ways = (0...count).map { Double($0) / Double(count) }
        func side(_ way: Double, _ shift: Double) -> (Double, Double) {
            // Thin at its inner end.
            let place = point(from + (to - from) * way + shift * min(1, 0.35 + 2 * way), 360 * turns * way, x, y)
            return (place.x, place.y)
        }
        return poly(ways.map { side($0, half) } + ways.reversed().map { side($0, -half) })
    }

    /// A moon that is open at its top.
    static func crescentUp(_ x: Double, _ y: Double, _ radius: Double) -> Contour {
        let turn = -Double.pi / 2
        let moon = VectorOutline(contours: [crescent(radius)]).map { CGPoint(x: x + $0.x * cos(turn) - $0.y * sin(turn), y: y + $0.x * sin(turn) + $0.y * cos(turn)) }
        return moon.contours[0]
    }
}
