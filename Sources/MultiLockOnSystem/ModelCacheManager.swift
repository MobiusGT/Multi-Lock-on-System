import Foundation
import MultiLockOnSystemKit
import Observation

/// Manages local Whisper and MLX VLM model cache scanning, verification,
/// downloading, and deletion under `~/Library/Application Support/Multi Lock-on System/models/`.
@Observable
final class ModelCacheManager {
    private(set) var statuses: [LocalModelStatus] = []
    private(set) var downloadingModelID: String? = nil
    private(set) var downloadProgress: Double = 0.0
    private(set) var modelMessages: [String: String] = [:]

    var rootDirectory: URL {
        if Store.isOverridden {
            return URL(fileURLWithPath: "/tmp/MultiLockOnSystem-test-models", isDirectory: true)
        }
        return AppConstants.modelsDirectory()
    }

    var totalCachedBytes: Int64 {
        statuses.reduce(0) { $0 + $1.sizeBytes }
    }

    init() {
        refresh()
    }

    func refresh() {
        let root = rootDirectory
        statuses = ModelCacheScanner.scanAll(rootDirectory: root)
    }

    func refreshAsync() async {
        let root = rootDirectory
        let scanned = await Task.detached(priority: .utility) {
            ModelCacheScanner.scanAll(rootDirectory: root)
        }.value
        statuses = scanned
    }

    func status(for specID: String) -> LocalModelStatus? {
        statuses.first { $0.spec.id == specID }
    }

    func verify(spec: LocalModelSpec) {
        let scanned = ModelCacheScanner.scan(spec: spec, rootDirectory: rootDirectory)
        if let idx = statuses.firstIndex(where: { $0.id == spec.id }) {
            statuses[idx] = scanned
        }
        switch scanned.presence {
        case .verified:
            modelMessages[spec.id] = "Verified \(scanned.fileCount) files (\(scanned.formattedSize))."
        case .incomplete:
            modelMessages[spec.id] = "Model cache is incomplete. Choose Redownload to repair it."
        case .notDownloaded:
            modelMessages[spec.id] = "Model is not downloaded yet."
        }
    }

    func delete(spec: LocalModelSpec) {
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
        guard !dependencies.isBusy else { return }
        guard let uvPath = dependencies.probes[.uv]?.executablePath else {
            modelMessages[spec.id] = "Install uv before downloading local models."
            return
        }

        let destination = rootDirectory.appending(path: spec.directoryName, directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        downloadingModelID = spec.id
        downloadProgress = 0.1
        modelMessages[spec.id] = nil

        let args = ModelCacheScanner.downloadCommandArguments(spec: spec, destinationDirectory: destination)
        let ok = await dependencies.runExternalCommand(
            summary: "Downloading \(spec.displayName)…",
            executable: uvPath,
            arguments: args,
            workingDirectory: workerSync.runtimeDirectory
        )

        downloadingModelID = nil
        downloadProgress = ok ? 1.0 : 0.0
        await refreshAsync()

        if !ok {
            modelMessages[spec.id] = "Download failed or was stopped. Open the command log for details."
        } else if status(for: spec.id)?.presence == .verified {
            modelMessages[spec.id] = "Downloaded and verified."
        }
    }
}
