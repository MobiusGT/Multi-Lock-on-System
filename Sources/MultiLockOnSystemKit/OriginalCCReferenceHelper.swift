import Foundation

/// S-034 helpers for locating embedded original-language text softsubs (skipping Whisper when JP CC
/// exists), feeding CC cues straight into Stage 2.5, aligning Original/Romaji/AI-EN reference layers
/// onto `SubCompareRow`s, and verifying English + Romanization-only AI polish responses.
public enum OriginalCCReferenceHelper: Sendable {
    /// Normalizes common 2-letter and 3-letter language tags (`ja`/`jp`/`jpn`, `zh`/`chi`/`zho`, `ko`/`kor`)
    /// into canonical ISO-639-2 codes for subtitle stream matching.
    public static func canonicalLanguageCode(_ raw: String?) -> String {
        let lower = (raw ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
        let primary = lower.split(separator: "-").first.map(String.init) ?? lower
        switch primary {
        case "ja", "jp", "jpn", "japanese": return "jpn"
        case "zh", "chi", "zho", "cmn", "yue", "chinese": return "zho"
        case "ko", "kor", "korean": return "kor"
        case "en", "eng", "english": return "eng"
        case "es", "spa", "spanish": return "spa"
        case "fr", "fra", "fre", "french": return "fra"
        case "de", "deu", "ger", "german": return "deu"
        default: return primary.isEmpty ? "und" : primary
        }
    }

    /// Finds the best embedded **text-based** (non-bitmap) subtitle track matching `sourceLanguage`
    /// inside an attached `.mkv`/`.mp4` video, preferring non-forced full CC tracks.
    public static func findBestEmbeddedOriginalSubtitleTrack(
        in probe: ProbedMediaInfo,
        sourceLanguage: String
    ) -> SubtitleTrackInfo? {
        let targetLang = canonicalLanguageCode(sourceLanguage)
        let textTracks = probe.textSubtitleTracks
        guard !textTracks.isEmpty else { return nil }

        let matching = textTracks.filter { track in
            let trackLang = canonicalLanguageCode(track.languageCode)
            if trackLang == targetLang { return true }
            let titleLower = (track.title ?? "").lowercased()
            if targetLang == "jpn" && (titleLower.contains("japanese") || titleLower.contains("jpn") || titleLower.contains("jp cc")) {
                return true
            }
            if targetLang == "zho" && (titleLower.contains("chinese") || titleLower.contains("mandarin")) {
                return true
            }
            if targetLang == "kor" && titleLower.contains("korean") {
                return true
            }
            return false
        }
        guard !matching.isEmpty else { return nil }

        return matching.sorted { lhs, rhs in
            // Prefer non-forced full tracks over forced/signs-only
            if lhs.isForced != rhs.isForced { return !lhs.isForced }
            let lhsTitle = (lhs.title ?? "").lowercased()
            let rhsTitle = (rhs.title ?? "").lowercased()
            let lhsSigns = lhsTitle.contains("sign") || lhsTitle.contains("song")
            let rhsSigns = rhsTitle.contains("sign") || rhsTitle.contains("song")
            if lhsSigns != rhsSigns { return !lhsSigns }
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            return lhs.subtitleIndex < rhs.subtitleIndex
        }.first
    }

    /// Converts parsed original-language CC cues directly into `CachedSTTSegment`s so `Stage25Runner`
    /// can romanize (`cutlet`) and translate (single-shot JP->EN) while completely skipping Whisper.
    public static func cachedSTTSegments(
        from cues: [SubCompareCue],
        language: String
    ) -> [CachedSTTSegment] {
        let canon = canonicalLanguageCode(language)
        return cues
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.startMs < $1.startMs }
            .map { cue in
                CachedSTTSegment(
                    id: cue.id,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    language: canon,
                    text: cue.text.replacingOccurrences(of: "\n", with: " ")
                )
            }
    }

    /// Aligns enriched Original-Language CC / STT segments (`text`, `romanized`, `englishTranslation`)
    /// onto every `SubCompareRow` by temporal overlap (with nearest-window fallback within ±400 ms).
    public static func alignReferenceLayers(
        rows: [SubCompareRow],
        enrichedSegments: [CachedEnrichedSTTSegment],
        toleranceMs: Int = 350
    ) -> [SubCompareRow] {
        guard !rows.isEmpty else { return [] }
        let sorted = enrichedSegments.sorted { $0.startMs < $1.startMs }
        guard !sorted.isEmpty else { return rows }

        var output = rows
        for i in output.indices {
            let rStart = output[i].masterStartMs
            let rEnd = max(rStart + 1, output[i].masterEndMs)

            let overlapping = sorted.filter { seg in
                let overlap = min(rEnd + toleranceMs, seg.endMs) - max(rStart - toleranceMs, seg.startMs)
                return overlap > 0
            }

            let chosen: [CachedEnrichedSTTSegment]
            if !overlapping.isEmpty {
                // Keep segments with strong overlap relative to cue duration, ordered chronologically
                let strong = overlapping.filter { seg in
                    let strictOverlap = min(rEnd, seg.endMs) - max(rStart, seg.startMs)
                    if strictOverlap > 0 { return true }
                    let segMid = (seg.startMs + seg.endMs) / 2
                    let rowMid = (rStart + rEnd) / 2
                    return abs(segMid - rowMid) <= toleranceMs
                }
                chosen = strong.isEmpty ? [overlapping[0]] : strong
            } else {
                chosen = []
            }

            guard !chosen.isEmpty else { continue }
            output[i].originalCC = chosen
                .map(\.text)
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: " ")
            output[i].romaji = chosen
                .map(\.romanized)
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: " ")
            output[i].aiTranslation = chosen
                .map(\.englishTranslation)
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: " ")

            var uniqueSpeakers: [String] = []
            for seg in chosen {
                let sp = (seg.speakerLabel ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !sp.isEmpty && !uniqueSpeakers.contains(sp) {
                    uniqueSpeakers.append(sp)
                }
            }
            let joinedSpeaker = uniqueSpeakers.joined(separator: " / ")
            output[i].speakerLabel = joinedSpeaker
            let notable = chosen.first {
                let src = ($0.reconciliationSource ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return src == "moss" || src == "llm_chosen"
            } ?? chosen.first
            output[i].reconciliationTooltip = AlignedSTTContext.formatReconciliationTooltip(
                speakerLabel: joinedSpeaker,
                reconciliationSource: notable?.reconciliationSource ?? "",
                primaryDialogueText: chosen.compactMap(\.primaryDialogueText).joined(separator: " "),
                mossDialogueText: chosen.compactMap(\.mossDialogueText).joined(separator: " "),
                reconciliationNote: notable?.reconciliationNote ?? ""
            )
        }
        return output
    }

    /// Swift-side mirror of Python's English + Romanization-only validator (checks Hiragana, Katakana,
    /// CJK Ideographs, CJK punctuation/fullwidth forms, and Hangul).
    public static func containsDisallowedNonLatinScript(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x1100...0x11FF).contains(v)
                || (0x3000...0x303F).contains(v)
                || (0x3040...0x309F).contains(v)
                || (0x30A0...0x30FF).contains(v)
                || (0x3130...0x318F).contains(v)
                || (0x31F0...0x31FF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0x4E00...0x9FFF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
                || (0xF900...0xFAFF).contains(v)
                || (0xFF00...0xFF9F).contains(v)
            {
                return true
            }
        }
        return false
    }
}
