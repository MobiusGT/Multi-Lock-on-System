import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Part A Token Telemetry & Optimization Persistence")
struct TokenTelemetryTests {
    @Test("StageTokenUsage persists per stage in StageCacheManifest and aggregates episode totals cleanly")
    func tokenTelemetryPersistenceAndAggregation() throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "mlos-telemetry-test-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }

        let cache = StageCacheManager(rootDirectory: root)
        let jobUID = UUID()

        let stage2Usage = StageTokenUsage(
            inputTokens: 18_400,
            cachedTokens: 11_200,
            outputTokens: 1_450,
            requestCount: 2,
            deduplicatedCues: 4,
            skippedFastPathCues: 6
        )
        let stage25Usage = StageTokenUsage(
            inputTokens: 4_200,
            cachedTokens: 0,
            outputTokens: 1_120,
            requestCount: 1
        )

        try cache.saveStage2OCR([], fingerprint: "fp2", jobUID: jobUID, tokenUsage: stage2Usage)
        try cache.saveStage25Enrichment([], fingerprint: "fp25", jobUID: jobUID, tokenUsage: stage25Usage)

        let manifest = cache.loadManifest(for: jobUID)
        #expect(manifest.record(for: .stage2VisionOCR)?.tokenUsage == stage2Usage)
        #expect(manifest.record(for: .stage25Enrichment)?.tokenUsage == stage25Usage)

        let total = manifest.totalTokenUsage
        #expect(total.inputTokens == 22_600)
        #expect(total.cachedTokens == 11_200)
        #expect(total.outputTokens == 2_570)
        #expect(total.requestCount == 3)
        #expect(total.savedCuesCount == 10)
        #expect(total.compactSummary.contains("22.6K in"))
        #expect(total.compactSummary.contains("11.2K cached"))
        #expect(total.compactSummary.contains("3 req"))
        #expect(total.compactSummary.contains("10 saved"))
    }

    @Test("EngineConfiguration encodes and decodes stage2SkipVLMOnHighConfidenceBitmap with safe default false")
    func bitmapFastPathConfigDefault() throws {
        let legacyJSON = Data(#"{"stage2BatchSize": 18}"#.utf8)
        let decoded = try JSONDecoder().decode(EngineConfiguration.self, from: legacyJSON)
        #expect(decoded.stage2SkipVLMOnHighConfidenceBitmap == false)
        #expect(decoded.stage2BatchSize == 18)

        let fresh = EngineConfiguration()
        #expect(fresh.stage2BatchSize == 24)
        #expect(fresh.stage2SkipVLMOnHighConfidenceBitmap == false)
    }
}
