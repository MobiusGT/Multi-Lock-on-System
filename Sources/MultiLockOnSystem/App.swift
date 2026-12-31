import AppKit
import Darwin
import MultiLockOnSystemKit
import SwiftData
import SwiftUI

// Multi Lock-on System
//   MultiLockOnSystem                      launch the app
//   APP_STORE=<file> MultiLockOnSystem     use an isolated test database
//   APP_SNAPSHOT=<dir> MultiLockOnSystem   capture light/dark PNGs + layout probes and quit
//   APP_SEED=1 MultiLockOnSystem           populate an empty /tmp store with deterministic sample data
//   MultiLockOnSystem --selftest           run in-app self-test against /tmp store and exit 0/1
//   APP_ACCENT=<id> MultiLockOnSystem      override accent theme for visual comparison
//   APP_GRID=1 MultiLockOnSystem           draw 8 pt layout grid and probe frames over window
//   MLS_ISOLATED_INSTANCE=1                a test run (tools/isolated-app.zsh): never hands over to a copy that already runs

/// `AppLaunch` starts it.
struct MultiLockOnSystemApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var model = AppModel(container: Store.makeContainer())
    @ObservedObject private var menuState = MenuState.shared
    @AppStorage(AppAppearanceMode.storageKey) private var appearance: AppAppearanceMode = .system
    @State private var titleBarHeight: CGFloat = 0

    // Only the light/dark capture runner drives NSApp.appearance itself.
    private let capturesBothSchemes = ProcessInfo.processInfo.environment["APP_SNAPSHOT"]?.isEmpty == false
    private var preferredScheme: ColorScheme? {
        capturesBothSchemes ? nil : appearance.colorScheme
    }

    init() {
        signal(SIGPIPE, SIG_IGN)
        OnboardingTipRuntime.configureAtLaunch()
    }

    var body: some Scene {
        Window(AppConstants.displayName, id: "main") {
            ContentView()
                .environment(model)
                .themed()
                .preferredColorScheme(preferredScheme)
                .overlay { if GridOverlay.enabled { GridOverlay() } }
                // The title bar counts toward the minimum, so the whole window goes down to 880×560.
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { titleBarHeight = $0 }
                .frame(minWidth: LayoutMetric.windowMinWidth, minHeight: LayoutMetric.windowMinHeight - titleBarHeight)
                .noInitialFocus()
                .onAppear {
                    let activeModel = model
                    activeModel.allowWiredLimitLeases()
                    delegate.onTerminate = { [weak activeModel] in
                        activeModel?.savePresetDrafts()
                        activeModel?.cancelSubCompareBackgroundWork()
                        activeModel?.cancelTimingFixerBackgroundWork()
                        activeModel?.cancelAIDraftsBackgroundWork()
                        activeModel?.cancelGlossaryExtractBackgroundWork()
                        activeModel?.cancelDialoguePolisherBackgroundWork()
                        activeModel?.cancelSeasonConsistencyAudit()
                        activeModel?.cancelSeasonProgress()
                        activeModel?.cancelSeasonAutoMaster()
                        activeModel?.cancelTheaterQCBackgroundWork()
                        activeModel?.theaterGameController.stop()
                        activeModel?.cancelBDMVBackgroundWork()
                        activeModel?.cancelMediaRelinkBackgroundWork()
                        activeModel?.chapterGenerationProcessBox.terminateTreeAndClear()
                        activeModel?.smartDropTask?.cancel()
                        activeModel?.extractionTask?.cancel()
                        activeModel?.workerProcessBox.terminateTreeAndClear()
                        activeModel?.subReviewTools.stop()
                        activeModel?.extractionProcessBox.terminateAndClear()
                        activeModel?.cueStills.cancelAll()
                        activeModel?.cancelCaptureZoneDetection()
                        activeModel?.frameScrubber.cancelAll()
                        activeModel?.voiceClipAudition.stop()
                        activeModel?.releaseSleepPreventionActivity()
                    }
                    delegate.onTerminateAsync = { [weak activeModel] in
                        await activeModel?.teardownAllPlaybackControllers()
                        await activeModel?.subReviewTools.animations.finishSaving()
                    }
                }
        }
        .modelContainer(model.container)
        .defaultSize(width: LayoutMetric.windowDefaultWidth, height: LayoutMetric.windowDefaultHeight)
        .windowToolbarStyle(.unified)
        .commands {
            AppCommandSet(model: model, menuState: menuState)
            AppViewHelpCommandSet(model: model, menuState: menuState)
        }

        Window("Video & Theater Monitor", id: AppWindowID.popOutMonitor) {
            PopOutPlayerWindowView()
                .environment(model)
                .themed()
                .preferredColorScheme(preferredScheme)
        }
        .modelContainer(model.container)
        .defaultSize(width: 960, height: 600)

        Settings {
            SettingsView()
                .environment(model)
                .themed()
                .preferredColorScheme(preferredScheme)
        }
        .windowResizability(.contentSize)
    }
}

/// Menu bar commands following docs/DESIGN.md:
/// Multi Lock-on System, File, Edit, Cue, Pipeline, View, Window, Help.
struct AppCommandSet: Commands {
    let model: AppModel
    @ObservedObject var menuState: MenuState

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About \(AppConstants.displayName)") {
                AboutPanel.show()
            }
        }

        CommandGroup(replacing: .newItem) {
            Group {
                Button("New Project") { model.requestNewProject(undoManager: model.mainUndoManager) }
                    .keyboardShortcut("n", modifiers: [.command])
                Button("Open Project…") { model.requestOpenProject(undoManager: model.mainUndoManager) }
                    .keyboardShortcut("o", modifiers: [.option, .command])
                Button("Save Project") { model.saveActiveProject() }
                    .keyboardShortcut("s", modifiers: [.command])
                Button("Save Project As…") { model.saveActiveProjectAs() }
                    .keyboardShortcut("s", modifiers: [.shift, .command])
                Button("Import Project…") { model.requestImportProject(undoManager: model.mainUndoManager) }
                    .keyboardShortcut("i", modifiers: [.shift, .command])
            }
            .disabled(model.presentation.projectBusy || model.isCommandPalettePresented || model.hasPresentedCommandSheet)
            Divider()
            Button("Add Video…") {
                model.requestAddVideoPanel()
            }
            .keyboardShortcut("o", modifiers: [.command])

            Button("Add Folder…") {
                model.requestAddFolderPanel()
            }
            .keyboardShortcut("o", modifiers: [.command, .shift])

            Button("Import Subtitles…") {
                model.requestImportSubtitlesPanel(undoManager: NSApp.keyWindow?.undoManager)
            }

            Button("New Series…") {
                model.openSeriesSetup()
            }

            Button("Open Blu-ray Folder (BDMV)…") {
                model.requestOpenBDMVPanel()
            }

            Button("Open CC0 Sample Project") {
                _ = model.openBundledCC0SampleProject()
            }

            Divider()

            Button("Save Show Preset") {
                model.saveShowPreset()
            }
            .keyboardShortcut("s", modifiers: [.command, .option])
            .disabled(model.isCommandPalettePresented || !menuState.isPresetsActive)

            Button("Export…") {
                model.exportTriggerCount += 1
            }
            .keyboardShortcut("e", modifiers: [.command])
            .disabled(model.isCommandPalettePresented || (!menuState.hasAnyCues && !menuState.hasSubCompareRows))

            Divider()

            Button("Export .zgmfx Project Bundle…") {
                model.sidebar = .captureQueue
                ZGMFXBundlePanels.presentExport(model: model)
            }
            .disabled(!menuState.hasSelectedJob)

            Button("Import .zgmfx Project Bundle…") {
                model.sidebar = .captureQueue
                ZGMFXBundlePanels.presentImport(model: model)
            }
            .disabled(!menuState.hasSelectedJob)

            Menu("Spreadsheet Round-Trip") {
                Button("Export Spreadsheet (.xlsx)…") {
                    model.presentExportSpreadsheetPanel(format: .xlsx)
                }
                Button("Export Spreadsheet (.csv)…") {
                    model.presentExportSpreadsheetPanel(format: .csv)
                }
                Divider()
                Button("Import Spreadsheet (.csv / .xlsx)…") {
                    model.presentImportSpreadsheetPanel()
                }
            }
            .disabled(!menuState.hasAnyCues && !(menuState.isSubCompareActive && menuState.hasSubCompareRows))

            Menu("Project Archive (.stts)") {
                Button("Export Project Archive (.stts)…") {
                    model.sidebar = .captureQueue
                    model.openProjectArchiveExportSheet()
                }
                .disabled(!menuState.hasSelectedJob)

                Button("Restore Project Archive…") {
                    model.sidebar = .captureQueue
                    model.presentRestoreProjectArchivePanel()
                }
            }

            Divider()

            Button("Checkpoints & Diff…") {
                model.openEpisodeCheckpoints()
            }
            .keyboardShortcut("k", modifiers: [.command, .option])
            .disabled(model.isCommandPalettePresented)
            .disabled(!menuState.hasAnyCues && !(menuState.isSubCompareActive && menuState.hasSubCompareRows))
        }

        CommandGroup(after: .textEditing) {
            Divider()
            Button("Find and Replace…") {
                model.toggleFindReplace()
            }
            .keyboardShortcut("f", modifiers: [.command, .option])
            .disabled(!menuState.hasAnyCues && !(menuState.isSubCompareActive && menuState.hasSubCompareRows))
        }

        CommandMenu("Cue") {
            Button("Verify Cue") {
                model.verifySelectedCue(undoManager: NSApp.keyWindow?.undoManager)
            }
            .disabled(!menuState.hasSelectedCue)

            Divider()

            Button("Toggle Italic") {
                model.toggleSelectedCueItalic()
            }
            .keyboardShortcut("i", modifiers: [.command])
            .disabled(!menuState.hasSelectedCue)

            Button("Toggle Top Zone (\\an8)") {
                model.toggleSelectedCueTopZone()
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(!menuState.hasSelectedCue)

            Button("Toggle Dual Speaker") {
                model.toggleSelectedCueDualSpeaker()
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])
            .disabled(!menuState.hasSelectedCue)

            Divider()

            Button("Split Cue") {
                if let uid = model.selectedCueUID {
                    model.splitCue(uid: uid, undoManager: NSApp.keyWindow?.undoManager)
                }
            }
            .keyboardShortcut("s", modifiers: [.command, .option, .shift])
            .disabled(!menuState.hasSelectedCue)

            let hasLines = menuState.isSubCompareActive ? menuState.hasSubCompareRows : menuState.hasSelectedCue
            Button(CombineLinesCopy.title(selected: menuState.selectedLineCount)) {
                model.combineActiveLines(undoManager: NSApp.keyWindow?.undoManager)
            }
            .keyboardShortcut("m", modifiers: [.command, .option])
            .disabled(!hasLines)

            Button("Combine Near-Duplicates") {
                model.combineActiveNearDuplicates(undoManager: NSApp.keyWindow?.undoManager)
            }
            .disabled(!hasLines)

            // The order of the list belongs to STT Compare. Times never change.
            let hasSTTLine = menuState.isSTTCompareActive && menuState.hasSelectedCue
            Button("Move Line Up") {
                if let uid = model.selectedCueUID {
                    model.moveCue(uid, by: -1, undoManager: NSApp.keyWindow?.undoManager)
                }
            }
            .keyboardShortcut("[", modifiers: [.command, .option])
            .disabled(!hasSTTLine)

            Button("Move Line Down") {
                if let uid = model.selectedCueUID {
                    model.moveCue(uid, by: 1, undoManager: NSApp.keyWindow?.undoManager)
                }
            }
            .keyboardShortcut("]", modifiers: [.command, .option])
            .disabled(!hasSTTLine)

            TimingToolCommands(model: model, isEnabled: hasSTTLine)

            ForEach(OPEDKind.allCases) { kind in
                Button(SeasonSongCopy.markSelected(kind)) {
                    model.markActiveLinesAsSong(kind, undoManager: NSApp.keyWindow?.undoManager)
                }
                .disabled(!hasLines)
            }

            Divider()

            Button("Play / Pause Cue Audio") {
                if let uid = model.selectedCueUID,
                   let cue = model.fetchCues().first(where: { $0.uid == uid })
                {
                    model.toggleAudioClip(for: cue)
                }
            }
            .keyboardShortcut(.space, modifiers: [.option])
            .disabled(!menuState.hasSelectedCue)

            Divider()

            Button("Mark as Noise") {
                model.markSelectedCueAsNoise(undoManager: NSApp.keyWindow?.undoManager)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(!menuState.hasSelectedCue)

            Button("Delete Cue", role: .destructive) {
                if let uid = model.selectedCueUID {
                    model.deleteCue(uid: uid, undoManager: NSApp.keyWindow?.undoManager)
                }
            }
            .keyboardShortcut(.delete, modifiers: [.command])
            .disabled(!menuState.hasSelectedCue)

            Divider()

            Button("Polish Line…") {
                model.openDialoguePolisherForActiveSelection()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(!menuState.canPolishLine)

            Button("Auto-Fill Consensus Rows") {
                _ = model.autoFillSubCompareConsensusRows(undoManager: NSApp.keyWindow?.undoManager)
            }
            .disabled(!menuState.isSubCompareActive || !menuState.hasSubCompareRows)

            let canJump = hasSTTLine || (menuState.isSubCompareActive && menuState.hasSubCompareRows)
            Button(menuState.isSTTCompareActive ? "Next Mismatch" : "Next Conflict") {
                if model.sidebar == .sttCompare { model.goToMismatch(by: 1) } else { _ = model.jumpToSubCompareConflict(direction: 1) }
            }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(!canJump)

            Button(menuState.isSTTCompareActive ? "Previous Mismatch" : "Previous Conflict") {
                if model.sidebar == .sttCompare { model.goToMismatch(by: -1) } else { _ = model.jumpToSubCompareConflict(direction: -1) }
            }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(!canJump)
        }

        CommandMenu("Pipeline") {
            Menu("Pipeline Preset") {
                ForEach(PipelinePreset.selectableCases) { preset in
                    Button {
                        model.engines.applyPreset(
                            preset,
                            visionBudgetGB: model.modelCache.effectiveBudgetGB,
                            undoManager: NSApp.keyWindow?.undoManager
                        )
                    } label: {
                        if menuState.activePreset == preset {
                            Label(preset.detailedTitle, systemImage: "checkmark")
                        } else {
                            Text(preset.detailedTitle)
                        }
                    }
                }
                if menuState.activePreset == .custom {
                    Divider()
                    Label(PipelinePreset.custom.title, systemImage: "checkmark")
                        .disabled(true)
                }
            }

            Divider()

            Button("Extract Selected Job") {
                model.startExtractionForSelectedJob()
            }
            .keyboardShortcut("r", modifiers: [.command])
            .disabled(!menuState.hasSelectedJob || menuState.isExtracting)

            Button("Run Batch Queue") {
                model.startBatchQueue()
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(!menuState.hasSelectedJob || menuState.isExtracting)

            Button("Pause Batch After Current Job") {
                model.pauseBatchAfterCurrentJob()
            }
            .disabled(!model.isBatchRunning || model.isBatchPausedAfterCurrent)

            Menu("Re-run from Stage…") {
                ForEach(PipelineStage.allCases) { stage in
                    Button(stage.title) {
                        if let uid = model.selectedJobUID ?? model.fetchJobs().first?.uid {
                            model.rerunFromStage(stage, for: uid)
                        }
                    }
                }
            }
            .disabled(!menuState.hasSelectedJob || menuState.isExtracting)

            Button(model.isBatchRunning ? "Stop Batch" : "Stop Extraction") {
                if model.isBatchRunning {
                    model.stopBatchQueue()
                } else {
                    model.stopExtraction()
                }
            }
            .keyboardShortcut(".", modifiers: [.command])
            .disabled(!menuState.isExtracting && !model.isBatchRunning)
        }
    }
}

/// View, Window, and Help commands kept in a separate `Commands` group so each
/// `CommandsBuilder` block stays within the macOS 26 SDK's 10-child limit.
struct AppViewHelpCommandSet: Commands {
    let model: AppModel
    @ObservedObject var menuState: MenuState
    @ObservedObject var theaterQCMenu = TheaterQCMenuState.shared
    @ObservedObject var subReviewMenu = SubReviewMenuState.shared

    var body: some Commands {
        SidebarCommands()
        ToolbarCommands()
        InspectorCommands()

        CommandGroup(after: .sidebar) {
            Divider()
            Button("Previous Episode") { model.switchToPreviousEpisode() }
                .keyboardShortcut("[", modifiers: [.control, .command])
                .disabled(menuState.episodeCount < 2 || model.presentation.projectBusy)
            Button("Next Episode") { model.switchToNextEpisode() }
                .keyboardShortcut("]", modifiers: [.control, .command])
                .disabled(menuState.episodeCount < 2 || model.presentation.projectBusy)
            Divider()
            Button("Capture & Queue") {
                model.sidebar = .captureQueue
            }
            .keyboardShortcut("1", modifiers: [.command])

            Button("Bitmap Subs") {
                model.sidebar = .bitmapSubs
            }
            .keyboardShortcut("2", modifiers: [.command])

            Button("Flagged Review") {
                model.sidebar = .flaggedReview
            }
            .keyboardShortcut("3", modifiers: [.command])

            Button("Sub Review") {
                model.sidebar = .sttCompare
            }
            .keyboardShortcut("4", modifiers: [.command])

            Button("Presets & Glossary") {
                model.sidebar = .presetsGlossary
            }
            .keyboardShortcut("5", modifiers: [.command])

            Button("Sub Compare") {
                model.sidebar = .subCompare
            }
            .keyboardShortcut("6", modifiers: [.command])

            Button("Timing Fixer") {
                model.sidebar = .timingFixer
            }
            .keyboardShortcut("7", modifiers: [.command])

            Button("AI Drafts") {
                model.sidebar = .aiDrafts
            }
            .keyboardShortcut("8", modifiers: [.command])

            Button("Karaoke") {
                model.sidebar = .karaoke
            }
            .keyboardShortcut("9", modifiers: [.command])
        }

        CommandGroup(after: .toolbar) {
            Divider()
            Button("Bigger") {
                model.increaseTextScale()
            }
            .keyboardShortcut("+", modifiers: [.command])

            Button("Smaller") {
                model.decreaseTextScale()
            }
            .keyboardShortcut("-", modifiers: [.command])

            Button("Actual Size") {
                model.resetTextScale()
            }
            .keyboardShortcut("0", modifiers: [.command])
            .disabled(abs(menuState.textScale - 1.0) < 0.01)

            Divider()
            Button(subReviewMenu.showsSpectrogram ? "Hide Spectrogram" : "Show Spectrogram") {
                model.subReviewTools.showsSpectrogram.toggle()
            }
            .keyboardShortcut("g", modifiers: [.command, .option])
            .disabled(!menuState.isSTTCompareActive)
            SignSpeechCommand(tools: model.subReviewTools)
                .disabled(!menuState.isSTTCompareActive)

            Divider()
            Button("Command Palette…") {
                model.toggleCommandPalette()
            }
            .keyboardShortcut("k", modifiers: .command)

            Button("Theater QC Mode…") {
                model.openTheaterQC()
            }
            .keyboardShortcut("t", modifiers: [.control, .command])
            .disabled(model.isCommandPalettePresented || !theaterQCMenu.canOpen)
        }

        CommandGroup(after: .help) {
            Group {
                Button("MLS Field Guide") {
                    model.openMLSFieldGuide()
                }
                Button("Welcome to Multi-Lock-on System…") {
                    model.openOnboardingWelcome()
                }
                Button("Reset Onboarding Tips") {
                    Task { await model.resetOnboardingAndTips() }
                }
            }

            Divider()

            Button("Keyboard Shortcuts…") {
                model.toggleKeyboardShortcuts()
            }
            .keyboardShortcut("/", modifiers: [.command])

            Divider()
            Group {
                Button("Open Logs Folder") {
                    AppDiagnostics.openLogsFolder()
                }
                Button("Reveal Database Backups Folder") {
                    let dir = SwiftDataBackupManager.defaultBackupsDirectory(for: Store.url)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.activateFileViewerSelecting([dir])
                }
                Button("Copy Diagnostic Report") {
                    Task { await model.copyDiagnosticReport() }
                }
            }

            Divider()
            Button("View on GitHub…") {
                NSWorkspace.shared.open(AppConstants.repositoryURL)
            }
        }
    }
}

enum AboutPanel {
    static func makeCredits() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineSpacing = 4

        let baseAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph,
        ]
        let text = NSMutableAttributedString(
            string: "Native macOS burned-in subtitle extraction with Vision OCR & Audio STT cross-checking.\nRequires Apple Silicon and macOS 27.0 or later.\n\n",
            attributes: baseAttributes
        )
        let linkAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium),
            .link: AppConstants.repositoryURL,
            .paragraphStyle: paragraph,
        ]
        text.append(NSAttributedString(string: AppConstants.repositoryURLString, attributes: linkAttributes))
        return text
    }

    static func show() {
        NSApp.orderFrontStandardAboutPanel(options: [
            .credits: makeCredits(),
        ])
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)? = nil
    var onTerminateAsync: (() async -> Void)? = nil
    private var didCompleteAsyncTeardown: Bool = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let benchPath = BenchmarkRunner.requestedVideoPath {
            NSApp.setActivationPolicy(.prohibited)
            BenchmarkRunner.runAndExit(videoPath: benchPath)
            return
        }
        AppDiagnostics.logLaunch()
        NSApp.setActivationPolicy(.regular)
        AppIconController.shared.applyCurrentIcon()
        QuietKeys.shared.start()
        NSApp.activate()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !didCompleteAsyncTeardown, let asyncCleanup = onTerminateAsync else {
            return .terminateNow
        }
        didCompleteAsyncTeardown = true
        Task { @MainActor in
            await asyncCleanup()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        WorkerProcessBox.terminateAll()
        onTerminate?()
        // Always restore bundled dark green standby icon in Dock when quitting.
        AppIconController.shared.resetForTermination()
        IsolatedRun.hideDockTile()
        DiagnosticLogger.shared.log(.info, "app_quit")
        DiagnosticLogger.shared.flush()
        if SelfTest.requested { exit(SelfTest.exitCode) }
    }
}

/// Database location: ~/Library/Application Support/Multi Lock-on System/MultiLockOnSystem.store
enum Store {
    static var isOverridden: Bool {
        !(ProcessInfo.processInfo.environment["APP_STORE"] ?? "").isEmpty
    }

    static var url: URL {
        if let path = ProcessInfo.processInfo.environment["APP_STORE"], !path.isEmpty {
            return URL(fileURLWithPath: path)
        }
        let dir = AppConstants.applicationSupportDirectory()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: AppConstants.storeFilename)
    }

    /// 19s: populated if `makeContainer()` had to quarantine an unreadable store and recover at startup.
    static var lastRecoveryOutcome: SwiftDataRecoveryOutcome? = nil

    static func makeContainer(
        at storeURL: URL = url,
        backupsDirectory: URL? = nil,
        maxBackups: Int = SwiftDataBackupManager.defaultMaxBackups
    ) -> ModelContainer {
        lastRecoveryOutcome = nil
        do {
            let opened = try SwiftDataBackupManager.openOrRecover(
                storeURL: storeURL,
                backupsDirectory: backupsDirectory,
                maxBackups: maxBackups
            ) { targetURL in
                let schema = Schema(versionedSchema: MLSSchemaV1.self)
                return try ModelContainer(
                    for: schema,
                    migrationPlan: MLSMigrationPlan.self,
                    configurations: ModelConfiguration(schema: schema, url: targetURL)
                )
            }
            if let recovery = opened.recovery {
                lastRecoveryOutcome = recovery
                DiagnosticLogger.shared.log(
                    .warning,
                    "swiftdata_recovery",
                    recovery.summaryTitle,
                    fields: ["quarantine": recovery.quarantine?.quarantinedDirectoryPath ?? "none"]
                )
            }
            return opened.container
        } catch {
            fatalError("Could not open or recover the database at \(storeURL.path): \(error)")
        }
    }
}
