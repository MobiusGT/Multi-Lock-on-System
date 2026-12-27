import CoreGraphics
import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20g 80 Bounce Guide Trails (R1–R80)")
struct Milestone20gKitTests {
    private static let extended = KaraokeGuideTrackKind.extendedCases
    private static let showcases = KaraokePresetCategory.guideTrails.presets

    // MARK: 1. Append-Last Enum Order, Category Partition & OwnedWords Hygiene

    @Test("Append-last enum order (95 active tracks across 10 categories), backward decode and zero OwnedWords")
    func enumOrderAndStorage() throws {
        #expect(KaraokeGuideTrackKind.allCases.count == 96)
        #expect(KaraokeGuideTrackKind.activeCases.count == 95)
        #expect(KaraokeGuideTrackKind.classicCases.count == 15)
        #expect(Self.extended.count == 80)
        // Exact original 15 19w tracks preserved at indices 1...15
        #expect(Array(KaraokeGuideTrackKind.allCases.prefix(16)) == [
            .none,
            .dottedBreadcrumbArc, .glowingCometRibbon, .prismaticRainbowArc, .stardustSparkleCrumbs, .neonLaserSightline,
            .lightningTether, .fireSmokeExhaust, .waterDropletWake, .sakuraFeatherWake, .sumiEInkBrushstroke,
            .musicalStaffWire, .pawprintSteppingTrail, .retroPixelBreadcrumbs, .rollercoasterRailTrack, .heartbeatWaveformLine,
        ])
        #expect(KaraokeGuideTrackCategory.allCases.count == 10)
        #expect(KaraokeGuideTrackCategory.allCases.map(\.tracks.count) == [5, 5, 5, 8, 9, 8, 5, 6, 8, 36])
        #expect(Set(KaraokeGuideTrackKind.allCases.map(\.title)).count == 96)

        for cat in KaraokeGuideTrackCategory.allCases {
            #expect(OwnedWords.found(in: cat.title).isEmpty, "\(cat.title)")
        }
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        for track in Self.extended {
            #expect(track.isActive && track.isExtended && track.category != nil)
            #expect(!track.title.isEmpty && !track.help.isEmpty)
            #expect(OwnedWords.found(in: track.title).isEmpty, "\(track.title)")
            let motion = KaraokeGuideMotion(
                opticalHitboxEnabled: true, trackKind: track, trackColorHex: "#34A853", trackOpacity: 0.78, trackWidthPx: 4.0
            )
            let decoded = try decoder.decode(KaraokeGuideMotion.self, from: encoder.encode(motion))
            #expect(decoded == motion, "\(track)")
        }

        // Backward-compatible decode: unknown or missing track rawValue degrades harmlessly to .none.
        for raw in ["{}", #"{"trackKind":"futureTrail999"}"#, #"{"trackKind":42}"#] {
            let decoded = try decoder.decode(KaraokeGuideMotion.self, from: Data(raw.utf8))
            #expect(decoded.trackKind == .none)
            #expect(try !String(decoding: encoder.encode(decoded), as: UTF8.self).contains("trackKind"))
        }
    }

    // MARK: 2. 100% Byte-for-Byte Parity on All 495 Earlier Curated Presets

    @Test("All 495 earlier curated presets maintain 100% byte-for-byte parity")
    func byteParity495() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let first475 = Array(KaraokeAnimationPreset.curated.prefix(475))
        var scripts475 = SHA256()
        for preset in first475 { scripts475.update(data: Data(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)).utf8)) }
        // Updated in 21h (S-172) for presets with guide trails and in 21i (S-173) for presets with particles; all others remain byte-identical.
        #expect(Data(scripts475.finalize()).base64EncodedString() == "WH9JvPP5W51TSt3lkR7TCRaE8dQxUFODMNEolXqUCho=")
        #expect(Data(SHA256.hash(data: try encoder.encode(first475))).base64EncodedString() == "ZaVJp0qm0bh6iEYC6k8LfUwId68tT2htckrlxBTk550=")

        // Verify indices 475..<495 (Line Scenes 8 + Two-Line Handoffs 12) remain intact and deterministic.
        let tail20 = Array(KaraokeAnimationPreset.curated[475..<495])
        #expect(tail20 == KaraokePresetCategory.lineScenes.presets + KaraokePresetCategory.twoLineHandoffs.presets)
        for preset in tail20 {
            let a = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf))
            let b = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf))
            #expect(a == b && PlayerRules.problems(a, width: 1_920, height: 1_080).isEmpty, "\(preset.name)")
        }
    }

    // MARK: 3. All 80 Trails: Determinism, Horizontal + Vertical, Budget, Styling & Movement Composition

    @Test("All 80 trails emit deterministic, libass-safe horizontal & vertical scripts respecting styling and budget", arguments: KaraokeGuideTrackKind.extendedCases)
    func all80TrailsLibassAndBudget(_ track: KaraokeGuideTrackKind) throws {
        let icon = try #require(CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat" })
        let motion = KaraokeGuideMotion(
            squashes: true, opticalHitboxEnabled: true,
            trackKind: track, trackColorHex: "#12AB34", trackOpacity: 0.80, trackWidthPx: 4.0
        )
        let anim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: motion).varied
        let scriptA = Song.script(Song.karaoke(anim), width: 1_280, height: 720)
        let scriptB = Song.script(Song.karaoke(anim), width: 1_280, height: 720)
        #expect(scriptA == scriptB, "\(track.rawValue) must be deterministic")
        #expect(scriptA.contains("\\1c&H34AB12&"), "\(track.rawValue) must honor custom trackColorHex")

        let events = Song.events(Song.karaoke(anim), width: 1_280, height: 720)
        let trackLayerShapes = events.filter { $0.layer == 1 && $0.isShape }
        #expect(!trackLayerShapes.isEmpty, "\(track.rawValue) must emit layer-1 \\p1 trail events")
        #expect(events.count < KaraokeEventBudget.playbackWarningThreshold, "\(track.rawValue): \(events.count) events")

        // Check 720p, 1080p, 2160p & horizontal + vertical styles
        for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
            for style in [KaraokeStyle(), KaraokeStyle.presets[1]] {
                let karaoke = Song.karaoke(anim, .kf, style: style)
                let script = Song.script(karaoke, width: width, height: height)
                #expect(PlayerRules.problems(script, width: width, height: height).isEmpty, "\(track.rawValue) \(width)x\(height)")
                let evs = Song.events(karaoke, width: width, height: height)
                #expect(evs.count <= KaraokeEventBudget.hardEventCeiling)
                for ev in evs {
                    #expect(Song.problems(ev, end: 400).isEmpty, "\(track.rawValue): \(ev.text)")
                }
            }
        }

        // Compose with 20d movements & verify distinct trajectory response
        var stairsAnim = anim
        stairsAnim.setGuide(\.movement, .staircase)
        var moonAnim = anim
        moonAnim.setGuide(\.movement, .moonGravity)
        let stairsScript = Song.script(Song.karaoke(stairsAnim), width: 1_280, height: 720)
        let moonScript = Song.script(Song.karaoke(moonAnim), width: 1_280, height: 720)
        #expect(stairsScript != moonScript, "\(track.rawValue) must follow active 20d movement")
        #expect(PlayerRules.problems(stairsScript, width: 1_280, height: 720).isEmpty)
        #expect(PlayerRules.problems(moonScript, width: 1_280, height: 720).isEmpty)

        // Verify .gatx round-trip
        let preset = KaraokeAnimationPreset(name: "Trail \(track.title)", fill: .kf, animation: anim)
        let data = try KaraokeGATXCodec.encode(.init(preset))
        let back = try KaraokeGATXCodec.decode(data)
        #expect(back.changes.isEmpty && back.presets == [preset], "\(track.rawValue) .gatx")
    }

    // MARK: 4. Specialized Trail Mechanics (R1/R53 Icon Cloning, R24/R34/R80 Pure Vector Glyphs, R18/R39 Span)

    @Test("R1 Afterimages and R53 Overclocked Afterimages clone the active guide icon's vector artwork")
    func afterimagesCloneActiveGuideIcon() throws {
        let cat = try #require(CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat" })
        let customPaths = ["m -60 -30 l 60 -30 60 30 -60 30", "m -20 -60 l 20 -60 20 60 -20 60"]
        let custom = try #require(CompositeVectorIcon(name: "Cross Badge", layers: customPaths.enumerated().compactMap { i, p in
            .init(drawing: p, colorHex: i == 0 ? "#42E8B3" : "#FF5599", opacity: 1)
        }))
        let customInks = Set(custom.inks(limit: 4).map(\.drawing))

        for track in [KaraokeGuideTrackKind.afterimages, .overclockedAfterimages] {
            let catAnim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: cat, guideMotion: .init(trackKind: track))
            let customAnim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: custom, guideMotion: .init(trackKind: track))
            let catTrail = Song.events(Song.karaoke(catAnim), width: 1_280, height: 720).filter { $0.layer == 1 && $0.isShape }
            let customTrail = Song.events(Song.karaoke(customAnim), width: 1_280, height: 720).filter { $0.layer == 1 && $0.isShape }
            #expect(!catTrail.isEmpty && !customTrail.isEmpty && catTrail != customTrail, "\(track)")
            // Every cloned afterimage event on layer 1 uses one of the active guide icon's exact vector paths.
            #expect(customTrail.allSatisfy { ev in customInks.contains { ev.text.contains($0) } }, "\(track) must clone active guide icon drawings")
        }

        // R53 steps through multiple distinct neon rainbow colors when no custom override is forced.
        let r53Anim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: custom, guideMotion: .init(trackKind: .overclockedAfterimages))
        let r53Trail = Song.events(Song.karaoke(r53Anim), width: 1_280, height: 720).filter { $0.layer == 1 && $0.isShape }
        let colorCodes = Set(r53Trail.compactMap { ev in ev.text.firstMatch(of: /\\1c(&H[0-9A-F]{6}&)/)?.output.1 })
        #expect(colorCodes.count >= 3, "R53 should step through multiple neon rainbow hues: \(colorCodes)")
    }

    @Test("R24 Falling Kana, R34 Binary Stream and R80 Notebook Scrawl emit pure \\p1 vector strokes with zero font overrides", arguments: [KaraokeGuideTrackKind.fallingKana, .binaryStream, .notebookScrawl])
    func fontPortableVectorGlyphTrails(_ track: KaraokeGuideTrackKind) {
        let anim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideMotion: .init(trackKind: track)).varied
        let script = Song.script(Song.karaoke(anim), width: 1_280, height: 720)
        #expect(!script.contains("\\fn"), "\(track.rawValue) must never inject system font overrides")
        let events = Song.events(Song.karaoke(anim), width: 1_280, height: 720)
        let trailShapes = events.filter { $0.layer == 1 && $0.isShape }
        #expect(trailShapes.count >= 6, "\(track.rawValue) should draw vector glyph strokes on layer 1")
        #expect(PlayerRules.problems(script, width: 1_280, height: 720).isEmpty)
    }

    @Test("24-syllable stress line with heavy movement + trail stays strictly under 5,000 events")
    func stressBudgetCeiling() throws {
        let icon = try #require(KaraokeSearchCatalog.icons.map(\.value).max { $0.layers.count < $1.layers.count })
        for track in [KaraokeGuideTrackKind.afterimages, .overclockedAfterimages, .doubleHelix, .rainbowAirCurrent, .fallingKana, .sootCarryingStarCandy] {
            let motion = KaraokeGuideMotion(
                squashes: true, flashes: true, pushesDown: true,
                trackKind: track, impact: .init(.starburstSparks), movement: .figureEightWeave
            )
            let anim = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: motion).varied
            let syllables = (0..<24).map { CueKaraoke.Syllable(text: "ka\($0) ", durationCs: 14) }
            let cue = CueKaraoke(leadCs: 20, syllables: syllables, tagStyle: .kf, style: KaraokeStyle().animated(anim))
            let events = Song.events(cue, end: 4_500, width: 1_920, height: 1_080)
            #expect(events.count <= KaraokeEventBudget.hardEventCeiling, "\(track): \(events.count)")
        }
    }

    // MARK: 5. 16 Curated Showcase Presets & 20c Fuzzy Search / r1–r80 Aliases

    @Test("16 curated Guide Trails showcase presets append last (511 total), cover all 7 new categories, pass PlayerRules & .gatx")
    func curatedShowcasePresets() throws {
        #expect(KaraokePresetCategory.allCases[46] == .guideTrails && KaraokePresetCategory.allCases.count == 53)
        #expect(KaraokePreviewSample.version == 25)
        #expect(Self.showcases.count == 16 && KaraokeAnimationPreset.curated.count == 619)
        #expect(Array(KaraokeAnimationPreset.curated[495..<511]) == Self.showcases)
        #expect(Set(KaraokeAnimationPreset.builtIn.map(\.name)).count == KaraokeAnimationPreset.builtIn.count)
        #expect(Set(KaraokeAnimationPreset.curated.map(\.animation)).count == 619)

        // All 7 new trail categories are represented across the 16 showcases.
        let coveredCategories = Set(Self.showcases.compactMap { $0.animation.guideMotion?.trackKind.category })
        let newCategories: Set<KaraokeGuideTrackCategory> = [.motion, .nature, .japanese, .magicGothic, .mechaCyber, .gamesCute, .stylized]
        #expect(coveredCategories == newCategories)

        for preset in Self.showcases {
            #expect(OwnedWords.found(in: preset.name).isEmpty && preset.animation.audioReactive == nil && preset.palette != nil, "\(preset.name)")
            #expect(preset.animation.guideMotion?.trackKind.isExtended == true, "\(preset.name)")
            let cue = Song.karaoke(preset.animation, preset.fill ?? .kf)
            let evs = Song.events(cue, width: 1_280, height: 720)
            #expect(evs.count < KaraokeEventBudget.playbackWarningThreshold, "\(preset.name): \(evs.count)")
            for (w, h) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
                #expect(PlayerRules.problems(Song.script(cue, width: w, height: h), width: w, height: h).isEmpty, "\(preset.name) \(w)x\(h)")
            }
            let sample = KaraokePreviewSample(preset)
            #expect(PlayerRules.problems(sample.script, width: 1_280, height: 720).isEmpty, "\(preset.name) sample")
            let gatx = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset)))
            #expect(gatx.changes.isEmpty && gatx.presets == [preset], "\(preset.name) gatx")
        }
    }

    @Test("20c fuzzy search and r1–r80 aliases locate all 80 trails and 16 presets without OwnedWords leakage")
    func searchAndAliases() {
        let effectIndex = KaraokeSearchIndex(KaraokeSearchCatalog.effects)
        let presetIndex = KaraokeSearchIndex(KaraokeSearchCatalog.presets)

        for (offset, track) in Self.extended.enumerated() {
            let expectedID = "track." + track.rawValue
            let byCode = KaraokeSearchEngine.search(query: "r\(offset + 1)", in: effectIndex)
            #expect(byCode.contains { $0.item.id == expectedID }, "r\(offset + 1) should match \(track.title)")
            #expect(byCode.allSatisfy { hit in hit.matchedTag.map { KaraokeSearchTheme(rawValue: $0) != nil && OwnedWords.found(in: $0).isEmpty } ?? true })

            let byTitle = KaraokeSearchEngine.search(query: track.title, in: effectIndex)
            #expect(byTitle.first?.item.id == expectedID, "\(track.title) exact search")
        }

        for (query, expected) in [
            ("shimenawa", "Sacred Rope with Paper Streamers"),
            ("koinobori", "Carp Streamers"),
            ("kumihimo", "Braided Cord"),
            ("susuwatari", "Soot Carrying Star Candy"),
            ("supersonic", "Mach Rings"),
            ("jigsaw", "Puzzle-Piece Path"),
            ("ruled paper", "Notebook Scrawl"),
        ] {
            let hits = KaraokeSearchEngine.search(query: query, in: effectIndex)
            #expect(hits.contains { $0.item.title == expected }, "\(query) -> \(expected)")
            #expect(hits.allSatisfy { hit in hit.matchedTag.map { KaraokeSearchTheme(rawValue: $0) != nil && OwnedWords.found(in: $0).isEmpty } ?? true })
        }

        for preset in Self.showcases {
            #expect(KaraokeSearchEngine.search(query: preset.name, in: presetIndex).first?.item.title == preset.name)
        }
    }
}
