import Foundation

public enum KaraokePackSlot: String, CodingKeyRepresentable, Codable, CaseIterable, Sendable {
    case movement, trail, recipe, guide, handoff, sungFX, transition
}

extension KaraokeSearchTheme: Codable {}

public struct KaraokePackManifest: Identifiable, Codable, Hashable, Sendable {
    public var id, name, version, author, notes: String
    public var slotCounts: [KaraokePackSlot: Int]
    // Provenance comes exclusively from the directory, never from the file.
    public var isBundled = false
    enum CodingKeys: CodingKey { case id, name, version, author, notes, slotCounts }

    public init(id: String, name: String, version: String = "1", author: String = "", notes: String = "",
                slotCounts: [KaraokePackSlot: Int] = [:], isBundled: Bool = false) {
        (self.id, self.name, self.version, self.author, self.notes) = (id, name, version, author, notes)
        (self.slotCounts, self.isBundled) = (slotCounts, isBundled)
    }

    fileprivate func cleaned(bundled: Bool) throws -> Self {
        let clean = KaraokePackCodec.clean
        let result = Self(id: clean(id, 96), name: clean(name, 100), version: clean(version, 32),
                          author: clean(author, 80), notes: clean(notes, 2_000), slotCounts: slotCounts, isBundled: bundled)
        guard !result.id.isEmpty, !result.name.isEmpty else { throw KaraokePackError.invalid }
        return result
    }
}

protocol PackItem: Codable, Hashable, Sendable {
    var id: String { get set }
    var title: String { get set }
    var themeBucket: KaraokeSearchTheme { get }
    var groupTitle: String { get set }
    var keywords: [String] { get set }
    var searchAliases: [String] { get set }
    func clamped() -> Self
}

extension PackItem {
    func cleanedMetadata() -> Self {
        var copy = self
        let clean = KaraokePackCodec.clean
        func words(_ values: [String]) -> [String] {
            values.prefix(32).map { clean($0, 64) }.filter { !$0.isEmpty }
        }
        copy.id = clean(id, 96)
        copy.title = clean(title, 100)
        copy.groupTitle = clean(groupTitle, 80)
        copy.keywords = words(keywords)
        copy.searchAliases = words(searchAliases)
        return copy
    }
}

public struct KaraokePackRecipeItem: Identifiable, PackItem {
    public var id, title, groupTitle: String
    public var themeBucket: KaraokeSearchTheme
    public var keywords, searchAliases: [String]
    public var recipe: KaraokeCustomEffectRecipe

    public init(id: String, title: String, themeBucket: KaraokeSearchTheme = .packs, groupTitle: String = "",
                keywords: [String] = [], searchAliases: [String] = [], recipe: KaraokeCustomEffectRecipe) {
        (self.id, self.title, self.themeBucket, self.groupTitle) = (id, title, themeBucket, groupTitle)
        (self.keywords, self.searchAliases, self.recipe) = (keywords, searchAliases, recipe)
    }

    public func clamped() -> Self {
        var copy = cleanedMetadata()
        copy.recipe = recipe.clamped()
        copy.recipe.name = KaraokePackCodec.clean(copy.recipe.name, 64)
        return copy
    }
}

public struct KaraokePackGuideItem: Identifiable, PackItem {
    public var id, title, help, groupTitle: String
    public var themeBucket: KaraokeSearchTheme
    public var keywords, searchAliases: [String]
    public var icon: CompositeVectorIcon

    public init(id: String, title: String, help: String = "", themeBucket: KaraokeSearchTheme = .packs, groupTitle: String = "",
                keywords: [String] = [], searchAliases: [String] = [], icon: CompositeVectorIcon) {
        (self.id, self.title, self.help, self.themeBucket, self.groupTitle) = (id, title, help, themeBucket, groupTitle)
        (self.keywords, self.searchAliases, self.icon) = (keywords, searchAliases, icon)
    }

    public func clamped() -> Self {
        var copy = cleanedMetadata()
        copy.help = KaraokePackCodec.clean(help, 320)
        // CompositeVectorIcon already bounds paths and rejects empty drawings. Keep the
        // title within its name limit so the icon also survives a preset round trip.
        copy.title = KaraokePackCodec.clean(copy.title, 80)
        copy.icon.name = copy.title
        var repaired: [CompositeVectorIcon.Layer]?
        for (index, layer) in icon.layers.enumerated() {
            let label = KaraokePackCodec.clean(layer.partLabel ?? "", CompositeVectorIcon.maxPartLabel)
            let color = layer.colorHex.isEmpty ? "#FFFFFF" : layer.colorHex
            let opacity = max(0.2, layer.opacity)
            guard label.isEmpty || label != layer.partLabel || color != layer.colorHex || opacity != layer.opacity else { continue }
            if repaired == nil { repaired = icon.layers }
            repaired?[index] = CompositeVectorIcon.Layer(drawing: layer.drawing, colorHex: color, opacity: opacity,
                partLabel: label.isEmpty ? "Layer \(index + 1)" : label) ?? layer
        }
        if let repaired, let icon = CompositeVectorIcon(name: copy.title, layers: repaired) { copy.icon = icon }
        return copy
    }
}

public struct KaraokePackDocument: Equatable, Sendable {
    public var manifest: KaraokePackManifest
    public var movements: [KaraokePackMovement]
    public var trails: [KaraokePackTrail]
    public var recipes: [KaraokePackRecipeItem]
    public var sungFX: [KaraokePackSungFX] = []
    public var transitions: [KaraokePackTransition] = []
    public var handoffs: [KaraokePackHandoff] = []
    public var guides: [KaraokePackGuideItem] = []
    public var changes: [String] = []

    public init(manifest: KaraokePackManifest, movements: [KaraokePackMovement] = [],
                trails: [KaraokePackTrail] = [], recipes: [KaraokePackRecipeItem] = [],
                guides: [KaraokePackGuideItem] = [], handoffs: [KaraokePackHandoff] = [], sungFX: [KaraokePackSungFX] = [],
                transitions: [KaraokePackTransition] = []) {
        (self.manifest, self.movements, self.trails, self.recipes) = (manifest, movements, trails, recipes)
        self.guides = guides
        self.handoffs = handoffs
        self.transitions = transitions
        self.sungFX = sungFX
        self.manifest.slotCounts = counts
    }

    fileprivate var counts: [KaraokePackSlot: Int] {
        var counts: [KaraokePackSlot: Int] = [.movement: movements.count, .trail: trails.count, .recipe: recipes.count]
        // Optional slots are absent from earlier v1 manifests.
        if !sungFX.isEmpty { counts[.sungFX] = sungFX.count }
        if !transitions.isEmpty { counts[.transition] = transitions.count }
        if !handoffs.isEmpty { counts[.handoff] = handoffs.count }
        if !guides.isEmpty { counts[.guide] = guides.count }
        return counts
    }
}

public enum KaraokePackError: Error, Equatable, LocalizedError, Sendable {
    case invalid, unsupportedVersion, unsafeFile, tooLarge, tooManyItems, empty, storeFull, duplicateID, unavailable
    public var errorDescription: String? {
        switch self {
        case .invalid: "Choose a valid .mlspack file."
        case .unsupportedVersion: "This pack uses an unsupported format version."
        case .unsafeFile: "Choose a regular pack file instead of a link."
        case .tooLarge: "A pack can contain up to 8 MB."
        case .tooManyItems: "A pack can contain up to 2,500 items."
        case .empty: "This pack has no readable items."
        case .storeFull: "Remove a pack first. The library holds up to 64 user packs and 64 MB."
        case .duplicateID: "A pack with this identifier is already installed."
        case .unavailable: "This pack is unavailable or bundled with the app."
        }
    }
}

public enum KaraokePackCodec {
    public static let format = "mls-pack"
    public static let schemaVersion = 1
    public static let maxBytes = 8 * 1_048_576
    public static let maxItemsPerPack = 2_500
    public static let maxUserPacks = 64
    public static let maxUserStoreBytes = 64 * 1_048_576

    static func clean(_ text: String, _ limit: Int) -> String {
        let allowed = text.unicodeScalars.lazy.filter { !"{}\\".unicodeScalars.contains($0) && !CharacterSet.newlines.contains($0) }
        return KaraokeGATXCodec.cleaned(String(String.UnicodeScalarView(allowed.prefix(limit * 4))), limit)
    }

    private static func bytes(_ url: URL) throws -> Data {
        guard url.isFileURL, url.pathExtension.lowercased() == "mlspack",
              SafeFiles.regular(url, limit: Int.max) else { throw KaraokePackError.unsafeFile }
        guard SafeFiles.regular(url, limit: maxBytes) else { throw KaraokePackError.tooLarge }
        return try SafeFiles.read(url.resolvingSymlinksInPath(), limit: maxBytes)
    }

    public static func read(_ url: URL, isBundled: Bool = false) throws -> KaraokePackDocument {
        try decode(bytes(url), isBundled: isBundled)
    }

    public static func readManifest(_ url: URL, isBundled: Bool = false) throws -> KaraokePackManifest {
        let header = try parse(Header.self, bytes(url))
        return try header.manifest.cleaned(bundled: isBundled)
    }

    private enum Keys: CodingKey { case format, schemaVersion, manifest, movements, trails, recipes, guides, handoffs, sungFX, transitions }

    /// Count even unrecognizable items before allocating model arrays. A scan stops here.
    private struct Header: Decodable {
        var manifest: KaraokePackManifest
        let declaredCounts: [KaraokePackSlot: Int]
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            guard try c.decode(String.self, forKey: .format) == format else { throw KaraokePackError.invalid }
            guard try c.decode(Int.self, forKey: .schemaVersion) == schemaVersion else { throw KaraokePackError.unsupportedVersion }
            manifest = try c.decode(KaraokePackManifest.self, forKey: .manifest)
            declaredCounts = manifest.slotCounts
            guard declaredCounts.values.allSatisfy({ (0...maxItemsPerPack).contains($0) }),
                  declaredCounts.values.reduce(0, +) <= maxItemsPerPack else { throw KaraokePackError.tooManyItems }
            // A stale manifest must not hide valid items from a lazy slot search.
            for (key, slot) in [(Keys.movements, KaraokePackSlot.movement), (.trails, .trail), (.recipes, .recipe), (.guides, .guide), (.handoffs, .handoff), (.sungFX, .sungFX), (.transitions, .transition)] {
                if (slot == .guide || slot == .handoff || slot == .sungFX || slot == .transition) && !c.contains(key) && declaredCounts[slot] == nil { continue }
                let count = c.contains(key) ? try c.nestedUnkeyedContainer(forKey: key).count : 0
                guard let count else { throw KaraokePackError.invalid }
                manifest.slotCounts[slot] = count
            }
            guard manifest.slotCounts.values.reduce(0, +) <= maxItemsPerPack else { throw KaraokePackError.tooManyItems }
        }
    }

    private struct Reader: Decodable {
        var document: KaraokePackDocument
        init(from decoder: Decoder) throws {
            let header = try Header(from: decoder)
            let c = try decoder.container(keyedBy: Keys.self)
            var changes = [String]()
            func items<T: PackItem>(_ key: Keys, _ slot: KaraokePackSlot) throws -> [T] {
                guard c.contains(key) else { return [] }
                var list = try c.nestedUnkeyedContainer(forKey: key)
                var ids = Set<String>(), result = [T]()
                while !list.isAtEnd {
                    try Task.checkCancellation()
                    let item = try list.superDecoder()
                    let label = "\(slot.rawValue) \(list.currentIndex)"
                    guard let raw = try? T(from: item) else {
                        changes.append("Skipped unreadable \(label).")
                        continue
                    }
                    let safe = raw.clamped()
                    guard !safe.id.isEmpty, !safe.title.isEmpty, ids.insert(safe.id).inserted else {
                        changes.append("Skipped unnamed or duplicate \(label).")
                        continue
                    }
                    if safe != raw { changes.append("Adjusted \(label) to supported settings.") }
                    result.append(safe)
                }
                return result
            }
            let manifest = try header.manifest.cleaned(bundled: false)
            document = try KaraokePackDocument(manifest: manifest, movements: items(.movements, .movement),
                                              trails: items(.trails, .trail), recipes: items(.recipes, .recipe),
                                              guides: items(.guides, .guide), handoffs: items(.handoffs, .handoff),
                                              sungFX: items(.sungFX, .sungFX), transitions: items(.transitions, .transition))
            if document.manifest != header.manifest || document.manifest.slotCounts != header.declaredCounts { changes.append("Updated pack details and item counts.") }
            document.changes = changes
        }
    }

    private static func parse<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        guard data.count <= maxBytes else { throw KaraokePackError.tooLarge }
        guard String(validating: data, as: UTF8.self) != nil, !data.contains(0) else { throw KaraokePackError.invalid }
        do { return try JSONDecoder().decode(type, from: data) }
        catch is DecodingError { throw KaraokePackError.invalid }
    }

    public static func decode(_ data: Data, isBundled: Bool = false) throws -> KaraokePackDocument {
        var document = try parse(Reader.self, data).document
        document.manifest.isBundled = isBundled
        return document
    }

    private struct Writer: Encodable {
        let format = KaraokePackCodec.format
        let schemaVersion = KaraokePackCodec.schemaVersion
        let manifest: KaraokePackManifest
        let movements: [KaraokePackMovement]
        let trails: [KaraokePackTrail]
        let recipes: [KaraokePackRecipeItem]
        let guides: [KaraokePackGuideItem]?
        let handoffs: [KaraokePackHandoff]?
        let sungFX: [KaraokePackSungFX]?
        let transitions: [KaraokePackTransition]?
    }

    public static func encode(_ document: KaraokePackDocument) throws -> Data {
        let counts = document.counts
        guard counts.values.reduce(0, +) <= maxItemsPerPack else { throw KaraokePackError.tooManyItems }
        var manifest = try document.manifest.cleaned(bundled: false)
        manifest.slotCounts = counts
        func items<T: PackItem>(_ values: [T]) throws -> [T] {
            var ids = Set<String>()
            return try values.map {
                let item = $0.clamped()
                guard !item.id.isEmpty, !item.title.isEmpty, ids.insert(item.id).inserted else { throw KaraokePackError.invalid }
                return item
            }
        }
        let writer = try Writer(manifest: manifest, movements: items(document.movements),
                                trails: items(document.trails), recipes: items(document.recipes),
                                guides: document.guides.isEmpty ? nil : items(document.guides),
                                handoffs: document.handoffs.isEmpty ? nil : items(document.handoffs),
                                sungFX: document.sungFX.isEmpty ? nil : items(document.sungFX),
                                transitions: document.transitions.isEmpty ? nil : items(document.transitions))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(writer)
        guard data.count <= maxBytes else { throw KaraokePackError.tooLarge }
        return data
    }
}
