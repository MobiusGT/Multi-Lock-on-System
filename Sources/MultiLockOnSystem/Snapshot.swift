import AppKit
import IOKit.pwr_mgt
import MultiLockOnSystemKit
import SwiftData
import SwiftUI

/// Snapshot harness for automated visual and layout-grid verification.
/// Writes <page>-light.png, <page>-dark.png, settings-<tab>-light.png, settings-<tab>-dark.png,
/// and companion *-layout.json files, then quits cleanly.
/// `APP_SNAPSHOT_SIZE=880x560` resizes the main window first, to check pages at the minimum size.
enum Snapshot {
    // The item in the menu bar has a visible window too. Capture the Settings scene's actual host.
    static private(set) weak var settingsWindow: NSWindow?

    struct SettingsWindowProbe: NSViewRepresentable {
        final class Probe: NSView {
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if let window { Snapshot.settingsWindow = window }
            }
        }

        func makeNSView(context: Context) -> Probe { Probe() }
        func updateNSView(_ view: Probe, context: Context) {}
    }

    static func runIfRequested(model: AppModel, openSettings: OpenSettingsAction, openWindow: OpenWindowAction) {
        let env = ProcessInfo.processInfo.environment
        guard let dir = env["APP_SNAPSHOT"], !dir.isEmpty else { return }
        guard Store.isOverridden else {
            print("SNAPSHOT refused: set APP_STORE to a file in /tmp")
            terminateFromRunLoop()
            return
        }
        let only = env["APP_SNAPSHOT_PAGES"].map { Set($0.split(separator: ",").map(String.init)) }

        Task {
            var activity: IOPMAssertionID = 0
            IOPMAssertionDeclareUserActivity("Snapshots" as CFString, kIOPMUserActiveLocal, &activity)
            var awake: IOPMAssertionID = 0
            IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "Snapshots" as CFString,
                &awake
            )

            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try? await Task.sleep(for: .seconds(1.2))
            // The inspector and some sheets widen the window, so every page starts from the requested size.
            let requested = env["APP_SNAPSHOT_SIZE"]?.split(separator: "x").compactMap { Double($0) }
            @MainActor func resize() {
                guard let requested, requested.count == 2,
                      let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else { return }
                window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: requested[0], height: requested[1])),
                                display: true)
            }
            resize()

            // APP_SNAPSHOT_MODE=light or dark captures one of the two.
            let modes = ["light", "dark"].filter { env["APP_SNAPSHOT_MODE"].map { [$0] }?.contains($0) ?? true }
            for mode in modes {
                NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                for page in SidebarItem.allCases where only?.contains(page.rawValue) ?? true {
                    model.dependencies.simulatedMissingTools = nil
                    resize()
                    model.sidebar = page
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/\(page.rawValue)-\(mode).png")
                }
                if only == nil || only?.contains("capture-queue-missing-deps") == true {
                    resize()
                    model.sidebar = .captureQueue
                    model.dependencies.simulatedMissingTools = ["ffmpeg", "uv"]
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/capture-queue-missing-deps-\(mode).png")
                    model.dependencies.simulatedMissingTools = nil
                }
                if only == nil || only?.contains("capture-queue-inspector") == true {
                    resize()
                    model.sidebar = .captureQueue
                    model.showInspector = true
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/capture-queue-inspector-\(mode).png")
                    model.showInspector = false
                }
                if only == nil || only?.contains("capture-queue-batch") == true {
                    resize()
                    model.sidebar = .captureQueue
                    model.showInspector = false
                    let ordered = model.orderedQueueJobs()
                    let originalSelected = model.selectedJobUID
                    let job2 = ordered.count > 1 ? ordered[1] : nil
                    let job3 = ordered.count > 2 ? ordered[2] : nil
                    let prevStatus2 = job2?.status
                    let prevSummary2 = job2?.activeStageSummary
                    let prevStatus3 = job3?.status
                    let prevSummary3 = job3?.activeStageSummary
                    let prevError3 = job3?.lastErrorMessage

                    model.isBatchRunning = true
                    model.batchCurrentIndex = 2
                    model.batchTotalCount = max(3, ordered.count)
                    model.batchCompletedCount = 1
                    model.batchFailedCount = 1
                    let sample = model.activity("Vision OCR", page: .captureQueue, jobUID: job2?.uid)
                    sample.report("Sheet 2 / 3", fraction: 0.62)
                    if let job2 {
                        job2.status = .extracting
                        job2.activeStageSummary = "Running Stage 2 Vision OCR…"
                    }
                    if let job3 {
                        job3.status = .failed
                        job3.activeStageSummary = "Failed"
                        job3.lastErrorMessage = "Missing companion audio stream"
                    }
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/capture-queue-batch-\(mode).png")

                    // Restore clean state after capture
                    model.isBatchRunning = false
                    model.batchCurrentIndex = 0
                    model.batchTotalCount = 0
                    model.batchCompletedCount = 0
                    model.batchFailedCount = 0
                    sample.finish()
                    if let job2, let prevStatus2, let prevSummary2 {
                        job2.status = prevStatus2
                        job2.activeStageSummary = prevSummary2
                    }
                    if let job3, let prevStatus3, let prevSummary3, let prevError3 {
                        job3.status = prevStatus3
                        job3.activeStageSummary = prevSummary3
                        job3.lastErrorMessage = prevError3
                    }
                    model.selectedJobUID = originalSelected
                }
                if only == nil || only?.contains("batch-folder-import") == true {
                    resize()
                    model.sidebar = .captureQueue
                    model.showInspector = false
                    let mockFolder = prepareBatchFolderImportPreview()
                    let scan = BatchFolderScanner.scan(
                        folderURL: mockFolder,
                        includeSubfolders: true,
                        existingQueuedPaths: model.existingQueuedPaths()
                    )
                    model.pendingFolderInitialScan = scan
                    model.pendingFolderImportURL = mockFolder
                    try? await Task.sleep(for: .seconds(0.9))
                    let mainWin = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
                    capture(to: "\(dir)/batch-folder-import-\(mode).png", window: mainWin?.attachedSheet ?? mainWin)
                    model.pendingFolderImportURL = nil
                    model.pendingFolderInitialScan = nil
                    if let sheet = mainWin?.attachedSheet {
                        mainWin?.endSheet(sheet)
                    }
                    try? await Task.sleep(for: .seconds(0.4))
                }
                if only == nil || only?.contains("theater-qc") == true {
                    model.sidebar = .captureQueue
                    resize()
                    await captureTheaterQC(model: model, dir: dir, mode: mode)
                }
                // Once, after the last captures: SwiftUI keeps the closed pop-out window's view, and a second pop-out
                // made for a capture would then fight it for the one player.
                if mode == modes.last, only == nil || only?.contains("theater-qc-window") == true {
                    model.sidebar = .captureQueue
                    resize()
                    await checkTheaterQCWindow(model: model, dir: dir, openWindow: openWindow)
                }
                if only == nil || only?.contains("sheets") == true {
                    resize()
                    await captureSheets(model: model, dir: dir, mode: mode)
                }
                if only == nil || only?.contains("find-replace") == true {
                    resize()
                    await captureFindReplaceAndCastImport(model: model, dir: dir, mode: mode)
                }
                if only == nil || only?.contains("vobsub-inspector") == true {
                    resize()
                    model.sidebar = .captureQueue
                    let originalSelected = model.selectedJobUID
                    if let vobSubJob = model.orderedQueueJobs().first(where: { $0.inputSourceKind.isBitmapSubtitle }) {
                        model.selectedJobUID = vobSubJob.uid
                    }
                    model.showInspector = true
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/vobsub-inspector-\(mode).png")
                    model.showInspector = false
                    model.selectedJobUID = originalSelected
                }
                if only == nil || only?.contains("stt-compare-table") == true {
                    resize()
                    model.sidebar = .sttCompare
                    model.sttCompareViewMode = .compact
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/stt-compare-table-\(mode).png")
                    model.sttCompareViewMode = .detailed
                }
                if only == nil || only?.contains("stt-studio") == true {
                    resize()
                    await captureSTTStudio(model: model, dir: dir, mode: mode, checks: mode == modes.last)
                }
                if only?.contains("theme-lyrics") == true {
                    resize()
                    await captureThemeLyrics(model: model, dir: dir, mode: mode)
                }
                if only?.contains("stt-stage") == true {
                    resize()
                    await captureSTTStage(model: model, dir: dir, mode: mode)
                }
                if only?.contains("stt-classic") == true {
                    resize()
                    await captureSTTClassic(model: model, dir: dir, mode: mode)
                }
                if only?.contains("stt-frames") == true {
                    resize()
                    await captureSTTFrames(model: model, dir: dir, mode: mode)
                }
                if only?.contains("stt-editing") == true {
                    resize()
                    await captureSTTEditing(model: model, dir: dir, mode: mode)
                }
                if measuresScrolling, mode == modes.first {
                    resize()
                    if only?.contains("stt-scroll") == true { await measureSTTScroll(model: model) }
                    if only?.contains("karaoke-scroll") == true { await measureKaraokeScroll(model: model) }
                    if only?.contains("workspace-scroll") == true { await measureWorkspaceScroll(model: model) }
                }
                if only?.contains("karaoke-activity") == true {
                    resize()
                    model.karaokeSound.jump = .animations
                    model.sidebar = .karaoke
                    let run = model.activity("Karaoke Alignment", page: .karaoke)
                    run.report("Timing syllables", fraction: 0.5, eta: 120)
                    for page in KaraokeGallery.Page.allCases {
                        model.subReviewTools.animations.gallery.page = page
                        try? await Task.sleep(for: .seconds(1))
                        capture(to: "\(dir)/karaoke-activity-\(page.rawValue)-\(mode).png")
                    }
                    run.finish()
                }
                if only?.contains("season-matrix") == true {
                    resize()
                    model.sidebar = .captureQueue
                    model.showInspector = false
                    SeasonConsistencyPanel.opensMatrixInSnapshots = true
                    model.showSeasonConsistency = true
                    try? await Task.sleep(for: .seconds(2.5))
                    capture(to: "\(dir)/season-matrix-\(mode).png")
                    model.showSeasonConsistency = false
                    SeasonConsistencyPanel.opensMatrixInSnapshots = false
                    try? await Task.sleep(for: .seconds(0.4))
                }
                if only?.contains("preset-saving") == true {
                    resize()
                    await capturePresetSaving(model: model, dir: dir, mode: mode)
                }
                if only?.contains("series") == true {
                    resize()
                    await captureSeries(model: model, dir: dir, mode: mode)
                }
                // The page loop shows Sub Compare with its video. This page shows the rows with differences, from the first one.
                if only == nil || only?.contains("sub-compare-diff") == true {
                    resize()
                    model.sidebar = .subCompare
                    let (filter, showsVideo) = (model.subCompareFilter, model.subCompareShowVideoPane)
                    (model.subCompareFilter, model.subCompareShowVideoPane) = (.differencesOnly, false)
                    try? await Task.sleep(for: .seconds(0.9))
                    capture(to: "\(dir)/sub-compare-diff-\(mode).png")
                    (model.subCompareFilter, model.subCompareShowVideoPane) = (filter, showsVideo)
                }
                // `karaoke` (Classic Fansub) is captured by the page loop; this adds Vertical Right.
                if only == nil || only?.contains("karaoke-vertical") == true {
                    resize()
                    model.sidebar = .karaoke
                    let originalLayout = model.karaokeRenderConfig.layout
                    model.karaokeRenderConfig.layout = .verticalRight
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/karaoke-vertical-\(mode).png")
                    model.karaokeRenderConfig.layout = originalLayout
                }
                if only == nil || only?.contains("capture-queue-season") == true {
                    resize()
                    model.sidebar = .captureQueue
                    model.showInspector = false
                    model.showSeasonConsistency = true
                    // The audit runs off the main actor; wait for the seeded multi-episode report.
                    for _ in 0..<20 where model.seasonConsistencyReport == nil || model.isAuditingSeason {
                        try? await Task.sleep(for: .seconds(0.2))
                    }
                    try? await Task.sleep(for: .seconds(0.6))
                    capture(to: "\(dir)/capture-queue-season-\(mode).png")
                    // The marked OP and ED sit at the end of the panel.
                    if let marked = model.orderedQueueJobs().first(where: { $0.status == .completed }) {
                        let scope = TheaterQCScope.job(marked.uid)
                        model.saveSeasonSong(.opening, 72_000..<162_000, scope: scope, undoManager: nil)
                        model.saveSeasonSong(.ending, 1_290_000..<1_380_000, scope: scope, undoManager: nil)
                        scrollToEnd()
                        try? await Task.sleep(for: .seconds(0.8))
                        capture(to: "\(dir)/capture-queue-season-songs-\(mode).png", scrolled: true)
                        for kind in OPEDKind.allCases { model.clearSeasonSong(kind, scope: scope, undoManager: nil) }
                    }
                    model.showSeasonConsistency = false
                }
                if only == nil || only?.contains("kit-gallery") == true {
                    resize()
                    model.showKitGallery = true
                    try? await Task.sleep(for: .seconds(0.7))
                    capture(to: "\(dir)/kit-gallery-\(mode).png")
                    model.showKitGallery = false
                }
            }

            if only == nil || only?.contains("settings") == true {
                openSettings()
                // The longest model names, for both jobs a local translator does. The pickers offer only installed models.
                let engines = model.engines.configuration
                let translators = LocalModelSpec.catalog.filter(\.isJapaneseTranslator).map(\.id)
                install(translators, in: model.modelCache)
                defer { uninstall(translators, in: model.modelCache) }
                @MainActor func useTranslators(_ family: String) {
                    func translator(_ bits: String) -> String? {
                        LocalModelSpec.visionCatalog.first {
                            $0.isJapaneseTranslator && $0.repoID.contains(family) && $0.repoID.hasSuffix(bits)
                        }?.repoID
                    }
                    model.engines.update(actionName: "Snapshot", undoManager: nil) {
                        $0.stage2Engine = .mlxVLM
                        $0.translatorEngine = .localLLM
                        $0.stage35Engine = .localLLM
                        $0.stage2Model = translator("4bit") ?? $0.stage2Model
                        $0.translatorModel = translator("5bit") ?? $0.translatorModel
                        $0.stage35Model = translator("6bit") ?? $0.stage35Model
                    }
                }
                useTranslators("Qwen")
                defer { model.engines.update(actionName: "Snapshot", undoManager: nil) { $0 = engines } }
                try? await Task.sleep(for: .seconds(1.0))
                for mode in modes {
                    NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                    for tab in SettingsTab.allCases {
                        model.settingsScrollTarget = nil
                        model.settingsTab = tab
                        try? await Task.sleep(for: .seconds(0.8))
                        guard let settings = settingsWindow, settings.isVisible else {
                            print("SNAPSHOT missing Settings window for \(tab.rawValue)")
                            continue
                        }
                        capture(to: "\(dir)/settings-\(tab.rawValue)-\(mode).png", window: settings)
                        if tab == .dependencies {
                            for (target, page) in [("qwen38-27b-jp-en-6bit", "translators"),
                                                   ("gemma-4-31b-jp-en-6bit", "translators-gemma"),
                                                   ("dependencies-bottom", "models")] {
                                model.settingsScrollTarget = target
                                try? await Task.sleep(for: .seconds(0.5))
                                capture(to: "\(dir)/settings-dependencies-\(page)-\(mode).png", window: settings)
                            }
                            model.settingsScrollTarget = nil
                        }
                        if tab == .engines {
                            for (family, suffix) in [("gemma", "-gemma"), ("Qwen", "")] {
                                useTranslators(family)
                                for (target, page) in [("engines-stage2", "engines-stage2"), ("engines-stage25", "engines-stage25"),
                                                       ("engines-bottom", "engines-lower")] {
                                    model.settingsScrollTarget = target
                                    try? await Task.sleep(for: .seconds(0.5))
                                    capture(to: "\(dir)/settings-\(page)\(suffix)-\(mode).png", window: settings)
                                }
                            }
                            model.settingsScrollTarget = nil
                        }
                    }
                }
            }

            if only?.contains("settings-dependencies") == true {
                await captureDependencies(model: model, dir: dir, modes: modes, openSettings: openSettings)
            }
            if only?.contains("settings-engine-models") == true {
                await captureEngineModels(model: model, dir: dir, modes: modes, openSettings: openSettings)
            }
            if only?.contains("settings-engine-hints") == true {
                await captureEngineHints(model: model, dir: dir, modes: modes, openSettings: openSettings)
            }

            print("SNAPSHOT done \(dir)")
            for window in NSApp.windows {
                if let sheet = window.attachedSheet { window.endSheet(sheet) }
            }
            terminateFromRunLoop()
        }
    }

    /// Terminate from a run-loop timer, not from inside this MainActor task job: the `.terminateLater`
    /// reply comes from a MainActor task that a nested terminate loop cannot run while we hold the main queue.
    private static func terminateFromRunLoop() {
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    /// `scrolled` pages run under the toolbar on purpose, so the layout check skips its top edge. With `isKey` off,
    /// the window that is key stays key, and `window` shows how it looks behind it. With `probes` off, only the labels are
    /// checked: a list that has scrolled below its header overlaps it.
    static func capture(
        to path: String, window: NSWindow? = nil, scrolled: Bool = false, isKey: Bool = true, probes: Bool = true,
        area: String? = nil
    ) {
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        guard let window = window ?? NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else {
            print("SNAPSHOT no window")
            return
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        if isKey { window.makeKeyAndOrderFront(nil) }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        let size = window.contentView?.bounds.size ?? .zero
        // Something above the list can move it without any change of its rows.
        for list in views(ReusedRowScrollView.self, in: window.contentView) { list.rows.updateProbe() }
        GridProbes.shared.write(
            to: path.replacingOccurrences(of: ".png", with: "-layout.json"),
            window: size,
            contentTop: scrolled || window.isSheet || window === settingsWindow
                ? nil : size.height - window.contentLayoutRect.maxY,
            onlyArea: window === settingsWindow ? "settings" : probes ? area : ""
        )
        try? FileManager.default.removeItem(atPath: path)

        for _ in 1...3 {
            let shot = Process()
            shot.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            shot.arguments = ["-x", "-o", "-l", String(window.windowNumber), path]
            try? shot.run()
            shot.waitUntilExit()
            if FileManager.default.fileExists(atPath: path) {
                print("SNAPSHOT \(path)")
                return
            }
            Thread.sleep(forTimeInterval: 0.4)
        }

        guard let view = window.contentView?.superview ?? window.contentView,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
            print("SNAPSHOT \(path) (fallback: no Screen Recording permission)")
        }
    }

    // MARK: Sheets

    /// Opens each sheet the Command Palette can open for the seeded episode.
    private static func captureSheets(model: AppModel, dir: String, mode: String) async {
        let commands: [CommandPaletteCommandID] = [
            .export, .coverage, .qcFixIt, .smartRewrap, .splitCue, .translatorNote,
            .engineShootout, .rawSigns, .checkpoints, .keyboardShortcuts,
        ]
        for command in commands {
            model.sidebar = .flaggedReview
            let name = "sheet-\(command.rawValue.replacingOccurrences(of: ".", with: "-"))"
            guard model.executePaletteCommand(command) else {
                print("SNAPSHOT missing \(name)")
                continue
            }
            try? await Task.sleep(for: .seconds(1))
            let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
            if let sheet = main?.attachedSheet {
                capture(to: "\(dir)/\(name)-\(mode).png", window: sheet)
            } else {
                print("SNAPSHOT missing \(name)")
            }
            model.workspaceSheet = nil
            model.showKeyboardShortcuts = false
            model.closeEpisodeCheckpoints()
            for _ in 0..<20 where main?.attachedSheet != nil { try? await Task.sleep(for: .seconds(0.1)) }
        }
    }

    /// 17e: Find & Replace with matches, and each step of the cast import. The answers are made up here, so no request
    /// leaves the Mac.
    private static func captureFindReplaceAndCastImport(model: AppModel, dir: String, mode: String) async {
        func captureSheet(_ name: String) async {
            try? await Task.sleep(for: .seconds(1.4))
            let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
            if let sheet = main?.attachedSheet {
                capture(to: "\(dir)/\(name)-\(mode).png", window: sheet)
            } else {
                print("SNAPSHOT missing \(name)")
            }
        }
        func waitForClose() async {
            for _ in 0..<20 where NSApp.windows.contains(where: { $0.attachedSheet != nil }) { try? await Task.sleep(for: .seconds(0.1)) }
        }
        let query = (model.findQuery, model.replaceQuery)
        for (name, find, replace) in [("sheet-find-replace", "the", "THE"), ("sheet-find-replace-empty", "", "")] {
            model.sidebar = .flaggedReview
            (model.findQuery, model.replaceQuery) = (find, replace)
            model.isFindReplacePresented = true
            await captureSheet(name)
            model.isFindReplacePresented = false
            await waitForClose()
        }
        (model.findQuery, model.replaceQuery) = query

        let names = [("Yohko Asagiri", "Yohko", "Asagiri", "朝霧陽子", "MAIN"), ("Yoni", "Yoni", "", "ヨニ", "MAIN"), ("Lingam", "Lingam", "", "", "SUPPORTING"),
                     ("Zell", "Zell", "", "ゼル", "SUPPORTING"), ("Castle Guard", "", "", "", "BACKGROUND")]
        let edges = names.enumerated().map { index, name in
            #"{"role":"\#(name.4)","node":{"id":\#(index),"name":{"full":"\#(name.0)","first":"\#(name.1)","last":"\#(name.2)","native":"\#(name.3)"}}}"#
        }
        let titles: [(english: String?, romaji: String, native: String, format: String, year: Int, episodes: Int)] = [
            ("Sample Hunter Academy", "Mihon Hantaa Gakuen", "見本ハンター学園", "TV", 1999, 26),
            ("Sample Hunter Academy", "Mihon Hantaa Gakuen OVA", "見本ハンター学園 OVA", "OVA", 1996, 3),
            ("Sample Hunter Academy: The Movie - The Longest Night Before the School Festival", "Gekijouban Mihon Hantaa Gakuen: Bunkasai Zen'ya no Ichiban Nagai Yoru",
             "劇場版 見本ハンター学園 文化祭前夜のいちばん長い夜", "MOVIE", 2001, 1),
            (nil, "Mihon Hantaa Gakuen Tokubetsu-hen", "見本ハンター学園 特別編", "SPECIAL", 2002, 2),
            ("Sample Hunter Academy Second Term", "Mihon Hantaa Gakuen: Ni Gakki", "見本ハンター学園 二学期", "TV", 2003, 13),
        ]
        let media = titles.enumerated().map { index, title in
            #""id":\#(index + 1),"idMal":\#(index + 1),"title":{"english":\#(title.english.map { "\"\($0)\"" } ?? "null"),"romaji":"\#(title.romaji)","native":"\#(title.native)"},"format":"\#(title.format)","seasonYear":\#(title.year),"episodes":\#(title.episodes)"#
        }
        let results = Data(#"{"data":{"Page":{"media":[\#(media.map { "{\($0)}" }.joined(separator: ","))]}}}"#.utf8)
        let cast = Data(#"{"data":{"Media":{\#(media[2]),"characters":{"pageInfo":{"hasNextPage":false},"edges":[\#(edges.joined(separator: ","))]}}}}"#.utf8)
        model.sidebar = .presetsGlossary
        let session = AnimeCastImportSession(
            presetUID: model.selectedPresetUID ?? model.fetchPresets().first?.uid,
            engine: AnimeCastImportEngine { request in
                String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("SEARCH_MATCH") ? results : cast
            }
        )
        try? await Task.sleep(for: .seconds(0.4))
        model.animeCastImport = session
        await captureSheet("sheet-cast-import-empty")
        session.input = "Sample Hunter Academy"
        session.search()
        await captureSheet("sheet-cast-import-results")
        if let movie = session.results.dropFirst(2).first { session.loadCast(of: movie.id) }
        await captureSheet("sheet-cast-import")
        session.input = "https://anilist.co/anime/3/Sample-Hunter-Academy/"
        session.search()
        await captureSheet("sheet-cast-import-link")
        // 18i: a preset that still has its default name.
        if let preset = model.fetchPresets().first(where: { $0.uid == session.presetUID }) {
            let name = preset.name
            model.renamePreset(ShowPreset.defaultName, for: preset.uid)
            await captureSheet("sheet-cast-import-rename")
            model.renamePreset(name, for: preset.uid)
        }
        session.input = "https://example.com/anime/1"
        session.search()
        await captureSheet("sheet-cast-import-error")
        model.animeCastImport = nil
        await waitForClose()
        // The same sheet while AniList is down, and then while Tenrai is down too. They write their keys and names differently.
        for source in [AnimeCastSource.tenrai, .jikanEdge] {
            let isTenrai = source == .tenrai, id = isTenrai ? "mal_id" : "malId"
            let shows = titles.enumerated().map { index, title in
                let year = isTenrai
                    ? #""title_english":\#(title.english.map { "\"\($0)\"" } ?? "null"),"title_japanese":"\#(title.native)","year":\#(title.year)"#
                    : #""startDate":"\#(title.year)-04-03""#
                return #"{"\#(id)":\#(index + 1),"title":"\#(title.romaji)","type":"\#(title.format)","episodes":\#(title.episodes),\#(year)}"#
            }
            let people = names.enumerated().map { index, name in
                let person = #""\#(id)":\#(index),"name":"\#(name.2.isEmpty ? name.0 : "\(name.2), \(name.1)")""#
                return #"{\#(isTenrai ? #""character":{\#(person)}"# : person),"role":"\#(name.4.capitalized)"}"#
            }
            let answers = (
                search: Data(#"{"data":[\#(shows.joined(separator: ","))]}"#.utf8), detail: Data(#"{"data":\#(shows[0])}"#.utf8),
                cast: Data(#"{"data":[\#(people.joined(separator: ","))]}"#.utf8)
            )
            let host = isTenrai ? "api.tenrai.org" : "jikan.lucashdo.com"
            let fallback = AnimeCastImportSession(
                presetUID: model.selectedPresetUID ?? model.fetchPresets().first?.uid,
                engine: AnimeCastImportEngine { request in
                    guard let url = request.url, url.host() == host else { throw URLError(.cannotFindHost) }
                    return url.query() != nil ? answers.search : url.lastPathComponent == "characters" ? answers.cast : answers.detail
                }
            )
            model.animeCastImport = fallback
            fallback.input = "Sample Hunter Academy"
            fallback.search()
            await captureSheet("sheet-cast-import-\(source.title.lowercased())-results")
            if let first = fallback.results.first { fallback.loadCast(of: first.id) }
            await captureSheet("sheet-cast-import-\(source.title.lowercased())")
            model.animeCastImport = nil
            await waitForClose()
        }
        // The Show Glossary card with its import button sits further down the page.
        scrollToEnd()
        try? await Task.sleep(for: .seconds(0.6))
        capture(to: "\(dir)/presets-glossary-end-\(mode).png", scrolled: true)
        // The next pass opens this page again from the top.
        model.sidebar = .flaggedReview
        try? await Task.sleep(for: .seconds(0.4))
    }

    static func views<Kind: NSView>(_ kind: Kind.Type, in root: NSView?) -> [Kind] {
        root?.subviews.flatMap { ($0 as? Kind).map { [$0] } ?? views(kind, in: $0) } ?? []
    }

    /// The scroll view that holds a page or a sheet.
    private static func mainScrollView(in window: NSWindow?) -> NSScrollView? {
        views(NSScrollView.self, in: window?.contentView).max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// Scrolls the page to its last line, or until a probe is in its middle.
    static func scrollToEnd(of window: NSWindow? = nil, orTo probe: String? = nil) {
        let window = window ?? NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
        guard let root = window?.contentView, let page = mainScrollView(in: window), let document = page.documentView else { return }
        let end = max(0, document.frame.height - page.contentView.bounds.height + page.contentInsets.bottom)
        var target = document.isFlipped ? end : 0
        if let probe = probe.flatMap({ GridProbes.shared.probes["probe:\($0)"] }) {
            let middle = root.bounds.height - page.convert(page.bounds, to: nil).midY
            target = min(max(0, page.contentView.bounds.minY + probe.y + probe.height / 2 - middle), end)
        }
        page.contentView.scroll(to: NSPoint(x: 0, y: target))
        page.reflectScrolledClipView(page.contentView)
    }

    // MARK: STT Compare

    /// 18b: an episode with real frames. One line is split in two halves, with a line at the top of the picture between them.
    static func openSTTStudioSample(model: AppModel, frame: NSSize = NSSize(width: 1_280, height: 720)) async -> ClipSample? {
        guard let ffmpeg = model.dependencies.probes[.ffmpeg]?.executablePath,
              let clip = await makeTheaterQCClip(ffmpeg: ffmpeg, size: frame) else {
            print("SNAPSHOT missing stt-studio: FFmpeg could not make the test clip")
            return nil
        }
        let context = model.container.mainContext
        let job = ExtractionJob(title: "Sample Episode 02", sourcePath: clip.path, status: .completed)
        let lines: [(text: String, start: Int, end: Int, original: String, romaji: String, english: String)] = [
            ("Hold the gate until the last ship", 500, 1_700, "最後の船が出るまで", "Saigo no fune ga deru made", "Until the last ship"),
            ("Akari-san ,  wait for me!!", 500, 2_300, "灯さん、待って！", "Akari-san, matte!", "Akari, wait!"),
            ("has left the harbor.", 1_700, 2_900, "門を守れ。", "Mon o mamore.", "Hold the gate."),
            ("STORE ROOM 03", 2_900, 4_000, "", "", ""),
            ("The key is under the lamp..", 4_000, 4_900, "鍵はもう無い。", "Kagi wa mou nai.", "The key is already gone."),
            ("What ?  Nobody told me.", 4_900, 5_700, "え？聞いてない。", "E? Kiitenai.", "What? I haven't heard."),
            ("So  be it.", 5_700, 6_400, "仕方ない。", "Shikata nai.", "It can't be helped."),
            ("We leave at dawn.", 6_400, 7_100, "夜明けに出る。", "Yoake ni deru.", "We leave at dawn."),
            ("Bring only what you can carry.", 7_100, 7_900, "持てる物だけ。", "Moteru mono dake.", "Only what you can carry."),
            ("And the others?", 7_900, 8_500, "他の皆は？", "Hoka no minna wa?", "And everyone else?"),
            ("They already know.", 8_500, 9_100, "もう知ってる。", "Mou shitteru.", "They already know."),
            ("Then let's go.", 9_100, 9_700, "じゃあ行こう。", "Jaa ikou.", "Then let's go."),
        ]
        let cues = lines.enumerated().map { index, line in
            SubtitleCue(
                jobUID: job.uid, index: index + 1, startMs: line.start, endMs: line.end, engineAText: line.text, engineBText: line.text,
                editedText: line.text, sttOriginal: line.original, sttRomanized: line.romaji, sttEnglish: line.english
            )
        }
        for sign in [1, 3] { cues[sign].zoneRaw = "top" }
        cues[3].isSignMarked = true
        cues[3].signComment = "Sign: store plaque"
        cues[4].flagReasonsRaw = CueFlagReason.sttMeaningDivergence.rawValue
        cues[4].cueLocks = [.text]
        cues[7].isVerified = true
        context.insert(job)
        cues.forEach(context.insert)
        try? context.save()
        model.sidebar = .sttCompare
        model.sttCompareViewMode = .detailed
        model.selectedJobUID = job.uid
        for _ in 0..<30 where model.sttCompareRows.count != cues.count { try? await Task.sleep(for: .seconds(0.1)) }
        // Line 1 goes below line 2, next to its second half.
        model.moveCues([cues[0].uid], to: .before(cues[2].uid))
        model.dismissHygiene(uid: cues[6].uid)
        return ClipSample(job: job, cues: cues, folder: clip.deletingLastPathComponent())
    }

    /// 18b: cards, table, gallery, full frame, **Clear All** and Pre-Export QC. `checks` also drives them with real events.
    private static func captureSTTStudio(model: AppModel, dir: String, mode: String, checks: Bool) async {
        let previous = model.selectedJobUID
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }),
              let sample = await openSTTStudioSample(model: model) else { return }
        let uids = sample.cues.map(\.uid)
        func sheet(_ name: String) async -> NSWindow? {
            for _ in 0..<30 where window.attachedSheet == nil { try? await Task.sleep(for: .seconds(0.1)) }
            try? await Task.sleep(for: .seconds(1.2))
            if window.attachedSheet == nil { print("SNAPSHOT missing \(name)") }
            return window.attachedSheet
        }
        func close(_ sheet: NSWindow) async {
            press("\u{1B}", 53, in: sheet)
            for _ in 0..<30 where window.attachedSheet != nil { try? await Task.sleep(for: .seconds(0.1)) }
            report("stt-sheet-esc-\(mode)", window.attachedSheet == nil, "Esc leaves the sheet open")
        }
        func openClearAll() async -> NSWindow? {
            if let button = GridProbes.shared.probes["probe:stt-clear-all"], let height = window.contentView?.bounds.height {
                await click(at: NSPoint(x: button.x + button.width / 2, y: height - button.y - button.height / 2), in: window)
            }
            return await sheet("sheet-stt-clear-all")
        }

        for (cue, name) in [(1, "stt-studio"), (3, "stt-studio-sign"), (4, "stt-studio-locked")] {
            // The first capture shows the top of the list, where a jump could scroll a tall card.
            if cue == 1 { model.selectedCueUID = uids[cue] } else { model.goToCue(uids[cue]) }
            try? await Task.sleep(for: .seconds(1.5))
            capture(to: "\(dir)/\(name)-\(mode).png", probes: cue == 1)
        }
        model.goToCue(uids[1])
        model.sttCompareViewMode = .compact
        try? await Task.sleep(for: .seconds(1))
        capture(to: "\(dir)/stt-studio-table-\(mode).png")
        model.sttCompareViewMode = .detailed

        model.sttCompareViewMode = .gallery
        for (cue, name) in [(1, "stt-studio-gallery"), (3, "stt-studio-gallery-sign"), (4, "stt-studio-gallery-locked")] {
            model.goToCue(uids[cue])
            try? await Task.sleep(for: .seconds(1.8))
            capture(to: "\(dir)/\(name)-\(mode).png")
        }
        model.sttCompareViewMode = .detailed
        model.goToCue(uids[1])
        try? await Task.sleep(for: .seconds(1))

        // The thumbnail is the first button after the handle.
        if let handle = views(RowHandle.HandleView.self, in: window.contentView).first(where: { $0.rowID == uids[1] }) {
            let frame = handle.convert(handle.bounds, to: nil)
            await click(at: NSPoint(x: frame.maxX + Space.section, y: frame.midY), in: window)
        }
        if let frame = await sheet("sheet-stt-frame") {
            capture(to: "\(dir)/sheet-stt-frame-\(mode).png", window: frame)
            let rows = model.sttCompareRows
            pressSegment("Show the next line (→)", in: frame)
            let stepped = await wait { model.selectedCueUID == rows[1] }
            // The button for the line before is off until the sheet shows the second line.
            try? await Task.sleep(for: .seconds(0.6))
            pressSegment("Show the line before (←)", in: frame)
            let returned = await wait { model.selectedCueUID == rows[0] }
            report("stt-frame-steps-\(mode)", stepped && returned, "next \(stepped), previous \(returned)")
            model.goToCue(uids[3])
            try? await Task.sleep(for: .seconds(1.5))
            capture(to: "\(dir)/sheet-stt-frame-sign-\(mode).png", window: frame)
            await close(frame)
        }
        if let dialog = await openClearAll() {
            // An alert alone comes out white. Its window shows it.
            capture(to: "\(dir)/sheet-stt-clear-all-\(mode).png", window: window, probes: false)
            await close(dialog)
            report("stt-clear-all-cancel-\(mode)", model.sttCompareRows.count == uids.count, "Cancel cleared the episode")
        }
        model.exportTriggerCount += 1
        if let export = await sheet("sheet-export-hygiene") {
            scrollToEnd(of: export, orTo: "export-hygiene")
            try? await Task.sleep(for: .seconds(0.6))
            capture(to: "\(dir)/sheet-export-hygiene-\(mode).png", window: export)
            await close(export)
        }
        if checks { await checkSTTStudio(model: model, window: window, uids: uids, path: "\(dir)/stt-studio", mode: mode) }

        // The empty workspace, cleared with the button in the dialog. ⌘Z brings every line back and ⇧⌘Z clears it again.
        let clear = await openClearAll().flatMap { dialog in
            views(NSButton.self, in: dialog.contentView).first { $0.title == "Clear Entire Workspace (New Project)" }
        }
        clear?.performClick(nil)
        let count = { model.fetchCues(for: sample.job.uid).count }
        let cleared = await wait { count() == 0 && window.attachedSheet == nil }
        window.undoManager?.undo()
        let restored = await wait { count() == uids.count }
        window.undoManager?.redo()
        let repeated = await wait { count() == 0 }
        report("stt-clear-all-\(mode)", cleared && restored && repeated,
               "button \(clear != nil), cleared \(cleared), undone \(restored), repeated \(repeated)")
        try? await Task.sleep(for: .seconds(1))
        capture(to: "\(dir)/stt-studio-cleared-\(mode).png")
        await model.waitForCacheWrites()
        sample.remove(from: model.container.mainContext)
        model.selectedJobUID = previous
        try? await Task.sleep(for: .seconds(0.4))
    }

    /// 18b: a click into a line, a drag by its handle and keys in the gallery, through the event loop of the running app.
    private static func checkSTTStudio(model: AppModel, window: NSWindow, uids: [UUID], path: String, mode: String) async {
        func handle(_ uid: UUID) -> NSRect? {
            views(RowHandle.HandleView.self, in: window.contentView).first { $0.rowID == uid }.map { $0.convert($0.bounds, to: nil) }
        }
        func times() -> [Int] { uids.compactMap(model.fetchCue).flatMap { [$0.startMs, $0.endMs] } }
        // A click or a key does nothing in a window behind another app.
        guard await makeKey(window) else { return report("stt-checks-\(mode)", false, "another app keeps the focus") }
        model.sttCompareViewMode = .compact
        model.goToCue(uids[1])
        try? await Task.sleep(for: .seconds(1))

        // The lowest text box in sight is where a list that centers would jump.
        if let list = mainScrollView(in: window), let clip = list.superview.map({ $0.convert(list.frame, to: nil) }),
           let field = views(NSTextField.self, in: list).map({ ($0, $0.convert($0.bounds, to: nil)) })
            .filter({ clip.contains($0.1) }).min(by: { $0.1.minY < $1.1.minY }) {
            let before = list.contentView.bounds.minY
            await click(at: NSPoint(x: field.1.midX, y: field.1.midY), in: window)
            let focused = await wait { window.firstResponder is NSTextView }
            try? await Task.sleep(for: .seconds(0.6))
            report("stt-click-keeps-scroll-\(mode)", focused && list.contentView.bounds.minY == before,
                   "focused \(focused), from \(before) to \(list.contentView.bounds.minY)")
            window.makeFirstResponder(nil)
        } else {
            report("stt-click-keeps-scroll-\(mode)", false, "no text box in sight")
        }

        // The first row goes below the second, with a picture on the way.
        let order = model.sttCompareRows, before = times(), undo = window.undoManager
        if let start = handle(order[0]), let second = handle(order[1]), let third = handle(order[2]) {
            // When the first row lifts, the second fills its place. Travel past
            // half of that row, even when a warning makes the first row taller.
            let end = start.midY - (second.midY - third.midY) * 0.7
            func post(_ type: NSEvent.EventType, _ part: CGFloat) async {
                let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: start.midX, y: start.midY + (end - start.midY) * part), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1
                )
                if let event { NSApp.postEvent(event, atStart: false) }
                try? await Task.sleep(for: .seconds(0.03))
            }
            await post(.leftMouseDown, 0)
            for step in 1...10 { await post(.leftMouseDragged, CGFloat(step) / 10) }
            try? await Task.sleep(for: .seconds(0.4))
            capture(to: "\(path)-drag-\(mode).png")
            // The lifted row covers the pointer, and the room for it is where the second row was.
            let card = GridProbes.shared.probes["probe:drag-card"], slot = GridProbes.shared.probes["probe:drag-slot"]
            let pointer = (window.contentView?.bounds.height ?? 0) - end
            let isLifted = card.map { ($0.y...$0.y + $0.height).contains(pointer) } == true && slot.map { $0.y > (card?.y ?? 0) } == true
            report("stt-drag-card-\(mode)", isLifted, "card at \(card?.y ?? -1), room at \(slot?.y ?? -1), pointer at \(pointer)")
            await post(.leftMouseUp, 1)
        }
        let moved = await wait { model.sttCompareRows == [order[1], order[0]] + order.dropFirst(2) }
        report("stt-drag-\(mode)", moved && times() == before, "moved \(moved), times kept \(times() == before)")
        undo?.undo()
        report("stt-drag-undo-\(mode)", await wait { model.sttCompareRows == order }, "⌘Z did not restore the order")

        model.sttCompareViewMode = .gallery
        model.selectedCueUID = order[4]
        try? await Task.sleep(for: .seconds(0.8))
        press("\u{F703}", 124, in: window)
        let stepped = await wait { model.selectedCueUID == order[5] }
        report("stt-gallery-keys-\(mode)", stepped, "→ did not step")
        press("\r", 36, in: window)
        let editing = await wait { window.firstResponder is NSTextView }
        for (key, code) in [("\u{F702}", 123), ("\u{F703}", 124), ("j", 38)] as [(String, UInt16)] { press(key, code, in: window) }
        let typed = await wait { model.fetchCue(uid: order[5])?.editedText.contains("j") == true }
        report("stt-gallery-typing-\(mode)", editing && typed && model.selectedCueUID == order[5],
               "editing \(editing), “\(model.fetchCue(uid: order[5])?.editedText ?? "")”, same line \(model.selectedCueUID == order[5])")
        window.makeFirstResponder(nil)
        undo?.undo()
        report("stt-gallery-undo-\(mode)", await wait { model.fetchCue(uid: order[5])?.editedText.contains("j") == false },
               "“\(model.fetchCue(uid: order[5])?.editedText ?? "")”")
        model.sttCompareViewMode = .detailed
        try? await Task.sleep(for: .seconds(0.6))
    }

    /// Presses the part of a segmented control that has this tooltip, as VoiceOver does it.
    private static func pressSegment(_ help: String, in window: NSWindow) {
        let cells = views(NSSegmentedControl.self, in: window.contentView).compactMap(\.cell)
        let segments = cells.flatMap { $0.accessibilityChildren() ?? [] }.compactMap { $0 as? NSAccessibilityElement }
        // CueLineSteps appends the current line count to each button's help.
        _ = segments.first { $0.accessibilityHelp()?.hasPrefix(help) == true }?.accessibilityPerformPress()
    }

    /// Waits up to 2 seconds and says whether it happened.
    static func wait(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<40 where !condition() { try? await Task.sleep(for: .seconds(0.05)) }
        return condition()
    }

    /// The key goes to this app only, never to the one in front. Without the keyboard, nothing is sent: AppKit would hand the
    /// key to another window or beep, and the check that needs it says so.
    static func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) {
        guard window.isKeyWindow else { return }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: code
            ) else { return }
            NSApp.postEvent(event, atStart: false)
        }
    }

    // MARK: Theater QC

    /// Opens a short generated clip with a burned-in line, paused on its first cues.
    private static func openTheaterQCSample(model: AppModel) async -> ClipSample? {
        guard let ffmpeg = model.dependencies.probes[.ffmpeg]?.executablePath,
              let clip = await makeTheaterQCClip(ffmpeg: ffmpeg) else {
            print("SNAPSHOT missing theater-qc: FFmpeg could not make the test clip")
            return nil
        }
        let context = model.container.mainContext
        let job = ExtractionJob(title: "Sample Episode 01", sourcePath: clip.path)
        let lines: [(String, Int, Int)] = [
            ("Akari-san, wait!\\NThe store room is locked.", 0, 9_000),
            ("Meanwhile, at the harbor", 0, 9_000),
            ("Store room 03", 0, 9_000),
        ]
        let cues = lines.enumerated().map { index, line in
            SubtitleCue(jobUID: job.uid, index: index + 1, startMs: line.1, endMs: line.2,
                        engineAText: line.0, engineBText: "", editedText: line.0)
        }
        cues[1].zoneRaw = "top"
        cues[2].isTypeset = true
        cues[2].typesetBounds = NormalizedRect(x: 0.62, y: 0.36, width: 0.2, height: 0.06) // grid: ok share of the frame
        context.insert(job)
        cues.forEach(context.insert)
        try? context.save()

        model.openTheaterQC(scope: .job(job.uid))
        for _ in 0..<50 where model.theaterQC?.slots == nil || !model.theaterQCPlayer.isFileLoaded {
            try? await Task.sleep(for: .seconds(0.2))
        }
        try? await Task.sleep(for: .seconds(1))
        model.theaterQCPlayer.pause()
        model.seekTheaterQC(toMs: 2_000)
        // The track name fades out by itself.
        try? await Task.sleep(for: .seconds(1.5))
        if model.theaterQC?.lastPlaybackTickMs != model.theaterQCPlayer.currentPlayheadMs() {
            print("SNAPSHOT missing theater-qc playback ticks")
        }
        return ClipSample(job: job, cues: cues, folder: clip.deletingLastPathComponent())
    }

    /// Captures Bands, Overlay, the open editor, the notes, active modes and the pop-out monitor.
    private static func captureTheaterQC(model: AppModel, dir: String, mode: String) async {
        guard let sample = await openTheaterQCSample(model: model) else { return }
        for (layout, name) in [(TheaterQCSubtitleLayout.bands, "theater-qc"), (.overlay, "theater-qc-overlay")] {
            model.setTheaterQCLayout(layout)
            try? await Task.sleep(for: .seconds(1.2))
            let main = NSApp.windows.first { $0.canBecomeMain && !$0.isSheet }
            capture(to: "\(dir)/\(name)-\(mode).png", window: main)
            guard editTheaterQCDialogue(model: model) != nil else { continue }
            try? await Task.sleep(for: .seconds(0.6))
            capture(to: "\(dir)/\(name)-edit-\(mode).png", window: main)
            model.cancelTheaterQCInlineEdit()
        }
        model.setTheaterQCLayout(.bands)
        if let main = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) {
            await captureTheaterQCSpeeds(model: model, window: main, path: "\(dir)/theater-qc", mode: mode)
        }
        // A refused delete marks the line and leaves its editor open. Find & Replace opens over the paused video.
        if let id = editTheaterQCDialogue(model: model) {
            model.setCueLocks([.timing], uid: id)
            report("theater-qc-delete-locked-\(mode)",
                   !model.deleteTheaterQCLine() && model.fetchCue(uid: id) != nil && model.theaterQC?.inlineEdit != nil,
                   "the locked cue or its editor is gone")
            try? await Task.sleep(for: .seconds(0.6))
            capture(to: "\(dir)/theater-qc-locked-\(mode).png")
            model.cancelTheaterQCInlineEdit()
            model.setCueLocks([], uid: id)
            model.theaterQC?.refusedLockedCueID = nil
        }
        model.findQuery = "Akari"
        model.replaceQuery = "Aki"
        model.toggleFindReplace()
        try? await Task.sleep(for: .seconds(1.4))
        if let sheet = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet })?.attachedSheet {
            capture(to: "\(dir)/theater-qc-find-replace-\(mode).png", window: sheet)
        } else {
            print("SNAPSHOT missing theater-qc-find-replace")
        }
        model.theaterQC?.showsFindReplace = false
        (model.findQuery, model.replaceQuery) = ("", "")
        try? await Task.sleep(for: .seconds(1))
        model.quickMarkTheaterQCNote(undoManager: nil)
        model.theaterQC?.showsDrawer = true
        try? await Task.sleep(for: .seconds(1.2))
        capture(to: "\(dir)/theater-qc-notes-\(mode).png")
        model.theaterQC?.showsDrawer = false
        // A complete OP range saves itself, and an ED with only its start waits for the end.
        model.setTheaterQCSong(.opening, .start, atMs: 0)
        model.setTheaterQCSong(.opening, .end, atMs: 9_500)
        model.setTheaterQCSong(.ending, .start, atMs: 9_600)
        report("theater-qc-op-saved-\(mode)",
               model.seasonSongMarks(for: .job(sample.job.uid)).mark(.opening, episodeID: sample.job.uid)?.lines.count == 2,
               "\(model.seasonSongMarks(for: .job(sample.job.uid)).marks)")
        try? await Task.sleep(for: .seconds(0.6))
        capture(to: "\(dir)/theater-qc-op-ed-\(mode).png")
        // Loop Cue and Compare while they are on.
        model.toggleTheaterQCLoopCurrentCue()
        model.toggleTheaterQCSideBySideCompare()
        try? await Task.sleep(for: .seconds(1.2))
        capture(to: "\(dir)/theater-qc-active-\(mode).png")
        model.toggleTheaterQCSideBySideCompare()
        model.toggleTheaterQCLoopCurrentCue()
        model.theaterQCPlayer.pause()
        if let main = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) {
            checkWindowButtons(in: main, title: model.theaterQC?.titleLeading, name: "theater-qc-window-buttons-\(mode)")
        }

        // The pop-out monitor at its minimum size. The main window shows its workspace while it is open.
        model.popOutMonitorMode = .theaterQC
        let monitor = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 640, height: 400),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                               backing: .buffered, defer: false)
        monitor.isReleasedWhenClosed = false
        monitor.titlebarAppearsTransparent = true
        monitor.titleVisibility = .hidden
        monitor.contentView = NSHostingView(
            rootView: TheaterQCView(undoManager: nil, isPoppedOut: true).environment(model).themed()
        )
        monitor.setContentSize(NSSize(width: 640, height: 400))
        monitor.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .seconds(1.5))
        capture(to: "\(dir)/theater-qc-popout-\(mode).png", window: monitor)
        await captureTheaterQCSpeeds(model: model, window: monitor, path: "\(dir)/theater-qc-popout", mode: mode)
        if editTheaterQCDialogue(model: model) != nil {
            try? await Task.sleep(for: .seconds(0.6))
            capture(to: "\(dir)/theater-qc-popout-edit-\(mode).png", window: monitor)
            model.cancelTheaterQCInlineEdit()
        }
        model.clearSeasonSong(.opening, scope: .job(sample.job.uid), undoManager: nil)
        checkWindowButtons(in: monitor, title: model.theaterQC?.titleLeading, name: "theater-qc-popout-window-buttons-\(mode)")
        model.closeTheaterQC()
        monitor.contentView = nil
        monitor.close()
        try? await Task.sleep(for: .seconds(0.6))
        await model.theaterQCTeardownTask?.value
        sample.remove(from: model.container.mainContext)
    }

    /// Opens the editor on the dialogue line, as a click on it does. Returns its cue.
    private static func editTheaterQCDialogue(model: AppModel) -> UUID? {
        let lines = model.theaterQC?.visibleCues.flatMap(\.lines) ?? []
        let areas = TheaterQCEngine.clickAreas(
            for: lines, rendered: model.theaterQCPlayer.engine.renderedSubtitleRects.map(\.normalizedRect)
        )
        guard let (line, area) = zip(lines, areas).first(where: { $0.0.placement == .bottom }),
              model.beginTheaterQCInlineEdit(line, area: area) else { return nil }
        return line.cueID
    }

    /// 17f: the speed control at 1× and at another speed, in the key window and behind another one. AppKit colors
    /// native controls differently there, which is how the control once turned white.
    private static func captureTheaterQCSpeeds(model: AppModel, window: NSWindow, path: String, mode: String) async {
        let other = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 80), styleMask: [.titled],
                             backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        for (speed, isKey, name) in [(1.0, false, "inactive"), (1.5, true, "fast"), (1.5, false, "fast-inactive")] {
            await model.theaterQCPlayer.setSpeed(speed).value
            if !isKey {
                NSApp.activate()
                other.makeKeyAndOrderFront(nil)
            }
            try? await Task.sleep(for: .seconds(0.5))
            capture(to: "\(path)-\(name)-\(mode).png", window: window, isKey: isKey)
        }
        other.close()
        await model.theaterQCPlayer.setSpeed(1).value
        window.makeKeyAndOrderFront(nil)
    }

    /// The timed Theater QC checks: every window size, the picture growing without the bars, and the pop-out window.
    private static func checkTheaterQCWindow(model: AppModel, dir: String, openWindow: OpenWindowAction) async {
        guard let sample = await openTheaterQCSample(model: model),
              let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else { return }
        await checkTheaterQCResize(model: model, dir: dir)
        await checkVideoGrows(model: model, window: window, dir: dir)
        await checkTheaterQCKeys(model: model, window: window, name: "embedded")
        // The first row lies under the title bar, where a click must still reach the buttons.
        await clickDone(in: window)
        for _ in 0..<20 where model.theaterQC != nil { try? await Task.sleep(for: .seconds(0.1)) }
        report("theater-qc-embedded-done", model.theaterQC == nil, "session \(model.theaterQC != nil)")
        model.closeTheaterQC()
        await model.theaterQCTeardownTask?.value
        try? await Task.sleep(for: .seconds(0.6))
        report("theater-qc-closed-title-bar", window.toolbar?.isVisible == true && !window.titlebarAppearsTransparent,
               "toolbar \(String(describing: window.toolbar?.isVisible)), transparent \(window.titlebarAppearsTransparent)")
        await checkPopOutWindow(model: model, scope: .job(sample.job.uid), openWindow: openWindow)
        sample.remove(from: model.container.mainContext)
    }

    struct ClipSample {
        let job: ExtractionJob
        let cues: [SubtitleCue]
        let folder: URL

        func remove(from context: ModelContext) {
            // Not `cues`: an undone deletion put new objects in the place of some.
            let uid = job.uid
            (try? context.fetch(FetchDescriptor<SubtitleCue>(predicate: #Predicate { $0.jobUID == uid })))?.forEach(context.delete)
            context.delete(job)
            try? context.save()
            try? FileManager.default.removeItem(at: folder)
        }
    }

    /// 17c: the main window must take every size while Theater QC is open inside it, from code and by its corner.
    private static func checkTheaterQCResize(model: AppModel, dir: String) async {
        guard let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else { return }
        let original = window.frame
        for layout in [TheaterQCSubtitleLayout.bands, .overlay] {
            model.setTheaterQCLayout(layout)
            for size in [NSSize(width: 880, height: 560), NSSize(width: 1160, height: 760), NSSize(width: 1440, height: 900)] {
                window.setFrame(NSRect(origin: .zero, size: size), display: true)
                try? await Task.sleep(for: .seconds(0.8))
                let name = "theater-qc-resize-\(layout.rawValue)-\(Int(size.width))x\(Int(size.height))"
                // A Mac's screen can be shorter than the largest size.
                let limit = window.screen?.visibleFrame.size ?? size
                let expected = NSSize(width: min(size.width, limit.width), height: min(size.height, limit.height))
                report(name, window.frame.size == size || window.frame.size == expected, "\(window.frame.size)")
                capture(to: "\(dir)/\(name).png", window: window)
            }
            window.setFrame(NSRect(x: 40, y: 200, width: 1000, height: 640), display: true)
            for change in [NSSize(width: -120, height: -80), NSSize(width: 160, height: 60)] {
                let before = window.frame.size
                await dragCorner(of: window, by: change)
                let after = window.frame.size
                let expected = NSSize(width: before.width + change.width, height: before.height + change.height)
                report(
                    "theater-qc-drag-\(layout.rawValue)",
                    abs(after.width - expected.width) <= 4 && abs(after.height - expected.height) <= 4, "\(before) to \(after)"
                )
            }
        }
        model.setTheaterQCLayout(.bands)
        window.setFrame(original, display: true)
        try? await Task.sleep(for: .seconds(0.4))
    }

    /// 17d: the close, minimize and full-screen buttons must stay on top of the bar that shares their row.
    private static func checkWindowButtons(in window: NSWindow, title: CGFloat?, name: String) {
        let kinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        let covered = kinds.filter { kind in
            guard let button = window.standardWindowButton(kind), let frame = window.contentView?.superview else { return true }
            let center = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
            guard let hit = frame.superview?.hitTest(center) ?? frame.hitTest(frame.convert(center, from: nil)) else { return true }
            return !(hit === button || hit.isDescendant(of: button))
        }
        let height = window.contentView?.safeAreaInsets.top ?? 0
        let end = window.standardWindowButton(.zoomButton).map { $0.convert($0.bounds, to: nil).maxX } ?? 0
        report(
            name, covered.isEmpty && window.titlebarAppearsTransparent && (title ?? 0) > end,
            "covered \(covered.map(\.rawValue)), title bar \(height), title at \(title ?? 0) after buttons ending at \(end)"
        )
    }

    /// 17d: during playback the picture must grow into the space of the bars once they hide, and shrink back on pause.
    /// The window ignores the real pointer meanwhile, so one resting over a bar never decides the result.
    private static func checkVideoGrows(model: AppModel, window: NSWindow, dir: String) async {
        guard let session = model.theaterQC else { return }
        let original = window.frame
        model.theaterQCPlayer.pause()
        try? await Task.sleep(for: .seconds(0.3))
        TheaterQCControls.hidesInSnapshots = true
        window.ignoresMouseEvents = true
        for size in [NSSize(width: 880, height: 560), NSSize(width: 1160, height: 760)] {
            for layout in [TheaterQCSubtitleLayout.bands, .overlay] {
                window.setFrame(NSRect(origin: NSPoint(x: 40, y: 40), size: size), display: true)
                model.setTheaterQCLayout(layout)
                model.seekTheaterQC(toMs: 1_000)
                try? await Task.sleep(for: .seconds(1))
                let shown = session.renderedVideoSize
                model.theaterQCPlayer.play()
                // 2.5 s of rest, then the animation.
                try? await Task.sleep(for: .seconds(3.8))
                let hidden = session.renderedVideoSize
                let name = "theater-qc-hidden-\(layout.rawValue)-\(Int(size.width))x\(Int(size.height))"
                capture(to: "\(dir)/\(name).png", window: window)
                model.theaterQCPlayer.pause()
                try? await Task.sleep(for: .seconds(1))
                let back = session.renderedVideoSize
                // Overlay keeps clear of the visible bars too. Only its width can limit how much it grows.
                let grew = shown.width > 0 && hidden.height > shown.height + 40
                print("SNAPSHOT measure \(name): video \(Int(shown.width))x\(Int(shown.height)) to \(Int(hidden.width))x\(Int(hidden.height)) pt, window content \(Int(window.frame.height)) pt")
                report(name, grew && abs(back.height - shown.height) < 1, "\(shown) to \(hidden), back to \(back)")
            }
        }
        window.ignoresMouseEvents = false
        TheaterQCControls.hidesInSnapshots = false
        model.setTheaterQCLayout(.bands)
        window.setFrame(original, display: true)
        try? await Task.sleep(for: .seconds(0.4))
    }

    /// Posts the drag to this process only, so the pointer on screen stays where it is.
    private static func dragCorner(of window: NSWindow, by change: NSSize) async {
        let start = NSPoint(x: window.frame.width - 2, y: 2)
        func post(_ type: NSEvent.EventType, at fraction: CGFloat) {
            let point = NSPoint(x: start.x + change.width * fraction, y: start.y - change.height * fraction)
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ) else { return }
            NSApp.postEvent(event, atStart: false)
        }
        post(.leftMouseDown, at: 0)
        // The window measures from the first move, so a tiny one comes first.
        post(.leftMouseDragged, at: 0.01)
        for step in 1...8 { post(.leftMouseDragged, at: CGFloat(step) / 8) }
        post(.leftMouseUp, at: 1)
        try? await Task.sleep(for: .seconds(1))
    }

    /// 17c: **Done** and the red button must both close the real pop-out window and leave nothing behind,
    /// and the window must show Theater QC again each time it opens.
    private static func checkPopOutWindow(model: AppModel, scope: TheaterQCScope, openWindow: OpenWindowAction) async {
        func monitor() -> NSWindow? {
            NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix(AppWindowID.popOutMonitor) == true }
        }
        func wait(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<50 where !condition() { try? await Task.sleep(for: .seconds(0.1)) }
            return condition()
        }
        for close in ["done", "red-button", "done-again"] {
            model.preparePopOutTheaterQC(scope: scope)
            openWindow(id: AppWindowID.popOutMonitor)
            let opened = await wait {
                monitor() != nil && model.isPopOutMonitorOpen && model.popOutMonitorMode == .theaterQC
                    && model.theaterQC != nil && model.theaterQCPlayer.isFileLoaded
            }
            report("theater-qc-popout-open-before-\(close)", opened, "mode \(String(describing: model.popOutMonitorMode))")
            guard let window = monitor() else { return }
            try? await Task.sleep(for: .seconds(0.5))
            checkWindowButtons(in: window, title: model.theaterQC?.titleLeading, name: "theater-qc-popout-buttons-before-\(close)")
            if close == "done" { await checkTheaterQCKeys(model: model, window: window, name: "popout") }
            if close == "red-button" {
                window.performClose(nil)
            } else {
                await clickDone(in: window)
            }
            let closed = await wait {
                monitor() == nil && !model.isPopOutMonitorOpen && model.popOutMonitorMode == nil && model.theaterQC == nil
            }
            await model.popOutTeardownTask?.value
            await model.theaterQCTeardownTask?.value
            report(
                "theater-qc-popout-\(close)", closed && model.theaterQCPlayer.loadedVideoURL == nil,
                "window \(monitor() != nil), mode \(String(describing: model.popOutMonitorMode)), session \(model.theaterQC != nil)"
            )
            if !closed { window.close() }
        }
    }

    /// 17f: real key presses. The arrows move 5 s, comma and period one frame. An open editor gets them as text, and a
    /// real click on its delete button removes the line until ⌘Z.
    private static func checkTheaterQCKeys(model: AppModel, window: NSWindow, name: String) async {
        let player = model.theaterQCPlayer
        func wait(_ condition: () -> Bool) async -> Bool {
            for _ in 0..<40 where !condition() { try? await Task.sleep(for: .seconds(0.05)) }
            return condition()
        }
        func press(_ key: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) { Self.press(key, code, flags, in: window) }
        _ = await makeKey(window)
        player.pause()
        model.seekTheaterQC(toMs: 2_000)
        guard await wait({ window.isKeyWindow && !player.isPlaying && player.currentPlayheadMs() == 2_000 }) else {
            return report("theater-qc-keys-\(name)", false, "key window \(window.isKeyWindow), at \(player.currentPlayheadMs())")
        }
        let left = "\u{F702}", right = "\u{F703}"
        let moves: [(String, String, UInt16, NSEvent.ModifierFlags, Int)] = [
            ("→", right, 124, [], 7_000), ("←", left, 123, [], 2_000), (".", ".", 47, [], 2_042), (",", ",", 43, [], 2_000),
            ("⌥→", right, 124, .option, 2_042), ("⌥←", left, 123, .option, 2_000), ("← at the start", left, 123, [], 0),
        ]
        var wrong: [String] = []
        for (title, key, code, flags, target) in moves {
            press(key, code, flags)
            if await !wait({ abs(player.currentPlayheadMs() - target) <= 2 }) { wrong.append("\(title) went to \(player.currentPlayheadMs())") }
        }
        report("theater-qc-keys-\(name)", wrong.isEmpty, wrong.joined(separator: ", "))

        guard let id = editTheaterQCDialogue(model: model), let original = model.theaterQC?.inlineEdit?.original,
              await wait({ (window.firstResponder as? NSTextView)?.selectedRange().length == original.utf16.count }) else {
            return report("theater-qc-typing-\(name)", false, "\(window.firstResponder.map { "\(type(of: $0))" } ?? "nothing") has the focus")
        }
        let before = player.currentPlayheadMs()
        for (key, code) in [(right, 124), (",", 43), (".", 47), (" ", 49)] as [(String, UInt16)] { press(key, code) }
        let typed = await wait { model.theaterQC?.inlineEdit?.text == original + ",. " }
        report("theater-qc-typing-\(name)", typed && !player.isPlaying && player.currentPlayheadMs() == before,
               "“\(model.theaterQC?.inlineEdit?.text ?? "")”, playing \(player.isPlaying), at \(player.currentPlayheadMs())")

        // The button follows the text in the editor.
        if let text = (window.firstResponder as? NSTextView)?.enclosingScrollView {
            let frame = text.convert(text.bounds, to: nil)
            await click(at: NSPoint(x: frame.maxX + Space.xs + LayoutMetric.theaterBarButtonHeight / 2, y: frame.midY), in: window)
        }
        let deleted = await wait { model.fetchCue(uid: id) == nil && model.theaterQC?.inlineEdit == nil }
        press("z", 6, .command)
        let restored = await wait { model.fetchCue(uid: id)?.editedText.isEmpty == false }
        report("theater-qc-delete-\(name)", deleted && restored, "deleted \(deleted), ⌘Z restored \(restored)")
    }

    /// **Done** sits at the end of the top bar. A click reaches it while another app has the keyboard; Esc would not.
    private static func clickDone(in window: NSWindow) async {
        guard let zoom = window.standardWindowButton(.zoomButton) else { return }
        // It shares its row with the window's buttons.
        let row = zoom.convert(NSPoint(x: zoom.bounds.midX, y: zoom.bounds.midY), to: nil).y
        await click(at: NSPoint(x: window.frame.width - Space.lg - Space.md, y: row), in: window)
    }

    /// macOS may hold the focus back while another app is in use.
    static func makeKey(_ window: NSWindow, seconds: Int = 5) async -> Bool {
        for _ in 0..<(5 * seconds) where !window.isKeyWindow {
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .seconds(0.2))
        }
        return window.isKeyWindow
    }

    static func click(at point: NSPoint, in window: NSWindow) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ) else { return }
            NSApp.postEvent(event, atStart: false)
            try? await Task.sleep(for: .seconds(0.1))
        }
    }

    static func report(_ name: String, _ passed: Bool, _ detail: String) {
        print(passed ? "SNAPSHOT check \(name): PASS" : "SNAPSHOT missing \(name): \(detail)")
    }

    static func makeTheaterQCClip(ffmpeg: String, size: NSSize = NSSize(width: 1_280, height: 720)) async -> URL? {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "MultiLockOnSystem-theater-preview-\(ProcessInfo.processInfo.processIdentifier)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let still = folder.appending(path: "still.png"), clip = folder.appending(path: "Sample Episode 01.mkv")
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let graphics = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let frame = NSRect(origin: .zero, size: size)
        NSGradient(starting: .systemIndigo, ending: .systemTeal)?.draw(in: frame, angle: 60)
        let shadow = NSShadow()
        shadow.shadowBlurRadius = 6
        shadow.shadowColor = .black
        let line = NSAttributedString(string: "Akari, wait! The storeroom is locked.", attributes: [
            .font: NSFont.boldSystemFont(ofSize: size.width / 30), .foregroundColor: NSColor.white, .shadow: shadow,
        ])
        line.draw(at: NSPoint(x: (frame.width - line.size().width) / 2, y: 40))
        NSGraphicsContext.restoreGraphicsState()
        guard let data = rep.representation(using: .png, properties: [:]),
              (try? data.write(to: still)) != nil else { return nil }
        let (input, output) = (still.path, clip.path)
        return await BackgroundIO.run {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: ffmpeg)
            process.arguments = ["-y", "-v", "error", "-nostdin", "-loop", "1", "-framerate", "24", "-i", input,
                                 "-f", "lavfi", "-i", "anullsrc=r=48000:cl=stereo", "-t", "10",
                                 "-c:v", "mpeg4", "-q:v", "3", "-pix_fmt", "yuv420p", "-c:a", "pcm_s16le", output]
            process.standardError = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return nil }
            process.waitUntilExit()
            return process.terminationStatus == 0 ? clip : nil
        }
    }

    private static func prepareBatchFolderImportPreview() -> URL {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "MultiLockOnSystem-batch-preview", directoryHint: .isDirectory)
        let fm = FileManager.default
        try? fm.removeItem(at: root)
        try? fm.createDirectory(at: root.appending(path: "Extras", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try? fm.createDirectory(at: root.appending(path: "Disc1/VIDEO_TS", directoryHint: .isDirectory), withIntermediateDirectories: true)

        let files = [
            "Ep 1.mkv",
            "Ep 2.mkv",
            "Ep 10.mkv",
            "Ep 03.idx",
            "Ep 03.sub",
            "Ep 03.mkv",
            "VTS_01_1.VOB",
            "VTS_01_0.IFO",
            "Extras/NCOP.mkv",
            "Disc1/VIDEO_TS/VIDEO_TS.IFO",
            "Disc1/VIDEO_TS/VTS_01_0.IFO",
            "Disc1/VIDEO_TS/VTS_01_1.VOB",
        ]
        for rel in files {
            try? Data([0x00]).write(to: root.appending(path: rel))
        }
        return root
    }
}
