import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("S-037 Japanese ASR Model Catalog & Guardrails")
struct ASRModelCapabilitiesTests {
    @Test("Resolves all 5 Japanese ASR models with strict per-model guardrails and zero Parakeet entries")
    func resolvesAllJapaneseASRModels() {
        let audioRepos = LocalModelSpec.audioCatalog.map(\.repoID)
        #expect(audioRepos.contains(ASRModelCapabilities.kotobaV22RepoID))
        #expect(audioRepos.contains(ASRModelCapabilities.whisperLargeV3TurboRepoID))
        #expect(audioRepos.contains(ASRModelCapabilities.animeWhisperRepoID))
        #expect(audioRepos.contains(ASRModelCapabilities.qwen3ASRAnimeRepoID))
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

        // 2. litagin/anime-whisper — hard-blocks initial_prompt and enforces VAD <= 28 s + no_repeat_ngram_size=5
        let anime = ASRModelCapabilities.resolve(forModelID: ASRModelCapabilities.animeWhisperRepoID)
        #expect(anime.blocksInitialPrompt)
        #expect(anime.forcesVADPreSegmentation)
        #expect(anime.maxVADSegmentSeconds == 28)
        #expect(!anime.conditionOnPreviousText)
        #expect(anime.noRepeatNgramSize == 5)
        #expect(anime.isWarningTone)
        #expect(ASRModelCapabilities.sanitizedInitialPrompt("Veda, Celestial Being", forModelID: ASRModelCapabilities.animeWhisperRepoID) == nil)
        #expect(ASRModelCapabilities.sanitizedInitialPrompt("Veda, Celestial Being", forModelID: ASRModelCapabilities.kotobaV22RepoID) == "Veda, Celestial Being")

        // 3. Qwen3-ASR 1.7B JA Anime
        let qwen3 = ASRModelCapabilities.resolve(forModelID: ASRModelCapabilities.qwen3ASRAnimeRepoID)
        #expect(qwen3.preferredBackend == .qwen3ASRHF)
        #expect(qwen3.forcesVADPreSegmentation)
        #expect(qwen3.maxVADSegmentSeconds == 28)
        #expect(qwen3.requiresTrustRemoteCode)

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
        #expect(moss.preferredBackend == .mossDiarizeHF)
        #expect(moss.requiresTrustRemoteCode)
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
        #expect(decoded.stage15Model == "litagin/anime-whisper")
        #expect(decoded.stage15KotobaSilencePadding)
    }
}
