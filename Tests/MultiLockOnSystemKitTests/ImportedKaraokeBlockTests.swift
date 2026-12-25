import Foundation
import Testing
@testable import MultiLockOnSystemKit

private func block(_ section: SongSection, of script: String = KaraokeFixture.complex) throws -> ImportedKaraokeBlock {
    try #require(ImportedKaraokeBlockEngine.collapse(script).blocks.first { $0.section == section })
}

private func applied(_ section: SongSection = .op) async throws -> ImportedKaraokeBlock { try await ImportedKaraokeBlockEngine.reapply(block(section)).block }

/// A song that has only the rows of its effect.
private func baked(_ section: SongSection = .op) async throws -> ImportedKaraokeBlock {
    let song = try await applied(section)
    let rows = song.effects.map(\.line)
    return try block(section, of: KaraokeFixture.script(events: [KaraokeFixture.plain[0]] + rows))
}

// MARK: - Source lines

@Suite("Karaoke source lines") struct KaraokeSourceLineTests {
    @Test("A line is written as it was read", arguments: [
        #"{\kf40}{\kf26}Wa{\kf30}ra {\kf24}u{\kf0}"#, #"{\k40}{\ko26}Wa{\k30}ra{\k0}"#, #"{\kf40}{\kf56}雲|くも{\kf24}を{\kf60}叩|<たた{\kf10}#|x{\kf30}い"#,
        #"{\kf20\-spark}ta{\kf20}ta"#, #"{\an8}{\k20}a{note}b{\k30}c"#, #"{\k5\t(0,100,\k9)}e{\k5}f"#, "no karaoke", "", #"{\k10}a\Nb"#,
    ])
    func roundTrip(_ text: String) {
        #expect(CueKaraoke(sourceText: text).sourceText == text)
    }

    @Test("Empty syllables at both ends keep their times and tags") func emptyEnds() {
        let karaoke = CueKaraoke(sourceText: #"{\kf40}{\kf26}Wa{\kf30}ra{\ko12}"#)
        #expect(karaoke.syllables.map(\.text) == ["", "Wa", "ra", ""])
        #expect(karaoke.syllables.map(\.durationCs) == [40, 26, 30, 12])
        #expect(karaoke.tagStyle == .kf)
        #expect(karaoke.syllables.map(\.tagStyle) == [nil, nil, nil, .ko])
        #expect(karaoke.text == "Wara")
        #expect(CueKaraoke(rawValue: karaoke.rawValue) == karaoke)
        #expect(karaoke.assText(leadCs: 0) { $0 } == #"{\kf40}{\kf26}Wa{\kf30}ra{\ko12}"#)
    }

    @Test("Furigana is not part of the lyric") func furigana() {
        let karaoke = CueKaraoke(sourceText: #"{\kf56}雲|くも {\kf24}を{\k9}#|！x"#)
        #expect(karaoke.text == "雲 を")
        #expect(karaoke.syllables.map(\.furigana) == ["くも", nil, "！x"])
        #expect(karaoke.syllables.map(\.joinsLast) == [nil, nil, true])
    }

    @Test("Karaoke of the app is stored as before") func storage() {
        let karaoke = CueKaraoke(leadCs: 5, syllables: [.init(text: "a", durationCs: 10)])
        for name in ["tagStyle\":null", "furigana", "joinsLast", "overrides", "leadTags"] { #expect(!karaoke.rawValue.contains(name)) }
        #expect(karaoke.sourceText == #"{\k5}{\kf10}a"#)
    }

    @Test("Letters of the app that mean something to karaskel don't in a source line") func marks() {
        let karaoke = CueKaraoke(syllables: [.init(text: "a|b", durationCs: 10), .init(text: "#1", durationCs: 10), .init(text: "{x}", durationCs: 10)])
        let again = CueKaraoke(sourceText: karaoke.sourceText)
        #expect(again.syllables.count == 3)
        #expect(again.syllables.allSatisfy { $0.furigana == nil && $0.joinsLast == nil && $0.overrides == nil })
        #expect(again.durationCs == 30)
    }

    @Test("An edited lyric keeps the times", arguments: [
        ("Kumo wo tataita", #"{\kf40}{\kf26}Ku{\kf30}mo {\kf24}wo {\kf20\-spark}ta{\kf20}ta{\kf30}i{\kf40}ta{\kf0}"#),
        ("Kumo ga tataite", #"{\kf40}{\kf26}Ku{\kf30}mo {\kf24}ga {\kf20\-spark}ta{\kf20}ta{\kf30}i{\kf40}te{\kf0}"#),
        ("Sora wo tataite", #"{\kf40}{\kf26}So{\kf30}ra {\kf24}wo {\kf20\-spark}ta{\kf20}ta{\kf30}i{\kf40}te{\kf0}"#),
        ("Kumo wo tataite!", #"{\kf40}{\kf26}Ku{\kf30}mo {\kf24}wo {\kf20\-spark}ta{\kf20}ta{\kf30}i{\kf40}te!{\kf0}"#),
        // More syllables divide the time of an old one, and fewer add theirs up.
        ("Kokoro wo tataite", #"{\kf40}{\kf13}Ko{\kf13}ko{\kf30}ro {\kf24}wo {\kf20\-spark}ta{\kf20}ta{\kf30}i{\kf40}te{\kf0}"#),
        ("Kumo wo naku", #"{\kf40}{\kf26}Ku{\kf30}mo {\kf24}wo {\kf40\-spark}na{\kf70}ku{\kf0}"#),
        // A new word shares the time before it, and a word that goes leaves a pause.
        ("Kumo wo tataite yo", #"{\kf40}{\kf26}Ku{\kf30}mo {\kf24}wo {\kf20\-spark}ta{\kf20}ta{\kf30}i{\kf20}te {\kf20}yo{\kf0}"#),
        ("Kumo tataite", #"{\kf40}{\kf26}Ku{\kf30}mo {\kf24}{\kf20\-spark}ta{\kf20}ta{\kf30}i{\kf40}te{\kf0}"#),
    ])
    func edits(text: String, expected: String) {
        var karaoke = CueKaraoke(sourceText: #"{\kf40}{\kf26}Ku{\kf30}mo {\kf24}wo {\kf20\-spark}ta{\kf20}ta{\kf30}i{\kf40}te{\kf0}"#)
        karaoke.setText(text)
        #expect(karaoke.sourceText == expected)
        #expect(karaoke.text == text)
        #expect(karaoke.durationCs == 230)
    }

    @Test("A corrected kanji keeps its reading, and kana needs none") func editedFurigana() {
        var karaoke = CueKaraoke(sourceText: #"{\kf56}雲|くも{\kf24}を{\kf60}叩|たた{\kf30}く"#)
        karaoke.setText("曇を叩く")
        #expect(karaoke.sourceText == #"{\kf56}曇|くも{\kf24}を{\kf60}叩|たた{\kf30}く"#)
        karaoke.setText("くもを叩く")
        #expect(karaoke.sourceText == #"{\kf56}くも{\kf24}を{\kf60}叩|たた{\kf30}く"#)
    }

    @Test("Any edit gives its text and keeps the length of the line") func anyEdit() {
        let lines = [#"{\kf40}{\kf26}Ku{\kf30}mo {\kf24}wo {\kf20}ta{\kf20}ta{\kf30}i{\kf40}te{\kf0}"#, #"{\k10}雲|くも{\k20}を {\k30}叩|たた{\k5}#{\k40}く"#]
        var random = SystemRandomNumberGenerator()
        let letters = Array("kumo wa雲をく っ!'")
        for line in lines {
            for _ in 0..<400 {
                var karaoke = CueKaraoke(sourceText: line), text = Array(karaoke.text)
                for _ in 0..<Int.random(in: 1...4, using: &random) {
                    let place = Int.random(in: 0...text.count, using: &random)
                    if Bool.random(using: &random), place < text.count { text.remove(at: place) } else { text.insert(letters.randomElement(using: &random) ?? "a", at: place) }
                }
                let new = String(text), length = karaoke.durationCs
                karaoke.setText(new)
                #expect(karaoke.text == new, "\(line) → \(new)")
                #expect(karaoke.durationCs == length, "\(line) → \(new)")
            }
        }
    }

    @Test("New words go where they are written", arguments: [
        ("Ima Kumo wo", #"{\k40}{\k8}I{\k9}ma {\k9}Ku{\k30}mo {\k24}wo"#), ("Kumoく wo", #"{\k40}{\k26}Ku{\k15}mo{\k15}く {\k24}wo"#),
        ("(Kumo wo)", #"{\k40}{\k26}(Ku{\k30}mo {\k24}wo)"#), ("Kumo wo ", #"{\k40}{\k26}Ku{\k30}mo {\k24}wo "#), ("Kumo", #"{\k40}{\k26}Ku{\k30}mo{\k24}"#),
    ])
    func newWords(text: String, expected: String) {
        var karaoke = CueKaraoke(sourceText: #"{\k40}{\k26}Ku{\k30}mo {\k24}wo"#)
        karaoke.setText(text)
        #expect(karaoke.sourceText == expected)
    }

    @Test("A pause can get a text") func pause() {
        var karaoke = CueKaraoke(sourceText: #"{\k40}{\k60}"#)
        karaoke.setText("sora")
        #expect(karaoke.sourceText == #"{\k40}{\k30}so{\k30}ra"#)
    }

    @Test("A line moves without its syllables") func times() {
        var line = ImportedKaraokeLine(event: .init(isComment: true, startMs: 1_000, endMs: 2_000, style: "OP", effect: "karaoke", text: #"{\kf40}{\kf26}Wa{\kf30}ra"#))
        line.setTimes(startMs: 900, endMs: 2_100)
        #expect(line.event.text == #"{\kf50}{\kf26}Wa{\kf30}ra"#)
        line.setTimes(startMs: 1_100, endMs: 2_100)
        #expect(line.event.text == #"{\kf30}{\kf26}Wa{\kf30}ra"#)
        #expect(line.startMs == 1_100 && line.endMs == 2_100)
    }

    @Test("A line with syllables without text can be split") func split() throws {
        let karaoke = CueKaraoke(sourceText: #"{\kf40}{\kf30}Ku{\kf30}mo {\kf30}wa{\kf0}"#)
        let halves = try #require(karaoke.split(atMs: 1_000))
        #expect(halves.first.text == "Kumo")
        #expect(halves.second.text == "wa")
        #expect(karaoke.split(atMs: 300) == nil)
    }
}

// MARK: - Import

@Suite("Imported karaoke") struct ImportedKaraokeCollapseTests {
    @Test("A script is divided into its songs, and only their lyrics are lines") func songs() throws {
        let result = ImportedKaraokeBlockEngine.collapse(KaraokeFixture.complex)
        #expect(result.blocks.map(\.name) == ["OP", "ED"])
        #expect(result.blocks.map(\.section) == [.op, .ed])
        #expect(result.blocks[0].lines.map(\.text) == ["Kumo wo tataite", "neko ga warau", "雲を叩いて"])
        #expect(result.blocks[1].lines.map(\.text) == ["ame dama"])
        #expect(result.blocks.map(\.effects.count) == [2, 1])
        #expect(result.blocks[0].templates.map(\.line) == KaraokeFixture.templates)
        // Code for the whole script is in every song that needs it.
        #expect(Array(result.blocks[1].templates.map(\.line).suffix(2)) == KaraokeFixture.endingTemplates)
        #expect(result.blocks[1].templates.prefix(3).map(\.effect) == ["code once", "code once all", "code syl all"])
        #expect(result.blocks.allSatisfy { $0.canReapply && !$0.needsReapply })
        #expect(result.blocks[0].playResX == 1_280 && result.blocks[0].playResY == 720)
    }

    @Test("What is no karaoke stays in the script") func remainder() {
        let result = ImportedKaraokeBlockEngine.collapse(KaraokeFixture.complex)
        #expect(result.remainder == KaraokeFixture.script(events: KaraokeFixture.plain))
        let plain = KaraokeFixture.script(events: KaraokeFixture.plain)
        #expect(ImportedKaraokeBlockEngine.collapse(plain) == .init(blocks: [], remainder: plain))
        #expect(ImportedKaraokeBlockEngine.collapse("") == .init(blocks: [], remainder: ""))
    }

    @Test("Line ends, a BOM and another order of the columns don't matter") func formats() throws {
        let windows = "\u{FEFF}" + KaraokeFixture.complex.replacing("\n", with: "\r\n")
        func lines(_ script: String) -> [KaraokeScriptEvent] { ImportedKaraokeBlockEngine.collapse(script).blocks.flatMap { $0.lines.map(\.event) } }
        #expect(lines(windows) == lines(KaraokeFixture.complex))
        let other = """
            [Events]
            Format: Start, End, Layer, Style, Effect, Text
            Comment: 0:00:01.00,0:00:02.00,3,OP,karaoke,{\\k10}a, b
            """
        let line = try #require(ImportedKaraokeBlockEngine.collapse(other).blocks.first?.lines.first)
        #expect(line.event.line == #"Comment: 3,0:00:01.00,0:00:02.00,OP,,,,,karaoke,{\k10}a, b"#)
    }

    @Test("Lines that a template was never applied to are lyrics too") func unapplied() throws {
        let line = KaraokeFixture.romaji[0].replacing("Comment:", with: "Dialogue:").replacing(",karaoke,", with: ",,")
        let song = try block(.op, of: KaraokeFixture.script(events: KaraokeFixture.templates + [line, KaraokeFixture.plain[0]]))
        #expect(song.lines.map(\.event.line) == [line])
        #expect(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.script(events: [line])).blocks.isEmpty)
    }

    @Test("Songs without a name are divided at long pauses", arguments: [(20_000, 1), (90_000, 2)])
    func pauses(gap: Int, count: Int) {
        let lines = [0, 5_000, 5_000 + gap].map { KaraokeScriptEvent(isComment: true, startMs: $0, endMs: $0 + 2_000, style: "Lyrics", effect: "karaoke", text: "a").line }
        let result = ImportedKaraokeBlockEngine.collapse(KaraokeFixture.script(events: lines))
        #expect(result.blocks.map(\.name) == Array(["Song", "Song (2)"].prefix(count)))
    }

    @Test("Names of styles", arguments: [
        ("OP Romaji", "OP"), ("OP2-Kanji", "OP 2"), ("opening_1", "OP 1"), ("ED", "ED"), ("EndingEnglish", "ED"), ("KaraokeED3", "ED 3"), ("Insert Song", "Insert Song"),
        ("Romaji", nil), ("Stop", nil), ("Edge", nil), ("Red", nil), ("OP Romaji-furigana", "OP"),
    ] as [(String, String?)])
    func names(style: String, song: String?) {
        #expect(KaraokeSongKey(style: style)?.name == song)
    }

    @Test("A script goes back together without a loss") func script() throws {
        let song = try block(.op)
        let again = try block(.op, of: ImportedKaraokeBlockEngine.script(of: song))
        #expect(again.templates == song.templates)
        #expect(again.lines.map(\.event) == song.lines.map(\.event))
        #expect(again.effects == song.effects)
        #expect(again.styles == song.styles)
        #expect(again.scriptInfo == song.scriptInfo)
    }
}

// MARK: - Apply

@Suite("Karaoke templates of imported songs") struct ImportedKaraokeReapplyTests {
    @Test("Only the rows of the song are made anew") func reapply() async throws {
        let result = ImportedKaraokeBlockEngine.collapse(KaraokeFixture.complex)
        let done = try await ImportedKaraokeBlockEngine.reapply(result.blocks[0])
        #expect(done.block.templates == result.blocks[0].templates)
        #expect(done.block.lines == result.blocks[0].lines)
        #expect(!done.block.effects.contains { $0.text.contains("Old") || !$0.isGenerated })
        #expect(done.notes.isEmpty)
        // Heart shapes for the 13 sung syllables, and a dot for the syllables from \-spark to \-none
        #expect(done.block.layers.map(\.rowCount) == [30, 13, 3, 39, 2])
        #expect(done.block.layers.map(\.layer.isDrawing) == [false, false, false, true, true])
        #expect(done.block.effects.filter { $0.layer == 6 }.map(\.startMs) == [11_200, 11_400])
        // Applying it twice gives the same, also what is random.
        #expect(try await ImportedKaraokeBlockEngine.reapply(done.block).block == done.block)
    }

    @Test("An edited lyric changes its syllables and nothing else") func edit() async throws {
        let old = try await applied()
        var song = old
        song.lines[0].text = "Sora wo tataite"
        #expect(song.needsReapply)
        #expect(song.lines[0].event.text == #"{\kf40}{\kf26}So{\kf30}ra {\kf24}wo {\kf20\-spark}ta{\kf20}ta{\kf30\-none}i{\kf40}te{\kf0}"#)
        let new = try await ImportedKaraokeBlockEngine.reapply(song).block
        #expect(!new.needsReapply)
        func sung(_ song: ImportedKaraokeBlock) -> [KaraokeScriptEvent] { song.effects.filter { $0.layer == 2 } }
        #expect(sung(new).prefix(2).map { String($0.text.suffix(3)) } == ["}So", "ra "])
        #expect(sung(new).map(\.startMs) == sung(old).map(\.startMs))
        #expect(sung(new).map(\.endMs) == sung(old).map(\.endMs))
        // The second line and the kanji line are as before, except for what is random.
        #expect(sung(new).dropFirst(7) == sung(old).dropFirst(7))
        #expect(new.effects.filter { $0.layer == 3 } == old.effects.filter { $0.layer == 3 })
        // The styling of the old rows is that of the new ones.
        func tags(_ row: KaraokeScriptEvent) -> String { String(row.text.replacing(/\\pos\([^)]*\)/, with: "").prefix { $0 != "}" }) }
        #expect(Set(new.effects.map(tags)) == Set(old.effects.map(tags)))
    }

    @Test("The empty syllable at the start moves the first one") func lead() async throws {
        var song = try block(.op)
        let first = try await ImportedKaraokeBlockEngine.reapply(song).block.effects.first { $0.layer == 2 }
        #expect(first?.startMs == 10_400)
        song.lines[0].karaoke.syllables[0].durationCs = 60
        #expect(song.lines[0].event.text.hasPrefix(#"{\kf60}{\kf26}Ku"#))
        let later = try await ImportedKaraokeBlockEngine.reapply(song).block.effects.first { $0.layer == 2 }
        #expect(later?.startMs == 10_600)
    }

    @Test("Furigana rows bring their style along") func furigana() async throws {
        let song = try await applied()
        #expect(song.effects.filter { $0.style == "OP Kanji-furigana" }.map { String($0.text.suffix(2)) } == ["くも", "たた"])
        #expect(song.styles.last?.hasPrefix("Style: OP Kanji-furigana,Hiragino Sans,20,") == true)
        #expect(!song.styles.contains { $0.contains("OP Romaji-furigana") })
    }

    @Test("Missing fonts are named before and after") func missingFonts() async throws {
        var song = try block(.op)
        song.styles = song.styles.map { $0.replacing("Arial,40", with: "No Such Font,40") }
        #expect(ImportedKaraokeBlockEngine.missingFonts(of: song) == ["No Such Font"])
        #expect(try await ImportedKaraokeBlockEngine.reapply(song).missingFonts == ["No Such Font"])
    }

    @Test("A song keeps its rows when nothing can be made") func errors() async throws {
        var song = try block(.op)
        song.templates = song.templates.filter(\.isCode)
        await #expect(throws: ImportedKaraokeError.self) { try await ImportedKaraokeBlockEngine.reapply(song) }
        song.templates = []
        await #expect(throws: ImportedKaraokeError.noTemplates) { try await ImportedKaraokeBlockEngine.reapply(song) }
        song = try block(.op)
        song.lines = []
        await #expect(throws: ImportedKaraokeError.noLines) { try await ImportedKaraokeBlockEngine.reapply(song) }
        song = try block(.op)
        song.templates[3].text = "while syl.duration > 0 do end"
        await #expect(throws: KaraokeLuaError.outOfTime(seconds: 0.2)) {
            try await ImportedKaraokeBlockEngine.reapply(song, limits: .init(time: .milliseconds(200)))
        }
    }

    @Test("Lines of the first import become comments, as in Aegisub") func sources() async throws {
        let line = KaraokeFixture.romaji[1].replacing("Comment:", with: "Dialogue:").replacing(",karaoke,", with: ",,")
        let song = try block(.op, of: KaraokeFixture.script(events: KaraokeFixture.templates + [line]))
        #expect(try await ImportedKaraokeBlockEngine.reapply(song).block.lines.map(\.event.line) == [KaraokeFixture.romaji[1]])
    }
}

// MARK: - Finished effects

@Suite("Karaoke without its templates") struct BakedKaraokeTests {
    @Test("The rows alone are a song") func rows() async throws {
        let song = try await baked()
        #expect(!song.canReapply)
        #expect(song.lines.isEmpty && song.templates.isEmpty)
        #expect(try await song.effects == applied().effects)
        await #expect(throws: ImportedKaraokeError.noTemplates) { try await ImportedKaraokeBlockEngine.reapply(song) }
    }

    @Test("All rows move together, but not to before the start", arguments: [(1_500, 1_500), (-2_000, -2_000), (-60_000, -9_800)])
    func shift(by delta: Int, expected: Int) async throws {
        let song = try await baked()
        var moved = song
        #expect(moved.startMs == 9_800)
        let distance = moved.shift(byMs: delta)
        #expect(distance == expected)
        #expect(moved.effects.map(\.startMs) == song.effects.map { $0.startMs + expected })
        #expect(moved.effects.map(\.endMs) == song.effects.map { $0.endMs + expected })
        #expect(moved.effects.map(\.text) == song.effects.map(\.text))
    }

    @Test("A moved song with templates needs no new rows") func shiftTemplated() async throws {
        var song = try await applied()
        song.shift(byMs: 500)
        #expect(!song.needsReapply)
        #expect(song.lines[0].startMs == 10_500)
        let again = try await ImportedKaraokeBlockEngine.reapply(song).block
        #expect(again.effects == song.effects)
    }

    @Test("Shapes can be muted or deleted without the text") func layers() async throws {
        var song = try await baked()
        let hearts = ImportedKaraokeLayer(number: 5, isDrawing: true), all = song.effects.count
        song.setMuted(true, layer: hearts)
        #expect(song.layers.filter(\.isMuted).map(\.layer) == [hearts])
        #expect(song.effects.count == all)
        #expect(song.shownEffects.count == all - 39)
        #expect(!ImportedKaraokeBlockEngine.script(of: song).contains(#"\p1"#))
        song.setMuted(false, layer: hearts)
        #expect(song.shownEffects.count == all)
        song.deleteLayer(hearts)
        #expect(song.effects.count == all - 39)
        #expect(!song.layers.contains { $0.layer == hearts })
    }

    @Test("Only `\\p1` and above is a shape", arguments: [
        (#"{\p1}m 0 0"#, true), (#"{\an5\pos(10,20)\p3}m 0 0"#, true), (#"{\pos(10,20)}a"#, false), (#"{\p0}a"#, false), (#"{\pbo4}a"#, false), (#"\p1"#, false), ("p1", false),
    ])
    func drawings(text: String, expected: Bool) {
        #expect(KaraokeScriptEvent(startMs: 0, endMs: 1, style: "", text: text).isDrawing == expected)
    }

    @Test("Lyrics are read back from the rows") func reconstruct() async throws {
        let lines = try await baked().reconstructEditableLyrics()
        #expect(lines.map(\.text) == ["Kumo wo tataite", "雲を叩いて", "neko ga warau"])
        // From 200 ms before the line until 200 ms after it, as the rows are
        #expect(lines.map(\.startMs) == [9_800, 10_000, 13_800])
        #expect(lines.map(\.endMs) == [13_200, 13_000, 16_200])
        #expect(lines[0].karaoke?.sourceText == #"{\k60}{\kf26}Ku{\kf30}mo {\kf24}wo {\kf20}ta{\kf20}ta{\kf30}i{\kf40}te"#)
        #expect(lines[1].karaoke == nil)
        #expect(lines[2].karaoke?.sourceText == #"{\k20}{\kf20}ne{\kf25}ko {\kf15}ga {\kf40}wa{\kf30}ra{\kf50}u"#)
        let ending = try await baked(.ed).reconstructEditableLyrics()
        #expect(ending.map(\.text) == ["ame dama"])
        #expect(ending[0].karaoke?.sourceText == #"{\k10}{\k50}a{\k50}me {\k50}da{\k50}ma"#)
    }

    @Test("The same words twice in a row are two lines") func repeated() async throws {
        let words = #"{\kf40}{\kf26}Ku{\kf30}mo {\kf24}wo {\kf20}ta{\kf20}ta{\kf30}i{\kf40}te"#
        let lines = [10_000, 13_000, 16_000].map { KaraokeScriptEvent(isComment: true, startMs: $0, endMs: $0 + 2_900, style: "OP Romaji", effect: "karaoke", text: words).line }
        let song = try await ImportedKaraokeBlockEngine.reapply(block(.op, of: KaraokeFixture.script(events: KaraokeFixture.templates + lines))).block
        let read = song.reconstructEditableLyrics()
        #expect(read.map(\.text) == Array(repeating: "Kumo wo tataite", count: 3))
        #expect(read.map(\.startMs) == [9_800, 12_800, 15_800])
        #expect(Set(read.compactMap(\.karaoke?.sourceText)).count == 1)
    }

    @Test("Stacked layers, symbols and moving rows give one clean line") func layered() {
        func row(_ layer: Int, _ start: Int, _ end: Int, _ text: String) -> KaraokeScriptEvent {
            .init(layer: layer, startMs: start, endMs: end, style: "OP Romaji", effect: "fx", text: text)
        }
        let song = ImportedKaraokeBlock(
            name: "OP", scriptInfo: ["PlayResX: 1280", "PlayResY: 720"], styles: KaraokeFixture.styles.split(separator: "\n").dropFirst(2).map(String.init),
            effects: [
                row(0, 0, 2_000, #"{\an5\pos(600,100)\blur8}ame"#), row(1, 0, 2_000, #"{\an5\pos(600,100)}ame"#), row(2, 500, 900, #"{\an5\pos(601,100)\t(\fscx120)}ame"#),
                row(1, 0, 2_000, #"{\an5\move(700,60,720,100,0,300)}ame"#), row(2, 900, 1_300, #"{\an5\pos(720,100)}ame"#),
                row(3, 0, 2_000, #"{\an5\pos(650,100)}★"#), row(3, 0, 2_000, #"{\an5\pos(650,100)}♪ "#), row(4, 0, 2_000, #"{\an5\pos(600,100)\p1}m 0 0 l 9 9"#),
            ]
        )
        let lines = song.reconstructEditableLyrics()
        #expect(lines.map(\.text) == ["ame ame"])
        #expect(lines[0].karaoke?.sourceText == #"{\k50}{\kf40}ame {\kf40}ame"#)
    }

    @Test("Lyrics that were read can get another effect") func adopt() async throws {
        var song = try await baked()
        let hasLines = song.adoptReconstructedLyrics()
        #expect(hasLines)
        #expect(song.lines.count == 3)
        #expect(song.lines.allSatisfy { $0.event.isKaraokeSource })
        song.setTemplates(.starburstPop, primaryHex: "#FF0000", accentHex: "#00FF00")
        #expect(song.canReapply && song.needsReapply)
        let new = try await ImportedKaraokeBlockEngine.reapply(song).block
        #expect(new.effects.contains { $0.isDrawing && $0.text.contains("&H00FF00&") })
        #expect(new.effects.contains { $0.style == "OP Kanji" && $0.text.hasSuffix("雲を叩いて") })
    }
}

// MARK: - Colors

@Suite("Colors of karaoke effects") struct ImportedKaraokeColorTests {
    @Test("The colors of a template in their order") func swatches() throws {
        #expect(try block(.op).swatches == [.init(hex: "#40FFC8", count: 2), .init(hex: "#FFA060", count: 3)])
        // Code of the opening is there for the ending too, but its colors are not.
        #expect(try block(.ed).swatches.isEmpty)
    }

    @Test("Two colors trade places, and all else stays") func replace() async throws {
        var song = try block(.op)
        song.replaceColors(["#40FFC8": "#FFA060", "#ffa060": "40ffc8"])
        #expect(song.needsReapply)
        #expect(song.swatches == [.init(hex: "#FFA060", count: 2), .init(hex: "#40FFC8", count: 3)])
        let swap = ["&HC8FF40&": "&H60A0FF&", "&H60A0FF&": "&HC8FF40&"]
        let expected = try block(.op).templates.map { template in template.text.replacing(/&H[0-9A-F]{6}&/) { swap[String($0.output)] ?? "" } }
        #expect(song.templates.map(\.text) == expected)
        #expect(try await ImportedKaraokeBlockEngine.reapply(song).block.effects.contains { $0.layer == 2 && $0.text.contains("&H60A0FF&") })
    }

    @Test("Every way to write a color, but no alpha") func ways() {
        let row = KaraokeScriptEvent(startMs: 0, endMs: 9, style: "OP", effect: "fx", text: #"{\c&H112233&\3c&h112233\4c&H80112233&\1a&HFF&\2c&H1122334&}&H112233&"#)
        var song = ImportedKaraokeBlock(name: "", scriptInfo: [], styles: [], effects: [row])
        #expect(song.swatches == [.init(hex: "#332211", count: 4)])
        song.replaceColors(["#332211": "#ABCDEF"])
        #expect(song.effects[0].text == #"{\c&HEFCDAB&\3c&hEFCDAB\4c&H80EFCDAB&\1a&HFF&\2c&H1122334&}&HEFCDAB&"#)
        let same = song
        song.replaceColors(["#000000": "#FFFFFF", "nonsense": "#FFFFFF", "#ABCDEF": "?"])
        #expect(song == same)
    }
}

// MARK: - Effects of the app

@Suite("Karaoke effects of the app") struct KaraokeTemplatePresetTests {
    private static let syllables: [CueKaraoke.Syllable] = [
        .init(text: "ku", durationCs: 30), .init(text: "mo ", durationCs: 40), .init(text: "wo\n", durationCs: 30), .init(text: "ta", durationCs: 0), .init(text: "ta#", durationCs: 90),
    ]

    private func cue(_ start: Int = 1_000, zone: ZoneKind = .bottom, style: KaraokeStyle = KaraokeStyle()) -> ExportableSubtitleCue {
        .init(index: 1, startMs: start, endMs: start + 3_000, zone: zone, text: "kumo wo\ntata#", speakerLabel: "A,B", karaoke: CueKaraoke(leadCs: 30, syllables: Self.syllables, style: style))
    }

    private func song(_ preset: KaraokeTemplatePreset, _ cues: [ExportableSubtitleCue], width: Int = 1_920, height: Int = 1_080) throws -> ImportedKaraokeBlock {
        try #require(ImportedKaraokeBlock(cues: cues, preset: preset, primaryHex: "#5EC8FF", accentHex: "#FFD75E", section: .op, options: .init(videoWidth: width, videoHeight: height)))
    }

    @Test("Each one draws shapes in the accent color around the whole text", arguments: KaraokeTemplatePreset.allCases)
    func effect(_ preset: KaraokeTemplatePreset) async throws {
        let result = try await ImportedKaraokeBlockEngine.reapply(song(preset, [cue(), cue(5_000)]))
        #expect(result.notes.isEmpty && result.missingFonts.isEmpty)
        let rows = result.block.effects, shapes = rows.filter(\.isDrawing), texts = rows.filter { !$0.isDrawing }
        #expect(shapes.count >= 16)
        #expect(shapes.allSatisfy { $0.text.hasSuffix(" 0") || $0.text.hasSuffix(" 18") || $0.text.hasSuffix(" 7") || $0.text.hasSuffix(" 8") })
        #expect(shapes.contains { $0.text.contains(#"\1c&H5ED7FF&"#) })
        #expect(texts.allSatisfy { $0.text.contains("&HFFC85E&") })
        // Every letter shows, also the syllable without time.
        func letters(from start: Int) -> [Character] {
            ASSTextLexer.visibleLines(texts.filter { ($0.startMs / 5_000) == start / 5_000 }.map(\.text).joined()).joined().filter { !$0.isWhitespace }.sorted()
        }
        #expect(letters(from: 1_000) == "kumowotata#".sorted())
        #expect(letters(from: 5_000) == "kumowotata#".sorted())
        // It lasts as long as the line, and a shape has at most 1.5 seconds more.
        #expect(rows.allSatisfy { $0.endMs > $0.startMs && $0.startMs >= 1_000 && $0.endMs <= 8_000 + 1_500 })
        #expect(texts.allSatisfy { [4_000, 8_000].contains($0.endMs) })
    }

    @Test("Shapes stay near the text and on the screen", arguments: KaraokeTemplatePreset.allCases, [720, 2_160])
    func geometry(_ preset: KaraokeTemplatePreset, height: Int) async throws {
        let width = height * 16 / 9, rows = try await ImportedKaraokeBlockEngine.reapply(song(preset, [cue()], width: width, height: height)).block.effects
        let scale = Double(height) / 1_080
        for row in rows where row.isDrawing {
            let move = try #require(row.text.firstMatch(of: /\\move\(([-\d.]+),([-\d.]+),([-\d.]+),([-\d.]+)\)/)).output
            let numbers = [move.1, move.2, move.3, move.4].compactMap { Double($0) }
            try #require(numbers.count == 4)
            for x in [numbers[0], numbers[2]] { #expect((700 * scale...1_220 * scale).contains(x)) }
            for y in [numbers[1], numbers[3]] { #expect((850 * scale...1_120 * scale).contains(y)) }
            let size = try #require(row.text.firstMatch(of: /\\fscx(\d+)/).flatMap { Double($0.output.1) })
            #expect((40 * scale...200 * scale).contains(size))
            // 19g: a star has 20 units, and a smaller one is only a dot in a 720p video.
            if preset == .sparkleTrail { #expect(size / 100 * 20 >= 12 * Double(height) / 720 - 0.5) }
        }
    }

    @Test("The colors can be changed without the template", arguments: KaraokeTemplatePreset.allCases)
    func colors(_ preset: KaraokeTemplatePreset) async throws {
        var song = try song(preset, [cue()])
        #expect(song.swatches == [.init(hex: "#5EC8FF", count: 1), .init(hex: "#FFD75E", count: 1)])
        song.replaceColors(["#FFD75E": "#FF0000"])
        let rows = try await ImportedKaraokeBlockEngine.reapply(song).block.effects
        #expect(rows.contains { $0.text.contains("&H0000FF&") })
        #expect(!rows.contains { $0.text.contains("&H5ED7FF&") })
    }

    @Test("Each look of a line is a style of the song, and a line at the top stays there") func styles() async throws {
        let gold = KaraokeStyle(name: "Gold", fontSize: 60, glowHex: "#FFFFFF", glowSize: 4)
        let song = try song(.sparkleTrail, [cue(), cue(5_000, zone: .top), cue(9_000, style: gold)])
        #expect(song.styles.compactMap { KaraokeScriptStyle(line: $0)?.name } == ["Karaoke Classic Fansub", "Karaoke Gold", "Karaoke Classic Fansub Top"])
        #expect(song.lines.map(\.event.style) == ["Karaoke Classic Fansub", "Karaoke Classic Fansub Top", "Karaoke Gold"])
        #expect(song.lines[0].event.line.hasPrefix("Comment: 0,0:00:01.00,0:00:04.00,Karaoke Classic Fansub,A B,0,0,0,karaoke,{\\k30}{\\kf30}ku{\\kf40}mo {\\kf30}wo {\\kf0}ta"))
        let rows = try await ImportedKaraokeBlockEngine.reapply(song).block.effects
        let heights = rows.filter { !$0.isDrawing }.compactMap { $0.text.firstMatch(of: /\\pos\([\d.]+,([\d.]+)\)/).flatMap { Double($0.output.1) } }
        #expect(heights.contains { $0 < 540 })
        #expect(heights.contains { $0 > 540 })
    }

    @Test("Lines without karaoke make no song") func nothing() {
        let plain = ExportableSubtitleCue(index: 1, startMs: 0, endMs: 1_000, text: "Soup.")
        #expect(ImportedKaraokeBlock(cues: [plain], preset: .sparkleTrail, primaryHex: "", accentHex: "") == nil)
    }
}

// MARK: - Export and storage

@Suite("Export of songs") struct ImportedKaraokeExportTests {
    private let soup = ExportableSubtitleCue(index: 1, startMs: 1_000, endMs: 3_000, text: "The soup, again?")

    private func events(_ script: String) -> [String] { script.split(separator: "\n").filter { $0.hasPrefix("Dialogue:") || $0.hasPrefix("Comment:") }.map(String.init) }

    @Test("Without songs the script is the same to the byte") func unchanged() {
        let karaoke = ExportableSubtitleCue(index: 2, startMs: 5_000, endMs: 7_000, text: "a b", karaoke: CueKaraoke(syllables: [.init(text: "a ", durationCs: 50), .init(text: "b", durationCs: 50)]))
        var options = SubtitleExportOptions(videoWidth: 1_280, videoHeight: 720, title: "Clouds")
        let before = ASSExporter.render([soup, karaoke], options: options)
        options.importedKaraoke = []
        #expect(ASSExporter.render([soup, karaoke], options: options) == before)
        #expect(before.contains("PlayResX: 1280\nPlayResY: 720\nLayoutResX: 1280\nLayoutResY: 720\n"))
        #expect(!before.contains(",fx,"))
    }

    @Test("Songs go after the dialogue with all of their lines") func export() async throws {
        let blocks = try await [applied(.op), applied(.ed)]
        var options = SubtitleExportOptions()
        options.importedKaraoke = blocks
        let script = ASSExporter.render([soup], options: options), lines = events(script)
        #expect(script.contains("PlayResX: 1280\nPlayResY: 720\n"))
        #expect(lines[0] == "Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,The soup, again?")
        // Code that both songs have is there once.
        let templates = KaraokeFixture.templates + KaraokeFixture.endingTemplates
        #expect(lines.filter { $0.contains(",code ") || $0.contains(",template ") } == templates)
        #expect(lines.filter { $0.contains(",fx,") }.count == blocks.reduce(0) { $0 + $1.effects.count })
        let again = ImportedKaraokeBlockEngine.collapse(script)
        #expect(again.blocks.map(\.name) == ["OP", "ED"])
        #expect(again.blocks[0].effects == blocks[0].effects)
        #expect(again.blocks[0].lines.map(\.event) == blocks[0].lines.map(\.event))
        #expect(events(again.remainder) == [lines[0]])
        #expect(script.contains("Style: OP Kanji-furigana,"))
        #expect(!script.contains("Style: Default,Arial,48"))
    }

    @Test("A lyric that a song shows is not there twice") func covered() async throws {
        var options = SubtitleExportOptions()
        options.importedKaraoke = [try await applied()]
        let lyric = ExportableSubtitleCue(index: 2, startMs: 10_010, endMs: 13_000, text: "Kumo wo  tataite", song: .init(section: .op, isKaraoke: true))
        let translation = ExportableSubtitleCue(index: 3, startMs: 10_000, endMs: 13_000, text: "Tapping the clouds", song: .init(section: .op))
        let elsewhere = ExportableSubtitleCue(index: 4, startMs: 90_000, endMs: 93_000, text: "Kumo wo tataite")
        let script = ASSExporter.render([soup, lyric, translation, elsewhere], options: options)
        let dialogue = events(script).filter { !$0.contains(",fx,") && $0.hasPrefix("Dialogue:") }
        #expect(dialogue.compactMap { $0.components(separatedBy: ",,").last } == ["The soup, again?", "Tapping the clouds", "Kumo wo tataite"])
        // Without rows nobody would see the lyric.
        options.importedKaraoke[0].effects = []
        #expect(ASSExporter.render([lyric], options: options).contains(",,Kumo wo  tataite"))
    }

    @Test("Styles of the same name get another one, also in tags") func styleNames() async throws {
        var song = try await applied(.ed)
        song.styles.removeAll { $0.hasPrefix("Style: Default,") }
        song.styles.append(#"Style: Default,Georgia,20,&H00FFFFFF,&H00FFFFFF,&H00000000,&H00000000,0,0,0,0,100,100,0,0,1,0,0,2,0,0,0,1"#)
        song.effects[0].text = #"{\rDefault\b1}a{\rDefault}b{\r}c"#
        song.effects.append(.init(startMs: 0, endMs: 1_000, style: "Default", effect: "fx", text: "d"))
        var options = SubtitleExportOptions()
        options.importedKaraoke = [song]
        let script = ASSExporter.render([soup], options: options)
        #expect(script.contains("Style: Default 2,Georgia,20,"))
        #expect(script.contains(#"{\rDefault 2\b1}a{\rDefault 2}b{\r}c"#))
        #expect(script.contains(",Default 2,,0,0,0,fx,d"))
        #expect(script.contains(",Default,,0,0,0,,The soup, again?"))
    }

    @Test("Muted layers stay out, and the offset of the export moves the rows") func mutedAndMoved() async throws {
        var song = try await applied()
        song.setMuted(true, layer: .init(number: 5, isDrawing: true))
        var options = SubtitleExportOptions()
        options.importedKaraoke = [song]
        options.assStyle.globalTimingOffsetMs = 1_000
        let script = ASSExporter.render([], options: options)
        #expect(!events(script).contains { $0.hasPrefix("Dialogue: 5,") })
        #expect(script.contains("Comment: 0,0:00:11.00,0:00:14.00,OP Romaji,Neko,0,0,0,karaoke,"))
        #expect(script.contains("Comment: 0,0:00:00.00,0:00:00.00,OP Romaji,,0,0,0,code once,"))
    }

    @Test("Songs of another size are named") func sizes() async throws {
        let song = try await applied()
        var large = song
        large.scriptInfo = ["PlayResX: 1920", "PlayResY: 1080"]
        #expect(ImportedKaraokeBlockEngine.otherSizes([song, large]) == [large])
        #expect(ImportedKaraokeBlockEngine.otherSizes([song, song]).isEmpty)
    }

    @Test("Projects and checkpoints keep the songs") func storage() async throws {
        var song = try await applied()
        song.setMuted(true, layer: .init(number: 5, isDrawing: true))
        let state = ZGMFXKaraokeState(rawLyrics: "", songStartMs: 0, songEndMs: 1, importedBlocks: [song])
        #expect(try JSONDecoder().decode(ZGMFXKaraokeState.self, from: JSONEncoder().encode(state)) == state)
        let checkpoint = EpisodeCheckpoint(name: "a", sourceKind: .extractionJob, episodeTitle: "b", cues: [], karaokeBlocks: [song])
        #expect(try JSONDecoder().decode(EpisodeCheckpoint.self, from: JSONEncoder().encode(checkpoint)).karaokeBlocks == [song])
        let snapshot = ProjectArchiveStateSnapshot(karaokeState: state)
        #expect(try JSONDecoder().decode(ProjectArchiveStateSnapshot.self, from: JSONEncoder().encode(snapshot)).karaokeState == state)
    }

    @Test("Older files and files of a newer version still open") func compatibility() throws {
        let state = ZGMFXKaraokeState(rawLyrics: "a", songStartMs: 0, songEndMs: 1), data = try JSONEncoder().encode(state)
        #expect(!String(decoding: data, as: UTF8.self).contains("importedBlocks"))
        #expect(try JSONDecoder().decode(ZGMFXKaraokeState.self, from: data).importedBlocks == nil)
        let checkpoint = EpisodeCheckpoint(name: "a", sourceKind: .extractionJob, episodeTitle: "b", cues: [])
        #expect(try !String(decoding: JSONEncoder().encode(checkpoint), as: UTF8.self).contains("karaokeBlocks"))
        let strange = #"{"id":"6F1B2C3D-0000-4000-8000-000000000001","name":"OP","section":"middle","lines":7,"effects":["Dialogue: 0,0:00:01.00,0:00:02.00,OP,,0,0,0,fx,a, b"],"new":true}"#
        let block = try JSONDecoder().decode(ImportedKaraokeBlock.self, from: Data(strange.utf8))
        #expect(block.name == "OP" && block.section == .none && block.lines.isEmpty)
        #expect(block.effects.map(\.text) == ["a, b"])
    }
}
