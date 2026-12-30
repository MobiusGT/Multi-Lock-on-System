import Foundation

public enum KaraokePackSearchValue: Hashable, Sendable {
    case movement(KaraokePackMovement)
    case trail(KaraokePackTrail)
    case recipe(KaraokePackRecipeItem)
    case guide(KaraokePackGuideItem)
    case handoff(KaraokePackHandoff)
    case transition(KaraokePackTransition)
    case sungFX(KaraokePackSungFX)
}

public typealias KaraokePackSearchItem = KaraokeSearchEntry<KaraokePackSearchValue>

/// One owner for file operations and lazy indexes. No suspension between quota checks and publication.
public actor KaraokePackStore {
    private struct Entry {
        let url: URL
        let manifest: KaraokePackManifest
    }
    private let bundledDirectory: URL?
    private let userDirectory: URL
    private var entries: [Entry]?
    private var disabled = Set<String>()
    private var documents = [String: KaraokePackDocument]()
    private var indexes = [KaraokePackSlot: KaraokeSearchIndex<KaraokePackSearchItem>]()
    package var loadedPackCount: Int { documents.count }

    public init(layout: ProjectStorageLayout = .init(),
                bundledDirectory: URL? = Bundle.main.resourceURL?.appending(path: "karaoke_packs")) {
        self.bundledDirectory = bundledDirectory
        userDirectory = layout.karaokePresetsURL.deletingLastPathComponent().appending(path: "packs", directoryHint: .isDirectory)
    }

    private var stateURL: URL { userDirectory.appending(path: "state.json") }

    private func files(in directory: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
            .filter { $0.pathExtension.lowercased() == "mlspack" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Reload after external changes. Isolate unreadable files and give bundled IDs precedence.
    @discardableResult public func discover() throws -> [KaraokePackManifest] {
        var found = [Entry](), seen = Set<String>()
        var bytes = 0, users = 0
        for directory in [bundledDirectory, userDirectory].compactMap({ $0 }) {
            let bundled = directory != userDirectory
            if !bundled, try !ProjectStorageLayout.checkDirectory(userDirectory) { continue }
            for url in try files(in: directory) {
                try Task.checkCancellation()
                if !bundled {
                    guard users < KaraokePackCodec.maxUserPacks,
                          let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                          size <= KaraokePackCodec.maxUserStoreBytes - bytes else { continue }
                    bytes += size
                    users += 1
                }
                guard let manifest = try? KaraokePackCodec.readManifest(url, isBundled: bundled),
                      seen.insert(manifest.id).inserted else { continue }
                found.append(Entry(url: url, manifest: manifest))
            }
        }
        let data = try? SafeFiles.read(stateURL, limit: 256 * 1_024)
        disabled = (data.flatMap { try? JSONDecoder().decode(Set<String>.self, from: $0) } ?? []).intersection(seen)
        entries = found
        documents.removeAll()
        indexes.removeAll()
        return found.map(\.manifest)
    }

    private func catalog() throws -> [Entry] {
        if entries == nil { try discover() }
        return entries ?? []
    }

    private func entry(_ id: String) throws -> Entry {
        guard let entry = try catalog().first(where: { $0.manifest.id == id }) else { throw KaraokePackError.unavailable }
        return entry
    }

    public func isEnabled(_ id: String) throws -> Bool {
        _ = try entry(id)
        return !disabled.contains(id)
    }

    public func setEnabled(_ enabled: Bool, for id: String) throws {
        _ = try entry(id)
        var updated = disabled
        if enabled { updated.remove(id) } else { updated.insert(id) }
        guard disabled != updated else { return }
        try ProjectStorageLayout.checkDirectory(userDirectory, create: true)
        guard SafeFiles.regular(stateURL, limit: 256 * 1_024, allowMissing: true) else { throw KaraokePackError.unsafeFile }
        try JSONEncoder().encode(updated.sorted()).write(to: stateURL, options: .atomic)
        disabled = updated
        if !enabled { documents[id] = nil }
        indexes.removeAll()
    }

    public func document(for id: String) throws -> KaraokePackDocument {
        if let cached = documents[id] { return cached }
        let entry = try entry(id)
        if !entry.manifest.isBundled { try ProjectStorageLayout.checkDirectory(userDirectory) }
        let document = try KaraokePackCodec.read(entry.url, isBundled: entry.manifest.isBundled)
        guard document.manifest.id == id else { throw KaraokePackError.unavailable }
        documents[id] = document
        return document
    }

    /// Only canonical, validated data enters the store. Never use a supplied ID as a path.
    @discardableResult public func install(_ url: URL) throws -> KaraokePackDocument {
        let document = try KaraokePackCodec.read(url)
        guard document.manifest.slotCounts.values.contains(where: { $0 > 0 }) else { throw KaraokePackError.empty }
        let data = try KaraokePackCodec.encode(document)
        try ProjectStorageLayout.checkDirectory(userDirectory, create: true)
        let files = try files(in: userDirectory)
        guard files.count < KaraokePackCodec.maxUserPacks else { throw KaraokePackError.storeFull }
        var left = KaraokePackCodec.maxUserStoreBytes - data.count
        for file in files {
            guard SafeFiles.regular(file, limit: left), let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                throw KaraokePackError.storeFull
            }
            left -= size
        }
        guard try !discover().contains(where: { $0.id == document.manifest.id }) else { throw KaraokePackError.duplicateID }
        try Task.checkCancellation()
        let file = userDirectory.appending(path: UUID().uuidString + ".mlspack")
        try data.write(to: file, options: .atomic)
        entries = nil
        return document
    }

    public func delete(_ id: String) throws {
        let entry = try entry(id)
        guard !entry.manifest.isBundled else { throw KaraokePackError.unavailable }
        guard try ProjectStorageLayout.checkDirectory(userDirectory), SafeFiles.regular(entry.url, limit: KaraokePackCodec.maxBytes),
              try KaraokePackCodec.readManifest(entry.url).id == id else { throw KaraokePackError.unsafeFile }
        // Forget a disabled ID so a later clean installation starts enabled.
        if disabled.contains(id) { try setEnabled(true, for: id) }
        try FileManager.default.removeItem(at: entry.url)
        entries = nil
        documents[id] = nil
        indexes.removeAll()
    }

    public static func searchItems(for document: KaraokePackDocument, slot: KaraokePackSlot? = nil) -> [KaraokePackSearchItem] {
        func item(_ spec: some PackItem, _ kind: KaraokePackSlot, _ value: KaraokePackSearchValue) -> KaraokePackSearchItem {
            let pack = document.manifest.id
            return .init(id: "\(pack.utf8.count):\(pack):\(kind.rawValue):\(spec.id)", title: spec.title,
                         groupTitle: spec.groupTitle, themeBucket: spec.themeBucket,
                         keywords: [spec.id, pack] + spec.keywords + spec.searchAliases, value: value)
        }
        var items = [KaraokePackSearchItem]()
        if slot == nil || slot == .movement { items += document.movements.map { item($0, .movement, .movement($0)) } }
        if slot == nil || slot == .trail { items += document.trails.map { item($0, .trail, .trail($0)) } }
        if slot == nil || slot == .recipe { items += document.recipes.map { item($0, .recipe, .recipe($0)) } }
        if slot == nil || slot == .guide { items += document.guides.map { item($0, .guide, .guide($0)) } }
        if slot == nil || slot == .sungFX { items += document.sungFX.map { item($0, .sungFX, .sungFX($0)) } }
        if slot == nil || slot == .handoff { items += document.handoffs.map { item($0, .handoff, .handoff($0)) } }
        if slot == nil || slot == .transition { items += document.transitions.map { item($0, .transition, .transition($0)) } }
        return items
    }

    public func searchItems(for slot: KaraokePackSlot) throws -> [KaraokePackSearchItem] {
        if let index = indexes[slot] { return index.items }
        var items = [KaraokePackSearchItem]()
        for entry in try catalog() where !disabled.contains(entry.manifest.id) && entry.manifest.slotCounts[slot, default: 0] > 0 {
            try Task.checkCancellation()
            let document = try document(for: entry.manifest.id)
            items += Self.searchItems(for: document, slot: slot)
        }
        return items
    }

    public func search(_ query: String, in slot: KaraokePackSlot) throws -> [KaraokeSearchResult<KaraokePackSearchItem>] {
        if let index = indexes[slot] { return KaraokeSearchEngine.search(query: query, in: index) }
        let items = try searchItems(for: slot)
        // Opening the unfiltered browser needs catalog order only. Build postings on the first query.
        if query.isEmpty { return items.map { .init(item: $0, score: 0, matchedTag: nil) } }
        try Task.checkCancellation()
        let index = KaraokeSearchIndex(items)
        indexes[slot] = index
        return KaraokeSearchEngine.search(query: query, in: index)
    }
}
