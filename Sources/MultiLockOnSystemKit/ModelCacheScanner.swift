import Foundation

/// Presence and integrity state of a cached local MLX/Whisper model checkpoint.
public enum LocalModelPresence: String, Codable, Equatable, Sendable {
    case notDownloaded = "Not Downloaded"
    case verified = "Verified"
    case incomplete = "Incomplete"
}

public enum LocalModelKind: String, Codable, Equatable, Sendable {
    case audioSTT = "Audio STT"
    case visionLLM = "Vision LLM"
}

/// Catalog metadata for a managed local model stored under `~/Library/Application Support/Multi Lock-on System/models/`.
public struct LocalModelSpec: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var repoID: String
    public var displayName: String
    public var kind: LocalModelKind
    public var approximateDownloadSize: String
    public var requiredExtra: WorkerExtra

    /// Deterministic directory slug under `models/`.
    public var directoryName: String {
        repoID.replacingOccurrences(of: "/", with: "--")
    }

    public init(
        id: String,
        repoID: String,
        displayName: String,
        kind: LocalModelKind,
        approximateDownloadSize: String,
        requiredExtra: WorkerExtra
    ) {
        self.id = id
        self.repoID = repoID
        self.displayName = displayName
        self.kind = kind
        self.approximateDownloadSize = approximateDownloadSize
        self.requiredExtra = requiredExtra
    }

    public static let catalog: [LocalModelSpec] = [
        LocalModelSpec(
            id: "kotoba-whisper-v2",
            repoID: "kaiinui/kotoba-whisper-v2.0-mlx",
            displayName: "Kotoba Whisper v2.0 (MLX)",
            kind: .audioSTT,
            approximateDownloadSize: "~1.5 GB",
            requiredExtra: .audio
        ),
        LocalModelSpec(
            id: "whisper-large-v3-turbo",
            repoID: "mlx-community/whisper-large-v3-turbo",
            displayName: "Whisper Large v3 Turbo (MLX)",
            kind: .audioSTT,
            approximateDownloadSize: "~1.6 GB",
            requiredExtra: .audio
        ),
        LocalModelSpec(
            id: "qwen25-vl-7b-4bit",
            repoID: "mlx-community/Qwen2.5-VL-7B-Instruct-4bit",
            displayName: "Qwen2.5-VL 7B 4-bit (MLX)",
            kind: .visionLLM,
            approximateDownloadSize: "~4.7 GB",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen25-vl-3b-4bit",
            repoID: "mlx-community/Qwen2.5-VL-3B-Instruct-4bit",
            displayName: "Qwen2.5-VL 3B 4-bit (MLX)",
            kind: .visionLLM,
            approximateDownloadSize: "~2.1 GB",
            requiredExtra: .mlxVLM
        ),
    ]
}

/// Disk-usage and verification snapshot for one cached model.
public struct LocalModelStatus: Identifiable, Equatable, Sendable {
    public var spec: LocalModelSpec
    public var directoryURL: URL
    public var presence: LocalModelPresence
    public var sizeBytes: Int64
    public var fileCount: Int

    public var id: String { spec.id }

    public var formattedSize: String {
        ModelCacheScanner.formatByteCount(sizeBytes)
    }

    public init(
        spec: LocalModelSpec,
        directoryURL: URL,
        presence: LocalModelPresence,
        sizeBytes: Int64,
        fileCount: Int
    ) {
        self.spec = spec
        self.directoryURL = directoryURL
        self.presence = presence
        self.sizeBytes = sizeBytes
        self.fileCount = fileCount
    }
}

/// Pure filesystem scanner that computes disk usage and verification state for local models.
public enum ModelCacheScanner: Sendable {
    private static let weightExtensions: Set<String> = ["safetensors", "npz", "bin", "gguf"]
    private static let partialExtensions: Set<String> = ["incomplete", "part", "tmp", "download"]

    public static func scanAll(
        models: [LocalModelSpec] = LocalModelSpec.catalog,
        rootDirectory: URL = AppConstants.modelsDirectory()
    ) -> [LocalModelStatus] {
        models.map { scan(spec: $0, rootDirectory: rootDirectory) }
    }

    public static func scan(
        spec: LocalModelSpec,
        rootDirectory: URL = AppConstants.modelsDirectory()
    ) -> LocalModelStatus {
        let dirURL = rootDirectory.appending(path: spec.directoryName, directoryHint: .isDirectory)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dirURL.path, isDirectory: &isDir), isDir.boolValue else {
            return LocalModelStatus(
                spec: spec,
                directoryURL: dirURL,
                presence: .notDownloaded,
                sizeBytes: 0,
                fileCount: 0
            )
        }

        guard let enumerator = fm.enumerator(
            at: dirURL,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return LocalModelStatus(
                spec: spec,
                directoryURL: dirURL,
                presence: .incomplete,
                sizeBytes: 0,
                fileCount: 0
            )
        }

        var totalBytes: Int64 = 0
        var fileCount = 0
        var hasConfig = false
        var hasWeights = false
        var hasPartialMarker = false

        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            let size = Int64(values.fileSize ?? 0)
            totalBytes += size
            fileCount += 1

            let name = fileURL.lastPathComponent.lowercased()
            let ext = fileURL.pathExtension.lowercased()
            if name == "config.json" && size > 0 {
                hasConfig = true
            }
            if weightExtensions.contains(ext) && size > 0 {
                hasWeights = true
            }
            if partialExtensions.contains(ext) {
                hasPartialMarker = true
            }
        }

        let presence: LocalModelPresence
        if fileCount == 0 || totalBytes == 0 {
            presence = .notDownloaded
        } else if hasConfig && hasWeights && !hasPartialMarker {
            presence = .verified
        } else {
            presence = .incomplete
        }

        return LocalModelStatus(
            spec: spec,
            directoryURL: dirURL,
            presence: presence,
            sizeBytes: totalBytes,
            fileCount: fileCount
        )
    }

    public static func formatByteCount(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 B" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.includesUnit = true
        return formatter.string(fromByteCount: bytes)
    }

    /// Builds the Python snippet invoked via `uv run` to download a Hugging Face repo snapshot locally.
    public static func downloadCommandArguments(
        spec: LocalModelSpec,
        destinationDirectory: URL
    ) -> [String] {
        let code = """
        import sys
        from huggingface_hub import snapshot_download
        repo_id, local_dir = sys.argv[1], sys.argv[2]
        print(f"Downloading {repo_id} into {local_dir}...", flush=True)
        snapshot_download(repo_id=repo_id, local_dir=local_dir)
        print("Download complete.", flush=True)
        """
        return ["run", "python", "-c", code, spec.repoID, destinationDirectory.path]
    }
}
