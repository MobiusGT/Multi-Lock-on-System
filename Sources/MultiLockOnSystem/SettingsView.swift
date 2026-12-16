import MultiLockOnSystemKit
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
        .task {
            await model.engines.refreshReadiness(for: PipelineStage.allCases, modelCache: model.modelCache)
        }
    }

    @ViewBuilder
    private func page(_ tab: SettingsTab) -> some View {
        ScrollViewReader { proxy in
            Form {
                switch tab {
                case .dependencies:
                    DependenciesSettings()
                case .engines:
                    EnginesSettings()
                case .appearance:
                    AppearanceSettings()
                }
            }
            .formStyle(.grouped)
            .fitsContent()
            .frame(width: LayoutMetric.settingsWidth)
            .onChange(of: model.settingsScrollTarget) { _, target in
                if let target {
                    proxy.scrollTo(target, anchor: .bottom)
                }
            }
        }
    }
}
