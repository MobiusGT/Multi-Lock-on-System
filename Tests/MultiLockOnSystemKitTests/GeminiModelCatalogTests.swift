import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("GeminiModelCatalog")
struct GeminiModelCatalogTests {
    @Test("Filters to generateContent Gemini models, excludes deprecated gemini-4-argon, and sorts Gemini Helium and Gemini 4 first")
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
              "name": "models/gemini-helium",
              "displayName": "Gemini Helium",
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
            "gemini-helium",
            "gemini-4-neon",
            "gemini-4-carbon",
            "gemini-3.8-flash",
            "gemini-3.5-flash-lite",
        ])
        #expect(!models.map(\.id).contains("gemini-4-argon"))
    }

    @Test("Curated defaults use official Gemini 4 slugs and exclude deprecated gemini-4-argon")
    func curatedGemini4Defaults() {
        #expect(GeminiModelCatalog.defaultVisionModelID == "gemini-helium")
        #expect(GeminiModelCatalog.defaultQAModelID == "gemini-helium")
        #expect(GeminiModelCatalog.defaultCloudSTTModelID == "gemini-transcribe-1")
        #expect(GeminiModelCatalog.fallbackModels == [
            "gemini-helium",
            "gemini-4-neon",
            "gemini-4-carbon",
            "gemini-3.8-flash",
            "gemini-3.5-flash-lite",
        ])
        #expect(!GeminiModelCatalog.fallbackModels.contains("gemini-4-argon"))
        #expect(Stage15STTEngine.cloudSTT.recommendedModels.contains("gemini-transcribe-1"))
        #expect(!Stage15STTEngine.cloudSTT.recommendedModels.contains("gemini-3.5-transcribe"))
    }

    @Test("Only Gemini Helium offers minimal, and other models clamp what they do not support")
    func thinkingLevelSupportAndClamping() {
        #expect(GeminiModelCatalog.supportedThinkingLevels(for: "gemini-helium") == [.minimal, .low, .medium, .high, .xhigh])
        #expect(GeminiModelCatalog.supportedThinkingLevels(for: "gemini-4-neon") == [.low, .medium, .high, .xhigh])
        #expect(GeminiModelCatalog.supportedThinkingLevels(for: "gemini-4-carbon") == [.low, .medium, .high])

        #expect(GeminiModelCatalog.clampedThinkingLevel(.xhigh, for: "gemini-4-carbon") == .high)
        #expect(GeminiModelCatalog.clampedThinkingLevel(.xhigh, for: "gemini-helium") == .xhigh)
        #expect(GeminiModelCatalog.clampedThinkingLevel(.minimal, for: "gemini-helium") == .minimal)
        for model in ["gemini-4-neon", "gemini-4-carbon", "gemini-3.8-flash"] {
            #expect(GeminiModelCatalog.clampedThinkingLevel(.minimal, for: model) == .low)
        }

        let maxAcc = EngineRegistry.configuration(for: .maxAccuracy)
        #expect(maxAcc.stage2Model == "gemini-helium")
        #expect(maxAcc.stage2GeminiThinkingLevel == .low)
        #expect(maxAcc.stage35Model == "gemini-helium")
        #expect(maxAcc.stage35GeminiThinkingLevel == .medium)
    }

    @Test("Gemini Helium has its paid prices, context and output limit")
    func heliumSpec() {
        let spec = GeminiModelCatalog.heliumSpec
        #expect(spec.costUSD(inputTokens: 1_000_000, outputTokens: 1_000_000) == 9.0)
        #expect(spec.costUSD(inputTokens: 200_000, outputTokens: 10_000) == 0.375)
        #expect(spec.contextTokens == 1_000_000 && spec.maxOutputTokens == 65_536)
        let model = GeminiModelDescriptor(id: "gemini-helium")
        #expect(model.displayName == "Gemini Helium" && model.pricingTier == .optionalFreeAPI)
        #expect(model.freeTierSummary?.contains("$1.50") == true && model.freeTierSummary?.contains("$7.50") == true)
    }

    @Test("A live list that still has Gemini 4 Hydrogen shows Gemini Helium once")
    func liveListAlias() throws {
        let raw = #"{"models":[{"name":"models/gemini-4-neon","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-4-hydrogen","displayName":"Gemini 4 Hydrogen","supportedGenerationMethods":["generateContent"]},{"name":"models/gemini-helium","supportedGenerationMethods":["generateContent"]}]}"#
        let models = try GeminiModelCatalog.parseAndSortModels(from: Data(raw.utf8))
        #expect(models.map(\.id) == ["gemini-helium", "gemini-4-neon"] && models[0].displayName == "Gemini Helium")
    }

    @Test("Saved settings with Gemini 4 Hydrogen open with Gemini Helium in every stage, silently",
          arguments: ["gemini-4-hydrogen", "models/gemini-4-hydrogen"])
    func silentMigration(_ old: String) throws {
        var saved = EngineConfiguration()
        (saved.stage2Model, saved.stage2EscalationModel, saved.translatorModel, saved.stage35Model) = (old, old, old, old)
        (saved.stage2GeminiThinkingLevel, saved.stage35GeminiThinkingLevel) = (.minimal, .xhigh)
        let loaded = try JSONDecoder().decode(EngineConfiguration.self, from: JSONEncoder().encode(saved))
        #expect([loaded.stage2Model, loaded.stage2EscalationModel, loaded.translatorModel, loaded.stage35Model].allSatisfy { $0 == "gemini-helium" })
        #expect(loaded.stage2GeminiThinkingLevel == .minimal && loaded.stage35GeminiThinkingLevel == .xhigh)
        #expect(loaded.lastModelMigrationNotice == nil)
        saved.stage2Model = "gemini-4-neon"
        let neon = try JSONDecoder().decode(EngineConfiguration.self, from: JSONEncoder().encode(saved))
        #expect(neon.stage2Model == "gemini-4-neon" && neon.stage2GeminiThinkingLevel == .low)
    }
}
