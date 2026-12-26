import CoreGraphics
import Foundation

// MARK: - 20h Bounce Guides Batch 1 — Part 1: Warriors (G1–G15), Mecha (G16–G28), Magical Girl (G29–G43)

private typealias Art = KaraokeIconArt

/// Categories for the 90 Bounce Guides Batch 1 (`G1`–`G90`, CC0 original art, named parts for per-part color customization).
/// Kept separate from `19q`/`19w`/`19x` guide enums so all 146 earlier icons stay untouched.
public enum KaraokeGuidePackBatch1Theme: String, CaseIterable, Sendable {
    case warriors
    case mecha
    case magicalGirl
    case yokaiGothic
    case schoolSummer
    case sportsTravel

    public var title: String {
        switch self {
        case .warriors: "Warriors"
        case .mecha: "Mecha"
        case .magicalGirl: "Magical Girl"
        case .yokaiGothic: "Yokai & Gothic"
        case .schoolSummer: "School & Summer"
        case .sportsTravel: "Sports & Travel"
        }
    }

    public var icons: [CompositeVectorIcon] {
        switch self {
        case .warriors: GuidePackBatch1Part1.warriors
        case .mecha: GuidePackBatch1Part1.mecha
        case .magicalGirl: GuidePackBatch1Part1.magicalGirl
        case .yokaiGothic: GuidePackBatch1Part2.yokaiGothic
        case .schoolSummer: GuidePackBatch1Part2.schoolSummer
        case .sportsTravel: GuidePackBatch1Part2.sportsTravel
        }
    }
}

extension CompositeVectorIcon {
    /// 15 Warriors bounce guides (`G1`–`G15`, named parts, `3...12` layers, `<= 400` vertices).
    public static let warriorsBounceGuides: [CompositeVectorIcon] = GuidePackBatch1Part1.warriors
    /// 13 Mecha bounce guides (`G16`–`G28`, named parts, `3...12` layers, `<= 400` vertices).
    public static let mechaPackBounceGuides: [CompositeVectorIcon] = GuidePackBatch1Part1.mecha
    /// 15 Magical Girl bounce guides (`G29`–`G43`, named parts, `3...12` layers, `<= 400` vertices).
    public static let magicalGirlBounceGuides: [CompositeVectorIcon] = GuidePackBatch1Part1.magicalGirl
    /// 14 Yokai & Gothic bounce guides (`G44`–`G57`, named parts, `3...12` layers, `<= 400` vertices).
    public static let yokaiGothicBounceGuides: [CompositeVectorIcon] = GuidePackBatch1Part2.yokaiGothic
    /// 18 School & Summer bounce guides (`G58`–`G75`, named parts, `3...12` layers, `<= 400` vertices).
    public static let schoolSummerBounceGuides: [CompositeVectorIcon] = GuidePackBatch1Part2.schoolSummer
    /// 15 Sports & Travel bounce guides (`G76`–`G90`, named parts, `3...12` layers, `<= 400` vertices).
    public static let sportsTravelBounceGuides: [CompositeVectorIcon] = GuidePackBatch1Part2.sportsTravel
    /// All 90 `20h` Bounce Guides Batch 1 (`G1`–`G90`) across 6 thematic packs.
    public static let guidePackBatch1BounceGuides: [CompositeVectorIcon] =
        KaraokeGuidePackBatch1Theme.allCases.flatMap(\.icons)
}

enum GuidePackBatch1Part1 {
    // MARK: - Warriors (15 — G1–G15)

    static let warriors: [CompositeVectorIcon] = [
        sheathedKatana,
        sickleAndChain,
        warPaddle,
        samuraiHelmet,
        oniMask,
        ironClub,
        boxingGlove,
        blackBelt,
        woodenSword,
        bandagedFist,
        ninjaScroll,
        smokeBomb,
        greatShield,
        handDrum,
        strawSandal,
    ]

    // G1 Sheathed Katana
    private static let sheathedKatana = {
        let saya = Art.soft([(-86, 56), (-20, 12), (42, -32), (34, -44), (-28, -2), (-94, 42)])
        let hilt = Art.poly([(44, -36), (86, -68), (78, -78), (36, -46)])
        let guardPlate = Art.oval(38, -40, 10, 22, -38)
        let cord = Art.soft([(-18, 12), (-32, 34), (-6, 42), (-20, 24), (-4, 4)])
        let wraps = [
            Art.bar(48, -46, 56, -54, 3),
            Art.bar(60, -55, 68, -63, 3),
            Art.bar(72, -64, 80, -72, 3),
        ]
        return Art.icon("Sheathed Katana", [
            Art.part("Outline", "#1A1822", Art.edge([saya, hilt, guardPlate, cord], 6)),
            Art.part("Scabbard", "#26283A", [saya]),
            Art.part("Sword Guard", "#E5B43B", [guardPlate, Art.poly([(24, -22), (38, -32), (32, -40), (18, -30)])]),
            Art.part("Hilt Wrap", "#B82A3B", [hilt]),
            Art.part("Diamond Braid", "#F2E6D0", wraps),
            Art.part("Cord Tie", "#D93848", [cord]),
        ])
    }()

    // G2 Sickle and Chain
    private static let sickleAndChain = {
        let handle = Art.bar(-54, -48, -54, 72, 9)
        let blade = Art.soft([(-52, -52), (-4, -84), (58, -68), (84, -26), (52, -44), (4, -52), (-44, -28)])
        let chain = [
            Art.oval(-30, 62, 12, 7, 18),
            Art.oval(-6, 70, 12, 7, 8),
            Art.oval(18, 66, 12, 7, -18),
            Art.oval(40, 52, 12, 7, -36),
        ]
        let weight = Art.disc(62, 32, 22)
        return Art.icon("Sickle and Chain", [
            Art.part("Outline", "#1B1E28", Art.edge([handle, blade, weight] + chain, 6)),
            Art.part("Wood Handle", "#7C4E2C", [handle]),
            Art.part("Sickle Blade", "#A5B2C6", [blade]),
            Art.part("Blade Edge", "#E6EEF8", [Art.soft([(-44, -48), (-2, -74), (50, -62), (72, -34), (48, -50), (0, -60)])]),
            Art.part("Iron Chain", "#566070", chain),
            Art.part("Chain Weight", "#3B4352", [weight, Art.disc(56, 26, 6)]),
        ])
    }()

    // G3 War Paddle
    private static let warPaddle = {
        let paddle = Art.soft([(0, -88), (54, -82), (82, -44), (66, 14), (24, 34), (-24, 34), (-66, 14), (-82, -44), (-54, -82)])
        let handle = Art.slab(0, 60, 10, 32, 5)
        let inner = Art.soft([(0, -74), (44, -68), (68, -38), (54, 6), (18, 22), (-18, 22), (-54, 6), (-68, -38), (-44, -68)])
        let tassel = Art.poly([(-10, 78), (10, 78), (18, 96), (-18, 96)])
        return Art.icon("War Paddle", [
            Art.part("Outline", "#24171A", Art.edge([paddle, handle, tassel], 6)),
            Art.part("Rim Trim", "#D9A438", [paddle]),
            Art.part("Paddle Body", "#32283A", [inner]),
            Art.part("Crest Sun", "#D93232", [Art.disc(0, -28, 26)]),
            Art.part("Handle", "#6B3F24", [handle]),
            Art.part("Cord Tassel", "#E54B4B", [tassel, Art.disc(0, 78, 8)]),
        ])
    }()

    // G4 Samurai Helmet
    private static let samuraiHelmet = {
        let bowl = Art.soft([(-62, 6), (-56, -44), (0, -66), (56, -44), (62, 6), (0, 14)])
        let neck = Art.poly([(-86, 56), (-64, 4), (64, 4), (86, 56), (48, 74), (-48, 74)])
        let crestL = Art.soft([(-6, -24), (-44, -40), (-78, -90), (-36, -64), (-8, -38)])
        let crestR = Art.soft([(6, -24), (44, -40), (78, -90), (36, -64), (8, -38)])
        let visor = Art.poly([(-58, 6), (58, 6), (50, 22), (-50, 22)])
        return Art.icon("Samurai Helmet", [
            Art.part("Outline", "#1A1822", Art.edge([bowl, neck, crestL, crestR], 6)),
            Art.part("Neck Plates", "#2C354C", [neck]),
            Art.part("Helmet Bowl", "#3E4A66", [bowl]),
            Art.part("Visor Brim", "#8C2230", [visor, Art.bar(-72, 34, 72, 34, 4), Art.bar(-78, 52, 78, 52, 4)]),
            Art.part("Gold Crest", "#F2C144", [crestL, crestR, Art.disc(0, -28, 12)]),
            Art.part("Plate Rivets", "#DCE4F2", [Art.disc(-30, -34, 4), Art.disc(0, -44, 4), Art.disc(30, -34, 4)]),
        ])
    }()

    // G5 Oni Mask
    private static let oniMask = {
        let face = Art.soft([(-68, -26), (-56, -62), (0, -72), (56, -62), (68, -26), (56, 46), (26, 78), (-26, 78), (-56, 46)])
        let horns = Art.both([(24, -56), (52, -96), (56, -54)])
        let brows = Art.both([(8, -20), (48, -36), (54, -22), (10, -8)])
        let eyes = Art.both([(14, -6), (42, -12), (40, 8), (16, 10)])
        let mouth = Art.poly([(-38, 34), (38, 34), (30, 62), (-30, 62)])
        let fangs = Art.both([(14, 34), (24, 58), (32, 34)]) + Art.both([(6, 62), (12, 44), (18, 62)])
        return Art.icon("Oni Mask", [
            Art.part("Outline", "#241016", Art.edge([face] + horns, 6)),
            Art.part("Mask Face", "#D42D39", [face]),
            Art.part("Ivory Horns", "#F5E9CE", horns),
            Art.part("Brow Ridge", "#2C1824", brows + [mouth]),
            Art.part("Fierce Eyes", "#FFD147", eyes),
            Art.part("Fangs", "#FFF8EC", fangs),
        ])
    }()

    // G6 Iron Club
    private static let ironClub = {
        let shaft = Art.poly([(-14, 86), (-26, -78), (26, -78), (14, 86)])
        let cap = Art.slab(0, -82, 24, 10, 6)
        let grip = Art.slab(0, 66, 16, 22, 5)
        let bands = [Art.slab(0, 36, 20, 6, 3), Art.slab(0, -56, 26, 6, 3)]
        let studs = [
            Art.disc(-12, -34, 6), Art.disc(12, -34, 6),
            Art.disc(0, -14, 6),
            Art.disc(-11, 6, 6), Art.disc(11, 6, 6),
            Art.disc(0, 22, 5),
        ]
        return Art.icon("Iron Club", [
            Art.part("Outline", "#171A24", Art.edge([shaft, cap, grip], 6)),
            Art.part("Club Shaft", "#475064", [shaft, cap]),
            Art.part("Iron Bands", "#2A303E", bands),
            Art.part("Grip Wrap", "#8C3B2B", [grip]),
            Art.part("Metal Studs", "#C5D0E0", studs),
            Art.part("Steel Shine", "#E8EFFA", [Art.bar(-11, -68, -6, 26, 3)], opacity: 0.65),
        ], turn: 28)
    }()

    // G7 Boxing Glove
    private static let boxingGlove = {
        let body = Art.soft([(-64, -14), (-52, -74), (10, -82), (66, -54), (66, 16), (34, 42), (-46, 42)])
        let thumb = Art.soft([(-52, 8), (-82, -10), (-78, 28), (-42, 36)])
        let cuff = Art.slab(-4, 62, 42, 22, 8)
        let laces = [Art.bar(-22, 54, 14, 54, 3), Art.bar(-20, 64, 12, 64, 3), Art.bar(-18, 74, 10, 74, 3)]
        return Art.icon("Boxing Glove", [
            Art.part("Outline", "#2B1016", Art.edge([body, thumb, cuff], 6)),
            Art.part("Glove Body", "#D92B3A", [body]),
            Art.part("Thumb Pad", "#B81F2D", [thumb]),
            Art.part("Wrist Cuff", "#F5F2EB", [cuff]),
            Art.part("Cuff Laces", "#C8C2B8", laces),
            Art.part("Leather Shine", "#FF9EA8", [Art.oval(14, -46, 24, 11, 22)], opacity: 0.72),
        ])
    }()

    // G8 Black Belt
    private static let blackBelt = {
        let band = Art.slab(0, -18, 86, 22, 10)
        let tailL = Art.poly([(-18, -4), (-64, 72), (-36, 86), (4, 8)])
        let tailR = Art.poly([(18, -4), (64, 72), (36, 86), (-4, 8)])
        let knot = Art.slab(0, -12, 24, 20, 8)
        let stripes = [
            Art.bar(-54, 58, -32, 69, 4),
            Art.bar(54, 58, 32, 69, 4),
        ]
        return Art.icon("Black Belt", [
            Art.part("Outline", "#121318", Art.edge([band, tailL, tailR, knot], 6)),
            Art.part("Belt Loop", "#2A2D36", [band]),
            Art.part("Hanging Tails", "#353944", [tailL, tailR]),
            Art.part("Center Knot", "#1F222A", [knot]),
            Art.part("Rank Stripes", "#E03838", stripes),
            Art.part("Weave Highlight", "#646B7D", [Art.bar(-66, -24, 66, -24, 3), Art.bar(-12, -16, 12, -16, 3)], opacity: 0.65),
        ])
    }()

    // G9 Wooden Sword
    private static let woodenSword = {
        let blade = Art.soft([(-8, 22), (-12, -40), (-2, -92), (14, -84), (14, -36), (10, 22)])
        let handle = Art.poly([(-9, 28), (9, 28), (11, 90), (-11, 90)])
        let guardRing = Art.slab(0, 25, 22, 7, 4)
        let bevel = Art.poly([(2, -84), (10, -78), (10, 18), (2, 18)])
        let grain = [Art.bar(-3, 42, -3, 78, 2), Art.bar(4, 36, 4, 82, 2)]
        return Art.icon("Wooden Sword", [
            Art.part("Outline", "#2E1C10", Art.edge([blade, handle, guardRing], 6)),
            Art.part("Oak Blade", "#C98D4B", [blade]),
            Art.part("Blade Bevel", "#E5B475", [bevel]),
            Art.part("Wood Guard", "#5E3A22", [guardRing]),
            Art.part("Handle Grip", "#A66E38", [handle]),
            Art.part("Wood Grain", "#784C24", grain),
        ], turn: 34)
    }()

    // G10 Bandaged Fist
    private static let bandagedFist = {
        let palm = Art.slab(0, 4, 64, 54, 22)
        let wrist = Art.slab(-4, 64, 38, 24, 8)
        let thumb = Art.slab(-48, 22, 24, 16, 10)
        let wraps = [
            Art.bar(-54, -22, 54, 4, 6),
            Art.bar(-54, 14, 54, -10, 6),
            Art.bar(-34, 58, 28, 72, 6),
        ]
        let knuckles = [Art.disc(-36, -34, 14), Art.disc(-12, -38, 14), Art.disc(12, -38, 14), Art.disc(36, -34, 14)]
        return Art.icon("Bandaged Fist", [
            Art.part("Outline", "#24222B", Art.edge([palm, wrist, thumb] + knuckles, 6)),
            Art.part("Fist Silhouette", "#E6D9C6", [palm, wrist] + knuckles),
            Art.part("Linen Wraps", "#F8F4EC", wraps + [thumb]),
            Art.part("Wrap Shadows", "#B8AC9B", [Art.bar(-44, -22, 44, -22, 3), Art.bar(-36, 48, 28, 48, 3)]),
            Art.part("Action Glint", "#FFD447", [Art.star(4, 20, 7, x: 56, y: -56)]),
        ])
    }()

    // G11 Ninja Scroll
    private static let ninjaScroll = {
        let paper = Art.slab(0, 0, 56, 74, 4)
        let rollers = [Art.slab(0, -76, 72, 11, 6), Art.slab(0, 76, 72, 11, 6)]
        let caps = [
            Art.slab(-74, -76, 9, 13, 4), Art.slab(74, -76, 9, 13, 4),
            Art.slab(-74, 76, 9, 13, 4), Art.slab(74, 76, 9, 13, 4),
        ]
        let ink = [
            Art.bar(-28, -36, 28, -36, 4),
            Art.bar(0, -48, 0, 36, 4),
            Art.bar(-22, -6, 24, -10, 4),
            Art.bar(-18, 22, 22, 18, 4),
        ]
        let ribbon = Art.poly([(44, -64), (66, -42), (56, -32), (44, -46)])
        return Art.icon("Ninja Scroll", [
            Art.part("Outline", "#231B1A", Art.edge([paper, ribbon] + rollers + caps, 5)),
            Art.part("Parchment", "#F4E8CC", [paper]),
            Art.part("Wood Rollers", "#5E3826", rollers),
            Art.part("Gold Endcaps", "#E6B43E", caps),
            Art.part("Ink Marks", "#242228", ink),
            Art.part("Tie Ribbon", "#CC2E3E", [ribbon]),
        ], turn: -10)
    }()

    // G12 Smoke Bomb
    private static let smokeBomb = {
        let sphere = Art.disc(0, 14, 66)
        let collar = Art.slab(0, -52, 24, 10, 4)
        let fuse = Art.soft([(0, -60), (6, -80), (26, -86), (34, -74), (20, -72), (10, -60)])
        let spark = Art.star(6, 28, 11, x: 40, y: -72)
        return Art.icon("Smoke Bomb", [
            Art.part("Outline", "#151822", Art.edge([sphere, collar, fuse], 6)),
            Art.part("Bomb Sphere", "#2D3345", [sphere]),
            Art.part("Collar Rim", "#59637A", [collar]),
            Art.part("Braided Fuse", "#C9A66B", [fuse]),
            Art.part("Spark Burst", "#FF9829", [spark, Art.star(4, 14, 5, x: 40, y: -72)]),
            Art.part("Sphere Glint", "#8A97B5", [Art.oval(-26, -12, 18, 9, -40)], opacity: 0.7),
        ])
    }()

    // G13 Great Shield
    private static let greatShield = {
        let outer = Art.poly([(-72, -78), (72, -78), (68, 12), (0, 88), (-68, 12)])
        let inner = Art.poly([(-58, -64), (58, -64), (54, 8), (0, 72), (-54, 8)])
        let cross = [
            Art.poly([(-10, -64), (10, -64), (10, 68), (-10, 68)]),
            Art.poly([(-56, -20), (56, -20), (56, 0), (-56, 0)]),
        ]
        let rivets = [Art.disc(-60, -66, 4), Art.disc(60, -66, 4), Art.disc(-54, 8, 4), Art.disc(54, 8, 4)]
        return Art.icon("Great Shield", [
            Art.part("Outline", "#192030", Art.edge([outer], 6)),
            Art.part("Steel Rim", "#B8C4D6", [outer]),
            Art.part("Shield Face", "#294D94", [inner]),
            Art.part("Gold Cross", "#F0BE42", cross),
            Art.part("Rim Rivets", "#EEF4FC", rivets),
            Art.part("Metal Shine", "#FFFFFF", [Art.poly([(-52, -58), (-14, -58), (-14, 24), (-48, 4)])], opacity: 0.25),
        ])
    }()

    // G14 Hand Drum
    private static let handDrum = {
        let body = Art.soft([(-40, -56), (40, -56), (18, 0), (40, 56), (-40, 56), (-18, 0)])
        let topHead = Art.oval(0, -62, 58, 18, 0)
        let botHead = Art.oval(0, 62, 58, 18, 0)
        let cords = [
            Art.bar(-44, -52, -26, 52, 4),
            Art.bar(44, -52, 26, 52, 4),
            Art.bar(-18, -52, 18, 52, 4),
            Art.bar(18, -52, -18, 52, 4),
        ]
        return Art.icon("Hand Drum", [
            Art.part("Outline", "#241318", Art.edge([body, topHead, botHead], 6)),
            Art.part("Drum Shell", "#2C242E", [body]),
            Art.part("Drumheads", "#F5E9CE", [topHead, botHead]),
            Art.part("Tension Cords", "#D93A2B", cords),
            Art.part("Center Knot", "#F2A83B", [Art.slab(0, 0, 26, 9, 5)]),
            Art.part("Lacquer Glint", "#FFF7E6", [Art.oval(-18, -64, 16, 5, 0)], opacity: 0.7),
        ])
    }()

    // G15 Straw Sandal
    private static let strawSandal = {
        let sole = Art.slab(0, 0, 44, 84, 34)
        let inner = Art.slab(0, 0, 34, 72, 26)
        let ribs = [-46.0, -24, -2, 20, 42].map { Art.bar(-30, $0, 30, $0, 3) }
        let straps = [
            Art.bar(0, -56, -34, -4, 6),
            Art.bar(0, -56, 34, -4, 6),
            Art.bar(-34, 48, 34, 48, 5),
        ]
        let loops = [Art.disc(-42, 42, 8), Art.disc(42, 42, 8)]
        return Art.icon("Straw Sandal", [
            Art.part("Outline", "#3A2816", Art.edge([sole] + loops, 6)),
            Art.part("Straw Sole", "#E3BA68", [sole]),
            Art.part("Sole Inner", "#F2D28B", [inner]),
            Art.part("Woven Ribs", "#B8883B", ribs),
            Art.part("Indigo Straps", "#2B4C8C", straps + loops),
        ], turn: -12)
    }()

    // MARK: - Mecha (13 — G16–G28)

    static let mecha: [CompositeVectorIcon] = [
        drillCone,
        homingMissile,
        starFighter,
        rocketFist,
        cogwheel,
        satellite,
        spaceColony,
        reactorCore,
        warningBeacon,
        batteryCell,
        wedgeDrone,
        entryPod,
        foldingCube,
    ]

    // G16 Drill Cone
    private static let drillCone = {
        let cone = Art.poly([(0, -90), (54, 52), (-54, 52)])
        let base = Art.slab(0, 68, 62, 18, 7)
        let flutes = [
            Art.poly([(-14, -48), (18, -56), (22, -40), (-18, -32)]),
            Art.poly([(-30, -10), (32, -22), (38, -4), (-34, 8)]),
            Art.poly([(-44, 28), (46, 14), (52, 34), (-48, 46)]),
        ]
        return Art.icon("Drill Cone", [
            Art.part("Outline", "#1A202E", Art.edge([cone, base], 6)),
            Art.part("Drill Body", "#8A98AE", [cone]),
            Art.part("Spiral Flutes", "#D4DFEE", flutes),
            Art.part("Collar Base", "#3C465C", [base]),
            Art.part("Drive Core", "#38E09B", [Art.slab(0, 68, 34, 6, 3)]),
            Art.part("Edge Glint", "#FFFFFF", [Art.poly([(0, -80), (6, -64), (-22, 44), (-30, 44)])], opacity: 0.5),
        ])
    }()

    // G17 Homing Missile
    private static let homingMissile = {
        let body = Art.poly([(-18, -38), (18, -38), (18, 52), (-18, 52)])
        let nose = Art.soft([(-18, -36), (-14, -68), (0, -90), (14, -68), (18, -36)])
        let fins = Art.both([(16, 16), (44, 48), (44, 64), (16, 52)])
        let flame = Art.poly([(-12, 54), (12, 54), (0, 92)])
        return Art.icon("Homing Missile", [
            Art.part("Outline", "#1B1E2B", Art.edge([body, nose, flame] + fins, 6)),
            Art.part("Thruster Flame", "#FF9A2E", [flame, Art.poly([(-6, 54), (6, 54), (0, 76)])]),
            Art.part("Missile Body", "#EBF0F7", [body]),
            Art.part("Nose Cone", "#E03846", [nose]),
            Art.part("Tail Fins", "#43506B", fins),
            Art.part("Hull Stripe", "#E03846", [Art.slab(0, -14, 18, 6, 2), Art.slab(0, 28, 18, 5, 2)]),
        ], turn: 38)
    }()

    // G18 Star Fighter
    private static let starFighter = {
        let fuselage = Art.poly([(0, -92), (20, -24), (24, 62), (0, 76), (-24, 62), (-20, -24)])
        let wings = Art.both([(18, -12), (88, 32), (84, 52), (20, 44)])
        let canopy = Art.oval(0, -16, 11, 24, 0)
        let stripes = Art.both([(34, 8), (72, 32), (68, 42), (32, 22)])
        let engines = [Art.slab(-12, 74, 7, 10, 3), Art.slab(12, 74, 7, 10, 3)]
        return Art.icon("Star Fighter", [
            Art.part("Outline", "#161D2E", Art.edge([fuselage] + wings + engines, 6)),
            Art.part("Swept Wings", "#CBD5E4", wings),
            Art.part("Fuselage", "#EEF3FA", [fuselage]),
            Art.part("Wing Stripes", "#2D7FF0", stripes),
            Art.part("Canopy Glass", "#3CE6FF", [canopy]),
            Art.part("Engine Glow", "#FF8C32", engines),
        ])
    }()

    // G19 Rocket Fist
    private static let rocketFist = {
        let exhaust = Art.poly([(-42, 46), (-90, 62), (-68, 40), (-92, 24), (-42, 16)])
        let arm = Art.slab(-14, 30, 32, 24, 8)
        let fist = Art.slab(36, 22, 36, 34, 14)
        let knuckles = [Art.slab(56, 0, 12, 10, 4), Art.slab(56, 22, 12, 10, 4), Art.slab(56, 44, 12, 10, 4)]
        let collar = Art.slab(-34, 30, 10, 28, 4)
        return Art.icon("Rocket Fist", [
            Art.part("Outline", "#1A1E2B", Art.edge([exhaust, arm, fist, collar], 6)),
            Art.part("Rocket Exhaust", "#FF8C24", [exhaust]),
            Art.part("Armor Gauntlet", "#3669C9", [arm, fist]),
            Art.part("Knuckle Plates", "#DCE6F5", knuckles),
            Art.part("Wrist Collar", "#F0C23E", [collar]),
            Art.part("Armor Glint", "#8CD9FF", [Art.bar(-22, 14, 36, 14, 4)], opacity: 0.7),
        ], turn: -12)
    }()

    // G20 Cogwheel
    private static let cogwheel = {
        let teeth = (0..<8).map { i in
            Art.turned([(-14, -90), (14, -90), (18, -66), (-18, -66)], Double(i) * 45)
        }
        let body = [Art.disc(0, 0, 70), Art.disc(0, 0, 26, isHole: true)]
        let inner = [Art.disc(0, 0, 52), Art.disc(0, 0, 34, isHole: true)]
        let bolts = (0..<4).map { i -> Art.Contour in
            let p = Art.point(43, Double(i) * 90 + 45)
            return Art.disc(p.x, p.y, 5)
        }
        return Art.icon("Cogwheel", [
            Art.part("Outline", "#1E2430", Art.edge(teeth + [Art.disc(0, 0, 70)], 5)),
            Art.part("Gear Teeth", "#8C9AB0", teeth + body),
            Art.part("Inner Ring", "#5D697D", inner),
            Art.part("Bolt Pins", "#E2E9F2", bolts),
            Art.part("Steel Glint", "#FFFFFF", [Art.arcBand(0, 0, 62, 54, -55, 15)], opacity: 0.55),
        ])
    }()

    // G21 Satellite
    private static let satellite = {
        let panels = [Art.slab(-64, 0, 28, 46, 5), Art.slab(64, 0, 28, 46, 5)]
        let struts = [Art.bar(-38, 0, 38, 0, 5)]
        let bus = Art.slab(0, 0, 24, 28, 6)
        let dish = Art.slice(26, 210, 330, x: 0, y: -42, isFlat: true)
        let grid = [
            Art.bar(-86, -14, -42, -14, 2), Art.bar(-86, 14, -42, 14, 2),
            Art.bar(42, -14, 86, -14, 2), Art.bar(42, 14, 86, 14, 2),
        ]
        return Art.icon("Satellite", [
            Art.part("Outline", "#161E2E", Art.edge(panels + struts + [bus, dish], 5)),
            Art.part("Solar Panels", "#2454A6", panels),
            Art.part("Panel Grid", "#67A8FF", grid),
            Art.part("Core Bus", "#E6B43C", [bus] + struts),
            Art.part("Radar Dish", "#DDE5F0", [dish]),
            Art.part("Signal Tip", "#4BF0FF", [Art.disc(0, -64, 7)]),
        ], turn: -18)
    }()

    // G22 Space Colony
    private static let spaceColony = {
        let drum = Art.slab(0, 0, 72, 34, 14)
        let capL = Art.oval(-64, 0, 14, 34, 0)
        let capR = Art.oval(64, 0, 14, 34, 0)
        let mirrors = [
            Art.poly([(58, -32), (92, -62), (92, -38), (64, -18)]),
            Art.poly([(58, 32), (92, 62), (92, 38), (64, 18)]),
        ]
        let windows = [
            Art.slab(-6, -12, 42, 6, 3),
            Art.slab(-6, 12, 42, 6, 3),
        ]
        return Art.icon("Space Colony", [
            Art.part("Outline", "#161F30", Art.edge([drum, capL, capR] + mirrors, 5)),
            Art.part("Mirror Panels", "#8FA8C9", mirrors),
            Art.part("Colony Drum", "#CFD8E6", [drum, capR]),
            Art.part("Docking Ring", "#46556E", [capL, Art.disc(-64, 0, 10)]),
            Art.part("Light Windows", "#59E3FF", windows),
            Art.part("Hull Glint", "#FFFFFF", [Art.bar(-50, -24, 42, -24, 3)], opacity: 0.6),
        ], turn: -24)
    }()

    // G23 Reactor Core
    private static let reactorCore = {
        let hex = Art.poly((0..<6).map { Art.point(86, Double($0) * 60 + 30) })
        let arms = [0.0, 90, 180, 270].map { Art.turned([(-10, -82), (10, -82), (7, -42), (-7, -42)], $0) }
        return Art.icon("Reactor Core", [
            Art.part("Outline", "#141D2E", Art.edge([hex], 6)),
            Art.part("Containment Frame", "#3D4C66", [hex]),
            Art.part("Clamp Arms", "#7E90AD", arms),
            Art.part("Plasma Halo", "#20A4FF", [Art.disc(0, 0, 48)]),
            Art.part("Energy Core", "#8DF7FF", [Art.disc(0, 0, 30)]),
            Art.part("Core Spark", "#FFFFFF", [Art.star(4, 24, 8)]),
        ])
    }()

    // G24 Warning Beacon
    private static let warningBeacon = {
        let base = Art.poly([(-68, 76), (-56, 36), (56, 36), (68, 76)])
        let dome = Art.dome(-48, 38, 48)
        let rays = [-52.0, -24, 0, 24, 52].map { Art.spoke($0, 56, 86, 5) }
        let stripes = [-38.0, -8, 22].map { x in Art.poly([(x, 42), (x + 14, 42), (x + 6, 70), (x - 8, 70)]) }
        return Art.icon("Warning Beacon", [
            Art.part("Outline", "#1E1922", Art.edge([base, dome], 6)),
            Art.part("Heavy Base", "#2B303E", [base]),
            Art.part("Hazard Stripes", "#F5C430", stripes),
            Art.part("Beacon Dome", "#E8382B", [dome]),
            Art.part("Reflector Core", "#FFBA42", [Art.slab(0, 4, 16, 26, 6)]),
            Art.part("Flash Rays", "#FFE26A", rays),
        ])
    }()

    // G25 Battery Cell
    private static let batteryCell = {
        let body = Art.slab(0, 8, 52, 72, 12)
        let stud = Art.slab(0, -72, 22, 12, 5)
        let caps = [Art.slab(0, -56, 54, 10, 4), Art.slab(0, 72, 54, 10, 4)]
        let bars = [Art.slab(0, -24, 34, 12, 4), Art.slab(0, 8, 34, 12, 4), Art.slab(0, 40, 34, 12, 4)]
        return Art.icon("Battery Cell", [
            Art.part("Outline", "#18212C", Art.edge([body, stud] + caps, 6)),
            Art.part("Cell Casing", "#263242", [body]),
            Art.part("End Caps", "#9BA9BD", caps),
            Art.part("Terminal Stud", "#D6E0ED", [stud]),
            Art.part("Charge Bars", "#40E088", bars),
            Art.part("Glass Glint", "#FFFFFF", [Art.bar(-34, -40, -34, 52, 3)], opacity: 0.45),
        ])
    }()

    // G26 Wedge Drone
    private static let wedgeDrone = {
        let hull = Art.poly([(0, -84), (84, 56), (26, 44), (0, 72), (-26, 44), (-84, 56)])
        let facet = Art.poly([(0, -68), (58, 38), (0, 26), (-58, 38)])
        let fins = Art.both([(54, 48), (88, 66), (70, 76), (34, 52)])
        return Art.icon("Wedge Drone", [
            Art.part("Outline", "#141926", Art.edge([hull] + fins, 6)),
            Art.part("Wing Stabilizers", "#384660", fins),
            Art.part("Wedge Hull", "#647490", [hull]),
            Art.part("Armor Facet", "#99AAC4", [facet]),
            Art.part("Sensor Eye", "#FF3B54", [Art.disc(0, 4, 18)]),
            Art.part("Sensor Glint", "#FFE0E6", [Art.disc(-6, -2, 6)]),
        ])
    }()

    // G27 Entry Pod
    private static let entryPod = {
        let pod = Art.soft([(0, -86), (48, -36), (68, 36), (44, 68), (-44, 68), (-68, 36), (-48, -36)])
        let shield = Art.soft([(-68, 38), (0, 56), (68, 38), (54, 78), (0, 88), (-54, 78)])
        let fins = Art.both([(24, -68), (52, -88), (44, -46)])
        return Art.icon("Entry Pod", [
            Art.part("Outline", "#1A1E2B", Art.edge([pod, shield] + fins, 6)),
            Art.part("Stabilizer Fins", "#56647E", fins),
            Art.part("Pod Shell", "#DCE3EE", [pod]),
            Art.part("Heat Shield", "#E05A2B", [shield]),
            Art.part("Viewport Slit", "#3CE6FF", [Art.slab(0, -14, 24, 9, 5)]),
            Art.part("Shell Highlight", "#FFFFFF", [Art.oval(-22, -32, 10, 22, 18)], opacity: 0.65),
        ])
    }()

    // G28 Folding Cube
    private static let foldingCube = {
        let top = Art.poly([(0, -86), (76, -42), (0, 2), (-76, -42)])
        let left = Art.poly([(-76, -42), (0, 2), (0, 86), (-76, 42)])
        let right = Art.poly([(76, -42), (76, 42), (0, 86), (0, 2)])
        let seams = [
            Art.bar(0, -82, 0, 82, 3),
            Art.bar(-72, -40, 0, 2, 3),
            Art.bar(72, -40, 0, 2, 3),
            Art.bar(-38, -20, -38, 62, 2.5),
            Art.bar(38, -20, 38, 62, 2.5),
        ]
        return Art.icon("Folding Cube", [
            Art.part("Outline", "#151A28", Art.edge([top, left, right], 6)),
            Art.part("Top Face", "#70C4FF", [top]),
            Art.part("Left Face", "#3878D4", [left]),
            Art.part("Right Face", "#244D94", [right]),
            Art.part("Circuit Seams", "#A8F7FF", seams),
            Art.part("Center Core", "#FFE066", [Art.disc(0, 2, 11)]),
        ])
    }()

    // MARK: - Magical Girl (15 — G29–G43)

    static let magicalGirl: [CompositeVectorIcon] = [
        mirrorCompact,
        heartLocket,
        bigBow,
        glassSlipper,
        tiara,
        rosebud,
        witchHat,
        broom,
        cauldron,
        grimoire,
        crystalBall,
        hourglass,
        musicBox,
        pocketWatch,
        loveLetter,
    ]

    // G29 Mirror Compact
    private static let mirrorCompact = {
        let caseDisc = Art.disc(0, 4, 78)
        let clasp = Art.slab(0, -76, 20, 10, 5)
        let lid = Art.disc(0, 4, 64)
        let gem = Art.star(5, 36, 16, x: 0, y: 4)
        let pearls = (0..<8).map { i -> Art.Contour in
            let p = Art.point(71, Double(i) * 45, 0, 4)
            return Art.disc(p.x, p.y, 4.5)
        }
        return Art.icon("Mirror Compact", [
            Art.part("Outline", "#5A2444", Art.edge([caseDisc, clasp], 6)),
            Art.part("Gold Case", "#F5C84C", [caseDisc, clasp]),
            Art.part("Rose Lid", "#FF7FB0", [lid]),
            Art.part("Center Gem", "#66E3FF", [gem]),
            Art.part("Pearl Studs", "#FFF5FA", pearls),
            Art.part("Crystal Shine", "#FFFFFF", [Art.star(4, 15, 5, x: -24, y: -22)], opacity: 0.9),
        ])
    }()

    // G30 Heart Locket
    private static let heartLocket = {
        let bail = [Art.disc(0, -76, 16), Art.disc(0, -76, 8, isHole: true)]
        let outer = Art.heart(0, 12, 82, dip: 44)
        let inner = Art.heart(0, 14, 66, dip: 44)
        let keyhole = [Art.disc(0, 8, 9), Art.poly([(-4, 12), (4, 12), (7, 30), (-7, 30)])]
        return Art.icon("Heart Locket", [
            Art.part("Outline", "#5A2038", Art.edge([outer, Art.disc(0, -76, 16)], 6)),
            Art.part("Top Bail", "#F2C144", bail),
            Art.part("Gold Frame", "#FFD25E", [outer]),
            Art.part("Heart Enamel", "#E8386D", [inner]),
            Art.part("Keyhole Crest", "#FFE799", keyhole),
            Art.part("Enamel Glint", "#FFD6E5", [Art.oval(-26, -12, 14, 7, -36)], opacity: 0.8),
        ])
    }()

    // G31 Big Bow
    private static let bigBow = {
        let loops = Art.both([(14, -14), (82, -56), (92, -6), (72, 34), (16, 12)])
        let tails = Art.both([(12, 10), (54, 76), (32, 64), (20, 84), (4, 16)])
        let folds = Art.both([(24, -6), (66, -24), (62, 6), (22, 4)])
        let knot = Art.slab(0, -2, 18, 22, 10)
        return Art.icon("Big Bow", [
            Art.part("Outline", "#541936", Art.edge(loops + tails + [knot], 6)),
            Art.part("Ribbon Tails", "#E03D78", tails),
            Art.part("Bow Loops", "#FF669E", loops),
            Art.part("Inner Folds", "#C42962", folds),
            Art.part("Center Knot", "#FF85B3", [knot]),
            Art.part("Satin Glint", "#FFE0EC", [Art.oval(-46, -24, 14, 6, -20), Art.oval(46, -24, 14, 6, 20)], opacity: 0.78),
        ])
    }()

    // G32 Glass Slipper
    private static let glassSlipper = {
        let shoe = Art.soft([(-76, -24), (-44, -16), (-14, 14), (42, 22), (82, 46), (72, 66), (12, 64), (-28, 34), (-52, 28), (-56, 66), (-74, 66), (-74, 8)])
        let hollow = Art.soft([(-52, -16), (-22, 6), (22, 22), (-14, 18), (-44, 2)])
        let facet = Art.poly([(-4, 34), (58, 44), (46, 56), (6, 52)])
        return Art.icon("Glass Slipper", [
            Art.part("Outline", "#244A7A", Art.edge([shoe], 6)),
            Art.part("Glass Body", "#9EE8FF", [shoe]),
            Art.part("Inner Hollow", "#5BBDF0", [hollow]),
            Art.part("Heel Facet", "#D6F7FF", [facet, Art.poly([(-68, 26), (-60, 26), (-60, 62), (-68, 62)])]),
            Art.part("Star Sparkle", "#FFFFFF", [Art.star(4, 20, 7, x: 36, y: -12), Art.star(4, 12, 4, x: 64, y: 12)]),
        ])
    }()

    // G33 Tiara
    private static let tiara = {
        let band = Art.arcBand(0, 66, 90, 74, -62, 62)
        let arch = Art.soft([(-72, 22), (-46, -26), (-20, 0), (0, -64), (20, 0), (46, -26), (72, 22), (56, 24), (36, -6), (16, 18), (0, -34), (-16, 18), (-36, -6), (-56, 24)])
        let centerGem = Art.poly([(0, -44), (11, -24), (0, -4), (-11, -24)])
        let sideGems = [Art.disc(-42, -4, 8), Art.disc(42, -4, 8)]
        return Art.icon("Tiara", [
            Art.part("Outline", "#5C3C0C", Art.edge([band, arch], 5)),
            Art.part("Gold Arch", "#F2BE42", [band, arch]),
            Art.part("Center Gem", "#F0386B", [centerGem]),
            Art.part("Side Gems", "#5CC8FF", sideGems),
            Art.part("Metal Glint", "#FFF4C4", [Art.star(4, 16, 5, x: 0, y: -66), Art.disc(-44, -7, 3), Art.disc(44, -7, 3)]),
        ])
    }()

    // G34 Rosebud
    private static let rosebud = {
        let stem = Art.bar(0, 12, 0, 88, 6)
        let leaves = [
            Art.soft([(-4, 52), (-46, 32), (-54, 58), (-22, 70)]),
            Art.soft([(4, 42), (46, 22), (54, 48), (22, 60)]),
        ]
        let petals = Art.soft([(-40, -10), (-34, -58), (0, -82), (34, -58), (40, -10), (18, 22), (-18, 22)])
        let swirl = Art.soft([(-20, -28), (-12, -60), (16, -64), (22, -30), (0, -14)])
        let sepals = Art.both([(4, 24), (36, 12), (44, -4), (20, 2)]) + [Art.poly([(-16, 14), (16, 14), (0, 32)])]
        return Art.icon("Rosebud", [
            Art.part("Outline", "#2E1220", Art.edge([stem, petals] + leaves + sepals, 5)),
            Art.part("Stem and Leaves", "#389456", [stem] + leaves),
            Art.part("Outer Petals", "#D9264E", [petals]),
            Art.part("Inner Swirl", "#FF5C82", [swirl]),
            Art.part("Calyx Sepals", "#4CB86A", sepals),
            Art.part("Petal Highlight", "#FFC2D1", [Art.oval(-14, -44, 8, 16, 12)], opacity: 0.72),
        ], turn: 10)
    }()

    // G35 Witch Hat
    private static let witchHat = {
        let brim = Art.oval(0, 56, 88, 24, 0)
        let crown = Art.soft([(-52, 54), (-34, -14), (-6, -84), (48, -68), (20, -44), (38, 0), (52, 54)])
        let band = Art.slab(0, 42, 48, 11, 5)
        let buckle = [Art.slab(0, 42, 16, 14, 3), Art.slab(0, 42, 8, 6, 2)]
        return Art.icon("Witch Hat", [
            Art.part("Outline", "#1B1328", Art.edge([brim, crown], 6)),
            Art.part("Hat Brim", "#362752", [brim]),
            Art.part("Pointed Crown", "#4B3670", [crown]),
            Art.part("Hat Band", "#B54596", [band]),
            Art.part("Gold Buckle", "#F7C844", [buckle[0]]),
            Art.part("Star Accent", "#FFE680", [Art.star(4, 14, 5, x: 46, y: -66), buckle[1]]),
        ])
    }()

    // G36 Broom
    private static let broom = {
        let handle = Art.bar(-78, -74, 24, 26, 7)
        let bristles = Art.soft([(14, 12), (48, 6), (86, 56), (62, 84), (10, 62), (4, 24)])
        let shade = Art.poly([(24, 28), (74, 58), (58, 76), (18, 48)])
        let band = Art.bar(4, 26, 28, 4, 6)
        return Art.icon("Broom", [
            Art.part("Outline", "#332014", Art.edge([handle, bristles, band], 6)),
            Art.part("Wood Handle", "#8C542B", [handle]),
            Art.part("Straw Bristles", "#E8B94B", [bristles]),
            Art.part("Bristle Shade", "#C48E2C", [shade]),
            Art.part("Binding Band", "#D93B52", [band]),
            Art.part("Magic Spark", "#8CF0FF", [Art.star(4, 18, 6, x: -34, y: -58), Art.star(4, 12, 4, x: 56, y: -12)]),
        ])
    }()

    // G37 Cauldron
    private static let cauldron = {
        let pot = Art.soft([(-64, -22), (-74, 22), (-46, 68), (46, 68), (74, 22), (64, -22)])
        let rim = Art.slab(0, -24, 66, 12, 8)
        let feet = [Art.slab(-42, 72, 12, 12, 5), Art.slab(42, 72, 12, 12, 5)]
        let foam = [Art.disc(-30, -38, 18), Art.disc(0, -44, 22), Art.disc(32, -36, 16)]
        let bubbles = [Art.disc(-18, -74, 10), Art.disc(14, -84, 13), Art.disc(36, -64, 8)]
        return Art.icon("Cauldron", [
            Art.part("Outline", "#171722", Art.edge([pot, rim] + feet + foam, 6)),
            Art.part("Iron Pot", "#343748", [pot] + feet),
            Art.part("Pot Rim", "#4E5369", [rim]),
            Art.part("Potion Foam", "#4CE88A", foam),
            Art.part("Rising Bubbles", "#9CFFC2", bubbles),
            Art.part("Iron Shine", "#868EA8", [Art.oval(-38, 18, 10, 22, 14)], opacity: 0.65),
        ])
    }()

    // G38 Grimoire
    private static let grimoire = {
        let cover = Art.slab(-4, 0, 64, 82, 10)
        let pages = Art.slab(48, 4, 18, 72, 4)
        let spine = Art.slab(-58, 0, 14, 82, 6)
        let clasps = [Art.poly([(-46, -80), (-20, -80), (-46, -54)]), Art.poly([(-46, 80), (-20, 80), (-46, 54)])]
        let seal = [Art.star(6, 30, 14, x: -4, y: -4), Art.disc(-4, -4, 9)]
        let marker = Art.poly([(16, 78), (32, 78), (32, 98), (24, 90), (16, 98)])
        return Art.icon("Grimoire", [
            Art.part("Outline", "#241630", Art.edge([cover, pages, marker], 6)),
            Art.part("Page Edges", "#F5EBD0", [pages]),
            Art.part("Book Cover", "#592E7A", [cover]),
            Art.part("Book Spine", "#3E1E59", [spine]),
            Art.part("Gold Clasps", "#F2C446", clasps + [seal[0]]),
            Art.part("Ribbon Marker", "#E03C64", [marker, seal[1]]),
        ])
    }()

    // G39 Crystal Ball
    private static let crystalBall = {
        let cradle = Art.poly([(-48, 82), (-36, 48), (36, 48), (48, 82)])
        let orb = Art.disc(0, -10, 68)
        let mist = Art.soft([(-38, 6), (-18, -26), (16, -34), (42, -8), (22, 24), (-14, 30)])
        return Art.icon("Crystal Ball", [
            Art.part("Outline", "#241A3A", Art.edge([cradle, orb], 6)),
            Art.part("Gold Cradle", "#E6B23C", [cradle, Art.slab(0, 52, 42, 8, 4)]),
            Art.part("Crystal Orb", "#7094FF", [orb]),
            Art.part("Inner Mist", "#C7A6FF", [mist], opacity: 0.78),
            Art.part("Star Core", "#FFF2B2", [Art.star(4, 24, 8, x: 4, y: -12)]),
            Art.part("Glass Shine", "#FFFFFF", [Art.oval(-28, -36, 18, 9, -38)], opacity: 0.8),
        ])
    }()

    // G40 Hourglass
    private static let hourglass = {
        let caps = [Art.slab(0, -78, 60, 12, 6), Art.slab(0, 78, 60, 12, 6)]
        let pillars = [Art.bar(-44, -68, -44, 68, 5), Art.bar(44, -68, 44, 68, 5)]
        let glass = Art.soft([(-36, -66), (36, -66), (32, -26), (8, 0), (32, 26), (36, 66), (-36, 66), (-32, 26), (-8, 0), (-32, -26)])
        let sand = [
            Art.poly([(-24, -40), (24, -40), (0, -6)]),
            Art.poly([(0, 26), (30, 62), (-30, 62)]),
            Art.bar(0, -6, 0, 32, 2.5),
        ]
        return Art.icon("Hourglass", [
            Art.part("Outline", "#2E2018", Art.edge(caps + pillars + [glass], 5)),
            Art.part("Glass Bulbs", "#D4F2FF", [glass]),
            Art.part("Golden Sand", "#F2B63D", sand),
            Art.part("Side Pillars", "#C9963B", pillars),
            Art.part("Brass Caps", "#E6B84C", caps),
            Art.part("Glass Glint", "#FFFFFF", [Art.bar(-22, -52, -14, -28, 3), Art.bar(-22, 52, -14, 28, 3)], opacity: 0.72),
        ])
    }()

    // G41 Music Box
    private static let musicBox = {
        let box = Art.slab(0, 34, 62, 42, 8)
        let lid = Art.poly([(-62, -6), (-46, -74), (62, -74), (62, -6)])
        let lining = Art.poly([(-50, -14), (-38, -62), (50, -62), (50, -14)])
        let comb = [Art.slab(-4, 24, 34, 14, 4), Art.bar(-26, 24, 22, 24, 3)]
        let key = [Art.bar(60, 36, 80, 36, 4), Art.disc(82, 28, 9), Art.disc(82, 44, 9)]
        return Art.icon("Music Box", [
            Art.part("Outline", "#2E1A22", Art.edge([box, lid] + key, 5)),
            Art.part("Wood Box", "#9E5338", [box]),
            Art.part("Open Lid", "#B86646", [lid]),
            Art.part("Velvet Lining", "#C43B64", [lining]),
            Art.part("Brass Comb", "#F2C446", comb + key),
            Art.part("Music Sparkle", "#FFF099", [Art.star(4, 16, 5, x: 4, y: -38), Art.disc(28, -46, 5)]),
        ])
    }()

    // G42 Pocket Watch
    private static let pocketWatch = {
        let ring = [Art.disc(0, -76, 18), Art.disc(0, -76, 10, isHole: true)]
        let crown = Art.slab(0, -60, 11, 10, 4)
        let outer = Art.disc(0, 10, 72)
        let dial = Art.disc(0, 10, 58)
        let hands = [Art.bar(0, 10, 0, -28, 4), Art.bar(0, 10, 28, 22, 3.5), Art.disc(0, 10, 7)]
        let ticks = [0.0, 90, 180, 270].map { Art.turned([(-3, -52), (3, -52), (3, -40), (-3, -40)], $0, x: 0, y: 10) }
        return Art.icon("Pocket Watch", [
            Art.part("Outline", "#3A2810", Art.edge([outer, crown, Art.disc(0, -76, 18)], 5)),
            Art.part("Crown Ring", "#D9A434", ring + [crown]),
            Art.part("Gold Case", "#F5C84C", [outer]),
            Art.part("Clock Dial", "#FCF6E6", [dial]),
            Art.part("Clock Hands", "#2B2430", hands + ticks),
            Art.part("Crystal Glint", "#FFFFFF", [Art.oval(-22, -16, 16, 7, -36)], opacity: 0.72),
        ])
    }()

    // G43 Love Letter
    private static let loveLetter = {
        let body = Art.slab(0, 4, 82, 56, 8)
        let flap = Art.poly([(-76, -46), (76, -46), (0, 12)])
        let crease = [Art.bar(-74, 54, -18, 8, 3), Art.bar(74, 54, 18, 8, 3)]
        let seal = Art.heart(0, 10, 26, dip: 44)
        return Art.icon("Love Letter", [
            Art.part("Outline", "#4A2436", Art.edge([body], 6)),
            Art.part("Envelope Body", "#FFF7F0", [body]),
            Art.part("Top Flap", "#FFE6EE", [flap]),
            Art.part("Fold Crease", "#E0B8C6", crease),
            Art.part("Heart Seal", "#E83058", [seal]),
            Art.part("Seal Shine", "#FFC7D6", [Art.disc(-7, 2, 4)]),
        ], turn: -8)
    }()
}
