import Foundation
@testable import MultiLockOnSystemKit
import Testing

/// 19k: effects that are as strong as a syllable is sung.
@Suite("Effects that follow the sound") struct KaraokeAudioReactiveTests {
    private static let usual = KaraokeEffectAmount()
    /// A line of `Song`: its syllables start at 0.6 s and are 280 ms long.
    private static func sound(_ levels: [Double], accents: [Double]? = nil) -> KaraokeSoundEnvelope {
        func steps(_ levels: [Double]) -> [Double] { (0..<200).map { step in levels[min(levels.count - 1, max(0, (step * 20 - 600) / 280))] } }
        return KaraokeSoundEnvelope(startMs: 0, loudness: steps(levels), accents: steps(accents ?? levels.map { _ in 0 }))
    }

    private static func karaoke(_ animation: KaraokeAnimation, _ config: KaraokeAudioReactiveConfig?, _ sound: KaraokeSoundEnvelope?, _ fill: KaraokeTagStyle = .kf) -> CueKaraoke {
        var animation = animation
        animation.audioReactive = config
        var karaoke = Song.karaoke(animation, fill)
        karaoke.sound = sound
        return karaoke
    }

    /// The largest `\fscx` of each event with these letters.
    private static func scales(_ letters: String, _ events: [ScriptEvent]) -> Double {
        events.filter { $0.letters.trimmingCharacters(in: .whitespaces) == letters }.flatMap { $0.text.matches(of: /\\fscx([\d.]+)/).compactMap { Double($0.output.1) } }.max() ?? 0
    }

    // MARK: The factor

    @Test("Loud is more than 1 and quiet is less, between the floor and the ceiling, and without sensitivity nothing changes") func gain() {
        func gain(_ config: KaraokeAudioReactiveConfig, _ loudness: Double, _ accent: Double = 0) -> Double { config.gain(.init(loudness: loudness, accent: accent)) }
        let config = KaraokeAudioReactiveConfig()
        #expect(gain(config, 0.5) == 1 && gain(config, 0.75) == 1.5 && gain(config, 0.3) == 0.6 && gain(config, 1) == 1.75 && gain(config, 0) == 0.5)
        #expect(gain(.init(sensitivity: 0), 1) == 1 && gain(.init(sensitivity: 0), 0) == 1)
        #expect(gain(.init(sensitivity: 2, floor: 0.25, ceiling: 2), 0) == 0.25 && gain(.init(sensitivity: 2, floor: 1, ceiling: 1), 1) == 1)
        #expect(gain(.init(driver: .beat), 1, 0) == 0.5 && gain(.init(driver: .beat), 0, 1) == 1.75 && gain(.init(driver: .both), 0.2, 0.7) == 1.4)
        #expect(gain(.init(sensitivity: .nan, floor: -9, ceiling: 90), 0) == 0.25 && gain(.init(sensitivity: 90, floor: 0.5, ceiling: 90), 1) == 2, "Wild numbers stay in their ranges")
        #expect(KaraokeSoundLevel(loudness: 7, accent: -1) == .init(loudness: 1, accent: 0))
    }

    // MARK: Each slot

    @Test("A loud syllable grows further than a quiet one, and a hit counts in place of the voice when it is asked for") func pop() {
        let animation = KaraokeAnimation(beats: [.pop: Self.usual]), sound = Self.sound([1, 0, 1, 0, 1, 0, 1], accents: [0, 1, 0, 1, 0, 1, 0])
        let loud = Song.events(Self.karaoke(animation, .init(), sound)), beat = Song.events(Self.karaoke(animation, .init(driver: .beat), sound)), plain = Song.events(Self.karaoke(animation, nil, sound))
        #expect(Self.scales("so", loud) > Self.scales("so", plain) && Self.scales("so", plain) > Self.scales("ra", loud) && Self.scales("ra", loud) > 100)
        #expect(Self.scales("ra", beat) == Self.scales("so", loud) && Self.scales("so", beat) == Self.scales("ra", loud))
        #expect(loud.count == plain.count && loud.map(\.start) == plain.map(\.start), "Only the strength follows the sound, never the times")
        // Pop & Return is of the same slot.
        let returns = KaraokeAnimation(popReturn: .init(PopReturnVariant.allCases[0]))
        #expect(Song.script(Self.karaoke(returns, .init(), Self.sound([1]))) != Song.script(Self.karaoke(returns, .init(), Self.sound([0]))))
    }

    @Test("Glows, particles and backdrops follow it too, and each only when it is chosen", arguments: [
        (KaraokeAudioReactiveConfig.Target.glow, KaraokeAnimation(fillEffect: .dualLayerGlow)), (.glow, KaraokeAnimation(fillEffect: .dualBorderNeonTube)),
        (.glow, KaraokeAnimation(beats: [.glow: .init()])), (.glow, KaraokeAnimation(glowOutline: .init(GlowOutlineVariant.allCases[0]))),
        (.pop, KaraokeAnimation(beats: [.hop: .init()])), (.pop, KaraokeAnimation(beats: [.waveRipple: .init()])),
        (.particles, KaraokeAnimation(particles: .init())), (.backdrop, KaraokeAnimation(backdrop: .init())),
    ]) func targets(_ target: KaraokeAudioReactiveConfig.Target, _ animation: KaraokeAnimation) {
        #expect(animation.reactiveTargets == [target])
        let loud = Self.sound([1]), quiet = Self.sound([0]), others = Set(KaraokeAudioReactiveConfig.Target.allCases).subtracting([target])
        func script(_ config: KaraokeAudioReactiveConfig?, _ sound: KaraokeSoundEnvelope?) -> String { Song.script(Self.karaoke(animation, config, sound)) }
        #expect(script(.init(targets: [target]), loud) != script(.init(targets: [target]), quiet))
        #expect(script(.init(targets: others), loud) == script(nil, nil) && script(.init(targets: []), quiet) == script(nil, nil))
        #expect(script(.init(targets: [target], sensitivity: 0), loud) == script(nil, nil))
        #expect(script(nil, loud) == script(nil, nil), "A line that follows nothing is as before, also when it has a sound")
    }

    @Test("More and larger shapes fly around loud syllables, within the limits of a line") func particles() {
        let animation = KaraokeAnimation(particles: .init(path: .radialBurst, density: 0.5))
        func shapes(_ level: Double) -> Int { Song.events(Self.karaoke(animation, .init(), Self.sound([level]))).count(where: \.isShape) }
        #expect(shapes(0) < shapes(0.5) && shapes(0.5) < shapes(1) && shapes(1) <= 7 * KaraokeParticleLayer.maxPerSyllable)
        #expect(shapes(0.5) == Song.events(Self.karaoke(animation, nil, nil)).count(where: \.isShape))
        // Loud and quiet syllables of one line.
        let mixed = Song.events(Self.karaoke(animation, .init(), Self.sound([1, 0, 0, 0, 0, 0, 0]))).filter(\.isShape)
        #expect(mixed.count { $0.start < 100 + 60 + 28 } > mixed.count { $0.start >= 100 + 60 + 28 * 5 })
    }

    // MARK: Without a sound

    @Test("Without a sound, a line follows an example curve, and it is the same on every run") func fallback() {
        let animation = KaraokeAnimation(beats: [.pop: Self.usual], particles: .init(), backdrop: .init()), karaoke = Self.karaoke(animation, .init(driver: .both), nil)
        #expect(Song.script(karaoke) == Song.script(karaoke) && Song.script(karaoke) != Song.script(Self.karaoke(animation, nil, nil)))
        // A sound that ends before the line does counts as long as it is there.
        let short = KaraokeSoundEnvelope(startMs: 0, loudness: [Double](repeating: 1, count: 40), accents: [])
        #expect(Song.script(Self.karaoke(animation, .init(), short)) != Song.script(Self.karaoke(animation, .init(), nil)))
        let levels = (0..<12).map { KaraokeSoundLevel.sample(number: $0, startCs: $0 * 20, endCs: $0 * 20 + 20, ofCs: 240) }
        #expect(Set(levels.map(\.loudness)).count > 4 && levels.allSatisfy { (0...1).contains($0.loudness) && (0...1).contains($0.accent) })
    }

    // MARK: Limits

    @Test("Every preset stays a script that a player can read, with at most 5,000 events, however loud the line is", arguments: [KaraokeStyle(), KaraokeStyle.presets[1]])
    func presets(_ style: KaraokeStyle) {
        let config = KaraokeAudioReactiveConfig(driver: .both, sensitivity: 2, floor: 0.25, ceiling: 2)
        for (number, preset) in KaraokeAnimationPreset.curated.enumerated() {
            var animation = preset.animation
            animation.audioReactive = config
            var karaoke = Song.karaoke(animation, preset.fill ?? .kf, style: style)
            karaoke.sound = [Self.sound([1]), Self.sound([0]), Self.sound([1, 0, 0.6, 0.2, 1, 0, 0.9])][number % 3]
            let events = Song.events(karaoke), window = Song.window(animation)
            #expect(!events.isEmpty && events.count <= KaraokeAnimation.maxEventsPerLine && events.count(where: \.isShape) <= KaraokeAnimation.maxEventsPerLine, "\(preset.name)")
            for event in events { #expect(Song.problems(event, start: window.lowerBound, end: window.upperBound) == [], "\(preset.name): \(event)") }
        }
    }

    @Test("A long and loud line with every slot has no more than 5,000 events", arguments: [14, 40, 100]) func most(_ count: Int) {
        let animation = KaraokeAnimation(
            beats: [.pop: .init(intensity: 1.5), .glow: .init(intensity: 1.5)], fillEffect: .dualLayerGlow, particles: .init(path: .radialBurst, density: 1, scale: 2), gradient: .init(.gold),
            popReturn: .init(PopReturnVariant.allCases[0]), glowOutline: .init(GlowOutlineVariant.allCases[0]), backdrop: .init(),
            audioReactive: .init(driver: .both, sensitivity: 2, ceiling: 2)
        )
        var karaoke = CueKaraoke(leadCs: 20, syllables: (0..<count).map { _ in .init(text: "la", durationCs: 20) }, style: KaraokeStyle(fontSize: 20).animated(animation))
        karaoke.sound = KaraokeSoundEnvelope(startMs: 0, loudness: [Double](repeating: 1, count: 2_000), accents: [Double](repeating: 1, count: 2_000))
        let events = Song.events(karaoke, end: 2_000 + 200 * count)
        #expect(events.count <= KaraokeAnimation.maxEventsPerLine && events.contains(where: \.isShape), "\(events.count)")
    }

    // MARK: The Karaoke page and songs

    @Test("The page follows the sound of its document, in times of the video") func page() {
        let syllables = ["so", "ra", "ni", "sa", "ku"].map { KaraokeSyllable(text: $0, romaji: $0, durationCs: 60, spaceBefore: false) }
        let line = KaraokeLine(index: 0, startMs: 60_000, endMs: 63_000, text: "そらにさく", romaji: "soranisaku", translation: "", syllables: syllables)
        var config = KaraokeRenderConfig(), document = KaraokeDocument(lines: [line])
        config.animation = KaraokeAnimation(beats: [.pop: Self.usual])
        let plain = KaraokeEngine.script(document, config: config)
        config.animation.audioReactive = .init()
        // Only the third syllable is loud.
        document.sound = KaraokeSoundEnvelope(startMs: 58_000, loudness: (0..<400).map { (160..<190).contains($0) ? 1 : 0.1 }, accents: [])
        let events = KaraokeEngine.script(document, config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        #expect(Self.scales("ni", events) > Self.scales("so", events) && Self.scales("so", events) > 100, "\(events.prefix(4))")
        config.animation.audioReactive = nil
        #expect(KaraokeEngine.script(document, config: config) == plain)
    }

    @Test("A vocalist whose effects follow the sound gets rows that keep it") func vocalist() async throws {
        let text = #"Comment: 0,0:00:10.00,0:00:13.00,OP Romaji,Aki,0,0,0,karaoke,{\k100}ku{\k100}mo {\k100}no"#
        var block = try #require(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.script(events: [text])).blocks.first)
        var animation = KaraokeAnimation(beats: [.pop: Self.usual])
        animation.audioReactive = .init()
        var cast = KaraokeVocalistCast(profiles: [KaraokeVocalistStyleProfile(name: "Aki", style: KaraokeStyle(name: "Aki", animation: animation))])
        cast.assignByActor(block.lines)
        block.cast = cast
        func rows(_ level: Double?) async throws -> [String] {
            let sound = level.map { KaraokeSoundEnvelope(startMs: 9_000, loudness: [Double](repeating: $0, count: 300), accents: []) }
            return try await ImportedKaraokeBlockEngine.reapply(block, sound: sound).block.effects.map(\.text)
        }
        let (loud, quiet) = (try await rows(1), try await rows(0))
        #expect(loud != quiet && loud.count == quiet.count)
        #expect(try await rows(nil) == rows(nil))
    }

    // MARK: Storage

    @Test("Older animations, lines, presets and projects read and write byte for byte as before") func older() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for old in [
            // 19d-2, 19g, 19h and 19i.
            #"{"beats":{"pop":{"intensity":1,"speed":1}},"entrances":{"fade":{"intensity":1,"speed":1}}}"#,
            ##"{"beats":{"shakeJitter":{"intensity":1.25,"speed":1.5}},"exits":{"flip3D":{"intensity":1,"speed":2}},"fillEffect":"dualLayerGlow","particles":{"accentHex":"#FFFFFF","density":0.5,"path":"orbitingAura","primaryHex":"","scale":1,"shape":"star"}}"##,
        ] {
            let animation = try JSONDecoder().decode(KaraokeAnimation.self, from: Data(old.utf8))
            #expect(try animation.audioReactive == nil && String(decoding: encoder.encode(animation), as: UTF8.self) == old)
        }
        for preset in KaraokeAnimationPreset.curated {
            #expect(try !String(decoding: encoder.encode(preset), as: UTF8.self).contains("audioReactive"))
        }
        #expect(!Song.karaoke(KaraokeAnimation(beats: [.pop: Self.usual])).rawValue.contains("sound"))
        #expect(try !String(decoding: encoder.encode(KaraokeDocument(lines: [])), as: UTF8.self).contains("sound"))
    }

    @Test("The settings come back from a line, a preset file and a style, and odd ones are put right") func storage() throws {
        let config = KaraokeAudioReactiveConfig(driver: .both, targets: [.glow, .backdrop], sensitivity: 1.5, floor: 0.75, ceiling: 1.25)
        let karaoke = Self.karaoke(KaraokeAnimation(backdrop: .init()), config, Self.sound([0.2, 0.9]))
        #expect(CueKaraoke(rawValue: karaoke.rawValue) == karaoke && karaoke.animation.audioReactive == config)
        let preset = KaraokeAnimationPreset(name: "Loud", fill: .kf, animation: karaoke.animation)
        #expect(KaraokeGATXCodec.safe(preset).animation.audioReactive == config)
        func read(_ json: String) throws -> KaraokeAudioReactiveConfig? { try JSONDecoder().decode(KaraokeAnimation.self, from: Data("{\"audioReactive\":\(json)}".utf8)).audioReactive }
        #expect(try read("{}") == KaraokeAudioReactiveConfig() && read(#"{"driver":"drums","targets":["glow","smoke"]}"#) == .init(targets: [.glow]))
        #expect(try read(#"{"sensitivity":900,"floor":-4,"ceiling":"high"}"#) == .init(sensitivity: 2, floor: 0.25) && read("7") == nil)
        // On its own it is not an animation.
        #expect(KaraokeAnimation(audioReactive: config).isEmpty && !karaoke.animation.isEmpty && KaraokeAnimation(audioReactive: config).reactiveTargets.isEmpty)
        #expect(Song.script(Song.karaoke(KaraokeAnimation(audioReactive: config))) == Song.script(Song.karaoke(.none)))
    }
}
