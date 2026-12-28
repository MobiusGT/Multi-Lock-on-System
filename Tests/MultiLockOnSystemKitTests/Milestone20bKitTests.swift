import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// S-144: the limits, the clocks and the anchors of karaoke.
@Suite("20b Karaoke limits and the warning about playback")
struct Milestone20bBudgetTests {
    private static let strong = KaraokeEffectAmount(intensity: 2, speed: 0.5)

    /// Bands, letters that jump, halos, rings and particles on every syllable.
    static let heavy = KaraokeAnimation(
        entrances: [.carouselArc3D: strong, .fade: strong], exits: [.freezeShatter: strong], beats: [.waveRipple: strong, .glitchSlice: strong, .motionEchoRibbon: strong],
        fillEffect: .calligraphyBrushReveal, particles: .init(path: .sineRibbon, density: 1), gradient: .init(.rainbow, target: .both, isUltra: true),
        popReturn: .init(.perCharacterWavePop, strong), glowOutline: .init(.neonPulseHollow, strong), popOff: .init(structure: .twoLayerLeaveBehind, physics: .gravityArcDrop, amount: strong), backdrop: .init(variant: .hollowExpandingRipple)
    )

    static func line(_ animation: KaraokeAnimation, syllables count: Int, fill: KaraokeTagStyle = .kf, style: KaraokeStyle = KaraokeStyle(fontSize: 24)) -> [ScriptEvent] {
        Song.events(CueKaraoke(leadCs: 20, syllables: (0..<count).map { _ in .init(text: "la", durationCs: 20) }, tagStyle: fill, style: style.animated(animation)), end: 2_000 + 200 * count)
    }

    static func page(_ animation: KaraokeAnimation, _ layout: KaraokeLayoutMode = .classicFansub, syllables count: Int = 38) -> [ScriptEvent] {
        let syllables = (0..<count).map { _ in KaraokeSyllable(text: "あ", romaji: "a", durationCs: 15) }
        let line = KaraokeLine(
            index: 0, startMs: 1_000, endMs: 1_000 + 150 * count, text: String(repeating: "あ", count: count), romaji: String(repeating: "a", count: count), translation: "", syllables: syllables
        )
        var config = KaraokeRenderConfig()
        (config.layout, config.animation) = (layout, animation)
        return KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
    }

    @Test("A-05: A line has room for 5,000 events, shapes have no lower limit of their own, and 1,500 only warn") func ceiling() {
        #expect(KaraokeEventBudget.hardEventCeiling == 5_000 && KaraokeEventBudget.playbackWarningThreshold == 1_500 && KaraokeAnimation.maxEventsPerLine == 5_000)
        #expect(!KaraokeEventBudget.isHeavy(1_500) && KaraokeEventBudget.isHeavy(1_501))
        let full = Self.line(Self.heavy, syllables: 60)
        #expect((1_501...5_000).contains(full.count), "\(full.count)")
        // 120 syllables had 400 shapes to share.
        let shapes = Self.line(KaraokeAnimation(particles: .init(path: .radialBurst, density: 1)), syllables: 120).filter(\.isShape)
        #expect(shapes.count == 120 * KaraokeParticleLayer.maxPerSyllable)
        #expect(Self.heavy.usualEventCount(fill: .kf) > KaraokeEventBudget.playbackWarningThreshold && KaraokeAnimation(beats: [.pop: .init()]).usualEventCount(fill: .kf) < 200)
    }

    @Test("No preset of the app is heavy enough for the warning on a usual line") func presets() {
        for preset in KaraokeAnimationPreset.builtIn { #expect(!KaraokeEventBudget.isHeavy(preset.animation.usualEventCount(fill: preset.fill ?? .kf)), "\(preset.name)") }
    }

    // MARK: The check before an export

    private static func issues(_ count: Int) -> [PreExportQCIssue] {
        let cue = PreExportQCCueInput(id: UUID(), index: 1, startMs: 1_000, endMs: 4_000, text: "ka", speakerLabel: "", karaoke: nil, song: SongTag(section: .op, isKaraoke: true))
        let rows = (0..<count).map { "Dialogue: 0,\(ASSExporter.formatTimestamp(1_000 + $0 % 2_900)),\(ASSExporter.formatTimestamp(1_100 + $0 % 2_900)),OP,,0,0,0,fx,ka" }
        let script = "[Script Info]\nPlayResX: 1920\nPlayResY: 1080\n[Events]\nFormat: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n" + rows.joined(separator: "\n")
        return PreExportQCEngine.analyze(PreExportQCInput(cues: [cue], assScript: script)).issues(in: .karaokeEventBudget)
    }

    @Test("A-05: More than 1,500 events are a warning that blocks nothing, and only more than 5,000 are an error", arguments: [(1_500, nil), (1_501, .warning), (5_000, .warning), (5_001, .error)] as [(Int, PreExportQCSeverity?)])
    func gate(_ count: Int, _ severity: PreExportQCSeverity?) {
        let issues = Self.issues(count)
        #expect(issues.map(\.severity) == [severity].compactMap(\.self))
        if severity == .warning { #expect(issues[0].title == "Heavy karaoke styling may affect playback in video players, especially at 4K" && issues[0].measuredValue == "\(count) / 1500") }
        if severity == .error { #expect(issues[0].measuredValue == "5001 / 5000") }
    }

    // MARK: Who gets what

    @Test("B-33: What an effect leaves goes to the others, and each one that wants a shape has one") func shares() {
        #expect(KaraokeEventBudget.shares([10, 10, 10], of: 12) == [4, 4, 4] && KaraokeEventBudget.shares([2, 10, 10], of: 12) == [2, 5, 5])
        #expect(KaraokeEventBudget.shares([1, 1], of: 12) == [1, 1] && KaraokeEventBudget.shares([5, 0, 5], of: 3) == [2, 0, 1] && KaraokeEventBudget.shares([], of: 5) == [])
        let fair = KaraokeEventBudget.fairly([Array(repeating: "a", count: 12), Array(repeating: "b", count: 12), ["c"]], limit: 12)
        #expect(fair.count == 12 && ["a", "b", "c"].allSatisfy(fair.contains) && fair.count { $0 == "b" } >= 5)
    }

    @Test("B-31, B-33: Food, thematic, signature and particle shapes on one syllable are all there, also on a long bilingual line within its events")
    func stacked() {
        func animation(_ parts: Set<String>) -> KaraokeAnimation {
            KaraokeAnimation(
                particles: parts.contains("particles") ? .init(shape: .star, path: .radialBurst, density: 1) : nil,
                signatures: parts.contains("signature") ? [.init(.cathedralMosaic), .init(.powerAura), .init(.prismaticWing)] : [],
                foodAnimalFX: parts.contains("food") ? [.init(.rainbowSprinklesFrostingPop, density: 2)] : [],
                thematicFX: parts.contains("thematic") ? [.init(.multiRingHanabiFireworkBurst, density: 2)] : []
            )
        }
        func drawings(_ events: [ScriptEvent]) -> Set<Substring> { Set(events.filter(\.isShape).compactMap { $0.text.split(separator: "}", maxSplits: 1).last }) }
        let names = ["particles", "signature", "food", "thematic"], all = Self.page(animation(Set(names)))
        #expect(all.count <= KaraokeEventBudget.hardEventCeiling && all.count(where: \.isShape) > 400, "\(all.count)")
        for name in names {
            let own = drawings(Self.page(animation([name])))
            #expect(!own.isEmpty && !own.isDisjoint(with: drawings(all)), "\(name)")
            // Up to the last syllable.
            #expect(all.contains { event in event.isShape && event.start >= 100 + 36 * 15 && own.contains(event.text.split(separator: "}", maxSplits: 1).last ?? "") }, "\(name) at the end")
        }
    }

    @Test("B-32: A guide keeps all layers of its icon on every syllable, beside a track, an impact and full slots", arguments: [KaraokeStyle(fontSize: 24), KaraokeStyle.presets[1]])
    func guide(_ style: KaraokeStyle) throws {
        let square = "m -100 -100 l 100 -100 100 100 -100 100", colors = (1...12).map { String(format: "#0000%02X", $0 * 16) }
        let icon = try #require(CompositeVectorIcon(name: "Twelve", layers: colors.compactMap { CompositeVectorIcon.Layer(drawing: square, colorHex: $0, opacity: 1) }))
        #expect(icon.layers.count == 12)
        var animation = Self.heavy
        (animation.fillEffect, animation.guideIcon) = (.bouncingBallGuide, icon)
        animation.guideMotion = KaraokeGuideMotion(trackKind: .neonLaserSightline, impact: KaraokeBounceImpact(.shockwaveRing))
        let count = 48, events = Self.line(animation, syllables: count, style: style), last = 100 + 20 + 20 * (count - 2)
        #expect(events.count <= 5_000)
        for color in colors {
            let tag = "\\1c\(ASSExporter.assColorCode(fromHex: color) ?? "?")"
            #expect(events.contains { $0.isShape && $0.text.contains(tag) && $0.end > last }, "\(color)")
        }
    }
}

@Suite("20b Karaoke files and songs")
struct Milestone20bStorageTests {
    @Test("A-01: Any offset and any time of a lyrics file keeps its lines on the clock", arguments: ["-9223372036854775808", "+9223372036854775807", "9223372036854775807", "-99999999999", "250"])
    func offsets(_ offset: String) throws {
        let text = "[offset:\(offset)]\n[00:01.00]<00:01.00>La <00:01.50>la <00:02.00>\n[00:03.00]Next\n[99999999:59.99]End\n[9223372036854775807:00.00]Never"
        let lines = KaraokeLRCInterchange.parse(text).lines
        #expect(!lines.isEmpty)
        for line in lines { #expect(line.startMs >= 0 && line.startMs < line.endMs && line.endMs <= SubtitleTime.limit + 10, "\(line.startMs) – \(line.endMs)") }
        if offset == "250" { #expect(lines[0].startMs == 750 && lines[0].karaoke?.syllables.first?.durationCs == 50) }
        // And out again.
        for format in KaraokeLRCInterchange.Format.allCases { #expect(!KaraokeLRCInterchange.export(lines, format: format).isEmpty) }
    }

    private func layout() -> ProjectStorageLayout { ProjectStorageLayout(baseURL: FileManager.default.temporaryDirectory.appending(path: "mls-20b-\(UUID().uuidString)", directoryHint: .isDirectory)) }

    @Test("A-02: A preset is made safe before it is written, so it is read as it was kept") func safePresets() throws {
        let layout = layout(), store = KaraokePresetStore(layout: layout)
        defer { try? FileManager.default.removeItem(at: layout.baseURL) }
        var wild = KaraokeAnimationPreset(name: "Wild", fill: .kf, animation: KaraokeAnimation(particles: .init(density: 90, scale: 40)))
        wild.animation.entrances = [.fade: KaraokeEffectAmount(intensity: 1_000, speed: 1_000)]
        var same = wild
        same.fill = .k
        try store.save([wild, same])
        let first = try #require(try store.load())
        #expect(first.map(\.name) == ["Wild", "Wild 2"] || Set(first.map(\.name)).count == 2, "\(first.map(\.name))")
        #expect(first[0].animation.particles?.density == 1 && first[0].animation.entrances[.fade]?.intensity == 2)
        // What was read is what is written.
        try store.save(first)
        #expect(try store.load() == first)
    }

    @Test("A-02: More than a file can be read with is not written, and what is there stays") func bounds() throws {
        let layout = layout(), store = KaraokeIconStore(layout: layout)
        defer { try? FileManager.default.removeItem(at: layout.baseURL) }
        try store.save([.catPaw])
        let many = (0...KaraokeIconStore.maxIcons).map { number in
            var icon = CompositeVectorIcon.catPaw
            icon.name = "Icon \(number)"
            return icon
        }
        #expect(throws: KaraokeIconStoreError.tooMany) { try store.save(many) }
        #expect(try store.load().count == 1)
        try store.save(Array(many.dropLast()))
        #expect(try store.load().count == KaraokeIconStore.maxIcons)

        let presets = (0...KaraokeGATXCodec.maxPresets).map { KaraokeAnimationPreset(name: "Preset \($0)", fill: .kf, animation: KaraokeAnimation(beats: [.pop: .init()])) }
        #expect(throws: KaraokeGATXError.tooManyPresets(KaraokeGATXCodec.maxPresets)) { _ = try KaraokeGATXCodec.encode(.init(name: "All", isPack: true, presets: presets)) }
        #expect(try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(.init(name: "All", isPack: true, presets: Array(presets.dropLast())))).presets.count == KaraokeGATXCodec.maxPresets)
    }

    @Test("A-03: The glow of a line without an animation is no softer than a player can draw", arguments: [5.0, 10, 40, 400]) func glow(_ size: Double) {
        let karaoke = Song.karaoke(.none, style: KaraokeStyle(glowHex: "#FF00FF", glowSize: size)), script = Song.script(karaoke, width: 3_840, height: 2_160)
        #expect(script.contains("\\blur") && PlayerRules.problems(script, width: 3_840, height: 2_160) == [])
        var config = KaraokeRenderConfig()
        (config.glowColorHex, config.glowSize) = ("#FF00FF", size)
        let line = KaraokeLine(index: 0, startMs: 1_000, endMs: 3_000, text: "花", romaji: "hana", translation: "", syllables: [KaraokeSyllable(text: "花", romaji: "hana", durationCs: 200)])
        let page = KaraokeEngine.script(KaraokeDocument(lines: [line]), config: config), blurs = page.matches(of: /\\blur([\d.]+)/).compactMap { Double($0.output.1) }
        #expect(!blurs.isEmpty && blurs.allSatisfy { $0 <= 10 } && (size != 5 || blurs.contains(5)))
    }

    // MARK: A-06

    private static func cue(_ start: Int = 5_000, id: UUID? = nil, lead: Int = 0, text: String = "kumo") -> ExportableSubtitleCue {
        let karaoke = CueKaraoke(leadCs: lead, syllables: [.init(text: "ku", durationCs: 40), .init(text: "mo", durationCs: 60)])
        return .init(index: 1, startMs: start - lead * 10, endMs: 7_000, text: text, karaoke: karaoke, cueID: id)
    }

    private static func block(_ cues: [ExportableSubtitleCue]) async throws -> ImportedKaraokeBlock {
        let block = try #require(ImportedKaraokeBlock(cues: cues, preset: .sparkleTrail, primaryHex: "#5EC8FF", accentHex: "#FFD75E", section: .op, options: .init(videoWidth: 1_280, videoHeight: 720)))
        return try await ImportedKaraokeBlockEngine.reapply(block).block
    }

    @Test("A-06: A lead-in never parts a line from its song: not in the export, not its lock, and not when the song is made again") func leadIns() async throws {
        let id = UUID(), song = try await Self.block([Self.cue(id: id)]), early = Self.cue(id: id, lead: 35)
        #expect(song.lines.map(\.sourceCueID) == [id] && early.startMs == 4_650)
        #expect(ImportedKaraokeExport.uncovered([early], by: [song]).isEmpty, "The line is not in the export a second time")
        #expect(song.shows(text: "kumo", startMs: 4_650, endMs: 7_000, cueID: id) && song.consists(of: [early]))
        #expect(song.locks(from: [.init(text: "kumo", startMs: 4_650, endMs: 7_000, locks: .text, pauseBeforeMs: 350, cueID: id)]).count == 1)
        // A song of before knows no line. Then the moment of its first syllable counts.
        var older = song
        older.lines[0].sourceCueID = nil
        #expect(older.consists(of: [Self.cue(id: id, lead: 35)]) && older.shows(text: "kumo", startMs: 4_650, endMs: 7_000, pauseBeforeMs: 350))
        #expect(!older.shows(text: "kumo", startMs: 4_650, endMs: 7_000), "Another line that starts there and has no lead-in")
        #expect(!song.consists(of: [Self.cue(id: id, text: "neko")]) && !song.consists(of: [Self.cue(3_000, id: UUID())]))
    }

    @Test("A-06: Songs of before are read as they were, and a line keeps its cue in the file") func storage() async throws {
        let id = UUID(), song = try await Self.block([Self.cue(id: id)]), encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(song)
        #expect(try JSONDecoder().decode(ImportedKaraokeBlock.self, from: data).lines[0].sourceCueID == id)
        var older = song
        older.lines[0].sourceCueID = nil
        let old = try encoder.encode(older)
        #expect(!String(decoding: old, as: UTF8.self).contains("sourceCueID"), "Nothing new in it")
        #expect(try JSONDecoder().decode(ImportedKaraokeBlock.self, from: old) == older)
    }
}

@Suite("20b Karaoke timing, anchors and columns")
struct Milestone20bEffectTests {
    // MARK: B-16

    @Test("B-16: The sweep of a syllable is never cut, at any length of it", arguments: [KaraokeThematicFXKind.pianoKeyPress, .acousticStringPluckVibration, .eightBitCoinCollectBounce], [8, 15, 28, 90])
    func sweeps(_ kind: KaraokeThematicFXKind, _ length: Int) {
        let animation = KaraokeAnimation(thematicFX: [.init(kind)])
        func texts(_ fill: KaraokeTagStyle) -> [ScriptEvent] {
            Song.events(CueKaraoke(leadCs: 20, syllables: (0..<6).map { _ in .init(text: "la", durationCs: length) }, tagStyle: fill, style: KaraokeStyle().animated(animation)), end: 1_000 + 200 + 60 * length + 1_000)
                .filter { !$0.isShape }
        }
        for number in 0..<6 {
            // Every event that sweeps this syllable is there until it was sung.
            let start = 120 + number * length, sweeps = texts(.kf).filter { $0.start <= start && $0.end > start && $0.text.contains("\\kf\(length)") && $0.start > start - 5 }
            #expect(!sweeps.isEmpty && sweeps.allSatisfy { $0.end >= start + length }, "\(number): \(sweeps.map { [$0.start, $0.end] })")
        }
        // The letters still move, and with a fill that comes at once they are back earlier.
        #expect(texts(.kf).contains { $0.text.contains("\\move(") } && texts(.kf).map(\.text) != texts(.k).map(\.text))
    }

    // MARK: A-11

    @Test("A-11: A space beside a kanji that another font draws does not change its height", arguments: ["Arial", "Georgia", "Hiragino Sans"], ["私", "の", "漢字"])
    func heights(_ font: String, _ text: String) {
        let config = RenderedWidthMeasureConfig(fontName: font, fontSize: 90), sizes = RenderedWidthMeasureEngine.measureSyllables([text, text + " ", " " + text], config: config)
        #expect(Set(sizes.map(\.ascent)).count == 1 && Set(sizes.map(\.descent)).count == 1 && Set(sizes.map(\.glyphWidth)).count == 1 && sizes[1].postspaceWidth > 0)
        let reaches = KaraokeOpticalHitbox.reaches(sizes, config: config)
        #expect(Set(reaches).count == 1 && reaches[0] ?? 0 > 20)
        #expect(RenderedWidthMeasureEngine.measureSyllables([" "], config: config)[0].ascent > 0, "A syllable that is only a space has the height of its font")
    }

    // MARK: A-13

    private static func corner(_ drawing: some StringProtocol) -> [Int] {
        let numbers = drawing.split(separator: " ").compactMap { Int($0) }
        return [0, 1].map { side in stride(from: side, to: numbers.count, by: 2).map { numbers[$0] }.min() ?? -1 }
    }

    @Test("A-13: Strings, veins and drops start at their corner, and so does each drawing that is not placed by its middle") func anchors() {
        for drawing in [CreativeShape.string] + CreativeShape.veins + ElementalShape.drops { #expect(Self.corner(drawing) == [0, 0], "\(drawing)") }
        let signatures = KaraokeSignatureFXKind.allCases.filter(\.hasIconicArt).map { KaraokeAnimation(signatures: [.init($0)]) }
        let stages = KaraokeWholeLineTransition.allCases.map { KaraokeAnimation(choreography: .init(leadInMs: 600, leadOutMs: 600, transition: .init(entry: $0, exit: $0, durationMs: 600))) }
        for animation in signatures + stages {
            for events in [Song.events(Song.karaoke(animation)), Milestone20bBudgetTests.page(animation, .verticalRight, syllables: 8)] {
                for event in events where event.isShape && !event.text.contains("\\an5") {
                    #expect(event.text.split(separator: "}", maxSplits: 1).last.map { Self.corner($0.prefix { $0 != "{" }) } == [0, 0], "\(event.text)")
                }
            }
        }
    }

    // MARK: A-14

    @Test("A-14: A gradient of one color, or with a speed that is no number, stands still", arguments: [0, -4, .nan, .infinity, -.infinity, 3] as [Double]) func flows(_ seconds: Double) {
        for stops in [["#FF0000"], ["#FF0000", "#00FF00"]] {
            let events = Song.events(Song.karaoke(KaraokeAnimation(gradient: KaraokeGradientConfig(stops: stops, flowSeconds: seconds))))
            #expect(!events.isEmpty && events.count <= 5_000 && events.allSatisfy { Song.problems($0, end: 400) == [] }, "\(stops.count) \(seconds)")
        }
    }

    // MARK: B-30

    @Test("B-30: Time Stop has no change without time, wherever the longest syllable is", arguments: 0..<4) func timeStop(_ longest: Int) {
        for lead in [0, 40] {
            let syllables = (0..<4).map { CueKaraoke.Syllable(text: "la", durationCs: $0 == longest ? 90 : 20) }
            let karaoke = CueKaraoke(leadCs: lead, syllables: syllables, tagStyle: .kf, style: KaraokeStyle().animated(KaraokeAnimation(signatures: [.init(.timeStopGears)])))
            let gears = Song.events(karaoke, end: 1_000 + lead * 10 + 1_500).filter { $0.isShape && $0.text.contains(IconicShape.gear) }
            #expect(gears.count == 3)
            for gear in gears {
                #expect(!gear.text.contains("\\t(0,0,") && gear.text.contains("\\frz120") != gear.text.contains("\\frz-120"), "\(gear.text)")
                #expect(gear.text.matches(of: /\\t\((\d+),(\d+),/).allSatisfy { Int($0.output.1)! < Int($0.output.2)! })
            }
        }
    }

    // MARK: B-29

    @Test("B-29: A quarter turn takes a line to its column and back, with every lean of a shape") func quarterTurn() {
        let turn = KaraokeQuarterTurn(middle: CGPoint(x: 100, y: 50))
        #expect(turn.column(CGPoint(x: 130, y: 50)) == CGPoint(x: 100, y: 80), "Along the line is down the column")
        #expect(turn.column(CGPoint(x: 100, y: 30)) == CGPoint(x: 120, y: 50), "Above the line is right of the column")
        for point in [CGPoint(x: 3, y: 9), CGPoint(x: -40, y: 700)] { #expect(turn.line(turn.column(point)) == point) }
        #expect(turn.line(CGRect(x: 90, y: 0, width: 20, height: 100)) == CGRect(x: 50, y: 40, width: 100, height: 20))
        #expect(KaraokeQuarterTurn.first("") == "\\frz-90" && KaraokeQuarterTurn.first("\\frz20\\bord1\\t(0,50,\\frz-12)") == "\\frz-70\\bord1\\t(0,50,\\frz-102)")
        #expect(KaraokeQuarterTurn.first("\\fry180\\frx12") == "\\frz-90\\frx-180\\fry12" && KaraokeQuarterTurn.tags("\\frx0\\fry0\\fscx50") == "\\fry0\\frx0\\fscx50")
        #expect(KaraokeQuarterTurn.first("\\t(0,50,\\frz-15)") == "\\frz-90\\t(0,50,\\frz-105)")
    }

    /// The Japanese of a page in columns, without the Romaji that stays a line.
    private static func columns(_ animation: KaraokeAnimation, _ layout: KaraokeLayoutMode = .verticalRight, syllables count: Int = 14) -> [ScriptEvent] {
        Milestone20bBudgetTests.page(animation, layout, syllables: count).filter { $0.style == "Karaoke-Japanese" }
    }

    /// How far the middles of shapes are spread, across the screen and down it.
    private static func spread(_ events: [ScriptEvent]) -> (x: Double, y: Double) {
        let points = events.filter(\.isShape).flatMap { event in event.numbers("pos") + event.numbers("move").flatMap { [Array($0[0..<2]), Array($0[2..<4])] } }
        func side(_ place: Int) -> Double { (points.map { $0[place] }.max() ?? 0) - (points.map { $0[place] }.min() ?? 0) }
        return (side(0), side(1))
    }

    @Test("B-29: Scenes of a line go down a column, and stay as they were for a line", arguments: [
        KaraokeWholeLineTransition.angelicWings, .saberCrossCut, .cycloneFunnel, .mirrorShatter, .mangaPanel, .sumiBrush, .scrollUnroll, .vhsTracking, .battleShutter,
    ])
    func stages(_ kind: KaraokeWholeLineTransition) {
        let animation = KaraokeAnimation(choreography: .init(leadInMs: 600, leadOutMs: 600, transition: .init(entry: kind, exit: kind, durationMs: 600)))
        let line = Self.spread(Song.events(Song.karaoke(animation))), column = Self.spread(Self.columns(animation))
        #expect(line.x > line.y && column.y > column.x, "\(kind): \(line) \(column)")
        for layout in [KaraokeLayoutMode.verticalLeft, .verticalRight] {
            #expect(Milestone20bBudgetTests.page(animation, layout, syllables: 14).allSatisfy { PlayerRules.problems($0) == [] })
        }
    }

    @Test("B-29: Auras, wings and thematic sparks stand beside a column as they stand above a line") func beats() throws {
        for animation in [KaraokeAnimation(signatures: [.init(.powerAura, [100, 100])]), KaraokeAnimation(signatures: [.init(.domainHorizon)]), KaraokeAnimation(signatures: [.init(.spiritChain)])] {
            let line = Self.spread(Song.events(Song.karaoke(animation))), column = Self.spread(Self.columns(animation))
            #expect(line.x > line.y && column.y > column.x, "\(line) \(column)")
        }
        // The pillar of light stands on its syllable, and its sparks go away from the column.
        let pillar = Self.columns(KaraokeAnimation(thematicFX: [.init(.goldenLevelUpLightPillar)]), syllables: 4).filter(\.isShape)
        #expect(pillar.contains { $0.text.contains("\\frz-90") } && !Song.script(Song.karaoke(KaraokeAnimation(thematicFX: [.init(.goldenLevelUpLightPillar)]))).contains("\\frz-90"))
        for kind in [KaraokeThematicFXKind.rpgCriticalHitComboPop, .multiRingHanabiFireworkBurst] {
            let events = Self.columns(KaraokeAnimation(thematicFX: [.init(kind)]), syllables: 4).filter(\.isShape), moves = events.flatMap { $0.numbers("move") }
            #expect(!moves.isEmpty && moves.map { $0[2] - $0[0] }.reduce(0, +) > 0, "\(kind)")
        }
    }

    // MARK: B-34

    @Test("B-34: Titles that belong to somebody are gone, and everything that is saved by its raw value is read as before") func names() throws {
        for title in ["Twin Plasma Wings of Light", "Orbital Funnel Pyramid Shield", "Magenta Mega-Particle", "Beam Rifle", "Positron Cannon", "Silver Instinct"] { #expect(OwnedWords.found(in: title) != [], "\(title)") }
        for title in ["Twin Radiant Plume Wings", "Orbital Prism Barrier Array", "Magenta Hyper-Beam", "Tactical Pulse Emitter", "Emerald Charge Cannon", "Silver Surge"] { #expect(OwnedWords.found(in: title) == [], "\(title)") }
        for preset in KaraokeAnimationPreset.builtIn { #expect(OwnedWords.found(in: preset.name) == [], "\(preset.name)") }
        #expect(KaraokeSignatureFXKind.plasmaWings.rawValue == "plasmaWings" && KaraokeSignatureFXKind.orbitalPyramidShield.rawValue == "orbitalPyramidShield")
        #expect(KaraokeSignatureOption.silverInstinct.rawValue == "silverInstinct" && KaraokeBeamPalette.positronCannon.rawValue == "positronCannon")
        #expect(KaraokeBeamPalette.magentaParticle.rawValue == "magentaParticle" && KaraokeBeamEmitter.cannon.rawValue == "cannon")
        for (old, new) in KaraokeAnimationPreset.renamed { #expect(KaraokeAnimationPreset.builtIn.contains { $0.name == new } && !KaraokeAnimationPreset.builtIn.contains { $0.name == old }) }
    }
}
