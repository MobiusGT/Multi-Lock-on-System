import Foundation

// MARK: - 17e Import a cast from AniList or MyAnimeList

/// What someone typed or pasted into **Import from AniList / MAL…**.
public enum AnimeCastQuery: Equatable, Sendable {
    case aniListID(Int)
    case myAnimeListID(Int)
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
            self = match.output.1.lowercased() == "anilist.co" ? .aniListID(number) : .myAnimeListID(number)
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

public struct AnimeCast: Equatable, Sendable {
    public var title: String
    public var nativeTitle: String?
    public var source: AnimeCastSource
    /// Main, then Supporting, then Background.
    public var members: [AnimeCastMember]
    /// The show has more characters than were loaded.
    public var isPartial: Bool

    public init(
        title: String, nativeTitle: String? = nil, source: AnimeCastSource,
        members: [AnimeCastMember], isPartial: Bool = false
    ) {
        self.title = title
        self.nativeTitle = nativeTitle
        self.source = source
        self.members = members
        self.isPartial = isPartial
    }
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

/// Loads a cast without an account or an API key: AniList first, and Jikan for MyAnimeList links AniList can't answer.
public struct AnimeCastImportEngine: Sendable {
    public typealias Fetch = @Sendable (URLRequest) async throws -> Data

    static let perPage = 25
    static let maxPages = 3
    static let aniListURL = URL(string: "https://graphql.anilist.co")!
    static let jikanURL = URL(string: "https://api.jikan.moe/v4/anime")!

    private let fetch: Fetch

    public init(fetch: @escaping Fetch = { try await BoundedHTTP.data(for: $0, limit: 2_097_152) }) {
        self.fetch = fetch
    }

    public func cast(for query: AnimeCastQuery) async throws -> AnimeCast {
        let cast: AnimeCast
        do {
            cast = try await aniListCast(for: query)
        } catch let error as AnimeCastImportError {
            // Without a connection the second service can't answer either.
            guard case .myAnimeListID(let id) = query, error != .offline else { throw error }
            cast = try await jikanCast(id: id)
        }
        guard !cast.members.isEmpty else { throw AnimeCastImportError.noCharacters }
        return cast
    }

    // MARK: AniList

    private static let aniListQuery = """
    query ($id: Int, $idMal: Int, $search: String, $page: Int, $perPage: Int) {
      Media(id: $id, idMal: $idMal, search: $search, type: ANIME) {
        id
        title { romaji english native }
        characters(page: $page, perPage: $perPage, sort: [ROLE, RELEVANCE, ID]) {
          pageInfo { hasNextPage }
          edges { role node { id name { full first last native alternative } } }
        }
      }
    }
    """

    struct AniListRequest: Encodable {
        struct Variables: Encodable {
            var id: Int?
            var idMal: Int?
            var search: String?
            var page: Int
            var perPage = AnimeCastImportEngine.perPage
        }
        var query = AnimeCastImportEngine.aniListQuery
        var variables: Variables
    }

    private struct AniListResponse: Decodable {
        struct Payload: Decodable { let Media: Media? }
        struct Media: Decodable {
            struct Title: Decodable { let romaji: String?, english: String?, native: String? }
            struct Characters: Decodable {
                struct PageInfo: Decodable { let hasNextPage: Bool? }
                let pageInfo: PageInfo?
                let edges: [Edge?]?
            }
            struct Edge: Decodable { let role: String?, node: Node? }
            struct Node: Decodable { let id: Int, name: Name? }
            struct Name: Decodable { let full: String?, first: String?, last: String?, native: String?, alternative: [String?]? }
            let id: Int
            let title: Title?
            let characters: Characters?
        }
        let data: Payload?
    }

    private func aniListCast(for query: AnimeCastQuery) async throws -> AnimeCast {
        var variables = AniListRequest.Variables(page: 1)
        switch query {
        case .aniListID(let id): variables.id = id
        case .myAnimeListID(let id): variables.idMal = id
        case .titleSearch(let title): variables.search = title
        }
        let first = try await aniListPage(variables)
        var edges = first.characters?.edges ?? []
        var hasMore = first.characters?.pageInfo?.hasNextPage == true
        // Later pages ask for the anime that was found, so a search can't land on another one.
        variables = AniListRequest.Variables(id: first.id, page: 1)
        while hasMore, variables.page < Self.maxPages {
            variables.page += 1
            do {
                let next = try await aniListPage(variables)
                edges += next.characters?.edges ?? []
                hasMore = next.characters?.pageInfo?.hasNextPage == true
            } catch is AnimeCastImportError {
                // The main cast is on the first page. Keep it, and say that the list is not complete.
                break
            }
        }
        let title = [first.title?.english, first.title?.romaji, first.title?.native].compactMap(Self.cleaned).first
        return AnimeCast(
            title: title ?? "AniList \(first.id)", nativeTitle: Self.cleaned(first.title?.native), source: .aniList,
            members: Self.sorted(edges.compactMap { $0.flatMap(Self.member) }), isPartial: hasMore
        )
    }

    private func aniListPage(_ variables: AniListRequest.Variables) async throws -> AniListResponse.Media {
        var request = URLRequest(url: Self.aniListURL, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(AniListRequest(variables: variables))
        let response: AniListResponse = try await load(request, from: .aniList)
        guard let media = response.data?.Media else { throw AnimeCastImportError.notFound }
        return media
    }

    private static func member(_ edge: AniListResponse.Media.Edge) -> AnimeCastMember? {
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

    private struct JikanAnime: Decodable {
        struct Anime: Decodable { let title: String?, title_english: String?, title_japanese: String? }
        let data: Anime
    }

    private func jikanCast(id: Int) async throws -> AnimeCast {
        let page = Self.jikanURL.appending(path: String(id))
        let characters: JikanCharacters = try await load(URLRequest(url: page.appending(path: "characters"), timeoutInterval: 15), from: .myAnimeList)
        var anime: JikanAnime.Anime?
        do {
            let response: JikanAnime = try await load(URLRequest(url: page, timeoutInterval: 15), from: .myAnimeList)
            anime = response.data
        } catch is AnimeCastImportError {
            // The cast is what was asked for. Its title is only a heading.
        }
        let title = [anime?.title_english, anime?.title, anime?.title_japanese].compactMap(Self.cleaned).first
        let members = characters.data.compactMap { entry -> AnimeCastMember? in
            guard let character = entry.character, let raw = Self.cleaned(character.name) else { return nil }
            let (name, given, family) = Self.westernOrder(raw)
            return AnimeCastMember(id: character.mal_id, name: name, givenName: given, familyName: family, role: AnimeCastRole(entry.role))
        }
        return AnimeCast(
            title: title ?? "MyAnimeList \(id)", nativeTitle: Self.cleaned(anime?.title_japanese),
            source: .myAnimeList, members: Self.sorted(members)
        )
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
