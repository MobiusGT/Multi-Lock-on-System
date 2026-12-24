import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("18n Reference lyrics")
struct SeasonThemeLyricsTests {
    let op = ThemeSlot(.op, 1)

    private func line(
        _ text: String, _ start: Int = 0, karaoke: Bool = false, section: SongSection = .op, locked: Bool = false,
        sign: Bool = false, jp: String = "", romaji: String = ""
    ) -> ThemeLyricCue {
        ThemeLyricCue(
            SeasonThemeCue(startMs: start, endMs: start + 3_000, text: text, song: SongTag(section: section, isKaraoke: karaoke),
                           locks: locked ? .text : []), original: jp, romanized: romaji, isSign: sign
        )
    }

    @Test("Legacy theme JSON, shared presets, refreshed listings and all three verbatim lyric fields")
    func legacy() throws {
        let raw = #"{"themes":{"openings":[{"title":"Departure","episodes":[]}],"endings":[]}}"#
        var series = try JSONDecoder().decode(ShowSeries.self, from: Data(raw.utf8))
        #expect(series.themes[op]?.lyrics == ThemeLyrics())
        let lyrics = ThemeLyrics(japaneseLyrics: "明日の空\n\n光る星", romajiLyrics: "Ashita no sora\n\nHikaru hoshi", englishLyrics: "Tomorrow’s sky\n\nA bright star")
        series.themes.setLyrics(lyrics, for: op)
        let saved = try JSONDecoder().decode(ShowSeries.self, from: JSONEncoder().encode(series.shared))
        #expect(saved.themes[op]?.lyrics == lyrics)
        let updated = ShowSeries(themes: AnimeThemes(openings: [AnimeTheme(title: "Departure", episodes: [.init(first: 1, last: 12)])]))
        #expect(saved.adopting(updated).themes[op]?.lyrics == lyrics)
        #expect(KaraokeEngine.lyricInputs(lyrics: "A\r\nB\r\n\r\nC").map(\.stanza) == [0, 0, 1])
    }

    @Test("S-057 source indices skip verse two and the bridge in a 30-line song, with parallel OCR errors")
    func fullSong() async throws {
        let cut = [0, 1, 2, 3, 6, 7, 8, 27, 28, 29]
        let sung = ["Atashi suki ni naru tameni.", "Ashita no sora", "Hashiru densha", "Yoru no tobira", "Kaze no naka de",
                    "Hikari o sagasu", "Niji no mukou", "Minato ni kaeru", "Hoshi ga mieru", "Kitto aeru yo"]
        let english = ["So that I can fall in love.", "Tomorrow’s sky", "A speeding train", "Door into night", "Inside the wind",
                       "Find the light", "Beyond the rainbow", "Back to the harbor", "Stars in sight", "We’ll meet again"]
        func full(_ excerpts: [String]) -> String {
            (0..<30).map { i in
                let text = cut.firstIndex(of: i).map { excerpts[$0] } ?? "Omitted stanza line \(i)"
                return (i.isMultiple(of: 6) ? "\n" : "") + text
            }.joined(separator: "\n")
        }
        let lyrics = ThemeLyrics(romajiLyrics: full(sung), englishLyrics: full(english))
        var cues: [ThemeLyricCue] = []
        for i in cut.indices {
            let ocr = i == 0 ? "Atashi saki ni naru tameni." : String(sung[i].dropLast()) + "x"
            cues.append(line(ocr, i * 9_000, karaoke: true))
            cues.append(line(String(english[i].dropLast()) + "x", i * 9_000))
        }
        let plan = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: cues) { request in
            #expect(request.cutMode == .tvSize && request.lyrics.count == 30)
            #expect(request.asrSegments.count == 10 && request.lyrics[27].stanza == 4)
            if let path = ProcessInfo.processInfo.environment["MLS_KARAOKE_FIXTURE"] {
                let runtime = URL(filePath: path, directoryHint: .isDirectory)
                let document = try await WorkerProcessClient.alignKaraoke(request, launch: .venvPython(workerDirectory: runtime))
                #expect(document.sourceLineCount == 30)
                #expect(document.lines.filter { ($0.anchorScore ?? 0) >= 0.9 }.map(\.sourceIndex) == cut)
                return document
            }
            return KaraokeDocument(sourceLineCount: 30, selectedLineIndices: cut, asrAnchoredLineCount: 10, lines: [])
        }
        #expect(plan.changes.count == 20 && plan.skipped == 0)
        for i in cut.indices {
            #expect(plan.changes[cues[2 * i].cue.id] == sung[i])
            #expect(plan.changes[cues[2 * i + 1].cue.id] == english[i])
        }
    }

    @Test("A timed S-057 anchor selects a repeated refrain, without assigning ambiguous lines from order alone")
    func refrain() async throws {
        let lyrics = ThemeLyrics(romajiLyrics: "Hoshi no sora\nMinato e\nHoshi no sora", englishLyrics: "The starry sky\nTo the port\nOur starry sky")
        let cue = line("Our star ski")
        let noAnchor = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: [cue]) { _ in nil }
        #expect(noAnchor.changes.isEmpty)
        let result = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: [cue]) { _ in
            KaraokeDocument(sourceLineCount: 3, lines: [
                KaraokeLine(index: 0, sourceIndex: 2, startMs: 0, endMs: 3_000, text: "Hoshi no sora", romaji: "Hoshi no sora",
                            syllables: [], timingSource: .asrSegment, anchorScore: 0.98)
            ])
        }
        #expect(result.changes[cue.cue.id] == "Our starry sky")
    }

    @Test("Transcript anchors repair unreadable text only across parallel stanzas, keeping override tags")
    func anchors() async throws {
        var lyrics = ThemeLyrics(japaneseLyrics: "夜明けの空\n\n風の中で", romajiLyrics: "Yoake no sora\n\nKaze no naka de", englishLyrics: "Sky at dawn\n\nIn the wind")
        let top = line(#"{\an8\pos(300,90)}Kz ??"#, karaoke: true, jp: "風の中で", romaji: "Kaze no naka de")
        let bottom = line("xxxxxx")
        let japanese = line("夜明けの空。", 4_000)
        let cues = [top, bottom, japanese]
        let plan = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: cues) { _ in nil }
        #expect(plan.changes[top.cue.id] == #"{\an8\pos(300,90)}Kaze no naka de"#)
        #expect(plan.changes[bottom.cue.id] == "In the wind")
        #expect(plan.changes[japanese.cue.id] == "夜明けの空")
        lyrics.englishLyrics = "Sky at dawn\nIn the wind"
        let mismatch = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: cues) { _ in nil }
        #expect(mismatch.changes[bottom.cue.id] == nil)
    }

    @Test("Dialogue, signs, other songs, locked, conflicting and uncertain lines are never rewritten")
    func exclusions() async throws {
        let lyrics = ThemeLyrics(japaneseLyrics: "青く広い空\n静かな夜に", romajiLyrics: "Aoku hiroi sora\nShizuka na yoru ni",
                                 englishLyrics: "An open sky\nA quiet night")
        let text = "An opcn sky"
        let cues = [line(text, section: .none), line(text, section: .ed), line(text, sign: true), line(text, locked: true),
                    line("Why would that happen?", 5_000), line(text, 10_000, jp: "静かな夜に", romaji: "Aoku hiroi sora")]
        let plan = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: cues) { _ in nil }
        #expect(plan.changes.isEmpty && plan.skipped == 3 && plan.locked == 1)
        let wrong = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(ThemeSlot(.op, 2)), cues: [line(text)]) { _ in
            Issue.record("Unrelated song must not launch alignment")
            return nil
        }
        #expect(wrong.changes.isEmpty)
        let ambiguous = ThemeLyrics(englishLyrics: "Cross the lake\nCross the lane")
        let unsure = try await SeasonThemeTemplateEngine.lyricPlan(ambiguous, slot: op, assignment: .slot(op), cues: [line("Cross the laxe")]) { _ in nil }
        #expect(unsure.changes.isEmpty && unsure.skipped == 1)
    }

    @Test("Romaji variants, missing spaces, split and merged lines keep the same cue IDs")
    func fragments() async throws {
        let lyrics = ThemeLyrics(romajiLyrics: "Touku o miru.", englishLyrics: "Sailing across the sea\nAnother day\nAnother night")
        let cues = [line("Tōku wo miru"), line("Tookuomiru", 4_000, karaoke: true),
                    line("Salling across", 8_000), line("the sea", 11_000), line(#"Another day\NAnother nigbt"#, 15_000)]
        let plan = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: cues) { _ in nil }
        #expect(plan.changes[cues[0].cue.id] == "Touku o miru.")
        #expect(plan.changes[cues[1].cue.id] == "Touku o miru.")
        #expect(plan.changes[cues[2].cue.id] == "Sailing across")
        #expect(plan.changes[cues[4].cue.id] == #"Another day\NAnother night"#)
        #expect(plan.skipped == 0)
    }
}

extension SeasonThemeLyricsTests {
    @Test("A verified cut excludes a near-perfect match from the omitted verse on both tracks")
    func omittedVerse() async throws {
        let lyrics = ThemeLyrics(romajiLyrics: "Kaze no naka de\nAme ga furu\nMata ashita",
                                 englishLyrics: "In the wind\nThe rain falls\nSee you tomorrow")
        let cues = [line("Ame ga furo", karaoke: true), line("The rain fallx")]
        let plan = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: cues) { _ in
            KaraokeDocument(sourceLineCount: 3, selectedLineIndices: [0, 2], asrAnchoredLineCount: 2, lines: [])
        }
        #expect(plan.changes.isEmpty && plan.skipped == 2)
    }

    @Test("Cancellation while aligning cannot publish any edits")
    func cancelled() async throws {
        let lyrics = ThemeLyrics(englishLyrics: "At the station")
        let cues = [line("At the statlon")]
        await #expect(throws: CancellationError.self) {
            try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: cues) { _ in
                throw CancellationError()
            }
        }
    }
}

/// 19e: a 30-line song whose TV cut has ten lines. Each language can come as either version.
extension SeasonThemeLyricsTests {
    private enum Size { case tv, full }

    private static let cut = [0, 1, 2, 3, 6, 7, 8, 27, 28, 29]
    private static let sung = ["Atashi suki ni naru tameni", "Ashita no sora", "Hashiru densha", "Yoru no tobira", "Kaze no naka de",
                               "Hikari o sagasu", "Niji no mukou", "Minato ni kaeru", "Hoshi ga mieru", "Kitto aeru yo"]
    private static let japanese = ["あたし好きになるために", "明日の空を見る", "走る電車の窓", "夜の扉をあける", "風の中で歌う",
                                   "光をさがす旅", "虹のむこうまで", "港にかえる船", "星がみえる丘", "きっと会えるよ"]
    private static let english = ["So that I can fall in love", "Tomorrow’s sky", "A speeding train", "Door into night", "Inside the wind",
                                  "Find the light", "Beyond the rainbow", "Back to the harbor", "Stars in sight", "We’ll meet again"]

    private func sheet(_ excerpts: [String], _ size: Size, omitted: String) -> String {
        (0..<30).compactMap { i -> String? in
            guard let k = Self.cut.firstIndex(of: i) else {
                return size == .tv ? nil : (i.isMultiple(of: 6) ? "\n" : "") + "\(omitted)\(i)"
            }
            return ([6, 27].contains(i) && size == .tv || i.isMultiple(of: 6) ? "\n" : "") + excerpts[k]
        }.joined(separator: "\n")
    }

    /// Stands in for S-057, or runs it when `MLS_KARAOKE_FIXTURE` names the worker folder.
    private func align(_ request: WorkerAlignKaraokePayload) async throws -> KaraokeDocument? {
        if let path = ProcessInfo.processInfo.environment["MLS_KARAOKE_FIXTURE"] {
            return try await WorkerProcessClient.alignKaraoke(
                request, launch: .venvPython(workerDirectory: URL(filePath: path, directoryHint: .isDirectory)))
        }
        #expect([10, 30].contains(request.lyrics.count))
        return KaraokeDocument(sourceLineCount: request.lyrics.count,
                               selectedLineIndices: request.lyrics.count == 30 ? Self.cut : Array(0..<10),
                               asrAnchoredLineCount: request.asrSegments.count, lines: [])
    }

    @Test("Any mix of TV-size and full-size sheets fixes the same lines", arguments: 0..<8)
    func mixedSizes(_ mask: Int) async throws {
        let sizes = (0..<3).map { mask & (1 << $0) == 0 ? Size.tv : .full }
        let lyrics = ThemeLyrics(japaneseLyrics: sheet(Self.japanese, sizes[0], omitted: "うたわない歌詞の行"),
                                 romajiLyrics: sheet(Self.sung, sizes[1], omitted: "Utawanai gyou "),
                                 englishLyrics: sheet(Self.english, sizes[2], omitted: "Omitted stanza line "))
        var top: [ThemeLyricCue] = [], bottom: [ThemeLyricCue] = []
        for k in Self.sung.indices {
            // Line 5 is unreadable in both languages on screen. Only the sung Japanese says which line it is.
            top.append(line(k == 5 ? "#?" : String(Self.sung[k].dropLast()) + "x", k * 9_000, karaoke: true, jp: Self.japanese[k]))
            bottom.append(line(k == 5 ? "xxxxxx" : String(Self.english[k].dropLast()) + "x", k * 9_000))
        }
        let plan = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: top + bottom, align: align)
        for k in Self.sung.indices {
            #expect(plan.changes[top[k].cue.id] == Self.sung[k], "romaji \(k)")
            #expect(plan.changes[bottom[k].cue.id] == Self.english[k], "english \(k)")
        }
        #expect(plan.skipped == 0)
    }

    @Test("Equal line numbers of a TV-size and a full-size sheet never link by themselves")
    func noLinkWithoutEvidence() async throws {
        let lyrics = ThemeLyrics(japaneseLyrics: sheet(Self.japanese, .tv, omitted: ""),
                                 englishLyrics: sheet(Self.english, .full, omitted: "Omitted stanza line "))
        // TV line 4 is full line 6. Line 4 of the full sheet is not in the episode.
        let cue = line("xxxxxx", jp: Self.japanese[4])
        let plan = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: [cue], align: align)
        #expect(plan.changes.isEmpty && plan.skipped == 1)
    }

    @Test("Two sheets with equal stanzas but other lines do not count as one version")
    func equalStanzasOtherLines() async throws {
        // Both have four lines in one stanza. The English one leaves out the first line and goes on for one more.
        let lyrics = ThemeLyrics(romajiLyrics: Self.sung[0...3].joined(separator: "\n"),
                                 englishLyrics: Self.english[1...4].joined(separator: "\n"))
        var cues: [ThemeLyricCue] = []
        for k in 0...3 {
            cues.append(line(Self.sung[k], k * 9_000, karaoke: true))
            cues.append(line(k == 0 || k == 2 ? "xxxxxx" : Self.english[k], k * 9_000))
        }
        let plan = try await SeasonThemeTemplateEngine.lyricPlan(lyrics, slot: op, assignment: .slot(op), cues: cues) { _ in nil }
        // Nothing may put English line 0, “Tomorrow’s sky”, under romaji line 0.
        #expect(plan.changes[cues[1].cue.id] == nil)
        #expect(plan.changes.values.allSatisfy { $0 == Self.english[2] })
    }
}
