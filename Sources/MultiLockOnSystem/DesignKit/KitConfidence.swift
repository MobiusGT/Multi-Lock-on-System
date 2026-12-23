import MultiLockOnSystemKit
import SwiftUI

extension KitInk {
    static func confidenceOutline(_ confidence: Stage2ConfidenceTier) -> Color {
        switch confidence {
        case .high: Surface.success
        case .medium: Surface.warning
        case .low: Surface.danger
        }
    }
}

extension View {
    /// Keep the native field or card border when there is no text score.
    func kitConfidenceOutline(_ confidence: Stage2ConfidenceTier?, radius: CGFloat = Radius.md) -> some View {
        overlay {
            if let confidence {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(KitInk.confidenceOutline(confidence), lineWidth: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Approval affects export comments independently of the scores and Verify state.
struct KitCueReviewControls: View {
    let confidence: Stage2ConfidenceTier?
    var confidenceHelp: String? = nil
    let timingWarning: String?
    let textApproved: Bool
    let timingApproved: Bool
    let toggleText: @MainActor () -> Void
    let toggleTiming: @MainActor () -> Void

    var body: some View {
        ReviewControlsLayout {
            indicators
            buttons
        }
        .font(.caption)
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    @ViewBuilder
    private var indicators: some View {
        if let confidence {
            Label("\(confidence.rawValue.capitalized) text confidence", systemImage: "text.badge.checkmark")
                .foregroundStyle(KitInk.confidenceOutline(confidence))
                .help(confidenceHelp ?? "Confidence in the subtitle text, independent of timing.")
        }
        if let timingWarning {
            StatusBadge(title: "Low timing confidence", symbol: "clock.badge.exclamationmark", tone: .warning)
                .help(timingWarning)
                .accessibilityHint(timingWarning)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Button(action: toggleText) {
            Label(
                textApproved ? "Text Approved" : "Approve Text",
                systemImage: textApproved ? "checkmark.circle.fill" : "textformat"
            )
        }
        .tint(textApproved ? Surface.success : nil)
        .help(
            textApproved
                ? "Remove text approval. Edited text still omits the low-confidence text comment."
                : "Omit the low-confidence text comment from .ass export without editing the text. Timing stays unchanged."
        )
        .kitMotion(.snappy, value: textApproved)
        .layoutValue(key: ReviewControlsLayout.Action.self, value: true)

        Button(action: toggleTiming) {
            Label(
                timingApproved ? "Timing Approved" : "Approve Timing",
                systemImage: timingApproved ? "checkmark.circle.fill" : "clock"
            )
        }
        .tint(timingApproved ? Surface.success : nil)
        .help(
            timingApproved
                ? "Remove timing approval. Edited timing still omits the low-confidence timing comment."
                : "Omit the low-confidence timing comment from .ass export without editing the times. Text stays unchanged."
        )
        .kitMotion(.snappy, value: timingApproved)
        .layoutValue(key: ReviewControlsLayout.Action.self, value: true)
    }
}

/// The scores and the two buttons in one row, or each score in a row of its own above the buttons, which are below each other in
/// the narrowest place. 18h: `ViewThatFits` would keep three copies of the buttons, and every card of a list has them.
private nonisolated struct ReviewControlsLayout: Layout {
    struct Action: LayoutValueKey { static let defaultValue = false }

    /// The rows from the top, each with the parts next to each other.
    private func rows(_ subviews: Subviews, _ sizes: [CGSize], width: CGFloat?) -> [[Int]] {
        let all = Array(subviews.indices), actions = all.filter { subviews[$0][Action.self] }
        func fits(_ parts: [Int]) -> Bool { self.width(of: parts, sizes) <= (width ?? .infinity) + 0.5 }
        if fits(all) { return [all] }
        return all.filter { !actions.contains($0) }.map { [$0] } + (fits(actions) ? [actions] : actions.map { [$0] })
    }

    private func width(of parts: [Int], _ sizes: [CGSize]) -> CGFloat {
        parts.map { sizes[$0].width }.reduce(0, +) + Space.sm * CGFloat(max(0, parts.count - 1))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }, rows = rows(subviews, sizes, width: proposal.width)
        return CGSize(
            width: rows.map { width(of: $0, sizes) }.max() ?? 0,
            height: rows.map { $0.map { sizes[$0].height }.max() ?? 0 }.reduce(0, +) + Space.xs * CGFloat(max(0, rows.count - 1))
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        for row in rows(subviews, sizes, width: bounds.width) {
            let height = row.map { sizes[$0].height }.max() ?? 0
            var x = bounds.minX
            for part in row {
                subviews[part].place(at: CGPoint(x: x, y: y + height / 2), anchor: .leading, proposal: .init(sizes[part]))
                x += sizes[part].width + Space.sm
            }
            y += height + Space.xs
        }
    }
}

extension KitCueReviewControls {
    /// What the controls show, without what they do.
    struct Values: Equatable {
        let confidence: Stage2ConfidenceTier?
        let timingWarning: String?
        let textApproved: Bool
        let timingApproved: Bool
    }

    init(_ values: Values, toggleText: @escaping @MainActor () -> Void, toggleTiming: @escaping @MainActor () -> Void) {
        self.init(
            confidence: values.confidence, timingWarning: values.timingWarning, textApproved: values.textApproved,
            timingApproved: values.timingApproved, toggleText: toggleText, toggleTiming: toggleTiming
        )
    }

    init(
        cue: SubtitleCue,
        toggleText: @escaping @MainActor () -> Void,
        toggleTiming: @escaping @MainActor () -> Void
    ) {
        // Stage 1 alone has no score. Match the active-job import in AppModel+SubCompare.
        let reason = cue.timingWarningReason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let warning = reason.isEmpty ? "Check the cue’s start and end times before export." : reason
        self.init(
            confidence: cue.engineBText.isEmpty ? nil : Stage2ConfidenceTier(score: cue.stage2Confidence),
            timingWarning: cue.hasLowTimingConfidence ? warning : nil,
            textApproved: cue.userApprovedText,
            timingApproved: cue.userApprovedTiming,
            toggleText: toggleText,
            toggleTiming: toggleTiming
        )
    }
}
