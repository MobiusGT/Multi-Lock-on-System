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
        #expect(repoIDs.contains("litagin/anime-whisper"))
        #expect(repoIDs.contains("jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf"))
        #expect(repoIDs.contains("mrjnzzz/Haas-ja-v1.0-mlx"))
        #expect(repoIDs.contains("jaykwok/MOSS-Transcribe-Diarize-JA-Anime"))
        #expect(repoIDs.contains("mlx-community/PaddleOCR-VL-1.8-8bit"))
        #expect(repoIDs.contains("mlx-community/gemma-4-e4b-it-4bit"))
        #expect(repoIDs.contains("mlx-community/gemma-4-12b-it-4bit"))
        #expect(repoIDs.contains("mlx-community/gemma-4-26b-a4b-it-4bit"))
        #expect(repoIDs.contains("mlx-community/Qwen3.8-27B-4bit"))
        #expect(repoIDs.contains("mlx-community/gemma-4-31b-it-4bit"))
        #expect(repoIDs.contains("mlx-community/Qwen3.8-27B-6bit"))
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

    @Test("Formats human-readable byte sizes")
    func formatsByteCounts() {
        #expect(ModelCacheScanner.formatByteCount(0) == "0 B")
        #expect(ModelCacheScanner.formatByteCount(1_500_000_000).contains("GB"))
    }
}
