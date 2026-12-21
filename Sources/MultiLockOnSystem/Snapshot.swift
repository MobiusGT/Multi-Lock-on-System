import AppKit
import IOKit.pwr_mgt
import MultiLockOnSystemKit
import SwiftUI

/// Snapshot harness for automated visual and layout-grid verification.
/// Writes <page>-light.png, <page>-dark.png, settings-<tab>-light.png, settings-<tab>-dark.png,
/// and companion *-layout.json files, then quits cleanly.
/// `APP_SNAPSHOT_SIZE=880x560` resizes the main window first, to check pages at the minimum size.
enum Snapshot {
    // MenuBarExtra has a visible window too. Capture the Settings scene's actual host.
    private static weak var settingsWindow: NSWindow?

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

    static func runIfRequested(model: AppModel, openSettings: OpenSettingsAction) {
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
            if let size = env["APP_SNAPSHOT_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), size.count == 2,
               let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) {
                window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: size[0], height: size[1])),
                                display: true)
            }

            for mode in ["light", "dark"] {
                NSApp.appearance = NSAppearance(named: mode == "light" ? .aqua : .darkAqua)
                for page in SidebarItem.allCases where only?.contains(page.rawValue) ?? true {
                    model.dependencies.simulatedMissingTools = nil
                    model.sidebar = page
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/\(page.rawValue)-\(mode).png")
                }
                if only == nil || only?.contains("capture-queue-missing-deps") == true {
                    model.sidebar = .captureQueue
                    model.dependencies.simulatedMissingTools = ["ffmpeg", "uv"]
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/capture-queue-missing-deps-\(mode).png")
                    model.dependencies.simulatedMissingTools = nil
                }
                if only == nil || only?.contains("capture-queue-inspector") == true {
                    model.sidebar = .captureQueue
                    model.showInspector = true
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/capture-queue-inspector-\(mode).png")
                    model.showInspector = false
                }
                if only == nil || only?.contains("capture-queue-batch") == true {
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
                    model.extractionProgressFraction = 0.62
                    model.extractionProgressText = "Stage 2 Vision OCR · Sheet 2 / 3"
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
                    model.extractionProgressFraction = 0
                    model.extractionProgressText = ""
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
                if only == nil || only?.contains("vobsub-inspector") == true {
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
                    model.sidebar = .sttCompare
                    model.sttCompareLayout = .splitTable
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/stt-compare-table-\(mode).png")
                    model.sttCompareLayout = .cards
                }
                // `karaoke` (Classic Fansub) is captured by the page loop; this adds Vertical Right.
                if only == nil || only?.contains("karaoke-vertical") == true {
                    model.sidebar = .karaoke
                    let originalLayout = model.karaokeRenderConfig.layout
                    model.karaokeRenderConfig.layout = .verticalRight
                    try? await Task.sleep(for: .seconds(0.8))
                    capture(to: "\(dir)/karaoke-vertical-\(mode).png")
                    model.karaokeRenderConfig.layout = originalLayout
                }
                if only == nil || only?.contains("capture-queue-season") == true {
                    model.sidebar = .captureQueue
                    model.showInspector = false
                    model.showSeasonConsistency = true
                    // The audit runs off the main actor; wait for the seeded multi-episode report.
                    for _ in 0..<20 where model.seasonConsistencyReport == nil || model.isAuditingSeason {
                        try? await Task.sleep(for: .seconds(0.2))
                    }
                    try? await Task.sleep(for: .seconds(0.6))
                    capture(to: "\(dir)/capture-queue-season-\(mode).png")
                    model.showSeasonConsistency = false
                }
                if only == nil || only?.contains("kit-gallery") == true {
                    model.showKitGallery = true
                    try? await Task.sleep(for: .seconds(0.7))
                    capture(to: "\(dir)/kit-gallery-\(mode).png")
                    model.showKitGallery = false
                }
            }

            if only == nil || only?.contains("settings") == true {
                openSettings()
                try? await Task.sleep(for: .seconds(1.0))
                for mode in ["light", "dark"] {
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
                            model.settingsScrollTarget = "dependencies-bottom"
                            try? await Task.sleep(for: .seconds(0.5))
                            capture(to: "\(dir)/settings-dependencies-models-\(mode).png", window: settings)
                            model.settingsScrollTarget = nil
                        }
                        if tab == .engines {
                            model.settingsScrollTarget = "engines-bottom"
                            try? await Task.sleep(for: .seconds(0.5))
                            capture(to: "\(dir)/settings-engines-lower-\(mode).png", window: settings)
                            model.settingsScrollTarget = nil
                        }
                    }
                }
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

    private static func capture(to path: String, window: NSWindow? = nil) {
        if NSApp.isHidden { NSApp.unhideWithoutActivation() }
        guard let window = window ?? NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet }) else {
            print("SNAPSHOT no window")
            return
        }
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
        let size = window.contentView?.bounds.size ?? .zero
        GridProbes.shared.write(
            to: path.replacingOccurrences(of: ".png", with: "-layout.json"),
            window: size,
            contentTop: window.isSheet || window === settingsWindow
                ? nil : size.height - window.contentLayoutRect.maxY,
            onlyArea: window === settingsWindow ? "settings" : nil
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
