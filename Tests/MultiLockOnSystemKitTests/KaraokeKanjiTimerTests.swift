import CoreGraphics
import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// All words are everyday ones, put together for these tests (CC0 1.0).
private func timer(_ source: String, _ text: String) -> KaraokeKanjiTimer { KaraokeKanjiTimer(source: CueKaraoke(sourceText: source), text: text) }

@Suite("Kanji Timer") struct KaraokeKanjiTimerTests {
    // MARK: Suggestions

    @Test("Kana between the kanji say how far their readings go", arguments: [
        (#"{\k5}a{\k10}shi{\k5}ta"#, "明日", ["明日=あした"]),
        (#"{\k20}so{\k20}ra {\k20}ni {\k20}sa{\k20}ku {\k20}ha{\k20}na"#, "空に咲く花", ["空=そら", "に=に", "咲=さ", "く=く", "花=はな"]),
        (#"{\k20}ka{\k20}ze {\k20}no {\k20}mi{\k20}chi"#, "風の道", ["風=かぜ", "の=の", "道=みち"]),
        (#"{\k20}ta{\k20}be{\k20}te {\k20}ne{\k20}mu{\k20}ru"#, "食べて、眠る。", ["食=た", "べ=べ", "て、=て", "眠=ねむ", "る。=る"]),
        (#"{\k20}そ{\k20}ら{\k20}へ"#, "空へ", ["空=そら", "へ=へ"]),
    ])
    func suggestions(_ source: String, _ text: String, _ expected: [String]) {
        var timer = timer(source, text)
        timer.linkSuggestions()
        #expect(timer.isComplete && timer.links.map { "\(timer.text(of: $0))=\(timer.reading(of: $0))" } == expected)
    }

    // MARK: Keys

    @Test("Arrows choose, Return links, and Backspace takes back") func keys() throws {
        var timer = timer(#"{\k5}a{\k10}shi{\k5}ta {\k7}no"#, "明日の")
        #expect(timer.pending == .init(letters: 0..<2, syllables: 0..<3), "It starts with a suggestion")
        timer.takeSyllables(-1)
        #expect(timer.syllableCount == 2)
        timer.takeSyllables(-5)
        #expect(timer.syllableCount == 1, "Never none")
        timer.takeSyllables(9)
        #expect(timer.syllableCount == 4, "And never more than there are")
        timer.takeSyllables(-1)
        timer.takeLetters(-1)
        #expect(timer.letterCount == 1)
        timer.takeLetters(1)
        #expect(timer.pending == .init(letters: 0..<2, syllables: 0..<3) && !timer.isComplete)
        #expect(timer.link() && timer.pending == .init(letters: 2..<3, syllables: 3..<4))
        let one = timer
        #expect(timer.link() && timer.isComplete && timer.pending == nil && !timer.link())
        timer.unlink()
        #expect(timer == one)
        timer.unlink()
        timer.unlink()
        #expect(timer.links.isEmpty && timer.pending == .init(letters: 0..<2, syllables: 0..<3))
    }

    @Test("Marks go along with the letter before them") func marks() {
        var timer = timer(#"{\k5}a{\k5}me{\k5}yo"#, "雨…、夜")
        timer.unlink()
        while timer.letterCount > 1 { timer.takeLetters(-1) }
        timer.takeLetters(1)
        #expect(timer.letterCount == 4 || timer.letterCount == 3, "Not only a part of the marks")
        #expect(!timer.letters[..<timer.letterCount].isEmpty)
    }

    @Test("Nothing to link is no crash", arguments: [("", ""), (#"{\k5}a"#, ""), ("", "空"), (#"{\k5}{\k5} "#, "空"), (#"{\k5}a"#, "……")])
    func empty(_ source: String, _ text: String) {
        var timer = timer(source, text)
        timer.takeSyllables(1)
        timer.takeLetters(1)
        timer.link()
        timer.unlink()
        timer.linkSuggestions()
        #expect(timer.karaoke().text == text || timer.karaoke().text.isEmpty)
    }

    // MARK: Tags

    @Test("It writes Aegisub's multi-highlight") func multiHighlight() {
        var timer = timer(#"{\k5}a{\k10}shi{\k5}ta"#, "明日")
        timer.linkSuggestions()
        let line = timer.karaoke()
        #expect(line.sourceText == #"{\k5}明日|あ{\k10}#|し{\k5}#|た"#)
        #expect(line.text == "明日" && line.durationCs == 20)
        timer.setFlow(.spills, ofLink: 0)
        #expect(timer.karaoke().sourceText == #"{\k5}明日|<あ{\k10}#|し{\k5}#|た"#)
        timer.setFlow(.breaks, ofLink: 0)
        #expect(timer.karaoke().sourceText == #"{\k5}明日|!あ{\k10}#|し{\k5}#|た"#)
        // Read again, it is the same line.
        #expect(CueKaraoke(sourceText: timer.karaoke().sourceText).sourceText == timer.karaoke().sourceText)
    }

    @Test("A reading that is wider than its kanji may stick out on both sides") func spills() {
        var timer = timer(#"{\k5}ko{\k10}ko{\k5}ro{\k5}za{\k5}shi"#, "志")
        timer.linkSuggestions()
        #expect(timer.karaoke().sourceText.hasPrefix(#"{\k5}志|<こ"#))
    }

    @Test("Times, pauses and lead-ins stay, whatever is linked") func times() {
        var timer = timer(#"{\k30}{\kf20}so{\kf20}ra {\kf15} {\kf20}ni {\kf40}ta{\kf10}tsu"#, "空に立つ")
        let whole = 30 + 20 + 20 + 15 + 20 + 40 + 10
        timer.linkSuggestions()
        let line = timer.karaoke()
        #expect(line.leadCs == 30 && line.durationCs == whole && line.tagStyle == .kf && line.text == "空に立つ", "\(line.leadCs) \(line.durationCs)")
        #expect(line.sourceText.contains(#"{\kf15}{\kf20}に"#), "The pause stays between them: \(line.sourceText)")
        // Two readings in a row start anew each time.
        var pair = KaraokeKanjiTimer(source: CueKaraoke(sourceText: #"{\k10}ka{\k10}ze{\k10}mi{\k10}chi"#), text: "風道")
        while pair.letterCount > 1 { pair.takeLetters(-1) }
        pair.takeSyllables(2 - pair.syllableCount)
        pair.link()
        pair.link()
        #expect(pair.karaoke().syllables.compactMap(\.furigana).first?.hasPrefix("か") == true || pair.karaoke().syllables.compactMap(\.furigana).first?.hasPrefix("<") == true)
        #expect(pair.karaoke().syllables.filter { $0.joinsLast != true }.dropFirst().allSatisfy { $0.furigana?.hasPrefix("!") == true })
    }

    // MARK: Styles

    @Test("Every style with a reading gets a `-furigana` style once") func styles() throws {
        var block = try #require(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.script(events: [KaraokeFixture.kanji])).blocks.first)
        block.styles.removeAll { $0.contains("-furigana") }
        #expect(block.addFuriganaStyles() == ["OP Kanji-furigana"] && block.addFuriganaStyles().isEmpty)
        let made = try #require(block.styles.compactMap { KaraokeScriptStyle(line: $0) }.first { $0.name == "OP Kanji-furigana" })
        #expect(made.fields[1] == "Hiragino Sans" && made.fields[2] == "18" && made.fields[16] == "0.9")
    }

    // MARK: Places

    @Test("Readings never touch each other", arguments: KaraokeRubyFlow.allCases, [20.0, 45, 80]) func collisions(_ flow: KaraokeRubyFlow, _ ruby: Double) {
        let cells = (0..<6).map { KaraokeRubyLayout.Cell(width: 40, ruby: $0 == 3 ? [] : [ruby, ruby / 2], flow: flow) }, (places, width) = KaraokeRubyLayout.places(cells)
        let readings = zip(places, cells).flatMap { place, cell in zip(place.ruby, cell.ruby).map { ($0, $0 + $1) } }
        for (one, next) in zip(readings, readings.dropFirst()) { #expect(one.1 <= next.0 + 1e-9, "\(readings)") }
        for (one, next) in zip(places, places.dropFirst()) { #expect(one.left + 40 <= next.left + 1e-9) }
        // Only the first one of a row can reach out to the left.
        #expect(readings.dropFirst().allSatisfy { $0.0 >= -1e-9 } && readings.allSatisfy { $0.1 <= width + 1e-9 } && (flow == .spills || readings[0].0 >= -1e-9))
    }

    @Test("A short reading stands in the middle, and a long one makes room") func middle() {
        let short = KaraokeRubyLayout.places([.init(width: 40, ruby: [20])])
        #expect(short.places == [.init(left: 0, ruby: [10])] && short.width == 40)
        let long = KaraokeRubyLayout.places([.init(width: 40, ruby: [60], flow: .spills)])
        #expect(long.places == [.init(left: 0, ruby: [-10])] && long.width == 50, "At the start of a row there is nothing to run into")
        let joined = KaraokeRubyLayout.places([.init(width: 40, ruby: [60]), .init(width: 40)])
        #expect(joined.places[0].ruby == [0] && joined.places[1].left == 40 && joined.width == 80, "Kana without a reading can be under it")
        let next = KaraokeRubyLayout.places([.init(width: 40, ruby: [60]), .init(width: 40, ruby: [20], flow: .breaks)])
        #expect(next.places[1].left == 60 && next.places[1].ruby == [70], "Another reading can't")
        #expect(KaraokeRubyLayout.places([]).width == 0)
    }

    @Test("Drawn by the app, the kanji light up for as long as they are sung, with their reading above them") func drawn() async throws {
        let line = #"Comment: 0,0:00:10.00,0:00:13.00,OP Kanji,,0,0,0,karaoke,{\k50}明日|<あ{\k50}#|し{\k50}#|た{\k50}の{\k50}空|そ{\k50}#|ら"#
        var block = try #require(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.script(events: [line])).blocks.first)
        block.choreography = KaraokeLineChoreography(entrance: LineTransitionSpec(.fade), leadInMs: 0, leadOutMs: 0)
        block = try await ImportedKaraokeBlockEngine.reapply(block).block
        let ruby = block.effects.filter { $0.style == "OP Kanji-furigana" }, letters = block.effects.filter { $0.style == "OP Kanji" }
        #expect(Set(ruby.map { $0.text.replacing(/\{[^}]*\}/, with: "") }) == ["あ", "し", "た", "そ", "ら"])
        #expect(letters.map { $0.text.replacing(/\{[^}]*\}/, with: "") }.joined().contains("明日"))
        let height: (KaraokeScriptEvent) -> Double = { $0.text.firstMatch(of: /\\pos\([-\d.]+,([-\d.]+)/).flatMap { Double($0.output.1) } ?? 0 }
        #expect(try #require(ruby.map(height).max()) < (try #require(letters.map(height).min())))
        #expect(block.styles.contains { $0.hasPrefix("Style: OP Kanji-furigana,") } && block.effects.count <= KaraokeAnimation.maxEventsPerLine)
        // No syllable of the reading overlaps the next one.
        let places = ["あ", "し", "た", "そ", "ら"].compactMap { letter in ruby.first { $0.text.hasSuffix(letter) }?.text.firstMatch(of: /\\pos\(([-\d.]+),/).flatMap { Double($0.output.1) } }
        #expect(places.count == 5 && zip(places, places.dropFirst()).allSatisfy { $1 - $0 >= 14 }, "\(places)")
    }

    // MARK: In the song

    /// "yoru no sora", from 10 s to 13 s, with its kanji half a second later when there are some.
    private func song(kanji: String? = nil) throws -> ImportedKaraokeBlock {
        let lines = [#"Comment: 0,0:00:10.00,0:00:13.00,OP Romaji,,0,0,0,karaoke,{\k50}yo{\k50}ru {\k50}no {\k50}so{\k100}ra"#]
            + (kanji.map { [#"Comment: 0,0:00:10.50,0:00:13.00,OP Kanji,,0,0,0,karaoke,{\fad(200,0)}{\k250}\#($0)"#] } ?? [])
        return try #require(ImportedKaraokeBlockEngine.collapse(KaraokeFixture.script(events: [KaraokeFixture.templates[5].replacing("!glow!", with: "&HC8FF40&")] + lines)).blocks.first)
    }

    private func linked(_ source: CueKaraoke, _ text: String) -> CueKaraoke {
        var timer = KaraokeKanjiTimer(source: source, text: text)
        timer.linkSuggestions()
        return timer.karaoke()
    }

    @Test("Kanji that are there get the times of the romaji, also when they start at another moment, and keep their first tags") func intoLine() throws {
        var block = try song(kanji: "夜の空")
        #expect(KaraokeKanjiTimer.hasKanji(block.lines[1].text) && !KaraokeKanjiTimer.hasKanji("よるの sora") && KaraokeKanjiTimer.hasKanji("時々"))
        let source = block.lines[0], kanji = linked(source.karaoke, "夜の空"), old = block.lines[1]
        block.setKanji(kanji, line: old.id, from: source.id)
        let new = block.lines[1]
        #expect(new.text == "夜の空" && new.startMs == 10_500 && new.endMs == 13_000 && new.karaoke.leadTags == old.karaoke.leadTags && new.karaoke.syllables.compactMap(\.furigana).count >= 4)
        // The second syllable of the reading starts with the line, and the particle at 11 s.
        let place = try #require(new.karaoke.syllables.firstIndex { $0.text == "の" })
        #expect(new.karaoke.boundaries[place] == 50 && new.karaoke.boundaries.last == 250, "\(new.karaoke.boundaries)")
        #expect(block.styles.filter { $0.contains("OP Kanji-furigana,") }.count == 1 && block.lines[0] == source)
        block.setKanji(kanji, line: UUID(), from: old.id)
        #expect(block.lines[1] == new)
    }

    @Test("Without a line of kanji the song gets one, with a style at the other edge, its template and its singers") func newLine() async throws {
        var block = try song()
        let source = block.lines[0], singer = KaraokeVocalistStyleProfile(name: "Aki"), rows = block.templates.count
        block.cast = KaraokeVocalistCast(profiles: [singer], assignments: [source.id: .init(singers: [singer.id])])
        let made = block.addKanji(linked(source.karaoke, "夜の空"), to: source.id), id = try #require(made), new = try #require(block.lines.first { $0.id == id })
        #expect(block.lines.map(\.text) == ["yoru no sora", "夜の空"] && new.startMs == source.startMs && new.endMs == source.endMs && new.event.style == "OP Romaji Kanji")
        let styles = block.styles.compactMap { KaraokeScriptStyle(line: $0) }, base = try #require(styles.first { $0.name == "OP Romaji" }), other = try #require(styles.first { $0.name == "OP Romaji Kanji" })
        #expect(base.alignment != other.alignment && (base.alignment - 1) % 3 == (other.alignment - 1) % 3 && styles.contains { $0.name == "OP Romaji Kanji-furigana" })
        #expect(block.templates.count == rows * 2 && block.templates.last?.style == "OP Romaji Kanji" && block.cast?.assignments[id]?.singers == [singer.id])
        // A second one has the same style, and there is none for a line that is not there.
        let (nowhere, second) = (block.addKanji(linked(source.karaoke, "夜の空"), to: UUID()), block.addKanji(linked(source.karaoke, "夜の空"), to: source.id))
        #expect(nowhere == nil && second != nil && block.templates.count == rows * 2)
        #expect(block.styles.filter { $0.hasPrefix("Style: OP Romaji Kanji,") }.count == 1)
        block.removeVocalists()
        let drawn = try await ImportedKaraokeBlockEngine.reapply(block).block
        #expect(drawn.effects.contains { $0.style == "OP Romaji Kanji" } && drawn.effects.contains { $0.style == "OP Romaji" })
    }
}
