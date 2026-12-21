@preconcurrency import CoreSpotlight
import Foundation
import MultiLockOnSystemKit
import UniformTypeIdentifiers

// MARK: - CoreSpotlight Opt-In Indexing Service (12-16b)

/// Injectable client boundary so automated tests never pollute the host Mac's live Spotlight index.
nonisolated protocol SpotlightIndexClient: Sendable {
    func index(documents: [SpotlightIndexDocument]) async throws
    func delete(domainIdentifiers: [String]) async throws
}

/// Production macOS CoreSpotlight client wrapping `CSSearchableIndex.default()` off `@MainActor`.
nonisolated struct CoreSpotlightIndexClient: SpotlightIndexClient {
    init() {}

    func index(documents: [SpotlightIndexDocument]) async throws {
        guard !documents.isEmpty, CSSearchableIndex.isIndexingAvailable() else { return }
        let items = documents.map(Self.searchableItem(for:))
        try await CSSearchableIndex.default().indexSearchableItems(items)
    }

    func delete(domainIdentifiers: [String]) async throws {
        guard !domainIdentifiers.isEmpty else { return }
        try await CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: domainIdentifiers)
    }

    static func searchableItem(for document: SpotlightIndexDocument) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .text)
        attributes.title = document.title
        attributes.contentDescription = document.subtitleText
        attributes.keywords = document.keywords
        attributes.url = document.deepLinkURL
        attributes.contentURL = document.deepLinkURL
        if let speaker = document.speaker, !speaker.isEmpty {
            attributes.artist = speaker
        }
        return CSSearchableItem(
            uniqueIdentifier: document.uniqueIdentifier,
            domainIdentifier: document.domainIdentifier,
            attributeSet: attributes
        )
    }
}

/// No-op client used automatically for ephemeral/test stores unless an explicit mock client is injected.
nonisolated struct NoOpSpotlightIndexClient: SpotlightIndexClient {
    init() {}
    func index(documents: [SpotlightIndexDocument]) async throws {}
    func delete(domainIdentifiers: [String]) async throws {}
}

/// Client work stays off the main actor. AppModel orders requests per domain before dispatch.
actor CoreSpotlightIndexService {
    private let client: any SpotlightIndexClient

    init(client: any SpotlightIndexClient) {
        self.client = client
    }

    /// Synchronizes a project's Spotlight items.
    /// Always clears the project's domain first so stale cues disappear; when `isSpotlightIndexingEnabled`
    /// is `false`, leaves the project completely removed from Spotlight.
    func syncProject(_ input: SpotlightProjectInput) async throws {
        let domain = SpotlightIndexEngine.domainIdentifier(for: input.projectID)
        try await client.delete(domainIdentifiers: [domain])
        try Task.checkCancellation()
        guard input.isSpotlightIndexingEnabled else { return }
        let documents = SpotlightIndexEngine.buildDocuments(for: input)
        guard !documents.isEmpty else { return }
        try Task.checkCancellation()
        try await client.index(documents: documents)
    }

    /// Guarantees immediate removal of all Spotlight items belonging to `projectID`.
    func removeProject(projectID: UUID) async throws {
        let domain = SpotlightIndexEngine.domainIdentifier(for: projectID)
        try await client.delete(domainIdentifiers: [domain])
    }
}
