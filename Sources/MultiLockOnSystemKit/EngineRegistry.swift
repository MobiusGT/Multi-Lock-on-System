import Foundation

/// The 5 modular pipeline stages configurable under Settings > Engines & Pipeline.
public enum PipelineStage: String, CaseIterable, Identifiable, Codable, Sendable {
    case stage1CueDetection
    case stage15AudioSTT
    case stage2VisionOCR
    case stage25Enrichment
    case stage35TranslationQA

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .stage1CueDetection: "Stage 1 — Cue Detection"
        case .stage15AudioSTT: "Stage 1.5 — Audio Speech-to-Text"
        case .stage2VisionOCR: "Stage 2 — Vision OCR"
        case .stage25Enrichment: "Stage 2.5 — Romanizer & STT Translator"
        case .stage35TranslationQA: "Stage 3.5 — Translation QA"
        }
    }
}

public enum Stage1Engine: String, CaseIterable, Identifiable, Codable, Sendable {
    case appleVision
    case paddleOCR
    case frameDelta

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .appleVision: "Apple Vision"
        case .paddleOCR: "PaddleOCR / RapidOCR"
        case .frameDelta: "Frame-Delta"
        }
    }
}

public enum HostedPricingTier: String, Codable, Sendable {
    case optionalFreeAPI, paidOnly, legacyFreePlanOnly, localFree

    public var badgeTitle: String {
        switch self {
        case .optionalFreeAPI: "Free API"
        case .paidOnly, .legacyFreePlanOnly: "Paid API"
        case .localFree: "Local"
        }
    }
}

public struct HostedModelDescriptor: Identifiable, Sendable {
    public static let customAPIModels = ["gpt-6-luna", "gpt-6.2-sol", "claude-sonnet-5-5", "claude-opus-5-5"]
    public let id: String
    public let isLocal: Bool
    public let pricingTier: HostedPricingTier
    public let freeTierSummary: String?

    /// Flagship tier badge label when the hosted model belongs to a named tier (such as `"Helium"`).
    public var tierBadgeTitle: String? {
        guard !isLocal else { return nil }
        return Self.tierBadgeTitle(for: id)
    }

    public var isHeliumTier: Bool {
        tierBadgeTitle == "Helium"
    }

    /// Resolves a flagship tier badge (`"Helium"`) from a model ID or compound provider/model label.
    public static func tierBadgeTitle(for modelID: String) -> String? {
        let trimmed = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let canonical = GeminiModelCatalog.canonicalModelID(trimmed).lowercased()
        let slug = canonical.hasPrefix("models/") ? String(canonical.dropFirst("models/".count)) : canonical
        if slug == GeminiModelCatalog.heliumModelID
            || slug.contains(GeminiModelCatalog.heliumModelID)
            || slug.contains("gemini-4-hydrogen")
        {
            return "Helium"
        }
        return nil
    }

    public init(id: String, local: Bool = false) {
        self.id = id
        self.isLocal = local
        if local {
            pricingTier = .localFree
            freeTierSummary = nil
            return
        }
        let canonical = GeminiModelCatalog.canonicalModelID(id).lowercased()
        let slug = canonical.hasPrefix("models/") ? String(canonical.dropFirst("models/".count)) : canonical
        switch slug {
        case GeminiModelCatalog.defaultCloudSTTModelID:
            pricingTier = .optionalFreeAPI
            freeTierSummary = "Optional Free API: 30 RPM / 300 RPD; >20 MB auto-uploads via Files API"
        case GeminiModelCatalog.heliumModelID:
            pricingTier = .optionalFreeAPI
            freeTierSummary = "Optional Free API via Google AI Studio. Paid API: $1.50 per 1M input tokens and $7.50 per 1M output tokens. 1M context, up to 64K output."
        case "gemini-3.8-flash", "gemini-3.5-flash-lite":
            pricingTier = .optionalFreeAPI
            freeTierSummary = "Optional Free API via Google AI Studio"
        case "deepl-pro", "deepl-free":
            pricingTier = .legacyFreePlanOnly
            freeTierSummary = "DeepL Free is available only to existing Free plan accounts."
        default:
            pricingTier = .paidOnly
            freeTierSummary = nil
        }
    }

    /// Match provider slugs only. Leave custom deployments and LAN aliases untouched.
    public static func replacement(for model: String) -> String? {
        let raw = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let slug = raw.hasPrefix("models/") ? String(raw.dropFirst(7)) : raw
        // Dated OpenAI snapshots retire with their base model.
        let id = slug.hasPrefix("gpt-") || slug.hasPrefix("o3-")
            ? slug.replacing(/-\d{4}-\d{2}-\d{2}$/, with: "") : slug
        switch id {
        case "whisper-1", "gpt-4o-transcribe", "gpt-4o-mini-transcribe", "gpt-4o-transcribe-diarize",
             "/v1/audio/translations", "gpt-4o-audio", "gpt-realtime":
            return "gpt-transcribe"
        case "gpt-5-pro", "o3", "o3-pro": return "gpt-6.2-sol"
        case "gpt-5", "gpt-5-mini", "gpt-5-nano", "gpt-4o", "gpt-4o-mini", "gpt-4.1", "gpt-4.1-mini":
            return "gpt-6-luna"
        case "claude-sonnet-4-5", "claude-sonnet-4-5-20250929": return "claude-sonnet-5-5"
        case "claude-opus-4-5-20251101", "claude-opus-4-1-20250805": return "claude-opus-5-5"
        default:
            guard GeminiModelCatalog.isRetiring(id) else { return nil }
            if id.hasPrefix("gemini-4-argon") { return "gemini-4-carbon" }
            if id.hasPrefix("gemini-3.5-transcribe") { return GeminiModelCatalog.defaultCloudSTTModelID }
            if id.contains("lite") { return "gemini-3.5-flash-lite" }
            if id.hasPrefix("gemini-3.7-flash") { return "gemini-3.8-flash" }
            return GeminiModelCatalog.defaultVisionModelID
        }
    }
}

public enum Stage15STTEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case appleSpeechAnalyzer
    case mlxWhisper
    case whisperCpp
    case fasterWhisper
    case cloudSTT
    case remoteLAN
    case disabled

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .appleSpeechAnalyzer: "Apple SpeechAnalyzer (On-Device)"
        case .mlxWhisper: "Local Apple Silicon ASR (MLX / HF)"
        case .whisperCpp: "whisper.cpp"
        case .fasterWhisper: "faster-whisper"
        case .cloudSTT: "Cloud STT"
        case .remoteLAN: "LAN / Remote Server"
        case .disabled: "Disabled"
        }
    }

    public var requiresAPIKey: Bool { self == .cloudSTT }

    public var recommendedModels: [String] {
        switch self {
        case .appleSpeechAnalyzer: ["SpeechAnalyzer"]
        case .mlxWhisper:
            LocalModelSpec.audioCatalog.map(\.repoID)
        case .whisperCpp:
            ["ggml-kotoba-whisper-v2.2", "ggml-large-v3-turbo"]
        case .fasterWhisper:
            [ASRModelCapabilities.kotobaV22RepoID, "large-v3-turbo"]
        case .cloudSTT:
            [GeminiModelCatalog.defaultCloudSTTModelID, "gpt-transcribe"]
        case .remoteLAN:
            [
                ASRModelCapabilities.mossDiarizeServerModelID,
                ASRModelCapabilities.haasOfficialCUDARepoID,
                "Systran/faster-whisper-large-v3",
            ]
        case .disabled:
            []
        }
    }
}

/// Execution mode for the optional 2nd-pass `MOSS-Transcribe-Diarize-JA-Anime` diarization pass.
public enum MossSecondPassExecutionMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case localSequential = "local_sequential"
    case remoteLAN = "remote_lan"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .localSequential: "Local (Sequential Unload)"
        case .remoteLAN: "Remote LAN Server"
        }
    }
}

/// Strategy for reconciling Primary ASR dialogue against 2nd-pass MOSS diarized dialogue turns.
public enum MossDialogueReconciliationMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case autoHeuristics = "auto_heuristics"
    case autoPlusLLMTieBreaker = "auto_llm_tie_breaker"
    case alwaysPrimaryDialogue = "always_primary"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .autoHeuristics: "Auto (Glossary & Quality Heuristics)"
        case .autoPlusLLMTieBreaker: "Auto + LLM Tie-Breaker on Divergent Lines"
        case .alwaysPrimaryDialogue: "Always Keep Primary Dialogue (MOSS Timing & Speakers Only)"
        }
    }
}

public enum GeminiMediaResolution: String, CaseIterable, Identifiable, Codable, Sendable {
    case medium = "MEDIUM"
    case high = "HIGH"
    case ultraHigh = "ULTRA_HIGH"

    public var id: String { rawValue }
    public var title: String { rawValue }
}

/// Behavior when a Gemini Free-Tier daily quota (RPD) limit is exhausted.
public enum GeminiDailyQuotaAction: String, CaseIterable, Identifiable, Codable, Sendable {
    case pauseAndResume = "pause_and_resume"
    case fallbackLocalOrLAN = "fallback_local_or_lan"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .pauseAndResume: "Pause & Resume Later"
        case .fallbackLocalOrLAN: "Fall Back to Local / LAN Model"
        }
    }
}

public enum Stage2VisionEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case geminiAPI
    case openAICustomVision
    case mlxVLM
    case ollamaLlamaCpp
    case remoteLAN
    case paddleOCR

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .geminiAPI: "Gemini API"
        case .openAICustomVision: "OpenAI / Claude / Custom"
        case .mlxVLM: "Local MLX Vision LLM (mlx-vlm)"
        case .ollamaLlamaCpp: "Ollama / llama.cpp"
        case .remoteLAN: "LAN / Remote Server"
        case .paddleOCR: "PaddleOCR Local"
        }
    }

    public var apiKeyAccount: APIKeyAccount? {
        switch self {
        case .geminiAPI: .gemini
        case .openAICustomVision: .openAICustom
        case .mlxVLM, .ollamaLlamaCpp, .remoteLAN, .paddleOCR: nil
        }
    }

    public var recommendedModels: [String] {
        switch self {
        case .geminiAPI:
            GeminiModelCatalog.fallbackModels
        case .openAICustomVision:
            HostedModelDescriptor.customAPIModels
        case .mlxVLM:
            LocalModelSpec.visionCatalog.map(\.repoID)
        case .ollamaLlamaCpp:
            ["gemma4:12b", "qwen3.8:27b", "qwen4:35b-a3b"]
        case .remoteLAN:
            ["qwen3.8:27b", "gemma4:31b"]
        case .paddleOCR:
            ["rapidocr-v4-multilingual"]
        }
    }
}

public enum RomanizerEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case deterministic
    case llm
    case disabled

    public var explanation: String {
        switch self {
        case .deterministic:
            "Fast, offline dictionary conversion to ASCII Modified Hepburn. Uses the readings in your Show Glossary for known names. Zero API cost, but may misread unusual names that are not in it, or context-dependent kanji."
        case .llm:
            "Uses surrounding dialogue and your Glossary to resolve ambiguous kanji readings, character names, and stylised terms, then normalizes to ASCII Modified Hepburn. Takes longer than Deterministic Local, because the model writes a second text for every line. Requires an active LLM backend."
        case .disabled:
            "Skip romanization of the transcript."
        }
    }

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .deterministic: "Deterministic Local"
        case .llm: "LLM Context-Aware"
        case .disabled: "Disabled"
        }
    }
}

public enum TranslatorEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case appleFoundationModels
    case cloudLLM
    case localLLM
    case remoteLAN
    case deepl
    case disabled

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .appleFoundationModels: "Apple Foundation Models (On-Device)"
        case .cloudLLM: "Cloud LLM"
        case .localLLM: "Local LLM"
        case .remoteLAN: "LAN / Remote Server"
        case .deepl: "DeepL / Custom"
        case .disabled: "Disabled"
        }
    }

    public var apiKeyAccount: APIKeyAccount? {
        switch self {
        case .appleFoundationModels: nil
        case .cloudLLM: .gemini
        case .deepl: .deepl
        case .localLLM, .remoteLAN, .disabled: nil
        }
    }

    public var recommendedModels: [String] {
        switch self {
        case .appleFoundationModels: ["SystemLanguageModel"]
        case .cloudLLM: GeminiModelCatalog.fallbackModels
        case .localLLM: LocalModelSpec.localLLMCatalog.map(\.repoID)
        case .remoteLAN: ["qwen3.8:27b", "gemma4:31b"]
        case .deepl: ["deepl-pro", "deepl-free"]
        case .disabled: []
        }
    }
}

public enum Stage35QAEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case appleFoundationModels
    case disabled
    case geminiAPI
    case openAICustom
    case localLLM
    case remoteLAN

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .appleFoundationModels: "Apple Foundation Models (On-Device)"
        case .disabled: "Disabled"
        case .geminiAPI: "Gemini API"
        case .openAICustom: "OpenAI / Claude / Custom"
        case .localLLM: "Local MLX / Ollama LLM"
        case .remoteLAN: "LAN / Remote Server"
        }
    }

    public var apiKeyAccount: APIKeyAccount? {
        switch self {
        case .appleFoundationModels: nil
        case .geminiAPI: .gemini
        case .openAICustom: .translationQA
        case .disabled, .localLLM, .remoteLAN: nil
        }
    }

    public var recommendedModels: [String] {
        switch self {
        case .appleFoundationModels: ["SystemLanguageModel"]
        case .disabled: []
        case .geminiAPI: GeminiModelCatalog.fallbackModels
        case .openAICustom: HostedModelDescriptor.customAPIModels
        case .localLLM: LocalModelSpec.localLLMCatalog.map(\.repoID)
        case .remoteLAN: ["qwen3.8:27b", "gemma4:31b"]
        }
    }
}

/// Readiness state displayed on each stage card in Settings > Engines & Pipeline.
public enum EngineReadinessStatus: Equatable, Sendable {
    case ready(String?)
    case unsupportedLocale, appleIntelligenceOff, deviceUnsupported, modelDownloading, unavailable
    case packageNotInstalled, weightsNotDownloaded, notVerified, notTested, modelNotPulled
    case notConfigured, disabled
    case serverOffline, unreachable, authFailed, apiKeyMissing

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var needsDependencies: Bool {
        self == .packageNotInstalled || self == .weightsNotDownloaded
    }

    public var badgeTitle: String {
        switch self {
        case .unsupportedLocale: "Unsupported Locale"
        case .appleIntelligenceOff: "Apple Intelligence Off"
        case .deviceUnsupported: "Device Unsupported"
        case .modelDownloading: "Model Downloading"
        case .unavailable: "Not Ready"
        case .ready(let detail): detail.map { "Ready — \($0)" } ?? "Ready"
        case .packageNotInstalled: "Package Not Installed"
        case .weightsNotDownloaded: "Weights Not Downloaded"
        case .notVerified: "Not Verified"
        case .notTested: "Not Tested"
        case .modelNotPulled: "Model Not Pulled"
        case .notConfigured: "Not Configured"
        case .disabled: "Disabled"
        case .serverOffline: "Server Offline"
        case .unreachable: "Unreachable"
        case .authFailed: "Auth Failed"
        case .apiKeyMissing: "API Key Missing"
        }
    }

    public var symbol: String {
        switch self {
        case .ready: "checkmark.circle.fill"
        case .packageNotInstalled, .weightsNotDownloaded, .modelNotPulled: "arrow.down.circle"
        case .apiKeyMissing, .authFailed: "key.fill"
        case .notVerified, .notTested: "questionmark.circle"
        case .disabled, .notConfigured: "minus.circle"
        case .serverOffline, .unreachable, .unsupportedLocale, .appleIntelligenceOff, .deviceUnsupported, .modelDownloading, .unavailable: "exclamationmark.triangle.fill"
        }
    }
}

/// One-click Pipeline Presets selectable from the main toolbar, Pipeline menu, and Settings.
public enum PipelinePreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case maxAccuracy
    case localOffline
    case fastDraft
    case custom

    public var id: String { rawValue }

    public static var selectableCases: [PipelinePreset] {
        [.maxAccuracy, .localOffline, .fastDraft]
    }

    public var title: String {
        switch self {
        case .maxAccuracy: "Max Accuracy"
        case .localOffline: "100% Local Offline"
        case .fastDraft: "Fast Draft"
        case .custom: "Custom"
        }
    }

    public var detailedTitle: String {
        switch self {
        case .maxAccuracy: "Max Accuracy (Hybrid Cloud + Local)"
        case .localOffline: "100% Local Offline (MLX)"
        case .fastDraft: "Fast Draft"
        case .custom: "Custom"
        }
    }
}

/// Complete serializable engine configuration across all 5 pipeline stages.
/// Contains zero API keys (secrets live strictly in SecretStore).
public struct EngineConfiguration: Equatable, Codable, Sendable {
    // Stage 1
    public var stage1Engine: Stage1Engine = .appleVision
    public var stage1ScanFPS: Double = 4.0
    public var stage1SimilarityThreshold: Double = 0.85
    public var stage1AutoExpandEnabled: Bool = true
    public var stage1EdgeClipMargin: Double = 0.025
    public var stage1MaxAutoExpandSteps: Int = 2
    public var stage1TypesetSweepEnabled: Bool = true
    public static let defaultTypesetSweepFPS = 2.0
    public var stage1TypesetSweepFPS: Double = defaultTypesetSweepFPS
    /// Whether signs are looked for less often than in a new install. The default was 1 fps before `17b`.
    public var hasSlowSignScan: Bool { stage1TypesetSweepEnabled && stage1TypesetSweepFPS < Self.defaultTypesetSweepFPS }
    public var stage1TypesetScriptFilter: TypesetScriptFilter = .latinOnly

    // Stage 1.5
    public var stage15Engine: Stage15STTEngine = .cloudSTT
    public var stage15Model: String = GeminiModelCatalog.defaultCloudSTTModelID
    public private(set) var lastModelMigrationNotice: String?
    public mutating func takeModelMigrationNotice() -> String? {
        defer { lastModelMigrationNotice = nil }
        return lastModelMigrationNotice
    }

    public var stage15KeyAccount: APIKeyAccount {
        let slug = stage15Model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return slug.isEmpty || slug.hasPrefix("gemini") ? .gemini : .openAICustom
    }

    public var usesNativeDiarization: Bool {
        let caps = ASRModelCapabilities.resolve(forModelID: stage15Model, engine: stage15Engine)
        return caps.supportsNativeDiarization && (!caps.supportsFilesAPI
            || (geminiTranscribeEnableDiarization && geminiTranscribeMode.lowercased() != "smart"))
    }
    public var sttLanguageHintMode: STTLanguageHintMode = .autoFromMKV
    public var sttExplicitLanguageCodes: [String] = []
    public var sttEnableCustomVocabulary: Bool = true
    public var sttIncludeGlossaryInVocabulary: Bool = true
    public var sttExtraVocabularyTerms: [String] = []
    public var geminiTranscribeEnableDiarization: Bool = true
    public var geminiTranscribeEnableWordTimestamps: Bool = true
    public var geminiTranscribeMode: String = "verbatim"
    public var stage15MissingLineThresholdMs: Int = 1000
    public var stage15RemoteServerID: UUID? = nil
    public var stage15KotobaSilencePadding: Bool = true
    public var stage15EnableMossSecondPass: Bool = false
    public var stage15MossExecutionMode: MossSecondPassExecutionMode = .localSequential
    public var stage15MossRemoteServerID: UUID? = nil
    public var stage15MossReconciliationMode: MossDialogueReconciliationMode = .autoHeuristics
    /// 12-22 opt-in local vocal isolation pre-ASR (default `.off`, included in Stage 1.5 cache key).
    public var stage15VocalIsolationMode: VocalIsolationMode = .off

    // Stage 2
    public var stage2Engine: Stage2VisionEngine = .geminiAPI
    public var stage2Model: String = GeminiModelCatalog.defaultVisionModelID
    public var stage2MediaResolution: GeminiMediaResolution = .high
    public var stage2GeminiThinkingLevel: GeminiThinkingLevel = .low
    public var stage2BatchSize: Int = 24
    public var stage2Temperature: Double = 0.0
    public var stage2SkipVLMOnHighConfidenceBitmap: Bool = false
    public var stage2CustomBaseURL: String = ""
    public var stage2RemoteServerID: UUID? = nil
    public var geminiFallbackRemoteServerID: UUID? = nil
    public var geminiDailyQuotaAction: GeminiDailyQuotaAction = .pauseAndResume
    public var geminiMaxRateLimitWaitSeconds: Int = 120
    public var enableStage2Escalation: Bool = false
    public var stage2EscalationProvider: Stage2VisionEngine = .geminiAPI
    public var stage2EscalationModel: String = GeminiModelCatalog.defaultQAModelID
    public var stage2EscalationRemoteServerID: UUID? = nil
    public var stage2EscalationMaxCues: Int = 40

    // Stage 2.5
    public var romanizerEngine: RomanizerEngine = .deterministic
    public var translatorEngine: TranslatorEngine = .cloudLLM
    public var translatorModel: String = GeminiModelCatalog.defaultVisionModelID
    public var stage25BatchSize: Int = 25
    public var stage25Temperature: Double = 0.1
    public var stage25RemoteServerID: UUID? = nil

    // Stage 3.5
    public var stage35Engine: Stage35QAEngine = .geminiAPI
    public var stage35Model: String = GeminiModelCatalog.defaultQAModelID
    public var stage35GeminiThinkingLevel: GeminiThinkingLevel = .medium
    public var stage35Temperature: Double = 0.1
    public var stage35RemoteServerID: UUID? = nil

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var migrations: [String] = []
        /// 19e: Gemini Helium takes the place of Gemini 4 Hydrogen without a notice.
        func savedModel(_ key: CodingKeys) throws -> String? {
            try c.decodeIfPresent(String.self, forKey: key).map(GeminiModelCatalog.canonicalModelID)
        }
        func migrated(_ model: String, hosted: Bool) -> String {
            guard hosted, let replacement = HostedModelDescriptor.replacement(for: model) else { return model }
            let note = "\(model) → \(replacement)"
            if !migrations.contains(note) { migrations.append(note) }
            return replacement
        }
        func migratedLocalLLM(_ model: String, isLocalLLM: Bool) -> String {
            guard isLocalLLM, let replacement = LocalLLMSupport.replacement(for: model) else { return model }
            let note = "\(model) → \(replacement)"
            if !migrations.contains(note) { migrations.append(note) }
            return replacement
        }
        func migratedVision(_ model: String, engine: Stage2VisionEngine) -> String {
            guard engine == .mlxVLM, let replacement = LocalModelSpec.retiredRepositories[model] else {
                return migrated(model, hosted: engine.apiKeyAccount != nil)
            }
            let note = "\(model) → \(replacement)"
            if !migrations.contains(note) { migrations.append(note) }
            return replacement
        }
        /// 18i / 20n-QA4: a server on the network keeps the model that it has.
        func migratedSpeech(_ model: String, engine: Stage15STTEngine) -> String {
            let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
            if engine == .mlxWhisper,
               let replacement = LocalModelSpec.retiredRepositories[trimmed]
                ?? LocalModelSpec.retiredRepositories.first(where: { $0.key.caseInsensitiveCompare(trimmed) == .orderedSame })?.value
            {
                migrations.append("\(trimmed) → \(replacement)")
                return replacement
            }
            return migrated(trimmed, hosted: engine == .cloudSTT)
        }
        stage1Engine = try c.decodeIfPresent(Stage1Engine.self, forKey: .stage1Engine) ?? .appleVision
        stage1ScanFPS = try c.decodeIfPresent(Double.self, forKey: .stage1ScanFPS) ?? 4.0
        stage1SimilarityThreshold = try c.decodeIfPresent(Double.self, forKey: .stage1SimilarityThreshold) ?? 0.85
        stage1AutoExpandEnabled = try c.decodeIfPresent(Bool.self, forKey: .stage1AutoExpandEnabled) ?? true
        stage1EdgeClipMargin = try c.decodeIfPresent(Double.self, forKey: .stage1EdgeClipMargin) ?? 0.025
        stage1MaxAutoExpandSteps = try c.decodeIfPresent(Int.self, forKey: .stage1MaxAutoExpandSteps) ?? 2
        stage1TypesetSweepEnabled = try c.decodeIfPresent(Bool.self, forKey: .stage1TypesetSweepEnabled) ?? true
        stage1TypesetSweepFPS = try c.decodeIfPresent(Double.self, forKey: .stage1TypesetSweepFPS) ?? Self.defaultTypesetSweepFPS
        stage1TypesetScriptFilter = try c.decodeIfPresent(TypesetScriptFilter.self, forKey: .stage1TypesetScriptFilter) ?? .latinOnly

        // Keep pre-engine local snapshots offline. Recognize older model-only cloud selections.
        let savedSTT = try c.decodeIfPresent(String.self, forKey: .stage15Model)
        let candidate = savedSTT.map { HostedModelDescriptor.replacement(for: $0) ?? $0 }
        let cloud = Stage15STTEngine.cloudSTT.recommendedModels.contains(candidate ?? "")
        stage15Engine = try c.decodeIfPresent(Stage15STTEngine.self, forKey: .stage15Engine)
            ?? (cloud ? .cloudSTT : .mlxWhisper)
        stage15Model = savedSTT ?? (stage15Engine == .mlxWhisper
            ? ASRModelCapabilities.kotobaV22RepoID : stage15Engine.recommendedModels.first ?? "")
        stage15Model = migratedSpeech(stage15Model, engine: stage15Engine)
        sttLanguageHintMode = try c.decodeIfPresent(STTLanguageHintMode.self, forKey: .sttLanguageHintMode) ?? .autoFromMKV
        sttExplicitLanguageCodes = try c.decodeIfPresent([String].self, forKey: .sttExplicitLanguageCodes) ?? []
        sttEnableCustomVocabulary = try c.decodeIfPresent(Bool.self, forKey: .sttEnableCustomVocabulary) ?? true
        sttIncludeGlossaryInVocabulary = try c.decodeIfPresent(Bool.self, forKey: .sttIncludeGlossaryInVocabulary) ?? true
        sttExtraVocabularyTerms = try c.decodeIfPresent([String].self, forKey: .sttExtraVocabularyTerms) ?? []
        geminiTranscribeEnableDiarization = try c.decodeIfPresent(Bool.self, forKey: .geminiTranscribeEnableDiarization) ?? true
        geminiTranscribeEnableWordTimestamps = try c.decodeIfPresent(Bool.self, forKey: .geminiTranscribeEnableWordTimestamps) ?? true
        let mode = try c.decodeIfPresent(String.self, forKey: .geminiTranscribeMode)
        geminiTranscribeMode = mode?.lowercased() == "smart" ? "smart" : "verbatim"
        stage15MissingLineThresholdMs = try c.decodeIfPresent(Int.self, forKey: .stage15MissingLineThresholdMs) ?? 1000
        stage15RemoteServerID = try c.decodeIfPresent(UUID.self, forKey: .stage15RemoteServerID)
        stage15KotobaSilencePadding = try c.decodeIfPresent(Bool.self, forKey: .stage15KotobaSilencePadding) ?? true
        stage15EnableMossSecondPass = try c.decodeIfPresent(Bool.self, forKey: .stage15EnableMossSecondPass) ?? false
        stage15MossExecutionMode = try c.decodeIfPresent(MossSecondPassExecutionMode.self, forKey: .stage15MossExecutionMode) ?? .localSequential
        stage15MossRemoteServerID = try c.decodeIfPresent(UUID.self, forKey: .stage15MossRemoteServerID)
        stage15MossReconciliationMode = try c.decodeIfPresent(MossDialogueReconciliationMode.self, forKey: .stage15MossReconciliationMode) ?? .autoHeuristics
        stage15VocalIsolationMode = try c.decodeIfPresent(VocalIsolationMode.self, forKey: .stage15VocalIsolationMode) ?? .off

        stage2Engine = try c.decodeIfPresent(Stage2VisionEngine.self, forKey: .stage2Engine) ?? .geminiAPI
        stage2Model = try savedModel(.stage2Model) ?? GeminiModelCatalog.defaultVisionModelID
        stage2Model = migratedVision(stage2Model, engine: stage2Engine)
        stage2MediaResolution = try c.decodeIfPresent(GeminiMediaResolution.self, forKey: .stage2MediaResolution) ?? .high
        let rawStage2Thinking = try c.decodeIfPresent(GeminiThinkingLevel.self, forKey: .stage2GeminiThinkingLevel) ?? .low
        stage2GeminiThinkingLevel = GeminiModelCatalog.clampedThinkingLevel(rawStage2Thinking, for: stage2Model)
        stage2BatchSize = try c.decodeIfPresent(Int.self, forKey: .stage2BatchSize) ?? 24
        stage2Temperature = try c.decodeIfPresent(Double.self, forKey: .stage2Temperature) ?? 0.0
        stage2SkipVLMOnHighConfidenceBitmap = try c.decodeIfPresent(Bool.self, forKey: .stage2SkipVLMOnHighConfidenceBitmap) ?? false
        stage2CustomBaseURL = try c.decodeIfPresent(String.self, forKey: .stage2CustomBaseURL) ?? ""
        stage2RemoteServerID = try c.decodeIfPresent(UUID.self, forKey: .stage2RemoteServerID)
        geminiFallbackRemoteServerID = try c.decodeIfPresent(UUID.self, forKey: .geminiFallbackRemoteServerID)
        geminiDailyQuotaAction = try c.decodeIfPresent(GeminiDailyQuotaAction.self, forKey: .geminiDailyQuotaAction) ?? .pauseAndResume
        geminiMaxRateLimitWaitSeconds = try c.decodeIfPresent(Int.self, forKey: .geminiMaxRateLimitWaitSeconds) ?? 120
        enableStage2Escalation = try c.decodeIfPresent(Bool.self, forKey: .enableStage2Escalation) ?? false
        stage2EscalationProvider = try c.decodeIfPresent(Stage2VisionEngine.self, forKey: .stage2EscalationProvider) ?? .geminiAPI
        stage2EscalationModel = try savedModel(.stage2EscalationModel) ?? GeminiModelCatalog.defaultQAModelID
        stage2EscalationModel = migratedVision(stage2EscalationModel, engine: stage2EscalationProvider)
        stage2EscalationRemoteServerID = try c.decodeIfPresent(UUID.self, forKey: .stage2EscalationRemoteServerID)
        stage2EscalationMaxCues = min(max(1, try c.decodeIfPresent(Int.self, forKey: .stage2EscalationMaxCues) ?? 40), 200)

        romanizerEngine = try c.decodeIfPresent(RomanizerEngine.self, forKey: .romanizerEngine) ?? .deterministic
        translatorEngine = try c.decodeIfPresent(TranslatorEngine.self, forKey: .translatorEngine) ?? .cloudLLM
        translatorModel = try savedModel(.translatorModel) ?? GeminiModelCatalog.defaultVisionModelID
        translatorModel = migrated(translatorModel, hosted: translatorEngine == .cloudLLM)
        translatorModel = migratedLocalLLM(translatorModel, isLocalLLM: translatorEngine == .localLLM)
        stage25BatchSize = try c.decodeIfPresent(Int.self, forKey: .stage25BatchSize) ?? 25
        stage25Temperature = try c.decodeIfPresent(Double.self, forKey: .stage25Temperature) ?? 0.1
        stage25RemoteServerID = try c.decodeIfPresent(UUID.self, forKey: .stage25RemoteServerID)

        stage35Engine = try c.decodeIfPresent(Stage35QAEngine.self, forKey: .stage35Engine) ?? .geminiAPI
        stage35Model = try savedModel(.stage35Model) ?? GeminiModelCatalog.defaultQAModelID
        stage35Model = migrated(stage35Model, hosted: stage35Engine.apiKeyAccount != nil)
        stage35Model = migratedLocalLLM(stage35Model, isLocalLLM: stage35Engine == .localLLM)
        let rawStage35Thinking = try c.decodeIfPresent(GeminiThinkingLevel.self, forKey: .stage35GeminiThinkingLevel) ?? .medium
        stage35GeminiThinkingLevel = GeminiModelCatalog.clampedThinkingLevel(rawStage35Thinking, for: stage35Model)
        stage35Temperature = try c.decodeIfPresent(Double.self, forKey: .stage35Temperature) ?? 0.1
        stage35RemoteServerID = try c.decodeIfPresent(UUID.self, forKey: .stage35RemoteServerID)
        lastModelMigrationNotice = migrations.isEmpty ? nil : migrations.joined(separator: ", ")
    }
}

/// Registry mapping Pipeline Presets, RAM-aware defaults, required tools/extras, and per-stage readiness.
public enum EngineRegistry: Sendable {
    public static func configuration(
        for preset: PipelinePreset,
        visionBudgetGB: Double = 24.0
    ) -> EngineConfiguration {
        let recommendedLocalVLM = MemoryBudgetPolicy.recommendedVisionModelID(forBudgetGB: visionBudgetGB)
        var config = EngineConfiguration()
        switch preset {
        case .maxAccuracy:
            config.stage1Engine = .appleVision
            config.stage1ScanFPS = 4.0
            config.stage15Engine = .cloudSTT
            config.stage15Model = GeminiModelCatalog.defaultCloudSTTModelID
            config.stage2Engine = .geminiAPI
            config.stage2Model = GeminiModelCatalog.defaultVisionModelID
            config.stage2MediaResolution = .high
            config.stage2GeminiThinkingLevel = .low
            config.romanizerEngine = .deterministic
            config.translatorEngine = .cloudLLM
            config.translatorModel = GeminiModelCatalog.defaultVisionModelID
            config.stage35Engine = .geminiAPI
            config.stage35Model = GeminiModelCatalog.defaultQAModelID
            config.stage35GeminiThinkingLevel = .medium

        case .localOffline:
            config.stage1Engine = .appleVision
            config.stage1ScanFPS = 4.0
            config.stage15Engine = .mlxWhisper
            config.stage15Model = ASRModelCapabilities.kotobaV22RepoID
            config.stage2Engine = .mlxVLM
            config.stage2Model = recommendedLocalVLM
            config.romanizerEngine = .deterministic
            config.translatorEngine = .localLLM
            config.translatorModel = MemoryBudgetPolicy.recommendedLocalLLMModelID(forBudgetGB: visionBudgetGB)
            config.stage35Engine = .disabled
            config.stage35Model = ""

        case .fastDraft:
            config.stage1Engine = .appleVision
            config.stage1ScanFPS = 2.0
            config.stage15Engine = .disabled
            config.stage15Model = ""
            config.stage2Engine = .paddleOCR
            config.stage2Model = "rapidocr-v4-multilingual"
            config.romanizerEngine = .disabled
            config.translatorEngine = .disabled
            config.translatorModel = ""
            config.stage35Engine = .disabled
            config.stage35Model = ""

        case .custom:
            break
        }
        return config
    }

    public static func matchingPreset(for config: EngineConfiguration) -> PipelinePreset {
        for preset in PipelinePreset.selectableCases {
            let ref = configuration(for: preset)
            if config.stage1Engine == ref.stage1Engine
                && config.stage15Engine == ref.stage15Engine
                && config.stage2Engine == ref.stage2Engine
                && config.romanizerEngine == ref.romanizerEngine
                && config.translatorEngine == ref.translatorEngine
                && config.stage35Engine == ref.stage35Engine
            {
                return preset
            }
        }
        return .custom
    }

    public static func requiresWorker(for stages: [PipelineStage], config: EngineConfiguration, bitmap: Bool = false) -> Bool {
        bitmap || stages.contains { stage in
            switch stage {
            case .stage1CueDetection: false
            case .stage15AudioSTT: config.stage15Engine != .disabled && !config.usesAppleEngine(for: stage)
            case .stage2VisionOCR: true
            case .stage25Enrichment:
                (config.translatorEngine != .disabled || config.romanizerEngine != .disabled) && !config.usesAppleEngine(for: stage)
            case .stage35TranslationQA: config.stage35Engine != .disabled && !config.usesAppleEngine(for: stage)
            }
        }
    }

    public static func requiredTools(for config: EngineConfiguration, stages: [PipelineStage] = PipelineStage.allCases,
                                     bitmap: Bool = false) -> [DependencyTool] {
        requiresWorker(for: stages, config: config, bitmap: bitmap) ? [.ffmpeg, .ffprobe, .uv] : [.ffmpeg, .ffprobe]
    }

    public static func requiredExtras(for config: EngineConfiguration) -> Set<WorkerExtra> {
        let context = EngineReadinessContext()
        return Set(PipelineStage.allCases.flatMap { context.requirements(for: $0, config: config) }.compactMap {
            if case .local(let extra, _) = $0 { return extra }
            return nil
        })
    }

    public static func firstIssue(
        in stages: [PipelineStage], config: EngineConfiguration, context: EngineReadinessContext
    ) -> EngineCheck? {
        for stage in stages {
            let check = readiness(for: stage, config: config, context: context)
            if !check.status.isReady && check.status != .disabled {
                return EngineCheck(check.status, "\(stage.title)\n\(check.detail)", speechDownloadLocale: check.speechDownloadLocale)
            }
        }
        return nil
    }

    public static func readiness(
        for stage: PipelineStage, config: EngineConfiguration, context: EngineReadinessContext
    ) -> EngineCheck {
        let requirements = context.requirements(for: stage, config: config)
        for requirement in requirements {
            let check = context.evaluate(requirement)
            if !check.status.isReady { return check }
        }
        return EngineCheck(requirements.isEmpty ? .disabled : .ready(nil))
    }
}
