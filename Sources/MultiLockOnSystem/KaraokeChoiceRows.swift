import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19h Rows that every slot of an animation uses

/// Changes a choice in steps that ⌘Z takes back one by one.
@MainActor
struct KaraokeChoiceSteps {
    let choice: Binding<KaraokeAnimationChoice>
    /// After each step, with what was there before.
    let settle: @MainActor (KaraokeAnimationChoice) -> Void

    var now: KaraokeAnimationChoice { choice.wrappedValue }

    func change(_ make: (inout KaraokeAnimationChoice) -> Void) {
        let before = now
        var new = before
        make(&new)
        // 19q
        new.animation = new.animation.varied(since: before.animation)
        guard new != before else { return }
        choice.wrappedValue = new
        settle(before)
    }

    /// For a picker, or anything else that is one step at once.
    func binding<Value>(_ get: @escaping (KaraokeAnimationChoice) -> Value, _ set: @escaping (inout KaraokeAnimationChoice, Value) -> Void) -> Binding<Value> {
        Binding(get: { get(now) }, set: { value in change { set(&$0, value) } })
    }
}

/// What an option does, below its picker.
struct KaraokeSlotNote: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The strength and the speed of an effect.
struct KaraokeAmountSliders: View {
    /// Of the effect.
    let title: String
    let amount: KaraokeEffectAmount
    var hasIntensity = true
    let steps: KaraokeChoiceSteps
    let set: @MainActor (WritableKeyPath<KaraokeEffectAmount, Double>, Double) -> Void

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: Space.sm, verticalSpacing: Space.xs) {
            if hasIntensity {
                KaraokeSliderRow(
                    name: "Intensity", title: title, value: amount.intensity, range: KaraokeEffectAmount.intensityRange, help: "How strong \(title) is",
                    format: .percent, steps: steps
                ) { set(\.intensity, $0) }
            }
            KaraokeSliderRow(
                name: "Speed", title: title, value: amount.speed, range: KaraokeEffectAmount.speedRange, help: "How fast \(title) is", format: .times, steps: steps
            ) { set(\.speed, $0) }
        }
        .font(.caption)
        .controlSize(.small)
    }
}

/// One effect: a checkbox, and its sliders while it is on.
struct KaraokeEffectRow: View {
    let title: String
    let help: String
    let hasIntensity: Bool
    let look: KaraokeOptionLook
    @Binding var amount: KaraokeEffectAmount?
    let steps: KaraokeChoiceSteps

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            KaraokePictureToggle(title: title, help: help, look: look, isOn: Binding(get: { amount != nil }, set: { isOn in
                let before = steps.now
                amount = isOn ? KaraokeEffectAmount() : nil
                steps.settle(before)
            }))
            if let shown = amount {
                KaraokeAmountSliders(title: title, amount: shown, hasIntensity: hasIntensity, steps: steps) { amount?[keyPath: $0] = $1 }
                    .padding(.leading, Space.xl)
            }
        }
    }
}

/// A slider with its name and value, for a `Grid`. All of a drag is one change.
struct KaraokeSliderRow: View {
    enum Format {
        case percent, times
        /// 19i: in steps of a few milliseconds.
        case milliseconds(step: Double)
        // 19n
        case seconds
        /// The number of a signature effect, which is not a share of 1.
        case amount(KaraokeSignatureDial.Unit, step: Double)

        func text(_ value: Double) -> String {
            switch self {
            case .percent: value.formatted(.percent.precision(.fractionLength(0)))
            case .times: "\(value.formatted(.number.precision(.fractionLength(0...2))))×"
            case .milliseconds: "\(value.formatted(.number.precision(.fractionLength(0)).grouping(.never))) ms"
            case .seconds: "\(value.formatted(.number.precision(.fractionLength(1)))) s"
            case .amount(let unit, _): value.formatted(.number.precision(.fractionLength(0...1)).grouping(.never)) + Self.sign(of: unit)
            }
        }

        private static func sign(of unit: KaraokeSignatureDial.Unit) -> String {
            switch unit {
            case .degrees: "°"
            case .percent: "%"
            case .pixels: " px"
            case .milliseconds: " ms"
            case .count: ""
            }
        }

        /// Steps of 5 %, or of a few milliseconds.
        func rounded(_ value: Double) -> Double {
            switch self {
            case .percent, .times: (value * 20).rounded() / 20
            case .milliseconds(let step), .amount(_, let step): (value / step).rounded() * step
            case .seconds: (value * 10).rounded() / 10
            }
        }
    }

    let name: String
    /// Of what the slider belongs to.
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let help: String
    let format: Format
    let steps: KaraokeChoiceSteps
    let set: @MainActor (Double) -> Void
    @State private var beforeDrag: KaraokeAnimationChoice?

    var body: some View {
        GridRow {
            Text(name)
                .foregroundStyle(.secondary)
                // The same for one slider and for two, so all of them start in one line.
                .frame(minWidth: Space.section + Space.xl, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: Binding(get: { value }, set: { new in
                // Without the marks that a slider with steps has.
                let rounded = format.rounded(new)
                guard rounded != value else { return }
                let before = steps.now
                set(rounded)
                if beforeDrag == nil { steps.settle(before) }
            }), in: range) { isDragging in
                if isDragging { beforeDrag = steps.now } else { settle() }
            }
            // 20b: a drag can be the last thing before the slider is gone.
            .onDisappear(perform: settle)
            .accessibilityLabel("\(title) \(name)")
            .accessibilityValue(format.text(value))
            .help(help)
            Text(format.text(value))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
                .frame(minWidth: LayoutMetric.classicNumberWidth, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    private func settle() {
        guard let before = beforeDrag else { return }
        beforeDrag = nil
        steps.settle(before)
    }
}

/// A color to mix. The video follows every shade, and all of them are one change once the color rests.
struct KaraokeShadeWell: View {
    let title: String
    let help: String
    let hex: String
    let steps: KaraokeChoiceSteps
    let set: @MainActor (String) -> Void
    @State private var beforeShades: KaraokeAnimationChoice?

    var body: some View {
        ColorPicker(title, selection: Binding(get: { KaraokeThemeColors.color(hex) }, set: { color in
            let new = CharacterDialogueStyleOverride.hexString(from: ASSColor(cgColor: color))
            guard new.caseInsensitiveCompare(hex) != .orderedSame else { return }
            if beforeShades == nil { beforeShades = steps.now }
            set(new)
        }), supportsOpacity: false)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel(title)
        .help(help)
        .task(id: hex) {
            guard beforeShades != nil else { return }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            settle()
        }
        .onDisappear(perform: settle)
    }

    private func settle() {
        guard let before = beforeShades else { return }
        beforeShades = nil
        steps.settle(before)
    }
}
