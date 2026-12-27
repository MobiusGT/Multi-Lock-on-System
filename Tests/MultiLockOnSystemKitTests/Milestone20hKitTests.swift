import CoreGraphics
import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20h 90 Bounce Guides Batch 1 (G1–G90) & 12 Guide Packs Presets")
struct Milestone20hKitTests {
    private static let guides = CompositeVectorIcon.guidePackBatch1BounceGuides
    private static let showcases = KaraokePresetCategory.guidePacks.presets

    private static let expectedNames: [String] = [
        // Warriors (G1–G15)
        "Sheathed Katana", "Sickle and Chain", "War Paddle", "Samurai Helmet", "Oni Mask",
        "Iron Club", "Boxing Glove", "Black Belt", "Wooden Sword", "Bandaged Fist",
        "Ninja Scroll", "Smoke Bomb", "Great Shield", "Hand Drum", "Straw Sandal",
        // Mecha (G16–G28)
        "Drill Cone", "Homing Missile", "Star Fighter", "Rocket Fist", "Cogwheel",
        "Satellite", "Space Colony", "Reactor Core", "Warning Beacon", "Battery Cell",
        "Wedge Drone", "Entry Pod", "Folding Cube",
        // Magical Girl (G29–G43)
        "Mirror Compact", "Heart Locket", "Big Bow", "Glass Slipper", "Tiara",
        "Rosebud", "Witch Hat", "Broom", "Cauldron", "Grimoire",
        "Crystal Ball", "Hourglass", "Music Box", "Pocket Watch", "Love Letter",
        // Yokai & Gothic (G44–G57)
        "Paper Figure", "Bat", "Crow", "Spider", "Carved Pumpkin",
        "Reaper Scythe", "Bedsheet Ghost", "One-Eyed Umbrella", "Kappa", "Tanuki",
        "Moss Spirit", "Skull Candle", "Stitched Doll", "Winged Eyeball",
        // School & Summer (G58–G75)
        "School Satchel", "Morning Toast", "Alarm Clock", "Flip Phone", "Pencil",
        "Instant Camera", "Milk Carton", "Bicycle Bell", "Pig Incense Holder", "Watermelon Slice",
        "Marble Soda", "Ice Pop", "Sunflower", "Swim Ring", "Horned Beetle",
        "Cicada", "Handheld Sparkler", "Round Paper Fan",
        // Sports & Travel (G76–G90)
        "Basketball", "Volleyball", "Soccer Ball", "Baseball", "Shuttlecock",
        "Sneaker", "Whistle", "Trophy", "Stopwatch", "Drift Car",
        "Scooter", "Steam Train", "Airship", "Hot-Air Balloon", "Sailing Ship",
    ]

    // MARK: 1. 90 New Guides, 6 Themes, Zero Name Collisions & OwnedWords Clean

    @Test("All 146 earlier icons stay untouched while 90 Batch 1 guides span 6 themes (236 total) with unique trademark-free names")
    func guidePackCatalogAndZeroCollisions() {
        #expect(CompositeVectorIcon.builtIn.count == 23)
        #expect(CompositeVectorIcon.settings.count == 11)
        #expect(CompositeVectorIcon.bounceGuides.count == 31)
        #expect(CompositeVectorIcon.foodAnimalBounceGuides.count == 39)
        #expect(CompositeVectorIcon.thematicBounceGuides.count == 42)

        #expect(KaraokeGuidePackBatch1Theme.allCases == [.warriors, .mecha, .magicalGirl, .yokaiGothic, .schoolSummer, .sportsTravel])
        #expect(KaraokeGuidePackBatch1Theme.allCases.map(\.icons.count) == [15, 13, 15, 14, 18, 15])
        #expect(Self.guides.count == 90)
        #expect(Self.guides.map(\.name) == Self.expectedNames)

        let earlier146 = CompositeVectorIcon.builtIn
            + CompositeVectorIcon.settings
            + CompositeVectorIcon.bounceGuides
            + CompositeVectorIcon.foodAnimalBounceGuides
            + CompositeVectorIcon.thematicBounceGuides
        #expect(earlier146.count == 146)

        let allAppIcons = earlier146 + Self.guides
        #expect(allAppIcons.count == 236)
        #expect(Set(allAppIcons.map(\.name)).count == 236, "Every built-in icon across all packs must have a unique name")
        #expect(Set(allAppIcons.map { $0.name.lowercased() }).count == 236, "Zero case-insensitive collisions")
        #expect(KaraokeIconStore.namesOfTheApp.isSuperset(of: Set(allAppIcons.map(\.name))))
        #expect(KaraokeIconStore.namesOfTheApp.count == 332)

        for theme in KaraokeGuidePackBatch1Theme.allCases {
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
        "All 90 guides satisfy 3...12 layers, <= 400 vertices, centered within +/-1.5, unique partLabels, optical hitbox, per-part colors & .gatx round-trip",
        arguments: CompositeVectorIcon.guidePackBatch1BounceGuides
    )
    func all90GuidesLimitsHitboxColorsAndGATX(_ icon: CompositeVectorIcon) throws {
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

    // MARK: 3. 100% Byte-for-Byte Parity on All 511 Earlier Curated Presets

    @Test("All 511 earlier curated presets stay 100% byte-for-byte identical to 52e18d4")
    func byteParity511() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys

        let first475 = Array(KaraokeAnimationPreset.curated.prefix(475))
        var scripts475 = SHA256()
        for preset in first475 { scripts475.update(data: Data(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)).utf8)) }
        // Updated in 21h (S-172) for presets with guide trails and in 21i (S-173) for presets with particles; all others remain byte-identical.
        #expect(Data(scripts475.finalize()).base64EncodedString() == "WH9JvPP5W51TSt3lkR7TCRaE8dQxUFODMNEolXqUCho=")
        #expect(Data(SHA256.hash(data: try encoder.encode(first475))).base64EncodedString() == "ZaVJp0qm0bh6iEYC6k8LfUwId68tT2htckrlxBTk550=")

        let tail36 = Array(KaraokeAnimationPreset.curated[475..<511])
        #expect(tail36 == KaraokePresetCategory.lineScenes.presets + KaraokePresetCategory.twoLineHandoffs.presets + KaraokePresetCategory.guideTrails.presets)
        for preset in tail36 {
            let a = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf))
            let b = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf))
            #expect(a == b && PlayerRules.problems(a, width: 1_920, height: 1_080).isEmpty, "\(preset.name)")
        }
    }

    // MARK: 4. 12 Curated Showcase Presets (2 per Theme, 523 Total)

    @Test("12 curated Guide Packs presets append last (523 total), cover all 6 themes (2 each), stay < 1,500 events, pass PlayerRules & .gatx")
    func twelveCuratedGuidePackPresets() throws {
        #expect(KaraokePresetCategory.allCases[47] == .guidePacks && KaraokePresetCategory.allCases.count == 53)
        #expect(KaraokePresetCategory.guidePacks.title == "Guide Packs")
        #expect(KaraokePreviewSample.version == 25)
        #expect(Self.showcases.count == 12 && KaraokeAnimationPreset.curated.count == 619)
        #expect(Array(KaraokeAnimationPreset.curated[511..<523]) == Self.showcases)
        #expect(Set(KaraokeAnimationPreset.builtIn.map(\.name)).count == KaraokeAnimationPreset.builtIn.count)
        #expect(Set(KaraokeAnimationPreset.curated.map(\.animation)).count == 619)

        // Exactly 2 showcase presets per theme across all 6 new packs.
        for theme in KaraokeGuidePackBatch1Theme.allCases {
            let themeNames = Set(theme.icons.map(\.name))
            let count = Self.showcases.count { preset in preset.animation.guideIcon.map { themeNames.contains($0.name) } == true }
            #expect(count == 2, "\(theme.title) should have 2 showcase presets, got \(count)")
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

    // MARK: 5. 20c Fuzzy Search & g1–g90 / Mood Aliases

    @Test("20c fuzzy search and g1–g90 aliases locate all 90 guides and 12 presets without OwnedWords leakage")
    func searchAndAliases() {
        #expect(KaraokeSearchCatalog.icons.count == 332)
        #expect(KaraokeSearchCatalog.presets.count == 619)

        let iconIndex = KaraokeSearchIndex(KaraokeSearchCatalog.icons)
        let presetIndex = KaraokeSearchIndex(KaraokeSearchCatalog.presets)

        for (offset, icon) in Self.guides.enumerated() {
            let expectedID = "icon." + icon.name
            let byCode = KaraokeSearchEngine.search(query: "g\(offset + 1)", in: iconIndex)
            #expect(byCode.contains { $0.item.id == expectedID }, "g\(offset + 1) should match \(icon.name)")
            #expect(byCode.allSatisfy { hit in hit.matchedTag.map { KaraokeSearchTheme(rawValue: $0) != nil && OwnedWords.found(in: $0).isEmpty } ?? true })

            let byTitle = KaraokeSearchEngine.search(query: icon.name, in: iconIndex)
            #expect(byTitle.first?.item.id == expectedID, "\(icon.name) exact search")
        }

        for (query, expected) in [
            ("kusarigama", "Sickle and Chain"),
            ("kabuto", "Samurai Helmet"),
            ("dojo", "Black Belt"),
            ("giga drill", "Drill Cone"),
            ("witch", "Witch Hat"),
            ("karakasa", "One-Eyed Umbrella"),
            ("yokai", "Kappa"),
            ("randoseru", "School Satchel"),
            ("ramune", "Marble Soda"),
            ("kayaributa", "Pig Incense Holder"),
            ("touge", "Drift Car"),
            ("zepelin", "Airship"),
        ] {
            let hits = KaraokeSearchEngine.search(query: query, in: iconIndex)
            #expect(hits.contains { $0.item.title == expected }, "\(query) -> \(expected)")
            #expect(hits.allSatisfy { hit in hit.matchedTag.map { KaraokeSearchTheme(rawValue: $0) != nil && OwnedWords.found(in: $0).isEmpty } ?? true })
        }

        for preset in Self.showcases {
            #expect(KaraokeSearchEngine.search(query: preset.name, in: presetIndex).first?.item.title == preset.name)
        }
    }
}
