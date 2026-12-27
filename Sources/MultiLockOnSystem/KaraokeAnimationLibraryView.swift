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
            ForEach(shelves) { row in
                VStack(alignment: .leading, spacing: Space.xs) {
                    title(row.title)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: LayoutMetric.karaokeCardWidth), spacing: Space.sm)], alignment: .leading, spacing: Space.sm) {
                        ForEach(row.presets) { preset in
                            KaraokePresetCard(
                                preset: preset, palette: choice.palette, isChosen: preset.name == current, gallery: gallery, previews: shelf.previews, pins: shelf.pins
                            ) { use(preset) } clear: { use(KaraokeGallery.none) } items: {
                                KaraokePresetItems(preset: preset, shelf: shelf, undoManager: undoManager) {
                                    use(preset)
                                    gallery.page = .customize
                                }
                            }
                        }
                    }
                }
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

/// A preset with its picture. It moves while it is chosen or the pointer is over it, and rests while the cards scroll.
private struct KaraokePresetCard<Items: View>: View {
    let preset: KaraokeAnimationPreset
    let palette: KaraokeColorPalette?
    let isChosen: Bool
    let gallery: KaraokeGallery
    let previews: KaraokePreviewThumbnailCache
    let pins: KaraokePins
    let use: () -> Void
    /// 21c: the same as **None**. It keeps the fill and the colors.
    let clear: () -> Void
    /// 19j: what else can be done with it.
    @ViewBuilder let items: Items
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous), complexity = gallery.complexity(of: preset)
        KaraokeChoiceButton(
            title: preset.name, value: complexity.title, isOn: isChosen,
            help: preset.isOnlyForSongs ? "\(preset.name). \(preset.contents). Use it under Vocalists in a Song Block"
                : preset.animation.isEmpty ? "No movement. The syllables only fill with color" : "\(preset.name). \(preset.summary)",
            clear: preset.isOnlyForSongs || preset.animation.isEmpty ? nil : clear, use: use
        ) {
            VStack(alignment: .leading, spacing: Space.xs) {
                KaraokeCardPicture(
                    sample: KaraokePreviewSample(preset.sample, palette: preset.isOnlyForSongs ? nil : palette), previews: previews, isMoving: (isChosen || isHovered) && !gallery.isScrolling
                )
                HStack(spacing: Space.xs) {
                    Text(preset.name)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if preset.isOnlyForSongs {
                        Image(systemName: "music.mic")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("For Song Blocks")
                    } else {
                        KaraokeComplexityBadge(complexity: complexity)
                    }
                }
            }
            .padding(Space.xs)
            .background(isChosen ? Palette.accentSoft : isHovered ? Surface.cardHover : Surface.card, in: shape)
            .overlay { shape.strokeBorder(isChosen ? Palette.accent : Surface.hairline) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .contextMenu {
            favoriteItem
            if !preset.isPlain { items }
        }
        // The star is only there under a pointer.
        .accessibilityActions { favoriteItem }
        .overlay(alignment: .topTrailing) {
            // **None** is always the first one of its shelf.
            if !preset.animation.isEmpty { KaraokeFavoriteStar(name: preset.name, pins: pins, isShown: isHovered).padding(Space.sm) }
        }
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var favoriteItem: some View {
        if !preset.animation.isEmpty {
            let isFavorite = pins.isFavorite(preset.name)
            Button(isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: isFavorite ? "star.slash" : "star") { pins.toggleFavorite(preset.name) }
        }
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

/// The pictures of a sample. Without `isMoving` there is one still picture and no timer.
private struct KaraokeCardPicture: View {
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    let sample: KaraokePreviewSample
    let previews: KaraokePreviewThumbnailCache
    let isMoving: Bool
    @State private var still: CGImage?
    @State private var frames: [CGImage] = []
    @State private var place = KaraokePreviewSample.restFrame

    private struct Motion: Equatable {
        let sample: KaraokePreviewSample
        let isOn: Bool
    }

    var body: some View {
        ZStack {
            Surface.videoCanvas
            if let image = frames.indices.contains(place) ? frames[place] : still {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            }
        }
        .aspectRatio(CGSize(width: KaraokePreviewSample.tileWidth, height: KaraokePreviewSample.tileHeight), contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .task(id: sample) {
            // A color that someone drags through its shades is drawn once it rests.
            if still != nil { do { try await Task.sleep(for: .milliseconds(300)) } catch { return } }
            guard let image = try? await previews.still(of: sample), !Task.isCancelled else { return }
            still = image
        }
        .task(id: Motion(sample: sample, isOn: isMoving && !reducesMotion)) { await move() }
    }

    private func move() async {
        guard isMoving, !reducesMotion else {
            // It stops as it was drawn at first.
            (frames, place) = ([], KaraokePreviewSample.restFrame)
            return
        }
        // Not for a card that the pointer only passes.
        do { try await Task.sleep(for: .milliseconds(frames.isEmpty ? 60 : 300)) } catch { return }
        guard let strip = try? await previews.frames(of: sample), !Task.isCancelled else { return }
        frames = strip
        while !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(KaraokePreviewSample.frameMs)) } catch { return }
            place = (place + 1) % strip.count
        }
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
