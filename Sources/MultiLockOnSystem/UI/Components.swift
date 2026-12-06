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
    let secondaryActionTitle: String?
    let secondaryActionHelp: String
    let secondaryAction: (() -> Void)?
    let action: () -> Void

    init(
        symbol: String,
        title: String,
        detail: String?,
        tone: StatusTone,
        actionTitle: String,
        actionHelp: String,
        secondaryActionTitle: String? = nil,
        secondaryActionHelp: String = "",
        secondaryAction: (() -> Void)? = nil,
        action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.title = title
        self.detail = detail
        self.tone = tone
        self.actionTitle = actionTitle
        self.actionHelp = actionHelp
        self.secondaryActionTitle = secondaryActionTitle
        self.secondaryActionHelp = secondaryActionHelp
        self.secondaryAction = secondaryAction
        self.action = action
    }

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

            if let secondaryTitle = secondaryActionTitle, let secondaryAction {
                Button(secondaryTitle, action: secondaryAction)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(secondaryActionHelp)
            }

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

/// Full-row clickable disclosure control so clicking anywhere on the chevron,
/// label, or trailing empty row area toggles expansion cleanly.
struct FullRowDisclosure<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let collapsedTitle: String?
    let helpText: String
    @Binding var isExpanded: Bool
    private let content: Content

    init(
        _ title: String,
        collapsedTitle: String? = nil,
        help: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.collapsedTitle = collapsedTitle
        self.helpText = help
        self._isExpanded = isExpanded
        self.content = content()
    }

    private var activeLabel: String {
        if isExpanded { return title }
        return collapsedTitle ?? title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Button {
                withAnimation(Motion.quick(reduceMotion: reduceMotion)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: Space.sm) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: Space.md, alignment: .center)
                    Text(activeLabel)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Spacer(minLength: Space.sm)
                }
                .padding(.vertical, Space.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(helpText)
            .accessibilityLabel(activeLabel)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

            if isExpanded {
                VStack(alignment: .leading, spacing: Space.sm) {
                    content
                }
                .padding(.leading, Space.xl)
                .transition(.opacity)
            }
        }
    }
}

/// Renders a native Picker when multiple options exist, or a clean static read-only
/// value label when `options.count <= 1` (eliminating pointless single-item dropdowns).
struct AdaptiveOptionPicker<Option: Hashable>: View {
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String
    let helpText: String

    init(
        _ title: String,
        options: [Option],
        selection: Binding<Option>,
        help: String,
        label: @escaping (Option) -> String
    ) {
        self.title = title
        self.options = options
        self._selection = selection
        self.helpText = help
        self.label = label
    }

    var body: some View {
        if options.count <= 1 {
            LabeledContent(title) {
                Text(options.first.map(label) ?? label(selection))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(Surface.card, in: RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    .help(helpText)
            }
            .help(helpText)
        } else {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.self) { option in
                    Text(label(option)).tag(option)
                }
            }
            .help(helpText)
        }
    }
}

/// Compact `info.circle` popover button for explaining non-obvious settings and workflows.
struct InfoPopoverButton: View {
    let title: String
    let message: String
    let linkTitle: String?
    let linkURL: URL?
    @State private var isPresented = false

    init(
        title: String,
        message: String,
        linkTitle: String? = nil,
        linkURL: URL? = nil
    ) {
        self.title = title
        self.message = message
        self.linkTitle = linkTitle
        self.linkURL = linkURL
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help("Learn more about \(title)")
        .accessibilityLabel("Info about \(title)")
        .popover(isPresented: $isPresented, arrowEdge: .trailing) {
            VStack(alignment: .leading, spacing: Space.sm) {
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let linkTitle, let linkURL {
                    Link(destination: linkURL) {
                        Label(linkTitle, systemImage: "arrow.up.right.square")
                            .font(.callout.weight(.medium))
                    }
                    .padding(.top, Space.xs)
                }
            }
            .padding(Space.lg)
            .frame(width: LayoutMetric.sheetCompact - Space.xxl)
        }
    }
}
