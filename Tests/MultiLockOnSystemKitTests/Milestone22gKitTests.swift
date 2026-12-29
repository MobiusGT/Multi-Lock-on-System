import Foundation
import Testing
@testable import MultiLockOnSystemKit

struct Milestone22gKitTests {
    @Test func legacy() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let all = try KaraokeAnimationPreset.curated.map { preset in
            let data = try encoder.encode(preset)
            #expect(!String(decoding: data, as: UTF8.self).contains("customRecipes"))
            return "\(KaraokeDice.seed(String(decoding: data, as: UTF8.self))) \(KaraokeDice.seed(KaraokePreviewSample(preset).script))"
        }
        #expect(all.count == 619)
        // Sorted JSON and preview script fingerprints captured from all 619 presets before 22g.
        #expect(KaraokeDice.seed(all.joined(separator: "\n")) == 15_773_652_045_809_648_744)
    }

    typealias Recipe = KaraokeCustomEffectRecipe

    @Test func sanitizer() throws {
        let raw = Recipe(name: " \n{\\},\t ", textTransform: .init(scaleXPercent: 500, scaleYPercent: -1, offsetX: 150, offsetY: -400,
            rotationDeg: 190, blur: 40, outlineDelta: -8, flashHex: "bad"),
            emitters: Array(repeating: .init(count: 35, colorHex: "aabbcc", secondaryColorHex: "#fffffx", sizePx: -1,
                spreadPx: 500, durationMs: 1, spinDeg: 450, blur: 44), count: 5))
        let result = try Recipe.decodeJSON(JSONEncoder().encode(raw))
        let recipe = result.recipe
        #expect(!result.changes.isEmpty && recipe.name == "Custom Effect")
        #expect(recipe.textTransform == .init(scaleXPercent: 220, scaleYPercent: 50, offsetX: 120, offsetY: -120, rotationDeg: 180, blur: 10, outlineDelta: -2))
        #expect(recipe.emitters.count == 3 && Set(recipe.emitters.map(\.id)).count == 3)
        #expect(recipe.emitters.map(\.count) == [4, 4, 4])
        #expect(recipe.emitters.allSatisfy { $0.colorHex == "#FFFFFF" && $0.secondaryColorHex == nil && $0.sizePx == 4 && $0.spreadPx == 240 })
        #expect(recipe.emitters.allSatisfy { $0.durationMs == 150 && $0.spinDeg == 360 && $0.blur == 10 })
        #expect(Recipe(name: String(repeating: "é", count: 70)).clamped().name.count == 64)
        #expect(Recipe.ParticleEmitter(count: 99).clamped(for: .line).count == 24)
        #expect(Recipe.ParticleEmitter(count: 0, sizePx: .nan).clamped(for: .syllable).sizePx.isFinite)
        var animation = KaraokeAnimation()
        animation.customRecipes = Array(repeating: raw, count: 6)
        #expect(animation.customRecipes.count == 4 && Set(animation.customRecipes.map(\.id)).count == 4)
        #expect(animation.effectCount == 4 && !animation.isEmpty && animation.drawsParticles() && animation.splitsSyllables)
        #expect(throws: Recipe.JSONError.tooLarge) { try Recipe.decodeJSON(Data(count: 256 * 1_024 + 1)) }
        #expect(throws: Recipe.JSONError.invalid) { try Recipe.decodeJSON(Data("{}".utf8)) }
    }

    @Test(arguments: Recipe.starterTemplates)
    func starters(_ recipe: Recipe) throws {
        #expect(OwnedWords.found(in: recipe.name).isEmpty)
        let result = try Recipe.decodeJSON(recipe.encodeJSON())
        #expect(result.recipe == recipe && result.changes.isEmpty)
        let animation = KaraokeAnimation(customRecipes: [recipe])
        #expect(try JSONDecoder().decode(KaraokeAnimation.self, from: JSONEncoder().encode(animation)) == animation)
        let karaoke = Song.karaoke(animation, style: KaraokeStyle(glowHex: "#123456", glowSize: 6))
        let script = Song.script(karaoke)
        #expect(script == Song.script(karaoke))
        #expect(PlayerRules.problems(script, width: 1_920, height: 1_080).isEmpty)
        let events = Song.events(karaoke), shapes = events.filter(\.isShape)
        #expect(shapes.count == recipe.emitters.map(\.count).reduce(0, +) * (recipe.target == .line ? 1 : 7))
        #expect(shapes.allSatisfy { $0.layer == KaraokeLayerOrder.particles && $0.text.contains(#"\an5"#) })
        #expect(events.allSatisfy { $0.isShape || $0.layer > KaraokeLayerOrder.particles })
        #expect(events.allSatisfy { Song.problems($0, end: 400).isEmpty })
    }

    @Test func shapesAndMotion() throws {
        for (i, shape) in Recipe.RecipeShape.allCases.enumerated() {
            let motions = Recipe.EmitterMotion.allCases, motion = motions[i % motions.count]
            let recipe = Recipe(layer: .inFrontOfText, emitters: [.init(shape: shape, count: 2, sizePx: 20, motion: motion, blur: 10)])
            let animation = KaraokeAnimation(customRecipes: [recipe])
            #expect(!animation.splitsSyllables)
            for factor in [1, 2] {
                let events = Song.events(Song.karaoke(animation), width: 1_280 * factor, height: 720 * factor)
                let shapes = events.filter(\.isShape)
                #expect(shapes.count == 14 && events.count == 15)
                #expect(shapes.allSatisfy { PlayerRules.problems($0).isEmpty && $0.text.contains("\\fscx\(100 * factor)") })
                let front = motion == .orbit || motion == .waveAcross
                #expect(shapes.allSatisfy { front ? $0.layer > 2 : $0.layer == KaraokeLayerOrder.particles })
            }
        }
    }

    @Test(arguments: Recipe.RecipeEasing.allCases)
    func transforms(_ easing: Recipe.RecipeEasing) {
        let transform = Recipe.TextTransform(scaleXPercent: 140, scaleYPercent: 70, offsetX: 10, offsetY: -20,
            rotationDeg: 36, blur: 10, outlineDelta: 2, flashHex: "#123456", easing: easing)
        for target in Recipe.Target.allCases {
            let animation = KaraokeAnimation(customRecipes: [.init(target: target, textTransform: transform)])
            #expect(animation.splitsSyllables == (target == .syllable))
            let events = Song.events(Song.karaoke(animation), width: 1_280, height: 720)
            let text = events.map(\.text).joined()
            for tag in [#"\move("#, #"\fscx140"#, #"\fscy70"#, #"\blur10"#, #"\frz36"#, #"\bord"#, "&H563412&"] {
                #expect(text.contains(tag), "\(target) \(tag)")
            }
            #expect(events.allSatisfy { Song.problems($0, end: 400).isEmpty && PlayerRules.problems($0).isEmpty })
        }
    }

    @Test func denseLine() {
        let recipe = Recipe(textTransform: .init(scaleXPercent: 130), emitters: [.init(count: 12), .init(count: 12), .init(count: 12)])
        let animation = KaraokeAnimation(customRecipes: Array(repeating: recipe, count: 4))
        let syllables = (0..<400).map { _ in CueKaraoke.Syllable(text: "a", durationCs: 10) }
        let cue = CueKaraoke(syllables: syllables, tagStyle: .kf, style: KaraokeStyle().animated(animation))
        let events = Song.events(cue, end: 41_000)
        #expect(events.count <= KaraokeEventBudget.hardEventCeiling && KaraokeEventBudget.isHeavy(events.count))
        let counts = Dictionary(grouping: events.filter(\.isShape), by: \.start).values.map(\.count)
        #expect(counts.count == 400 && counts.allSatisfy { (9...12).contains($0) })
        #expect(events.filter { !$0.isShape && $0.text.contains(#"\kf"#) }.count == 400)
        var mixed = animation
        mixed.particles = .init(path: .radialBurst, density: 1)
        #expect(Song.events(Song.karaoke(mixed)).filter(\.isShape).count <= 7 * 12)
    }

    @Test func sharing() throws {
        let preset = KaraokeAnimationPreset(name: "Studio", animation: .init(customRecipes: Recipe.starterTemplates))
        let data = try KaraokeGATXCodec.encode(.init(preset))
        let document = try KaraokeGATXCodec.decode(data)
        #expect(document.presets == [preset] && document.changes.isEmpty)
        let edited = String(decoding: data, as: UTF8.self).replacing(#/"blur"\s*:\s*0/#, with: #""blur":99"#)
        let imported = try KaraokeGATXCodec.decode(Data(edited.utf8))
        #expect(imported.presets.first?.animation.customRecipes.first?.emitters.first?.blur == 10)
        #expect(imported.changes.contains { $0.localizedCaseInsensitiveContains("custom recipes") })
    }

    @Test("A recipe with a shape of a newer version is left out, and the others stay")
    func unknownShape() throws {
        let data = try KaraokeGATXCodec.encode(.init(KaraokeAnimationPreset(name: "Studio", animation: .init(customRecipes: Recipe.starterTemplates))))
        let newer = String(decoding: data, as: UTF8.self).replacing(#/"petal"/#, with: #""comet""#)
        let imported = try KaraokeGATXCodec.decode(Data(newer.utf8))
        #expect(imported.presets.first?.animation.customRecipes.map(\.name) == ["Starburst Pop", "Neon Pulse Ring", "Rising Embers"])
        #expect(imported.changes.contains { $0.localizedCaseInsensitiveContains("custom recipes") })
    }

    @Test("Particles that go around a point turn at every spin", arguments: [Recipe.EmitterMotion.orbit, .swirlUp], [-360.0, -90, 0, 360])
    func turns(_ motion: Recipe.EmitterMotion, _ spin: Double) {
        let animation = KaraokeAnimation(customRecipes: [.init(emitters: [.init(count: 1, motion: motion, spinDeg: spin)])])
        let shapes = Song.events(Song.karaoke(animation)).filter(\.isShape)
        let turn = Int(spin) + (spin < 0 ? -360 : 360)
        #expect(!shapes.isEmpty && shapes.allSatisfy { $0.text.contains("\\frz\(turn)") })
    }
}
