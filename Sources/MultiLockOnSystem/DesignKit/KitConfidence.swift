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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.sm) {
                indicators
                buttons
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                indicators
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.sm) { buttons }
                    VStack(alignment: .leading, spacing: Space.xs) { buttons }
                }
            }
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
    }
}

extension KitCueReviewControls {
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
