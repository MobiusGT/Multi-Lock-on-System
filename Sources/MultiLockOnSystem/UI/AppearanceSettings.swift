import SwiftUI

enum AppAppearanceMode: String, CaseIterable, Sendable {
    case system, light, dark

    static let storageKey = "appearance.mode"

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct AppearanceSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @AppStorage(AppAppearanceMode.storageKey) private var appearance: AppAppearanceMode = .system
    @Bindable private var store = ThemeStore.shared
    @Bindable private var notifications = NotificationService.shared

    var body: some View {
        @Bindable var model = model
        Section {
            AccentPreview()
                .padding(.vertical, Space.xs)

            AdaptiveOptionPicker(
                "Appearance",
                options: AppAppearanceMode.allCases,
                selection: $appearance,
                help: "Follow macOS or use Light or Dark for all app windows and sheets."
            ) { $0.rawValue.capitalized }
            .pickerStyle(.segmented)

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
            Text("Appearance")
        }

        Section("Viewer") {
            Toggle("HDR Output", isOn: $model.hdrOutputEnabled)
                .help("Use HDR on supported displays in all video previews. Turn off to tone-map HDR to SDR. Exports are unchanged.")
        }

        Section {
            Toggle(
                "Notify on batch completion and rate-limit pauses",
                isOn: $notifications.notificationsEnabled
            )
            .help("Show a native macOS notification (or Dock bounce if notifications are disabled) when a batch finishes or pauses on a daily API quota")
        } header: {
            Text("Notifications")
        } footer: {
            Text("Multi Lock-on System also keeps your Mac awake automatically while an extraction or batch run is active.")
        }

        Section {
            LabeledContent("Logs") {
                HStack(spacing: Space.sm) {
                    Button("Open Logs Folder") { AppDiagnostics.openLogsFolder() }
                        .help("Show app.log and worker.log in Finder")
                    CopyButton(title: "Copy Diagnostic Report", help: "Copy the app version, the chosen engines and the end of both logs") {
                        await model.copyDiagnosticReport()
                    }
                }
            }
        } header: {
            Text("Diagnostics")
        } footer: {
            Text("Logs stay on this Mac. API keys are never written to them.")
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
        .help("Use \(theme.name) as the app accent color")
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
