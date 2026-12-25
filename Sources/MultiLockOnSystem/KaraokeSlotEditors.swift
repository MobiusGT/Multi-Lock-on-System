import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19h What a sung syllable does besides its beats

/// One of several ways, or none, with its strength and speed: **Pop & Return** and **Glow Outline**.
struct KaraokeVariantEditor<Kind: CaseIterable & Codable & Hashable & Sendable>: View {
    /// Of the slot.
    let slot: String
    let help: String
    let title: (Kind) -> String
    let explained: (Kind) -> String
    let path: WritableKeyPath<KaraokeAnimation, KaraokeVariant<Kind>?>
    let steps: KaraokeChoiceSteps

    var body: some View {
        let variant = steps.now.animation[keyPath: path]
        AdaptiveOptionPicker(
            slot, options: [nil] + Array(Kind.allCases).map(Optional.some),
            selection: steps.binding({ $0.animation[keyPath: path]?.kind }, { choice, kind in
                // Its strength stays while someone tries out the others.
                choice.animation[keyPath: path] = kind.map { KaraokeVariant($0, choice.animation[keyPath: path]?.amount ?? KaraokeEffectAmount()) }
            }), help: help
        ) { $0.map(title) ?? "None" }
        .fixedSize()
        if let variant {
            KaraokeSlotNote(explained(variant.kind) + ".")
            KaraokeAmountSliders(title: slot, amount: variant.amount, steps: steps) { part, value in
                steps.choice.wrappedValue.animation[keyPath: path]?.amount[keyPath: part] = value
            }
        }
    }
}

/// What falls, in which pieces, and how.
struct KaraokePopOffEditor: View {
    let steps: KaraokeChoiceSteps

    var body: some View {
        let popOff = steps.now.animation.popOff
        AdaptiveOptionPicker(
            "Pop-Off", options: [nil] + PopOffStructure.allCases.map(Optional.some),
            selection: steps.binding({ $0.animation.popOff?.structure }, { choice, structure in
                guard let structure else { return choice.animation.popOff = nil }
                if choice.animation.popOff == nil { choice.animation.popOff = PopOffFallConfig(structure: structure) } else { choice.animation.popOff?.structure = structure }
            }), help: "Whether the sung letters leave themselves, or a copy of them does"
        ) { $0?.title ?? "None" }
        .fixedSize()
        if let popOff {
            KaraokeSlotNote(popOff.structure.help + ".")
            AdaptiveOptionPicker(
                "Pieces", options: DetachGranularity.allCases,
                selection: steps.binding({ $0.animation.popOff?.granularity ?? .singleCharacter }, { $0.animation.popOff?.granularity = $1 }),
                help: "How much of a syllable pops off at once"
            ) { $0.title }
            .fixedSize()
            AdaptiveOptionPicker(
                "Fall", options: PopOffPhysics.allCases,
                selection: steps.binding({ $0.animation.popOff?.physics ?? .gravityArcDrop }, { $0.animation.popOff?.physics = $1 }), help: popOff.physics.help
            ) { $0.title }
            .fixedSize()
            KaraokeSlotNote(popOff.physics.help + ".")
            KaraokeAmountSliders(title: "Pop-Off & Fall", amount: popOff.amount, steps: steps) { part, value in
                steps.choice.wrappedValue.animation.popOff?.amount[keyPath: part] = value
            }
        }
    }
}

// MARK: - 19h The shape behind a syllable

struct KaraokeBackdropEditor: View {
    let steps: KaraokeChoiceSteps

    var body: some View {
        let backdrop = steps.now.animation.backdrop
        AdaptiveOptionPicker(
            "Backdrop", options: [nil] + BackdropPopVariant.allCases.map(Optional.some),
            selection: steps.binding({ $0.animation.backdrop?.variant }, Self.use),
            help: "The shape behind each sung syllable. It is drawn with \\p1 below the text, so the video needs no extra files"
        ) { $0?.title ?? "None" }
        .fixedSize()
        if let backdrop {
            KaraokeSlotNote(backdrop.variant.help + ".")
            if backdrop.variant.usesShape {
                AdaptiveOptionPicker(
                    "Backdrop Shape", options: KaraokeBackdropShape.allCases,
                    selection: steps.binding({ $0.animation.backdrop?.shape ?? .hollowRing }, { $0.animation.backdrop?.shape = $1 }), help: "What is drawn behind each syllable"
                ) { $0.title }
                .fixedSize()
            }
            Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                slider("Size", backdrop.scale, BehindSyllableBackdrop.scaleRange, help: "How large the shape is. It grows with the syllable", .times, \.scale)
                slider("Opacity", backdrop.opacity, BehindSyllableBackdrop.opacityRange, help: "How much of the video the shape covers", .percent, \.opacity)
                slider("Speed", backdrop.speed, BehindSyllableBackdrop.speedRange, help: "How fast the shape moves", .times, \.speed)
            }
            .font(.caption)
            .controlSize(.small)
        }
    }

    private static func use(_ choice: inout KaraokeAnimationChoice, _ variant: BackdropPopVariant?) {
        guard let variant else { return choice.animation.backdrop = nil }
        let isNew = choice.animation.backdrop == nil
        if isNew { choice.animation.backdrop = BehindSyllableBackdrop(variant: variant) } else { choice.animation.backdrop?.variant = variant }
        if isNew, let palette = choice.palette { choice.animation = palette.color(choice.animation) }
    }

    private func slider(
        _ name: String, _ value: Double, _ range: ClosedRange<Double>, help: String, _ format: KaraokeSliderRow.Format, _ part: WritableKeyPath<BehindSyllableBackdrop, Double>
    ) -> some View {
        KaraokeSliderRow(name: name, title: "Backdrop", value: value, range: range, help: help, format: format, steps: steps) {
            steps.choice.wrappedValue.animation.backdrop?[keyPath: part] = $0
        }
    }
}
