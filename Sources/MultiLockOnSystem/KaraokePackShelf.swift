import Foundation
import MultiLockOnSystemKit
import Observation

nonisolated struct KaraokePackImportPreview: Identifiable, Sendable {
    let id = UUID()
    let document: KaraokePackDocument
    let filename: String
    var changes: [String] { document.changes }
}

@MainActor @Observable
final class KaraokePackShelf {
    private let store: KaraokePackStore
    private(set) var manifests: [KaraokePackManifest] = []
    private(set) var disabledPackIDs: Set<String> = []
    private(set) var isLoading = false
    private(set) var revision = 0
    var message: String?
    var importing: KaraokePackImportPreview?
    var managing = false

    init(layout: ProjectStorageLayout, bundledDirectory: URL? = Bundle.main.resourceURL?.appending(path: "karaoke_packs")) {
        store = KaraokePackStore(layout: layout, bundledDirectory: bundledDirectory)
    }

    /// Only the manager mutates the library. Search can run independently on the same store.
    private func perform(_ work: () async throws -> Void) async {
        guard !isLoading, !Task.isCancelled else { return }
        isLoading = true
        message = nil
        defer { isLoading = false }
        do { try await work() }
        catch is CancellationError {}
        catch { message = error.localizedDescription }
    }

    private func reload() async throws {
        (manifests, disabledPackIDs) = try await store.snapshot()
        revision += 1
    }

    func refresh() async {
        await perform { try await reload() }
    }

    func setEnabled(_ enabled: Bool, for id: String) async {
        await perform {
            try await store.setEnabled(enabled, for: id)
            if enabled { disabledPackIDs.remove(id) } else { disabledPackIDs.insert(id) }
            revision += 1
        }
    }

    func openImport(_ url: URL) async {
        await perform {
            importing = nil
            let preview = try await store.preview(url)
            try Task.checkCancellation()
            importing = preview
        }
    }

    func confirmImport(_ preview: KaraokePackImportPreview) async {
        guard importing?.id == preview.id else { return }
        await perform {
            try await store.installPreview(preview.document)
            importing = nil
            try await reload()
        }
    }

    func deletePack(id: String) async {
        await perform {
            try await store.delete(id)
            try await reload()
        }
    }

    func exportRecipesAsPack(name: String, author: String, notes: String,
                             recipes: [KaraokeCustomEffectRecipe], to url: URL) async {
        await perform {
            try await store.exportRecipes(name: name, author: author, notes: notes, recipes: recipes, to: url)
        }
    }

    /// Counts come from the header even when no pack content has been requested.
    func enabledCount(for slot: KaraokePackSlot) -> Int {
        manifests.reduce(0) { count, pack in
            disabledPackIDs.contains(pack.id) ? count : count + pack.slotCounts[slot, default: 0]
        }
    }

    func items(for slot: KaraokePackSlot) async -> [KaraokePackSearchItem] {
        do { return try await store.searchItems(for: slot) }
        catch {
            if !Task.isCancelled { message = error.localizedDescription }
            return []
        }
    }

    func search(_ query: String, in slot: KaraokePackSlot, scope: KaraokePackSungScope = .all) async -> [KaraokeSearchResult<KaraokePackSearchItem>] {
        let requestedRevision = revision
        do {
            try Task.checkCancellation()
            let results = try await store.search(query, in: slot)
            let filtered = slot == .sungFX && scope != .all ? await scope.filter(results) : results
            guard revision == requestedRevision, !Task.isCancelled else { return [] }
            return filtered
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
            return []
        }
    }
}

private extension KaraokePackStore {
    func snapshot() throws -> ([KaraokePackManifest], Set<String>) {
        let list = try discover()
        return (list, try Set(list.map(\.id).filter { try !isEnabled($0) }))
    }

    func preview(_ url: URL) throws -> KaraokePackImportPreview {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let document = try KaraokePackCodec.read(url)
        guard document.manifest.slotCounts.values.contains(where: { $0 > 0 }) else { throw KaraokePackError.empty }
        return .init(document: document, filename: url.lastPathComponent)
    }

    /// Install the exact document that was approved, even if the original was replaced.
    func installPreview(_ document: KaraokePackDocument) throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".mlspack")
        try KaraokePackCodec.encode(document).write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }
        try install(file)
    }

    func exportRecipes(name: String, author: String, notes: String, recipes: [KaraokeCustomEffectRecipe], to url: URL) throws {
        guard !recipes.isEmpty else { throw KaraokePackError.empty }
        guard recipes.count <= KaraokePackCodec.maxItemsPerPack else { throw KaraokePackError.tooManyItems }
        guard url.isFileURL, url.pathExtension.lowercased() == "mlspack" else { throw KaraokePackError.unsafeFile }
        let manifest = KaraokePackManifest(id: UUID().uuidString, name: name, author: author, notes: notes)
        let items = recipes.enumerated().map { index, recipe in
            let safe = recipe.clamped()
            return KaraokePackRecipeItem(id: "recipe-\(index + 1)", title: safe.name, groupTitle: name, recipe: safe)
        }
        let data = try KaraokePackCodec.encode(.init(manifest: manifest, recipes: items))
        try Task.checkCancellation()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        try data.write(to: url, options: .atomic)
    }
}

nonisolated extension KaraokePackSlot {
    var usesGenres: Bool { self == .handoff || self == .sungFX || self == .transition }
}

nonisolated enum KaraokePackSungScope: String, CaseIterable, Hashable, Sendable {
    case all = "All", perSyllable = "Per Syllable", wholeLine = "Whole Line"

    @concurrent func filter(_ hits: [KaraokeSearchResult<KaraokePackSearchItem>]) async -> [KaraokeSearchResult<KaraokePackSearchItem>] {
        hits.filter { hit in
            guard case .sungFX(let effect) = hit.item.value else { return false }
            return self == .all || effect.isLineWide == (self == .wholeLine)
        }
    }
}
