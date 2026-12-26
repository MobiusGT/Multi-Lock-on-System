import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("19u Elements, balloons, creative effects and stagecraft")
struct Milestone19uKitTests {
    private static let kinds = Array(KaraokeSignatureFXKind.allCases[36...])
    private static let cuts = Array(KaraokeWholeLineTransition.allCases[21..<26])

    private static func shapes(_ animation: KaraokeAnimation, _ fill: KaraokeTagStyle = .kf) -> [ScriptEvent] { Song.events(Song.karaoke(animation, fill)).filter(\.isShape) }

    /// A line of the Karaoke page with Japanese, Romaji and a translation.
    private static func page(_ animation: KaraokeAnimation, _ layout: KaraokeLayoutMode = .classicFansub, syllables count: Int = 38) -> [ScriptEvent] {
        let syllables = (0..<count).map { _ in KaraokeSyllable(text: "あ", romaji: "a", durationCs: 15) }
        let line = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 1_000 + 150 * count, text: String(repeating: "あ", count: count), romaji: String(repeating: "a", count: count), translation: "One more time", syllables: syllables
        )
        var config = KaraokeRenderConfig()
        (config.layout, config.animation) = (layout, animation)
        return KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
    }

    // MARK: The catalog

    @Test("Everything new comes after everything old, and the shelves show all of it")
    func catalog() {
        let presets = KaraokePresetCategory.elementsAndStage.flatMap(\.presets), signatures = presets.flatMap(\.animation.signatures), stages = presets.compactMap(\.animation.lineTransition)
        #expect(presets.count == 37 && KaraokeAnimationPreset.curated[390..<427] == presets[...] && KaraokePreviewSample.version == 21)
        #expect(KaraokeSignatureFXKind.allCases[35] == .mangaImpact && Self.kinds.count == 9 && Self.kinds.allSatisfy { $0.category == .creative })
        #expect(KaraokeWholeLineTransition.allCases[20] == .battleShutter && Self.cuts == [.balloonFloatPop, .splitFlapBoard, .paperPlaneFold, .cardFlip, .velvetCurtain])
        #expect(KaraokeSignatureOption.allCases.suffix(2) == [.popAndVanish, .colorReveal] && KaraokePresetCategory.allCases[36..<39] == KaraokePresetCategory.elementsAndStage[...])
        #expect(Set(signatures.map(\.kind)) == Set(Self.kinds) && Set(signatures.compactMap(\.option)) == [.popAndVanish, .colorReveal])
        #expect(Set(signatures.filter { $0.kind == .elementalForce }.map(\.element.family)) == Set(KaraokeElementFamily.all))
        #expect(Set(stages.compactMap(\.entryTransition)) == Set(Self.cuts) && Set(stages.compactMap(\.exitTransition)) == Set(Self.cuts))
        #expect(Set(stages.compactMap(\.cardFace)) == Set(KaraokeCardFace.allCases) && Set(stages.compactMap(\.stageShow)) == Set(KaraokeStageShow.allCases))
        #expect(presets.allSatisfy { $0.animation.audioReactive == nil })
    }

    @Test("Eight elements have four styles each, with drawings that are all different")
    func elements() {
        #expect(KaraokeElementFamily.all.count == 8 && KaraokeElementStyle.all.count == 32 && KaraokeElementFamily.all.allSatisfy { $0.styles.count == 4 })
        #expect(KaraokeElementFamily.none.styles.isEmpty && KaraokeElementStyle.none.family == .none && KaraokeElementStyle.none.deck.isEmpty)
        for style in KaraokeElementStyle.all {
            #expect(style.deck.count >= 3 && Set(style.deck).count == style.deck.count, "\(style)")
            #expect(style.inks.count == 3 && style.inks.allSatisfy { ASSExporter.assColorCode(fromHex: $0) != nil }, "\(style)")
        }
        // What a drawing may have: whole numbers, and commands that every player knows.
        let decks = KaraokeElementStyle.all.flatMap(\.deck) + CreativeShape.balloons + CreativeShape.shreds + CreativeShape.veins + CreativeShape.stars + CreativeShape.puffs + [CreativeShape.gloss, CreativeShape.string]
        for path in decks { #expect(path.wholeMatch(of: /m(?: (?:-?\d+|[mlb]))+/) != nil && path.count < 1_600, "\(path.prefix(60))") }
    }

    // MARK: Elements

    @Test("Every style is drawn the same way each time, in its limits, and never twice in a row with the same drawing", arguments: KaraokeElementStyle.all)
    func style(_ style: KaraokeElementStyle) {
        let animation = KaraokeAnimation(signatures: [.init(.elementalForce, element: style)]).varied
        #expect(animation.variation != nil && animation.signatures.contains(where: \.kind.hasIconicArt))
        for fill in [KaraokeTagStyle.k, .kf, .ko] {
            let karaoke = Song.karaoke(animation, fill), script = Song.script(karaoke), window = Song.window(animation), events = Song.events(karaoke)
            #expect(PlayerRules.problems(script, width: 1_920, height: 1_080) == [] && script == Song.script(karaoke), "\(style)")
            #expect(events.allSatisfy { Song.problems($0, start: window.lowerBound, end: window.upperBound) == [] }, "\(style): \(events.flatMap { Song.problems($0, start: window.lowerBound, end: window.upperBound) })")
            #expect(events.contains { !$0.isShape } && events.contains { $0.isShape }, "\(style)")
        }
        // The leading drawing of a syllable is never the one of the syllable before it, with every seed.
        for seed in [UInt64(0), 1, 77, 4_711] {
            let engine = KaraokeEffectVariationEngine(lineID: 99, userSeed: seed), dealt = (0..<60).map { engine.draw(key: style.deckKey, drawings: style.deck, syllable: $0) }
            #expect(zip(dealt, dealt.dropFirst()).allSatisfy { $0.variant != $1.variant } && Set(dealt.map(\.variant)).count == style.deck.count, "\(style)")
            #expect(dealt == (0..<60).map { engine.draw(key: style.deckKey, drawings: style.deck, syllable: $0) })
        }
        // Each syllable has at most 12 of them.
        let starts = Dictionary(grouping: Self.shapes(animation), by: \.start)
        #expect(starts.values.map(\.count).max() ?? 0 <= 2 * KaraokeParticleLayer.maxPerSyllable)
    }

    @Test("A smaller density draws fewer shapes, and own colors take the place of the usual ones")
    func dials() {
        for style in KaraokeElementStyle.all {
            func count(_ density: Double) -> Int { Self.shapes(.init(signatures: [.init(.elementalForce, [100, density], element: style)])).count }
            #expect(count(30) < count(100) && count(30) > 0, "\(style)")
            let own = Self.shapes(.init(signatures: [.init(.elementalForce, colors: ["#123456", "#654321"], element: style)])).map(\.text).joined()
            #expect(own.contains("&H563412&") && own.contains("&H214365&"), "\(style)")
        }
        var fx = KaraokeSignatureFX(.elementalForce)
        fx.setElement(.darkVortex)
        #expect(fx.element == .darkVortex && fx.inks == KaraokeElementStyle.darkVortex.inks)
        var ghost = KaraokeSignatureFX(.growingGlowWake, element: .darkVortex)
        ghost.setElement(.flameTongues)
        #expect(ghost.element == KaraokeElementStyle.none && ghost.inks.isEmpty)
    }

    // MARK: Balloons and creative effects

    @Test("A balloon swells to its peak and pops. It vanishes, or it shows the color", arguments: [KaraokeTagStyle.k, .kf])
    func balloon(_ fill: KaraokeTagStyle) {
        func texts(_ option: KaraokeSignatureOption) -> [ScriptEvent] { Song.events(Song.karaoke(.init(signatures: [.init(.balloonInflatePop, option: option)]), fill)).filter { !$0.isShape } }
        let vanish = texts(.popAndVanish), reveal = texts(.colorReveal)
        #expect(vanish.contains { $0.text.contains("\\fscx155\\fscy155") } && reveal.contains { $0.text.contains("\\fscx155\\fscy155") })
        #expect(vanish.contains { $0.text.contains(#/\\t\(\d+,\d+,\\alpha&HFF&/#) } && !reveal.contains { $0.text.contains("\\alpha&HFF&") })
        // The three kinds of bursts take turns.
        let engine = KaraokeEffectVariationEngine(lineID: 5, userSeed: 0), bursts = (0..<30).map { engine.variantIndex(key: "balloon.burst", count: KaraokeBalloonBurst.allCases.count, syllable: $0) }
        #expect(Set(bursts).count == 3 && zip(bursts, bursts.dropFirst()).allSatisfy { $0 != $1 })
        let shapes = Self.shapes(.init(signatures: [.init(.balloonInflatePop)])).map(\.text).joined()
        #expect(shapes.contains(CreativeShape.gloss) && CreativeShape.shreds.contains { shapes.contains($0) } && shapes.contains(CreativeShape.spark) && ElementalShape.bubbles.contains { shapes.contains($0) })
    }

    @Test("Each creative effect is safe, the same every time, and what its switch does can be seen", arguments: kinds)
    func creative(_ kind: KaraokeSignatureFXKind) {
        for fill in [KaraokeTagStyle.k, .kf, .ko] {
            for isOn in kind.usualToggle == nil ? [false] : [false, true] {
                let animation = KaraokeAnimation(signatures: [.init(kind, isOn: isOn)]), karaoke = Song.karaoke(animation, fill), events = Song.events(karaoke), window = Song.window(animation)
                #expect(PlayerRules.problems(Song.script(karaoke), width: 1_920, height: 1_080) == [] && Song.script(karaoke) == Song.script(karaoke), "\(kind)")
                #expect(events.allSatisfy { Song.problems($0, start: window.lowerBound, end: window.upperBound) == [] }, "\(kind): \(events.flatMap { Song.problems($0, start: window.lowerBound, end: window.upperBound) })")
                #expect(events.contains { $0.isShape }, "\(kind)")
            }
            if kind.usualToggle != nil {
                let both = [false, true].map { Song.script(Song.karaoke(.init(signatures: [.init(kind, isOn: $0)]), fill)) }
                #expect(both[0] != both[1], "\(kind)")
            }
        }
    }

    @Test("Bars swing on their own, and follow the voice when the animation listens to it")
    func bars() {
        var animation = KaraokeAnimation(signatures: [.init(.spectrumBars)])
        let quiet = KaraokeSoundEnvelope(startMs: 0, loudness: [Double](repeating: 0.05, count: 500), accents: [Double](repeating: 0, count: 500))
        let loud = KaraokeSoundEnvelope(startMs: 0, loudness: [Double](repeating: 1, count: 500), accents: [Double](repeating: 1, count: 500))
        func script(_ sound: KaraokeSoundEnvelope?) -> String {
            var karaoke = Song.karaoke(animation, .kf)
            karaoke.sound = sound
            return Song.script(karaoke)
        }
        func tallest(_ script: String) -> Double { script.matches(of: /\\an2[^}]*/).flatMap { $0.output.matches(of: /\\fscy([\d.]+)/) }.compactMap { Double($0.output.1) }.max() ?? 0 }
        #expect(!animation.needsSound && script(quiet) == script(loud) && script(nil) == script(loud))
        animation.audioReactive = KaraokeAudioReactiveConfig()
        #expect(animation.reactiveTargets == [.particles] && animation.needsSound)
        #expect(tallest(script(loud)) > 1.6 * tallest(script(quiet)) && tallest(script(quiet)) > 0)
    }

    @Test("Stars are joined to the one before, but never across two rows")
    func constellation() {
        let threads = Self.shapes(.init(signatures: [.init(.constellationMap)])).filter { $0.text.contains("\\an4") }
        let count = Song.karaoke(.init()).syllables.count { $0.durationCs > 0 && !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
        #expect(threads.count == 2 * (count - 1))
    }

    // MARK: Transitions

    @Test("Letters, syllables and the whole line have shapes of their own, on the way in and on the way out", arguments: cuts)
    func transition(_ kind: KaraokeWholeLineTransition) {
        for fill in [KaraokeTagStyle.k, .kf, .ko] {
            var animation = KaraokeAnimation()
            animation.choreography = .init(leadInMs: 600, leadOutMs: 600, transition: .init(entry: kind, exit: kind, durationMs: 600, encoreConfetti: true))
            let karaoke = Song.karaoke(animation, fill), script = Song.script(karaoke), window = Song.window(animation), shapes = Song.events(karaoke).filter(\.isShape)
            #expect(PlayerRules.problems(script, width: 1_920, height: 1_080) == [] && !script.contains("clip(m") && script == Song.script(karaoke), "\(kind)")
            #expect(Song.events(karaoke).allSatisfy { Song.problems($0, start: window.lowerBound, end: window.upperBound) == [] }, "\(kind)")
            #expect(shapes.contains { $0.end <= 170 } && shapes.contains { $0.start >= 330 } && shapes.count <= KaraokeAnimation.maxEventsPerLine, "\(kind) \(shapes.count)")
        }
    }

    @Test("Balloons pop from left to right, or all at once, with strings or without")
    func pops() {
        func exits(together: Bool?, strings: Bool?) -> [ScriptEvent] {
            Self.shapes(.init(choreography: .init(entrance: nil, leadOutMs: 600, transition: .init(exit: .balloonFloatPop, durationMs: 600, balloonsPopTogether: together, balloonStrings: strings))))
        }
        func bodies(_ events: [ScriptEvent]) -> [ScriptEvent] { events.filter { event in CreativeShape.balloons.contains { event.text.contains($0) } } }
        let usual = bodies(exits(together: nil, strings: nil)), together = bodies(exits(together: true, strings: false))
        #expect(usual.count > 6 && Set(usual.map(\.end)).count > 4 && Set(together.map(\.end)).count == 1)
        let ordered = usual.sorted { ($0.numbers("move").first?[0] ?? 0) < ($1.numbers("move").first?[0] ?? 0) }.map(\.end)
        #expect(ordered == ordered.sorted(), "The first letter is the first one to go")
        #expect(exits(together: nil, strings: nil).contains { $0.text.contains(CreativeShape.string) } && !exits(together: nil, strings: false).contains { $0.text.contains(CreativeShape.string) })
    }

    @Test("Cards, curtains, spotlights and confetti are different pictures")
    func shows() {
        func script(_ config: KaraokeLineTransitionConfig) -> String { Song.script(Song.karaoke(.init(choreography: .init(entrance: nil, leadInMs: 600, leadOutMs: 600, transition: config)))) }
        let all = [script(.init(entry: .cardFlip, cardFace: .tarot)), script(.init(entry: .cardFlip, cardFace: .playingCard)), script(.init(entry: .velvetCurtain)), script(.init(entry: .velvetCurtain, stageShow: .dualSpotlights)), script(.init(entry: .velvetCurtain, encoreConfetti: true))]
        #expect(Set(all).count == all.count && script(.init(entry: .cardFlip)) == all[0] && script(.init(entry: .velvetCurtain, stageShow: .velvetCurtain)) == all[2])
        #expect(all[4].count(of: "\\p1}") == all[2].count(of: "\\p1}") + 18)
        // The curtain opens as fast as the line behind it is uncovered.
        #expect(all[2].contains(#/\\t\([^()]*\\clip\(/#))
    }

    // MARK: Limits

    @Test("Every new preset is repeatable and safe for players, previews and sharing, on one line and on three", arguments: KaraokePresetCategory.elementsAndStage)
    func presets(_ category: KaraokePresetCategory) throws {
        for preset in category.presets {
            #expect(OwnedWords.found(in: preset.name) == [], "\(preset.name)")
            let document = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset)))
            #expect(document.changes.isEmpty && document.presets == [preset], "\(preset.name)")
            let preview = KaraokePreviewSample(preset).script
            #expect(PlayerRules.problems(preview, width: 1_280, height: 720) == [] && preview.contains("\\p1}"), "\(preset.name)")
            let karaoke = Song.karaoke(preset.animation, preset.fill ?? .kf)
            for (x, y) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
                let script = Song.script(karaoke, width: x, height: y)
                #expect(PlayerRules.problems(script, width: x, height: y) == [] && script == Song.script(karaoke, width: x, height: y), "\(preset.name)")
                #expect(script.contains("\\p1}") && script.count(of: "\\p1}") <= KaraokeAnimation.maxEventsPerLine, "\(preset.name)")
            }
            for layout in KaraokeLayoutMode.allCases {
                let events = Self.page(preset.animation, layout), shapes = events.count(where: \.isShape)
                #expect((1...KaraokeAnimation.maxEventsPerLine).contains(shapes) && events.count <= KaraokeAnimation.maxEventsPerLine && events.contains { !$0.isShape }, "\(preset.name) \(layout): \(shapes) / \(events.count)")
                #expect(events.allSatisfy { PlayerRules.problems($0).isEmpty }, "\(preset.name) \(layout)")
            }
        }
    }

    @Test("All new effects at once, with particles and confetti, share the events of a long bilingual line")
    func sharedBudget() {
        var animation = KaraokeAnimation(particles: .init(density: 1), signatures: Self.kinds.map { KaraokeSignatureFX($0) } + [.init(.powerAura)])
        animation.lineTransition = .init(entry: .balloonFloatPop, exit: .cardFlip, encoreConfetti: true)
        for layout in KaraokeLayoutMode.allCases {
            let events = Self.page(animation, layout), shapes = events.count(where: \.isShape)
            #expect((1...KaraokeAnimation.maxEventsPerLine).contains(shapes) && events.count <= KaraokeAnimation.maxEventsPerLine && events.contains { !$0.isShape }, "\(layout) \(shapes) / \(events.count)")
        }
        // Next to an effect of before, both of them are there.
        let pair = Self.shapes(.init(signatures: [.init(.powerAura), .init(.elementalForce, element: .hexShardFreeze)])).map(\.text).joined()
        #expect(pair.contains(IconicShape.tongue) && ElementalShape.hexShards.contains { pair.contains($0) })
    }

    // MARK: Files

    @Test("A file without an element, or with one from the future, draws none. Old transitions stay as they were")
    func decoding() throws {
        func fx(_ json: String) throws -> KaraokeSignatureFX { try JSONDecoder().decode(KaraokeSignatureFX.self, from: Data(json.utf8)) }
        #expect(try fx(#"{"kind":"elementalForce"}"#).element == KaraokeElementStyle.none && fx(#"{"kind":"elementalForce","element":"plasmaStorm"}"#).element == KaraokeElementStyle.none)
        #expect(try fx(#"{"kind":"elementalForce","element":"plasmaJet","values":[900,1]}"#) == .init(.elementalForce, [160, 30], element: .plasmaJet))
        #expect(try JSONDecoder().decode([KaraokeElementFamily].self, from: Data(#"["ice","slime"]"#.utf8)) == [.ice, .none])
        #expect(Self.shapes(.init(signatures: [.init(.elementalForce, element: KaraokeElementStyle.none)])).isEmpty)
        for style in KaraokeElementStyle.all {
            let effect = KaraokeSignatureFX(.elementalForce, [80, 60], colors: ["#112233", ""], element: style)
            #expect(try JSONDecoder().decode(KaraokeSignatureFX.self, from: JSONEncoder().encode(effect)) == effect)
        }
        // Effects and transitions of before have no new keys.
        #expect(try !String(decoding: JSONEncoder().encode(KaraokeSignatureFX(.powerAura)), as: UTF8.self).contains("element"))
        let old = Data(#"{"entryTransition":"battleShutter","durationMs":450,"cardFace":"jokers","stageShow":7}"#.utf8), config = try JSONDecoder().decode(KaraokeLineTransitionConfig.self, from: old)
        #expect(config == .init(entry: .battleShutter))
        let saved = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        for key in ["balloon", "cardFace", "stageShow", "encoreConfetti"] { #expect(!saved.contains(key)) }
        let full = KaraokeLineTransitionConfig(entry: .cardFlip, exit: .velvetCurtain, balloonsPopTogether: true, balloonStrings: false, cardFace: .playingCard, stageShow: .dualSpotlights, encoreConfetti: true)
        #expect(try JSONDecoder().decode(KaraokeLineTransitionConfig.self, from: JSONEncoder().encode(full)) == full)
        #expect(KaraokeAnimation(choreography: .init(transition: .init(exit: .velvetCurtain))).canVary == false && KaraokeAnimation(choreography: .init(transition: full)).canVary)
    }

    @Test("A color in a file is a color or nothing")
    func colors() {
        let fx = KaraokeSignatureFX(.spectrumBars, colors: ["}\\pos(0,0)", "#ab12cd"])
        #expect(fx.colors == ["", "#AB12CD"] && fx.inks == ["#25E6FF", "#AB12CD"])
        for kind in Self.kinds where kind != .elementalForce { #expect(KaraokeSignatureFX(kind).inks.count == kind.usualColors.count, "\(kind)") }
    }
}
