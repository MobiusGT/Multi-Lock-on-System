import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// A song of three lines with two of them at the same time. Its words were made up for these tests (CC0 1.0).
private enum Duet {
    static func line(_ start: String, _ end: String, _ text: String, actor: String = "") -> String {
        #"Comment: 0,0:00:\#(start),0:00:\#(end),OP Romaji,\#(actor),0,0,0,karaoke,\#(text)"#
    }

    static let lines = [
        line("10.00", "13.00", #"{\k50}ku{\k50}mo {\k50}no {\k50}mi{\k100}chi"#, actor: "Aki"),
        line("12.00", "15.00", #"{\k100}ka{\k100}ze {\k100}yo"#, actor: "Ren"),
        line("16.00", "18.00", #"{\k100}u{\k100}ta"#, actor: "Aki & Ren"),
    ]
    static let template = KaraokeScriptEvent(isComment: true, startMs: 0, endMs: 0, style: "Other", effect: "template syl noblank", text: #"!retime("syl", 0, 0)!{\an5\pos($center,$middle)}"#)

    static func song(templates: Bool = false) throws -> ImportedKaraokeBlock {
        let own = templates ? [KaraokeFixture.templates[5].replacing("!glow!", with: "&HC8FF40&")] : []
        return try #require(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.script(events: own + lines)).blocks.first)
    }

    static func singer(_ name: String, _ hex: String, font: String = "Arial", animation: KaraokeAnimation = .none, templates: [KaraokeScriptEvent] = []) -> KaraokeVocalistStyleProfile {
        KaraokeVocalistStyleProfile(name: name, symbol: name == "Aki" ? .diamond : .heart, style: KaraokeStyle(name: name, fontName: font, primaryHex: hex, outlineHex: "#101010", animation: animation), fill: .kf, templates: templates)
    }

    static func cast(_ block: ImportedKaraokeBlock, _ change: (inout KaraokeVocalistCast) -> Void = { _ in }) -> KaraokeVocalistCast {
        var cast = KaraokeVocalistCast(profiles: [singer("Aki", "#56B4E9"), singer("Ren", "#E69F00", font: "Georgia", animation: KaraokeAnimation(beats: [.pop: KaraokeEffectAmount()]))])
        cast.assignByActor(block.lines)
        change(&cast)
        return cast
    }

    /// The rows of a line of the song, without the comments.
    static func rows(_ block: ImportedKaraokeBlock, _ line: Int) -> [KaraokeScriptEvent] {
        let own = block.lines[line], others = block.lines.indices.filter { $0 != line }
        return block.effects.filter { row in row.startMs < own.endMs && row.endMs > own.startMs && others.allSatisfy { row.endMs <= block.lines[$0].startMs || row.startMs >= block.lines[$0].endMs || row.actor != block.lines[$0].event.actor } }
    }
}

private func apply(_ block: ImportedKaraokeBlock) async throws -> ImportedKaraokeBlock { try await ImportedKaraokeBlockEngine.reapply(block).block }

private func style(_ name: String, in block: ImportedKaraokeBlock) -> KaraokeScriptStyle? { block.styles.lazy.compactMap { KaraokeScriptStyle(line: $0) }.first { $0.name == name } }

private func heights(_ rows: [KaraokeScriptEvent]) -> [Double] {
    rows.compactMap { $0.text.firstMatch(of: /\\(?:pos|move)\(([-\d.]+),([-\d.]+)/).flatMap { Double($0.output.2) } }
}

@Suite("Vocalists of a song") struct KaraokeVocalistStylingTests {
    // MARK: Who sings

    @Test("New slots have names, colors and signs of their own") func slots() {
        var profiles: [KaraokeVocalistStyleProfile] = []
        for role in [KaraokeVocalistRole.lead, .duet, .backing, .chorus, .lead, .backing] { profiles.append(.next(in: profiles, role: role)) }
        #expect(profiles.map(\.name) == ["Vocalist A", "Vocalist B", "Backing", "Chorus", "Vocalist C", "Backing 2"])
        #expect(Set(profiles.map(\.style.primaryHex)).count == 6 && Set(profiles.compactMap(\.symbol)).count == 6)
        // With the sign off, none of them is the same gray as its neighbor by more than the check allows.
        let entry = UUID(), named = KaraokeVocalistStyleProfile.next(in: profiles, name: "Mika", characterID: entry)
        #expect(named.name == "Mika" && named.characterID == entry && named.symbol == nil, "There are six signs")
    }

    @Test("Names in the script give out the lines") func actors() throws {
        let block = try Duet.song(), cast = Duet.cast(block), ids = cast.profiles.map(\.id)
        #expect(block.lines.map { cast.assignments[$0.id]?.singers } == [[ids[0]], [ids[1]], ids])
        var again = cast
        #expect(again.assignByActor(block.lines) == 0 && again == cast)
    }

    @Test("A line can change hands in its middle, and pauses and `#` go along") func relay() throws {
        let karaoke = CueKaraoke(sourceText: #"{\k10}{\k50}ku{\k50}mo {\k20} {\k50}明日|あ{\k50}#|し{\k100}た"#), line = UUID()
        var cast = Duet.cast(try Duet.song())
        let ids = cast.profiles.map(\.id)
        cast.assign([ids[0]], to: [line])
        #expect(cast.parts(of: line, karaoke) == [.init(syllables: 0..<7, singers: [ids[0]])])
        cast.assign([ids[1]], toSyllables: [4], of: line)
        #expect(cast.parts(of: line, karaoke) == [.init(syllables: 0..<4, singers: [ids[0]]), .init(syllables: 4..<6, singers: [ids[1]]), .init(syllables: 6..<7, singers: [ids[0]])])
        cast.assign([ids[0]], toSyllables: [4], of: line)
        #expect(cast.assignments[line]?.syllables.isEmpty == true, "The same singers as the line are nothing of their own")
        cast.assign(ids, toSyllables: [6], of: line)
        cast.remove(ids[1])
        #expect(cast.profiles.count == 1 && cast.parts(of: line, karaoke).map(\.singers) == [[ids[0]]])
        cast.assign([UUID()], to: [line])
        #expect(cast.assignments[line] == nil, "Someone who is not in the song sings nothing")
    }

    @Test("Together they are a gradient of all their colors, or the chorus") func unison() throws {
        var cast = Duet.cast(try Duet.song())
        let ids = cast.profiles.map(\.id), both = try #require(cast.look(of: ids))
        #expect(both.style.animation.gradient?.stops == ["#56B4E9", "#E69F00"] && both.style.animation.gradient?.mode == .horizontalLine && both.name == "Aki & Ren")
        #expect(both.style.fontName == "Arial" && both.templates.isEmpty && cast.look(of: [ids[1]])?.name == "Ren" && cast.look(of: []) == nil)
        cast.unison = .chorusStyle
        #expect(cast.look(of: ids)?.name == "Aki & Ren", "Without a chorus it is still the gradient")
        cast.profiles.append(.next(in: cast.profiles, role: .chorus))
        #expect(cast.look(of: ids)?.name == "Chorus")
        // Five colors are the most that a gradient has.
        let many = (1...7).map { Duet.singer("V\($0)", String(format: "#%02X0000", $0 * 30)) }
        #expect(KaraokeVocalistCast.together(many)?.style.animation.gradient?.stops.count == 5)
    }

    // MARK: Drawn

    @Test("Every vocalist has a style, a font and effects of their own in one song") func drawn() async throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block)
        #expect(block.needsReapply && block.canReapply && block.hasVocalists)
        block = try await apply(block)
        #expect(!block.needsReapply && Set(block.effects.map(\.style)) == ["OP Aki Top", "OP Ren Top", "OP Aki & Ren Top"])
        #expect(style("OP Ren Top", in: block)?.fields[1] == "Georgia" && style("OP Aki Top", in: block)?.fields[3] == "&H00E9B456")
        #expect(block.effects.filter { $0.style == "OP Aki Top" }.allSatisfy { !$0.text.contains(#"\t("#) } && block.effects.contains { $0.style == "OP Ren Top" && $0.text.contains(#"\t("#) })
        // Both of them in one gradient.
        let together = Set(block.effects.filter { $0.style == "OP Aki & Ren Top" }.flatMap { $0.text.matches(of: /\\1c(&H[0-9A-F]+&)/).map { String($0.output.1) } })
        #expect(together.count >= 3, "\(together)")
        // The rows of the song can be read again.
        for row in block.effects { #expect(Song.problems(ScriptEvent(Substring(row.line)), start: 1_000, end: 1_800) == []) }
        // It is as before without them.
        var bare = block
        bare.removeVocalists()
        #expect(try bare.cast == nil && bare.effects.isEmpty && bare.styles == Duet.song().styles)
    }

    @Test("Syllables of two vocalists sit next to each other in one line") func relayRow() async throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block) { cast in cast.assign([cast.profiles[1].id], toSyllables: [3, 4], of: block.lines[0].id) }
        block = try await apply(block)
        let rows = block.effects.filter { $0.actor == "Aki" }
        func places(_ name: String) -> [Double] { rows.filter { $0.style == name }.compactMap { $0.text.firstMatch(of: /\\pos\(([-\d.]+),/).flatMap { Double($0.output.1) } } }
        #expect(rows.filter { $0.style == "OP Aki Top" }.map(\.text).joined().contains("no") && rows.filter { $0.style == "OP Ren Top" }.map(\.text).joined().contains("chi"))
        #expect(try #require(places("OP Aki Top").max()) < (try #require(places("OP Ren Top").min())))
    }

    @Test("A template of a vocalist draws their lines, and the one of the song the lines of nobody") func templates() async throws {
        var block = try Duet.song(templates: true)
        let plain = try await apply(block)
        #expect(Set(plain.effects.map(\.style)) == ["OP Romaji"])
        block = plain
        block.cast = Duet.cast(block) { cast in
            cast.profiles[0].templates = [Duet.template]
            cast.assignments[block.lines[1].id] = nil
        }
        block = try await apply(block)
        let mine = block.effects.filter { $0.style == "OP Aki Top" }
        #expect(mine.count == 5 && mine.allSatisfy { $0.text.hasPrefix(#"{\an5\pos("#) }, "One row for each syllable")
        #expect(block.effects.filter { $0.style == "OP Romaji" }.map(\.text) == plain.effects.filter { $0.actor == "Ren" }.map(\.text))
        // The rows of before come back as they were.
        block.removeVocalists()
        #expect(block.effects == plain.effects && !block.needsReapply && block.styles == plain.styles)
    }

    @Test("A template of a vocalist runs in the sandbox") func sandbox() async throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block) { cast in
            cast.profiles[0].templates = [KaraokeScriptEvent(isComment: true, startMs: 0, endMs: 0, style: "x", effect: "template syl", text: "!_G.os.getenv('HOME')!")]
        }
        await #expect(throws: (any Error).self) { try await apply(block) }
    }

    @Test("Symbols stand in front of what each of them sings") func symbols() async throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block) { $0.showsSymbols = true }
        block = try await apply(block)
        func text(_ name: String) -> String { block.effects.filter { $0.style == name }.map(\.text).joined() }
        #expect(text("OP Aki Top").contains("♦") && text("OP Ren Top").contains("♥") && text("OP Aki & Ren Top").contains("♦") && text("OP Aki & Ren Top").contains("♥"))
        #expect(block.lines.allSatisfy { !$0.text.contains("♦") && !$0.text.contains("♥") }, "The lyrics stay as they are")
    }

    @Test("A line with everything keeps to 5,000 events") func budget() async throws {
        var block = try Duet.song()
        block.lines[0].event.text = (0..<40).map { #"{\k7}\#(["ka", "mi", "to "][$0 % 3])"# }.joined()
        let heavy = KaraokeAnimation(
            entrances: [.splitCharStagger: KaraokeEffectAmount()], beats: [.motionEchoRibbon: KaraokeEffectAmount()], particles: KaraokeParticleLayer(density: 1),
            gradient: KaraokeGradientConfig(.sunset, isUltra: true)
        )
        block.cast = Duet.cast(block) { cast in
            for index in cast.profiles.indices { cast.profiles[index].style.animation = heavy }
            for place in stride(from: 0, to: 40, by: 4) { cast.assign([cast.profiles[1].id], toSyllables: [place], of: block.lines[0].id) }
        }
        block.lines = [block.lines[0]]
        block = try await apply(block)
        #expect(!block.effects.isEmpty && block.effects.count <= KaraokeAnimation.maxEventsPerLine, "\(block.effects.count)")
    }

    // MARK: Lanes

    @Test("Lines that overlap never share a row", arguments: [1, 2, 3, 7]) func lanes(_ seed: Int) {
        let lines = (0..<24).map { number in KaraokeLaneStaging.Line(startMs: number * 700 * seed % 9_000, endMs: number * 700 * seed % 9_000 + 900 + number * 137 % 2_400, singer: number % 3) }
        let places = KaraokeLaneStaging.places(lines)
        for (one, first) in lines.enumerated() {
            for (other, second) in lines.enumerated().dropFirst(one + 1) where first.startMs < second.endMs && second.startMs < first.endMs {
                #expect(places[one].lane != places[other].lane && places[one].group == places[other].group)
            }
        }
        #expect(KaraokeLaneStaging.places([.init(startMs: 0, endMs: 10, singer: 4), .init(startMs: 10, endMs: 20, singer: 2)]).map(\.lane) == [0, 0], "Alone, a line is on the first row")
    }

    @Test("Overlapping vocalists get rows of their own, with lead-ins that never run into each other") func staging() async throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block)
        let flat = try await apply(block)
        #expect(Set(heights(flat.effects.filter { $0.actor != "Aki & Ren" })).count <= 2)
        block.cast?.hasLanes = true
        block = try await apply(block)
        let aki = block.effects.filter { $0.actor == "Aki" }, ren = block.effects.filter { $0.actor == "Ren" }, both = block.effects.filter { $0.actor == "Aki & Ren" }
        // Ren is on the second row, a whole line away.
        #expect(try #require(heights(ren).min()) - (try #require(heights(aki).max())) >= 40)
        #expect(aki.map(\.startMs).min() == 9_600 && ren.map(\.startMs).min() == 11_600 && ren.map(\.endMs).max() == 15_200)
        #expect(try #require(aki.map(\.endMs).max()) <= (try #require(both.map(\.startMs).min())), "One row, one line at a time")
        #expect(block.lines.map(\.startMs) == [10_000, 12_000, 16_000], "The times of the lyrics stay")
        // More room between the rows
        var wide = block
        wide.place(KaraokeBlockPlacement(laneSpacing: 30))
        #expect(wide.needsReapply && wide.hasRows)
        wide = try await apply(wide)
        #expect(abs(heights(wide.effects.filter { $0.actor == "Ren" })[0] - heights(ren)[0] - 30) < 0.01 && heights(wide.effects.filter { $0.actor == "Aki" }) == heights(aki))
    }

    // MARK: Place

    @Test("A song moves with everything in it, and comes back exactly") func placement() async throws {
        let block = try await apply(Duet.song(templates: true)), rows = block.effects
        var moved = block
        moved.place(KaraokeBlockPlacement(x: -12, y: 40))
        #expect(!moved.needsReapply && zip(heights(moved.effects), heights(rows)).allSatisfy { abs($0 - $1 - 40) < 0.001 })
        let again = try await apply(moved)
        #expect(again.effects.map(\.line) == moved.effects.map(\.line), "Made anew, it is at the same place")
        let before = try #require(block.lyricBox(10_000...13_000)), after = try #require(moved.lyricBox(10_000...13_000))
        #expect(abs(after.minY - before.minY - 40.0 / 720) < 1e-9 && abs(after.minX - before.minX + 12.0 / 1280) < 1e-9)
        moved.place(.none)
        #expect(moved == block && block.lyricBox(60_000...61_000) == nil)
    }

    @Test("Everything that names a place moves", arguments: [
        (#"{\an5\pos(100,50.5)\t(0,200,\clip(10,20,30,40))}a"#, #"{\an5\pos(110,45.5)\t(0,200,\clip(20,15,40,35))}a"#),
        (#"{\move(1,2,3,4,0,500)\org(640,360)}a"#, #"{\move(11,-3,13,-1,0,500)\org(650,355)}a"#),
        (#"{\pos(0,0)\clip(m 0 0 l 10 0 10 10)}a"#, #"{\pos(10,-5)\clip(m 10 -5 l 20 -5 20 5)}a"#),
        (#"{\pos(0,0)\iclip(2,m 0 0 l 20 0 20 20)}a"#, #"{\pos(10,-5)\iclip(2,m 20 -10 l 40 -10 40 10)}a"#),
        (#"{\pos(5,5)\fade(255,0,255,0,1,2,3)}a"#, #"{\pos(15,0)\fade(255,0,255,0,1,2,3)}a"#),
    ])
    func mover(_ text: String, _ expected: String) {
        let row = KaraokeScriptEvent(startMs: 0, endMs: 1_000, style: "Default", effect: "fx", text: text)
        #expect(KaraokeRowMover(dx: 10, dy: -5, styles: [], canvas: CGSize(width: 1280, height: 720)).moved([row])[0].text == expected)
    }

    @Test("A row without a place gets the one that its style gives it") func anchored() throws {
        let block = try Duet.song(), row = KaraokeScriptEvent(startMs: 0, endMs: 1_000, style: "OP Romaji", effect: "fx", text: #"{\k10}a"#)
        #expect(KaraokeRowMover(dx: 0, dy: 8, styles: block.styles, canvas: block.canvas).moved([row])[0].text == #"{\pos(640,38)}{\k10}a"#)
        #expect(KaraokeBlockPlacement(x: .nan, y: 1e9, laneSpacing: -900) == KaraokeBlockPlacement(x: 0, y: 8_192, laneSpacing: -40))
    }

    // MARK: Readability

    @Test("Brightness is what the WCAG says") func luminance() throws {
        #expect(KaraokeReadability.luminance("#FFFFFF") == 1 && KaraokeReadability.luminance("#000000") == 0 && KaraokeReadability.luminance("nothing") == nil)
        #expect(abs(KaraokeReadability.contrast(1, 0) - 21) < 1e-9 && abs((KaraokeReadability.luminance("#808080") ?? 0) - 0.2158605) < 1e-6)
        #expect(KaraokeReadability.gray("#FFFFFF") == "#FFFFFF" && KaraokeReadability.gray("#808080") == "#808080" && KaraokeReadability.gray("#00FF00") == "#DCDCDC")
        let picture = (0..<500).flatMap { _ -> [UInt8] in [255, 255, 255, 255, 0, 0, 0, 255] }
        #expect(abs((KaraokeReadability.averageLuminance(bgra: picture) ?? 0) - 0.5) < 0.01 && KaraokeReadability.averageLuminance(bgra: []) == nil)
    }

    @Test("Faint letters and twins in gray are found") func findings() throws {
        var cast = KaraokeVocalistCast(profiles: [
            KaraokeVocalistStyleProfile(name: "White", symbol: .diamond, style: KaraokeStyle(primaryHex: "#FFFFFF", secondaryHex: "#EEEEEE", outlineHex: "#FFFFFF")),
            KaraokeVocalistStyleProfile(name: "Black", symbol: .heart, style: KaraokeStyle(primaryHex: "#FFF6C0", secondaryHex: "#FFFFFF", outlineHex: "#000000")),
        ])
        let bright = KaraokeReadability.findings(for: cast, frame: 1)
        #expect(bright.map(\.kind) == [.faint, .alike("Black")] && bright[0].profile == cast.profiles[0].id && bright[0].message.contains("White"))
        #expect(KaraokeReadability.findings(for: cast, frame: 0).map(\.kind) == [.alike("Black")], "White letters stand out on black")
        #expect(KaraokeReadability.findings(for: cast).contains { $0.kind == .faint }, "Without a picture, the worst one counts")
        cast.showsSymbols = true
        #expect(KaraokeReadability.findings(for: cast, frame: 0).isEmpty)
        // What the app offers can be told apart from each other, and read on any picture.
        var slots: [KaraokeVocalistStyleProfile] = []
        for _ in 0..<6 { slots.append(.next(in: slots)) }
        #expect(!KaraokeReadability.findings(for: KaraokeVocalistCast(profiles: slots, showsSymbols: true)).contains { $0.kind == .faint })
    }

    // MARK: Kept

    @Test("Edited lyrics keep their singers") func edits() throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block) { cast in cast.assign([cast.profiles[1].id], toSyllables: [3, 4], of: block.lines[0].id) }
        let line = block.lines[0].id, ren = try #require(block.cast?.profiles[1].id)
        // `mi` becomes two syllables of half the time.
        block.lines[0].event.text = #"{\k50}ku{\k50}mo {\k50}no {\k25}mi{\k25}i{\k100}chi"#
        #expect(block.cast?.assignments[line]?.syllables == [3: [ren], 4: [ren], 5: [ren]])
    }

    @Test("Another episode gets the vocalists with their lines") func carryover() async throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block) { $0.hasLanes = true }
        block.place(KaraokeBlockPlacement(y: 16))
        block = try await apply(block)
        let copy = SeasonThemeTemplateEngine.carried(block, toStartMs: 70_000), old = try #require(block.cast), new = try #require(copy.cast)
        #expect(!copy.needsReapply && copy.hasVocalists && copy.placement == block.placement && new.profiles == old.profiles && new.hasLanes)
        #expect(zip(block.lines, copy.lines).allSatisfy { $0.id != $1.id && old.assignments[$0.id] == new.assignments[$1.id] } && new.assignments.count == 3)
        #expect(copy.effects.map(\.text) == block.effects.map(\.text) && copy.effects[0].startMs - block.effects[0].startMs == 60_000)
        // Made anew there, it is the same.
        let again = try await apply(copy)
        #expect(again.effects.map(\.text) == copy.effects.map(\.text))
    }

    @Test("It is stored with its song, and a song without vocalists is the file of before") func storage() async throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var block = try await apply(Duet.song(templates: true))
        let plain = String(decoding: try encoder.encode(block), as: UTF8.self)
        for key in ["cast", "placement", "castStyles", "guideIcon", "\"icon\""] { #expect(!plain.contains(key), "\(key)") }
        #expect(try JSONDecoder().decode(ImportedKaraokeBlock.self, from: Data(plain.utf8)) == block)
        block.cast = Duet.cast(block) { cast in
            cast.assign([cast.profiles[1].id], toSyllables: [3], of: block.lines[0].id)
            (cast.hasLanes, cast.showsSymbols, cast.unison, cast.leadInMs) = (true, true, .chorusStyle, 250)
        }
        block.place(KaraokeBlockPlacement(x: 4, y: 8, laneSpacing: 12))
        block = try await apply(block)
        let data = try encoder.encode(block), read = try JSONDecoder().decode(ImportedKaraokeBlock.self, from: data)
        #expect(try read == block && encoder.encode(read) == data)
        // Something newer or broken in it costs only itself.
        let odd = String(decoding: data, as: UTF8.self).replacing(#""unison":"chorusStyle""#, with: #""unison":"later""#).replacing(#""symbol":"heart""#, with: #""symbol":7"#)
        let tolerant = try JSONDecoder().decode(ImportedKaraokeBlock.self, from: Data(odd.utf8))
        #expect(tolerant.cast?.unison == .splitColors && tolerant.cast?.profiles.map(\.symbol) == [.diamond, nil] && tolerant.lines == block.lines)
        #expect(KaraokeVocalistCast(leadInMs: 9_999, leadOutMs: -5).leadInMs == 2_000 && KaraokeVocalistCast(leadOutMs: -5).leadOutMs == 0)
    }

    @Test("An export has the vocalists, and nothing else of the script changes") func export() async throws {
        let cues = [ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_000, text: "The soup, again?")], options = SubtitleExportOptions()
        var block = try Duet.song(), with = options
        // The script already has the size of the song.
        with.importedKaraoke = [block]
        let plain = ASSExporter.render(cues, options: with)
        block.cast = Duet.cast(block)
        block = try await apply(block)
        with.importedKaraoke = [block]
        let script = ASSExporter.render(cues, options: with)
        #expect(script.contains("Style: OP Ren Top,Georgia") && script.split(separator: "\n").count { $0.hasPrefix("Dialogue:") } == block.effects.count + 1)
        #expect(Set(plain.split(separator: "\n")).subtracting(script.split(separator: "\n")).filter { $0.hasPrefix("Style:") || $0.hasPrefix("Dialogue:") }.isEmpty)
        // Its styles can be taken apart into songs again.
        #expect(ImportedKaraokeBlockEngine.collapse(script).blocks.count == 1)
    }

    @Test("Without its vocalists a song is what it was, whether they were drawn or only chosen", arguments: [false, true]) func removal(_ isStale: Bool) async throws {
        var before = try await apply(Duet.song(templates: true))
        before.needsReapply = isStale
        var chosen = before
        chosen.cast = Duet.cast(chosen)
        let waiting = chosen
        chosen.removeVocalists()
        #expect(chosen.effects == before.effects && chosen.styles == before.styles && chosen.cast == nil)
        #expect(chosen.needsReapply == waiting.needsReapply, "Nobody knows what else it waits for")
        var drawn = try await apply(waiting)
        #expect(drawn.effects != before.effects && !drawn.needsReapply)
        drawn.removeVocalists()
        #expect(drawn.effects == before.effects && drawn.styles == before.styles && drawn.mutedLayers == before.mutedLayers && !drawn.needsReapply)
    }

    @Test("A line of the song is the start for the look of a vocalist, at the size of a style of the app") func look() throws {
        let block = try Duet.song(), style = try #require(block.styles.lazy.compactMap { KaraokeScriptStyle(line: $0) }.first { $0.name == "OP Romaji" }), look = block.look()
        #expect(look.fontName == style.text.fontName && look.primaryHex == style.primaryHex && look.outlineHex == style.outlineHex && look.animation.isEmpty)
        #expect(look.fontSize == (style.text.fontSize * 1_080 / Double(block.playResY)).rounded() && block.look(of: block.lines[1].id) == look && block.look(of: UUID()) == look)
        var bare = block
        bare.styles = []
        #expect(bare.look() == KaraokeStyle())
    }

    @Test("The script of a preset is for the styles of the song that takes it") func adoption() async throws {
        var block = try Duet.song()
        let once = KaraokeScriptEvent(isComment: true, startMs: 0, endMs: 0, style: "Other", effect: "code once", text: "size = 2"), all = KaraokeScriptEvent(isComment: true, startMs: 0, endMs: 0, style: "Other", effect: "template syl all", text: "{\\bord1}")
        block.adoptTemplates([once, Duet.template, all])
        #expect(block.templates.count == 3 && block.templates.contains(once) && block.templates.contains(all) && block.templates.contains { $0.style == "OP Romaji" && $0.text == Duet.template.text })
        #expect(try await !apply(block).effects.isEmpty)
        // Its own script comes back as it was.
        let own = block.templates
        block.adoptTemplates(own)
        #expect(block.templates == own)
        block.adoptTemplates([once])
        #expect(block.templates == [once])
    }

    @Test("The translation comes and goes with a line that a vocalist moves, when that is on") func paired() throws {
        var block = try Duet.song()
        block.cast = Duet.cast(block) { $0.hasLanes = false }
        let cue = ExportableSubtitleCue(index: 1, startMs: 10_000, endMs: 13_000, zone: .top, text: "On a road of clouds", song: SongTag(section: .op))
        func rows(_ sync: PairedTrackSyncMode) -> [Substring] {
            block.cast?.profiles[0].style.animation.choreography = KaraokeLineChoreography(entrance: LineTransitionSpec(.fade), leadInMs: 400, leadOutMs: 300, pairedSync: sync)
            var options = SubtitleExportOptions(videoWidth: 1_280, videoHeight: 720)
            options.importedKaraoke = [block]
            return ASSExporter.render([cue], options: options).split(separator: "\n").filter { $0.contains("On a road of clouds") }
        }
        #expect(rows(.off).count == 1 && rows(.off)[0].contains(",0:00:10.00,0:00:13.00,"))
        #expect(rows(.mirrorExact).first?.contains(",0:00:09.60,") == true && rows(.mirrorExact).last?.contains(",0:00:13.30,") == true, "\(rows(.mirrorExact))")
    }
}
