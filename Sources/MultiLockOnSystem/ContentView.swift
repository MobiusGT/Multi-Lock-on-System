import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @Environment(\.undoManager) private var undoManager
    @SceneStorage("sidebar.selection") private var storedSidebarRaw: String = SidebarItem.captureQueue.rawValue
    @State private var showExportSheet: Bool = false

    var body: some View {
        @Bindable var model = model

        Group {
            if model.showKitGallery {
                KitGalleryView()
            } else {
                NavigationSplitView {
                    sidebar
                } detail: {
                    detailWorkspace
                }
                .inspector(isPresented: $model.showInspector) {
                    InspectorPanel()
                        .inspectorColumnWidth(
                            min: LayoutMetric.inspectorMin,
                            ideal: LayoutMetric.inspectorIdeal,
                            max: LayoutMetric.inspectorMax
                        )
                        .toolbar {
                            ToolbarSpacer(.flexible)
                            ToolbarItemGroup {
                                Button {
                                    model.showInspector.toggle()
                                } label: {
                                    Label(
                                        model.showInspector ? "Hide Inspector" : "Show Inspector",
                                        systemImage: "sidebar.trailing"
                                    )
                                }
                                .help("Show or hide the inspector (Control-Command-I)")

                                Button {
                                    openSettings()
                                } label: {
                                    Label("Settings", systemImage: "gearshape")
                                }
                                .help("Open Settings (⌘,)")
                            }
                        }
                }
                .kitMotion(.smooth, value: model.showInspector)
                .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search OCR and STT tracks")
            }
        }
        .onAppear {
            if !Store.isOverridden, let restored = SidebarItem(rawValue: storedSidebarRaw) {
                model.sidebar = restored
            }
        }
        .onDisappear {
            let subComparePlayer = model.subComparePlayer
            let timingFixerPlayer = model.timingFixerPlayer
            let aiDraftsPlayer = model.aiDraftsPlayer
            let glossarySnippetPlayer = model.glossarySnippetPlayer
            Task {
                await subComparePlayer.teardown()
                await timingFixerPlayer.teardown()
                await aiDraftsPlayer.teardown()
                await glossarySnippetPlayer.teardown()
            }
        }
        .dropDestination(for: URL.self) { items, _ in
            model.handleSmartDrop(urls: items, from: model.sidebar, undoManager: undoManager)
        }
        .onChange(of: model.sidebar) { _, newValue in
            if let newValue {
                storedSidebarRaw = newValue.rawValue
            }
        }
        .onChange(of: model.exportTriggerCount) { _, _ in
            if model.sidebar == .subCompare && !model.subCompareRows.isEmpty {
                showExportSheet = true
                return
            }
            guard model.activeExportJob() != nil else { return }
            showExportSheet = true
        }
        .sheet(isPresented: $showExportSheet) {
            ExportSheetView()
                .environment(model)
        }
        .sheet(
            isPresented: Binding(
                get: { model.dialoguePolisherSession != nil },
                set: { presented in
                    if !presented { model.closeDialoguePolisher() }
                }
            )
        ) {
            DialoguePolisherSheet()
                .environment(model)
        }
        .task {
            guard !model.didRunLaunchTasks else { return }
            model.didRunLaunchTasks = true
            SeedData.insertIfRequested(into: model)
            model.restoreInterruptedBatchStateIfNeeded()
            model.restoreLastSubCompareSessionIfNeeded()
            model.workerSync.syncSourcesOnLaunch()
            await model.dependencies.probeAll()
            await model.modelCache.refreshAsync()
            SelfTest.runIfRequested(model: model, openSettings: openSettings)
            Snapshot.runIfRequested(model: model, openSettings: openSettings)
        }
    }

    private var sidebar: some View {
        @Bindable var model = model
        return List(SidebarItem.allCases, selection: $model.sidebar) { page in
            Label(page.title, systemImage: page.symbol)
                .tag(page)
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(
            min: LayoutMetric.sidebarMin,
            ideal: LayoutMetric.sidebarIdeal,
            max: LayoutMetric.sidebarMax
        )
    }

    @ViewBuilder
    private var detailWorkspace: some View {
        switch model.sidebar ?? .captureQueue {
        case .captureQueue:
            CaptureQueuePage()
        case .bitmapSubs:
            BitmapSubsPage()
        case .flaggedReview:
            FlaggedReviewPage()
        case .sttCompare:
            STTComparePage()
        case .presetsGlossary:
            PresetsGlossaryPage()
        case .subCompare:
            SubComparePage()
        case .timingFixer:
            TimingFixerPage()
        case .aiDrafts:
            AIDraftsPage()
        }
    }
}
