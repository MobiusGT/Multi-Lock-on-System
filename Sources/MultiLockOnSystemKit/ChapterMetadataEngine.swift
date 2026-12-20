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

/// Errors raised when importing external chapter files (OGM `.txt` or Matroska `.xml`).
public enum ChapterImportError: Error, LocalizedError, Equatable, Sendable {
    case emptyOrUnrecognized
    case invalidXML(String)
    case unsupportedFormat(String)

    public var errorDescription: String? {
        switch self {
        case .emptyOrUnrecognized:
            "No valid chapters were found in this file."
        case .invalidXML(let detail):
            "Couldn’t parse Matroska XML chapters: \(detail)"
        case .unsupportedFormat(let ext):
            "Unsupported chapter file extension '.\(ext)'. Choose an OGM .txt or Matroska .xml file."
        }
    }
}

/// Pure-Swift `S-056` Hybrid Spoiler-Free MKV Chapter engine:
/// - Generic placeholder title detection (`Chapter 1`, `Chapter 01`, `Part A`, timestamp-only, blank)
/// - Zero-AI hybrid boundary proposal from OP/ED metadata, major scene cuts (`>= 0.30`), and dialogue gaps
/// - Zero-AI `vDSP` acoustic OP/ED chapter generation
/// - OGM `.txt` and Matroska `.xml` chapter import & export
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

    // MARK: - Zero-AI vDSP Acoustic OP/ED Chapter Bridge (12-15b-1)

    /// Deterministically builds clean anime chapter markers from `vDSP` acoustic OP/ED matches
    /// (`Prologue` if OP starts `> 10 s`, `Opening`, `Part A`, optional `Part B` if a mid-break/eyecatch hint exists,
    /// `Ending`, and `Preview` / `Epilogue` if content follows ED) with zero LLM/AI calls.
    public static func buildChaptersFromAcousticThemes(
        matches: [AcousticThemeMatch],
        durationMs: Int,
        midBreakHintMs: Int? = nil,
        sceneBoundaries: [SceneCutBoundary] = [],
        dialogueSpans: [ChapterDialogueSpan] = [],
        majorCutThreshold: Double = defaultMajorSceneCutThreshold
    ) -> [ChapterDraft] {
        let maxMatchEnd = matches.map(\.endMs).max() ?? 0
        let totalMs = max(durationMs, maxMatchEnd)
        guard totalMs > 0 else { return [] }

        let validMatches = matches
            .filter { $0.endMs > $0.startMs && $0.startMs < totalMs }
            .map {
                AcousticThemeMatch(
                    label: $0.label,
                    startMs: max(0, $0.startMs),
                    endMs: min(totalMs, $0.endMs),
                    confidence: $0.confidence
                )
            }

        var opMatch: AcousticThemeMatch?
        var edMatch: AcousticThemeMatch?

        for match in validMatches {
            let role = classifyAcousticThemeRole(label: match.label, startMs: match.startMs, totalMs: totalMs)
            switch role {
            case .opening:
                if let current = opMatch {
                    if match.confidence > current.confidence { opMatch = match }
                } else {
                    opMatch = match
                }
            case .ending:
                if let current = edMatch {
                    if match.confidence > current.confidence { edMatch = match }
                } else {
                    edMatch = match
                }
            case .none:
                break
            }
        }

        // Prevent overlap if a short video or noisy match placed ED before OP end.
        if let op = opMatch, let ed = edMatch, ed.startMs < op.endMs {
            if ed.confidence > op.confidence {
                opMatch = nil
            } else {
                edMatch = nil
            }
        }

        var drafts: [ChapterDraft] = []
        var bodyStart = 0

        if let op = opMatch {
            if op.startMs > 10_000 {
                drafts.append(
                    ChapterDraft(
                        title: "Prologue",
                        startMs: 0,
                        endMs: op.startMs,
                        kind: .other,
                        isConfirmed: false,
                        sourceNote: "vDSP OP/ED"
                    )
                )
                drafts.append(
                    ChapterDraft(
                        title: "Opening",
                        startMs: op.startMs,
                        endMs: op.endMs,
                        kind: .opening,
                        isConfirmed: false,
                        sourceNote: "vDSP OP/ED"
                    )
                )
            } else {
                drafts.append(
                    ChapterDraft(
                        title: "Opening",
                        startMs: 0,
                        endMs: op.endMs,
                        kind: .opening,
                        isConfirmed: false,
                        sourceNote: "vDSP OP/ED"
                    )
                )
            }
            bodyStart = op.endMs
        }

        let bodyEnd = edMatch?.startMs ?? totalMs
        if bodyEnd > bodyStart {
            let bodyDuration = bodyEnd - bodyStart
            let resolvedMidBreak = resolveMidBreakMs(
                explicitHintMs: midBreakHintMs,
                bodyStart: bodyStart,
                bodyEnd: bodyEnd,
                sceneBoundaries: sceneBoundaries,
                dialogueSpans: dialogueSpans,
                majorCutThreshold: majorCutThreshold
            )

            if let split = resolvedMidBreak {
                drafts.append(
                    ChapterDraft(
                        title: "Part A",
                        startMs: bodyStart,
                        endMs: split,
                        kind: .other,
                        isConfirmed: false,
                        sourceNote: "vDSP OP/ED"
                    )
                )
                drafts.append(
                    ChapterDraft(
                        title: "Part B",
                        startMs: split,
                        endMs: bodyEnd,
                        kind: .other,
                        isConfirmed: false,
                        sourceNote: "vDSP OP/ED"
                    )
                )
            } else if bodyDuration > 0 {
                let title = (opMatch != nil || edMatch != nil) ? "Part A" : "Main Feature"
                drafts.append(
                    ChapterDraft(
                        title: title,
                        startMs: bodyStart,
                        endMs: bodyEnd,
                        kind: .other,
                        isConfirmed: false,
                        sourceNote: "vDSP OP/ED"
                    )
                )
            }
        }

        if let ed = edMatch {
            drafts.append(
                ChapterDraft(
                    title: "Ending",
                    startMs: ed.startMs,
                    endMs: ed.endMs,
                    kind: .ending,
                    isConfirmed: false,
                    sourceNote: "vDSP OP/ED"
                )
            )
            let tailMs = totalMs - ed.endMs
            if tailMs >= 5_000 {
                let isPreview = tailMs <= 45_000
                drafts.append(
                    ChapterDraft(
                        title: isPreview ? "Preview" : "Epilogue",
                        startMs: ed.endMs,
                        endMs: totalMs,
                        kind: isPreview ? .preview : .other,
                        isConfirmed: false,
                        sourceNote: "vDSP OP/ED"
                    )
                )
            }
        }

        return normalizeChapters(drafts, durationMs: totalMs)
    }

    private enum AcousticThemeRole {
        case opening
        case ending
        case none
    }

    private static func classifyAcousticThemeRole(label: String, startMs: Int, totalMs: Int) -> AcousticThemeRole {
        let lower = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.range(of: #"(?:^|[\s_\-])(?:op\d*|opening|intro)(?:$|[\s_\-])"#, options: .regularExpression) != nil
            || lower.hasPrefix("op")
        {
            return .opening
        }
        if lower.range(of: #"(?:^|[\s_\-])(?:ed\d*|ending|outro)(?:$|[\s_\-])"#, options: .regularExpression) != nil
            || lower.hasPrefix("ed")
        {
            return .ending
        }
        guard totalMs > 0 else { return .none }
        let ratio = Double(startMs) / Double(totalMs)
        if ratio < 0.40 { return .opening }
        if ratio >= 0.60 { return .ending }
        return .none
    }

    private static func resolveMidBreakMs(
        explicitHintMs: Int?,
        bodyStart: Int,
        bodyEnd: Int,
        sceneBoundaries: [SceneCutBoundary],
        dialogueSpans: [ChapterDialogueSpan],
        majorCutThreshold: Double
    ) -> Int? {
        let margin = 30_000
        guard bodyEnd - bodyStart > margin * 2 else { return nil }
        if let hint = explicitHintMs, hint > bodyStart + margin, hint < bodyEnd - margin {
            return hint
        }

        let bodyDuration = bodyEnd - bodyStart
        guard bodyDuration >= 4 * 60_000 else { return nil }
        let midLo = bodyStart + Int(Double(bodyDuration) * 0.38)
        let midHi = bodyStart + Int(Double(bodyDuration) * 0.65)

        let majorCuts = sceneBoundaries
            .filter { $0.timestampMs >= midLo && $0.timestampMs <= midHi && $0.isMajor(threshold: majorCutThreshold) }
            .map(\.timestampMs)
            .sorted()

        let sortedSpans = dialogueSpans
            .filter { $0.endMs > $0.startMs && $0.endMs > bodyStart && $0.startMs < bodyEnd }
            .map { (startMs: max(bodyStart, $0.startMs), endMs: min(bodyEnd, $0.endMs)) }
            .sorted { $0.startMs < $1.startMs }

        var merged: [(startMs: Int, endMs: Int)] = []
        for span in sortedSpans {
            if let last = merged.last, span.startMs <= last.endMs {
                merged[merged.count - 1] = (last.startMs, max(last.endMs, span.endMs))
            } else {
                merged.append(span)
            }
        }

        var gaps: [(startMs: Int, endMs: Int)] = []
        var cursor = bodyStart
        for speech in merged {
            if speech.startMs > cursor { gaps.append((cursor, speech.startMs)) }
            cursor = max(cursor, speech.endMs)
        }
        if cursor < bodyEnd { gaps.append((cursor, bodyEnd)) }

        if let midGap = gaps
            .filter({ $0.startMs >= midLo && $0.endMs <= midHi && ($0.endMs - $0.startMs) >= 4_500 })
            .max(by: { ($0.endMs - $0.startMs) < ($1.endMs - $1.startMs) })
        {
            let center = (midGap.startMs + midGap.endMs) / 2
            let snapped = majorCuts.min(by: { abs($0 - center) < abs($1 - center) })
            let chosen = snapped.flatMap { abs($0 - center) <= 4_000 ? $0 : nil } ?? center
            if chosen > bodyStart + margin, chosen < bodyEnd - margin { return chosen }
        }

        let targetMid = bodyStart + bodyDuration / 2
        if let midCut = majorCuts.min(by: { abs($0 - targetMid) < abs($1 - targetMid) }),
           midCut > bodyStart + margin, midCut < bodyEnd - margin
        {
            return midCut
        }
        return nil
    }

    // MARK: - OGM (.txt) Chapter Parser & Serializer (12-15b-1)

    /// Parses standard OGM chapter files (`CHAPTER01=HH:MM:SS.mmm` / `CHAPTER01NAME=Opening`),
    /// tolerating UTF-8 BOM and CRLF line endings.
    public static func parseOGMChapters(
        _ raw: String,
        durationMs: Int? = nil
    ) throws -> [ChapterDraft] {
        let normalized = raw
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let lines = normalized.components(separatedBy: "\n")
        var startsByKey: [String: Int] = [:]
        var namesByKey: [String: String] = [:]
        var orderedKeys: [String] = []
        var seenKeys: Set<String> = []

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, let eq = trimmed.firstIndex(of: "=") else { continue }
            let lhs = trimmed[..<eq].trimmingCharacters(in: .whitespaces).uppercased()
            let rhs = String(trimmed[trimmed.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            guard lhs.hasPrefix("CHAPTER") else { continue }
            let tail = String(lhs.dropFirst("CHAPTER".count))
            if tail.hasSuffix("NAME") {
                let digits = String(tail.dropLast("NAME".count))
                guard !digits.isEmpty, digits.allSatisfy(\.isNumber) else { continue }
                namesByKey[digits] = rhs
                if seenKeys.insert(digits).inserted { orderedKeys.append(digits) }
            } else if !tail.isEmpty, tail.allSatisfy(\.isNumber) {
                guard let ms = parseTimestampMs(rhs) else { continue }
                startsByKey[tail] = ms
                if seenKeys.insert(tail).inserted { orderedKeys.append(tail) }
            }
        }

        let entries: [(startMs: Int, title: String)] = orderedKeys.compactMap { key in
            guard let start = startsByKey[key] else { return nil }
            let title = namesByKey[key] ?? ""
            return (start, title)
        }.sorted { $0.startMs < $1.startMs }

        guard !entries.isEmpty else { throw ChapterImportError.emptyOrUnrecognized }

        let resolvedDuration = durationMs.flatMap { $0 > 0 ? $0 : nil }
        var drafts: [ChapterDraft] = []
        drafts.reserveCapacity(entries.count)
        for (idx, entry) in entries.enumerated() {
            let nextStart: Int
            if idx + 1 < entries.count {
                nextStart = max(entry.startMs, entries[idx + 1].startMs)
            } else {
                nextStart = max(entry.startMs, resolvedDuration ?? entry.startMs)
            }
            let cleanedTitle = stripControlCharacters(entry.title).trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle = cleanedTitle.isEmpty ? "Chapter \(idx + 1)" : cleanedTitle
            drafts.append(
                ChapterDraft(
                    title: displayTitle,
                    startMs: entry.startMs,
                    endMs: nextStart,
                    isConfirmed: !isGenericChapterTitle(displayTitle),
                    sourceNote: "OGM .txt"
                )
            )
        }
        return normalizeChapters(drafts, durationMs: resolvedDuration)
    }

    /// Serializes chapters to standard OGM `.txt` format (`CHAPTER01=HH:MM:SS.mmm` / `CHAPTER01NAME=...`).
    public static func serializeOGMChapters(
        _ chapters: [ChapterDraft],
        durationMs: Int? = nil
    ) -> String {
        let normalized = normalizeChapters(chapters, durationMs: durationMs)
        var lines: [String] = []
        lines.reserveCapacity(normalized.count * 2)
        for (idx, chapter) in normalized.enumerated() {
            let number = String(format: "%02d", idx + 1)
            let timestamp = formatFullTimestampMs(chapter.startMs)
            let safeTitle = stripControlCharacters(chapter.title)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            lines.append("CHAPTER\(number)=\(timestamp)")
            lines.append("CHAPTER\(number)NAME=\(safeTitle)")
        }
        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: - Matroska (.xml) Chapter Parser & Serializer (12-15b-1)

    /// Serializes chapters to valid Matroska XML (`mkvmerge`-compatible `HH:MM:SS.nnnnnnnnn` nanosecond timestamps).
    public static func serializeMatroskaXMLChapters(
        _ chapters: [ChapterDraft],
        durationMs: Int? = nil,
        language: String = "eng"
    ) -> String {
        let normalized = normalizeChapters(chapters, durationMs: durationMs)
        let safeLang = escapeXML(
            stripControlCharacters(language)
                .replacingOccurrences(of: "\n", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty ? "eng" : language.trimmingCharacters(in: .whitespacesAndNewlines)
        )

        var lines: [String] = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<Chapters>",
            "  <EditionEntry>",
        ]
        for chapter in normalized {
            let start = formatNanosecondTimestampMs(chapter.startMs)
            let end = formatNanosecondTimestampMs(max(chapter.startMs, chapter.endMs))
            let title = escapeXML(
                stripControlCharacters(chapter.title)
                    .replacingOccurrences(of: "\n", with: " ")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            )
            lines.append("    <ChapterAtom>")
            lines.append("      <ChapterTimeStart>\(start)</ChapterTimeStart>")
            if chapter.endMs > chapter.startMs {
                lines.append("      <ChapterTimeEnd>\(end)</ChapterTimeEnd>")
            }
            lines.append("      <ChapterDisplay>")
            lines.append("        <ChapterString>\(title)</ChapterString>")
            lines.append("        <ChapterLanguage>\(safeLang)</ChapterLanguage>")
            lines.append("      </ChapterDisplay>")
            lines.append("    </ChapterAtom>")
        }
        lines.append("  </EditionEntry>")
        lines.append("</Chapters>")
        return lines.joined(separator: "\n") + "\n"
    }

    /// Parses a Matroska `.xml` chapters document (`<Chapters><EditionEntry><ChapterAtom>...</ChapterAtom>...`).
    public static func parseMatroskaXMLChapters(
        _ raw: String,
        durationMs: Int? = nil
    ) throws -> [ChapterDraft] {
        let stripped = raw.replacingOccurrences(of: "\u{FEFF}", with: "")
        return try parseMatroskaXMLChapters(Data(stripped.utf8), durationMs: durationMs)
    }

    /// Parses UTF-8 Matroska `.xml` chapter data without resolving external entities.
    public static func parseMatroskaXMLChapters(
        _ data: Data,
        durationMs: Int? = nil
    ) throws -> [ChapterDraft] {
        guard !data.isEmpty else { throw ChapterImportError.emptyOrUnrecognized }
        let delegate = MatroskaChapterXMLDelegate()
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.delegate = delegate
        guard parser.parse() else {
            let reason = parser.parserError?.localizedDescription ?? "Malformed XML."
            throw ChapterImportError.invalidXML(reason)
        }
        guard !delegate.atoms.isEmpty else {
            throw ChapterImportError.emptyOrUnrecognized
        }

        let sortedAtoms = delegate.atoms.sorted { $0.startMs < $1.startMs }
        let resolvedDuration = durationMs.flatMap { $0 > 0 ? $0 : nil }
        var drafts: [ChapterDraft] = []
        drafts.reserveCapacity(sortedAtoms.count)
        for (idx, atom) in sortedAtoms.enumerated() {
            let inferredEnd: Int
            if let explicitEnd = atom.endMs, explicitEnd >= atom.startMs {
                inferredEnd = explicitEnd
            } else if idx + 1 < sortedAtoms.count {
                inferredEnd = max(atom.startMs, sortedAtoms[idx + 1].startMs)
            } else {
                inferredEnd = max(atom.startMs, resolvedDuration ?? atom.startMs)
            }
            let title = stripControlCharacters(atom.title).trimmingCharacters(in: .whitespacesAndNewlines)
            let displayTitle = title.isEmpty ? "Chapter \(idx + 1)" : title
            drafts.append(
                ChapterDraft(
                    title: displayTitle,
                    startMs: atom.startMs,
                    endMs: inferredEnd,
                    isConfirmed: !isGenericChapterTitle(displayTitle),
                    sourceNote: "Matroska .xml"
                )
            )
        }
        return normalizeChapters(drafts, durationMs: resolvedDuration)
    }

    /// Convenience dispatcher that imports either OGM `.txt` or Matroska `.xml` chapter files.
    public static func importChapters(
        from data: Data,
        pathExtension: String,
        durationMs: Int? = nil
    ) throws -> [ChapterDraft] {
        let ext = pathExtension.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased()
        switch ext {
        case "xml":
            return try parseMatroskaXMLChapters(data, durationMs: durationMs)
        case "txt":
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else {
                throw ChapterImportError.emptyOrUnrecognized
            }
            return try parseOGMChapters(text, durationMs: durationMs)
        default:
            throw ChapterImportError.unsupportedFormat(ext)
        }
    }

    /// Formats milliseconds as always-full `HH:MM:SS.mmm` (required by OGM chapter files).
    public static func formatFullTimestampMs(_ ms: Int) -> String {
        let safe = max(0, ms)
        let hours = safe / 3_600_000
        let minutes = (safe % 3_600_000) / 60_000
        let seconds = (safe % 60_000) / 1_000
        let millis = safe % 1_000
        return String(format: "%02ld:%02ld:%02ld.%03ld", hours, minutes, seconds, millis)
    }

    /// Formats milliseconds as Matroska nanosecond timestamp `HH:MM:SS.nnnnnnnnn`.
    public static func formatNanosecondTimestampMs(_ ms: Int) -> String {
        let safe = max(0, ms)
        let hours = safe / 3_600_000
        let minutes = (safe % 3_600_000) / 60_000
        let seconds = (safe % 60_000) / 1_000
        let nanos = (safe % 1_000) * 1_000_000
        return String(format: "%02ld:%02ld:%02ld.%09ld", hours, minutes, seconds, nanos)
    }

    /// Parses Matroska nanosecond (`HH:MM:SS.nnnnnnnnn`) or millisecond timestamps into milliseconds.
    public static func parseNanosecondTimestampMs(_ raw: String) -> Int? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let hours = Int(parts[0]), (0...99).contains(hours),
              let minutes = Int(parts[1]), (0..<60).contains(minutes)
        else { return parseTimestampMs(trimmed) }

        let secParts = parts[2].split(separator: ".", omittingEmptySubsequences: false)
        guard secParts.count <= 2,
              let seconds = Int(secParts[0]), (0..<60).contains(seconds)
        else { return nil }

        let millis: Int
        if secParts.count == 2 {
            let frac = String(secParts[1])
            guard !frac.isEmpty, frac.allSatisfy(\.isNumber) else { return nil }
            let padded9 = (frac + "000000000").prefix(9)
            guard let nanos = Int(padded9) else { return nil }
            millis = (nanos + 500_000) / 1_000_000
        } else {
            millis = 0
        }
        return ((hours * 60 + minutes) * 60 + seconds) * 1_000 + millis
    }

    private static func escapeXML(_ raw: String) -> String {
        var out = ""
        out.reserveCapacity(raw.count + 8)
        for ch in raw {
            switch ch {
            case "&": out.append("&amp;")
            case "<": out.append("&lt;")
            case ">": out.append("&gt;")
            case "\"": out.append("&quot;")
            case "'": out.append("&apos;")
            default: out.append(ch)
            }
        }
        return out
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

private final class MatroskaChapterXMLDelegate: NSObject, XMLParserDelegate {
    struct ParsedAtom {
        var startMs: Int
        var endMs: Int?
        var title: String
    }

    var atoms: [ParsedAtom] = []

    private var insideAtom = false
    private var insideDisplay = false
    private var currentElement = ""
    private var currentBuffer = ""

    private var pendingStartMs: Int?
    private var pendingEndMs: Int?
    private var pendingDisplays: [(title: String, lang: String)] = []
    private var displayTitle = ""
    private var displayLang = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentElement = elementName
        currentBuffer = ""
        if elementName == "ChapterAtom" {
            insideAtom = true
            pendingStartMs = nil
            pendingEndMs = nil
            pendingDisplays = []
        } else if insideAtom && elementName == "ChapterDisplay" {
            insideDisplay = true
            displayTitle = ""
            displayLang = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentBuffer.append(string)
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let value = currentBuffer
        if insideAtom {
            switch elementName {
            case "ChapterTimeStart":
                if pendingStartMs == nil {
                    pendingStartMs = ChapterMetadataEngine.parseNanosecondTimestampMs(value)
                }
            case "ChapterTimeEnd":
                if pendingEndMs == nil {
                    pendingEndMs = ChapterMetadataEngine.parseNanosecondTimestampMs(value)
                }
            case "ChapterString" where insideDisplay:
                displayTitle = value
            case "ChapterLanguage" where insideDisplay, "ChapLanguageIETF" where insideDisplay:
                if displayLang.isEmpty {
                    displayLang = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                }
            case "ChapterDisplay":
                pendingDisplays.append((displayTitle, displayLang))
                insideDisplay = false
            case "ChapterAtom":
                if let start = pendingStartMs {
                    let preferred = pendingDisplays.first(where: { $0.lang == "eng" || $0.lang == "en" })
                        ?? pendingDisplays.first
                    atoms.append(ParsedAtom(startMs: start, endMs: pendingEndMs, title: preferred?.title ?? ""))
                }
                insideAtom = false
            default:
                break
            }
        }
        currentBuffer = ""
        currentElement = ""
    }
}
