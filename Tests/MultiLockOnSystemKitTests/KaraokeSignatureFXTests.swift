import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// 19n: signature effects, copies that leave the text, and the presets with them.
@Suite("19n Signature effects")
struct KaraokeSignatureFXTests {
    private static let fills: [KaraokeTagStyle] = [.k, .kf, .ko]

    /// Every way to set an effect that looks different, and both ends of its sliders.
    private static func variants(_ kind: KaraokeSignatureFXKind) -> [KaraokeSignatureFX] {
        let options: [KaraokeSignatureOption?] = kind.options.isEmpty ? [nil] : kind.options, toggles: [Bool?] = kind.usualToggle == nil ? [nil] : [false, true]
        return options.flatMap { option in toggles.map { KaraokeSignatureFX(kind, option: option, isOn: $0) } }
            + [KaraokeSignatureFX(kind, kind.dials.map(\.range.lowerBound)), KaraokeSignatureFX(kind, kind.dials.map(\.range.upperBound))]
    }

    private static func animation(_ effects: KaraokeSignatureFX...) -> KaraokeAnimation { KaraokeAnimation(signatures: effects) }

    /// Copies of the text: neither shapes nor events with the time of a syllable.
    private static func copies(_ events: [ScriptEvent]) -> [ScriptEvent] { events.filter { !$0.isShape && $0.text.contains("\\alpha&H") && !$0.text.contains("\\k") } }

    private static func angle(_ move: [Double]) -> Int { Int((atan2(move[1] - move[3], move[2] - move[0]) * 180 / .pi).rounded()) }

    // MARK: The catalog

    @Test("There are 45 effects in six groups, and every slider starts within its range") func catalog() {
        #expect(KaraokeSignatureFXKind.allCases.count == 45 && KaraokeSignatureCategory.allCases.allSatisfy { group in KaraokeSignatureFXKind.allCases.contains { $0.category == group } })
        for kind in KaraokeSignatureFXKind.allCases {
            let usual = KaraokeSignatureFX(kind)
            #expect(!kind.dials.isEmpty && usual.values == kind.dials.map(\.usual) && kind.dials.allSatisfy { $0.range.contains($0.usual) } && Set(kind.dials.map(\.role)).count == kind.dials.count, "\(kind)")
            #expect(usual.option == kind.options.first && usual.colors.count == kind.usualColors.count, "\(kind)")
        }
        // The guide of 19l already presses syllables down.
        #expect(KaraokeAnimation(fillEffect: .bouncingBallGuide, guideMotion: .init(pushesDown: true)).pushesDown && !KaraokeSignatureFXKind.allCases.contains { $0.rawValue.lowercased().contains("bounc") })
    }

    @Test("Values stay in their ranges, and an effect is there once") func ranges() {
        var fx = KaraokeSignatureFX(.ghostLaunchDirectional, [9_000, .nan], option: .vapor, colors: ["no color", "#123456"])
        #expect(fx.values == [80, 3, 450] && fx.option == .northEast && fx.colors == [""])
        fx.setValue(-5, at: 0)
        fx.setValue(3, at: 7)
        fx.setOption(.fourWays)
        fx.setOption(.water)
        fx.setColor("#ab12cd", at: 0)
        fx.setColor("{\\p1}", at: 0)
        #expect(fx.values == [12, 3, 450] && fx.option == .fourWays && fx.colors == ["#AB12CD"])
        #expect(KaraokeSignatureFX(.seesaw3D, icon: .crown).icon == nil && KaraokeSignatureFX(.emblemBannerFrame, icon: .crown).icon == .crown)

        var animation = KaraokeAnimation(signatures: [.init(.echoStrobeTrail), .init(.seesaw3D), .init(.echoStrobeTrail, [2])])
        #expect(animation.signatures.map(\.kind) == [.seesaw3D, .echoStrobeTrail] && animation[signature: .echoStrobeTrail]?.values.first == 2 && animation.effectCount == 2)
        animation[signature: .seesaw3D] = nil
        animation[signature: .cameraBeatPulse] = .init(.cameraBeatPulse)
        #expect(animation.signatures.map(\.kind) == [.cameraBeatPulse, .echoStrobeTrail] && !animation.splitsSyllables && !animation.isEmpty)
    }

    @Test("Everything comes back from a file, and what a file has too much of is left out") func storage() throws {
        func back(_ animation: KaraokeAnimation) throws -> KaraokeAnimation { try JSONDecoder().decode(KaraokeAnimation.self, from: JSONEncoder().encode(animation)) }
        for kind in KaraokeSignatureFXKind.allCases {
            for effect in Self.variants(kind) { #expect(try back(Self.animation(effect)) == Self.animation(effect), "\(kind)") }
        }
        // Nothing new in a file without them, and nothing missing in an old one.
        #expect(!String(decoding: try JSONEncoder().encode(KaraokeAnimation(beats: [.pop: .init()], gradient: .init(.sunset), choreography: .init())), as: UTF8.self)
            .contains(#/signatures|transition|pairedFX|isReversed|flowSeconds|isMotionSynced/#))
        let old = try JSONDecoder().decode(KaraokeAnimation.self, from: Data(#"{"beats":{"pop":{"intensity":1,"speed":1}}}"#.utf8))
        #expect(old == KaraokeAnimation(beats: [.pop: .init()]))
        let odd = try JSONDecoder().decode(KaraokeAnimation.self, from: Data(#"""
        {"signatures":[{"kind":"fromTheFuture","values":[1]},{"kind":"seesaw3D","values":[99,500],"option":"fromTheFuture"},7,{"kind":"syllableToMist","option":"ember","isOn":3}]}
        """#.utf8))
        #expect(odd.signatures == [.init(.seesaw3D, [40, 500]), .init(.syllableToMist, option: .ember)])
        #expect(try JSONDecoder().decode(KaraokeAnimation.self, from: Data(#"{"signatures":"none"}"#.utf8)) == .none)
    }

    // MARK: Every effect

    @Test("Every way to set an effect is a script that players read, and the same one each time", arguments: KaraokeSignatureFXKind.allCases)
    func scripts(_ kind: KaraokeSignatureFXKind) {
        for effect in Self.variants(kind) {
            for fill in Self.fills {
                let karaoke = Song.karaoke(Self.animation(effect), fill), script = Song.script(karaoke), events = Song.events(karaoke), name = "\(kind) \(effect.option.map(\.rawValue) ?? "") \(fill)"
                #expect(PlayerRules.problems(script, width: 1_920, height: 1_080) == [] && events.allSatisfy { Song.problems($0, end: 400) == [] }, "\(name): \(events.flatMap { Song.problems($0, end: 400) })")
                #expect(script == Song.script(karaoke), "\(name)")
                // All of it is still there, and it is not the plain line.
                #expect(events.map(\.letters).joined().contains("so") && events.map(\.text) != Song.events(Song.karaoke(.none, fill)).map(\.text), "\(name)")
            }
        }
    }

    @Test("A long line with a 3D effect or a copy, a gradient, particles and a transition stays below 5,000 events", arguments: KaraokeSignatureFXKind.allCases.prefix(11))
    func budgetOfFirst(_ kind: KaraokeSignatureFXKind) { budget(kind) }

    @Test("A long line with an impact or shapes, a gradient, particles and a transition stays below 5,000 events", arguments: KaraokeSignatureFXKind.allCases.dropFirst(11))
    func budgetOfLast(_ kind: KaraokeSignatureFXKind) { budget(kind) }

    private func budget(_ kind: KaraokeSignatureFXKind) {
        for effect in Self.variants(kind).suffix(1) {
            var karaoke = Song.karaoke(KaraokeAnimation(
                particles: .init(density: 1), gradient: .init(.sunset, mode: .diagonal, isUltra: true, flowSeconds: 1, isMotionSynced: true),
                choreography: .init(transition: .init(entry: .shatterReassembly, exit: .shatterReassembly)), signatures: [effect, .init(.ghostLaunchDirectional, option: .eightWays)]
            ), .k, lead: 20)
            karaoke.syllables = (0..<24).map { _ in .init(text: "ka", durationCs: 14) }
            let events = Song.events(karaoke, end: 4_800)
            #expect(events.count <= KaraokeAnimation.maxEventsPerLine && events.map(\.letters).joined().contains("ka"), "\(kind): \(events.count)")
        }
    }

    @Test("All 45 at once are a line that can be drawn") func everything() {
        let animation = KaraokeAnimation(signatures: KaraokeSignatureFXKind.allCases.map { KaraokeSignatureFX($0) })
        for fill in Self.fills {
            let karaoke = Song.karaoke(animation, fill), events = Song.events(karaoke)
            #expect(events.count <= KaraokeAnimation.maxEventsPerLine && events.allSatisfy { Song.problems($0, end: 400) == [] } && events.count { !$0.isShape } >= 21)
        }
    }

    // MARK: Depth and camera

    @Test("All parts of a line on a seesaw turn around its middle, and the two ends take turns") func seesaw() {
        for effect in [KaraokeSignatureFX(.seesaw3D), .init(.seesaw3D, [20, 400], option: .steadyBeat)] {
            let events = Song.events(Song.karaoke(KaraokeAnimation(beats: [.pop: .init()], signatures: [effect])))
            let origins = Set(events.flatMap { $0.numbers("org") }), turns = events.flatMap { $0.text.matches(of: /\\fry(-?[\d.]+)/).compactMap { Double($0.output.1) } }
            #expect(origins.count == 1 && turns.contains { $0 > 10 } && turns.contains { $0 < -10 } && turns.allSatisfy { abs($0) <= effect.values[0] })
            // Nobody moves before the line is sung.
            #expect(events.filter { $0.end <= 160 }.allSatisfy { !$0.text.contains("\\fry-") })
        }
        // Without anything else, all of it fits into one event.
        #expect(Song.events(Song.karaoke(Self.animation(.init(.seesaw3D)))).count == 1)
    }

    @Test("The camera beats once on each syllable, and harder on loud ones when it listens") func camera() {
        func peaks(_ effect: KaraokeSignatureFX, _ sound: KaraokeSoundEnvelope? = nil) -> [Double] {
            var karaoke = Song.karaoke(Self.animation(effect))
            karaoke.sound = sound
            let events = Song.events(karaoke)
            #expect(events.count == 1)
            return events[0].text.matches(of: /\\fscx([\d.]+)/).compactMap { Double($0.output.1) }.filter { $0 > 100 }
        }
        #expect(peaks(.init(.cameraBeatPulse)) == Array(repeating: 108, count: 7))
        let loud = peaks(.init(.cameraBeatPulse, isOn: true))
        #expect(loud.count == 7 && Set(loud).count > 1 && loud.allSatisfy { (103...115).contains($0) }, "\(loud)")
    }

    @Test("A syllable flips twice after it was sung, and is gone") func flips() {
        let events = Song.events(Song.karaoke(Self.animation(.init(.doubleFlipVanish720)), .k)), last = events.filter { $0.text.contains("\\frx720") }
        #expect(last.count == 7 && last.allSatisfy { $0.text.contains("\\fscx2\\fscy2") && $0.text.contains("\\alpha&HFF&") })
        #expect(Song.events(Song.karaoke(Self.animation(.init(.doubleFlipVanish720, [1], option: .aroundY)), .k)).count { $0.text.contains("\\fry360") } == 7)
        // Nothing is drawn of it for the rest of the line, also when a gradient cuts it into more events.
        let bands = Song.events(Song.karaoke(KaraokeAnimation(gradient: .init(.sunset, isMotionSynced: true), signatures: [.init(.doubleFlipVanish720)]), .k))
        #expect(bands.count > 50 && !bands.contains { $0.text.contains("\\an5\\pos") && $0.text.contains("\\alpha&HFF&\\4a&HFF&\\fscx2\\fscy2") })
    }

    @Test("Domino syllables turn one after the other, on the way in or out") func domino() {
        func starts(_ isOn: Bool) -> [Int] {
            Song.events(Song.karaoke(Self.animation(.init(.dominoWaveFlip, [60], isOn: isOn)), .k)).compactMap { event in
                guard let turn = event.text.firstMatch(of: isOn ? #/\\t\((\d+),\d+,[^()]*\\frx360/# : #/\\frx0.*\\t\((\d+),\d+,[^()]*\\frx360/#) else { return nil }
                return event.start * 10 + (Int(turn.output.1) ?? 0)
            }
        }
        for isOn in [false, true] {
            let starts = starts(isOn)
            #expect(starts.count == 7 && starts == starts.sorted() && Set(starts).count == 7, "\(isOn): \(starts)")
        }
    }

    // MARK: Copies

    @Test("Ghosts fly where they are sent", arguments: zip(
        [KaraokeSignatureOption.northEast, .northWest, .southEast, .southWest, .upAndDown, .fourWays, .eightWays],
        [[45], [135], [-45], [-135], [-90, 90], [-135, -45, 45, 135], [-135, -90, -45, 0, 45, 90, 135, 180]]
    ))
    func launch(_ option: KaraokeSignatureOption, _ angles: [Int]) {
        let copies = Self.copies(Song.events(Song.karaoke(Self.animation(.init(.ghostLaunchDirectional, [40, 6, 600], option: option)))))
        #expect(copies.count == 7 * angles.count, "\(copies.count)")
        let first = copies.filter { $0.letters.hasPrefix("so") }.flatMap { $0.numbers("move") }
        #expect(first.map(Self.angle).map { $0 == -180 ? 180 : $0 }.sorted() == angles, "\(first)")
        // 40 pixels of a 720p video are 60 here.
        #expect(first.allSatisfy { abs(hypot($0[2] - $0[0], $0[3] - $0[1]) - 60) < 0.3 } && copies.allSatisfy { $0.end - $0.start == 60 || $0.end == 400 })
    }

    @Test("A fan has three pastel colors from 8 to 10 o'clock, or from 7 to 11") func fan() {
        func fan(_ isWide: Bool, _ side: KaraokeSignatureOption) -> [ScriptEvent] {
            Self.copies(Song.events(Song.karaoke(Self.animation(.init(.chromaticFanSplit, option: side, isOn: isWide)), .k))).filter { $0.letters.hasPrefix("so") }
        }
        let narrow = fan(false, .left)
        #expect(zip(narrow, ["&H8C8CFF&", "&H9CFF9C&", "&HFFBA8C&"]).allSatisfy { $0.text.contains("\\1c\($1)\\3c\($1)") } && narrow.count == 3)
        #expect(narrow.flatMap { $0.numbers("move") }.map(Self.angle).map { ($0 + 360) % 360 } == [210, 180, 150])
        #expect(fan(true, .left).flatMap { $0.numbers("move") }.map(Self.angle).map { ($0 + 360) % 360 } == [240, 180, 120])
        #expect(fan(true, .right).flatMap { $0.numbers("move") }.map(Self.angle) == [-60, 0, 60])
    }

    @Test("Auras are single letters that leave the picture, and spirals take two ways") func letters() {
        for (option, isOut) in [(KaraokeSignatureOption.left, { (move: [Double]) in move[2] < 0 }), (.right, { $0[2] > 1_920 }), (.top, { $0[3] < 0 })] {
            let auras = Self.copies(Song.events(Song.karaoke(Self.animation(.init(.detachingLetterAuras, option: option))))).filter { $0.end < 400 }
            #expect(auras.count >= 6 && auras.allSatisfy { $0.letters.count == 1 && $0.numbers("move").allSatisfy(isOut) }, "\(option)")
            #expect(Set(auras.map { option == .top ? $0.numbers("move")[0][2] : $0.numbers("move")[0][3] }).count > 4)
        }
        let peel = Self.copies(Song.events(Song.karaoke(Self.animation(.init(.spiralVortexPeel))))).filter { $0.letters == "s" }.prefix(2)
        let ways = peel.flatMap { $0.numbers("move") }
        #expect(ways.count == 2 && ways[0][2] == ways[1][0] && ways[0][3] == ways[1][1] && peel.last?.text.contains("\\frz360") == true && peel.first?.end == peel.last?.start)
    }

    @Test("Echoes come 40 ms after each other, and a wake grows and sinks") func echoes() {
        let echoes = Self.copies(Song.events(Song.karaoke(Self.animation(.init(.echoStrobeTrail, [4]))))).filter { $0.letters.hasPrefix("so") }
        #expect(echoes.map(\.start) == [164, 168, 172, 176])
        let wake = Self.copies(Song.events(Song.karaoke(Self.animation(.init(.growingGlowWake, [150, 6, 20])))))
        #expect(wake.count == 7 && wake.allSatisfy { $0.layer == 0 && $0.text.contains("\\fscx150\\fscy150\\blur9") && $0.numbers("move").allSatisfy { $0[3] - $0[1] == 30 } })
        let floor = Self.copies(Song.events(Song.karaoke(Self.animation(.init(.mirrorFloorReflection)))))
        #expect(floor.count == 7 && floor.allSatisfy { $0.text.contains("\\frx180") && $0.start == 100 && $0.end == 400 })
    }

    // MARK: Outlines and impacts

    @Test("A letter has no inside until it is sung", arguments: [KaraokeTagStyle.k, .kf, .ko]) func hollow(_ fill: KaraokeTagStyle) {
        func parts(_ option: KaraokeSignatureOption) -> [ScriptEvent] { Song.events(Song.karaoke(Self.animation(.init(.hollowOutlineFill, [5], option: option)), fill)).filter { $0.letters.hasPrefix("ni") } }
        let stays = parts(.staysFilled), again = parts(.hollowAgain)
        #expect(stays.count == 3 && stays[0].text.contains("\\1a&HFF&") && !stays[0].text.contains("\\1a&H00&") && stays.allSatisfy { $0.text.contains("\\bord7.5") })
        // The rest of a sweep is open too.
        #expect(stays[1].text.contains("\\2a&HFF&") == (fill == .kf) && stays[1].text.contains(#/\\t\([\d,]+[^()]*\\1a&H00&/#) && !stays[2].text.contains("\\1a&HFF&"))
        #expect(again[2].text.contains("\\1a&HFF&"))
    }

    @Test("Rubber keeps its volume when it should, and what bursts leaves a faint text behind") func impacts() {
        func text(_ effect: KaraokeSignatureFX) -> [ScriptEvent] { Song.events(Song.karaoke(Self.animation(effect), .k)).filter { $0.letters.hasPrefix("ha") } }
        #expect(text(.init(.verticalRubberStretch, [200])).contains { $0.text.contains("\\fscx85\\fscy200") } && text(.init(.verticalRubberStretch, [200], isOn: false)).contains { $0.text.contains("\\fscx100\\fscy200") })
        let sling = text(.init(.slingshotDipBurst, [12, 220, 60]))
        #expect(sling.contains { $0.layer >= 2 && $0.text.contains("\\fscx220\\fscy220") } && sling.last { !$0.text.contains("\\fscx220") }?.text.contains("\\alpha&H66&") == true)
        let merge = text(.init(.rotatingMergeBackground, [200]))
        #expect(merge.contains { $0.layer >= 2 && $0.text.contains("\\frz180") && $0.text.contains("\\fscx200\\fscy200") && $0.text.contains("\\frz0\\fscx100\\fscy100") })
        let drop = Song.events(Song.karaoke(Self.animation(.init(.dropInCollisionExplode, [6])), .k)), flight = drop.first { !$0.isShape && $0.letters.hasPrefix("ha") && $0.numbers("move").contains { $0[1] < 500 } }
        #expect(drop.count(where: \.isShape) == 42 && flight?.end == drop.first { $0.letters.hasPrefix("ha") && $0.text.contains("\\k28") }?.start)
    }

    // MARK: Shapes

    @Test("Each kind of mist has a shape of its own, and each drive its colors") func themes() {
        func shapes(_ effect: KaraokeSignatureFX) -> [ScriptEvent] { Song.events(Song.karaoke(Self.animation(effect))).filter(\.isShape) }
        func drawing(_ event: ScriptEvent) -> String { event.letters }
        let mists = [KaraokeSignatureOption.vapor, .sakura, .frost, .ember, .starlight, .water].map { shapes(.init(.syllableToMist, option: $0)) }
        #expect(mists.allSatisfy { $0.count >= 7 && Set($0.map(drawing)).count == 1 } && Set(mists.compactMap { $0.first.map(drawing) }).count == 6)
        // What was sung is gone.
        #expect(Song.events(Song.karaoke(Self.animation(.init(.syllableToMist)))).filter { !$0.isShape && $0.letters.hasPrefix("so") }.last?.text.contains("\\alpha&HFF&") == true)
        #expect(shapes(.init(.driveParticleSurge)).contains { $0.text.contains("\\1c&HA0F53C&") } && shapes(.init(.driveParticleSurge, option: .crimsonDrive)).contains { $0.text.contains("\\1c&H2E4AFF&") })
        #expect(shapes(.init(.driveParticleSurge, option: .ownColor, colors: ["#010203"])).contains { $0.text.contains("\\1c&H030201&") })
        let ways = shapes(.init(.driveParticleSurge)).flatMap { $0.numbers("move") }
        #expect(ways.contains { $0[3] < $0[1] - 20 } && ways.contains { $0[3] > $0[1] + 20 })
        #expect(shapes(.init(.windSweptStardust)).flatMap { $0.numbers("move") }.allSatisfy { $0[2] < $0[0] })
    }

    @Test("A frame has two bars, a crest on one side, and beads that come one by one") func banner() {
        func shapes(_ effect: KaraokeSignatureFX) -> [ScriptEvent] { Song.events(Song.karaoke(Self.animation(effect))).filter(\.isShape) }
        let plain = shapes(.init(.emblemBannerFrame, isOn: false, icon: .crown)), beads = shapes(.init(.emblemBannerFrame, isOn: true, icon: .crown))
        #expect(plain.count == 2 + CompositeVectorIcon.crown.layers.count && plain.count { $0.text.contains("\\fscx0\\fscy") } == 2)
        #expect(beads.count > plain.count + 8 && Set(beads.map(\.start)).count > 6)
        func side(_ option: KaraokeSignatureOption) -> Double { shapes(.init(.emblemBannerFrame, option: option, isOn: false)).last?.numbers("pos").first?.first ?? 0 }
        #expect(side(.left) < 960 && side(.right) > 960 && abs(side(.left) + side(.right) - 1_920) < 1)
    }

    @Test("Effects that follow the sound stay within their sliders") func reactive() {
        let animation = KaraokeAnimation(audioReactive: .init(), signatures: [.init(.microJitterPop, [190]), .init(.windSweptStardust), .init(.growingGlowWake)])
        #expect(animation.reactiveTargets == [.pop, .particles, .glow])
        let loud = animation.scaled(by: 1.75, [.pop]), quiet = animation.scaled(by: 0.5, [.pop, .particles])
        #expect(loud[signature: .microJitterPop]?.values[0] == 200 && loud[signature: .windSweptStardust] == animation[signature: .windSweptStardust])
        #expect(quiet[signature: .microJitterPop]?.values[0] == 145 && quiet[signature: .windSweptStardust]?.values[0] == 30)
    }

    // MARK: Presets

    @Test("More than 260 presets, and every new one has a name of its own that belongs to nobody else") func names() {
        let categories = KaraokePresetCategory.signatures, presets = categories.flatMap(\.presets)
        #expect(categories.count == 5 && categories.allSatisfy { $0.presets.count >= 8 } && presets.count == 63 && KaraokeAnimationPreset.curated.count == 539)
        #expect(Set(KaraokeAnimationPreset.builtIn.map(\.name)).count == KaraokeAnimationPreset.builtIn.count && Set(KaraokeAnimationPreset.curated.map(\.animation)).count == 539)
        for name in presets.map(\.name) + categories.map(\.title) { #expect(OwnedWords.found(in: name) == [], "\(name)") }
        // The original shelves still cover every 19n effect, transition and handoff.
        #expect(Set(presets.flatMap(\.animation.signatures).map(\.kind)) == Set(KaraokeSignatureFXKind.allCases.prefix(22)))
        #expect(KaraokePresetCategory.fullTurnDrops.presets.contains { $0.animation[signature: .rotateDown360] != nil })
        let transitions = presets.compactMap(\.animation.choreography?.transition)
        #expect(Set(transitions.compactMap(\.entryTransition)) == Set(KaraokeWholeLineTransition.allCases.prefix(7)) && Set(transitions.map(\.handoffMode)) == Set(KaraokeLineHandoffMode.allCases.prefix(3)))
        #expect(Set(transitions.filter { $0.handoffMode == .knockOff }.map(\.knockOffPhysics)) == Set(KaraokeKnockOffPhysics.allCases))
    }

    @Test("Every new preset keeps the rules of mpv and IINA at 720, 1080 and 2160 lines", arguments: KaraokePresetCategory.signatures)
    func players(_ category: KaraokePresetCategory) throws {
        for preset in category.presets {
            for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
                for style in [KaraokeStyle(), KaraokeStyle.presets[1]] {
                    let script = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf, style: style), width: width, height: height)
                    #expect(PlayerRules.problems(script, width: width, height: height) == [], "\(preset.name)")
                }
            }
            let sample = KaraokePreviewSample(preset)
            #expect(PlayerRules.problems(sample.script, width: 1_280, height: 720) == [] && sample.script == KaraokePreviewSample(preset).script, "\(preset.name)")
            let back = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset))).presets.first
            #expect(back?.animation == preset.animation && back?.name == preset.name && back?.fill == preset.fill, "\(preset.name)")
        }
    }
}
