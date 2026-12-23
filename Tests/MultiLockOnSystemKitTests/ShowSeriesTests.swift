import Foundation
import Synchronization
import Testing
@testable import MultiLockOnSystemKit

/// The answers below have the shapes that both services gave when they were asked once in December 2026. Nothing here touches
/// the network.
@Suite("18e openings, endings and files of a series")
struct ShowSeriesTests {
    private static let tenrai = Data(#"""
    {"data":{"openings":["\"What's up, people?!\" by Maximum the Hormone (eps 20-37)","1: \"the WORLD\" by Nightmare (eps 1-19)"],
     "endings":["1: \"Alumina\" by Nightmare (eps 1-19)","2: \"Zetsubou Billy (絶望ビリー)\" by Maximum the Hormone (eps 20-36)",
                "3: \"Coda (Piano Ver.)\" by Yoshihisa Hirano & Hideki Taniuchi (ep 37)"]}}
    """#.utf8)
    private static let jikanEdge = Data(#"""
    {"data":{"openings":[{"title":"R★O★C★K★S","artist":"Hound Dog","episodes":"eps 1-25"},{"title":"Haruka Kanata","artist":"Asian Kung-Fu Generation","episodes":"eps 26-53"}],
             "endings":[{"title":"Wind","artist":"Akeboshi","episodes":null},{"title":" ","artist":null,"episodes":null}]},"meta":{"cached":true}}
    """#.utf8)

    /// The addresses that were asked, in order.
    private final class Asked: Sendable {
        private let list = Mutex<[String]>([])
        var urls: [String] { list.withLock { $0 } }
        func add(_ url: String) { list.withLock { $0.append(url) } }
    }

    private static func engine(_ asked: Asked, _ answer: @escaping @Sendable (String) throws -> Data) -> AnimeCastImportEngine {
        AnimeCastImportEngine { request in
            let url = try #require(request.url)
            asked.add(url.absoluteString)
            return try answer(url.host() ?? "")
        }
    }

    // MARK: Themes

    @Test("Tenrai lists a line of text per song, and the first song on screen becomes number 1")
    func tenraiThemes() async throws {
        let asked = Asked()
        let themes = try await Self.engine(asked) { _ in Self.tenrai }.themes(for: AnimeReference(aniListID: 9, myAnimeListID: 1535))
        #expect(asked.urls == ["https://api.tenrai.org/v1/anime/1535/themes"], "AniList is not asked, and its number is not used")
        #expect(themes.openings == [
            AnimeTheme(title: "the WORLD", artist: "Nightmare", episodes: [EpisodeSpan(first: 1, last: 19)]),
            AnimeTheme(title: "What's up, people?!", artist: "Maximum the Hormone", episodes: [EpisodeSpan(first: 20, last: 37)]),
        ])
        #expect(themes.endings.map(\.title) == ["Alumina", "Zetsubou Billy (絶望ビリー)", "Coda (Piano Ver.)"])
        #expect(themes.endings.last?.episodes == [EpisodeSpan(first: 37, last: 37)])
        #expect(themes.endings.last?.artist == "Yoshihisa Hirano & Hideki Taniuchi")
    }

    @Test("jikan-edge answers when Tenrai is down, with the same parts apart")
    func jikanEdgeThemes() async throws {
        let asked = Asked()
        let themes = try await Self.engine(asked) { host in
            guard host == "jikan.lucashdo.com" else { throw RemoteServerDiscoveryError.httpError(503) }
            return Self.jikanEdge
        }.themes(for: AnimeReference(myAnimeListID: 20))
        #expect(asked.urls == ["https://api.tenrai.org/v1/anime/20/themes", "https://jikan.lucashdo.com/v1/anime/20/themes"])
        #expect(themes.openings.map(\.episodes) == [[EpisodeSpan(first: 1, last: 25)], [EpisodeSpan(first: 26, last: 53)]])
        #expect(themes.endings == [AnimeTheme(title: "Wind", artist: "Akeboshi")], "no episodes and no title are both possible")
    }

    @Test("Without MyAnimeList's number, or without a page, there are no themes")
    func missingThemes() async throws {
        let asked = Asked()
        let engine = Self.engine(asked) { _ in throw RemoteServerDiscoveryError.httpError(404) }
        await #expect(throws: AnimeCastImportError.notFound) { try await engine.themes(for: AnimeReference(aniListID: 3)) }
        #expect(asked.urls.isEmpty)
        await #expect(throws: AnimeCastImportError.notFound) { try await engine.themes(for: AnimeReference(myAnimeListID: 99_999_999)) }
        let empty = try await Self.engine(asked) { _ in Data(#"{"data":{"openings":[],"endings":null}}"#.utf8) }
            .themes(for: AnimeReference(myAnimeListID: 5))
        #expect(empty.isEmpty)
    }

    @Test("Every way to write episodes", arguments: [
        ("eps 1-13", [EpisodeSpan(first: 1, last: 13)], "eps 1–13"),
        ("(eps 14-26)", [EpisodeSpan(first: 14, last: 26)], "eps 14–26"),
        ("ep 13", [EpisodeSpan(first: 13, last: 13)], "ep 13"),
        ("eps 1-12, 14-25", [EpisodeSpan(first: 1, last: 12), EpisodeSpan(first: 14, last: 25)], "eps 1–12, 14–25"),
        ("eps 1-47,1000", [EpisodeSpan(first: 1, last: 47), EpisodeSpan(first: 1000, last: 1000)], "eps 1–47, 1000"),
        ("eps 1139-", [EpisodeSpan(first: 1139, last: nil)], "eps 1139–"),
        ("", [], ""),
    ])
    func spans(text: String, expected: [EpisodeSpan], summary: String) {
        #expect(EpisodeSpan.parse(text) == expected)
        #expect(EpisodeSpan.summary(expected) == summary)
    }

    @Test("A theme without a number, an artist or episodes still has its title", arguments: [
        (#""Tank!" by The Seatbelts (eps 1-25)"#, "Tank!", "The Seatbelts", 1),
        (#""Itsumo Nando demo (Always with Me)" by Yumi Kimura"#, "Itsumo Nando demo (Always with Me)", "Yumi Kimura", 0),
        (#"3: "Sample "Quoted" Song" by Sample (Band) (eps 5-)"#, "Sample \"Quoted\" Song", "Sample (Band)", 1),
        (#"2: "Only a Title""#, "Only a Title", nil, 0),
        ("Plain Title (ep 4)", "Plain Title", nil, 1),
    ])
    func themeLines(line: String, title: String, artist: String?, spans: Int) throws {
        let theme = try #require(AnimeTheme(listed: line))
        #expect(theme.title == title && theme.artist == artist && theme.episodes.count == spans)
        #expect(AnimeTheme(listed: " 1: ") == nil)
    }

    // MARK: File names

    @Test("The episode number of a file", arguments: [
        ("Sample.Show.S01E14.1080p.WEB-DL.x264.mkv", 14), ("[Group] Sample Show - 01 [1080p][A1B2C3D4].mkv", 1),
        ("[Group]_Sample_Show_-_07v2_[BD_720p].mkv", 7), ("Sample Show EP14.mp4", 14), ("Sample Show E01.mkv", 1),
        ("Sample Show Episode 3 (1999).mkv", 3), ("Area 88 - 02 - The Long Road (DVD 480p).avi", 2), ("Sample Show S2 - 05.mkv", 5),
        ("Sample Show 11.mkv", 11), ("03 The Third Day.mkv", 3), ("見本 第12話.mkv", 12), ("[Group][Sample Show][09][1080P].mkv", 9),
        ("Sample Show 1x08.mkv", 8), ("Sample Show - 1015 [10bit].mkv", 1015), ("Sample Show OVA 2.mkv", 2), ("Sample Show #06.mkv", 6),
        ("Sample Movie (2003) [1080p][x265].mkv", nil), ("Sample Movie 2001.mkv", nil), ("The Seventh Sample.mkv", nil),
        ("Sample Show - 13.5 [720p].mkv", nil),
    ] as [(String, Int?)])
    func episodeNumbers(file: String, number: Int?) {
        #expect(EpisodeNumberParser.number(in: file) == number)
    }

    // MARK: Slots

    private static func series(openings: [ClosedRange<Int>?], endings: [ClosedRange<Int>?] = [nil]) -> ShowSeries {
        func themes(_ ranges: [ClosedRange<Int>?]) -> [AnimeTheme] {
            ranges.enumerated().map { index, range in
                AnimeTheme(title: "Song \(index)", episodes: range.map { [EpisodeSpan(first: $0.lowerBound, last: $0.upperBound)] } ?? [])
            }
        }
        return ShowSeries(title: "Sample Show", themes: AnimeThemes(openings: themes(openings), endings: themes(endings)))
    }

    @Test("Episodes 1 to 13 have the first opening and 14 to 26 the second")
    func slotsByEpisode() {
        let series = Self.series(openings: [14...26, 1...13])
        func opening(_ episode: Int?) -> ThemeAssignment { series.theme(.op, fileName: "file.mkv", episode: episode) }
        #expect(opening(1) == .slot(ThemeSlot(.op, 1)) && opening(13) == .slot(ThemeSlot(.op, 1)))
        #expect(opening(14) == .slot(ThemeSlot(.op, 2)) && opening(26) == .slot(ThemeSlot(.op, 2)))
        #expect(opening(27) == .unknown && opening(nil) == .unknown)
        // The only ending is that of every episode, even one that the list leaves out.
        #expect(series.theme(.ed, fileName: "file.mkv", episode: 99) == .slot(ThemeSlot(.ed, 1)))
        #expect(series.label(ThemeSlot(.op, 1)) == "OP1" && series.label(ThemeSlot(.ed, 1)) == "ED")
        #expect(ShowSeries().theme(.op, fileName: "file.mkv", episode: 4) == .slot(ThemeSlot(.op, 1)), "without a list there is one song")
    }

    @Test("What a person chooses for one file wins, also after the file moves")
    func slotChoice() {
        var series = Self.series(openings: [1...13, 14...26])
        series.choose(2, for: .op, fileName: "Show - 03.mkv")
        series.choose(0, for: .ed, fileName: "Show - 03.mkv")
        #expect(series.theme(.op, fileName: "show - 03.MKV", episode: 3) == .slot(ThemeSlot(.op, 2)))
        #expect(series.theme(.ed, fileName: "Show - 03.mkv", episode: 3) == ThemeAssignment.none)
        #expect(series.theme(.op, fileName: "Show - 04.mkv", episode: 4) == .slot(ThemeSlot(.op, 1)))
        series.choose(nil, for: .op, fileName: "Show - 03.mkv")
        series.choose(nil, for: .ed, fileName: "Show - 03.mkv")
        #expect(series.slotChoices.isEmpty)
    }

    // MARK: Saving

    @Test("A series survives saving, reads files from other versions, and shares no folders of this Mac")
    func coding() throws {
        var series = Self.series(openings: [1...13, 14...26])
        series.anime = AnimeReference(aniListID: 5, myAnimeListID: 6)
        let folder = "/Volumes/Media/Sample Show/"
        series.addEpisodes((1...12).reversed().map {
            SeriesEpisode(item: DiscoveredBatchItem(displayName: "Show - \($0).mkv", sourceKind: .burnedInVideo, primaryPath: "\(folder)Show - \($0).mkv"))
        })
        series.nameChoices = [NameSpellingChoice(spelling: "Yohko", replaced: ["Youko"])]
        #expect(series.episodes.compactMap(\.number) == Array(1...12))
        let data = try JSONEncoder().encode(series)
        #expect(try JSONDecoder().decode(ShowSeries.self, from: data) == series)
        #expect(try JSONDecoder().decode(ShowSeries.self, from: Data("{}".utf8)) == .empty)

        let shared = String(decoding: try JSONEncoder().encode(series.portable), as: UTF8.self)
        #expect(!shared.contains("Volumes") && series.portable.themes == series.themes && series.portable.nameChoices == series.nameChoices)

        // The same files again add nothing, and a typed number stays.
        series.episodes[0].number = 40
        series.addEpisodes(series.episodes.map { SeriesEpisode(item: $0.item) })
        #expect(series.episodes.count == 12 && series.episodes.last?.number == 40)
        #expect(series.episode(atPath: "/Users/other/show - 7.mkv")?.number == 7)
        #expect(ShowSeries.empty.mergingCarryover(from: series.portable).themes == series.themes)
    }
}
