import Foundation

// MARK: - 12-21a Subtitle Coverage Inspector & Subtitle Timing Heatmap

/// The 7 synchronized horizontal coverage lanes in the Subtitle Coverage Inspector.
public enum CoverageLaneKind: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case speech
    case dialogueOCR = "dialogue_ocr"
    case embeddedSubtitles = "embedded_subtitles"
    case broadcastCC = "broadcast_cc"
    case signsAndTypesets = "signs_and_typesets"
    case soundEvents = "sound_events"
    case uncoveredGaps = "uncovered_gaps"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .speech: "Speech (STT)"
        case .dialogueOCR: "Dialogue"
        case .embeddedSubtitles: "Embedded"
        case .broadcastCC: "Broadcast CC"
        case .signsAndTypesets: "Signs"
        case .soundEvents: "Sound Events"
        case .uncoveredGaps: "Uncovered Gaps"
        }
    }

    public var symbol: String {
        switch self {
        case .speech: "waveform"
        case .dialogueOCR: "captions.bubble"
        case .embeddedSubtitles: "doc.text"
        case .broadcastCC: "antenna.radiowaves.left.and.right"
        case .signsAndTypesets: "signpost.right"
        case .soundEvents: "ear"
        case .uncoveredGaps: "exclamationmark.triangle"
        }
    }
}

public enum CoverageSegmentSeverity: String, CaseIterable, Codable, Equatable, Sendable {
    case normal
    case info
    case warning
    case critical
}

/// One time-aligned block rendered inside a coverage lane.
public struct CoverageLaneSegment: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var lane: CoverageLaneKind
    public var startMs: Int
    public var endMs: Int
    public var label: String
    public var detail: String?
    public var maskedBySignCount: Int?
    public var severity: CoverageSegmentSeverity

    public var midpointMs: Int {
        startMs + max(0, endMs - startMs) / 2
    }

    public var durationMs: Int {
        max(0, endMs - startMs)
    }

    public init(
        id: UUID = UUID(),
        lane: CoverageLaneKind,
        startMs: Int,
        endMs: Int,
        label: String,
        detail: String? = nil,
        maskedBySignCount: Int? = nil,
        severity: CoverageSegmentSeverity = .normal
    ) {
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart + 1, endMs)
        self.id = id
        self.lane = lane
        self.startMs = safeStart
        self.endMs = safeEnd
        self.label = label
        self.detail = detail
        self.maskedBySignCount = maskedBySignCount
        self.severity = severity
    }
}

/// Pure-Swift cue input consumed by `SubtitleCoverageInspectorEngine` and `SubtitleTimingHeatmapEngine`.
public struct CoverageCueInput: Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var zone: ZoneKind
    public var isTypeset: Bool
    public var isNoise: Bool

    public init(
        id: UUID = UUID(),
        startMs: Int,
        endMs: Int,
        text: String,
        zone: ZoneKind = .bottom,
        isTypeset: Bool = false,
        isNoise: Bool = false
    ) {
        let safeStart = max(0, startMs)
        let safeEnd = max(safeStart + 1, endMs)
        self.id = id
        self.startMs = safeStart
        self.endMs = safeEnd
        self.text = text
        self.zone = zone
        self.isTypeset = isTypeset
        self.isNoise = isNoise
    }
}

/// Complete input snapshot for building a synchronized 7-lane coverage report.
public struct SubtitleCoverageInput: Equatable, Sendable {
    public var durationMs: Int
    public var speechSegments: [CachedSTTSegment]
    public var dialogueCues: [CoverageCueInput]
    public var embeddedCues: [CoverageCueInput]
    public var broadcastCCCues: [BroadcastCaptionCue]
    public var soundEvents: [SoundEventCue]
    public var gapThresholdMs: Int

    public init(
        durationMs: Int,
        speechSegments: [CachedSTTSegment] = [],
        dialogueCues: [CoverageCueInput] = [],
        embeddedCues: [CoverageCueInput] = [],
        broadcastCCCues: [BroadcastCaptionCue] = [],
        soundEvents: [SoundEventCue] = [],
        gapThresholdMs: Int = 1_000
    ) {
        self.durationMs = max(0, durationMs)
        self.speechSegments = speechSegments
        self.dialogueCues = dialogueCues
        self.embeddedCues = embeddedCues
        self.broadcastCCCues = broadcastCCCues
        self.soundEvents = soundEvents
        self.gapThresholdMs = max(250, gapThresholdMs)
    }
}

/// Synchronized 7-lane subtitle coverage report produced by `SubtitleCoverageInspectorEngine`.
public struct SubtitleCoverageReport: Equatable, Codable, Sendable {
    public var durationMs: Int
    public var lanes: [CoverageLaneKind: [CoverageLaneSegment]]
    public var uncoveredGaps: [MissingLineGap]
    public var speechCoveredFraction: Double
    public var maskedBySignGapCount: Int

    public func segments(for lane: CoverageLaneKind) -> [CoverageLaneSegment] {
        lanes[lane] ?? []
    }

    public init(
        durationMs: Int,
        lanes: [CoverageLaneKind: [CoverageLaneSegment]],
        uncoveredGaps: [MissingLineGap],
        speechCoveredFraction: Double,
        maskedBySignGapCount: Int
    ) {
        self.durationMs = durationMs
        self.lanes = lanes
        self.uncoveredGaps = uncoveredGaps
        self.speechCoveredFraction = speechCoveredFraction
        self.maskedBySignGapCount = maskedBySignGapCount
    }
}

public enum SubtitleCoverageInspectorEngine: Sendable {
    public static func analyze(_ input: SubtitleCoverageInput) -> SubtitleCoverageReport {
        let validDialogue = input.dialogueCues.filter { !$0.isNoise && $0.endMs > $0.startMs }
        let dialogueOnly = validDialogue.filter { !$0.isTypeset }
        let signsOnly = validDialogue.filter(\.isTypeset)

        // Reuse MissingLineDetector so uncovered speech gaps and `maskedBySignCount` match Stage 1/2 exactly.
        let stage1Proxy: [CachedStage1Cue] = validDialogue.enumerated().map { idx, cue in
            CachedStage1Cue(
                id: cue.id,
                index: idx + 1,
                startMs: cue.startMs,
                endMs: cue.endMs,
                zone: cue.zone,
                rawText: cue.text,
                isTypeset: cue.isTypeset,
                isNoise: cue.isNoise
            )
        }
        let gaps = MissingLineDetector.detectGaps(
            sttSegments: input.speechSegments,
            ocrCues: stage1Proxy,
            thresholdMs: input.gapThresholdMs
        )

        let speechSegments = input.speechSegments
            .filter { $0.endMs > $0.startMs && !MissingLineDetector.isNonSpeechOrHallucination($0.text) }
            .sorted { $0.startMs < $1.startMs }
            .map { seg in
                CoverageLaneSegment(
                    id: seg.id,
                    lane: .speech,
                    startMs: seg.startMs,
                    endMs: seg.endMs,
                    label: seg.text,
                    detail: seg.speakerLabel
                )
            }

        let dialogueSegments = dialogueOnly
            .sorted { $0.startMs < $1.startMs }
            .map { cue in
                CoverageLaneSegment(
                    id: cue.id,
                    lane: .dialogueOCR,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    label: visiblePlainText(cue.text)
                )
            }

        let embeddedSegments = input.embeddedCues
            .filter { !$0.isNoise && $0.endMs > $0.startMs }
            .sorted { $0.startMs < $1.startMs }
            .map { cue in
                CoverageLaneSegment(
                    id: cue.id,
                    lane: .embeddedSubtitles,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    label: visiblePlainText(cue.text)
                )
            }

        let ccSegments = input.broadcastCCCues
            .sorted { $0.startMs < $1.startMs }
            .map { cc in
                CoverageLaneSegment(
                    id: cc.id,
                    lane: .broadcastCC,
                    startMs: cc.startMs,
                    endMs: cc.endMs,
                    label: cc.text,
                    detail: cc.standard.title,
                    severity: .info
                )
            }

        let signSegments = signsOnly
            .sorted { $0.startMs < $1.startMs }
            .map { sign -> CoverageLaneSegment in
                let overlapsGap = gaps.contains { $0.startMs < sign.endMs && $0.endMs > sign.startMs }
                return CoverageLaneSegment(
                    id: sign.id,
                    lane: .signsAndTypesets,
                    startMs: sign.startMs,
                    endMs: sign.endMs,
                    label: visiblePlainText(sign.text),
                    detail: overlapsGap ? "Sign overlaps uncovered speech gap" : nil,
                    severity: overlapsGap ? .warning : .normal
                )
            }

        let soundSegments = input.soundEvents
            .sorted { $0.startMs < $1.startMs }
            .map { event in
                CoverageLaneSegment(
                    id: event.id,
                    lane: .soundEvents,
                    startMs: event.startMs,
                    endMs: event.endMs,
                    label: event.sdhLabel,
                    detail: "\(Int((event.confidence * 100.0).rounded()))% confidence",
                    severity: .info
                )
            }

        let gapSegments = gaps.map { gap in
            let masked = gap.maskedBySignCount ?? 0
            let detail = masked > 0
                ? "Masked by \(masked) overlapping \(masked == 1 ? "sign" : "signs")"
                : "Spoken dialogue missing subtitle coverage"
            return CoverageLaneSegment(
                id: gap.id,
                lane: .uncoveredGaps,
                startMs: gap.startMs,
                endMs: gap.endMs,
                label: gap.sttText.isEmpty ? "Uncovered Speech" : gap.sttText,
                detail: detail,
                maskedBySignCount: gap.maskedBySignCount,
                severity: masked > 0 ? .critical : .warning
            )
        }

        // Compute total effective duration.
        let inferredEnd = [
            input.durationMs,
            speechSegments.map(\.endMs).max() ?? 0,
            dialogueSegments.map(\.endMs).max() ?? 0,
            embeddedSegments.map(\.endMs).max() ?? 0,
            ccSegments.map(\.endMs).max() ?? 0,
            signSegments.map(\.endMs).max() ?? 0,
            soundSegments.map(\.endMs).max() ?? 0,
        ].max() ?? 0

        // Compute speech coverage ratio.
        let totalSpeechMs = speechSegments.reduce(0) { $0 + $1.durationMs }
        let uncoveredMs = gaps.reduce(0) { $0 + $1.durationMs }
        let coveredFraction: Double = totalSpeechMs > 0
            ? min(1.0, max(0.0, Double(max(0, totalSpeechMs - uncoveredMs)) / Double(totalSpeechMs)))
            : (dialogueSegments.isEmpty ? 0.0 : 1.0)

        let maskedGapCount = gaps.count { ($0.maskedBySignCount ?? 0) > 0 }

        let lanes: [CoverageLaneKind: [CoverageLaneSegment]] = [
            .speech: speechSegments,
            .dialogueOCR: dialogueSegments,
            .embeddedSubtitles: embeddedSegments,
            .broadcastCC: ccSegments,
            .signsAndTypesets: signSegments,
            .soundEvents: soundSegments,
            .uncoveredGaps: gapSegments,
        ]

        return SubtitleCoverageReport(
            durationMs: max(1, inferredEnd),
            lanes: lanes,
            uncoveredGaps: gaps,
            speechCoveredFraction: coveredFraction,
            maskedBySignGapCount: maskedGapCount
        )
    }

    fileprivate static func visiblePlainText(_ raw: String) -> String {
        ASSTextLexer.visibleLines(raw)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }
}

// MARK: - Subtitle Timing Heatmap Engine

public enum TimingHeatmapMetricMode: String, CaseIterable, Identifiable, Codable, Equatable, Hashable, Sendable {
    case combined
    case cpsPressure = "cps_pressure"
    case durationAnomalies = "duration_anomalies"
    case overlapDensity = "overlap_density"
    case cueDensity = "cue_density"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .combined: "All Timing"
        case .cpsPressure: "CPS Pressure"
        case .durationAnomalies: "Duration"
        case .overlapDensity: "Overlaps"
        case .cueDensity: "Cue Density"
        }
    }
}

public enum TimingHeatmapSeverityTier: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case calm
    case elevated
    case hot
    case critical

    public var title: String {
        switch self {
        case .calm: "Calm"
        case .elevated: "Elevated"
        case .hot: "Hot"
        case .critical: "Critical"
        }
    }

    public static func tier(for score: Double) -> TimingHeatmapSeverityTier {
        if score >= 0.80 { return .critical }
        if score >= 0.55 { return .hot }
        if score >= 0.25 { return .elevated }
        return .calm
    }
}

public struct TimingHeatmapBucket: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: Int
    public var startMs: Int
    public var endMs: Int
    public var midpointMs: Int
    public var score: Double
    public var severity: TimingHeatmapSeverityTier
    public var cueCount: Int
    public var peakCPS: Double
    public var overlapCount: Int
    public var shortDurationCount: Int
    public var longDurationCount: Int
    public var cpsScore: Double
    public var durationScore: Double
    public var overlapScore: Double
    public var densityScore: Double

    public var tooltipSummary: String {
        var parts: [String] = [
            "\(WaveformTimeFormat.clock(startMs))–\(WaveformTimeFormat.clock(endMs))",
            "\(cueCount) \(cueCount == 1 ? "cue" : "cues")",
        ]
        if peakCPS > 0 {
            parts.append(String(format: "Peak %.1f CPS", peakCPS))
        }
        if overlapCount > 0 {
            parts.append("\(overlapCount) \(overlapCount == 1 ? "overlap" : "overlaps")")
        }
        if shortDurationCount > 0 {
            parts.append("\(shortDurationCount) short (<0.8 s)")
        }
        if longDurationCount > 0 {
            parts.append("\(longDurationCount) long (>7 s)")
        }
        return parts.joined(separator: " · ")
    }

    public init(
        id: Int,
        startMs: Int,
        endMs: Int,
        score: Double,
        severity: TimingHeatmapSeverityTier,
        cueCount: Int,
        peakCPS: Double,
        overlapCount: Int,
        shortDurationCount: Int,
        longDurationCount: Int,
        cpsScore: Double,
        durationScore: Double,
        overlapScore: Double,
        densityScore: Double
    ) {
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.midpointMs = startMs + max(0, endMs - startMs) / 2
        self.score = score
        self.severity = severity
        self.cueCount = cueCount
        self.peakCPS = peakCPS
        self.overlapCount = overlapCount
        self.shortDurationCount = shortDurationCount
        self.longDurationCount = longDurationCount
        self.cpsScore = cpsScore
        self.durationScore = durationScore
        self.overlapScore = overlapScore
        self.densityScore = densityScore
    }
}

public struct TimingHeatmapReport: Equatable, Codable, Sendable {
    public var durationMs: Int
    public var bucketCount: Int
    public var cpsCeiling: Double
    public var metricMode: TimingHeatmapMetricMode
    public var buckets: [TimingHeatmapBucket]

    public var peakBucket: TimingHeatmapBucket? {
        buckets.max { $0.score < $1.score }
    }

    public var hotBucketCount: Int {
        buckets.count { $0.severity == .hot }
    }

    public var criticalBucketCount: Int {
        buckets.count { $0.severity == .critical }
    }

    public init(
        durationMs: Int,
        bucketCount: Int,
        cpsCeiling: Double,
        metricMode: TimingHeatmapMetricMode,
        buckets: [TimingHeatmapBucket]
    ) {
        self.durationMs = durationMs
        self.bucketCount = bucketCount
        self.cpsCeiling = cpsCeiling
        self.metricMode = metricMode
        self.buckets = buckets
    }
}

public enum SubtitleTimingHeatmapEngine: Sendable {
    public static let defaultBucketCount = 120
    public static let shortDurationThresholdMs = 800
    public static let longDurationThresholdMs = 7_000

    public static func compute(
        cues: [CoverageCueInput],
        durationMs: Int,
        bucketCount: Int = defaultBucketCount,
        cpsCeiling: Double = 20.0,
        metricMode: TimingHeatmapMetricMode = .combined
    ) -> TimingHeatmapReport {
        let dialogue = cues
            .filter { !$0.isNoise && !$0.isTypeset && $0.endMs > $0.startMs }
            .sorted {
                if $0.startMs != $1.startMs { return $0.startMs < $1.startMs }
                return $0.endMs < $1.endMs
            }

        let effectiveDuration = max(1, max(durationMs, dialogue.map(\.endMs).max() ?? 0))
        let count = min(max(1, bucketCount), 600)
        let safeCPSCeiling = max(8.0, cpsCeiling.isFinite ? cpsCeiling : 20.0)

        struct BucketAccumulator {
            var cueCount = 0
            var peakCPS: Double = 0
            var overlapCount = 0
            var shortCount = 0
            var longCount = 0
            var severeDurationBoost: Double = 0
        }

        var accumulators = Array(repeating: BucketAccumulator(), count: count)
        let bucketSpan = Double(effectiveDuration) / Double(count)

        func bucketRange(startMs: Int, endMs: Int) -> ClosedRange<Int> {
            let b0 = min(count - 1, max(0, Int((Double(startMs) / bucketSpan).rounded(.down))))
            let b1 = min(count - 1, max(b0, Int((Double(max(startMs, endMs - 1)) / bucketSpan).rounded(.down))))
            return b0...b1
        }

        // 1. Score individual cues (CPS, duration anomalies, cue density).
        for cue in dialogue {
            let durMs = max(1, cue.endMs - cue.startMs)
            let visible = SubtitleCoverageInspectorEngine.visiblePlainText(cue.text)
            let charCount = visible.count
            let cps = Double(charCount) / max(0.1, Double(durMs) / 1000.0)
            let isShort = durMs < shortDurationThresholdMs
            let isLong = durMs > longDurationThresholdMs
            let severeBoost: Double = (durMs < 500 || durMs > 10_000) ? 0.35 : 0.0

            for idx in bucketRange(startMs: cue.startMs, endMs: cue.endMs) {
                accumulators[idx].cueCount += 1
                if cps > accumulators[idx].peakCPS {
                    accumulators[idx].peakCPS = cps
                }
                if isShort { accumulators[idx].shortCount += 1 }
                if isLong { accumulators[idx].longCount += 1 }
                if severeBoost > accumulators[idx].severeDurationBoost {
                    accumulators[idx].severeDurationBoost = severeBoost
                }
            }
        }

        // 2. Score pairwise dialogue overlaps (same-zone or overlapping dialogue cues).
        for i in dialogue.indices {
            let a = dialogue[i]
            var j = i + 1
            while j < dialogue.count && dialogue[j].startMs < a.endMs {
                let b = dialogue[j]
                let overlapStart = max(a.startMs, b.startMs)
                let overlapEnd = min(a.endMs, b.endMs)
                if overlapEnd > overlapStart {
                    for idx in bucketRange(startMs: overlapStart, endMs: overlapEnd) {
                        accumulators[idx].overlapCount += 1
                    }
                }
                j += 1
            }
        }

        // 3. Finalize normalized 0.0...1.0 bucket scores and severity tiers.
        var buckets: [TimingHeatmapBucket] = []
        buckets.reserveCapacity(count)

        for idx in 0..<count {
            let acc = accumulators[idx]
            let startMs = Int((Double(idx) * bucketSpan).rounded())
            let endMs = idx == count - 1
                ? effectiveDuration
                : max(startMs + 1, Int((Double(idx + 1) * bucketSpan).rounded()))
            let windowSec = max(0.5, Double(endMs - startMs) / 1000.0)

            let cpsLow = safeCPSCeiling * 0.85
            let cpsHigh = safeCPSCeiling * 1.60
            let cpsScore = acc.peakCPS <= cpsLow
                ? 0.0
                : min(1.0, (acc.peakCPS - cpsLow) / max(1.0, cpsHigh - cpsLow))

            let anomalyCount = acc.shortCount + acc.longCount
            let durationScore = anomalyCount == 0
                ? 0.0
                : min(1.0, Double(anomalyCount) * 0.45 + acc.severeDurationBoost)

            let overlapScore = acc.overlapCount == 0
                ? 0.0
                : min(1.0, 0.35 + Double(acc.overlapCount) * 0.30)

            let cuesPer10Sec = (Double(acc.cueCount) / windowSec) * 10.0
            let densityScore = (acc.cueCount < 3 || cuesPer10Sec <= 2.5)
                ? 0.0
                : min(1.0, (cuesPer10Sec - 2.5) / 6.0)

            let score: Double = switch metricMode {
            case .cpsPressure: cpsScore
            case .durationAnomalies: durationScore
            case .overlapDensity: overlapScore
            case .cueDensity: densityScore
            case .combined:
                min(
                    1.0,
                    max(
                        max(cpsScore, durationScore),
                        max(overlapScore, densityScore * 0.85)
                    )
                )
            }

            buckets.append(
                TimingHeatmapBucket(
                    id: idx,
                    startMs: startMs,
                    endMs: endMs,
                    score: score,
                    severity: TimingHeatmapSeverityTier.tier(for: score),
                    cueCount: acc.cueCount,
                    peakCPS: acc.peakCPS,
                    overlapCount: acc.overlapCount,
                    shortDurationCount: acc.shortCount,
                    longDurationCount: acc.longCount,
                    cpsScore: cpsScore,
                    durationScore: durationScore,
                    overlapScore: overlapScore,
                    densityScore: densityScore
                )
            )
        }

        return TimingHeatmapReport(
            durationMs: effectiveDuration,
            bucketCount: count,
            cpsCeiling: safeCPSCeiling,
            metricMode: metricMode,
            buckets: buckets
        )
    }
}
