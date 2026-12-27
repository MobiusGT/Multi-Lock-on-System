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
    @State private var cacheTask: Task<Void, Never>?
    @State private var purgeTask: Task<Void, Never>?
    @State private var cacheErrors: [String: String] = [:]
    @State private var showsOverBudgetModels = false
    @State private var collapsedRoles: Set<LocalModelRole> = []
    static let overBudgetModelsID = "over-budget-models"
    static let sectionIDs = Set(
        LocalModelRole.allCases.map(\.sectionID)
            + KaraokeModelStep.allCases.map(\.sectionID)
            + [WiredLimitPanel.id]
    )

    var body: some View {
        @Bindable var deps = model.dependencies
        @Bindable var modelCache = model.modelCache
        let worker = model.workerSync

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
                    .sheetCanvas()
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
        }

        Section {
            DisclosureGroup {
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
                Text("Checks /opt/homebrew/bin, ~/.local/bin, /usr/local/bin, PATH, and Application Support automatically.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } label: {
                Text("External Tools")
            }
        }

        Section {
            DisclosureGroup {
                HStack(spacing: Space.sm) {
                    StatusBadge(
                        title: worker.state.badgeTitle,
                        symbol: worker.state.badgeSymbol,
                        tone: worker.state.badgeTone
                    )
                    Text(worker.activeExtrasSummary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if case .syncing = worker.state {
                        ProgressView()
                            .controlSize(.small)
                    }
                }

                VStack(alignment: .leading, spacing: Space.sm) {
                    ForEach(WorkerExtra.allCases) { extra in
                        HStack(spacing: Space.sm) {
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
                            if extra == .mastering {
                                Spacer(minLength: Space.xs)
                                masteringBadge
                            } else if extra == .mlxLM {
                                Spacer(minLength: Space.xs)
                                textLLMControls
                            }
                        }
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
                Text("Python source updates sync automatically on launch. uv sync runs only when dependencies or selected extras change.")
                .font(.caption)
                .foregroundStyle(.secondary)
            } label: {
                HStack(spacing: Space.xs) {
                    Text("Python Worker Environment")
                    InfoPopoverButton(
                        title: "Python Worker Extras",
                        message: "Each optional extra powers specific local pipeline stages:\n\n• audio (mlx-whisper + mlx-audio): Stage 1.5 Audio Speech-to-Text on the GPU with Whisper, Anime Whisper, Qwen3-ASR and MOSS\n• audio-hf and audio-haas: Transformers and Haas transcription\n• diarization: WavLM speaker matching across chunks. Download WavLM Base Plus SV below.\n• mlx-vlm: Stage 2 local Apple Silicon Vision engines\n• mlx-lm: Stage 2.5 and Stage 3.5 Local LLM translation, polish and QA\n• paddle (RapidOCR): Stage 2 fast local OCR\n• romanize: Stage 2.5 offline Japanese, Chinese, and Korean romanization\n• mastering (FontCollector + VideoTimestamps): Export font collection, ASS hygiene checks and frame-boundary timing snap"
                    )
                }
            }
        }

        Section {
            DisclosureGroup {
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

                if modelCache.budgetMode == .experimental {
                    WiredLimitPanel()
                } else if modelCache.isAboveSafeCap {
                    HStack(alignment: .top, spacing: Space.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Surface.warning)
                        Text("This budget is close to macOS's Metal wired memory limit and works best with other heavy apps closed.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let metalGB = modelCache.memorySnapshot.metalWorkingSetGB {
                    Text("Metal recommended working set: \(MemoryBudgetPolicy.formatGB(metalGB)). 100% Local Offline automatically picks the top recommended model for your budget.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } label: {
                HStack(spacing: Space.xs) {
                    Text("Local Model RAM Budget")
                    InfoPopoverButton(
                        title: "Local Model RAM Budget & Experimental Mode",
                        message: "Safe Auto reserves 75% of unified memory (24 GB on a 32 GB Mac) to prevent macOS Metal memory pressure.\n\nExperimental Mode raises the ceiling to 26 GB on 32 GB Macs (40 GB on 48 GB, 54 GB on 64 GB) so models that need more memory can run with other heavy apps closed. While a job runs with a model over the safe budget, Multi Lock-on System raises the GPU wired cap of macOS (iogpu.wired_limit_mb) after one administrator prompt, and sets it back when the job ends.\n\nFor Qwen 4 35B-A3B (oQ3e), enabling SSD N-gram Offload in oMLX lets it run in ~18.1 GB RAM on 32 GB Macs."
                    )
                }
            }
        }

        let sections = LocalModelSections(modelCache.statuses, budgetGB: modelCache.effectiveBudgetGB)
        ForEach(sections.groups) { group in
            Section {
                DisclosureGroup(isExpanded: Binding(
                    get: { !collapsedRoles.contains(group.role) },
                    set: { if $0 { collapsedRoles.remove(group.role) } else { collapsedRoles.insert(group.role) } }
                )) {
                    if group.role == .karaokeAndVocalAudio {
                        ForEach(group.karaokeSubgroups) { subgroup in
                            VStack(alignment: .leading, spacing: Space.xs) {
                                HStack(spacing: Space.sm) {
                                    Text(subgroup.step.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(subgroup.downloadedCount) of \(subgroup.models.count) downloaded")
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                Text(subgroup.step.subtitle)
                                    .font(.caption)
                                    .foregroundStyle(Surface.quietText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.top, Space.xs)
                            .id(subgroup.step.sectionID)

                            ForEach(subgroup.models) { modelRow($0) }
                        }
                    } else {
                        ForEach(group.models) { modelRow($0) }
                    }
                    if let footer = footer(for: group.role) {
                        Text(footer).font(.caption).foregroundStyle(.secondary)
                    }
                } label: {
                    HStack {
                        Text(group.role.rawValue)
                        Spacer()
                        Text("\(group.downloadedCount) of \(group.models.count) downloaded")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
                .id(group.role.sectionID)
                .onChange(of: model.settingsScrollTarget) { _, target in
                    let matchesKaraokeStep = group.role == .karaokeAndVocalAudio
                        && KaraokeModelStep.allCases.contains { $0.sectionID == target }
                    if target == group.role.sectionID || matchesKaraokeStep || group.models.contains(where: { $0.id == target }) {
                        collapsedRoles.remove(group.role)
                    }
                }
            }
        }

        if !sections.overBudget.isEmpty {
            Section {
                FullRowDisclosure(
                    sections.overBudgetTitle,
                    help: "Show or hide the models that need more memory than your budget",
                    isExpanded: $showsOverBudgetModels
                ) {
                    Text(overBudgetNote)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .onChange(of: model.settingsScrollTarget, initial: true) {
                    // A jump to one of its rows opens the list, and a jump to the list itself closes it.
                    if model.settingsScrollTarget == Self.overBudgetModelsID { showsOverBudgetModels = false }
                    if sections.overBudget.contains(where: { $0.id == model.settingsScrollTarget }) { showsOverBudgetModels = true }
                }
                if showsOverBudgetModels {
                    ForEach(sections.overBudget) { modelRow($0) }
                } else if let onDisk = sections.overBudgetOnDisk {
                    // Models from before a smaller budget stay easy to find and delete.
                    StatusBadge(title: onDisk, symbol: "internaldrive", tone: .warning)
                        .help("Open this list to verify or delete them")
                }
            }
            .id(Self.overBudgetModelsID)
        }

        Section {
            DisclosureGroup {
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
                            try? await model.packetIndexCache?.clearAll()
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
                Text("Purging heavy cache reclaims disk space under jobs/ while preserving your extracted subtitle cues, manifests, and exported .srt / .ass files.")
                .font(.caption)
                .foregroundStyle(.secondary)
            } label: {
                Text("Job Cache Storage")
            }
        }

        Section {
            DisclosureGroup(isExpanded: $deps.isCommandLogExpanded) {
                WorkerCommandLog()
            } label: {
                Text("Command Log")
            }
        }
        .id("dependencies-bottom")
    }

    private func modelRow(_ item: LocalModelStatus) -> some View {
        let modelCache = model.modelCache, deps = model.dependencies
        return LocalModelCacheRow(
            status: item,
            fitRating: modelCache.fitRating(for: item.spec),
            message: cacheErrors[item.spec.id] ?? modelCache.modelMessages[item.spec.id],
            isDownloadingThis: modelCache.downloadingModelID == item.spec.id,
            isAnyCommandRunning: deps.isBusy || cacheTask != nil,
            onDownload: {
                Task { await modelCache.download(spec: item.spec, dependencies: deps, workerSync: model.workerSync) }
            },
            onStop: { deps.stopActiveCommand() },
            onVerify: { updateCache(item.spec, delete: false) },
            onRequestDelete: { modelPendingDeletion = item.spec }
        )
    }

    private func footer(for role: LocalModelRole) -> String? {
        switch role {
        case .speechToText: nil
        case .karaokeAndVocalAudio: "Used by the Karaoke Pipeline and 30-Second Vocal Separation Shootout. SubRoformer runs natively in Swift Core ML (zero Python deps); MLX separators and aligners run locally via mlx-audio."
        case .visionOCR: "Qwen reads small, dense subtitles more reliably than Gemma 4. Models with Vision + Text also work as a Local LLM."
        case .textAndTranslation: "Made for Japanese to English anime dialogue. They also read images, for Vision OCR and Raw JP Sign OCR."
        }
    }

    private var overBudgetNote: String {
        let cache = model.modelCache
        let most = MemoryBudgetPolicy.formatGB(cache.experimentalBudgetGB)
        return cache.budgetMode == .experimental
            ? "These need more than the \(most) that Experimental Mode allows on this Mac."
            : "To run one, turn on Experimental Mode (up to \(most)) above. The largest need a Mac with more memory."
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

    /// Same `EngineReadinessContext.mastering()` check the Export sheet uses, so Ready is never shown early.
    private var masteringBadge: some View {
        let check = model.masteringReadiness
        return StatusBadge(title: check.status.badgeTitle, symbol: check.status.symbol, tone: check.status.tone)
            .help(check.status.isReady
                ? "FontCollector and VideoTimestamps are installed in the worker environment"
                : check.detail.isEmpty ? "Install the Mastering Tools extra, then verify the worker" : check.detail)
    }

    /// Same check Stage 2.5 readiness uses, plus a one-click install of this extra with the other checked ones.
    @ViewBuilder
    private var textLLMControls: some View {
        let title = WorkerExtra.mlxLM.title
        let check = model.engines.readinessContext(model.modelCache).textLLM()
        StatusBadge(title: check.status.badgeTitle, symbol: check.status.symbol, tone: check.status.tone)
            .help(check.status.isReady ? "\(title) is installed in the worker environment" : check.detail)
        if !check.status.isReady {
            Button("Install") {
                model.workerSync.toggleExtra(.mlxLM, isEnabled: true, undoManager: undoManager)
                Task { await model.workerSync.installOrUpdateSelectedExtras(dependencies: model.dependencies) }
            }
            .controlSize(.small)
            .disabled(model.dependencies.isBusy || model.dependencies.probes[.uv]?.isInstalled != true)
            .help("Install \(title) together with the other checked extras")
            .accessibilityLabel("Install \(title)")
        }
    }

    private func workerExtraHelp(_ extra: WorkerExtra) -> String {
        switch extra {
        case .audioHF: "Install Transformers, PyTorch and Accelerate for Kotoba Whisper"
        case .audioHaas: "Install haas-mlx for local Haas transcription with Python 3.12 or later"
        case .diarization: "Install PyTorch and Transformers, then download WavLM Base Plus SV in Local Model Cache"
        case .audio: "Install mlx-whisper and mlx-audio for Stage 1.5 with Whisper, Anime Whisper, Qwen3-ASR and MOSS on the GPU"
        case .mlxVLM: "Install mlx-vlm for Stage 2 local Apple Silicon Vision LLMs"
        case .mlxLM: "Install mlx-lm for local translation, polish and QA in Stage 2.5 and Stage 3.5"
        case .paddle: "Install RapidOCR with bundled weights for Stage 2 local PaddleOCR"
        case .mastering: "Install FontCollector and VideoTimestamps for Export font collection, ASS hygiene checks and frame-boundary timing snap"
        case .romanize: "Install deterministic local Japanese, Chinese, and Korean romanizers"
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
                    options: [.audioSTT, .visionLLM],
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
                    WrappingRow(spacing: Space.sm) {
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
                        Text("Not found in the folders listed below")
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
                    // Wraps instead of cutting the name: the end tells 5-bit and 6-bit builds apart.
                    WrappingRow(spacing: Space.xs) {
                        Text(status.spec.displayName)
                            .font(.headline)
                        if status.spec.kind != .speakerStitching {
                            StatusBadge(title: fitRating.rawValue, symbol: fitRating.symbol, tone: fitTone)
                        }
                        if status.spec.isVisionAndText {
                            StatusBadge(title: "Vision + Text", symbol: "text.below.photo", tone: .neutral)
                                .help("Reads subtitles and Japanese signs, and also translates and checks text as a Local LLM")
                        }
                        if let runtime = status.spec.runtimeTag, !runtime.isEmpty {
                            StatusBadge(
                                title: runtime,
                                symbol: status.spec.isCoreMLPackage ? "cpu.fill" : "sparkles",
                                tone: status.spec.isCoreMLPackage ? .ready : .info
                            )
                            .help(status.spec.isCoreMLPackage
                                ? "Runs natively via Apple Core ML with zero Python dependencies"
                                : "Runs locally on Apple Silicon via MLX")
                        }
                        if let license = status.spec.licenseTag, !license.isEmpty {
                            let isNonCommercial = license.localizedCaseInsensitiveContains("NC")
                            StatusBadge(
                                title: license,
                                symbol: isNonCommercial ? "exclamationmark.shield" : "doc.text",
                                tone: isNonCommercial ? .warning : .neutral
                            )
                            .help("Upstream model license: \(license)")
                        }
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
                        // A model without this badge has only its Download button, so the ones on disk stand out.
                        if status.presence != .notDownloaded {
                            StatusBadge(
                                title: status.presence == .verified ? status.formattedSize : status.presence.rawValue,
                                symbol: presenceSymbol,
                                tone: presenceTone
                            )
                        }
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

                    if status.spec.kind == .speakerStitching {
                        let check = model.engines.readinessContext(model.modelCache).speakerStitching()
                        StatusBadge(title: check.status.badgeTitle, symbol: check.status.symbol, tone: check.status.tone)
                            .help(check.detail.isEmpty ? status.spec.note : check.detail)
                    }

                    Text(status.spec.linkedLocalPath ?? status.spec.repoID)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .help(status.spec.note.isEmpty ? status.spec.repoID : "\(status.spec.repoID) — \(status.spec.note)")

                    if let limitation = status.spec.limitation {
                        Text(limitation)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let datasetNotice = status.spec.datasetNotice, !datasetNotice.isEmpty {
                        HStack(alignment: .top, spacing: Space.xs) {
                            Image(systemName: "info.circle")
                                .font(.caption)
                                .foregroundStyle(Surface.warning)
                            Text(datasetNotice)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                Spacer(minLength: Space.sm)

                if isDownloadingThis {
                    let progress = model.modelCache.downloadProgress
                    VStack(alignment: .trailing, spacing: 2) {
                        HStack(spacing: Space.sm) {
                            // The value-less bar animates while the worker still reads file sizes.
                            Group {
                                if let fraction = progress.fraction {
                                    ProgressView(value: fraction)
                                } else {
                                    ProgressView().progressViewStyle(.linear)
                                }
                            }
                            .frame(width: Space.section * 2)
                            .accessibilityLabel("Downloading \(status.spec.displayName)")
                            if let percent = progress.percentText { Text(percent) }
                        }
                        Text(progress.bytesText ?? "Checking files…")
                    }
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize()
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
