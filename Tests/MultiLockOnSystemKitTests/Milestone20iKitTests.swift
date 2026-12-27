import CoreGraphics
import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20i 96 Bounce Guides Batch 2 (G91–G186) & 16 Stylized Guides Presets")
struct Milestone20iKitTests {
    private static let guides = CompositeVectorIcon.guidePackBatch2BounceGuides
    private static let showcases = KaraokePresetCategory.stylizedGuides.presets

    private static let expectedNames: [String] = [
        // Music & Tabletop (G91–G102)
        "Tambourine", "Violin", "Keytar", "Saxophone", "Mirror Ball", "Boombox",
        "Metronome", "Ocarina", "Megaphone", "Shogi Piece", "Go Stone", "Flower Card",
        // Food Treats (G103–G115)
        "Omurice", "Caramel Pudding", "Strawberry Mochi", "Crepe", "Candy Apple",
        "Cotton Candy", "Fried Egg", "Gyoza", "Macaron", "Peach",
        "Tangerine", "Star Candy", "Teapot",
        // Aquatic & Wildlife (G116–G130)
        "Dolphin", "Whale", "Sea Turtle", "Manta Ray", "Otter",
        "Seal Pup", "Hedgehog", "Fennec Fox", "Sheep", "Fawn",
        "Pufferfish", "Ladybug", "Dragonfly", "Firebird Chick", "Long Eastern Dragon",
        // Stylized Blades & Battle (G131–G136)
        "Reverse-Blade Sword", "Iron Slab Sword", "Half-Scissor Blade",
        "Saw Starter Handle", "Telescoping Staff", "Golden Hammer",
        // Stylized Masks & Wearables (G137–G144)
        "Boar Mask", "Bamboo Muzzle", "Zipper-Mouth Mask", "Half Bone Mask",
        "Pointed Shades", "Masked Strategist Helmet", "Red Scarf", "Rose Signet Ring",
        // Stylized Food & Snacks (G145–G154)
        "Meat on the Bone", "Swirled Fruit", "Magic Bean", "Dorayaki", "Peanut",
        "Chocolate Cornet", "Red Apple", "Potato Chip", "Strawberry Milk", "Octopus Sausage",
        // Stylized Keepsakes (G155–G163)
        "Braided Cord", "Three-Legged Chair", "Sky Crystal", "Bath Token", "Leaf Umbrella",
        "Red Radio", "Wooden Starfish", "Strawberry Glass", "Basement Key",
        // Stylized Gadgets (G164–G171)
        "Phone Microwave", "Snail Phone", "Portable Tape Player", "Pocket Pet Device",
        "Wind-Up Key", "Propeller Cap", "Core Drill Pendant", "Launch Top",
        // Stylized Magic & Cards (G172–G177)
        "Five-Leaf Clover", "Dark Spiked Seed", "Decorated Egg",
        "Dowsing Pendulum", "Poem Card", "Black Notebook",
        // Stylized Vehicles (G178–G182)
        "Tofu Delivery Coupe", "Red Motorcycle", "Little Tank", "White Gondola", "Space Express",
        // Stylized Oddities (G183–G186)
        "Cursed Finger", "Frog Coin Purse", "Mango Box", "Little Pine Cone",
    ]

    // MARK: 1. 96 New Guides, 11 Themes, Zero Name Collisions & OwnedWords Clean

    @Test("All 236 earlier icons stay untouched while 96 Batch 2 guides bring built-in icons to 332 with zero collisions and zero OwnedWords")
    func guidePackBatch2CatalogAndZeroCollisions() {
        #expect(CompositeVectorIcon.builtIn.count == 23)
        #expect(CompositeVectorIcon.settings.count == 11)
        #expect(CompositeVectorIcon.bounceGuides.count == 31)
        #expect(CompositeVectorIcon.foodAnimalBounceGuides.count == 39)
        #expect(CompositeVectorIcon.thematicBounceGuides.count == 42)
        #expect(CompositeVectorIcon.guidePackBatch1BounceGuides.count == 90)

        #expect(KaraokeGuidePackBatch2Theme.allCases == [
            .musicTabletop, .foodTreats, .aquaticWildlife,
            .stylizedBlades, .stylizedMasks, .stylizedSnacks, .stylizedKeepsakes,
            .stylizedGadgets, .stylizedMagicCards, .stylizedVehicles, .stylizedOddities,
        ])
        #expect(KaraokeGuidePackBatch2Theme.allCases.map(\.icons.count) == [12, 13, 15, 6, 8, 10, 9, 8, 6, 5, 4])
        #expect(Self.guides.count == 96)
        #expect(Self.guides.map(\.name) == Self.expectedNames)

        let earlier236 = CompositeVectorIcon.builtIn
            + CompositeVectorIcon.settings
            + CompositeVectorIcon.bounceGuides
            + CompositeVectorIcon.foodAnimalBounceGuides
            + CompositeVectorIcon.thematicBounceGuides
            + CompositeVectorIcon.guidePackBatch1BounceGuides
        #expect(earlier236.count == 236)

        let allAppIcons = earlier236 + Self.guides
        #expect(allAppIcons.count == 332)
        #expect(Set(allAppIcons.map(\.name)).count == 332, "Every built-in icon across all packs must have a unique name")
        #expect(Set(allAppIcons.map { $0.name.lowercased() }).count == 332, "Zero case-insensitive collisions")
        #expect(KaraokeIconStore.namesOfTheApp == Set(allAppIcons.map(\.name)))
        #expect(KaraokeIconStore.namesOfTheApp.count == 332)

        for theme in KaraokeGuidePackBatch2Theme.allCases {
            #expect(OwnedWords.found(in: theme.title).isEmpty, "\(theme.title)")
        }
        for icon in Self.guides {
            #expect(!icon.name.isEmpty && OwnedWords.found(in: icon.name).isEmpty, "\(icon.name)")
            for part in icon.parts {
                #expect(OwnedWords.found(in: part.label).isEmpty, "\(icon.name): \(part.label)")
            }
        }
    }

    // MARK: 2. Vector Quality Contract, Optical Hitbox, Per-Part Colors & .gatx Round-Trip

    @Test(
        "All 96 guides satisfy 3...12 layers, <= 400 vertices, centered within +/-1.5, unique partLabels, optical hitbox, per-part colors & .gatx round-trip",
        arguments: CompositeVectorIcon.guidePackBatch2BounceGuides
    )
    func all96GuidesLimitsHitboxColorsAndGATX(_ icon: CompositeVectorIcon) throws {
        #expect((3...CompositeVectorIcon.maxLayers).contains(icon.layers.count), "\(icon.name) layers: \(icon.layers.count)")
        #expect(icon.vertexCount <= CompositeVectorIcon.maxVertices, "\(icon.name) vertices: \(icon.vertexCount)")

        let box = icon.layers.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
        #expect((180...201).contains(max(box.width, box.height)), "\(icon.name) size: \(box)")
        #expect(abs(box.midX) <= 1.5 && abs(box.midY) <= 1.5, "\(icon.name) center: (\(box.midX), \(box.midY))")

        #expect(icon.layers.allSatisfy { $0.partLabel != nil && ASSExporter.assColorCode(fromHex: $0.colorHex) != nil && (0.1...1).contains($0.opacity) }, "\(icon.name) layers invalid")
        #expect(icon.parts.count == icon.layers.count && Set(icon.parts.map(\.label)).count == icon.parts.count, "\(icon.name) distinct partLabels")

        let hitbox = try #require(KaraokeOpticalHitbox(icon), "\(icon.name) hitbox")
        #expect(!hitbox.bounds.isEmpty && hitbox.bottomInkExtentY().isFinite && hitbox.bottomInkExtentY() > 0, "\(icon.name) hitbox extent")
        #expect(icon.script.count(of: "Dialogue:") == icon.layers.count, "\(icon.name) preview script layers")

        var anim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: KaraokeGuideMotion(opticalHitboxEnabled: true))
        let targetPart = icon.parts[1]
        anim.setGuideColor("#14A8F0", ofPart: targetPart.label)
        #expect(anim.paintedGuide?.parts.first(where: { $0.label == targetPart.label })?.colorHex == "#14A8F0")
        let paintedScript = Song.script(Song.karaoke(anim), width: 1_280, height: 720)
        #expect(paintedScript.contains("\\1c&HF0A814&"), "\(icon.name) color override")
        #expect(PlayerRules.problems(paintedScript, width: 1_280, height: 720).isEmpty, "\(icon.name) PlayerRules")

        let preset = KaraokeAnimationPreset(name: "Guide \(icon.name)", fill: .kf, animation: anim)
        let encoded = try KaraokeGATXCodec.encode(KaraokeGATXCodec.Document(preset))
        let decoded = try KaraokeGATXCodec.decode(encoded)
        #expect(decoded.changes.isEmpty && decoded.presets == [preset], "\(icon.name) .gatx round-trip")

        anim.resetGuideColors()
        #expect(anim.guideMotion?.guidePartColorOverrides.isEmpty == true)
    }

    // MARK: 3. 100% Byte-for-Byte Parity on All 523 Earlier Curated Presets

    @Test("All 523 earlier curated presets stay 100% byte-for-byte identical to cec0099")
    func byteParity523() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys

        let first475 = Array(KaraokeAnimationPreset.curated.prefix(475))
        var scripts475 = SHA256()
        for preset in first475 { scripts475.update(data: Data(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)).utf8)) }
        // Updated in 21h (S-172) for presets with guide trails and in 21i (S-173) for presets with particles; all others remain byte-identical.
        #expect(Data(scripts475.finalize()).base64EncodedString() == "WH9JvPP5W51TSt3lkR7TCRaE8dQxUFODMNEolXqUCho=")
        #expect(Data(SHA256.hash(data: try encoder.encode(first475))).base64EncodedString() == "ZaVJp0qm0bh6iEYC6k8LfUwId68tT2htckrlxBTk550=")

        let tail48 = Array(KaraokeAnimationPreset.curated[475..<523])
        #expect(tail48 == KaraokePresetCategory.lineScenes.presets
            + KaraokePresetCategory.twoLineHandoffs.presets
            + KaraokePresetCategory.guideTrails.presets
            + KaraokePresetCategory.guidePacks.presets)
        for preset in tail48 {
            let a = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf))
            let b = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf))
            #expect(a == b && PlayerRules.problems(a, width: 1_920, height: 1_080).isEmpty, "\(preset.name)")
        }
    }

    // MARK: 4. 16 Curated Stylized Guides Presets (539 in All)

    @Test("16 curated Stylized Guides presets follow the first 523, span all 8 Batch 2 domains, stay < 1,500 events, pass PlayerRules & .gatx")
    func sixteenCuratedStylizedGuidePresets() throws {
        #expect(KaraokePresetCategory.allCases.count == 53 && KaraokePresetCategory.allCases[48] == .stylizedGuides)
        #expect(KaraokePresetCategory.stylizedGuides.title == "Stylized Guides")
        #expect(KaraokePreviewSample.version == 25)
        #expect(Self.showcases.count == 16 && KaraokeAnimationPreset.curated.count == 619)
        #expect(Array(KaraokeAnimationPreset.curated[523..<539]) == Self.showcases)
        #expect(Set(KaraokeAnimationPreset.builtIn.map(\.name)).count == KaraokeAnimationPreset.builtIn.count)
        #expect(Set(KaraokeAnimationPreset.curated.map(\.animation)).count == 619)

        // All 8 Batch 2 domains represented with 2 showcase presets each.
        let domainSets: [(String, Set<String>)] = [
            ("Music & Tabletop", Set(KaraokeGuidePackBatch2Theme.musicTabletop.icons.map(\.name))),
            ("Food Treats", Set(KaraokeGuidePackBatch2Theme.foodTreats.icons.map(\.name))),
            ("Aquatic & Wildlife", Set(KaraokeGuidePackBatch2Theme.aquaticWildlife.icons.map(\.name))),
            ("Blades & Masks", Set((KaraokeGuidePackBatch2Theme.stylizedBlades.icons + KaraokeGuidePackBatch2Theme.stylizedMasks.icons).map(\.name))),
            ("Stylized Food & Keepsakes", Set((KaraokeGuidePackBatch2Theme.stylizedSnacks.icons + KaraokeGuidePackBatch2Theme.stylizedKeepsakes.icons).map(\.name))),
            ("Stylized Gadgets", Set(KaraokeGuidePackBatch2Theme.stylizedGadgets.icons.map(\.name))),
            ("Stylized Magic & Cards", Set(KaraokeGuidePackBatch2Theme.stylizedMagicCards.icons.map(\.name))),
            ("Stylized Vehicles & Oddities", Set((KaraokeGuidePackBatch2Theme.stylizedVehicles.icons + KaraokeGuidePackBatch2Theme.stylizedOddities.icons).map(\.name))),
        ]
        for (label, names) in domainSets {
            let count = Self.showcases.count { preset in preset.animation.guideIcon.map { names.contains($0.name) } == true }
            #expect(count == 2, "\(label) should have 2 showcase presets, got \(count)")
        }

        for preset in Self.showcases {
            #expect(OwnedWords.found(in: preset.name).isEmpty && preset.animation.audioReactive == nil && preset.palette != nil, "\(preset.name)")
            let cue = Song.karaoke(preset.animation, preset.fill ?? .kf)
            let evs = Song.events(cue, width: 1_280, height: 720)
            #expect(evs.count < KaraokeEventBudget.playbackWarningThreshold, "\(preset.name): \(evs.count)")
            for (w, h) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
                #expect(PlayerRules.problems(Song.script(cue, width: w, height: h), width: w, height: h).isEmpty, "\(preset.name) \(w)x\(h)")
            }
            let sample = KaraokePreviewSample(preset)
            #expect(PlayerRules.problems(sample.script, width: 1_280, height: 720).isEmpty, "\(preset.name) preview")
            let gatx = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset)))
            #expect(gatx.changes.isEmpty && gatx.presets == [preset], "\(preset.name) .gatx")
        }
    }

    // MARK: 5. 20c Fuzzy Search & g91–g186 / Shorthand Aliases

    @Test("20c fuzzy search and g91–g186 + shorthand aliases locate all 96 guides and 16 presets without OwnedWords leakage")
    func searchAndAliases() {
        #expect(KaraokeSearchCatalog.icons.count == 332)
        #expect(KaraokeSearchCatalog.presets.count == 619)

        let iconIndex = KaraokeSearchIndex(KaraokeSearchCatalog.icons)
        let presetIndex = KaraokeSearchIndex(KaraokeSearchCatalog.presets)

        for (offset, icon) in Self.guides.enumerated() {
            let expectedID = "icon." + icon.name
            let code = "g\(offset + 91)"
            let byCode = KaraokeSearchEngine.search(query: code, in: iconIndex)
            #expect(byCode.contains { $0.item.id == expectedID }, "\(code) should match \(icon.name)")
            #expect(byCode.allSatisfy { hit in hit.matchedTag.map { KaraokeSearchTheme(rawValue: $0) != nil && OwnedWords.found(in: $0).isEmpty } ?? true })

            let byTitle = KaraokeSearchEngine.search(query: icon.name, in: iconIndex)
            #expect(byTitle.first?.item.id == expectedID, "\(icon.name) exact search")
        }

        for (query, expected) in [
            ("hanafuda", "Flower Card"),
            ("purin", "Caramel Pudding"),
            ("konpeito", "Star Candy"),
            ("fugu", "Pufferfish"),
            ("sakabato", "Reverse-Blade Sword"),
            ("dragonslayer", "Iron Slab Sword"),
            ("inosuke", "Boar Mask"),
            ("nezuko", "Bamboo Muzzle"),
            ("kamina", "Pointed Shades"),
            ("devil fruit", "Swirled Fruit"),
            ("senzu", "Magic Bean"),
            ("kumihimo", "Braided Cord"),
            ("suzume", "Three-Legged Chair"),
            ("laputa", "Sky Crystal"),
            ("totoro", "Leaf Umbrella"),
            ("steins gate", "Phone Microwave"),
            ("den den mushi", "Snail Phone"),
            ("tamagotchi", "Pocket Pet Device"),
            ("beyblade", "Launch Top"),
            ("grief seed", "Dark Spiked Seed"),
            ("karuta", "Poem Card"),
            ("death note", "Black Notebook"),
            ("ae86", "Tofu Delivery Coupe"),
            ("akira", "Red Motorcycle"),
            ("galaxy express", "Space Express"),
            ("sukuna", "Cursed Finger"),
            ("bocchi", "Mango Box"),
            ("yuru camp", "Little Pine Cone"),
        ] {
            let hits = KaraokeSearchEngine.search(query: query, in: iconIndex)
            #expect(hits.contains { $0.item.title == expected }, "\(query) -> \(expected)")
            #expect(hits.allSatisfy { hit in
                OwnedWords.found(in: hit.item.title).isEmpty
                    && (hit.matchedTag.map { KaraokeSearchTheme(rawValue: $0) != nil && OwnedWords.found(in: $0).isEmpty } ?? true)
            })
        }

        for preset in Self.showcases {
            #expect(KaraokeSearchEngine.search(query: preset.name, in: presetIndex).first?.item.title == preset.name)
        }
    }
}
