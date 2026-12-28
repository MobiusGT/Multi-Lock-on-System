import CryptoKit
import Darwin
import Foundation

/// Live cache readiness state for one pipeline stage of an extraction job.
public enum StageCacheState: String, CaseIterable, Codable, Sendable {
    case cached
    case stale
    case running
    case pending
    case disabled

    public var title: String {
        switch self {
        case .cached: "Cached"
        case .stale: "Stale"
        case .running: "Running"
        case .pending: "Pending"
        case .disabled: "Disabled"
        }
    }

    public var symbol: String {
        switch self {
        case .cached: "checkmark.circle.fill"
        case .stale: "exclamationmark.triangle.fill"
        case .running: "arrow.trianglehead.2.clockwise"
        case .pending: "clock"
        case .disabled: "minus.circle"
        }
    }
}

/// Persisted Stage 1 cue record written to `Cache/<jobID>/stage1/cues.json`.
public struct CachedStage1Cue: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var zone: ZoneKind
    public var rawText: String
    public var cropFilename: String?
    public var effectiveCropRect: NormalizedRect?
    public var wasAutoExpanded: Bool
    public var clippedEdges: [String]
    public var isTextClipped: Bool
    public var isMissingLineProbe: Bool
    public var isTypesetSweepProbe: Bool
    public var isTypeset: Bool
    public var isNoise: Bool
    public var isForced: Bool
    public var typesetBounds: NormalizedRect?
    public var confidence: Double
    /// 21s (S-183): optional foreign reference metadata transferred during guided Stage 1 or bitmap OCR.
    public var foreignReferenceText: String?
    public var speakerLabel: String
    public var isItalic: Bool
    public var isSign: Bool
    public var signComment: String
    public var importedASS: ImportedASSCueState?

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        zone: ZoneKind = .bottom,
        rawText: String,
        cropFilename: String? = nil,
        effectiveCropRect: NormalizedRect? = nil,
        wasAutoExpanded: Bool = false,
        clippedEdges: [String] = [],
        isTextClipped: Bool = false,
        isMissingLineProbe: Bool = false,
        isTypesetSweepProbe: Bool = false,
        isTypeset: Bool = false,
        isNoise: Bool = false,
        isForced: Bool = false,
        typesetBounds: NormalizedRect? = nil,
        confidence: Double = 1.0,
        foreignReferenceText: String? = nil,
        speakerLabel: String = "",
        isItalic: Bool = false,
        isSign: Bool = false,
        signComment: String = "",
        importedASS: ImportedASSCueState? = nil
    ) {
        self.id = id
        self.index = index
        self.startMs = startMs
        self.endMs = endMs
        self.zone = zone
        self.rawText = rawText
        self.cropFilename = cropFilename
        self.effectiveCropRect = effectiveCropRect
        self.wasAutoExpanded = wasAutoExpanded
        self.clippedEdges = clippedEdges
        self.isTextClipped = isTextClipped
        self.isMissingLineProbe = isMissingLineProbe
        self.isTypesetSweepProbe = isTypesetSweepProbe
        self.isTypeset = isTypeset
        self.isNoise = isNoise
        self.isForced = isForced
        self.typesetBounds = typesetBounds
        self.confidence = confidence
        self.foreignReferenceText = foreignReferenceText
        self.speakerLabel = speakerLabel
        self.isItalic = isItalic
        self.isSign = isSign
        self.signComment = signComment
        self.importedASS = importedASS
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        index = try c.decode(Int.self, forKey: .index)
        startMs = try c.decode(Int.self, forKey: .startMs)
        endMs = try c.decode(Int.self, forKey: .endMs)
        zone = try c.decodeIfPresent(ZoneKind.self, forKey: .zone) ?? .bottom
        rawText = try c.decode(String.self, forKey: .rawText)
        cropFilename = try c.decodeIfPresent(String.self, forKey: .cropFilename)
        effectiveCropRect = try c.decodeIfPresent(NormalizedRect.self, forKey: .effectiveCropRect)
        wasAutoExpanded = try c.decodeIfPresent(Bool.self, forKey: .wasAutoExpanded) ?? false
        clippedEdges = try c.decodeIfPresent([String].self, forKey: .clippedEdges) ?? []
        isTextClipped = try c.decodeIfPresent(Bool.self, forKey: .isTextClipped) ?? false
        isMissingLineProbe = try c.decodeIfPresent(Bool.self, forKey: .isMissingLineProbe) ?? false
        isTypesetSweepProbe = try c.decodeIfPresent(Bool.self, forKey: .isTypesetSweepProbe) ?? false
        isTypeset = try c.decodeIfPresent(Bool.self, forKey: .isTypeset) ?? false
        isNoise = try c.decodeIfPresent(Bool.self, forKey: .isNoise) ?? false
        isForced = try c.decodeIfPresent(Bool.self, forKey: .isForced) ?? false
        typesetBounds = try c.decodeIfPresent(NormalizedRect.self, forKey: .typesetBounds)
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence) ?? 1.0
        foreignReferenceText = try c.decodeIfPresent(String.self, forKey: .foreignReferenceText)
        speakerLabel = try c.decodeIfPresent(String.self, forKey: .speakerLabel) ?? ""
        isItalic = try c.decodeIfPresent(Bool.self, forKey: .isItalic) ?? false
        isSign = try c.decodeIfPresent(Bool.self, forKey: .isSign) ?? false
        signComment = try c.decodeIfPresent(String.self, forKey: .signComment) ?? ""
        importedASS = try c.decodeIfPresent(ImportedASSCueState.self, forKey: .importedASS)
    }
}

/// Optional word-level timestamp inside a canonical Stage 1.5 STT segment.
public struct STTWordTimestamp: Equatable, Codable, Sendable {
    public var word: String
    public var startMs: Int
    public var endMs: Int
    public var confidence: Double?

    public init(word: String, startMs: Int, endMs: Int, confidence: Double? = nil) {
        self.word = word
        self.startMs = startMs
        self.endMs = endMs
        self.confidence = confidence
    }
}

/// Persisted Stage 1.5 audio STT segment written to `Cache/<jobID>/stage15/stt.json`.
public struct CachedSTTSegment: Identifiable, Equatable, Codable, Sendable {
    public var romanized: String?
    public var id: UUID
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
        id: UUID = UUID(),
        startMs: Int,
        endMs: Int,
        language: String,
        text: String,
        romanized: String? = nil,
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
        self.romanized = romanized
        self.words = words
        self.speakerLabel = speakerLabel
        self.primaryDialogueText = primaryDialogueText
        self.mossDialogueText = mossDialogueText
        self.reconciliationSource = reconciliationSource
        self.reconciliationNote = reconciliationNote
        self.windowIndex = windowIndex
        self.cueID = cueID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        startMs = try c.decode(Int.self, forKey: .startMs)
        endMs = try c.decode(Int.self, forKey: .endMs)
        language = try c.decode(String.self, forKey: .language)
        text = try c.decode(String.self, forKey: .text)
        romanized = try c.decodeIfPresent(String.self, forKey: .romanized)
        words = try c.decodeIfPresent([STTWordTimestamp].self, forKey: .words)
        speakerLabel = try c.decodeIfPresent(String.self, forKey: .speakerLabel)
        primaryDialogueText = try c.decodeIfPresent(String.self, forKey: .primaryDialogueText)
        mossDialogueText = try c.decodeIfPresent(String.self, forKey: .mossDialogueText)
        reconciliationSource = try c.decodeIfPresent(String.self, forKey: .reconciliationSource)
        reconciliationNote = try c.decodeIfPresent(String.self, forKey: .reconciliationNote)
        windowIndex = try c.decodeIfPresent(Int.self, forKey: .windowIndex)
        cueID = try c.decodeIfPresent(String.self, forKey: .cueID)
    }
}

/// Persisted Stage 2 Vision OCR cue output written to `Cache/<jobID>/stage2/ocr.json`.
public typealias CachedStage2Cue = WorkerStage2CueOutput

/// All deterministic inputs that govern per-stage cache fingerprints for one job.
public struct StageCacheInputs: Equatable, Sendable {
    public var sourcePath: String
    public var videoWidth: Int
    public var videoHeight: Int
    public var durationSeconds: Double
    public var selectedAudioTrackIndex: Int
    public var audioLanguageTag: String?
    public var preset: ShowPresetSnapshot
    public var engines: EngineConfiguration
    /// 21s (S-183): optional path-free foreign reference digest/mode fragment (`nil` when unattached so pre-21s fingerprints stay identical).
    public var foreignReferenceFingerprint: String?

    public init(
        sourcePath: String,
        videoWidth: Int,
        videoHeight: Int,
        durationSeconds: Double,
        selectedAudioTrackIndex: Int,
        audioLanguageTag: String? = nil,
        preset: ShowPresetSnapshot,
        engines: EngineConfiguration,
        foreignReferenceFingerprint: String? = nil
    ) {
        self.sourcePath = sourcePath
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.durationSeconds = durationSeconds
        self.selectedAudioTrackIndex = selectedAudioTrackIndex
        self.audioLanguageTag = audioLanguageTag
        self.preset = preset
        self.engines = engines
        self.foreignReferenceFingerprint = foreignReferenceFingerprint
    }
}

/// Complete per-stage SHA-256 dependency fingerprint set for a job.
public struct StageFingerprintSet: Equatable, Codable, Sendable {
    public var stage1: String
    public var stage15: String
    public var stage2: String
    public var stage25: String
    public var stage35: String

    public subscript(_ stage: PipelineStage) -> String {
        switch stage {
        case .stage1CueDetection: stage1
        case .stage15AudioSTT: stage15
        case .stage2VisionOCR: stage2
        case .stage25Enrichment: stage25
        case .stage35TranslationQA: stage35
        }
    }
}

/// Actual SDK-reported API token, prefix-cache, request, and deduplication telemetry persisted per stage.
public struct StageTokenUsage: Equatable, Codable, Sendable {
    public var inputTokens: Int
    public var cachedTokens: Int
    public var outputTokens: Int
    public var requestCount: Int
    public var deduplicatedCues: Int
    public var skippedFastPathCues: Int

    public init(
        inputTokens: Int = 0,
        cachedTokens: Int = 0,
        outputTokens: Int = 0,
        requestCount: Int = 0,
        deduplicatedCues: Int = 0,
        skippedFastPathCues: Int = 0
    ) {
        self.inputTokens = max(0, inputTokens)
        self.cachedTokens = max(0, cachedTokens)
        self.outputTokens = max(0, outputTokens)
        self.requestCount = max(0, requestCount)
        self.deduplicatedCues = max(0, deduplicatedCues)
        self.skippedFastPathCues = max(0, skippedFastPathCues)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inputTokens = max(0, try c.decodeIfPresent(Int.self, forKey: .inputTokens) ?? 0)
        cachedTokens = max(0, try c.decodeIfPresent(Int.self, forKey: .cachedTokens) ?? 0)
        outputTokens = max(0, try c.decodeIfPresent(Int.self, forKey: .outputTokens) ?? 0)
        requestCount = max(0, try c.decodeIfPresent(Int.self, forKey: .requestCount) ?? 0)
        deduplicatedCues = max(0, try c.decodeIfPresent(Int.self, forKey: .deduplicatedCues) ?? 0)
        skippedFastPathCues = max(0, try c.decodeIfPresent(Int.self, forKey: .skippedFastPathCues) ?? 0)
    }

    public var totalTokens: Int { inputTokens + outputTokens }
    public var savedCuesCount: Int { deduplicatedCues + skippedFastPathCues }
    public var isEmpty: Bool {
        inputTokens == 0 && cachedTokens == 0 && outputTokens == 0 && requestCount == 0 && savedCuesCount == 0
    }

    public static func + (lhs: StageTokenUsage, rhs: StageTokenUsage) -> StageTokenUsage {
        StageTokenUsage(
            inputTokens: lhs.inputTokens + rhs.inputTokens,
            cachedTokens: lhs.cachedTokens + rhs.cachedTokens,
            outputTokens: lhs.outputTokens + rhs.outputTokens,
            requestCount: lhs.requestCount + rhs.requestCount,
            deduplicatedCues: lhs.deduplicatedCues + rhs.deduplicatedCues,
            skippedFastPathCues: lhs.skippedFastPathCues + rhs.skippedFastPathCues
        )
    }

    public static func formatCompactCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.2fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    public var compactSummary: String {
        var parts: [String] = []
        if inputTokens > 0 || outputTokens > 0 {
            let inStr = Self.formatCompactCount(inputTokens)
            let cachedPart = cachedTokens > 0 ? " (\(Self.formatCompactCount(cachedTokens)) cached)" : ""
            let outStr = Self.formatCompactCount(outputTokens)
            parts.append("\(inStr) in\(cachedPart) · \(outStr) out")
        }
        if requestCount > 0 {
            parts.append("\(requestCount) req")
        }
        if savedCuesCount > 0 {
            parts.append("\(savedCuesCount) saved")
        }
        return parts.joined(separator: " · ")
    }
}

/// Metadata stored per stage inside `Cache/<jobID>/manifest.json`.
public struct StageCacheRecord: Equatable, Codable, Sendable {
    public var stage: PipelineStage
    public var fingerprint: String
    public var completedAt: Date
    public var runID: UUID?
    public var itemCount: Int
    public var relativeArtifactPath: String
    public var tokenUsage: StageTokenUsage?

    public init(
        stage: PipelineStage,
        fingerprint: String,
        completedAt: Date = Date.now,
        itemCount: Int,
        relativeArtifactPath: String,
        tokenUsage: StageTokenUsage? = nil
    ) {
        self.stage = stage
        self.fingerprint = fingerprint
        self.completedAt = completedAt
        self.itemCount = itemCount
        self.relativeArtifactPath = relativeArtifactPath
        self.tokenUsage = tokenUsage
    }
}

/// On-disk manifest tracking cached outputs for a single extraction job.
public struct StageCacheManifest: Equatable, Codable, Sendable {
    public var jobUID: UUID
    public var records: [String: StageCacheRecord]

    public init(jobUID: UUID, records: [String: StageCacheRecord] = [:]) {
        self.jobUID = jobUID
        self.records = records
    }

    public func record(for stage: PipelineStage) -> StageCacheRecord? {
        records[stage.rawValue]
    }

    public mutating func setRecord(_ record: StageCacheRecord) {
        records[record.stage.rawValue] = record
    }

    public mutating func removeRecord(for stage: PipelineStage) {
        records.removeValue(forKey: stage.rawValue)
    }

    /// Aggregates actual API token/request telemetry across all cached stages of this job.
    public var totalTokenUsage: StageTokenUsage {
        records.values.reduce(StageTokenUsage()) { acc, rec in
            guard let u = rec.tokenUsage else { return acc }
            return acc + u
        }
    }
}

/// Manages resumable per-stage artifacts and SHA-256 dependency fingerprints under
/// `<rootDirectory>/Cache/<jobID>/`.
public struct StageCacheManager: Sendable {
    public let rootDirectory: URL
    /// A UI consumer can supply the last completed background measurement for its selected job.
    package var measuredUsage: (jobUID: UUID, bytes: Int64)?

    public init(rootDirectory: URL) {
        self.rootDirectory = rootDirectory
    }

    // MARK: - Deterministic Paths

    private var storage: ProjectStorageLayout { ProjectStorageLayout(baseURL: rootDirectory) }
    public var jobsDirectory: URL { storage.cacheRoot }

    // Existing URL-only clients include ffmpeg and crop writers. On an unsafe path, fail
    // closed under a non-directory, never return an address through a symlink.
    private static let unavailable = URL(filePath: "/dev/null/unavailable", directoryHint: .isDirectory)

    public func jobDirectory(for jobUID: UUID) -> URL {
        (try? storage.stageDirectory(for: jobUID, create: false)) ?? Self.unavailable
    }

    private func artifact(_ path: String, for id: UUID, create: Bool = false, directory: Bool = false, limit: Int = .max) throws -> URL {
        let root = try storage.stageDirectory(for: id, create: create)
        let url = root.appending(path: path, directoryHint: directory ? .isDirectory : .notDirectory)
        try ProjectStorageLayout.checkDirectory(directory ? url : url.deletingLastPathComponent())
        if !directory && !SafeFiles.regular(url, limit: limit, allowMissing: true) {
            throw CocoaError(.fileReadNoPermission)
        }
        return url
    }

    public func manifestURL(for jobUID: UUID) -> URL {
        (try? artifact("manifest.json", for: jobUID)) ?? Self.unavailable
    }

    public func stage1CuesURL(for jobUID: UUID) -> URL {
        (try? artifact("stage1/cues.json", for: jobUID)) ?? Self.unavailable
    }

    public func stage1CropsDirectory(for jobUID: UUID) -> URL {
        (try? artifact("stage1/crops", for: jobUID, create: true, directory: true)) ?? Self.unavailable
    }

    public func stage15STTURL(for jobUID: UUID) -> URL {
        (try? artifact("stage15/stt.json", for: jobUID)) ?? Self.unavailable
    }

    public func stage15AudioURL(for jobUID: UUID, prepareForWrite: Bool = true) -> URL {
        (try? artifact("stage15/audio.wav", for: jobUID, create: prepareForWrite)) ?? Self.unavailable
    }

    public func stage15VocalIsolatedDirectory(for jobUID: UUID, create: Bool = true) -> URL {
        (try? storage.vocalIsolatedCacheDirectory(for: jobUID, create: create)) ?? Self.unavailable
    }

    /// Removes cached vocal-isolated stems and source markers for `jobUID` (e.g. on audio track change, relink, or re-extraction).
    public func invalidateVocalIsolatedCache(for jobUID: UUID) {
        let dir = stage15VocalIsolatedDirectory(for: jobUID, create: false)
        guard dir != Self.unavailable else { return }
        AudioTrackExtractor.invalidateVocalIsolatedDirectory(dir)
    }

    public func stage2OCRURL(for jobUID: UUID) -> URL {
        (try? artifact("stage2/ocr.json", for: jobUID, create: true)) ?? Self.unavailable
    }

    public func stage25EnrichURL(for jobUID: UUID) -> URL {
        (try? artifact("stage25/enrich.json", for: jobUID, create: true)) ?? Self.unavailable
    }

    public func stage35QAURL(for jobUID: UUID) -> URL {
        (try? artifact("stage35/qa.json", for: jobUID, create: true)) ?? Self.unavailable
    }

    public static func relativeArtifactPath(for stage: PipelineStage) -> String {
        switch stage {
        case .stage1CueDetection: "stage1/cues.json"
        case .stage15AudioSTT: "stage15/stt.json"
        case .stage2VisionOCR: "stage2/ocr.json"
        case .stage25Enrichment: "stage25/enrich.json"
        case .stage35TranslationQA: "stage35/qa.json"
        }
    }

    // MARK: - Dependency Fingerprint Graph

    /// Version of the text that a local OCR model reads, or `nil` when no release changed it.
    /// The server cases mirror `reads_one_cue_per_image` in the worker's `mlx_vlm_session.py`.
    private static func localOCRVersion(engine: Stage2VisionEngine, model: String) -> Int? {
        switch engine {
        // 18a: PaddleOCR-VL got a prompt it cannot follow and Qwen 4 did not load. The other models read as before.
        case .mlxVLM: LocalLLMSupport.isPaddleOCRVL(model) || LocalLLMSupport.isQwen4(model) ? 4 : 3
        case .geminiAPI, .paddleOCR: nil
        case .openAICustomVision, .ollamaLlamaCpp, .remoteLAN:
            model.range(of: #"gemma[-_ ]?4(?![0-9])|paddleocr[-_ ]?vl"#, options: [.regularExpression, .caseInsensitive])
                .map { _ in 3 }
        }
    }

    /// Computes per-stage SHA-256 fingerprints reflecting exact upstream dependencies:
    /// - Stage 1 depends only on video media, Crop Zones/Exclusion Masks, and Stage 1 settings.
    /// - Stage 1.5 includes the selected track, effective hints, vocabulary, and provider settings.
    /// - Stage 2 depends on Stage 1, optional Stage 1.5, Target Style Samples, Show Glossary, and Stage 2 engine/model/thinking.
    /// - Stage 2.5 depends on Stage 1.5, Show Glossary, and Romanizer/Translator settings.
    /// - Stage 3.5 depends on Stage 2, Stage 2.5, Show Glossary, and QA engine/model/thinking.
    public static func computeFingerprints(inputs: StageCacheInputs) -> StageFingerprintSet {
        let locale = Locale(identifier: "en_US_POSIX")
        let zonesHash = ShowPresetFingerprint.zonesHash(
            bottomZone: inputs.preset.bottomZone,
            hasTopZone: inputs.preset.hasTopZone,
            topZone: inputs.preset.topZone,
            exclusionMasks: inputs.preset.exclusionMasks
        )
        let glossaryHash = ShowPresetFingerprint.glossaryHash(entries: inputs.preset.glossaryEntries)
        let canonicalLang = ISO639Language.canonical(inputs.preset.sourceLanguage) ?? inputs.preset.sourceLanguage.lowercased()
        let sortedSamples = inputs.preset.styleSampleFilenames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted()
            .joined(separator: ",")

        let e = inputs.engines

        // 21r: Include ONLY the explicit Subtitle OCR Language setting (when non-nil / non-auto) in Stage 1's
        // fingerprint; NEVER include Show Glossary or Character Sheet customWords so glossary edits never churn Stage 1.
        var fp1Parts = [
            "v1",
            "src=\(inputs.sourcePath)",
            "dim=\(inputs.videoWidth)x\(inputs.videoHeight)",
            "dur=\(String(format: "%.3f", locale: locale, inputs.durationSeconds))",
            "zones=\(zonesHash)",
            "eng=\(e.stage1Engine.rawValue)",
            "fps=\(String(format: "%.2f", locale: locale, e.stage1ScanFPS))",
            "sim=\(String(format: "%.3f", locale: locale, e.stage1SimilarityThreshold))",
            "autoExpand=\(e.stage1AutoExpandEnabled ? 1 : 0)",
            "margin=\(String(format: "%.4f", locale: locale, e.stage1EdgeClipMargin))",
            "steps=\(e.stage1MaxAutoExpandSteps)",
            "tsSweep=\(e.stage1TypesetSweepEnabled ? 1 : 0)",
            "tsFPS=\(String(format: "%.2f", locale: locale, e.stage1TypesetSweepFPS))",
            "tsFilter=\(e.stage1TypesetScriptFilter.rawValue)",
            "skipOPED=\(inputs.preset.skipOPEDChaptersInOCR ? 1 : 0)",
        ]
        if let ocrLang = inputs.preset.subtitleOCRLanguage, ocrLang != .auto {
            fp1Parts.append("ocrLang=\(ocrLang.rawValue)")
        }
        if let refFP = inputs.foreignReferenceFingerprint, !refFP.isEmpty {
            fp1Parts.append(refFP)
        }
        let fp1 = sha256Hex(fp1Parts.joined(separator: "\n"))

        let hints = e.stage15Engine == .appleSpeechAnalyzer
            ? [e.speechLocale(sourceLanguage: inputs.preset.sourceLanguage, audioLanguageTag: inputs.audioLanguageTag)]
            : e.sttHints(audioLanguageTag: inputs.audioLanguageTag)
        let vocabulary = e.sttVocabulary(preset: inputs.preset, model: e.stage15Model)
        let mossVocabulary = e.stage15EnableMossSecondPass
            ? e.sttVocabulary(preset: inputs.preset, model: ASRModelCapabilities.mossDiarizeRepoID) : []
        let bias = (try? JSONEncoder().encode([hints, vocabulary, mossVocabulary]))?.base64EncodedString() ?? ""
        var fp15Parts = [
            "v3",
            "bias=\(bias)",
            "mode=\(e.geminiTranscribeMode)",
            "diarization=\(e.geminiTranscribeEnableDiarization)",
            "words=\(e.geminiTranscribeEnableWordTimestamps)",
            "reconcileGlossary=\(e.stage15EnableMossSecondPass ? glossaryHash : "")",
            "src=\(inputs.sourcePath)",
            "track=\(inputs.selectedAudioTrackIndex)",
            "lang=\(canonicalLang)",
            "eng=\(e.stage15Engine.rawValue)",
            "srv=\(e.stage15RemoteServerID?.uuidString ?? "")",
            "model=\(e.stage15Model)",
            "gap=\(e.stage15MissingLineThresholdMs)",
            "kotobaPad=\(e.stage15KotobaSilencePadding ? 1 : 0)",
            // 18i: the model for MLX writes other lines than the one that ran on PyTorch before.
            "moss2=\(!e.stage15EnableMossSecondPass ? "0" : e.stage15MossExecutionMode == .localSequential ? "mlx" : "1")",
            "mossExec=\(e.stage15MossExecutionMode.rawValue)",
            "mossSrv=\(e.stage15MossRemoteServerID?.uuidString ?? "")",
            "mossRec=\(e.stage15MossReconciliationMode.rawValue)",
        ]
        // 12-22: default `.off` keeps pre-12-22 Stage 1.5 caches valid; isolated modes never collide.
        if e.stage15VocalIsolationMode != .off {
            fp15Parts.append("vocalIso=\(e.stage15VocalIsolationMode.rawValue)")
        }
        let fp15 = sha256Hex(fp15Parts.joined(separator: "\n"))

        var fp2Parts = [
            "v1",
            "s1=\(fp1)",
            "s15=\(e.stage15Engine == .disabled ? "disabled" : fp15)",
            "samples=\(sortedSamples)",
            "glossary=\(glossaryHash)",
            "eng=\(e.stage2Engine.rawValue)",
            "srv=\(e.stage2RemoteServerID?.uuidString ?? "")",
            "model=\(e.stage2Model)",
            "res=\(e.stage2MediaResolution.rawValue)",
            "think=\(e.stage2GeminiThinkingLevel.rawValue)",
            "batch=\(e.stage2BatchSize)",
            "temp=\(String(format: "%.2f", locale: locale, e.stage2Temperature))",
            "skipBmp=\(e.stage2SkipVLMOnHighConfidenceBitmap ? 1 : 0)",
        ]
        if e.enableStage2Escalation {
            fp2Parts.append("escEng=\(e.stage2EscalationProvider.rawValue)")
            fp2Parts.append("escSrv=\(e.stage2EscalationRemoteServerID?.uuidString ?? "")")
            fp2Parts.append("escModel=\(e.stage2EscalationModel)")
            fp2Parts.append("escMax=\(e.stage2EscalationMaxCues)")
        }
        // 17a: local OCR now reads one enlarged crop per call and returns no text for empty frames. Re-read the
        // text that shared or small images may have garbled, and keep every other Stage 2 cache valid.
        if let version = localOCRVersion(engine: e.stage2Engine, model: e.stage2Model) {
            fp2Parts.append("localOCR=\(version)")
        }
        if e.enableStage2Escalation,
           let version = localOCRVersion(engine: e.stage2EscalationProvider, model: e.stage2EscalationModel) {
            fp2Parts.append("escLocalOCR=\(version)")
        }
        let fp2 = sha256Hex(fp2Parts.joined(separator: "\n"))

        var fp25Parts = [
            "v1",
            "s15=\(fp15)",
            "glossary=\(glossaryHash)",
            "rom=\(e.romanizerEngine.rawValue)",
            "trans=\(e.translatorEngine.rawValue)",
            "srv=\(e.stage25RemoteServerID?.uuidString ?? "")",
            "model=\(e.translatorModel)",
            "batch=\(e.stage25BatchSize)",
            "temp=\(String(format: "%.2f", locale: locale, e.stage25Temperature))",
        ]
        // 12-13: default honorific settings keep pre-12-13 caches valid; any other policy or
        // custom rule re-runs Stage 2.5 so retention follows the preset.
        if let honorifics = honorificsFingerprint(inputs.preset) { fp25Parts.append("honorifics=\(honorifics)") }
        // 18a: models that run on this Mac now think before they answer and sample as their model cards say.
        if e.translatorEngine == .localLLM { fp25Parts.append("localLLM=2") }
        let fp25 = sha256Hex(fp25Parts.joined(separator: "\n"))

        var fp35Parts = [
            "v1",
            "s2=\(fp2)",
            "s25=\(fp25)",
            "glossary=\(glossaryHash)",
            "eng=\(e.stage35Engine.rawValue)",
            "srv=\(e.stage35RemoteServerID?.uuidString ?? "")",
            "model=\(e.stage35Model)",
            "think=\(e.stage35GeminiThinkingLevel.rawValue)",
            "temp=\(String(format: "%.2f", locale: locale, e.stage35Temperature))",
        ]
        if e.stage35Engine == .localLLM { fp35Parts.append("localLLM=2") }
        let fp35 = sha256Hex(fp35Parts.joined(separator: "\n"))

        return StageFingerprintSet(
            stage1: fp1,
            stage15: fp15,
            stage2: fp2,
            stage25: fp25,
            stage35: fp35
        )
    }

    /// Order-independent digest of the Stage 2.5 honorific policy and custom rules, or nil for
    /// the default (`flagMismatches`, no custom rules) so existing Stage 2.5 caches stay valid.
    static func honorificsFingerprint(_ preset: ShowPresetSnapshot) -> String? {
        guard preset.honorificsPolicy != .flagMismatches || !preset.customHonorifics.isEmpty else { return nil }
        let rules = preset.customHonorifics
            .map { "\($0.suffix)\u{1F}\($0.action.rawValue)\u{1F}\($0.replacement)" }
            .sorted()
            .joined(separator: "\n")
        return sha256Hex("policy=\(preset.honorificsPolicy.rawValue)\nrules=\(rules)")
    }

    /// Returns all stages invalidated when re-running starting at `startStage`.
    public static func dependentStages(startingAt startStage: PipelineStage) -> [PipelineStage] {
        switch startStage {
        case .stage1CueDetection:
            return [.stage1CueDetection, .stage2VisionOCR, .stage35TranslationQA]
        case .stage15AudioSTT:
            return [.stage15AudioSTT, .stage2VisionOCR, .stage25Enrichment, .stage35TranslationQA]
        case .stage2VisionOCR:
            return [.stage2VisionOCR, .stage35TranslationQA]
        case .stage25Enrichment:
            return [.stage25Enrichment, .stage35TranslationQA]
        case .stage35TranslationQA:
            return [.stage35TranslationQA]
        }
    }

    // MARK: - Evaluation

    public func evaluateStates(
        jobUID: UUID,
        inputs: StageCacheInputs,
        runningStage: PipelineStage? = nil,
        explicitlyStale: Set<PipelineStage> = []
    ) -> [PipelineStage: StageCacheState] {
        let fingerprints = Self.computeFingerprints(inputs: inputs)
        let manifest = loadManifest(for: jobUID)

        var result: [PipelineStage: StageCacheState] = [:]
        for stage in PipelineStage.allCases {
            if runningStage == stage {
                result[stage] = .running
                continue
            }
            if isStageDisabled(stage, engines: inputs.engines) {
                result[stage] = .disabled
                continue
            }
            guard let record = manifest.record(for: stage) else {
                result[stage] = .pending
                continue
            }
            guard record.relativeArtifactPath == Self.relativeArtifactPath(for: stage),
                  let artifactURL = try? artifact(record.relativeArtifactPath, for: jobUID),
                  FileManager.default.fileExists(atPath: artifactURL.path) else {
                result[stage] = .pending
                continue
            }
            if record.fingerprint == fingerprints[stage] && !explicitlyStale.contains(stage) {
                result[stage] = .cached
            } else {
                result[stage] = .stale
            }
        }
        return result
    }

    private func isStageDisabled(_ stage: PipelineStage, engines: EngineConfiguration) -> Bool {
        switch stage {
        case .stage1CueDetection:
            false
        case .stage15AudioSTT:
            engines.stage15Engine == .disabled
        case .stage2VisionOCR:
            false
        case .stage25Enrichment:
            engines.romanizerEngine == .disabled && engines.translatorEngine == .disabled
        case .stage35TranslationQA:
            engines.stage35Engine == .disabled
        }
    }

    // MARK: - Manifest & Stage Artifacts Persistence

    public func loadManifest(for jobUID: UUID) -> StageCacheManifest {
        let url = manifestURL(for: jobUID)
        guard let data = try? Data(contentsOf: url),
              let manifest = try? makeDecoder().decode(StageCacheManifest.self, from: data)
        else {
            return StageCacheManifest(jobUID: jobUID)
        }
        return manifest
    }

    public func saveManifest(_ manifest: StageCacheManifest) throws {
        let url = try artifact("manifest.json", for: manifest.jobUID, create: true)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try makeEncoder().encode(manifest)
        try data.write(to: url, options: .atomic)
    }

    public func saveStage1Cues(
        _ cues: [CachedStage1Cue],
        fingerprint: String,
        jobUID: UUID
    ) throws {
        let url = try artifact("stage1/cues.json", for: jobUID, create: true)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try makeEncoder().encode(cues)
        try data.write(to: url, options: .atomic)

        var manifest = loadManifest(for: jobUID)
        manifest.setRecord(
            StageCacheRecord(
                stage: .stage1CueDetection,
                fingerprint: fingerprint,
                itemCount: cues.count,
                relativeArtifactPath: Self.relativeArtifactPath(for: .stage1CueDetection)
            )
        )
        try saveManifest(manifest)
    }

    public func loadStage1Cues(jobUID: UUID) -> [CachedStage1Cue]? {
        let url = stage1CuesURL(for: jobUID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? makeDecoder().decode([CachedStage1Cue].self, from: data)
    }

    public func saveStage15STT(
        _ segments: [CachedSTTSegment],
        fingerprint: String,
        jobUID: UUID,
        speakerCentroids: [EpisodeSpeakerCentroid] = [],
        cueSpans: [WorkerSubtitleCueSpan]? = nil
    ) throws {
        let url = try artifact("stage15/stt.json", for: jobUID, create: true)
        try ProjectStorageLayout.checkDirectory(url.deletingLastPathComponent(), create: true)
        var record = StageCacheRecord(
            stage: .stage15AudioSTT, fingerprint: fingerprint, itemCount: segments.count,
            relativeArtifactPath: Self.relativeArtifactPath(for: .stage15AudioSTT)
        )
        // Two reruns with identical settings may finish in the same second.
        record.runID = UUID()
        let data = try makeEncoder().encode(segments)
        try writeCentroids(speakerCentroids, jobUID: jobUID, record: record)
        try writeCueSpans(cueSpans, jobUID: jobUID, runID: record.runID)
        try data.write(to: url, options: .atomic)
        var manifest = loadManifest(for: jobUID)
        manifest.setRecord(record)
        try saveManifest(manifest)
    }

    public func loadStage15STT(jobUID: UUID) -> [CachedSTTSegment]? {
        let url = stage15STTURL(for: jobUID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? makeDecoder().decode([CachedSTTSegment].self, from: data)
    }

    private static let cueSpansPath = "stage15/cue_spans.json"

    /// The cues a transcript was made for. `runID` ties them to it, so an interrupted save never pairs them with another one.
    private struct CueSpanArtifact: Codable {
        let jobUID: UUID
        let runID: UUID?
        let cues: [WorkerSubtitleCueSpan]
    }

    private func writeCueSpans(_ cues: [WorkerSubtitleCueSpan]?, jobUID: UUID, runID: UUID?) throws {
        let url = try artifact(Self.cueSpansPath, for: jobUID, create: true)
        guard let cues else {
            if unlink(url.path) != 0 && errno != ENOENT { throw CocoaError(.fileWriteNoPermission) }
            return
        }
        try makeEncoder().encode(CueSpanArtifact(jobUID: jobUID, runID: runID, cues: cues)).write(to: url, options: .atomic)
    }

    /// Nil for a transcript of the whole audio and for one from before `20n-QA8`.
    public func loadStage15CueSpans(jobUID: UUID) -> [WorkerSubtitleCueSpan]? {
        guard let url = try? artifact(Self.cueSpansPath, for: jobUID), let data = try? Data(contentsOf: url),
              let value = try? makeDecoder().decode(CueSpanArtifact.self, from: data), value.jobUID == jobUID, value.runID != nil,
              value.runID == loadManifest(for: jobUID).record(for: .stage15AudioSTT)?.runID
        else { return nil }
        return value.cues
    }

    package static let centroidByteLimit = 8 * 1024 * 1024
    private static let centroidPath = "stage15/speaker_centroids.json"

    private struct CentroidArtifact: Codable {
        let jobUID: UUID
        let runID: UUID?
        let fingerprint: String?
        let speakers: [EpisodeSpeakerCentroid]
    }

    public func stage15SpeakerCentroidsURL(for jobUID: UUID) -> URL {
        (try? artifact(Self.centroidPath, for: jobUID, limit: Self.centroidByteLimit)) ?? Self.unavailable
    }

    public func saveStage15SpeakerCentroids(_ centroids: [EpisodeSpeakerCentroid], jobUID: UUID) throws {
        try writeCentroids(centroids, jobUID: jobUID, record: loadManifest(for: jobUID).record(for: .stage15AudioSTT))
    }

    private func writeCentroids(_ centroids: [EpisodeSpeakerCentroid], jobUID: UUID, record: StageCacheRecord?) throws {
        let directory = try artifact("stage15", for: jobUID, create: true, directory: true)
        try ProjectStorageLayout.checkDirectory(directory, create: true)
        let url = directory.appending(component: "speaker_centroids.json")
        if centroids.isEmpty {
            if unlink(url.path) != 0 && errno != ENOENT { throw CocoaError(.fileWriteNoPermission) }
            return
        }
        let data = try makeEncoder().encode(CentroidArtifact(
            jobUID: jobUID, runID: record?.runID, fingerprint: record?.fingerprint, speakers: centroids
        ))
        guard data.count <= Self.centroidByteLimit else { throw CocoaError(.fileWriteOutOfSpace) }
        let temp = directory.appending(component: ".\(UUID().uuidString).tmp")
        let fd = open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close(); _ = unlink(temp.path) }
        try handle.write(contentsOf: data)
        try handle.close()
        guard rename(temp.path, url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    public func loadStage15SpeakerCentroids(jobUID: UUID, fingerprint: String? = nil) -> [EpisodeSpeakerCentroid]? {
        let url = stage15SpeakerCentroidsURL(for: jobUID)
        let record = loadManifest(for: jobUID).record(for: .stage15AudioSTT)
        guard fingerprint == nil || (record?.fingerprint == fingerprint && record?.runID != nil),
              let data = try? SafeFiles.read(url, limit: Self.centroidByteLimit),
              let value = try? makeDecoder().decode(CentroidArtifact.self, from: data),
              value.jobUID == jobUID, value.fingerprint == record?.fingerprint, value.runID == record?.runID
        else { return nil }
        return value.speakers
    }

    public func saveStage2OCR(
        _ cues: [CachedStage2Cue],
        fingerprint: String,
        jobUID: UUID,
        tokenUsage: StageTokenUsage? = nil
    ) throws {
        try saveJSONArtifact(
            cues,
            for: .stage2VisionOCR,
            itemCount: cues.count,
            fingerprint: fingerprint,
            jobUID: jobUID,
            tokenUsage: tokenUsage
        )
    }

    public func loadStage2OCR(jobUID: UUID) -> [CachedStage2Cue]? {
        guard let url = try? artifact("stage2/ocr.json", for: jobUID),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? makeDecoder().decode([CachedStage2Cue].self, from: data)
    }

    public func saveStage25Enrichment(
        _ segments: [CachedEnrichedSTTSegment],
        fingerprint: String,
        jobUID: UUID,
        tokenUsage: StageTokenUsage? = nil
    ) throws {
        try saveJSONArtifact(
            segments,
            for: .stage25Enrichment,
            itemCount: segments.count,
            fingerprint: fingerprint,
            jobUID: jobUID,
            tokenUsage: tokenUsage
        )
    }

    public func loadStage25Enrichment(jobUID: UUID) -> [CachedEnrichedSTTSegment]? {
        guard let url = try? artifact("stage25/enrich.json", for: jobUID),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? makeDecoder().decode([CachedEnrichedSTTSegment].self, from: data)
    }

    public func saveStage35QA(
        _ suggestions: [CachedStage35QASuggestion],
        fingerprint: String,
        jobUID: UUID,
        tokenUsage: StageTokenUsage? = nil
    ) throws {
        try saveJSONArtifact(
            suggestions,
            for: .stage35TranslationQA,
            itemCount: suggestions.count,
            fingerprint: fingerprint,
            jobUID: jobUID,
            tokenUsage: tokenUsage
        )
    }

    public func loadStage35QA(jobUID: UUID) -> [CachedStage35QASuggestion]? {
        guard let url = try? artifact("stage35/qa.json", for: jobUID),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? makeDecoder().decode([CachedStage35QASuggestion].self, from: data)
    }

    public func translationRevisionsURL(for jobUID: UUID) -> URL {
        (try? artifact("stage35/revisions.json", for: jobUID)) ?? Self.unavailable
    }

    public func saveTranslationRevisions(
        _ revisions: [TranslationRevisionEntry],
        jobUID: UUID
    ) throws {
        let url = try artifact("stage35/revisions.json", for: jobUID, create: true)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try makeEncoder().encode(revisions)
        try data.write(to: url, options: .atomic)
    }

    public func loadTranslationRevisions(jobUID: UUID) -> [TranslationRevisionEntry] {
        let url = translationRevisionsURL(for: jobUID)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? makeDecoder().decode([TranslationRevisionEntry].self, from: data)
        else { return [] }
        return decoded
    }

    /// Writes a generic JSON artifact for Stage 2, Stage 2.5, or Stage 3.5 and records its fingerprint and optional token usage.
    public func saveJSONArtifact<T: Encodable>(
        _ value: T,
        for stage: PipelineStage,
        itemCount: Int,
        fingerprint: String,
        jobUID: UUID,
        tokenUsage: StageTokenUsage? = nil
    ) throws {
        let relPath = Self.relativeArtifactPath(for: stage)
        let url = try artifact(relPath, for: jobUID, create: true)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try makeEncoder().encode(value)
        try data.write(to: url, options: .atomic)

        var manifest = loadManifest(for: jobUID)
        manifest.setRecord(
            StageCacheRecord(
                stage: stage,
                fingerprint: fingerprint,
                itemCount: itemCount,
                relativeArtifactPath: relPath,
                tokenUsage: tokenUsage?.isEmpty == true ? nil : tokenUsage
            )
        )
        try saveManifest(manifest)
    }

    /// Invalidates `startStage` and all downstream dependent stages in the job's manifest so the
    /// next extraction run recomputes them cleanly while preserving independent upstream stages.
    @discardableResult
    public func invalidateFrom(_ startStage: PipelineStage, jobUID: UUID) throws -> [PipelineStage] {
        let affected = Self.dependentStages(startingAt: startStage)
        var manifest = loadManifest(for: jobUID)
        for stage in affected {
            manifest.removeRecord(for: stage)
        }
        try saveManifest(manifest)
        return affected
    }

    /// Whether Stage 1.5 or Stage 2.5 left anything for this episode.
    public func hasSTTResults(for jobUID: UUID) -> Bool {
        let manifest = loadManifest(for: jobUID)
        return Self.sttStages.contains { manifest.record(for: $0) != nil }
            || FileManager.default.fileExists(atPath: stage15STTURL(for: jobUID).path)
    }

    /// Removes the episode's transcript, enrichment, extracted audio and speaker data. Every other
    /// stage keeps its artifacts and records.
    public func clearSTTResults(for jobUID: UUID) throws {
        let fm = FileManager.default
        for name in ["stage15", "stage25"] {
            let folder = try artifact(name, for: jobUID, directory: true)
            guard fm.fileExists(atPath: folder.path) else { continue }
            try fm.removeItem(at: folder)
        }
        var manifest = loadManifest(for: jobUID)
        guard Self.sttStages.contains(where: { manifest.record(for: $0) != nil }) else { return }
        for stage in Self.sttStages { manifest.removeRecord(for: stage) }
        try saveManifest(manifest)
    }

    private static let sttStages: [PipelineStage] = [.stage15AudioSTT, .stage25Enrichment]

    public func clearJobCache(jobUID: UUID) {
        try? storage.clearCache(for: jobUID)
    }

    public func clearAllJobCaches() {
        for root in [jobsDirectory, storage.legacyJobs] {
            guard (try? ProjectStorageLayout.checkDirectory(root)) == true,
                  let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { continue }
            for name in names {
                if Task.isCancelled { return }
                if let id = UUID(uuidString: name) { clearJobCache(jobUID: id) }
            }
        }
        try? storage.clearPacketIndexCache()
        clearKaraokePreviews()
    }

    /// 19g: they belong to no job, so every way to clear a cache clears them.
    public func clearKaraokePreviews() { try? storage.clearKaraokePreviewCache() }

    public func deleteJob(jobUID: UUID) throws {
        try storage.deleteProject(jobUID)
    }

    // MARK: - M7 Part B.6 Relaunch-Safe Batch Queue Recovery

    /// Persisted ordered batch queue snapshot written to `jobs/batch_queue_state.json`.
    public struct PersistedBatchQueueState: Equatable, Codable, Sendable {
        public var orderedJobUIDs: [UUID]
        public var currentIndex: Int
        public var totalCount: Int
        public var completedCount: Int
        public var failedCount: Int
        public var wasRunningOrPaused: Bool
        public var pauseReason: String
        public var savedAt: Date

        public init(
            orderedJobUIDs: [UUID],
            currentIndex: Int,
            totalCount: Int,
            completedCount: Int,
            failedCount: Int,
            wasRunningOrPaused: Bool,
            pauseReason: String = "",
            savedAt: Date = .now
        ) {
            self.orderedJobUIDs = orderedJobUIDs
            self.currentIndex = currentIndex
            self.totalCount = totalCount
            self.completedCount = completedCount
            self.failedCount = failedCount
            self.wasRunningOrPaused = wasRunningOrPaused
            self.pauseReason = pauseReason
            self.savedAt = savedAt
        }
    }

    public var batchQueueStateURL: URL {
        let file = storage.legacyJobs.appending(component: "batch_queue_state.json", directoryHint: .notDirectory)
        guard (try? ProjectStorageLayout.checkDirectory(storage.legacyJobs)) != nil,
              SafeFiles.regular(file, limit: Int.max, allowMissing: true) else { return Self.unavailable }
        return file
    }

    public func saveBatchQueueState(_ state: PersistedBatchQueueState) throws {
        try ProjectStorageLayout.checkDirectory(storage.legacyJobs, create: true)
        let data = try makeEncoder().encode(state)
        try data.write(to: batchQueueStateURL, options: .atomic)
    }

    public func loadBatchQueueState() -> PersistedBatchQueueState? {
        guard let data = try? Data(contentsOf: batchQueueStateURL),
              let state = try? makeDecoder().decode(PersistedBatchQueueState.self, from: data)
        else { return nil }
        return state
    }

    public func clearBatchQueueState() {
        try? FileManager.default.removeItem(at: batchQueueStateURL)
    }

    // MARK: - M7 Part B.2 Job Cache Storage Manager

    /// Total bytes occupied on disk inside `Cache/<jobID>/`.
    public func jobCacheSizeBytes(for jobUID: UUID) -> Int64 {
        if let measuredUsage, measuredUsage.jobUID == jobUID { return measuredUsage.bytes }
        return directorySizeBytes(at: jobDirectory(for: jobUID))
    }

    /// Total bytes occupied across all jobs under `Cache/`.
    public func totalJobsCacheSizeBytes() -> Int64 {
        guard (try? ProjectStorageLayout.checkDirectory(jobsDirectory)) == true else { return 0 }
        return directorySizeBytes(at: jobsDirectory)
    }

    /// Deletes heavy media/image intermediate files (`stage15/audio.wav`, `stage15/vocal_isolated/`,
    /// `shootout/`, `stage1/crops/*.png`, `stage2/sheets/*.png`, `stage1/extracted.sup`,
    /// `stage1/extracted_vobsub.mkv`) for `jobUID` while strictly preserving `manifest.json`,
    /// structured JSON caches, and final subtitles.
    /// Returns the number of bytes reclaimed.
    @discardableResult
    public func purgeHeavyCache(for jobUID: UUID) -> Int64 {
        guard let dir = try? storage.stageDirectory(for: jobUID, create: false),
              (try? ProjectStorageLayout.checkDirectory(dir)) == true else { return 0 }
        let shootoutDir = (try? storage.shootoutCacheDirectory(for: jobUID, create: false))
            ?? dir.appending(path: "shootout", directoryHint: .isDirectory)
        let heavyTargets: [URL] = [
            stage15AudioURL(for: jobUID, prepareForWrite: false),
            stage15VocalIsolatedDirectory(for: jobUID, create: false),
            shootoutDir,
            dir.appending(path: "stage1", directoryHint: .isDirectory).appending(path: "crops", directoryHint: .isDirectory),
            dir.appending(path: "stage2", directoryHint: .isDirectory).appending(path: "sheets", directoryHint: .isDirectory),
            dir.appending(path: "stage1", directoryHint: .isDirectory).appending(path: "extracted.sup", directoryHint: .notDirectory),
            dir.appending(path: "stage1", directoryHint: .isDirectory).appending(path: "extracted_vobsub.mkv", directoryHint: .notDirectory),
        ]
        var freed: Int64 = 0
        let fm = FileManager.default
        for target in heavyTargets where target != Self.unavailable && fm.fileExists(atPath: target.path) {
            guard !Task.isCancelled else { break }
            guard (try? ProjectStorageLayout.checkDirectory(target.deletingLastPathComponent())) == true,
                  (try? target.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false else { continue }
            freed += directorySizeBytes(at: target)
            guard !Task.isCancelled else { break }
            try? fm.removeItem(at: target)
        }
        return freed
    }

    /// Purges heavy intermediate cache files across every job directory under `Cache/`, returning bytes freed.
    @discardableResult
    public func purgeAllHeavyCaches() -> Int64 {
        let fm = FileManager.default
        guard (try? ProjectStorageLayout.checkDirectory(jobsDirectory)) == true,
              let entries = try? fm.contentsOfDirectory(
            at: jobsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var totalFreed: Int64 = 0
        for entry in entries {
            if Task.isCancelled { break }
            if let uid = UUID(uuidString: entry.lastPathComponent),
               let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
               values.isDirectory == true, values.isSymbolicLink == false {
                totalFreed += purgeHeavyCache(for: uid)
            }
        }
        if !Task.isCancelled, (try? ProjectStorageLayout.checkDirectory(storage.packetIndexCacheRoot)) == true {
            totalFreed += directorySizeBytes(at: storage.packetIndexCacheRoot)
            try? storage.clearPacketIndexCache()
        }
        if !Task.isCancelled, (try? ProjectStorageLayout.checkDirectory(storage.karaokePreviewCacheRoot)) == true {
            totalFreed += directorySizeBytes(at: storage.karaokePreviewCacheRoot)
            clearKaraokePreviews()
        }
        return totalFreed
    }

    private func directorySizeBytes(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }
        var sum: Int64 = 0
        for case let fileURL as URL in enumerator {
            if Task.isCancelled { break }
            if let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
               values.isRegularFile == true,
               let size = values.fileSize
            {
                sum += Int64(size)
            }
        }
        return sum
    }

    private func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    private static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
