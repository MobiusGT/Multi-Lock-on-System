import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("EngineRegistry & KeychainStore")
struct EngineRegistryTests {
    @Test("Covers all 5 pipeline stages and every specified provider")
    func coversAllStagesAndProviders() {
        #expect(PipelineStage.allCases.count == 5)
        #expect(Stage1Engine.allCases == [.appleVision, .paddleOCR, .frameDelta])
        #expect(Stage15STTEngine.allCases == [.mlxWhisper, .whisperCpp, .fasterWhisper, .cloudSTT, .remoteLAN, .disabled])
        #expect(Stage2VisionEngine.allCases == [.geminiAPI, .openAICustomVision, .mlxVLM, .ollamaLlamaCpp, .remoteLAN, .paddleOCR])
        #expect(GeminiMediaResolution.allCases == [.medium, .high, .ultraHigh])
        #expect(RomanizerEngine.allCases == [.deterministic, .llm, .disabled])
        #expect(TranslatorEngine.allCases == [.cloudLLM, .localLLM, .remoteLAN, .deepl, .disabled])
        #expect(Stage35QAEngine.allCases == [.disabled, .geminiAPI, .openAICustom, .localLLM, .remoteLAN])
    }

    @Test("Keychain store uses canonical service identifier and persists/deletes secrets cleanly")
    func keychainStoreRoundTrip() throws {
        let store = InMemorySecretStore()
        #expect(store.serviceName == "com.mobiusgt.multi-lock-on-system")
        #expect(MacOSKeychainStore().serviceName == "com.mobiusgt.multi-lock-on-system")

        #expect(try store.read(account: .gemini) == nil)
        try store.save("  test-gemini-secret-123  ", account: .gemini)
        #expect(try store.read(account: .gemini) == "test-gemini-secret-123")

        // Saving whitespace clears secret safely
        try store.save("   ", account: .gemini)
        #expect(try store.read(account: .gemini) == nil)

        try store.save("qa-key", account: .translationQA)
        try store.delete(account: .translationQA)
        #expect(try store.read(account: .translationQA) == nil)
    }

    @Test("EngineConfiguration JSON never contains API key secrets")
    func configurationSerializationContainsNoSecrets() throws {
        let config = EngineRegistry.configuration(for: .maxAccuracy)
        let data = try JSONEncoder().encode(config)
        let json = try #require(String(data: data, encoding: .utf8))
        #expect(!json.lowercased().contains("apikey"))
        #expect(!json.lowercased().contains("secret"))
    }

    @Test("Pipeline presets map deterministically and detect Custom modifications")
    func presetMappingAndCustomDetection() {
        let maxAcc = EngineRegistry.configuration(for: .maxAccuracy)
        #expect(maxAcc.stage1Engine == .appleVision)
        #expect(maxAcc.stage15Engine == .cloudSTT)
        #expect(maxAcc.stage15Model == "gemini-transcribe-1")
        #expect(maxAcc.stage2Engine == .geminiAPI)
        #expect(maxAcc.stage2Model == "gemini-4-hydrogen")
        #expect(maxAcc.stage2GeminiThinkingLevel == .low)
        #expect(maxAcc.stage35Model == "gemini-4-hydrogen")
        #expect(maxAcc.stage35GeminiThinkingLevel == .medium)
        #expect(maxAcc.stage2MediaResolution == .high)
        #expect(EngineRegistry.matchingPreset(for: maxAcc) == .maxAccuracy)

        let offline24 = EngineRegistry.configuration(for: .localOffline, visionBudgetGB: 24.0)
        #expect(offline24.stage2Engine == .mlxVLM)
        #expect(offline24.stage2Model == "mlx-community/Qwen3.8-27B-4bit")
        #expect(offline24.translatorEngine == .localLLM)
        #expect(EngineRegistry.matchingPreset(for: offline24) == .localOffline)
        #expect(EngineRegistry.requiredExtras(for: offline24) == [.audio, .mlxVLM, .romanize])

        let offline12 = EngineRegistry.configuration(for: .localOffline, visionBudgetGB: 12.0)
        #expect(offline12.stage2Model == "mlx-community/gemma-4-12b-it-4bit")

        let offline48 = EngineRegistry.configuration(for: .localOffline, visionBudgetGB: 48.0)
        #expect(offline48.stage2Model == "mlx-community/Qwen4-35B-A3B-oQ6e-mtp")

        let fast = EngineRegistry.configuration(for: .fastDraft)
        #expect(fast.stage15Engine == .disabled)
        #expect(fast.stage2Engine == .paddleOCR)
        #expect(EngineRegistry.matchingPreset(for: fast) == .fastDraft)
        #expect(EngineRegistry.requiredExtras(for: fast) == [.paddle])

        var custom = maxAcc
        custom.stage2Engine = .ollamaLlamaCpp
        #expect(EngineRegistry.matchingPreset(for: custom) == .custom)
        #expect(EngineRegistry.requiredTools(for: maxAcc).contains(.ffmpeg))
        #expect(EngineRegistry.requiredTools(for: maxAcc).contains(.ffprobe))
        #expect(EngineRegistry.requiredTools(for: maxAcc).contains(.uv))
    }

    @Test("Readiness evaluates API Key Missing, Not Downloaded, Loaded in RAM, Disabled, and Ready")
    func evaluatesReadinessStatuses() {
        let maxAcc = EngineRegistry.configuration(for: .maxAccuracy)
        #expect(
            EngineRegistry.readiness(
                for: .stage2VisionOCR,
                config: maxAcc,
                hasAPIKey: { _ in false },
                isLocalModelDownloaded: { _ in true }
            ) == .apiKeyMissing
        )
        #expect(
            EngineRegistry.readiness(
                for: .stage15AudioSTT,
                config: maxAcc,
                hasAPIKey: { _ in false },
                isLocalModelDownloaded: { _ in true }
            ) == .apiKeyMissing
        )
        let localOffline = EngineRegistry.configuration(for: .localOffline)
        #expect(
            EngineRegistry.readiness(
                for: .stage15AudioSTT,
                config: localOffline,
                hasAPIKey: { _ in true },
                isLocalModelDownloaded: { _ in false }
            ) == .notDownloaded
        )
        #expect(
            EngineRegistry.readiness(
                for: .stage15AudioSTT,
                config: localOffline,
                hasAPIKey: { _ in true },
                isLocalModelDownloaded: { _ in true },
                loadedStages: [.stage15AudioSTT]
            ) == .loadedInRAM
        )
        #expect(
            EngineRegistry.readiness(
                for: .stage35TranslationQA,
                config: EngineRegistry.configuration(for: .fastDraft),
                hasAPIKey: { _ in false },
                isLocalModelDownloaded: { _ in false }
            ) == .disabled
        )
    }
}
