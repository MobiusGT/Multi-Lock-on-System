import CoreGraphics
import Foundation

// MARK: - 20i Bounce Guides Batch 2 — Part 3: Stylized Gadgets (G164–G171), Magic & Cards (G172–G177), Vehicles (G178–G182), Oddities (G183–G186)

private typealias Art = KaraokeIconArt

enum GuidePackBatch2StylizedB {
    // MARK: - Stylized Gadgets (8 — G164–G171)

    static let gadgets: [CompositeVectorIcon] = [
        phoneMicrowave,
        snailPhone,
        portableTapePlayer,
        pocketPetDevice,
        windUpKey,
        propellerCap,
        coreDrillPendant,
        launchTop,
    ]

    // G164 Phone Microwave
    private static let phoneMicrowave = {
        let box = Art.slab(0, 18, 82, 54, 10)
        let window = Art.slab(-20, 18, 46, 36, 6)
        let panel = Art.slab(52, 18, 18, 38, 4)
        let handset = Art.slab(-34, -56, 16, 26, 6)
        let cord = Art.bar(-18, -50, 26, -34, 4)
        let glow = Art.oval(-20, 18, 28, 14, -10)
        return Art.icon("Phone Microwave", [
            Art.part("Outline", "#1E222B", Art.edge([box, handset, cord], 6)),
            Art.part("Ivory Case", "#EAE6DC", [box]),
            Art.part("Attached Handset", "#3B465E", [handset, cord]),
            Art.part("Chamber Window", "#1A2E28", [window]),
            Art.part("Green Glow", "#4DF09C", [glow], opacity: 0.85),
            Art.part("Keypad Panel", "#4C566A", [panel]),
        ])
    }()

    // G165 Snail Phone
    private static let snailPhone = {
        let body = Art.soft([(-82, 54), (-52, 22), (46, 22), (82, 44), (66, 70), (-64, 70)])
        let shell = Art.disc(14, 4, 48)
        let spiral = Art.spiral(14, 4, 4, 34, turns: 1.5, half: 4)
        let handset = Art.soft([(-18, -52), (44, -52), (56, -28), (36, -24), (28, -36), (-2, -36), (-10, -24), (-30, -28)])
        let stalks = [Art.bar(-54, 24, -68, -10, 4.5), Art.bar(-38, 24, -42, -12, 4.5)]
        let eyes = [Art.disc(-68, -12, 10), Art.disc(-42, -14, 10)]
        return Art.icon("Snail Phone", [
            Art.part("Outline", "#242038", Art.edge([body, shell, handset] + stalks + eyes, 5)),
            Art.part("Snail Body", "#F6D59B", [body] + stalks),
            Art.part("Coiled Shell", "#FF8BA7", [shell]),
            Art.part("Shell Swirl", "#B84468", [spiral]),
            Art.part("Receiver Handset", "#3D7BF0", [handset]),
            Art.part("Eye Stalks", "#FFFFFF", eyes),
        ])
    }()

    // G166 Portable Tape Player
    private static let portableTapePlayer = {
        let chassis = Art.slab(0, 6, 62, 76, 10)
        let stripe = Art.slab(-34, 6, 24, 72, 6)
        let window = Art.slab(14, 4, 28, 42, 6)
        let reels = [Art.disc(14, -14, 10), Art.disc(14, 22, 10)]
        let button = Art.slab(-22, -74, 16, 10, 4)
        return Art.icon("Portable Tape Player", [
            Art.part("Outline", "#151D30", Art.edge([chassis, button], 6)),
            Art.part("Metallic Blue Case", "#2B68C9", [chassis]),
            Art.part("Silver Panel", "#DCE4F0", [stripe]),
            Art.part("Play Button", "#FF7828", [button]),
            Art.part("Cassette Window", "#1F2638", [window]),
            Art.part("Tape Reels", "#F7FAFF", reels),
        ])
    }()

    // G167 Pocket Pet Device
    private static let pocketPetDevice = {
        let ring = Art.disc(0, -82, 14)
        let ringHole = Art.hole(Art.disc(0, -82, 7))
        let egg = Art.soft([
            (0, -68), (52, -48), (74, 10), (58, 68), (0, 86), (-58, 68), (-74, 10), (-52, -48),
        ])
        let screen = Art.slab(0, -4, 40, 32, 8)
        let pet = [Art.slab(0, -4, 14, 12, 4), Art.disc(-8, -14, 5), Art.disc(8, -14, 5)]
        let buttons = [Art.disc(-28, 52, 9), Art.disc(0, 58, 9), Art.disc(28, 52, 9)]
        return Art.icon("Pocket Pet Device", [
            Art.part("Outline", "#241936", Art.edge([ring, egg], 6)),
            Art.part("Keychain Loop", "#B5C2D8", [ring, ringHole]),
            Art.part("Egg Shell", "#FF6B9D", [egg]),
            Art.part("LCD Screen", "#BCE8B0", [screen]),
            Art.part("Pixel Critter", "#2A3E28", pet),
            Art.part("Control Buttons", "#FFE054", buttons),
        ])
    }()

    // G168 Wind-Up Key
    private static let windUpKey = {
        let leftWing = Art.oval(-40, -34, 44, 38, -22)
        let leftHole = Art.hole(Art.oval(-40, -34, 22, 18, -22))
        let rightWing = Art.oval(40, -34, 44, 38, 22)
        let rightHole = Art.hole(Art.oval(40, -34, 22, 18, 22))
        let shaft = Art.slab(0, 28, 16, 56, 8)
        let ring = Art.slab(0, 2, 24, 10, 5)
        let shine = [Art.oval(-54, -46, 12, 6, -34), Art.oval(28, -46, 12, 6, 34)]
        return Art.icon("Wind-Up Key", [
            Art.part("Outline", "#3A240A", Art.edge([leftWing, rightWing, shaft], 6)),
            Art.part("Brass Key", "#F2BE42", [leftWing, leftHole, rightWing, rightHole, shaft, ring]),
            Art.part("Key Glint", "#FFF4C2", shine, opacity: 0.78),
        ])
    }()

    // G169 Propeller Cap
    private static let propellerCap = {
        let dome = Art.dome(-40, 44, 72)
        let brim = Art.soft([(-72, 34), (92, 34), (82, 58), (-66, 54)])
        let centerPanel = Art.soft([(-28, -38), (28, -38), (38, 42), (-38, 42)])
        let blades = [Art.oval(-38, -62, 36, 10, -8), Art.oval(38, -62, 36, 10, 8)]
        let pin = [Art.slab(0, -50, 7, 14, 3), Art.disc(0, -64, 10)]
        return Art.icon("Propeller Cap", [
            Art.part("Outline", "#1A2238", Art.edge([dome, brim] + blades + pin, 5)),
            Art.part("Cap Panels", "#2E7CF0", [dome]),
            Art.part("Center Stripe", "#FFD447", [centerPanel]),
            Art.part("Front Brim", "#E8384F", [brim]),
            Art.part("Propeller Blades", "#47D68B", blades),
            Art.part("Top Button", "#FF4D6D", pin),
        ])
    }()

    // G170 Core Drill Pendant
    private static let coreDrillPendant = {
        let cord = Art.oval(0, -76, 16, 18, 0)
        let cordHole = Art.hole(Art.oval(0, -76, 8, 10, 0))
        let cap = Art.slab(0, -52, 46, 12, 6)
        let cone = Art.poly([(-42, -46), (42, -46), (0, 88)])
        let grooves = [
            Art.bar(-34, -26, 30, -14, 5),
            Art.bar(-24, 4, 20, 16, 5),
            Art.bar(-14, 34, 12, 44, 4.5),
        ]
        let glint = Art.glint(22, 16, 4, x: 26, y: -38)
        return Art.icon("Core Drill Pendant", [
            Art.part("Outline", "#332208", Art.edge([cord, cap, cone], 6)),
            Art.part("Cord Loop", "#D93848", [cord, cordHole]),
            Art.part("Gold Drill", "#F5C23B", [cap, cone]),
            Art.part("Spiral Grooves", "#8C5A10", grooves),
            Art.part("Drill Gleam", "#FFF7C4", [glint]),
        ])
    }()

    // G171 Launch Top
    private static let launchTop = {
        let ring = Art.star(8, 86, 68, x: 0, y: 0)
        let innerRing = Art.disc(0, 0, 56)
        let core = Art.star(4, 36, 22, x: 0, y: 0)
        let center = Art.disc(0, 0, 16)
        let arcs = [Art.arcBand(0, 0, 74, 62, -30, 30), Art.arcBand(0, 0, 74, 62, 150, 210)]
        return Art.icon("Launch Top", [
            Art.part("Outline", "#152038", Art.edge([ring], 6)),
            Art.part("Attack Ring", "#D6E2F5", [ring]),
            Art.part("Cobalt Frame", "#2A6CE8", [innerRing]),
            Art.part("Gold Bit Core", "#FFD247", [core]),
            Art.part("Spin Center", "#FF4A66", [center]),
            Art.part("Motion Gleam", "#7CF0FF", arcs),
        ])
    }()

    // MARK: - Stylized Magic & Cards (6 — G172–G177)

    static let magicCards: [CompositeVectorIcon] = [
        fiveLeafClover,
        darkSpikedSeed,
        decoratedEgg,
        dowsingPendulum,
        poemCard,
        blackNotebook,
    ]

    // G172 Five-Leaf Clover
    private static let fiveLeafClover = {
        let leaves = (0..<5).map { idx -> Art.Contour in
            let deg = Double(idx) * 72
            let p = Art.point(40, deg, 0, -4)
            return Art.petal(26, notch: 9, length: 38, turn: deg, x: p.x, y: p.y)
        }
        let stem = Art.soft([(-6, 36), (6, 36), (14, 88), (-4, 92)])
        let core = Art.star(5, 22, 10, x: 0, y: -4)
        return Art.icon("Five-Leaf Clover", [
            Art.part("Outline", "#0D0E14", Art.edge(leaves + [stem], 6)),
            Art.part("Obsidian Leaves", "#222430", leaves + [stem]),
            Art.part("Crimson Core", "#E62844", [core]),
            Art.part("Inner Rim", "#5B6478", [Art.disc(0, -4, 8)]),
        ])
    }()

    // G173 Dark Spiked Seed
    private static let darkSpikedSeed = {
        let spikes = Art.both([(24, -18), (78, -46), (52, 2), (82, 34), (36, 36)])
        let seed = Art.tear(0, 6, 86, 48)
        let vein = Art.poly([(0, -54), (14, 4), (0, 56), (-14, 4)])
        let aura = [Art.disc(0, -10, 10), Art.disc(0, 20, 7)]
        return Art.icon("Dark Spiked Seed", [
            Art.part("Outline", "#100B1C", Art.edge([seed] + spikes, 6)),
            Art.part("Thorn Spikes", "#3A2259", spikes),
            Art.part("Obsidian Shell", "#221836", [seed]),
            Art.part("Amethyst Vein", "#9C59FF", [vein]),
            Art.part("Inner Glow", "#E3C4FF", aura),
        ])
    }()

    // G174 Decorated Egg
    private static let decoratedEgg = {
        let egg = Art.soft([
            (0, -86), (48, -54), (68, 14), (52, 72), (0, 88), (-52, 72), (-68, 14), (-48, -54),
        ])
        let band = Art.slab(0, 10, 64, 16, 4)
        let motif = [
            Art.heart(0, -34, 24, dip: 32),
            Art.poly([(-32, 10), (-18, -2), (-4, 10), (-18, 22)]),
            Art.poly([(4, 10), (18, -2), (32, 10), (18, 22)]),
        ]
        let shine = Art.oval(-26, -42, 12, 22, -20)
        return Art.icon("Decorated Egg", [
            Art.part("Outline", "#3A223A", Art.edge([egg], 6)),
            Art.part("Pastel Shell", "#FFE8F2", [egg]),
            Art.part("Center Ribbon", "#7CE0FF", [band]),
            Art.part("Charm Motifs", "#FF5C93", motif),
            Art.part("Shell Shine", "#FFFFFF", [shine], opacity: 0.8),
        ])
    }()

    // G175 Dowsing Pendulum
    private static let dowsingPendulum = {
        let ring = Art.disc(0, -82, 13)
        let ringHole = Art.hole(Art.disc(0, -82, 6))
        let chain = Art.bar(0, -68, 0, -18, 3.5)
        let cap = Art.slab(0, -16, 26, 10, 5)
        let bob = Art.poly([(-34, -8), (34, -8), (22, 34), (0, 88), (-22, 34)])
        let facet = Art.poly([(0, -8), (34, -8), (22, 34), (0, 88)])
        let gem = Art.poly([(0, 6), (12, 22), (0, 42), (-12, 22)])
        return Art.icon("Dowsing Pendulum", [
            Art.part("Outline", "#1A2438", Art.edge([ring, chain, cap, bob], 6)),
            Art.part("Gold Chain", "#F2BE42", [ring, ringHole, chain, cap]),
            Art.part("Silver Weight", "#DCE6F5", [bob]),
            Art.part("Facet Shade", "#9CB0CE", [facet], opacity: 0.72),
            Art.part("Emerald Gem", "#2ED496", [gem]),
        ])
    }()

    // G176 Poem Card
    private static let poemCard = {
        let card = Art.slab(0, 0, 60, 86, 8)
        let border = Art.slab(0, 0, 50, 76, 4)
        let cloud = Art.soft([(-48, -56), (14, -64), (48, -46), (48, -28), (-48, -32)])
        let ink = [
            Art.bar(22, -24, 22, 48, 4),
            Art.bar(0, -18, 0, 56, 4),
            Art.bar(-22, -10, -22, 44, 4),
        ]
        let seal = Art.slab(-24, 58, 9, 9, 2)
        return Art.icon("Poem Card", [
            Art.part("Outline", "#1F3626", Art.edge([card], 6)),
            Art.part("Celadon Rim", "#4EA868", [card]),
            Art.part("Washi Paper", "#FAF4E4", [border]),
            Art.part("Gold Mist", "#F5D072", [cloud], opacity: 0.75),
            Art.part("Brush Lines", "#242228", ink),
            Art.part("Red Stamp", "#D93242", [seal]),
        ])
    }()

    // G177 Black Notebook
    private static let blackNotebook = {
        let cover = Art.slab(-4, 0, 62, 84, 8)
        let pages = Art.poly([(54, -74), (66, -68), (66, 78), (54, 84)])
        let spine = Art.slab(-54, 0, 12, 84, 4)
        let titleBars = [
            Art.slab(6, -34, 34, 6, 2),
            Art.slab(6, -16, 24, 5, 2),
        ]
        let bookmark = Art.poly([(22, 78), (36, 78), (36, 98), (29, 90), (22, 98)])
        return Art.icon("Black Notebook", [
            Art.part("Outline", "#0C0D12", Art.edge([cover, pages, bookmark], 6)),
            Art.part("Page Block", "#F2EFE6", [pages]),
            Art.part("Obsidian Cover", "#1E2028", [cover]),
            Art.part("Spine Trim", "#363A48", [spine]),
            Art.part("Silver Bars", "#DCE2EE", titleBars),
            Art.part("Ribbon Mark", "#D92B44", [bookmark]),
        ])
    }()

    // MARK: - Stylized Vehicles (5 — G178–G182)

    static let vehicles: [CompositeVectorIcon] = [
        tofuDeliveryCoupe,
        redMotorcycle,
        littleTank,
        whiteGondola,
        spaceExpress,
    ]

    // G178 Tofu Delivery Coupe
    private static let tofuDeliveryCoupe = {
        let cabin = Art.poly([(-48, -10), (-18, -42), (42, -42), (66, -10)])
        let body = Art.poly([(-88, 12), (-74, -12), (82, -12), (88, 22), (-86, 22)])
        let skirt = Art.poly([(-88, 10), (88, 10), (86, 28), (-86, 28)])
        let glass = Art.poly([(-38, -10), (-14, -34), (36, -34), (54, -10)])
        let wheels = [Art.disc(-48, 30, 22), Art.disc(50, 30, 22)]
        let rims = [Art.disc(-48, 30, 10), Art.disc(50, 30, 10)]
        let lamp = Art.slab(-80, 0, 8, 6, 2)
        return Art.icon("Tofu Delivery Coupe", [
            Art.part("Outline", "#15171F", Art.edge([cabin, body, skirt] + wheels, 5)),
            Art.part("White Paint", "#F6F8FC", [cabin, body]),
            Art.part("Black Trim", "#222530", [skirt] + wheels),
            Art.part("Cabin Glass", "#54A8E8", [glass]),
            Art.part("Alloy Rims", "#D2DCEB", rims),
            Art.part("Amber Lamp", "#FFB830", [lamp]),
        ])
    }()

    // G179 Red Motorcycle
    private static let redMotorcycle = {
        let fairing = Art.soft([
            (-86, 22), (-54, -26), (-2, -40), (36, -18), (82, -8), (72, 26), (-74, 28),
        ])
        let windshield = Art.poly([(-48, -22), (-6, -42), (16, -24), (-22, -10)])
        let wheels = [Art.disc(-54, 30, 26), Art.disc(56, 30, 26)]
        let rims = [Art.disc(-54, 30, 12), Art.disc(56, 30, 12)]
        let stripe = Art.poly([(-66, 6), (60, 0), (54, 12), (-62, 16)])
        return Art.icon("Red Motorcycle", [
            Art.part("Outline", "#240C12", Art.edge([fairing] + wheels, 5)),
            Art.part("Dark Tires", "#222530", wheels),
            Art.part("Scarlet Body", "#E6283C", [fairing]),
            Art.part("Canopy Glass", "#8CE6FF", [windshield]),
            Art.part("Rim Glow", "#4CF2FF", rims),
            Art.part("Speed Stripe", "#FFF2D6", [stripe]),
        ])
    }()

    // G180 Little Tank
    private static let littleTank = {
        let barrel = Art.bar(26, -34, 88, -42, 7.5)
        let turret = Art.soft([(-36, -12), (-28, -54), (22, -54), (36, -12)])
        let hull = Art.poly([(-72, -14), (72, -14), (82, 20), (-82, 20)])
        let tracks = Art.slab(0, 34, 78, 26, 22)
        let wheels = [Art.disc(-48, 34, 12), Art.disc(-16, 34, 12), Art.disc(16, 34, 12), Art.disc(48, 34, 12)]
        let star = Art.star(5, 14, 6, x: -4, y: -32)
        return Art.icon("Little Tank", [
            Art.part("Outline", "#1B2418", Art.edge([barrel, turret, hull, tracks], 5)),
            Art.part("Armor Olive", "#5E8A48", [barrel, turret, hull]),
            Art.part("Tread Track", "#2A2E2C", [tracks]),
            Art.part("Road Wheels", "#9CB08E", wheels),
            Art.part("Emblem Star", "#FFF4D2", [star]),
        ])
    }()

    // G181 White Gondola
    private static let whiteGondola = {
        let hull = Art.soft([
            (-92, -16), (-68, 12), (56, 12), (90, -24), (76, 42), (0, 52), (-74, 42),
        ])
        let prow = Art.poly([(-86, -14), (-96, -54), (-74, -44), (-76, -10)])
        let seat = Art.slab(4, 2, 26, 14, 6)
        let oar = Art.bar(-12, -38, 68, 48, 4.5)
        let stripe = Art.soft([(-68, 22), (0, 32), (68, 22), (62, 34), (0, 42), (-62, 34)])
        return Art.icon("White Gondola", [
            Art.part("Outline", "#1E2B3D", Art.edge([hull, prow, oar], 5)),
            Art.part("Wooden Oar", "#B87C44", [oar]),
            Art.part("Cushion Seat", "#E63E54", [seat]),
            Art.part("White Hull", "#FAFBFD", [hull]),
            Art.part("Silver Prow", "#B8C8DF", [prow]),
            Art.part("Canal Stripe", "#3CC2E8", [stripe]),
        ])
    }()

    // G182 Space Express
    private static let spaceExpress = {
        let boiler = Art.slab(-4, -4, 58, 34, 18)
        let cab = Art.slab(48, -16, 26, 46, 8)
        let chimney = Art.poly([(-60, -68), (-30, -68), (-34, -34), (-56, -34)])
        let catcher = Art.poly([(-52, 44), (-92, 44), (-62, 4)])
        let wheels = [Art.disc(-36, 44, 18), Art.disc(12, 44, 18), Art.disc(56, 44, 18)]
        let beam = Art.poly([(-96, 4), (-96, -38), (-62, -18)])
        let trim = [Art.slab(-4, -4, 56, 7, 3), Art.disc(-60, -18, 9)]
        return Art.icon("Space Express", [
            Art.part("Outline", "#10162B", Art.edge([boiler, cab, chimney, catcher] + wheels, 5)),
            Art.part("Headlight Beam", "#8AE8FF", [beam], opacity: 0.65),
            Art.part("Midnight Hull", "#24346B", [boiler, cab, chimney, catcher]),
            Art.part("Drive Wheels", "#4C5E96", wheels),
            Art.part("Gold Trim", "#FFD24C", trim),
        ])
    }()

    // MARK: - Stylized Oddities (4 — G183–G186)

    static let oddities: [CompositeVectorIcon] = [
        cursedFinger,
        frogCoinPurse,
        mangoBox,
        littlePineCone,
    ]

    // G183 Cursed Finger
    private static let cursedFinger = {
        let finger = Art.soft([
            (-26, -78), (24, -76), (34, -14), (26, 56), (14, 86), (-18, 86), (-32, 46), (-28, -22),
        ])
        let nail = Art.soft([(-18, -86), (18, -86), (22, -46), (-22, -46)])
        let wraps = [
            Art.bar(-34, -6, 36, 12, 8),
            Art.bar(-32, 32, 30, 48, 8),
        ]
        let wisps = [Art.flame(42, 16, y: -56), Art.disc(-54, -20, 10), Art.disc(56, 16, 9)]
        return Art.icon("Cursed Finger", [
            Art.part("Aura Wisps", "#9E4FFF", wisps, opacity: 0.7),
            Art.part("Outline", "#1A1224", Art.edge([finger, nail], 6)),
            Art.part("Gnarled Digit", "#C9A896", [finger]),
            Art.part("Dark Nail", "#2B2240", [nail]),
            Art.part("Seal Wraps", "#F2E6CC", wraps),
        ], turn: 20)
    }()

    // G184 Frog Coin Purse
    private static let frogCoinPurse = {
        let clasps = [Art.disc(-14, -74, 12), Art.disc(14, -74, 12), Art.slab(0, -56, 46, 10, 5)]
        let eyes = [Art.disc(-40, -34, 24), Art.disc(40, -34, 24)]
        let pouch = Art.soft([
            (-64, -22), (64, -22), (84, 32), (56, 78), (-56, 78), (-84, 32),
        ])
        let belly = Art.oval(0, 40, 46, 30, 0)
        let pupils = [Art.disc(-40, -34, 10), Art.disc(40, -34, 10)]
        let cheeks = [Art.oval(-48, 12, 13, 8, 0), Art.oval(48, 12, 13, 8, 0)]
        return Art.icon("Frog Coin Purse", [
            Art.part("Outline", "#15361E", Art.edge(clasps + eyes + [pouch], 6)),
            Art.part("Brass Clasp", "#F2BE42", clasps),
            Art.part("Emerald Pouch", "#3EB864", eyes + [pouch]),
            Art.part("Cream Belly", "#EBF8D8", [belly]),
            Art.part("Blush Cheeks", "#FFA4BC", cheeks, opacity: 0.78),
            Art.part("Frog Eyes", "#1A221C", pupils),
        ])
    }()

    // G185 Mango Box
    private static let mangoBox = {
        let backFlap = Art.poly([(-82, -56), (82, -56), (68, -26), (-68, -26)])
        let box = Art.slab(0, 26, 72, 52, 8)
        let mangoes = [Art.oval(-24, -26, 26, 34, -18), Art.oval(24, -24, 26, 34, 18)]
        let blush = [Art.oval(-28, -36, 14, 18, -18), Art.oval(20, -34, 14, 18, 18)]
        let label = Art.slab(0, 26, 38, 22, 4)
        let stamp = Art.disc(0, 26, 11)
        return Art.icon("Mango Box", [
            Art.part("Outline", "#3E2614", Art.edge([backFlap, box] + mangoes, 6)),
            Art.part("Back Flap", "#B8844E", [backFlap]),
            Art.part("Golden Mangoes", "#FFB830", mangoes),
            Art.part("Mango Blush", "#FF5E52", blush, opacity: 0.8),
            Art.part("Shipping Box", "#D9A46A", [box]),
            Art.part("Box Label", "#FFF6E5", [label]),
            Art.part("Fruit Stamp", "#E84838", [stamp]),
        ])
    }()

    // G186 Little Pine Cone
    private static let littlePineCone = {
        let stem = Art.slab(0, -78, 8, 14, 4)
        let body = Art.soft([
            (0, -70), (50, -40), (70, 14), (48, 68), (0, 86), (-48, 68), (-70, 14), (-50, -40),
        ])
        let row1 = [Art.oval(-24, -30, 18, 14, -22), Art.oval(24, -30, 18, 14, 22), Art.oval(0, -40, 18, 14, 0)]
        let row2 = [Art.oval(-36, 4, 20, 15, -18), Art.oval(0, 2, 22, 16, 0), Art.oval(36, 4, 20, 15, 18)]
        let row3 = [Art.oval(-26, 40, 20, 15, -14), Art.oval(26, 40, 20, 15, 14), Art.oval(0, 56, 20, 14, 0)]
        return Art.icon("Little Pine Cone", [
            Art.part("Outline", "#331D10", Art.edge([stem, body], 6)),
            Art.part("Twig Stem", "#6B4226", [stem]),
            Art.part("Cone Core", "#7A4524", [body]),
            Art.part("Upper Scales", "#B56F3C", row1 + row3),
            Art.part("Center Scales", "#D99256", row2),
        ])
    }()
}
