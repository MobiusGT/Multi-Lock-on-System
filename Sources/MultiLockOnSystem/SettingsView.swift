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
        .workspaceCanvas()
        .gridArea("settings", inset: 0)
        .background {
            if GridProbes.enabled { Snapshot.SettingsWindowProbe() }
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
            .gridProbe("settings-form", area: "settings")
            .onChange(of: model.settingsScrollTarget, initial: true) { _, target in
                guard let target, model.settingsTab == tab else { return }
                // A section starts at the top, so its first models are there to choose from.
                let anchor: UnitPoint = DependenciesSettings.sectionIDs.contains(target) ? .top : .bottom
                proxy.scrollTo(target, anchor: anchor)
                // A row inside a closed list exists only once the list has opened for it.
                Task {
                    try? await Task.sleep(for: .milliseconds(100))
                    proxy.scrollTo(target, anchor: anchor)
                }
            }
        }
    }
}
