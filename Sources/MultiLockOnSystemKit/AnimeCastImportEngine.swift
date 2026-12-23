import Foundation

// MARK: - 17e Import a cast from AniList or MyAnimeList

/// One exact anime, by its number on either service. A search result usually has both.
public struct AnimeReference: Hashable, Sendable {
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

public enum AnimeCastSource: String, Sendable {
    case aniList
    case myAnimeList

    public var title: String {
        switch self {
        case .aniList: "AniList"
        case .myAnimeList: "MyAnimeList (Jikan)"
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

    /// The service that listed it.
    public var source: AnimeCastSource { id.aniListID == nil ? .myAnimeList : .aniList }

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
    public var source: AnimeCastSource
    /// Main, then Supporting, then Background.
    public var members: [AnimeCastMember]
    /// The show has more characters than were loaded.
    public var isPartial = false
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
        case let .unavailable(source, status):
            "\(source.title) is not available right now\(status.map { " (HTTP \($0))" } ?? ""). Try again later."
        }
    }
}

/// Finds an anime and loads its cast without an account or an API key: AniList first, and Jikan (MyAnimeList) when
/// AniList can't answer.
public struct AnimeCastImportEngine: Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> Data

    static let perPage = 25
    static let maxPages = 3
    static let maxResults = 10
    static let aniListURL = URL(string: "https://graphql.anilist.co")!
    static let jikanURL = URL(string: "https://api.jikan.moe/v4/anime")!

    private let fetch: Fetch

    public init(fetch: @escaping Fetch = { try await BoundedHTTP.data(for: $0, limit: 2_097_152) }) {
        self.fetch = fetch
    }

    /// Up to ten anime that match a title, the best match first. Throws `.notFound` when there are none.
    public func search(title: String) async throws -> [AnimeListing] {
        do {
            return try await aniListSearch(title)
        } catch let error as AnimeCastImportError {
            // Without a connection the second service can't answer either.
            guard error != .offline else { throw error }
            do {
                return try await jikanSearch(title)
            } catch let second as AnimeCastImportError {
                throw second == .notFound ? second : error
            }
        }
    }

    public func cast(for anime: AnimeReference) async throws -> AnimeCast {
        let cast: AnimeCast
        do {
            cast = try await aniListCast(for: anime)
        } catch let error as AnimeCastImportError {
            guard let id = anime.myAnimeListID, error != .offline else { throw error }
            cast = try await jikanCast(id: id)
        }
        guard !cast.members.isEmpty else { throw AnimeCastImportError.noCharacters }
        return cast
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
                    id: AnimeReference(aniListID: id, myAnimeListID: idMal), english: cleaned(title?.english),
                    romaji: cleaned(title?.romaji), native: cleaned(title?.native),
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
        return AnimeCast(
            anime: first.listing, source: .aniList,
            members: Self.sorted(edges.compactMap { $0.flatMap(Self.member) }), isPartial: hasMore
        )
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

    // MARK: Jikan

    private struct JikanCharacters: Decodable {
        struct Entry: Decodable { let character: Character?, role: String? }
        struct Character: Decodable { let mal_id: Int, name: String? }
        let data: [Entry]
    }

    private struct JikanAnswer<Value: Decodable>: Decodable { let data: Value }

    private struct JikanAnime: Decodable {
        struct Aired: Decodable { let prop: Dates? }
        struct Dates: Decodable { let from: Day? }
        struct Day: Decodable { let year: Int? }
        let mal_id: Int
        let title: String?, title_english: String?, title_japanese: String?
        let type: String?
        /// Only TV shows have it. `aired` has the year of an OVA or a movie.
        let year: Int?
        let aired: Aired?
        let episodes: Int?

        var listing: AnimeListing {
            AnimeListing(
                id: AnimeReference(myAnimeListID: mal_id), english: cleaned(title_english), romaji: cleaned(title),
                native: cleaned(title_japanese), format: cleaned(type), year: year ?? aired?.prop?.from?.year, episodes: episodes
            )
        }
    }

    private func jikanSearch(_ title: String) async throws -> [AnimeListing] {
        let url = Self.jikanURL.appending(queryItems: [
            URLQueryItem(name: "q", value: title), URLQueryItem(name: "limit", value: String(Self.maxResults)),
        ])
        let answer: JikanAnswer<[JikanAnime]> = try await load(URLRequest(url: url, timeoutInterval: 15), from: .myAnimeList)
        return try Self.results(answer.data.map(\.listing))
    }

    private func jikanCast(id: Int) async throws -> AnimeCast {
        let page = Self.jikanURL.appending(path: String(id))
        let characters: JikanCharacters = try await load(URLRequest(url: page.appending(path: "characters"), timeoutInterval: 15), from: .myAnimeList)
        var anime = AnimeListing(id: AnimeReference(myAnimeListID: id))
        do {
            let answer: JikanAnswer<JikanAnime> = try await load(URLRequest(url: page, timeoutInterval: 15), from: .myAnimeList)
            anime = answer.data.listing
        } catch is AnimeCastImportError {
            // The cast is what was asked for. Its title is only a heading.
        }
        let members = characters.data.compactMap { entry -> AnimeCastMember? in
            guard let character = entry.character, let raw = Self.cleaned(character.name) else { return nil }
            let (name, given, family) = Self.westernOrder(raw)
            return AnimeCastMember(id: character.mal_id, name: name, givenName: given, familyName: family, role: AnimeCastRole(entry.role))
        }
        return AnimeCast(anime: anime, source: .myAnimeList, members: Self.sorted(members))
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
        let data: Data
        do {
            data = try await fetch(request)
        } catch {
            try Task.checkCancellation()
            throw Self.importError(error, source: source)
        }
        guard let value = try? JSONDecoder().decode(Value.self, from: data) else {
            throw AnimeCastImportError.unavailable(source, status: nil)
        }
        return value
    }

    private static func importError(_ error: any Error, source: AnimeCastSource) -> any Error {
        switch error {
        case let error as AnimeCastImportError: return error
        case is CancellationError: return error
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
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff, .cannotFindHost,
                 .dnsLookupFailed:
                return AnimeCastImportError.offline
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
