import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("ModelCacheScanner")
struct ModelCacheScannerTests {
    @Test("Catalog contains only newest Vision VLM and Japanese ASR model families (no Qwen2.5/Qwen3-VL or Parakeet)")
    func catalogContainsOnlyNewestFamilies() {
        for spec in LocalModelSpec.visionCatalog {
            #expect(!spec.repoID.contains("Qwen2.5"))
            #expect(!spec.repoID.contains("Qwen3-"))
        }
        for spec in LocalModelSpec.audioCatalog {
            #expect(!spec.repoID.lowercased().contains("parakeet"))
        }
        let repoIDs = Set(LocalModelSpec.catalog.map(\.repoID))
        #expect(repoIDs.contains("kotoba-tech/kotoba-whisper-v2.2"))
        #expect(repoIDs.contains("mlx-community/whisper-large-v3-turbo"))
        #expect(repoIDs.contains("mobiusNT/anime-whisper-mlx"))
        #expect(repoIDs.contains("mobiusNT/Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16"))
        #expect(!repoIDs.contains("jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf"))
        #expect(repoIDs.contains("mrjnzzz/Haas-ja-v1.0-mlx"))
        #expect(repoIDs.contains("mobiusNT/MOSS-Transcribe-Diarize-JA-Anime-MLX-bf16"))
        #expect(repoIDs.contains("mlx-community/PaddleOCR-VL-1.8-8bit"))
        #expect(repoIDs.contains("mlx-community/gemma-4-e4b-it-4bit"))
        #expect(repoIDs.contains("mlx-community/gemma-4-12b-it-4bit"))
        #expect(repoIDs.contains("mlx-community/gemma-4-26b-a4b-it-4bit"))
        #expect(repoIDs.contains("mlx-community/Qwen3.8-27B-4bit"))
        #expect(repoIDs.contains("mlx-community/gemma-4-31b-it-4bit"))
        #expect(!repoIDs.contains("mlx-community/Qwen3.8-27B-6bit"), "The repository does not exist on Hugging Face")
        #expect(repoIDs.count == LocalModelSpec.catalog.count, "No repository is listed twice")
        #expect(LocalModelSpec.retiredRepositories.allSatisfy { !repoIDs.contains($0.key) && repoIDs.contains($0.value) })
        #expect(repoIDs.contains("mlx-community/Qwen4-35B-A3B-oQ3e-mtp"))
        #expect(repoIDs.contains("mlx-community/Qwen4-35B-A3B-oQ6e-mtp"))
    }

    @Test("Classifies missing, verified, incomplete, and linked local folder models accurately")
    func scansPresenceDiskUsageAndLinkedFolders() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mlos-model-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        let linkedDir = FileManager.default.temporaryDirectory
            .appending(path: "mlos-linked-model-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer {
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: linkedDir)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: linkedDir, withIntermediateDirectories: true)

        let kotoba = try #require(LocalModelSpec.catalog.first { $0.repoID == "kotoba-tech/kotoba-whisper-v2.2" })
        let turbo = try #require(LocalModelSpec.catalog.first { $0.repoID == "mlx-community/whisper-large-v3-turbo" })
        let vlm = try #require(LocalModelSpec.catalog.first { $0.repoID == "mlx-community/Qwen3.8-27B-4bit" })

        // 1. Not downloaded
        let missingStatus = ModelCacheScanner.scan(spec: kotoba, rootDirectory: root)
        #expect(missingStatus.presence == .notDownloaded)
        #expect(missingStatus.sizeBytes == 0)

        // 2. Verified (config.json + safetensors weights)
        let turboDir = root.appending(path: turbo.directoryName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: turboDir, withIntermediateDirectories: true)
        try Data("{\"model_type\":\"whisper\"}".utf8).write(to: turboDir.appending(path: "config.json"))
        try Data(repeating: 0x2A, count: 4096).write(to: turboDir.appending(path: "weights.safetensors"))

        let verifiedStatus = ModelCacheScanner.scan(spec: turbo, rootDirectory: root)
        #expect(verifiedStatus.presence == .verified)
        #expect(verifiedStatus.fileCount == 2)

        // 3. Incomplete (partial download marker)
        let vlmDir = root.appending(path: vlm.directoryName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: vlmDir, withIntermediateDirectories: true)
        try Data("{\"model_type\":\"qwen3_8_vl\"}".utf8).write(to: vlmDir.appending(path: "config.json"))
        try Data(repeating: 0x01, count: 512).write(to: vlmDir.appending(path: "model.safetensors.incomplete"))

        let incompleteStatus = ModelCacheScanner.scan(spec: vlm, rootDirectory: root)
        #expect(incompleteStatus.presence == .incomplete)

        // 4. Linked local folder verified in place without copying
        try Data("{\"model_type\":\"gemma4\"}".utf8).write(to: linkedDir.appending(path: "config.json"))
        try Data(repeating: 0x55, count: 8192).write(to: linkedDir.appending(path: "model.safetensors"))
        let linkedSpec = LocalModelSpec.customLocalFolder(folderURL: linkedDir, kind: .visionLLM, peakRAMGB: 14.0)
        let linkedStatus = ModelCacheScanner.scan(spec: linkedSpec, rootDirectory: root)
        #expect(linkedStatus.presence == .verified)
        #expect(linkedStatus.directoryURL.path == linkedDir.standardizedFileURL.path)
        #expect(linkedStatus.sizeBytes > 8192)
    }

    @Test("18i: a speech model for MLX is installed when the files that its loader opens are there", arguments: [
        (ASRModelCapabilities.animeWhisperRepoID, ["weights.safetensors"], LocalModelPresence.verified),
        (ASRModelCapabilities.animeWhisperRepoID, ["weights.npz"], .verified),
        (ASRModelCapabilities.animeWhisperRepoID, ["model.safetensors", "tokenizer.json"], .incomplete),
        (ASRModelCapabilities.mossDiarizeRepoID,
         ["model.safetensors", "tokenizer.json", "tokenizer_config.json", "preprocessor_config.json", "chat_template.jinja"], .verified),
        (ASRModelCapabilities.mossDiarizeRepoID,
         ["model.safetensors", "tokenizer_config.json", "preprocessor_config.json", "chat_template.jinja"], .incomplete),
        (ASRModelCapabilities.mossDiarizeRepoID, ["model.safetensors"], .incomplete),
        (ASRModelCapabilities.qwen3ASRMLXRepoID,
         ["model.safetensors", "tokenizer.json", "tokenizer_config.json", "preprocessor_config.json"], .verified),
        (ASRModelCapabilities.qwen3ASRMLXRepoID, ["model.safetensors", "tokenizer.json", "tokenizer_config.json"], .incomplete),
        (ASRModelCapabilities.qwen3ASRMLXRepoID, ["model.safetensors", "tokenizer.json", "preprocessor_config.json"], .incomplete),
        (ASRModelCapabilities.qwen3ASRMLXRepoID, ["model.safetensors", "tokenizer_config.json", "preprocessor_config.json"], .incomplete),
        (ASRModelCapabilities.qwen3ASRMLXRepoID,
         ["weights.safetensors", "tokenizer.json", "tokenizer_config.json", "preprocessor_config.json"], .incomplete),
    ])
    func speechModelFiles(repoID: String, files: [String], presence: LocalModelPresence) throws {
        let spec = try #require(LocalModelSpec.audioCatalog.first { $0.repoID == repoID })
        #expect(!spec.usesHubCache, "The worker gets the folder, so it never asks Hugging Face")
        #expect(spec.requiredExtra == .audio)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: repoID.replacingOccurrences(of: "/", with: "--"))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for file in files { try Data("{}".utf8).write(to: folder.appending(path: file)) }
        #expect(ModelCacheScanner.scan(spec: spec, rootDirectory: root).presence == .incomplete, "The settings are missing")
        try Data("{}".utf8).write(to: folder.appending(path: "config.json"))
        #expect(ModelCacheScanner.scan(spec: spec, rootDirectory: root).presence == presence)
        // A model of another kind that someone added keeps the simple rule.
        let custom = LocalModelSpec.customHuggingFace(repoID: repoID, kind: .audioSTT)
        #expect(ModelCacheScanner.scan(spec: custom, rootDirectory: root).presence == .verified)
    }

    @Test("Formats human-readable byte sizes")
    func formatsByteCounts() {
        #expect(ModelCacheScanner.formatByteCount(0) == "0 B")
        #expect(ModelCacheScanner.formatByteCount(1_500_000_000).contains("GB"))
    }

    @Test("WavLM uses the worker's Hub cache and verifies the active revision and feature extractor")
    func wavLMSnapshot() throws {
        let spec = try #require(LocalModelSpec.catalog.first { $0.repoID == "microsoft/wavlm-base-plus-sv" })
        #expect(spec.requiredExtra == .diarization)
        #expect(spec.kind == .speakerStitching)
        #expect(!LocalModelSpec.audioCatalog.contains(spec))
        #expect(spec.estimatedStorageGB == 0.4)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = root.appending(path: spec.directoryName)
        #expect(spec.directoryName == "models--microsoft--wavlm-base-plus-sv")
        let args = ModelCacheScanner.downloadCommandArguments(spec: spec, destinationDirectory: directory)
        #expect(args.contains("--no-sync"))
        #expect(args.last == "hub")
        func presence() -> LocalModelPresence {
            ModelCacheScanner.scan(spec: spec, rootDirectory: root).presence
        }
        #expect(presence() == .notDownloaded)
        let fm = FileManager.default
        let revision = String(repeating: "a", count: 40)
        let snapshot = directory.appending(path: "snapshots/" + revision)
        for path in [snapshot, directory.appending(path: "refs"), directory.appending(path: "blobs")] {
            try fm.createDirectory(at: path, withIntermediateDirectories: true)
        }
        try Data(revision.utf8).write(to: directory.appending(path: "refs/main"))
        try Data("{}".utf8).write(to: snapshot.appending(path: "config.json"))
        let blob = directory.appending(path: "blobs/test")
        try Data(repeating: 42, count: 1024).write(to: blob)
        try fm.createSymbolicLink(at: snapshot.appending(path: "pytorch_model.bin"), withDestinationURL: blob)
        #expect(presence() == .incomplete)
        try Data("{}".utf8).write(to: snapshot.appending(path: "preprocessor_config.json"))
        #expect(presence() == .verified)
        try fm.removeItem(at: blob)
        #expect(presence() == .incomplete)
    }

    @Test("A partial sharded checkpoint cannot pass verification")
    func missingShard() throws {
        let spec = try #require(LocalModelSpec.visionCatalog.first)
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: spec.directoryName)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: folder.appending(path: "config.json"))
        let index = #"{"weight_map":{"a":"model-1-of-2.safetensors","b":"model-2-of-2.safetensors"}}"#
        try Data(index.utf8).write(to: folder.appending(path: "model.safetensors.index.json"))
        try Data([1]).write(to: folder.appending(path: "model-1-of-2.safetensors"))
        #expect(ModelCacheScanner.scan(spec: spec, rootDirectory: root).presence == .incomplete)
        try Data([2]).write(to: folder.appending(path: "model-2-of-2.safetensors"))
        #expect(ModelCacheScanner.scan(spec: spec, rootDirectory: root).presence == .verified)
    }
}
