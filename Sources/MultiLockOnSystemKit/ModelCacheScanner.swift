import Foundation

/// Presence and integrity state of a cached local MLX/Whisper model checkpoint.
public enum LocalModelPresence: String, Codable, Equatable, Sendable {
    case notDownloaded = "Not Downloaded"
    case verified = "Verified"
    case incomplete = "Incomplete"
}

public enum LocalModelKind: String, CaseIterable, Identifiable, Codable, Equatable, Sendable {
    case audioSTT = "Audio STT"
    case visionLLM = "Vision OCR"

    public var id: String { rawValue }

    public var requiredExtra: WorkerExtra {
        switch self {
        case .audioSTT: .audio
        case .visionLLM: .mlxVLM
        }
    }
}

/// Catalog metadata for a built-in or user-added local model checkpoint.
public struct LocalModelSpec: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var repoID: String
    public var displayName: String
    public var kind: LocalModelKind
    public var approximateDownloadSize: String
    public var peakRAMGB: Double
    public var note: String
    public var requiredExtra: WorkerExtra
    public var isCustom: Bool
    /// When set, the model is linked in place on disk without copying into `models/`.
    public var linkedLocalPath: String?

    /// Deterministic directory slug under `~/Library/Application Support/Multi Lock-on System/models/`.
    public var directoryName: String {
        repoID.replacingOccurrences(of: "/", with: "--")
    }

    public init(
        id: String,
        repoID: String,
        displayName: String,
        kind: LocalModelKind,
        approximateDownloadSize: String,
        peakRAMGB: Double,
        note: String = "",
        requiredExtra: WorkerExtra,
        isCustom: Bool = false,
        linkedLocalPath: String? = nil
    ) {
        self.id = id
        self.repoID = repoID
        self.displayName = displayName
        self.kind = kind
        self.approximateDownloadSize = approximateDownloadSize
        self.peakRAMGB = peakRAMGB
        self.note = note
        self.requiredExtra = requiredExtra
        self.isCustom = isCustom
        self.linkedLocalPath = linkedLocalPath
    }

    /// Creates a user-added Hugging Face model entry.
    public static func customHuggingFace(
        repoID: String,
        kind: LocalModelKind,
        peakRAMGB: Double = 0
    ) -> LocalModelSpec {
        let trimmed = repoID.trimmingCharacters(in: .whitespacesAndNewlines)
        let shortName = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
        return LocalModelSpec(
            id: "custom-hf-\(trimmed.lowercased().replacingOccurrences(of: "/", with: "-"))",
            repoID: trimmed,
            displayName: shortName,
            kind: kind,
            approximateDownloadSize: "Custom HF",
            peakRAMGB: peakRAMGB,
            note: "User-added Hugging Face repository",
            requiredExtra: kind.requiredExtra,
            isCustom: true,
            linkedLocalPath: nil
        )
    }

    /// Creates a user-linked local model folder entry verified in place without copying.
    public static func customLocalFolder(
        folderURL: URL,
        kind: LocalModelKind,
        peakRAMGB: Double = 0
    ) -> LocalModelSpec {
        let name = folderURL.lastPathComponent
        let path = folderURL.standardizedFileURL.path
        return LocalModelSpec(
            id: "custom-local-\(abs(path.hashValue))",
            repoID: path,
            displayName: name,
            kind: kind,
            approximateDownloadSize: "Linked Folder",
            peakRAMGB: peakRAMGB,
            note: "Linked local directory (verified in place)",
            requiredExtra: kind.requiredExtra,
            isCustom: true,
            linkedLocalPath: path
        )
    }

    /// Newest current local model families only:
    /// Audio STT (`mlx-whisper`) + Vision OCR (PaddleOCR-VL 1.8, Gemma 4, Qwen 3.8, Qwen 4).
    public static let catalog: [LocalModelSpec] = [
        // Audio STT (mlx-whisper)
        LocalModelSpec(
            id: "kotoba-whisper-v2",
            repoID: "kaiinui/kotoba-whisper-v2.0-mlx",
            displayName: "Kotoba Whisper v2.0 (MLX)",
            kind: .audioSTT,
            approximateDownloadSize: "~1.5 GB",
            peakRAMGB: 1.5,
            note: "Japanese-tuned STT",
            requiredExtra: .audio
        ),
        LocalModelSpec(
            id: "whisper-large-v3-turbo",
            repoID: "mlx-community/whisper-large-v3-turbo",
            displayName: "Whisper Large v3 Turbo (MLX)",
            kind: .audioSTT,
            approximateDownloadSize: "~1.6 GB",
            peakRAMGB: 1.6,
            note: "Multilingual STT",
            requiredExtra: .audio
        ),

        // Vision OCR — Newest Families Only (PaddleOCR-VL 1.8, Gemma 4, Qwen 3.8, Qwen 4)
        LocalModelSpec(
            id: "paddleocr-vl-18-8bit",
            repoID: "mlx-community/PaddleOCR-VL-1.8-8bit",
            displayName: "PaddleOCR-VL 1.8 (8-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~1.1 GB",
            peakRAMGB: 1.9,
            note: "Dedicated 0.9B OCR VLM (< 6 GB budget)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-e4b-4bit",
            repoID: "mlx-community/gemma-4-e4b-it-4bit",
            displayName: "Gemma 4 E4B (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~4.8 GB",
            peakRAMGB: 6.5,
            note: "Compact Gemma 4 VLM (6–9 GB budget)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-12b-4bit",
            repoID: "mlx-community/gemma-4-12b-it-4bit",
            displayName: "Gemma 4 12B (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~7.2 GB",
            peakRAMGB: 9.5,
            note: "Balanced Gemma 4 VLM (16 GB Macs)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-26b-a4b-4bit",
            repoID: "mlx-community/gemma-4-26b-a4b-it-4bit",
            displayName: "Gemma 4 26B-A4B MoE (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~14.6 GB",
            peakRAMGB: 17.0,
            note: "Fast MoE VLM (18+ GB budget)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen38-27b-4bit",
            repoID: "mlx-community/Qwen3.8-27B-4bit",
            displayName: "Qwen 3.8 27B (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~16.2 GB",
            peakRAMGB: 19.5,
            note: "Flagship dense VLM (24 GB Safe on 32 GB Macs)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "gemma-4-31b-4bit",
            repoID: "mlx-community/gemma-4-31b-it-4bit",
            displayName: "Gemma 4 31B (4-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~18.8 GB",
            peakRAMGB: 22.2,
            note: "Dense Gemma 4 flagship (24 GB Safe budget)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen38-27b-6bit",
            repoID: "mlx-community/Qwen3.8-27B-6bit",
            displayName: "Qwen 3.8 27B (6-bit)",
            kind: .visionLLM,
            approximateDownloadSize: "~22.4 GB",
            peakRAMGB: 25.0,
            note: "Higher-precision 6-bit (26 GB Experimental / 32+ GB)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen4-35b-a3b-oq3e",
            repoID: "mlx-community/Qwen4-35B-A3B-oQ3e-mtp",
            displayName: "Qwen 4 35B-A3B (oQ3e)",
            kind: .visionLLM,
            approximateDownloadSize: "~28.5 GB",
            peakRAMGB: 33.0,
            note: "33 GB in-memory (~18.1 GB via oMLX SSD N-gram Offload)",
            requiredExtra: .mlxVLM
        ),
        LocalModelSpec(
            id: "qwen4-35b-a3b-oq6e",
            repoID: "mlx-community/Qwen4-35B-A3B-oQ6e-mtp",
            displayName: "Qwen 4 35B-A3B (oQ6e)",
            kind: .visionLLM,
            approximateDownloadSize: "~36.0 GB",
            peakRAMGB: 40.0,
            note: "High-precision Qwen 4 MoE (40+ GB / 64 GB+ Macs)",
            requiredExtra: .mlxVLM
        ),
    ]

    public static var audioCatalog: [LocalModelSpec] {
        catalog.filter { $0.kind == .audioSTT }
    }

    public static var visionCatalog: [LocalModelSpec] {
        catalog.filter { $0.kind == .visionLLM }
    }
}

/// Disk-usage and verification snapshot for one cached or linked local model.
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

/// Pure filesystem scanner that computes disk usage and verification state for cached
/// and in-place linked local model directories.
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
        let dirURL: URL
        if let linkedPath = spec.linkedLocalPath, !linkedPath.isEmpty {
            dirURL = URL(fileURLWithPath: linkedPath, isDirectory: true)
        } else {
            dirURL = rootDirectory.appending(path: spec.directoryName, directoryHint: .isDirectory)
        }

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
