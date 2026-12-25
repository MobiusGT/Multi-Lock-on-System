import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19g The four slots

/// Every effect to switch on and mix, with its strength and speed: how the line comes and goes, how its syllables fill, what a sung
/// syllable does, and the shapes around it.
struct KaraokeAnimationEffects: View {
    enum Slot: String, CaseIterable { case entrance = "Entrance", exit = "Exit", fill = "Fill", beat = "Beat", particles = "Particles" }

    @Binding var choice: KaraokeAnimationChoice
    let settle: @MainActor (KaraokeAnimationChoice) -> Void
    @State private var open: Set<Slot>

    init(choice: Binding<KaraokeAnimationChoice>, open: Set<Slot> = [], settle: @escaping @MainActor (KaraokeAnimationChoice) -> Void) {
        _choice = choice
        self.settle = settle
        // Only where it starts. What someone opens or closes later stays with the view.
        _open = State(initialValue: open)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            slot(.entrance, KaraokeLineEffect.allCases.filter { choice.animation.entrances[$0] != nil }.map(\.title), help: "How the line comes in") {
                ForEach(KaraokeLineEffect.allCases, id: \.self) { effect in
                    KaraokeEffectRow(
                        title: effect.title, help: effect.help(isExit: false), hasIntensity: effect.hasIntensity,
                        amount: amount(\.entrances[effect]), begin: begin, settle: settle
                    )
                }
            }
            slot(.exit, KaraokeLineEffect.allCases.filter { choice.animation.exits[$0] != nil }.map(\.title), help: "How the line goes out") {
                ForEach(KaraokeLineEffect.allCases, id: \.self) { effect in
                    KaraokeEffectRow(
                        title: effect.title, help: effect.help(isExit: true), hasIntensity: effect.hasIntensity,
                        amount: amount(\.exits[effect]), begin: begin, settle: settle
                    )
                }
            }
            slot(.fill, [choice.fillMode.title], help: "How a syllable takes on its color") { fill }
            slot(.beat, KaraokeBeatEffect.allCases.filter { choice.animation.beats[$0] != nil }.map(\.title), help: "What each syllable does while it is sung") {
                ForEach(KaraokeBeatEffect.allCases, id: \.self) { effect in
                    KaraokeEffectRow(
                        title: effect.title, help: effect.help, hasIntensity: true, amount: amount(\.beats[effect]), begin: begin, settle: settle
                    )
                }
            }
            slot(.particles, choice.animation.particles.map { [$0.shape.title] } ?? [], help: "Small shapes around each sung syllable") { particles }
        }
    }

    private func slot(_ slot: Slot, _ used: [String], help: String, @ViewBuilder _ rows: () -> some View) -> some View {
        FullRowDisclosure(
            slot.rawValue, collapsedTitle: "\(slot.rawValue) · \(used.isEmpty ? "None" : used.joined(separator: ", "))", help: help,
            isExpanded: Binding(get: { open.contains(slot) }, set: { if $0 { open.insert(slot) } else { open.remove(slot) } })
        ) {
            VStack(alignment: .leading, spacing: Space.sm, content: rows)
        }
    }

    // MARK: Fill

    @ViewBuilder
    private var fill: some View {
        Picker("Syllable Fill", selection: Binding(get: { choice.fillMode }, set: { set(\.fillMode, $0) })) {
            ForEach(KaraokeFillMode.allCases, id: \.self) { Text($0.title).help($0.help) }
        }
        .pickerStyle(.radioGroup)
        .labelsHidden()
        note(choice.fillMode.help + ".")
    }

    // MARK: Particles

    @ViewBuilder
    private var particles: some View {
        let layer = choice.animation.particles
        AdaptiveOptionPicker(
            "Shape", options: [nil] + KaraokeParticleShape.allCases.map(Optional.some), selection: Binding(get: { layer?.shape }, set: setShape),
            help: "The shape that flies around each syllable. All of them are drawn with \\p1, so the video needs no extra files"
        ) { $0?.title ?? "None" }
        .fixedSize()
        if let layer {
            AdaptiveOptionPicker(
                "Motion", options: KaraokeParticlePath.allCases,
                selection: Binding(get: { layer.path }, set: { path in change { $0.animation.particles?.path = path } }), help: layer.path.help
            ) { $0.title }
            .fixedSize()
            Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                KaraokeSliderRow(
                    name: "Density", title: "Particles", value: layer.density, range: KaraokeParticleLayer.densityRange,
                    help: "How many shapes each syllable has: \(KaraokeParticleLayer.maxPerSyllable) at most", format: .percent,
                    set: { choice.animation.particles?.density = $0 }, begin: begin, settle: settle
                )
                KaraokeSliderRow(
                    name: "Size", title: "Particles", value: layer.scale, range: KaraokeParticleLayer.scaleRange, help: "How large the shapes are. They grow with the video",
                    format: .times, set: { choice.animation.particles?.scale = $0 }, begin: begin, settle: settle
                )
            }
            .font(.caption)
            .controlSize(.small)
            note("A line has at most \(KaraokeParticleLayer.maxEventsPerLine) shapes, so a long one gets fewer on each syllable.")
        }
    }

    private func setShape(_ shape: KaraokeParticleShape?) {
        change { choice in
            guard let shape else { return choice.animation.particles = nil }
            if choice.animation.particles == nil {
                choice.animation.particles = KaraokeParticleLayer(shape: shape)
                if let palette = choice.palette { choice.animation = palette.color(choice.animation) }
            } else {
                choice.animation.particles?.shape = shape
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Changes

    private func begin() -> KaraokeAnimationChoice { choice }

    private func set<Value>(_ part: WritableKeyPath<KaraokeAnimationChoice, Value>, _ value: Value) { change { $0[keyPath: part] = value } }

    private func change(_ make: (inout KaraokeAnimationChoice) -> Void) {
        let before = choice
        var new = before
        make(&new)
        guard new != before else { return }
        choice = new
        settle(before)
    }

    private func amount(_ part: WritableKeyPath<KaraokeAnimation, KaraokeEffectAmount?>) -> Binding<KaraokeEffectAmount?> {
        Binding(get: { choice.animation[keyPath: part] }, set: { choice.animation[keyPath: part] = $0 })
    }
}

/// One effect: a checkbox, and its sliders while it is on.
private struct KaraokeEffectRow: View {
    let title: String
    let help: String
    let hasIntensity: Bool
    @Binding var amount: KaraokeEffectAmount?
    /// What there is before a change.
    let begin: @MainActor () -> KaraokeAnimationChoice
    let settle: @MainActor (KaraokeAnimationChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Toggle(title, isOn: Binding(get: { amount != nil }, set: { isOn in
                let before = begin()
                amount = isOn ? KaraokeEffectAmount() : nil
                settle(before)
            }))
            .toggleStyle(.checkbox)
            .help(help)
            if let shown = amount {
                Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                    if hasIntensity {
                        KaraokeSliderRow(
                            name: "Intensity", title: title, value: shown.intensity, range: KaraokeEffectAmount.intensityRange, help: "How strong \(title) is",
                            format: .percent, set: { amount?.intensity = $0 }, begin: begin, settle: settle
                        )
                    }
                    KaraokeSliderRow(
                        name: "Speed", title: title, value: shown.speed, range: KaraokeEffectAmount.speedRange, help: "How fast \(title) is",
                        format: .times, set: { amount?.speed = $0 }, begin: begin, settle: settle
                    )
                }
                .font(.caption)
                .controlSize(.small)
                .padding(.leading, Space.xl)
            }
        }
    }
}

/// A slider with its name and value, for a `Grid`. All of a drag is one change.
private struct KaraokeSliderRow: View {
    enum Format {
        case percent, times

        func text(_ value: Double) -> String {
            switch self {
            case .percent: value.formatted(.percent.precision(.fractionLength(0)))
            case .times: "\(value.formatted(.number.precision(.fractionLength(0...2))))×"
            }
        }
    }

    let name: String
    /// Of what the slider belongs to.
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let help: String
    let format: Format
    let set: @MainActor (Double) -> Void
    let begin: @MainActor () -> KaraokeAnimationChoice
    let settle: @MainActor (KaraokeAnimationChoice) -> Void
    @State private var beforeDrag: KaraokeAnimationChoice?

    var body: some View {
        GridRow {
            Text(name)
                .foregroundStyle(.secondary)
                // The same for one slider and for two, so all of them start in one line.
                .frame(minWidth: Space.section + Space.xl, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: Binding(get: { value }, set: { new in
                // Steps of 5 %, without the marks that a slider with steps has.
                let rounded = (new * 20).rounded() / 20
                guard rounded != value else { return }
                let before = begin()
                set(rounded)
                if beforeDrag == nil { settle(before) }
            }), in: range) { isDragging in
                if isDragging {
                    beforeDrag = begin()
                } else if let before = beforeDrag {
                    beforeDrag = nil
                    settle(before)
                }
            }
            .accessibilityLabel("\(title) \(name)")
            .accessibilityValue(format.text(value))
            .help(help)
            Text(format.text(value))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
                .frame(minWidth: LayoutMetric.classicNumberWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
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
            case .particle: "The particles"
            case .accent: "Every other particle, and the glow of a style that has one"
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
                Button("Own Colors") { paint(nil) }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(choice.palette == nil ? Palette.accentText : .secondary)
                    .padding(.horizontal, Space.sm)
                    .frame(height: Space.xl)
                    .background(choice.palette == nil ? Palette.accentSoft : Surface.card, in: Capsule())
                    .overlay { Capsule().strokeBorder(choice.palette == nil ? Palette.accent : Surface.hairline) }
                    .accessibilityAddTraits(choice.palette == nil ? .isSelected : [])
                    .help("Every line keeps the colors of its Karaoke Style")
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
