import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import Testing

/// Several lines of one song as the export writes them.
private enum Verse {
    static let colors = KaraokeStyle()

    static func cue(_ index: Int, _ start: Int, _ end: Int, _ words: [String], _ choreography: KaraokeLineChoreography?, fill: KaraokeTagStyle = .kf, zone: ZoneKind = .bottom) -> ExportableSubtitleCue {
        let each = (end - start) / 10 / words.count, karaoke = CueKaraoke(
            syllables: words.map { .init(text: $0, durationCs: each) }, tagStyle: fill, style: colors.animated(KaraokeAnimation(choreography: choreography))
        )
        return ExportableSubtitleCue(index: index, startMs: start, endMs: end, zone: zone, text: karaoke.text, karaoke: karaoke)
    }

    static func events(_ cues: [ExportableSubtitleCue], _ options: SubtitleExportOptions = SubtitleExportOptions()) -> [ScriptEvent] {
        ASSExporter.render(cues, options: options).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
    }

    /// From the first moment to the last one of the events that have one of the letters. They can come one by one, in any order.
    static func window(_ events: [ScriptEvent], _ letters: String) -> ClosedRange<Int>? {
        let own = events.filter { event in !event.text.contains("\\p1") && event.letters.contains(where: letters.contains) }
        guard let start = own.map(\.start).min(), let end = own.map(\.end).max() else { return nil }
        return start...end
    }
}

private func animation(_ entrance: LineTransitionSpec?, _ exit: LineTransitionSpec? = nil, linked: Bool? = nil) -> KaraokeAnimation {
    KaraokeAnimation(choreography: KaraokeLineChoreography(entrance: entrance, exit: exit, isLinked: linked))
}

@Suite("19i Ways in and out of a line")
struct KaraokeChoreographyTests {
    private static func make(_ entrance: LineTransitionSpec) -> KaraokeAnimation { animation(entrance) }

    @Test("Every effect works on both sides, with every unit and curve, for lines of any length", arguments: KaraokeLineEffect.allCases)
    func effects(_ effect: KaraokeLineEffect) {
        for (place, unit) in CascadeUnit.allCases.enumerated() {
            for (number, direction) in LineDirection.allCases.enumerated() {
                let easing = EasingCurve.allCases[(place + number) % EasingCurve.allCases.count], order = CascadeOrder.allCases[(place + number) % CascadeOrder.allCases.count]
                let spec = LineTransitionSpec(effect, direction: direction, easing: easing, unit: unit, order: order), animation = animation(spec)
                // Every unit and every side get each of the lengths.
                for (end, lead) in [[(4_000, 60), (4_000, 0), (1_150, 0)][(place + number) % 3]] {
                    let karaoke = Song.karaoke(animation, number.isMultiple(of: 2) ? .kf : .k, lead: lead, style: number == 3 ? KaraokeStyle.presets[1] : KaraokeStyle())
                    let events = Song.events(karaoke, end: end), window = Song.window(animation, end: end)
                    #expect(!events.isEmpty && events.count <= KaraokeAnimation.maxEventsPerLine)
                    for event in events { #expect(Song.problems(event, start: window.lowerBound, end: window.upperBound) == [], "\(effect) \(unit) \(direction): \(event)") }
                    #expect(events.map(\.start).min() == window.lowerBound && events.map(\.end).max() == window.upperBound, "\(effect) \(unit) \(direction) \(order) \(end) \(lead) \(window) \(events.map(\.start).min() ?? 0) \(events.map(\.end).max() ?? 0)")
                }
            }
        }
    }

    @Test("While it is sung, every syllable is there at its place and starts at its hundredth of a second", arguments: KaraokeLineEffect.allCases)
    func timing(_ effect: KaraokeLineEffect) throws {
        for unit in CascadeUnit.allCases {
            var animation = animation(LineTransitionSpec(effect, unit: unit))
            // With a beat, every syllable has an event of its own.
            animation.beats = [.pop: Song.usual]
            let events = Song.events(Song.karaoke(animation, .k, lead: 0)), sung = events.filter { $0.layer == 1 }
            #expect(sung.map(\.letters) == ["so", "ra", "ni", "sa", "ku", "ha", "na"], "\(effect) \(unit)")
            #expect(sung.map(\.start) == (0..<7).map { 100 + 28 * $0 } && sung.map(\.end) == (1...7).map { 100 + 28 * $0 })
            // All of it can be seen in the middle of the line.
            #expect(sung[3].text.contains(#"\alpha&HFF&"#) == false && !sung[3].text.contains("clip("))
        }
        // As one text, the sweep waits for the time before the line.
        let whole = Song.events(Song.karaoke(KaraokeChoreographyTests.make(LineTransitionSpec(.fade)), lead: 10))
        #expect(whole.count == 1 && whole[0].start == 65 && whole[0].end == 435 && whole[0].text.contains(#"{\k45}{\kf28}so{\kf28}ra "#))
    }

    @Test("Both sides have their own effect, time and curve")
    func asymmetric() throws {
        let animation = animation(LineTransitionSpec(.blur, durationMs: 300, easing: .easeOutSnap), LineTransitionSpec(.scale, durationMs: 200, easing: .easeInRush))
        let event = try #require(Song.events(Song.karaoke(animation)).first)
        #expect(event.text.contains(#"\t(0,300,0.4,"#) && event.text.contains(#"\t(3500,3700,2.4,"#))
        #expect(event.text.contains(#"\blur10"#) && !event.text.contains(#"\t(3500,3700,2.4,\blur"#))
        // Linked, the line leaves the way it came: what decelerates on the way in is slow at first on the way out.
        let linked = try #require(Song.events(Song.karaoke(KaraokeChoreographyTests.make(LineTransitionSpec(.scale, durationMs: 300, easing: .easeOutSnap)))).first)
        #expect(linked.text.contains(#"\t(0,300,0.4,\fscx100"#) && linked.text.contains(#"\t(3400,3700,2.4,\fscx50"#))
        // Only one side
        let entrance = KaraokeLineChoreography(entrance: LineTransitionSpec(.scale), exit: nil, isLinked: false)
        #expect(entrance.shownExit == nil && Song.events(Song.karaoke(KaraokeAnimation(choreography: entrance)))[0].text.matches(of: /\\t\((\d+),/).map(\.output.1) == ["0", "0"])
    }

    @Test("Each curve is the number of its table, and a spring goes through its place", arguments: zip(EasingCurve.allCases, [1, 0.4, 2.4, 0.6, 0.45, 1.8]))
    func easing(_ curve: EasingCurve, _ accel: Double) throws {
        #expect(curve.accel == accel)
        let text = try #require(Song.events(Song.karaoke(animation(LineTransitionSpec(.elasticAccordion, durationMs: 400, easing: curve), nil, linked: false))).first).text
        let steps = text.matches(of: /\\t\((\d+),(\d+),(?:([\d.]+),)?\\fscx([\d.]+)/)
        if curve == .springOvershoot {
            #expect(steps.map { String($0.output.3 ?? "") } == ["0.45", "0.7"] && steps.map(\.output.4) != ["100", "100"] && steps.last?.output.4 == "100")
            #expect(Double(steps[0].output.4)! > 100)
        } else {
            #expect(steps.count == 1 && steps[0].output.3.map(String.init) == (accel == 1 ? nil : ASSNumber.format(accel)) && steps[0].output.4 == "100")
        }
    }

    // MARK: Orders

    @Test("The app offers a side only where it changes something", arguments: KaraokeLineEffect.allCases)
    func directions(_ effect: KaraokeLineEffect) {
        for unit in CascadeUnit.allCases {
            func rows(_ direction: LineDirection) -> [String] {
                let spec = LineTransitionSpec(effect, direction: direction, unit: unit), animation = KaraokeAnimation(choreography: KaraokeLineChoreography(entrance: spec, exit: spec))
                return Song.events(Song.karaoke(animation)).map { "\($0.start) \($0.end) \($0.text)" }
            }
            let offered = LineTransitionSpec(effect, unit: unit).directions
            #expect(Set(offered.map(rows)).count == offered.count, "\(effect) \(unit)")
            #expect(offered.contains(.auto) == false)
            if offered.isEmpty { #expect(LineDirection.allCases.allSatisfy { rows($0) == rows(.auto) }, "\(effect) \(unit)") }
        }
    }

    @Test("A player that shows one line gives it all of its time")
    func leads() {
        let line = KaraokeAnimation(choreography: KaraokeLineChoreography(entrance: LineTransitionSpec(.slide), leadInMs: 400, leadOutMs: 350))
        #expect(line.shownLeads(startMs: 5_000) == (400, 350))
        #expect(line.shownLeads(startMs: 100).inMs == 100, "Nothing starts before the video")
        #expect(KaraokeAnimation(entrances: [.fade: KaraokeEffectAmount()]).shownLeads(startMs: 5_000) == (0, 0))
    }

    @Test("The five orders of a cascade")
    func orders() {
        func order(_ order: CascadeOrder, _ count: Int, line: Int = 0) -> [Int] { order.places(count, lineIndex: line, effect: .slide) }
        #expect(order(.leftToRight, 5) == [0, 1, 2, 3, 4] && order(.rightToLeft, 5) == [4, 3, 2, 1, 0])
        #expect(order(.centerOut, 5) == [2, 1, 3, 0, 4] && order(.centerOut, 4) == [1, 2, 0, 3])
        #expect(order(.edgesIn, 5) == [0, 4, 1, 3, 2] && order(.edgesIn, 4) == [0, 3, 1, 2])
        // Mixed, but the same every time, and another way for another line.
        let mixed = order(.seededRandom, 12)
        #expect(mixed.sorted() == Array(0..<12) && mixed != Array(0..<12) && mixed == order(.seededRandom, 12) && mixed != order(.seededRandom, 12, line: 1))
        #expect(CascadeOrder.allCases.allSatisfy { order($0, 0).isEmpty && order($0, 1) == [0] })
    }

    @Test("Words, syllables and letters start one after the other", arguments: CascadeOrder.allCases)
    func cascade(_ order: CascadeOrder) {
        for (unit, texts) in [(CascadeUnit.perWord, ["sora", "ni", "saku", "hana"]), (.perSyllable, ["so", "ra", "ni", "sa", "ku", "ha", "na"]), (.perCharacter, "soranisakuhana".map(String.init))] {
            let spec = LineTransitionSpec(.slide, durationMs: 200, unit: unit, order: order, staggerMs: 20), animation = animation(spec, nil, linked: false)
            let events = Song.events(Song.karaoke(animation, .k, lead: 60)).filter { $0.start < 100 }
            var starts: [Int] = [], rest = events
            for text in texts {
                let own = rest.firstIndex { $0.letters == text }
                starts.append(own.map { rest[$0].start } ?? -1)
                // The same letter can be there more than once.
                if let own { rest.removeAll { [first = rest[own]] in $0.letters == first.letters && $0.text.contains(first.text.prefix(20)) } }
            }
            let expected = order.places(texts.count, lineIndex: 0, effect: .slide)
            #expect(Set(starts).count == texts.count || unit == .perCharacter, "\(unit) \(starts)")
            if unit != .perCharacter { #expect(starts.indices.sorted { starts[$0] < starts[$1] } == expected, "\(order) \(unit) \(starts)") }
            #expect(events.map(\.start).min() == 65)
        }
    }

    @Test("A word on its way is one text, and its syllables take over when it is there")
    func words() throws {
        let spec = LineTransitionSpec(.slide, durationMs: 200, unit: .perWord, staggerMs: 40), events = Song.events(Song.karaoke(animation(spec, nil, linked: false), .k, lead: 60))
        let word = try #require(events.first { $0.letters == "sora" }), syllables = events.filter { $0.letters == "so" || $0.letters == "ra" }
        #expect(events.count { $0.letters == "sora" } >= 1 && syllables.map(\.start).min() == events.filter { $0.letters == "sora" }.map(\.end).max())
        #expect(word.start == 65)
        // Nothing of a word is there twice at any time.
        for time in stride(from: 65, to: 400, by: 1) {
            let now = events.filter { $0.start <= time && time < $0.end }.map(\.letters).joined().filter { $0 != " " }
            #expect("soranisakuhana".count >= now.count, "\(time) \(now)")
        }
    }

    // MARK: Time around a line

    @Test("The time before and after a line is what the reference says", arguments: [
        (350, nil, 350), (350, 1_000, 350), (350, 720, 350), (350, 700, 340), (350, 100, 40), (350, 20, 0), (350, 0, 0), (0, 1_000, 0), (2_000, nil, 1_000),
    ] as [(Int, Int?, Int)])
    func clamped(_ lead: Int, _ gap: Int?, _ expected: Int) { #expect(KaraokeLineChoreography.clamped(lead, gapMs: gap) == expected) }

    @Test("Lines on one row never overlap, whatever they do", arguments: KaraokeAnimationPreset.curated.filter { $0.animation.choreography?.hasLanes == false && ($0.animation.lineTransition?.handoffMode ?? KaraokeLineHandoffMode.none) == KaraokeLineHandoffMode.none })
    func neighbors(_ preset: KaraokeAnimationPreset) throws {
        let choreography = try #require(preset.animation.choreography), names = ["ba", "di", "fu", "ge", "ko"]
        // Gaps of 0, 10, 30, 400 and 2,000 milliseconds.
        let times = [(200, 1_700), (1_700, 3_200), (3_210, 4_700), (4_730, 6_000), (6_400, 8_000)]
        let events = Verse.events(zip(names, times).enumerated().map { Verse.cue($0, $1.1.0, $1.1.1, [$1.0], choreography) })
        let windows = names.map { Verse.window(events, $0) }.compactMap(\.self)
        try #require(windows.count == 5)
        for (last, next) in zip(windows, windows.dropFirst()) { #expect(last.upperBound <= next.lowerBound, "\(windows)") }
        for (window, time) in zip(windows, times) { #expect(window.lowerBound <= time.0 / 10 && window.upperBound >= time.1 / 10) }
        // Two lines share the time between them.
        #expect(windows[3].upperBound == 600 + min(190, choreography.leadOutMs) / 10 && windows[4].lowerBound == 640 - min(190, choreography.leadInMs) / 10)
        // Before the start of the video there is nothing.
        #expect(windows[0].lowerBound == max(0, 200 - choreography.leadInMs) / 10)
    }

    /// 19n: the one exception, and only for two lines that both ask for it.
    @Test("Lines that hand over share the row only for as long as that takes", arguments: KaraokeAnimationPreset.curated.filter { ($0.animation.lineTransition?.handoffMode ?? KaraokeLineHandoffMode.none) != KaraokeLineHandoffMode.none })
    func handoffs(_ preset: KaraokeAnimationPreset) throws {
        let choreography = try #require(preset.animation.choreography), transition = try #require(choreography.transition), names = ["ba", "di", "fu", "ge", "ko"]
        let times = [(200, 1_700), (1_700, 3_200), (3_210, 4_700), (4_730, 6_000), (6_400, 8_000)]
        let events = Verse.events(zip(names, times).enumerated().map { Verse.cue($0, $1.1.0, $1.1.1, [$1.0], choreography) }), windows = names.map { Verse.window(events, $0) }.compactMap(\.self)
        try #require(windows.count == 5)
        for (place, last) in windows.enumerated().dropLast() {
            let end = times[place].1, handoff = KaraokeLineHandoff(config: transition, gapMs: times[place + 1].0 - end)
            // With a short gap, the next line comes in a little before the last one is over.
            #expect(last.upperBound <= (end + handoff.leadOutMs) / 10 && windows[place + 1].lowerBound >= (end - handoff.earlyMs) / 10, "\(place): \(windows) \(handoff.lengthMs)")
        }
        for (first, third) in zip(windows, windows.dropFirst(2)) { #expect(first.upperBound < third.lowerBound) }
    }

    @Test("On two rows, a line comes in while the last one is still sung")
    func dualRow() throws {
        let choreography = KaraokeLineChoreography(entrance: LineTransitionSpec(.slide), leadInMs: 400, leadOutMs: 300, staging: .dualRowStaging)
        let cues = (0..<4).map { Verse.cue($0, 1_000 + 1_500 * $0, 2_500 + 1_500 * $0, ["\(["one", "tua", "lib", "gry"][$0])"], choreography) }
        let events = Verse.events(cues), windows = ["one", "tua", "lib", "gry"].compactMap { Verse.window(events, $0) }
        #expect(windows == [60...280, 210...430, 360...580, 510...730])
        func heights(_ letters: String) -> Set<Double> { Set(events.filter { $0.letters == letters }.flatMap { ($0.numbers("pos") + $0.numbers("move")).map { $0[1] } }) }
        // The font is 52 pixels high, so the second row is 65 above the first one. Which one it is goes back and forth.
        let rows = ["one", "tua", "lib", "gry"].map(heights)
        try #require(rows.allSatisfy { $0.count == 1 })
        #expect(rows[0] == rows[2] && rows[1] == rows[3] && rows[0].first! - rows[1].first! == 65)
        // The sides change with the rows.
        func from(_ letters: String) -> Double { events.first { $0.letters == letters && !$0.numbers("move").isEmpty }.map { $0.numbers("move")[0][0] - $0.numbers("move")[0][2] } ?? 0 }
        #expect(from("one") < 0 && from("tua") > 0 && from("lib") < 0 && from("gry") > 0)
        // At the top, the second row is the lower one.
        let top = Verse.events((0..<2).map { Verse.cue($0, 1_000 + 1_500 * $0, 2_500 + 1_500 * $0, ["\(["one", "two"][$0])"], choreography, zone: .top) })
        let places = ["one", "two"].compactMap { letters in top.first { $0.letters == letters }?.numbers("move").first?[1] ?? top.first { $0.letters == letters }?.numbers("pos").first?[1] }
        try #require(places.count == 2)
        #expect(places[1] - places[0] == 65)
        // Without a crossfade they wait for each other on two rows as well.
        var strict = choreography
        strict.collisionMode = .clampToGap
        let waiting = Verse.events((0..<2).map { Verse.cue($0, 1_000 + 1_500 * $0, 2_500 + 1_500 * $0, ["\(["one", "two"][$0])"], strict) })
        #expect(Verse.window(waiting, "ne")?.upperBound == 250 && Verse.window(waiting, "tw")?.lowerBound == 250)
    }

    @Test("Lines take turns with their sides")
    func alternating() {
        let spec = LineTransitionSpec(.slide)
        func ways(_ staging: AlternatingStagingMode, _ index: Int, mirrors: Bool = false, from: LineDirection = .auto) -> [LineDirection?] {
            var first = spec
            first.direction = from
            let ways = KaraokeLineChoreography(entrance: first, staging: staging, mirrorsExit: mirrors).transitions(at: KaraokeLinePlace(index: index))
            return [ways.entrance?.direction, ways.exit?.direction]
        }
        #expect(ways(.none, 0) == ways(.none, 1))
        #expect(ways(.alternateSides, 0) == [.left, .right] && ways(.alternateSides, 1) == [.right, .left] && ways(.alternateSides, 2) == [.left, .right])
        #expect(ways(.alternateSides, 0, from: .right) == [.right, .left] && ways(.alternateSides, 1, from: .right) == [.left, .right])
        #expect(ways(.alternateSides, 0, mirrors: true) == [.left, .left] && ways(.alternateSides, 1, mirrors: true) == [.right, .right])
        #expect(ways(.alternateTopBottom, 0) == [.up, .down] && ways(.alternateTopBottom, 1) == [.down, .up])
        #expect(ways(.dualRowStaging, 0) == [.left, .right] && ways(.dualRowStaging, 1) == [.right, .left])
    }

    @Test("A line counts from the start of its song, and lines of one moment take one turn")
    func places() {
        func span(_ start: Int, _ end: Int, _ zone: Int = 0, sung: Bool = true) -> KaraokeLinePlace.Span { .init(startMs: start, endMs: end, isSung: sung, zone: zone) }
        // Romaji and kanji at the same time, then the next line, a long pause, and another song.
        let places = KaraokeLinePlace.places(of: [span(1_000, 3_000), span(1_010, 2_990, 1), span(3_500, 5_000), span(3_500, 5_000, 1), span(5_000, 7_000), span(30_000, 32_000)])
        #expect(places.map(\.index) == [0, 0, 1, 1, 2, 0])
        #expect(places[0].gapBeforeMs == nil && places[0].gapAfterMs == 500 && places[2].gapBeforeMs == 500 && places[2].gapAfterMs == 0 && places[3].gapBeforeMs == 510)
        // Lines that run into each other leave no time. One that is there all the time does not count.
        #expect(KaraokeLinePlace.places(of: [span(0, 1_100), span(1_000, 3_000)]).map(\.gapBeforeMs) == [nil, 0])
        #expect(KaraokeLinePlace.places(of: [span(0, 9_000, sung: false), span(1_000, 3_000)]).map(\.gapBeforeMs) == [nil, nil])
    }

    // MARK: Budget and files

    @Test("A line of every kind of effect at once keeps to 5,000 events", arguments: KaraokeLineEffect.allCases.enumerated().map(\.self))
    func budget(_ number: Int, _ effect: KaraokeLineEffect) {
        let unit = CascadeUnit.allCases[number % CascadeUnit.allCases.count]
        let animation = KaraokeAnimation(
            beats: [.pop: Song.usual, .ghostAfterimage: Song.usual], fillEffect: .verticalGradient, particles: KaraokeParticleLayer(shape: .star, path: .fireworksBurst, density: 1),
            gradient: KaraokeGradientConfig(.rainbow, target: .both, mode: .vertical, isUltra: true), glowOutline: .init(.neonPulseHollow), popOff: PopOffFallConfig(),
            backdrop: BehindSyllableBackdrop(), choreography: KaraokeLineChoreography(entrance: LineTransitionSpec(effect, unit: unit, order: .seededRandom))
        )
        var karaoke = Song.karaoke(animation, .kf, style: KaraokeStyle.presets[1])
        karaoke.syllables += karaoke.syllables + karaoke.syllables
        let events = Song.events(karaoke, end: 8_000)
        #expect(events.count <= KaraokeAnimation.maxEventsPerLine && Set(events.map(\.letters)).contains { $0.contains("so") }, "\(effect) \(events.count)")
        if number < 4 { #expect(events == Song.events(karaoke, end: 8_000)) }
    }

    @Test("Animations of before open as they were, and are saved the same way")
    func decoding() throws {
        // As `19d-2`, `19g` and `19h` wrote them.
        for old in [
            #"{"beats":{"glow":{"intensity":1,"speed":1}},"entrances":{"fade":{"intensity":1,"speed":1}},"exits":{"fade":{"intensity":1,"speed":1}}}"#,
            #"{"entrances":{"diagonalWipe":{"intensity":1,"speed":1}},"fillEffect":"verticalGradient","particles":{"accentHex":"","density":0.5,"path":"radialBurst","primaryHex":"","scale":1,"shape":"star"}}"#,
            #"{"entrances":{"tornadoVortex":{"intensity":1,"speed":1}},"popReturn":{"amount":{"intensity":1,"speed":1},"kind":"crispScalePop"}}"#,
        ] {
            let animation = try JSONDecoder().decode(KaraokeAnimation.self, from: Data(old.utf8))
            #expect(animation.choreography == nil && !animation.isEmpty)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            #expect(try !String(decoding: encoder.encode(animation), as: UTF8.self).contains("choreography"))
            #expect(try JSONDecoder().decode(KaraokeAnimation.self, from: encoder.encode(animation)) == animation)
        }
        let full = KaraokeAnimation(choreography: KaraokeLineChoreography(
            entrance: LineTransitionSpec(.irisCircleExpand, direction: .up, durationMs: 700, easing: .springOvershoot, intensity: 0.9, unit: .perWord, order: .edgesIn, staggerMs: 60),
            exit: LineTransitionSpec(.pageTurnFold3D), leadInMs: 500, leadOutMs: 0, collisionMode: .clampToGap, staging: .dualRowStaging, mirrorsExit: true, pairedSync: .mirrorExact
        ))
        #expect(try JSONDecoder().decode(KaraokeAnimation.self, from: JSONEncoder().encode(full)) == full)
        // What a newer version wrote is left out, and numbers stay in their range.
        let odd = try JSONDecoder().decode(KaraokeAnimation.self, from: Data(#"{"choreography":{"entrance":{"effect":"warp9"},"exit":{"effect":"slide","durationMs":99999},"isLinked":false,"leadInMs":-5,"staging":"spiral"}}"#.utf8))
        #expect(odd.choreography?.entrance == nil && odd.choreography?.exit?.durationMs == 1_200 && odd.choreography?.leadInMs == 0 && odd.choreography?.staging == AlternatingStagingMode.none)
    }

    @Test("Small shapes are centered on their syllable", arguments: KaraokeParticleShape.allCases)
    func particles(_ shape: KaraokeParticleShape) throws {
        // libass centers a drawing by its size and forgets where it starts, so every drawing starts in the corner.
        let animation = KaraokeAnimation(particles: KaraokeParticleLayer(shape: shape, path: .twinkleHalo, density: 0.5)), shapes = Song.events(Song.karaoke(animation)).filter(\.isShape)
        try #require(!shapes.isEmpty)
        for event in shapes {
            let numbers = event.text.replacing(/\{[^}]*\}/, with: "").split(separator: " ").compactMap { Double($0) }
            let x = stride(from: 0, to: numbers.count, by: 2).map { numbers[$0] }, y = stride(from: 1, to: numbers.count, by: 2).map { numbers[$0] }
            #expect(x.min() == 0 && y.min() == 0 && event.text.contains(#"\an5"#))
        }
    }
}

// MARK: - Lines beside a sung one

@Suite("19i Translations that follow a song")
struct KaraokeCompanionTests {
    private static func cues(_ sync: PairedTrackSyncMode, zone: ZoneKind = .top, entrance: LineTransitionSpec = LineTransitionSpec(.shatterScatterOut, unit: .perCharacter)) -> [ExportableSubtitleCue] {
        let choreography = KaraokeLineChoreography(entrance: entrance, leadInMs: 400, leadOutMs: 300, pairedSync: sync)
        return (0..<2).flatMap { number -> [ExportableSubtitleCue] in
            let start = 1_000 + 3_000 * number, sung = Verse.cue(2 * number, start, start + 2_000, ["so", "ra ", "ni ", "sa", "ku"], choreography)
            return [sung, ExportableSubtitleCue(index: 2 * number + 1, startMs: start, endMs: start + 2_000, zone: zone, text: "Flowers in the sky", song: SongTag(section: .op))]
        }
    }

    private static func translation(_ sync: PairedTrackSyncMode, zone: ZoneKind = .top) -> [ScriptEvent] { Verse.events(cues(sync, zone: zone)).filter { !$0.style.hasPrefix("Karaoke") } }

    @Test("Without a sync, a translation is written as before")
    func off() {
        let lines = Self.translation(.off), plain = Verse.events(Self.cues(.off).filter { $0.karaoke == nil })
        #expect(lines == plain && lines.map(\.text) == [#"{\an8}Flowers in the sky"#, #"{\an8}Flowers in the sky"#])
    }

    @Test("It gets the same ways and the same time")
    func mirrored() throws {
        let lines = Self.translation(.mirrorExact)
        #expect(lines.map(\.start).min() == 60 && lines.map(\.end).max() == 630 && lines.contains { $0.letters.count == 1 && $0.text.contains(#"\frz"#) })
        #expect(lines.contains { $0.letters == "Flowers in the sky" || $0.letters.hasPrefix("Flowers") } && Set(lines.map(\.style)) == ["Opening Translation"])
        #expect(lines.allSatisfy { !$0.text.contains(#"\k"#) && Song.problems($0, start: 60, end: 630) == [] })
        #expect(lines.count <= 2 * KaraokeAnimation.maxEventsPerLine)
    }

    @Test("Softly, it only fades and slides")
    func soft() throws {
        let lines = Self.translation(.softComplementary)
        #expect(lines.map(\.start).min() == 60 && lines.map(\.end).max() == 630 && lines.allSatisfy { $0.letters == "Flowers in the sky" && !$0.text.contains(#"\frz"#) })
        #expect(lines.contains { $0.text.contains(#"\move("#) } && lines.allSatisfy { Song.problems($0, start: 60, end: 630) == [] })
    }

    @Test("At the same edge it stays clear of the sung line")
    func clear() throws {
        let events = Verse.events(Self.cues(.softComplementary, zone: .bottom)), line = try #require(events.first { $0.letters.hasPrefix("Flowers") })
        let y = try #require((line.numbers("move") + line.numbers("pos")).first?[1])
        #expect(y < 1_080 - 36 - 40)
    }

    @Test("A line that is no part of a song, and one at another time, stay as they are")
    func others() {
        var cues = Self.cues(.mirrorExact)
        cues.append(ExportableSubtitleCue(index: 9, startMs: 1_000, endMs: 3_000, zone: .top, text: "Look over there"))
        cues.append(ExportableSubtitleCue(index: 10, startMs: 9_000, endMs: 11_000, zone: .top, text: "Later", song: SongTag(section: .op)))
        let events = Verse.events(cues)
        #expect(events.filter { $0.letters == "Look over there" }.map(\.text) == [#"{\an8}Look over there"#] && events.filter { $0.letters == "Later" }.map { $0.end - $0.start } == [200])
    }

    @Test("The neighbors of a line count when it is shown alone")
    func context() {
        let choreography = KaraokeLineChoreography(entrance: LineTransitionSpec(.slide), staging: .alternateSides)
        let cues = (0..<3).map { Verse.cue($0, 1_000 + 2_000 * $0, 2_900 + 2_000 * $0, ["\(["one", "two", "tri"][$0])"], choreography) }
        var options = SubtitleExportOptions()
        options.karaokeContext = [cues[0], cues[2]]
        let all = Verse.events(cues).filter { $0.letters == "two" }
        #expect(Verse.events([cues[1]], options) == all && Verse.events([cues[1]]) != all && !all.isEmpty)
    }
}
