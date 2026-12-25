import MultiLockOnSystemKit
import SwiftUI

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
