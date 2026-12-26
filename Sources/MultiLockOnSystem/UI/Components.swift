import MultiLockOnSystemKit
import SwiftUI

/// Semantic badge tone paired with an SF Symbol and text (never color alone).
enum StatusTone: Equatable {
    case neutral
    case ready
    case warning
    case error
    case info
    case sign
    case opening
    case ending
    case karaoke

    var foreground: Color {
        switch self {
        case .neutral: .secondary
        case .ready: Surface.success
        case .warning: Surface.warning
        case .error: Surface.danger
        case .info: Surface.info
        case .sign: Surface.sign
        case .opening: Surface.opening
        case .ending: Surface.ending
        case .karaoke: Surface.karaoke
        }
    }

    var fill: Color {
        switch self {
        case .neutral: Surface.card
        case .ready: Surface.successFill
        case .warning: Surface.warningFill
        case .error: Surface.dangerFill
        case .info: Surface.infoFill
        case .sign: Surface.signFill
        case .opening: Surface.openingFill
        case .ending: Surface.endingFill
        case .karaoke: Surface.karaokeFill
        }
    }
}

/// Compact capsule status pill combining an SF Symbol with concise status text.
struct StatusBadge: View {
    let title: String
    let symbol: String
    let tone: StatusTone
    /// Another color for the symbol, when it says something of its own.
    var symbolTone: StatusTone?

    var body: some View {
        Label { Text(title) } icon: { Image(systemName: symbol).foregroundStyle((symbolTone ?? tone).foreground) }
            .font(.caption.weight(.medium))
            .foregroundStyle(tone.foreground)
            .padding(.horizontal, Space.sm)
            .padding(.vertical, 2)
            .background(tone.fill, in: Capsule())
            .kitMotion(.snappy, value: title)
            .lineLimit(1)
    }
}

/// Consistent model tier badge row pairing Local / Free API / Paid API with named flagship tier badges
/// such as **Helium** (`gemini-helium`) wherever local/cloud tier indicators appear.
struct ModelTierBadges: View {
    let modelID: String
    let local: Bool
    var showAccessBadge: Bool = true
    var showPrivacyPopover: Bool = false

    var body: some View {
        let descriptor = HostedModelDescriptor(id: modelID, local: local)
        let tier = descriptor.pricingTier
        HStack(spacing: Space.xs) {
            if let flagshipTier = descriptor.tierBadgeTitle {
                StatusBadge(
                    title: flagshipTier,
                    symbol: "sparkles",
                    tone: .ready
                )
                .help("Gemini \(flagshipTier) tier — 1M context, up to 64K output, supports Minimal–XHigh thinking levels")
            }
            if showAccessBadge {
                StatusBadge(
                    title: tier.badgeTitle,
                    symbol: local ? "desktopcomputer" : (tier == .optionalFreeAPI ? "gift" : "creditcard"),
                    tone: local ? .neutral : .info
                )
                .help(descriptor.freeTierSummary ?? (local ? "Local or LAN inference" : "Requires paid API access"))
            }
            if showPrivacyPopover && !local {
                InfoPopoverButton(
                    title: "API Access & Privacy",
                    message: (descriptor.freeTierSummary ?? "Plan for paid API access.") +
                        "\n\nFree API indicates an available plan. Your key determines billing. Google AI Studio’s Free Tier is rate-limited. Google says Free Tier data may be used to improve Google products. Standard Paid Tier data is excluded from product improvement."
                )
            }
        }
    }
}

/// Quiet non-blocking inline banner for workspace readiness or advisory notices.
/// 19f-1: an error also offers **Copy Details** and **Open Log**.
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

    /// For a notice with one or two actions.
    init(_ notice: EpisodeNotice) {
        let second = notice.actions.count > 1 ? notice.actions[0] : nil, main = notice.actions.last
        self.init(
            symbol: notice.symbol, title: notice.title, detail: notice.detail, tone: notice.tone, actionTitle: main?.title ?? "",
            actionHelp: main?.help ?? "", secondaryActionTitle: second?.title, secondaryActionHelp: second?.help ?? "",
            secondaryAction: second.map { action in { action.run() } }, action: { main?.run() }
        )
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
                    Text(tone == .error ? DiagnosticRedactor.redact(detail) : detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                    if tone == .error { DiagnosticActions(title: title, detail: detail) }
                }
            }

            Spacer(minLength: Space.sm)

            if let secondaryTitle = secondaryActionTitle, let secondaryAction {
                Button(secondaryTitle, action: secondaryAction)
                    .fixedSize()
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help(secondaryActionHelp)
            }

            Button(actionTitle, action: action)
                .fixedSize()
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

/// Lays views out left to right at their ideal width and starts a new line when the next one does not fit.
/// `.rowTrailing()` pushes a view, and what follows it, to the right end of its line. A view without a size leaves no gap.
nonisolated struct WrappingRow: Layout {
    let spacing: CGFloat

    struct Trailing: LayoutValueKey { static let defaultValue = false }
    /// 18m: goes below the other views as soon as one line is not enough for all of them.
    struct Below: LayoutValueKey { static let defaultValue = false }
    /// 18o: counts with its smallest size, and gets the room that the others leave in its line.
    struct Filling: LayoutValueKey { static let defaultValue = false }

    /// 18d: the lines for one width. SwiftUI asks for the same width several times, and a row can hold another one.
    struct Cache {
        fileprivate var ideal: [CGSize]?
        fileprivate var lines: [CGFloat: [Line]] = [:]
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        // SwiftUI asks for the smallest size with a zero width. One item per line would answer with a
        // height that no page can give, so report a single line.
        if proposal.width == 0 {
            let sizes = subviews.map { $0.sizeThatFits(.zero) }
            return CGSize(width: sizes.map(\.width).max() ?? 0, height: sizes.map(\.height).max() ?? 0)
        }
        let lines = lines(for: subviews, width: proposal.width ?? .infinity, cache: &cache)
        // A trailing view needs the whole row, once the row has a width to offer.
        let fills = subviews.contains { $0[Trailing.self] }
        let widest = lines.map(\.width).max() ?? 0
        let limit = proposal.width ?? .infinity
        return CGSize(
            // The hair of tolerance in `lines(for:width:)` must not widen the page.
            width: max(widest <= limit + 0.5 ? min(widest, limit) : widest, fills ? proposal.replacingUnspecifiedDimensions(by: .zero).width : 0),
            height: lines.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, lines.count - 1))
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        let lines = lines(for: subviews, width: bounds.width, cache: &cache)
        for (subview, size) in zip(subviews, cache.ideal ?? []) where size == .zero { subview.place(at: bounds.origin, proposal: .unspecified) }
        var y = bounds.minY
        for line in lines {
            var x = bounds.minX
            for (index, size) in line.items {
                if subviews[index][Trailing.self] { x = max(x, bounds.maxX - line.width(from: index, spacing: spacing)) }
                subviews[index].place(at: CGPoint(x: x, y: y + line.height / 2), anchor: .leading, proposal: .init(size))
                x += size.width + spacing
            }
            y += line.height + spacing
        }
    }

    fileprivate struct Line {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0

        func width(from index: Int, spacing: CGFloat) -> CGFloat {
            let rest = items.filter { $0.index >= index }
            return rest.map(\.size.width).reduce(0, +) + spacing * CGFloat(max(0, rest.count - 1))
        }
    }

    private func lines(for subviews: Subviews, width: CGFloat, cache: inout Cache) -> [Line] {
        if let known = cache.lines[width] { return known }
        let ideal = cache.ideal ?? subviews.map { $0.sizeThatFits($0[Filling.self] ? .zero : .unspecified) }
        cache.ideal = ideal
        var lines: [Line] = []
        let shown = subviews.indices.filter { ideal[$0] != .zero }
        let isOneLine = shown.map { ideal[$0].width }.reduce(0, +) + spacing * CGFloat(max(0, shown.count - 1)) <= width + 0.5
        let below = isOneLine ? [] : shown.filter { subviews[$0][Below.self] }
        for index in shown.filter({ !below.contains($0) }) + below {
            var size = ideal[index]
            if size.width > width { size = subviews[index].sizeThatFits(.init(width: width, height: nil)) }
            // Layout rounds widths, so a line that fits exactly may measure a hair wider here.
            if let last = lines.last, index != below.first, last.width + spacing + size.width <= width + 0.5 {
                lines[lines.count - 1].width += spacing + size.width
            } else {
                lines.append(Line(width: size.width))
            }
            lines[lines.count - 1].items.append((index, size))
            lines[lines.count - 1].height = max(lines[lines.count - 1].height, size.height)
        }
        for (place, line) in lines.enumerated() where width.isFinite {
            guard let item = line.items.firstIndex(where: { subviews[$0.index][Filling.self] }) else { continue }
            let old = line.items[item].size
            let size = subviews[line.items[item].index].sizeThatFits(.init(width: old.width + max(0, width - line.width), height: nil))
            lines[place].items[item].size = size
            lines[place].width += size.width - old.width
        }
        cache.lines[width] = lines
        return lines
    }
}

extension View {
    func rowTrailing() -> some View { layoutValue(key: WrappingRow.Trailing.self, value: true) }

    /// 18m: starts a new line of a `WrappingRow` that is too narrow for one line, together with the other views marked so.
    func rowBelow() -> some View { layoutValue(key: WrappingRow.Below.self, value: true) }

    /// 18o: takes the room that is left in its line of a `WrappingRow`, for a view that can show more or less.
    func rowFilling() -> some View { layoutValue(key: WrappingRow.Filling.self, value: true) }
}

/// A workspace's Clear button. It always asks first, so the alert must say what goes and what stays.
struct ClearContentsButton<Actions: View>: View {
    let title: String
    let isDisabled: Bool
    let help: String
    let message: String
    @ViewBuilder let actions: Actions
    @State private var isConfirming = false

    var body: some View {
        Button(title, systemImage: "trash") { isConfirming = true }
            .controlSize(.small)
            .fixedSize()
            .disabled(isDisabled)
            .help(help)
            .alert("\(title)?", isPresented: $isConfirming) {
                actions
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(message)
            }
    }
}

extension ClearContentsButton where Actions == Button<Text> {
    init(_ title: String, isDisabled: Bool, help: String, message: String, action: @escaping @MainActor () -> Void) {
        self.init(title: title, isDisabled: isDisabled, help: help, message: message) {
            Button(title, role: .destructive, action: action)
        }
    }
}

/// A control row that wraps on narrow pages. Views keep their identity, so shortcuts and popovers exist once.
/// Leave out any `Spacer` while `wraps` is true.
struct AdaptiveRow<Content: View>: View {
    let wraps: Bool
    @ViewBuilder let content: Content

    var body: some View {
        let layout = wraps ? AnyLayout(WrappingRow(spacing: Space.sm)) : AnyLayout(HStackLayout(spacing: Space.sm))
        layout { content }
    }
}

/// Full-row clickable disclosure control so clicking anywhere on the chevron,
/// label, or trailing empty row area toggles expansion cleanly.
struct FullRowDisclosure<Content: View>: View {
    let title: String
    let collapsedTitle: String?
    let helpText: String
    @Binding var isExpanded: Bool
    /// 20n-QA2: beside the title, such as a picture of what is inside.
    private let accessory: AnyView?
    private let content: Content

    init(
        _ title: String,
        collapsedTitle: String? = nil,
        help: String,
        isExpanded: Binding<Bool>,
        accessory: AnyView? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.collapsedTitle = collapsedTitle
        self.helpText = help
        self._isExpanded = isExpanded
        self.accessory = accessory
        self.content = content()
    }

    private var activeLabel: String {
        if isExpanded { return title }
        return collapsedTitle ?? title
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Button {
                isExpanded.toggle()
            } label: {
                HStack(spacing: Space.sm) {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: Space.md, alignment: .center)
                    if let accessory { accessory }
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
        .kitMotion(.smooth, value: isExpanded)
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
    /// Shown by the closed control when the full label does not fit. The open menu keeps the full labels.
    let closedLabel: ((Option) -> String)?
    /// Always shown by the closed control, for a row that lists the rest of the label below it.
    let currentValueLabel: ((Option) -> String)?

    init(
        _ title: String,
        options: [Option],
        selection: Binding<Option>,
        help: String,
        closedLabel: ((Option) -> String)? = nil,
        currentValueLabel: ((Option) -> String)? = nil,
        label: @escaping (Option) -> String
    ) {
        self.closedLabel = closedLabel
        self.currentValueLabel = currentValueLabel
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
        } else if let closedLabel {
            ViewThatFits(in: .horizontal) {
                picker
                    .fixedSize()
                Menu(closedLabel(selection)) {
                    picker
                        .pickerStyle(.inline)
                        .labelsHidden()
                }
                .fixedSize()
                .accessibilityLabel(title)
                .accessibilityValue(label(selection))
            }
            .help(helpText)
        } else {
            picker
                .help(helpText)
        }
    }

    @ViewBuilder
    private var picker: some View {
        if let currentValueLabel {
            Picker(title, selection: $selection) {
                choices
            } currentValueLabel: {
                Text(currentValueLabel(selection))
            }
        } else {
            Picker(title, selection: $selection) {
                choices
            }
        }
    }

    private var choices: some View {
        ForEach(options, id: \.self) { option in
            Text(label(option)).tag(option)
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
