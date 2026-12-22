import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("Local LLM and local OCR model support")
struct LocalLLMSupportTests {
    @Test("Every listed Local LLM uses an architecture that the locked mlx-lm can load")
    func listedModelsAreSupported() throws {
        #expect(!LocalModelSpec.localLLMCatalog.isEmpty)
        for spec in LocalModelSpec.localLLMCatalog {
            let type = try #require(LocalLLMSupport.catalogModelTypes[spec.repoID], "Record the model_type of \(spec.repoID)")
            #expect(LocalLLMSupport.supportedModelTypes.contains(type))
        }
        // Every vision entry needs a recorded architecture, or it could slip past the check above.
        for spec in LocalModelSpec.visionCatalog {
            #expect(LocalLLMSupport.catalogModelTypes[spec.repoID] != nil, "\(spec.repoID)")
        }
        let listed = LocalModelSpec.localLLMCatalog.map(\.repoID)
        #expect(!listed.contains { $0.contains("Qwen4") })
        #expect(TranslatorEngine.localLLM.recommendedModels == listed)
        #expect(Stage35QAEngine.localLLM.recommendedModels == listed)
    }

    @Test("The support table was read from the mlx-lm version in worker/uv.lock")
    func tableMatchesLockedVersion() throws {
        let lock = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "worker/uv.lock")
        let text = try String(contentsOf: lock, encoding: .utf8)
        #expect(
            text.contains("name = \"mlx-lm\"\nversion = \"\(LocalLLMSupport.verifiedVersion)\""),
            "mlx-lm changed. Recheck LocalLLMSupport.supportedModelTypes against the new release."
        )
    }

    @Test("Every RAM budget recommends a listed Local LLM and never Gemma 4 for OCR",
          arguments: [4.0, 6.0, 8.0, 12.0, 17.9, 18.0, 24.0, 26.0, 36.0, 48.0, 96.0])
    func recommendations(budget: Double) {
        let listed = LocalModelSpec.localLLMCatalog.map(\.repoID)
        #expect(listed.contains(MemoryBudgetPolicy.recommendedLocalLLMModelID(forBudgetGB: budget)))
        let vision = MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: budget)
        #expect(LocalModelSpec.visionCatalog.contains { $0.repoID == vision })
        #expect(!vision.contains("gemma"))
        let preset = EngineRegistry.configuration(for: .localOffline, visionBudgetGB: budget)
        #expect(LocalLLMSupport.supports(preset.translatorModel))
    }

    @Test("The JP→EN translators are offered for translation and for local sign OCR, and never picked by themselves", arguments: [
        ("mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-4bit", "qwen3_5", 32.0, ModelFitRating.fitsBudget),
        ("mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-5bit", "qwen3_5", 36.0, .tightFit),
        ("mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-6bit", "qwen3_5", 48.0, .exceedsBudget),
        ("mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit", "gemma4", 48.0, .exceedsBudget),
        ("mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit", "gemma4", 36.0, .exceedsBudget),
    ])
    func japaneseTranslators(repoID: String, modelType: String, macGB: Double, on32GB: ModelFitRating) throws {
        let spec = try #require(LocalModelSpec.visionCatalog.first { $0.repoID == repoID })
        #expect(spec.isJapaneseTranslator && spec.requiredExtra == .mlxVLM)
        #expect(spec.displayName.contains("Heretic JP→EN (") && spec.note.contains("temperature 0.3 with thinking off"))
        #expect(LocalLLMSupport.catalogModelTypes[repoID] == modelType && LocalLLMSupport.replacement(for: repoID) == nil)
        #expect(TranslatorEngine.localLLM.recommendedModels.contains(repoID))
        #expect(Stage2VisionEngine.mlxVLM.recommendedModels.contains(repoID))

        // The Mac named in the note runs it. A 32 GB Mac may use 24 GB, and no budget picks a translator by itself.
        #expect(spec.note.contains("(\(Int(macGB)) GB Macs"))
        #expect(MemoryBudgetPolicy.fitRating(for: spec, budgetGB: 24) == on32GB)
        #expect(MemoryBudgetPolicy.fitRating(for: spec, budgetGB: MemoryBudgetPolicy.safeBudgetGB(totalMemoryGB: macGB)) != .exceedsBudget)
        #expect(!stride(from: 4.0, through: 96, by: 2).contains {
            MemoryBudgetPolicy.recommendedLocalLLMModelID(forBudgetGB: $0) == repoID
                || MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: $0) == repoID
        })

        var saved = EngineConfiguration()
        saved.stage2Engine = .mlxVLM
        saved.translatorEngine = .localLLM
        (saved.stage2Model, saved.translatorModel) = (repoID, repoID)
        let loaded = try JSONDecoder().decode(EngineConfiguration.self, from: JSONEncoder().encode(saved))
        #expect(loaded.stage2Model == repoID && loaded.translatorModel == repoID && loaded.lastModelMigrationNotice == nil)
    }

    @Test("A saved choice of a renamed JP→EN translator follows its new repository", arguments: [
        ("mobiusNT/Qwen3.8-27B-JP-EN-Translator-MLX-6bit",
         "mobiusNT/Qwen3.8-27B-Ultra-Uncensored-Heretic-Japanese-to-English-Translator-MLX-6bit", "6-bit"),
        ("mobiusNT/Gemma-4-31B-JP-EN-Translator-MLX-5bit",
         "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit", "5-bit"),
        ("mobiusNT/Gemma-4-31B-JP-EN-Translator-MLX-6bit",
         "mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit", "6-bit"),
    ])
    func renamedTranslators(old: String, new: String, bits: String) throws {
        var saved = EngineConfiguration()
        saved.stage2Engine = .mlxVLM
        saved.stage2EscalationProvider = .mlxVLM
        saved.translatorEngine = .localLLM
        saved.stage35Engine = .localLLM
        (saved.stage2Model, saved.stage2EscalationModel) = (old, old)
        (saved.translatorModel, saved.stage35Model) = (old, old)
        let loaded = try JSONDecoder().decode(EngineConfiguration.self, from: JSONEncoder().encode(saved))
        #expect([loaded.stage2Model, loaded.stage2EscalationModel, loaded.translatorModel, loaded.stage35Model]
            == Array(repeating: new, count: 4))
        #expect(loaded.lastModelMigrationNotice == "\(old) → \(new)")

        // The bit depth comes before the memory figures, so a narrow picker never cuts it off.
        let spec = try #require(LocalModelSpec.visionCatalog.first { $0.repoID == new })
        #expect(spec.displayName.hasSuffix("(\(bits))") && spec.displayName.contains("Heretic"))
        #expect(spec.pickerDisplayLabel().hasPrefix(spec.displayName))
        #expect(!LocalModelSpec.catalog.contains { $0.repoID == old })
    }

    @Test("Custom repositories are kept unless their family cannot load", arguments: [
        ("mlx-community/Qwen4-35B-A3B-oQ4e-mtp", false),
        ("someone/qwen-4-35b-mlx", false),
        ("/Models/PaddleOCR-VL-1.8", false),
        ("mlx-community/Qwen3.5-4B-MLX-4bit", true),
        ("someone/Qwen-4B-Chat", true),
        ("/Models/Qwen4/my-llama", true),
    ])
    func customRepositories(id: String, supported: Bool) {
        #expect(LocalLLMSupport.supports(id) == supported)
    }

    @Test("Saved Qwen 4 Local LLM selections move to a supported model and keep Vision OCR choices")
    func migratesSavedSelections() throws {
        let qwen4 = "mlx-community/Qwen4-35B-A3B-oQ3e-mtp"
        var saved = EngineConfiguration()
        saved.stage2Engine = .mlxVLM
        saved.stage2Model = qwen4
        saved.translatorEngine = .localLLM
        saved.translatorModel = qwen4
        saved.stage35Engine = .localLLM
        saved.stage35Model = "mlx-community/Qwen4-35B-A3B-oQ6e-mtp"
        let loaded = try JSONDecoder().decode(EngineConfiguration.self, from: JSONEncoder().encode(saved))
        #expect(loaded.translatorModel == "mlx-community/Qwen3.8-27B-4bit")
        #expect(loaded.stage35Model == "mlx-community/Qwen3.8-27B-4bit")
        #expect(loaded.stage2Model == qwen4, "mlx-vlm supports Qwen 4 for Vision OCR")
        #expect(loaded.lastModelMigrationNotice?.contains("Qwen4-35B-A3B-oQ6e-mtp →") == true)

        // A LAN server runs its own runtime, so its model name stays.
        saved.translatorEngine = .remoteLAN
        saved.stage35Engine = .remoteLAN
        let remote = try JSONDecoder().decode(EngineConfiguration.self, from: JSONEncoder().encode(saved))
        #expect(remote.translatorModel == qwen4)
        #expect(remote.lastModelMigrationNotice == nil)
    }

    @Test("Saved selections of the unpublished Qwen 3.8 6-bit repository move to 4-bit in every local role")
    func migratesRetiredRepository() throws {
        let retired = "mlx-community/Qwen3.8-27B-6bit", current = "mlx-community/Qwen3.8-27B-4bit"
        var saved = EngineConfiguration()
        saved.stage2Engine = .mlxVLM
        saved.stage2Model = retired
        saved.stage2EscalationProvider = .mlxVLM
        saved.stage2EscalationModel = retired
        saved.translatorEngine = .localLLM
        saved.translatorModel = retired
        saved.stage35Engine = .localLLM
        saved.stage35Model = retired
        var loaded = try JSONDecoder().decode(EngineConfiguration.self, from: JSONEncoder().encode(saved))
        #expect([loaded.stage2Model, loaded.stage2EscalationModel, loaded.translatorModel, loaded.stage35Model]
            .allSatisfy { $0 == current })
        #expect(loaded.takeModelMigrationNotice() == "\(retired) → \(current)", "One notice covers every role")

        // Saving the migrated settings must not migrate or notify again.
        let again = try JSONDecoder().decode(EngineConfiguration.self, from: JSONEncoder().encode(loaded))
        #expect(again == loaded && again.lastModelMigrationNotice == nil)

        // A LAN server may serve its own 6-bit conversion under this name.
        saved.stage2Engine = .remoteLAN
        #expect(try JSONDecoder().decode(EngineConfiguration.self, from: JSONEncoder().encode(saved)).stage2Model == retired)
    }

    @Test("Only affected local OCR caches are read again")
    func fingerprintsInvalidateLocalOCR() {
        func fingerprints(_ engine: Stage2VisionEngine, _ model: String) -> StageFingerprintSet {
            var engines = EngineConfiguration()
            engines.stage2Engine = engine
            engines.stage2Model = model
            // The hashes below were recorded with the sign scan rate that existing settings keep.
            engines.stage1TypesetSweepFPS = 1
            let preset = ShowPresetSnapshot(
                sourceLanguage: "jpn", bottomZone: .defaultBottomZone, hasTopZone: false, topZone: .defaultTopZone,
                exclusionMasks: [], styleSampleFilenames: [], timingRules: .default, glossaryEntries: []
            )
            return StageCacheManager.computeFingerprints(inputs: StageCacheInputs(
                sourcePath: "/tmp/ep01.mkv", videoWidth: 1920, videoHeight: 1080, durationSeconds: 1440,
                selectedAudioTrackIndex: 0, preset: preset, engines: engines
            ))
        }
        // Stage 1 and Stage 1.5 caches stay valid, whichever model reads the text.
        #expect(fingerprints(.mlxVLM, "x").stage1 == "3b4526c371cda31fe5029beed3857d190179e359f5fa30ae8e5f1df0feb31cd4")
        #expect(fingerprints(.mlxVLM, "x").stage15 == "bc34e6d6d24f1509ac319de34546a58a59fdf6e9922cf4661d7b2abccce48d95")
        // Hashes recorded before 16d. Cloud and unaffected LAN caches must keep them.
        #expect(fingerprints(.geminiAPI, "gemini-4-hydrogen").stage2 == "9fa76a646263313d41645d8eea751adb74a7e42624460ffb3c0acc103d8a82c0")
        #expect(fingerprints(.remoteLAN, "qwen3.8:27b").stage2 == "968aae711d2f6dd15e6e3833a93300afd95bd397adbfac49109a843391bb41f2")
        // Text that local OCR read before 16d and in 16d, which may be garbled.
        #expect(![
            "83895c9433a5db2720d0afbb767ebb205ba4f58f986d4f6ecc8ec91b64f4ab33",
            "6dd67bdb06c3d34a9b94ea4eb26375a089bd95e8d49ca42acaa670372fe9d72e",
        ].contains(fingerprints(.mlxVLM, "mlx-community/gemma-4-31b-it-4bit").stage2))
        #expect(![
            "b4eba7cf6e08e8fef4eb2b37e949d42f699759e5ce2dae9fffbeda1d6ebcfadd",
            "ccac39d9c52114176e89f568ee2da126f1c94864558bd7b493beef34e47ca9b5",
        ].contains(fingerprints(.remoteLAN, "gemma4:31b").stage2))
    }
}
