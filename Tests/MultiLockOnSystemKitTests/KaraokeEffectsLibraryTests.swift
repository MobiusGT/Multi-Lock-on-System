import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import Testing

/// One `Dialogue:` line of a script.
private struct ScriptEvent: Equatable {
    var layer: Int
    var start: Int
    var end: Int
    var style: String
    var text: String

    init(_ line: Substring) {
        let parts = line.dropFirst("Dialogue: ".count).split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false).map(String.init)
        func cs(_ time: String) -> Int {
            let digits = time.split(whereSeparator: { ":.".contains($0) }).compactMap { Int($0) }
            return ((digits[0] * 60 + digits[1]) * 60 + digits[2]) * 100 + digits[3]
        }
        (layer, start, end, style, text) = (Int(parts[0])!, cs(parts[1]), cs(parts[2]), parts[3], parts[9])
    }

    var letters: String { text.replacing(/\{[^}]*\}/, with: "") }
    var isShape: Bool { text.contains(#"\p1}"#) }

    /// All groups of numbers of a tag such as `\clip`.
    func numbers(_ tag: String) -> [[Double]] {
        text.components(separatedBy: "\\\(tag)(").dropFirst().compactMap { $0.split(separator: ")").first?.split(separator: ",").compactMap { Double($0) } }
    }
}

private enum Song {
    static let usual = KaraokeEffectAmount()

    /// `sora ni saku hana` in 3 seconds: 7 syllables.
    static func karaoke(_ animation: KaraokeAnimation, _ fill: KaraokeTagStyle = .kf, lead: Int = 60, style: KaraokeStyle = KaraokeStyle()) -> CueKaraoke {
        CueKaraoke(
            leadCs: lead, syllables: ["so", "ra ", "ni ", "sa", "ku ", "ha", "na"].map { .init(text: $0, durationCs: 28) }, tagStyle: fill,
            style: style.animated(animation)
        )
    }

    static func script(_ karaoke: CueKaraoke, end: Int = 4_000, width: Int = 1_920, height: Int = 1_080) -> String {
        let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: end, text: karaoke.text, karaoke: karaoke)
        return ASSExporter.render([cue], options: SubtitleExportOptions(videoWidth: width, videoHeight: height))
    }

    static func events(_ karaoke: CueKaraoke, end: Int = 4_000, width: Int = 1_920, height: Int = 1_080) -> [ScriptEvent] {
        script(karaoke, end: end, width: width, height: height).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
    }

    /// Everything that libass needs to read an event: whole override blocks, whole brackets, and numbers that are numbers.
    static func problems(_ event: ScriptEvent, end: Int) -> [String] {
        let text = event.text
        var problems: [String] = []
        if event.start >= event.end || event.start < 100 || event.end > end { problems.append("times") }
        if text.count(where: { $0 == "{" }) != text.count(where: { $0 == "}" }) || text.count(where: { $0 == "(" }) != text.count(where: { $0 == ")" }) { problems.append("brackets") }
        if text.contains("nan") || text.contains("inf") { problems.append("numbers") }
        // An event has one place, and moves once.
        if text.count(of: "\\pos(") + text.count(of: "\\move(") > 1 { problems.append("places") }
        // `\t` inside of `\t` is nothing that a player reads.
        if text.contains(#/\\t\([^()]*\\t\(/#) { problems.append("nested") }
        for clip in event.numbers("clip") where clip.count != 4 || clip[0] > clip[2] || clip[1] > clip[3] { problems.append("clip \(clip)") }
        for move in event.numbers("move") where move.count != 4 && move.count != 6 || move.count == 6 && (move[4] < 0 || move[5] < move[4] || move[5] > Double(event.end - event.start) * 10) {
            problems.append("move \(move)")
        }
        return problems
    }
}

private extension String {
    func count(of part: String) -> Int { components(separatedBy: part).count - 1 }
}

// MARK: - The four slots

@Suite("19g Karaoke effects, slot by slot")
struct KaraokeEffectSlotTests {
    @Test("There are 12 entrances and exits, 6 fills, 13 beats, 12 shapes and 7 paths")
    func counts() {
        #expect(KaraokeLineEffect.allCases.count == 12 && KaraokeFillMode.allCases.count == 6 && KaraokeBeatEffect.allCases.count == 13)
        #expect(KaraokeParticleShape.allCases.count == 12 && KaraokeParticlePath.allCases.count == 7)
        for mode in KaraokeFillMode.allCases { #expect(KaraokeFillMode(tag: mode.tag, effect: mode.effect) == mode) }
    }

    @Test("Every effect alone makes events that a player can read, with and without a glow and for a line that is too short", arguments: KaraokeAnimationPreset.singles)
    func singles(_ preset: KaraokeAnimationPreset) {
        for fill in KaraokeTagStyle.allCases {
            for style in [KaraokeStyle(), KaraokeStyle.presets[1]] {
                for end in [4_000, 1_300, 1_040] {
                    let events = Song.events(Song.karaoke(preset.animation, fill, lead: end == 4_000 ? 60 : 0, style: style), end: end)
                    #expect(!events.isEmpty)
                    for event in events { #expect(Song.problems(event, end: end / 10) == [], "\(event)") }
                }
            }
        }
    }

    // MARK: Entrances and exits

    @Test("Letters rise one after the other, and a syllable is whole again before it is sung")
    func stagger() throws {
        let events = Song.events(Song.karaoke(KaraokeAnimation(entrances: [.splitCharStagger: Song.usual]), .k))
        // The events of `na` are the last ones: two letters, and then the syllable before, while and after it is sung.
        let last = Array(events.suffix(5))
        #expect(last.map(\.letters) == ["n", "a", "na", "na", "na"])
        // 35 ms from letter to letter: the 13th of them after 420 ms.
        #expect(last[0].start == 142 && last[1].start == 145 && last[2].start == last[0].end && last[2].end == last[3].start, "\(last.map { ($0.start, $0.end) })")
        #expect(last[0].text.contains(#"\t(0,180,\alpha&H00&)"#) && last[0].numbers("move")[0][1] > last[0].numbers("move")[0][3])
        // Without a lead the first syllable has no time for single letters, so it comes as a whole.
        let first = Song.events(Song.karaoke(KaraokeAnimation(entrances: [.splitCharStagger: Song.usual]), .k, lead: 0))
        #expect(first[0].letters == "so" && first[0].start == 100 && first[0].text.contains(#"\t(0,180,\alpha&H00&)"#))
        let out = Song.events(Song.karaoke(KaraokeAnimation(exits: [.splitCharStagger: Song.usual]), .k)).filter { $0.letters.count == 1 }
        #expect(out.map(\.letters).joined() == "soranisakuhana" && out.last?.end == 400 && zip(out, out.dropFirst()).allSatisfy { $0.end <= $1.end })
    }

    @Test("The line unfolds, falls into place, and its halves meet")
    func newMoves() throws {
        let flip = Song.events(Song.karaoke(KaraokeAnimation(entrances: [.flip3D: Song.usual], exits: [.flip3D: Song.usual])))
        #expect(flip.count == 1 && flip[0].text.hasPrefix(#"{\frx90\t(0,420,\frx0)\t(2580,3000,\frx-90)}"#))
        let drop = Song.events(Song.karaoke(KaraokeAnimation(entrances: [.dropBounce: Song.usual])))
        // 36 pixels of a 720p video are 54 here.
        #expect(drop.count == 1 && drop[0].numbers("move") == [[960, 990, 960, 1_044, 0, 240]])
        #expect(drop[0].text.contains(#"\t(240,300,\fscx112\fscy88)\t(300,400,\fscx100\fscy100)"#))
        let halves = Song.events(Song.karaoke(KaraokeAnimation(entrances: [.splitHalfConverge: Song.usual]))).filter { $0.start == 100 }
        let moves = halves.map { $0.numbers("move")[0] }
        #expect(halves.map(\.letters) == ["so", "ra", "ni", "sa", "ku", "ha", "na"])
        let sides = moves.map { $0[0] < $0[2] }
        #expect(sides.first == true && sides.last == false && sides == sides.sorted { $0 && !$1 })
        #expect(moves.allSatisfy { abs(abs($0[0] - $0[2]) - 60) < 0.11 && $0[4...] == [0, 420] })
    }

    @Test("A typewriter opens its clip in steps, from letter to letter, and a second row waits for the first one")
    func typewriter() throws {
        let events = Song.events(Song.karaoke(KaraokeAnimation(entrances: [.typewriterReveal: Song.usual]), .k)), clips = events[0].numbers("clip")
        try #require(events.count == 1 && clips.count == 15)
        #expect(clips[0][0] == clips[0][2] && zip(clips, clips.dropFirst()).allSatisfy { $0[2] < $1[2] && $0[0] == $1[0] })
        #expect(events[0].text.contains(#"\t(30,40,\clip("#) && events[0].text.contains(#"\t(80,90,\clip("#))
        // Each step ends where a letter does.
        let ends = RenderedWidthMeasureEngine.measureSyllables(["so"], config: RenderedWidthMeasureConfig(fontName: "Arial", fontSize: 52))[0].glyphWidth
        let half = RenderedWidthMeasureEngine.measureSyllables(["sora ni saku hana"], config: RenderedWidthMeasureConfig(fontName: "Arial", fontSize: 52))[0].glyphWidth / 2
        #expect(abs(clips[2][2] - (960 - half + ends)) <= 1)

        let words = (0..<24).map { _ in CueKaraoke.Syllable(text: "hana ", durationCs: 10) }
        let long = CueKaraoke(leadCs: 200, syllables: words, tagStyle: .k, style: KaraokeStyle().animated(KaraokeAnimation(entrances: [.typewriterReveal: Song.usual])))
        let rows = Song.events(long, end: 9_000).filter { $0.start == 100 }
        let open = rows.map { event in (y: event.numbers("pos")[0][1], from: Int(event.text.firstMatch(of: /\\t\((\d+),/)?.1 ?? "") ?? -1) }
        #expect(rows.count == 24 && Set(open.map(\.y)).count == 2 && zip(open, open.dropFirst()).allSatisfy { $0.from < $1.from && $0.y <= $1.y })
    }

    @Test("A slanted edge is six strips that follow each other")
    func diagonal() throws {
        let events = Song.events(Song.karaoke(KaraokeAnimation(entrances: [.diagonalWipe: Song.usual], exits: [.diagonalWipe: Song.usual])))
        #expect(events.count == KaraokeLineAnimator.bandCount && events.allSatisfy { $0.start == 100 && $0.end == 400 && $0.letters == "sora ni saku hana" })
        let strips = events.map { $0.numbers("clip")[0] }, starts = events.compactMap { Int($0.text.firstMatch(of: /\\t\((\d+),/)?.1 ?? "") }
        #expect(zip(strips, strips.dropFirst()).allSatisfy { $0[3] == $1[1] + 1 } && starts == starts.sorted() && starts[0] < starts[5])
        // While they are sung, the syllables of a split line are whole.
        let split = Song.events(Song.karaoke(KaraokeAnimation(entrances: [.diagonalWipe: Song.usual], beats: [.pop: Song.usual])))
        #expect(split.count(where: { $0.start == 100 }) == 7 * 6 && split.filter { $0.start > 100 }.allSatisfy { !$0.text.contains("\\clip(") })
    }

    // MARK: Fills

    @Test("A gradient is six bands from the first color to the second, without a gap between them and without a drawing")
    func gradient() throws {
        let animation = KaraokeAnimation(fillEffect: .verticalGradient), style = KaraokeStyle(primaryHex: "#FF0000", secondaryHex: "#0000FF")
        let events = Song.events(Song.karaoke(animation, style: style)), clips = events.map { $0.numbers("clip")[0] }
        #expect(events.count == 6 && events.allSatisfy { !$0.isShape && $0.text.contains(#"{\kf28}so"#) })
        #expect(clips[0][1] == 0 && clips[5][3] == 1_080 && zip(clips, clips.dropFirst()).allSatisfy { $0[3] == $1[1] && $0[1] < $0[3] })
        let reds = events.compactMap { $0.text.firstMatch(of: /\\1c&H([0-9A-F]{2})00([0-9A-F]{2})&/).map { (Int($0.1, radix: 16)!, Int($0.2, radix: 16)!) } }
        #expect(reds.count == 6 && zip(reds, reds.dropFirst()).allSatisfy { $0.0 < $1.0 && $0.1 > $1.1 })
        // The glow has one color, so it stays whole.
        let glowing = Song.events(Song.karaoke(animation, style: KaraokeStyle.presets[1]))
        #expect(glowing.count(where: { $0.style.hasSuffix("Glow Glow") }) == 1 && glowing.count == 7)
        // Syllables that come next have one color too.
        let split = Song.events(Song.karaoke(KaraokeAnimation(beats: [.pop: Song.usual], fillEffect: .verticalGradient)))
        #expect(split.count { $0.letters == "na" } == 1 + 6 + 6)
    }

    @Test("A double glow is an event of its own below each syllable, and the sweep stays whole")
    func doubleGlow() {
        let events = Song.events(Song.karaoke(KaraokeAnimation(fillEffect: .dualLayerGlow)))
        #expect(events.count == 8 && events.last?.letters == "sora ni saku hana" && events.prefix(7).map(\.letters) == ["so", "ra", "ni", "sa", "ku", "ha", "na"])
        #expect(events.prefix(7).allSatisfy { $0.text.contains(#"\3a&H80&"#) && $0.text.contains(#"\blur6"#) && $0.layer == 0 } && events[0].start == 160)
    }

    @Test("A reverse fade lights a syllable up and gives it back the second color")
    func reverseFade() {
        let events = Song.events(Song.karaoke(KaraokeAnimation(fillEffect: .reverseFade), .k)).filter { $0.letters == "ra" }
        #expect(events.count == 3 && events[0].text.contains(#"\1c&HFFFFFF&"#) && events[2].text.contains(#"\1c&HFFFFFF&"#))
        #expect(events[1].text.contains(#"\1c&HFFC85E&\3c&H141414&\t(0,280,\1c&HFFFFFF&\3c&H141414&)"#))
    }

    // MARK: Beats

    @Test("What the new beats do to a syllable", arguments: [
        (KaraokeBeatEffect.elasticSquashStretch, #"\t(0,70,\fscx118\fscy84)\t(70,154,\fscx94\fscy108)\t(154,280,\fscx100\fscy100)"#),
        (.spin3D, #"\t(0,280,\fry360)"#),
        (.rainbowHueCycle, #"\t(0,70,"#),
    ])
    func newBeats(_ beat: KaraokeBeatEffect, _ tags: String) throws {
        let events = Song.events(Song.karaoke(KaraokeAnimation(beats: [beat: Song.usual]), .k)).filter { $0.letters == "ra" }
        try #require(events.count == 3)
        #expect(events[1].text.contains(tags), "\(events[1].text)")
        // It is as before once it was sung.
        #expect(!events[2].text.contains("\\fry") && !events[2].text.contains("\\fscx") && !events[2].text.contains("\\1c"))
    }

    @Test("A strong spin tumbles over, and a rainbow has four different colors")
    func variants() throws {
        let spin = Song.events(Song.karaoke(KaraokeAnimation(beats: [.spin3D: KaraokeEffectAmount(intensity: 1.5)]), .k))
        #expect(spin.contains { $0.text.contains(#"\frx360"#) } && !spin.contains { $0.text.contains(#"\fry"#) })
        for color in ["&HFFC85E&", "&HFFFFFF&", "&H0000FF&", "&H000000&"] {
            let stops = KaraokeLineAnimator.rainbow(color, intensity: 1)
            #expect(stops.count == 5 && stops[0] == color && stops[4] == color && Set(stops[1...3]).count == 3 && stops.allSatisfy { $0.count == 9 })
        }
    }

    @Test("A syllable shakes in small moves, and a sweep shakes without being cut")
    func shake() throws {
        let animation = KaraokeAnimation(beats: [.shakeJitter: Song.usual])
        let moves = Song.events(Song.karaoke(animation, .k)).filter { $0.letters == "ra" }.filter { !$0.numbers("move").isEmpty }
        #expect((4...6).contains(moves.count) && moves.allSatisfy { let move = $0.numbers("move")[0]; return abs(move[0] - move[2]) <= 12 && abs(move[1] - move[3]) <= 12 })
        #expect(zip(moves, moves.dropFirst()).allSatisfy { $0.end == $1.start && $0.numbers("move")[0][2...3] == $1.numbers("move")[0][0...1] })
        let sweep = Song.events(Song.karaoke(animation, .kf)).filter { $0.letters == "ra" }
        #expect(sweep.count == 3 && sweep[1].text.contains(#"\kf28}"#) && sweep[1].text.count(of: "\\frz") >= 4)
    }

    @Test("An afterimage is one faint copy below each syllable")
    func afterimage() {
        let events = Song.events(Song.karaoke(KaraokeAnimation(beats: [.ghostAfterimage: Song.usual]), .k)), copies = events.filter { $0.text.contains(#"\alpha&H90&"#) }
        #expect(copies.count == 7 && events.prefix(7) == copies[...] && copies.allSatisfy { $0.text.contains(#"\t(\fscx130\fscy130\alpha&HFF&)"#) && $0.layer == 0 })
    }

    // MARK: Particles

    @Test("Every shape on every path is readable, always the same, inside of the line and within the limits", arguments: KaraokeParticleShape.allCases, KaraokeParticlePath.allCases)
    func particles(_ shape: KaraokeParticleShape, _ path: KaraokeParticlePath) throws {
        #expect(shape.drawing.wholeMatch(of: /m -?\d+ -?\d+( [lb]( -?\d+ -?\d+)+)+/) != nil)
        let points = shape.drawing.split(separator: " ").compactMap { Double($0) }
        #expect(points.count.isMultiple(of: 2) && points.allSatisfy { abs($0) <= 12 })
        let karaoke = Song.karaoke(KaraokeAnimation(particles: .init(shape: shape, path: path, density: 1))), events = Song.events(karaoke)
        #expect(events == Song.events(karaoke))
        let shapes = events.filter(\.isShape)
        #expect(!shapes.isEmpty && shapes.count <= 7 * KaraokeParticleLayer.maxPerSyllable && events.count == shapes.count + 1)
        #expect(events.first { !$0.isShape }?.text == #"{\k60}{\kf28}so{\kf28}ra {\kf28}ni {\kf28}sa{\kf28}ku {\kf28}ha{\kf28}na"#)
        for event in shapes {
            #expect(Song.problems(event, end: 400) == [], "\(event)")
            #expect(event.text.hasSuffix(#"\p1}\#(shape.drawing){\p0}"#) && event.text.hasPrefix(#"{\an5"#))
        }
        // Fewer with less density, and another line has its shapes elsewhere.
        let few = Song.events(Song.karaoke(KaraokeAnimation(particles: .init(shape: shape, path: path, density: 0.25))))
        #expect(few.count < events.count)
        var other = karaoke
        other.syllables[0].text = "to"
        #expect(Song.events(other).filter(\.isShape) != shapes)
    }

    @Test("A very long line has at most 400 events of shapes, on all of its syllables", arguments: KaraokeParticlePath.allCases)
    func limit(_ path: KaraokeParticlePath) {
        let line = CueKaraoke(
            leadCs: 10, syllables: (0..<120).map { _ in .init(text: "la", durationCs: 10) },
            style: KaraokeStyle(fontSize: 12).animated(KaraokeAnimation(particles: .init(path: path, density: 1)))
        )
        let shapes = Song.events(line, end: 15_000).filter(\.isShape)
        #expect(shapes.count <= KaraokeParticleLayer.maxEventsPerLine && shapes.count >= 300)
        #expect(shapes.contains { $0.start > 1_250 })
        for density in [0.25, 0.5, 1, 9, .nan] { #expect((1...12).contains(KaraokeParticleLayer(path: path, density: density).count(syllables: 7, limit: 400))) }
    }

    @Test("Shapes are as large in 720p as in 4K, for the size of the picture")
    func resolution() throws {
        let karaoke = Song.karaoke(KaraokeAnimation(particles: .init(path: .twinkleHalo)))
        func sizes(_ width: Int, _ height: Int) -> [Double] {
            Song.events(karaoke, width: width, height: height).filter(\.isShape).compactMap { $0.text.firstMatch(of: /\\fscx([\d.]+)/).flatMap { Double($0.1) } }
        }
        let small = sizes(1_280, 720), large = sizes(3_840, 2_160)
        #expect(small.count == large.count && small.allSatisfy { (60...100).contains($0) } && zip(small, large).allSatisfy { abs($0 * 3 - $1) < 0.2 })
    }

    @Test("Colors of the shapes: their own, or those of the line")
    func particleColors() {
        let own = Song.script(Song.karaoke(KaraokeAnimation(particles: .init(density: 1, primaryHex: "#112233", accentHex: "#445566"))))
        #expect(own.contains(#"\1c&H332211&"#) && own.contains(#"\1c&H665544&"#))
        #expect(Song.script(Song.karaoke(KaraokeAnimation(particles: .init(density: 1)))).contains(#"\1c&HFFC85E&\bord0"#))
    }

    // MARK: Storage

    @Test("An animation of 19d-2 reads and writes as before, and the new slots come back")
    func storage() throws {
        let old = #"{"beats":{"pop":{"intensity":1,"speed":1}},"entrances":{"fade":{"intensity":1,"speed":1}}}"#
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let decoded = try JSONDecoder().decode(KaraokeAnimation.self, from: Data(old.utf8))
        #expect(decoded == KaraokeAnimation(entrances: [.fade: Song.usual], beats: [.pop: Song.usual]) && decoded.particles == nil && decoded.fillEffect == nil)
        #expect(try String(decoding: encoder.encode(decoded), as: UTF8.self) == old)
        for preset in KaraokeAnimationPreset.curated { #expect(try JSONDecoder().decode(KaraokeAnimationPreset.self, from: JSONEncoder().encode(preset)) == preset) }
        let odd = #"{"fillEffect":"plaid","particles":{"shape":"teapot","path":"risingFloat"},"beats":{"spin3D":{}}}"#
        #expect(try JSONDecoder().decode(KaraokeAnimation.self, from: Data(odd.utf8)) == KaraokeAnimation(beats: [.spin3D: Song.usual]))
        let wild = try JSONDecoder().decode(KaraokeParticleLayer.self, from: Data(#"{"shape":"star","path":"risingFloat","density":40,"scale":-1}"#.utf8))
        #expect(wild.density == 1 && wild.scale == 0.5 && wild.primaryHex.isEmpty)
        #expect(!KaraokeAnimation(fillEffect: .verticalGradient).isEmpty && !KaraokeAnimation(particles: .init()).isEmpty)
    }

    // MARK: The Karaoke page

    @Test("The page draws every preset in all layouts, and a translation only comes and goes", arguments: KaraokeLayoutMode.allCases)
    func page(_ layout: KaraokeLayoutMode) throws {
        var syllables: [KaraokeSyllable] = []
        for (kana, romaji) in [("そ", "so"), ("ら", "ra"), ("に", "ni"), ("さ", "sa"), ("く", "ku")] {
            syllables.append(KaraokeSyllable(text: kana, romaji: romaji, durationCs: 50, spaceBefore: romaji == "ni" || romaji == "sa"))
        }
        let line = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 4_000, text: "そらにさく", romaji: "sora ni saku", translation: "Blooming in the sky", syllables: syllables
        )
        for preset in KaraokeAnimationPreset.curated {
            var config = KaraokeRenderConfig()
            (config.layout, config.tagStyle, config.animation) = (layout, preset.fill ?? .kf, preset.animation)
            let events = KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
            #expect(events.count(where: \.isShape) <= KaraokeParticleLayer.maxEventsPerLine)
            for event in events { #expect(Song.problems(event, end: 400) == [], "\(preset.name): \(event)") }
            let translation = events.filter { $0.letters.contains("Blooming") }
            #expect((1...12).contains(translation.count) && translation.allSatisfy { $0.letters == "Blooming in the sky" && !$0.text.contains(#"\an5"#) })
        }
    }
}

// MARK: - The gallery

@Suite("19g Karaoke gallery")
struct KaraokeGalleryTests {
    @Test("There are 36 presets in 8 categories, all different, with names of their own")
    func gallery() {
        let curated = KaraokeAnimationPreset.curated
        #expect(curated.count == 36 && Set(curated.map(\.name)).count == 36 && Set(curated.map(\.animation)).count == 36)
        #expect(KaraokePresetCategory.allCases.map(\.presets.count) == [4, 5, 5, 5, 5, 4, 4, 4])
        #expect(curated.allSatisfy { $0.fill != nil && !$0.animation.isEmpty && KaraokePresetCategory(of: $0.name) != nil })
        #expect(KaraokePresetCategory(of: "Classic Sweep") == nil && KaraokePresetCategory(of: "Falling Sakura") == .romancePetals)
        #expect(Set(curated.compactMap(\.animation.particles?.path)) == Set(KaraokeParticlePath.allCases))
        #expect(Set(curated.map { KaraokeFillMode(tag: $0.fill ?? .kf, effect: $0.animation.fillEffect) }) == Set(KaraokeFillMode.allCases))
        #expect(Set(curated.flatMap { $0.animation.entrances.keys }).isSuperset(of: [.splitCharStagger, .flip3D, .dropBounce, .typewriterReveal, .diagonalWipe, .splitHalfConverge]))
    }

    @Test("Every preset is an .ass file that a player can read, at any size and for lines of any length", arguments: KaraokeAnimationPreset.curated)
    func valid(_ preset: KaraokeAnimationPreset) throws {
        for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
            for (end, lead) in [(4_000, 60), (2_000, 0), (1_200, 0)] {
                for style in [KaraokeStyle(), KaraokeStyle.presets[1]] {
                    let karaoke = Song.karaoke(preset.animation, preset.fill ?? .kf, lead: lead, style: style), events = Song.events(karaoke, end: end, width: width, height: height)
                    for event in events { #expect(Song.problems(event, end: end / 10) == [], "\(event)") }
                    #expect(events.count(where: \.isShape) <= KaraokeParticleLayer.maxEventsPerLine)
                    // The line is there from its start to its end.
                    let text = events.filter { !$0.isShape }
                    #expect(text.map(\.start).min() == 100 && text.map(\.end).max() == end / 10)
                }
            }
        }
        #expect(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)) == Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)))
    }

    @Test("The badge says how much a player has to draw", arguments: KaraokeAnimationPreset.curated)
    func badges(_ preset: KaraokeAnimationPreset) {
        let count = preset.animation.usualEventCount(fill: preset.fill ?? .kf)
        switch preset.complexity {
        case .light: #expect(count <= 2 && preset.animation.particles == nil)
        case .medium: #expect(count <= 80 && (count > 2 || preset.animation.particles != nil))
        case .heavy: #expect(count > 80)
        }
    }

    @Test("Each kind of badge is in the gallery") func allBadges() {
        let badges = Dictionary(grouping: KaraokeAnimationPreset.curated, by: \.complexity).mapValues(\.count)
        #expect(Set(badges.keys) == Set(KaraokeComplexity.allCases), "\(badges)")
        #expect(KaraokePresetCategory.cleanBroadcast.presets.allSatisfy { $0.complexity == .light })
        #expect(KaraokeAnimation.none.complexity(fill: .kf) == .light)
    }

    @Test("A palette colors the line, its glow and its shapes, and adds none of them")
    func palettes() {
        let palette = KaraokeColorPalette.builtIn[2], sakura = KaraokeAnimationPreset.curated.first { $0.name == "Falling Sakura" }!.animation
        let plain = palette.color(KaraokeStyle()), glowing = palette.color(KaraokeStyle.presets[1].animated(sakura))
        #expect(plain.primaryHex == palette.sungHex && plain.secondaryHex == palette.nextHex && plain.outlineHex == palette.outlineHex)
        #expect(plain.glowHex.isEmpty && plain.animation.isEmpty && plain.fontSize == KaraokeStyle().fontSize)
        #expect(glowing.glowHex == palette.accentHex && glowing.animation.particles?.primaryHex == palette.particleHex)
        #expect(KaraokeColorPalette(of: glowing, particles: glowing.animation.particles).looks(like: palette))
        #expect(Set(KaraokeColorPalette.builtIn.map(\.name)).count == KaraokeColorPalette.builtIn.count)
        let hexes = KaraokeColorPalette.builtIn.flatMap { [$0.sungHex, $0.nextHex, $0.outlineHex, $0.particleHex, $0.accentHex] }
        #expect(hexes.allSatisfy { ASSExporter.assColorCode(fromHex: $0) != nil })
    }

    @Test("A file without karaoke does not change by a byte")
    func untouched() {
        let cues = [ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 2_000, text: "Soup."), ExportableSubtitleCue(index: 2, startMs: 3_000, endMs: 4_000, zone: .top, text: "A sign", isTypeset: true)]
        let script = ASSExporter.render(cues, options: SubtitleExportOptions())
        #expect(!script.contains("Karaoke") && !script.contains("\\k") && !script.contains("\\p1"))
        // Syllables without an animation keep their one event.
        #expect(Song.events(Song.karaoke(.none)).map(\.text) == [#"{\k60}{\kf28}so{\kf28}ra {\kf28}ni {\kf28}sa{\kf28}ku {\kf28}ha{\kf28}na"#])
    }
}
