import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19h The gradient of a line

/// Twelve palettes, two to five colors to mix, what they color, and which way they run. 19n: also backward, flowing, and with the letters.
struct KaraokeGradientEditor: View {
    let steps: KaraokeChoiceSteps

    var body: some View {
        let gradient = steps.now.animation.gradient
        WrappingRow(spacing: Space.xs) {
            KaraokePill(title: "No Gradient", isOn: gradient == nil, help: "Sung syllables have one color") { steps.change { $0.animation.gradient = nil } }
            ForEach(KaraokeGradientPalette.builtIn) { palette in
                KaraokeGradientSwatch(palette: palette, isChosen: gradient?.stops == palette.stops) { use(palette) }
            }
        }
        if let gradient {
            stops(gradient.stops, of: "Color", \.stops)
            let direction = steps.binding({ $0.animation.gradient?.mode ?? .vertical }, { $0.animation.gradient?.mode = $1 })
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker("Direction", options: GradientMode.allCases, selection: direction, help: gradient.mode.help(isReversed: gradient.isReversed)) {
                    $0.title(isReversed: gradient.isReversed)
                }
                .fixedSize()
                KaraokePictureWell(
                    title: "Direction", options: GradientMode.allCases, selection: direction, example: gradient.mode, name: { $0.title(isReversed: gradient.isReversed) },
                    help: { $0.help(isReversed: gradient.isReversed) }
                ) { mode in
                    steps.look(mode.title) {
                        $0.animation.gradient = gradient
                        $0.animation.gradient?.mode = mode
                    }
                }
            }
            Button("Flip Direction", systemImage: gradient.mode.flipSymbol) { steps.change { $0.animation.gradient?.flip() } }
                .controlSize(.small)
                .accessibilityValue(gradient.mode.title(isReversed: gradient.isReversed))
                .help("Put the first color where the last one is")
            KaraokeSlotNote(gradient.mode.help(isReversed: gradient.isReversed) + ".")
            let target = steps.binding({ $0.animation.gradient?.target ?? .fill }, { $0.animation.gradient?.target = $1 })
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker("Applies To", options: GradientTarget.allCases, selection: target, help: gradient.target.help) { $0.title }
                    .fixedSize()
                KaraokePictureWell(title: "Applies To", options: GradientTarget.allCases, selection: target, example: gradient.target, name: \.title, help: \.help) { target in
                    steps.look(target.title) {
                        $0.animation.gradient = gradient
                        $0.animation.gradient?.target = target
                    }
                }
            }
            motion(gradient)
            if gradient.mode == .vertical {
                Toggle("Ultra", isOn: steps.binding({ $0.animation.gradient?.isUltra == true }, { $0.animation.gradient?.isUltra = $1 }))
                    .toggleStyle(.checkbox)
                    .help("\(KaraokeGradientConfig.ultraBandCount) bands instead of \(KaraokeGradientConfig.bandCount). Smoother, with more events for each line")
            }
            if gradient.target == .both {
                Toggle("Own Colors for the Outline", isOn: steps.binding({ $0.animation.gradient?.outlineStops.isEmpty == false }, { choice, isOn in
                    let own = isOn ? choice.animation.gradient?.stops ?? [] : []
                    choice.animation.gradient?.outlineStops = own
                }))
                .toggleStyle(.checkbox)
                .help("Off gives the outline the same colors as the letters")
                if !gradient.outlineStops.isEmpty { stops(gradient.outlineStops, of: "Outline Color", \.outlineStops) }
            }
        }
    }

    // MARK: 19n Movement

    @ViewBuilder
    private func motion(_ gradient: KaraokeGradientConfig) -> some View {
        WrappingRow(spacing: Space.md) {
            KaraokePictureToggle(
                title: "Flowing Colors", help: "The colors run through the letters, from the first one to the last one and back",
                look: steps.look("Flowing Colors") {
                    $0.animation.gradient = gradient
                    $0.animation.gradient?.flowSeconds = gradient.flowSeconds ?? KaraokeGradientConfig.usualFlow
                },
                isOn: steps.binding({ $0.animation.gradient?.flowSeconds != nil }, { $0.animation.gradient?.flowSeconds = $1 ? KaraokeGradientConfig.usualFlow : nil })
            )
            KaraokePictureToggle(
                title: "Follow Movement", help: "The colors move with letters that jump or slide. While letters turn, they have one color, so no edge cuts them",
                look: steps.look("Follow Movement") {
                    $0.animation.gradient = gradient
                    $0.animation.gradient?.isMotionSynced = true
                    $0.animation.beats[.pop] = KaraokeEffectAmount()
                },
                isOn: steps.binding({ $0.animation.gradient?.isMotionSynced == true }, { $0.animation.gradient?.isMotionSynced = $1 })
            )
        }
        if let flow = gradient.flowSeconds {
            Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                KaraokeSliderRow(
                    name: "Flow", title: "Gradient", value: flow, range: KaraokeGradientConfig.flowRange, help: "How long the colors take from the first one to the last one and back", format: .seconds, steps: steps
                ) { steps.choice.wrappedValue.animation.gradient?.flowSeconds = $0 }
            }
            .font(.caption)
            .controlSize(.small)
        }
    }

    /// Mixed colors stay for the direction and the target, and a palette only brings its own. 19n: a new gradient moves with its letters.
    private func use(_ palette: KaraokeGradientPalette) {
        steps.change { choice in
            if choice.animation.gradient == nil { choice.animation.gradient = KaraokeGradientConfig(palette, isMotionSynced: true) } else { choice.animation.gradient?.stops = palette.stops }
        }
    }

    // MARK: Colors

    /// A color by its place. Two of them can be the same.
    private struct Stop: Identifiable {
        let id: Int
        let hex: String
    }

    private func stops(_ stops: [String], of name: String, _ path: WritableKeyPath<KaraokeGradientConfig, [String]>) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            KaraokeGradientBar(stops: stops)
                .frame(maxWidth: LayoutMetric.inspectorMin)
                .frame(height: Space.md)
                .accessibilityHidden(true)
            WrappingRow(spacing: Space.sm) {
                ForEach(stops.enumerated().map { Stop(id: $0.offset, hex: $0.element) }) { stop in
                    HStack(spacing: Space.xs) {
                        KaraokeShadeWell(title: "\(name) \(stop.id + 1)", help: "\(name) \(stop.id + 1) of \(stops.count)", hex: stop.hex, steps: steps) { hex in
                            // A color that was taken away meanwhile has no place.
                            guard steps.now.animation.gradient?[keyPath: path].indices.contains(stop.id) == true else { return }
                            steps.choice.wrappedValue.animation.gradient?[keyPath: path][stop.id] = hex
                        }
                        if stops.count > KaraokeGradientConfig.stopRange.lowerBound {
                            Button("Remove \(name) \(stop.id + 1)", systemImage: "minus.circle") { edit(path) { KaraokeGradientConfig.removeStop(at: stop.id, from: &$0) } }
                                .labelStyle(.iconOnly)
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .help("Take this color out of the gradient")
                        }
                    }
                }
                Button("Add \(name)", systemImage: "plus") { edit(path) { KaraokeGradientConfig.addStop(to: &$0) } }
                    .labelStyle(.iconOnly)
                    .disabled(stops.count >= KaraokeGradientConfig.stopRange.upperBound)
                    .help("Add a color. A gradient has \(KaraokeGradientConfig.stopRange.lowerBound) to \(KaraokeGradientConfig.stopRange.upperBound)")
            }
            .controlSize(.small)
        }
    }

    private func edit(_ path: WritableKeyPath<KaraokeGradientConfig, [String]>, _ make: (inout [String]) -> Void) {
        steps.change { choice in
            guard var gradient = choice.animation.gradient else { return }
            make(&gradient[keyPath: path])
            choice.animation.gradient = gradient
        }
    }
}

/// The colors of a gradient, from the first to the last.
private struct KaraokeGradientBar: View {
    let stops: [String]

    var body: some View {
        LinearGradient(colors: stops.map { Color(cgColor: KaraokeThemeColors.color($0)) }, startPoint: .leading, endPoint: .trailing)
            .clipShape(Capsule())
            .overlay { Capsule().strokeBorder(Surface.hairline) }
    }
}

private struct KaraokeGradientSwatch: View {
    let palette: KaraokeGradientPalette
    let isChosen: Bool
    let use: () -> Void

    var body: some View {
        Button(action: use) {
            KaraokeGradientBar(stops: palette.stops)
                .frame(width: Space.section, height: Space.md)
                .padding(Space.xs)
                .overlay { Capsule().strokeBorder(isChosen ? Palette.accent : .clear, lineWidth: 2) }
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(palette.name) Gradient")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
        .help(palette.name)
    }
}

/// One of a few choices that stand side by side.
struct KaraokePill: View {
    let title: String
    let isOn: Bool
    let help: String
    let use: () -> Void

    var body: some View {
        Button(title, action: use)
            .buttonStyle(.plain)
            .font(.caption.weight(.medium))
            .foregroundStyle(isOn ? Palette.accentText : .secondary)
            .padding(.horizontal, Space.sm)
            .frame(height: Space.xl)
            .background(isOn ? Palette.accentSoft : Surface.card, in: Capsule())
            .overlay { Capsule().strokeBorder(isOn ? Palette.accent : Surface.hairline) }
            .accessibilityAddTraits(isOn ? .isSelected : [])
            .help(help)
    }
}
