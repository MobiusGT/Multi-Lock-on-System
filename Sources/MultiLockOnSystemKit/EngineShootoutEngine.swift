import Foundation

// MARK: - 12-22 Engine Shootout / Accuracy Benchmark (WER / CER)

/// Benchmark mode for Engine Shootout comparisons.
public enum EngineShootoutMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case ocr
    case stt

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ocr: "Vision OCR Shootout"
        case .stt: "Audio STT Shootout"
        }
    }
}

/// One candidate engine/model configuration participating in an Engine Shootout run.
public struct EngineShootoutCandidateSpec: Identifiable, Equatable, Codable, Hashable, Sendable {
    public var id: String
    public var engineSlug: String
    public var model: String
    public var label: String
    public var baseURL: String?
    public var vocalIsolationMode: VocalIsolationMode?

    public init(
        id: String? = nil,
        engineSlug: String,
        model: String,
        label: String,
        baseURL: String? = nil,
        vocalIsolationMode: VocalIsolationMode? = nil
    ) {
        self.engineSlug = engineSlug
        self.model = model
        self.label = label
        self.baseURL = baseURL
        self.vocalIsolationMode = vocalIsolationMode
        let isoSuffix = vocalIsolationMode.map { "|\($0.rawValue)" } ?? ""
        self.id = id ?? "\(engineSlug)::\(model)\(isoSuffix)"
    }
}

/// One cue participating in an Engine Shootout slice, with optional ground-truth reference text.
public struct EngineShootoutCueInput: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var currentText: String
    public var referenceText: String?
    public var cropPath: String?
    public var isLocked: Bool

    public init(
        id: UUID,
        index: Int,
        startMs: Int,
        endMs: Int,
        currentText: String,
        referenceText: String? = nil,
        cropPath: String? = nil,
        isLocked: Bool = false
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.currentText = currentText
        self.referenceText = referenceText
        self.cropPath = cropPath
        self.isLocked = isLocked
    }
}

/// Raw execution output from running one candidate engine across the shootout cue slice.
public struct EngineShootoutEngineRun: Equatable, Codable, Sendable {
    public var spec: EngineShootoutCandidateSpec
    public var outputsByCueID: [UUID: String]
    public var confidencesByCueID: [UUID: Double]
    public var elapsedMs: Int
    public var failedCueIDs: Set<UUID>
    public var errorMessage: String?

    public init(
        spec: EngineShootoutCandidateSpec,
        outputsByCueID: [UUID: String],
        confidencesByCueID: [UUID: Double] = [:],
        elapsedMs: Int,
        failedCueIDs: Set<UUID> = [],
        errorMessage: String? = nil
    ) {
        self.spec = spec
        self.outputsByCueID = outputsByCueID
        self.confidencesByCueID = confidencesByCueID
        self.elapsedMs = max(0, elapsedMs)
        self.failedCueIDs = failedCueIDs
        self.errorMessage = errorMessage
    }
}

/// Per-engine metric for a single cue row in the comparison table.
public struct EngineShootoutCueMetric: Equatable, Codable, Sendable {
    public var engineID: String
    public var engineLabel: String
    public var hypothesisText: String
    public var confidence: Double?
    public var wer: Double?
    public var cer: Double?
    public var normalizedCER: Double?
    public var isExactMatch: Bool
    public var failed: Bool

    public init(
        engineID: String,
        engineLabel: String,
        hypothesisText: String,
        confidence: Double? = nil,
        wer: Double? = nil,
        cer: Double? = nil,
        normalizedCER: Double? = nil,
        isExactMatch: Bool = false,
        failed: Bool = false
    ) {
        self.engineID = engineID
        self.engineLabel = engineLabel
        self.hypothesisText = hypothesisText
        self.confidence = confidence
        self.wer = wer
        self.cer = cer
        self.normalizedCER = normalizedCER
        self.isExactMatch = isExactMatch
        self.failed = failed
    }
}

/// Side-by-side comparison row for one cue across all benchmarked engines.
public struct EngineShootoutCueRow: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID { cueID }
    public var cueID: UUID
    public var cueIndex: Int
    public var startMs: Int
    public var endMs: Int
    public var referenceText: String?
    public var currentText: String
    public var isLocked: Bool
    public var engineResults: [EngineShootoutCueMetric]
    public var hasDivergence: Bool

    public init(
        cueID: UUID,
        cueIndex: Int,
        startMs: Int,
        endMs: Int,
        referenceText: String?,
        currentText: String,
        isLocked: Bool,
        engineResults: [EngineShootoutCueMetric],
        hasDivergence: Bool
    ) {
        self.cueID = cueID
        self.cueIndex = cueIndex
        self.startMs = startMs
        self.endMs = endMs
        self.referenceText = referenceText
        self.currentText = currentText
        self.isLocked = isLocked
        self.engineResults = engineResults
        self.hasDivergence = hasDivergence
    }
}

/// Aggregate accuracy & latency scorecard for one engine in the shootout.
public struct EngineShootoutScorecard: Identifiable, Equatable, Codable, Sendable {
    public var id: String { engineID }
    public var engineID: String
    public var engineLabel: String
    public var averageWER: Double
    public var averageCER: Double
    public var normalizedCER: Double
    public var exactMatchRate: Double
    public var cueCount: Int
    public var elapsedMs: Int
    public var failedCueCount: Int
    public var rank: Int
    /// Mean inter-engine normalized agreement (`0.0...1.0`) when evaluated in agreement mode without ground truth.
    public var agreementScore: Double?
    public var errorMessage: String?

    public init(
        engineID: String,
        engineLabel: String,
        averageWER: Double,
        averageCER: Double,
        normalizedCER: Double,
        exactMatchRate: Double,
        cueCount: Int,
        elapsedMs: Int,
        failedCueCount: Int,
        rank: Int = 1,
        agreementScore: Double? = nil,
        errorMessage: String? = nil
    ) {
        self.engineID = engineID
        self.engineLabel = engineLabel
        self.averageWER = averageWER
        self.averageCER = averageCER
        self.normalizedCER = normalizedCER
        self.exactMatchRate = exactMatchRate
        self.cueCount = cueCount
        self.elapsedMs = elapsedMs
        self.failedCueCount = failedCueCount
        self.rank = rank
        self.agreementScore = agreementScore
        self.errorMessage = errorMessage
    }
}

/// Pairwise inter-engine divergence cell for agreement mode (when no ground-truth track is supplied).
public struct EngineShootoutAgreementCell: Equatable, Codable, Sendable {
    public var engineAID: String
    public var engineBID: String
    public var meanNormalizedCER: Double
    public var exactAgreementRate: Double

    public init(
        engineAID: String,
        engineBID: String,
        meanNormalizedCER: Double,
        exactAgreementRate: Double
    ) {
        self.engineAID = engineAID
        self.engineBID = engineBID
        self.meanNormalizedCER = meanNormalizedCER
        self.exactAgreementRate = exactAgreementRate
    }
}

/// Three-state outcome classification for an Engine Shootout run.
public enum EngineShootoutVerdictKind: String, CaseIterable, Codable, Equatable, Sendable {
    case clearWinner = "clear_winner"
    case tie = "tie"
    case inconclusive = "inconclusive"

    public var badgeTitle: String {
        switch self {
        case .clearWinner: "Clear Winner"
        case .tie: "Tie"
        case .inconclusive: "Inconclusive"
        }
    }
}

/// Structured 3-state verdict preventing ties, partial runs, and ungrounded 2-engine runs
/// from silently collapsing into a false binary winner.
public struct EngineShootoutVerdict: Equatable, Codable, Sendable {
    public var kind: EngineShootoutVerdictKind
    public var winnerEngineID: String?
    public var tiedEngineIDs: [String]
    public var isPartial: Bool
    public var summary: String
    public var detail: String

    public init(
        kind: EngineShootoutVerdictKind,
        winnerEngineID: String? = nil,
        tiedEngineIDs: [String] = [],
        isPartial: Bool = false,
        summary: String,
        detail: String
    ) {
        self.kind = kind
        self.winnerEngineID = winnerEngineID
        self.tiedEngineIDs = tiedEngineIDs
        self.isPartial = isPartial
        self.summary = summary
        self.detail = detail
    }
}

/// Complete shootout report with ranked scorecards, agreement matrix, 3-state verdict, and per-cue diffs.
public struct EngineShootoutReport: Equatable, Codable, Sendable {
    public var mode: EngineShootoutMode
    public var hasGroundTruth: Bool
    public var scorecards: [EngineShootoutScorecard]
    public var cueRows: [EngineShootoutCueRow]
    public var agreementMatrix: [EngineShootoutAgreementCell]
    public var winnerEngineID: String?
    public var divergentCueCount: Int
    public var verdict: EngineShootoutVerdict

    public init(
        mode: EngineShootoutMode,
        hasGroundTruth: Bool,
        scorecards: [EngineShootoutScorecard],
        cueRows: [EngineShootoutCueRow],
        agreementMatrix: [EngineShootoutAgreementCell],
        winnerEngineID: String?,
        divergentCueCount: Int,
        verdict: EngineShootoutVerdict? = nil
    ) {
        self.mode = mode
        self.hasGroundTruth = hasGroundTruth
        self.scorecards = scorecards
        self.cueRows = cueRows
        self.agreementMatrix = agreementMatrix
        self.divergentCueCount = divergentCueCount
        let resolvedVerdict = verdict ?? Self.fallbackVerdict(winnerEngineID: winnerEngineID, scorecards: scorecards)
        self.verdict = resolvedVerdict
        self.winnerEngineID = resolvedVerdict.winnerEngineID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decode(EngineShootoutMode.self, forKey: .mode)
        hasGroundTruth = try c.decode(Bool.self, forKey: .hasGroundTruth)
        scorecards = try c.decode([EngineShootoutScorecard].self, forKey: .scorecards)
        cueRows = try c.decode([EngineShootoutCueRow].self, forKey: .cueRows)
        agreementMatrix = try c.decode([EngineShootoutAgreementCell].self, forKey: .agreementMatrix)
        divergentCueCount = try c.decode(Int.self, forKey: .divergentCueCount)
        let legacyWinner = try c.decodeIfPresent(String.self, forKey: .winnerEngineID)
        verdict = try c.decodeIfPresent(EngineShootoutVerdict.self, forKey: .verdict)
            ?? Self.fallbackVerdict(winnerEngineID: legacyWinner, scorecards: scorecards)
        winnerEngineID = verdict.winnerEngineID
    }

    private static func fallbackVerdict(
        winnerEngineID: String?,
        scorecards: [EngineShootoutScorecard]
    ) -> EngineShootoutVerdict {
        if let id = winnerEngineID, let card = scorecards.first(where: { $0.engineID == id }) {
            return EngineShootoutVerdict(
                kind: .clearWinner,
                winnerEngineID: id,
                summary: "Winner — \(card.engineLabel)",
                detail: "Selected from legacy shootout report."
            )
        }
        return EngineShootoutVerdict(
            kind: .inconclusive,
            summary: "Inconclusive",
            detail: "No decisive winner was recorded."
        )
    }
}

/// Pure-Swift exact WER / CER / normalized CER accuracy calculator and multi-engine shootout ranker.
public enum EngineShootoutEngine: Sendable {
    public struct ErrorRateMetric: Equatable, Sendable {
        public let edits: Int
        public let referenceLength: Int
        public let rate: Double
    }

    // MARK: - Levenshtein Distance & Tokenization

    /// Exact Wagner-Fischer Levenshtein edit distance in `O(min(m, n))` memory.
    public static func levenshteinDistance<T: Equatable>(_ source: [T], _ target: [T]) -> Int {
        if source == target { return 0 }
        let m = source.count
        let n = target.count
        if m == 0 { return n }
        if n == 0 { return m }

        // Ensure inner loop walks the shorter slice for tight cache locality.
        let (rows, cols) = m >= n ? (source, target) : (target, source)
        let colCount = cols.count
        var previous = Array(0...colCount)
        var current = Array(repeating: 0, count: colCount + 1)

        for i in 1...rows.count {
            current[0] = i
            let rElem = rows[i - 1]
            for j in 1...colCount {
                let cost = (rElem == cols[j - 1]) ? 0 : 1
                let del = previous[j] + 1
                let ins = current[j - 1] + 1
                let sub = previous[j - 1] + cost
                current[j] = min(del, min(ins, sub))
            }
            swap(&previous, &current)
        }
        return previous[colCount]
    }

    /// Strips ASS override tags (`{\...}`) and replaces `\N`/`\n` with spaces for fair subtitle text scoring.
    public static func stripASSTagsForScoring(_ raw: String) -> String {
        let strippedTags = raw.replacingOccurrences(of: #"\{[^}]*\}"#, with: "", options: .regularExpression)
        return strippedTags
            .replacingOccurrences(of: "\\N", with: " ")
            .replacingOccurrences(of: "\\n", with: " ")
            .replacingOccurrences(of: "\\h", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Word-level tokenization for exact WER.
    /// Splits whitespace & punctuation for spaced scripts (English/Latin) and isolates CJK/Kana characters
    /// so Japanese subtitles without spaces still receive accurate word-level error rates.
    public static func tokenizeWords(_ raw: String) -> [String] {
        let cleaned = stripASSTagsForScoring(raw)
        guard !cleaned.isEmpty else { return [] }

        var tokens: [String] = []
        var buffer = ""

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            tokens.append(buffer)
            buffer.removeAll(keepingCapacity: true)
        }

        for char in cleaned {
            if isCJKOrKana(char) {
                flushBuffer()
                tokens.append(String(char))
            } else if isWordCharacter(char) {
                buffer.append(char)
            } else {
                // Keep internal apostrophes/hyphens inside English words (e.g. "don't", "well-known")
                if (char == "'" || char == "\u{2019}" || char == "-") && !buffer.isEmpty {
                    buffer.append(char)
                } else {
                    flushBuffer()
                }
            }
        }
        flushBuffer()

        return tokens.compactMap { token in
            let trimmed = token.trimmingCharacters(in: CharacterSet(charactersIn: "'\u{2019}-"))
            return trimmed.isEmpty ? nil : trimmed
        }
    }

    /// Normalizes text for case-, punctuation-, and whitespace-insensitive CER (NFKC + lowercase).
    public static func normalizeForCER(_ raw: String) -> String {
        let cleaned = stripASSTagsForScoring(raw)
            .precomposedStringWithCompatibilityMapping
            .lowercased()
        var out = ""
        out.reserveCapacity(cleaned.count)
        for scalar in cleaned.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) { continue }
            if CharacterSet.punctuationCharacters.contains(scalar) {
                // Preserve Japanese prolonged sound mark ー (U+30FC), which is phonemic.
                if scalar.value == 0x30FC {
                    out.unicodeScalars.append(scalar)
                }
                continue
            }
            if CharacterSet.symbols.contains(scalar) { continue }
            out.unicodeScalars.append(scalar)
        }
        return out
    }

    /// Exact Word Error Rate (`edits / max(1, refWords.count)`). Returns `0.0` when both strings are empty.
    public static func wordErrorRate(reference: String, hypothesis: String) -> ErrorRateMetric {
        let refTokens = tokenizeWords(reference)
        let hypTokens = tokenizeWords(hypothesis)
        if refTokens.isEmpty && hypTokens.isEmpty {
            return ErrorRateMetric(edits: 0, referenceLength: 0, rate: 0.0)
        }
        let edits = levenshteinDistance(refTokens, hypTokens)
        let denom = max(1, refTokens.count)
        return ErrorRateMetric(edits: edits, referenceLength: refTokens.count, rate: Double(edits) / Double(denom))
    }

    /// Exact or normalized Character Error Rate on Unicode grapheme clusters (`Swift.Character`).
    public static func characterErrorRate(
        reference: String,
        hypothesis: String,
        normalized: Bool = false
    ) -> ErrorRateMetric {
        let refStr = normalized ? normalizeForCER(reference) : stripASSTagsForScoring(reference)
        let hypStr = normalized ? normalizeForCER(hypothesis) : stripASSTagsForScoring(hypothesis)
        let refChars = Array(refStr)
        let hypChars = Array(hypStr)
        if refChars.isEmpty && hypChars.isEmpty {
            return ErrorRateMetric(edits: 0, referenceLength: 0, rate: 0.0)
        }
        let edits = levenshteinDistance(refChars, hypChars)
        let denom = max(1, refChars.count)
        return ErrorRateMetric(edits: edits, referenceLength: refChars.count, rate: Double(edits) / Double(denom))
    }

    // MARK: - Multi-Engine Evaluation & Ranking

    /// Evaluates all engine runs across `cues`, producing ranked WER/CER/latency scorecards,
    /// inter-engine agreement cells, and side-by-side per-cue rows.
    public static func evaluate(
        mode: EngineShootoutMode,
        cues: [EngineShootoutCueInput],
        runs: [EngineShootoutEngineRun]
    ) -> EngineShootoutReport {
        let hasGroundTruth = cues.contains { ref in
            guard let text = ref.referenceText else { return false }
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        // 1. Per-cue metrics across engines
        var cueRows: [EngineShootoutCueRow] = []
        cueRows.reserveCapacity(cues.count)
        var divergentCueCount = 0

        struct Accumulator {
            var wordEdits = 0
            var wordRefTotal = 0
            var charEdits = 0
            var charRefTotal = 0
            var normCharEdits = 0
            var normCharRefTotal = 0
            var exactMatches = 0
            var evaluatedCues = 0
        }
        var accByEngine: [String: Accumulator] = Dictionary(uniqueKeysWithValues: runs.map { ($0.spec.id, Accumulator()) })

        for cue in cues {
            var rowMetrics: [EngineShootoutCueMetric] = []
            rowMetrics.reserveCapacity(runs.count)
            var distinctNormalizedOutputs = Set<String>()

            for run in runs {
                let eid = run.spec.id
                let failed = run.failedCueIDs.contains(cue.id) || (run.outputsByCueID[cue.id] == nil && run.errorMessage != nil)
                let hyp = run.outputsByCueID[cue.id] ?? ""
                let conf = run.confidencesByCueID[cue.id]
                if !failed {
                    distinctNormalizedOutputs.insert(normalizeForCER(hyp))
                }

                if hasGroundTruth, let ref = cue.referenceText {
                    let w = wordErrorRate(reference: ref, hypothesis: hyp)
                    let c = characterErrorRate(reference: ref, hypothesis: hyp, normalized: false)
                    let nc = characterErrorRate(reference: ref, hypothesis: hyp, normalized: true)
                    let exact = nc.edits == 0 && !failed

                    var acc = accByEngine[eid] ?? Accumulator()
                    acc.wordEdits += w.edits
                    acc.wordRefTotal += w.referenceLength
                    acc.charEdits += c.edits
                    acc.charRefTotal += c.referenceLength
                    acc.normCharEdits += nc.edits
                    acc.normCharRefTotal += nc.referenceLength
                    if exact { acc.exactMatches += 1 }
                    acc.evaluatedCues += 1
                    accByEngine[eid] = acc

                    rowMetrics.append(
                        EngineShootoutCueMetric(
                            engineID: eid,
                            engineLabel: run.spec.label,
                            hypothesisText: hyp,
                            confidence: conf,
                            wer: w.rate,
                            cer: c.rate,
                            normalizedCER: nc.rate,
                            isExactMatch: exact,
                            failed: failed
                        )
                    )
                } else {
                    var acc = accByEngine[eid] ?? Accumulator()
                    acc.evaluatedCues += 1
                    accByEngine[eid] = acc
                    rowMetrics.append(
                        EngineShootoutCueMetric(
                            engineID: eid,
                            engineLabel: run.spec.label,
                            hypothesisText: hyp,
                            confidence: conf,
                            wer: nil,
                            cer: nil,
                            normalizedCER: nil,
                            isExactMatch: false,
                            failed: failed
                        )
                    )
                }
            }

            let hasDiv = distinctNormalizedOutputs.count > 1
            if hasDiv { divergentCueCount += 1 }
            cueRows.append(
                EngineShootoutCueRow(
                    cueID: cue.id,
                    cueIndex: cue.index,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    referenceText: cue.referenceText,
                    currentText: cue.currentText,
                    isLocked: cue.isLocked,
                    engineResults: rowMetrics,
                    hasDivergence: hasDiv
                )
            )
        }

        // 2. Inter-engine agreement matrix (useful both as standalone agreement mode & tie-insight)
        var agreementMatrix: [EngineShootoutAgreementCell] = []
        var pairwiseAgreementSum: [String: (sum: Double, count: Int)] = [:]
        var pairwiseExactSum: [String: (sum: Double, count: Int)] = [:]

        if runs.count >= 2 {
            for i in 0..<runs.count {
                for j in (i + 1)..<runs.count {
                    let runA = runs[i]
                    let runB = runs[j]
                    var totalEdits = 0
                    var totalRef = 0
                    var exactPairs = 0
                    for cue in cues {
                        let textA = runA.outputsByCueID[cue.id] ?? ""
                        let textB = runB.outputsByCueID[cue.id] ?? ""
                        let nc = characterErrorRate(reference: textA, hypothesis: textB, normalized: true)
                        totalEdits += nc.edits
                        totalRef += max(1, nc.referenceLength)
                        if nc.edits == 0 { exactPairs += 1 }
                    }
                    let meanNCER = cues.isEmpty ? 0.0 : Double(totalEdits) / Double(max(1, totalRef))
                    let exactRate = cues.isEmpty ? 1.0 : Double(exactPairs) / Double(cues.count)
                    agreementMatrix.append(
                        EngineShootoutAgreementCell(
                            engineAID: runA.spec.id,
                            engineBID: runB.spec.id,
                            meanNormalizedCER: meanNCER,
                            exactAgreementRate: exactRate
                        )
                    )
                    let similarity = max(0.0, 1.0 - min(1.0, meanNCER))
                    for eid in [runA.spec.id, runB.spec.id] {
                        let prev = pairwiseAgreementSum[eid] ?? (0.0, 0)
                        pairwiseAgreementSum[eid] = (prev.sum + similarity, prev.count + 1)
                        let prevEx = pairwiseExactSum[eid] ?? (0.0, 0)
                        pairwiseExactSum[eid] = (prevEx.sum + exactRate, prevEx.count + 1)
                    }
                }
            }
        }

        // 3. Build & sort scorecards
        var scorecards: [EngineShootoutScorecard] = runs.map { run in
            let eid = run.spec.id
            let acc = accByEngine[eid] ?? Accumulator()
            let avgWER: Double
            let avgCER: Double
            let normCER: Double
            let exactRate: Double
            let agreement: Double?

            if hasGroundTruth {
                avgWER = acc.wordRefTotal > 0 ? Double(acc.wordEdits) / Double(acc.wordRefTotal) : (acc.wordEdits > 0 ? 1.0 : 0.0)
                avgCER = acc.charRefTotal > 0 ? Double(acc.charEdits) / Double(acc.charRefTotal) : (acc.charEdits > 0 ? 1.0 : 0.0)
                normCER = acc.normCharRefTotal > 0 ? Double(acc.normCharEdits) / Double(acc.normCharRefTotal) : (acc.normCharEdits > 0 ? 1.0 : 0.0)
                exactRate = acc.evaluatedCues > 0 ? Double(acc.exactMatches) / Double(acc.evaluatedCues) : 0.0
                agreement = pairwiseAgreementSum[eid].map { $0.count > 0 ? $0.sum / Double($0.count) : 1.0 }
            } else {
                let agg = pairwiseAgreementSum[eid].map { $0.count > 0 ? $0.sum / Double($0.count) : 1.0 } ?? 1.0
                let ex = pairwiseExactSum[eid].map { $0.count > 0 ? $0.sum / Double($0.count) : 1.0 } ?? 1.0
                avgWER = max(0.0, 1.0 - agg)
                avgCER = max(0.0, 1.0 - agg)
                normCER = max(0.0, 1.0 - agg)
                exactRate = ex
                agreement = agg
            }

            return EngineShootoutScorecard(
                engineID: eid,
                engineLabel: run.spec.label,
                averageWER: avgWER,
                averageCER: avgCER,
                normalizedCER: normCER,
                exactMatchRate: exactRate,
                cueCount: cues.count,
                elapsedMs: run.elapsedMs,
                failedCueCount: run.failedCueIDs.count,
                rank: 1,
                agreementScore: agreement,
                errorMessage: run.errorMessage
            )
        }

        scorecards.sort { lhs, rhs in
            if hasGroundTruth {
                if lhs.failedCueCount != rhs.failedCueCount { return lhs.failedCueCount < rhs.failedCueCount }
                if abs(lhs.normalizedCER - rhs.normalizedCER) > 1e-9 { return lhs.normalizedCER < rhs.normalizedCER }
                if abs(lhs.averageCER - rhs.averageCER) > 1e-9 { return lhs.averageCER < rhs.averageCER }
                if abs(lhs.averageWER - rhs.averageWER) > 1e-9 { return lhs.averageWER < rhs.averageWER }
                if lhs.elapsedMs != rhs.elapsedMs { return lhs.elapsedMs < rhs.elapsedMs }
                return lhs.engineLabel < rhs.engineLabel
            } else {
                if lhs.failedCueCount != rhs.failedCueCount { return lhs.failedCueCount < rhs.failedCueCount }
                let lAgg = lhs.agreementScore ?? 0.0
                let rAgg = rhs.agreementScore ?? 0.0
                if abs(lAgg - rAgg) > 1e-9 { return lAgg > rAgg }
                if lhs.elapsedMs != rhs.elapsedMs { return lhs.elapsedMs < rhs.elapsedMs }
                return lhs.engineLabel < rhs.engineLabel
            }
        }

        // Competition ranking (1, 1, 3) so accuracy-tied engines share rank #1 instead of
        // letting latency or alphabetical order silently manufacture a binary winner.
        func isAccuracyTied(_ lhs: EngineShootoutScorecard, _ rhs: EngineShootoutScorecard) -> Bool {
            guard lhs.failedCueCount == rhs.failedCueCount else { return false }
            if hasGroundTruth {
                return abs(lhs.normalizedCER - rhs.normalizedCER) <= 1e-9
                    && abs(lhs.averageCER - rhs.averageCER) <= 1e-9
                    && abs(lhs.averageWER - rhs.averageWER) <= 1e-9
            } else {
                let lAgg = lhs.agreementScore ?? 0.0
                let rAgg = rhs.agreementScore ?? 0.0
                return abs(lAgg - rAgg) <= 1e-9
                    && abs(lhs.exactMatchRate - rhs.exactMatchRate) <= 1e-9
            }
        }

        for idx in scorecards.indices {
            if idx > 0 && isAccuracyTied(scorecards[idx - 1], scorecards[idx]) {
                scorecards[idx].rank = scorecards[idx - 1].rank
            } else {
                scorecards[idx].rank = idx + 1
            }
        }

        let verdict = resolveVerdict(
            hasGroundTruth: hasGroundTruth,
            cueCount: cues.count,
            divergentCueCount: divergentCueCount,
            scorecards: scorecards
        )

        return EngineShootoutReport(
            mode: mode,
            hasGroundTruth: hasGroundTruth,
            scorecards: scorecards,
            cueRows: cueRows,
            agreementMatrix: agreementMatrix,
            winnerEngineID: verdict.winnerEngineID,
            divergentCueCount: divergentCueCount,
            verdict: verdict
        )
    }

    private static func resolveVerdict(
        hasGroundTruth: Bool,
        cueCount: Int,
        divergentCueCount: Int,
        scorecards: [EngineShootoutScorecard]
    ) -> EngineShootoutVerdict {
        guard cueCount > 0, scorecards.count >= 2 else {
            return EngineShootoutVerdict(
                kind: .inconclusive,
                summary: "Inconclusive — Insufficient Data",
                detail: "At least 2 candidate engines and 1 evaluated cue are required to determine a winner."
            )
        }

        let complete = scorecards.filter { $0.failedCueCount == 0 && $0.errorMessage == nil }
        let usable = scorecards.filter { $0.failedCueCount < cueCount && $0.errorMessage == nil }

        if usable.isEmpty {
            return EngineShootoutVerdict(
                kind: .inconclusive,
                summary: "Inconclusive — All Candidates Failed",
                detail: "Every candidate engine failed on this cue slice. Check engine credentials or local model availability."
            )
        }

        if complete.count < scorecards.count {
            let failedCount = scorecards.count - complete.count
            let partialNote = complete.isEmpty
                ? "All \(scorecards.count) candidates had failed cues on this slice."
                : "\(complete.count) of \(scorecards.count) candidates completed every cue (\(failedCount) partial or failed)."
            return EngineShootoutVerdict(
                kind: .inconclusive,
                isPartial: true,
                summary: "Inconclusive — Partial Benchmark",
                detail: "\(partialNote) Partial coverage is not promoted to an automatic winner; inspect the scorecards and choose a candidate manually if desired."
            )
        }

        let topRank = scorecards.filter { $0.rank == 1 }

        // In 2-engine agreement mode without ground truth, pairwise agreement is always symmetric.
        if !hasGroundTruth && scorecards.count == 2 {
            if divergentCueCount == 0 {
                return EngineShootoutVerdict(
                    kind: .tie,
                    tiedEngineIDs: scorecards.map(\.engineID),
                    summary: "Tie — Identical Output (\(cueCount) Cues)",
                    detail: "Both engines matched on every cue. Fastest was \(scorecards[0].engineLabel) (\(scorecards[0].elapsedMs) ms)."
                )
            }
            return EngineShootoutVerdict(
                kind: .inconclusive,
                summary: "Inconclusive — Reference Track Needed",
                detail: "Both engines diverged on \(divergentCueCount) of \(cueCount) cues with no reference track or 3rd engine to break the disagreement."
            )
        }

        if topRank.count > 1 {
            let names = topRank.map(\.engineLabel).joined(separator: " & ")
            let fastest = topRank[0]
            let basis = hasGroundTruth ? "identical WER/CER accuracy" : "identical inter-engine consensus"
            return EngineShootoutVerdict(
                kind: .tie,
                tiedEngineIDs: topRank.map(\.engineID),
                summary: "Tie — \(topRank.count) Engines Tied for #1",
                detail: "\(names) finished with \(basis). Fastest was \(fastest.engineLabel) (\(fastest.elapsedMs) ms)."
            )
        }

        let winner = topRank[0]
        let metricSummary: String
        if hasGroundTruth {
            let ncer = String(format: "%.1f%%", winner.normalizedCER * 100.0)
            let wer = String(format: "%.1f%%", winner.averageWER * 100.0)
            metricSummary = "\(winner.engineLabel) led with \(ncer) Norm CER and \(wer) WER across \(cueCount) cues."
        } else {
            let agg = String(format: "%.1f%%", (winner.agreementScore ?? 0.0) * 100.0)
            metricSummary = "\(winner.engineLabel) achieved the highest consensus agreement (\(agg)) across \(scorecards.count) engines."
        }
        return EngineShootoutVerdict(
            kind: .clearWinner,
            winnerEngineID: winner.engineID,
            summary: "Winner — \(winner.engineLabel)",
            detail: metricSummary
        )
    }

    /// Converts a selected shootout engine run into a lock-aware `SelectiveReextractionPlan`
    /// so applying the winning engine reuses the exact same atomic `⌘Z` commit path.
    public static func buildApplyPlan(
        winningRun: EngineShootoutEngineRun,
        targetCueIDs: [UUID],
        currentCues: [MutableCueRecord],
        currentConfidences: [UUID: Double] = [:]
    ) -> SelectiveReextractionPlan {
        let candidates: [SelectiveReextractionCandidate] = targetCueIDs.compactMap { cid in
            guard !winningRun.failedCueIDs.contains(cid),
                  let text = winningRun.outputsByCueID[cid] else { return nil }
            return SelectiveReextractionCandidate(
                cueID: cid,
                proposedText: text,
                proposedConfidence: winningRun.confidencesByCueID[cid],
                engineLabel: winningRun.spec.label
            )
        }
        return SelectiveReextractionPlanner.buildPlan(
            operation: .reOCR,
            target: .cueIDs(targetCueIDs),
            currentCues: currentCues,
            currentConfidences: currentConfidences,
            candidates: candidates
        )
    }

    // MARK: - Character Classification Helpers

    private static func isCJKOrKana(_ char: Character) -> Bool {
        guard let scalar = char.unicodeScalars.first else { return false }
        let v = scalar.value
        return (0x3040...0x309F).contains(v) // Hiragana
            || (0x30A0...0x30FF).contains(v) // Katakana
            || (0x31F0...0x31FF).contains(v) // Katakana Phonetic Extensions
            || (0x4E00...0x9FFF).contains(v) // CJK Unified Ideographs
            || (0x3400...0x4DBF).contains(v) // CJK Extension A
            || (0xF900...0xFAFF).contains(v) // CJK Compatibility Ideographs
            || (0xAC00...0xD7AF).contains(v) // Hangul Syllables
    }

    private static func isWordCharacter(_ char: Character) -> Bool {
        char.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0)
        }
    }
}
