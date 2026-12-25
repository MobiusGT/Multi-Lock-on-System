import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19g The slots

/// Every effect to switch on and mix, with its strength and speed: how the line comes and goes, how its syllables fill, what a sung
/// syllable does, the shapes around it, and (19h) the ones behind it.
struct KaraokeAnimationEffects: View {
    enum Slot: String, CaseIterable {
        case entrance = "Entrance", exit = "Exit", fill = "Fill", gradient = "Gradient", beat = "Beat", popReturn = "Pop & Return", glowOutline = "Glow Outline"
        case popOff = "Pop-Off & Fall", particles = "Particles", backdrop = "Backdrop"

        var help: String {
            switch self {
            case .entrance: "How the line comes in"
            case .exit: "How the line goes out"
            case .fill: "How a syllable takes on its color"
            case .gradient: "Two to five colors in place of one"
            case .beat: "What each syllable does while it is sung"
            case .popReturn: "How each sung syllable jumps up and comes back"
            case .glowOutline: "How each sung syllable loses its inside and keeps its glowing edges"
            case .popOff: "How the letters of each sung syllable fall away"
            case .particles: "Small shapes around each sung syllable"
            case .backdrop: "A shape behind each sung syllable"
            }
        }

        /// What an animation has in this slot.
        func used(in animation: KaraokeAnimation) -> [String] {
            switch self {
            case .entrance: KaraokeLineEffect.allCases.filter { animation.entrances[$0] != nil }.map(\.title)
            case .exit: KaraokeLineEffect.allCases.filter { animation.exits[$0] != nil }.map(\.title)
            case .fill: animation.fillEffect.map { [KaraokeFillMode(tag: .kf, effect: $0).title] } ?? []
            case .gradient: animation.gradient.map { ["\($0.mode.title), \($0.target.title)"] } ?? []
            case .beat: KaraokeBeatEffect.allCases.filter { animation.beats[$0] != nil }.map(\.title)
            case .popReturn: animation.popReturn.map { [$0.kind.title] } ?? []
            case .glowOutline: animation.glowOutline.map { [$0.kind.title] } ?? []
            case .popOff: animation.popOff.map { ["\($0.structure.title), \($0.physics.title)"] } ?? []
            case .particles: animation.particles.map { ["\($0.shape.title), \($0.path.title)"] } ?? []
            case .backdrop: animation.backdrop.map { [$0.variant.usesShape ? "\($0.shape.title), \($0.variant.title)" : $0.variant.title] } ?? []
            }
        }

        /// The ones to open for an animation. Without any effect, the first one shows how it works.
        static func inUse(by animation: KaraokeAnimation) -> Set<Slot> {
            let used = allCases.filter { !$0.used(in: animation).isEmpty }
            return used.isEmpty ? [.entrance] : Set(used)
        }
    }

    @Binding var choice: KaraokeAnimationChoice
    let settle: @MainActor (KaraokeAnimationChoice) -> Void
    @State private var open: Set<Slot>

    init(choice: Binding<KaraokeAnimationChoice>, open: Set<Slot> = [], settle: @escaping @MainActor (KaraokeAnimationChoice) -> Void) {
        _choice = choice
        self.settle = settle
        // Only where it starts. What someone opens or closes later stays with the view.
        _open = State(initialValue: open)
    }

    private var steps: KaraokeChoiceSteps { KaraokeChoiceSteps(choice: $choice, settle: settle) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            ForEach(Slot.allCases, id: \.self) { slot in
                let used = slot == .fill ? [choice.fillMode.title] : slot.used(in: choice.animation)
                FullRowDisclosure(
                    slot.rawValue, collapsedTitle: "\(slot.rawValue) · \(used.isEmpty ? "None" : used.joined(separator: ", "))", help: slot.help,
                    isExpanded: Binding(get: { open.contains(slot) }, set: { if $0 { open.insert(slot) } else { open.remove(slot) } })
                ) {
                    VStack(alignment: .leading, spacing: Space.sm) { rows(of: slot) }
                }
            }
        }
    }

    @ViewBuilder
    private func rows(of slot: Slot) -> some View {
        switch slot {
        case .entrance:
            ForEach(KaraokeLineEffect.allCases, id: \.self) { effect in
                KaraokeEffectRow(title: effect.title, help: effect.help(isExit: false), hasIntensity: effect.hasIntensity, amount: amount(\.entrances[effect]), steps: steps)
            }
        case .exit:
            ForEach(KaraokeLineEffect.allCases, id: \.self) { effect in
                KaraokeEffectRow(title: effect.title, help: effect.help(isExit: true), hasIntensity: effect.hasIntensity, amount: amount(\.exits[effect]), steps: steps)
            }
        case .fill: fill
        case .gradient: KaraokeGradientEditor(steps: steps)
        case .beat:
            ForEach(KaraokeBeatEffect.allCases, id: \.self) { effect in
                KaraokeEffectRow(title: effect.title, help: effect.help, hasIntensity: true, amount: amount(\.beats[effect]), steps: steps)
            }
        case .popReturn: KaraokeVariantEditor(slot: slot.rawValue, help: slot.help, title: \.title, explained: \.help, path: \.popReturn, steps: steps)
        case .glowOutline: KaraokeVariantEditor(slot: slot.rawValue, help: slot.help, title: \.title, explained: \.help, path: \.glowOutline, steps: steps)
        case .popOff: KaraokePopOffEditor(steps: steps)
        case .particles: particles
        case .backdrop: KaraokeBackdropEditor(steps: steps)
        }
    }

    // MARK: Fill

    @ViewBuilder
    private var fill: some View {
        Picker("Syllable Fill", selection: steps.binding(\.fillMode) { $0.fillMode = $1 }) {
            ForEach(KaraokeFillMode.allCases, id: \.self) { Text($0.title).help($0.help) }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        KaraokeSlotNote(choice.fillMode.help + ".")
    }

    // MARK: Particles

    @ViewBuilder
    private var particles: some View {
        let layer = choice.animation.particles
        AdaptiveOptionPicker(
            "Shape", options: [nil] + KaraokeParticleShape.allCases.map(Optional.some), selection: steps.binding({ $0.animation.particles?.shape }, Self.setShape),
            help: "The shape that flies around each syllable. All of them are drawn with \\p1, so the video needs no extra files"
        ) { $0?.title ?? "None" }
        .fixedSize()
        if let layer {
            AdaptiveOptionPicker(
                "Motion", options: KaraokeParticlePath.allCases,
                selection: steps.binding({ $0.animation.particles?.path ?? .syllableTrail }, { $0.animation.particles?.path = $1 }), help: layer.path.help
            ) { $0.title }
            .fixedSize()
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
                "A line has at most \(KaraokeParticleLayer.maxEventsPerLine) shapes and \(KaraokeAnimation.maxEventsPerLine) events in all, so a long one gets fewer on each syllable."
            )
        }
    }

    private static func setShape(_ choice: inout KaraokeAnimationChoice, _ shape: KaraokeParticleShape?) {
        guard let shape else { return choice.animation.particles = nil }
        let isNew = choice.animation.particles == nil
        if isNew { choice.animation.particles = KaraokeParticleLayer(shape: shape) } else { choice.animation.particles?.shape = shape }
        if isNew, let palette = choice.palette { choice.animation = palette.color(choice.animation) }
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
