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
    var search = ""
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

    /// 19j: the saved presets, with the ones of each pack below its name.
    static func custom(_ shelf: KaraokeAnimationShelf) -> [Shelf] {
        [Shelf(title: "Custom", presets: shelf.saved.filter(\.pack.isEmpty))] + shelf.packs.map { pack in Shelf(title: "Pack · \(pack)", presets: shelf.saved.filter { $0.pack == pack }) }
    }

    /// The cards for the filter and the search.
    func shelves(of shelf: KaraokeAnimationShelf) -> [Shelf] {
        let words = search.split(whereSeparator: \.isWhitespace)
        // 19i: on top of everything else, but a search finds each preset once.
        let favorites = Shelf(title: Filter.favorites.title, presets: shelf.presets(named: shelf.pins.listed.favorites))
        let recent = Shelf(title: Filter.recent.title, presets: shelf.presets(named: shelf.pins.listed.recent))
        let all: [Shelf] = switch filter {
        case .favorites: [favorites]
        case .recent: [recent]
        case .all:
            // **None** is the plainest of the plain ones.
            (words.isEmpty ? [favorites, recent] : []) + KaraokePresetCategory.allCases.map { Shelf(title: $0.title, presets: ($0 == .cleanBroadcast ? [Self.none] : []) + shelf.open($0.presets)) }
                + Self.custom(shelf) + [
                    Shelf(title: "More Combinations", presets: shelf.open(KaraokeAnimationPreset.combos)),
                    Shelf(title: "Single Effects", presets: shelf.singles),
                ]
        case .category(let category): [Shelf(title: category.title, presets: shelf.open(category.presets))]
        case .custom: Self.custom(shelf)
        }
        // 19h: with this many presets, the events are only counted for someone who may be looking for them.
        let asksForWeight = words.contains { word in KaraokeComplexity.allCases.contains { $0.title.localizedStandardContains(word) } }
        return all.compactMap { shelf in
            let found = words.isEmpty ? shelf.presets : shelf.presets.filter { preset in
                let text = "\(preset.name) \(shelf.title) \(preset.extras?.tags.joined(separator: " ") ?? "") \(preset.summary) \(asksForWeight ? complexity(of: preset).title : "")"
                return words.allSatisfy { text.localizedStandardContains($0) }
            }
            return found.isEmpty ? nil : Shelf(title: shelf.title, presets: found)
        }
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
