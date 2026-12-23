import Foundation
import Synchronization
import Testing
@testable import MultiLockOnSystemKit

private extension AnimeReference {
    static func aniListID(_ id: Int) -> Self { AnimeReference(aniListID: id) }
    static func myAnimeListID(_ id: Int) -> Self { AnimeReference(myAnimeListID: id) }
}

/// Every answer comes from the fixtures below. Nothing here touches the network.
@Suite("17e AniList / MAL cast import, 18b Tenrai and jikan-edge")
struct AnimeCastImportEngineTests {
    // MARK: Links and titles

    @Test("Links work with and without scheme, slug and query", arguments: [
        ("https://anilist.co/anime/2196/Genmu-Senki-Leda/", AnimeCastQuery.anime(.aniListID(2196))),
        ("https://anilist.co/anime/2196", .anime(.aniListID(2196))),
        ("  anilist.co/anime/2196?tab=characters ", .anime(.aniListID(2196))),
        ("HTTPS://WWW.AniList.co/anime/2196#top", .anime(.aniListID(2196))),
        ("https://myanimelist.net/anime/1/Cowboy_Bebop?q=bebop&cat=anime", .anime(.myAnimeListID(1))),
        ("http://www.myanimelist.net/anime/1/", .anime(.myAnimeListID(1))),
        ("https://myanimelist.net/anime.php?id=1", .anime(.myAnimeListID(1))),
        ("Yohko Leda", .titleSearch("Yohko Leda")),
        (" 86 ", .titleSearch("86")),
        ("Re:Zero / Starting Life", .titleSearch("Re:Zero / Starting Life")),
    ])
    func parsing(input: String, expected: AnimeCastQuery) throws {
        #expect(try AnimeCastQuery(parsing: input) == expected)
    }

    @Test("Links without an anime page and empty text explain themselves", arguments: [
        "https://anilist.co/manga/30002/Berserk/", "https://myanimelist.net/character/1/Spike", "https://example.com/anime/1",
        "https://anilist.co/anime/99999999999999999999999", "anilist.co", "https://anilist.co/anime/12abc",
    ])
    func unsupported(input: String) {
        #expect(throws: AnimeCastImportError.unsupportedLink) { try AnimeCastQuery(parsing: input) }
        #expect(throws: AnimeCastImportError.emptyInput) { try AnimeCastQuery(parsing: " \n") }
    }

    // MARK: Search

    @Test("A title lists every match in AniList's order, with what tells them apart")
    func aniListSearch() async throws {
        let service = FakeService { request in
            let (query, variables) = try Self.body(request)
            #expect(query.contains("sort: [SEARCH_MATCH, POPULARITY_DESC]") && query.contains("type: ANIME"))
            #expect(variables["search"] as? String == "Yohko" && variables["perPage"] as? Int == 10 && variables.count == 2)
            return Self.aniListResults([
                #""id":10,"idMal":77,"title":{"english":"Devil Hunter Yohko","romaji":"Mamono Hunter Youko","native":"魔物ハンター妖子"},"format":"OVA","seasonYear":1990,"startDate":{"year":1990},"episodes":6"#,
                #""id":11,"idMal":null,"title":{"english":"  ","romaji":"Soreyuke! Uchuu Senkan Yamamoto Yohko","native":"それゆけ!宇宙戦艦ヤマモト・ヨーコ"},"format":"TV","seasonYear":null,"startDate":{"year":1999},"episodes":26"#,
                #""id":12,"title":{"english":"YOHKO","romaji":"Yohko","native":"ｙｏｈｋｏ"},"format":"TV_SHORT","episodes":1"#,
                #""id":10,"idMal":77,"title":{"english":"Devil Hunter Yohko"},"format":"OVA""#,
            ])
        }
        let results = try await service.engine.search(title: "Yohko")
        #expect(results.map(\.id) == [AnimeReference(aniListID: 10, myAnimeListID: 77), .aniListID(11), .aniListID(12)], "each anime once")
        #expect(results.map(\.title) == ["Devil Hunter Yohko", "Soreyuke! Uchuu Senkan Yamamoto Yohko", "YOHKO"])
        // A name that only differs in case or width is not shown again.
        #expect(results.map(\.otherTitles) == [["Mamono Hunter Youko", "魔物ハンター妖子"], ["それゆけ!宇宙戦艦ヤマモト・ヨーコ"], []])
        #expect(results.map(\.details) == ["OVA · 1990 · 6 eps", "TV · 1999 · 26 eps", "TV Short · 1 ep"])
        #expect(results.allSatisfy { $0.source == .aniList })
        #expect(await service.requests.count == 1)
    }

    @Test("A search that AniList can't answer asks Tenrai", arguments: [429, 500, nil])
    func tenraiSearch(aniList: Int?) async throws {
        let service = FakeService { request in
            guard try Self.source(of: request) == .tenrai else { return try Self.failing(aniList) { Self.aniListResults([]) } }
            let parts = try #require(request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
            #expect(parts.scheme == "https" && parts.path == "/v1/anime")
            #expect(parts.queryItems == [URLQueryItem(name: "q", value: "Bebop & friends"), URLQueryItem(name: "limit", value: "10")])
            return Data(Self.tenraiResults.utf8)
        }
        let results = try await service.engine.search(title: "Bebop & friends")
        #expect(results.map(\.id) == [.myAnimeListID(1), .myAnimeListID(5), .myAnimeListID(77)], "each anime once, in Tenrai's order")
        #expect(results.map(\.title) == ["Cowboy Bebop", "Cowboy Bebop: The Movie", "Mamono Hunter Youko"])
        #expect(results.map(\.otherTitles) == [["カウボーイビバップ"], ["Cowboy Bebop: Tengoku no Tobira", "カウボーイビバップ 天国の扉"], []])
        // The last one has no `year`, only an air date.
        #expect(results.map(\.details) == ["TV · 1998 · 26 eps", "Movie · 2001 · 1 ep", "OVA · 1990 · 1 ep"])
        #expect(results.allSatisfy { $0.source == .tenrai && $0.source.title == "Tenrai" })
        #expect(await service.sources == [.aniList, .tenrai])
    }

    @Test("A search that Tenrai can't answer either asks jikan-edge", arguments: [429, 503, 404, nil])
    func jikanEdgeSearch(tenrai: Int?) async throws {
        let service = FakeService { request in
            switch try Self.source(of: request) {
            case .aniList: throw RemoteServerDiscoveryError.httpError(429)
            case .tenrai: return try Self.failing(tenrai) { Data("<html>".utf8) }
            case .jikanEdge:
                let parts = try #require(request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
                #expect(parts.scheme == "https" && parts.path == "/v1/anime")
                #expect(parts.queryItems == [URLQueryItem(name: "q", value: "Bebop")])
                return Data(Self.jikanEdgeResults.utf8)
            }
        }
        let results = try await service.engine.search(title: "Bebop")
        #expect(results.map(\.id) == [.myAnimeListID(5), .myAnimeListID(1)])
        // Its search has the romaji title and the first air date only.
        #expect(results.map(\.title) == ["Cowboy Bebop: Tengoku no Tobira", "Cowboy Bebop"] && results.allSatisfy(\.otherTitles.isEmpty))
        #expect(results.map(\.details) == ["Movie · 2001 · 1 ep", "TV · 1998 · 26 eps"])
        #expect(results.allSatisfy { $0.source == .jikanEdge && $0.source.title == "jikan-edge" })
        #expect(await service.sources == [.aniList, .tenrai, .jikanEdge])
    }

    @Test("A long list of matches stops at ten")
    func manyResults() async throws {
        let anime = (1...50).map { #"{"malId":\#($0),"title":"Show \#($0)"}"# }.joined(separator: ",")
        let service = FakeService { request in
            guard try Self.source(of: request) == .jikanEdge else { throw RemoteServerDiscoveryError.httpError(503) }
            return Data(#"{"data":[\#(anime)],"meta":{"cached":true}}"#.utf8)
        }
        #expect(try await service.engine.search(title: "Show").map(\.title) == (1...10).map { "Show \($0)" })
    }

    @Test("A failed search reports the answer that helps most", arguments: [
        ([nil, 500, 503], AnimeCastImportError.notFound), ([500, nil, 503], .notFound), ([500, 503, nil], .notFound),
        ([503, 500, 500], .unavailable(.aniList, status: 503)), ([429, 429, 429], .rateLimited),
    ] as [([Int?], AnimeCastImportError)])
    func failedSearch(statuses: [Int?], expected: AnimeCastImportError) async {
        let service = FakeService { request in
            let source = try Self.source(of: request)
            return try Self.failing(statuses[AnimeCastSource.allCases.firstIndex(of: source)!]) {
                source == .aniList ? Self.aniListResults([]) : Data(#"{"data":[]}"#.utf8)
            }
        }
        await #expect(throws: expected) { try await service.engine.search(title: "Leda") }
        #expect(await service.sources == AnimeCastSource.allCases)
    }

    @Test("The chosen result loads its own cast, also when AniList stops answering")
    func resultToCast() async throws {
        let service = FakeService { request in
            guard try Self.body(request).query.contains("SEARCH_MATCH") else {
                let variables = try Self.variables(request)
                #expect(variables["id"] as? Int == 11 && variables["idMal"] == nil && variables["search"] == nil)
                return Self.aniList(more: false, [Self.edge("MAIN", 1, "Yohko Yamamoto")])
            }
            return Self.aniListResults([
                #""id":10,"idMal":76,"title":{"english":"Yohko"},"format":"OVA""#, #""id":11,"idMal":77,"title":{"english":"Yohko"},"format":"TV""#,
            ])
        }
        let show = try #require(try await service.engine.search(title: "Yohko").last)
        #expect(try await service.engine.cast(for: show.id).members.map(\.name) == ["Yohko Yamamoto"])

        let fallback = FakeService { request in
            if try Self.source(of: request) == .aniList { throw RemoteServerDiscoveryError.httpError(500) }
            let path = try #require(request.url?.path())
            #expect(path.contains("/77"), "the same anime on MyAnimeList")
            return Data((path.hasSuffix("characters") ? Self.tenraiCharacters : Self.tenraiAnime).utf8)
        }
        #expect(try await fallback.engine.cast(for: show.id).source == .tenrai)
    }

    // MARK: AniList

    @Test("Pages are merged once each, then sorted Main, Supporting, Background")
    func aniListPages() async throws {
        let service = FakeService { request in
            let variables = try Self.variables(request)
            switch variables["page"] as? Int {
            case 1:
                #expect(variables["idMal"] as? Int == 8 && variables["id"] == nil && variables["search"] == nil)
                return Self.aniList(more: true, [
                    Self.edge("SUPPORTING", 3, "Zell", first: "Zell"),
                    Self.edge("MAIN", 1, "Yohko Asagiri", first: "Yohko", last: "Asagiri", native: "朝霧陽子", alternative: ["Warrior of Leda", ""]),
                ])
            case 2:
                // A later page asks for the anime that was found.
                #expect(variables["id"] as? Int == 2196 && variables["idMal"] == nil)
                return Self.aniList(more: false, [
                    Self.edge("BACKGROUND", 4, "Guard"),
                    Self.edge("MAIN", 1, "Yohko Asagiri"),
                    Self.edge("MAIN", 2, "Yoni"),
                ])
            default: throw URLError(.badURL)
            }
        }
        let cast = try await service.engine.cast(for: .myAnimeListID(8))
        #expect(cast.anime.title == "Leda: The Fantastic Adventure of Yohko")
        #expect(cast.anime.otherTitles == ["Genmu Senki Leda", "幻夢戦記レダ"] && cast.anime.details == "OVA · 1985 · 1 ep")
        #expect(cast.source == .aniList && !cast.isPartial)
        #expect(cast.members.map(\.name) == ["Yohko Asagiri", "Yoni", "Zell", "Guard"])
        #expect(cast.members.map(\.role) == [.main, .main, .supporting, .background])
        #expect(cast.members[0].nativeName == "朝霧陽子" && cast.members[0].alternativeNames == ["Warrior of Leda"])
        #expect(await service.requests.allSatisfy { $0.httpMethod == "POST" && $0.url == AnimeCastImportEngine.aniListURL })
        #expect(await service.requests.count == 2)
    }

    @Test("Loading stops after three pages, and a failed later page keeps the main cast")
    func aniListLimits() async throws {
        let endless = FakeService { request in
            let page = try #require(try Self.variables(request)["page"] as? Int)
            return Self.aniList(more: true, [Self.edge("MAIN", page, "Person \(page)")])
        }
        let long = try await endless.engine.cast(for: .aniListID(1))
        #expect(long.members.count == 3 && long.isPartial)
        #expect(await endless.requests.count == 3)

        let broken = FakeService { request in
            guard try Self.variables(request)["page"] as? Int == 1 else { throw RemoteServerDiscoveryError.httpError(429) }
            return Self.aniList(more: true, [Self.edge("MAIN", 1, "Yoni")])
        }
        let partial = try await broken.engine.cast(for: .aniListID(1))
        #expect(partial.members.map(\.name) == ["Yoni"] && partial.isPartial)
    }

    // MARK: Tenrai and jikan-edge

    @Test("A MAL link asks AniList, then Tenrai, then jikan-edge", arguments: [(404, nil), (429, nil), (500, 429), (429, 503), (500, 404)] as [(Int, Int?)])
    func myAnimeListCast(aniList: Int, tenrai: Int?) async throws {
        let service = FakeService { request in
            let source = try Self.source(of: request)
            if source == .aniList {
                #expect(try Self.variables(request)["idMal"] as? Int == 1)
                throw RemoteServerDiscoveryError.httpError(aniList)
            }
            let path = try #require(request.url?.path())
            #expect(request.httpMethod == "GET" && ["/v1/anime/1", "/v1/anime/1/characters"].contains(path) && request.url?.query() == nil)
            if source == .tenrai {
                return try Self.failing(tenrai) { Data((path.hasSuffix("characters") ? Self.tenraiCharacters : Self.tenraiAnime).utf8) }
            }
            return Data((path.hasSuffix("characters") ? Self.jikanEdgeCharacters : Self.jikanEdgeAnime).utf8)
        }
        let cast = try await service.engine.cast(for: .myAnimeListID(1))
        #expect(cast.source == (tenrai == nil ? .tenrai : .jikanEdge) && cast.anime.id == .myAnimeListID(1))
        #expect(cast.anime.title == "Cowboy Bebop" && cast.anime.otherTitles == ["カウボーイビバップ"])
        #expect(cast.anime.details == "TV · 1998 · 26 eps" && !cast.isPartial)
        // Tenrai nests the character and jikan-edge doesn't. Both write "Last, First".
        #expect(cast.members.map(\.name) == ["Jet Black", "Spike Spiegel", "Edward Wong Hau Pepelu Tivrusky IV", "Actress", "Ein"])
        #expect(cast.members.map(\.id) == [3, 1, 16, 131427, 4])
        #expect(cast.members.map(\.role) == [.main, .main, .main, .supporting, .supporting])
        #expect(cast.members[1].givenName == "Spike" && cast.members[1].familyName == "Spiegel")
        // Without a comma nothing says which word is the family name.
        #expect(cast.members[4].givenName == nil && cast.members[4].familyName == nil)
        // The characters, then the title for the heading.
        #expect(await service.sources == (tenrai == nil ? [.aniList, .tenrai, .tenrai] : [.aniList, .tenrai, .jikanEdge, .jikanEdge]))
    }

    @Test("An empty cast asks the next service, and a missing title doesn't lose the characters")
    func partialAnswers() async throws {
        let service = FakeService { request in
            switch try Self.source(of: request) {
            case .aniList: return Self.aniList(more: false, [])
            case .tenrai: return Data(#"{"data":[]}"#.utf8)
            case .jikanEdge:
                guard request.url?.path().hasSuffix("characters") == true else { throw RemoteServerDiscoveryError.httpError(500) }
                return Data(Self.jikanEdgeCharacters.utf8)
            }
        }
        let cast = try await service.engine.cast(for: .myAnimeListID(1))
        #expect(cast.source == .jikanEdge && cast.members.count == 5 && cast.anime.title == "MyAnimeList 1" && cast.anime.details.isEmpty)
        #expect(await service.sources == [.aniList, .tenrai, .jikanEdge, .jikanEdge])

        let empty = FakeService { try Self.source(of: $0) == .aniList ? Self.aniList(more: false, []) : Data(#"{"data":[]}"#.utf8) }
        await #expect(throws: AnimeCastImportError.noCharacters) { try await empty.engine.cast(for: .myAnimeListID(1)) }
    }

    @Test("A MAL link AniList knows never reaches the other services")
    func aniListAnswersMAL() async throws {
        let service = FakeService { _ in Self.aniList(more: false, [Self.edge("MAIN", 1, "Yoni")]) }
        #expect(try await service.engine.cast(for: .myAnimeListID(2196)).source == .aniList)
        #expect(await service.requests.count == 1)
    }

    @Test("A service that says how long to wait is left alone until then")
    func retryAfter() async throws {
        let clock = FakeClock()
        let service = FakeService { request in
            switch try Self.source(of: request) {
            case .aniList: throw RemoteServerDiscoveryError.httpError(500)
            case .tenrai: throw HTTPRateLimit(retryAfter: .seconds(30))
            case .jikanEdge: return Data(Self.jikanEdgeResults.utf8)
            }
        }
        let engine = AnimeCastImportEngine(waits: AnimeServiceWaits { clock.now }) { try await service.respond(to: $0) }
        func asked() async throws -> [AnimeCastSource] {
            let before = await service.sources.count
            #expect(try await engine.search(title: "Bebop").first?.source == .jikanEdge)
            return Array(await service.sources.dropFirst(before))
        }
        #expect(try await asked() == [.aniList, .tenrai, .jikanEdge])
        clock.advance(by: .seconds(29))
        #expect(try await asked() == [.aniList, .jikanEdge])
        clock.advance(by: .seconds(1))
        #expect(try await asked() == [.aniList, .tenrai, .jikanEdge])

        // A wrong header can't turn a service off for good.
        let waits = AnimeServiceWaits { clock.now }
        waits.pause(.aniList, for: .seconds(86_400 * 365))
        #expect(waits.isPaused(.aniList) && !waits.isPaused(.tenrai))
        clock.advance(by: AnimeServiceWaits.longest)
        #expect(!waits.isPaused(.aniList))
    }

    @Test("Retry-After is read as seconds or as a date")
    func retryAfterHeader() {
        let now = Date(timeIntervalSince1970: 1_798_000_000)
        func wait(_ header: String?) -> Duration? { HTTPRateLimit(header: header, now: now)?.retryAfter }
        #expect(wait("30") == .seconds(30) && wait(" 0 ") == .zero && wait("-5") == .zero)
        #expect(wait("Wed, 23 Dec 2026 04:27:40 GMT") == .seconds(60) && wait("Tue, 22 Dec 2026 04:26:40 GMT") == .zero)
        #expect(wait(nil) == nil && wait("") == nil && wait("soon") == nil)
    }

    @Test("Only the live services are asked, and nothing in the app names the old host")
    func hosts() throws {
        #expect([AnimeCastImportEngine.aniListURL, AnimeCastImportEngine.tenraiURL, AnimeCastImportEngine.jikanEdgeURL].map(\.absoluteString)
                == ["https://graphql.anilist.co", "https://api.tenrai.org/v1/anime", "https://jikan.lucashdo.com/v1/anime"])
        let old = ["api", "jikan", "moe"].joined(separator: ".")
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for folder in ["Sources", "Tests", "docs", "worker/src"] {
            let files = try #require(FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where ["swift", "md", "py"].contains(file.pathExtension) {
                #expect(try !String(contentsOf: file, encoding: .utf8).contains(old), "\(file.lastPathComponent)")
            }
        }
    }

    @Test("Names keep one order", arguments: [
        ("Yamamoto, Yohko", "Yohko Yamamoto"), ("Mew", "Mew"), ("Spike Spiegel", "Spike Spiegel"),
        (" Asagiri ,  Yohko ", "Yohko Asagiri"), ("Mew,", "Mew"), ("Smith, John, Jr.", "Smith, John, Jr."),
    ])
    func westernOrder(raw: String, expected: String) {
        #expect(AnimeCastImportEngine.westernOrder(raw).name == expected)
    }

    // MARK: Errors

    @Test("Connection and server errors read clearly", arguments: [
        (URLError(.notConnectedToInternet) as any Error, AnimeCastImportError.offline),
        (URLError(.timedOut), .timedOut),
        (URLError(.cannotFindHost), .unreachable(.aniList)),
        (HTTPRateLimit(retryAfter: .seconds(5)), .rateLimited),
        (URLError(.dataLengthExceedsMaximum), .tooLarge),
        (RemoteServerDiscoveryError.httpError(429), .rateLimited),
        (RemoteServerDiscoveryError.httpError(404), .notFound),
        (RemoteServerDiscoveryError.httpError(503), .unavailable(.aniList, status: 503)),
    ])
    func errors(thrown: any Error, expected: AnimeCastImportError) async {
        let service = FakeService { _ in throw thrown }
        await #expect(throws: expected) { try await service.engine.cast(for: .aniListID(1)) }
        #expect(expected.errorDescription?.isEmpty == false)
    }

    @Test("No answer, no characters and unreadable data are told apart, and offline never tries twice")
    func emptyAnswers() async {
        await #expect(throws: AnimeCastImportError.notFound) {
            try await FakeService { _ in Data(#"{"data":{"Media":null}}"#.utf8) }.engine.cast(for: .aniListID(1))
        }
        await #expect(throws: AnimeCastImportError.noCharacters) {
            try await FakeService { _ in Self.aniList(more: false, []) }.engine.cast(for: .aniListID(1))
        }
        await #expect(throws: AnimeCastImportError.unavailable(.aniList, status: nil)) {
            try await FakeService { _ in Data("<html>".utf8) }.engine.cast(for: .aniListID(1))
        }
        let offline = FakeService { _ in throw URLError(.notConnectedToInternet) }
        await #expect(throws: AnimeCastImportError.offline) { try await offline.engine.cast(for: .myAnimeListID(1)) }
        await #expect(throws: AnimeCastImportError.offline) { try await offline.engine.search(title: "Leda") }
        #expect(await offline.requests.count == 2)
    }

    @Test("A service whose address is gone doesn't stop the others", arguments: [URLError.Code.cannotFindHost, .networkConnectionLost, .timedOut])
    func goneService(code: URLError.Code) async throws {
        let service = FakeService { request in
            guard try Self.source(of: request) == .jikanEdge else { throw URLError(code) }
            return Data(Self.jikanEdgeResults.utf8)
        }
        #expect(try await service.engine.search(title: "Bebop").count == 2)
        #expect(await service.sources == AnimeCastSource.allCases)
    }

    @Test("Cancel stops before the next request")
    func cancellation() async {
        let service = FakeService { _ in
            withUnsafeCurrentTask { $0?.cancel() }
            throw URLError(.cancelled)
        }
        await #expect(throws: CancellationError.self) {
            try await Task { try await service.engine.cast(for: .myAnimeListID(1)) }.value
        }
        #expect(await service.requests.count == 1)
    }

    // MARK: What is added

    private let yohko = AnimeCastMember(
        id: 1, name: "Yohko Yamamoto", givenName: "Yohko", familyName: "Yamamoto", nativeName: "山本洋子",
        alternativeNames: ["Yoko"], role: .main
    )
    private let brother = AnimeCastMember(id: 2, name: "Jo Yamamoto", givenName: "Jo", familyName: "Yamamoto", role: .supporting)

    @Test("Full, given and family names become terms, fragments and titles never do")
    func glossaryTerms() {
        func terms(_ name: String, _ given: String?, _ family: String?) -> [String] {
            AnimeCastImportPlan.glossaryTerms(for: AnimeCastMember(id: 1, name: name, givenName: given, familyName: family, role: .main))
        }
        #expect(terms("Yohko Yamamoto", "Yohko", "Yamamoto") == ["Yohko Yamamoto", "Yohko", "Yamamoto"])
        #expect(terms("Jo Yamamoto", "Jo", "Yamamoto") == ["Jo Yamamoto", "Yamamoto"])
        #expect(terms("Luffy Monkey D.", "Luffy", "Monkey D.") == ["Luffy Monkey D.", "Luffy", "Monkey"])
        #expect(terms("Mew", "Mew", nil) == ["Mew"])
        #expect(terms("Police Chief", nil, nil) == ["Police Chief"])
        #expect(terms("Lady Asagiri", "Lady", "Asagiri") == ["Lady Asagiri", "Asagiri"])
    }

    @Test("Existing cards and terms stay, and nothing is added twice")
    func deduplication() {
        let fresh = AnimeCastImportPlan(members: [yohko, brother, yohko], sheet: .empty, glossary: [], addsToSheet: true, addsToGlossary: true)
        #expect(fresh.characters.map(\.canonicalName) == ["Yohko Yamamoto", "Jo Yamamoto"])
        #expect(fresh.characters[0].japaneseName == "山本洋子" && fresh.characters[0].aliases == ["Yoko"])
        #expect(fresh.terms.map(\.term) == ["Yohko Yamamoto", "Yohko", "Yamamoto", "Jo Yamamoto"])
        #expect(fresh.terms[0].readingOrAlias == "山本洋子" && fresh.terms.allSatisfy { $0.category == "Name" })
        #expect(fresh.contributors == [1, 2])

        let again = AnimeCastImportPlan(
            members: [yohko, brother], sheet: ShowCharacterSheet(characters: fresh.characters), glossary: fresh.terms,
            addsToSheet: true, addsToGlossary: true
        )
        #expect(again.characters.isEmpty && again.terms.isEmpty && again.contributors.isEmpty)

        // Written by hand: family name first, other case, an alias, or only the Japanese name.
        for card in [CharacterSheetEntry(canonicalName: "yamamoto yohko"), CharacterSheetEntry(canonicalName: "Hime", aliases: ["Yohko Yamamoto"]),
                     CharacterSheetEntry(canonicalName: "Yoko", japaneseName: "山本洋子")] {
            let plan = AnimeCastImportPlan(
                members: [yohko], sheet: ShowCharacterSheet(characters: [card]), glossary: [ShowGlossaryEntry(term: "YOHKO", category: "Term")],
                addsToSheet: true, addsToGlossary: true
            )
            #expect(plan.characters.isEmpty && plan.terms.map(\.term) == ["Yohko Yamamoto", "Yamamoto"])
        }
    }

    @Test("Each destination can be left out")
    func destinations() {
        func plan(_ sheet: Bool, _ glossary: Bool) -> AnimeCastImportPlan {
            AnimeCastImportPlan(members: [yohko], sheet: .empty, glossary: [], addsToSheet: sheet, addsToGlossary: glossary)
        }
        #expect(plan(true, false).characters.count == 1 && plan(true, false).terms.isEmpty)
        #expect(plan(false, true).characters.isEmpty && plan(false, true).terms.count == 3)
        #expect(plan(false, false).contributors.isEmpty)
    }

    // MARK: Fixtures

    private actor FakeService {
        private(set) var requests: [URLRequest] = []
        private let answer: @Sendable (URLRequest) throws -> Data

        init(_ answer: @escaping @Sendable (URLRequest) throws -> Data) { self.answer = answer }

        nonisolated var engine: AnimeCastImportEngine { AnimeCastImportEngine { try await self.respond(to: $0) } }

        /// Who was asked, in order.
        var sources: [AnimeCastSource] { requests.compactMap { try? AnimeCastImportEngineTests.source(of: $0) } }

        func respond(to request: URLRequest) throws -> Data {
            requests.append(request)
            return try answer(request)
        }
    }

    private final class FakeClock: Sendable {
        private let time = Mutex(ContinuousClock.now)
        var now: ContinuousClock.Instant { time.withLock { $0 } }
        func advance(by duration: Duration) { time.withLock { $0 = $0.advanced(by: duration) } }
    }

    private static func source(of request: URLRequest) throws -> AnimeCastSource {
        switch request.url?.host() {
        case "graphql.anilist.co": .aniList
        case "api.tenrai.org": .tenrai
        case "jikan.lucashdo.com": .jikanEdge
        default: throw URLError(.badURL)
        }
    }

    /// Throws the HTTP status, or answers when there is none.
    private static func failing(_ status: Int?, _ answer: () -> Data) throws -> Data {
        if let status { throw RemoteServerDiscoveryError.httpError(status) }
        return answer()
    }

    private static func body(_ request: URLRequest) throws -> (query: String, variables: [String: Any]) {
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        return (try #require(json["query"] as? String), try #require(json["variables"] as? [String: Any]))
    }

    private static func variables(_ request: URLRequest) throws -> [String: Any] {
        let (query, variables) = try body(request)
        #expect(query.contains("sort: [ROLE, RELEVANCE, ID]"))
        return variables
    }

    private static func aniListResults(_ media: [String]) -> Data {
        Data(#"{"data":{"Page":{"media":[\#(media.map { "{\($0)}" }.joined(separator: ","))]}}}"#.utf8)
    }

    private static func edge(
        _ role: String, _ id: Int, _ full: String, first: String? = nil, last: String? = nil, native: String? = nil, alternative: [String] = []
    ) -> String {
        func text(_ value: String?) -> String { value.map { "\"\($0)\"" } ?? "null" }
        return """
        {"role":"\(role)","node":{"id":\(id),"name":{"full":\(text(full)),"first":\(text(first)),"last":\(text(last)),\
        "native":\(text(native)),"alternative":[\(alternative.map { text($0) }.joined(separator: ","))]}}}
        """
    }

    private static func aniList(more: Bool, _ edges: [String]) -> Data {
        Data("""
        {"data":{"Media":{"id":2196,"title":{"romaji":"Genmu Senki Leda","english":"Leda: The Fantastic Adventure of Yohko",\
        "native":"幻夢戦記レダ"},"format":"OVA","seasonYear":1985,"episodes":1,\
        "characters":{"pageInfo":{"hasNextPage":\(more)},"edges":[\(edges.joined(separator: ","))]}}}}
        """.utf8)
    }

    // MARK: Recorded answers

    // Cut from what both services answered on 22 December 2026, with their real field names and nesting.

    private static let tenraiListing = #"""
    {"mal_id":1,"url":"https://myanimelist.net/anime/1/Cowboy_Bebop",\#
    "titles":[{"type":"Default","title":"Cowboy Bebop"},{"type":"Japanese","title":"カウボーイビバップ"},{"type":"English","title":"Cowboy Bebop"}],\#
    "title":"Cowboy Bebop","title_english":"Cowboy Bebop","title_japanese":"カウボーイビバップ","title_synonyms":[],"type":"TV","episodes":26,\#
    "status":"Finished Airing","aired":{"from":"1998-04-03T00:00:00+00:00","to":"1999-04-24T00:00:00+00:00",\#
    "prop":{"from":{"day":3,"month":4,"year":1998},"to":{"day":24,"month":4,"year":1999}},"string":"Apr 3, 1998 to Apr 24, 1999"},"year":1998}
    """#
    private static let tenraiAnime = #"{"data":\#(tenraiListing)}"#
    private static let tenraiResults = #"""
    {"pagination":{"last_visible_page":1,"has_next_page":false,"current_page":1,"items":{"count":4,"total":4,"per_page":10}},"data":[
    \#(tenraiListing),
    {"mal_id":5,"url":"https://myanimelist.net/anime/5/Cowboy_Bebop__Tengoku_no_Tobira","title":"Cowboy Bebop: Tengoku no Tobira",\#
    "title_english":"Cowboy Bebop: The Movie","title_japanese":"カウボーイビバップ 天国の扉",\#
    "title_synonyms":["Cowboy Bebop: Knockin' on Heaven's Door"],"type":"Movie","episodes":1,"aired":{"from":"2001-09-01T00:00:00+00:00",\#
    "to":null,"prop":{"from":{"day":1,"month":9,"year":2001},"to":{"day":null,"month":null,"year":null}},"string":"Sep 1, 2001"},"year":2001},
    \#(tenraiListing),
    {"mal_id":77,"title":"Mamono Hunter Youko","title_english":null,"title_japanese":null,"type":"OVA","episodes":1,\#
    "aired":{"from":"1990-12-01T00:00:00+00:00","to":null},"year":null}
    ]}
    """#
    private static let tenraiCharacters = #"""
    {"data":[
    {"character":{"mal_id":131427,"url":"https://myanimelist.net/character/131427/Actress","name":"Actress"},"role":"Supporting","favorites":1,\#
    "voice_actors":[{"person":{"mal_id":28,"name":"Horie, Yui"},"language":"Japanese"}]},
    {"character":{"mal_id":4,"url":"https://myanimelist.net/character/4/Ein","name":"Ein"},"role":"Supporting","favorites":2462,"voice_actors":[]},
    {"character":{"mal_id":3,"url":"https://myanimelist.net/character/3/Jet_Black","name":"Black, Jet"},"role":"Main","favorites":2328,\#
    "voice_actors":[{"person":{"mal_id":357,"name":"Ishizuka, Unshou"},"language":"Japanese"}]},
    {"character":{"mal_id":1,"name":"Spiegel, Spike"},"role":"Main","favorites":49558,"voice_actors":[]},
    {"character":{"mal_id":16,"name":"Wong Hau Pepelu Tivrusky IV, Edward"},"role":"Main","favorites":6302,"voice_actors":[]}
    ]}
    """#

    private static let jikanEdgeAnime = #"""
    {"data":{"malId":1,"url":"https://myanimelist.net/anime/1/Cowboy_Bebop","title":"Cowboy Bebop","titleEnglish":"Cowboy Bebop",\#
    "titleJapanese":"カウボーイビバップ","titleSynonyms":[],"type":"TV","episodes":26,"status":"Finished Airing",\#
    "aired":{"from":"1998-04-03","to":"1999-04-24","string":"Apr 3, 1998 to Apr 24, 1999"},"year":1998},\#
    "meta":{"cached":true,"stale":false,"refreshFailed":false,"fetchedAt":"2026-12-22T20:35:17.032Z"}}
    """#
    private static let jikanEdgeResults = #"""
    {"data":[
    {"malId":5,"url":"https://myanimelist.net/anime/5/Cowboy_Bebop__Tengoku_no_Tobira","title":"Cowboy Bebop: Tengoku no Tobira","type":"Movie",\#
    "startDate":"2001-09-01","endDate":"2001-09-01","episodes":1,"rating":"R"},
    {"malId":1,"url":"https://myanimelist.net/anime/1/Cowboy_Bebop","title":"Cowboy Bebop","type":"TV","startDate":"1998-04-03",\#
    "endDate":"1999-04-24","episodes":26,"rating":"R"}
    ],"meta":{"cached":true,"stale":false,"refreshFailed":false,"fetchedAt":"2026-12-22T23:47:51.440Z",\#
    "pagination":{"page":1,"limit":50,"count":4,"total":null,"hasNextPage":false}}}
    """#
    private static let jikanEdgeCharacters = #"""
    {"data":[
    {"malId":131427,"name":"Actress","role":"Supporting","favorites":1,"voiceActors":[{"malId":28,"name":"Horie, Yui","language":"Japanese"}]},
    {"malId":4,"name":"Ein","role":"Supporting","favorites":2465,"voiceActors":[]},
    {"malId":3,"name":"Black, Jet","role":"Main","favorites":2330,"voiceActors":[{"malId":357,"name":"Ishizuka, Unshou","language":"Japanese"}]},
    {"malId":1,"name":"Spiegel, Spike","role":"Main","favorites":49578,"voiceActors":[]},
    {"malId":16,"name":"Wong Hau Pepelu Tivrusky IV, Edward","role":"Main","favorites":6306,"voiceActors":[]}
    ],"meta":{"cached":true,"stale":false,"refreshFailed":false,"fetchedAt":"2026-12-22T20:22:39.078Z"}}
    """#
}
