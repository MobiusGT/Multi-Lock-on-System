import CryptoKit
import Foundation

/// A continuous spoken audio window from Stage 1.5 STT with no overlapping dialogue cue.
public struct MissingLineGap: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var midpointMs: Int
    public var durationMs: Int
    public var sttText: String
    public var segmentIDs: [UUID]
    /// Number of distinct overlapping sign cues, nil for gaps saved before the split.
    public var maskedBySignCount: Int?

    public init(
        id: UUID = UUID(),
        startMs: Int,
        endMs: Int,
        sttText: String,
        segmentIDs: [UUID] = [],
        maskedBySignCount: Int? = nil
    ) {
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart, endMs)
        self.id = id
        self.startMs = safeStart
        self.endMs = safeEnd
        self.midpointMs = safeStart + ((safeEnd - safeStart) / 2)
        self.durationMs = safeEnd - safeStart
        self.sttText = sttText
        self.segmentIDs = segmentIDs
        self.maskedBySignCount = maskedBySignCount
    }
}

/// Cross-checks Stage 1.5 spoken STT segments against Stage 1 (+ Typeset Sweep) OCR cue timelines
/// to catch silently missed subtitle lines (`>= thresholdMs`, default `1000 ms`) while ignoring
/// non-speech / music / Whisper silence hallucinations.
public enum MissingLineDetector: Sendable {
    private static let nonSpeechMarkers: Set<String> = [
        "music", "bgm", "sfx", "silence", "applause", "laughter", "cheering", "sigh",
        "groan", "gasp", "cough", "blank_audio", "inaudible", "unintelligible",
        "音楽", "拍手", "笑い", "無音", "効果音", "歌",
    ]

    private static let whisperHallucinationSubstrings: [String] = [
        "thank you for watching",
        "thanks for watching",
        "please subscribe",
        "ご視聴ありがとうございました",
        "チャンネル登録",
        "字幕制作",
        "お疲れ様でした",
    ]

    /// Returns `true` for silence, punctuation-only tokens, music markers (`♪`, `[music]`, `(音楽)`),
    /// and known Whisper silence-hallucination phrases so gap probes are never wasted on non-speech.
    public static func isNonSpeechOrHallucination(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        // Strip musical symbols and surrounding brackets/parentheses.
        let lower = trimmed.lowercased()
        for phrase in whisperHallucinationSubstrings {
            if lower.contains(phrase) {
                return true
            }
        }

        // Pure music note lines (e.g., "♪", "♪ ♪", "♫...")
        let withoutMusicAndPunct = trimmed.unicodeScalars.filter { scalar in
            if scalar == "♪" || scalar == "♫" || scalar == "♬" || scalar == "♩" {
                return false
            }
            if CharacterSet.punctuationCharacters.contains(scalar)
                || CharacterSet.symbols.contains(scalar)
                || CharacterSet.whitespacesAndNewlines.contains(scalar)
            {
                return false
            }
            return true
        }
        if withoutMusicAndPunct.isEmpty {
            return true
        }

        // Bracketed non-speech cue like "[music]", "(BGM)", "（音楽）", "[BLANK_AUDIO]"
        let isBracketed = (trimmed.hasPrefix("[") && trimmed.hasSuffix("]"))
            || (trimmed.hasPrefix("(") && trimmed.hasSuffix(")"))
            || (trimmed.hasPrefix("（") && trimmed.hasSuffix("）"))
            || (trimmed.hasPrefix("【") && trimmed.hasSuffix("】"))
        if isBracketed {
            let inner = String(trimmed.dropFirst().dropLast())
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            if nonSpeechMarkers.contains(inner) || inner.isEmpty {
                return true
            }
        }

        if nonSpeechMarkers.contains(lower) {
            return true
        }

        // Single-character long repetition hallucination (e.g. "あああああああ")
        let chars = Array(String(String.UnicodeScalarView(withoutMusicAndPunct)))
        if chars.count >= 6 && Set(chars).count == 1 {
            return true
        }

        return false
    }

    /// Finds every continuous spoken window `>= thresholdMs` with no overlapping dialogue cue.
    /// Adjacent uncovered spoken fragments separated by `<= mergeToleranceMs` are merged cleanly.
    public static func detectGaps(
        sttSegments: [CachedSTTSegment],
        ocrCues: [CachedStage1Cue],
        thresholdMs: Int = 1000,
        mergeToleranceMs: Int = 350,
        overlapToleranceMs: Int = 150
    ) -> [MissingLineGap] {
        let minDuration = max(250, thresholdMs)
        let mergeTol = max(0, mergeToleranceMs)
        let overlapTol = max(0, overlapToleranceMs)

        // Filter to genuine spoken segments sorted chronologically.
        let spoken = sttSegments
            .filter { $0.endMs > $0.startMs && !isNonSpeechOrHallucination($0.text) }
            .sorted { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return lhs.endMs < rhs.endMs
            }
        guard !spoken.isEmpty else { return [] }

        // Sweep probes can precede the final typeset classification. Only pad dialogue,
        // since the diagnostic describes a sign actually visible during the gap.
        let valid = ocrCues.filter { !$0.isNoise && $0.endMs > $0.startMs }
        let signs = valid.filter { $0.isTypeset || $0.isTypesetSweepProbe }
        let coveredIntervals = mergeCoveredIntervals(
            valid.filter { !$0.isTypeset && !$0.isTypesetSweepProbe }
                .map { (max(0, $0.startMs - overlapTol), $0.endMs + overlapTol) }
        )

        // Subtract covered OCR intervals from each spoken STT segment to find uncovered fragments.
        struct UncoveredFragment {
            var startMs: Int
            var endMs: Int
            var text: String
            var segmentID: UUID
        }

        var fragments: [UncoveredFragment] = []
        for seg in spoken {
            let uncoveredRanges = subtractIntervals(
                from: (seg.startMs, seg.endMs),
                subtracting: coveredIntervals
            )
            for range in uncoveredRanges where range.1 > range.0 {
                fragments.append(
                    UncoveredFragment(
                        startMs: range.0,
                        endMs: range.1,
                        text: seg.text.trimmingCharacters(in: .whitespacesAndNewlines),
                        segmentID: seg.id
                    )
                )
            }
        }
        guard !fragments.isEmpty else { return [] }

        // Merge adjacent uncovered spoken fragments separated by <= mergeToleranceMs.
        var merged: [(startMs: Int, endMs: Int, texts: [String], ids: [UUID])] = []
        for frag in fragments {
            if var last = merged.last, (frag.startMs - last.endMs) <= mergeTol {
                last.endMs = max(last.endMs, frag.endMs)
                if last.texts.last != frag.text {
                    last.texts.append(frag.text)
                }
                if !last.ids.contains(frag.segmentID) {
                    last.ids.append(frag.segmentID)
                }
                merged[merged.count - 1] = last
            } else {
                merged.append((frag.startMs, frag.endMs, [frag.text], [frag.segmentID]))
            }
        }

        return merged.compactMap { group -> MissingLineGap? in
            let duration = group.endMs - group.startMs
            guard duration >= minDuration else { return nil }
            // The same speech gap must match its saved OCR row on resume.
            // A spoken segment may contain several distinct uncovered ranges.
            let key = group.ids.map(\.uuidString).joined(separator: "/") + "/\(group.startMs)/\(group.endMs)"
            let id = SHA256.hash(data: Data(key.utf8)).withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
            return MissingLineGap(
                id: id,
                startMs: group.startMs,
                endMs: group.endMs,
                sttText: group.texts.joined(separator: " "),
                segmentIDs: group.ids,
                maskedBySignCount: signs.count { $0.startMs < group.endMs && $0.endMs > group.startMs }
            )
        }
    }

    /// Filters Stage 2 OCR outputs for Missing-Line Probes:
    /// - Confirmed probes (non-empty text and not source hardsub/noise) are retained and marked as probes.
    /// - Empty or noise probes (normal untranslated spoken audio with no subtitle on screen) are discarded cleanly.
    public static func filterProbeStage2Results(
        stage1Cues: [CachedStage1Cue],
        stage2Outputs: [CachedStage2Cue]
    ) -> (confirmedStage1: [CachedStage1Cue], confirmedStage2: [CachedStage2Cue], confirmedProbeCount: Int, discardedProbeCount: Int) {
        let stage2ByID = Dictionary(stage2Outputs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var keptStage1: [CachedStage1Cue] = []
        var keptStage2: [CachedStage2Cue] = []
        var confirmedProbes = 0
        var discardedProbes = 0

        for cue in stage1Cues {
            let idKey = cue.id.uuidString
            let s2 = stage2ByID[idKey]
            if cue.isMissingLineProbe {
                let text = s2?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let isEmptyOrNoise = SubtitleNoiseFilter.isNoise(text) || (s2?.isSourceHardsubOrNoise == true)
                if isEmptyOrNoise {
                    discardedProbes += 1
                    continue
                }
                confirmedProbes += 1
                keptStage1.append(cue)
                if let s2 {
                    keptStage2.append(s2)
                }
            } else {
                keptStage1.append(cue)
                if let s2 {
                    keptStage2.append(s2)
                }
            }
        }

        // Re-index chronologically after inserting confirmed probes and discarding empty ones.
        keptStage1.sort { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            return lhs.index < rhs.index
        }
        for idx in keptStage1.indices {
            keptStage1[idx].index = idx + 1
        }

        return (keptStage1, keptStage2, confirmedProbes, discardedProbes)
    }

    // MARK: - Interval Helpers

    private static func mergeCoveredIntervals(_ raw: [(Int, Int)]) -> [(Int, Int)] {
        let valid = raw.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
        var result: [(Int, Int)] = []
        for interval in valid {
            if var last = result.last, interval.0 <= last.1 {
                last.1 = max(last.1, interval.1)
                result[result.count - 1] = last
            } else {
                result.append(interval)
            }
        }
        return result
    }

    private static func subtractIntervals(from target: (Int, Int), subtracting covered: [(Int, Int)]) -> [(Int, Int)] {
        var remaining = [target]
        for cov in covered {
            var next: [(Int, Int)] = []
            for seg in remaining {
                if cov.1 <= seg.0 || cov.0 >= seg.1 {
                    next.append(seg)
                } else {
                    if cov.0 > seg.0 {
                        next.append((seg.0, cov.0))
                    }
                    if cov.1 < seg.1 {
                        next.append((cov.1, seg.1))
                    }
                }
            }
            remaining = next
            if remaining.isEmpty { break }
        }
        return remaining
    }
}
