import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19n Whole lines that enter, leave, and hand over

/// How a line crosses the picture before and after it is sung, and what the next line does to it. The **Customize** page and the Song
/// Blocks show the same one.
struct KaraokeTransitionEditor: View {
    static let title = "Line Entry, Exit & Handoff"
    static let help = "How a whole line enters and leaves the picture, and how the next line pushes or cuts it away"
    /// For the search of the **Customize** page.
    static let options: [KaraokeEffectBrowser.Option] = [.init("Enters With", help), .init("Leaves With"), .init("Handoff"), .init("Longest Gap")]
        + KaraokeWholeLineTransition.allCases.map { .init($0.title, $0.help(isExit: false) + " " + $0.help(isExit: true)) }
        + KaraokeCardFace.allCases.map { .init($0.title) } + KaraokeStageShow.allCases.map { .init($0.title) }
        + KaraokeLineHandoffMode.allCases.filter { $0 != .none }.map { .init($0.title, $0.help) } + KaraokeKnockOffPhysics.allCases.map { .init($0.title, $0.help) }

    @State private var showsDetails = true
    let steps: KaraokeChoiceSteps
    /// A song keeps its choreography when it has no transitions.
    var isInSong = false

    var body: some View {
        let shown = config
        WrappingRow(spacing: Space.md) {
            picker("Enters With", [nil] + KaraokeWholeLineTransition.allCases.map(Optional.some), \.entryTransition, help: "How the whole line enters the picture") { $0?.title ?? "None" }
            picker("Leaves With", [nil] + KaraokeWholeLineTransition.allCases.map(Optional.some), \.exitTransition, help: "How the whole line leaves the picture") { $0?.title ?? "None" }
        }
        let active = [shown.entryTransition, shown.exitTransition].compactMap { $0 }
        if !Set(active).isDisjoint(with: [.hyperBeamSweep, .saberCrossCut, .mirrorShatter, .lockOnHUD, .balloonFloatPop, .cardFlip, .velvetCurtain]) {
            FullRowDisclosure("Transition Details", help: "Settings shared by the entry and exit", isExpanded: $showsDetails) {
                WrappingRow(spacing: Space.md) { details(active) }
            }
        }
        if let entry = shown.entryTransition { KaraokeSlotNote("Enters: \(entry.help(isExit: false)).") }
        if let exit = shown.exitTransition { KaraokeSlotNote("Leaves: \(exit.help(isExit: true)).") }
        if shown.entryTransition != nil || shown.exitTransition != nil {
            sliders { slider("Duration", shown.durationMs, KaraokeLineTransitionConfig.durationRange, help: "How long the line is on its way", \.durationMs) }
            KaraokeSlotNote("It takes the place of the effect under Whole Line, in the time that the line has before and after it is sung.")
        }
        Text("Between Two Lines")
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
        WrappingRow(spacing: Space.md) {
            Picker("Handoff", selection: steps.binding(
                { ($0.animation.lineTransition ?? .init()).handoffMode },
                { choice, mode in Self.change(&choice, isInSong) { $0.handoffMode = mode } }
            )) {
                Text(KaraokeLineHandoffMode.none.title).tag(KaraokeLineHandoffMode.none)
                ForEach(KaraokeLineHandoffMode.Group.allCases, id: \.self) { group in
                    Section(group.rawValue) {
                        ForEach(group.modes, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)
            .fixedSize()
            .help(shown.handoffMode.help)
            switch shown.handoffMode {
            case .knockOff:
                picker("Knocked", KaraokeKnockOffDirection.allCases, \.knockOffDirection, help: "Where this line goes. The next one comes from the other side") { $0.title }
                picker("Impact", KaraokeKnockOffPhysics.allCases, \.knockOffPhysics, help: shown.knockOffPhysics.help) { $0.title }
            case .slashIntoPieces:
                AdaptiveOptionPicker("Blade", options: [KaraokeKnockOffDirection.left, .right], selection: steps.binding(
                    { ($0.animation.lineTransition ?? .init()).knockOffDirection.vector.dx < 0 ? .left : .right }, { choice, side in Self.change(&choice, isInSong) { $0.knockOffDirection = side } }
                ), help: "Which way the blade leans and the pieces go") { $0.title }
                .fixedSize()
                picker("Pieces", Array(KaraokeLineTransitionConfig.bandRange), \.slashBandCount, help: "How many bands the line is cut into") { "\($0)" }
            default: EmptyView()
            }
        }
        if shown.handoffMode != .none {
            KaraokeSlotNote((shown.handoffMode == .knockOff ? shown.knockOffPhysics.help : shown.handoffMode.help) + ".")
            sliders { slider("Longest Gap", shown.handoffWindowMs, KaraokeLineTransitionConfig.windowRange, help: "Lines that are further apart come and go on their own", \.handoffWindowMs) }
            KaraokeSlotNote("Two lines hand over when both have a handoff and share one row. With Two Rows each line keeps its own way.")
        }
    }

    private func setting<T>(_ part: WritableKeyPath<KaraokeLineTransitionConfig, T?>, _ fallback: T) -> Binding<T> {
        steps.binding({ $0.animation.lineTransition?[keyPath: part] ?? fallback }, { choice, value in
            Self.change(&choice, isInSong) { $0[keyPath: part] = value }
        })
    }

    @ViewBuilder
    private func details(_ active: [KaraokeWholeLineTransition]) -> some View {
        if active.contains(.hyperBeamSweep) {
            AdaptiveOptionPicker("Beam", options: KaraokeBeamPalette.allCases, selection: setting(\.beamPalette, .positronCannon), help: "Colors of the beam and muzzle rings") {
                $0.title
            }
            AdaptiveOptionPicker("Emitter", options: KaraokeBeamEmitter.allCases, selection: setting(\.emitter, .chargeOrb), help: "What fires the beam") {
                $0 == .cannon ? "Cannon / " + $0.title : $0.title
            }
            AdaptiveOptionPicker("Sweep", options: KaraokeBeamSweep.allCases, selection: setting(\.sweep, .leftToRight), help: "Where the beam travels") {
                switch $0 {
                case .leftToRight: "Left to Right"
                case .rightToLeft: "Right to Left"
                case .twinClash: "Twin Beam Clash"
                case .orbitalDrop: "Orbital Drop Beam"
                }
            }
        }
        if active.contains(.saberCrossCut) {
            AdaptiveOptionPicker("Blade Color", options: KaraokeSaberColor.allCases, selection: setting(\.saberColor, .pink), help: "Color of the slash and its fading seam") { $0.rawValue.capitalized }
        }
        if active.contains(.mirrorShatter) {
            Toggle("Mirror-Seam Flip", isOn: setting(\.mirrorSeamFlip, false)).help("Turn the reflection on its vertical axis")
        }
        if active.contains(.lockOnHUD) {
            Toggle("Cockpit Horizon", isOn: setting(\.cockpitHorizon, false)).help("Draw a horizon behind the line")
        }
        // 19u
        if active.contains(.balloonFloatPop) {
            Toggle("Pop Together", isOn: setting(\.balloonsPopTogether, false)).help("All balloons pop at once, not one after the other")
            Toggle("Balloon Strings", isOn: setting(\.balloonStrings, true)).help("Give each balloon a curly string")
        }
        if active.contains(.cardFlip) {
            AdaptiveOptionPicker("Cards", options: KaraokeCardFace.allCases, selection: setting(\.cardFace, .tarot), help: "What is on the cards") { $0.title }
        }
        if active.contains(.velvetCurtain) {
            AdaptiveOptionPicker("Show", options: KaraokeStageShow.allCases, selection: setting(\.stageShow, .velvetCurtain), help: "What opens the stage for the line") { $0.title }
            Toggle("Encore Confetti", isOn: setting(\.encoreConfetti, false)).help("Drop metallic confetti over the line")
        }
    }

    private var config: KaraokeLineTransitionConfig { steps.now.animation.lineTransition ?? KaraokeLineTransitionConfig() }

    private static func change(_ choice: inout KaraokeAnimationChoice, _ isInSong: Bool, _ make: (inout KaraokeLineTransitionConfig) -> Void) {
        var config = choice.animation.lineTransition ?? KaraokeLineTransitionConfig()
        make(&config)
        choice.animation.lineTransition = config
        if isInSong, choice.animation.choreography == nil { choice.animation.choreography = KaraokeLineChoreography(entrance: nil) }
    }

    private func picker<Value: Hashable>(
        _ name: String, _ options: [Value], _ part: WritableKeyPath<KaraokeLineTransitionConfig, Value>, help: String, title: @escaping (Value) -> String
    ) -> some View {
        AdaptiveOptionPicker(
            name, options: options,
            selection: steps.binding({ ($0.animation.lineTransition ?? .init())[keyPath: part] }, { choice, value in Self.change(&choice, isInSong) { $0[keyPath: part] = value } }), help: help, label: title
        )
        .fixedSize()
    }

    private func sliders(@ViewBuilder content: () -> some View) -> some View {
        Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs, content: content)
            .font(.caption)
            .controlSize(.small)
    }

    private func slider(_ name: String, _ value: Int, _ range: ClosedRange<Int>, help: String, _ part: WritableKeyPath<KaraokeLineTransitionConfig, Int>) -> some View {
        KaraokeSliderRow(
            name: name, title: Self.title, value: Double(value), range: Double(range.lowerBound)...Double(range.upperBound), help: help, format: .milliseconds(step: 10), steps: steps
        ) { value in Self.change(&steps.choice.wrappedValue, isInSong) { $0[keyPath: part] = Int(value) } }
    }
}

// MARK: - 19n Two texts that are sung together

/// What Romaji and Japanese, or any two lines of the same moment, do against each other.
struct KaraokePairedTrackEditor: View {
    static let title = "Paired Track Counter-FX"
    static let help = "What Romaji and Japanese do against each other while they are sung together"
    static let options: [KaraokeEffectBrowser.Option] = [.init("Swap the Colors", help), .init("Counter-Pan", help)]

    let steps: KaraokeChoiceSteps
    var isInSong = false

    var body: some View {
        let shown = config
        Toggle("Swap the Colors", isOn: steps.binding({ ($0.animation.pairedTrackFX ?? Self.none).opposingColorInversion }, { choice, isOn in
            Self.change(&choice, isInSong) { $0.opposingColorInversion = isOn }
        }))
        .toggleStyle(.checkbox)
        .help("The second text goes from the color of sung syllables to the one of those that come next, while the first one goes the other way")
        Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
            KaraokeSliderRow(
                name: "Counter-Pan", title: Self.title, value: shown.counterPanDeltaPx, range: KaraokePairedTrackFXConfig.panRange,
                help: "How far the first text moves to the right and the second one to the left while they are sung", format: .amount(.pixels, step: 2), steps: steps
            ) { value in Self.change(&steps.choice.wrappedValue, isInSong) { $0 = KaraokePairedTrackFXConfig(opposingColorInversion: $0.opposingColorInversion, counterPanDeltaPx: value) } }
        }
        .font(.caption)
        .controlSize(.small)
        KaraokeSlotNote("Only two lines that are sung at the same time do this. A line that is alone stays as it is.")
    }

    private static let none = KaraokePairedTrackFXConfig(opposingColorInversion: false, counterPanDeltaPx: 0)
    private var config: KaraokePairedTrackFXConfig { steps.now.animation.pairedTrackFX ?? Self.none }

    private static func change(_ choice: inout KaraokeAnimationChoice, _ isInSong: Bool, _ make: (inout KaraokePairedTrackFXConfig) -> Void) {
        var config = choice.animation.pairedTrackFX ?? none
        make(&config)
        choice.animation.pairedTrackFX = config
        if isInSong, choice.animation.choreography == nil { choice.animation.choreography = KaraokeLineChoreography(entrance: nil) }
    }
}
