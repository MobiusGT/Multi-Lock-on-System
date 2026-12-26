import CoreGraphics
import Foundation

// MARK: - 20h Bounce Guides Batch 1 — Part 2: Yokai & Gothic (G44–G57), School & Summer (G58–G75), Sports & Travel (G76–G90)

private typealias Art = KaraokeIconArt

enum GuidePackBatch1Part2 {
    // MARK: - Yokai & Gothic (14 — G44–G57)

    static let yokaiGothic: [CompositeVectorIcon] = [
        paperFigure,
        bat,
        crow,
        spider,
        carvedPumpkin,
        reaperScythe,
        bedsheetGhost,
        oneEyedUmbrella,
        kappa,
        tanuki,
        mossSpirit,
        skullCandle,
        stitchedDoll,
        wingedEyeball,
    ]

    // G44 Paper Figure
    private static let paperFigure = {
        let head = Art.poly([(0, -88), (26, -62), (16, -34), (-16, -34), (-26, -62)])
        let arms = Art.poly([(-78, -28), (78, -28), (64, 6), (-64, 6)])
        let skirt = Art.poly([(-32, -8), (32, -8), (52, 84), (-52, 84)])
        let fold = Art.poly([(0, -84), (24, -62), (14, -34), (62, -24), (32, 4), (48, 82), (0, 82)])
        let stamp = Art.slab(0, -10, 14, 14, 3)
        let mark = [Art.bar(0, 20, 0, 62, 4), Art.bar(-18, 36, 18, 36, 4)]
        return Art.icon("Paper Figure", [
            Art.part("Outline", "#2B232B", Art.edge([head, arms, skirt], 6)),
            Art.part("Paper Body", "#FAF4E6", [head, arms, skirt]),
            Art.part("Fold Shade", "#E6DCC8", [fold], opacity: 0.65),
            Art.part("Shrine Stamp", "#D42C38", [stamp]),
            Art.part("Brush Mark", "#2B262E", mark),
        ])
    }()

    // G45 Bat
    private static let bat = {
        let wings = Art.both([(16, -12), (56, -54), (94, -34), (78, 12), (58, 0), (44, 28), (22, 16)])
        let body = Art.oval(0, 4, 26, 36, 0)
        let ears = Art.both([(10, -24), (24, -56), (26, -18)])
        let eyes = [Art.disc(-10, -4, 5), Art.disc(10, -4, 5)]
        let fangs = [Art.poly([(-8, 12), (-4, 22), (-1, 12)]), Art.poly([(1, 12), (4, 22), (8, 12)])]
        return Art.icon("Bat", [
            Art.part("Outline", "#141020", Art.edge(wings + ears + [body], 5)),
            Art.part("Wing Membrane", "#4B356B", wings),
            Art.part("Bat Body", "#2D2240", [body] + ears),
            Art.part("Glowing Eyes", "#FFD247", eyes),
            Art.part("Tiny Fangs", "#FFFFFF", fangs),
        ])
    }()

    // G46 Crow
    private static let crow = {
        let body = Art.soft([(-52, 44), (-64, 6), (-40, -34), (-2, -62), (34, -54), (48, -24), (36, 26), (-8, 56), (-64, 72), (-86, 56)])
        let beak = Art.poly([(36, -52), (84, -36), (42, -24)])
        let wing = Art.soft([(-38, 22), (-16, -16), (26, -10), (14, 28), (-22, 42)])
        let claws = [Art.bar(-4, 54, -4, 76, 4), Art.bar(16, 52, 16, 76, 4), Art.bar(-14, 76, 26, 76, 4)]
        return Art.icon("Crow", [
            Art.part("Outline", "#11131C", Art.edge([body, beak] + claws, 5)),
            Art.part("Claw Talons", "#4A4E5C", claws),
            Art.part("Crow Body", "#202434", [body]),
            Art.part("Wing Sheen", "#404B6E", [wing]),
            Art.part("Sharp Beak", "#596275", [beak]),
            Art.part("Bright Eye", "#FFE066", [Art.disc(20, -42, 7), Art.disc(22, -44, 3)]),
        ])
    }()

    // G47 Spider
    private static let spider = {
        let legs = Art.both([(24, -18), (64, -58), (88, -32), (80, -24), (60, -44), (26, -8)])
            + Art.both([(26, 0), (74, -14), (92, 18), (82, 22), (66, -2), (26, 10)])
            + Art.both([(24, 18), (66, 36), (78, 72), (68, 76), (56, 44), (20, 26)])
        let abdomen = Art.oval(0, 24, 34, 40, 0)
        let head = Art.disc(0, -24, 22)
        let mark = [
            Art.poly([(-10, 12), (10, 12), (0, 26)]),
            Art.poly([(0, 26), (10, 40), (-10, 40)]),
        ]
        let eyes = [Art.disc(-8, -32, 5), Art.disc(8, -32, 5)]
        return Art.icon("Spider", [
            Art.part("Outline", "#14101A", Art.edge(legs + [abdomen, head], 5)),
            Art.part("Spider Legs", "#322A42", legs),
            Art.part("Abdomen", "#241E30", [abdomen]),
            Art.part("Head Thorax", "#3B324D", [head]),
            Art.part("Hourglass Mark", "#E8344E", mark),
            Art.part("Shiny Eyes", "#FFF2A6", eyes),
        ])
    }()

    // G48 Carved Pumpkin
    private static let carvedPumpkin = {
        let body = Art.oval(0, 12, 82, 64, 0)
        let stem = Art.soft([(-10, -48), (-6, -82), (18, -86), (16, -68), (8, -48)])
        let ribs = [Art.oval(-36, 12, 22, 58, 0), Art.oval(36, 12, 22, 58, 0)]
        let glow = [
            Art.poly([(-42, -16), (-18, -28), (-14, 2)]),
            Art.poly([(42, -16), (18, -28), (14, 2)]),
            Art.poly([(0, 2), (9, 16), (-9, 16)]),
            Art.poly([(-44, 28), (-22, 42), (0, 32), (22, 42), (44, 28), (30, 52), (0, 46), (-30, 52)]),
        ]
        return Art.icon("Carved Pumpkin", [
            Art.part("Outline", "#2E1608", Art.edge([body, stem], 6)),
            Art.part("Vine Stem", "#4B8236", [stem]),
            Art.part("Pumpkin Body", "#E86E1C", [body]),
            Art.part("Gourd Ribs", "#FF8C33", ribs),
            Art.part("Carved Glow", "#FFE659", glow),
        ])
    }()

    // G49 Reaper Scythe
    private static let reaperScythe = {
        let haft = Art.bar(-42, 84, 34, -76, 7)
        let blade = Art.soft([(30, -76), (-24, -84), (-82, -48), (-88, -14), (-44, -44), (24, -52)])
        let edge = Art.soft([(-84, -22), (-74, -48), (-20, -74), (22, -68), (-18, -64), (-64, -42)])
        let collar = Art.slab(28, -64, 14, 14, 4)
        return Art.icon("Reaper Scythe", [
            Art.part("Outline", "#151620", Art.edge([haft, blade, collar], 6)),
            Art.part("Wooden Haft", "#4E3832", [haft]),
            Art.part("Scythe Blade", "#8C9AB0", [blade]),
            Art.part("Honed Edge", "#E8F0FA", [edge]),
            Art.part("Collar Wrap", "#B82840", [collar]),
        ])
    }()

    // G50 Bedsheet Ghost
    private static let bedsheetGhost = {
        let sheet = Art.soft([(-52, 74), (-66, 22), (-54, -54), (0, -86), (54, -54), (66, 22), (52, 74), (28, 56), (0, 78), (-28, 56)])
        let shade = Art.soft([(-52, 54), (-26, 44), (0, 62), (26, 44), (52, 54), (44, 72), (24, 56), (0, 74), (-24, 56), (-44, 72)])
        let eyes = [Art.oval(-20, -18, 9, 13, 0), Art.oval(20, -18, 9, 13, 0)]
        let cheeks = [Art.oval(-34, 4, 10, 6, 0), Art.oval(34, 4, 10, 6, 0)]
        return Art.icon("Bedsheet Ghost", [
            Art.part("Outline", "#3A3654", Art.edge([sheet], 6)),
            Art.part("Ghost Sheet", "#F6F5FC", [sheet]),
            Art.part("Sheet Shade", "#D4D2EB", [shade]),
            Art.part("Spooky Eyes", "#242236", eyes + [Art.oval(0, 6, 8, 10, 0)]),
            Art.part("Rosy Cheeks", "#FFA6BE", cheeks, opacity: 0.8),
        ])
    }()

    // G51 One-Eyed Umbrella
    private static let oneEyedUmbrella = {
        let canopy = Art.soft([(0, -88), (54, -18), (64, 24), (22, 16), (0, 26), (-22, 16), (-64, 24), (-54, -18)])
        let leg = Art.bar(0, 24, 0, 74, 7)
        let clog = [Art.slab(6, 76, 26, 8, 3), Art.slab(-4, 86, 6, 6, 2), Art.slab(16, 86, 6, 6, 2)]
        let tongue = Art.soft([(-10, 12), (22, 24), (36, 48), (12, 50), (-12, 24)])
        return Art.icon("One-Eyed Umbrella", [
            Art.part("Outline", "#241620", Art.edge([canopy, leg, tongue] + clog, 5)),
            Art.part("Wooden Clog", "#A66E3C", [leg] + clog),
            Art.part("Umbrella Canopy", "#D94436", [canopy]),
            Art.part("Canopy Ribs", "#F2A83B", [Art.bar(0, -80, -34, 16, 3), Art.bar(0, -80, 34, 16, 3)]),
            Art.part("Giant Eye", "#FFFBF0", [Art.oval(0, -24, 24, 18, 0)]),
            Art.part("Eye Pupil", "#1F1B26", [Art.disc(4, -24, 10)]),
            Art.part("Playful Tongue", "#FF6B94", [tongue]),
        ])
    }()

    // G52 Kappa
    private static let kappa = {
        let face = Art.oval(0, 10, 66, 58, 0)
        let hair = Art.soft([(-68, 4), (-70, -34), (-44, -56), (44, -56), (70, -34), (68, 4), (48, -14), (22, -24), (-22, -24), (-48, -14)])
        let dish = Art.oval(0, -48, 34, 14, 0)
        let beak = Art.poly([(-20, 20), (0, 8), (20, 20), (0, 38)])
        let eyes = [Art.disc(-26, 2, 9), Art.disc(26, 2, 9)]
        return Art.icon("Kappa", [
            Art.part("Outline", "#1A3322", Art.edge([face, hair, dish], 6)),
            Art.part("Kappa Face", "#52B868", [face]),
            Art.part("Hair Fringe", "#255936", [hair]),
            Art.part("Water Dish", "#9EE8FF", [dish]),
            Art.part("Yellow Beak", "#F2C438", [beak]),
            Art.part("Eyes", "#1C2420", eyes),
        ])
    }()

    // G53 Tanuki
    private static let tanuki = {
        let face = Art.oval(0, 14, 70, 56, 0)
        let ears = [Art.disc(-48, -32, 22), Art.disc(48, -32, 22)]
        let mask = [Art.oval(-28, 6, 22, 16, -14), Art.oval(28, 6, 22, 16, 14)]
        let snout = Art.oval(0, 30, 26, 20, 0)
        let leaf = Art.soft([(-42, -46), (-20, -68), (0, -78), (20, -68), (42, -46), (0, -32)])
        let eyesNose = [Art.disc(-26, 4, 7), Art.disc(26, 4, 7), Art.oval(0, 24, 9, 6, 0)]
        return Art.icon("Tanuki", [
            Art.part("Outline", "#2B1E16", Art.edge([face, leaf] + ears, 6)),
            Art.part("Fur Face", "#B58250", [face] + ears),
            Art.part("Eye Mask", "#4A3222", mask),
            Art.part("Snout Patch", "#F2E2C9", [snout]),
            Art.part("Leaf Hat", "#4EB354", [leaf]),
            Art.part("Eyes and Nose", "#1E1815", eyesNose),
        ])
    }()

    // G54 Moss Spirit
    private static let mossSpirit = {
        let body = Art.soft([(-68, 22), (-62, -32), (-22, -56), (22, -56), (62, -32), (68, 22), (46, 66), (-46, 66)])
        let shade = Art.soft([(-58, 28), (-24, 46), (24, 46), (58, 28), (42, 62), (-42, 62)])
        let sprout = [
            Art.bar(0, -52, 0, -74, 4),
            Art.oval(-16, -74, 16, 8, -28),
            Art.oval(16, -74, 16, 8, 28),
        ]
        let eyes = [Art.disc(-22, 4, 10), Art.disc(22, 4, 10)]
        let dapples = [Art.disc(-36, -24, 7), Art.disc(34, -20, 8), Art.disc(0, -34, 6)]
        return Art.icon("Moss Spirit", [
            Art.part("Outline", "#1A3320", Art.edge([body] + sprout, 6)),
            Art.part("Moss Body", "#4BA858", [body]),
            Art.part("Velvet Shade", "#2E733B", [shade]),
            Art.part("Crown Sprout", "#8CE06C", sprout),
            Art.part("Forest Eyes", "#FFF6C4", eyes),
            Art.part("Light Dapples", "#88DB8A", dapples, opacity: 0.7),
        ])
    }()

    // G55 Skull Candle
    private static let skullCandle = {
        let cranium = Art.oval(0, 12, 58, 48, 0)
        let jaw = Art.slab(0, 56, 36, 22, 8)
        let candle = Art.slab(0, -34, 20, 24, 4)
        let flame = Art.flame(30, 16, y: -74)
        let sockets = [Art.disc(-22, 14, 14), Art.disc(22, 14, 14), Art.poly([(0, 28), (7, 42), (-7, 42)])]
        return Art.icon("Skull Candle", [
            Art.part("Outline", "#201824", Art.edge([cranium, jaw, candle, flame], 5)),
            Art.part("Ivory Skull", "#EFE7D6", [cranium, jaw]),
            Art.part("Eye Sockets", "#262030", sockets),
            Art.part("Wax Candle", "#C82D42", [candle, Art.oval(-12, -16, 7, 12, 0)]),
            Art.part("Candle Flame", "#FFC83D", [flame, Art.flame(16, 8, y: -66)]),
        ])
    }()

    // G56 Stitched Doll
    private static let stitchedDoll = {
        let head = Art.disc(0, -24, 48)
        let body = Art.poly([(-32, 18), (32, 18), (44, 78), (-44, 78)])
        let arms = [Art.oval(-48, 38, 22, 12, -26), Art.oval(48, 38, 22, 12, 26)]
        let patch = Art.slab(18, 48, 16, 16, 3)
        let buttonEye = [Art.disc(-18, -26, 11), Art.disc(-21, -28, 2.5), Art.disc(-15, -24, 2.5)]
        let stitches = [
            Art.bar(10, -34, 26, -18, 3), Art.bar(26, -34, 10, -18, 3),
            Art.bar(-14, -4, 14, -4, 3),
        ]
        return Art.icon("Stitched Doll", [
            Art.part("Outline", "#241E2B", Art.edge([head, body] + arms, 5)),
            Art.part("Cloth Body", "#B8A5C4", [head, body] + arms),
            Art.part("Patchwork", "#847299", [patch]),
            Art.part("Button Eye", "#362B47", [buttonEye[0]]),
            Art.part("Stitch Marks", "#261E30", stitches),
            Art.part("Neck Ribbon", "#E04868", [Art.slab(0, 20, 26, 7, 4), buttonEye[1], buttonEye[2]]),
        ])
    }()

    // G57 Winged Eyeball
    private static let wingedEyeball = {
        let wings = Art.both([(34, -8), (82, -52), (94, -14), (72, 6), (82, 24), (48, 30), (32, 14)])
        let orb = Art.disc(0, 4, 46)
        let iris = Art.disc(0, 4, 24)
        let pupil = Art.oval(0, 4, 7, 18, 0)
        return Art.icon("Winged Eyeball", [
            Art.part("Outline", "#20142A", Art.edge(wings + [orb], 5)),
            Art.part("Feathered Wings", "#D4CBE6", wings),
            Art.part("Sclera Orb", "#FAF7F2", [orb]),
            Art.part("Crimson Iris", "#D9325A", [iris]),
            Art.part("Dark Pupil", "#1B1324", [pupil]),
            Art.part("Eye Catchlight", "#FFFFFF", [Art.disc(-10, -6, 6)]),
        ])
    }()

    // MARK: - School & Summer (18 — G58–G75)

    static let schoolSummer: [CompositeVectorIcon] = [
        schoolSatchel,
        morningToast,
        alarmClock,
        flipPhone,
        pencil,
        instantCamera,
        milkCarton,
        bicycleBell,
        pigIncenseHolder,
        watermelonSlice,
        marbleSoda,
        icePop,
        sunflower,
        swimRing,
        hornedBeetle,
        cicada,
        handheldSparkler,
        roundPaperFan,
    ]

    // G58 School Satchel
    private static let schoolSatchel = {
        let body = Art.slab(0, 6, 66, 76, 16)
        let flap = Art.slab(0, -10, 62, 54, 14)
        let handle = Art.arcBand(0, -64, 28, 18, -75, 75)
        let straps = [Art.slab(-68, 22, 8, 34, 4), Art.slab(68, 22, 8, 34, 4)]
        let clasp = Art.slab(0, 42, 12, 16, 4)
        return Art.icon("School Satchel", [
            Art.part("Outline", "#3A141A", Art.edge([body, handle] + straps, 6)),
            Art.part("Side Straps", "#9E1F2E", straps + [handle]),
            Art.part("Satchel Body", "#B82538", [body]),
            Art.part("Front Flap", "#DB3248", [flap]),
            Art.part("Silver Clasp", "#E2E8F0", [clasp]),
            Art.part("Leather Shine", "#FF9EAA", [Art.bar(-44, -46, 44, -46, 4)], opacity: 0.65),
        ])
    }()

    // G59 Morning Toast
    private static let morningToast = {
        let crust = Art.soft([(-68, -46), (-56, -78), (22, -78), (36, -54), (66, -34), (66, 74), (-68, 74)])
        let crumb = Art.soft([(-54, -38), (-44, -64), (16, -64), (26, -42), (52, -26), (52, 60), (-54, 60)])
        let butter = Art.slab(-4, 6, 24, 20, 6)
        let melt = Art.oval(-4, 18, 28, 10, 0)
        return Art.icon("Morning Toast", [
            Art.part("Outline", "#4A2A10", Art.edge([crust], 6)),
            Art.part("Bread Crust", "#B86F2E", [crust]),
            Art.part("Toast Crumb", "#F7E2B5", [crumb]),
            Art.part("Butter Melt", "#FFE270", [melt]),
            Art.part("Butter Pat", "#FFF3A8", [butter]),
        ], turn: -8)
    }()

    // G60 Alarm Clock
    private static let alarmClock = {
        let body = Art.disc(0, 12, 66)
        let bells = [Art.disc(-48, -48, 24), Art.disc(48, -48, 24)]
        let feet = [Art.bar(-36, 68, -48, 86, 7), Art.bar(36, 68, 48, 86, 7)]
        let face = Art.disc(0, 12, 52)
        let hands = [Art.bar(0, 12, 0, -24, 4), Art.bar(0, 12, 26, 22, 4), Art.disc(0, 12, 7)]
        return Art.icon("Alarm Clock", [
            Art.part("Outline", "#2E1518", Art.edge([body] + bells + feet, 5)),
            Art.part("Twin Bells", "#F2C446", bells + feet + [Art.bar(0, -52, 0, -70, 5)]),
            Art.part("Clock Body", "#E03846", [body]),
            Art.part("Clock Face", "#FFFBF2", [face]),
            Art.part("Clock Hands", "#242632", hands),
            Art.part("Bell Glint", "#FFF5C2", [Art.disc(-54, -54, 6), Art.disc(42, -54, 6)]),
        ])
    }()

    // G61 Flip Phone
    private static let flipPhone = {
        let upper = Art.slab(0, -44, 34, 44, 10)
        let lower = Art.slab(0, 44, 34, 44, 10)
        let hinge = Art.slab(0, 0, 38, 8, 4)
        let screen = Art.slab(0, -44, 24, 32, 4)
        let keys = [
            Art.slab(-14, 26, 7, 5, 2), Art.slab(0, 26, 7, 5, 2), Art.slab(14, 26, 7, 5, 2),
            Art.slab(-14, 42, 7, 5, 2), Art.slab(0, 42, 7, 5, 2), Art.slab(14, 42, 7, 5, 2),
            Art.slab(-14, 58, 7, 5, 2), Art.slab(0, 58, 7, 5, 2), Art.slab(14, 58, 7, 5, 2),
        ]
        let charm = Art.star(5, 16, 7, x: 52, y: 12)
        return Art.icon("Flip Phone", [
            Art.part("Outline", "#2B2238", Art.edge([upper, lower, hinge, charm], 5)),
            Art.part("Phone Shell", "#FF9EC4", [upper, lower]),
            Art.part("Hinge Bar", "#E2E6F0", [hinge]),
            Art.part("Screen Display", "#5EE2FF", [screen]),
            Art.part("Keypad Buttons", "#FFF2F8", keys),
            Art.part("Charm Bead", "#FFD84D", [charm]),
        ], turn: 12)
    }()

    // G62 Pencil
    private static let pencil = {
        let body = Art.poly([(-18, -52), (18, -52), (18, 44), (-18, 44)])
        let cone = Art.poly([(-18, 44), (18, 44), (0, 88)])
        let tip = Art.poly([(-7, 70), (7, 70), (0, 88)])
        let ferrule = Art.slab(0, -60, 19, 10, 3)
        let eraser = Art.slab(0, -78, 18, 12, 6)
        return Art.icon("Pencil", [
            Art.part("Outline", "#2B2216", Art.edge([body, cone, ferrule, eraser], 5)),
            Art.part("Pencil Body", "#F5C438", [body]),
            Art.part("Wood Cone", "#EED2A4", [cone]),
            Art.part("Graphite Tip", "#2D303A", [tip]),
            Art.part("Metal Ferrule", "#C2CCD9", [ferrule]),
            Art.part("Pink Eraser", "#FF8CA8", [eraser]),
        ], turn: 38)
    }()

    // G63 Instant Camera
    private static let instantCamera = {
        let body = Art.slab(0, -10, 74, 58, 14)
        let photo = Art.slab(0, 60, 48, 28, 4)
        let printInner = Art.slab(0, 56, 38, 18, 2)
        let lens = Art.disc(0, -8, 30)
        let glass = Art.disc(0, -8, 18)
        let stripe = [Art.bar(-12, -64, -12, 42, 4), Art.bar(0, -64, 0, 42, 4), Art.bar(12, -64, 12, 42, 4)]
        return Art.icon("Instant Camera", [
            Art.part("Outline", "#24222E", Art.edge([body, photo], 6)),
            Art.part("Photo Print", "#FFFFFF", [photo]),
            Art.part("Photo Sky", "#72C8FF", [printInner]),
            Art.part("Camera Body", "#F7F2E8", [body]),
            Art.part("Rainbow Stripe", "#FF6B7A", stripe),
            Art.part("Lens Barrel", "#2E3342", [lens, Art.slab(46, -42, 12, 8, 3)]),
            Art.part("Lens Glass", "#52D0FF", [glass, Art.disc(-6, -14, 5)]),
        ])
    }()

    // G64 Milk Carton
    private static let milkCarton = {
        let box = Art.poly([(-48, -32), (48, -32), (48, 82), (-48, 82)])
        let roof = Art.poly([(-48, -32), (-24, -74), (24, -74), (48, -32)])
        let tab = Art.slab(0, -78, 26, 8, 3)
        let stripes = [Art.slab(0, -14, 48, 12, 2), Art.slab(0, 62, 48, 12, 2)]
        let side = Art.poly([(22, -32), (48, -32), (48, 82), (22, 82)])
        let drop = Art.tear(-10, 22, 22, 14)
        return Art.icon("Milk Carton", [
            Art.part("Outline", "#1E304A", Art.edge([box, roof, tab], 6)),
            Art.part("Carton Body", "#FAFBFD", [box, roof]),
            Art.part("Gable Roof", "#DCE8F7", [tab, side]),
            Art.part("Blue Stripes", "#3D8AF0", stripes),
            Art.part("Milk Emblem", "#5CC8FF", [drop]),
        ])
    }()

    // G65 Bicycle Bell
    private static let bicycleBell = {
        let dome = Art.dome(-62, 34, 72)
        let base = Art.slab(0, 44, 78, 12, 6)
        let lever = Art.bar(58, 34, 88, 16, 7)
        let cap = Art.slab(0, -68, 14, 8, 4)
        return Art.icon("Bicycle Bell", [
            Art.part("Outline", "#1E2430", Art.edge([dome, base, lever, cap], 6)),
            Art.part("Base Collar", "#2C3340", [base]),
            Art.part("Thumb Lever", "#E04848", [lever, Art.disc(88, 16, 8)]),
            Art.part("Chrome Dome", "#CBD5E3", [dome]),
            Art.part("Center Cap", "#8593A8", [cap]),
            Art.part("Metal Shine", "#FFFFFF", [Art.oval(-28, -24, 22, 10, -36)], opacity: 0.85),
        ])
    }()

    // G66 Pig Incense Holder
    private static let pigIncenseHolder = {
        let body = Art.oval(0, 14, 72, 58, 0)
        let ears = [Art.poly([(-48, -34), (-32, -72), (-12, -40)]), Art.poly([(48, -34), (32, -72), (12, -40)])]
        let snout = Art.oval(0, 22, 36, 26, 0)
        let coil = Art.oval(0, 24, 22, 14, 0)
        let wisp = Art.soft([(-4, -44), (-14, -64), (2, -88), (16, -84), (4, -64), (10, -44)])
        let eyes = [Art.disc(-36, -6, 6), Art.disc(36, -6, 6)]
        return Art.icon("Pig Incense Holder", [
            Art.part("Outline", "#3A2824", Art.edge([body] + ears, 6)),
            Art.part("Pig Ears", "#E6C7B8", ears),
            Art.part("Ceramic Body", "#F5E4DA", [body]),
            Art.part("Snout Opening", "#4A2E2A", [snout] + eyes),
            Art.part("Incense Coil", "#42B862", [coil]),
            Art.part("Smoke Wisp", "#DDE8F2", [wisp], opacity: 0.8),
        ])
    }()

    // G67 Watermelon Slice
    private static let watermelonSlice = {
        let rind = Art.slice(86, 90, 270, x: 0, y: -22, isFlat: true)
        let pith = Art.slice(74, 90, 270, x: 0, y: -22, isFlat: true)
        let flesh = Art.slice(66, 90, 270, x: 0, y: -22, isFlat: true)
        let seeds = [
            Art.oval(-28, 4, 4, 8, 20),
            Art.oval(0, 14, 4, 8, 0),
            Art.oval(28, 4, 4, 8, -20),
            Art.oval(-14, -10, 4, 7, 10),
            Art.oval(14, -10, 4, 7, -10),
        ]
        return Art.icon("Watermelon Slice", [
            Art.part("Outline", "#1A3B22", Art.edge([rind], 6)),
            Art.part("Green Rind", "#2F9E44", [rind]),
            Art.part("White Pith", "#F2F7E8", [pith]),
            Art.part("Juicy Flesh", "#F03E54", [flesh]),
            Art.part("Watermelon Seeds", "#241E22", seeds),
        ], turn: -10)
    }()

    // G68 Marble Soda
    private static let marbleSoda = {
        let bottle = Art.soft([(-20, -76), (20, -76), (18, -42), (34, -22), (34, 78), (-34, 78), (-34, -22), (-18, -42)])
        let liquid = Art.slab(0, 30, 28, 44, 6)
        let cap = Art.slab(0, -80, 22, 10, 4)
        let label = Art.slab(0, 22, 28, 18, 3)
        let marble = Art.disc(0, -42, 11)
        return Art.icon("Marble Soda", [
            Art.part("Outline", "#183B54", Art.edge([bottle, cap], 5)),
            Art.part("Glass Bottle", "#B8F2FF", [bottle]),
            Art.part("Soda Liquid", "#5CC8FF", [liquid]),
            Art.part("Bottle Cap", "#246BCE", [cap]),
            Art.part("Glass Marble", "#E8FCFF", [marble, Art.disc(-8, 56, 4), Art.disc(10, 46, 5)]),
            Art.part("Paper Label", "#FFFDF5", [label]),
        ])
    }()

    // G69 Ice Pop
    private static let icePop = {
        let stick = Art.slab(0, 62, 10, 30, 6)
        let bar = Art.slab(0, -16, 44, 62, 24)
        let grooves = [Art.slab(-16, -14, 7, 36, 4), Art.slab(16, -14, 7, 36, 4)]
        let drop = Art.tear(48, 22, 16, 10)
        return Art.icon("Ice Pop", [
            Art.part("Outline", "#1B4666", Art.edge([stick, bar, drop], 6)),
            Art.part("Wooden Stick", "#DEB580", [stick]),
            Art.part("Ice Bar", "#5CD4FF", [bar]),
            Art.part("Bar Grooves", "#32A8E0", grooves),
            Art.part("Melting Drop", "#8CE6FF", [drop]),
            Art.part("Frost Shine", "#FFFFFF", [Art.bar(-28, -56, -28, -22, 4)], opacity: 0.78),
        ], turn: 14)
    }()

    // G70 Sunflower
    private static let sunflower = {
        let outer = (0..<10).map { Art.petal(18, notch: 0, length: 84, turn: Double($0) * 36) }
        let inner = (0..<10).map { Art.petal(14, notch: 0, length: 68, turn: Double($0) * 36 + 18) }
        let leaves = [Art.oval(-56, 56, 26, 12, -32), Art.oval(56, 56, 26, 12, 32)]
        let center = Art.disc(0, 0, 38)
        let dots = [Art.disc(-12, -10, 4), Art.disc(12, -10, 4), Art.disc(0, 4, 4), Art.disc(-12, 14, 4), Art.disc(12, 14, 4)]
        return Art.icon("Sunflower", [
            Art.part("Outline", "#3A2810", Art.edge([Art.disc(0, 0, 82)] + leaves, 5)),
            Art.part("Green Leaves", "#3FA64C", leaves),
            Art.part("Outer Petals", "#FFD036", outer),
            Art.part("Inner Petals", "#F5A022", inner),
            Art.part("Seed Center", "#5C3820", [center]),
            Art.part("Center Glint", "#94623B", dots),
        ])
    }()

    // G71 Swim Ring
    private static let swimRing = {
        let base = [Art.disc(0, 0, 84), Art.disc(0, 0, 36, isHole: true)]
        let stripes = [0.0, 90, 180, 270].map { Art.arcBand(0, 0, 84, 36, $0 - 20, $0 + 20) }
        let valve = Art.disc(56, -56, 9)
        return Art.icon("Swim Ring", [
            Art.part("Outline", "#592030", [Art.disc(0, 0, 90), Art.disc(0, 0, 30, isHole: true)]),
            Art.part("Ring Base", "#FFF7F5", base),
            Art.part("Coral Stripes", "#FF5C77", stripes),
            Art.part("Air Valve", "#FFD047", [valve]),
            Art.part("Gloss Shine", "#FFFFFF", [Art.arcBand(0, 0, 74, 62, -65, -15)], opacity: 0.7),
        ])
    }()

    // G72 Horned Beetle
    private static let hornedBeetle = {
        let legs = Art.both([(24, -12), (66, -34), (78, -22), (32, 0)])
            + Art.both([(28, 12), (76, 12), (76, 24), (28, 24)])
            + Art.both([(22, 34), (66, 62), (56, 72), (16, 44)])
        let shell = Art.oval(0, 22, 46, 54, 0)
        let head = Art.oval(0, -34, 30, 20, 0)
        let horn = Art.poly([(-8, -40), (-8, -72), (-26, -88), (-16, -94), (0, -78), (16, -94), (26, -88), (8, -72), (8, -40)])
        return Art.icon("Horned Beetle", [
            Art.part("Outline", "#221410", Art.edge(legs + [shell, head, horn], 5)),
            Art.part("Beetle Legs", "#4A2C22", legs),
            Art.part("Shell Carapace", "#783E28", [shell, head]),
            Art.part("Head Horn", "#52281A", [horn]),
            Art.part("Wing Seam", "#361A10", [Art.bar(0, -14, 0, 72, 3)]),
            Art.part("Shell Gloss", "#C98562", [Art.oval(-18, 12, 10, 22, 12)], opacity: 0.7),
        ])
    }()

    // G73 Cicada
    private static let cicada = {
        let wings = Art.both([(14, -22), (76, 8), (64, 78), (22, 62), (10, 12)])
        let body = Art.oval(0, 4, 24, 54, 0)
        let head = Art.slab(0, -44, 30, 14, 10)
        let eyes = [Art.disc(-30, -44, 10), Art.disc(30, -44, 10)]
        let veins = [Art.bar(18, -8, 56, 36, 2.5), Art.bar(-18, -8, -56, 36, 2.5)]
        return Art.icon("Cicada", [
            Art.part("Outline", "#24281C", Art.edge(wings + eyes + [body, head], 5)),
            Art.part("Translucent Wings", "#C8E8D8", wings, opacity: 0.85),
            Art.part("Wing Veins", "#7AA690", veins),
            Art.part("Cicada Body", "#6A5A3E", [body, head]),
            Art.part("Side Eyes", "#2B2218", eyes),
        ])
    }()

    // G74 Handheld Sparkler
    private static let handheldSparkler = {
        let stem = Art.bar(-74, -80, -10, -12, 6)
        let bead = Art.disc(0, 0, 14)
        let sparks = (0..<8).map { Art.spoke(Double($0) * 45 + 12, 18, 76, 3.5) }
        let outer = (0..<8).map { i -> Art.Contour in
            let p = Art.point(82, Double(i) * 45 + 34, 0, 0)
            return Art.disc(p.x, p.y, 4.5)
        }
        return Art.icon("Handheld Sparkler", [
            Art.part("Outline", "#3A1E14", Art.edge([stem, bead], 5)),
            Art.part("Paper Stem", "#E85B7A", [stem]),
            Art.part("Gold Sparks", "#FFA82B", sparks),
            Art.part("Outer Needles", "#FFE46B", outer),
            Art.part("Ember Core", "#FF542E", [bead]),
            Art.part("White Flash", "#FFFFFF", [Art.star(4, 16, 6, x: 0, y: 0)]),
        ])
    }()

    // G75 Round Paper Fan
    private static let roundPaperFan = {
        let handle = Art.slab(0, 62, 9, 28, 4)
        let fan = Art.oval(0, -14, 72, 62, 0)
        let wave = Art.soft([(-64, 12), (-32, -8), (0, 12), (32, -8), (64, 12), (48, 38), (0, 44), (-48, 38)])
        let ribs = [Art.bar(0, 38, -36, -34, 2.5), Art.bar(0, 38, 0, -48, 2.5), Art.bar(0, 38, 36, -34, 2.5)]
        let blossom = Art.star(5, 16, 7, x: 24, y: -32)
        return Art.icon("Round Paper Fan", [
            Art.part("Outline", "#243044", Art.edge([handle, fan], 6)),
            Art.part("Bamboo Handle", "#C9964B", [handle]),
            Art.part("Fan Paper", "#FAF6EC", [fan]),
            Art.part("Summer Wave", "#3888E0", [wave]),
            Art.part("Fan Ribs", "#D4B478", ribs, opacity: 0.7),
            Art.part("Fan Blossom", "#FF6B94", [blossom]),
        ])
    }()

    // MARK: - Sports & Travel (15 — G76–G90)

    static let sportsTravel: [CompositeVectorIcon] = [
        basketball,
        volleyball,
        soccerBall,
        baseball,
        shuttlecock,
        sneaker,
        whistle,
        trophy,
        stopwatch,
        driftCar,
        scooter,
        steamTrain,
        airship,
        hotAirBalloon,
        sailingShip,
    ]

    // G76 Basketball
    private static let basketball = {
        let ball = Art.disc(0, 0, 84)
        let seams = [
            Art.bar(-82, 0, 82, 0, 4),
            Art.bar(0, -82, 0, 82, 4),
            Art.arcBand(-78, 0, 56, 48, 38, 142),
            Art.arcBand(78, 0, 56, 48, 218, 322),
        ]
        return Art.icon("Basketball", [
            Art.part("Outline", "#3A1A0A", [Art.disc(0, 0, 90)]),
            Art.part("Ball Leather", "#F07024", [ball]),
            Art.part("Ball Shade", "#D45614", [Art.crescent(84)], opacity: 0.45),
            Art.part("Court Seams", "#261B18", seams),
            Art.part("Highlight", "#FFB47A", [Art.oval(-32, -38, 18, 9, -36)], opacity: 0.72),
        ])
    }()

    // G77 Volleyball
    private static let volleyball = {
        let ball = Art.disc(0, 0, 84)
        let blue = Art.slice(82, -30, 90)
        let gold = Art.slice(82, 90, 210)
        let seams = [
            Art.bar(0, 0, 0, -82, 3.5),
            Art.bar(0, 0, 72, 42, 3.5),
            Art.bar(0, 0, -72, 42, 3.5),
            Art.arcBand(0, 0, 56, 50, -30, 90),
            Art.arcBand(0, 0, 56, 50, 90, 210),
        ]
        return Art.icon("Volleyball", [
            Art.part("Outline", "#1E2B44", [Art.disc(0, 0, 90)]),
            Art.part("White Panels", "#FAFBFD", [ball]),
            Art.part("Blue Panels", "#2E74D9", [blue]),
            Art.part("Gold Panels", "#F7C83E", [gold]),
            Art.part("Panel Seams", "#243044", seams),
            Art.part("Ball Glint", "#FFFFFF", [Art.oval(-28, -38, 18, 8, -32)], opacity: 0.72),
        ])
    }()

    // G78 Soccer Ball
    private static let soccerBall = {
        let ball = Art.disc(0, 0, 84)
        let center = Art.poly((0..<5).map { Art.point(30, Double($0) * 72) })
        let outer = (0..<5).map { i -> Art.Contour in
            let p = Art.point(76, Double(i) * 72)
            return Art.disc(p.x, p.y, 16)
        }
        let seams = (0..<5).map { Art.spoke(Double($0) * 72, 26, 70, 3) }
        return Art.icon("Soccer Ball", [
            Art.part("Outline", "#181C24", [Art.disc(0, 0, 90)]),
            Art.part("White Shell", "#F7F9FC", [ball]),
            Art.part("Panel Seams", "#464D5C", seams),
            Art.part("Black Panels", "#222630", [center] + outer),
            Art.part("Gloss Spot", "#FFFFFF", [Art.oval(-30, -34, 14, 7, -38)], opacity: 0.8),
        ])
    }()

    // G79 Baseball
    private static let baseball = {
        let ball = Art.disc(0, 0, 84)
        let seams = [
            Art.arcBand(-76, 0, 52, 46, 34, 146),
            Art.arcBand(76, 0, 52, 46, 214, 326),
        ]
        let ticks = [-34.0, -12, 12, 34].flatMap { y in
            [Art.bar(-36, y - 5, -24, y + 5, 2.5), Art.bar(36, y - 5, 24, y + 5, 2.5)]
        }
        return Art.icon("Baseball", [
            Art.part("Outline", "#2E2624", [Art.disc(0, 0, 90)]),
            Art.part("Leather Cover", "#FCF8F0", [ball]),
            Art.part("Cover Shade", "#E0D6C6", [Art.crescent(84)], opacity: 0.55),
            Art.part("Red Seams", "#D92B3A", seams),
            Art.part("Stitch Ticks", "#D92B3A", ticks),
        ])
    }()

    // G80 Shuttlecock
    private static let shuttlecock = {
        let skirt = Art.poly([(-48, -74), (48, -74), (24, 32), (-24, 32)])
        let cork = Art.oval(0, 44, 24, 26, 0)
        let ribs = [Art.bar(-32, -70, -14, 30, 3), Art.bar(0, -72, 0, 30, 3), Art.bar(32, -70, 14, 30, 3)]
        let band = Art.slab(0, 30, 25, 6, 2)
        return Art.icon("Shuttlecock", [
            Art.part("Outline", "#202636", Art.edge([skirt, cork], 6)),
            Art.part("Feather Skirt", "#FAFBFD", [skirt]),
            Art.part("Feather Ribs", "#B8C6DA", ribs + [Art.bar(-38, -32, 38, -32, 3)]),
            Art.part("Cork Tip", "#F2E2C4", [cork]),
            Art.part("Collar Stripe", "#E03846", [band]),
        ], turn: -36)
    }()

    // G81 Sneaker
    private static let sneaker = {
        let sole = Art.slab(0, 44, 84, 16, 10)
        let upper = Art.soft([(-78, 32), (-74, -26), (-36, -42), (-14, -14), (28, -4), (78, 12), (80, 34)])
        let stripe = Art.poly([(-48, 22), (-14, -4), (16, 2), (-20, 26)])
        let laces = [Art.bar(-12, -22, 6, -12, 3.5), Art.bar(2, -12, 20, -2, 3.5)]
        let toe = Art.oval(60, 22, 22, 12, 8)
        return Art.icon("Sneaker", [
            Art.part("Outline", "#201B28", Art.edge([sole, upper], 6)),
            Art.part("Foam Sole", "#F5F7FA", [sole]),
            Art.part("Shoe Upper", "#E6384A", [upper]),
            Art.part("Side Stripe", "#FFFFFF", [stripe]),
            Art.part("Shoe Laces", "#FFE480", laces),
            Art.part("Toe Cap", "#FF8594", [toe], opacity: 0.72),
        ])
    }()

    // G82 Whistle
    private static let whistle = {
        let chamber = Art.disc(-20, 16, 46)
        let beak = Art.poly([(-10, -26), (78, -26), (78, -4), (20, 24)])
        let ring = [Art.disc(-72, -12, 14), Art.disc(-72, -12, 7, isHole: true)]
        let slot = Art.poly([(14, -26), (36, -26), (26, -12)])
        return Art.icon("Whistle", [
            Art.part("Outline", "#1A2230", Art.edge([chamber, beak, Art.disc(-72, -12, 14)], 6)),
            Art.part("Lanyard Ring", "#9AA8BD", ring),
            Art.part("Whistle Body", "#CFD8E6", [chamber, beak]),
            Art.part("Chamber Side", "#8A9AB0", [Art.disc(-20, 16, 28)]),
            Art.part("Sound Slot", "#202634", [slot]),
            Art.part("Chrome Shine", "#FFFFFF", [Art.bar(-8, -16, 62, -16, 3.5)], opacity: 0.8),
        ])
    }()

    // G83 Trophy
    private static let trophy = {
        let cup = Art.soft([(-52, -74), (52, -74), (42, 6), (0, 26), (-42, 6)])
        let handles = Art.both([(48, -58), (78, -48), (72, -8), (36, 0), (38, -12), (60, -18), (64, -40), (46, -46)])
        let stem = Art.slab(0, 40, 14, 18, 4)
        let base = Art.poly([(-44, 78), (-34, 54), (34, 54), (44, 78)])
        let plaque = Art.slab(0, 66, 20, 7, 2)
        return Art.icon("Trophy", [
            Art.part("Outline", "#3A260C", Art.edge([cup, stem, base] + handles, 5)),
            Art.part("Cup Handles", "#E0A830", handles),
            Art.part("Trophy Cup", "#FFD047", [cup, stem]),
            Art.part("Pedestal Base", "#6B3E26", [base]),
            Art.part("Name Plaque", "#F7E29C", [plaque]),
            Art.part("Gold Glint", "#FFF8D6", [Art.star(4, 18, 6, x: 0, y: -34)]),
        ])
    }()

    // G84 Stopwatch
    private static let stopwatch = {
        let outer = Art.disc(0, 12, 68)
        let plunger = [Art.slab(0, -68, 16, 12, 4), Art.bar(0, -56, 0, -64, 7)]
        let pusher = Art.bar(46, -34, 58, -46, 6)
        let dial = Art.disc(0, 12, 54)
        let arc = Art.slice(46, 0, 110, x: 0, y: 12)
        let hand = [Art.bar(0, 12, 28, -22, 4), Art.disc(0, 12, 7)]
        return Art.icon("Stopwatch", [
            Art.part("Outline", "#1A2230", Art.edge([outer, pusher] + plunger, 5)),
            Art.part("Top Plunger", "#9AA8BD", plunger + [pusher]),
            Art.part("Chrome Case", "#D4DFEE", [outer]),
            Art.part("Dial Face", "#FFFFFF", [dial]),
            Art.part("Split Arc", "#6EE0FF", [arc], opacity: 0.72),
            Art.part("Sweep Hand", "#E03846", hand),
        ])
    }()

    // G85 Drift Car
    private static let driftCar = {
        let upper = Art.poly([(-84, 12), (-68, -14), (-28, -42), (34, -42), (66, -12), (86, 6), (86, 26), (-84, 26)])
        let lower = Art.slab(0, 32, 86, 12, 5)
        let cabin = Art.poly([(-52, -12), (-24, -34), (28, -34), (52, -12)])
        let wheels = [Art.disc(-48, 44, 20), Art.disc(48, 44, 20)]
        let hubs = [Art.disc(-48, 44, 9), Art.disc(48, 44, 9)]
        let lights = [Art.slab(74, 4, 10, 6, 2), Art.slab(-76, 8, 8, 6, 2)]
        return Art.icon("Drift Car", [
            Art.part("Outline", "#181B24", Art.edge([upper, lower] + wheels, 5)),
            Art.part("Upper Body", "#FAFBFD", [upper]),
            Art.part("Lower Trim", "#262A36", [lower]),
            Art.part("Cabin Glass", "#52B8E8", [cabin]),
            Art.part("Alloy Wheels", "#242730", wheels),
            Art.part("Wheel Hubs", "#CBD5E4", hubs),
            Art.part("Headlights", "#FFCC47", lights),
        ])
    }()

    // G86 Scooter
    private static let scooter = {
        let body = Art.soft([(-64, 32), (-58, -6), (-18, 2), (24, 2), (34, -40), (54, -40), (62, 12), (48, 34)])
        let seat = Art.slab(-32, -8, 28, 10, 6)
        let wheels = [Art.disc(-46, 46, 20), Art.disc(48, 46, 20)]
        let lamp = Art.disc(56, -42, 12)
        let trim = [Art.disc(-46, 46, 9), Art.disc(48, 46, 9), Art.bar(36, -54, 48, -54, 4)]
        return Art.icon("Scooter", [
            Art.part("Outline", "#1A2B2E", Art.edge([body, seat, lamp] + wheels, 5)),
            Art.part("Wheels", "#2B303A", wheels),
            Art.part("Scooter Body", "#5AD4B8", [body]),
            Art.part("Seat Cushion", "#5C3A28", [seat]),
            Art.part("Headlamp", "#FFE680", [lamp]),
            Art.part("Chrome Trim", "#E8F0F8", trim),
        ])
    }()

    // G87 Steam Train
    private static let steamTrain = {
        let boiler = Art.slab(14, 10, 48, 26, 8)
        let cab = Art.slab(-48, -6, 26, 42, 4)
        let roof = Art.slab(-48, -50, 32, 8, 3)
        let stack = Art.poly([(36, -16), (32, -48), (58, -48), (54, -16)])
        let catcher = Art.poly([(62, 20), (84, 46), (62, 46)])
        let wheels = [Art.disc(-48, 52, 20), Art.disc(-4, 54, 18), Art.disc(38, 56, 16)]
        let steam = [Art.disc(46, -68, 14), Art.disc(26, -78, 16), Art.disc(4, -74, 12)]
        return Art.icon("Steam Train", [
            Art.part("Outline", "#1A1B24", Art.edge([boiler, cab, roof, stack, catcher] + wheels, 5)),
            Art.part("Steam Puff", "#E6F0FA", steam),
            Art.part("Engine Boiler", "#2D3342", [boiler, cab, stack, catcher]),
            Art.part("Cab Roof", "#C9323B", [roof, Art.slab(-48, -14, 14, 14, 2)]),
            Art.part("Drive Wheels", "#4A5266", wheels),
            Art.part("Brass Trim", "#F2C144", [Art.disc(-48, 52, 7), Art.disc(-4, 54, 6), Art.disc(38, 56, 5), Art.bar(-48, 52, 38, 56, 3)]),
        ])
    }()

    // G88 Airship
    private static let airship = {
        let hull = Art.oval(0, -10, 86, 46, 0)
        let fins = [
            Art.poly([(-66, -42), (-92, -62), (-78, -24)]),
            Art.poly([(-66, 22), (-92, 42), (-78, 4)]),
        ]
        let gondola = Art.slab(6, 50, 30, 14, 6)
        let stripe = Art.oval(0, -10, 84, 14, 0)
        return Art.icon("Airship", [
            Art.part("Outline", "#24202C", Art.edge([hull, gondola] + fins, 5)),
            Art.part("Tail Fins", "#D43848", fins),
            Art.part("Envelope Hull", "#F5EBD6", [hull]),
            Art.part("Hull Stripes", "#D43848", [stripe]),
            Art.part("Gondola Cabin", "#5C4438", [gondola, Art.bar(-12, 36, -12, 44, 3), Art.bar(24, 36, 24, 44, 3)]),
            Art.part("Hull Shine", "#FFFFFF", [Art.oval(14, -32, 36, 8, -4)], opacity: 0.7),
        ])
    }()

    // G89 Hot-Air Balloon
    private static let hotAirBalloon = {
        let balloon = Art.soft([(-68, -20), (-58, -72), (0, -90), (58, -72), (68, -20), (36, 28), (-36, 28)])
        let gold = Art.soft([(-34, -82), (0, -88), (34, -82), (24, 26), (-24, 26)])
        let teal = Art.soft([(-14, -86), (0, -88), (14, -86), (10, 26), (-10, 26)])
        let ropes = [Art.bar(-22, 26, -16, 56, 3), Art.bar(22, 26, 16, 56, 3)]
        let basket = Art.slab(0, 70, 22, 16, 5)
        return Art.icon("Hot-Air Balloon", [
            Art.part("Outline", "#2B1E28", Art.edge([balloon, basket] + ropes, 5)),
            Art.part("Suspension Ropes", "#8C6D4F", ropes),
            Art.part("Balloon Body", "#E63C52", [balloon]),
            Art.part("Gold Gores", "#FFD047", [gold]),
            Art.part("Teal Gores", "#38C2C9", [teal]),
            Art.part("Wicker Basket", "#A66E3C", [basket]),
        ])
    }()

    // G90 Sailing Ship
    private static let sailingShip = {
        let mast = Art.bar(-4, -82, -4, 34, 4.5)
        let pennant = Art.poly([(-4, -82), (32, -72), (-4, -62)])
        let sails = [
            Art.soft([(-2, -56), (48, -36), (56, 18), (-2, 18)]),
            Art.soft([(-10, -48), (-56, -24), (-62, 18), (-10, 18)]),
        ]
        let hull = Art.poly([(-72, 26), (72, 26), (52, 66), (-52, 66)])
        let wave = Art.soft([(-82, 64), (-40, 52), (0, 66), (40, 52), (82, 64), (72, 82), (-72, 82)])
        return Art.icon("Sailing Ship", [
            Art.part("Outline", "#1A2436", Art.edge([mast, pennant, hull, wave] + sails, 5)),
            Art.part("Mast and Pennant", "#D93848", [pennant, mast]),
            Art.part("Billowing Sails", "#FFF8EC", sails),
            Art.part("Timber Hull", "#8C5230", [hull]),
            Art.part("Ocean Wave", "#3894E6", [wave]),
        ])
    }()
}
