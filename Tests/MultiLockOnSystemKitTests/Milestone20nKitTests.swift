import CoreGraphics
import CryptoKit
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// 20n: the presets whose drawings were wrong and changed on purpose. All others keep the bytes that they had at 265d5e3.
enum PreQAFixes {
    static let presets = Set(
        ["Oni Mask Kabuki Strike", "Summer Watermelon Splash", "Boar Charge Rush", "Swirled Fruit Leap", "Starlight Express Crossing"]
            + (KaraokePresetCategory.transitionPack.presets + KaraokePresetCategory.stylizedTransitions.presets).map(\.name)
    )

    /// Those of the first presets of the library that nothing changed.
    static func others(_ count: Int) -> [KaraokeAnimationPreset] { KaraokeAnimationPreset.curated.prefix(count).filter { !presets.contains($0.name) } }
}

@Suite("20n Pre-QA fixes")
struct Milestone20nKitTests {
    typealias Transition = KaraokeWholeLineTransition

    private static func hash(_ parts: [String]) -> String {
        var hash = SHA256()
        for part in parts { hash.update(data: Data(part.utf8)) }
        return Data(hash.finalize()).base64EncodedString()
    }

    static func page(_ animation: KaraokeAnimation, _ layout: KaraokeLayoutMode = .classicFansub, words: [String] = ["そ", "ら", "に", "さ", "く", "は", "な"]) -> String {
        let line = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 1_000 + 300 * words.count, text: words.joined(), romaji: "", translation: "", syllables: words.map { KaraokeSyllable(text: $0, romaji: "la", durationCs: 30) }
        )
        var config = KaraokeRenderConfig()
        (config.layout, config.showRomaji, config.showTranslation, config.showRuby, config.animation) = (layout, false, false, false, animation)
        return KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config)
    }

    static func events(_ script: String) -> [ScriptEvent] { script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init) }

    static func line(_ animation: KaraokeAnimation, syllables count: Int, cs: Int = 25, lead: Int = 40, fill: KaraokeTagStyle = .kf) -> [ScriptEvent] {
        let karaoke = CueKaraoke(leadCs: lead, syllables: (0..<count).map { _ in .init(text: "la", durationCs: cs) }, tagStyle: fill, style: KaraokeStyle(fontSize: 24).animated(animation))
        return Song.events(karaoke, end: 1_400 + lead * 10 + count * cs * 10)
    }

    // MARK: Nothing else changes

    @Test("574 presets are byte for byte those of 265d5e3, in a row, in a column and in a file") func parity() async throws {
        let presets = PreQAFixes.others(619), encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        #expect(PreQAFixes.presets.count == 45 && presets.count == 574 && KaraokeAnimationPreset.curated.count == 619)
        #expect(Data(SHA256.hash(data: try encoder.encode(presets))).base64EncodedString() == "7MoPZOOI/y2NxOEEhBqNIbrI0XyqOE8zuj1a3gXt55o=")
        #expect(Self.hash(presets.map { Song.script(Song.karaoke($0.animation, $0.fill ?? .kf)) }) == "NvcOGjiu4qdcdT139vBQxRYJnnvSICeccQuS652uiAQ=")
        #expect(Self.hash(presets.map { Self.page($0.animation, .verticalRight) }) == "0zGTnjUOIAiXYOKTsm5g83ZEkT08IFMbWCjjIKt8KCQ=")
        #expect(KaraokePreviewSample.version == 25, "Cards on disk show what was wrong")
    }

    // MARK: C-01, C-02

    @Test("C-01, C-02: Two lines pair the same letters, whichever of them is asked", arguments: [("AA", "BA"), ("BA", "AA"), ("AAB", "BAA"), ("star light", "light star"), ("banana", "ananas"), ("so ra", "aa rr"), ("a", "bbbbba")])
    func pairs(_ one: String, _ other: String) {
        let there = KaraokeSharedLettersMatcher.sharedIndices(own: one, partner: other), back = KaraokeSharedLettersMatcher.sharedIndices(own: other, partner: one)
        #expect(!there.isEmpty && Set(there.map { [$0.ownIndex, $0.partnerIndex] }) == Set(back.map { [$0.partnerIndex, $0.ownIndex] }), "\(there) \(back)")
        #expect(Set(there.map(\.partnerIndex)).count == there.count && Set(there.map(\.ownIndex)).count == there.count)
        for pair in there { #expect(Array(one)[pair.ownIndex] == Array(other)[pair.partnerIndex]) }
    }

    @Test("C-02: AA to BA moves the second letter of both lines, and the first one of neither") func duplicates() {
        #expect(KaraokeSharedLettersMatcher.sharedIndices(own: "AA", partner: "BA").map { [$0.ownIndex, $0.partnerIndex] } == [[1, 1]])
        func units(_ text: String) -> [KaraokeLineAnimator.Unit] {
            text.enumerated().map { .init(pieces: 0..<1, box: CGRect(x: 100 + 40 * $0.offset, y: 0, width: 40, height: 50), share: 0, letter: $0.element) }
        }
        func deltas(_ own: String, _ partner: String, isArrival: Bool) -> [Int: Double] {
            KaraokeSharedLettersMatcher.alongDeltas(
                ownUnits: units(own), partnerText: partner, ownLength: 80, partnerLength: 80, frame: CGRect(x: 100, y: 0, width: 80, height: 50), isVertical: false, isArrival: isArrival
            )
        }
        #expect(deltas("AA", "BA", isArrival: false).keys.sorted() == [1] && deltas("BA", "AA", isArrival: true).keys.sorted() == [1])
        // Three letters that all go somewhere else, and come from there.
        let out = deltas("AAB", "BAA", isArrival: false), into = deltas("BAA", "AAB", isArrival: true)
        #expect(out.keys.sorted() == [0, 1, 2] && into.keys.sorted() == [0, 1, 2])
        #expect((out[0] ?? 0) > 0 && (into[2] ?? 0) < 0 && (out[2] ?? 0) < 0 && (into[0] ?? 0) > 0)
    }

    @Test("C-01: A passage pairs its letters once, so 600 letters are no work", .timeLimit(.minutes(1))) func longLines() {
        let transition = KaraokeLineTransitionConfig(handoff: .sharedLetters, windowMs: 600), animation = KaraokeAnimation(choreography: .init(entrance: nil, transition: transition))
        func cue(_ index: Int, _ start: Int, _ text: String) -> ExportableSubtitleCue {
            let karaoke = CueKaraoke(leadCs: 0, syllables: (0..<60).map { _ in .init(text: text, durationCs: 5) }, tagStyle: .kf, style: KaraokeStyle(fontSize: 12).animated(animation))
            return ExportableSubtitleCue(index: index, startMs: start, endMs: start + 3_000, text: karaoke.text, karaoke: karaoke)
        }
        let script = ASSExporter.render([cue(1, 1_000, "abcdeabcde"), cue(2, 4_200, "edcbaedcba")], options: SubtitleExportOptions(videoWidth: 1_920, videoHeight: 1_080))
        #expect(Self.events(script).count > 1_000)
    }

    // MARK: C-03

    @Test("C-03: The longer of two paired lines keeps its scene for the rest of its time") func tails() {
        let lamps = KaraokeLineScene(.cockpitIndicatorLamps), sky = KaraokeLineScene(.starlitNightSky)
        func plans(_ lines: [(Range<Int>, KaraokeLineScene?)]) -> [KaraokeScenePlan] { KaraokeScenePlan.plans(lines.map { .init(sungMs: $0.0, shownMs: $0.0, scene: $0.1) }) }
        for other in [lamps, sky] {
            #expect(plans([(0..<4_000, lamps), (0..<5_000, other)]) == [.init(after: .seam(ms: 0)), .init(before: .seam(ms: 4_000))])
            #expect(plans([(0..<5_000, other), (0..<4_000, lamps)]) == [.alone, .init(isDrawn: false)], "The longer one has the stage already")
        }
        #expect(plans([(0..<4_000, lamps), (0..<4_310, sky)]).map(\.isDrawn) == [true, false], "Shorter than a fade")
        // The next line meets the one that is still there.
        #expect(plans([(0..<4_000, lamps), (0..<5_000, sky), (4_800..<7_000, sky)]).map(\.after) == [.seam(ms: 0), .seam(ms: 100), .alone])

        func cue(_ index: Int, _ scene: KaraokeLineScene, _ count: Int) -> ExportableSubtitleCue {
            let karaoke = CueKaraoke(leadCs: 0, syllables: (0..<count).map { _ in .init(text: "la", durationCs: 50) }, tagStyle: .kf, style: KaraokeStyle().animated(KaraokeAnimation(scene: scene)))
            return ExportableSubtitleCue(index: index, startMs: 1_000, endMs: 1_000 + 500 * count, text: karaoke.text, karaoke: karaoke)
        }
        let events = Self.events(ASSExporter.render([cue(1, lamps, 8), cue(2, sky, 10)], options: SubtitleExportOptions(videoWidth: 1_920, videoHeight: 1_080))).filter(\.isShape)
        let early = events.filter { $0.start < 500 }, late = events.filter { $0.start >= 500 }
        #expect(!early.isEmpty && early.allSatisfy { $0.end <= 500 } && !late.isEmpty && late.contains { $0.start == 500 } && late.contains { $0.end == 600 }, "4 s of one scene and then 1 s of the other")
    }

    // MARK: D-01

    /// The layers of drawings that are neither behind nor in front of all letters. A page sorts its events by their start, so on those the
    /// order would change with the time. `Milestone20nRenderTests` looks at the pictures.
    static func between(_ script: String) -> Set<Int> {
        let events = events(script), middle = ((events.map(\.start).min() ?? 0) + (events.map(\.end).max() ?? 0)) / 2
        // Some cards of 20m write letters of their own on top, before the line is sung.
        let letters = events.filter { !$0.isShape && $0.start <= middle && $0.end > middle }.map(\.layer), low = letters.min() ?? 0, high = letters.max() ?? 0
        return Set(events.filter(\.isShape).map(\.layer)).filter { $0 > low && $0 <= high }
    }

    @Test("D-01: On a page, no drawing of a transition comes out between the letters", arguments: Transition.allCases.filter(\.isPack))
    func layers(_ kind: Transition) {
        for lead in [600, 0] {
            for layout in [KaraokeLayoutMode.classicFansub, .verticalRight] {
                let animation = KaraokeAnimation(choreography: .init(entrance: nil, leadInMs: lead, leadOutMs: lead, transition: .init(entry: kind, exit: kind, durationMs: 600)))
                let events = Self.events(Self.page(animation, layout)), letters = events.filter { !$0.isShape }.map(\.layer), shapes = events.filter(\.isShape).map(\.layer)
                #expect(!shapes.isEmpty && Self.between(Self.page(animation, layout)) == [], "\(kind) \(layout) \(lead)")
                if [33, 52].contains(kind.number) { #expect((shapes.min() ?? 0) > (letters.max() ?? 0), "\(kind) is in front of all letters") }
            }
        }
    }

    @Test("D-01: Three presets that showed it, and each one of both shelves", arguments: KaraokePresetCategory.transitionPack.presets + KaraokePresetCategory.stylizedTransitions.presets)
    func shelves(_ preset: KaraokeAnimationPreset) {
        for layout in [KaraokeLayoutMode.classicFansub, .verticalRight] { #expect(Self.between(Self.page(preset.animation, layout)) == [], "\(preset.name)") }
        #expect(["Last Broadcast", "Letters from the Coast", "One More Token"].allSatisfy(PreQAFixes.presets.contains))
        #expect(PlayerRules.problems(Song.script(Song.karaoke(preset.animation, preset.fill ?? .kf)), width: 1_920, height: 1_080) == [])
        #expect(!KaraokeEventBudget.isHeavy(preset.animation.usualEventCount(fill: preset.fill ?? .kf)))
    }

    // MARK: D-02

    @Test("D-02: No sung effect cuts a sweep in two", arguments: KaraokeSungFXKind.allCases) func sweeps(_ kind: KaraokeSungFXKind) {
        for cs in [12, 40, 90] {
            let texts = Self.line(KaraokeAnimation(sungFX: [.init(kind)]), syllables: 5, cs: cs).filter { !$0.isShape }
            let sweeps = texts.flatMap { text in text.text.matches(of: /\\kf(\d+)/).map { (Int($0.output.1) ?? 0, text) } }
            #expect(sweeps.count { $0.0 == cs } >= 5 && sweeps.allSatisfy { $0.0 == cs }, "\(kind) \(cs): \(sweeps.map(\.0))")
            #expect(sweeps.allSatisfy { $0.1.end - $0.1.start >= cs }, "\(kind): the event is there for all of its sweep")
        }
    }

    // MARK: D-03

    @Test("D-03: The knob of Rubber Arm Stretch and the ties of Rails into the Stars run the way of the rest", arguments: [KaraokeGuideTrackKind.rubberArmStretch, .railsIntoTheStars])
    func solid(_ track: KaraokeGuideTrackKind) {
        for layout in [KaraokeLayoutMode.classicFansub, .verticalRight] {
            let shapes = Self.events(Self.page(KaraokeAnimation(fillEffect: .bouncingBallGuide, guideMotion: .init(trackKind: track)), layout)).filter { $0.isShape && Sung.contours($0).count > 1 }
            #expect(!shapes.isEmpty)
            for shape in shapes { #expect(Set(Sung.contours(shape).map { Sung.area($0) > 0 }).count == 1, "\(track) \(layout)") }
        }
    }

    // MARK: D-04, D-10, D-11

    /// `e8` and what it stands for.
    static let codes: [(code: String, title: String)] = KaraokeSearchAliases.families.flatMap { family in
        family.triggers.filter { $0.contains(#/^[etrmhg]\d+$/#) }.map { ($0, family.concepts[0]) }
    }

    static let icons = KaraokeSearchIndex(KaraokeSearchCatalog.icons), effects = KaraokeSearchIndex(KaraokeSearchCatalog.effects)

    private static func wrong<Item: KaraokeSearchableItem>(_ items: [Item], _ prefixes: String) -> [String] {
        let index = KaraokeSearchIndex(items)
        return codes.filter { prefixes.contains($0.code.prefix(1)) }.compactMap { code, title in
            let first = KaraokeSearchEngine.search(query: code, in: index).first?.item.title ?? "nothing"
            return KaraokeSearchEngine.tokens(first).starts(with: KaraokeSearchEngine.tokens(title)) ? nil : "\(code) finds \(first), not \(title)"
        }
    }

    @Test("D-04, D-10: Every code finds its own effect first, in the browser and in the picker of its slot") func codes() {
        #expect(Self.codes.count >= 549 && ["e8", "m3", "m17", "r46", "g143", "g186", "e128", "t101", "h22"].allSatisfy { code in Self.codes.contains { $0.code == code } }, "\(Self.codes.count)")
        #expect(Self.wrong(KaraokeSearchCatalog.effects, "etrmh") == [])
        #expect(Self.wrong(KaraokeSearchCatalog.icons, "g") == [])
        for (prefix, own) in [("e", { if case .sung = $0 { true } else { false } }), ("t", { if case .transition = $0 { true } else { false } }), ("r", { if case .track = $0 { true } else { false } })] as [(String, (KaraokeSearchCatalog.Effect) -> Bool)] {
            #expect(Self.wrong(KaraokeSearchCatalog.effects.filter { own($0.value) }, prefix) == [], "\(prefix)")
        }
    }

    @Test("D-10: A code with a digit has no neighbors that are one letter away", arguments: ["g143", "e104", "g100", "t61"]) func neighbors(_ code: String) {
        let icons = KaraokeSearchEngine.search(query: code, in: Self.icons), effects = KaraokeSearchEngine.search(query: code, in: Self.effects)
        #expect((code.hasPrefix("g") ? icons.count : effects.count) <= 3, "\(icons.map(\.item.title)) \(effects.map(\.item.title))")
        #expect(!KaraokeSearchEngine.search(query: "slahs", in: Self.effects).isEmpty, "A word may still have a typo")
    }

    @Test("D-11: Search looks at one word or two, so no trigger has three") func triggers() {
        #expect(KaraokeSearchAliases.families.flatMap(\.triggers).filter { KaraokeSearchEngine.tokens($0).count > 2 } == [])
        func first(_ query: String) -> String? { KaraokeSearchEngine.search(query: query, in: Self.icons).first?.item.title }
        #expect(first("jack o lantern") == "Carved Pumpkin" && first("twin bell clock") == "Alarm Clock" && first("leaf hat yokai") == "Tanuki")
        let tracks = KaraokeSearchIndex(KaraokeSearchCatalog.effects.filter { if case .track = $0.value { true } else { false } })
        for (query, title) in [("ball of yarn", "Yarn"), ("hand drawn scribble", "Crayon Scribble"), ("x marks the spot", "Treasure Map Dashes"), ("motion blur wedge", "Smear Frame"), ("pink teal triangles", "Triangle Embers")] {
            let found = KaraokeSearchEngine.search(query: query, in: tracks).first?.item.title
            #expect(found == title, "\(query): \(found ?? "nothing")")
        }
    }

    // MARK: D-06

    @Test("D-06: A digit alone starts at its own corner, and the numbers of a Sung Effect keep their place in the row") func digits() {
        for digit in 0...9 {
            let points = Sung.contours(ScriptEvent("Dialogue: 0,0:00:00.00,0:00:01.00,A,,0,0,0,,{\\p1}\(KaraokeHandoffShape.centeredDigit(digit)){\\p0}")).flatMap(\.self)
            #expect(points.map(\.x).min() == 0 && points.map(\.y).min() == 0, "\(digit)")
        }
        #expect(KaraokeHandoffShape.vectorDigit(1).hasPrefix("m 82 12"), "`SungShape.number` puts digits side by side with it")
        for kind in Transition.allCases where [4, 18, 38].contains(kind.number) {
            let shapes = Self.events(Self.page(KaraokeAnimation(choreography: .init(entrance: nil, leadInMs: 600, leadOutMs: 600, transition: .init(entry: kind, exit: kind, durationMs: 600))))).filter(\.isShape)
            let digits = Set((0...9).map(KaraokeHandoffShape.centeredDigit)), raw = Set((0...9).map(KaraokeHandoffShape.vectorDigit))
            #expect(shapes.contains { digits.contains($0.letters) } && !shapes.contains { raw.contains($0.letters) }, "\(kind)")
        }
    }

    // MARK: D-07

    @Test("D-07: The second guide of Leapfrog stays while the first one lands", arguments: [(false, false), (true, false), (false, true), (true, true)]) func leapfrog(_ squashes: Bool, _ pushesDown: Bool) throws {
        let icon = try #require(KaraokeAnimationPreset.curated.first { $0.name == "Summer Watermelon Splash" }?.animation.guideIcon)
        let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: .init(squashes: squashes, pushesDown: pushesDown, movement: .leapfrog))
        let guides = Self.line(animation, syllables: 6, cs: 40).filter { $0.isShape && $0.layer == 2 }
        // Sung from 1.4 s to 3.8 s. The last flight ends at 3.4 s.
        for cs in stride(from: 141, to: 340, by: 3) { #expect(guides.count { $0.start <= cs && $0.end > cs } == 2 * icon.layers.count, "\(cs)") }
    }

    // MARK: Two presets

    @Test("The two presets with a ring on held syllables only are light enough for a usual line", arguments: ["Oni Mask Kabuki Strike", "Boar Charge Rush"]) func trims(_ name: String) throws {
        let preset = try #require(KaraokeAnimationPreset.curated.first { $0.name == name }), guide = try #require(preset.animation.guideMotion)
        #expect(preset.animation.usualEventCount(fill: .kf) < KaraokeEventBudget.playbackWarningThreshold && KaraokeEventBudget.playbackWarningThreshold == 1_500)
        #expect(guide.impact.kind == .shockwaveRing && guide.impact.trigger == .heldSyllables && guide.movement == .spinningClash && guide.pushesDown && guide.trackKind != .none)
    }

    // MARK: The open checks

    @Test("The drawings behind a handoff have the layer below both lines", arguments: KaraokeLineHandoffMode.allCases.filter(\.isExtended)) func handoffs(_ mode: KaraokeLineHandoffMode) {
        func line(_ index: Int, _ start: Int, _ words: [String]) -> KaraokeLine {
            KaraokeLine(index: index, startMs: start, endMs: start + 2_100, text: words.joined(), romaji: "", syllables: words.map { KaraokeSyllable(text: $0, romaji: "la", durationCs: 30) })
        }
        let lines = [line(0, 1_000, ["そ", "ら", "に", "ひ", "か", "り", "が"]), line(1, 3_300, ["ひ", "か", "り", "に", "そ", "ら", "が"])]
        for layout in [KaraokeLayoutMode.classicFansub, .verticalRight] {
            var config = KaraokeRenderConfig()
            (config.layout, config.showRomaji, config.showTranslation, config.showRuby) = (layout, false, false, false)
            config.animation = KaraokeAnimation(choreography: .init(entrance: nil, transition: KaraokeLineTransitionConfig(handoff: mode, windowMs: 600))).varied
            let events = Self.events(KaraokeEngine.script(KaraokeDocument(lines: lines), config: config)), texts = Set(events.filter { !$0.isShape }.map(\.layer)), shapes = Set(events.filter(\.isShape).map(\.layer))
            #expect(!shapes.isEmpty && shapes.isDisjoint(with: texts), "\(mode) \(layout): \(shapes) \(texts)")
            // 21i: loose bits are behind every text. This is about the solid ones.
            let lowest = texts.min() ?? 0, solid = config.animation.choreography?.canDrawParticles == true ? shapes.subtracting([KaraokeLayerOrder.particles]) : shapes
            #expect(((solid.min() ?? .max) < lowest) == mode.drawsBehind, "\(mode)")
        }
    }

    @Test("Catch keeps both of its guides within its half of a line, however long that is", arguments: [KaraokeGuideTrackKind.none, .redThread]) func catches(_ track: KaraokeGuideTrackKind) throws {
        let layers = (0..<10).compactMap { CompositeVectorIcon.Layer(drawing: "m \($0) 0 l 80 0 80 80 0 80", colorHex: "#60F0BA", opacity: 1) }, icon = try #require(CompositeVectorIcon(name: "Ten", layers: layers))
        #expect(icon.layers.count == 10)
        for count in [21, 24, 40, 60, 90] {
            for press in [false, true] {
                let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: .init(squashes: press, pushesDown: press, trackKind: track, movement: .catch))
                let events = Self.line(animation, syllables: count), drawings = Set(icon.inks(limit: 10).map(\.drawing)), guides = events.filter { $0.isShape && drawings.contains($0.letters) }
                #expect(events.count <= KaraokeEventBudget.hardEventCeiling && events.count(where: \.isShape) <= KaraokeEventBudget.hardEventCeiling / 2, "\(count): \(events.count)")
                // In the middle of a hop: the one that threw the light and the one that waits for it.
                for hop in [0, count / 2, count - 2] {
                    let cs = 140 + hop * 25 + 18, places = Set(guides.filter { $0.start <= cs && $0.end > cs }.flatMap { $0.numbers("pos") })
                    #expect(places.count == 2, "\(count) \(press) hop \(hop): \(places)")
                }
            }
        }
    }
}
