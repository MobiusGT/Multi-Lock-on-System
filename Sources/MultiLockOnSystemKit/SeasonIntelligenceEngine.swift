import Accelerate
import Foundation
import NaturalLanguage

// MARK: - 12-20a-2 Recap & Repeated Scene Recognition

/// One cue handed to `RecapSceneRecognizer`.
public struct RecapCueInput: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    /// Source-language text (e.g. JP STT / OCR), when available.
    public var sourceText: String
    /// Current English / target translation text.
    public var translatedText: String
    public var isReviewedOrApproved: Bool

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        sourceText: String = "",
        translatedText: String = "",
        isReviewedOrApproved: Bool = false
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.sourceText = sourceText
        self.translatedText = translatedText
        self.isReviewedOrApproved = isReviewedOrApproved
    }
}

/// One episode's cues (and optional acoustic signatures) for cross-episode recap recognition.
public struct RecapEpisodeInput: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var episodeTitle: String
    public var cues: [RecapCueInput]
    public var acousticSignatures: [AcousticThemeSignature]

    public init(
        id: UUID = UUID(),
        episodeTitle: String,
        cues: [RecapCueInput],
        acousticSignatures: [AcousticThemeSignature] = []
    ) {
        self.id = id
        self.episodeTitle = episodeTitle
        self.cues = cues
        self.acousticSignatures = acousticSignatures
    }
}

/// One proposed prior-episode translation for a recap/flashback cue (strictly opt-in).
public struct RecapProposedTranslation: Equatable, Identifiable, Sendable {
    public var id: UUID { targetCueID }
    public var targetCueID: UUID
    public var targetCueIndex: Int
    public var targetStartMs: Int
    public var sourceCueID: UUID
    public var currentText: String
    public var proposedText: String
    public var similarity: Double

    public init(
        targetCueID: UUID,
        targetCueIndex: Int,
        targetStartMs: Int,
        sourceCueID: UUID,
        currentText: String,
        proposedText: String,
        similarity: Double
    ) {
        self.targetCueID = targetCueID
        self.targetCueIndex = targetCueIndex
        self.targetStartMs = targetStartMs
        self.sourceCueID = sourceCueID
        self.currentText = currentText
        self.proposedText = proposedText
        self.similarity = similarity
    }
}

/// A contiguous multi-line repeated dialogue span (e.g. "Previously on…" recap or flashback).
public struct RecapMatchSpan: Equatable, Identifiable, Sendable {
    public var id: String {
        let first = targetCueIDs.first?.uuidString ?? "none"
        return "\(targetEpisodeID.uuidString):\(sourceEpisodeID.uuidString):\(first)"
    }

    public var targetEpisodeID: UUID
    public var targetEpisodeTitle: String
    public var targetCueIDs: [UUID]
    public var targetStartMs: Int
    public var targetEndMs: Int
    public var sourceEpisodeID: UUID
    public var sourceEpisodeTitle: String
    public var sourceTimestampMs: Int
    public var averageSimilarity: Double
    public var acousticCorroborated: Bool
    public var proposedTranslations: [RecapProposedTranslation]

    public init(
        targetEpisodeID: UUID,
        targetEpisodeTitle: String,
        targetCueIDs: [UUID],
        targetStartMs: Int,
        targetEndMs: Int,
        sourceEpisodeID: UUID,
        sourceEpisodeTitle: String,
        sourceTimestampMs: Int,
        averageSimilarity: Double,
        acousticCorroborated: Bool = false,
        proposedTranslations: [RecapProposedTranslation] = []
    ) {
        self.targetEpisodeID = targetEpisodeID
        self.targetEpisodeTitle = targetEpisodeTitle
        self.targetCueIDs = targetCueIDs
        self.targetStartMs = max(0, targetStartMs)
        self.targetEndMs = max(self.targetStartMs, targetEndMs)
        self.sourceEpisodeID = sourceEpisodeID
        self.sourceEpisodeTitle = sourceEpisodeTitle
        self.sourceTimestampMs = max(0, sourceTimestampMs)
        self.averageSimilarity = averageSimilarity
        self.acousticCorroborated = acousticCorroborated
        self.proposedTranslations = proposedTranslations
    }
}

/// Detects contiguous repeated dialogue sequences across prior episodes in a season.
/// 100% local, zero-cloud, and strictly opt-in before applying any proposed translations.
public enum RecapSceneRecognizer: Sendable {
    public static let defaultMinimumRunLength = 3
    public static let defaultMinimumLineSimilarity = 0.78

    /// Compares `target` against every earlier episode in `priorEpisodes`.
    public static func detect(
        target: RecapEpisodeInput,
        priorEpisodes: [RecapEpisodeInput],
        minimumRunLength: Int = defaultMinimumRunLength,
        minimumLineSimilarity: Double = defaultMinimumLineSimilarity
    ) -> [RecapMatchSpan] {
        let minRun = max(2, minimumRunLength)
        guard target.cues.count >= minRun else { return [] }

        let targetNorms = target.cues.map { cue -> (source: String, translated: String) in
            (
                SeasonTranslationMemoryEngine.normalize(cue.sourceText),
                SeasonTranslationMemoryEngine.normalize(cue.translatedText)
            )
        }

        var spans: [RecapMatchSpan] = []

        for prior in priorEpisodes where prior.id != target.id && prior.cues.count >= minRun {
            if Task.isCancelled { break }
            let priorNorms = prior.cues.map { cue -> (source: String, translated: String) in
                (
                    SeasonTranslationMemoryEngine.normalize(cue.sourceText),
                    SeasonTranslationMemoryEngine.normalize(cue.translatedText)
                )
            }

            let acousticBonus = hasCorroboratingAcousticMatch(target.acousticSignatures, prior.acousticSignatures)

            // Build all maximal contiguous runs `(targetStart, priorStart, length, avgSim)`.
            var usedTargetIndices = Set<Int>()
            var i = 0
            while i <= target.cues.count - minRun {
                if usedTargetIndices.contains(i) {
                    i += 1
                    continue
                }
                var bestRun: (priorStart: Int, length: Int, avgSim: Double, lineSims: [Double])?
                for j in 0...(prior.cues.count - minRun) {
                    var length = 0
                    var sims: [Double] = []
                    while i + length < target.cues.count,
                          j + length < prior.cues.count,
                          !usedTargetIndices.contains(i + length)
                    {
                        let sim = cueSimilarity(targetNorms[i + length], priorNorms[j + length])
                        guard sim >= minimumLineSimilarity else { break }
                        sims.append(sim)
                        length += 1
                    }
                    if length >= minRun {
                        let avg = sims.reduce(0, +) / Double(length)
                        if let existing = bestRun {
                            if length > existing.length || (length == existing.length && avg > existing.avgSim) {
                                bestRun = (j, length, avg, sims)
                            }
                        } else {
                            bestRun = (j, length, avg, sims)
                        }
                    }
                }

                if let run = bestRun {
                    var targetCueIDs: [UUID] = []
                    var proposals: [RecapProposedTranslation] = []
                    for offset in 0..<run.length {
                        let tIdx = i + offset
                        let pIdx = run.priorStart + offset
                        usedTargetIndices.insert(tIdx)
                        let tCue = target.cues[tIdx]
                        let pCue = prior.cues[pIdx]
                        targetCueIDs.append(tCue.id)
                        let proposed = pCue.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !proposed.isEmpty {
                            proposals.append(
                                RecapProposedTranslation(
                                    targetCueID: tCue.id,
                                    targetCueIndex: tCue.index,
                                    targetStartMs: tCue.startMs,
                                    sourceCueID: pCue.id,
                                    currentText: tCue.translatedText,
                                    proposedText: proposed,
                                    similarity: run.lineSims[offset]
                                )
                            )
                        }
                    }

                    let firstTarget = target.cues[i]
                    let lastTarget = target.cues[i + run.length - 1]
                    let firstPrior = prior.cues[run.priorStart]
                    spans.append(
                        RecapMatchSpan(
                            targetEpisodeID: target.id,
                            targetEpisodeTitle: target.episodeTitle,
                            targetCueIDs: targetCueIDs,
                            targetStartMs: firstTarget.startMs,
                            targetEndMs: lastTarget.endMs,
                            sourceEpisodeID: prior.id,
                            sourceEpisodeTitle: prior.episodeTitle,
                            sourceTimestampMs: firstPrior.startMs,
                            averageSimilarity: run.avgSim,
                            acousticCorroborated: acousticBonus,
                            proposedTranslations: proposals
                        )
                    )
                    i += run.length
                } else {
                    i += 1
                }
            }
        }

        return spans.sorted { lhs, rhs in
            if lhs.targetStartMs != rhs.targetStartMs { return lhs.targetStartMs < rhs.targetStartMs }
            return lhs.averageSimilarity > rhs.averageSimilarity
        }
    }

    /// Scans an ordered season list, checking every episode against all preceding episodes.
    public static func detectAcrossSeason(
        episodes: [RecapEpisodeInput],
        minimumRunLength: Int = defaultMinimumRunLength,
        minimumLineSimilarity: Double = defaultMinimumLineSimilarity
    ) -> [RecapMatchSpan] {
        let ordered = episodes.sorted {
            $0.episodeTitle.localizedStandardCompare($1.episodeTitle) == .orderedAscending
        }
        guard ordered.count >= 2 else { return [] }
        var all: [RecapMatchSpan] = []
        for index in 1..<ordered.count {
            if Task.isCancelled { break }
            let prior = Array(ordered[0..<index])
            all.append(
                contentsOf: detect(
                    target: ordered[index],
                    priorEpisodes: prior,
                    minimumRunLength: minimumRunLength,
                    minimumLineSimilarity: minimumLineSimilarity
                )
            )
        }
        return all
    }

    private static func cueSimilarity(
        _ lhs: (source: String, translated: String),
        _ rhs: (source: String, translated: String)
    ) -> Double {
        if !lhs.source.isEmpty && !rhs.source.isEmpty {
            return SeasonTranslationMemoryEngine.similarity(lhs.source, rhs.source)
        }
        if !lhs.translated.isEmpty && !rhs.translated.isEmpty {
            return SeasonTranslationMemoryEngine.similarity(lhs.translated, rhs.translated)
        }
        return 0
    }

    private static func hasCorroboratingAcousticMatch(
        _ lhs: [AcousticThemeSignature],
        _ rhs: [AcousticThemeSignature]
    ) -> Bool {
        guard !lhs.isEmpty, !rhs.isEmpty else { return false }
        for a in lhs {
            for b in rhs {
                if let sim = OPEDVersionDetector.acousticSimilarity(a, b), sim >= 0.65 {
                    return true
                }
            }
        }
        return false
    }
}

// MARK: - 12-20a-2 Automatic OP/ED Version Detection

public enum OPEDKind: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case opening
    case ending

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .opening: "OP"
        case .ending: "ED"
        }
    }

    public var title: String {
        switch self {
        case .opening: "Opening (OP)"
        case .ending: "Ending (ED)"
        }
    }
}

/// Detected OP or ED interval for one episode, carrying lyric lines and/or an acoustic signature.
public struct OPEDEpisodeInput: Equatable, Sendable {
    public var episodeID: UUID
    public var episodeTitle: String
    public var kind: OPEDKind
    public var startMs: Int
    public var endMs: Int
    public var lyricLines: [String]
    public var acousticSignature: AcousticThemeSignature?

    public init(
        episodeID: UUID = UUID(),
        episodeTitle: String,
        kind: OPEDKind,
        startMs: Int = 0,
        endMs: Int = 90_000,
        lyricLines: [String] = [],
        acousticSignature: AcousticThemeSignature? = nil
    ) {
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.kind = kind
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.lyricLines = lyricLines
        self.acousticSignature = acousticSignature
    }
}

/// A lyric variation detected inside the same acoustic OP/ED theme cluster (e.g. `ED 1 v2 — lyric variation on E08`).
public struct OPEDLyricVariation: Equatable, Identifiable, Sendable {
    public var id: UUID { episodeID }
    public var episodeID: UUID
    public var episodeTitle: String
    public var lyricSimilarity: Double
    public var acousticSimilarity: Double?
    public var label: String

    public init(
        episodeID: UUID,
        episodeTitle: String,
        lyricSimilarity: Double,
        acousticSimilarity: Double?,
        label: String
    ) {
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.lyricSimilarity = lyricSimilarity
        self.acousticSimilarity = acousticSimilarity
        self.label = label
    }
}

/// One detected OP or ED version group across a season (e.g. `OP 1 (E01–E12)`).
public struct OPEDVersionCluster: Equatable, Identifiable, Sendable {
    public var id: String { "\(kind.rawValue)-\(versionIndex)" }
    public var kind: OPEDKind
    public var versionIndex: Int
    public var label: String
    public var episodeIDs: [UUID]
    public var episodeTitles: [String]
    public var isMajorityCluster: Bool
    public var representativeLyrics: [String]
    public var lyricVariations: [OPEDLyricVariation]

    public init(
        kind: OPEDKind,
        versionIndex: Int,
        label: String,
        episodeIDs: [UUID],
        episodeTitles: [String],
        isMajorityCluster: Bool,
        representativeLyrics: [String] = [],
        lyricVariations: [OPEDLyricVariation] = []
    ) {
        self.kind = kind
        self.versionIndex = versionIndex
        self.label = label
        self.episodeIDs = episodeIDs
        self.episodeTitles = episodeTitles
        self.isMajorityCluster = isMajorityCluster
        self.representativeLyrics = representativeLyrics
        self.lyricVariations = lyricVariations
    }
}

/// Flags an episode whose OP or ED diverges from the Ep 1 / majority cluster.
public struct OPEDDivergenceFlag: Equatable, Identifiable, Sendable {
    public var id: String { "\(kind.rawValue):\(episodeID.uuidString)" }
    public var episodeID: UUID
    public var episodeTitle: String
    public var kind: OPEDKind
    public var clusterLabel: String
    public var reason: String

    public init(
        episodeID: UUID,
        episodeTitle: String,
        kind: OPEDKind,
        clusterLabel: String,
        reason: String
    ) {
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.kind = kind
        self.clusterLabel = clusterLabel
        self.reason = reason
    }
}

public struct OPEDVersionReport: Equatable, Sendable {
    public var clusters: [OPEDVersionCluster]
    public var divergentEpisodes: [OPEDDivergenceFlag]

    public static let empty = OPEDVersionReport(clusters: [], divergentEpisodes: [])
    public var isEmpty: Bool { clusters.isEmpty }

    public init(clusters: [OPEDVersionCluster], divergentEpisodes: [OPEDDivergenceFlag]) {
        self.clusters = clusters
        self.divergentEpisodes = divergentEpisodes
    }
}

/// Clusters season OP and ED intervals into distinct versions using acoustic fingerprints and/or lyric similarity.
public enum OPEDVersionDetector: Sendable {
    public static let acousticClusterThreshold = 0.65
    public static let lyricClusterThreshold = 0.60
    public static let lyricVariationUpperBound = 0.88

    public static func analyze(_ inputs: [OPEDEpisodeInput]) -> OPEDVersionReport {
        guard !inputs.isEmpty else { return .empty }
        var allClusters: [OPEDVersionCluster] = []
        var allFlags: [OPEDDivergenceFlag] = []

        for kind in OPEDKind.allCases {
            let entries = inputs
                .filter { $0.kind == kind }
                .sorted { $0.episodeTitle.localizedStandardCompare($1.episodeTitle) == .orderedAscending }
            guard !entries.isEmpty else { continue }

            struct RawCluster {
                var members: [OPEDEpisodeInput]
                var representative: OPEDEpisodeInput { members[0] }
            }

            var rawClusters: [RawCluster] = []
            for entry in entries {
                var matchedIdx: Int?
                var bestScore = -1.0
                for idx in rawClusters.indices {
                    let rep = rawClusters[idx].representative
                    let (sameTheme, score) = matchesTheme(entry, rep)
                    if sameTheme && score > bestScore {
                        bestScore = score
                        matchedIdx = idx
                    }
                }
                if let idx = matchedIdx {
                    rawClusters[idx].members.append(entry)
                } else {
                    rawClusters.append(RawCluster(members: [entry]))
                }
            }

            // Majority cluster = largest cluster (tie-break: earliest episode / Ep 1 cluster).
            let majorityIdx = rawClusters.indices.max { lhs, rhs in
                if rawClusters[lhs].members.count != rawClusters[rhs].members.count {
                    return rawClusters[lhs].members.count < rawClusters[rhs].members.count
                }
                return lhs > rhs
            } ?? 0

            for (idx, raw) in rawClusters.enumerated() {
                let versionNumber = idx + 1
                let titles = raw.members.map(\.episodeTitle)
                let rangeText = formattedEpisodeRange(titles)
                let label = "\(kind.shortTitle) \(versionNumber) (\(rangeText))"
                let isMajority = (idx == majorityIdx)

                // Check for intra-cluster lyric variations (same song / acoustic match, localized lyric change).
                let repLyrics = raw.representative.lyricLines
                var variations: [OPEDLyricVariation] = []
                var variationCounter = 2
                if !repLyrics.isEmpty {
                    for member in raw.members.dropFirst() where !member.lyricLines.isEmpty {
                        let lyricSim = lyricsSimilarity(repLyrics, member.lyricLines)
                        if lyricSim < lyricVariationUpperBound {
                            let acousticSim: Double? = {
                                guard let a = raw.representative.acousticSignature,
                                      let b = member.acousticSignature else { return nil }
                                return acousticSimilarity(a, b)
                            }()
                            let varLabel = "\(kind.shortTitle) \(versionNumber) v\(variationCounter) — lyric variation on \(member.episodeTitle)"
                            variationCounter += 1
                            variations.append(
                                OPEDLyricVariation(
                                    episodeID: member.episodeID,
                                    episodeTitle: member.episodeTitle,
                                    lyricSimilarity: lyricSim,
                                    acousticSimilarity: acousticSim,
                                    label: varLabel
                                )
                            )
                            allFlags.append(
                                OPEDDivergenceFlag(
                                    episodeID: member.episodeID,
                                    episodeTitle: member.episodeTitle,
                                    kind: kind,
                                    clusterLabel: label,
                                    reason: varLabel
                                )
                            )
                        }
                    }
                }

                let cluster = OPEDVersionCluster(
                    kind: kind,
                    versionIndex: versionNumber,
                    label: label,
                    episodeIDs: raw.members.map(\.episodeID),
                    episodeTitles: titles,
                    isMajorityCluster: isMajority,
                    representativeLyrics: repLyrics,
                    lyricVariations: variations
                )
                allClusters.append(cluster)

                if !isMajority {
                    let majorityLabel = "\(kind.shortTitle) \(majorityIdx + 1)"
                    for member in raw.members {
                        allFlags.append(
                            OPEDDivergenceFlag(
                                episodeID: member.episodeID,
                                episodeTitle: member.episodeTitle,
                                kind: kind,
                                clusterLabel: label,
                                reason: "Diverges from \(majorityLabel) (\(label))."
                            )
                        )
                    }
                }
            }
        }

        return OPEDVersionReport(clusters: allClusters, divergentEpisodes: allFlags)
    }

    /// Cosine similarity in `0...1` between two compatible `AcousticThemeSignature`s.
    public static func acousticSimilarity(
        _ lhs: AcousticThemeSignature,
        _ rhs: AcousticThemeSignature
    ) -> Double? {
        guard lhs.sampleRate == rhs.sampleRate,
              lhs.bandCount == rhs.bandCount,
              lhs.frameCount > 0, rhs.frameCount > 0
        else { return nil }
        let a = lhs.descriptorFrames()
        let b = rhs.descriptorFrames()
        let len = min(a.count, b.count)
        guard len > 0 else { return nil }
        let sliceA = a[0..<len]
        let sliceB = b[0..<len]
        let normA = Double(vDSP.sumOfSquares(sliceA)).squareRoot()
        let normB = Double(vDSP.sumOfSquares(sliceB)).squareRoot()
        guard normA > 0, normB > 0 else { return nil }
        let dot = Double(vDSP.dot(sliceA, sliceB))
        return min(1.0, max(0.0, dot / (normA * normB)))
    }

    /// Normalized token + line Dice similarity in `0...1` across two OP/ED lyric blocks.
    public static func lyricsSimilarity(_ lhs: [String], _ rhs: [String]) -> Double {
        let normA = lhs.map(SeasonTranslationMemoryEngine.normalize).filter { !$0.isEmpty }
        let normB = rhs.map(SeasonTranslationMemoryEngine.normalize).filter { !$0.isEmpty }
        guard !normA.isEmpty, !normB.isEmpty else { return 0 }
        let joinedA = normA.joined(separator: " ")
        let joinedB = normB.joined(separator: " ")
        if joinedA == joinedB { return 1.0 }

        let lineDice = SeasonTranslationMemoryEngine.diceCoefficient(normA, normB)
        let tokensA = joinedA.split(separator: " ").map(String.init)
        let tokensB = joinedB.split(separator: " ").map(String.init)
        let tokenDice = SeasonTranslationMemoryEngine.diceCoefficient(tokensA, tokensB)
        let bigramDice = SeasonTranslationMemoryEngine.diceCoefficient(
            SeasonTranslationMemoryEngine.characterBigrams(Array(joinedA)),
            SeasonTranslationMemoryEngine.characterBigrams(Array(joinedB))
        )
        return min(1.0, max(0.0, 0.35 * lineDice + 0.40 * tokenDice + 0.25 * bigramDice))
    }

    private static func matchesTheme(_ lhs: OPEDEpisodeInput, _ rhs: OPEDEpisodeInput) -> (Bool, Double) {
        if let sigA = lhs.acousticSignature, let sigB = rhs.acousticSignature,
           let acSim = acousticSimilarity(sigA, sigB)
        {
            return (acSim >= acousticClusterThreshold, acSim)
        }
        let lyrSim = lyricsSimilarity(lhs.lyricLines, rhs.lyricLines)
        if !lhs.lyricLines.isEmpty && !rhs.lyricLines.isEmpty {
            return (lyrSim >= lyricClusterThreshold, lyrSim)
        }
        // If neither episode has acoustic signatures or lyrics, group by matching duration (~5 s tolerance).
        let durA = lhs.endMs - lhs.startMs
        let durB = rhs.endMs - rhs.startMs
        let sameDur = abs(durA - durB) <= 5_000
        return (sameDur, sameDur ? 0.70 : 0.0)
    }

    private static func formattedEpisodeRange(_ titles: [String]) -> String {
        guard let first = titles.first else { return "" }
        guard titles.count > 1, let last = titles.last else { return first }
        if titles.count == 2 {
            return "\(first), \(last)"
        }
        return "\(first)–\(last)"
    }
}

// MARK: - 12-20a-2 Local Semantic Subtitle Search

public struct SemanticSearchCueDocument: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var episodeID: UUID
    public var episodeTitle: String
    public var source: SeasonEpisodeSource
    public var timestampMs: Int
    public var speakerLabel: String?
    public var text: String
    public var sourceText: String?
    public var isApproved: Bool

    public init(
        id: UUID = UUID(),
        episodeID: UUID,
        episodeTitle: String,
        source: SeasonEpisodeSource = .extractionJob,
        timestampMs: Int,
        speakerLabel: String? = nil,
        text: String,
        sourceText: String? = nil,
        isApproved: Bool = false
    ) {
        self.id = id
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.source = source
        self.timestampMs = max(0, timestampMs)
        self.speakerLabel = speakerLabel?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        self.text = text
        self.sourceText = sourceText?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        self.isApproved = isApproved
    }
}

public struct SemanticSearchFilter: Equatable, Sendable {
    public var speaker: String?
    public var episodeID: UUID?
    public var approvedOnly: Bool

    public static let none = SemanticSearchFilter()

    public init(speaker: String? = nil, episodeID: UUID? = nil, approvedOnly: Bool = false) {
        self.speaker = speaker?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        self.episodeID = episodeID
        self.approvedOnly = approvedOnly
    }
}

public enum SemanticSearchMode: String, Codable, Equatable, Sendable {
    case nlSentenceEmbedding
    case nlWordEmbedding
    case lexicalBM25

    public var title: String {
        switch self {
        case .nlSentenceEmbedding: "On-Device Sentence Embedding"
        case .nlWordEmbedding: "On-Device Word Embedding"
        case .lexicalBM25: "On-Device Lexical BM25"
        }
    }
}

public struct SemanticSearchResult: Equatable, Identifiable, Sendable {
    public var id: UUID { cueID }
    public var cueID: UUID
    public var episodeID: UUID
    public var episodeTitle: String
    public var source: SeasonEpisodeSource
    public var timestampMs: Int
    public var speakerLabel: String?
    public var matchedText: String
    public var score: Double
    public var mode: SemanticSearchMode

    public init(
        cueID: UUID,
        episodeID: UUID,
        episodeTitle: String,
        source: SeasonEpisodeSource,
        timestampMs: Int,
        speakerLabel: String?,
        matchedText: String,
        score: Double,
        mode: SemanticSearchMode
    ) {
        self.cueID = cueID
        self.episodeID = episodeID
        self.episodeTitle = episodeTitle
        self.source = source
        self.timestampMs = max(0, timestampMs)
        self.speakerLabel = speakerLabel
        self.matchedText = matchedText
        self.score = score
        self.mode = mode
    }
}

/// 100% on-device semantic subtitle search across all cues in an episode or season.
/// Prefers Apple's `NaturalLanguage` `NLEmbedding.sentenceEmbedding(for:)`, falling back automatically
/// to `NLEmbedding.wordEmbedding(for:)` averaged vectors and deterministic BM25 + lexical scoring
/// whenever an `NLEmbedding` language asset is unavailable. Zero network access.
public enum LocalSemanticSubtitleSearchEngine: Sendable {
    public static func search(
        query: String,
        in documents: [SemanticSearchCueDocument],
        filter: SemanticSearchFilter = .none,
        limit: Int = 50,
        allowNLEmbeddings: Bool = true
    ) -> [SemanticSearchResult] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { return [] }

        let filtered = documents.filter { doc in
            if filter.approvedOnly && !doc.isApproved { return false }
            if let ep = filter.episodeID, doc.episodeID != ep { return false }
            if let speakerFilter = filter.speaker {
                guard let sp = doc.speakerLabel,
                      sp.localizedCaseInsensitiveContains(speakerFilter) else { return false }
            }
            return !doc.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || (doc.sourceText?.isEmpty == false)
        }
        guard !filtered.isEmpty else { return [] }

        let visibleTexts = filtered.map { doc -> String in
            let primary = ASSTextLexer.visibleLines(doc.text).joined(separator: " ")
            if let src = doc.sourceText, !src.isEmpty {
                return "\(primary) \(src)"
            }
            return primary
        }

        // Always compute deterministic BM25 + lexical token/ngram scores.
        let lexicalScores = bm25LexicalScores(query: trimmedQuery, texts: visibleTexts)

        // Attempt on-device NaturalLanguage embeddings (zero network downloads).
        var mode: SemanticSearchMode = .lexicalBM25
        var semanticScores: [Double]?
        if allowNLEmbeddings {
            let language = detectedLanguage(for: trimmedQuery)
            if let sentenceEmbedding = NLEmbedding.sentenceEmbedding(for: language),
               let qVec = sentenceEmbedding.vector(for: trimmedQuery)
            {
                mode = .nlSentenceEmbedding
                semanticScores = visibleTexts.map { text in
                    guard let dVec = sentenceEmbedding.vector(for: text) else { return 0.0 }
                    return max(0.0, cosineSimilarity(qVec, dVec))
                }
            } else if let wordEmbedding = NLEmbedding.wordEmbedding(for: language),
                      let qVec = averagedWordVector(for: trimmedQuery, using: wordEmbedding)
            {
                mode = .nlWordEmbedding
                semanticScores = visibleTexts.map { text in
                    guard let dVec = averagedWordVector(for: text, using: wordEmbedding) else { return 0.0 }
                    return max(0.0, cosineSimilarity(qVec, dVec))
                }
            }
        }

        let normalizedQuery = SeasonTranslationMemoryEngine.normalize(trimmedQuery)
        var results: [SemanticSearchResult] = []
        results.reserveCapacity(filtered.count)

        for (index, doc) in filtered.enumerated() {
            if Task.isCancelled { break }
            let lex = lexicalScores[index]
            let sem = semanticScores?[index] ?? 0
            let exactSubstring = SeasonTranslationMemoryEngine.normalize(visibleTexts[index])
                .contains(normalizedQuery)

            let combined: Double
            if semanticScores != nil {
                combined = min(1.0, (0.62 * sem + 0.38 * lex) + (exactSubstring ? 0.15 : 0.0))
            } else {
                combined = min(1.0, lex + (exactSubstring ? 0.15 : 0.0))
            }

            // Require meaningful signal: either lexical overlap or strong semantic alignment.
            let minThreshold = semanticScores != nil ? 0.22 : 0.08
            guard combined >= minThreshold else { continue }

            results.append(
                SemanticSearchResult(
                    cueID: doc.id,
                    episodeID: doc.episodeID,
                    episodeTitle: doc.episodeTitle,
                    source: doc.source,
                    timestampMs: doc.timestampMs,
                    speakerLabel: doc.speakerLabel,
                    matchedText: ASSTextLexer.visibleLines(doc.text).joined(separator: " "),
                    score: combined,
                    mode: mode
                )
            )
        }

        return Array(
            results
                .sorted { lhs, rhs in
                    if abs(lhs.score - rhs.score) > 1e-6 { return lhs.score > rhs.score }
                    let ep = lhs.episodeTitle.localizedStandardCompare(rhs.episodeTitle)
                    if ep != .orderedSame { return ep == .orderedAscending }
                    if lhs.timestampMs != rhs.timestampMs { return lhs.timestampMs < rhs.timestampMs }
                    return lhs.cueID.uuidString < rhs.cueID.uuidString
                }
                .prefix(max(1, limit))
        )
    }

    // MARK: - On-Device Embedding & BM25 Helpers

    private static func detectedLanguage(for text: String) -> NLLanguage {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        return recognizer.dominantLanguage ?? .english
    }

    private static func averagedWordVector(for text: String, using embedding: NLEmbedding) -> [Double]? {
        let tokens = tokenize(text)
        guard !tokens.isEmpty else { return nil }
        var sum: [Double]?
        var count = 0
        for token in tokens {
            guard let vec = embedding.vector(for: token) else { continue }
            if sum == nil {
                sum = vec
            } else if var acc = sum, acc.count == vec.count {
                for i in 0..<acc.count { acc[i] += vec[i] }
                sum = acc
            }
            count += 1
        }
        guard let sum, count > 0 else { return nil }
        let inv = 1.0 / Double(count)
        return sum.map { $0 * inv }
    }

    private static func cosineSimilarity(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot = 0.0
        var normA = 0.0
        var normB = 0.0
        for i in 0..<a.count {
            dot += a[i] * b[i]
            normA += a[i] * a[i]
            normB += b[i] * b[i]
        }
        let denom = normA.squareRoot() * normB.squareRoot()
        guard denom > 0 else { return 0 }
        return max(-1.0, min(1.0, dot / denom))
    }

    private static func bm25LexicalScores(query: String, texts: [String]) -> [Double] {
        let queryTokens = tokenize(query)
        let queryNorm = SeasonTranslationMemoryEngine.normalize(query)
        let queryBigrams = Set(SeasonTranslationMemoryEngine.characterBigrams(Array(queryNorm)))
        let docTokenLists = texts.map(tokenize)
        let n = Double(texts.count)
        let avgLen = max(1.0, Double(docTokenLists.reduce(0) { $0 + $1.count }) / max(1.0, n))

        // Document frequency per query token (with stem/prefix tolerance for inflections).
        var df: [String: Int] = [:]
        for qToken in Set(queryTokens) {
            var count = 0
            for tokens in docTokenLists {
                if tokens.contains(where: { tokenMatches($0, qToken) }) {
                    count += 1
                }
            }
            df[qToken] = count
        }

        let k1 = 1.5
        let b = 0.75
        var rawScores: [Double] = []
        rawScores.reserveCapacity(texts.count)
        var maxBM25 = 0.0

        for tokens in docTokenLists {
            let dl = Double(tokens.count)
            var score = 0.0
            for qToken in queryTokens {
                let tf = Double(tokens.count(where: { tokenMatches($0, qToken) }))
                guard tf > 0 else { continue }
                let docFreq = Double(df[qToken] ?? 0)
                let idf = log(((n - docFreq + 0.5) / (docFreq + 0.5)) + 1.0)
                let denom = tf + k1 * (1.0 - b + b * (dl / avgLen))
                score += idf * ((tf * (k1 + 1.0)) / max(0.001, denom))
            }
            rawScores.append(score)
            if score > maxBM25 { maxBM25 = score }
        }

        return zip(rawScores, texts).map { bm25, text in
            let normalizedBM25 = maxBM25 > 0 ? (bm25 / maxBM25) : 0.0
            let docNorm = SeasonTranslationMemoryEngine.normalize(text)
            let docBigrams = Set(SeasonTranslationMemoryEngine.characterBigrams(Array(docNorm)))
            let ngramOverlap: Double = {
                guard !queryBigrams.isEmpty, !docBigrams.isEmpty else { return 0 }
                let inter = queryBigrams.intersection(docBigrams).count
                return Double(inter) / Double(queryBigrams.count)
            }()
            // Blend normalized BM25 with character-bigram recall so CJK substrings and partial stems rank cleanly.
            return min(1.0, 0.75 * normalizedBM25 + 0.25 * ngramOverlap)
        }
    }

    private static let stopWords: Set<String> = [
        "a", "an", "and", "are", "as", "at", "be", "but", "by", "for", "from",
        "in", "is", "it", "of", "on", "or", "that", "the", "this", "to", "was", "with",
    ]

    private static func tokenize(_ text: String) -> [String] {
        let normalized = SeasonTranslationMemoryEngine.normalize(text)
        guard !normalized.isEmpty else { return [] }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = normalized
        var tokens: [String] = []
        tokenizer.enumerateTokens(in: normalized.startIndex..<normalized.endIndex) { range, _ in
            let token = String(normalized[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !token.isEmpty, !stopWords.contains(token) {
                tokens.append(token)
            }
            return true
        }
        if tokens.isEmpty {
            return normalized.split(separator: " ").map(String.init)
        }
        return tokens
    }

    private static func tokenMatches(_ docToken: String, _ queryToken: String) -> Bool {
        if docToken == queryToken { return true }
        // Prefix-stem match for common inflections (e.g. "betray" <-> "betrayed" / "betrayal").
        if docToken.count >= 4 && queryToken.count >= 4 {
            if docToken.hasPrefix(queryToken) || queryToken.hasPrefix(docToken) {
                return true
            }
            let stemA = docToken.prefix(min(docToken.count, 5))
            let stemB = queryToken.prefix(min(queryToken.count, 5))
            if stemA == stemB && stemA.count >= 5 {
                return true
            }
        }
        return false
    }
}

private extension String {
    var nonEmptyOrNil: String? { isEmpty ? nil : self }
}
