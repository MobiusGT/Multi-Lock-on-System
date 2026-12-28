import Foundation
import MultiLockOnSystemKit
import Observation

enum WorkerEnvironmentState: Equatable {
    case needsSync(String)
    case syncing
    case ready
    case error(String)

    var badgeTitle: String {
        switch self {
        case .needsSync: "Needs Sync"
        case .syncing: "Syncing Python environment…"
        case .ready: "Ready"
        case .error: "Sync Failed"
        }
    }

    var badgeSymbol: String {
        switch self {
        case .needsSync: "arrow.triangle.2.circlepath"
        case .syncing: "arrow.trianglehead.2.clockwise"
        case .ready: "checkmark.circle.fill"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    var badgeTone: StatusTone {
        switch self {
        case .needsSync: .warning
        case .syncing: .info
        case .ready: .ready
        case .error: .error
        }
    }
}

/// Manages automatic syncing of bundled `Resources/worker/` into Application Support
/// and modular `uv sync --extra ...` environment updates.
@MainActor
@Observable
final class WorkerSyncService {
    private static let extrasDefaultsKey = "worker.selectedExtras"

    var selectedExtras: Set<WorkerExtra> {
        didSet {
            if !Store.isOverridden {
                let raw = selectedExtras.map(\.rawValue).sorted()
                UserDefaults.standard.set(raw, forKey: Self.extrasDefaultsKey)
            }
            refreshStatus()
        }
    }

    private(set) var installation = WorkerInstallation()
    var installedExtras: Set<WorkerExtra> { installation.extras }
    @ObservationIgnored weak var modelCache: ModelCacheManager?
    /// `Cache/` of the open store, beside which a job of the worker may only use the models and the temporary folder.
    @ObservationIgnored var cacheRoot: () -> URL? = { nil }
    private(set) var state: WorkerEnvironmentState = .needsSync("Checking Python environment…")
    private(set) var lastPlan: WorkerSyncPlan?
    private(set) var errorMessage: String?

    var runtimeDirectory: URL {
        if Store.isOverridden {
            return Store.url.appendingPathExtension("test-worker")
        }
        return AppConstants.workerDirectory()
    }

    var bundledDirectory: URL? {
        Bundle.main.resourceURL?.appending(path: "worker", directoryHint: .isDirectory)
    }

    var hasVirtualEnvironment: Bool {
        FileManager.default.isExecutableFile(
            atPath: runtimeDirectory.appending(path: ".venv/bin/python", directoryHint: .notDirectory).path
        )
    }

    /// Builds a `WorkerLaunchConfiguration` preferring `uv run --no-sync` (per S-016) when `uv`
    /// and `.venv` are installed, or falling back to `.venv/bin/python` directly.
    func makeLaunchConfiguration(
        uvPath: String?,
        environmentOverrides: [String: String] = [:]
    ) -> WorkerLaunchConfiguration? {
        guard state != .syncing, hasVirtualEnvironment else { return nil }
        var environmentOverrides = environmentOverrides
        if let modelCache {
            environmentOverrides["HF_HUB_CACHE"] = modelCache.rootDirectory.path
            environmentOverrides["MLOS_MODELS_DIR"] = modelCache.rootDirectory.path
        }
        var launch: WorkerLaunchConfiguration = if let uvPath, FileManager.default.isExecutableFile(atPath: uvPath) {
            .uvRun(
                uvPath: uvPath,
                workerDirectory: runtimeDirectory,
                environmentOverrides: environmentOverrides
            )
        } else {
            .venvPython(
                workerDirectory: runtimeDirectory,
                environmentOverrides: environmentOverrides
            )
        }
        do {
            try launch.trust([cacheRoot(), modelCache?.rootDirectory, FileManager.default.temporaryDirectory].compactMap(\.self))
        } catch {
            return nil
        }
        return launch
    }

    var activeExtrasSummary: String {
        if installedExtras.isEmpty {
            return "Base worker only"
        }
        return "Base + " + installedExtras.sorted().map(\.shortName).joined(separator: ", ")
    }

    init() {
        if !Store.isOverridden,
           let saved = UserDefaults.standard.stringArray(forKey: Self.extrasDefaultsKey)
        {
            self.selectedExtras = Set(saved.compactMap(WorkerExtra.init(rawValue:)))
        } else {
            // Default for Max Accuracy preset includes audio + romanize.
            self.selectedExtras = [.audio, .romanize]
        }
    }

    func toggleExtra(_ extra: WorkerExtra, isEnabled: Bool, undoManager: UndoManager? = nil) {
        let wasEnabled = selectedExtras.contains(extra)
        guard wasEnabled != isEnabled else { return }
        if isEnabled {
            selectedExtras.insert(extra)
        } else {
            selectedExtras.remove(extra)
        }
        undoManager?.registerUndo(withTarget: self) { service in
            service.toggleExtra(extra, isEnabled: wasEnabled, undoManager: undoManager)
        }
        undoManager?.setActionName("Toggle \(extra.title)")
    }

    /// Evaluates bundled vs. installed manifests and immediately copies changed `.py` files
    /// atomically without invoking `uv sync` when dependencies haven't changed.
    func syncSourcesOnLaunch() {
        guard state != .syncing else { return }
        guard let bundledDir = bundledDirectory,
              let bundledManifest = readManifest(in: bundledDir)
        else {
            state = .needsSync("Bundled worker manifest unavailable")
            return
        }

        let runtimeDir = runtimeDirectory
        let installedManifest = readManifest(in: runtimeDir)
        let venvExists = hasVirtualEnvironment

        let plan = WorkerSyncPlan.compute(
            bundled: bundledManifest,
            installed: installedManifest,
            selectedExtras: selectedExtras,
            venvExists: venvExists
        )

        // Copy changed .py files atomically right away (no uv sync needed for Python-only edits).
        if plan.needsSourceCopy {
            do {
                try copySources(from: bundledDir, to: runtimeDir, plan: plan)
                let updatedInstalled = WorkerManifest(
                    schemaVersion: bundledManifest.schemaVersion,
                    pyprojectHash: plan.needsDependencyFilesCopy
                        ? (installedManifest?.pyprojectHash ?? "")
                        : bundledManifest.pyprojectHash,
                    uvLockHash: plan.needsDependencyFilesCopy
                        ? (installedManifest?.uvLockHash ?? "")
                        : bundledManifest.uvLockHash,
                    pythonFiles: bundledManifest.pythonFiles,
                    installedExtras: installedManifest?.installedExtras
                )
                try writeManifest(updatedInstalled, to: runtimeDir)
            } catch {
                errorMessage = "Could not copy updated worker files: \(error.localizedDescription)"
                state = .error(errorMessage ?? "Source sync failed")
                return
            }
        }

        refreshStatus()
    }

    func refreshStatus() {
        guard state != .syncing else { return }
        installation = WorkerInstallation.inspect(runtime: runtimeDirectory, manifest: readManifest(in: runtimeDirectory))
        guard let bundledDir = bundledDirectory,
              let bundledManifest = readManifest(in: bundledDir)
        else {
            state = .needsSync("Bundled worker not found")
            return
        }

        let runtimeDir = runtimeDirectory
        let installedManifest = readManifest(in: runtimeDir)
        let venvExists = hasVirtualEnvironment
        let plan = WorkerSyncPlan.compute(
            bundled: bundledManifest,
            installed: installedManifest,
            selectedExtras: selectedExtras,
            venvExists: venvExists
        )
        lastPlan = plan

        if !plan.needsUVSync && selectedExtras != installedExtras {
            state = .needsSync("Selected packages are missing from the virtual environment.")
        } else if !plan.needsUVSync && !plan.needsSourceCopy && venvExists {
            state = .ready
            errorMessage = nil
        } else {
            state = .needsSync(plan.reason)
        }
    }

    func verifyInstallation(whisperModel: String) async {
        guard state != .syncing else { return }
        let runtime = runtimeDirectory
        let manifest = readManifest(in: runtime)
        let checked = await BackgroundIO.run {
            WorkerInstallation.inspect(runtime: runtime, manifest: manifest, whisperModel: whisperModel)
        }
        guard !Task.isCancelled, state != .syncing, manifest == readManifest(in: runtime) else { return }
        installation = checked
        if state == .ready && (!checked.hasInterpreter || installedExtras != selectedExtras) { state = .needsSync("Missing worker packages") }
    }

    /// Copies pyproject.toml/uv.lock + .py sources and runs `uv sync --extra ...`.
    func installOrUpdateSelectedExtras(dependencies: DependencyManager) async {
        guard state != .syncing, !dependencies.isBusy, !WorkerProcessBox.hasActiveWorkers else { return }
        guard let uvPath = dependencies.probes[.uv]?.executablePath else {
            errorMessage = "Install uv in External Tools before syncing the Python worker."
            state = .error(errorMessage ?? "uv not installed")
            return
        }
        guard let bundledDir = bundledDirectory,
              let bundledManifest = readManifest(in: bundledDir)
        else {
            errorMessage = "Bundled Python worker resources could not be found."
            state = .error(errorMessage ?? "Worker bundle missing")
            return
        }

        errorMessage = nil
        installation = WorkerInstallation()
        state = .syncing
        let runtimeDir = runtimeDirectory

        do {
            try FileManager.default.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
            let fullPlan = WorkerSyncPlan(
                changedPythonFiles: bundledManifest.pythonFiles.keys.sorted(),
                removedPythonFiles: [],
                needsDependencyFilesCopy: true,
                needsUVSync: true,
                selectedExtras: selectedExtras.sorted(),
                reason: "Syncing selected extras"
            )
            try copySources(from: bundledDir, to: runtimeDir, plan: fullPlan)

            let ok = await dependencies.runExternalCommand(
                summary: "Syncing Python worker environment…",
                executable: uvPath,
                arguments: fullPlan.uvSyncArguments,
                workingDirectory: runtimeDir
            )
            if ok {
                var finalManifest = bundledManifest
                finalManifest.installedExtras = fullPlan.selectedExtras.map(\.rawValue)
                try writeManifest(finalManifest, to: runtimeDir)
                state = .ready
                refreshStatus()
            } else {
                errorMessage = "Could not sync the Python environment. Open the command log for details."
                state = .error(errorMessage ?? "uv sync failed")
            }
        } catch {
            errorMessage = "Could not prepare worker directory: \(error.localizedDescription)"
            state = .error(errorMessage ?? "Worker sync failed")
        }
    }

    /// Removes `.venv` cleanly and rebuilds from scratch via `uv sync`.
    func resetEnvironment(dependencies: DependencyManager, rebuildAfterReset: Bool = true) async {
        guard state != .syncing, !dependencies.isBusy, !WorkerProcessBox.hasActiveWorkers else { return }
        let venvURL = runtimeDirectory.appending(path: ".venv", directoryHint: .isDirectory)
        if FileManager.default.fileExists(atPath: venvURL.path) {
            do {
                try FileManager.default.removeItem(at: venvURL)
            } catch {
                let message = "Could not remove the Python environment: \(error.localizedDescription)"
                errorMessage = message
                state = .error(message)
                return
            }
            dependencies.appendLog("Removed Python virtual environment at \(venvURL.path)")
        }
        installation = WorkerInstallation()
        refreshStatus()
        if rebuildAfterReset {
            await installOrUpdateSelectedExtras(dependencies: dependencies)
        }
    }

    private func copySources(from bundledDir: URL, to runtimeDir: URL, plan: WorkerSyncPlan) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)

        for relPath in plan.changedPythonFiles {
            let src = bundledDir.appending(path: relPath)
            let dst = runtimeDir.appending(path: relPath)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try Data(contentsOf: src)
            try data.write(to: dst, options: .atomic)
        }

        for relPath in plan.removedPythonFiles {
            let dst = runtimeDir.appending(path: relPath)
            if fm.fileExists(atPath: dst.path) {
                try fm.removeItem(at: dst)
            }
        }

        if plan.needsDependencyFilesCopy {
            for fileName in ["pyproject.toml", "uv.lock", ".python-version"] {
                let src = bundledDir.appending(path: fileName)
                if fm.fileExists(atPath: src.path) {
                    let dst = runtimeDir.appending(path: fileName)
                    let data = try Data(contentsOf: src)
                    try data.write(to: dst, options: .atomic)
                }
            }
        }
    }

    private func readManifest(in directory: URL) -> WorkerManifest? {
        let url = directory.appending(path: "worker-manifest.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WorkerManifest.self, from: data)
    }

    private func writeManifest(_ manifest: WorkerManifest, to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(manifest)
        try data.write(to: directory.appending(path: "worker-manifest.json"), options: .atomic)
    }
}
