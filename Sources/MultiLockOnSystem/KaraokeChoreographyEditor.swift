import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19i The whole line

/// How all of a line comes in before it is sung and goes out after it: the two ways, the time that they get, and what the lines around
/// it do. The **Customize** page and the Song Blocks show the same one.
struct KaraokeChoreographyEditor: View {
    let steps: KaraokeChoiceSteps
    /// The chorus of a song always has one, and takes its turns with the song.
    var isChorus = false

    /// For the search of the **Customize** page.
    static let options: [KaraokeEffectBrowser.Option] = [
        .init("Move the Whole Line"), .init("Leave the Same Way"), .init("Lead-In"), .init("Lead-Out"), .init("Lines Take Turns"), .init("Translations Follow"),
        .init("Effect"), .init("Direction"), .init("Duration"), .init("Pace"), .init("Moves As"), .init("Order"), .init("Delay"),
    ] + KaraokeLineEffect.allCases.map { .init($0.title) } + AlternatingStagingMode.allCases.filter { $0 != .none }.map { .init($0.title, $0.help) }
        + EasingCurve.allCases.map { .init($0.title, $0.help) }

    var body: some View {
        if !isChorus {
            KaraokePictureToggle(
                title: "Move the Whole Line", help: "The line is on screen a moment before it is sung and after it, and comes in and goes out as a whole",
                look: steps.look("Move the Whole Line", .entrance) { $0.animation.choreography = KaraokeLineChoreography() },
                isOn: steps.binding({ $0.animation.choreography != nil }, { $0.animation.choreography = $1 ? KaraokeLineChoreography() : nil })
            )
        }
        if let choreography = steps.now.animation.choreography {
            KaraokeWayEditor(side: .entrance, choreography: choreography, steps: steps)
            Toggle("Leave the Same Way", isOn: steps.binding({ $0.animation.choreography?.isLinked == true }, { choice, isLinked in
                // The way out starts as the one that the line had until now.
                guard var choreography = choice.animation.choreography else { return }
                if !isLinked { choreography.exit = choreography.shownExit }
                choreography.isLinked = isLinked
                choice.animation.choreography = choreography
            }))
            .toggleStyle(.checkbox)
            .help("Off gives the way out an effect, a direction and a pace of its own")
            if !choreography.isLinked { KaraokeWayEditor(side: .exit, choreography: choreography, steps: steps) }
            title("Time Around the Line")
            Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                lead("Lead-In", choreography.leadInMs, help: "How long before its first syllable the line is on screen", \.leadInMs)
                lead("Lead-Out", choreography.leadOutMs, help: "How long after its last syllable the line stays on screen", \.leadOutMs)
            }
            .font(.caption)
            .controlSize(.small)
            KaraokeSlotNote("When the next line is close, both get less, so two lines never cover each other. The times in the list stay as they are.")
            if !isChorus { around(choreography) }
        }
    }

    // MARK: Lines around it

    @ViewBuilder
    private func around(_ choreography: KaraokeLineChoreography) -> some View {
        title("Lines Around It")
        WrappingRow(spacing: Space.md) {
            AdaptiveOptionPicker(
                "Lines Take Turns", options: AlternatingStagingMode.allCases, selection: steps.binding({ $0.animation.choreography?.staging ?? .none }, { $0.animation.choreography?.staging = $1 }),
                help: choreography.staging.help
            ) { $0.title }
            .fixedSize()
            if choreography.hasLanes {
                AdaptiveOptionPicker(
                    "Next Line", options: LineCollisionMode.allCases,
                    selection: steps.binding({ $0.animation.choreography?.collisionMode ?? .clampToGap }, { $0.animation.choreography?.collisionMode = $1 }), help: choreography.collisionMode.help
                ) { $0.title }
                .fixedSize()
            }
            AdaptiveOptionPicker(
                "Translations Follow", options: PairedTrackSyncMode.allCases,
                selection: steps.binding({ $0.animation.choreography?.pairedSync ?? .off }, { $0.animation.choreography?.pairedSync = $1 }), help: choreography.pairedSync.help
            ) { $0.title }
            .fixedSize()
        }
        if choreography.staging != .none {
            Toggle("Leave Toward the Same Side", isOn: steps.binding({ $0.animation.choreography?.mirrorsExit == true }, { $0.animation.choreography?.mirrorsExit = $1 }))
                .toggleStyle(.checkbox)
                .help("A line goes back to where it came from. Off lets it leave on the other side")
            KaraokeSlotNote(choreography.staging.help + ".")
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private func lead(_ name: String, _ value: Int, help: String, _ part: WritableKeyPath<KaraokeLineChoreography, Int>) -> some View {
        let range = KaraokeLineChoreography.leadRange
        return KaraokeSliderRow(
            name: name, title: "Whole Line", value: Double(value), range: Double(range.lowerBound)...Double(range.upperBound), help: help, format: .milliseconds(step: 10), steps: steps
        ) { steps.choice.wrappedValue.animation.choreography?[keyPath: part] = Int($0) }
    }
}

/// The way in or the way out.
private struct KaraokeWayEditor: View {
    enum Side: String {
        case entrance = "Entrance", exit = "Exit"

        var path: WritableKeyPath<KaraokeLineChoreography, LineTransitionSpec?> { self == .entrance ? \.entrance : \.exit }
    }

    let side: Side
    let choreography: KaraokeLineChoreography
    let steps: KaraokeChoiceSteps

    var body: some View {
        let spec = choreography[keyPath: side.path], isExit = side == .exit
        Text(side.rawValue)
            .font(.caption)
            .foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
        WrappingRow(spacing: Space.md) {
            KaraokeLineEffectPicker(side: side.rawValue, isExit: isExit, effect: steps.binding({ $0.animation.choreography?[keyPath: side.path]?.effect }, { choice, effect in
                // Every effect starts with what looks best for it.
                choice.animation.choreography?[keyPath: side.path] = effect.map { .usual($0, isExit: isExit) }
            }))
            // 20n-QA2
            KaraokePictureWell(
                title: "\(side.rawValue) Effect", options: KaraokeLineEffectCategory.allCases.flatMap(\.effects).map(Optional.some),
                selection: steps.binding({ $0.animation.choreography?[keyPath: side.path]?.effect }, { choice, effect in
                    choice.animation.choreography?[keyPath: side.path] = effect.map { .usual($0, isExit: isExit) }
                }), example: KaraokeLineEffect.allCases.first, name: { $0?.title ?? "None" }, help: { $0?.help(isExit: isExit) ?? "" }
            ) { effect in
                steps.look(effect?.title ?? "None", isExit ? .exit : .entrance) {
                    var line = KaraokeLineChoreography(entrance: nil)
                    line.isLinked = false
                    line[keyPath: side.path] = effect.map { .usual($0, isExit: isExit) }
                    $0.animation.choreography = line
                }
            }
            if let spec {
                // Lines that come from above and below in turns have their sides.
                let directions = choreography.staging == .alternateTopBottom ? [] : spec.directions
                if !directions.isEmpty {
                    picker("Direction", [.auto] + directions, spec, \.direction, isKnown: directions.contains(spec.direction), usual: .auto, help: spec.direction.help) { $0.title }
                }
                picker("Pace", EasingCurve.allCases, spec, \.easing, usual: .linear, help: spec.easing.help) { $0.title }
                if !spec.isAlwaysLetters {
                    picker("Moves As", CascadeUnit.allCases, spec, \.unit, usual: .wholeLine, help: spec.unit.help) { $0.title }
                }
                if spec.shownUnit != .wholeLine { picker("Order", CascadeOrder.allCases, spec, \.order, usual: .leftToRight, help: spec.order.help) { $0.title } }
            }
        }
        if let spec {
            KaraokeSlotNote(spec.effect.help(isExit: isExit) + ".")
            Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
                slider("Duration", spec.durationMs, LineTransitionSpec.durationRange, step: 10, help: "How long one piece is on its way", \.durationMs)
                if spec.effect.hasIntensity {
                    KaraokeSliderRow(
                        name: "Intensity", title: side.rawValue, value: spec.intensity, range: LineTransitionSpec.intensityRange, help: "How strong \(spec.effect.title) is", format: .percent, steps: steps
                    ) { steps.choice.wrappedValue.animation.choreography?[keyPath: side.path]?.intensity = $0 }
                }
                if spec.shownUnit != .wholeLine {
                    slider("Delay", spec.staggerMs, LineTransitionSpec.staggerRange, step: 5, help: "How much later each piece starts than the one before it", \.staggerMs)
                }
            }
            .font(.caption)
            .controlSize(.small)
        }
    }

    private func picker<Value: Hashable>(
        _ name: String, _ options: [Value], _ spec: LineTransitionSpec, _ part: WritableKeyPath<LineTransitionSpec, Value>, isKnown: Bool = true, usual: Value, help: String,
        title: @escaping (Value) -> String
    ) -> some View {
        AdaptiveOptionPicker(
            name, options: options,
            selection: steps.binding({ isKnown ? $0.animation.choreography?[keyPath: side.path]?[keyPath: part] ?? usual : usual }, { $0.animation.choreography?[keyPath: side.path]?[keyPath: part] = $1 }),
            help: help, label: title
        )
        .fixedSize()
    }

    private func slider(
        _ name: String, _ value: Int, _ range: ClosedRange<Int>, step: Double, help: String, _ part: WritableKeyPath<LineTransitionSpec, Int>
    ) -> some View {
        KaraokeSliderRow(
            name: name, title: side.rawValue, value: Double(value), range: Double(range.lowerBound)...Double(range.upperBound), help: help, format: .milliseconds(step: step), steps: steps
        ) { steps.choice.wrappedValue.animation.choreography?[keyPath: side.path]?[keyPath: part] = Int($0) }
    }
}

/// Every effect of a line, below the titles of its categories.
private struct KaraokeLineEffectPicker: View {
    let side: String
    let isExit: Bool
    @Binding var effect: KaraokeLineEffect?

    var body: some View {
        Picker("Effect", selection: $effect) {
            Text("None").tag(KaraokeLineEffect?.none)
            ForEach(KaraokeLineEffectCategory.allCases, id: \.self) { category in
                Section(category.title) {
                    ForEach(category.effects, id: \.self) { Text($0.title).tag(Optional($0)) }
                }
            }
        }
        .fixedSize()
        .accessibilityLabel("\(side) Effect")
        .help(isExit ? "How the whole line goes out" : "How the whole line comes in")
    }
}
