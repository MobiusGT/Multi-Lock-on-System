import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19n Whole lines that enter, leave, and hand over

/// How a line crosses the picture before and after it is sung, and what the next line does to it. The **Customize** page and the Song
/// Blocks show the same one.
struct KaraokeTransitionEditor: View {
    static let title = "Line Entry, Exit & Handoff"
    static let help = "How a whole line enters and leaves the picture, and how the next line pushes or cuts it away"
    /// For the search of the **Customize** page.
    static let options: [KaraokeEffectBrowser.Option] = [.init("Enters With", help), .init("Leaves With"), .init("Handoff"), .init("Longest Gap")]
        + KaraokeWholeLineTransition.allCases.map { .init($0.title, $0.help(isExit: false) + " " + $0.help(isExit: true)) }
        + KaraokeCardFace.allCases.map { .init($0.title) } + KaraokeStageShow.allCases.map { .init($0.title) }
        + KaraokeLineHandoffMode.allCases.filter { $0 != .none }.map { .init($0.title, $0.help) } + KaraokeKnockOffPhysics.allCases.map { .init($0.title, $0.help) }

    @State private var showsDetails = true
    @State private var isBrowsing = false
    let steps: KaraokeChoiceSteps
    /// A song keeps its choreography when it has no transitions.
    var isInSong = false

    var body: some View {
        let shown = config
        WrappingRow(spacing: Space.md) {
            transitionMenu("Enters With", exit: false)
            transitionMenu("Leaves With", exit: true)
            Button("Browse Transitions…", systemImage: "magnifyingglass") { isBrowsing = true }
                .help("Find a transition by name, genre or number for either end of the line")
                .popover(isPresented: $isBrowsing, arrowEdge: .bottom) {
                    KaraokeTransitionChooser(config: config, colors: steps.now.palette) { kind, exit in
                        select(kind, exit: exit)
                        isBrowsing = false
                    }
                }
            KaraokePackButton(slot: .transition, steps: steps)
        }
        let active = [shown.entryTransition, shown.exitTransition].compactMap { $0 }
        if !Set(active).isDisjoint(with: [.hyperBeamSweep, .saberCrossCut, .mirrorShatter, .lockOnHUD, .balloonFloatPop, .cardFlip, .velvetCurtain]) {
            FullRowDisclosure("Transition Details", help: "Settings shared by the entry and exit", isExpanded: $showsDetails) {
                WrappingRow(spacing: Space.md) { details(active) }
            }
        }
        // 20n-QA2: with their settings, such as the color of a beam.
        if let entry = shown.entryTransition { described("Enters: \(entry.help(isExit: false)).", .entrance, shown) { $0.exitTransition = nil; $0.packExitTransition = nil } }
        if let exit = shown.exitTransition { described("Leaves: \(exit.help(isExit: true)).", .exit, shown) { $0.entryTransition = nil; $0.packEntryTransition = nil } }
        if let entry = shown.packEntryTransition { packRow(entry, exit: false) }
        if let exit = shown.packExitTransition { packRow(exit, exit: true) }
        if shown.hasEntryTransition || shown.hasExitTransition {
            sliders { slider("Duration", shown.durationMs, KaraokeLineTransitionConfig.durationRange, help: "How long the line is on its way", \.durationMs) }
            KaraokeSlotNote("It takes the place of the effect under Whole Line, in the time that the line has before and after it is sung.")
        }
        Text("Between Two Lines")
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
        WrappingRow(spacing: Space.md) {
            Picker("Handoff", selection: steps.binding(
                { ($0.animation.lineTransition ?? .init()).handoffMode },
                { choice, mode in Self.change(&choice, isInSong) { $0.handoffMode = mode } }
            )) {
                Text(KaraokeLineHandoffMode.none.title).tag(KaraokeLineHandoffMode.none)
                ForEach(KaraokeLineHandoffMode.Group.allCases, id: \.self) { group in
                    Section(group.rawValue) {
                        ForEach(group.modes, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
            .help(shown.handoffMode.help)
            KaraokePictureWell(
                title: "Handoff", options: KaraokeLineHandoffMode.Group.allCases.flatMap(\.modes),
                selection: steps.binding({ ($0.animation.lineTransition ?? .init()).handoffMode }, { choice, mode in Self.change(&choice, isInSong) { $0.handoffMode = mode } }),
                example: .batonPass, name: \.title, help: \.help
            ) { mode in steps.look(mode.title, .handoff) { $0.animation.lineTransition = KaraokeLineTransitionConfig(handoff: mode) } }
            KaraokePackButton(slot: .handoff, steps: steps)
            switch shown.handoffMode {
            case .knockOff:
                picker("Knocked", KaraokeKnockOffDirection.allCases, \.knockOffDirection, help: "Where this line goes. The next one comes from the other side") { $0.title }
                picker("Impact", KaraokeKnockOffPhysics.allCases, \.knockOffPhysics, help: shown.knockOffPhysics.help) { $0.title }
            case .slashIntoPieces:
                AdaptiveOptionPicker("Blade", options: [KaraokeKnockOffDirection.left, .right], selection: steps.binding(
                    { ($0.animation.lineTransition ?? .init()).knockOffDirection.vector.dx < 0 ? .left : .right }, { choice, side in Self.change(&choice, isInSong) { $0.knockOffDirection = side } }
                ), help: "Which way the blade leans and the pieces go") { $0.title }
                .fixedSize()
                picker("Pieces", Array(KaraokeLineTransitionConfig.bandRange), \.slashBandCount, help: "How many bands the line is cut into") { "\($0)" }
            default: EmptyView()
            }
        }
        if let pack = shown.packHandoff {
            HStack(spacing: Space.sm) {
                KaraokeOptionPicture(look: steps.look(pack.title, .handoff) {
                    $0.animation.lineTransition = .init(packHandoff: pack)
                })
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(pack.title).font(.headline)
                    KaraokeSlotNote(pack.help)
                }
                Spacer(minLength: 0)
                Button("Clear") {
                    steps.change { choice in Self.change(&choice, isInSong) { $0.packHandoff = nil } }
                }
                .controlSize(.small)
                .help("Clear the pack handoff")
            }
        } else if shown.handoffMode != .none {
            KaraokeSlotNote((shown.handoffMode == .knockOff ? shown.knockOffPhysics.help : shown.handoffMode.help) + ".")
        }
        if shown.hasHandoff {
            sliders { slider("Longest Gap", shown.handoffWindowMs, KaraokeLineTransitionConfig.windowRange, help: "Lines that are further apart come and go on their own", \.handoffWindowMs) }
            KaraokeSlotNote("Two lines hand over when both have a handoff and share one row. With Two Rows each line keeps its own way.")
        }
    }

    func packRow(_ pack: KaraokePackTransition, exit: Bool) -> some View {
        let title = (exit ? "Leaves With " : "Enters With ") + pack.title
        let duration = config.durationMs
        return HStack(spacing: Space.sm) {
            KaraokeOptionPicture(look: steps.look(title, exit ? .exit : .entrance) {
                $0.animation.lineTransition = .init(packEntryTransition: exit ? nil : pack,
                                                    packExitTransition: exit ? pack : nil, durationMs: duration)
            })
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title).font(.headline).lineLimit(1).help(title)
                KaraokeSlotNote(pack.help)
            }
            Spacer(minLength: 0)
            Button("Swap Entry and Exit", systemImage: "arrow.left.arrow.right") { swapSides() }
                .labelStyle(.iconOnly)
                .controlSize(.small)
                .help("Swap the entry and exit transitions")
            Button("Clear") { select(nil, exit: exit) }
                .controlSize(.small)
                .help(exit ? "Clear the exit transition" : "Clear the entry transition")
                .accessibilityHint(title)
        }
    }

    private func described(
        _ text: String, _ moment: KaraokeOptionLook.Moment, _ shown: KaraokeLineTransitionConfig, _ make: (inout KaraokeLineTransitionConfig) -> Void
    ) -> some View {
        HStack(spacing: Space.sm) {
            KaraokeOptionPicture(look: steps.look(text, moment) {
                var one = shown
                one.handoffMode = .none
                one.packHandoff = nil
                make(&one)
                $0.animation.lineTransition = one
            })
            KaraokeSlotNote(text)
        }
    }

    private func setting<T>(_ part: WritableKeyPath<KaraokeLineTransitionConfig, T?>, _ fallback: T) -> Binding<T> {
        steps.binding({ $0.animation.lineTransition?[keyPath: part] ?? fallback }, { choice, value in
            Self.change(&choice, isInSong) { $0[keyPath: part] = value }
        })
    }

    @ViewBuilder
    private func details(_ active: [KaraokeWholeLineTransition]) -> some View {
        if active.contains(.hyperBeamSweep) {
            AdaptiveOptionPicker("Beam", options: KaraokeBeamPalette.allCases, selection: setting(\.beamPalette, .positronCannon), help: "Colors of the beam and muzzle rings") {
                $0.title
            }
            AdaptiveOptionPicker("Emitter", options: KaraokeBeamEmitter.allCases, selection: setting(\.emitter, .chargeOrb), help: "What fires the beam") {
                $0 == .cannon ? "Cannon / " + $0.title : $0.title
            }
            AdaptiveOptionPicker("Sweep", options: KaraokeBeamSweep.allCases, selection: setting(\.sweep, .leftToRight), help: "Where the beam travels") {
                switch $0 {
                case .leftToRight: "Left to Right"
                case .rightToLeft: "Right to Left"
                case .twinClash: "Twin Beam Clash"
                case .orbitalDrop: "Orbital Drop Beam"
                }
            }
        }
        if active.contains(.saberCrossCut) {
            AdaptiveOptionPicker("Blade Color", options: KaraokeSaberColor.allCases, selection: setting(\.saberColor, .pink), help: "Color of the slash and its fading seam") { $0.rawValue.capitalized }
        }
        if active.contains(.mirrorShatter) {
            Toggle("Mirror-Seam Flip", isOn: setting(\.mirrorSeamFlip, false)).help("Turn the reflection on its vertical axis")
        }
        if active.contains(.lockOnHUD) {
            Toggle("Cockpit Horizon", isOn: setting(\.cockpitHorizon, false)).help("Draw a horizon behind the line")
        }
        // 19u
        if active.contains(.balloonFloatPop) {
            Toggle("Pop Together", isOn: setting(\.balloonsPopTogether, false)).help("All balloons pop at once, not one after the other")
            Toggle("Balloon Strings", isOn: setting(\.balloonStrings, true)).help("Give each balloon a curly string")
        }
        if active.contains(.cardFlip) {
            AdaptiveOptionPicker("Cards", options: KaraokeCardFace.allCases, selection: setting(\.cardFace, .tarot), help: "What is on the cards") { $0.title }
        }
        if active.contains(.velvetCurtain) {
            AdaptiveOptionPicker("Show", options: KaraokeStageShow.allCases, selection: setting(\.stageShow, .velvetCurtain), help: "What opens the stage for the line") { $0.title }
            Toggle("Encore Confetti", isOn: setting(\.encoreConfetti, false)).help("Drop metallic confetti over the line")
        }
    }

    private var config: KaraokeLineTransitionConfig { steps.now.animation.lineTransition ?? KaraokeLineTransitionConfig() }

    func swapSides() {
        steps.change { choice in
            Self.change(&choice, isInSong) { line in
                let before = line
                line.entryTransition = before.exitTransition
                line.exitTransition = before.entryTransition
                line.packEntryTransition = before.packExitTransition
                line.packExitTransition = before.packEntryTransition
            }
        }
    }

    func select(_ kind: KaraokeWholeLineTransition?, exit: Bool) {
        steps.change { choice in
            Self.change(&choice, isInSong) {
                if exit {
                    $0.packExitTransition = nil
                    $0.exitTransition = kind
                } else {
                    $0.packEntryTransition = nil
                    $0.entryTransition = kind
                }
            }
        }
    }

    private func transitionMenu(_ title: String, exit: Bool) -> some View {
        let selected = Binding(get: { exit ? config.exitTransition : config.entryTransition }, set: { select($0, exit: exit) })
        return Picker(title, selection: selected) {
            let pack = exit ? config.packExitTransition : config.packEntryTransition
            Text(pack == nil ? "None" : "From Pack").tag(KaraokeWholeLineTransition?.none).disabled(pack != nil)
            ForEach(KaraokeWholeLineTransition.Group.allCases, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(group.kinds, id: \.self) { kind in Text(kind.title).tag(Optional.some(kind)) }
                }
            }
        }
        .fixedSize()
        .help(exit ? "How the whole line leaves the picture" : "How the whole line enters the picture")
    }

    private static func change(_ choice: inout KaraokeAnimationChoice, _ isInSong: Bool, _ make: (inout KaraokeLineTransitionConfig) -> Void) {
        var config = choice.animation.lineTransition ?? KaraokeLineTransitionConfig()
        make(&config)
        choice.animation.lineTransition = config
        if isInSong, choice.animation.choreography == nil { choice.animation.choreography = KaraokeLineChoreography(entrance: nil) }
    }

    private func picker<Value: Hashable>(
        _ name: String, _ options: [Value], _ part: WritableKeyPath<KaraokeLineTransitionConfig, Value>, help: String, title: @escaping (Value) -> String
    ) -> some View {
        AdaptiveOptionPicker(
            name, options: options,
            selection: steps.binding({ ($0.animation.lineTransition ?? .init())[keyPath: part] }, { choice, value in Self.change(&choice, isInSong) { $0[keyPath: part] = value } }), help: help, label: title
        )
        .fixedSize()
    }

    private func sliders(@ViewBuilder content: () -> some View) -> some View {
        Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs, content: content)
            .font(.caption)
            .controlSize(.small)
    }

    private func slider(_ name: String, _ value: Int, _ range: ClosedRange<Int>, help: String, _ part: WritableKeyPath<KaraokeLineTransitionConfig, Int>) -> some View {
        KaraokeSliderRow(
            name: name, title: Self.title, value: Double(value), range: Double(range.lowerBound)...Double(range.upperBound), help: help, format: .milliseconds(step: 10), steps: steps
        ) { value in Self.change(&steps.choice.wrappedValue, isInSong) { $0[keyPath: part] = Int(value) } }
    }
}

// MARK: - 19n Two texts that are sung together

/// What Romaji and Japanese, or any two lines of the same moment, do against each other.
struct KaraokePairedTrackEditor: View {
    static let title = "Paired Track Counter-FX"
    static let help = "What Romaji and Japanese do against each other while they are sung together"
    static let options: [KaraokeEffectBrowser.Option] = [.init("Swap the Colors", help), .init("Counter-Pan", help)]

    let steps: KaraokeChoiceSteps
    var isInSong = false

    var body: some View {
        let shown = config
        KaraokePictureToggle(
            title: "Swap the Colors", help: "The second text goes from the color of sung syllables to the one of those that come next, while the first one goes the other way",
            look: steps.look("Swap the Colors") { $0.animation.pairedTrackFX = KaraokePairedTrackFXConfig(opposingColorInversion: true, counterPanDeltaPx: shown.counterPanDeltaPx) },
            isOn: steps.binding({ ($0.animation.pairedTrackFX ?? Self.none).opposingColorInversion }, { choice, isOn in
                Self.change(&choice, isInSong) { $0.opposingColorInversion = isOn }
            })
        )
        Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
            KaraokeSliderRow(
                name: "Counter-Pan", title: Self.title, value: shown.counterPanDeltaPx, range: KaraokePairedTrackFXConfig.panRange,
                help: "How far the first text moves to the right and the second one to the left while they are sung", format: .amount(.pixels, step: 2), steps: steps
            ) { value in Self.change(&steps.choice.wrappedValue, isInSong) { $0 = KaraokePairedTrackFXConfig(opposingColorInversion: $0.opposingColorInversion, counterPanDeltaPx: value) } }
        }
        .font(.caption)
        .controlSize(.small)
        KaraokeSlotNote("Only two lines that are sung at the same time do this. A line that is alone stays as it is.")
    }

    private static let none = KaraokePairedTrackFXConfig(opposingColorInversion: false, counterPanDeltaPx: 0)
    private var config: KaraokePairedTrackFXConfig { steps.now.animation.pairedTrackFX ?? Self.none }

    private static func change(_ choice: inout KaraokeAnimationChoice, _ isInSong: Bool, _ make: (inout KaraokePairedTrackFXConfig) -> Void) {
        var config = choice.animation.pairedTrackFX ?? none
        make(&config)
        choice.animation.pairedTrackFX = config
        if isInSong, choice.animation.choreography == nil { choice.animation.choreography = KaraokeLineChoreography(entrance: nil) }
    }
}

/// The menu and the browser share a single choice step. Filtering never edits the line.
struct KaraokeTransitionChooser: View {
    typealias Kind = KaraokeWholeLineTransition

    enum GenreFilter: Hashable, Identifiable {
        case all, genre(Kind.Group)
        static let allCases = [.all] + Kind.Group.allCases.map(Self.genre)
        var id: Self { self }
        var title: String {
            switch self {
            case .all: "All Genres"
            case .genre(let group): group.rawValue
            }
        }
        var groups: [Kind.Group] {
            switch self {
            case .all: Kind.Group.allCases
            case .genre(let group): [group]
            }
        }
    }

    nonisolated static let entries: [KaraokeSearchEntry<Kind>] = KaraokeSearchCatalog.effects.compactMap { item in
        guard case .transition(let kind) = item.value else { return nil }
        return .init(id: item.id, title: item.title, subtitle: kind.group.rawValue, groupTitle: item.groupTitle,
                     themeBucket: item.themeBucket, keywords: item.keywords + [kind.help(isExit: false), kind.help(isExit: true)], value: kind)
    }
    /// 20n: the popover asks for it off the main thread, so the first letter of a search never waits for it.
    nonisolated static let searchIndex = KaraokeSearchIndex(entries)
    @concurrent nonisolated static func loadIndex() async -> KaraokeSearchIndex<KaraokeSearchEntry<Kind>> { searchIndex }

    static func filtered(query: String, genre: GenreFilter, in index: KaraokeSearchIndex<KaraokeSearchEntry<Kind>> = searchIndex) -> [Kind] {
        guard !KaraokeSearchEngine.tokens(query).isEmpty else { return genre.groups.flatMap(\.kinds) }
        return KaraokeSearchEngine.search(query: query, in: index).map(\.item.value)
    }

    let config: KaraokeLineTransitionConfig
    var colors: KaraokeColorPalette?
    let choose: (Kind, Bool) -> Void
    @State private var search = ""
    @State private var genre: GenreFilter = .all
    @State private var exit = false
    @State private var index: KaraokeSearchIndex<KaraokeSearchEntry<Kind>>?

    var body: some View {
        let searching = !KaraokeSearchEngine.tokens(search).isEmpty
        let matches = searching ? index.map { Self.filtered(query: search, genre: genre, in: $0) } : nil
        VStack(alignment: .leading, spacing: Space.sm) {
            Picker("Apply to", selection: $exit) {
                Text("Enters With").tag(false)
                Text("Leaves With").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Choose which end of the line to change")
            .padding(.horizontal, Space.lg)
            .padding(.top, Space.md)
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker("Genre", options: GenreFilter.allCases, selection: $genre, help: "Filter transitions by genre") { $0.title }
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(searching)
                KaraokeSearchBar(title: "Search Transitions", text: $search, count: matches?.count)
            }
            .padding(.horizontal, Space.lg)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xs) {
                    if let matches {
                        if matches.isEmpty { Label("No matching transitions", systemImage: "magnifyingglass").foregroundStyle(.secondary) }
                        ForEach(matches, id: \.self) { row($0, showsGenre: true) }
                    } else {
                        ForEach(genre.groups, id: \.self) { group in
                            Text(group.rawValue)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityAddTraits(.isHeader)
                                .padding(.top, Space.sm)
                            ForEach(group.kinds, id: \.self) { row($0, showsGenre: false) }
                        }
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.bottom, Space.lg)
            }
            .frame(height: LayoutMetric.karaokeCardsHeight)
        }
        .frame(width: LayoutMetric.sheetRegular)
        .task { index = await Self.loadIndex() }
    }

    private func row(_ kind: Kind, showsGenre: Bool) -> some View {
        let selected = kind == (exit ? config.exitTransition : config.entryTransition)
        return Button { choose(kind, exit) } label: {
            HStack(alignment: .top, spacing: Space.sm) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Palette.accent : .secondary)
                    .accessibilityHidden(true)
                KaraokeOptionPicture(look: KaraokeOptionLook(kind.title, exit ? .exit : .entrance, colors: colors) {
                    $0.animation.lineTransition = exit ? KaraokeLineTransitionConfig(exit: kind) : KaraokeLineTransitionConfig(entry: kind)
                })
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(kind.title).font(.callout)
                    if showsGenre { Text(kind.group.rawValue).font(.caption2).foregroundStyle(.secondary) }
                    Text(kind.help(isExit: exit)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(selected ? Surface.card : Color.clear, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(kind.help(isExit: exit))
    }
}
