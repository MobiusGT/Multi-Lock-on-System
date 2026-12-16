import Foundation

// MARK: - 12-6b Super Detailed Japanese / Romaji Marked-Interval Lane (zero AI)

/// Where an interval's bounds came from.
public enum WaveformIntervalProvenance: String, Codable, Sendable {
    /// Exact Stage 1.5 `STTSegment.words` bounds.
    case wordTimed
    /// Segment or cue bounds split proportionally by character length.
    case estimated
    /// Both kinds are visible.
    case mixed
    /// Nothing to draw in the current window.
    case unavailable

    public var title: String {
        switch self {
        case .wordTimed: "Word-timed"
        case .estimated: "Estimated"
        case .mixed: "Word-timed + Estimated"
        case .unavailable: "No JP / Romaji reference"
        }
    }
}

public struct WaveformTranscriptInterval: Identifiable, Equatable, Sendable {
    public var id: Int
    public var startMs: Int
    public var endMs: Int
    public var label: String
    public var provenance: WaveformIntervalProvenance

    public init(id: Int, startMs: Int, endMs: Int, label: String, provenance: WaveformIntervalProvenance) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.label = label
        self.provenance = provenance
    }
}

public struct WaveformTranscriptLane: Equatable, Sendable {
    public var intervals: [WaveformTranscriptInterval]
    public var provenance: WaveformIntervalProvenance
    /// False when neither Stage 1.5 nor a JP CC / Romaji reference is loaded at all.
    public var hasReference: Bool

    public init(intervals: [WaveformTranscriptInterval], provenance: WaveformIntervalProvenance, hasReference: Bool) {
        self.intervals = intervals
        self.provenance = provenance
        self.hasReference = hasReference
    }

    public static let empty = WaveformTranscriptLane(intervals: [], provenance: .unavailable, hasReference: false)

    /// The interval under `ms`, for click-to-audition.
    public func interval(at ms: Int) -> WaveformTranscriptInterval? {
        intervals.first { ms >= $0.startMs && ms < $0.endMs }
    }
}

/// A segment-level Japanese reference (JP CC retimed onto the video, or a transcript line) with
/// its optional Stage 2.5 Romaji.
public struct WaveformTranscriptReference: Equatable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var japanese: String
    public var romaji: String

    public init(startMs: Int, endMs: Int, japanese: String, romaji: String) {
        self.startMs = startMs
        self.endMs = endMs
        self.japanese = japanese
        self.romaji = romaji
    }
}

public enum WaveformTranscriptIntervalBuilder {
    /// Word-timed priority, then proportional estimates, then a clean empty lane.
    public static func build(
        wordSegments: [CachedSTTSegment],
        references: [WaveformTranscriptReference],
        windowStartMs: Int,
        windowEndMs: Int,
        script: WaveformIntervalScript
    ) -> WaveformTranscriptLane {
        let hasReference = !wordSegments.isEmpty || !references.isEmpty
        guard windowEndMs > windowStartMs else {
            return WaveformTranscriptLane(intervals: [], provenance: .unavailable, hasReference: hasReference)
        }
        func visible(_ start: Int, _ end: Int) -> Bool { end > windowStartMs && start < windowEndMs }

        var raw: [(start: Int, end: Int, label: String, provenance: WaveformIntervalProvenance)] = []
        var wordCovered: [(Int, Int)] = []

        for segment in wordSegments where visible(segment.startMs, segment.endMs) {
            let words = (segment.words ?? [])
                .filter { $0.endMs > $0.startMs && !cleanLabel($0.word).isEmpty }
                .sorted { $0.startMs < $1.startMs }
            let reference = bestReference(for: segment.startMs, segment.endMs, in: references)
            if !words.isEmpty, let labels = wordLabels(words, script: script, reference: reference) {
                for (word, label) in zip(words, labels) {
                    raw.append((word.startMs, word.endMs, label, .wordTimed))
                }
                wordCovered.append((segment.startMs, segment.endMs))
                continue
            }
            // Segment without usable word timings: estimate across its own bounds.
            let japanese = segment.text.isEmpty ? (reference?.japanese ?? "") : segment.text
            let fallback = WaveformTranscriptReference(
                startMs: segment.startMs, endMs: segment.endMs, japanese: japanese, romaji: reference?.romaji ?? ""
            )
            let estimated = estimatedIntervals(for: fallback, script: script)
            if !estimated.isEmpty { wordCovered.append((segment.startMs, segment.endMs)) }
            raw += estimated
        }

        for reference in references where visible(reference.startMs, reference.endMs) {
            let duration = max(1, reference.endMs - reference.startMs)
            let covered = wordCovered.reduce(0) { total, span in
                total + max(0, min(span.1, reference.endMs) - max(span.0, reference.startMs))
            }
            if Double(covered) / Double(duration) > 0.5 { continue }
            raw += estimatedIntervals(for: reference, script: script)
        }

        // Clip to the window's neighbourhood, order, and remove overlaps so labels never collide.
        let ordered = raw
            .filter { visible($0.start, $0.end) }
            .sorted { $0.start == $1.start ? $0.end < $1.end : $0.start < $1.start }
        var intervals: [WaveformTranscriptInterval] = []
        var lastEnd = Int.min
        for item in ordered {
            let start = max(item.start, lastEnd)
            guard item.end > start else { continue }
            intervals.append(WaveformTranscriptInterval(
                id: intervals.count, startMs: start, endMs: item.end, label: item.label, provenance: item.provenance
            ))
            lastEnd = item.end
        }

        let kinds = Set(intervals.map(\.provenance))
        let provenance: WaveformIntervalProvenance
        if kinds.isEmpty {
            provenance = .unavailable
        } else if kinds == [.wordTimed] {
            provenance = .wordTimed
        } else if kinds.contains(.wordTimed) {
            provenance = .mixed
        } else {
            provenance = .estimated
        }
        return WaveformTranscriptLane(intervals: intervals, provenance: provenance, hasReference: hasReference)
    }

    // MARK: Word-timed labels

    /// Japanese uses each word as-is. Romaji maps kana words deterministically, or pairs Stage 2.5
    /// Romaji tokens 1:1 when the counts match. `nil` means the segment falls back to estimates.
    static func wordLabels(
        _ words: [STTWordTimestamp],
        script: WaveformIntervalScript,
        reference: WaveformTranscriptReference?
    ) -> [String]? {
        let japanese = words.map { cleanLabel($0.word) }
        guard script == .romaji else { return japanese }
        let converted = japanese.map { KanaHepburn.romanize(word: $0) }
        if converted.allSatisfy({ $0 != nil }) { return converted.compactMap { $0 } }
        if let romaji = reference?.romaji {
            let tokens = romajiTokens(romaji)
            if tokens.count == words.count { return tokens }
        }
        return nil
    }

    static func bestReference(for start: Int, _ end: Int, in references: [WaveformTranscriptReference]) -> WaveformTranscriptReference? {
        var best: WaveformTranscriptReference?
        var bestOverlap = 0
        for reference in references {
            let overlap = min(end, reference.endMs) - max(start, reference.startMs)
            if overlap > bestOverlap {
                bestOverlap = overlap
                best = reference
            }
        }
        return best
    }

    // MARK: Estimated fallback

    static func estimatedIntervals(
        for reference: WaveformTranscriptReference,
        script: WaveformIntervalScript
    ) -> [(start: Int, end: Int, label: String, provenance: WaveformIntervalProvenance)] {
        let tokens: [String]
        switch script {
        case .japanese:
            tokens = japaneseChunks(reference.japanese)
        case .romaji:
            let romaji = romajiTokens(reference.romaji)
            if !romaji.isEmpty {
                tokens = romaji
            } else {
                // Kana-only lines still get deterministic Romaji without Stage 2.5.
                let chunks = japaneseChunks(reference.japanese)
                tokens = chunks.compactMap { KanaHepburn.romanize(word: $0) }
                if tokens.count != chunks.count { return [] }
            }
        }
        return proportionalIntervals(tokens, startMs: reference.startMs, endMs: reference.endMs)
            .map { ($0.startMs, $0.endMs, $0.label, .estimated) }
    }

    /// Splits `[startMs, endMs]` across tokens weighted by character length.
    public static func proportionalIntervals(
        _ tokens: [String],
        startMs: Int,
        endMs: Int
    ) -> [(startMs: Int, endMs: Int, label: String)] {
        let cleaned = tokens.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !cleaned.isEmpty, endMs > startMs else { return [] }
        let weights = cleaned.map { max(1, $0.filter { !$0.isPunctuation }.count) }
        let total = Double(weights.reduce(0, +))
        let span = Double(endMs - startMs)
        var out: [(startMs: Int, endMs: Int, label: String)] = []
        var cumulative = 0
        var previous = startMs
        for (index, token) in cleaned.enumerated() {
            cumulative += weights[index]
            let boundary = index == cleaned.count - 1
                ? endMs
                : startMs + Int((span * Double(cumulative) / total).rounded())
            if boundary > previous { out.append((previous, boundary, token)) }
            previous = max(previous, boundary)
        }
        return out
    }

    /// Bunsetsu-friendly chunks: a content run (kanji, katakana or Latin) plus the hiragana that
    /// follows it (okurigana and particles). Long runs split into ≤ 4-character pieces that never
    /// start with a small kana, `っ`, `ん` or `ー`.
    public static func japaneseChunks(_ text: String) -> [String] {
        var chunks: [String] = []
        var current = ""
        var previous: ScriptClass?
        func flush() {
            let piece = current.trimmingCharacters(in: .whitespaces)
            if !piece.isEmpty { chunks += splitLong(piece) }
            current = ""
            previous = nil
        }
        for character in text {
            let kind = ScriptClass(character)
            if kind == .separator {
                flush()
                continue
            }
            // A content run (kanji, katakana or Latin) starts a new chunk after hiragana or another script.
            if let previous, kind != .hiragana, kind != .dependent, previous != kind {
                flush()
            }
            current.append(character)
            if kind != .dependent { previous = kind }
        }
        flush()
        return chunks
    }

    static func splitLong(_ chunk: String, limit: Int = 4) -> [String] {
        let characters = Array(chunk)
        guard characters.count > limit + 2 else { return [chunk] }
        var pieces: [String] = []
        var current = ""
        for character in characters {
            if current.count >= limit, ScriptClass(character) != .dependent {
                pieces.append(current)
                current = ""
            }
            current.append(character)
        }
        if !current.isEmpty {
            if current.count == 1, let last = pieces.popLast() { pieces.append(last + current) } else { pieces.append(current) }
        }
        return pieces
    }

    /// Whitespace-separated Romaji words without surrounding punctuation.
    public static func romajiTokens(_ text: String) -> [String] {
        text.split(whereSeparator: { $0.isWhitespace })
            .map { $0.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols)) }
            .filter { !$0.isEmpty }
    }

    static func cleanLabel(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .trimmingCharacters(in: CharacterSet(charactersIn: "「」『』（）【】〈〉《》…・～〜♪"))
    }

    enum ScriptClass: Equatable {
        case kanji, hiragana, katakana, latin, dependent, separator

        init(_ character: Character) {
            guard let scalar = character.unicodeScalars.first else {
                self = .separator
                return
            }
            if character.isWhitespace || character.isPunctuation || "「」『』（）【】〈〉《》…・～〜♪!?！？、。".contains(character) {
                self = .separator
                return
            }
            switch scalar.value {
            case 0x3041...0x3096 where KanaHepburn.isDependent(scalar), 0x30A1...0x30FA where KanaHepburn.isDependent(scalar), 0x30FC:
                self = .dependent
            case 0x3041...0x309F: self = .hiragana
            case 0x30A0...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: self = .katakana
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x3005, 0x3006: self = .kanji
            default: self = .latin
            }
        }
    }
}

// MARK: - Deterministic Kana → ASCII Modified Hepburn

/// Kana-only words → ASCII Modified Hepburn without macrons (shi, chi, tsu, fu, j, particles
/// wa/e/o, long vowels ou/uu/ei, `n'` before vowels or y, `tch`). Kanji returns `nil`.
public enum KanaHepburn {
    private static let base: [Character: String] = [
        "あ": "a", "い": "i", "う": "u", "え": "e", "お": "o",
        "か": "ka", "き": "ki", "く": "ku", "け": "ke", "こ": "ko",
        "が": "ga", "ぎ": "gi", "ぐ": "gu", "げ": "ge", "ご": "go",
        "さ": "sa", "し": "shi", "す": "su", "せ": "se", "そ": "so",
        "ざ": "za", "じ": "ji", "ず": "zu", "ぜ": "ze", "ぞ": "zo",
        "た": "ta", "ち": "chi", "つ": "tsu", "て": "te", "と": "to",
        "だ": "da", "ぢ": "ji", "づ": "zu", "で": "de", "ど": "do",
        "な": "na", "に": "ni", "ぬ": "nu", "ね": "ne", "の": "no",
        "は": "ha", "ひ": "hi", "ふ": "fu", "へ": "he", "ほ": "ho",
        "ば": "ba", "び": "bi", "ぶ": "bu", "べ": "be", "ぼ": "bo",
        "ぱ": "pa", "ぴ": "pi", "ぷ": "pu", "ぺ": "pe", "ぽ": "po",
        "ま": "ma", "み": "mi", "む": "mu", "め": "me", "も": "mo",
        "や": "ya", "ゆ": "yu", "よ": "yo",
        "ら": "ra", "り": "ri", "る": "ru", "れ": "re", "ろ": "ro",
        "わ": "wa", "ゐ": "i", "ゑ": "e", "を": "o", "ん": "n", "ゔ": "vu",
        "ゕ": "ka", "ゖ": "ke",
        "ぁ": "a", "ぃ": "i", "ぅ": "u", "ぇ": "e", "ぉ": "o", "ゎ": "wa",
    ]
    private static let smallY: [Character: String] = ["ゃ": "a", "ゅ": "u", "ょ": "o"]
    private static let smallVowel: [Character: String] = ["ぁ": "a", "ぃ": "i", "ぅ": "u", "ぇ": "e", "ぉ": "o"]
    private static let particles: [String: String] = ["は": "wa", "へ": "e", "を": "o"]

    static func isDependent(_ scalar: Unicode.Scalar) -> Bool {
        let hira = toHiragana(Character(scalar))
        return smallY[hira] != nil || smallVowel[hira] != nil || hira == "っ" || hira == "ん" || hira == "ゎ"
    }

    static func toHiragana(_ character: Character) -> Character {
        guard let scalar = character.unicodeScalars.first, character.unicodeScalars.count == 1,
              (0x30A1...0x30F6).contains(scalar.value),
              let mapped = Unicode.Scalar(scalar.value - 0x60) else { return character }
        return Character(mapped)
    }

    /// Romanizes one kana word. Returns `nil` when it contains kanji or other non-kana letters.
    public static func romanize(word: String) -> String? {
        let cleaned = WaveformTranscriptIntervalBuilder.cleanLabel(word)
        guard !cleaned.isEmpty else { return nil }
        let kana = String(cleaned.map(toHiragana))
        if let particle = particles[kana] { return particle }

        var syllables: [String] = []
        var geminate = false
        for character in kana {
            if character == "っ" {
                geminate = true
                continue
            }
            if character == "ー" || character == "〜" {
                if let vowel = syllables.last?.last(where: { "aeiou".contains($0) }) { syllables.append(String(vowel)) }
                continue
            }
            if let vowel = smallY[character], let previous = syllables.last, previous.hasSuffix("i"), previous.count > 1 {
                var stem = String(previous.dropLast())
                if !(stem.hasSuffix("sh") || stem.hasSuffix("ch") || stem.hasSuffix("j")) { stem += "y" }
                syllables[syllables.count - 1] = stem + vowel
                continue
            }
            if let vowel = smallVowel[character], let previous = syllables.last, !previous.isEmpty {
                // Foreign-sound digraphs: ファ fa, ティ ti, トゥ tu, ウィ wi, ヴァ va, シェ she, チェ che, ジェ je.
                let stem = previous == "u" ? "w" : String(previous.dropLast())
                syllables[syllables.count - 1] = (stem.isEmpty ? previous : stem) + vowel
                continue
            }
            if let romaji = base[character] {
                var syllable = romaji
                if geminate, let first = syllable.first, !"aeiouny".contains(first) {
                    syllable = (syllable.hasPrefix("ch") ? "t" : String(first)) + syllable
                }
                geminate = false
                syllables.append(syllable)
                continue
            }
            if character.isASCII, character.isLetter || character.isNumber {
                geminate = false
                syllables.append(String(character).lowercased())
                continue
            }
            return nil
        }
        // n' before a vowel or y.
        var output = ""
        for (index, syllable) in syllables.enumerated() {
            output += syllable
            if syllable == "n", index + 1 < syllables.count, let next = syllables[index + 1].first, "aeiouy".contains(next) {
                output += "'"
            }
        }
        return output.isEmpty ? nil : output
    }
}
