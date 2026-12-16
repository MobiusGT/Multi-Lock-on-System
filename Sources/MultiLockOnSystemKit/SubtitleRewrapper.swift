import Foundation

// MARK: - 12-13 Strictly Manual Smart Line-Break & CPS Rewrapper

/// One dialogue cue offered to `SubtitleRewrapper`. `text` may hold real newlines or ASS `\N`
/// breaks and inline `{...}` override blocks.
public struct SubtitleRewrapInput: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var isTopZone: Bool
    public var speaker: String
    public var isTypeset: Bool
    public var isNoise: Bool
    /// Dialogue that must stay exactly as is (e.g. dual-speaker cues). It still sits between its
    /// neighbors, so no merge proposal ever reaches across it.
    public var isLocked: Bool

    public init(
        id: UUID, startMs: Int, endMs: Int, text: String, isTopZone: Bool = false,
        speaker: String = "", isTypeset: Bool = false, isNoise: Bool = false, isLocked: Bool = false
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.isTopZone = isTopZone
        self.speaker = speaker
        self.isTypeset = isTypeset
        self.isNoise = isNoise
        self.isLocked = isLocked
    }
}

/// Why a cue was proposed. Raw values are the badge copy in the preview sheet.
public enum SubtitleRewrapReason: String, CaseIterable, Codable, Sendable, Identifiable {
    case tooLong = "> 42 chars"
    case tooManyLines = "> 2 lines"
    case unbalanced = "Unbalanced wrap"
    case mergeFlash = "Merge flash"

    public var id: String { rawValue }

    public var help: String {
        switch self {
        case .tooLong: "A line has more than 42 visible characters"
        case .tooManyLines: "The cue has more than two lines"
        case .unbalanced: "One line of a two-line cue is far longer than the other"
        case .mergeFlash: "A flash fragment under 500 ms joins its same-speaker neighbor"
        }
    }
}

/// Readability measurements for one cue (or the busiest fragment of a merge).
public struct SubtitleRewrapMetrics: Equatable, Sendable {
    public var maxLineLength: Int
    public var lineCount: Int
    public var charactersPerSecond: Double

    public init(maxLineLength: Int, lineCount: Int, charactersPerSecond: Double) {
        self.maxLineLength = maxLineLength
        self.lineCount = lineCount
        self.charactersPerSecond = charactersPerSecond
    }
}

/// A single proposed change. A merge lists two cue IDs; the first keeps the merged text.
public struct SubtitleRewrapProposal: Identifiable, Equatable, Sendable {
    public var cueIDs: [UUID]
    public var originalTexts: [String]
    public var proposedText: String
    public var reasons: [SubtitleRewrapReason]
    public var before: SubtitleRewrapMetrics
    public var after: SubtitleRewrapMetrics
    public var startMs: Int
    public var endMs: Int

    public var id: UUID { cueIDs[0] }
    public var isMerge: Bool { cueIDs.count > 1 }
    public var originalText: String { originalTexts.joined(separator: "\n") }
}

public struct SubtitleRewrapOptions: Equatable, Sendable {
    public var maxLineLength: Int
    public var maxLines: Int
    /// Opt-in. Off by default so a rewrap never changes the cue count unless asked.
    public var mergeShortSameZoneFragments: Bool
    public var flashDurationMs: Int
    public var flashGapMs: Int
    public var mergeMaxCPS: Double

    public init(
        maxLineLength: Int = 42, maxLines: Int = 2, mergeShortSameZoneFragments: Bool = false,
        flashDurationMs: Int = 500, flashGapMs: Int = 120, mergeMaxCPS: Double = 22
    ) {
        self.maxLineLength = max(8, maxLineLength)
        self.maxLines = max(1, maxLines)
        self.mergeShortSameZoneFragments = mergeShortSameZoneFragments
        self.flashDurationMs = max(0, flashDurationMs)
        self.flashGapMs = max(0, flashGapMs)
        self.mergeMaxCPS = mergeMaxCPS
    }
}

/// Proposes line-break-only fixes using `FansubAutoTimingEngine`'s bottom-heavy syntactic split.
///
/// Never runs on its own: callers invoke it only from the explicit **Smart Rewrap…** action and
/// commit only what the user checks. Words are never added, dropped or reordered, override
/// blocks stay attached to their words and do not count toward visible width, and signs,
/// noise, positioned/moving/drawing events and dash dialogue are skipped.
public enum SubtitleRewrapper {
    public static func propose(
        _ cues: [SubtitleRewrapInput], options: SubtitleRewrapOptions = SubtitleRewrapOptions()
    ) -> [SubtitleRewrapProposal] {
        (try? build(cues, options: options, checkCancellation: false)) ?? []
    }

    @concurrent
    public static func proposals(
        _ cues: [SubtitleRewrapInput], options: SubtitleRewrapOptions = SubtitleRewrapOptions()
    ) async throws -> [SubtitleRewrapProposal] {
        try build(cues, options: options, checkCancellation: true)
    }

    /// True for cues the rewrapper must never touch.
    public static func isSkipped(_ cue: SubtitleRewrapInput) -> Bool {
        if cue.isNoise || cue.isTypeset || cue.isLocked { return true }
        let text = cue.text
        if text.contains("\\pos(") || text.contains("\\move(") || text.contains("\\org(") { return true }
        if text.contains(/\{[^{}]*\\[pP]\s*[1-9]/) { return true }
        return false
    }

    /// Visible text with override blocks removed, `\N` / `\n` as newlines and `\h` as a space.
    public static func visibleText(_ text: String) -> String {
        guard text.contains("{") || text.contains("\\") else { return text }
        return text.replacing(/\{[^{}]*\}/, with: "")
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")
    }

    /// Metrics for arbitrary subtitle text over a duration.
    public static func metrics(for text: String, durationMs: Int) -> SubtitleRewrapMetrics {
        Layout(text).metrics(durationMs: durationMs)
    }

    // MARK: Engine

    private static func build(
        _ cues: [SubtitleRewrapInput], options: SubtitleRewrapOptions, checkCancellation: Bool
    ) throws -> [SubtitleRewrapProposal] {
        let dialogue = cues.filter { !$0.isNoise && !$0.isTypeset }
            .sorted { $0.startMs == $1.startMs ? $0.endMs < $1.endMs : $0.startMs < $1.startMs }
        var layouts: [UUID: Layout] = [:]
        for cue in dialogue where !isSkipped(cue) {
            if checkCancellation { try Task.checkCancellation() }
            let layout = Layout(cue.text)
            if layout.isRewrappable { layouts[cue.id] = layout }
        }

        var proposals: [SubtitleRewrapProposal] = []
        var consumed = Set<UUID>()
        if options.mergeShortSameZoneFragments {
            var index = 0
            while index + 1 < dialogue.count {
                if checkCancellation { try Task.checkCancellation() }
                let first = dialogue[index]
                let second = dialogue[index + 1]
                if let a = layouts[first.id], let b = layouts[second.id],
                   let merge = mergeProposal(first, a, second, b, options: options) {
                    proposals.append(merge)
                    consumed.insert(first.id)
                    consumed.insert(second.id)
                    index += 2
                } else {
                    index += 1
                }
            }
        }

        for cue in dialogue where !consumed.contains(cue.id) {
            if checkCancellation { try Task.checkCancellation() }
            guard let layout = layouts[cue.id], let proposal = wrapProposal(cue, layout, options: options) else { continue }
            proposals.append(proposal)
        }
        return proposals.sorted { $0.startMs == $1.startMs ? $0.endMs < $1.endMs : $0.startMs < $1.startMs }
    }

    private static func wrapProposal(
        _ cue: SubtitleRewrapInput, _ layout: Layout, options: SubtitleRewrapOptions
    ) -> SubtitleRewrapProposal? {
        let duration = cue.endMs - cue.startMs
        let reasons = layout.reasons(options: options)
        guard !reasons.isEmpty else { return nil }
        let proposed = layout.rewrapped(options: options)
        guard proposed.words.map(\.visible) == layout.words.map(\.visible),
              proposed.badness(options: options) < layout.badness(options: options)
        else { return nil }
        let text = proposed.render()
        guard text != cue.text else { return nil }
        return SubtitleRewrapProposal(
            cueIDs: [cue.id], originalTexts: [cue.text], proposedText: text, reasons: reasons,
            before: layout.metrics(durationMs: duration), after: proposed.metrics(durationMs: duration),
            startMs: cue.startMs, endMs: cue.endMs
        )
    }

    private static func mergeProposal(
        _ first: SubtitleRewrapInput, _ a: Layout,
        _ second: SubtitleRewrapInput, _ b: Layout,
        options: SubtitleRewrapOptions
    ) -> SubtitleRewrapProposal? {
        let gap = second.startMs - first.endMs
        let firstDuration = first.endMs - first.startMs
        let secondDuration = second.endMs - second.startMs
        guard first.isTopZone == second.isTopZone,
              normalizedSpeaker(first.speaker) == normalizedSpeaker(second.speaker),
              (0...options.flashGapMs).contains(gap),
              firstDuration < options.flashDurationMs || secondDuration < options.flashDurationMs
        else { return nil }
        let combined = Layout(joining: a, b).rewrapped(options: options)
        let endMs = max(first.endMs, second.endMs)
        let after = combined.metrics(durationMs: endMs - first.startMs)
        guard after.lineCount <= options.maxLines, after.maxLineLength <= options.maxLineLength,
              after.charactersPerSecond <= options.mergeMaxCPS
        else { return nil }
        let firstMetrics = a.metrics(durationMs: firstDuration)
        let secondMetrics = b.metrics(durationMs: secondDuration)
        let before = SubtitleRewrapMetrics(
            maxLineLength: max(firstMetrics.maxLineLength, secondMetrics.maxLineLength),
            lineCount: firstMetrics.lineCount + secondMetrics.lineCount,
            charactersPerSecond: max(firstMetrics.charactersPerSecond, secondMetrics.charactersPerSecond)
        )
        var reasons: [SubtitleRewrapReason] = [.mergeFlash]
        for reason in a.reasons(options: options) + b.reasons(options: options) where !reasons.contains(reason) {
            reasons.append(reason)
        }
        return SubtitleRewrapProposal(
            cueIDs: [first.id, second.id], originalTexts: [first.text, second.text],
            proposedText: combined.render(), reasons: reasons, before: before, after: after,
            startMs: first.startMs, endMs: endMs
        )
    }

    private static func normalizedSpeaker(_ speaker: String) -> String {
        speaker.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

// MARK: - Layout

/// A cue split into words (raw text with attached override blocks + visible text) and lines.
private struct Layout {
    struct Word: Equatable {
        var raw: String
        var visible: String
    }

    var words: [Word]
    /// Word index ranges, one per rendered line.
    var lines: [Range<Int>]
    var usesASSBreaks: Bool
    /// False when a dash line, empty text or a tag-only event makes reflow unsafe.
    var isRewrappable: Bool

    init(_ text: String) {
        usesASSBreaks = text.contains("\\N") || text.contains("\\n")
        var lineWords: [[Word]] = [[]]
        var raw = ""
        var visible = ""
        var inBlock = false
        let chars = Array(text)
        var i = 0
        func flush() {
            if !raw.isEmpty { lineWords[lineWords.count - 1].append(Word(raw: raw, visible: visible)) }
            raw = ""
            visible = ""
        }
        while i < chars.count {
            let c = chars[i]
            if inBlock {
                raw.append(c)
                if c == "}" { inBlock = false }
                i += 1
                continue
            }
            if c == "{" {
                inBlock = true
                raw.append(c)
            } else if c == "\\", i + 1 < chars.count, chars[i + 1] == "N" || chars[i + 1] == "n" {
                flush()
                lineWords.append([])
                i += 2
                continue
            } else if c == "\\", i + 1 < chars.count, chars[i + 1] == "h" {
                raw += "\\h"
                visible.append(" ")
                i += 2
                continue
            } else if c.isNewline {
                flush()
                lineWords.append([])
            } else if c.isWhitespace {
                flush()
            } else {
                raw.append(c)
                visible.append(c)
            }
            i += 1
        }
        flush()

        // Tag-only tokens ride on the previous word (or the next one at the very start).
        var flat: [Word] = []
        var ranges: [Range<Int>] = []
        var leading: [String] = []
        for line in lineWords {
            let start = flat.count
            for word in line {
                if word.visible.isEmpty {
                    if flat.isEmpty { leading.append(word.raw) } else { flat[flat.count - 1].raw += " " + word.raw }
                    continue
                }
                var word = word
                if !leading.isEmpty {
                    word.raw = (leading + [word.raw]).joined(separator: " ")
                    leading = []
                }
                flat.append(word)
            }
            if flat.count > start { ranges.append(start..<flat.count) }
        }
        words = flat
        lines = ranges
        isRewrappable = !flat.isEmpty && leading.isEmpty && !ranges.contains { range in
            guard let first = flat[range].first?.visible.first else { return false }
            return first == "-" || first == "–" || first == "—"
        }
    }

    init(words: [Word], lines: [Range<Int>], usesASSBreaks: Bool) {
        self.words = words
        self.lines = lines
        self.usesASSBreaks = usesASSBreaks
        isRewrappable = !words.isEmpty
    }

    init(joining a: Layout, _ b: Layout) {
        self.init(words: a.words + b.words, lines: [0..<(a.words.count + b.words.count)],
                  usesASSBreaks: a.usesASSBreaks || b.usesASSBreaks)
    }

    func width(_ range: Range<Int>) -> Int {
        guard !range.isEmpty else { return 0 }
        return words[range].reduce(range.count - 1) { $0 + $1.visible.count }
    }

    var lineWidths: [Int] { lines.map(width) }

    func metrics(durationMs: Int) -> SubtitleRewrapMetrics {
        let widths = lineWidths
        let visible = widths.reduce(0, +)
        return SubtitleRewrapMetrics(
            maxLineLength: widths.max() ?? 0, lineCount: lines.count,
            charactersPerSecond: Double(visible) * 1000 / Double(max(1, durationMs))
        )
    }

    func isUnbalanced(options: SubtitleRewrapOptions) -> Bool {
        let widths = lineWidths
        guard widths.count == 2, width(0..<words.count) > options.maxLineLength else { return false }
        let short = widths.min() ?? 0
        let long = widths.max() ?? 0
        return long - short > max(16, long / 2)
    }

    func reasons(options: SubtitleRewrapOptions) -> [SubtitleRewrapReason] {
        var reasons: [SubtitleRewrapReason] = []
        if lineWidths.contains(where: { $0 > options.maxLineLength }) { reasons.append(.tooLong) }
        if lines.count > options.maxLines { reasons.append(.tooManyLines) }
        if isUnbalanced(options: options) { reasons.append(.unbalanced) }
        return reasons
    }

    /// Lower is better: overlong lines first, then extra lines, then imbalance.
    func badness(options: SubtitleRewrapOptions) -> Int {
        let widths = lineWidths
        let overflow = widths.reduce(0) { $0 + max(0, $1 - options.maxLineLength) }
        let extraLines = max(0, lines.count - options.maxLines)
        let imbalance = widths.count == 2 ? abs(widths[0] - widths[1]) : 0
        return overflow * 1_000 + extraLines * 200 + (isUnbalanced(options: options) ? 100 : 0) + imbalance
    }

    /// One line when it fits, else the bottom-heavy syntactic bisect, else greedy fill + rebalance.
    func rewrapped(options: SubtitleRewrapOptions) -> Layout {
        let all = 0..<words.count
        let visible = words.map(\.visible)
        let ranges: [Range<Int>]
        if width(all) <= options.maxLineLength {
            ranges = [all]
        } else if let split = FansubAutoTimingEngine.bisectIndex(visible, limit: options.maxLineLength) {
            ranges = [0..<split, split..<words.count]
        } else {
            ranges = FansubAutoTimingEngine.wrapRanges(visible, limit: options.maxLineLength)
        }
        return Layout(words: words, lines: ranges, usesASSBreaks: usesASSBreaks)
    }

    func render() -> String {
        lines.map { words[$0].map(\.raw).joined(separator: " ") }
            .joined(separator: usesASSBreaks ? "\\N" : "\n")
    }
}
