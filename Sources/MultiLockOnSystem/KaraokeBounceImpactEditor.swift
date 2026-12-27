import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19r What the guide sets off as it lands

/// One of the 25 impacts, and when, in which colors and how strong it comes. Each change is one `⌘Z` step.
struct KaraokeBounceImpactEditor: View {
    static let title = "Bounce Impact"
    static let help = "What jumps out of the point where the guide touches a syllable"

    /// For the search.
    @MainActor static var options: [KaraokeEffectBrowser.Option] {
        [.init(title, help)] + KaraokeBounceImpactKind.activeCases.map { .init($0.title, $0.help) } + KaraokeBounceImpactTrigger.allCases.map { .init($0.title, $0.help) }
    }

    let steps: KaraokeChoiceSteps

    static func look(_ kind: KaraokeBounceImpactKind, _ steps: KaraokeChoiceSteps) -> KaraokeOptionLook {
        steps.look(kind.title) {
            $0.animation.setGuideEnabled(true)
            $0.animation.setBounceImpact(kind)
        }
    }

    var body: some View {
        let impact = steps.now.animation.guideMotion?.impact ?? .none
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                AdaptiveOptionPicker(
                    "Impact", options: KaraokeBounceImpactKind.allCases,
                    selection: steps.binding({ $0.animation.guideMotion?.impact.kind ?? .none }, { $0.animation.setBounceImpact($1) }),
                    help: "Choose one of 25 impacts for the landings of the guide", closedLabel: { $0.title }
                ) { kind in
                    if let family = kind.family { "\(family.title) · \(kind.title)" } else { kind.title }
                }
                .fixedSize()
                KaraokePictureWell(
                    title: Self.title, options: KaraokeBounceImpactKind.activeCases,
                    selection: steps.binding({ $0.animation.guideMotion?.impact.kind ?? .none }, { $0.animation.setBounceImpact($1) }), example: .miniFireball, name: \.title, help: \.help
                ) { Self.look($0, steps) }
                InfoPopoverButton(
                    title: Self.title,
                    message: "The impact starts at the exact point where the guide touches the ink of a syllable. Two landings in a row never have the same shape, and every export of a line is the same. On a very full line some landings have fewer shapes."
                )
            }
            if impact.isActive {
                KaraokeSlotNote(impact.kind.help + ".")
                WrappingRow(spacing: Space.md) {
                    AdaptiveOptionPicker(
                        "Trigger", options: KaraokeBounceImpactTrigger.allCases, selection: steps.binding({ $0.animation.guideMotion?.impact.trigger ?? .everySyllable }, { $0.animation.setGuide(\.impact.trigger, $1) }),
                        help: impact.trigger.help
                    ) { $0.title }
                    .fixedSize()
                    AdaptiveOptionPicker(
                        "Intensity", options: KaraokeBounceImpactIntensity.allCases, selection: steps.binding({ $0.animation.guideMotion?.impact.intensity ?? .normal }, { $0.animation.setGuide(\.impact.intensity, $1) }),
                        help: "How large the impact is, and how many shapes it has"
                    ) { $0.title }
                    .fixedSize()
                    AdaptiveOptionPicker(
                        "Colors", options: KaraokeBounceImpactColorMode.allCases, selection: steps.binding({ $0.animation.guideMotion?.impact.colorMode ?? .matchGuide }, { $0.animation.setGuide(\.impact.colorMode, $1) }),
                        help: "Where the impact gets its colors from"
                    ) { $0.title }
                    .fixedSize()
                }
                if impact.trigger == .beatPeaks { KaraokeSlotNote("It listens to the sound of the line. Until that was read, it follows an example beat.") }
                if impact.colorMode == .customAccent { accent(impact) }
            }
        }
        .controlSize(.small)
    }

    private func accent(_ impact: KaraokeBounceImpact) -> some View {
        WrappingRow(spacing: Space.sm) {
            HStack(spacing: Space.xs) {
                Text("Accent")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                KaraokeShadeWell(
                    title: "Impact Accent", help: "The color of \(impact.kind.title)", hex: impact.accentHex.isEmpty ? impact.kind.usualColorHex : impact.accentHex, steps: steps
                ) { steps.choice.wrappedValue.animation.setGuide(\.impact.accentHex, $0) }
            }
            if !impact.accentHex.isEmpty {
                Button("Usual Color", systemImage: "arrow.counterclockwise") { steps.change { $0.animation.setGuide(\.impact.accentHex, "") } }
                    .help("Give \(impact.kind.title) its usual color again (undo with ⌘Z)")
            }
        }
        .font(.caption)
    }
}

// MARK: - 19r A guide that flies like a butterfly

/// Whether the guide beats its wings from syllable to syllable, alone or with two that follow, and whether sung letters come off.
struct KaraokeFlutterDropEditor: View {
    static let title = "Butterfly Flutter-Drop"
    static let help = "The guide flies from syllable to syllable like a butterfly"

    @MainActor static var options: [KaraokeEffectBrowser.Option] { [.init(title, help), .init(swarmTitle), .init(scatterTitle, scatterHelp)] }

    private static let swarmTitle = KaraokeFlutterDrop.Flight.trailingSwarm.title
    private static let scatterTitle = "Scatter Sung Syllables & Pollen"
    private static let scatterHelp = "Letters come off once they were sung, tumble down to the left and leave glowing pollen behind"

    let steps: KaraokeChoiceSteps

    static func look(_ drop: KaraokeFlutterDrop, _ steps: KaraokeChoiceSteps) -> KaraokeOptionLook {
        steps.look(title) {
            $0.animation.setGuideEnabled(true)
            $0.animation.setFlutterDrop(drop)
        }
    }

    var body: some View {
        let flutter = steps.now.animation.guideMotion?.flutterDrop
        VStack(alignment: .leading, spacing: Space.xs) {
            KaraokePictureToggle(
                title: "Flutter from Syllable to Syllable",
                help: "The guide becomes a luminous butterfly that beats its wings on every hop and leans into its way. Any other icon can fly like this too: choose it afterward",
                look: Self.look(KaraokeFlutterDrop(), steps),
                isOn: steps.binding({ $0.animation.guideMotion?.flutterDrop != nil }, { $0.animation.setFlutterDrop($1 ? KaraokeFlutterDrop() : nil) })
            )
            if let flutter {
                WrappingRow(spacing: Space.md) {
                    AdaptiveOptionPicker(
                        "Flight", options: KaraokeFlutterDrop.Flight.allCases, selection: steps.binding({ $0.animation.guideMotion?.flutterDrop?.flight ?? .single }, { $0.animation.setGuide(\.flutterDrop, KaraokeFlutterDrop($1, scattersSyllables: flutter.scattersSyllables)) }),
                        help: "In a swarm two smaller butterflies follow the first one"
                    ) { $0.title }
                    .fixedSize()
                    Toggle(Self.scatterTitle, isOn: steps.binding({ $0.animation.guideMotion?.flutterDrop?.scattersSyllables == true }, { $0.animation.setGuide(\.flutterDrop, KaraokeFlutterDrop(flutter.flight, scattersSyllables: $1)) }))
                        .toggleStyle(.checkbox)
                        .help(Self.scatterHelp)
                }
            }
        }
        .controlSize(.small)
    }
}
