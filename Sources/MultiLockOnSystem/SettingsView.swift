import SwiftUI

/// Standard macOS Settings window (⌘,). Each tab is a grouped Form sized to its content.
struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsTab) {
            ForEach(SettingsTab.allCases) { tab in
                page(tab)
                    .tabItem { Label(tab.title, systemImage: tab.symbol) }
                    .tag(tab)
            }
        }
        .noInitialFocus()
    }

    @ViewBuilder
    private func page(_ tab: SettingsTab) -> some View {
        Form {
            switch tab {
            case .dependencies:
                DependenciesPlaceholderSettings()
            case .engines:
                EnginesPlaceholderSettings()
            case .appearance:
                AppearanceSettings()
            }
        }
        .formStyle(.grouped)
        .fitsContent()
        .frame(width: LayoutMetric.settingsWidth)
    }
}

private struct DependenciesPlaceholderSettings: View {
    var body: some View {
        Section("External Tools") {
            LabeledContent("uv") {
                StatusBadge(title: "Pending Probe", symbol: "clock", tone: .neutral)
            }
            LabeledContent("ffmpeg / ffprobe") {
                StatusBadge(title: "Pending Probe", symbol: "clock", tone: .neutral)
            }
        }
    }
}

private struct EnginesPlaceholderSettings: View {
    var body: some View {
        Section("Pipeline Stages") {
            LabeledContent("Stage 1 — Cue Detection") {
                Text("Apple Vision").foregroundStyle(.secondary)
            }
            LabeledContent("Stage 1.5 — Audio Speech-to-Text") {
                Text("mlx-whisper").foregroundStyle(.secondary)
            }
            LabeledContent("Stage 2 — Vision OCR") {
                Text("Gemini API").foregroundStyle(.secondary)
            }
        }
    }
}
