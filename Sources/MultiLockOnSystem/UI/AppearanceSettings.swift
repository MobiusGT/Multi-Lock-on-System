import MultiLockOnSystemKit
import SwiftUI

/// Settings > Appearance: accent color and dynamic standby/active Dock icon mode.
/// Light and dark mode follow macOS System Settings.
struct AppearanceSettings: View {
    @Environment(\.undoManager) private var undoManager
    @Bindable private var store = ThemeStore.shared
    @Bindable private var iconController = AppIconController.shared

    var body: some View {
        Section {
            AccentPreview()
                .padding(.vertical, Space.xs)

            LabeledContent("Accent color") {
                VStack(alignment: .trailing, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        ForEach(Theme.all) { theme in
                            AccentSwatch(theme: theme, selected: store.themeID == theme.id) {
                                chooseAccent(theme.id)
                            }
                        }
                    }
                    Text(store.theme.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Accent")
        } footer: {
            Text("Light and dark appearance follow macOS System Settings.")
        }

        Section {
            DockIconPreviewStrip(
                activeState: iconController.resolvedState,
                standbyImage: iconController.standbyPreviewImage,
                activeImage: iconController.activeDockImage
            )
            .padding(.vertical, Space.xs)

            Picker(
                "Dock icon mode",
                selection: Binding(
                    get: { iconController.mode },
                    set: { iconController.setMode($0, undoManager: undoManager) }
                )
            ) {
                ForEach(DockIconMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.radioGroup)
        } header: {
            Text("Dock Icon")
        } footer: {
            Text(iconController.mode.summary)
        }
    }

    private func chooseAccent(_ newID: String) {
        let previous = store.themeID
        guard previous != newID else { return }
        store.themeID = newID
        undoManager?.registerUndo(withTarget: store) { themeStore in
            themeStore.themeID = previous
        }
        undoManager?.setActionName("Change Accent Color")
    }
}

/// Visual preview comparing the dark green standby icon and orange/yellow/red active lock-on icon.
private struct DockIconPreviewStrip: View {
    @Environment(\.appearsActive) private var appearsActive
    let activeState: DockIconState
    let standbyImage: NSImage?
    let activeImage: NSImage?

    var body: some View {
        HStack(spacing: Space.md) {
            iconTile(
                title: "Standby",
                subtitle: "Closed / Idle",
                image: standbyImage,
                fallbackSymbol: "scope",
                isCurrent: activeState == .standby
            )
            iconTile(
                title: "Active Lock-on",
                subtitle: "Running / Extracting",
                image: activeImage,
                fallbackSymbol: "target",
                isCurrent: activeState == .active
            )
        }
    }

    private func iconTile(
        title: String,
        subtitle: String,
        image: NSImage?,
        fallbackSymbol: String,
        isCurrent: Bool
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
        let borderColor: Color = isCurrent
            ? (appearsActive ? Palette.accent : Surface.hairline)
            : Surface.hairline

        return HStack(spacing: Space.md) {
            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                } else {
                    Image(systemName: fallbackSymbol)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: LayoutMetric.iconPreviewSize, height: LayoutMetric.iconPreviewSize)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title)
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                StatusBadge(
                    title: isCurrent ? "Active in Dock" : "Inactive",
                    symbol: isCurrent ? "checkmark.circle.fill" : "circle.dashed",
                    tone: isCurrent ? .ready : .neutral
                )
                .fixedSize()
            }
            Spacer(minLength: 0)
        }
        .padding(Space.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Surface.card, in: shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: isCurrent ? 2 : 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) Dock icon, \(subtitle)\(isCurrent ? ", currently active" : "")")
    }
}

/// Sample Multi Lock-on System preview that updates live as the user picks an accent color.
private struct AccentPreview: View {
    private let shape = RoundedRectangle(cornerRadius: Radius.md, style: .continuous)

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            content
        }
        .frame(height: LayoutMetric.previewWellHeight)
        .background(.background, in: shape)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.separator, lineWidth: 1))
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of the accent color")
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.xs) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(.quaternary).frame(width: Space.sm, height: Space.sm)
                }
            }
            .padding(.leading, Space.xs)
            .padding(.bottom, Space.sm)
            sidebarRow("Capture", symbol: "film.stack", selected: true)
            sidebarRow("Review", symbol: "checklist.checked", selected: false)
            sidebarRow("STT", symbol: "captions.bubble", selected: false)
            Spacer(minLength: 0)
        }
        .padding(Space.sm)
        .frame(width: LayoutMetric.previewSidebarWidth)
        .background(.background.secondary)
    }

    private func sidebarRow(_ title: String, symbol: String, selected: Bool) -> some View {
        Label(title, systemImage: symbol)
            .font(.callout)
            .foregroundStyle(selected ? Palette.onAccent : .primary)
            .padding(.horizontal, Space.sm)
            .frame(maxWidth: .infinity, minHeight: Space.xxl, alignment: .leading)
            .background(
                selected ? Palette.accent : .clear,
                in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
            )
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            HStack(alignment: .firstTextBaseline) {
                Text("Flagged Review").font(.headline)
                Spacer()
                Text("3 flagged").font(.caption).foregroundStyle(Palette.accentText)
            }
            cueRow("We lock on before the signal fades.", verified: true)
            cueRow("Check the north relay tower.", verified: false, badge: "OCR Mismatch")
            Spacer(minLength: 0)
            HStack {
                Label("Extract", systemImage: "play.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(Palette.onAccent)
                    .padding(.horizontal, Space.md)
                    .frame(height: Space.xxl)
                    .background(Palette.accent, in: Capsule())
                Spacer()
                Text("STT").font(.caption).foregroundStyle(.secondary)
                Capsule()
                    .fill(Palette.accent)
                    .frame(width: Space.xxl + Space.xs, height: Space.lg)
                    .overlay(alignment: .trailing) {
                        Circle()
                            .fill(.white)
                            .padding(2)
                            .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
                    }
            }
        }
        .padding(Space.md)
    }

    private func cueRow(_ title: String, verified: Bool, badge: String? = nil) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: verified ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(verified ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            Text(title)
                .lineLimit(1)
                .foregroundStyle(verified ? .secondary : .primary)
            Spacer()
            if let badge {
                Text(badge)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Palette.accentText)
                    .padding(.horizontal, Space.sm)
                    .padding(.vertical, 2)
                    .background(Palette.accent.opacity(0.15), in: Capsule())
            }
        }
        .font(.callout)
    }
}

private struct AccentSwatch: View {
    let theme: Theme
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            Circle()
                .fill(fill)
                .frame(width: Space.lg, height: Space.lg)
                .overlay {
                    if selected {
                        Circle().fill(theme.onAccent).frame(width: 6, height: 6) // grid: ok swatch inner dot
                    }
                }
                .overlay(Circle().strokeBorder(.primary.opacity(0.15), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(theme.name)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var fill: AnyShapeStyle {
        if let tint = theme.tint {
            AnyShapeStyle(tint)
        } else {
            AnyShapeStyle(
                AngularGradient(
                    colors: [.red, .orange, .yellow, .green, .blue, .purple, .pink, .red],
                    center: .center
                )
            )
        }
    }
}
