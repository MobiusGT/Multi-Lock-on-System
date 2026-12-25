import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("19q Shapes that take turns")
struct KaraokeEffectVariationTests {
    private static let engines = [(0, 0), (1, 0), (0xFFFF_FFFF_FFFF_FFFF, 7), (0x1234_5678_9ABC_DEF0, 0xFFFF_FFFF)].map { KaraokeEffectVariationEngine(lineID: $0.0, userSeed: $0.1) }

    // MARK: The drawings

    @Test("Each of the nine families has decks of three to five different drawings that an event can carry") func decks() {
        #expect(KaraokeEffectFamily.allCases.count == 9 && KaraokeEffectFamily.allCases.flatMap(\.decks).count == KaraokeSilhouetteDeck.allCases.count)
        for deck in KaraokeSilhouetteDeck.allCases {
            let drawings = deck.drawings
            #expect((3...5).contains(drawings.count) && Set(drawings).count == drawings.count, "\(deck)")
            for drawing in drawings {
                let outline = VectorOutline(drawing: drawing), box = outline.path.boundingBoxOfPath
                #expect(outline.vertexCount >= 4 && outline.vertexCount <= 120 && drawing.wholeMatch(of: /m [-0-9mlb ]+/) != nil, "\(deck): \(drawing)")
                // A player measures from the corner 0, 0, so nothing may be on its other side.
                #expect(box.minX >= -1 && box.minY >= -1 && (120...201).contains(max(box.width, box.height)), "\(deck): \(box)")
            }
        }
    }

    @Test("Every family is used by an effect") func used() {
        let shapes = KaraokeParticleShape.allCases.compactMap { KaraokeSilhouetteDeck($0) }
        let backdrops = KaraokeBackdropShape.allCases.flatMap { shape in BackdropPopVariant.allCases.compactMap { KaraokeSilhouetteDeck(BehindSyllableBackdrop(shape: shape, variant: $0)) } }
        #expect(Set((shapes + backdrops).map(\.family)) == Set(KaraokeEffectFamily.allCases))
        #expect(KaraokeSilhouetteDeck(KaraokeSignatureFX(.dropInCollisionExplode)) == .blasts && KaraokeSilhouetteDeck(KaraokeSignatureFX(.driveParticleSurge)) == .puffs)
        #expect(KaraokeSilhouetteDeck(KaraokeSignatureFX(.syllableToMist)) != nil && KaraokeSilhouetteDeck(KaraokeSignatureFX(.seesaw3D)) == nil)
    }

    // MARK: The order

    @Test("In 100 syllables no two neighbors have the same drawing, and all of them have their turn", arguments: KaraokeSilhouetteDeck.allCases)
    func neighbors(_ deck: KaraokeSilhouetteDeck) {
        for lineID in 0..<40 as Range<UInt64> {
            for seed in [0, 1, 99] as [UInt64] {
                let engine = KaraokeEffectVariationEngine(lineID: lineID &* 0x9E37_79B9, userSeed: seed), cards = (0..<100).map { engine.draw(deck, syllable: $0).variant }
                #expect(zip(cards, cards.dropFirst()).allSatisfy { $0 != $1 }, "\(deck), \(lineID), \(seed): \(cards)")
                // Dealt like cards, so each comes about as often as the others.
                let often = Dictionary(grouping: cards, by: \.self).mapValues(\.count)
                #expect(often.count == deck.drawings.count && often.values.max()! - often.values.min()! <= 2, "\(often)")
            }
        }
    }

    @Test("Shapes side by side differ too, and so do their size and their way") func particles() {
        for engine in Self.engines {
            for deck in KaraokeSilhouetteDeck.allCases {
                let draws = (0..<12).map { engine.draw(deck, syllable: 3, particle: $0) }
                #expect(zip(draws, draws.dropFirst()).allSatisfy { $0.variant != $1.variant } && Set(draws.map(\.scale)).count > 6)
            }
        }
    }

    @Test("The same line, syllable and seed are the same draw, and another one of them is another order") func deterministic() {
        // Written down once, so a change of the generator is noticed: it would change every file of a user.
        var generator = SplitMix64(state: 1_234_567)
        #expect((0..<3).map { _ in generator.next() } == [6_457_827_717_110_365_317, 3_203_168_211_198_807_973, 9_817_491_932_198_370_423])
        func order(_ engine: KaraokeEffectVariationEngine) -> [KaraokeEffectVariationEngine.Draw] { (0..<60).map { engine.draw(.blasts, syllable: $0) } }
        let one = KaraokeEffectVariationEngine(lineID: 5, userSeed: 9)
        #expect(order(one) == order(KaraokeEffectVariationEngine(lineID: 5, userSeed: 9)) && order(one).reversed() == (0..<60).reversed().map { one.draw(.blasts, syllable: $0) })
        #expect(order(one).map(\.variant) != order(.init(lineID: 6, userSeed: 9)).map(\.variant) && order(one).map(\.variant) != order(.init(lineID: 5, userSeed: 10)).map(\.variant))
    }

    @Test("Turns, sizes and ways stay in safe limits, and a note is never mirrored", arguments: KaraokeSilhouetteDeck.allCases) func jitter(_ deck: KaraokeSilhouetteDeck) {
        let draws = Self.engines.flatMap { engine in (0..<100).map { engine.draw(deck, syllable: $0) } }
        #expect(draws.allSatisfy { abs($0.tilt) <= deck.maxTilt && (0.85...1.18).contains($0.scale) && (0.85...1.18).contains($0.spread) && (0.85...1.18).contains($0.speed) })
        #expect(draws.contains(where: \.isMirrored) == deck.canMirror && !KaraokeSilhouetteDeck.notes.canMirror)
        #expect(deck.maxTilt == 0 || Set(draws.map(\.tilt)).count > 50)
    }

    @Test("Shuffling gives another order every time, and the seed survives any JSON") func shuffling() throws {
        var seen: Set<UInt64> = [], variation = KaraokeEffectVariation()
        for _ in 0..<200 {
            #expect(seen.insert(variation.seed).inserted && variation.seed <= 0xFFFF_FFFF)
            #expect(variation.shuffled == variation.shuffled && variation.shuffled != variation)
            variation = variation.shuffled
        }
        // A program that reads every number as a floating-point one keeps it too.
        #expect(UInt64(Double(variation.seed)) == variation.seed)
        #expect(try JSONDecoder().decode(KaraokeEffectVariation.self, from: JSONEncoder().encode(variation)) == variation)
        #expect(try JSONDecoder().decode(KaraokeEffectVariation.self, from: Data("{\"seed\": \"red\"}".utf8)) == KaraokeEffectVariation())
    }

    // MARK: On a line

    /// Everything that has shapes that take turns.
    private static let looks: [(name: String, animation: KaraokeAnimation)] = [
        ("bolts", .init(particles: .init(shape: .lightning, path: .syllableTrail, density: 1))), ("burst", .init(particles: .init(shape: .heart, path: .radialBurst, density: 1))),
        ("petals", .init(particles: .init(shape: .sakuraPetal, path: .syllableTrail))), ("stamp", .init(backdrop: .init(shape: .star, variant: .solidStampPop))),
        ("splash", .init(backdrop: .init(shape: .raindrop, variant: .hollowExpandingRipple))), ("flames", .init(backdrop: .init(shape: .flameWisp, variant: .auraFlameBackdrop))),
        ("ink", .init(backdrop: .init(shape: .brushstroke, variant: .brushstrokeWipe))), ("glint", .init(backdrop: .init(shape: .lensFlare, variant: .lensFlareGlint))),
        ("explode", .init(signatures: [.init(.dropInCollisionExplode)])), ("mist", .init(signatures: [.init(.syllableToMist)])), ("drive", .init(signatures: [.init(.driveParticleSurge)])),
        ("slash", .init(choreography: .init(transition: .init(handoff: .slashIntoPieces)))),
    ]

    private static func turns(_ animation: KaraokeAnimation, _ seed: UInt64) -> KaraokeAnimation {
        var copy = animation
        copy.variation = KaraokeEffectVariation(seed: seed)
        return copy
    }

    /// The same words twice, so a line that hands over has one to hand over to.
    private static func script(_ animation: KaraokeAnimation, width: Int = 1_920, height: Int = 1_080) -> String {
        let cues = [(1, 1_000), (2, 4_200)].map { index, start in
            let karaoke = Song.karaoke(animation)
            return ExportableSubtitleCue(index: index, startMs: start, endMs: start + 3_000, text: karaoke.text, karaoke: karaoke)
        }
        return ASSExporter.render(cues, options: SubtitleExportOptions(videoWidth: width, videoHeight: height))
    }

    @Test("Particles, shapes behind syllables and signature effects take turns, the same in every export, and mpv can draw them", arguments: looks.indices)
    func takesTurns(_ place: Int) {
        let (name, uniform) = Self.looks[place], varied = Self.turns(uniform, 0)
        #expect(uniform.canVary, "\(name)")
        for (width, height) in [(1_280, 720), (1_920, 1_080)] {
            let one = Self.script(varied, width: width, height: height)
            #expect(one == Self.script(varied, width: width, height: height) && one != Self.script(uniform, width: width, height: height), "\(name)")
            #expect(PlayerRules.problems(one, width: width, height: height).filter { !$0.hasSuffix(" events") } == [], "\(name)")
        }
        // Never more events than without it, so the budget of a line is the same.
        #expect(Self.script(varied).count(of: "Dialogue:") == Self.script(uniform).count(of: "Dialogue:"), "\(name)")
        #expect((1...5).contains { Self.script(Self.turns(uniform, $0)) != Self.script(varied) }, "\(name)")
    }

    @Test("Behind syllables that follow each other are different shapes") func backdrops() {
        for fill in [KaraokeTagStyle.k, .kf] {
            let shapes = Song.events(Song.karaoke(Self.turns(.init(backdrop: .init(shape: .star, variant: .solidStampPop)), 4), fill)).filter(\.isShape)
            let drawings = shapes.map(\.letters)
            #expect(drawings.count == 7 && zip(drawings, drawings.dropFirst()).allSatisfy { $0 != $1 } && Set(drawings).isSubset(of: Set(KaraokeSilhouetteDeck.stars.drawings)), "\(drawings.count)")
        }
    }

    @Test("An icon of someone's own is always drawn as it is, and shapes without a deck too") func ownIcons() {
        #expect(!KaraokeAnimation(particles: .init(icon: .catPaw)).canVary && !KaraokeAnimation(backdrop: .init(variant: .solidStampPop, icon: .catPaw)).canVary)
        #expect(!KaraokeAnimation.none.canVary && !KaraokeAnimation(particles: .init(shape: .butterfly)).canVary && !KaraokeAnimation(fillEffect: .bouncingBallGuide).canVary)
        let feathers = KaraokeAnimation(particles: .init(shape: .feather))
        #expect(Self.script(Self.turns(feathers, 3)) == Self.script(feathers))
    }

    // MARK: What people have already

    @Test("An animation of before stays uniform, and one that was just chosen is varied") func defaults() throws {
        let hearts = KaraokeAnimation(particles: .init(shape: .heart)), data = try JSONEncoder().encode(hearts)
        #expect(!String(decoding: data, as: UTF8.self).contains("variation"))
        #expect(try JSONDecoder().decode(KaraokeAnimation.self, from: data).variation == nil)
        #expect(hearts.varied(since: .none).variation == KaraokeEffectVariation(), "New shapes take turns")
        #expect(hearts.varied(since: hearts).variation == nil, "Uniform stays")
        #expect(Self.turns(hearts, 8).varied(since: hearts).variation?.seed == 8)
        var plain = Self.turns(hearts, 8)
        plain.particles = nil
        #expect(plain.varied(since: Self.turns(hearts, 8)) == .none, "Without shapes there is nothing to take turns")
        #expect(KaraokeAnimationPreset.curated.allSatisfy { ($0.animation.variation != nil) == $0.animation.canVary })
    }

    @Test("A line with a preset of before still shows which one it is") func matches() throws {
        let preset = try #require(KaraokeAnimationPreset.curated.first { $0.animation.variation != nil && $0.animation.guideMotion == nil })
        var older = preset.animation
        older.variation = nil
        let fill = preset.fill ?? .kf
        #expect(preset.matches(fill: fill, animation: preset.animation) && preset.matches(fill: fill, animation: older))
        #expect(!preset.matches(fill: fill, animation: Self.turns(older, 77)), "Another order is another look")
    }

    @Test("The order travels in a .gatx file") func file() throws {
        let preset = KaraokeAnimationPreset(name: "Mine", fill: .kf, animation: Self.turns(.init(particles: .init(shape: .heart)), 4_000_000_000)), read = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset)))
        #expect(read.presets.first?.animation == preset.animation && read.changes.isEmpty)
    }
}
