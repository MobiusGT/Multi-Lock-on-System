import CoreGraphics
import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// S-152: what is drawn around a syllable while it is sung, or once behind the whole line.
enum Sung {
    typealias Kind = KaraokeSungFXKind
    static let syllable = Kind.allCases.filter { !$0.isLineWide }, lineWide = Kind.allCases.filter(\.isLineWide)

    static func animation(_ kinds: Kind..., intensity: Double = 1, density: Double = 1, choreography: KaraokeLineChoreography? = nil) -> KaraokeAnimation {
        KaraokeAnimation(choreography: choreography, sungFX: kinds.map { KaraokeSungFX($0, intensity: intensity, density: density) })
    }

    /// A page of one line, with everything that a line can have, or with only its Japanese.
    static func page(_ animation: KaraokeAnimation, _ layout: KaraokeLayoutMode, isFull: Bool) -> [ScriptEvent] {
        let words = Array("夜空に響く歌声を君に届けよう").map(String.init), line = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 5_000, text: words.joined(), romaji: "yozora ni hibiku", translation: isFull ? "A voice that echoes in the night sky" : "",
            syllables: words.enumerated().map { KaraokeSyllable(text: $1, romaji: "la", durationCs: 27, rubyIndex: $0 < 2 ? 0 : nil) }, rubySpans: [KaraokeRubySpan(base: "夜空", reading: "よぞら", firstSyllable: 0, syllableCount: 2)]
        )
        var config = KaraokeRenderConfig()
        (config.layout, config.showRomaji, config.showTranslation, config.showRuby, config.animation) = (layout, isFull, isFull, isFull, animation)
        return KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
    }

    /// The corners of each contour of a drawing.
    static func contours(_ event: ScriptEvent) -> [[CGPoint]] {
        guard let path = event.text.split(separator: "}").last?.split(separator: "{").first else { return [] }
        return path.split(separator: "m ").map { contour in
            let numbers = contour.split(separator: " ").compactMap { Double($0) }
            return stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) }
        }.filter { !$0.isEmpty }
    }

    /// Positive for a contour that runs clockwise on screen.
    static func area(_ points: [CGPoint]) -> Double { points.indices.reduce(0) { $0 + points[$1].x * points[($1 + 1) % points.count].y - points[($1 + 1) % points.count].x * points[$1].y } / 2 }

    /// What is wrong with a drawing: its corner, or the way that it runs.
    static func problems(_ event: ScriptEvent) -> [String] {
        let contours = contours(event), points = contours.flatMap(\.self)
        guard points.count >= 3, let largest = contours.map(area).max(by: { abs($0) < abs($1) }) else { return ["no drawing: \(event.text)"] }
        var found = largest > 0 ? [] : ["runs the wrong way: \(event.text.suffix(80))"]
        if !event.text.contains("\\an5"), abs(points.map(\.x).min() ?? 9) > 0.02 || abs(points.map(\.y).min() ?? 9) > 0.02 { found.append("a corner that is not 0 0: \(event.text)") }
        return found
    }
}

@Suite("20j 60 Sung Effects Batch 1 (E1–E60) & 20 Sung FX Pack Presets")
struct Milestone20jKitTests {
    typealias Kind = KaraokeSungFXKind
    private static let showcases = KaraokePresetCategory.sungEffectsPack.presets

    // MARK: 1. Nothing else changes

    @Test("The 539 earlier curated presets are byte for byte those of 579bd57, but for the five that 20n fixed") func parity() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let presets = PreQAFixes.others(539)
        #expect(presets.count == 534)
        var scripts = SHA256()
        for preset in presets { scripts.update(data: Data(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)).utf8)) }
        // Updated in 21h (S-172) for presets with guide trails and in 21i (S-173) for presets with particles; all others remain byte-identical.
        #expect(Data(scripts.finalize()).base64EncodedString() == "UVbA+lFiiklHHLfhwxgemkHVnbgsy8j8AfJaPhFp+8U=")
        #expect(Data(SHA256.hash(data: try encoder.encode(presets))).base64EncodedString() == "dzPo0utA5v92ydIfyPekvV0qAE0gwzmXOQCMX6CH1nw=")
        #expect(presets.allSatisfy { $0.animation.sungFX.isEmpty && $0.animation.staged == ($0.animation.scene.flatMap { KaraokeStagedScene(scene: $0) }) })
        #expect(KaraokeParticleLayer.maxPerSyllable == 12 && KaraokeEventBudget.hardEventCeiling == 5_000 && KaraokeEventBudget.defaultSceneBudget == 300)
    }

    @Test("The 60 effects are in seven groups in their order, and 16 of them belong to the whole line") func names() {
        #expect(Kind.allCases.count == 128 && Kind.allCases.prefix(60).map(\.number) == Array(1...60))
        #expect(Kind.Family.allCases.prefix(7).map(\.kinds.count) == [11, 10, 9, 10, 7, 5, 8] && Kind.Family.allCases.flatMap(\.kinds) == Kind.allCases)
        #expect(Sung.lineWide.filter { $0.number <= 60 }.map(\.number) == [9, 13, 18, 25, 28, 29, 41, 42, 46, 47, 52, 55, 56, 57, 59, 60])
        #expect(Set(Kind.allCases.map(\.title)).count == 128 && Set(Kind.allCases.map(\.help)).count == 128)
        for text in Kind.allCases.flatMap({ [$0.title, $0.help, $0.tags] }) + Kind.Family.allCases.map(\.title) { #expect(!text.isEmpty && OwnedWords.found(in: text) == [], "\(text)") }
        #expect(Kind.allCases.allSatisfy { !$0.help.hasSuffix(".") })
    }

    @Test("Without an effect a file has no key for one, one of a later version is left out, and values from a file are put into range") func storage() throws {
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        #expect(try !String(decoding: encoder.encode(KaraokeAnimation(particles: .init())), as: UTF8.self).contains("sungFX"))
        #expect(try decoder.decode(KaraokeAnimation.self, from: Data("{}".utf8)).sungFX.isEmpty)
        #expect(try String(decoding: encoder.encode(KaraokeSungFX(.laceFrill)), as: UTF8.self) == #"{"kind":"laceFrill"}"#)
        let odd = try decoder.decode(KaraokeAnimation.self, from: Data(
            ##"{"sungFX":[{"kind":"snowGlobe","intensity":90,"density":-4,"primaryHex":"blue"},{"kind":"effectOfTomorrow"},7,{"kind":"fistBarrage","accentHex":"#112233"}],"beats":{}}"##.utf8
        ))
        #expect(odd.sungFX == [KaraokeSungFX(.fistBarrage, accentHex: "#112233"), KaraokeSungFX(.snowGlobe, intensity: 2, density: 0.5)])
        for broken in [#"{"sungFX":"all"}"#, #"{"sungFX":{"kind":"snowGlobe"}}"#, #"{"sungFX":null}"#] { #expect(try decoder.decode(KaraokeAnimation.self, from: Data(broken.utf8)).sungFX.isEmpty, "\(broken)") }
        for kind in Kind.allCases {
            var animation = KaraokeAnimation()
            animation[sung: kind] = KaraokeSungFX(kind, intensity: 1.4, density: 0.7, primaryHex: "#A1B2C3")
            #expect(animation.sungFX.count == 1 && animation.effectCount == 1 && !animation.isEmpty)
            #expect(try decoder.decode(KaraokeAnimation.self, from: encoder.encode(animation)) == animation)
            let preset = KaraokeAnimationPreset(name: kind.title, fill: .kf, animation: animation), pack = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset)))
            #expect(pack.presets == [preset] && pack.changes.isEmpty, "\(kind)")
            animation[sung: kind] = nil
            #expect(animation == KaraokeAnimation())
        }
        var animation = Sung.animation(.snowGlobe, .fistBarrage, .noteHighway)
        #expect(animation.sungFX.map(\.kind) == [.fistBarrage, .noteHighway, .snowGlobe], "In the order of the list, whatever was chosen first")
        animation.clearSungFX()
        #expect(animation.isEmpty)
    }

    // MARK: 2. Every effect

    @Test("Every effect keeps the rules of players at 720p, 1080p and 2160p, and is the same every time", arguments: Kind.allCases)
    func rules(_ kind: Kind) {
        for (fill, density) in [(KaraokeTagStyle.kf, 1.0), (.k, 1.0), (.kf, 2.0)] {
            let karaoke = Song.karaoke(Sung.animation(kind, intensity: density, density: density), fill)
            for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] {
                let script = Song.script(karaoke, width: width, height: height)
                #expect(PlayerRules.problems(script, width: width, height: height) == [], "\(kind) \(height)")
                #expect(script == Song.script(karaoke, width: width, height: height), "\(kind)")
            }
            let events = Song.events(karaoke), shapes = events.filter(\.isShape), text = events.filter { !$0.isShape }
            let problems = events.flatMap { Song.problems($0, end: 400) } + shapes.flatMap(Sung.problems)
            #expect(problems.isEmpty, "\(kind): \(problems.count) such as \(problems.first ?? "")")
            #expect(events.count < KaraokeEventBudget.playbackWarningThreshold && shapes.count <= (kind.isLineWide ? 300 : 7 * KaraokeParticleLayer.maxPerSyllable), "\(kind): \(events.count)")
            // A sung effect moves the letters or draws around them, or both.
            #expect(!shapes.isEmpty || kind.movesText, "\(kind)")
            // Each syllable is on screen at some time while the line is.
            for syllable in ["so", "ra", "ni", "sa", "ku", "ha", "na"] { #expect(text.contains { $0.letters.contains(syllable) }, "\(kind) \(syllable)") }
        }
    }

    @Test("Columns have the same shapes as rows, and keep the same rules", arguments: Kind.allCases)
    func columns(_ kind: Kind) {
        for layout in [KaraokeLayoutMode.verticalRight, .verticalLeft] {
            let events = Sung.page(Sung.animation(kind), layout, isFull: false), shapes = events.filter(\.isShape)
            #expect(events == Sung.page(Sung.animation(kind), layout, isFull: false), "\(kind) \(layout)")
            let problems = events.flatMap { PlayerRules.problems($0) + Song.problems($0, start: 0, end: 600) } + shapes.flatMap(Sung.problems)
            #expect(problems.isEmpty, "\(kind) \(layout): \(problems.count) such as \(problems.first ?? "")")
            #expect(!shapes.isEmpty || kind.movesText, "\(kind)")
        }
    }

    @Test("Syllables as short as a frame, held ones, and ones that start after their line ends draw nothing that ends before it begins", arguments: Kind.allCases)
    func odd(_ kind: Kind) {
        let engine = KaraokeEffectVariationEngine(lineID: 7, userSeed: 0), inks = KaraokeSungFX(kind).inks
        for length in [10, 20, 40, 90, 130, 250, 470, 900, 2_600, 9_000] {
            for start in [0, 30, 900, 990, 1_000, 1_400] {
                for (isLast, isLoud) in [(false, false), (true, true), (true, false), (false, true)] {
                    let stage = KaraokeSungStage(
                        index: start / 10, key: kind.rawValue, engine: engine, center: CGPoint(x: 640, y: 660), unit: 1, half: length > 500 ? 40 : 10, high: 17, start: start, length: length, lineEnd: 1_000,
                        before: isLast ? CGPoint(x: -50, y: 0) : nil, after: isLast ? nil : CGPoint(x: 50, y: 0), isLast: isLast, isHeld: length > 500, isLoud: isLoud, density: isLoud ? 2 : 0.3, sweeps: isLoud
                    )
                    var pass = KaraokeSungPass(stage, turn: nil, layers: (1, 4), pixel: 1)
                    if !kind.isLineWide { kind.drawSyllable(stage, inks, &pass) }
                    #expect(pass.shapes.allSatisfy { $0.event.endCs > $0.event.startCs && $0.event.startCs >= 0 && $0.event.endCs <= 100 }, "\(kind) \(length) \(start)")
                }
            }
            // The same as a whole line, with syllables that go on after it.
            for fill in [KaraokeTagStyle.k, .kf] {
                let karaoke = CueKaraoke(leadCs: 0, syllables: (0..<6).map { .init(text: "la", durationCs: $0 == 2 ? length / 10 : 9) }, tagStyle: fill, style: KaraokeStyle().animated(Sung.animation(kind)))
                #expect(Song.events(karaoke, end: 1_300).flatMap { Song.problems($0, end: 130) } == [], "\(kind) \(length)")
            }
        }
    }

    @Test("Without a neighbor in the row, with one syllable or with 60, every effect still draws within its limits", arguments: Kind.allCases)
    func sizes(_ kind: Kind) {
        for count in [1, 2, 60] {
            let events = Milestone20bBudgetTests.line(Sung.animation(kind, density: 2), syllables: count), shapes = events.count(where: \.isShape)
            #expect(events.flatMap { Song.problems($0, end: 200 + 20 * count) } == [] && events.count <= 5_000, "\(kind) \(count)")
            #expect(shapes <= (kind.isLineWide ? 300 : count * KaraokeParticleLayer.maxPerSyllable), "\(kind) \(count): \(shapes)")
        }
    }

    @Test("Syllables take turns with the drawings of an effect, and never have the same one twice in a row") func turns() {
        for kind in Kind.allCases {
            for count in 2...8 {
                let cards = (0..<200).map { KaraokeEffectVariationEngine(lineID: 99, userSeed: 0).variantIndex(key: "sung.\(kind.rawValue)", count: count, syllable: $0) }
                #expect(zip(cards, cards.dropFirst()).allSatisfy { $0 != $1 } && Set(cards).count == count, "\(kind) \(count)")
            }
        }
    }

    @Test("All effects of a syllable share its 12 shapes, and the line still has all of its letters") func together() {
        var animation = KaraokeAnimation()
        for kind in Sung.syllable { animation[sung: kind] = KaraokeSungFX(kind, density: 2) }
        for three in stride(from: 0, to: Sung.syllable.count, by: 3).map({ Array(Sung.syllable.dropFirst($0).prefix(3)) }) {
            var some = KaraokeAnimation()
            for kind in three { some[sung: kind] = KaraokeSungFX(kind, density: 2) }
            #expect(Song.events(Song.karaoke(some)).count(where: \.isShape) <= 7 * 12, "\(three)")
        }
        let events = Song.events(Song.karaoke(animation))
        #expect(events.count <= 5_000 && events.flatMap { Song.problems($0, end: 400) } == [])
        #expect(["so", "ra", "ni", "sa", "ku", "ha", "na"].allSatisfy { syllable in events.contains { !$0.isShape && $0.letters.contains(syllable) } })
        // With a line that is full already, they get what is left.
        var heavy = Milestone20bBudgetTests.heavy
        for kind in Kind.allCases.prefix(8) { heavy[sung: kind] = KaraokeSungFX(kind, density: 2) }
        for count in [12, 60, 110] { #expect(Milestone20bBudgetTests.line(heavy, syllables: count).count <= 5_000, "\(count)") }
    }

    @Test("The Escaping Soul only leaves the last syllable, and a held one has a spiky bubble") func moments() {
        let souls = Song.events(Song.karaoke(Sung.animation(.escapingSoul))).filter(\.isShape)
        // The last of the seven syllables starts at 100 + 60 + 6 × 28.
        #expect(!souls.isEmpty && souls.allSatisfy { $0.start >= 326 })
        let bubbles = Song.events(CueKaraoke(leadCs: 0, syllables: [20, 20, 90, 20, 20].map { .init(text: "la", durationCs: $0) }, tagStyle: .k, style: KaraokeStyle().animated(Sung.animation(.speechBubbles)))).filter(\.isShape)
        func corners(_ start: Int) -> Int { bubbles.filter { $0.start == start }.flatMap(Sung.contours).map(\.count).max() ?? 0 }
        #expect(corners(140) != corners(120) && corners(140) > 0 && corners(120) > 0)
        #expect(KaraokeAnimationPreset.curated.filter { !$0.animation.sungFX.isEmpty }.allSatisfy { $0.animation.audioReactive == nil })
    }

    @Test("With Follow the Sound the loud syllables have the spiky bubbles, and without a sound the line is the same every time") func shouts() {
        func bubbles(_ loud: Int?, follows: Bool = true) -> [Int] {
            var animation = Sung.animation(.speechBubbles)
            animation.audioReactive = follows ? .init(targets: []) : nil
            var karaoke = CueKaraoke(leadCs: 0, syllables: (0..<5).map { _ in .init(text: "la", durationCs: 40) }, tagStyle: .k, style: KaraokeStyle().animated(animation))
            // Each syllable has 20 of the steps of 20 ms.
            karaoke.sound = loud.map { loud in KaraokeSoundEnvelope(startMs: 0, loudness: (0..<150).map { $0 / 20 == loud ? 1 : 0.1 }, accents: []) }
            let events = Song.events(karaoke)
            #expect(events == Song.events(karaoke) && events.flatMap { Song.problems($0, end: 400) } == [])
            // Only a loud bubble has little rays around it.
            return (0..<5).map { place in events.count { $0.isShape && (100 + place * 40..<110 + place * 40).contains($0.start) } }
        }
        for loud in [0, 2, 3] {
            let counts = bubbles(loud)
            #expect(counts.indices.filter { counts[$0] == counts.max() } == [loud], "\(loud): \(counts)")
        }
        #expect(bubbles(nil).allSatisfy { $0 > 0 } && bubbles(2, follows: false) == bubbles(nil, follows: false))
    }

    // MARK: 3. Once for a line

    @Test("Romaji, Japanese, ruby, a translation and columns share one of each line-wide effect", arguments: Sung.lineWide)
    func once(_ kind: Kind) {
        for layout in [KaraokeLayoutMode.classicFansub, .verticalRight] {
            let full = Sung.page(Sung.animation(kind), layout, isFull: true), alone = Sung.page(Sung.animation(kind), layout, isFull: false)
            let shapes = full.filter(\.isShape), text = full.filter { !$0.isShape }
            #expect(shapes.count == alone.count(where: \.isShape) && (4...300).contains(shapes.count), "\(kind) \(layout): \(shapes.count) and \(alone.count(where: \.isShape))")
            #expect(Set(text.map(\.style)).count >= 4 && text.allSatisfy { $0.layer > 0 } && shapes.allSatisfy { $0.layer == 0 }, "\(kind)")
        }
    }

    @Test("Two vocalists of one line, and two texts that are sung together, have one of it", arguments: [true, false])
    func vocalists(_ isBoth: Bool) async throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block) { cast in
            cast.profiles[0].style.animation = isBoth ? Sung.animation(.toggleLamps) : KaraokeAnimation(beats: [.pop: .init()])
            cast.profiles[1].style.animation = Sung.animation(.toggleLamps)
            cast.assign([cast.profiles[1].id], toSyllables: [3, 4], of: block.lines[0].id)
        }
        block = try await ImportedKaraokeBlockEngine.reapply(block).block
        let rows = block.effects.filter { $0.actor == "Aki" }, shapes = rows.filter { $0.text.contains(#"\p1}"#) }, texts = rows.filter { !$0.text.contains(#"\p1}"#) }
        #expect(!shapes.isEmpty && Set(shapes.map(\.style)).count == 1 && shapes.allSatisfy { $0.layer == 0 })
        #expect(Set(shapes.map(\.text)).count == shapes.count, "Nothing is drawn twice")
        #expect(Set(texts.map(\.style)).count == 2 && texts.allSatisfy { $0.layer > 0 })
        for kind in Sung.lineWide {
            let one = Scenes.events([Scenes.cue(1, 1_000..<4_000, Sung.animation(kind))])
            let pair = Scenes.events([Scenes.cue(1, 1_000..<4_000, Sung.animation(kind)), Scenes.cue(2, 1_000..<4_000, Sung.animation(kind), zone: .top, style: "Japanese")])
            #expect(pair.count(where: \.isShape) == one.count(where: \.isShape) && pair.count { !$0.isShape } == 2 * one.count { !$0.isShape }, "\(kind)")
        }
    }

    private static func handoff(_ first: Kind, _ second: Kind, gap: Int = 200) -> [ScriptEvent] {
        let choreography = KaraokeLineChoreography(transition: .init(handoff: .knockOff))
        return Scenes.events([
            Scenes.cue(1, 1_000..<4_000, Sung.animation(first, choreography: choreography)), Scenes.cue(2, 4_000 + gap..<7_000 + gap, Sung.animation(second, choreography: choreography), text: "sora no uta"),
        ])
    }

    @Test("In a handoff one effect fades out while the next fades in, and together they are never more than one alone", arguments: zip(Sung.lineWide, Sung.lineWide.dropFirst() + Sung.lineWide.prefix(1)))
    func crossfade(_ first: Kind, _ second: Kind) {
        let shapes = Self.handoff(first, second).filter(\.isShape), start = 392, end = 428
        let old = shapes.filter { $0.start < start }, new = shapes.filter { $0.start >= start }
        let alone = [first, second].map { Scenes.peak(Self.handoff($0, $0, gap: 3_000).filter { $0.isShape && $0.start < 450 }) }
        #expect(Scenes.peak(shapes) <= alone.max() ?? 0, "\(first) \(second): \(Scenes.peak(shapes)) of \(alone)")
        #expect(!old.isEmpty && old.allSatisfy { $0.end <= end } && !new.isEmpty)
        #expect(old.filter { $0.end == end && $0.start < 350 }.allSatisfy { $0.text.contains(#/\\fad\(\d+,360\)/#) }, "\(first)")
        #expect(new.filter { $0.start == start && $0.end > end + 50 }.allSatisfy { $0.text.contains(#/\\fad\(360,\d+\)/#) }, "\(second)")
        #expect(shapes.flatMap { PlayerRules.problems($0) + Song.problems($0, start: 0, end: 800) } == [])
    }

    @Test("Two lines with the same effect hand it over at one moment, and it is never there twice", arguments: Sung.lineWide)
    func seam(_ kind: Kind) {
        let shapes = Self.handoff(kind, kind).filter(\.isShape), cut = 410, old = shapes.filter { $0.start < cut }, new = shapes.filter { $0.start >= cut }
        #expect(!old.isEmpty && !new.isEmpty && old.allSatisfy { $0.end <= cut } && old.contains { $0.end == cut } && new.contains { $0.start == cut }, "\(kind)")
    }

    @Test("With less room a line-wide effect has fewer props first, then fewer layers, and never more than its room", arguments: Sung.lineWide)
    func thinning(_ kind: Kind) throws {
        let staged = try #require(KaraokeStagedScene(scene: nil, effects: [KaraokeSungFX(kind, density: 2)])), count = 24, each = 12
        let pieces = (0..<count).map { KaraokeLineLayout.Piece(text: "la", startCs: 50 + $0 * each, endCs: 50 + ($0 + 1) * each, center: CGPoint(x: 180 + Double($0) * 40, y: 640), length: 36) }
        let box = CGRect(x: 160, y: 620, width: 960, height: 40)
        let stage = KaraokeSceneStage(staged, pieces: pieces, box: box, texts: [box], canvas: CGSize(width: 1_280, height: 720), fontSize: 40, durationMs: 4_000, isVertical: false)
        let steps = KaraokeScenePass.Detail.ladder.map { detail -> (count: Int, layers: Set<Int>) in
            var pass = KaraokeScenePass(stage, detail: detail)
            kind.drawStage(pass.begin(staged.effects[0]), staged.effects[0].inks, &pass)
            return (pass.placed().count, Set(pass.shapes.map(\.layer)))
        }
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0.count >= $1.count } && steps[5].count < steps[0].count, "\(kind): \(steps.map(\.count))")
        #expect(steps[..<4].allSatisfy { $0.layers == steps[0].layers } && steps[5].layers == [0], "\(kind)")
        for limit in [300, 120, 60, 30, 5, 0] {
            let events = stage.events(limit: limit, top: 5)
            #expect(events.below.count + events.above.count <= limit && (limit < steps[5].count || !events.below.isEmpty), "\(kind) \(limit)")
        }
    }

    @Test("A Line Scene and line-wide effects share its room, and the letters lose nothing for them") func room() {
        var animation = Sung.animation(.snowGlobe, .toggleLamps, density: 2)
        let alone = Song.events(Song.karaoke(animation)).count(where: \.isShape)
        animation.scene = .init(.starlitNightSky, density: 1.5)
        let both = Song.events(Song.karaoke(animation))
        #expect((1...300).contains(alone) && (1...300).contains(both.count(where: \.isShape)) && both.filter { !$0.isShape } == Song.events(Song.karaoke(Sung.animation(.snowGlobe))).filter { !$0.isShape })
        var heavy = Milestone20bBudgetTests.heavy
        for count in [12, 60, 110] {
            heavy.clearSungFX()
            let plain = Milestone20bBudgetTests.line(heavy, syllables: count)
            heavy[sung: .snowGlobe] = KaraokeSungFX(.snowGlobe, density: 2)
            let staged = Milestone20bBudgetTests.line(heavy, syllables: count)
            #expect(staged.count <= 5_000 && staged.count >= plain.count && staged.filter { !$0.isShape }.map(\.text) == plain.filter { !$0.isShape }.map(\.text), "\(count)")
        }
    }

    // MARK: 4. Presets

    @Test("20 presets keep their places, cover the first seven groups, are calm enough for players, and belong to nobody else") func presets() throws {
        #expect(KaraokePresetCategory.allCases.count == 53 && KaraokePresetCategory.allCases[49] == .sungEffectsPack && KaraokePresetCategory.sungEffectsPack.title == "Sung FX Pack")
        #expect(KaraokePreviewSample.version == 25 && Self.showcases.count == 20 && KaraokeAnimationPreset.curated.count == 619 && Array(KaraokeAnimationPreset.curated[539..<559]) == Self.showcases)
        #expect(Set(KaraokeAnimationPreset.builtIn.map(\.name)).count == KaraokeAnimationPreset.builtIn.count && Set(KaraokeAnimationPreset.curated.map(\.animation)).count == 619)
        let kinds = Self.showcases.map { $0.animation.sungFX.map(\.kind) }
        for family in Kind.Family.allCases.prefix(7) { #expect(kinds.count { $0.contains { $0.family == family } } >= 2, "\(family)") }
        #expect(kinds.allSatisfy { !$0.isEmpty } && Set(kinds.flatMap(\.self).filter(\.isLineWide)).count >= 10)
        for preset in Self.showcases {
            #expect(OwnedWords.found(in: preset.name) == [] && preset.animation.audioReactive == nil && !preset.animation.needsSound && preset.palette != nil, "\(preset.name)")
            let karaoke = Song.karaoke(preset.animation, preset.fill ?? .kf)
            #expect(Song.events(karaoke).count < KaraokeEventBudget.playbackWarningThreshold)
            for (width, height) in [(1_280, 720), (1_920, 1_080), (3_840, 2_160)] { #expect(PlayerRules.problems(Song.script(karaoke, width: width, height: height), width: width, height: height) == [], "\(preset.name)") }
            #expect(PlayerRules.problems(KaraokePreviewSample(preset).script, width: 1_280, height: 720) == [], "\(preset.name) card")
            #expect(try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(preset))).presets == [preset])
        }
    }

    // MARK: 5. Search

    @Test("e1 to e128, titles and everyday words find each effect, and no name of others is ever shown") func search() {
        let effects = KaraokeSearchIndex(KaraokeSearchCatalog.effects), presets = KaraokeSearchIndex(KaraokeSearchCatalog.presets)
        #expect(KaraokeSearchCatalog.presets.count == 619 && KaraokeSearchCatalog.effects.count { $0.id.hasPrefix("sung.") } == 128)
        for kind in Kind.allCases {
            let id = "sung.\(kind.rawValue)", item = KaraokeSearchCatalog.effects.first { $0.id == id }
            #expect(item?.title == kind.title && item?.groupTitle == (kind.isLineWide ? "Line Scene" : "Sung Syllable FX"), "\(kind)")
            for query in ["e\(kind.number)", kind.title] { #expect(KaraokeSearchEngine.search(query: query, in: effects).first?.item.id == id, "\(query)") }
        }
        let queries: [(String, Kind)] = [
            ("ora ora", .fistBarrage), ("zantetsuken", .delayedCut), ("scouter", .powerReading), ("funnels", .wedgeDrones), ("henshin", .transformationSilhouette), ("magic circle", .incantationRing),
            ("sweatdrop", .sweatDrop), ("speech baloon", .speechBubbles), ("gogogo", .giantSoundLetters), ("marionette", .puppetStrings), ("hyakumonogatari", .hundredCandles), ("torii", .endlessGates),
            ("kumadori", .kabukiStripes), ("shoji", .paperScreenShadow), ("seigaiha", .patternTiles), ("suyari", .goldenCloudBands), ("wotagei", .fanChant), ("rhythm game", .noteHighway), ("polaroid", .instantPhoto),
            ("yamanote", .metroLine), ("snowglobe", .snowGlobe),
        ]
        for (query, kind) in queries {
            let hits = KaraokeSearchEngine.search(query: query, in: effects)
            #expect(hits.prefix(8).contains { $0.item.id == "sung.\(kind.rawValue)" }, "\(query): \(hits.prefix(8).map(\.item.title))")
            #expect(hits.allSatisfy { OwnedWords.found(in: $0.matchedTag ?? "") == [] && OwnedWords.found(in: $0.item.title) == [] })
        }
        for preset in Self.showcases { #expect(KaraokeSearchEngine.search(query: preset.name, in: presets).first?.item.title == preset.name) }
    }
}
