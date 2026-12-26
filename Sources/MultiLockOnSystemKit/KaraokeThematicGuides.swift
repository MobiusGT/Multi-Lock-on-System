import CoreGraphics
import Foundation

// MARK: - 19x 42 Thematic Bounce Guides (Music, Matsuri, Space/Weather, Gaming)

private typealias Art = KaraokeIconArt

/// Categories for the 42 thematic bounce guides (CC0 original art, named parts for per-part color customization).
/// Kept separate from `KaraokeGuideTheme` (`19q`) and `KaraokeFoodAnimalGuideTheme` (`19w`) so earlier guides stay untouched.
public enum KaraokeThematicGuideTheme: String, CaseIterable, Sendable {
    case music
    case matsuri
    case spaceWeather
    case gaming

    public var title: String {
        switch self {
        case .music: "Music & Instruments"
        case .matsuri: "Festival & Matsuri"
        case .spaceWeather: "Space, Sky & Weather"
        case .gaming: "Gaming & Tabletop"
        }
    }

    public var icons: [CompositeVectorIcon] {
        switch self {
        case .music: ThematicGuides.music
        case .matsuri: ThematicGuides.matsuri
        case .spaceWeather: ThematicGuides.spaceWeather
        case .gaming: ThematicGuides.gaming
        }
    }
}

extension CompositeVectorIcon {
    /// 10 Music & Instruments bounce guides (named parts, `3...12` layers, `<= 400` vertices).
    public static let musicBounceGuides: [CompositeVectorIcon] = ThematicGuides.music
    /// 12 Japanese Festival / Matsuri bounce guides (named parts, `3...12` layers, `<= 400` vertices).
    public static let matsuriBounceGuides: [CompositeVectorIcon] = ThematicGuides.matsuri
    /// 10 Space, Sky & Weather bounce guides (named parts, `3...12` layers, `<= 400` vertices).
    public static let spaceWeatherBounceGuides: [CompositeVectorIcon] = ThematicGuides.spaceWeather
    /// 10 Gaming, Arcade & Tabletop bounce guides (named parts, `3...12` layers, `<= 400` vertices).
    public static let gamingBounceGuides: [CompositeVectorIcon] = ThematicGuides.gaming
    /// All 42 `19x` thematic bounce guides across 4 categories.
    public static let thematicBounceGuides: [CompositeVectorIcon] =
        ThematicGuides.music + ThematicGuides.matsuri + ThematicGuides.spaceWeather + ThematicGuides.gaming
}

private enum ThematicGuides {
    // MARK: - Music & Instruments (10)

    static let music: [CompositeVectorIcon] = [
        electricGuitarPick,
        grandPianoKey,
        trebleClef,
        spinningVinylRecord,
        retroCassetteTape,
        studioHeadphones,
        stageMic,
        taikoDrum,
        shamisenBachi,
        twinConcertGlowsticks,
    ]

    private static let electricGuitarPick = {
        let body = Art.soft([
            (0, -86), (62, -80), (84, -36), (64, 24), (24, 72), (0, 92),
            (-24, 72), (-64, 24), (-84, -36), (-62, -80),
        ])
        let inner = Art.soft([
            (0, -70), (48, -64), (66, -28), (48, 20), (0, 72), (-48, 20), (-66, -28), (-48, -64),
        ])
        let bolt = Art.poly([(14, -52), (-22, 4), (-2, 4), (-14, 52), (24, -4), (4, -4)])
        return Art.icon("Electric Guitar Pick", [
            Art.part("Outline", "#24121A", Art.edge([body], 7)),
            Art.part("Pick Body", "#D9264B", [body]),
            Art.part("Bevel Face", "#F24468", [inner]),
            Art.part("Bolt Crest", "#FFD447", [bolt]),
            Art.part("Grip Shine", "#FFF2F5", [Art.oval(-30, -48, 18, 7, -24), Art.bar(-36, -26, 36, -26, 3)], opacity: 0.78),
        ])
    }()

    private static let grandPianoKey = {
        let frame = Art.slab(0, 0, 88, 74, 14)
        let keys = [
            Art.slab(-56, 2, 24, 66, 6),
            Art.slab(0, 2, 24, 66, 6),
            Art.slab(56, 2, 24, 66, 6),
        ]
        let sharps = [
            Art.slab(-28, -22, 14, 42, 4),
            Art.slab(28, -22, 14, 42, 4),
        ]
        let sharpShine = [
            Art.slab(-31, -26, 4, 30, 2),
            Art.slab(25, -26, 4, 30, 2),
        ]
        return Art.icon("Grand Piano Key", [
            Art.part("Outline", "#1A1B24", Art.edge([frame], 7)),
            Art.part("Key Frame", "#2C2E3C", [frame]),
            Art.part("Ivory Keys", "#FCF9F0", keys),
            Art.part("Key Front Shade", "#DDD6C5", [Art.slab(0, 62, 82, 7, 3)]),
            Art.part("Ebony Sharps", "#181A24", sharps),
            Art.part("Key Glint", "#7A849E", sharpShine, opacity: 0.65),
        ])
    }()

    private static let trebleClef = {
        let stem = Art.bar(6, -86, -8, 72, 7)
        let topLoop = Art.soft([(6, -86), (38, -74), (34, -36), (-6, -12), (-14, -26), (18, -44), (20, -64), (4, -72)])
        let belly = Art.soft([
            (2, -16), (48, -6), (56, 28), (24, 54), (-28, 48), (-52, 16), (-36, -22),
            (-16, -12), (-32, 14), (-16, 34), (16, 36), (34, 20), (26, 2), (-2, -2),
        ])
        let curl = Art.disc(-20, 74, 15)
        let accents = [Art.disc(46, -54, 7), Art.star(4, 15, 5, x: -56, y: -44)]
        return Art.icon("Treble Clef", [
            Art.part("Outline", "#24182E", Art.edge([stem, topLoop, belly, curl], 6)),
            Art.part("Clef Stem", "#F2A922", [stem, curl]),
            Art.part("Clef Scroll", "#FFD447", [topLoop, belly]),
            Art.part("Inner Ribbon", "#FF6E7F", [Art.disc(6, 18, 13)]),
            Art.part("Musical Spark", "#FFF4CC", accents),
        ])
    }()

    private static let spinningVinylRecord = {
        let disc = Art.disc(0, 0, 88)
        let grooves = [
            Art.arcBand(0, 0, 76, 71, -55, 25),
            Art.arcBand(0, 0, 62, 57, 125, 205),
            Art.arcBand(0, 0, 48, 44, -35, 35),
        ]
        return Art.icon("Spinning Vinyl Record", [
            Art.part("Outline", "#101218", Art.edge([disc], 6)),
            Art.part("Vinyl Disc", "#1E222E", [disc]),
            Art.part("Groove Sheen", "#5B6A88", grooves, opacity: 0.7),
            Art.part("Center Label", "#E84545", [Art.disc(0, 0, 34)]),
            Art.part("Label Ring", "#FFD25A", Art.ring(24, 5)),
            Art.part("Spindle Hole", "#F5F7FA", [Art.disc(0, 0, 8), Art.oval(-48, -48, 14, 5, -45)], opacity: 0.9),
        ])
    }()

    private static let retroCassetteTape = {
        let shell = Art.slab(0, 0, 88, 58, 10)
        let label = Art.slab(0, -16, 74, 30, 5)
        let window = Art.slab(0, -6, 54, 15, 6)
        let reels = [Art.disc(-28, -6, 12), Art.disc(28, -6, 12)]
        let hubs = [Art.disc(-28, -6, 5), Art.disc(28, -6, 5)]
        let bridge = Art.poly([(-48, 58), (-38, 36), (38, 36), (48, 58)])
        return Art.icon("Retro Cassette Tape", [
            Art.part("Outline", "#181E28", Art.edge([shell], 7)),
            Art.part("Shell Body", "#2D8A94", [shell]),
            Art.part("Label Sticker", "#FFF4DE", [label]),
            Art.part("Label Stripe", "#F25C54", [Art.slab(0, -34, 72, 6, 2)]),
            Art.part("Tape Window", "#1F2430", [window, bridge]),
            Art.part("Tape Reels", "#F2F5FA", reels),
            Art.part("Reel Hubs", "#2B3242", hubs + [Art.disc(-24, 48, 4), Art.disc(24, 48, 4)]),
        ])
    }()

    private static let studioHeadphones = {
        let band = Art.arcBand(0, 10, 84, 66, -78, 78)
        let cups = [Art.slab(-68, 30, 18, 36, 12), Art.slab(68, 30, 18, 36, 12)]
        let pads = [Art.slab(-50, 30, 10, 32, 8), Art.slab(50, 30, 10, 32, 8)]
        let rings = [Art.slab(-74, 30, 5, 22, 3), Art.slab(74, 30, 5, 22, 3)]
        return Art.icon("Studio Headphones", [
            Art.part("Outline", "#161B26", Art.edge([band] + cups + pads, 6)),
            Art.part("Headband", "#343D52", [band]),
            Art.part("Ear Cups", "#4B5670", cups),
            Art.part("Cushions", "#202532", pads),
            Art.part("LED Accent", "#38E4FF", rings),
            Art.part("Band Shine", "#A8B8D8", [Art.arcBand(0, 10, 79, 73, -44, 44)], opacity: 0.72),
        ])
    }()

    private static let stageMic = {
        let head = Art.disc(0, -48, 36)
        let neck = Art.poly([(-18, -18), (18, -18), (12, 84), (-12, 84)])
        let band = Art.slab(0, -48, 38, 6, 3)
        let grilles = [Art.bar(-24, -64, 24, -64, 2.5), Art.bar(-28, -32, 28, -32, 2.5)]
        return Art.icon("Stage Mic", [
            Art.part("Outline", "#151924", Art.edge([head, neck], 7)),
            Art.part("Mic Body", "#2D3548", [neck]),
            Art.part("Mesh Grille", "#AEB9CC", [head]),
            Art.part("Chrome Band", "#EEF3FA", [band, Art.slab(0, 66, 14, 6, 2)]),
            Art.part("Grille Lines", "#647087", grilles + [Art.slab(0, 14, 6, 12, 3)]),
            Art.part("Mic Shine", "#FFFFFF", [Art.oval(-14, -62, 10, 5, -32)], opacity: 0.8),
        ], turn: 28)
    }()

    private static let taikoDrum = {
        let drum = Art.disc(0, 6, 74)
        let head = Art.disc(0, 6, 62)
        let sticks = [Art.bar(-68, -74, 18, -14, 6), Art.bar(68, -74, -18, -14, 6)]
        let tacks = (0..<8).map { idx in
            let pt = Art.point(68, Double(idx) * 45, 0, 6)
            return Art.disc(pt.x, pt.y, 4)
        }
        let crest = (0..<3).map { idx in
            let pt = Art.point(24, Double(idx) * 120, 0, 6)
            return Art.oval(pt.x, pt.y, 14, 9, Double(idx) * 120 + 40)
        }
        return Art.icon("Taiko Drum", [
            Art.part("Outline", "#2B1810", Art.edge([drum] + sticks, 6)),
            Art.part("Bachi Sticks", "#E6B87A", sticks),
            Art.part("Wood Rim", "#9C3F28", [drum]),
            Art.part("Drumhead", "#FFF4DA", [head]),
            Art.part("Rim Tacks", "#E6B83C", tacks),
            Art.part("Tomoe Crest", "#D63232", crest + [Art.disc(0, 6, 10)]),
        ])
    }()

    private static let shamisenBachi = {
        let blade = Art.poly([(-76, -84), (76, -84), (24, 14), (-24, 14)])
        let handle = Art.poly([(-22, 10), (22, 10), (16, 86), (-16, 86)])
        let wrap = Art.slab(0, 50, 19, 24, 4)
        let tip = Art.poly([(-72, -82), (72, -82), (58, -56), (-58, -56)])
        return Art.icon("Shamisen Bachi", [
            Art.part("Outline", "#291812", Art.edge([blade, handle], 7)),
            Art.part("Ivory Body", "#FDF5E0", [blade, handle]),
            Art.part("Tip Grain", "#D89A48", [tip]),
            Art.part("Lacquer Grip", "#C72E3A", [wrap]),
            Art.part("Gold Trim", "#F5C64C", [Art.slab(0, 28, 20, 4, 2), Art.slab(0, 72, 18, 4, 2)]),
            Art.part("Blade Shine", "#FFFFFF", [Art.poly([(-48, -74), (-32, -74), (-10, 4), (-20, 4)])], opacity: 0.65),
        ])
    }()

    private static let twinConcertGlowsticks = {
        let leftRod = Art.bar(-52, -76, 36, 48, 12)
        let leftGrip = Art.bar(30, 40, 56, 78, 13)
        let rightRod = Art.bar(52, -76, -36, 48, 12)
        let rightGrip = Art.bar(-30, 40, -56, 78, 13)
        let leftCore = Art.bar(-48, -70, 28, 38, 5)
        let rightCore = Art.bar(48, -70, -28, 38, 5)
        return Art.icon("Twin Concert Glowsticks", [
            Art.part("Glow Halo", "#7EE8FF", Art.edge([leftRod, rightRod], 10), opacity: 0.36),
            Art.part("Outline", "#1A1B2E", Art.edge([leftRod, leftGrip, rightRod, rightGrip], 6)),
            Art.part("Cyan Tube", "#2CE0FF", [leftRod]),
            Art.part("Magenta Tube", "#FF4FA6", [rightRod]),
            Art.part("Handles", "#2B3044", [leftGrip, rightGrip]),
            Art.part("Bright Cores", "#FFFFFF", [leftCore, rightCore], opacity: 0.9),
        ])
    }()

    // MARK: - Japanese Festival / Matsuri (12)

    static let matsuri: [CompositeVectorIcon] = [
        hanabiFireworkShell,
        foldingFanSensu,
        darumaDoll,
        beckoningCatManekiNeko,
        glassWindChimeFurin,
        goldfishKingyo,
        origamiCrane,
        kakigoriShavedIce,
        toriiCrest,
        chochinPaperLantern,
        autumnMapleLeaf,
        yukidarumaSnowman,
    ]

    private static let hanabiFireworkShell = {
        let outer = (0..<8).map { Art.drop(Double($0) * 45, 36, 92, 10) }
        let mid = (0..<8).map { Art.drop(Double($0) * 45 + 22.5, 24, 68, 8) }
        let sparks = (0..<8).map { idx -> Art.Contour in
            let pt = Art.point(82, Double(idx) * 45 + 22.5)
            return Art.disc(pt.x, pt.y, 5)
        }
        return Art.icon("Hanabi Firework Shell", [
            Art.part("Night Halo", "#182046", [Art.disc(0, 0, 92)], opacity: 0.55),
            Art.part("Outer Petals", "#FF5983", outer),
            Art.part("Gold Burst", "#FFD147", mid),
            Art.part("Aqua Sparks", "#56F0FF", sparks),
            Art.part("Bright Core", "#FFFFFF", [Art.star(8, 28, 12)]),
        ])
    }()

    private static let foldingFanSensu = {
        let canopy = Art.slice(88, -68, 68, x: 0, y: 54)
        let ribs = (-3...3).map { idx -> Art.Contour in
            let tip = Art.point(76, Double(idx) * 20, 0, 54)
            return Art.bar(0, 54, tip.x, tip.y, 2.5)
        }
        let guardSticks = [Art.bar(0, 54, -78, 16, 5), Art.bar(0, 54, 78, 16, 5)]
        return Art.icon("Folding Fan (Sensu)", [
            Art.part("Outline", "#2E1614", Art.edge([canopy] + guardSticks, 6)),
            Art.part("Fan Paper", "#D9323A", [canopy]),
            Art.part("Gold Sun Band", "#F7C948", [Art.disc(0, -2, 22), Art.arcBand(0, 54, 84, 72, -62, 62)]),
            Art.part("Bamboo Ribs", "#E8C078", ribs),
            Art.part("Guard Sticks", "#7A4524", guardSticks),
            Art.part("Pivot Rivet", "#FFE382", [Art.disc(0, 54, 8)]),
        ])
    }()

    private static let darumaDoll = {
        let body = Art.soft([
            (0, -84), (58, -72), (82, -16), (76, 54), (42, 84), (-42, 84), (-76, 54), (-82, -16), (-58, -72),
        ])
        let face = Art.oval(0, -16, 52, 34, 0)
        let brows = [Art.bar(-36, -34, -8, -28, 5), Art.bar(36, -34, 8, -28, 5)]
        let stache = [Art.bar(-32, 6, -6, 0, 4), Art.bar(32, 6, 6, 0, 4)]
        return Art.icon("Daruma Doll", [
            Art.part("Outline", "#2B1111", Art.edge([body], 7)),
            Art.part("Scarlet Body", "#D9262E", [body]),
            Art.part("Face Oval", "#FFEED6", [face]),
            Art.part("Gold Trim", "#F4C244", [Art.slab(0, 52, 42, 14, 6), Art.bar(-54, 34, -36, 68, 4), Art.bar(54, 34, 36, 68, 4)]),
            Art.part("Eye Whites", "#FFFFFF", [Art.disc(-20, -16, 12), Art.disc(20, -16, 12)]),
            Art.part("Brows & Pupil", "#1B1A22", brows + stache + [Art.disc(-20, -16, 7)]),
            Art.part("Lacquer Shine", "#FF8A8A", [Art.oval(-38, -56, 14, 6, -28)], opacity: 0.72),
        ])
    }()

    private static let beckoningCatManekiNeko = {
        let head = Art.oval(0, -24, 56, 46, 0)
        let body = Art.slab(0, 40, 48, 44, 28)
        let ears = [Art.poly([(-48, -48), (-42, -88), (-14, -64)]), Art.poly([(48, -48), (42, -88), (14, -64)])]
        let paw = Art.slab(-58, -2, 16, 28, 12)
        let coin = Art.oval(8, 44, 18, 26, 0)
        return Art.icon("Beckoning Cat (Maneki-neko)", [
            Art.part("Outline", "#261B1A", Art.edge([head, body, paw] + ears, 6)),
            Art.part("Porcelain Body", "#FFFDF8", [head, body, paw] + ears),
            Art.part("Inner Ears", "#FF9EB5", [Art.poly([(-40, -54), (-37, -76), (-22, -62)]), Art.poly([(40, -54), (37, -76), (22, -62)])]),
            Art.part("Calico Patch", "#F28B30", [Art.oval(32, -46, 18, 14, 24)]),
            Art.part("Red Collar", "#E0323E", [Art.slab(0, 14, 44, 9, 5)]),
            Art.part("Gold Koban", "#FFD147", [coin, Art.disc(0, 22, 9)]),
            Art.part("Happy Face", "#241E20", [Art.arcBand(-22, -22, 11, 7, -50, 50), Art.arcBand(22, -22, 11, 7, -50, 50), Art.disc(0, -12, 4)]),
        ])
    }()

    private static let glassWindChimeFurin = {
        let dome = Art.dome(-80, -4, 58)
        let strip = Art.poly([(-14, 22), (18, 22), (24, 88), (-8, 88)])
        let cord = Art.bar(0, -92, 0, 24, 2.5)
        let petal = [Art.oval(-22, -36, 16, 9, -24), Art.oval(18, -44, 14, 8, 22)]
        return Art.icon("Glass Wind Chime (Furin)", [
            Art.part("Outline", "#1A3248", Art.edge([dome, strip], 6)),
            Art.part("Cord & Clapper", "#D49B38", [cord, Art.disc(0, 2, 10)]),
            Art.part("Glass Dome", "#9EE8FF", [dome], opacity: 0.85),
            Art.part("Painted Motifs", "#F04E5E", petal),
            Art.part("Tanzaku Paper", "#FFF8E8", [strip]),
            Art.part("Paper Trim & Glint", "#E84B5C", [Art.slab(6, 76, 14, 5, 2), Art.oval(-28, -56, 12, 5, -34)]),
        ])
    }()

    private static let goldfishKingyo = {
        let body = Art.oval(-12, 0, 52, 40, -6)
        let tailTop = Art.soft([(26, -6), (78, -56), (86, -20), (54, 0)])
        let tailBot = Art.soft([(26, 8), (84, 22), (72, 60), (24, 20)])
        let dorsal = Art.soft([(-26, -34), (4, -66), (26, -32)])
        return Art.icon("Goldfish (Kingyo)", [
            Art.part("Outline", "#381612", Art.edge([body, tailTop, tailBot, dorsal], 6)),
            Art.part("Flowing Fins", "#FFE0D4", [tailTop, tailBot, dorsal]),
            Art.part("Kingyo Body", "#F54728", [body]),
            Art.part("Gold Scales", "#FFB338", [Art.oval(-4, 12, 34, 20, -6), Art.oval(52, -24, 16, 8, -28)]),
            Art.part("Belly Pearl", "#FFF7EA", [Art.oval(-18, 22, 24, 10, 4)]),
            Art.part("Eye", "#1B161A", [Art.disc(-42, -8, 9), Art.disc(-45, -11, 3, isHole: true)]),
        ])
    }()

    private static let origamiCrane = {
        let backWing = Art.poly([(-10, -4), (24, -84), (72, -32), (24, 18)])
        let body = Art.poly([(-56, 14), (0, -24), (58, 14), (0, 54)])
        let neck = Art.poly([(-48, 12), (-68, -56), (-86, -42), (-64, -34), (-32, 22)])
        let tail = Art.poly([(36, 12), (82, -52), (56, 22)])
        let frontWing = Art.poly([(-22, 6), (-8, -76), (34, -8), (6, 36)])
        return Art.icon("Origami Crane", [
            Art.part("Outline", "#3A1C26", Art.edge([backWing, body, neck, tail, frontWing], 6)),
            Art.part("Back Wing", "#D95B7A", [backWing, tail]),
            Art.part("Folded Body", "#FF8CA8", [body, neck]),
            Art.part("Front Wing", "#FFB8CC", [frontWing]),
            Art.part("Crease Facet", "#FFF0F4", [Art.poly([(-44, 14), (0, -12), (44, 14), (0, 26)])]),
            Art.part("Gold Accent", "#FFD25A", [Art.poly([(-68, -56), (-86, -42), (-66, -38)])]),
        ])
    }()

    private static let kakigoriShavedIce = {
        let ice = Art.dome(-76, 8, 70)
        let syrup = Art.soft([(-64, -18), (-42, -62), (0, -76), (42, -62), (64, -18), (38, -2), (12, -16), (-14, 0), (-40, -14)])
        let bowl = Art.poly([(-62, 10), (62, 10), (42, 62), (-42, 62)])
        let foot = Art.slab(0, 74, 38, 10, 6)
        let spoon = Art.bar(30, -24, 68, -78, 6)
        return Art.icon("Kakigori Shaved Ice", [
            Art.part("Outline", "#242A3A", Art.edge([ice, bowl, foot, spoon], 6)),
            Art.part("Spoon", "#4CC97E", [spoon]),
            Art.part("Shaved Ice", "#FAFDFF", [ice]),
            Art.part("Berry Syrup", "#F23D62", [syrup]),
            Art.part("Milk Drizzle", "#FFF6DC", [Art.oval(-14, -48, 22, 8, -14), Art.oval(18, -36, 18, 7, 16)]),
            Art.part("Glass Bowl", "#64D4F2", [bowl, foot], opacity: 0.9),
        ])
    }()

    private static let toriiCrest = {
        let kasagi = Art.soft([(-90, -68), (-54, -56), (0, -52), (54, -56), (90, -68), (82, -44), (0, -34), (-82, -44)])
        let cap = Art.soft([(-92, -74), (0, -58), (92, -74), (88, -62), (0, -48), (-88, -62)])
        let nuki = Art.slab(0, -14, 72, 9, 3)
        let pillars = [Art.poly([(-50, -42), (-32, -42), (-38, 82), (-58, 82)]), Art.poly([(32, -42), (50, -42), (58, 82), (38, 82)])]
        let bases = [Art.slab(-48, 78, 16, 10, 3), Art.slab(48, 78, 16, 10, 3)]
        return Art.icon("Torii Crest", [
            Art.part("Outline", "#281210", Art.edge([kasagi, cap, nuki] + pillars + bases, 6)),
            Art.part("Vermilion Gate", "#E0342A", [kasagi, nuki] + pillars),
            Art.part("Dark Cap & Bases", "#232530", [cap] + bases),
            Art.part("Center Plaque", "#1F222E", [Art.slab(0, -28, 14, 18, 2)]),
            Art.part("Gold Inscription", "#FFD04D", [Art.bar(0, -38, 0, -18, 3), Art.bar(-6, -28, 6, -28, 2.5)]),
        ])
    }()

    private static let chochinPaperLantern = {
        let globe = Art.oval(0, 2, 62, 68, 0)
        let caps = [Art.slab(0, -64, 34, 10, 4), Art.slab(0, 68, 32, 10, 4)]
        let ribs = [
            Art.slab(0, -34, 54, 3, 1.5),
            Art.slab(0, -10, 60, 3, 1.5),
            Art.slab(0, 14, 60, 3, 1.5),
            Art.slab(0, 38, 52, 3, 1.5),
        ]
        return Art.icon("Chochin Paper Lantern", [
            Art.part("Warm Halo", "#FFAC38", Art.edge([globe], 10), opacity: 0.35),
            Art.part("Outline", "#2B1410", Art.edge([globe] + caps, 6)),
            Art.part("Lantern Paper", "#F24432", [globe]),
            Art.part("Inner Glow", "#FFBE42", [Art.oval(0, 2, 40, 48, 0)], opacity: 0.78),
            Art.part("Bamboo Ribs", "#9C2418", ribs),
            Art.part("Lacquer Caps", "#22202A", caps + [Art.bar(0, -86, 0, -72, 4), Art.bar(0, 76, 0, 92, 4)]),
        ])
    }()

    private static let autumnMapleLeaf = {
        let leaf = Art.poly([
            (0, -90), (14, -44), (54, -64), (36, -22), (86, -18), (44, 14),
            (66, 46), (18, 36), (10, 52), (-10, 52), (-18, 36), (-66, 46),
            (-44, 14), (-86, -18), (-36, -22), (-54, -64), (-14, -44),
        ])
        let stem = Art.bar(0, 44, 6, 90, 4.5)
        let veins = [
            Art.bar(0, 36, 0, -72, 2.5),
            Art.bar(0, 24, -44, -46, 2),
            Art.bar(0, 24, 44, -46, 2),
            Art.bar(0, 30, -64, -10, 2),
            Art.bar(0, 30, 64, -10, 2),
        ]
        return Art.icon("Autumn Maple Leaf", [
            Art.part("Outline", "#3A1410", Art.edge([leaf, stem], 6)),
            Art.part("Crimson Leaf", "#D92E26", [leaf]),
            Art.part("Sunset Core", "#F57C26", [Art.disc(0, 6, 36)], opacity: 0.85),
            Art.part("Golden Veins", "#FFD24C", veins),
            Art.part("Stem", "#6B2E1E", [stem]),
        ])
    }()

    private static let yukidarumaSnowman = {
        let head = Art.disc(0, -26, 44)
        let body = Art.disc(0, 38, 56)
        let bucket = Art.poly([(-26, -90), (26, -90), (34, -56), (-34, -56)])
        let scarf = [Art.slab(0, 4, 44, 10, 6), Art.poly([(16, 6), (36, 6), (44, 46), (22, 46)])]
        return Art.icon("Yukidaruma Snowman", [
            Art.part("Outline", "#243248", Art.edge([head, body, bucket], 6)),
            Art.part("Snow Body", "#F7FBFF", [head, body]),
            Art.part("Snow Shade", "#CBE4F8", [Art.arcBand(0, 38, 54, 40, 120, 240)]),
            Art.part("Bucket Hat", "#E03C48", [bucket]),
            Art.part("Red Scarf", "#2E96E0", scarf),
            Art.part("Coal Face", "#222632", [Art.disc(-16, -30, 6), Art.disc(16, -30, 6), Art.disc(0, 28, 5), Art.disc(0, 48, 5)]),
            Art.part("Rosy Cheeks", "#FF9EAA", [Art.oval(-28, -18, 9, 5, 0), Art.oval(28, -18, 9, 5, 0)]),
        ])
    }()

    // MARK: - Space, Sky & Weather (10)

    static let spaceWeather: [CompositeVectorIcon] = [
        crescentMoon,
        ringedSaturn,
        shootingComet,
        fluffyRaincloud,
        wagasaPaperUmbrella,
        teruTeruBozuWeatherDoll,
        sunburst,
        retroUFOSaucer,
        astronautHelmet,
        crystalStarCompass,
    ]

    private static let crescentMoon = {
        let moon = Art.crescent(82)
        let stars = [Art.star(4, 22, 7, x: 44, y: -32), Art.star(4, 14, 5, x: 64, y: 18), Art.star(4, 10, 3.5, x: 24, y: 10)]
        return Art.icon("Crescent Moon", [
            Art.part("Outline", "#222446", Art.edge([moon], 7)),
            Art.part("Moon Body", "#FFD44A", [moon]),
            Art.part("Warm Shade", "#F0A422", [Art.arcBand(0, 0, 80, 64, 150, 260)], opacity: 0.72),
            Art.part("Moonlight Glint", "#FFF7D6", [Art.oval(-48, -32, 16, 6, -42)]),
            Art.part("Twinkle Stars", "#FFF4CC", stars),
        ])
    }()

    private static let ringedSaturn = {
        let planet = Art.disc(0, 0, 54)
        let ringOuter = Art.oval(0, 0, 94, 28, -22)
        let ringHole = Art.oval(0, 0, 66, 16, -22, isHole: true)
        let band = Art.oval(0, 4, 48, 12, -22)
        return Art.icon("Ringed Saturn", [
            Art.part("Outline", "#1E1A36", Art.edge([planet, ringOuter], 6)),
            Art.part("Outer Ring", "#F5B84C", [ringOuter, ringHole]),
            Art.part("Planet Sphere", "#FFE099", [planet]),
            Art.part("Cloud Bands", "#D98A42", [band, Art.oval(0, -18, 42, 8, -22)]),
            Art.part("Front Ring Arc", "#7CE8FF", [Art.poly([(-84, 34), (-38, 28), (22, 10), (84, -14), (78, -2), (18, 24), (-44, 40)])], opacity: 0.85),
            Art.part("Highlight", "#FFFDF2", [Art.oval(-20, -24, 14, 6, -34)], opacity: 0.82),
        ])
    }()

    private static let shootingComet = {
        let outerTail = Art.poly([(-44, 44), (86, -86), (34, -16), (-18, 56)])
        let innerTail = Art.poly([(-42, 42), (62, -62), (18, -14), (-22, 46)])
        let head = Art.star(4, 40, 16, x: -46, y: 46, turn: 15)
        let core = Art.disc(-46, 46, 16)
        let sparks = [Art.star(4, 14, 5, x: 18, y: -56), Art.star(4, 11, 4, x: 54, y: -14), Art.disc(4, 4, 6)]
        return Art.icon("Shooting Comet", [
            Art.part("Tail Halo", "#36B8FF", [outerTail], opacity: 0.55),
            Art.part("Aqua Streak", "#7EF5FF", [innerTail]),
            Art.part("Star Head", "#FFD447", [head]),
            Art.part("Icy Core", "#FFFFFF", [core]),
            Art.part("Stardust", "#FFF3B8", sparks),
        ])
    }()

    private static let fluffyRaincloud = {
        let cloud = [
            Art.disc(-44, -6, 36),
            Art.disc(0, -24, 46),
            Art.disc(46, -4, 34),
            Art.slab(0, 12, 56, 22, 16),
        ]
        let drops = [
            Art.drop(180, -24, 78, 11),
            Art.poly([(-42, 46), (-32, 74), (-42, 86), (-52, 74)]),
            Art.poly([(42, 46), (52, 74), (42, 86), (32, 74)]),
        ]
        return Art.icon("Fluffy Raincloud", [
            Art.part("Outline", "#243A58", Art.edge(cloud, 7)),
            Art.part("Cloud Shadow", "#B8DDF8", [Art.slab(0, 14, 54, 20, 14)]),
            Art.part("Cloud Puffs", "#F7FCFF", cloud),
            Art.part("Raindrops", "#40B4FF", drops),
            Art.part("Top Glint", "#FFFFFF", [Art.oval(-12, -46, 18, 7, -14)], opacity: 0.9),
        ])
    }()

    private static let wagasaPaperUmbrella = {
        let canopy = Art.soft([
            (-86, 14), (-64, -36), (-32, -62), (0, -70), (32, -62), (64, -36), (86, 14),
            (54, 4), (28, 12), (0, 2), (-28, 12), (-54, 4),
        ])
        let handle = [Art.bar(0, -82, 0, 74, 4.5), Art.arcBand(-12, 74, 16, 8, 90, 270)]
        let spokes = [Art.bar(0, -68, -62, 6, 2.5), Art.bar(0, -68, -26, 8, 2.5), Art.bar(0, -68, 26, 8, 2.5), Art.bar(0, -68, 62, 6, 2.5)]
        return Art.icon("Wagasa Paper Umbrella", [
            Art.part("Outline", "#2D1418", Art.edge([canopy] + handle, 6)),
            Art.part("Wooden Handle", "#8C5430", handle),
            Art.part("Paper Canopy", "#CC2944", [canopy]),
            Art.part("Ivory Ring", "#FFF3DC", [Art.oval(0, -34, 42, 16, 0)], opacity: 0.85),
            Art.part("Bamboo Spokes", "#E6BA72", spokes),
            Art.part("Top Finial", "#241B20", [Art.slab(0, -76, 12, 7, 3)]),
        ])
    }()

    private static let teruTeruBozuWeatherDoll = {
        let head = Art.disc(0, -34, 42)
        let skirt = Art.soft([(-26, 4), (26, 4), (66, 76), (34, 86), (0, 74), (-34, 86), (-66, 76)])
        let cord = Art.arcBand(0, -78, 18, 12, -80, 80)
        let ribbon = [Art.slab(0, 6, 30, 8, 4), Art.poly([(-6, 10), (-30, 34), (-16, 42), (0, 14)]), Art.poly([(6, 10), (30, 34), (16, 42), (0, 14)])]
        return Art.icon("Teru Teru Bozu Weather Doll", [
            Art.part("Outline", "#283448", Art.edge([head, skirt, cord], 6)),
            Art.part("Hanging Cord", "#D8A64C", [cord]),
            Art.part("Cloth Doll", "#FFFFFF", [head, skirt]),
            Art.part("Cloth Shade", "#D8ECFA", [Art.poly([(-42, 72), (-14, 18), (0, 72)]), Art.poly([(42, 72), (14, 18), (0, 72)])], opacity: 0.72),
            Art.part("Crimson Ribbon", "#E63B4D", ribbon),
            Art.part("Smiling Face", "#242A38", [Art.disc(-14, -36, 5), Art.disc(14, -36, 5), Art.arcBand(0, -24, 12, 8, 120, 240)]),
        ])
    }()

    private static let sunburst = {
        let rays = Art.star(12, 92, 54)
        let inner = Art.disc(0, 0, 50)
        return Art.icon("Sunburst", [
            Art.part("Outline", "#4A2208", Art.edge([rays], 6)),
            Art.part("Sun Rays", "#FF9E22", [rays]),
            Art.part("Corona Ring", "#FFC832", [Art.disc(0, 0, 58)]),
            Art.part("Sun Core", "#FFE966", [inner]),
            Art.part("Bright Glint", "#FFFDF0", [Art.oval(-16, -18, 16, 8, -32)], opacity: 0.88),
        ])
    }()

    private static let retroUFOSaucer = {
        let dome = Art.dome(-68, -6, 42)
        let hull = Art.oval(0, 8, 88, 28, 0)
        let under = Art.oval(0, 22, 58, 14, 0)
        let beam = Art.poly([(-26, 30), (26, 30), (54, 86), (-54, 86)])
        let lights = [Art.disc(-54, 8, 8), Art.disc(-18, 18, 8), Art.disc(18, 18, 8), Art.disc(54, 8, 8)]
        return Art.icon("Retro UFO Saucer", [
            Art.part("Tractor Beam", "#64F5B8", [beam], opacity: 0.42),
            Art.part("Outline", "#1A2234", Art.edge([dome, hull, under], 6)),
            Art.part("Saucer Hull", "#B8C7DC", [hull]),
            Art.part("Lower Rim", "#566680", [under]),
            Art.part("Glass Dome", "#66E8FF", [dome], opacity: 0.88),
            Art.part("Hull Lights", "#FF54B8", lights),
        ])
    }()

    private static let astronautHelmet = {
        let shell = Art.soft([(-78, 8), (-76, -54), (-32, -84), (32, -84), (76, -54), (78, 8), (64, 62), (0, 76), (-64, 62)])
        let collar = Art.slab(0, 72, 58, 14, 8)
        let pods = [Art.slab(-82, 2, 10, 26, 6), Art.slab(82, 2, 10, 26, 6)]
        let visor = Art.slab(0, -4, 56, 38, 26)
        return Art.icon("Astronaut Helmet", [
            Art.part("Outline", "#1B2234", Art.edge([shell, collar] + pods, 6)),
            Art.part("Helmet Shell", "#F2F6FC", [shell]),
            Art.part("Ear Pods & Collar", "#8A98B0", [collar] + pods),
            Art.part("Mission Stripe", "#E84545", [Art.slab(0, -68, 10, 14, 3)]),
            Art.part("Gold Visor", "#F0A824", [visor]),
            Art.part("Visor Glare", "#FFF8DC", [Art.oval(-22, -20, 20, 8, -28), Art.disc(16, -24, 5)], opacity: 0.85),
        ])
    }()

    private static let crystalStarCompass = {
        let bezel = Art.ring(84, 14)
        let dial = Art.disc(0, 0, 70)
        let major = Art.star(4, 88, 22)
        let minor = Art.star(4, 58, 14, turn: 45)
        let north = Art.poly([(0, -86), (14, -18), (0, 0), (-14, -18)])
        return Art.icon("Crystal Star Compass", [
            Art.part("Outline", "#182038", Art.edge([Art.disc(0, 0, 84), major], 6)),
            Art.part("Compass Dial", "#1F2E54", [dial]),
            Art.part("Brass Bezel", "#E6B44C", bezel),
            Art.part("Minor Star", "#84D8FF", [minor]),
            Art.part("Compass Needle", "#E8F6FF", [major]),
            Art.part("North & Gem", "#F2445C", [north, Art.disc(0, 0, 14)]),
        ])
    }()

    // MARK: - Gaming, Arcade & Tabletop (10)

    static let gaming: [CompositeVectorIcon] = [
        twentySidedDieD20,
        retroDPad,
        arcadeJoystick,
        pixelBroadsword,
        healthPotionFlask,
        treasureChest,
        playingCardAce,
        chessKnight,
        redDragonMahjongTile,
        spinningGoldCoin,
    ]

    private static let twentySidedDieD20 = {
        let hex = Art.poly((0..<6).map { Art.point(88, Double($0) * 60) })
        let topLeft = Art.poly([Art.point(88, 0), Art.point(88, 300), Art.point(88, 240), CGPoint(x: 0, y: 0)])
        let botRight = Art.poly([Art.point(88, 120), Art.point(88, 180), Art.point(88, 240), CGPoint(x: 0, y: 0)])
        let centerTri = Art.poly([Art.point(56, 0), Art.point(56, 120), Art.point(56, 240)])
        let spokes = [
            Art.bar(0, -86, 0, -54, 2.5),
            Art.bar(74, 44, 48, 28, 2.5),
            Art.bar(-74, 44, -48, 28, 2.5),
        ]
        // Geometric "20" emblem inside central triangle
        let numeral = [
            Art.bar(-20, -10, -4, -10, 3), Art.bar(-4, -10, -4, 4, 3), Art.bar(-20, 4, -4, 4, 3), Art.bar(-20, 4, -20, 18, 3), Art.bar(-20, 18, -4, 18, 3),
            Art.slab(14, 4, 9, 14, 4),
        ]
        return Art.icon("20-Sided Die (D20)", [
            Art.part("Outline", "#161432", Art.edge([hex], 6)),
            Art.part("Die Body", "#4B3CD6", [hex]),
            Art.part("Light Facet", "#7664F2", [topLeft]),
            Art.part("Deep Facet", "#2F2496", [botRight]),
            Art.part("Center Face", "#5E4EE8", [centerTri] + spokes),
            Art.part("Gold Roll Crest", "#FFD447", numeral),
        ])
    }()

    private static let retroDPad = {
        let base = Art.disc(0, 0, 86)
        let horiz = Art.slab(0, 0, 74, 24, 6)
        let vert = Art.slab(0, 0, 24, 74, 6)
        let arrows = [
            Art.poly([(0, -64), (10, -48), (-10, -48)]),
            Art.poly([(0, 64), (10, 48), (-10, 48)]),
            Art.poly([(-64, 0), (-48, -10), (-48, 10)]),
            Art.poly([(64, 0), (48, -10), (48, 10)]),
        ]
        return Art.icon("Retro D-Pad", [
            Art.part("Outline", "#141820", Art.edge([base], 6)),
            Art.part("Housing Plate", "#485266", [base]),
            Art.part("Cross Pad", "#222733", [horiz, vert]),
            Art.part("Direction Arrows", "#8C98B0", arrows),
            Art.part("Center Dimple", "#151822", [Art.disc(0, 0, 14)]),
            Art.part("Pad Sheen", "#D2DCEF", [Art.slab(0, -18, 18, 4, 2)], opacity: 0.45),
        ])
    }()

    private static let arcadeJoystick = {
        let deck = Art.poly([(-84, 22), (84, 22), (92, 74), (-92, 74)])
        let shaft = Art.slab(0, -4, 9, 40, 3)
        let washer = Art.oval(0, 30, 28, 10, 0)
        let ball = Art.disc(0, -46, 36)
        let buttons = [Art.oval(-56, 46, 14, 7, 0), Art.oval(56, 46, 14, 7, 0)]
        return Art.icon("Arcade Joystick", [
            Art.part("Outline", "#141622", Art.edge([deck, shaft, ball], 6)),
            Art.part("Cabinet Deck", "#2E3548", [deck]),
            Art.part("Shaft & Washer", "#C4D0E2", [shaft, washer]),
            Art.part("Ball Top", "#E82C42", [ball]),
            Art.part("Action Buttons", "#FFD038", buttons),
            Art.part("Ball Shine", "#FFFFFF", [Art.oval(-12, -58, 11, 6, -34)], opacity: 0.88),
        ])
    }()

    private static let pixelBroadsword = Art.icon("Pixel Broadsword", [
        Art.part("Outline", "#1A1B2A", Art.pixels([
            ".........#####",
            "........######",
            ".......#######",
            "......#######.",
            ".....#######..",
            "....#######...",
            "..#.######....",
            ".########.....",
            "..######......",
            "...######.....",
            "..#####.##....",
            ".#####........",
            "#####.........",
            "####..........",
        ])),
        Art.part("Steel Blade", "#C8D8EC", Art.pixels([
            "..........###.",
            ".........####.",
            "........####..",
            ".......####...",
            "......####....",
            ".....####.....",
            "....####......",
            "....###.......",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
        ])),
        Art.part("Blade Edge", "#FFFFFF", Art.pixels([
            "..........##..",
            ".........##...",
            "........##....",
            ".......##.....",
            "......##......",
            ".....##.......",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
        ])),
        Art.part("Gold Guard", "#FFD042", Art.pixels([
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..##..........",
            "...###........",
            ".....##.......",
            ".......##.....",
            "..............",
            ".##...........",
            ".##...........",
        ])),
        Art.part("Leather Grip", "#B8303E", Art.pixels([
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "..............",
            "....##........",
            "...##.........",
            "..##..........",
            "..............",
            "..............",
        ])),
    ])

    private static let healthPotionFlask = {
        let bulb = Art.disc(0, 24, 62)
        let neck = Art.slab(0, -48, 22, 24, 6)
        let rim = Art.slab(0, -68, 30, 8, 4)
        let cork = Art.slab(0, -82, 18, 12, 4)
        let liquid = Art.soft([(-52, 12), (52, 12), (48, 56), (22, 76), (-22, 76), (-48, 56)])
        return Art.icon("Health Potion Flask", [
            Art.part("Outline", "#241628", Art.edge([bulb, neck, rim, cork], 6)),
            Art.part("Cork Stopper", "#C28B54", [cork]),
            Art.part("Glass Flask", "#D6F2FF", [bulb, neck, rim], opacity: 0.82),
            Art.part("Ruby Potion", "#F02E54", [liquid]),
            Art.part("Potion Bubbles", "#FF9EB8", [Art.disc(-18, 34, 9), Art.disc(14, 48, 6), Art.disc(2, 22, 5)]),
            Art.part("Glass Glint", "#FFFFFF", [Art.oval(-32, 4, 8, 18, 18)], opacity: 0.85),
        ])
    }()

    private static let treasureChest = {
        let lid = Art.dome(-66, -6, 78)
        let box = Art.slab(0, 32, 78, 42, 8)
        let straps = [Art.slab(-46, 10, 10, 62, 3), Art.slab(46, 10, 10, 62, 3), Art.slab(0, -4, 78, 7, 3)]
        let lock = Art.slab(0, 4, 18, 20, 5)
        return Art.icon("Treasure Chest", [
            Art.part("Outline", "#24150E", Art.edge([lid, box], 6)),
            Art.part("Wood Chest", "#8E4A24", [lid, box]),
            Art.part("Lid Highlight", "#B86634", [Art.oval(0, -38, 56, 14, 0)]),
            Art.part("Gold Bands", "#F5C23E", straps),
            Art.part("Lock Plate", "#FFE066", [lock]),
            Art.part("Keyhole Glow", "#2A1B12", [Art.disc(0, 0, 5), Art.poly([(-4, 2), (4, 2), (6, 14), (-6, 14)])]),
        ])
    }()

    private static let playingCardAce = {
        let card = Art.slab(0, 0, 64, 86, 12)
        let spade = Art.soft([(0, -42), (34, -4), (36, 22), (14, 26), (0, 12), (-14, 26), (-36, 22), (-34, -4)])
        let stem = Art.poly([(0, 8), (16, 40), (-16, 40)])
        let corners = [Art.disc(-42, -58, 7), Art.disc(42, 58, 7)]
        return Art.icon("Playing Card (Ace)", [
            Art.part("Outline", "#1A1C28", Art.edge([card], 6)),
            Art.part("Card Stock", "#FFFDF8", [card]),
            Art.part("Inner Frame", "#E8D296", [Art.slab(0, 0, 54, 76, 8), Art.hole(Art.slab(0, 0, 50, 72, 6))]),
            Art.part("Center Spade", "#1B1E2C", [spade, stem]),
            Art.part("Corner Pips", "#D93242", corners),
            Art.part("Card Glint", "#FFFFFF", [Art.poly([(-48, -74), (-22, -74), (-48, -32)])], opacity: 0.7),
        ], turn: -8)
    }()

    private static let chessKnight = {
        let head = Art.soft([
            (-16, -84), (24, -74), (56, -34), (48, 22), (52, 52), (-46, 52), (-32, 16),
            (-54, -4), (-64, -22), (-34, -48), (-28, -74),
        ])
        let base = [Art.slab(0, 64, 58, 12, 5), Art.slab(0, 80, 68, 10, 5)]
        let mane = Art.soft([(14, -70), (48, -34), (40, 20), (22, 14), (28, -28), (6, -56)])
        return Art.icon("Chess Knight", [
            Art.part("Outline", "#1A1E2C", Art.edge([head] + base, 6)),
            Art.part("Marble Body", "#F4F1E8", [head] + base),
            Art.part("Sculpted Mane", "#C4CCDC", [mane]),
            Art.part("Base Trim", "#D8AF4C", [Art.slab(0, 54, 52, 6, 3)]),
            Art.part("Bridle & Eye", "#2B3246", [Art.disc(-22, -40, 6), Art.bar(-50, -14, -26, -24, 3)]),
            Art.part("Ivory Glint", "#FFFFFF", [Art.oval(-16, -64, 12, 5, -36)], opacity: 0.8),
        ])
    }()

    private static let redDragonMahjongTile = {
        let back = Art.slab(8, -6, 62, 82, 12)
        let face = Art.slab(-4, 4, 62, 82, 12)
        // Traditional Red Dragon (Chun) frame + center pillar
        let boxOuter = Art.slab(-4, 2, 34, 22, 4)
        let boxInner = Art.hole(Art.slab(-4, 2, 22, 12, 2))
        let pillar = Art.slab(-4, 4, 8, 56, 3)
        return Art.icon("Red-Dragon Mahjong Tile", [
            Art.part("Outline", "#182420", Art.edge([back, face], 6)),
            Art.part("Jade Back", "#269E68", [back]),
            Art.part("Ivory Face", "#FFF9EC", [face]),
            Art.part("Red Dragon", "#D9262E", [boxOuter, boxInner, pillar]),
            Art.part("Tile Sheen", "#FFFFFF", [Art.slab(-44, -44, 8, 24, 4)], opacity: 0.65),
        ])
    }()

    private static let spinningGoldCoin = {
        let outer = Art.oval(0, 0, 74, 86, 0)
        let face = Art.oval(0, 0, 62, 74, 0)
        let ring = [Art.oval(0, 0, 50, 60, 0), Art.oval(0, 0, 42, 52, 0, isHole: true)]
        let crest = Art.slab(0, 0, 11, 34, 5)
        let shine = [Art.poly([(-34, -54), (-14, -54), (-44, 18), (-54, 10)]), Art.star(4, 18, 6, x: 38, y: -56)]
        return Art.icon("Spinning Gold Coin", [
            Art.part("Outline", "#4A2C08", Art.edge([outer], 6)),
            Art.part("Coin Rim", "#D4881C", [outer]),
            Art.part("Gold Face", "#FFD238", [face]),
            Art.part("Inner Ring", "#E6A024", ring),
            Art.part("Center Crest", "#FFF099", [crest]),
            Art.part("Metallic Shine", "#FFFFFF", shine, opacity: 0.85),
        ])
    }()
}
