import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// What the tests of 19r share: a guide with a flat edge, so where it touches is known without its hitbox.
private enum Bounce {
    /// 100 units of an icon are 10 pixels of a 720p video, so this one ends 10 pixels below its middle.
    static let block = CompositeVectorIcon(name: "Block", layers: [CompositeVectorIcon.Layer(drawing: "m -100 -100 l 100 -100 100 100 -100 100", colorHex: "#FF0000", opacity: 1)].compactMap(\.self))

    static func animation(_ impact: KaraokeBounceImpact = .none, seed: Int = 0, change: (inout KaraokeGuideMotion) -> Void = { _ in }) -> KaraokeAnimation {
        var motion = KaraokeGuideMotion(impact: impact)
        change(&motion)
        return KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: block, guideMotion: motion, variation: seed == 0 ? nil : KaraokeEffectVariation(seed: UInt64(seed)))
    }

    /// What is only in the line with the impact. The rest may have moved up to make room for it (21i).
    static func added(_ events: [ScriptEvent], to before: [ScriptEvent]) -> [ScriptEvent] {
        var rest = before
        return events.filter { event in
            guard let place = rest.firstIndex(where: { ($0.start, $0.end, $0.style, $0.text) == (event.start, event.end, event.style, event.text) }) else { return true }
            rest.remove(at: place)
            return false
        }
    }

    static func sparks(_ impact: KaraokeBounceImpact, seed: Int = 0, height: Int = 720) -> [ScriptEvent] {
        func events(_ impact: KaraokeBounceImpact) -> [ScriptEvent] { Song.events(Song.karaoke(animation(impact, seed: seed)), width: height * 16 / 9, height: height) }
        return added(events(impact), to: events(.none))
    }

    static func place(_ event: ScriptEvent) -> CGPoint? { (event.numbers("move") + event.numbers("pos")).first.map { CGPoint(x: $0[0], y: $0[1]) } }
    static func drawing(_ event: ScriptEvent) -> Substring? { event.text.firstMatch(of: /\\p1\}([^{]*)\{/)?.output.1 }
    static func color(_ event: ScriptEvent) -> Substring? { event.text.firstMatch(of: /\\1c(&H[0-9A-F]{6}&)/)?.output.1 }

    /// When the seven syllables of `Song.karaoke` start, in hundredths of a second.
    static let landings = (0..<7).map { 160 + 28 * $0 }

    static func long(_ animation: KaraokeAnimation, count: Int = 24) -> CueKaraoke {
        CueKaraoke(leadCs: 30, syllables: (0..<count).map { .init(text: "la\($0) ", durationCs: 288 / count) }, tagStyle: .kf, style: KaraokeStyle().animated(animation))
    }
}

// MARK: - 1. Impacts

@Suite("19r Bounce impacts")
struct KaraokeBounceImpactTests {
    @Test("There are 25 in four families, with names of their own that belong to nobody else") func catalog() {
        let kinds = KaraokeBounceImpactKind.activeCases
        #expect(kinds.count == 25 && KaraokeBounceImpactFamily.allCases.map(\.impacts.count).reduce(0, +) == 25 && KaraokeBounceImpactFamily.allCases.count == 4)
        #expect(Set(kinds.map(\.title)).count == 25 && Set(kinds.map(\.help)).count == 25)
        for kind in kinds {
            #expect(!kind.decks.isEmpty && ASSExporter.assColorCode(fromHex: kind.usualColorHex) != nil && OwnedWords.found(in: kind.title + " " + kind.help) == [], "\(kind)")
        }
        #expect(!KaraokeBounceImpactKind.none.isActiveForTests && KaraokeBounceImpactKind.none.family == nil)
    }

    @Test("Each one starts where the paint of the guide touches the ink, at every size", arguments: KaraokeBounceImpactKind.activeCases)
    func contact(_ kind: KaraokeBounceImpactKind) throws {
        // These fly out around the point, and nothing stays in it.
        let onlyFlies: Set<KaraokeBounceImpactKind> = [.sakuraScatter, .smokePoof, .fallingFeathers, .leafGust, .glitterSpray, .confettiCannon, .noteBurst, .pawStamp]
        for height in [720, 1_080, 2_160] {
            let unit = Double(height) / 720, before = Song.events(Song.karaoke(Bounce.animation()), width: height * 16 / 9, height: height), sparks = Bounce.sparks(KaraokeBounceImpact(kind), height: height)
            #expect(sparks == Bounce.sparks(KaraokeBounceImpact(kind), height: height))
            for event in sparks { #expect(event.isShape && Song.problems(event, end: 400) == [] && PlayerRules.problems(event) == [], "\(kind): \(event)") }
            let text = try #require(before.first { !$0.isShape }).layer, guide = try #require(before.first { $0.isShape }).layer
            #expect(guide == text + 2)
            // 21i: behind the text, but for the two strokes of a blade that cross it.
            let front = sparks.filter { $0.layer != KaraokeLayerOrder.particles }
            #expect(front.count == (kind == .mangaCrossGlint ? 2 * Bounce.landings.count : 0) && front.allSatisfy { $0.layer > KaraokeLayerOrder.particles + 1 }, "\(kind): \(front.map(\.layer))")
            for start in Bounce.landings {
                let lands = try #require(before.first { $0.isShape && $0.start == start }.flatMap(Bounce.place)), contact = CGPoint(x: lands.x, y: lands.y + 10 * unit)
                let ways = sparks.filter { $0.start == start }.compactMap(Bounce.place).map { hypot($0.x - contact.x, $0.y - contact.y) / unit }
                #expect((1...KaraokeParticleLayer.maxPerSyllable).contains(ways.count) && ways.allSatisfy { $0 < 15 }, "\(kind) at \(start): \(ways)")
                if !onlyFlies.contains(kind) { #expect(ways.contains { $0 < 0.2 }, "\(kind) at \(start): \(ways)") }
            }
        }
    }

    @Test("Beside a column they start at the right edge of the ink", arguments: [KaraokeBounceImpactKind.shockwaveRing, .miniFireball, .waterSplash, .heartPop]) func column(_ kind: KaraokeBounceImpactKind) throws {
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 4_000, text: "そらに", romaji: "sora ni", translation: "", syllables: [("そ", "so"), ("ら", "ra"), ("に", "ni")].map {
            KaraokeSyllable(text: $0.0, romaji: $0.1, durationCs: 100)
        })
        func events(_ impact: KaraokeBounceImpact) -> [ScriptEvent] {
            var config = KaraokeRenderConfig()
            (config.layout, config.tagStyle, config.animation) = (.verticalLeft, .kf, Bounce.animation(impact))
            return KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        }
        let before = events(.none), sparks = Bounce.added(events(KaraokeBounceImpact(kind)), to: before)
        for start in [100, 200, 300] {
            // The guide of a column is to its right, and the one of a line in the same script above it.
            let lands = before.filter { $0.isShape && $0.start == start }.compactMap(Bounce.place), own = sparks.filter { $0.start == start }.compactMap(Bounce.place)
            #expect(!lands.isEmpty && !own.isEmpty)
            for land in lands {
                // In a script for 1080p
                let edges = [CGPoint(x: land.x - 15, y: land.y), CGPoint(x: land.x, y: land.y + 15)].map { edge in own.map { hypot($0.x - edge.x, $0.y - edge.y) }.min() ?? .infinity }
                #expect(edges.contains { $0 < 0.5 }, "\(kind) at \(start): \(land), \(own)")
            }
        }
        #expect(sparks.allSatisfy { PlayerRules.problems($0) == [] })
    }

    @Test("Two landings in a row never have the same shape, and a line is always the same", arguments: KaraokeBounceImpactKind.activeCases.filter { $0 != .rippleRings })
    func repeats(_ kind: KaraokeBounceImpactKind) throws {
        // Circles are no silhouettes of a deck.
        let circle = Bounce.sparks(KaraokeBounceImpact(.rippleRings)).compactMap(Bounce.drawing).first
        var scripts: Set<[String]> = []
        for seed in [0, 3, 11, 42] {
            let sparks = Bounce.sparks(KaraokeBounceImpact(kind), seed: seed)
            #expect(sparks == Bounce.sparks(KaraokeBounceImpact(kind), seed: seed))
            scripts.insert(sparks.map(\.text))
            let shown = Bounce.landings.map { start in sparks.filter { $0.start == start }.compactMap(Bounce.drawing).filter { $0 != circle } }
            for (one, next) in zip(shown, shown.dropFirst()) { #expect(!one.isEmpty && one.first != next.first && one != next, "\(kind), seed \(seed)") }
        }
        #expect(scripts.count > 1, "Shuffle changes nothing")
    }

    // MARK: Trigger

    private func struck(_ karaoke: (KaraokeAnimation) -> CueKaraoke, _ trigger: KaraokeBounceImpactTrigger, at starts: [Int]) -> [Int] {
        func events(_ impact: KaraokeBounceImpact) -> [ScriptEvent] { Song.events(karaoke(Bounce.animation(impact))) }
        let sparks = Bounce.added(events(KaraokeBounceImpact(.heartPop, trigger: trigger)), to: events(.none))
        return starts.indices.filter { place in sparks.contains { $0.start == starts[place] } }
    }

    @Test("Held syllables are the long ones of a line, and every syllable is every one") func held() {
        let lengths = [20, 20, 60, 20, 45, 20, 70], starts = lengths.indices.map { 110 + lengths[..<$0].reduce(0, +) }
        func line(_ animation: KaraokeAnimation) -> CueKaraoke {
            CueKaraoke(leadCs: 10, syllables: lengths.map { .init(text: "na ", durationCs: $0) }, tagStyle: .kf, style: KaraokeStyle().animated(animation))
        }
        #expect(struck(line, .everySyllable, at: starts) == Array(0..<7) && struck(line, .heldSyllables, at: starts) == [2, 4, 6])
        // Without a long one there is no impact, and a slow song has more of them.
        #expect(struck({ Song.karaoke($0) }, .heldSyllables, at: Bounce.landings) == [])
        #expect(KaraokeBounceImpactTrigger.isHeld(50, median: 50) && !KaraokeBounceImpactTrigger.isHeld(27, median: 10) && KaraokeBounceImpactTrigger.isHeld(30, median: 20) && !KaraokeBounceImpactTrigger.isHeld(30, median: 24))
    }

    @Test("Beat peaks follow the sound of the line, and an example curve without it") func peaks() {
        let accents = (0..<150).map { step in [1, 3, 5].contains { (0..<200).contains(step * 20 - (600 + 280 * $0)) } ? 1.0 : 0 }, sound = KaraokeSoundEnvelope(startMs: 0, loudness: accents.map { 0.4 + 0.5 * $0 }, accents: accents)
        func line(_ animation: KaraokeAnimation) -> CueKaraoke {
            var karaoke = Song.karaoke(animation)
            karaoke.sound = sound
            return karaoke
        }
        #expect(struck(line, .beatPeaks, at: Bounce.landings) == [1, 3, 5] && struck(line, .everySyllable, at: Bounce.landings) == Array(0..<7))
        let example = struck({ Song.karaoke($0) }, .beatPeaks, at: Bounce.landings)
        #expect(!example.isEmpty && example == struck({ Song.karaoke($0) }, .beatPeaks, at: Bounce.landings))
        #expect(Bounce.animation(KaraokeBounceImpact(.heartPop, trigger: .beatPeaks)).needsSound && !Bounce.animation(KaraokeBounceImpact(.heartPop)).needsSound)
        #expect(KaraokeBounceImpactTrigger.peaks([]) == [])
    }

    // MARK: Colors and size

    @Test("The four color modes") func colors() throws {
        func main(_ mode: KaraokeBounceImpactColorMode, _ hex: String = "") -> [Substring] {
            let sparks = Bounce.sparks(KaraokeBounceImpact(.heartPop, colorMode: mode, accentHex: hex))
            return Bounce.landings.compactMap { start in sparks.first { $0.start == start }.flatMap(Bounce.color) }
        }
        func all(_ hex: String) throws -> [Substring] {
            let code = try #require(ASSExporter.assColorCode(fromHex: hex))
            return Array(repeating: Substring(code), count: 7)
        }
        #expect(try main(.matchGuide) == all("#FF0000"))
        #expect(try main(.matchSyllable) == all(KaraokeStyle().primaryHex))
        #expect(try main(.customAccent, "#12AB34") == all("#12AB34") && main(.customAccent) == all(KaraokeBounceImpactKind.heartPop.usualColorHex) && main(.customAccent, "red}") == main(.customAccent))
        #expect(Set(main(.rainbowCycle)).count == 7)
        // A dark guide sets off the color that can be seen.
        let cat = try #require(CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat Silhouette" }?.signalColorHex), color = try #require(CharacterDialogueStyleOverride.parseColor(cat))
        #expect(max(color.red, color.green, color.blue) > 120, "\(cat)")
    }

    @Test("A stronger impact is larger and has more shapes") func intensity() throws {
        func wide(_ events: [ScriptEvent]) -> Double { events.compactMap { $0.text.firstMatch(of: /\\fscx([\d.]+)/).flatMap { Double($0.output.1) } }.reduce(0, +) }
        for kind in KaraokeBounceImpactKind.activeCases {
            let steps = KaraokeBounceImpactIntensity.allCases.map { Bounce.sparks(KaraokeBounceImpact(kind, intensity: $0)) }
            #expect(steps.count == 3 && steps[0].count <= steps[1].count && steps[1].count <= steps[2].count, "\(kind)")
            #expect(wide(steps[0]) < wide(steps[1]) && wide(steps[1]) < wide(steps[2]), "\(kind)")
        }
    }

    // MARK: The budget

    @Test("With a guide track, a full line and everything else it stays within 5,000 events", arguments: Array(KaraokeBounceImpactKind.activeCases.enumerated()).map { ($0.offset, $0.element) })
    func budget(_ place: Int, _ kind: KaraokeBounceImpactKind) throws {
        let tracks = KaraokeGuideTrackKind.activeCases, icon = try #require(CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat" })
        for track in [tracks[place % tracks.count], tracks[(place + 7) % tracks.count]] {
            var animation = Bounce.animation(KaraokeBounceImpact(kind, colorMode: .rainbowCycle, intensity: .dramatic)) {
                ($0.squashes, $0.flashes, $0.wobbles, $0.pushesDown, $0.trackKind) = (true, true, true, true, track)
            }.varied
            animation.guideIcon = icon
            (animation.beats, animation.signatures) = ([.pop: KaraokeEffectAmount(), .glow: KaraokeEffectAmount()], [KaraokeSignatureFX(.rotateDown360)])
            for karaoke in [Song.karaoke(animation), Bounce.long(animation), Bounce.long(animation, count: 48)] {
                let script = Song.script(karaoke), events = Song.events(karaoke)
                #expect(PlayerRules.problems(script, width: 1_920, height: 1_080) == [], "\(kind) on \(track), \(karaoke.syllables.count) syllables")
                #expect(events.count <= KaraokeAnimation.maxEventsPerLine && events.count(where: \.isShape) <= KaraokeAnimation.maxEventsPerLine, "\(kind) on \(track): \(events.count)")
                #expect(Set(events.map(\.letters)).isDisjoint(with: ["nan"]) && events.allSatisfy { Song.problems($0, end: 400) == [] })
            }
            // On a usual line all three can be seen: the track, the guide and the impact.
            let usual = Song.events(Song.karaoke(animation))
            animation.setBounceImpact(.none)
            #expect(Bounce.added(usual, to: Song.events(Song.karaoke(animation))).count(where: \.isShape) >= 7, "\(kind) on \(track)")
        }
    }

    // MARK: Files of before

    @Test("A guide without them is byte for byte the one of before, and a file keeps all of them") func storage() throws {
        func read(_ json: String) throws -> KaraokeGuideMotion { try JSONDecoder().decode(KaraokeGuideMotion.self, from: Data(json.utf8)) }
        let old = try read(#"{"squashes":true,"spins":false,"flashes":false,"wobbles":false,"pushesDown":false,"opticalHitboxEnabled":true,"trackKind":"cometRibbon"}"#)
        #expect(old.impact == .none && old.flutterDrop == nil && !old.impact.isActive)
        let written = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        #expect(!written.contains("impact") && !written.contains("flutterDrop"))
        // What another version may have written
        for json in [#"{"impact":{"kind":"laterOne","trigger":"everySyllable"}}"#, #"{"impact":7}"#, #"{"impact":{}}"#, #"{"flutterDrop":3}"#] { #expect(try !read(json).impact.isActive, "\(json)") }
        let partly = try read(##"{"impact":{"kind":"heartPop","trigger":"later","colorMode":5,"accentHex":"#12}\\pos","intensity":"loud"}}"##).impact
        #expect(partly == KaraokeBounceImpact(.heartPop))
        #expect(try read(#"{"flutterDrop":{"flight":"later"}}"#).flutterDrop == KaraokeFlutterDrop() && read(#"{"flutterDrop":{"flight":"trailingSwarm","scattersSyllables":true}}"#).flutterDrop == KaraokeFlutterDrop(.trailingSwarm, scattersSyllables: true))
        let new = KaraokeGuideMotion(impact: KaraokeBounceImpact(.frostShatter, trigger: .beatPeaks, colorMode: .customAccent, accentHex: "#A0B0C0", intensity: .dramatic), flutterDrop: KaraokeFlutterDrop(.trailingSwarm))
        #expect(try JSONDecoder().decode(KaraokeGuideMotion.self, from: JSONEncoder().encode(new)) == new)
        // Taken away again, nothing of it is left.
        var animation = KaraokeAnimation(fillEffect: .bouncingBallGuide)
        animation.setBounceImpact(.heartPop)
        #expect(animation.bounceImpact?.kind == .heartPop)
        animation.setBounceImpact(.none)
        #expect(animation == KaraokeAnimation(fillEffect: .bouncingBallGuide) && animation.guideMotion == nil)
        // An impact needs its guide.
        #expect(KaraokeAnimation(guideMotion: KaraokeGuideMotion(impact: KaraokeBounceImpact(.heartPop))).bounceImpact == nil)
    }
}

extension KaraokeBounceImpactKind { fileprivate var isActiveForTests: Bool { Self.activeCases.contains(self) } }

// MARK: - 2. The butterfly

@Suite("19r Butterfly Flutter-Drop")
struct KaraokeFlutterDropTests {
    private func animation(_ flutter: KaraokeFlutterDrop, change: (inout KaraokeGuideMotion) -> Void = { _ in }) -> KaraokeAnimation {
        var animation = KaraokeAnimation(fillEffect: .bouncingBallGuide), motion = KaraokeGuideMotion(flutterDrop: flutter)
        change(&motion)
        (animation.guideIcon, animation.guideMotion) = (CompositeVectorIcon.luminousButterfly, motion)
        return animation
    }

    /// How wide it is at the start and after each change.
    private func widths(_ event: ScriptEvent) -> [Double] { event.text.matches(of: /\\fscx([\d.]+)/).compactMap { Double($0.output.1) } }
    private func angles(_ event: ScriptEvent) -> [Double] { event.text.matches(of: /\\frz(-?[\d.]+)/).compactMap { Double($0.output.1) } }
    private func guide(_ events: [ScriptEvent]) -> [ScriptEvent] { events.filter { event in event.isShape && event.layer == events.map(\.layer).max() } }

    @Test("Its wings close to 45% and open again on every hop, and its body stays as wide as it is") func wings() throws {
        let events = guide(Song.events(Song.karaoke(animation(KaraokeFlutterDrop())))), icon = try #require(CompositeVectorIcon.luminousButterfly)
        let wings = events.filter { Set(widths($0)).count > 1 }, open = try #require(wings.flatMap(widths).max()), closed = try #require(wings.flatMap(widths).min())
        #expect(abs(closed / open - 0.45) < 0.02 && !wings.isEmpty)
        let body = try #require(icon.layers.firstIndex { $0.partLabel == "Body" }), drawing = try #require(icon.inks(limit: icon.layers.count).indices.contains(body) ? icon.inks(limit: icon.layers.count)[body].drawing : nil)
        let still = events.filter { $0.text.contains(drawing) }
        #expect(!still.isEmpty && still.allSatisfy { Set(widths($0)).count == 1 }, "The body does not flap")
        // On every hop, and open again as it lands.
        for (start, next) in zip(Bounce.landings, Bounce.landings.dropFirst()) {
            let hop = wings.filter { $0.start >= start && $0.end <= next }
            #expect(hop.contains { widths($0).contains { abs($0 / open - 0.45) < 0.02 } }, "\(start)")
            let lands = hop.filter { $0.end == next }
            #expect(!lands.isEmpty && lands.allSatisfy { abs(widths($0).last! / open - 1) < 0.02 }, "\(start)")
        }
        // Whole beats for any way.
        for ms in [80, 130, 280, 555, 2_000] {
            let beat = KaraokeFlutterDrop.flaps(over: ms, in: 0..<ms)
            #expect(beat.first == 1 && beat.changes.last?.share == 1 && beat.changes.last?.to == ms && beat.changes.contains { $0.share == 0.45 } && zip(beat.changes, beat.changes.dropFirst()).allSatisfy { $0.to == $1.from }, "\(ms)")
        }
    }

    @Test("It flies in arcs, leans into them and lands level and with its paint on the ink", arguments: [false, true]) func arcs(_ pushes: Bool) throws {
        let own = animation(KaraokeFlutterDrop()) { $0.pushesDown = pushes }, karaoke = Song.karaoke(own), events = guide(Song.events(karaoke, width: 1_280, height: 720))
        for (start, next) in zip(Bounce.landings, Bounce.landings.dropFirst()) {
            let legs = events.filter { $0.start >= start && $0.end <= next && $0.end > $0.start }, moves = legs.compactMap { event in event.numbers("move").first.map { (event, $0) } }
            let from = try #require(moves.filter { $0.0.start == start }.first?.1), to = try #require(moves.filter { $0.0.end == next }.last?.1)
            // Up and down again, over the way between both landings.
            #expect((moves.map { min($0.1[1], $0.1[3]) }.min() ?? .infinity) < min(from[1], to[3]) - 10, "\(start)")
            let leans = legs.flatMap(angles)
            #expect((leans.map(abs).max() ?? 0) > 8 && leans.allSatisfy { abs($0) <= 13 } && legs.filter { $0.end == next }.allSatisfy { angles($0).last == 0 }, "\(leans)")
        }
        // Where it lands does not depend on how it gets there.
        var hops = own
        hops.guideMotion?.flutterDrop = nil
        hops.guideMotion?.squashes = true
        let other = guide(Song.events(Song.karaoke(hops), width: 1_280, height: 720))
        for start in Bounce.landings {
            let here = try #require(events.first { $0.start == start }.flatMap(Bounce.place)), there = try #require(other.first { $0.start == start }.flatMap(Bounce.place))
            #expect(abs(here.x - there.x) < 0.11 && abs(here.y - there.y) < 0.11, "\(here), \(there)")
        }
        #expect(PlayerRules.problems(Song.script(karaoke), width: 1_920, height: 1_080) == [] && Song.script(karaoke) == Song.script(karaoke))
    }

    @Test("Two smaller ones follow in a swarm, later and never on a letter") func swarm() throws {
        let single = guide(Song.events(Song.karaoke(animation(KaraokeFlutterDrop())))), all = Song.events(Song.karaoke(animation(KaraokeFlutterDrop(.trailingSwarm)))), swarm = guide(all)
        let sizes = Set(swarm.compactMap { event in event.text.firstMatch(of: /\\fscy([\d.]+)/).flatMap { Double($0.output.1) } }).sorted(by: >), whole = try #require(sizes.first)
        #expect(Set(sizes.map { ($0 / whole * 100).rounded() }).isSuperset(of: [100, 72, 54]), "\(sizes)")
        #expect(Set(single.compactMap { event in event.text.firstMatch(of: /\\fscy([\d.]+)/)?.output.1 }).count == 1)
        #expect(all.count <= KaraokeAnimation.maxEventsPerLine && all.count(where: \.isShape) <= KaraokeAnimation.maxEventsPerLine)
        #expect(all.allSatisfy { Song.problems($0, end: 400) == [] && PlayerRules.problems($0) == [] })
        // A very full line has fewer of them, or none.
        for count in [24, 48] { #expect(PlayerRules.problems(Song.script(Bounce.long(animation(KaraokeFlutterDrop(.trailingSwarm, scattersSyllables: true)), count: count)), width: 1_920, height: 1_080) == []) }
    }

    @Test("Sung letters come off, tumble down to the left and leave pollen that goes out") func scatter() throws {
        let events = Song.events(Song.karaoke(animation(KaraokeFlutterDrop(scattersSyllables: true))), width: 1_280, height: 720)
        // The last piece of the way of each letter is down and to the left, turning and fading.
        let falls = events.filter { event in !event.isShape && event.numbers("move").contains { $0[2] < $0[0] - 10 && $0[3] > $0[1] + 10 } && !angles(event).isEmpty && event.text.contains("\\alpha") }
        #expect(falls.map(\.letters).joined() == "soranisakuhana", "\(falls.map(\.letters))")
        for (syllable, letters) in zip([0, 1, 2, 3, 4, 5, 6], ["s", "r", "n", "s", "k", "h", "n"]) {
            let first = try #require(falls.first { $0.letters == letters && $0.start >= Bounce.landings[syllable] })
            #expect(first.start >= Bounce.landings[syllable] + 14, "\(letters) leaves before it was sung")
        }
        let pollen = events.filter { $0.isShape && $0.layer == KaraokeLayerOrder.particles }
        #expect(pollen.count >= 14 && pollen.allSatisfy { event in event.text.contains("\\fad(") && event.numbers("move").contains { $0[2] < $0[0] && $0[3] > $0[1] } })
        // With letters that were knocked off already there is nothing to scatter.
        var both = animation(KaraokeFlutterDrop(scattersSyllables: true))
        both.popOff = KaraokeAnimationPreset.curated.lazy.compactMap(\.animation.popOff).first { $0.structure == .detachOnly }
        #expect(both.popOff != nil && !both.scattersSyllables && both.detachesSyllables)
        (both.popOff, both.hasGuide) = (nil, false)
        #expect(!both.scattersSyllables)
    }

    @Test("It gets the butterfly, a choice of another icon stays, and off is off") func turnedOn() throws {
        var animation = KaraokeAnimation(fillEffect: .bouncingBallGuide)
        animation.setFlutterDrop(KaraokeFlutterDrop())
        #expect(animation.guideIcon == CompositeVectorIcon.luminousButterfly && animation.guideMotion?.flutterDrop == KaraokeFlutterDrop())
        animation.guideIcon = .catPaw
        animation.setFlutterDrop(KaraokeFlutterDrop(.trailingSwarm))
        #expect(animation.guideIcon == .catPaw)
        animation.setFlutterDrop(nil)
        #expect(animation.guideMotion?.flutterDrop == nil && animation.guideIcon == .catPaw)
    }
}

// MARK: - 3. Full turns

@Suite("19r 360° Rotate-Down")
struct KaraokeRotateDownTests {
    private struct Turn { var letters: String, start: Int, tag: String, degrees: Double, accel: Double }

    /// Each change of an angle, with its start in milliseconds of the video.
    private func turns(_ events: [ScriptEvent]) -> [Turn] {
        events.filter { !$0.isShape }.flatMap { event in
            PlayerRules.changes(event.text).flatMap { change -> [Turn] in
                guard let head = change.firstMatch(of: /^(\d+),(\d+),(?:([\d.]+),)?/), let start = Int(head.output.1) else { return [] }
                return change.matches(of: /\\(frz|frx)(-?[\d.]+)/).map { Turn(letters: event.letters, start: event.start * 10 + start, tag: String($0.output.1), degrees: Double($0.output.2) ?? 0, accel: head.output.3.flatMap { Double($0) } ?? 1) }
            }
        }
    }

    private func events(_ option: KaraokeSignatureOption, isOn: Bool = false, end: Int = 4_000) -> [ScriptEvent] {
        Song.events(Song.karaoke(KaraokeAnimation(signatures: [KaraokeSignatureFX(.rotateDown360, option: option, isOn: isOn)])), end: end, width: 1_280, height: 720)
    }

    @Test("The effect of a syllable has four ways, and falls as if it had weight") func options() {
        #expect(KaraokeSignatureFXKind.rotateDown360.options == [.cartwheel, .somersault, .spiralDrift, .afterLine] && KaraokeRotateDown.gravity == 1.8 && EasingCurve.gravity.accel == 1.8)
        // The shapes of the other effects are dealt by their places, so new ones go last.
        #expect(KaraokeSignatureFXKind.allCases.firstIndex(of: .rotateDown360) == 22)
    }

    @Test("A syllable turns once around while it falls, after it was sung", arguments: [KaraokeSignatureOption.cartwheel, .spiralDrift, .afterLine, .somersault]) func syllable(_ option: KaraokeSignatureOption) throws {
        try syllable(option, end: 4_000)
        // With a second and a half after the last syllable
        try syllable(option, end: 5_000)
        // Without any time after it, all of it still happens before the line is over.
        let tight = events(option, end: 3_560)
        #expect(tight.allSatisfy { Song.problems($0, end: 356) == [] } && self.turns(tight).contains { abs($0.degrees) == 360 })
    }

    private func syllable(_ option: KaraokeSignatureOption, end: Int) throws {
        let all = events(option, end: end), turns = turns(all), tag = option == .somersault ? "frx" : "frz"
        #expect(PlayerRules.problems(Song.script(Song.karaoke(KaraokeAnimation(signatures: [KaraokeSignatureFX(.rotateDown360, option: option)]))), width: 1_920, height: 1_080) == [])
        #expect(all.allSatisfy { Song.problems($0, end: end / 10) == [] } && !turns.isEmpty && turns.allSatisfy { $0.tag == tag })
        #expect(turns.contains { $0.accel == 1.8 } && turns.map(\.degrees).min() == -360, "With the clock: \(turns.map(\.degrees))")
        #expect(self.turns(events(option, isOn: true, end: end)).map(\.degrees).max() == 360, "Against the clock")
        // Each syllable once, and down on the screen.
        let words = ["so", "ra ", "ni ", "sa", "ku ", "ha", "na"]
        for (place, word) in words.enumerated() {
            let own = turns.filter { $0.letters == word || $0.letters == word.trimmingCharacters(in: .whitespaces) }, first = try #require(own.map(\.start).min(), "\(word)")
            #expect(first >= (option == .afterLine ? 1_000 + 600 + 7 * 280 : (Bounce.landings[place] + 28) * 10) && own.contains { abs($0.degrees) == 360 }, "\(word) at \(first)")
        }
        let falls = all.filter { !$0.isShape }.flatMap { $0.numbers("move") }
        #expect(!falls.isEmpty && falls.contains { $0[3] > $0[1] + 5 } && falls.allSatisfy { $0[3] >= $0[1] })
        switch option {
        case .somersault: #expect(all.contains { $0.text.contains("\\fscx70") })
        case .spiralDrift: #expect(falls.contains { $0[2] > $0[0] + 1 } && falls.contains { $0[2] < $0[0] - 1 } && all.contains { $0.text.contains("\\blur") }, "It sways")
        case .afterLine:
            let starts = words.compactMap { word in turns.filter { $0.letters.trimmingCharacters(in: .whitespaces) == word.trimmingCharacters(in: .whitespaces) }.map(\.start).min() }
            #expect(starts.count == 7 && starts == starts.sorted() && Set(starts).count == 7, "\(starts)")
        default: break
        }
    }

    @Test("A line goes the same four ways, in one piece, from the left or from its middle", arguments: [KaraokeLineEffect.lineDrop360, .cartwheelDrop360, .somersaultDrop360, .spiralDrop360]) func line(_ effect: KaraokeLineEffect) throws {
        func events(_ unit: CascadeUnit, _ order: CascadeOrder = .leftToRight, _ direction: LineDirection = .auto) -> [ScriptEvent] {
            let exit = LineTransitionSpec(effect, direction: direction, durationMs: 600, easing: .gravity, unit: unit, order: order, staggerMs: 60)
            return Song.events(Song.karaoke(KaraokeAnimation(choreography: KaraokeLineChoreography(entrance: nil, exit: exit))), end: 4_600, width: 1_280, height: 720)
        }
        for unit in [CascadeUnit.wholeLine, .perSyllable] {
            for order in [CascadeOrder.leftToRight, .centerOut] {
                let all = events(unit, order), own = turns(all)
                #expect(all.allSatisfy { PlayerRules.problems($0) == [] } && all.count <= KaraokeAnimation.maxEventsPerLine, "\(unit)")
                // A turn in one go has the curve itself. One that is cut, so a line stays a line while it turns, is on the curve at every cut.
                for (letters, parts) in Dictionary(grouping: own, by: \.letters) where !parts.contains(where: { $0.accel == 1.8 }) {
                    let curve = (1...parts.count).map { 360 * pow(Double($0) / Double(parts.count), 1.8) }, degrees = parts.sorted { $0.start < $1.start }.map { abs($0.degrees) }
                    #expect(parts.count >= 3 && zip(degrees, curve).allSatisfy { abs($0 - $1) < 6 }, "\(unit), \(letters): \(degrees)")
                }
                #expect(own.map { abs($0.degrees) }.max() == 360, "\(unit), \(order)")
            }
        }
        // One after the other: from the left, or from the middle to both sides.
        func starts(_ order: CascadeOrder) -> [Int] {
            let own = turns(events(.perSyllable, order))
            return ["so", "ra", "ni", "sa", "ku", "ha", "na"].compactMap { word in own.filter { $0.letters.trimmingCharacters(in: .whitespaces) == word }.map(\.start).min() }
        }
        let left = starts(.leftToRight), middle = starts(.centerOut)
        #expect(left.count == 7 && left == left.sorted() && left[0] < left[6], "\(left)")
        #expect(middle.count == 7 && middle[3] == middle.min() && middle[0] > middle[3] && middle[6] > middle[3], "\(middle)")
        // The other way around
        let one = turns(events(.wholeLine, .leftToRight, .left)).map(\.degrees), other = turns(events(.wholeLine, .leftToRight, .right)).map(\.degrees)
        if effect != .somersaultDrop360 { #expect(one.min() == other.max().map { -$0 } || one.max() == other.min().map { -$0 }, "\(one), \(other)") }
    }
}

// MARK: - 4. Presets

@Suite("19r Presets")
struct KaraokeImpactPresetTests {
    private static let categories: [KaraokePresetCategory] = [.bounceImpacts, .butterflyDrops, .fullTurnDrops]

    @Test("30 presets with every impact, both flights and all full turns") func gallery() {
        let presets = Self.categories.flatMap(\.presets), names = presets.map(\.name)
        #expect(presets.count == 30 && Set(names).isSuperset(of: ["Luminous Ink Butterfly Drop", "Swarm Swallowtail Cascade", "Moonlight Morpho Drop", "Sakura Butterfly Drift"]))
        #expect(Set(presets.compactMap(\.animation.bounceImpact?.kind)) == Set(KaraokeBounceImpactKind.activeCases))
        #expect(Set(presets.compactMap(\.animation.bounceImpact?.trigger)) == Set(KaraokeBounceImpactTrigger.allCases) && Set(presets.compactMap(\.animation.bounceImpact?.colorMode)) == Set(KaraokeBounceImpactColorMode.allCases))
        #expect(Set(presets.compactMap(\.animation.guideMotion?.flutterDrop?.flight)) == Set(KaraokeFlutterDrop.Flight.allCases))
        #expect(Set(presets.compactMap { $0.animation[signature: .rotateDown360]?.option }) == Set(KaraokeSignatureFXKind.rotateDown360.options))
        for name in names + Self.categories.map(\.title) { #expect(OwnedWords.found(in: name) == [], "\(name)") }
        // The pictures of before are not the ones of these effects.
        #expect(KaraokePreviewSample.version == 25)
        // The card of each one shows its impact, also when it waits for held syllables or for the beat.
        for preset in presets {
            var quiet = preset
            quiet.animation.guideMotion?.impact = .none
            let events = [preset, quiet].map { KaraokePreviewSample($0).script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init).filter(\.isShape) }, guide = events[0].map(\.layer).max()
            // The sample of a preset that waits for held syllables has one, so only what is below its guide tells.
            #expect(preset.animation.bounceImpact?.trigger == .heldSyllables ? events[0].contains { $0.layer != guide } : events[0].count > events[1].count, "\(preset.name)")
        }
    }

    @Test("Each one plays in mpv and IINA at every size, on a full line and as a file", arguments: KaraokePresetCategory.allCases.filter { categories.contains($0) }.flatMap(\.presets))
    func gate(_ preset: KaraokeAnimationPreset) throws {
        let fill = preset.fill ?? .kf
        for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
            let script = Song.script(Song.karaoke(preset.animation, fill), width: width, height: height)
            #expect(PlayerRules.problems(script, width: width, height: height) == [], "\(preset.name) at \(height)")
            #expect(script == Song.script(Song.karaoke(preset.animation, fill), width: width, height: height), "\(preset.name)")
        }
        for count in [24, 48] {
            let events = Song.events(Bounce.long(preset.animation, count: count))
            #expect(events.count <= KaraokeAnimation.maxEventsPerLine && events.count(where: \.isShape) <= KaraokeAnimation.maxEventsPerLine && events.allSatisfy { PlayerRules.problems($0) == [] }, "\(preset.name)")
        }
        let loaded = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(KaraokeGATXCodec.Document(preset)))
        #expect(loaded.changes.isEmpty && loaded.presets == [preset], "\(preset.name): \(loaded.changes)")
    }
}
