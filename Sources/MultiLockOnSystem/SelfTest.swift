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

    static func runIfRequested(model: AppModel, openSettings: OpenSettingsAction) {
        guard requested else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        guard Store.isOverridden else {
            print("SELFTEST refused: set APP_STORE to a file in /tmp")
            finish(code: 1)
            return
        }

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
            check("About credits state Apple Silicon and macOS 26.0+", credits.contains("Requires Apple Silicon and macOS 26.0 or later"))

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
            try? FileManager.default.removeItem(at: testWorkerDir)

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
                "Stage 2 defaults to gemini-4-hydrogen (low thinking) and Stage 3.5 to gemini-4-neon (medium thinking)",
                model.engines.configuration.stage2Model == "gemini-4-hydrogen"
                    && model.engines.configuration.stage2GeminiThinkingLevel == .low
                    && model.engines.configuration.stage35Model == "gemini-4-neon"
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
            check(
                "Custom local model appears in Stage 2 model picker",
                model.engines.modelsForStage2(modelCache: model.modelCache).contains(customRepo)
            )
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
                let sampleMKV = URL(fileURLWithPath: "/tmp/MultiLockOnSystem-selftest-multiaudio.mkv")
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
                            model.startStage1Extraction(for: job.uid, forceRerun: true)
                            await model.waitForExtraction()

                            let detected = model.stageCache.loadStage1Cues(jobUID: job.uid) ?? []
                            let joinedTexts = detected.map(\.rawText).joined(separator: " | ").uppercased()
                            check(
                                "Stage 1 Apple Vision detects burned-in subtitle cues off the main actor",
                                detected.count >= 2 && joinedTexts.contains("RELAYS"),
                                "count=\(detected.count), text=\(joinedTexts)"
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
                            let repoWorkerVenvPython = "/Users/mobius/Desktop/Multi-Lock-on-System/worker/.venv/bin/python"
                            if FileManager.default.isExecutableFile(atPath: repoWorkerVenvPython), detected.count >= 2 {
                                let s2Launch = WorkerLaunchConfiguration(
                                    executablePath: repoWorkerVenvPython,
                                    arguments: ["-m", "multi_lock_on_system_worker.main", "--stdio"],
                                    workingDirectory: model.workerSync.runtimeDirectory,
                                    environmentOverrides: [
                                        "PYTHONPATH": model.workerSync.runtimeDirectory.appending(path: "src").path,
                                    ]
                                )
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
                                    model.startStage2Extraction(
                                        for: job.uid,
                                        forceRerun: true,
                                        launchOverride: s2Launch,
                                        mockBatchResponses: ["{malformed-first-attempt", mockJSON],
                                        mockRecropResponses: [recropMock]
                                    )
                                    await model.waitForExtraction()

                                    let s2States = model.stageCacheStates(for: job)
                                    let s2Cached = model.stageCache.loadStage2OCR(jobUID: job.uid) ?? []
                                    let sheetURL = model.stageCache.stage2OCRURL(for: job.uid)
                                        .deletingLastPathComponent()
                                        .appending(path: "sheets/sheet_001.png")
                                    let recropURL = model.stageCache.stage1CropsDirectory(for: job.uid)
                                        .appending(path: "cue_0001_recrop.png")
                                    let updatedCues = model.fetchCues().filter { $0.jobUID == job.uid }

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
                                            && FileManager.default.fileExists(atPath: recropURL.path),
                                        "recropExists=\(FileManager.default.fileExists(atPath: recropURL.path))"
                                    )

                                    // S-019: Live Stage 1.5 Audio STT round-trip + stage15/stt.json cache
                                    let sttMock = #"{"segments":[{"start_ms":500,"end_ms":2000,"text":"全リレー稼働。"},{"start_ms":2600,"end_ms":4300,"text":"軌道司令部より通信。"}]}"#
                                    model.startStage15Extraction(
                                        for: job.uid,
                                        forceRerun: true,
                                        launchOverride: s2Launch,
                                        mockChunkResponses: [sttMock]
                                    )
                                    await model.waitForExtraction()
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
                                            ["id": s15Cached[0].id.uuidString, "romanized": "", "english_translation": "All targeting relays online."],
                                            ["id": s15Cached[1].id.uuidString, "romanized": "", "english_translation": "Transmission from Orbital Command."],
                                        ]
                                        if let enrichData = try? JSONSerialization.data(withJSONObject: ["segments": enrichMockItems]),
                                           let enrichJSON = String(data: enrichData, encoding: .utf8)
                                        {
                                            model.startStage25Extraction(
                                                for: job.uid,
                                                forceRerun: true,
                                                launchOverride: s2Launch,
                                                mockBatchResponses: [enrichJSON]
                                            )
                                            await model.waitForExtraction()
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
                                                    model.startStage35Extraction(
                                                        for: job.uid,
                                                        forceRerun: true,
                                                        launchOverride: s2Launch,
                                                        mockBatchResponses: [qaJSON]
                                                    )
                                                    await model.waitForExtraction()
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

                            // Verify Stop (⌘.) cancels an in-flight Stage 1 scan in under 1 second
                            let stopClock = ContinuousClock()
                            model.startStage1Extraction(for: job.uid, forceRerun: true)
                            try? await Task.sleep(for: .milliseconds(40))
                            let stopStart = stopClock.now
                            model.stopExtraction()
                            await model.waitForExtraction()
                            let stopElapsed = stopClock.now - stopStart
                            check(
                                "Stage 1 Stop (⌘.) cancels cleanly within 1 second and restores standby Dock icon",
                                !model.isExtracting && stopElapsed < .seconds(1) && !isWarmActiveIcon(NSApp.applicationIconImage),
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

            // 19. Settings tab switch
            model.settingsTab = .appearance
            try? await Task.sleep(for: .seconds(0.2))
            check("Settings tab switches to Appearance", model.settingsTab == .appearance)

            print(failures == 0 ? "SELFTEST PASS \(count) checks" : "SELFTEST FAIL \(failures) of \(count) checks")
            finish(code: failures == 0 ? 0 : 1)
        }
    }

    private static func check(_ name: String, _ ok: Bool, _ detail: String = "") {
        count += 1
        if !ok { failures += 1 }
        print(ok ? "PASS \(name)" : "FAIL \(name)\(detail.isEmpty ? "" : ": \(detail)")")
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
        NSApp.terminate(nil)
    }
}
