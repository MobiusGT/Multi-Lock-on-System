import Foundation

/// Canonical anomaly reason badges surfaced in `Flagged Review` and `STT Compare`.
public enum CueFlagReason: String, CaseIterable, Identifiable, Codable, Sendable {
    case ocrMismatch = "OCR Mismatch"
    case missedLineProbe = "Missed-Line Probe"
    case dualSpeaker = "Dual Speaker"
    case sourceHardsubOrNoise = "Source Hardsub / Noise"
    case typeset = "Typeset"
    case clippedText = "Clipped Text"
    case unknownTerm = "Unknown Term"
    case sttMeaningDivergence = "STT Meaning Divergence"
    case translationQA = "Translation QA"
    // 20n-QA2: what `OCRTextConfidence` finds. The words follow after a colon.
    case possibleMisspelling = "Possible Misspelling"
    case periodInsteadOfComma = "Period Instead of Comma"
    case commaInsteadOfPeriod = "Comma Instead of Period"
    case strayPunctuation = "Stray Punctuation"
    // 21s (S-183): foreign reference OCR coverage flags
    case missingOCRFromForeign = "Empty OCR (Foreign Ref)"
    case truncatedOCRFromForeign = "Truncated OCR (Foreign Ref)"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .ocrMismatch: "exclamationmark.triangle.fill"
        case .missedLineProbe: "waveform.badge.magnifyingglass"
        case .dualSpeaker: "person.2.fill"
        case .sourceHardsubOrNoise: "eye.slash.fill"
        case .typeset: "textformat.alt"
        case .clippedText: "crop"
        case .unknownTerm: "book.closed.fill"
        case .sttMeaningDivergence: "captions.bubble.fill"
        case .translationQA: "sparkles"
        case .possibleMisspelling: "textformat.abc.dottedunderline"
        case .periodInsteadOfComma, .commaInsteadOfPeriod, .strayPunctuation: "exclamationmark.bubble.fill"
        case .missingOCRFromForeign, .truncatedOCRFromForeign: "doc.text.magnifyingglass"
        }
    }
}

/// One inline diff token rendered inside `OCRDiffStrip`.
public struct OCRDiffSpan: Identifiable, Equatable, Codable, Sendable {
    public enum Kind: String, Equatable, Codable, Sendable {
        case equal
        case removed
        case added
    }

    public var id: Int
    public var kind: Kind
    public var text: String

    public init(id: Int = 0, kind: Kind, text: String) {
        self.id = id
        self.kind = kind
        self.text = text
    }
}

/// Lightweight cue timing record processed by `SubtitleCleanupEngine.polishTimings`.
public struct TimingCueWindow: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var zone: ZoneKind
    public var startMs: Int
    public var endMs: Int
    public var isNoise: Bool

    public init(
        id: UUID = UUID(),
        zone: ZoneKind = .bottom,
        startMs: Int,
        endMs: Int,
        isNoise: Bool = false
    ) {
        self.id = id
        self.zone = zone
        self.startMs = max(0, startMs)
        self.endMs = max(max(0, startMs), endMs)
        self.isNoise = isNoise
    }
}

/// Pure input snapshot for multi-signal Stage 3 cross-checking.
public struct CueClassificationInput: Equatable, Sendable {
    public var engineAText: String
    public var engineBText: String
    public var stage2Confidence: Double
    public var isMissingLineProbe: Bool
    public var isDualSpeaker: Bool
    public var isNoise: Bool
    public var isTypeset: Bool
    public var isTypesetSweepProbe: Bool
    public var isTextClipped: Bool
    /// Stage 2 saw no subtitle in the image, although Stage 1 read several letters there.
    public var stage2FoundNoText = false
    public var sttEnglish: String
    public var qaSuggestion: String

    public init(
        engineAText: String,
        engineBText: String,
        stage2Confidence: Double = 1.0,
        isMissingLineProbe: Bool = false,
        isDualSpeaker: Bool = false,
        isNoise: Bool = false,
        isTypeset: Bool = false,
        isTypesetSweepProbe: Bool = false,
        isTextClipped: Bool = false,
        sttEnglish: String = "",
        qaSuggestion: String = ""
    ) {
        self.engineAText = engineAText
        self.engineBText = engineBText
        self.stage2Confidence = stage2Confidence
        self.isMissingLineProbe = isMissingLineProbe
        self.isDualSpeaker = isDualSpeaker
        self.isNoise = isNoise
        self.isTypeset = isTypeset
        self.isTypesetSweepProbe = isTypesetSweepProbe
        self.isTextClipped = isTextClipped
        self.sttEnglish = sttEnglish
        self.qaSuggestion = qaSuggestion
    }
}

/// Output of Stage 3 cleanup and multi-signal cross-checking for one cue.
public struct CueClassificationResult: Equatable, Sendable {
    public var cleanedText: String
    public var reasons: [CueFlagReason]
    public var unknownTerms: [String]
    public var isVerified: Bool
    public var diffSpans: [OCRDiffSpan]

    public init(
        cleanedText: String,
        reasons: [CueFlagReason],
        unknownTerms: [String] = [],
        isVerified: Bool,
        diffSpans: [OCRDiffSpan] = []
    ) {
        self.cleanedText = cleanedText
        self.reasons = reasons
        self.unknownTerms = unknownTerms
        self.isVerified = isVerified
        self.diffSpans = diffSpans
    }
}

/// Deterministic Subtitle Edit-style OCR cleanup, timing polish, multi-signal A/B cross-checker,
/// and word/character diff generator for `OCRDiffStrip`.
public enum SubtitleCleanupEngine: Sendable {
    private static let protectedAbbreviations: Set<String> = [
        "mr", "mrs", "ms", "dr", "st", "prof", "sr", "jr", "lt", "capt", "col", "gen", "sgt",
        "vs", "etc", "e.g", "i.e", "a.m", "p.m", "u.s", "u.s.a", "u.k", "no",
    ]

    private static let leadingLowercaseLToIWords: Set<String> = [
        "ln", "lt", "ls", "lf", "lnto", "lts", "lt's", "l'm", "l'll", "l've", "l'd", "l'll.",
    ]

    // MARK: - 1. Deterministic Post-OCR Text Cleanup

    /// Removes junk lines that OCR read into the background (`SubtitleNoiseFilter`) and applies Subtitle
    /// Edit-style deterministic fixes to OCR text while preserving intentional line breaks (`\n`),
    /// ellipses (`...`), musical notes (`♪`), and Show Glossary terms.
    ///
    /// `isDictionaryWord` keeps a lowercase word that is also a name, such as “ran” beside Ran.
    public static func cleanText(
        _ rawText: String,
        rules: TimingCleanupRules = .default,
        glossary: [ShowGlossaryEntry] = [],
        isDictionaryWord: ((String) -> Bool)? = nil
    ) -> String {
        guard !rawText.isEmpty else { return "" }

        let normalizedNewlines = SubtitleNoiseFilter.sanitized(rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n"))

        let glossaryLookup = buildConfusableGlossaryLookup(glossary)
        let exactGlossaryTerms = Set(glossary.map { $0.term.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })

        let cleanedLines = normalizedNewlines
            .components(separatedBy: "\n")
            .map { line -> String in
                var s = line
                    .replacingOccurrences(of: "\u{00A0}", with: " ")
                    .replacingOccurrences(of: "\t", with: " ")

                // Collapse repeated spaces and trim line boundaries.
                s = replaceRegex(s, pattern: #" {2,}"#, with: " ")
                    .trimmingCharacters(in: .whitespaces)

                // Normalize spaced ellipses (". . ." or ".. .") into clean "..." and pull stray space before "..." after a word
                s = replaceRegex(s, pattern: #"\.\s+\.\s+\."#, with: "...")
                s = replaceRegex(s, pattern: #"([A-Za-z0-9])\s+\.\.\."#, with: "$1...")

                // Remove stray spaces before closing punctuation (.,!?;:), preserving "..."
                s = replaceRegex(s, pattern: #"\s+([,!?;:])"#, with: "$1")
                s = replaceRegex(s, pattern: #"(?<!\.)\s+\.(?!\.)"#, with: ".")

                // Remove stray space right after opening bracket/quote or before closing bracket
                s = replaceRegex(s, pattern: #"([(\[“])\s+"#, with: "$1")
                s = replaceRegex(s, pattern: #"\s+([)\]”])"#, with: "$1")

                // Fix dropped spaces after sentence/clause punctuation (VideOCR / Subtitle Edit rule)
                if rules.fixDroppedSpaces {
                    s = fixDroppedSpacesInLine(s)
                }

                // Repair I / l / 1 visual confusions safely with context & Show Glossary awareness
                if rules.fixILLSwaps {
                    s = repairILLSwapsInLine(
                        s, exactGlossaryTerms: exactGlossaryTerms, glossaryLookup: glossaryLookup, isDictionaryWord: isDictionaryWord
                    )
                }

                // Final multi-space collapse & trim
                s = replaceRegex(s, pattern: #" {2,}"#, with: " ")
                    .trimmingCharacters(in: .whitespaces)
                return s
            }

        // Preserve non-empty lines (and single empty line only if surrounded by text? Strip leading/trailing blanks)
        var trimmedLines = cleanedLines
        while trimmedLines.first?.isEmpty == true { trimmedLines.removeFirst() }
        while trimmedLines.last?.isEmpty == true { trimmedLines.removeLast() }
        return trimmedLines.joined(separator: "\n")
    }

    private static func fixDroppedSpacesInLine(_ line: String) -> String {
        guard !line.isEmpty else { return line }
        // Insert a space after `,`, `!`, `?`, `;`, `:` when directly followed by a letter (preserving URLs/times like 12:30).
        var result = replaceRegex(line, pattern: #"([,!?;:])([A-Za-z])"#, with: "$1 $2")

        // Insert a space after a single period followed by an uppercase letter unless preceded by a protected abbreviation
        // or single-letter initial (e.g. "U.S.A.", "Mr.Smith" -> "Mr. Smith" IS desired, "U.S.A." is preserved!).
        let chars = Array(result)
        var out = ""
        out.reserveCapacity(chars.count + 4)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            out.append(c)
            if c == ".",
               i + 1 < chars.count,
               chars[i + 1].isLetter
            {
                let prevIsDot = i > 0 && chars[i - 1] == "."
                let nextIsDot = i + 2 < chars.count && chars[i + 2] == "."
                let prevIsDigit = i > 0 && chars[i - 1].isNumber
                // Skip ellipses ("..."), decimals ("v2.0"), and internal acronym dots ("U.S.A.") while
                // still inserting a space after an acronym ends before a new sentence ("U.S.A.Wait" -> "U.S.A. Wait").
                let nextStartsWord = chars[i + 1].isUppercase && i + 2 < chars.count && chars[i + 2].isLowercase
                let isInternalAcronymDot = i >= 1 && chars[i - 1].isUppercase && (nextIsDot || (!nextStartsWord && i >= 2 && chars[i - 2] == "."))
                if !prevIsDot && !prevIsDigit && !isInternalAcronymDot {
                    // Check if previous token looks like a domain ("example.com" -> lowercase + dot + lowercase)
                    let prevIsLower = i > 0 && chars[i - 1].isLowercase
                    let nextIsUpper = chars[i + 1].isUppercase
                    let prevToken = extractPrecedingWord(chars: chars, before: i).lowercased()
                    if nextIsUpper || (!prevIsLower && protectedAbbreviations.contains(prevToken)) {
                        out.append(" ")
                    }
                }
            }
            i += 1
        }
        result = out
        return result
    }

    private static func extractPrecedingWord(chars: [Character], before index: Int) -> String {
        var j = index - 1
        while j >= 0 && (chars[j].isLetter || chars[j] == ".") {
            j -= 1
        }
        return String(chars[(j + 1)..<index])
    }

    private static func repairILLSwapsInLine(
        _ line: String,
        exactGlossaryTerms: Set<String>,
        glossaryLookup: [String: String],
        isDictionaryWord: ((String) -> Bool)?
    ) -> String {
        guard !line.isEmpty else { return line }

        // First apply exact multi-word Show Glossary confusable replacements (e.g. "CeIestial Being" -> "Celestial Being")
        var working = line
        for (folded, canonical) in glossaryLookup where canonical.contains(" ") {
            working = replaceConfusablePhrase(in: working, foldedTarget: folded, canonical: canonical)
        }

        // Tokenize preserving non-word separators (spaces, punctuation, dashes)
        let tokens = splitPreservingSeparators(working)
        var fixedTokens: [String] = []
        fixedTokens.reserveCapacity(tokens.count)

        var wordPosition = 0
        for token in tokens {
            guard token.contains(where: \.isLetter) || token.contains(where: \.isNumber) else {
                fixedTokens.append(token)
                continue
            }

            let isStartOfSentence = wordPosition == 0 || previousNonSpaceEndsSentence(fixedTokens)
            wordPosition += 1

            // Never mutate exact Show Glossary terms
            if exactGlossaryTerms.contains(token) {
                fixedTokens.append(token)
                continue
            }

            // Single-word Show Glossary confusable repair (e.g. "CeIestial" -> "Celestial")
            let folded = confusableFold(token)
            if let canonical = glossaryLookup[folded], !canonical.contains(" ") {
                let isWord = token == canonical.lowercased()
                    && (GlossaryRomanizationResolver.commonWords.contains(token) || isDictionaryWord?(token) == true)
                fixedTokens.append(isWord ? token : canonical)
                continue
            }

            var w = token

            // 1. Standalone "l" -> "I", and "l'm" / "l'll" / "l've" / "l'd" -> "I'm" etc.
            if w == "l" {
                w = "I"
            } else if w == "l'm" || w == "1'm" {
                w = "I'm"
            } else if w == "l'll" || w == "1'll" || w == "l'II" || w == "I'II" {
                w = "I'll"
            } else if w == "l've" || w == "1've" {
                w = "I've"
            } else if w == "l'd" || w == "1'd" {
                w = "I'd"
            } else if w == "1t's" || w == "lt's" {
                w = isStartOfSentence ? "It's" : "it's"
            } else if isStartOfSentence && leadingLowercaseLToIWords.contains(w) {
                w = "I" + String(w.dropFirst())
            }

            // 2. Replace interior capital "I" flanked by lowercase letters (e.g. "heIIo" -> "hello", "wiII" -> "will")
            if w.contains("I") && w.contains(where: \.isLowercase) {
                let chars = Array(w)
                var repaired = ""
                for idx in chars.indices {
                    let ch = chars[idx]
                    if ch == "I" {
                        let prevLower = idx > 0 && chars[idx - 1].isLowercase
                        let nextLower = idx + 1 < chars.count && chars[idx + 1].isLowercase
                        let prevIsI = idx > 0 && (chars[idx - 1] == "I" || chars[idx - 1] == "l")
                        let nextIsI = idx + 1 < chars.count && (chars[idx + 1] == "I" || chars[idx + 1] == "l")
                        if (prevLower && (nextLower || nextIsI || idx == chars.count - 1))
                            || (prevIsI && (nextLower || idx == chars.count - 1))
                        {
                            repaired.append("l")
                            continue
                        }
                    }
                    repaired.append(ch)
                }
                w = repaired
            }

            // 3. Replace digit "1" trapped between two lowercase letters (e.g. "a1l" -> "all", "wi1l" -> "will")
            // while skipping ordinals ("1st") and alphanumeric codes ("GN-001", "A1").
            if w.contains("1") && w.contains(where: \.isLowercase) && !w.hasPrefix("1") {
                let chars = Array(w)
                var repaired = ""
                for idx in chars.indices {
                    if chars[idx] == "1",
                       idx > 0, chars[idx - 1].isLowercase,
                       idx + 1 < chars.count, chars[idx + 1].isLowercase
                    {
                        repaired.append("l")
                    } else {
                        repaired.append(chars[idx])
                    }
                }
                w = repaired
            }

            fixedTokens.append(w)
        }

        return fixedTokens.joined()
    }

    private static func previousNonSpaceEndsSentence(_ tokens: [String]) -> Bool {
        for tok in tokens.reversed() {
            let trimmed = tok.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            if let last = trimmed.last {
                return last == "." || last == "!" || last == "?" || last == "-" || last == "—" || last == "♪"
            }
        }
        return true
    }

    private static func buildConfusableGlossaryLookup(_ glossary: [ShowGlossaryEntry]) -> [String: String] {
        var map: [String: String] = [:]
        for entry in glossary {
            let term = entry.term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard term.count >= 2 else { continue }
            map[confusableFold(term)] = term
            // Also index individual multi-letter words from multi-word glossary entries
            for part in term.split(separator: " ").map(String.init) where part.count >= 4 {
                let foldedPart = confusableFold(part)
                if map[foldedPart] == nil {
                    map[foldedPart] = part
                }
            }
        }
        return map
    }

    private static func confusableFold(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "l", with: "i")
            .replacingOccurrences(of: "1", with: "i")
            .replacingOccurrences(of: "0", with: "o")
    }

    private static func replaceConfusablePhrase(in line: String, foldedTarget: String, canonical: String) -> String {
        let wordCount = canonical.split(separator: " ").count
        guard wordCount >= 2 else { return line }
        let parts = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= wordCount else { return line }
        var out = parts
        var i = 0
        while i <= out.count - wordCount {
            let slice = out[i..<(i + wordCount)].joined(separator: " ")
            let trimmedPunct = slice.trimmingCharacters(in: CharacterSet.punctuationCharacters)
            if confusableFold(trimmedPunct) == foldedTarget && trimmedPunct != canonical {
                let replaced = slice.replacingOccurrences(of: trimmedPunct, with: canonical)
                let newWords = replaced.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
                if newWords.count == wordCount {
                    for offset in 0..<wordCount {
                        out[i + offset] = newWords[offset]
                    }
                }
                i += wordCount
            } else {
                i += 1
            }
        }
        return out.joined(separator: " ")
    }

    // MARK: - 2. Timing Polish (Min Duration, Short-Gap Merge, Overlap Resolution)

    /// Polishes cue timestamps per zone (`bottom` and `top` independently so top signs never clip
    /// bottom dialogue) enforcing minimum display duration, short-gap snapping, and overlap resolution.
    public static func polishTimings(
        _ cues: [TimingCueWindow],
        rules: TimingCleanupRules = .default
    ) -> [TimingCueWindow] {
        guard !cues.isEmpty else { return [] }

        var byID: [UUID: TimingCueWindow] = Dictionary(cues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        for zone in ZoneKind.allCases {
            var group = cues
                .filter { $0.zone == zone && !$0.isNoise }
                .sorted { lhs, rhs in
                    if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                    return lhs.endMs < rhs.endMs
                }
            guard !group.isEmpty else { continue }

            // Pass 1: Enforce minimum display duration without invading next cue's start
            for i in group.indices {
                let minEnd = group[i].startMs + rules.minDisplayDurationMs
                if group[i].endMs < minEnd {
                    if i + 1 < group.count {
                        group[i].endMs = min(minEnd, max(group[i].endMs, group[i + 1].startMs))
                    } else {
                        group[i].endMs = minEnd
                    }
                }
            }

            // Pass 2: Merge short micro-gaps (<= mergeGapThresholdMs) so back-to-back cues don't flicker
            if rules.mergeGapThresholdMs > 0 && group.count >= 2 {
                for i in 0..<(group.count - 1) {
                    let gap = group[i + 1].startMs - group[i].endMs
                    if gap > 0 && gap <= rules.mergeGapThresholdMs {
                        group[i].endMs = group[i + 1].startMs
                    }
                }
            }

            // Pass 3: Resolve overlaps cleanly
            if rules.resolveOverlaps && group.count >= 2 {
                for i in 0..<(group.count - 1) {
                    if group[i].endMs > group[i + 1].startMs {
                        let clampedEnd = max(group[i].startMs + 100, group[i + 1].startMs)
                        group[i].endMs = clampedEnd
                        if group[i + 1].startMs < clampedEnd {
                            group[i + 1].startMs = clampedEnd
                            group[i + 1].endMs = max(group[i + 1].endMs, clampedEnd + 100)
                        }
                    }
                }
            }

            for item in group {
                byID[item.id] = item
            }
        }

        return cues.map { byID[$0.id] ?? $0 }
    }

    // MARK: - 3. Multi-Signal A/B Cross-Check & Unknown Terms

    /// Runs deterministic text cleanup on Engine B (falling back to Engine A if B is empty), compares
    /// normalized A vs B, checks Unknown Terms against Show Glossary + system spellcheck, and returns
    /// exact reason badges, `isVerified`, and inline `OCRDiffSpan` tokens.
    public static func classifyCue(
        _ input: CueClassificationInput,
        rules: TimingCleanupRules = .default,
        glossary: [ShowGlossaryEntry] = [],
        isKnownWord: ((String) -> Bool)? = nil,
        isDictionaryWord: ((String) -> Bool)? = nil
    ) -> CueClassificationResult {
        let baseText = input.engineBText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? input.engineAText
            : input.engineBText
        let cleaned = cleanText(baseText, rules: rules, glossary: glossary, isDictionaryWord: isDictionaryWord)

        var reasons: [CueFlagReason] = []
        if input.isMissingLineProbe {
            reasons.append(.missedLineProbe)
        }
        if input.isDualSpeaker {
            reasons.append(.dualSpeaker)
        }
        if input.isNoise {
            reasons.append(.sourceHardsubOrNoise)
        }
        if input.isTypeset || input.isTypesetSweepProbe {
            reasons.append(.typeset)
        }
        if input.isTextClipped {
            reasons.append(.clippedText)
        }

        let normA = normalizeForABComparison(input.engineAText)
        let normB = normalizeForABComparison(cleaned)
        let abSimilarity = (normA.isEmpty || normB.isEmpty)
            ? 1.0
            : CueClusterer.textSimilarity(normA, normB)

        if !input.isNoise && (input.stage2FoundNoText || !normA.isEmpty && !normB.isEmpty && abSimilarity < 0.88) {
            reasons.append(.ocrMismatch)
        }

        var unknownTerms: [String] = []
        if !input.isNoise, let isKnownWord {
            unknownTerms = detectUnknownTerms(in: cleaned, glossary: glossary, isKnownWord: isKnownWord)
            if !unknownTerms.isEmpty {
                reasons.append(.unknownTerm)
            }
        }

        if !input.isNoise && STTTimestampAligner.detectMeaningDivergence(ocrEnglish: cleaned, sttEnglish: input.sttEnglish) {
            reasons.append(.sttMeaningDivergence)
        }

        if !input.qaSuggestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            reasons.append(.translationQA)
        }

        let highConfidence = input.stage2Confidence >= 0.88
        let abAgreed = normA.isEmpty ? (input.stage2Confidence >= 0.92) : (abSimilarity >= 0.88)
        let isVerified = !input.isNoise && reasons.isEmpty && highConfidence && abAgreed

        let diffSpans = computeInlineDiff(engineA: input.engineAText, engineB: cleaned)
        return CueClassificationResult(
            cleanedText: cleaned,
            reasons: reasons,
            unknownTerms: unknownTerms,
            isVerified: isVerified,
            diffSpans: diffSpans
        )
    }

    /// Names and words that neither the glossary nor `isKnownWord` knows. Contractions such as “couldn't” stay whole, because
    /// the dictionary does not know their halves, and a name is also known as a possessive.
    public static func detectUnknownTerms(
        in text: String,
        glossary: [ShowGlossaryEntry],
        isKnownWord: (String) -> Bool
    ) -> [String] {
        guard !text.isEmpty else { return [] }
        let names = SpellingVocabulary(glossary: glossary)
        var seen: Set<String> = []
        return GlossarySpellcheckSupport.words(in: text).map(\.text).filter { word in
            // Focus on Latin alphabetic words >= 4 chars (skip acronyms like "OK", "GN", "TV")
            guard word.count >= 4, word != word.uppercased(),
                  word.allSatisfy({ ($0.isASCII && $0.isLetter) || SpellingVocabulary.isApostrophe($0) })
            else { return false }
            let lower = word.lowercased()
            guard !seen.contains(lower), !names.contains(word), !isKnownWord(word), !isKnownWord(lower) else { return false }
            return seen.insert(lower).inserted
        }
    }

    public static func normalizeForABComparison(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    // MARK: - 4. Word & Character-Level Inline Diff for `OCRDiffStrip`

    /// Computes compact inline diff spans comparing Engine A (Apple Vision) against Engine B (Vision LLM),
    /// upgrading single-word glyph substitutions (e.g. `CeIestial` vs `Celestial`) to exact character spans.
    public static func computeInlineDiff(engineA: String, engineB: String) -> [OCRDiffSpan] {
        let a = engineA.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = engineB.trimmingCharacters(in: .whitespacesAndNewlines)

        if a == b {
            return a.isEmpty ? [] : [OCRDiffSpan(id: 0, kind: .equal, text: a)]
        }
        if a.isEmpty {
            return [OCRDiffSpan(id: 0, kind: .added, text: b)]
        }
        if b.isEmpty {
            return [OCRDiffSpan(id: 0, kind: .removed, text: a)]
        }

        let tokensA = splitPreservingSeparators(a)
        let tokensB = splitPreservingSeparators(b)
        let rawWordSpans = lcsDiff(tokensA, tokensB)

        // Refine adjacent single-token (removed, added) substitutions into exact character-level diffs
        // when the two tokens share enough structure (e.g., I/l/1 or typo edits).
        var refined: [OCRDiffSpan] = []
        var i = 0
        while i < rawWordSpans.count {
            if i + 1 < rawWordSpans.count,
               rawWordSpans[i].kind == .removed,
               rawWordSpans[i + 1].kind == .added,
               !rawWordSpans[i].text.contains(" "),
               !rawWordSpans[i + 1].text.contains(" ")
            {
                let lhs = rawWordSpans[i].text
                let rhs = rawWordSpans[i + 1].text
                if CueClusterer.textSimilarity(lhs.lowercased(), rhs.lowercased()) >= 0.45 {
                    let charSpans = lcsDiff(lhs.map(String.init), rhs.map(String.init))
                    refined.append(contentsOf: charSpans)
                    i += 2
                    continue
                }
            }
            refined.append(rawWordSpans[i])
            i += 1
        }

        return coalesceSpans(refined)
    }

    private static func lcsDiff(_ lhs: [String], _ rhs: [String]) -> [OCRDiffSpan] {
        let m = lhs.count
        let n = rhs.count
        // Guard pathological huge inputs cleanly
        if m * n > 250_000 {
            return coalesceSpans([
                OCRDiffSpan(kind: .removed, text: lhs.joined()),
                OCRDiffSpan(kind: .added, text: rhs.joined()),
            ])
        }

        var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
        if m > 0 && n > 0 {
            for i in stride(from: m - 1, through: 0, by: -1) {
                for j in stride(from: n - 1, through: 0, by: -1) {
                    if lhs[i] == rhs[j] {
                        dp[i][j] = dp[i + 1][j + 1] + 1
                    } else {
                        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
        }

        var spans: [OCRDiffSpan] = []
        var i = 0
        var j = 0
        while i < m && j < n {
            if lhs[i] == rhs[j] {
                spans.append(OCRDiffSpan(kind: .equal, text: lhs[i]))
                i += 1
                j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                spans.append(OCRDiffSpan(kind: .removed, text: lhs[i]))
                i += 1
            } else {
                spans.append(OCRDiffSpan(kind: .added, text: rhs[j]))
                j += 1
            }
        }
        while i < m {
            spans.append(OCRDiffSpan(kind: .removed, text: lhs[i]))
            i += 1
        }
        while j < n {
            spans.append(OCRDiffSpan(kind: .added, text: rhs[j]))
            j += 1
        }
        return coalesceSpans(spans)
    }

    private static func coalesceSpans(_ spans: [OCRDiffSpan]) -> [OCRDiffSpan] {
        var merged: [OCRDiffSpan] = []
        for span in spans where !span.text.isEmpty {
            if var last = merged.last, last.kind == span.kind {
                last.text += span.text
                merged[merged.count - 1] = last
            } else {
                merged.append(OCRDiffSpan(id: merged.count, kind: span.kind, text: span.text))
            }
        }
        return merged.enumerated().map { OCRDiffSpan(id: $0.offset, kind: $0.element.kind, text: $0.element.text) }
    }

    // MARK: - Tokenization & Regex Utilities

    private static func splitPreservingSeparators(_ text: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var currentIsWord: Bool? = nil

        for ch in text {
            let isWord = ch.isLetter || ch.isNumber || ch == "'" || ch == "’"
            if let prev = currentIsWord, prev != isWord {
                tokens.append(current)
                current = String(ch)
                currentIsWord = isWord
            } else {
                current.append(ch)
                currentIsWord = isWord
            }
        }
        if !current.isEmpty {
            tokens.append(current)
        }
        return tokens
    }

    private static func replaceRegex(_ text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}

// MARK: - M7 Part B.5 Find & Replace Engine

public struct FindReplaceOptions: Equatable, Sendable {
    public var caseSensitive: Bool
    public var wholeWord: Bool
    /// 12-18: treat the query as an ICU regular expression and the replacement as a `$1` template.
    public var useRegex: Bool
    /// 12-18: match and rewrite visible text only, never `{…}` override blocks or `\N`/`\h` escapes.
    public var preserveASSTags: Bool

    public init(caseSensitive: Bool = false, wholeWord: Bool = false, useRegex: Bool = false, preserveASSTags: Bool = false) {
        self.caseSensitive = caseSensitive
        self.wholeWord = wholeWord
        self.useRegex = useRegex
        self.preserveASSTags = preserveASSTags
    }
}

/// Count and replace-all entry points kept for glossary Apply-All and the self-test.
/// 12-18: delegates to `ASSTagSafeReplaceEngine`; invalid regex queries count and replace nothing.
public enum FindReplaceEngine: Sendable {
    /// Counts total occurrences of `query` across all provided cue strings.
    public static func countMatches(
        in texts: [String],
        query: String,
        options: FindReplaceOptions = FindReplaceOptions()
    ) -> Int {
        ASSTagSafeReplaceEngine.countMatches(in: texts, query: query, options: options)
    }

    /// Replaces all occurrences of `query` in `text` with `replacement` (literal unless `options.useRegex`).
    public static func replaceAll(
        in text: String,
        query: String,
        replacement: String,
        options: FindReplaceOptions = FindReplaceOptions()
    ) -> (text: String, replacements: Int) {
        guard let outcome = try? ASSTagSafeReplaceEngine.replace(
            in: text, query: query, replacement: replacement, options: options
        ), outcome.replacements > 0 else { return (text, 0) }
        return (outcome.text, outcome.replacements)
    }
}

public struct SubtitleCleanupOptions: Equatable, Sendable {
    public var stripSDH = false
    public var normalizeTypography = false
    public var collapseSpaces = false
    public var removeEmptyOrZeroDuration = false
    public var mergeDuplicates = false
    // The master track holds visible text only. Retain the selected originals for safety checks.
    package var comparisonSources: [Int: [SubCompareCue]]?

    @concurrent
    package static func sources(rows: [SubCompareRow], tracks: [SubCompareTrack]) async throws -> [Int: [SubCompareCue]] {
        var lookup = [UUID: [Int: SubCompareCue]]()
        for track in tracks {
            try Task.checkCancellation()
            lookup[track.id] = Dictionary(track.cues.map { ($0.index, $0) }, uniquingKeysWith: { first, _ in first })
        }
        var sources = [Int: [SubCompareCue]]()
        for (offset, row) in rows.enumerated() {
            try Task.checkCancellation()
            guard let slot = row.selectedTrackSlot, let cell = row.cells[slot] else { continue }
            let originals = cell.cueIndices.compactMap { lookup[cell.trackID]?[$0] }
            if originals.count == cell.cueIndices.count { sources[offset + 1] = originals }
        }
        return sources
    }

    public init(stripSDH: Bool = false, normalizeTypography: Bool = false, collapseSpaces: Bool = false,
                removeEmptyOrZeroDuration: Bool = false, mergeDuplicates: Bool = false) {
        self.stripSDH = stripSDH
        self.normalizeTypography = normalizeTypography
        self.collapseSpaces = collapseSpaces
        self.removeEmptyOrZeroDuration = removeEmptyOrZeroDuration
        self.mergeDuplicates = mergeDuplicates
    }

    public static let all = Self(stripSDH: true, normalizeTypography: true, collapseSpaces: true,
                                 removeEmptyOrZeroDuration: true, mergeDuplicates: true)
}

/// Works on export copies in playback order. Never mark a cleanup as a human approval.
extension SubtitleCleanupEngine {
    public static func clean(
        _ cues: [ExportableSubtitleCue], options: SubtitleCleanupOptions
    ) -> [ExportableSubtitleCue] {
        guard options != SubtitleCleanupOptions() else { return cues }
        var output: [ExportableSubtitleCue] = []
        var previousRaw: ExportableSubtitleCue?
        for raw in cues {
            if Task.isCancelled { return cues }
            var cue = raw
            let sources = options.comparisonSources?[raw.index] ?? []
            let protected = cue.isTypeset || cue.isNoise || ((options.stripSDH || options.mergeDuplicates)
                && (options.comparisonSources != nil && sources.isEmpty || isProtected(cue, sources: sources)))
            let prior = previousRaw
            previousRaw = nil
            if !protected {
                cue.text = cleanText(cue.text, options)
                if cue.isDualSpeaker {
                    cue.secondaryText = cleanText(cue.secondaryText, options)
                    if cue.text.isEmpty {
                        cue.text = cue.secondaryText
                        cue.secondaryText = ""
                    }
                    if cue.secondaryText.isEmpty { cue.isDualSpeaker = false }
                }
                if options.stripSDH && cue.text.isEmpty { continue }
            }
            if options.removeEmptyOrZeroDuration &&
                (cue.endMs <= cue.startMs || cue.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                continue
            }
            if options.mergeDuplicates, !protected,
               !isAnimated(raw.text), !isAnimated(raw.secondaryText),
               !sources.contains(where: { isAnimated($0.rawText) || $0.inlineEffectTags.contains(where: isAnimated) }) {
                previousRaw = raw
                if let prior, let previous = output.last, cue.startMs >= prior.startMs,
                   cue.startMs - previous.endMs <= 500, identical(prior, raw, options: options) {
                    output[output.count - 1].endMs = max(previous.endMs, cue.endMs)
                    continue
                }
            }
            output.append(cue)
        }
        return output
    }

    private static func identical(_ a: ExportableSubtitleCue, _ b: ExportableSubtitleCue,
                                  options: SubtitleCleanupOptions) -> Bool {
        // Compare before cleanup. Generated ASS uses zone/typeset for style and dual-speaker state for layer.
        var comparable = b
        comparable.index = a.index
        comparable.startMs = a.startMs
        comparable.endMs = a.endMs
        guard comparable == a, a.text.utf8.elementsEqual(b.text.utf8),
              a.secondaryText.utf8.elementsEqual(b.secondaryText.utf8) else { return false }
        guard let sources = options.comparisonSources else { return true }
        guard let left = sources[a.index], left.count == 1, let first = left.first,
              let right = sources[b.index], right.count == 1, let second = right.first else { return false }
        // At the parser's storage limit the original strings may differ beyond the retained prefix.
        return first.rawText.count < 2000 && first.rawText.utf8.elementsEqual(second.rawText.utf8)
            && first.styleName == second.styleName && first.actorName == second.actorName
            && first.layer == second.layer && (!first.isASSFormat || first.layer != nil)
            && first.isASSFormat == second.isASSFormat && first.effectField == second.effectField
            && first.inlineEffectTags == second.inlineEffectTags
    }

    private static func isProtected(_ cue: ExportableSubtitleCue, sources: [SubCompareCue]) -> Bool {
        func protectedText(_ text: String) -> Bool {
            text.contains(/\\(?i:pos|move|org)\s*\(|\\[pP]\s*[1-9]/)
                || text.contains(/[\[(]\s*(?i:(?:TL|translator|editor)(?:['’]s)?\s*notes?)\s*:/)
        }
        if protectedText(cue.text) || protectedText(cue.secondaryText) { return true }
        if SubtitleTimingAuditEngine.signReason(for: TimingAuditCueInput(cue)) != nil { return true }
        return sources.contains {
            protectedText($0.rawText) || SubtitleTimingAuditEngine.signReason(for: TimingAuditCueInput($0)) != nil
        }
    }

    private static func isAnimated(_ text: String) -> Bool {
        text.contains(/\\(?i:t\s*\(|k[oft]?\s*[-+]?\d)/)
    }

    private static func cleanText(_ text: String, _ options: SubtitleCleanupOptions) -> String {
        var result = text
        if options.stripSDH {
            // Only remove recognized stage directions. Brackets alone do not identify SDH.
            result = result.replacing(/[♪♫]+/, with: "")
                .replacing(/[\[(][ \t]*(?i:music(?: playing)?|sighs?|laughs?|laughter|gasps?|whispers?|applause|crying|sobbing|singing|screams?|footsteps|door (?:slams?|opens?|closes?)|phone ringing|crowd cheering|inaudible)[ \t]*[\])][ \t]*/, with: "")
                .replacing(/(?m)^([ \t]*(?:[-–—][ \t]*)?(?:\{[^{}\r\n]*\})*)[A-Z][A-Z0-9 .’'_-]{0,39}:[ \t]*/) { String($0.1) }
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if result.replacing(/\{[^{}]*\}/, with: "").allSatisfy(\.isWhitespace) { return "" }
        }
        if options.normalizeTypography {
            result = result.replacingOccurrences(of: "--", with: "—")
                .replacing(/(^|[\s(\[—])"/) { "\($0.1)“" }
                .replacing(/(^|[\s(\[—])'/) { "\($0.1)‘" }
                .replacingOccurrences(of: "\"", with: "”")
                .replacingOccurrences(of: "'", with: "’")
        }
        if options.collapseSpaces {
            result = result.replacing(/[ \t]+/, with: " ")
                .replacing(/[ ]*\n[ ]*/, with: "\n").trimmingCharacters(in: .whitespaces)
        }
        return result
    }
}
