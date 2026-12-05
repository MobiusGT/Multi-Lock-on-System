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

public enum Stage15STTEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case mlxWhisper
    case whisperCpp
    case fasterWhisper
    case cloudSTT
    case disabled

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .mlxWhisper: "mlx-whisper"
        case .whisperCpp: "whisper.cpp"
        case .fasterWhisper: "faster-whisper"
        case .cloudSTT: "Cloud STT"
        case .disabled: "Disabled"
        }
    }

    public var requiresAPIKey: Bool { self == .cloudSTT }

    public var recommendedModels: [String] {
        switch self {
        case .mlxWhisper:
            ["kaiinui/kotoba-whisper-v2.0-mlx", "mlx-community/whisper-large-v3-turbo"]
        case .whisperCpp:
            ["ggml-large-v3-turbo", "ggml-kotoba-whisper-v2.0"]
        case .fasterWhisper:
            ["large-v3-turbo", "kotoba-tech/kotoba-whisper-v2.0-faster"]
        case .cloudSTT:
            ["whisper-1", "gpt-4o-transcribe"]
        case .disabled:
            []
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

public enum Stage2VisionEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case geminiAPI
    case openAICustomVision
    case mlxVLM
    case ollamaLlamaCpp
    case paddleOCR

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .geminiAPI: "Gemini API"
        case .openAICustomVision: "OpenAI / Claude / Custom"
        case .mlxVLM: "Local MLX Vision LLM (mlx-vlm)"
        case .ollamaLlamaCpp: "Ollama / llama.cpp"
        case .paddleOCR: "PaddleOCR Local"
        }
    }

    public var apiKeyAccount: APIKeyAccount? {
        switch self {
        case .geminiAPI: .gemini
        case .openAICustomVision: .openAICustom
        case .mlxVLM, .ollamaLlamaCpp, .paddleOCR: nil
        }
    }

    public var recommendedModels: [String] {
        switch self {
        case .geminiAPI:
            ["gemini-2.5-flash", "gemini-2.5-pro"]
        case .openAICustomVision:
            ["gpt-4.1-mini", "claude-sonnet-4-5"]
        case .mlxVLM:
            ["mlx-community/Qwen2.5-VL-7B-Instruct-4bit", "mlx-community/Qwen2.5-VL-3B-Instruct-4bit"]
        case .ollamaLlamaCpp:
            ["qwen2.5vl:7b", "llama3.2-vision:11b"]
        case .paddleOCR:
            ["rapidocr-v4-multilingual"]
        }
    }
}

public enum RomanizerEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case deterministic
    case llm
    case disabled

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
    case cloudLLM
    case localLLM
    case deepl
    case disabled

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .cloudLLM: "Cloud LLM"
        case .localLLM: "Local LLM"
        case .deepl: "DeepL / Custom"
        case .disabled: "Disabled"
        }
    }

    public var apiKeyAccount: APIKeyAccount? {
        switch self {
        case .cloudLLM: .gemini
        case .deepl: .deepl
        case .localLLM, .disabled: nil
        }
    }

    public var recommendedModels: [String] {
        switch self {
        case .cloudLLM: ["gemini-2.5-flash", "gpt-4.1-mini"]
        case .localLLM: ["mlx-community/Qwen2.5-7B-Instruct-4bit", "qwen2.5:7b"]
        case .deepl: ["deepl-pro", "deepl-free"]
        case .disabled: []
        }
    }
}

public enum Stage35QAEngine: String, CaseIterable, Identifiable, Codable, Sendable {
    case disabled
    case geminiAPI
    case openAICustom
    case localLLM

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .disabled: "Disabled"
        case .geminiAPI: "Gemini API"
        case .openAICustom: "OpenAI / Claude / Custom"
        case .localLLM: "Local MLX / Ollama LLM"
        }
    }

    public var apiKeyAccount: APIKeyAccount? {
        switch self {
        case .geminiAPI: .gemini
        case .openAICustom: .translationQA
        case .disabled, .localLLM: nil
        }
    }

    public var recommendedModels: [String] {
        switch self {
        case .disabled: []
        case .geminiAPI: ["gemini-2.5-pro", "gemini-2.5-flash"]
        case .openAICustom: ["claude-sonnet-4-5", "gpt-4.1"]
        case .localLLM: ["mlx-community/Qwen2.5-14B-Instruct-4bit", "qwen2.5:14b"]
        }
    }
}

/// Readiness state displayed on each stage card in Settings > Engines & Pipeline.
public enum EngineReadinessStatus: Equatable, Sendable {
    case ready(String?)
    case notDownloaded
    case apiKeyMissing
    case loadedInRAM
    case disabled
    case failed(String)

    public var badgeTitle: String {
        switch self {
        case .ready(let detail):
            (detail?.isEmpty == false) ? "Ready — \(detail!)" : "Ready"
        case .notDownloaded:
            "Not Downloaded"
        case .apiKeyMissing:
            "API Key Missing"
        case .loadedInRAM:
            "Loaded in RAM"
        case .disabled:
            "Disabled"
        case .failed:
            "Check Failed"
        }
    }

    public var symbol: String {
        switch self {
        case .ready: "checkmark.circle.fill"
        case .notDownloaded: "arrow.down.circle"
        case .apiKeyMissing: "key.fill"
        case .loadedInRAM: "memorychip"
        case .disabled: "minus.circle"
        case .failed: "exclamationmark.triangle.fill"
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

    /// Presets selectable explicitly by name (Custom is inferred when stages diverge).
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
/// Contains zero API keys (secrets live strictly in KeychainStore).
public struct EngineConfiguration: Equatable, Codable, Sendable {
    // Stage 1
    public var stage1Engine: Stage1Engine = .appleVision
    public var stage1ScanFPS: Double = 4.0
    public var stage1SimilarityThreshold: Double = 0.85

    // Stage 1.5
    public var stage15Engine: Stage15STTEngine = .mlxWhisper
    public var stage15Model: String = "kaiinui/kotoba-whisper-v2.0-mlx"
    public var stage15MissingLineThresholdMs: Int = 1000

    // Stage 2
    public var stage2Engine: Stage2VisionEngine = .geminiAPI
    public var stage2Model: String = "gemini-2.5-flash"
    public var stage2MediaResolution: GeminiMediaResolution = .high
    public var stage2BatchSize: Int = 18
    public var stage2Temperature: Double = 0.0
    public var stage2CustomBaseURL: String = ""

    // Stage 2.5
    public var romanizerEngine: RomanizerEngine = .deterministic
    public var translatorEngine: TranslatorEngine = .cloudLLM
    public var translatorModel: String = "gemini-2.5-flash"
    public var stage25BatchSize: Int = 25
    public var stage25Temperature: Double = 0.1

    // Stage 3.5
    public var stage35Engine: Stage35QAEngine = .geminiAPI
    public var stage35Model: String = "gemini-2.5-pro"
    public var stage35Temperature: Double = 0.1

    public init() {}
}

/// Registry mapping Pipeline Presets, required tools/extras, and per-stage readiness checks.
public enum EngineRegistry: Sendable {
    public static func configuration(for preset: PipelinePreset) -> EngineConfiguration {
        var config = EngineConfiguration()
        switch preset {
        case .maxAccuracy:
            config.stage1Engine = .appleVision
            config.stage1ScanFPS = 4.0
            config.stage15Engine = .mlxWhisper
            config.stage15Model = "kaiinui/kotoba-whisper-v2.0-mlx"
            config.stage2Engine = .geminiAPI
            config.stage2Model = "gemini-2.5-flash"
            config.stage2MediaResolution = .high
            config.romanizerEngine = .deterministic
            config.translatorEngine = .cloudLLM
            config.translatorModel = "gemini-2.5-flash"
            config.stage35Engine = .geminiAPI
            config.stage35Model = "gemini-2.5-pro"

        case .localOffline:
            config.stage1Engine = .appleVision
            config.stage1ScanFPS = 4.0
            config.stage15Engine = .mlxWhisper
            config.stage15Model = "kaiinui/kotoba-whisper-v2.0-mlx"
            config.stage2Engine = .mlxVLM
            config.stage2Model = "mlx-community/Qwen2.5-VL-7B-Instruct-4bit"
            config.romanizerEngine = .deterministic
            config.translatorEngine = .localLLM
            config.translatorModel = "mlx-community/Qwen2.5-7B-Instruct-4bit"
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

    /// Infers which named preset matches the active engine selections, or `.custom` if modified.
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

    /// External CLI tools required for the current configuration.
    public static func requiredTools(for config: EngineConfiguration) -> [DependencyTool] {
        var tools: [DependencyTool] = [.ffmpeg, .ffprobe]
        let needsPythonWorker = config.stage1Engine == .paddleOCR
            || config.stage15Engine != .disabled
            || config.stage2Engine != .paddleOCR || true // Stage 2 always routes through worker
        if needsPythonWorker {
            tools.append(.uv)
        }
        return tools
    }

    /// Modular uv worker extras required by the active stage engine combination.
    public static func requiredExtras(for config: EngineConfiguration) -> Set<WorkerExtra> {
        var extras: Set<WorkerExtra> = []
        if config.stage1Engine == .paddleOCR || config.stage2Engine == .paddleOCR {
            extras.insert(.paddle)
        }
        if config.stage15Engine == .mlxWhisper {
            extras.insert(.audio)
        }
        if config.stage2Engine == .mlxVLM {
            extras.insert(.mlxVLM)
        }
        if config.romanizerEngine == .deterministic {
            extras.insert(.romanize)
        }
        return extras
    }

    /// Evaluates static readiness for one stage given Keychain presence and cached local models.
    public static func readiness(
        for stage: PipelineStage,
        config: EngineConfiguration,
        hasAPIKey: (APIKeyAccount) -> Bool,
        isLocalModelDownloaded: (String) -> Bool,
        loadedStages: Set<PipelineStage> = []
    ) -> EngineReadinessStatus {
        if loadedStages.contains(stage) {
            return .loadedInRAM
        }

        switch stage {
        case .stage1CueDetection:
            return .ready(nil)

        case .stage15AudioSTT:
            switch config.stage15Engine {
            case .disabled:
                return .disabled
            case .cloudSTT:
                return hasAPIKey(.cloudSTT) ? .ready(nil) : .apiKeyMissing
            case .mlxWhisper:
                return isLocalModelDownloaded(config.stage15Model) ? .ready(nil) : .notDownloaded
            case .whisperCpp, .fasterWhisper:
                return .ready(nil)
            }

        case .stage2VisionOCR:
            if let account = config.stage2Engine.apiKeyAccount {
                return hasAPIKey(account) ? .ready(nil) : .apiKeyMissing
            }
            if config.stage2Engine == .mlxVLM {
                return isLocalModelDownloaded(config.stage2Model) ? .ready(nil) : .notDownloaded
            }
            return .ready(nil)

        case .stage25Enrichment:
            if config.romanizerEngine == .disabled && config.translatorEngine == .disabled {
                return .disabled
            }
            if let account = config.translatorEngine.apiKeyAccount, !hasAPIKey(account) {
                return .apiKeyMissing
            }
            return .ready(nil)

        case .stage35TranslationQA:
            if config.stage35Engine == .disabled {
                return .disabled
            }
            if let account = config.stage35Engine.apiKeyAccount, !hasAPIKey(account) {
                return .apiKeyMissing
            }
            return .ready(nil)
        }
    }
}
