import MultiLockOnSystemKit
import SwiftUI

// MARK: - 20e The scene behind the whole line

/// Which scene the line has, its accents at the edge of the picture, and how much of it there is. Each change is one `⌘Z` step, and so
/// is a drag of a slider.
struct KaraokeLineSceneRow: View {
    static let help = "One picture behind the whole line, such as a skyline or stage lights, that follows its syllables"

    let steps: KaraokeChoiceSteps

    var selection: Binding<KaraokeLineSceneKind?> { steps.binding({ $0.animation.scene?.kind }, { $0.animation.setScene($1) }) }
    var foreground: Binding<Bool> { steps.binding({ $0.animation.scene?.foregroundEnabled ?? false }, { $0.animation.scene?.foregroundEnabled = $1 }) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                Picker("Scene", selection: selection) {
                    Text("None").tag(KaraokeLineSceneKind?.none)
                    ForEach(KaraokeLineSceneKind.Family.allCases, id: \.self) { family in
                        Section(family.title) {
                            ForEach(family.kinds, id: \.self) { kind in
                                Text(kind.title).tag(Optional(kind))
                            }
                        }
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()
                .help(Self.help)
                // 20n-QA2
                KaraokePictureWell(
                    title: "Scene", options: KaraokeLineSceneKind.Family.allCases.flatMap(\.kinds).map(Optional.some), selection: selection, example: KaraokeLineSceneKind.allCases.first,
                    name: { $0?.title ?? "None" }, help: { $0?.help ?? Self.help }
                ) { kind in steps.look(kind?.title ?? "None") { $0.animation.setScene(kind) } }
            }
            KaraokePackSceneButton(steps: steps)
            if let scene = steps.now.animation.scene {
                KaraokeSlotNote(scene.kind.help)
                if scene.kind.hasForeground {
                    Toggle("Foreground Accents", isOn: foreground)
                        .toggleStyle(.checkbox)
                        .help("Small lights near the edges of the picture. They are above the text and never cover it")
                }
                Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                    slider("Intensity", scene.intensity, KaraokeLineScene.intensityRange, help: "How strong the colors of the scene are", \.intensity)
                    slider("Density", scene.density, KaraokeLineScene.densityRange, help: "How many props the scene has. A line without room for all of them has fewer", \.density)
                }
                .font(.caption)
                .controlSize(.small)
            }
        }
    }

    private func slider(_ name: String, _ value: Double, _ range: ClosedRange<Double>, help: String, _ part: WritableKeyPath<KaraokeLineScene, Double>) -> some View {
        KaraokeSliderRow(name: name, title: "Line Scene", value: value, range: range, help: help, format: .percent, steps: steps) {
            steps.choice.wrappedValue.animation.scene?[keyPath: part] = $0
        }
    }
}

struct KaraokePackSceneButton: View {
    let steps: KaraokeChoiceSteps

    var body: some View {
        WrappingRow(spacing: Space.sm) {
            KaraokePackButton(slot: .sungFX, steps: steps, scope: .wholeLine)
            if !steps.now.animation.lineWidePackSungFX.isEmpty {
                KaraokeSlotNote("Edit whole-line pack effects under Sung FX in Current Settings.")
            }
        }
    }
}
