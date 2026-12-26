import CoreGraphics
import Foundation

// MARK: - 20i Bounce Guides Batch 2 — Part 1: Music & Tabletop (G91–G102), Food Treats (G103–G115), Aquatic & Wildlife (G116–G130)

private typealias Art = KaraokeIconArt

/// Categories for the 96 Bounce Guides Batch 2 (`G91`–`G186`, CC0 original art, named parts for per-part color customization).
/// Kept separate from `19q`/`19w`/`19x`/`20h` guide enums so all 236 earlier icons stay untouched.
public enum KaraokeGuidePackBatch2Theme: String, CaseIterable, Sendable {
    case musicTabletop
    case foodTreats
    case aquaticWildlife
    case stylizedBlades
    case stylizedMasks
    case stylizedSnacks
    case stylizedKeepsakes
    case stylizedGadgets
    case stylizedMagicCards
    case stylizedVehicles
    case stylizedOddities

    public var title: String {
        switch self {
        case .musicTabletop: "Music & Tabletop"
        case .foodTreats: "Food Treats"
        case .aquaticWildlife: "Aquatic & Wildlife"
        case .stylizedBlades: "Stylized Blades & Battle"
        case .stylizedMasks: "Stylized Masks & Wearables"
        case .stylizedSnacks: "Stylized Food & Snacks"
        case .stylizedKeepsakes: "Stylized Keepsakes"
        case .stylizedGadgets: "Stylized Gadgets"
        case .stylizedMagicCards: "Stylized Magic & Cards"
        case .stylizedVehicles: "Stylized Vehicles"
        case .stylizedOddities: "Stylized Oddities"
        }
    }

    public var icons: [CompositeVectorIcon] {
        switch self {
        case .musicTabletop: GuidePackBatch2MusicFoodAnimals.musicTabletop
        case .foodTreats: GuidePackBatch2MusicFoodAnimals.foodTreats
        case .aquaticWildlife: GuidePackBatch2MusicFoodAnimals.aquaticWildlife
        case .stylizedBlades: GuidePackBatch2StylizedA.blades
        case .stylizedMasks: GuidePackBatch2StylizedA.masks
        case .stylizedSnacks: GuidePackBatch2StylizedA.snacks
        case .stylizedKeepsakes: GuidePackBatch2StylizedA.keepsakes
        case .stylizedGadgets: GuidePackBatch2StylizedB.gadgets
        case .stylizedMagicCards: GuidePackBatch2StylizedB.magicCards
        case .stylizedVehicles: GuidePackBatch2StylizedB.vehicles
        case .stylizedOddities: GuidePackBatch2StylizedB.oddities
        }
    }
}

extension CompositeVectorIcon {
    /// 12 Music & Tabletop bounce guides (`G91`–`G102`, named parts, `3...12` layers, `<= 400` vertices).
    public static let musicTabletopBounceGuides: [CompositeVectorIcon] = GuidePackBatch2MusicFoodAnimals.musicTabletop
    /// 13 Food Treats bounce guides (`G103`–`G115`, named parts, `3...12` layers, `<= 400` vertices).
    public static let foodTreatsBounceGuides: [CompositeVectorIcon] = GuidePackBatch2MusicFoodAnimals.foodTreats
    /// 15 Aquatic & Wildlife bounce guides (`G116`–`G130`, named parts, `3...12` layers, `<= 400` vertices).
    public static let aquaticWildlifeBounceGuides: [CompositeVectorIcon] = GuidePackBatch2MusicFoodAnimals.aquaticWildlife
    /// 6 Stylized Blades & Battle bounce guides (`G131`–`G136`, named parts, `3...12` layers, `<= 400` vertices).
    public static let stylizedBladesBounceGuides: [CompositeVectorIcon] = GuidePackBatch2StylizedA.blades
    /// 8 Stylized Masks & Wearables bounce guides (`G137`–`G144`, named parts, `3...12` layers, `<= 400` vertices).
    public static let stylizedMasksBounceGuides: [CompositeVectorIcon] = GuidePackBatch2StylizedA.masks
    /// 10 Stylized Food & Snacks bounce guides (`G145`–`G154`, named parts, `3...12` layers, `<= 400` vertices).
    public static let stylizedSnacksBounceGuides: [CompositeVectorIcon] = GuidePackBatch2StylizedA.snacks
    /// 9 Stylized Keepsakes bounce guides (`G155`–`G163`, named parts, `3...12` layers, `<= 400` vertices).
    public static let stylizedKeepsakesBounceGuides: [CompositeVectorIcon] = GuidePackBatch2StylizedA.keepsakes
    /// 8 Stylized Gadgets bounce guides (`G164`–`G171`, named parts, `3...12` layers, `<= 400` vertices).
    public static let stylizedGadgetsBounceGuides: [CompositeVectorIcon] = GuidePackBatch2StylizedB.gadgets
    /// 6 Stylized Magic & Cards bounce guides (`G172`–`G177`, named parts, `3...12` layers, `<= 400` vertices).
    public static let stylizedMagicCardsBounceGuides: [CompositeVectorIcon] = GuidePackBatch2StylizedB.magicCards
    /// 5 Stylized Vehicles bounce guides (`G178`–`G182`, named parts, `3...12` layers, `<= 400` vertices).
    public static let stylizedVehiclesBounceGuides: [CompositeVectorIcon] = GuidePackBatch2StylizedB.vehicles
    /// 4 Stylized Oddities bounce guides (`G183`–`G186`, named parts, `3...12` layers, `<= 400` vertices).
    public static let stylizedOdditiesBounceGuides: [CompositeVectorIcon] = GuidePackBatch2StylizedB.oddities
    /// All 96 `20i` Bounce Guides Batch 2 (`G91`–`G186`) across 11 thematic and stylized groups.
    public static let guidePackBatch2BounceGuides: [CompositeVectorIcon] =
        KaraokeGuidePackBatch2Theme.allCases.flatMap(\.icons)
}

enum GuidePackBatch2MusicFoodAnimals {
    // MARK: - Music & Tabletop (12 — G91–G102)

    static let musicTabletop: [CompositeVectorIcon] = [
        tambourine,
        violin,
        keytar,
        saxophone,
        mirrorBall,
        boombox,
        metronome,
        ocarina,
        megaphone,
        shogiPiece,
        goStone,
        flowerCard,
    ]

    // G91 Tambourine
    private static let tambourine = {
        let rim = Art.disc(0, 0, 88)
        let head = Art.disc(0, 0, 68)
        let jingleAngles = [-140.0, -70, 0, 70, 140]
        let jingles = jingleAngles.map { deg -> Art.Contour in
            let p = Art.point(78, deg)
            return Art.oval(p.x, p.y, 13, 8, deg)
        }
        let slots = jingleAngles.map { deg -> Art.Contour in
            let p = Art.point(78, deg)
            return Art.oval(p.x, p.y, 6, 3, deg)
        }
        let ribbon = Art.poly([(-18, 68), (18, 68), (28, 96), (0, 86), (-28, 96)])
        return Art.icon("Tambourine", [
            Art.part("Outline", "#2D1D14", Art.edge([rim, ribbon], 6)),
            Art.part("Wood Hoop", "#C97D42", [rim]),
            Art.part("Drumhead", "#FAF0DA", [head]),
            Art.part("Brass Jingles", "#F7C948", jingles),
            Art.part("Jingle Slots", "#8A5618", slots),
            Art.part("Grip Ribbon", "#E63E52", [ribbon]),
        ])
    }()

    // G92 Violin
    private static let violin = {
        let body = Art.soft([
            (0, -48), (28, -46), (42, -24), (26, -6), (46, 16), (48, 46), (26, 66), (0, 68),
            (-26, 66), (-48, 46), (-46, 16), (-26, -6), (-42, -24), (-28, -46),
        ])
        let neck = Art.poly([(-7, -92), (7, -92), (9, -38), (-9, -38)])
        let scroll = Art.disc(0, -94, 11)
        let pegs = [Art.bar(-18, -82, 18, -82, 3), Art.bar(-16, -72, 16, -72, 3)]
        let fingerboard = Art.poly([(-6, -86), (6, -86), (10, -4), (-10, -4)])
        let tail = Art.poly([(-10, 28), (10, 28), (6, 64), (-6, 64)])
        let bridge = Art.slab(0, 14, 18, 4, 2)
        let fHoles = [Art.oval(-20, 12, 4, 15, 14), Art.oval(20, 12, 4, 15, -14)]
        let shine = Art.oval(-18, 36, 9, 20, -18)
        return Art.icon("Violin", [
            Art.part("Outline", "#2B140C", Art.edge([body, neck, scroll], 6)),
            Art.part("Spruce Body", "#C45B28", [body, neck, scroll]),
            Art.part("Tuning Pegs", "#4A2718", pegs),
            Art.part("Fingerboard", "#231E24", [fingerboard, tail] + fHoles),
            Art.part("Maple Bridge", "#F3DCAA", [bridge]),
            Art.part("Varnish Glint", "#FFA966", [shine], opacity: 0.72),
        ], turn: 24)
    }()

    // G93 Keytar
    private static let keytar = {
        let body = Art.poly([(-84, -18), (-16, -34), (44, -26), (52, 26), (-64, 40), (-90, 14)])
        let neck = Art.poly([(40, -24), (92, -32), (96, -12), (44, -4)])
        let keys = Art.poly([(-68, 4), (36, -6), (40, 18), (-62, 28)])
        let sharps = [
            Art.bar(-54, 4, -52, 14, 3.5),
            Art.bar(-36, 2, -34, 12, 3.5),
            Art.bar(-18, 0, -16, 10, 3.5),
            Art.bar(0, -2, 2, 8, 3.5),
            Art.bar(18, -4, 20, 6, 3.5),
        ]
        let controls = [Art.disc(-64, -10, 7), Art.disc(-42, -14, 7), Art.slab(74, -20, 14, 5, 3)]
        return Art.icon("Keytar", [
            Art.part("Outline", "#1A1B2E", Art.edge([body, neck], 6)),
            Art.part("Synth Body", "#28C7D4", [body, neck]),
            Art.part("Accent Stripe", "#FF5484", [Art.poly([(-76, -12), (38, -22), (40, -12), (-74, -2)])]),
            Art.part("White Keys", "#F9F8FC", [keys]),
            Art.part("Black Keys", "#242436", sharps),
            Art.part("Controls", "#FFE066", controls),
        ], turn: -16)
    }()

    // G94 Saxophone
    private static let saxophone = {
        let crook = Art.poly([(-66, -78), (-20, -84), (-6, -64), (-22, -58), (-32, -68), (-62, -64)])
        let tube = Art.soft([
            (-26, -66), (-4, -64), (10, 34), (36, 48), (64, 20), (80, 34),
            (54, 78), (12, 84), (-22, 54), (-28, -10),
        ])
        let bell = Art.oval(64, 16, 28, 13, 30)
        let bellInner = Art.oval(64, 16, 20, 8, 30)
        let keys = [
            Art.disc(-10, -24, 7),
            Art.disc(-6, 0, 7),
            Art.disc(0, 24, 7),
            Art.disc(14, 48, 7),
        ]
        let mouthpiece = Art.poly([(-84, -76), (-62, -78), (-60, -64), (-82, -66)])
        return Art.icon("Saxophone", [
            Art.part("Outline", "#2E200B", Art.edge([crook, tube, bell, mouthpiece], 5)),
            Art.part("Brass Body", "#F2BD39", [crook, tube, bell]),
            Art.part("Bell Interior", "#9E6312", [bellInner]),
            Art.part("Mouthpiece", "#262834", [mouthpiece]),
            Art.part("Pearl Keys", "#FFF9E8", keys),
            Art.part("Brass Shine", "#FFE994", [Art.bar(-16, -46, -6, 28, 4)], opacity: 0.7),
        ])
    }()

    // G95 Mirror Ball
    private static let mirrorBall = {
        let stem = Art.slab(0, -84, 7, 16, 3)
        let sphere = Art.disc(0, 8, 78)
        let lightTiles = [
            Art.slab(-34, -22, 14, 12, 2), Art.slab(0, -24, 15, 12, 2), Art.slab(34, -22, 14, 12, 2),
            Art.slab(-48, 8, 14, 12, 2), Art.slab(-16, 8, 15, 12, 2), Art.slab(18, 8, 15, 12, 2), Art.slab(48, 8, 14, 12, 2),
            Art.slab(-32, 38, 14, 12, 2), Art.slab(2, 38, 15, 12, 2), Art.slab(34, 38, 14, 12, 2),
        ]
        let prismTiles = [
            Art.slab(-16, -48, 14, 10, 2), Art.slab(18, -48, 14, 10, 2),
            Art.slab(-16, 8, 13, 10, 2), Art.slab(34, -22, 12, 10, 2),
            Art.slab(-32, 38, 12, 10, 2), Art.slab(0, 62, 16, 9, 2),
        ]
        let glints = [Art.glint(22, 16, 4, x: -34, y: -24), Art.glint(16, 12, 3, x: 38, y: 24)]
        return Art.icon("Mirror Ball", [
            Art.part("Outline", "#1F2640", Art.edge([stem, sphere], 6)),
            Art.part("Mount Stem", "#8C98B8", [stem]),
            Art.part("Mirror Grid", "#47557A", [sphere]),
            Art.part("Silver Tiles", "#C9D8F0", lightTiles),
            Art.part("Prism Facets", "#84E6FF", prismTiles),
            Art.part("Disco Glint", "#FFFFFF", glints),
        ])
    }()

    // G96 Boombox
    private static let boombox = {
        let handle = Art.poly([(-54, -68), (54, -68), (62, -32), (48, -32), (42, -54), (-42, -54), (-48, -32), (-62, -32)])
        let chassis = Art.slab(0, 14, 88, 52, 12)
        let speakers = [Art.disc(-50, 18, 28), Art.disc(50, 18, 28)]
        let cones = [Art.disc(-50, 18, 11), Art.disc(50, 18, 11)]
        let deck = Art.slab(0, 22, 20, 18, 4)
        let dial = Art.slab(0, -18, 68, 9, 4)
        let needle = Art.bar(14, -25, 14, -11, 3)
        return Art.icon("Boombox", [
            Art.part("Outline", "#191C26", Art.edge([handle, chassis], 6)),
            Art.part("Chassis", "#505A70", [handle, chassis]),
            Art.part("Speaker Grilles", "#252A38", speakers + [deck]),
            Art.part("Speaker Cones", "#92A0BA", cones),
            Art.part("Tuner Strip", "#2EE6B8", [dial]),
            Art.part("Tuner Needle", "#FF4D6D", [needle, Art.disc(-8, 22, 4), Art.disc(8, 22, 4)]),
        ])
    }()

    // G97 Metronome
    private static let metronome = {
        let body = Art.poly([(-18, -86), (18, -86), (62, 74), (-62, 74)])
        let baseTrim = Art.slab(0, 74, 68, 14, 6)
        let plate = Art.poly([(-14, -56), (14, -56), (34, 52), (-34, 52)])
        let arm = Art.bar(0, 52, 44, -66, 4.5)
        let weight = Art.poly([(22, -38), (44, -30), (36, -12), (16, -20)])
        let ticks = [Art.bar(-12, -34, 12, -34, 2.5), Art.bar(-16, -10, 16, -10, 2.5), Art.bar(-20, 14, 20, 14, 2.5)]
        return Art.icon("Metronome", [
            Art.part("Outline", "#2B1810", Art.edge([body, baseTrim, arm], 6)),
            Art.part("Wood Case", "#A85630", [body]),
            Art.part("Base Trim", "#6E341C", [baseTrim]),
            Art.part("Scale Face", "#F5E9CE", [plate]),
            Art.part("Tempo Marks", "#5B4A3E", ticks),
            Art.part("Pendulum Brass", "#F4C244", [arm, weight]),
        ])
    }()

    // G98 Ocarina
    private static let ocarina = {
        let body = Art.soft([
            (-76, 18), (-66, -26), (-20, -64), (36, -64), (78, -32), (82, 16), (48, 56), (-12, 62), (-54, 48),
        ])
        let spout = Art.poly([(-26, 54), (-74, 78), (-86, 60), (-42, 36)])
        let band = Art.poly([(-56, 36), (-42, 58), (-54, 66), (-68, 42)])
        let holes = [
            Art.disc(-22, -16, 7), Art.disc(4, -24, 8), Art.disc(32, -18, 7),
            Art.disc(-8, 12, 7), Art.disc(22, 12, 8), Art.disc(48, 2, 6),
        ]
        let shine = Art.oval(-10, -44, 28, 10, -14)
        return Art.icon("Ocarina", [
            Art.part("Outline", "#121C3A", Art.edge([body, spout], 6)),
            Art.part("Ceramic Body", "#2D6BE4", [body, spout]),
            Art.part("Collar Band", "#F2C94C", [band]),
            Art.part("Tone Holes", "#10172B", holes),
            Art.part("Glaze Shine", "#9ED2FF", [shine], opacity: 0.78),
        ])
    }()

    // G99 Megaphone
    private static let megaphone = {
        let cone = Art.poly([(-66, -24), (74, -76), (82, 40), (-64, 10)])
        let rim = Art.oval(78, -18, 12, 58, -4)
        let grip = Art.poly([(-46, 10), (-20, 14), (-32, 74), (-56, 70)])
        let back = Art.slab(-74, -8, 16, 22, 8)
        let stripe = Art.poly([(-18, -38), (22, -52), (26, 28), (-16, 18)])
        return Art.icon("Megaphone", [
            Art.part("Outline", "#241920", Art.edge([cone, rim, grip, back], 6)),
            Art.part("Speaker Cone", "#E8384F", [cone, rim]),
            Art.part("Center Band", "#FAF7F2", [stripe]),
            Art.part("Handle & Cap", "#434A5E", [grip, back]),
            Art.part("Inner Bell", "#9B1D30", [Art.oval(76, -18, 7, 46, -4)]),
        ])
    }()

    // G100 Shogi Piece
    private static let shogiPiece = {
        let tile = Art.poly([(0, -88), (58, -62), (74, 84), (-74, 84), (-58, -62)])
        let face = Art.poly([(0, -76), (48, -54), (62, 72), (-62, 72), (-48, -54)])
        let glyph = [
            Art.bar(-28, -34, 28, -34, 5),
            Art.bar(-22, 0, 22, 0, 5),
            Art.bar(-34, 38, 34, 38, 5.5),
            Art.bar(0, -34, 0, 38, 5.5),
            Art.disc(22, 18, 6),
        ]
        return Art.icon("Shogi Piece", [
            Art.part("Outline", "#3A2512", Art.edge([tile], 6)),
            Art.part("Wood Bevel", "#D69E56", [tile]),
            Art.part("Boxwood Face", "#F6D79E", [face]),
            Art.part("Sumi Inscription", "#1C1A1D", glyph),
        ])
    }()

    // G101 Go Stone
    private static let goStone = {
        let blackStone = Art.disc(-24, -14, 62)
        let whiteStone = Art.disc(26, 20, 62)
        let blackShine = Art.oval(-44, -36, 22, 11, -36)
        let whiteShade = Art.arcBand(26, 20, 58, 42, 100, 220)
        let whiteShine = Art.oval(6, -2, 20, 10, -34)
        return Art.icon("Go Stone", [
            Art.part("Outline", "#15171F", Art.edge([blackStone, whiteStone], 6)),
            Art.part("Slate Stone", "#262B38", [blackStone]),
            Art.part("Slate Glint", "#6E7B99", [blackShine], opacity: 0.72),
            Art.part("Clamshell Stone", "#F7F3E8", [whiteStone]),
            Art.part("Shell Shade", "#D4CBB8", [whiteShade], opacity: 0.75),
            Art.part("Shell Highlight", "#FFFFFF", [whiteShine], opacity: 0.85),
        ])
    }()

    // G102 Flower Card
    private static let flowerCard = {
        let card = Art.slab(0, 0, 58, 86, 8)
        let inner = Art.slab(0, 0, 48, 76, 4)
        let sun = Art.disc(0, -34, 24)
        let hill = Art.soft([(-48, 22), (-16, 4), (20, 10), (48, 26), (48, 76), (-48, 76)])
        let blossom = Art.blossom(18, 44, 18, 12)
        return Art.icon("Flower Card", [
            Art.part("Outline", "#1F1318", Art.edge([card], 6)),
            Art.part("Card Border", "#211E26", [card]),
            Art.part("Sky Field", "#FFF4D8", [inner]),
            Art.part("Crimson Sun", "#E63946", [sun]),
            Art.part("Hill Silhouette", "#2A324B", [hill]),
            Art.part("Blossom Crest", "#FF8FB8", blossom),
        ])
    }()

    // MARK: - Food Treats (13 — G103–G115)

    static let foodTreats: [CompositeVectorIcon] = [
        omurice,
        caramelPudding,
        strawberryMochi,
        crepe,
        candyApple,
        cottonCandy,
        friedEgg,
        gyoza,
        macaron,
        peach,
        tangerine,
        starCandy,
        teapot,
    ]

    // G103 Omurice
    private static let omurice = {
        let plate = Art.oval(0, 14, 92, 54, 0)
        let plateRim = Art.oval(0, 14, 72, 40, 0)
        let egg = Art.oval(0, 2, 74, 42, -6)
        let ketchup = [
            Art.bar(-42, 4, -22, -12, 4.5),
            Art.bar(-22, -12, -2, 12, 4.5),
            Art.bar(-2, 12, 20, -14, 4.5),
            Art.bar(20, -14, 42, 8, 4.5),
        ]
        let parsley = [Art.disc(56, -24, 10), Art.disc(66, -14, 9), Art.disc(48, -14, 8)]
        return Art.icon("Omurice", [
            Art.part("Outline", "#3A2416", Art.edge([plate, egg], 6)),
            Art.part("Porcelain Plate", "#FAF6EE", [plate]),
            Art.part("Plate Rim", "#E3DAC8", [plateRim]),
            Art.part("Golden Omelette", "#FFD046", [egg]),
            Art.part("Ketchup Drizzle", "#E6333D", ketchup),
            Art.part("Parsley Sprig", "#44A84E", parsley),
        ])
    }()

    // G104 Caramel Pudding
    private static let caramelPudding = {
        let saucer = Art.oval(0, 62, 86, 24, 0)
        let custard = Art.soft([(-48, -32), (48, -32), (66, 56), (0, 66), (-66, 56)])
        let caramel = Art.soft([
            (-48, -32), (0, -42), (48, -32), (52, -10), (34, 4), (20, -14),
            (4, 12), (-14, -12), (-32, 8), (-50, -10),
        ])
        let cream = [Art.disc(0, -48, 16), Art.disc(-12, -40, 11), Art.disc(12, -40, 11)]
        let cherry = Art.disc(4, -64, 13)
        let highlight = Art.oval(-26, 20, 9, 22, -10)
        return Art.icon("Caramel Pudding", [
            Art.part("Outline", "#3B1F14", Art.edge([saucer, custard, cherry], 6)),
            Art.part("Dessert Plate", "#F4EFE6", [saucer]),
            Art.part("Custard Body", "#FFE078", [custard]),
            Art.part("Caramel Glaze", "#8C3B14", [caramel]),
            Art.part("Whipped Cream", "#FFFDF9", cream),
            Art.part("Top Cherry", "#E62E4D", [cherry]),
            Art.part("Gloss Shine", "#FFF8D4", [highlight], opacity: 0.72),
        ])
    }()

    // G105 Strawberry Mochi
    private static let strawberryMochi = {
        let mochi = Art.oval(0, 14, 82, 66, 0)
        let beanPaste = Art.oval(0, -16, 42, 34, 0)
        let berry = Art.soft([(-26, -24), (0, -74), (26, -24), (16, 8), (-16, 8)])
        let leaves = [Art.poly([(-26, -26), (-6, -34), (-14, -14)]), Art.poly([(26, -26), (14, -14), (6, -34)])]
        let seeds = [Art.disc(-8, -34, 3), Art.disc(8, -32, 3), Art.disc(0, -48, 3), Art.disc(0, -18, 3)]
        let blush = [Art.oval(-48, 22, 14, 8, -12), Art.oval(48, 22, 14, 8, 12)]
        return Art.icon("Strawberry Mochi", [
            Art.part("Outline", "#4A2530", Art.edge([mochi, berry], 6)),
            Art.part("Mochi Skin", "#FFF5F7", [mochi]),
            Art.part("Red Bean Filling", "#6B2A38", [beanPaste]),
            Art.part("Strawberry Tip", "#F03250", [berry]),
            Art.part("Berry Leaves", "#4DB852", leaves),
            Art.part("Berry Seeds", "#FFE380", seeds),
            Art.part("Mochi Blush", "#FFB8CC", blush, opacity: 0.65),
        ])
    }()

    // G106 Crepe
    private static let crepe = {
        let wrapper = Art.poly([(-48, -16), (48, -16), (16, 86), (-16, 86)])
        let batter = Art.soft([(-64, -36), (-18, -58), (22, -58), (64, -36), (46, -6), (-46, -6)])
        let cream = [Art.disc(0, -46, 26), Art.disc(-28, -36, 20), Art.disc(28, -36, 20)]
        let berries = [Art.oval(-18, -58, 13, 16, -18), Art.oval(22, -52, 13, 16, 22)]
        let ribbon = Art.poly([(-34, 18), (34, 18), (28, 34), (-28, 34)])
        return Art.icon("Crepe", [
            Art.part("Outline", "#3F2620", Art.edge([wrapper, batter] + cream, 6)),
            Art.part("Crepe Batter", "#F2C37E", [batter]),
            Art.part("Whipped Cream", "#FFFBF4", cream),
            Art.part("Berry Slices", "#EE3B58", berries),
            Art.part("Paper Cone", "#FF9EC4", [wrapper]),
            Art.part("Wrapper Band", "#FFF0F6", [ribbon]),
        ])
    }()

    // G107 Candy Apple
    private static let candyApple = {
        let stick = Art.slab(0, -68, 7, 28, 4)
        let apple = Art.soft([
            (0, -46), (46, -54), (76, -16), (72, 42), (38, 82), (0, 74),
            (-38, 82), (-72, 42), (-76, -16), (-46, -54),
        ])
        let glaze = Art.oval(-32, -8, 16, 36, -18)
        let glint = Art.glint(22, 16, 4, x: 34, y: -22)
        return Art.icon("Candy Apple", [
            Art.part("Outline", "#3D101B", Art.edge([stick, apple], 6)),
            Art.part("Wood Stick", "#DFB37B", [stick]),
            Art.part("Ruby Glaze", "#E62242", [apple]),
            Art.part("Deep Shade", "#B01230", [Art.arcBand(0, 14, 68, 46, 110, 210)], opacity: 0.72),
            Art.part("Candy Shine", "#FFC7D4", [glaze], opacity: 0.8),
            Art.part("Sugar Sparkle", "#FFFFFF", [glint]),
        ])
    }()

    // G108 Cotton Candy
    private static let cottonCandy = {
        let cone = Art.poly([(-14, 24), (14, 24), (7, 88), (-7, 88)])
        let cloud = [
            Art.disc(0, -34, 46),
            Art.disc(-42, -14, 38),
            Art.disc(42, -14, 38),
            Art.disc(-24, 14, 32),
            Art.disc(24, 14, 32),
        ]
        let blueSwirl = [Art.disc(34, -22, 30), Art.disc(20, 8, 24)]
        let wisps = [Art.oval(-30, -42, 18, 9, -24), Art.oval(24, -46, 16, 8, 22)]
        return Art.icon("Cotton Candy", [
            Art.part("Outline", "#4A2948", Art.edge(cloud + [cone], 6)),
            Art.part("Paper Stick", "#F6EFE2", [cone]),
            Art.part("Pink Sugar", "#FF9AD0", cloud),
            Art.part("Blue Swirl", "#8CE0FF", blueSwirl, opacity: 0.85),
            Art.part("Fluff Highlight", "#FFF0F8", wisps, opacity: 0.85),
        ])
    }()

    // G109 Fried Egg
    private static let friedEgg = {
        let white = Art.blob([84, 72, 88, 76, 82, 68, 86, 74, 80, 70])
        let yolk = Art.disc(6, 4, 38)
        let yolkShade = Art.arcBand(6, 4, 35, 25, 115, 225)
        let shine = Art.oval(-8, -12, 14, 7, -36)
        let pepper = [Art.disc(-46, -18, 3.5), Art.disc(-34, 34, 3.5), Art.disc(50, -24, 3.5)]
        return Art.icon("Fried Egg", [
            Art.part("Outline", "#4A3A28", Art.edge([white], 6)),
            Art.part("Egg White", "#FFFDF7", [white]),
            Art.part("Golden Yolk", "#FFB824", [yolk]),
            Art.part("Yolk Rim", "#E88A10", [yolkShade], opacity: 0.7),
            Art.part("Yolk Shine", "#FFF6C8", [shine], opacity: 0.88),
            Art.part("Pepper Flecks", "#3A312C", pepper),
        ])
    }()

    // G110 Gyoza
    private static let gyoza = {
        let body = Art.soft([
            (-84, 30), (-72, -16), (-36, -54), (0, -64), (36, -54), (72, -16), (84, 30), (50, 56), (-50, 56),
        ])
        let sear = Art.soft([(-64, 14), (0, 26), (64, 14), (56, 48), (0, 54), (-56, 48)])
        let pleats = [
            Art.bar(-50, -32, -38, -12, 4),
            Art.bar(-24, -50, -18, -26, 4),
            Art.bar(0, -56, 0, -30, 4),
            Art.bar(24, -50, 18, -26, 4),
            Art.bar(50, -32, 38, -12, 4),
        ]
        return Art.icon("Gyoza", [
            Art.part("Outline", "#3F2614", Art.edge([body], 6)),
            Art.part("Dumpling Wrapper", "#F7E5B8", [body]),
            Art.part("Seared Crust", "#C96A24", [sear]),
            Art.part("Top Pleats", "#DFBE82", pleats),
            Art.part("Warm Highlight", "#FFF7DF", [Art.oval(-18, -10, 24, 9, -12)], opacity: 0.72),
        ])
    }()

    // G111 Macaron
    private static let macaron = {
        let topShell = Art.soft([(-78, -6), (-70, -48), (-28, -66), (28, -66), (70, -48), (78, -6)])
        let bottomShell = Art.soft([(-78, 22), (78, 22), (70, 58), (28, 72), (-28, 72), (-70, 58)])
        let cream = Art.slab(0, 8, 76, 16, 12)
        let feet = [Art.slab(0, -6, 78, 7, 5), Art.slab(0, 22, 78, 7, 5)]
        let shine = Art.oval(-28, -42, 24, 9, -18)
        return Art.icon("Macaron", [
            Art.part("Outline", "#4A2036", Art.edge([topShell, cream, bottomShell], 6)),
            Art.part("Almond Shells", "#FF8EB8", [topShell, bottomShell]),
            Art.part("Shell Feet", "#E86898", feet),
            Art.part("Vanilla Cream", "#FFF7E2", [cream]),
            Art.part("Shell Glaze", "#FFD6E8", [shine], opacity: 0.8),
        ])
    }()

    // G112 Peach
    private static let peach = {
        let body = Art.soft([
            (0, -68), (52, -48), (82, 0), (66, 56), (22, 80), (0, 86),
            (-22, 80), (-66, 56), (-82, 0), (-52, -48),
        ])
        let blush = Art.oval(-30, -6, 36, 46, -16)
        let cleft = Art.soft([(0, -66), (12, -20), (8, 34), (0, 74), (-4, 30), (0, -20)])
        let leaves = [
            Art.soft([(4, -64), (42, -92), (62, -62), (24, -48)]),
            Art.soft([(-4, -64), (-22, -48), (-56, -64), (-34, -88)]),
        ]
        return Art.icon("Peach", [
            Art.part("Outline", "#4A1E2A", Art.edge([body] + leaves, 6)),
            Art.part("Peach Skin", "#FFC5B8", [body]),
            Art.part("Coral Blush", "#FF788E", [blush], opacity: 0.78),
            Art.part("Center Crease", "#E05A74", [cleft], opacity: 0.65),
            Art.part("Green Leaves", "#4DB85A", leaves),
        ])
    }()

    // G113 Tangerine
    private static let tangerine = {
        let fruit = Art.oval(0, 12, 82, 70, 0)
        let shade = Art.arcBand(0, 12, 72, 52, 110, 230)
        let calyx = Art.star(5, 18, 8, x: 0, y: -56)
        let leaf = Art.soft([(4, -58), (48, -86), (68, -56), (26, -42)])
        let shine = Art.oval(-34, -14, 18, 11, -30)
        return Art.icon("Tangerine", [
            Art.part("Outline", "#4A220A", Art.edge([fruit, leaf], 6)),
            Art.part("Citrus Peel", "#FF8E24", [fruit]),
            Art.part("Peel Shade", "#E06210", [shade], opacity: 0.68),
            Art.part("Leaf & Stem", "#46AD4E", [calyx, leaf]),
            Art.part("Citrus Glint", "#FFD996", [shine], opacity: 0.8),
        ])
    }()

    // G114 Star Candy
    private static let starCandy = {
        let pink = Art.star(7, 46, 28, x: -34, y: -24, turn: 10)
        let lemon = Art.star(7, 48, 30, x: 34, y: -14, turn: 24)
        let mint = Art.star(7, 46, 28, x: 0, y: 38, turn: -12)
        let glints = [
            Art.disc(-42, -32, 7),
            Art.disc(26, -24, 7),
            Art.disc(-8, 30, 7),
        ]
        return Art.icon("Star Candy", [
            Art.part("Outline", "#422B4A", Art.edge([pink, lemon, mint], 6)),
            Art.part("Rose Sugar", "#FF8EC2", [pink]),
            Art.part("Lemon Sugar", "#FFE26A", [lemon]),
            Art.part("Mint Sugar", "#7CE8D8", [mint]),
            Art.part("Crystal Glints", "#FFFFFF", glints, opacity: 0.85),
        ])
    }()

    // G115 Teapot
    private static let teapot = {
        let body = Art.oval(0, 18, 66, 54, 0)
        let lid = Art.oval(0, -32, 38, 14, 0)
        let knob = Art.disc(0, -48, 10)
        let spout = Art.soft([(54, 4), (88, -22), (94, -8), (66, 30)])
        let handle = Art.arcBand(0, -14, 68, 54, -76, 76)
        let band = Art.slab(0, 18, 64, 9, 4)
        return Art.icon("Teapot", [
            Art.part("Outline", "#1F2E2A", Art.edge([body, lid, knob, spout, handle], 5)),
            Art.part("Bamboo Handle", "#B8844A", [handle]),
            Art.part("Ceramic Body", "#4FA69A", [body, spout, lid, knob]),
            Art.part("Glaze Band", "#D8F0E8", [band]),
            Art.part("Porcelain Shine", "#FFFFFF", [Art.oval(-26, 2, 12, 22, -16)], opacity: 0.65),
        ])
    }()

    // MARK: - Aquatic & Wildlife (15 — G116–G130)

    static let aquaticWildlife: [CompositeVectorIcon] = [
        dolphin,
        whale,
        seaTurtle,
        mantaRay,
        otter,
        sealPup,
        hedgehog,
        fennecFox,
        sheep,
        fawn,
        pufferfish,
        ladybug,
        dragonfly,
        firebirdChick,
        longEasternDragon,
    ]

    // G116 Dolphin
    private static let dolphin = {
        let body = Art.soft([
            (-84, 34), (-58, -24), (-6, -54), (56, -42), (88, -14), (72, 0),
            (38, -2), (-8, 14), (-44, 52), (-74, 56),
        ])
        let dorsal = Art.poly([(-14, -46), (12, -82), (24, -42)])
        let fluke = Art.poly([(-46, 64), (-68, 78), (-96, 66), (-72, 42)])
        let belly = Art.soft([(62, -6), (22, 12), (-24, 46), (-42, 42), (-20, 18), (22, -4), (58, -18)])
        let eye = Art.disc(46, -24, 5.5)
        let droplets = [Art.disc(78, -46, 6), Art.disc(64, -64, 5)]
        return Art.icon("Dolphin", [
            Art.part("Outline", "#13294B", Art.edge([body, dorsal, fluke], 5)),
            Art.part("Ocean Back", "#3C9AE8", [body, dorsal, fluke]),
            Art.part("Pale Belly", "#DCF4FF", [belly]),
            Art.part("Eye", "#101828", [eye]),
            Art.part("Spray Drops", "#8CE6FF", droplets),
        ])
    }()

    // G117 Whale
    private static let whale = {
        let body = Art.soft([
            (-80, 12), (-72, -32), (-22, -52), (44, -44), (74, -8),
            (68, 44), (16, 62), (-46, 54), (-78, 36),
        ])
        let tail = Art.poly([(58, 12), (96, -18), (94, 18), (70, 32)])
        let belly = Art.soft([(-72, 22), (-16, 22), (38, 30), (26, 58), (-42, 54)])
        let spout = [
            Art.soft([(-30, -52), (-52, -74), (-36, -84), (-22, -50)]),
            Art.soft([(-16, -50), (-4, -86), (16, -74), (-8, -52)]),
        ]
        let eye = Art.disc(-48, 8, 6)
        return Art.icon("Whale", [
            Art.part("Outline", "#121E36", Art.edge([body, tail], 6)),
            Art.part("Whale Back", "#315FA8", [body, tail]),
            Art.part("Grooved Belly", "#E6F4FF", [belly]),
            Art.part("Water Spout", "#7EE0FF", spout),
            Art.part("Eye", "#111622", [eye]),
        ])
    }()

    // G118 Sea Turtle
    private static let seaTurtle = {
        let shell = Art.oval(0, 6, 52, 64, 0)
        let head = Art.oval(0, -72, 20, 24, 0)
        let frontFlippers = Art.both([(40, -34), (92, -48), (86, -14), (44, 0)])
        let backFlippers = Art.both([(24, 54), (56, 84), (32, 92), (10, 66)])
        let plates = [
            Art.poly([(0, -38), (22, -24), (22, 0), (0, 14), (-22, 0), (-22, -24)]),
            Art.poly([(0, 18), (20, 30), (14, 54), (-14, 54), (-20, 30)]),
        ]
        let eyes = [Art.disc(-9, -78, 4), Art.disc(9, -78, 4)]
        return Art.icon("Sea Turtle", [
            Art.part("Outline", "#123326", Art.edge([shell, head] + frontFlippers + backFlippers, 5)),
            Art.part("Flippers & Head", "#4AC48A", [head] + frontFlippers + backFlippers),
            Art.part("Emerald Shell", "#24875D", [shell]),
            Art.part("Shell Plates", "#F0C85A", plates),
            Art.part("Eyes", "#111C18", eyes),
        ])
    }()

    // G119 Manta Ray
    private static let mantaRay = {
        let wings = Art.soft([
            (0, -64), (38, -42), (96, -4), (44, 24), (0, 56), (-44, 24), (-96, -4), (-38, -42),
        ])
        let horns = Art.both([(8, -68), (26, -86), (14, -56)])
        let tail = Art.poly([(-5, 44), (5, 44), (2, 96), (-2, 96)])
        let spots = Art.both([(22, -26), (48, -14), (34, 4), (16, -8)])
        let eyes = [Art.disc(-20, -48, 4.5), Art.disc(20, -48, 4.5)]
        return Art.icon("Manta Ray", [
            Art.part("Outline", "#14203D", Art.edge([wings, tail] + horns, 5)),
            Art.part("Manta Wings", "#2E5499", [wings, tail] + horns),
            Art.part("Wing Markings", "#8CDDF7", spots),
            Art.part("Eyes", "#FFFFFF", eyes),
        ])
    }()

    // G120 Otter
    private static let otter = {
        let body = Art.oval(0, 10, 74, 72, 0)
        let ears = [Art.disc(-54, -44, 16), Art.disc(54, -44, 16)]
        let muzzle = Art.oval(0, -10, 44, 30, 0)
        let shell = Art.soft([(-34, 40), (0, 20), (34, 40), (24, 68), (-24, 68)])
        let paws = [Art.oval(-38, 44, 14, 18, -20), Art.oval(38, 44, 14, 18, 20)]
        let face = [Art.disc(-24, -22, 6.5), Art.disc(24, -22, 6.5), Art.oval(0, -12, 11, 8, 0)]
        return Art.icon("Otter", [
            Art.part("Outline", "#321E14", Art.edge([body] + ears, 6)),
            Art.part("Brown Fur", "#9E643C", [body] + ears + paws),
            Art.part("Cream Muzzle", "#F6E4C8", [muzzle]),
            Art.part("Scallop Shell", "#FFAAC4", [shell]),
            Art.part("Eyes & Nose", "#1E1715", face),
        ])
    }()

    // G121 Seal Pup
    private static let sealPup = {
        let body = Art.soft([
            (-78, 24), (-64, -36), (-14, -64), (42, -52), (76, 6), (82, 46), (26, 66), (-48, 62),
        ])
        let flipper = Art.oval(12, 46, 28, 13, 18)
        let shade = Art.arcBand(-4, 12, 68, 52, 115, 225)
        let cheeks = [Art.oval(-48, 8, 12, 7, 0), Art.oval(4, 12, 12, 7, 0)]
        let eyes = [Art.disc(-42, -10, 8.5), Art.disc(-2, -8, 8.5), Art.oval(-22, 2, 9, 6, 0)]
        return Art.icon("Seal Pup", [
            Art.part("Outline", "#2B3A4E", Art.edge([body], 6)),
            Art.part("Snowy Coat", "#F7FAFF", [body]),
            Art.part("Ice Shade", "#C8DCF2", [shade, flipper]),
            Art.part("Rosy Cheeks", "#FFA8C2", cheeks, opacity: 0.8),
            Art.part("Eyes & Nose", "#1A2230", eyes),
        ])
    }()

    // G122 Hedgehog
    private static let hedgehog = {
        let quills = Art.spikes([86, 68, 88, 70, 86, 68, 84, 68, 82, 66, 84, 68])
        let face = Art.soft([(-52, 12), (-16, -34), (56, -24), (78, 18), (50, 54), (-28, 56)])
        let ear = Art.disc(16, -24, 13)
        let feet = [Art.oval(-20, 62, 14, 10, 0), Art.oval(28, 62, 14, 10, 0)]
        let features = [Art.disc(34, 4, 7), Art.disc(76, 16, 9)]
        return Art.icon("Hedgehog", [
            Art.part("Outline", "#2E1C14", Art.edge([quills, face] + feet, 5)),
            Art.part("Spiky Quills", "#7E4C32", [quills]),
            Art.part("Cream Face", "#F5DEC0", [face, ear] + feet),
            Art.part("Rosy Cheek", "#FF9EB5", [Art.oval(36, 24, 11, 7, 0)], opacity: 0.78),
            Art.part("Eye & Nose", "#1E1614", features),
        ])
    }()

    // G123 Fennec Fox
    private static let fennecFox = {
        let ears = Art.both([(18, -22), (88, -88), (74, -6), (34, 12)])
        let innerEars = Art.both([(26, -18), (76, -70), (64, -12), (38, 4)])
        let head = Art.soft([(-50, 8), (-34, -34), (0, -40), (34, -34), (50, 8), (22, 60), (0, 68), (-22, 60)])
        let cheeks = Art.both([(24, 14), (52, 22), (36, 42), (16, 40)])
        let face = [Art.disc(-20, 8, 7.5), Art.disc(20, 8, 7.5), Art.poly([(-9, 32), (9, 32), (0, 44)])]
        return Art.icon("Fennec Fox", [
            Art.part("Outline", "#3C2618", Art.edge(ears + [head], 6)),
            Art.part("Sand Fur", "#F0C58E", ears + [head]),
            Art.part("Inner Ears", "#FFAAB8", innerEars),
            Art.part("Cream Cheeks", "#FFF4DF", cheeks),
            Art.part("Eyes & Nose", "#211815", face),
        ])
    }()

    // G124 Sheep
    private static let sheep = {
        let wool = [
            Art.disc(0, -18, 46), Art.disc(-46, -4, 38), Art.disc(46, -4, 38),
            Art.disc(-36, 30, 34), Art.disc(36, 30, 34), Art.disc(0, 38, 36),
        ]
        let legs = [Art.slab(-28, 66, 9, 20, 5), Art.slab(28, 66, 9, 20, 5)]
        let face = Art.oval(0, 12, 34, 30, 0)
        let ears = [Art.oval(-40, 2, 16, 9, -24), Art.oval(40, 2, 16, 9, 24)]
        let tuft = Art.disc(0, -16, 20)
        let eyes = [Art.disc(-13, 10, 5), Art.disc(13, 10, 5)]
        return Art.icon("Sheep", [
            Art.part("Outline", "#312C2E", Art.edge(wool + legs, 6)),
            Art.part("Hooves", "#48424A", legs),
            Art.part("Fluffy Wool", "#FAF7F0", wool),
            Art.part("Face & Ears", "#635A64", [face] + ears),
            Art.part("Forehead Tuft", "#FFFFFF", [tuft]),
            Art.part("Eyes", "#FFFFFF", eyes),
        ])
    }()

    // G125 Fawn
    private static let fawn = {
        let ears = Art.both([(24, -34), (82, -74), (66, -18), (34, -8)])
        let head = Art.soft([(-46, -6), (-32, -46), (0, -52), (32, -46), (46, -6), (26, 62), (0, 74), (-26, 62)])
        let muzzle = Art.oval(0, 34, 24, 22, 0)
        let spots = [Art.disc(-24, -32, 6), Art.disc(0, -38, 6), Art.disc(24, -32, 6)]
        let face = [Art.disc(-20, 4, 7), Art.disc(20, 4, 7), Art.oval(0, 30, 10, 7, 0)]
        return Art.icon("Fawn", [
            Art.part("Outline", "#3A2114", Art.edge(ears + [head], 6)),
            Art.part("Cinnamon Coat", "#C97F46", ears + [head]),
            Art.part("Cream Muzzle", "#F7E7CE", [muzzle]),
            Art.part("Fawn Spots", "#FFF7EA", spots),
            Art.part("Eyes & Nose", "#1E1512", face),
        ])
    }()

    // G126 Pufferfish
    private static let pufferfish = {
        let spines = Art.spikes([92, 72, 90, 72, 92, 72, 90, 72, 92, 72, 90, 72])
        let body = Art.disc(0, 0, 70)
        let belly = Art.soft([(-64, 18), (0, 26), (64, 18), (52, 56), (0, 68), (-52, 56)])
        let fins = [Art.oval(-68, 4, 14, 20, -24), Art.oval(68, 4, 14, 20, 24)]
        let eyes = [Art.disc(-24, -14, 14), Art.disc(24, -14, 14)]
        let pupils = [Art.disc(-24, -14, 6.5), Art.disc(24, -14, 6.5), Art.oval(0, 12, 10, 7, 0)]
        return Art.icon("Pufferfish", [
            Art.part("Outline", "#3A2914", Art.edge([spines] + fins, 5)),
            Art.part("Spiky Body", "#F0B949", [spines, body] + fins),
            Art.part("Cream Belly", "#FFF6DC", [belly]),
            Art.part("Wide Eyes", "#FFFFFF", eyes),
            Art.part("Pupils & Mouth", "#1D1B24", pupils),
        ])
    }()

    // G127 Ladybug
    private static let ladybug = {
        let head = Art.disc(0, -54, 30)
        let shell = Art.oval(0, 14, 70, 68, 0)
        let antennae = [Art.bar(-12, -74, -26, -94, 4), Art.bar(12, -74, 26, -94, 4)]
        let spots = [
            Art.bar(0, -48, 0, 82, 4),
            Art.disc(-34, -8, 12), Art.disc(34, -8, 12),
            Art.disc(-42, 28, 11), Art.disc(42, 28, 11),
            Art.disc(-20, 54, 10), Art.disc(20, 54, 10),
        ]
        let eyes = [Art.disc(-11, -60, 5.5), Art.disc(11, -60, 5.5)]
        return Art.icon("Ladybug", [
            Art.part("Outline", "#1A1418", Art.edge([head, shell] + antennae, 6)),
            Art.part("Head & Antennae", "#242228", [head] + antennae),
            Art.part("Scarlet Shell", "#E82C3E", [shell]),
            Art.part("Black Spots", "#1D1B22", spots),
            Art.part("Eye Dots", "#FFFFFF", eyes),
        ])
    }()

    // G128 Dragonfly
    private static let dragonfly = {
        let upperWings = Art.both([(8, -28), (88, -56), (92, -26), (12, -10)])
        let lowerWings = Art.both([(8, -4), (82, 6), (76, 30), (8, 10)])
        let thorax = Art.oval(0, -18, 16, 26, 0)
        let tail = Art.capsule(0, 2, 92, 7)
        let head = Art.disc(0, -50, 16)
        let eyes = [Art.disc(-11, -54, 8), Art.disc(11, -54, 8)]
        return Art.icon("Dragonfly", [
            Art.part("Outline", "#122938", Art.edge(upperWings + lowerWings + [head, thorax, tail], 5)),
            Art.part("Gossamer Wings", "#A8F0FF", upperWings + lowerWings, opacity: 0.85),
            Art.part("Teal Body", "#1CB5A8", [head, thorax, tail]),
            Art.part("Tail Stripes", "#115C68", [Art.slab(0, 26, 7, 4, 2), Art.slab(0, 48, 7, 4, 2), Art.slab(0, 70, 6, 4, 2)]),
            Art.part("Jewel Eyes", "#FFE066", eyes),
        ])
    }()

    // G129 Firebird Chick
    private static let firebirdChick = {
        let tail = Art.soft([(36, 10), (92, -32), (82, 22), (48, 48)])
        let crest = [Art.flame(42, 16, y: -56), Art.poly([(-18, -48), (-34, -82), (-4, -58)])]
        let body = Art.oval(-6, 14, 58, 56, 0)
        let belly = Art.oval(-12, 28, 36, 32, 0)
        let wing = Art.soft([(-2, 4), (42, 0), (36, 38), (2, 36)])
        let beak = Art.poly([(-60, 26), (-86, 16), (-62, 6)])
        let eye = Art.disc(-34, 4, 7)
        return Art.icon("Firebird Chick", [
            Art.part("Outline", "#3D130E", Art.edge([body, tail, beak] + crest, 5)),
            Art.part("Flame Plume", "#FF4B2B", [tail] + crest),
            Art.part("Golden Body", "#FFB830", [body]),
            Art.part("Sunny Belly", "#FFF099", [belly]),
            Art.part("Crimson Wing", "#F05E23", [wing, beak]),
            Art.part("Bright Eye", "#1D161A", [eye]),
        ])
    }()

    // G130 Long Eastern Dragon
    private static let longEasternDragon = {
        let body = Art.soft([
            (-74, -44), (-22, -62), (24, -22), (48, 22), (84, 14),
            (72, 48), (24, 56), (-10, 14), (-46, -12), (-82, -14),
        ])
        let head = Art.soft([(-86, -44), (-52, -68), (-28, -44), (-52, -20)])
        let mane = [
            Art.poly([(-48, -62), (-32, -92), (-22, -56)]),
            Art.poly([(-22, -56), (-2, -84), (4, -44)]),
            Art.poly([(72, 16), (96, -6), (92, 34)]),
        ]
        let antlers = [Art.bar(-54, -64, -70, -90, 3.5), Art.bar(-42, -64, -48, -92, 3.5)]
        let belly = Art.soft([(-42, -28), (-6, -4), (24, 34), (58, 34), (44, 44), (10, 38), (-24, 4)])
        let pearl = Art.disc(-78, 28, 16)
        return Art.icon("Long Eastern Dragon", [
            Art.part("Outline", "#102B20", Art.edge([body, head, pearl] + mane, 5)),
            Art.part("Emerald Scales", "#23A876", [body, head]),
            Art.part("Crimson Mane", "#E63E4D", mane),
            Art.part("Golden Antlers", "#F6C948", antlers + [belly]),
            Art.part("Sky Pearl", "#A6F4FF", [pearl]),
            Art.part("Dragon Eye", "#FFE866", [Art.disc(-60, -44, 5.5)]),
        ])
    }()
}
