import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19n One signature effect

/// A checkbox, and everything that the effect lets you set while it is on. Each change is one `⌘Z` step.
struct KaraokeSignatureRow: View {
    let kind: KaraokeSignatureFXKind
    let steps: KaraokeChoiceSteps

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Toggle(kind.title, isOn: steps.binding({ $0.animation[signature: kind] != nil }, { $0.animation[signature: kind] = $1 ? KaraokeSignatureFX(kind) : nil }))
                .toggleStyle(.checkbox)
                .help(kind.help)
            if let effect = steps.now.animation[signature: kind] {
                VStack(alignment: .leading, spacing: Space.xs) { controls(effect) }
                    .padding(.leading, Space.xl)
            }
        }
    }

    @ViewBuilder
    private func controls(_ effect: KaraokeSignatureFX) -> some View {
        KaraokeSlotNote(kind.help + ".")
        if !kind.options.isEmpty || kind.toggle != nil {
            WrappingRow(spacing: Space.md) {
                if let option = effect.option {
                    AdaptiveOptionPicker(
                        kind.optionTitle, options: kind.options,
                        selection: steps.binding({ $0.animation[signature: kind]?.option ?? option }, { $0.animation[signature: kind]?.setOption($1) }), help: kind.help
                    ) { $0.title }
                    .fixedSize()
                }
                if let toggle = kind.toggle {
                    Toggle(toggle.title, isOn: steps.binding({ $0.animation[signature: kind]?.isOn == true }, { $0.animation[signature: kind]?.isOn = $1 }))
                        .toggleStyle(.checkbox)
                        .help(toggle.help)
                }
            }
        }
        Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
            ForEach(kind.dials.enumerated().map { Dial(id: $0.offset, dial: $0.element) }) { row in
                if effect.values.indices.contains(row.id) {
                    KaraokeSliderRow(
                        name: kind == .powerAura && row.dial.role == .width ? "Spread" : row.dial.role.title, title: kind.title, value: effect.values[row.id], range: row.dial.range,
                        help: kind == .powerAura && row.dial.role == .width ? "From the active syllable to the full line" : row.dial.role.help,
                        format: .amount(row.dial.unit, step: row.dial.step), steps: steps
                    ) { steps.choice.wrappedValue.animation[signature: kind]?.setValue($0, at: row.id) }
                }
            }
        }
        .font(.caption)
        .controlSize(.small)
        if hasColors(effect) { colors(effect) }
        if kind == .emblemBannerFrame {
            KaraokeIconRow(use: "the crest", icon: effect.icon, steps: steps) { $0.animation[signature: .emblemBannerFrame]?.icon = $1 }
        }
    }

    private struct Dial: Identifiable {
        let id: Int
        let dial: KaraokeSignatureDial
    }

    // MARK: Colors

    /// A color by its place. Two of them can be the same.
    private struct Shade: Identifiable {
        let id: Int
        let hex: String
    }

    /// The colors of a drive are its own, except for the last one.
    private func hasColors(_ effect: KaraokeSignatureFX) -> Bool { !effect.colors.isEmpty && (kind != .driveParticleSurge || effect.option == .ownColor) }

    private func colors(_ effect: KaraokeSignatureFX) -> some View {
        WrappingRow(spacing: Space.sm) {
            ForEach(effect.colors.enumerated().map { Shade(id: $0.offset, hex: $0.element) }) { shade in
                let name = kind.colorTitle(shade.id), follows = shade.hex.isEmpty
                HStack(spacing: Space.xs) {
                    Text(name)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    KaraokeShadeWell(
                        title: "\(kind.title) \(name)", help: follows ? "It has the colors of the line. Choose one of its own" : "The color of \(kind.title)",
                        hex: follows ? steps.now.palette?.particleHex ?? "#FFFFFF" : shade.hex, steps: steps
                    ) { steps.choice.wrappedValue.animation[signature: kind]?.setColor($0, at: shade.id) }
                }
            }
            if effect.colors != kind.usualColors {
                Button(kind.usualColors.count == 1 ? "Colors of the Line" : "Usual Colors") {
                    steps.change { choice in for (place, hex) in kind.usualColors.enumerated() { choice.animation[signature: kind]?.setColor(hex, at: place) } }
                }
                .help(kind.usualColors.count == 1 ? "Let \(kind.title) follow the colors of the line again" : "Use the colors that \(kind.title) starts with")
            }
        }
        .font(.caption)
        .controlSize(.small)
    }
}
