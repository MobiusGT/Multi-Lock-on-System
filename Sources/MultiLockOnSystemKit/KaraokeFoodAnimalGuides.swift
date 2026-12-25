import CoreGraphics
import Foundation

// MARK: - 19w 18 Food & 21 Animal bounce guides

private typealias Art = KaraokeIconArt

/// Categories for the 39 Food & Animal bounce guides (CC0 original art, named parts for per-part color customization).
/// Kept separate from `KaraokeGuideTheme` so all 31 `19q` guides and 23 `19l` icons stay untouched.
public enum KaraokeFoodAnimalGuideTheme: String, CaseIterable, Sendable {
    case food
    case animals

    public var title: String {
        switch self {
        case .food: "Food & Treats"
        case .animals: "Animals & Creatures"
        }
    }

    public var icons: [CompositeVectorIcon] {
        switch self {
        case .food: FoodAnimalGuides.food
        case .animals: FoodAnimalGuides.animals
        }
    }
}

extension CompositeVectorIcon {
    /// 18 Food bounce guides (all with named parts, `<= 12` layers, `<= 400` vertices).
    public static let foodBounceGuides: [CompositeVectorIcon] = FoodAnimalGuides.food
    /// 21 Animal bounce guides including Black Cat & Black Cat Silhouette (all with named parts, `<= 12` layers, `<= 400` vertices).
    public static let animalBounceGuides: [CompositeVectorIcon] = FoodAnimalGuides.animals
    /// All 39 Food & Animal bounce guides.
    public static let foodAnimalBounceGuides: [CompositeVectorIcon] = FoodAnimalGuides.food + FoodAnimalGuides.animals
}

private enum FoodAnimalGuides {
    // MARK: - 18 Food Bounce Guides

    static let food: [CompositeVectorIcon] = [
        steamingRamenBowl,
        salmonNigiri,
        makiSushiRoll,
        taiyakiFishWaffle,
        takoyaki,
        melonpan,
        strawberryShortcake,
        icedBobaMilkTea,
        curryRicePlate,
        steamingNikumanBun,
        goldenCroissant,
        glazedPinkDonut,
        softServeSwirlCone,
        fluffyPancakeStack,
        bentoBox,
        matchaParfait,
        crispyTempuraShrimp,
        meltyPizzaSlice,
    ]

    private static let steamingRamenBowl = {
        let bowl = Art.soft([(-86, 4), (86, 4), (72, 62), (34, 82), (-34, 82), (-72, 62)])
        let foot = Art.slab(0, 84, 34, 8, 4)
        let steam = [
            Art.soft([(-42, -32), (-32, -52), (-44, -72), (-30, -88), (-22, -84), (-34, -70), (-22, -50), (-34, -30)]),
            Art.soft([(2, -36), (12, -56), (0, -76), (14, -92), (22, -88), (10, -74), (22, -54), (10, -34)]),
            Art.soft([(42, -30), (52, -48), (40, -68), (52, -82), (60, -78), (48, -66), (60, -46), (48, -28)]),
        ]
        return Art.icon("Steaming Ramen Bowl", [
            Art.part("Outline", "#241916", Art.edge([bowl, foot], 7)),
            Art.part("Bowl", "#D63B3B", [bowl, foot]),
            Art.part("Rim Pattern", "#F5C451", [Art.slab(0, 16, 78, 7, 3)]),
            Art.part("Broth", "#E89B3C", [Art.oval(0, 2, 74, 22, 0)]),
            Art.part("Noodles", "#FCE08B", [Art.oval(-14, 2, 42, 13, -6), Art.oval(18, 6, 36, 11, 6)]),
            Art.part("Egg", "#FFF7E6", [Art.oval(36, -6, 18, 13, 12)]),
            Art.part("Yolk & Garnish", "#FF9C2A", [Art.disc(37, -6, 8), Art.disc(-34, -4, 14)]),
            Art.part("Steam", "#F2F7FA", steam, opacity: 0.85),
        ])
    }()

    private static let salmonNigiri = {
        let rice = Art.slab(0, 28, 74, 34, 24)
        let salmon = Art.soft([(-86, 12), (-68, -28), (0, -40), (68, -28), (86, 12), (64, 26), (0, 20), (-64, 26)])
        let stripes = [
            Art.bar(-52, -16, -24, 18, 4),
            Art.bar(-18, -26, 10, 16, 4),
            Art.bar(18, -26, 46, 16, 4),
            Art.bar(50, -18, 70, 12, 3.5),
        ]
        return Art.icon("Salmon Nigiri", [
            Art.part("Outline", "#281814", Art.edge([rice, salmon], 7)),
            Art.part("Rice", "#FFFDF7", [rice]),
            Art.part("Salmon", "#FA7A48", [salmon]),
            Art.part("Salmon Stripes", "#FFD4BA", stripes),
            Art.part("Nori Band", "#1E2B24", [Art.slab(0, 16, 17, 46, 5)]),
            Art.part("Shine", "#FFF2E6", [Art.oval(-32, -20, 18, 5, -18)]),
        ])
    }()

    private static let makiSushiRoll = {
        let wrap = Art.disc(0, 0, 86)
        return Art.icon("Maki Sushi Roll", [
            Art.part("Outline", "#151D1A", Art.edge([wrap], 7)),
            Art.part("Nori Wrap", "#1F3027", [wrap]),
            Art.part("Rice", "#FFFDF5", [Art.disc(0, 0, 68)]),
            Art.part("Salmon Center", "#FA6E45", [Art.slab(-12, -10, 22, 18, 8)]),
            Art.part("Cucumber", "#54B86A", [Art.slab(20, -12, 15, 16, 6)]),
            Art.part("Egg Filling", "#FFD859", [Art.slab(4, 20, 24, 14, 6)]),
        ])
    }()

    private static let taiyakiFishWaffle = {
        let body = Art.soft([(-88, -14), (-88, 14), (-44, 52), (24, 46), (56, 10), (56, -10), (24, -46), (-44, -52)])
        let tail = Art.poly([(46, 0), (86, -40), (74, 0), (86, 40)])
        let dorsal = Art.poly([(-18, -46), (8, -68), (28, -42)])
        let scales = [
            Art.arcBand(-8, -8, 18, 12, 30, 150),
            Art.arcBand(14, -8, 18, 12, 30, 150),
            Art.arcBand(-8, 14, 18, 12, 30, 150),
            Art.arcBand(14, 14, 18, 12, 30, 150),
        ]
        return Art.icon("Taiyaki Fish Waffle", [
            Art.part("Outline", "#3A2210", Art.edge([body, tail, dorsal], 7)),
            Art.part("Tail & Fins", "#C98034", [tail, dorsal]),
            Art.part("Waffle Body", "#E5A04A", [body]),
            Art.part("Scale Pattern", "#BA7028", scales),
            Art.part("Red Bean Peek", "#6E2832", [Art.oval(-48, 8, 12, 9, -10)]),
            Art.part("Eye", "#3A2210", [Art.disc(-42, -14, 7)]),
        ])
    }()

    private static let takoyaki = {
        let ball = Art.disc(0, 14, 72)
        let pick = Art.bar(26, -34, 74, -88, 5)
        let sauce = Art.soft([(-64, 2), (-36, -42), (0, -56), (36, -42), (64, 2), (44, 14), (20, 0), (0, 18), (-24, 2), (-46, 16)])
        let mayo = [
            Art.bar(-44, -22, 42, -32, 4),
            Art.bar(-48, -6, 48, -16, 4),
            Art.bar(-36, 10, 36, 0, 3.5),
        ]
        let flakes = [Art.disc(-20, -28, 5), Art.disc(8, -36, 4.5), Art.disc(26, -18, 5), Art.disc(-8, -8, 4.5), Art.disc(14, 2, 4)]
        return Art.icon("Takoyaki", [
            Art.part("Outline", "#331D12", Art.edge([ball, pick], 7)),
            Art.part("Toothpick", "#E6C792", [pick]),
            Art.part("Batter Ball", "#E8AE5B", [ball]),
            Art.part("Sauce Glaze", "#5E2B19", [sauce]),
            Art.part("Mayo Drizzle", "#FFF4CC", mayo),
            Art.part("Seaweed Flakes", "#438E4E", flakes),
        ])
    }()

    private static let melonpan = {
        let bun = Art.soft([(-86, 18), (-80, -48), (-34, -76), (34, -76), (80, -48), (86, 18), (64, 62), (-64, 62)])
        let grid = [
            Art.bar(-54, -52, 42, 44, 3.5),
            Art.bar(-14, -64, 64, 14, 3.5),
            Art.bar(-66, -12, 6, 56, 3.5),
            Art.bar(54, -52, -42, 44, 3.5),
            Art.bar(14, -64, -64, 14, 3.5),
            Art.bar(66, -12, -6, 56, 3.5),
        ]
        let sugar = [Art.star(4, 9, 4, x: -34, y: -34), Art.star(4, 8, 3.5, x: 24, y: -42), Art.star(4, 8, 3.5, x: 38, y: 10), Art.star(4, 7, 3, x: -16, y: 20)]
        return Art.icon("Melonpan", [
            Art.part("Outline", "#4A2D12", Art.edge([bun], 7)),
            Art.part("Cookie Crust", "#F2BE5C", [bun]),
            Art.part("Crust Shade", "#D89938", [Art.oval(0, 44, 66, 18, 0)]),
            Art.part("Grid Lines", "#B87822", grid),
            Art.part("Sugar Sparkles", "#FFF9E0", sugar),
        ])
    }()

    private static let strawberryShortcake = {
        let cake = Art.poly([(-82, 58), (-82, -16), (78, -28), (78, 58)])
        let top = Art.poly([(-82, -16), (-12, -52), (78, -28)])
        let berry = Art.soft([(-18, -56), (-12, -88), (12, -88), (18, -56), (0, -40)])
        return Art.icon("Strawberry Shortcake", [
            Art.part("Outline", "#3A1E24", Art.edge([cake, top, berry], 7)),
            Art.part("Sponge", "#FFE18F", [cake]),
            Art.part("Frosting", "#FFF9F5", [top, Art.slab(-2, -12, 78, 12, 6), Art.slab(-2, 22, 78, 10, 4)]),
            Art.part("Filling Layer", "#F2556E", [Art.slab(-2, 22, 74, 5, 2)]),
            Art.part("Strawberry", "#E8354E", [berry]),
            Art.part("Leaf & Seeds", "#4AA85B", [Art.poly([(-16, -84), (0, -96), (16, -84), (0, -76)])]),
        ])
    }()

    private static let icedBobaMilkTea = {
        let cup = Art.poly([(-54, -40), (54, -40), (40, 84), (-40, 84)])
        let lid = Art.dome(-74, -36, 56)
        let straw = Art.bar(10, -96, -2, -24, 9)
        let pearls = [
            Art.disc(-22, 68, 10), Art.disc(0, 72, 10), Art.disc(22, 68, 10),
            Art.disc(-12, 50, 9.5), Art.disc(14, 50, 9.5),
        ]
        return Art.icon("Iced Boba Milk Tea", [
            Art.part("Outline", "#2E211C", Art.edge([cup, lid, straw], 7)),
            Art.part("Lid & Straw", "#F27999", [straw, lid]),
            Art.part("Cup", "#F5ECE2", [cup]),
            Art.part("Milk Tea", "#D9A878", [Art.poly([(-48, -20), (48, -20), (36, 78), (-36, 78)])]),
            Art.part("Foam Cap", "#FFFBF2", [Art.slab(0, -24, 50, 12, 8)]),
            Art.part("Boba Pearls", "#2E1C16", pearls),
            Art.part("Cup Shine", "#FFFFFF", [Art.bar(-32, -8, -24, 54, 4)], opacity: 0.65),
        ])
    }()

    private static let curryRicePlate = {
        let plate = Art.oval(0, 12, 92, 64, 0)
        let rice = Art.soft([(-72, 12), (-62, -28), (-14, -38), (8, -6), (2, 42), (-54, 46)])
        let curry = Art.soft([(-4, -28), (58, -26), (76, 14), (58, 52), (-14, 54), (-2, 12)])
        let veggies = [Art.slab(26, 2, 13, 10, 4), Art.slab(46, 24, 12, 9, 4), Art.disc(14, 30, 10)]
        return Art.icon("Curry Rice Plate", [
            Art.part("Outline", "#2F1E14", Art.edge([plate], 7)),
            Art.part("Plate", "#F5F2EB", [plate]),
            Art.part("Rice Mound", "#FFFDF7", [rice]),
            Art.part("Curry Sauce", "#9E511F", [curry]),
            Art.part("Vegetables", "#F28B30", veggies),
            Art.part("Parsley", "#4AA854", [Art.disc(-28, -12, 7), Art.disc(-18, -16, 6)]),
        ])
    }()

    private static let steamingNikumanBun = {
        let bun = Art.soft([(-84, 38), (-78, -22), (-30, -56), (30, -56), (78, -22), (84, 38), (64, 72), (-64, 72)])
        let pleats = [
            Art.bar(0, -52, -28, -22, 3.5),
            Art.bar(0, -52, 0, -18, 3.5),
            Art.bar(0, -52, 28, -22, 3.5),
        ]
        let steam = [
            Art.soft([(-28, -66), (-18, -82), (-28, -96), (-18, -96), (-8, -82), (-18, -66)]),
            Art.soft([(16, -68), (26, -84), (16, -98), (26, -98), (36, -84), (26, -68)]),
        ]
        return Art.icon("Steaming Nikuman Bun", [
            Art.part("Outline", "#3B312B", Art.edge([bun], 7)),
            Art.part("Bun", "#FFFBF0", [bun]),
            Art.part("Bun Shade", "#E8DFCE", [Art.oval(0, 56, 64, 16, 0)]),
            Art.part("Pleat Swirl", "#D6C9B4", pleats),
            Art.part("Steam", "#E8F4FA", steam, opacity: 0.85),
        ])
    }()

    private static let goldenCroissant = {
        let body = Art.soft([(-90, 44), (-78, -10), (-34, -52), (34, -52), (78, -10), (90, 44), (58, 52), (36, 18), (0, 26), (-36, 18), (-58, 52)])
        let folds = [
            Art.bar(-36, -42, -28, 22, 4),
            Art.bar(36, -42, 28, 22, 4),
            Art.bar(-62, -16, -54, 36, 3.5),
            Art.bar(62, -16, 54, 36, 3.5),
        ]
        return Art.icon("Golden Croissant", [
            Art.part("Outline", "#4A270E", Art.edge([body], 7)),
            Art.part("Pastry", "#E89B3C", [body]),
            Art.part("Baked Shade", "#C47120", [Art.oval(0, -24, 34, 24, 0)]),
            Art.part("Fold Lines", "#8C4814", folds),
            Art.part("Butter Shine", "#FFE299", [Art.oval(-10, -34, 18, 7, -10), Art.oval(44, -8, 12, 5, 32)]),
        ])
    }()

    private static let glazedPinkDonut = {
        let outer = Art.disc(0, 0, 86), hole = Art.disc(0, 0, 28, isHole: true)
        let glaze = Art.soft([
            (-76, 6), (-68, -48), (-22, -76), (28, -74), (70, -44), (76, 8), (58, 36), (34, 18), (18, 48), (-16, 50), (-36, 22), (-60, 38),
        ])
        let sprinkles = [
            Art.bar(-42, -32, -28, -42, 4),
            Art.bar(26, -46, 40, -34, 4),
            Art.bar(-54, 4, -40, 14, 4),
            Art.bar(42, 2, 54, -10, 4),
            Art.bar(-6, 40, 10, 38, 4),
        ]
        return Art.icon("Glazed Pink Donut", [
            Art.part("Outline", "#422126", Art.edge([outer], 7) + [Art.disc(0, 0, 22, isHole: true)]),
            Art.part("Dough", "#E8AE64", [outer, hole]),
            Art.part("Pink Glaze", "#FF7FB0", [glaze, hole]),
            Art.part("Sprinkles", "#FFE45E", sprinkles),
            Art.part("Glaze Shine", "#FFD6E8", [Art.arcBand(0, 0, 62, 50, -68, -18)]),
        ])
    }()

    private static let softServeSwirlCone = {
        let cone = Art.poly([(-44, 6), (44, 6), (0, 94)])
        let tiers = [
            Art.slab(0, -6, 54, 18, 16),
            Art.slab(0, -34, 42, 16, 14),
            Art.slab(0, -58, 28, 14, 12),
            Art.soft([(-16, -64), (2, -94), (20, -64)]),
        ]
        let grid = [
            Art.bar(-28, 16, 12, 62, 3),
            Art.bar(-8, 16, 22, 48, 3),
            Art.bar(28, 16, -12, 62, 3),
            Art.bar(8, 16, -22, 48, 3),
        ]
        return Art.icon("Soft-Serve Swirl Cone", [
            Art.part("Outline", "#3B2618", Art.edge([cone] + tiers, 7)),
            Art.part("Waffle Cone", "#DFA050", [cone]),
            Art.part("Cone Grid", "#B5732A", grid),
            Art.part("Cream Swirl", "#FFF7EB", tiers),
            Art.part("Swirl Shade", "#F2DEC2", [Art.slab(0, 4, 46, 5, 4), Art.slab(0, -24, 34, 5, 4)]),
            Art.part("Highlight", "#FFFFFF", [Art.oval(-18, -36, 7, 14, 16)]),
        ])
    }()

    private static let fluffyPancakeStack = {
        let cakes = [Art.slab(0, 52, 76, 18, 16), Art.slab(0, 22, 72, 18, 16), Art.slab(0, -8, 68, 18, 16)]
        let syrup = Art.soft([(-52, -22), (52, -22), (58, 14), (42, 26), (34, 2), (16, 34), (2, 10), (-18, 28), (-34, 2), (-50, 18)])
        let butter = Art.slab(0, -30, 24, 12, 4)
        let berry = Art.disc(26, -40, 13)
        return Art.icon("Fluffy Pancake Stack", [
            Art.part("Outline", "#3E2110", Art.edge(cakes + [butter, berry], 7)),
            Art.part("Pancakes", "#F2B65C", cakes),
            Art.part("Stack Shade", "#CC8132", [Art.slab(0, 36, 72, 6, 4), Art.slab(0, 6, 68, 6, 4)]),
            Art.part("Syrup Drip", "#9E4614", [syrup]),
            Art.part("Butter Pat", "#FFF099", [butter]),
            Art.part("Berry", "#E63E55", [berry]),
        ])
    }()

    private static let bentoBox = {
        let box = Art.slab(0, 0, 86, 68, 16)
        return Art.icon("Bento Box", [
            Art.part("Outline", "#1E1A22", Art.edge([box], 7)),
            Art.part("Box", "#302A36", [box]),
            Art.part("Rice Bed", "#FFFDF5", [Art.slab(-36, 0, 38, 54, 10)]),
            Art.part("Plum", "#E03A4E", [Art.disc(-36, 0, 14)]),
            Art.part("Egg Roll", "#FFD44F", [Art.slab(36, -28, 34, 22, 8)]),
            Art.part("Greens & Sausage", "#52B864", [Art.slab(22, 24, 18, 24, 8), Art.slab(52, 24, 16, 22, 10)]),
        ])
    }()

    private static let matchaParfait = {
        let glass = Art.poly([(-48, -16), (48, -16), (26, 68), (-26, 68)])
        let stem = Art.bar(0, 66, 0, 88, 7)
        let base = Art.oval(0, 88, 36, 9, 0)
        let cream = Art.soft([(-46, -16), (-36, -54), (0, -76), (36, -54), (46, -16)])
        let wafer = Art.bar(26, -40, 56, -86, 7)
        return Art.icon("Matcha Parfait", [
            Art.part("Outline", "#24301E", Art.edge([glass, stem, base, cream, wafer], 7)),
            Art.part("Parfait Glass", "#E8F4F2", [glass, stem, base]),
            Art.part("Matcha Layers", "#68A84E", [Art.poly([(-40, -6), (40, -6), (30, 30), (-30, 30)]), Art.poly([(-26, 44), (26, 44), (22, 62), (-22, 62)])]),
            Art.part("Whipped Cream", "#FFFBF2", [cream, Art.slab(0, 36, 28, 7, 4)]),
            Art.part("Red Bean", "#6E2B32", [Art.disc(-18, -32, 12), Art.disc(14, -26, 11)]),
            Art.part("Wafer & Berry", "#E85266", [wafer, Art.disc(0, -74, 13)]),
        ])
    }()

    private static let crispyTempuraShrimp = {
        let tail = Art.poly([(54, -46), (92, -74), (80, -34), (96, -16), (52, -22)])
        let batter = Art.soft([(-78, 34), (-64, -14), (-14, -42), (56, -42), (62, -16), (20, 4), (-16, 36), (-46, 62)])
        let flakes = [
            Art.disc(-48, -10, 12), Art.disc(-16, -24, 13), Art.disc(22, -26, 12),
            Art.disc(-28, 28, 12), Art.disc(4, 14, 11),
        ]
        return Art.icon("Crispy Tempura Shrimp", [
            Art.part("Outline", "#4A2612", Art.edge([tail, batter], 7)),
            Art.part("Tail Fin", "#E8543C", [tail]),
            Art.part("Crispy Batter", "#F2B84B", [batter]),
            Art.part("Batter Shade", "#D48828", [Art.oval(-18, 12, 34, 16, -28)]),
            Art.part("Crunch Flakes", "#FFE28A", flakes),
        ])
    }()

    private static let meltyPizzaSlice = {
        let crust = Art.soft([(-76, -54), (0, -76), (76, -54), (72, -32), (0, -52), (-72, -32)])
        let cheese = Art.poly([(-70, -34), (70, -34), (0, 88)])
        let pep = [Art.disc(-22, -12, 16), Art.disc(24, -6, 16), Art.disc(0, 34, 15)]
        let basil = [Art.oval(4, -22, 10, 6, -25), Art.oval(-14, 16, 9, 5, 30)]
        return Art.icon("Melty Pizza Slice", [
            Art.part("Outline", "#422112", Art.edge([crust, cheese], 7)),
            Art.part("Crust", "#DF9646", [crust]),
            Art.part("Sauce Edge", "#D43B2C", [Art.poly([(-70, -36), (70, -36), (62, -22), (-62, -22)])]),
            Art.part("Cheese", "#FFD34E", [cheese]),
            Art.part("Pepperoni", "#C92E28", pep),
            Art.part("Basil", "#4AA64E", basil),
        ])
    }()

    // MARK: - 21 Animal Bounce Guides

    static let animals: [CompositeVectorIcon] = [
        blackCat,
        blackCatSilhouette,
        calicoCat,
        shibaInu,
        fluffyLopBunny,
        redPanda,
        giantPanda,
        nineTailKitsune,
        sleepyOwl,
        snowFairyBird,
        goldenDuckling,
        koiFish,
        spottedBouncyFrog,
        pinkAxolotl,
        babyWyvern,
        chibiPenguin,
        littleBearCub,
        puffCheekHamster,
        bioluminescentJellyfish,
        goldenHoneybee,
        capybaraWithYuzu,
    ]

    /// Sleek obsidian black cat with bright amber-gold eyes, inner ear detail, and a curving tail.
    private static let blackCat = {
        let head = Art.soft([(-64, 4), (-58, -42), (0, -54), (58, -42), (64, 4), (48, 46), (0, 56), (-48, 46)])
        let ears = Art.both([(18, -44), (54, -90), (60, -28)])
        let tail = Art.soft([(44, 48), (74, 40), (92, 6), (86, -34), (72, -32), (76, 4), (60, 30), (36, 36)])
        let innerEars = Art.both([(28, -42), (49, -74), (52, -34)])
        let eyes = [Art.oval(-26, 2, 16, 13, 12), Art.oval(26, 2, 16, 13, -12)]
        let pupils = [Art.oval(-26, 2, 4.5, 11, 0), Art.oval(26, 2, 4.5, 11, 0), Art.poly([(-6, 18), (6, 18), (0, 26)])]
        return Art.icon("Black Cat", [
            Art.part("Outline", "#08090E", Art.edge([head, tail] + ears, 6)),
            Art.part("Obsidian Fur", "#171923", [head, tail] + ears),
            Art.part("Fur Sheen", "#353B52", [Art.oval(-22, -32, 22, 8, -16)]),
            Art.part("Inner Ears", "#8C4A66", innerEars),
            Art.part("Amber Eyes", "#FFBA26", eyes),
            Art.part("Pupils & Nose", "#0C0E14", pupils),
            Art.part("Eye Shine", "#FFF6CC", [Art.disc(-30, -2, 4), Art.disc(22, -2, 4)]),
        ])
    }()

    /// Crisp arched/leaping black cat silhouette with customizable moonlit rim glow and glowing eyes.
    private static let blackCatSilhouette = {
        let body = Art.soft([
            (-76, 60), (-64, 8), (-34, -38), (12, -46), (52, -20), (66, 32), (72, 64), (52, 66), (42, 26), (12, 12), (-22, 18), (-44, 62),
        ])
        let head = Art.disc(-48, -32, 28)
        let ears = [Art.poly([(-68, -48), (-74, -84), (-48, -58)]), Art.poly([(-46, -58), (-30, -86), (-26, -48)])]
        let tail = Art.soft([(44, -18), (74, -48), (82, -84), (66, -86), (58, -52), (34, -26)])
        let silhouette = [body, head, tail] + ears
        return Art.icon("Black Cat Silhouette", [
            Art.part("Moonlit Rim Glow", "#9CE4FF", Art.edge(silhouette, 10), opacity: 0.45),
            Art.part("Cat Silhouette", "#0E1018", silhouette),
            Art.part("Glowing Eyes", "#FFD54F", [Art.oval(-58, -34, 8, 5.5, 16), Art.oval(-38, -34, 8, 5.5, -16)]),
            Art.part("Eye Glint", "#FFFFFF", [Art.disc(-60, -35, 2.5), Art.disc(-40, -35, 2.5)]),
        ])
    }()

    private static let calicoCat = {
        let head = Art.soft([(-72, 10), (-64, -42), (0, -54), (64, -42), (72, 10), (54, 60), (0, 70), (-54, 60)])
        let ears = Art.both([(20, -44), (58, -90), (64, -24)])
        return Art.icon("Calico Cat", [
            Art.part("Outline", "#2E221D", Art.edge([head] + ears, 7)),
            Art.part("Cream Fur", "#FFF8ED", [head] + ears),
            Art.part("Ginger Patch", "#F08B3C", [Art.soft([(-64, -36), (-18, -50), (-12, 2), (-68, 8)]), Art.poly([(-20, -44), (-58, -90), (-64, -24)])]),
            Art.part("Charcoal Patch", "#3A3842", [Art.soft([(18, -48), (64, -36), (66, 18), (24, 14)]), Art.poly([(20, -44), (58, -90), (64, -24)])]),
            Art.part("Inner Ears", "#FFAEC2", Art.both([(30, -44), (52, -74), (54, -34)])),
            Art.part("Face & Nose", "#2A2226", [Art.disc(-26, 14, 9), Art.disc(26, 14, 9), Art.poly([(-7, 26), (7, 26), (0, 35)])]),
        ])
    }()

    private static let shibaInu = {
        let head = Art.soft([(-76, 14), (-64, -38), (0, -50), (64, -38), (76, 14), (56, 62), (0, 72), (-56, 62)])
        let ears = Art.both([(22, -40), (62, -88), (66, -18)])
        let mask = Art.soft([(-66, 22), (-32, 6), (0, 18), (32, 6), (66, 22), (48, 62), (0, 70), (-48, 62)])
        let brows = [Art.disc(-22, -16, 8), Art.disc(22, -16, 8)]
        return Art.icon("Shiba Inu", [
            Art.part("Outline", "#3A2314", Art.edge([head] + ears, 7)),
            Art.part("Cinnamon Fur", "#DF8E42", [head] + ears),
            Art.part("Cream Mask", "#FFF5E2", [mask] + brows),
            Art.part("Inner Ears", "#FFE1C4", Art.both([(32, -40), (54, -72), (56, -28)])),
            Art.part("Eyes & Nose", "#261B16", [Art.disc(-28, 4, 8), Art.disc(28, 4, 8), Art.oval(0, 22, 11, 8, 0)]),
            Art.part("Blush", "#FF9EAA", [Art.oval(-44, 24, 11, 6, 0), Art.oval(44, 24, 11, 6, 0)], opacity: 0.75),
        ])
    }()

    private static let fluffyLopBunny = {
        let head = Art.soft([(-58, 12), (-54, -44), (0, -56), (54, -44), (58, 12), (44, 58), (0, 68), (-44, 58)])
        let ears = [
            Art.oval(-68, 20, 22, 54, 14),
            Art.oval(68, 20, 22, 54, -14),
        ]
        return Art.icon("Fluffy Lop Bunny", [
            Art.part("Outline", "#423338", Art.edge([head] + ears, 7)),
            Art.part("Lop Ears", "#F2E5DF", ears),
            Art.part("Inner Ears", "#FFB5C8", [Art.oval(-68, 26, 11, 34, 14), Art.oval(68, 26, 11, 34, -14)]),
            Art.part("Bunny Fur", "#FFFBF8", [head]),
            Art.part("Eyes", "#30242A", [Art.disc(-22, 4, 9), Art.disc(22, 4, 9)]),
            Art.part("Nose & Cheeks", "#FF9BB8", [Art.oval(0, 18, 8, 6, 0), Art.oval(-36, 22, 10, 6, 0), Art.oval(36, 22, 10, 6, 0)]),
        ])
    }()

    private static let redPanda = {
        let head = Art.soft([(-76, 16), (-64, -36), (0, -50), (64, -36), (76, 16), (56, 62), (0, 72), (-56, 62)])
        let ears = Art.both([(24, -42), (62, -82), (66, -24)])
        let cream = [
            Art.oval(-48, 24, 24, 18, -14), Art.oval(48, 24, 24, 18, 14),
            Art.oval(0, 32, 24, 18, 0), Art.disc(-22, -16, 9), Art.disc(22, -16, 9),
        ] + Art.both([(34, -44), (56, -72), (56, -34)])
        let dark = [Art.bar(-28, 12, -34, 46, 7), Art.bar(28, 12, 34, 46, 7), Art.oval(0, 56, 28, 10, 0)]
        return Art.icon("Red Panda", [
            Art.part("Outline", "#2E1712", Art.edge([head] + ears, 7)),
            Art.part("Rust Fur", "#D45828", [head] + ears),
            Art.part("Cream Markings", "#FFF5E8", cream),
            Art.part("Dark Markings", "#3B1E18", dark),
            Art.part("Eyes & Nose", "#1E1414", [Art.disc(-26, 4, 9), Art.disc(26, 4, 9), Art.oval(0, 24, 10, 7, 0)]),
            Art.part("Eye Shine", "#FFFFFF", [Art.disc(-29, 1, 3.5), Art.disc(23, 1, 3.5)]),
        ])
    }()

    private static let giantPanda = {
        let head = Art.oval(0, 12, 76, 64, 0)
        let ears = [Art.disc(-56, -48, 26), Art.disc(56, -48, 26)]
        let patches = [Art.oval(-30, 8, 22, 17, -24), Art.oval(30, 8, 22, 17, 24)]
        return Art.icon("Giant Panda", [
            Art.part("Outline", "#1A1C20", Art.edge([head] + ears, 7)),
            Art.part("Ears", "#22252C", ears),
            Art.part("White Fur", "#FFFFFF", [head]),
            Art.part("Eye Patches & Nose", "#22252C", patches + [Art.oval(0, 28, 13, 9, 0)]),
            Art.part("Eye Shine", "#FFFFFF", [Art.disc(-26, 6, 6), Art.disc(26, 6, 6)]),
            Art.part("Bamboo Leaf", "#59B85B", [Art.oval(44, -66, 20, 8, -28), Art.oval(58, -54, 16, 7, 14)]),
        ])
    }()

    private static let nineTailKitsune = {
        let tails = (-3...3).map { i -> Art.Contour in
            let deg = Double(i) * 26
            return Art.drop(deg, 26, 94, 14)
        }
        let tips = (-3...3).map { i -> Art.Contour in
            let deg = Double(i) * 26
            let pt = Art.point(82, deg)
            return Art.disc(pt.x, pt.y, 11)
        }
        let head = Art.soft([(-52, 8), (-42, -32), (0, -40), (42, -32), (52, 8), (0, 56)])
        let ears = Art.both([(14, -32), (44, -76), (48, -14)])
        return Art.icon("Nine-Tail Kitsune", [
            Art.part("Outline", "#3A1C24", Art.edge(tails + [head] + ears, 6)),
            Art.part("Tail Fan", "#FFF9F2", tails),
            Art.part("Crimson Tips", "#E64545", tips),
            Art.part("Fox Coat", "#FFFFFF", [head] + ears),
            Art.part("Inner Ears", "#F26D7D", Art.both([(22, -32), (38, -62), (40, -20)])),
            Art.part("Eyes & Jewel", "#FFA826", [Art.oval(-18, 6, 11, 5, 18), Art.oval(18, 6, 11, 5, -18), Art.poly([(0, -24), (8, -12), (0, 0), (-8, -12)])]),
        ])
    }()

    private static let sleepyOwl = {
        let body = Art.oval(0, 8, 72, 76, 0)
        let tufts = Art.both([(24, -56), (56, -84), (62, -34)])
        let wings = [Art.oval(-68, 22, 16, 36, 14), Art.oval(68, 22, 16, 36, -14)]
        let sleepy = [
            Art.arcBand(-26, -12, 16, 10, 110, 250),
            Art.arcBand(26, -12, 16, 10, 110, 250),
        ]
        return Art.icon("Sleepy Owl", [
            Art.part("Outline", "#2E221D", Art.edge([body] + tufts + wings, 7)),
            Art.part("Feathers", "#8C684E", [body] + tufts + wings),
            Art.part("Belly Plumage", "#EAD7BE", [Art.oval(0, 38, 46, 38, 0)]),
            Art.part("Face Disc", "#FFF3E0", [Art.disc(-26, -12, 24), Art.disc(26, -12, 24)]),
            Art.part("Sleepy Eyes", "#3A2820", sleepy),
            Art.part("Beak", "#F2A83B", [Art.poly([(-10, -2), (10, -2), (0, 18)])]),
        ])
    }()

    private static let snowFairyBird = {
        let body = Art.soft([(-74, 16), (-70, -44), (-26, -74), (26, -74), (70, -44), (74, 16), (54, 68), (-54, 68)])
        let tail = Art.poly([(52, 32), (92, 56), (82, 74), (40, 56)])
        let wing = Art.oval(46, 18, 22, 34, -18)
        return Art.icon("Snow Fairy Bird", [
            Art.part("Outline", "#2A2E38", Art.edge([body, tail], 7)),
            Art.part("Wing & Tail", "#2D313B", [tail, wing]),
            Art.part("Snow Plumage", "#FFFFFF", [body]),
            Art.part("Belly Shadow", "#DCE8F2", [Art.oval(0, 52, 54, 18, 0)]),
            Art.part("Eyes & Beak", "#1E222A", [Art.disc(-24, -10, 8), Art.disc(16, -10, 8), Art.poly([(-10, -2), (2, -2), (-4, 8)])]),
            Art.part("Blush", "#FFB3C6", [Art.oval(-38, 4, 10, 6, 0), Art.oval(30, 4, 10, 6, 0)], opacity: 0.8),
        ])
    }()

    private static let goldenDuckling = {
        let body = Art.soft([(-68, 28), (-62, -32), (-16, -66), (26, -62), (56, -24), (74, 24), (56, 68), (-52, 68)])
        let tuft = Art.soft([(-6, -64), (2, -88), (18, -68), (26, -82), (26, -58)])
        return Art.icon("Golden Duckling", [
            Art.part("Outline", "#4A2E0E", Art.edge([body, tuft], 7)),
            Art.part("Yellow Down", "#FFD642", [body, tuft]),
            Art.part("Wing Shade", "#F0AE24", [Art.oval(28, 26, 28, 20, -14)]),
            Art.part("Orange Bill", "#FF7F2A", [Art.oval(-48, 8, 24, 13, 0)]),
            Art.part("Eyes", "#261B12", [Art.disc(-22, -16, 9)]),
            Art.part("Cheek Blush", "#FF9A8B", [Art.oval(-10, 2, 11, 7, 0)], opacity: 0.75),
        ])
    }()

    private static let koiFish = {
        let body = Art.soft([(-86, -16), (-86, 8), (-42, 34), (0, 22), (44, 34), (62, 6), (20, -34), (-36, -46)])
        let tail = Art.poly([(48, 12), (88, -22), (78, 18), (88, 56), (44, 28)])
        let fins = [Art.poly([(-16, -34), (10, -68), (22, -30)]), Art.poly([(-24, 24), (-4, 62), (12, 24)])]
        return Art.icon("Koi Fish", [
            Art.part("Outline", "#242A36", Art.edge([body, tail] + fins, 6)),
            Art.part("Fins", "#F5D9C4", [tail] + fins),
            Art.part("Pearl Body", "#FFFDF8", [body]),
            Art.part("Vermilion Spots", "#F04E2E", [Art.oval(-30, -10, 24, 18, -16), Art.oval(24, -4, 18, 14, 20)]),
            Art.part("Ink Spots", "#242830", [Art.disc(-2, -14, 11), Art.disc(38, 12, 9)]),
            Art.part("Eye", "#1B1E26", [Art.disc(-54, -4, 6.5)]),
        ])
    }()

    private static let spottedBouncyFrog = {
        let head = Art.oval(0, 16, 80, 56, 0)
        let eyeLumps = [Art.disc(-42, -38, 26), Art.disc(42, -38, 26)]
        let spots = [Art.disc(-48, 18, 12), Art.disc(48, 18, 12), Art.disc(0, -18, 10)]
        return Art.icon("Spotted Bouncy Frog", [
            Art.part("Outline", "#1E3822", Art.edge([head] + eyeLumps, 7)),
            Art.part("Green Skin", "#5CC95B", [head] + eyeLumps),
            Art.part("Moss Spots", "#3B9444", spots),
            Art.part("Cream Belly", "#EBF7C8", [Art.oval(0, 44, 52, 22, 0)]),
            Art.part("Eyes", "#1E2620", [Art.disc(-42, -38, 14), Art.disc(42, -38, 14)]),
            Art.part("Blush & Smile", "#FF8FA8", [Art.oval(-54, 8, 12, 7, 0), Art.oval(54, 8, 12, 7, 0), Art.arcBand(0, 10, 22, 16, 130, 230)]),
        ])
    }()

    private static let pinkAxolotl = {
        let head = Art.oval(0, 10, 62, 54, 0)
        let gills = Art.both([(54, -18), (92, -38), (88, -18), (62, -2)])
            + Art.both([(56, 8), (94, 4), (90, 22), (60, 20)])
            + Art.both([(50, 30), (84, 42), (76, 56), (48, 42)])
        return Art.icon("Pink Axolotl", [
            Art.part("Outline", "#4A2034", Art.edge([head] + gills, 6)),
            Art.part("Feathery Gills", "#F25595", gills),
            Art.part("Pink Head", "#FFC2D9", [head]),
            Art.part("Cheek Blush", "#FF8AB8", [Art.oval(-36, 22, 12, 7, 0), Art.oval(36, 22, 12, 7, 0)], opacity: 0.8),
            Art.part("Eyes & Smile", "#2E1A24", [Art.disc(-24, 4, 8.5), Art.disc(24, 4, 8.5), Art.arcBand(0, 12, 18, 13, 130, 230)]),
            Art.part("Eye Shine", "#FFFFFF", [Art.disc(-27, 1, 3.5), Art.disc(21, 1, 3.5)]),
        ])
    }()

    private static let babyWyvern = {
        let head = Art.soft([(-48, 10), (-44, -40), (0, -52), (44, -40), (48, 10), (34, 58), (-34, 58)])
        let wings = Art.both([(36, 4), (90, -34), (82, 22), (56, 12), (68, 42), (34, 34)])
        let horns = Art.both([(16, -46), (40, -86), (34, -42)])
        return Art.icon("Baby Wyvern", [
            Art.part("Outline", "#152E2B", Art.edge([head] + wings + horns, 6)),
            Art.part("Wings", "#268C7D", wings),
            Art.part("Horns", "#F5C451", horns),
            Art.part("Scales", "#38B89C", [head]),
            Art.part("Belly Plates", "#E8F5CC", [Art.oval(0, 36, 28, 20, 0)]),
            Art.part("Eyes", "#FFAD29", [Art.oval(-20, -2, 11, 13, 8), Art.oval(20, -2, 11, 13, -8)]),
        ])
    }()

    private static let chibiPenguin = {
        let body = Art.oval(0, 6, 66, 78, 0)
        let flippers = [Art.oval(-68, 16, 16, 36, 18), Art.oval(68, 16, 16, 36, -18)]
        let feet = [Art.oval(-26, 78, 18, 10, -10), Art.oval(26, 78, 18, 10, 10)]
        let belly = Art.soft([(-46, 20), (-42, -26), (-14, -36), (0, -18), (14, -36), (42, -26), (46, 20), (34, 68), (-34, 68)])
        return Art.icon("Chibi Penguin", [
            Art.part("Outline", "#182030", Art.edge([body] + flippers + feet, 7)),
            Art.part("Beak & Feet", "#FFAB36", feet + [Art.poly([(-12, -2), (12, -2), (0, 14)])]),
            Art.part("Navy Coat", "#2E3E5C", [body] + flippers),
            Art.part("White Belly", "#FFFFFF", [belly]),
            Art.part("Eyes", "#1A202C", [Art.disc(-22, -16, 8), Art.disc(22, -16, 8)]),
            Art.part("Blush", "#FF9EB5", [Art.oval(-34, -2, 9, 5.5, 0), Art.oval(34, -2, 9, 5.5, 0)], opacity: 0.8),
        ])
    }()

    private static let littleBearCub = {
        let head = Art.oval(0, 12, 74, 64, 0)
        let ears = [Art.disc(-54, -44, 24), Art.disc(54, -44, 24)]
        return Art.icon("Little Bear Cub", [
            Art.part("Outline", "#331E12", Art.edge([head] + ears, 7)),
            Art.part("Brown Fur", "#9E6338", [head] + ears),
            Art.part("Inner Ears", "#D9A47C", [Art.disc(-54, -44, 13), Art.disc(54, -44, 13)]),
            Art.part("Cream Snout", "#F5DEC2", [Art.oval(0, 26, 28, 22, 0)]),
            Art.part("Eyes & Nose", "#261810", [Art.disc(-28, 0, 8.5), Art.disc(28, 0, 8.5), Art.oval(0, 18, 12, 8, 0)]),
            Art.part("Cheeks", "#F28D99", [Art.oval(-44, 18, 11, 6.5, 0), Art.oval(44, 18, 11, 6.5, 0)], opacity: 0.75),
        ])
    }()

    private static let puffCheekHamster = {
        let head = Art.soft([(-82, 24), (-64, -42), (0, -56), (64, -42), (82, 24), (58, 68), (-58, 68)])
        let ears = [Art.disc(-50, -50, 20), Art.disc(50, -50, 20)]
        let cheeks = [Art.oval(-44, 28, 34, 28, -10), Art.oval(44, 28, 34, 28, 10), Art.oval(0, 38, 36, 24, 0)]
        let seed = Art.oval(0, 56, 13, 18, 0)
        return Art.icon("Puff-Cheek Hamster", [
            Art.part("Outline", "#3E2618", Art.edge([head] + ears, 7)),
            Art.part("Apricot Fur", "#F0A85B", [head] + ears),
            Art.part("Puffed Cheeks", "#FFF9F0", cheeks),
            Art.part("Inner Ears", "#FFB2C4", [Art.disc(-50, -50, 11), Art.disc(50, -50, 11)]),
            Art.part("Eyes & Nose", "#261B16", [Art.disc(-28, -4, 9), Art.disc(28, -4, 9), Art.oval(0, 12, 8, 6, 0)]),
            Art.part("Seed", "#4A4E5A", [seed]),
        ])
    }()

    private static let bioluminescentJellyfish = {
        let bell = Art.dome(-74, 8, 66)
        let tentacles = [
            Art.soft([(-42, 4), (-52, 42), (-36, 82), (-28, 82), (-40, 42), (-30, 4)]),
            Art.soft([(-14, 6), (-22, 48), (-8, 88), (0, 88), (-12, 48), (-2, 6)]),
            Art.soft([(14, 6), (22, 48), (8, 88), (16, 88), (32, 48), (24, 6)]),
            Art.soft([(38, 4), (50, 42), (36, 80), (44, 80), (60, 42), (48, 4)]),
        ]
        return Art.icon("Bioluminescent Jellyfish", [
            Art.part("Glow Halo", "#3CE8FF", Art.edge([bell], 12), opacity: 0.35),
            Art.part("Tentacles", "#C77DFF", tentacles, opacity: 0.85),
            Art.part("Bell Dome", "#4DD9FF", [bell], opacity: 0.9),
            Art.part("Inner Canopy", "#8A5CF6", [Art.dome(-52, 6, 48)], opacity: 0.7),
            Art.part("Bio Spots", "#A8FFF5", [Art.disc(-28, -32, 9), Art.disc(8, -46, 11), Art.disc(34, -22, 8)]),
            Art.part("Bell Shine", "#FFFFFF", [Art.oval(-32, -48, 16, 7, -34)], opacity: 0.85),
        ])
    }()

    private static let goldenHoneybee = {
        let body = Art.oval(0, 14, 68, 52, 0)
        let wings = [Art.oval(-30, -48, 30, 24, -28), Art.oval(30, -48, 30, 24, 28)]
        let stripes = [Art.slab(-8, 14, 11, 48, 4), Art.slab(24, 14, 11, 44, 4), Art.poly([(54, 4), (78, 14), (54, 24)])]
        let antennae = [Art.bar(-42, -26, -62, -58, 3.5), Art.bar(-24, -30, -34, -66, 3.5)]
        return Art.icon("Golden Honeybee", [
            Art.part("Outline", "#261E14", Art.edge([body] + wings, 6)),
            Art.part("Wings", "#DDF5FF", wings, opacity: 0.88),
            Art.part("Golden Body", "#FFD03B", [body]),
            Art.part("Dark Stripes", "#2B241E", stripes),
            Art.part("Face & Antennae", "#221C18", antennae + [Art.disc(-42, 6, 8)]),
            Art.part("Cheeks", "#FF9EAA", [Art.oval(-38, 22, 10, 6, 0)], opacity: 0.8),
        ])
    }()

    private static let capybaraWithYuzu = {
        let head = Art.slab(0, 20, 76, 56, 34)
        let ears = [Art.oval(-58, -28, 16, 12, -26), Art.oval(58, -28, 16, 12, 26)]
        let yuzu = Art.disc(0, -56, 26)
        let leaf = Art.oval(24, -76, 16, 8, -24)
        return Art.icon("Capybara with Yuzu", [
            Art.part("Outline", "#332216", Art.edge([head, yuzu, leaf] + ears, 7)),
            Art.part("Capybara Fur", "#9E724C", [head] + ears),
            Art.part("Snout Shade", "#785134", [Art.slab(0, 38, 42, 26, 18)]),
            Art.part("Yuzu Citrus", "#FFCA2E", [yuzu]),
            Art.part("Yuzu Leaf", "#52AD4E", [leaf]),
            Art.part("Calm Face", "#2A1B12", [Art.bar(-42, 8, -22, 8, 3.5), Art.bar(22, 8, 42, 8, 3.5), Art.oval(-12, 30, 5, 3.5, 0), Art.oval(12, 30, 5, 3.5, 0)]),
        ])
    }()
}
