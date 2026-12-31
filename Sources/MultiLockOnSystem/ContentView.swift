@preconcurrency import CoreSpotlight
import MultiLockOnSystemKit
import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openSettings) private var openSettings
    @Environment(\.openWindow) private var openWindow
    @Environment(\.undoManager) private var undoManager
    @SceneStorage("sidebar.selection") private var storedSidebarRaw: String = SidebarItem.captureQueue.rawValue
    @State private var windowSize: CGSize = .zero

    /// 12-19a Checkpoints & Diff scales with the window, inset by two section margins on each side.
    private var checkpointsSheetSize: CGSize {
        CGSize(
            width: max(LayoutMetric.sheetWide, windowSize.width - Space.section * 4),
            height: max(LayoutMetric.sheetRegular, windowSize.height - Space.section * 4)
        )
    }

    /// 12-19b Keyboard Shortcuts HUD: sheet width, up to the default window height less two section margins a side.
    private var shortcutsSheetHeight: CGFloat {
        max(LayoutMetric.sheetRegular, min(windowSize.height, LayoutMetric.windowDefaultHeight) - Space.section * 4)
    }

    private var workspace: some View {
        @Bindable var model = model

        return Group {
            if model.showKitGallery {
                KitGalleryView()
                    .workspaceCanvas()
            } else {
                NavigationSplitView {
                    sidebar
                } detail: {
                    VStack(spacing: 0) {
                        if let recovery = model.swiftDataRecoveryOutcome {
                            InlineBanner(
                                symbol: "externaldrive.badge.exclamationmark",
                                title: recovery.summaryTitle,
                                detail: recovery.summaryDetail,
                                tone: .warning,
                                actionTitle: "Dismiss",
                                actionHelp: "Dismiss this database recovery notice",
                                secondaryActionTitle: recovery.quarantine == nil ? nil : "Show Preserved Copy",
                                secondaryActionHelp: "Reveal the untouched quarantined database files in Finder",
                                secondaryAction: {
                                    guard let quarantine = recovery.quarantine else { return }
                                    NSWorkspace.shared.activateFileViewerSelecting([quarantine.quarantinedDirectoryURL])
                                },
                                action: {
                                    model.swiftDataRecoveryOutcome = nil
                                }
                            )
                            .padding(.horizontal, Space.lg)
                            .padding(.top, Space.sm)
                        }
                        if let notice = model.onboarding.statusNotice, !model.onboarding.isFieldGuidePresented {
                            InlineBanner(
                                symbol: "checkmark.circle.fill",
                                title: notice,
                                detail: nil,
                                tone: .ready,
                                actionTitle: "Dismiss",
                                actionHelp: "Dismiss this onboarding notice"
                            ) {
                                model.onboarding.dismissStatusNotice()
                            }
                            .padding(.horizontal, Space.lg)
                            .padding(.top, Space.sm)
                        }
                        if let archiveNotice = model.projectArchiveNotice {
                            InlineBanner(
                                symbol: archiveNotice.isError ? "exclamationmark.triangle.fill" : "archivebox.fill",
                                title: archiveNotice.title,
                                detail: archiveNotice.message,
                                tone: archiveNotice.isError ? .error : .ready,
                                actionTitle: "Dismiss",
                                actionHelp: "Dismiss project archive status message"
                            ) {
                                model.projectArchiveNotice = nil
                            }
                            .gridProbe("project-archive-banner", area: "page")
                        }
                        detailWorkspace
                    }
                    .workspaceCanvas()
                    .overlay(alignment: .bottom) {
                        VStack(spacing: 0) {
                            ShowSongDetectionNoticeBar()
                            SeasonSongNotice()
                            NoiseNoticeBar()
                        }
                    }
                }
                .inspector(isPresented: $model.showInspector) {
                    InspectorPanel()
                        .workspaceCanvas()
                        .inspectorColumnWidth(
                            min: LayoutMetric.inspectorMin,
                            ideal: LayoutMetric.inspectorIdeal,
                            max: LayoutMetric.inspectorMax
                        )
                }
                .toolbar {
                    ToolbarSpacer(.flexible)
                    ToolbarItem { EpisodeSwitcherToolbarMenu() }
                    ToolbarItemGroup {
                        TheaterQCToolbarButton()

                        Button {
                            openSettings()
                        } label: {
                            Label("Settings", systemImage: "gearshape")
                        }
                        .help("Open Settings (⌘,)")

                        Button {
                            model.showInspector.toggle()
                        } label: {
                            Label(
                                model.showInspector ? "Hide Inspector" : "Show Inspector",
                                systemImage: "sidebar.trailing"
                            )
                        }
                        .help("Show or hide the inspector (Control-Command-I)")
                    }
                }
                .kitMotion(.smooth, value: model.showInspector)
                .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search OCR and STT tracks")
            }
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            windowSize = size
        }
        .onAppear {
            if !Store.isOverridden, let restored = SidebarItem(rawValue: storedSidebarRaw) {
                model.sidebar = restored
            }
        }
        .onDisappear {
            // Registry teardown covers every controller, including the chapter preview player.
            let activeModel = model
            activeModel.savePresetDrafts()
            Task { await activeModel.teardownAllPlaybackControllers() }
        }
        .dropDestination(for: URL.self) { items, _ in
            model.handleSmartDrop(urls: items, from: model.sidebar, undoManager: undoManager)
        }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            _ = model.handleSpotlightActivity(activity)
        }
        .onOpenURL { url in
            if let link = SpotlightDeepLink.parse(url: url) {
                _ = model.openSpotlightDeepLink(link)
            }
        }
        .onChange(of: model.sidebar) { _, newValue in
            if let newValue {
                storedSidebarRaw = newValue.rawValue
            }
        }
        .onChange(of: model.exportTriggerCount) { _, _ in
            guard !model.isCommandPalettePresented, model.workspaceSheet == nil, !model.isTheaterQCEmbedded,
                  (model.sidebar == .subCompare && !model.subCompareRows.isEmpty) || model.activeExportJob() != nil
            else { return }
            model.workspaceSheet = .export(renderedQC: false)
        }
        .task(id: scenePhase == .active && model.engines.configuration.stage15Engine == .appleSpeechAnalyzer) {
            if scenePhase == .active { await model.engines.refreshSpeechInventory() }
        }
        .alert("Check Pipeline Settings", isPresented: $model.showingPipelineIssue, presenting: model.pipelineIssue) { issue in
            if let locale = issue.speechDownloadLocale {
                Button("Download Speech Model") {
                    model.engines.downloadSpeechModel(locale)
                    model.settingsTab = .engines
                    openSettings()
                }
            }
            if issue.status == .appleIntelligenceOff {
                Button("Open System Settings…") { model.engines.openAppleIntelligenceSettings() }
            }
            Button(issue.needsDependencies ? "Open Dependencies…" : "Open Engines Settings…") {
                model.settingsTab = issue.needsDependencies ? .dependencies : .engines
                openSettings()
            }
            Button("Cancel", role: .cancel) {}
        } message: { issue in
            Text(issue.detail)
        }
        .overlayPreferenceValue(OnionSkinControl.self) { control in
            CommandPalettePresenter(onionSkin: control)
        }
        .sheet(item: $model.seriesSetup) { session in
            SeriesSetupSheetView(session: session, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
        }
        .sheet(item: $model.seasonThemeSheet) { request in
            SeasonThemeSheetView(request: request, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
        }
        .onChange(of: undoManager.map(ObjectIdentifier.init), initial: true) { model.mainUndoManager = undoManager }
        .sheet(item: $model.workspaceSheet) { sheet in
            sheet.content(model: model, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
        }
    }

    private var workspaceWithTheater: some View {
        let showsTheaterQC = model.isTheaterQCEmbedded
        return workspace
        // Theater QC covers the workspace inside the window. A sheet would keep its own fixed size and stop the
        // window from resizing with it.
        .disabled(showsTheaterQC)
        .accessibilityHidden(showsTheaterQC)
        // Hides only the toolbar: the window keeps its close, minimize and full-screen buttons.
        .background { WindowToolbarHider(isHidden: showsTheaterQC) }
        .toolbar(removing: showsTheaterQC ? .title : nil)
        .overlay {
            if showsTheaterQC {
                TheaterQCView(undoManager: undoManager)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    // The pop-out monitor takes the video over at once, so the outgoing view must not linger.
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .kitMotion(.smooth, value: showsTheaterQC)
    }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            workspaceWithTheater
            // The Activity Bar has a fixed height. A changing percentage or ETA
            // must not make the workspace negotiate its size again.
            Color.clear.frame(height: LayoutMetric.activityBarHeight).overlay { ActivityBar() }
        }
        .navigationSubtitle(model.windowProjectSubtitle)
        .disabled(model.presentation.projectBusy)
        .modifier(WorkspaceProjectAlerts())
        .sheet(
            isPresented: Binding(
                get: { model.pendingFolderImportURL != nil },
                set: { shown in
                    if !shown {
                        model.pendingFolderImportURL = nil
                        model.pendingFolderInitialScan = nil
                    }
                }
            )
        ) {
            if let folderURL = model.pendingFolderImportURL {
                BatchFolderImportSheet(
                    folderURL: folderURL,
                    initialScan: model.pendingFolderInitialScan
                )
                .environment(model)
                .sheetCanvas()
            }
        }
        .gridArea("window", inset: 0)
        .background { ShortcutSheetKeyMonitor() }
        .sheet(
            item: Binding(
                get: { model.zgmfxImportSession },
                set: { session in
                    if session == nil { model.zgmfxImportSession?.task?.cancel() }
                    model.zgmfxImportSession = session
                }
            )
        ) { session in
            ZGMFXSyncSheetView(session: session, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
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
                .sheetCanvas()
        }
        .sheet(
            item: Binding(
                get: { model.episodeCheckpoints },
                set: { session in
                    if session == nil { model.closeEpisodeCheckpoints() }
                }
            )
        ) { session in
            // The window's undo manager, so Restore Selected is one ⌘Z step in the workspace.
            EpisodeCheckpointsSheetView(session: session, undoManager: undoManager)
                .environment(model)
                .frame(width: checkpointsSheetSize.width, height: checkpointsSheetSize.height)
                .presentationSizing(.fitted)
                .sheetCanvas()
        }
        .sheet(isPresented: $model.showKeyboardShortcuts) {
            KeyboardShortcutsHUDView()
                .environment(model)
                .frame(width: LayoutMetric.sheetWide, height: shortcutsSheetHeight)
                .presentationSizing(.fitted)
                .sheetCanvas()
        }
        .modifier(OnboardingSheetsModifier(windowSize: windowSize, onboarding: model.onboarding))
        .modifier(SubtitleImportSheetsModifier(undoManager: undoManager, subtitleImport: model.subReviewTools.subtitleImport))
        .modifier(ShowSongsSheetsModifier(undoManager: undoManager, state: model.subReviewTools.showSongs))
        .sheet(
            item: Binding(
                get: { model.bdmvPickerRequest },
                set: { req in
                    if req == nil { model.dismissBDMVPlaylistPicker() }
                }
            )
        ) { request in
            BDMVPlaylistPickerSheet(request: request, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
        }
        .sheet(
            item: Binding(
                get: { model.seasonRelinkSession },
                set: { session in
                    if session == nil {
                        model.seasonRelinkScanTask?.cancel()
                        model.seasonRelinkScanTask = nil
                    }
                    model.seasonRelinkSession = session
                }
            )
        ) { session in
            SeasonRelinkPreviewSheet(session: session, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
        }
        .sheet(
            item: Binding(
                get: { model.spreadsheetImportSession },
                set: { session in
                    if session == nil { model.closeSpreadsheetImportSession() }
                }
            )
        ) { session in
            SpreadsheetRoundTripSheetView(session: session, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
        }
        .sheet(
            item: Binding(
                get: { model.projectArchiveExportSession },
                set: { model.projectArchiveExportSession = $0 }
            )
        ) { session in
            ProjectArchiveExportSheetView(session: session)
                .environment(model)
                .sheetCanvas()
        }
        .sheet(
            item: Binding(
                get: { model.projectArchiveRestoreSession },
                set: { session in
                    if session == nil { model.projectArchiveRestoreSession?.task?.cancel() }
                    model.projectArchiveRestoreSession = session
                }
            )
        ) { session in
            ProjectArchiveRestoreSheetView(session: session, undoManager: undoManager)
                .environment(model)
                .sheetCanvas()
        }
        .alert(
            "Verify Replacement Media",
            isPresented: Binding(
                get: { model.pendingSingleRelinkConfirmation != nil },
                set: { shown in
                    if !shown { model.pendingSingleRelinkConfirmation = nil }
                }
            ),
            presenting: model.pendingSingleRelinkConfirmation
        ) { pending in
            Button("Relink Anyway") {
                model.commitSingleRelink(
                    target: pending.target,
                    to: pending.verification.candidateURL,
                    newFingerprint: pending.verification.newFingerprint,
                    undoManager: undoManager
                )
                model.pendingSingleRelinkConfirmation = nil
            }
            Button("Cancel", role: .cancel) {
                model.pendingSingleRelinkConfirmation = nil
            }
        } message: { pending in
            Text(
                "\(pending.title) → \(pending.verification.candidateURL.lastPathComponent)\n\n"
                    + pending.verification.warnings.joined(separator: "\n")
            )
        }
        .onChange(of: model.modelCache.choices(for: .textAndTranslation, saved: "").installedIDs, initial: true) { _, ids in
            model.engines.selectSoleLocalLLM(ids)
        }
        .task {
            guard !model.didRunLaunchTasks else { return }
            model.didRunLaunchTasks = true
            MenuBarMonitorItem.shared.start(model) { [openWindow] in openWindow(id: "main") }
            SeedData.insertIfRequested(into: model)
            model.restoreInterruptedBatchStateIfNeeded()
            if !Store.isOverridden { model.restoreLastSubCompareSessionIfNeeded() }
            model.refreshAllJobMediaStatuses()
            model.evaluateOnboardingOnLaunch()
            model.workerSync.syncSourcesOnLaunch()
            await model.dependencies.probeAll()
            await model.modelCache.refreshAsync()
            SelfTest.runIfRequested(model: model, openSettings: openSettings)
            Snapshot.runIfRequested(model: model, openSettings: openSettings, openWindow: openWindow)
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
        case .karaoke:
            KaraokePage()
        }
    }
}

/// Presents the Layer 1 Welcome Sheet and Layer 2 MLS Field Guide cleanly outside `ContentView.body`.
private struct OnboardingSheetsModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    let windowSize: CGSize
    @Bindable var onboarding: OnboardingController

    private var fieldGuideSheetHeight: CGFloat {
        max(LayoutMetric.sheetRegular, min(windowSize.height, LayoutMetric.windowDefaultHeight) - Space.section * 4)
    }

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $onboarding.isWelcomeSheetPresented) {
                OnboardingWelcomeSheetView()
                    .environment(model)
                    .presentationSizing(.fitted)
                    .sheetCanvas()
            }
            .sheet(isPresented: $onboarding.isFieldGuidePresented) {
                MLSFieldGuideSheetView()
                    .environment(model)
                    .frame(width: LayoutMetric.sheetSeries, height: fieldGuideSheetHeight)
                    .presentationSizing(.fitted)
                    .sheetCanvas()
            }
    }
}

/// Presents S-176 Sub Review subtitle import prompt, Stage 1/2 overwrite guard, and import error alerts
/// outside `ContentView.body` so observing `SubReviewSubtitleImportState` never invalidates the whole window.
private struct SubtitleImportSheetsModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    let undoManager: UndoManager?
    @Bindable var subtitleImport: SubReviewSubtitleImportState

    func body(content: Content) -> some View {
        content
            .sheet(item: $subtitleImport.pendingPrompt) { prompt in
                SubtitleImportPromptSheet(prompt: prompt, undoManager: undoManager)
                    .environment(model)
                    .presentationSizing(.fitted)
                    .sheetCanvas()
            }
            .alert(
                subtitleImport.pendingStageOverwrite?.alertTitle ?? "Overwrite Imported Lines?",
                isPresented: Binding(
                    get: { subtitleImport.pendingStageOverwrite != nil },
                    set: { shown in if !shown { subtitleImport.pendingStageOverwrite = nil } }
                ),
                presenting: subtitleImport.pendingStageOverwrite
            ) { pending in
                Button("Overwrite Imported Lines", role: .destructive) {
                    subtitleImport.pendingStageOverwrite = nil
                    pending.proceed()
                }
                Button("Cancel", role: .cancel) {
                    subtitleImport.pendingStageOverwrite = nil
                }
            } message: { pending in
                Text(pending.alertMessage)
            }
            .alert(
                "Could Not Import Subtitles",
                isPresented: Binding(
                    get: { subtitleImport.errorMessage != nil },
                    set: { shown in if !shown { subtitleImport.errorMessage = nil } }
                )
            ) {
                Button("OK", role: .cancel) {
                    subtitleImport.errorMessage = nil
                }
            } message: {
                Text(subtitleImport.errorMessage ?? "")
            }
    }
}
