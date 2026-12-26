import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19n One signature effect

/// A checkbox, and everything that the effect lets you set while it is on. Each change is one `⌘Z` step.
struct KaraokeSignatureRow: View {
    let kind: KaraokeSignatureFXKind
    let steps: KaraokeChoiceSteps
    /// 19u: whether the sliders and colors of a creative effect are open. It is not a part of the line.
    @State private var showsDetails = true

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            KaraokePictureToggle(
                title: kind.title, help: kind.help, look: steps.look(kind.title) { $0.animation[signature: kind] = KaraokeSignatureFX(kind) },
                isOn: steps.binding({ $0.animation[signature: kind] != nil }, { $0.animation[signature: kind] = $1 ? KaraokeSignatureFX(kind) : nil })
            )
            if let effect = steps.now.animation[signature: kind] {
                VStack(alignment: .leading, spacing: Space.xs) { controls(effect) }
                    .padding(.leading, Space.xl)
            }
        }
    }

    @ViewBuilder
    private func controls(_ effect: KaraokeSignatureFX) -> some View {
        KaraokeSlotNote(kind.help + ".")
        if kind == .elementalForce { element(effect) }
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
        if kind.category == .creative {
            FullRowDisclosure("\(kind.title) Details", help: "Sizes and colors of \(kind.title)", isExpanded: $showsDetails) {
                VStack(alignment: .leading, spacing: Space.xs) { details(effect) }
            }
        } else {
            details(effect)
        }
    }

    /// 19u: the element, and one of its four styles. Another element starts with its first one.
    @ViewBuilder
    private func element(_ effect: KaraokeSignatureFX) -> some View {
        let family = effect.element.family
        WrappingRow(spacing: Space.md) {
            AdaptiveOptionPicker(
                "Element", options: KaraokeElementFamily.all,
                selection: steps.binding({ $0.animation[signature: .elementalForce]?.element.family ?? .fire }, { choice, family in
                    guard choice.animation[signature: .elementalForce]?.element.family != family, let style = family.styles.first else { return }
                    choice.animation[signature: .elementalForce]?.setElement(style)
                }), help: "What is around each syllable"
            ) { $0.title }
            .fixedSize()
            if family != KaraokeElementFamily.none {
                AdaptiveOptionPicker(
                    "Style", options: family.styles,
                    selection: steps.binding({ $0.animation[signature: .elementalForce]?.element ?? effect.element }, { $0.animation[signature: .elementalForce]?.setElement($1) }), help: "How \(family.title) looks"
                ) { $0.title }
                .fixedSize()
                KaraokePictureWell(
                    title: "Style", options: family.styles,
                    selection: steps.binding({ $0.animation[signature: .elementalForce]?.element ?? effect.element }, { $0.animation[signature: .elementalForce]?.setElement($1) }),
                    example: effect.element, name: \.title, help: \.help
                ) { style in
                    steps.look(style.title) { choice in
                        var force = KaraokeSignatureFX(.elementalForce)
                        force.setElement(style)
                        choice.animation[signature: .elementalForce] = force
                    }
                }
            }
        }
        KaraokeSlotNote(effect.element.help + ".")
    }

    @ViewBuilder
    private func details(_ effect: KaraokeSignatureFX) -> some View {
        Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
            ForEach(kind.dials.enumerated().map { Dial(id: $0.offset, dial: $0.element) }) { row in
                if effect.values.indices.contains(row.id) {
                    KaraokeSliderRow(
                        name: kind.dialTitle(row.dial.role), title: kind.title, value: effect.values[row.id], range: row.dial.range,
                        help: kind.dialHelp(row.dial.role),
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
                    // 19u: an element or a creative effect has colors of its own in place of those of the line.
                    let usual = effect.inks.indices.contains(shade.id) ? effect.inks[shade.id] : steps.now.palette?.particleHex ?? "#FFFFFF"
                    KaraokeShadeWell(
                        title: "\(kind.title) \(name)",
                        help: !follows ? "The color of \(kind.title)" : kind.category == .creative ? "It has its usual color. Choose another one" : "It has the colors of the line. Choose one of its own",
                        hex: follows ? usual : shade.hex, steps: steps
                    ) { steps.choice.wrappedValue.animation[signature: kind]?.setColor($0, at: shade.id) }
                }
            }
            if effect.colors != kind.usualColors {
                let isShared = kind.usualColors.count == 1 && kind.category != .creative
                Button(isShared ? "Colors of the Line" : "Usual Colors") {
                    steps.change { choice in for (place, hex) in kind.usualColors.enumerated() { choice.animation[signature: kind]?.setColor(hex, at: place) } }
                }
                .help(isShared ? "Let \(kind.title) follow the colors of the line again" : "Use the colors that \(kind.title) starts with")
            }
        }
        .font(.caption)
        .controlSize(.small)
    }
}
