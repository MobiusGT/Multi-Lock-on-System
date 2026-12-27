import CryptoKit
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

/// Gives every Stage 1.5 or Stage 2.5 segment to one cue, so a transcript is never copied onto several:
/// - **Segments with a `cueID`:** go to that cue only, also when other cues overlap it (OP lyrics and their translation).
/// - **Segments with a `windowIndex`:** go to a cue of that window.
/// - **All others (full-audio engines, caches from before `20n-QA4`):** go to a cue near them, by the same rules.
///
/// Word timestamps split a segment that spans several cues. Without them the cue with the longest overlap gets all of it.
public enum Stage15SubtitleWindowAligner: Sendable {
    public static func align(
        cues: [WorkerSubtitleCueSpan],
        segments: [CachedSTTSegment],
        padMs: Int = Stage15SubtitleWindowPlanner.defaultPadMs,
        mediaDurationMs: Int? = nil
    ) -> [String: AlignedSTTContext] {
        contexts(bind(segments, to: cues, padMs: padMs, mediaDurationMs: mediaDurationMs).map(CachedEnrichedSTTSegment.init), cues: cues)
    }

    /// The same rules for Stage 2.5. Its segments have no words, so none of them is split here: Stage 2.5 gets them bound already.
    public static func align(
        cues: [WorkerSubtitleCueSpan],
        enriched: [CachedEnrichedSTTSegment],
        padMs: Int = Stage15SubtitleWindowPlanner.defaultPadMs,
        mediaDurationMs: Int? = nil
    ) -> [String: AlignedSTTContext] {
        let plain = enriched.map {
            CachedSTTSegment(id: $0.id, startMs: $0.startMs, endMs: $0.endMs, language: $0.language, text: $0.text,
                             windowIndex: $0.windowIndex, cueID: $0.cueID)
        }
        let bound = zip(enriched, bind(plain, to: cues, padMs: padMs, mediaDurationMs: mediaDurationMs)).map { segment, owner in
            var segment = segment
            segment.cueID = owner.cueID
            return segment
        }
        return contexts(bound, cues: cues)
    }

    /// Returns the segments with the `cueID` of the cue they belong to, in their order. A segment that is near no cue comes
    /// back as it was, and one with word timestamps over several cues comes back as one piece for each of them.
    public static func bind(
        _ segments: [CachedSTTSegment],
        to cues: [WorkerSubtitleCueSpan],
        padMs: Int = Stage15SubtitleWindowPlanner.defaultPadMs,
        mediaDurationMs: Int? = nil
    ) -> [CachedSTTSegment] {
        guard !cues.isEmpty, segments.contains(where: { directCueID($0) == nil }) else { return segments }
        let safePad = max(0, padMs)
        let ordered = cues.filter { $0.cueID != nil && $0.endMs > $0.startMs }.sorted(by: precedes)
        let windows = segments.contains { directCueID($0) == nil && $0.windowIndex != nil }
            ? Dictionary(uniqueKeysWithValues: Stage15SubtitleWindowPlanner.buildWindows(
                from: cues, mediaDurationMs: mediaDurationMs, padMs: padMs
            ).map { ($0.windowIndex, $0) })
            : [:]

        return segments.flatMap { seg -> [CachedSTTSegment] in
            guard directCueID(seg) == nil else { return [seg] }
            // The segments of a window lie inside it. One that does not has the index of other cues, from before they moved.
            let window = seg.windowIndex.flatMap { windows[$0] }.flatMap {
                $0.startMs - safePad <= seg.startMs && seg.endMs <= $0.endMs + safePad ? $0 : nil
            }
            let near = (window?.cueSpans.filter { $0.cueID != nil }.sorted(by: precedes) ?? ordered)
                .filter { distanceMs(start: seg.startMs, end: seg.endMs, cue: $0) <= safePad }
            guard let owner = strongestCue(for: seg, in: near, reachMs: window == nil ? safePad : nil) else { return [seg] }
            if owner.overlapsSeveral, let words = seg.words, !words.isEmpty {
                let pieces = splitSegmentByWords(seg, words: words, cues: near, padMs: safePad)
                if pieces.count > 1 { return pieces }
            }
            var bound = seg
            bound.cueID = owner.cueID
            return [bound]
        }
    }

    private static func directCueID(_ segment: CachedSTTSegment) -> String? {
        guard let id = segment.cueID?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
        return id
    }

    private static func precedes(_ lhs: WorkerSubtitleCueSpan, _ rhs: WorkerSubtitleCueSpan) -> Bool {
        (lhs.startMs, lhs.endMs, lhs.cueID ?? "") < (rhs.startMs, rhs.endMs, rhs.cueID ?? "")
    }

    /// The cue with the longest meaningful overlap, then the one it fills most, then the first. Without an overlap the nearest.
    /// Speech of the whole audio may belong to no cue, so its middle must be within `reachMs` of one.
    private static func strongestCue(
        for seg: CachedSTTSegment, in cues: [WorkerSubtitleCueSpan], reachMs: Int?
    ) -> (cueID: String?, overlapsSeveral: Bool)? {
        let duration = max(1, seg.endMs - seg.startMs), middle = seg.startMs + (seg.endMs - seg.startMs) / 2
        let overlaps = cues.compactMap { cue -> (cue: WorkerSubtitleCueSpan, ms: Int, share: Double)? in
            let ms = max(0, min(cue.endMs, seg.endMs) - max(cue.startMs, seg.startMs)), length = max(1, cue.endMs - cue.startMs)
            let isMeaningful = (ms > 0 && (ms >= 120 || Double(ms) / Double(min(length, duration)) >= 0.35))
                || (middle >= cue.startMs && middle <= cue.endMs)
            return isMeaningful ? (cue, ms, Double(ms) / Double(length)) : nil
        }
        // `max` and `min` keep the first of equals, and the cues are in order.
        if let best = overlaps.max(by: { ($0.ms, $0.share) < ($1.ms, $1.share) }) { return (best.cue.cueID, overlaps.count > 1) }
        let reachable = reachMs.map { reach in cues.filter { distanceMs(start: middle, end: middle, cue: $0) <= reach } } ?? cues
        return reachable.min {
            distanceMs(start: seg.startMs, end: seg.endMs, cue: $0) < distanceMs(start: seg.startMs, end: seg.endMs, cue: $1)
        }.map { ($0.cueID, false) }
    }

    private static func splitSegmentByWords(
        _ seg: CachedSTTSegment,
        words: [STTWordTimestamp],
        cues: [WorkerSubtitleCueSpan],
        padMs: Int
    ) -> [CachedSTTSegment] {
        var wordsByCue: [String: [STTWordTimestamp]] = [:]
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
            guard let cue = best, let cueID = cue.cueID,
                  distanceMs(start: word.startMs, end: word.endMs, cue: cue) <= padMs else { continue }
            wordsByCue[cueID, default: []].append(word)
        }

        let joiner = isSpacelessScript(seg.language, text: seg.text) ? "" : " "
        return cues.compactMap { cue in
            guard let cueID = cue.cueID, let cueWords = wordsByCue[cueID] else { return nil }
            let ordered = cueWords.sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
            return CachedSTTSegment(
                id: pieceID(seg.id, cueID: cueID),
                startMs: ordered.first?.startMs ?? seg.startMs,
                endMs: ordered.last?.endMs ?? seg.endMs,
                language: seg.language,
                text: ordered.map { $0.word.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: joiner),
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
    }

    /// The same piece always gets the same ID, so a paused Stage 2.5 run finds its batches again.
    private static func pieceID(_ id: UUID, cueID: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data("mls-stt-piece:\(id.uuidString):\(cueID)".utf8)))
        return NSUUID(uuidBytes: bytes) as UUID
    }

    private static func isSpacelessScript(_ language: String, text: String) -> Bool {
        let lang = language.lowercased()
        if lang.hasPrefix("ja") || lang == "jpn" || lang.hasPrefix("zh") || lang == "zho" { return true }
        return text.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
    }

    private static func contexts(_ segments: [CachedEnrichedSTTSegment], cues: [WorkerSubtitleCueSpan]) -> [String: AlignedSTTContext] {
        let known = Set(cues.compactMap(\.cueID))
        let grouped = Dictionary(grouping: segments) { $0.cueID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        return grouped.reduce(into: [:]) { result, group in
            guard known.contains(group.key) else { return }
            var seen = Set<UUID>()
            result[group.key] = AlignedSTTContext(
                joining: group.value.filter { seen.insert($0.id).inserted }.sorted { ($0.startMs, $0.endMs) < ($1.startMs, $1.endMs) }
            )
        }
    }

    private static func distanceMs(start: Int, end: Int, cue: WorkerSubtitleCueSpan) -> Int {
        if end < cue.startMs { return cue.startMs - end }
        if start > cue.endMs { return start - cue.endMs }
        return 0
    }
}
