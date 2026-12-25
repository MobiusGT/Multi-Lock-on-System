import Foundation

// MARK: - 12-21b Intelligent Cue Splitting Engine (ASS-Tag Safe, JP/Latin Clause-Aware, Scene-Cut Snapping, Lock-Aware)

/// Input cue handed to `IntelligentCueSplitEngine`.
public struct IntelligentCueSplitInput: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var locks: CueLockFlags
    public var isTopZone: Bool
    public var speakerLabel: String?

    public init(
        id: UUID = UUID(),
        startMs: Int,
        endMs: Int,
        text: String,
        locks: CueLockFlags = [],
        isTopZone: Bool = false,
        speakerLabel: String? = nil
    ) {
        self.id = id
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
        self.locks = locks
        self.isTopZone = isTopZone
        self.speakerLabel = speakerLabel
    }
}

/// Configurable thresholds for `IntelligentCueSplitEngine.preview(...)`.
public struct IntelligentCueSplitOptions: Equatable, Sendable {
    /// Minimum allowed duration for either resulting half (prevents sub-500 ms slivers).
    public var minPartDurationMs: Int
    /// Maximum distance from the proportional split timestamp within which a scene cut is snapped to.
    public var sceneCutSnapToleranceMs: Int
    /// Optional lead-in / frame-boundary gap subtracted from `firstHalf.endMs` when snapping to a scene cut.
    public var sceneCutLeadInMs: Int
    /// Optional minimum gap between `firstHalf.endMs` and `secondHalf.startMs`.
    public var minimumGapBetweenHalvesMs: Int

    public init(
        minPartDurationMs: Int = 500,
        sceneCutSnapToleranceMs: Int = 750,
        sceneCutLeadInMs: Int = 0,
        minimumGapBetweenHalvesMs: Int = 0
    ) {
        self.minPartDurationMs = max(100, minPartDurationMs)
        self.sceneCutSnapToleranceMs = max(0, sceneCutSnapToleranceMs)
        self.sceneCutLeadInMs = max(0, sceneCutLeadInMs)
        self.minimumGapBetweenHalvesMs = max(0, minimumGapBetweenHalvesMs)
    }
}

/// One resulting half of a proposed cue split.
public struct SplitCueHalf: Equatable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var text: String

    public var durationMs: Int { max(0, endMs - startMs) }

    public init(startMs: Int, endMs: Int, text: String) {
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.text = text
    }
}

/// Structured Before → After preview returned by `IntelligentCueSplitEngine`.
public struct CueSplitPreview: Equatable, Sendable {
    public var originalCue: IntelligentCueSplitInput
    public var firstHalf: SplitCueHalf?
    public var secondHalf: SplitCueHalf?
    public var snappedToSceneCutMs: Int?
    public var blockedByLock: Bool
    public var blockReason: String?

    public var canApply: Bool {
        !blockedByLock && firstHalf != nil && secondHalf != nil
    }

    public init(
        originalCue: IntelligentCueSplitInput,
        firstHalf: SplitCueHalf?,
        secondHalf: SplitCueHalf?,
        snappedToSceneCutMs: Int? = nil,
        blockedByLock: Bool = false,
        blockReason: String? = nil
    ) {
        self.originalCue = originalCue
        self.firstHalf = firstHalf
        self.secondHalf = secondHalf
        self.snappedToSceneCutMs = snappedToSceneCutMs
        self.blockedByLock = blockedByLock
        self.blockReason = blockReason
    }
}

/// Pure-Swift, strictly opt-in intelligent cue splitter.
///
/// Uses `ASSTextLexer` so `{...}` override blocks and `\N`/`\h` escapes are never broken mid-tag,
/// copies leading persistent style/position tags onto both halves when appropriate, splits at
/// Latin or Japanese sentence/clause boundaries, optionally snaps the split timestamp to a nearby
/// `VisualScanner` scene cut without creating overlaps or sub-`minPartDurationMs` slivers, and
/// refuses to split any cue with `.text`, `.startTime`, or `.endTime` locked.
public enum IntelligentCueSplitEngine: Sendable {
    public static func preview(
        cue: IntelligentCueSplitInput,
        sceneCutsMs: [Int] = [],
        options: IntelligentCueSplitOptions = IntelligentCueSplitOptions()
    ) -> CueSplitPreview {
        // 1. Respect independent cue locks strictly.
        if !cue.locks.isDisjoint(with: .all) {
            let lockedParts = lockedFieldSummary(cue.locks)
            return CueSplitPreview(
                originalCue: cue,
                firstHalf: nil,
                secondHalf: nil,
                snappedToSceneCutMs: nil,
                blockedByLock: true,
                blockReason: "Unlock \(lockedParts) before splitting this cue."
            )
        }

        // 2. Enforce minimum part duration so splitting never creates sub-500 ms slivers or overlaps.
        let totalDuration = cue.endMs - cue.startMs
        let requiredDuration = options.minPartDurationMs * 2 + options.minimumGapBetweenHalvesMs
        guard totalDuration >= requiredDuration else {
            return CueSplitPreview(
                originalCue: cue,
                firstHalf: nil,
                secondHalf: nil,
                snappedToSceneCutMs: nil,
                blockedByLock: false,
                blockReason: "Cue duration (\(totalDuration) ms) is too short to split into two \(options.minPartDurationMs) ms+ halves."
            )
        }

        // 3. Split text safely across ASS override blocks & Latin/Japanese clause boundaries.
        guard let textSplit = splitText(cue.text) else {
            return CueSplitPreview(
                originalCue: cue,
                firstHalf: nil,
                secondHalf: nil,
                snappedToSceneCutMs: nil,
                blockedByLock: false,
                blockReason: "Cue text has too few visible characters to split cleanly."
            )
        }

        // 4. Compute proportional character-weighted timing and optionally snap to a nearby scene cut.
        let totalVisible = max(1, textSplit.firstVisibleCount + textSplit.secondVisibleCount)
        let ratio = min(0.85, max(0.15, Double(textSplit.firstVisibleCount) / Double(totalVisible)))
        let proportionalMs = cue.startMs + Int((Double(totalDuration) * ratio).rounded())

        let gapMs = options.minimumGapBetweenHalvesMs
        let minSecondStart = cue.startMs + options.minPartDurationMs + gapMs
        let maxSecondStart = cue.endMs - options.minPartDurationMs

        let snappedCut = nearestValidSceneCut(
            in: sceneCutsMs,
            near: proportionalMs,
            cueStartMs: cue.startMs,
            cueEndMs: cue.endMs,
            options: options
        )

        let firstEndMs: Int
        let secondStartMs: Int
        if let cutMs = snappedCut {
            let effectiveGap = max(gapMs, options.sceneCutLeadInMs)
            secondStartMs = min(maxSecondStart, max(minSecondStart, cutMs))
            let candidateEnd = secondStartMs - effectiveGap
            firstEndMs = min(secondStartMs, max(cue.startMs + options.minPartDurationMs, candidateEnd))
        } else {
            secondStartMs = min(maxSecondStart, max(minSecondStart, proportionalMs))
            firstEndMs = max(cue.startMs + options.minPartDurationMs, secondStartMs - gapMs)
        }

        let first = SplitCueHalf(startMs: cue.startMs, endMs: firstEndMs, text: textSplit.firstText)
        let second = SplitCueHalf(startMs: secondStartMs, endMs: cue.endMs, text: textSplit.secondText)

        return CueSplitPreview(
            originalCue: cue,
            firstHalf: first,
            secondHalf: second,
            snappedToSceneCutMs: snappedCut,
            blockedByLock: false,
            blockReason: nil
        )
    }

    // MARK: - Scene-Cut Boundary Selection

    private static func nearestValidSceneCut(
        in sceneCutsMs: [Int],
        near targetMs: Int,
        cueStartMs: Int,
        cueEndMs: Int,
        options: IntelligentCueSplitOptions
    ) -> Int? {
        guard !sceneCutsMs.isEmpty else { return nil }
        let effectiveGap = max(options.minimumGapBetweenHalvesMs, options.sceneCutLeadInMs)
        let minCut = cueStartMs + options.minPartDurationMs + effectiveGap
        let maxCut = cueEndMs - options.minPartDurationMs
        guard minCut <= maxCut else { return nil }

        var bestCut: Int?
        var bestDistance = Int.max
        for cut in sceneCutsMs {
            guard cut >= minCut, cut <= maxCut else { continue }
            let distance = abs(cut - targetMs)
            guard distance <= options.sceneCutSnapToleranceMs else { continue }
            if distance < bestDistance || (distance == bestDistance && cut < (bestCut ?? .max)) {
                bestDistance = distance
                bestCut = cut
            }
        }
        return bestCut
    }

    // MARK: - ASS-Tag & Clause-Safe Text Splitting

    private struct TextSplitResult {
        let firstText: String
        let secondText: String
        let firstVisibleCount: Int
        let secondVisibleCount: Int
    }

    private struct Atom {
        enum Kind {
            case overrideBlock(String)
            case lineBreak(String)
            case escape(raw: String, visible: Character)
            case char(Character)
        }

        let kind: Kind

        var raw: String {
            switch kind {
            case .overrideBlock(let s), .lineBreak(let s): s
            case .escape(let raw, _): raw
            case .char(let c): String(c)
            }
        }

        var visibleCharacter: Character? {
            switch kind {
            case .overrideBlock: nil
            case .lineBreak: "\n"
            case .escape(_, let visible): visible
            case .char(let c): c
            }
        }

        var countsAsVisibleContent: Bool {
            switch kind {
            case .overrideBlock, .lineBreak: false
            case .escape(_, let visible): !visible.isWhitespace
            case .char(let c): !c.isWhitespace && !c.isNewline
            }
        }

        var isWhitespaceOrBreak: Bool {
            switch kind {
            case .overrideBlock: false
            case .lineBreak: true
            case .escape(_, let visible): visible.isWhitespace
            case .char(let c): c.isWhitespace || c.isNewline
            }
        }
    }

    private static let latinConjunctions: Set<String> = [
        "and", "but", "so", "because", "while", "though", "although", "when", "if", "or", "yet", "since", "unless"
    ]

    private static let japaneseSentenceEnders: Set<Character> = ["。", "！", "？"]
    private static let japaneseClosers: Set<Character> = ["」", "』", "）", ")", "”", "\""]
    private static let latinSentenceEnders: Set<Character> = [".", "!", "?", "…"]

    private static func tokenize(_ text: String) -> [Atom] {
        var atoms: [Atom] = []
        for segment in ASSTextLexer.segments(text) {
            switch segment.kind {
            case .overrideBlock:
                atoms.append(Atom(kind: .overrideBlock(segment.text)))
            case .escape:
                if segment.isLineBreak {
                    atoms.append(Atom(kind: .lineBreak(segment.text)))
                } else if segment.text == "\\h" {
                    atoms.append(Atom(kind: .escape(raw: segment.text, visible: " ")))
                } else {
                    let vis: Character = segment.text == "\\{" ? "{" : "}"
                    atoms.append(Atom(kind: .escape(raw: segment.text, visible: vis)))
                }
            case .text:
                for ch in segment.text {
                    if ch.isNewline {
                        atoms.append(Atom(kind: .lineBreak(String(ch))))
                    } else {
                        atoms.append(Atom(kind: .char(ch)))
                    }
                }
            }
        }
        return atoms
    }

    /// 19d: the two halves of a text that is split at a share of its time, `0...1`. Nil for a text that cannot be split.
    static func textHalves(of text: String, at share: Double) -> (first: String, second: String)? {
        // The moment that someone chose counts more than a comma far away from it.
        splitText(text, target: min(1, max(0, share)), balance: 160).map { ($0.firstText, $0.secondText) }
    }

    private static func splitText(_ text: String, target: Double = 0.5, balance: Double = 40) -> TextSplitResult? {
        let atoms = tokenize(text)
        guard !atoms.isEmpty else { return nil }

        // Collect leading persistent override blocks (e.g., {\an8}, {\i1}, {\pos(x,y)}) before first content.
        var leadingPrefixBlocks: [String] = []
        var firstContentAtomIndex = 0
        while firstContentAtomIndex < atoms.count {
            switch atoms[firstContentAtomIndex].kind {
            case .overrideBlock(let block):
                leadingPrefixBlocks.append(block)
                firstContentAtomIndex += 1
            default:
                break
            }
            if firstContentAtomIndex < atoms.count {
                if case .overrideBlock = atoms[firstContentAtomIndex].kind { continue }
            }
            break
        }

        // Compute prefix sums of non-whitespace visible characters so we can evaluate balance in O(1).
        var visiblePrefix = Array(repeating: 0, count: atoms.count + 1)
        for i in atoms.indices {
            visiblePrefix[i + 1] = visiblePrefix[i] + (atoms[i].countsAsVisibleContent ? 1 : 0)
        }
        let totalVisible = visiblePrefix[atoms.count]
        guard totalVisible >= 2 else { return nil }

        // Evaluate every candidate split boundary `splitIdx` in `1..<atoms.count` (never inside an override block,
        // and never splitting leading blocks away from the first half).
        var bestSplitIndex: Int?
        var bestScore = -Double.infinity

        for idx in max(1, firstContentAtomIndex + 1)..<atoms.count {
            let leftVisible = visiblePrefix[idx]
            let rightVisible = totalVisible - leftVisible
            guard leftVisible >= 1, rightVisible >= 1 else { continue }

            // Avoid splitting directly between adjacent override blocks.
            if case .overrideBlock = atoms[idx - 1].kind { continue }

            let ratio = Double(leftVisible) / Double(totalVisible)
            let balancePenalty = abs(ratio - target) * balance
            let tinySidePenalty: Double = (leftVisible < 2 || rightVisible < 2) ? 25.0 : 0.0

            guard let boundaryPriority = boundaryPriorityScore(atoms: atoms, splitIndex: idx) else {
                continue
            }

            let score = boundaryPriority - balancePenalty - tinySidePenalty
            if score > bestScore {
                bestScore = score
                bestSplitIndex = idx
            }
        }

        // Fallback for single unbroken token (e.g., pure Japanese without punctuation or single long word).
        if bestSplitIndex == nil {
            var fallbackIdx = firstContentAtomIndex + 1
            var bestDist = Int.max
            let wanted = Int(Double(totalVisible) * target)
            for idx in max(1, firstContentAtomIndex + 1)..<atoms.count {
                let leftVisible = visiblePrefix[idx]
                let rightVisible = totalVisible - leftVisible
                guard leftVisible >= 1, rightVisible >= 1 else { continue }
                if case .overrideBlock = atoms[idx - 1].kind { continue }
                let dist = abs(leftVisible - wanted)
                if dist < bestDist {
                    bestDist = dist
                    fallbackIdx = idx
                }
            }
            bestSplitIndex = fallbackIdx
        }

        guard let cut = bestSplitIndex else { return nil }

        var leftAtoms = Array(atoms[..<cut])
        var rightAtoms = Array(atoms[cut...])

        // Trim boundary whitespace / line breaks while preserving override blocks attached to each half.
        while let last = leftAtoms.last, last.isWhitespaceOrBreak {
            leftAtoms.removeLast()
        }
        while let first = rightAtoms.first, first.isWhitespaceOrBreak {
            rightAtoms.removeFirst()
        }

        // Move any trailing override block at the end of `leftAtoms` that opens a style (like {\i1})
        // to the start of `rightAtoms`, unless it's a closing tag like {\i0} or {\r}.
        while let last = leftAtoms.last, case .overrideBlock(let block) = last.kind,
              !isClosingOverrideBlock(block) {
            leftAtoms.removeLast()
            rightAtoms.insert(last, at: 0)
        }

        var firstRaw = leftAtoms.map(\.raw).joined()
        var secondRaw = rightAtoms.map(\.raw).joined()

        // Propagate leading persistent tags (position/alignment/style/font/italic) onto second half when absent.
        let persistentLeading = leadingPrefixBlocks.filter(shouldCopyLeadingOverrideBlock).joined()
        if !persistentLeading.isEmpty && !secondRaw.hasPrefix(persistentLeading) {
            secondRaw = persistentLeading + secondRaw
        }

        // If an inline {\i1} opened after the leading prefix in the first half without a matching {\i0},
        // close it on the first half and reopen it on the second half.
        if hasUnclosedInlineItalic(in: firstRaw) {
            firstRaw += "{\\i0}"
            if !secondRaw.hasPrefix("{\\i1}") && !persistentLeading.contains("\\i1") {
                secondRaw = "{\\i1}" + secondRaw
            }
        }

        let firstVis = leftAtoms.reduce(0) { $0 + ($1.countsAsVisibleContent ? 1 : 0) }
        let secondVis = rightAtoms.reduce(0) { $0 + ($1.countsAsVisibleContent ? 1 : 0) }
        guard firstVis > 0, secondVis > 0 else { return nil }

        return TextSplitResult(
            firstText: firstRaw,
            secondText: secondRaw,
            firstVisibleCount: firstVis,
            secondVisibleCount: secondVis
        )
    }

    /// Returns a priority score for splitting right before `atoms[splitIndex]`, or `nil` if not a valid break.
    private static func boundaryPriorityScore(atoms: [Atom], splitIndex: Int) -> Double? {
        let prev = atoms[splitIndex - 1]
        let curr = atoms[splitIndex]
        let prevVis = prev.visibleCharacter
        let currVis = curr.visibleCharacter

        // Look behind across whitespace/lineBreak to inspect the preceding punctuation character.
        let prevNonSpaceVis: Character? = {
            var j = splitIndex - 1
            while j >= 0 {
                if case .overrideBlock = atoms[j].kind { j -= 1; continue }
                if !atoms[j].isWhitespaceOrBreak { return atoms[j].visibleCharacter }
                j -= 1
            }
            return nil
        }()

        // Look ahead across whitespace/lineBreak/overrideBlocks to inspect the next visible character & word.
        let nextVisibleIdx: Int? = {
            var j = splitIndex
            while j < atoms.count {
                if case .overrideBlock = atoms[j].kind { j += 1; continue }
                if !atoms[j].isWhitespaceOrBreak { return j }
                j += 1
            }
            return nil
        }()
        let nextVis = nextVisibleIdx.flatMap { atoms[$0].visibleCharacter }

        // 1. Dual-speaker dialogue dash boundary (e.g. `\N- Hello` or ` - Hello`).
        if (prev.isWhitespaceOrBreak || curr.isWhitespaceOrBreak),
           let nIdx = nextVisibleIdx,
           isDialogueDashStart(atoms: atoms, at: nIdx) {
            return 100.0
        }

        // 2. Japanese sentence enders: split right AFTER `。`, `！`, `？` (or after closing `」` following them).
        if let p = prevVis, japaneseSentenceEnders.contains(p) {
            if let c = currVis, japaneseClosers.contains(c) {
                return nil // Keep closing quote with the first sentence.
            }
            return 95.0
        }
        if let p = prevVis, japaneseClosers.contains(p),
           let beforeClose = previousVisibleChar(atoms: atoms, before: splitIndex - 1),
           (japaneseSentenceEnders.contains(beforeClose) || nextVis == "「" || nextVis == "『" || curr.isWhitespaceOrBreak) {
            return 94.0
        }

        // 3. Explicit line break (`\N` or `\n`) — check if preceded by sentence end for extra priority.
        if case .lineBreak = curr.kind {
            if let p = prevNonSpaceVis,
               latinSentenceEnders.contains(p) || japaneseSentenceEnders.contains(p) || japaneseClosers.contains(p) {
                return 96.0
            }
            return 84.0
        }

        // 4. Latin sentence enders followed by whitespace (`Hello. World`, `"Really?" Yes.`).
        if curr.isWhitespaceOrBreak && !prev.isWhitespaceOrBreak {
            if let p = prevVis, latinSentenceEnders.contains(p) {
                return 92.0
            }
            if let p = prevVis, (p == "\"" || p == "”" || p == "'" || p == "’" || p == ")"),
               let beforeQuote = previousVisibleChar(atoms: atoms, before: splitIndex - 1),
               latinSentenceEnders.contains(beforeQuote) {
                return 92.0
            }
        }

        // 5. Japanese clause boundary: right after `、` or `「` start.
        if prevVis == "、" {
            return 76.0
        }
        if currVis == "「" || currVis == "『" {
            return 70.0
        }

        // 6. Latin clause boundaries: em-dash, semicolon, colon, comma, or conjunction before whitespace.
        if curr.isWhitespaceOrBreak && !prev.isWhitespaceOrBreak {
            if prevVis == "—" || prevVis == ";" || prevVis == ":" {
                return 78.0
            }
            if prevVis == "," {
                return 74.0
            }
            if let nIdx = nextVisibleIdx, let nextWord = extractWord(atoms: atoms, startingAt: nIdx),
               latinConjunctions.contains(nextWord.lowercased()) {
                return 72.0
            }
            // Regular Latin word space.
            return 52.0
        }

        // 7. CJK character boundary without spaces (low priority so punctuation/breaks always win).
        if let p = prevVis, let c = currVis, isCJK(p) && isCJK(c) {
            return 30.0
        }

        return nil
    }

    private static func previousVisibleChar(atoms: [Atom], before index: Int) -> Character? {
        var j = index - 1
        while j >= 0 {
            if let vis = atoms[j].visibleCharacter, !atoms[j].isWhitespaceOrBreak {
                return vis
            }
            j -= 1
        }
        return nil
    }

    private static func isDialogueDashStart(atoms: [Atom], at index: Int) -> Bool {
        guard index < atoms.count, let ch = atoms[index].visibleCharacter else { return false }
        guard ch == "-" || ch == "–" || ch == "—" else { return false }
        if index + 1 < atoms.count {
            return atoms[index + 1].isWhitespaceOrBreak || atoms[index + 1].countsAsVisibleContent
        }
        return false
    }

    private static func extractWord(atoms: [Atom], startingAt index: Int) -> String? {
        var word = ""
        var j = index
        while j < atoms.count {
            if case .overrideBlock = atoms[j].kind { j += 1; continue }
            guard let ch = atoms[j].visibleCharacter, ch.isLetter else { break }
            word.append(ch)
            j += 1
        }
        return word.isEmpty ? nil : word
    }

    private static func isCJK(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x3040...0x309F, // Hiragana
             0x30A0...0x30FF, // Katakana
             0x4E00...0x9FFF, // CJK Unified Ideographs
             0x3400...0x4DBF, // CJK Extension A
             0xFF00...0xFFEF: // Fullwidth forms
            return true
        default:
            return false
        }
    }

    private static func shouldCopyLeadingOverrideBlock(_ block: String) -> Bool {
        // Copy persistent positioning, alignment, style, font, color, or italic tags to both halves.
        let persistentTokens = ["\\an", "\\pos(", "\\fn", "\\fs", "\\c", "\\1c", "\\3c", "\\b1", "\\i1", "\\blur", "\\bord", "\\shad"]
        return persistentTokens.contains { block.contains($0) }
    }

    private static func isClosingOverrideBlock(_ block: String) -> Bool {
        block.contains("\\i0") || block.contains("\\b0") || block.contains("\\r")
    }

    private static func hasUnclosedInlineItalic(in text: String) -> Bool {
        var italicOpen = false
        for segment in ASSTextLexer.segments(text) where segment.kind == .overrideBlock {
            if segment.text.contains("\\i1") { italicOpen = true }
            if segment.text.contains("\\i0") || segment.text.contains("\\r") { italicOpen = false }
        }
        return italicOpen
    }

    private static func lockedFieldSummary(_ locks: CueLockFlags) -> String {
        var parts: [String] = []
        if locks.contains(.text) { parts.append("text") }
        if locks.contains(.startTime) && locks.contains(.endTime) {
            parts.append("timing")
        } else if locks.contains(.startTime) {
            parts.append("start time")
        } else if locks.contains(.endTime) {
            parts.append("end time")
        }
        return parts.joined(separator: " and ")
    }
}
