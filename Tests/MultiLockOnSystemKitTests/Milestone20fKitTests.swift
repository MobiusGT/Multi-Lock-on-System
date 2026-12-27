import CoreGraphics
import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("20f Two-Line Handoffs (H1–H22)")
struct Milestone20fKitTests {
    private static let extendedModes = KaraokeLineHandoffMode.allCases.filter(\.isExtended)

    private static func pair(
        _ mode: KaraokeLineHandoffMode, firstText: [String] = ["ka", "ze", "no", "ne"], secondText: [String] = ["ho", "shi", "no", "wa"],
        gap: Int = 200, fill: KaraokeTagStyle = .kf, sceneA: KaraokeLineScene? = nil, sceneB: KaraokeLineScene? = nil,
        width: Int = 1_920, height: Int = 1_080
    ) -> (events: [ScriptEvent], script: String) {
        let transition = KaraokeLineTransitionConfig(handoff: mode, windowMs: 600)
        func cue(_ index: Int, _ start: Int, _ parts: [String], _ scene: KaraokeLineScene?) -> ExportableSubtitleCue {
            let anim = KaraokeAnimation(choreography: .init(entrance: nil, transition: transition), scene: scene).varied
            let karaoke = CueKaraoke(leadCs: 0, syllables: parts.map { .init(text: $0, durationCs: 45) }, tagStyle: fill, style: KaraokeStyle().animated(anim))
            return ExportableSubtitleCue(index: index, startMs: start, endMs: start + parts.count * 450, text: karaoke.text, karaoke: karaoke)
        }
        let endA = 1_000 + firstText.count * 450
        let cues = [cue(1, 1_000, firstText, sceneA), cue(2, endA + gap, secondText, sceneB)]
        let script = ASSExporter.render(cues, options: SubtitleExportOptions(videoWidth: width, videoHeight: height))
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        return (events, script)
    }

    private static func verticalPair(_ mode: KaraokeLineHandoffMode, layout: KaraokeLayoutMode) -> String {
        let line1 = KaraokeLine(
            index: 0, sourceIndex: 0, stanza: 0, startMs: 1_000, endMs: 2_800,
            text: "そらにひびく", japanese: "そらにひびく", romaji: "so ra ni hi bi ku", translation: "",
            syllables: ["そ", "ら", "に", "ひ", "び", "く"].map { KaraokeSyllable(text: $0, romaji: "a", durationCs: 30) },
            rubySpans: [], timingSource: .aligned
        )
        let line2 = KaraokeLine(
            index: 1, sourceIndex: 1, stanza: 0, startMs: 3_000, endMs: 4_800,
            text: "ひかりのうた", japanese: "ひかりのうた", romaji: "hi ka ri no u ta", translation: "",
            syllables: ["ひ", "か", "り", "の", "う", "た"].map { KaraokeSyllable(text: $0, romaji: "a", durationCs: 30) },
            rubySpans: [], timingSource: .aligned
        )
        var config = KaraokeRenderConfig()
        config.layout = layout
        config.animation = KaraokeAnimation(choreography: .init(entrance: nil, transition: .init(handoff: mode, windowMs: 600))).varied
        return KaraokeEngine.script(KaraokeDocument(lines: [line1, line2]), config: config)
    }

    // MARK: Enum order, Codable backward compatibility & .gatx round-trip

    @Test("Append-last enum order, group partition, backward-compatible decoding and .gatx round-trip")
    func enumAndStorage() throws {
        #expect(KaraokeLineHandoffMode.allCases.count == 25)
        #expect(Array(KaraokeLineHandoffMode.allCases.prefix(3)) == [.none, .knockOff, .slashIntoPieces])
        #expect(Self.extendedModes.count == 22)
        #expect(KaraokeLineHandoffMode.Group.allCases.map(\.modes.count) == [2, 12, 10])
        #expect(Set(KaraokeLineHandoffMode.Group.allCases.flatMap(\.modes)) == Set(KaraokeLineHandoffMode.allCases.dropFirst()))

        let encoder = JSONEncoder(), decoder = JSONDecoder()
        for mode in Self.extendedModes {
            let config = KaraokeLineTransitionConfig(handoff: mode, windowMs: 520)
            let decoded = try decoder.decode(KaraokeLineTransitionConfig.self, from: encoder.encode(config))
            #expect(decoded == config, "\(mode)")
            #expect(OwnedWords.found(in: mode.title).isEmpty, "\(mode.title)")
        }
        // Unknown future handoff rawValues decode harmlessly to `.none`.
        let unknown = try decoder.decode(KaraokeLineTransitionConfig.self, from: Data(#"{"handoffMode":"futureHandoff99","handoffWindowMs":9999}"#.utf8))
        #expect(unknown.handoffMode == .none && unknown.handoffWindowMs == KaraokeLineTransitionConfig.windowRange.upperBound)
    }

    // MARK: Zero byte drift on all 483 earlier curated presets

    @Test("All 483 earlier curated presets keep 100% byte-for-byte parity with 523058c")
    func byteParity483() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let first475 = Array(KaraokeAnimationPreset.curated.prefix(475))
        var scripts475 = SHA256()
        for preset in first475 { scripts475.update(data: Data(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)).utf8)) }
        // Updated in 21h (S-172) for presets with guide trails and in 21i (S-173) for presets with particles; all others remain byte-identical.
        #expect(Data(scripts475.finalize()).base64EncodedString() == "WH9JvPP5W51TSt3lkR7TCRaE8dQxUFODMNEolXqUCho=")
        #expect(Data(SHA256.hash(data: try encoder.encode(first475))).base64EncodedString() == "ZaVJp0qm0bh6iEYC6k8LfUwId68tT2htckrlxBTk550=")

        // Verify all 8 Line Scene presets (indices 475..<483) also stay byte-for-byte intact and deterministic.
        let scenes8 = Array(KaraokeAnimationPreset.curated[475..<483])
        #expect(scenes8 == KaraokePresetCategory.lineScenes.presets)
        for preset in scenes8 {
            let a = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf))
            let b = Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf))
            #expect(a == b && PlayerRules.problems(a, width: 1_920, height: 1_080) == [], "\(preset.name)")
        }
    }

    // MARK: All 22 Handoffs (Horizontal + Vertical, Determinism, PlayerRules & Budget)

    @Test("All 22 handoffs emit deterministic, libass-safe horizontal and vertical scripts under budget", arguments: KaraokeLineHandoffMode.allCases.filter(\.isExtended))
    func all22Handoffs(_ mode: KaraokeLineHandoffMode) throws {
        for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
            let (events, script) = Self.pair(mode, width: width, height: height)
            let repeatScript = Self.pair(mode, width: width, height: height).script
            #expect(script == repeatScript, "\(mode) non-deterministic")
            #expect(PlayerRules.problems(script, width: width, height: height) == [], "\(mode) \(width)x\(height)")
            #expect(events.count < KaraokeEventBudget.playbackWarningThreshold, "\(mode): \(events.count) events")
            // Both overlapping lines must carry explicit \pos or \move so libass never pushes them apart.
            let textEvents = events.filter { !$0.isShape }
            #expect(!textEvents.isEmpty && textEvents.allSatisfy { !$0.numbers("pos").isEmpty || !$0.numbers("move").isEmpty }, "\(mode) missing pos/move")
            #expect(events.contains { $0.isShape }, "\(mode) should emit vector accents")
        }

        // Vertical column orientation via along/across + KaraokeQuarterTurn.
        for layout in [KaraokeLayoutMode.verticalLeft, .verticalRight] {
            let vertical = Self.verticalPair(mode, layout: layout)
            #expect(vertical == Self.verticalPair(mode, layout: layout), "\(mode) \(layout) non-deterministic")
            #expect(PlayerRules.problems(vertical, width: 1_920, height: 1_080) == [], "\(mode) \(layout)")
            #expect(vertical.contains("\\p1}"), "\(mode) \(layout) missing shapes")
        }
    }

    // MARK: Specialized Handoff Mechanics (H1, H2, H19)

    @Test("H1 Baton Pass arcs the outgoing last syllable and incoming first syllable")
    func batonPass() {
        let (events, _) = Self.pair(.batonPass, firstText: ["so", "ra", "ni", "TOB"], secondText: ["CAT", "hi", "ka", "ri"])
        let outgoingLast = events.filter { !$0.isShape && $0.letters == "TOB" }
        let incomingFirst = events.filter { !$0.isShape && $0.letters == "CAT" }
        #expect(outgoingLast.contains { !$0.numbers("move").isEmpty }, "Outgoing last syllable should arc with \\move")
        #expect(incomingFirst.contains { !$0.numbers("move").isEmpty }, "Incoming first syllable should arc in with \\move")
    }

    @Test("H2 Shared Letters glides matching characters with \\move while non-shared crossfade")
    func sharedLetters() {
        let pairs = KaraokeSharedLettersMatcher.sharedIndices(own: "star light", partner: "light star")
        #expect(pairs.count == 9)

        let (sharedEvents, _) = Self.pair(.sharedLetters, firstText: ["star ", "light"], secondText: ["light ", "star"])
        let movingLetters = sharedEvents.filter { !$0.isShape && $0.letters.count == 1 && !$0.numbers("move").isEmpty }
        #expect(movingLetters.count >= 6, "Shared characters should glide across slots via \\move: \(movingLetters.count)")

        let (disjointEvents, _) = Self.pair(.sharedLetters, firstText: ["abcd"], secondText: ["wxyz"])
        let movedDisjoint = disjointEvents.filter { !$0.isShape && $0.letters.count == 1 && !$0.numbers("move").isEmpty && $0.numbers("move")[0][0] != $0.numbers("move")[0][2] }
        #expect(movedDisjoint.isEmpty, "Non-shared letters should crossfade without gliding horizontally")
    }

    @Test("H19 Worldline Shift renders digits exclusively via \\p1 vector strokes with zero font overrides")
    func worldlineVectorDigits() {
        let (events, script) = Self.pair(.worldlineShift)
        let shapes = events.filter(\.isShape)
        #expect(shapes.count >= 12, "Expected tube shells + rolling vector digit frames")
        #expect(!script.contains("\\fn"), "H19 must never inject hardcoded system font overrides")
        let nonShapeDigits = events.filter { !$0.isShape && $0.letters.contains(where: \.isNumber) }
        #expect(nonShapeDigits.isEmpty, "H19 digits must be \\p1 paths, never text events")
    }

    // MARK: 20e KaraokeScenePlan Overlap Contract Integration

    @Test("Overlapping handoffs obey 20e KaraokeScenePlan seam dedup and crossfade shape budget")
    func lineSceneOverlapContract() throws {
        func singleCount(_ scene: KaraokeLineScene) -> Int {
            let karaoke = CueKaraoke(leadCs: 0, syllables: ["ka", "ze", "no", "ne"].map { .init(text: $0, durationCs: 45) }, tagStyle: .kf, style: KaraokeStyle().animated(.init(scene: scene)))
            let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 2_800, text: karaoke.text, karaoke: karaoke)
            return ASSExporter.render([cue], options: .init(videoWidth: 1_920, videoHeight: 1_080)).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init).filter { $0.layer == 0 && $0.isShape }.count
        }
        // 1. Identical consecutive Line Scenes hand off at a single seam without doubling.
        let dusk = KaraokeLineScene(.citySkylineDusk)
        let same = Self.pair(.orbitSwap, sceneA: dusk, sceneB: dusk)
        #expect(PlayerRules.problems(same.script, width: 1_920, height: 1_080) == [])
        #expect(same.events.count < KaraokeEventBudget.playbackWarningThreshold)
        let sameSceneEvents = same.events.filter { $0.layer == 0 && $0.isShape }
        let singleDusk = singleCount(dusk)
        let peakSame = (100...480).map { t in sameSceneEvents.count { $0.start <= t && $0.end > t } }.max() ?? 0
        #expect(peakSame <= singleDusk, "Identical scene handoff doubled shapes: \(peakSame) vs \(singleDusk)")

        // 2. Distinct consecutive Line Scenes crossfade without exceeding single-scene peak count, and handoff props stay above layer 0.
        let night = KaraokeLineScene(.starlitNightSky)
        let diff = Self.pair(.twilightBodySwap, sceneA: dusk, sceneB: night)
        #expect(PlayerRules.problems(diff.script, width: 1_920, height: 1_080) == [])
        #expect(diff.events.count < KaraokeEventBudget.playbackWarningThreshold)
        let diffSceneEvents = diff.events.filter { $0.layer == 0 && $0.isShape }
        let maxSingle = max(singleDusk, singleCount(night))
        let peakCrossfade = (260...330).map { t in diffSceneEvents.count { $0.start <= t && $0.end > t } }.max() ?? 0
        #expect(peakCrossfade <= maxSingle + 2, "Crossfade exceeded single-scene peak: \(peakCrossfade) vs \(maxSingle)")
        // Text and handoff shapes sit on layer >= 1, leaving layer 0 exclusively for Line Scenes.
        let texts = diff.events.filter { !$0.isShape }
        #expect(texts.allSatisfy { $0.layer >= 1 })
    }

    // MARK: 12 Curated Showcase Presets & Fuzzy Search

    @Test("12 curated handoff presets append last (495 total), pass PlayerRules and .gatx, with zero audioReactive")
    func showcasePresets() throws {
        let presets = KaraokePresetCategory.twoLineHandoffs.presets
        #expect(KaraokePresetCategory.allCases[45] == .twoLineHandoffs && KaraokePresetCategory.allCases.count == 53 && KaraokePreviewSample.version == 25)
        #expect(presets.count == 12 && KaraokeAnimationPreset.curated.count == 619 && Array(KaraokeAnimationPreset.curated[483..<495]) == presets)
        #expect(Set(KaraokeAnimationPreset.builtIn.map(\.name)).count == KaraokeAnimationPreset.builtIn.count)
        #expect(Set(KaraokeAnimationPreset.curated.map(\.animation)).count == 619)
        for preset in presets {
            #expect(OwnedWords.found(in: preset.name).isEmpty && preset.animation.audioReactive == nil && preset.palette != nil, "\(preset.name)")
            #expect(preset.animation.lineTransition?.handoffMode.isExtended == true, "\(preset.name)")
            for (w, h) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
                #expect(PlayerRules.problems(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf), width: w, height: h), width: w, height: h) == [], "\(preset.name) \(w)x\(h)")
            }
            let sample = KaraokePreviewSample(preset)
            #expect(PlayerRules.problems(sample.script, width: 1_280, height: 720) == [], "\(preset.name) preview")
            let back = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset)))
            #expect(back.changes.isEmpty && back.presets == [preset], "\(preset.name) .gatx")
        }
    }

    @Test("20c fuzzy search finds all 22 handoffs and 12 showcase presets cleanly without OwnedWords", arguments: [
        ("baton pass", "Baton Pass"), ("h1", "Baton Pass"), ("shared leters", "Shared Letters"), ("h2", "Shared Letters"),
        ("zipper", "Zipper"), ("orbit swap", "Orbit Swap"), ("gear mesh", "Gear Mesh"), ("drip pool", "Drip and Pool"),
        ("eclipse pass", "Eclipse Pass"), ("tug of war", "Tug-of-War"), ("tag team", "Tag-Team Swing"), ("seesaw", "Seesaw Toss"),
        ("same pole", "Same-Pole Magnets"), ("origami fold", "Fold and Pass"), ("mirror pose", "Mirror-Pose Fusion"),
        ("clap swap", "Clap Swap"), ("twilight body", "Twilight Body Swap"), ("other self", "Other Self"),
        ("cross counter", "Cross-Counter"), ("alchemy", "Equal Trade"), ("worldline", "Worldline Shift"), ("h19", "Worldline Shift"),
        ("two birds", "Two Birds, One Wing Each"), ("hot cold", "Hot and Cold Splash"), ("purifying arrow", "Purifying Arrow"), ("h22", "Purifying Arrow"),
    ])
    func fuzzySearch(_ query: String, _ title: String) {
        let effectHits = KaraokeSearchEngine.search(query: query, in: KaraokeSearchIndex(KaraokeSearchCatalog.effects))
        #expect(effectHits.prefix(12).contains { $0.item.title == title }, "\(query): \(effectHits.prefix(12).map(\.item.title))")
        for hit in effectHits { #expect(OwnedWords.found(in: hit.matchedTag ?? "").isEmpty) }
    }

    @Test("Preset search hits the 12 new Two-Line Handoffs showcase presets")
    func presetSearch() {
        let index = KaraokeSearchIndex(KaraokeSearchCatalog.presets)
        for (query, name) in [("baton", "Relay Baton Arc"), ("shared letters", "Gliding Shared Letters"), ("worldline", "Amber Worldline Shift"), ("purifying arrow", "Rose Purifying Arrow"), ("two-line handoffs", "Celestial Orbit Swap")] {
            let hits = KaraokeSearchEngine.search(query: query, in: index).map(\.item.title)
            #expect(hits.contains(name), "\(query): \(hits.prefix(12))")
        }
    }
}
