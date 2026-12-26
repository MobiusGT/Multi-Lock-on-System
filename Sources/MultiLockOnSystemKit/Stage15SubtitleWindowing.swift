import Foundation

// MARK: - 20n-QA3 Subtitle-Windowed Stage 1.5 STT Planning & Window-Scoped Attachment

/// One independent subtitle-anchored transcription window strictly capped at `<= 26 s`
/// so every ASR call fits inside a single 30-second encoder frame without cumulative drift.
public struct Stage15SubtitleWindow: Equatable, Codable, Sendable {
    public var windowIndex: Int
    public var startMs: Int
    public var endMs: Int
    public var cueSpans: [WorkerSubtitleCueSpan]

    public var durationMs: Int { max(0, endMs - startMs) }
    public var cueIDs: [String] { cueSpans.compactMap(\.cueID) }

    public init(
        windowIndex: Int,
        startMs: Int,
        endMs: Int,
        cueSpans: [WorkerSubtitleCueSpan]
    ) {
        self.windowIndex = windowIndex
        self.startMs = startMs
        self.endMs = endMs
        self.cueSpans = cueSpans
    }
}

/// Pure deterministic planner that pads subtitle cue spans (`±300 ms`, clamped to media bounds),
/// merges overlapping or closely spaced padded spans (`gap <= 800 ms`), and caps every window
/// strictly at `<= 26,000 ms` so non-dialogue stretches are skipped and ASR never drifts.
public enum Stage15SubtitleWindowPlanner: Sendable {
    public static let defaultPadMs = 300
    public static let defaultMergeGapMs = 800
    public static let maxWindowDurationMs = 26_000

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

        let normalized: [WorkerSubtitleCueSpan] = cues.compactMap { cue in
            var start = max(0, cue.startMs)
            var end = max(start, cue.endMs)
            if let durationCap {
                start = min(start, durationCap)
                end = min(end, durationCap)
            }
            guard end > start else { return nil }
            return WorkerSubtitleCueSpan(cueID: cue.cueID, startMs: start, endMs: end)
        }
        .sorted { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            if lhs.endMs != rhs.endMs { return lhs.endMs < rhs.endMs }
            return (lhs.cueID ?? "") < (rhs.cueID ?? "")
        }

        guard !normalized.isEmpty else { return [] }

        var atoms: [(startMs: Int, endMs: Int, cue: WorkerSubtitleCueSpan)] = []
        atoms.reserveCapacity(normalized.count)
        for cue in normalized {
            let padStart = max(0, cue.startMs - safePad)
            let rawPadEnd = cue.endMs + safePad
            let padEnd = durationCap.map { min($0, rawPadEnd) } ?? rawPadEnd
            guard padEnd > padStart else { continue }
            if padEnd - padStart <= safeMax {
                atoms.append((padStart, padEnd, cue))
            } else {
                var cursor = padStart
                while cursor < padEnd {
                    let pieceEnd = min(padEnd, cursor + safeMax)
                    atoms.append((cursor, pieceEnd, cue))
                    cursor = pieceEnd
                }
            }
        }

        guard !atoms.isEmpty else { return [] }

        var windows: [Stage15SubtitleWindow] = []
        var curStart = atoms[0].startMs
        var curEnd = atoms[0].endMs
        var curCues: [WorkerSubtitleCueSpan] = [atoms[0].cue]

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
            let canMerge = atom.startMs <= curEnd + safeGap && (mergedEnd - curStart) <= safeMax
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
}

/// Attaches windowed Stage 1.5 STT segments against the exact cue subset belonging to each window:
/// - Single-cue windows attach 1:1 directly (zero drift loss inside the safety pad).
/// - Multi-cue windows perform window-scoped tight overlap / order matching with zero cross-window bleed.
/// - Legacy/full-audio segments without `windowIndex` fall back cleanly to `STTTimestampAligner`.
public enum Stage15SubtitleWindowAligner: Sendable {
    public static func align(
        cues: [WorkerSubtitleCueSpan],
        segments: [CachedSTTSegment],
        windows: [Stage15SubtitleWindow]? = nil,
        padMs: Int = Stage15SubtitleWindowPlanner.defaultPadMs,
        mediaDurationMs: Int? = nil
    ) -> [String: AlignedSTTContext] {
        guard !cues.isEmpty, !segments.isEmpty else { return [:] }

        let hasWindowTags = segments.contains { $0.windowIndex != nil }
        if !hasWindowTags && windows == nil {
            let transcript = segments.map {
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
            var result: [String: AlignedSTTContext] = [:]
            for cue in cues {
                guard let id = cue.cueID else { continue }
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
        guard !resolvedWindows.isEmpty else { return [:] }

        var byWindow: [Int: [CachedSTTSegment]] = [:]
        for seg in segments {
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

        var assignedByCueID: [String: [CachedSTTSegment]] = [:]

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

            // Multi-cue window: tight overlap + nearest-in-window order matching (zero cross-window bleed).
            let orderedCues = window.cueSpans.sorted {
                if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                return $0.endMs < $1.endMs
            }

            for seg in windowSegs {
                let segDur = max(1, seg.endMs - seg.startMs)
                let segMid = seg.startMs + (seg.endMs - seg.startMs) / 2
                var overlaps: [(cue: WorkerSubtitleCueSpan, overlapMs: Int, cueDur: Int)] = []
                var totalOverlap = 0

                for cue in orderedCues {
                    let ov = max(0, min(cue.endMs, seg.endMs) - max(cue.startMs, seg.startMs))
                    let cueDur = max(1, cue.endMs - cue.startMs)
                    let meaningful = (ov > 0 && (ov >= 120 || Double(ov) / Double(min(cueDur, segDur)) >= 0.35))
                        || (segMid >= cue.startMs && segMid <= cue.endMs)
                    if meaningful {
                        overlaps.append((cue, ov, cueDur))
                        totalOverlap += ov
                    }
                }

                if overlaps.count > 1, let best = overlaps.max(by: { $0.overlapMs < $1.overlapMs }), best.overlapMs > 0 {
                    let denom = max(1, totalOverlap)
                    if Double(best.overlapMs) / Double(denom) >= 0.75 {
                        overlaps = overlaps.filter { item in
                            item.cue == best.cue
                                || Double(item.overlapMs) / Double(item.cueDur) >= 0.25
                                || Double(item.overlapMs) / Double(segDur) >= 0.25
                        }
                    }
                }

                if !overlaps.isEmpty {
                    for item in overlaps {
                        if let cueID = item.cue.cueID {
                            assignedByCueID[cueID, default: []].append(seg)
                        }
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
        if seg.endMs < cue.startMs { return cue.startMs - seg.endMs }
        if seg.startMs > cue.endMs { return seg.startMs - cue.endMs }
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
