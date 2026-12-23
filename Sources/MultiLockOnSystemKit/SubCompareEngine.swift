import Foundation

// MARK: - Sub Compare Data Models

/// A single parsed subtitle cue belonging to one track inside `Sub Compare`.
public struct SubCompareCue: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var index: Int
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var rawText: String
    public var isItalic: Bool
    public var isTopZone: Bool
    public var styleName: String?
    public var layer: Int?
    public var isASSFormat: Bool
    public var actorName: String?
    public var effectField: String?
    public var inlineEffectTags: [String]
    public var confidence: Double?
    public var reference: CachedEnrichedSTTSegment?

    static let drawingSummary = "[Vector Drawing]"

    static func drawingTag(in text: String) -> Substring? {
        guard text.contains("\\") else { return nil }
        return text.firstMatch(of: /\{[^{}]*(\\[pP]\s*[1-9])[^{}]*\}/)?.1
    }

    var isVectorDrawing: Bool {
        inlineEffectTags.contains { $0.contains(/\\[pP]\s*[1-9]/) }
            || Self.drawingTag(in: rawText) != nil || (text != rawText && Self.drawingTag(in: text) != nil)
    }

    public init(
        id: UUID = UUID(),
        index: Int,
        startMs: Int,
        endMs: Int,
        text: String,
        rawText: String? = nil,
        isItalic: Bool = false,
        isTopZone: Bool = false,
        styleName: String? = nil,
        layer: Int? = nil,
        isASSFormat: Bool = false,
        actorName: String? = nil,
        effectField: String? = nil,
        inlineEffectTags: [String] = []
    ) {
        self.id = id
        self.index = index
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.rawText = rawText ?? text
        self.isItalic = isItalic
        self.isTopZone = isTopZone
        self.styleName = Self.trimmedField(styleName)
        self.layer = layer
        self.isASSFormat = isASSFormat
        self.actorName = Self.trimmedField(actorName)
        self.effectField = Self.trimmedField(effectField)
        self.inlineEffectTags = inlineEffectTags
        if isVectorDrawing { self.text = Self.drawingSummary }
    }

    private static func trimmedField(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(UUID.self, forKey: .id),
            index: try c.decode(Int.self, forKey: .index),
            startMs: try c.decode(Int.self, forKey: .startMs),
            endMs: try c.decode(Int.self, forKey: .endMs),
            text: try c.decode(String.self, forKey: .text),
            rawText: try c.decode(String.self, forKey: .rawText),
            isItalic: try c.decode(Bool.self, forKey: .isItalic),
            isTopZone: try c.decode(Bool.self, forKey: .isTopZone),
            styleName: try c.decodeIfPresent(String.self, forKey: .styleName),
            layer: try c.decodeIfPresent(Int.self, forKey: .layer),
            isASSFormat: try c.decodeIfPresent(Bool.self, forKey: .isASSFormat) ?? false,
            actorName: try c.decodeIfPresent(String.self, forKey: .actorName),
            effectField: try c.decodeIfPresent(String.self, forKey: .effectField),
            inlineEffectTags: try c.decodeIfPresent([String].self, forKey: .inlineEffectTags) ?? []
        )
        confidence = try c.decodeIfPresent(Double.self, forKey: .confidence)
        reference = try c.decodeIfPresent(CachedEnrichedSTTSegment.self, forKey: .reference)
    }
}

/// One loaded comparison track (Slots 0..3 -> Track 1..4) in `Sub Compare`.
public struct SubCompareTrack: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var slotIndex: Int
    public var label: String
    public var sourcePath: String?
    public var sourceJobUID: UUID?
    public var cues: [SubCompareCue]
    public var estimatedOffsetMs: Int
    public var manualOffsetMs: Int
    public var fpsScaleFactor: Double
    /// Preserved `[V4+ Styles]` and non-dialogue `Dialogue:` events when loaded from an `.ass` / `.ssa` track (S-039).
    public var nonDialogueASS: ASSNonDialoguePackage?

    public var effectiveOffsetMs: Int {
        SubtitleTime.clamp(SubtitleTime.clamp(estimatedOffsetMs) + SubtitleTime.clamp(manualOffsetMs))
    }

    public init(
        id: UUID = UUID(),
        slotIndex: Int,
        label: String,
        sourcePath: String? = nil,
        sourceJobUID: UUID? = nil,
        cues: [SubCompareCue],
        estimatedOffsetMs: Int = 0,
        manualOffsetMs: Int = 0,
        fpsScaleFactor: Double = 1.0,
        nonDialogueASS: ASSNonDialoguePackage? = nil
    ) {
        self.id = id
        self.slotIndex = min(max(0, slotIndex), 3)
        self.label = label
        self.sourcePath = sourcePath
        self.sourceJobUID = sourceJobUID
        self.cues = Self.bounded(cues)
        self.estimatedOffsetMs = SubtitleTime.clamp(estimatedOffsetMs)
        self.manualOffsetMs = SubtitleTime.clamp(manualOffsetMs)
        self.fpsScaleFactor = SubtitleTime.scale(fpsScaleFactor)
        self.nonDialogueASS = nonDialogueASS
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        slotIndex = min(max(0, try c.decode(Int.self, forKey: .slotIndex)), 3)
        label = try c.decode(String.self, forKey: .label)
        sourcePath = try c.decodeIfPresent(String.self, forKey: .sourcePath)
        sourceJobUID = try c.decodeIfPresent(UUID.self, forKey: .sourceJobUID)
        cues = Self.bounded(try c.decodeIfPresent([SubCompareCue].self, forKey: .cues) ?? [])
        estimatedOffsetMs = SubtitleTime.clamp(try c.decodeIfPresent(Int.self, forKey: .estimatedOffsetMs) ?? 0)
        manualOffsetMs = SubtitleTime.clamp(try c.decodeIfPresent(Int.self, forKey: .manualOffsetMs) ?? 0)
        let decodedScale = try c.decodeIfPresent(Double.self, forKey: .fpsScaleFactor) ?? 1.0
        fpsScaleFactor = SubtitleTime.scale(decodedScale)
        nonDialogueASS = try c.decodeIfPresent(ASSNonDialoguePackage.self, forKey: .nonDialogueASS)
    }

    static func bounded(_ cues: [SubCompareCue]) -> [SubCompareCue] {
        cues.prefix(20_000).map { value in
            var cue = value
            cue.startMs = max(0, SubtitleTime.clamp(value.startMs))
            cue.endMs = max(cue.startMs, SubtitleTime.clamp(value.endMs))
            cue.text = value.isVectorDrawing ? SubCompareCue.drawingSummary : String(value.text.prefix(2000))
            cue.rawText = String(value.rawText.prefix(2000))
            return cue
        }
    }

    public func adjustedTimestamp(_ ms: Int) -> Int {
        let scaled = Int((Double(SubtitleTime.clamp(ms)) * SubtitleTime.scale(fpsScaleFactor)).rounded()) + effectiveOffsetMs
        return max(0, SubtitleTime.clamp(scaled))
    }

    public func adjustedRange(for cue: SubCompareCue) -> (startMs: Int, endMs: Int) {
        let s = adjustedTimestamp(cue.startMs)
        let e = max(s + 10, adjustedTimestamp(cue.endMs))
        return (s, e)
    }
}

/// Instant alignment strategy for multi-track comparison.
public enum SubCompareAlignmentMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case autoHybrid = "auto_hybrid"
    case strictTime = "strict_time"
    case dialogueOnly = "dialogue_only"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .autoHybrid: "Auto (Time + Dialogue)"
        case .strictTime: "Strict Time"
        case .dialogueOnly: "Dialogue Only"
        }
    }
}

/// Row-level discrepancy classification across loaded tracks.
public enum SubCompareRowStatus: String, CaseIterable, Identifiable, Codable, Sendable {
    case identical = "identical"
    case minorDiff = "minor_diff"
    case majorDiff = "major_diff"
    case missingInTrack = "missing_in_track"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .identical: "Identical"
        case .minorDiff: "Minor Diff"
        case .majorDiff: "Major Diff"
        case .missingInTrack: "Missing in Track"
        }
    }
}

/// Explicit provenance for a row's Master Track start/end timing.
public enum SubCompareRowTimingSource: Equatable, Hashable, Codable, Sendable {
    case track(Int)
    case autoTimed
    case manual

    public var shortLabel: String {
        switch self {
        case .track(let slot): "T\(slot + 1)"
        case .autoTimed: "Auto"
        case .manual: "Custom"
        }
    }
}

public struct SubCompareDiffSegment: Equatable, Codable, Sendable {
    public enum Kind: String, Codable, Sendable { case unchanged, added, removed, changed }
    public let kind: Kind
    public let text: String
    /// In a changed word, true for the characters that differ and false for the ones both lines share.
    /// Nil on unchanged text, and on changed words saved before the diff looked at single characters.
    public var isExact: Bool?
}

/// Each card renders only its own words. Mark the union of omissions on the anchor,
/// even when different tracks omit different words. Never splice deleted text into a pick.
public enum SubCompareWordDiff {
    static func normalized(_ text: String) -> String {
        text.replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\u{200B}", with: "")
            .precomposedStringWithCanonicalMapping
    }

    /// One line as words, single punctuation marks and runs of spaces, with a mark on every character.
    private struct Line {
        let characters: [Character]
        /// A number per character. Comparing these is much faster than comparing characters.
        let codes: [UInt64]
        let tokens: [Range<Int>]
        var kinds: [SubCompareDiffSegment.Kind]
        var isExact: [Bool]

        init(_ text: String) {
            let characters = Array(text)
            var tokens: [Range<Int>] = []
            var start = 0
            while start < characters.count {
                let first = characters[start]
                var end = start + 1
                if first.isLetter || first.isNumber {
                    while end < characters.count, characters[end].isLetter || characters[end].isNumber { end += 1 }
                } else if first.isWhitespace {
                    while end < characters.count, characters[end].isWhitespace { end += 1 }
                }
                tokens.append(start..<end)
                start = end
            }
            self.characters = characters
            self.tokens = tokens
            codes = characters.map { $0.unicodeScalars.reduce(0) { $0 &* 0x11_0000 &+ UInt64($1.value) } }
            kinds = Array(repeating: .unchanged, count: characters.count)
            isExact = Array(repeating: false, count: characters.count)
        }

        func isSpace(_ token: Range<Int>) -> Bool { characters[token.lowerBound].isWhitespace }

        mutating func mark(_ tokens: ArraySlice<Range<Int>>, _ kind: SubCompareDiffSegment.Kind) {
            for i in tokens.joined() { kinds[i] = kind }
        }

        mutating func markExact(_ places: some Sequence<Int>, _ kind: SubCompareDiffSegment.Kind) {
            for i in places {
                isExact[i] = true
                // Both lines can have a space here while only this one splits a word with it.
                if kinds[i] == .unchanged { kinds[i] = kind }
            }
        }

        var segments: [SubCompareDiffSegment] {
            var result: [SubCompareDiffSegment] = []
            var start = 0
            while start < characters.count {
                var end = start + 1
                while end < characters.count, kinds[end] == kinds[start], isExact[end] == isExact[start] { end += 1 }
                result.append(.init(kind: kinds[start], text: String(characters[start..<end]),
                                    isExact: kinds[start] == .unchanged ? nil : isExact[start]))
                start = end
            }
            return result
        }
    }

    static func noiseKey(_ text: String) -> String {
        text.lowercased().filter { !$0.isPunctuation }
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Compare normalized words but retain the exact source spelling, punctuation and spacing.
    private static func ignoringNoise(_ texts: [Int: String], anchor: Int) -> [Int: Line] {
        let normalized = compared(texts.mapValues(noiseKey), anchorSlot: anchor)
        var result: [Int: Line] = [:]
        for (slot, text) in texts {
            var line = Line(text)
            let marks = normalized[slot] ?? Line("")
            var position = 0
            var pendingSpace: Range<Int>?
            for token in line.tokens {
                if line.isSpace(token) {
                    pendingSpace = position > 0 ? token : nil
                } else if !line.characters[token.lowerBound].isPunctuation {
                    if let space = pendingSpace {
                        if position < marks.isExact.count, marks.isExact[position] {
                            line.markExact(space, marks.kinds[position])
                        }
                        position += 1
                        pendingSpace = nil
                    }
                    for i in token {
                        if position < marks.kinds.count {
                            line.kinds[i] = marks.kinds[position]
                            line.isExact[i] = marks.isExact[position]
                        }
                        position += line.characters[i].lowercased().count
                    }
                }
            }
            result[slot] = line
        }
        return result
    }

    public static func compare(
        _ texts: [Int: String], anchorSlot: Int, ignorePunctuationAndCasingNoise: Bool = false
    ) -> [Int: [SubCompareDiffSegment]] {
        let texts = texts.mapValues { SubCompareCue.drawingTag(in: $0) != nil ? SubCompareCue.drawingSummary : normalized($0) }
        let lines = ignorePunctuationAndCasingNoise
            ? ignoringNoise(texts, anchor: anchorSlot) : compared(texts, anchorSlot: anchorSlot)
        return lines.mapValues(\.segments)
    }

    /// Align whole words first, then compare the characters inside each changed passage.
    private static func compared(_ texts: [Int: String], anchorSlot: Int) -> [Int: Line] {
        guard let first = texts.keys.min() else { return [:] }
        let anchor = texts[anchorSlot] == nil ? first : anchorSlot
        guard let text = texts[anchor] else { return [:] }
        var base = Line(text)
        let words = base.tokens.map { base.codes[$0] }
        var result: [Int: Line] = [:]
        for (slot, candidate) in texts where slot != anchor {
            var next = Line(candidate)
            if candidate == text || candidate.split(whereSeparator: \.isWhitespace) == text.split(whereSeparator: \.isWhitespace) {
                result[slot] = next
                continue
            }
            let nextWords = next.tokens.map { next.codes[$0] }
            func markCharacters(_ a: Range<Int>, _ b: Range<Int>) {
                let differing = differences(Passage(base, a), Passage(next, b))
                base.markExact(differing.a, .removed)
                next.markExact(differing.b, .changed)
            }
            var i = 0, j = 0
            // Where the current changed passage starts in both lines.
            var start = (base: 0, next: 0)
            // Bounded resynchronization. Search at most 12 tokens ahead on each
            // side, preferring the closest common word. No line-sized edit matrix.
            while i < words.count || j < nextWords.count {
                if i < words.count, j < nextWords.count, words[i] == nextWords[j] {
                    if !base.isSpace(base.tokens[i]) {
                        markCharacters(start.base..<i, start.next..<j)
                        start = (i + 1, j + 1)
                    }
                    i += 1
                    j += 1
                    continue
                }
                var a = min(i + 1, words.count), b = min(j + 1, nextWords.count)
                var best = Int.max
                for x in i..<min(i + 13, words.count) where !base.isSpace(base.tokens[x]) {
                    for y in j..<min(j + 13, nextWords.count) {
                        let distance = x - i + y - j
                        if distance >= best { break }
                        if words[x] == nextWords[y] {
                            a = x
                            b = y
                            best = distance
                            break
                        }
                    }
                }
                base.mark(base.tokens[i..<a], .removed)
                next.mark(next.tokens[j..<b], a == i ? .added : .changed)
                i = a
                j = b
            }
            markCharacters(start.base..<words.count, start.next..<nextWords.count)
            result[slot] = next
        }
        result[anchor] = base
        return result
    }

    /// The words and punctuation marks between two unchanged words.
    private struct Passage {
        let line: Line
        let words: [Range<Int>]
        /// Which characters each word has, one bit each. Some characters share a bit.
        let letters: [UInt64]

        init(_ line: Line, _ tokens: Range<Int>) {
            self.line = line
            words = line.tokens[tokens].filter { !line.isSpace($0) }
            letters = words.map { line.codes[$0].reduce(0) { $0 | Self.bit($1) } }
        }

        static func bit(_ code: UInt64) -> UInt64 { 1 << (code & 63) }

        /// How many characters of these words also occur in the other words, in any order.
        func overlap(_ range: Range<Int>, _ other: Passage, _ otherRange: Range<Int>) -> Int {
            let letters = other.letters[otherRange].reduce(0, |)
            return words[range].reduce(0) { $0 + line.codes[$1].count { letters & Self.bit($0) != 0 } }
        }

        func size(_ range: Range<Int>) -> Int { words[range].reduce(0) { $0 + $1.count } }
    }

    /// The places that differ between two changed passages. A word is compared with the one it became, or with
    /// the two or three it was split into. Added, removed and unrelated words differ as a whole.
    private static func differences(_ a: Passage, _ b: Passage) -> (a: Set<Int>, b: Set<Int>) {
        var inA = Set(a.words.joined()), inB = Set(b.words.joined())
        // Only passages with hundreds of characters go over this. They keep whole-word marks.
        guard !inA.isEmpty, !inB.isEmpty, inA.count * inB.count <= 250_000 else { return (inA, inB) }

        // Choose the pairs that share the most characters, starting from the end of both passages.
        struct Step { var shared = 0, a = 0, b = 0 }
        var steps = Array(repeating: Array(repeating: Step(), count: b.words.count + 1), count: a.words.count + 1)
        for i in a.words.indices.reversed() {
            for j in b.words.indices.reversed() {
                let skipA = steps[i + 1][j].shared, skipB = steps[i][j + 1].shared
                var step = skipA >= skipB ? Step(shared: skipA, a: 1) : Step(shared: skipB, b: 1)
                for (m, n) in [(1, 1), (2, 1), (3, 1), (1, 2), (1, 3)] where i + m <= a.words.count && j + n <= b.words.count {
                    let found = shared(a, i..<i + m, b, j..<j + n).count
                    let total = found + steps[i + m][j + n].shared
                    // On a tie, comparing two words beats skipping one, and skipping one beats a split word.
                    if found > 0, total > step.shared || (total == step.shared && m == 1 && n == 1) {
                        step = Step(shared: total, a: m, b: n)
                    }
                }
                steps[i][j] = step
            }
        }

        var i = 0, j = 0
        while i < a.words.count, j < b.words.count {
            let step = steps[i][j]
            if step.a > 0, step.b > 0 {
                for pair in shared(a, i..<i + step.a, b, j..<j + step.b) {
                    inA.remove(pair.a)
                    inB.remove(pair.b)
                }
                // The spaces that split a word differ too.
                for k in i + 1..<i + step.a { inA.formUnion(a.words[k - 1].upperBound..<a.words[k].lowerBound) }
                for k in j + 1..<j + step.b { inB.formUnion(b.words[k - 1].upperBound..<b.words[k].lowerBound) }
            }
            i += step.a
            j += step.b
        }
        return (inA, inB)
    }

    /// The characters that two words have in common, in order, or none when the words are too different to compare.
    /// They must share more than half of their characters or differ in only one, like "It" and "lt".
    private static func shared(
        _ a: Passage, _ aWords: Range<Int>, _ b: Passage, _ bWords: Range<Int>
    ) -> [(a: Int, b: Int)] {
        let aSize = a.size(aWords), bSize = b.size(bWords)
        func isClose(_ count: Int) -> Bool {
            count > 0 && (4 * count > aSize + bSize || max(aSize, bSize) - count == 1)
        }
        guard isClose(min(aSize, bSize)),
              isClose(min(a.overlap(aWords, b, bWords), b.overlap(bWords, a, aWords))) else { return [] }

        let aPlaces = Array(a.words[aWords].joined()), bPlaces = Array(b.words[bWords].joined())
        let x = aPlaces.map { a.line.codes[$0] }, y = bPlaces.map { b.line.codes[$0] }
        let width = bSize + 1
        var lengths = Array(repeating: 0, count: (aSize + 1) * width)
        for i in x.indices.reversed() {
            for j in y.indices.reversed() {
                lengths[i * width + j] = x[i] == y[j]
                    ? lengths[(i + 1) * width + j + 1] + 1
                    : max(lengths[(i + 1) * width + j], lengths[i * width + j + 1])
            }
        }
        guard isClose(lengths[0]) else { return [] }

        var pairs: [(a: Int, b: Int)] = []
        var i = 0, j = 0
        while i < aSize, j < bSize {
            if x[i] == y[j] {
                pairs.append((aPlaces[i], bPlaces[j]))
                i += 1
                j += 1
            } else if lengths[(i + 1) * width + j] >= lengths[i * width + j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        // Every part of a split word must belong to it.
        func belongs(_ word: Range<Int>, in line: Line, _ found: [Int]) -> Bool {
            let first = line.characters[word.lowerBound]
            return !(first.isLetter || first.isNumber) || 2 * found.count(where: word.contains) > word.count
        }
        guard aWords.count == 1 || a.words[aWords].allSatisfy({ belongs($0, in: a.line, pairs.map(\.a)) }),
              bWords.count == 1 || b.words[bWords].allSatisfy({ belongs($0, in: b.line, pairs.map(\.b)) }) else { return [] }
        return pairs
    }

    /// Marks the digits of a time that differ from the other times, place by place.
    public static func compareTime(_ time: String, to others: [String]) -> [SubCompareDiffSegment] {
        var line = Line(time)
        let others = others.filter { $0 != time }.map { Array($0) }
        guard !others.isEmpty else { return line.segments }
        for i in line.characters.indices {
            // Count from the end, so that a longer hour field still lines up.
            let place = line.characters.count - i
            line.kinds[i] = .changed
            line.isExact[i] = others.contains { $0.count < place || $0[$0.count - place] != line.characters[i] }
        }
        return line.segments
    }
}

/// One track's contribution on a single aligned comparison row (may represent 1 or 2 merged split cues).
public struct SubCompareTrackCell: Equatable, Codable, Sendable {
    public var trackID: UUID
    public var slotIndex: Int
    public var cueIndices: [Int]
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var isItalic: Bool
    public var isTopZone: Bool
    public var confidence: Double?
    public var wordDiff: [SubCompareDiffSegment]?

    /// `wordDiff` with every changed word in one piece, for `diffSpans`, which has no single characters.
    var wholeWordDiff: [SubCompareDiffSegment] {
        (wordDiff ?? []).reduce(into: []) { words, segment in
            if let last = words.last, last.kind == segment.kind {
                words[words.count - 1] = .init(kind: last.kind, text: last.text + segment.text)
            } else {
                words.append(.init(kind: segment.kind, text: segment.text))
            }
        }
    }

    /// Compatibility projection for callers of the earlier OCR-style diff API.
    public var diffSpans: [OCRDiffSpan] {
        get {
            wholeWordDiff.enumerated().map { index, segment in
                let kind: OCRDiffSpan.Kind = switch segment.kind {
                case .unchanged: .equal
                case .removed: .removed
                case .changed, .added: .added
                }
                return OCRDiffSpan(id: index, kind: kind, text: segment.text)
            }
        }
        set {
            wordDiff = newValue.map { span in
                .init(kind: span.kind == .equal ? .unchanged : (span.kind == .added ? .added : .removed), text: span.text)
            }
        }
    }

    public init(
        trackID: UUID,
        slotIndex: Int,
        cueIndices: [Int],
        startMs: Int,
        endMs: Int,
        text: String,
        isItalic: Bool = false,
        isTopZone: Bool = false,
        diffSpans: [OCRDiffSpan] = []
    ) {
        self.trackID = trackID
        self.slotIndex = slotIndex
        self.cueIndices = cueIndices
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.isItalic = isItalic
        self.isTopZone = isTopZone
        if !diffSpans.isEmpty { self.diffSpans = diffSpans }
    }
}

/// Compare raw cues or aligned cells (after track offsets and scaling) against a chosen peer.
public struct SubCompareTimestampMatch: Equatable, Sendable {
    public static let defaultTimestampMatchToleranceMs: Int = 50
    public let startMatches: Bool
    public let endMatches: Bool
    /// The peer's own times, to show which digits differ.
    public let baselineStartMs: Int
    public let baselineEndMs: Int

    public init(
        cue: SubCompareCue, baseline: SubCompareCue,
        toleranceMs: Int = SubCompareTimestampMatch.defaultTimestampMatchToleranceMs
    ) {
        startMatches = Self.matches(cue.startMs, baseline.startMs, toleranceMs)
        endMatches = Self.matches(cue.endMs, baseline.endMs, toleranceMs)
        baselineStartMs = baseline.startMs
        baselineEndMs = baseline.endMs
    }

    public init(
        cell: SubCompareTrackCell, baseline: SubCompareTrackCell,
        toleranceMs: Int = SubCompareTimestampMatch.defaultTimestampMatchToleranceMs
    ) {
        startMatches = Self.matches(cell.startMs, baseline.startMs, toleranceMs)
        endMatches = Self.matches(cell.endMs, baseline.endMs, toleranceMs)
        baselineStartMs = baseline.startMs
        baselineEndMs = baseline.endMs
    }

    private static func matches(_ a: Int, _ b: Int, _ toleranceMs: Int) -> Bool {
        let (difference, overflow) = a.subtractingReportingOverflow(b)
        return !overflow && difference.magnitude <= UInt(max(0, toleranceMs))
    }
}

/// One aligned row across up to 4 subtitle tracks, carrying Master Track edits, timing override,
/// and aligned Original-Language reference layers.
/// Both IDs are persisted at import. Neither depends on alignment, timing or display order.
public struct SubCompareSourceCueIdentity: Hashable, Codable, Sendable {
    public let trackID: UUID
    public let cueID: UUID

    public init(trackID: UUID, cueID: UUID) {
        self.trackID = trackID
        self.cueID = cueID
    }
}

public struct SubCompareRealignmentSummary: Equatable, Sendable {
    public let preservedEditCount: Int
    public let unmatchedRetainedCount: Int
    public let totalRowCount: Int
}

public struct SubCompareRow: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var rowIndex: Int
    public var cells: [Int: SubCompareTrackCell]
    public internal(set) var sourceCueIdentities: [SubCompareSourceCueIdentity] = []
    public internal(set) var needsRealignmentReview = false
    public var status: SubCompareRowStatus
    /// nil identifies sessions saved before the noise option existed.
    public internal(set) var ignorePunctuationAndCasingNoise: Bool?
    /// True for a row saved before the diff looked at single characters.
    public var needsCharacterDiff: Bool {
        cells.values.contains { ($0.wordDiff ?? []).contains { $0.kind != .unchanged && $0.isExact == nil } }
    }
    public var selectedTrackSlot: Int?
    public var masterText: String
    public var masterStartMs: Int
    public var masterEndMs: Int
    public var masterIsItalic: Bool
    public var masterIsTopZone: Bool
    public var timingSource: SubCompareRowTimingSource
    public var isReviewed: Bool
    public var originalCC: String
    public var romaji: String
    public var aiTranslation: String
    public var aiPolishNote: String
    public var speakerLabel: String
    public var reconciliationTooltip: String
    public var userModifiedText = false
    public var userModifiedTiming = false
    public var userApprovedText: Bool = false
    public var userApprovedTiming: Bool = false
    public var isBookmarked: Bool = false
    public var referenceConfidence: Double?
    /// 12-13 Stage 2.5 honorific evidence carried from an Extraction Job track or a paired
    /// enriched reference. Optional so older sessions decode unchanged.
    public var englishWithHonorifics: String?
    /// Unicode scalar spans into `englishWithHonorifics`.
    public var honorificSpans: [WorkerHonorificSpan]?
    /// The policy-applied English the spans describe; export uses the evidence only while
    /// `masterText` still equals it and falls back to visible-text detection otherwise.
    public var honorificsSourceText: String?
    /// 12-21b optional persisted `CueLockFlags` raw bitmask (`nil` / `0` = unlocked, backward-compatible Codable).
    public var cueLocksRawValue: Int?
    fileprivate var verdict: WorkerConflictVerdict?

    public var cueLocks: CueLockFlags {
        get { CueLockFlags(intRawValue: cueLocksRawValue ?? 0) }
        set { cueLocksRawValue = newValue.isEmpty ? nil : newValue.intRawValue }
    }

    public var shouldSuppressLowTextConfidenceComment: Bool { userModifiedText || userApprovedText }
    public var shouldSuppressLowTimingConfidenceComment: Bool { userModifiedTiming || userApprovedTiming }

    public func textConfidence(verdict: WorkerConflictVerdict?) -> Stage2ConfidenceTier? {
        if let verdict { return verdict.confidence }
        let selected = selectedTrackSlot.flatMap { cells[$0]?.confidence }
        return (selected ?? referenceConfidence ?? cells.values.compactMap(\.confidence).min())
            .map { Stage2ConfidenceTier(score: $0) }
    }

    public var timingWarning: String? {
        let duration = SubtitleTime.clamp(masterEndMs) - SubtitleTime.clamp(masterStartMs)
        if duration < 500 { return "This line appears for less than 500 ms." }
        let starts = cells.values.map { SubtitleTime.clamp($0.startMs) }
        let ends = cells.values.map { SubtitleTime.clamp($0.endMs) }
        if (starts.max() ?? 0) - (starts.min() ?? 0) > 350 || (ends.max() ?? 0) - (ends.min() ?? 0) > 350 {
            return "Track start or end times differ by more than 350 ms."
        }
        if Double(masterText.lazy.filter { !$0.isNewline }.count) * 1000 > Double(duration) * 25 {
            return "Reading speed exceeds 25 characters per second."
        }
        return nil
    }

    public var hasLowTimingConfidence: Bool { timingWarning != nil }

    public var canJudge: Bool {
        (status == .minorDiff || status == .majorDiff)
            && !originalCC.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && cells.count >= 2
    }

    public func applicablePick(verdict: WorkerConflictVerdict?) -> SubCompareTrackCell? {
        guard let verdict, !isReviewed, !userModifiedText, verdict.rowID == id, canJudge,
              verdict.confidence == .high, (1...4).contains(verdict.recommendedTrack)
        else { return nil }
        return cells[verdict.recommendedTrack - 1]
    }

    public init(
        id: UUID = UUID(),
        rowIndex: Int,
        cells: [Int: SubCompareTrackCell],
        status: SubCompareRowStatus,
        selectedTrackSlot: Int? = nil,
        masterText: String = "",
        masterStartMs: Int = 0,
        masterEndMs: Int = 0,
        masterIsItalic: Bool = false,
        masterIsTopZone: Bool = false,
        timingSource: SubCompareRowTimingSource = .track(0),
        isReviewed: Bool = false,
        originalCC: String = "",
        romaji: String = "",
        aiTranslation: String = "",
        aiPolishNote: String = "",
        speakerLabel: String = "",
        reconciliationTooltip: String = "",
        userApprovedText: Bool = false,
        userApprovedTiming: Bool = false,
        isBookmarked: Bool = false
    ) {
        self.id = id
        self.rowIndex = rowIndex
        self.cells = cells
        self.status = status
        self.selectedTrackSlot = selectedTrackSlot
        self.masterText = masterText
        self.masterStartMs = max(0, masterStartMs)
        self.masterEndMs = max(self.masterStartMs, masterEndMs)
        self.masterIsItalic = masterIsItalic
        self.masterIsTopZone = masterIsTopZone
        self.timingSource = timingSource
        self.isReviewed = isReviewed
        self.originalCC = originalCC
        self.romaji = romaji
        self.aiTranslation = aiTranslation
        self.aiPolishNote = aiPolishNote
        self.speakerLabel = speakerLabel
        self.reconciliationTooltip = reconciliationTooltip
        self.userApprovedText = userApprovedText
        self.userApprovedTiming = userApprovedTiming
        self.isBookmarked = isBookmarked
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        rowIndex = try c.decode(Int.self, forKey: .rowIndex)
        cells = try c.decodeIfPresent([Int: SubCompareTrackCell].self, forKey: .cells) ?? [:]
        sourceCueIdentities = try c.decodeIfPresent([SubCompareSourceCueIdentity].self, forKey: .sourceCueIdentities) ?? []
        needsRealignmentReview = try c.decodeIfPresent(Bool.self, forKey: .needsRealignmentReview) ?? false
        status = try c.decode(SubCompareRowStatus.self, forKey: .status)
        ignorePunctuationAndCasingNoise = try c.decodeIfPresent(Bool.self, forKey: .ignorePunctuationAndCasingNoise)
        selectedTrackSlot = try c.decodeIfPresent(Int.self, forKey: .selectedTrackSlot)
        masterText = try c.decodeIfPresent(String.self, forKey: .masterText) ?? ""
        masterStartMs = max(0, try c.decodeIfPresent(Int.self, forKey: .masterStartMs) ?? 0)
        masterEndMs = max(masterStartMs, try c.decodeIfPresent(Int.self, forKey: .masterEndMs) ?? masterStartMs)
        masterIsItalic = try c.decodeIfPresent(Bool.self, forKey: .masterIsItalic) ?? false
        masterIsTopZone = try c.decodeIfPresent(Bool.self, forKey: .masterIsTopZone) ?? false
        timingSource = try c.decodeIfPresent(SubCompareRowTimingSource.self, forKey: .timingSource) ?? .track(0)
        isReviewed = try c.decodeIfPresent(Bool.self, forKey: .isReviewed) ?? false
        originalCC = try c.decodeIfPresent(String.self, forKey: .originalCC) ?? ""
        romaji = try c.decodeIfPresent(String.self, forKey: .romaji) ?? ""
        aiTranslation = try c.decodeIfPresent(String.self, forKey: .aiTranslation) ?? ""
        aiPolishNote = try c.decodeIfPresent(String.self, forKey: .aiPolishNote) ?? ""
        speakerLabel = try c.decodeIfPresent(String.self, forKey: .speakerLabel) ?? ""
        reconciliationTooltip = try c.decodeIfPresent(String.self, forKey: .reconciliationTooltip) ?? ""
        userModifiedText = try c.decodeIfPresent(Bool.self, forKey: .userModifiedText) ?? false
        userModifiedTiming = try c.decodeIfPresent(Bool.self, forKey: .userModifiedTiming) ?? false
        userApprovedText = try c.decodeIfPresent(Bool.self, forKey: .userApprovedText) ?? false
        isBookmarked = try c.decodeIfPresent(Bool.self, forKey: .isBookmarked) ?? false
        userApprovedTiming = try c.decodeIfPresent(Bool.self, forKey: .userApprovedTiming) ?? false
        referenceConfidence = try c.decodeIfPresent(Double.self, forKey: .referenceConfidence)
        englishWithHonorifics = try c.decodeIfPresent(String.self, forKey: .englishWithHonorifics)
        honorificSpans = try c.decodeIfPresent([WorkerHonorificSpan].self, forKey: .honorificSpans)
        honorificsSourceText = try c.decodeIfPresent(String.self, forKey: .honorificsSourceText)
        cueLocksRawValue = try c.decodeIfPresent(Int.self, forKey: .cueLocksRawValue)
        verdict = try c.decodeIfPresent(WorkerConflictVerdict.self, forKey: .verdict)
    }

    /// Stage 2.5 evidence that still describes `masterText`, or nil after an edit or a pick of
    /// different track text.
    public var applicableHonorificEvidence: (englishWithHonorifics: String, spans: [WorkerHonorificSpan])? {
        guard let english = honorificsSourceText, let withHonorifics = englishWithHonorifics,
              let spans = honorificSpans, !spans.isEmpty, !withHonorifics.isEmpty,
              masterText.trimmingCharacters(in: .whitespacesAndNewlines)
                == english.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return nil }
        return (withHonorifics, spans)
    }
}

/// 12-13 Sub Compare Stage 2.5 span parity: rebuilds each row's honorific evidence from
/// Extraction Job track cues (their `reference`) first, then from a paired enriched reference
/// whose English is the row's AI EN layer. Rows without a single unambiguous source are cleared.
public enum SubCompareHonorificEvidence {
    public static func attach(
        to rows: [SubCompareRow], tracks: [SubCompareTrack], referenceCues: [SubCompareCue]
    ) -> [SubCompareRow] {
        let jobTracks = Dictionary(
            tracks.filter { $0.sourceJobUID != nil }.map { ($0.slotIndex, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var trackCues: [Int: [Int: CachedEnrichedSTTSegment]] = [:]
        for (slot, track) in jobTracks {
            var bySlot: [Int: CachedEnrichedSTTSegment] = [:]
            for cue in track.cues {
                if let reference = cue.reference, hasSpans(reference) { bySlot[cue.index] = reference }
            }
            if !bySlot.isEmpty { trackCues[slot] = bySlot }
        }
        var byEnglish: [String: CachedEnrichedSTTSegment] = [:]
        for cue in referenceCues {
            guard let reference = cue.reference, hasSpans(reference) else { continue }
            let key = reference.englishTranslation.trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty, byEnglish[key] == nil { byEnglish[key] = reference }
        }
        guard !trackCues.isEmpty || !byEnglish.isEmpty || rows.contains(where: { $0.honorificSpans != nil }) else {
            return rows
        }
        return rows.map { source in
            var row = source
            row.englishWithHonorifics = nil
            row.honorificSpans = nil
            row.honorificsSourceText = nil
            let slots = (row.selectedTrackSlot.map { [$0] } ?? []) + row.cells.keys.sorted()
            var evidence: CachedEnrichedSTTSegment?
            for slot in slots {
                guard let cell = row.cells[slot], cell.cueIndices.count == 1,
                      let reference = trackCues[slot]?[cell.cueIndices[0]] else { continue }
                evidence = reference
                break
            }
            if evidence == nil {
                evidence = byEnglish[row.aiTranslation.trimmingCharacters(in: .whitespacesAndNewlines)]
            }
            if let evidence {
                row.englishWithHonorifics = evidence.englishWithHonorifics
                row.honorificSpans = evidence.honorificSpans
                row.honorificsSourceText = evidence.englishTranslation
            }
            return row
        }
    }

    private static func hasSpans(_ reference: CachedEnrichedSTTSegment) -> Bool {
        !(reference.honorificSpans ?? []).isEmpty && !(reference.englishWithHonorifics ?? "").isEmpty
            && !reference.englishTranslation.isEmpty
    }
}

/// Store verdicts alongside their rows without changing the session envelope. The live
/// index stays separate from undo snapshots so undoing an old edit cannot undo a judge run.
public extension SubCompareSession {
    var conflictVerdicts: [UUID: WorkerConflictVerdict] {
        get {
            let pairs = rows.compactMap { row -> (UUID, WorkerConflictVerdict)? in
                guard let verdict = row.verdict, row.canJudge, verdict.rowID == row.id,
                      (1...4).contains(verdict.recommendedTrack), row.cells[verdict.recommendedTrack - 1] != nil,
                      !OriginalCCReferenceHelper.containsDisallowedNonLatinScript(verdict.rationale)
                else { return nil }
                return (row.id, verdict)
            }
            return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        }
        set {
            for i in rows.indices {
                let verdict = newValue[rows[i].id]
                if rows[i].verdict != verdict { rows[i].verdict = verdict }
            }
        }
    }
}

/// Output of `SubCompareOffsetEstimator`.
public struct TrackOffsetEstimate: Equatable, Sendable {
    public var offsetMs: Int
    public var fpsScaleFactor: Double
    public var matchedPairs: Int
    public var confidence: Double

    public init(offsetMs: Int, fpsScaleFactor: Double = 1.0, matchedPairs: Int = 0, confidence: Double = 0) {
        self.offsetMs = offsetMs
        self.fpsScaleFactor = fpsScaleFactor
        self.matchedPairs = matchedPairs
        self.confidence = confidence
    }
}

// MARK: - Universal Subtitle Parser (.srt, .ass/.ssa, .vtt, ExtractionJob)

public enum SubtitleFileParser: Sendable {
    public static let supportedExtensions: Set<String> = ["srt", "ass", "ssa", "vtt"]

    public static func parse(url: URL) throws -> [SubCompareCue] {
        try parseTrack(url: url).cues
    }

    /// Parses any supported subtitle file and also preserves non-dialogue `.ass` styles & events (`Sign` / `Typeset` / `OP` / `ED`).
    public static func parseTrack(url: URL) throws -> (cues: [SubCompareCue], nonDialogueASS: ASSNonDialoguePackage?) {
        let data = try SafeFiles.read(url, limit: 16 * 1024 * 1024)
        let text: String
        if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else if let utf16 = String(data: data, encoding: .utf16) {
            text = utf16
        } else if let latin1 = String(data: data, encoding: .isoLatin1) {
            text = latin1
        } else {
            text = String(decoding: data, as: UTF8.self)
        }
        return parseTrack(content: text, formatHint: url.pathExtension.lowercased())
    }

    public static func parse(content: String, formatHint: String? = nil) -> [SubCompareCue] {
        parseTrack(content: content, formatHint: formatHint).cues
    }

    public static func parseTrack(
        content: String,
        formatHint: String? = nil
    ) -> (cues: [SubCompareCue], nonDialogueASS: ASSNonDialoguePackage?) {
        let cleaned = stripBOM(content)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ([], nil) }

        let hint = (formatHint ?? "").lowercased()
        if hint == "ass" || hint == "ssa" || trimmed.contains("[Events]") || trimmed.contains("[Script Info]") {
            let pkg = ASSStyleMerger.extractNonDialogue(fromASSContent: cleaned)
            return (parseASS(cleaned), pkg.isEmpty ? nil : pkg)
        }
        if hint == "vtt" || trimmed.hasPrefix("WEBVTT") {
            return (parseVTT(cleaned), nil)
        }
        return (parseSRT(cleaned), nil)
    }

    /// Converts cues from the app's active extraction job directly into `SubCompareCue` entries.
    public static func fromExportableCues(_ cues: [ExportableSubtitleCue]) -> [SubCompareCue] {
        cues
            .filter { !$0.isNoise && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { lhs, rhs in
                if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
                return lhs.index < rhs.index
            }
            .prefix(20_000)
            .enumerated()
            .map { offset, cue in
                SubCompareCue(
                    index: offset + 1,
                    startMs: SubtitleTime.clamp(cue.startMs),
                    endMs: SubtitleTime.clamp(cue.endMs),
                    text: String(cue.text.prefix(2000)).trimmingCharacters(in: .whitespacesAndNewlines),
                    rawText: String(cue.text.prefix(2000)),
                    isItalic: cue.isItalic,
                    isTopZone: cue.zone == .top,
                    styleName: cue.isTypeset ? "Typeset" : (cue.zone == .top ? "Top" : "Default")
                )
            }
    }

    // MARK: - SRT

    private static func parseSRT(_ content: String) -> [SubCompareCue] {
        let lines = content.components(separatedBy: "\n")
        var cues: [SubCompareCue] = []
        var i = 0

        while i < lines.count && cues.count < 20_000 {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                i += 1
                continue
            }

            // Optional numeric index line before timestamp
            var timeLineIndex = i
            if !line.contains("-->"), i + 1 < lines.count, lines[i + 1].contains("-->") {
                timeLineIndex = i + 1
            }

            guard timeLineIndex < lines.count,
                  let (startMs, endMs) = parseTimestampRangeLine(lines[timeLineIndex])
            else {
                i += 1
                continue
            }

            var bodyLines: [String] = []
            var j = timeLineIndex + 1
            while j < lines.count {
                let raw = lines[j]
                if raw.trimmingCharacters(in: .whitespaces).isEmpty {
                    break
                }
                bodyLines.append(raw)
                j += 1
            }

            let rawText = String(bodyLines.joined(separator: "\n").prefix(2000))
            let (cleanText, isItalic, isTop) = cleanSRTOrVTTText(rawText)
            if !cleanText.isEmpty {
                cues.append(
                    SubCompareCue(
                        index: cues.count + 1,
                        startMs: startMs,
                        endMs: endMs,
                        text: cleanText,
                        rawText: rawText,
                        isItalic: isItalic,
                        isTopZone: isTop
                    )
                )
            }
            i = j + 1
        }
        return cues
    }

    // MARK: - WebVTT

    private static func parseVTT(_ content: String) -> [SubCompareCue] {
        let lines = content.components(separatedBy: "\n")
        var cues: [SubCompareCue] = []
        var i = 0

        while i < lines.count && cues.count < 20_000 {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("WEBVTT") {
                i += 1
                continue
            }
            if trimmed.hasPrefix("NOTE") || trimmed.hasPrefix("STYLE") || trimmed.hasPrefix("REGION") {
                while i < lines.count && !lines[i].trimmingCharacters(in: .whitespaces).isEmpty {
                    i += 1
                }
                continue
            }

            var timeLineIndex = i
            if !trimmed.contains("-->"), i + 1 < lines.count, lines[i + 1].contains("-->") {
                timeLineIndex = i + 1
            }

            guard timeLineIndex < lines.count,
                  let (startMs, endMs) = parseTimestampRangeLine(lines[timeLineIndex])
            else {
                i += 1
                continue
            }

            let settingsPart = lines[timeLineIndex]
            let isTopSetting = settingsPart.contains("line:0") || settingsPart.contains("line:1") || settingsPart.contains("line:5%") || settingsPart.contains("line:10%")

            var bodyLines: [String] = []
            var j = timeLineIndex + 1
            while j < lines.count {
                if lines[j].trimmingCharacters(in: .whitespaces).isEmpty { break }
                bodyLines.append(lines[j])
                j += 1
            }

            let rawText = String(bodyLines.joined(separator: "\n").prefix(2000))
            let (cleanText, isItalic, isTopTag) = cleanSRTOrVTTText(rawText)
            if !cleanText.isEmpty {
                cues.append(
                    SubCompareCue(
                        index: cues.count + 1,
                        startMs: startMs,
                        endMs: endMs,
                        text: cleanText,
                        rawText: rawText,
                        isItalic: isItalic,
                        isTopZone: isTopSetting || isTopTag
                    )
                )
            }
            i = j + 1
        }
        return cues
    }

    // MARK: - ASS / SSA

    private static func parseASS(_ content: String) -> [SubCompareCue] {
        let lines = content.components(separatedBy: "\n")
        var section = ""
        var styleFormat: [String] = []
        var eventFormat: [String] = []
        var topStyles: Set<String> = []
        var italicStyles: Set<String> = []
        var cues: [SubCompareCue] = []

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix(";") { continue }
            if line.hasPrefix("[") && line.hasSuffix("]") {
                section = line.lowercased()
                continue
            }

            if section == "[v4+ styles]" || section == "[v4 styles]" {
                if line.lowercased().hasPrefix("format:") {
                    styleFormat = splitCommaFields(String(line.dropFirst(7))).map { $0.lowercased() }
                } else if line.lowercased().hasPrefix("style:") {
                    let fields = splitCommaFields(String(line.dropFirst(6)))
                    let map = fieldMap(keys: styleFormat, values: fields)
                    let name = map["name"] ?? ""
                    if !name.isEmpty {
                        if let align = Int(map["alignment"] ?? ""), align >= 7 {
                            topStyles.insert(name.lowercased())
                        }
                        if (map["italic"] ?? "0") == "-1" || (map["italic"] ?? "0") == "1" {
                            italicStyles.insert(name.lowercased())
                        }
                    }
                }
            } else if section == "[events]" {
                if line.lowercased().hasPrefix("format:") {
                    eventFormat = splitCommaFields(String(line.dropFirst(7))).map { $0.lowercased() }
                } else if line.lowercased().hasPrefix("dialogue:") {
                    // Keep leading and trailing Text whitespace for byte-exact duplicate checks.
                    let payload = String(rawLine.drop(while: \.isWhitespace).dropFirst(9))
                    let maxFields = eventFormat.isEmpty ? 10 : eventFormat.count
                    let fields = splitCommaFields(payload, maxSplit: maxFields - 1)
                    let keys = eventFormat.isEmpty
                        ? ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
                        : eventFormat
                    let map = fieldMap(keys: keys, values: fields)
                    guard let startStr = map["start"],
                          let endStr = map["end"],
                          let startMs = parseTimestampMs(startStr),
                          let endMs = parseTimestampMs(endStr),
                          let rawText = map["text"]
                    else { continue }

                    if cues.count >= 20_000 { break }
                    let boundedText = String(rawText.prefix(2000))
                    let styleKey = (map["style"] ?? "Default").lowercased()
                    var (cleanText, tagItalic, tagTop, inlineTags) = cleanASSText(boundedText)
                    // Look past the storage cap for mixed text/drawing events.
                    if let tag = SubCompareCue.drawingTag(in: rawText) {
                        cleanText = SubCompareCue.drawingSummary
                        if SubCompareCue.drawingTag(in: boundedText) == nil { inlineTags.append("{\(tag)}") }
                    }
                    guard !cleanText.isEmpty else { continue }

                    let isItalic = tagItalic || italicStyles.contains(styleKey)
                    let isTop = tagTop || topStyles.contains(styleKey) || styleKey.contains("top")

                    cues.append(
                        SubCompareCue(
                            index: cues.count + 1,
                            startMs: startMs,
                            endMs: endMs,
                            text: cleanText,
                            rawText: boundedText,
                            isItalic: isItalic,
                            isTopZone: isTop,
                            styleName: map["style"],
                            layer: Int(map["layer"] ?? "0"),
                            isASSFormat: true,
                            actorName: map["name"] ?? map["actor"],
                            effectField: map["effect"],
                            inlineEffectTags: inlineTags
                        )
                    )
                }
            }
        }

        cues.sort { lhs, rhs in
            if lhs.startMs != rhs.startMs { return lhs.startMs < rhs.startMs }
            return lhs.index < rhs.index
        }
        for i in cues.indices {
            cues[i].index = i + 1
        }
        return cues
    }

    // MARK: - Tag & Timestamp Utilities

    private static func stripTags(_ text: String, ass: Bool) -> (text: String, inlineTags: [String]) {
        var output = ""
        var inlineTags: [String] = []
        var tag = ""
        var closing: Character?
        for ch in text {
            if let end = closing {
                tag.append(ch)
                if ch == end {
                    // A brace block without an override command is an ASS comment.
                    if ass && tag.contains("\\") { inlineTags.append(tag) }
                    if end == "}" && !ass && !tag.hasPrefix("{\\") { output += tag }
                    if end == ">" {
                        let name = tag.dropFirst(tag.hasPrefix("</") ? 2 : 1)
                        if name.first?.isLetter != true { output += tag }
                    }
                    closing = nil
                    tag = ""
                }
            } else if ch == "{" || (!ass && ch == "<") {
                closing = ch == "{" ? "}" : ">"
                tag = String(ch)
            } else {
                output.append(ch)
            }
        }
        return (output + tag, inlineTags)
    }

    private static func cleanASSText(_ raw: String) -> (text: String, isItalic: Bool, isTop: Bool, inlineTags: [String]) {
        let isItalic = raw.contains("\\i1")
        let isTop = raw.contains("\\an8") || raw.contains("\\an7") || raw.contains("\\an9")
        let stripped = stripTags(raw, ass: true)
        let working = stripped.text
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")
        let lines = working
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return (lines.joined(separator: "\n"), isItalic, isTop, stripped.inlineTags)
    }

    private static func cleanSRTOrVTTText(_ raw: String) -> (text: String, isItalic: Bool, isTop: Bool) {
        let lower = raw.lowercased()
        let isItalic = lower.contains("<i>") || lower.contains("\\i1")
        let isTop = lower.contains("\\an8") || lower.contains("\\an7") || lower.contains("\\an9")
        var working = stripTags(raw, ass: false).text
        working = working
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
        let lines = working
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return (lines.joined(separator: "\n"), isItalic, isTop)
    }

    private static func parseTimestampRangeLine(_ line: String) -> (Int, Int)? {
        guard let arrowRange = line.range(of: "-->") else { return nil }
        let left = String(line[..<arrowRange.lowerBound]).trimmingCharacters(in: .whitespaces)
        let rightRaw = String(line[arrowRange.upperBound...]).trimmingCharacters(in: .whitespaces)
        let right = rightRaw.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? rightRaw
        guard let start = parseTimestampMs(left), let end = parseTimestampMs(right) else { return nil }
        return (start, max(start, end))
    }

    /// Parses `HH:MM:SS,mmm`, `H:MM:SS.cc` (ASS centiseconds), `HH:MM:SS.mmm`, or `MM:SS.mmm` (VTT).
    public static func parseTimestampMs(_ raw: String) -> Int? {
        SubtitleTime.parse(raw, allowShort: true)
    }

    private static func splitCommaFields(_ text: String, maxSplit: Int? = nil) -> [String] {
        guard let maxSplit else {
            return text.split(separator: ",", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
        }
        var fields: [String] = []
        var currentStart = text.startIndex
        var splits = 0
        var idx = text.startIndex
        while idx < text.endIndex && splits < maxSplit {
            if text[idx] == "," {
                fields.append(String(text[currentStart..<idx]).trimmingCharacters(in: .whitespaces))
                currentStart = text.index(after: idx)
                splits += 1
            }
            idx = text.index(after: idx)
        }
        fields.append(String(text[currentStart..<text.endIndex]))
        return fields
    }

    private static func fieldMap(keys: [String], values: [String]) -> [String: String] {
        var map: [String: String] = [:]
        for i in 0..<min(keys.count, values.count) {
            map[keys[i]] = values[i]
        }
        return map
    }

    private static func stripBOM(_ text: String) -> String {
        text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
    }
}

// MARK: - Auto-Offset & FPS Ratio Estimator

public enum SubCompareOffsetEstimator: Sendable {
    /// Standard PAL/NTSC cinema FPS conversion ratios checked automatically.
    public static let candidateFPSRatios: [Double] = [
        1.0,
        25.0 / (24000.0 / 1001.0), // 1.042709 (23.976 -> 25 PAL speedup)
        (24000.0 / 1001.0) / 25.0, // 0.959041 (25 PAL -> 23.976 film)
    ]

    /// Estimates constant start-time offset (`±ms`) and optional PAL/NTSC FPS ratio between `anchor` and `target`.
    public static func estimate(anchor: [SubCompareCue], target: [SubCompareCue]) -> TrackOffsetEstimate {
        let anchor = anchor.filter { !$0.isVectorDrawing }
        let target = target.filter { !$0.isVectorDrawing }
        guard !anchor.isEmpty, !target.isEmpty else {
            return TrackOffsetEstimate(offsetMs: 0, fpsScaleFactor: 1.0, matchedPairs: 0, confidence: 0)
        }

        // Sample up to 80 evenly spaced anchor cues for fast estimation on feature-length movies.
        let sampleStep = max(1, anchor.count / 80)
        let sampledAnchor: [(cue: SubCompareCue, norm: String, tokens: Set<String>)] = stride(from: 0, to: anchor.count, by: sampleStep).map { i in
            let c = anchor[i]
            let n = SubCompareAligner.normalizeDialogue(c.text)
            return (c, n, SubCompareAligner.wordTokens(n))
        }
        let preparedTarget: [(cue: SubCompareCue, norm: String, tokens: Set<String>)] = target.map { c in
            let n = SubCompareAligner.normalizeDialogue(c.text)
            return (c, n, SubCompareAligner.wordTokens(n))
        }

        // Find strong dialogue correspondences across the timeline
        var textMatchedPairs: [(anchorStart: Int, targetStart: Int, sim: Double)] = []
        for a in sampledAnchor where a.norm.count >= 6 {
            var bestIdx = -1
            var bestSim = 0.0
            for (j, b) in preparedTarget.enumerated() where b.norm.count >= 6 {
                let sim = SubCompareAligner.dialogueSimilarity(aNorm: a.norm, aTokens: a.tokens, bNorm: b.norm, bTokens: b.tokens)
                if sim > bestSim {
                    bestSim = sim
                    bestIdx = j
                }
            }
            if bestIdx >= 0 && bestSim >= 0.62 {
                textMatchedPairs.append((a.cue.startMs, preparedTarget[bestIdx].cue.startMs, bestSim))
            }
        }

        // Evaluate each FPS ratio via consensus offset voting (±350 ms bucket)
        func evaluateRatio(_ ratio: Double) -> TrackOffsetEstimate {
            var deltas: [Int] = []
            if textMatchedPairs.count >= 3 {
                deltas = textMatchedPairs.map { pair in
                    pair.anchorStart - Int((Double(pair.targetStart) * ratio).rounded())
                }
            } else {
                // Heavily paraphrased translations fallback: vote on nearest cue start deltas within ±15 s
                for a in sampledAnchor {
                    for b in preparedTarget {
                        let d = a.cue.startMs - Int((Double(b.cue.startMs) * ratio).rounded())
                        if abs(d) <= 15_000 {
                            deltas.append(d)
                        }
                    }
                }
            }
            guard !deltas.isEmpty else {
                return TrackOffsetEstimate(offsetMs: 0, fpsScaleFactor: ratio, matchedPairs: 0, confidence: 0)
            }

            let sorted = deltas.sorted()
            var bestCount = 0
            var bestWindowStart = 0
            var bestWindowEnd = 0
            var left = 0
            for right in 0..<sorted.count {
                while sorted[right] - sorted[left] > 700 {
                    left += 1
                }
                let count = right - left + 1
                if count > bestCount {
                    bestCount = count
                    bestWindowStart = left
                    bestWindowEnd = right
                }
            }
            let inliers = Array(sorted[bestWindowStart...bestWindowEnd])
            let medianOffset = inliers[inliers.count / 2]
            let snappedOffset = abs(medianOffset) <= 80 ? 0 : medianOffset
            let conf = min(1.0, Double(bestCount) / Double(max(1, min(sampledAnchor.count, preparedTarget.count))))
            return TrackOffsetEstimate(
                offsetMs: snappedOffset,
                fpsScaleFactor: ratio,
                matchedPairs: bestCount,
                confidence: conf
            )
        }

        let unitEstimate = evaluateRatio(1.0)
        var best = unitEstimate

        // Only adopt a non-1.0 FPS scale when it substantially beats 1.0 in consensus matches
        for ratio in candidateFPSRatios where abs(ratio - 1.0) > 0.001 {
            let candidate = evaluateRatio(ratio)
            if candidate.matchedPairs >= unitEstimate.matchedPairs + 3
                && Double(candidate.matchedPairs) >= Double(max(1, unitEstimate.matchedPairs)) * 1.25
            {
                if candidate.matchedPairs > best.matchedPairs {
                    best = candidate
                }
            }
        }
        return best
    }
}

// MARK: - 4-Track Hybrid Banded Needleman-Wunsch Aligner

public enum SubCompareAligner: Sendable {
    /// Aligns up to 4 loaded tracks against `anchorSlotIndex` using the chosen `mode`, supporting
    /// 1-to-2 and 2-to-1 split-line grouping, inline word-level diffs against the Anchor track,
    /// and status classification (`Identical`, `Minor Diff`, `Major Diff`, `Missing in Track`).
    public static func align(
        tracks: [SubCompareTrack],
        anchorSlotIndex: Int? = nil,
        mode: SubCompareAlignmentMode = .autoHybrid,
        autoEstimateOffsets: Bool = true,
        ignorePunctuationAndCasingNoise: Bool = false
    ) -> (normalizedTracks: [SubCompareTrack], rows: [SubCompareRow]) {
        var slots = Set<Int>()
        let sortedTracks = tracks.filter { (0...3).contains($0.slotIndex) && slots.insert($0.slotIndex).inserted }
            .map { input in
                var track = input
                track.cues = SubCompareTrack.bounded(input.cues)
                return track
            }.sorted { $0.slotIndex < $1.slotIndex }
        guard !sortedTracks.isEmpty else { return ([], []) }

        let anchorTrack = sortedTracks.first(where: { $0.slotIndex == anchorSlotIndex }) ?? sortedTracks[0]
        let resolvedAnchorSlot = anchorTrack.slotIndex

        // Step 1: Optionally auto-estimate offsets & FPS scale for secondary tracks against Anchor
        var normalizedTracks: [SubCompareTrack] = []
        for var track in sortedTracks {
            if track.slotIndex == resolvedAnchorSlot {
                track.estimatedOffsetMs = 0
                track.fpsScaleFactor = 1.0
            } else if autoEstimateOffsets {
                let est = SubCompareOffsetEstimator.estimate(anchor: anchorTrack.cues, target: track.cues)
                track.estimatedOffsetMs = est.offsetMs
                track.fpsScaleFactor = est.fpsScaleFactor
            }
            normalizedTracks.append(track)
        }

        guard let updatedAnchor = normalizedTracks.first(where: { $0.slotIndex == resolvedAnchorSlot }) else {
            return (normalizedTracks, [])
        }

        // Fast single-track path
        if normalizedTracks.count == 1 {
            let rows: [SubCompareRow] = updatedAnchor.cues.enumerated().map { idx, cue in
                let range = updatedAnchor.adjustedRange(for: cue)
                var cell = SubCompareTrackCell(
                    trackID: updatedAnchor.id,
                    slotIndex: updatedAnchor.slotIndex,
                    cueIndices: [cue.index],
                    startMs: range.startMs,
                    endMs: range.endMs,
                    text: cue.text,
                    isItalic: cue.isItalic,
                    isTopZone: cue.isTopZone,
                    diffSpans: [OCRDiffSpan(id: 0, kind: .equal, text: SubCompareWordDiff.normalized(cue.text))]
                )
                cell.confidence = cue.confidence
                var row = SubCompareRow(
                    rowIndex: idx + 1,
                    cells: [updatedAnchor.slotIndex: cell],
                    status: .identical,
                    selectedTrackSlot: updatedAnchor.slotIndex,
                    masterText: cue.isVectorDrawing ? "" : cue.text,
                    masterStartMs: range.startMs,
                    masterEndMs: range.endMs,
                    masterIsItalic: cue.isItalic,
                    masterIsTopZone: cue.isTopZone,
                    timingSource: .track(updatedAnchor.slotIndex)
                )
                row.sourceCueIdentities = [.init(trackID: updatedAnchor.id, cueID: cue.id)]
                row.ignorePunctuationAndCasingNoise = ignorePunctuationAndCasingNoise
                return row
            }
            return (normalizedTracks, rows)
        }

        // Step 2: Pairwise banded Needleman-Wunsch alignment of every secondary track against Anchor
        let anchorCues = updatedAnchor.cues
        var anchorGroupsBySecondary: [Int: [PairwiseGroup]] = [:]
        for track in normalizedTracks where track.slotIndex != resolvedAnchorSlot {
            anchorGroupsBySecondary[track.slotIndex] = alignPair(
                anchor: updatedAnchor,
                secondary: track,
                mode: mode
            )
            if Task.isCancelled { return (normalizedTracks, []) }
        }

        // Step 3: Build unified row timeline.
        // Anchor cues define primary timeline slots; 2-to-1 anchor merges collapse adjacent anchor indices,
        // and secondary-only extra cues are inserted at their chronological positions between anchor slots!
        var mergedAnchorStarts = Set<Int>()
        for groups in anchorGroupsBySecondary.values {
            for g in groups where g.anchorIndices.count == 2 {
                mergedAnchorStarts.insert(g.anchorIndices[0])
            }
        }

        // Partition anchor cues into canonical row units (1 or 2 merged anchor indices)
        var anchorUnits: [[Int]] = []
        var aIdx = 0
        while aIdx < anchorCues.count {
            if mergedAnchorStarts.contains(aIdx), aIdx + 1 < anchorCues.count {
                anchorUnits.append([aIdx, aIdx + 1])
                aIdx += 2
            } else {
                anchorUnits.append([aIdx])
                aIdx += 1
            }
        }

        // Map each anchor cue index -> unit index
        var anchorToUnit: [Int: Int] = [:]
        for (uIdx, unit) in anchorUnits.enumerated() {
            for ai in unit { anchorToUnit[ai] = uIdx }
        }

        // Populate secondary track cells mapped to anchor units, and collect secondary-only orphan rows
        var secondaryCellsByUnit: [Int: [Int: [Int]]] = [:] // unitIdx -> [slotIndex: [secondaryCueIndices]]
        var extraSecondaryRows: [(anchorUnitBefore: Int, sortStartMs: Int, slotIndex: Int, cueIndices: [Int], drawing: Bool)] = []

        for track in normalizedTracks where track.slotIndex != resolvedAnchorSlot {
            let groups = anchorGroupsBySecondary[track.slotIndex] ?? []
            var lastSeenUnit = -1
            for group in groups {
                if !group.anchorIndices.isEmpty {
                    let targetUnit = anchorToUnit[group.anchorIndices[0]] ?? lastSeenUnit
                    lastSeenUnit = max(lastSeenUnit, targetUnit)
                    if !group.secondaryIndices.isEmpty, targetUnit >= 0 {
                        var existing = secondaryCellsByUnit[targetUnit, default: [:]][track.slotIndex, default: []]
                        for sIdx in group.secondaryIndices where !existing.contains(sIdx) {
                            existing.append(sIdx)
                        }
                        secondaryCellsByUnit[targetUnit, default: [:]][track.slotIndex] = existing.sorted()
                    }
                } else if !group.secondaryIndices.isEmpty {
                    let firstCue = track.cues[group.secondaryIndices[0]]
                    let adjStart = track.adjustedTimestamp(firstCue.startMs)
                    extraSecondaryRows.append((lastSeenUnit, adjStart, track.slotIndex, group.secondaryIndices, firstCue.isVectorDrawing))
                }
            }
        }

        // Coalesce secondary-only extra rows that occur at nearly the same timestamp across multiple secondary tracks
        extraSecondaryRows.sort { lhs, rhs in
            if lhs.anchorUnitBefore != rhs.anchorUnitBefore { return lhs.anchorUnitBefore < rhs.anchorUnitBefore }
            return lhs.sortStartMs < rhs.sortStartMs
        }

        struct RawUnifiedRow {
            var cellsBySlot: [Int: [Int]] // slotIndex -> cue array indices (0-based into track.cues)
            var sortStartMs: Int
        }

        var unified: [RawUnifiedRow] = []
        let tracksBySlot = Dictionary(normalizedTracks.map { ($0.slotIndex, $0) }, uniquingKeysWith: { first, _ in first })

        func emitExtras(afterUnit unitPos: Int) {
            let bucket = extraSecondaryRows.filter { $0.anchorUnitBefore == unitPos }
            var coalesced: [(sortStartMs: Int, cells: [Int: [Int]], drawing: Bool)] = []
            for item in bucket {
                if let lastIdx = coalesced.indices.last,
                   coalesced[lastIdx].drawing == item.drawing,
                   coalesced[lastIdx].cells[item.slotIndex] == nil,
                   abs(coalesced[lastIdx].sortStartMs - item.sortStartMs) <= 1200
                {
                    coalesced[lastIdx].cells[item.slotIndex] = item.cueIndices
                } else {
                    coalesced.append((item.sortStartMs, [item.slotIndex: item.cueIndices], item.drawing))
                }
            }
            for entry in coalesced {
                unified.append(RawUnifiedRow(cellsBySlot: entry.cells, sortStartMs: entry.sortStartMs))
            }
        }

        emitExtras(afterUnit: -1)
        for (uIdx, aUnit) in anchorUnits.enumerated() {
            var slotMap: [Int: [Int]] = [resolvedAnchorSlot: aUnit]
            if let mapped = secondaryCellsByUnit[uIdx] {
                for (slot, sIndices) in mapped {
                    slotMap[slot] = sIndices
                }
            }
            let anchorStart = updatedAnchor.adjustedTimestamp(anchorCues[aUnit[0]].startMs)
            unified.append(RawUnifiedRow(cellsBySlot: slotMap, sortStartMs: anchorStart))
            emitExtras(afterUnit: uIdx)
        }

        // Step 4: Materialize `SubCompareRow` records with inline diffs & status badges
        let loadedSlots = normalizedTracks.map(\.slotIndex)
        var finalRows: [SubCompareRow] = []
        finalRows.reserveCapacity(unified.count)

        for (rowOffset, raw) in unified.enumerated() {
            if Task.isCancelled { return (normalizedTracks, []) }
            var builtCells: [Int: SubCompareTrackCell] = [:]
            var identities: [SubCompareSourceCueIdentity] = []

            for slot in loadedSlots {
                guard let track = tracksBySlot[slot], let indices = raw.cellsBySlot[slot], !indices.isEmpty else { continue }
                builtCells[slot] = makeCell(track: track, cueArrayIndices: indices)
                for index in indices { identities.append(.init(trackID: track.id, cueID: track.cues[index].id)) }
            }

            let defaultSlot = builtCells[resolvedAnchorSlot] != nil
                ? resolvedAnchorSlot
                : loadedSlots.first(where: { builtCells[$0] != nil })
            let defaultCell = defaultSlot.flatMap { builtCells[$0] }

            finalRows.append(
                SubCompareRow(
                    rowIndex: rowOffset + 1,
                    cells: builtCells,
                    status: .identical,
                    selectedTrackSlot: defaultSlot,
                    masterText: defaultCell?.text == SubCompareCue.drawingSummary ? "" : (defaultCell?.text ?? ""),
                    masterStartMs: defaultCell?.startMs ?? raw.sortStartMs,
                    masterEndMs: defaultCell?.endMs ?? (raw.sortStartMs + 1500),
                    masterIsItalic: defaultCell?.isItalic ?? false,
                    masterIsTopZone: defaultCell?.isTopZone ?? false,
                    timingSource: .track(defaultSlot ?? resolvedAnchorSlot),
                    isReviewed: false
                )
            )
            finalRows[rowOffset].sourceCueIdentities = identities
            updateDiff(&finalRows[rowOffset], anchorSlot: resolvedAnchorSlot, trackCount: loadedSlots.count,
                       ignorePunctuationAndCasingNoise: ignorePunctuationAndCasingNoise)
        }

        return (normalizedTracks, finalRows)
    }

    /// Old sessions stored the source indices in each cell and the UUIDs in the tracks.
    /// Only synthesize from an unambiguous index, never from edited text or timestamps.
    static func restoreSourceIdentities(in rows: inout [SubCompareRow], tracks: [SubCompareTrack]) {
        guard rows.contains(where: { $0.sourceCueIdentities.isEmpty && !$0.cells.isEmpty }) else { return }
        var lookup: [UUID: [Int: [SubCompareCue]]] = [:]
        for track in tracks { lookup[track.id] = Dictionary(grouping: track.cues, by: \.index) }
        for i in rows.indices where rows[i].sourceCueIdentities.isEmpty {
            let cells = rows[i].cells.values.sorted { $0.slotIndex < $1.slotIndex }
            rows[i].sourceCueIdentities = cells.flatMap { cell in
                cell.cueIndices.compactMap { index -> SubCompareSourceCueIdentity? in
                    guard let matches = lookup[cell.trackID]?[index], matches.count == 1 else { return nil }
                    return .init(trackID: cell.trackID, cueID: matches[0].id)
                }
            }
        }
    }

    /// Apply to freshly scored rows. Every edited row either claims exactly one destination
    /// or survives intact as a separate Master row. Competing claims never overwrite each other.
    public static func preservingMasterEdits(
        from previous: [SubCompareRow], onto aligned: [SubCompareRow]
    ) -> (rows: [SubCompareRow], summary: SubCompareRealignmentSummary) {
        var positions: [SubCompareSourceCueIdentity: Int] = [:]
        for (i, row) in aligned.enumerated() {
            for key in row.sourceCueIdentities {
                positions[key] = positions[key] == nil ? i : -1
            }
        }
        var claims: [Int: [SubCompareRow]] = [:]
        var unmatched: [SubCompareRow] = []
        for row in previous {
            let selected = row.selectedTrackSlot.flatMap { row.cells[$0] }
            let changedStyle = selected.map {
                $0.isItalic != row.masterIsItalic || $0.isTopZone != row.masterIsTopZone
            } ?? false
            let changedText = selected.map {
                $0.text != row.masterText && !($0.text == SubCompareCue.drawingSummary && row.masterText.isEmpty)
            } ?? !row.masterText.isEmpty
            guard changedText || changedStyle || row.isReviewed || row.isBookmarked || row.needsRealignmentReview
                    || row.userModifiedText || row.userModifiedTiming || row.userApprovedText || row.userApprovedTiming
                    || !row.cueLocks.isEmpty
                    || row.timingSource == .manual || !row.aiPolishNote.isEmpty else { continue }

            // A pick belongs to its source, even if a different track becomes the anchor.
            // A grouped source split across two destinations is ambiguous.
            var edit = row
            if let selected {
                edit.sourceCueIdentities = row.sourceCueIdentities.filter { $0.trackID == selected.trackID }
            }
            let keys = edit.sourceCueIdentities
            if let key = keys.first, let position = positions[key], position >= 0,
               keys.allSatisfy({ positions[$0] == position }) {
                claims[position, default: []].append(edit)
            } else {
                unmatched.append(edit)
            }
        }

        var result = aligned
        var preserved = 0
        for i in aligned.indices {
            guard let edits = claims[i] else { continue }
            guard edits.count == 1 else { unmatched += edits; continue }
            var edit = edits[0]
            let fresh = aligned[i]
            edit.cells = fresh.cells
            edit.status = fresh.status
            edit.sourceCueIdentities = fresh.sourceCueIdentities
            edit.ignorePunctuationAndCasingNoise = fresh.ignorePunctuationAndCasingNoise
            edit.needsRealignmentReview = false
            edit.verdict = nil
            if !edit.userModifiedTiming && !edit.userApprovedTiming && edit.timingSource != .manual && !edit.cueLocks.isTimingLocked {
                edit.masterStartMs = fresh.masterStartMs
                edit.masterEndMs = fresh.masterEndMs
                edit.timingSource = fresh.timingSource
            }
            result[i] = edit
            preserved += 1
        }
        if !unmatched.isEmpty {
            for var row in unmatched {
                row.cells = [:]
                row.status = .missingInTrack
                row.needsRealignmentReview = true
                row.verdict = nil
                result.append(row)
            }
            result.sort { $0.masterStartMs < $1.masterStartMs }
        }
        for i in result.indices { result[i].rowIndex = i + 1 }
        return (result, .init(preservedEditCount: preserved, unmatchedRetainedCount: unmatched.count,
                              totalRowCount: result.count))
    }

    // MARK: - Banded Needleman-Wunsch Pairwise Sequence Alignment (with 1:2 & 2:1 split-line grouping)

    private struct PairwiseGroup {
        var anchorIndices: [Int]
        var secondaryIndices: [Int]
    }

    private struct PreparedCue {
        var drawing = false
        let startMs: Int
        let endMs: Int
        let text: String
        let norm: String
        let tokens: Set<String>
    }

    private enum Move: UInt8 {
        case none = 0
        case match1to1 = 1
        case gapAnchor = 2     // anchor cue unmatched (missing in secondary)
        case gapSecondary = 3  // secondary cue unmatched (extra in secondary)
        case split1to2 = 4     // 1 anchor cue <-> 2 consecutive secondary cues
        case merge2to1 = 5     // 2 consecutive anchor cues <-> 1 secondary cue
    }

    private static func alignPair(
        anchor: SubCompareTrack,
        secondary: SubCompareTrack,
        mode: SubCompareAlignmentMode
    ) -> [PairwiseGroup] {
        let n = anchor.cues.count
        let m = secondary.cues.count
        if n == 0 {
            return (0..<m).map { PairwiseGroup(anchorIndices: [], secondaryIndices: [$0]) }
        }
        if m == 0 {
            return (0..<n).map { PairwiseGroup(anchorIndices: [$0], secondaryIndices: []) }
        }

        let prepA: [PreparedCue] = anchor.cues.map { cue in
            let r = anchor.adjustedRange(for: cue)
            let norm = normalizeDialogue(cue.text)
            return PreparedCue(drawing: cue.isVectorDrawing, startMs: r.startMs, endMs: r.endMs,
                               text: cue.text, norm: norm, tokens: wordTokens(norm))
        }
        let prepB: [PreparedCue] = secondary.cues.map { cue in
            let r = secondary.adjustedRange(for: cue)
            let norm = normalizeDialogue(cue.text)
            return PreparedCue(drawing: cue.isVectorDrawing, startMs: r.startMs, endMs: r.endMs,
                               text: cue.text, norm: norm, tokens: wordTokens(norm))
        }

        // Store only the diagonal corridor. Include the previous row's center
        // for very unequal track lengths so every row has a reachable predecessor.
        let band = min(128, max(64, abs(n - m) + 48))
        let centers = (0...n).map { ($0 * m + n / 2) / n }
        let lower = (0...n).map { max(0, centers[max(0, $0 - 1)] - band) }
        let upper = centers.map { min(m, $0 + band) }
        var offsets = [Int]()
        var count = 1 // index zero is an immutable unreachable sentinel
        for row in 0...n {
            offsets.append(count)
            count += upper[row] - lower[row] + 1
        }
        let negInf = -1e9
        var dp = [Double](repeating: negInf, count: count)
        var bt = [Move](repeating: .none, count: count)

        let gapPenalty = -0.34
        let splitBonusPenalty = -0.06 // Slight preference for 1:1 unless 1:2 / 2:1 genuinely improves fit

        @inline(__always)
        func idx(_ i: Int, _ j: Int) -> Int {
            guard j >= lower[i], j <= upper[i] else { return 0 }
            return offsets[i] + j - lower[i]
        }

        dp[idx(0, 0)] = 0.0
        for i in 1...n where lower[i] == 0 {
            dp[idx(i, 0)] = Double(i) * gapPenalty
            bt[idx(i, 0)] = .gapAnchor
        }
        for j in 1...min(m, band) {
            dp[idx(0, j)] = Double(j) * gapPenalty
            bt[idx(0, j)] = .gapSecondary
        }

        for i in 1...n {
            if Task.isCancelled { return [] }
            let jMin = max(1, lower[i])
            let jMax = upper[i]
            guard jMin <= jMax else { continue }

            for j in jMin...jMax {
                var bestScore = negInf
                var bestMove: Move = .none

                // 1. Gap in secondary (anchor unmatched)
                let sGapA = dp[idx(i - 1, j)] + gapPenalty
                if sGapA > bestScore {
                    bestScore = sGapA
                    bestMove = .gapAnchor
                }

                // 2. Gap in anchor (secondary extra)
                let sGapB = dp[idx(i, j - 1)] + gapPenalty
                if sGapB > bestScore {
                    bestScore = sGapB
                    bestMove = .gapSecondary
                }

                // 3. 1-to-1 match
                let prev11 = dp[idx(i - 1, j - 1)]
                if prev11 > negInf * 0.5 {
                    let sim11 = pairScore(a: prepA[i - 1], b: prepB[j - 1], mode: mode)
                    let cand = prev11 + sim11
                    if cand > bestScore {
                        bestScore = cand
                        bestMove = .match1to1
                    }
                }

                // 4. 1-to-2 split (1 anchor cue matched to 2 consecutive secondary cues)
                if j >= 2 {
                    let prev12 = dp[idx(i - 1, j - 2)]
                    if prev12 > negInf * 0.5 {
                        let aCue = prepA[i - 1]
                        let b1 = prepB[j - 2]
                        let b2 = prepB[j - 1]
                        if b2.startMs - b1.endMs <= 2500
                            && canGroupSplit(single: aCue, part1: b1, part2: b2, mode: mode)
                        {
                            let mergedB = mergePrepared(b1, b2)
                            let sim12 = pairScore(a: aCue, b: mergedB, mode: mode)
                            // Reward covering 2 cues together so a true split beats 1:1 + gap
                            let cand = prev12 + (sim12 * 1.45) + splitBonusPenalty
                            if sim12 > 0.25 && cand > bestScore {
                                bestScore = cand
                                bestMove = .split1to2
                            }
                        }
                    }
                }

                // 5. 2-to-1 merge (2 consecutive anchor cues matched to 1 secondary cue)
                if i >= 2 {
                    let prev21 = dp[idx(i - 2, j - 1)]
                    if prev21 > negInf * 0.5 {
                        let a1 = prepA[i - 2]
                        let a2 = prepA[i - 1]
                        let bCue = prepB[j - 1]
                        if a2.startMs - a1.endMs <= 2500
                            && canGroupSplit(single: bCue, part1: a1, part2: a2, mode: mode)
                        {
                            let mergedA = mergePrepared(a1, a2)
                            let sim21 = pairScore(a: mergedA, b: bCue, mode: mode)
                            let cand = prev21 + (sim21 * 1.45) + splitBonusPenalty
                            if sim21 > 0.25 && cand > bestScore {
                                bestScore = cand
                                bestMove = .merge2to1
                            }
                        }
                    }
                }

                dp[idx(i, j)] = bestScore
                bt[idx(i, j)] = bestMove
            }
        }

        // Backtrack from (n, m)
        var groups: [PairwiseGroup] = []
        var i = n
        var j = m
        while i > 0 || j > 0 {
            let move = bt[idx(i, j)]
            switch move {
            case .match1to1:
                groups.append(PairwiseGroup(anchorIndices: [i - 1], secondaryIndices: [j - 1]))
                i -= 1
                j -= 1
            case .split1to2:
                groups.append(PairwiseGroup(anchorIndices: [i - 1], secondaryIndices: [j - 2, j - 1]))
                i -= 1
                j -= 2
            case .merge2to1:
                groups.append(PairwiseGroup(anchorIndices: [i - 2, i - 1], secondaryIndices: [j - 1]))
                i -= 2
                j -= 1
            case .gapAnchor:
                groups.append(PairwiseGroup(anchorIndices: [i - 1], secondaryIndices: []))
                i -= 1
            case .gapSecondary:
                groups.append(PairwiseGroup(anchorIndices: [], secondaryIndices: [j - 1]))
                j -= 1
            case .none:
                if i > 0 {
                    groups.append(PairwiseGroup(anchorIndices: [i - 1], secondaryIndices: []))
                    i -= 1
                } else {
                    groups.append(PairwiseGroup(anchorIndices: [], secondaryIndices: [j - 1]))
                    j -= 1
                }
            }
        }
        groups.reverse()
        return groups
    }

    private static func mergePrepared(_ first: PreparedCue, _ second: PreparedCue) -> PreparedCue {
        let joinedText = first.text + "\n" + second.text
        let norm = [first.norm, second.norm].filter { !$0.isEmpty }.joined(separator: " ")
        return PreparedCue(
            startMs: min(first.startMs, second.startMs),
            endMs: max(first.endMs, second.endMs),
            text: joinedText,
            norm: norm,
            tokens: first.tokens.union(second.tokens)
        )
    }

    /// Ensures a 1-to-2 split or 2-to-1 merge only triggers when BOTH halves genuinely belong to `single`
    /// (preventing a trailing missing cue in a secondary track from being falsely swallowed into the prior cue).
    private static func canGroupSplit(
        single: PreparedCue,
        part1: PreparedCue,
        part2: PreparedCue,
        mode: SubCompareAlignmentMode
    ) -> Bool {
        guard !single.drawing, !part1.drawing, !part2.drawing else { return false }
        let merged = mergePrepared(part1, part2)
        let textMerged = dialogueSimilarity(aNorm: single.norm, aTokens: single.tokens, bNorm: merged.norm, bTokens: merged.tokens)
        let text1 = dialogueSimilarity(aNorm: single.norm, aTokens: single.tokens, bNorm: part1.norm, bTokens: part1.tokens)
        let text2 = dialogueSimilarity(aNorm: single.norm, aTokens: single.tokens, bNorm: part2.norm, bTokens: part2.tokens)

        if mode == .dialogueOnly {
            return textMerged > max(text1, text2) + 0.08 && text1 >= 0.12 && text2 >= 0.12
        }

        // In strictTime / autoHybrid, BOTH halves must overlap (or sit within 350 ms of) `single`
        let overlap1 = min(single.endMs, part1.endMs) - max(single.startMs, part1.startMs)
        let overlap2 = min(single.endMs, part2.endMs) - max(single.startMs, part2.startMs)
        let bothNearInTime = overlap1 > -350 && overlap2 > -350
        guard bothNearInTime else { return false }

        if mode == .strictTime {
            return overlap1 > 0 && overlap2 > 0
        }

        let bothOverlap = overlap1 > 0 && overlap2 > 0
        let dialogueImproved = textMerged > max(text1, text2) + 0.04
        return bothOverlap || dialogueImproved
    }

    /// Pairwise alignment reward in `[-1.0, +1.0]` combining timestamp overlap and dialogue similarity.
    private static func pairScore(a: PreparedCue, b: PreparedCue, mode: SubCompareAlignmentMode) -> Double {
        let timeSim = temporalSimilarity(aStart: a.startMs, aEnd: a.endMs, bStart: b.startMs, bEnd: b.endMs)
        if a.drawing || b.drawing {
            return a.drawing && b.drawing && timeSim > 0.05 ? timeSim : -.infinity
        }
        let textSim = dialogueSimilarity(aNorm: a.norm, aTokens: a.tokens, bNorm: b.norm, bTokens: b.tokens)

        switch mode {
        case .strictTime:
            // Rely strictly on temporal overlap/proximity
            guard timeSim > 0.05 else { return -1.2 }
            return (timeSim * 1.4) - 0.35

        case .dialogueOnly:
            // Pure dialogue similarity regardless of timestamp drift/cuts
            guard textSim >= 0.22 else { return -0.9 }
            return (textSim * 1.45) - 0.35

        case .autoHybrid:
            // Combined score that gracefully adapts when timing drifts OR when translations paraphrase
            let midDiffMs = abs(((a.startMs + a.endMs) / 2) - ((b.startMs + b.endMs) / 2))
            let driftGate = midDiffMs <= 20_000 ? 1.0 : (midDiffMs <= 90_000 ? 0.80 : 0.45)
            let blended = (0.52 * timeSim) + (0.48 * textSim)
            let textDominant = textSim >= 0.55 ? (textSim * 0.92 * driftGate) : 0.0
            let timeDominant = timeSim >= 0.45 ? (timeSim * 0.85) : 0.0
            let combined = max(blended, textDominant, timeDominant)

            if combined < 0.14 {
                return -1.0
            }
            return (combined * 1.45) - 0.35
        }
    }

    public static func temporalSimilarity(aStart: Int, aEnd: Int, bStart: Int, bEnd: Int) -> Double {
        let overlap = max(0, min(aEnd, bEnd) - max(aStart, bStart))
        let union = max(1, max(aEnd, bEnd) - min(aStart, bStart))
        let iou = Double(overlap) / Double(union)
        if iou > 0 {
            return min(1.0, 0.35 + (0.65 * iou))
        }
        let gap = max(0, max(aStart - bEnd, bStart - aEnd))
        if gap > 2500 { return 0.0 }
        return max(0.0, 0.35 * (1.0 - (Double(gap) / 2500.0)))
    }

    public static func normalizeDialogue(_ text: String) -> String {
        let lowered = SubCompareWordDiff.normalized(text).lowercased()
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‘", with: "'")
            .replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "—", with: " ")
            .replacingOccurrences(of: "–", with: " ")
        let filtered = lowered.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) || scalar == "'" || scalar == " " {
                return Character(scalar)
            }
            return " "
        }
        return String(filtered)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    public static func wordTokens(_ normalized: String) -> Set<String> {
        Set(normalized.split(separator: " ").map(String.init))
    }

    public static func dialogueSimilarity(
        aNorm: String,
        aTokens: Set<String>,
        bNorm: String,
        bTokens: Set<String>
    ) -> Double {
        if aNorm.isEmpty && bNorm.isEmpty { return 1.0 }
        if aNorm.isEmpty || bNorm.isEmpty { return 0.0 }
        if aNorm == bNorm { return 1.0 }

        let unionCount = aTokens.union(bTokens).count
        let jaccard = unionCount > 0 ? Double(aTokens.intersection(bTokens).count) / Double(unionCount) : 0.0

        // Fast Levenshtein character similarity for short/medium lines (catches punctuation/spelling diffs)
        let charSim: Double
        if max(aNorm.count, bNorm.count) <= 180 {
            charSim = normalizedLevenshteinSimilarity(aNorm, bNorm)
        } else {
            charSim = jaccard
        }
        return max(jaccard, (0.45 * jaccard) + (0.55 * charSim))
    }

    private static func normalizedLevenshteinSimilarity(_ a: String, _ b: String) -> Double {
        let s = Array(a)
        let t = Array(b)
        let n = s.count
        let m = t.count
        if n == 0 && m == 0 { return 1.0 }
        let maxLen = max(n, m)
        if abs(n - m) > Int(Double(maxLen) * 0.75) + 4 {
            return 0.0
        }
        var prev = Array(0...m)
        var curr = [Int](repeating: 0, count: m + 1)
        for i in 1...n {
            curr[0] = i
            for j in 1...m {
                let cost = s[i - 1] == t[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return max(0.0, 1.0 - (Double(prev[m]) / Double(maxLen)))
    }

    private static func makeCell(
        track: SubCompareTrack,
        cueArrayIndices: [Int]
    ) -> SubCompareTrackCell {
        let cues = cueArrayIndices.map { track.cues[$0] }
        let firstRange = track.adjustedRange(for: cues[0])
        let lastRange = track.adjustedRange(for: cues[cues.count - 1])
        let joinedText = cues.map(\.text).joined(separator: "\n")
        var cell = SubCompareTrackCell(
            trackID: track.id,
            slotIndex: track.slotIndex,
            cueIndices: cues.map(\.index),
            startMs: firstRange.startMs,
            endMs: max(firstRange.endMs, lastRange.endMs),
            text: joinedText,
            isItalic: cues.contains(where: \.isItalic),
            isTopZone: cues.contains(where: \.isTopZone)
        )
        cell.confidence = cues.compactMap(\.confidence).min()
        return cell
    }

    public static func updateDiff(
        _ row: inout SubCompareRow, anchorSlot: Int, trackCount: Int, ignorePunctuationAndCasingNoise: Bool
    ) {
        let diffs = SubCompareWordDiff.compare(row.cells.mapValues(\.text), anchorSlot: anchorSlot,
                                              ignorePunctuationAndCasingNoise: ignorePunctuationAndCasingNoise)
        for (slot, segments) in diffs { row.cells[slot]?.wordDiff = segments }
        row.status = classifyRowStatus(cells: row.cells, loadedTrackCount: trackCount,
                                       ignorePunctuationAndCasingNoise: ignorePunctuationAndCasingNoise)
        row.ignorePunctuationAndCasingNoise = ignorePunctuationAndCasingNoise
    }

    private static func classifyRowStatus(
        cells: [Int: SubCompareTrackCell],
        loadedTrackCount: Int, ignorePunctuationAndCasingNoise: Bool
    ) -> SubCompareRowStatus {
        if cells.count < loadedTrackCount {
            return .missingInTrack
        }
        let ordered = cells.values.sorted { $0.slotIndex < $1.slotIndex }
        guard ordered.count >= 2 else { return .identical }

        // A 1:2 alignment joins split cues with a newline. Wrapping is not a wording change.
        let keys = ordered.map { cell in
            let text = SubCompareWordDiff.normalized(cell.text)
            return ignorePunctuationAndCasingNoise ? SubCompareWordDiff.noiseKey(text)
                : text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        if Set(keys).count == 1 { return .identical }
        let norms = ignorePunctuationAndCasingNoise ? keys : ordered.map { normalizeDialogue($0.text) }
        if Set(norms).count == 1 { return .minorDiff }
        let tokens = norms.map(wordTokens)
        var minSim = 1.0
        for i in 0..<ordered.count {
            for j in (i + 1)..<ordered.count {
                let sim = dialogueSimilarity(aNorm: norms[i], aTokens: tokens[i], bNorm: norms[j], bTokens: tokens[j])
                minSim = min(minSim, sim)
            }
        }
        return minSim >= 0.80 ? .minorDiff : .majorDiff
    }
}

/// Restrict the existing reference aligner to the local time window. This also
/// handles CC loaded before any tracks and clears unmatched lines on replacement.
public enum SubCompareReference {
    public static func align(_ rows: [SubCompareRow], cues: [SubCompareCue]) -> [SubCompareRow] {
        let ordered = cues.sorted { $0.startMs < $1.startMs }
        let tolerance = 350
        var output = rows
        var first = 0
        for i in rows.indices.sorted(by: { rows[$0].masterStartMs < rows[$1].masterStartMs }) {
            var row = rows[i]
            row.originalCC = ""
            row.romaji = ""
            row.aiTranslation = ""
            row.speakerLabel = ""
            row.reconciliationTooltip = ""
            let start = SubtitleTime.clamp(row.masterStartMs)
            let end = max(start + 1, SubtitleTime.clamp(row.masterEndMs))
            while first < ordered.count, ordered[first].endMs <= start - tolerance { first += 1 }
            var nearby: [SubCompareCue] = []
            for cue in ordered[first...] {
                if cue.startMs >= end + tolerance { break }
                if cue.endMs > start - tolerance { nearby.append(cue) }
            }
            let overlapping = nearby.filter {
                min(end, $0.endMs) > max(start, $0.startMs)
                    || abs(($0.startMs + $0.endMs) / 2 - (start + end) / 2) <= tolerance
            }
            let matches = overlapping.isEmpty ? Array(nearby.prefix(1)) : overlapping
            row.referenceConfidence = matches.compactMap(\.confidence).min()
            let references = matches.map { cue in
                cue.reference ?? CachedEnrichedSTTSegment(id: cue.id, startMs: cue.startMs, endMs: cue.endMs,
                                                          language: "jpn", text: cue.text)
            }
            output[i] = OriginalCCReferenceHelper.alignReferenceLayers(rows: [row], enrichedSegments: references,
                                                                        toleranceMs: tolerance)[0]
        }
        return output
    }
}
