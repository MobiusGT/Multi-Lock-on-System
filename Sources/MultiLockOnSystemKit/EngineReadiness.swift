import Foundation
import FoundationModels

/// Immutable evidence from a passive query. A language match alone cannot establish installation.
public struct SpeechInventory: Sendable {
    private let supported: Set<String>
    private let installed: Set<String>

    public init(supported: [Locale], installed: [Locale]) {
        self.supported = Set(supported.map { $0.identifier(.bcp47) })
        self.installed = Set(installed.map { $0.identifier(.bcp47) })
    }

    public func check(_ identifier: String) -> EngineCheck {
        let locale = Locale(identifier: identifier).identifier(.bcp47)
        guard supported.contains(locale) else {
            return EngineCheck(.unsupportedLocale, "SpeechAnalyzer does not support \(identifier). Choose a different language hint or STT engine.")
        }
        guard installed.contains(locale) else {
            return EngineCheck(.weightsNotDownloaded, "Choose Download Speech Model for \(locale) in Engines & Pipeline.",
                               speechDownloadLocale: locale)
        }
        return EngineCheck(.ready(nil))
    }
}

public struct EngineCheck: Equatable, Sendable {
    public let status: EngineReadinessStatus
    public let detail: String

    public let speechDownloadLocale: String?
    public var needsDependencies: Bool { status.needsDependencies && speechDownloadLocale == nil }

    public init(_ status: EngineReadinessStatus, _ detail: String = "", speechDownloadLocale: String? = nil) {
        self.speechDownloadLocale = speechDownloadLocale
        self.status = status
        self.detail = detail
    }
}

/// Only a current, successful discovery counts. Persisted model suggestions are never probe evidence.
public struct EngineEndpoint: Hashable, Sendable {
    public let profileID: UUID?
    public let baseURL: String
    public let kind: RemoteServerKind

    public init?(baseURL: String, kind: RemoteServerKind, profileID: UUID? = nil) {
        guard let validated = try? RemoteServerDiscovery.validatedBaseURL(baseURL) else { return nil }
        self.baseURL = validated
        self.kind = kind
        self.profileID = profileID
    }

    public var isLocalLLM: Bool {
        guard kind.supportsVisionAndLLM else { return false }
        let host = URL(string: baseURL)?.host()?.lowercased() ?? ""
        return ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
    }

    public enum Probe: Equatable, Sendable {
        case connected([String]), offline, authFailed
    }

    @concurrent
    public func probe(token: String?) async -> Probe {
        let profile = RemoteServerProfile(name: "", baseURL: baseURL, kind: kind)
        guard let request = RemoteServerDiscovery.makeDiscoveryRequest(for: profile, bearerToken: token) else {
            return .authFailed
        }
        do {
            let data = try await BoundedHTTP.data(for: request)
            return .connected(try RemoteServerDiscovery.parseDiscoveredModels(from: data, kind: kind))
        } catch RemoteServerDiscoveryError.httpError(401), RemoteServerDiscoveryError.httpError(403) {
            return .authFailed
        } catch {
            return .offline
        }
    }
}

enum EngineRequirement: Sendable {
    case native, speech(String), foundationModels
    case local(WorkerExtra, model: String?)
    case whisperCLI(String), fasterWhisper(String)
    case cloud(APIKeyAccount)
    case server(EngineEndpoint, model: String, local: Bool)
    case configure(String)
}

/// Build one dependency list for badges, explicit tests, and job preflight. No I/O during evaluation.
public struct EngineReadinessContext: Sendable {
    public var worker = WorkerInstallation()
    public var verifiedModels: Set<String> = []
    public var cTranslateModels: Set<String> = []
    public var keys: Set<APIKeyAccount> = []
    public var failedKeys: Set<APIKeyAccount> = []
    public var profiles: [RemoteServerProfile] = []
    public var probes: [EngineEndpoint: EngineEndpoint.Probe] = [:]
    public var speechInventory: SpeechInventory?
    public var audioLanguageTag: String?
    public var foundationAvailability: SystemLanguageModel.Availability?
    public var sourceLanguage = "jpn"
    public var visionFallback = MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: 24)
    public var llmFallback = MemoryBudgetPolicy.recommendedLocalLLMModelID(forBudgetGB: 24)
    public var requireWavLM = false

    public init() {}

    public func endpoints(for stages: [PipelineStage], config: EngineConfiguration) -> Set<EngineEndpoint> {
        Set(stages.flatMap { requirements(for: $0, config: config) }.compactMap {
            if case .server(let endpoint, _, _) = $0 { return endpoint }
            return nil
        })
    }

    public func primaryAccount(for stage: PipelineStage, config: EngineConfiguration) -> APIKeyAccount? {
        if case .cloud(let account) = primaryProvider(for: stage, config: config) { return account }
        return nil
    }

    public func primaryEndpoint(for stage: PipelineStage, config: EngineConfiguration) -> EngineEndpoint? {
        if case .server(let endpoint, _, _) = primaryProvider(for: stage, config: config) { return endpoint }
        return nil
    }

    private func primaryProvider(for stage: PipelineStage, config: EngineConfiguration) -> EngineRequirement? {
        let list = requirements(for: stage, config: config)
        return list.first { requirement in
            if case .local(.romanize, _) = requirement { return false }
            return true
        }
    }

    public func mastering() -> EngineCheck {
        evaluate(.local(.mastering, model: nil))
    }

    public func textLLM() -> EngineCheck {
        evaluate(.local(.mlxLM, model: nil))
    }

    public func speakerStitching() -> EngineCheck {
        evaluate(.local(.diarization, model: LocalModelSpec.wavLMRepoID))
    }

    public func llmCheck(config: EngineConfiguration) -> EngineCheck {
        evaluate(translator(config, requiresLLM: true))
    }

    func evaluate(_ requirement: EngineRequirement) -> EngineCheck {
        func missing(_ package: String) -> EngineCheck {
            EngineCheck(.packageNotInstalled, "\(package) package not installed.")
        }
        func weights(_ model: String) -> EngineCheck {
            EngineCheck(.weightsNotDownloaded, "\(model) weights not downloaded or incomplete.")
        }
        switch requirement {
        case .native: break
        case .speech(let locale):
            return speechInventory?.check(locale) ?? EngineCheck(.notVerified, "Test Engine to check the speech model for \(locale).")
        case .foundationModels:
            return Self.foundationCheck(foundationAvailability)
        case .configure(let detail): return EngineCheck(.notConfigured, detail)
        case .local(let extra, let model):
            guard worker.extras.contains(extra) else {
                if extra == .mlxLM {
                    return EngineCheck(.packageNotInstalled, "\(extra.title) not installed. Install it in Settings > Dependencies, or select a verified LAN server to use Ollama.")
                }
                return missing(extra.title)
            }
            if extra == .paddle && !worker.hasRapidOCRWeights {
                return EngineCheck(.weightsNotDownloaded, "RapidOCR weights missing. Reinstall the paddle extra.")
            }
            if extra == .romanize && !worker.hasDictionary {
                return EngineCheck(.weightsNotDownloaded, "UniDic dictionary missing. Reinstall the romanize extra.")
            }
            if let model, !verifiedModels.contains(model) { return weights(model) }
        case .whisperCLI(let model):
            guard worker.hasWhisperCLI else { return missing("whisper-cli") }
            guard worker.whisperFiles.contains(model) else {
                return EngineCheck(.weightsNotDownloaded, "Select an absolute path to a downloaded whisper.cpp model.")
            }
        case .fasterWhisper(let model):
            guard worker.hasFasterWhisper else { return missing("faster-whisper") }
            guard cTranslateModels.contains(model) else { return weights("faster-whisper (CTranslate2) " + model) }
        case .cloud(let account):
            guard keys.contains(account) else { return EngineCheck(.apiKeyMissing, "\(account.label) missing.") }
            if failedKeys.contains(account) { return EngineCheck(.authFailed, "\(account.label) authentication failed.") }
        case .server(let endpoint, let model, let local):
            let name = profiles.first { $0.id == endpoint.profileID }?.name ?? (local ? "Local server" : "LAN server")
            guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return EngineCheck(.notConfigured, "Select a model for \(name).")
            }
            switch probes[endpoint] {
            case nil: return EngineCheck(local ? .notVerified : .notTested, "Test \(name) to verify the connection.")
            case .offline: return local ? EngineCheck(.serverOffline, "\(name) offline.") : EngineCheck(.unreachable, "\(name) unreachable.")
            case .authFailed: return EngineCheck(.authFailed, "\(name) authentication failed.")
            case .connected(let models):
                if local && !models.contains(model) {
                    return EngineCheck(.modelNotPulled, "Pull or load \(model) on \(name).")
                }
            }
        }
        return EngineCheck(.ready(nil))
    }

    private func remote(_ id: UUID?, model: String, audio: Bool = false) -> EngineRequirement {
        guard let profile = profiles.first(where: { $0.id == id }),
              audio ? profile.kind.supportsAudioSTT : profile.kind.supportsVisionAndLLM,
              let endpoint = EngineEndpoint(baseURL: profile.baseURL, kind: profile.kind, profileID: profile.id)
        else { return .configure("Select a compatible LAN server and enter its URL.") }
        return .server(endpoint, model: model, local: !audio && endpoint.isLocalLLM)
    }

    public static func foundationCheck(_ availability: SystemLanguageModel.Availability?) -> EngineCheck {
        guard let availability else { return EngineCheck(.notVerified, "Test Engine to check Apple Intelligence.") }
        switch availability {
        case .available: return EngineCheck(.ready(nil))
        case .unavailable(let reason):
            switch reason {
            case .appleIntelligenceNotEnabled:
                return EngineCheck(.appleIntelligenceOff, "Enable Apple Intelligence in System Settings > Apple Intelligence & Siri.")
            case .deviceNotEligible:
                return EngineCheck(.deviceUnsupported, "This Mac cannot run Apple Intelligence. Choose another text engine.")
            case .modelNotReady:
                return EngineCheck(.modelDownloading, "Wait for macOS to finish preparing the on-device model, then test again.")
            @unknown default:
                return EngineCheck(.unavailable, "Apple Intelligence is unavailable (\(reason)). Check System Settings.")
            }
        }
    }

    private func translator(_ c: EngineConfiguration, requiresLLM: Bool) -> EngineRequirement {
        switch c.translatorEngine {
        case .appleFoundationModels: .foundationModels
        case .cloudLLM: .cloud(c.translatorKeyAccount)
        case .localLLM: .local(.mlxLM, model: c.translatorModel)
        case .remoteLAN: remote(c.stage25RemoteServerID, model: c.translatorModel)
        case .deepl where !requiresLLM: .cloud(.deepl)
        case .disabled, .deepl: .configure("Choose Apple Foundation Models, a Cloud LLM, Local LLM or LAN server under STT Translator.")
        }
    }

    private func vision(_ engine: Stage2VisionEngine, model: String, id: UUID?, base: String) -> EngineRequirement {
        switch engine {
        case .geminiAPI: return .cloud(.gemini)
        case .paddleOCR: return .local(.paddle, model: nil)
        case .mlxVLM: return .local(.mlxVLM, model: model)
        case .remoteLAN: return remote(id, model: model)
        case .openAICustomVision, .ollamaLlamaCpp:
            let raw = base.trimmingCharacters(in: .whitespacesAndNewlines)
            if engine == .openAICustomVision && raw.isEmpty { return .cloud(.openAICustom) }
            let local = engine == .ollamaLlamaCpp
            let kind: RemoteServerKind = local && !RemoteServerDiscovery.normalizedBaseURL(raw).hasSuffix("/v1")
                ? .ollama : .openAICompatible
            guard let endpoint = EngineEndpoint(baseURL: raw, kind: kind) else {
                return .configure("Enter a valid server URL in Advanced Parameters.")
            }
            if !local, let url = URL(string: endpoint.baseURL),
               ["api.openai.com", "api.anthropic.com"].contains(url.host()?.lowercased() ?? "") {
                guard (url.port ?? 443) == 443 else { return .configure("Use the standard HTTPS port for this cloud API.") }
                return .cloud(.openAICustom)
            }
            return .server(endpoint, model: model, local: local || endpoint.isLocalLLM)
        }
    }

    func requirements(for stage: PipelineStage, config c: EngineConfiguration) -> [EngineRequirement] {
        func audio(_ model: String) -> EngineRequirement {
            let caps = ASRModelCapabilities.resolve(forModelID: model)
            if let reason = ASRModelCapabilities.localPlatformBlockReason(modelID: model, engine: .mlxWhisper) {
                return .configure(reason)
            }
            switch caps.preferredBackend {
            case .transformersWhisper, .qwen3ASRHF: return .local(.audioHF, model: model)
            case .haasMLX: return .local(.audioHaas, model: model)
            default: return .local(.audio, model: model)
            }
        }
        let defaultAudio = AudioTrackExtractor.recommendedMLXWhisperModel(for: sourceLanguage)
        var items: [EngineRequirement] = []
        switch stage {
        case .stage1CueDetection:
            switch c.stage1Engine {
            case .appleVision, .frameDelta: return [.native]
            case .paddleOCR:
                return [.local(.paddle, model: nil), .configure("Stage 1 supports Apple Vision or Frame-Delta. Use RapidOCR in Stage 2.")]
            }
        case .stage15AudioSTT:
            let model = c.stage15Model.trimmingCharacters(in: .whitespacesAndNewlines)
            switch c.stage15Engine {
            case .disabled: return []
            case .appleSpeechAnalyzer:
                return [.speech(c.speechLocale(sourceLanguage: sourceLanguage, audioLanguageTag: audioLanguageTag))]
            case .cloudSTT: items.append(.cloud(c.stage15KeyAccount))
            case .mlxWhisper: items.append(audio(model.isEmpty || model.lowercased() == "auto" ? defaultAudio : model))
            case .fasterWhisper: items.append(.fasterWhisper(model))
            case .whisperCpp: items.append(.whisperCLI(model))
            case .remoteLAN: items.append(remote(c.stage15RemoteServerID, model: model, audio: true))
            }
            if c.stage15EnableMossSecondPass && !c.usesNativeDiarization {
                items.append(c.stage15MossExecutionMode == .remoteLAN
                    ? remote(c.stage15MossRemoteServerID, model: ASRModelCapabilities.mossDiarizeServerModelID, audio: true)
                    : audio(ASRModelCapabilities.mossDiarizeRepoID))
                if c.stage15MossReconciliationMode == .autoPlusLLMTieBreaker {
                    items.append(c.translatorEngine == .appleFoundationModels
                        ? .configure("Choose automatic reconciliation without the LLM tie-breaker for MOSS with Apple Foundation Models.")
                        : translator(c, requiresLLM: true))
                }
            }
            if requireWavLM && (c.usesNativeDiarization || c.stage15EnableMossSecondPass) {
                items.append(.local(.diarization, model: LocalModelSpec.wavLMRepoID))
            }
        case .stage2VisionOCR:
            items.append(vision(c.stage2Engine, model: c.stage2Model, id: c.stage2RemoteServerID, base: c.stage2CustomBaseURL))
            if c.enableStage2Escalation {
                items.append(vision(c.stage2EscalationProvider, model: c.stage2EscalationModel,
                                    id: c.stage2EscalationRemoteServerID, base: c.stage2CustomBaseURL))
            }
        case .stage25Enrichment:
            if c.romanizerEngine == .deterministic && c.translatorEngine != .appleFoundationModels { items.append(.local(.romanize, model: nil)) }
            if c.translatorEngine != .disabled || c.romanizerEngine == .llm {
                items.append(translator(c, requiresLLM: c.romanizerEngine == .llm))
            }
        case .stage35TranslationQA:
            switch c.stage35Engine {
            case .disabled: return []
            case .appleFoundationModels: items.append(.foundationModels)
            case .geminiAPI: items.append(.cloud(.gemini))
            case .openAICustom: items.append(.cloud(.translationQA))
            case .localLLM: items.append(.local(.mlxLM, model: c.stage35Model))
            case .remoteLAN: items.append(remote(c.stage35RemoteServerID, model: c.stage35Model))
            }
        }

        // Match the runners' role-specific quota routing, including incompatible LAN fallback kinds.
        let usesGemini: Bool = switch stage {
        case .stage1CueDetection: false
        case .stage15AudioSTT: c.stage15Engine == .cloudSTT && c.stage15KeyAccount == .gemini
        case .stage2VisionOCR: c.stage2Engine == .geminiAPI
        case .stage25Enrichment: c.translatorEngine == .cloudLLM && c.translatorKeyAccount == .gemini
        case .stage35TranslationQA: c.stage35Engine == .geminiAPI
        }
        if c.geminiDailyQuotaAction == .fallbackLocalOrLAN && usesGemini {
            let stt = stage == .stage15AudioSTT
            if let profile = profiles.first(where: { $0.id == c.geminiFallbackRemoteServerID }),
               stt ? profile.kind.supportsAudioSTT : profile.kind.supportsVisionAndLLM {
                let defaults = stt ? Stage15STTEngine.remoteLAN.recommendedModels : Stage2VisionEngine.remoteLAN.recommendedModels
                let model = profile.discoveredModels.first ?? defaults.first ?? ""
                items.append(remote(profile.id, model: model, audio: stt))
            } else {
                items.append(stt ? audio(defaultAudio) : (stage == .stage2VisionOCR
                    ? .local(.mlxVLM, model: visionFallback)
                    : .local(.mlxLM, model: llmFallback)))
            }
        }
        return items
    }
}

extension EngineConfiguration {
    public func usesAppleEngine(for stage: PipelineStage) -> Bool {
        switch stage {
        case .stage15AudioSTT: stage15Engine == .appleSpeechAnalyzer
        case .stage25Enrichment: translatorEngine == .appleFoundationModels
        case .stage35TranslationQA: stage35Engine == .appleFoundationModels
        case .stage1CueDetection, .stage2VisionOCR: false
        }
    }

    public var translatorKeyAccount: APIKeyAccount {
        translatorModel.isEmpty || translatorModel.lowercased().hasPrefix("gemini") ? .gemini : .openAICustom
    }
}
