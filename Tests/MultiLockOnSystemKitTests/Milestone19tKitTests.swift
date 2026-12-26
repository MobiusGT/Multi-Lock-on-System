import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("19t Signature effects, transitions and compatibility")
struct Milestone19tKitTests {
    @Test("All modes appear on the new shelves and all old cases precede them")
    func catalog() {
        let presets = KaraokePresetCategory.iconic.flatMap(\.presets)
        let signatures = presets.flatMap(\.animation.signatures)
        let stages = presets.compactMap(\.animation.lineTransition)
        #expect(presets.count == 41 && KaraokePreviewSample.version == 16)
        #expect(KaraokeSignatureFXKind.allCases[22] == .rotateDown360 && KaraokeWholeLineTransition.allCases[6] == .crossWipeCurtain)
        #expect(Set(signatures.map(\.kind)) == Set(KaraokeSignatureFXKind.allCases[23..<36]))
        #expect(Set(stages.compactMap(\.entryTransition)) == Set(KaraokeWholeLineTransition.allCases[7..<21]))
        #expect(Set(stages.compactMap(\.exitTransition)) == Set(KaraokeWholeLineTransition.allCases[7..<21]))
        #expect(Set(stages.compactMap(\.beamPalette)) == Set(KaraokeBeamPalette.allCases))
        #expect(Set(stages.compactMap(\.emitter)) == Set(KaraokeBeamEmitter.allCases))
        #expect(Set(stages.compactMap(\.sweep)) == Set(KaraokeBeamSweep.allCases))
        #expect(Set(stages.compactMap(\.saberColor)) == Set(KaraokeSaberColor.allCases))
        for kind in KaraokeSignatureFXKind.allCases[23..<36] {
            #expect(Set(signatures.filter { $0.kind == kind }.compactMap(\.option)) == Set(kind.options))
        }
    }

    @Test("Every preset is repeatable and safe for players, previews and sharing", arguments: KaraokePresetCategory.iconic)
    func presets(_ category: KaraokePresetCategory) throws {
        for preset in category.presets {
            #expect(OwnedWords.found(in: preset.name) == [] && preset.animation.audioReactive == nil, "\(preset.name)")
            let data = try KaraokeGATXCodec.encode(.init(preset))
            let doc = try KaraokeGATXCodec.decode(data)
            #expect(doc.changes.isEmpty && doc.presets == [preset], "\(preset.name)")
            let preview = KaraokePreviewSample(preset).script
            #expect(PlayerRules.problems(preview, width: 1_280, height: 720) == [] && preview.contains("\\p1}"), "\(preset.name)")
            let karaoke = Song.karaoke(preset.animation, preset.fill ?? .kf)
            for (x, y) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
                let script = Song.script(karaoke, width: x, height: y)
                #expect(PlayerRules.problems(script, width: x, height: y) == [], "\(preset.name)")
                #expect(script == Song.script(karaoke, width: x, height: y), "\(preset.name)")
                #expect(script.contains("\\p1}") && script.count(of: "\\p1}") <= KaraokeAnimation.maxEventsPerLine, "\(preset.name)")
            }
        }
    }

    @Test("Long bilingual rows share the events across a beam, a full aura and extra particles")
    func sharedBudget() {
        var animation = KaraokeAnimation(particles: .init(density: 1), signatures: [.init(.powerAura, [125, 100], option: .crimsonFury)])
        animation.lineTransition = .init(entry: .hyperBeamSweep, exit: .hyperBeamSweep, emitter: .cannon, sweep: .twinClash)
        let syllables = (0..<38).map { _ in KaraokeSyllable(text: "あ", romaji: "a", durationCs: 15) }
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 6_700, text: String(repeating: "あ", count: 38),
                               romaji: String(repeating: "a", count: 38), translation: "", syllables: syllables)
        for layout in KaraokeLayoutMode.allCases {
            var config = KaraokeRenderConfig()
            config.layout = layout
            config.animation = animation
            let script = KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config)
            let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
            let count = events.count(where: \.isShape)
            #expect((1...KaraokeAnimation.maxEventsPerLine).contains(count) && events.count <= KaraokeAnimation.maxEventsPerLine, "\(layout) \(count) / \(events.count)")
            #expect(events.contains { !$0.isShape } && events.allSatisfy { PlayerRules.problems($0).isEmpty })
        }
    }

    @Test("Old transition data defaults cleanly and unknown options are ignored")
    func older() throws {
        let old = Data(#"{"entryTransition":"crossWipeCurtain","emitter":"unknown","durationMs":450}"#.utf8)
        let config = try JSONDecoder().decode(KaraokeLineTransitionConfig.self, from: old)
        #expect(config == .init(entry: .crossWipeCurtain))
        let saved = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        #expect(!saved.contains("emitter") && !saved.contains("sweep") && !saved.contains("beamPalette"))
    }

    @Test("Every beam has a moving rectangular wipe and all five exact inks", arguments: KaraokeBeamSweep.allCases, KaraokeBeamEmitter.allCases)
    func beam(_ sweep: KaraokeBeamSweep, _ emitter: KaraokeBeamEmitter) {
        var animation = KaraokeAnimation()
        animation.lineTransition = .init(entry: .hyperBeamSweep, exit: .hyperBeamSweep, beamPalette: .positronCannon, emitter: emitter, sweep: sweep)
        let script = Song.script(Song.karaoke(animation))
        #expect(script.contains(#/\\t\([^()]*\\clip\(/#) && !script.contains("clip(m"))
        for color in ["#00E676", "#39FF88", "#7CFFEE", "#F2FFF8", "#C1FFDE"] {
            #expect(script.contains(ASSExporter.assColorCode(fromHex: color) ?? "missing"), "\(color)")
        }
        #expect(script.contains(IconicShape.barrel) == (emitter == .cannon))
    }

    @Test("The barrier and plasma inks stay exact and the optional flash lasts eight hundredths")
    func colors() {
        for (effect, colors) in [(KaraokeSignatureFX(.octagonalBarrier), ["#FFB830", "#FF6A00", "#FFFBD6"]),
                                 (.init(.plasmaWings), ["#FFFFFF", "#FF3B8D"]),
                                 (.init(.plasmaWings, option: .azureCyan), ["#FFFFFF", "#38D9FF"]),
                                 (.init(.orbitalPyramidShield), ["#4CFF9A"])] {
            let script = Song.script(Song.karaoke(.init(signatures: [effect])))
            for color in colors { #expect(script.contains(ASSExporter.assColorCode(fromHex: color) ?? "missing")) }
        }
        let events = Song.events(Song.karaoke(.init(signatures: [.init(.mangaImpact, isOn: true)])))
        let flashes = events.filter { $0.text.contains(IconicShape.tile) }
        #expect(flashes.count == 7 && flashes.allSatisfy { $0.end - $0.start == 8 })
    }
}
