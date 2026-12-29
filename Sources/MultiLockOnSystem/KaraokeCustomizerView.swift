import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20n-QA3 Horizontal Category Tabs → Visual Grid Galleries + Current Settings

/// Redesigned Customize workspace: horizontal category tabs open responsive visual grid galleries
/// (`LazyVGrid`) showing cached pictures/mini-animations, while the dedicated **Current Settings** tab
/// collects fine-tuning parameter controls strictly for active components on the current design.
struct KaraokeAnimationEffects: View {
    private typealias Browser = KaraokeEffectBrowser

    @Environment(AppModel.self) private var model
    private struct PackQuery: Equatable {
        let text: String
        let revision: Int
    }

    @Binding var choice: KaraokeAnimationChoice
    let browser: KaraokeEffectBrowser
    let settle: @MainActor (KaraokeAnimationChoice) -> Void

    private var steps: KaraokeChoiceSteps { KaraokeChoiceSteps(choice: $choice, settle: settle) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            // 20b
            if browser.warnsAboutPlayback {
                InlineBanner(
                    symbol: "exclamationmark.triangle.fill", title: "Heavy styling may stutter in video players", detail: Browser.playbackWarning(events: browser.events), tone: .warning,
                    actionTitle: "Dismiss", actionHelp: "Hide this warning until the app quits"
                ) { browser.hidesPlaybackWarning = true }
            }
            if browser.isSearching {
                searchResults
            } else {
                horizontalTabBar
                if browser.selectedTab == .currentSettings {
                    KaraokeCurrentSettingsTab(choice: $choice, browser: browser, steps: steps)
                } else if browser.selectedTab == .customStudio {
                    KaraokeCustomEffectStudioView(steps: steps, events: browser.events)
                } else {
                    if browser.selectedTab == .guideMovement {
                        KaraokePackButton(slot: .movement, steps: steps)
                    } else if browser.selectedTab == .guideTrail {
                        KaraokePackButton(slot: .trail, steps: steps)
                    }
                    KaraokeCustomizerGallery(
                        tab: browser.selectedTab,
                        choice: $choice,
                        browser: browser,
                        steps: steps
                    )
                }
            }
        }
        .task { await browser.prepare() }
        .task(id: PackQuery(text: browser.search, revision: model.subReviewTools.animations.packShelf.revision)) {
            await browser.searchPacks(model.subReviewTools.animations.packShelf)
        }
        .task(id: Browser.Styling(choice)) { await browser.count(Browser.Styling(choice)) }
    }

    // MARK: Horizontal Tab Bar

    private var horizontalTabBar: some View {
        let activeCount = Browser.activeComponents(in: choice).count
        return ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.xs) {
                    ForEach(Browser.Tab.allCases) { tab in
                        tabButton(tab, activeCount: activeCount)
                            .id(tab)
                    }
                }
                .padding(.vertical, 2)
            }
            .onChange(of: browser.selectedTab) { _, tab in
                withAnimation(.snappy(duration: 0.2)) {
                    proxy.scrollTo(tab, anchor: .center)
                }
            }
        }
    }

    private func tabButton(_ tab: Browser.Tab, activeCount: Int) -> some View {
        let isSelected = browser.selectedTab == tab
        let hasActive = Browser.hasActiveSelection(on: tab, in: choice)
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        return Button {
            browser.selectedTab = tab
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: tab.symbol)
                    .imageScale(.small)
                    .accessibilityHidden(true)
                Text(tab.rawValue)
                    .lineLimit(1)
                if tab == .currentSettings, activeCount > 0 {
                    Text("\(activeCount)")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .padding(.horizontal, Space.xs)
                        .padding(.vertical, 1)
                        .background(isSelected ? Palette.accent : Surface.hairline, in: Capsule())
                        .foregroundStyle(isSelected ? Color.white : .secondary)
                } else if tab != .currentSettings, hasActive {
                    Circle()
                        .fill(Palette.accent)
                        .frame(width: 6, height: 6) // grid: ok active status dot inside tab label
                        .accessibilityHidden(true)
                }
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(isSelected ? Palette.accentText : .secondary)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, Space.xs)
            .background(isSelected ? Palette.accentSoft : Surface.card, in: shape)
            .overlay { shape.strokeBorder(isSelected ? Palette.accent : Surface.hairline) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel(tab.rawValue)
        .accessibilityValue(tab == .currentSettings ? "\(activeCount) active" : (hasActive ? "Active" : ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(tab.help)
    }

    // MARK: Global Search Results

    @ViewBuilder
    private var searchResults: some View {
        if browser.results.isEmpty {
            Label("No matching effects", systemImage: "magnifyingglass").foregroundStyle(.secondary)
            Button("Clear Search") { browser.search = "" }
                .help("Show all tabs and effects")
        } else {
            let sections = Dictionary(grouping: browser.results, by: { $0.item.value.role })
            let roles = Browser.Role.allCases.sorted { (sections[$0]?.first?.score ?? 0) > (sections[$1]?.first?.score ?? 0) }
            LazyVStack(alignment: .leading, spacing: Space.sm) {
                ForEach(roles, id: \.self) { role in
                    if let matches = sections[role] {
                        title(role.rawValue)
                        ForEach(matches) { result in
                            resultRow(result.item)
                        }
                    }
                }
            }
        }
    }

    private func resultRow(_ entry: Browser.Entry) -> some View {
        let target = entry.value
        let detail = target.role == .entry ? entry.groupTitle : entry.subtitle
        // 21c: what the choice has already goes away with a click.
        let isOn = target.isOn(in: choice), isExit = target.hasExit && target.canClear(in: choice, exit: true)
        return HStack(spacing: Space.sm) {
            KaraokeChoiceButton(
                title: entry.title, value: target.hasExit ? "Entry" : detail, isOn: isOn,
                help: target.hasExit ? "Use for line entry" : target.apply == nil ? "Open \(entry.groupTitle)" : "Apply \(entry.title) and open its tab",
                resetTo: target.resetTo, clear: target.canClear(in: choice) ? { browser.clear(entry, steps: steps) } : nil
            ) { browser.select(entry, steps: steps) } label: {
                HStack(spacing: Space.sm) {
                    if let look = Browser.look(of: entry, colors: choice.palette) { KaraokeOptionPicture(look: look) }
                    Text(entry.title).multilineTextAlignment(.leading)
                    if detail != entry.title {
                        Text(detail).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if isOn { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.accent) }
                    if target.hasExit { Text("Entry").foregroundStyle(Palette.accentText) }
                    else if !isOn { Image(systemName: target.apply == nil ? "chevron.right" : "plus.circle").foregroundStyle(.secondary) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(target.addsRecipe && choice.animation.customRecipes.count >= KaraokeCustomEffectRecipe.maxRecipes)
            if target.hasExit {
                KaraokeChoiceButton(
                    title: "Exit with \(entry.title)", isOn: isExit, help: "Use for line exit", resetTo: target.resetTo,
                    clear: { browser.clear(entry, steps: steps, exit: true) }
                ) { browser.select(entry, steps: steps, exit: true) } label: {
                    if isExit { Label("Exit", systemImage: "checkmark") } else { Text("Exit") }
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.xs))
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    static func setShape(_ choice: inout KaraokeAnimationChoice, _ shape: KaraokeParticleShape) {
        choice.animation.particles?.shape = shape
        guard choice.animation.particles == nil else { return }
        choice.animation.particles = KaraokeParticleLayer(shape: shape)
        if let palette = choice.palette { choice.animation = palette.color(choice.animation) }
    }

    static func setBackdrop(_ choice: inout KaraokeAnimationChoice, _ variant: BackdropPopVariant) {
        choice.animation.backdrop?.variant = variant
        guard choice.animation.backdrop == nil else { return }
        choice.animation.backdrop = BehindSyllableBackdrop(variant: variant)
        if let palette = choice.palette { choice.animation = palette.color(choice.animation) }
    }
}

// MARK: - 20n-QA3 Dedicated "Current Settings" Tab

/// Shows fine-tuning parameter controls strictly for components currently active on `choice`,
/// grouped cleanly by component with atomic `⌘Z` reset/off buttons and quick tab jumps.
struct KaraokeCurrentSettingsTab: View {
    private typealias Browser = KaraokeEffectBrowser
    private typealias Component = Browser.ActiveComponent

    @Binding var choice: KaraokeAnimationChoice
    let browser: KaraokeEffectBrowser
    let steps: KaraokeChoiceSteps

    var body: some View {
        let active = Browser.activeComponents(in: choice)
        VStack(alignment: .leading, spacing: Space.sm) {
            if active.isEmpty {
                emptyState
            } else {
                ForEach(active) { component in
                    card(for: component)
                }
            }
        }
    }

    private var emptyState: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        return VStack(alignment: .leading, spacing: Space.sm) {
            Label("No active effects yet", systemImage: "slider.horizontal.3")
                .font(.callout.weight(.medium))
            Text("Pick any effect from the category gallery tabs above, and its sliders, colors, and options appear here.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            WrappingRow(spacing: Space.xs) {
                quickJump(.fillAndGradient)
                quickJump(.sungFX)
                quickJump(.transitions)
                quickJump(.particles)
                quickJump(.lineScene)
                quickJump(.customStudio)
            }
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay { shape.strokeBorder(Surface.hairline) }
    }

    private func quickJump(_ tab: Browser.Tab) -> some View {
        Button(tab.rawValue, systemImage: tab.symbol) { browser.selectedTab = tab }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .fixedSize()
    }

    @ViewBuilder
    private func card(for component: Component) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Text(component.rawValue)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let browseTab = browseTab(for: component) {
                    Button("Browse") { browser.selectedTab = browseTab }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .foregroundStyle(Palette.accentText)
                        .help("Open \(browseTab.rawValue) gallery")
                }
                if canClear(component) {
                    Button("Remove", systemImage: "xmark.circle") { clear(component) }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Turn off \(component.rawValue)")
                        .help("Turn off \(component.rawValue) (undo with ⌘Z)")
                }
            }
            content(for: component)
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay { shape.strokeBorder(Surface.hairline) }
    }

    @ViewBuilder
    private func content(for component: Component) -> some View {
        switch component {
        case .fillMode:
            HStack(spacing: Space.sm) {
                KaraokeOptionPicture(look: steps.look(choice.fillMode.title) { $0.selectFill(choice.fillMode) })
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.fillMode.title).font(.callout.weight(.medium))
                    KaraokeSlotNote(choice.fillMode.help + ".")
                }
            }
        case .gradient:
            KaraokeGradientEditor(steps: steps)
        case .guide:
            KaraokeIconRow(use: "the ball", icon: choice.animation.guideIcon, steps: steps, hasPartColors: true) { $0.animation.setGuideIcon($1) }
            KaraokeGuideMovementRow(steps: steps)
            KaraokeGuideMotionRow(steps: steps)
            KaraokeGuideContactRow(steps: steps)
            KaraokeGuideTrackRow(steps: steps)
            if choice.animation.guideMotion?.impact.isActive == true {
                Divider()
                KaraokeBounceImpactEditor(steps: steps)
            }
            if choice.animation.guideMotion?.flutterDrop != nil {
                Divider()
                KaraokeFlutterDropEditor(steps: steps)
            }
        case .glowOutline:
            KaraokeVariantEditor(slot: .glowOutline, title: \.title, explained: \.help, path: \.glowOutline, steps: steps)
        case .popReturn:
            KaraokeVariantEditor(slot: .popReturn, title: \.title, explained: \.help, path: \.popReturn, steps: steps)
        case .popOff:
            KaraokePopOffEditor(steps: steps)
        case .beats:
            ForEach(KaraokeBeatEffect.allCases.filter { choice.animation.beats[$0] != nil }, id: \.self) { effect in
                KaraokeEffectRow(
                    title: effect.title, help: effect.help, hasIntensity: true,
                    look: steps.look(effect.title) { $0.animation.beats[effect] = KaraokeEffectAmount() },
                    amount: amount(\.beats[effect]), steps: steps
                )
            }
        case .sungFX:
            ForEach(choice.animation.sungFX.map(\.kind), id: \.self) { kind in
                KaraokeSungFXRow(kind: kind, steps: steps)
            }
        case .signatures:
            ForEach(choice.animation.signatures.map(\.kind), id: \.self) { kind in
                KaraokeSignatureRow(kind: kind, steps: steps)
            }
        case .foodAnimalFX:
            ForEach(choice.animation.foodAnimalFX.map(\.kind), id: \.self) { kind in
                KaraokeFoodAnimalFXRow(kind: kind, steps: steps)
            }
        case .thematicFX:
            ForEach(choice.animation.thematicFX.map(\.kind), id: \.self) { kind in
                KaraokeThematicFXRow(kind: kind, steps: steps)
            }
        case .choreography:
            KaraokeChoreographyEditor(steps: steps)
        case .entrances:
            ForEach(KaraokeLineEffect.allCases.filter { choice.animation.entrances[$0] != nil }, id: \.self) { effect in
                KaraokeEffectRow(
                    title: effect.title, help: effect.help(isExit: false), hasIntensity: effect.hasIntensity,
                    look: steps.look(effect.title, .entrance) { $0.animation.entrances[effect] = KaraokeEffectAmount() },
                    amount: amount(\.entrances[effect]), steps: steps
                )
            }
        case .exits:
            ForEach(KaraokeLineEffect.allCases.filter { choice.animation.exits[$0] != nil }, id: \.self) { effect in
                KaraokeEffectRow(
                    title: effect.title, help: effect.help(isExit: true), hasIntensity: effect.hasIntensity,
                    look: steps.look(effect.title, .exit) { $0.animation.exits[effect] = KaraokeEffectAmount() },
                    amount: amount(\.exits[effect]), steps: steps
                )
            }
        case .lineTransition:
            KaraokeTransitionEditor(steps: steps)
        case .pairedTrackFX:
            KaraokePairedTrackEditor(steps: steps)
        case .particles:
            if let layer = choice.animation.particles {
                KaraokeSlotNote("\(layer.shape.title) · \(layer.path.title)")
                KaraokeIconRow(use: "the particles", icon: layer.icon, steps: steps) { $0.animation.particles?.icon = $1 }
                Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                    KaraokeSliderRow(
                        name: "Density", title: "Particles", value: layer.density, range: KaraokeParticleLayer.densityRange,
                        help: "How many shapes each syllable has: \(KaraokeParticleLayer.maxPerSyllable) at most", format: .percent, steps: steps
                    ) { choice.animation.particles?.density = $0 }
                    KaraokeSliderRow(
                        name: "Size", title: "Particles", value: layer.scale, range: KaraokeParticleLayer.scaleRange,
                        help: "How large the shapes are. They grow with the video", format: .times, steps: steps
                    ) { choice.animation.particles?.scale = $0 }
                }
                .font(.caption)
                .controlSize(.small)
                KaraokeSlotNote(
                    "A line has at most \(KaraokeAnimation.maxEventsPerLine.formatted()) events in all, and its effects share them, so a long one gets fewer on each syllable."
                )
            }
        case .backdrop:
            if let backdrop = choice.animation.backdrop {
                KaraokeSlotNote(backdrop.variant.help + ".")
                if backdrop.variant.usesShape {
                    KaraokeIconRow(use: "the shape behind each syllable", icon: backdrop.icon, steps: steps) { $0.animation.backdrop?.icon = $1 }
                }
                KaraokeBackdropEditor(steps: steps)
            }
        case .lineScene:
            KaraokeLineSceneRow(steps: steps)
        case .variation:
            KaraokeVariationRow(steps: steps)
        case .customRecipes:
            KaraokeSlotNote(choice.animation.customRecipes.map(\.name).joined(separator: " · "))
        case .audioReactive:
            KaraokeAudioReactiveEditor(steps: steps)
        }
    }

    private func browseTab(for component: Component) -> Browser.Tab? {
        switch component {
        case .fillMode, .gradient: .fillAndGradient
        case .guide: .guideIcon
        case .glowOutline, .popReturn, .popOff, .beats: .beatAndOutline
        case .sungFX: .sungFX
        case .signatures, .foodAnimalFX, .thematicFX: .signatureAndPacks
        case .choreography, .entrances, .exits: .entranceAndExit
        case .lineTransition: .transitions
        case .pairedTrackFX: .handoffs
        case .particles: .particles
        case .backdrop: .backdrop
        case .lineScene: .lineScene
        case .customRecipes: .customStudio
        case .variation, .audioReactive: .soundAndVariation
        }
    }

    private func canClear(_ component: Component) -> Bool { component != .variation }

    private func clear(_ component: Component) {
        steps.change { choice in
            switch component {
            case .fillMode: choice.selectFill(KaraokeAnimationChoice.defaultFill)
            case .guide: choice.animation.setGuideEnabled(false)
            case .gradient: choice.animation.gradient = nil
            case .glowOutline: choice.animation.glowOutline = nil
            case .popReturn: choice.animation.popReturn = nil
            case .popOff: choice.animation.popOff = nil
            case .beats: choice.animation.beats.removeAll()
            case .sungFX: choice.animation.clearSungFX()
            case .signatures: for kind in choice.animation.signatures.map(\.kind) { choice.animation[signature: kind] = nil }
            case .foodAnimalFX: for kind in choice.animation.foodAnimalFX.map(\.kind) { choice.animation[foodAnimal: kind] = nil }
            case .thematicFX: for kind in choice.animation.thematicFX.map(\.kind) { choice.animation[thematic: kind] = nil }
            case .choreography: choice.clearChoreography()
            case .entrances: choice.animation.entrances.removeAll()
            case .exits: choice.animation.exits.removeAll()
            case .lineTransition: choice.animation.lineTransition = nil
            case .pairedTrackFX: choice.animation.pairedTrackFX = nil
            case .particles: choice.animation.particles = nil
            case .backdrop: choice.animation.backdrop = nil
            case .lineScene: choice.animation.setScene(nil)
            case .variation: choice.animation.variation = nil
            case .audioReactive: choice.animation.audioReactive = nil
            case .customRecipes: choice.animation.customRecipes = []
            }
        }
    }

    private func amount(_ part: WritableKeyPath<KaraokeAnimation, KaraokeEffectAmount?>) -> Binding<KaraokeEffectAmount?> {
        Binding(get: { choice.animation[keyPath: part] }, set: { choice.animation[keyPath: part] = $0 })
    }
}

// MARK: - 19g The colors

/// Eight palettes, and five colors to mix by hand or pick from the video.
struct KaraokeThemeColors: View {
    /// Where the eyedropper starts.
    struct Video: Equatable {
        let title: String
        let url: URL
        let ms: Int
    }

    private enum Part: String, CaseIterable {
        case sung = "Sung", next = "Next", outline = "Outline", particle = "Shapes", accent = "Accent"

        var path: WritableKeyPath<KaraokeColorPalette, String> {
            switch self {
            case .sung: \.sungHex
            case .next: \.nextHex
            case .outline: \.outlineHex
            case .particle: \.particleHex
            case .accent: \.accentHex
            }
        }

        var help: String {
            switch self {
            case .sung: "Syllables that were sung"
            case .next: "Syllables that come next"
            case .outline: "The edge of every letter"
            case .particle: "The particles and the backdrop"
            case .accent: "Every other shape, and the glow of a style that has one"
            }
        }
    }

    @Environment(AppModel.self) private var model
    @Binding var choice: KaraokeAnimationChoice
    /// What the lines look like without a palette.
    let base: KaraokeColorPalette
    /// Nil without a video file.
    let video: Video?
    let settle: @MainActor (KaraokeAnimationChoice) -> Void
    /// While someone tries out shades. They are one change once the color rests.
    @State private var beforeShades: KaraokeAnimationChoice?
    @State private var picking: Part?
    @State private var request: VideoFrameColorPickerRequest?

    var body: some View {
        let shown = shown
        VStack(alignment: .leading, spacing: Space.sm) {
            WrappingRow(spacing: Space.xs) {
                KaraokePill(title: "Own Colors", isOn: choice.palette == nil, help: "Every line keeps the colors of its Karaoke Style") { paint(nil) }
                ForEach(KaraokeColorPalette.builtIn) { palette in
                    KaraokePaletteSwatch(palette: palette, isChosen: choice.palette?.looks(like: palette) == true) { paint(palette) }
                }
            }
            WrappingRow(spacing: Space.md) {
                ForEach(Part.allCases, id: \.self) { part in
                    HStack(spacing: Space.xs) {
                        ColorPicker(part.rawValue, selection: Binding(
                            get: { Self.color(shown[keyPath: part.path]) },
                            set: { shade(part, CharacterDialogueStyleOverride.hexString(from: ASSColor(cgColor: $0))) }
                        ), supportsOpacity: false)
                        .fixedSize()
                        .help(part.help)
                        PickFromVideoFrameButton(roleLabel: part.rawValue, isDisabled: video == nil, isActive: picking == part) { pick(part) }
                    }
                }
            }
            .font(.caption)
            .controlSize(.small)
        }
        .task(id: choice.palette) {
            guard beforeShades != nil else { return }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            settleShades()
        }
        .onDisappear(perform: settleShades)
        .sheet(item: $request, onDismiss: { picking = nil }) { request in
            VideoFrameColorPickerSheet(request: request) { sample in
                guard let picking else { return }
                let before = choice
                shade(picking, sample.srgbHex)
                beforeShades = nil
                settle(before)
            }
            .sheetCanvas()
        }
    }

    private var shown: KaraokeColorPalette { choice.palette ?? base }

    static func color(_ hex: String) -> CGColor { (CharacterDialogueStyleOverride.parseColor(hex) ?? .init(red: 255, green: 255, blue: 255)).cgColor }

    private func paint(_ palette: KaraokeColorPalette?) {
        let before = choice
        settleShades()
        choice.paint(palette, preset: model.subReviewTools.animations.preset(for: choice))
        if choice != before { settle(before) }
    }

    private func shade(_ part: Part, _ hex: String) {
        guard shown[keyPath: part.path].caseInsensitiveCompare(hex) != .orderedSame else { return }
        var palette = shown
        palette.name = "Custom"
        palette[keyPath: part.path] = hex
        if beforeShades == nil { beforeShades = choice }
        choice.paint(palette)
    }

    private func settleShades() {
        guard let before = beforeShades else { return }
        beforeShades = nil
        settle(before)
    }

    private func pick(_ part: Part) {
        guard let video else { return }
        picking = part
        request = VideoFrameColorPickerRequest(title: video.title, roleLabel: "\(part.rawValue)", videoURL: video.url, initialTimestampMs: video.ms)
    }
}

/// Three of the colors of a palette, side by side.
private struct KaraokePaletteSwatch: View {
    let palette: KaraokeColorPalette
    let isChosen: Bool
    let use: () -> Void

    var body: some View {
        Button(action: use) {
            HStack(spacing: 0) {
                stripe(palette.sungHex)
                stripe(palette.particleHex)
                stripe(palette.accentHex)
            }
            .frame(height: Space.md)
            .clipShape(Capsule())
            .overlay { Capsule().strokeBorder(Surface.hairline) }
            .padding(Space.xs)
            .overlay { Capsule().strokeBorder(isChosen ? Palette.accent : .clear, lineWidth: 2) }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(palette.name)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .help(palette.name)
    }

    private func stripe(_ hex: String) -> some View { Color(cgColor: KaraokeThemeColors.color(hex)).frame(width: Space.sm) }
}
