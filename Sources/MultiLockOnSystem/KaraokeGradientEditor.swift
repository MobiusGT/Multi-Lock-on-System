import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19h The gradient of a line

/// Twelve palettes, two to five colors to mix, what they color, and which way they run.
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
            AdaptiveOptionPicker(
                "Direction", options: GradientMode.allCases, selection: steps.binding({ $0.animation.gradient?.mode ?? .vertical }, { $0.animation.gradient?.mode = $1 }),
                help: gradient.mode.help
            ) { $0.title }
            .fixedSize()
            KaraokeSlotNote(gradient.mode.help + ".")
            AdaptiveOptionPicker(
                "Applies To", options: GradientTarget.allCases, selection: steps.binding({ $0.animation.gradient?.target ?? .fill }, { $0.animation.gradient?.target = $1 }),
                help: "What the gradient colors: the letters, their outline, or both"
            ) { $0.title }
            .fixedSize()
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

    /// Mixed colors stay for the direction and the target, and a palette only brings its own.
    private func use(_ palette: KaraokeGradientPalette) {
        steps.change { choice in
            if choice.animation.gradient == nil { choice.animation.gradient = KaraokeGradientConfig(palette) } else { choice.animation.gradient?.stops = palette.stops }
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
