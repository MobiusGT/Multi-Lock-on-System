import Foundation

// MARK: - 21q (S-181) Per-Line Retry Overrides & Line-Level Suspect / Overlap Detection

/// One-off per-line (or failed-line) retry override. Never mutates saved global `KaraokePipelineConfiguration`.
public struct KaraokeTimingRetryOverride: Equatable, Sendable {
    /// Explicit aligner override (`nil` keeps the active pipeline/language aligner).
    public var aligner: KaraokeAlignerModel?
    /// `true` forces vocal isolation on; `false` forces raw mix; `nil` keeps the active pipeline setting.
    public var isolatesVocals: Bool?
    /// Explicit vocal separator to use when `isolatesVocals == true`.
    public var vocalIsolationModel: KaraokeVocalIsolationModel?
    /// Optional de-reverb model paired with `vocalIsolationModel` (for reusing a cached episode stem).
    public var dereverbModel: KaraokeDereverbModel?

    public init(
        aligner: KaraokeAlignerModel? = nil,
        isolatesVocals: Bool? = nil,
        vocalIsolationModel: KaraokeVocalIsolationModel? = nil,
        dereverbModel: KaraokeDereverbModel? = nil
    ) {
        self.aligner = aligner
        self.isolatesVocals = isolatesVocals
        self.vocalIsolationModel = vocalIsolationModel
        self.dereverbModel = dereverbModel
    }

    public var isDefault: Bool {
        aligner == nil && isolatesVocals == nil && vocalIsolationModel == nil && dereverbModel == nil
    }

    /// Plain-English undo action name describing the chosen retry mode.
    public func actionName(isBatch: Bool = false) -> String {
        if let aligner {
            return "Retry with \(aligner.retryLabel)"
        }
        if isolatesVocals == true {
            return "Retry on Isolated Vocals"
        }
        if isolatesVocals == false {
            return "Retry on Raw Mix"
        }
        return isBatch ? "Retry Failed Lines" : "Retry Line"
    }
}

/// Pure availability snapshot driving the compact **Retry Timing** menu in Karaoke and Sub Review.
public struct KaraokeTimingRetryAvailability: Equatable, Sendable {
    public var activeAligner: KaraokeAlignerModel
    public var otherAligner: KaraokeAlignerModel
    public var isOtherAlignerInstalled: Bool
    public var preferredSeparator: KaraokeVocalIsolationModel?
    public var hasExistingDryStem: Bool
    public var showsRetryOnIsolatedVocals: Bool
    public var showsRetryOnRawMix: Bool

    public var canRetryOnIsolatedVocals: Bool {
        preferredSeparator != nil || hasExistingDryStem
    }

    public var otherAlignerMenuTitle: String {
        isOtherAlignerInstalled
            ? "Retry with \(otherAligner.retryLabel)"
            : "Retry with \(otherAligner.retryLabel) (Not Installed)"
    }

    public var otherAlignerHelp: String {
        if isOtherAlignerInstalled {
            return "Retry timing with \(otherAligner.title) for this retry only, without changing Settings → Karaoke Pipeline (undo with ⌘Z)"
        }
        return "Download \(otherAligner.title) in Settings → Dependencies → Karaoke Models to enable one-off retries."
    }

    public var isolatedVocalsMenuTitle: String {
        canRetryOnIsolatedVocals
            ? "Retry on Isolated Vocals"
            : "Retry on Isolated Vocals (Not Installed)"
    }

    public var isolatedVocalsHelp: String {
        if hasExistingDryStem {
            return "Retry timing using this episode's cached isolated vocals without changing your saved Vocal Isolation setting (undo with ⌘Z)"
        }
        if let sep = preferredSeparator {
            return "Isolate vocals for this span with \(sep.title) and retry timing without changing your saved Vocal Isolation setting (undo with ⌘Z)"
        }
        return "Install a Vocal Separation model in Settings → Dependencies → Karaoke Models to retry on isolated vocals."
    }

    public var rawMixHelp: String {
        "Retry timing on the raw mix for this retry only, without changing your saved Vocal Isolation setting (undo with ⌘Z)"
    }
}

extension KaraokePipelineConfiguration {
    /// Returns whether `repoID` is downloaded and verified on disk (and not currently downloading).
    public static func isModelVerified(
        repoID: String,
        in statuses: [LocalModelStatus],
        downloadingModelID: String? = nil
    ) -> Bool {
        guard let status = statuses.first(where: { $0.spec.repoID.caseInsensitiveCompare(repoID) == .orderedSame }) else {
            return false
        }
        return status.presence == .verified && status.spec.id != downloadingModelID
    }

    /// All vocal separation models (excluding `.rawMix`) that are downloaded and verified on disk.
    public static func installedVocalSeparators(
        in statuses: [LocalModelStatus],
        downloadingModelID: String? = nil
    ) -> [KaraokeVocalIsolationModel] {
        KaraokeVocalIsolationModel.allCases.filter { model in
            guard let repo = model.repository else { return false }
            return isModelVerified(repoID: repo, in: statuses, downloadingModelID: downloadingModelID)
        }
    }

    /// Computes retry menu options and model installation state without mutating this configuration.
    public func retryAvailability(
        for texts: [String],
        language: String?,
        statuses: [LocalModelStatus],
        downloadingModelID: String? = nil,
        hasExistingDryStem: Bool = false
    ) -> KaraokeTimingRetryAvailability {
        let active = texts.isEmpty ? aligner : aligner(forSong: texts, language: language)
        let other = active.alternate
        let otherInstalled = Self.isModelVerified(repoID: other.rawValue, in: statuses, downloadingModelID: downloadingModelID)
        let installedSeparators = Self.installedVocalSeparators(in: statuses, downloadingModelID: downloadingModelID)
        let preferredSeparator: KaraokeVocalIsolationModel? = if vocalIsolation != .rawMix, installedSeparators.contains(vocalIsolation) {
            vocalIsolation
        } else {
            installedSeparators.first
        }
        return KaraokeTimingRetryAvailability(
            activeAligner: active,
            otherAligner: other,
            isOtherAlignerInstalled: otherInstalled,
            preferredSeparator: preferredSeparator,
            hasExistingDryStem: hasExistingDryStem,
            showsRetryOnIsolatedVocals: !isolatesVocals || activelyComparesRawAndDry,
            showsRetryOnRawMix: isolatesVocals
        )
    }

    /// Produces a one-off copy of this pipeline with `override` applied. Never mutates saved settings.
    public func applying(
        _ override: KaraokeTimingRetryOverride,
        texts: [String],
        language: String?,
        fallbackSeparator: KaraokeVocalIsolationModel? = nil,
        isDereverbVerified: Bool = false
    ) -> KaraokePipelineConfiguration {
        var effective = self
        if let forcedAligner = override.aligner {
            effective.aligner = forcedAligner
        } else {
            effective.aligner = effective.aligner(forSong: texts, language: language)
        }
        if let isolates = override.isolatesVocals {
            if isolates {
                if let explicit = override.vocalIsolationModel, explicit != .rawMix {
                    effective.vocalIsolation = explicit
                    effective.dereverb = override.dereverbModel
                } else if effective.vocalIsolation == .rawMix, let fallbackSeparator, fallbackSeparator != .rawMix {
                    effective.vocalIsolation = fallbackSeparator
                    effective.dereverb = isDereverbVerified ? effective.dereverb : nil
                } else if !isDereverbVerified {
                    effective.dereverb = nil
                }
                effective.comparesRawAndDry = false
            } else {
                effective.vocalIsolation = .rawMix
                effective.dereverb = nil
                effective.comparesRawAndDry = false
            }
        }
        return effective
    }
}

// MARK: - Line-Level Suspect & Overlap Review Engine

/// Line-level review reasons (never per-syllable tinting, per `21o` findings).
public enum KaraokeTimingReviewReason: String, Codable, Equatable, Hashable, Sendable {
    case overlap
    case alignmentFailed
    case lowConfidence
    case collapsedSyllables
    case outlierWord
}

/// Alignment quality diagnostics for a single line, stored strictly in transient UI/session state.
public struct KaraokeLineAlignmentDiagnostic: Equatable, Sendable {
    public var reasons: [KaraokeTimingReviewReason]
    public var detail: String
    public var meanConfidence: Double?
    public var outlierWordText: String?
    public let suggestedStartShiftMs: Int?
    public let suggestedEndShiftMs: Int?
    public var hasBoundaryShift: Bool { suggestedStartShiftMs != nil || suggestedEndShiftMs != nil }

    public init(
        reasons: [KaraokeTimingReviewReason] = [],
        detail: String = "",
        meanConfidence: Double? = nil,
        outlierWordText: String? = nil,
        suggestedStartShiftMs: Int? = nil,
        suggestedEndShiftMs: Int? = nil
    ) {
        self.reasons = reasons
        self.detail = detail
        self.meanConfidence = meanConfidence
        self.outlierWordText = outlierWordText
        self.suggestedStartShiftMs = suggestedStartShiftMs.flatMap { $0 < 0 ? max(-350, $0) : nil }
        self.suggestedEndShiftMs = suggestedEndShiftMs.flatMap { $0 > 0 ? min(350, $0) : nil }
    }

    public var isSuspect: Bool { !reasons.isEmpty }
    public var isFailure: Bool { reasons.contains(.alignmentFailed) }
}

/// Minimal span descriptor for overlap and jump-queue calculations (works for both `KaraokeLine` and `SubtitleCue`).
public struct KaraokeTimedSpan<ID: Hashable & Sendable>: Equatable, Sendable {
    public var id: ID
    public var startMs: Int
    public var endMs: Int
    public var orderIndex: Int
    /// 22e (S-197): who sings it. Two spans of different lanes may overlap.
    public var lane: String? = nil {
        didSet { lane = KaraokeLine.normalizedLane(lane) }
    }

    public init(id: ID, startMs: Int, endMs: Int, orderIndex: Int = 0, lane: String? = nil) {
        self.lane = KaraokeLine.normalizedLane(lane)
        self.id = id
        self.startMs = startMs
        self.endMs = endMs
        self.orderIndex = orderIndex
    }
}

/// Combined line-level review flag surfaced by the **Suspect Lines** jump bar and line header badges.
public struct KaraokeTimingReviewFlag<ID: Hashable & Sendable>: Equatable, Identifiable, Sendable {
    public var id: ID
    public var startMs: Int
    public var orderIndex: Int
    public var isOverlapping: Bool
    public var diagnostic: KaraokeLineAlignmentDiagnostic?

    public init(
        id: ID,
        startMs: Int,
        orderIndex: Int,
        isOverlapping: Bool,
        diagnostic: KaraokeLineAlignmentDiagnostic? = nil
    ) {
        self.id = id
        self.startMs = startMs
        self.orderIndex = orderIndex
        self.isOverlapping = isOverlapping
        self.diagnostic = diagnostic
    }

    public var isSuspect: Bool { diagnostic?.isSuspect == true }
    public var isFlagged: Bool { isOverlapping || isSuspect }

    public var badgeTitle: String {
        if isOverlapping && isSuspect { return "Overlap · Suspect" }
        if isOverlapping { return "Overlap" }
        return "Suspect"
    }

    public var reasonSummary: String {
        var parts: [String] = []
        if isOverlapping {
            parts.append("Overlaps another line in this song")
        }
        if let detail = diagnostic?.detail, !detail.isEmpty {
            parts.append(detail)
        }
        return parts.joined(separator: " · ")
    }
}

/// Pure, deterministic line-level overlap detector, suspect-line classifier, and jump-queue helper.
public enum KaraokeTimingReviewEngine: Sendable {
    /// Accepted alignments (`>= 0.25` in `KaraokeAlignmentQualityPolicy`) below 30% mean confidence
    /// are surfaced as line-level **Suspect** flags for quick human review without rejecting them.
    public static let lowLineConfidenceThreshold: Double = 0.30
    /// Thresholds for flagging a single low-confidence outlier word between strong neighbors
    /// (e.g. anime ateji like 運命/sadame) without noisy per-syllable heuristics.
    public static let outlierWordMaxConfidence: Double = 0.35
    public static let strongNeighborMinConfidence: Double = 0.65
    public static let outlierMinConfidenceDrop: Double = 0.30

    /// Flags every span that strictly overlaps another positive-duration span (`a.startMs < b.endMs && b.startMs < a.endMs`).
    /// Touching edges (`a.endMs == b.startMs`) and zero-width spans (`startMs == endMs`) are never flagged.
    /// 22e (S-197): Neither are two spans whose lanes are both set and differ, which are a duet. A span without a lane still
    /// overlaps every other one, because nobody said that it belongs to another singer.
    public static func overlappingIDs<ID: Hashable & Sendable>(in spans: [KaraokeTimedSpan<ID>]) -> Set<ID> {
        let valid = spans
            .filter { $0.endMs > $0.startMs }
            .sorted { ($0.startMs, $0.endMs, $0.orderIndex) < ($1.startMs, $1.endMs, $1.orderIndex) }
        let lanes = Set(valid.compactMap(\.lane))
        guard lanes.count > 1 else { return overlappingIDs(sorted: valid) }
        return lanes.reduce(into: []) { found, lane in
            found.formUnion(overlappingIDs(sorted: valid.filter { $0.lane == nil || $0.lane == lane }))
        }
    }

    private static func overlappingIDs<ID: Hashable & Sendable>(sorted valid: [KaraokeTimedSpan<ID>]) -> Set<ID> {
        var overlapping: Set<ID> = []
        var maxEnd = Int.min
        var maxEndID: ID?
        for span in valid {
            if let prevID = maxEndID, span.startMs < maxEnd {
                overlapping.insert(prevID)
                overlapping.insert(span.id)
            }
            if span.endMs > maxEnd {
                maxEnd = span.endMs
                maxEndID = span.id
            }
        }
        return overlapping
    }

    /// Groups sung-syllable indices (`0..<sungCount`, matching worker `syllables`) into words for a `KaraokeLine`.
    public static func wordGroups(for line: KaraokeLine) -> [[Int]] {
        let sungIndices = line.syllables.indices.filter { line.syllables[$0].moraCount > 0 }
        let targetIndices = sungIndices.isEmpty ? Array(line.syllables.indices) : sungIndices
        guard !targetIndices.isEmpty else { return [] }

        var groups: [[Int]] = []
        var current: [Int] = []
        var previousLineIndex: Int?
        for (sungOffset, lineIdx) in targetIndices.enumerated() {
            let syllable = line.syllables[lineIdx]
            let hadGapSpace: Bool = {
                guard let prev = previousLineIndex, lineIdx > prev + 1 else { return false }
                return ((prev + 1)..<lineIdx).contains { idx in
                    line.syllables[idx].text.contains(where: \.isWhitespace) || line.syllables[idx].spaceBefore
                }
            }()
            if !current.isEmpty, syllable.spaceBefore || hadGapSpace {
                groups.append(current)
                current = []
            }
            current.append(sungOffset)
            previousLineIndex = lineIdx
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    /// Groups raw syllable strings (such as `KaraokeSyllabifier.split` output) into words by whitespace boundaries.
    public static func wordGroups(forRawSyllables rawSyllables: [String]) -> [[Int]] {
        guard !rawSyllables.isEmpty else { return [] }
        var groups: [[Int]] = []
        var current: [Int] = []
        for (idx, raw) in rawSyllables.enumerated() {
            let startsWithSpace = raw.first?.isWhitespace == true
            let endsWithSpace = raw.last?.isWhitespace == true
            if startsWithSpace, !current.isEmpty {
                groups.append(current)
                current = []
            }
            current.append(idx)
            if endsWithSpace {
                groups.append(current)
                current = []
            }
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    /// Evaluates an accepted forced-alignment result for line-level suspect flags:
    /// low line confidence, any collapsed/zero-duration syllable, or a single low-confidence outlier word
    /// between strong neighbors ("Check lyrics or reading").
    public static func evaluateAlignment(
        result: WorkerAlignKaraokeSyllablesResult,
        durations: [Int],
        wordGroups: [[Int]]
    ) -> KaraokeLineAlignmentDiagnostic {
        let ratedIndices = result.syllables.indices.filter {
            !result.syllables[$0].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !ratedIndices.isEmpty else { return KaraokeLineAlignmentDiagnostic() }

        var reasons: [KaraokeTimingReviewReason] = []
        var notes: [String] = []

        let confidences = ratedIndices.compactMap { result.syllables[$0].confidence }.filter(\.isFinite)
        let meanConfidence: Double? = confidences.isEmpty ? nil : confidences.reduce(0, +) / Double(confidences.count)
        if let mean = meanConfidence, mean < lowLineConfidenceThreshold {
            reasons.append(.lowConfidence)
            let pct = Int((mean * 100).rounded())
            notes.append("Low line alignment confidence (\(pct)%)")
        }

        var before = 0, after = 0, unexplained = 0
        var readings: [String] = []
        for idx in ratedIndices {
            let span = result.syllables[idx]
            let dur = durations.indices.contains(idx) ? durations[idx] : 0
            guard dur <= 0 || span.endSeconds <= span.startSeconds else { continue }
            // Worker times have four decimal places. Round away binary noise before
            // rounding the necessary expansion up to the next whole centisecond.
            if span.boundaryClamped == "beforeStart", let raw = span.rawStartSeconds, raw < span.startSeconds {
                before = max(before, expansionMs(span.startSeconds - raw))
            } else if span.boundaryClamped == "afterEnd", let raw = span.rawEndSeconds, raw > span.endSeconds {
                after = max(after, expansionMs(raw - span.endSeconds))
            } else if span.confidence == 0, span.text.contains(where: \.isNumber) {
                readings.append(span.text)
            } else {
                unexplained += 1
            }
        }
        if before > 0 || after > 0 || unexplained > 0 || !readings.isEmpty {
            reasons.append(.collapsedSyllables)
            if before > 0 { notes.append("First syllable started ~\(before) ms before cue start") }
            if after > 0 { notes.append("Last syllable finished ~\(after) ms after cue end") }
            for text in readings { notes.append("Syllable “\(text)” contains digits — set a Sung Reading") }
            if unexplained > 0 {
                notes.append("\(unexplained) \(unexplained == 1 ? "syllable" : "syllables") collapsed to zero duration")
            }
        }

        // Check for a single low-confidence outlier word between strong neighbors (e.g., anime ateji).
        var outlierText: String?
        if wordGroups.count >= 3 {
            struct WordScore {
                let text: String
                let confidence: Double
            }
            let scoredWords: [WordScore] = wordGroups.compactMap { group in
                let valid = group.filter { idx in
                    result.syllables.indices.contains(idx)
                        && !result.syllables[idx].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                let wordConfs = valid.compactMap { result.syllables[$0].confidence }.filter(\.isFinite)
                guard !wordConfs.isEmpty else { return nil }
                let text = valid.map { result.syllables[$0].text.trimmingCharacters(in: .whitespacesAndNewlines) }.joined()
                let mean = wordConfs.reduce(0, +) / Double(wordConfs.count)
                return WordScore(text: text, confidence: mean)
            }
            if scoredWords.count >= 3 {
                var outliers: [WordScore] = []
                for i in 1..<(scoredWords.count - 1) {
                    let cur = scoredWords[i]
                    let left = scoredWords[i - 1]
                    let right = scoredWords[i + 1]
                    let neighborFloor = min(left.confidence, right.confidence)
                    if cur.confidence < outlierWordMaxConfidence,
                       left.confidence >= strongNeighborMinConfidence,
                       right.confidence >= strongNeighborMinConfidence,
                       neighborFloor - cur.confidence >= outlierMinConfidenceDrop {
                        outliers.append(cur)
                    }
                }
                if outliers.count == 1, let outlier = outliers.first {
                    reasons.append(.outlierWord)
                    outlierText = outlier.text
                    let pct = Int((outlier.confidence * 100).rounded())
                    notes.append("Check lyrics or reading near “\(outlier.text)” (\(pct)% confidence between strong neighbors)")
                }
            }
        }

        return KaraokeLineAlignmentDiagnostic(
            reasons: reasons,
            detail: notes.joined(separator: " · "),
            meanConfidence: meanConfidence,
            outlierWordText: outlierText,
            suggestedStartShiftMs: -before,
            suggestedEndShiftMs: after
        )
    }

    private static func expansionMs(_ seconds: Double) -> Int {
        let tenths = (min(seconds, 360_000) * 10_000).rounded()
        return max(1, Int(ceil(tenths / 100))) * 10
    }

    /// Builds a suspect diagnostic for a line whose alignment failed or was rejected by `KaraokeAlignmentQualityPolicy`.
    public static func failedDiagnostic(
        reason: String, keptEarlierTiming: Bool, evidence: KaraokeLineAlignmentDiagnostic? = nil
    ) -> KaraokeLineAlignmentDiagnostic {
        let prefix = keptEarlierTiming
            ? "Alignment failed (kept earlier timing)"
            : "Alignment failed (using estimated timing)"
        if var evidence, evidence.reasons.contains(.collapsedSyllables) {
            evidence.reasons.insert(.alignmentFailed, at: 0)
            evidence.detail = "\(prefix): \(evidence.detail)"
            return evidence
        }
        let cleanReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = cleanReason.isEmpty ? prefix : "\(prefix): \(cleanReason)"
        return KaraokeLineAlignmentDiagnostic(reasons: [.alignmentFailed], detail: detail)
    }

    /// Produces the chronologically ordered queue of non-dismissed overlapping and/or suspect lines.
    public static func orderedFlags<ID: Hashable & Sendable>(
        spans: [KaraokeTimedSpan<ID>],
        diagnostics: [ID: KaraokeLineAlignmentDiagnostic],
        dismissed: Set<ID> = []
    ) -> [KaraokeTimingReviewFlag<ID>] {
        let overlaps = overlappingIDs(in: spans)
        return spans.compactMap { span -> KaraokeTimingReviewFlag<ID>? in
            guard !dismissed.contains(span.id) else { return nil }
            let isOverlapping = overlaps.contains(span.id)
            let diag = diagnostics[span.id].flatMap { $0.isSuspect ? $0 : nil }
            guard isOverlapping || diag != nil else { return nil }
            return KaraokeTimingReviewFlag(
                id: span.id,
                startMs: span.startMs,
                orderIndex: span.orderIndex,
                isOverlapping: isOverlapping,
                diagnostic: diag
            )
        }
        .sorted { ($0.startMs, $0.orderIndex) < ($1.startMs, $1.orderIndex) }
    }

    /// Steps forward (`step > 0`) or backward (`step < 0`) through the ordered suspect queue, wrapping cleanly.
    public static func nextTarget<ID: Hashable & Sendable>(
        in flags: [KaraokeTimingReviewFlag<ID>],
        from currentID: ID?,
        currentPosition: (startMs: Int, orderIndex: Int)? = nil,
        step: Int
    ) -> ID? {
        guard !flags.isEmpty else { return nil }
        if let currentID, let idx = flags.firstIndex(where: { $0.id == currentID }) {
            let count = flags.count
            let nextIdx = ((idx + (step >= 0 ? 1 : -1)) % count + count) % count
            return flags[nextIdx].id
        }
        if let pos = currentPosition {
            if step >= 0 {
                return flags.first { ($0.startMs, $0.orderIndex) > (pos.startMs, pos.orderIndex) }?.id ?? flags.first?.id
            } else {
                return flags.last { ($0.startMs, $0.orderIndex) < (pos.startMs, pos.orderIndex) }?.id ?? flags.last?.id
            }
        }
        return step >= 0 ? flags.first?.id : flags.last?.id
    }
}
