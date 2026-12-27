import Foundation
import MultiLockOnSystemKit
import Observation

/// Manages local Whisper and MLX VLM model cache scanning, RAM budget preferences,
/// custom user models (Hugging Face repos & in-place linked local folders),
/// verification, downloading, and deletion.
@Observable
final class ModelCacheManager {
    @ObservationIgnored weak var activityCenter: ActivityCenter?
    private static let budgetModeKey = "models.memoryBudgetMode"
    private static let customBudgetKey = "models.customBudgetGB"
    private static let customModelsKey = "models.customSpecs"
    private static let customRootDirKey = "models.customRootDirectory"

    let memorySnapshot: SystemMemorySnapshot
    @ObservationIgnored private let wiredLimitAtLaunchMB = MetalWiredLimitPlanner.currentLimitMB() ?? 0

    var budgetMode: MemoryBudgetMode {
        didSet {
            if !Store.isOverridden {
                UserDefaults.standard.set(budgetMode.rawValue, forKey: Self.budgetModeKey)
            }
            onBudgetChanged?()
        }
    }

    var customBudgetGB: Double {
        didSet {
            let clamped = MemoryBudgetPolicy.effectiveBudgetGB(
                mode: .custom,
                totalMemoryGB: totalMemoryGB,
                customBudgetGB: customBudgetGB
            )
            if abs(clamped - customBudgetGB) > 0.01 {
                customBudgetGB = clamped
                return
            }
            if !Store.isOverridden {
                UserDefaults.standard.set(customBudgetGB, forKey: Self.customBudgetKey)
            }
            onBudgetChanged?()
        }
    }

    private(set) var customRootDirectoryPath: String? = nil
    private(set) var volumeInfo: VolumeStorageInfo = VolumeStorageInfo(
        path: AppConstants.modelsDirectory().path,
        volumeName: "Macintosh HD",
        isAvailable: true,
        isExternalOrNetwork: false,
        availableBytes: nil,
        totalBytes: nil
    )
    private(set) var customModels: [LocalModelSpec] = []
    private(set) var statuses: [LocalModelStatus] = []
    @ObservationIgnored private var scanRevision = 0
    private(set) var downloadingModelID: String? = nil
    private(set) var downloadProgress = ModelDownloadProgress()
    private(set) var modelMessages: [String: String] = [:]

    @ObservationIgnored
    var onBudgetChanged: (() -> Void)?

    var totalMemoryGB: Double {
        memorySnapshot.totalMemoryGB
    }

    var safeBudgetGB: Double {
        MemoryBudgetPolicy.safeBudgetGB(totalMemoryGB: totalMemoryGB)
    }

    var experimentalBudgetGB: Double {
        MemoryBudgetPolicy.experimentalBudgetGB(totalMemoryGB: totalMemoryGB)
    }

    var customBudgetRangeGB: ClosedRange<Double> {
        MemoryBudgetPolicy.customRangeGB(totalMemoryGB: totalMemoryGB)
    }

    var effectiveBudgetGB: Double {
        MemoryBudgetPolicy.effectiveBudgetGB(
            mode: budgetMode,
            totalMemoryGB: totalMemoryGB,
            customBudgetGB: customBudgetGB
        )
    }

    var isAboveSafeCap: Bool {
        MemoryBudgetPolicy.isAboveSafeCap(
            mode: budgetMode,
            totalMemoryGB: totalMemoryGB,
            customBudgetGB: customBudgetGB
        )
    }

    var recommendedVisionModelID: String {
        MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: effectiveBudgetGB)
    }

    var recommendedLocalLLMModelID: String {
        MemoryBudgetPolicy.recommendedLocalLLMModelID(forBudgetGB: effectiveBudgetGB)
    }

    var allModelSpecs: [LocalModelSpec] {
        LocalModelSpec.catalog + customModels
    }

    var isUsingCustomRootDirectory: Bool {
        !(customRootDirectoryPath?.isEmpty ?? true)
    }

    var rootDirectory: URL {
        if let custom = customRootDirectoryPath, !custom.isEmpty {
            return URL(fileURLWithPath: custom, isDirectory: true)
        }
        if Store.isOverridden {
            return Store.url.appendingPathExtension("test-models")
        }
        return AppConstants.modelsDirectory()
    }

    var totalCachedBytes: Int64 {
        statuses.reduce(0) { $0 + $1.sizeBytes }
    }

    init(memorySnapshot: SystemMemorySnapshot = .current()) {
        self.memorySnapshot = memorySnapshot
        let safe = MemoryBudgetPolicy.safeBudgetGB(totalMemoryGB: memorySnapshot.totalMemoryGB)

        if !Store.isOverridden,
           let rawMode = UserDefaults.standard.string(forKey: Self.budgetModeKey),
           let storedMode = MemoryBudgetMode(rawValue: rawMode)
        {
            self.budgetMode = storedMode
        } else {
            self.budgetMode = .safeAuto
        }

        if !Store.isOverridden, UserDefaults.standard.object(forKey: Self.customBudgetKey) != nil {
            let stored = UserDefaults.standard.double(forKey: Self.customBudgetKey)
            self.customBudgetGB = MemoryBudgetPolicy.effectiveBudgetGB(
                mode: .custom,
                totalMemoryGB: memorySnapshot.totalMemoryGB,
                customBudgetGB: stored
            )
        } else {
            self.customBudgetGB = safe
        }

        if !Store.isOverridden,
           let savedRoot = UserDefaults.standard.string(forKey: Self.customRootDirKey),
           !savedRoot.isEmpty
        {
            self.customRootDirectoryPath = savedRoot
        }

        if !Store.isOverridden,
           let data = UserDefaults.standard.data(forKey: Self.customModelsKey),
           let decoded = try? JSONDecoder().decode([LocalModelSpec].self, from: data)
        {
            self.customModels = decoded
        }

        // ContentView and Settings load the initial snapshot off the main actor.
        if Store.isOverridden { refresh() }
    }

    func setCustomRootDirectory(_ url: URL?, undoManager: UndoManager? = nil) {
        let previous = customRootDirectoryPath
        let next = url?.standardizedFileURL.path
        guard previous != next else { return }

        customRootDirectoryPath = next
        if !Store.isOverridden {
            if let next, !next.isEmpty {
                UserDefaults.standard.set(next, forKey: Self.customRootDirKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.customRootDirKey)
            }
        }
        statuses = []
        if Store.isOverridden { refresh() }
        else { Task { await refreshAsync() } }

        let previousURL = previous.map { URL(fileURLWithPath: $0, isDirectory: true) }
        undoManager?.registerUndo(withTarget: self) { manager in
            manager.setCustomRootDirectory(previousURL, undoManager: undoManager)
        }
        undoManager?.setActionName(next == nil ? "Reset Model Cache Folder" : "Change Model Cache Folder")
    }

    func pickerLabel(forRepoID repoID: String) -> String {
        guard let spec = spec(forRepoID: repoID) else { return repoID }
        let diskBytes = status(for: spec.id)?.sizeBytes
        return spec.pickerDisplayLabel(actualDiskBytes: diskBytes)
    }

    func setBudgetMode(_ mode: MemoryBudgetMode, undoManager: UndoManager? = nil) {
        let previous = budgetMode
        guard previous != mode else { return }
        budgetMode = mode
        undoManager?.registerUndo(withTarget: self) { manager in
            manager.setBudgetMode(previous, undoManager: undoManager)
        }
        undoManager?.setActionName("Change Local Model RAM Budget")
    }

    func fitRating(for spec: LocalModelSpec) -> ModelFitRating {
        MemoryBudgetPolicy.fitRating(for: spec, budgetGB: effectiveBudgetGB)
    }

    func spec(forRepoID repoID: String) -> LocalModelSpec? {
        allModelSpecs.first { $0.repoID == repoID }
    }

    /// 18g: the installed models for one job. A model whose download is still running is not one of them.
    func choices(for role: LocalModelRole, saved: String, needsCTranslate: Bool = false) -> LocalModelChoices {
        let statuses = statuses.map { status in
            guard status.id == downloadingModelID else { return status }
            var copy = status
            copy.presence = .incomplete
            return copy
        }
        return LocalModelChoices(role: role, saved: saved, statuses: statuses, needsCTranslate: needsCTranslate)
    }

    /// The model after a change to a local engine.
    func startingModel(for role: LocalModelRole, recommended: String, needsCTranslate: Bool = false) -> String {
        choices(for: role, saved: "", needsCTranslate: needsCTranslate).model(recommended: recommended, budgetGB: effectiveBudgetGB)
    }

    /// 18g: what decides at the start of a job whether it needs a higher GPU memory limit.
    var wiredLimitPolicy: MetalWiredLimitPolicy {
        var sizes: [String: Double] = [:]
        for status in statuses {
            // Without an estimate the weights on disk are the least that the model needs.
            let size = status.spec.peakRAMGB > 0 ? status.spec.peakRAMGB : Double(status.sizeBytes) / 1_073_741_824
            sizes[status.spec.repoID] = size
            sizes[status.directoryURL.path] = size
        }
        return MetalWiredLimitPolicy(
            mode: budgetMode, safeBudgetGB: safeBudgetGB, physicalMB: installedMB, defaultLimitMB: defaultWiredLimitMB, modelRAMGB: sizes
        )
    }

    var installedMB: Int { MetalWiredLimitPlanner.megabytes(memorySnapshot.physicalMemoryBytes) }

    /// The Metal value of `memorySnapshot` is from the start of the app, and so is the limit that it belongs to.
    var defaultWiredLimitMB: Int {
        MetalWiredLimitPlanner.defaultLimitMB(
            physicalMB: installedMB, metalWorkingSetMB: memorySnapshot.metalRecommendedWorkingSetBytes.map(MetalWiredLimitPlanner.megabytes),
            currentLimitMB: wiredLimitAtLaunchMB
        )
    }

    var experimentalWiredLimitMB: Int {
        MetalWiredLimitPlanner.experimentalLimitMB(physicalMB: installedMB, defaultLimitMB: defaultWiredLimitMB)
    }

    func refresh() {
        scanRevision &+= 1
        let root = rootDirectory
        volumeInfo = ModelCacheScanner.inspectVolume(for: root)
        statuses = ModelCacheScanner.scanAll(models: allModelSpecs, rootDirectory: root)
    }

    func refreshAsync() async {
        let revision = scanRevision
        let root = rootDirectory
        let specs = allModelSpecs
        let snapshot = await BackgroundIO.run {
            (
                ModelCacheScanner.inspectVolume(for: root),
                ModelCacheScanner.scanAll(models: specs, rootDirectory: root)
            )
        }
        guard !Task.isCancelled, revision == scanRevision, rootDirectory == root, allModelSpecs == specs else { return }
        volumeInfo = snapshot.0
        statuses = snapshot.1
    }

    /// Preserve logical IDs in fingerprints and remote requests. Only local loaders receive disk paths.
    func localReference(_ id: String) -> String {
        guard let status = statuses.first(where: { $0.spec.repoID == id && $0.presence == .verified }),
              !status.spec.usesHubCache else { return id }
        return status.directoryURL.path
    }

    /// 18j: the folder of a local model that a job is about to load. It looks at the disk now, because the last scan can be
    /// older than a deletion in Finder, and throws instead of letting the worker download the model.
    func installedModelFolder(_ id: String) throws -> String {
        guard !id.isEmpty else { throw LinePolishRunnerError.noLocalModel }
        guard let spec = spec(forRepoID: id) else { throw LinePolishRunnerError.localModelNotInstalled(id) }
        let status = ModelCacheScanner.scan(spec: spec, rootDirectory: rootDirectory)
        guard status.presence == .verified, spec.id != downloadingModelID else {
            throw LinePolishRunnerError.localModelNotInstalled(spec.displayName)
        }
        return status.directoryURL.path
    }

    func executionConfiguration(_ config: EngineConfiguration, language: String) -> EngineConfiguration {
        var copy = config
        if config.stage15Engine == .mlxWhisper || config.stage15Engine == .fasterWhisper {
            let id = config.stage15Model.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.stage15Model = localReference(id.isEmpty || id.lowercased() == "auto"
                ? AudioTrackExtractor.recommendedMLXWhisperModel(for: language) : id)
        }
        if config.stage2Engine == .mlxVLM { copy.stage2Model = localReference(config.stage2Model) }
        if config.stage2EscalationProvider == .mlxVLM { copy.stage2EscalationModel = localReference(config.stage2EscalationModel) }
        if config.translatorEngine == .localLLM { copy.translatorModel = localReference(config.translatorModel) }
        if config.stage35Engine == .localLLM { copy.stage35Model = localReference(config.stage35Model) }
        return copy
    }

    /// Resolves the verified on-disk folder for any catalog or custom model (including Core ML packages like SubRoformer).
    func localModelDirectoryURL(forRepoID repoID: String) -> URL? {
        guard let spec = spec(forRepoID: repoID) else { return nil }
        let status = ModelCacheScanner.scan(spec: spec, rootDirectory: rootDirectory)
        guard status.presence == .verified, spec.id != downloadingModelID else { return nil }
        return status.directoryURL
    }

    func isModelVerified(repoID: String) -> Bool {
        statuses.first(where: { $0.spec.repoID == repoID })?.presence == .verified
    }

    func status(for specID: String) -> LocalModelStatus? {
        statuses.first { $0.spec.id == specID }
    }

    @discardableResult
    func addCustomHuggingFaceModel(
        repoID: String,
        kind: LocalModelKind,
        peakRAMGB: Double = 0,
        estimatedStorageGB: Double = 0,
        undoManager: UndoManager? = nil
    ) -> LocalModelSpec? {
        let trimmed = repoID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("/") else { return nil }
        if let existing = allModelSpecs.first(where: { $0.repoID.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return existing
        }
        let spec = LocalModelSpec.customHuggingFace(
            repoID: trimmed,
            kind: kind,
            peakRAMGB: peakRAMGB,
            estimatedStorageGB: estimatedStorageGB
        )
        customModels.append(spec)
        persistCustomModels()
        refresh()

        let addedID = spec.id
        undoManager?.registerUndo(withTarget: self) { manager in
            manager.removeCustomModel(id: addedID, undoManager: undoManager)
        }
        undoManager?.setActionName("Add Custom Model")
        return spec
    }

    @discardableResult
    func addCustomLocalFolder(
        url: URL,
        kind: LocalModelKind,
        peakRAMGB: Double = 0,
        undoManager: UndoManager? = nil
    ) -> LocalModelSpec {
        let spec = LocalModelSpec.customLocalFolder(folderURL: url, kind: kind, peakRAMGB: peakRAMGB)
        if let existing = customModels.first(where: { $0.linkedLocalPath == spec.linkedLocalPath }) {
            verify(spec: existing)
            return existing
        }
        customModels.append(spec)
        persistCustomModels()
        verify(spec: spec)

        let addedID = spec.id
        undoManager?.registerUndo(withTarget: self) { manager in
            manager.removeCustomModel(id: addedID, undoManager: undoManager)
        }
        undoManager?.setActionName("Link Local Model Folder")
        return spec
    }

    func removeCustomModel(id: String, undoManager: UndoManager? = nil) {
        guard let idx = customModels.firstIndex(where: { $0.id == id }) else { return }
        let removed = customModels.remove(at: idx)
        persistCustomModels()
        modelMessages[removed.id] = nil
        refresh()

        undoManager?.registerUndo(withTarget: self) { manager in
            manager.customModels.append(removed)
            manager.persistCustomModels()
            manager.refresh()
        }
        undoManager?.setActionName("Remove Custom Model")
    }

    func verify(spec: LocalModelSpec) {
        scanRevision &+= 1
        let scanned = ModelCacheScanner.scan(spec: spec, rootDirectory: rootDirectory)
        if let idx = statuses.firstIndex(where: { $0.id == spec.id }) {
            statuses[idx] = scanned
        } else {
            refresh()
        }
        switch scanned.presence {
        case .verified:
            modelMessages[spec.id] = "Verified \(scanned.fileCount) files (\(scanned.formattedSize))."
        case .incomplete:
            modelMessages[spec.id] = spec.linkedLocalPath != nil
                ? "Linked folder is missing config.json or model weight files."
                : "Model cache is incomplete. Choose Redownload to repair it."
        case .notDownloaded:
            modelMessages[spec.id] = spec.linkedLocalPath != nil
                ? "Linked folder could not be found at that path."
                : "Model is not downloaded yet."
        }
    }

    /// Deletes cached model files under `models/` (or unlinks a user-linked folder without deleting external files).
    func delete(spec: LocalModelSpec) {
        if spec.linkedLocalPath != nil {
            removeCustomModel(id: spec.id)
            return
        }
        let dir = rootDirectory.appending(path: spec.directoryName, directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.removeItem(at: dir)
        }
        modelMessages[spec.id] = nil
        refresh()
    }

    func download(
        spec: LocalModelSpec,
        dependencies: DependencyManager,
        workerSync: WorkerSyncService
    ) async {
        guard spec.linkedLocalPath == nil else {
            verify(spec: spec)
            return
        }
        guard !dependencies.isBusy else { return }
        guard let uvPath = dependencies.probes[.uv]?.executablePath else {
            modelMessages[spec.id] = "Install uv before downloading local models."
            return
        }

        let vol = ModelCacheScanner.inspectVolume(for: rootDirectory)
        volumeInfo = vol
        guard vol.isAvailable else {
            modelMessages[spec.id] = "Model cache volume (\(vol.volumeName)) is offline. Mount the drive or reset the folder."
            return
        }
        guard vol.hasEnoughSpace(forEstimatedGB: spec.estimatedStorageGB) else {
            modelMessages[spec.id] = "Not enough free disk space on \(vol.volumeName) (\(vol.formattedAvailableSpace); needs ~\(String(format: "%.1f", spec.estimatedStorageGB)) GB Storage)."
            return
        }

        let destination = rootDirectory.appending(path: spec.directoryName, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        scanRevision &+= 1
        downloadingModelID = spec.id
        downloadProgress = ModelDownloadProgress()
        modelMessages[spec.id] = nil

        let run = activityCenter?.start("Download Model", page: nil, episode: spec.displayName, settings: .dependencies, step: "Downloading…") { [weak dependencies] in
            dependencies?.stopActiveCommand()
        }
        var diagnostics: [String] = []
        let stopCount = dependencies.stopCount
        let args = ModelCacheScanner.downloadCommandArguments(spec: spec, destinationDirectory: destination)
        let ok = await dependencies.runExternalCommand(
            summary: "Downloading \(spec.displayName)…",
            executable: uvPath,
            arguments: args,
            workingDirectory: workerSync.runtimeDirectory,
            consumeLine: { [weak self] line in
                guard let self else { return false }
                var next = downloadProgress
                guard next.consume(line) else {
                    diagnostics.append(line)
                    if diagnostics.count > 600 { diagnostics.removeFirst() }
                    return false
                }
                // A line can arrive just after its download ended.
                if downloadingModelID == spec.id {
                    downloadProgress = next
                    run?.report(next.bytesText, fraction: next.fraction)
                }
                return true
            }
        )

        if !ok && !Task.isCancelled && dependencies.stopCount == stopCount {
            let message = ["Download failed. Open Settings › Dependencies for the command log."] + diagnostics
            run?.finish(error: message.joined(separator: "\n"))
        } else {
            run?.finish()
        }
        scanRevision &+= 1
        if ok {
            downloadProgress.finish()
        } else {
            downloadProgress = ModelDownloadProgress()
        }
        await refreshAsync()
        downloadingModelID = nil

        if !ok {
            modelMessages[spec.id] = "Download failed or was stopped. Open the command log for details."
        } else if status(for: spec.id)?.presence == .verified {
            modelMessages[spec.id] = "Downloaded and verified."
        }
    }

    private func persistCustomModels() {
        guard !Store.isOverridden else { return }
        if let data = try? JSONEncoder().encode(customModels) {
            UserDefaults.standard.set(data, forKey: Self.customModelsKey)
        }
    }
}
