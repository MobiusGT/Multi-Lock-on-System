import CoreGraphics
import Foundation

// MARK: - 20i Bounce Guides Batch 2 — Part 2: Stylized Blades (G131–G136), Masks (G137–G144), Snacks (G145–G154), Keepsakes (G155–G163)

private typealias Art = KaraokeIconArt

enum GuidePackBatch2StylizedA {
    // MARK: - Stylized Blades & Battle (6 — G131–G136)

    static let blades: [CompositeVectorIcon] = [
        reverseBladeSword,
        ironSlabSword,
        halfScissorBlade,
        sawStarterHandle,
        telescopingStaff,
        goldenHammer,
    ]

    // G131 Reverse-Blade Sword
    private static let reverseBladeSword = {
        let blade = Art.soft([
            (-92, 42), (-38, 12), (14, -26), (34, -46), (44, -36), (24, -18), (-32, 24), (-86, 52),
        ])
        let innerEdge = Art.soft([
            (-36, 14), (14, -22), (30, -38), (34, -32), (20, -18), (-32, 20), (-82, 48),
        ])
        let guardPlate = Art.oval(40, -40, 9, 22, -40)
        let hilt = Art.poly([(34, -50), (78, -82), (88, -70), (44, -38)])
        let wraps = [
            Art.bar(48, -48, 56, -56, 3),
            Art.bar(60, -56, 68, -64, 3),
            Art.bar(72, -64, 80, -72, 3),
        ]
        return Art.icon("Reverse-Blade Sword", [
            Art.part("Outline", "#1A1B24", Art.edge([blade, guardPlate, hilt], 5)),
            Art.part("Steel Spine", "#8A95A8", [blade]),
            Art.part("Reverse Edge", "#F2F7FF", [innerEdge]),
            Art.part("Bronze Guard", "#D9A13B", [guardPlate]),
            Art.part("Hilt Wrap", "#B82A3B", [hilt]),
            Art.part("Braid Diamonds", "#F5EBDC", wraps),
        ])
    }()

    // G132 Iron Slab Sword
    private static let ironSlabSword = {
        let blade = Art.poly([(-84, 52), (24, -56), (48, -32), (-54, 70), (-88, 76)])
        let bevel = Art.poly([(-84, 52), (24, -56), (34, -46), (-74, 62)])
        let collar = Art.slab(38, -42, 16, 28, 4)
        let grip = Art.poly([(34, -52), (76, -94), (88, -82), (46, -40)])
        let pommel = Art.disc(84, -88, 11)
        return Art.icon("Iron Slab Sword", [
            Art.part("Outline", "#161820", Art.edge([blade, grip, pommel], 6)),
            Art.part("Iron Slab", "#3B404E", [blade]),
            Art.part("Honed Bevel", "#CDD6E6", [bevel]),
            Art.part("Steel Collar", "#6E768A", [collar]),
            Art.part("Leather Grip", "#6E3B28", [grip, pommel]),
        ])
    }()

    // G133 Half-Scissor Blade
    private static let halfScissorBlade = {
        let blade = Art.poly([(-88, 48), (18, -36), (34, -18), (-56, 68), (-88, 72)])
        let notch = Art.poly([(-66, 46), (-46, 30), (-38, 40), (-58, 56)])
        let loopOuter = Art.oval(58, -46, 34, 24, -40)
        let loopHole = Art.hole(Art.oval(58, -46, 18, 11, -40))
        let pivot = Art.disc(20, -24, 9)
        let edge = Art.poly([(-82, 50), (14, -30), (20, -24), (-76, 56)])
        return Art.icon("Half-Scissor Blade", [
            Art.part("Outline", "#2B0C14", Art.edge([blade, loopOuter], 5)),
            Art.part("Crimson Blade", "#D9233C", [blade, loopOuter, loopHole]),
            Art.part("Shear Edge", "#FFE4E8", [edge]),
            Art.part("Shear Notch", "#8C1224", [notch]),
            Art.part("Rivet Pivot", "#E6ECF5", [pivot]),
        ])
    }()

    // G134 Saw Starter Handle
    private static let sawStarterHandle = {
        let grip = Art.slab(0, -48, 72, 22, 12)
        let neck = Art.poly([(-20, -28), (20, -28), (14, 10), (-14, 10)])
        let cord = Art.soft([(-6, 10), (6, 10), (16, 48), (-10, 74), (6, 92), (-10, 96), (-26, 74), (0, 46)])
        let cutout = Art.slab(0, -48, 46, 8, 6)
        let glints = [Art.glint(24, 16, 4, x: 56, y: 12), Art.glint(18, 12, 3, x: -56, y: 30)]
        return Art.icon("Saw Starter Handle", [
            Art.part("Outline", "#261710", Art.edge([grip, neck, cord], 6)),
            Art.part("Starter Cord", "#E6DEC8", [cord]),
            Art.part("Orange T-Grip", "#F26419", [grip, neck]),
            Art.part("Grip Slot", "#2E323D", [cutout]),
            Art.part("Engine Sparks", "#FFE066", glints),
        ])
    }()

    // G135 Telescoping Staff
    private static let telescopingStaff = {
        let shaft = Art.bar(-78, 78, 78, -78, 15)
        let bands = [
            Art.bar(-68, 68, -54, 54, 17),
            Art.bar(54, -54, 68, -68, 17),
            Art.bar(-12, 12, 12, -12, 17),
        ]
        let caps = [Art.disc(-78, 78, 16), Art.disc(78, -78, 16)]
        let gleam = Art.bar(-64, 58, 58, -64, 4.5)
        return Art.icon("Telescoping Staff", [
            Art.part("Outline", "#2E0E14", Art.edge([shaft] + caps, 6)),
            Art.part("Crimson Shaft", "#D92B3A", [shaft]),
            Art.part("Gold Collars", "#F5C443", bands + caps),
            Art.part("Lacquer Shine", "#FF9CA6", [gleam], opacity: 0.72),
        ])
    }()

    // G136 Golden Hammer
    private static let goldenHammer = {
        let handle = Art.poly([(-10, -10), (10, -10), (14, 90), (-14, 90)])
        let head = Art.slab(0, -42, 74, 38, 14)
        let endCaps = [Art.slab(-66, -42, 14, 42, 8), Art.slab(66, -42, 14, 42, 8)]
        let grip = Art.slab(0, 62, 15, 24, 6)
        let shine = Art.slab(-12, -62, 36, 8, 4)
        let glint = Art.glint(24, 18, 4, x: 46, y: -66)
        return Art.icon("Golden Hammer", [
            Art.part("Outline", "#332008", Art.edge([handle, head] + endCaps, 6)),
            Art.part("Handle Shaft", "#D69E56", [handle]),
            Art.part("Grip Wrap", "#D93242", [grip] + endCaps),
            Art.part("Mallet Head", "#FFD147", [head]),
            Art.part("Gold Glint", "#FFF7C2", [shine, glint]),
        ], turn: -18)
    }()

    // MARK: - Stylized Masks & Wearables (8 — G137–G144)

    static let masks: [CompositeVectorIcon] = [
        boarMask,
        bambooMuzzle,
        zipperMouthMask,
        halfBoneMask,
        pointedShades,
        maskedStrategistHelmet,
        redScarf,
        roseSignetRing,
    ]

    // G137 Boar Mask
    private static let boarMask = {
        let ears = Art.both([(34, -46), (68, -82), (76, -34), (48, -24)])
        let head = Art.soft([(-72, 16), (-64, -44), (0, -64), (64, -44), (72, 16), (48, 66), (-48, 66)])
        let snout = Art.oval(0, 32, 34, 24, 0)
        let tusks = Art.both([(28, 44), (72, 24), (58, 56), (22, 56)])
        let eyes = [Art.disc(-30, -10, 15), Art.disc(30, -10, 15)]
        let pupils = [
            Art.disc(-30, -10, 7), Art.disc(30, -10, 7),
            Art.oval(-12, 32, 6, 9, -8), Art.oval(12, 32, 6, 9, 8),
        ]
        return Art.icon("Boar Mask", [
            Art.part("Outline", "#222430", Art.edge(ears + [head] + tusks, 6)),
            Art.part("Boar Hide", "#788094", ears + [head]),
            Art.part("Snout", "#F0A2AE", [snout]),
            Art.part("Ivory Tusks", "#FFF8E8", tusks),
            Art.part("Mask Eyes", "#6CD4FF", eyes),
            Art.part("Pupils & Nostrils", "#1B1E28", pupils),
        ])
    }()

    // G138 Bamboo Muzzle
    private static let bambooMuzzle = {
        let straps = Art.both([(56, -12), (96, -24), (96, -4), (56, 8)])
        let tube = Art.slab(0, 0, 62, 28, 12)
        let rings = [Art.slab(-48, 0, 8, 30, 4), Art.slab(48, 0, 8, 30, 4), Art.slab(0, 0, 7, 30, 4)]
        let shine = Art.slab(0, -14, 48, 6, 3)
        let knots = Art.both([(62, -4), (78, -20), (86, -4), (70, 12)])
        return Art.icon("Bamboo Muzzle", [
            Art.part("Outline", "#152B1C", Art.edge([tube] + straps + knots, 6)),
            Art.part("Tie Straps", "#D92B44", straps + knots),
            Art.part("Bamboo Cylinder", "#48B568", [tube]),
            Art.part("Bamboo Nodes", "#287D44", rings),
            Art.part("Stalk Shine", "#B5F2BE", [shine], opacity: 0.78),
        ])
    }()

    // G139 Zipper-Mouth Mask
    private static let zipperMouthMask = {
        let mask = Art.soft([(-78, -28), (0, -42), (78, -28), (74, 38), (0, 76), (-74, 38)])
        let straps = Art.both([(70, -24), (96, -48), (94, -26), (72, -6)])
        let track = Art.slab(0, 12, 62, 13, 6)
        let teeth = [
            Art.slab(-44, 12, 5, 9, 2), Art.slab(-26, 12, 5, 9, 2), Art.slab(-8, 12, 5, 9, 2),
            Art.slab(10, 12, 5, 9, 2), Art.slab(28, 12, 5, 9, 2),
        ]
        let pull = Art.poly([(40, 4), (62, 12), (56, 40), (38, 34)])
        return Art.icon("Zipper-Mouth Mask", [
            Art.part("Outline", "#0D0E14", Art.edge([mask] + straps, 6)),
            Art.part("Leather Mask", "#272A36", [mask] + straps),
            Art.part("Zipper Track", "#14161D", [track]),
            Art.part("Metal Teeth", "#DCE4F2", teeth),
            Art.part("Zipper Pull", "#FF5468", [pull]),
        ])
    }()

    // G140 Half Bone Mask
    private static let halfBoneMask = {
        let shell = Art.soft([
            (-64, -70), (24, -76), (68, -24), (62, 46), (14, 80), (-34, 62), (-54, 12),
        ])
        let stripes = [
            Art.poly([(16, -64), (42, -52), (10, -20), (-12, -32)]),
            Art.poly([(36, -34), (58, -16), (26, 16), (10, 0)]),
        ]
        let eyeSocket = Art.poly([(-34, -24), (20, -14), (8, 10), (-32, 4)])
        let teeth = [
            Art.poly([(-30, 34), (-14, 34), (-22, 58)]),
            Art.poly([(-8, 38), (8, 38), (0, 64)]),
            Art.poly([(14, 36), (30, 34), (22, 60)]),
        ]
        return Art.icon("Half Bone Mask", [
            Art.part("Outline", "#1E1920", Art.edge([shell], 6)),
            Art.part("Ivory Bone", "#F5EFE0", [shell]),
            Art.part("Crimson Markings", "#D62839", stripes),
            Art.part("Hollow Eye", "#1C1A24", [eyeSocket]),
            Art.part("Bone Teeth", "#2D2936", teeth),
        ])
    }()

    // G141 Pointed Shades
    private static let pointedShades = {
        let lenses = Art.both([(8, -8), (94, -50), (62, 42), (12, 22)])
        let bridge = Art.slab(0, 4, 16, 8, 3)
        let inner = Art.both([(16, -2), (80, -34), (56, 30), (18, 16)])
        let flashes = [
            Art.poly([(-66, -26), (-48, -18), (-62, 18), (-74, 10)]),
            Art.poly([(34, -8), (50, -16), (38, 20), (26, 12)]),
        ]
        return Art.icon("Pointed Shades", [
            Art.part("Outline", "#2E0A12", Art.edge(lenses + [bridge], 6)),
            Art.part("Frame Rim", "#7A1224", lenses + [bridge]),
            Art.part("Crimson Lenses", "#F02E4C", inner),
            Art.part("Lens Flash", "#FFF0F4", flashes, opacity: 0.85),
        ])
    }()

    // G142 Masked Strategist Helmet
    private static let maskedStrategistHelmet = {
        let dome = Art.soft([(-64, 10), (-58, -54), (0, -76), (58, -54), (64, 10), (46, 70), (0, 86), (-46, 70)])
        let wings = Art.both([(42, -46), (92, -84), (82, -26), (54, -12)])
        let visor = Art.poly([(-48, -10), (0, 6), (48, -10), (40, 14), (0, 26), (-40, 14)])
        let trim = Art.poly([(0, -74), (16, -24), (0, 10), (-16, -24)])
        let eyeGlow = [Art.bar(-34, 4, -12, 10, 4), Art.bar(12, 10, 34, 4, 4)]
        return Art.icon("Masked Strategist Helmet", [
            Art.part("Outline", "#141024", Art.edge([dome] + wings, 6)),
            Art.part("Helmet Shell", "#2C244A", [dome] + wings),
            Art.part("Gold Crest", "#F2BF44", [trim]),
            Art.part("Visor Slit", "#12101A", [visor]),
            Art.part("Crimson Glint", "#FF385C", eyeGlow),
        ])
    }()

    // G143 Red Scarf
    private static let redScarf = {
        let wrap = Art.slab(0, -34, 72, 34, 24)
        let tailLeft = Art.soft([(-52, -12), (-10, -12), (-24, 76), (-68, 70)])
        let tailRight = Art.soft([(12, -10), (54, -10), (76, 56), (34, 66)])
        let fold = Art.slab(0, -34, 58, 12, 8)
        let fringe = [
            Art.bar(-60, 70, -64, 88, 4), Art.bar(-44, 72, -48, 90, 4), Art.bar(-28, 74, -32, 92, 4),
            Art.bar(42, 64, 48, 82, 4), Art.bar(60, 58, 68, 76, 4),
        ]
        return Art.icon("Red Scarf", [
            Art.part("Outline", "#3A0D16", Art.edge([wrap, tailLeft, tailRight], 6)),
            Art.part("Scarf Tails", "#C22338", [tailLeft, tailRight]),
            Art.part("Knit Collar", "#E8354B", [wrap]),
            Art.part("Fold Shadow", "#9E192A", [fold], opacity: 0.65),
            Art.part("Cream Fringe", "#FFF0D8", fringe),
        ])
    }()

    // G144 Rose Signet Ring
    private static let roseSignetRing = {
        let band = Art.oval(0, 22, 66, 62, 0)
        let hole = Art.hole(Art.oval(0, 26, 42, 38, 0))
        let bezel = Art.oval(0, -46, 42, 34, 0)
        let enamel = Art.oval(0, -46, 32, 25, 0)
        let rose = Art.blossom(0, -46, 20, 18)
        let core = Art.disc(0, -46, 7)
        return Art.icon("Rose Signet Ring", [
            Art.part("Outline", "#33210B", Art.edge([band, bezel], 6)),
            Art.part("Gold Band", "#F2BE42", [band, hole, bezel]),
            Art.part("Seal Base", "#7A1626", [enamel]),
            Art.part("Rose Emblem", "#FF4D6D", rose),
            Art.part("Gold Center", "#FFE68A", [core]),
        ])
    }()

    // MARK: - Stylized Food & Snacks (10 — G145–G154)

    static let snacks: [CompositeVectorIcon] = [
        meatOnTheBone,
        swirledFruit,
        magicBean,
        dorayaki,
        peanut,
        chocolateCornet,
        redApple,
        potatoChip,
        strawberryMilk,
        octopusSausage,
    ]

    // G145 Meat on the Bone
    private static let meatOnTheBone = {
        let boneShaft = Art.slab(0, 0, 86, 12, 8)
        let boneEnds = [
            Art.disc(-82, -12, 14), Art.disc(-82, 12, 14),
            Art.disc(82, -12, 14), Art.disc(82, 12, 14),
        ]
        let roast = Art.oval(0, 0, 62, 46, 0)
        let glaze = Art.oval(-14, -18, 28, 12, -16)
        let grillMarks = [Art.bar(-24, -18, -10, 22, 4), Art.bar(4, -22, 18, 18, 4)]
        return Art.icon("Meat on the Bone", [
            Art.part("Outline", "#331910", Art.edge([boneShaft, roast] + boneEnds, 6)),
            Art.part("Bone Ends", "#FBF4E4", [boneShaft] + boneEnds),
            Art.part("Glazed Roast", "#B84B28", [roast]),
            Art.part("Roast Marks", "#6E2412", grillMarks),
            Art.part("Savory Shine", "#FFAD78", [glaze], opacity: 0.72),
        ], turn: -18)
    }()

    // G146 Swirled Fruit
    private static let swirledFruit = {
        let fruit = Art.disc(0, 14, 72)
        let stem = Art.soft([(-6, -54), (-2, -88), (28, -90), (26, -72), (10, -74), (8, -54)])
        let spirals = [
            Art.spiral(-26, 2, 4, 22, turns: 1.3, half: 3.5),
            Art.spiral(26, 4, 4, 22, turns: 1.3, half: 3.5),
            Art.spiral(0, 42, 4, 20, turns: 1.2, half: 3.5),
        ]
        let sheen = Art.oval(-30, -24, 18, 9, -32)
        return Art.icon("Swirled Fruit", [
            Art.part("Outline", "#24123A", Art.edge([fruit, stem], 6)),
            Art.part("Curly Stem", "#45B85A", [stem]),
            Art.part("Violet Rind", "#7E48C9", [fruit]),
            Art.part("Swirl Pattern", "#D8B8FF", spirals),
            Art.part("Fruit Glint", "#FFFFFF", [sheen], opacity: 0.65),
        ])
    }()

    // G147 Magic Bean
    private static let magicBean = {
        let bean = Art.soft([
            (-64, 20), (-56, -34), (-8, -58), (52, -48), (74, -8), (54, 42), (6, 56), (-36, 48),
        ])
        let inner = Art.oval(-10, -14, 26, 12, -24)
        let hilum = Art.oval(14, 18, 18, 8, -20)
        let glints = [Art.glint(28, 20, 5, x: -48, y: -46), Art.glint(22, 16, 4, x: 58, y: 38)]
        return Art.icon("Magic Bean", [
            Art.part("Outline", "#14361C", Art.edge([bean], 6)),
            Art.part("Jade Bean", "#3AC46E", [bean]),
            Art.part("Bean Eye", "#DDFCE6", [hilum]),
            Art.part("Lush Highlight", "#9EFFB8", [inner], opacity: 0.78),
            Art.part("Vital Sparkles", "#FFE666", glints),
        ])
    }()

    // G148 Dorayaki
    private static let dorayaki = {
        let topCake = Art.soft([(-78, -6), (-64, -52), (0, -64), (64, -52), (78, -6)])
        let bottomCake = Art.soft([(-78, 18), (78, 18), (64, 62), (0, 72), (-64, 62)])
        let paste = Art.slab(0, 6, 76, 16, 10)
        let crustRim = Art.oval(0, -4, 72, 10, 0)
        let shine = Art.oval(-22, -40, 26, 10, -14)
        return Art.icon("Dorayaki", [
            Art.part("Outline", "#3A1E10", Art.edge([topCake, paste, bottomCake], 6)),
            Art.part("Pancake Domes", "#C97A34", [topCake, bottomCake]),
            Art.part("Red Bean Paste", "#5C2230", [paste]),
            Art.part("Soft Rim", "#F6D9A8", [crustRim]),
            Art.part("Golden Glint", "#FFE8B8", [shine], opacity: 0.7),
        ])
    }()

    // G149 Peanut
    private static let peanut = {
        let shell = Art.soft([
            (0, -82), (40, -70), (46, -28), (30, 0), (50, 32), (42, 74), (0, 86),
            (-42, 74), (-50, 32), (-30, 0), (-46, -28), (-40, -70),
        ])
        let ridges = [
            Art.bar(-26, -50, 26, -34, 3.5),
            Art.bar(-22, -26, 22, -14, 3.5),
            Art.bar(-30, 24, 30, 40, 3.5),
            Art.bar(-26, 50, 26, 64, 3.5),
        ]
        let shine = Art.oval(-18, -46, 12, 22, -12)
        return Art.icon("Peanut", [
            Art.part("Outline", "#452C16", Art.edge([shell], 6)),
            Art.part("Roasted Shell", "#E3B274", [shell]),
            Art.part("Shell Ridges", "#B88246", ridges),
            Art.part("Warm Highlight", "#FFF0D4", [shine], opacity: 0.72),
        ], turn: 24)
    }()

    // G150 Chocolate Cornet
    private static let chocolateCornet = {
        let ring1 = Art.oval(-34, 10, 42, 54, -12)
        let ring2 = Art.oval(4, 2, 36, 44, -12)
        let ring3 = Art.oval(38, -6, 28, 34, -12)
        let tip = Art.soft([(54, -28), (88, -14), (62, 16)])
        let cream = Art.oval(-48, 12, 24, 34, -12)
        let glint = Art.oval(-54, 0, 8, 14, -14)
        return Art.icon("Chocolate Cornet", [
            Art.part("Outline", "#3B2212", Art.edge([ring1, ring2, ring3, tip], 6)),
            Art.part("Pastry Tail", "#D99244", [tip, ring3]),
            Art.part("Pastry Coils", "#F0B05C", [ring2, ring1]),
            Art.part("Chocolate Cream", "#542818", [cream]),
            Art.part("Cream Shine", "#9E6448", [glint]),
        ])
    }()

    // G151 Red Apple
    private static let redApple = {
        let body = Art.soft([
            (0, -52), (48, -60), (78, -18), (72, 44), (36, 84), (0, 76),
            (-36, 84), (-72, 44), (-78, -18), (-48, -60),
        ])
        let stem = Art.bar(0, -50, 8, -88, 5)
        let leaf = Art.soft([(8, -76), (48, -94), (62, -66), (22, -56)])
        let shine = Art.oval(-34, -14, 15, 32, -16)
        return Art.icon("Red Apple", [
            Art.part("Outline", "#3A0D16", Art.edge([body, stem, leaf], 6)),
            Art.part("Stem", "#6E4226", [stem]),
            Art.part("Leaf", "#44B554", [leaf]),
            Art.part("Crimson Skin", "#E6263C", [body]),
            Art.part("Crisp Highlight", "#FFD1D9", [shine], opacity: 0.78),
        ])
    }()

    // G152 Potato Chip
    private static let potatoChip = {
        let chip = Art.soft([
            (-82, 12), (-54, -44), (4, -56), (62, -32), (84, 14),
            (54, 54), (-8, 56), (-64, 42),
        ])
        let waveShade = Art.soft([(-64, 24), (-16, 4), (38, 16), (68, 30), (36, 52), (-32, 50)])
        let specs = [
            Art.disc(-34, -16, 4), Art.disc(14, -22, 4), Art.disc(40, 4, 4),
            Art.disc(-12, 24, 4), Art.disc(26, 30, 4),
        ]
        return Art.icon("Potato Chip", [
            Art.part("Outline", "#4A2C0E", Art.edge([chip], 6)),
            Art.part("Crisp Chip", "#FFD254", [chip]),
            Art.part("Toasted Wave", "#E09A28", [waveShade], opacity: 0.72),
            Art.part("Seasoning Specks", "#FFF7D6", specs),
        ], turn: -14)
    }()

    // G153 Strawberry Milk
    private static let strawberryMilk = {
        let straw = Art.poly([(14, -92), (48, -94), (48, -82), (24, -80), (24, -56), (14, -56)])
        let roof = Art.poly([(-48, -46), (-26, -74), (26, -74), (48, -46)])
        let box = Art.slab(0, 18, 52, 66, 8)
        let band = Art.slab(0, 14, 52, 34, 2)
        let berry = Art.soft([(-16, 6), (0, -8), (16, 6), (10, 32), (0, 38), (-10, 32)])
        let calyx = Art.poly([(-14, 2), (0, -10), (14, 2), (0, 8)])
        return Art.icon("Strawberry Milk", [
            Art.part("Outline", "#4A1E2E", Art.edge([straw, roof, box], 6)),
            Art.part("Bendy Straw", "#FF6699", [straw]),
            Art.part("Milk Carton", "#FFF6F8", [roof, box]),
            Art.part("Pink Label", "#FFA8C6", [band]),
            Art.part("Berry Emblem", "#F03050", [berry]),
            Art.part("Berry Leaves", "#4AB854", [calyx]),
        ])
    }()

    // G154 Octopus Sausage
    private static let octopusSausage = {
        let head = Art.dome(-84, 10, 46)
        let legs = [
            Art.soft([(-46, 6), (-22, 6), (-42, 74), (-74, 62)]),
            Art.soft([(-22, 6), (-2, 6), (-8, 84), (-32, 80)]),
            Art.soft([(2, 6), (22, 6), (32, 80), (8, 84)]),
            Art.soft([(22, 6), (46, 6), (74, 62), (42, 74)]),
        ]
        let eyes = [Art.disc(-18, -32, 6), Art.disc(18, -32, 6)]
        let shine = Art.oval(-20, -56, 10, 18, -22)
        return Art.icon("Octopus Sausage", [
            Art.part("Outline", "#3D1214", Art.edge([head] + legs, 6)),
            Art.part("Red Wiener", "#E63B38", [head] + legs),
            Art.part("Inner Cuts", "#FFD8C4", [Art.oval(0, 14, 26, 8, 0)], opacity: 0.7),
            Art.part("Sesame Eyes", "#1E1618", eyes),
            Art.part("Glaze Shine", "#FFB8B2", [shine], opacity: 0.8),
        ])
    }()

    // MARK: - Stylized Keepsakes (9 — G155–G163)

    static let keepsakes: [CompositeVectorIcon] = [
        braidedCord,
        threeLeggedChair,
        skyCrystal,
        bathToken,
        leafUmbrella,
        redRadio,
        woodenStarfish,
        strawberryGlass,
        basementKey,
    ]

    // G155 Braided Cord
    private static let braidedCord = {
        let leftLoop = Art.oval(-40, -14, 44, 34, -18)
        let leftHole = Art.hole(Art.oval(-40, -14, 24, 16, -18))
        let rightLoop = Art.oval(40, -14, 44, 34, 18)
        let rightHole = Art.hole(Art.oval(40, -14, 24, 16, 18))
        let knot = Art.disc(0, -8, 18)
        let tails = [
            Art.soft([(-12, 4), (4, 8), (-28, 78), (-46, 70)]),
            Art.soft([(-4, 8), (12, 4), (46, 70), (28, 78)]),
        ]
        let goldDots = [
            Art.disc(-54, -20, 5), Art.disc(54, -20, 5),
            Art.disc(0, -8, 7), Art.disc(-34, 68, 6), Art.disc(34, 68, 6),
        ]
        return Art.icon("Braided Cord", [
            Art.part("Outline", "#3A0E18", Art.edge([leftLoop, rightLoop, knot] + tails, 6)),
            Art.part("Crimson Cord", "#E6324B", [leftLoop, leftHole, rightLoop, rightHole] + tails),
            Art.part("Center Knot", "#C21C36", [knot]),
            Art.part("Gold Weave", "#FFD45E", goldDots),
        ])
    }()

    // G156 Three-Legged Chair
    private static let threeLeggedChair = {
        let backrest = [Art.slab(0, -64, 50, 12, 5), Art.slab(0, -34, 50, 10, 5)]
        let posts = [Art.slab(-46, -24, 9, 54, 4), Art.slab(46, -24, 9, 54, 4)]
        let seat = Art.poly([(-58, 8), (58, 8), (70, 32), (-70, 32)])
        let legs = [
            Art.slab(-48, 56, 9, 32, 4),
            Art.slab(48, 56, 9, 32, 4),
            Art.slab(60, 62, 9, 28, 4),
        ]
        let highlights = [Art.slab(0, -64, 38, 4, 2), Art.slab(0, 20, 44, 5, 2)]
        return Art.icon("Three-Legged Chair", [
            Art.part("Outline", "#3E2A0E", Art.edge(backrest + posts + [seat] + legs, 5)),
            Art.part("Chair Legs", "#D49B2A", legs + posts),
            Art.part("Yellow Slats", "#FFD24C", backrest + [seat]),
            Art.part("Wood Glint", "#FFF4C2", highlights, opacity: 0.78),
        ])
    }()

    // G157 Sky Crystal
    private static let skyCrystal = {
        let chain = Art.oval(0, -76, 14, 20, 0)
        let chainHole = Art.hole(Art.oval(0, -76, 7, 12, 0))
        let collar = Art.poly([(-26, -62), (26, -62), (48, -32), (48, 42), (26, 76), (-26, 76), (-48, 42), (-48, -32)])
        let stone = Art.poly([(-20, -52), (20, -52), (38, -26), (38, 36), (20, 66), (-20, 66), (-38, 36), (-38, -26)])
        let crest = Art.ring(18, 5) + [
            Art.poly([(0, -34), (8, -16), (-8, -16)]),
            Art.poly([(-8, 28), (8, 28), (0, 46)]),
            Art.bar(-22, 6, 22, 6, 3.5),
        ]
        let glint = Art.glint(22, 16, 4, x: -20, y: -28)
        return Art.icon("Sky Crystal", [
            Art.part("Outline", "#141D3B", Art.edge([chain, collar], 6)),
            Art.part("Gold Setting", "#E6B84C", [chain, chainHole, collar]),
            Art.part("Azure Stone", "#1D68D6", [stone]),
            Art.part("Luminous Crest", "#8CF2FF", crest),
            Art.part("Crystal Glint", "#FFFFFF", [glint]),
        ])
    }()

    // G158 Bath Token
    private static let bathToken = {
        let board = Art.poly([(-34, -84), (34, -84), (56, -54), (56, 84), (-56, 84), (-56, -54)])
        let inner = Art.poly([(-28, -74), (28, -74), (46, -48), (46, 74), (-46, 74), (-46, -48)])
        let hole = Art.disc(0, -64, 7)
        let emblem = [
            Art.bar(-26, 42, 26, 42, 6),
            Art.bar(-22, -8, -16, 28, 5),
            Art.bar(0, -18, 0, 28, 5),
            Art.bar(22, -8, 16, 28, 5),
            Art.slab(0, -30, 24, 6, 3),
        ]
        return Art.icon("Bath Token", [
            Art.part("Outline", "#3B2214", Art.edge([board], 6)),
            Art.part("Wood Tag", "#D9A462", [board]),
            Art.part("Tag Face", "#F5D9A6", [inner]),
            Art.part("Cord Hole", "#3B2214", [hole]),
            Art.part("Crimson Stamp", "#D42A3A", emblem),
        ])
    }()

    // G159 Leaf Umbrella
    private static let leafUmbrella = {
        let stem = Art.soft([(-4, -18), (8, -18), (12, 74), (-6, 86), (-20, 74), (-8, 66), (-4, 66)])
        let canopy = Art.soft([
            (-86, -10), (-64, -58), (0, -76), (64, -58), (86, -10), (42, -22), (0, -14), (-42, -22),
        ])
        let veins = [
            Art.bar(0, -70, 0, -18, 3.5),
            Art.bar(0, -48, -48, -26, 3),
            Art.bar(0, -48, 48, -26, 3),
        ]
        let drops = [Art.drop(-45, 58, 86, 8), Art.drop(45, 58, 86, 8)]
        return Art.icon("Leaf Umbrella", [
            Art.part("Outline", "#15361E", Art.edge([stem, canopy], 6)),
            Art.part("Stalk Handle", "#6E4C2C", [stem]),
            Art.part("Forest Leaf", "#3BA854", [canopy]),
            Art.part("Leaf Veins", "#8EE69A", veins),
            Art.part("Raindrops", "#7EE4FF", drops),
        ])
    }()

    // G160 Red Radio
    private static let redRadio = {
        let antenna = Art.bar(46, -42, 76, -88, 3.5)
        let tip = Art.disc(76, -88, 6)
        let body = Art.slab(0, 14, 78, 56, 14)
        let grille = Art.slab(-26, 20, 38, 36, 8)
        let dial = Art.slab(42, -10, 22, 16, 4)
        let knob = Art.disc(42, 34, 16)
        let stripes = [Art.bar(-54, 6, 2, 6, 3), Art.bar(-54, 20, 2, 20, 3), Art.bar(-54, 34, 2, 34, 3)]
        return Art.icon("Red Radio", [
            Art.part("Outline", "#330E16", Art.edge([antenna, tip, body], 6)),
            Art.part("Chrome Antenna", "#C2CCD9", [antenna, tip]),
            Art.part("Scarlet Case", "#E63044", [body]),
            Art.part("Speaker Grille", "#F5ECE0", [grille]),
            Art.part("Grille Slots", "#524E58", stripes),
            Art.part("Dial & Knob", "#FFD45E", [dial, knob]),
        ])
    }()

    // G161 Wooden Starfish
    private static let woodenStarfish = {
        let outer = Art.star(5, 88, 38, x: 0, y: 4)
        let bevel = Art.star(5, 62, 26, x: 0, y: 4)
        let facets = (0..<5).map { idx -> Art.Contour in
            let p = Art.point(76, Double(idx) * 72, 0, 4)
            return Art.bar(0, 4, p.x, p.y, 3.5)
        }
        let heart = Art.disc(0, 4, 12)
        return Art.icon("Wooden Starfish", [
            Art.part("Outline", "#3B2212", Art.edge([outer], 6)),
            Art.part("Carved Cedar", "#C98548", [outer]),
            Art.part("Light Bevel", "#EBB678", [bevel]),
            Art.part("Chisel Lines", "#8A4F22", facets),
            Art.part("Center Knot", "#F8DCB0", [heart]),
        ])
    }()

    // G162 Strawberry Glass
    private static let strawberryGlass = {
        let cup = Art.poly([(-58, -74), (58, -74), (44, 82), (-44, 82)])
        let base = Art.poly([(-44, 62), (44, 62), (42, 82), (-42, 82)])
        let rim = Art.oval(0, -74, 58, 12, 0)
        let berries = [
            Art.soft([(-34, -22), (-20, -34), (-6, -22), (-12, 2), (-28, 2)]),
            Art.soft([(6, 12), (20, 0), (34, 12), (28, 36), (12, 36)]),
        ]
        let leaves = [
            Art.poly([(-32, -26), (-20, -38), (-8, -26)]),
            Art.poly([(8, 8), (20, -4), (32, 8)]),
        ]
        let shine = Art.poly([(-44, -56), (-32, -56), (-24, 54), (-34, 54)])
        return Art.icon("Strawberry Glass", [
            Art.part("Outline", "#24364A", Art.edge([cup, rim], 6)),
            Art.part("Clear Glass", "#DFF4FF", [cup, rim]),
            Art.part("Thick Base", "#B0DDF5", [base]),
            Art.part("Painted Berries", "#F03250", berries),
            Art.part("Berry Leaves", "#46B554", leaves),
            Art.part("Glass Glint", "#FFFFFF", [shine], opacity: 0.8),
        ])
    }()

    // G163 Basement Key
    private static let basementKey = {
        let bow = [Art.disc(0, -56, 28), Art.disc(-22, -38, 20), Art.disc(22, -38, 20)]
        let bowHole = Art.disc(0, -48, 12)
        let shaft = Art.slab(0, 20, 10, 68, 5)
        let collar = Art.slab(0, -14, 22, 8, 4)
        let teeth = [Art.slab(22, 54, 18, 9, 3), Art.slab(18, 74, 14, 9, 3)]
        return Art.icon("Basement Key", [
            Art.part("Outline", "#33220B", Art.edge(bow + [shaft, collar] + teeth, 6)),
            Art.part("Brass Key", "#E5B442", bow + [shaft, collar] + teeth),
            Art.part("Key Cutout", "#33220B", [bowHole]),
            Art.part("Antique Shine", "#FFF0B0", [Art.bar(-4, -8, -4, 72, 3)], opacity: 0.72),
        ], turn: 32)
    }()
}
