import MultiLockOnSystemKit
import SwiftUI

/// A native menu keeps the section headings and keyboard navigation together.
struct KaraokeGuideMovementRow: View {
    let steps: KaraokeChoiceSteps

    var selection: Binding<KaraokeGuideMovement> {
        steps.binding({ $0.animation.guideMotion?.movement ?? .classicHop }, { $0.animation.setGuide(\.movement, $1) })
    }

    var body: some View {
        Picker("Guide Movement", selection: selection) {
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
        .help(selection.wrappedValue.help)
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

// MARK: - 19w Bounce guide line track & trail controls

/// Picker and color/opacity/width controls for the 15 optional bounce guide line tracks. Each change is one `⌘Z` step.
struct KaraokeGuideTrackRow: View {
    let steps: KaraokeChoiceSteps

    var body: some View {
        let motion = steps.now.animation.guideMotion ?? .plain
        let active = motion.trackKind.isActive
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                AdaptiveOptionPicker(
                    "Guide Track",
                    options: KaraokeGuideTrackKind.allCases,
                    selection: steps.binding({ $0.animation.guideMotion?.trackKind ?? .none }, { $0.animation.setGuideTrack($1) }),
                    help: "Optional line track or trail following the guide’s movement"
                ) { kind in
                    if let category = kind.category { "\(category.title) · \(kind.title)" } else { kind.title }
                }
                .fixedSize()
                InfoPopoverButton(
                    title: "Bounce Guide Tracks",
                    message: "15 optional libass-safe vector tracks that follow the guide’s movement and syllable contact points, always within the event limit of a line."
                )
            }
            if active {
                KaraokeSlotNote(motion.trackKind.help + ".")
                Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                    KaraokeSliderRow(
                        name: "Track Width", title: "Guide Track", value: motion.trackWidthPx, range: KaraokeGuideMotion.trackWidthRange,
                        help: "Stroke width of the guide track in pixels of a 720p video", format: .amount(.pixels, step: 0.5), steps: steps
                    ) { steps.choice.wrappedValue.animation.setGuide(\.trackWidthPx, $0) }
                    KaraokeSliderRow(
                        name: "Track Opacity", title: "Guide Track", value: motion.trackOpacity, range: KaraokeGuideMotion.trackOpacityRange,
                        help: "Visibility of the guide track behind the bouncing guide", format: .percent, steps: steps
                    ) { steps.choice.wrappedValue.animation.setGuide(\.trackOpacity, $0) }
                }
                .font(.caption)
                WrappingRow(spacing: Space.sm) {
                    HStack(spacing: Space.xs) {
                        Text("Track Color")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        KaraokeShadeWell(
                            title: "Guide Track Color",
                            help: motion.trackColorHex.isEmpty ? "Follows the track palette or line color. Pick a custom color" : "Custom color for the guide track",
                            hex: motion.trackColorHex.isEmpty ? (steps.now.palette?.sungHex ?? "#5EC8FF") : motion.trackColorHex,
                            steps: steps
                        ) { steps.choice.wrappedValue.animation.setGuide(\.trackColorHex, $0) }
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

// MARK: - 19w Food & Animal Karaoke / Impact FX row

/// Toggle and intensity/density/color controls for one of the 13 Food & Animal impact FX. Each change is one `⌘Z` step.
struct KaraokeFoodAnimalFXRow: View {
    let kind: KaraokeFoodAnimalFXKind
    let steps: KaraokeChoiceSteps

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Toggle(
                kind.title,
                isOn: steps.binding({ $0.animation[foodAnimal: kind] != nil }, { $0.animation[foodAnimal: kind] = $1 ? KaraokeFoodAnimalFX(kind) : nil })
            )
            .toggleStyle(.checkbox)
            .help(kind.help)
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
            Toggle(
                kind.title,
                isOn: steps.binding({ $0.animation[thematic: kind] != nil }, { $0.animation[thematic: kind] = $1 ? KaraokeThematicFX(kind) : nil })
            )
            .toggleStyle(.checkbox)
            .help(kind.help)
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
