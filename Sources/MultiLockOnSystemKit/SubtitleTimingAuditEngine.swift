import Foundation

/// One track's review data. Keep the source index for export and the UUID for UI selection.
public struct TimingAuditCueInput: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let index: Int
    public fileprivate(set) var startMs: Int
    public fileprivate(set) var endMs: Int
    public let text: String
    public let styleName: String?
    public let actorName: String?
    public let effectField: String?
    public let inlineEffectTags: [String]
    public let isVectorDrawing: Bool

    public init(_ cue: SubCompareCue) {
        id = cue.id
        index = cue.index
        startMs = max(0, min(SubtitleTime.limit - 1, cue.startMs))
        endMs = max(startMs + 1, SubtitleTime.clamp(cue.endMs))
        styleName = cue.styleName
        actorName = cue.actorName
        effectField = cue.effectField
        isVectorDrawing = cue.isVectorDrawing

        // Parsed ASS already separates overrides. Hand-built and exported cues may still embed them.
        let overrides = /\{[^{}]*\\[^{}]*\}/
        inlineEffectTags = cue.inlineEffectTags.isEmpty
            ? cue.rawText.matches(of: overrides).map { String($0.output) }
            : cue.inlineEffectTags
        text = isVectorDrawing ? SubCompareCue.drawingSummary : cue.text.replacing(overrides, with: "")
            .replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\h", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public init(_ cue: ExportableSubtitleCue) {
        self.init(SubCompareCue(
            index: cue.index, startMs: cue.startMs, endMs: cue.endMs, text: cue.text,
            styleName: cue.isTypeset ? "Typeset" : cue.typesetCategory,
            actorName: cue.speakerName
        ))
    }
}

public struct TimingAuditOptions: Sendable {
    public let excludedSignStyles: Set<String>
    public let autoTiming: FansubAutoTimingEngine
    public let speechToleranceMs: Int
    public let majorSceneCutScoreThreshold: Double

    public init(
        excludedSignStyles: Set<String> = [],
        autoTiming: FansubAutoTimingEngine = FansubAutoTimingEngine(),
        speechToleranceMs: Int = 350, majorSceneCutScoreThreshold: Double? = nil
    ) {
        self.excludedSignStyles = excludedSignStyles
        self.autoTiming = autoTiming
        self.speechToleranceMs = max(0, speechToleranceMs)
        let score = majorSceneCutScoreThreshold ?? autoTiming.majorSceneCutScoreThreshold
        self.majorSceneCutScoreThreshold = score.isFinite ? min(1, max(0, score)) : 0.30
    }
}

public enum TimingAuditStatus: String, Sendable {
    case good, questionable, poor, ignoredSign
}

public enum TimingSuggestionConfidence: String, Sendable {
    case high, medium, low
}

public struct TimingAuditResult: Identifiable, Equatable, Sendable {
    public let cue: TimingAuditCueInput
    public var id: UUID { cue.id }
    public let status: TimingAuditStatus
    public let issues: [String]
    public let signReason: String?
    public let signGroupID: UUID?
    public let suggestedStartMs: Int
    public let suggestedEndMs: Int
    public let suggestionConfidence: TimingSuggestionConfidence

    public var hasTimingSuggestion: Bool {
        Self.isSignificant(cue, start: suggestedStartMs, end: suggestedEndMs)
    }

    fileprivate static func isSignificant(_ cue: TimingAuditCueInput, start: Int, end: Int) -> Bool {
        max(abs(start - cue.startMs), abs(end - cue.endMs)) >= 40
    }

    fileprivate let safeRange: Bool

    public var isSafeForBatchAccept: Bool {
        safeRange && status != .ignoredSign && hasTimingSuggestion && suggestionConfidence == .high
    }

    public func previewWindow(
        preRollMs: Int = 1500, postRollMs: Int = 1000, videoDurationMs: Int? = nil
    ) -> (startMs: Int, endMs: Int) {
        SubtitleTimingAuditEngine.previewWindow(
            rangeMs: min(cue.startMs, suggestedStartMs)...max(cue.endMs, suggestedEndMs),
            preRollMs: preRollMs, postRollMs: postRollMs, videoDurationMs: videoDurationMs
        )
    }
}

public struct GlobalTimingDriftRecommendation: Equatable, Sendable {
    /// Apply the scale first, then add this signed correction in milliseconds.
    public let offsetMs: Int
    public let fpsScale: Double
    public let matchedPairs: Int
    public let confidence: Double
    public let summary: String
}

public enum SubtitleTimingAuditEngine: Sendable {
    public typealias SpeechInterval = (startMs: Int, endMs: Int)

    public static func signReason(for cue: TimingAuditCueInput, excludedSignStyles: Set<String> = []) -> String? {
        SignDetector(excludedSignStyles).inspect(cue).reason
    }

    public static func previewWindow(
        rangeMs: ClosedRange<Int>, preRollMs: Int = 1500, postRollMs: Int = 1000,
        videoDurationMs: Int? = nil
    ) -> (startMs: Int, endMs: Int) {
        let limit = max(0, videoDurationMs ?? SubtitleTime.limit)
        let start = SubtitleTime.clamp(rangeMs.lowerBound) - min(2000, max(1000, preRollMs))
        let end = max(0, SubtitleTime.clamp(rangeMs.upperBound)) + max(0, SubtitleTime.clamp(postRollMs))
        return (min(limit, max(0, start)), min(limit, end))
    }

    /// Peak or RMS buckets evenly cover the supplied duration. For a waveform window,
    /// pass its timeline origin so the result can be used directly against track times.
    @concurrent
    public static func extractSpeechIntervals(
        fromAmplitudes amplitudes: [Float], durationMs: Int, windowStartMs: Int = 0,
        minSpeechMs: Int = 120, bridgeSilenceMs: Int = 160
    ) async throws -> [SpeechInterval] {
        try Task.checkCancellation()
        let origin = max(0, SubtitleTime.clamp(windowStartMs))
        let duration = min(durationMs, SubtitleTime.limit - origin)
        guard duration > 0, !amplitudes.isEmpty else { return [] }

        // Estimate the quiet tenth percentile in bounded space. RMS over roughly
        // 20 ms keeps an isolated peak from dominating a fine-grained envelope.
        let step = Double(duration) / Double(amplitudes.count)
        let width = min(amplitudes.count, max(1, Int((20 / step).rounded())))
        func rms(at index: Int) -> Double {
            let end = min(index + width, amplitudes.count)
            var energy = 0.0
            for sample in amplitudes[index..<end] where sample.isFinite {
                let value = Double(min(1, max(0, sample)))
                energy += value * value
            }
            return (energy / Double(end - index)).squareRoot()
        }
        var histogram = [Int](repeating: 0, count: 101)
        let buckets = stride(from: 0, to: amplitudes.count, by: width)
        for index in buckets {
            try Task.checkCancellation()
            histogram[Int((rms(at: index) * 100).rounded())] += 1
        }
        var rank = (amplitudes.count - 1) / width / 10
        var floorBin = 0
        while rank >= histogram[floorBin] {
            rank -= histogram[floorBin]
            floorBin += 1
        }
        // A window entirely inside a loud utterance may have no quiet buckets.
        let floor = min(0.4, Double(floorBin) / 100)
        let threshold = max(0.035, floor + max(0.025, floor * 0.5))
        var intervals: [SpeechInterval] = []
        for index in buckets {
            try Task.checkCancellation()
            guard rms(at: index) >= threshold else { continue }
            let start = origin + Int((Double(index) * step).rounded())
            let end = origin + Int((Double(min(index + width, amplitudes.count)) * step).rounded())
            if let last = intervals.last, start - last.endMs <= max(0, bridgeSilenceMs) {
                intervals[intervals.count - 1].endMs = end
            } else {
                intervals.append((start, end))
            }
        }
        return intervals.filter { $0.endMs - $0.startMs >= max(1, minSpeechMs) }
    }

    /// Transform the entire track, including excluded signs, without changing source metadata.
    public static func applyGlobalShiftAndScale(
        cues: [SubCompareCue], offsetMs: Int, fpsScale: Double = 1
    ) -> [SubCompareCue] {
        transform(cues, start: \.startMs, end: \.endMs, offsetMs: offsetMs, fpsScale: fpsScale)
    }

    public static func applyGlobalShiftAndScale(
        cues: [TimingAuditCueInput], offsetMs: Int, fpsScale: Double = 1
    ) -> [TimingAuditCueInput] {
        transform(cues, start: \.startMs, end: \.endMs, offsetMs: offsetMs, fpsScale: fpsScale)
    }

    private static func transform<Cue>(
        _ cues: [Cue], start: WritableKeyPath<Cue, Int>, end: WritableKeyPath<Cue, Int>,
        offsetMs: Int, fpsScale: Double
    ) -> [Cue] {
        let transform = SubCompareTrack(
            slotIndex: 0, label: "", cues: [], manualOffsetMs: offsetMs, fpsScaleFactor: fpsScale
        )
        return cues.map { cue in
            var copy = cue
            let adjusted = min(SubtitleTime.limit - 1, transform.adjustedTimestamp(cue[keyPath: start]))
            copy[keyPath: start] = adjusted
            copy[keyPath: end] = max(adjusted + 1, transform.adjustedTimestamp(cue[keyPath: end]))
            return copy
        }
    }
}

// MARK: - Signs and timeline lookup

private struct SignDetector {
    private static let tokens: Set<String> = [
        "sign", "signs", "ts", "typeset", "typesetting", "title", "titles", "caption", "captions",
        "note", "notes", "screen", "board", "label", "credit", "credits", "eyecatch",
        "op", "ed", "lyric", "lyrics", "karaoke", "song", "insert"
    ]
    private let excluded: Set<String>

    init(_ styles: Set<String>) {
        excluded = Set(styles.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
    }

    private func matches(_ name: String) -> Bool {
        // Match OP01 and MainSigns without treating Top or Red as OP or ED.
        if excluded.contains(name.lowercased()) { return true }
        return name.split(whereSeparator: { !$0.isLetter }).contains { word in
            if Self.tokens.contains(word.lowercased()) { return true }
            guard word.dropFirst().contains(where: \.isUppercase) else { return false }
            let spaced = String(word)
                .replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
                .replacingOccurrences(of: "([A-Z])([A-Z][a-z])", with: "$1 $2", options: .regularExpression)
            return spaced.split(separator: " ").contains { Self.tokens.contains($0.lowercased()) }
        }
    }

    func inspect(_ cue: TimingAuditCueInput) -> (reason: String?, positioned: Bool) {
        if cue.isVectorDrawing { return ("Vector drawing", true) }
        let positioned = cue.inlineEffectTags.contains { block in
            block.lowercased().contains(/\\(?:(?:pos|move|org|i?clip)\s*\(|fr[xyz]|fa[xy]|an[4-9](?!\d))/)
        }
        if let style = cue.styleName, matches(style) { return ("Sign style \(style.prefix(48))", positioned) }
        if let actor = cue.actorName, matches(actor) { return ("Sign actor \(actor.prefix(48))", positioned) }
        guard positioned else { return (nil, false) }
        let effects = ASSEffectDescriptor.describe(effectField: cue.effectField, inlineTags: cue.inlineEffectTags)
        if let label = effects.tooltipText, label.count <= 60, !label.contains("\\") {
            return ("ASS typesetting (\(label))", true)
        }
        return ("ASS positioning or typesetting", true)
    }
}

private struct Timeline {
    let times: [Int]

    init(_ values: [Int]) {
        times = values.filter { (0...SubtitleTime.limit).contains($0) }.sorted()
    }

    init(speech: [SubtitleTimingAuditEngine.SpeechInterval]) {
        self.init(speech.compactMap { $0.endMs > $0.startMs ? $0.startMs : nil })
    }

    func lowerBound(_ time: Int) -> Int {
        var low = 0
        var high = times.count
        while low < high {
            let mid = (low + high) / 2
            if times[mid] < time { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func nearest(_ time: Int) -> Int? {
        let i = lowerBound(time)
        if i == 0 { return times.first }
        if i == times.count || time - times[i - 1] <= times[i] - time { return times[i - 1] }
        return times[i]
    }

    func crosses(_ start: Int, _ end: Int) -> Bool {
        let i = lowerBound(start + 1)
        return i < times.count && times[i] < end
    }
}

// MARK: - Global drift

extension SubtitleTimingAuditEngine {
    /// Fit the correction in the same direction as SubCompareTrack.adjustedTimestamp.
    /// Search after scaling so a PAL conversion can accumulate many seconds of drift.
    @concurrent
    public static func detectGlobalDrift(
        cues: [TimingAuditCueInput], speechIntervalsMs: [SpeechInterval],
        excludedSignStyles: Set<String> = []
    ) async throws -> GlobalTimingDriftRecommendation? {
        try Task.checkCancellation()
        let speech = Timeline(speech: speechIntervalsMs)
        guard speech.times.count >= 3 else { return nil }
        let detector = SignDetector(excludedSignStyles)
        var dialogue: [Int] = []
        for cue in cues {
            try Task.checkCancellation()
            if detector.inspect(cue).reason == nil { dialogue.append(cue.startMs) }
        }
        dialogue.sort()
        guard dialogue.count >= 3, let first = dialogue.first, let last = dialogue.last, last > first else {
            return nil
        }

        // Uniform sampling bounds the voting cost and retains both ends of the episode.
        let count = min(160, dialogue.count)
        let indices = (0..<count).map { $0 * (dialogue.count - 1) / (count - 1) }
        let rates = [24000.0 / 1001.0, 24.0, 25.0]
        var best: GlobalTimingDriftRecommendation?
        var bestLoss = Double.infinity
        for source in rates {
            for target in rates {
                if source == target && source != rates[0] { continue }
                let scale = source / target
                if scale != 1 && Double(last - first) * abs(scale - 1) < 40 { continue }
                let scaled = indices.map { Int((Double(dialogue[$0]) * scale).rounded()) }
                let offsets = try candidateOffsets(scaled, speech: speech, indices: indices, total: dialogue.count)
                for seed in offsets {
                    try Task.checkCancellation()
                    // Only one vote per speech onset. Refit the intercept on the consensus.
                    var seen = Set<Int>()
                    var residuals: [Int] = []
                    var loss = 0
                    var earliest = Int.max
                    var latest = Int.min
                    for time in scaled {
                        guard let onset = speech.nearest(time + seed), abs(onset - time - seed) <= 180,
                              seen.insert(onset).inserted else {
                            loss += 180
                            continue
                        }
                        earliest = min(earliest, time)
                        latest = max(latest, time)
                        residuals.append(onset - time)
                    }
                    let coverage = Double(residuals.count) / Double(count)
                    guard residuals.count >= 3, coverage >= 0.6,
                          Double(latest - earliest) >= Double(last - first) * scale * 0.6 else { continue }
                    let offset = median(residuals)
                    for residual in residuals { loss += min(180, abs(residual - offset)) }
                    // Prefer a simple shift if the slope only explains a few ms of jitter.
                    let meanLoss = Double(loss) / Double(count)
                    let score = meanLoss + (scale == 1 ? 0 : 8)
                    guard score < bestLoss, meanLoss <= 90 else { continue }
                    bestLoss = score
                    let shift = "Shift \(offset) ms"
                    let conversion = String(format: "%.3f → %.3f fps", source, target)
                    best = GlobalTimingDriftRecommendation(
                        offsetMs: offset, fpsScale: scale, matchedPairs: residuals.count,
                        confidence: coverage * (1 - meanLoss / 180),
                        summary: scale == 1 ? shift : "\(conversion), \(shift.lowercased())"
                    )
                }
            }
        }
        guard let best, best.fpsScale != 1 || abs(best.offsetMs) >= 150 else { return nil }
        return best
    }

    private static func median(_ values: [Int]) -> Int {
        let sorted = values.sorted()
        let middle = sorted.count / 2
        return (sorted[(sorted.count - 1) / 2] + sorted[middle]) / 2
    }

    /// A nearest-only search can lock onto the preceding line after a large shift.
    /// Also vote for common offsets within ±15 s, even with missing or extra onsets.
    private static func candidateOffsets(
        _ scaled: [Int], speech: Timeline, indices: [Int], total: Int
    ) throws -> [Int] {
        var seeds = [0]
        if total == speech.times.count {
            seeds.append(median(indices.enumerated().map { speech.times[$0.element] - scaled[$0.offset] }))
        }
        var votes: [Int: Int] = [:]
        for time in scaled {
            try Task.checkCancellation()
            let left = speech.lowerBound(time - 15_000)
            let right = speech.lowerBound(time + 15_001)
            var previous: Int?
            for onset in speech.times[left..<right] {
                let bin = Int((Double(onset - time) / 100).rounded())
                if bin != previous { votes[bin, default: 0] += 1 }
                previous = bin
            }
        }
        let ranked = votes.keys.sorted { a, b in
            let lhs = votes[a, default: 0], rhs = votes[b, default: 0]
            if lhs != rhs { return lhs > rhs }
            return abs(a) == abs(b) ? a < b : abs(a) < abs(b)
        }
        seeds.append(contentsOf: ranked.prefix(6).map { $0 * 100 })
        return seeds
    }
}

// MARK: - Per-line review

extension SubtitleTimingAuditEngine {
    /// Returns one result per input, in caller order. Signs never participate in
    /// dialogue neighbor checks, padding, gap closure or speech matching.
    @concurrent
    public static func audit(
        cues: [TimingAuditCueInput], sceneCutMs: [Int] = [], speechIntervalsMs: [SpeechInterval] = [],
        options: TimingAuditOptions = TimingAuditOptions()
    ) async throws -> [TimingAuditResult] {
        try Task.checkCancellation()
        return try await audit(
            cues: cues, sceneBoundaries: sceneCutMs.map { SceneCutBoundary(timestampMs: $0) },
            speechIntervalsMs: speechIntervalsMs, options: options
        )
    }

    @concurrent
    public static func audit(
        cues: [TimingAuditCueInput], sceneBoundaries: [SceneCutBoundary],
        speechIntervalsMs: [SpeechInterval] = [], options: TimingAuditOptions = TimingAuditOptions()
    ) async throws -> [TimingAuditResult] {
        try Task.checkCancellation()
        let cuts = Timeline(sceneBoundaries.compactMap {
            $0.isMajor(threshold: options.majorSceneCutScoreThreshold) ? $0.timestampMs : nil
        })
        let speech = Timeline(speech: speechIntervalsMs)
        let detector = SignDetector(options.excludedSignStyles)
        let order = cues.indices.sorted { cues[$0].startMs < cues[$1].startMs }
        var reasons: [Int: String] = [:]
        var groups: [Int: UUID] = [:]
        var previousFrame: Int?
        var dialogue: [ExportableSubtitleCue] = []
        for index in order {
            try Task.checkCancellation()
            let cue = cues[index]
            let sign = detector.inspect(cue)
            let frame = sign.positioned && cue.endMs - cue.startMs <= 120 && !cue.text.isEmpty
            if frame, let previous = previousFrame, cues[previous].text == cue.text,
               abs(cue.startMs - cues[previous].endMs) <= 120 {
                let group = groups[previous] ?? cues[previous].id
                groups[previous] = group
                groups[index] = group
            }
            previousFrame = frame ? index : nil
            if let reason = sign.reason {
                reasons[index] = reason
            } else {
                // A timing-only proxy prevents text wrapping or splitting. The array
                // position remains unique even if the source has repeated cue indices.
                dialogue.append(ExportableSubtitleCue(
                    index: index, startMs: cue.startMs, endMs: cue.endMs, text: ""
                ))
            }
        }

        let neighbors = try Neighborhood(dialogue)
        let timing = options.autoTiming
        // Isolate real snaps and gap closures from speculative lead-in/out changes.
        let snaps = FansubAutoTimingEngine(
            leadInMs: 0, leadOutMs: 0, snapToleranceMs: timing.snapToleranceMs,
            closeGapBelowMs: timing.closeGapBelowMs,
            majorSceneCutScoreThreshold: options.majorSceneCutScoreThreshold,
            readingSpeedPreset: timing.readingSpeedPreset
        )
        let snapped = try await snaps.polish(dialogue, sceneCutsMs: cuts.times)
        var anchored = dialogue
        for i in dialogue.indices {
            try Task.checkCancellation()
            let line = dialogue[i]
            guard let onset = speech.nearest(line.startMs),
                  abs(onset - line.startMs) > options.speechToleranceMs,
                  abs(onset - line.startMs) <= 1000,
                  onset >= neighbors.previousEnd[i], onset <= line.endMs - 500,
                  onset < neighbors.nextStart[i] else { continue }
            anchored[i].startMs = onset
        }
        let padded = try await timing.polish(anchored, sceneCutsMs: cuts.times)
        let snapByIndex = Dictionary(uniqueKeysWithValues: snapped.map { ($0.index, $0) })
        let padByIndex = Dictionary(uniqueKeysWithValues: padded.map { ($0.index, $0) })
        var results: [Int: TimingAuditResult] = [:]
        var priorEnd = 0
        for i in dialogue.indices {
            try Task.checkCancellation()
            let line = dialogue[i]
            let cue = cues[line.index]
            let snap = snapByIndex[line.index] ?? line
            let hasSnap = TimingAuditResult.isSignificant(cue, start: snap.startMs, end: snap.endMs)
            var proposal = hasSnap ? snap : (padByIndex[line.index] ?? line)
            let originalOverlap = line.startMs < neighbors.previousEnd[i] || line.endMs > neighbors.nextStart[i]
            let extra = FansubAutoTimingEngine.readingLeewayMs(
                text: cue.text,
                durationMs: line.endMs - line.startMs,
                preset: timing.readingSpeedPreset
            )
            proposal.startMs = max(proposal.startMs, priorEnd)
            let firstCut = cuts.lowerBound(proposal.startMs + 1)
            let limit = min(neighbors.nextStart[i], firstCut < cuts.times.count ? cuts.times[firstCut] : SubtitleTime.limit)
            let beforeReading = proposal.endMs
            if extra > 0, !originalOverlap, !cuts.crosses(line.startMs, line.endMs) {
                proposal.endMs = max(proposal.endMs, line.endMs + extra)
            }
            // Reserve space against every preceding suggestion as well as the
            // unedited neighbors. Never move an edge through a shot boundary.
            proposal.endMs = min(proposal.endMs, limit)
            if proposal.endMs <= proposal.startMs || proposal.startMs >= line.endMs || proposal.endMs <= line.startMs {
                proposal = line
            }
            let extendedForReading = proposal.endMs > beforeReading
            let assessment = Assessment(
                cue: cue, start: line.startMs, end: line.endMs, cuts: cuts, speech: speech,
                tolerance: options.speechToleranceMs, overlap: originalOverlap,
                flicker: neighbors.flickers.contains(i),
                readingSpeedPreset: timing.readingSpeedPreset
            )

            // Check both original and accepted neighbors. A batch may include any
            // subset, so a suggestion must never depend on another edit being made.
            let overlapRisk = proposal.startMs < priorEnd || proposal.endMs > neighbors.nextStart[i]
            let flickerRisk = (i > 0 && (1..<200).contains(proposal.startMs - priorEnd))
                || (i + 1 < dialogue.count && (1..<200).contains(neighbors.nextStart[i] - proposal.endMs))
            let review = Assessment(
                cue: cue, start: proposal.startMs, end: proposal.endMs, cuts: cuts, speech: speech,
                tolerance: options.speechToleranceMs, overlap: overlapRisk, flicker: flickerRisk,
                readingSpeedPreset: timing.readingSpeedPreset
            )
            let confidence: TimingSuggestionConfidence
            let safe = !overlapRisk && !cuts.crosses(proposal.startMs, proposal.endMs)
            if !safe || review.status == .poor {
                confidence = .low
            } else if hasSnap && !extendedForReading && proposal.startMs == snap.startMs &&
                        proposal.endMs == snap.endMs && review.status == .good {
                confidence = .high
            } else {
                confidence = .medium
            }
            priorEnd = max(priorEnd, line.endMs, proposal.endMs)
            results[line.index] = TimingAuditResult(
                cue: cue, status: assessment.status, issues: assessment.issues,
                signReason: nil, signGroupID: nil, suggestedStartMs: proposal.startMs,
                suggestedEndMs: proposal.endMs, suggestionConfidence: confidence, safeRange: safe
            )
        }

        return try cues.indices.map { index in
            try Task.checkCancellation()
            if let result = results[index] { return result }
            let cue = cues[index]
            return TimingAuditResult(
                cue: cue, status: .ignoredSign, issues: [],
                signReason: groups[index] == nil ? reasons[index] : "Motion-tracked sign",
                signGroupID: groups[index], suggestedStartMs: cue.startMs,
                suggestedEndMs: cue.endMs, suggestionConfidence: .low, safeRange: false
            )
        }
    }
}

private struct Neighborhood {
    var previousEnd: [Int] = []
    var nextStart: [Int] = []
    var flickers = Set<Int>()

    init(_ lines: [ExportableSubtitleCue]) throws {
        // A long dialogue line can enclose many short lines.
        var longest: Int?
        for i in lines.indices {
            try Task.checkCancellation()
            let line = lines[i]
            let end = longest.map { lines[$0].endMs } ?? 0
            previousEnd.append(end)
            nextStart.append(i + 1 < lines.count ? lines[i + 1].startMs : SubtitleTime.limit)
            if let previous = longest {
                let gap = line.startMs - end
                if (1..<200).contains(gap) {
                    flickers.insert(previous)
                    flickers.insert(i)
                }
            }
            if line.endMs > end { longest = i }
        }
    }
}

private struct Assessment {
    var status: TimingAuditStatus = .good
    var issues: [String] = []

    init(
        cue: TimingAuditCueInput, start: Int, end: Int, cuts: Timeline, speech: Timeline,
        tolerance: Int, overlap: Bool, flicker: Bool,
        readingSpeedPreset: ReadingSpeedPreset = .standard
    ) {
        let duration = end - start
        if duration < 500 { issues.append("Flash under 500 ms.") }
        let bleed = cuts.crosses(start, end)
        let allowance = overlap || bleed ? 0 : FansubAutoTimingEngine.readingLeewayMs(
            text: cue.text, durationMs: duration, preset: readingSpeedPreset
        )
        let cps = Double(cue.text.lazy.filter { !$0.isNewline }.count) * 1000 / Double(duration + allowance)
        let poorLimit = readingSpeedPreset.poorCPS
        let warnLimit = readingSpeedPreset.warningCPS
        if cps > poorLimit { issues.append("Reading speed above \(Int(poorLimit)) CPS.") }
        if overlap { issues.append("Dialogue overlaps another cue.") }
        if bleed { issues.append("Dialogue crosses a scene cut.") }
        if !issues.isEmpty { status = .poor }

        if cps > warnLimit && cps <= poorLimit { issues.append("Reading speed above \(Int(warnLimit)) CPS.") }
        if flicker { issues.append("Flicker gap under 200 ms.") }
        if let onset = speech.nearest(start), abs(onset - start) > tolerance && abs(onset - start) - tolerance > allowance {
            issues.append("Speech starts \(abs(onset - start)) ms \(onset < start ? "earlier" : "later").")
        }
        if status == .good && !issues.isEmpty { status = .questionable }
    }
}
