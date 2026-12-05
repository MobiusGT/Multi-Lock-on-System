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

    init(engineAText: String, engineBText: String, compact: Bool = false) {
        self.engineAText = engineAText
        self.engineBText = engineBText
        self.compact = compact
    }

    private var spans: [OCRDiffSpan] {
        SubtitleCleanupEngine.computeInlineDiff(engineA: engineAText, engineB: engineBText)
    }

    private var changeCount: Int {
        spans.filter { $0.kind != .equal }.count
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

        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                Label("A/B Diff", systemImage: "arrow.left.arrow.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                if engineAText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("Engine A missed cue — recovered by Engine B")
                        .font(.caption)
                        .foregroundStyle(Surface.info)
                } else if changeCount == 0 {
                    Label("Exact match", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(Surface.success)
                } else {
                    Text("\(changeCount) token \(changeCount == 1 ? "change" : "changes")")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(Surface.warning)
                }

                Spacer(minLength: Space.sm)

                if !compact && changeCount > 0 {
                    HStack(spacing: Space.sm) {
                        legendChip(prefix: "−", label: "Engine A", fill: KitInk.diffRemoved, ink: KitInk.exclusionMask)
                        legendChip(prefix: "+", label: "Engine B", fill: KitInk.diffAdded, ink: KitInk.bottomZone)
                    }
                }
            }

            if !spans.isEmpty {
                Text(attributedDiffString)
                    .font(compact ? .caption : .callout)
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: (forcedState == .selected || forcedState == .focused) ? 2 : 1))
        .opacity(isDisabledState ? 0.55 : 1.0)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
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

    private var attributedDiffString: AttributedString {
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
        if engineAText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Engine A missed this cue. Engine B transcribed: \(engineBText)"
        }
        if changeCount == 0 {
            return "Engine A and Engine B match exactly: \(engineBText)"
        }
        return "OCR comparison: Engine A read \(engineAText). Engine B read \(engineBText)."
    }
}
