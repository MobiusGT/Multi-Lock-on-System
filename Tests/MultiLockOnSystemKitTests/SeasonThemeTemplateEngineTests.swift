import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("18e season opening and ending templates")
struct SeasonThemeTemplateEngineTests {
    private static let romaji = SongTag(section: .op, isKaraoke: true), english = SongTag(section: .op)
    /// Each verse is sung in romaji at the top and translated at the bottom.
    private static let verses: [(romaji: String, english: String, start: Int, end: Int)] = [
        ("Kaze no naka de kikoeru", "I can hear it in the wind", 0, 4_200),
        ("Tooi umi no koe ga", "The voice of a distant sea", 4_500, 9_000),
        ("Mada minu asa e to", "Toward a morning still unseen", 9_800, 13_900),
        ("Hashiri tsuzukeru bokura", "We keep on running", 14_000, 18_700),
        ("Kizutsuita tsubasa demo", "Even with these wounded wings", 21_000, 25_600),
        ("Itsuka todoku hazu sa", "Someday we are sure to reach it", 25_700, 30_400),
    ]

    private static func cue(_ text: String, _ start: Int, _ end: Int, _ song: SongTag = SongTag(), zone: ZoneKind = .bottom, locks: CueLockFlags = []) -> SeasonThemeCue {
        SeasonThemeCue(startMs: start, endMs: end, text: text, song: song, zone: zone, locks: locks)
    }

    /// Episode 1, with its opening at 12 s, tagged and clean.
    private static let first: [SeasonThemeCue] = [cue("Previously on this show.", 2_000, 5_000)]
        + verses.flatMap { [cue($0.romaji, 12_000 + $0.start, 12_000 + $0.end, romaji, zone: .top), cue($0.english, 12_000 + $0.start, 12_000 + $0.end, english)] }
        + [cue("Good morning, everyone.", 60_000, 62_000), cue("You are late again.", 62_500, 64_000)]

    private static let template = SeasonThemeTemplate(
        slot: ThemeSlot(.op, 1), episodeID: UUID(), episodeTitle: "Episode 1", episodeNumber: 1,
        lines: SeasonThemeTemplateEngine.lines(of: .op, in: first) ?? []
    )

    private static let dictionary: Set<String> = Set(
        "previously on this show good morning everyone you are late again we have to leave now the gate is open wait for me where did they go i told not come here stay behind and hold it what was that sound nothing just wind".split(separator: " ").map(String.init)
    )
    private static func isKnown(_ word: String) -> Bool { dictionary.contains(word.lowercased()) }

    /// Episode 2: a cold open of 95 s, letters that OCR got wrong, two lines in halves and one line that it missed.
    private static let songStart = 95_000
    private static let second: [SeasonThemeCue] = {
        func at(_ ms: Int) -> Int { songStart + ms }
        return [
            cue("We have to leave now.", 3_000, 5_000), cue("The gate is open.", 40_000, 42_300), cue("Wait for me!", 80_000, 82_000),
            cue("Kaze n0 naka dc kikocru", at(40), at(4_160), zone: .top), cue("I can hcar it in thc wind", at(40), at(4_160)),
            cue("Tooi umi", at(4_500), at(6_700), zone: .top), cue("no koc qa", at(6_700), at(9_000), zone: .top),
            cue("Thc voicc of a distant sca", at(4_520), at(9_000)),
            cue("Mada rninu asa c to", at(9_800), at(13_880), zone: .top), cue("Toward a rnorning", at(9_800), at(11_900)),
            cue("still unsccn", at(11_900), at(13_900)),
            cue("Wc kccp on runninq", at(14_000), at(18_700)),
            cue("Kizutsuila tsubasa dcmo", at(21_000), at(25_600), zone: .top), cue("Evcn with thcsc woundcd winqs", at(21_000), at(25_600)),
            cue("ltsuka todoku hazu sa", at(25_700), at(30_400), zone: .top), cue("Somcday wc arc surc to rcach il", at(25_700), at(30_360)),
            cue("Where did they go?", 130_000, 132_000), cue("I told you not to come here.", 132_500, 135_000),
        ]
    }()

    // MARK: Save

    @Test("Tagged karaoke and translation are saved from the first line, with their place and tags")
    func capture() throws {
        let lines = Self.template.lines
        #expect(lines.count == 12 && lines[0].relativeStart == 0 && lines[0].relativeEnd == 4_200)
        #expect(lines[0].text == "Kaze no naka de kikoeru" && lines[0].zone == .top && lines[0].song.isKaraoke)
        #expect(lines[1].text == "I can hear it in the wind" && lines[1].zone == .bottom && !lines[1].song.isKaraoke)
        #expect(lines.allSatisfy { $0.song.section == .op } && Self.template.durationMs == 30_400)
        #expect(SeasonThemeTemplateEngine.lines(of: .ed, in: Self.first) == nil && SeasonThemeTemplateEngine.lines(of: .none, in: Self.first) == nil)
        // A tag that was put on a line much later is not part of the song.
        let stray = Self.first + [Self.cue("Kaze", 900_000, 902_000, Self.romaji)]
        #expect(SeasonThemeTemplateEngine.lines(of: .op, in: stray) == lines)
        #expect(try JSONDecoder().decode(SeasonThemeTemplate.self, from: JSONEncoder().encode(Self.template)) == Self.template)
    }

    // MARK: Find

    @Test("A cold open of 95 seconds, garbled words and split lines still give the exact start")
    func anchor() throws {
        let anchor = try #require(SeasonThemeTemplateEngine.anchor(of: Self.template, in: Self.second, durationMs: 1_420_000))
        #expect(abs(anchor.startMs - Self.songStart) <= 20 && anchor.isCertain, "\(anchor)")
        // The episode that the song comes from has it at its own place.
        #expect(SeasonThemeTemplateEngine.anchor(of: Self.template, in: Self.first)?.startMs == 12_000)
    }

    @Test("An episode without the opening, or with another one, is left alone")
    func skippedOpening() {
        let dialogue = Self.second.filter { $0.startMs < Self.songStart || $0.startMs > Self.songStart + 31_000 }
        let talk = dialogue + ["Stay behind and hold it.", "What was that sound?", "Nothing. Just wind.", "Good morning, everyone.", "We have to leave now."]
            .enumerated().map { Self.cue($0.element, 95_000 + $0.offset * 4_500, 98_800 + $0.offset * 4_500) }
        #expect(SeasonThemeTemplateEngine.anchor(of: Self.template, in: talk).map(\.isCertain) != true)
        // The second opening has the same rhythm and other words.
        let other = ["Yoru ga akeru made", "Until the night is over", "Hitomi wo tojite ite", "Keep your eyes closed", "Namida wa mou iranai", "No more tears today"]
        let next = zip(other, Self.verses).map { Self.cue($0, 95_000 + $1.start, 95_000 + $1.end) }
        #expect(SeasonThemeTemplateEngine.anchor(of: Self.template, in: dialogue + next).map(\.isCertain) != true)
        // Two lines of the song in a flashback are not the opening.
        let quote = dialogue + [Self.cue("I can hear it in the wind", 95_000, 99_200), Self.cue("We keep on running", 99_500, 101_000)]
        #expect(SeasonThemeTemplateEngine.anchor(of: Self.template, in: quote).map(\.isCertain) != true)
        // It also has to fit before the end of the file.
        #expect(SeasonThemeTemplateEngine.anchor(of: Self.template, in: Self.second, durationMs: 110_000) == nil)
    }

    // MARK: Apply

    /// What the episode says after the plan.
    private static func applied(_ plan: SeasonThemePlan, to cues: [SeasonThemeCue]) -> [SeasonThemeCue] {
        var result = cues.filter { cue in !plan.removals.contains(cue.id) && !plan.lines.contains { $0.cueID == cue.id } }
        result += plan.lines.map {
            Self.cue($0.line.text, $0.startMs, $0.endMs, $0.line.song, zone: $0.line.zone)
        }
        return result.sorted { ($0.startMs, $0.zone == .top ? 0 : 1) < ($1.startMs, $1.zone == .top ? 0 : 1) }
    }

    @Test("Garbled, split and missing lines become the clean ones at the new place, and dialogue stays")
    func replacement() {
        let plan = SeasonThemeTemplateEngine.plan(Self.template, startMs: Self.songStart, cues: Self.second, isKnownWord: Self.isKnown)
        #expect(plan.lines.count == 12 && plan.removals.count == 2 && plan.skippedLocked == 0 && plan.keptDialogue == 0)
        let result = Self.applied(plan, to: Self.second), song = result.filter { $0.song.section == .op }
        #expect(song.map(\.text) == Self.template.lines.map(\.text) && song.map(\.song) == Self.template.lines.map(\.song))
        #expect(song.map(\.startMs) == Self.template.lines.map { Self.songStart + $0.relativeStart })
        #expect(song.map(\.endMs) == Self.template.lines.map { Self.songStart + $0.relativeEnd })
        #expect(result.filter { $0.song.isEmpty }.map(\.text) == [
            "We have to leave now.", "The gate is open.", "Wait for me!", "Where did they go?", "I told you not to come here.",
        ])
        // The missing karaoke line has no cue to reuse.
        #expect(plan.lines.filter { $0.cueID == nil }.map(\.line.text) == ["Hashiri tsuzukeru bokura"])
        // Once it is applied, there is nothing left to do.
        #expect(SeasonThemeTemplateEngine.plan(Self.template, startMs: Self.songStart, cues: result, isKnownWord: Self.isKnown).isEmpty)
    }

    @Test("Locked cues and dialogue over the song stay as they are")
    func locksAndDialogue() throws {
        var cues = Self.second
        let locked = try #require(cues.firstIndex { $0.text.hasPrefix("Thc voicc") })
        cues[locked].locks = .startTime
        let talk = Self.cue("Stay behind and hold it!", Self.songStart + 18_800, Self.songStart + 20_900)
        let over = Self.cue("What was that sound?", Self.songStart + 21_000, Self.songStart + 25_600)
        let plan = SeasonThemeTemplateEngine.plan(Self.template, startMs: Self.songStart, cues: cues + [talk, over], isKnownWord: Self.isKnown)
        #expect(plan.skippedLocked == 1 && plan.keptDialogue == 2)
        #expect(!plan.lines.contains { $0.cueID == cues[locked].id || $0.line.text == "The voice of a distant sea" }, "no clean copy beside it")
        #expect(plan.lines.count == 11 && !plan.removals.contains { [cues[locked].id, talk.id, over.id].contains($0) })
    }

    @Test("Nothing is written past the end of the file")
    func shortFile() {
        let plan = SeasonThemeTemplateEngine.plan(
            Self.template, startMs: Self.songStart, cues: Self.second, durationMs: Self.songStart + 23_000, isKnownWord: Self.isKnown
        )
        #expect(plan.lines.allSatisfy { $0.endMs <= Self.songStart + 23_000 && $0.endMs > $0.startMs } && plan.lines.count == 10)
    }
}
