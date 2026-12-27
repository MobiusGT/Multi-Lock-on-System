import MultiLockOnSystemKit
import SwiftUI

/// Custom DesignKit Component #2 (`design/KIT.md`):
/// Compact, high-contrast inline word/character diff strip comparing Stage 1 Engine A (Apple Vision)
/// against Stage 2 Engine B (Vision LLM), supporting Light, Dark, Increase Contrast, and
/// Differentiate Without Color accessibility modes.
struct OCRDiffStrip: View {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.kitForcedState) private var forcedState

    let engineAText: String
    let engineBText: String
    let compact: Bool

    let first: EngineDisplayName
    let second: EngineDisplayName
    let canChoose: Bool
    let choose: ((String) -> Void)?

    init(
        engineAText: String, engineBText: String, compact: Bool = false,
        first: EngineDisplayName = EngineDisplayName("Apple Vision"), second: EngineDisplayName = EngineDisplayName("Vision LLM"),
        canChoose: Bool = false, choose: ((String) -> Void)? = nil
    ) {
        self.engineAText = engineAText
        self.engineBText = engineBText
        self.compact = compact
        self.first = first
        self.second = second
        self.canChoose = canChoose
        self.choose = choose
    }

    private var isDisabledState: Bool {
        forcedState == .disabled
    }

    private var borderColor: Color {
        switch forcedState {
        case .selected, .focused: Palette.accent
        case .hover: Surface.hairline.opacity(1.5)
        default: Surface.hairline
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)

        let spans = SubtitleCleanupEngine.computeInlineDiff(engineA: engineAText, engineB: engineBText)
        let changes = spans.count { $0.kind != .equal }
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Label("OCR Comparison", systemImage: "arrow.left.arrow.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if engineAText == engineBText {
                    Label("Exact match", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Surface.success)
                } else if changes > 0 {
                    Text("\(changes) token \(changes == 1 ? "change" : "changes")")
                        .monospacedDigit()
                        .foregroundStyle(Surface.warning)
                }
            }
            .font(.caption)

            if engineAText != engineBText, let choose {
                candidate(first, text: engineAText, added: false, choose: choose)
                candidate(second, text: engineBText, added: true, choose: choose)
            } else if !compact {
                HStack(spacing: Space.sm) {
                    legendChip(prefix: "−", label: first.short, fill: KitInk.diffRemoved, ink: KitInk.exclusionMask)
                        .help(first.raw)
                    legendChip(prefix: "+", label: second.short, fill: KitInk.diffAdded, ink: KitInk.bottomZone)
                        .help(second.raw)
                }
            }

            if !spans.isEmpty {
                Text(attributedDiffString(spans))
                    .font(compact ? .caption : .callout)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(accessibilitySummary)
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: (forcedState == .selected || forcedState == .focused) ? 2 : 1))
        .opacity(isDisabledState ? 0.55 : 1.0)
    }

    private func candidate(_ name: EngineDisplayName, text: String, added: Bool, choose: @escaping (String) -> Void) -> some View {
        let missing = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button {
            choose(text)
        } label: {
            VStack(alignment: .leading, spacing: Space.xs) {
                legendChip(
                    prefix: added ? "+" : "−", label: name.short,
                    fill: added ? KitInk.diffAdded : KitInk.diffRemoved, ink: added ? KitInk.bottomZone : KitInk.exclusionMask
                )
                Text(missing ? "No text detected" : text)
                    .font(.callout)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .disabled(!canChoose || missing || isDisabledState)
        .help(name.raw)
        .accessibilityLabel("Use \(name.short)")
        .accessibilityValue(missing ? "No text detected" : text)
    }

    private func legendChip(prefix: String, label: String, fill: Color, ink: Color) -> some View {
        HStack(spacing: 2) {
            Text(prefix)
                .font(.caption2.weight(.bold))
                .foregroundStyle(ink)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Space.xs)
        .padding(.vertical, 2)
        .background(fill, in: Capsule())
    }

    private func attributedDiffString(_ spans: [OCRDiffSpan]) -> AttributedString {
        var result = AttributedString()
        var previousKind: OCRDiffSpan.Kind? = nil
        for span in spans {
            if !differentiateWithoutColor,
               previousKind == .removed && span.kind == .added
            {
                result.append(AttributedString("\u{2009}"))
            }

            let displayText: String
            switch span.kind {
            case .equal:
                displayText = span.text
            case .removed:
                displayText = differentiateWithoutColor ? "[- \(span.text)]" : span.text
            case .added:
                displayText = differentiateWithoutColor ? "[+ \(span.text)]" : span.text
            }

            var piece = AttributedString(displayText)
            switch span.kind {
            case .equal:
                piece.foregroundColor = .primary
            case .removed:
                piece.foregroundColor = KitInk.exclusionMask
                piece.backgroundColor = KitInk.diffRemoved
                piece.strikethroughStyle = .single
            case .added:
                piece.foregroundColor = KitInk.bottomZone
                piece.backgroundColor = KitInk.diffAdded
                piece.underlineStyle = differentiateWithoutColor ? .single : nil
            }
            result.append(piece)
            previousKind = span.kind
        }
        return result
    }

    private var accessibilitySummary: String {
        if engineAText == engineBText {
            return "\(first.short) and \(second.short) match exactly: \(engineBText)"
        }
        return "OCR comparison: \(first.short) read \(engineAText). \(second.short) read \(engineBText)."
    }
}
