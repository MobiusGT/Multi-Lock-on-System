import Foundation

/// Commands supported by the `multi_lock_on_system_worker` NDJSON stdio protocol.
public enum WorkerCommand: String, CaseIterable, Codable, Sendable {
    case testEngine = "test_engine"
    case stage1 = "stage1"
    case stage15STT = "stage15_stt"
    case stage2OCR = "stage2_ocr"
    case stage25Enrich = "stage25_enrich"
    case stage35QA = "stage35_qa"
    case inspectDVD = "inspect_dvd"
    case decodeBitmapSubtitles = "decode_bitmap_subtitles"
    case polishLine = "polish_line"
    case judgeConflicts = "judge_conflicts"
    case generateAIDraft = "generate_ai_draft"
    case extractGlossary = "extract_glossary"
    case generateChapters = "generate_chapters"
    case alignKaraoke = "align_karaoke"
    case collectFonts = "collect_fonts"
    case snapFrameTiming = "snap_frame_timing"
    case hygieneASS = "hygiene_ass"
    case rawSignOCR = "raw_sign_ocr"
    case translateSubtitles = "translate_subtitles"
    case selectiveReextract = "selective_reextract"
    /// 19d: `WorkerProtocol+V130.swift` has the payloads of this one.
    case alignKaraokeSyllables = "align_karaoke_syllables"
    /// 19o/19p: 30-second sequential vocal separation benchmark (`WorkerProtocol+V130.swift`).
    case vocalIsolationShootout = "vocal_isolation_shootout"
}

// MARK: - Shared Input Data Types

public struct WorkerGlossaryTerm: Equatable, Codable, Sendable {
    public var term: String
    public var reading: String
    public var category: String

    public init(term: String, reading: String = "", category: String = "Name") {
        self.term = term
        self.reading = reading
        self.category = category
    }
}

public struct WorkerStyleSample: Equatable, Codable, Sendable {
    public var label: String
    public var zone: String
    public var imagePath: String

    public init(label: String, zone: String = "bottom", imagePath: String) {
        self.label = label
        self.zone = zone
        self.imagePath = imagePath
    }
}

public struct WorkerCueInput: Equatable, Codable, Sendable {
    public var id: String
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zone: String
    public var cropPath: String
    public var stage1Text: String
    public var stage1Confidence: Double?
    public var wasAutoExpanded: Bool
    public var clippedEdges: [String]
    public var isMissingLineProbe: Bool
    public var isTypesetSweepProbe: Bool
    public var isBitmapSubtitle: Bool?

    public init(
        id: String,
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: String = "bottom",
        cropPath: String,
        stage1Text: String = "",
        stage1Confidence: Double? = nil,
        wasAutoExpanded: Bool = false,
        clippedEdges: [String] = [],
        isMissingLineProbe: Bool = false,
        isTypesetSweepProbe: Bool = false,
        isBitmapSubtitle: Bool? = nil
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.zone = zone
        self.cropPath = cropPath
        self.stage1Text = stage1Text
        self.stage1Confidence = stage1Confidence
        self.wasAutoExpanded = wasAutoExpanded
        self.clippedEdges = clippedEdges
        self.isMissingLineProbe = isMissingLineProbe
        self.isTypesetSweepProbe = isTypesetSweepProbe
        self.isBitmapSubtitle = isBitmapSubtitle
    }
}

public struct WorkerSTTSegmentInput: Equatable, Codable, Sendable {
    public var id: String
    public var startMs: Int
    public var endMs: Int
    public var language: String
    public var text: String
    public var romanized: String?
    public var englishTranslation: String?
    public var speakerLabel: String?
    public var primaryDialogueText: String?
    public var mossDialogueText: String?
    public var reconciliationSource: String?
    public var reconciliationNote: String?
    /// The cue that the segment was transcribed for (Stage 2.5).
    public var cueID: String?

    public init(
        id: String,
        startMs: Int,
        endMs: Int,
        language: String,
        text: String,
        romanized: String? = nil,
        englishTranslation: String? = nil,
        speakerLabel: String? = nil,
        primaryDialogueText: String? = nil,
        mossDialogueText: String? = nil,
        reconciliationSource: String? = nil,
        reconciliationNote: String? = nil,
        cueID: String? = nil
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.language = language
        self.text = text
        self.romanized = romanized
        self.englishTranslation = englishTranslation
        self.speakerLabel = speakerLabel
        self.primaryDialogueText = primaryDialogueText
        self.mossDialogueText = mossDialogueText
        self.reconciliationSource = reconciliationSource
        self.reconciliationNote = reconciliationNote
        self.cueID = cueID
    }
}

public struct WorkerQACueInput: Equatable, Codable, Sendable {
    public var id: String
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var ocrText: String
    public var sttOriginal: String
    public var sttRomanized: String
    public var sttEnglish: String
    /// Optional speaker name or diarization ID (12-14b) fed into opt-in Translation QA prompts.
    public var speakerLabel: String?

    public init(
        id: String,
        index: Int,
        startMs: Int,
        endMs: Int,
        ocrText: String,
        sttOriginal: String = "",
        sttRomanized: String = "",
        sttEnglish: String = "",
        speakerLabel: String? = nil
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.ocrText = ocrText
        self.sttOriginal = sttOriginal
        self.sttRomanized = sttRomanized
        self.sttEnglish = sttEnglish
        self.speakerLabel = speakerLabel
    }
}

// MARK: - Per-Command Request Payloads (API keys are NEVER placed in JSON; passed via env vars only)

public struct WorkerTestEnginePayload: Equatable, Codable, Sendable {
    public var stage: String
    public var engine: String
    public var model: String
    public var baseURL: String?
    public var apiKeyPresent: Bool
    public var localModelPath: String?
    public var simulateDelaySeconds: Double?

    public init(
        stage: String,
        engine: String,
        model: String,
        baseURL: String? = nil,
        apiKeyPresent: Bool = false,
        localModelPath: String? = nil,
        simulateDelaySeconds: Double? = nil
    ) {
        self.stage = stage
        self.engine = engine
        self.model = model
        self.baseURL = baseURL
        self.apiKeyPresent = apiKeyPresent
        self.localModelPath = localModelPath
        self.simulateDelaySeconds = simulateDelaySeconds
    }
}

public struct WorkerStage1Payload: Equatable, Codable, Sendable {
    public var jobID: String
    public var videoPath: String
    public var engine: String
    public var scanFPS: Double
    public var similarityThreshold: Double
    public var bottomZone: NormalizedRect
    public var topZone: NormalizedRect?
    public var exclusionMasks: [NormalizedRect]
    public var outputDir: String

    public init(
        jobID: String,
        videoPath: String,
        engine: String,
        scanFPS: Double = 4.0,
        similarityThreshold: Double = 0.85,
        bottomZone: NormalizedRect = .defaultBottomZone,
        topZone: NormalizedRect? = nil,
        exclusionMasks: [NormalizedRect] = [],
        outputDir: String
    ) {
        self.jobID = jobID
        self.videoPath = videoPath
        self.engine = engine
        self.scanFPS = scanFPS
        self.similarityThreshold = similarityThreshold
        self.bottomZone = bottomZone
        self.topZone = topZone
        self.exclusionMasks = exclusionMasks
        self.outputDir = outputDir
    }
}

/// Subtitle cue span passed to Stage 1.5 STT so audio is transcribed in independent
/// buffered subtitle windows (`<= 26 s`) or 1:1 per-cue slices instead of continuously across the full episode.
public struct WorkerSubtitleCueSpan: Equatable, Codable, Hashable, Sendable {
    public var cueID: String?
    public var startMs: Int
    public var endMs: Int
    /// 20n-QA4: True for OP/ED or karaoke singing cues so loud music windows never merge with nearby dialogue cues.
    public var isMusic: Bool?

    public init(cueID: String? = nil, startMs: Int, endMs: Int, isMusic: Bool? = nil) {
        self.cueID = cueID
        self.startMs = startMs
        self.endMs = endMs
        self.isMusic = isMusic
    }
}

public struct WorkerStage15STTPayload: Equatable, Codable, Sendable {
    public var includeRomaji: Bool?
    public var jobID: String
    public var audioWavPath: String
    public var sourceLanguage: String
    public var engine: String
    public var model: String
    public var asrFamily: String?
    public var allowCustomRemoteCode: Bool
    public var sttLanguageHintMode: STTLanguageHintMode
    public var sttExplicitLanguageCodes: [String]
    public var sttEnableCustomVocabulary: Bool
    public var sttIncludeGlossaryInVocabulary: Bool
    public var sttExtraVocabularyTerms: [String]
    public var geminiTranscribeEnableDiarization: Bool
    public var geminiTranscribeEnableWordTimestamps: Bool
    public var geminiTranscribeMode: String
    public var sttLanguageHints: [String]?
    public var sttCustomVocabulary: [String]?
    /// Optional unstructured context for gpt-transcribe, separate from keyword biasing.
    public var prompt: String?
    public var baseURL: String?
    public var glossary: [WorkerGlossaryTerm]
    public var chunkDurationSeconds: Int
    public var chunkOverlapSeconds: Int
    public var outputDir: String
    public var checkpointFingerprint: String?
    public var maxRateLimitWaitSeconds: Int?
    public var dailyQuotaAction: String?
    public var fallbackEngine: String?
    public var fallbackModel: String?
    public var fallbackBaseURL: String?
    /// Optional start/end silence padding in seconds for Kotoba Whisper v2.2 VAD segments.
    public var silencePaddingSeconds: Double?
    /// Optional 2nd-pass MOSS diarization & dual-dialogue reconciliation parameters (S-038).
    public var enableMossSecondPass: Bool?
    public var mossExecutionMode: String?
    public var mossModel: String?
    public var mossBaseURL: String?
    public var mossReconciliationMode: String?
    public var tieBreakerEngine: String?
    public var tieBreakerModel: String?
    public var tieBreakerBaseURL: String?
    /// Optional 12-22 local vocal isolation mode (`off` | `spectral_vocal_focus` | `neural_if_installed`).
    public var vocalIsolationMode: String?
    /// 20n-QA3: Optional subtitle cue spans for subtitle-windowed Stage 1.5 transcription (`<= 26 s` windows).
    public var subtitleCues: [WorkerSubtitleCueSpan]?
    /// The cues of `subtitleCues` to transcribe after retiming, for per-cue engines. Nil transcribes all of them.
    public var transcribeCueIDs: [String]?
    /// Optional local mock chunk payloads used strictly in offline automated unit/self tests.
    public var mockChunkResponses: [String]?
    public var mockMossChunkResponses: [String]?
    public var mockTieBreakerResponse: String?

    public init(
        jobID: String,
        audioWavPath: String,
        sourceLanguage: String,
        engine: String,
        model: String,
        asrFamily: String? = nil,
        allowCustomRemoteCode: Bool = false,
        sttLanguageHintMode: STTLanguageHintMode = .autoFromMKV,
        sttExplicitLanguageCodes: [String] = [],
        sttEnableCustomVocabulary: Bool = true,
        sttIncludeGlossaryInVocabulary: Bool = true,
        sttExtraVocabularyTerms: [String] = [],
        geminiTranscribeEnableDiarization: Bool = true,
        geminiTranscribeEnableWordTimestamps: Bool = true,
        geminiTranscribeMode: String = "verbatim",
        sttLanguageHints: [String]? = nil,
        sttCustomVocabulary: [String]? = nil,
        prompt: String? = nil,
        baseURL: String? = nil,
        glossary: [WorkerGlossaryTerm] = [],
        chunkDurationSeconds: Int = 300,
        chunkOverlapSeconds: Int = 5,
        outputDir: String,
        checkpointFingerprint: String? = nil,
        maxRateLimitWaitSeconds: Int? = nil,
        dailyQuotaAction: String? = nil,
        fallbackEngine: String? = nil,
        fallbackModel: String? = nil,
        fallbackBaseURL: String? = nil,
        silencePaddingSeconds: Double? = nil,
        enableMossSecondPass: Bool? = nil,
        mossExecutionMode: String? = nil,
        mossModel: String? = nil,
        mossBaseURL: String? = nil,
        mossReconciliationMode: String? = nil,
        tieBreakerEngine: String? = nil,
        tieBreakerModel: String? = nil,
        tieBreakerBaseURL: String? = nil,
        vocalIsolationMode: String? = nil,
        subtitleCues: [WorkerSubtitleCueSpan]? = nil,
        transcribeCueIDs: [String]? = nil,
        mockChunkResponses: [String]? = nil,
        mockMossChunkResponses: [String]? = nil,
        mockTieBreakerResponse: String? = nil
    ) {
        self.jobID = jobID
        self.audioWavPath = audioWavPath
        self.sourceLanguage = sourceLanguage
        self.engine = engine
        self.model = model
        self.asrFamily = asrFamily
        self.allowCustomRemoteCode = allowCustomRemoteCode
        self.sttLanguageHintMode = sttLanguageHintMode
        self.sttExplicitLanguageCodes = sttExplicitLanguageCodes
        self.sttEnableCustomVocabulary = sttEnableCustomVocabulary
        self.sttIncludeGlossaryInVocabulary = sttIncludeGlossaryInVocabulary
        self.sttExtraVocabularyTerms = sttExtraVocabularyTerms
        self.geminiTranscribeEnableDiarization = geminiTranscribeEnableDiarization
        self.geminiTranscribeEnableWordTimestamps = geminiTranscribeEnableWordTimestamps
        self.geminiTranscribeMode = geminiTranscribeMode
        self.sttLanguageHints = sttLanguageHints
        self.sttCustomVocabulary = sttCustomVocabulary
        self.prompt = prompt
        self.baseURL = baseURL
        self.glossary = glossary
        self.chunkDurationSeconds = chunkDurationSeconds
        self.chunkOverlapSeconds = chunkOverlapSeconds
        self.outputDir = outputDir
        self.checkpointFingerprint = checkpointFingerprint
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.dailyQuotaAction = dailyQuotaAction
        self.fallbackEngine = fallbackEngine
        self.fallbackModel = fallbackModel
        self.fallbackBaseURL = fallbackBaseURL
        self.silencePaddingSeconds = silencePaddingSeconds
        self.enableMossSecondPass = enableMossSecondPass
        self.mossExecutionMode = mossExecutionMode
        self.mossModel = mossModel
        self.mossBaseURL = mossBaseURL
        self.mossReconciliationMode = mossReconciliationMode
        self.tieBreakerEngine = tieBreakerEngine
        self.tieBreakerModel = tieBreakerModel
        self.tieBreakerBaseURL = tieBreakerBaseURL
        self.vocalIsolationMode = vocalIsolationMode
        self.subtitleCues = subtitleCues
        self.transcribeCueIDs = transcribeCueIDs
        self.mockChunkResponses = mockChunkResponses
        self.mockMossChunkResponses = mockMossChunkResponses
        self.mockTieBreakerResponse = mockTieBreakerResponse
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        jobID = try c.decode(String.self, forKey: .jobID)
        audioWavPath = try c.decode(String.self, forKey: .audioWavPath)
        asrFamily = try c.decodeIfPresent(String.self, forKey: .asrFamily)
        allowCustomRemoteCode = try c.decodeIfPresent(Bool.self, forKey: .allowCustomRemoteCode) ?? false
        sourceLanguage = try c.decode(String.self, forKey: .sourceLanguage)
        engine = try c.decode(String.self, forKey: .engine)
        model = try c.decode(String.self, forKey: .model)
        baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL)
        glossary = try c.decodeIfPresent([WorkerGlossaryTerm].self, forKey: .glossary) ?? []
        chunkDurationSeconds = try c.decodeIfPresent(Int.self, forKey: .chunkDurationSeconds) ?? 300
        chunkOverlapSeconds = try c.decodeIfPresent(Int.self, forKey: .chunkOverlapSeconds) ?? 5
        outputDir = try c.decode(String.self, forKey: .outputDir)
        checkpointFingerprint = try c.decodeIfPresent(String.self, forKey: .checkpointFingerprint)
        maxRateLimitWaitSeconds = try c.decodeIfPresent(Int.self, forKey: .maxRateLimitWaitSeconds)
        dailyQuotaAction = try c.decodeIfPresent(String.self, forKey: .dailyQuotaAction)
        fallbackEngine = try c.decodeIfPresent(String.self, forKey: .fallbackEngine)
        fallbackModel = try c.decodeIfPresent(String.self, forKey: .fallbackModel)
        fallbackBaseURL = try c.decodeIfPresent(String.self, forKey: .fallbackBaseURL)
        silencePaddingSeconds = try c.decodeIfPresent(Double.self, forKey: .silencePaddingSeconds)
        enableMossSecondPass = try c.decodeIfPresent(Bool.self, forKey: .enableMossSecondPass)
        mossExecutionMode = try c.decodeIfPresent(String.self, forKey: .mossExecutionMode)
        mossModel = try c.decodeIfPresent(String.self, forKey: .mossModel)
        mossBaseURL = try c.decodeIfPresent(String.self, forKey: .mossBaseURL)
        mossReconciliationMode = try c.decodeIfPresent(String.self, forKey: .mossReconciliationMode)
        tieBreakerEngine = try c.decodeIfPresent(String.self, forKey: .tieBreakerEngine)
        tieBreakerModel = try c.decodeIfPresent(String.self, forKey: .tieBreakerModel)
        tieBreakerBaseURL = try c.decodeIfPresent(String.self, forKey: .tieBreakerBaseURL)
        vocalIsolationMode = try c.decodeIfPresent(String.self, forKey: .vocalIsolationMode)
        subtitleCues = try c.decodeIfPresent([WorkerSubtitleCueSpan].self, forKey: .subtitleCues)
        transcribeCueIDs = try c.decodeIfPresent([String].self, forKey: .transcribeCueIDs)
        mockChunkResponses = try c.decodeIfPresent([String].self, forKey: .mockChunkResponses)
        mockMossChunkResponses = try c.decodeIfPresent([String].self, forKey: .mockMossChunkResponses)
        mockTieBreakerResponse = try c.decodeIfPresent(String.self, forKey: .mockTieBreakerResponse)
        sttLanguageHintMode = try c.decodeIfPresent(STTLanguageHintMode.self, forKey: .sttLanguageHintMode) ?? .autoFromMKV
        sttExplicitLanguageCodes = try c.decodeIfPresent([String].self, forKey: .sttExplicitLanguageCodes) ?? []
        sttEnableCustomVocabulary = try c.decodeIfPresent(Bool.self, forKey: .sttEnableCustomVocabulary) ?? true
        sttIncludeGlossaryInVocabulary = try c.decodeIfPresent(Bool.self, forKey: .sttIncludeGlossaryInVocabulary) ?? true
        sttExtraVocabularyTerms = try c.decodeIfPresent([String].self, forKey: .sttExtraVocabularyTerms) ?? []
        geminiTranscribeEnableDiarization = try c.decodeIfPresent(Bool.self, forKey: .geminiTranscribeEnableDiarization) ?? true
        geminiTranscribeEnableWordTimestamps = try c.decodeIfPresent(Bool.self, forKey: .geminiTranscribeEnableWordTimestamps) ?? true
        geminiTranscribeMode = try c.decodeIfPresent(String.self, forKey: .geminiTranscribeMode) ?? "verbatim"
        sttLanguageHints = try c.decodeIfPresent([String].self, forKey: .sttLanguageHints)
        sttCustomVocabulary = try c.decodeIfPresent([String].self, forKey: .sttCustomVocabulary)
        prompt = try c.decodeIfPresent(String.self, forKey: .prompt)
    }
}

public struct WorkerStage2OCRPayload: Equatable, Codable, Sendable {
    public var jobID: String
    public var engine: String
    public var model: String
    public var mediaResolution: String
    public var thinkingLevel: String
    public var batchSize: Int
    public var temperature: Double
    public var baseURL: String?
    public var sourceLanguage: String
    public var cues: [WorkerCueInput]
    public var styleSamples: [WorkerStyleSample]
    public var glossary: [WorkerGlossaryTerm]
    public var sttSegments: [WorkerSTTSegmentInput]
    public var outputDir: String
    public var checkpointFingerprint: String?
    public var maxRateLimitWaitSeconds: Int?
    public var dailyQuotaAction: String?
    public var fallbackEngine: String?
    public var fallbackModel: String?
    public var fallbackBaseURL: String?
    public var isBitmapInput: Bool?
    public var skipVLMOnHighConfidenceBitmap: Bool?
    /// Optional local mock payload map used strictly in offline automated unit/self tests.
    public var mockBatchResponses: [String]?

    public init(
        jobID: String,
        engine: String,
        model: String,
        mediaResolution: String = "HIGH",
        thinkingLevel: String = "low",
        batchSize: Int = 24,
        temperature: Double = 0.0,
        baseURL: String? = nil,
        sourceLanguage: String = "jpn",
        cues: [WorkerCueInput],
        styleSamples: [WorkerStyleSample] = [],
        glossary: [WorkerGlossaryTerm] = [],
        sttSegments: [WorkerSTTSegmentInput] = [],
        outputDir: String,
        checkpointFingerprint: String? = nil,
        maxRateLimitWaitSeconds: Int? = nil,
        dailyQuotaAction: String? = nil,
        fallbackEngine: String? = nil,
        fallbackModel: String? = nil,
        fallbackBaseURL: String? = nil,
        isBitmapInput: Bool? = nil,
        skipVLMOnHighConfidenceBitmap: Bool? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        self.jobID = jobID
        self.engine = engine
        self.model = model
        self.mediaResolution = mediaResolution
        self.thinkingLevel = thinkingLevel
        self.batchSize = batchSize
        self.temperature = temperature
        self.baseURL = baseURL
        self.sourceLanguage = sourceLanguage
        self.cues = cues
        self.styleSamples = styleSamples
        self.glossary = glossary
        self.sttSegments = sttSegments
        self.outputDir = outputDir
        self.checkpointFingerprint = checkpointFingerprint
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.dailyQuotaAction = dailyQuotaAction
        self.fallbackEngine = fallbackEngine
        self.fallbackModel = fallbackModel
        self.fallbackBaseURL = fallbackBaseURL
        self.isBitmapInput = isBitmapInput
        self.skipVLMOnHighConfidenceBitmap = skipVLMOnHighConfidenceBitmap
        self.mockBatchResponses = mockBatchResponses
    }
}

public struct WorkerStage25EnrichPayload: Equatable, Codable, Sendable {
    public var jobID: String
    public var sourceLanguage: String
    public var romanizerEngine: String
    public var translatorEngine: String
    public var translatorModel: String
    public var baseURL: String?
    public var batchSize: Int
    public var temperature: Double
    public var glossary: [WorkerGlossaryTerm]
    public var segments: [WorkerSTTSegmentInput]
    public var outputDir: String
    public var checkpointFingerprint: String?
    public var maxRateLimitWaitSeconds: Int?
    public var dailyQuotaAction: String?
    public var fallbackEngine: String?
    public var fallbackModel: String?
    public var fallbackBaseURL: String?
    /// Optional local mock batch responses used strictly in offline automated unit/self tests.
    public var mockBatchResponses: [String]?
    /// 12-4 honorific retention (`flag_mismatches` is read as `flag` by the worker); nil keeps legacy Stage 2.5 behavior.
    public var honorificsPolicy: HonorificsPolicy?
    /// Per-show overrides (`strip` | `keep` | `replaceWith`) applied before tier defaults.
    public var customHonorifics: [CustomHonorificRule]?

    public init(
        jobID: String,
        sourceLanguage: String,
        romanizerEngine: String,
        translatorEngine: String,
        translatorModel: String,
        baseURL: String? = nil,
        batchSize: Int = 25,
        temperature: Double = 0.1,
        glossary: [WorkerGlossaryTerm] = [],
        segments: [WorkerSTTSegmentInput],
        outputDir: String,
        checkpointFingerprint: String? = nil,
        maxRateLimitWaitSeconds: Int? = nil,
        dailyQuotaAction: String? = nil,
        fallbackEngine: String? = nil,
        fallbackModel: String? = nil,
        fallbackBaseURL: String? = nil,
        mockBatchResponses: [String]? = nil,
        honorificsPolicy: HonorificsPolicy? = nil,
        customHonorifics: [CustomHonorificRule]? = nil
    ) {
        self.jobID = jobID
        self.sourceLanguage = sourceLanguage
        self.romanizerEngine = romanizerEngine
        self.translatorEngine = translatorEngine
        self.translatorModel = translatorModel
        self.baseURL = baseURL
        self.batchSize = batchSize
        self.temperature = temperature
        self.glossary = glossary
        self.segments = segments
        self.outputDir = outputDir
        self.checkpointFingerprint = checkpointFingerprint
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.dailyQuotaAction = dailyQuotaAction
        self.fallbackEngine = fallbackEngine
        self.fallbackModel = fallbackModel
        self.fallbackBaseURL = fallbackBaseURL
        self.mockBatchResponses = mockBatchResponses
        self.honorificsPolicy = honorificsPolicy
        self.customHonorifics = customHonorifics
    }
}

public struct WorkerStage35QAPayload: Equatable, Codable, Sendable {
    public var jobID: String
    public var sourceLanguage: String
    public var engine: String
    public var model: String
    public var thinkingLevel: String
    public var temperature: Double
    public var baseURL: String?
    public var batchSize: Int
    public var glossary: [WorkerGlossaryTerm]
    public var cues: [WorkerQACueInput]
    public var outputDir: String
    public var checkpointFingerprint: String?
    public var maxRateLimitWaitSeconds: Int?
    public var dailyQuotaAction: String?
    public var fallbackEngine: String?
    public var fallbackModel: String?
    public var fallbackBaseURL: String?
    /// Optional Character Sheet & Relationship-Aware Honorifics prompt guidance (12-14b).
    public var characterSheetContext: String?
    /// Optional local mock batch responses used strictly in offline automated unit/self tests.
    public var mockBatchResponses: [String]?

    public init(
        jobID: String,
        sourceLanguage: String,
        engine: String,
        model: String,
        thinkingLevel: String = "medium",
        temperature: Double = 0.1,
        baseURL: String? = nil,
        batchSize: Int = 20,
        glossary: [WorkerGlossaryTerm] = [],
        cues: [WorkerQACueInput],
        outputDir: String,
        checkpointFingerprint: String? = nil,
        maxRateLimitWaitSeconds: Int? = nil,
        dailyQuotaAction: String? = nil,
        fallbackEngine: String? = nil,
        fallbackModel: String? = nil,
        fallbackBaseURL: String? = nil,
        characterSheetContext: String? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        self.jobID = jobID
        self.sourceLanguage = sourceLanguage
        self.engine = engine
        self.model = model
        self.thinkingLevel = thinkingLevel
        self.temperature = temperature
        self.baseURL = baseURL
        self.batchSize = batchSize
        self.glossary = glossary
        self.cues = cues
        self.outputDir = outputDir
        self.checkpointFingerprint = checkpointFingerprint
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.dailyQuotaAction = dailyQuotaAction
        self.fallbackEngine = fallbackEngine
        self.fallbackModel = fallbackModel
        self.fallbackBaseURL = fallbackBaseURL
        self.characterSheetContext = characterSheetContext
        self.mockBatchResponses = mockBatchResponses
    }
}

// MARK: - S-028 DVD & VobSub Bitmap Subtitle Payloads

public struct WorkerInspectDVDPayload: Equatable, Codable, Sendable {
    public var sourceKind: String
    public var sourcePath: String
    public var companionIFOPath: String?

    public init(sourceKind: String, sourcePath: String, companionIFOPath: String? = nil) {
        self.sourceKind = sourceKind
        self.sourcePath = sourcePath
        self.companionIFOPath = companionIFOPath
    }
}

public struct WorkerDecodeBitmapPayload: Equatable, Codable, Sendable {
    public var jobID: String
    public var sourceKind: String
    public var sourcePath: String
    public var companionSubPath: String?
    public var companionIFOPath: String?
    public var subtitleStreamID: Int
    public var titleNumber: Int
    public var forcedOnly: Bool?
    public var outputDir: String

    public init(
        jobID: String,
        sourceKind: String,
        sourcePath: String,
        companionSubPath: String? = nil,
        companionIFOPath: String? = nil,
        subtitleStreamID: Int = 0x20,
        titleNumber: Int = 1,
        forcedOnly: Bool? = nil,
        outputDir: String
    ) {
        self.jobID = jobID
        self.sourceKind = sourceKind
        self.sourcePath = sourcePath
        self.companionSubPath = companionSubPath
        self.companionIFOPath = companionIFOPath
        self.subtitleStreamID = subtitleStreamID
        self.titleNumber = titleNumber
        self.forcedOnly = forcedOnly
        self.outputDir = outputDir
    }
}

// MARK: - S-034 AI Line Polish Payloads

public struct WorkerPolishCandidate: Equatable, Codable, Sendable {
    public var slotIndex: Int
    public var label: String
    public var text: String

    public init(slotIndex: Int, label: String, text: String) {
        self.slotIndex = slotIndex
        self.label = label
        self.text = text
    }
}

public struct WorkerPolishContextLine: Equatable, Codable, Sendable {
    public var text: String
    public var romaji: String
    public var originalText: String

    public init(text: String, romaji: String = "", originalText: String = "") {
        self.text = text
        self.romaji = romaji
        self.originalText = originalText
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        self.romaji = try c.decodeIfPresent(String.self, forKey: .romaji) ?? ""
        self.originalText = try c.decodeIfPresent(String.self, forKey: .originalText) ?? ""
    }
}

public struct WorkerPolishLinePayload: Equatable, Codable, Sendable {
    public var engine: String
    public var model: String
    public var baseURL: String?
    public var temperature: Double
    public var sourceLanguage: String
    public var currentMasterText: String
    public var candidateLines: [WorkerPolishCandidate]
    public var originalCC: String
    public var romaji: String
    public var aiTranslation: String
    public var prevContext: [WorkerPolishContextLine]
    public var nextContext: [WorkerPolishContextLine]
    public var glossary: [WorkerGlossaryTerm]
    public var toneHint: String?
    public var durationMs: Int?
    public var speakerLabel: String?
    public var speakerDescription: String?
    public var honorificsPolicy: String?
    public var userNudge: String?
    public var maxRateLimitWaitSeconds: Int?
    /// Optional local mock JSON payloads used strictly in offline automated unit/self tests.
    public var mockResponses: [String]?

    public init(
        engine: String,
        model: String,
        baseURL: String? = nil,
        temperature: Double = 0.35,
        sourceLanguage: String = "jpn",
        currentMasterText: String,
        candidateLines: [WorkerPolishCandidate] = [],
        originalCC: String = "",
        romaji: String = "",
        aiTranslation: String = "",
        prevContext: [WorkerPolishContextLine] = [],
        nextContext: [WorkerPolishContextLine] = [],
        glossary: [WorkerGlossaryTerm] = [],
        toneHint: String? = nil,
        durationMs: Int? = nil,
        speakerLabel: String? = nil,
        speakerDescription: String? = nil,
        honorificsPolicy: String? = nil,
        userNudge: String? = nil,
        maxRateLimitWaitSeconds: Int? = 60,
        mockResponses: [String]? = nil
    ) {
        self.engine = engine
        self.model = model
        self.baseURL = baseURL
        self.temperature = temperature
        self.sourceLanguage = sourceLanguage
        self.currentMasterText = currentMasterText
        self.candidateLines = candidateLines
        self.originalCC = originalCC
        self.romaji = romaji
        self.aiTranslation = aiTranslation
        self.prevContext = prevContext
        self.nextContext = nextContext
        self.glossary = glossary
        self.toneHint = toneHint
        self.durationMs = durationMs
        self.speakerLabel = speakerLabel
        self.speakerDescription = speakerDescription
        self.honorificsPolicy = honorificsPolicy
        self.userNudge = userNudge
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.mockResponses = mockResponses
    }
}

// MARK: - S-053 AI Drafts Payloads

public struct WorkerAIDraftCueInput: Equatable, Codable, Sendable {
    public var id: String
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var speakerLabel: String?

    public init(
        id: String,
        index: Int,
        startMs: Int,
        endMs: Int,
        text: String,
        speakerLabel: String? = nil
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.speakerLabel = speakerLabel
    }
}

public struct WorkerGenerateAIDraftPayload: Equatable, Codable, Sendable {
    public var engine: String
    public var model: String
    public var baseURL: String?
    public var temperature: Double
    public var sourceLanguage: String
    public var honorificsPolicy: String
    public var glossary: [WorkerGlossaryTerm]
    public var cues: [WorkerAIDraftCueInput]
    public var maxRateLimitWaitSeconds: Int?
    public var mockResponses: [String]?

    public init(
        engine: String,
        model: String,
        baseURL: String? = nil,
        temperature: Double = 0.25,
        sourceLanguage: String = "jpn",
        honorificsPolicy: String = "flag_mismatches",
        glossary: [WorkerGlossaryTerm] = [],
        cues: [WorkerAIDraftCueInput],
        maxRateLimitWaitSeconds: Int? = 60,
        mockResponses: [String]? = nil
    ) {
        self.engine = engine
        self.model = model
        self.baseURL = baseURL
        self.temperature = temperature
        self.sourceLanguage = sourceLanguage
        self.honorificsPolicy = honorificsPolicy
        self.glossary = glossary
        self.cues = cues
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.mockResponses = mockResponses
    }
}

public struct WorkerAIDraftCueOutput: Identifiable, Equatable, Codable, Sendable {
    public var id: String
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var sourceText: String
    public var englishText: String
    public var romajiText: String
    public var speakerLabel: String
    public var confidence: Stage2ConfidenceTier

    public init(
        id: String,
        index: Int,
        startMs: Int,
        endMs: Int,
        sourceText: String,
        englishText: String,
        romajiText: String,
        speakerLabel: String = "",
        confidence: Stage2ConfidenceTier = .medium
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.sourceText = sourceText
        self.englishText = englishText
        self.romajiText = romajiText
        self.speakerLabel = speakerLabel
        self.confidence = confidence
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        index = try c.decodeIfPresent(Int.self, forKey: .index) ?? 1
        startMs = try c.decodeIfPresent(Int.self, forKey: .startMs) ?? 0
        endMs = try c.decodeIfPresent(Int.self, forKey: .endMs) ?? (startMs + 2000)
        sourceText = try c.decodeIfPresent(String.self, forKey: .sourceText) ?? ""
        englishText = try c.decodeIfPresent(String.self, forKey: .englishText) ?? ""
        romajiText = try c.decodeIfPresent(String.self, forKey: .romajiText) ?? ""
        speakerLabel = try c.decodeIfPresent(String.self, forKey: .speakerLabel) ?? ""
        let rawConf = try c.decodeIfPresent(String.self, forKey: .confidence) ?? "medium"
        confidence = Stage2ConfidenceTier(rawValue: rawConf.lowercased()) ?? .medium
    }
}

public struct WorkerGenerateAIDraftResult: Equatable, Codable, Sendable {
    public var cues: [WorkerAIDraftCueOutput]
    public var provider: String
    public var model: String
    public var batchesProcessed: Int
    public var retriedForScript: Bool
    public var memoryReleased: Bool
    public var usage: StageTokenUsage?

    public init(
        cues: [WorkerAIDraftCueOutput],
        provider: String,
        model: String,
        batchesProcessed: Int = 1,
        retriedForScript: Bool = false,
        memoryReleased: Bool = false,
        usage: StageTokenUsage? = nil
    ) {
        self.cues = cues
        self.provider = provider
        self.model = model
        self.batchesProcessed = batchesProcessed
        self.retriedForScript = retriedForScript
        self.memoryReleased = memoryReleased
        self.usage = usage
    }
}

// MARK: - S-051 Glossary Auto-Extractor Payloads

public struct WorkerGlossaryCueInput: Equatable, Codable, Sendable {
    public var id: String
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var sttOriginal: String

    public init(
        id: String,
        startMs: Int,
        endMs: Int,
        text: String,
        sttOriginal: String = ""
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.sttOriginal = sttOriginal
    }
}

public struct WorkerExtractGlossaryPayload: Equatable, Codable, Sendable {
    public var engine: String
    public var model: String
    public var baseURL: String?
    public var temperature: Double
    public var sourceLanguage: String
    public var honorificsPolicy: String
    public var existingGlossary: [WorkerGlossaryTerm]
    public var cues: [WorkerGlossaryCueInput]
    public var subCompareCandidates: [String]
    public var maxRateLimitWaitSeconds: Int?
    public var mockResponses: [String]?

    public init(
        engine: String,
        model: String,
        baseURL: String? = nil,
        temperature: Double = 0.15,
        sourceLanguage: String = "jpn",
        honorificsPolicy: String = "flag_mismatches",
        existingGlossary: [WorkerGlossaryTerm] = [],
        cues: [WorkerGlossaryCueInput] = [],
        subCompareCandidates: [String] = [],
        maxRateLimitWaitSeconds: Int? = 60,
        mockResponses: [String]? = nil
    ) {
        self.engine = engine
        self.model = model
        self.baseURL = baseURL
        self.temperature = temperature
        self.sourceLanguage = sourceLanguage
        self.honorificsPolicy = honorificsPolicy
        self.existingGlossary = existingGlossary
        self.cues = cues
        self.subCompareCandidates = subCompareCandidates
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.mockResponses = mockResponses
    }
}

public struct WorkerExtractedGlossaryCandidate: Equatable, Codable, Sendable {
    public var term: String
    public var reading: String
    public var category: String
    public var occurrenceCount: Int
    public var variants: [String]
    public var honorificUsage: String
    public var sampleTimestampsMs: [Int]
    public var note: String

    public init(
        term: String,
        reading: String = "",
        category: String = "Term",
        occurrenceCount: Int = 1,
        variants: [String] = [],
        honorificUsage: String = "",
        sampleTimestampsMs: [Int] = [],
        note: String = ""
    ) {
        self.term = term
        self.reading = reading
        self.category = category
        self.occurrenceCount = occurrenceCount
        self.variants = variants
        self.honorificUsage = honorificUsage
        self.sampleTimestampsMs = sampleTimestampsMs
        self.note = note
    }
}

public struct WorkerExtractGlossaryResult: Equatable, Codable, Sendable {
    public var candidates: [WorkerExtractedGlossaryCandidate]
    public var provider: String
    public var model: String
    public var memoryReleased: Bool
    public var usage: StageTokenUsage?

    public init(
        candidates: [WorkerExtractedGlossaryCandidate],
        provider: String,
        model: String,
        memoryReleased: Bool = false,
        usage: StageTokenUsage? = nil
    ) {
        self.candidates = candidates
        self.provider = provider
        self.model = model
        self.memoryReleased = memoryReleased
        self.usage = usage
    }
}

// MARK: - S-056 Hybrid Spoiler-Free MKV Chapters Payloads

public struct WorkerChapterInput: Equatable, Codable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var title: String
    public var kind: String

    public init(startMs: Int, endMs: Int, title: String = "", kind: String = "other") {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.title = title
        self.kind = kind
    }
}

public struct WorkerChapterCueInput: Equatable, Codable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var sttOriginal: String
    public var sttRomaji: String

    public init(
        startMs: Int,
        endMs: Int,
        text: String,
        sttOriginal: String = "",
        sttRomaji: String = ""
    ) {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.sttOriginal = sttOriginal
        self.sttRomaji = sttRomaji
    }
}

public struct WorkerGenerateChaptersPayload: Equatable, Codable, Sendable {
    public var engine: String
    public var model: String
    public var baseURL: String?
    public var temperature: Double
    public var mode: String
    public var sourceLanguage: String
    public var honorificsPolicy: String
    public var episodeTitle: String
    public var durationMs: Int
    public var existingChapters: [WorkerChapterInput]
    public var candidateChapters: [WorkerChapterInput]
    public var sceneCutMs: [Int]
    public var cues: [WorkerChapterCueInput]
    public var glossary: [WorkerGlossaryTerm]
    public var maxRateLimitWaitSeconds: Int?
    public var mockResponses: [String]?

    public init(
        engine: String,
        model: String,
        baseURL: String? = nil,
        temperature: Double = 0.25,
        mode: String = "rename",
        sourceLanguage: String = "jpn",
        honorificsPolicy: String = "flag_mismatches",
        episodeTitle: String = "",
        durationMs: Int = 0,
        existingChapters: [WorkerChapterInput] = [],
        candidateChapters: [WorkerChapterInput] = [],
        sceneCutMs: [Int] = [],
        cues: [WorkerChapterCueInput] = [],
        glossary: [WorkerGlossaryTerm] = [],
        maxRateLimitWaitSeconds: Int? = 60,
        mockResponses: [String]? = nil
    ) {
        self.engine = engine
        self.model = model
        self.baseURL = baseURL
        self.temperature = temperature
        self.mode = mode
        self.sourceLanguage = sourceLanguage
        self.honorificsPolicy = honorificsPolicy
        self.episodeTitle = episodeTitle
        self.durationMs = max(0, durationMs)
        self.existingChapters = existingChapters
        self.candidateChapters = candidateChapters
        self.sceneCutMs = sceneCutMs
        self.cues = cues
        self.glossary = glossary
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.mockResponses = mockResponses
    }
}

public struct WorkerGeneratedChapterOutput: Equatable, Codable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var title: String
    public var kind: String
    public var unsure: Bool
    public var unsureReason: String

    public init(
        startMs: Int,
        endMs: Int,
        title: String,
        kind: String = "other",
        unsure: Bool = false,
        unsureReason: String = ""
    ) {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.title = title
        self.kind = kind
        self.unsure = unsure
        self.unsureReason = unsureReason
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        startMs = max(0, try c.decodeIfPresent(Int.self, forKey: .startMs) ?? 0)
        endMs = max(startMs, try c.decodeIfPresent(Int.self, forKey: .endMs) ?? startMs)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        kind = try c.decodeIfPresent(String.self, forKey: .kind) ?? "other"
        unsure = try c.decodeIfPresent(Bool.self, forKey: .unsure) ?? false
        unsureReason = try c.decodeIfPresent(String.self, forKey: .unsureReason) ?? ""
    }
}

public struct WorkerGenerateChaptersResult: Equatable, Codable, Sendable {
    public var chapters: [WorkerGeneratedChapterOutput]
    public var mode: String
    public var provider: String
    public var model: String
    public var memoryReleased: Bool
    public var usage: StageTokenUsage?

    public init(
        chapters: [WorkerGeneratedChapterOutput],
        mode: String = "rename",
        provider: String,
        model: String,
        memoryReleased: Bool = false,
        usage: StageTokenUsage? = nil
    ) {
        self.chapters = chapters
        self.mode = mode
        self.provider = provider
        self.model = model
        self.memoryReleased = memoryReleased
        self.usage = usage
    }
}

// MARK: - S-057 Bilingual Karaoke Payloads (zero-AI)

/// One pasted lyric line. Ruby markup (`漢字(かな)`, `｜base《reading》`) stays in `text`.
/// Pre-timed lines (`startMs`/`endMs`) keep their timing instead of ASR anchors.
public struct WorkerKaraokeLyricInput: Equatable, Codable, Sendable {
    public var text: String
    public var translation: String
    public var stanza: Int?
    public var startMs: Int?
    public var endMs: Int?

    public init(text: String, translation: String = "", stanza: Int? = nil, startMs: Int? = nil, endMs: Int? = nil) {
        self.text = text
        self.translation = translation
        self.stanza = stanza
        self.startMs = startMs.map { max(0, $0) }
        self.endMs = endMs
    }
}

/// An existing Stage 1.5 STT segment reused as a timing anchor. Karaoke never runs transcription itself.
public struct WorkerKaraokeASRSegment: Equatable, Codable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var words: [STTWordTimestamp]?

    public init(startMs: Int, endMs: Int, text: String, words: [STTWordTimestamp]? = nil) {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.words = words
    }

    public init(_ segment: CachedSTTSegment) {
        self.init(startMs: segment.startMs, endMs: segment.endMs, text: segment.text, words: segment.words)
    }
}

public struct WorkerAlignKaraokePayload: Equatable, Codable, Sendable {
    public var lyrics: [WorkerKaraokeLyricInput]
    public var asrSegments: [WorkerKaraokeASRSegment]
    /// Song span inside the media (OP/ED range). Both nil means the ASR or lyric extent.
    public var songStartMs: Int?
    public var songEndMs: Int?
    public var cutMode: KaraokeCutMode

    public init(
        lyrics: [WorkerKaraokeLyricInput],
        asrSegments: [WorkerKaraokeASRSegment] = [],
        songStartMs: Int? = nil,
        songEndMs: Int? = nil,
        cutMode: KaraokeCutMode = .auto
    ) {
        self.lyrics = lyrics
        self.asrSegments = asrSegments
        self.songStartMs = songStartMs.map { max(0, $0) }
        self.songEndMs = songEndMs
        self.cutMode = cutMode
    }
}

public typealias WorkerAlignKaraokeResult = KaraokeDocument

// MARK: - S-045 Conflict Judge (track numbers on the wire are one-based)

public struct WorkerConflictCandidate: Equatable, Codable, Sendable {
    public let track: Int
    public let text: String

    public init(track: Int, text: String) {
        self.track = track
        self.text = text
    }
}

public struct WorkerConflictRow: Equatable, Codable, Sendable {
    public let rowID: UUID
    public let status: SubCompareRowStatus
    public let candidates: [WorkerConflictCandidate]
    public let originalCC: String
    public let romaji: String
    public let before: String
    public let after: String
    public let speakerLabel: String?

    public init(row: SubCompareRow, before: String, after: String) {
        rowID = row.id
        status = row.status
        candidates = (0..<4).compactMap { slot in
            guard let cell = row.cells[slot], !cell.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return WorkerConflictCandidate(track: slot + 1, text: cell.text)
        }
        originalCC = String(row.originalCC.prefix(2000))
        romaji = String(row.romaji.prefix(2000))
        self.before = String(before.prefix(512))
        self.after = String(after.prefix(512))
        let normalizedSpeaker = MOSSSpeakerTagFormatter.normalize(row.speakerLabel)
        speakerLabel = normalizedSpeaker.isEmpty ? nil : normalizedSpeaker
    }
}

public struct WorkerJudgeConflictsPayload: Equatable, Codable, Sendable {
    public let engine: String
    public let model: String
    public let baseURL: String?
    public let rows: [WorkerConflictRow]
    public let glossary: [WorkerGlossaryTerm]
    public let maxRateLimitWaitSeconds: Int

    public init(engine: String, model: String, baseURL: String?, rows: [WorkerConflictRow],
                glossary: [WorkerGlossaryTerm], maxRateLimitWaitSeconds: Int) {
        self.engine = engine
        self.model = model
        self.baseURL = baseURL
        self.rows = rows
        self.glossary = glossary
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
    }
}

public struct WorkerConflictVerdict: Equatable, Codable, Sendable {
    public let rowID: UUID
    public let recommendedTrack: Int
    public let confidence: Stage2ConfidenceTier
    public let mistranslationTracks: [Int]
    public let rationale: String

    enum CodingKeys: String, CodingKey {
        case rowID = "row_id"
        case recommendedTrack = "recommended_track"
        case confidence, rationale
        case mistranslationTracks = "mistranslation_tracks"
    }

    public init(rowID: UUID, recommendedTrack: Int, confidence: Stage2ConfidenceTier,
                mistranslationTracks: [Int], rationale: String) {
        self.rowID = rowID
        self.recommendedTrack = recommendedTrack
        self.confidence = confidence
        self.mistranslationTracks = mistranslationTracks
        self.rationale = rationale
    }
}

public struct WorkerJudgeConflictsResult: Equatable, Codable, Sendable {
    public let verdicts: [WorkerConflictVerdict]
    public let retriedForScript: Bool
    public let memoryReleased: Bool
}

// MARK: - Local mastering

public struct WorkerCollectFontsPayload: Equatable, Codable, Sendable {
    public var assPaths: [String]
    public var fontDirs: [String]?
    public var excludeSystemFonts: Bool?
    public var collectDrawFonts: Bool?
    public var convertVariableToCollection: Bool?
    public var outputDir: String?

    public init(
        assPaths: [String],
        fontDirs: [String]? = nil,
        excludeSystemFonts: Bool? = nil,
        collectDrawFonts: Bool? = nil,
        convertVariableToCollection: Bool? = nil,
        outputDir: String? = nil
    ) {
        self.assPaths = assPaths
        self.fontDirs = fontDirs
        self.excludeSystemFonts = excludeSystemFonts
        self.collectDrawFonts = collectDrawFonts
        self.convertVariableToCollection = convertVariableToCollection
        self.outputDir = outputDir
    }
}

public struct WorkerFontCollectionResult: Equatable, Codable, Sendable {
    public struct Font: Equatable, Codable, Sendable {
        public let fileName: String
        public let sourcePath: String
        public let sha256: String
        public let sizeBytes: Int
        public let kind: String
        public let mimeType: String
        public let mkvMimeType: String
        public let styles: [String]
        public let variableCollection: Bool
        public let duplicatePaths: [String]
        public let outputPath: String?
    }

    public struct Style: Equatable, Codable, Sendable {
        public let script: String
        public let fontName: String
        public let weight: Int
        public let italic: Bool
        public let lines: [Int]
        public let resolvedFamily: String
        public let fontPath: String
        public let fauxBold: Bool
        public let mismatchBold: Bool
        public let mismatchItalic: Bool
        public let missingGlyphs: [String]
    }

    public struct MissingFont: Equatable, Codable, Sendable {
        public let script: String
        public let fontName: String
        public let weight: Int
        public let italic: Bool
        public let lines: [Int]
    }

    public let fonts: [Font]
    public let styles: [Style]
    public let missingFonts: [MissingFont]
    public let missingGlyphCount: Int
    public let scriptCount: Int
    public let fontCollectorVersion: String
}

public enum WorkerOutOfBoundsMode: String, Codable, Sendable {
    case clamp, drop, error
}

/// Preserve exact NTSC ratios such as "24000/1001" and numeric rates on the wire.
public enum WorkerFrameRate: Equatable, Codable, Sendable {
    case ratio(String)
    case number(Double)

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let string = try? value.decode(String.self) {
            self = .ratio(string)
        } else {
            self = .number(try value.decode(Double.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        switch self {
        case .ratio(let ratio): try value.encode(ratio)
        case .number(let number): try value.encode(number)
        }
    }
}

public struct WorkerSnapFrameTimingPayload: Equatable, Codable, Sendable {
    public enum Mode: String, Codable, Sendable {
        case snap, shift
    }

    public struct Cue: Equatable, Codable, Sendable {
        public var id: String
        public var startMs: Int
        public var endMs: Int

        public init(id: String, startMs: Int, endMs: Int) {
            self.id = id
            self.startMs = startMs
            self.endMs = endMs
        }
    }

    public var timestampsMs: [Double]?
    public var timestampsPath: String?
    public var videoPath: String?
    public var videoStreamIndex: Int?
    public var fps: WorkerFrameRate?
    public var normalize: Bool?
    public var cues: [Cue]
    public var mode: Mode
    public var frameOffset: Int?
    public var outOfBoundsMode: WorkerOutOfBoundsMode?

    public init(
        timestampsMs: [Double]? = nil,
        timestampsPath: String? = nil,
        videoPath: String? = nil,
        videoStreamIndex: Int? = nil,
        fps: WorkerFrameRate? = nil,
        normalize: Bool? = nil,
        cues: [Cue],
        mode: Mode = .snap,
        frameOffset: Int? = nil,
        outOfBoundsMode: WorkerOutOfBoundsMode? = nil
    ) {
        self.timestampsMs = timestampsMs
        self.timestampsPath = timestampsPath
        self.videoPath = videoPath
        self.videoStreamIndex = videoStreamIndex
        self.fps = fps
        self.normalize = normalize
        self.cues = cues
        self.mode = mode
        self.frameOffset = frameOffset
        self.outOfBoundsMode = outOfBoundsMode
    }
}

public struct WorkerFrameTimingResult: Equatable, Codable, Sendable {
    public struct Cue: Equatable, Codable, Sendable {
        public let id: String
        public let startFrame: Int
        public let endFrame: Int
        public let startMs: Int
        public let endMs: Int
        public let changed: Bool
    }

    public let cues: [Cue]
    public let droppedCueIDs: [String]
    public let clampedCount: Int
    public let source: String
    public let isVFR: Bool
    public let fps: String?
    public let frameCount: Int?

    // The worker emits explicit nulls for unavailable clock properties (e.g. CFR frameCount).
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(cues, forKey: .cues)
        try values.encode(droppedCueIDs, forKey: .droppedCueIDs)
        try values.encode(clampedCount, forKey: .clampedCount)
        try values.encode(source, forKey: .source)
        try values.encode(isVFR, forKey: .isVFR)
        try values.encode(fps, forKey: .fps)
        try values.encode(frameCount, forKey: .frameCount)
    }
}

public struct WorkerHygieneASSPayload: Equatable, Codable, Sendable {
    public struct MergeScript: Equatable, Codable, Sendable {
        public var path: String?
        public var text: String?
        public var prefix: String?

        public init(path: String? = nil, text: String? = nil, prefix: String? = nil) {
            self.path = path
            self.text = text
            self.prefix = prefix
        }
    }

    public var scriptPath: String?
    public var scriptText: String?
    public var mergeScripts: [MergeScript]?
    public var normalizeStreamingStyles: Bool?
    public var stripRedundantLineBreaks: Bool?
    public var detectAllCapsSigns: Bool?
    public var shiftMs: Int?
    public var durationMs: Int?
    public var outOfBoundsMode: WorkerOutOfBoundsMode?
    public var allowBlockingMerge: Bool?
    public var outputDir: String?
    public var outputFileName: String?

    public init(
        scriptPath: String? = nil,
        scriptText: String? = nil,
        mergeScripts: [MergeScript]? = nil,
        normalizeStreamingStyles: Bool? = nil,
        stripRedundantLineBreaks: Bool? = nil,
        detectAllCapsSigns: Bool? = nil,
        shiftMs: Int? = nil,
        durationMs: Int? = nil,
        outOfBoundsMode: WorkerOutOfBoundsMode? = nil,
        allowBlockingMerge: Bool? = nil,
        outputDir: String? = nil,
        outputFileName: String? = nil
    ) {
        self.scriptPath = scriptPath
        self.scriptText = scriptText
        self.mergeScripts = mergeScripts
        self.normalizeStreamingStyles = normalizeStreamingStyles
        self.stripRedundantLineBreaks = stripRedundantLineBreaks
        self.detectAllCapsSigns = detectAllCapsSigns
        self.shiftMs = shiftMs
        self.durationMs = durationMs
        self.outOfBoundsMode = outOfBoundsMode
        self.allowBlockingMerge = allowBlockingMerge
        self.outputDir = outputDir
        self.outputFileName = outputFileName
    }
}

public struct WorkerASSHygieneResult: Equatable, Codable, Sendable {
    public struct Warning: Equatable, Codable, Sendable {
        public let code: String
        public let key: String
        public let values: [String: String]
        public let severity: String
        public let message: String
    }

    public let warnings: [Warning]
    public let renamedStyles: [String: [String: String]]
    public let normalizedStyles: [String: String]
    public let dropped: Int
    public let clamped: Int
    public let strippedLineBreaks: Int
    public let signCandidates: [Int]
    public let eventCount: Int
    public let styleCount: Int
    public let outputPath: String?
    public let assText: String?
}

// MARK: - 12-20b-2 Opt-In Raw Japanese Sign OCR & Translation

/// Semantic sign classification returned by the opt-in `raw_sign_ocr` worker handler.
public enum RawSignKind: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case titleCard = "title_card"
    case sign = "sign"
    case caption = "caption"
    case label = "label"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .titleCard: "Title Card"
        case .sign: "Sign"
        case .caption: "Caption"
        case .label: "Label"
        }
    }

    public var typesetCategory: String { rawValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = (try? container.decode(String.self))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch raw.lowercased().replacingOccurrences(of: "-", with: "_").replacingOccurrences(of: " ", with: "_") {
        case "title_card", "titlecard", "title":
            self = .titleCard
        case "caption", "note":
            self = .caption
        case "label", "badge":
            self = .label
        default:
            self = .sign
        }
    }
}

/// One confined sign crop input sent to `raw_sign_ocr`.
public struct WorkerRawSignCropInput: Equatable, Codable, Sendable {
    public var signId: String
    public var cropPath: String
    public var bboxNormalized: NormalizedRect
    public var startMs: Int
    public var endMs: Int
    public var hintText: String?

    public init(
        signId: String,
        cropPath: String,
        bboxNormalized: NormalizedRect,
        startMs: Int,
        endMs: Int,
        hintText: String? = nil
    ) {
        self.signId = signId
        self.cropPath = cropPath
        self.bboxNormalized = bboxNormalized.clamped()
        self.startMs = max(0, startMs)
        self.endMs = max(max(0, startMs), endMs)
        self.hintText = hintText
    }
}

/// Request payload for the strictly opt-in `raw_sign_ocr` command.
public struct WorkerRawSignOCRPayload: Equatable, Codable, Sendable {
    public var jobID: String
    public var engine: String
    public var model: String
    public var targetLanguage: String
    public var sourceLanguage: String
    public var mediaResolution: String
    public var thinkingLevel: String
    public var temperature: Double
    public var baseURL: String?
    public var frameWidth: Int
    public var frameHeight: Int
    public var outputDir: String
    public var glossary: [WorkerGlossaryTerm]
    public var characterSheetContext: String?
    public var batchSize: Int
    public var crops: [WorkerRawSignCropInput]
    /// Optional local mock JSON responses used strictly in offline automated tests.
    public var mockResponses: [String]?

    public init(
        jobID: String,
        engine: String,
        model: String,
        targetLanguage: String = "English",
        sourceLanguage: String = "jpn",
        mediaResolution: String = "HIGH",
        thinkingLevel: String = "low",
        temperature: Double = 0.0,
        baseURL: String? = nil,
        frameWidth: Int = 1920,
        frameHeight: Int = 1080,
        outputDir: String,
        glossary: [WorkerGlossaryTerm] = [],
        characterSheetContext: String? = nil,
        batchSize: Int = 8,
        crops: [WorkerRawSignCropInput],
        mockResponses: [String]? = nil
    ) {
        self.jobID = jobID
        self.engine = engine
        self.model = model
        self.targetLanguage = targetLanguage
        self.sourceLanguage = sourceLanguage
        self.mediaResolution = mediaResolution
        self.thinkingLevel = thinkingLevel
        self.temperature = temperature
        self.baseURL = baseURL
        self.frameWidth = max(2, frameWidth)
        self.frameHeight = max(2, frameHeight)
        self.outputDir = outputDir
        self.glossary = glossary
        self.characterSheetContext = characterSheetContext
        self.batchSize = max(1, min(16, batchSize))
        self.crops = crops
        self.mockResponses = mockResponses
    }
}

/// One structured per-sign OCR & translation record returned by `raw_sign_ocr`.
public struct WorkerRawSignRecord: Identifiable, Equatable, Codable, Sendable {
    public var id: String { signId }
    public var signId: String
    public var sourceJapanese: String
    public var translatedText: String
    public var confidence: Double
    public var bboxNormalized: NormalizedRect
    public var startMs: Int
    public var endMs: Int
    public var suggestedKind: RawSignKind
    public var skippedReason: String?

    private enum CodingKeys: String, CodingKey {
        case signId = "sign_id"
        case sourceJapanese = "source_japanese"
        case translatedText = "translated_text"
        case confidence
        case bboxNormalized = "bbox_normalized"
        case startMs = "start_ms"
        case endMs = "end_ms"
        case suggestedKind = "suggested_kind"
        case skippedReason = "skipped_reason"
    }

    public init(
        signId: String,
        sourceJapanese: String,
        translatedText: String,
        confidence: Double,
        bboxNormalized: NormalizedRect,
        startMs: Int,
        endMs: Int,
        suggestedKind: RawSignKind = .sign,
        skippedReason: String? = nil
    ) {
        self.signId = signId
        self.sourceJapanese = sourceJapanese
        self.translatedText = translatedText
        self.confidence = min(1.0, max(0.0, confidence))
        self.bboxNormalized = bboxNormalized.clamped()
        self.startMs = max(0, startMs)
        self.endMs = max(max(0, startMs), endMs)
        self.suggestedKind = suggestedKind
        self.skippedReason = skippedReason
    }
}

/// Terminal result payload for the opt-in `raw_sign_ocr` worker command.
public struct WorkerRawSignOCRResult: Equatable, Codable, Sendable {
    public var signs: [WorkerRawSignRecord]
    public var provider: String
    public var model: String
    public var targetLanguage: String
    public var frameWidth: Int
    public var frameHeight: Int
    public var memoryReleased: Bool
    public var usage: StageTokenUsage?

    public init(
        signs: [WorkerRawSignRecord],
        provider: String,
        model: String,
        targetLanguage: String = "English",
        frameWidth: Int = 1920,
        frameHeight: Int = 1080,
        memoryReleased: Bool = false,
        usage: StageTokenUsage? = nil
    ) {
        self.signs = signs
        self.provider = provider
        self.model = model
        self.targetLanguage = targetLanguage
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.memoryReleased = memoryReleased
        self.usage = usage
    }
}

// MARK: - 12-20c Video-Optional Subtitle & Relay Translation Payloads

public struct WorkerTranslateSubtitleCueInput: Equatable, Codable, Sendable {
    public var id: String
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var speakerLabel: String?
    public var overlappingTranscriptLines: [String]
    public var referenceForeignLines: [String]
    public var memoryHints: [String]

    public init(
        id: String,
        index: Int,
        startMs: Int,
        endMs: Int,
        text: String,
        speakerLabel: String? = nil,
        overlappingTranscriptLines: [String] = [],
        referenceForeignLines: [String] = [],
        memoryHints: [String] = []
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.speakerLabel = speakerLabel
        self.overlappingTranscriptLines = overlappingTranscriptLines
        self.referenceForeignLines = referenceForeignLines
        self.memoryHints = memoryHints
    }
}

public struct WorkerTranslateSubtitlesPayload: Equatable, Codable, Sendable {
    public var engine: String
    public var model: String
    public var baseURL: String?
    public var temperature: Double
    public var mode: String
    public var timingAnchor: String
    public var sourceLanguage: String
    public var targetLanguageCode: String
    public var targetLanguageName: String
    public var dualHonorifics: Bool
    public var honorificsPolicy: String
    public var glossary: [WorkerGlossaryTerm]
    public var characterSheetContext: String?
    public var cues: [WorkerTranslateSubtitleCueInput]
    /// Longest batch inside this request. `nil` leaves it to the worker.
    public var batchLines: Int?
    public var maxRateLimitWaitSeconds: Int?
    public var mockResponses: [String]?

    public init(
        engine: String,
        model: String,
        baseURL: String? = nil,
        temperature: Double = 0.25,
        mode: String = SubtitleRelayMode.originalCC.rawValue,
        timingAnchor: String = RelayTimingAnchorMode.keepForeignSubTiming.rawValue,
        sourceLanguage: String = "jpn",
        targetLanguageCode: String = "eng",
        targetLanguageName: String = "English",
        dualHonorifics: Bool = false,
        honorificsPolicy: String = "flag_mismatches",
        glossary: [WorkerGlossaryTerm] = [],
        characterSheetContext: String? = nil,
        cues: [WorkerTranslateSubtitleCueInput],
        batchLines: Int? = nil,
        maxRateLimitWaitSeconds: Int? = 60,
        mockResponses: [String]? = nil
    ) {
        self.engine = engine
        self.model = model
        self.baseURL = baseURL
        self.temperature = temperature
        self.mode = mode
        self.timingAnchor = timingAnchor
        self.sourceLanguage = sourceLanguage
        self.targetLanguageCode = targetLanguageCode
        self.targetLanguageName = targetLanguageName
        self.dualHonorifics = dualHonorifics
        self.honorificsPolicy = honorificsPolicy
        self.glossary = glossary
        self.characterSheetContext = characterSheetContext
        self.cues = cues
        self.batchLines = batchLines
        self.maxRateLimitWaitSeconds = maxRateLimitWaitSeconds
        self.mockResponses = mockResponses
    }
}

public struct WorkerTranslateDivergenceFlag: Equatable, Codable, Sendable {
    public var kind: String
    public var explanation: String

    public init(kind: String, explanation: String) {
        self.kind = kind
        self.explanation = explanation
    }
}

public struct WorkerTranslateSubtitleCueOutput: Equatable, Codable, Sendable {
    public var id: String
    public var translatedText: String
    public var honorificsTranslatedText: String?
    public var divergenceFlags: [WorkerTranslateDivergenceFlag]
    public var speakerLabel: String?

    public init(
        id: String,
        translatedText: String,
        honorificsTranslatedText: String? = nil,
        divergenceFlags: [WorkerTranslateDivergenceFlag] = [],
        speakerLabel: String? = nil
    ) {
        self.id = id
        self.translatedText = translatedText
        self.honorificsTranslatedText = honorificsTranslatedText
        self.divergenceFlags = divergenceFlags
        self.speakerLabel = speakerLabel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        translatedText = try c.decodeIfPresent(String.self, forKey: .translatedText) ?? ""
        honorificsTranslatedText = try c.decodeIfPresent(String.self, forKey: .honorificsTranslatedText)
        divergenceFlags = try c.decodeIfPresent([WorkerTranslateDivergenceFlag].self, forKey: .divergenceFlags) ?? []
        speakerLabel = try c.decodeIfPresent(String.self, forKey: .speakerLabel)
    }
}

public struct WorkerTranslateSubtitlesResult: Equatable, Codable, Sendable {
    public var cues: [WorkerTranslateSubtitleCueOutput]
    public var provider: String
    public var model: String
    public var batchesProcessed: Int
    public var memoryReleased: Bool
    public var usage: StageTokenUsage?

    public init(
        cues: [WorkerTranslateSubtitleCueOutput],
        provider: String,
        model: String,
        batchesProcessed: Int = 1,
        memoryReleased: Bool = false,
        usage: StageTokenUsage? = nil
    ) {
        self.cues = cues
        self.provider = provider
        self.model = model
        self.batchesProcessed = batchesProcessed
        self.memoryReleased = memoryReleased
        self.usage = usage
    }
}

// MARK: - 12-22 Selective Re-Extraction Payloads

public struct WorkerSelectiveReextractMedianTarget: Equatable, Codable, Sendable {
    public var cueID: String
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zone: String
    public var framePaths: [String]
    public var stage1Text: String

    public init(
        cueID: String,
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: String = "bottom",
        framePaths: [String],
        stage1Text: String = ""
    ) {
        self.cueID = cueID
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.zone = zone
        self.framePaths = framePaths
        self.stage1Text = stage1Text
    }
}

public struct WorkerSelectiveReextractPayload: Equatable, Codable, Sendable {
    public var jobID: String
    /// `re_ocr` | `rebuild_temporal_median` | `re_transcribe_slice` | `re_run_qa_slice`
    public var operation: String
    public var engine: String
    public var model: String
    public var asrFamily: String?
    public var mediaResolution: String
    public var thinkingLevel: String
    public var temperature: Double
    public var baseURL: String?
    public var sourceLanguage: String
    public var batchSize: Int
    public var outputDir: String
    public var cues: [WorkerCueInput]
    public var medianTargets: [WorkerSelectiveReextractMedianTarget]
    public var runOCR: Bool
    public var qaCues: [WorkerQACueInput]
    public var glossary: [WorkerGlossaryTerm]
    public var sttSegments: [WorkerSTTSegmentInput]
    public var characterSheetContext: String?
    public var audioWavPath: String?
    public var startMs: Int?
    public var endMs: Int?
    public var vocalIsolationMode: String?
    public var mockBatchResponses: [String]?
    public var mockChunkResponses: [String]?

    public init(
        jobID: String,
        operation: String,
        engine: String = "geminiAPI",
        model: String = GeminiModelCatalog.defaultVisionModelID,
        asrFamily: String? = nil,
        mediaResolution: String = "HIGH",
        thinkingLevel: String = "low",
        temperature: Double = 0.0,
        baseURL: String? = nil,
        sourceLanguage: String = "jpn",
        batchSize: Int = 12,
        outputDir: String,
        cues: [WorkerCueInput] = [],
        medianTargets: [WorkerSelectiveReextractMedianTarget] = [],
        runOCR: Bool = true,
        qaCues: [WorkerQACueInput] = [],
        glossary: [WorkerGlossaryTerm] = [],
        sttSegments: [WorkerSTTSegmentInput] = [],
        characterSheetContext: String? = nil,
        audioWavPath: String? = nil,
        startMs: Int? = nil,
        endMs: Int? = nil,
        vocalIsolationMode: String? = nil,
        mockBatchResponses: [String]? = nil,
        mockChunkResponses: [String]? = nil
    ) {
        self.jobID = jobID
        self.operation = operation
        self.engine = engine
        self.model = model
        self.asrFamily = asrFamily
        self.mediaResolution = mediaResolution
        self.thinkingLevel = thinkingLevel
        self.temperature = temperature
        self.baseURL = baseURL
        self.sourceLanguage = sourceLanguage
        self.batchSize = max(1, min(40, batchSize))
        self.outputDir = outputDir
        self.cues = cues
        self.medianTargets = medianTargets
        self.runOCR = runOCR
        self.qaCues = qaCues
        self.glossary = glossary
        self.sttSegments = sttSegments
        self.characterSheetContext = characterSheetContext
        self.audioWavPath = audioWavPath
        self.startMs = startMs
        self.endMs = endMs
        self.vocalIsolationMode = vocalIsolationMode
        self.mockBatchResponses = mockBatchResponses
        self.mockChunkResponses = mockChunkResponses
    }
}

public struct WorkerSelectiveReextractRebuiltCrop: Equatable, Codable, Sendable {
    public var cueID: String
    public var medianCropPath: String
    public var frameCount: Int

    public init(cueID: String, medianCropPath: String, frameCount: Int) {
        self.cueID = cueID
        self.medianCropPath = medianCropPath
        self.frameCount = frameCount
    }
}

public struct WorkerSelectiveReextractResult: Equatable, Codable, Sendable {
    public var operation: String
    public var ocrCues: [WorkerStage2CueOutput]
    public var rebuiltCrops: [WorkerSelectiveReextractRebuiltCrop]
    public var sttSegments: [WorkerStage15STTSegmentOutput]
    public var qaSuggestions: [WorkerStage35QASuggestionOutput]
    public var sliceStartMs: Int?
    public var sliceEndMs: Int?
    public var provider: String
    public var model: String
    public var vocalIsolationApplied: Bool?
    public var vocalIsolationBackend: String?
    public var vocalIsolationWarning: String?
    public var elapsedMs: Int
    public var memoryReleased: Bool
    public var usage: StageTokenUsage?

    public init(
        operation: String,
        ocrCues: [WorkerStage2CueOutput] = [],
        rebuiltCrops: [WorkerSelectiveReextractRebuiltCrop] = [],
        sttSegments: [WorkerStage15STTSegmentOutput] = [],
        qaSuggestions: [WorkerStage35QASuggestionOutput] = [],
        sliceStartMs: Int? = nil,
        sliceEndMs: Int? = nil,
        provider: String = "",
        model: String = "",
        vocalIsolationApplied: Bool? = nil,
        vocalIsolationBackend: String? = nil,
        vocalIsolationWarning: String? = nil,
        elapsedMs: Int = 0,
        memoryReleased: Bool = false,
        usage: StageTokenUsage? = nil
    ) {
        self.operation = operation
        self.ocrCues = ocrCues
        self.rebuiltCrops = rebuiltCrops
        self.sttSegments = sttSegments
        self.qaSuggestions = qaSuggestions
        self.sliceStartMs = sliceStartMs
        self.sliceEndMs = sliceEndMs
        self.provider = provider
        self.model = model
        self.vocalIsolationApplied = vocalIsolationApplied
        self.vocalIsolationBackend = vocalIsolationBackend
        self.vocalIsolationWarning = vocalIsolationWarning
        self.elapsedMs = elapsedMs
        self.memoryReleased = memoryReleased
        self.usage = usage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        operation = try c.decode(String.self, forKey: .operation)
        ocrCues = try c.decodeIfPresent([WorkerStage2CueOutput].self, forKey: .ocrCues) ?? []
        rebuiltCrops = try c.decodeIfPresent([WorkerSelectiveReextractRebuiltCrop].self, forKey: .rebuiltCrops) ?? []
        sttSegments = try c.decodeIfPresent([WorkerStage15STTSegmentOutput].self, forKey: .sttSegments) ?? []
        qaSuggestions = try c.decodeIfPresent([WorkerStage35QASuggestionOutput].self, forKey: .qaSuggestions) ?? []
        sliceStartMs = try c.decodeIfPresent(Int.self, forKey: .sliceStartMs)
        sliceEndMs = try c.decodeIfPresent(Int.self, forKey: .sliceEndMs)
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        vocalIsolationApplied = try c.decodeIfPresent(Bool.self, forKey: .vocalIsolationApplied)
        vocalIsolationBackend = try c.decodeIfPresent(String.self, forKey: .vocalIsolationBackend)
        vocalIsolationWarning = try c.decodeIfPresent(String.self, forKey: .vocalIsolationWarning)
        elapsedMs = try c.decodeIfPresent(Int.self, forKey: .elapsedMs) ?? 0
        memoryReleased = try c.decodeIfPresent(Bool.self, forKey: .memoryReleased) ?? false
        usage = try c.decodeIfPresent(StageTokenUsage.self, forKey: .usage)
    }
}

// MARK: - Request Envelope

/// 18j: how carefully the worker uses memory for this request. It changes the size of the batches and of the steps, never
/// the KV cache, the weights or the sampling.
public struct WorkerMemoryPolicy: Equatable, Codable, Sendable {
    public var experimentalRAM: Bool
    public var tightBudget: Bool

    public init(experimentalRAM: Bool = false, tightBudget: Bool = false) {
        self.experimentalRAM = experimentalRAM
        self.tightBudget = tightBudget
    }
}

public struct WorkerRequest: Equatable, Codable, Sendable {
    public static let currentProtocolVersion = 1

    public var protocolVersion: Int
    public var requestID: String
    public var command: WorkerCommand
    public var testEngine: WorkerTestEnginePayload?
    public var stage1: WorkerStage1Payload?
    public var stage15STT: WorkerStage15STTPayload?
    public var stage2OCR: WorkerStage2OCRPayload?
    public var stage25Enrich: WorkerStage25EnrichPayload?
    public var stage35QA: WorkerStage35QAPayload?
    public var inspectDVD: WorkerInspectDVDPayload?
    public var decodeBitmapSubtitles: WorkerDecodeBitmapPayload?
    public var polishLine: WorkerPolishLinePayload?
    public var judgeConflicts: WorkerJudgeConflictsPayload?
    public var generateAIDraft: WorkerGenerateAIDraftPayload?
    public var extractGlossary: WorkerExtractGlossaryPayload?
    public var generateChapters: WorkerGenerateChaptersPayload?
    public var alignKaraoke: WorkerAlignKaraokePayload?
    public var collectFonts: WorkerCollectFontsPayload?
    public var snapFrameTiming: WorkerSnapFrameTimingPayload?
    public var hygieneASS: WorkerHygieneASSPayload?
    public var rawSignOCR: WorkerRawSignOCRPayload?
    public var translateSubtitles: WorkerTranslateSubtitlesPayload?
    public var selectiveReextract: WorkerSelectiveReextractPayload?
    public var alignKaraokeSyllables: WorkerAlignKaraokeSyllablesPayload?
    public var vocalIsolationShootout: WorkerVocalIsolationShootoutPayload?
    /// `WorkerProcessClient.execute` sets it for local models.
    public var memoryPolicy: WorkerMemoryPolicy?

    /// The wire format is a tagged union. Never infer a command from a second, unrelated payload.
    var hasSinglePayload: Bool {
        [
            testEngine != nil, stage1 != nil, stage15STT != nil, stage2OCR != nil,
            stage25Enrich != nil, stage35QA != nil, inspectDVD != nil, decodeBitmapSubtitles != nil,
            polishLine != nil, judgeConflicts != nil, generateAIDraft != nil, extractGlossary != nil,
            generateChapters != nil, alignKaraoke != nil, collectFonts != nil, snapFrameTiming != nil,
            hygieneASS != nil, rawSignOCR != nil, translateSubtitles != nil, selectiveReextract != nil,
            alignKaraokeSyllables != nil, vocalIsolationShootout != nil
        ].count(where: { $0 }) == 1
    }

    public init(
        protocolVersion: Int = WorkerRequest.currentProtocolVersion,
        requestID: String = UUID().uuidString,
        command: WorkerCommand,
        testEngine: WorkerTestEnginePayload? = nil,
        stage1: WorkerStage1Payload? = nil,
        stage15STT: WorkerStage15STTPayload? = nil,
        stage2OCR: WorkerStage2OCRPayload? = nil,
        stage25Enrich: WorkerStage25EnrichPayload? = nil,
        stage35QA: WorkerStage35QAPayload? = nil,
        inspectDVD: WorkerInspectDVDPayload? = nil,
        decodeBitmapSubtitles: WorkerDecodeBitmapPayload? = nil,
        polishLine: WorkerPolishLinePayload? = nil,
        judgeConflicts: WorkerJudgeConflictsPayload? = nil,
        generateAIDraft: WorkerGenerateAIDraftPayload? = nil,
        extractGlossary: WorkerExtractGlossaryPayload? = nil,
        generateChapters: WorkerGenerateChaptersPayload? = nil,
        alignKaraoke: WorkerAlignKaraokePayload? = nil,
        collectFonts: WorkerCollectFontsPayload? = nil,
        snapFrameTiming: WorkerSnapFrameTimingPayload? = nil,
        hygieneASS: WorkerHygieneASSPayload? = nil,
        rawSignOCR: WorkerRawSignOCRPayload? = nil,
        translateSubtitles: WorkerTranslateSubtitlesPayload? = nil,
        selectiveReextract: WorkerSelectiveReextractPayload? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.requestID = requestID
        self.command = command
        self.testEngine = testEngine
        self.stage1 = stage1
        self.stage15STT = stage15STT
        self.stage2OCR = stage2OCR
        self.stage25Enrich = stage25Enrich
        self.stage35QA = stage35QA
        self.inspectDVD = inspectDVD
        self.decodeBitmapSubtitles = decodeBitmapSubtitles
        self.polishLine = polishLine
        self.judgeConflicts = judgeConflicts
        self.generateAIDraft = generateAIDraft
        self.extractGlossary = extractGlossary
        self.generateChapters = generateChapters
        self.alignKaraoke = alignKaraoke
        self.collectFonts = collectFonts
        self.snapFrameTiming = snapFrameTiming
        self.hygieneASS = hygieneASS
        self.rawSignOCR = rawSignOCR
        self.translateSubtitles = translateSubtitles
        self.selectiveReextract = selectiveReextract
    }

    public static func testEngine(_ payload: WorkerTestEnginePayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .testEngine, testEngine: payload)
    }

    public static func stage1(_ payload: WorkerStage1Payload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .stage1, stage1: payload)
    }

    public static func stage15STT(_ payload: WorkerStage15STTPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .stage15STT, stage15STT: payload)
    }

    public static func stage2OCR(_ payload: WorkerStage2OCRPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .stage2OCR, stage2OCR: payload)
    }

    public static func stage25Enrich(_ payload: WorkerStage25EnrichPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .stage25Enrich, stage25Enrich: payload)
    }

    public static func stage35QA(_ payload: WorkerStage35QAPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .stage35QA, stage35QA: payload)
    }

    public static func inspectDVD(_ payload: WorkerInspectDVDPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .inspectDVD, inspectDVD: payload)
    }

    public static func decodeBitmapSubtitles(_ payload: WorkerDecodeBitmapPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .decodeBitmapSubtitles, decodeBitmapSubtitles: payload)
    }

    public static func judgeConflicts(_ payload: WorkerJudgeConflictsPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .judgeConflicts, judgeConflicts: payload)
    }

    public static func polishLine(_ payload: WorkerPolishLinePayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .polishLine, polishLine: payload)
    }

    public static func generateAIDraft(_ payload: WorkerGenerateAIDraftPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .generateAIDraft, generateAIDraft: payload)
    }

    public static func extractGlossary(_ payload: WorkerExtractGlossaryPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .extractGlossary, extractGlossary: payload)
    }

    public static func generateChapters(_ payload: WorkerGenerateChaptersPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .generateChapters, generateChapters: payload)
    }

    public static func alignKaraoke(_ payload: WorkerAlignKaraokePayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .alignKaraoke, alignKaraoke: payload)
    }

    public static func collectFonts(_ payload: WorkerCollectFontsPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .collectFonts, collectFonts: payload)
    }

    public static func snapFrameTiming(_ payload: WorkerSnapFrameTimingPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .snapFrameTiming, snapFrameTiming: payload)
    }

    public static func hygieneASS(_ payload: WorkerHygieneASSPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .hygieneASS, hygieneASS: payload)
    }

    public static func rawSignOCR(_ payload: WorkerRawSignOCRPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .rawSignOCR, rawSignOCR: payload)
    }

    public static func translateSubtitles(_ payload: WorkerTranslateSubtitlesPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .translateSubtitles, translateSubtitles: payload)
    }

    public static func selectiveReextract(_ payload: WorkerSelectiveReextractPayload, requestID: String = UUID().uuidString) -> WorkerRequest {
        WorkerRequest(requestID: requestID, command: .selectiveReextract, selectiveReextract: payload)
    }
}

// MARK: - Output Payloads & NDJSON Event Envelope

public struct WorkerTestEngineResult: Equatable, Codable, Sendable {
    public var ok: Bool
    public var stage: String
    public var engine: String
    public var model: String
    public var ready: Bool
    public var latencyMs: Int
    public var detail: String
    public var workerVersion: String
    public var availableExtras: [String]

    public init(
        ok: Bool,
        stage: String,
        engine: String,
        model: String,
        ready: Bool,
        latencyMs: Int,
        detail: String,
        workerVersion: String,
        availableExtras: [String]
    ) {
        self.ok = ok
        self.stage = stage
        self.engine = engine
        self.model = model
        self.ready = ready
        self.latencyMs = latencyMs
        self.detail = detail
        self.workerVersion = workerVersion
        self.availableExtras = availableExtras
    }
}

/// Canonical Stage 1.5 STT segment output returned by every Stage 1.5 provider.
public struct WorkerStage15STTSegmentOutput: Equatable, Codable, Sendable {
    public var romanized: String?
    public var id: String
    public var startMs: Int
    public var endMs: Int
    public var language: String
    public var text: String
    public var words: [STTWordTimestamp]?
    public var speakerLabel: String?
    public var primaryDialogueText: String?
    public var mossDialogueText: String?
    public var reconciliationSource: String?
    public var reconciliationNote: String?
    /// 20n-QA3: Subtitle window index when produced by subtitle-windowed Stage 1.5 STT.
    public var windowIndex: Int?
    /// 20n-QA4: Strict 1:1 cue identifier when produced by per-cue sliced Stage 1.5 STT (e.g. Qwen3-ASR MLX).
    public var cueID: String?

    public init(
        id: String = UUID().uuidString,
        startMs: Int,
        endMs: Int,
        language: String,
        text: String,
        words: [STTWordTimestamp]? = nil,
        speakerLabel: String? = nil,
        primaryDialogueText: String? = nil,
        mossDialogueText: String? = nil,
        reconciliationSource: String? = nil,
        reconciliationNote: String? = nil,
        windowIndex: Int? = nil,
        cueID: String? = nil
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.language = language
        self.text = text
        self.words = words
        self.speakerLabel = speakerLabel
        self.primaryDialogueText = primaryDialogueText
        self.mossDialogueText = mossDialogueText
        self.reconciliationSource = reconciliationSource
        self.reconciliationNote = reconciliationNote
        self.windowIndex = windowIndex
        self.cueID = cueID
    }
}

/// One chunk-local diarization speaker mapped to its episode-wide label by Level 3 stitching (11C-3b).
public struct WorkerSpeakerStitchMapping: Equatable, Codable, Sendable {
    public var chunkIndex: Int
    public var localLabel: String
    public var globalLabel: String
    /// `embedding`, `embedding_anchor`, `overlap_anchor`, `new_speaker`, `insufficient_audio`, `overlap`, `passthrough` or `unchanged`.
    public var method: String
    /// Cosine similarity against the matched global centroid, when both sides had voice embeddings.
    public var similarity: Double?
    public var voicedMs: Int

    public init(
        chunkIndex: Int,
        localLabel: String,
        globalLabel: String,
        method: String,
        similarity: Double? = nil,
        voicedMs: Int = 0
    ) {
        self.chunkIndex = chunkIndex
        self.localLabel = localLabel
        self.globalLabel = globalLabel
        self.method = method
        self.similarity = similarity
        self.voicedMs = voicedMs
    }
}

/// Structured, non-fatal speaker stitching warning (for example a missing WavLM backend).
public struct WorkerSpeakerStitchingWarning: Equatable, Codable, Sendable {
    public var code: String
    public var message: String

    public init(code: String, message: String) {
        self.code = code
        self.message = message
    }
}

/// Level 3 cross-chunk speaker stitching metadata returned with multi-chunk diarized Stage 1.5 runs (11C-3b).
public struct WorkerSpeakerStitchingReport: Equatable, Codable, Sendable {
    /// `wavlm`, `spectral`, `overlap`, `passthrough` or `none`.
    public var backend: String
    public var model: String?
    /// `primary` or `mossSecondPass`.
    public var source: String?
    public var chunkCount: Int
    public var localSpeakerCount: Int
    public var globalSpeakerCount: Int
    public var mapping: [WorkerSpeakerStitchMapping]
    public var warnings: [WorkerSpeakerStitchingWarning]
    /// Optional per-episode speaker centroids & representative audition clips (12-14b).
    public var speakerCentroids: [EpisodeSpeakerCentroid]?

    public init(
        backend: String,
        model: String? = nil,
        source: String? = nil,
        chunkCount: Int,
        localSpeakerCount: Int = 0,
        globalSpeakerCount: Int,
        mapping: [WorkerSpeakerStitchMapping] = [],
        warnings: [WorkerSpeakerStitchingWarning] = [],
        speakerCentroids: [EpisodeSpeakerCentroid]? = nil
    ) {
        self.backend = backend
        self.model = model
        self.source = source
        self.chunkCount = chunkCount
        self.localSpeakerCount = localSpeakerCount
        self.globalSpeakerCount = globalSpeakerCount
        self.mapping = mapping
        self.warnings = warnings
        self.speakerCentroids = speakerCentroids
    }

    private enum CodingKeys: String, CodingKey {
        case backend
        case model
        case source
        case chunkCount
        case localSpeakerCount
        case globalSpeakerCount
        case mapping
        case warnings
        case speakerCentroids
        case speaker_centroids
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        backend = try c.decode(String.self, forKey: .backend)
        model = try c.decodeIfPresent(String.self, forKey: .model)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        chunkCount = try c.decodeIfPresent(Int.self, forKey: .chunkCount) ?? 0
        localSpeakerCount = try c.decodeIfPresent(Int.self, forKey: .localSpeakerCount) ?? 0
        globalSpeakerCount = try c.decodeIfPresent(Int.self, forKey: .globalSpeakerCount) ?? 0
        mapping = try c.decodeIfPresent([WorkerSpeakerStitchMapping].self, forKey: .mapping) ?? []
        warnings = try c.decodeIfPresent([WorkerSpeakerStitchingWarning].self, forKey: .warnings) ?? []
        speakerCentroids = try c.decodeIfPresent([EpisodeSpeakerCentroid].self, forKey: .speakerCentroids)
            ?? c.decodeIfPresent([EpisodeSpeakerCentroid].self, forKey: .speaker_centroids)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(backend, forKey: .backend)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encode(chunkCount, forKey: .chunkCount)
        try c.encode(localSpeakerCount, forKey: .localSpeakerCount)
        try c.encode(globalSpeakerCount, forKey: .globalSpeakerCount)
        try c.encode(mapping, forKey: .mapping)
        try c.encode(warnings, forKey: .warnings)
        try c.encodeIfPresent(speakerCentroids, forKey: .speakerCentroids)
    }

    /// True when WavLM voice embeddings were unavailable and a fallback matcher ran instead.
    public var usedFallback: Bool { backend != "wavlm" && backend != "none" }

    /// Concise job status copy, e.g. `4 speakers matched across 12 audio chunks (WavLM)`.
    public var summaryText: String {
        let speakers = globalSpeakerCount == 1 ? "1 speaker" : "\(globalSpeakerCount) speakers"
        let matched = "\(speakers) matched across \(chunkCount) audio chunks"
        switch backend {
        case "wavlm": return "\(matched) (WavLM)"
        case "spectral": return "\(matched) (spectral fallback)"
        case "overlap": return "\(matched) (overlap fallback)"
        default: return "speaker labels kept per audio chunk"
        }
    }
}

public struct WorkerStage15STTResult: Equatable, Codable, Sendable {
    public var segments: [WorkerStage15STTSegmentOutput]
    public var provider: String
    public var model: String
    public var language: String
    public var chunksProcessed: Int
    public var completedBatches: Int?
    public var totalBatches: Int?
    public var memoryReleased: Bool
    public var pausedRateLimited: Bool?
    public var retryAfterSeconds: Double?
    public var quotaScope: String?
    /// Present only when a multi-chunk diarized run went through Level 3 speaker stitching (11C-3b).
    public var speakerStitching: WorkerSpeakerStitchingReport?
    /// Optional per-episode speaker centroids & representative audition clips (12-14b).
    public var speakerCentroids: [EpisodeSpeakerCentroid]?
    /// 12-22 opt-in local vocal isolation provenance.
    public var vocalIsolationApplied: Bool?
    public var vocalIsolationBackend: String?
    public var vocalIsolationWarning: String?

    public init(
        segments: [WorkerStage15STTSegmentOutput],
        provider: String,
        model: String,
        language: String,
        chunksProcessed: Int = 1,
        completedBatches: Int? = nil,
        totalBatches: Int? = nil,
        memoryReleased: Bool = false,
        pausedRateLimited: Bool? = nil,
        retryAfterSeconds: Double? = nil,
        quotaScope: String? = nil,
        speakerStitching: WorkerSpeakerStitchingReport? = nil,
        speakerCentroids: [EpisodeSpeakerCentroid]? = nil,
        vocalIsolationApplied: Bool? = nil,
        vocalIsolationBackend: String? = nil,
        vocalIsolationWarning: String? = nil
    ) {
        self.segments = segments
        self.provider = provider
        self.model = model
        self.language = language
        self.chunksProcessed = chunksProcessed
        self.completedBatches = completedBatches
        self.totalBatches = totalBatches
        self.memoryReleased = memoryReleased
        self.pausedRateLimited = pausedRateLimited
        self.retryAfterSeconds = retryAfterSeconds
        self.quotaScope = quotaScope
        self.speakerStitching = speakerStitching
        self.speakerCentroids = speakerCentroids
        self.vocalIsolationApplied = vocalIsolationApplied
        self.vocalIsolationBackend = vocalIsolationBackend
        self.vocalIsolationWarning = vocalIsolationWarning
    }

    private enum CodingKeys: String, CodingKey {
        case segments
        case provider
        case model
        case language
        case chunksProcessed
        case completedBatches
        case totalBatches
        case memoryReleased
        case pausedRateLimited
        case retryAfterSeconds
        case quotaScope
        case speakerStitching
        case speakerCentroids
        case speaker_centroids
        case vocalIsolationApplied
        case vocalIsolationBackend
        case vocalIsolationWarning
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        segments = try c.decode([WorkerStage15STTSegmentOutput].self, forKey: .segments)
        provider = try c.decode(String.self, forKey: .provider)
        model = try c.decode(String.self, forKey: .model)
        language = try c.decode(String.self, forKey: .language)
        chunksProcessed = try c.decodeIfPresent(Int.self, forKey: .chunksProcessed) ?? 1
        completedBatches = try c.decodeIfPresent(Int.self, forKey: .completedBatches)
        totalBatches = try c.decodeIfPresent(Int.self, forKey: .totalBatches)
        memoryReleased = try c.decodeIfPresent(Bool.self, forKey: .memoryReleased) ?? false
        pausedRateLimited = try c.decodeIfPresent(Bool.self, forKey: .pausedRateLimited)
        retryAfterSeconds = try c.decodeIfPresent(Double.self, forKey: .retryAfterSeconds)
        quotaScope = try c.decodeIfPresent(String.self, forKey: .quotaScope)
        speakerStitching = try c.decodeIfPresent(WorkerSpeakerStitchingReport.self, forKey: .speakerStitching)
        speakerCentroids = try c.decodeIfPresent([EpisodeSpeakerCentroid].self, forKey: .speakerCentroids)
            ?? c.decodeIfPresent([EpisodeSpeakerCentroid].self, forKey: .speaker_centroids)
        vocalIsolationApplied = try c.decodeIfPresent(Bool.self, forKey: .vocalIsolationApplied)
        vocalIsolationBackend = try c.decodeIfPresent(String.self, forKey: .vocalIsolationBackend)
        vocalIsolationWarning = try c.decodeIfPresent(String.self, forKey: .vocalIsolationWarning)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(segments, forKey: .segments)
        try c.encode(provider, forKey: .provider)
        try c.encode(model, forKey: .model)
        try c.encode(language, forKey: .language)
        try c.encode(chunksProcessed, forKey: .chunksProcessed)
        try c.encodeIfPresent(completedBatches, forKey: .completedBatches)
        try c.encodeIfPresent(totalBatches, forKey: .totalBatches)
        try c.encode(memoryReleased, forKey: .memoryReleased)
        try c.encodeIfPresent(pausedRateLimited, forKey: .pausedRateLimited)
        try c.encodeIfPresent(retryAfterSeconds, forKey: .retryAfterSeconds)
        try c.encodeIfPresent(quotaScope, forKey: .quotaScope)
        try c.encodeIfPresent(speakerStitching, forKey: .speakerStitching)
        try c.encodeIfPresent(speakerCentroids, forKey: .speakerCentroids)
        try c.encodeIfPresent(vocalIsolationApplied, forKey: .vocalIsolationApplied)
        try c.encodeIfPresent(vocalIsolationBackend, forKey: .vocalIsolationBackend)
        try c.encodeIfPresent(vocalIsolationWarning, forKey: .vocalIsolationWarning)
    }

    /// Resolves per-episode speaker centroids emitted either at top-level or nested inside `speakerStitching`.
    public var resolvedSpeakerCentroids: [EpisodeSpeakerCentroid] {
        if let top = speakerCentroids, !top.isEmpty { return top }
        return speakerStitching?.speakerCentroids ?? []
    }
}

/// Strict per-cue Vision OCR result returned by Stage 2 providers.
public struct WorkerStage2CueOutput: Equatable, Codable, Sendable {
    public var id: String
    public var sheetLabel: String
    public var text: String
    public var italic: Bool
    public var isDualSpeaker: Bool
    public var secondaryText: String?
    public var isSourceHardsubOrNoise: Bool
    public var noiseReason: String?
    public var isTextClipped: Bool
    public var isTypeset: Bool
    public var typesetCategory: String?
    public var textColorHex: String?
    public var confidence: Double
    public var wasEscalated: Bool
    public var escalatedByModel: String?

    public init(
        id: String,
        sheetLabel: String = "",
        text: String,
        italic: Bool = false,
        isDualSpeaker: Bool = false,
        secondaryText: String? = nil,
        isSourceHardsubOrNoise: Bool = false,
        noiseReason: String? = nil,
        isTextClipped: Bool = false,
        isTypeset: Bool = false,
        typesetCategory: String? = nil,
        textColorHex: String? = nil,
        confidence: Double = 1.0,
        wasEscalated: Bool = false,
        escalatedByModel: String? = nil
    ) {
        self.id = id
        self.sheetLabel = sheetLabel
        self.text = text
        self.italic = italic
        self.isDualSpeaker = isDualSpeaker
        self.secondaryText = secondaryText
        self.isSourceHardsubOrNoise = isSourceHardsubOrNoise
        self.noiseReason = noiseReason
        self.isTextClipped = isTextClipped
        self.isTypeset = isTypeset
        self.typesetCategory = typesetCategory
        self.textColorHex = textColorHex
        self.confidence = confidence
        self.wasEscalated = wasEscalated
        self.escalatedByModel = escalatedByModel
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sheetLabel = try c.decodeIfPresent(String.self, forKey: .sheetLabel) ?? ""
        text = try c.decode(String.self, forKey: .text)
        italic = try c.decodeIfPresent(Bool.self, forKey: .italic) ?? false
        isDualSpeaker = try c.decodeIfPresent(Bool.self, forKey: .isDualSpeaker) ?? false
        secondaryText = try c.decodeIfPresent(String.self, forKey: .secondaryText)
        isSourceHardsubOrNoise = try c.decodeIfPresent(Bool.self, forKey: .isSourceHardsubOrNoise) ?? false
        noiseReason = try c.decodeIfPresent(String.self, forKey: .noiseReason)
        isTextClipped = try c.decodeIfPresent(Bool.self, forKey: .isTextClipped) ?? false
        isTypeset = try c.decodeIfPresent(Bool.self, forKey: .isTypeset) ?? false
        typesetCategory = try c.decodeIfPresent(String.self, forKey: .typesetCategory)
        textColorHex = try c.decodeIfPresent(String.self, forKey: .textColorHex)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 1.0
        wasEscalated = try c.decodeIfPresent(Bool.self, forKey: .wasEscalated) ?? false
        escalatedByModel = try c.decodeIfPresent(String.self, forKey: .escalatedByModel)
    }
}

public struct WorkerStage2OCRResult: Equatable, Codable, Sendable {
    public var cues: [WorkerStage2CueOutput]
    public var sheetPaths: [String]
    public var batchesProcessed: Int
    public var completedBatches: Int?
    public var totalBatches: Int?
    public var retriesUsed: Int
    public var provider: String
    public var model: String
    public var memoryReleased: Bool
    public var pausedRateLimited: Bool?
    public var retryAfterSeconds: Double?
    public var quotaScope: String?
    public var usage: StageTokenUsage?

    public init(
        cues: [WorkerStage2CueOutput],
        sheetPaths: [String] = [],
        batchesProcessed: Int = 0,
        completedBatches: Int? = nil,
        totalBatches: Int? = nil,
        retriesUsed: Int = 0,
        provider: String,
        model: String,
        memoryReleased: Bool = false,
        pausedRateLimited: Bool? = nil,
        retryAfterSeconds: Double? = nil,
        quotaScope: String? = nil,
        usage: StageTokenUsage? = nil
    ) {
        self.cues = cues
        self.sheetPaths = sheetPaths
        self.batchesProcessed = batchesProcessed
        self.completedBatches = completedBatches
        self.totalBatches = totalBatches
        self.retriesUsed = retriesUsed
        self.provider = provider
        self.model = model
        self.memoryReleased = memoryReleased
        self.pausedRateLimited = pausedRateLimited
        self.retryAfterSeconds = retryAfterSeconds
        self.quotaScope = quotaScope
        self.usage = usage
    }
}

/// Name-attached honorific detected by the worker's 3-tier lexicon (`honorifics.py`).
/// `start`/`end` are Unicode scalar offsets into `englishWithHonorifics`.
public struct WorkerHonorificSpan: Equatable, Codable, Sendable {
    public var start: Int
    public var end: Int
    public var name: String
    public var suffix: String
    public var canonicalSuffix: String
    /// `standard` | `role_kinship` | `anime_slang_diminutive` | `discovered` | `custom`.
    public var tier: String
    /// `strip` | `flag` | `keep` | `replaceWith`.
    public var action: String
    /// `lexicon` | `custom` | `discovered`.
    public var source: String
    public var glossaryName: Bool
    public var replacement: String?
}

/// Enriched Stage 2.5 STT segment output returned by `stage25_enrich`.
public struct WorkerStage25SegmentOutput: Equatable, Codable, Sendable {
    public var id: String
    public var startMs: Int
    public var endMs: Int
    public var language: String
    public var text: String
    public var romanized: String
    public var englishTranslation: String
    public var speakerLabel: String?
    public var primaryDialogueText: String?
    public var mossDialogueText: String?
    public var reconciliationSource: String?
    public var reconciliationNote: String?
    /// Honorific-bearing English (`enm` source) when `honorificSpans` is non-empty; nil means identical to `englishTranslation`.
    public var englishWithHonorifics: String?
    public var honorificSpans: [WorkerHonorificSpan]?
    public var cueID: String?

    public init(
        id: String,
        startMs: Int,
        endMs: Int,
        language: String,
        text: String,
        romanized: String = "",
        englishTranslation: String = "",
        speakerLabel: String? = nil,
        primaryDialogueText: String? = nil,
        mossDialogueText: String? = nil,
        reconciliationSource: String? = nil,
        reconciliationNote: String? = nil,
        englishWithHonorifics: String? = nil,
        honorificSpans: [WorkerHonorificSpan]? = nil,
        cueID: String? = nil
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.language = language
        self.text = text
        self.romanized = romanized
        self.englishTranslation = englishTranslation
        self.speakerLabel = speakerLabel
        self.primaryDialogueText = primaryDialogueText
        self.mossDialogueText = mossDialogueText
        self.reconciliationSource = reconciliationSource
        self.reconciliationNote = reconciliationNote
        self.englishWithHonorifics = englishWithHonorifics
        self.honorificSpans = honorificSpans
        self.cueID = cueID
    }
}

/// A line that Stage 2.5 finished without, because no try brought a valid answer for it.
public struct WorkerStage25MissingLine: Equatable, Codable, Sendable {
    public var id: String
    public var cueID: String?
    public var startMs: Int
    public var text: String

    public init(id: String, cueID: String? = nil, startMs: Int, text: String) {
        self.id = id
        self.cueID = cueID
        self.startMs = startMs
        self.text = text
    }

    /// Names the first lines by time and text, or nil when none is missing. `again` says how to ask for them once more.
    public static func notice(for lines: [Self], again: String) -> String? {
        guard !lines.isEmpty else { return nil }
        let named = lines.prefix(5).map { line in
            let seconds = max(0, line.startMs) / 1_000
            let time = String(format: "%d:%02d:%02d", seconds / 3_600, seconds / 60 % 60, seconds % 60)
            let text = line.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return "\(time) “\(text.count > 30 ? "\(text.prefix(30))…" : text)”"
        }.joined(separator: ", ")
        let more = lines.count > 5 ? " and \(lines.count - 5) more" : ""
        return "The model gave no valid answer for \(lines.count == 1 ? "1 line" : "\(lines.count) lines"): \(named)\(more). "
            + "What it left out stays empty. \(again) to ask only for \(lines.count == 1 ? "this line" : "these lines") again."
    }
}

public struct WorkerStage25EnrichResult: Equatable, Codable, Sendable {
    public var segments: [WorkerStage25SegmentOutput]
    public var romanizerProvider: String
    public var translatorProvider: String
    public var translatorModel: String
    public var batchesProcessed: Int
    public var completedBatches: Int?
    public var totalBatches: Int?
    public var memoryReleased: Bool
    public var pausedRateLimited: Bool?
    public var retryAfterSeconds: Double?
    public var quotaScope: String?
    public var usage: StageTokenUsage?
    /// Lines that the model left out or garbled in every try. Their text stays empty.
    public var missingLines: [WorkerStage25MissingLine]?

    public init(
        segments: [WorkerStage25SegmentOutput],
        romanizerProvider: String,
        translatorProvider: String,
        translatorModel: String,
        batchesProcessed: Int = 0,
        completedBatches: Int? = nil,
        totalBatches: Int? = nil,
        memoryReleased: Bool = false,
        pausedRateLimited: Bool? = nil,
        retryAfterSeconds: Double? = nil,
        quotaScope: String? = nil,
        usage: StageTokenUsage? = nil,
        missingLines: [WorkerStage25MissingLine]? = nil
    ) {
        self.segments = segments
        self.romanizerProvider = romanizerProvider
        self.translatorProvider = translatorProvider
        self.translatorModel = translatorModel
        self.batchesProcessed = batchesProcessed
        self.completedBatches = completedBatches
        self.totalBatches = totalBatches
        self.memoryReleased = memoryReleased
        self.pausedRateLimited = pausedRateLimited
        self.retryAfterSeconds = retryAfterSeconds
        self.quotaScope = quotaScope
        self.usage = usage
        self.missingLines = missingLines
    }
}

/// Advisory-only Stage 3.5 Translation QA suggestion returned by `stage35_qa`.
public struct WorkerStage35QASuggestionOutput: Equatable, Codable, Sendable {
    public var cueID: String
    public var originalEnglish: String
    public var alignedSourceSTT: String
    public var suggestedRevision: String
    public var rationale: String
    public var speakerLabel: String?

    public init(
        cueID: String,
        originalEnglish: String,
        alignedSourceSTT: String,
        suggestedRevision: String,
        rationale: String,
        speakerLabel: String? = nil
    ) {
        self.cueID = cueID
        self.originalEnglish = originalEnglish
        self.alignedSourceSTT = alignedSourceSTT
        self.suggestedRevision = suggestedRevision
        self.rationale = rationale
        self.speakerLabel = speakerLabel
    }
}

public struct WorkerStage35QAResult: Equatable, Codable, Sendable {
    public var suggestions: [WorkerStage35QASuggestionOutput]
    public var provider: String
    public var model: String
    public var batchesProcessed: Int
    public var completedBatches: Int?
    public var totalBatches: Int?
    public var memoryReleased: Bool
    public var pausedRateLimited: Bool?
    public var retryAfterSeconds: Double?
    public var quotaScope: String?
    public var usage: StageTokenUsage?

    public init(
        suggestions: [WorkerStage35QASuggestionOutput],
        provider: String,
        model: String,
        batchesProcessed: Int = 0,
        completedBatches: Int? = nil,
        totalBatches: Int? = nil,
        memoryReleased: Bool = false,
        pausedRateLimited: Bool? = nil,
        retryAfterSeconds: Double? = nil,
        quotaScope: String? = nil,
        usage: StageTokenUsage? = nil
    ) {
        self.suggestions = suggestions
        self.provider = provider
        self.model = model
        self.batchesProcessed = batchesProcessed
        self.completedBatches = completedBatches
        self.totalBatches = totalBatches
        self.memoryReleased = memoryReleased
        self.pausedRateLimited = pausedRateLimited
        self.retryAfterSeconds = retryAfterSeconds
        self.quotaScope = quotaScope
        self.usage = usage
    }
}

// MARK: - S-028 DVD & VobSub Bitmap Subtitle Outputs

public struct WorkerDVDSubtitleStream: Identifiable, Equatable, Codable, Sendable {
    public var id: Int { streamID }
    public var streamID: Int
    public var index: Int
    public var language: String
    public var label: String
    public var cueCount: Int?

    public init(streamID: Int, index: Int, language: String, label: String, cueCount: Int? = nil) {
        self.streamID = streamID
        self.index = index
        self.language = language
        self.label = label
        self.cueCount = cueCount
    }
}

public struct WorkerDVDAudioStream: Identifiable, Equatable, Codable, Sendable {
    public var id: Int { audioIndex }
    public var audioIndex: Int
    public var language: String
    public var codec: String?
    public var channels: Int?
    public var label: String

    public init(audioIndex: Int, language: String, codec: String? = nil, channels: Int? = nil, label: String) {
        self.audioIndex = audioIndex
        self.language = language
        self.codec = codec
        self.channels = channels
        self.label = label
    }
}

public struct WorkerDVDTitleInfo: Identifiable, Equatable, Codable, Sendable {
    public var id: Int { titleNumber }
    public var titleNumber: Int
    public var vtsNumber: Int
    public var pgcNumber: Int?
    public var ifoPath: String?
    public var durationSeconds: Double
    public var vobPaths: [String]
    public var subtitleStreams: [WorkerDVDSubtitleStream]
    public var audioStreams: [WorkerDVDAudioStream]

    public init(
        titleNumber: Int,
        vtsNumber: Int = 1,
        pgcNumber: Int? = nil,
        ifoPath: String? = nil,
        durationSeconds: Double = 0,
        vobPaths: [String] = [],
        subtitleStreams: [WorkerDVDSubtitleStream] = [],
        audioStreams: [WorkerDVDAudioStream] = []
    ) {
        self.titleNumber = titleNumber
        self.vtsNumber = vtsNumber
        self.pgcNumber = pgcNumber
        self.ifoPath = ifoPath
        self.durationSeconds = durationSeconds
        self.vobPaths = vobPaths
        self.subtitleStreams = subtitleStreams
        self.audioStreams = audioStreams
    }
}

public struct WorkerDVDInspectResult: Equatable, Codable, Sendable {
    public var sourceKind: String
    public var frameWidth: Int
    public var frameHeight: Int
    public var titles: [WorkerDVDTitleInfo]

    public init(sourceKind: String, frameWidth: Int, frameHeight: Int, titles: [WorkerDVDTitleInfo]) {
        self.sourceKind = sourceKind
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.titles = titles
    }
}

public struct WorkerBitmapCueOutput: Equatable, Codable, Sendable {
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zone: String
    public var isTypeset: Bool
    public var isForced: Bool
    public var cropFilename: String
    public var cropPath: String
    public var typesetBounds: NormalizedRect?

    public init(
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: String = "bottom",
        isTypeset: Bool = false,
        isForced: Bool = false,
        cropFilename: String,
        cropPath: String,
        typesetBounds: NormalizedRect? = nil
    ) {
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.zone = zone
        self.isTypeset = isTypeset
        self.isForced = isForced
        self.cropFilename = cropFilename
        self.cropPath = cropPath
        self.typesetBounds = typesetBounds
    }
}

public struct WorkerBitmapDecodeResult: Equatable, Codable, Sendable {
    public var sourceKind: String
    public var streamID: Int
    public var frameWidth: Int
    public var frameHeight: Int
    public var cues: [WorkerBitmapCueOutput]

    public init(
        sourceKind: String,
        streamID: Int,
        frameWidth: Int,
        frameHeight: Int,
        cues: [WorkerBitmapCueOutput]
    ) {
        self.sourceKind = sourceKind
        self.streamID = streamID
        self.frameWidth = frameWidth
        self.frameHeight = frameHeight
        self.cues = cues
    }
}

public struct LinePolishSuggestion: Identifiable, Equatable, Codable, Sendable {
    public var id: String { "\(tone)::\(text)" }
    public var text: String
    public var tone: String
    public var note: String

    public init(text: String, tone: String = "Natural", note: String = "") {
        self.text = text
        self.tone = tone
        self.note = note
    }
}

public struct WorkerPolishLineResult: Equatable, Codable, Sendable {
    public var suggestions: [LinePolishSuggestion]
    public var provider: String
    public var model: String
    public var retriedForScript: Bool
    public var memoryReleased: Bool
    public var usage: StageTokenUsage?

    public init(
        suggestions: [LinePolishSuggestion],
        provider: String,
        model: String,
        retriedForScript: Bool = false,
        memoryReleased: Bool = false,
        usage: StageTokenUsage? = nil
    ) {
        self.suggestions = suggestions
        self.provider = provider
        self.model = model
        self.retriedForScript = retriedForScript
        self.memoryReleased = memoryReleased
        self.usage = usage
    }
}

public struct WorkerGenericStageResult: Equatable, Codable, Sendable {
    public var command: String
    public var status: String
    public var itemCount: Int
    public var outputPath: String?
    public var detail: String
    public var memoryReleased: Bool

    public init(
        command: String,
        status: String,
        itemCount: Int = 0,
        outputPath: String? = nil,
        detail: String,
        memoryReleased: Bool = false
    ) {
        self.command = command
        self.status = status
        self.itemCount = itemCount
        self.outputPath = outputPath
        self.detail = detail
        self.memoryReleased = memoryReleased
    }
}

/// One NDJSON event emitted by the Python worker over `stdout`.
/// Emitted once, after a durable checkpoint. Replayed rows and cold starts
/// advance completed without supplying a timing sample.
public struct CueCompletion: Equatable, Codable, Sendable {
    public let modelID: String
    public let completed: Int
    public let total: Int
    public let seconds: Double
    public let cues: [WorkerStage2CueOutput]
    public let count: Int?

    public init(modelID: String, completed: Int, total: Int, seconds: Double, count: Int = 1, cues: [WorkerStage2CueOutput] = []) {
        self.modelID = modelID
        self.completed = completed
        self.total = total
        self.seconds = seconds
        self.count = count
        self.cues = cues
    }
}

public struct WorkerEvent: Equatable, Codable, Sendable {
    public var cueCompletion: CueCompletion?
    public enum Kind: String, CaseIterable, Codable, Sendable {
        case progress
        case log
        case memory
        case rateLimited = "rate_limited"
        case result
        case error
    }

    public var protocolVersion: Int
    public var requestID: String
    public var command: WorkerCommand
    public var kind: Kind
    public var fraction: Double?
    public var current: Int?
    public var total: Int?
    public var message: String?
    public var errorCode: String?
    public var memoryAction: String?
    public var retryAfterSeconds: Double?
    public var completedBatches: Int?
    public var totalBatches: Int?
    public var quotaScope: String?
    public var testEngineResult: WorkerTestEngineResult?
    public var stage15Result: WorkerStage15STTResult?
    public var stage2Result: WorkerStage2OCRResult?
    public var stage25Result: WorkerStage25EnrichResult?
    public var stage35Result: WorkerStage35QAResult?
    public var dvdInspectResult: WorkerDVDInspectResult?
    public var bitmapDecodeResult: WorkerBitmapDecodeResult?
    public var polishLineResult: WorkerPolishLineResult?
    public var judgeConflictsResult: WorkerJudgeConflictsResult?
    public var aiDraftResult: WorkerGenerateAIDraftResult?
    public var glossaryExtractResult: WorkerExtractGlossaryResult?
    public var chaptersResult: WorkerGenerateChaptersResult?
    public var karaokeResult: WorkerAlignKaraokeResult?
    public var fontCollectionResult: WorkerFontCollectionResult?
    public var frameTimingResult: WorkerFrameTimingResult?
    public var assHygieneResult: WorkerASSHygieneResult?
    public var rawSignOCRResult: WorkerRawSignOCRResult?
    public var translateSubtitlesResult: WorkerTranslateSubtitlesResult?
    public var selectiveReextractResult: WorkerSelectiveReextractResult?
    public var karaokeSyllablesResult: WorkerAlignKaraokeSyllablesResult?
    public var vocalIsolationShootoutResult: WorkerVocalIsolationShootoutResult?
    public var genericResult: WorkerGenericStageResult?
    /// 19f-1: `decodeEventLine` fills this from the flat `root_cause`, `http_status`, `model_id`, `stage` and `log_path`.
    public var errorDetails: WorkerErrorDetails?

    public var isMasteringExtraMissing: Bool {
        kind == .error && errorCode == WorkerProtocol.masteringExtraMissing
    }

    public init(
        protocolVersion: Int = WorkerRequest.currentProtocolVersion,
        requestID: String,
        command: WorkerCommand,
        kind: Kind,
        fraction: Double? = nil,
        current: Int? = nil,
        total: Int? = nil,
        message: String? = nil,
        errorCode: String? = nil,
        memoryAction: String? = nil,
        retryAfterSeconds: Double? = nil,
        completedBatches: Int? = nil,
        totalBatches: Int? = nil,
        quotaScope: String? = nil,
        testEngineResult: WorkerTestEngineResult? = nil,
        stage15Result: WorkerStage15STTResult? = nil,
        stage2Result: WorkerStage2OCRResult? = nil,
        stage25Result: WorkerStage25EnrichResult? = nil,
        stage35Result: WorkerStage35QAResult? = nil,
        dvdInspectResult: WorkerDVDInspectResult? = nil,
        bitmapDecodeResult: WorkerBitmapDecodeResult? = nil,
        polishLineResult: WorkerPolishLineResult? = nil,
        judgeConflictsResult: WorkerJudgeConflictsResult? = nil,
        aiDraftResult: WorkerGenerateAIDraftResult? = nil,
        glossaryExtractResult: WorkerExtractGlossaryResult? = nil,
        chaptersResult: WorkerGenerateChaptersResult? = nil,
        karaokeResult: WorkerAlignKaraokeResult? = nil,
        fontCollectionResult: WorkerFontCollectionResult? = nil,
        frameTimingResult: WorkerFrameTimingResult? = nil,
        assHygieneResult: WorkerASSHygieneResult? = nil,
        rawSignOCRResult: WorkerRawSignOCRResult? = nil,
        translateSubtitlesResult: WorkerTranslateSubtitlesResult? = nil,
        selectiveReextractResult: WorkerSelectiveReextractResult? = nil,
        genericResult: WorkerGenericStageResult? = nil,
        errorDetails: WorkerErrorDetails? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.requestID = requestID
        self.command = command
        self.kind = kind
        self.fraction = fraction
        self.current = current
        self.total = total
        self.message = message
        self.errorCode = errorCode
        self.memoryAction = memoryAction
        self.retryAfterSeconds = retryAfterSeconds
        self.completedBatches = completedBatches
        self.totalBatches = totalBatches
        self.quotaScope = quotaScope
        self.testEngineResult = testEngineResult
        self.stage15Result = stage15Result
        self.stage2Result = stage2Result
        self.stage25Result = stage25Result
        self.stage35Result = stage35Result
        self.dvdInspectResult = dvdInspectResult
        self.bitmapDecodeResult = bitmapDecodeResult
        self.polishLineResult = polishLineResult
        self.judgeConflictsResult = judgeConflictsResult
        self.aiDraftResult = aiDraftResult
        self.glossaryExtractResult = glossaryExtractResult
        self.chaptersResult = chaptersResult
        self.karaokeResult = karaokeResult
        self.fontCollectionResult = fontCollectionResult
        self.frameTimingResult = frameTimingResult
        self.assHygieneResult = assHygieneResult
        self.rawSignOCRResult = rawSignOCRResult
        self.translateSubtitlesResult = translateSubtitlesResult
        self.selectiveReextractResult = selectiveReextractResult
        self.genericResult = genericResult
        self.errorDetails = errorDetails
    }
}

// MARK: - Codec & Invocation Helpers

public enum WorkerProtocolError: Error, LocalizedError, Sendable {
    case invalidNDJSONLine(String)
    case missingTerminalEvent
    case workerFailed(code: String, message: String, details: WorkerErrorDetails? = nil)
    case processLaunchFailed(String)
    case processExitedNonZero(Int32, String)

    public var isMasteringExtraMissing: Bool {
        if case .workerFailed(let code, _, _) = self { return code == WorkerProtocol.masteringExtraMissing }
        return false
    }

    public var errorDescription: String? {
        switch self {
        case .invalidNDJSONLine(let line):
            "Invalid NDJSON line from Python worker: \(line)"
        case .missingTerminalEvent:
            "Python worker exited before returning a result event."
        case .workerFailed(let code, let message, let details):
            WorkerErrorSummary.text(code: code, message: message, details: details)
        case .processLaunchFailed(let detail):
            "Could not launch Python worker: \(detail)"
        case .processExitedNonZero(let code, let stderr):
            // The last line of a traceback names the error.
            stderr.split(whereSeparator: \.isNewline).last { !$0.allSatisfy(\.isWhitespace) }
                .map { "Python worker exited with status \(code): \($0.trimmingCharacters(in: .whitespaces))" }
                ?? "Python worker exited with status \(code)."
        }
    }

    /// 19f-1: everything the worker said, for the log and **Copy Details**. `errorDescription` is the short form of it.
    public var diagnosticText: String {
        switch self {
        case .workerFailed(let code, let message, let details):
            message.isEmpty ? details?.rootCause ?? code : message
        case .processExitedNonZero(let code, let stderr) where !stderr.isEmpty:
            "Python worker exited with status \(code): \(stderr)"
        default: errorDescription ?? ""
        }
    }
}

public enum WorkerProtocol: Sendable {
    public static let masteringExtraMissing = "mastering_extra_missing"

    public static func encodeNDJSONLine(_ request: WorkerRequest) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(request)
        data.append(0x0A) // '\n'
        return data
    }

    public static func decodeEventLine(_ line: String) throws -> WorkerEvent {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8), !data.isEmpty else {
            throw WorkerProtocolError.invalidNDJSONLine(line)
        }
        var event = try JSONDecoder().decode(WorkerEvent.self, from: data)
        if event.kind == .error, let details = try? JSONDecoder().decode(WorkerErrorDetails.self, from: data), !details.isEmpty {
            event.errorDetails = details
        }
        return event
    }

    /// Builds `uv run` arguments to invoke the worker in NDJSON `--stdio` mode without triggering
    /// unwanted network re-syncs when `.venv` is already prepared.
    public static func uvRunArguments(
        workerDirectory: URL,
        extraArguments: [String] = ["--stdio"]
    ) -> [String] {
        [
            "run",
            "--no-sync",
            "--directory", workerDirectory.path,
            "python", "-m", "multi_lock_on_system_worker.main",
        ] + extraArguments
    }
}
