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
    /// Of the cards. Nil takes all the room there is.
    var cardsHeight: CGFloat?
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
                switch gallery.page {
                case .library: KaraokeSearchField(title: "Search Presets", prompt: "Search presets", help: "Search names, categories and effects", text: $gallery.search)
                case .customize:
                    @Bindable var effects = gallery.effects
                    KaraokeSearchField(title: "Search Effects", prompt: "Search effects", help: "Search the effects of every slot and their categories", text: $effects.search)
                }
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
                KaraokeFilterPills(filter: $gallery.filter)
                scrolling { KaraokePresetCards(choice: $choice, name: $name, isChosen: template?.wrappedValue == nil, template: template, settle: settle) }
                    .frame(height: cardsHeight)
            case .customize:
                let effects = KaraokeAnimationEffects(choice: $choice, browser: gallery.effects, settle: settle)
                if cardsHeight == nil { scrolling { effects } } else { effects }
            }
        }
        .onChange(of: gallery.page, initial: true) { _, page in
            guard page == .customize else { return }
            // On a page that scrolls already, the slots start closed. In the sheet, the ones that the preset uses are open.
            if cardsHeight == nil { gallery.effects.open(for: choice) } else { gallery.effects.close() }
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

    private func scrolling(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                // The bar of a scroll view that always shows one must not cover the numbers.
                .padding(.trailing, Space.md)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onScrollPhaseChange { _, phase in
            let gallery = model.subReviewTools.animations.gallery
            if gallery.isScrolling != phase.isScrolling { gallery.isScrolling = phase.isScrolling }
        }
    }
}

private struct KaraokeSearchField: View {
    let title: String
    let prompt: String
    let help: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(title, text: $text, prompt: Text(prompt))
                .textFieldStyle(.plain)
                .help(help)
            if !text.isEmpty {
                Button("Clear Search", systemImage: "xmark.circle.fill") { text = "" }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Clear the search")
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(Surface.control, in: Capsule())
        .overlay { Capsule().strokeBorder(Surface.hairline) }
        .frame(maxWidth: LayoutMetric.inspectorMin)
    }
}

struct KaraokeFilterPills: View {
    @Binding var filter: KaraokeGallery.Filter

    static let genres = KaraokePresetCategory.genres.map(KaraokeGallery.Filter.category)
    /// 19n
    static let signatures = KaraokePresetCategory.signatures.map(KaraokeGallery.Filter.category)
    /// 19w
    static let foodAndAnimals = KaraokePresetCategory.foodAndAnimals.map(KaraokeGallery.Filter.category)
    /// 19r
    static let impactsAndDrops = KaraokePresetCategory.impactsAndDrops.map(KaraokeGallery.Filter.category)
    /// 19t
    static let iconic = KaraokePresetCategory.iconic.map(KaraokeGallery.Filter.category)
    /// 19u
    static let elementsAndStage = KaraokePresetCategory.elementsAndStage.map(KaraokeGallery.Filter.category)
    /// 19x
    static let themedPacks = KaraokePresetCategory.themedPacks.map(KaraokeGallery.Filter.category)
    /// Grouped categories stay in compact dropdown menus so the gallery cards keep their room.
    private static let grouped = Set(genres + signatures + foodAndAnimals + impactsAndDrops + iconic + elementsAndStage + themedPacks)
    static let pills = KaraokeGallery.Filter.allCases.filter { !grouped.contains($0) }

    var body: some View {
        WrappingRow(spacing: Space.xs) {
            ForEach(Self.pills, id: \.self) { pill in
                if pill == .custom {
                    menu("Themed Packs", Self.themedPacks, help: "Show the presets with music, festival, space, weather or gaming guides and FX")
                    menu("Elements & Stage", Self.elementsAndStage, help: "Show the presets with elements, balloons, creative effects or stage transitions")
                    menu("Iconic VFX", Self.iconic, help: "Show the presets with mecha fields, power auras, energy sweeps or cinematic cuts")
                    menu("Impacts & Drops", Self.impactsAndDrops, help: "Show the presets with bounce impacts, butterflies or full turns that fall")
                    menu("Food & Animals", Self.foodAndAnimals, help: "Show the presets with food & animal bounce guides, line tracks and impact FX")
                    menu("Signature FX", Self.signatures, help: "Show the presets with ghosts, mist, emblems, handoffs or flowing colors")
                    menu("Anime Genres", Self.genres, help: "Show the presets of one genre, from Mecha & Sci-Fi to Retro OVA & City Pop")
                }
                let isOn = pill == filter
                Button { filter = pill } label: { label(pill.title, isOn: isOn) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                    .help(pill.help)
                    .kitMotion(.snappy, value: isOn)
            }
        }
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
                            ) { use(preset) } items: {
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
            if let template, gallery.filter == .all, gallery.search.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    title("Templates")
                    KaraokeTemplatePresets(preset: template)
                }
            }
        }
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
        if gallery.search.isEmpty {
            let (text, symbol) = switch gallery.filter {
            case .favorites: ("No favorites yet. Point at a preset and click its star.", "star")
            case .recent: ("Nothing used yet. A preset comes here when lines or a song get it.", "clock")
            default: ("No saved presets yet. Put effects together under Customize, name them and click Save, or drop a .gatx file here.", "square.stack.3d.up")
            }
            Label(text, systemImage: symbol)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Label("No preset matches “\(gallery.search)”.", systemImage: "magnifyingglass")
                .foregroundStyle(.secondary)
            if gallery.filter != .all {
                Button("Search All Presets") { gallery.filter = .all }
                    .controlSize(.small)
                    .help("Look in every category")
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
    /// 19j: what else can be done with it.
    @ViewBuilder let items: Items
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous), complexity = gallery.complexity(of: preset)
        Button(action: use) {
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
        .accessibilityLabel(preset.name)
        .accessibilityValue(complexity.title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .help(preset.isOnlyForSongs ? "\(preset.name). \(preset.contents). Use it under Vocalists in a Song Block"
            : preset.animation.isEmpty ? "No movement. The syllables only fill with color" : "\(preset.name). \(preset.summary)")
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
