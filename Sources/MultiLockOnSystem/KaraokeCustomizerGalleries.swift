import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20n-QA3 Visual Grid Galleries for Karaoke Customize Tabs

/// Renders the responsive visual grid gallery (`LazyVGrid`) for each horizontal Customize category tab.
/// Preserves off-main-thread search index loading from `20n`, live preview updates, and atomic `⌘Z` undo.
struct KaraokeCustomizerGallery: View {
    private typealias Browser = KaraokeEffectBrowser

    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager

    let tab: KaraokeEffectBrowser.Tab
    @Binding var choice: KaraokeAnimationChoice
    let browser: KaraokeEffectBrowser
    let steps: KaraokeChoiceSteps

    // Per-tab filter/search state (UI-only, never stored in Models.swift).
    @State private var iconGroup: KaraokeIconChooser.Group = .all
    @State private var iconIndex: KaraokeSearchIndex<KaraokeSearchCatalog.Icon>?

    @State private var trailCategory: KaraokeGuideTrackChooser.CategoryFilter = .all
    @State private var trailIndex: KaraokeSearchIndex<KaraokeSearchEntry<KaraokeGuideTrackKind>>?

    @State private var sungGenre: KaraokeSungFXChooser.GenreFilter = .all
    @State private var sungIndex: KaraokeSearchIndex<KaraokeSearchEntry<KaraokeSungFXKind>>?

    private var transitionSideIsExit: Bool { browser.transitionSideIsExit }
    @State private var transitionGenre: KaraokeTransitionChooser.GenreFilter = .all
    @State private var transitionIndex: KaraokeSearchIndex<KaraokeSearchEntry<KaraokeWholeLineTransition>>?

    private enum PackFilter: String, CaseIterable, Identifiable {
        case all = "All", signature = "Signature", elemental = "Elemental", foodAnimal = "Food & Animal", thematic = "Themed Packs"
        var id: String { rawValue }
    }
    @State private var packFilter: PackFilter = .all

    private enum LineEndMode: String, CaseIterable, Identifiable {
        case entrance = "Entrance", exit = "Exit", wholeLine = "Whole Line"
        var id: String { rawValue }
    }
    @State private var lineEndMode: LineEndMode = .entrance

    private static let columns = [
        GridItem(.adaptive(minimum: LayoutMetric.karaokeOptionPicture.width + 2 * Space.xs), spacing: Space.sm)
    ]
    private static let iconColumns = [
        GridItem(.adaptive(minimum: Space.section + Space.xl + Space.sm), spacing: Space.sm)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            tabToolbar
            VStack(alignment: .leading, spacing: Space.md) { galleryBody }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var tabToolbar: some View {
        if Browser.hasActiveSelection(on: tab, in: choice) {
            HStack(spacing: Space.sm) {
                Text("Active selection on \(tab.rawValue)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Fine-Tune in Current Settings", systemImage: "slider.horizontal.3") {
                    browser.selectedTab = .currentSettings
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help("Open Current Settings to dial in sliders, colors, and options for active effects")
            }
        }
    }

    @ViewBuilder
    private var galleryBody: some View {
        switch tab {
        case .currentSettings, .customStudio: EmptyView()
        case .fillAndGradient: fillAndGradientGallery
        case .beatAndOutline: beatAndOutlineGallery
        case .guideIcon: guideIconGallery
        case .guideMovement: guideMovementGallery
        case .guideTrail: guideTrailGallery
        case .bounceImpact: bounceImpactGallery
        case .sungFX: sungFXGallery
        case .signatureAndPacks: signatureAndPacksGallery
        case .entranceAndExit: entranceAndExitGallery
        case .transitions: transitionsGallery
        case .handoffs: handoffsGallery
        case .particles: particlesGallery
        case .backdrop: backdropGallery
        case .lineScene: lineSceneGallery
        case .soundAndVariation: soundAndVariationGallery
        }
    }

    // MARK: 1. Fill & Gradients

    @ViewBuilder
    private var fillAndGradientGallery: some View {
        ForEach(KaraokeFillCategory.allCases, id: \.self) { category in
            sectionHeader(category.title)
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                ForEach(category.modes, id: \.self) { mode in
                    KaraokeGalleryTile(
                        title: mode.title,
                        isOn: choice.fillMode == mode,
                        help: mode.help,
                        look: steps.look(mode.title) { $0.selectFill(mode) },
                        resetTo: KaraokeAnimationChoice.defaultFill.title,
                        clear: mode == KaraokeAnimationChoice.defaultFill ? nil : { steps.change { $0.selectFill(KaraokeAnimationChoice.defaultFill) } }
                    ) {
                        steps.change { $0.selectFill(mode) }
                    }
                }
            }
        }

        sectionHeader("Multi-Color Gradients")
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "No Gradient",
                isOn: choice.animation.gradient == nil,
                help: "Sung syllables have one color",
                look: steps.look("No Gradient") { $0.animation.gradient = nil }
            ) {
                steps.change { $0.animation.gradient = nil }
            }
            ForEach(KaraokeGradientPalette.builtIn) { palette in
                let isChosen = choice.animation.gradient?.stops == palette.stops
                KaraokeGalleryTile(
                    title: palette.name,
                    isOn: isChosen,
                    help: "\(palette.name) multi-color gradient",
                    look: steps.look(palette.name) { $0.animation.gradient = KaraokeGradientConfig(palette, isMotionSynced: true) },
                    clear: { steps.change { $0.animation.gradient = nil } }
                ) {
                    steps.change { c in
                        if c.animation.gradient == nil {
                            c.animation.gradient = KaraokeGradientConfig(palette, isMotionSynced: true)
                        } else {
                            c.animation.gradient?.stops = palette.stops
                        }
                    }
                }
            }
        }
    }

    // MARK: 2. Outline & Beat

    @ViewBuilder
    private var beatAndOutlineGallery: some View {
        sectionHeader("Glow & Hollow Outline")
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "None",
                isOn: choice.animation.glowOutline == nil,
                help: "No glow outline effect",
                look: steps.look("None") { $0.animation.glowOutline = nil }
            ) { steps.change { $0.animation.glowOutline = nil } }
            ForEach(GlowOutlineVariant.allCases, id: \.self) { kind in
                KaraokeGalleryTile(
                    title: kind.title,
                    isOn: choice.animation.glowOutline?.kind == kind,
                    help: kind.help,
                    look: steps.look(kind.title) { $0.animation.glowOutline = KaraokeVariant(kind, KaraokeEffectAmount()) },
                    clear: { steps.change { $0.animation.glowOutline = nil } }
                ) {
                    steps.change { c in
                        c.animation.glowOutline = KaraokeVariant(kind, c.animation.glowOutline?.amount ?? KaraokeEffectAmount())
                    }
                }
            }
        }

        sectionHeader("Pop & Return")
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "None",
                isOn: choice.animation.popReturn == nil,
                help: "No Pop & Return effect",
                look: steps.look("None") { $0.animation.popReturn = nil }
            ) { steps.change { $0.animation.popReturn = nil } }
            ForEach(PopReturnVariant.allCases, id: \.self) { kind in
                KaraokeGalleryTile(
                    title: kind.title,
                    isOn: choice.animation.popReturn?.kind == kind,
                    help: kind.help,
                    look: steps.look(kind.title) { $0.animation.popReturn = KaraokeVariant(kind, KaraokeEffectAmount()) },
                    clear: { steps.change { $0.animation.popReturn = nil } }
                ) {
                    steps.change { c in
                        c.animation.popReturn = KaraokeVariant(kind, c.animation.popReturn?.amount ?? KaraokeEffectAmount())
                    }
                }
            }
        }

        sectionHeader("Pop-Off · What Leaves")
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "None",
                isOn: choice.animation.popOff == nil,
                help: "Letters stay in place after singing",
                look: steps.look("None") { $0.animation.popOff = nil }
            ) { steps.change { $0.animation.popOff = nil } }
            ForEach(PopOffStructure.allCases, id: \.self) { structure in
                KaraokeGalleryTile(
                    title: structure.title,
                    isOn: choice.animation.popOff?.structure == structure,
                    help: structure.help,
                    look: steps.look(structure.title) {
                        var pop = choice.animation.popOff ?? PopOffFallConfig(structure: structure)
                        pop.structure = structure
                        $0.animation.popOff = pop
                    },
                    clear: { steps.change { $0.animation.popOff = nil } }
                ) {
                    steps.change { c in
                        if c.animation.popOff == nil {
                            c.animation.popOff = PopOffFallConfig(structure: structure)
                        } else {
                            c.animation.popOff?.structure = structure
                        }
                    }
                }
            }
        }

        sectionHeader("Pop-Off · How It Moves")
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            ForEach(PopOffPhysics.allCases, id: \.self) { physics in
                KaraokeGalleryTile(
                    title: physics.title,
                    isOn: choice.animation.popOff?.physics == physics,
                    help: physics.help,
                    look: steps.look(physics.title) {
                        var pop = choice.animation.popOff ?? PopOffFallConfig(structure: .detachOnly)
                        pop.physics = physics
                        $0.animation.popOff = pop
                    },
                    resetTo: PopOffFallConfig().physics.title,
                    clear: physics == PopOffFallConfig().physics ? nil : { steps.change { $0.animation.popOff?.physics = PopOffFallConfig().physics } }
                ) {
                    steps.change { c in
                        if c.animation.popOff == nil {
                            c.animation.popOff = PopOffFallConfig(structure: .detachOnly, physics: physics)
                        } else {
                            c.animation.popOff?.physics = physics
                        }
                    }
                }
            }
        }

        ForEach(KaraokeBeatCategory.allCases, id: \.self) { category in
            if !category.beats.isEmpty {
                sectionHeader(category.title)
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                    ForEach(category.beats, id: \.self) { effect in
                        KaraokeGalleryTile(
                            title: effect.title,
                            isOn: choice.animation.beats[effect] != nil,
                            help: effect.help,
                            look: steps.look(effect.title) { $0.animation.beats[effect] = KaraokeEffectAmount() },
                            clear: { steps.change { $0.animation.beats[effect] = nil } }
                        ) {
                            steps.change { $0.animation.beats[effect] = KaraokeEffectAmount() }
                        }
                    }
                }
            }
        }
    }

    // MARK: 3. Guide Icon

    @ViewBuilder
    private var guideIconGallery: some View {
        let shelf = model.subReviewTools.animations.icons
        let filtering = !KaraokeSearchEngine.tokens(browser.iconSearch).isEmpty
        let matches = filtering ? iconIndex.map { KaraokeSearchEngine.search(query: browser.iconSearch, in: $0) } : nil
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker("Group", options: KaraokeIconChooser.Group.allCases, selection: $iconGroup, help: "Filter guide icons by category") { $0.rawValue }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(filtering)
                KaraokeSearchBar(title: "Search Guide Icons", text: Bindable(browser).iconSearch, count: matches?.count)
                    .layoutPriority(1)
                Button("Import…", systemImage: "square.and.arrow.down") {
                    if let url = KaraokeIconShelf.pickFile() {
                        Task {
                            try? await shelf.open(url, for: "the ball", undoManager: undoManager) { icon, _ in
                                steps.change { c in
                                    c.animation.setGuideEnabled(true)
                                    c.animation.setGuideIcon(icon)
                                }
                            }
                        }
                    }
                }
                .controlSize(.small)
                .fixedSize()
                .help("Import a PNG, WebP, JPEG or SVG picture as a bounce guide icon")
            }

            if let matches {
                if matches.isEmpty {
                    Label("No matching guide icons", systemImage: "magnifyingglass").foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: Self.iconColumns, alignment: .leading, spacing: Space.sm) {
                        ForEach(matches) { hit in
                            iconTile(hit.item.value)
                        }
                    }
                }
            } else if filtering {
                ProgressView().controlSize(.small)
            } else {
                sectionHeader("Default")
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                    KaraokeGalleryTile(
                        title: "None",
                        isOn: !choice.animation.hasGuide,
                        help: "No bouncing guide; keeps your Syllable Fill intact",
                        look: steps.look("None") { $0.animation.setGuideEnabled(false) }
                    ) {
                        steps.change { $0.animation.setGuideEnabled(false) }
                    }
                    KaraokeGalleryTile(
                        title: "Classic Ball",
                        isOn: choice.animation.hasGuide && choice.animation.guideIcon == nil,
                        help: "Use the classic luminous bouncing ball",
                        look: steps.look("Classic Ball") {
                            $0.animation.setGuideEnabled(true)
                            $0.animation.setGuideIcon(nil)
                        },
                        clear: { steps.change { $0.animation.setGuideEnabled(false) } }
                    ) {
                        steps.change { c in
                            c.animation.setGuideEnabled(true)
                            c.animation.setGuideIcon(nil)
                        }
                    }
                }
                ForEach(KaraokeIconChooser.iconSections(for: iconGroup, saved: shelf.saved), id: \.title) { group in
                    if !group.icons.isEmpty {
                        sectionHeader(group.title)
                        LazyVGrid(columns: Self.iconColumns, alignment: .leading, spacing: Space.sm) {
                            ForEach(group.icons, id: \.name) { icon in
                                iconTile(icon)
                            }
                        }
                    }
                }
            }
        }
        .onAppear { shelf.read() }
        .task(id: shelf.saved) {
            let loaded = await KaraokeIconChooser.makeIndex(saved: shelf.saved)
            if !Task.isCancelled { iconIndex = loaded }
        }
    }

    private func iconTile(_ icon: CompositeVectorIcon) -> some View {
        let isOn = choice.animation.hasGuide && choice.animation.guideIcon?.layers == icon.layers
        return KaraokeChoiceButton(
            title: icon.name, isOn: isOn, help: "\(icon.name) (\(icon.weight.title.lowercased()), \(icon.layers.count) layers)",
            clear: { steps.change { $0.animation.setGuideEnabled(false) } }
        ) {
            steps.change { c in
                c.animation.setGuideEnabled(true)
                c.animation.setGuideIcon(icon)
            }
        } label: {
            VStack(spacing: Space.xs) {
                KaraokeIconPicture(icon: icon)
                    .frame(width: Space.section + Space.md, height: Space.section + Space.md)
                Text(icon.name.isEmpty ? "Custom" : icon.name)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isOn ? Palette.accentText : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity)
            }
            .modifier(KaraokeTileCard(isOn: isOn))
        }
        .buttonStyle(.plain)
    }

    // MARK: 4. Guide Movement

    @ViewBuilder
    private var guideMovementGallery: some View {
        ForEach(KaraokeGuideMovement.Category.allCases, id: \.self) { category in
            sectionHeader(category.rawValue)
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                ForEach(category.movements, id: \.self) { movement in
                    let isOn = choice.animation.hasGuide && (choice.animation.guideMotion?.movement ?? .classicHop) == movement
                    KaraokeGalleryTile(
                        title: movement.title,
                        isOn: isOn,
                        help: movement.help,
                        look: steps.look(movement.title) {
                            $0.animation.setGuideEnabled(true)
                            $0.animation.setGuide(\.movement, movement)
                        },
                        resetTo: KaraokeGuideMovement.classicHop.title,
                        clear: movement == .classicHop ? nil : { steps.change { $0.animation.setGuide(\.movement, .classicHop) } }
                    ) {
                        steps.change { c in
                            c.animation.setGuideEnabled(true)
                            c.animation.setGuide(\.movement, movement)
                        }
                    }
                }
            }
        }

        sectionHeader("Landing & Flight")
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            ForEach(KaraokeGuideMotionRow.parts, id: \.title) { part in
                let isOn = choice.animation.hasGuide && (choice.animation.guideMotion?[keyPath: part.path] ?? false)
                KaraokeGalleryTile(
                    title: part.title,
                    isOn: isOn,
                    help: part.help,
                    look: steps.look(part.title) {
                        $0.animation.setGuideEnabled(true)
                        $0.animation.setGuide(part.path, true)
                    },
                    clear: { steps.change { $0.animation.setGuide(part.path, false) } }
                ) {
                    steps.change { c in
                        c.animation.setGuideEnabled(true)
                        c.animation.setGuide(part.path, true)
                    }
                }
            }
            let hasFlutter = choice.animation.hasGuide && choice.animation.guideMotion?.flutterDrop != nil
            KaraokeGalleryTile(
                title: KaraokeFlutterDropEditor.title,
                isOn: hasFlutter,
                help: KaraokeFlutterDropEditor.help,
                look: KaraokeFlutterDropEditor.look(KaraokeFlutterDrop(), steps),
                clear: { steps.change { $0.animation.setFlutterDrop(nil) } }
            ) {
                steps.change { c in
                    c.animation.setGuideEnabled(true)
                    if c.animation.guideMotion?.flutterDrop == nil { c.animation.setFlutterDrop(KaraokeFlutterDrop()) }
                }
            }
        }
    }

    // MARK: 5. Guide Trail

    @ViewBuilder
    private var guideTrailGallery: some View {
        let current = choice.animation.hasGuide ? (choice.animation.guideMotion?.trackKind ?? .none) : .none
        let filtering = !KaraokeSearchEngine.tokens(browser.trailSearch).isEmpty
        let matches = filtering ? trailIndex.map { KaraokeGuideTrackChooser.filtered(query: browser.trailSearch, category: trailCategory, in: $0) } : nil

        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker("Category", options: KaraokeGuideTrackChooser.CategoryFilter.allCases, selection: $trailCategory, help: "Filter guide tracks and trails by category") { $0.title }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(filtering)
                KaraokeSearchBar(title: "Search Guide Trails", text: Bindable(browser).trailSearch, count: matches?.count)
                    .layoutPriority(1)
            }
            if let matches {
                if matches.isEmpty {
                    Label("No matching guide trails", systemImage: "magnifyingglass").foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                        ForEach(matches, id: \.self) { kind in trailTile(kind, current: current) }
                    }
                }
            } else if filtering {
                ProgressView().controlSize(.small)
            } else {
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                    KaraokeGalleryTile(
                        title: "None",
                        isOn: !current.isActive,
                        help: "No guide trail",
                        look: steps.look("None") { $0.animation.setGuideEnabled(true) }
                    ) {
                        steps.change { $0.animation.setGuideTrack(.none) }
                    }
                }
                let categories: [KaraokeGuideTrackCategory] = switch trailCategory {
                case .all: KaraokeGuideTrackCategory.allCases
                case .category(let cat): [cat]
                }
                ForEach(categories, id: \.self) { category in
                    sectionHeader(category.title)
                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                        ForEach(category.tracks, id: \.self) { kind in trailTile(kind, current: current) }
                    }
                }
            }
        }
        .task { trailIndex = await KaraokeGuideTrackChooser.loadIndex() }
    }

    private func trailTile(_ kind: KaraokeGuideTrackKind, current: KaraokeGuideTrackKind) -> some View {
        KaraokeGalleryTile(
            title: kind.title,
            isOn: current == kind,
            help: kind.help,
            look: KaraokeGuideTrackRow.look(kind, colors: choice.palette),
            clear: { steps.change { $0.animation.setGuideTrack(.none) } }
        ) {
            steps.change { c in
                c.animation.setGuideEnabled(true)
                c.animation.setGuideTrack(kind)
            }
        }
    }

    // MARK: 6. Bounce Impact

    @ViewBuilder
    private var bounceImpactGallery: some View {
        let current = choice.animation.hasGuide ? (choice.animation.guideMotion?.impact.kind ?? .none) : .none
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "None",
                isOn: current == .none,
                help: "No bounce landing impact",
                look: steps.look("None") { $0.animation.setGuideEnabled(true) }
            ) {
                steps.change { $0.animation.setBounceImpact(.none) }
            }
            ForEach(KaraokeBounceImpactKind.activeCases, id: \.self) { kind in
                KaraokeGalleryTile(
                    title: kind.title,
                    subtitle: kind.family?.title,
                    isOn: current == kind,
                    help: kind.help,
                    look: KaraokeBounceImpactEditor.look(kind, steps),
                    clear: { steps.change { $0.animation.setBounceImpact(.none) } }
                ) {
                    steps.change { c in
                        c.animation.setGuideEnabled(true)
                        c.animation.setBounceImpact(kind)
                    }
                }
            }
        }
    }

    // MARK: 7. Sung FX

    @ViewBuilder
    private var sungFXGallery: some View {
        let filtering = !KaraokeSearchEngine.tokens(browser.sungSearch).isEmpty
        let matches = filtering ? sungIndex.map { KaraokeSungFXChooser.filtered(query: browser.sungSearch, genre: sungGenre, in: $0) } : nil

        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker("Genre", options: KaraokeSungFXChooser.GenreFilter.allCases, selection: $sungGenre, help: "Filter sung effects by genre") { $0.title }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(filtering)
                KaraokeSearchBar(title: "Search Sung FX", text: Bindable(browser).sungSearch, count: matches?.count)
                    .layoutPriority(1)
                KaraokePackButton(slot: .sungFX, steps: steps)
                if !choice.animation.sungFX.isEmpty || !choice.animation.packSungFX.isEmpty {
                    Button("Clear All", systemImage: "xmark.circle") {
                        steps.change { $0.animation.clearSungFX() }
                    }
                    .controlSize(.small)
                    .fixedSize()
                    .help("Turn all sung effects off (undo with ⌘Z)")
                }
            }
            if let matches {
                if matches.isEmpty {
                    Label("No matching sung effects", systemImage: "magnifyingglass").foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                        ForEach(matches, id: \.self) { kind in sungTile(kind) }
                    }
                }
            } else if filtering {
                ProgressView().controlSize(.small)
            } else {
                ForEach(sungGenre.families, id: \.self) { family in
                    sectionHeader(family.title)
                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                        ForEach(family.kinds, id: \.self) { kind in sungTile(kind) }
                    }
                }
            }
        }
        .task { sungIndex = await KaraokeSungFXChooser.loadIndex() }
    }

    private func sungTile(_ kind: KaraokeSungFXKind) -> some View {
        KaraokeGalleryTile(
            title: kind.title,
            subtitle: kind.isLineWide ? "Whole Line" : nil,
            isOn: choice.animation[sung: kind] != nil,
            help: kind.help,
            look: KaraokeSungFXRow.look(kind, colors: choice.palette),
            clear: { steps.change { $0.animation[sung: kind] = nil } }
        ) {
            steps.change { $0.animation[sung: kind] = KaraokeSungFX(kind) }
        }
    }

    // MARK: 8. Signature & Packs

    @ViewBuilder
    private var signatureAndPacksGallery: some View {
        WrappingRow(spacing: Space.xs) {
            ForEach(PackFilter.allCases) { filter in
                KaraokePill(title: filter.rawValue, isOn: packFilter == filter, help: "Show \(filter.rawValue)") {
                    packFilter = filter
                }
            }
        }

        if packFilter == .all || packFilter == .signature {
            ForEach(KaraokeSignatureCategory.allCases, id: \.self) { category in
                sectionHeader(category.title)
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                    ForEach(category.kinds, id: \.self) { kind in
                        KaraokeGalleryTile(
                            title: kind.title,
                            isOn: choice.animation[signature: kind] != nil,
                            help: kind.help,
                            look: steps.look(kind.title) { $0.animation[signature: kind] = KaraokeSignatureFX(kind) },
                            clear: { steps.change { $0.animation[signature: kind] = nil } }
                        ) {
                            steps.change { $0.animation[signature: kind] = KaraokeSignatureFX(kind) }
                        }
                    }
                }
            }
        }

        if packFilter == .all || packFilter == .elemental {
            ForEach(KaraokeElementFamily.all.filter { $0 != .none }, id: \.self) { family in
                sectionHeader("Elemental · \(family.title)")
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                    ForEach(family.styles, id: \.self) { style in
                        let isOn = choice.animation[signature: .elementalForce]?.element == style
                        KaraokeGalleryTile(
                            title: style.title,
                            isOn: isOn,
                            help: style.help,
                            look: steps.look(style.title) { c in
                                var fx = KaraokeSignatureFX(.elementalForce)
                                fx.setElement(style)
                                c.animation[signature: .elementalForce] = fx
                            },
                            resetTo: KaraokeAnimationChoice.defaultElement.title,
                            clear: style == KaraokeAnimationChoice.defaultElement ? nil : { steps.change { $0.resetElement() } }
                        ) {
                            steps.change { c in
                                var fx = c.animation[signature: .elementalForce] ?? KaraokeSignatureFX(.elementalForce)
                                fx.setElement(style)
                                c.animation[signature: .elementalForce] = fx
                            }
                        }
                    }
                }
            }
        }

        if packFilter == .all || packFilter == .foodAnimal {
            ForEach(KaraokeFoodAnimalFXCategory.allCases, id: \.self) { category in
                sectionHeader(category.title)
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                    ForEach(category.kinds, id: \.self) { kind in
                        KaraokeGalleryTile(
                            title: kind.title,
                            isOn: choice.animation[foodAnimal: kind] != nil,
                            help: kind.help,
                            look: steps.look(kind.title) { $0.animation[foodAnimal: kind] = KaraokeFoodAnimalFX(kind) },
                            clear: { steps.change { $0.animation[foodAnimal: kind] = nil } }
                        ) {
                            steps.change { $0.animation[foodAnimal: kind] = KaraokeFoodAnimalFX(kind) }
                        }
                    }
                }
            }
        }

        if packFilter == .all || packFilter == .thematic {
            ForEach(KaraokeThematicFXCategory.allCases, id: \.self) { category in
                sectionHeader(category.title)
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                    ForEach(category.kinds, id: \.self) { kind in
                        KaraokeGalleryTile(
                            title: kind.title,
                            isOn: choice.animation[thematic: kind] != nil,
                            help: kind.help,
                            look: steps.look(kind.title) { $0.animation[thematic: kind] = KaraokeThematicFX(kind) },
                            clear: { steps.change { $0.animation[thematic: kind] = nil } }
                        ) {
                            steps.change { $0.animation[thematic: kind] = KaraokeThematicFX(kind) }
                        }
                    }
                }
            }
        }
    }

    // MARK: 9. Entrance & Exit

    @ViewBuilder
    private var entranceAndExitGallery: some View {
        HStack(spacing: Space.sm) {
            Picker("Side", selection: $lineEndMode) {
                ForEach(LineEndMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .controlSize(.small)
            Spacer(minLength: 0)
        }

        if lineEndMode == .wholeLine {
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                KaraokeGalleryTile(
                    title: "Off",
                    isOn: choice.animation.choreography == nil || KaraokeAnimationEffects.Slot.choreography.used(in: choice.animation).isEmpty,
                    help: "Lines appear and disappear without whole-line choreography",
                    look: steps.look("Off", .entrance) { $0.animation.choreography = nil }
                ) { steps.change { $0.clearChoreography() } }
                ForEach(KaraokeLineEffect.allCases, id: \.self) { effect in
                    let isOn = choice.animation.choreography?.entrance?.effect == effect
                    KaraokeGalleryTile(
                        title: effect.title,
                        isOn: isOn,
                        help: effect.help(isExit: false),
                        look: steps.look(effect.title, .entrance) {
                            $0.animation.choreography = KaraokeLineChoreography(entrance: .usual(effect, isExit: false))
                        },
                        clear: { steps.change { $0.clearChoreography() } }
                    ) {
                        steps.change { c in
                            var ch = c.animation.choreography ?? KaraokeLineChoreography()
                            ch.entrance = .usual(effect, isExit: false)
                            c.animation.choreography = ch
                        }
                    }
                }
            }
        } else {
            let isExit = lineEndMode == .exit
            ForEach(KaraokeLineEffectCategory.allCases, id: \.self) { category in
                sectionHeader(category.title)
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                    ForEach(category.effects, id: \.self) { effect in
                        let isOn = isExit ? (choice.animation.exits[effect] != nil) : (choice.animation.entrances[effect] != nil)
                        KaraokeGalleryTile(
                            title: effect.title,
                            isOn: isOn,
                            help: effect.help(isExit: isExit),
                            look: steps.look(effect.title, isExit ? .exit : .entrance) {
                                if isExit { $0.animation.exits[effect] = KaraokeEffectAmount() }
                                else { $0.animation.entrances[effect] = KaraokeEffectAmount() }
                            },
                            clear: { steps.change { if isExit { $0.animation.exits[effect] = nil } else { $0.animation.entrances[effect] = nil } } }
                        ) {
                            steps.change {
                                if isExit { $0.animation.exits[effect] = KaraokeEffectAmount() }
                                else { $0.animation.entrances[effect] = KaraokeEffectAmount() }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: 10. Transitions

    @ViewBuilder
    private var transitionsGallery: some View {
        let current = transitionSideIsExit ? choice.animation.lineTransition?.exitTransition : choice.animation.lineTransition?.entryTransition
        let pack = transitionSideIsExit ? choice.animation.lineTransition?.packExitTransition : choice.animation.lineTransition?.packEntryTransition
        let filtering = !KaraokeSearchEngine.tokens(browser.transitionSearch).isEmpty
        let matches = filtering ? transitionIndex.map { KaraokeTransitionChooser.filtered(query: browser.transitionSearch, genre: transitionGenre, in: $0) } : nil

        VStack(alignment: .leading, spacing: Space.sm) {
            WrappingRow(spacing: Space.sm) {
                Picker("End", selection: Bindable(browser).transitionSideIsExit) {
                    Text("Enters With").tag(false)
                    Text("Leaves With").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
                AdaptiveOptionPicker("Genre", options: KaraokeTransitionChooser.GenreFilter.allCases, selection: $transitionGenre, help: "Filter transitions by genre") { $0.title }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(filtering)
                KaraokeSearchBar(title: "Search Transitions", text: Bindable(browser).transitionSearch, count: matches?.count)
                KaraokePackButton(slot: .transition, steps: steps)
            }
            if let pack { KaraokeTransitionEditor(steps: steps).packRow(pack, exit: transitionSideIsExit) }
            if let matches {
                if matches.isEmpty {
                    Label("No matching transitions", systemImage: "magnifyingglass").foregroundStyle(.secondary)
                } else {
                    LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                        ForEach(matches, id: \.self) { kind in transitionTile(kind, current: current) }
                    }
                }
            } else if filtering {
                ProgressView().controlSize(.small)
            } else {
                LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                    KaraokeGalleryTile(
                        title: "None",
                        isOn: current == nil && pack == nil,
                        help: transitionSideIsExit ? "No exit transition" : "No entry transition",
                        look: steps.look("None", transitionSideIsExit ? .exit : .entrance) { _ in }
                    ) {
                        selectTransition(nil)
                    }
                }
                KaraokeTileGrid(.option, shelves: transitionGenre.groups.map { ($0.rawValue, $0.kinds) }) { kind in
                    transitionFace(kind, isOn: current == kind)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .task { transitionIndex = await KaraokeTransitionChooser.loadIndex() }
    }

    private func transitionLook(_ kind: KaraokeWholeLineTransition) -> KaraokeOptionLook {
        steps.look(kind.title, transitionSideIsExit ? .exit : .entrance) {
            $0.animation.lineTransition = transitionSideIsExit ? KaraokeLineTransitionConfig(exit: kind) : KaraokeLineTransitionConfig(entry: kind)
        }
    }

    /// The same tile without SwiftUI, for the list of all transitions.
    private func transitionFace(_ kind: KaraokeWholeLineTransition, isOn: Bool) -> KaraokeTileFace {
        let look = transitionLook(kind), pictures = model.subReviewTools.animations.optionPictures, isExit = transitionSideIsExit
        return KaraokeTileFace(
            title: kind.title, isOn: isOn, help: { KaraokeChoiceHint.text(kind.help(isExit: isExit), isOn: isOn, clears: true) }, hasCheckmark: true, look: look,
            still: { try await pictures.picture(of: look) }, frames: { try await pictures.frames(of: look.sample) },
            press: { selectTransition(isOn ? nil : kind) }
        )
    }

    private func transitionTile(_ kind: KaraokeWholeLineTransition, current: KaraokeWholeLineTransition?) -> some View {
        KaraokeGalleryTile(
            title: kind.title,
            isOn: current == kind,
            help: kind.help(isExit: transitionSideIsExit),
            look: transitionLook(kind),
            clear: { selectTransition(nil) }
        ) {
            selectTransition(kind)
        }
    }

    private func selectTransition(_ kind: KaraokeWholeLineTransition?) {
        KaraokeTransitionEditor(steps: steps).select(kind, exit: transitionSideIsExit)
    }

    // MARK: 11. Handoffs & Pairs

    @ViewBuilder
    private var handoffsGallery: some View {
        let current = choice.animation.lineTransition?.handoffMode ?? .none
        sectionHeader("Paired Track Counter-FX")
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            let swapped = choice.animation.pairedTrackFX?.opposingColorInversion == true
            KaraokeGalleryTile(
                title: "Swap the Colors",
                isOn: swapped,
                help: "The second track swaps sung and unsung colors opposite the first",
                look: steps.look("Swap the Colors") { $0.animation.pairedTrackFX = KaraokePairedTrackFXConfig(opposingColorInversion: true, counterPanDeltaPx: 0) },
                clear: { pair { $0.opposingColorInversion = false } }
            ) { pair { $0.opposingColorInversion = true } }
            let counterPan = (choice.animation.pairedTrackFX?.counterPanDeltaPx ?? 0) > 0
            KaraokeGalleryTile(
                title: "Counter-Pan",
                isOn: counterPan,
                help: "Paired tracks drift gently in opposite horizontal directions",
                look: steps.look("Counter-Pan") { $0.animation.pairedTrackFX = KaraokePairedTrackFXConfig(opposingColorInversion: false, counterPanDeltaPx: 16) },
                clear: { pair { $0.counterPanDeltaPx = 0 } }
            ) { pair { $0.counterPanDeltaPx = 16 } }
        }

        sectionHeader("Two-Line Handoffs")
        HStack(spacing: Space.sm) {
            KaraokePackButton(slot: .handoff, steps: steps)
            if let pack = choice.animation.lineTransition?.packHandoff {
                Text(pack.title).lineLimit(1).help(pack.help)
            }
        }
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "None",
                isOn: choice.animation.lineTransition?.hasHandoff != true,
                help: "Lines enter and leave independently",
                look: steps.look("None", .handoff) { _ in }
            ) { selectHandoff(.none) }
        }
        ForEach(KaraokeLineHandoffMode.Group.allCases, id: \.self) { group in
            sectionHeader(group.rawValue)
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                ForEach(group.modes, id: \.self) { mode in
                    KaraokeGalleryTile(
                        title: mode.title,
                        isOn: current == mode,
                        help: mode.help,
                        look: steps.look(mode.title, .handoff) { $0.animation.lineTransition = KaraokeLineTransitionConfig(handoff: mode) },
                        clear: { selectHandoff(.none) }
                    ) { selectHandoff(mode) }
                }
            }
        }
    }

    private func pair(_ change: (inout KaraokePairedTrackFXConfig) -> Void) {
        steps.change { c in
            var config = c.animation.pairedTrackFX ?? KaraokePairedTrackFXConfig(opposingColorInversion: false, counterPanDeltaPx: 0)
            change(&config)
            c.animation.pairedTrackFX = config
        }
    }

    private func selectHandoff(_ mode: KaraokeLineHandoffMode) {
        steps.change { c in
            var config = c.animation.lineTransition ?? KaraokeLineTransitionConfig()
            config.packHandoff = nil
            config.handoffMode = mode
            c.animation.lineTransition = config
        }
    }

    // MARK: 12. Particles

    @ViewBuilder
    private var particlesGallery: some View {
        sectionHeader("Particle Shape")
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "Off",
                isOn: choice.animation.particles == nil,
                help: "No particles around sung syllables",
                look: steps.look("Off") { $0.animation.particles = nil }
            ) { steps.change { $0.animation.particles = nil } }
        }
        ForEach(KaraokeParticleShapeCategory.allCases, id: \.self) { category in
            sectionHeader(category.title)
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                ForEach(category.shapes, id: \.self) { shape in
                    KaraokeGalleryTile(
                        title: shape.title,
                        isOn: choice.animation.particles?.shape == shape,
                        help: "Fly a shape around each syllable: \(shape.title)",
                        look: steps.look(shape.title) { KaraokeAnimationEffects.setShape(&$0, shape) },
                        clear: { steps.change { $0.animation.particles = nil } }
                    ) {
                        steps.change { KaraokeAnimationEffects.setShape(&$0, shape) }
                    }
                }
            }
        }

        ForEach(KaraokeParticlePathCategory.allCases, id: \.self) { category in
            sectionHeader("Motion · \(category.title)")
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                ForEach(category.paths, id: \.self) { path in
                    KaraokeGalleryTile(
                        title: path.title,
                        isOn: choice.animation.particles?.path == path,
                        help: path.help,
                        look: steps.look(path.title) { c in
                            KaraokeAnimationEffects.setShape(&c, choice.animation.particles?.shape ?? .sparkle)
                            c.animation.particles?.path = path
                        },
                        resetTo: KaraokeParticleLayer().path.title,
                        clear: path == KaraokeParticleLayer().path ? nil : { steps.change { $0.animation.particles?.path = KaraokeParticleLayer().path } }
                    ) {
                        steps.change { c in
                            if c.animation.particles == nil { KaraokeAnimationEffects.setShape(&c, .sparkle) }
                            c.animation.particles?.path = path
                        }
                    }
                }
            }
        }
    }

    // MARK: 13. Backdrop

    @ViewBuilder
    private var backdropGallery: some View {
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "Off",
                isOn: choice.animation.backdrop == nil,
                help: "No shape behind sung syllables",
                look: steps.look("Off") { $0.animation.backdrop = nil }
            ) { steps.change { $0.animation.backdrop = nil } }
        }
        ForEach(KaraokeBackdropCategory.allCases, id: \.self) { category in
            sectionHeader(category.title)
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                ForEach(category.variants, id: \.self) { variant in
                    KaraokeGalleryTile(
                        title: variant.title,
                        isOn: choice.animation.backdrop?.variant == variant,
                        help: variant.help,
                        look: steps.look(variant.title) { KaraokeAnimationEffects.setBackdrop(&$0, variant) },
                        clear: { steps.change { $0.animation.backdrop = nil } }
                    ) {
                        steps.change { KaraokeAnimationEffects.setBackdrop(&$0, variant) }
                    }
                }
            }
        }
        sectionHeader("Backdrop Shape")
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            ForEach(KaraokeBackdropShape.allCases, id: \.self) { shape in
                let isOn = choice.animation.backdrop?.variant.usesShape == true && choice.animation.backdrop?.shape == shape
                KaraokeGalleryTile(
                    title: shape.title,
                    isOn: isOn,
                    help: "Draw behind each syllable: \(shape.title)",
                    look: steps.look(shape.title) { c in
                        let variant = choice.animation.backdrop?.variant.usesShape == true ? (choice.animation.backdrop?.variant ?? .hollowExpandingRipple) : .hollowExpandingRipple
                        KaraokeAnimationEffects.setBackdrop(&c, variant)
                        c.animation.backdrop?.shape = shape
                    },
                    resetTo: BehindSyllableBackdrop().shape.title,
                    clear: shape == BehindSyllableBackdrop().shape ? nil : { steps.change { $0.clearBackdropShape() } }
                ) {
                    steps.change { c in
                        if c.animation.backdrop?.variant.usesShape != true { KaraokeAnimationEffects.setBackdrop(&c, .hollowExpandingRipple) }
                        c.animation.backdrop?.icon = nil
                        c.animation.backdrop?.shape = shape
                    }
                }
            }
        }
    }

    // MARK: 14. Line Scene

    @ViewBuilder
    private var lineSceneGallery: some View {
        KaraokePackSceneButton(steps: steps)
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "None",
                isOn: choice.animation.scene == nil,
                help: "No scene behind the whole line",
                look: steps.look("None") { $0.animation.setScene(nil) }
            ) { steps.change { $0.animation.setScene(nil) } }
        }
        ForEach(KaraokeLineSceneKind.Family.allCases, id: \.self) { family in
            sectionHeader(family.title)
            LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
                ForEach(family.kinds, id: \.self) { kind in
                    KaraokeGalleryTile(
                        title: kind.title,
                        isOn: choice.animation.scene?.kind == kind,
                        help: kind.help,
                        look: steps.look(kind.title) { $0.animation.setScene(kind) },
                        clear: { steps.change { $0.animation.setScene(nil) } }
                    ) {
                        steps.change { $0.animation.setScene(kind) }
                    }
                }
            }
        }
    }

    // MARK: 15. Sound & Variation

    @ViewBuilder
    private var soundAndVariationGallery: some View {
        sectionHeader(KaraokeAudioReactiveEditor.title)
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "Off",
                isOn: choice.animation.audioReactive == nil,
                help: "Effects use fixed strength without following audio",
                look: steps.look("Off") { $0.animation.audioReactive = nil }
            ) { steps.change { $0.animation.audioReactive = nil } }
            ForEach(KaraokeAudioReactiveConfig.Driver.allCases, id: \.self) { driver in
                let isOn = choice.animation.audioReactive?.driver == driver
                KaraokeGalleryTile(
                    title: driver.title,
                    isOn: isOn,
                    help: driver.help,
                    look: steps.look(driver.title) { c in
                        c.animation.beats[.pop] = KaraokeEffectAmount(intensity: 1.5)
                        var cfg = choice.animation.audioReactive ?? KaraokeAudioReactiveConfig()
                        cfg.driver = driver
                        c.animation.audioReactive = cfg
                    },
                    clear: { steps.change { $0.animation.audioReactive = nil } }
                ) {
                    steps.change { c in
                        var cfg = c.animation.audioReactive ?? KaraokeAudioReactiveConfig()
                        cfg.driver = driver
                        c.animation.audioReactive = cfg
                    }
                }
            }
        }

        sectionHeader("Shape Variation")
        LazyVGrid(columns: Self.columns, alignment: .leading, spacing: Space.sm) {
            KaraokeGalleryTile(
                title: "Uniform",
                isOn: choice.animation.variation == nil,
                help: "Every syllable uses the same silhouette drawing",
                look: steps.look("Uniform") { $0.animation.variation = nil }
            ) { steps.change { $0.animation.variation = nil } }
            KaraokeGalleryTile(
                title: "Varied",
                isOn: choice.animation.variation != nil,
                help: "Consecutive syllables cycle deterministically across distinct drawings",
                look: steps.look("Varied") { $0.animation.variation = KaraokeEffectVariation() },
                clear: { steps.change { $0.animation.variation = nil } }
            ) { steps.change { $0.animation.variation = $0.animation.variation ?? KaraokeEffectVariation() } }
        }
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }
}

/// 21c: the one button of everything that can be chosen for karaoke: tiles, icons, preset cards and search results. A click on what is
/// chosen takes it back, and its help, which VoiceOver reads too, says so.
struct KaraokeChoiceButton<Content: View>: View {
    let title: String
    var value = ""
    let isOn: Bool
    let help: String
    var resetTo: String? = nil
    /// Turns the effect off, or puts a setting back to its default. Nil for **None** and for the default itself.
    let clear: (() -> Void)?
    let use: () -> Void
    @ViewBuilder let label: Content

    private var hint: String { KaraokeChoiceHint.text(help, isOn: isOn, clears: clear != nil, resetTo: resetTo) }

    var body: some View {
        Button { if isOn, let clear { clear() } else { use() } } label: { label }
            .accessibilityLabel(title)
            .accessibilityValue(value)
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .help(hint)
            .accessibilityHint(hint)
    }
}

/// The help of something that a second click takes back.
enum KaraokeChoiceHint {
    static func text(_ help: String, isOn: Bool, clears: Bool, resetTo: String? = nil) -> String {
        guard isOn, clears else { return help }
        let action = resetTo.map { "Click again to reset to \($0)" } ?? "Click again to remove it"
        return "\(help). \(action)"
    }
}

/// The card below a tile or an icon.
private struct KaraokeTileCard: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        content
            .padding(Space.xs)
            .background(isOn ? Palette.accentSoft : Surface.card, in: shape)
            .overlay { shape.strokeBorder(isOn ? Palette.accent : Surface.hairline) }
            .contentShape(shape)
    }
}

/// Visual gallery card showing cached libass artwork (animating on hover), concise label, optional subtitle,
/// and clear active-selection highlight.
struct KaraokeGalleryTile: View {
    let title: String
    var subtitle: String? = nil
    let isOn: Bool
    let help: String
    let look: KaraokeOptionLook
    var resetTo: String? = nil
    var clear: (() -> Void)? = nil
    let use: () -> Void

    var body: some View {
        KaraokeChoiceButton(title: title, value: subtitle ?? "", isOn: isOn, help: help, resetTo: resetTo, clear: clear, use: use) {
            VStack(alignment: .leading, spacing: Space.xs) {
                KaraokeOptionPicture(look: look)
                    .id(look.sample.name)
                    .overlay(alignment: .topTrailing) {
                        if isOn {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Palette.accent)
                                .background(Circle().fill(Surface.videoCanvas))
                                .padding(Space.xs)
                                .accessibilityHidden(true)
                        }
                    }
                VStack(alignment: .leading, spacing: 0) {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(isOn ? Palette.accentText : .primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .frame(width: LayoutMetric.karaokeOptionPicture.width, alignment: .leading)
            }
            .modifier(KaraokeTileCard(isOn: isOn))
        }
        .buttonStyle(.plain)
    }
}
