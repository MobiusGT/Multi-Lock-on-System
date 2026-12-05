import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("GeminiModelCatalog")
struct GeminiModelCatalogTests {
    @Test("Filters to generateContent Gemini models and sorts Gemini 4.x and 3.x newest-first")
    func parsesFiltersAndSortsNewestFirst() throws {
        let json = """
        {
          "models": [
            {
              "name": "models/text-embedding-004",
              "displayName": "Text Embedding 004",
              "supportedGenerationMethods": ["embedContent"]
            },
            {
              "name": "models/gemini-2.5-flash",
              "displayName": "Gemini 2.5 Flash",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-3-flash",
              "displayName": "Gemini 3 Flash",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-3.5-flash",
              "displayName": "Gemini 3.5 Flash",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-3.5-pro",
              "displayName": "Gemini 3.5 Pro",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-4.0-pro-preview",
              "displayName": "Gemini 4.0 Pro Preview",
              "supportedGenerationMethods": ["generateContent"]
            },
            {
              "name": "models/gemini-3.1-pro",
              "displayName": "Gemini 3.1 Pro",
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
            "gemini-4.0-pro-preview",
            "gemini-3.5-pro",
            "gemini-3.5-flash",
            "gemini-3.1-pro",
            "gemini-3-flash",
            "gemini-2.5-flash",
        ])
    }

    @Test("Defaults use current Gemini 3.x multimodal models")
    func defaultsUseGemini3x() {
        #expect(GeminiModelCatalog.defaultVisionModelID == "gemini-3.5-flash")
        #expect(GeminiModelCatalog.defaultQAModelID == "gemini-3.5-pro")
        #expect(GeminiModelCatalog.fallbackModels.allSatisfy { $0.hasPrefix("gemini-3") })
    }
}
