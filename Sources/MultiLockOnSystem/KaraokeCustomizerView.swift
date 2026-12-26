import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19g The slots

/// Every effect to switch on and mix, with its strength and speed: how the line comes and goes, how its syllables fill, what a sung
/// syllable does, the shapes around it, and (19h) the ones behind it. 19i: each part has its effects in categories, with a search. 19k: below them, what follows the sound.
struct KaraokeAnimationEffects: View {
    private typealias Browser = KaraokeEffectBrowser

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
                ForEach(browser.parts, id: \.self) { part in
                    let used = part.used(in: choice)
                    row(.part(part), title: part.rawValue, used: used, help: part.help, none: "None", look: Browser.look(of: part, in: choice), isDimmed: used.isEmpty) { rows(of: part) }
                }
                // 19q
                if choice.animation.canVary { KaraokeVariationRow(steps: steps) }
                if browser.showsSound {
                    row(
                        .sound, title: KaraokeAudioReactiveEditor.title, used: choice.animation.audioReactive.map { [$0.driver.title] } ?? [], help: KaraokeAudioReactiveEditor.help,
                        none: "Off", look: soundLook, isDimmed: choice.animation.audioReactive == nil
                    ) { KaraokeAudioReactiveEditor(steps: steps) }
                }
            }
        }
        .task { await browser.prepare() }
        .task(id: Browser.Styling(choice)) { await browser.count(Browser.Styling(choice)) }
    }

    /// Beats that are stronger from syllable to syllable, as they are with a sound.
    private var soundLook: KaraokeOptionLook {
        steps.look(KaraokeAudioReactiveEditor.title) {
            $0.animation.beats[.pop] = KaraokeEffectAmount(intensity: 1.5)
            $0.animation.audioReactive = choice.animation.audioReactive ?? KaraokeAudioReactiveConfig()
        }
    }

    @ViewBuilder
    private var searchResults: some View {
        if browser.results.isEmpty {
            Label("No matching effects", systemImage: "magnifyingglass").foregroundStyle(.secondary)
            Button("Clear Search") { browser.search = "" }
                .help("Show all slots and effects")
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
        return HStack(spacing: Space.sm) {
            Button { browser.select(entry, steps: steps) } label: {
                HStack(spacing: Space.sm) {
                    if let look = Browser.look(of: entry, colors: choice.palette) { KaraokeOptionPicture(look: look) }
                    Text(entry.title).multilineTextAlignment(.leading)
                    if detail != entry.title {
                        Text(detail).foregroundStyle(.secondary).font(.caption).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    if target.hasExit { Text("Entry").foregroundStyle(Palette.accentText) }
                    else { Image(systemName: target.apply == nil ? "chevron.right" : "plus.circle").foregroundStyle(.secondary) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(entry.title)
            .accessibilityValue(target.hasExit ? "Entry" : detail)
            .help(target.hasExit ? "Use for line entry" : target.apply == nil ? "Open \(entry.groupTitle)" : "Apply \(entry.title) and open its controls")
            if target.hasExit {
                Button("Exit") { browser.select(entry, steps: steps, exit: true) }
                    .controlSize(.small)
                    .accessibilityLabel("Exit with \(entry.title)")
                    .help("Use for line exit")
            }
        }
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
        .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.xs))
    }

    /// Closed, it says what is chosen in it.
    private func row(
        _ row: Browser.Row, title: String, used: [String], help: String, none: String? = nil, look: KaraokeOptionLook, isDimmed: Bool, @ViewBuilder content: () -> some View
    ) -> some View {
        let shown = used.isEmpty ? none : used.joined(separator: ", ")
        return FullRowDisclosure(
            title, collapsedTitle: shown.map { "\(title) · \($0)" }, help: help,
            isExpanded: Binding(get: { browser.isOpen(row) }, set: { browser.set(row, isOpen: $0, for: choice) }),
            accessory: AnyView(KaraokeOptionPicture(look: look, isDimmed: isDimmed, width: LayoutMetric.karaokeGroupPictureWidth))
        ) {
            VStack(alignment: .leading, spacing: Space.sm, content: content)
        }
        .modifier(KaraokeJumpAnchor(id: row))
    }

    @ViewBuilder
    private func rows(of part: Browser.Part) -> some View {
        switch part {
        case .choreography: KaraokeChoreographyEditor(steps: steps)
        case .transition: KaraokeTransitionEditor(steps: steps)
        case .paired: KaraokePairedTrackEditor(steps: steps)
        case .entrance, .exit, .fill, .beat, .signature, .foodAnimal, .thematic: groups(browser.groups(of: part), of: part)
        case .particles: particles
        case .backdrop: backdrop
        case .scene: KaraokeLineSceneRow(steps: steps)
        // 20j
        case .sung:
            KaraokeSungFXBar(steps: steps)
            groups(browser.groups(of: part), of: part)
        }
    }

    private func groups(_ groups: [Browser.Group], of part: Browser.Part) -> some View {
        ForEach(groups, id: \.self) { group in
            let used = group.used(in: choice)
            row(
                .group(group), title: group.title, used: used, help: "Show the effects of \(group.title)", look: Browser.look(of: group, of: part, in: choice), isDimmed: used.isEmpty
            ) { options(of: group, in: part) }
        }
    }

    // MARK: One category

    @ViewBuilder
    private func options(of group: Browser.Group, in part: Browser.Part) -> some View {
        switch group {
        case .entrance(let category): lineEffects(category, group, part, isExit: false, \.entrances)
        case .exit(let category): lineEffects(category, group, part, isExit: true, \.exits)
        case .fill(let category):
            pills(category.modes, in: group, of: part, title: \.title, help: \.help, chosen: choice.fillMode) { choice, mode in
                choice.selectFill(mode)
            }
            if choice.fillMode.category == category { KaraokeSlotNote(choice.fillMode.help + ".") }
            // 19j / 19q / 19w
            if choice.fillMode == .bouncingBallGuide, choice.fillMode.category == category {
                KaraokeIconRow(use: "the ball", icon: choice.animation.guideIcon, steps: steps, hasPartColors: true) { $0.animation.setGuideIcon($1) }
                KaraokeGuideMovementRow(steps: steps)
                KaraokeGuideMotionRow(steps: steps)
                KaraokeGuideContactRow(steps: steps)
                KaraokeGuideTrackRow(steps: steps)
                // 19r
                let motion = choice.animation.guideMotion ?? .plain
                row(.bounceImpact, title: KaraokeBounceImpactEditor.title, used: motion.impact.isActive ? [motion.impact.kind.title] : [], help: KaraokeBounceImpactEditor.help, none: "None", look: KaraokeBounceImpactEditor.look(motion.impact.isActive ? motion.impact.kind : .miniFireball, steps), isDimmed: !motion.impact.isActive) {
                    KaraokeBounceImpactEditor(steps: steps)
                }
                row(.flutterDrop, title: KaraokeFlutterDropEditor.title, used: motion.flutterDrop.map { [$0.flight.title] } ?? [], help: KaraokeFlutterDropEditor.help, none: "Off", look: KaraokeFlutterDropEditor.look(motion.flutterDrop ?? KaraokeFlutterDrop(), steps), isDimmed: motion.flutterDrop == nil) {
                    KaraokeFlutterDropEditor(steps: steps)
                }
            }
            if category == .gradients { KaraokeGradientEditor(steps: steps) }
        case .beat(let category):
            switch category {
            case .popReturn: KaraokeVariantEditor(slot: .popReturn, title: \.title, explained: \.help, path: \.popReturn, steps: steps)
            case .glowOutline: KaraokeVariantEditor(slot: .glowOutline, title: \.title, explained: \.help, path: \.glowOutline, steps: steps)
            case .popOff: KaraokePopOffEditor(steps: steps)
            case .kinetic, .color: EmptyView()
            }
            ForEach(category.beats.filter { browser.finds(.init($0.title, $0.help), in: group, of: part) }, id: \.self) { effect in
                KaraokeEffectRow(
                    title: effect.title, help: effect.help, hasIntensity: true, look: steps.look(effect.title) { $0.animation.beats[effect] = KaraokeEffectAmount() },
                    amount: amount(\.beats[effect]), steps: steps
                )
            }
        case .shape(let category):
            pills(category.shapes, in: group, of: part, title: \.title, help: { "Fly a shape around each syllable: \($0.title)" }, chosen: choice.animation.particles?.shape, set: Self.setShape)
        case .path(let category):
            pills(category.paths, in: group, of: part, title: \.title, help: \.help, chosen: choice.animation.particles?.path) {
                if $0.animation.particles == nil { Self.setShape(&$0, choice.animation.particles?.shape ?? .sparkle) }
                $0.animation.particles?.path = $1
            }
            if let path = choice.animation.particles?.path, path.category == category { KaraokeSlotNote(path.help + ".") }
        case .backdrop(let category):
            pills(category.variants, in: group, of: part, title: \.title, help: \.help, chosen: choice.animation.backdrop?.variant, set: Self.setBackdrop)
            if let variant = choice.animation.backdrop?.variant, variant.category == category { KaraokeSlotNote(variant.help + ".") }
        // 19n
        case .signature(let category):
            if category == .iconic {
                KaraokeSlotNote("Choose an effect to see its controls. Beam sweeps and other transitions are under Line Entry, Exit & Handoff.")
            }
            if category == .creative {
                KaraokeSlotNote("Elemental Force has eight elements with four styles each. Floating balloons, cards and curtains for a whole line are under Line Entry, Exit & Handoff.")
            }
            ForEach(category.kinds.filter { browser.finds($0.searchOption, in: group, of: part) }, id: \.self) { KaraokeSignatureRow(kind: $0, steps: steps) }
        // 19w
        case .foodAnimal(let category):
            ForEach(category.kinds.filter { browser.finds(.init($0.title, $0.help), in: group, of: part) }, id: \.self) { KaraokeFoodAnimalFXRow(kind: $0, steps: steps) }
        // 19x
        case .thematic(let category):
            ForEach(category.kinds.filter { browser.finds(.init($0.title, $0.help), in: group, of: part) }, id: \.self) { KaraokeThematicFXRow(kind: $0, steps: steps) }
        // 20j
        case .sung(let family):
            ForEach(family.kinds.filter { browser.finds(.init($0.title, $0.help), in: group, of: part) }, id: \.self) { KaraokeSungFXRow(kind: $0, steps: steps) }
        }
    }

    private func lineEffects(
        _ category: KaraokeLineEffectCategory, _ group: Browser.Group, _ part: Browser.Part, isExit: Bool,
        _ side: WritableKeyPath<KaraokeAnimation, [KaraokeLineEffect: KaraokeEffectAmount]>
    ) -> some View {
        ForEach(category.effects.filter { browser.finds(.init($0.title, $0.help(isExit: isExit)), in: group, of: part) }, id: \.self) { effect in
            KaraokeEffectRow(
                title: effect.title, help: effect.help(isExit: isExit), hasIntensity: effect.hasIntensity,
                look: steps.look(effect.title, isExit ? .exit : .entrance) { $0.animation[keyPath: side][effect] = KaraokeEffectAmount() },
                amount: amount(side.appending(path: \.[effect])), steps: steps
            )
        }
    }

    /// One of several ways, over all categories of the part.
    private func pills<Kind: Hashable>(
        _ kinds: [Kind], in group: Browser.Group, of part: Browser.Part, title: (Kind) -> String, help: (Kind) -> String, chosen: Kind?,
        set: @escaping (inout KaraokeAnimationChoice, Kind) -> Void
    ) -> some View {
        let shown = kinds.map { (kind: $0, option: Browser.Option(title($0), help($0))) }.filter { browser.finds($0.option, in: group, of: part) }
        return WrappingRow(spacing: Space.xs) {
            ForEach(shown, id: \.kind) { kind, option in
                KaraokePicturePill(title: option.title, isOn: kind == chosen, help: option.help, look: steps.look(option.title) { set(&$0, kind) }) { steps.change { set(&$0, kind) } }
            }
        }
    }

    // MARK: Particles

    @ViewBuilder
    private var particles: some View {
        let layer = choice.animation.particles, shown = browser.groups(of: .particles)
        let shapes = shown.filter { if case .shape = $0 { true } else { false } }, paths = shown.filter { if case .path = $0 { true } else { false } }
        KaraokePictureToggle(
            title: "Shapes Around Sung Syllables", help: "All of them are drawn with \\p1, so the video needs no extra files", look: Browser.look(of: .particles, in: choice),
            isOn: steps.binding({ $0.animation.particles != nil }, { choice, isOn in
                if isOn { Self.setShape(&choice, .sparkle) } else { choice.animation.particles = nil }
            })
        )
        if !shapes.isEmpty { title("Shape") }
        groups(shapes, of: .particles)
        if let layer {
            KaraokeIconRow(use: "the particles", icon: layer.icon, steps: steps) { $0.animation.particles?.icon = $1 }
            if !paths.isEmpty { title("Motion") }
            groups(paths, of: .particles)
            Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                KaraokeSliderRow(
                    name: "Density", title: "Particles", value: layer.density, range: KaraokeParticleLayer.densityRange,
                    help: "How many shapes each syllable has: \(KaraokeParticleLayer.maxPerSyllable) at most", format: .percent, steps: steps
                ) { choice.animation.particles?.density = $0 }
                KaraokeSliderRow(
                    name: "Size", title: "Particles", value: layer.scale, range: KaraokeParticleLayer.scaleRange, help: "How large the shapes are. They grow with the video",
                    format: .times, steps: steps
                ) { choice.animation.particles?.scale = $0 }
            }
            .font(.caption)
            .controlSize(.small)
            KaraokeSlotNote(
                "A line has at most \(KaraokeAnimation.maxEventsPerLine.formatted()) events in all, and its effects share them, so a long one gets fewer on each syllable."
            )
        }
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

    // MARK: 19h Backdrop

    @ViewBuilder
    private var backdrop: some View {
        KaraokePictureToggle(
            title: "A Shape Behind Sung Syllables", help: "It is drawn with \\p1 below the text, so the video needs no extra files", look: Browser.look(of: .backdrop, in: choice),
            isOn: steps.binding({ $0.animation.backdrop != nil }, { choice, isOn in
                if isOn { Self.setBackdrop(&choice, BehindSyllableBackdrop().variant) } else { choice.animation.backdrop = nil }
            })
        )
        groups(browser.groups(of: .backdrop), of: .backdrop)
        if let backdrop = choice.animation.backdrop, backdrop.variant.usesShape {
            KaraokeIconRow(use: "the shape behind each syllable", icon: backdrop.icon, steps: steps) { $0.animation.backdrop?.icon = $1 }
        }
        KaraokeBackdropEditor(steps: steps)
    }

    static func setBackdrop(_ choice: inout KaraokeAnimationChoice, _ variant: BackdropPopVariant) {
        choice.animation.backdrop?.variant = variant
        guard choice.animation.backdrop == nil else { return }
        choice.animation.backdrop = BehindSyllableBackdrop(variant: variant)
        if let palette = choice.palette { choice.animation = palette.color(choice.animation) }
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
    /// Before the eyedropper opens. It has a player of its own.
    var willPick: @MainActor () -> Void = {}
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
        willPick()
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
