import Foundation

/// SpeechAnalyzer runs in Swift. The other backends are dispatched by the Stage 1.5 worker.
public enum ASRWorkerBackend: String, CaseIterable, Codable, Sendable {
    case appleSpeechAnalyzer
    case mlxWhisper = "mlx_whisper"
    case transformersWhisper = "transformers_whisper"
    case qwen3ASRMLX = "qwen3_asr_mlx"
    case haasMLX = "haas_mlx"
    case mossDiarizeMLX = "moss_diarize_mlx"
    case whisperCpp = "whisper_cpp"
    case fasterWhisper = "faster_whisper"
    case openAITranscribe = "openai_transcribe"
    case geminiTranscribe = "gemini_transcribe"
    case remoteLAN = "remote_lan"

    public var displayLabel: String {
        switch self {
        case .appleSpeechAnalyzer: "SpeechAnalyzer"
        case .mlxWhisper: "MLX Whisper"
        case .transformersWhisper: "Transformers Whisper (MPS)"
        case .qwen3ASRMLX: "MLX Qwen3-ASR"
        case .haasMLX: "haas-mlx (Apple Silicon)"
        case .mossDiarizeMLX: "MLX MOSS Diarize"
        case .whisperCpp: "whisper.cpp"
        case .fasterWhisper: "faster-whisper"
        case .geminiTranscribe: "Gemini Transcribe"
        case .openAITranscribe: "OpenAI Transcribe"
        case .remoteLAN: "Remote / LAN Server"
        }
    }
}

/// Hard per-model capabilities, inference guardrails, and user-facing caveats enforced in BOTH
/// Swift (`Stage15Runner`, `EnginesSettings`, `DependenciesSettings`) and Python (`stage15_stt.py`).
public struct ASRModelCapabilities: Equatable, Codable, Sendable {
    public var modelFamilyID: String
    public var preferredBackend: ASRWorkerBackend
    /// Hard-blocks `initial_prompt` / Show Glossary prompt injection right before inference.
    public var blocksInitialPrompt: Bool
    /// Forces Silero VAD / energy-VAD pre-segmentation into short utterances before inference.
    public var forcesVADPreSegmentation: Bool
    /// Maximum segment length in seconds when VAD pre-segmentation is active.
    public var maxVADSegmentSeconds: Int
    /// Whisper conditioning flag (kept `false` to prevent runaway repetition loops).
    public var conditionOnPreviousText: Bool
    /// Optional `no_repeat_ngram_size` decoding constraint (`5` for an Anime Whisper with PyTorch weights).
    public var noRepeatNgramSize: Int?
    /// Default silence padding in seconds applied around VAD segments (e.g. `0.5` for Kotoba v2.2).
    public var defaultSilencePaddingSeconds: Double
    /// Whether `transformers` must load with `trust_remote_code=True`.
    public var requiresTrustRemoteCode: Bool
    /// Recommended chunk window duration in seconds (e.g. `120` within `60...180` for MOSS).
    public var recommendedChunkSeconds: Int?
    /// Valid chunk duration bounds in seconds when chunking is required.
    public var minChunkSeconds: Int?
    public var maxChunkSeconds: Int?
    /// Optional decoding repetition penalty (e.g. `1.10` for MOSS).
    public var repetitionPenalty: Double?
    /// Whether greedy decoding (`do_sample=False`) is required by the model card.
    public var requiresGreedyDecoding: Bool
    /// Whether the model outputs native speaker diarization turns (`[start][S01]text[end]`).
    public var supportsNativeDiarization: Bool
    /// True when the official repo requires Linux/CUDA (`flash-linear-attention`) and cannot run locally on macOS.
    public var isLinuxCUDAOnly: Bool
    /// Recommended local Apple Silicon repo alternative when `isLinuxCUDAOnly == true`.
    public var appleSiliconAlternativeRepoID: String?
    /// Concise warning headline shown in `InfoPopoverButton` and inline model note.
    public var uiWarningTitle: String
    /// Short one-sentence inline caption displayed beneath the Stage 1.5 model picker.
    public var uiWarningSummary: String
    /// Full guidance shown in the `?` / `(i)` popover explaining enforced guardrails and trade-offs.
    public var uiGuardrailDetails: String
    /// Whether the inline note should display with a warning tone rather than neutral info.
    public var isWarningTone: Bool

    public var maxInlineBytes: Int? {
        switch preferredBackend {
        case .geminiTranscribe: 19_500_000
        case .openAITranscribe, .remoteLAN: 24_000_000
        default: nil
        }
    }
    public var supportsFilesAPI: Bool { preferredBackend == .geminiTranscribe }
    public var maxDiarizationDurationSeconds: Int? { supportsFilesAPI ? 900 : nil }
    public var supportsCustomVocabulary: Bool { !blocksInitialPrompt }
    public var supportsMultiLanguageHints: Bool { supportsFilesAPI || modelFamilyID == "gpt-transcribe" }
    public var supportsDiarization: Bool { supportsNativeDiarization }
    public var supportsWordTimestamps: Bool {
        switch preferredBackend {
        // Anime Whisper was trained without timestamps, so its times are those of the voice detection.
        case .mlxWhisper: modelFamilyID != "anime-whisper"
        case .appleSpeechAnalyzer, .geminiTranscribe, .fasterWhisper: true
        case .remoteLAN: !supportsNativeDiarization && modelFamilyID != "gpt-transcribe" && !blocksInitialPrompt
        default: false
        }
    }
    /// True for chunk-level / non-word-timestamped local ASR backends (Qwen3-ASR MLX, Anime Whisper MLX, Haas MLX)
    /// that must slice Stage 1.5 audio strictly per subtitle cue (1:1) rather than merging multi-cue windows.
    public var requiresPerCueSlicing: Bool {
        switch preferredBackend {
        case .qwen3ASRMLX, .haasMLX: true
        case .mlxWhisper: modelFamilyID == "anime-whisper"
        default: false
        }
    }
    public var forbidsInitialPrompt: Bool { blocksInitialPrompt }
    private var descriptor: HostedModelDescriptor {
        HostedModelDescriptor(id: modelFamilyID, local: preferredBackend != .geminiTranscribe && preferredBackend != .openAITranscribe)
    }
    public var pricingTier: HostedPricingTier { descriptor.pricingTier }
    public var freeTierSummary: String? { descriptor.freeTierSummary }

    public init(
        modelFamilyID: String,
        preferredBackend: ASRWorkerBackend,
        blocksInitialPrompt: Bool = false,
        forcesVADPreSegmentation: Bool = false,
        maxVADSegmentSeconds: Int = 28,
        conditionOnPreviousText: Bool = false,
        noRepeatNgramSize: Int? = nil,
        defaultSilencePaddingSeconds: Double = 0.0,
        requiresTrustRemoteCode: Bool = false,
        recommendedChunkSeconds: Int? = nil,
        minChunkSeconds: Int? = nil,
        maxChunkSeconds: Int? = nil,
        repetitionPenalty: Double? = nil,
        requiresGreedyDecoding: Bool = false,
        supportsNativeDiarization: Bool = false,
        isLinuxCUDAOnly: Bool = false,
        appleSiliconAlternativeRepoID: String? = nil,
        uiWarningTitle: String = "",
        uiWarningSummary: String = "",
        uiGuardrailDetails: String = "",
        isWarningTone: Bool = false
    ) {
        self.modelFamilyID = modelFamilyID
        self.preferredBackend = preferredBackend
        self.blocksInitialPrompt = blocksInitialPrompt
        self.forcesVADPreSegmentation = forcesVADPreSegmentation
        self.maxVADSegmentSeconds = maxVADSegmentSeconds
        self.conditionOnPreviousText = conditionOnPreviousText
        self.noRepeatNgramSize = noRepeatNgramSize
        self.defaultSilencePaddingSeconds = defaultSilencePaddingSeconds
        self.requiresTrustRemoteCode = requiresTrustRemoteCode
        self.recommendedChunkSeconds = recommendedChunkSeconds
        self.minChunkSeconds = minChunkSeconds
        self.maxChunkSeconds = maxChunkSeconds
        self.repetitionPenalty = repetitionPenalty
        self.requiresGreedyDecoding = requiresGreedyDecoding
        self.supportsNativeDiarization = supportsNativeDiarization
        self.isLinuxCUDAOnly = isLinuxCUDAOnly
        self.appleSiliconAlternativeRepoID = appleSiliconAlternativeRepoID
        self.uiWarningTitle = uiWarningTitle
        self.uiWarningSummary = uiWarningSummary
        self.uiGuardrailDetails = uiGuardrailDetails
        self.isWarningTone = isWarningTone
    }

    // MARK: - Canonical Catalog Repo Identifiers

    public static let kotobaV22RepoID = "kotoba-tech/kotoba-whisper-v2.2"
    public static let whisperLargeV3TurboRepoID = "mlx-community/whisper-large-v3-turbo"
    public static let animeWhisperRepoID = "mobiusNT/anime-whisper-mlx"
    public static let qwen3ASRMLXRepoID = "mobiusNT/Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16"
    /// Retired non-MLX Transformers repo ID kept internal solely for automatic preference migration.
    package static let retiredQwen3ASRHFRepoID = "jaykwok/Qwen3-ASR-1.7B-JA-Anime-Galgame-hf"
    public static let haasMLXRepoID = "mrjnzzz/Haas-ja-v1.0-mlx"
    public static let haasOfficialCUDARepoID = "third-intelligence/Haas-ja-v1.0"
    public static let mossDiarizeRepoID = "mobiusNT/MOSS-Transcribe-Diarize-JA-Anime-MLX-bf16"
    /// What a server on the network serves. It runs the PyTorch or GGUF weights, not those for MLX.
    public static let mossDiarizeServerModelID = "jaykwok/MOSS-Transcribe-Diarize-JA-Anime"

    /// Migrates retired local speech model IDs (such as the removed non-MLX Transformers Qwen3-ASR HF repo)
    /// to their canonical Apple Silicon MLX equivalents while leaving Remote LAN server IDs untouched.
    public static func canonicalModelID(
        _ rawModelID: String,
        engine: Stage15STTEngine = .mlxWhisper
    ) -> String {
        let trimmed = rawModelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard engine != .remoteLAN else { return trimmed }
        if trimmed.caseInsensitiveCompare(retiredQwen3ASRHFRepoID) == .orderedSame {
            return qwen3ASRMLXRepoID
        }
        return trimmed
    }

    // MARK: - Resolution & Guardrail Enforcement

    /// Resolves exact capabilities and enforced guardrails for any built-in or custom Stage 1.5 ASR model ID.
    public static func resolve(
        forModelID rawModelID: String,
        engine: Stage15STTEngine = .mlxWhisper
    ) -> ASRModelCapabilities {
        let lower = canonicalModelID(rawModelID, engine: engine).lowercased()

        if engine == .appleSpeechAnalyzer {
            return ASRModelCapabilities(modelFamilyID: engine.rawValue, preferredBackend: .appleSpeechAnalyzer,
                                        blocksInitialPrompt: true)
        }
        if engine == .cloudSTT || lower == "gpt-transcribe" || lower == GeminiModelCatalog.defaultCloudSTTModelID {
            let gemini = engine != .remoteLAN && (lower.isEmpty || lower.hasPrefix("gemini"))
            return ASRModelCapabilities(
                modelFamilyID: gemini ? GeminiModelCatalog.defaultCloudSTTModelID : lower,
                preferredBackend: engine == .remoteLAN ? .remoteLAN : (gemini ? .geminiTranscribe : .openAITranscribe),
                forcesVADPreSegmentation: lower == "gpt-transcribe",
                maxVADSegmentSeconds: lower == "gpt-transcribe" ? 7 : 28,
                supportsNativeDiarization: gemini
            )
        }

        // 1. mobiusNT/anime-whisper-mlx (or an Anime Whisper with PyTorch weights)
        if lower.contains("anime-whisper") {
            let backend: ASRWorkerBackend = engine == .remoteLAN
                ? .remoteLAN
                : (lower.contains("mlx") ? .mlxWhisper : .transformersWhisper)
            return ASRModelCapabilities(
                modelFamilyID: "anime-whisper",
                preferredBackend: backend,
                blocksInitialPrompt: true,
                forcesVADPreSegmentation: true,
                maxVADSegmentSeconds: 28,
                conditionOnPreviousText: false,
                noRepeatNgramSize: backend == .transformersWhisper ? 5 : nil,
                defaultSilencePaddingSeconds: 0.0,
                uiWarningTitle: "Anime Whisper Guardrails & Proper-Noun Bias",
                uiWarningSummary: "Initial prompts hard-blocked · VAD ≤ 28 s forced · Proper-noun bias on out-of-domain anime terms.",
                uiGuardrailDetails: "Never uses initial prompts (blocked automatically to prevent hallucinations). Forces VAD pre-segmentation (≤ 28 s) and condition_on_previous_text=False, and cuts phrases that repeat without an end.\n\nProper-noun bias: trained on visual novels/galgames (skewed toward female voices) and may misspell out-of-domain anime names or fantasy terms — pair with Show Glossary or MOSS 2nd-pass reconciliation.",
                isWarningTone: true
            )
        }

        // 2. kotoba-tech/kotoba-whisper-v2.2 (or custom kotoba GGML/MLX override)
        if lower.contains("kotoba-whisper") {
            let backend: ASRWorkerBackend
            if engine == .remoteLAN {
                backend = .remoteLAN
            } else if engine == .whisperCpp || lower.contains("ggml") {
                backend = .whisperCpp
            } else if engine == .fasterWhisper || lower.contains("faster") {
                backend = .fasterWhisper
            } else if lower.contains("mlx") {
                backend = .mlxWhisper
            } else {
                backend = .transformersWhisper
            }
            return ASRModelCapabilities(
                modelFamilyID: "kotoba-whisper-v2.2",
                preferredBackend: backend,
                blocksInitialPrompt: false,
                forcesVADPreSegmentation: true,
                maxVADSegmentSeconds: 30,
                conditionOnPreviousText: false,
                noRepeatNgramSize: nil,
                defaultSilencePaddingSeconds: 0.5,
                uiWarningTitle: "Kotoba Whisper v2.2 Guardrails",
                uiWarningSummary: "Language hints · VAD chunking · Optional 0.5 s silence padding · Built-in pyannote disabled.",
                uiGuardrailDetails: "Uses the selected language hint, VAD chunking, condition_on_previous_text=False, and optional 0.5 s start/end silence padding per the Kotoba v2.2 model card.\n\nBuilt-in pyannote diarization stays disabled by default because it requires accepting gated Hugging Face terms and supplying an HF token — enable the MOSS 2nd-Pass Diarizer below instead for speaker labels and timestamps.",
                isWarningTone: false
            )
        }

        // 3. mobiusNT/Qwen3-ASR-1.7B-JA-Anime-Galgame-MLX-bf16 (native MLX; retired HF ID maps here automatically)
        if lower.contains("qwen3-asr") {
            return ASRModelCapabilities(
                modelFamilyID: "qwen3-asr-ja-anime-mlx",
                preferredBackend: engine == .remoteLAN ? .remoteLAN : .qwen3ASRMLX,
                blocksInitialPrompt: false,
                forcesVADPreSegmentation: true,
                maxVADSegmentSeconds: 28,
                conditionOnPreviousText: false,
                noRepeatNgramSize: nil,
                defaultSilencePaddingSeconds: 0.0,
                requiresTrustRemoteCode: false,
                uiWarningTitle: "Qwen3-ASR 1.7B Japanese Anime (MLX)",
                uiWarningSummary: "Japanese only · Transcribes each subtitle cue 1:1 on MLX with repetition guardrails.",
                uiGuardrailDetails: "Slices each subtitle cue tightly (±200 ms, clamped to neighbor midpoints) so consecutive lines never merge into one transcript, scales max_tokens to clip duration, and retries or drops degenerate repetition loops on BGM/noise. With custom vocabulary enabled, names from the Character Sheet and Show Glossary help recognize dialogue.",
                isWarningTone: false
            )
        }

        // 4. Haas-ja-v1.0 (Third Intelligence — official CUDA vs Apple Silicon haas-mlx)
        if lower.contains("haas-ja") || lower.contains("haas_ja") || lower.contains("haas-asr") || lower.contains("haas-mlx") {
            let isMLXPort = lower.contains("mlx")
            let isOfficialCUDA = !isMLXPort && (lower.contains("third-intelligence") || engine != .remoteLAN)
            let backend: ASRWorkerBackend = engine == .remoteLAN ? .remoteLAN : .haasMLX
            return ASRModelCapabilities(
                modelFamilyID: isMLXPort ? "haas-ja-v1.0-mlx" : "haas-ja-v1.0",
                preferredBackend: backend,
                blocksInitialPrompt: true,
                forcesVADPreSegmentation: false,
                maxVADSegmentSeconds: 30,
                conditionOnPreviousText: false,
                isLinuxCUDAOnly: isOfficialCUDA && engine != .remoteLAN,
                appleSiliconAlternativeRepoID: haasMLXRepoID,
                uiWarningTitle: "Haas-ja v1.0 (Apple Silicon haas-mlx vs Linux/CUDA)",
                uiWarningSummary: isOfficialCUDA && engine != .remoteLAN
                    ? "Official third-intelligence/Haas-ja-v1.0 is Linux/CUDA-only — use mrjnzzz/Haas-ja-v1.0-mlx locally or a Remote LAN Server."
                    : "Runs via haas-mlx (~76× real-time) · Omits fillers (etto, maa, ano) & short replies (hai) · No vocab boosting yet.",
                uiGuardrailDetails: "Official Haas-ASR (third-intelligence/Haas-ja-v1.0) requires Linux/CUDA flash-linear-attention and is never imported locally on macOS. Local Apple Silicon uses the haas-mlx port (mrjnzzz/Haas-ja-v1.0-mlx, ~76× real-time), or you can route third-intelligence/Haas-ja-v1.0 to a Linux/CUDA Remote LAN Server.\n\nNote: Haas-ja tends to omit spoken fillers (etto, maa, ano) and short replies (hai) and does not yet support custom vocabulary boosting.",
                isWarningTone: true
            )
        }

        // 5. mobiusNT/MOSS-Transcribe-Diarize-JA-Anime-MLX-bf16 (or the original on a server)
        if lower.contains("moss-transcribe-diarize") || lower.contains("moss_transcribe_diarize") {
            return ASRModelCapabilities(
                modelFamilyID: "moss-transcribe-diarize-ja-anime",
                preferredBackend: engine == .remoteLAN ? .remoteLAN : .mossDiarizeMLX,
                blocksInitialPrompt: false,
                forcesVADPreSegmentation: false,
                maxVADSegmentSeconds: 180,
                conditionOnPreviousText: false,
                noRepeatNgramSize: nil,
                defaultSilencePaddingSeconds: 0.0,
                recommendedChunkSeconds: 120,
                minChunkSeconds: 60,
                maxChunkSeconds: 180,
                repetitionPenalty: 1.10,
                requiresGreedyDecoding: true,
                supportsNativeDiarization: true,
                uiWarningTitle: "MOSS Transcribe-Diarize JA Anime (0.9B) Settings",
                uiWarningSummary: "Native MLX · 60–180 s chunks (120 s default) · Greedy decoding · repetition_penalty=1.10.",
                uiGuardrailDetails: "0.9B Japanese Anime joint transcription + speaker diarization model (usable as primary ASR or as the optional 2nd-Pass Diarizer; also supports GGUF/Remote LAN servers). It runs on the GPU through mlx-audio and never runs Python code from its repository.\n\nAutomatically enforces 16 kHz mono WAV/FLAC, 60–180 s chunk windows (default 120 s), greedy decoding (do_sample=False), repetition_penalty=1.10, and double-bracket speaker header normalization ([[S01]] → [S01]).",
                isWarningTone: false
            )
        }

        // 6. Default / Multilingual Whisper or Cloud / Custom
        let defaultBackend: ASRWorkerBackend = switch engine {
        case .appleSpeechAnalyzer: .appleSpeechAnalyzer
        case .mlxWhisper: .mlxWhisper
        case .whisperCpp: .whisperCpp
        case .fasterWhisper: .fasterWhisper
        case .cloudSTT: .geminiTranscribe
        case .remoteLAN: .remoteLAN
        case .disabled: .mlxWhisper
        }
        return ASRModelCapabilities(
            modelFamilyID: lower.contains("whisper-large-v3-turbo") ? "whisper-large-v3-turbo" : "generic-asr",
            preferredBackend: defaultBackend,
            blocksInitialPrompt: false,
            forcesVADPreSegmentation: false,
            maxVADSegmentSeconds: 30,
            conditionOnPreviousText: false,
            uiWarningTitle: "Audio STT Configuration",
            uiWarningSummary: "",
            uiGuardrailDetails: "Uses condition_on_previous_text=False to prevent subtitle repetition loops across silent passages.",
            isWarningTone: false
        )
    }

    /// Hard guardrail: strips any `initial_prompt` / Show Glossary prompt to `nil` whenever the target
    /// model blocks prompts (e.g. Anime Whisper or `Haas-ja-v1.0`).
    public static func sanitizedInitialPrompt(_ prompt: String?, forModelID modelID: String) -> String? {
        let caps = resolve(forModelID: modelID)
        if caps.blocksInitialPrompt {
            return nil
        }
        let trimmed = prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Returns a clear blocking error message if the user picked a Linux/CUDA-only repo on local macOS.
    public static func localPlatformBlockReason(
        modelID: String,
        engine: Stage15STTEngine
    ) -> String? {
        guard engine != .remoteLAN && engine != .cloudSTT && engine != .disabled else {
            return nil
        }
        let caps = resolve(forModelID: modelID, engine: engine)
        guard caps.isLinuxCUDAOnly else { return nil }
        let alt = caps.appleSiliconAlternativeRepoID ?? haasMLXRepoID
        return "\(modelID) requires Linux/CUDA (flash-linear-attention) and cannot run locally on macOS. Switch to \(alt) for local Apple Silicon (haas-mlx) or select Engine: LAN / Remote Server."
    }
}
