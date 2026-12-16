import Foundation

// MARK: - 12-6a Deterministic Two-Tier JP CC ↔ English Pairing

/// How a Japanese CC track was moved onto the English timeline before pairing.
public enum JPCCAlignmentMethod: String, Codable, Sendable, Equatable {
    /// Tier A: CC text matched against a video-locked Stage 1.5 transcript.
    case asrAnchored
    /// Tier B: cue-activity cross-correlation with piecewise offsets, then monotonic DP.
    case offsetDP
}

/// Structured diagnostics for one JP CC pairing run.
public struct JPCCAlignmentReport: Equatable, Codable, Sendable {
    public var method: JPCCAlignmentMethod
    /// Automatic shift (ms) added to CC times. For ASR anchoring this is the median anchor shift.
    public var estimatedOffsetMs: Int
    /// The user's explicit Offset Nudge, applied on top of the automatic shift.
    public var manualNudgeMs: Int
    /// Number of distinct piecewise offset segments (1 means one constant shift).
    public var segmentCount: Int
    /// Paired dialogue cues as a share of all dialogue cues, `0...100`.
    public var matchedPercent: Int
    /// Cues left unpaired, including SDH and other non-dialogue cues.
    public var unpairedCount: Int
    public var dialogueCueCount: Int
    public var nonDialogueCueCount: Int

    public init(
        method: JPCCAlignmentMethod, estimatedOffsetMs: Int, manualNudgeMs: Int, segmentCount: Int,
        matchedPercent: Int, unpairedCount: Int, dialogueCueCount: Int, nonDialogueCueCount: Int
    ) {
        self.method = method
        self.estimatedOffsetMs = estimatedOffsetMs
        self.manualNudgeMs = manualNudgeMs
        self.segmentCount = max(1, segmentCount)
        self.matchedPercent = min(100, max(0, matchedPercent))
        self.unpairedCount = max(0, unpairedCount)
        self.dialogueCueCount = max(0, dialogueCueCount)
        self.nonDialogueCueCount = max(0, nonDialogueCueCount)
    }

    public var effectiveOffsetMs: Int { estimatedOffsetMs + manualNudgeMs }

    /// Concise pill copy, e.g. `Paired via ASR · 97%` or `Offset +1.85 s · 94%`.
    public var pillTitle: String {
        switch method {
        case .asrAnchored:
            let nudge = manualNudgeMs == 0 ? "" : " \(Self.formatSeconds(manualNudgeMs))"
            return "Paired via ASR\(nudge) · \(matchedPercent)%"
        case .offsetDP:
            let parts = segmentCount > 1 ? " · \(segmentCount) parts" : ""
            return "Offset \(Self.formatSeconds(effectiveOffsetMs))\(parts) · \(matchedPercent)%"
        }
    }

    /// Signed seconds with two decimals, e.g. `+1.85 s` or `-0.40 s`.
    public static func formatSeconds(_ ms: Int) -> String {
        let sign = ms < 0 ? "-" : "+"
        let value = Double(abs(ms)) / 1000
        return sign + String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value) + " s"
    }
}

/// The pairing produced by ``JPCCAligner/align(rows:cues:asrSegments:nudgeMs:)``.
public struct JPCCPairing: Equatable, Sendable {
    public var report: JPCCAlignmentReport
    /// Every CC cue (including SDH) moved onto the English timeline, in time order.
    public var retimedCues: [SubCompareCue]
    /// English row ID → paired CC cue IDs in time order.
    public var rowCueIDs: [UUID: [UUID]]
    /// Unpaired CC cue IDs (SDH, signs and unmatched dialogue) in time order.
    public var unpairedCueIDs: [UUID]

    public init(report: JPCCAlignmentReport, retimedCues: [SubCompareCue], rowCueIDs: [UUID: [UUID]], unpairedCueIDs: [UUID]) {
        self.report = report
        self.retimedCues = retimedCues
        self.rowCueIDs = rowCueIDs
        self.unpairedCueIDs = unpairedCueIDs
    }

    public var unpairedCues: [SubCompareCue] {
        let ids = Set(unpairedCueIDs)
        return retimedCues.filter { ids.contains($0.id) }
    }
}

/// Zero-AI two-tier aligner for attaching a Japanese CC track to English Sub Compare rows.
///
/// - Tier A runs when a Stage 1.5 transcript exists: CC text is matched monotonically against the
///   video-locked transcript with character-bigram similarity and inherits its timestamps, so
///   broadcast vs. Blu-ray commercial or eyecatch cuts resolve against ground-truth audio.
/// - Tier B otherwise cross-correlates cue activity to find a global shift, re-solves it across
///   gaps longer than 15 s, then pairs cues with a monotonic 1:1 / 1:2 / 2:1 dynamic program.
///
/// Non-dialogue cues (vector drawings, Sign/Typeset styles, bracketed SDH and `♪`-only cues) never
/// take part in scoring and always stay unpaired with their original text intact.
public enum JPCCAligner: Sendable {
    public static let majorGapMs = 15_000
    public static let maxSearchLagMs = 300_000
    static let pairToleranceMs = 350
    static let minimumPairScore = 0.12
    static let minimumTextSimilarity = 0.3
    static let minimumASRCoverage = 0.4
    static let splitGain = 1.15
    static let textDPCellLimit = 4_500_000
    static let pairingChunkCellLimit = 2_000_000

    // MARK: Public entry points

    public static func align(
        rows: [SubCompareRow],
        cues: [SubCompareCue],
        asrSegments: [CachedSTTSegment]? = nil,
        nudgeMs: Int = 0
    ) -> JPCCPairing {
        let ordered = cues.sorted { $0.startMs == $1.startMs ? $0.index < $1.index : $0.startMs < $1.startMs }
        let english = rows
            .sorted { $0.masterStartMs == $1.masterStartMs ? $0.rowIndex < $1.rowIndex : $0.masterStartMs < $1.masterStartMs }
            .map { row -> Span in
                let start = SubtitleTime.clamp(row.masterStartMs)
                return Span(start: start, end: max(start + 1, SubtitleTime.clamp(row.masterEndMs)),
                            length: englishLength(row.masterText), id: row.id)
            }
        let keys = ordered.map(dialogueKey(for:))
        let dialogue = ordered.indices.filter { !keys[$0].isEmpty }

        let method: JPCCAlignmentMethod
        let shifts: Shifts
        if let asrSegments, !asrSegments.isEmpty,
           let anchored = asrAnchoredShifts(cues: ordered, keys: keys, dialogue: dialogue, asr: asrSegments) {
            method = .asrAnchored
            shifts = anchored
        } else {
            method = .offsetDP
            shifts = piecewiseOffsets(english: english, cues: ordered, keys: keys, dialogue: dialogue)
        }

        var retimed = ordered
        for i in retimed.indices {
            let start = max(0, SubtitleTime.clamp(ordered[i].startMs + shifts.start[i] + nudgeMs))
            retimed[i].startMs = start
            retimed[i].endMs = max(start, SubtitleTime.clamp(ordered[i].endMs + shifts.end[i] + nudgeMs))
        }

        // Piecewise shifts can reorder neighbors at a cut, so pair in retimed order.
        let japanese = dialogue.map { i in
            Span(start: retimed[i].startMs, end: max(retimed[i].startMs + 1, retimed[i].endMs),
                 length: max(1, keys[i].count), id: retimed[i].id)
        }.sorted { $0.start < $1.start }
        var rowCueIDs: [UUID: [UUID]] = [:]
        var paired = Set<UUID>()
        for group in pair(english: english, japanese: japanese) {
            let cueIDs = group.japanese.map { japanese[$0].id }
            for e in group.english { rowCueIDs[english[e].id, default: []].append(contentsOf: cueIDs) }
            paired.formUnion(cueIDs)
        }
        let unpaired = retimed.map(\.id).filter { !paired.contains($0) }
        let matched = dialogue.isEmpty ? 0 : Int((Double(paired.count) / Double(dialogue.count) * 100).rounded())
        let report = JPCCAlignmentReport(
            method: method, estimatedOffsetMs: shifts.dominant, manualNudgeMs: nudgeMs, segmentCount: shifts.segments,
            matchedPercent: matched, unpairedCount: unpaired.count,
            dialogueCueCount: dialogue.count, nonDialogueCueCount: ordered.count - dialogue.count
        )
        return JPCCPairing(report: report, retimedCues: retimed, rowCueIDs: rowCueIDs, unpairedCueIDs: unpaired)
    }

    /// 12-13 timing-score speech reference: dialogue CC cues on the English (video) timeline after
    /// Tier A / Tier B retiming and Offset Nudge, so post-eyecatch and post-offset lines score where
    /// they are spoken. SDH, signs and `♪`-only cues are excluded.
    public static func speechIntervals(for pairing: JPCCPairing) -> [SpeechInterval] {
        SpeechInterval.fromCues(pairing.retimedCues.filter { !isNonDialogue($0) })
    }

    /// Same as `speechIntervals(for:)` for retimed cues kept by the caller.
    public static func speechIntervals(retimedCues: [SubCompareCue]) -> [SpeechInterval] {
        SpeechInterval.fromCues(retimedCues.filter { !isNonDialogue($0) })
    }

    /// Writes the paired CC text (and any enriched Romaji / AI EN layers) into each row.
    /// Rows without a pair are cleared.
    public static func apply(_ pairing: JPCCPairing, to rows: [SubCompareRow]) -> [SubCompareRow] {
        let cues = Dictionary(pairing.retimedCues.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return rows.map { source in
            var row = source
            row.originalCC = ""
            row.romaji = ""
            row.aiTranslation = ""
            row.speakerLabel = ""
            row.reconciliationTooltip = ""
            row.referenceConfidence = nil
            let matches = (pairing.rowCueIDs[row.id] ?? []).compactMap { cues[$0] }
            guard !matches.isEmpty else { return row }
            row.referenceConfidence = matches.compactMap(\.confidence).min()
            let start = SubtitleTime.clamp(row.masterStartMs)
            let end = max(start + 1, SubtitleTime.clamp(row.masterEndMs))
            // Pin each reference to the row span so the shared layer writer keeps every paired cue.
            let references = matches.map { cue in
                var segment = cue.reference ?? CachedEnrichedSTTSegment(id: cue.id, startMs: cue.startMs, endMs: cue.endMs,
                                                                         language: "jpn", text: cue.text)
                segment.startMs = start
                segment.endMs = end
                return segment
            }
            return OriginalCCReferenceHelper.alignReferenceLayers(rows: [row], enrichedSegments: references, toleranceMs: 0)[0]
        }
    }

    // MARK: Non-dialogue filter & text keys

    /// True for cues that never take part in scoring: vector drawings, Sign/Typeset styles,
    /// bracketed SDH-only lines and `♪`-only music cues.
    public static func isNonDialogue(_ cue: SubCompareCue) -> Bool {
        dialogueKey(for: cue).isEmpty
    }

    static func dialogueKey(for cue: SubCompareCue) -> String {
        if cue.isVectorDrawing || cue.text == SubCompareCue.drawingSummary { return "" }
        if let style = cue.styleName?.lowercased(),
           style.contains("sign") || style.contains("typeset") || style == "ts" || style.hasPrefix("ts-") || style.hasPrefix("ts_") {
            return ""
        }
        return normalizedKey(cue.text)
    }

    /// NFKC, override tags and bracketed SDH spans removed, katakana folded to hiragana,
    /// then lowercase letters and digits only.
    public static func normalizedKey(_ text: String) -> String {
        var folded = text.precomposedStringWithCompatibilityMapping
        folded = folded.replacing(/\{[^{}]*\}/, with: "").replacing("\\N", with: " ").replacing("\\n", with: " ")
        folded = stripBracketed(folded)
        folded = folded.applyingTransform(.hiraganaToKatakana, reverse: true) ?? folded
        var scalars = String.UnicodeScalarView()
        for scalar in folded.unicodeScalars where CharacterSet.alphanumerics.contains(scalar) { scalars.append(scalar) }
        return String(scalars).lowercased()
    }

    // NFKC already maps fullwidth （）［］＜＞ onto their ASCII forms. 「」 and 『』 are quotes, not SDH.
    private static let bracketPairs: [Character: Character] = [
        "(": ")", "[": "]", "<": ">", "〔": "〕", "【": "】", "《": "》", "〈": "〉", "｟": "｠",
    ]
    private static let bracketClosers = Set(bracketPairs.values)

    static func stripBracketed(_ text: String) -> String {
        var output = ""
        var expected: [Character] = []
        for character in text {
            if let closer = bracketPairs[character] {
                expected.append(closer)
            } else if let last = expected.last, character == last {
                expected.removeLast()
            } else if expected.isEmpty, !bracketClosers.contains(character) {
                output.append(character)
            }
        }
        // An unclosed opener hides nothing: drop only the bracket characters.
        guard expected.isEmpty else {
            return String(text.filter { bracketPairs[$0] == nil && !bracketClosers.contains($0) })
        }
        return output
    }

    static func englishLength(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + (CharacterSet.alphanumerics.contains($1) ? 1 : 0) }
    }

    // MARK: Shared span model

    struct Span: Sendable {
        var start: Int
        var end: Int
        var length: Int
        var id: UUID
    }

    /// Per-cue start and end shifts in CC order, plus report diagnostics.
    struct Shifts: Sendable {
        var start: [Int]
        var end: [Int]
        var dominant: Int
        var segments: Int
    }

    // MARK: Tier A — Stage 1.5 ASR anchoring

    private static func asrAnchoredShifts(
        cues: [SubCompareCue], keys: [String], dialogue: [Int], asr: [CachedSTTSegment]
    ) -> Shifts? {
        let transcript = asr
            .sorted { $0.startMs < $1.startMs }
            .map { segment -> (start: Int, end: Int, key: String) in
                let start = SubtitleTime.clamp(segment.startMs)
                return (start, max(start + 1, SubtitleTime.clamp(segment.endMs)), normalizedKey(segment.text))
            }
            .filter { !$0.key.isEmpty }
        let n = dialogue.count, m = transcript.count
        guard n > 0, m > 0, n * m <= textDPCellLimit else { return nil }

        let ccKeys = dialogue.map { keys[$0] }
        let ccGrams = ccKeys.map(bigrams)
        let asrGrams = transcript.map { bigrams($0.key) }
        let ccPairGrams = n > 1 ? (0..<(n - 1)).map { bigrams(ccKeys[$0] + ccKeys[$0 + 1]) } : []
        let asrPairGrams = m > 1 ? (0..<(m - 1)).map { bigrams(transcript[$0].key + transcript[$0 + 1].key) } : []

        // Monotonic text DP: best[i][j] over the first i CC cues and j transcript segments.
        let width = m + 1
        var best = [Float](repeating: 0, count: (n + 1) * width)
        var move = [UInt8](repeating: 0, count: (n + 1) * width)
        for i in 0...n {
            for j in 0...m where i > 0 || j > 0 {
                var value: Float = -1
                var choice: UInt8 = 0
                if i > 0, j > 0 {
                    let s = dice(ccGrams[i - 1], asrGrams[j - 1])
                    if s >= minimumTextSimilarity { value = best[(i - 1) * width + j - 1] + Float(s); choice = 1 }
                }
                if i > 0, best[(i - 1) * width + j] > value { value = best[(i - 1) * width + j]; choice = 2 }
                if j > 0, best[i * width + j - 1] > value { value = best[i * width + j - 1]; choice = 3 }
                // A merge scores once, so it only wins when the joined text fits better than a 1:1 pair.
                if i > 0, j > 1 {
                    let s = dice(ccGrams[i - 1], asrPairGrams[j - 2])
                    let candidate = best[(i - 1) * width + j - 2] + Float(s)
                    if s >= minimumTextSimilarity, candidate > value + 0.0001 { value = candidate; choice = 4 }
                }
                if i > 1, j > 0 {
                    let s = dice(ccPairGrams[i - 2], asrGrams[j - 1])
                    let candidate = best[(i - 2) * width + j - 1] + Float(s)
                    if s >= minimumTextSimilarity, candidate > value + 0.0001 { value = candidate; choice = 5 }
                }
                best[i * width + j] = max(0, value)
                move[i * width + j] = choice
            }
        }

        // Backtrack into exact transcript spans per dialogue position.
        var spans: [Int: (start: Int, end: Int)] = [:]
        var i = n, j = m
        while i > 0 || j > 0 {
            switch move[i * width + j] {
            case 1:
                spans[i - 1] = (transcript[j - 1].start, transcript[j - 1].end)
                i -= 1; j -= 1
            case 4:
                spans[i - 1] = (transcript[j - 2].start, transcript[j - 1].end)
                i -= 1; j -= 2
            case 5:
                let a = max(1, ccKeys[i - 2].count), b = max(1, ccKeys[i - 1].count)
                let span = transcript[j - 1]
                let split = span.start + (span.end - span.start) * a / (a + b)
                spans[i - 2] = (span.start, split)
                spans[i - 1] = (split, span.end)
                i -= 2; j -= 1
            case 2: i -= 1
            case 3: j -= 1
            default: if i > 0 { i -= 1 } else { j -= 1 }
            }
        }
        // A transcript of a different video (or a poor one) falls back to Tier B.
        guard Double(spans.count) / Double(n) >= minimumASRCoverage else { return nil }

        let anchors = spans.keys.sorted().map { d -> (ccStart: Int, shift: Int) in
            let cue = cues[dialogue[d]]
            return (cue.startMs, spans[d]!.start - cue.startMs)
        }
        var start = [Int](repeating: 0, count: cues.count)
        var cursor = 0
        for index in cues.indices {
            let time = cues[index].startMs
            while cursor + 1 < anchors.count, anchors[cursor + 1].ccStart <= time { cursor += 1 }
            let previous = anchors[cursor]
            if time >= previous.ccStart, cursor + 1 < anchors.count,
               anchors[cursor + 1].ccStart - time < time - previous.ccStart {
                start[index] = anchors[cursor + 1].shift
            } else {
                start[index] = previous.shift
            }
        }
        var end = start
        for (d, span) in spans {
            let index = dialogue[d]
            start[index] = span.start - cues[index].startMs
            end[index] = span.end - cues[index].endMs
        }

        let sorted = anchors.map(\.shift).sorted()
        var segments = 1
        if anchors.count > 2 {
            for k in 1..<(anchors.count - 1)
            where abs(anchors[k].shift - anchors[k - 1].shift) > 1_000 && abs(anchors[k + 1].shift - anchors[k].shift) <= 1_000 {
                segments += 1
            }
        }
        return Shifts(start: start, end: end, dominant: sorted[sorted.count / 2], segments: segments)
    }

    static func bigrams(_ key: String) -> Set<UInt64> {
        let scalars = Array(key.unicodeScalars)
        guard scalars.count > 1 else { return scalars.isEmpty ? [] : [UInt64(scalars[0].value)] }
        var result = Set<UInt64>(minimumCapacity: scalars.count)
        for k in 0..<(scalars.count - 1) {
            result.insert(UInt64(scalars[k].value) << 32 | UInt64(scalars[k + 1].value))
        }
        return result
    }

    static func dice(_ a: Set<UInt64>, _ b: Set<UInt64>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let (small, large) = a.count <= b.count ? (a, b) : (b, a)
        var shared = 0
        for gram in small where large.contains(gram) { shared += 1 }
        return 2 * Double(shared) / Double(a.count + b.count)
    }

    // MARK: Tier B — global + piecewise offset

    private static func piecewiseOffsets(english: [Span], cues: [SubCompareCue], keys: [String], dialogue: [Int]) -> Shifts {
        let reference = english.filter { $0.length > 0 }.sorted { $0.start < $1.start }
        let spans = dialogue.map { Span(start: cues[$0].startMs, end: max(cues[$0].startMs + 1, cues[$0].endMs),
                                        length: keys[$0].count, id: cues[$0].id) }
        guard !reference.isEmpty, !spans.isEmpty else {
            return Shifts(start: Array(repeating: 0, count: cues.count), end: Array(repeating: 0, count: cues.count),
                          dominant: 0, segments: 1)
        }
        let maxDuration = reference.map { $0.end - $0.start }.max() ?? 0
        let global = estimateOffset(reference: reference, maxDuration: maxDuration, spans: spans[...])

        // Split points: CC gaps over 15 s, plus English gaps over 15 s mapped back through the global shift.
        var boundaries = Set<Int>()
        var reach = spans[0].end
        for k in 1..<max(1, spans.count) {
            if spans[k].start - reach > majorGapMs { boundaries.insert(k) }
            reach = max(reach, spans[k].end)
        }
        // Either edge of an English gap may be the one the global shift lines up with.
        var englishGaps: [[Int]] = []
        var englishReach = reference[0].end
        for k in 1..<max(1, reference.count) {
            if reference[k].start - englishReach > majorGapMs {
                englishGaps.append([englishReach - global.offset, reference[k].start - global.offset])
            }
            englishReach = max(englishReach, reference[k].end)
        }

        var segments = segmentRanges(count: spans.count, boundaries: boundaries)
        var offsets = segments.map { solveSegment(spans[$0], reference: reference, maxDuration: maxDuration, global: global.offset) }

        // English-side gaps: split a CC segment there only when both halves fit clearly better.
        for candidates in englishGaps {
            var bestSplit: (segment: Int, cut: Int, left: (offset: Int, score: Double), right: (offset: Int, score: Double))?
            for gapTime in candidates {
                guard let s = segments.firstIndex(where: { spans[$0.lowerBound].start < gapTime && spans[$0.upperBound - 1].start > gapTime })
                else { continue }
                let range = segments[s]
                guard let cut = range.first(where: { spans[$0].start > gapTime }), cut - range.lowerBound >= 3, range.upperBound - cut >= 3
                else { continue }
                let left = solveSegment(spans[range.lowerBound..<cut], reference: reference, maxDuration: maxDuration, global: offsets[s].offset)
                let right = solveSegment(spans[cut..<range.upperBound], reference: reference, maxDuration: maxDuration, global: offsets[s].offset)
                guard left.score + right.score > offsets[s].score * splitGain else { continue }
                if let current = bestSplit, current.left.score + current.right.score >= left.score + right.score { continue }
                bestSplit = (s, cut, left, right)
            }
            guard let split = bestSplit else { continue }
            let range = segments[split.segment]
            segments.replaceSubrange(split.segment...split.segment, with: [range.lowerBound..<split.cut, split.cut..<range.upperBound])
            offsets.replaceSubrange(split.segment...split.segment, with: [split.left, split.right])
        }

        // Per-cue shifts: dialogue cues take their segment; others take the nearest dialogue cue's shift.
        var dialogueShift = [Int](repeating: global.offset, count: spans.count)
        for (s, range) in segments.enumerated() { for k in range { dialogueShift[k] = offsets[s].offset } }
        var shifts = [Int](repeating: global.offset, count: cues.count)
        var position = 0
        for index in cues.indices {
            while position + 1 < dialogue.count, cues[dialogue[position + 1]].startMs <= cues[index].startMs { position += 1 }
            var nearest = position
            if position + 1 < dialogue.count,
               cues[dialogue[position + 1]].startMs - cues[index].startMs < cues[index].startMs - cues[dialogue[position]].startMs {
                nearest = position + 1
            }
            shifts[index] = dialogueShift[nearest]
        }

        // Count distinct offset groups and report the shift covering the most cues.
        var groups: [(offset: Int, cues: Int)] = []
        for (s, range) in segments.enumerated() {
            if let last = groups.last, abs(last.offset - offsets[s].offset) <= 250 {
                groups[groups.count - 1].cues += range.count
            } else {
                groups.append((offsets[s].offset, range.count))
            }
        }
        let dominant = groups.max { $0.cues < $1.cues }?.offset ?? global.offset
        return Shifts(start: shifts, end: shifts, dominant: dominant, segments: groups.count)
    }

    private static func segmentRanges(count: Int, boundaries: Set<Int>) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        var lower = 0
        for k in boundaries.sorted() where k > lower && k < count {
            ranges.append(lower..<k)
            lower = k
        }
        ranges.append(lower..<count)
        return ranges
    }

    /// Keeps the inherited shift unless this segment's own best shift fits clearly better.
    private static func solveSegment(
        _ spans: ArraySlice<Span>, reference: [Span], maxDuration: Int, global: Int
    ) -> (offset: Int, score: Double) {
        let inherited = overlapScore(reference: reference, maxDuration: maxDuration, spans: spans, offset: global)
        guard spans.count >= 3 else { return (global, inherited) }
        let local = estimateOffset(reference: reference, maxDuration: maxDuration, spans: spans)
        return local.score > inherited * splitGain + 1 ? local : (global, inherited)
    }

    /// Coarse 100 ms vote histogram of start/end differences, then a 10 ms overlap refinement.
    static func estimateOffset(
        reference: [Span], maxDuration: Int, spans: ArraySlice<Span>
    ) -> (offset: Int, score: Double) {
        let bin = 100
        let radius = maxSearchLagMs / bin
        var votes = [Double](repeating: 0, count: radius * 2 + 1)
        let starts = reference.map(\.start)
        for span in spans {
            var k = lowerBound(starts, span.start - maxSearchLagMs)
            while k < reference.count, reference[k].start <= span.start + maxSearchLagMs {
                let startLag = (reference[k].start - span.start) / bin
                let endLag = (reference[k].end - span.end) / bin
                if abs(startLag) <= radius { votes[startLag + radius] += 1 }
                if abs(endLag) <= radius { votes[endLag + radius] += 1 }
                k += 1
            }
        }
        var bestBin = radius
        var bestVotes = -1.0
        for b in votes.indices {
            let smoothed = (b > 0 ? votes[b - 1] : 0) + votes[b] + (b + 1 < votes.count ? votes[b + 1] : 0)
            if smoothed > bestVotes || (smoothed == bestVotes && abs(b - radius) < abs(bestBin - radius)) {
                bestVotes = smoothed
                bestBin = b
            }
        }
        let coarse = (bestBin - radius) * bin
        var best = (offset: coarse, score: -1.0)
        for lag in stride(from: coarse - 250, through: coarse + 250, by: 10) {
            let score = overlapScore(reference: reference, maxDuration: maxDuration, spans: spans, offset: lag)
            if score > best.score || (score == best.score && abs(lag - coarse) < abs(best.offset - coarse)) {
                best = (lag, score)
            }
        }
        return best
    }

    /// Total overlap in seconds between English activity and shifted CC activity.
    static func overlapScore(reference: [Span], maxDuration: Int, spans: ArraySlice<Span>, offset: Int) -> Double {
        let starts = reference.map(\.start)
        var total = 0
        for span in spans {
            let start = span.start + offset, end = span.end + offset
            var k = lowerBound(starts, start - maxDuration)
            while k < reference.count, reference[k].start < end {
                total += max(0, min(end, reference[k].end) - max(start, reference[k].start))
                k += 1
            }
        }
        return Double(total) / 1000
    }

    private static func lowerBound(_ values: [Int], _ target: Int) -> Int {
        var low = 0, high = values.count
        while low < high {
            let mid = (low + high) / 2
            if values[mid] < target { low = mid + 1 } else { high = mid }
        }
        return low
    }

    // MARK: Monotonic 1:1 / 1:2 / 2:1 pairing

    struct PairGroup: Equatable, Sendable {
        var english: [Int]
        var japanese: [Int]
    }

    /// Pairs time-sorted English rows with offset-corrected Japanese dialogue spans.
    static func pair(english: [Span], japanese: [Span]) -> [PairGroup] {
        guard !english.isEmpty, !japanese.isEmpty else { return [] }
        let totalEnglish = english.reduce(0) { $0 + $1.length }
        let totalJapanese = japanese.reduce(0) { $0 + $1.length }
        let ratio = totalEnglish > 0 && totalJapanese > 0 ? Double(totalEnglish) / Double(totalJapanese) : 2

        var groups: [PairGroup] = []
        for chunk in chunks(english: english, japanese: japanese) {
            groups += pairChunk(english: english, japanese: japanese, rows: chunk.english, cues: chunk.japanese, ratio: ratio)
        }
        return groups
    }

    /// Independent windows separated by quiet gaps, so the DP stays small on long files.
    private static func chunks(english: [Span], japanese: [Span]) -> [(english: Range<Int>, japanese: Range<Int>)] {
        var result: [(english: Range<Int>, japanese: Range<Int>)] = []
        var e = 0, j = 0
        while e < english.count || j < japanese.count {
            let e0 = e, j0 = j
            var reach = Int.min
            while true {
                let nextE = e < english.count ? english[e].start : Int.max
                let nextJ = j < japanese.count ? japanese[j].start : Int.max
                let next = min(nextE, nextJ)
                if next == Int.max { break }
                let started = e > e0 || j > j0
                if started, next > reach + 1_000 { break }
                if started, (e - e0) * (j - j0) >= pairingChunkCellLimit { break }
                if nextE <= nextJ { reach = max(reach, english[e].end); e += 1 } else { reach = max(reach, japanese[j].end); j += 1 }
            }
            result.append((e0..<e, j0..<j))
        }
        return result
    }

    private static func pairChunk(
        english: [Span], japanese: [Span], rows: Range<Int>, cues: Range<Int>, ratio: Double
    ) -> [PairGroup] {
        let n = rows.count, m = cues.count
        guard n > 0, m > 0 else { return [] }
        func row(_ i: Int) -> Span { english[rows.lowerBound + i] }
        func cue(_ j: Int) -> Span { japanese[cues.lowerBound + j] }

        let width = m + 1
        var best = [Double](repeating: 0, count: (n + 1) * width)
        var move = [UInt8](repeating: 0, count: (n + 1) * width)
        for i in 0...n {
            for j in 0...m where i > 0 || j > 0 {
                var value = -1.0
                var choice: UInt8 = 0
                if i > 0, j > 0, let s = score([row(i - 1)], [cue(j - 1)], ratio: ratio) {
                    value = best[(i - 1) * width + j - 1] + s; choice = 1
                }
                if i > 0, best[(i - 1) * width + j] > value { value = best[(i - 1) * width + j]; choice = 2 }
                if j > 0, best[i * width + j - 1] > value { value = best[i * width + j - 1]; choice = 3 }
                if i > 0, j > 1, let s = score([row(i - 1)], [cue(j - 2), cue(j - 1)], ratio: ratio) {
                    let candidate = best[(i - 1) * width + j - 2] + s
                    if candidate > value + 1e-9 { value = candidate; choice = 4 }
                }
                if i > 1, j > 0, let s = score([row(i - 2), row(i - 1)], [cue(j - 1)], ratio: ratio) {
                    let candidate = best[(i - 2) * width + j - 1] + s
                    if candidate > value + 1e-9 { value = candidate; choice = 5 }
                }
                best[i * width + j] = max(0, value)
                move[i * width + j] = choice
            }
        }

        var groups: [PairGroup] = []
        var i = n, j = m
        let r = rows.lowerBound, c = cues.lowerBound
        while i > 0 || j > 0 {
            switch move[i * width + j] {
            case 1: groups.append(PairGroup(english: [r + i - 1], japanese: [c + j - 1])); i -= 1; j -= 1
            case 4: groups.append(PairGroup(english: [r + i - 1], japanese: [c + j - 2, c + j - 1])); i -= 1; j -= 2
            case 5: groups.append(PairGroup(english: [r + i - 2, r + i - 1], japanese: [c + j - 1])); i -= 2; j -= 1
            case 2: i -= 1
            case 3: j -= 1
            default: if i > 0 { i -= 1 } else { j -= 1 }
            }
        }
        return groups.reversed()
    }

    /// Temporal fit weighted by how close the group's EN/JP length ratio is to the episode's ratio.
    /// Every member must touch the opposite side, so a merge never swallows a distant neighbor.
    static func score(_ rows: [Span], _ cues: [Span], ratio: Double) -> Double? {
        for member in rows where !cues.contains(where: { touches(member, $0) }) { return nil }
        for member in cues where !rows.contains(where: { touches(member, $0) }) { return nil }
        let a = (start: rows.map(\.start).min()!, end: rows.map(\.end).max()!)
        let b = (start: cues.map(\.start).min()!, end: cues.map(\.end).max()!)
        let overlap = max(0, min(a.end, b.end) - max(a.start, b.start))
        let temporal: Double
        if overlap > 0 {
            let union = max(a.end, b.end) - min(a.start, b.start)
            let shorter = max(1, min(a.end - a.start, b.end - b.start))
            temporal = 0.5 * Double(overlap) / Double(max(1, union)) + 0.5 * Double(overlap) / Double(shorter)
        } else {
            let distance = abs((a.start + a.end) / 2 - (b.start + b.end) / 2)
            temporal = 0.15 * max(0, 1 - Double(distance) / Double(pairToleranceMs * 4))
        }
        let englishLength = rows.reduce(0) { $0 + $1.length }
        let japaneseLength = cues.reduce(0) { $0 + $1.length }
        let lengthFit: Double
        if englishLength == 0 {
            lengthFit = 0.5
        } else {
            let deviation = abs(log2(Double(englishLength) / (Double(max(1, japaneseLength)) * ratio)))
            lengthFit = max(0, 1 - 0.35 * deviation)
        }
        let result = temporal * (0.7 + 0.3 * lengthFit)
        return result >= minimumPairScore ? result : nil
    }

    private static func touches(_ a: Span, _ b: Span) -> Bool {
        if min(a.end, b.end) > max(a.start, b.start) { return true }
        return abs((a.start + a.end) / 2 - (b.start + b.end) / 2) <= pairToleranceMs
            || abs(a.start - b.end) <= pairToleranceMs || abs(b.start - a.end) <= pairToleranceMs
    }
}
