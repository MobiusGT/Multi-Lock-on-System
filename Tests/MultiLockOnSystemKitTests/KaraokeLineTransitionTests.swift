import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// 19n: two lines that push each other away, whole lines that come and go, and two texts that are sung together.
@Suite("19n Handoffs, transitions and pairs")
struct KaraokeLineTransitionTests {
    /// Two lines of the same length, the second one `gap` after the first one. Both are sung from their start to their end.
    private static func pair(_ choreography: KaraokeLineChoreography, gap: Int = 200, fill: KaraokeTagStyle = .k, _ second: KaraokeLineChoreography? = nil) -> (first: [ScriptEvent], second: [ScriptEvent], script: String) {
        func cue(_ index: Int, _ start: Int, _ text: String, _ choreography: KaraokeLineChoreography) -> ExportableSubtitleCue {
            let karaoke = CueKaraoke(leadCs: 0, syllables: (0..<4).map { _ in .init(text: text, durationCs: 50) }, tagStyle: fill, style: KaraokeStyle().animated(.init(choreography: choreography)))
            return ExportableSubtitleCue(index: index, startMs: start, endMs: start + 2_000, text: karaoke.text, karaoke: karaoke)
        }
        let script = ASSExporter.render([cue(1, 1_000, "ka", choreography), cue(2, 3_000 + gap, "no", second ?? choreography)], options: SubtitleExportOptions(videoWidth: 1_920, videoHeight: 1_080))
        let events = script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        func own(_ letter: Character) -> [ScriptEvent] { events.filter { !$0.isShape && $0.letters.contains(letter) } }
        return (own("k"), own("n"), script)
    }

    /// Where the text of an event is at a time in hundredths of a second.
    private static func place(_ event: ScriptEvent, at time: Double) -> CGPoint? {
        if let point = event.numbers("pos").first { return CGPoint(x: point[0], y: point[1]) }
        guard let move = event.numbers("move").first else { return nil }
        let start = Double(event.start) + (move.count == 6 ? move[4] / 10 : 0), end = move.count == 6 ? Double(event.start) + move[5] / 10 : Double(event.end)
        let share = end > start ? min(1, max(0, (time - start) / (end - start))) : 1
        return CGPoint(x: move[0] + (move[2] - move[0]) * share, y: move[1] + (move[3] - move[1]) * share)
    }

    private static func place(_ events: [ScriptEvent], at time: Double) -> CGPoint? {
        events.first { Double($0.start) <= time && Double($0.end) > time }.flatMap { place($0, at: time) }
    }

    private static func knock(_ direction: KaraokeKnockOffDirection, _ physics: KaraokeKnockOffPhysics) -> KaraokeLineChoreography {
        .init(transition: .init(handoff: .knockOff, direction: direction, physics: physics))
    }

    // MARK: Knock-offs

    @Test("A line is knocked away in 8 directions and 5 ways, and never before it is touched", arguments: KaraokeKnockOffDirection.allCases, KaraokeKnockOffPhysics.allCases)
    func knockOff(_ direction: KaraokeKnockOffDirection, _ physics: KaraokeKnockOffPhysics) throws {
        for gap in [0, 200, 400] {
            let (first, second, script) = Self.pair(Self.knock(direction, physics), gap: gap), way = direction.vector, name = "\(direction) \(physics) \(gap)"
            #expect(PlayerRules.problems(script, width: 1_920, height: 1_080) == [] && (first + second).allSatisfy { Song.problems($0, start: 0, end: 900) == [] }, "\(name)")
            #expect(script == Self.pair(Self.knock(direction, physics), gap: gap).script)
            let home = try #require(Self.place(first, at: 200)), sung = Double(300 + gap / 10)
            // Both are at the same place while they are sung.
            #expect(Self.place(second, at: sung + 100) == home, "\(name)")
            // The next line comes from the other side, and touches the first one after it was sung.
            let handoff = KaraokeLineHandoff(config: .init(handoff: .knockOff), gapMs: gap), contact = 300 + Double(gap - handoff.leadInMs + handoff.contactMs) / 10
            #expect(contact >= 300 && second.map(\.start).min() == 300 + (gap - handoff.leadInMs) / 10 && first.map(\.end).max() == 300 + handoff.leadOutMs / 10, "\(name)")
            let comes = try #require(second.first.flatMap { Self.place($0, at: Double($0.start)) })
            #expect((comes.x - home.x) * way.dx + (comes.y - home.y) * way.dy < -40, "\(name): \(comes)")
            #expect(Self.place(first, at: contact - 1) == home, "\(name)")
            if gap > 0 {
                // They move apart from then on, and are never on top of each other.
                let end = Double(first.map(\.end).max() ?? 0) - 1
                let gone = try #require(first.last { Double($0.end) > end }), turned = gone.text.contains("\\frz")
                let away = try #require(Self.place(first, at: end))
                #expect(turned || (away.x - home.x) * way.dx + (away.y - home.y) * way.dy > 25, "\(name): \(away)")
                #expect(turned == (physics != .billiardBump && physics != .slidingPush), "\(name)")
            }
        }
    }

    @Test("A push keeps both lines edge to edge") func push() throws {
        let (first, second, _) = Self.pair(Self.knock(.left, .slidingPush), gap: 400), handoff = KaraokeLineHandoff(config: .init(handoff: .knockOff), gapMs: 400)
        let contact = 300 + handoff.contactMs / 10, end = 300 + handoff.lengthMs / 10, home = try #require(Self.place(first, at: 200)).x
        let gaps = try stride(from: contact, to: end, by: 4).map { try #require(Self.place(second, at: Double($0))).x - (try #require(Self.place(first, at: Double($0))).x) }
        #expect(gaps.allSatisfy { abs($0 - gaps[0]) < 12 } && gaps[0] > 150 && home == Self.place(second, at: 500)?.x, "\(gaps)")
    }

    @Test("Without a line that is close, a line does what it would do alone") func alone() {
        let transition = KaraokeLineTransitionConfig(entry: .crossWipeCurtain, exit: .pageFlipRevolving, handoff: .knockOff, physics: .tumbleKnockAway, windowMs: 300)
        // Too far apart, too close in time, without a partner, and with one on another row.
        for (choreography, gap, other) in [
            (KaraokeLineChoreography(transition: transition), 400, KaraokeLineChoreography(transition: transition)), (.init(transition: transition), -200, .init(transition: transition)),
            (.init(transition: transition), 200, .init()), (.init(staging: .dualRowStaging, transition: transition), 200, .init(staging: .dualRowStaging, transition: transition)),
        ] {
            let events = Self.pair(choreography, gap: gap, other).first
            #expect(!events.contains { $0.text.contains("\\frz") } && events.contains { $0.text.contains("\\frx90") }, "\(gap)")
        }
        #expect(Self.pair(.init(transition: transition), gap: 200).first.contains { $0.text.contains("\\frz") })
        // The part of a pair that stands still keeps its gap.
        let near = Self.pair(.init(leadInMs: 800, leadOutMs: 800), gap: 200)
        #expect((near.first.map(\.end).max() ?? 0) <= (near.second.map(\.start).min() ?? 0))
    }

    // MARK: Slashes

    @Test("A slashed line drifts apart in 2, 3 or 4 bands with plain rectangles", arguments: 2...4, [KaraokeKnockOffDirection.left, .right])
    func slash(_ bands: Int, _ direction: KaraokeKnockOffDirection) throws {
        let (first, second, script) = Self.pair(.init(transition: .init(handoff: .slashIntoPieces, direction: direction, bands: bands)), gap: 300)
        #expect(PlayerRules.problems(script, width: 1_920, height: 1_080) == [] && !script.contains("clip(m"))
        let pieces = first.filter { $0.start >= 300 && !$0.numbers("clip").isEmpty }, moves = pieces.compactMap { $0.numbers("move").first }
        #expect(pieces.count == bands && moves.count >= bands - 1 && Set(pieces.map(\.start)).count == 1, "\(pieces.map(\.text))")
        // From the top to the bottom, without a hole between them.
        let rows = pieces.compactMap { $0.numbers("clip").first }.sorted { $0[1] < $1[1] }
        #expect(zip(rows, rows.dropFirst()).allSatisfy { abs($0[3] - $1[1]) <= 1 })
        // The first one goes one way, and the last one the other way.
        let ways = pieces.map { event in event.numbers("move").first.map { $0[2] - $0[0] } ?? 0 }
        #expect(ways.first.map { ($0 > 0) == (direction == .right) } == true && (ways.first ?? 0) * (ways.last ?? 0) < 0, "\(ways)")
        // A blade of light, and the next line behind it.
        let blades = script.split(separator: "\n").filter { $0.contains("m 0 3 l 100 0 l 200 3 l 100 6") }
        #expect(blades.count == 2 && blades.allSatisfy { $0.contains("\\frz\(direction == .right ? "14" : "-14")") })
        #expect(second.contains { $0.text.contains(#/\\t\([^()]*\\clip\(/#) })
    }

    // MARK: Whole lines

    @Test("Each of the 127 transitions brings a line in and takes it out", arguments: KaraokeWholeLineTransition.allCases, [KaraokeTagStyle.k, .kf, .ko])
    func whole(_ kind: KaraokeWholeLineTransition, _ fill: KaraokeTagStyle) {
        for animation in [KaraokeAnimation(), KaraokeAnimation(beats: [.pop: .init()]), KaraokeAnimation(gradient: .init(.sunset, isMotionSynced: true))] {
            var animation = animation
            func events(_ transition: KaraokeLineTransitionConfig) -> [ScriptEvent] {
                animation.choreography = .init(leadInMs: 500, leadOutMs: 500, transition: transition)
                let karaoke = Song.karaoke(animation, fill), window = Song.window(animation), events = Song.events(karaoke)
                #expect(PlayerRules.problems(Song.script(karaoke), width: 1_920, height: 1_080) == [], "\(kind)")
                #expect(events.allSatisfy { Song.problems($0, start: window.lowerBound, end: window.upperBound) == [] }, "\(kind): \(events.flatMap { Song.problems($0, start: window.lowerBound, end: window.upperBound) })")
                #expect(events.map(\.start).min() == 50 && events.map(\.end).max() == 450 && events.count <= KaraokeAnimation.maxEventsPerLine)
                return events
            }
            let both = events(.init(entry: kind, exit: kind)), enters = events(.init(entry: kind)), leaves = events(.init(exit: kind)), usual = events(.init())
            #expect(Set([both, enters, leaves, usual].map { $0.map(\.text).joined() }).count == 4, "\(kind)")
        }
    }

    @Test("What belongs to a transition is there") func parts() {
        func events(_ transition: KaraokeLineTransitionConfig, _ animation: KaraokeAnimation = .init()) -> [ScriptEvent] {
            var animation = animation
            animation.choreography = .init(leadInMs: 500, leadOutMs: 500, transition: transition)
            return Song.events(Song.karaoke(animation, .k))
        }
        // Two bars that part and close.
        let bars = events(.init(entry: .cinematicLetterbox, exit: .cinematicLetterbox)).filter(\.isShape)
        #expect(bars.count == 4 && bars.prefix(2).flatMap { $0.numbers("move") }.map { $0[3] - $0[1] }.reduce(0, +) == 0)
        // The seam goes from the left to the right both times.
        let seams = events(.init(entry: .crossWipeCurtain, exit: .crossWipeCurtain)).filter(\.isShape).flatMap { $0.numbers("move") }
        #expect(seams.count == 2 && seams.allSatisfy { $0[2] > $0[0] + 200 })
        #expect(events(.init(exit: .magneticVacuum)).count(where: \.isShape) == 1 && events(.init(entry: .magneticVacuum)).count(where: \.isShape) == 0)
        // Every letter comes on its own way.
        let letters = events(.init(entry: .shatterReassembly)).filter { $0.start < 150 && $0.letters.count == 1 }
        #expect(Set(letters.compactMap { $0.numbers("move").first.map { "\($0[0]) \($0[1])" } }).count >= 10)
        // Parts of a line turn around the same point.
        let page = events(.init(entry: .pageFlipRevolving, exit: .pageFlipRevolving), .init(beats: [.pop: .init()]))
        #expect(Set(page.flatMap { $0.numbers("org") }).count == 1 && page.contains { $0.text.contains("\\frx-90") || $0.text.contains("\\frx90") })
        // A line that slams down bounces.
        #expect(events(.init(entry: .gravitySlamBounce)).filter { $0.start < 110 }.count >= 3)
    }

    @Test("Everything comes back from a file, in its range") func storage() throws {
        let choreography = KaraokeLineChoreography(transition: .init(entry: .shatterReassembly, handoff: .slashIntoPieces, direction: .topRight, physics: .dominoTopple, bands: 4, windowMs: 700, durationMs: 800), pairedFX: .init(opposingColorInversion: false, counterPanDeltaPx: 33))
        #expect(try JSONDecoder().decode(KaraokeLineChoreography.self, from: JSONEncoder().encode(choreography)) == choreography)
        let odd = try JSONDecoder().decode(KaraokeLineTransitionConfig.self, from: Data(#"{"entryTransition":"portal","handoffMode":"knockOff","slashBandCount":99,"durationMs":-4}"#.utf8))
        #expect(odd == .init(handoff: .knockOff, bands: 4, durationMs: 150) && KaraokeLineTransitionConfig(bands: 0).slashBandCount == 2)
        #expect(KaraokePairedTrackFXConfig(counterPanDeltaPx: .infinity).counterPanDeltaPx == 0 && KaraokePairedTrackFXConfig(counterPanDeltaPx: 500).counterPanDeltaPx == 60)
        #expect(try JSONDecoder().decode(KaraokePairedTrackFXConfig.self, from: Data("{}".utf8)).isEmpty)
        // A choreography of before has neither.
        let old = try JSONDecoder().decode(KaraokeLineChoreography.self, from: Data(#"{"leadInMs":300}"#.utf8))
        #expect(old.transition == nil && old.pairedFX == nil && old.leadInMs == 300)
    }

    // MARK: Pairs

    private static let config = KaraokePairedTrackFXConfig(opposingColorInversion: true, counterPanDeltaPx: 20)

    @Test("On the Karaoke page, Romaji and Japanese have each other's colors and go to different sides") func page() throws {
        let line = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 3_000, text: "かわく", romaji: "kawaku", syllables: [("ka", "か"), ("wa", "わ"), ("ku", "く")].map { KaraokeSyllable(text: $0.1, romaji: $0.0, durationCs: 60) }
        )
        func texts(_ paired: KaraokePairedTrackFXConfig?, japanese: Bool = true) -> (romaji: [ScriptEvent], japanese: [ScriptEvent]) {
            var config = KaraokeRenderConfig()
            (config.showJapanese, config.showTranslation, config.tagStyle, config.animation) = (japanese, false, .k, KaraokeAnimation(choreography: .init(entrance: nil, pairedFX: paired)))
            let events = KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
            return (events.filter { $0.letters.contains(/[a-z]/) }, events.filter { !$0.letters.contains(/[a-z]/) })
        }
        func ways(_ texts: [ScriptEvent]) -> [Double] { texts.flatMap { $0.numbers("move") }.map { $0[2] - $0[0] } }
        let both = texts(Self.config), plain = texts(nil)
        // 20 pixels of a 720p video to each side.
        #expect(ways(both.romaji).reduce(0, +) > 50 && ways(both.japanese).reduce(0, +) < -50 && ways(plain.romaji) == [] && ways(plain.japanese) == [])
        #expect(ways(both.romaji).reduce(0, +) == -ways(both.japanese).reduce(0, +))
        #expect(both.japanese.allSatisfy { $0.text.contains("\\1c&HFFFFFF&\\2c&HFFC85E&") } && both.romaji.allSatisfy { !$0.text.contains("\\2c") })
        // Alone, a text does what it always did.
        #expect(texts(Self.config, japanese: false).romaji == texts(nil, japanese: false).romaji && both.romaji != plain.romaji)
    }

    @Test("Two lines that are sung together are a pair, and a third one is with the first") func places() {
        let choreography = KaraokeLineChoreography(pairedFX: Self.config)
        func span(_ start: Int, _ isSung: Bool = true, zone: Int = 0) -> KaraokeLinePlace.Span { .init(startMs: start, endMs: start + 2_000, isSung: isSung, zone: zone, choreography: choreography) }
        let places = KaraokeLinePlace.places(of: [span(0), span(0, zone: 1), span(0, zone: 2), span(5_000), span(0, false)])
        #expect(places.map { $0.pair?.isSecond } == [false, true, false, nil, nil])
        #expect(KaraokeLineAnimator.fitting([[1, 2, 3], [4, 5, 6], [7]], limit: 6) == [1, 2, 4, 5, 7] && KaraokeLineAnimator.fitting([[1, 2], [3], [4], [5]], limit: 2) == [1, 4])
    }

    @Test("In an export, two tracks at the same time go against each other, and one alone stands still") func cues() {
        func cue(_ index: Int, _ start: Int, _ text: String, _ name: String, top: Bool) -> ExportableSubtitleCue {
            var style = KaraokeStyle(name: name).animated(.init(choreography: .init(pairedFX: Self.config)))
            style.fontSize = 60
            var cue = ExportableSubtitleCue(index: index, startMs: start, endMs: start + 2_000, text: "", karaoke: CueKaraoke(leadCs: 0, syllables: (0..<4).map { _ in .init(text: text, durationCs: 50) }, tagStyle: .k, style: style))
            cue.text = cue.karaoke?.text ?? ""
            cue.zone = top ? .top : .bottom
            return cue
        }
        let events = ASSExporter.render([cue(1, 1_000, "ka", "Romaji", top: true), cue(2, 1_000, "か", "Japanese", top: false), cue(3, 6_000, "mo", "Romaji", top: true)], options: SubtitleExportOptions(videoWidth: 1_920, videoHeight: 1_080))
            .split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
        func way(_ letter: Character) -> Double { events.filter { $0.letters.contains(letter) }.flatMap { $0.numbers("move") }.reduce(0) { $0 + $1[2] - $1[0] } }
        #expect(way("k") > 50 && way("か") < -50 && way("m") == 0)
        #expect(events.filter { $0.letters.contains("か") }.allSatisfy { $0.text.contains("\\2c") } && !events.filter { $0.letters.contains("m") }.contains { $0.text.contains("\\2c") })
    }

    @Test("In a song, the readings above the kanji drift with them and stay as far apart as they were") func readings() async throws {
        let lines = [
            #"Comment: 0,0:00:10.00,0:00:13.00,OP Romaji,,0,0,0,karaoke,{\k100}asu {\k50}no {\k50}so{\k100}ra"#,
            #"Comment: 0,0:00:10.00,0:00:13.00,OP Kanji,,0,0,0,karaoke,{\k50}明日|<あ{\k50}#|し{\k50}#|た{\k50}の{\k50}空|そ{\k50}#|ら"#,
        ]
        let source = try #require(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.script(events: lines)).blocks.first)
        func drawn(_ paired: KaraokePairedTrackFXConfig?) async throws -> [ScriptEvent] {
            var block = source
            block.choreography = KaraokeLineChoreography(entrance: LineTransitionSpec(.fade), leadInMs: 0, leadOutMs: 0, pairedFX: paired)
            return try await ImportedKaraokeBlockEngine.reapply(block).block.effects.map { effect in
                func time(_ ms: Int) -> String { String(format: "0:00:%02d.%02d", ms / 1_000, ms % 1_000 / 10) }
                return ScriptEvent(Substring("Dialogue: \(effect.layer),\(time(effect.startMs)),\(time(effect.endMs)),\(effect.style),,0,0,0,fx,\(effect.text)"))
            }
        }
        #expect(source.hasPairedTracks)
        let plain = try await drawn(nil), paired = try await drawn(Self.config)
        func point(_ events: [ScriptEvent], _ style: String, _ letters: String, _ time: Double) throws -> CGPoint {
            try #require(Self.place(events.filter { $0.style == style && !$0.isShape && $0.letters.contains(letters) }, at: time), "\(style) \(letters)")
        }
        for time in [1_002.0, 1_100, 1_150, 1_298] {
            // How far each text is from where it stands without a partner.
            func shift(_ style: String, _ letters: String) throws -> CGPoint {
                let (new, old) = (try point(paired, style, letters, time), try point(plain, style, letters, time))
                return CGPoint(x: new.x - old.x, y: new.y - old.y)
            }
            let kanji = try shift("OP Kanji", "空"), readings = try ["あ", "し", "た", "そ", "ら"].map { try shift("OP Kanji-furigana", $0) }, romaji = try point(paired, "OP Romaji", "no", time).x - point(paired, "OP Romaji", "no", 1_150).x
            #expect(readings.allSatisfy { abs($0.x - kanji.x) <= 0.2 && abs($0.y) <= 0.1 } && abs(kanji.y) <= 0.1, "\(time): \(kanji) \(readings)")
            #expect(abs(kanji.x + romaji) <= 0.2 && (abs(time - 1_150) < 1 || abs(kanji.x) > 5), "\(time): \(kanji) \(romaji)")
        }
        #expect(paired.filter { $0.style == "OP Kanji-furigana" }.allSatisfy { !$0.text.contains("\\clip(m") })
    }
}
