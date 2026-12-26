import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19i Favorites and the last ones

/// The presets with a star, and the ones that were used last, by their names. Both are there after the app quits.
@MainActor
@Observable
final class KaraokePins {
    static let favoritesKey = "subReview.karaokeFavorites"
    static let recentKey = "subReview.karaokeRecent"
    static let recentLimit = 12

    private(set) var favorites: [String] { didSet { defaults?.set(favorites, forKey: Self.favoritesKey) } }
    /// The last one first.
    private(set) var recent: [String] { didSet { defaults?.set(recent, forKey: Self.recentKey) } }
    /// What the library lists. It follows when the cards appear or the filter changes, so no card moves away from the pointer.
    private(set) var listed: (favorites: [String], recent: [String])
    @ObservationIgnored private let defaults: UserDefaults?

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        // 20b: a star stays on a preset of the app that has another name now.
        func names(_ key: String) -> [String] { (defaults?.stringArray(forKey: key) ?? []).map { KaraokeAnimationPreset.renamed[$0] ?? $0 } }
        let favorites = names(Self.favoritesKey), recent = names(Self.recentKey)
        (self.favorites, self.recent, listed) = (favorites, recent, (favorites, recent))
    }

    func isFavorite(_ name: String) -> Bool { favorites.contains(name) }

    func toggleFavorite(_ name: String) {
        if isFavorite(name) { favorites.removeAll { $0 == name } } else { favorites.append(name) }
    }

    func noteUse(of name: String) {
        guard recent.first != name else { return }
        recent = Array(([name] + recent.filter { $0 != name }).prefix(Self.recentLimit))
    }

    /// 19j: a preset has another name now.
    func rename(_ old: String, to new: String) {
        func renamed(_ names: [String]) -> [String] { names.filter { $0 != new }.map { $0 == old ? new : $0 } }
        if favorites.contains(old) { favorites = renamed(favorites) }
        if recent.contains(old) { recent = renamed(recent) }
        listed = (renamed(listed.favorites), renamed(listed.recent))
    }

    func list() {
        if listed != (favorites, recent) { listed = (favorites, recent) }
    }
}

extension KaraokeAnimationShelf {
    /// Of the names that still have a preset. A saved one can be deleted.
    func presets(named names: [String]) -> [KaraokeAnimationPreset] { names.compactMap(preset(named:)) }

    /// Lines or a song move like this now.
    func noteUse(of choice: KaraokeAnimationChoice, named name: String = "") {
        if let preset = preset(for: choice, named: name) { pins.noteUse(of: preset.name) }
    }
}

/// The star of a card. It is there under the pointer, and stays on a favorite.
struct KaraokeFavoriteStar: View {
    let name: String
    let pins: KaraokePins
    let isShown: Bool

    var body: some View {
        let isFavorite = pins.isFavorite(name)
        Button { pins.toggleFavorite(name) } label: {
            Image(systemName: isFavorite ? "star.fill" : "star")
                .font(.caption)
                .foregroundStyle(isFavorite ? Palette.accentText : .secondary)
                .frame(width: Space.xxl, height: Space.xxl)
                .background(Surface.control, in: Circle())
                .overlay { Circle().strokeBorder(Surface.hairline) }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .opacity(isShown || isFavorite ? 1 : 0)
        .accessibilityLabel(isFavorite ? "Remove \(name) from Favorites" : "Add \(name) to Favorites")
        .help(isFavorite ? "Take \(name) out of the favorites" : "Keep \(name) in the favorites, at the top of the library")
    }
}
