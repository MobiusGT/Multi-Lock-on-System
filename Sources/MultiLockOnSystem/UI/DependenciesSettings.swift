import AppKit
import MultiLockOnSystemKit
import SwiftUI

/// Settings > Dependencies: manage Apple Silicon external tools (`uv`, `ffmpeg`, `ffprobe`),
/// modular Python worker extras, RAM-aware local model budget & cache, custom models,
/// and the full-row collapsible live command log.
struct DependenciesSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.undoManager) private var undoManager
    @State private var showResetWorkerConfirmation = false
    @State private var showAddCustomModelSheet = false
    @State private var modelPendingDeletion: LocalModelSpec?
    @State private var totalCacheBytes: Int64 = 0
    @State private var hasBrewMPV = false
    @State private var cacheTask: Task<Void, Never>?
    @State private var purgeTask: Task<Void, Never>?
    @State private var cacheErrors: [String: String] = [:]

    var body: some View {
        @Bindable var deps = model.dependencies
        @Bindable var modelCache = model.modelCache
        let worker = model.workerSync

        Section {
            HStack(spacing: Space.sm) {
                if let label = deps.activeTaskLabel {
                    ProgressView()
                        .controlSize(.small)
                    Text(label)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Button("Stop") {
                        deps.stopActiveCommand()
                    }
                    .controlSize(.small)
                    .help("Stop the currently running tool installer or sync command")
                } else {
                    Text(
                        deps.homebrewPath != nil
                            ? "Apple Silicon Homebrew detected for automatic installs and updates."
                            : "No Homebrew detected; tools install into Application Support."
                    )
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    Spacer()
                    Button("Install / Update All") {
                        deps.installOrUpdateAll()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("Install missing tools and update installed uv and ffmpeg binaries")
                }
            }

            ForEach(DependencyTool.allCases) { tool in
                DependencyToolRow(
                    tool: tool,
                    probe: deps.probes[tool] ?? DependencyProbeResult(tool: tool, executablePath: nil, source: .missing),
                    errorMessage: deps.toolErrors[tool],
                    isRunningThisTool: deps.activeTool == tool,
                    isAnyCommandRunning: deps.isBusy,
                    onAction: { action in deps.runAction(action, for: tool) },
                    onLocate: { locateBinary(for: tool) },
                    onClearOverride: deps.customPaths[tool] != nil
                        ? { deps.setCustomPath(nil, for: tool, undoManager: undoManager) }
                        : nil
                )
            }
        } header: {
            Text("External Tools")
        } footer: {
            Text("Checks /opt/homebrew/bin, ~/.local/bin, PATH, and Application Support automatically.")
        }

        Section {
            let mpv = deps.mpvProbe
            HStack(spacing: Space.sm) {
                StatusBadge(
                    title: mpv.displayTitle,
                    symbol: mpv.isAvailable ? "play.rectangle.fill" : "exclamationmark.triangle.fill",
                    tone: mpv.isAvailable ? .ready : .warning
                )

                if let runtime = mpv.runtimeVersion, !runtime.isEmpty {
                    Text(runtime)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                if let latest = mpv.outdatedLatestVersion {
                    StatusBadge(
                        title: "Update \(latest)",
                        symbol: "arrow.up.circle.fill",
                        tone: .info
                    )
                }
            }

            if let path = mpv.dylibPath {
                Text(path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }

            AdaptiveOptionPicker(
                "Player Library Source",
                options: MPVLibrarySourcePreference.allCases,
                selection: Binding(
                    get: { deps.mpvSourcePreference },
                    set: { deps.setMPVSourcePreference($0, undoManager: undoManager) }
                ),
                help: "Choose whether the embedded Sub Compare video player loads IINA's bundled libmpv.2.dylib, Homebrew mpv, or a custom dylib path"
            ) { $0.title }

            if deps.mpvSourcePreference == .custom {
                HStack(spacing: Space.sm) {
                    Text(deps.mpvCustomDylibPath ?? "No custom libmpv.2.dylib selected")
                        .font(.caption.monospaced())
                        .foregroundStyle(deps.mpvCustomDylibPath == nil ? .secondary : .primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Locate .dylib…") {
                        locateMPVDylib()
                    }
                    .controlSize(.small)
                    .help("Choose a local libmpv.2.dylib file")

                    if deps.mpvCustomDylibPath != nil {
                        Button("Clear") {
                            deps.setMPVCustomDylibPath(nil, undoManager: undoManager)
                        }
                        .controlSize(.small)
                        .help("Clear custom libmpv path override")
                    }
                }
            }

            if let mpvError = deps.mpvError {
                HStack(spacing: Space.xs) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(Surface.danger)
                    Text(mpvError)
                        .font(.caption)
                        .foregroundStyle(Surface.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: Space.sm) {
                Button(hasBrewMPV ? "Update mpv" : "Install mpv") {
                    deps.installOrUpdateMPV()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .task(id: deps.isBusy) {
                    let installed = await BackgroundIO.run {
                        FileManager.default.fileExists(atPath: MPVLibraryResolver.homebrewDylibPath)
                            || FileManager.default.fileExists(atPath: MPVLibraryResolver.homebrewOptDylibPath)
                    }
                    if !Task.isCancelled { hasBrewMPV = installed }
                }
                .disabled(deps.isBusy || deps.homebrewPath == nil)
                .help(
                    deps.homebrewPath != nil
                        ? (hasBrewMPV ? "Run brew upgrade mpv to update Homebrew libmpv without rebuilding the app" : "Run brew install mpv via Homebrew to enable embedded video playback")
                        : "Install Apple Silicon Homebrew (/opt/homebrew/bin/brew) or install IINA"
                )

                Button(deps.isCheckingMPVUpdate ? "Checking…" : "Check Updates") {
                    Task { await deps.checkMPVOutdated() }
                }
                .controlSize(.small)
                .disabled(deps.isBusy || deps.isCheckingMPVUpdate || deps.homebrewPath == nil)
                .help("Check brew outdated mpv for newer libmpv releases")

                Spacer()

                Button("Reload Engine") {
                    Task { await deps.reloadMPVEngine() }
                }
                .controlSize(.small)
                .disabled(deps.isBusy)
                .help("Re-probe and reload the embedded libmpv player engine immediately")
            }
        } header: {
            HStack(spacing: Space.xs) {
                Text("Embedded Video Engine (libmpv)")
                InfoPopoverButton(
                    title: "Embedded-Only libmpv Player",
                    message: "Sub Compare embeds libmpv directly inside Multi Lock-on System — it never opens external player windows or bundles static libraries. By default (Auto), it automatically reuses IINA's bundled libmpv.2.dylib if IINA is installed in /Applications, or falls back to updatable Homebrew mpv (/opt/homebrew/lib/libmpv.2.dylib)."
                )
            }
        } footer: {
            Text("Install or update Homebrew mpv anytime without rebuilding Multi Lock-on System.")
        }

        Section {
            HStack(spacing: Space.sm) {
                StatusBadge(
                    title: worker.state.badgeTitle,
                    symbol: worker.state.badgeSymbol,
                    tone: worker.state.badgeTone
                )
                Text(worker.activeExtrasSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if case .syncing = worker.state {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            VStack(alignment: .leading, spacing: Space.sm) {
                ForEach(WorkerExtra.allCases) { extra in
                    Toggle(
                        extra.title,
                        isOn: Binding(
                            get: { worker.selectedExtras.contains(extra) },
                            set: { worker.toggleExtra(extra, isEnabled: $0, undoManager: undoManager) }
                        )
                    )
                    .toggleStyle(.checkbox)
                    .disabled(deps.isBusy)
                    .help(workerExtraHelp(extra))
                }
            }
            .padding(.vertical, Space.xs)

            if let errorMessage = worker.errorMessage {
                HStack(spacing: Space.xs) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(Surface.danger)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(Surface.danger)
                    Spacer()
                    Button("Show Command Log") {
                        deps.isCommandLogExpanded = true
                    }
                    .controlSize(.mini)
                    .help("Expand the command log below to inspect the full output")
                }
            }

            HStack(spacing: Space.sm) {
                Button("Install / Update Selected Extras") {
                    Task { await worker.installOrUpdateSelectedExtras(dependencies: deps) }
                }
                .controlSize(.small)
                .disabled(deps.isBusy || deps.probes[.uv]?.isInstalled != true)
                .help("Run uv sync with the checked Python worker extras")

                Spacer()

                Button("Reset Environment…", role: .destructive) {
                    showResetWorkerConfirmation = true
                }
                .controlSize(.small)
                .disabled(deps.isBusy)
                .help("Delete the local Python virtual environment and rebuild it from scratch")
            }
            .confirmationDialog(
                "Reset Python Environment?",
                isPresented: $showResetWorkerConfirmation,
                titleVisibility: .visible
            ) {
                Button("Reset", role: .destructive) {
                    Task { await worker.resetEnvironment(dependencies: deps) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This deletes the local .venv folder and rebuilds the worker environment using uv sync.")
            }
        } header: {
            HStack(spacing: Space.xs) {
                Text("Python Worker Environment")
                InfoPopoverButton(
                    title: "Python Worker Extras",
                    message: "Each optional extra powers specific local pipeline stages:\n\n• audio (mlx-whisper): Stage 1.5 Audio Speech-to-Text\n• mlx-vlm: Stage 2 & Stage 2.5 local Apple Silicon Vision/LLM engines\n• paddle (RapidOCR): Stage 1 & Stage 2 fast local OCR\n• romanize: Stage 2.5 offline Japanese, Chinese, and Korean romanization"
                )
            }
        } footer: {
            Text("Python source updates sync automatically on launch. uv sync runs only when dependencies or selected extras change.")
        }

        Section {
            HStack(spacing: Space.sm) {
                Label(
                    "\(MemoryBudgetPolicy.formatGB(modelCache.totalMemoryGB)) Unified Memory",
                    systemImage: "memorychip"
                )
                .font(.callout.weight(.medium))
                Spacer()
                StatusBadge(
                    title: "\(MemoryBudgetPolicy.formatGB(modelCache.effectiveBudgetGB)) Budget",
                    symbol: modelCache.isAboveSafeCap ? "exclamationmark.triangle.fill" : "checkmark.shield.fill",
                    tone: modelCache.isAboveSafeCap ? .warning : .info
                )
            }

            AdaptiveOptionPicker(
                "Memory budget",
                options: MemoryBudgetMode.allCases,
                selection: Binding(
                    get: { modelCache.budgetMode },
                    set: { modelCache.setBudgetMode($0, undoManager: undoManager) }
                ),
                help: "Choose how much unified memory local MLX models may target (Safe Auto 75%, Experimental Mode, or a custom ceiling)"
            ) { mode in
                switch mode {
                case .safeAuto:
                    "Safe Auto (\(MemoryBudgetPolicy.formatGB(modelCache.safeBudgetGB)))"
                case .experimental:
                    "Experimental Mode (\(MemoryBudgetPolicy.formatGB(modelCache.experimentalBudgetGB)))"
                case .custom:
                    "Custom Allocation"
                }
            }

            if modelCache.budgetMode == .custom {
                VStack(alignment: .leading, spacing: Space.xs) {
                    LabeledContent("Custom cap") {
                        Text(MemoryBudgetPolicy.formatGB(modelCache.customBudgetGB))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $modelCache.customBudgetGB,
                        in: modelCache.customBudgetRangeGB,
                        step: 0.5
                    )
                    .help("Set a custom local model RAM ceiling between 4 GB and the Experimental cap")
                }
            }

            if modelCache.isAboveSafeCap {
                HStack(alignment: .top, spacing: Space.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Surface.warning)
                    Text("Experimental Mode runs close to macOS's Metal wired memory limit and works best with other heavy apps closed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } header: {
            HStack(spacing: Space.xs) {
                Text("Local Model RAM Budget")
                InfoPopoverButton(
                    title: "Local Model RAM Budget & Experimental Mode",
                    message: "Safe Auto reserves 75% of unified memory (24 GB on a 32 GB Mac) to prevent macOS Metal memory pressure.\n\nExperimental Mode raises the ceiling to 26 GB on 32 GB Macs (40 GB on 48 GB, 54 GB on 64 GB) so heavier quants like Qwen 3.8 27B 6-bit can run with other heavy apps closed (or after raising iogpu.wired_limit_mb via sysctl).\n\nFor Qwen 4 35B-A3B (oQ3e), enabling SSD N-gram Offload in oMLX lets it run in ~18.1 GB RAM on 32 GB Macs."
                )
            }
        } footer: {
            if let metalGB = modelCache.memorySnapshot.metalWorkingSetGB {
                Text("Metal recommended working set: \(MemoryBudgetPolicy.formatGB(metalGB)). 100% Local Offline automatically picks the top recommended model for your budget.")
            }
        }

        Section {
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack(spacing: Space.sm) {
                    Text("Model Cache Directory")
                        .font(.callout.weight(.medium))
                    InfoPopoverButton(
                        title: "External Drive & Mounted NAS Model Cache",
                        message: "Store or load downloaded MLX and Whisper models directly from an external SSD or mounted SMB/NFS NAS volume under /Volumes/…. Multi Lock-on System checks volume availability and available disk space before starting any download."
                    )
                    Spacer()
                    StatusBadge(
                        title: modelCache.volumeInfo.formattedAvailableSpace,
                        symbol: modelCache.volumeInfo.isAvailable
                            ? (modelCache.volumeInfo.isExternalOrNetwork ? "externaldrive" : "internaldrive")
                            : "exclamationmark.triangle.fill",
                        tone: modelCache.volumeInfo.isAvailable ? .info : .warning
                    )
                }

                HStack(spacing: Space.sm) {
                    Text(modelCache.rootDirectory.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(modelCache.rootDirectory.path)

                    Spacer(minLength: Space.sm)

                    Button("Choose Folder…") {
                        chooseModelCacheDirectory()
                    }
                    .controlSize(.small)
                    .disabled(deps.isBusy)
                    .help("Choose a local, external drive, or mounted NAS folder for storing downloaded MLX/Whisper models")

                    if modelCache.isUsingCustomRootDirectory {
                        Button("Reset to Default") {
                            modelCache.setCustomRootDirectory(nil, undoManager: undoManager)
                        }
                        .controlSize(.small)
                        .disabled(deps.isBusy)
                        .help("Restore the default Application Support models folder")
                    }
                }
            }
            .padding(.vertical, Space.xs)

            HStack(spacing: Space.sm) {
                Text("Add a Hugging Face repo ID or link an existing local folder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                InfoPopoverButton(
                    title: "Custom Local Models",
                    message: "Enter any Hugging Face repository ID in org/repo-name format (for example mlx-community/Qwen4-35B-A3B-oQ4e-mtp) to download it into your Model Cache Directory.\n\nOr click Locate Local Folder… to link a directory already on disk containing config.json and .safetensors weights—verified in place with zero copying."
                )
                Button("Add Custom Model…") {
                    showAddCustomModelSheet = true
                }
                .controlSize(.small)
                .help("Add a Hugging Face repository ID or link an existing local model directory")
            }
            .sheet(isPresented: $showAddCustomModelSheet) {
                AddCustomModelSheet { _ in }
            }
            .confirmationDialog(
                modelPendingDeletion.map {
                    $0.linkedLocalPath != nil ? "Unlink \($0.displayName)?" : "Delete \($0.displayName)?"
                } ?? "Delete Model Cache?",
                isPresented: Binding(
                    get: { modelPendingDeletion != nil },
                    set: { if !$0 { modelPendingDeletion = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button(modelPendingDeletion?.linkedLocalPath != nil ? "Unlink" : "Delete", role: .destructive) {
                    if let spec = modelPendingDeletion {
                        updateCache(spec, delete: true)
                    }
                    modelPendingDeletion = nil
                }
                Button("Cancel", role: .cancel) {
                    modelPendingDeletion = nil
                }
            } message: {
                Text(
                    modelPendingDeletion?.linkedLocalPath != nil
                        ? "This removes the link from Multi Lock-on System without deleting your files on disk."
                        : "You can download it again later."
                )
            }

            ForEach(modelCache.statuses) { item in
                LocalModelCacheRow(
                    status: item,
                    fitRating: modelCache.fitRating(for: item.spec),
                    message: cacheErrors[item.spec.id] ?? modelCache.modelMessages[item.spec.id],
                    isDownloadingThis: modelCache.downloadingModelID == item.spec.id,
                    isAnyCommandRunning: deps.isBusy || cacheTask != nil,
                    onDownload: {
                        Task {
                            await modelCache.download(
                                spec: item.spec,
                                dependencies: deps,
                                workerSync: worker
                            )
                        }
                    },
                    onStop: { deps.stopActiveCommand() },
                    onVerify: { updateCache(item.spec, delete: false) },
                    onRequestDelete: { modelPendingDeletion = item.spec }
                )
            }
        } header: {
            HStack {
                Text("Local Model Cache")
                Spacer()
                if modelCache.totalCachedBytes > 0 {
                    Text(ModelCacheScanner.formatByteCount(modelCache.totalCachedBytes))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("Newest model families only (Kotoba Whisper v2.2, Anime Whisper, Qwen3-ASR, Haas-ja MLX, MOSS Diarize, PaddleOCR-VL 1.8, Gemma 4, Qwen 3.8, Qwen 4). Linked folders are verified in place without copying.")
        }

        Section {
            LabeledContent("Job Cache Usage") {
                Text(ModelCacheScanner.formatByteCount(totalCacheBytes))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .task(id: model.cacheRevision) {
                await model.waitForCacheWrites()
                guard !Task.isCancelled else { return }
                let cache = model.stageCache
                let bytes = await BackgroundIO.run { cache.totalJobsCacheSizeBytes() }
                if !Task.isCancelled { totalCacheBytes = bytes }
            }
            .onDisappear {
                purgeTask?.cancel()
                purgeTask = nil
                cacheTask?.cancel()
                cacheTask = nil
            }
            HStack(spacing: Space.sm) {
                Button("Purge Heavy Cache (Keep Final Subtitles)") {
                    guard purgeTask == nil else { return }
                    let cache = model.stageCache
                    purgeTask = Task { [model] in
                        _ = await BackgroundIO.run { cache.purgeAllHeavyCaches() }
                        model.cacheRevision &+= 1
                        if !Task.isCancelled { purgeTask = nil }
                    }
                }
                .controlSize(.small)
                .disabled(totalCacheBytes == 0 || purgeTask != nil)
                .help("Delete stage15 audio.wav, raw stage1 crop PNGs, contact sheets, and temp demuxed streams while keeping manifests, SwiftData cues, and exported subtitles")
                Spacer()
            }
            HStack(spacing: Space.xs) {
                Toggle(
                    "Auto-purge heavy cache after export",
                    isOn: Binding(
                        get: { model.autoPurgeHeavyCacheAfterExport },
                        set: { model.autoPurgeHeavyCacheAfterExport = $0 }
                    )
                )
                .help("Automatically remove large temporary WAV and PNG crops once .srt / .ass files are exported")
                InfoPopoverButton(
                    title: "Auto-Purge Heavy Cache",
                    message: "Off by default so you can re-inspect crops and cue audio clips anytime. Enable this to automatically delete stage15/audio.wav, raw stage1/crops PNGs, contact sheets, and extracted bitmap tracks immediately after a successful subtitle export."
                )
            }
        } header: {
            Text("Job Cache Storage")
        } footer: {
            Text("Purging heavy cache reclaims disk space under jobs/ while preserving your extracted subtitle cues, manifests, and exported .srt / .ass files.")
        }

        Section {
            FullRowDisclosure(
                "Hide Command Log",
                collapsedTitle: "Show Command Log",
                help: "Click anywhere on this row to show or hide live command output",
                isExpanded: $deps.isCommandLogExpanded
            ) {
                WorkerCommandLog()
            }
        } header: {
            Text("Command Log")
        }
        .id("dependencies-bottom")
    }

    private func updateCache(_ spec: LocalModelSpec, delete: Bool) {
        let manager = model.modelCache
        guard cacheTask == nil, manager.allModelSpecs.contains(spec) else { return }
        let root = manager.rootDirectory
        let catalog = manager.allModelSpecs
        cacheErrors[spec.id] = nil
        cacheTask = Task {
            defer { if !Task.isCancelled { cacheTask = nil } }
            do {
                let snapshot = try await BackgroundIO.run {
                    try Task.checkCancellation()
                    if delete && spec.linkedLocalPath == nil {
                        let directory = root.appending(path: spec.directoryName, directoryHint: .isDirectory)
                        guard !spec.directoryName.isEmpty, ![".", ".."].contains(spec.directoryName),
                              directory.standardizedFileURL.deletingLastPathComponent().path == root.standardizedFileURL.path
                        else { throw CocoaError(.fileWriteInvalidFileName) }
                        if FileManager.default.fileExists(atPath: directory.path) {
                            try FileManager.default.removeItem(at: directory)
                        }
                    }
                    let specs = delete && spec.linkedLocalPath != nil ? catalog.filter { $0 != spec } : catalog
                    return ModelCacheScanner.Snapshot(root: root, models: delete ? specs : [spec])
                }
                guard !Task.isCancelled, manager.rootDirectory == root, manager.allModelSpecs == catalog else { return }
                // Reuse the manager's messages, persistence and unlink behavior with pre-scanned values.
                ModelCacheScanner.withPreparedScan(snapshot) {
                    if delete && spec.linkedLocalPath != nil {
                        manager.removeCustomModel(id: spec.id)
                    } else {
                        if delete { manager.refresh() }
                        manager.verify(spec: spec)
                    }
                }
            } catch {
                if !Task.isCancelled { cacheErrors[spec.id] = error.localizedDescription }
            }
        }
    }

    private func workerExtraHelp(_ extra: WorkerExtra) -> String {
        switch extra {
        case .audio: "Install mlx-whisper for Stage 1.5 local Audio Speech-to-Text"
        case .mlxVLM: "Install mlx-vlm for Stage 2 & Stage 2.5 local Apple Silicon Vision LLMs"
        case .paddle: "Install RapidOCR for Stage 1 and Stage 2 local PaddleOCR"
        case .romanize: "Install deterministic local Japanese, Chinese, and Korean romanizers"
        }
    }

    private func locateMPVDylib() {
        let panel = NSOpenPanel()
        panel.title = "Locate libmpv.2.dylib"
        panel.message = "Choose a local libmpv.2.dylib dynamic library for embedded playback."
        panel.prompt = "Locate"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/lib")
        if panel.runModal() == .OK, let url = panel.url {
            model.dependencies.setMPVCustomDylibPath(url.path, undoManager: undoManager)
        }
    }

    private func locateBinary(for tool: DependencyTool) {
        let panel = NSOpenPanel()
        panel.title = "Locate \(tool.displayName)"
        panel.message = "Choose the \(tool.binaryName) executable to use."
        panel.prompt = "Locate"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if panel.runModal() == .OK, let url = panel.url {
            model.dependencies.setCustomPath(url.path, for: tool, undoManager: undoManager)
        }
    }

    private func chooseModelCacheDirectory() {
        let panel = NSOpenPanel()
        panel.title = "Choose Model Cache Folder"
        panel.message = "Select a local folder, external drive, or mounted NAS volume for local MLX and Whisper models."
        panel.prompt = "Use Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            model.modelCache.setCustomRootDirectory(url, undoManager: undoManager)
        }
    }
}

private struct AddCustomModelSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.undoManager) private var undoManager

    @State private var role: LocalModelKind = .visionLLM
    @State private var repoID: String = ""
    @State private var estimatedRAMGB: Double = 0
    @State private var estimatedStorageGB: Double = 0
    @State private var errorMessage: String?

    let onAdded: (LocalModelSpec) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.lg) {
            Text("Add Custom Local Model")
                .font(.headline)

            Form {
                AdaptiveOptionPicker(
                    "Model role",
                    options: LocalModelKind.allCases,
                    selection: $role,
                    help: "Choose whether this model is used for Vision OCR or Audio STT"
                ) { $0.rawValue }

                Section("Option 1 — Hugging Face Repository") {
                    TextField(
                        "Repo ID",
                        text: $repoID,
                        prompt: Text("mlx-community/Qwen4-35B-A3B-oQ4e-mtp")
                    )
                    .font(.callout.monospaced())
                    .help("Enter a Hugging Face repository ID in org/repo-name format")

                    Stepper(value: $estimatedRAMGB, in: 0...128, step: 1) {
                        LabeledContent("Estimated peak RAM") {
                            Text(estimatedRAMGB > 0 ? MemoryBudgetPolicy.formatGB(estimatedRAMGB) : "Unknown")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .help("Optional estimated peak RAM used to compute fit badges against your budget")

                    Stepper(value: $estimatedStorageGB, in: 0...128, step: 1) {
                        LabeledContent("Estimated storage") {
                            Text(estimatedStorageGB > 0 ? MemoryBudgetPolicy.formatGB(estimatedStorageGB) : "Auto on download")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                    .help("Optional disk space estimate used for pre-download free-space checks")

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(Surface.danger)
                    }
                }

                Section("Option 2 — Already on Disk") {
                    HStack {
                        Text("Link a local folder containing config.json and weights without copying.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Locate Local Folder…") {
                            chooseLocalFolder()
                        }
                        .help("Select a downloaded model directory to verify in place")
                    }
                }
            }
            .formStyle(.grouped)
            .fitsContent()

            HStack {
                Button("Cancel", role: .cancel) {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .help("Close without adding a custom model")

                Spacer()

                Button("Add Repository") {
                    addHuggingFaceRepo()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(repoID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Add this Hugging Face repository to Local Model Cache and engine pickers")
            }
        }
        .padding(Space.margin)
        .frame(width: LayoutMetric.sheetRegular)
        .noInitialFocus()
    }

    private func addHuggingFaceRepo() {
        let trimmed = repoID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("/"), !trimmed.hasPrefix("/"), !trimmed.hasSuffix("/") else {
            errorMessage = "Enter a valid Hugging Face ID in org/repo-name format."
            return
        }
        if let spec = model.modelCache.addCustomHuggingFaceModel(
            repoID: trimmed,
            kind: role,
            peakRAMGB: estimatedRAMGB,
            estimatedStorageGB: estimatedStorageGB,
            undoManager: undoManager
        ) {
            onAdded(spec)
            dismiss()
        }
    }

    private func chooseLocalFolder() {
        let panel = NSOpenPanel()
        panel.title = "Locate Local Model Folder"
        panel.message = "Choose a directory containing config.json and model weight files."
        panel.prompt = "Link Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            let spec = model.modelCache.addCustomLocalFolder(
                url: url,
                kind: role,
                peakRAMGB: estimatedRAMGB,
                undoManager: undoManager
            )
            onAdded(spec)
            dismiss()
        }
    }
}

private struct DependencyToolRow: View {
    let tool: DependencyTool
    let probe: DependencyProbeResult
    let errorMessage: String?
    let isRunningThisTool: Bool
    let isAnyCommandRunning: Bool
    let onAction: (DependencyAction) -> Void
    let onLocate: () -> Void
    let onClearOverride: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .center, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.sm) {
                        Text(tool.displayName)
                            .font(.headline)
                        if probe.isInstalled {
                            StatusBadge(
                                title: probe.version.map { "Ready · \($0)" } ?? "Ready",
                                symbol: "checkmark.circle.fill",
                                tone: .ready
                            )
                            Text(probe.source.rawValue)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            StatusBadge(
                                title: tool.isOptional ? "Optional (ffmpeg fallback)" : "Not Installed",
                                symbol: tool.isOptional ? "info.circle" : "exclamationmark.triangle.fill",
                                tone: tool.isOptional ? .neutral : .warning
                            )
                        }
                        if tool == .mkvmerge {
                            InfoPopoverButton(
                                title: "MKVToolNix (mkvmerge)",
                                message: "Enables fast, lossless, non-destructive MKV subtitle & .ttf/.otf/.ttc font muxing directly from Export (⌘E), preserving all original streams, chapters, and Matroska track flags.\n\nOptional: when not installed, Multi Lock-on System automatically falls back to ffmpeg -c copy."
                            )
                        }
                    }

                    if let path = probe.executablePath {
                        Text(path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(path)
                    } else {
                        Text("Not found in /opt/homebrew/bin, PATH, or Application Support")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: Space.sm)

                if isRunningThisTool {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    if probe.isInstalled {
                        Menu {
                            Button("Update") { onAction(.update) }
                            Button("Reinstall") { onAction(.reinstall) }
                            if let onClearOverride {
                                Divider()
                                Button("Clear Custom Path", action: onClearOverride)
                            }
                        } label: {
                            Text("Update")
                        } primaryAction: {
                            onAction(.update)
                        }
                        .controlSize(.small)
                        .disabled(isAnyCommandRunning)
                        .help("Update or reinstall \(tool.displayName)")
                        .accessibilityLabel("Update \(tool.displayName)")
                    } else {
                        Button(tool == .mkvmerge ? "Install mkvtoolnix" : "Install") {
                            onAction(.install)
                        }
                        .controlSize(.small)
                        .disabled(isAnyCommandRunning)
                        .help(tool == .mkvmerge ? "Install mkvtoolnix (mkvmerge) via Homebrew" : "Install \(tool.displayName) automatically")
                        .accessibilityLabel("Install \(tool.displayName)")
                    }

                    Button("Locate…", action: onLocate)
                        .controlSize(.small)
                        .disabled(isAnyCommandRunning)
                        .help("Choose a custom \(tool.binaryName) executable path")
                        .accessibilityLabel("Locate \(tool.displayName)")
                }
            }

            if let errorMessage {
                HStack(spacing: Space.xs) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .foregroundStyle(Surface.danger)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(Surface.danger)
                    Spacer()
                    Button("Retry") {
                        onAction(probe.isInstalled ? .update : .install)
                    }
                    .controlSize(.mini)
                    .help("Retry installing or updating \(tool.displayName)")
                }
            }
        }
        .padding(.vertical, Space.xs)
    }
}

private struct LocalModelCacheRow: View {
    let status: LocalModelStatus
    let fitRating: ModelFitRating
    let message: String?
    let isDownloadingThis: Bool
    @Environment(AppModel.self) private var model
    let isAnyCommandRunning: Bool
    let onDownload: () -> Void
    let onStop: () -> Void
    let onVerify: () -> Void
    let onRequestDelete: () -> Void

    private var presenceTone: StatusTone {
        switch status.presence {
        case .verified: .ready
        case .incomplete: .warning
        case .notDownloaded: .neutral
        }
    }

    private var presenceSymbol: String {
        switch status.presence {
        case .verified: "checkmark.circle.fill"
        case .incomplete: "exclamationmark.triangle.fill"
        case .notDownloaded: "arrow.down.circle"
        }
    }

    private var fitTone: StatusTone {
        switch fitRating {
        case .recommended: .info
        case .fitsBudget: .ready
        case .tightFit: .warning
        case .exceedsBudget: .error
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(alignment: .center, spacing: Space.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: Space.xs) {
                        Text(status.spec.displayName)
                            .font(.headline)
                            .lineLimit(1)
                        StatusBadge(
                            title: fitRating.rawValue,
                            symbol: fitRating.symbol,
                            tone: fitTone
                        )
                        if status.spec.kind == .audioSTT {
                            let caps = ASRModelCapabilities.resolve(forModelID: status.spec.repoID)
                            if !caps.uiWarningSummary.isEmpty {
                                InfoPopoverButton(
                                    title: caps.uiWarningTitle,
                                    message: caps.uiGuardrailDetails
                                )
                            }
                        }
                    }

                    HStack(spacing: Space.sm) {
                        StatusBadge(
                            title: status.presence == .verified ? status.formattedSize : status.presence.rawValue,
                            symbol: presenceSymbol,
                            tone: presenceTone
                        )
                        let sizingSummary = status.spec.ramAndStorageSummary(
                            actualDiskBytes: status.presence == .verified ? status.sizeBytes : nil
                        )
                        if !sizingSummary.isEmpty {
                            Text(sizingSummary)
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Text(status.spec.linkedLocalPath ?? status.spec.repoID)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(status.spec.note.isEmpty ? status.spec.repoID : "\(status.spec.repoID) — \(status.spec.note)")
                }

                Spacer(minLength: Space.sm)

                if isDownloadingThis {
                    let downloadProgress = model.modelCache.downloadProgress
                    ProgressView(value: downloadProgress)
                        .frame(width: Space.section * 2)
                    Text("\(Int(downloadProgress * 100))%")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button("Stop", action: onStop)
                        .controlSize(.small)
                        .help("Stop downloading \(status.spec.displayName)")
                } else {
                    switch status.presence {
                    case .notDownloaded:
                        if status.spec.linkedLocalPath != nil {
                            Button("Verify", action: onVerify)
                                .controlSize(.small)
                                .help("Re-check the linked model folder on disk")
                            Button("Unlink", role: .destructive, action: onRequestDelete)
                                .controlSize(.small)
                                .help("Unlink this folder without deleting files on disk")
                        } else {
                            Button("Download", action: onDownload)
                                .controlSize(.small)
                                .disabled(isAnyCommandRunning)
                                .help("Download \(status.spec.repoID) into Application Support")
                                .accessibilityLabel("Download \(status.spec.displayName)")
                        }
                    case .incomplete:
                        if status.spec.linkedLocalPath == nil {
                            Button("Redownload", action: onDownload)
                                .controlSize(.small)
                                .disabled(isAnyCommandRunning)
                                .help("Redownload missing or partial files for \(status.spec.displayName)")
                        } else {
                            Button("Verify", action: onVerify)
                                .controlSize(.small)
                                .help("Re-check config.json and weights in the linked folder")
                        }
                        Button(status.spec.linkedLocalPath != nil ? "Unlink" : "Delete", role: .destructive, action: onRequestDelete)
                            .controlSize(.small)
                            .disabled(isAnyCommandRunning)
                            .help(status.spec.linkedLocalPath != nil ? "Remove this folder link" : "Delete cached files for \(status.spec.displayName)")
                            .accessibilityLabel("Delete \(status.spec.displayName)")
                    case .verified:
                        Button("Verify", action: onVerify)
                            .controlSize(.small)
                            .disabled(isAnyCommandRunning)
                            .help("Verify config.json and weight files for \(status.spec.displayName)")
                            .accessibilityLabel("Verify \(status.spec.displayName)")
                        Button(status.spec.linkedLocalPath != nil ? "Unlink" : "Delete", role: .destructive, action: onRequestDelete)
                            .controlSize(.small)
                            .disabled(isAnyCommandRunning)
                            .help(status.spec.linkedLocalPath != nil ? "Remove this folder link without deleting files" : "Delete cached files for \(status.spec.displayName)")
                            .accessibilityLabel("Delete \(status.spec.displayName)")
                    }
                }
            }

            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(status.presence == .incomplete ? Surface.warning : .secondary)
            }
        }
        .padding(.vertical, Space.xs)
    }
}

private struct WorkerCommandLog: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let deps = model.dependencies
        let lines = deps.commandLog.suffix(1000)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.xs) {
                if lines.isEmpty {
                    Text("No commands run yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(lines.indices, id: \.self) { i in
                        Text(verbatim: lines[i])
                    }
                }
            }
            .font(.caption.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Space.sm)
        }
        .frame(height: LayoutMetric.logViewerHeight)
        .background(Surface.logBackground, in: RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .strokeBorder(Surface.hairline, lineWidth: 1)
        )

        HStack {
            Button("Re-check Tools") {
                Task { await deps.probeAll() }
            }
            .controlSize(.small)
            .disabled(deps.isBusy)
            .help("Re-probe uv, ffmpeg, and ffprobe versions now")

            Spacer()

            Button("Clear Log") {
                deps.clearLog()
            }
            .controlSize(.small)
            .disabled(deps.commandLog.isEmpty)
            .help("Clear all lines from the command log")
        }
    }
}
