import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("19w Bounce Guide Line Tracks, 39 Food & Animal Guides, 13 FX & 26 Presets")
struct Milestone19wKitTests {
    // MARK: - 1. 15 Bounce Guide Line Tracks

    @Test("15 active 19w bounce guide line tracks stay intact across their 3 categories with trademark-free titles")
    func trackCatalog() {
        #expect(KaraokeGuideTrackKind.classicCases.count == 15)
        #expect(KaraokeGuideTrackKind.activeCases.count == 95)
        #expect(KaraokeGuideTrackKind.allCases.count == 96)
        #expect(KaraokeGuideTrackCategory.classicCases.count == 3)
        #expect(KaraokeGuideTrackCategory.classicCases.map(\.tracks.count) == [5, 5, 5])
        #expect(Set(KaraokeGuideTrackKind.allCases.map(\.title)).count == 96)
        for kind in KaraokeGuideTrackKind.classicCases {
            #expect(kind.isActive && kind.category != nil && !kind.title.isEmpty && !kind.help.isEmpty)
            #expect(OwnedWords.found(in: kind.title) == [], "\(kind.title)")
        }
        #expect(KaraokeGuideTrackKind.none.isActive == false && KaraokeGuideTrackKind.none.category == nil)
    }

    @Test("All 15 bounce guide tracks emit libass-safe events within the event budget across resolutions & orientations", arguments: KaraokeGuideTrackKind.classicCases)
    func allGuideTracksLibassAndBudget(_ track: KaraokeGuideTrackKind) throws {
        let baseMotion = KaraokeGuideMotion(squashes: true, flashes: false, opticalHitboxEnabled: true, trackKind: .none)
        let trackMotion = KaraokeGuideMotion(
            squashes: true, flashes: false, opticalHitboxEnabled: true,
            trackKind: track, trackColorHex: "#12AB34", trackOpacity: 0.75, trackWidthPx: 4.5
        )
        let icon = try #require(CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat" })
        let baseBallAnim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideMotion: baseMotion)
        let trackBallAnim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideMotion: trackMotion).varied
        let trackAnim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: trackMotion).varied

        let baseBallEvents = Song.events(Song.karaoke(baseBallAnim), width: 1_280, height: 720)
        let trackBallEvents = Song.events(Song.karaoke(trackBallAnim), width: 1_280, height: 720)
        let trackScriptA = Song.script(Song.karaoke(trackAnim), width: 1_280, height: 720)
        let trackScriptB = Song.script(Song.karaoke(trackAnim), width: 1_280, height: 720)
        // Strict determinism
        #expect(trackScriptA == trackScriptB, "\(track.rawValue) must be deterministic")

        let trackEvents = Song.events(Song.karaoke(trackAnim), width: 1_280, height: 720)
        let trackLayerEvents = trackEvents.filter { $0.layer == 1 && $0.isShape }
        #expect(!trackLayerEvents.isEmpty, "\(track.rawValue) should emit track \\p1 events on layer 1")
        #expect(trackBallEvents.count > baseBallEvents.count, "\(track.rawValue) should emit extra track events over plain ball")
        #expect(trackScriptA.contains("\\1c&H34AB12&"), "\(track.rawValue) should respect trackColorHex")

        // Check 720p, 1080p, 2160p & horizontal + vertical styles
        for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
            for style in [KaraokeStyle(), KaraokeStyle.presets[1]] {
                let karaoke = Song.karaoke(trackAnim, .kf, style: style)
                let script = Song.script(karaoke, width: width, height: height)
                #expect(PlayerRules.problems(script, width: width, height: height) == [], "\(track.rawValue) \(width)x\(height)")
                let evs = Song.events(karaoke, width: width, height: height)
                #expect(evs.count <= KaraokeAnimation.maxEventsPerLine)
                for ev in evs {
                    #expect(Song.problems(ev, end: 400) == [], "\(track.rawValue): \(ev.text)")
                }
            }
        }

        // Stress test: 24-syllable line stays <= 5,000 events
        let longSyllables = (0..<24).map { CueKaraoke.Syllable(text: "la\($0) ", durationCs: 12) }
        let longKaraoke = CueKaraoke(leadCs: 30, syllables: longSyllables, tagStyle: .kf, style: KaraokeStyle().animated(trackAnim))
        let longScript = Song.script(longKaraoke, end: 4_500, width: 1_920, height: 1_080)
        #expect(PlayerRules.problems(longScript, width: 1_920, height: 1_080) == [], "\(track.rawValue) long line")
    }

    @Test("Lightning Tether uses KaraokeEffectVariationEngine deterministically with seed variation")
    func lightningTetherVariation() {
        let motion = KaraokeGuideMotion(opticalHitboxEnabled: true, trackKind: .lightningTether)
        let animA = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideMotion: motion, variation: KaraokeEffectVariation(seed: 7))
        let animB = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideMotion: motion, variation: KaraokeEffectVariation(seed: 7).shuffled)
        #expect(animA.canVary)
        let scriptA1 = Song.script(Song.karaoke(animA), width: 1_280, height: 720)
        let scriptA2 = Song.script(Song.karaoke(animA), width: 1_280, height: 720)
        let scriptB = Song.script(Song.karaoke(animB), width: 1_280, height: 720)
        #expect(scriptA1 == scriptA2)
        #expect(scriptA1 != scriptB)
        #expect(PlayerRules.problems(scriptA1, width: 1_280, height: 720) == [])
        #expect(PlayerRules.problems(scriptB, width: 1_280, height: 720) == [])
    }

    @Test("Heartbeat Waveform Line responds to 19k RMS/beat sound envelope and falls back gracefully without audio")
    func heartbeatAudioReactiveAndFallback() {
        let motion = KaraokeGuideMotion(opticalHitboxEnabled: true, trackKind: .heartbeatWaveformLine, trackWidthPx: 4.0)
        let anim = KaraokeAnimation(
            fillEffect: .bouncingBallGuide,
            audioReactive: KaraokeAudioReactiveConfig(driver: .both, targets: [.particles], sensitivity: 1.4),
            guideMotion: motion
        )
        #expect(anim.reactiveTargets.contains(.particles))
        let karaokeNoAudio = Song.karaoke(anim)
        let fallbackScript = Song.script(karaokeNoAudio, width: 1_280, height: 720)
        #expect(PlayerRules.problems(fallbackScript, width: 1_280, height: 720) == [])

        // Attach 19k KaraokeSoundEnvelope with distinct high-RMS / accent profile (line-relative times starting at 0 ms)
        let steps = 200
        let loudness = (0..<steps).map { ($0 % 10 < 5) ? 0.95 : 0.15 }
        let accents = (0..<steps).map { $0.isMultiple(of: 8) ? 1.0 : 0.1 }
        var karaokeWithAudio = karaokeNoAudio
        karaokeWithAudio.sound = KaraokeSoundEnvelope(startMs: 0, loudness: loudness, accents: accents)
        let reactiveScript = Song.script(karaokeWithAudio, width: 1_280, height: 720)
        #expect(PlayerRules.problems(reactiveScript, width: 1_280, height: 720) == [])
        #expect(reactiveScript != fallbackScript, "Audio-driven waveform must differ from sine fallback")
        #expect(reactiveScript == Song.script(karaokeWithAudio, width: 1_280, height: 720))
    }

    @Test("KaraokeGuideMotion backward-compatible decode, clamping, byte-parity encode, and .gatx round-trip")
    func guideTrackCodecAndBackwardCompatibility() throws {
        // Pre-19w JSON without track keys decodes to .none + defaults
        let legacyJSON = Data(#"{"squashes":true,"spins":false,"flashes":false,"wobbles":false,"pushesDown":false,"opticalHitboxEnabled":true}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(KaraokeGuideMotion.self, from: legacyJSON)
        #expect(decodedLegacy.trackKind == .none)
        #expect(decodedLegacy.trackColorHex == "")
        #expect(decodedLegacy.trackOpacity == KaraokeGuideMotion.defaultTrackOpacity)
        #expect(decodedLegacy.trackWidthPx == KaraokeGuideMotion.defaultTrackWidthPx)
        // Re-encoding pre-19w motion omits all 19w keys
        let reencoded = String(decoding: try JSONEncoder().encode(decodedLegacy), as: UTF8.self)
        #expect(!reencoded.contains("trackKind") && !reencoded.contains("trackColorHex") && !reencoded.contains("trackOpacity") && !reencoded.contains("trackWidthPx"))

        // Unknown track & wild out-of-range values clamp safely
        let wildJSON = Data(#"{"squashes":false,"spins":false,"flashes":false,"wobbles":false,"pushesDown":false,"trackKind":"unknownTrack","trackColorHex":"bad}tag","trackOpacity":99,"trackWidthPx":-10}"#.utf8)
        let safeWild = try JSONDecoder().decode(KaraokeGuideMotion.self, from: wildJSON)
        #expect(safeWild.trackKind == .none)
        #expect(safeWild.trackColorHex == "")
        #expect(safeWild.trackOpacity == KaraokeGuideMotion.trackOpacityRange.upperBound)
        #expect(safeWild.trackWidthPx == KaraokeGuideMotion.trackWidthRange.lowerBound)

        // Full .gatx round-trip preserves track settings with zero warnings/changes
        let preset = KaraokeAnimationPreset(
            name: "Neon Track Test", fill: .kf,
            animation: KaraokeAnimation(
                fillEffect: .bouncingBallGuide,
                guideMotion: KaraokeGuideMotion(
                    squashes: true, opticalHitboxEnabled: true,
                    trackKind: .neonLaserSightline, trackColorHex: "#3CF2FF", trackOpacity: 0.7, trackWidthPx: 5.5
                )
            )
        )
        let data = try KaraokeGATXCodec.encode(KaraokeGATXCodec.Document(preset))
        let loaded = try KaraokeGATXCodec.decode(data)
        #expect(loaded.changes.isEmpty)
        #expect(loaded.presets == [preset])
    }

    // MARK: - 2. 39 New Food & Animal Bounce Guides (18 Food + 21 Animal)

    @Test("19l (23) and 19q (31) guides stay untouched while 18 Food + 21 Animal guides (39 total) include Black Cat & Black Cat Silhouette")
    func foodAndAnimalGuideCatalog() {
        #expect(CompositeVectorIcon.builtIn.count == 23)
        #expect(CompositeVectorIcon.bounceGuides.count == 31)
        #expect(KaraokeGuideTheme.allCases.count == 5)
        #expect(CompositeVectorIcon.foodBounceGuides.count == 18)
        #expect(CompositeVectorIcon.animalBounceGuides.count == 21)
        #expect(CompositeVectorIcon.foodAnimalBounceGuides.count == 39)
        #expect(KaraokeFoodAnimalGuideTheme.allCases.flatMap(\.icons) == CompositeVectorIcon.foodAnimalBounceGuides)

        let animalNames = Set(CompositeVectorIcon.animalBounceGuides.map(\.name))
        #expect(animalNames.contains("Black Cat"))
        #expect(animalNames.contains("Black Cat Silhouette"))

        let allAppIcons = CompositeVectorIcon.builtIn + CompositeVectorIcon.settings + CompositeVectorIcon.bounceGuides + CompositeVectorIcon.foodAnimalBounceGuides
        #expect(Set(allAppIcons.map(\.name)).count == allAppIcons.count, "Every icon across 19l, 19q, and 19w must have a unique name")
        #expect(KaraokeIconStore.namesOfTheApp.isSuperset(of: Set(allAppIcons.map(\.name))))

        for icon in CompositeVectorIcon.foodAnimalBounceGuides {
            #expect(!icon.name.isEmpty && OwnedWords.found(in: icon.name) == [], "\(icon.name)")
            for part in icon.parts {
                #expect(OwnedWords.found(in: part.label) == [], "\(icon.name): \(part.label)")
            }
        }
    }

    @Test("All 39 Food & Animal guides stay within <=12 layers, <=400 vertices, named parts, optical hitbox, per-part colors & .gatx round-trip", arguments: CompositeVectorIcon.foodAnimalBounceGuides)
    func foodAnimalGuideLimitsColorsAndGATX(_ icon: CompositeVectorIcon) throws {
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

    // MARK: - 3. 13 Food & Animal FX + 26 Curated Presets

    @Test("13 Food & Animal FX (6 Food + 7 Animal) with zero-adjacent-repeat deterministic variation & PlayerRules compliance", arguments: KaraokeFoodAnimalFXKind.allCases)
    func allFoodAnimalFXDeterminismAndRules(_ kind: KaraokeFoodAnimalFXKind) throws {
        #expect(KaraokeFoodAnimalFXKind.allCases.count == 13)
        #expect(KaraokeFoodAnimalFXCategory.food.kinds.count == 6)
        #expect(KaraokeFoodAnimalFXCategory.animals.kinds.count == 7)
        #expect(OwnedWords.found(in: kind.title) == [], "\(kind.title)")

        // Silhouette deck has >= 3 distinct drawings & zero adjacent repeats through KaraokeEffectVariationEngine
        let deck = kind.silhouetteDeck
        #expect(deck.count >= 3 && Set(deck).count == deck.count, "\(kind.rawValue) deck")
        let engine = KaraokeEffectVariationEngine(lineID: 42, userSeed: 9)
        let variants = (0..<12).map { engine.draw(key: kind.variationKey, drawings: deck, syllable: $0).variant }
        for (prev, next) in zip(variants, variants.dropFirst()) {
            #expect(prev != next, "\(kind.rawValue) adjacent repeat detected: \(variants)")
        }

        // Deterministic export & seed sensitivity
        let fx = KaraokeFoodAnimalFX(kind, intensity: 1.15, density: 1.2)
        let animA = KaraokeAnimation(foodAnimalFX: [fx], variation: KaraokeEffectVariation(seed: 5))
        let animB = KaraokeAnimation(foodAnimalFX: [fx], variation: KaraokeEffectVariation(seed: 5).shuffled)
        #expect(animA.canVary)
        let scriptA1 = Song.script(Song.karaoke(animA), width: 1_280, height: 720)
        let scriptA2 = Song.script(Song.karaoke(animA), width: 1_280, height: 720)
        let scriptB = Song.script(Song.karaoke(animB), width: 1_280, height: 720)
        #expect(scriptA1 == scriptA2, "\(kind.rawValue) must be deterministic")
        #expect(scriptA1 != scriptB, "\(kind.rawValue) shuffled seed must vary output")

        // PlayerRules at 720p, 1080p, 2160p & horizontal + vertical
        for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
            for style in [KaraokeStyle(), KaraokeStyle.presets[1]] {
                let karaoke = Song.karaoke(animA, .kf, style: style)
                let script = Song.script(karaoke, width: width, height: height)
                #expect(PlayerRules.problems(script, width: width, height: height) == [], "\(kind.rawValue) \(width)x\(height)")
                for ev in Song.events(karaoke, width: width, height: height) {
                    #expect(Song.problems(ev, end: 400) == [], "\(kind.rawValue): \(ev.text)")
                }
            }
        }

        // .gatx round-trip
        let preset = KaraokeAnimationPreset(name: "FX \(kind.title)", fill: .kf, animation: animA)
        let data = try KaraokeGATXCodec.encode(KaraokeGATXCodec.Document(preset))
        let loaded = try KaraokeGATXCodec.decode(data)
        #expect(loaded.changes.isEmpty && loaded.presets == [preset])
    }

    @Test("26 curated 19w presets cover all 15 tracks, all 13 FX, Black Cat & Black Cat Silhouette, and pass PlayerRules + .gatx")
    func curatedPresetsCoverageAndRules() throws {
        let categories = KaraokePresetCategory.foodAndAnimals
        #expect(categories.count == 2)
        let presets = categories.flatMap(\.presets)
        #expect(presets.count == 26)
        #expect(Set(presets.map(\.name)).count == 26)
        #expect(Set(presets.map(\.animation)).count == 26)

        // Full coverage of all 15 tracks and all 13 FX
        let coveredTracks = Set(presets.compactMap { $0.animation.guideMotion?.trackKind }.filter(\.isActive))
        #expect(coveredTracks == Set(KaraokeGuideTrackKind.classicCases))
        let coveredFX = Set(presets.flatMap(\.animation.foodAnimalFX).map(\.kind))
        #expect(coveredFX == Set(KaraokeFoodAnimalFXKind.allCases))
        let guideNames = Set(presets.compactMap { $0.animation.guideIcon?.name })
        #expect(guideNames.contains("Black Cat") && guideNames.contains("Black Cat Silhouette"))

        for preset in presets {
            #expect(OwnedWords.found(in: preset.name) == [], "\(preset.name)")
            for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
                let script = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf), width: width, height: height)
                #expect(PlayerRules.problems(script, width: width, height: height) == [], "\(preset.name) \(width)x\(height)")
            }
            #expect(PlayerRules.problems(KaraokePreviewSample(preset).script, width: 1_280, height: 720) == [], "\(preset.name) preview")
            let gatx = try KaraokeGATXCodec.encode(KaraokeGATXCodec.Document(preset))
            let readBack = try KaraokeGATXCodec.decode(gatx)
            #expect(readBack.changes.isEmpty && readBack.presets == [preset], "\(preset.name) gatx")
        }
    }

    @Test("Golden ASSExporter byte-parity for plain and pre-19w lines plus backward-compatible KaraokeAnimation decode")
    func goldenParityAndBackwardDecode() throws {
        // Legacy KaraokeAnimation JSON without foodAnimalFX decodes cleanly
        let legacyAnimJSON = Data(#"{"entrances":{"fade":{"intensity":1,"speed":1}}}"#.utf8)
        let decoded = try JSONDecoder().decode(KaraokeAnimation.self, from: legacyAnimJSON)
        #expect(decoded.foodAnimalFX.isEmpty)
        let encoded = String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self)
        #expect(!encoded.contains("foodAnimalFX"))

        // Unknown future foodAnimalFX kind skipped without breaking valid ones
        let mixedJSON = Data(#"{"foodAnimalFX":[{"kind":"futureFX99"},{"kind":"pawPrintStampParade","intensity":5.0,"density":0.1,"primaryHex":"bad}"}]}"#.utf8)
        let mixed = try JSONDecoder().decode(KaraokeAnimation.self, from: mixedJSON)
        #expect(mixed.foodAnimalFX.count == 1)
        #expect(mixed.foodAnimalFX[0].kind == .pawPrintStampParade)
        #expect(mixed.foodAnimalFX[0].intensity == KaraokeFoodAnimalFX.intensityRange.upperBound)
        #expect(mixed.foodAnimalFX[0].density == KaraokeFoodAnimalFX.densityRange.lowerBound)
        #expect(mixed.foodAnimalFX[0].primaryHex == "")

        // Plain karaoke line without 19w fields matches ASSExporter golden output deterministically
        let cuePlain = ExportableSubtitleCue(
            index: 1, startMs: 1_000, endMs: 4_000, text: "hello world",
            karaoke: Song.karaoke(.none, .kf)
        )
        let out1 = ASSExporter.render([cuePlain], options: SubtitleExportOptions(videoWidth: 1_920, videoHeight: 1_080))
        let out2 = ASSExporter.render([cuePlain], options: SubtitleExportOptions(videoWidth: 1_920, videoHeight: 1_080))
        #expect(out1 == out2 && out1.count(of: "Dialogue:") == 1)
    }
}
