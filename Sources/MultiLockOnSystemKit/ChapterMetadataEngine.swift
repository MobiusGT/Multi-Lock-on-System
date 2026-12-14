import Foundation

/// Detected chapter editing workflow mode for an MKV source video.
public enum ChapterWorkflowMode: String, Equatable, Codable, Sendable {
    /// Source has 2+ existing container chapters ready to rename or adjust.
    case renameExisting = "rename"
    /// Source has 0–1 chapters and benefits from structural/hybrid generation.
    case generateNew = "generate"
}

/// Lightweight dialogue interval used by the zero-AI chapter boundary proposer to spot OP/ED and eyecatch gaps.
public struct ChapterDialogueSpan: Equatable, Hashable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var text: String

    public init(startMs: Int, endMs: Int, text: String = "") {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
    }
}

/// Editable chapter draft shown in `ExportSheetView` (`S-056`) and serialized to `FFMETADATA1`.
public struct ChapterDraft: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var title: String
    public var startMs: Int
    public var endMs: Int
    public var kind: MediaChapterKind
    public var isConfirmed: Bool
    public var isUnsure: Bool
    public var unsureReason: String?
    public var originalTitle: String?
    public var sourceNote: String?

    public var durationMs: Int {
        max(0, endMs - startMs)
    }

    /// Chapters `>= 30 s` expose targeted First 30s and Last 30s previews; shorter chapters use one full preview.
    public var usesSplitPreview: Bool {
        durationMs >= 30_000
    }

    /// Targeted `[startMs, min(endMs, startMs + 30_000)]` preview interval.
    public var firstPreviewRangeMs: (startMs: Int, endMs: Int) {
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart + 100, min(endMs, safeStart + 30_000))
        return (safeStart, safeEnd)
    }

    /// Targeted `[max(startMs, endMs - 30_000), endMs]` preview interval.
    public var lastPreviewRangeMs: (startMs: Int, endMs: Int) {
        let safeEnd = max(startMs + 100, endMs)
        let safeStart = max(startMs, safeEnd - 30_000)
        return (safeStart, safeEnd)
    }

    public var formattedStart: String {
        ChapterMetadataEngine.formatTimestampMs(startMs)
    }

    public var formattedEnd: String {
        ChapterMetadataEngine.formatTimestampMs(endMs)
    }

    public var formattedDuration: String {
        let totalSec = max(0, durationMs) / 1_000
        let m = totalSec / 60
        let s = totalSec % 60
        return String(format: "%d:%02d", m, s)
    }

    public init(
        id: UUID = UUID(),
        title: String,
        startMs: Int,
        endMs: Int,
        kind: MediaChapterKind? = nil,
        isConfirmed: Bool = false,
        isUnsure: Bool = false,
        unsureReason: String? = nil,
        originalTitle: String? = nil,
        sourceNote: String? = nil
    ) {
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart, endMs)
        self.id = id
        self.title = title
        self.startMs = safeStart
        self.endMs = safeEnd
        self.kind = kind ?? ChapterHelper.classify(title: title, durationMs: safeEnd - safeStart)
        self.isConfirmed = isConfirmed
        self.isUnsure = isUnsure
        self.unsureReason = unsureReason
        self.originalTitle = originalTitle
        self.sourceNote = sourceNote
    }

    public init(mediaChapter: MediaChapter) {
        let isGeneric = ChapterMetadataEngine.isGenericChapterTitle(mediaChapter.title)
        let displayTitle = mediaChapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(
            title: displayTitle.isEmpty ? "Chapter \(mediaChapter.id + 1)" : displayTitle,
            startMs: mediaChapter.startMs,
            endMs: mediaChapter.endMs,
            kind: mediaChapter.kind,
            isConfirmed: !isGeneric,
            isUnsure: false,
            unsureReason: nil,
            originalTitle: mediaChapter.title,
            sourceNote: "Existing"
        )
    }
}

/// Summary of probed container chapter structure used to choose Rename vs. Generate mode and ordered-chapter protection.
public struct ChapterDetectionSummary: Equatable, Sendable {
    public var mode: ChapterWorkflowMode
    public var existingChapterCount: Int
    public var genericChapterCount: Int
    public var hasOrderedChapters: Bool

    public var hasGenericPlaceholders: Bool {
        genericChapterCount > 0
    }

    public var badgeTitle: String {
        switch mode {
        case .renameExisting:
            if genericChapterCount > 0 {
                return "Existing Chapters — Rename Ready"
            }
            return "Existing Chapters (\(existingChapterCount))"
        case .generateNew:
            return "No Chapters — Generate New"
        }
    }

    public var detailText: String {
        switch mode {
        case .renameExisting:
            if genericChapterCount > 0 {
                return "\(existingChapterCount) container chapters found (\(genericChapterCount) generic placeholder\(genericChapterCount == 1 ? "" : "s")). Ready to rename."
            }
            return "\(existingChapterCount) named container chapters found. Edit inline or opt in to AI spoiler-free renaming."
        case .generateNew:
            if existingChapterCount == 1 {
                return "Only 1 container chapter found. Propose zero-AI structural boundaries or generate spoiler-free AI chapters."
            }
            return "No container chapters found. Propose zero-AI structural boundaries or generate spoiler-free AI chapters."
        }
    }

    public init(
        mode: ChapterWorkflowMode,
        existingChapterCount: Int,
        genericChapterCount: Int,
        hasOrderedChapters: Bool
    ) {
        self.mode = mode
        self.existingChapterCount = existingChapterCount
        self.genericChapterCount = genericChapterCount
        self.hasOrderedChapters = hasOrderedChapters
    }
}

/// Pure-Swift `S-056` Hybrid Spoiler-Free MKV Chapter engine:
/// - Generic placeholder title detection (`Chapter 1`, `Chapter 01`, `Part A`, timestamp-only, blank)
/// - Zero-AI hybrid boundary proposal from OP/ED metadata, major scene cuts (`>= 0.30`), and dialogue gaps
/// - Spec-compliant `FFMETADATA1` serialization with safe escaping (preventing trailing-backslash header corruption)
public enum ChapterMetadataEngine: Sendable {
    /// Minimum visual scene-change score treated as a major structural cut.
    public static let defaultMajorSceneCutThreshold: Double = 0.30

    private static let genericPlaceholderPatterns: [NSRegularExpression] = {
        let patterns = [
            // Chapter 1, Chapter 01, Ch. 2, Track 03, Title 4, Scene 5, Segment 6, Clip 7, Section 8, Index 9
            #"^(?i)(?:chapter|ch\.?|track|title|scene|segment|clip|section|index|bookmark)\s*#?\s*(?:\d+|[ivxlcdm]+)$"#,
            // Standalone Part A / Part B / Part 1 / Part 01 / Act 1 / Act I / A Part / B-Part (without descriptive subtitle)
            #"^(?i)(?:part|act)\s*(?:[a-z]|\d+|[ivxlcdm]+)$"#,
            #"^(?i)(?:[ab])\s*[-]?\s*part$"#,
            // Bare numbers: 1, 01, #02
            #"^#?\d{1,3}$"#,
            // Timestamp-only titles: 00:00:00.000, 0:01:23,456, 01:23, 00:00:00
            #"^\d{1,2}:\d{2}(?::\d{2})?(?:[.,]\d{1,9})?$"#,
            // Japanese generic chapter labels: チャプター1, チャプター 01, 第1章
            #"^(?:チャプター\s*\d+|第\s*\d+\s*[章話部])$"#,
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: []) }
    }()

    // MARK: - Generic Chapter Detection

    /// Returns `true` when `rawTitle` is blank, a generic placeholder (`Chapter 1`, `Chapter 01`, `Part A`),
    /// or a timestamp-only label (`00:00:00.000`).
    public static func isGenericChapterTitle(_ rawTitle: String) -> Bool {
        let cleaned = stripControlCharacters(rawTitle).trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return true }
        let range = NSRange(location: 0, length: (cleaned as NSString).length)
        for regex in genericPlaceholderPatterns {
            if regex.firstMatch(in: cleaned, options: [], range: range) != nil {
                return true
            }
        }
        return false
    }

    /// Analyzes probed container chapters and ordered-chapter status to determine Rename vs. Generate mode.
    public static func analyze(
        chapters: [MediaChapter],
        hasOrderedChapters: Bool = false
    ) -> ChapterDetectionSummary {
        let mode: ChapterWorkflowMode = chapters.count >= 2 ? .renameExisting : .generateNew
        let genericCount = chapters.reduce(into: 0) { count, chapter in
            if isGenericChapterTitle(chapter.title) { count += 1 }
        }
        return ChapterDetectionSummary(
            mode: mode,
            existingChapterCount: chapters.count,
            genericChapterCount: genericCount,
            hasOrderedChapters: hasOrderedChapters
        )
    }

    // MARK: - Zero-AI Hybrid Boundary Proposal

    /// Proposes a sensible zero-AI baseline chapter list clamped cleanly within `[0, durationMs]` with zero overlaps.
    /// - When 2+ existing container chapters exist, normalizes and returns them ready for renaming.
    /// - When 0–1 container chapters exist, proposes structural boundaries using OP/ED windows, major scene cuts (`>= 0.30`),
    ///   and large dialogue gaps.
    public static func proposeBaselineChapters(
        existingChapters: [MediaChapter],
        durationMs: Int,
        sceneBoundaries: [SceneCutBoundary] = [],
        dialogueSpans: [ChapterDialogueSpan] = [],
        majorCutThreshold: Double = defaultMajorSceneCutThreshold,
        hasOpeningTemplate: Bool = false,
        hasEndingTemplate: Bool = false
    ) -> [ChapterDraft] {
        let maxExistingEnd = existingChapters.map(\.endMs).max() ?? 0
        let maxDialogueEnd = dialogueSpans.map(\.endMs).max() ?? 0
        let totalMs = max(durationMs, maxExistingEnd, maxDialogueEnd)
        guard totalMs > 0 else { return [] }

        // Rename Existing mode when container already carries 2+ chapters.
        if existingChapters.count >= 2 {
            let drafts = existingChapters.enumerated().map { idx, ch -> ChapterDraft in
                var draft = ChapterDraft(mediaChapter: ch)
                if draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    draft.title = "Chapter \(idx + 1)"
                }
                return draft
            }
            return normalizeChapters(drafts, durationMs: totalMs)
        }

        // Generate New mode (0–1 existing chapters): detect OP/ED gaps, midpoint eyecatch, and major scene cuts.
        let majorCuts = sceneBoundaries
            .filter { $0.timestampMs > 0 && $0.timestampMs < totalMs && $0.isMajor(threshold: majorCutThreshold) }
            .map(\.timestampMs)
            .sorted()

        let sortedSpans = dialogueSpans
            .filter { $0.endMs > $0.startMs }
            .map { ChapterDialogueSpan(startMs: min($0.startMs, totalMs), endMs: min($0.endMs, totalMs), text: $0.text) }
            .sorted { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return lhs.endMs < rhs.endMs
            }

        // Merge overlapping dialogue spans so gaps represent true non-dialogue intervals.
        var mergedSpeech: [(startMs: Int, endMs: Int)] = []
        for span in sortedSpans {
            if let last = mergedSpeech.last, span.startMs <= last.endMs {
                mergedSpeech[mergedSpeech.count - 1] = (last.startMs, max(last.endMs, span.endMs))
            } else {
                mergedSpeech.append((span.startMs, span.endMs))
            }
        }

        // Build non-dialogue gap windows inside [0, totalMs].
        var gaps: [(startMs: Int, endMs: Int)] = []
        var cursor = 0
        for speech in mergedSpeech {
            if speech.startMs > cursor {
                gaps.append((cursor, speech.startMs))
            }
            cursor = max(cursor, speech.endMs)
        }
        if cursor < totalMs {
            gaps.append((cursor, totalMs))
        }

        func snapToMajorCut(_ ms: Int, toleranceMs: Int = 2_500) -> Int {
            guard !majorCuts.isEmpty else { return ms }
            var best = ms
            var bestDist = toleranceMs + 1
            for cut in majorCuts {
                let dist = abs(cut - ms)
                if dist < bestDist {
                    bestDist = dist
                    best = cut
                } else if cut > ms + toleranceMs {
                    break
                }
            }
            return best
        }

        // Preserve any single OP/ED chapter already tagged in the container if valid.
        var opWindow: (startMs: Int, endMs: Int)? = existingChapters
            .first(where: { $0.kind == .opening && $0.endMs > $0.startMs })
            .map { ($0.startMs, $0.endMs) }
        var edWindow: (startMs: Int, endMs: Int)? = existingChapters
            .first(where: { $0.kind == .ending && $0.endMs > $0.startMs })
            .map { ($0.startMs, $0.endMs) }

        let isEpisodeLength = totalMs >= 12 * 60_000
        let opMinDuration = hasOpeningTemplate ? 55_000 : 65_000
        let edMinDuration = hasEndingTemplate ? 55_000 : 65_000

        // Detect OP-like long non-dialogue gap in the first third of an episode.
        if opWindow == nil, isEpisodeLength, !mergedSpeech.isEmpty {
            let maxOPStart = min(totalMs / 3, 6 * 60_000)
            if let gap = gaps.first(where: { g in
                let dur = g.endMs - g.startMs
                return g.startMs <= maxOPStart && dur >= opMinDuration && dur <= 135_000
            }) {
                let s = gap.startMs < 3_000 ? 0 : snapToMajorCut(gap.startMs)
                let e = snapToMajorCut(gap.endMs)
                if e - s >= 45_000 {
                    opWindow = (s, e)
                }
            }
        }

        // Detect ED-like long non-dialogue gap in the final quarter of an episode.
        if edWindow == nil, isEpisodeLength, !mergedSpeech.isEmpty {
            let minEDStart = Int(Double(totalMs) * 0.72)
            let opEnd = opWindow?.endMs ?? 0
            if let gap = gaps.reversed().first(where: { g in
                let dur = g.endMs - g.startMs
                return g.startMs >= max(minEDStart, opEnd + 60_000) && dur >= edMinDuration && dur <= 145_000
            }) {
                let s = snapToMajorCut(gap.startMs)
                let e = (totalMs - gap.endMs) < 3_000 ? totalMs : snapToMajorCut(gap.endMs)
                if e - s >= 45_000 {
                    edWindow = (s, e)
                }
            }
        }

        // Build ordered structural segments.
        struct SegmentSpec {
            var startMs: Int
            var endMs: Int
            var title: String
            var kind: MediaChapterKind
            var note: String
        }

        var segments: [SegmentSpec] = []
        var bodyStart = 0
        if let op = opWindow {
            if op.startMs >= 10_000 {
                segments.append(SegmentSpec(startMs: 0, endMs: op.startMs, title: "Prologue", kind: .other, note: "Dialogue Gap"))
            }
            segments.append(SegmentSpec(startMs: op.startMs >= 10_000 ? op.startMs : 0, endMs: op.endMs, title: "Opening", kind: .opening, note: "OP Gap"))
            bodyStart = op.endMs
        }

        let bodyEnd = edWindow?.startMs ?? totalMs
        if bodyEnd > bodyStart {
            let bodyDuration = bodyEnd - bodyStart
            if bodyDuration >= 4 * 60_000 {
                // Find the strongest eyecatch / midpoint break between 38% and 65% of the main body.
                let midLo = bodyStart + Int(Double(bodyDuration) * 0.38)
                let midHi = bodyStart + Int(Double(bodyDuration) * 0.65)
                let midGap = gaps
                    .filter { $0.startMs >= midLo && $0.endMs <= midHi && ($0.endMs - $0.startMs) >= 4_500 }
                    .max(by: { ($0.endMs - $0.startMs) < ($1.endMs - $1.startMs) })

                let splitMs: Int?
                let splitNote: String
                if let midGap {
                    splitMs = snapToMajorCut((midGap.startMs + midGap.endMs) / 2, toleranceMs: 4_000)
                    splitNote = "Dialogue Gap"
                } else {
                    let targetMid = bodyStart + bodyDuration / 2
                    let midCut = majorCuts
                        .filter { $0 >= midLo && $0 <= midHi }
                        .min(by: { abs($0 - targetMid) < abs($1 - targetMid) })
                    splitMs = midCut
                    splitNote = midCut != nil ? "Scene Cut" : "Structural"
                }

                if let split = splitMs, split > bodyStart + 30_000, bodyEnd - split > 30_000 {
                    segments.append(SegmentSpec(startMs: bodyStart, endMs: split, title: "Part A", kind: .other, note: splitNote))
                    segments.append(SegmentSpec(startMs: split, endMs: bodyEnd, title: "Part B", kind: .other, note: splitNote))
                } else if segments.isEmpty && !majorCuts.isEmpty {
                    // Use up to 3 well-spaced major scene cuts for general videos without OP/ED.
                    let chosenCuts = selectSpacedCuts(majorCuts, startMs: bodyStart, endMs: bodyEnd, maxSplits: 3, minSpacingMs: max(30_000, bodyDuration / 5))
                    if chosenCuts.isEmpty {
                        segments.append(SegmentSpec(startMs: bodyStart, endMs: bodyEnd, title: "Part A", kind: .other, note: "Structural"))
                    } else {
                        var segStart = bodyStart
                        for (idx, cut) in chosenCuts.enumerated() {
                            segments.append(SegmentSpec(startMs: segStart, endMs: cut, title: "Part \(idx + 1)", kind: .other, note: "Scene Cut"))
                            segStart = cut
                        }
                        segments.append(SegmentSpec(startMs: segStart, endMs: bodyEnd, title: "Part \(chosenCuts.count + 1)", kind: .other, note: "Scene Cut"))
                    }
                } else {
                    segments.append(SegmentSpec(startMs: bodyStart, endMs: bodyEnd, title: "Main Feature", kind: .other, note: "Structural"))
                }
            } else {
                segments.append(SegmentSpec(startMs: bodyStart, endMs: bodyEnd, title: segments.isEmpty ? "Main Feature" : "Part A", kind: .other, note: "Structural"))
            }
        }

        if let ed = edWindow {
            segments.append(SegmentSpec(startMs: ed.startMs, endMs: ed.endMs, title: "Ending", kind: .ending, note: "ED Gap"))
            if totalMs - ed.endMs >= 8_000 {
                let tailDur = totalMs - ed.endMs
                let tailTitle = tailDur <= 45_000 ? "Next Episode Preview" : "Epilogue"
                let tailKind: MediaChapterKind = tailDur <= 45_000 ? .preview : .other
                segments.append(SegmentSpec(startMs: ed.endMs, endMs: totalMs, title: tailTitle, kind: tailKind, note: "Structural"))
            }
        }

        let drafts = segments.map { seg in
            ChapterDraft(
                title: seg.title,
                startMs: seg.startMs,
                endMs: seg.endMs,
                kind: seg.kind,
                isConfirmed: false,
                isUnsure: false,
                unsureReason: nil,
                originalTitle: nil,
                sourceNote: seg.note
            )
        }
        return normalizeChapters(drafts, durationMs: totalMs)
    }

    private static func selectSpacedCuts(
        _ cuts: [Int],
        startMs: Int,
        endMs: Int,
        maxSplits: Int,
        minSpacingMs: Int
    ) -> [Int] {
        guard maxSplits > 0, endMs > startMs + minSpacingMs * 2 else { return [] }
        let span = endMs - startMs
        var picked: [Int] = []
        for idx in 1...maxSplits {
            let target = startMs + Int(Double(span) * (Double(idx) / Double(maxSplits + 1)))
            let minBound = (picked.last ?? startMs) + minSpacingMs
            let maxBound = endMs - minSpacingMs
            guard minBound <= maxBound else { break }
            if let candidate = cuts
                .filter({ $0 >= minBound && $0 <= maxBound })
                .min(by: { abs($0 - target) < abs($1 - target) })
            {
                picked.append(candidate)
            }
        }
        return picked
    }

    // MARK: - Normalization & Validation

    /// Returns chapters sorted by `startMs`, clamped cleanly to `[0, durationMs]`, with monotonic `startMs <= endMs`,
    /// zero overlaps, control characters stripped, and non-empty titles.
    public static func normalizeChapters(
        _ chapters: [ChapterDraft],
        durationMs: Int? = nil
    ) -> [ChapterDraft] {
        guard !chapters.isEmpty else { return [] }
        let maxBound = durationMs.flatMap { $0 > 0 ? $0 : nil }

        let sorted = chapters.sorted { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            return lhs.endMs < rhs.endMs
        }

        var result: [ChapterDraft] = []
        result.reserveCapacity(sorted.count)

        for (idx, raw) in sorted.enumerated() {
            var item = raw
            var start = max(0, item.startMs)
            var end = max(start, item.endMs)

            if let maxBound {
                start = min(start, maxBound)
                end = min(max(start, end), maxBound)
            }

            if let prev = result.last {
                if start < prev.endMs {
                    // Trim previous chapter's end if start is strictly after previous start; otherwise advance start.
                    if start > prev.startMs {
                        result[result.count - 1].endMs = start
                    } else {
                        start = prev.endMs
                        end = max(start, end)
                        if let maxBound {
                            start = min(start, maxBound)
                            end = min(max(start, end), maxBound)
                        }
                    }
                }
            }

            let sanitizedTitle = sanitizeTitle(item.title, fallbackIndex: idx + 1)
            item.title = sanitizedTitle
            item.startMs = start
            item.endMs = max(start, end)
            item.kind = ChapterHelper.classify(title: sanitizedTitle, durationMs: item.durationMs)
            result.append(item)
        }

        return result
    }

    // MARK: - Safe FFMETADATA1 Serialization

    /// Removes ASCII/Unicode control characters (preserving `\n` after normalizing `\r\n`/`\r`).
    public static func stripControlCharacters(_ raw: String) -> String {
        let unified = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(unified.unicodeScalars.count)
        for scalar in unified.unicodeScalars {
            let v = scalar.value
            if v == 0x0A { // LF
                scalars.append(scalar)
            } else if v < 0x20 || v == 0x7F || (v >= 0x80 && v <= 0x9F) {
                continue
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    /// Escapes a metadata value per FFmpeg's `FFMETADATA1` specification (`\`, `=`, `;`, `#`, and `\n`).
    /// Escaping `\` to `\\` guarantees a trailing backslash at the end of a chapter title can never
    /// swallow the line break and corrupt the following `[CHAPTER]` header.
    public static func escapeFFMetadataValue(_ raw: String) -> String {
        let cleaned = stripControlCharacters(raw)
        var out = ""
        out.reserveCapacity(cleaned.count + 8)
        for ch in cleaned {
            switch ch {
            case "\\", "=", ";", "#", "\n":
                out.append("\\")
                out.append(ch)
            default:
                out.append(ch)
            }
        }
        return out
    }

    /// Serializes chapters into a valid UTF-8 `FFMETADATA1` document ready for `ffmpeg -i <meta> -map_chapters <idx>`.
    public static func serializeFFMetadata(
        chapters: [ChapterDraft],
        durationMs: Int? = nil
    ) -> String {
        let normalized = normalizeChapters(chapters, durationMs: durationMs)
        var lines: [String] = [";FFMETADATA1"]
        lines.reserveCapacity(1 + normalized.count * 5)

        for chapter in normalized {
            let safeStart = max(0, chapter.startMs)
            let safeEnd = max(safeStart, chapter.endMs)
            let trimmedTitle = stripControlCharacters(chapter.title)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let escapedTitle = escapeFFMetadataValue(trimmedTitle)

            lines.append("[CHAPTER]")
            lines.append("TIMEBASE=1/1000")
            lines.append("START=\(safeStart)")
            lines.append("END=\(safeEnd)")
            lines.append("title=\(escapedTitle)")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Timestamp Formatting & Parsing

    /// Formats milliseconds as `HH:MM:SS.mmm` (or `MM:SS.mmm` under 1 hour).
    public static func formatTimestampMs(_ ms: Int) -> String {
        let safe = max(0, ms)
        let hours = safe / 3_600_000
        let minutes = (safe % 3_600_000) / 60_000
        let seconds = (safe % 60_000) / 1_000
        let millis = safe % 1_000
        if hours > 0 {
            return String(format: "%02ld:%02ld:%02ld.%03ld", hours, minutes, seconds, millis)
        }
        return String(format: "%02ld:%02ld.%03ld", minutes, seconds, millis)
    }

    /// Parses `HH:MM:SS.mmm`, `HH:MM:SS`, `MM:SS.mmm`, or `MM:SS` into milliseconds.
    public static func parseTimestampMs(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return SubtitleTime.parse(trimmed, allowShort: true)
    }

    private static func sanitizeTitle(_ raw: String, fallbackIndex: Int) -> String {
        let cleaned = stripControlCharacters(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty {
            return "Chapter \(fallbackIndex)"
        }
        return String(cleaned.prefix(120))
    }
}
