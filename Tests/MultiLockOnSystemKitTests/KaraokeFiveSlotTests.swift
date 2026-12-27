import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import Testing

private let usual = KaraokeEffectAmount()

/// Whether libass can read all of a line, for lines of any length and at two sizes, never with too many events.
private func check(_ animation: KaraokeAnimation, _ fill: KaraokeTagStyle, _ name: String, sourceLocation: SourceLocation = #_sourceLocation) {
    for (end, lead, height) in [(4_000, 60, 1_080), (2_000, 0, 720), (1_100, 0, 1_080)] {
        let events = Song.events(Song.karaoke(animation, fill, lead: lead), end: end, width: height * 16 / 9, height: height)
        #expect(!events.isEmpty && events.count <= KaraokeAnimation.maxEventsPerLine, "\(name)", sourceLocation: sourceLocation)
        for event in events { #expect(Song.problems(event, end: end / 10) == [], "\(name): \(event)", sourceLocation: sourceLocation) }
    }
}

/// The colors that a tag gives, in order.
private func colors(_ tag: String, in text: String) -> [String] {
    text.components(separatedBy: "\\\(tag)&H").dropFirst().map { "&H" + $0.prefix(7) }
}

/// The middle of the first letter is not quite where a line starts.
private func isNear(_ a: String?, _ b: String) -> Bool {
    func parts(_ code: String) -> [Int] { stride(from: 2, to: 8, by: 2).compactMap { Int(code.dropFirst($0).prefix(2), radix: 16) } }
    return a.map { zip(parts($0), parts(b)).allSatisfy { abs($0 - $1) <= 60 } && parts($0).count == 3 } ?? false
}

private extension KaraokeGradientPalette {
    /// Of `.ass`.
    var codes: [String] { stops.compactMap { ASSExporter.assColorCode(fromHex: $0) } }
}

// MARK: - Gradients

@Suite("19h Karaoke gradients")
struct KaraokeGradientTests {
    private static let five = ["#FF0000", "#FFFF00", "#00FF00", "#00FFFF", "#0000FF"]

    @Test("Each mode takes two to five colors for the letters, the outline or both, and starts and ends with the first and the last", arguments: GradientMode.allCases, 2...5)
    func modes(_ mode: GradientMode, _ count: Int) throws {
        let stops = Array(Self.five.prefix(count - 1)) + [Self.five[4]], first = "&H0000FF&", last = "&HFF0000&"
        for target in GradientTarget.allCases {
            let animation = KaraokeAnimation(gradient: KaraokeGradientConfig(stops: stops, target: target, mode: mode))
            for fill in KaraokeTagStyle.allCases { check(animation, fill, "\(mode) \(target) \(fill)") }
            let events = Song.events(Song.karaoke(animation)), text = events.map(\.text).joined()
            // 19n: letters with bands of their own have five of them.
            #expect(events.allSatisfy { $0.letters == "sora ni saku hana" } && events.count == (mode == .vertical ? 8 : mode.isAcross ? 5 : 1))
            for (tag, isColored) in [("1c", target.hasFill), ("2c", target.hasNext), ("3c", target.hasOutline)] {
                let found = colors(tag, in: text)
                if isColored, mode == .wave {
                    #expect(found.contains { isNear($0, first) } && found.contains { isNear($0, last) }, "\(target) \(found)")
                } else if isColored {
                    #expect(mode == .horizontalLine || mode == .diagonal ? isNear(found.first, first) && isNear(found.last, last) : found.first == first && found.last == last, "\(target) \(found)")
                } else {
                    #expect(!found.contains(first) && !found.contains(last))
                }
            }
        }
    }

    @Test("From the top to the bottom there are eight bands without a gap, or twelve, and a glow in one color stays whole")
    func bands() {
        for (isUltra, count) in [(false, 8), (true, 12)] {
            let animation = KaraokeAnimation(gradient: KaraokeGradientConfig(.fire, isUltra: isUltra))
            let events = Song.events(Song.karaoke(animation)), clips = events.map { $0.numbers("clip")[0] }
            #expect(events.count == count && clips.first?[1] == 0 && clips.last?[3] == 1_080)
            #expect(zip(clips, clips.dropFirst()).allSatisfy { $0[3] == $1[1] } && Set(events.flatMap { colors("1c", in: $0.text) }).count == count)
            #expect(events.allSatisfy { $0.text.contains(#"{\kf28}so"#) })
            #expect(Song.events(Song.karaoke(animation, style: KaraokeStyle.presets[1])).count == count + 1)
        }
    }

    @Test("Along the line, in each syllable and letter by letter, a sweep keeps its time")
    func along() throws {
        func letters(_ mode: GradientMode) throws -> [String] {
            let event = try #require(Song.events(Song.karaoke(KaraokeAnimation(gradient: KaraokeGradientConfig(.sunset, mode: mode)))).first)
            // The letters of each syllable share its 28 hundredths of a second.
            let times = event.text.matches(of: /\\kf(\d+)/).compactMap { Int($0.1) }
            #expect(times.reduce(0, +) == 7 * 28 && times.count == 14, "\(times)")
            return colors("1c", in: event.text)
        }
        let line = try letters(.horizontalLine), syllable = try letters(.horizontalPerSyllable), step = try letters(.perCharacterStep), ends = KaraokeGradientPalette.sunset.codes
        #expect(line.count == 14 && Set(line).count == 14 && line[0] != line[1])
        #expect(syllable == (0..<7).flatMap { _ in [ends[0], ends[2]] })
        #expect(step.first == ends[0] && step.last == ends[2] && Set(step).count == 14)
        // Wide letters are further apart in the line, and every step is the same from letter to letter.
        #expect(line != step)
    }

    @Test("A second row starts over along the line, and goes on letter by letter")
    func rows() {
        let words = (0..<24).map { _ in CueKaraoke.Syllable(text: "hana ", durationCs: 10) }
        func first(_ mode: GradientMode) -> [Set<String>] {
            let animation = KaraokeAnimation(beats: [.pop: usual], gradient: KaraokeGradientConfig(.fire, mode: mode))
            let events = Song.events(CueKaraoke(leadCs: 20, syllables: words, tagStyle: .k, style: KaraokeStyle().animated(animation)), end: 9_000)
            let rows = Dictionary(grouping: events.filter { $0.text.contains("\\k10") }) { $0.numbers("pos").first?[1] ?? 0 }.sorted { $0.key < $1.key }
            return rows.map { Set($0.value.flatMap { colors("1c", in: $0.text) }) }
        }
        let start = KaraokeGradientPalette.fire.codes[0], line = first(.horizontalLine), step = first(.perCharacterStep)
        #expect(line.count == 2 && line.allSatisfy { $0.contains { isNear($0, start) } }, "\(line)")
        #expect(step.count == 2 && step[0].contains(start) && !step[1].contains { isNear($0, start) }, "\(step)")
    }

    @Test("Letters and outline can have colors of their own, and every color of `.ass` is a whole one", arguments: KaraokeGradientPalette.builtIn)
    func palettes(_ palette: KaraokeGradientPalette) {
        #expect(KaraokeGradientPalette.builtIn.count == 12 && Set(KaraokeGradientPalette.builtIn.map(\.name)).count == 12)
        #expect(KaraokeGradientConfig.stopRange.contains(palette.stops.count) && palette.codes.count == palette.stops.count)
        let own = KaraokeGradientConfig(stops: palette.stops, outlineStops: ["#000000", "#404040"], target: .both, mode: .vertical)
        #expect(own.outlineColor(at: 0) == "&H000000&" && own.outlineColor(at: 1) == "&H404040&" && own.fillColor(at: 0) == palette.codes[0])
        for place in [-1, 0, 0.13, 0.5, 0.99, 1, 7, .nan, .infinity] { #expect(own.fillColor(at: place).wholeMatch(of: /&H[0-9A-F]{6}&/) != nil) }
    }

    @Test("Colors come and go one by one, and there are always two to five")
    func stops() {
        var stops = ["#FF0000", "#0000FF"]
        KaraokeGradientConfig.addStop(to: &stops)
        #expect(stops == ["#FF0000", "#7F007F", "#0000FF"])
        for _ in 0..<9 { KaraokeGradientConfig.addStop(to: &stops) }
        #expect(stops.count == 5 && stops.first == "#FF0000" && stops.last == "#0000FF")
        KaraokeGradientConfig.removeStop(at: 0, from: &stops)
        KaraokeGradientConfig.removeStop(at: 40, from: &stops)
        #expect(stops.count == 4 && stops[0] == "#7F007F")
        for _ in 0..<9 { KaraokeGradientConfig.removeStop(at: 0, from: &stops) }
        #expect(stops.count == 2 && stops.last == "#0000FF")
    }
}

// MARK: - What a sung syllable does

@Suite("19h Karaoke Pop-Off, outlines and beats")
struct KaraokeSungEffectTests {
    @Test("Letters fall away themselves or as a copy, in every size of piece and every way", arguments: PopOffStructure.allCases, DetachGranularity.allCases)
    func popOff(_ structure: PopOffStructure, _ granularity: DetachGranularity) throws {
        for physics in PopOffPhysics.allCases {
            let animation = KaraokeAnimation(popOff: PopOffFallConfig(structure: structure, granularity: granularity, physics: physics)), name = "\(structure) \(granularity) \(physics)"
            for fill in KaraokeTagStyle.allCases { check(animation, fill, name) }
            let events = Song.events(Song.karaoke(animation)), flying = events.filter { $0.layer > 0 }, still = events.filter { $0.layer == 0 }
            switch structure {
            case .twoLayerLeaveBehind:
                // The whole karaoke line, from its start to its end, as if nothing else was there.
                #expect(still.map(\.text) == Song.events(Song.karaoke(.none)).map(\.text) && still[0].start == 100 && still[0].end == 400, "\(name)")
            case .detachOnly:
                // Each syllable waits, and is gone once it was sung.
                #expect(still.map(\.letters) == ["so", "ra", "ni", "sa", "ku", "ha", "na"] && still.map(\.end) == (0..<7).map { 160 + 28 * $0 }, "\(name)")
                #expect(events.map(\.end).max()! <= 400 && !flying.contains { $0.start < 160 })
            }
            let sizes: ClosedRange<Int> = switch granularity {
            case .singleCharacter: 1...1
            case .multiCharacterChunk: 2...3
            case .wholeSyllable: 2...2
            }
            #expect(!flying.isEmpty && flying.allSatisfy { sizes.contains($0.letters.count) }, "\(name)")
            // Every letter leaves once, and all of them are gone in the end.
            let lifts = flying.filter { event in !flying.contains { $0 != event && $0.letters == event.letters && $0.end == event.start } }
            #expect(lifts.map(\.letters).joined().count >= 12, "\(name): \(lifts.map(\.letters))")
            #expect(flying.contains { $0.text.contains(#"\alpha&HFF&"#) }, "\(name)")
            #expect(events == Song.events(Song.karaoke(animation)), "Always the same")
        }
    }

    @Test("Two or three letters go together, and never one alone behind them")
    func chunks() {
        #expect((1...9).map { DetachGranularity.multiCharacterChunk.chunks(of: $0).map(\.count) } == [[1], [2], [3], [2, 2], [3, 2], [3, 3], [3, 2, 2], [3, 3, 2], [3, 3, 3]])
        #expect(DetachGranularity.singleCharacter.chunks(of: 3) == [0..<1, 1..<2, 2..<3] && DetachGranularity.wholeSyllable.chunks(of: 5) == [0..<5])
        #expect(DetachGranularity.allCases.allSatisfy { $0.chunks(of: 0).isEmpty })
    }

    @Test("Down, up and around: the way that the letters fly", arguments: PopOffPhysics.allCases)
    func physics(_ physics: PopOffPhysics) throws {
        let animation = KaraokeAnimation(popOff: PopOffFallConfig(granularity: .wholeSyllable, physics: physics))
        let flight = Song.events(Song.karaoke(animation)).filter { $0.layer > 0 && $0.letters == "ra" }, moves = flight.flatMap { $0.numbers("move") }, text = flight.map(\.text).joined()
        let first = try #require(moves.first), last = try #require(moves.last), down = last[3] - first[1]
        switch physics {
        case .gravityArcDrop: #expect(flight.count == 2 && first[3] < first[1] && down > 60 && text.contains("\\frz"))
        case .straightPlunge: #expect(flight.count == 2 && down > 90 && last[2] == first[0] && last[3] - last[1] > first[3] - first[1])
        case .windScatter: #expect(down > 30 && abs(last[2] - first[0]) > 40)
        case .shrinkOutTumble: #expect(down < 0 && text.contains(#"\fscx30\fscy30"#) && text.contains("\\frz"))
        case .flip3DFall: #expect(down > 30 && (text.contains("\\frx") || text.contains("\\fry")))
        case .floatUpEvaporate: #expect(down < -50 && text.contains("\\blur4.5"))
        }
    }

    @Test("A sung syllable loses its inside and keeps a glowing outline until the line ends", arguments: GlowOutlineVariant.allCases)
    func glowOutline(_ variant: GlowOutlineVariant) throws {
        let animation = KaraokeAnimation(glowOutline: .init(variant))
        for fill in KaraokeTagStyle.allCases { check(animation, fill, "\(variant)") }
        let events = Song.events(Song.karaoke(animation, .k)).filter { $0.letters == "so" }
        try #require(events.count == 3)
        #expect(!events[0].text.contains("\\1a") && events[2].end == 400)
        // The shadow goes too, because it would show through.
        #expect(events[2].text.contains(#"\1a&HFF&\4a&HFF&"#) && events[2].text.contains("\\blur"))
        let color = try #require(colors("3c", in: events[2].text).last)
        #expect(color == "&HFFC85E&", "The outline has the color of the syllable")
        switch variant {
        case .softDissolveHollow: #expect(events[1].text.contains("\\1a&H00&") && !events[1].text.contains("\\bord"))
        case .flashFlareToHollow: #expect(events[1].text.contains("\\3c&HFFFFFF&") && events[1].text.contains(#"\bord9.2"#))
        case .popPlusHollow: #expect(events[1].text.contains(#"\fscx130\fscy130"#) && events[1].text.contains("\\3c&HFFFFFF&"))
        case .neonPulseHollow: #expect((events[1].text + events[2].text).matches(of: /\\blur7\.5|\\blur5\.8/).count >= 2)
        case .lingerPostSyllable: #expect(!events[1].text.contains("\\1a") && events[2].text.contains(#"\t(0,400,\1a&HFF&"#))
        }
    }

    @Test("A syllable pops and is as before when it was sung", arguments: PopReturnVariant.allCases)
    func popReturn(_ variant: PopReturnVariant) throws {
        let animation = KaraokeAnimation(popReturn: .init(variant))
        for fill in KaraokeTagStyle.allCases { check(animation, fill, "\(variant)") }
        // Long enough for all of it.
        let line = CueKaraoke(leadCs: 50, syllables: [.init(text: "sora", durationCs: 100), .init(text: " ni", durationCs: 100)], tagStyle: .k, style: KaraokeStyle().animated(animation))
        let events = Song.events(line).filter { $0.start >= 150 && $0.start < 250 }, sung = events.filter { $0.layer > 0 }.map(\.text).joined()
        switch variant {
        case .crispScalePop: #expect(sung.contains(#"\fscx128\fscy128"#))
        case .popWhiteBorderFlash: #expect(sung.contains(#"\fscx130\fscy130"#) && sung.contains(#"\3c&HFFFFFF&"#) && sung.contains("\\blur3"))
        case .elasticOvershoot: #expect([132, 94, 104].allSatisfy { sung.contains("\\fscx\($0)\\fscy\($0)") })
        case .popGlowHalo: #expect(sung.contains(#"\fscx120\fscy120"#) && events.contains { $0.layer == 0 && $0.text.contains(#"\3a&H70&\blur7.5\t(\fscx140\fscy140"#) })
        case .tiltPop: #expect(sung.contains(#"\fscx122\fscy122\frz"#))
        case .perCharacterWavePop: #expect(events.filter { $0.layer > 0 }.map(\.letters) == ["s", "o", "r", "a"] && Set(sung.matches(of: /\\t\((\d+),/).map(\.1)).count > 4)
        case .squashPop: #expect(sung.contains(#"\fscx112\fscy88"#) && sung.contains(#"\fscx95\fscy124"#))
        }
        // After it was sung, there is nothing left of the pop.
        let after = Song.events(line).filter { $0.start >= 250 && $0.letters == "sora" }
        #expect(after.count <= 1 && after.allSatisfy { !$0.text.contains("\\fscx") && !$0.text.contains("\\frz") })
    }

    static let newBeats: [KaraokeBeatEffect] = [
        .waveRipple, .pendulumSwing, .heartbeatDoublePulse, .glitchSlice, .inkBleedBloom, .strobeFlash, .typeJumpHold, .motionEchoRibbon, .rubberBandStretch, .wobbleJello,
        .verticalSplitSnap,
    ]

    @Test("Each new beat does what its name says, and a player can read it with any fill", arguments: newBeats)
    func beats(_ beat: KaraokeBeatEffect) throws {
        for amount in [usual, KaraokeEffectAmount(intensity: 2, speed: 3), KaraokeEffectAmount(intensity: 0.25, speed: 0.5)] {
            for fill in KaraokeTagStyle.allCases { check(KaraokeAnimation(beats: [beat: amount]), fill, "\(beat) \(amount)") }
        }
        let events = Song.events(Song.karaoke(KaraokeAnimation(beats: [beat: usual]), .k)), own = events.filter { $0.start >= 160 && $0.start < 188 }, text = own.map(\.text).joined()
        switch beat {
        case .waveRipple: #expect(own.contains { $0.letters == "s" } && own.contains { $0.letters == "o" } && own.flatMap { $0.numbers("move") }.contains { $0[1] != $0[3] })
        case .pendulumSwing: #expect(text.contains("\\org(") && text.contains(#"\frz12"#) && text.contains(#"\frz-8"#))
        case .heartbeatDoublePulse: #expect(text.contains(#"\fscx122"#) && text.contains(#"\fscx104"#) && text.contains(#"\fscx116"#))
        case .glitchSlice:
            #expect(own.count == 3 && own.allSatisfy { $0.numbers("clip").count == 1 } && Set(own.map { $0.numbers("move")[0][0] }).count == 3)
            #expect(own.allSatisfy { (80...120).contains(Int($0.numbers("move")[0][4])) })
        case .inkBleedBloom: #expect(text.contains(#"\t(\blur10\fscx115\fscy115\alpha&HFF&)"#))
        case .strobeFlash: #expect(colors("1c", in: text).count >= 5)
        case .typeJumpHold: #expect(own.contains { $0.numbers("move").first.map { $0[3] == $0[1] - 15 } == true })
        case .motionEchoRibbon: #expect(["60", "90", "C0"].allSatisfy { text.contains("\\alpha&H\($0)&") } && own.map(\.start).contains(164) && own.map(\.start).contains(168))
        case .rubberBandStretch: #expect(text.contains(#"\fscx128\fscy82"#) && text.contains(#"\fscx88\fscy114"#))
        case .wobbleJello: #expect(["0.18", "-0.14", "0.06"].allSatisfy { text.contains("\\fax\($0)") })
        default: #expect(beat == .verticalSplitSnap && own.count == 2 && own.map { $0.numbers("move")[0][1] - $0.numbers("move")[0][3] } == [-6, 6])
        }
    }
}

// MARK: - Lines and fills

@Suite("19h Karaoke entrances, exits and fills")
struct KaraokeNewLineEffectTests {
    private static let newLines = Array(KaraokeLineEffect.allCases.dropFirst(12).prefix(14)), newFills = KaraokeFillMode.allCases.filter { ![.instant, .smoothSweep, .outlineLead, .verticalGradient, .dualLayerGlow, .reverseFade].contains($0) }

    @Test("Each new entrance and exit moves the line, alone and with a beat, and it stands still between them", arguments: newLines)
    func lines(_ effect: KaraokeLineEffect) {
        #expect(Self.newLines.count == 14)
        for beats in [[:], [KaraokeBeatEffect.pop: usual]] {
            for animation in [KaraokeAnimation(entrances: [effect: usual], beats: beats), KaraokeAnimation(exits: [effect: usual], beats: beats), KaraokeAnimation(entrances: [effect: usual], exits: [effect: usual], beats: beats)] {
                for fill in KaraokeTagStyle.allCases { check(animation, fill, "\(effect) \(beats.isEmpty)") }
                #expect(Song.events(Song.karaoke(animation)) != Song.events(Song.karaoke(KaraokeAnimation(beats: beats))))
            }
        }
    }

    @Test("Each new fill colors the line, also with other effects", arguments: newFills)
    func fills(_ mode: KaraokeFillMode) throws {
        #expect(Self.newFills.count == 9)
        let effect = try #require(mode.effect), plain = KaraokeAnimation(fillEffect: effect)
        for animation in [plain, KaraokeAnimation(entrances: [.fade: usual], beats: [.pop: usual, .hop: usual], fillEffect: effect), KaraokeAnimation(fillEffect: effect, gradient: .init(.ice))] { check(animation, mode.tag, "\(mode)") }
        let sung = Song.events(Song.karaoke(plain, mode.tag)).filter { $0.start >= 160 && $0.start < 188 }.map(\.text), all = sung.joined()
        switch mode {
        case .centerOutWipe, .liquidFill: #expect(sung.count == 2 && sung[1].contains(#"\t(0,280,\clip("#))
        case .glossLightSweep: #expect(all.contains(#"\1c&HFFFFFF&"#) && all.contains(#"\t(0,280,\clip("#))
        case .chromaticSplitSweep: #expect(all.contains(#"\1c&HFFFF00&"#) && all.contains(#"\1c&HFF00FF&"#) && all.contains("\\kf28"))
        case .dualBorderNeonTube: #expect(all.contains(#"\3c&HFFFFFF&"#) && all.contains(#"\3a&H60&"#))
        case .spotlightCutout: #expect(sung.count == 2 && sung[0].contains("\\iclip(") && sung[1].contains("\\clip("))
        case .laserScanline: #expect(sung.count == 3 && sung[2].contains("\\blur3"))
        case .calligraphyBrushReveal: #expect(sung.count == 4 && Set(sung.compactMap { $0.firstMatch(of: /\\t\((\d+),/)?.1 }).count == 3)
        default: #expect(mode == .halftonePopFill && all.contains(#"\bord5.5\shad7"#) && all.contains(#"\3c&H000000&"#))
        }
    }

    @Test("Bouncing guide draws its shapes independently of Syllable Fill")
    func bouncingGuide() {
        let plain = KaraokeAnimation(hasGuide: true)
        check(plain, .kf, "bouncingGuide")
        let sung = Song.events(Song.karaoke(plain, .kf)).filter { $0.start >= 160 && $0.start < 188 }.map(\.text)
        #expect(sung.count(where: { $0.contains("\\p1}") }) == 2 && sung.allSatisfy { !$0.contains("\\clip(") })
    }
}

// MARK: - Shapes

@Suite("19h Karaoke backdrops")
struct KaraokeBackdropTests {
    @Test("Every shape in every way is below the text, readable, and gone with the line", arguments: BackdropPopVariant.allCases)
    func variants(_ variant: BackdropPopVariant) throws {
        #expect(BackdropPopVariant.allCases.count == 12 && KaraokeBackdropShape.allCases.count == 23)
        for shape in KaraokeBackdropShape.allCases {
            let animation = KaraokeAnimation(backdrop: BehindSyllableBackdrop(shape: shape, variant: variant)), events = Song.events(Song.karaoke(animation)), shapes = events.filter(\.isShape)
            for event in events { #expect(Song.problems(event, end: 400) == [], "\(shape) \(event)") }
            #expect(shapes.count == 7 * variant.eventsEach && shapes.allSatisfy { $0.layer == 0 }, "\(shape)")
            // The text is as before, one layer higher.
            let text = events.filter { !$0.isShape }
            #expect(text.map(\.text) == [#"{\k60}{\kf28}so{\kf28}ra {\kf28}ni {\kf28}sa{\kf28}ku {\kf28}ha{\kf28}na"#] && text[0].layer == 1)
            // Drawn from its corner, or a player would put it down beside the syllable.
            for event in shapes {
                let points = try #require(event.text.split(separator: "}").dropFirst().first?.split(separator: "{").first).split(separator: " ").compactMap { Int($0) }
                let (x, y) = (stride(from: 0, to: points.count, by: 2).map { points[$0] }, stride(from: 1, to: points.count, by: 2).map { points[$0] })
                #expect(x.min() == 0 && y.min() == 0 && x.max()! <= 28 && y.max()! <= 28)
            }
        }
        for backdrop in [
            BehindSyllableBackdrop(variant: variant, scale: 2, opacity: 1, speed: 3), BehindSyllableBackdrop(shape: .heart, variant: variant, scale: 0.5, opacity: 0.1, speed: 0.5),
        ] { check(KaraokeAnimation(backdrop: backdrop), .kf, "\(variant)") }
        let own = Song.script(Song.karaoke(KaraokeAnimation(backdrop: BehindSyllableBackdrop(shape: .star, variant: variant, primaryHex: "#112233", accentHex: "#445566"))))
        #expect(own.contains("&H332211&"))
    }

    @Test("A shape is centered on its syllable, and one that closes in comes before it")
    func places() throws {
        let events = Song.events(Song.karaoke(KaraokeAnimation(beats: [.pop: usual], backdrop: BehindSyllableBackdrop(variant: .preSyllableAnticipation)), .k))
        let shape = try #require(events.first { $0.isShape && $0.start > 160 }), text = try #require(events.first { $0.letters == "ra" })
        #expect(shape.numbers("pos") == text.numbers("pos") && shape.start == 188 - 15 && shape.end > 188)
        #expect(KaraokeLineAnimator.fromCorner("m -10 -1 l 10 -1 l 10 1 l -10 1") == "m 0 0 l 20 0 l 20 2 l 0 2" && KaraokeLineAnimator.fromCorner("") == "")
    }

    @Test("All five slots at once: backdrop, line, fill, beat and particles")
    func fiveSlots() {
        let animation = KaraokeAnimation(
            entrances: [.fade: usual], exits: [.blur: usual], beats: [.heartbeatDoublePulse: usual], fillEffect: .glossLightSweep, particles: .init(shape: .snowflake, path: .snowfallDrift),
            gradient: .init(.ice), popReturn: .init(.tiltPop), glowOutline: .init(.lingerPostSyllable), popOff: .init(), backdrop: .init(shape: .hexagon, variant: .popAndHold)
        )
        for fill in KaraokeTagStyle.allCases { check(animation, fill, "All") }
        let events = Song.events(Song.karaoke(animation))
        #expect(Set(events.map(\.layer)).isSuperset(of: [0, 1, 2]) && events.first?.isShape == true && events.last?.isShape == true && animation.complexity(fill: .kf) == .heavy)
    }
}

// MARK: - The limit

@Suite("19h Karaoke event budget")
struct KaraokeEventBudgetTests {
    /// All five slots with what makes the most events: bands, letters that fall, halos, rings and particles.
    private static func heavy(_ physics: PopOffPhysics, _ variant: BackdropPopVariant, _ path: KaraokeParticlePath) -> KaraokeAnimation {
        let strong = KaraokeEffectAmount(intensity: 2, speed: 0.5)
        return KaraokeAnimation(
            entrances: [.carouselArc3D: strong, .fade: strong], exits: [.freezeShatter: strong], beats: [.waveRipple: strong, .glitchSlice: strong, .motionEchoRibbon: strong],
            fillEffect: .calligraphyBrushReveal, particles: .init(path: path, density: 1), gradient: .init(.rainbow, target: .both, isUltra: true),
            popReturn: .init(.perCharacterWavePop, strong), glowOutline: .init(.neonPulseHollow, strong), popOff: .init(physics: physics, amount: strong), backdrop: .init(variant: variant)
        )
    }

    /// And every entrance, exit and beat that there is on top of that.
    private static func everything() -> KaraokeAnimation {
        let strong = KaraokeEffectAmount(intensity: 2, speed: 0.5)
        var animation = heavy(.gravityArcDrop, .hollowExpandingRipple, .sineRibbon)
        animation.entrances = Dictionary(uniqueKeysWithValues: KaraokeLineEffect.allCases.map { ($0, strong) })
        animation.exits = animation.entrances
        animation.beats = Dictionary(uniqueKeysWithValues: KaraokeBeatEffect.allCases.map { ($0, strong) })
        return animation
    }

    private static func check(_ count: Int, _ animation: KaraokeAnimation, _ style: KaraokeStyle, _ name: String) {
        let line = CueKaraoke(leadCs: 60, syllables: (0..<count).map { _ in .init(text: "tsuru", durationCs: 20) }, tagStyle: .kf, style: style.animated(animation))
        let end = 2_000 + count * 200, events = Song.events(line, end: end)
        #expect(events.count <= KaraokeAnimation.maxEventsPerLine && !events.isEmpty, "\(name): \(events.count)")
        for event in events { #expect(Song.problems(event, end: end / 10) == [], "\(name): \(event)") }
        // Its text always stays.
        #expect(events.filter { !$0.isShape }.map(\.letters).joined().count { $0 == "t" } >= count, "\(name)")
    }

    @Test("All slots together never make more than 5,000 events for a line, and its text stays", arguments: BackdropPopVariant.allCases.indices)
    func cap(_ number: Int) {
        #expect(KaraokeAnimation.maxEventsPerLine == 5_000 && KaraokeEventBudget.hardEventCeiling == 5_000 && KaraokeEventBudget.playbackWarningThreshold == 1_500)
        let physics = PopOffPhysics.allCases[number % 6], variant = BackdropPopVariant.allCases[number], path = KaraokeParticlePath.allCases[number % 11]
        // A glow is a second text below the first one.
        let style = number.isMultiple(of: 2) ? KaraokeStyle(fontSize: 24) : KaraokeStyle.presets[1]
        Self.check([3, 9, 18, 40][number % 4], Self.heavy(physics, variant, path), style, "\(physics) \(variant) \(path)")
    }

    @Test("Nor does a line with every effect at once, however long it is", arguments: [2, 40])
    func mostOfAll(_ count: Int) { Self.check(count, Self.everything(), KaraokeStyle(fontSize: 24), "\(count)") }

    @Test("Bands go from eight to four before a shape is lost, and a line with room keeps all of them")
    func ladder() {
        func line(_ count: Int, _ animation: KaraokeAnimation) -> [ScriptEvent] {
            Song.events(CueKaraoke(leadCs: 20, syllables: (0..<count).map { _ in .init(text: "la", durationCs: 20) }, style: KaraokeStyle(fontSize: 20).animated(animation)), end: 2_000 + 200 * count)
        }
        let animation = KaraokeAnimation(beats: [.pop: usual], particles: .init(path: .radialBurst, density: 0.5), gradient: .init(.gold))
        func bands(_ events: [ScriptEvent]) -> Int { events.filter { !$0.isShape && $0.start == 100 + 20 + 20 }.count { $0.text.contains("\\kf20") } }
        let few = line(7, animation), many = line(266, animation)
        #expect(bands(few) == 8 && few.count(where: \.isShape) == 7 * 6)
        #expect(bands(many) == 4 && many.count(where: \.isShape) == 266 * 6 && many.count <= KaraokeAnimation.maxEventsPerLine)
        // With more syllables than that, each still has some.
        let crowd = line(700, animation), last = crowd.filter(\.isShape).map(\.start).max() ?? 0
        #expect(crowd.count <= KaraokeAnimation.maxEventsPerLine && last > 100 + 680 * 20)
        #expect(KaraokeLineAnimator.Detail.ladder.map(\.bands) == [.max, 8, 4, 4, 4, 1, 1])
    }

    @Test("On the Karaoke page, lyrics, ruby and translation share the 5,000 events of a line", arguments: KaraokeLayoutMode.allCases)
    func page(_ layout: KaraokeLayoutMode) {
        for (count, animation) in [(5, Self.heavy(.windScatter, .equalizerBars, .radialBurst)), (14, Self.heavy(.gravityArcDrop, .hollowExpandingRipple, .sineRibbon))] {
            let syllables = (0..<count).map { KaraokeSyllable(text: "花", romaji: "hana", durationCs: 20, spaceBefore: $0.isMultiple(of: 2)) }
            let line = KaraokeLine(
                index: 0, startMs: 1_000, endMs: 2_000 + count * 200, text: String(repeating: "花", count: count), romaji: "", translation: "Flowers, and more flowers", syllables: syllables
            )
            var config = KaraokeRenderConfig()
            (config.layout, config.animation, config.glowColorHex, config.glowSize) = (layout, animation, "#FF00FF", 6)
            let events = KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
            #expect(events.count <= KaraokeAnimation.maxEventsPerLine && events.contains { !$0.isShape && !$0.letters.isEmpty }, "\(count): \(events.count)")
            for event in events { #expect(Song.problems(event, end: 200 + count * 20) == [], "\(event)") }
        }
    }

    @Test("More than 80 events for a usual line, bands with single letters that fall, or slices that jump are Heavy FX")
    func badge() {
        #expect(KaraokeComplexity(events: 81, hasShapes: false) == .heavy && KaraokeComplexity(events: 80, hasShapes: true) == .medium)
        #expect(KaraokeComplexity(events: 2, hasShapes: false) == .light && KaraokeComplexity(events: 2, hasShapes: true) == .medium && KaraokeComplexity(events: 9, hasShapes: false, hasManyClips: true) == .heavy)
        #expect(KaraokeAnimation(beats: [.glitchSlice: usual]).complexity(fill: .k) == .heavy)
        #expect(KaraokeAnimation(gradient: .init(.fire), popOff: .init()).complexity(fill: .kf) == .heavy)
        #expect(KaraokeAnimation(gradient: .init(.fire)).complexity(fill: .kf) == .medium && KaraokeAnimation(backdrop: .init(variant: .popAndHold)).complexity(fill: .kf) == .medium)
        #expect(Self.heavy(.gravityArcDrop, .hollowExpandingRipple, .sineRibbon).usualEventCount(fill: .kf) <= KaraokeAnimation.maxEventsPerLine)
    }
}

// MARK: - Storage and the gallery

@Suite("19h Karaoke presets and files")
struct KaraokeFiveSlotStorageTests {
    @Test("Animations of 19d-2 and 19g read and write byte for byte as before") func older() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        for old in [
            #"{"beats":{"pop":{"intensity":1,"speed":1}},"entrances":{"fade":{"intensity":1,"speed":1}}}"#,
            ##"{"beats":{"shakeJitter":{"intensity":1.25,"speed":1.5}},"exits":{"flip3D":{"intensity":1,"speed":2}},"fillEffect":"dualLayerGlow","particles":{"accentHex":"#FFFFFF","density":0.5,"path":"orbitingAura","primaryHex":"","scale":1,"shape":"star"}}"##,
        ] {
            let animation = try JSONDecoder().decode(KaraokeAnimation.self, from: Data(old.utf8))
            #expect(try String(decoding: encoder.encode(animation), as: UTF8.self) == old)
            #expect(animation.gradient == nil && animation.popReturn == nil && animation.glowOutline == nil && animation.popOff == nil && animation.backdrop == nil)
        }
        let line = Song.karaoke(KaraokeAnimation(entrances: [.fade: usual], particles: .init())).rawValue
        #expect(!["gradient", "popReturn", "glowOutline", "popOff", "backdrop"].contains { line.contains($0) })
    }

    @Test("The new slots come back from a line, a preset and a project file") func roundTrip() throws {
        for preset in KaraokeAnimationPreset.curated {
            let line = Song.karaoke(preset.animation, preset.fill ?? .kf), file = ZGMFXCueSheet(cues: [ZGMFXCue(index: 1, startMs: 0, endMs: 1_000, text: line.text, karaoke: line)])
            #expect(CueKaraoke(rawValue: line.rawValue) == line)
            #expect(try JSONDecoder().decode(ZGMFXCueSheet.self, from: JSONEncoder().encode(file)).cues[0].karaoke == line)
        }
    }

    @Test("What this version does not know, or cannot be, is left out, and the rest stays") func unknown() throws {
        func read(_ json: String) throws -> KaraokeAnimation { try JSONDecoder().decode(KaraokeAnimation.self, from: Data(json.utf8)) }
        let pop = KaraokeAnimation(beats: [.pop: usual])
        for odd in [
            ##""gradient":{"stops":["#FF0000"],"target":"fill","mode":"vertical"}"##, ##""gradient":{"stops":["#FF0000","#00FF00"],"target":"fill","mode":"spiral"}"##, #""gradient":7"#,
            #""popReturn":{"kind":"moonwalk"}"#, #""glowOutline":{"kind":"plasma"}"#, #""popOff":{"structure":"detachOnly","granularity":"atoms","physics":"windScatter"}"#,
            #""backdrop":{"shape":"teapot","variant":"popAndHold"}"#, #""backdrop":{"shape":"star","variant":"disco"}"#, #""fillEffect":"plaid""#, #""entrances":{"warp":{}}"#,
        ] { #expect(try read("{\"beats\":{\"pop\":{}},\(odd)}") == pop, "\(odd)") }
        let wild = try read(##"{"backdrop":{"shape":"star","variant":"popAndHold","scale":90,"opacity":-1,"speed":1000},"gradient":{"stops":["#FF0000","red","#00FF00","#1","#0000FF","#111111","#222222","#333333"],"target":"both","mode":"vertical"}}"##)
        #expect(wild.backdrop?.scale == 2 && wild.backdrop?.opacity == 0.1 && wild.backdrop?.speed == 3)
        #expect(wild.gradient?.stops == ["#FF0000", "#00FF00", "#0000FF", "#111111", "#222222"] && wild.gradient?.isUltra == false)
        check(wild, .kf, "Wild")
    }

    @Test("The gallery has every family and variant of 19h") func everything() {
        let all = KaraokeAnimationPreset.curated.map(\.animation), modes = Set(KaraokeAnimationPreset.curated.map { KaraokeFillMode(tag: $0.fill ?? .kf, effect: $0.animation.fillEffect) })
        #expect(KaraokePresetCategory.allCases.count == 53 && KaraokePresetCategory.allCases.map(\.title).contains("Pop-Off & Fall") && KaraokePresetCategory.allCases.map(\.title).contains("Gradients & Hollow Glow"))
        let ways = all.flatMap { Array($0.entrances.keys) + Array($0.exits.keys) + [$0.choreography?.entrance?.effect, $0.choreography?.exit?.effect].compactMap(\.self) }
        #expect(Set(ways) == Set(KaraokeLineEffect.allCases) && modes == Set(KaraokeFillMode.allCases))
        #expect(Set(all.flatMap { $0.beats.keys }).isSuperset(of: KaraokeSungEffectTests.newBeats))
        #expect(Set(all.compactMap(\.gradient?.mode)) == Set(GradientMode.allCases) && Set(all.compactMap(\.gradient?.target)) == Set(GradientTarget.allCases))
        #expect(Set(all.compactMap(\.gradient?.stops)).isSuperset(of: KaraokeGradientPalette.builtIn.map(\.stops)) && all.contains { $0.gradient?.isUltra == true })
        #expect(Set(all.compactMap(\.popReturn?.kind)) == Set(PopReturnVariant.allCases) && Set(all.compactMap(\.glowOutline?.kind)) == Set(GlowOutlineVariant.allCases))
        #expect(Set(all.compactMap(\.popOff?.structure)) == Set(PopOffStructure.allCases) && Set(all.compactMap(\.popOff?.physics)) == Set(PopOffPhysics.allCases))
        #expect(Set(all.compactMap(\.popOff?.granularity)) == Set(DetachGranularity.allCases) && Set(all.compactMap(\.backdrop?.variant)) == Set(BackdropPopVariant.allCases))
        #expect(Set(all.compactMap(\.particles?.path)) == Set(KaraokeParticlePath.allCases) && Set(all.compactMap(\.particles?.shape)).isSuperset(of: KaraokeParticleShape.allCases.suffix(6)))
    }

    @Test("A palette colors the backdrop with the shapes, and a gradient keeps its colors") func palette() {
        let palette = KaraokeColorPalette.builtIn[2], animation = palette.color(KaraokeAnimation(gradient: .init(.fire), backdrop: .init(primaryHex: "#111111", accentHex: "#222222")))
        #expect(animation.backdrop?.primaryHex == palette.particleHex && animation.backdrop?.accentHex == palette.accentHex && animation.gradient?.stops == KaraokeGradientPalette.fire.stops)
        #expect(KaraokeColorPalette(of: palette.color(KaraokeStyle()), particles: nil, backdrop: animation.backdrop).looks(like: palette))
    }
}
