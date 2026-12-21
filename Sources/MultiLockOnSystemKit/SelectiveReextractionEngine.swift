import Foundation

// MARK: - 12-22 Vocal Isolation Mode

/// Opt-in local pre-ASR vocal isolation mode stored per job/preset and included in Stage 1.5's cache key.
public enum VocalIsolationMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case off = "off"
    case spectralVocalFocus = "spectral_vocal_focus"
    case neuralIfInstalled = "neural_if_installed"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: "Off"
        case .spectralVocalFocus: "Spectral Vocal Focus (Local)"
        case .neuralIfInstalled: "Neural (If Installed)"
        }
    }

    public var shortTitle: String {
        switch self {
        case .off: "Off"
        case .spectralVocalFocus: "Spectral Focus"
        case .neuralIfInstalled: "Neural (Local)"
        }
    }

    public var explanation: String {
        switch self {
        case .off:
            "Send the extracted audio track straight to STT without pre-filtering."
        case .spectralVocalFocus:
            "Fast local center-channel and speech-band (85 Hz–8 kHz) filtering to attenuate stereo BGM before STT. Zero downloads or extra dependencies."
        case .neuralIfInstalled:
            "Uses a locally installed audio-separator or demucs binary offline if present on PATH, falling back cleanly to Spectral Vocal Focus with zero silent downloads."
        }
    }
}

// MARK: - 12-22 Selective Re-Extraction Types

/// Supported targeted re-extraction operations that operate strictly on selected cues or a time range.
public enum SelectiveReextractionOperation: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case reOCR = "re_ocr"
    case recaptureFrames = "recapture_frames"
    case rebuildTemporalMedian = "rebuild_temporal_median"
    case reTranscribeSlice = "re_transcribe_slice"
    case reRunQASlice = "re_run_qa_slice"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .reOCR: "Re-OCR (Same / Alternate Engine)"
        case .recaptureFrames: "Recapture Frame(s) + OCR"
        case .rebuildTemporalMedian: "Rebuild Temporal Median + OCR"
        case .reTranscribeSlice: "Re-Transcribe Audio Slice"
        case .reRunQASlice: "Re-Run QA on Selection"
        }
    }

    public var shortTitle: String {
        switch self {
        case .reOCR: "Re-OCR"
        case .recaptureFrames: "Recapture Frames"
        case .rebuildTemporalMedian: "Temporal Median"
        case .reTranscribeSlice: "Re-Transcribe Slice"
        case .reRunQASlice: "Re-Run QA"
        }
    }

    public var symbol: String {
        switch self {
        case .reOCR: "text.viewfinder"
        case .recaptureFrames: "camera.viewfinder"
        case .rebuildTemporalMedian: "square.stack.3d.up"
        case .reTranscribeSlice: "waveform.badge.magnifyingglass"
        case .reRunQASlice: "checkmark.bubble"
        }
    }

    /// Worker operation string sent to `selective_reextract` (frame recapture produces crops in Swift then runs `re_ocr`).
    public var workerOperation: String {
        switch self {
        case .reOCR, .recaptureFrames: "re_ocr"
        case .rebuildTemporalMedian: "rebuild_temporal_median"
        case .reTranscribeSlice: "re_transcribe_slice"
        case .reRunQASlice: "re_run_qa_slice"
        }
    }
}

/// Scope selector for Selective Re-Extraction and Engine Shootout.
public enum SelectiveReextractionTarget: Equatable, Codable, Sendable {
    case cueIDs([UUID])
    case timeRange(startMs: Int, endMs: Int)

    /// Resolves the set of matching cue IDs from `cues` without mutating order.
    public func matchingCueIDs(in cues: [MutableCueRecord]) -> Set<UUID> {
        switch self {
        case .cueIDs(let ids):
            let requested = Set(ids)
            return Set(cues.filter { requested.contains($0.id) }.map(\.id))
        case .timeRange(let rawStart, let rawEnd):
            let start = max(0, min(rawStart, rawEnd))
            let end = max(start, rawEnd)
            return Set(cues.filter { $0.endMs >= start && $0.startMs <= end }.map(\.id))
        }
    }

    /// Computes a clamped `[startMs, endMs]` time span covering the targeted cues (with optional padding).
    public func resolvedTimeRangeMs(in cues: [MutableCueRecord], paddingMs: Int = 500) -> (startMs: Int, endMs: Int)? {
        switch self {
        case .timeRange(let rawStart, let rawEnd):
            let start = max(0, min(rawStart, rawEnd))
            let end = max(start + 100, rawEnd)
            return (start, end)
        case .cueIDs(let ids):
            let idSet = Set(ids)
            let matched = cues.filter { idSet.contains($0.id) }
            guard let minStart = matched.map(\.startMs).min(),
                  let maxEnd = matched.map(\.endMs).max() else {
                return nil
            }
            let pad = max(0, paddingMs)
            return (max(0, minStart - pad), max(minStart + 100, maxEnd + pad))
        }
    }
}

/// Raw candidate output produced by a worker operation, recapture pass, or shootout engine for one cue.
public struct SelectiveReextractionCandidate: Equatable, Codable, Sendable {
    public var cueID: UUID
    public var proposedText: String
    public var proposedConfidence: Double?
    public var engineLabel: String
    public var rationale: String?
    public var rebuiltCropPath: String?

    public init(
        cueID: UUID,
        proposedText: String,
        proposedConfidence: Double? = nil,
        engineLabel: String,
        rationale: String? = nil,
        rebuiltCropPath: String? = nil
    ) {
        self.cueID = cueID
        self.proposedText = proposedText
        self.proposedConfidence = proposedConfidence
        self.engineLabel = engineLabel
        self.rationale = rationale
        self.rebuiltCropPath = rebuiltCropPath
    }
}

/// One Before → After preview row presented for strictly opt-in user review before applying.
public struct SelectiveReextractionDiffItem: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID { cueID }
    public var cueID: UUID
    public var cueIndex: Int
    public var startMs: Int
    public var endMs: Int
    public var beforeText: String
    public var afterText: String
    public var beforeConfidence: Double?
    public var afterConfidence: Double?
    public var engineLabel: String
    public var rationale: String?
    public var rebuiltCropPath: String?
    public var isLocked: Bool
    public var isIncluded: Bool

    public var hasChange: Bool { beforeText != afterText }

    public init(
        cueID: UUID,
        cueIndex: Int,
        startMs: Int,
        endMs: Int,
        beforeText: String,
        afterText: String,
        beforeConfidence: Double? = nil,
        afterConfidence: Double? = nil,
        engineLabel: String,
        rationale: String? = nil,
        rebuiltCropPath: String? = nil,
        isLocked: Bool,
        isIncluded: Bool
    ) {
        self.cueID = cueID
        self.cueIndex = cueIndex
        self.startMs = max(0, startMs)
        self.endMs = max(self.startMs, endMs)
        self.beforeText = beforeText
        self.afterText = afterText
        self.beforeConfidence = beforeConfidence
        self.afterConfidence = afterConfidence
        self.engineLabel = engineLabel
        self.rationale = rationale
        self.rebuiltCropPath = rebuiltCropPath
        self.isLocked = isLocked
        self.isIncluded = isLocked ? false : isIncluded
    }
}

/// Non-destructive Before → After plan produced by `SelectiveReextractionPlanner`.
public struct SelectiveReextractionPlan: Equatable, Sendable {
    public var operation: SelectiveReextractionOperation
    public var targetCueIDs: Set<UUID>
    public var diffItems: [SelectiveReextractionDiffItem]
    public var skippedLockedCount: Int
    public var untouchedCueCount: Int
    public var checkpointDiff: CheckpointDiffResult

    public var changedItems: [SelectiveReextractionDiffItem] {
        diffItems.filter(\.hasChange)
    }

    public var selectedApplyCount: Int {
        diffItems.filter { $0.isIncluded && !$0.isLocked && $0.hasChange }.count
    }

    public init(
        operation: SelectiveReextractionOperation,
        targetCueIDs: Set<UUID>,
        diffItems: [SelectiveReextractionDiffItem],
        skippedLockedCount: Int,
        untouchedCueCount: Int,
        checkpointDiff: CheckpointDiffResult
    ) {
        self.operation = operation
        self.targetCueIDs = targetCueIDs
        self.diffItems = diffItems
        self.skippedLockedCount = skippedLockedCount
        self.untouchedCueCount = untouchedCueCount
        self.checkpointDiff = checkpointDiff
    }
}

/// Verified atomic apply result built via `CueMutationEngine` (respecting `CueLockFlags`).
public struct SelectiveReextractionApplyOutcome: Equatable, Sendable {
    public var skippedStaleCount = 0
    public var transaction: CueMutationTransaction
    public var appliedCueIDs: Set<UUID>
    public var skippedLockedCount: Int
    public var checkpointDiff: CheckpointDiffResult

    public init(
        transaction: CueMutationTransaction,
        appliedCueIDs: Set<UUID>,
        skippedLockedCount: Int,
        checkpointDiff: CheckpointDiffResult
    ) {
        self.transaction = transaction
        self.appliedCueIDs = appliedCueIDs
        self.skippedLockedCount = skippedLockedCount
        self.checkpointDiff = checkpointDiff
    }
}

/// Pure-Swift planner for targeted Selective Re-Extraction previews and atomic lock-aware commits.
public enum SelectiveReextractionPlanner: Sendable {
    /// Builds a non-destructive Before → After preview plan.
    /// Unrelated cues outside `target` are strictly ignored and remain byte-identical.
    /// Text-locked cues (`CueLockFlags.text`) are marked `isLocked = true`, excluded from default
    /// selection, and tallied in `skippedLockedCount`.
    public static func buildPlan(
        operation: SelectiveReextractionOperation,
        target: SelectiveReextractionTarget,
        currentCues: [MutableCueRecord],
        currentConfidences: [UUID: Double] = [:],
        candidates: [SelectiveReextractionCandidate]
    ) -> SelectiveReextractionPlan {
        let targetIDs = target.matchingCueIDs(in: currentCues)
        let candidateByID = Dictionary(candidates.map { ($0.cueID, $0) }, uniquingKeysWith: { _, latest in latest })

        var items: [SelectiveReextractionDiffItem] = []
        var skippedLocked = 0

        for (offset, cue) in currentCues.enumerated() {
            guard targetIDs.contains(cue.id), let candidate = candidateByID[cue.id] else { continue }
            let isLocked = cue.locks.isTextLocked
            let hasDiff = cue.text != candidate.proposedText
            if isLocked && hasDiff {
                skippedLocked += 1
            }
            items.append(
                SelectiveReextractionDiffItem(
                    cueID: cue.id,
                    cueIndex: offset + 1,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    beforeText: cue.text,
                    afterText: candidate.proposedText,
                    beforeConfidence: currentConfidences[cue.id],
                    afterConfidence: candidate.proposedConfidence,
                    engineLabel: candidate.engineLabel,
                    rationale: candidate.rationale,
                    rebuiltCropPath: candidate.rebuiltCropPath,
                    isLocked: isLocked,
                    isIncluded: !isLocked && hasDiff
                )
            )
        }

        let untouchedCount = max(0, currentCues.count - targetIDs.count)
        let previewAfter = previewRecords(applying: items, to: currentCues)
        let checkpointDiff = buildCheckpointDiff(before: currentCues, after: previewAfter)

        return SelectiveReextractionPlan(
            operation: operation,
            targetCueIDs: targetIDs,
            diffItems: items,
            skippedLockedCount: skippedLocked,
            untouchedCueCount: untouchedCount,
            checkpointDiff: checkpointDiff
        )
    }

    /// Commits only included, unlocked diff items through `CueMutationEngine` in one single atomic batch.
    /// All cues not in `items` remain byte-identical.
    public static func applySelected(
        items: [SelectiveReextractionDiffItem],
        to currentCues: [MutableCueRecord]
    ) throws -> SelectiveReextractionApplyOutcome {
        let cueByID = Dictionary(uniqueKeysWithValues: currentCues.map { ($0.id, $0) })
        var operations: [CueMutationOperation] = []
        var skippedLocked = 0
        var stale = 0

        for item in items {
            guard let existing = cueByID[item.cueID], existing.text == item.beforeText,
                  existing.startMs == item.startMs, existing.endMs == item.endMs else {
                if item.isIncluded && item.hasChange { stale += 1 }
                continue
            }
            if existing.locks.isTextLocked {
                if item.hasChange { skippedLocked += 1 }
                continue
            }
            guard item.isIncluded, item.hasChange else { continue }
            operations.append(.replaceText(id: item.cueID, text: item.afterText))
        }

        let transaction = try CueMutationEngine.apply(.batch(operations), to: currentCues, respectLocks: true)
        let diff = buildCheckpointDiff(before: currentCues, after: transaction.afterSnapshot)
        var outcome = SelectiveReextractionApplyOutcome(
            transaction: transaction,
            appliedCueIDs: transaction.changedCueIDs,
            skippedLockedCount: max(skippedLocked, transaction.skippedLockedCueIDs.count),
            checkpointDiff: diff
        )
        outcome.skippedStaleCount = stale
        return outcome
    }

    private static func previewRecords(
        applying items: [SelectiveReextractionDiffItem],
        to currentCues: [MutableCueRecord]
    ) -> [MutableCueRecord] {
        let replacementByID: [UUID: String] = Dictionary(
            uniqueKeysWithValues: items.compactMap { item in
                guard item.isIncluded && !item.isLocked && item.hasChange else { return nil }
                return (item.cueID, item.afterText)
            }
        )
        guard !replacementByID.isEmpty else { return currentCues }
        return currentCues.map { cue in
            guard let updated = replacementByID[cue.id], !cue.locks.isTextLocked else { return cue }
            var copy = cue
            copy.text = updated
            return copy
        }
    }

    private static func buildCheckpointDiff(
        before: [MutableCueRecord],
        after: [MutableCueRecord]
    ) -> CheckpointDiffResult {
        let beforeSnapshots = before.enumerated().map { idx, cue in
            CheckpointCueSnapshot(
                id: cue.id,
                index: idx + 1,
                startMs: cue.startMs,
                endMs: cue.endMs,
                text: cue.text,
                secondaryText: cue.secondaryText,
                zone: cue.zone,
                isTypeset: cue.isTypeset,
                isNoise: cue.isNoise,
                isVerified: cue.isVerified,
                textApproved: cue.textApproved,
                timingApproved: cue.timingApproved,
                speakerLabel: cue.speakerLabel
            )
        }
        let afterSnapshots = after.enumerated().map { idx, cue in
            CheckpointCueSnapshot(
                id: cue.id,
                index: idx + 1,
                startMs: cue.startMs,
                endMs: cue.endMs,
                text: cue.text,
                secondaryText: cue.secondaryText,
                zone: cue.zone,
                isTypeset: cue.isTypeset,
                isNoise: cue.isNoise,
                isVerified: cue.isVerified,
                textApproved: cue.textApproved,
                timingApproved: cue.timingApproved,
                speakerLabel: cue.speakerLabel
            )
        }
        return CheckpointDiffEngine.diff(
            baseline: beforeSnapshots,
            current: afterSnapshots,
            baselineStyleProfile: nil,
            currentStyleProfile: nil,
            options: CheckpointDiffOptions(matchByTime: false, compareStyleProfiles: false)
        )
    }
}
