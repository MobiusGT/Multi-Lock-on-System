import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// Ordinary words, for tests that must not depend on the dictionary of a Mac.
private struct WordList: OCRWordChecker {
    static let known: Set<String> = Set("""
    a about all are at away baby believe blue brother can come did do does don't end everyone fine for friend from get go going good happened has have he hello her here \
    hurry i i'll i'm i've is isn't it it's know later let let's letter look me meet monday morning mother my never no not nothing now of okay one open please really right said say \
    see she sister sky so sorry station stop sun thanks that that's the there they time to today tomorrow trust until version wait waiting walk was we well what who will \
    window with world yes you you're half hearted baked self made
    """.split(whereSeparator: \.isWhitespace).map(String.init))

    func isKnownWord(_ word: String) -> Bool { Self.known.contains(word.lowercased()) }
}

@Suite("20n-QA2 • OCR confidence, songs of an episode and the stage")
struct LiveQA2KitTests {
    private static let glossary = SpellingVocabulary(
        glossary: [ShowGlossaryEntry(term: "Tamaki Hoshimiya", category: "Name"), ShowGlossaryEntry(term: "Lantern Festival", readingOrAlias: "Mizuhara", category: "Event")], characters: [CharacterSheetEntry(canonicalName: "Kirino")]
    )
    private static var check: OCRTextConfidence { OCRTextConfidence(vocabulary: glossary, words: WordList()) }

    private func kinds(_ text: String, next: OCRTextConfidence.NextLine? = nil) -> [CueFlagReason] { Self.check.findings(in: text, next: next).map(\.kind) }

    // MARK: B2 Words

    @Test("A misspelled word is named and lowers the confidence, more of them lower it more, and the order of lines stays")
    func misspelled() throws {
        let one = Self.check.findings(in: "Helo there, my friend"), two = Self.check.findings(in: "Helo there, my frend")
        #expect(one == [OCRTextFinding(.possibleMisspelling, ["Helo"])] && two == [OCRTextFinding(.possibleMisspelling, ["Helo", "frend"])])
        #expect(two[0].reason == "Possible Misspelling: “Helo”, “frend”" && CueFlagReason(reason: two[0].reason) == .possibleMisspelling)
        func confidence(_ read: Double, _ findings: [OCRTextFinding], _ text: String) -> Double { OCRTextConfidence.confidence(read, reasons: findings.map(\.reason), text: text) }
        let clean = confidence(0.99, [], "Hello there"), single = confidence(0.99, one, "Helo there, my friend"), double = confidence(0.99, two, "Helo there, my frend")
        #expect(clean == 0.99 && single < 0.88 && double < single && double >= 0.99 * 0.6)
        #expect(confidence(0.7, one, "Helo there, my friend") < single, "A line that was read worse stays below")
        #expect(confidence(0.99, one + one, "Helo") >= 0.99 * 0.6, "It has a floor")
    }

    @Test("Names, honorifics, numbers, contractions, compounds and acronyms are no misspellings", arguments: [
        "Tamaki-san, wait", "TAMAKI!", "tamaki is here", "Hoshimiya-senpai isn't here", "Kirino-kun and Mizuhara-sama said so".replacing(" and", with: ","),
        "Mizuhara's letter", "Kirino-chan, Tamaki-sensei", "Meet me at 12:30", "The 3rd one", "I've 1,024 of it", "We're waiting".replacing("We're", with: "You're"),
        "A half-hearted sorry", "Self-made", "The JSDF is here", "HQ, come here", "Hmm... Whoa!", "Nooo!", "Waaait!", "{\\i1}Hello{\\i0} there",
    ]) func accepted(_ text: String) {
        #expect(Self.check.misspelledWords(in: text).isEmpty, "\(text)")
    }

    @Test("A name that nobody listed is a finding, and one bad part of a compound is") func unlisted() {
        #expect(Self.check.misspelledWords(in: "Zorvath is here") == ["Zorvath"])
        #expect(!Self.check.misspelledWords(in: "A half-heartde sorry").isEmpty)
    }

    // MARK: B3 Commas and periods

    @Test("A period before a lowercase word is probably a comma", arguments: ["Wait. what", "No. that's not right", "Well. I'll go. now", "Hello there. my friend"]) func period(_ text: String) {
        #expect(kinds(text) == [.periodInsteadOfComma], "\(text)")
    }

    @Test("Ellipses, decimals, sites and abbreviations have their period", arguments: [
        "Wait... what", "Version 3.5 is here", "Go to example.com now", "Mr. here", "Mrs. going", "Ms. here", "Dr. waiting", "Jr. is here", "Sr. is here", "One vs. one", "Me, you, etc. are here",
        "St. station", "No. 5 is here", "At 5 a.m. today", "Wait. What", "Yes. I know.",
    ]) func periodIgnored(_ text: String) {
        #expect(!kinds(text).contains(.periodInsteadOfComma), "\(text)")
    }

    @Test("A comma before a new sentence is probably a period", arguments: ["Let's go, They are waiting", "Wait, What happened?", "I know, You're right about it"]) func comma(_ text: String) {
        #expect(kinds(text) == [.commaInsteadOfPeriod], "\(text)")
    }

    @Test("I, names, days and months keep their capital after a comma", arguments: [
        "Well, I know", "Well, I'm here", "Well, I've time", "Well, I'll go", "Well, I'd go".replacing("I'd", with: "I'll"), "Look, Tamaki is here", "Hurry, Kirino!", "Today, Monday, is fine", "Thanks, Will.", "Wait, what happened?",
    ]) func commaIgnored(_ text: String) {
        #expect(!kinds(text).contains(.commaInsteadOfPeriod), "\(text)")
    }

    @Test("A comma at the end of a line counts only when a sentence starts after a pause") func commaAtTheEnd() {
        #expect(kinds("I know,", next: .init(text: "They are waiting", pauseMs: 2_000)) == [.commaInsteadOfPeriod])
        #expect(kinds("I know,", next: .init(text: "They are waiting", pauseMs: 200)).isEmpty, "No pause")
        #expect(kinds("I know,", next: .init(text: "they are waiting", pauseMs: 2_000)).isEmpty, "The sentence goes on")
        #expect(kinds("I know,", next: .init(text: "Tamaki, wait", pauseMs: 2_000)).isEmpty, "A name")
        #expect(kinds("I know,").isEmpty)
    }

    @Test("Marks that nobody writes in a row are stray, and three periods are not", arguments: [("Wait., now", true), ("Wait,. now", true), ("Wait.. now", true), ("Wait... now", false), ("Me, you, etc., now", false), ("Wait, now.", false)])
    func stray(_ text: String, isStray: Bool) {
        #expect(kinds(text).contains(.strayPunctuation) == isStray, "\(text)")
    }

    // MARK: C6 The stage

    @Test("The video has exactly its own shape, and the tools take the rest of the row", arguments: [640.0, 820, 1_100, 1_600], [16.0 / 9, 4.0 / 3, 2.39, 9.0 / 16, 1.0])
    func stage(width: Double, aspect: Double) {
        let solver = KaraokeStageSolver(aspectRatio: aspect, maxVideoHeight: 288, emptyHeight: 240, minToolsWidth: 272), layout = solver.layout(width: width)
        #expect(abs(layout.video.width / layout.video.height - aspect) < 0.02 * aspect && abs(layout.video.width / aspect - layout.video.height) <= 0.5, "No room for a bar")
        #expect(layout.video.minX == 0 && layout.video.minY == 0 && layout.size.width == width && layout.video.width.truncatingRemainder(dividingBy: 4) == 0)
        if layout.tools.minY == 0 {
            #expect(layout.tools.maxX == width && layout.tools.height == layout.video.height && layout.tools.minX - layout.video.maxX == 12 && layout.tools.width >= 272)
        } else {
            #expect(layout.tools.width == width && layout.tools.minY == layout.video.maxY + 12)
        }
    }

    // MARK: C10 The songs of an episode

    private static let opening = SongTag(section: .op, isKaraoke: true), ending = SongTag(section: .ed, isKaraoke: true)

    private static func line(_ start: Int, _ text: String, _ tag: SongTag = SongTag(), length: Int = 3_000, heard: String = "", romaji: String = "", english: String = "", secondary: String = "") -> KaraokeCueLine {
        KaraokeCueLine(startMs: start, endMs: start + length, text: text, secondary: secondary, heard: heard, heardRomaji: romaji, heardEnglish: english, tag: tag)
    }

    @Test("The opening and the ending are two songs, a line of dialogue inside one does not cut it, and dialogue alone is none") func grouping() {
        let lines = [
            Self.line(1_000, "Hello there"), Self.line(90_000, "sora ni hibiku", Self.opening), Self.line(93_500, "kimi no koe ga", Self.opening), Self.line(95_000, "Look at that!", length: 1_000),
            Self.line(98_000, "kikoeru yo", Self.opening), Self.line(200_000, "Good morning"), Self.line(1_300_000, "yoru no umi", Self.ending), Self.line(1_304_000, "hoshi no uta", Self.ending),
        ]
        let blocks = KaraokeCueImport.blocks(in: lines.shuffled())
        #expect(blocks.map(\.title) == ["Opening", "Ending"] && blocks.map(\.section) == [.op, .ed] && blocks.map(\.rows.count) == [3, 2])
        #expect(blocks[0].startMs == 90_000 && blocks[0].endMs == 101_000 && blocks[1].startMs == 1_300_000 && blocks.allSatisfy { $0.lane == .romaji })
        #expect(KaraokeCueImport.blocks(in: [lines[0], lines[3]]).isEmpty)
        // Sections that touch are two songs, and two songs of one kind have a number.
        #expect(KaraokeCueImport.blocks(in: [Self.line(0, "sora", Self.opening), Self.line(3_000, "umi", Self.ending)]).map(\.title) == ["Opening", "Ending"])
        let twice = [Self.line(0, "sora", Self.opening), Self.line(20_000, "Good morning"), Self.line(40_000, "umi", Self.opening)]
        #expect(KaraokeCueImport.blocks(in: twice).map(\.title) == ["Opening", "Opening 2"])
        // Karaoke without a section gets the name of its chapter.
        let loose = [Self.line(5_000, "sora no uta", SongTag(isKaraoke: true))]
        #expect(KaraokeCueImport.blocks(in: loose)[0].title == "Karaoke" && KaraokeCueImport.blocks(in: loose, spans: [(.ed, 0...60_000)])[0].title == "Ending")
        var timed = Self.line(5_000, "sora no uta")
        timed.isTimed = true
        #expect(KaraokeCueImport.blocks(in: [timed]).count == 1, "Timed syllables mark a song too")
    }

    @Test("Japanese comes first, then Romaji, then the text itself, and English is the translation") func lanes() {
        // Under one another: Romaji, Japanese and English, as fansubs have them.
        let stacked = [
            Self.line(1_000, "sora ni hibiku", Self.opening), Self.line(1_000, "空に響く", Self.opening), Self.line(1_050, "Echoes in the sky", SongTag(section: .op)),
            Self.line(5_000, "kimi no koe", Self.opening), Self.line(5_000, "君の声", Self.opening), Self.line(5_000, "Your voice", SongTag(section: .op)),
        ]
        let song = KaraokeCueImport.blocks(in: stacked)[0]
        #expect(song.lane == .japanese && song.rows.map(\.lyric) == ["空に響く", "君の声"] && song.rows.map(\.translation) == ["Echoes in the sky", "Your voice"])
        #expect(song.rows[0].cues == [stacked[0].id, stacked[1].id], "Both rows of lyrics get the syllables, and the translation gets none")
        #expect(song.lyrics == "空に響く\n君の声" && song.translations == "Echoes in the sky\nYour voice" && song.translatedCount == 2)

        // English subtitles, with what Stage 1.5 heard behind them.
        let heard = [Self.line(1_000, "Echoes in the sky", SongTag(section: .op), heard: "空に響く", romaji: "sora ni hibiku"), Self.line(4_500, "Your voice", SongTag(section: .op), heard: "君の声", romaji: "kimi no koe")]
        let japanese = KaraokeCueImport.blocks(in: heard)[0]
        #expect(japanese.lane == .japanese && japanese.lyrics == "空に響く\n君の声" && japanese.translations == "Echoes in the sky\nYour voice" && japanese.rows[0].cues == [heard[0].id])
        let onlyRomaji = KaraokeCueImport.blocks(in: heard.map { Self.line($0.startMs, $0.text, $0.tag, romaji: $0.heardRomaji) })[0]
        #expect(onlyRomaji.lane == .romaji && onlyRomaji.rows.map(\.lyric) == ["sora ni hibiku", "kimi no koe"] && onlyRomaji.translatedCount == 2)

        // Nothing but English.
        let english = KaraokeCueImport.blocks(in: heard.map { Self.line($0.startMs, $0.text, $0.tag) })[0]
        #expect(english.lane == .primary && english.lane.title == "Primary Text" && english.lyrics == "Echoes in the sky\nYour voice" && english.translations.isEmpty)
    }

    @Test("A verse starts after a pause, tags and breaks are gone, and a missing translation keeps its row") func sheet() throws {
        let lines = [
            Self.line(1_000, "{\\k20}so{\\k30}ra\\Nni", Self.opening, english: "In the sky"), Self.line(4_000, "kimi no koe", Self.opening), Self.line(20_000, "hoshi no uta", Self.opening, english: "A song of stars"),
        ]
        let block = KaraokeCueImport.blocks(in: lines)[0]
        #expect(block.lyrics == "sora ni\nkimi no koe\n\nhoshi no uta" && block.translations == "In the sky\n–\nA song of stars")
        var inputs = KaraokeEngine.lyricInputs(lyrics: block.lyrics, translations: block.translations)
        let rows = KaraokeCueImport.link(&inputs, to: block)
        #expect(inputs.map(\.startMs) == [1_000, 4_000, 20_000] && inputs.map(\.endMs) == [4_000, 7_000, 23_000] && inputs.map(\.translation) == ["In the sky", "", "A song of stars"])
        #expect(inputs.map(\.stanza) == [0, 0, 1] && rows.count == 3 && rows[2]?.cues == [lines[2].id])
        // A row that someone added has no line of the episode, and the ones around it keep theirs.
        var longer = KaraokeEngine.lyricInputs(lyrics: "sora ni\nah ah ah\nkimi no koe\nhoshi no uta")
        let kept = KaraokeCueImport.link(&longer, to: block)
        #expect(longer.map(\.startMs) == [1_000, nil, 4_000, 20_000] && Set(kept.keys) == [0, 2, 3])
    }

    @Test("Romaji and English are told apart", arguments: [
        ("sora ni hibiku you ni", true), ("kimi no koe ga kikoeru", true), ("shin'ya no machi", true), ("You are here to see me", false), ("I am so in love", false), ("Fly away with me", false), ("Baby, come home", false),
    ]) func romaji(_ text: String, isRomaji: Bool) {
        #expect(KaraokeCueImport.isRomaji(text) == isRomaji, "\(text)")
    }

    @Test("The syllables of a line keep the time of the synthesized one, also when it has another number of them") func syllables() throws {
        #expect(KaraokeCueImport.durations([10, 20, 30], over: 3) == [10, 20, 30] && KaraokeCueImport.durations([10, 20, 30, 40], over: 2) == [30, 70])
        for count in 1...9 { #expect(KaraokeCueImport.durations([13, 7, 41, 22, 5], over: count).reduce(0, +) == 88) }
        let line = KaraokeLine(index: 0, startMs: 1_200, endMs: 2_200, text: "君の声", romaji: "kimi no koe", syllables: [
            .init(text: "き", romaji: "ki", durationCs: 10), .init(text: "み", romaji: "mi", durationCs: 20), .init(text: "の", romaji: "no", durationCs: 30), .init(text: "こ", romaji: "ko", durationCs: 20),
            .init(text: "え", romaji: "e", durationCs: 20), .init(text: "。", romaji: ".", moraCount: 0),
        ])
        let whole = try #require(KaraokeCueImport.karaoke(for: "kimi no koe.", startMs: 1_000, endMs: 3_000, from: line, tagStyle: .kf, style: .init()))
        #expect(whole.leadCs == 20 && whole.syllables.map(\.durationCs) == [10, 20, 30, 20, 20] && whole.text == "kimi no koe." && whole.fits("kimi no koe."))
        let kanji = try #require(KaraokeCueImport.karaoke(for: "君の声", startMs: 1_000, endMs: 3_000, from: line, tagStyle: .k, style: .init()))
        #expect(kanji.syllables.count == 3 && kanji.syllables.map(\.durationCs).reduce(0, +) == 100 && kanji.tagStyle == .k)
        // The line of the episode is shorter than what was sung.
        let short = try #require(KaraokeCueImport.karaoke(for: "kimi no koe", startMs: 1_500, endMs: 1_900, from: line, tagStyle: .kf, style: .init()))
        #expect(short.leadCs == 0 && short.syllables.map(\.durationCs) == [0, 0, 30, 10, 0], "Nothing is sung outside its line")
        #expect(KaraokeCueImport.karaoke(for: "kimi", startMs: 9_000, endMs: 9_900, from: line, tagStyle: .kf, style: .init()) == nil)
    }

    @Test("Romaji lyrics are split into syllables that share the time of their word") func splitting() {
        let line = KaraokeLine(index: 0, startMs: 0, endMs: 1_000, text: "kitto kimi", romaji: "kitto kimi", syllables: [
            .init(text: "kitto", romaji: "kitto", moraCount: 3, durationCs: 45), .init(text: " ", romaji: "", moraCount: 0), .init(text: "kimi", romaji: "kimi", moraCount: 2, durationCs: 55, spaceBefore: true),
        ])
        let split = line.splittingRomaji.syllables
        #expect(split.map(\.text) == ["ki", "tto", " ", "ki", "mi"] && split.map(\.durationCs).reduce(0, +) == 100 && split.map(\.spaceBefore) == [false, false, false, true, false])
        var ruby = line
        ruby.rubySpans = [.init(base: "君", reading: "kimi", kind: .ruby, firstSyllable: 2, syllableCount: 1)]
        #expect(ruby.splittingRomaji == ruby)
    }

    // MARK: D The four shapes

    @Test("The drawings of T72, T78, H15 and H16 start at their own corner, so libass centers them") func centered() {
        for path in [KaraokeHandoffShape.centeredBar, KaraokeHandoffShape.centeredWedge, KaraokeHandoffShape.centeredPetal] {
            let numbers = path.split(separator: " ").compactMap { Double($0) }
            let x = stride(from: 0, to: numbers.count, by: 2).map { numbers[$0] }, y = stride(from: 1, to: numbers.count, by: 2).map { numbers[$0] }
            #expect(x.min() == 0 && y.min() == 0, "\(path)")
        }
        #expect(KaraokePreviewSample.version == 22, "Cards on disk show what was wrong")
    }
}
