import CoreGraphics
import Foundation
@testable import MultiLockOnSystemKit
import Testing

// MARK: - 19i Split and merge

@Suite("19i Karaoke lines in two, and in one")
struct KaraokeSplitMergeTests {
    private static let line = CueKaraoke(
        leadCs: 37, syllables: [
            .init(text: "so", durationCs: 21), .init(text: "ra ", durationCs: 13, tagStyle: .ko), .init(text: "", durationCs: 9), .init(text: "ni ", durationCs: 47), .init(text: "sa", durationCs: 5),
            .init(text: "ku", durationCs: 101, tagStyle: .k),
        ], tagStyle: .kf
    )

    @Test("Every syllable keeps its time, its tag and its moment", arguments: 1...5)
    func split(_ index: Int) throws {
        let line = Self.line, parts = try #require(line.split(beforeSyllable: index))
        #expect(parts.first.syllables.map(\.durationCs) + parts.second.syllables.map(\.durationCs) == line.syllables.map(\.durationCs))
        #expect(parts.first.syllables.map(\.tagStyle) + parts.second.syllables.map(\.tagStyle) == line.syllables.map(\.tagStyle))
        #expect(parts.first.leadCs == 37 && parts.second.leadCs == 0 && parts.offsetMs == line.boundaries[index] * 10)
        // Nobody starts or ends a line with a space.
        #expect(parts.first.text == parts.first.text.trimmingCharacters(in: .whitespaces) && parts.second.text == parts.second.text.trimmingCharacters(in: .whitespaces))
        #expect((parts.first.text + parts.second.text).filter { $0 != " " } == "soranisaku")
        // And back again
        let whole = try #require(parts.first.merged(with: parts.second, offsetMs: parts.offsetMs, separator: ""))
        #expect(whole.boundaries == line.boundaries && whole.syllables.map(\.tagStyle) == line.syllables.map(\.tagStyle) && whole.text.filter { $0 != " " } == "soranisaku")
    }

    @Test("There is nothing to split at an end, or beside a part without letters") func ends() {
        #expect(Self.line.split(beforeSyllable: 0) == nil && Self.line.split(beforeSyllable: 6) == nil && Self.line.split(beforeSyllable: -3) == nil && Self.line.split(beforeSyllable: 99) == nil)
        let quiet = CueKaraoke(syllables: [.init(text: "", durationCs: 20), .init(text: "la", durationCs: 20)])
        #expect(quiet.split(beforeSyllable: 1) == nil)
    }

    @Test("Times in the tags of both parts are still the same moments") func tags() throws {
        var line = Self.line
        line.leadTags = #"{\an8\fad(200,300)\t(100,2000,0.5,\fscx120)\move(1,2,3,4,0,1500)}"#
        let parts = try #require(line.split(beforeSyllable: 3))
        #expect(parts.offsetMs == 800)
        #expect(parts.first.leadTags == #"{\an8\fad(200,0)\t(100,2000,0.5,\fscx120)\move(1,2,3,4,0,1500)}"#)
        #expect(parts.second.leadTags == #"{\an8\fad(0,300)\t(0,1200,0.5,\fscx120)\move(1,2,3,4,0,700)}"#)
    }

    @Test("A pause between two lines is a syllable without letters") func merge() throws {
        let first = CueKaraoke(leadCs: 10, syllables: [.init(text: "so", durationCs: 20), .init(text: "ra", durationCs: 30)], tagStyle: .kf)
        let next = CueKaraoke(leadCs: 5, syllables: [.init(text: "ni", durationCs: 40), .init(text: "wa", durationCs: 7, tagStyle: .ko)], tagStyle: .k)
        let line = try #require(first.merged(with: next, offsetMs: 900))
        #expect(line.text == "sora niwa" && line.syllables.map(\.durationCs) == [20, 30, 35, 40, 7] && line.leadCs == 10 && line.tagStyle == .kf)
        // Each syllable keeps the way it lights up.
        #expect(line.syllables.map(\.tagStyle) == [nil, nil, nil, .k, .ko])
        #expect(line.boundaries[3] * 10 == 900 + 50)
        // Without a pause there is none, and lines that run into each other stay two.
        #expect(first.merged(with: next, offsetMs: 550)?.syllables.count == 4)
        #expect(first.merged(with: next, offsetMs: 540) == nil && first.merged(with: CueKaraoke(syllables: []), offsetMs: 900) == nil)
    }
}

// MARK: - Lead-ins

@Suite("19i Time before the first syllable")
struct KaraokeLeadInTests {
    private typealias Line = KaraokeLeadInNormalizer.Line
    private static func sung(_ start: Int, _ end: Int, lead: Int = 0, zone: Int = 0) -> Line {
        Line(startMs: start, endMs: end, karaoke: CueKaraoke(leadCs: lead, syllables: [.init(text: "la", durationCs: 40), .init(text: "la", durationCs: 40)]), zone: zone)
    }

    @Test("A line starts earlier, and every syllable stays at its moment") func earlier() throws {
        let plan = KaraokeLeadInNormalizer.plan([Self.sung(2_000, 3_000), Self.sung(6_000, 7_000, lead: 12), Self.sung(10_000, 11_000, lead: 80)])
        #expect(Set(plan.keys) == [0, 1] && plan[0]?.startMs == 1_650 && plan[1]?.startMs == 5_770)
        #expect(plan[0]?.karaoke.leadCs == 35 && plan[1]?.karaoke.leadCs == 35 && plan[1]?.karaoke.syllables.map(\.durationCs) == [40, 40])
        #expect(plan[0]?.karaoke.sourceText.hasPrefix(#"{\k35}"#) == true)
        // Twice is the same as once.
        let again = plan.values.map { Line(startMs: $0.startMs, endMs: 12_000, karaoke: $0.karaoke, zone: $0.startMs) }
        #expect(KaraokeLeadInNormalizer.plan(again).isEmpty)
    }

    @Test("Only as much as there is", arguments: [(0, 0), (20, 0), (100, 80), (370, 350), (5_000, 350)]) func gaps(_ gap: Int, _ expected: Int) {
        let plan = KaraokeLeadInNormalizer.plan([Self.sung(1_000, 2_000), Self.sung(2_000 + gap, 4_000 + gap, zone: 0)])
        #expect(2_000 + gap - (plan[1]?.startMs ?? 2_000 + gap) == expected)
    }

    @Test("Not before the start of the video, nor over a line that stays, and lines elsewhere do not count") func limits() {
        #expect(KaraokeLeadInNormalizer.plan([Self.sung(100, 2_000)])[0]?.startMs == 20 || KaraokeLeadInNormalizer.plan([Self.sung(100, 2_000)])[0]?.startMs == 0)
        let locked = Line(startMs: 0, endMs: 1_900, karaoke: nil)
        #expect(KaraokeLeadInNormalizer.plan([locked, Self.sung(2_000, 3_000)]).mapValues(\.startMs) == [1: 1_920])
        #expect(KaraokeLeadInNormalizer.plan([Line(startMs: 0, endMs: 1_900, karaoke: nil, zone: 1), Self.sung(2_000, 3_000)])[1]?.startMs == 1_650)
        // The translation of the same moment is no neighbor.
        #expect(KaraokeLeadInNormalizer.plan([Line(startMs: 1_980, endMs: 3_000, karaoke: nil), Self.sung(2_000, 3_000)])[1]?.startMs == 1_650)
        // A lead is 0.1 to 1 second.
        #expect(KaraokeLeadInNormalizer.plan([Self.sung(5_000, 6_000)], leadMs: 9_999)[0]?.startMs == 4_000 && KaraokeLeadInNormalizer.plan([Self.sung(5_000, 6_000)], leadMs: 0)[0]?.startMs == 4_900)
    }
}

// MARK: - Another frame rate

@Suite("19i Karaoke at another frame rate")
struct KaraokeResyncTests {
    @Test("25 to 23.976 and back again") func ratios() throws {
        let slower = KaraokeResync.palToFilm, faster = KaraokeResync.filmToPAL
        #expect(abs(slower.ratio - 1.042_708) < 0.000_01 && abs(slower.ratio * faster.ratio - 1) < 1e-12)
        #expect(slower.time(60_000) == 62_563 && faster.time(62_563) == 60_000)
        #expect(try #require(KaraokeResync(fromFPS: 25, toFPS: 24_000.0 / 1_001)).ratio == slower.ratio)
        #expect(KaraokeResync(ratio: 0.1) == nil && KaraokeResync(ratio: .nan) == nil && KaraokeResync(fromFPS: 0, toFPS: 25) == nil && KaraokeResync(fromFPS: 25, toFPS: .infinity) == nil)
        // One moment can stay where it is.
        let anchored = try #require(KaraokeResync(ratio: 1.5, anchorMs: 10_000))
        #expect(anchored.time(10_000) == 10_000 && anchored.time(12_000) == 13_000 && anchored.time(0) == 0)
    }

    @Test("A long line does not drift, whatever its syllables are", arguments: [KaraokeResync.palToFilm, .filmToPAL])
    func drift(_ resync: KaraokeResync) {
        // 400 syllables of 7 hundredths of a second: each alone would be rounded the same way.
        let line = CueKaraoke(leadCs: 13, syllables: (0..<400).map { _ in .init(text: "la", durationCs: 7) }), startMs = 91_230
        let new = resync.karaoke(line, startMs: startMs), start = resync.time(startMs)
        for (old, now) in zip(line.boundaries, new.boundaries) { #expect(abs(Double(start + now * 10) - Double(startMs + old * 10) * resync.ratio) <= 5.5) }
        #expect(new.syllables.map(\.text) == line.syllables.map(\.text))
        // And back, it is the old line again.
        let back = KaraokeResync(ratio: 1 / resync.ratio)!, again = back.karaoke(new, startMs: start)
        #expect(zip(again.boundaries, line.boundaries).allSatisfy { abs($0 - $1) <= 1 } && abs(back.time(start) - startMs) <= 1)
    }

    @Test("Everything with a time in the tags follows") func tags() throws {
        let double = try #require(KaraokeResync(ratio: 2))
        var line = CueKaraoke(syllables: [.init(text: "la", durationCs: 20, overrides: [.init(offset: 0, tags: #"{\t(0,200,\fscx120)\t(200,400,0.5,\fscx100)}"#)])])
        line.leadTags = #"{\an5\move(1,2,3,4,100,300)\fad(150,250)\t(\1c&HFFFFFF&)\t(2,\bord3)\clip(1,2,3,4)}"#
        let new = double.karaoke(line, startMs: 1_000)
        #expect(new.leadTags == #"{\an5\move(1,2,3,4,200,600)\fad(300,500)\t(\1c&HFFFFFF&)\t(2,\bord3)\clip(1,2,3,4)}"#)
        #expect(new.syllables[0].overrides?.first?.tags == #"{\t(0,400,\fscx120)\t(400,800,0.5,\fscx100)}"# && new.syllables[0].durationCs == 40)
        #expect(KaraokeTagTimes.mapped(#"{\t(0,90,\clip(0,0,5,5)\fscx90)\fade(255,0,255,0,10,20,30)\k10}a{\kf7}b"#, time: { $0 * 2 }, fade: { ($0, $1) })
            == #"{\t(0,180,\clip(0,0,5,5)\fscx90)\fade(255,0,255,0,0,20,40,60)\k20}a{\kf14}b"#.replacing("255,0,0,20", with: "255,0,20"))
        // What is no time stays as it is, also when a bracket is missing.
        for text in ["la la", #"{\t(0,100"#, #"{\fscx100\bord2}a"#, "", #"{\k}a"#] { #expect(KaraokeTagTimes.mapped(text, time: { $0 * 2 }, fade: { ($0, $1) }) == text) }
    }
}

// MARK: - Lyrics files

@Suite("19i LRC lyrics")
struct KaraokeLRCTests {
    @Test("A file with times for the lines") func standard() {
        let lyrics = KaraokeLRCInterchange.parse("""
        \u{FEFF}[ti: Paper Boats ]
        [ar:Nobody]
        [length:01:00]

        [00:12.34]Paper boats on the river
        [00:15.00][00:30.5]Follow me home
        [Chorus]
        [00:18]
        [00:40.123]The last one
        """)
        #expect(lyrics.tags == ["ti": "Paper Boats", "ar": "Nobody", "length": "01:00"])
        #expect(lyrics.lines.map(\.text) == ["Paper boats on the river", "Follow me home", "Follow me home", "The last one"])
        #expect(lyrics.lines.map(\.startMs) == [12_340, 15_000, 30_500, 40_123] && lyrics.lines.map(\.endMs) == [15_000, 18_000, 40_123, 50_123])
        // Each gets syllables that fill it.
        #expect(lyrics.timedCount == 4 && lyrics.lines.allSatisfy { line in line.karaoke.map { abs($0.durationCs * 10 - (line.endMs - line.startMs)) <= 10 } == true })
        #expect(KaraokeLRCInterchange.parse("[00:01.00]La", timesPlainLines: false).lines.first?.karaoke == nil)
    }

    @Test("A file with times for the words") func enhanced() throws {
        let line = try #require(KaraokeLRCInterchange.parse("[00:10.00]<00:10.20>Pa<00:10.45>per <00:11.00>boats<00:12.10>\n[00:20.00]Next", tagStyle: .k).lines.first), karaoke = try #require(line.karaoke)
        #expect(line.text == "Paper boats" && line.startMs == 10_000 && line.endMs == 12_100)
        #expect(karaoke.leadCs == 20 && karaoke.syllables.map(\.text) == ["Pa", "per ", "boats"] && karaoke.syllables.map(\.durationCs) == [25, 55, 110] && karaoke.tagStyle == .k)
        // Without a time at the end, the last word goes on to the next line, and letters before the first time start with the line.
        let open = try #require(KaraokeLRCInterchange.parse("[00:10.00]Oh <00:10.50> paper <00:11.00> boats <3\n[00:12.00]Next").lines.first)
        #expect(open.karaoke?.syllables.map(\.text) == ["Oh ", "paper ", "boats <3"] && open.karaoke?.syllables.map(\.durationCs) == [50, 50, 100] && open.endMs == 12_000)
        // Times that go back cannot make a syllable shorter than nothing.
        let odd = try #require(KaraokeLRCInterchange.parse("[00:10.00]<00:12.00>a<00:11.00>b<00:13.00>").lines.first?.karaoke)
        #expect(odd.syllables.map(\.durationCs) == [0, 100] || odd.syllables.map(\.durationCs) == [0, 0] || odd.syllables.allSatisfy { $0.durationCs >= 0 })
    }

    @Test("An offset, the end of the video, and files that are none") func edges() {
        #expect(KaraokeLRCInterchange.parse("[offset:+500]\n[00:10.00]La").lines.first?.startMs == 9_500 && KaraokeLRCInterchange.parse("[offset:-500]\n[00:10.00]La").lines.first?.startMs == 10_500)
        #expect(KaraokeLRCInterchange.parse("[00:10.00]La", durationMs: 12_000).lines.first?.endMs == 12_000)
        for text in ["", "\n\n", "1\n00:00:01,000 --> 00:00:02,000\nHello", "[12:99.00]No", "no time at all", "[ti:Only a title]"] { #expect(KaraokeLRCInterchange.parse(text).lines.isEmpty, "\(text)") }
        #expect(KaraokeLRCInterchange.parse("[00:01.00]One\r\n[00:02.00]Two\r\n").lines.map(\.text) == ["One", "Two"])
    }

    @Test("What was written reads the same again, to the hundredth of a second") func roundTrip() throws {
        let first = CueKaraoke(leadCs: 33, syllables: [.init(text: "so", durationCs: 21), .init(text: "ra ", durationCs: 13), .init(text: "", durationCs: 9), .init(text: "ni", durationCs: 47)], tagStyle: .kf)
        let second = CueKaraoke(leadCs: 0, syllables: [.init(text: "花", durationCs: 101), .init(text: "びら", durationCs: 1)], tagStyle: .kf)
        let lines = [
            KaraokeLRCInterchange.Line(startMs: 61_230, endMs: 63_000, text: first.text, karaoke: first), .init(startMs: 63_000, endMs: 64_020, text: second.text, karaoke: second),
            .init(startMs: 600_000, endMs: 602_000, text: "No syllables"),
        ]
        let file = KaraokeLRCInterchange.export(lines, format: .enhanced, title: "Paper\nBoats")
        #expect(file.hasPrefix("[ti:Paper Boats]\n") && file.contains("[01:01.23]<01:01.56>so<01:01.77>ra <01:01.90><01:01.99>ni<01:02.46>\n[01:03.00]") && file.contains("[10:00.00]No syllables\n[10:02.00]\n"))
        let read = KaraokeLRCInterchange.parse(file, timesPlainLines: false).lines
        #expect(read.map(\.text) == lines.map(\.text) && read.map(\.startMs) == lines.map(\.startMs) && read[2].karaoke == nil && read[2].endMs == 602_000)
        #expect(read[0].karaoke?.leadCs == 33 && read[0].karaoke?.syllables == first.syllables && read[1].karaoke?.syllables == second.syllables)
        #expect(KaraokeLRCInterchange.export(read, format: .enhanced, title: "Paper Boats") == file)
        // The plain kind has only the lines, and each ends where it did.
        let plain = KaraokeLRCInterchange.export(lines, format: .standard)
        #expect(!plain.contains("<") && KaraokeLRCInterchange.parse(plain).lines.map { [$0.startMs, $0.endMs] } == lines.map { [$0.startMs, $0.endMs] })
    }
}

// MARK: - Songs

@Suite("19i A song with a choreography")
struct KaraokeSongChoreographyTests {
    private static let chorus = KaraokeLineChoreography(entrance: LineTransitionSpec(.zoomOutSlam), leadInMs: 200, leadOutMs: 200)

    private static func song() async throws -> ImportedKaraokeBlock {
        let cues = (0..<3).map { number in
            ExportableSubtitleCue(index: number, startMs: 1_000 + 3_000 * number, endMs: 3_000 + 3_000 * number, text: ["sora", "hana", "yume"][number], karaoke: CueKaraoke(leadCs: 10, syllables: [
                .init(text: ["so", "ha", "yu"][number], durationCs: 60), .init(text: ["ra", "na", "me"][number], durationCs: 60),
            ]))
        }
        let song = try #require(ImportedKaraokeBlock(cues: cues, preset: .sparkleTrail, primaryHex: "#5EC8FF", accentHex: "#FFD75E", section: .op))
        return try await ImportedKaraokeBlockEngine.reapply(song).block
    }

    @Test("Its lines are drawn by the app in the styles of the script, and the template waits") func apply() async throws {
        let before = try await Self.song()
        var song = before
        song.choreography = KaraokeLineChoreography(entrance: LineTransitionSpec(.slide), leadInMs: 300, leadOutMs: 300)
        song.lineChoreographyOverrides[song.lines[1].id] = Self.chorus
        #expect(song.needsReapply && song.canReapply)
        let staged = try await ImportedKaraokeBlockEngine.reapply(song).block
        #expect(!staged.needsReapply && staged.effects.allSatisfy { $0.effect == "fx" && $0.style.hasPrefix("Karaoke") && !$0.isDrawing } && staged.lines.map(\.text) == before.lines.map(\.text))
        /// Rows with the letters, which are not those of a tag.
        func rows(_ letters: String) -> [KaraokeScriptEvent] { staged.effects.filter { $0.text.replacing(/\{[^}]*\}/, with: "").contains(letters) } }
        func window(_ letters: String) -> [Int] { [rows(letters).map(\.startMs).min() ?? 0, rows(letters).map(\.endMs).max() ?? 0] }
        // The song for most lines, and its own way for the chorus.
        #expect(window("so") == [700, 3_300] && window("ha") == [3_800, 6_200] && window("yu") == [6_700, 9_300])
        #expect(rows("so").contains { $0.text.contains(#"\move("#) } && !rows("ha").contains { $0.text.contains(#"\move("#) })
        // Applied again, it is the same. Without the choreography, the rows of the template are the ones from before.
        #expect(try await ImportedKaraokeBlockEngine.reapply(staged).block == staged)
        var back = staged
        back.removeChoreography()
        #expect(back.effects == before.effects && back.resting == nil && !back.needsReapply)
    }

    @Test("It opens again as it was, and a song without one is the file of before") func saved() async throws {
        let before = try await Self.song(), encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let plain = try String(decoding: encoder.encode(before), as: UTF8.self)
        #expect(!plain.localizedCaseInsensitiveContains("choreography") && !plain.contains("resting"))
        var song = before
        song.choreography = Self.chorus
        for line in song.lines { song.lineChoreographyOverrides[line.id] = Self.chorus }
        song = try await ImportedKaraokeBlockEngine.reapply(song).block
        let data = try encoder.encode(song)
        #expect(try JSONDecoder().decode(ImportedKaraokeBlock.self, from: data) == song)
        #expect(try encoder.encode(JSONDecoder().decode(ImportedKaraokeBlock.self, from: data)) == data)
    }

    @Test("In another episode it has the same choreography, and so does its chorus") func carried() async throws {
        var song = try await Self.song()
        song.choreography = KaraokeLineChoreography(entrance: LineTransitionSpec(.irisCircleExpand))
        song.lineChoreographyOverrides[song.lines[2].id] = Self.chorus
        song = try await ImportedKaraokeBlockEngine.reapply(song).block
        let copy = SeasonThemeTemplateEngine.carried(song, toStartMs: 61_000)
        #expect(copy.choreography == song.choreography && copy.lineChoreographyOverrides == [copy.lines[2].id: Self.chorus] && copy.lines[2].id != song.lines[2].id)
        #expect(copy.effects.map { $0.startMs - 60_000 } == song.effects.map(\.startMs) && !copy.needsReapply)
        var template = copy
        template.removeChoreography()
        #expect(template.effects.map(\.startMs).min() == (song.resting?.effects.map(\.startMs).min() ?? 0) + 60_000)
    }

    @Test("Its lead-ins, and another frame rate") func time() async throws {
        var song = try await Self.song()
        let locked = song.lines[0].id
        #expect(song.normalizeLeadIns(except: [locked]) == 2 && song.needsReapply)
        #expect(song.lines.map(\.startMs) == [1_000, 3_750, 6_750] && song.lines[1].karaoke.pauseBeforeMs == 350 && song.lines[1].karaoke.syllables.suffix(2).map(\.durationCs) == [60, 60])
        song = try await Self.song()
        let double = try #require(KaraokeResync(ratio: 2)), rows = song.effects
        song.resync(double)
        #expect(!song.needsReapply && song.lines.map(\.startMs) == [2_000, 8_000, 14_000] && song.lines[0].karaoke.syllables.suffix(2).map(\.durationCs) == [120, 120])
        #expect(song.effects.map(\.startMs) == rows.map { $0.startMs * 2 } && song.effects.map(\.endMs) == rows.map { $0.endMs * 2 })
        let time = /\\t\((\d+),(\d+),/
        #expect(zip(song.effects, rows).allSatisfy { new, old in new.text.matches(of: time).map { Int($0.1)! } == old.text.matches(of: time).map { Int($0.1)! * 2 } })
    }

    @Test("Exported, a song keeps to its styles, and no other line changes") func export() async throws {
        var song = try await Self.song()
        song.choreography = Self.chorus
        song = try await ImportedKaraokeBlockEngine.reapply(song).block
        let cue = ExportableSubtitleCue(index: 1, startMs: 20_000, endMs: 22_000, text: "Soup.")
        var options = SubtitleExportOptions()
        options.importedKaraoke = [song]
        let script = ASSExporter.render([cue], options: options), line = ASSExporter.render([cue], options: SubtitleExportOptions()).split(separator: "\n").last
        #expect(script.split(separator: "\n").contains { $0 == line } && script.contains(",fx,{"))
    }
}

// MARK: - Categories

@Suite("19i Effects in groups")
struct KaraokeCategoryTests {
    @Test("Every effect is in one group, and no group is empty") func groups() {
        #expect(KaraokeLineEffectCategory.allCases.flatMap(\.effects).count == KaraokeLineEffect.allCases.count && Set(KaraokeLineEffectCategory.allCases.flatMap(\.effects)) == Set(KaraokeLineEffect.allCases))
        #expect(KaraokeFillCategory.allCases.flatMap(\.modes).count == KaraokeFillMode.allCases.count && Set(KaraokeFillCategory.allCases.flatMap(\.modes)) == Set(KaraokeFillMode.allCases))
        #expect(Set(KaraokeBeatCategory.allCases.flatMap(\.beats)) == Set(KaraokeBeatEffect.allCases) && KaraokeBeatCategory.allCases.flatMap(\.beats).count == KaraokeBeatEffect.allCases.count)
        #expect(Set(KaraokeParticleShape.allCases.map(\.category)) == Set(KaraokeParticleShapeCategory.allCases) && Set(KaraokeParticlePath.allCases.map(\.category)) == Set(KaraokeParticlePathCategory.allCases))
        #expect(KaraokeLineEffectCategory.allCases.allSatisfy { !$0.effects.isEmpty } && KaraokeFillCategory.allCases.allSatisfy { !$0.modes.isEmpty })
        func titles(_ category: (some KaraokeEffectCategory).Type) -> Bool { let all = category.allCases.map(\.title); return Set(all).count == all.count && all.allSatisfy { !$0.isEmpty } }
        #expect(titles(KaraokeLineEffectCategory.self) && titles(KaraokeFillCategory.self) && titles(KaraokeBeatCategory.self) && titles(KaraokeParticleShapeCategory.self) && titles(KaraokeBackdropCategory.self))
    }
}

// MARK: - The Karaoke page

@Suite("19i Choreography on the Karaoke page")
struct KaraokePageChoreographyTests {
    private static func events(_ choreography: KaraokeLineChoreography?, _ layout: KaraokeLayoutMode = .classicFansub, gap: Int = 500) -> [ScriptEvent] {
        let lines = (0..<3).map { number in
            KaraokeLine(
                index: number, startMs: 1_000 + number * (2_000 + gap), endMs: 3_000 + number * (2_000 + gap), text: ["空", "花", "夢"][number], romaji: ["sora", "hana", "yume"][number],
                translation: ["Sky", "Flower", "Dream"][number], syllables: [KaraokeSyllable(text: ["空", "花", "夢"][number], romaji: ["sora", "hana", "yume"][number], durationCs: 150)]
            )
        }
        var config = KaraokeRenderConfig()
        (config.layout, config.animation) = (layout, KaraokeAnimation(choreography: choreography))
        return KaraokeEngine.script(KaraokeDocument(lines: lines), config: config).split(separator: "\n").filter { $0.hasPrefix("Dialogue:") }.map(ScriptEvent.init)
    }

    private static func window(_ events: [ScriptEvent], _ letters: String) -> ClosedRange<Int>? {
        let own = events.filter { $0.letters.contains(letters) }
        guard let start = own.map(\.start).min(), let end = own.map(\.end).max() else { return nil }
        return start...end
    }

    @Test("Lyrics and translation take the time around a line, and never that of the next one", arguments: KaraokeLayoutMode.allCases)
    func leads(_ layout: KaraokeLayoutMode) throws {
        let events = Self.events(KaraokeLineChoreography(entrance: LineTransitionSpec(.slide), leadInMs: 400, leadOutMs: 400, pairedSync: .softComplementary), layout)
        for letters in [["空", "花", "夢"], ["Sky", "Flower", "Dream"]] {
            let windows = letters.compactMap { Self.window(events, $0) }
            try #require(windows.count == 3, "\(letters)")
            #expect(windows[0].lowerBound == 60 && windows[2].upperBound == 840 && zip(windows, windows.dropFirst()).allSatisfy { $0.upperBound <= $1.lowerBound }, "\(windows)")
        }
        for event in events { #expect(Song.problems(event, start: 60, end: 840) == [], "\(event)") }
        // Without the sync, a translation stays as it is.
        let alone = Self.events(KaraokeLineChoreography(entrance: LineTransitionSpec(.slide), leadInMs: 400, leadOutMs: 400), layout)
        #expect(Self.window(alone, "Sky") == 100...300 && Self.window(alone, "空") == 60...324)
    }

    @Test("Two rows, one after the other") func lanes() throws {
        let events = Self.events(KaraokeLineChoreography(entrance: LineTransitionSpec(.fade), leadInMs: 400, leadOutMs: 400, staging: .dualRowStaging), gap: 0)
        let heights = ["sora", "hana", "yume"].map { name in Set(events.filter { $0.letters == name }.flatMap { ($0.numbers("pos") + $0.numbers("move")).map { $0[1] } }) }
        try #require(heights.allSatisfy { $0.count == 1 })
        #expect(heights[0] == heights[2] && heights[0] != heights[1])
        let windows = ["sora", "hana"].compactMap { Self.window(events, $0) }
        #expect(windows == [60...340, 260...540])
    }

    @Test("A choreography without effects changes nothing that can be seen") func none() {
        func seen(_ events: [ScriptEvent]) -> [[String]] { events.map { ["\($0.layer) \($0.start) \($0.end)", $0.style, $0.letters] } }
        #expect(seen(Self.events(nil)) == seen(Self.events(KaraokeLineChoreography(entrance: nil, exit: nil, isLinked: false, leadInMs: 0, leadOutMs: 0))))
    }
}
