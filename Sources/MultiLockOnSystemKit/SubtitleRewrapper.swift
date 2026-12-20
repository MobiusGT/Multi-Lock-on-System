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
    /// 12-21b independent per-cue locks (`CueLockFlags`). Locked text skips rewrap; locked timing skips merges.
    public var locks: CueLockFlags

    public init(
        id: UUID, startMs: Int, endMs: Int, text: String, isTopZone: Bool = false,
        speaker: String = "", isTypeset: Bool = false, isNoise: Bool = false,
        isLocked: Bool = false, locks: CueLockFlags = []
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
        self.locks = locks
    }
}

/// Why a cue was proposed. Raw values are the badge copy in the preview sheet.
public enum SubtitleRewrapReason: String, CaseIterable, Codable, Sendable, Identifiable {
    case tooLong = "> 42 chars"
    case tooManyLines = "> 2 lines"
    case unbalanced = "Unbalanced wrap"
    case mergeFlash = "Merge flash"
    case exceedsRenderedWidth = "Overflow width"

    public var id: String { rawValue }

    public var help: String {
        switch self {
        case .tooLong: "A line has more than 42 visible characters"
        case .tooManyLines: "The cue has more than two lines"
        case .unbalanced: "One line of a two-line cue is far longer than the other"
        case .mergeFlash: "A flash fragment under 500 ms joins its same-speaker neighbor"
        case .exceedsRenderedWidth: "A line exceeds 100% of the safe PlayResX width for the active ASS style"
        }
    }
}

/// Readability measurements for one cue (or the busiest fragment of a merge).
public struct SubtitleRewrapMetrics: Equatable, Sendable {
    public var maxLineLength: Int
    public var lineCount: Int
    public var charactersPerSecond: Double
    /// 12-21b optional rendered pixel-width utilization (`renderedWidthPx / availableSafeWidthPx`) when an `ASSStyleProfile` is provided.
    public var maxWidthUtilizationFraction: Double?
    /// 12-21b concise overflow hint (e.g. `"Line 1: 108% of safe width"`), or `nil` when within safe width or unmeasured.
    public var renderedWidthOverflowHint: String?

    public init(
        maxLineLength: Int,
        lineCount: Int,
        charactersPerSecond: Double,
        maxWidthUtilizationFraction: Double? = nil,
        renderedWidthOverflowHint: String? = nil
    ) {
        self.maxLineLength = maxLineLength
        self.lineCount = lineCount
        self.charactersPerSecond = charactersPerSecond
        self.maxWidthUtilizationFraction = maxWidthUtilizationFraction
        self.renderedWidthOverflowHint = renderedWidthOverflowHint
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
    /// 12-21b optional ASS style profile enabling CoreText rendered pixel-width balancing & overflow hints.
    /// `nil` preserves existing character-count-only defaults.
    public var assStyleProfile: ShowPresetASSStyleProfile?
    public var playResX: Int
    public var playResY: Int

    public init(
        maxLineLength: Int = 42, maxLines: Int = 2, mergeShortSameZoneFragments: Bool = false,
        flashDurationMs: Int = 500, flashGapMs: Int = 120, mergeMaxCPS: Double = 22,
        assStyleProfile: ShowPresetASSStyleProfile? = nil,
        playResX: Int = ShowPresetASSStyleProfile.referencePlayResX,
        playResY: Int = ShowPresetASSStyleProfile.referencePlayResY
    ) {
        self.maxLineLength = max(8, maxLineLength)
        self.maxLines = max(1, maxLines)
        self.mergeShortSameZoneFragments = mergeShortSameZoneFragments
        self.flashDurationMs = max(0, flashDurationMs)
        self.flashGapMs = max(0, flashGapMs)
        self.mergeMaxCPS = mergeMaxCPS
        self.assStyleProfile = assStyleProfile
        self.playResX = max(320, playResX)
        self.playResY = max(240, playResY)
    }

    func widthConfig(isTopZone: Bool) -> RenderedWidthMeasureConfig? {
        guard let profile = assStyleProfile else { return nil }
        return RenderedWidthMeasureConfig(
            profile: profile,
            role: isTopZone ? .top : .default,
            playResX: playResX,
            playResY: playResY
        )
    }
}

/// 12-21b batch rewrap output including locked cues cleanly skipped.
public struct SubtitleRewrapBatchResult: Equatable, Sendable {
    public var proposals: [SubtitleRewrapProposal]
    public var skippedLockedCount: Int

    public init(proposals: [SubtitleRewrapProposal] = [], skippedLockedCount: Int = 0) {
        self.proposals = proposals
        self.skippedLockedCount = skippedLockedCount
    }
}

/// Proposes line-break-only fixes using `FansubAutoTimingEngine`'s bottom-heavy syntactic split.
///
/// Never runs on its own: callers invoke it only from the explicit **Smart Rewrap…** action and
/// commit only what the user checks. Words are never added, dropped or reordered, override
/// blocks stay attached to their words and do not count toward visible width, and signs,
/// noise, positioned/moving/drawing events, locked cues and dash dialogue are skipped.
public enum SubtitleRewrapper {
    public static func propose(
        _ cues: [SubtitleRewrapInput], options: SubtitleRewrapOptions = SubtitleRewrapOptions()
    ) -> [SubtitleRewrapProposal] {
        (try? build(cues, options: options, checkCancellation: false))?.proposals ?? []
    }

    public static func proposeWithLockReport(
        _ cues: [SubtitleRewrapInput], options: SubtitleRewrapOptions = SubtitleRewrapOptions()
    ) -> SubtitleRewrapBatchResult {
        (try? build(cues, options: options, checkCancellation: false)) ?? SubtitleRewrapBatchResult()
    }

    @concurrent
    public static func proposals(
        _ cues: [SubtitleRewrapInput], options: SubtitleRewrapOptions = SubtitleRewrapOptions()
    ) async throws -> [SubtitleRewrapProposal] {
        try build(cues, options: options, checkCancellation: true).proposals
    }

    @concurrent
    public static func proposalsWithLockReport(
        _ cues: [SubtitleRewrapInput], options: SubtitleRewrapOptions = SubtitleRewrapOptions()
    ) async throws -> SubtitleRewrapBatchResult {
        try build(cues, options: options, checkCancellation: true)
    }

    /// True for cues the rewrapper must never touch.
    public static func isSkipped(_ cue: SubtitleRewrapInput) -> Bool {
        if cue.isNoise || cue.isTypeset || cue.isLocked || !cue.locks.canMutateText { return true }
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
    ) throws -> SubtitleRewrapBatchResult {
        let dialogue = cues.filter { !$0.isNoise && !$0.isTypeset }
            .sorted { $0.startMs == $1.startMs ? $0.endMs < $1.endMs : $0.startMs < $1.startMs }
        var layouts: [UUID: Layout] = [:]
        var skippedLockedCount = 0
        for cue in dialogue {
            if checkCancellation { try Task.checkCancellation() }
            if !cue.locks.canMutateText {
                let candidateLayout = Layout(cue.text)
                if candidateLayout.isRewrappable,
                   !candidateLayout.reasons(options: options, widthConfig: options.widthConfig(isTopZone: cue.isTopZone)).isEmpty {
                    skippedLockedCount += 1
                }
                continue
            }
            guard !isSkipped(cue) else { continue }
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
                let timingAllowsMerge = first.locks.canMutateEnd && second.locks.canMutateTiming
                if timingAllowsMerge, let a = layouts[first.id], let b = layouts[second.id],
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
        let sorted = proposals.sorted { $0.startMs == $1.startMs ? $0.endMs < $1.endMs : $0.startMs < $1.startMs }
        return SubtitleRewrapBatchResult(proposals: sorted, skippedLockedCount: skippedLockedCount)
    }

    private static func wrapProposal(
        _ cue: SubtitleRewrapInput, _ layout: Layout, options: SubtitleRewrapOptions
    ) -> SubtitleRewrapProposal? {
        let duration = cue.endMs - cue.startMs
        let widthConfig = options.widthConfig(isTopZone: cue.isTopZone)
        let reasons = layout.reasons(options: options, widthConfig: widthConfig)
        guard !reasons.isEmpty else { return nil }
        let proposed = layout.rewrapped(options: options, widthConfig: widthConfig)
        guard proposed.words.map(\.visible) == layout.words.map(\.visible),
              proposed.badness(options: options, widthConfig: widthConfig) < layout.badness(options: options, widthConfig: widthConfig)
        else { return nil }
        let text = proposed.render()
        guard text != cue.text else { return nil }
        return SubtitleRewrapProposal(
            cueIDs: [cue.id], originalTexts: [cue.text], proposedText: text, reasons: reasons,
            before: layout.metrics(durationMs: duration, widthConfig: widthConfig),
            after: proposed.metrics(durationMs: duration, widthConfig: widthConfig),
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
        let widthConfig = options.widthConfig(isTopZone: first.isTopZone)
        let combined = Layout(joining: a, b).rewrapped(options: options, widthConfig: widthConfig)
        let endMs = max(first.endMs, second.endMs)
        let after = combined.metrics(durationMs: endMs - first.startMs, widthConfig: widthConfig)
        let fitsRendered = (after.maxWidthUtilizationFraction ?? 0.0) <= 1.0
        guard after.lineCount <= options.maxLines, after.maxLineLength <= options.maxLineLength,
              fitsRendered, after.charactersPerSecond <= options.mergeMaxCPS
        else { return nil }
        let firstMetrics = a.metrics(durationMs: firstDuration, widthConfig: widthConfig)
        let secondMetrics = b.metrics(durationMs: secondDuration, widthConfig: widthConfig)
        let maxUtil: Double? = switch (firstMetrics.maxWidthUtilizationFraction, secondMetrics.maxWidthUtilizationFraction) {
        case let (x?, y?): max(x, y)
        case let (x?, nil): x
        case let (nil, y?): y
        case (nil, nil): nil
        }
        let before = SubtitleRewrapMetrics(
            maxLineLength: max(firstMetrics.maxLineLength, secondMetrics.maxLineLength),
            lineCount: firstMetrics.lineCount + secondMetrics.lineCount,
            charactersPerSecond: max(firstMetrics.charactersPerSecond, secondMetrics.charactersPerSecond),
            maxWidthUtilizationFraction: maxUtil,
            renderedWidthOverflowHint: firstMetrics.renderedWidthOverflowHint ?? secondMetrics.renderedWidthOverflowHint
        )
        var reasons: [SubtitleRewrapReason] = [.mergeFlash]
        for reason in a.reasons(options: options, widthConfig: widthConfig) + b.reasons(options: options, widthConfig: widthConfig)
        where !reasons.contains(reason) {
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

    func visibleLineText(_ range: Range<Int>) -> String {
        words[range].map(\.visible).joined(separator: " ")
    }

    func pixelWidths(config: RenderedWidthMeasureConfig) -> [Double] {
        lines.map { RenderedWidthMeasureEngine.measureLineWidthPx(visibleLineText($0), config: config) }
    }

    func metrics(durationMs: Int, widthConfig: RenderedWidthMeasureConfig? = nil) -> SubtitleRewrapMetrics {
        let widths = lineWidths
        let visible = widths.reduce(0, +)
        var maxUtilization: Double?
        var overflowHint: String?
        if let widthConfig {
            let report = RenderedWidthMeasureEngine.measureCue(render(), config: widthConfig)
            maxUtilization = report.maxWidthUtilizationFraction
            overflowHint = report.primaryOverflowHint
        }
        return SubtitleRewrapMetrics(
            maxLineLength: widths.max() ?? 0, lineCount: lines.count,
            charactersPerSecond: Double(visible) * 1000 / Double(max(1, durationMs)),
            maxWidthUtilizationFraction: maxUtilization,
            renderedWidthOverflowHint: overflowHint
        )
    }

    func isUnbalanced(options: SubtitleRewrapOptions, widthConfig: RenderedWidthMeasureConfig? = nil) -> Bool {
        if let widthConfig {
            let pxWidths = pixelWidths(config: widthConfig)
            guard pxWidths.count == 2 else { return false }
            let totalPx = RenderedWidthMeasureEngine.measureLineWidthPx(visibleLineText(0..<words.count), config: widthConfig)
            guard totalPx > widthConfig.availableSafeWidthPx || width(0..<words.count) > options.maxLineLength else { return false }
            let short = pxWidths.min() ?? 0
            let long = pxWidths.max() ?? 0
            return long > 0 && (long - short) > long * 0.45
        }
        let widths = lineWidths
        guard widths.count == 2, width(0..<words.count) > options.maxLineLength else { return false }
        let short = widths.min() ?? 0
        let long = widths.max() ?? 0
        return long - short > max(16, long / 2)
    }

    func reasons(options: SubtitleRewrapOptions, widthConfig: RenderedWidthMeasureConfig? = nil) -> [SubtitleRewrapReason] {
        var reasons: [SubtitleRewrapReason] = []
        if let widthConfig {
            let pxWidths = pixelWidths(config: widthConfig)
            if pxWidths.contains(where: { $0 > widthConfig.availableSafeWidthPx }) {
                reasons.append(.exceedsRenderedWidth)
            }
        }
        if lineWidths.contains(where: { $0 > options.maxLineLength }) { reasons.append(.tooLong) }
        if lines.count > options.maxLines { reasons.append(.tooManyLines) }
        if isUnbalanced(options: options, widthConfig: widthConfig) { reasons.append(.unbalanced) }
        return reasons
    }

    /// Lower is better: rendered pixel overflow first (when style profile supplied), then char overflow,
    /// then extra lines, then imbalance.
    func badness(options: SubtitleRewrapOptions, widthConfig: RenderedWidthMeasureConfig? = nil) -> Int {
        let widths = lineWidths
        let charOverflow = widths.reduce(0) { $0 + max(0, $1 - options.maxLineLength) }
        let extraLines = max(0, lines.count - options.maxLines)
        if let widthConfig {
            let safePx = widthConfig.availableSafeWidthPx
            let pxWidths = pixelWidths(config: widthConfig)
            let pxOverflow = pxWidths.reduce(0.0) { $0 + max(0.0, $1 - safePx) }
            let pxImbalance = pxWidths.count == 2 ? abs(pxWidths[0] - pxWidths[1]) : 0.0
            let normalizedImbalance = Int((pxImbalance / max(1.0, safePx) * 100.0).rounded())
            return Int(pxOverflow.rounded()) * 10_000
                + charOverflow * 1_000
                + extraLines * 200
                + (isUnbalanced(options: options, widthConfig: widthConfig) ? 100 : 0)
                + normalizedImbalance
        }
        let imbalance = widths.count == 2 ? abs(widths[0] - widths[1]) : 0
        return charOverflow * 1_000 + extraLines * 200 + (isUnbalanced(options: options) ? 100 : 0) + imbalance
    }

    /// One line when it fits, else the bottom-heavy syntactic bisect (pixel-width-balanced when
    /// `widthConfig != nil`), else greedy fill + rebalance.
    func rewrapped(options: SubtitleRewrapOptions, widthConfig: RenderedWidthMeasureConfig? = nil) -> Layout {
        let all = 0..<words.count
        let visible = words.map(\.visible)
        if let widthConfig {
            let safePx = widthConfig.availableSafeWidthPx
            let allPx = RenderedWidthMeasureEngine.measureLineWidthPx(visibleLineText(all), config: widthConfig)
            if allPx <= safePx && width(all) <= options.maxLineLength {
                return Layout(words: words, lines: [all], usesASSBreaks: usesASSBreaks)
            }
            if let split = bestPixelBalancedBisect(safePx: safePx, maxChars: options.maxLineLength, config: widthConfig) {
                return Layout(words: words, lines: [0..<split, split..<words.count], usesASSBreaks: usesASSBreaks)
            }
            let ranges = greedyPixelWrapRanges(safePx: safePx, maxChars: options.maxLineLength, config: widthConfig)
            return Layout(words: words, lines: ranges, usesASSBreaks: usesASSBreaks)
        }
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

    private func bestPixelBalancedBisect(
        safePx: Double, maxChars: Int, config: RenderedWidthMeasureConfig
    ) -> Int? {
        guard words.count >= 2 else { return nil }
        var bestSplit: Int?
        var bestScore = Double.infinity

        for split in 1..<words.count {
            let r1 = 0..<split
            let r2 = split..<words.count
            let px1 = RenderedWidthMeasureEngine.measureLineWidthPx(visibleLineText(r1), config: config)
            let px2 = RenderedWidthMeasureEngine.measureLineWidthPx(visibleLineText(r2), config: config)
            let c1 = width(r1)
            let c2 = width(r2)
            guard px1 <= safePx && px2 <= safePx else { continue }
            let charOver = Double(max(0, c1 - maxChars) + max(0, c2 - maxChars)) * 1_000.0
            let imbalance = abs(px1 - px2)
            // Prefer bottom-heavy (line 2 slightly wider than line 1) and punctuation breaks.
            let topHeavyPenalty: Double = px1 > px2 ? 40.0 : 0.0
            let prevLast = words[split - 1].visible.last
            let syntaxBonus: Double = switch prevLast {
            case ".", "!", "?", "。", "！", "？": -120.0
            case ",", ";", ":", "—", "、": -70.0
            default: 0.0
            }
            let score = charOver + imbalance + topHeavyPenalty + syntaxBonus
            if score < bestScore {
                bestScore = score
                bestSplit = split
            }
        }
        return bestSplit
    }

    private func greedyPixelWrapRanges(
        safePx: Double, maxChars: Int, config: RenderedWidthMeasureConfig
    ) -> [Range<Int>] {
        guard !words.isEmpty else { return [] }
        var ranges: [Range<Int>] = []
        var start = 0
        while start < words.count {
            var end = start + 1
            while end < words.count {
                let candidate = start..<(end + 1)
                let px = RenderedWidthMeasureEngine.measureLineWidthPx(visibleLineText(candidate), config: config)
                if px > safePx || width(candidate) > maxChars {
                    break
                }
                end += 1
            }
            ranges.append(start..<end)
            start = end
        }
        return ranges
    }

    func render() -> String {
        lines.map { words[$0].map(\.raw).joined(separator: " ") }
            .joined(separator: usesASSBreaks ? "\\N" : "\n")
    }
}
