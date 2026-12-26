import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19l A picture becomes an icon

/// The picture and what libass draws of its icon, side by side, with everything that changes the result.
struct KaraokeIconImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var item: KaraokeIconImport

    var body: some View {
        let source = item.picture.source, isPixel = item.options.mode == .pixel
        VStack(alignment: .leading, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Import Custom Icon")
                    .font(.headline)
                Text("\(source.name) · \(source.width) × \(source.height) pixels")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(source.name)
            }
            HStack(alignment: .top, spacing: Space.lg) {
                pane("Original", item.picture.original, isSharp: isPixel, help: "The picture as it is in the file")
                pane("Preview", item.preview, isSharp: false, help: "Drawn by libass, the renderer of mpv and IINA")
                    .overlay { if item.isConverting, item.preview == nil { ProgressView().controlSize(.small) } }
            }
            facts
            Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.sm) {
                GridRow {
                    label("Name")
                    HStack(spacing: Space.md) {
                        TextField("Name", text: $item.name, prompt: Text(source.name))
                            .textFieldStyle(.roundedBorder)
                            .help("The name of the icon under My Icons")
                        Picker("Style", selection: $item.options.mode) {
                            ForEach(KaraokeImageVectorImporter.Mode.allCases, id: \.self) { Text($0.title) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                        .help(item.options.mode.help)
                    }
                }
                slider(
                    "Colors", Binding(get: { Double(item.options.colorCount) }, set: { item.options.colorCount = Int($0.rounded()) }), Self.colors, "\(item.options.colorCount)",
                    help: "At most this many colors. Each one is a layer that a player draws"
                )
                if !isPixel {
                    slider("Detail", $item.options.detail, 0...1, item.options.detail.formatted(.percent.precision(.fractionLength(0))), help: "Less has smooth edges and few points. More stays close to every edge")
                }
                if source.isOpaque {
                    slider(
                        "Remove Background", $item.options.background, KaraokeImageVectorImporter.Options.backgroundRange,
                        item.options.background == 0 ? "Off" : item.options.background.formatted(.percent.precision(.fractionLength(0))),
                        help: "This picture has no transparency. Everything that touches its edges and looks like its corners goes away. More removes more shades"
                    )
                }
            }
            KaraokeSongNote("Drawings with flat colors work best. A photo becomes a poster of a few colors. Icons stay on this Mac and in presets that you export.")
            HStack(spacing: Space.sm) {
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help("Close without importing (Esc)")
                Button(item.use == nil ? "Add to My Icons" : "Use Icon") {
                    item.finish()
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!item.canFinish)
                .help(item.use.map { "Draw \($0) as this icon, and keep it under My Icons (undo with ⌘Z)" } ?? "Keep this icon for guides, particles and backdrops (undo with ⌘Z)")
            }
        }
        .padding(Space.xl)
        .frame(width: LayoutMetric.sheetWide)
        .gridArea("icon-import")
        .noInitialFocus()
        .task(id: item.options) { await item.convert() }
    }

    private static let colors = Double(KaraokeImageVectorImporter.Options.colorRange.lowerBound)...Double(KaraokeImageVectorImporter.Options.colorRange.upperBound)

    private var facts: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                if let icon = item.result?.icon {
                    KaraokeComplexityBadge(complexity: icon.weight, help: icon.weight.iconHelp)
                    Text(icon.size)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                } else if let problem = item.problem {
                    KaraokeSongNote(problem, isWarning: true)
                } else {
                    Text("Converting…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: Space.lg)
            ForEach(item.result?.notes ?? [], id: \.self) { KaraokeSongNote($0) }
        }
    }

    private func pane(_ title: String, _ image: CGImage?, isSharp: Bool, help: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(isSharp ? .none : .high)
                        .aspectRatio(contentMode: .fit)
                        .padding(Space.sm)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: LayoutMetric.iconPreviewHeight)
            .background(Surface.videoCanvas, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isImage)
            .help(help)
        }
    }

    private func label(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private func slider(_ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ shown: String, help: String) -> some View {
        GridRow {
            label(title)
            HStack(spacing: Space.md) {
                Slider(value: value, in: range) { Text(title) }
                    .labelsHidden()
                    .accessibilityValue(shown)
                    .help(help)
                Text(shown)
                    .monospacedDigit()
                    .frame(width: Space.section + Space.sm, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Words

extension KaraokeImageVectorImporter.Mode {
    var title: String {
        switch self {
        case .smooth: "Smooth Shapes"
        case .pixel: "Pixel Sprite"
        }
    }

    var help: String {
        switch self {
        case .smooth: "Follows the edges of each color with smooth outlines. For logos, emblems and drawings"
        case .pixel: "Every pixel stays a sharp square. For pixel art of up to \(KaraokeImageVectorImporter.spriteSide) × \(KaraokeImageVectorImporter.spriteSide) pixels"
        }
    }
}

extension KaraokeComplexity {
    /// 19l: of an icon, whose points count and not its events.
    var iconHelp: String {
        switch self {
        case .light: "Light: a simple icon. Every player draws it"
        case .medium: "Medium: fine for a guide and for shapes behind syllables. As particles, use a low density"
        case .heavy: "Heavy: many points. Use it as a guide, not as particles, for slow players and TVs"
        }
    }
}

extension CompositeVectorIcon {
    /// `3 of 12 layers · 96 of 400 points`.
    var size: String { "\(layers.count) of \(Self.maxLayers) layers · \(vertexCount) of \(Self.maxVertices) points" }
}

// MARK: - Choosing one

/// Every icon there is: the ones that someone imported, and those of the app.
struct KaraokeIconChooser: View {
    enum Group: String, CaseIterable, Identifiable {
        case all = "All"
        case mine = "My Icons"
        case icons = "Icons"
        case anime = "Anime Guides"
        case food = "Food & Treats"
        case animals = "Animals & Creatures"
        case frames = "Frames & Bursts"
        // 19x
        case music = "Music & Instruments"
        case matsuri = "Festival & Matsuri"
        case spaceWeather = "Space, Sky & Weather"
        case gaming = "Gaming & Tabletop"
        // 20h
        case warriors = "Warriors"
        case mecha = "Mecha"
        case magical = "Magical"
        case yokaiGothic = "Yokai & Gothic"
        case schoolSummer = "School & Summer"
        case sportsTravel = "Sports & Travel"
        // 20i
        case stylizedGearMasks = "Stylized Gear & Masks"
        case stylizedKeepsakesGadgets = "Stylized Keepsakes & Gadgets"
        case stylizedVehiclesCurios = "Stylized Vehicles & Curios"

        var id: String { rawValue }
    }

    let shelf: KaraokeIconShelf
    /// The one that is in use.
    let current: CompositeVectorIcon?
    let undoManager: UndoManager?
    let choose: (CompositeVectorIcon) -> Void
    @State private var selectedGroup: Group
    @State private var search = ""
    @State private var index: KaraokeSearchIndex<KaraokeSearchCatalog.Icon>?

    @concurrent nonisolated static func makeIndex(saved: [CompositeVectorIcon]) async -> KaraokeSearchIndex<KaraokeSearchCatalog.Icon> {
        KaraokeSearchIndex(saved.map { KaraokeSearchCatalog.icon($0) } + KaraokeSearchCatalog.icons)
    }

    init(
        shelf: KaraokeIconShelf, current: CompositeVectorIcon?, undoManager: UndoManager?,
        initialGroup: Group = .all, choose: @escaping (CompositeVectorIcon) -> Void
    ) {
        self.shelf = shelf
        self.current = current
        self.undoManager = undoManager
        self.choose = choose
        self._selectedGroup = State(initialValue: initialGroup)
    }

    var body: some View {
        let filtering = !KaraokeSearchEngine.tokens(search).isEmpty
        let matches = filtering ? index.map { KaraokeSearchEngine.search(query: search, in: $0) } : nil
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Picker("Category", selection: $selectedGroup) {
                    Section {
                        Text(Group.all.rawValue).tag(Group.all)
                        Text(Group.mine.rawValue).tag(Group.mine)
                        Text(Group.icons.rawValue).tag(Group.icons)
                        Text(Group.frames.rawValue).tag(Group.frames)
                    }
                    Section("Anime & Creature Guides") {
                        Text(Group.anime.rawValue).tag(Group.anime)
                        Text(Group.food.rawValue).tag(Group.food)
                        Text(Group.animals.rawValue).tag(Group.animals)
                    }
                    Section("Themed Packs") {
                        Text(Group.music.rawValue).tag(Group.music)
                        Text(Group.matsuri.rawValue).tag(Group.matsuri)
                        Text(Group.spaceWeather.rawValue).tag(Group.spaceWeather)
                        Text(Group.gaming.rawValue).tag(Group.gaming)
                    }
                    Section("Guide Packs") {
                        Text(Group.warriors.rawValue).tag(Group.warriors)
                        Text(Group.mecha.rawValue).tag(Group.mecha)
                        Text(Group.magical.rawValue).tag(Group.magical)
                        Text(Group.yokaiGothic.rawValue).tag(Group.yokaiGothic)
                        Text(Group.schoolSummer.rawValue).tag(Group.schoolSummer)
                        Text(Group.sportsTravel.rawValue).tag(Group.sportsTravel)
                    }
                    Section("Stylized Guides") {
                        Text(Group.stylizedGearMasks.rawValue).tag(Group.stylizedGearMasks)
                        Text(Group.stylizedKeepsakesGadgets.rawValue).tag(Group.stylizedKeepsakesGadgets)
                        Text(Group.stylizedVehiclesCurios.rawValue).tag(Group.stylizedVehiclesCurios)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 148)
                .help("Filter bounce guides and icons by category")
                .disabled(filtering)
                KaraokeSearchBar(title: "Search All Icons", text: $search, count: matches?.count)
                    .layoutPriority(1)
            }
            .padding(.horizontal, Space.lg)
            .padding(.top, Space.md)
            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    if let matches {
                        if matches.isEmpty {
                            Label("No matching icons", systemImage: "magnifyingglass").foregroundStyle(.secondary)
                        } else {
                            LazyVGrid(columns: columns, alignment: .leading, spacing: Space.sm) {
                                ForEach(matches) { hit in
                                    tile(hit.item.value, isMine: hit.item.groupTitle == Group.mine.rawValue)
                                }
                            }
                        }
                    } else if filtering {
                        ProgressView().controlSize(.small)
                    } else {
                        sections
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.bottom, Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: LayoutMetric.karaokeCardsHeight)
        }
        .frame(width: LayoutMetric.sheetCompact)
        .onAppear { shelf.read() }
        .task(id: shelf.saved) {
            let updated = await Self.makeIndex(saved: shelf.saved)
            if !Task.isCancelled { index = updated }
        }
    }

    private var columns: [GridItem] { [GridItem(.adaptive(minimum: Self.side, maximum: Self.side), spacing: Space.sm)] }

    /// Pure section breakdown shared by both the icon popover and the Customize Guide Icon gallery tab.
    static func iconSections(for selectedGroup: Group, saved: [CompositeVectorIcon]) -> [(title: String, icons: [CompositeVectorIcon], isMine: Bool)] {
        var result: [(title: String, icons: [CompositeVectorIcon], isMine: Bool)] = []
        func add(_ title: String, _ icons: [CompositeVectorIcon], isMine: Bool = false) {
            result.append((title, icons, isMine))
        }
        if selectedGroup == .all || selectedGroup == .mine { add("My Icons", saved, isMine: true) }
        if selectedGroup == .all || selectedGroup == .icons { add("Icons", CompositeVectorIcon.builtIn) }
        if selectedGroup == .all || selectedGroup == .anime {
            for theme in KaraokeGuideTheme.allCases { add(theme.title, theme.icons) }
        }
        if selectedGroup == .all || selectedGroup == .food {
            add(KaraokeFoodAnimalGuideTheme.food.title, KaraokeFoodAnimalGuideTheme.food.icons)
            add(KaraokeGuidePackBatch2Theme.foodTreats.title, KaraokeGuidePackBatch2Theme.foodTreats.icons)
            add(KaraokeGuidePackBatch2Theme.stylizedSnacks.title, KaraokeGuidePackBatch2Theme.stylizedSnacks.icons)
        }
        if selectedGroup == .all || selectedGroup == .animals {
            add(KaraokeFoodAnimalGuideTheme.animals.title, KaraokeFoodAnimalGuideTheme.animals.icons)
            add(KaraokeGuidePackBatch2Theme.aquaticWildlife.title, KaraokeGuidePackBatch2Theme.aquaticWildlife.icons)
        }
        if selectedGroup == .all || selectedGroup == .music {
            add(KaraokeThematicGuideTheme.music.title, KaraokeThematicGuideTheme.music.icons)
            add("Music & Stage", Array(KaraokeGuidePackBatch2Theme.musicTabletop.icons.prefix(9)))
        }
        if selectedGroup == .all || selectedGroup == .matsuri { add(KaraokeThematicGuideTheme.matsuri.title, KaraokeThematicGuideTheme.matsuri.icons) }
        if selectedGroup == .all || selectedGroup == .spaceWeather { add(KaraokeThematicGuideTheme.spaceWeather.title, KaraokeThematicGuideTheme.spaceWeather.icons) }
        if selectedGroup == .all || selectedGroup == .gaming {
            add(KaraokeThematicGuideTheme.gaming.title, KaraokeThematicGuideTheme.gaming.icons)
            add("Tabletop Games", Array(KaraokeGuidePackBatch2Theme.musicTabletop.icons.dropFirst(9)))
        }
        if selectedGroup == .all || selectedGroup == .warriors { add(KaraokeGuidePackBatch1Theme.warriors.title, KaraokeGuidePackBatch1Theme.warriors.icons) }
        if selectedGroup == .all || selectedGroup == .mecha { add(KaraokeGuidePackBatch1Theme.mecha.title, KaraokeGuidePackBatch1Theme.mecha.icons) }
        if selectedGroup == .all || selectedGroup == .magical { add(KaraokeGuidePackBatch1Theme.magicalGirl.title, KaraokeGuidePackBatch1Theme.magicalGirl.icons) }
        if selectedGroup == .all || selectedGroup == .yokaiGothic { add(KaraokeGuidePackBatch1Theme.yokaiGothic.title, KaraokeGuidePackBatch1Theme.yokaiGothic.icons) }
        if selectedGroup == .all || selectedGroup == .schoolSummer { add(KaraokeGuidePackBatch1Theme.schoolSummer.title, KaraokeGuidePackBatch1Theme.schoolSummer.icons) }
        if selectedGroup == .all || selectedGroup == .sportsTravel { add(KaraokeGuidePackBatch1Theme.sportsTravel.title, KaraokeGuidePackBatch1Theme.sportsTravel.icons) }
        if selectedGroup == .all || selectedGroup == .stylizedGearMasks {
            add(KaraokeGuidePackBatch2Theme.stylizedBlades.title, KaraokeGuidePackBatch2Theme.stylizedBlades.icons)
            add(KaraokeGuidePackBatch2Theme.stylizedMasks.title, KaraokeGuidePackBatch2Theme.stylizedMasks.icons)
        }
        if selectedGroup == .all || selectedGroup == .stylizedKeepsakesGadgets {
            add(KaraokeGuidePackBatch2Theme.stylizedKeepsakes.title, KaraokeGuidePackBatch2Theme.stylizedKeepsakes.icons)
            add(KaraokeGuidePackBatch2Theme.stylizedGadgets.title, KaraokeGuidePackBatch2Theme.stylizedGadgets.icons)
        }
        if selectedGroup == .all || selectedGroup == .stylizedVehiclesCurios {
            add(KaraokeGuidePackBatch2Theme.stylizedMagicCards.title, KaraokeGuidePackBatch2Theme.stylizedMagicCards.icons)
            add(KaraokeGuidePackBatch2Theme.stylizedVehicles.title, KaraokeGuidePackBatch2Theme.stylizedVehicles.icons)
            add(KaraokeGuidePackBatch2Theme.stylizedOddities.title, KaraokeGuidePackBatch2Theme.stylizedOddities.icons)
        }
        if selectedGroup == .all || selectedGroup == .frames { add("Frames & Bursts", CompositeVectorIcon.settings) }
        return result
    }

    @ViewBuilder
    private var sections: some View {
        ForEach(Self.iconSections(for: selectedGroup, saved: shelf.saved), id: \.title) { group in
            section(group.title, group.icons, isMine: group.isMine)
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ icons: [CompositeVectorIcon], isMine: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            if icons.isEmpty {
                KaraokeSlotNote("Import a PNG, WebP, JPEG or SVG file, and it stays here.")
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: Space.sm) {
                    ForEach(icons, id: \.name) { icon in tile(icon, isMine: isMine) }
                }
            }
        }
    }

    private static let side = Space.section + Space.md

    @ViewBuilder
    private func tile(_ icon: CompositeVectorIcon, isMine: Bool) -> some View {
        let isChosen = icon.layers == current?.layers
        let button = Button { choose(icon) } label: {
            KaraokeIconPicture(icon: icon)
                .frame(width: Self.side, height: Self.side)
                .overlay { if isChosen { RoundedRectangle(cornerRadius: Radius.xs, style: .continuous).strokeBorder(Palette.accent, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(icon.name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .help("\(icon.name) (\(icon.weight.title.lowercased()), \(icon.layers.count) layers)")
        if isMine {
            button.contextMenu {
                Button("Delete", systemImage: "trash", role: .destructive) { shelf.delete(named: icon.name, undoManager: undoManager) }
            }
        } else {
            button
        }
    }
}
