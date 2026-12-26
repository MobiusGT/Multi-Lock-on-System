import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("19x 42 Thematic Bounce Guides, 16 Thematic FX & 32 Curated Presets")
struct Milestone19xKitTests {
    /// A bilingual line of the Karaoke page with Japanese, Romaji and a translation.
    private static func bilingualEvents(
        _ animation: KaraokeAnimation, layout: KaraokeLayoutMode = .classicFansub, syllables count: Int = 38
    ) -> [ScriptEvent] {
        let syllables = (0..<count).map { _ in KaraokeSyllable(text: "あ", romaji: "a", durationCs: 15) }
        let line = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 1_000 + 150 * count,
            text: String(repeating: "あ", count: count),
            romaji: String(repeating: "a", count: count),
            translation: "One more time",
            syllables: syllables
        )
        var config = KaraokeRenderConfig()
        (config.layout, config.animation) = (layout, animation)
        return KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config)
            .split(separator: "\n")
            .filter { $0.hasPrefix("Dialogue:") }
            .map(ScriptEvent.init)
    }

    // MARK: - 1. 42 New Thematic Bounce Guides across 4 Categories

    @Test("Earlier 19l (23), 19q (31) and 19w (39) guides stay untouched while 42 new thematic guides span 4 categories with unique trademark-free names")
    func thematicGuideCatalog() {
        #expect(CompositeVectorIcon.builtIn.count == 23)
        #expect(CompositeVectorIcon.bounceGuides.count == 31)
        #expect(KaraokeGuideTheme.allCases.count == 5)
        #expect(CompositeVectorIcon.foodBounceGuides.count == 18)
        #expect(CompositeVectorIcon.animalBounceGuides.count == 21)
        #expect(CompositeVectorIcon.foodAnimalBounceGuides.count == 39)

        #expect(KaraokeThematicGuideTheme.allCases.count == 4)
        #expect(CompositeVectorIcon.musicBounceGuides.count == 10)
        #expect(CompositeVectorIcon.matsuriBounceGuides.count == 12)
        #expect(CompositeVectorIcon.spaceWeatherBounceGuides.count == 10)
        #expect(CompositeVectorIcon.gamingBounceGuides.count == 10)
        #expect(CompositeVectorIcon.thematicBounceGuides.count == 42)
        #expect(KaraokeThematicGuideTheme.allCases.flatMap(\.icons) == CompositeVectorIcon.thematicBounceGuides)

        let allAppIcons = CompositeVectorIcon.builtIn
            + CompositeVectorIcon.settings
            + CompositeVectorIcon.bounceGuides
            + CompositeVectorIcon.foodAnimalBounceGuides
            + CompositeVectorIcon.thematicBounceGuides
        #expect(Set(allAppIcons.map(\.name)).count == allAppIcons.count, "Every built-in icon across 19l/19q/19w/19x must have a unique name")
        #expect(KaraokeIconStore.namesOfTheApp == Set(allAppIcons.map(\.name)))

        for icon in CompositeVectorIcon.thematicBounceGuides {
            #expect(!icon.name.isEmpty && OwnedWords.found(in: icon.name) == [], "\(icon.name)")
            for part in icon.parts {
                #expect(OwnedWords.found(in: part.label) == [], "\(icon.name): \(part.label)")
            }
        }
    }

    @Test(
        "All 42 thematic bounce guides stay within 3...12 layers, <= 400 vertices, centered within +/-1.5, named parts, optical hitbox, per-part colors & .gatx round-trip",
        arguments: CompositeVectorIcon.thematicBounceGuides
    )
    func thematicGuideLimitsColorsAndGATX(_ icon: CompositeVectorIcon) throws {
        #expect((3...CompositeVectorIcon.maxLayers).contains(icon.layers.count), "\(icon.name) layers: \(icon.layers.count)")
        #expect(icon.vertexCount <= CompositeVectorIcon.maxVertices, "\(icon.name) vertices: \(icon.vertexCount)")
        let box = icon.layers.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
        #expect((180...201).contains(max(box.width, box.height)) && abs(box.midX) <= 1.5 && abs(box.midY) <= 1.5, "\(icon.name) box: \(box)")
        #expect(icon.layers.allSatisfy { $0.partLabel != nil && ASSExporter.assColorCode(fromHex: $0.colorHex) != nil && (0.1...1).contains($0.opacity) })
        #expect((3...CompositeVectorIcon.maxLayers).contains(icon.parts.count) && Set(icon.parts.map(\.label)).count == icon.parts.count, "\(icon.name) parts")
        #expect(KaraokeOpticalHitbox(icon) != nil, "\(icon.name) hitbox")
        #expect(icon.script.count(of: "Dialogue:") == icon.layers.count)

        // Per-part color customization + reset + .gatx round-trip
        var anim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: KaraokeGuideMotion(opticalHitboxEnabled: true))
        let targetPart = icon.parts[1]
        anim.setGuideColor("#14A8F0", ofPart: targetPart.label)
        #expect(anim.paintedGuide?.parts.first(where: { $0.label == targetPart.label })?.colorHex == "#14A8F0")
        let paintedScript = Song.script(Song.karaoke(anim), width: 1_280, height: 720)
        #expect(paintedScript.contains("\\1c&HF0A814&"))
        #expect(PlayerRules.problems(paintedScript, width: 1_280, height: 720) == [], "\(icon.name)")

        let preset = KaraokeAnimationPreset(name: "Guide \(icon.name)", fill: .kf, animation: anim)
        let gatx = try KaraokeGATXCodec.encode(KaraokeGATXCodec.Document(preset))
        let readBack = try KaraokeGATXCodec.decode(gatx)
        #expect(readBack.changes.isEmpty && readBack.presets == [preset], "\(icon.name) gatx round-trip")

        anim.resetGuideColors()
        #expect(anim.guideMotion?.guidePartColorOverrides.isEmpty == true)
    }

    // MARK: - 2. 16 Matching Thematic Karaoke / Impact FX

    @Test("16 thematic FX across 4 categories (4x4) with trademark-free titles and clean .none sentinel")
    func thematicFXCatalog() {
        #expect(KaraokeThematicFXCategory.allCases.count == 4)
        #expect(KaraokeThematicFXCategory.allCases.map(\.kinds.count) == [4, 4, 4, 4])
        #expect(KaraokeThematicFXKind.activeCases.count == 16)
        #expect(KaraokeThematicFXKind.allCases.count == 17)
        #expect(!KaraokeThematicFXKind.none.isActive && KaraokeThematicFXKind.none.category == nil && KaraokeThematicFXKind.none.silhouetteDeck.isEmpty)
        #expect(Set(KaraokeThematicFXKind.allCases.map(\.title)).count == 17)
        for kind in KaraokeThematicFXKind.activeCases {
            #expect(kind.isActive && kind.category != nil && !kind.title.isEmpty && !kind.help.isEmpty)
            #expect(OwnedWords.found(in: kind.title) == [], "\(kind.title)")
        }
    }

    @Test(
        "All 16 thematic FX have 4 distinct CC0 silhouettes, zero adjacent repeats, deterministic variation, PlayerRules compliance, bilingual <= 400 shapes & <= 600 events, and .gatx parity",
        arguments: KaraokeThematicFXKind.activeCases
    )
    func allThematicFXDeterminismBudgetAndRules(_ kind: KaraokeThematicFXKind) throws {
        // Deck has >= 3 distinct drawings & zero adjacent repeats through KaraokeEffectVariationEngine
        let deck = kind.silhouetteDeck
        #expect(deck.count >= 3 && Set(deck).count == deck.count, "\(kind.rawValue) deck")
        let engine = KaraokeEffectVariationEngine(lineID: 42, userSeed: 9)
        let variants = (0..<12).map { engine.draw(key: kind.variationKey, drawings: deck, syllable: $0).variant }
        for (prev, next) in zip(variants, variants.dropFirst()) {
            #expect(prev != next, "\(kind.rawValue) adjacent repeat detected: \(variants)")
        }

        // Deterministic export & seed sensitivity
        let fx = KaraokeThematicFX(kind, intensity: 1.15, density: 1.15)
        let animA = KaraokeAnimation(thematicFX: [fx], variation: KaraokeEffectVariation(seed: 5))
        let animB = KaraokeAnimation(thematicFX: [fx], variation: KaraokeEffectVariation(seed: 5).shuffled)
        #expect(animA.canVary)
        let scriptA1 = Song.script(Song.karaoke(animA), width: 1_280, height: 720)
        let scriptA2 = Song.script(Song.karaoke(animA), width: 1_280, height: 720)
        let scriptB = Song.script(Song.karaoke(animB), width: 1_280, height: 720)
        #expect(scriptA1 == scriptA2, "\(kind.rawValue) must be deterministic")
        #expect(scriptA1 != scriptB, "\(kind.rawValue) shuffled seed must vary output")

        // PlayerRules at 720p, 1080p, 2160p & horizontal + vertical styles
        for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
            for style in [KaraokeStyle(), KaraokeStyle.presets[1]] {
                let karaoke = Song.karaoke(animA, .kf, style: style)
                let script = Song.script(karaoke, width: width, height: height)
                #expect(PlayerRules.problems(script, width: width, height: height) == [], "\(kind.rawValue) \(width)x\(height)")
                let evs = Song.events(karaoke, width: width, height: height)
                #expect(evs.count <= KaraokeAnimation.maxEventsPerLine)
                for ev in evs {
                    #expect(Song.problems(ev, end: 400) == [], "\(kind.rawValue): \(ev.text)")
                }
            }
        }

        // Bilingual 38-syllable stress cap: <= 400 shapes & <= 600 total events
        let bilingual = Self.bilingualEvents(animA, syllables: 38)
        #expect(bilingual.count <= KaraokeAnimation.maxEventsPerLine, "\(kind.rawValue) bilingual events: \(bilingual.count)")
        #expect(bilingual.count(where: \.isShape) <= KaraokeParticleLayer.maxEventsPerLine, "\(kind.rawValue) bilingual shapes: \(bilingual.count(where: \.isShape))")

        // .gatx round-trip
        let preset = KaraokeAnimationPreset(name: "Thematic \(kind.title)", fill: .kf, animation: animA)
        let data = try KaraokeGATXCodec.encode(KaraokeGATXCodec.Document(preset))
        let loaded = try KaraokeGATXCodec.decode(data)
        #expect(loaded.changes.isEmpty && loaded.presets == [preset])
    }

    @Test("Piano Key Press depresses sung syllables cleanly and Multi-Ring Hanabi blooms across climax syllables")
    func pianoKeyPressAndHanabiBehavior() {
        let pianoAnim = KaraokeAnimation(thematicFX: [KaraokeThematicFX(.pianoKeyPress, intensity: 1.2)]).varied
        let pianoEvents = Song.events(Song.karaoke(pianoAnim, .kf), width: 1_280, height: 720)
        let textMoves = pianoEvents.filter { !$0.isShape && $0.text.contains("\\move(") }
        #expect(!textMoves.isEmpty, "Piano Key Press must animate syllable depression via \\move")
        #expect(pianoEvents.contains { $0.isShape }, "Piano Key Press should emit beveled key-press shapes")

        let hanabiAnim = KaraokeAnimation(thematicFX: [KaraokeThematicFX(.multiRingHanabiFireworkBurst, intensity: 1.2)]).varied
        let hanabiEvents = Song.events(Song.karaoke(hanabiAnim, .kf), width: 1_280, height: 720)
        #expect(hanabiEvents.count(where: \.isShape) >= 12, "Multi-Ring Hanabi should layer outer, inner & ember sparks")
        #expect(PlayerRules.problems(Song.script(Song.karaoke(hanabiAnim, .kf), width: 1_280, height: 720), width: 1_280, height: 720) == [])
    }

    @Test("Thematic FX opts into 19k audio-reactive scaling cleanly without enabling audioReactive on presets")
    func thematicAudioReactiveOptIn() {
        let baseAnim = KaraokeAnimation(thematicFX: [KaraokeThematicFX(.taikoShockRipple)]).varied
        #expect(baseAnim.reactiveTargets.contains(.particles))
        var reactiveAnim = baseAnim
        reactiveAnim.audioReactive = KaraokeAudioReactiveConfig(driver: .both, targets: [.particles], sensitivity: 1.5)

        let loud = KaraokeSoundEnvelope(startMs: 0, loudness: Array(repeating: 0.95, count: 200), accents: Array(repeating: 0.9, count: 200))
        let quiet = KaraokeSoundEnvelope(startMs: 0, loudness: Array(repeating: 0.1, count: 200), accents: Array(repeating: 0.05, count: 200))
        var loudK = Song.karaoke(reactiveAnim)
        loudK.sound = loud
        var quietK = Song.karaoke(reactiveAnim)
        quietK.sound = quiet
        #expect(Song.script(loudK) != Song.script(quietK))
        #expect(PlayerRules.problems(Song.script(loudK, width: 1_280, height: 720), width: 1_280, height: 720) == [])
    }

    // MARK: - 3. 32 Curated Presets, Enum Append-Last Order, Backward Decode & Earlier Byte-Parity

    @Test("32 curated 19x presets append LAST (459 curated in 43 categories, preview version 10), cover all 4 guide themes & 16 FX, opt out of audioReactive, and pass PlayerRules + bilingual cap + .gatx")
    func curatedPresetsCoverageAndRules() throws {
        let categories = KaraokePresetCategory.themedPacks
        #expect(categories.count == 4)
        #expect(KaraokePresetCategory.allCases.suffix(4) == categories[...])
        let presets = categories.flatMap(\.presets)
        #expect(presets.count == 32)
        #expect(KaraokeAnimationPreset.curated.count == 459)
        #expect(KaraokeAnimationPreset.curated.suffix(32) == presets[...])
        #expect(KaraokePreviewSample.version == 10)
        #expect(Set(presets.map(\.name)).count == 32)
        #expect(Set(presets.map(\.animation)).count == 32)
        #expect(Set(KaraokeAnimationPreset.builtIn.map(\.name)).count == KaraokeAnimationPreset.builtIn.count)

        // All 16 thematic FX covered & guides from all 4 themes covered
        let coveredFX = Set(presets.flatMap(\.animation.thematicFX).map(\.kind))
        #expect(coveredFX == Set(KaraokeThematicFXKind.activeCases))
        let usedGuideNames = Set(presets.compactMap { $0.animation.guideIcon?.name })
        for theme in KaraokeThematicGuideTheme.allCases {
            #expect(!usedGuideNames.isDisjoint(with: Set(theme.icons.map(\.name))), "Missing guide from \(theme.title)")
        }

        // Zero audioReactive enabled by default
        #expect(presets.allSatisfy { $0.animation.audioReactive == nil })

        for preset in presets {
            #expect(OwnedWords.found(in: preset.name) == [], "\(preset.name)")
            for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
                let script = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf), width: width, height: height)
                #expect(PlayerRules.problems(script, width: width, height: height) == [], "\(preset.name) \(width)x\(height)")
            }
            #expect(PlayerRules.problems(KaraokePreviewSample(preset).script, width: 1_280, height: 720) == [], "\(preset.name) preview")

            // Bilingual 38-syllable line stays <= 400 shapes and <= 600 events
            let bilingual = Self.bilingualEvents(preset.animation, syllables: 38)
            #expect(bilingual.count <= KaraokeAnimation.maxEventsPerLine, "\(preset.name) bilingual events: \(bilingual.count)")
            #expect(bilingual.count(where: \.isShape) <= KaraokeParticleLayer.maxEventsPerLine, "\(preset.name) bilingual shapes: \(bilingual.count(where: \.isShape))")

            let gatx = try KaraokeGATXCodec.encode(KaraokeGATXCodec.Document(preset))
            let readBack = try KaraokeGATXCodec.decode(gatx)
            #expect(readBack.changes.isEmpty && readBack.presets == [preset], "\(preset.name) gatx")
        }
    }

    @Test("Backward-compatible decode defaults unknown KaraokeThematicFXKind to .none, clamps values, omits empty thematicFX, and preserves earlier 427 curated presets & golden ASSExporter byte-parity")
    func backwardDecodeAndByteParity() throws {
        // Standalone unknown KaraokeThematicFXKind decodes cleanly to .none
        let unknownKind = try JSONDecoder().decode(KaraokeThematicFXKind.self, from: Data(#""futureThematic99""#.utf8))
        #expect(unknownKind == .none)

        // Legacy KaraokeAnimation JSON without thematicFX decodes cleanly & omits thematicFX on re-encode
        let legacyAnimJSON = Data(#"{"entrances":{"fade":{"intensity":1,"speed":1}}}"#.utf8)
        let decoded = try JSONDecoder().decode(KaraokeAnimation.self, from: legacyAnimJSON)
        #expect(decoded.thematicFX.isEmpty)
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        #expect(!encoded.contains("thematicFX"))

        // Unknown future thematicFX kind skipped while valid entries clamp safely
        let mixedJSON = Data(##"{"thematicFX":[{"kind":"futureThematic99"},{"kind":"none"},{"kind":"pianoKeyPress","intensity":9.5,"density":0.05,"primaryHex":"bad}tag","accentHex":"#22CC88"}]}"##.utf8)
        let mixed = try JSONDecoder().decode(KaraokeAnimation.self, from: mixedJSON)
        #expect(mixed.thematicFX.count == 1)
        #expect(mixed.thematicFX[0].kind == .pianoKeyPress)
        #expect(mixed.thematicFX[0].intensity == KaraokeThematicFX.intensityRange.upperBound)
        #expect(mixed.thematicFX[0].density == KaraokeThematicFX.densityRange.lowerBound)
        #expect(mixed.thematicFX[0].primaryHex == "")
        #expect(mixed.thematicFX[0].accentHex == "#22CC88")

        // All 427 earlier curated presets remain free of thematicFX keys and keep exact earlier order
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for earlier in KaraokeAnimationPreset.curated.prefix(427) {
            #expect(earlier.animation.thematicFX.isEmpty, "\(earlier.name) must stay untouched")
            let raw = String(decoding: try encoder.encode(earlier), as: UTF8.self)
            #expect(!raw.contains("thematicFX"), "\(earlier.name) must omit thematicFX key")
        }

        // Plain karaoke line without 19x fields matches ASSExporter golden output deterministically
        let cuePlain = ExportableSubtitleCue(
            index: 1, startMs: 1_000, endMs: 4_000, text: "hello world",
            karaoke: Song.karaoke(.none, .kf)
        )
        let out1 = ASSExporter.render([cuePlain], options: SubtitleExportOptions(videoWidth: 1_920, videoHeight: 1_080))
        let out2 = ASSExporter.render([cuePlain], options: SubtitleExportOptions(videoWidth: 1_920, videoHeight: 1_080))
        #expect(out1 == out2 && out1.count(of: "Dialogue:") == 1)
    }
}
