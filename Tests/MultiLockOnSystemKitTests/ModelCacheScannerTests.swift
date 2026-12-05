import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("ModelCacheScanner")
struct ModelCacheScannerTests {
    @Test("Classifies missing, verified, and incomplete model directories accurately")
    func scansPresenceAndDiskUsage() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mlos-model-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        let kotoba = try #require(LocalModelSpec.catalog.first { $0.repoID == "kaiinui/kotoba-whisper-v2.0-mlx" })
        let turbo = try #require(LocalModelSpec.catalog.first { $0.repoID == "mlx-community/whisper-large-v3-turbo" })
        let vlm = try #require(LocalModelSpec.catalog.first { $0.kind == .visionLLM })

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
        #expect(verifiedStatus.sizeBytes == Int64("{\"model_type\":\"whisper\"}".utf8.count + 4096))
        #expect(verifiedStatus.fileCount == 2)

        // 3. Incomplete (partial download marker or missing weights)
        let vlmDir = root.appending(path: vlm.directoryName, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: vlmDir, withIntermediateDirectories: true)
        try Data("{\"model_type\":\"qwen2_vl\"}".utf8).write(to: vlmDir.appending(path: "config.json"))
        try Data(repeating: 0x01, count: 512).write(to: vlmDir.appending(path: "model.safetensors.incomplete"))

        let incompleteStatus = ModelCacheScanner.scan(spec: vlm, rootDirectory: root)
        #expect(incompleteStatus.presence == .incomplete)
        #expect(incompleteStatus.sizeBytes > 0)
    }

    @Test("Formats human-readable byte sizes")
    func formatsByteCounts() {
        #expect(ModelCacheScanner.formatByteCount(0) == "0 B")
        #expect(ModelCacheScanner.formatByteCount(1_500_000_000).contains("GB"))
    }
}
