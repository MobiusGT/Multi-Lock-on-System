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
        ("mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-4bit", "gemma4", 36.0, .exceedsBudget),
        ("mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-5bit", "gemma4", 36.0, .exceedsBudget),
        ("mobiusNT/gemma-4-31B-it-uncensored-heretic-Japanese-to-English-Translator-MLX-6bit", "gemma4", 48.0, .exceedsBudget),
    ])
    func japaneseTranslators(repoID: String, modelType: String, macGB: Double, on32GB: ModelFitRating) throws {
        let spec = try #require(LocalModelSpec.visionCatalog.first { $0.repoID == repoID })
        #expect(spec.isJapaneseTranslator && spec.requiredExtra == .mlxVLM)
        #expect(spec.displayName.contains("Heretic JP→EN ("))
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

    @Test("The 4-bit Gemma translator is the only one that a 32 GB Mac runs in Experimental Mode alone")
    func gemma4BitOnA32GBMac() throws {
        let safe = MemoryBudgetPolicy.safeBudgetGB(totalMemoryGB: 32)
        let experimental = MemoryBudgetPolicy.experimentalBudgetGB(totalMemoryGB: 32)
        let experimentalOnly = LocalModelSpec.localLLMCatalog.filter {
            $0.isJapaneseTranslator && MemoryBudgetPolicy.fitRating(for: $0, budgetGB: safe) == .exceedsBudget
                && $0.peakRAMGB <= experimental - 1
        }
        let spec = try #require(experimentalOnly.first)
        #expect(experimentalOnly.count == 1)
        #expect(spec.displayName == "Gemma 4 31B Heretic JP→EN (4-bit)")
        #expect(spec.note.hasSuffix("(36 GB Macs, or 32 GB in Experimental Mode)"))
    }

    @Test("Only a model that runs on this Mac works without a time limit", arguments: [
        ("localLLM", nil, true), ("localLLM", "", true), ("localLLM", "http://127.0.0.1:11434", false),
        ("remoteLAN", "http://192.168.1.20:1234/v1", false), ("geminiAPI", nil, false), ("anthropic", nil, false),
    ] as [(String, String?, Bool)])
    func timeLimits(engine: String, baseURL: String?, unlimited: Bool) {
        let earliest = DispatchTime.now() + .seconds(240)
        let deadline = LocalLLMSupport.deadline(engine: engine, baseURL: baseURL, seconds: 240)
        #expect((deadline == nil) == unlimited)
        if let deadline { #expect(deadline >= earliest && deadline < earliest + .seconds(60)) }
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

    private func fingerprints(
        _ engine: Stage2VisionEngine = .geminiAPI, _ model: String = "gemini-4-hydrogen",
        translator: TranslatorEngine = .cloudLLM, qa: Stage35QAEngine = .geminiAPI, textModel: String = "gemini-4-hydrogen"
    ) -> StageFingerprintSet {
        var engines = EngineConfiguration()
        engines.stage2Engine = engine
        engines.stage2Model = model
        engines.translatorEngine = translator
        engines.stage35Engine = qa
        (engines.translatorModel, engines.stage35Model) = (textModel, textModel)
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

    @Test("Only affected local OCR caches are read again")
    func fingerprintsInvalidateLocalOCR() {
        // Stage 1 and Stage 1.5 caches stay valid, whichever model reads the text.
        #expect(fingerprints(.mlxVLM, "x").stage1 == "3b4526c371cda31fe5029beed3857d190179e359f5fa30ae8e5f1df0feb31cd4")
        #expect(fingerprints(.mlxVLM, "x").stage15 == "6e62a07d46d75768c3713009f6901767f0d4d70e5e4a48fb1c189e086e57ec77")
        // Stage 1.5 v3 feeds Stage 2, including cloud and LAN OCR.
        #expect(fingerprints(.geminiAPI, "gemini-4-hydrogen").stage2 == "245e2a08a00b927ffec48ed4cc9d6c082613e5e15b4459e4e015e6a53c0a92de")
        #expect(fingerprints(.remoteLAN, "qwen3.8:27b").stage2 == "88fea44b65790942e2ec7287d04cad9dcbe5791a9cbbf84d2bb859d952853453")
        // Text that local OCR read before 16d and in 16d, which may be garbled.
        #expect(![
            "83895c9433a5db2720d0afbb767ebb205ba4f58f986d4f6ecc8ec91b64f4ab33",
            "6dd67bdb06c3d34a9b94ea4eb26375a089bd95e8d49ca42acaa670372fe9d72e",
        ].contains(fingerprints(.mlxVLM, "mlx-community/gemma-4-31b-it-4bit").stage2))
        #expect(![
            "b4eba7cf6e08e8fef4eb2b37e949d42f699759e5ce2dae9fffbeda1d6ebcfadd",
            "ccac39d9c52114176e89f568ee2da126f1c94864558bd7b493beef34e47ca9b5",
        ].contains(fingerprints(.remoteLAN, "gemma4:31b").stage2))
        // Pin current OCR fingerprints, including the upstream Stage 1.5 change.
        #expect(fingerprints(.mlxVLM, "mlx-community/gemma-4-31b-it-4bit").stage2 == "ac8075d6b883497ba13a7886cc356d0ed177aca69d79ef73a6a36360fbbe47f5")
        #expect(fingerprints(.mlxVLM, "mlx-community/Qwen3.8-27B-4bit").stage2 == "e44c81a8c8287d3dc0b79809c165669904c3bbce06d7780e13df8bef4a960ae9")
        #expect(fingerprints(.remoteLAN, "gemma4:31b").stage2 == "5800cdc0140f6e74655d6d9ef9f83ab8bfdea34559bc572e8a1b2aea06f66e90")
        // PaddleOCR-VL and Qwen 4 could not read text in the app before 18a.
        #expect(fingerprints(.mlxVLM, "mlx-community/PaddleOCR-VL-1.8-8bit").stage2 != "9f63fdb4f369bca1a3f9a687c06b33b0e81334083097cf18412794478757dd6c")
        #expect(fingerprints(.mlxVLM, "mlx-community/Qwen4-35B-A3B-oQ3e-mtp").stage2 != "5a072625153ff3873b096470ea35f04fabe7e79521e5a45b10677b301303fd29")
    }

    @Test("Translations and QA notes that a local model wrote without thinking are made again, and no others")
    func fingerprintsInvalidateLocalText() {
        let qwen = "mlx-community/Qwen3.8-27B-4bit"
        // The v3 speech fingerprint feeds both translation and QA. Keep rejecting pre-18a local output.
        let cloud = fingerprints()
        #expect(cloud.stage25 == "b6dabfda38e61c2892cfc1f9eb0623f26a049f698995c56bcf81025503bb33a7")
        #expect(cloud.stage35 == "30be0d7cf86697db9e1a5a0024a0b1b1b19f050aeaa9dde8b6869ee18db234c1")
        let server = fingerprints(translator: .remoteLAN, qa: .remoteLAN, textModel: "qwen3.8:27b")
        #expect(server.stage25 == "04a4080d9ccfe117608a47927a3a6ae9a823dd59d611fb81022ed37d8e877c21")
        #expect(server.stage35 == "f743eef89dabb14c87b0e40b0a701247fa4cf8a6d636fe56c1d07de885b5051e")

        let local = fingerprints(translator: .localLLM, qa: .localLLM, textModel: qwen)
        #expect(local.stage25 != "b7e5e67ea3caa97a063d4748e85f21a326cc6cc49d511b2751f84832326f55dc")
        #expect(local.stage35 != "ec418aa25057012260555e62826a2898e387afd8ac6c515888121308c151fbb3")
        #expect((local.stage1, local.stage15, local.stage2) == (cloud.stage1, cloud.stage15, cloud.stage2))
        // A local QA model alone leaves the translation it checks in place.
        let localQA = fingerprints(qa: .localLLM, textModel: qwen)
        #expect(localQA.stage25 == "794a3d83bb50ddb378cc233609560f0a168efc239e3164e4f3a2e619313d5c20")
        #expect(localQA.stage35 != "8d4aaafcefb36cc743c6aa7c1e10af6a7c395f8818d2a21983ba768e42b4142f")
    }
}
