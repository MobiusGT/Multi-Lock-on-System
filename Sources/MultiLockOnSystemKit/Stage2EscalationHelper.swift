import Foundation

/// Discrete confidence tier used by `Stage2EscalationHelper` to isolate weak Stage 2 OCR cues.
public enum Stage2ConfidenceTier: String, CaseIterable, Codable, Equatable, Sendable {
    case low
    case medium
    case high

    public init(score: Double) {
        if !score.isFinite || score < 0.72 {
            self = .low
        } else if score < 0.88 {
            self = .medium
        } else {
            self = .high
        }
    }
}

/// Configuration controlling optional Stage 2 low-confidence escalation to a stronger fallback model.
public struct Stage2EscalationConfig: Equatable, Codable, Sendable {
    public var enabled: Bool
    public var providerID: String
    public var modelID: String
    public var maxCuesPerEpisode: Int

    public init(
        enabled: Bool = false,
        providerID: String = Stage2VisionEngine.geminiAPI.rawValue,
        modelID: String = GeminiModelCatalog.defaultQAModelID,
        maxCuesPerEpisode: Int = 40
    ) {
        self.enabled = enabled
        self.providerID = providerID
        self.modelID = modelID
        self.maxCuesPerEpisode = min(max(1, maxCuesPerEpisode), 200)
    }
}

/// Pure value-type cue candidate evaluated by `Stage2EscalationHelper`.
public struct Stage2EscalationCandidate: Identifiable, Equatable, Sendable {
    public var id: String
    public var confidence: Stage2ConfidenceTier
    public var confidenceScore: Double
    public var isTextClipped: Bool
    public var isNoise: Bool
    public var stage1Text: String
    public var stage2Text: String

    public init(
        id: String,
        confidence: Stage2ConfidenceTier,
        confidenceScore: Double? = nil,
        isTextClipped: Bool = false,
        isNoise: Bool = false,
        stage1Text: String = "",
        stage2Text: String = ""
    ) {
        self.id = id
        self.confidence = confidence
        if let confidenceScore {
            self.confidenceScore = confidenceScore.isFinite ? min(max(0.0, confidenceScore), 1.0) : 0
            if !confidenceScore.isFinite { self.confidence = .low }
        } else {
            switch confidence {
            case .low: self.confidenceScore = 0.50
            case .medium: self.confidenceScore = 0.80
            case .high: self.confidenceScore = 0.96
            }
        }
        self.isTextClipped = isTextClipped
        self.isNoise = isNoise
        self.stage1Text = stage1Text
        self.stage2Text = stage2Text
    }

    public init(
        id: String,
        confidenceScore: Double,
        isTextClipped: Bool = false,
        isNoise: Bool = false,
        stage1Text: String = "",
        stage2Text: String = ""
    ) {
        self.init(
            id: id,
            confidence: Stage2ConfidenceTier(score: confidenceScore),
            confidenceScore: confidenceScore,
            isTextClipped: isTextClipped,
            isNoise: isNoise,
            stage1Text: stage1Text,
            stage2Text: stage2Text
        )
    }
}

/// Deterministic Stage 2 low-confidence escalation selector capping runaway API spend per episode.
public enum Stage2EscalationHelper: Sendable {
    /// Returns *only* cue IDs that warrant re-verification by a stronger fallback model:
    /// - `confidence == .low`, OR
    /// - post-retry `isTextClipped == true`, OR
    /// - severe Stage 1 vs. Stage 2 disagreement (similarity `< 0.42` or Stage 2 dropped substantial text).
    ///
    /// Never selects clean high/medium-confidence cues, returns `[]` if escalation is disabled or targets
    /// the same `(providerID, modelID)` as primary Stage 2, and prioritizes worst cues up to `maxCuesPerEpisode`.
    public static func selectEscalationCueIDs(
        from candidates: [Stage2EscalationCandidate],
        primaryProviderID: String,
        primaryModelID: String,
        config: Stage2EscalationConfig
    ) -> [String] {
        guard config.enabled, config.maxCuesPerEpisode > 0 else { return [] }

        let targetProvider = config.providerID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let targetModel = config.modelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let primaryProvider = primaryProviderID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let primaryModel = primaryModelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        guard !targetProvider.isEmpty, !targetModel.isEmpty else { return [] }
        if targetProvider == primaryProvider && targetModel == primaryModel {
            return []
        }

        struct ScoredCandidate {
            let id: String
            let priorityRank: Int
            let confidenceScore: Int
            let similarity: Int
            let originalOrder: Int
        }

        func quantize(_ value: Double) -> Int {
            value.isFinite ? Int((min(1, max(0, value)) * 1000).rounded()) : 0
        }
        var seen = Set<String>()
        var eligible: [ScoredCandidate] = []
        for (idx, item) in candidates.enumerated() {
            guard !item.isNoise, !item.id.isEmpty, seen.insert(item.id).inserted else { continue }

            let sim = normalizedSimilarity(item.stage1Text, item.stage2Text)
            let isSevereDisagreement = hasSevereDisagreement(
                stage1Text: item.stage1Text,
                stage2Text: item.stage2Text,
                similarity: sim
            )
            let isLow = !item.confidenceScore.isFinite || item.confidence == .low
            let isClipped = item.isTextClipped

            guard isLow || isClipped || isSevereDisagreement else {
                continue
            }

            // Priority order: clipped + low (0) > clipped (1) > low (2) > severe disagreement only (3)
            let rank: Int
            if isClipped && isLow {
                rank = 0
            } else if isClipped {
                rank = 1
            } else if isLow {
                rank = 2
            } else {
                rank = 3
            }

            eligible.append(
                ScoredCandidate(
                    id: item.id,
                    priorityRank: rank,
                    confidenceScore: quantize(item.confidenceScore),
                    similarity: quantize(sim),
                    originalOrder: idx
                )
            )
        }

        eligible.sort { lhs, rhs in
            if lhs.priorityRank != rhs.priorityRank { return lhs.priorityRank < rhs.priorityRank }
            if lhs.confidenceScore != rhs.confidenceScore {
                return lhs.confidenceScore < rhs.confidenceScore
            }
            if lhs.similarity != rhs.similarity {
                return lhs.similarity < rhs.similarity
            }
            return lhs.originalOrder < rhs.originalOrder
        }

        return Array(eligible.prefix(config.maxCuesPerEpisode).map(\.id))
    }

    public static func hasSevereDisagreement(
        stage1Text: String,
        stage2Text: String,
        similarity: Double? = nil
    ) -> Bool {
        let s1 = normalizeForComparison(stage1Text)
        let s2 = normalizeForComparison(stage2Text)
        // Missing-line probe where Stage 1 was intentionally empty is not a disagreement
        guard s1.count >= 4 else { return false }
        if s2.isEmpty { return true }
        let sim = similarity ?? normalizedSimilarity(s1, s2)
        return sim < 0.42
    }

    public static func normalizedSimilarity(_ lhs: String, _ rhs: String) -> Double {
        let a = Array(normalizeForComparison(lhs))
        let b = Array(normalizeForComparison(rhs))
        if a.isEmpty && b.isEmpty { return 1.0 }
        let maxLen = max(a.count, b.count)
        guard maxLen > 0 else { return 1.0 }
        let dist = levenshtein(a, b)
        return max(0.0, 1.0 - (Double(dist) / Double(maxLen)))
    }

    private static func normalizeForComparison(_ raw: String) -> String {
        raw.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        var curr = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            curr[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[b.count]
    }
}
