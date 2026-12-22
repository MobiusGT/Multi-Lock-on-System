import Foundation
import Testing
@testable import MultiLockOnSystemKit

/// Every answer comes from the fixtures below. Nothing here touches the network.
@Suite("17e AniList / MAL cast import")
struct AnimeCastImportEngineTests {
    // MARK: Links and titles

    @Test("Links work with and without scheme, slug and query", arguments: [
        ("https://anilist.co/anime/2196/Genmu-Senki-Leda/", AnimeCastQuery.aniListID(2196)),
        ("https://anilist.co/anime/2196", .aniListID(2196)),
        ("  anilist.co/anime/2196?tab=characters ", .aniListID(2196)),
        ("HTTPS://WWW.AniList.co/anime/2196#top", .aniListID(2196)),
        ("https://myanimelist.net/anime/1/Cowboy_Bebop?q=bebop&cat=anime", .myAnimeListID(1)),
        ("http://www.myanimelist.net/anime/1/", .myAnimeListID(1)),
        ("https://myanimelist.net/anime.php?id=1", .myAnimeListID(1)),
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

    // MARK: AniList

    @Test("Pages are merged once each, then sorted Main, Supporting, Background")
    func aniListPages() async throws {
        let service = FakeService { request in
            let variables = try Self.variables(request)
            switch variables["page"] as? Int {
            case 1:
                #expect(variables["search"] as? String == "Leda" && variables["id"] == nil && variables["idMal"] == nil)
                return Self.aniList(more: true, [
                    Self.edge("SUPPORTING", 3, "Zell", first: "Zell"),
                    Self.edge("MAIN", 1, "Yohko Asagiri", first: "Yohko", last: "Asagiri", native: "朝霧陽子", alternative: ["Warrior of Leda", ""]),
                ])
            case 2:
                // A later page asks for the anime that was found.
                #expect(variables["id"] as? Int == 2196 && variables["search"] == nil)
                return Self.aniList(more: false, [
                    Self.edge("BACKGROUND", 4, "Guard"),
                    Self.edge("MAIN", 1, "Yohko Asagiri"),
                    Self.edge("MAIN", 2, "Yoni"),
                ])
            default: throw URLError(.badURL)
            }
        }
        let cast = try await service.engine.cast(for: .titleSearch("Leda"))
        #expect(cast.title == "Leda: The Fantastic Adventure of Yohko" && cast.nativeTitle == "幻夢戦記レダ")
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

    // MARK: Jikan

    @Test("A MAL link asks AniList first, then Jikan", arguments: [404, 429, 500])
    func jikanFallback(status: Int) async throws {
        let service = FakeService { request in
            let path = try #require(request.url?.path())
            if request.url?.host() == "graphql.anilist.co" {
                #expect(try Self.variables(request)["idMal"] as? Int == 77)
                throw RemoteServerDiscoveryError.httpError(status)
            }
            return Data((path.hasSuffix("/77/characters") ? Self.jikanCharacters : Self.jikanAnime).utf8)
        }
        let cast = try await service.engine.cast(for: .myAnimeListID(77))
        #expect(cast.source == .myAnimeList && cast.source.title == "MyAnimeList (Jikan)")
        #expect(cast.title == "Devil Hunter Yohko" && cast.nativeTitle == "魔物ハンター妖子")
        #expect(cast.members.map(\.name) == ["Yohko Yamamoto", "Mew", "Spike Spiegel", "Police Chief"])
        #expect(cast.members.map(\.role) == [.main, .main, .supporting, .background])
        #expect(cast.members[0].givenName == "Yohko" && cast.members[0].familyName == "Yamamoto")
        // Without a comma nothing says which word is the family name.
        #expect(cast.members[2].givenName == nil && cast.members[2].familyName == nil)
    }

    @Test("A MAL link AniList knows never reaches Jikan")
    func aniListAnswersMAL() async throws {
        let service = FakeService { _ in Self.aniList(more: false, [Self.edge("MAIN", 1, "Yoni")]) }
        #expect(try await service.engine.cast(for: .myAnimeListID(2196)).source == .aniList)
        #expect(await service.requests.count == 1)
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
        #expect(await offline.requests.count == 1)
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

        private func respond(to request: URLRequest) throws -> Data {
            requests.append(request)
            return try answer(request)
        }
    }

    private static func variables(_ request: URLRequest) throws -> [String: Any] {
        let body = try #require(request.httpBody)
        let json = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect((json["query"] as? String)?.contains("sort: [ROLE, RELEVANCE, ID]") == true)
        return try #require(json["variables"] as? [String: Any])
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
        "native":"幻夢戦記レダ"},"characters":{"pageInfo":{"hasNextPage":\(more)},"edges":[\(edges.joined(separator: ","))]}}}}
        """.utf8)
    }

    private static let jikanCharacters = """
    {"data":[
      {"character":{"mal_id":4,"url":"x","name":"Police Chief"},"role":"Background","voice_actors":[]},
      {"character":{"mal_id":3,"name":"Spike Spiegel"},"role":"Supporting"},
      {"character":{"mal_id":1,"name":"Yamamoto, Yohko"},"role":"Main"},
      {"character":{"mal_id":2,"name":"Mew"},"role":"Main"}
    ]}
    """
    private static let jikanAnime = """
    {"data":{"mal_id":77,"title":"Mamono Hunter Youko","title_english":"Devil Hunter Yohko","title_japanese":"魔物ハンター妖子"}}
    """
}
