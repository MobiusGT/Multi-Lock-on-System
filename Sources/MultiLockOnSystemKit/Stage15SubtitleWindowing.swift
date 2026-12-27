import Foundation

// MARK: - 20n-QA3 / 20n-QA4 Subtitle-Windowed & Per-Cue Stage 1.5 STT Planning & Attachment

/// One independent subtitle-anchored transcription window strictly capped at `<= 26 s`
/// so every ASR call fits inside a single 30-second encoder frame without cumulative drift.
public struct Stage15SubtitleWindow: Equatable, Codable, Sendable {
    public var windowIndex: Int
    public var startMs: Int
    public var endMs: Int
    public var cueSpans: [WorkerSubtitleCueSpan]
    /// 20n-QA4: Present when this window belongs strictly 1:1 to a single cue (non-timestamped ASR backends).
    public var cueID: String?

    public var durationMs: Int { max(0, endMs - startMs) }
    public var cueIDs: [String] { cueSpans.compactMap(\.cueID) }

    public init(
        windowIndex: Int,
        startMs: Int,
        endMs: Int,
        cueSpans: [WorkerSubtitleCueSpan],
        cueID: String? = nil
    ) {
        self.windowIndex = windowIndex
        self.startMs = startMs
        self.endMs = endMs
        self.cueSpans = cueSpans
        self.cueID = cueID
    }
}

/// Pure deterministic planner for Stage 1.5 subtitle-anchored audio slicing:
/// - **Per-cue mode (`buildPerCueWindows`):** Used by chunk-level / non-word-timestamped ASR backends
///   (such as Qwen3-ASR MLX, Anime Whisper MLX, Haas MLX). Each cue gets its own tightly padded span
///   `[start - 200 ms, end + 200 ms]` clamped to neighbor midpoints so consecutive lines never bleed
///   into each other or merge into a duplicated 26 s text blob. Chunks only when a single cue exceeds 26 s.
/// - **Merged-window mode (`buildWindows`):** Used ONLY by timestamped ASR backends (Whisper, Kotoba,
///   SpeechAnalyzer, etc.), padding `±300 ms`, merging gaps `<= 800 ms` up to `<= 26 s`, while strictly
///   isolating OP/ED music cues (`isMusic == true`) so loud singing never merges with nearby dialogue cues.
public enum Stage15SubtitleWindowPlanner: Sendable {
    public static let defaultPadMs = 300
    public static let perCuePadMs = 200
    public static let defaultMergeGapMs = 800
    public static let maxWindowDurationMs = 26_000

    /// Builds strictly 1:1 per-cue audio spans (`±200 ms`, clamped to neighbor midpoints and media bounds,
    /// chunked only if a single cue exceeds `maxWindowMs`) for chunk-level / non-timestamped ASR backends.
    public static func buildPerCueWindows(
        from cues: [WorkerSubtitleCueSpan],
        mediaDurationMs: Int? = nil,
        padMs: Int = perCuePadMs,
        maxWindowMs: Int = maxWindowDurationMs
    ) -> [Stage15SubtitleWindow] {
        let safePad = max(0, padMs)
        let safeMax = max(1_000, maxWindowMs)
        let durationCap = mediaDurationMs.flatMap { $0 > 0 ? $0 : nil }
        let normalized = normalizeAndSort(cues, durationCap: durationCap)
        guard !normalized.isEmpty else { return [] }

        var windows: [Stage15SubtitleWindow] = []
        windows.reserveCapacity(normalized.count)

        for idx in normalized.indices {
            let cue = normalized[idx]
            var padStart = max(0, cue.startMs - safePad)
            var padEnd = durationCap.map { min($0, cue.endMs + safePad) } ?? (cue.endMs + safePad)

            // Clamp left pad to the midpoint with the previous cue so adjacent lines never bleed.
            if idx > 0 {
                let prevEnd = normalized[idx - 1].endMs
                if prevEnd <= cue.startMs {
                    let mid = prevEnd + (cue.startMs - prevEnd) / 2
                    padStart = max(padStart, mid)
                } else {
                    padStart = max(padStart, cue.startMs)
                }
            }
            // Clamp right pad to the midpoint with the next cue so adjacent lines never bleed.
            if idx + 1 < normalized.count {
                let nextStart = normalized[idx + 1].startMs
                if cue.endMs <= nextStart {
                    let mid = cue.endMs + (nextStart - cue.endMs) / 2
                    padEnd = min(padEnd, mid)
                } else {
                    padEnd = min(padEnd, cue.endMs)
                }
            }

            // Never shrink inside the cue's own span.
            padStart = min(padStart, cue.startMs)
            padEnd = max(padEnd, cue.endMs)
            if let durationCap {
                padStart = min(padStart, durationCap)
                padEnd = min(padEnd, durationCap)
            }
            guard padEnd > padStart else { continue }

            if padEnd - padStart <= safeMax {
                windows.append(
                    Stage15SubtitleWindow(
                        windowIndex: windows.count,
                        startMs: padStart,
                        endMs: padEnd,
                        cueSpans: [cue],
                        cueID: cue.cueID
                    )
                )
            } else {
                var cursor = padStart
                while cursor < padEnd {
                    let pieceEnd = min(padEnd, cursor + safeMax)
                    windows.append(
                        Stage15SubtitleWindow(
                            windowIndex: windows.count,
                            startMs: cursor,
                            endMs: pieceEnd,
                            cueSpans: [cue],
                            cueID: cue.cueID
                        )
                    )
                    cursor = pieceEnd
                }
            }
        }
        return windows
    }

    public static func buildWindows(
        from cues: [WorkerSubtitleCueSpan],
        mediaDurationMs: Int? = nil,
        padMs: Int = defaultPadMs,
        mergeGapMs: Int = defaultMergeGapMs,
        maxWindowMs: Int = maxWindowDurationMs
    ) -> [Stage15SubtitleWindow] {
        let safePad = max(0, padMs)
        let safeGap = max(0, mergeGapMs)
        let safeMax = max(1_000, maxWindowMs)
        let durationCap = mediaDurationMs.flatMap { $0 > 0 ? $0 : nil }

        let normalized = normalizeAndSort(cues, durationCap: durationCap)
        guard !normalized.isEmpty else { return [] }

        var atoms: [(startMs: Int, endMs: Int, cue: WorkerSubtitleCueSpan, isMusic: Bool)] = []
        atoms.reserveCapacity(normalized.count)
        for idx in normalized.indices {
            let cue = normalized[idx]
            let isMusic = cue.isMusic == true
            var padStart = max(0, cue.startMs - safePad)
            let rawPadEnd = cue.endMs + safePad
            var padEnd = durationCap.map { min($0, rawPadEnd) } ?? rawPadEnd

            // Isolate OP/ED singing transitions so music audio never bleeds into adjacent dialogue pads.
            if idx > 0, (normalized[idx - 1].isMusic == true) != isMusic {
                let prevEnd = normalized[idx - 1].endMs
                let bound = prevEnd <= cue.startMs ? prevEnd + (cue.startMs - prevEnd) / 2 : cue.startMs
                padStart = min(cue.startMs, max(padStart, bound))
            }
            if idx + 1 < normalized.count, (normalized[idx + 1].isMusic == true) != isMusic {
                let nextStart = normalized[idx + 1].startMs
                let bound = cue.endMs <= nextStart ? cue.endMs + (nextStart - cue.endMs) / 2 : cue.endMs
                padEnd = max(cue.endMs, min(padEnd, bound))
            }

            guard padEnd > padStart else { continue }
            if padEnd - padStart <= safeMax {
                atoms.append((padStart, padEnd, cue, isMusic))
            } else {
                var cursor = padStart
                while cursor < padEnd {
                    let pieceEnd = min(padEnd, cursor + safeMax)
                    atoms.append((cursor, pieceEnd, cue, isMusic))
                    cursor = pieceEnd
                }
            }
        }

        guard !atoms.isEmpty else { return [] }

        var windows: [Stage15SubtitleWindow] = []
        var curStart = atoms[0].startMs
        var curEnd = atoms[0].endMs
        var curCues: [WorkerSubtitleCueSpan] = [atoms[0].cue]
        var curIsMusic = atoms[0].isMusic

        func appendCue(_ cue: WorkerSubtitleCueSpan) {
            if let id = cue.cueID {
                if !curCues.contains(where: { $0.cueID == id }) {
                    curCues.append(cue)
                }
            } else if !curCues.contains(cue) {
                curCues.append(cue)
            }
        }

        for atom in atoms.dropFirst() {
            let mergedEnd = max(curEnd, atom.endMs)
            // Never merge OP/ED singing cues with nearby dialogue cues.
            let sameDomain = curIsMusic == atom.isMusic
            let canMerge = sameDomain && atom.startMs <= curEnd + safeGap && (mergedEnd - curStart) <= safeMax
            if canMerge {
                curEnd = mergedEnd
                appendCue(atom.cue)
            } else {
                windows.append(
                    Stage15SubtitleWindow(
                        windowIndex: windows.count,
                        startMs: curStart,
                        endMs: curEnd,
                        cueSpans: curCues
                    )
                )
                curStart = atom.startMs
                curEnd = atom.endMs
                curCues = [atom.cue]
                curIsMusic = atom.isMusic
            }
        }

        windows.append(
            Stage15SubtitleWindow(
                windowIndex: windows.count,
                startMs: curStart,
                endMs: curEnd,
                cueSpans: curCues
            )
        )
        return windows
    }

    private static func normalizeAndSort(
        _ cues: [WorkerSubtitleCueSpan],
        durationCap: Int?
    ) -> [WorkerSubtitleCueSpan] {
        cues.compactMap { cue in
            var start = max(0, cue.startMs)
            var end = max(start, cue.endMs)
            if let durationCap {
                start = min(start, durationCap)
                end = min(end, durationCap)
            }
            guard end > start else { return nil }
            return WorkerSubtitleCueSpan(cueID: cue.cueID, startMs: start, endMs: end, isMusic: cue.isMusic)
        }
        .sorted { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            if lhs.endMs != rhs.endMs { return lhs.endMs < rhs.endMs }
            return (lhs.cueID ?? "") < (rhs.cueID ?? "")
        }
    }
}

/// Attaches windowed and per-cue Stage 1.5 STT segments against subtitle cues:
/// - **Per-cue segments (`seg.cueID != nil`):** Strictly 1:1 attachment to that exact `cueID` ONLY,
///   guaranteeing consecutive cues never inherit a merged transcript blob or bleed across neighbors.
/// - **Single-cue windows:** 1:1 direct attach (zero drift loss inside the safety pad).
/// - **Multi-cue windows (timestamped backends):** Splits word-timestamped segments across cues by
///   word overlap, and assigns coarse segments strictly to their single best-overlapping cue (never
///   duplicating an identical multi-cue window string onto every cue inside it).
/// - **Legacy/full-audio segments without `windowIndex` or `cueID`:** Falls back cleanly to `STTTimestampAligner`.
public enum Stage15SubtitleWindowAligner: Sendable {
    public static func align(
        cues: [WorkerSubtitleCueSpan],
        segments: [CachedSTTSegment],
        windows: [Stage15SubtitleWindow]? = nil,
        padMs: Int = Stage15SubtitleWindowPlanner.defaultPadMs,
        mediaDurationMs: Int? = nil
    ) -> [String: AlignedSTTContext] {
        guard !cues.isEmpty, !segments.isEmpty else { return [:] }

        let validCueIDs = Set(cues.compactMap(\.cueID))
        var assignedByCueID: [String: [CachedSTTSegment]] = [:]
        var remainingSegments: [CachedSTTSegment] = []
        remainingSegments.reserveCapacity(segments.count)

        // 1. Strict 1:1 direct attachment for per-cue sliced segments (e.g. Qwen3-ASR MLX).
        for seg in segments {
            if let directCueID = seg.cueID?.trimmingCharacters(in: .whitespacesAndNewlines), !directCueID.isEmpty {
                if validCueIDs.contains(directCueID) {
                    assignedByCueID[directCueID, default: []].append(seg)
                }
            } else {
                remainingSegments.append(seg)
            }
        }

        if !remainingSegments.isEmpty {
            let hasWindowTags = remainingSegments.contains { $0.windowIndex != nil }
            if !hasWindowTags && windows == nil {
                let transcript = remainingSegments.map {
                    CachedEnrichedSTTSegment(
                        id: $0.id,
                        startMs: $0.startMs,
                        endMs: $0.endMs,
                        language: $0.language,
                        text: $0.text,
                        romanized: $0.romanized ?? "",
                        speakerLabel: $0.speakerLabel,
                        primaryDialogueText: $0.primaryDialogueText,
                        mossDialogueText: $0.mossDialogueText,
                        reconciliationSource: $0.reconciliationSource,
                        reconciliationNote: $0.reconciliationNote
                    )
                }
                var result = buildContexts(from: assignedByCueID)
                for cue in cues {
                    guard let id = cue.cueID, result[id] == nil else { continue }
                    let match = STTTimestampAligner.align(
                        cueStartMs: cue.startMs,
                        cueEndMs: cue.endMs,
                        segments: transcript,
                        toleranceMs: 0
                    )
                    if !match.original.isEmpty || !match.romanized.isEmpty {
                        result[id] = match
                    }
                }
                return result
            }

            let resolvedWindows = windows ?? Stage15SubtitleWindowPlanner.buildWindows(
                from: cues,
                mediaDurationMs: mediaDurationMs,
                padMs: padMs
            )

            if !resolvedWindows.isEmpty {
                var byWindow: [Int: [CachedSTTSegment]] = [:]
                for seg in remainingSegments {
                    if let idx = seg.windowIndex {
                        byWindow[idx, default: []].append(seg)
                    } else {
                        let segMid = seg.startMs + (seg.endMs - seg.startMs) / 2
                        if let owner = resolvedWindows.min(by: { lhs, rhs in
                            let lo = max(0, min(lhs.endMs, seg.endMs) - max(lhs.startMs, seg.startMs))
                            let ro = max(0, min(rhs.endMs, seg.endMs) - max(rhs.startMs, seg.startMs))
                            if lo != ro { return lo > ro }
                            let ld = abs(segMid - (lhs.startMs + lhs.endMs) / 2)
                            let rd = abs(segMid - (rhs.startMs + rhs.endMs) / 2)
                            return ld < rd
                        }) {
                            let overlap = max(0, min(owner.endMs, seg.endMs) - max(owner.startMs, seg.startMs))
                            if overlap > 0 || (segMid >= owner.startMs && segMid <= owner.endMs) {
                                byWindow[owner.windowIndex, default: []].append(seg)
                            }
                        }
                    }
                }

                for window in resolvedWindows {
                    let windowSegs = (byWindow[window.windowIndex] ?? []).sorted {
                        if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                        return $0.endMs < $1.endMs
                    }
                    guard !windowSegs.isEmpty, !window.cueSpans.isEmpty else { continue }

                    // 1:1 direct attach for single-cue windows.
                    if window.cueSpans.count == 1 {
                        if let cueID = window.cueSpans[0].cueID {
                            assignedByCueID[cueID, default: []].append(contentsOf: windowSegs)
                        }
                        continue
                    }

                    // Multi-cue window: assign each segment without ever duplicating a multi-cue blob onto every cue.
                    let orderedCues = window.cueSpans.sorted {
                        if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                        return $0.endMs < $1.endMs
                    }

                    for seg in windowSegs {
                        let segDur = max(1, seg.endMs - seg.startMs)
                        let segMid = seg.startMs + (seg.endMs - seg.startMs) / 2
                        var overlaps: [(cue: WorkerSubtitleCueSpan, overlapMs: Int, cueDur: Int)] = []

                        for cue in orderedCues {
                            let ov = max(0, min(cue.endMs, seg.endMs) - max(cue.startMs, seg.startMs))
                            let cueDur = max(1, cue.endMs - cue.startMs)
                            let meaningful = (ov > 0 && (ov >= 120 || Double(ov) / Double(min(cueDur, segDur)) >= 0.35))
                                || (segMid >= cue.startMs && segMid <= cue.endMs)
                            if meaningful {
                                overlaps.append((cue, ov, cueDur))
                            }
                        }

                        if overlaps.count == 1, let cueID = overlaps[0].cue.cueID {
                            assignedByCueID[cueID, default: []].append(seg)
                            continue
                        }

                        if overlaps.count > 1 {
                            // If word timestamps exist, slice words cleanly per cue instead of duplicating the whole segment.
                            if let words = seg.words, !words.isEmpty {
                                let byCue = splitSegmentByWords(seg, words: words, cues: orderedCues, padMs: padMs)
                                if !byCue.isEmpty {
                                    for (cueID, piece) in byCue {
                                        assignedByCueID[cueID, default: []].append(piece)
                                    }
                                    continue
                                }
                            }
                            // No word timestamps: NEVER duplicate a coarse multi-cue segment onto every overlapping cue.
                            // Assign it solely to its single strongest-matching cue.
                            if let best = overlaps.max(by: { lhs, rhs in
                                if lhs.overlapMs != rhs.overlapMs { return lhs.overlapMs < rhs.overlapMs }
                                let lr = Double(lhs.overlapMs) / Double(lhs.cueDur)
                                let rr = Double(rhs.overlapMs) / Double(rhs.cueDur)
                                if lr != rr { return lr < rr }
                                return lhs.cue.startMs > rhs.cue.startMs
                            }), let cueID = best.cue.cueID {
                                assignedByCueID[cueID, default: []].append(seg)
                            }
                            continue
                        }

                        // Fallback within the same window when ASR shifted slightly into the safety pad.
                        let safePad = max(0, padMs)
                        if let nearest = orderedCues.min(by: { lhs, rhs in
                            let ld = distanceMs(seg: seg, cue: lhs)
                            let rd = distanceMs(seg: seg, cue: rhs)
                            if ld != rd { return ld < rd }
                            return lhs.startMs < rhs.startMs
                        }), distanceMs(seg: seg, cue: nearest) <= safePad, let cueID = nearest.cueID {
                            assignedByCueID[cueID, default: []].append(seg)
                        }
                    }
                }
            }
        }

        return buildContexts(from: assignedByCueID)
    }

    private static func splitSegmentByWords(
        _ seg: CachedSTTSegment,
        words: [STTWordTimestamp],
        cues: [WorkerSubtitleCueSpan],
        padMs: Int
    ) -> [String: CachedSTTSegment] {
        var wordsByCue: [String: [STTWordTimestamp]] = [:]
        let safePad = max(0, padMs)
        for word in words {
            let trimmed = word.word.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let wMid = word.startMs + (word.endMs - word.startMs) / 2
            let best = cues.max { lhs, rhs in
                let lo = max(0, min(lhs.endMs, word.endMs) - max(lhs.startMs, word.startMs))
                let ro = max(0, min(rhs.endMs, word.endMs) - max(rhs.startMs, word.startMs))
                if lo != ro { return lo < ro }
                let lContains = (wMid >= lhs.startMs && wMid <= lhs.endMs) ? 1 : 0
                let rContains = (wMid >= rhs.startMs && wMid <= rhs.endMs) ? 1 : 0
                if lContains != rContains { return lContains < rContains }
                let ld = distanceMs(start: word.startMs, end: word.endMs, cue: lhs)
                let rd = distanceMs(start: word.startMs, end: word.endMs, cue: rhs)
                return ld > rd
            }
            guard let cue = best, let cueID = cue.cueID else { continue }
            let ov = max(0, min(cue.endMs, word.endMs) - max(cue.startMs, word.startMs))
            let dist = distanceMs(start: word.startMs, end: word.endMs, cue: cue)
            guard ov > 0 || dist <= safePad else { continue }
            wordsByCue[cueID, default: []].append(word)
        }

        var result: [String: CachedSTTSegment] = [:]
        let joiner = isSpacelessScript(seg.language, text: seg.text) ? "" : " "
        for (cueID, cueWords) in wordsByCue {
            let ordered = cueWords.sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
            let text = ordered.map { $0.word.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: joiner)
            guard !text.isEmpty else { continue }
            result[cueID] = CachedSTTSegment(
                id: UUID(),
                startMs: ordered.first?.startMs ?? seg.startMs,
                endMs: ordered.last?.endMs ?? seg.endMs,
                language: seg.language,
                text: text,
                romanized: nil,
                words: ordered,
                speakerLabel: seg.speakerLabel,
                primaryDialogueText: nil,
                mossDialogueText: nil,
                reconciliationSource: seg.reconciliationSource,
                reconciliationNote: seg.reconciliationNote,
                windowIndex: seg.windowIndex,
                cueID: cueID
            )
        }
        return result
    }

    private static func isSpacelessScript(_ language: String, text: String) -> Bool {
        let lang = language.lowercased()
        if lang.hasPrefix("ja") || lang == "jpn" || lang.hasPrefix("zh") || lang == "zho" { return true }
        return text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func buildContexts(from assignedByCueID: [String: [CachedSTTSegment]]) -> [String: AlignedSTTContext] {
        var contexts: [String: AlignedSTTContext] = [:]
        for (cueID, rawSegments) in assignedByCueID {
            var seen = Set<UUID>()
            let ordered = rawSegments
                .filter { seen.insert($0.id).inserted }
                .sorted {
                    if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                    return $0.endMs < $1.endMs
                }
            contexts[cueID] = buildContext(from: ordered)
        }
        return contexts
    }

    private static func distanceMs(seg: CachedSTTSegment, cue: WorkerSubtitleCueSpan) -> Int {
        distanceMs(start: seg.startMs, end: seg.endMs, cue: cue)
    }

    private static func distanceMs(start: Int, end: Int, cue: WorkerSubtitleCueSpan) -> Int {
        if end < cue.startMs { return cue.startMs - end }
        if start > cue.endMs { return start - cue.endMs }
        return 0
    }

    private static func buildContext(from matched: [CachedSTTSegment]) -> AlignedSTTContext {
        guard !matched.isEmpty else { return AlignedSTTContext() }
        let originals = matched.map(\.text).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let romanized = matched.compactMap(\.romanized).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        var uniqueSpeakers: [String] = []
        for seg in matched {
            let label = (seg.speakerLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !label.isEmpty && !uniqueSpeakers.contains(label) {
                uniqueSpeakers.append(label)
            }
        }
        let primaries = matched.compactMap(\.primaryDialogueText)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let mosses = matched.compactMap(\.mossDialogueText)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let notableReconciled = matched.first {
            let src = ($0.reconciliationSource ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return src == "moss" || src == "llm_chosen"
        } ?? matched.first { !($0.reconciliationSource ?? "").isEmpty }

        return AlignedSTTContext(
            original: originals.joined(separator: " "),
            romanized: romanized.joined(separator: " "),
            english: "",
            matchedSegmentIDs: matched.map(\.id),
            speakerLabel: uniqueSpeakers.joined(separator: " / "),
            primaryDialogueText: primaries.joined(separator: " "),
            mossDialogueText: mosses.joined(separator: " "),
            reconciliationSource: notableReconciled?.reconciliationSource ?? "",
            reconciliationNote: notableReconciled?.reconciliationNote ?? ""
        )
    }
}
