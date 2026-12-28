import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19g What the library shows

/// The filter, the search and the page of the animation library. It stays as it was left until the app quits.
@MainActor
@Observable
final class KaraokeGallery {
    enum Page: String, CaseIterable { case library = "Library", customize = "Customize" }

    enum Filter: Hashable, CaseIterable {
        case all, favorites, recent, category(KaraokePresetCategory), custom

        static let allCases: [Filter] = [.all, .favorites, .recent] + KaraokePresetCategory.allCases.map(Filter.category) + [.custom]

        var title: String {
            switch self {
            case .all: "All"
            case .favorites: "Favorites"
            case .recent: "Recently Used"
            case .category(let category): category.title
            case .custom: "Custom"
            }
        }

        var help: String {
            switch self {
            case .all: "Show every preset"
            case .favorites: "Show only the presets with a star"
            case .recent: "Show only the last \(KaraokePins.recentLimit) presets that you used"
            case .category(let category): "Show only \(category.title) presets"
            case .custom: "Show only the presets that you saved or imported"
            }
        }
    }

    /// Cards below one title.
    struct Shelf: Identifiable, Equatable {
        let title: String
        let presets: [KaraokeAnimationPreset]
        var id: String { title }
    }

    static let none = KaraokeAnimationPreset(name: "None", animation: .none)

    var page = Page.library
    var filter = Filter.all
    enum Vibe: String, CaseIterable {
        case all = "All", mecha = "Mecha", battle = "Battle", celebrate = "Celebrate", nature = "Nature"
        case foodCute = "Food & Cute", retro = "Retro", dreamy = "Dreamy", romantic = "Romantic", spooky = "Spooky", magic = "Magic"
        static let quick: [Self] = [.all, .mecha, .battle, .celebrate, .nature, .foodCute, .retro]
    }

    var search = ""
    var theme: KaraokeSearchTheme?
    var vibe = Vibe.all
    var resultCount: Int?
    var isFiltering: Bool { filter != .all || theme != nil || vibe != .all || !search.isEmpty }

    func reset(to suggestion: Vibe = .all) {
        filter = .all
        theme = nil
        search = ""
        vibe = suggestion
    }
    /// 19i: the categories of the **Customize** page.
    let effects = KaraokeEffectBrowser()
    /// The cards scroll. None of them moves until they rest.
    var isScrolling = false

    private struct Look: Hashable {
        let fill: KaraokeTagStyle?
        let animation: KaraokeAnimation
    }

    /// Counting the events of a preset takes a moment, and a card is drawn many times.
    @ObservationIgnored private var complexities: [Look: KaraokeComplexity] = [:]

    func complexity(of preset: KaraokeAnimationPreset) -> KaraokeComplexity {
        let look = Look(fill: preset.fill, animation: preset.animation)
        if let known = complexities[look] { return known }
        let complexity = preset.complexity
        complexities[look] = complexity
        return complexity
    }

    /// Nil until someone counted the events of the preset.
    func knownComplexity(of preset: KaraokeAnimationPreset) -> KaraokeComplexity? { complexities[Look(fill: preset.fill, animation: preset.animation)] }

    /// 20o: a flick brings a row of new cards into every other frame, and counting for one of them can take several frames.
    func countedComplexity(of preset: KaraokeAnimationPreset) async -> KaraokeComplexity? {
        let look = Look(fill: preset.fill, animation: preset.animation)
        if let known = complexities[look] { return known }
        guard let complexity = await Self.count(preset) else { return nil }
        complexities[look] = complexity
        return complexity
    }

    @concurrent nonisolated private static func count(_ preset: KaraokeAnimationPreset) async -> KaraokeComplexity? {
        Task.isCancelled ? nil : preset.complexity
    }

    /// 19j: the saved presets, with the ones of each pack below its name.
    static func custom(_ shelf: KaraokeAnimationShelf) -> [Shelf] {
        [Shelf(title: "Custom", presets: shelf.saved.filter(\.pack.isEmpty))] + shelf.packs.map { pack in Shelf(title: "Pack · \(pack)", presets: shelf.saved.filter { $0.pack == pack }) }
    }

    private typealias Entry = KaraokeSearchCatalog.Preset
    private typealias Index = KaraokeSearchIndex<Entry>
    private struct Directory {
        let saved: [KaraokeAnimationPreset]
        let index: Index
        let presets: [String: KaraokeAnimationPreset]
    }

    @ObservationIgnored private var directory: Directory?

    /// Keep the existing slot names searchable alongside the catalog's tags and original display names.
    private static func entries(_ shelf: KaraokeAnimationShelf) -> (items: [Entry], presets: [String: KaraokeAnimationPreset]) {
        var items: [Entry] = []
        var byName: [String: KaraokeAnimationPreset] = [:]
        func add(_ presets: [KaraokeAnimationPreset], _ group: String, _ category: KaraokePresetCategory? = nil) {
            for preset in presets {
                byName[preset.name] = preset
                items.append(KaraokeSearchCatalog.preset(preset, category: category, group: group, extra: [preset.summary]))
            }
        }
        add(shelf.open([none]), KaraokePresetCategory.cleanBroadcast.title, .cleanBroadcast)
        for category in KaraokePresetCategory.allCases { add(shelf.open(category.presets), category.title, category) }
        for row in custom(shelf) { add(row.presets, row.title) }
        add(shelf.open(KaraokeAnimationPreset.combos), "More Combinations")
        add(shelf.singles, "Single Effects")
        return (items, byName)
    }

    func prepare(_ shelf: KaraokeAnimationShelf) async {
        let saved = shelf.saved
        guard directory?.saved != saved else { return }
        let entries = Self.entries(shelf)
        let index = await Self.index(entries.items)
        guard !Task.isCancelled, saved == shelf.saved else { return }
        directory = Directory(saved: saved, index: index, presets: entries.presets)
    }

    @concurrent nonisolated private static func index(_ entries: [Entry]) async -> Index { Index(entries) }

    private func matches(_ shelf: KaraokeAnimationShelf) -> [Shelf] {
        if directory?.saved != shelf.saved {
            let entries = Self.entries(shelf)
            directory = Directory(saved: shelf.saved, index: Index(entries.items), presets: entries.presets)
        }
        guard let directory else { return [] }
        let index = directory.index
        let tokens = KaraokeSearchEngine.tokens(search)
        let weight = KaraokeComplexity.allCases.first { tokens.contains($0.rawValue) }
        let query = tokens.filter { token in
            guard let weight else { return true }
            return token != weight.rawValue && !(weight == .heavy && token == "fx")
        }.joined(separator: " ")
        let mood: Set<String>? = switch vibe {
        case .all: nil
        case .foodCute: Set(index.items.filter { [.food, .animals].contains($0.themeBucket) }.map(\.value))
            .union(KaraokeSearchEngine.search(query: "cute", in: index).map(\.item.value))
        default: Set(KaraokeSearchEngine.search(query: vibe.rawValue, in: index).map(\.item.value))
        }
        let allowed: Set<String>? = switch filter {
        case .favorites: Set(shelf.pins.listed.favorites)
        case .recent: Set(shelf.pins.listed.recent)
        case .category(let category): Set(shelf.open(category.presets).map(\.name))
        case .custom: Set(shelf.saved.map(\.name))
        case .all: nil
        }
        let categories = theme.map { Set($0.categories.map(\.title)) }
        let found = KaraokeSearchEngine.search(query: query, in: index).compactMap { result -> KaraokeAnimationPreset? in
            let entry = result.item
            guard categories?.contains(entry.groupTitle) != false, allowed?.contains(entry.value) != false,
                  mood?.contains(entry.value) != false, let preset = directory.presets[entry.value],
                  weight == nil || complexity(of: preset) == weight else { return nil }
            return preset
        }
        return found.isEmpty ? [] : [Shelf(title: "Search Results", presets: found)]
    }

    func shelves(of shelf: KaraokeAnimationShelf) -> [Shelf] {
        if !search.isEmpty || vibe != .all || theme != nil { return matches(shelf) }
        func pinned(_ filter: Filter, _ names: [String]) -> Shelf {
            Shelf(title: filter.title, presets: shelf.presets(named: names))
        }
        let all: [Shelf] = switch filter {
        case .favorites: [pinned(.favorites, shelf.pins.listed.favorites)]
        case .recent: [pinned(.recent, shelf.pins.listed.recent)]
        case .all:
            [pinned(.favorites, shelf.pins.listed.favorites), pinned(.recent, shelf.pins.listed.recent)]
                + KaraokePresetCategory.allCases.map { Shelf(title: $0.title, presets: ($0 == .cleanBroadcast ? [Self.none] : []) + shelf.open($0.presets)) }
                + Self.custom(shelf) + [
                    Shelf(title: "More Combinations", presets: shelf.open(KaraokeAnimationPreset.combos)),
                    Shelf(title: "Single Effects", presets: shelf.singles),
                ]
        case .category(let category): [Shelf(title: category.title, presets: shelf.open(category.presets))]
        case .custom: Self.custom(shelf)
        }
        return all.filter { !$0.presets.isEmpty }
    }
}

extension KaraokeAnimationPreset {
    /// `Entrance: Soft Fade · Beat: Glow Surge, Scale Pulse`.
    var summary: String {
        KaraokeAnimationEffects.Slot.allCases.map { ($0.rawValue, $0.used(in: animation)) }.filter { !$0.1.isEmpty }
            .map { "\($0.0): \($0.1.joined(separator: ", "))" }.joined(separator: " · ")
    }

    /// 19j: it has vocalists or a script and no effect for single lines, so only a Song Block can use it.
    var isOnlyForSongs: Bool { animation.isEmpty && extras?.isForSongs == true }

    /// **None**, which there is nothing to do with.
    var isPlain: Bool { animation.isEmpty && extras == nil }

    /// What its card shows: the first vocalist when there is no effect of its own.
    var sample: KaraokeAnimationPreset {
        guard isOnlyForSongs, let first = extras?.vocalists.first else { return self }
        return KaraokeAnimationPreset(
            name: name, fill: first.fill, animation: first.style.animation,
            palette: KaraokeColorPalette(of: first.style, particles: first.style.animation.particles, backdrop: first.style.animation.backdrop)
        )
    }
}
