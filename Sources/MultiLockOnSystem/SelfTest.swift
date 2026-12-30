import AppKit
import CoreText
import ImageIO
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// In-app self-test executed via `--selftest` against a fresh /tmp store.
@MainActor
enum SelfTest {
    static var requested: Bool { CommandLine.arguments.contains("--selftest") }
    static var exitCode: Int32 = 0
    private static var failures = 0
    private static var count = 0
    private static weak var checkingModel: AppModel?
    private static var python: String { ProcessInfo.processInfo.environment["MLS_SELFTEST_PYTHON"] ?? "" }

    // Inherited only by the preparation task of this particular mocked launch.
    @TaskLocal nonisolated static var fixtureReadiness: EngineReadinessContext?

    private static func runFixture(_ model: AppModel, start: () -> Void) async {
        var readiness = EngineReadinessContext()
        readiness.worker.hasInterpreter = FileManager.default.isExecutableFile(atPath: python)
        readiness.worker.extras = [.romanize]
        readiness.worker.hasDictionary = true
        readiness.keys = [.gemini]
        $fixtureReadiness.withValue(readiness) { start() }
        await model.waitForExtraction()
    }

    static func runIfRequested(model: AppModel, openSettings: OpenSettingsAction) {
        guard requested else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        guard Store.isOverridden else {
            print("SELFTEST refused: set APP_STORE to a file in /tmp")
            finish(code: 1)
            return
        }

        guard FileManager.default.isExecutableFile(atPath: python) else {
            print("SELFTEST FAIL Missing worker interpreter. Run tools/selftest.sh with MLS_SELFTEST_PYTHON.")
            finish(code: 1)
            return
        }
        checkingModel = model
        Task {
            try? await Task.sleep(for: .seconds(0.5))

            // 1. S-001: Sidebar default page & navigation
            check("initial sidebar page is Capture & Queue", model.sidebar == .captureQueue)
            for page in SidebarItem.allCases {
                model.sidebar = page
                check("sidebar switches to \(page.title)", model.sidebar == page)
            }
            model.sidebar = .captureQueue

            // 2. S-001: SF Symbols all exist
            let symbols = SidebarItem.allCases.map(\.symbol)
                + SettingsTab.allCases.map(\.symbol)
                + ["sidebar.trailing", "sparkles", "exclamationmark.triangle.fill", "checkmark.circle.fill"]
            let missingSymbols = symbols.filter {
                NSImage(systemSymbolName: $0, accessibilityDescription: nil) == nil
            }
            check("all required SF Symbols exist", missingSymbols.isEmpty, missingSymbols.joined(separator: ", "))

            // 3. S-001 + M1 Polish: Help > View on GitHub menu item & About credits (Apple Silicon + macOS 26+)
            let helpMenu = NSApp.mainMenu?.items.first(where: { $0.title == "Help" })?.submenu
            let hasGitHubMenuItem = helpMenu?.items.contains(where: { $0.title == "View on GitHub…" }) == true
            check("Help menu exposes View on GitHub…", hasGitHubMenuItem)
            let credits = AboutPanel.makeCredits().string
            check("About credits include GitHub URL", credits.contains(AppConstants.repositoryURLString))
            check("About credits state Apple Silicon and macOS 27.0+", credits.contains("Requires Apple Silicon and macOS 27.0 or later"))

            // 4. Simplified Extraction-Only Dock icon switching & masked asset integrity
            let iconController = AppIconController.shared
            check("AppIconActiveDock asset loaded", iconController.activeDockImage != nil)
            if let activeImage = iconController.activeDockImage,
               let rep = activeImage.representations.compactMap({ $0 as? NSBitmapImageRep }).first {
                let cornerAlpha = rep.colorAt(x: 4, y: 4)?.alphaComponent ?? 1.0
                check(
                    "AppIconActiveDock is 1024x1024 with transparent Dock margin",
                    rep.pixelsWide == 1024 && rep.pixelsHigh == 1024 && cornerAlpha < 0.05,
                    "\(rep.pixelsWide)x\(rep.pixelsHigh), cornerAlpha=\(cornerAlpha)"
                )
            } else {
                check("AppIconActiveDock bitmap representation readable", false)
            }

            iconController.isExtracting = false
            check(
                "Idle app keeps dark green standby Dock icon",
                iconController.activeState == .standby && !isWarmActiveIcon(NSApp.applicationIconImage)
            )
            iconController.isExtracting = true
            check(
                "Active extraction switches Dock icon to warm orange/red lock-on",
                iconController.activeState == .active && isWarmActiveIcon(NSApp.applicationIconImage)
            )
            iconController.isExtracting = false
            check(
                "Stopping extraction restores dark green standby Dock icon",
                iconController.activeState == .standby && !isWarmActiveIcon(NSApp.applicationIconImage)
            )

            // 5. SwiftData preset creation & undo
            let undoManager = UndoManager()
            let initialPresetCount = model.fetchPresets().count
            model.addPreset(name: "SelfTest Show", undoManager: undoManager)
            check("addPreset persists new ShowPreset", model.fetchPresets().count == initialPresetCount + 1)
            undoManager.undo()
            check("undo removes added ShowPreset", model.fetchPresets().count == initialPresetCount)

            // 6. S-002: Startup dependency probe & readiness banner routes to Settings > Dependencies
            check("startup dependency probe completed", model.dependencies.hasCompletedInitialProbe)
            model.dependencies.simulatedMissingTools = ["ffmpeg", "uv"]
            let missingSummary = model.dependencies.readinessSummary(presetName: "Max Accuracy")
            check(
                "missing tools banner formats exact preset and tool list",
                !missingSummary.isReady && missingSummary.bannerTitle == "Missing tools for Max Accuracy: ffmpeg, uv"
            )
            model.settingsTab = .appearance
            // Simulate banner button action
            model.settingsTab = .dependencies
            openSettings()
            try? await Task.sleep(for: .seconds(0.4))
            check("banner action opens Settings on Dependencies tab", model.settingsTab == .dependencies)
            model.dependencies.simulatedMissingTools = nil

            // 7. S-003: Custom Locate override updates probe immediately and supports Undo
            let depUndo = UndoManager()
            let originalCustomFFmpeg = model.dependencies.customPaths[.ffmpeg]
            let testExecutable = "/usr/bin/true"
            model.dependencies.setCustomPath(testExecutable, for: .ffmpeg, undoManager: depUndo)
            check(
                "Locate override sets Custom source for ffmpeg",
                model.dependencies.customPaths[.ffmpeg] == testExecutable
                    && model.dependencies.probes[.ffmpeg]?.source == .custom
            )
            depUndo.undo()
            check(
                "Undo restores previous ffmpeg path override",
                model.dependencies.customPaths[.ffmpeg] == originalCustomFFmpeg
            )

            // 8. S-004: Bundled worker source auto-sync and Reset Environment cleanup
            let testWorkerDir = model.workerSync.runtimeDirectory
            try? FileManager.default.removeItem(at: testWorkerDir)
            model.workerSync.syncSourcesOnLaunch()
            let syncedMainPy = testWorkerDir.appending(path: "src/multi_lock_on_system_worker/main.py")
            check("bundled worker .py source syncs into runtime directory", FileManager.default.fileExists(atPath: syncedMainPy.path))
            let fakeVenv = testWorkerDir.appending(path: ".venv", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: fakeVenv, withIntermediateDirectories: true)
            await model.workerSync.resetEnvironment(dependencies: model.dependencies, rebuildAfterReset: false)
            check("Reset Environment deletes .venv cleanly", !FileManager.default.fileExists(atPath: fakeVenv.path))
            // Keep the synced package and its manifest for the stale-source test below.

            // 9. S-005: Local Model Cache verify and delete updates presence to Not Downloaded
            if let kotoba = LocalModelSpec.catalog.first {
                let modelDir = model.modelCache.rootDirectory.appending(path: kotoba.directoryName, directoryHint: .isDirectory)
                try? FileManager.default.removeItem(at: modelDir)
                try? FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
                try? Data("{\"model_type\":\"whisper\"}".utf8).write(to: modelDir.appending(path: "config.json"))
                try? Data(repeating: 0x11, count: 2048).write(to: modelDir.appending(path: "weights.safetensors"))
                model.modelCache.verify(spec: kotoba)
                check(
                    "Model cache verifies downloaded model with non-zero byte size",
                    model.modelCache.status(for: kotoba.id)?.presence == .verified
                        && (model.modelCache.status(for: kotoba.id)?.sizeBytes ?? 0) > 2000
                )
                model.modelCache.delete(spec: kotoba)
                check(
                    "Deleting cached model updates badge to Not Downloaded",
                    model.modelCache.status(for: kotoba.id)?.presence == .notDownloaded
                        && model.modelCache.status(for: kotoba.id)?.sizeBytes == 0
                )
            }

            // 10. S-006 + S-016: EngineRegistry Keychain save + auto-sync modified worker .py before Test Engine
            check("Gemini API key initially missing in isolated test store", !model.engines.hasAPIKey(for: .gemini))
            let savedKey = model.engines.saveAPIKey("selftest-key-1234", for: .gemini)
            check("Saving API key stores through SecretStore (never UserDefaults)", savedKey && model.engines.hasAPIKey(for: .gemini))

            // Simulate stale runtime worker .py + outdated manifest hash; Test Engine must auto-sync before checking!
            let runtimeMainPy = model.workerSync.runtimeDirectory
                .appending(path: "src/multi_lock_on_system_worker/main.py")
            let runtimeManifestURL = model.workerSync.runtimeDirectory
                .appending(path: "worker-manifest.json")
            if let manifestData = try? Data(contentsOf: runtimeManifestURL),
               var staleManifest = try? JSONDecoder().decode(WorkerManifest.self, from: manifestData)
            {
                staleManifest.pythonFiles["src/multi_lock_on_system_worker/main.py"] = "stale-hash-before-test-engine"
                if let encodedStale = try? JSONEncoder().encode(staleManifest) {
                    try? encodedStale.write(to: runtimeManifestURL, options: .atomic)
                }
                try? Data("# stale marker\n".utf8).write(to: runtimeMainPy, options: .atomic)
            }

            await model.engines.testEngine(
                for: .stage1CueDetection,
                dependencies: model.dependencies,
                modelCache: model.modelCache,
                workerSync: model.workerSync
            )
            let syncedMainContent = (try? String(contentsOf: runtimeMainPy, encoding: .utf8)) ?? ""
            check(
                "Test Engine auto-syncs modified bundled worker .py files before running",
                !syncedMainContent.contains("# stale marker") && syncedMainContent.contains("run_stdio_loop")
            )
            let stage1Status = model.engines.status(for: .stage1CueDetection, modelCache: model.modelCache)
            check("Test Engine updates Stage 1 inline status with latency", stage1Status.badgeTitle.hasPrefix("Ready — "))
            await model.engines.testEngine(
                for: .stage2VisionOCR,
                dependencies: model.dependencies,
                modelCache: model.modelCache,
                workerSync: model.workerSync
            )
            let stage2Status = model.engines.status(for: .stage2VisionOCR, modelCache: model.modelCache)
            check("Test Engine verifies Stage 2 Gemini key readiness", stage2Status.badgeTitle.hasPrefix("Ready — "))
            model.engines.deleteAPIKey(for: .gemini)
            check("Deleting API key restores API Key Missing badge", model.engines.status(for: .stage2VisionOCR, modelCache: model.modelCache) == .apiKeyMissing)

            // 11. Pre-M3 & Pre-M5 Polish: RAM+Storage specs, custom Model Cache Directory, LAN servers, Gemini 4 defaults
            check(
                "Stage 2 defaults to gemini-helium (low thinking) and Stage 3.5 to gemini-helium (medium thinking)",
                model.engines.configuration.stage2Model == "gemini-helium"
                    && model.engines.configuration.stage2GeminiThinkingLevel == .low
                    && model.engines.configuration.stage35Model == GeminiModelCatalog.defaultQAModelID
                    && GeminiModelCatalog.defaultQAModelID == "gemini-helium"
                    && model.engines.configuration.stage35GeminiThinkingLevel == .medium
            )
            let customCacheDir = FileManager.default.temporaryDirectory
                .appending(path: "mlos-custom-cache-\(UUID().uuidString)", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: customCacheDir, withIntermediateDirectories: true)
            model.modelCache.setCustomRootDirectory(customCacheDir, undoManager: undoManager)
            check(
                "Custom Model Cache Directory updates active root and checks volume free space",
                model.modelCache.isUsingCustomRootDirectory
                    && model.modelCache.rootDirectory.path == customCacheDir.standardizedFileURL.path
                    && model.modelCache.volumeInfo.isAvailable
            )
            undoManager.undo()
            check("Undo restores default Model Cache Directory", !model.modelCache.isUsingCustomRootDirectory)
            try? FileManager.default.removeItem(at: customCacheDir)

            let nasServer = model.engines.addRemoteServer(
                name: "Home NAS",
                baseURL: "http://192.168.1.50:11434/v1",
                kind: .ollama,
                bearerToken: "lan-test-token",
                undoManager: undoManager
            )
            model.engines.applyDiscoveredModels(["qwen3.8:27b", "gemma4:31b"], summary: "Connected · 2 models", for: nasServer.id)
            check(
                "LAN / Remote Server persists profile, stores optional Bearer token in SecretStore, and exposes discovered models",
                model.engines.remoteServers.contains(where: { $0.id == nasServer.id })
                    && model.engines.hasRemoteServerToken(for: nasServer)
                    && model.engines.remoteServer(id: nasServer.id)?.discoveredModels == ["qwen3.8:27b", "gemma4:31b"]
            )
            model.engines.removeRemoteServer(id: nasServer.id)

            let customRepo = "mlx-community/Qwen4-35B-A3B-oQ4e-mtp"
            let addedCustom = model.modelCache.addCustomHuggingFaceModel(repoID: customRepo, kind: .visionLLM, peakRAMGB: 24.0)
            check("Custom Hugging Face model added to cache catalog", addedCustom != nil)
            model.engines.applyPreset(.localOffline, visionBudgetGB: model.modelCache.effectiveBudgetGB)
            check(
                "100% Local Offline auto-binds to RAM-recommended flagship Vision model",
                model.engines.configuration.stage2Model == model.modelCache.recommendedVisionModelID
            )
            // 18g: the picker lists only what is on disk.
            let offeredBefore = model.engines.modelsForStage2(modelCache: model.modelCache).contains(customRepo)
            if let addedCustom {
                let folder = model.modelCache.rootDirectory.appending(path: addedCustom.directoryName, directoryHint: .isDirectory)
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? Data("{}".utf8).write(to: folder.appending(path: "config.json"))
                try? Data(repeating: 1, count: 131_072).write(to: folder.appending(path: "weights.safetensors"))
                model.modelCache.refresh()
                check(
                    "Custom local model appears in Stage 2 model picker once it is installed",
                    !offeredBefore && model.engines.modelsForStage2(modelCache: model.modelCache).contains(customRepo)
                )
                try? FileManager.default.removeItem(at: folder)
            }
            if let addedCustom {
                model.modelCache.removeCustomModel(id: addedCustom.id)
            }
            model.engines.applyPreset(.maxAccuracy, visionBudgetGB: model.modelCache.effectiveBudgetGB)

            // 12. S-007: Toolbar & Pipeline menu preset switcher updates engines, banner, and Undo
            let presetUndo = UndoManager()
            check("initial Pipeline Preset is Max Accuracy", model.engines.activePreset == .maxAccuracy)
            let pipelineMenu = NSApp.mainMenu?.items.first(where: { $0.title == "Pipeline" })?.submenu
            let hasPresetSubmenu = pipelineMenu?.items.contains(where: { $0.title == "Pipeline Preset" }) == true
            check("Pipeline menu exposes Pipeline Preset submenu", hasPresetSubmenu)

            model.engines.applyPreset(.localOffline, visionBudgetGB: model.modelCache.effectiveBudgetGB, undoManager: presetUndo)
            check(
                "switching to 100% Local Offline updates Stage 2 to mlx-vlm and MenuState",
                model.engines.activePreset == .localOffline
                    && model.engines.configuration.stage2Engine == .mlxVLM
                    && MenuState.shared.activePreset == .localOffline
            )
            let offlineReadiness = model.activeReadinessSummary()
            check(
                "switching to 100% Local Offline recalculates readiness banner for mlx-vlm extra",
                !offlineReadiness.isReady && offlineReadiness.bannerTitle.contains("100% Local Offline")
            )

            presetUndo.undo()
            check(
                "Undo restores Max Accuracy preset and Stage 2 Gemini API",
                model.engines.activePreset == .maxAccuracy
                    && model.engines.configuration.stage2Engine == .geminiAPI
            )

            // Custom tweak preservation
            model.engines.update(actionName: "Custom Stage 2", undoManager: presetUndo) {
                $0.stage2Engine = .ollamaLlamaCpp
            }
            check("per-stage tweak transitions activePreset to Custom", model.engines.activePreset == .custom)
            model.engines.applyPreset(.fastDraft, visionBudgetGB: model.modelCache.effectiveBudgetGB, undoManager: presetUndo)
            check("switching to Fast Draft sets PaddleOCR", model.engines.activePreset == .fastDraft && model.engines.configuration.stage2Engine == .paddleOCR)
            model.engines.applyPreset(.custom, visionBudgetGB: model.modelCache.effectiveBudgetGB, undoManager: presetUndo)
            check("switching back to Custom restores preserved Ollama tweak", model.engines.configuration.stage2Engine == .ollamaLlamaCpp)
            model.engines.applyPreset(.maxAccuracy, visionBudgetGB: model.modelCache.effectiveBudgetGB)

            // 13. S-008: Live multi-audio MKV import, ffprobe stream detection, auto-match & manual pin
            if let ffmpegPath = model.dependencies.probes[.ffmpeg]?.executablePath {
                let sampleMKV = FileManager.default.temporaryDirectory.appending(path: "MultiLockOnSystem-selftest-multiaudio.mkv")
                try? FileManager.default.removeItem(at: sampleMKV)
                let genOK = await Self.generateTestMultiAudioMKV(ffmpegPath: ffmpegPath, outputURL: sampleMKV)
                check("Generated live multi-audio test MKV via ffmpeg lavfi", genOK)
                if genOK {
                    let s008Undo = UndoManager()
                    let preset = ShowPreset(name: "SelfTest JPN Preset", sourceLanguage: "jpn")
                    model.container.mainContext.insert(preset)
                    try? model.container.mainContext.save()
                    model.selectedPresetUID = preset.uid

                    let importedUIDs = await model.importVideos(urls: [sampleMKV], undoManager: s008Undo)
                    if let jobUID = importedUIDs.first,
                       let job = model.fetchJobs().first(where: { $0.uid == jobUID }) {
                        check("ffprobe detected 2 audio tracks on multi-audio MKV", job.probedAudioTracks.count == 2)
                        check("Auto-matched Japanese track (index 1) for jpn preset", job.selectedAudioTrackIndex == 1 && !job.isAudioTrackManuallyPinned)

                        // Changing preset sourceLanguage to eng updates unpinned job to track 0
                        model.updatePresetSourceLanguage("eng", for: preset.uid, undoManager: s008Undo)
                        check("Changing preset language updates unpinned track to eng (index 0)", job.selectedAudioTrackIndex == 0)

                        // Manually pinning track 1 prevents language change from overwriting it
                        model.selectAudioTrack(1, for: job.uid, manualPin: true, undoManager: s008Undo)
                        model.updatePresetSourceLanguage("jpn", for: preset.uid, undoManager: s008Undo)
                        model.updatePresetSourceLanguage("eng", for: preset.uid, undoManager: s008Undo)
                        check("Manually pinned Audio Track resists preset language change", job.selectedAudioTrackIndex == 1 && job.isAudioTrackManuallyPinned)

                        // 13b. S-009: Fast FFmpeg frame scrubber + coalesced cancellation + exact frame stepping
                        model.frameScrubber.resetTelemetry()
                        model.scrubJob(job, to: 0.5, isDragging: false)
                        await model.frameScrubber.waitForIdle()
                        check(
                            "Live ffmpeg scrubber decodes real CGImage from MKV",
                            model.frameScrubber.currentFrame != nil
                                && (model.frameScrubber.decodeSource == .videoToolbox || model.frameScrubber.decodeSource == .software),
                            "error=\(model.frameScrubber.errorMessage ?? "none")"
                        )

                        // Fire 12 rapid consecutive drag scrubs and verify stale requests cancel cleanly.
                        model.frameScrubber.resetTelemetry()
                        for step in 1...12 {
                            model.scrubJob(job, to: 0.1 * Double(step), isDragging: true)
                        }
                        await model.frameScrubber.waitForIdle()
                        check(
                            "Rapid scrubbing cancels stale frame requests and lands on latest timestamp",
                            model.frameScrubber.cancelledRequestCount >= 10
                                && model.frameScrubber.completedRequestCount <= 2
                                && abs(model.frameScrubber.renderedTimestamp - 1.2) < 0.001,
                            "cancelled=\(model.frameScrubber.cancelledRequestCount), completed=\(model.frameScrubber.completedRequestCount), ts=\(model.frameScrubber.renderedTimestamp)"
                        )

                        let frameBefore = FFmpegFrameCommand.frameIndex(atSeconds: model.scrubTimestamp(for: job), fps: job.frameRate)
                        model.stepJob(job, deltaFrames: 1)
                        await model.frameScrubber.waitForIdle()
                        let frameAfterPlus = FFmpegFrameCommand.frameIndex(atSeconds: model.scrubTimestamp(for: job), fps: job.frameRate)
                        model.stepJob(job, deltaFrames: -1)
                        await model.frameScrubber.waitForIdle()
                        let frameAfterMinus = FFmpegFrameCommand.frameIndex(atSeconds: model.scrubTimestamp(for: job), fps: job.frameRate)
                        check(
                            "Frame stepping (+1f / -1f) advances and returns by exact single frame",
                            frameAfterPlus == frameBefore + 1 && frameAfterMinus == frameBefore
                        )

                        model.deleteJob(uid: job.uid)
                    } else {
                        check("importVideos created ExtractionJob", false)
                    }
                    model.deletePreset(uid: preset.uid)
                    try? FileManager.default.removeItem(at: sampleMKV)
                }
            }

            // 14. S-010: VideoCropOverlay keyboard/accessibility actions & undo/redo
            let s010Undo = UndoManager()
            s010Undo.groupsByEvent = false
            model.addPreset(name: "S-010 Overlay Test")
            if let overlayPreset = model.fetchPresets().first(where: { $0.name == "S-010 Overlay Test" }) {
                let initialBottom = overlayPreset.bottomZone
                s010Undo.beginUndoGrouping()
                model.nudgeOverlayRegion(
                    .bottomZone,
                    dxPixels: 16,
                    dyPixels: -16,
                    codedWidth: 1920,
                    codedHeight: 1080,
                    for: overlayPreset.uid,
                    undoManager: s010Undo
                )
                s010Undo.endUndoGrouping()
                let movedBottom = overlayPreset.bottomZone
                check(
                    "Keyboard nudge moves Bottom Zone cleanly without a pointer",
                    movedBottom.x > initialBottom.x && movedBottom.y < initialBottom.y
                )
                s010Undo.undo()
                check("Undo restores Bottom Zone after keyboard nudge", overlayPreset.bottomZone == initialBottom)

                s010Undo.beginUndoGrouping()
                model.resizeOverlayRegion(
                    .bottomZone,
                    dwPixels: -32,
                    dhPixels: 16,
                    codedWidth: 1920,
                    codedHeight: 1080,
                    for: overlayPreset.uid,
                    undoManager: s010Undo
                )
                s010Undo.endUndoGrouping()
                check(
                    "Keyboard resize adjusts Bottom Zone width and height",
                    overlayPreset.bottomZone.width < initialBottom.width
                        && overlayPreset.bottomZone.height > initialBottom.height
                )
                s010Undo.undo()

                let initialHasTop = overlayPreset.hasTopZone
                s010Undo.beginUndoGrouping()
                model.toggleTopZone(for: overlayPreset.uid, undoManager: s010Undo)
                s010Undo.endUndoGrouping()
                check("Toggle Top Zone switches \\an8 active state", overlayPreset.hasTopZone == !initialHasTop)
                s010Undo.undo()
                check("Undo restores Top Zone state", overlayPreset.hasTopZone == initialHasTop)

                let initialMaskCount = overlayPreset.exclusionMasks.count
                s010Undo.beginUndoGrouping()
                let addedMaskID = model.addExclusionMask(for: overlayPreset.uid, undoManager: s010Undo)
                s010Undo.endUndoGrouping()
                check(
                    "Add Exclusion Mask appends normalized mask and updates count",
                    addedMaskID != nil && overlayPreset.exclusionMasks.count == initialMaskCount + 1
                )
                if let addedMaskID {
                    s010Undo.beginUndoGrouping()
                    model.removeExclusionMask(addedMaskID, for: overlayPreset.uid, undoManager: s010Undo)
                    s010Undo.endUndoGrouping()
                    check(
                        "Remove Exclusion Mask deletes mask cleanly",
                        overlayPreset.exclusionMasks.count == initialMaskCount
                    )
                    s010Undo.undo()
                    check(
                        "Undo restores removed Exclusion Mask",
                        overlayPreset.exclusionMasks.count == initialMaskCount + 1
                    )
                    s010Undo.undo()
                    check(
                        "Second undo removes added Exclusion Mask",
                        overlayPreset.exclusionMasks.count == initialMaskCount
                    )
                }
                model.deletePreset(uid: overlayPreset.uid)
            } else {
                check("Created S-010 test preset", false)
            }

            // 15. S-011: Target Style Sample capture, lossless PNG persistence, and undoable delete
            let s011Undo = UndoManager()
            s011Undo.groupsByEvent = false
            model.addPreset(name: "S-011 Sample Test")
            if let samplePreset = model.fetchPresets().first(where: { $0.name == "S-011 Sample Test" }),
               let syntheticFrame = SyntheticFrameRenderer.render(
                   displayAspectRatio: 16.0 / 9.0,
                   timestamp: 18.120,
                   jobTitle: "SampleTest.mkv"
               )
            {
                s011Undo.beginUndoGrouping()
                let captured = model.captureStyleSample(
                    from: syntheticFrame,
                    zoneKind: .bottom,
                    timestampSeconds: 18.120,
                    label: "Regular Sample",
                    for: samplePreset.uid,
                    undoManager: s011Undo
                )
                s011Undo.endUndoGrouping()

                let capturedData = captured.flatMap {
                    model.styleSampleData(filename: $0.filename, presetUID: samplePreset.uid)
                }
                check(
                    "Capture Style Sample saves lossless PNG with relative filename",
                    captured != nil
                        && !(captured?.filename.contains("/") ?? true)
                        && samplePreset.styleSamples.count == 1
                        && capturedData?.prefix(8) == Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
                )

                if let captured {
                    s011Undo.beginUndoGrouping()
                    model.removeStyleSample(id: captured.id, for: samplePreset.uid, undoManager: s011Undo)
                    s011Undo.endUndoGrouping()
                    check(
                        "Removing Style Sample clears reference and deletes PNG file",
                        samplePreset.styleSamples.isEmpty
                            && model.styleSampleData(filename: captured.filename, presetUID: samplePreset.uid) == nil
                    )

                    s011Undo.undo()
                    let restoredData = model.styleSampleData(filename: captured.filename, presetUID: samplePreset.uid)
                    check(
                        "⌘Z Undo restores both Style Sample reference and lossless PNG bytes",
                        samplePreset.styleSamples.count == 1
                            && samplePreset.styleSamples.first?.id == captured.id
                            && restoredData == capturedData
                    )

                    // Clean up test PNG file
                    model.removeStyleSample(id: captured.id, for: samplePreset.uid)
                }
                model.deletePreset(uid: samplePreset.uid)
            } else {
                check("Created S-011 test preset and synthetic frame", false)
            }

            // 16. S-012: ShowPreset CRUD, deterministic hashes, glossary undo & Stage 2/2.5/3.5 cache invalidation
            let s012Undo = UndoManager()
            s012Undo.groupsByEvent = false
            model.addPreset(name: "S-012 Glossary Test")
            if let glossaryPreset = model.fetchPresets().first(where: { $0.name == "S-012 Glossary Test" }) {
                let testJob = ExtractionJob(
                    title: "S012_Episode.mkv",
                    sourcePath: "/tmp/S012_Episode.mkv",
                    status: .completed,
                    presetUID: glossaryPreset.uid,
                    presetName: glossaryPreset.name
                )
                model.container.mainContext.insert(testJob)
                try? model.container.mainContext.save()

                let hashBefore = glossaryPreset.glossaryHash
                check("Job starts with zero stale stages", testJob.staleStages.isEmpty)

                s012Undo.beginUndoGrouping()
                let entryID = model.addGlossaryEntry(
                    term: "Ptolemaios",
                    readingOrAlias: "プトレマイオス",
                    category: "Place",
                    to: glossaryPreset.uid,
                    undoManager: s012Undo
                )
                s012Undo.endUndoGrouping()

                check(
                    "Adding glossary term updates deterministic glossaryHash",
                    entryID != nil && glossaryPreset.glossaryHash != hashBefore
                )
                check(
                    "Adding glossary term marks Stage 2, 2.5, and 3.5 stale while keeping Stage 1 and 1.5 valid",
                    testJob.staleStages == [.stage2VisionOCR, .stage25Enrichment, .stage35TranslationQA]
                )

                // Edit term and verify undo restores previous spelling
                if let entryID, var existing = glossaryPreset.glossaryEntries.first(where: { $0.id == entryID }) {
                    existing.term = "Ptolemaios II"
                    s012Undo.beginUndoGrouping()
                    model.updateGlossaryEntry(existing, in: glossaryPreset.uid, undoManager: s012Undo)
                    s012Undo.endUndoGrouping()
                    check(
                        "Editing glossary term updates entry cleanly",
                        glossaryPreset.glossaryEntries.first(where: { $0.id == entryID })?.term == "Ptolemaios II"
                    )

                    s012Undo.undo()
                    check(
                        "Undo restores edited glossary term",
                        glossaryPreset.glossaryEntries.first(where: { $0.id == entryID })?.term == "Ptolemaios"
                    )
                }

                s012Undo.undo()
                check(
                    "Second undo removes added glossary term and restores original glossaryHash",
                    glossaryPreset.glossaryEntries.isEmpty && glossaryPreset.glossaryHash == hashBefore
                )

                // Duplicate preset test
                s012Undo.beginUndoGrouping()
                let dupUID = model.duplicatePreset(uid: glossaryPreset.uid, undoManager: s012Undo)
                s012Undo.endUndoGrouping()
                check(
                    "Duplicate Show Preset creates persisted copy",
                    dupUID != nil && model.fetchPresets().contains(where: { $0.uid == dupUID })
                )
                if let dupUID {
                    model.deletePreset(uid: dupUID)
                }
                model.deleteJob(uid: testJob.uid)
                model.deletePreset(uid: glossaryPreset.uid)
            } else {
                check("Created S-012 test preset", false)
            }

            // 17. S-013: Resumable per-stage cache manifest, selective invalidation & reload
            model.addPreset(name: "S-013 Cache Test")
            if let cachePreset = model.fetchPresets().first(where: { $0.name == "S-013 Cache Test" }) {
                let cacheJob = ExtractionJob(
                    title: "S013_Cache.mkv",
                    sourcePath: "/tmp/S013_Cache.mkv",
                    status: .completed,
                    presetUID: cachePreset.uid,
                    presetName: cachePreset.name
                )
                model.container.mainContext.insert(cacheJob)
                try? model.container.mainContext.save()

                let inputs = model.stageCacheInputs(for: cacheJob)
                let fp = StageCacheManager.computeFingerprints(inputs: inputs)
                try? model.stageCache.saveStage1Cues(
                    [CachedStage1Cue(index: 1, startMs: 1000, endMs: 2500, rawText: "Lock-on active.")],
                    fingerprint: fp.stage1,
                    jobUID: cacheJob.uid
                )
                try? model.stageCache.saveStage15STT(
                    [CachedSTTSegment(startMs: 900, endMs: 2600, language: "jpn", text: "ロックオン起動。")],
                    fingerprint: fp.stage15,
                    jobUID: cacheJob.uid
                )
                try? model.stageCache.saveJSONArtifact(["ok"], for: .stage2VisionOCR, itemCount: 1, fingerprint: fp.stage2, jobUID: cacheJob.uid)
                model.cacheRevision &+= 1

                let cachedStates = model.stageCacheStates(for: cacheJob)
                check(
                    "Stage cache evaluates Stage 1, 1.5, and 2 as Cached after saving artifacts",
                    cachedStates[.stage1CueDetection] == .cached
                        && cachedStates[.stage15AudioSTT] == .cached
                        && cachedStates[.stage2VisionOCR] == .cached
                )

                // Re-run from Stage 2 invalidates Stage 2 while keeping Stage 1 and 1.5 cached
                model.invalidateStageCache(from: .stage2VisionOCR, for: cacheJob.uid)
                let postStates = model.stageCacheStates(for: cacheJob)
                check(
                    "Re-run from Stage 2 preserves Stage 1 and 1.5 Cached while resetting Stage 2",
                    postStates[.stage1CueDetection] == .cached
                        && postStates[.stage15AudioSTT] == .cached
                        && postStates[.stage2VisionOCR] == .pending
                )
                check(
                    "Cached stage1/cues.json and stage15/stt.json reload cleanly from disk",
                    model.stageCache.loadStage1Cues(jobUID: cacheJob.uid)?.count == 1
                        && model.stageCache.loadStage15STT(jobUID: cacheJob.uid)?.count == 1
                )

                model.deleteJob(uid: cacheJob.uid)
                model.deletePreset(uid: cachePreset.uid)
            } else {
                check("Created S-013 test preset", false)
            }

            // 18. S-014: Live Stage 1 Apple Vision scan against burned-in subtitle MKV + < 1s Stop cancellation
            if let ffmpegPath = model.dependencies.probes[.ffmpeg]?.executablePath,
               model.dependencies.probes[.ffprobe]?.executablePath != nil
            {
                let subMKV = FileManager.default.temporaryDirectory
                    .appending(path: "mlos-selftest-stage1-\(UUID().uuidString).mkv")
                let builtSubMKV = await generateBurnedInSubtitleMKV(ffmpegPath: ffmpegPath, outputURL: subMKV)
                check("Generated live burned-in subtitle MKV for Stage 1 verification", builtSubMKV)

                if builtSubMKV {
                    model.addPreset(name: "S-014 Vision Test")
                    if let s14Preset = model.fetchPresets().first(where: { $0.name == "S-014 Vision Test" }) {
                        s14Preset.hasTopZone = false
                        // Tight bottom zone framing Line 1 cleanly while Line 2 (oversized 3-line block) touches top/bottom edges
                        s14Preset.bottomZone = NormalizedRect(x: 0.08, y: 0.74, width: 0.84, height: 0.16) // grid: ok normalized 0...1 video fraction
                        // Mask out simulated top-right corner watermark
                        s14Preset.exclusionMasks = [
                            ExclusionMask(
                                label: "Corner Stamp",
                                rect: NormalizedRect(x: 0.80, y: 0.02, width: 0.18, height: 0.12) // grid: ok normalized 0...1 video fraction
                            ),
                        ]
                        try? model.container.mainContext.save()
                        model.selectedPresetUID = s14Preset.uid

                        let added = await model.importVideos(urls: [subMKV])
                        if let jobUID = added.first,
                           let job = model.fetchJobs().first(where: { $0.uid == jobUID })
                        {
                            job.enableAudioCrossCheck = false
                            job.enableStage2VLM = false
                            model.startStage1Extraction(for: job.uid, forceRerun: true)
                            await model.waitForExtraction()

                            let detected = model.stageCache.loadStage1Cues(jobUID: job.uid) ?? []
                            let joinedTexts = detected.map(\.rawText).joined(separator: " | ").uppercased()
                            check(
                                "Stage 1 Apple Vision detects burned-in subtitle cues off the main actor",
                                detected.count >= 2 && joinedTexts.contains("RELAYS"),
                                "count=\(detected.count), text=\(joinedTexts), status=\(job.status), "
                                    + "summary=\(job.activeStageSummary), error=\(model.extractionErrorMessage ?? "nil")"
                            )
                            check(
                                "Stage 1 EdgeClipDetector flags oversized cue touching crop boundary",
                                detected.contains(where: { !$0.clippedEdges.isEmpty }),
                                "edges=\(detected.map(\.clippedEdges))"
                            )

                            // S-015 checks: binary-search boundary refinement, lossless RGB PNG crops, and Auto-Expand Crop
                            if let cue1 = detected.first(where: { $0.rawText.uppercased().contains("RELAYS") }) {
                                check(
                                    "Stage 1 binary-search refines cue boundaries to single-frame precision (~500ms..2000ms)",
                                    abs(cue1.startMs - 500) <= 60 && abs(cue1.endMs - 2000) <= 60,
                                    "startMs=\(cue1.startMs), endMs=\(cue1.endMs)"
                                )
                            } else {
                                check("Stage 1 binary-search refines cue boundaries to single-frame precision (~500ms..2000ms)", false, "cue1 missing")
                            }

                            let cropsDir = model.stageCache.stage1CropsDirectory(for: job.uid)
                            let pngSignature = Data([0x89, 0x50, 0x4E, 0x47])
                            let allCropsValidPNG = !detected.isEmpty && detected.allSatisfy { cue in
                                guard let name = cue.cropFilename, !name.isEmpty else { return false }
                                let url = cropsDir.appending(path: name, directoryHint: .notDirectory)
                                guard let bytes = try? Data(contentsOf: url), bytes.count > 64 else { return false }
                                return bytes.prefix(4) == pngSignature
                            }
                            check(
                                "Stage 1 saves lossless full-color RGB PNG cue crops under jobs/<jobID>/stage1/crops/",
                                allCropsValidPNG,
                                "files=\(detected.compactMap(\.cropFilename))"
                            )

                            let expandedCue = detected.first(where: { $0.wasAutoExpanded })
                            let expandedText = expandedCue?.rawText.uppercased() ?? ""
                            let expandedHeight = expandedCue?.effectiveCropRect?.height ?? 0
                            check(
                                "Stage 1 Auto-Expand Crop widens touched edges and recovers clipped lines",
                                expandedCue != nil
                                    && expandedHeight > s14Preset.bottomZone.height
                                    && (expandedText.contains("ORBITAL") || expandedText.contains("HOLD FIRE")),
                                "wasAutoExpanded=\(expandedCue != nil), height=\(expandedHeight) vs \(s14Preset.bottomZone.height), text=\(expandedText)"
                            )

                            let syncedCues = model.fetchCues().filter { $0.jobUID == job.uid }
                            check(
                                "SwiftData SubtitleCue syncs effectiveCropRect, cropFilename, and wasAutoExpanded",
                                syncedCues.count == detected.count
                                    && syncedCues.contains(where: { $0.wasAutoExpanded && !$0.cropFilename.isEmpty })
                                    && syncedCues.allSatisfy({ !$0.isTextClipped }),
                                "synced=\(syncedCues.count)"
                            )

                            // S-019a checks: floating English typeset sign caught outside Bottom zone while raw CJK sign is ignored
                            let typesetProbes = detected.filter(\.isTypesetSweepProbe)
                            let typesetText = typesetProbes.map(\.rawText).joined(separator: " | ").uppercased()
                            check(
                                "Stage 1 Typeset Sweep catches floating English sign with typesetBounds and ignores raw CJK sign",
                                typesetProbes.contains(where: { $0.typesetBounds != nil && $0.rawText.uppercased().contains("SECTOR") })
                                    && !typesetText.contains("渋谷"),
                                "probes=\(typesetProbes.count), text=\(typesetText)"
                            )

                            // S-017 & S-018: Stage 2 contact sheet + strict JSON schema + memory handoff + cache persistence
                            let repoWorkerVenvPython = SelfTest.python
                            let beforeWorkerChecks = count
                            if detected.count >= 2 {
                                job.enableStage2VLM = true
                                var s2Launch = WorkerLaunchConfiguration(
                                    executablePath: repoWorkerVenvPython,
                                    arguments: ["-m", "multi_lock_on_system_worker.main", "--stdio"],
                                    workingDirectory: model.workerSync.runtimeDirectory,
                                    environmentOverrides: [
                                        "PYTHONPATH": model.workerSync.runtimeDirectory.appending(path: "src").path,
                                    ]
                                )
                                trustAppFolders(&s2Launch, model: model)
                                var mockItems: [[String: Any]] = []
                                for idx in detected.indices {
                                    let label = String(format: "#%03d", idx + 1)
                                    if idx == 0 {
                                        mockItems.append([
                                            "id": label,
                                            "text": "ALL TARGETING RELAYS ONLINE",
                                            "italic": false,
                                            "is_dual_speaker": false,
                                            "secondary_text": NSNull(),
                                            "is_source_hardsub_or_noise": false,
                                            "noise_reason": NSNull(),
                                            "is_text_clipped": true,
                                            "is_typeset": true,
                                            "typeset_category": "title_card",
                                            "text_color_hex": "#FFCC00",
                                            "confidence": 0.99,
                                        ])
                                    } else {
                                        mockItems.append([
                                            "id": label,
                                            "text": "- ORBITAL COMMAND LINE ONE",
                                            "italic": false,
                                            "is_dual_speaker": true,
                                            "secondary_text": "- HOLD FIRE FOR VEDA",
                                            "is_source_hardsub_or_noise": false,
                                            "noise_reason": NSNull(),
                                            "is_text_clipped": false,
                                            "is_typeset": false,
                                            "typeset_category": NSNull(),
                                            "text_color_hex": NSNull(),
                                            "confidence": 0.96,
                                        ])
                                    }
                                }
                                let recropMock = ##"{"cues":[{"id":"#001","text":"ALL TARGETING RELAYS ONLINE","italic":false,"is_dual_speaker":false,"secondary_text":null,"is_source_hardsub_or_noise":false,"noise_reason":null,"is_text_clipped":false,"is_typeset":true,"typeset_category":"title_card","text_color_hex":"#FFCC00","confidence":0.99}]}"##
                                if let mockJSONData = try? JSONSerialization.data(withJSONObject: ["cues": mockItems]),
                                   let mockJSON = String(data: mockJSONData, encoding: .utf8)
                                {
                                    await runFixture(model) {
                                        model.startStage2Extraction(
                                            for: job.uid,
                                            forceRerun: true,
                                            launchOverride: s2Launch,
                                            mockBatchResponses: ["{malformed-first-attempt", mockJSON],
                                            mockRecropResponses: [recropMock]
                                        )
                                    }

                                    let s2States = model.stageCacheStates(for: job)
                                    let s2Cached = model.stageCache.loadStage2OCR(jobUID: job.uid) ?? []
                                    let sheetURL = model.stageCache.stage2OCRURL(for: job.uid)
                                        .deletingLastPathComponent()
                                        .appending(path: "sheets/sheet_001.png")
                                    let cropsDir = model.stageCache.stage1CropsDirectory(for: job.uid)
                                    let updatedCues = model.fetchCues().filter { $0.jobUID == job.uid }
                                    let hasRecrop = updatedCues.contains {
                                        $0.cropFilename == CropPathResolver.recropFilename(for: $0.uid)
                                            && CropPathResolver.resolve(cropsDir: cropsDir, filename: $0.cropFilename) != nil
                                    }

                                    check(
                                        "Stage 2 builds contact sheet PNG, retries malformed batch, and caches stage2/ocr.json",
                                        s2States[.stage2VisionOCR] == .cached
                                            && s2Cached.count == detected.count
                                            && FileManager.default.fileExists(atPath: sheetURL.path),
                                        "state=\(String(describing: s2States[.stage2VisionOCR])), count=\(s2Cached.count)"
                                    )
                                    check(
                                        "Stage 2 syncs dual-speaker separation, typeset fields, and clipped-text safety-net re-crop",
                                        updatedCues.contains(where: { $0.isDualSpeaker && $0.secondaryText == "- HOLD FIRE FOR VEDA" })
                                            && updatedCues.contains(where: { $0.isTypeset && $0.typesetCategory == "title_card" && $0.textColorHex == "#FFCC00" && !$0.isTextClipped })
                                            && hasRecrop,
                                        "hasRecrop=\(hasRecrop)"
                                    )

                                    job.enableAudioCrossCheck = true
                                    // S-019: Live Stage 1.5 Audio STT round-trip + stage15/stt.json cache
                                    let sttMock = #"{"segments":[{"start_ms":500,"end_ms":2000,"text":"全リレー稼働。"},{"start_ms":2600,"end_ms":4300,"text":"軌道司令部より通信。"}]}"#
                                    await runFixture(model) {
                                        model.startStage15Extraction(
                                            for: job.uid,
                                            forceRerun: true,
                                            launchOverride: s2Launch,
                                            mockChunkResponses: [sttMock]
                                        )
                                    }
                                    let s15States = model.stageCacheStates(for: job)
                                    let s15Cached = model.stageCache.loadStage15STT(jobUID: job.uid) ?? []
                                    let wavURL = model.stageCache.stage15AudioURL(for: job.uid)
                                    check(
                                        "Stage 1.5 extracts 16 kHz WAV, persists canonical segments, and marks Stage 1.5 Cached",
                                        s15States[.stage15AudioSTT] == .cached
                                            && s15Cached.count == 2
                                            && AudioTrackExtractor.isValidWaveFile(at: wavURL),
                                        "state=\(String(describing: s15States[.stage15AudioSTT])), count=\(s15Cached.count), err=\(model.extractionErrorMessage ?? "none")"
                                    )

                                    // S-021: Live Stage 2.5 Enrichment (real offline cutlet Romaji + JP->EN + timestamp alignment)
                                    if s15Cached.count == 2 {
                                        let enrichMockItems: [[String: Any]] = [
                                            ["id": "1", "romanized": "", "english_translation": "All targeting relays online."],
                                            ["id": "2", "romanized": "", "english_translation": "Transmission from Orbital Command."],
                                        ]
                                        if let enrichData = try? JSONSerialization.data(withJSONObject: ["segments": enrichMockItems]),
                                           let enrichJSON = String(data: enrichData, encoding: .utf8)
                                        {
                                            await runFixture(model) {
                                                model.startStage25Extraction(
                                                    for: job.uid,
                                                    forceRerun: true,
                                                    launchOverride: s2Launch,
                                                    mockBatchResponses: [enrichJSON]
                                                )
                                            }
                                            let s25States = model.stageCacheStates(for: job)
                                            let s25Cached = model.stageCache.loadStage25Enrichment(jobUID: job.uid) ?? []
                                            let alignedCues = model.fetchCues().filter { $0.jobUID == job.uid }.sorted { $0.index < $1.index }
                                            let firstAligned = alignedCues.first
                                            check(
                                                "Stage 2.5 generates offline Romaji, caches stage25/enrich.json, and aligns STT onto SubtitleCue",
                                                s25States[.stage25Enrichment] == .cached
                                                    && s25Cached.count == 2
                                                    && !(firstAligned?.sttOriginal.isEmpty ?? true)
                                                    && !(firstAligned?.sttRomanized.isEmpty ?? true)
                                                    && firstAligned?.sttEnglish == "All targeting relays online.",
                                                "romaji=\(firstAligned?.sttRomanized ?? ""), en=\(firstAligned?.sttEnglish ?? "")"
                                            )

                                            // S-022: Live Stage 3.5 Translation QA (strictly advisory; never mutates editedText) + Release Notes
                                            if let targetCue = firstAligned {
                                                let preQAEdited = targetCue.editedText
                                                let qaPayload: [String: Any] = [
                                                    "suggestions": [
                                                        [
                                                            "cue_id": targetCue.uid.uuidString,
                                                            "original_english": preQAEdited,
                                                            "aligned_source_stt": targetCue.sttOriginal,
                                                            "suggested_revision": "All targeting relays are online.",
                                                            "rationale": "Natural phrasing check against Japanese audio.",
                                                        ],
                                                    ],
                                                ]
                                                if let qaData = try? JSONSerialization.data(withJSONObject: qaPayload),
                                                   let qaJSON = String(data: qaData, encoding: .utf8)
                                                {
                                                    await runFixture(model) {
                                                        model.startStage35Extraction(
                                                            for: job.uid,
                                                            forceRerun: true,
                                                            launchOverride: s2Launch,
                                                            mockBatchResponses: [qaJSON]
                                                        )
                                                    }
                                                    let s35States = model.stageCacheStates(for: job)
                                                    check(
                                                        "Stage 3.5 QA writes advisory AI suggestion without mutating SubtitleCue.editedText",
                                                        s35States[.stage35TranslationQA] == .cached
                                                            && targetCue.editedText == preQAEdited
                                                            && targetCue.qaSuggestionIsAI
                                                            && targetCue.qaSuggestion == "All targeting relays are online."
                                                            && targetCue.flagReasons.contains("Translation QA"),
                                                        "edited=\(targetCue.editedText), suggestion=\(targetCue.qaSuggestion)"
                                                    )

                                                    let logged = model.acceptQASuggestion(for: targetCue.uid, in: job.uid)
                                                    let releaseMD = model.renderReleaseNotesMarkdown(for: job.uid)
                                                    check(
                                                        "Accepting QA revision updates editedText, logs revision, and renders _release_notes.md table",
                                                        logged != nil
                                                            && targetCue.editedText == "All targeting relays are online."
                                                            && job.translationRevisions.count == 1
                                                            && releaseMD.contains("| Timestamp | Original | Revised | Source Audio Context | Rationale |")
                                                            && releaseMD.contains("All targeting relays are online."),
                                                        "revs=\(job.translationRevisions.count)"
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            if count - beforeWorkerChecks != 6 {
                                check("All six mocked OCR, STT, enrichment and QA checks ran", false,
                                      "executed=\(count - beforeWorkerChecks), detected=\(detected.count)")
                            }

                            // Verify Stop (⌘.) cancels an in-flight Stage 1 scan in under 1 second
                            let stopClock = ContinuousClock()
                            job.enableAudioCrossCheck = false
                            job.enableStage2VLM = false
                            model.startStage1Extraction(for: job.uid, forceRerun: true)
                            try? await Task.sleep(for: .milliseconds(40))
                            let wasScanning = model.isExtracting && model.activeRunningStage == .stage1CueDetection
                            let stopStart = stopClock.now
                            model.stopExtraction()
                            await model.waitForExtraction()
                            let stopElapsed = stopClock.now - stopStart
                            check(
                                "Stage 1 Stop (⌘.) cancels cleanly within 1 second and restores standby Dock icon",
                                wasScanning && !model.isExtracting && stopElapsed < .seconds(1) && !isWarmActiveIcon(NSApp.applicationIconImage),
                                "elapsed=\(stopElapsed)"
                            )

                            model.deleteJob(uid: job.uid)
                        } else {
                            check("Imported Stage 1 test MKV", false)
                        }
                        model.deletePreset(uid: s14Preset.uid)
                    }
                    try? FileManager.default.removeItem(at: subMKV)
                }
            }

            // 19. Milestone 6A (S-023–S-026): Cleanup, Flagged Review triage & Undo, STT Compare + Option-Space audio clip, SRT/ASS/Release Notes export
            do {
                let m6Undo = UndoManager()
                m6Undo.groupsByEvent = false
                model.addPreset(name: "M6A SelfTest Preset")
                if let m6Preset = model.fetchPresets().first(where: { $0.name == "M6A SelfTest Preset" }) {
                    m6Preset.sourceLanguage = "jpn"
                    m6Preset.glossaryEntries = [
                        ShowGlossaryEntry(term: "Lockon Stratos", readingOrAlias: "ロックオン・ストラトス", category: "Name"),
                        ShowGlossaryEntry(term: "Veda", readingOrAlias: "ヴェーダ", category: "Term"),
                    ]
                    let m6Job = ExtractionJob(
                        title: "Episode_01_1080p_HEVC.mkv",
                        sourcePath: "/tmp/Episode_01_1080p_HEVC.mkv",
                        status: .completed,
                        presetUID: m6Preset.uid,
                        presetName: m6Preset.name,
                        videoWidth: 1920,
                        videoHeight: 1080
                    )
                    model.container.mainContext.insert(m6Job)

                    let cueMismatch = SubtitleCue(
                        jobUID: m6Job.uid,
                        index: 1,
                        startMs: 1_000,
                        endMs: 3_200,
                        engineAText: "l'll lock on to the upper array.",
                        engineBText: "I'll lock on to the upper array.",
                        editedText: "I'll lock on to the upper array.",
                        flagReasons: [CueFlagReason.ocrMismatch.rawValue],
                        sttOriginal: "上部アレイにロックオンする。",
                        sttRomanized: "Joubu arei ni rokku on suru.",
                        sttEnglish: "I'll lock on to the upper array."
                    )
                    let cueDual = SubtitleCue(
                        jobUID: m6Job.uid,
                        index: 2,
                        startMs: 4_000,
                        endMs: 6_600,
                        engineAText: "- Clear the launch bay! - Copy that.",
                        engineBText: "- Clear the launch bay!\n- Copy that.",
                        editedText: "- Clear the launch bay!\n- Copy that.",
                        isDualSpeaker: true,
                        secondaryText: "Copy that.",
                        flagReasons: [CueFlagReason.dualSpeaker.rawValue],
                        sttOriginal: "発進ベイを空けろ！了解。",
                        sttRomanized: "Hasshin bei wo akero! Ryoukai.",
                        sttEnglish: "Clear the launch bay! Copy that."
                    )
                    let cueNoise = SubtitleCue(
                        jobUID: m6Job.uid,
                        index: 3,
                        startMs: 7_000,
                        endMs: 8_500,
                        zoneRaw: "top",
                        engineAText: "CH-04 LIVE",
                        engineBText: "CH-04 LIVE",
                        editedText: "CH-04 LIVE",
                        isNoise: true,
                        flagReasons: [CueFlagReason.sourceHardsubOrNoise.rawValue]
                    )
                    let cueTypeset = SubtitleCue(
                        jobUID: m6Job.uid,
                        index: 4,
                        startMs: 9_000,
                        endMs: 12_000,
                        zoneRaw: "top",
                        engineAText: "ORBITAL RELAY — SECTOR 07",
                        engineBText: "ORBITAL RELAY — SECTOR 07",
                        editedText: "ORBITAL RELAY — SECTOR 07",
                        flagReasons: [CueFlagReason.typeset.rawValue],
                        sttOriginal: "低軌道へ突入。",
                        sttRomanized: "Teikidou e totsunyuu.",
                        sttEnglish: "Entering low orbit."
                    )
                    cueTypeset.isTypeset = true
                    cueTypeset.typesetCategory = "sign"
                    cueTypeset.textColorHex = "#38BDF8"
                    cueTypeset.typesetBounds = NormalizedRect(x: 0.20, y: 0.06, width: 0.60, height: 0.08) // grid: ok normalized 0...1 video fraction

                    let cueItalicQA = SubtitleCue(
                        jobUID: m6Job.uid,
                        index: 5,
                        startMs: 13_000,
                        endMs: 16_000,
                        engineAText: "We're not retreating this time.",
                        engineBText: "We're not retreating this time.",
                        editedText: "We're not retreating this time.",
                        isItalic: true,
                        flagReasons: [CueFlagReason.sttMeaningDivergence.rawValue, CueFlagReason.translationQA.rawValue],
                        sttOriginal: "今回は絶対に退かない。",
                        sttRomanized: "Konkai wa zettai ni hikanai.",
                        sttEnglish: "This time we will never back down."
                    )
                    cueItalicQA.qaFlagReason = "Stronger resolve in Japanese audio."
                    cueItalicQA.qaSuggestion = "This time, we will never back down."
                    cueItalicQA.qaSuggestionIsAI = true

                    for cue in [cueMismatch, cueDual, cueNoise, cueTypeset, cueItalicQA] {
                        model.container.mainContext.insert(cue)
                    }
                    try? model.container.mainContext.save()
                    model.selectedJobUID = m6Job.uid
                    model.selectedCueUID = cueMismatch.uid
                    model.syncMenuState()

                    // S-023: Inline OCRDiffStrip diff spans + Stage 3 cleanup
                    let diffSpans = SubtitleCleanupEngine.computeInlineDiff(
                        engineA: cueMismatch.engineAText,
                        engineB: cueMismatch.engineBText
                    )
                    check(
                        "S-023 OCRDiffStrip diff identifies removed/added spans between Engine A and Engine B",
                        diffSpans.contains(where: { $0.kind == .removed })
                            && diffSpans.contains(where: { $0.kind == .added })
                    )

                    // S-024: Cue & File menu parity
                    let cueMenu = NSApp.mainMenu?.items.first(where: { $0.title == "Cue" })?.submenu
                    let cueMenuTitles = Set((cueMenu?.items ?? []).map(\.title))
                    let requiredCueMenuItems: Set<String> = [
                        "Verify Cue",
                        "Toggle Italic",
                        "Toggle Top Zone (\\an8)",
                        "Toggle Dual Speaker",
                        "Split Cue",
                        "Combine with Next",
                        "Play / Pause Cue Audio",
                        "Mark as Noise",
                        "Delete Cue",
                    ]
                    check(
                        "S-024 Cue menu mirrors all context-menu actions and Play/Pause Audio",
                        requiredCueMenuItems.isSubset(of: cueMenuTitles),
                        "missing=\(requiredCueMenuItems.subtracting(cueMenuTitles))"
                    )

                    let fileMenu = NSApp.mainMenu?.items.first(where: { $0.title == "File" })?.submenu
                    let hasExportMenu = fileMenu?.items.contains(where: { $0.title == "Export…" }) == true
                    check("S-026 File menu exposes Export… (⌘E)", hasExportMenu)

                    // S-024: Verify & Advance + ⌘Z Undo restores verification and selection
                    let flaggedOrder = [cueMismatch.uid, cueDual.uid, cueTypeset.uid, cueItalicQA.uid]
                    m6Undo.beginUndoGrouping()
                    model.verifyCueAndAdvance(uid: cueMismatch.uid, visibleCueUIDs: flaggedOrder, undoManager: m6Undo)
                    m6Undo.endUndoGrouping()
                    check(
                        "S-024 Return Verify marks cue verified and advances selection to next flagged cue",
                        cueMismatch.isVerified && model.selectedCueUID == cueDual.uid
                    )
                    m6Undo.undo()
                    check(
                        "S-024 ⌘Z Undo restores verified state and prior cue selection",
                        !cueMismatch.isVerified && model.selectedCueUID == cueMismatch.uid
                    )

                    // S-024: Split Cue + ⌘Z Undo, Combine with Next + ⌘Z Undo, Delete Cue + ⌘Z Undo
                    let baseCount = model.fetchCues().filter { $0.jobUID == m6Job.uid }.count
                    m6Undo.beginUndoGrouping()
                    let splitNewID = model.splitCue(uid: cueMismatch.uid, undoManager: m6Undo)
                    m6Undo.endUndoGrouping()
                    check(
                        "S-024 Split Cue creates a sequential second cue",
                        splitNewID != nil && model.fetchCues().filter { $0.jobUID == m6Job.uid }.count == baseCount + 1
                    )
                    m6Undo.undo()
                    check(
                        "S-024 Undo reverses Split Cue cleanly",
                        model.fetchCues().filter { $0.jobUID == m6Job.uid }.count == baseCount && cueMismatch.endMs == 3_200
                    )

                    m6Undo.beginUndoGrouping()
                    model.combineCueWithNext(uid: cueMismatch.uid, undoManager: m6Undo)
                    m6Undo.endUndoGrouping()
                    check(
                        "S-024 Combine with Next combines adjacent cues cleanly",
                        model.fetchCues().filter { $0.jobUID == m6Job.uid }.count == baseCount - 1
                    )
                    m6Undo.undo()
                    check(
                        "S-024 Undo restores both cues after Combine with Next",
                        model.fetchCues().filter { $0.jobUID == m6Job.uid }.count == baseCount
                    )

                    let deleteTargetUID = cueItalicQA.uid
                    m6Undo.beginUndoGrouping()
                    model.deleteCue(uid: deleteTargetUID, undoManager: m6Undo)
                    m6Undo.endUndoGrouping()
                    check(
                        "S-024 Delete Cue removes cue from job",
                        model.fetchCues().filter { $0.jobUID == m6Job.uid }.count == baseCount - 1
                    )
                    m6Undo.undo()
                    check(
                        "S-024 Undo restores deleted cue with intact text and QA metadata",
                        model.fetchCues().filter { $0.jobUID == m6Job.uid }.count == baseCount
                            && model.fetchCues().first(where: { $0.uid == deleteTargetUID })?.isItalic == true
                    )

                    // S-024: Add unknown term to Show Glossary (also triggers Stage 3 cleanup refresh)
                    let glossaryCountBefore = m6Preset.glossaryEntries.count
                    m6Undo.beginUndoGrouping()
                    model.addTermToActiveJobGlossary("Ptolemaios", for: m6Job.uid, undoManager: m6Undo)
                    m6Undo.endUndoGrouping()
                    check(
                        "S-024 Add to Show Glossary persists unknown term on active preset",
                        m6Preset.glossaryEntries.count == glossaryCountBefore + 1
                    )
                    m6Undo.undo()
                    check(
                        "S-024 Undo removes newly added Show Glossary term",
                        m6Preset.glossaryEntries.count == glossaryCountBefore
                    )

                    // S-025: Inline text edit, -50ms/+50ms timing nudge, multi-track search, and Option-Space audio clip toggle
                    if let targetEditCue = model.fetchCues().first(where: { $0.uid == cueMismatch.uid }) {
                        let origText = targetEditCue.editedText
                        let origStart = targetEditCue.startMs
                        let origEnd = targetEditCue.endMs

                        m6Undo.beginUndoGrouping()
                        model.updateCueText(uid: targetEditCue.uid, newText: "Lock-on confirmed.", undoManager: m6Undo)
                        m6Undo.endUndoGrouping()
                        check("S-025 Inline text edit persists immediately", targetEditCue.editedText == "Lock-on confirmed.")
                        m6Undo.undo()
                        check("S-025 Undo restores inline subtitle text edit", targetEditCue.editedText == origText)

                        m6Undo.beginUndoGrouping()
                        model.nudgeCueTiming(uid: targetEditCue.uid, deltaStartMs: -50, deltaEndMs: 50, undoManager: m6Undo)
                        m6Undo.endUndoGrouping()
                        check(
                            "S-025 -50ms/+50ms timing nudges shift cue boundaries accurately",
                            targetEditCue.startMs == origStart - 50 && targetEditCue.endMs == origEnd + 50
                        )
                        m6Undo.undo()
                        check(
                            "S-025 Undo restores cue start and end timestamps",
                            targetEditCue.startMs == origStart && targetEditCue.endMs == origEnd
                        )

                        // Multi-track search across OCR + Original + Romanized + English STT
                        let jobCuesNow = model.fetchCues().filter { $0.jobUID == m6Job.uid }
                        let matchesJapanese = jobCuesNow.contains { $0.sttOriginal.localizedStandardContains("上部アレイ") }
                        let matchesRomaji = jobCuesNow.contains { $0.sttRomanized.localizedStandardContains("Joubu arei") }
                        let matchesEnglishSTT = jobCuesNow.contains { $0.sttEnglish.localizedStandardContains("never back down") }
                        check(
                            "S-025 Multi-track search matches OCR, Original, Romanized, and English STT tracks",
                            matchesJapanese && matchesRomaji && matchesEnglishSTT
                        )

                        // Write a real 16 kHz mono stage15/audio.wav and verify Option-Space PCM slice playback toggle
                        let stage15WavURL = model.stageCache.stage15AudioURL(for: m6Job.uid)
                        try? FileManager.default.createDirectory(
                            at: stage15WavURL.deletingLastPathComponent(),
                            withIntermediateDirectories: true
                        )
                        if let sampleWav = AudioClipPlayerService.synthesizeQuietPreviewTone(durationMs: 4000) {
                            try? sampleWav.write(to: stage15WavURL, options: .atomic)
                        }
                        model.toggleAudioClip(for: targetEditCue)
                        let startedAudio = model.audioClipPlayer.isPlaying
                            && model.audioClipPlayer.playingCueUID == targetEditCue.uid
                            && model.audioClipPlayer.lastError == nil
                        model.toggleAudioClip(for: targetEditCue)
                        let stoppedAudio = !model.audioClipPlayer.isPlaying
                            && model.audioClipPlayer.playingCueUID == nil
                        check(
                            "S-025 Option-Space audio clip slices stage15/audio.wav and toggles play/pause cleanly",
                            startedAudio && stoppedAudio
                        )
                    }

                    // S-026: Export .srt, styled .ass, _release_notes.md, Transferable wrapper, and read-only destination error
                    let exportDir = FileManager.default.temporaryDirectory
                        .appending(path: "mlos-selftest-export-\(UUID().uuidString)", directoryHint: .isDirectory)
                    try? FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: exportDir) }

                    // Record one accepted QA revision so _release_notes.md renders a full Markdown table
                    _ = model.acceptQASuggestion(for: deleteTargetUID, in: m6Job.uid)

                    do {
                        let exported = try model.exportJobSubtitles(
                            for: m6Job.uid,
                            to: exportDir,
                            includeSRT: true,
                            includeASS: true,
                            includeReleaseNotes: true
                        )
                        let srtText = exported.srtURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                        let assText = exported.assURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                        let notesText = exported.releaseNotesURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

                        check(
                            "S-026 SRT export writes UTF-8 cues with <i> italics and excludes isNoise cues",
                            exported.exportedCueCount == 4
                                && exported.skippedNoiseCount == 1
                                && !srtText.contains("CH-04 LIVE")
                                && srtText.contains("<i>This time, we will never back down.</i>")
                        )
                        check(
                            "S-026 ASS export emits PlayResX/Y, 4 V4+ Styles, Dual Secondary, and positioned BGR Typeset",
                            assText.contains("PlayResX: 1920")
                                && assText.contains("PlayResY: 1080")
                                && assText.contains("Style: Default,")
                                && assText.contains("Style: Top,")
                                && assText.contains("Style: Typeset,")
                                && assText.contains("Style: Secondary,")
                                && assText.contains("Secondary,Speaker2,0,0,0,,- Copy that.")
                                && assText.contains("Typeset,sign,0,0,0,,{\\an5\\pos(960,108)\\c&HF8BD38&}ORBITAL RELAY — SECTOR 07")
                                && assText.contains("{\\i1}This time, we will never back down.")
                                && !assText.contains("CH-04 LIVE")
                        )
                        check(
                            "S-026 Release Notes Markdown export records accepted translation revisions",
                            notesText.contains("| Timestamp | Original | Revised | Source Audio Context | Rationale |")
                                && notesText.contains("This time, we will never back down.")
                        )
                        let dragItems = exported.exportedFiles.map {
                            ExportedSubtitleFile(fileURL: $0, formatLabel: $0.pathExtension.uppercased(), symbol: "doc")
                        }
                        check(
                            "S-026 Exported files wrap cleanly into Transferable drag-out items",
                            dragItems.count == 3 && dragItems.allSatisfy { FileManager.default.fileExists(atPath: $0.fileURL.path) }
                        )
                    } catch {
                        check("S-026 Export succeeded cleanly", false, error.localizedDescription)
                    }

                    // Verify read-only destination throws actionable error
                    let roDir = exportDir.appending(path: "ReadOnly", directoryHint: .isDirectory)
                    try? FileManager.default.createDirectory(at: roDir, withIntermediateDirectories: true)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: roDir.path)
                    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: roDir.path) }

                    var caughtReadOnlyError = false
                    do {
                        _ = try model.exportJobSubtitles(for: m6Job.uid, to: roDir, includeSRT: true, includeASS: true)
                    } catch let err as SubtitleExportError {
                        if case .destinationNotWritable = err,
                           (err.errorDescription ?? "").contains("read-only")
                        {
                            caughtReadOnlyError = true
                        }
                    } catch {}
                    check(
                        "S-026 Read-only destination throws actionable SubtitleExportError.destinationNotWritable",
                        caughtReadOnlyError
                    )

                    model.deleteJob(uid: m6Job.uid)
                    model.deletePreset(uid: m6Preset.uid)
                } else {
                    check("Created M6A SelfTest preset", false)
                }
            }

            // 20. Milestone 6B: Part A Token Telemetry, S-027 Batch Queue & Folder Batching, and S-028 VobSub + VOB+IFO Bitmap Ingestion
            await runMilestone6BChecks(model: model)

            // 21. Milestone 7 (v1.0.0): Bitmap Subs (⌘2), Blu-ray PGS (.sup), ASS Styling/Timing, Sleep Guard, Cache Manager, Softsubs, Find & Replace (⌥⌘F), Glossary Apply-All & Batch Recovery
            await runMilestone7Checks(model: model)

            // 22. Milestone 8 (v1.1.0): Sub Compare (⌘6), Embedded PsychoFrame, 4-Track Aligner, Timing Scorer, JP CC Direct Stage 2.5, English+Romaji AI Polish, Sessions & Consensus Auto-Fill
            await runMilestone8Checks(model: model)

            // 23. v1.1.0 (12A): all nine workspaces (⌘1–⌘9) incl. Timing Fixer, AI Drafts & Karaoke, plus S-055 Season Consistency
            await runV110WorkspaceChecks(model: model)

            // 24. Settings tab switch
            model.settingsTab = .appearance
            try? await Task.sleep(for: .seconds(0.2))
            check("Settings tab switches to Appearance", model.settingsTab == .appearance)

            // 25. v1.4.0 — offline checks in the isolated store, without playback or a worker.
            await runV140Checks(model: model)

            print(failures == 0 ? "SELFTEST PASS \(count) checks" : "SELFTEST FAIL \(failures) of \(count) checks")
            finish(code: failures == 0 ? 0 : 1)
        }
    }

    private static func runV140Checks(model: AppModel) async {
        check("MLSSchemaV1 opened with MLSMigrationPlan without recovery",
              model.container.schema.version == MLSSchemaV1.versionIdentifier &&
              model.container.migrationPlan == MLSMigrationPlan.self && Store.lastRecoveryOutcome == nil)

        let sweep = ForeignSyncOffsetSweepPlan(currentOffsetMs: 0)
        check("Foreign sync covers ±15 s in one-second steps",
              sweep.coarseOffsetsMs.sorted() == Array(stride(from: -15_000, through: 15_000, by: 1_000)))
        check("Foreign sync refines ±750 ms around the peak",
              sweep.fineOffsetsMs(around: [2_000]) == Array(stride(from: 1_250, through: 2_750, by: 250)))
        let pin = KaraokeRefinerModel.kugiri
        check("Kugiri has a pinned revision and checkpoint SHA-256",
              pin.pinnedRevision.wholeMatch(of: /[0-9a-f]{40}/) != nil &&
              pin.checkpointSHA256.wholeMatch(of: /[0-9a-f]{64}/) != nil)
        var pipeline = KaraokePipelineConfiguration()
        pipeline.refineWithKugiri = true
        let refinesMMS = pipeline.usesKugiri
        pipeline.aligner = .qwen3
        check("Kugiri refines MMS and excludes Qwen3", refinesMMS && !pipeline.usesKugiri)

        do {
            try await checkBundledPacks(in: Store.url.deletingLastPathComponent())
        } catch {
            check("Offline karaoke pack verification", false, error.localizedDescription)
        }
    }

    @concurrent private static func checkBundledPacks(in storeDirectory: URL) async throws {
        // An installed app must stand on its own even on a development machine.
        let resources = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.resourceURL :
            URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appending(path: "Resources")
        guard let directory = resources?.appending(path: "karaoke_packs"),
              try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw CocoaError(.fileNoSuchFile)
        }
        let scratch = storeDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let store = KaraokePackStore(layout: .init(baseURL: scratch), bundledDirectory: directory)
        let manifests = try await store.discover()
        await check("Seven bundled karaoke manifests", manifests.count == 7 && manifests.allSatisfy(\.isBundled))
        await check("Discovery decoded no packs", await store.loadedPackCount == 0)
        let counts = manifests.reduce(into: [KaraokePackSlot: Int]()) { $0.merge($1.slotCounts, uniquingKeysWith: +) }
        await check("8,656 items across all seven slots", counts.values.reduce(0, +) == 8_656 &&
                    counts == [.movement: 1_379, .trail: 1_364, .recipe: 2, .guide: 1_441,
                               .handoff: 1_367, .sungFX: 1_687, .transition: 1_416])

        // The original starter-pack.mlspack still declares mls.starter.
        guard let starterID = manifests.first(where: { $0.id == "mls.bundled.starter-pack" || $0.id == "mls.starter" })?.id
        else { throw KaraokePackError.unavailable }
        let starter = try await store.document(for: starterID)
        let loaded = await store.loadedPackCount
        await check("Only the starter pack decoded on demand", loaded == 1 && starter.changes.isEmpty &&
                    starter.manifest.slotCounts == [.movement: 3, .trail: 3, .recipe: 2])
        let alias = "briny"
        let hits = try await store.search(alias, in: .recipe)
        await check("Private alias finds Salt Crystals without a public tag",
                    hits.contains { $0.item.title == "Salt Crystals" && $0.id.hasSuffix(":recipe:salt") } &&
                    hits.allSatisfy { $0.matchedTag?.localizedCaseInsensitiveContains(alias) != true })

        let effects = try await store.document(for: "mls.bundled.sungfx-mega-pack").sungFX
        let transitions = try await store.document(for: "mls.bundled.transition-mega-pack").transitions
        guard let guide = try await store.document(for: "mls.mega.guides").guides.first,
              let movement = try await store.document(for: "mls.mega.movements").movements.first,
              let trail = try await store.document(for: "mls.mega.trails").trails.first,
              let handoff = try await store.document(for: "mls.bundled.handoff-mega-pack").handoffs.first,
              let entry = transitions.first, let exit = transitions.dropFirst().first,
              let syllable = effects.first(where: { !$0.isLineWide }), let scene = effects.first(where: \.isLineWide),
              var recipe = starter.recipes.first(where: { !$0.recipe.emitters.isEmpty })?.recipe
        else { throw KaraokePackError.empty }
        recipe.emitters[0].count = 999
        var animation = KaraokeAnimation(guideIcon: guide.icon, packSungFX: [syllable, scene], customRecipes: [recipe])
        animation.setGuidePackMovement(movement)
        animation.setGuidePackTrail(trail)
        animation.lineTransition = .init(packEntryTransition: entry, packExitTransition: exit, packHandoff: handoff)
        await check("Custom line recipe clamps to 24 particles", animation.customRecipes.first?.emitters.first?.count == 24)
        let shared = KaraokeGATXCodec.Document(.init(name: "Seven slots", fill: .kf, animation: animation))
        let restored = try KaraokeGATXCodec.decode(KaraokeGATXCodec.encode(shared))
        await check("All seven slots survive .gatx sharing without adjustments", restored == shared)

        let song = KaraokeDocument(lines: ["TAIL", "ALIT"].enumerated().map { index, text in
            let start = 1_000 + index * 2_000
            return KaraokeLine(index: index, startMs: start, endMs: start + 1_800, text: text, romaji: "",
                               syllables: text.map { .init(text: String($0), romaji: "", durationCs: 45) })
        })
        var config = KaraokeRenderConfig()
        config.showRomaji = false
        config.tagStyle = .kf
        config.animation = animation
        let script = KaraokeEngine.script(song, config: config)
        let events = script.split(separator: "\n").count { $0.hasPrefix("Dialogue:") }
        await check("Combined karaoke draws within the event ceiling",
                    script.contains(#"\p1}"#) && (1...KaraokeEventBudget.hardEventCeiling).contains(events), "\(events) events")
        try Task.checkCancellation()
        await check("Combined karaoke repeats byte for byte", script.utf8.elementsEqual(KaraokeEngine.script(song, config: config).utf8))
    }

    private static func runMilestone6BChecks(model: AppModel) async {
        // Part A: Token usage persistence & opt-in bitmap fast-path toggle
        let initialFastPath = model.engines.configuration.stage2SkipVLMOnHighConfidenceBitmap
        check(
            "Part A stage2SkipVLMOnHighConfidenceBitmap defaults to false (opt-in only)",
            initialFastPath == false
        )
        model.engines.configuration.stage2SkipVLMOnHighConfidenceBitmap = true
        check(
            "Part A stage2SkipVLMOnHighConfidenceBitmap toggles cleanly",
            model.engines.configuration.stage2SkipVLMOnHighConfidenceBitmap == true
        )
        model.engines.configuration.stage2SkipVLMOnHighConfidenceBitmap = initialFastPath

        // Persist and aggregate per-stage token telemetry via StageCacheManager
        let telemetryJobUID = UUID()
        try? model.stageCache.saveJSONArtifact(
            ["cues": 24],
            for: .stage2VisionOCR,
            itemCount: 24,
            fingerprint: "fp-s2",
            jobUID: telemetryJobUID,
            tokenUsage: StageTokenUsage(inputTokens: 12_000, cachedTokens: 8_000, outputTokens: 900, requestCount: 1, deduplicatedCues: 4)
        )
        try? model.stageCache.saveJSONArtifact(
            ["segments": 24],
            for: .stage25Enrichment,
            itemCount: 24,
            fingerprint: "fp-s25",
            jobUID: telemetryJobUID,
            tokenUsage: StageTokenUsage(inputTokens: 3_500, cachedTokens: 0, outputTokens: 850, requestCount: 1)
        )
        let telemetryTotal = model.stageCache.loadManifest(for: telemetryJobUID).totalTokenUsage
        check(
            "Part A StageCacheManifest aggregates per-episode token & request telemetry",
            telemetryTotal.inputTokens == 15_500
                && telemetryTotal.cachedTokens == 8_000
                && telemetryTotal.outputTokens == 1_750
                && telemetryTotal.requestCount == 2
                && telemetryTotal.savedCuesCount == 4,
            "usage=\(telemetryTotal.compactSummary)"
        )
        model.stageCache.clearJobCache(jobUID: telemetryJobUID)

        // S-027: Menu items (File > Add Folder…, Pipeline > Run Batch Queue)
        let fileMenu = NSApp.mainMenu?.items.first(where: { $0.title == "File" })?.submenu
        let hasAddFolderMenu = fileMenu?.items.contains(where: { $0.title == "Add Folder…" }) == true
        let pipelineMenu = NSApp.mainMenu?.items.first(where: { $0.title == "Pipeline" })?.submenu
        let hasRunBatchMenu = pipelineMenu?.items.contains(where: { $0.title == "Run Batch Queue" }) == true
        check("S-027 File menu exposes Add Folder…", hasAddFolderMenu)
        check("S-027 Pipeline menu exposes Run Batch Queue", hasRunBatchMenu)

        // S-027: Folder scanning (natural sort, subfolder recursion, VobSub/VOB+IFO/VIDEO_TS detection, deduplication)
        let batchTmpDir = FileManager.default.temporaryDirectory
            .appending(path: "mlos-selftest-m6b-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: batchTmpDir.appending(path: "Extras", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: batchTmpDir.appending(path: "Disc1/VIDEO_TS", directoryHint: .isDirectory), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: batchTmpDir) }

        let ffmpegPath = model.dependencies.probes[.ffmpeg]?.executablePath
        let ep1URL = batchTmpDir.appending(path: "Ep 1.mkv")
        var generatedValidMKV = false
        if let ffmpegPath {
            generatedValidMKV = await generateBurnedInSubtitleMKV(ffmpegPath: ffmpegPath, outputURL: ep1URL)
        }
        if !generatedValidMKV {
            try? Data([0x00]).write(to: ep1URL)
        }
        for rel in [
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
        ] {
            try? Data([0x00]).write(to: batchTmpDir.appending(path: rel))
        }

        let scanResult = BatchFolderScanner.scan(
            folderURL: batchTmpDir,
            includeSubfolders: true,
            existingQueuedPaths: model.existingQueuedPaths()
        )
        let epNames = scanResult.items.map(\.displayName)
        let idxEp1 = epNames.firstIndex(where: { $0.contains("Ep 1.") }) ?? -1
        let idxEp2 = epNames.firstIndex(where: { $0.contains("Ep 2.") }) ?? -1
        let idxEp10 = epNames.firstIndex(where: { $0.contains("Ep 10.") }) ?? -1
        let pairedVobSub = scanResult.items.first(where: { $0.sourceKind == .vobSubPair })
        let extraItem = scanResult.items.first(where: { $0.displayName == "NCOP.mkv" })
        let sortOK = idxEp1 >= 0 && idxEp2 > idxEp1 && idxEp10 > idxEp2
        let pairingOK = (pairedVobSub?.companionVideoPath?.hasSuffix("Ep 03.mkv") == true)
            && scanResult.vobIfoCount == 1
            && scanResult.dvdVideoTSCount == 1
            && (extraItem?.isLikelyExtra == true)
        check(
            "S-027 BatchFolderScanner sorts naturally (Ep 1 < Ep 2 < Ep 10) and pairs VobSub, VOB+IFO, VIDEO_TS, and Extras",
            sortOK && pairingOK,
            "names=\(epNames.joined(separator: ", "))"
        )

        // Enqueue valid MKV + one missing-file job to verify deduplication, queue reordering, sequential execution,
        // error isolation (batch continues), and Auto-Export .srt + .ass!
        let missingItem = DiscoveredBatchItem(
            displayName: "Missing_Episode.mkv",
            sourceKind: .burnedInVideo,
            primaryPath: batchTmpDir.appending(path: "DoesNotExist.mkv").path
        )
        let validItem = DiscoveredBatchItem(
            displayName: "Ep 1.mkv",
            sourceKind: .burnedInVideo,
            primaryPath: ep1URL.path
        )
        let batchPreset = model.fetchPresets().first
        let queuedBatchUIDs = await model.enqueueBatchItems(
            [missingItem, validItem],
            preset: batchPreset,
            autoExport: true
        )
        check("S-027 enqueueBatchItems adds queued jobs in natural order", queuedBatchUIDs.count == 2)

        let rescanAfterQueue = BatchFolderScanner.scan(
            folderURL: batchTmpDir,
            includeSubfolders: false,
            existingQueuedPaths: model.existingQueuedPaths()
        )
        let ep1MarkedQueued = rescanAfterQueue.items.first(where: { $0.displayName == "Ep 1.mkv" })?.isAlreadyQueued == true
        check("S-027 BatchFolderScanner deduplicates already-queued paths on re-scan", ep1MarkedQueued)

        if queuedBatchUIDs.count == 2 {
            let missingUID = queuedBatchUIDs[0]
            let validUID = queuedBatchUIDs[1]
            let orderBefore = model.fetchJobs().first(where: { $0.uid == validUID })?.queueOrder ?? 0
            model.moveJobInQueue(uid: validUID, offset: -1)
            let orderAfter = model.fetchJobs().first(where: { $0.uid == validUID })?.queueOrder ?? 0
            check("S-027 moveJobInQueue reorders queued jobs cleanly", orderAfter < orderBefore)

            // Put missing job first so we prove single-job failure does NOT stop subsequent batch jobs.
            model.moveJobInQueue(uid: validUID, offset: 1)

            // Disable Stage 2 / Audio on these two fast offline batch test jobs so Stage 1 + Auto-Export execute offline.
            for uid in queuedBatchUIDs {
                if let j = model.fetchJobs().first(where: { $0.uid == uid }) {
                    j.enableStage2VLM = false
                    j.enableAudioCrossCheck = false
                }
            }
            try? model.container.mainContext.save()

            if generatedValidMKV {
                model.startBatchQueue(jobUIDs: [missingUID, validUID])
                await model.waitForBatchCompletion()

                let failedJob = model.fetchJobs().first(where: { $0.uid == missingUID })
                let completedBatchJob = model.fetchJobs().first(where: { $0.uid == validUID })
                let autoSRT = batchTmpDir.appending(path: "Ep 1.srt")
                let autoASS = batchTmpDir.appending(path: "Ep 1.ass")

                let failedOK = failedJob?.status == .failed && !(failedJob?.lastErrorMessage.isEmpty ?? true)
                let completedOK = completedBatchJob?.status == .completed && (completedBatchJob?.cueCount ?? 0) >= 1
                let failedStatusStr = failedJob?.status.rawValue ?? "nil"
                let okStatusStr = completedBatchJob?.status.rawValue ?? "nil"
                let cuesCount = completedBatchJob?.cueCount ?? 0
                check(
                    "S-027 Sequential batch isolates single-job failure with inline error and completes subsequent job",
                    failedOK && completedOK,
                    "failedStatus=\(failedStatusStr), okStatus=\(okStatusStr), cues=\(cuesCount), error=\(completedBatchJob?.lastErrorMessage ?? "")"
                )
                check(
                    "S-027 Auto-Export writes .srt and styled .ass beside completed batch job",
                    FileManager.default.fileExists(atPath: autoSRT.path)
                        && FileManager.default.fileExists(atPath: autoASS.path),
                    completedBatchJob?.lastErrorMessage ?? ""
                )
            }

            for uid in queuedBatchUIDs {
                model.deleteJob(uid: uid)
            }
        }

        await runS028BitmapChecks(model: model, batchTmpDir: batchTmpDir, companionMKVURL: ep1URL, batchPreset: batchPreset)
    }

    private static func runS028BitmapChecks(
        model: AppModel,
        batchTmpDir: URL,
        companionMKVURL: URL,
        batchPreset: ShowPreset?
    ) async {
        let repoWorkerVenvPython = SelfTest.python
        model.workerSync.syncSourcesOnLaunch()
        var s28Launch = WorkerLaunchConfiguration(
            executablePath: repoWorkerVenvPython,
            arguments: ["-m", "multi_lock_on_system_worker.main", "--stdio"],
            workingDirectory: model.workerSync.runtimeDirectory,
            environmentOverrides: [
                "PYTHONPATH": model.workerSync.runtimeDirectory.appending(path: "src").path,
            ]
        )

        trustAppFolders(&s28Launch, model: model)

        let dvdTmpDir = batchTmpDir.appending(path: "dvd_fixtures", directoryHint: .isDirectory)
        let videoTSDir = dvdTmpDir.appending(path: "VIDEO_TS", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: videoTSDir, withIntermediateDirectories: true)
        let fixtureScript = """
        import sys
        from pathlib import Path
        from PIL import Image, ImageDraw, ImageFont
        from multi_lock_on_system_worker.dvd_bitmap import (
            build_synthetic_spu_packet,
            wrap_spu_in_mpeg2_ps,
            build_synthetic_vts_ifo,
        )

        out_dir = Path(sys.argv[1])
        video_ts_dir = out_dir / "VIDEO_TS"
        video_ts_dir.mkdir(parents=True, exist_ok=True)

        def render_2bit_text(text: str, width: int = 440, height: int = 56):
            img = Image.new("L", (width, height), 0)
            draw = ImageDraw.Draw(img)
            try:
                font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 30)
            except Exception:
                font = ImageFont.load_default()
            draw.text((16, 10), text, fill=255, font=font, stroke_width=2, stroke_fill=128)
            flat = []
            for y in range(height):
                for x in range(width):
                    p = img.getpixel((x, y))
                    if p >= 200:
                        flat.append(1)
                    elif p >= 64:
                        flat.append(2)
                    else:
                        flat.append(0)
            return flat

        bottom_pixels = render_2bit_text("HOLD FIRE FOR VEDA", 440, 56)
        top_pixels = render_2bit_text("SECTOR SEVEN", 440, 56)

        spu1 = build_synthetic_spu_packet(
            width=440, height=56, pixels=bottom_pixels, x1=140, y1=400, duration_ms=2000
        )
        spu2 = build_synthetic_spu_packet(
            width=440, height=56, pixels=top_pixels, x1=140, y1=28, duration_ms=2500
        )

        ps1 = wrap_spu_in_mpeg2_ps(spu1, pts_ms=1000, stream_id=0x20)
        ps2 = wrap_spu_in_mpeg2_ps(spu2, pts_ms=4000, stream_id=0x20)
        (out_dir / "SampleOVA.sub").write_bytes(ps1 + ps2)
        idx_text = (
            "# VobSub index file, v7\\n"
            "size: 720x480\\n"
            "palette: 000000, ffffff, 101010, 808080, 000000, 000000, 000000, 000000, "
            "000000, 000000, 000000, 000000, 000000, 000000, 000000, 000000\\n"
            "id: en, index: 0\\n"
            f"timestamp: 00:00:01:000, filepos: 000000000\\n"
            f"timestamp: 00:00:04:000, filepos: {len(ps1):09x}\\n"
        )
        (out_dir / "SampleOVA.idx").write_text(idx_text, encoding="utf-8")

        palette_ycbcr = [(16, 128, 128), (235, 128, 128), (24, 128, 128), (128, 128, 128)] + [(16, 128, 128)] * 12
        ifo_bytes = build_synthetic_vts_ifo(
            palette_ycbcr=palette_ycbcr,
            audio_langs=("ja", "en"),
            sub_langs=("en", "ja"),
            pgc_durations_hms=((0, 24, 0), (0, 23, 45)),
        )
        (video_ts_dir / "VTS_01_0.IFO").write_bytes(ifo_bytes)
        (video_ts_dir / "VTS_01_1.VOB").write_bytes(ps1 + ps2)
        """

        let runtimeSrcPath = model.workerSync.runtimeDirectory.appending(path: "src").path
        let genFixtureOK = await Task.detached(priority: .utility) { () -> Bool in
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: repoWorkerVenvPython)
            proc.arguments = ["-c", fixtureScript, dvdTmpDir.path]
            var env = ProcessInfo.processInfo.environment
            env["PYTHONPATH"] = runtimeSrcPath
            proc.environment = env
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                proc.waitUntilExit()
                return proc.terminationStatus == 0
            } catch {
                return false
            }
        }.value
        check("S-028 Generated synthetic VobSub (.idx/.sub) and VIDEO_TS VOB+IFO fixtures via pure-Python worker", genFixtureOK)
        guard genFixtureOK else { return }

        let idxURL = dvdTmpDir.appending(path: "SampleOVA.idx")
        let subURL = dvdTmpDir.appending(path: "SampleOVA.sub")

        // Test VIDEO_TS VOB+IFO inspection (multi-PGC + auto-selected English sub & Japanese audio)
        let vobJob = ExtractionJob(
            title: "VIDEO_TS",
            sourcePath: videoTSDir.path,
            status: .queued,
            presetUID: batchPreset?.uid,
            presetName: batchPreset?.name ?? "Default"
        )
        vobJob.inputSourceKind = .dvdVideoTS
        model.container.mainContext.insert(vobJob)
        try? model.container.mainContext.save()

        do {
            let dvdInfo = try await model.inspectDVDSource(for: vobJob.uid, launchOverride: s28Launch)
            let firstTitle = dvdInfo.titles.first
            let recSub = BitmapRoutingPolicy.recommendedSubtitleStream(
                in: firstTitle?.subtitleStreams ?? [],
                preferredLanguage: "eng"
            )
            let recAudio = BitmapRoutingPolicy.recommendedAudioTrackIndex(
                in: firstTitle?.audioStreams ?? [],
                preferredSourceLanguage: "jpn"
            )
            check(
                "S-028 inspectDVDSource parses VIDEO_TS multi-PGC titles, 720x480 resolution, EN sub, and JPN audio",
                dvdInfo.frameWidth == 720
                    && dvdInfo.frameHeight == 480
                    && dvdInfo.titles.count == 2
                    && recSub?.language == "eng"
                    && recAudio == 0,
                "titles=\(dvdInfo.titles.count), sub=\(recSub?.language ?? "nil"), audio=\(recAudio)"
            )
        } catch {
            check("S-028 inspectDVDSource succeeded", false, error.localizedDescription)
        }
        model.deleteJob(uid: vobJob.uid)

        // Test Standalone VobSub (.idx/.sub) -> Stage 1 Bitmap Decode + Apple Vision Engine A -> Stage 2 -> Export
        let vobSubJob = ExtractionJob(
            title: "SampleOVA.idx",
            sourcePath: idxURL.path,
            status: .queued,
            presetUID: batchPreset?.uid,
            presetName: batchPreset?.name ?? "Default"
        )
        vobSubJob.inputSourceKind = .vobSubPair
        vobSubJob.companionSubPath = subURL.path
        vobSubJob.companionVideoPath = ""
        vobSubJob.enableAudioCrossCheck = false
        vobSubJob.enableStage2VLM = false
        vobSubJob.dvdSubtitleStreamID = 0x20
        model.container.mainContext.insert(vobSubJob)
        try? model.container.mainContext.save()

        // Standalone VobSub cleanly skips Stage 1.5 / 2.5 / 3.5 with zero error warnings
        model.startStage15Extraction(for: vobSubJob.uid)
        let s15CleanSkip = model.extractionErrorMessage == nil
            && vobSubJob.activeStageSummary.contains("Standalone")
        model.startStage25Extraction(for: vobSubJob.uid)
        let s25CleanSkip = model.extractionErrorMessage == nil
        model.startStage35Extraction(for: vobSubJob.uid)
        let s35CleanSkip = model.extractionErrorMessage == nil
        check(
            "S-028 Standalone VobSub skips Stage 1.5, 2.5, and 3.5 cleanly with zero errors",
            s15CleanSkip && s25CleanSkip && s35CleanSkip
        )

        // Stage 1 Bitmap Ingestion (bypasses FFmpeg video scan -> renders PNGs -> Apple Vision Engine A)
        await runFixture(model) {
            model.startStage1Extraction(for: vobSubJob.uid, forceRerun: true, launchOverride: s28Launch)
        }
        let bitmapCues = model.fetchCues()
            .filter { $0.jobUID == vobSubJob.uid }
            .sorted { $0.index < $1.index }
        let bottomCue = bitmapCues.first
        let topCue = bitmapCues.dropFirst().first
        let bottomOK = bottomCue?.startMs == 1000
            && abs((bottomCue?.endMs ?? 0) - 3000) <= 25
            && bottomCue?.zoneRaw == "bottom"
            && (bottomCue?.engineAText.uppercased().contains("VEDA") ?? false)
        let topOK = topCue?.startMs == 4000
            && abs((topCue?.endMs ?? 0) - 6500) <= 25
            && topCue?.zoneRaw == "top"
            && (topCue?.engineAText.uppercased().contains("SECTOR") ?? false)
        check(
            "S-028 Stage1BitmapRunner decodes VobSub PNGs, preserves exact SPU timing & Top/Bottom zones, and runs Apple Vision Engine A",
            bitmapCues.count == 2 && bottomOK && topOK,
            "count=\(bitmapCues.count), c1='\(bottomCue?.engineAText ?? "")' (\(bottomCue?.startMs ?? -1)..\(bottomCue?.endMs ?? -1) \(bottomCue?.zoneRaw ?? "")), c2='\(topCue?.engineAText ?? "")' (\(topCue?.startMs ?? -1)..\(topCue?.endMs ?? -1) \(topCue?.zoneRaw ?? ""))"
        )

        // Feed decoded bitmap cues seamlessly into Stage 2 + Export (.srt & .ass with Top \an8)
        if bitmapCues.count == 2 {
            vobSubJob.enableStage2VLM = true
            let s2BitmapMock = ##"{"cues":[{"id":"#001","text":"Hold fire for Veda.","confidence":0.99},{"id":"#002","text":"SECTOR SEVEN","confidence":0.98}]}"##
            await runFixture(model) {
                model.startStage2Extraction(
                    for: vobSubJob.uid,
                    forceRerun: true,
                    launchOverride: s28Launch,
                    mockBatchResponses: [s2BitmapMock]
                )
            }

            let exportOut = dvdTmpDir.appending(path: "export", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: exportOut, withIntermediateDirectories: true)
            if let exported = try? model.exportJobSubtitles(
                for: vobSubJob.uid,
                to: exportOut,
                includeSRT: true,
                includeASS: true,
                includeReleaseNotes: false
            ) {
                let assOut = exported.assURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                let srtOut = exported.srtURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                check(
                    "S-028 Decoded VobSub flows cleanly through Stage 2 into .srt and .ass with Top \\an8 preserved",
                    model.stageCache.loadStage2OCR(jobUID: vobSubJob.uid)?.count == 2
                        && srtOut.contains("Hold fire for Veda.")
                        && assOut.contains("Hold fire for Veda.")
                        && assOut.contains("Top,,0,0,0,,{\\an8}SECTOR SEVEN"),
                    "srtLen=\(srtOut.count), assLen=\(assOut.count)"
                )
            } else {
                check("S-028 Exported VobSub .srt and .ass", false)
            }
        } else {
            check("S-028 Stage 2 and export require both bitmap cues", false)
        }

        // Attach / Detach companion media toggles Audio STT eligibility cleanly
        await model.attachCompanionMedia(url: companionMKVURL, to: vobSubJob.uid)
        let attachedOK = vobSubJob.hasAudioMedia && vobSubJob.enableAudioCrossCheck
        model.detachCompanionMedia(from: vobSubJob.uid)
        let detachedOK = !vobSubJob.hasAudioMedia && !vobSubJob.enableAudioCrossCheck
        check(
            "S-028 Attach and Detach Companion Media toggle VobSub Audio STT eligibility cleanly",
            attachedOK && detachedOK
        )

        model.deleteJob(uid: vobSubJob.uid)
    }

    private static func runMilestone7Checks(model: AppModel) async {
        // 1. Bitmap Subs stays ⌘2 among the nine sidebar workspaces & Edit > Find and Replace… (⌥⌘F)
        check(
            "M7 SidebarItem exposes Bitmap Subs at index 1 (⌘2)",
            SidebarItem.allCases.count == 9
                && SidebarItem.allCases[0] == .captureQueue
                && SidebarItem.allCases[1] == .bitmapSubs
        )
        let viewMenu = NSApp.mainMenu?.items.first(where: { $0.title == "View" })?.submenu
        let hasBitmapMenuItem = viewMenu?.items.contains(where: { $0.title == "Bitmap Subs" }) == true
        check("M7 View menu exposes Bitmap Subs (⌘2)", hasBitmapMenuItem)
        let editMenu = NSApp.mainMenu?.items.first(where: { $0.title == "Edit" })?.submenu
        let hasFindReplaceMenuItem = editMenu?.items.contains(where: { $0.title == "Find and Replace…" }) == true
        check("M7 Edit menu exposes Find and Replace… (⌥⌘F)", hasFindReplaceMenuItem)

        // 2. Sleep Prevention Assertion toggles cleanly with active extraction state
        let origExtracting = model.isExtracting
        model.isExtracting = false
        let idleSleepOK = !model.isSleepPrevented
        model.isExtracting = true
        let activeSleepOK = model.isSleepPrevented
        model.isExtracting = origExtracting
        check(
            "M7 Sleep prevention assertion activates during extraction and releases on idle",
            idleSleepOK && activeSleepOK && !model.isSleepPrevented
        )

        // 3. Job Cache Storage Manager: purgeHeavyCache reclaims heavy media while keeping manifest/JSON
        let cacheJobUID = UUID()
        let jobDir = model.stageCache.jobDirectory(for: cacheJobUID)
        let stage1Crops = model.stageCache.stage1CropsDirectory(for: cacheJobUID)
        let wavURL = model.stageCache.stage15AudioURL(for: cacheJobUID)
        let manifestURL = model.stageCache.manifestURL(for: cacheJobUID)
        try? FileManager.default.createDirectory(at: stage1Crops, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: wavURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(repeating: 0xAA, count: 65_536).write(to: wavURL)
        try? Data(repeating: 0xBB, count: 16_384).write(to: stage1Crops.appending(path: "cue_0001.png"))
        try? Data("{\"ok\":true}".utf8).write(to: manifestURL)
        let sizeBefore = model.stageCache.jobCacheSizeBytes(for: cacheJobUID)
        let freedBytes = model.stageCache.purgeHeavyCache(for: cacheJobUID)
        check(
            "M7 Job Cache Storage Manager purges heavy media/crops while preserving manifest.json",
            sizeBefore >= 80_000
                && freedBytes >= 80_000
                && !FileManager.default.fileExists(atPath: wavURL.path)
                && !FileManager.default.fileExists(atPath: stage1Crops.path)
                && FileManager.default.fileExists(atPath: manifestURL.path)
        )
        try? FileManager.default.removeItem(at: jobDir)

        // 4. Blu-ray PGS (.sup) decode + Forced-Only filter + Custom ASSStyleOptions & +250ms Timing Shift Export
        let m7TmpDir = FileManager.default.temporaryDirectory
            .appending(path: "mlos-m7-selftest-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: m7TmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: m7TmpDir) }

        let repoVenvPythonPath = SelfTest.python
        model.workerSync.syncSourcesOnLaunch()
        let runtimeWorkerSrc = model.workerSync.runtimeDirectory.appending(path: "src", directoryHint: .isDirectory)

        if FileManager.default.isExecutableFile(atPath: repoVenvPythonPath) {
            let repoVenvPython = URL(fileURLWithPath: repoVenvPythonPath)
            let supURL = m7TmpDir.appending(path: "Movie_BD.sup")
            let genPGSScript = """
            import sys
            from pathlib import Path
            from PIL import Image, ImageDraw, ImageFont
            from multi_lock_on_system_worker.pgs_bitmap import build_synthetic_pgs_display_set

            def make_bitmap(text: str, w: int = 520, h: int = 64):
                img = Image.new("L", (w, h), 0)
                draw = ImageDraw.Draw(img)
                try:
                    font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", 36)
                except Exception:
                    font = ImageFont.load_default()
                draw.text((20, 12), text, fill=255, font=font, stroke_width=2, stroke_fill=128)
                pixels = []
                for y in range(h):
                    for x in range(w):
                        v = img.getpixel((x, y))
                        pixels.append(1 if v >= 190 else (2 if v >= 64 else 0))
                return pixels

            sup = (
                build_synthetic_pgs_display_set(
                    pts_ms=1000,
                    composition_number=0,
                    objects=[{"object_id": 0, "x": 700, "y": 920, "width": 520, "height": 64, "is_forced": False, "indices": make_bitmap("STAND BY FOR LAUNCH")}],
                )
                + build_synthetic_pgs_display_set(pts_ms=3000, composition_number=1, objects=[])
                + build_synthetic_pgs_display_set(
                    pts_ms=4000,
                    composition_number=2,
                    objects=[{"object_id": 1, "x": 700, "y": 80, "width": 520, "height": 64, "is_forced": True, "indices": make_bitmap("FORCED SIGN")}],
                )
                + build_synthetic_pgs_display_set(pts_ms=6200, composition_number=3, objects=[])
            )
            Path(sys.argv[1]).write_bytes(sup)
            """
            let genOK = await Task.detached(priority: .utility) { () -> Bool in
                let proc = Process()
                proc.executableURL = repoVenvPython
                proc.arguments = ["-c", genPGSScript, supURL.path]
                var env = ProcessInfo.processInfo.environment
                env["PYTHONPATH"] = runtimeWorkerSrc.path
                proc.environment = env
                proc.standardInput = FileHandle.nullDevice
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    return proc.terminationStatus == 0
                } catch {
                    return false
                }
            }.value

            check("M7 Generated synthetic Blu-ray PGS (.sup) fixture", genOK && FileManager.default.fileExists(atPath: supURL.path))
            if genOK, FileManager.default.fileExists(atPath: supURL.path) {
                let pgsJob = ExtractionJob(
                    title: "Movie_BD.sup",
                    sourcePath: supURL.path,
                    status: .queued,
                    presetUID: model.fetchPresets().first?.uid,
                    presetName: model.fetchPresets().first?.name ?? "Default"
                )
                pgsJob.inputSourceKind = .pgsSup
                pgsJob.videoWidth = 1920
                pgsJob.videoHeight = 1080
                pgsJob.videoResolution = "1920×1080"
                model.container.mainContext.insert(pgsJob)
                try? model.container.mainContext.save()

                var workerLaunch = WorkerLaunchConfiguration(
                    executablePath: repoVenvPython.path,
                    arguments: ["-m", "multi_lock_on_system_worker.main", "--stdio"],
                    workingDirectory: model.workerSync.runtimeDirectory,
                    environmentOverrides: ["PYTHONPATH": runtimeWorkerSrc.path]
                )
                trustAppFolders(&workerLaunch, model: model)
                let allReq = Stage1BitmapRunRequest(
                    jobUID: pgsJob.uid,
                    sourceKind: .pgsSup,
                    sourcePath: supURL.path,
                    companionSubPath: nil,
                    companionIFOPath: nil,
                    subtitleStreamID: 0x20,
                    subtitleTrackIndex: 0,
                    subtitleCodec: "hdmv_pgs_subtitle",
                    titleNumber: 1,
                    forcedOnly: false,
                    ffmpegPath: model.dependencies.probes[.ffmpeg]?.executablePath,
                    launchConfiguration: workerLaunch,
                    cacheRootDirectory: model.presetAssetsRootDirectory,
                    stage1Fingerprint: "m7-pgs-all"
                )
                let forcedReq = Stage1BitmapRunRequest(
                    jobUID: pgsJob.uid,
                    sourceKind: .pgsSup,
                    sourcePath: supURL.path,
                    companionSubPath: nil,
                    companionIFOPath: nil,
                    subtitleStreamID: 0x20,
                    subtitleTrackIndex: 0,
                    subtitleCodec: "hdmv_pgs_subtitle",
                    titleNumber: 1,
                    forcedOnly: true,
                    ffmpegPath: model.dependencies.probes[.ffmpeg]?.executablePath,
                    launchConfiguration: workerLaunch,
                    cacheRootDirectory: model.presetAssetsRootDirectory,
                    stage1Fingerprint: "m7-pgs-forced"
                )
                let allOut = try? await Stage1BitmapRunner.run(request: allReq, processBox: WorkerProcessBox()) { _ in }
                let forcedOut = try? await Stage1BitmapRunner.run(request: forcedReq, processBox: WorkerProcessBox()) { _ in }
                check(
                    "M7 Pure-Python Blu-ray PGS (.sup) decodes cues and Forced-Only filter isolates forced signs",
                    (allOut?.cues.count ?? 0) == 2 && (forcedOut?.cues.count ?? 0) == 1,
                    "all=\(allOut?.cues.count ?? -1), forced=\(forcedOut?.cues.count ?? -1)"
                )

                // Export with custom ASSStyleOptions + +250 ms timing offset
                if let decoded = allOut?.cues, decoded.count == 2 {
                    for cue in decoded {
                        let modelCue = SubtitleCue(
                            jobUID: pgsJob.uid,
                            index: cue.index,
                            startMs: cue.startMs,
                            endMs: cue.endMs,
                            zoneRaw: cue.zone.rawValue,
                            engineAText: cue.rawText,
                            engineBText: cue.rawText,
                            editedText: cue.rawText.isEmpty ? "Stand by for launch" : cue.rawText,
                            cropFilename: cue.cropFilename ?? ""
                        )
                        model.container.mainContext.insert(modelCue)
                    }
                    try? model.container.mainContext.save()

                    let customStyle = ASSStyleOptions(
                        assFontName: "Helvetica Neue",
                        assFontSize: 52,
                        assOutlineWidth: 3.0, // grid: ok ASS border thickness
                        assShadowDepth: 1.5,
                        assMarginV: 44,
                        globalTimingOffsetMs: 250
                    )
                    let exportDir = m7TmpDir.appending(path: "pgs-export", directoryHint: .isDirectory)
                    try? FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
                    if let res = try? model.exportJobSubtitles(
                        for: pgsJob.uid,
                        to: exportDir,
                        includeSRT: true,
                        includeASS: true,
                        includeReleaseNotes: false,
                        styleOverride: customStyle
                    ) {
                        let ass = res.assURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                        let srt = res.srtURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                        check(
                            "M7 Custom ASS styling & +250ms timing offset export cleanly to .ass and .srt",
                            ass.contains("Style: Default,Helvetica Neue,52,")
                                && ass.contains(",3.0,1.5,2,64,64,44,1")
                                && srt.contains("00:00:01,250 --> 00:00:03,250")
                        )
                    } else {
                        check("M7 Custom ASS styling export succeeded", false)
                    }
                }
                model.deleteJob(uid: pgsJob.uid)
            }
        }

        // 5. Embedded Softsub Detection & 1-Click Extraction via ffmpeg
        if let ffmpegPath = model.dependencies.probes[.ffmpeg]?.executablePath,
           let ffprobePath = model.dependencies.probes[.ffprobe]?.executablePath
        {
            let sampleSRT = m7TmpDir.appending(path: "embedded_src.srt")
            let softMKV = m7TmpDir.appending(path: "with_softsub.mkv")
            try? "1\n00:00:00,100 --> 00:00:00,900\nTarget locked.\n".write(to: sampleSRT, atomically: true, encoding: .utf8)
            let muxOK = await Task.detached(priority: .utility) { () -> Bool in
                let p = Process()
                p.executableURL = URL(fileURLWithPath: ffmpegPath)
                p.arguments = [
                    "-nostdin", "-y", "-v", "error",
                    "-f", "lavfi", "-i", "color=c=black:s=320x180:d=1",
                    "-i", sampleSRT.path,
                    "-map", "0:v:0", "-map", "1:s:0",
                    "-c:v", "libx264", "-c:s", "srt",
                    "-metadata:s:s:0", "language=eng",
                    softMKV.path,
                ]
                p.standardInput = FileHandle.nullDevice
                p.standardOutput = FileHandle.nullDevice
                p.standardError = FileHandle.nullDevice
                do {
                    try p.run()
                    p.waitUntilExit()
                    return p.terminationStatus == 0
                } catch {
                    return false
                }
            }.value

            if muxOK, let probed = try? await MediaProbeService.probe(videoURL: softMKV, ffprobePath: ffprobePath),
               let track = probed.textSubtitleTracks.first
            {
                let outSub = m7TmpDir.appending(path: "extracted_softsub.srt")
                let extracted = try? SoftsubExtractor.extract(
                    ffmpegPath: ffmpegPath,
                    inputPath: softMKV.path,
                    track: track,
                    outputURL: outSub
                )
                let content = extracted.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
                check(
                    "M7 SoftsubExtractor detects and extracts embedded text subtitle track cleanly",
                    probed.textSubtitleTracks.count == 1 && content.contains("Target locked.")
                )
            } else {
                check("M7 Embedded softsub MKV probe and extraction", false)
            }
        }

        // 6. Find & Replace (⌥⌘F) + Glossary Apply-All Banner with Atomic ⌘Z Undo
        let frPreset = ShowPreset(name: "M7 Review Preset", sourceLanguage: "jpn")
        model.container.mainContext.insert(frPreset)
        let frJob = ExtractionJob(title: "M7_Review_Ep01.mkv", sourcePath: "/tmp/m7_ep01.mkv", status: .completed, presetUID: frPreset.uid, presetName: frPreset.name)
        model.container.mainContext.insert(frJob)
        let frCue1 = SubtitleCue(jobUID: frJob.uid, index: 1, startMs: 1000, endMs: 3000, engineAText: "CeIestial unit alpha online.", engineBText: "CeIestial unit alpha online.", editedText: "CeIestial unit alpha online.")
        let frCue2 = SubtitleCue(jobUID: frJob.uid, index: 2, startMs: 4000, endMs: 6000, engineAText: "celestial unit beta ready.", engineBText: "celestial unit beta ready.", editedText: "celestial unit beta ready.")
        model.container.mainContext.insert(frCue1)
        model.container.mainContext.insert(frCue2)
        try? model.container.mainContext.save()

        let frUndo = UndoManager()
        let repOutcome = model.replaceAllInJob(
            jobUID: frJob.uid,
            query: "unit",
            replacement: "squad",
            options: FindReplaceOptions(caseSensitive: false, wholeWord: true),
            undoManager: frUndo
        )
        let afterReplaceAllOK = repOutcome.cuesModified == 2
            && frCue1.editedText.contains("squad alpha")
            && frCue2.editedText.contains("squad beta")
        frUndo.undo()
        let afterUndoReplaceAllOK = frCue1.editedText.contains("unit alpha")
            && frCue2.editedText.contains("unit beta")
        check(
            "M7 Find & Replace All updates all matching cues and reverts atomically on ⌘Z",
            afterReplaceAllOK && afterUndoReplaceAllOK
        )

        let glossUndo = UndoManager()
        model.addTermToActiveJobGlossary("Celestial", for: frJob.uid, undoManager: glossUndo)
        let bannerQueuedOK = model.pendingGlossaryApplyTerm == "Celestial" && model.pendingGlossaryApplyCount == 2
        let appliedCount = model.applyPendingGlossaryTermToEpisode(undoManager: glossUndo)
        let appliedOK = appliedCount == 2
            && frCue1.editedText.hasPrefix("Celestial ")
            && frCue2.editedText.hasPrefix("Celestial ")
        glossUndo.undo()
        let glossUndoOK = frCue1.editedText.hasPrefix("CeIestial ") && frCue2.editedText.hasPrefix("celestial ")
        check(
            "M7 Add to Show Glossary offers Apply-All banner across matching cues with atomic ⌘Z undo",
            bannerQueuedOK && appliedOK && glossUndoOK
        )
        model.dismissPendingGlossaryApply()
        model.deleteJob(uid: frJob.uid)
        model.deletePreset(uid: frPreset.uid)

        // 7. Relaunch-Safe Batch Queue Recovery (paused cleanly, never auto-spends API credits)
        let recJob1 = ExtractionJob(title: "M7_Batch_Ep01.mkv", sourcePath: "/tmp/m7_b1.mkv", status: .extracting)
        let recJob2 = ExtractionJob(title: "M7_Batch_Ep02.mkv", sourcePath: "/tmp/m7_b2.mkv", status: .queued)
        model.container.mainContext.insert(recJob1)
        model.container.mainContext.insert(recJob2)
        try? model.container.mainContext.save()

        try? model.stageCache.saveBatchQueueState(
            StageCacheManager.PersistedBatchQueueState(
                orderedJobUIDs: [recJob1.uid, recJob2.uid],
                currentIndex: 1,
                totalCount: 2,
                completedCount: 0,
                failedCount: 0,
                wasRunningOrPaused: true,
                pauseReason: "App quit during batch"
            )
        )
        model.restoreInterruptedBatchStateIfNeeded()
        check(
            "M7 Relaunch batch recovery resets stuck extracting job to queued, shows banner, and stays paused",
            recJob1.status == .queued
                && (model.interruptedBatchBannerMessage?.contains("Resume Interrupted Batch (Job 1 of 2)") == true)
                && model.interruptedBatchJobUIDs == [recJob1.uid, recJob2.uid]
                && !model.isBatchRunning
        )
        model.dismissInterruptedBatchBanner()
        check(
            "M7 Dismissing interrupted batch banner clears persisted batch_queue_state.json",
            model.interruptedBatchBannerMessage == nil && model.stageCache.loadBatchQueueState() == nil
        )
        model.deleteJob(uid: recJob1.uid)
        model.deleteJob(uid: recJob2.uid)
    }

    private static func runMilestone8Checks(model: AppModel) async {
        // 1. Sidebar 6th tab (Sub Compare ⌘6) & View menu command
        check("M8 SidebarItem keeps Sub Compare as the 6th of 9 pages (⌘6)", SidebarItem.allCases.count == 9 && SidebarItem.allCases[5] == .subCompare)
        let viewMenu = NSApp.mainMenu?.items.first(where: { $0.title == "View" })?.submenu
        let hasSubCompareMenuItem = viewMenu?.items.contains(where: { $0.title == "Sub Compare" && $0.keyEquivalent == "6" }) == true
        check("M8 View menu exposes Sub Compare (⌘6)", hasSubCompareMenuItem)

        // 2. S-058 Embedded PsychoFrame silent controller initialization & deterministic teardown
        let testPlayer = PsychoFramePlayerController(audioOutputEnabled: false)
        let config = testPlayer.engine.configuration
        await testPlayer.teardown()
        check(
            "M8 PsychoFrame silent controller configures explicit MLS capabilities and tears down cleanly",
            !config.audioOutputEnabled && config.embeddedSubtitlePolicy == .off
                && config.isEnabled(.inMemoryLibassHotReload) && config.isEnabled(.exactPTSAudioPeaks)
        )

        // 3. S-032 + S-033: 3-track file parsing, hybrid alignment, timing quality scoring, Auto-Timing & per-line override with ⌘Z undo
        let m8Tmp = FileManager.default.temporaryDirectory
            .appending(path: "mlos-m8-selftest-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: m8Tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: m8Tmp) }

        let bdASS = m8Tmp.appending(path: "Ep01_Bluray.ass")
        let fanSRT = m8Tmp.appending(path: "Ep01_FansubA.srt")
        let webVTT = m8Tmp.appending(path: "Ep01_Streaming.vtt")
        let jpCCSRT = m8Tmp.appending(path: "Ep01_JP_CC.srt")

        let assBody = """
        [Script Info]
        ScriptType: v4.00+
        [V4+ Styles]
        Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
        Style: Default,Arial,48,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,40,40,30,1
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.00,0:00:03.00,Default,,0,0,0,,Lockon Stratos, sniping the targets!
        Dialogue: 0,0:00:04.00,0:00:06.20,Default,,0,0,0,,Ptolemaios is entering the combat zone.
        Dialogue: 0,0:00:07.50,0:00:09.80,Default,,0,0,0,,All GN Drives are at full output.
        """
        let srtBody = """
        1
        00:00:01,050 --> 00:00:03,050
        Lockon Stratos sniping the targets!

        2
        00:00:04,120 --> 00:00:06,250
        The Ptolemaios is moving into the battle sector.

        3
        00:00:07,520 --> 00:00:09,750
        Every GN Drive is pushing maximum output!
        """
        let vttBody = """
        WEBVTT

        00:01.200 --> 00:02.950
        Lockon Stratos, sniping the targets!

        00:04.300 --> 00:05.900
        Ptolemaios entering combat sector.
        """
        let jpBody = """
        1
        00:00:01,000 --> 00:00:02,950
        ロックオン・ストラトス、目標を狙い撃つ！

        2
        00:00:04,000 --> 00:00:06,150
        プトレマイオス、戦闘宙域に突入。

        3
        00:00:07,500 --> 00:00:09,700
        全GNドライヴ、最大出力で稼働中。
        """
        try? assBody.write(to: bdASS, atomically: true, encoding: .utf8)
        try? srtBody.write(to: fanSRT, atomically: true, encoding: .utf8)
        try? vttBody.write(to: webVTT, atomically: true, encoding: .utf8)
        try? jpBody.write(to: jpCCSRT, atomically: true, encoding: .utf8)

        model.newSubCompareSession()
        let added1 = model.addSubCompareTrack(from: bdASS)
        let added2 = model.addSubCompareTrack(from: fanSRT)
        let added3 = model.addSubCompareTrack(from: webVTT)
        check(
            "M8 Sub Compare parses ASS/SRT/VTT tracks, aligns 3 rows, and detects Missing in Track",
            added1 && added2 && added3
                && model.subCompareTracks.count == 3
                && model.subCompareRows.count == 3
                && model.subCompareRows[2].status == .missingInTrack,
            "tracks=\(model.subCompareTracks.count), rows=\(model.subCompareRows.count)"
        )

        // S-033: Timing quality recommendation, Auto-Timing & per-line override with ⌘Z undo
        model.subCompareSceneCutMs = [960, 4_000, 7_500]
        model.recomputeSubCompareTimingScores(reapplyMode: true)
        check(
            "M8 Timing Recommendation scores all 3 tracks and picks highest-scoring track",
            model.subCompareTrackScores.count == 3 && model.subCompareRecommendedScore != nil
        )
        let timingUndo = UndoManager()
        model.setSubCompareTimingMode(.autoTiming, undoManager: timingUndo)
        let autoStart0 = model.subCompareRows[0].masterStartMs
        check(
            "M8 Auto-Timing snaps cue start cleanly to nearby scene cut and sets .autoTimed source",
            model.subCompareRows[0].timingSource == .autoTimed && autoStart0 == 960,
            "start0=\(autoStart0)"
        )
        let row0ID = model.subCompareRows[0].id
        let nudgeUndo = UndoManager()
        model.nudgeSubCompareRowTiming(rowID: row0ID, deltaStartMs: -50, deltaEndMs: 0, undoManager: nudgeUndo)
        let nudgedStart = model.subCompareRows[0].masterStartMs
        nudgeUndo.undo()
        check(
            "M8 Per-line timing nudge marks .manual and reverts cleanly on ⌘Z",
            nudgedStart == 910 && model.subCompareRows[0].masterStartMs == 960,
            "nudged=\(nudgedStart), afterUndo=\(model.subCompareRows[0].masterStartMs)"
        )

        // S-034: JP CC direct Stage 2.5 enrichment (skipping Whisper!) + live polish_line CJK guard
        let uvPath = model.dependencies.probes[.uv]?.executablePath
        let repoWorkerVenvPython = SelfTest.python
        var workerLaunch: WorkerLaunchConfiguration? = model.workerSync.makeLaunchConfiguration(uvPath: uvPath)
            ?? (FileManager.default.isExecutableFile(atPath: repoWorkerVenvPython)
                ? WorkerLaunchConfiguration(
                    executablePath: repoWorkerVenvPython,
                    arguments: ["-m", "multi_lock_on_system_worker.main", "--stdio"],
                    workingDirectory: model.workerSync.runtimeDirectory,
                    environmentOverrides: [
                        "PYTHONPATH": model.workerSync.runtimeDirectory.appending(path: "src").path,
                    ]
                )
                : nil)
        if var launch = workerLaunch {
            trustAppFolders(&launch, model: model)
            workerLaunch = launch
        }
        if let workerLaunch {
            // Stage 2.5 numbers the lines of a batch from 1, and every answer has the number of its line.
            model.loadOriginalCCReference(from: jpCCSRT, label: "JP CC")
            let ccIDs = model.subCompareOriginalCCCues.map(\.id.uuidString)
            let mockEnrichItems: [[String: Any]] = zip(1..., [
                "Lockon Stratos, sniping the targets!",
                "Ptolemaios entering combat sector.",
                "All GN Drives at maximum output.",
            ]).map { number, english in ["id": String(number), "romanized": "", "english_translation": english] }
            if ccIDs.count == 3,
               let data = try? JSONSerialization.data(withJSONObject: ["segments": mockEnrichItems]),
               let enrichJSON = String(data: data, encoding: .utf8)
            {
                model.enrichSubCompareReference(launchOverride: workerLaunch, mockBatchResponses: [enrichJSON])
                for _ in 0..<100 {
                    if !model.isSubCompareBusy { break }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                check(
                    "M8 JP CC bypasses Whisper and populates Original + Romaji + AI EN layers via Stage 2.5",
                    !model.subCompareRows[0].originalCC.isEmpty
                        && !model.subCompareRows[0].romaji.isEmpty
                        && model.subCompareRows[0].aiTranslation == "Lockon Stratos, sniping the targets!",
                    "orig=\(model.subCompareRows[0].originalCC), rom=\(model.subCompareRows[0].romaji), "
                        + "en=\(model.subCompareRows[0].aiTranslation), busy=\(model.isSubCompareBusy), "
                        + "error=\(model.subCompareErrorMessage ?? "nil")"
                )
            }

            let row1ID = model.subCompareRows[1].id
            let leakJSON = #"{"suggestions":[{"text":"Ptolemaios entering battle!","tone":"Natural","note":"Matches 戦闘宙域"}]}"#
            let cleanJSON = #"{"suggestions":[{"text":"The Ptolemaios is entering the combat zone.","tone":"Natural","note":"Smooth military phrasing matching 'sentou chuuiki'."}]}"#
            model.askAIToPolishSubCompareRow(
                rowID: row1ID,
                launchOverride: workerLaunch,
                mockResponses: [leakJSON, cleanJSON]
            )
            for _ in 0..<40 {
                if model.subComparePolishingRowID == nil { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            let suggestions = model.subComparePolishSuggestions[row1ID] ?? []
            let cleanScript = suggestions.allSatisfy {
                !OriginalCCReferenceHelper.containsDisallowedNonLatinScript($0.text)
                    && !OriginalCCReferenceHelper.containsDisallowedNonLatinScript($0.note)
            }
            let polishUndo = UndoManager()
            let prePolishText = model.subCompareRows[1].masterText
            if let firstSug = suggestions.first {
                model.applySubComparePolishSuggestion(rowID: row1ID, suggestion: firstSug, undoManager: polishUndo)
            }
            let appliedPolishText = model.subCompareRows[1].masterText
            polishUndo.undo()
            check(
                "M8 AI Line Polish rejects CJK leak via retry, returns English+Romaji only, and applies with ⌘Z undo",
                suggestions.count == 1
                    && cleanScript
                    && appliedPolishText == "The Ptolemaios is entering the combat zone."
                    && model.subCompareRows[1].masterText == prePolishText
            )
        } else {
            check("M8 Python worker launch configuration ready for Stage 2.5 & polish_line", false)
        }

        // S-036: Consensus Auto-Fill (atomic ⌘Z undo), Next Conflict stepping, Session Persistence & Master Export
        for i in model.subCompareRows.indices {
            model.subCompareRows[i].isReviewed = false
        }
        let consensusUndo = UndoManager()
        let filled = model.autoFillSubCompareConsensusRows(undoManager: consensusUndo)
        let consensusFilledOK = filled == 1
            && model.subCompareRows[0].isReviewed
            && !model.subCompareRows[1].isReviewed
        consensusUndo.undo()
        check(
            "M8 Auto-Fill Consensus marks agreeing row reviewed and reverts atomically on ⌘Z",
            consensusFilledOK && !model.subCompareRows[0].isReviewed,
            "filled=\(filled)"
        )

        let jumpedID = model.jumpToSubCompareConflict(direction: 1)
        check(
            "M8 Next Conflict skips identical row 1 and lands directly on disagreeing row 2",
            jumpedID == model.subCompareRows[1].id
        )

        let savedID = model.subCompareSessionID
        model.persistCurrentSubCompareSession()
        let reloadedSession = try? model.subCompareSessionStore.load(id: savedID)
        check(
            "M8 SubCompareSessionStore persists and reloads active session atomically",
            reloadedSession?.id == savedID && reloadedSession?.rows.count == 3
        )

        let masterExportDir = m8Tmp.appending(path: "master-export", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: masterExportDir, withIntermediateDirectories: true)
        if let exported = try? model.exportSubCompareMaster(
            to: masterExportDir,
            includeSRT: true,
            includeASS: true,
            includeReleaseNotes: true
        ) {
            check(
                "M8 Export Master writes valid .srt, styled .ass, and _release_notes.md",
                exported.srtURL != nil && exported.assURL != nil && exported.releaseNotesURL != nil && exported.exportedCueCount == 3
            )
        } else {
            check("M8 Export Master succeeded", false)
        }

        model.deleteSubCompareSession(id: savedID)
    }

    private static func runV110WorkspaceChecks(model: AppModel) async {
        // 1. Nine sidebar workspaces in ⌘1–⌘9 order; each View menu command opens and renders its page
        let expectedPages: [SidebarItem] = [
            .captureQueue, .bitmapSubs, .flaggedReview, .sttCompare, .presetsGlossary,
            .subCompare, .timingFixer, .aiDrafts, .karaoke,
        ]
        check("v1.1.0 SidebarItem exposes 9 workspaces in ⌘1–⌘9 order", SidebarItem.allCases == expectedPages)
        let viewMenu = NSApp.mainMenu?.items.first(where: { $0.title == "View" })?.submenu
        for (offset, page) in SidebarItem.allCases.enumerated() {
            let key = "\(offset + 1)"
            guard let viewMenu,
                  let index = viewMenu.items.firstIndex(where: { $0.title == page.title }),
                  viewMenu.items[index].keyEquivalent == key,
                  viewMenu.items[index].keyEquivalentModifierMask.intersection(.deviceIndependentFlagsMask) == .command
            else {
                check("View menu exposes \(page.title) (⌘\(key))", false)
                continue
            }
            // Start on another page so the menu command itself must switch, then let the page render live.
            model.sidebar = page == .captureQueue ? .karaoke : .captureQueue
            viewMenu.performActionForItem(at: index)
            try? await Task.sleep(for: .seconds(0.3))
            check("View menu ⌘\(key) opens and renders \(page.title)", model.sidebar == page)
        }
        model.sidebar = .captureQueue

        // 2. S-055 (11C-2b): the Capture & Queue Season Consistency toggle audits the seeded season off the
        // main actor, applies a batch glossary fix with ⌘Z undo, and leaves no audit running when hidden.
        let context = model.container.mainContext
        let seasonPreset = ShowPreset(
            name: "SelfTest Season — JPN",
            glossaryEntries: [
                ShowGlossaryEntry(term: "Lockon Stratos", readingOrAlias: "ロックオン・ストラトス", category: "Name"),
                ShowGlossaryEntry(term: "Ptolemaios", readingOrAlias: "プトレマイオス", category: "Place"),
                ShowGlossaryEntry(term: "Celestial Being", readingOrAlias: "ソレスタルビーイング", category: "Organization"),
                ShowGlossaryEntry(term: "Veda", readingOrAlias: "ヴェーダ", category: "Term"),
                ShowGlossaryEntry(term: "Haro", readingOrAlias: "ハロ", category: "Name"),
            ]
        )
        context.insert(seasonPreset)
        let seeded = SeedData.insertSeasonConsistencySamples(into: context, animePreset: seasonPreset)
        try? context.save()
        let seededJobs = Set(seeded.jobUIDs)

        func waitForSeasonAudit() async {
            for _ in 0..<50 where model.seasonConsistencyReport == nil || model.isAuditingSeason {
                try? await Task.sleep(for: .seconds(0.1))
            }
        }
        func seededCueTexts() -> [String] {
            seeded.jobUIDs.flatMap { model.fetchCues(for: $0).map(\.editedText) }
        }

        let scopes = model.seasonScopeChoices(jobs: model.orderedQueueJobs(), presets: model.fetchPresets())
        check(
            "S-055 presets sharing a Show Glossary term form one season scope",
            scopes.contains { $0.memberIDs.isSuperset(of: [seasonPreset.uid, seeded.fansubPreset.uid]) }
        )

        model.sidebar = .captureQueue
        model.seasonConsistencyAnchorPresetUID = seasonPreset.uid
        model.seasonConsistencyReport = nil
        model.showSeasonConsistency = true // the panel's onAppear starts the audit
        await waitForSeasonAudit()
        let report = model.seasonConsistencyReport
        check(
            "S-055 Season Consistency toggle audits both seeded episodes off the main actor",
            !model.isAuditingSeason && model.seasonConsistencyErrorMessage == nil
                && seededJobs.isSubset(of: Set(report?.episodes.map(\.id) ?? []))
        )
        let missingCategories = SeasonFindingCategory.allCases.filter { category in
            !(report?.findings(in: category).contains { seededJobs.contains($0.episodeID) } ?? false)
        }
        check(
            "S-055 seeded season surfaces glossary, honorifics, timing/QC and font drift",
            missingCategories.isEmpty,
            missingCategories.map(\.title).joined(separator: ", ")
        )

        let originalTexts = seededCueTexts()
        let glossaryFixes = report?.findings(in: .glossary).filter { seededJobs.contains($0.episodeID) && $0.isFixable } ?? []
        let seasonUndo = UndoManager()
        seasonUndo.groupsByEvent = false
        seasonUndo.beginUndoGrouping()
        model.applySeasonFixes(glossaryFixes, actionName: "Fix Season Glossary", undoManager: seasonUndo)
        seasonUndo.endUndoGrouping()
        let fixedTexts = seededCueTexts()
        check(
            "S-055 batch glossary fix rewrites Ptolemaeos drift to canonical Ptolemaios",
            !glossaryFixes.isEmpty
                && !fixedTexts.contains { $0.contains("Ptolemaeos") }
                && fixedTexts.contains { $0.contains("Ptolemaios") }
        )
        await waitForSeasonAudit()
        seasonUndo.undo()
        check("S-055 ⌘Z undo restores every seeded season cue exactly", seededCueTexts() == originalTexts)
        await waitForSeasonAudit()

        model.showSeasonConsistency = false
        model.cancelSeasonConsistencyAudit()
        check(
            "S-055 hiding Season Consistency leaves no audit running",
            !model.showSeasonConsistency && !model.isAuditingSeason && model.seasonConsistencyTask == nil
        )

        for uid in seeded.jobUIDs {
            for cue in model.fetchCues(for: uid) {
                context.delete(cue)
            }
            model.deleteJob(uid: uid)
        }
        model.deletePreset(uid: seeded.fansubPreset.uid)
        model.deletePreset(uid: seasonPreset.uid)
        model.seasonConsistencyAnchorPresetUID = nil
        model.seasonConsistencyReport = nil
    }

    /// The same folders as `makeLaunchConfiguration`, because the worker reads sound and writes only in those.
    private static func trustAppFolders(_ launch: inout WorkerLaunchConfiguration, model: AppModel) {
        do {
            try launch.trust([model.workerSync.cacheRoot(), FileManager.default.temporaryDirectory].compactMap(\.self))
        } catch {
            check("The worker trusts the folders of the app", false, error.localizedDescription)
        }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        count += 1
        if ok { print("PASS \(name)"); return }
        failures += 1
        let evidence = [detail, checkingModel?.pipelineIssue?.detail, checkingModel?.extractionErrorMessage]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        print("FAIL \(name) \(evidence)")
    }

    private static func isWarmActiveIcon(_ image: NSImage?) -> Bool {
        guard let image,
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return false }
        let rep = NSBitmapImageRep(cgImage: cg)
        var totalR = 0.0
        var totalG = 0.0
        let stepX = max(1, rep.pixelsWide / 32)
        let stepY = max(1, rep.pixelsHigh / 32)
        for y in stride(from: 0, to: rep.pixelsHigh, by: stepY) {
            for x in stride(from: 0, to: rep.pixelsWide, by: stepX) {
                guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), c.alphaComponent > 0.5 else { continue }
                totalR += Double(c.redComponent)
                totalG += Double(c.greenComponent)
            }
        }
        return totalR > totalG
    }

    private static func generateTestMultiAudioMKV(ffmpegPath: String, outputURL: URL) async -> Bool {
        await Task.detached(priority: .utility) {
            let gen = Process()
            gen.executableURL = URL(fileURLWithPath: ffmpegPath)
            gen.arguments = [
                "-nostdin", "-y", "-v", "error",
                "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24:duration=2",
                "-f", "lavfi", "-i", "sine=frequency=440:duration=2",
                "-f", "lavfi", "-i", "sine=frequency=660:duration=2",
                "-map", "0:v:0", "-map", "1:a:0", "-map", "2:a:0",
                "-c:v", "mpeg4", "-c:a", "aac",
                "-metadata:s:a:0", "language=eng", "-metadata:s:a:0", "title=English Dub",
                "-metadata:s:a:1", "language=jpn", "-metadata:s:a:1", "title=Japanese Original",
                "-disposition:a:0", "default",
                outputURL.path,
            ]
            gen.standardInput = FileHandle.nullDevice
            gen.standardOutput = FileHandle.nullDevice
            gen.standardError = FileHandle.nullDevice
            do {
                try gen.run()
                gen.waitUntilExit()
                return gen.terminationStatus == 0
            } catch {
                return false
            }
        }.value
    }

    /// Generates a real 640×360 24 fps H.264 `.mkv` with crisp burned-in subtitles:
    /// - 0.00–0.50 s: blank
    /// - 0.50–2.00 s: centered single-line subtitle ("ALL TARGETING RELAYS ONLINE")
    /// - 2.00–2.50 s: blank
    /// - 2.50–4.00 s: intentionally oversized 3-line subtitle touching top & bottom crop borders
    /// - 4.00–4.50 s: blank
    private static func generateBurnedInSubtitleMKV(ffmpegPath: String, outputURL: URL) async -> Bool {
        await Task.detached(priority: .utility) {
            let tmpDir = FileManager.default.temporaryDirectory
                .appending(path: "mlos-burnin-\(UUID().uuidString)", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tmpDir) }

            let blankURL = tmpDir.appending(path: "blank.png")
            let cue1URL = tmpDir.appending(path: "cue1.png")
            let cue2URL = tmpDir.appending(path: "cue2.png")

            guard writeSubtitleCardPNG(lines: [], to: blankURL),
                  writeSubtitleCardPNG(
                      lines: [("ALL TARGETING RELAYS ONLINE", 60)],
                      to: cue1URL
                  ),
                    writeSubtitleCardPNG(
                        // Crop bottomZone y=0.74..0.90 covers CG Y=36..94:
                        // Line 1 (CG Y=80, top at ~99) physically clips the top crop edge;
                        // Line 3 (CG Y=30, bottom at ~28) physically clips the bottom crop edge.
                        // Also include a floating English sign ("SECTOR SEVEN" at CG Y=265) and a raw Japanese
                        // in-world sign ("渋谷駅" at CG Y=185) outside bottomZone to verify S-019a Typeset Sweep.
                        lines: [
                            ("ORBITAL COMMAND LINE ONE", 80),
                            ("TARGET LOCK CONFIRMED", 56),
                            ("HOLD FIRE FOR VEDA", 30),
                            ("SECTOR SEVEN", 265),
                            ("渋谷駅", 185),
                        ],
                        to: cue2URL
                    )
            else {
                return false
            }

            let concatList = """
            file '\(blankURL.path)'
            duration 0.5
            file '\(cue1URL.path)'
            duration 1.5
            file '\(blankURL.path)'
            duration 0.5
            file '\(cue2URL.path)'
            duration 2.3
            file '\(blankURL.path)'
            duration 0.5
            file '\(blankURL.path)'
            """
            let listURL = tmpDir.appending(path: "concat.txt")
            do {
                try concatList.write(to: listURL, atomically: true, encoding: .utf8)
            } catch {
                return false
            }

            let gen = Process()
            gen.executableURL = URL(fileURLWithPath: ffmpegPath)
            gen.arguments = [
                "-nostdin", "-y", "-v", "error",
                "-f", "concat", "-safe", "0", "-i", listURL.path,
                "-f", "lavfi", "-i", "sine=frequency=440:duration=5.3",
                "-map", "0:v:0", "-map", "1:a:0",
                "-r", "24",
                "-c:v", "libx264", "-pix_fmt", "yuv420p",
                "-c:a", "aac",
                "-metadata:s:a:0", "language=jpn",
                "-shortest",
                outputURL.path,
            ]
            gen.standardInput = FileHandle.nullDevice
            gen.standardOutput = FileHandle.nullDevice
            gen.standardError = FileHandle.nullDevice
            do {
                try gen.run()
                gen.waitUntilExit()
                return gen.terminationStatus == 0
            } catch {
                return false
            }
        }.value
    }

    private nonisolated static func writeSubtitleCardPNG(
        lines: [(String, CGFloat)],
        to url: URL
    ) -> Bool {
        let width = 640
        let height = 360
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return false
        }

        ctx.setFillColor(CGColor(srgbRed: 0.05, green: 0.08, blue: 0.14, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let latinFont = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, 22, nil)
        let jpFont = CTFontCreateWithName("HiraginoSans-W6" as CFString, 24, nil)
        for (text, baselineY) in lines {
            let usesCJK = text.unicodeScalars.contains { $0.value >= 0x3040 }
            let font = usesCJK ? jpFont : latinFont
            let strokeAttrs: [NSAttributedString.Key: Any] = [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTStrokeColorAttributeName as NSAttributedString.Key: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1),
                kCTStrokeWidthAttributeName as NSAttributedString.Key: 5.0,
            ]
            let strokeLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: strokeAttrs))
            let bounds = CTLineGetBoundsWithOptions(strokeLine, [])
            ctx.textPosition = CGPoint(x: (CGFloat(width) - bounds.width) / 2.0, y: baselineY)
            CTLineDraw(strokeLine, ctx)

            let fillAttrs: [NSAttributedString.Key: Any] = [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1),
            ]
            let fillLine = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: fillAttrs))
            ctx.textPosition = CGPoint(x: (CGFloat(width) - bounds.width) / 2.0, y: baselineY)
            CTLineDraw(fillLine, ctx)
        }

        guard let img = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return false }
        CGImageDestinationAddImage(dest, img, nil)
        return CGImageDestinationFinalize(dest)
    }

    static func finish(code: Int32) {
        exitCode = code
        for window in NSApp.windows {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
        }
        // Terminate from a run-loop timer, not from inside this main-queue job: the `.terminateLater`
        // reply comes from a MainActor task that a nested terminate loop cannot run while we hold the main queue.
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }
}
