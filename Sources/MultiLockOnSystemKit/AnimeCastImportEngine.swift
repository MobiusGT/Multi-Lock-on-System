import Foundation
import Synchronization

// MARK: - 17e Import a cast from AniList or MyAnimeList

/// One exact anime, by its number on either service. A search result usually has both.
public struct AnimeReference: Codable, Hashable, Sendable {
    public var aniListID: Int?
    public var myAnimeListID: Int?

    public init(aniListID: Int? = nil, myAnimeListID: Int? = nil) {
        self.aniListID = aniListID
        self.myAnimeListID = myAnimeListID
    }
}

/// What someone typed or pasted into **Import from AniList / MAL…**.
public enum AnimeCastQuery: Equatable, Sendable {
    case anime(AnimeReference)
    /// Several anime can match, so the person picks one.
    case titleSearch(String)

    /// Accepts `https://anilist.co/anime/<id>/…`, `https://myanimelist.net/anime/<id>/…` (with or without a scheme,
    /// slug or query) and otherwise searches by title. Links to anything else explain themselves.
    public init(parsing raw: String) throws(AnimeCastImportError) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw .emptyInput }
        let link = /(?i)^(?:https?:\/\/)?(?:www\.)?(anilist\.co|myanimelist\.net)(\/.*)?$/
        if let match = text.wholeMatch(of: link) {
            let path = String(match.output.2 ?? "")
            // MyAnimeList also has `/anime.php?id=1`.
            guard let id = path.prefixMatch(of: /(?i)\/anime\/(\d+)(?![^\/?#])/)?.output.1
                    ?? path.prefixMatch(of: /(?i)\/anime\.php\?(?:[^#]*&)?id=(\d+)/)?.output.1,
                  let number = Int(id), number > 0 else { throw .unsupportedLink }
            self = .anime(
                match.output.1.lowercased() == "anilist.co" ? AnimeReference(aniListID: number) : AnimeReference(myAnimeListID: number)
            )
            return
        }
        guard !text.contains("://") else { throw .unsupportedLink }
        self = .titleSearch(text)
    }
}

public enum AnimeCastRole: String, CaseIterable, Identifiable, Sendable {
    case main, supporting, background

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .main: "Main"
        case .supporting: "Supporting"
        case .background: "Background"
        }
    }

    /// Unknown roles count as background, so nobody is lost.
    init(_ raw: String?) {
        self = AnimeCastRole(rawValue: raw?.lowercased() ?? "") ?? .background
    }
}

/// The services that can answer, in the order they are asked. Tenrai and jikan-edge both have MyAnimeList's data.
public enum AnimeCastSource: String, CaseIterable, Sendable {
    case aniList
    case tenrai
    case jikanEdge

    public var title: String {
        switch self {
        case .aniList: "AniList"
        case .tenrai: "Tenrai"
        case .jikanEdge: "jikan-edge"
        }
    }
}

public struct AnimeCastMember: Equatable, Identifiable, Sendable {
    public var id: Int
    /// Given name first: `Yohko Yamamoto`.
    public var name: String
    public var givenName: String?
    public var familyName: String?
    public var nativeName: String?
    public var alternativeNames: [String]
    public var role: AnimeCastRole

    public init(
        id: Int, name: String, givenName: String? = nil, familyName: String? = nil,
        nativeName: String? = nil, alternativeNames: [String] = [], role: AnimeCastRole
    ) {
        self.id = id
        self.name = name
        self.givenName = givenName
        self.familyName = familyName
        self.nativeName = nativeName
        self.alternativeNames = alternativeNames
        self.role = role
    }
}

/// What tells one anime from another with a similar name. A search lists these, and a cast has one as its heading.
public struct AnimeListing: Equatable, Identifiable, Sendable {
    public var id: AnimeReference
    /// The service that listed it.
    public var source: AnimeCastSource
    public var english: String?
    public var romaji: String?
    public var native: String?
    /// `TV`, `OVA`, `Movie` and so on.
    public var format: String?
    public var year: Int?
    public var episodes: Int?

    /// The English title, else the romaji one, else the Japanese one.
    public var title: String {
        titles.first ?? id.aniListID.map { "AniList \($0)" } ?? "MyAnimeList \(id.myAnimeListID ?? 0)"
    }

    /// The romaji and Japanese titles that say something new.
    public var otherTitles: [String] { Array(titles.dropFirst()) }

    /// `TV · 1999 · 26 eps`, without the parts that the service doesn't know.
    public var details: String {
        [format, year.map(String.init), episodes.map { "\($0) \($0 == 1 ? "ep" : "eps")" }].compactMap(\.self).joined(separator: " · ")
    }

    private var titles: [String] {
        var seen = Set<String>()
        return [english, romaji, native].compactMap(\.self).filter {
            seen.insert($0.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)).inserted
        }
    }
}

public struct AnimeCast: Equatable, Sendable {
    public var anime: AnimeListing
    /// Main, then Supporting, then Background.
    public var members: [AnimeCastMember]
    /// The show has more characters than were loaded.
    public var isPartial = false

    public var source: AnimeCastSource { anime.source }
}

public enum AnimeCastImportError: Error, Equatable, LocalizedError, Sendable {
    case emptyInput
    case unsupportedLink
    case offline
    case timedOut
    case rateLimited
    case notFound
    case noCharacters
    case tooLarge
    case unreachable(AnimeCastSource)
    case unavailable(AnimeCastSource, status: Int?)

    public var errorDescription: String? {
        switch self {
        case .emptyInput: "Enter an AniList link, a MyAnimeList link or a title."
        case .unsupportedLink: "This link has no anime page. Paste one like anilist.co/anime/… or myanimelist.net/anime/…"
        case .offline: "You’re offline. Check your internet connection and try again."
        case .timedOut: "The server took too long to answer. Try again."
        case .rateLimited: "Too many requests. Wait a minute and try again."
        case .notFound: "No anime was found. Check the link or try another spelling of the title."
        case .noCharacters: "This anime has no characters listed yet."
        case .tooLarge: "This cast is too large to load. Try the AniList link instead."
        case .unreachable(let source): "\(source.title) can’t be reached. Check your internet connection and try again."
        case let .unavailable(source, status):
            "\(source.title) is not available right now\(status.map { " (HTTP \($0))" } ?? ""). Try again later."
        }
    }
}

/// How long each service asked to wait after `429 Too Many Requests`. Until then the next service answers instead.
final class AnimeServiceWaits: Sendable {
    /// The services count every request of the app, so each import knows about the waits of the one before.
    static let shared = AnimeServiceWaits()
    /// A wrong header never turns a service off for long.
    static let longest = Duration.seconds(600)

    private let now: @Sendable () -> ContinuousClock.Instant
    private let ends = Mutex<[AnimeCastSource: ContinuousClock.Instant]>([:])

    init(now: @escaping @Sendable () -> ContinuousClock.Instant = { .now }) {
        self.now = now
    }

    func pause(_ source: AnimeCastSource, for delay: Duration) {
        let end = now().advanced(by: min(max(delay, .zero), Self.longest))
        ends.withLock { $0[source] = end }
    }

    func isPaused(_ source: AnimeCastSource) -> Bool {
        guard let end = ends.withLock({ $0[source] }) else { return false }
        return now() < end
    }
}

/// Finds an anime and loads its cast without an account or an API key: AniList first, then Tenrai, then jikan-edge.
public struct AnimeCastImportEngine: Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> Data

    static let perPage = 25
    static let maxPages = 3
    static let maxResults = 10
    static let aniListURL = URL(string: "https://graphql.anilist.co")!
    static let tenraiURL = URL(string: "https://api.tenrai.org/v1/anime")!
    static let jikanEdgeURL = URL(string: "https://jikan.lucashdo.com/v1/anime")!

    private let fetch: Fetch
    private let waits: AnimeServiceWaits

    public init() {
        self.init(waits: .shared) { try await BoundedHTTP.data(for: $0, limit: 2_097_152, reportsRetryAfter: true) }
    }

    public init(fetch: @escaping Fetch) {
        self.init(waits: AnimeServiceWaits(), fetch: fetch)
    }

    init(waits: AnimeServiceWaits, fetch: @escaping Fetch) {
        self.waits = waits
        self.fetch = fetch
    }

    /// Up to ten anime that match a title, the best match first. Throws `.notFound` when there are none.
    public func search(title: String) async throws -> [AnimeListing] {
        try await firstAnswer(from: AnimeCastSource.allCases) { source in
            switch source {
            case .aniList: try await aniListSearch(title)
            case .tenrai, .jikanEdge: try await myAnimeListSearch(title, source)
            }
        }
    }

    public func cast(for anime: AnimeReference) async throws -> AnimeCast {
        // Tenrai and jikan-edge only know MyAnimeList's numbers.
        try await firstAnswer(from: anime.myAnimeListID == nil ? [.aniList] : AnimeCastSource.allCases) { source in
            let cast = switch source {
            case .aniList: try await aniListCast(for: anime)
            case .tenrai, .jikanEdge: try await myAnimeListCast(id: anime.myAnimeListID ?? 0, source)
            }
            guard !cast.members.isEmpty else { throw AnimeCastImportError.noCharacters }
            return cast
        }
    }

    /// The openings and endings of an anime, with the episodes that have them. Only MyAnimeList lists them, so AniList is not
    /// asked, but its search results know MyAnimeList's number.
    public func themes(for anime: AnimeReference) async throws -> AnimeThemes {
        guard let id = anime.myAnimeListID else { throw AnimeCastImportError.notFound }
        return try await firstAnswer(from: [.tenrai, .jikanEdge]) { source in
            let page = Self.url(of: source).appending(path: String(id)).appending(path: "themes")
            let answer: MyAnimeListThemes = try await myAnimeList(page, source)
            return AnimeThemes(openings: (answer.openings ?? []).compactMap(\.theme), endings: (answer.endings ?? []).compactMap(\.theme))
        }
    }

    /// Asks one service after the other until one has what was asked for.
    private func firstAnswer<Answer>(
        from sources: [AnimeCastSource], _ ask: (AnimeCastSource) async throws -> Answer
    ) async throws -> Answer {
        var failures: [AnimeCastImportError] = []
        for source in sources {
            do {
                return try await ask(source)
            } catch let error as AnimeCastImportError {
                // Without a connection the next service can't answer either.
                guard error != .offline else { throw error }
                failures.append(error)
            }
        }
        // "There is none" says more than a service that didn't answer.
        throw [.noCharacters, .notFound].first(where: failures.contains) ?? failures.first ?? .notFound
    }

    /// Search results are in the order the service gave, each anime once.
    private static func results(_ listings: [AnimeListing]) throws -> [AnimeListing] {
        var seen = Set<AnimeReference>()
        let unique = listings.filter { seen.insert($0.id).inserted }
        guard !unique.isEmpty else { throw AnimeCastImportError.notFound }
        return Array(unique.prefix(maxResults))
    }

    // MARK: AniList

    private static let aniListFields = """
    id idMal title { english romaji native } format seasonYear startDate { year } episodes
    """

    private static let aniListSearchQuery = """
    query ($search: String, $perPage: Int) {
      Page(page: 1, perPage: $perPage) {
        media(search: $search, type: ANIME, sort: [SEARCH_MATCH, POPULARITY_DESC]) { \(aniListFields) }
      }
    }
    """

    private static let aniListCastQuery = """
    query ($id: Int, $idMal: Int, $page: Int, $perPage: Int) {
      Media(id: $id, idMal: $idMal, type: ANIME) {
        \(aniListFields)
        characters(page: $page, perPage: $perPage, sort: [ROLE, RELEVANCE, ID]) {
          pageInfo { hasNextPage }
          edges { role node { id name { full first last native alternative } } }
        }
      }
    }
    """

    private struct AniListVariables: Encodable {
        var id: Int?
        var idMal: Int?
        var search: String?
        var page: Int?
        var perPage = AnimeCastImportEngine.perPage
    }

    private struct AniListPayload: Decodable {
        struct Page: Decodable { let media: [Media?]? }
        struct Media: Decodable {
            struct Title: Decodable { let english: String?, romaji: String?, native: String? }
            struct StartDate: Decodable { let year: Int? }
            struct Characters: Decodable {
                struct PageInfo: Decodable { let hasNextPage: Bool? }
                let pageInfo: PageInfo?
                let edges: [Edge?]?
            }
            struct Edge: Decodable { let role: String?, node: Node? }
            struct Node: Decodable { let id: Int, name: Name? }
            struct Name: Decodable { let full: String?, first: String?, last: String?, native: String?, alternative: [String?]? }
            let id: Int
            let idMal: Int?
            let title: Title?
            let format: String?
            let seasonYear: Int?
            let startDate: StartDate?
            let episodes: Int?
            let characters: Characters?

            var listing: AnimeListing {
                AnimeListing(
                    id: AnimeReference(aniListID: id, myAnimeListID: idMal), source: .aniList,
                    english: cleaned(title?.english), romaji: cleaned(title?.romaji), native: cleaned(title?.native),
                    format: format.map { ["TV_SHORT": "TV Short", "MOVIE": "Movie", "SPECIAL": "Special", "MUSIC": "Music"][$0] ?? $0 },
                    year: seasonYear ?? startDate?.year, episodes: episodes
                )
            }
        }
        let Page: Page?
        let Media: Media?
    }

    private func aniListSearch(_ title: String) async throws -> [AnimeListing] {
        let answer = try await aniList(Self.aniListSearchQuery, AniListVariables(search: title, perPage: Self.maxResults))
        return try Self.results((answer?.Page?.media ?? []).compactMap { $0?.listing })
    }

    private func aniListCast(for anime: AnimeReference) async throws -> AnimeCast {
        var page = 1
        let first = try await aniListCastPage(
            AniListVariables(id: anime.aniListID, idMal: anime.aniListID == nil ? anime.myAnimeListID : nil, page: page)
        )
        var edges = first.characters?.edges ?? []
        var hasMore = first.characters?.pageInfo?.hasNextPage == true
        while hasMore, page < Self.maxPages {
            page += 1
            do {
                let next = try await aniListCastPage(AniListVariables(id: first.id, page: page))
                edges += next.characters?.edges ?? []
                hasMore = next.characters?.pageInfo?.hasNextPage == true
            } catch is AnimeCastImportError {
                // The main cast is on the first page. Keep it, and say that the list is not complete.
                break
            }
        }
        return AnimeCast(anime: first.listing, members: Self.sorted(edges.compactMap { $0.flatMap(Self.member) }), isPartial: hasMore)
    }

    private func aniListCastPage(_ variables: AniListVariables) async throws -> AniListPayload.Media {
        guard let media = try await aniList(Self.aniListCastQuery, variables)?.Media else { throw AnimeCastImportError.notFound }
        return media
    }

    private func aniList(_ query: String, _ variables: AniListVariables) async throws -> AniListPayload? {
        struct Body: Encodable { let query: String, variables: AniListVariables }
        struct Response: Decodable { let data: AniListPayload? }
        var request = URLRequest(url: Self.aniListURL, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(Body(query: query, variables: variables))
        let response: Response = try await load(request, from: .aniList)
        return response.data
    }

    private static func member(_ edge: AniListPayload.Media.Edge) -> AnimeCastMember? {
        guard let node = edge.node else { return nil }
        let given = cleaned(node.name?.first), family = cleaned(node.name?.last)
        guard let name = cleaned(node.name?.full) ?? cleaned([given, family].compactMap(\.self).joined(separator: " ")) else { return nil }
        return AnimeCastMember(
            id: node.id, name: name, givenName: given, familyName: family, nativeName: cleaned(node.name?.native),
            alternativeNames: (node.name?.alternative ?? []).compactMap(cleaned), role: AnimeCastRole(edge.role)
        )
    }

    // MARK: Tenrai and jikan-edge

    /// Both wrap their answer in `data`. Tenrai writes `mal_id` where jikan-edge writes `malId`.
    private struct MyAnimeListAnswer<Value: Decodable>: Decodable { let data: Value }

    private struct MyAnimeListAnime: Decodable {
        struct Aired: Decodable { let from: String? }
        let malId: Int
        /// The romaji title. A jikan-edge search has no other one.
        let title: String?, titleEnglish: String?, titleJapanese: String?
        let type: String?
        let year: Int?
        let episodes: Int?
        /// The first air date, where `year` is missing. A jikan-edge search calls it `startDate`.
        let aired: Aired?, startDate: String?

        func listing(from source: AnimeCastSource) -> AnimeListing {
            AnimeListing(
                id: AnimeReference(myAnimeListID: malId), source: source, english: cleaned(titleEnglish), romaji: cleaned(title),
                native: cleaned(titleJapanese), format: cleaned(type),
                year: year ?? (aired?.from ?? startDate).flatMap { Int($0.prefix(4)) }, episodes: episodes
            )
        }
    }

    private struct MyAnimeListCharacter: Decodable {
        struct Person: Decodable { let malId: Int?, name: String? }
        /// Tenrai nests the character. jikan-edge puts its number and name beside the role.
        let character: Person?
        let malId: Int?, name: String?
        let role: String?
    }

    private struct MyAnimeListThemes: Decodable {
        /// Tenrai has one line of text per song: `1: "Title" by Artist (eps 1-13)`. jikan-edge has the same in parts.
        struct Entry: Decodable {
            private struct Parts: Decodable { let title: String?, artist: String?, episodes: String? }
            let theme: AnimeTheme?

            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let line = try? value.decode(String.self) {
                    theme = AnimeTheme(listed: line)
                } else {
                    let parts = try value.decode(Parts.self)
                    theme = cleaned(parts.title).map {
                        AnimeTheme(title: $0, artist: cleaned(parts.artist), episodes: EpisodeSpan.parse(parts.episodes))
                    }
                }
            }
        }
        let openings: [Entry]?
        let endings: [Entry]?
    }

    private func myAnimeListSearch(_ title: String, _ source: AnimeCastSource) async throws -> [AnimeListing] {
        var query = [URLQueryItem(name: "q", value: title)]
        if source == .tenrai { query.append(URLQueryItem(name: "limit", value: String(Self.maxResults))) }
        let anime: [MyAnimeListAnime] = try await myAnimeList(Self.url(of: source).appending(queryItems: query), source)
        return try Self.results(anime.map { $0.listing(from: source) })
    }

    private func myAnimeListCast(id: Int, _ source: AnimeCastSource) async throws -> AnimeCast {
        let page = Self.url(of: source).appending(path: String(id))
        let entries: [MyAnimeListCharacter] = try await myAnimeList(page.appending(path: "characters"), source)
        let members = entries.compactMap { entry -> AnimeCastMember? in
            guard let id = entry.character?.malId ?? entry.malId, let raw = Self.cleaned(entry.character?.name ?? entry.name) else { return nil }
            let (name, given, family) = Self.westernOrder(raw)
            return AnimeCastMember(id: id, name: name, givenName: given, familyName: family, role: AnimeCastRole(entry.role))
        }
        var anime = AnimeListing(id: AnimeReference(myAnimeListID: id), source: source)
        if !members.isEmpty {
            do {
                let details: MyAnimeListAnime = try await myAnimeList(page, source)
                anime = details.listing(from: source)
            } catch is AnimeCastImportError {
                // The cast is what was asked for. Its title is only a heading.
            }
        }
        return AnimeCast(anime: anime, members: Self.sorted(members))
    }

    private func myAnimeList<Value: Decodable>(_ url: URL, _ source: AnimeCastSource) async throws -> Value {
        let answer: MyAnimeListAnswer<Value> = try await load(URLRequest(url: url, timeoutInterval: 15), from: source)
        return answer.data
    }

    private static func url(of source: AnimeCastSource) -> URL {
        switch source {
        case .aniList: aniListURL
        case .tenrai: tenraiURL
        case .jikanEdge: jikanEdgeURL
        }
    }

    /// `Yamamoto, Yohko` becomes `Yohko Yamamoto`. Names without a comma are already in order.
    static func westernOrder(_ raw: String) -> (name: String, given: String?, family: String?) {
        let parts = raw.split(separator: ",", omittingEmptySubsequences: false).map { cleaned(String($0)) }
        guard parts.count == 2, let family = parts[0], let given = parts[1] else {
            return (cleaned(raw.trimmingCharacters(in: CharacterSet(charactersIn: ", "))) ?? raw, nil, nil)
        }
        return ("\(given) \(family)", given, family)
    }

    // MARK: Shared

    private func load<Value: Decodable>(_ request: URLRequest, from source: AnimeCastSource) async throws -> Value {
        try Task.checkCancellation()
        guard !waits.isPaused(source) else { throw AnimeCastImportError.rateLimited }
        let data: Data
        do {
            data = try await fetch(request)
        } catch {
            try Task.checkCancellation()
            if let limit = error as? HTTPRateLimit { waits.pause(source, for: limit.retryAfter) }
            throw Self.importError(error, source: source)
        }
        let decoder = JSONDecoder()
        if source == .tenrai { decoder.keyDecodingStrategy = .convertFromSnakeCase }
        guard let value = try? decoder.decode(Value.self, from: data) else {
            throw AnimeCastImportError.unavailable(source, status: nil)
        }
        return value
    }

    private static func importError(_ error: any Error, source: AnimeCastSource) -> any Error {
        switch error {
        case let error as AnimeCastImportError: return error
        case is CancellationError: return error
        case is HTTPRateLimit: return AnimeCastImportError.rateLimited
        case RemoteServerDiscoveryError.httpError(let status):
            switch status {
            case 404: return AnimeCastImportError.notFound
            case 429: return AnimeCastImportError.rateLimited
            default: return AnimeCastImportError.unavailable(source, status: status)
            }
        case let error as URLError:
            switch error.code {
            case .cancelled: return CancellationError()
            case .timedOut: return AnimeCastImportError.timedOut
            case .dataLengthExceedsMaximum: return AnimeCastImportError.tooLarge
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff: return AnimeCastImportError.offline
            // One service can be gone while the others answer.
            case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .networkConnectionLost:
                return AnimeCastImportError.unreachable(source)
            default: return AnimeCastImportError.unavailable(source, status: nil)
            }
        default: return AnimeCastImportError.unavailable(source, status: nil)
        }
    }

    /// Main, Supporting, Background, each in the order the service gave. One character on two pages counts once.
    static func sorted(_ members: [AnimeCastMember]) -> [AnimeCastMember] {
        var seen = Set<Int>()
        let unique = members.filter { seen.insert($0.id).inserted }
        return AnimeCastRole.allCases.flatMap { role in unique.filter { $0.role == role } }
    }

    private static func cleaned(_ value: String?) -> String? {
        let text = (value ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return text.isEmpty ? nil : text
    }
}

// MARK: - What an import adds

/// The new Character Sheet cards and Show Glossary terms for some cast members. Entries that exist stay as they are.
public struct AnimeCastImportPlan: Equatable, Sendable {
    public private(set) var characters: [CharacterSheetEntry] = []
    public private(set) var terms: [ShowGlossaryEntry] = []
    /// Members that add something.
    public private(set) var contributors: Set<Int> = []

    public init(
        members: [AnimeCastMember], sheet: ShowCharacterSheet, glossary: [ShowGlossaryEntry],
        addsToSheet: Bool, addsToGlossary: Bool
    ) {
        var people = Set(sheet.characters.flatMap { [$0.canonicalName] + $0.aliases + [$0.japaneseName ?? ""] }.map(Self.key))
        var words = Set(glossary.flatMap { [$0.term, $0.readingOrAlias] }.map(Self.key))
        for member in members {
            if addsToSheet, people.isDisjoint(with: [member.name, member.nativeName ?? ""].map(Self.key).filter { !$0.isEmpty }) {
                people.formUnion([member.name, member.nativeName ?? ""].map(Self.key))
                characters.append(CharacterSheetEntry(
                    canonicalName: member.name, aliases: member.alternativeNames, japaneseName: member.nativeName
                ))
                contributors.insert(member.id)
            }
            guard addsToGlossary else { continue }
            for (offset, term) in Self.glossaryTerms(for: member).enumerated() where words.insert(Self.key(term)).inserted {
                terms.append(ShowGlossaryEntry(term: term, readingOrAlias: offset == 0 ? member.nativeName ?? "" : "", category: "Name"))
                contributors.insert(member.id)
            }
        }
    }

    /// The full name, then the given and family names when the service knows them. Initials and other fragments of
    /// one or two letters would match ordinary words, so they never become terms.
    public static func glossaryTerms(for member: AnimeCastMember) -> [String] {
        var terms = [member.name]
        for part in [member.givenName, member.familyName] {
            let words = (part ?? "").split(separator: " ").filter { word in word.count(where: \.isLetter) >= 3 }
            let term = words.joined(separator: " ")
            if !term.isEmpty, !titles.contains(term.lowercased()), !terms.contains(where: { key($0) == key(term) }) { terms.append(term) }
        }
        return terms
    }

    private static let titles: Set<String> = ["the", "miss", "mrs", "mister", "lady", "lord", "king", "queen", "prince", "princess", "doctor", "von", "van", "der"]

    /// Ignores case, accents and which name comes first.
    static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .split(whereSeparator: \.isWhitespace).sorted().joined(separator: " ")
    }
}
