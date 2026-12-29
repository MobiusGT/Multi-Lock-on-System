import Foundation

// MARK: - 19d Worker commands of 1.3.0

// `align_karaoke_syllables` finds when each syllable of one line is sung. The handler comes with 19a-2; this file is the contract for
// it. The request is one NDJSON line with the payload under `alignKaraokeSyllables`:
//
//     {"protocolVersion":1,"requestID":"…","command":"align_karaoke_syllables","alignKaraokeSyllables":
//      {"audioPath":"/…/audio.wav","startMs":61200,"endMs":64800,"text":"kimi no koe","syllables":["ki","mi","no","ko","e"],
//       "model":"mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32","language":"ja"}}
//
// The answer is a `result` event with the same `requestID` and `command` and the payload under `karaokeSyllablesResult`:
//
//     {"model":"…","syllables":[{"index":0,"text":"ki","startSeconds":61.31,"endSeconds":61.52,"confidence":0.93},…],"warnings":[]}
//
// Times count from the start of the audio file. A span can have `startCs` and `endCs` instead. There is one span for every syllable
// of the request, in the same order. A syllable that was not found repeats the end of the last one with a confidence of 0.
//
// 19d-3b: the steps of the Karaoke Pipeline. All of them are optional. Without them the request is the one of 19d: the raw mix, and
// the syllables as they come:
//
//     "vocalIsolationModel":"mlx-community/mel-roformer-kim-vocal-2-mlx"   the voice is taken out of the song first
//     "dereverbModel":"mobiusNT/dereverb-bs-roformer-mlx"                  the echo is taken off that voice
//     "splitMorae":true                                                    the syllables are morae. false: whole words of Romaji
//     "compareRawAndDry":true                                              both sounds are aligned, and the surer one is the answer
//     "vocalCacheDir":"/…/Cache/<id>/stage15/vocal_isolated"               where the voice of the whole audio file is kept
//
// The voice is one WAV with the times of the audio file. Its name is the last part of the names of its models, as
// `KaraokePipelineConfiguration.dryStemFileName` has it: `mel-roformer-kim-vocal-2-mlx+dereverb-bs-roformer-mlx.wav`. The app sends no
// folder for a sound that is only one line long.

/// A forced aligner that runs on this Mac.
public enum KaraokeAlignerModel: String, CaseIterable, Codable, Identifiable, Sendable {
    /// Japanese singing, aligned by its Romaji. Kana and kanji are romanized in the worker first.
    case mmsKaraokeJapanese = "mobiusNT/mms-300m-ForcedAligner-karaoke-ja-Latn-MLX-fp32"
    /// Speech and singing in many languages, in their own scripts.
    case qwen3 = "mlx-community/Qwen3-ForcedAligner-0.6B-bf16"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mmsKaraokeJapanese: "MMS 300M Karaoke (Japanese)"
        case .qwen3: "Qwen3 ForcedAligner 0.6B"
        }
    }

    /// Compact label used in per-line retry menus (e.g., "Retry with Qwen3 ForcedAligner").
    public var retryLabel: String {
        switch self {
        case .mmsKaraokeJapanese: "MMS 300M Karaoke"
        case .qwen3: "Qwen3 ForcedAligner"
        }
    }

    /// The other installed-or-installable aligner offered in one-off per-line retries.
    public var alternate: Self {
        switch self {
        case .mmsKaraokeJapanese: .qwen3
        case .qwen3: .mmsKaraokeJapanese
        }
    }

    /// - Parameter language: Of the song, as in `ja` or `jpn`. Nil or `"auto"` goes by the text alone.
    public static func recommended(for text: String, language: String? = nil) -> Self {
        guard permitsJapanese(language) else { return .qwen3 }
        let isJapaneseScript = text.unicodeScalars.contains {
            (0x3040...0x30FF).contains($0.value) || (0x3400...0x9FFF).contains($0.value)
        }
        return isJapaneseScript || KaraokeCueImport.isRomaji(text) ? .mmsKaraokeJapanese : .qwen3
    }

    static func permitsJapanese(_ language: String?) -> Bool {
        let rawLang = language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let isAutoOrEmpty = rawLang.isEmpty || rawLang == "auto" || rawLang == "und"
        let code = isAutoOrEmpty ? "" : AudioTrackExtractor.whisperLanguageCode(for: rawLang).lowercased()
        return code.isEmpty || code == "ja"
    }
}

/// Times are local to the cut. A different cut or model can share the same worker.
public struct WorkerKaraokeAlignmentLine: Codable, Equatable, Sendable {
    public var id: String
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var syllables: [String]
    public var audioPath: String?
    public var vocalCacheDir: String?
    public var model: String?
    /// 22e (S-197): who sings the line. The lanes of a whole song are aligned one by one, so two singers may overlap. Nil is not written.
    public var lane: String?

    public init(id: String, startMs: Int, endMs: Int, text: String, syllables: [String]) {
        self.id = id
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.syllables = syllables.map(WorkerAlignKaraokeSyllablesPayload.sung)
    }
}

public struct WorkerAlignKaraokeSyllablesPayload: Codable, Equatable, Sendable {
    public var audioPath: String
    /// Where the line is in the audio file.
    public var startMs: Int
    public var endMs: Int
    public var text: String
    /// What to find, without the spaces and punctuation around it.
    public var syllables: [String]
    public var model: String
    /// Of the song. Nil lets the model decide.
    public var language: String?
    // 19d-3b: see `KaraokePipelineConfiguration`. Nil is not written, so a request without these steps is the one of 19d.
    public var vocalIsolationModel: String?
    public var dereverbModel: String?
    public var splitMorae: Bool?
    public var compareRawAndDry: Bool?
    public var vocalCacheDir: String?

    public init(
        audioPath: String, startMs: Int, endMs: Int, text: String, syllables: [String]? = nil, model: KaraokeAlignerModel,
        language: String? = nil
    ) {
        self.audioPath = audioPath
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.syllables = (syllables ?? KaraokeSyllabifier.split(text)).map(Self.sung)
        self.model = model.rawValue
        self.language = language
    }

    /// When present, these replace the single line. Each progress event carries one result by ID.
    public var lines: [WorkerKaraokeAlignmentLine]?
    /// 21q: When true with `lines`, join all lines' syllables in sequence across `[songStartMs, songEndMs]`
    /// (falling back to full clip bounds if unset) in one global MMS CTC pass to derive per-line bounds
    /// and syllable spans for unlinked pasted lyrics. Omitted/false preserves `21p` per-line alignment.
    public var wholeSong: Bool?
    public var songStartMs: Int?
    public var songEndMs: Int?
    /// 22d (S-196): Looks in the sound for the end of the last note of each line. Nil is not written, so the request stays as it was.
    public var detectHeldNotes: Bool?
    public var kugiriRefinerModel: String?
    /// 22d (S-196): After the raw mix, aligns only weak lines again on their voice alone, which this MLX separator takes out.
    public var retryWeakLinesOnVocals: Bool?
    public var retryVocalIsolationModel: String?

    fileprivate static func sung(_ syllable: String) -> String {
        syllable.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'’"))))
    }
}

/// When one syllable is sung, in seconds from the start of the audio file.
public struct WorkerKaraokeSyllableSpan: Codable, Equatable, Sendable {
    public var index: Int?
    public var text: String
    public var startSeconds: Double
    public var endSeconds: Double
    /// `0...1`, or nil from a model without one.
    public var confidence: Double?

    public var rawStartSeconds: Double?
    public var rawEndSeconds: Double?
    public var boundaryClamped: String?

    public init(
        index: Int? = nil, text: String, startSeconds: Double, endSeconds: Double, confidence: Double? = nil,
        rawStartSeconds: Double? = nil, rawEndSeconds: Double? = nil, boundaryClamped: String? = nil
    ) {
        self.rawStartSeconds = rawStartSeconds
        self.rawEndSeconds = rawEndSeconds
        self.boundaryClamped = boundaryClamped
        (self.index, self.text, self.confidence) = (index, text, confidence)
        (self.startSeconds, self.endSeconds) = (startSeconds, endSeconds)
    }

    private enum CodingKeys: String, CodingKey {
        case index, text, startSeconds, endSeconds, startCs, endCs, confidence
        case rawStartSeconds, rawEndSeconds, boundaryClamped
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func time(_ seconds: CodingKeys, _ centiseconds: CodingKeys) throws -> Double {
            if let value = try c.decodeIfPresent(Double.self, forKey: seconds) { return value }
            return try c.decode(Double.self, forKey: centiseconds) / 100
        }
        self.init(
            index: try c.decodeIfPresent(Int.self, forKey: .index), text: try c.decodeIfPresent(String.self, forKey: .text) ?? "",
            startSeconds: try time(.startSeconds, .startCs), endSeconds: try time(.endSeconds, .endCs),
            confidence: try c.decodeIfPresent(Double.self, forKey: .confidence),
            rawStartSeconds: try c.decodeIfPresent(Double.self, forKey: .rawStartSeconds),
            rawEndSeconds: try c.decodeIfPresent(Double.self, forKey: .rawEndSeconds),
            boundaryClamped: try c.decodeIfPresent(String.self, forKey: .boundaryClamped)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(index, forKey: .index)
        try c.encode(text, forKey: .text)
        try c.encode(startSeconds, forKey: .startSeconds)
        try c.encode(endSeconds, forKey: .endSeconds)
        try c.encodeIfPresent(confidence, forKey: .confidence)
        try c.encodeIfPresent(rawStartSeconds, forKey: .rawStartSeconds)
        try c.encodeIfPresent(rawEndSeconds, forKey: .rawEndSeconds)
        try c.encodeIfPresent(boundaryClamped, forKey: .boundaryClamped)
    }

    public var startCs: Int { Self.centiseconds(startSeconds) }
    public var endCs: Int { Self.centiseconds(endSeconds) }

    private static func centiseconds(_ seconds: Double) -> Int {
        seconds.isFinite ? Int((min(max(0, seconds), 360_000) * 100).rounded()) : 0
    }
}

public struct WorkerAlignKaraokeSyllablesResult: Codable, Equatable, Sendable {
    public var model: String
    public var syllables: [WorkerKaraokeSyllableSpan]
    public var warnings: [String]?
    /// `"raw"` or `"dry"`, returned by `19o` when aligning raw mix or isolated dry vocals.
    public var selectedSource: String?
    public var refinedByKugiri: Bool?
    public var rawConfidence: Double?
    public var dryConfidence: Double?
    public var dryStemPath: String?
    /// A batch streams one of these per line before the terminal result.
    public var id: String?
    public var error: String?
    /// 21q: Derived non-overlapping line bounds (ms in the cut/audio timebase) returned by `wholeSong` mode.
    public var startMs: Int?
    public var endMs: Int?

    public init(
        model: String,
        syllables: [WorkerKaraokeSyllableSpan],
        warnings: [String]? = nil,
        selectedSource: String? = nil,
        rawConfidence: Double? = nil,
        dryConfidence: Double? = nil,
        dryStemPath: String? = nil,
        startMs: Int? = nil,
        endMs: Int? = nil,
        refinedByKugiri: Bool? = nil
    ) {
        (self.model, self.syllables, self.warnings) = (model, syllables, warnings)
        self.refinedByKugiri = refinedByKugiri
        self.selectedSource = selectedSource
        self.rawConfidence = rawConfidence
        self.dryConfidence = dryConfidence
        self.dryStemPath = dryStemPath
        self.startMs = startMs
        self.endMs = endMs
    }

    /// The mean of the syllables that have one.
    public var confidence: Double? {
        let known = syllables.compactMap(\.confidence).filter(\.isFinite)
        return known.isEmpty ? nil : known.reduce(0, +) / Double(known.count)
    }

    /// How long each syllable is on, in hundredths of a second, and how long the line waits for the first one. A pause after a
    /// syllable counts as part of it, so the next one starts when it is sung.
    ///
    /// Rejects silent uniform-fallback or all-zero-confidence degenerate responses rather than presenting fake timings as aligned.
    ///
    /// - Parameters:
    ///   - count: How many syllables were asked for.
    ///   - startMs: Of the line, in the time of the audio file.
    public func timing(of count: Int, startMs: Int, endMs: Int) throws -> (leadCs: Int, durations: [Int]) {
        guard count > 0, syllables.count == count, syllables.enumerated().allSatisfy({ $1.index == nil || $1.index == $0 }) else {
            throw KaraokeSyllableAlignmentError.unusable("The aligner returned \(syllables.count) of \(count) syllables.")
        }
        if let fallbackWarning = warnings?.first(where: {
            $0.localizedCaseInsensitiveContains("uniformly")
                || $0.localizedCaseInsensitiveContains("uniform fallback")
                || $0.localizedCaseInsensitiveContains("alignment failed")
        }) {
            throw KaraokeSyllableAlignmentError.unusable(fallbackWarning)
        }
        let ratedSpans = syllables.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let explicitConfidences = ratedSpans.compactMap(\.confidence).filter(\.isFinite)
        if !explicitConfidences.isEmpty, explicitConfidences.count == ratedSpans.count, explicitConfidences.allSatisfy({ $0 <= 0.0 }) {
            throw KaraokeSyllableAlignmentError.unusable("The forced aligner returned zero-confidence timings for every syllable.")
        }
        let first = max(0, startMs) / 10, last = max(first, endMs / 10)
        var starts: [Int] = []
        // A syllable never starts before the one before it, or outside of the line.
        for span in syllables { starts.append(min(last, max(starts.last ?? first, span.startCs))) }
        let end = min(last, max(starts[count - 1], syllables[count - 1].endCs))
        guard end > starts[0] else { throw KaraokeSyllableAlignmentError.unusable("The aligner found none of the syllables in this line.") }
        return (starts[0] - first, starts.indices.map { ($0 + 1 < count ? starts[$0 + 1] : end) - starts[$0] })
    }
}

/// 20n-QA5 (S-161): Single source of truth for rejecting weak forced alignments before marking a karaoke line as Aligned.
/// - `minimumMeanConfidence`: Mean confidence across rated sung syllables must reach at least 0.25.
///   MMS-300M CTC and Qwen3 softmax alignments on real singing typically average 0.35–0.90 and fall
///   below 0.25 on instrumental-only slices or mismatched lyrics.
/// - `maximumZeroLengthFraction`: At most 20% of sung syllables may have zero length (`<= 0 cs` or
///   `endSeconds <= startSeconds`), matching the worker's 80% non-degenerate span rule.
public enum KaraokeAlignmentQualityPolicy: Sendable {
    public static let minimumMeanConfidence: Double = 0.25
    public static let maximumZeroLengthFraction: Double = 0.20

    /// Returns a plain-English rejection reason when an alignment fails quality thresholds, or `nil` when acceptable.
    public static func rejectionReason(
        for result: WorkerAlignKaraokeSyllablesResult,
        durations: [Int]
    ) -> String? {
        let ratedIndices = result.syllables.indices.filter {
            !result.syllables[$0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !ratedIndices.isEmpty else { return nil }

        let confidences = ratedIndices.compactMap { result.syllables[$0].confidence }.filter(\.isFinite)
        if !confidences.isEmpty {
            let mean = confidences.reduce(0, +) / Double(confidences.count)
            if mean < minimumMeanConfidence {
                let pct = Int((mean * 100).rounded())
                let floorPct = Int((minimumMeanConfidence * 100).rounded())
                return "mean alignment confidence was too low (\(pct)% < \(floorPct)%)"
            }
        }

        let zeroCount = ratedIndices.count { idx in
            let span = result.syllables[idx]
            let dur = durations.indices.contains(idx) ? durations[idx] : 0
            return dur <= 0 || span.endSeconds <= span.startSeconds
        }
        let zeroFraction = Double(zeroCount) / Double(ratedIndices.count)
        if zeroFraction > maximumZeroLengthFraction {
            return "\(zeroCount) of \(ratedIndices.count) syllables collapsed to zero duration"
        }
        return nil
    }
}

public enum KaraokeSyllableAlignmentError: Error, LocalizedError, Equatable, Sendable {
    /// The worker of this version does not know the command yet.
    case notInstalled
    case unusable(String)
    /// The aligner returned spans that failed `KaraokeAlignmentQualityPolicy` (low confidence or zero-length syllables).
    case weakAlignment(String)

    public var errorDescription: String? {
        switch self {
        case .notInstalled: "Syllable alignment is not installed yet. It comes with a later update of the Python worker."
        case .unusable(let reason), .weakAlignment(let reason): reason
        }
    }
}

extension WorkerRequest {
    public static func alignKaraokeSyllables(
        _ payload: WorkerAlignKaraokeSyllablesPayload, requestID: String = UUID().uuidString
    ) -> WorkerRequest {
        var request = WorkerRequest(requestID: requestID, command: .alignKaraokeSyllables)
        request.alignKaraokeSyllables = payload
        return request
    }

    public static func vocalIsolationShootout(
        _ payload: WorkerVocalIsolationShootoutPayload, requestID: String = UUID().uuidString
    ) -> WorkerRequest {
        var request = WorkerRequest(requestID: requestID, command: .vocalIsolationShootout)
        request.vocalIsolationShootout = payload
        return request
    }
}

// MARK: - 19o/19p Vocal Isolation 30-Second Shootout Contract

/// One candidate separator (optionally paired with a stage-2 de-reverb model or pre-cached
/// Swift Core ML `SubRoformer.wav`) sent to `vocal_isolation_shootout`.
public struct WorkerVocalShootoutModelSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var model: String
    public var dereverbModel: String?
    public var cachedDryWavPath: String?

    public init(
        id: String,
        label: String,
        model: String,
        dereverbModel: String? = nil,
        cachedDryWavPath: String? = nil
    ) {
        self.id = id
        self.label = label
        self.model = model
        self.dereverbModel = dereverbModel
        self.cachedDryWavPath = cachedDryWavPath
    }
}

/// Request payload under `vocalIsolationShootout` for `command == "vocal_isolation_shootout"`.
public struct WorkerVocalIsolationShootoutPayload: Codable, Equatable, Sendable {
    public var audioPath: String
    public var startMs: Int
    public var endMs: Int?
    public var durationMs: Int?
    public var models: [WorkerVocalShootoutModelSpec]
    public var outputDir: String?
    public var vocalCacheDir: String?
    public var chunkSize: Int?
    public var numOverlap: Int?

    public init(
        audioPath: String,
        startMs: Int = 0,
        endMs: Int? = nil,
        durationMs: Int? = 30_000,
        models: [WorkerVocalShootoutModelSpec],
        outputDir: String? = nil,
        vocalCacheDir: String? = nil,
        chunkSize: Int? = nil,
        numOverlap: Int? = nil
    ) {
        self.audioPath = audioPath
        self.startMs = max(0, startMs)
        self.endMs = endMs
        self.durationMs = durationMs.map { max(1_000, min(60_000, $0)) }
        self.models = models
        self.outputDir = outputDir
        self.vocalCacheDir = vocalCacheDir
        self.chunkSize = chunkSize
        self.numOverlap = numOverlap
    }
}

/// One benchmarked model entry inside `vocalIsolationShootoutResult.entries`.
public struct WorkerVocalShootoutEntry: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var label: String
    public var model: String
    public var dereverbModel: String?
    public var status: String
    public var dryClipPath: String?
    public var elapsedSeconds: Double
    public var peakRssBytes: Int64
    public var peakMetalBytes: Int64
    public var rawRms: Double?
    public var dryRms: Double?
    public var residualRms: Double?
    public var rawRmsDb: Double?
    public var dryRmsDb: Double?
    public var residualRmsDb: Double?
    public var dryToResidualSnrDb: Double?
    public var vocalRetentionRatio: Double?
    public var clippingSampleCount: Int?
    public var usedSubRoformerCache: Bool
    public var memoryReleased: Bool
    public var warnings: [String]
    public var error: String?

    public var isOK: Bool { status == "ok" }

    public init(
        id: String,
        label: String,
        model: String,
        dereverbModel: String? = nil,
        status: String = "ok",
        dryClipPath: String? = nil,
        elapsedSeconds: Double = 0,
        peakRssBytes: Int64 = 0,
        peakMetalBytes: Int64 = 0,
        rawRms: Double? = nil,
        dryRms: Double? = nil,
        residualRms: Double? = nil,
        rawRmsDb: Double? = nil,
        dryRmsDb: Double? = nil,
        residualRmsDb: Double? = nil,
        dryToResidualSnrDb: Double? = nil,
        vocalRetentionRatio: Double? = nil,
        clippingSampleCount: Int? = nil,
        usedSubRoformerCache: Bool = false,
        memoryReleased: Bool = false,
        warnings: [String] = [],
        error: String? = nil
    ) {
        self.id = id
        self.label = label
        self.model = model
        self.dereverbModel = dereverbModel
        self.status = status
        self.dryClipPath = dryClipPath
        self.elapsedSeconds = elapsedSeconds
        self.peakRssBytes = peakRssBytes
        self.peakMetalBytes = peakMetalBytes
        self.rawRms = rawRms
        self.dryRms = dryRms
        self.residualRms = residualRms
        self.rawRmsDb = rawRmsDb
        self.dryRmsDb = dryRmsDb
        self.residualRmsDb = residualRmsDb
        self.dryToResidualSnrDb = dryToResidualSnrDb
        self.vocalRetentionRatio = vocalRetentionRatio
        self.clippingSampleCount = clippingSampleCount
        self.usedSubRoformerCache = usedSubRoformerCache
        self.memoryReleased = memoryReleased
        self.warnings = warnings
        self.error = error
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        label = try c.decodeIfPresent(String.self, forKey: .label) ?? id
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        dereverbModel = try c.decodeIfPresent(String.self, forKey: .dereverbModel)
        status = try c.decodeIfPresent(String.self, forKey: .status) ?? "error"
        dryClipPath = try c.decodeIfPresent(String.self, forKey: .dryClipPath)
        elapsedSeconds = try c.decodeIfPresent(Double.self, forKey: .elapsedSeconds) ?? 0
        peakRssBytes = try c.decodeIfPresent(Int64.self, forKey: .peakRssBytes) ?? 0
        peakMetalBytes = try c.decodeIfPresent(Int64.self, forKey: .peakMetalBytes) ?? 0
        rawRms = try c.decodeIfPresent(Double.self, forKey: .rawRms)
        dryRms = try c.decodeIfPresent(Double.self, forKey: .dryRms)
        residualRms = try c.decodeIfPresent(Double.self, forKey: .residualRms)
        rawRmsDb = try c.decodeIfPresent(Double.self, forKey: .rawRmsDb)
        dryRmsDb = try c.decodeIfPresent(Double.self, forKey: .dryRmsDb)
        residualRmsDb = try c.decodeIfPresent(Double.self, forKey: .residualRmsDb)
        dryToResidualSnrDb = try c.decodeIfPresent(Double.self, forKey: .dryToResidualSnrDb)
        vocalRetentionRatio = try c.decodeIfPresent(Double.self, forKey: .vocalRetentionRatio)
        clippingSampleCount = try c.decodeIfPresent(Int.self, forKey: .clippingSampleCount)
        usedSubRoformerCache = try c.decodeIfPresent(Bool.self, forKey: .usedSubRoformerCache) ?? false
        memoryReleased = try c.decodeIfPresent(Bool.self, forKey: .memoryReleased) ?? false
        warnings = try c.decodeIfPresent([String].self, forKey: .warnings) ?? []
        error = try c.decodeIfPresent(String.self, forKey: .error)
    }
}

/// Terminal result under `vocalIsolationShootoutResult`.
public struct WorkerVocalIsolationShootoutResult: Codable, Equatable, Sendable {
    public var rawClipPath: String
    public var windowStartMs: Int
    public var windowEndMs: Int
    public var durationSeconds: Double
    public var sampleRate: Int
    public var entries: [WorkerVocalShootoutEntry]

    public init(
        rawClipPath: String,
        windowStartMs: Int,
        windowEndMs: Int,
        durationSeconds: Double,
        sampleRate: Int = 44_100,
        entries: [WorkerVocalShootoutEntry]
    ) {
        self.rawClipPath = rawClipPath
        self.windowStartMs = windowStartMs
        self.windowEndMs = windowEndMs
        self.durationSeconds = durationSeconds
        self.sampleRate = sampleRate
        self.entries = entries
    }
}

public enum VocalIsolationShootoutError: Error, LocalizedError, Equatable, Sendable {
    case notInstalled
    case missingResult

    public var errorDescription: String? {
        switch self {
        case .notInstalled:
            "Vocal separation shootout is not available in the installed Python worker. Sync the worker in Settings > Dependencies."
        case .missingResult:
            "The worker finished without returning vocal separation shootout metrics."
        }
    }
}

// MARK: - 19o/19p Canonical MOSS `[Sxx]` Speaker Tag Formatting

/// Mirrors `worker/safety.py`'s `normalize_speaker_label` and `format_moss_speaker_tag`
/// so Swift-side prompts, payloads, and UI badges stay byte-consistent with the worker.
public enum MOSSSpeakerTagFormatter: Sendable {
    /// Normalizes `[[S01]]`, `[S01]`, `S01` -> `S01` while preserving custom character names.
    public static func normalize(_ raw: String?) -> String {
        guard let raw else { return "" }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let unbracketed = trimmed.replacingOccurrences(
            of: #"\[+(S\d{1,8})\]+"#,
            with: "$1",
            options: .regularExpression
        )
        return unbracketed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Formats MOSS diarization speaker IDs (`S01`) as canonical `[S01]` tags for downstream LLM prompts.
    public static func formatTag(_ raw: String?) -> String {
        let normalized = normalize(raw)
        guard !normalized.isEmpty else { return "" }
        return normalized.replacingOccurrences(
            of: #"(?<!\[)\b(S\d{1,8})\b(?!\])"#,
            with: "[$1]",
            options: .regularExpression
        )
    }
}

extension WorkerProcessClient {
    /// Finds when each syllable of a line is sung. The model runs on this Mac and gets no credentials.
    public static func alignKaraokeSyllables(
        _ payload: WorkerAlignKaraokeSyllablesPayload, launch: WorkerLaunchConfiguration, processBox: WorkerProcessBox = WorkerProcessBox(),
        deadline: DispatchTime? = nil, onEvent: (@Sendable (WorkerEvent) -> Void)? = nil
    ) async throws -> WorkerAlignKaraokeSyllablesResult {
        do {
            let execution = try await execute(
                request: .alignKaraokeSyllables(payload), launch: launch, processBox: processBox, deadline: deadline, onEvent: onEvent
            )
            guard let result = execution.terminalEvent.karaokeSyllablesResult else {
                throw KaraokeSyllableAlignmentError.unusable("The aligner returned no syllables.")
            }
            return result
        } catch WorkerProtocolError.workerFailed("unknown_command", _, _) {
            throw KaraokeSyllableAlignmentError.notInstalled
        } catch WorkerProtocolError.missingTerminalEvent {
            // A worker without the command answers under another name and ends without an error.
            throw KaraokeSyllableAlignmentError.notInstalled
        }
    }

    /// Runs the 30-second sequential vocal separation shootout on this Mac with zero credentials.
    public static func vocalIsolationShootout(
        _ payload: WorkerVocalIsolationShootoutPayload, launch: WorkerLaunchConfiguration, processBox: WorkerProcessBox = WorkerProcessBox(),
        deadline: DispatchTime? = nil, onEvent: (@Sendable (WorkerEvent) -> Void)? = nil
    ) async throws -> WorkerVocalIsolationShootoutResult {
        do {
            let execution = try await execute(
                request: .vocalIsolationShootout(payload), launch: launch, processBox: processBox, deadline: deadline, onEvent: onEvent
            )
            guard let result = execution.terminalEvent.vocalIsolationShootoutResult else {
                throw VocalIsolationShootoutError.missingResult
            }
            return result
        } catch WorkerProtocolError.workerFailed("unknown_command", _, _) {
            throw VocalIsolationShootoutError.notInstalled
        } catch WorkerProtocolError.missingTerminalEvent {
            throw VocalIsolationShootoutError.notInstalled
        }
    }
}
