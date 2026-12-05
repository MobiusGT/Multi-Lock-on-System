import SwiftUI

/// Semantic badge tone paired with an SF Symbol and text (never color alone).
enum StatusTone: Equatable {
    case neutral
    case ready
    case warning
    case error
    case info

    var foreground: Color {
        switch self {
        case .neutral: .secondary
        case .ready: Surface.success
        case .warning: Surface.warning
        case .error: Surface.danger
        case .info: Surface.info
        }
    }

    var fill: Color {
        switch self {
        case .neutral: Surface.card
        case .ready: Surface.successFill
        case .warning: Surface.warningFill
        case .error: Surface.dangerFill
        case .info: Surface.infoFill
        }
    }
}

/// Compact capsule status pill combining an SF Symbol with concise status text.
struct StatusBadge: View {
    let title: String
    let symbol: String
    let tone: StatusTone

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.medium))
            .foregroundStyle(tone.foreground)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, 2)
            .background(tone.fill, in: Capsule())
            .lineLimit(1)
    }
}

/// Quiet non-blocking inline banner for workspace readiness or advisory notices.
struct InlineBanner: View {
    let symbol: String
    let title: String
    let detail: String?
    let tone: StatusTone
    let actionTitle: String
    let actionHelp: String
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        HStack(alignment: .center, spacing: Space.md) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(tone.foreground)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: Space.sm)

            Button(actionTitle, action: action)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help(actionHelp)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .background(tone.fill, in: shape)
        .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}

/// Neutral translucent card surface aligned to the 4 pt grid.
struct SectionCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        content
            .padding(Space.lg)
            .background(Surface.card, in: shape)
            .overlay(shape.strokeBorder(Surface.hairline, lineWidth: 1))
    }
}
