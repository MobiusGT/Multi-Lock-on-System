import CoreGraphics
import CryptoKit
import Foundation
@testable import MultiLockOnSystemKit
import Testing

/// A line with one effect, as `ASSExporter` writes it.
private enum Bits {
    static let choreography = KaraokeLineChoreography(entrance: nil, leadInMs: 600, leadOutMs: 600)

    static func transition(_ config: KaraokeLineTransitionConfig) -> KaraokeAnimation {
        var own = choreography
        own.transition = config
        return KaraokeAnimation(choreography: own).varied
    }

    static let glowing = KaraokeStyle(glowHex: "#FF00FF", glowSize: 8)

    /// - Parameters:
    ///   - isForced: Makes room for particles, whether the animation says that it has some or not.
    ///   - place: Among other lines, for a handoff.
    static func events(_ animation: KaraokeAnimation, isForced: Bool? = nil, place: KaraokeLinePlace = .alone, style: KaraokeStyle = KaraokeStyle()) -> [ScriptEvent] {
        let karaoke = Song.karaoke(animation, style: style), styles = CueKaraokeStyles([ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 4_000, text: karaoke.text, karaoke: karaoke)], playResX: 1_920, playResY: 1_080, marginLR: 60, marginV: 60)
        return styles.animatedEvents(
            karaoke, startCs: 100, endCs: 400, actor: "", isTop: false, isItalic: false, leadCs: karaoke.leadCs, entry: .init(place: place), isOverParticles: isForced, escape: { $0 }
        ).map { ScriptEvent($0[...]) }
    }

    static func page(_ animation: KaraokeAnimation, _ layout: KaraokeLayoutMode, _ lines: [KaraokeLine]) -> [ScriptEvent] {
        var config = KaraokeRenderConfig()
        (config.layout, config.animation, config.tagStyle) = (layout, animation, .kf)
        return KaraokeEngine.script(KaraokeDocument(lines: lines), config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
    }

    /// 花 with a reading above it, Romaji and a translation.
    static func line(_ index: Int, _ startMs: Int, count: Int = 5) -> KaraokeLine {
        let texts = (0..<count).map { ["は", "な", "が", "さ", "く"][$0 % 5] }
        return KaraokeLine(
            index: index, startMs: startMs, endMs: startMs + 300 * count + 200, text: "花" + texts.dropFirst(2).joined(), romaji: "ha na ga sa ku", translation: "Flowers in bloom",
            syllables: texts.enumerated().map { KaraokeSyllable(text: $1, romaji: "la", durationCs: 30, rubyIndex: $0 < 2 ? 0 : nil) }, rubySpans: [KaraokeRubySpan(base: "花", reading: "はな", firstSyllable: 0, syllableCount: 2)]
        )
    }

    /// Every way to throw something loose around, with a name for messages.
    static let emitters: [(name: String, animation: KaraokeAnimation)] = {
        var all = KaraokeParticleShape.allCases.map { ("particles \($0)", KaraokeAnimation(particles: .init(shape: $0, density: 1)).varied) }
        for kind in KaraokeBounceImpactKind.allCases where kind != .none { all.append(("impact \(kind)", KaraokeAnimation(hasGuide: true, guideMotion: .init(impact: .init(kind))).varied)) }
        all += KaraokeFoodAnimalFXKind.allCases.map { ("food \($0)", KaraokeAnimation(foodAnimalFX: [.init($0)]).varied) }
        all += KaraokeThematicFXKind.activeCases.map { ("theme \($0)", KaraokeAnimation(thematicFX: [.init($0)]).varied) }
        all.append(("pollen", KaraokeAnimation(hasGuide: true, guideMotion: .init(flutterDrop: .init(scattersSyllables: true))).varied))
        return all
    }()

    /// The effects with a copy of the text far behind it.
    static let copies = ["mirrorShatter", "mirror flip", "skippedSecond", "cloneCrowd", "socialMeltdown", "vanishingCamouflage", "outOfStepReflection"]

    /// The same for effects that also draw something solid.
    static let mixed: [(name: String, animation: KaraokeAnimation)] = {
        var all: [(String, KaraokeAnimation)] = []
        for kind in KaraokeSignatureFXKind.allCases {
            let options: [KaraokeSignatureOption?] = kind.options.isEmpty ? [nil] : kind.options.map(\.self), elements = kind == .elementalForce ? KaraokeElementStyle.allCases : [.flameTongues]
            for option in options {
                for element in elements { all.append(("\(kind) \(option.map(\.rawValue) ?? "") \(element)", KaraokeAnimation(signatures: [.init(kind, option: option, element: element)]).varied)) }
            }
        }
        all += KaraokeSungFXKind.allCases.filter { !$0.isLineWide }.map { ("sung \($0)", KaraokeAnimation(sungFX: [.init($0)]).varied) }
        for kind in KaraokeWholeLineTransition.allCases {
            all += [("entry \(kind)", transition(.init(entry: kind, durationMs: 600))), ("exit \(kind)", transition(.init(exit: kind, durationMs: 600)))]
        }
        all.append(("mirror flip", transition(.init(entry: .mirrorShatter, exit: .mirrorShatter, durationMs: 600, mirrorSeamFlip: true))))
        for confetti in [true, false] { all.append(("curtain \(confetti)", transition(.init(entry: .velvetCurtain, exit: .velvetCurtain, durationMs: 600, encoreConfetti: confetti)))) }
        for sweep in KaraokeBeamSweep.allCases {
            for emitter in KaraokeBeamEmitter.allCases { all.append(("beam \(sweep) \(emitter)", transition(.init(entry: .hyperBeamSweep, exit: .hyperBeamSweep, durationMs: 600, emitter: emitter, sweep: sweep)))) }
        }
        all += KaraokeGuideMovement.allCases.map { ("guide \($0)", KaraokeAnimation(hasGuide: true, guideMotion: .init(movement: $0)).varied) }
        return all
    }()
}

@Suite("21i (S-173) • Particles Behind the Text and Its Glow")
struct Milestone21iKitTests {
    // MARK: - 1. The layers

    @Test("Stage, particles, texts: one order, and no room for what a line does not have") func order() {
        #expect(KaraokeLayerOrder.stage < KaraokeLayerOrder.particles && KaraokeLineAnimator.sceneLayer == KaraokeLayerOrder.stage)
        #expect(KaraokeLayerOrder.room(hasStage: false, hasParticles: false) == 0)
        #expect(KaraokeLayerOrder.room(hasStage: true, hasParticles: false) == 1)
        #expect(KaraokeLayerOrder.room(hasStage: false, hasParticles: true) == 2 && KaraokeLayerOrder.room(hasStage: true, hasParticles: true) == 2)
    }

    // MARK: - 2. Everything that is only loose bits

    @Test("Every particle, landing, food, animal and themed effect is on the layer of the particles, below the glow and every letter") func loose() throws {
        #expect(Bits.emitters.count == 18 + (KaraokeBounceImpactKind.allCases.count - 1) + 13 + 16 + 1)
        for (name, animation) in Bits.emitters {
            #expect(animation.drawsParticles(), "\(name)")
            let events = Bits.events(animation, style: Bits.glowing), text = events.filter { !$0.isShape }, bits = events.filter { $0.isShape && $0.layer == KaraokeLayerOrder.particles }
            #expect(!bits.isEmpty && text.count >= 2 && text.allSatisfy { $0.layer > KaraokeLayerOrder.particles }, "\(name)")
            #expect(text.contains { $0.style.hasSuffix(CueKaraokeStyles.glowSuffix) } && text.contains { !$0.style.hasSuffix(CueKaraokeStyles.glowSuffix) }, "\(name) has its glow")
            #expect(PlayerRules.problems(Song.script(Song.karaoke(animation, style: Bits.glowing)), width: 1_920, height: 1_080) == [], "\(name)")
            // In front of the letters there is nothing but the guide, and the two strokes of a blade.
            var bare = animation
            bare.guideMotion?.impact = .none
            (bare.particles, bare.foodAnimalFX, bare.thematicFX) = (nil, [], [])
            let front = events.filter { $0.isShape && $0.layer > KaraokeLayerOrder.particles }.count, guide = Bits.events(bare, isForced: true, style: Bits.glowing).count { $0.isShape && $0.layer > KaraokeLayerOrder.particles }
            let blades = name == "impact \(KaraokeBounceImpactKind.mangaCrossGlint)" ? 2 * 7 : 0
            #expect(animation.hasGuide ? front - blades == guide : front == 0, "\(name): \(front) in front, \(guide) of the guide")
        }
    }

    // MARK: - 3. Effects with both

    @Test("Of the effects that draw loose bits and solid ones, `drawsParticles` knows exactly those with loose bits", arguments: 0..<8) func table(_ part: Int) {
        for (name, animation) in Bits.mixed.enumerated().filter({ $0.offset % 8 == part }).map(\.element) {
            let events = Bits.events(animation, isForced: true), bits = events.filter { $0.layer == KaraokeLayerOrder.particles }
            #expect(bits.isEmpty != animation.drawsParticles(), "\(name): \(bits.count)")
            #expect(bits.allSatisfy { $0.isShape }, "\(name)")
            // A reflection or a clone is a picture of the text and part of the stage. The text itself is never there.
            #expect(events.contains { !$0.isShape && $0.layer == KaraokeLayerOrder.stage } == Bits.copies.contains { name.contains($0) }, "\(name)")
            // Room for particles changes layers and nothing else.
            let own = Bits.events(animation)
            #expect(own.map { [$0.style, $0.text, "\($0.start)", "\($0.end)"] } == events.map { [$0.style, $0.text, "\($0.start)", "\($0.end)"] }, "\(name)")
            if animation.drawsParticles() { #expect(own.map(\.layer) == events.map(\.layer), "\(name)") }
        }
    }

    @Test("The same for the ways that one line hands over to the next one", arguments: KaraokeLineHandoffMode.allCases) func handoffs(_ mode: KaraokeLineHandoffMode) {
        let config = KaraokeLineTransitionConfig(entry: .angelicWings, exit: .angelicWings, handoff: mode, windowMs: 600), animation = Bits.transition(config)
        var place = KaraokeLinePlace()
        let handoff = KaraokeLineHandoff(config: config, gapMs: 300, partnerLength: 400, partnerText: "sorani")
        (place.handoffBefore, place.handoffAfter) = (handoff, handoff)
        let bits = Bits.events(animation, isForced: true, place: place).filter { $0.layer == KaraokeLayerOrder.particles }
        // Without a handoff the wings come, and their feathers are loose.
        #expect(bits.isEmpty != animation.drawsParticles(at: place) && animation.drawsParticles(at: .alone), "\(mode): \(bits.count)")
        #expect(bits.allSatisfy { $0.isShape })
    }

    // MARK: - 4. What crosses the letters stays in front

    @Test("Blades, beams, bolts and fists still cross the letters") func crossing() throws {
        let sung: [(KaraokeSungFXKind, String)] = [
            (.delayedCut, SungShape.slash.path), (.thousandPetalBlades, SungShape.slash.path), (.fistBarrage, SungShape.fist.path), (.blackCrescent, SungShape.crescent.path),
        ]
        for (kind, path) in sung {
            let events = Bits.events(KaraokeAnimation(sungFX: [.init(kind)]).varied, style: Bits.glowing), letters = try #require(events.filter { !$0.isShape }.map(\.layer).max())
            let solid = events.filter { $0.text.contains(path) }
            // A cut can have a soft light behind the text as well.
            #expect(solid.contains { $0.layer > letters } && solid.allSatisfy { $0.layer != KaraokeLayerOrder.particles }, "\(kind)")
        }
        for kind in [KaraokeWholeLineTransition.saberCrossCut, .hyperBeamSweep, .bladeRain] {
            let events = Bits.events(Bits.transition(.init(entry: kind, durationMs: 600))), letters = try #require(events.filter { !$0.isShape }.map(\.layer).max())
            #expect(events.contains { $0.isShape && $0.layer > letters }, "\(kind)")
        }
        // The strokes of the manga glint cross the letters, and its glints do not.
        let glint = Bits.events(KaraokeAnimation(hasGuide: true, guideMotion: .init(impact: .init(.mangaCrossGlint))).varied), letters = try #require(glint.filter { !$0.isShape }.map(\.layer).max())
        #expect(glint.count { $0.isShape && $0.layer == letters && $0.text.contains("\\1a&H60&") } + glint.count { $0.isShape && $0.layer > letters } > 0)
        #expect(glint.contains { $0.isShape && $0.layer == KaraokeLayerOrder.particles })
        // The blade of a line that is cut into pieces.
        var place = KaraokeLinePlace()
        let config = KaraokeLineTransitionConfig(handoff: .slashIntoPieces, windowMs: 600)
        place.handoffAfter = KaraokeLineHandoff(config: config, gapMs: 300)
        let cut = Bits.events(Bits.transition(config), place: place), pieces = try #require(cut.filter { !$0.isShape }.map(\.layer).max())
        #expect(cut.count { $0.isShape && $0.layer > pieces } == 2)
    }

    @Test("The guide and its trail stay where 21h put them: particles, text, trail, guide", arguments: [KaraokeGuideTrackKind.glowingCometRibbon, .neonLaserSightline, .paperBirdSwarm])
    func trails(_ track: KaraokeGuideTrackKind) throws {
        func layers(_ particles: KaraokeParticleLayer?) -> [ScriptEvent] { Bits.events(KaraokeAnimation(particles: particles, hasGuide: true, guideMotion: .init(trackKind: track, trackOpacity: 0.9)).varied) }
        let plain = layers(nil), full = layers(.init(shape: .sparkle)), rest = full.filter { $0.layer != KaraokeLayerOrder.particles }
        // Only layers change, and by the same number for all of them.
        #expect(rest.map(\.text) == plain.map(\.text) && rest.map(\.layer) == plain.map { $0.layer + 2 })
        #expect(Set(rest.map(\.layer)) == [2, 3, 4] && rest.allSatisfy { $0.isShape == ($0.layer > 2) })
    }

    // MARK: - 5. All texts of a line, a song and a file

    @Test("Ruby, Romaji, the translation and every glow are above the particles, in rows and columns", arguments: [KaraokeLayoutMode.classicFansub, .verticalRight, .verticalLeft])
    func pages(_ layout: KaraokeLayoutMode) {
        for scene in [nil, KaraokeLineScene(.starlitNightSky)] {
            for animation in [
                KaraokeAnimation(particles: .init(shape: .bokeh), scene: scene), KaraokeAnimation(particles: .init(shape: .bubble), backdrop: .init(), scene: scene),
                KaraokeAnimation(hasGuide: true, guideMotion: .init(impact: .init(.starburstSparks)), scene: scene), KaraokeAnimation(sungFX: [.init(.weightlessRubble)]),
            ] {
                let events = Bits.page(animation.varied, layout, [Bits.line(0, 1_000), Bits.line(1, 4_000)]), text = events.filter { !$0.isShape }
                #expect(Set(text.map(\.style)).count >= 4 && text.allSatisfy { $0.layer > KaraokeLayerOrder.particles }, "\(Set(text.map(\.style)))")
                #expect(events.contains { $0.layer == KaraokeLayerOrder.particles } && events.allSatisfy { $0.isShape || $0.layer > 1 })
                if scene != nil { #expect(events.contains { $0.isShape && $0.layer == KaraokeLayerOrder.stage }) }
            }
        }
    }

    @Test("Vocalists of one song share the room, also those without particles") func vocalists() async throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block) { cast in
            cast.profiles[0].style.animation = KaraokeAnimation(particles: .init(shape: .sparkle))
            cast.assign([cast.profiles[1].id], toSyllables: [3, 4], of: block.lines[0].id)
        }
        block = try await ImportedKaraokeBlockEngine.reapply(block).block
        #expect(block.hasParticles)
        let rows = block.effects, bits = rows.filter { $0.text.contains(#"\p1}"#) }, text = rows.filter { !$0.text.contains(#"\p1}"#) }
        #expect(!bits.isEmpty && bits.allSatisfy { $0.layer == KaraokeLayerOrder.particles } && Set(text.map(\.actor)).count == 3 && text.allSatisfy { $0.layer > KaraokeLayerOrder.particles })
        // Plain lines of the file beside the song make room too.
        let beside = ExportableSubtitleCue(index: 1, startMs: 10_000, endMs: 13_000, text: "Your song")
        var options = SubtitleExportOptions()
        options.importedKaraoke = [block]
        let file = ASSExporter.render([beside], options: options).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        #expect(file.first { $0.letters == "Your song" }?.layer == KaraokeLayerOrder.particles + 1)
    }

    @Test("A file with particles keeps its dialogue, signs and other songs above them, and one without them is what it was") func files() throws {
        func cue(_ index: Int, _ animation: KaraokeAnimation, zone: ZoneKind = .bottom) -> ExportableSubtitleCue {
            let karaoke = Song.karaoke(animation)
            return ExportableSubtitleCue(index: index, startMs: 1_000, endMs: 4_000, zone: zone, text: karaoke.text, karaoke: karaoke)
        }
        func file(_ first: KaraokeAnimation) -> [ScriptEvent] {
            ASSExporter.render([
                cue(1, first), cue(2, KaraokeAnimation(beats: [.pop: .init()]), zone: .top), ExportableSubtitleCue(index: 3, startMs: 1_000, endMs: 4_000, text: "Your song"),
                ExportableSubtitleCue(index: 4, startMs: 1_000, endMs: 4_000, zone: .top, text: "Station", isTypeset: true, isSign: true),
            ]).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        }
        let plain = file(KaraokeAnimation(beats: [.pop: .init()])), full = file(KaraokeAnimation(beats: [.pop: .init()], particles: .init(shape: .star)))
        let text = full.filter { !$0.isShape }
        #expect(text.map(\.text) == plain.map(\.text) && text.map(\.layer) == plain.map { $0.layer + 2 } && full.count > plain.count)
        #expect(full.filter(\.isShape).allSatisfy { $0.layer == KaraokeLayerOrder.particles })
        #expect(plain.first { $0.letters == "Your song" }?.layer == 0)
    }

    // MARK: - 6. Limits

    @Test("A full-length song with everything loose stays within the limits of a line") func budget() {
        #expect(KaraokeEventBudget.hardEventCeiling == 5_000 && KaraokeParticleLayer.maxPerSyllable == 12)
        let animation = KaraokeAnimation(
            beats: [.pop: .init()], fillEffect: .verticalGradient, particles: .init(shape: .sparkle, density: 1), hasGuide: true, guideMotion: .init(trackKind: .glowingCometRibbon, impact: .init(.glitterSpray, intensity: .dramatic)),
            signatures: [.init(.syllableToMist), .init(.elementalForce, element: .sakuraTempest)], foodAnimalFX: [.init(.rainbowSprinklesFrostingPop)], thematicFX: [.init(.eightBitCoinCollectBounce)], sungFX: [.init(.weightlessRubble)]
        ).varied
        let lines = (0..<40).map { Bits.line($0, 1_000 + $0 * 6_000, count: 12 + $0 % 5) }, events = Bits.page(animation, .classicFansub, lines)
        for line in lines {
            let own = events.filter { $0.start >= line.startMs / 10 && $0.start < line.startMs / 10 + 600 }
            #expect(!own.isEmpty && own.count <= KaraokeEventBudget.hardEventCeiling, "\(line.index): \(own.count)")
        }
        #expect(events.allSatisfy { $0.isShape || $0.layer > KaraokeLayerOrder.particles })
        for syllable in KaraokeBounceImpactKind.allCases.dropFirst() {
            let bits = Bits.events(KaraokeAnimation(hasGuide: true, guideMotion: .init(impact: .init(syllable, intensity: .dramatic))).varied).filter { $0.layer == KaraokeLayerOrder.particles }
            #expect(bits.count <= 7 * KaraokeParticleLayer.maxPerSyllable, "\(syllable)")
        }
    }

    // MARK: - 7. All 619 presets

    @Test("290 presets have particles and changed, and the other 329 are the same byte for byte as before 21i") func presets() throws {
        let curated = KaraokeAnimationPreset.curated, own = curated.indices.filter { curated[$0].animation.drawsParticles() }, others = curated.indices.filter { !curated[$0].animation.drawsParticles() }
        #expect(curated.count == 619 && own.count == 290 && others.count == 329 && KaraokePreviewSample.version == 25)
        func hash(_ texts: [String]) -> String {
            var hasher = SHA256()
            for text in texts { hasher.update(data: Data(text.utf8)) }
            return Data(hasher.finalize()).base64EncodedString()
        }
        let dump = LiveQA5KitTests.presetScriptsDump()
        // From the files of 21h.
        #expect(hash(others.map { dump.classic[$0] }) == "dbnTRfUWH+NPQrzcFHM2+34fReD2OrBGeBuRoHl/l74=")
        #expect(hash(others.map { dump.vertical[$0] }) == "LmhQOsHRbXcyHAdAt/qgnCbFeJ9tI8KdwqLv+civW9Y=")
        #expect(hash(others.map { dump.cueExport[$0] }) == "+VDNLvvZJ3LdQC1H3cx8m4sea9Sq+WlSTHNqPkZ0xE0=")
        // The changed ones have the same events as before, and only their layers are others.
        func content(_ script: String) -> String {
            script.split(separator: "\n").map { line in line.hasPrefix("Dialogue: ") ? String(line.drop { $0 != "," }) : String(line) }.sorted().joined(separator: "\n")
        }
        #expect(hash(own.map { content(dump.classic[$0]) }) == "CU1630Fgk0xKrNyMswB+R1ojWMQBDG3XC+3EagSqKyk=")
        #expect(hash(own.map { content(dump.vertical[$0]) }) == "OmnRgM9pYSpACZbvEJ0k4YhrphsQ9fvPICU3/MtvH3s=")
        #expect(hash(own.map { content(dump.cueExport[$0]) }) == "weO3CMnGIfzVtFU3qG+hp0N9gOOyZ9IVL2d4ksE3CDg=")
        for place in own {
            // One has a reflection of its text on the stage, and two only throw something up on a held syllable, which this line does not have.
            let hasCopy = curated[place].name == "Mirror World Fracture", isQuiet = ["Smoke Bomb Escape", "Swarm Swallowtail Cascade"].contains(curated[place].name)
            if isQuiet { #expect(curated[place].animation.guideMotion?.impact.trigger == .heldSyllables) }
            for script in [dump.classic[place], dump.vertical[place], dump.cueExport[place]] {
                let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
                #expect(events.contains { $0.layer == 1 } != isQuiet && events.allSatisfy { $0.isShape || $0.layer > 1 || hasCopy && $0.layer == 0 } && events.count <= KaraokeEventBudget.hardEventCeiling, "\(curated[place].name)")
            }
        }
    }

    @Test("Files without karaoke are the same byte for byte as before 21i") func golden() {
        let cues = [
            ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_250, text: "First dialogue line."),
            ExportableSubtitleCue(index: 2, startMs: 3_500, endMs: 5_000, text: "Whispered line.", isItalic: true),
            ExportableSubtitleCue(index: 3, startMs: 5_200, endMs: 7_400, zone: .top, text: "Station Sign", isTypeset: true, isSign: true, signComment: "Top sign"),
            ExportableSubtitleCue(index: 4, startMs: 8_000, endMs: 10_000, text: "Speaker one.", isDualSpeaker: true, secondaryText: "Speaker two."),
        ]
        #expect(Data(SHA256.hash(data: Data(ASSExporter.render(cues).utf8))).base64EncodedString() == "J0Nr8QZUSJwCp0YSi/35KH/qMWvsDJktQcw1arxsNSg=")
    }
}
