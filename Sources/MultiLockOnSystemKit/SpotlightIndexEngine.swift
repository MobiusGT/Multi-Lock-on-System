import Foundation

// MARK: - CoreSpotlight Cue & Project Domain Model (12-16a)

/// Parsed deep link emitted by `SpotlightIndexEngine` and consumed by the app when activating a Spotlight result.
public struct SpotlightDeepLink: Equatable, Hashable, Sendable {
    public static let scheme = "mls"
    public static let host = "open"
    public static let projectPrefix = "mls.project."
    public static let cuePrefix = "mls.cue."

    public let projectID: UUID
    public let cueID: UUID?

    public init(projectID: UUID, cueID: UUID? = nil) {
        self.projectID = projectID
        self.cueID = cueID
    }

    /// Stable CoreSpotlight domain identifier for a project (`"mls.project.<projectID>"`).
    public static func domainIdentifier(for projectID: UUID) -> String {
        "\(projectPrefix)\(projectID.uuidString.lowercased())"
    }

    /// Stable CoreSpotlight unique identifier for the project-level item.
    public static func projectUniqueIdentifier(projectID: UUID) -> String {
        domainIdentifier(for: projectID)
    }

    /// Stable CoreSpotlight unique identifier for an individual cue (`"mls.cue.<projectID>.<cueID>"`).
    public static func cueUniqueIdentifier(projectID: UUID, cueID: UUID) -> String {
        "\(cuePrefix)\(projectID.uuidString.lowercased()).\(cueID.uuidString.lowercased())"
    }

    /// Deep-link URL (`mls://open?project=<id>` or `mls://open?project=<id>&cue=<cueID>`).
    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        components.host = Self.host
        var items = [URLQueryItem(name: "project", value: projectID.uuidString.lowercased())]
        if let cueID {
            items.append(URLQueryItem(name: "cue", value: cueID.uuidString.lowercased()))
        }
        components.queryItems = items
        return components.url ?? URL(string: "\(Self.scheme)://\(Self.host)?project=\(projectID.uuidString.lowercased())")!
    }

    /// Parses either `"mls.project.<projectID>"` or `"mls.cue.<projectID>.<cueID>"`.
    public static func parse(uniqueIdentifier: String) -> SpotlightDeepLink? {
        let trimmed = uniqueIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix(cuePrefix) {
            let suffix = trimmed.dropFirst(cuePrefix.count)
            let parts = suffix.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let projectID = UUID(uuidString: String(parts[0])),
                  let cueID = UUID(uuidString: String(parts[1]))
            else { return nil }
            return SpotlightDeepLink(projectID: projectID, cueID: cueID)
        }
        if trimmed.hasPrefix(projectPrefix) {
            let suffix = String(trimmed.dropFirst(projectPrefix.count))
            guard let projectID = UUID(uuidString: suffix) else { return nil }
            return SpotlightDeepLink(projectID: projectID, cueID: nil)
        }
        return nil
    }

    /// Parses `mls://open?project=<id>[&cue=<cueID>]`.
    public static func parse(url: URL) -> SpotlightDeepLink? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == Self.scheme,
              components.host?.lowercased() == Self.host,
              let queryItems = components.queryItems,
              let projectValue = queryItems.first(where: { $0.name == "project" })?.value,
              let projectID = UUID(uuidString: projectValue)
        else { return nil }
        let cueID: UUID? = queryItems.first(where: { $0.name == "cue" })?.value.flatMap(UUID.init(uuidString:))
        return SpotlightDeepLink(projectID: projectID, cueID: cueID)
    }
}

/// Pure-Swift cue input consumed by `SpotlightIndexEngine`.
public struct SpotlightCueInput: Equatable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var originalText: String
    public var speakerLabel: String
    public var isTypeset: Bool
    public var isNoise: Bool

    public init(
        id: UUID,
        index: Int,
        startMs: Int,
        endMs: Int,
        text: String,
        originalText: String = "",
        speakerLabel: String = "",
        isTypeset: Bool = false,
        isNoise: Bool = false
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.originalText = originalText
        self.speakerLabel = speakerLabel
        self.isTypeset = isTypeset
        self.isNoise = isNoise
    }
}

/// Pure-Swift project snapshot consumed by `SpotlightIndexEngine`.
public struct SpotlightProjectInput: Equatable, Sendable {
    public var projectID: UUID
    public var title: String
    public var presetName: String
    public var isSpotlightIndexingEnabled: Bool
    public var cues: [SpotlightCueInput]

    public init(
        projectID: UUID,
        title: String,
        presetName: String = "",
        isSpotlightIndexingEnabled: Bool,
        cues: [SpotlightCueInput] = []
    ) {
        self.projectID = projectID
        self.title = title
        self.presetName = presetName
        self.isSpotlightIndexingEnabled = isSpotlightIndexingEnabled
        self.cues = cues
    }
}

/// Deterministic, framework-independent Spotlight record translated into `CSSearchableItem` by the app target.
public struct SpotlightIndexDocument: Identifiable, Equatable, Sendable {
    public enum Kind: String, Codable, Equatable, Sendable {
        case project
        case cue
    }

    public var id: String { uniqueIdentifier }
    public var uniqueIdentifier: String
    public var domainIdentifier: String
    public var kind: Kind
    public var projectID: UUID
    public var cueID: UUID?
    public var title: String
    public var subtitleText: String
    public var speaker: String?
    public var startMs: Int?
    public var endMs: Int?
    public var timecodeLabel: String?
    public var keywords: [String]
    public var deepLinkURL: URL

    public init(
        uniqueIdentifier: String,
        domainIdentifier: String,
        kind: Kind,
        projectID: UUID,
        cueID: UUID? = nil,
        title: String,
        subtitleText: String,
        speaker: String? = nil,
        startMs: Int? = nil,
        endMs: Int? = nil,
        timecodeLabel: String? = nil,
        keywords: [String] = [],
        deepLinkURL: URL
    ) {
        self.uniqueIdentifier = uniqueIdentifier
        self.domainIdentifier = domainIdentifier
        self.kind = kind
        self.projectID = projectID
        self.cueID = cueID
        self.title = title
        self.subtitleText = subtitleText
        self.speaker = speaker
        self.startMs = startMs
        self.endMs = endMs
        self.timecodeLabel = timecodeLabel
        self.keywords = keywords
        self.deepLinkURL = deepLinkURL
    }
}

/// Pure-Swift CoreSpotlight document builder enforcing explicit per-project opt-in.
public enum SpotlightIndexEngine: Sendable {
    /// Returns the deterministic Spotlight domain identifier `"mls.project.<projectID>"`.
    public static func domainIdentifier(for projectID: UUID) -> String {
        SpotlightDeepLink.domainIdentifier(for: projectID)
    }

    /// Strips ASS `{...}` override blocks, HTML tags, and normalizes `\N`/`\n`/`\h` cleanly for search indexing.
    public static func stripASSTags(_ rawText: String) -> String {
        SubtitleQCLinter.extractVisibleLines(from: rawText)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Builds project + cue Spotlight documents. Strictly returns an empty array when
    /// `input.isSpotlightIndexingEnabled == false`.
    public static func buildDocuments(for input: SpotlightProjectInput) -> [SpotlightIndexDocument] {
        guard input.isSpotlightIndexingEnabled else { return [] }

        let domain = domainIdentifier(for: input.projectID)
        let projectTitle = input.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayProjectTitle = projectTitle.isEmpty ? "Untitled Project" : projectTitle
        let preset = input.presetName.trimmingCharacters(in: .whitespacesAndNewlines)

        let activeCues = input.cues
            .filter { !$0.isNoise }
            .sorted { lhs, rhs in
                if lhs.index != rhs.index { return lhs.index < rhs.index }
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return lhs.id.uuidString < rhs.id.uuidString
            }

        var documents: [SpotlightIndexDocument] = []
        documents.reserveCapacity(activeCues.count + 1)

        var projectKeywords = ["Multi Lock-on System", "Subtitle Project", displayProjectTitle]
        if !preset.isEmpty {
            projectKeywords.append(preset)
        }
        let projectLink = SpotlightDeepLink(projectID: input.projectID, cueID: nil)
        let projectSummary = preset.isEmpty
            ? "\(activeCues.count) subtitle \(activeCues.count == 1 ? "cue" : "cues")"
            : "\(preset) • \(activeCues.count) subtitle \(activeCues.count == 1 ? "cue" : "cues")"

        documents.append(
            SpotlightIndexDocument(
                uniqueIdentifier: SpotlightDeepLink.projectUniqueIdentifier(projectID: input.projectID),
                domainIdentifier: domain,
                kind: .project,
                projectID: input.projectID,
                cueID: nil,
                title: displayProjectTitle,
                subtitleText: projectSummary,
                speaker: nil,
                startMs: nil,
                endMs: nil,
                timecodeLabel: nil,
                keywords: deduplicatedKeywords(projectKeywords),
                deepLinkURL: projectLink.url
            )
        )

        for cue in activeCues {
            let cleanedText = stripASSTags(cue.text)
            let cleanedOriginal = stripASSTags(cue.originalText)
            guard !cleanedText.isEmpty || !cleanedOriginal.isEmpty else { continue }

            let primaryBody = cleanedText.isEmpty ? cleanedOriginal : cleanedText
            let speaker = cue.speakerLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            let timecode = "\(formatTimecode(cue.startMs)) → \(formatTimecode(cue.endMs))"
            let cueLink = SpotlightDeepLink(projectID: input.projectID, cueID: cue.id)

            var descriptionParts: [String] = [primaryBody]
            if !cleanedOriginal.isEmpty && cleanedOriginal != primaryBody {
                descriptionParts.append(cleanedOriginal)
            }
            if !speaker.isEmpty {
                descriptionParts.append("Speaker: \(speaker)")
            }
            descriptionParts.append(timecode)

            var keywords = [displayProjectTitle, timecode]
            if !preset.isEmpty { keywords.append(preset) }
            if !speaker.isEmpty { keywords.append(speaker) }
            if cue.isTypeset { keywords.append("Sign") }

            let cueTitle: String = if !speaker.isEmpty {
                "\(displayProjectTitle) · #\(cue.index) (\(speaker))"
            } else {
                "\(displayProjectTitle) · #\(cue.index)"
            }

            documents.append(
                SpotlightIndexDocument(
                    uniqueIdentifier: SpotlightDeepLink.cueUniqueIdentifier(projectID: input.projectID, cueID: cue.id),
                    domainIdentifier: domain,
                    kind: .cue,
                    projectID: input.projectID,
                    cueID: cue.id,
                    title: cueTitle,
                    subtitleText: descriptionParts.joined(separator: " — "),
                    speaker: speaker.isEmpty ? nil : speaker,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    timecodeLabel: timecode,
                    keywords: deduplicatedKeywords(keywords),
                    deepLinkURL: cueLink.url
                )
            )
        }

        return documents
    }

    private static func formatTimecode(_ ms: Int) -> String {
        let clamped = max(0, ms)
        let hours = clamped / 3_600_000
        let minutes = (clamped % 3_600_000) / 60_000
        let seconds = (clamped % 60_000) / 1_000
        let millis = clamped % 1_000
        return String(format: "%02d:%02d:%02d.%03d", hours, minutes, seconds, millis)
    }

    private static func deduplicatedKeywords(_ raw: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}
