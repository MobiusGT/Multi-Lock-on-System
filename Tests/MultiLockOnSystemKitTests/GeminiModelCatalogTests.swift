import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("GeminiModelCatalog")
struct GeminiModelCatalogTests {
    @Test("Filters to generateContent Gemini models, excludes deprecated gemini-4-argon, and sorts Gemini 4 first")
    func parsesFiltersAndSortsGemini4First() throws {
        let json = """
        {
          "models": [
            {
              "name": "models/text-embedding-004",
              "displayName": "Text Embedding 004",
              "supportedGenerationMethods": ["embedContent"]
            },
            {
              "name": "models/gemini-3.5-flash-lite",
              "displayName": "Gemini 3.5 Flash Lite",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-3.8-flash",
              "displayName": "Gemini 3.8 Flash",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-4-argon",
              "displayName": "Gemini 4 Argon (Deprecated)",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-4-carbon",
              "displayName": "Gemini 4 Carbon",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-4-neon",
              "displayName": "Gemini 4 Neon",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-4-hydrogen",
              "displayName": "Gemini 4 Hydrogen",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-embedding-001",
              "displayName": "Gemini Embedding",
              "supportedGenerationMethods": ["generateContent"]
            }
          ]
        }
        """
        let models = try GeminiModelCatalog.parseAndSortModels(from: Data(json.utf8))
        #expect(models.map(\.id) == [
            "gemini-4-hydrogen",
            "gemini-4-neon",
            "gemini-4-carbon",
            "gemini-3.8-flash",
            "gemini-3.5-flash-lite",
        ])
        #expect(!models.map(\.id).contains("gemini-4-argon"))
    }

    @Test("Curated defaults use official Gemini 4 slugs and exclude deprecated gemini-4-argon")
    func curatedGemini4Defaults() {
        #expect(GeminiModelCatalog.defaultVisionModelID == "gemini-4-hydrogen")
        #expect(GeminiModelCatalog.defaultQAModelID == "gemini-4-hydrogen")
        #expect(GeminiModelCatalog.defaultCloudSTTModelID == "gemini-transcribe-1")
        #expect(GeminiModelCatalog.fallbackModels == [
            "gemini-4-hydrogen",
            "gemini-4-neon",
            "gemini-4-carbon",
            "gemini-3.8-flash",
            "gemini-3.5-flash-lite",
        ])
        #expect(!GeminiModelCatalog.fallbackModels.contains("gemini-4-argon"))
        #expect(Stage15STTEngine.cloudSTT.recommendedModels.contains("gemini-transcribe-1"))
        #expect(!Stage15STTEngine.cloudSTT.recommendedModels.contains("gemini-3.5-transcribe"))
    }

    @Test("Gemini 4 thinking_level never includes minimal and clamps xhigh on gemini-4-carbon")
    func thinkingLevelSupportAndClamping() {
        #expect(!GeminiThinkingLevel.allCases.map(\.rawValue).contains("minimal"))
        #expect(GeminiModelCatalog.supportedThinkingLevels(for: "gemini-4-hydrogen") == [.low, .medium, .high, .xhigh])
        #expect(GeminiModelCatalog.supportedThinkingLevels(for: "gemini-4-neon") == [.low, .medium, .high, .xhigh])
        #expect(GeminiModelCatalog.supportedThinkingLevels(for: "gemini-4-carbon") == [.low, .medium, .high])

        #expect(GeminiModelCatalog.clampedThinkingLevel(.xhigh, for: "gemini-4-carbon") == .high)
        #expect(GeminiModelCatalog.clampedThinkingLevel(.xhigh, for: "gemini-4-hydrogen") == .xhigh)

        let maxAcc = EngineRegistry.configuration(for: .maxAccuracy)
        #expect(maxAcc.stage2Model == "gemini-4-hydrogen")
        #expect(maxAcc.stage2GeminiThinkingLevel == .low)
        #expect(maxAcc.stage35Model == "gemini-4-hydrogen")
        #expect(maxAcc.stage35GeminiThinkingLevel == .medium)
    }
}
