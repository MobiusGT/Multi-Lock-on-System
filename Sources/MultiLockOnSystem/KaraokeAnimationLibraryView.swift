import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19d-2 The library

/// Every preset as a card with a picture that moves, and every effect to put together by hand. The sheet of Sub Review and the
/// Karaoke page show the same one.
struct KaraokeAnimationLibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Binding var choice: KaraokeAnimationChoice
    /// Of the preset that was clicked last, for `KaraokeAnimationNameRow`.
    @Binding var name: String
    /// 19d-3b: nil where lines cannot become a Song Block.
    var template: Binding<KaraokeTemplatePreset?>?
    /// The Style section scrolls its whole contents. Sheets scroll just the gallery.
    var inPage = false
    var compact = false
    @State private var showsFilters = false
    /// After each change, with what was there before.
    let settle: @MainActor (KaraokeAnimationChoice) -> Void

    var body: some View {
        let shelf = model.subReviewTools.animations
        @Bindable var gallery = shelf.gallery
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Picker("View", selection: $gallery.page) {
                    ForEach(KaraokeGallery.Page.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .help("Library has the presets. Customize has every effect on its own")
                KaraokeLibrarySearch(gallery: gallery)
                Spacer(minLength: 0)
                KaraokePresetMenu(shelf: shelf, make: startNew)
            }
            if let message = shelf.message ?? shelf.icons.message {
                InlineBanner(
                    symbol: message.isError ? "exclamationmark.triangle.fill" : "checkmark.circle", title: message.text, detail: nil, tone: message.isError ? .warning : .info,
                    actionTitle: "Dismiss", actionHelp: "Close this message"
                ) { (shelf.message, shelf.icons.message) = (nil, nil) }
            }
            switch gallery.page {
            case .library:
                HStack(alignment: .top, spacing: Space.sm) {
                    if compact {
                        Button("Filters", systemImage: "line.3.horizontal.decrease") { showsFilters = true }
                            .controlSize(.small)
                            .help("Filter presets by theme, mood, favorites or category")
                            .popover(isPresented: $showsFilters) {
                                VStack(alignment: .leading, spacing: Space.sm) { KaraokeGalleryFilters(gallery: gallery) }
                                    .padding(Space.lg)
                                    .frame(width: LayoutMetric.sheetRegular)
                            }
                        Spacer(minLength: 0)
                    } else {
                        VStack(alignment: .leading, spacing: Space.sm) { KaraokeGalleryFilters(gallery: gallery) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    // 20n-QA2: the chosen preset with all of its settings.
                    KaraokeCustomizeButton(hasPreset: !choice.animation.isEmpty) { gallery.page = .customize }
                        .controlSize(.small)
                }
                .task(id: shelf.saved) { await gallery.prepare(shelf) }
                scrolling { KaraokePresetCards(choice: $choice, name: $name, isChosen: template?.wrappedValue == nil, template: template, settle: settle) }
            case .customize:
                scrolling { KaraokeAnimationEffects(choice: $choice, browser: gallery.effects, settle: settle) }
            }
        }
        // Returning to Style keeps the selected tab and any unfinished search.
        .onChange(of: gallery.page, initial: !inPage) { _, page in
            if page == .customize { gallery.effects.open(for: choice) }
        }
        // 19j: any other file goes where the rest of the window would take it.
        .dropDestination(for: URL.self) { urls, _ in
            let presets = urls.filter(KaraokeGATXCodec.accepts)
            // 19l: a picture becomes an icon.
            if presets.isEmpty, let icon = urls.first(where: KaraokeIconFile.accepts) {
                Task { await shelf.icons.open(icon, undoManager: undoManager) }
                return true
            }
            guard !presets.isEmpty else { return model.handleSmartDrop(urls: urls, from: model.sidebar, undoManager: undoManager) }
            Task { await shelf.open(files: presets) }
            return true
        }
        .modifier(KaraokePresetSheets(shelf: shelf))
        // Another page of the app has no use for it.
        .onDisappear { gallery.isScrolling = false }
    }

    /// 19j: starts with nothing, on the page that has every effect.
    private func startNew() {
        let shelf = model.subReviewTools.animations, before = choice
        template?.wrappedValue = nil
        choice = KaraokeAnimationChoice(fill: before.fill, palette: before.palette)
        name = shelf.freeName("My Preset")
        shelf.gallery.page = .customize
        if choice != before { settle(before) }
    }

    @ViewBuilder
    private func scrolling(@ViewBuilder _ content: () -> some View) -> some View {
        if inPage {
            content()
        } else {
            ScrollView {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, Space.md)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onScrollPhaseChange { _, phase in
                model.subReviewTools.animations.gallery.isScrolling = phase.isScrolling
            }
        }
    }
}

/// Compact shortcuts beside the full theme hierarchy.
struct KaraokeFilterPills: View {
    @Binding var filter: KaraokeGallery.Filter

    static let genres = KaraokePresetCategory.genres.map(KaraokeGallery.Filter.category)
    static let foodAndAnimals = KaraokePresetCategory.foodAndAnimals.map(KaraokeGallery.Filter.category)
    static let iconic = KaraokePresetCategory.iconic.map(KaraokeGallery.Filter.category)
    static let themedPacks = KaraokePresetCategory.themedPacks.map(KaraokeGallery.Filter.category)
    static let pills: [KaraokeGallery.Filter] = [.category(.magicalGirl)]

    var body: some View {
        WrappingRow(spacing: Space.xs) {
            menu("Anime Genres", Self.genres, help: "Choose an anime genre")
            menu("Food & Animals", Self.foodAndAnimals, help: "Choose food or animal effects")
            menu("Iconic VFX", Self.iconic, help: "Choose a cinematic effect")
            menu("Themed Packs", Self.themedPacks, help: "Choose a music, festival, weather or gaming pack")
            ForEach(shortcuts, id: \.self) { pill in
                KaraokePill(title: pill.title, isOn: filter == pill, help: pill.help) {
                    filter = filter == pill ? .all : pill
                }
            }
        }
    }

    private var shortcuts: [KaraokeGallery.Filter] {
        guard case .category = filter, !(Self.genres + Self.foodAndAnimals + Self.iconic + Self.themedPacks + Self.pills).contains(filter)
        else { return Self.pills }
        return Self.pills + [filter]
    }

    /// Several filters below one title.
    private func menu(_ title: String, _ filters: [KaraokeGallery.Filter], help: String) -> some View {
        let isOn = filters.contains(filter)
        return Menu {
            ForEach(filters, id: \.self) { one in
                Toggle(one.title, isOn: Binding(get: { filter == one }, set: { if $0 { filter = one } }))
            }
        } label: {
            label(isOn ? filter.title : title, isOn: isOn, symbol: "chevron.down")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(isOn ? "\(title), \(filter.title)" : title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(isOn ? filter.help : help)
    }

    private func label(_ title: String, isOn: Bool, symbol: String? = nil) -> some View {
        HStack(spacing: Space.xs) {
            Text(title)
            if let symbol { Image(systemName: symbol).imageScale(.small) }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(isOn ? Palette.accentText : .secondary)
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(isOn ? Palette.accentSoft : Surface.card, in: Capsule())
        .overlay { Capsule().strokeBorder(isOn ? Palette.accent : Surface.hairline) }
        .contentShape(.capsule)
    }
}

// MARK: - 19g The cards

/// The presets for the filter and the search, with the templates below them.
private struct KaraokePresetCards: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @Binding var choice: KaraokeAnimationChoice
    @Binding var name: String
    /// 19d-3b: false while a template is chosen, so no preset looks like the chosen one.
    let isChosen: Bool
    let template: Binding<KaraokeTemplatePreset?>?
    let settle: @MainActor (KaraokeAnimationChoice) -> Void

    var body: some View {
        let shelf = model.subReviewTools.animations, gallery = shelf.gallery, shelves = gallery.shelves(of: shelf)
        let current = !isChosen ? nil : choice.animation.isEmpty ? KaraokeGallery.none.name : shelf.preset(for: choice, named: name)?.name
        VStack(alignment: .leading, spacing: Space.md) {
            if !shelves.isEmpty {
                let palette = choice.palette
                KaraokeTileGrid(.preset, shelves: shelves.map { ($0.title, $0.presets) }) { preset in
                    face(of: preset, palette: palette, isChosen: preset.name == current, shelf: shelf)
                }
                .frame(maxWidth: .infinity)
            }
            if shelves.isEmpty { empty(gallery) }
            if let template, !gallery.isFiltering {
                VStack(alignment: .leading, spacing: Space.xs) {
                    title("Templates")
                    KaraokeTemplatePresets(preset: template, allowsRemoval: true)
                }
            }
        }
        .onChange(of: shelves.reduce(0) { $0 + $1.presets.count }, initial: true) { _, count in gallery.resultCount = count }
        .onChange(of: gallery.filter, initial: true) { shelf.pins.list() }
        .onAppear { if name.isEmpty, let current, !choice.animation.isEmpty { name = current } }
    }

    /// A preset with its picture. It moves while it is chosen or the pointer is over it, and rests while the cards scroll.
    private func face(of preset: KaraokeAnimationPreset, palette: KaraokeColorPalette?, isChosen: Bool, shelf: KaraokeAnimationShelf) -> KaraokeTileFace {
        let gallery = shelf.gallery, sample = KaraokePreviewSample(preset.sample, palette: preset.isOnlyForSongs ? nil : palette)
        // 21c: a second click is the same as **None**. It keeps the fill and the colors.
        let clears = !preset.isOnlyForSongs && !preset.animation.isEmpty
        let known = preset.isOnlyForSongs ? nil : gallery.knownComplexity(of: preset)
        let count: @MainActor () async -> KaraokeTileFace.Badge? = {
            guard !preset.isOnlyForSongs, let complexity = await gallery.countedComplexity(of: preset) else { return nil }
            return KaraokeTileFace.Badge(complexity)
        }
        return KaraokeTileFace(
            title: preset.name, isOn: isChosen,
            help: {
                KaraokeChoiceHint.text(
                    preset.isOnlyForSongs ? "\(preset.name). \(preset.contents). Use it under Vocalists in a Song Block"
                        : preset.animation.isEmpty ? "No movement. The syllables only fill with color" : "\(preset.name). \(preset.summary)",
                    isOn: isChosen, clears: clears
                )
            },
            badge: known.map { KaraokeTileFace.Badge($0) }, findBadge: count,
            symbol: preset.isOnlyForSongs ? ("music.mic", "For Song Blocks") : nil,
            // **None** is always the first one of its shelf.
            favorite: preset.animation.isEmpty ? nil : preset.name, movesWhenChosen: true, look: sample,
            still: { [previews = shelf.previews] in try await previews.still(of: sample) },
            frames: { [previews = shelf.previews] in try await previews.frames(of: sample) },
            menu: { NSHostingMenu(rootView: KaraokePresetCardItems(preset: preset, pins: shelf.pins) {
                // 19j: what else can be done with it.
                KaraokePresetItems(preset: preset, shelf: shelf, undoManager: undoManager) {
                    use(preset)
                    gallery.page = .customize
                }
            }) },
            press: { if isChosen, clears { use(KaraokeGallery.none) } else { use(preset) } }
        )
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private func empty(_ gallery: KaraokeGallery) -> some View {
        if gallery.search.isEmpty, gallery.theme == nil, gallery.vibe == .all {
            let (text, symbol) = switch gallery.filter {
            case .favorites: ("No favorites yet. Point at a preset and click its star.", "star")
            case .recent: ("Nothing used yet. A preset comes here when lines or a song get it.", "clock")
            default: ("No saved presets yet. Put effects together under Customize, name them and click Save, or drop a .gatx file here.", "square.stack.3d.up")
            }
            Label(text, systemImage: symbol)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Label("No matching presets", systemImage: "magnifyingglass")
                .foregroundStyle(.secondary)
        }
        WrappingRow(spacing: Space.sm) {
            Button("Clear Search") { gallery.reset() }
                .controlSize(.small)
                .help("Show all presets and remove filters")
            ForEach([KaraokeGallery.Vibe.mecha, .celebrate, .nature], id: \.self) { vibe in
                KaraokePill(title: vibe.rawValue, isOn: false, help: "Try \(vibe.rawValue) instead") { gallery.reset(to: vibe) }
            }
        }
    }

    private func use(_ preset: KaraokeAnimationPreset) {
        // 19j: vocalists are for a Song Block. Here they can only be read.
        guard !preset.isOnlyForSongs else { return model.subReviewTools.animations.describing = .init(name: preset.name) }
        let before = choice
        name = preset.animation.isEmpty ? "" : preset.name
        choice.use(preset)
        settle(before)
    }
}

/// The context menu of a card.
private struct KaraokePresetCardItems<Items: View>: View {
    let preset: KaraokeAnimationPreset
    let pins: KaraokePins
    @ViewBuilder let items: Items

    var body: some View {
        if !preset.animation.isEmpty {
            let isFavorite = pins.isFavorite(preset.name)
            Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: isFavorite ? "star.slash" : "star") { pins.toggleFavorite(preset.name) }
        }
        if !preset.isPlain { items }
    }
}

/// How much a player has to draw, on every card.
struct KaraokeComplexityBadge: View {
    let complexity: KaraokeComplexity
    /// 19l: nil for a preset.
    var help: String?

    var body: some View {
        Text(complexity.title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(complexity.tone.foreground)
            .padding(.horizontal, Space.xs)
            .background(complexity.tone.fill, in: Capsule())
            .fixedSize()
            .help(help ?? complexity.help)
    }
}

// MARK: - The name

/// Keeps the effects under a name, and copies or deletes a saved combination.
struct KaraokeAnimationNameRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    let choice: KaraokeAnimationChoice
    @Binding var name: String

    var body: some View {
        let shelf = model.subReviewTools.animations, isSaved = shelf.isSaved(name)
        HStack(spacing: Space.sm) {
            TextField("Name", text: $name, prompt: Text("Name of your combination"))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: LayoutMetric.inspectorMin)
                .help("Save keeps the effects under this name, for every episode")
            Button("Save") { shelf.save(choice, named: name, undoManager: undoManager) }
                .disabled(choice.animation.isEmpty || !shelf.canSave(choice, named: name))
                .help(isSaved ? "Replace the saved combination with this name" : "Keep these effects under this name")
            Button("Duplicate") { name = shelf.duplicate(choice, named: name, undoManager: undoManager) }
                .disabled(choice.animation.isEmpty)
                .help("Save a copy under a name of its own")
            Button("Delete", role: .destructive) { shelf.delete(named: name, undoManager: undoManager) }
                .disabled(!isSaved)
                .help("Take the saved combination out of the list. Lines that use it keep their effects (undo with ⌘Z)")
            Button("Details…") { shelf.describing = .init(name: name.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .disabled(!isSaved)
                .help("Change the name, pack, notes and font of the saved combination")
        }
    }
}
