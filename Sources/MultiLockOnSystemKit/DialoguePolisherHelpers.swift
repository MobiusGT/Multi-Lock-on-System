import Foundation

// MARK: - S-059 ASS Override Tag Preservation & Vector Drawing Guard

/// Result of stripping `.ass` `{...}` override tags from a dialogue line so LLMs polish
/// plain dialogue text while preserved styling tags can be reattached cleanly on Apply.
public struct StrippedASSText: Equatable, Sendable {
    public let originalText: String
    public let plainText: String
    public let leadingTags: String
    public let trailingTags: String
    public let strippedInlineTagCount: Int

    public var hasPreservedTags: Bool {
        !leadingTags.isEmpty || !trailingTags.isEmpty || strippedInlineTagCount > 0
    }

    public init(
        originalText: String,
        plainText: String,
        leadingTags: String,
        trailingTags: String,
        strippedInlineTagCount: Int
    ) {
        self.originalText = originalText
        self.plainText = plainText
        self.leadingTags = leadingTags
        self.trailingTags = trailingTags
        self.strippedInlineTagCount = strippedInlineTagCount
    }
}

public enum ASSTagPreserver: Sendable {
    /// Returns `true` when the text represents an `.ass` `\p[1-9]` vector drawing command
    /// (which must never be sent to dialogue polish).
    public static func isVectorDrawing(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == SubCompareCue.drawingSummary {
            return true
        }
        guard text.contains("\\") else { return false }
        return text.contains(/\{[^{}]*\\[pP]\s*[1-9][^{}]*\}/)
    }

    /// Strips leading, trailing, and inline `{...}` ASS override blocks from `text`,
    /// preserving leading and trailing tag clusters for atomic reattachment after polishing.
    public static func stripTags(_ text: String) -> StrippedASSText {
        var remaining = text
        var leading = ""
        while let match = remaining.prefixMatch(of: /^\s*(\{[^{}]*\})/) {
            leading += String(match.1)
            remaining = String(remaining[match.range.upperBound...])
        }

        var trailingBlocks: [String] = []
        while let range = remaining.range(of: #"(\{[^{}]*\})\s*$"#, options: .regularExpression) {
            let block = String(remaining[range]).trimmingCharacters(in: .whitespaces)
            trailingBlocks.insert(block, at: 0)
            remaining.removeSubrange(range)
        }
        let trailing = trailingBlocks.joined()

        var inlineCount = 0
        let inlineRegex = /\{[^{}]*\}/
        let withoutInline = remaining.replacing(inlineRegex) { _ in
            inlineCount += 1
            return ""
        }

        let plain = withoutInline
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return StrippedASSText(
            originalText: text,
            plainText: plain,
            leadingTags: leading,
            trailingTags: trailing,
            strippedInlineTagCount: inlineCount
        )
    }

    /// Reattaches preserved leading and trailing `.ass` override blocks to a polished plain line,
    /// stripping any accidental `{...}` blocks the model might have echoed.
    public static func reattachTags(to polishedPlainText: String, from preserved: StrippedASSText) -> String {
        let sanitized = polishedPlainText
            .replacing(/\{[^{}]*\}/, with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sanitized.isEmpty else { return preserved.originalText }
        return "\(preserved.leadingTags)\(sanitized)\(preserved.trailingTags)"
    }
}

// MARK: - S-059 Context Window Clipper (Silence Gaps > 5s & Major Cuts >= 0.30)

public struct DialogueContextItem: Equatable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var englishText: String
    public var japaneseText: String
    public var romajiText: String

    public init(
        startMs: Int,
        endMs: Int,
        englishText: String,
        japaneseText: String = "",
        romajiText: String = ""
    ) {
        self.startMs = startMs
        self.endMs = endMs
        self.englishText = englishText
        self.japaneseText = japaneseText
        self.romajiText = romajiText
    }
}

public struct ClippedContextPacket: Equatable, Sendable {
    public var before: [DialogueContextItem]
    public var after: [DialogueContextItem]
    public var clippedBeforeReason: String?
    public var clippedAfterReason: String?

    public var clipSummary: String? {
        let reasons = [clippedBeforeReason, clippedAfterReason].compactMap { $0 }
        return reasons.isEmpty ? nil : reasons.joined(separator: " · ")
    }

    public init(
        before: [DialogueContextItem],
        after: [DialogueContextItem],
        clippedBeforeReason: String? = nil,
        clippedAfterReason: String? = nil
    ) {
        self.before = before
        self.after = after
        self.clippedBeforeReason = clippedBeforeReason
        self.clippedAfterReason = clippedAfterReason
    }
}

public enum DialogueContextClipper: Sendable {
    public static let defaultMaxSilenceGapMs = 5_000
    public static let defaultMajorCutThreshold = 0.30

    /// Extracts up to `windowSize` (clamped to `3...5`) preceding and following dialogue lines,
    /// stopping early whenever a silence gap exceeds `maxSilenceGapMs` (default 5,000 ms) or
    /// a major scene cut (`score >= 0.30`) separates two adjacent lines.
    public static func clip(
        items: [DialogueContextItem],
        activeIndex: Int,
        windowSize: Int = 4,
        maxSilenceGapMs: Int = defaultMaxSilenceGapMs,
        sceneBoundaries: [SceneCutBoundary] = [],
        majorCutThreshold: Double = defaultMajorCutThreshold
    ) -> ClippedContextPacket {
        guard items.indices.contains(activeIndex) else {
            return ClippedContextPacket(before: [], after: [])
        }
        let limit = min(max(3, windowSize), 5)
        let majorCuts = sceneBoundaries
            .filter { $0.isMajor(threshold: majorCutThreshold) }
            .map(\.timestampMs)
            .sorted()

        func hasMajorCut(between earlierMs: Int, and laterMs: Int) -> Bool {
            guard laterMs > earlierMs, !majorCuts.isEmpty else { return false }
            // Binary search for any cut strictly inside (earlierMs, laterMs)
            var lo = 0
            var hi = majorCuts.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if majorCuts[mid] <= earlierMs {
                    lo = mid + 1
                } else {
                    hi = mid
                }
            }
            return lo < majorCuts.count && majorCuts[lo] < laterMs
        }

        var before: [DialogueContextItem] = []
        var clippedBeforeReason: String? = nil
        var anchor = items[activeIndex]
        var idx = activeIndex - 1
        while idx >= 0 && before.count < limit {
            let candidate = items[idx]
            let gap = max(0, anchor.startMs - candidate.endMs)
            if gap > maxSilenceGapMs {
                clippedBeforeReason = "Before clipped at \(String(format: "%.1f", Double(gap) / 1000.0))s silence gap"
                break
            }
            if hasMajorCut(between: candidate.endMs, and: anchor.startMs) {
                clippedBeforeReason = "Before clipped at major scene cut"
                break
            }
            before.insert(candidate, at: 0)
            anchor = candidate
            idx -= 1
        }

        var after: [DialogueContextItem] = []
        var clippedAfterReason: String? = nil
        anchor = items[activeIndex]
        idx = activeIndex + 1
        while idx < items.count && after.count < limit {
            let candidate = items[idx]
            let gap = max(0, candidate.startMs - anchor.endMs)
            if gap > maxSilenceGapMs {
                clippedAfterReason = "After clipped at \(String(format: "%.1f", Double(gap) / 1000.0))s silence gap"
                break
            }
            if hasMajorCut(between: anchor.endMs, and: candidate.startMs) {
                clippedAfterReason = "After clipped at major scene cut"
                break
            }
            after.append(candidate)
            anchor = candidate
            idx += 1
        }

        return ClippedContextPacket(
            before: before,
            after: after,
            clippedBeforeReason: clippedBeforeReason,
            clippedAfterReason: clippedAfterReason
        )
    }

    public static func charactersPerSecond(text: String, durationMs: Int) -> Double {
        let plain = ASSTagPreserver.stripTags(text).plainText
        let count = plain.replacingOccurrences(of: "\n", with: "").count
        let sec = max(0.25, Double(max(1, durationMs)) / 1000.0)
        return Double(count) / sec
    }

    public static func balancedPreview(_ text: String) -> String {
        let plain = ASSTagPreserver.stripTags(text).plainText
        let normalized = plain
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard normalized.count > 36 else { return normalized }
        return FansubAutoTimingEngine.balancedWrap(normalized)
    }
}

// MARK: - S-051 Zero-AI Cross-Track Glossary Consensus Pre-Pass

public struct GlossaryConsensusCandidate: Equatable, Sendable {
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
        category: String = "Name",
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

public enum GlossaryConsensusPrePass: Sendable {
    private static let stopwords: Set<String> = [
        "i", "the", "a", "an", "and", "or", "but", "if", "then", "so", "for", "of", "to", "in", "on", "at",
        "by", "with", "from", "up", "about", "into", "over", "after", "this", "that", "these", "those",
        "he", "she", "it", "they", "we", "you", "your", "my", "our", "their", "his", "her", "its",
        "what", "who", "when", "where", "why", "how", "yes", "no", "well", "oh", "hey", "wait", "stop",
        "just", "now", "here", "there", "all", "not", "don't", "can't", "won't", "didn't", "isn't",
        "aren't", "wasn't", "weren't", "let's", "that's", "there's", "it's", "i'm", "you're", "we're",
        "they're", "i'll", "we'll", "you'll", "maybe", "really", "please", "sorry", "thanks", "thank",
        "right", "okay", "ok", "good", "great", "fine", "sure", "look", "listen", "come", "go", "get",
        "have", "has", "had", "will", "would", "could", "should", "must", "may", "might", "are", "is",
        "was", "were", "be", "been", "do", "does", "did", "one", "two", "three", "first", "last",
        "sir", "ma'am", "captain", "doctor", "professor", "sensei", "senpai", "episode", "next", "time",
        "chapter", "part", "because", "still", "even", "never", "always", "nothing", "something", "everything",
        "someone", "anyone", "everyone", "actually", "anyway", "alright", "uh", "um", "ah", "huh", "wow",
    ]

    /// Fast zero-AI pass scanning `Sub Compare` tracks and/or episode cues for recurring proper nouns,
    /// honorific-suffixed stems, and cross-track spelling conflicts with matched timestamps.
    public static func extract(
        subCompareTracks: [SubCompareTrack],
        cues: [(startMs: Int, text: String, sttOriginal: String)] = [],
        existingGlossary: [ShowGlossaryEntry] = []
    ) -> [GlossaryConsensusCandidate] {
        let honorificRegex = /\b([A-Z][a-z]{2,24})-(san|kun|chan|sama|sensei|senpai|dono|tan|nii|nee|san's|kun's|chan's)\b/
        let properNounRegex = /\b([A-Z][a-z]{2,24}(?:\s+[A-Z][a-z]{2,24})?)\b/
        struct Bucket {
            var displayCounts: [String: Int] = [:]
            var honorifics: Set<String> = []
            var trackSlots: Set<Int> = []
            var timestamps: [Int] = []
            var totalHits: Int = 0
            var isNameHint: Bool = false
        }

        var buckets: [String: Bucket] = [:]

        func record(stem: String, surface: String, honorific: String?, slot: Int?, timestampMs: Int, nameHint: Bool) {
            let cleanStem = stem.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = cleanStem.lowercased()
            guard cleanStem.count >= 3, !stopwords.contains(key) else { return }
            var bucket = buckets[key] ?? Bucket()
            bucket.displayCounts[surface, default: 0] += 1
            if let honorific, !honorific.isEmpty {
                bucket.honorifics.insert("-" + honorific.replacingOccurrences(of: "'s", with: ""))
                bucket.isNameHint = true
            }
            if let slot {
                bucket.trackSlots.insert(slot)
            }
            if bucket.timestamps.count < 8,
               bucket.timestamps.last.map({ abs($0 - timestampMs) >= 2000 }) ?? true
            {
                bucket.timestamps.append(max(0, timestampMs))
            }
            bucket.totalHits += 1
            if nameHint { bucket.isNameHint = true }
            buckets[key] = bucket
        }

        func scanLine(_ rawText: String, slot: Int?, timestampMs: Int) {
            guard !ASSTagPreserver.isVectorDrawing(rawText) else { return }
            let plain = ASSTagPreserver.stripTags(rawText).plainText
            guard !plain.isEmpty else { return }

            for match in plain.matches(of: honorificRegex) {
                let stem = String(match.1)
                let suffix = String(match.2)
                record(
                    stem: stem,
                    surface: "\(stem)-\(suffix.replacingOccurrences(of: "'s", with: ""))",
                    honorific: suffix,
                    slot: slot,
                    timestampMs: timestampMs,
                    nameHint: true
                )
            }

            // Scan mid-sentence capitalized proper nouns (skipping sentence-initial positions to cut noise)
            let sentences = plain.components(separatedBy: CharacterSet(charactersIn: ".!?\n"))
            for sentence in sentences {
                let trimmed = sentence.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty else { continue }
                let words = trimmed.split(whereSeparator: \.isWhitespace)
                guard words.count >= 2 else { continue }
                let tail = words.dropFirst().joined(separator: " ")
                for match in tail.matches(of: properNounRegex) {
                    let surface = String(match.1)
                    if surface.contains(" ") {
                        let parts = surface.split(separator: " ").map { String($0).lowercased() }
                        if parts.allSatisfy({ stopwords.contains($0) }) { continue }
                    }
                    record(
                        stem: surface,
                        surface: surface,
                        honorific: nil,
                        slot: slot,
                        timestampMs: timestampMs,
                        nameHint: false
                    )
                }
            }
        }

        for track in subCompareTracks {
            for cue in track.cues {
                let adjustedStart = track.adjustedTimestamp(cue.startMs)
                scanLine(cue.text, slot: track.slotIndex, timestampMs: adjustedStart)
            }
        }

        for cue in cues {
            scanLine(cue.text, slot: nil, timestampMs: cue.startMs)
        }

        let existingMap = Dictionary(
            existingGlossary.map { ($0.term.lowercased(), $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var results: [GlossaryConsensusCandidate] = []
        for (key, bucket) in buckets {
            let distinctSurfaces = bucket.displayCounts
                .sorted { lhs, rhs in
                    if lhs.value != rhs.value { return lhs.value > rhs.value }
                    return lhs.key < rhs.key
                }
                .map(\.key)

            let hasCrossTrackConflict = distinctSurfaces.count > 1 && bucket.trackSlots.count > 1
            let minHits = bucket.isNameHint || hasCrossTrackConflict ? 1 : 2
            guard bucket.totalHits >= minHits else { continue }

            // Prefer bare stem or most frequent spelling
            let canonical = distinctSurfaces.first { !$0.contains("-") } ?? distinctSurfaces.first ?? key.capitalized
            let honorificSummary = bucket.honorifics.sorted().joined(separator: ", ")
            let category = bucket.isNameHint ? "Name" : (existingMap[key]?.category ?? "Term")
            let note: String
            if hasCrossTrackConflict {
                note = "Found across \(bucket.trackSlots.count) Sub Compare tracks with variant spellings."
            } else if !honorificSummary.isEmpty {
                note = "Observed with honorifics (\(honorificSummary))."
            } else if bucket.trackSlots.count > 1 {
                note = "Consensus term across \(bucket.trackSlots.count) Sub Compare tracks."
            } else {
                note = "Recurring capitalized term in episode dialogue."
            }

            results.append(
                GlossaryConsensusCandidate(
                    term: canonical,
                    reading: existingMap[key]?.readingOrAlias ?? "",
                    category: category,
                    occurrenceCount: bucket.totalHits,
                    variants: distinctSurfaces,
                    honorificUsage: honorificSummary,
                    sampleTimestampsMs: Array(bucket.timestamps.prefix(5)),
                    note: note
                )
            )
        }

        results.sort { lhs, rhs in
            let lhsConflict = lhs.variants.count > 1
            let rhsConflict = rhs.variants.count > 1
            if lhsConflict != rhsConflict { return lhsConflict }
            if lhs.occurrenceCount != rhs.occurrenceCount { return lhs.occurrenceCount > rhs.occurrenceCount }
            return lhs.term.localizedCaseInsensitiveCompare(rhs.term) == .orderedAscending
        }
        return Array(results.prefix(50))
    }
}
