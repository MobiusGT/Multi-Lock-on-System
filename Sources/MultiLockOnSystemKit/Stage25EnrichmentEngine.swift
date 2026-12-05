import Foundation

/// Persisted Stage 2.5 enriched STT segment written to `jobs/<jobID>/stage25/enrich.json`.
public struct CachedEnrichedSTTSegment: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var language: String
    public var text: String
    public var romanized: String
    public var englishTranslation: String

    public init(
        id: UUID = UUID(),
        startMs: Int,
        endMs: Int,
        language: String,
        text: String,
        romanized: String = "",
        englishTranslation: String = ""
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.language = language
        self.text = text
        self.romanized = romanized
        self.englishTranslation = englishTranslation
    }
}

/// Combined STT context aligned to a single subtitle cue's `[startMs, endMs]` window.
public struct AlignedSTTContext: Equatable, Sendable {
    public var original: String
    public var romanized: String
    public var english: String
    public var matchedSegmentIDs: [UUID]

    public init(
        original: String = "",
        romanized: String = "",
        english: String = "",
        matchedSegmentIDs: [UUID] = []
    ) {
        self.original = original
        self.romanized = romanized
        self.english = english
        self.matchedSegmentIDs = matchedSegmentIDs
    }

    public var isEmpty: Bool {
        original.isEmpty && romanized.isEmpty && english.isEmpty
    }
}

/// Aligns Stage 1.5 / Stage 2.5 STT segments to subtitle cues by timestamp overlap and computes
/// lightweight semantic/keyword meaning-divergence flags between OCR English and STT English.
public enum STTTimestampAligner: Sendable {
    private static let stopWords: Set<String> = [
        "a", "an", "the", "is", "are", "was", "were", "be", "been", "being",
        "am", "to", "of", "in", "on", "at", "by", "for", "with", "about",
        "from", "into", "that", "this", "these", "those", "it", "its", "he",
        "she", "they", "we", "you", "i", "me", "my", "your", "his", "her",
        "our", "their", "and", "or", "but", "so", "if", "as", "just", "very",
        "really", "well", "then", "now", "here", "there", "have", "has", "had",
        "do", "does", "did", "will", "would", "could", "should", "can", "may",
        "might", "must", "shall", "up", "down", "out", "over", "all", "some",
        "what", "who", "when", "where", "why", "how", "oh", "ah", "uh", "um",
        "hey", "yeah", "yes", "ok", "okay", "like", "going", "gonna", "got",
    ]

    private static let negationWords: Set<String> = [
        "not", "no", "never", "none", "nothing", "nobody", "nowhere",
        "dont", "doesnt", "didnt", "cant", "cannot", "wont", "wouldnt",
        "couldnt", "shouldnt", "isnt", "arent", "wasnt", "werent", "havent",
        "hasnt", "hadnt", "without", "refuse", "stop",
    ]

    /// Aligns enriched Stage 2.5 STT segments overlapping `[cueStartMs, cueEndMs]` (with configurable
    /// edge tolerance so slight subtitle lead-in/lead-out timing stays matched).
    public static func align(
        cueStartMs: Int,
        cueEndMs: Int,
        segments: [CachedEnrichedSTTSegment],
        toleranceMs: Int = 200
    ) -> AlignedSTTContext {
        guard !segments.isEmpty else { return AlignedSTTContext() }
        let tol = max(0, toleranceMs)
        let windowStart = max(0, cueStartMs - tol)
        let windowEnd = max(cueStartMs, cueEndMs) + tol

        let matched = segments
            .filter { seg in
                let overlapStart = max(cueStartMs, seg.startMs)
                let overlapEnd = min(cueEndMs, seg.endMs)
                if overlapEnd > overlapStart {
                    // Require meaningful overlap (>= 120ms or >= 35% of the shorter interval) so adjacent lines don't bleed in.
                    let overlapMs = overlapEnd - overlapStart
                    let minDur = max(1, min(max(1, cueEndMs - cueStartMs), max(1, seg.endMs - seg.startMs)))
                    if overlapMs >= 120 || Double(overlapMs) / Double(minDur) >= 0.35 {
                        return true
                    }
                }
                let segMid = seg.startMs + ((seg.endMs - seg.startMs) / 2)
                return segMid >= windowStart && segMid <= windowEnd
            }
            .sorted { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return lhs.endMs < rhs.endMs
            }

        guard !matched.isEmpty else { return AlignedSTTContext() }

        let originals = matched.map(\.text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let romanized = matched.map(\.romanized).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let english = matched.map(\.englishTranslation).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        return AlignedSTTContext(
            original: originals.joined(separator: " "),
            romanized: romanized.joined(separator: " "),
            english: english.joined(separator: " "),
            matchedSegmentIDs: matched.map(\.id)
        )
    }

    /// Lightweight meaning-divergence detector comparing Stage 2 OCR English against Stage 2.5
    /// aligned STT English translation to surface obvious mistranslations or missing clauses in review.
    public static func detectMeaningDivergence(ocrEnglish: String, sttEnglish: String) -> Bool {
        let ocrTokens = contentTokens(in: ocrEnglish)
        let sttTokens = contentTokens(in: sttEnglish)

        // Require substantial dialogue on both sides so short interjections ("Wait!", "Huh?") never false-positive.
        guard ocrTokens.count >= 3 && sttTokens.count >= 3 else {
            return false
        }

        let matchedCount = ocrTokens.filter { ocrTok in
            sttTokens.contains(where: { tokensMatch(ocrTok, $0) })
        }.count
        let unionCount = max(1, ocrTokens.count + sttTokens.count - matchedCount)
        let jaccard = Double(matchedCount) / Double(unionCount)

        // 1. Opposite negation polarity on sentences discussing the same subject (e.g. "Fire!" vs "Don't fire!").
        let ocrNeg = hasNegation(in: ocrEnglish)
        let sttNeg = hasNegation(in: sttEnglish)
        if ocrNeg != sttNeg && matchedCount >= 2 {
            return true
        }

        // 2. Extreme length disparity with near-zero vocabulary overlap (e.g. half the line omitted).
        let longer = Double(max(ocrTokens.count, sttTokens.count))
        let shorter = Double(min(ocrTokens.count, sttTokens.count))
        if (longer / shorter) >= 3.2 && jaccard < 0.12 {
            return true
        }

        // 3. Complete lexical divergence on longer dialogue lines (>= 4 content words each, zero shared stems).
        if ocrTokens.count >= 4 && sttTokens.count >= 4 && matchedCount == 0 {
            return true
        }

        return false
    }

    private static func contentTokens(in text: String) -> [String] {
        let cleaned = text.lowercased().replacingOccurrences(of: "'", with: "")
        let parts = cleaned.components(separatedBy: CharacterSet.alphanumerics.inverted)
        var seen: Set<String> = []
        var tokens: [String] = []
        for raw in parts {
            let tok = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard tok.count >= 2, !stopWords.contains(tok), !negationWords.contains(tok) else { continue }
            if seen.insert(tok).inserted {
                tokens.append(tok)
            }
        }
        return tokens
    }

    private static func hasNegation(in text: String) -> Bool {
        let cleaned = text.lowercased().replacingOccurrences(of: "'", with: "")
        let parts = cleaned.components(separatedBy: CharacterSet.alphanumerics.inverted)
        return parts.contains(where: { negationWords.contains($0) })
    }

    private static func tokensMatch(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let minLen = min(a.count, b.count)
        guard minLen >= 4 else { return false }
        let stemLen = min(minLen, 5)
        return a.prefix(stemLen) == b.prefix(stemLen)
    }
}
