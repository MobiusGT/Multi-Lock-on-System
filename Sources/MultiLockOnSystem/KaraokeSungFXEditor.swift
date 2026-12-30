import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20j Sung effects

/// The way to all sung effects at once, and those that are on. It stores no UI state in `Models.swift`.
struct KaraokeSungFXBar: View {
    static let help = "Search by name or effect number, then choose effects for each sung syllable or the whole line"

    let steps: KaraokeChoiceSteps
    @State private var isBrowsing = false

    var body: some View {
        let chosen = steps.now.animation.sungFX.map(\.kind)
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                Button("Browse Sung FX…", systemImage: "magnifyingglass") { isBrowsing = true }
                    .help("Search and filter all \(KaraokeSungFXKind.allCases.count) sung effects")
                    .popover(isPresented: $isBrowsing, arrowEdge: .bottom) {
                        KaraokeSungFXChooser(chosen: Set(steps.now.animation.sungFX.map(\.kind)), colors: steps.now.palette, toggle: toggle, clear: clear)
                    }
                KaraokePackButton(slot: .sungFX, steps: steps)
                if !chosen.isEmpty || !steps.now.animation.packSungFX.isEmpty {
                    Button("Clear All", systemImage: "xmark.circle", action: clear)
                        .accessibilityLabel("Clear All")
                        .help("Turn all sung effects off (undo with ⌘Z)")
                }
                InfoPopoverButton(
                    title: "Sung Effects",
                    message: "Most of them play around each syllable while it is sung, with at most 12 shapes for a syllable. The ones marked Whole Line are drawn once behind all texts of a line, together with its Line Scene, and pass over to the next line. A line that has too many events loses shapes first and never a letter."
                )
            }
            ForEach(steps.now.animation.packSungFX) { effect in
                KaraokePackSungFXRow(effect: effect, steps: steps)
            }
            if !chosen.isEmpty { KaraokeSlotNote(chosen.map(\.title).joined(separator: ", ")) }
        }
        .controlSize(.small)
    }

    /// On or off, in one `⌘Z` step.
    func toggle(_ kind: KaraokeSungFXKind) {
        steps.change { $0.animation[sung: kind] = $0.animation[sung: kind] == nil ? KaraokeSungFX(kind) : nil }
    }

    func clear() { steps.change { $0.animation.clearSungFX() } }
}

/// All sung effects grouped by genre, with a search. It stays open, because a line can have several of them.
struct KaraokeSungFXChooser: View {
    enum GenreFilter: Hashable, Identifiable {
        case all
        case genre(KaraokeSungFXKind.Family)

        static let allCases: [GenreFilter] = [.all] + KaraokeSungFXKind.Family.allCases.map(Self.genre)

        var id: String { title }
        var title: String {
            switch self {
            case .all: "All Genres"
            case .genre(let family): family.title
            }
        }

        var families: [KaraokeSungFXKind.Family] {
            switch self {
            case .all: KaraokeSungFXKind.Family.allCases
            case .genre(let family): [family]
            }
        }
    }

    nonisolated static let entries: [KaraokeSearchEntry<KaraokeSungFXKind>] = KaraokeSearchCatalog.effects.compactMap { item in
        guard case .sung(let kind) = item.value else { return nil }
        return KaraokeSearchEntry(
            id: item.id, title: item.title, subtitle: kind.family.title, groupTitle: item.groupTitle, themeBucket: item.themeBucket, keywords: item.keywords, value: kind
        )
    }

    /// 20n: the popover asks for it off the main thread, so the first letter of a search never waits for it.
    nonisolated static let searchIndex = KaraokeSearchIndex(entries)
    @concurrent nonisolated static func loadIndex() async -> KaraokeSearchIndex<KaraokeSearchEntry<KaraokeSungFXKind>> { searchIndex }

    /// What the popover shows. A search looks through all genres.
    static func filtered(
        query: String, genre: GenreFilter, in index: KaraokeSearchIndex<KaraokeSearchEntry<KaraokeSungFXKind>> = searchIndex
    ) -> [KaraokeSungFXKind] {
        KaraokeSearchEngine.tokens(query).isEmpty ? genre.families.flatMap(\.kinds) : KaraokeSearchEngine.search(query: query, in: index).map(\.item.value)
    }

    let chosen: Set<KaraokeSungFXKind>
    var colors: KaraokeColorPalette?
    let toggle: (KaraokeSungFXKind) -> Void
    let clear: () -> Void
    @State private var genre: GenreFilter = .all
    @State private var search = ""
    @State private var index: KaraokeSearchIndex<KaraokeSearchEntry<KaraokeSungFXKind>>?

    var body: some View {
        let isSearching = !KaraokeSearchEngine.tokens(search).isEmpty
        let matches = isSearching ? index.map { Self.filtered(query: search, genre: genre, in: $0) } : nil
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker("Genre", options: GenreFilter.allCases, selection: $genre, help: "Filter sung effects by genre") { $0.title }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(isSearching)
                KaraokeSearchBar(title: "Search Sung FX", text: $search, count: matches?.count)
            }
            .padding(.horizontal, Space.lg)
            .padding(.top, Space.md)
            if !chosen.isEmpty {
                HStack(spacing: Space.sm) {
                    Text(chosen.count == 1 ? "1 effect is on" : "\(chosen.count) effects are on")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: Space.sm)
                    Button("Clear All", systemImage: "xmark.circle", action: clear)
                        .controlSize(.small)
                        .help("Turn all sung effects off (undo with ⌘Z)")
                }
                .padding(.horizontal, Space.lg)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.md) {
                    if let matches {
                        if matches.isEmpty { Label("No matching sung effects", systemImage: "magnifyingglass").foregroundStyle(.secondary) }
                        rows(matches, showsGenre: true)
                    } else {
                        ForEach(genre.families, id: \.self) { family in
                            VStack(alignment: .leading, spacing: Space.xs) {
                                Text(family.title)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .accessibilityAddTraits(.isHeader)
                                rows(family.kinds, showsGenre: false)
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

    private func rows(_ kinds: [KaraokeSungFXKind], showsGenre: Bool) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) { ForEach(kinds, id: \.self) { row($0, showsGenre: showsGenre) } }
    }

    private func row(_ kind: KaraokeSungFXKind, showsGenre: Bool) -> some View {
        let isChosen = chosen.contains(kind), notes = (showsGenre ? [kind.family.title] : []) + (kind.isLineWide ? ["Whole Line"] : [])
        return Button { toggle(kind) } label: {
            HStack(alignment: .top, spacing: Space.sm) {
                Image(systemName: isChosen ? "checkmark.square.fill" : "square")
                    .foregroundStyle(isChosen ? Palette.accent : .secondary)
                    .accessibilityHidden(true)
                KaraokeOptionPicture(look: KaraokeSungFXRow.look(kind, colors: colors))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.xs) {
                        Text(kind.title)
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if !notes.isEmpty {
                            Text(notes.joined(separator: " · "))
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
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.title)
        .accessibilityValue(notes.joined(separator: ", "))
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .help(kind.help)
    }
}

/// One sung effect with its settings. Each change is one `⌘Z` step, and so is a drag of a slider.
struct KaraokeSungFXRow: View {
    let kind: KaraokeSungFXKind
    let steps: KaraokeChoiceSteps

    static func look(_ kind: KaraokeSungFXKind, colors: KaraokeColorPalette?) -> KaraokeOptionLook {
        KaraokeOptionLook(kind.title, colors: colors) { $0.animation[sung: kind] = KaraokeSungFX(kind) }
    }

    var isOn: Binding<Bool> { steps.binding({ $0.animation[sung: kind] != nil }, { $0.animation[sung: kind] = $1 ? KaraokeSungFX(kind) : nil }) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            KaraokePictureToggle(title: kind.title, help: kind.help, look: Self.look(kind, colors: steps.now.palette), isOn: isOn)
            if let effect = steps.now.animation[sung: kind] {
                VStack(alignment: .leading, spacing: Space.xs) {
                    KaraokeSlotNote(kind.help + "." + (kind.isLineWide ? " It is drawn once, behind all texts of the line." : ""))
                    Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                        KaraokeSliderRow(
                            name: "Intensity", title: kind.title, value: effect.intensity, range: KaraokeSungFX.intensityRange,
                            help: kind.isLineWide ? "How strong the colors of \(kind.title) are" : "How large the shapes of \(kind.title) are", format: .percent, steps: steps
                        ) { steps.choice.wrappedValue.animation[sung: kind]?.intensity = $0 }
                        KaraokeSliderRow(
                            name: "Density", title: kind.title, value: effect.density, range: KaraokeSungFX.densityRange,
                            help: "How many shapes \(kind.title) has. A line without room for all of them has fewer", format: .percent, steps: steps
                        ) { steps.choice.wrappedValue.animation[sung: kind]?.density = $0 }
                    }
                    .font(.caption)
                    WrappingRow(spacing: Space.sm) {
                        color("Primary", effect.primaryHex.isEmpty ? kind.defaultHexes.primary : effect.primaryHex) { steps.choice.wrappedValue.animation[sung: kind]?.primaryHex = $0 }
                        color("Accent", effect.accentHex.isEmpty ? kind.defaultHexes.accent : effect.accentHex) { steps.choice.wrappedValue.animation[sung: kind]?.accentHex = $0 }
                        if !effect.primaryHex.isEmpty || !effect.accentHex.isEmpty {
                            Button("Usual Colors", systemImage: "arrow.counterclockwise") {
                                steps.change { choice in
                                    choice.animation[sung: kind]?.primaryHex = ""
                                    choice.animation[sung: kind]?.accentHex = ""
                                }
                            }
                            .help("Restore the default colors of \(kind.title) (undo with ⌘Z)")
                        }
                    }
                    .font(.caption)
                }
                .controlSize(.small)
                .padding(.leading, Space.xl)
            }
        }
    }

    private func color(_ label: String, _ hex: String, set: @escaping @MainActor (String) -> Void) -> some View {
        HStack(spacing: Space.xs) {
            Text(label)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            KaraokeShadeWell(title: "\(kind.title) \(label)", help: "\(label) color for \(kind.title)", hex: hex, steps: steps, set: set)
        }
    }
}

struct KaraokeSungScopeBadge: View {
    let effect: KaraokePackSungFX

    var body: some View {
        Text(effect.isLineWide ? "Whole Line" : "Per Syllable")
            .font(.caption).fixedSize()
            .padding(.horizontal, Space.sm).padding(.vertical, Space.xs)
            .background(Surface.card, in: Capsule())
    }
}

struct KaraokePackSungFXRow: View {
    let effect: KaraokePackSungFX
    let steps: KaraokeChoiceSteps

    /// Slider and shade controls settle the whole gesture. Always edit the latest value by ID.
    func set<Value>(_ key: WritableKeyPath<KaraokePackSungFX, Value>, _ value: Value) {
        guard var current = steps.now.animation.packSungFX.first(where: { $0.id == effect.id }) else { return }
        current[keyPath: key] = value
        steps.choice.wrappedValue.animation.updatePackSungFX(current)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.sm) {
                KaraokeOptionPicture(look: steps.look(effect.title) { $0.animation.packSungFX = [effect] })
                Text(effect.title).lineLimit(1).help(effect.help)
                KaraokeSungScopeBadge(effect: effect)
                Spacer(minLength: 0)
                Button("Remove", systemImage: "minus.circle") {
                    steps.change { $0.animation.removePackSungFX(id: effect.id) }
                }
                .accessibilityLabel("Remove")
                .accessibilityValue(effect.title)
                .help("Remove \(effect.title) (undo with ⌘Z)")
            }
            KaraokeSlotNote(effect.help)
            Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                KaraokeSliderRow(name: "Intensity", title: effect.title, value: effect.intensity, range: 0.25...2,
                                 help: "Adjust the strength of the effect", format: .percent, steps: steps) { set(\.intensity, $0) }
                KaraokeSliderRow(name: "Density", title: effect.title, value: effect.density, range: 0.5...2,
                                 help: "Adjust the number of shapes", format: .percent, steps: steps) { set(\.density, $0) }
            }
            .font(.caption)
            WrappingRow(spacing: Space.sm) {
                color("Primary", \.primaryHex)
                color("Accent", \.accentHex)
                if effect.isLineWide {
                    Toggle("Foreground Accents", isOn: steps.binding({ choice in
                        choice.animation.packSungFX.first { $0.id == effect.id }?.foregroundEnabled ?? false
                    }, { choice, enabled in
                        if let index = choice.animation.packSungFX.firstIndex(where: { $0.id == effect.id }) {
                            choice.animation.packSungFX[index].foregroundEnabled = enabled
                        }
                    }))
                    .toggleStyle(.checkbox)
                    .help("Show accents near the edges, clear of the text")
                }
            }
            .font(.caption)
        }
    }

    private func color(_ label: String, _ key: WritableKeyPath<KaraokePackSungFX, String>) -> some View {
        HStack(spacing: Space.xs) {
            Text(label).foregroundStyle(.secondary).accessibilityHidden(true)
            KaraokeShadeWell(title: "\(effect.title) \(label)", help: "\(label) color for \(effect.title)",
                             hex: effect[keyPath: key], steps: steps) { set(key, $0) }
        }
    }
}
