import MultiLockOnSystemKit
import SwiftUI

/// A native menu keeps the section headings and keyboard navigation together.
struct KaraokeGuideMovementRow: View {
    let steps: KaraokeChoiceSteps

    var selection: Binding<KaraokeGuideMovement> {
        steps.binding({ $0.animation.guideMotion?.movement ?? .classicHop }, { $0.animation.setGuide(\.movement, $1) })
    }

    var body: some View {
        let pack = steps.now.animation.guideMotion?.packMovement
        WrappingRow(spacing: Space.sm) {
            Picker("Guide Movement", selection: Binding<KaraokeGuideMovement?>(
                get: { pack == nil ? selection.wrappedValue : nil },
                set: { if let value = $0 { selection.wrappedValue = value } }
            )) {
                if let pack { Text(pack.title).tag(nil as KaraokeGuideMovement?) }
                ForEach(KaraokeGuideMovement.Category.allCases, id: \.self) { category in
                    Section(category.rawValue) {
                        ForEach(category.movements, id: \.self) { movement in
                            Text(movement.title).tag(movement)
                        }
                    }
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .frame(maxWidth: LayoutMetric.inspectorMin)
            .help(pack?.title ?? selection.wrappedValue.help)
            if pack != nil {
                Button("Reset Movement", systemImage: "arrow.counterclockwise") { selection.wrappedValue = .classicHop }
                    .labelStyle(.iconOnly).help("Return to Classic Hop (⌘Z to undo)")
            } else {
                KaraokePictureWell(
                    title: "Guide Movement", options: KaraokeGuideMovement.Category.allCases.flatMap(\.movements), selection: selection, example: .classicHop, name: \.title, help: \.help
                ) { movement in
                    steps.look(movement.title) {
                        $0.animation.setGuideEnabled(true)
                        $0.animation.setGuide(\.movement, movement)
                    }
                }
            }
            KaraokePackButton(slot: .movement, steps: steps)
        }
    }
}

// MARK: - 19q Where the guide lands

/// Whether the ball or the icon touches the letters themselves, and how close it comes. The switch is one `⌘Z` step, and so is a drag of
/// the slider.
struct KaraokeGuideContactRow: View {
    let steps: KaraokeChoiceSteps

    var body: some View {
        let motion = steps.now.animation.guideMotion ?? .plain
        VStack(alignment: .leading, spacing: Space.xs) {
            Toggle("Optical Hitbox", isOn: steps.binding({ $0.animation.guideMotion?.opticalHitboxEnabled ?? false }, { $0.animation.setGuide(\.opticalHitboxEnabled, $1) }))
                .toggleStyle(.checkbox)
                .help("It lands on what is really drawn of each letter, so it goes further down to an “a” than to an “h”. Off, it lands at one height for the whole line")
            if motion.opticalHitboxEnabled {
                Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                    KaraokeSliderRow(
                        name: "Contact Offset", title: "Guide", value: motion.contactOffsetPx, range: KaraokeGuideMotion.contactOffsetRange,
                        help: "The gap between the guide and the letters, in pixels of a 720p video. Below 0 it sinks into them", format: .amount(.pixels, step: 0.5), steps: steps
                    ) { steps.choice.wrappedValue.animation.setGuide(\.contactOffsetPx, $0) }
                }
                .font(.caption)
            }
        }
        .controlSize(.small)
    }
}

// MARK: - 19q The colors of its parts

/// A color for each part of the icon by its name, such as **Top Dome**. The icon itself stays as it is, so all of them can go back.
struct KaraokeGuidePartColors: View {
    let icon: CompositeVectorIcon
    let steps: KaraokeChoiceSteps

    var body: some View {
        let shown = steps.now.animation.paintedGuide ?? icon, isPainted = steps.now.animation.guideMotion?.guidePartColorOverrides.isEmpty == false
        WrappingRow(spacing: Space.md) {
            ForEach(shown.parts) { part in
                KaraokeShadePicker(title: part.label, hex: part.colorHex.isEmpty ? "#FFFFFF" : part.colorHex, help: "The color of \(part.label)") { hex in
                    steps.change { $0.animation.setGuideColor(hex, ofPart: part.label) }
                }
            }
            Button("Reset Colors", systemImage: "arrow.counterclockwise") { steps.change { $0.animation.resetGuideColors() } }
                .disabled(!isPainted)
                .help("Give every part the color that \(icon.name) came with (undo with ⌘Z)")
        }
    }
}

// MARK: - 19q Shapes that take turns

/// Whether the particles, the shapes behind syllables and the signature effects take turns between drawings, and in which order.
struct KaraokeVariationRow: View {
    private enum Look: String, CaseIterable { case varied = "Varied", uniform = "Uniform" }

    let steps: KaraokeChoiceSteps

    var body: some View {
        let isVaried = steps.now.animation.variation != nil
        WrappingRow(spacing: Space.md) {
            AdaptiveOptionPicker(
                "Shapes", options: Look.allCases,
                selection: steps.binding({ $0.animation.variation == nil ? .uniform : .varied }, { $0.animation.variation = $1 == .varied ? KaraokeEffectVariation() : nil }),
                help: "Varied gives two syllables in a row different drawings of the same thing. Uniform gives all of them the same one"
            ) { $0.rawValue }
            .fixedSize()
            Button("Shuffle Seed", systemImage: "shuffle") { steps.change { $0.animation.variation = $0.animation.variation?.shuffled } }
                .disabled(!isVaried)
                .help("Deal the drawings in another order. Every export then has this order (undo with ⌘Z)")
        }
        .controlSize(.small)
    }
}

// MARK: - 19w / 20g Bounce guide line track & trail controls

/// Grouped picker, searchable popover, and color/opacity/width controls for all 95 optional bounce guide tracks & trails.
/// Each change commits in one atomic `⌘Z` step and stores no UI state in `Models.swift`.
struct KaraokeGuideTrackRow: View {
    let steps: KaraokeChoiceSteps
    @State private var isBrowsing = false

    static func look(_ kind: KaraokeGuideTrackKind, colors: KaraokeColorPalette?) -> KaraokeOptionLook {
        KaraokeOptionLook(kind.title, colors: colors) {
            $0.animation.setGuideEnabled(true)
            $0.animation.setGuideTrack(kind)
        }
    }

    var selection: Binding<KaraokeGuideTrackKind> {
        steps.binding({ $0.animation.guideMotion?.trackKind ?? .none }, { $0.animation.setGuideTrack($1) })
    }

    var body: some View {
        let motion = steps.now.animation.guideMotion ?? .plain
        let pack = motion.packTrail
        let active = motion.trackKind.isActive || pack != nil
        let color = pack?.primaryColorHex ?? motion.trackColorHex
        VStack(alignment: .leading, spacing: Space.xs) {
            WrappingRow(spacing: Space.xs) {
                if pack == nil {
                    KaraokeOptionPicture(look: Self.look(active ? motion.trackKind : KaraokeGuideTrackKind.activeCases[0], colors: steps.now.palette), isDimmed: !active)
                }
                Picker("Guide Track", selection: Binding<KaraokeGuideTrackKind?>(
                    get: { pack == nil ? selection.wrappedValue : nil },
                    set: { if let value = $0 { selection.wrappedValue = value } }
                )) {
                    if let pack { Text(pack.title).tag(nil as KaraokeGuideTrackKind?) }
                    Text(KaraokeGuideTrackKind.none.title).tag(KaraokeGuideTrackKind.none)
                    ForEach(KaraokeGuideTrackCategory.allCases, id: \.self) { category in
                        Section(category.title) {
                            ForEach(category.tracks, id: \.self) { kind in
                                Text(kind.title).tag(kind)
                            }
                        }
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: LayoutMetric.inspectorMin)
                .help(pack?.title ?? "Optional line track or trail following the guide’s movement")
                if pack != nil {
                    Button("Reset Trail", systemImage: "arrow.counterclockwise") { selection.wrappedValue = .none }
                        .labelStyle(.iconOnly).help("Remove the pack trail (⌘Z to undo)")
                }
                KaraokePackButton(slot: .trail, steps: steps)
                Button("Browse Trails…", systemImage: "magnifyingglass") { isBrowsing = true }
                    .help("Search and filter all \(KaraokeGuideTrackKind.activeCases.count) bounce guide tracks and trails")
                    .popover(isPresented: $isBrowsing, arrowEdge: .bottom) {
                        KaraokeGuideTrackChooser(current: motion.trackKind, colors: steps.now.palette) { chosen in
                            isBrowsing = false
                            steps.change { $0.animation.setGuideTrack(chosen) }
                        }
                    }
                InfoPopoverButton(
                    title: "Bounce Guide Tracks",
                    message: "\(KaraokeGuideTrackKind.activeCases.count) optional libass-safe vector tracks and trails that follow the guide’s movement and syllable contact points, always within the event limit of a line."
                )
            }
            if active {
                if pack == nil { KaraokeSlotNote(motion.trackKind.help + ".") }
                Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                    KaraokeSliderRow(
                        name: "Track Width", title: "Guide Track", value: pack?.widthPx ?? motion.trackWidthPx, range: KaraokeGuideMotion.trackWidthRange,
                        help: "Stroke width of the guide track in pixels of a 720p video", format: .amount(.pixels, step: 0.5), steps: steps
                    ) {
                        if pack != nil { steps.choice.wrappedValue.animation.guideMotion?.packTrail?.widthPx = $0 }
                        else { steps.choice.wrappedValue.animation.setGuide(\.trackWidthPx, $0) }
                    }
                    KaraokeSliderRow(
                        name: "Track Opacity", title: "Guide Track", value: pack?.opacity ?? motion.trackOpacity, range: KaraokeGuideMotion.trackOpacityRange,
                        help: "Visibility of the guide track behind the bouncing guide", format: .percent, steps: steps
                    ) {
                        if pack != nil { steps.choice.wrappedValue.animation.guideMotion?.packTrail?.opacity = $0 }
                        else { steps.choice.wrappedValue.animation.setGuide(\.trackOpacity, $0) }
                    }
                }
                .font(.caption)
                WrappingRow(spacing: Space.sm) {
                    HStack(spacing: Space.xs) {
                        Text("Track Color")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        KaraokeShadeWell(
                            title: "Guide Track Color",
                            help: color.isEmpty ? "Follows the track palette or line color. Pick a custom color" : "Custom color for the guide track",
                            hex: color.isEmpty ? (steps.now.palette?.sungHex ?? "#5EC8FF") : color,
                            steps: steps
                        ) {
                            if pack != nil { steps.choice.wrappedValue.animation.guideMotion?.packTrail?.primaryColorHex = $0 }
                            else { steps.choice.wrappedValue.animation.setGuide(\.trackColorHex, $0) }
                        }
                    }
                    if !motion.trackColorHex.isEmpty {
                        Button("Reset Track Color", systemImage: "arrow.counterclockwise") {
                            steps.change { $0.animation.setGuide(\.trackColorHex, "") }
                        }
                        .help("Return the guide track to its default color (undo with ⌘Z)")
                    }
                }
                .font(.caption)
            }
        }
        .controlSize(.small)
    }
}

/// 20g: Searchable, category-grouped trail picker popover backed by `KaraokeSearchEngine`.
struct KaraokeGuideTrackChooser: View {
    enum CategoryFilter: Hashable, Identifiable {
        case all
        case category(KaraokeGuideTrackCategory)

        static let allCases: [CategoryFilter] = [.all] + KaraokeGuideTrackCategory.allCases.map(Self.category)

        var id: String {
            switch self {
            case .all: "all"
            case .category(let cat): cat.rawValue
            }
        }

        var title: String {
            switch self {
            case .all: "All Categories"
            case .category(let cat): cat.title
            }
        }
    }

    nonisolated static let entries: [KaraokeSearchEntry<KaraokeGuideTrackKind>] = KaraokeSearchCatalog.effects.compactMap { item in
        guard case .track(let kind) = item.value else { return nil }
        return KaraokeSearchEntry(
            id: item.id, title: item.title, subtitle: kind.category?.title ?? item.groupTitle,
            groupTitle: kind.category?.title ?? item.groupTitle, themeBucket: item.themeBucket,
            keywords: item.keywords, value: kind
        )
    }

    /// 20n: the popover asks for it off the main thread, so the first letter of a search never waits for it.
    nonisolated static let searchIndex = KaraokeSearchIndex(entries)
    @concurrent nonisolated static func loadIndex() async -> KaraokeSearchIndex<KaraokeSearchEntry<KaraokeGuideTrackKind>> { searchIndex }

    /// Pure filtering helper used by the popover and unit tests.
    static func filtered(
        query: String, category: CategoryFilter, in index: KaraokeSearchIndex<KaraokeSearchEntry<KaraokeGuideTrackKind>> = searchIndex
    ) -> [KaraokeGuideTrackKind] {
        let tokens = KaraokeSearchEngine.tokens(query)
        if !tokens.isEmpty {
            return KaraokeSearchEngine.search(query: query, in: index).map(\.item.value)
        }
        switch category {
        case .all: return KaraokeGuideTrackKind.activeCases
        case .category(let cat): return cat.tracks
        }
    }

    let current: KaraokeGuideTrackKind
    var colors: KaraokeColorPalette?
    let choose: (KaraokeGuideTrackKind) -> Void
    @State private var selectedCategory: CategoryFilter = .all
    @State private var search = ""
    @State private var index: KaraokeSearchIndex<KaraokeSearchEntry<KaraokeGuideTrackKind>>?

    var body: some View {
        let filtering = !KaraokeSearchEngine.tokens(search).isEmpty
        let matches = filtering ? index.map { KaraokeSearchEngine.search(query: search, in: $0) } : nil
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker("Category", options: CategoryFilter.allCases, selection: $selectedCategory, help: "Filter guide tracks and trails by category") {
                    $0.title
                }
                .labelsHidden()
                .controlSize(.small)
                .disabled(filtering)
                KaraokeSearchBar(title: "Search Guide Trails", text: $search, count: matches?.count)
                    .layoutPriority(1)
            }
            .padding(.horizontal, Space.lg)
            .padding(.top, Space.md)
            if current.isActive {
                HStack(spacing: Space.sm) {
                    Text("Selected: \(current.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: Space.sm)
                    Button("Clear Track", systemImage: "xmark.circle") { choose(.none) }
                        .controlSize(.small)
                }
                .padding(.horizontal, Space.lg)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    if let matches {
                        if matches.isEmpty {
                            Label("No matching guide trails", systemImage: "magnifyingglass")
                                .foregroundStyle(.secondary)
                        } else {
                            LazyVStack(alignment: .leading, spacing: Space.xs) {
                                ForEach(matches) { hit in
                                    row(hit.item.value, showCategory: true)
                                }
                            }
                        }
                    } else {
                        let visibleCategories: [KaraokeGuideTrackCategory] = switch selectedCategory {
                        case .all: KaraokeGuideTrackCategory.allCases
                        case .category(let cat): [cat]
                        }
                        ForEach(visibleCategories, id: \.self) { category in
                            LazyVStack(alignment: .leading, spacing: Space.xs) {
                                Text(category.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(category.tracks, id: \.self) { kind in
                                    row(kind, showCategory: false)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.bottom, Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: LayoutMetric.karaokeCardsHeight)
        }
        .frame(width: LayoutMetric.sheetRegular)
        .task { index = await Self.loadIndex() }
    }

    private func row(_ kind: KaraokeGuideTrackKind, showCategory: Bool) -> some View {
        let isChosen = kind == current
        return Button { choose(kind) } label: {
            HStack(alignment: .top, spacing: Space.sm) {
                Image(systemName: isChosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isChosen ? Palette.accent : .secondary)
                    .accessibilityHidden(true)
                KaraokeOptionPicture(look: KaraokeGuideTrackRow.look(kind, colors: colors))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.xs) {
                        Text(kind.title)
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if showCategory, let cat = kind.category {
                            Text(cat.title)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Text(kind.help)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(isChosen ? Surface.card : Color.clear, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.title)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .help(kind.help)
    }
}

// MARK: - 19w Food & Animal Karaoke / Impact FX row

/// Toggle and intensity/density/color controls for one of the 13 Food & Animal impact FX. Each change is one `⌘Z` step.
struct KaraokeFoodAnimalFXRow: View {
    let kind: KaraokeFoodAnimalFXKind
    let steps: KaraokeChoiceSteps

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            KaraokePictureToggle(
                title: kind.title, help: kind.help, look: steps.look(kind.title) { $0.animation[foodAnimal: kind] = KaraokeFoodAnimalFX(kind) },
                isOn: steps.binding({ $0.animation[foodAnimal: kind] != nil }, { $0.animation[foodAnimal: kind] = $1 ? KaraokeFoodAnimalFX(kind) : nil })
            )
            if let effect = steps.now.animation[foodAnimal: kind] {
                VStack(alignment: .leading, spacing: Space.xs) {
                    KaraokeSlotNote(kind.help + ".")
                    Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                        KaraokeSliderRow(
                            name: "Intensity", title: kind.title, value: effect.intensity, range: KaraokeFoodAnimalFX.intensityRange,
                            help: "How prominent \(kind.title) appears on each syllable", format: .percent, steps: steps
                        ) { steps.choice.wrappedValue.animation[foodAnimal: kind]?.intensity = $0 }
                        KaraokeSliderRow(
                            name: "Density", title: kind.title, value: effect.density, range: KaraokeFoodAnimalFX.densityRange,
                            help: "How many shapes \(kind.title) spawns per syllable", format: .percent, steps: steps
                        ) { steps.choice.wrappedValue.animation[foodAnimal: kind]?.density = $0 }
                    }
                    .font(.caption)
                    WrappingRow(spacing: Space.sm) {
                        colorControl("Primary", hex: effect.primaryHex.isEmpty ? kind.defaultHexes.primary : effect.primaryHex) { hex in
                            steps.choice.wrappedValue.animation[foodAnimal: kind]?.primaryHex = hex
                        }
                        colorControl("Accent", hex: effect.accentHex.isEmpty ? kind.defaultHexes.accent : effect.accentHex) { hex in
                            steps.choice.wrappedValue.animation[foodAnimal: kind]?.accentHex = hex
                        }
                        if !effect.primaryHex.isEmpty || !effect.accentHex.isEmpty {
                            Button("Usual Colors", systemImage: "arrow.counterclockwise") {
                                steps.change { choice in
                                    choice.animation[foodAnimal: kind]?.primaryHex = ""
                                    choice.animation[foodAnimal: kind]?.accentHex = ""
                                }
                            }
                            .help("Restore the default palette of \(kind.title) (undo with ⌘Z)")
                        }
                    }
                    .font(.caption)
                }
                .controlSize(.small)
                .padding(.leading, Space.xl)
            }
        }
    }

    private func colorControl(_ label: String, hex: String, set: @escaping @MainActor (String) -> Void) -> some View {
        HStack(spacing: Space.xs) {
            Text(label)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            KaraokeShadeWell(title: "\(kind.title) \(label)", help: "\(label) color for \(kind.title)", hex: hex, steps: steps, set: set)
        }
    }
}

// MARK: - 19x Thematic Pack Karaoke / Impact FX row

/// Toggle and intensity/density/color controls for one of the 16 thematic pack impact FX. Each change is one `⌘Z` step.
struct KaraokeThematicFXRow: View {
    let kind: KaraokeThematicFXKind
    let steps: KaraokeChoiceSteps

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            KaraokePictureToggle(
                title: kind.title, help: kind.help, look: steps.look(kind.title) { $0.animation[thematic: kind] = KaraokeThematicFX(kind) },
                isOn: steps.binding({ $0.animation[thematic: kind] != nil }, { $0.animation[thematic: kind] = $1 ? KaraokeThematicFX(kind) : nil })
            )
            if let effect = steps.now.animation[thematic: kind] {
                VStack(alignment: .leading, spacing: Space.xs) {
                    KaraokeSlotNote(kind.help + ".")
                    Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                        KaraokeSliderRow(
                            name: "Intensity", title: kind.title, value: effect.intensity, range: KaraokeThematicFX.intensityRange,
                            help: "How prominent \(kind.title) appears on each syllable", format: .percent, steps: steps
                        ) { steps.choice.wrappedValue.animation[thematic: kind]?.intensity = $0 }
                        KaraokeSliderRow(
                            name: "Density", title: kind.title, value: effect.density, range: KaraokeThematicFX.densityRange,
                            help: "How many shapes \(kind.title) spawns per syllable", format: .percent, steps: steps
                        ) { steps.choice.wrappedValue.animation[thematic: kind]?.density = $0 }
                    }
                    .font(.caption)
                    WrappingRow(spacing: Space.sm) {
                        colorControl("Primary", hex: effect.primaryHex.isEmpty ? kind.defaultHexes.primary : effect.primaryHex) { hex in
                            steps.choice.wrappedValue.animation[thematic: kind]?.primaryHex = hex
                        }
                        colorControl("Accent", hex: effect.accentHex.isEmpty ? kind.defaultHexes.accent : effect.accentHex) { hex in
                            steps.choice.wrappedValue.animation[thematic: kind]?.accentHex = hex
                        }
                        if !effect.primaryHex.isEmpty || !effect.accentHex.isEmpty {
                            Button("Usual Colors", systemImage: "arrow.counterclockwise") {
                                steps.change { choice in
                                    choice.animation[thematic: kind]?.primaryHex = ""
                                    choice.animation[thematic: kind]?.accentHex = ""
                                }
                            }
                            .help("Restore the default palette of \(kind.title) (undo with ⌘Z)")
                        }
                    }
                    .font(.caption)
                }
                .controlSize(.small)
                .padding(.leading, Space.xl)
            }
        }
    }

    private func colorControl(_ label: String, hex: String, set: @escaping @MainActor (String) -> Void) -> some View {
        HStack(spacing: Space.xs) {
            Text(label)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            KaraokeShadeWell(title: "\(kind.title) \(label)", help: "\(label) color for \(kind.title)", hex: hex, steps: steps, set: set)
        }
    }
}
