import MultiLockOnSystemKit
import SwiftUI

/// The shortcut belongs to the field currently mounted in the page, sheet or icon popover.
struct KaraokeSearchBar: View {
    let title: String
    @Binding var text: String
    let count: Int?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Space.xs) {
            Button("Find", systemImage: "magnifyingglass") { focused = true }
                .keyboardShortcut("f", modifiers: .command)
                .help("Focus \(title) (⌘F)")
            TextField(title, text: $text)
                .textFieldStyle(.plain)
                .focused($focused)
                .help("Search names, effects, themes and moods")
            if let count {
                Text(count, format: .number)
                    .font(.caption.monospacedDigit())
                    .padding(.horizontal, Space.xs)
                    .background(Surface.card, in: Capsule())
                    .accessibilityLabel("\(count) results")
            }
            if !text.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") {
                    text = ""
                    focused = true
                }
                .help("Clear the search")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.plain)
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(Surface.control, in: Capsule())
        .overlay { Capsule().strokeBorder(focused ? Palette.accent : Surface.hairline) }
        .frame(maxWidth: LayoutMetric.inspectorMin)
    }
}

struct KaraokeLibrarySearch: View {
    @Bindable var gallery: KaraokeGallery

    var body: some View {
        switch gallery.page {
        case .library:
            KaraokeSearchBar(title: "Search Presets", text: $gallery.search, count: gallery.isFiltering ? gallery.resultCount : nil)
        case .customize:
            @Bindable var effects = gallery.effects
            KaraokeSearchBar(title: "Search Effects", text: $effects.search, count: effects.isSearching ? effects.results.count : nil)
        }
    }
}

struct KaraokeGalleryFilters: View {
    @Bindable var gallery: KaraokeGallery

    var body: some View {
        WrappingRow(spacing: Space.sm) {
            Menu(gallery.theme?.rawValue ?? "Theme") {
                Button("All Themes") { select(nil) }
                ForEach(KaraokeSearchTheme.allCases, id: \.self) { theme in
                    Menu(theme.rawValue) {
                        Button("All in \(theme.rawValue)") { select(theme) }
                        ForEach(theme.categories, id: \.self) { category in
                            Button(category.title) { select(nil, category: category) }
                        }
                    }
                }
            }
            .fixedSize()
            .help("Browse all \(KaraokePresetCategory.allCases.count) categories by theme")
            AdaptiveOptionPicker("Mood", options: KaraokeGallery.Vibe.allCases, selection: $gallery.vibe, help: "Filter by mood or style") {
                $0 == .all ? "All" : $0.rawValue
            }
            .fixedSize()
            pin(.favorites, "Favorites", "star")
            pin(.recent, "Recently Applied", "clock")
            pin(.custom, "Custom", "person")
        }
        .controlSize(.small)
        WrappingRow(spacing: Space.xs) {
            ForEach(KaraokeGallery.Vibe.quick, id: \.self) { vibe in
                KaraokePill(title: vibe.rawValue, isOn: vibe == .all ? !gallery.isFiltering : gallery.vibe == vibe,
                            help: vibe == .all ? "Clear the search and filters" : "Find \(vibe.rawValue) presets") {
                    if vibe == .all { gallery.reset() } else { gallery.vibe = gallery.vibe == vibe ? .all : vibe }
                }
            }
        }
        KaraokeFilterPills(filter: Binding(get: { gallery.filter }, set: { gallery.theme = nil; gallery.filter = $0 }))
    }

    private func select(_ theme: KaraokeSearchTheme?, category: KaraokePresetCategory? = nil) {
        if let category { gallery.filter = .category(category) }
        else if case .category = gallery.filter { gallery.filter = .all }
        gallery.theme = theme
    }

    private func pin(_ filter: KaraokeGallery.Filter, _ title: String, _ symbol: String) -> some View {
        Toggle(title, systemImage: symbol, isOn: Binding(get: { gallery.filter == filter }, set: { gallery.filter = $0 ? filter : .all }))
            .toggleStyle(.button)
            .help(filter.help)
    }
}
