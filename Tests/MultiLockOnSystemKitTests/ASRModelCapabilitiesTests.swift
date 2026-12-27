import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("S-037 Japanese ASR Model Catalog & Guardrails")
struct ASRModelCapabilitiesTests {
    @Test("Resolves Japanese ASR models with strict per-model guardrails and zero Parakeet entries")
    func resolvesAllJapaneseASRModels() {
        let audioRepos = LocalModelSpec.audioCatalog.map(\.repoID)
        #expect(audioRepos.contains(ASRModelCapabilities.kotobaV22RepoID))
        #expect(audioRepos.contains(ASRModelCapabilities.whisperLargeV3TurboRepoID))
        #expect(audioRepos.contains(ASRModelCapabilities.animeWhisperRepoID))
        #expect(audioRepos.contains(ASRModelCapabilities.qwen3ASRMLXRepoID))
        #expect(!audioRepos.contains(ASRModelCapabilities.retiredQwen3ASRHFRepoID))
        #expect(audioRepos.contains(ASRModelCapabilities.haasMLXRepoID))
        #expect(audioRepos.contains(ASRModelCapabilities.mossDiarizeRepoID))
        #expect(!audioRepos.contains { $0.lowercased().contains("parakeet") })

        // 1. Kotoba Whisper v2.2
        let kotoba = ASRModelCapabilities.resolve(forModelID: ASRModelCapabilities.kotobaV22RepoID)
        #expect(kotoba.modelFamilyID == "kotoba-whisper-v2.2")
        #expect(kotoba.preferredBackend == .transformersWhisper)
        #expect(kotoba.forcesVADPreSegmentation)
        #expect(!kotoba.conditionOnPreviousText)
        #expect(kotoba.defaultSilencePaddingSeconds == 0.5)
        #expect(!kotoba.blocksInitialPrompt)

        // 2. mobiusNT/anime-whisper-mlx — hard-blocks initial_prompt and enforces VAD <= 28 s
        let anime = ASRModelCapabilities.resolve(forModelID: ASRModelCapabilities.animeWhisperRepoID)
        #expect(anime.preferredBackend == .mlxWhisper)
        #expect(!anime.supportsWordTimestamps, "Its times come from the voice detection")
        #expect(anime.blocksInitialPrompt)
        #expect(anime.forcesVADPreSegmentation)
        #expect(anime.maxVADSegmentSeconds == 28)
        #expect(!anime.conditionOnPreviousText)
        #expect(anime.noRepeatNgramSize == nil, "mlx-whisper has no such setting")
        #expect(ASRModelCapabilities.resolve(forModelID: "someone/anime-whisper-finetune").noRepeatNgramSize == 5)
        #expect(anime.isWarningTone)
        #expect(ASRModelCapabilities.sanitizedInitialPrompt("Veda, Celestial Being", forModelID: ASRModelCapabilities.animeWhisperRepoID) == nil)
        #expect(ASRModelCapabilities.sanitizedInitialPrompt("Veda, Celestial Being", forModelID: ASRModelCapabilities.kotobaV22RepoID) == "Veda, Celestial Being")

        // 3. Qwen3-ASR 1.7B JA Anime (MLX; retired HF ID resolves to MLX with zero trust_remote_code)
        let qwen3 = ASRModelCapabilities.resolve(forModelID: ASRModelCapabilities.qwen3ASRMLXRepoID)
        #expect(qwen3.preferredBackend == .qwen3ASRMLX)
        #expect(qwen3.forcesVADPreSegmentation)
        #expect(qwen3.maxVADSegmentSeconds == 28)
        #expect(!qwen3.requiresTrustRemoteCode)
        #expect(qwen3.requiresPerCueSlicing)
        let qwen3Migrated = ASRModelCapabilities.resolve(forModelID: ASRModelCapabilities.retiredQwen3ASRHFRepoID)
        #expect(qwen3Migrated.preferredBackend == .qwen3ASRMLX)
        #expect(!qwen3Migrated.requiresTrustRemoteCode)

        // 4. Haas-ja v1.0 MLX vs Linux/CUDA official repo
        let haasMLX = ASRModelCapabilities.resolve(forModelID: ASRModelCapabilities.haasMLXRepoID, engine: .mlxWhisper)
        #expect(haasMLX.preferredBackend == .haasMLX)
        #expect(!haasMLX.isLinuxCUDAOnly)
        #expect(ASRModelCapabilities.localPlatformBlockReason(modelID: ASRModelCapabilities.haasMLXRepoID, engine: .mlxWhisper) == nil)

        let haasCUDALocal = ASRModelCapabilities.resolve(forModelID: ASRModelCapabilities.haasOfficialCUDARepoID, engine: .mlxWhisper)
        #expect(haasCUDALocal.isLinuxCUDAOnly)
        #expect(haasCUDALocal.appleSiliconAlternativeRepoID == ASRModelCapabilities.haasMLXRepoID)
        let blockReason = ASRModelCapabilities.localPlatformBlockReason(
            modelID: ASRModelCapabilities.haasOfficialCUDARepoID,
            engine: .mlxWhisper
        )
        #expect(blockReason?.contains("Linux/CUDA") == true)
        #expect(blockReason?.contains(ASRModelCapabilities.haasMLXRepoID) == true)
        // Allowed when routed to Remote LAN server
        #expect(ASRModelCapabilities.localPlatformBlockReason(modelID: ASRModelCapabilities.haasOfficialCUDARepoID, engine: .remoteLAN) == nil)

        // 5. MOSS Transcribe-Diarize JA Anime (0.9B)
        let moss = ASRModelCapabilities.resolve(forModelID: ASRModelCapabilities.mossDiarizeRepoID, engine: .mlxWhisper)
        #expect(moss.preferredBackend == .mossDiarizeMLX)
        #expect(!moss.requiresTrustRemoteCode, "mlx-audio has the model built in")
        #expect(moss.recommendedChunkSeconds == 120)
        #expect(moss.minChunkSeconds == 60)
        #expect(moss.maxChunkSeconds == 180)
        #expect(moss.repetitionPenalty == 1.10)
        #expect(moss.requiresGreedyDecoding)
        #expect(moss.supportsNativeDiarization)
    }

    @Test("EngineConfiguration defaults to gemini-transcribe-1, kotoba-whisper-v2.2 offline, with backward-compatible Kotoba silence padding")
    func engineConfigDefaultsAndMigration() throws {
        let fresh = EngineConfiguration()
        #expect(fresh.stage15Engine == .cloudSTT)
        #expect(fresh.stage15Model == GeminiModelCatalog.defaultCloudSTTModelID)
        #expect(EngineRegistry.configuration(for: .localOffline).stage15Model == ASRModelCapabilities.kotobaV22RepoID)
        #expect(fresh.stage15KotobaSilencePadding)

        let legacyJSON = Data(#"{"stage15Engine":"mlxWhisper","stage15Model":"litagin/anime-whisper"}"#.utf8)
        let decoded = try JSONDecoder().decode(EngineConfiguration.self, from: legacyJSON)
        #expect(decoded.stage15Model == "mobiusNT/anime-whisper-mlx")
        #expect(decoded.stage15KotobaSilencePadding)
    }

    @Test("18i/20n-QA4: a saved PyTorch speech model becomes the one for MLX, but a server keeps its own", arguments: [
        ("litagin/anime-whisper", "mobiusNT/anime-whisper-mlx"),
        ("jaykwok/MOSS-Transcribe-Diarize-JA-Anime", "mobiusNT/MOSS-Transcribe-Diarize-JA-Anime-MLX-bf16"),
        ("jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf", "mobiusNT/Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16"),
    ])
    func legacySpeechModels(old: String, new: String) throws {
        func load(_ engine: Stage15STTEngine) throws -> EngineConfiguration {
            var saved = EngineConfiguration()
            (saved.stage15Engine, saved.stage15Model) = (engine, old)
            return try JSONDecoder().decode(EngineConfiguration.self, from: JSONEncoder().encode(saved))
        }
        var local = try load(.mlxWhisper)
        #expect(local.stage15Model == new)
        #expect(local.takeModelMigrationNotice() == "\(old) → \(new)")
        // Nothing is on this Mac yet, so the picker names the model and says so instead of choosing another one.
        func choices(installed: Set<String>) -> LocalModelChoices {
            LocalModelChoices(role: .speechToText, saved: local.stage15Model, statuses: LocalModelSpec.audioCatalog.map {
                LocalModelStatus(
                    spec: $0, directoryURL: URL(filePath: "/tmp"), presence: installed.contains($0.repoID) ? .verified : .notDownloaded,
                    sizeBytes: 1, fileCount: 1
                )
            })
        }
        let missing = choices(installed: [ASRModelCapabilities.kotobaV22RepoID])
        #expect(missing.state == .savedIsMissing && missing.installedIDs == [ASRModelCapabilities.kotobaV22RepoID])
        #expect(missing.missingTitle.hasSuffix("(MLX) (Not Installed)"))
        // All migrated MLX models are offered once installed, ordered by RAM.
        let installedSet = Set([ASRModelCapabilities.animeWhisperRepoID, ASRModelCapabilities.mossDiarizeRepoID, new])
        let readyChoices = choices(installed: installedSet)
        #expect(Set(readyChoices.installedIDs) == installedSet && readyChoices.state == .ready)
        var remote = try load(.remoteLAN)
        #expect(remote.stage15Model == old)
        #expect(remote.takeModelMigrationNotice() == nil)
    }

    @Test("18i: MOSS on this Mac needs mlx-audio, and MOSS on a server keeps the name that the server knows")
    func mossRoutes() {
        #expect(WorkerExtra.audio.modules == ["mlx_whisper", "mlx_audio"])
        #expect(Stage15STTEngine.remoteLAN.recommendedModels.contains("jaykwok/MOSS-Transcribe-Diarize-JA-Anime"))
        #expect(!Stage15STTEngine.remoteLAN.recommendedModels.contains(ASRModelCapabilities.mossDiarizeRepoID))
        var config = EngineConfiguration()
        config.stage15Engine = .mlxWhisper
        for model in [ASRModelCapabilities.animeWhisperRepoID, ASRModelCapabilities.mossDiarizeRepoID, ASRModelCapabilities.qwen3ASRMLXRepoID] {
            config.stage15Model = model
            var context = EngineReadinessContext()
            context.worker.extras = [.audio]
            #expect(EngineRegistry.readiness(for: .stage15AudioSTT, config: config, context: context).status == .weightsNotDownloaded)
            context.verifiedModels.insert(model)
            #expect(EngineRegistry.readiness(for: .stage15AudioSTT, config: config, context: context).status.isReady)
        }
    }

    @Test("Qwen3 on MLX uses Japanese cast names and glossary terms only with preset vocabulary enabled")
    func qwenSpeech() throws {
        let repo = ASRModelCapabilities.qwen3ASRMLXRepoID
        let spec = try #require(LocalModelSpec.audioCatalog.first { $0.repoID == repo })
        let path = "/models/" + spec.directoryName
        let model = ASRModelCapabilities.resolve(forModelID: path)
        #expect(model.preferredBackend == .qwen3ASRMLX && !model.requiresTrustRemoteCode)
        #expect(model.forcesVADPreSegmentation && model.maxVADSegmentSeconds == 28 && !model.supportsWordTimestamps)
        #expect(ASRModelCapabilities.resolve(forModelID: repo, engine: .remoteLAN).preferredBackend == .remoteLAN)
        let preset = ShowPresetSnapshot(
            sourceLanguage: "jpn", bottomZone: .defaultBottomZone, hasTopZone: false, topZone: .defaultTopZone,
            exclusionMasks: [], styleSampleFilenames: [], timingRules: .default, glossaryEntries: [.init(term: "桜駅")],
            characterSheet: .init(characters: [.init(canonicalName: "Haru", japaneseName: "春")])
        )
        var config = EngineConfiguration()
        config.stage15Engine = .mlxWhisper
        #expect(config.sttVocabulary(preset: preset, model: path) == ["春", "桜駅"])
        #expect(config.sttVocabulary(preset: preset, model: ASRModelCapabilities.animeWhisperRepoID).isEmpty)
        config.sttIncludeGlossaryInVocabulary = false
        #expect(config.sttVocabulary(preset: preset, model: repo).isEmpty)
    }
}
