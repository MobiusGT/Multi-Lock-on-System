import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("EngineRegistry & KeychainStore")
struct EngineRegistryTests {
    @Test("Covers all 5 pipeline stages and every specified provider")
    func coversAllStagesAndProviders() {
        #expect(PipelineStage.allCases.count == 5)
        #expect(Stage1Engine.allCases == [.appleVision, .paddleOCR, .frameDelta])
        #expect(Stage15STTEngine.allCases == [.appleSpeechAnalyzer, .mlxWhisper, .whisperCpp, .fasterWhisper, .cloudSTT, .remoteLAN, .disabled])
        #expect(Stage2VisionEngine.allCases == [.geminiAPI, .openAICustomVision, .mlxVLM, .ollamaLlamaCpp, .remoteLAN, .paddleOCR])
        #expect(GeminiMediaResolution.allCases == [.medium, .high, .ultraHigh])
        #expect(RomanizerEngine.allCases == [.deterministic, .llm, .disabled])
        #expect(TranslatorEngine.allCases == [.appleFoundationModels, .cloudLLM, .localLLM, .remoteLAN, .deepl, .disabled])
        #expect(Stage35QAEngine.allCases == [.appleFoundationModels, .disabled, .geminiAPI, .openAICustom, .localLLM, .remoteLAN])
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
        #expect(EngineRegistry.requiredExtras(for: offline24) == [.audioHF, .mlxVLM, .mlxLM, .romanize])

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

    @Test("Only native and explicitly disabled stages need no evidence")
    func nativeAndDisabled() {
        var config = EngineRegistry.configuration(for: .fastDraft)
        let context = EngineReadinessContext()
        #expect(EngineRegistry.readiness(for: .stage1CueDetection, config: config, context: context).status.isReady)
        #expect(EngineRegistry.readiness(for: .stage35TranslationQA, config: config, context: context).status == .disabled)
        config.stage1Engine = .paddleOCR
        #expect(EngineRegistry.readiness(for: .stage1CueDetection, config: config, context: context).status == .packageNotInstalled)
    }

    @Test("RapidOCR requires its bundled weights and PaddleOCR-VL needs separate MLX weights")
    func paddle() {
        var c = EngineRegistry.configuration(for: .fastDraft)
        var context = EngineReadinessContext()
        func status() -> EngineReadinessStatus {
            EngineRegistry.readiness(for: .stage2VisionOCR, config: c, context: context).status
        }
        #expect(status() == .packageNotInstalled)
        context.worker.extras.insert(.paddle)
        #expect(status() == .weightsNotDownloaded)
        context.worker.hasRapidOCRWeights = true
        #expect(status().isReady)
        c.stage2Engine = .mlxVLM
        c.stage2Model = "mlx-community/PaddleOCR-VL-1.8-8bit"
        #expect(status() == .packageNotInstalled)
        context.worker.extras.insert(.mlxVLM)
        #expect(status() == .weightsNotDownloaded)
        context.verifiedModels.insert(c.stage2Model)
        #expect(status().isReady)
        context.worker.extras.remove(.mlxVLM)
        #expect(status() == .packageNotInstalled)
    }

    @Test("ASR requires the selected model's exact runtime", arguments: LocalModelSpec.audioCatalog)
    func localAudio(spec: LocalModelSpec) {
        var c = EngineRegistry.configuration(for: .localOffline)
        c.stage15Model = spec.repoID
        var context = EngineReadinessContext()
        func status() -> EngineReadinessStatus {
            EngineRegistry.readiness(for: .stage15AudioSTT, config: c, context: context).status
        }
        #expect(status() == .packageNotInstalled)
        context.worker.extras.insert(spec.requiredExtra)
        #expect(status() == .weightsNotDownloaded)
        context.verifiedModels.insert(spec.repoID)
        #expect(status().isReady)
        c.stage15Engine = .fasterWhisper
        #expect(status() == .packageNotInstalled)
        c.stage15Engine = .whisperCpp
        #expect(status() == .packageNotInstalled)
    }

    @Test("Cloud key failures and independent QA credentials cannot be masked by other roles")
    func cloud() {
        var c = EngineConfiguration()
        var context = EngineReadinessContext()
        func status(_ stage: PipelineStage) -> EngineReadinessStatus {
            EngineRegistry.readiness(for: stage, config: c, context: context).status
        }
        for stage in [PipelineStage.stage15AudioSTT, .stage2VisionOCR, .stage35TranslationQA] {
            #expect(status(stage) == .apiKeyMissing)
        }
        c.stage2Engine = .openAICustomVision
        c.stage35Engine = .openAICustom
        c.romanizerEngine = .disabled
        c.translatorEngine = .deepl
        context.keys = [.openAICustom]
        #expect(status(.stage35TranslationQA) == .apiKeyMissing)
        #expect(status(.stage25Enrichment) == .apiKeyMissing)
        #expect(status(.stage2VisionOCR).isReady)
        context.failedKeys.insert(.openAICustom)
        #expect(status(.stage2VisionOCR) == .authFailed)
        context.keys.insert(.translationQA)
        #expect(status(.stage35TranslationQA).isReady)
    }

    @Test("Local servers require a fresh positive list with the exact selected model",
          arguments: ["http://localhost:11434", "http://127.0.0.1:1234/v1", "http://[::1]:8080/v1"])
    func localServer(url: String) throws {
        var c = EngineConfiguration()
        c.stage2Engine = .ollamaLlamaCpp
        c.stage2Model = "local-model"
        var context = EngineReadinessContext()
        func status() -> EngineReadinessStatus {
            EngineRegistry.readiness(for: .stage2VisionOCR, config: c, context: context).status
        }
        #expect(status() == .notConfigured)
        c.stage2CustomBaseURL = url
        let endpoint = try #require(context.endpoints(for: [.stage2VisionOCR], config: c).first)
        #expect(status() == .notVerified)
        context.probes[endpoint] = .offline
        #expect(status() == .serverOffline)
        context.probes[endpoint] = .connected(["local-model-2"])
        #expect(status() == .modelNotPulled)
        context.probes[endpoint] = .connected([c.stage2Model])
        #expect(status().isReady)
        c.stage2Model = "changed"
        #expect(status() == .modelNotPulled)
        c.stage2CustomBaseURL = "http://localhost:8888/v1"
        #expect(status() == .notVerified)
    }

    @Test("LAN discovery history cannot replace a live probe, even for the Romanizer")
    func lan() throws {
        var c = EngineConfiguration()
        c.romanizerEngine = .llm
        c.translatorEngine = .remoteLAN
        c.stage15Engine = .remoteLAN
        c.stage2Engine = .remoteLAN
        c.stage35Engine = .remoteLAN
        var context = EngineReadinessContext()
        let profile = RemoteServerProfile(name: "Test", baseURL: "http://192.168.1.4:8000/v1", kind: .openAICompatible,
                                          discoveredModels: ["cached"], lastCheckedSummary: "Connected")
        context.profiles = [profile]
        let stages = Array(PipelineStage.allCases.dropFirst())
        func check(_ expected: EngineReadinessStatus) {
            for stage in stages {
                #expect(EngineRegistry.readiness(for: stage, config: c, context: context).status == expected)
            }
        }
        check(.notConfigured)
        c.stage15RemoteServerID = profile.id
        c.stage2RemoteServerID = profile.id
        c.stage25RemoteServerID = profile.id
        c.stage35RemoteServerID = profile.id
        check(.notTested)
        let targets = context.endpoints(for: stages, config: c)
        #expect(targets.count == 1)
        let endpoint = try #require(targets.first)
        context.probes[endpoint] = .offline
        check(.unreachable)
        context.probes[endpoint] = .authFailed
        check(.authFailed)
        context.probes[endpoint] = .connected([])
        check(.ready(nil))
        context.profiles[0].baseURL = "http://192.168.1.5"
        check(.notTested)
        let request = try #require(RemoteServerDiscovery.makeDiscoveryRequest(for: profile))
        #expect(request.timeoutInterval == 2)
    }

    @Test("Romanizer checks dictionary evidence or a compatible LLM")
    func romanizer() {
        var c = EngineConfiguration()
        var context = EngineReadinessContext()
        func status() -> EngineReadinessStatus {
            EngineRegistry.readiness(for: .stage25Enrichment, config: c, context: context).status
        }
        c.translatorEngine = .disabled
        #expect(status() == .packageNotInstalled)
        context.worker.extras.insert(.romanize)
        #expect(status() == .weightsNotDownloaded)
        context.worker.hasDictionary = true
        #expect(status().isReady)
        c.romanizerEngine = .llm
        #expect(status() == .notConfigured)
        c.translatorEngine = .deepl
        context.keys.insert(.deepl)
        #expect(status() == .notConfigured)
        c.translatorEngine = .cloudLLM
        #expect(status() == .apiKeyMissing)
        context.keys.insert(.gemini)
        #expect(status().isReady)
        c.translatorEngine = .localLLM
        #expect(status() == .packageNotInstalled)
        context.worker.extras.insert(.mlxVLM)
        #expect(status() == .packageNotInstalled)
        context.worker.extras.insert(.mlxLM)
        #expect(status() == .weightsNotDownloaded)
        context.verifiedModels.insert(c.translatorModel)
        #expect(status().isReady)
    }

    @Test("Every local package Stage 2.5 can require is an installable Dependencies entry with the same label",
          arguments: TranslatorEngine.allCases, RomanizerEngine.allCases)
    func stage25Dependencies(translator: TranslatorEngine, romanizer: RomanizerEngine) throws {
        var c = EngineConfiguration()
        c.translatorEngine = translator
        c.romanizerEngine = romanizer
        c.geminiDailyQuotaAction = .fallbackLocalOrLAN
        var context = EngineReadinessContext()
        context.keys = Set(APIKeyAccount.allCases)
        context.foundationAvailability = .available
        let extras = context.requirements(for: .stage25Enrichment, config: c).compactMap { requirement -> WorkerExtra? in
            if case .local(let extra, _) = requirement { return extra }
            return nil
        }
        #expect(extras.contains(.mlxLM) || translator != .localLLM)
        #expect(!extras.contains(.mlxVLM))
        for extra in extras {
            // Settings > Dependencies lists `WorkerExtra.allCases` by `title` and installs by `rawValue`.
            #expect(WorkerExtra.allCases.contains(extra))
            let check = context.evaluate(.local(extra, model: nil))
            #expect(check.status == .packageNotInstalled)
            #expect(check.needsDependencies)
            #expect(check.detail.contains(extra.title))
        }
        if translator == .localLLM && romanizer != .deterministic {
            let check = EngineRegistry.readiness(for: .stage25Enrichment, config: c, context: context)
            #expect(check.detail.contains("Local Text LLM (mlx-lm)"))
            #expect(check.detail.contains("Settings > Dependencies"))
        }
    }

    @Test("Escalation, MOSS and opt-in WavLM stitching guard otherwise-ready stages")
    func auxiliaryEngines() {
        var c = EngineConfiguration()
        var context = EngineReadinessContext()
        context.keys = [.gemini]
        c.enableStage2Escalation = true
        c.stage2EscalationProvider = .remoteLAN
        #expect(EngineRegistry.readiness(for: .stage2VisionOCR, config: c, context: context).status == .notConfigured)
        c.geminiTranscribeEnableDiarization = false
        c.stage15EnableMossSecondPass = true
        func status() -> EngineReadinessStatus {
            EngineRegistry.readiness(for: .stage15AudioSTT, config: c, context: context).status
        }
        #expect(status() == .packageNotInstalled)
        context.worker.extras.insert(.audioHF)
        #expect(status() == .weightsNotDownloaded)
        context.verifiedModels.insert(ASRModelCapabilities.mossDiarizeRepoID)
        #expect(status().isReady)
        context.requireWavLM = true
        #expect(status() == .packageNotInstalled)
        context.worker.extras.insert(.diarization)
        #expect(status() == .weightsNotDownloaded)
        context.verifiedModels.insert(LocalModelSpec.wavLMRepoID)
        #expect(status().isReady)
    }

    @Test("Preflight names the first enabled blocker and leaves unrelated stages alone")
    func preflight() throws {
        var c = EngineRegistry.configuration(for: .fastDraft)
        var context = EngineReadinessContext()
        let stages: [PipelineStage] = [.stage1CueDetection, .stage15AudioSTT, .stage2VisionOCR]
        let issue = try #require(EngineRegistry.firstIssue(in: stages, config: c, context: context))
        #expect(issue.status.needsDependencies)
        #expect(issue.detail.contains("RapidOCR"))
        #expect(EngineRegistry.firstIssue(in: [.stage1CueDetection], config: c, context: context) == nil)
        c.stage2Engine = .geminiAPI
        c.geminiDailyQuotaAction = .fallbackLocalOrLAN
        context.keys.insert(.gemini)
        #expect(EngineRegistry.firstIssue(in: stages, config: c, context: context)?.status == .packageNotInstalled)
        context.worker.extras.insert(.mlxVLM)
        context.verifiedModels.insert(context.visionFallback)
        #expect(EngineRegistry.firstIssue(in: stages, config: c, context: context) == nil)
    }

    @Test("A custom endpoint never inherits a cloud key or a different profile's probe")
    func customEndpoint() throws {
        var c = EngineConfiguration()
        c.stage2Engine = .openAICustomVision
        c.stage2CustomBaseURL = "http://192.168.1.17:8000/v1"
        var context = EngineReadinessContext()
        context.keys.insert(.openAICustom)
        let endpoint = try #require(context.primaryEndpoint(for: .stage2VisionOCR, config: c))
        let other = try #require(EngineEndpoint(baseURL: endpoint.baseURL, kind: endpoint.kind, profileID: UUID()))
        context.probes[other] = .connected([c.stage2Model])
        #expect(EngineRegistry.readiness(for: .stage2VisionOCR, config: c, context: context).status == .notTested)
        context.probes[endpoint] = .authFailed
        #expect(EngineRegistry.readiness(for: .stage2VisionOCR, config: c, context: context).status == .authFailed)
        c.stage2CustomBaseURL = "https://api.anthropic.com"
        context.keys.removeAll()
        #expect(EngineRegistry.readiness(for: .stage2VisionOCR, config: c, context: context).status == .apiKeyMissing)
    }
}
