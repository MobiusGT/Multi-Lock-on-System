import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19h What a sung syllable does besides its beats

/// One of several ways, or none, with its strength and speed: **Pop & Return** and **Glow Outline**.
struct KaraokeVariantEditor<Kind: CaseIterable & Codable & Hashable & Sendable>: View {
    let slot: KaraokeAnimationEffects.Slot
    let title: (Kind) -> String
    let explained: (Kind) -> String
    let path: WritableKeyPath<KaraokeAnimation, KaraokeVariant<Kind>?>
    let steps: KaraokeChoiceSteps

    var body: some View {
        let variant = steps.now.animation[keyPath: path]
        let selection = steps.binding({ $0.animation[keyPath: path]?.kind }, { choice, kind in
            // Its strength stays while someone tries out the others.
            choice.animation[keyPath: path] = kind.map { KaraokeVariant($0, choice.animation[keyPath: path]?.amount ?? KaraokeEffectAmount()) }
        })
        HStack(spacing: Space.sm) {
            AdaptiveOptionPicker(slot.rawValue, options: [nil] + Array(Kind.allCases).map(Optional.some), selection: selection, help: slot.help) { $0.map(title) ?? "None" }
                .fixedSize()
            KaraokePictureWell(
                title: slot.rawValue, options: Array(Kind.allCases).map(Optional.some), selection: selection, example: Kind.allCases.first, name: { $0.map(title) ?? "None" },
                help: { $0.map(explained) ?? slot.help }
            ) { kind in
                steps.look(kind.map(title) ?? "None") { $0.animation[keyPath: path] = kind.map { KaraokeVariant($0, KaraokeEffectAmount()) } }
            }
        }
        if let variant {
            KaraokeSlotNote(explained(variant.kind) + ".")
            KaraokeAmountSliders(title: slot.rawValue, amount: variant.amount, steps: steps) { part, value in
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
        let selection = steps.binding({ $0.animation.popOff?.structure }, { choice, structure in
            guard let structure else { return choice.animation.popOff = nil }
            if choice.animation.popOff == nil { choice.animation.popOff = PopOffFallConfig(structure: structure) } else { choice.animation.popOff?.structure = structure }
        })
        HStack(spacing: Space.sm) {
            AdaptiveOptionPicker(
                "What Leaves", options: [nil] + PopOffStructure.allCases.map(Optional.some), selection: selection, help: "Whether the sung letters leave themselves, or a copy of them does"
            ) { $0?.title ?? "None" }
            .fixedSize()
            KaraokePictureWell(
                title: "What Leaves", options: PopOffStructure.allCases.map(Optional.some), selection: selection, example: PopOffStructure.allCases.first, name: { $0?.title ?? "None" },
                help: { $0?.help ?? "" }
            ) { structure in
                steps.look(structure?.title ?? "None") {
                    guard let structure else { return $0.animation.popOff = nil }
                    var pop = popOff ?? PopOffFallConfig(structure: structure)
                    pop.structure = structure
                    $0.animation.popOff = pop
                }
            }
        }
        if let popOff {
            KaraokeSlotNote(popOff.structure.help + ".")
            AdaptiveOptionPicker(
                "Pieces", options: DetachGranularity.allCases,
                selection: steps.binding({ $0.animation.popOff?.granularity ?? .singleCharacter }, { $0.animation.popOff?.granularity = $1 }),
                help: "How much of a syllable pops off at once"
            ) { $0.title }
            .fixedSize()
            let motion = steps.binding({ $0.animation.popOff?.physics ?? .gravityArcDrop }, { $0.animation.popOff?.physics = $1 })
            HStack(spacing: Space.sm) {
                AdaptiveOptionPicker("How It Moves", options: PopOffPhysics.allCases, selection: motion, help: popOff.physics.help) { $0.title }
                    .fixedSize()
                KaraokePictureWell(title: "How It Moves", options: PopOffPhysics.allCases, selection: motion, example: popOff.physics, name: \.title, help: \.help) { physics in
                    steps.look(physics.title) {
                        var pop = popOff
                        pop.physics = physics
                        $0.animation.popOff = pop
                    }
                }
            }
            KaraokeSlotNote(popOff.physics.help + ".")
            KaraokeAmountSliders(title: "Pop-Off & Fall", amount: popOff.amount, steps: steps) { part, value in
                steps.choice.wrappedValue.animation.popOff?.amount[keyPath: part] = value
            }
        }
    }
}

// MARK: - 19h The shape behind a syllable

/// 19i: what all kinds of backdrops have in common. The kinds are in categories above it.
struct KaraokeBackdropEditor: View {
    let steps: KaraokeChoiceSteps

    var body: some View {
        if let backdrop = steps.now.animation.backdrop {
            if backdrop.variant.usesShape {
                let shape = steps.binding({ $0.animation.backdrop?.shape ?? .hollowRing }, { $0.animation.backdrop?.shape = $1 })
                HStack(spacing: Space.sm) {
                    AdaptiveOptionPicker("Backdrop Shape", options: KaraokeBackdropShape.allCases, selection: shape, help: "What is drawn behind each syllable") { $0.title }
                        .fixedSize()
                    KaraokePictureWell(
                        title: "Backdrop Shape", options: KaraokeBackdropShape.allCases, selection: shape, example: backdrop.shape, name: \.title, help: { "Draw behind each syllable: \($0.title)" }
                    ) { shape in
                        steps.look(shape.title) {
                            KaraokeAnimationEffects.setBackdrop(&$0, backdrop.variant)
                            $0.animation.backdrop?.shape = shape
                        }
                    }
                }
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

    private func slider(
        _ name: String, _ value: Double, _ range: ClosedRange<Double>, help: String, _ format: KaraokeSliderRow.Format, _ part: WritableKeyPath<BehindSyllableBackdrop, Double>
    ) -> some View {
        KaraokeSliderRow(name: name, title: "Backdrop", value: value, range: range, help: help, format: format, steps: steps) {
            steps.choice.wrappedValue.animation.backdrop?[keyPath: part] = $0
        }
    }
}
