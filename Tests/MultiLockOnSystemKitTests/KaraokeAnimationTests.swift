import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import Testing

@Suite("19d-2 Karaoke animation")
struct KaraokeAnimationTests {
    private static let glow = KaraokeStyle.presets[1]
    private static let usual = KaraokeEffectAmount()

    /// One second with `ki`, `mi ` and `no`, or longer with a lead.
    private static func karaoke(_ animation: KaraokeAnimation, _ tag: KaraokeTagStyle = .kf, lead: Int = 0, style: KaraokeStyle = KaraokeStyle()) -> CueKaraoke {
        CueKaraoke(
            leadCs: lead, syllables: [.init(text: "ki", durationCs: 20), .init(text: "mi ", durationCs: 30), .init(text: "no", durationCs: 50)],
            tagStyle: tag, style: style.animated(animation)
        )
    }

    private struct Event: Equatable {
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

        /// Without the tags.
        var letters: String { text.replacing(/\{[^}]*\}/, with: "") }
        /// The numbers of a tag such as `\pos`.
        func numbers(_ tag: String) -> [Double]? {
            guard let start = text.range(of: "\\\(tag)("), let end = text[start.upperBound...].firstIndex(of: ")") else { return nil }
            return text[start.upperBound..<end].split(separator: ",").compactMap { Double($0) }
        }
    }

    private static func events(
        _ karaoke: CueKaraoke, end: Int = 2_000, zone: ZoneKind = .bottom, isItalic: Bool = false, width: Int = 1_920, height: Int = 1_080
    ) -> [Event] {
        let cue = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: end, zone: zone, text: karaoke.text, isItalic: isItalic, karaoke: karaoke)
        let script = ASSExporter.render([cue], options: SubtitleExportOptions(videoWidth: width, videoHeight: height))
        return script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(Event.init)
    }

    private static func line(_ effect: KaraokeLineEffect, _ amount: KaraokeEffectAmount = usual) -> KaraokeAnimation {
        KaraokeAnimation(entrances: [effect: amount], exits: [effect: amount])
    }

    private static func beat(_ effect: KaraokeBeatEffect, _ amount: KaraokeEffectAmount = usual) -> KaraokeAnimation { KaraokeAnimation(beats: [effect: amount]) }

    // MARK: One event

    @Test("Effects of the whole line fit into one event with the usual syllables", arguments: [
        (KaraokeLineEffect.fade, #"\fad(250,250)"#),
        (.blur, #"\blur10\t(0,350,\blur0)\t(650,1000,\blur10)"#),
        (.tracking, #"\fsp-7.8\t(0,450,\fsp0)\t(550,1000,\fsp13)"#),
        (.scale, #"\fscx50\fscy50\t(0,210,\fscx108\fscy108)\t(210,300,\fscx100\fscy100)\t(700,1000,\fscx50\fscy50)"#),
    ])
    func fastPath(_ effect: KaraokeLineEffect, _ tags: String) {
        for tag in KaraokeTagStyle.allCases {
            let events = Self.events(Self.karaoke(Self.line(effect), tag))
            #expect(events.map(\.text) == ["{\\q2\(tags)}{\(tag.tag)20}ki{\(tag.tag)30}mi {\(tag.tag)50}no"])
            #expect(events.map(\.layer) == [0] && events[0].start == 100 && events[0].end == 200)
        }
    }

    @Test("All effects of the line that need no second move share one event, and changes at the same time share one tag")
    func stacked() {
        let all = KaraokeAnimation(
            entrances: [.fade: Self.usual, .blur: Self.usual, .tracking: Self.usual, .scale: Self.usual, .slide: Self.usual, .wipe: Self.usual],
            exits: [.fade: Self.usual, .blur: Self.usual, .tracking: Self.usual, .scale: Self.usual, .wipe: Self.usual]
        )
        let events = Self.events(Self.karaoke(all, lead: 5), end: 2_050)
        #expect(events.count == 1 && events[0].text.hasSuffix(#"}{\k5}{\kf20}ki{\kf30}mi {\kf50}no"#))
        #expect(["\\move(", "\\fad(", "\\clip(", "\\fsp", "\\blur", "\\fscx"].allSatisfy(events[0].text.contains))
        let same = Self.events(Self.karaoke(KaraokeAnimation(
            entrances: [.blur: .init(speed: 350.0 / 300), .tracking: .init(speed: 1.5)]
        )))
        #expect(same[0].text.contains(#"\t(0,300,\fsp0\blur0)"#))
    }

    @Test("A line that slides in and out moves once per event, and is cut between two syllables")
    func slide() {
        let oneWay = Self.events(Self.karaoke(KaraokeAnimation(entrances: [.slide: Self.usual])))
        #expect(oneWay.map(\.text) == [#"{\q2\move(806.4,1044,960,1044,0,400)}{\kf20}ki{\kf30}mi {\kf50}no"#])
        let events = Self.events(Self.karaoke(Self.line(.slide)))
        #expect(events.map(\.text) == [
            #"{\q2\move(806.4,1044,960,1044,0,400)}{\kf20}ki{\kf30}mi {\kf50}no"#, #"{\q2\move(960,1044,1113.6,1044,100,500)}{\k0}ki{\k0}mi {\kf50}no"#,
        ])
        #expect(events.map(\.start) == [100, 150] && events.map(\.end) == [150, 200])
    }

    @Test("The curtain opens to the right, closes behind itself, and has room for all that the line draws")
    func curtain() throws {
        let events = Self.events(Self.karaoke(Self.line(.wipe, KaraokeEffectAmount(speed: 2))))
        #expect(events.count == 1)
        let clips = events[0].text.matches(of: /\\clip\((-?\d+),(-?\d+),(-?\d+),(-?\d+)\)/).map { [$0.1, $0.2, $0.3, $0.4].compactMap { Int($0) } }
        try #require(clips.count == 3)
        let (first, open, closed) = (clips[0], clips[1], clips[2])
        #expect(first[0] == first[2] && closed[0] == closed[2] && first[0] == open[0] && closed[2] == open[2])
        #expect(Set(clips.map { [$0[1], $0[3]] }).count == 1)
        #expect(events[0].text.contains(#"\t(0,250,\clip("#) && events[0].text.contains(#"\t(750,1000,\clip("#))
        // The outline of 2.5, the shadow of 1 and 2 more make 6, and the text is in the middle above the margin.
        let width = RenderedWidthMeasureEngine.measureSyllables(["ki", "mi ", "no"], config: RenderedWidthMeasureConfig(fontName: "Arial", fontSize: 52)).reduce(0) { $0 + $1.advance }
        #expect(open == [Int((960 - width / 2 - 6).rounded(.down)), 1_044 - 52 - 6, Int((960 + width / 2 + 6).rounded(.up)), 1_044 + 6])
        // A glow reaches further, so its curtain is larger, and both layers have the same one.
        let glow = Self.events(Self.karaoke(Self.line(.wipe), style: Self.glow)).map { $0.numbers("clip") }
        #expect(glow.count == 2 && glow[0] == glow[1] && glow[0]![1] < Double(open[1]) - 10)
    }

    // MARK: Events of the syllables

    @Test("A beat gives every syllable an event before, one while and one after it is sung", arguments: KaraokeTagStyle.allCases)
    func split(_ tag: KaraokeTagStyle) throws {
        let events = Self.events(Self.karaoke(Self.beat(.pop), tag))
        #expect(events.map(\.letters) == ["ki", "ki", "mi", "mi", "mi", "no", "no"])
        #expect(events.map(\.start) == [100, 120, 100, 120, 150, 100, 150])
        #expect(events.map(\.end) == [120, 200, 120, 150, 200, 150, 200])
        #expect(events.map(\.layer) == [1, 0, 0, 1, 0, 0, 1])
        #expect(events.allSatisfy { $0.text.hasPrefix(#"{\q2\an5\pos("#) })
        #expect(events[1].text.hasSuffix(")}ki") && events[2].text.contains(#"\1c&HFFFFFF&"#))
        #expect(events[3].text.contains(#"\t(0,150,\fscx122\fscy122)\t(150,300,\fscx100\fscy100)"#) && events[3].text.contains("\(tag.tag)30}mi"))
    }

    @Test("One event ends where the next one starts, in whole hundredths of a second", arguments: KaraokeAnimationPreset.combos + KaraokeAnimationPreset.singles.prefix(14))
    func noGaps(_ preset: KaraokeAnimationPreset) {
        for (lead, end) in [(0, 2_000), (13, 2_337), (0, 1_900), (40, 9_990)] {
            for style in [KaraokeStyle(), Self.glow] {
                let events = Self.events(Self.karaoke(preset.animation, preset.fill ?? .kf, lead: lead, style: style), end: end)
                #expect(events.allSatisfy { $0.start < $0.end && $0.start >= 100 && $0.end <= (end + 5) / 10 })
                for (_, own) in Dictionary(grouping: events, by: { preset.animation.splitsSyllables ? $0.style + $0.letters : $0.style }) {
                    #expect(own.first?.start == 100 && own.last?.end == (end + 5) / 10)
                    #expect(zip(own, own.dropFirst()).allSatisfy { $0.end == $1.start })
                }
                #expect(events.allSatisfy { !$0.text.contains(#"\p1"#) && ($0.text.components(separatedBy: "\\move(").count + $0.text.components(separatedBy: "\\pos(").count) < 4 })
            }
        }
    }

    @Test("What a beat does to a syllable", arguments: [
        (KaraokeBeatEffect.glow, #"\t(0,150,\blur6\bord5)\t(150,300,\blur0\bord2.5)"#),
        (.breathe, #"\t(0,150,\fsp4.2)\t(150,300,\fsp0)"#), (.tilt, #"\t(0,150,\frz6)\t(150,300,\frz0)"#),
        (.flash, #"\1c&HFFC85E&\3c&H141414&\t(0,150,\1c&HFFFFFF&\3c&HFFC85E&)\t(150,300,\1c&HFFC85E&\3c&H141414&)"#),
        (.dimUnsung, #"\alpha&H96&\t(0,150,\alpha&H00&)"#),
    ])
    func beats(_ effect: KaraokeBeatEffect, _ tags: String) {
        let events = Self.events(Self.karaoke(Self.beat(effect)))
        #expect(events[3].text.contains(tags), "\(events[3].text)")
    }

    @Test("Sung syllables become faint after they were sung")
    func fadeSung() {
        let events = Self.events(Self.karaoke(Self.beat(.fadeSung)))
        #expect(events[1].text.contains(#"\alpha&H00&\t(0,300,\alpha&H82&)"#) && events[0].text.contains(#"\alpha&H00&"#) && !events[0].text.contains("\\t("))
    }

    @Test("A hop goes up and down in two events, and after a sweep the syllable lands when it was sung")
    func hop() throws {
        let events = Self.events(Self.karaoke(Self.beat(.hop), .k)).filter { $0.letters == "mi" }
        #expect(events.map(\.start) == [100, 120, 135, 150] && events.map(\.layer) == [0, 1, 1, 0])
        let place = try #require(events[0].numbers("pos")), up = try #require(events[1].numbers("move")), down = try #require(events[2].numbers("move"))
        #expect(up == [place[0], place[1], place[0], place[1] - 15.6, 0, 150] && down == [place[0], place[1] - 15.6, place[0], place[1], 0, 150])
        #expect(events[3].numbers("pos") == place && events[1].text.contains(#"\k15}"#) && !events[2].text.contains(#"\k"#))
        let sweep = Self.events(Self.karaoke(Self.beat(.hop), .kf)).filter { $0.letters == "mi" }
        #expect(sweep.map(\.start) == [100, 120, 150] && sweep[1].text.contains(#"\kf30}"#))
        #expect(sweep[1].numbers("move") == up && sweep[2].numbers("move") == down)
        // The last one has no time left after it was sung.
        let last = Self.events(Self.karaoke(Self.beat(.hop), .kf)).filter { $0.letters == "no" }
        #expect(last.map(\.start) == [100, 150, 175] && last[1].text.contains(#"\kf25}"#))
    }

    @Test("Lines come in and go out while syllables move on their own")
    func splitLineEffects() throws {
        let events = Self.events(Self.karaoke(KaraokeAnimation(
            entrances: [.fade: Self.usual, .slide: Self.usual], exits: [.fade: Self.usual, .slide: Self.usual], beats: [.pop: Self.usual, .hop: Self.usual]
        ), .k))
        // `\fad` counts from the start of an event, so the second one goes on with `\alpha` from where the first one was cut off.
        #expect(events[0].text.contains(#"\fad(250,0)"#) && events[0].end == 120)
        #expect(events[1].text.contains(#"\alpha&H33&\t(0,50,\alpha&H00&)"#) && !events[1].text.contains(#"\fad"#))
        // A syllable that still slides does not hop.
        #expect(events[0].numbers("move").map { $0.count == 6 && $0[0] < $0[2] && $0[1] == $0[3] } == true)
        // From one event to the next, a syllable goes on from where it was.
        for name in ["ki", "mi", "no"] {
            let own = events.filter { $0.letters == name }
            func places(_ event: Event) -> (from: [Double], to: [Double]) {
                guard let move = event.numbers("move") else { return (event.numbers("pos")!, event.numbers("pos")!) }
                return (Array(move[0...1]), Array(move[2...3]))
            }
            #expect(zip(own, own.dropFirst()).allSatisfy { places($0).to == places($1).from })
        }
    }

    @Test("`\\ko` shows an outline only once a syllable is sung")
    func outlineFill() {
        let events = Self.events(Self.karaoke(Self.beat(.pop), .ko))
        #expect(events[2].text.contains(#"\bord0"#) && !events[3].text.contains(#"\bord0"#) && !events[4].text.contains(#"\bord0"#))
    }

    @Test("A glow stays below every syllable, and tilts, hops and comes in with it")
    func glowTwin() {
        let events = Self.events(Self.karaoke(Self.beat(.hop), .k, style: Self.glow))
        let (below, above) = (events.filter { $0.style.hasSuffix("Glow Glow") }, events.filter { !$0.style.hasSuffix("Glow Glow") })
        #expect(below.count == above.count && below.allSatisfy { $0.layer == 0 && !$0.text.contains(#"\1c"#) && $0.text.contains(#"\blur6"#) })
        #expect(Set(above.map(\.layer)) == [1, 2])
        #expect(zip(below, above).allSatisfy { $0.start == $1.start && $0.end == $1.end && $0.numbers("move") == $1.numbers("move") && $0.numbers("pos") == $1.numbers("pos") })
    }

    // MARK: Places

    @Test("Spaces before and after a syllable keep their widths, and a syllable of only space gets no event")
    func spaces() throws {
        let config = RenderedWidthMeasureConfig(fontName: "Arial", fontSize: 100)
        let sizes = RenderedWidthMeasureEngine.measureSyllables([" ki  ", "ki", " ", ""], config: config)
        let space = sizes[2].advance
        #expect(space > 10 && abs(sizes[0].prespaceWidth - space) < 0.01 && abs(sizes[0].postspaceWidth - 2 * space) < 0.01)
        #expect(sizes[0].text == "ki" && sizes[0].glyphWidth == sizes[1].glyphWidth && sizes[1].advance == sizes[1].glyphWidth)
        #expect(sizes[2].text.isEmpty && sizes[3].advance == 0)
        #expect(sizes.allSatisfy { abs($0.ascent + $0.descent - 100) < 0.01 })

        var karaoke = Self.karaoke(Self.beat(.pop))
        karaoke.syllables = [.init(text: "ki", durationCs: 20), .init(text: "  ", durationCs: 10), .init(text: " mi", durationCs: 20), .init(text: " ", durationCs: 50)]
        let events = Self.events(karaoke)
        #expect(Set(events.map(\.letters)) == ["ki", "mi"])
        let measured = RenderedWidthMeasureEngine.measureSyllables(["ki", "mi", " "], config: RenderedWidthMeasureConfig(fontName: "Arial", fontSize: 52))
        let places = try ["ki", "mi"].map { name in try #require(events.first { $0.letters == name }?.numbers("pos"))[0] }
        let gap = measured[0].glyphWidth / 2 + 3 * measured[2].advance + measured[1].glyphWidth / 2
        #expect(abs(places[1] - places[0] - gap) < 0.2)
        // The space at the end of the row takes no room, so the text stays in the middle.
        let left = places[0] - measured[0].glyphWidth / 2, right = places[1] + measured[1].glyphWidth / 2
        #expect(abs(left + right - 1_920) < 0.3)
    }

    @Test("Rows follow line breaks and the width of the video")
    func rows() throws {
        var broken = Self.karaoke(Self.beat(.pop))
        broken.syllables = [.init(text: "yo", durationCs: 20), .init(text: "ake\nso", durationCs: 30), .init(text: "ra", durationCs: 50)]
        let events = Self.events(broken)
        let y = try ["yo", "ake", "so", "ra"].map { name in try #require(events.first { $0.letters == name }?.numbers("pos"))[1] }
        #expect(y[0] == y[1] && y[2] == y[3] && abs(y[2] - y[0] - 52) < 0.1)
        #expect(events.filter { $0.letters == "so" }.map(\.start) == [100, 120, 150])
        // Both rows are about as long as each other, and none is wider than the margins leave.
        let long = CueKaraoke(evenly: Array(repeating: "hoshizora", count: 18).joined(separator: " "), durationMs: 1_000, tagStyle: .k, style: KaraokeStyle().animated(Self.beat(.pop)))
        let places = Dictionary(grouping: Self.events(try #require(long)).compactMap { $0.numbers("pos") }, by: { $0[1] })
        #expect(places.count == 3 && places.values.joined().allSatisfy { $0[0] > 64 && $0[0] < 1_920 - 64 })
    }

    @Test("At the top and in italics, a line goes down from the margin")
    func top() throws {
        let events = Self.events(Self.karaoke(Self.line(.fade)), zone: .top, isItalic: true)
        #expect(events[0].text.hasPrefix(#"{\q2\an8\i1\fad(250,250)}"#))
        let split = Self.events(Self.karaoke(Self.beat(.pop)), zone: .top, isItalic: true)
        #expect(split.allSatisfy { $0.text.hasPrefix(#"{\q2\an5\pos("#) && $0.text.contains(#"\i1"#) && ($0.numbers("pos")?[1] ?? 999) < 100 })
        #expect(Self.events(Self.karaoke(Self.line(.slide)), zone: .top)[0].text.contains("\\move(806.4,36,960,36,"))
    }

    @Test("Text cannot open a tag, and sizes follow the height of the video")
    func safety() {
        var karaoke = Self.karaoke(Self.beat(.hop), .k)
        karaoke.syllables[0].text = #"{\p1}\N"#
        #expect(Self.events(karaoke).allSatisfy { !$0.text.contains(#"{\p1"#) || $0.text.contains(#"\{\p1"#) })
        let small = Self.events(Self.karaoke(Self.line(.blur)), width: 1_280, height: 720)
        #expect(small[0].text.contains(#"\blur8\t(0,350,\blur0)"#))
    }

    // MARK: Amounts

    @Test("Intensity and speed scale an effect, and wrong numbers do no harm")
    func amounts() throws {
        let strong = Self.events(Self.karaoke(Self.beat(.pop, KaraokeEffectAmount(intensity: 2, speed: 2))))
        #expect(strong[3].text.contains(#"\t(0,75,\fscx144\fscy144)\t(75,150,\fscx100\fscy100)"#))
        // A slow beat goes on after the syllable was sung.
        let slow = Self.events(Self.karaoke(Self.beat(.pop, KaraokeEffectAmount(speed: 0.5))))
        #expect(slow[3].text.contains(#"\t(0,300,\fscx122\fscy122)"#) && slow[4].text.contains(#"\fscx122\fscy122\t(0,300,\fscx100\fscy100)"#))
        let wild = try JSONDecoder().decode(KaraokeEffectAmount.self, from: Data(#"{"intensity":900,"speed":-3}"#.utf8))
        #expect(wild == KaraokeEffectAmount(intensity: 2, speed: 0.5))
        #expect(KaraokeEffectAmount(intensity: .nan, speed: .infinity).safe == Self.usual)
        // No fade is longer than half of the line.
        let short = Self.events(Self.karaoke(Self.line(.fade, KaraokeEffectAmount(speed: 0.5))), end: 1_300)
        #expect(short[0].text.contains(#"\fad(150,150)"#))
    }

    // MARK: Storage

    @Test("A line without an animation is stored as before, and one from before has none")
    func legacy() throws {
        let still = Self.karaoke(.none)
        #expect(!still.rawValue.contains("nimation"))
        #expect(CueKaraoke(rawValue: still.rawValue)?.animation == KaraokeAnimation.none)
        let old = try JSONDecoder().decode(KaraokeStyle.self, from: Data(#"{"name":"Mine","fontName":"Georgia"}"#.utf8))
        #expect(old.animation.isEmpty && old == KaraokeStyle(name: "Mine", fontName: "Georgia"))
        #expect(try JSONDecoder().decode(KaraokeRenderConfig.self, from: Data(#"{"tagStyle":"kf"}"#.utf8)).animation.isEmpty)
    }

    @Test("An animation comes back from a line, a checkpoint and a bundle, without the effects that this version lacks")
    func storage() throws {
        let animation = KaraokeAnimationPreset.combos[1].animation, line = Self.karaoke(animation, .ko)
        #expect(CueKaraoke(rawValue: line.rawValue) == line)
        let file = ZGMFXCueSheet(cues: [ZGMFXCue(index: 1, startMs: 0, endMs: 1_000, text: "kimi no", karaoke: line)])
        #expect(try JSONDecoder().decode(ZGMFXCueSheet.self, from: JSONEncoder().encode(file)).cues[0].karaoke == line)
        var config = KaraokeRenderConfig()
        config.animation = animation
        let state = ZGMFXKaraokeState(rawLyrics: "kimi e", songStartMs: 0, songEndMs: 1_200, renderConfig: config)
        #expect(try JSONDecoder().decode(ZGMFXKaraokeState.self, from: JSONEncoder().encode(state)).renderConfig.animation == animation)
        let later = try JSONDecoder().decode(KaraokeAnimation.self, from: Data(#"{"entrances":{"fade":{"intensity":2},"warp":{}},"beats":{"spin":{}},"more":1}"#.utf8))
        #expect(later == KaraokeAnimation(entrances: [.fade: KaraokeEffectAmount(intensity: 2)]))
        #expect(try JSONDecoder().decode(KaraokeAnimation.self, from: Data(#"{"entrances":7}"#.utf8)).isEmpty)
    }

    // MARK: The library

    @Test("The app has every effect alone and several together")
    func library() throws {
        let singles = KaraokeAnimationPreset.singles
        #expect(singles.allSatisfy { $0.animation.effectCount == 1 && $0.fill == nil })
        #expect(Set(singles.flatMap { $0.animation.beats.keys }) == Set(KaraokeBeatEffect.allCases))
        #expect(Set(singles.flatMap { $0.animation.entrances.keys }) == Set(KaraokeLineEffect.allCases))
        #expect(KaraokeAnimationPreset.combos.map(\.name).starts(with: ["Classic Sweep", "Neon Glow Pulse", "Pop & Hop", "Slide & Curtain Wipe", "Shonen Flash"]))
        #expect(Set(KaraokeAnimationPreset.builtIn.map(\.name)).count == KaraokeAnimationPreset.builtIn.count)
        let mine = KaraokeAnimationPreset(name: "Pop & Hop", fill: .ko, animation: Self.beat(.tilt)), choices = KaraokeAnimationPreset.choices(saved: [mine])
        #expect(choices.count == KaraokeAnimationPreset.builtIn.count && choices.last == mine)
        #expect(try JSONDecoder().decode([KaraokeAnimationPreset].self, from: JSONEncoder().encode(choices)) == choices)
        #expect(KaraokeAnimationPreset.copyName(of: "A", taken: ["A", "A Copy", "A Copy 2"]) == "A Copy 3")
        #expect(mine.matches(fill: .ko, animation: Self.beat(.tilt)) && !mine.matches(fill: .k, animation: Self.beat(.tilt)))
        #expect(singles[0].matches(fill: .k, animation: singles[0].animation))
    }

    @Test("A style without an animation leaves the one of the line, and another one replaces it")
    func looks() {
        let moving = KaraokeStyle().animated(Self.beat(.pop))
        #expect(Self.glow.replacing(moving) == Self.glow.animated(Self.beat(.pop)))
        #expect(Self.glow.animated(Self.beat(.hop)).replacing(moving).animation == Self.beat(.hop))
        var config = KaraokeRenderConfig()
        config.apply(moving)
        config.apply(Self.glow)
        #expect(config.animation == Self.beat(.pop))
    }

    @Test("Lines that only move differently share one style in the file")
    func styles() {
        let cues = [Self.karaoke(.none), Self.karaoke(Self.beat(.pop)), Self.karaoke(Self.line(.fade))].enumerated().map {
            ExportableSubtitleCue(index: $0 + 1, startMs: $0 * 2_000, endMs: $0 * 2_000 + 1_000, text: "kimi no", karaoke: $1)
        }
        let script = ASSExporter.render(cues)
        #expect(script.split(separator: "\n").filter { $0.hasPrefix("Style: Karaoke") }.count == 1)
        #expect(script.contains(#",,{\kf20}ki{\kf30}mi {\kf50}no"#))
    }

    // MARK: The Karaoke page

    private static let document = KaraokeDocument(lines: [
        KaraokeLine(index: 0, startMs: 0, endMs: 1_200, text: "君へ", romaji: "kimi e", translation: "To you", syllables: [
            KaraokeSyllable(text: "き", romaji: "ki", durationCs: 50, rubyIndex: 0), KaraokeSyllable(text: "み", romaji: "mi", durationCs: 30, rubyIndex: 0),
            KaraokeSyllable(text: "へ", romaji: "e", durationCs: 40),
        ], rubySpans: [KaraokeRubySpan(base: "君", reading: "きみ", firstSyllable: 0, syllableCount: 2)]),
    ])

    @Test("The page writes the same effects in every layout, and the translation comes and goes with the line", arguments: KaraokeLayoutMode.allCases)
    func page(_ layout: KaraokeLayoutMode) throws {
        var config = KaraokeRenderConfig()
        (config.layout, config.showTranslation, config.tagStyle) = (layout, true, .kf)
        let still = KaraokeEngine.render(Self.document, config: config)
        config.animation = Self.line(.fade)
        let faded = KaraokeEngine.render(Self.document, config: config)
        #expect(faded.events.count == still.events.count && faded.styleLines == still.styleLines)
        #expect(faded.events.allSatisfy { $0.rawText.contains(#"\fad(250,250)"#) })
        func tags(_ event: ASSNonDialogueEvent) -> [String] { event.rawText.replacing(#"\fad(250,250)"#, with: "").replacing("{}", with: "").split(separator: /[{}]|(?=\\)/).map(String.init).sorted() }
        let expected = still.events.map { event in
            let original = tags(event)
            return original.contains("\\q2") ? original : (original + ["\\q2"]).sorted()
        }
        #expect(faded.events.map(tags) == expected)
        config.animation = KaraokeAnimation(entrances: [.fade: Self.usual], beats: [.pop: Self.usual, .hop: Self.usual, .tilt: Self.usual])
        let split = KaraokeEngine.render(Self.document, config: config)
        #expect(split.events.count > still.events.count && split.events.filter { $0.style == "Karaoke-Translation" }.count == 1)
                for event in split.events where event.style == "Karaoke-Japanese" {
            #expect(event.rawText.hasPrefix(#"{\an5"#) && event.rawText.contains(#"\frz-90"#) == layout.isVertical)
        }
        #expect(!split.events.contains { $0.rawText.contains(#"\p1"#) })
    }
}
