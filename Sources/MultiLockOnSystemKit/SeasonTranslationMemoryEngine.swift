import CryptoKit
import Foundation

// MARK: - 12-20a-2 Context-Aware Season Translation Memory & Decision History

/// Kind of recurring line remembered in a show's local Translation Memory.
public enum TranslationMemoryKind: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case dialogue
    case catchphrase
    case recap
    case preview

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dialogue: "Dialogue"
        case .catchphrase: "Catchphrase"
        case .recap: "Recap"
        case .preview: "Preview"
        }
    }
}

/// One prior translated line persisted inside a Show Preset's local Translation Memory.
/// Purely local, zero-cloud, and strictly opt-in when suggested.
public struct TranslationMemoryEntry: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    /// Original JP / source line (trimmed; matching uses normalized text).
    public var sourceText: String
    /// Chosen English / target translation.
    public var translatedText: String
    public var speakerLabel: String?
    public var prevSourceContext: String?
    public var nextSourceContext: String?
    public var episodeTitle: String
    public var timestampMs: Int
    /// Highest-confidence pool restricted to reviewed, verified, or user-approved lines.
    public var isTrustedApproved: Bool
    public var kind: TranslationMemoryKind
    public var updatedAtMs: Int64

    public init(
        id: UUID = UUID(),
        sourceText: String,
        translatedText: String,
        speakerLabel: String? = nil,
        prevSourceContext: String? = nil,
        nextSourceContext: String? = nil,
        episodeTitle: String,
        timestampMs: Int,
        isTrustedApproved: Bool = false,
        kind: TranslationMemoryKind = .dialogue,
        updatedAtMs: Int64 = EpisodeCheckpoint.milliseconds(since1970: .now)
    ) {
        self.id = id
        self.sourceText = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.translatedText = translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
        self.speakerLabel = Self.cleanedOptional(speakerLabel)
        self.prevSourceContext = Self.cleanedOptional(prevSourceContext)
        self.nextSourceContext = Self.cleanedOptional(nextSourceContext)
        self.episodeTitle = episodeTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.timestampMs = max(0, timestampMs)
        self.isTrustedApproved = isTrustedApproved
        self.kind = kind
        self.updatedAtMs = updatedAtMs
    }

    private enum CodingKeys: String, CodingKey {
        case id, sourceText, translatedText, speakerLabel, prevSourceContext, nextSourceContext
        case episodeTitle, timestampMs, isTrustedApproved, kind, updatedAtMs
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let rawKind = try c.decodeIfPresent(String.self, forKey: .kind) ?? ""
        self.init(
            id: try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID(),
            sourceText: try c.decodeIfPresent(String.self, forKey: .sourceText) ?? "",
            translatedText: try c.decodeIfPresent(String.self, forKey: .translatedText) ?? "",
            speakerLabel: try c.decodeIfPresent(String.self, forKey: .speakerLabel),
            prevSourceContext: try c.decodeIfPresent(String.self, forKey: .prevSourceContext),
            nextSourceContext: try c.decodeIfPresent(String.self, forKey: .nextSourceContext),
            episodeTitle: try c.decodeIfPresent(String.self, forKey: .episodeTitle) ?? "",
            timestampMs: try c.decodeIfPresent(Int.self, forKey: .timestampMs) ?? 0,
            isTrustedApproved: try c.decodeIfPresent(Bool.self, forKey: .isTrustedApproved) ?? false,
            kind: TranslationMemoryKind(rawValue: rawKind) ?? .dialogue,
            updatedAtMs: try c.decodeIfPresent(Int64.self, forKey: .updatedAtMs) ?? 0
        )
    }

    private static func cleanedOptional(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}

/// Suppresses a specific `(source, translation)` suggestion after a user manually dismisses it.
public struct RejectedTMSuggestion: Codable, Equatable, Hashable, Sendable {
    public var sourceTextHash: String
    public var translatedTextHash: String

    public init(sourceTextHash: String, translatedTextHash: String) {
        self.sourceTextHash = sourceTextHash.lowercased()
        self.translatedTextHash = translatedTextHash.lowercased()
    }

    public static func make(sourceText: String, translatedText: String) -> RejectedTMSuggestion {
        RejectedTMSuggestion(
            sourceTextHash: SeasonTranslationMemoryEngine.hashText(sourceText),
            translatedTextHash: SeasonTranslationMemoryEngine.hashText(translatedText)
        )
    }
}

/// Per-ShowPreset local Translation Memory and dismissed-suggestion ledger.
/// Persisted in `ShowPreset.translationMemoryJSON`, `.zgmfx` (Same Episode + Season Carryover),
/// and `ShowPresetBundle`. Never invalidates Stage 1–3.5 extraction caches or `MasteringFingerprint`.
public struct SeasonTranslationMemory: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var entries: [TranslationMemoryEntry]
    public var rejectedSuggestions: [RejectedTMSuggestion]

    public static let empty = SeasonTranslationMemory()

    public var isEmpty: Bool { entries.isEmpty && rejectedSuggestions.isEmpty }

    public init(
        schemaVersion: Int = SeasonTranslationMemory.currentSchemaVersion,
        entries: [TranslationMemoryEntry] = [],
        rejectedSuggestions: [RejectedTMSuggestion] = []
    ) {
        self.schemaVersion = schemaVersion
        self.entries = entries
        self.rejectedSuggestions = rejectedSuggestions
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, entries, rejectedSuggestions
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        entries = try c.decodeIfPresent([TranslationMemoryEntry].self, forKey: .entries) ?? []
        rejectedSuggestions = try c.decodeIfPresent([RejectedTMSuggestion].self, forKey: .rejectedSuggestions) ?? []
    }

    public func isRejected(sourceText: String, translatedText: String) -> Bool {
        let target = RejectedTMSuggestion.make(sourceText: sourceText, translatedText: translatedText)
        return rejectedSuggestions.contains(target)
    }

    public mutating func reject(sourceText: String, translatedText: String) {
        let target = RejectedTMSuggestion.make(sourceText: sourceText, translatedText: translatedText)
        if !rejectedSuggestions.contains(target) {
            rejectedSuggestions.append(target)
        }
    }

    public mutating func unreject(sourceText: String, translatedText: String) {
        let target = RejectedTMSuggestion.make(sourceText: sourceText, translatedText: translatedText)
        rejectedSuggestions.removeAll { $0 == target }
    }

    /// Inserts or updates a memory entry, collapsing exact same-episode/timestamp/source updates cleanly.
    public mutating func upsert(_ entry: TranslationMemoryEntry) {
        let normSource = SeasonTranslationMemoryEngine.normalize(entry.sourceText)
        guard !normSource.isEmpty, !entry.translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        if let idx = entries.firstIndex(where: { existing in
            existing.id == entry.id || (
                existing.episodeTitle.caseInsensitiveCompare(entry.episodeTitle) == .orderedSame
                    && abs(existing.timestampMs - entry.timestampMs) <= 250
                    && SeasonTranslationMemoryEngine.normalize(existing.sourceText) == normSource
            )
        }) {
            var updated = entry
            updated.id = entries[idx].id
            updated.isTrustedApproved = entries[idx].isTrustedApproved || entry.isTrustedApproved
            entries[idx] = updated
        } else {
            entries.append(entry)
        }
    }

    /// Merges incoming Season Carryover memory without discarding local entries or dismissals.
    public func mergingCarryover(from incoming: SeasonTranslationMemory) -> SeasonTranslationMemory {
        var merged = self
        for entry in incoming.entries {
            let normSource = SeasonTranslationMemoryEngine.normalize(entry.sourceText)
            let normTrans = SeasonTranslationMemoryEngine.normalize(entry.translatedText)
            guard !normSource.isEmpty, !normTrans.isEmpty else { continue }
            let duplicate = merged.entries.contains { existing in
                existing.id == entry.id || (
                    existing.episodeTitle.caseInsensitiveCompare(entry.episodeTitle) == .orderedSame
                        && abs(existing.timestampMs - entry.timestampMs) <= 250
                        && SeasonTranslationMemoryEngine.normalize(existing.sourceText) == normSource
                        && SeasonTranslationMemoryEngine.normalize(existing.translatedText) == normTrans
                )
            }
            if !duplicate {
                merged.entries.append(entry)
            }
        }
        var seenRejects = Set(merged.rejectedSuggestions)
        for reject in incoming.rejectedSuggestions where seenRejects.insert(reject).inserted {
            merged.rejectedSuggestions.append(reject)
        }
        return merged
    }
}

// MARK: - Lookup Models

public enum TranslationMemoryMatchTier: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case exact
    case contextMatch
    case highFuzzy

    public var title: String {
        switch self {
        case .exact: "Exact"
        case .contextMatch: "Context Match"
        case .highFuzzy: "High Fuzzy"
        }
    }

    public var symbolName: String {
        switch self {
        case .exact: "checkmark.seal.fill"
        case .contextMatch: "text.bubble.fill"
        case .highFuzzy: "sparkles"
        }
    }
}

/// One prior season appearance in the Translation Decision History for a source line.
public struct TranslationMemoryAppearance: Equatable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var episodeTitle: String
    public var timestampMs: Int
    public var translatedText: String
    public var speakerLabel: String?
    public var isTrustedApproved: Bool
    public var kind: TranslationMemoryKind

    public init(
        id: UUID,
        episodeTitle: String,
        timestampMs: Int,
        translatedText: String,
        speakerLabel: String? = nil,
        isTrustedApproved: Bool = false,
        kind: TranslationMemoryKind = .dialogue
    ) {
        self.id = id
        self.episodeTitle = episodeTitle
        self.timestampMs = max(0, timestampMs)
        self.translatedText = translatedText
        self.speakerLabel = speakerLabel
        self.isTrustedApproved = isTrustedApproved
        self.kind = kind
    }

    /// Compact formatted line, e.g. `E02 · 08:14 — "You're impossible."`.
    public var formattedLine: String {
        let time = SeasonTranslationMemoryEngine.formatCompactTimestamp(timestampMs)
        let prefix = episodeTitle.isEmpty ? time : "\(episodeTitle) · \(time)"
        return "\(prefix) — \"\(translatedText)\""
    }
}

/// Multi-episode decision trail showing every prior translation chosen for a source line.
public struct TranslationDecisionHistory: Equatable, Sendable {
    public var normalizedSourceText: String
    public var appearances: [TranslationMemoryAppearance]

    public init(normalizedSourceText: String, appearances: [TranslationMemoryAppearance]) {
        self.normalizedSourceText = normalizedSourceText
        self.appearances = appearances
    }

    public var distinctTranslations: [String] {
        var seen: Set<String> = []
        var unique: [String] = []
        for item in appearances {
            if seen.insert(item.translatedText).inserted {
                unique.append(item.translatedText)
            }
        }
        return unique
    }

    /// True when the show used more than one wording across prior episodes.
    public var hasVariation: Bool { distinctTranslations.count > 1 }
    public var isEmpty: Bool { appearances.isEmpty }
}

/// One ranked suggestion from `SeasonTranslationMemoryEngine.lookup`.
public struct TranslationMemoryMatch: Equatable, Identifiable, Sendable {
    public var id: UUID { entry.id }
    public var entry: TranslationMemoryEntry
    public var tier: TranslationMemoryMatchTier
    /// Pure text similarity in `0...1`.
    public var similarity: Double
    /// Combined ranking score including speaker, adjacent-context, and trusted-approval bonuses.
    public var score: Double
    public var speakerMatched: Bool
    public var contextMatched: Bool
    public var occurrenceCount: Int

    public init(
        entry: TranslationMemoryEntry,
        tier: TranslationMemoryMatchTier,
        similarity: Double,
        score: Double,
        speakerMatched: Bool,
        contextMatched: Bool,
        occurrenceCount: Int = 1
    ) {
        self.entry = entry
        self.tier = tier
        self.similarity = similarity
        self.score = score
        self.speakerMatched = speakerMatched
        self.contextMatched = contextMatched
        self.occurrenceCount = max(1, occurrenceCount)
    }
}

public struct TranslationMemoryQuery: Equatable, Sendable {
    public var sourceText: String
    public var speakerLabel: String?
    public var prevSourceContext: String?
    public var nextSourceContext: String?
    public var excludeEpisodeTitle: String?
    public var excludeTimestampMs: Int?

    public init(
        sourceText: String,
        speakerLabel: String? = nil,
        prevSourceContext: String? = nil,
        nextSourceContext: String? = nil,
        excludeEpisodeTitle: String? = nil,
        excludeTimestampMs: Int? = nil
    ) {
        self.sourceText = sourceText
        self.speakerLabel = speakerLabel
        self.prevSourceContext = prevSourceContext
        self.nextSourceContext = nextSourceContext
        self.excludeEpisodeTitle = excludeEpisodeTitle
        self.excludeTimestampMs = excludeTimestampMs
    }
}

public struct TranslationMemoryLookupResult: Equatable, Sendable {
    public var matches: [TranslationMemoryMatch]
    public var decisionHistory: TranslationDecisionHistory

    public static let empty = TranslationMemoryLookupResult(
        matches: [],
        decisionHistory: TranslationDecisionHistory(normalizedSourceText: "", appearances: [])
    )

    public var topMatch: TranslationMemoryMatch? { matches.first }
    public var isEmpty: Bool { matches.isEmpty }

    public init(matches: [TranslationMemoryMatch], decisionHistory: TranslationDecisionHistory) {
        self.matches = matches
        self.decisionHistory = decisionHistory
    }
}

// MARK: - Pure-Swift Lookup Engine

public enum SeasonTranslationMemoryEngine: Sendable {
    public static let defaultMinimumSimilarity: Double = 0.72
    public static let speakerMatchBonus: Double = 0.08
    public static let adjacentContextBonus: Double = 0.07
    public static let trustedApprovalBonus: Double = 0.12

    /// Strips ASS `{…}` overrides, turns `\N`/`\n` into spaces, applies NFKC width folding,
    /// lowercases, and strips decorative punctuation so equivalent source lines match reliably.
    public static func normalize(_ text: String) -> String {
        let visible = ASSTextLexer.visibleLines(text).joined(separator: " ")
        let folded = visible.precomposedStringWithCompatibilityMapping.lowercased()
        var out = String.UnicodeScalarView()
        var previousWasSpace = true
        for scalar in folded.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar) {
                if !previousWasSpace {
                    out.append(" ")
                    previousWasSpace = true
                }
            } else if CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar) {
                // Keep internal apostrophes for Latin contractions; skip decorative punctuation.
                if scalar == "'" {
                    out.append(scalar)
                    previousWasSpace = false
                }
            } else {
                out.append(scalar)
                previousWasSpace = false
            }
        }
        return String(out).trimmingCharacters(in: .whitespaces)
    }

    public static func hashText(_ text: String) -> String {
        let canonical = normalize(text)
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Formats `ms` as `MM:SS` under one hour and `H:MM:SS` at or above one hour.
    public static func formatCompactTimestamp(_ ms: Int) -> String {
        let totalSeconds = max(0, ms) / 1_000
        let hours = totalSeconds / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Pure-Swift normalized similarity in `0...1` supporting CJK (character bigrams + Levenshtein)
    /// and Latin / space-separated scripts (word Dice + Levenshtein).
    public static func similarity(_ lhs: String, _ rhs: String) -> Double {
        let a = normalize(lhs)
        let b = normalize(rhs)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1.0 }

        let charsA = Array(a)
        let charsB = Array(b)
        let maxLen = max(charsA.count, charsB.count)
        let editDistance = levenshteinDistance(charsA, charsB)
        let editSim = max(0.0, 1.0 - Double(editDistance) / Double(max(1, maxLen)))

        let bigramSim = diceCoefficient(characterBigrams(charsA), characterBigrams(charsB))

        let wordsA = a.split(separator: " ").map(String.init)
        let wordsB = b.split(separator: " ").map(String.init)
        if wordsA.count > 1 || wordsB.count > 1 {
            let wordSim = diceCoefficient(wordsA, wordsB)
            return min(1.0, max(0.0, 0.45 * editSim + 0.35 * wordSim + 0.20 * bigramSim))
        }
        return min(1.0, max(0.0, 0.55 * editSim + 0.45 * bigramSim))
    }

    /// Ranks local Translation Memory matches for `query` and builds the multi-episode Decision History.
    public static func lookup(
        _ query: TranslationMemoryQuery,
        in memory: SeasonTranslationMemory,
        minimumSimilarity: Double = defaultMinimumSimilarity,
        limit: Int = 5
    ) -> TranslationMemoryLookupResult {
        let normalizedQuery = normalize(query.sourceText)
        guard !normalizedQuery.isEmpty, !memory.entries.isEmpty else { return .empty }

        let rejected = Set(memory.rejectedSuggestions)
        let queryHash = hashText(query.sourceText)
        let querySpeaker = query.speakerLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let queryPrev = query.prevSourceContext.map(normalize)
        let queryNext = query.nextSourceContext.map(normalize)

        struct Candidate {
            let entry: TranslationMemoryEntry
            let tier: TranslationMemoryMatchTier
            let similarity: Double
            let score: Double
            let speakerMatched: Bool
            let contextMatched: Bool
        }

        var candidates: [Candidate] = []
        var historyAppearances: [TranslationMemoryAppearance] = []

        for entry in memory.entries {
            if let excludeEpisode = query.excludeEpisodeTitle,
               let excludeTs = query.excludeTimestampMs,
               entry.episodeTitle.caseInsensitiveCompare(excludeEpisode) == .orderedSame,
               abs(entry.timestampMs - excludeTs) <= 250
            {
                continue
            }

            let entryNorm = normalize(entry.sourceText)
            guard !entryNorm.isEmpty, !entry.translatedText.isEmpty else { continue }

            let textSim = entryNorm == normalizedQuery ? 1.0 : similarity(entryNorm, normalizedQuery)
            guard textSim >= minimumSimilarity else { continue }

            // Record every matching prior appearance in Decision History (even if one wording was dismissed).
            historyAppearances.append(
                TranslationMemoryAppearance(
                    id: entry.id,
                    episodeTitle: entry.episodeTitle,
                    timestampMs: entry.timestampMs,
                    translatedText: entry.translatedText,
                    speakerLabel: entry.speakerLabel,
                    isTrustedApproved: entry.isTrustedApproved,
                    kind: entry.kind
                )
            )

            // Suppress manually dismissed (source, translation) suggestions from actionable recommendations.
            let pair = RejectedTMSuggestion(
                sourceTextHash: queryHash,
                translatedTextHash: hashText(entry.translatedText)
            )
            let entryPair = RejectedTMSuggestion(
                sourceTextHash: hashText(entry.sourceText),
                translatedTextHash: hashText(entry.translatedText)
            )
            if rejected.contains(pair) || rejected.contains(entryPair) {
                continue
            }

            let speakerMatched: Bool = {
                guard let qs = querySpeaker, !qs.isEmpty,
                      let es = entry.speakerLabel?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                      !es.isEmpty
                else { return false }
                return qs == es
            }()

            let prevMatched: Bool = {
                guard let qp = queryPrev, !qp.isEmpty,
                      let ep = entry.prevSourceContext.map(normalize), !ep.isEmpty
                else { return false }
                return similarity(qp, ep) >= 0.70
            }()

            let nextMatched: Bool = {
                guard let qn = queryNext, !qn.isEmpty,
                      let en = entry.nextSourceContext.map(normalize), !en.isEmpty
                else { return false }
                return similarity(qn, en) >= 0.70
            }()

            let contextMatched = prevMatched || nextMatched
            var score = textSim
            if speakerMatched { score += speakerMatchBonus }
            if prevMatched { score += adjacentContextBonus }
            if nextMatched { score += adjacentContextBonus }
            if entry.isTrustedApproved { score += trustedApprovalBonus }

            let tier: TranslationMemoryMatchTier = if textSim >= 0.999 {
                .exact
            } else if (contextMatched || speakerMatched) && textSim >= 0.75 {
                .contextMatch
            } else {
                .highFuzzy
            }

            candidates.append(
                Candidate(
                    entry: entry,
                    tier: tier,
                    similarity: textSim,
                    score: score,
                    speakerMatched: speakerMatched,
                    contextMatched: contextMatched
                )
            )
        }

        // Order Decision History chronologically by episode (natural alphanumeric) then timestamp.
        historyAppearances.sort { lhs, rhs in
            let ep = lhs.episodeTitle.localizedStandardCompare(rhs.episodeTitle)
            if ep != .orderedSame { return ep == .orderedAscending }
            if lhs.timestampMs != rhs.timestampMs { return lhs.timestampMs < rhs.timestampMs }
            return lhs.id.uuidString < rhs.id.uuidString
        }

        // Collapse duplicate identical translations, keeping the highest-scoring representative and occurrence count.
        var grouped: [String: (best: Candidate, count: Int)] = [:]
        for candidate in candidates {
            let key = candidate.entry.translatedText
            if let existing = grouped[key] {
                let better: Bool = if candidate.score != existing.best.score {
                    candidate.score > existing.best.score
                } else if candidate.entry.isTrustedApproved != existing.best.entry.isTrustedApproved {
                    candidate.entry.isTrustedApproved
                } else {
                    candidate.entry.updatedAtMs > existing.best.entry.updatedAtMs
                }
                grouped[key] = (better ? candidate : existing.best, existing.count + 1)
            } else {
                grouped[key] = (candidate, 1)
            }
        }

        let sortedMatches = grouped.values
            .sorted { lhs, rhs in
                if lhs.best.score != rhs.best.score { return lhs.best.score > rhs.best.score }
                if lhs.best.entry.isTrustedApproved != rhs.best.entry.isTrustedApproved {
                    return lhs.best.entry.isTrustedApproved
                }
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                if lhs.best.entry.updatedAtMs != rhs.best.entry.updatedAtMs {
                    return lhs.best.entry.updatedAtMs > rhs.best.entry.updatedAtMs
                }
                return lhs.best.entry.id.uuidString < rhs.best.entry.id.uuidString
            }
            .prefix(max(1, limit))
            .map { item in
                TranslationMemoryMatch(
                    entry: item.best.entry,
                    tier: item.best.tier,
                    similarity: item.best.similarity,
                    score: item.best.score,
                    speakerMatched: item.best.speakerMatched,
                    contextMatched: item.best.contextMatched,
                    occurrenceCount: item.count
                )
            }

        return TranslationMemoryLookupResult(
            matches: Array(sortedMatches),
            decisionHistory: TranslationDecisionHistory(
                normalizedSourceText: normalizedQuery,
                appearances: historyAppearances
            )
        )
    }

    // MARK: - String Distance Helpers

    static func characterBigrams(_ chars: [Character]) -> [String] {
        guard chars.count >= 2 else { return chars.map(String.init) }
        return (0..<(chars.count - 1)).map { String([chars[$0], chars[$0 + 1]]) }
    }

    static func diceCoefficient(_ lhs: [String], _ rhs: [String]) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        var counts: [String: Int] = [:]
        for item in lhs { counts[item, default: 0] += 1 }
        var intersection = 0
        for item in rhs {
            if let remaining = counts[item], remaining > 0 {
                intersection += 1
                counts[item] = remaining - 1
            }
        }
        return (2.0 * Double(intersection)) / Double(lhs.count + rhs.count)
    }

    static func levenshteinDistance(_ lhs: [Character], _ rhs: [Character]) -> Int {
        let m = lhs.count
        let n = rhs.count
        if m == 0 { return n }
        if n == 0 { return m }
        // Guard very long lines with bounded DP cost.
        if m > 256 || n > 256 {
            let trimmedA = Array(lhs.prefix(256))
            let trimmedB = Array(rhs.prefix(256))
            return levenshteinDistance(trimmedA, trimmedB) + abs(m - n)
        }
        var prev = Array(0...n)
        var curr = Array(repeating: 0, count: n + 1)
        for i in 1...m {
            curr[0] = i
            for j in 1...n {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                curr[j] = min(
                    prev[j] + 1,
                    curr[j - 1] + 1,
                    prev[j - 1] + cost
                )
            }
            swap(&prev, &curr)
        }
        return prev[n]
    }
}
