import CoreGraphics
import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// S-147: one scene behind a whole line.
enum Scenes {
    typealias Kind = KaraokeLineSceneKind
    static let sceneLayer = KaraokeLineAnimator.sceneLayer

    static func animation(_ kind: Kind, foreground: Bool = true, density: Double = 1, budget: Int = 300, choreography: KaraokeLineChoreography? = nil) -> KaraokeAnimation {
        KaraokeAnimation(choreography: choreography, scene: .init(kind, density: density, foregroundEnabled: foreground, eventBudget: budget))
    }

    /// Shapes of a scene, in a script without any other shapes.
    static func shapes(_ events: [ScriptEvent]) -> [ScriptEvent] { events.filter(\.isShape) }

    /// The most events at one moment.
    static func peak(_ events: [ScriptEvent]) -> Int {
        events.map(\.start).map { moment in events.count { $0.start <= moment && $0.end > moment } }.max() ?? 0
    }

    static func cue(_ index: Int, _ range: Range<Int>, _ animation: KaraokeAnimation, zone: ZoneKind = .bottom, text: String = "kimi no uta", style: String = "Romaji") -> ExportableSubtitleCue {
        var karaoke = CueKaraoke(evenly: text, durationMs: range.count, tagStyle: .kf, style: KaraokeStyle(name: style).animated(animation))
        karaoke?.leadCs = 0
        return ExportableSubtitleCue(index: index, startMs: range.lowerBound, endMs: range.upperBound, zone: zone, text: text, karaoke: karaoke)
    }

    static func events(_ cues: [ExportableSubtitleCue]) -> [ScriptEvent] {
        ASSExporter.render(cues, options: SubtitleExportOptions(videoWidth: 1_920, videoHeight: 1_080)).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
    }

    static func stage(_ scene: KaraokeLineScene, syllables count: Int = 8, plan: KaraokeScenePlan = .alone, durationMs: Int = 4_000, y: Double = 640) -> KaraokeSceneStage {
        let each = (durationMs - 1_000) / count / 10
        let pieces = (0..<count).map { number in
            KaraokeLineLayout.Piece(text: "la", startCs: 50 + number * each, endCs: 50 + (number + 1) * each, center: CGPoint(x: 640 + (Double(number) - Double(count - 1) / 2) * 40, y: y), length: 36)
        }
        let box = CGRect(x: 640 - Double(count) * 20, y: y - 20, width: Double(count) * 40, height: 40)
        return KaraokeSceneStage(scene, pieces: pieces, box: box, texts: [box], canvas: CGSize(width: 1_280, height: 720), fontSize: 40, durationMs: durationMs, isVertical: false, plan: plan)
    }
}

@Suite("20e Line scenes")
struct Milestone20eKitTests {
    typealias Kind = KaraokeLineSceneKind

    // MARK: Nothing else changes

    @Test("The first 475 presets and all iconic effects are byte for byte those of a8e2c20") func parity() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let presets = Array(KaraokeAnimationPreset.curated.prefix(475))
        var scripts = SHA256(), iconic = SHA256()
        for preset in presets { scripts.update(data: Data(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)).utf8)) }
        // Updated in 21h (S-172) for presets with guide trails and in 21i (S-173) for presets with particles; all others remain byte-identical.
        #expect(Data(scripts.finalize()).base64EncodedString() == "WH9JvPP5W51TSt3lkR7TCRaE8dQxUFODMNEolXqUCho=")
        #expect(Data(SHA256.hash(data: try encoder.encode(presets))).base64EncodedString() == "ZaVJp0qm0bh6iEYC6k8LfUwId68tT2htckrlxBTk550=")
        // On a line of the exporter, and in every layout of the Karaoke page.
        let kinds = KaraokeSignatureFXKind.allCases.filter { $0.category == .iconic }
        #expect(kinds.count == 13)
        for kind in kinds {
            for option in [nil] + kind.options.map(Optional.some) {
                let animation = KaraokeAnimation(signatures: [KaraokeSignatureFX(kind, option: option)])
                iconic.update(data: Data(Song.script(Song.karaoke(animation)).utf8))
                for layout in KaraokeLayoutMode.allCases {
                    let rows = Milestone20bBudgetTests.page(animation, layout, syllables: 12)
                    iconic.update(data: Data(rows.map { "\($0.layer) \($0.start) \($0.end) \($0.style) \($0.text)" }.joined(separator: "\n").utf8))
                }
            }
        }
        // 21i (S-173): the loose bits of iconic effects are behind the text.
        #expect(Data(iconic.finalize()).base64EncodedString() == "g8nCTLi7daRC+xYhaDG903x+4waKdTQw7J62OCM2Q1I=")
    }

    @Test("An animation without a scene has no key for one, an unknown scene is none, and values from a file are put into range") func storage() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        #expect(try !String(decoding: encoder.encode(KaraokeAnimation(particles: .init())), as: UTF8.self).contains("scene"))
        #expect(try decoder.decode(KaraokeAnimation.self, from: Data("{}".utf8)).scene == nil)
        #expect(try decoder.decode(KaraokeAnimation.self, from: Data(#"{"scene":{"kind":"sceneOfTomorrow"},"fillEffect":"\#(KaraokeFillEffect.allCases[0].rawValue)"}"#.utf8)).fillEffect == KaraokeFillEffect.allCases[0])
        let odd = try #require(try decoder.decode(KaraokeAnimation.self, from: Data(#"{"scene":{"kind":"starlitNightSky","intensity":90,"density":-4,"eventBudget":99999}}"#.utf8)).scene)
        #expect(odd == KaraokeLineScene(.starlitNightSky, intensity: 1.5, density: 0.25, eventBudget: 1_500) && !odd.foregroundEnabled)
        #expect(KaraokeLineScene(.starlitNightSky).eventBudget == 300 && KaraokeEventBudget.defaultSceneBudget == 300 && KaraokeParticleLayer.maxPerSyllable == 12)
        for kind in Kind.allCases {
            let animation = Scenes.animation(kind, density: 0.8, budget: 240)
            #expect(try decoder.decode(KaraokeAnimation.self, from: encoder.encode(animation)) == animation && animation.effectCount == 1 && !animation.isEmpty)
            let preset = KaraokeAnimationPreset(name: kind.title, fill: .kf, animation: animation), pack = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset)))
            #expect(pack.presets.map(\.animation) == [animation], "\(kind)")
        }
    }

    // MARK: Every scene

    @Test("Every scene keeps the rules of players and its events, and leaves the rest of the line as it is", arguments: Kind.allCases)
    func rules(_ kind: Kind) throws {
        for (foreground, density) in [(false, 1.0), (true, 1.0), (true, 1.5)] {
            let animation = Scenes.animation(kind, foreground: foreground, density: density), script = Song.script(Song.karaoke(animation)), events = Song.events(Song.karaoke(animation))
            #expect(PlayerRules.problems(script, width: 1_920, height: 1_080) == [] && events.flatMap { Song.problems($0, end: 400) } == [], "\(kind)")
            let shapes = Scenes.shapes(events), text = events.filter { !$0.isShape }
            #expect((12...300).contains(shapes.count) && events.count < 1_500, "\(kind): \(shapes.count)")
            #expect(shapes.allSatisfy { !$0.text.contains(#/\\t\([^)]*clip/#) })
            // Behind the text, or above all of it.
            let layers = Set(text.map(\.layer)), low = try #require(layers.min()), high = try #require(layers.max())
            #expect(shapes.allSatisfy { $0.layer == 0 || $0.layer > high } && low > 0)
            #expect(shapes.contains { $0.layer > high } == (foreground && kind.hasForeground), "\(kind)")
            // The text is the one of the same line without a scene, one layer up.
            let plain = Song.events(Song.karaoke(KaraokeAnimation(entrances: [.fade: .init()]))), own = Song.events(Song.karaoke({
                var animation = animation
                animation.entrances = [.fade: .init()]
                return animation
            }())).filter { !$0.isShape }
            #expect(own.map(\.text) == plain.map(\.text) && own.map(\.layer) == plain.map { $0.layer + 1 })
            #expect(script == Song.script(Song.karaoke(animation)), "The same every time")
        }
        #expect(!kind.title.isEmpty && OwnedWords.found(in: kind.title) == [] && OwnedWords.found(in: kind.help) == [])
    }

    @Test("Accents never reach a text, wherever the line is", arguments: Kind.allCases.filter(\.hasForeground))
    func clear(_ kind: Kind) {
        for y in [60.0, 360, 660] {
            for count in [3, 10, 30] {
                let stage = Scenes.stage(.init(kind, density: 1.5, foregroundEnabled: true), syllables: count, y: y)
                var pass = KaraokeScenePass(stage, detail: .full)
                kind.draw(stage, &pass)
                let accents = pass.shapes.filter(\.isAccent)
                #expect(accents.allSatisfy { !$0.reach.intersects(stage.line) } && (count == 30 || !accents.isEmpty), "\(kind) \(y) \(count)")
            }
        }
    }

    @Test("Each syllable switches on the next lamp at its start, and it stays on") func lamps() throws {
        let durations = [30, 45, 20, 60, 25, 40], karaoke = CueKaraoke(
            leadCs: 40, syllables: durations.map { .init(text: "la ", durationCs: $0) }, tagStyle: .kf, style: KaraokeStyle().animated(Scenes.animation(.cockpitIndicatorLamps, foreground: false))
        )
        let events = Song.events(karaoke), on = events.compactMap { event -> (x: Double, start: Int)? in
            guard let match = event.text.firstMatch(of: /\\t\((\d+),(\d+),\\1c&H[0-9A-F]+&\)/), let start = Int(match.output.1), let x = event.numbers("pos").first?.first else { return nil }
            #expect(event.start == 100 && event.end == 400)
            return (x, start)
        }
        let starts = durations.indices.map { 400 + 10 * durations[..<$0].reduce(0, +) }
        #expect(on.map(\.start) == starts && zip(on, on.dropFirst()).allSatisfy { $0.x < $1.x })
        // The light around it comes at the same time and stays.
        #expect(Set(events.filter { $0.isShape && $0.start > 100 }.map(\.start)) == Set(starts.map { 100 + $0 / 10 }) && events.allSatisfy { !$0.isShape || $0.end == 400 })
    }

    @Test("Held syllables are the bright ones of the spotlights") func climax() {
        let lengths = [20, 20, 20, 100, 20], karaoke = CueKaraoke(leadCs: 0, syllables: lengths.map { .init(text: "la", durationCs: $0) }, tagStyle: .kf, style: KaraokeStyle().animated(Scenes.animation(.stageSpotlightRig, foreground: false)))
        let beams = Song.events(karaoke).filter { $0.isShape && $0.text.contains(#"\an8"#) && $0.text.contains(#",\1a&H"#) }
        #expect(!beams.isEmpty && beams.allSatisfy { $0.text.contains(#"\t(600,690,\1a&H"#) })
    }

    // MARK: Room

    @Test("With less room a scene has fewer props first, then fewer layers, and never more than its room", arguments: Kind.allCases)
    func thinning(_ kind: Kind) {
        let stage = Scenes.stage(.init(kind, density: 1.5), syllables: 24), ladder = KaraokeScenePass.Detail.ladder
        let steps = ladder.map { detail -> (count: Int, layers: Set<Int>) in
            var pass = KaraokeScenePass(stage, detail: detail)
            kind.draw(stage, &pass)
            return (pass.placed().count, Set(pass.shapes.map(\.layer)))
        }
        #expect(ladder.map(\.actors) == [1, 0.7, 0.45, 0.25, 0.25, 0.25] && ladder.map(\.layers) == [3, 3, 3, 3, 2, 1])
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0.count >= $1.count } && steps[3].count < steps[0].count && steps[5].count < steps[3].count, "\(kind): \(steps.map(\.count))")
        // The first steps keep every layer.
        #expect(steps[..<4].allSatisfy { $0.layers == steps[0].layers } && steps[5].layers == [0])
        for limit in [300, 120, 60, 30, 5, 0] {
            let events = stage.events(limit: limit, top: 5)
            #expect(events.below.count + events.above.count <= limit)
            #expect(limit < steps[5].count || !events.below.isEmpty)
        }
    }

    @Test("A scene only gets what the line leaves of its 5,000 events, and the line loses nothing for it") func pressure() {
        #expect(KaraokeEventBudget.sceneRoom(.init(.citySkylineDusk), beside: 100) == 300 && KaraokeEventBudget.sceneRoom(.init(.citySkylineDusk), beside: 4_900) == 100)
        #expect(KaraokeEventBudget.sceneRoom(.init(.citySkylineDusk), beside: 6_000) == 0)
        var heavy = Milestone20bBudgetTests.heavy
        for count in [12, 60, 110] {
            heavy.scene = nil
            let plain = Milestone20bBudgetTests.line(heavy, syllables: count)
            heavy.scene = .init(.citySkylineDusk)
            let staged = Milestone20bBudgetTests.line(heavy, syllables: count), extra = staged.count - plain.count
            #expect(staged.count <= 5_000 && (0...300).contains(extra), "\(count): \(plain.count) + \(extra)")
            // With a backdrop, the text is above the lowest layer anyway, so every other event is the same.
            #expect(staged.filter { !$0.isShape } == plain.filter { !$0.isShape } && Set(plain.map(\.text)).isSubset(of: Set(staged.map(\.text))))
        }
        // The same on the page, where Romaji and Japanese share the events.
        let page = Milestone20bBudgetTests.page(heavy, syllables: 38)
        heavy.scene = nil
        let plain = Milestone20bBudgetTests.page(heavy, syllables: 38)
        #expect(page.count <= 5_000 && page.count >= plain.count && page.filter { !$0.isShape }.map(\.text) == plain.filter { !$0.isShape }.map(\.text))
    }

    // MARK: Once for a line

    @Test("Romaji, Japanese, ruby, a translation and columns share one scene", arguments: Kind.allCases)
    func once(_ kind: Kind) {
        func page(_ layout: KaraokeLayoutMode, _ isFull: Bool) -> [ScriptEvent] {
            let words = Array("夜空に響く歌声を君に届けよう").map(String.init), line = KaraokeLine(
                index: 0, startMs: 1_000, endMs: 5_000, text: words.joined(), romaji: "yozora ni hibiku", translation: isFull ? "A voice that echoes in the night sky" : "",
                syllables: words.enumerated().map { KaraokeSyllable(text: $1, romaji: "la", durationCs: 27, rubyIndex: $0 < 2 ? 0 : nil) }, rubySpans: [KaraokeRubySpan(base: "夜空", reading: "よぞら", firstSyllable: 0, syllableCount: 2)]
            )
            var config = KaraokeRenderConfig()
            (config.layout, config.showRomaji, config.showTranslation, config.showRuby, config.animation) = (layout, isFull, isFull, isFull, Scenes.animation(kind, foreground: false))
            return KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        }
        for layout in [KaraokeLayoutMode.classicFansub, .verticalRight] {
            let full = page(layout, true), alone = page(layout, false), shapes = Scenes.shapes(full)
            #expect(shapes.count == Scenes.shapes(alone).count && (12...300).contains(shapes.count), "\(kind) \(layout)")
            #expect(Set(full.filter { !$0.isShape }.map(\.style)).count >= 4 && full.filter { !$0.isShape }.allSatisfy { $0.layer > 0 }, "\(kind) \(Set(full.map(\.style)))")
            #expect(shapes.allSatisfy { $0.layer == 0 } && full.flatMap { PlayerRules.problems($0) } == [])
        }
    }

    @Test("Two vocalists of one line have one scene, also when only the second one brings it", arguments: [true, false])
    func vocalists(_ isBoth: Bool) async throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block) { cast in
            cast.profiles[0].style.animation = isBoth ? Scenes.animation(.cockpitIndicatorLamps) : KaraokeAnimation(beats: [.pop: .init()])
            cast.profiles[1].style.animation = Scenes.animation(.cockpitIndicatorLamps)
            cast.assign([cast.profiles[1].id], toSyllables: [3, 4], of: block.lines[0].id)
        }
        block = try await ImportedKaraokeBlockEngine.reapply(block).block
        let rows = block.effects.filter { $0.actor == "Aki" }, shapes = rows.filter { $0.text.contains(#"\p1}"#) }
        // One lamp for each of the five syllables, and the text of both above them.
        #expect(shapes.count { $0.text.contains(#/\\t\(\d+,\d+,\\1c/#) } == 5 && Set(shapes.filter { $0.layer == 0 }.map(\.style)).count == 1)
        #expect(Set(rows.filter { !$0.text.contains(#"\p1}"#) }.map(\.style)).count == 2 && rows.allSatisfy { $0.text.contains(#"\p1}"#) || $0.layer > 0 })
    }

    @Test("Two texts that are sung together have one scene, and plain lines stay above it") func paired() {
        let animation = Scenes.animation(.festivalLanternCanopy), one = Scenes.events([Scenes.cue(1, 1_000..<4_000, animation)])
        let pair = Scenes.events([Scenes.cue(1, 1_000..<4_000, animation), Scenes.cue(2, 1_000..<4_000, animation, zone: .top, style: "Japanese")])
        #expect(Scenes.shapes(pair).count == Scenes.shapes(one).count && pair.count { !$0.isShape } == 2 * one.count { !$0.isShape })
        let beside = Scenes.events([Scenes.cue(1, 1_000..<4_000, animation), ExportableSubtitleCue(index: 2, startMs: 1_000, endMs: 4_000, text: "Your song")])
        #expect(beside.last?.letters == "Your song" && beside.last?.layer == 1)
    }

    // MARK: Two lines

    private static func handoff(_ first: Kind, _ second: Kind, gap: Int = 200) -> [ScriptEvent] {
        let choreography = KaraokeLineChoreography(transition: .init(handoff: .knockOff))
        return Scenes.events([
            Scenes.cue(1, 1_000..<4_000, Scenes.animation(first, choreography: choreography)), Scenes.cue(2, 4_000 + gap..<7_000 + gap, Scenes.animation(second, choreography: choreography), text: "sora no uta"),
        ])
    }

    @Test("In a handoff one scene fades out while the other fades in, and together they are never more than one alone", arguments: zip(Kind.allCases, Kind.allCases.dropFirst()))
    func crossfade(_ first: Kind, _ second: Kind) {
        let events = Self.handoff(first, second), shapes = Scenes.shapes(events), text = events.filter { !$0.isShape }
        // Both lines have the screen for 360 ms, around the middle of the gap. The second text only comes in when the first one is hit.
        let start = 392, end = 428
        #expect(text.contains { $0.end == end } && text.contains { (start..<end).contains($0.start) })
        let old = shapes.filter { $0.start < start }, new = shapes.filter { $0.start >= start }
        let alone = [first, second].map { Scenes.peak(Scenes.shapes(Self.handoff($0, $0, gap: 3_000)).filter { $0.start < 450 }) }
        #expect(Scenes.peak(shapes) <= alone.max() ?? 0, "\(Scenes.peak(shapes)) of \(alone)")
        #expect(old.allSatisfy { $0.end <= end } && !new.isEmpty)
        // What is there for all of the change takes all of it.
        let leaving = old.filter { $0.end == end }, coming = new.filter { $0.start == start }
        #expect(!leaving.isEmpty && leaving.allSatisfy { $0.text.contains(#/\\fad\(\d+,360\)/#) }, "\(first)")
        #expect(!coming.isEmpty && coming.filter { $0.end > end }.allSatisfy { $0.text.contains(#/\\fad\(360,\d+\)/#) }, "\(second)")
        #expect(shapes.flatMap { PlayerRules.problems($0) + Song.problems($0, start: 0, end: 800) } == [])
    }

    @Test("Two lines with the same scene hand it over at one moment, without a fade and never twice", arguments: Kind.allCases)
    func seam(_ kind: Kind) {
        let shapes = Scenes.shapes(Self.handoff(kind, kind))
        // In the middle of the 360 ms, which start 80 ms before the first line ends.
        let cut = 410, old = shapes.filter { $0.start < cut }, new = shapes.filter { $0.start >= cut }
        #expect(!old.isEmpty && !new.isEmpty && old.allSatisfy { $0.end <= cut } && old.contains { $0.end == cut } && new.contains { $0.start == cut })
        #expect(old.filter { $0.end == cut && $0.start < 150 }.allSatisfy { !$0.text.contains("\\fad") || $0.text.contains(#/\\fad\(\d+,0\)/#) }, "\(kind)")
        #expect(new.filter { $0.start == cut && $0.end > 650 }.allSatisfy { !$0.text.contains("\\fad") || $0.text.contains(#/\\fad\(0,\d+\)/#) }, "\(kind)")
    }

    @Test("There is one stage on screen, whatever the lines do") func plans() {
        let lamps = KaraokeLineScene(.cockpitIndicatorLamps), sky = KaraokeLineScene(.starlitNightSky)
        func plans(_ lines: [(Range<Int>, KaraokeLineScene?)]) -> [KaraokeScenePlan] { KaraokeScenePlan.plans(lines.map { .init(sungMs: $0.0, shownMs: $0.0, scene: $0.1) }) }
        #expect(plans([(0..<1_000, lamps), (2_000..<3_000, sky)]) == [.alone, .alone])
        #expect(plans([(0..<1_000, lamps), (1_000..<2_000, sky)]) == [.alone, .alone], "They only touch")
        #expect(plans([(0..<1_000, lamps), (1_000..<2_000, lamps)]) == [.init(after: .seam(ms: 0)), .init(before: .seam(ms: 0))])
        #expect(plans([(0..<1_000, lamps), (700..<2_000, lamps)]) == [.init(after: .seam(ms: 150)), .init(before: .seam(ms: 150))])
        #expect(plans([(0..<1_000, lamps), (700..<2_000, sky)]) == [.init(after: .crossfade(ms: 300)), .init(before: .crossfade(ms: 300))])
        // A line inside of another one, and a pair whose second text ends later.
        #expect(plans([(0..<3_000, lamps), (1_000..<2_000, sky)]).map(\.isDrawn) == [true, false])
        #expect(plans([(0..<3_000, lamps), (100..<3_100, lamps)]).map(\.isDrawn) == [true, false])
        #expect(plans([(0..<3_000, nil), (0..<3_000, sky)]) == [.alone, .alone], "The one that has a scene shows it")
    }

    // MARK: Presets and search

    @Test("Eight presets go last, are calm enough for players, and belong to nobody else") func presets() throws {
        let presets = KaraokePresetCategory.lineScenes.presets
        #expect(KaraokePresetCategory.allCases[44] == .lineScenes && KaraokePresetCategory.allCases.count == 53 && KaraokePreviewSample.version == 25)
        #expect(presets.count == 8 && KaraokeAnimationPreset.curated.count == 619 && Array(KaraokeAnimationPreset.curated[475..<483]) == presets)
        #expect(Set(presets.compactMap(\.animation.scene?.kind)).isSuperset(of: KaraokeLineSceneKind.Family.places.kinds) && Set(presets.compactMap(\.animation.scene?.kind)).count == 8)
        for preset in presets {
            #expect(OwnedWords.found(in: preset.name) == [] && preset.animation.audioReactive == nil && preset.palette != nil && preset.complexity != .light, "\(preset.name)")
            #expect(preset.animation.usualEventCount(fill: preset.fill ?? .kf) < 400, "\(preset.name): \(preset.animation.usualEventCount(fill: preset.fill ?? .kf))")
            #expect(PlayerRules.problems(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)), width: 1_920, height: 1_080) == [])
            #expect(PlayerRules.problems(KaraokePreviewSample(preset).script, width: 1_280, height: 720) == [], "\(preset.name) card")
            #expect(try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset))).presets == [preset])
        }
    }

    @Test("Scenes and their presets are found by name, by what they show, and with a typo", arguments: [
        ("line scene", "Cockpit Indicator Lamps"), ("skylne", "City Skyline Dusk"), ("chochin", "Festival Lantern Canopy"), ("synthwave", "Cyber Grid Horizon"), ("steampunk", "Clockwork Brass Gears"),
        ("ocean", "Ocean Swell Horizon"), ("constellation", "Starlit Night Sky"), ("spotlight", "Stage Spotlight Rig"), ("dashboard", "Cockpit Indicator Lamps"), ("honeycomb", "Amber Barrier Grid"),
        ("rainbow crystal", "Prism Beacon Array"), ("monolith", "Horizon Monolith Grid"), ("chains", "Chained Stage Frame"),
    ])
    func search(_ query: String, _ title: String) {
        let hits = KaraokeSearchEngine.search(query: query, in: KaraokeSearchIndex(KaraokeSearchCatalog.effects))
        #expect(hits.prefix(12).contains { $0.item.title == title }, "\(query): \(hits.prefix(12).map(\.item.title))")
        for hit in hits { #expect(OwnedWords.found(in: hit.matchedTag ?? "") == []) }
        let presets = KaraokeSearchEngine.search(query: "line scene", in: KaraokeSearchIndex(KaraokeSearchCatalog.presets)).map(\.item.title)
        #expect(KaraokePresetCategory.lineScenes.presets.allSatisfy { presets.contains($0.name) })
    }
}
