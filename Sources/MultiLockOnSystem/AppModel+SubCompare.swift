import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Filter modes for rows inside the `Sub Compare` workspace.
enum SubCompareFilterMode: String, CaseIterable, Identifiable, Sendable {
    case all = "all"
    case differencesOnly = "differences_only"
    case missingLines = "missing_lines"
    case unreviewed = "unreviewed"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All Rows"
        case .differencesOnly: "Differences Only"
        case .missingLines: "Missing Lines"
        case .unreviewed: "Unreviewed"
        }
    }
}

/// Tone hints passed to `polish_line` when polishing a Master Track line.
enum SubComparePolishToneHint: String, CaseIterable, Identifiable, Sendable {
    case naturalSpoken = "Natural Spoken"
    case concise = "Concise"
    case closerToOriginal = "Closer to Original"
    case balanced = "Balanced"

    var id: String { rawValue }
    var title: String { rawValue }
}

/// Complete `Sub Compare` (`⌘6`) model controller: 4-track loading/alignment, timing quality scoring &
/// overrides, local Original-Language CC, optional JP Audio STT and enrichment,
/// embedded `libmpv` playback with live Master `.ass` reload, AI English+Romaji-only polish, and Master export.
extension AppModel {
    // MARK: - Computed Views & Metrics

    var visibleSubCompareRows: [SubCompareRow] {
        let filteredByStatus: [SubCompareRow]
        switch subCompareFilter {
        case .all:
            filteredByStatus = subCompareRows
        case .differencesOnly:
            filteredByStatus = subCompareRows.filter { $0.status != .identical }
        case .missingLines:
            filteredByStatus = subCompareRows.filter { $0.status == .missingInTrack }
        case .unreviewed:
            filteredByStatus = subCompareRows.filter { !$0.isReviewed }
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return filteredByStatus }

        return filteredByStatus.filter { row in
            if row.masterText.localizedStandardContains(query)
                || row.originalCC.localizedStandardContains(query)
                || row.romaji.localizedStandardContains(query)
                || row.aiTranslation.localizedStandardContains(query)
            {
                return true
            }
            return row.cells.values.contains { $0.text.localizedStandardContains(query) }
        }
    }

    var subCompareSelectedRow: SubCompareRow? {
        guard let id = subCompareSelectedRowID else { return visibleSubCompareRows.first }
        return subCompareRows.first { $0.id == id }
    }

    var subCompareDiffCount: Int {
        subCompareRows.filter { $0.status != .identical }.count
    }

    var subCompareReviewedCount: Int {
        subCompareRows.filter(\.isReviewed).count
    }

    var subCompareHasReferenceLayers: Bool {
        subCompareRows.contains { !$0.originalCC.isEmpty || !$0.romaji.isEmpty || !$0.aiTranslation.isEmpty }
    }

    var subCompareRecommendedScore: TrackTimingScore? {
        subCompareTrackScores.first { $0.slotIndex == subCompareRecommendedSlot }
    }

    var subCompareSpeechIntervals: [SpeechInterval] {
        SpeechInterval.fromCues(subCompareOriginalCCCues)
    }

    private func notifySubCompareMutated() {
        subCompareOnSessionMutated?()
    }

    private func invalidateSubCompareUndo() {
        subCompareUndoEpoch &+= 1
        subComparePolishTask?.cancel()
        subComparePolishProcessBox.terminateTreeAndClear()
        subComparePolishTask = nil
        subComparePolishingRowID = nil
        subComparePolishSuggestions.removeAll()
    }

    func cancelSubCompareBackgroundWork() {
        invalidateSubCompareUndo()
        cancelSubCompareJudge()
        subCompareAttachTask?.cancel()
        subCompareAttachProcessBox.cancel()
        subCompareAttachTask = nil
        subCompareSTTTask?.cancel()
        subCompareSTTProcessBox.terminateTreeAndClear()
        subCompareAudioProcessBox.terminateAndClear()
        subCompareSTTTask = nil
        subCompareEnrichTask?.cancel()
        subCompareEnrichProcessBox.terminateTreeAndClear()
        subCompareEnrichTask = nil
        isSubCompareBusy = false
        subCompareStatusMessage = nil
        subCompareWaveformTask?.cancel()
        subCompareWaveformTask = nil
        subCompareWaveformWindow = nil
        subCompareWaveformError = nil
        isLoadingSubCompareWaveform = false
        subCompareWaveformCache = AudioWaveformWindowCache(capacity: 24)
    }

    // MARK: - Track Management (Slots 0..3)

    func nextAvailableSubCompareSlot() -> Int? {
        let used = Set(subCompareTracks.map(\.slotIndex))
        return (0..<4).first { !used.contains($0) }
    }

    @discardableResult
    func addSubCompareTrack(from url: URL, preferredSlot: Int? = nil) -> Bool {
        guard let slot = preferredSlot ?? nextAvailableSubCompareSlot() else {
            subCompareErrorMessage = "All 4 comparison slots are full. Remove a track first to load another."
            return false
        }
        do {
            let parsedTrack = try SubtitleFileParser.parseTrack(url: url)
            let cues = parsedTrack.cues
            guard !cues.isEmpty else {
                subCompareErrorMessage = "No subtitle cues found in \(url.lastPathComponent)."
                return false
            }
            let rawStem = url.deletingPathExtension().lastPathComponent
            let label = rawStem.isEmpty ? "Track \(slot + 1)" : rawStem
            let track = SubCompareTrack(
                slotIndex: slot,
                label: label,
                sourcePath: url.path,
                cues: cues,
                nonDialogueASS: parsedTrack.nonDialogueASS
            )
            subCompareTracks.removeAll { $0.slotIndex == slot }
            subCompareTracks.append(track)
            subCompareTracks.sort { $0.slotIndex < $1.slotIndex }

            if subCompareTracks.count == 1 {
                subCompareAnchorSlot = slot
                if subCompareSessionTitle == "Untitled Comparison" {
                    subCompareSessionTitle = label
                }
            }
            subCompareErrorMessage = nil
            subCompareStatusMessage = "Loaded \(label) (\(cues.count) cues) into Track \(slot + 1)."
            realignSubCompareTracks(autoEstimateOffsets: true, preserveMasterEdits: false)
            return true
        } catch {
            subCompareErrorMessage = "Could not load \(url.lastPathComponent): \(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    func importActiveJobAsSubCompareTrack() -> Bool {
        guard let job = activeExportJob() else {
            subCompareErrorMessage = "No extraction job with cues is available to import."
            return false
        }
        let jobCues = fetchCues().filter { $0.jobUID == job.uid }.sorted {
            $0.startMs == $1.startMs ? $0.index < $1.index : $0.startMs < $1.startMs
        }
        let exportables = jobCues.map { cue in
            ExportableSubtitleCue(
                index: cue.index,
                startMs: cue.startMs,
                endMs: cue.endMs,
                zone: cue.zoneRaw == "top" ? .top : .bottom,
                text: cue.editedText,
                isItalic: cue.isItalic,
                isDualSpeaker: cue.isDualSpeaker,
                secondaryText: cue.secondaryText,
                isNoise: cue.isNoise,
                isTypeset: cue.isTypeset,
                typesetCategory: cue.typesetCategory,
                textColorHex: cue.textColorHex,
                typesetBounds: cue.typesetBounds
            )
        }
        var parsed = SubtitleFileParser.fromExportableCues(exportables)
        // Match the parser's stable sort, noise filtering and cue limit. Stage 1 alone has no score.
        let dialogue = jobCues.lazy.filter { !$0.isNoise && !$0.editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for (i, cue) in zip(parsed.indices, dialogue) where !cue.engineBText.isEmpty {
            parsed[i].confidence = cue.stage2Confidence
        }
        guard !parsed.isEmpty else {
            subCompareErrorMessage = "Selected job '\(job.title)' has zero non-noise cues to import."
            return false
        }
        guard let slot = nextAvailableSubCompareSlot() else {
            subCompareErrorMessage = "All 4 comparison slots are full. Remove a track before importing."
            return false
        }

        let label = "OCR: \(SubtitleExporter.baseFilenameStem(forVideoPath: job.sourcePath, fallbackTitle: job.title))"
        let track = SubCompareTrack(
            slotIndex: slot,
            label: label,
            sourcePath: job.sourcePath.isEmpty ? nil : job.sourcePath,
            sourceJobUID: job.uid,
            cues: parsed
        )
        subCompareTracks.append(track)
        subCompareTracks.sort { $0.slotIndex < $1.slotIndex }
        if subCompareTracks.count == 1 {
            subCompareAnchorSlot = slot
            if subCompareSessionTitle == "Untitled Comparison" {
                subCompareSessionTitle = job.title
            }
        }

        // Preserve an explicitly attached reference when importing another track.
        if subCompareOriginalCCCues.isEmpty {
            let language = resolvedPreset(for: job)?.sourceLanguage ?? "jpn"
            let segments: [CachedEnrichedSTTSegment] = jobCues.compactMap { cue in
                guard !cue.sttOriginal.isEmpty || !cue.sttRomanized.isEmpty || !cue.sttEnglish.isEmpty else { return nil }
                return CachedEnrichedSTTSegment(
                    id: cue.uid, startMs: cue.startMs, endMs: cue.endMs, language: language, text: cue.sttOriginal,
                    romanized: cue.sttRomanized, englishTranslation: cue.sttEnglish, speakerLabel: cue.sttSpeakerLabel,
                    primaryDialogueText: cue.sttPrimaryDialogueText, mossDialogueText: cue.sttMossDialogueText,
                    reconciliationSource: cue.sttReconciliationSource, reconciliationNote: cue.sttReconciliationNote
                )
            }
            if !segments.isEmpty {
                subCompareOriginalCCCues = segments.enumerated().map { index, segment in
                    var cue = SubCompareCue(id: segment.id, index: index + 1, startMs: segment.startMs,
                                            endMs: segment.endMs, text: segment.text)
                    cue.reference = segment
                    return cue
                }
                subCompareOriginalCCSourceLabel = "Job STT (\(segments.count) lines)"
            }
        }
        realignSubCompareTracks(autoEstimateOffsets: true, preserveMasterEdits: false)

        // Auto-attach the job's video if it exists on disk and no video is attached yet
        if subCompareVideoURL == nil,
           !job.effectiveMediaPath.isEmpty,
           FileManager.default.fileExists(atPath: job.effectiveMediaPath)
        {
            attachVideoToSubCompare(url: URL(fileURLWithPath: job.effectiveMediaPath))
        }

        subCompareErrorMessage = nil
        subCompareStatusMessage = "Imported \(parsed.count) cues from '\(job.title)' into Track \(slot + 1)."
        notifySubCompareMutated()
        return true
    }

    func removeSubCompareTrack(slot: Int) {
        subCompareTracks.removeAll { $0.slotIndex == slot }
        if subComparePinnedTimingSlot == slot {
            subComparePinnedTimingSlot = nil
        }
        if !subCompareTracks.contains(where: { $0.slotIndex == subCompareAnchorSlot }) {
            subCompareAnchorSlot = subCompareTracks.first?.slotIndex ?? 0
        }
        if subCompareTracks.isEmpty {
            cancelSubCompareJudge()
            subCompareVerdicts.removeAll()
            invalidateSubCompareUndo()
            subCompareRows = []
            subCompareTrackScores = []
            subCompareSelectedRowID = nil
            subComparePolishSuggestions = [:]
            notifySubCompareMutated()
        } else {
            realignSubCompareTracks(autoEstimateOffsets: true, preserveMasterEdits: false)
        }
    }

    func renameSubCompareTrack(slot: Int, label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = subCompareTracks.firstIndex(where: { $0.slotIndex == slot })
        else { return }
        invalidateSubCompareUndo()
        subCompareTracks[idx].label = trimmed
        recomputeSubCompareTimingScores(reapplyMode: false)
        notifySubCompareMutated()
    }

    func setSubCompareAnchor(slot: Int) {
        guard subCompareTracks.contains(where: { $0.slotIndex == slot }) else { return }
        subCompareAnchorSlot = slot
        realignSubCompareTracks(autoEstimateOffsets: true, preserveMasterEdits: false)
    }

    func setSubCompareManualOffset(slot: Int, offsetMs: Int) {
        guard let idx = subCompareTracks.firstIndex(where: { $0.slotIndex == slot }) else { return }
        subCompareTracks[idx].manualOffsetMs = offsetMs
        realignSubCompareTracks(autoEstimateOffsets: false, preserveMasterEdits: false)
    }

    func setSubCompareAlignmentMode(_ mode: SubCompareAlignmentMode) {
        subCompareAlignmentMode = mode
        realignSubCompareTracks(autoEstimateOffsets: mode != .dialogueOnly, preserveMasterEdits: false)
    }

    func realignSubCompareTracks(autoEstimateOffsets: Bool, preserveMasterEdits: Bool) {
        cancelSubCompareJudge()
        subCompareVerdicts.removeAll()
        invalidateSubCompareUndo()
        guard !subCompareTracks.isEmpty else {
            subCompareRows = []
            subCompareTrackScores = []
            notifySubCompareMutated()
            return
        }

        let previousByIndex = Dictionary(subCompareRows.map { ($0.rowIndex, $0) }, uniquingKeysWith: { first, _ in first })
        let (normalized, aligned) = SubCompareAligner.align(
            tracks: subCompareTracks,
            anchorSlotIndex: subCompareAnchorSlot,
            mode: subCompareAlignmentMode,
            autoEstimateOffsets: autoEstimateOffsets
        )
        subCompareTracks = normalized

        var mergedRows = aligned
        if preserveMasterEdits {
            for i in mergedRows.indices {
                if let prev = previousByIndex[mergedRows[i].rowIndex] {
                    if prev.isReviewed || prev.userModifiedText {
                        mergedRows[i].userModifiedText = prev.userModifiedText
                        mergedRows[i].masterText = prev.masterText
                        mergedRows[i].selectedTrackSlot = prev.selectedTrackSlot
                        mergedRows[i].isReviewed = prev.isReviewed
                        mergedRows[i].aiPolishNote = prev.aiPolishNote
                    }
                    if prev.timingSource == .manual || prev.userModifiedTiming {
                        mergedRows[i].userModifiedTiming = prev.userModifiedTiming
                        mergedRows[i].masterStartMs = prev.masterStartMs
                        mergedRows[i].masterEndMs = prev.masterEndMs
                        mergedRows[i].timingSource = .manual
                    }
                    if !prev.originalCC.isEmpty { mergedRows[i].originalCC = prev.originalCC }
                    if !prev.romaji.isEmpty { mergedRows[i].romaji = prev.romaji }
                    if !prev.aiTranslation.isEmpty { mergedRows[i].aiTranslation = prev.aiTranslation }
                }
            }
        } else {
            // Preserve existing original-language reference fields if loaded
            for i in mergedRows.indices {
                if let prev = previousByIndex[mergedRows[i].rowIndex] {
                    if !prev.originalCC.isEmpty { mergedRows[i].originalCC = prev.originalCC }
                    if !prev.romaji.isEmpty { mergedRows[i].romaji = prev.romaji }
                    if !prev.aiTranslation.isEmpty { mergedRows[i].aiTranslation = prev.aiTranslation }
                }
            }
        }

        subCompareRows = mergedRows
        recomputeSubCompareTimingScores(reapplyMode: true)
        if !subCompareOriginalCCCues.isEmpty { alignSubCompareReference() }

        if subCompareSelectedRowID == nil || !subCompareRows.contains(where: { $0.id == subCompareSelectedRowID }) {
            subCompareSelectedRowID = subCompareRows.first?.id
        }
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
    }

    // MARK: - S-033 Timing Scoring & Per-Row Overrides

    func recomputeSubCompareTimingScores(reapplyMode: Bool) {
        let result = TimingRecommendationEngine.scoreTracks(
            subCompareTracks,
            speechIntervals: subCompareSpeechIntervals,
            sceneCutMs: subCompareSceneCutMs
        )
        subCompareTrackScores = result.scores
        subCompareRecommendedSlot = result.recommendedSlotIndex

        if reapplyMode && !subCompareRows.isEmpty {
            subCompareRows = TimingRecommendationEngine.applyTimingMode(
                subCompareTimingMode,
                pinnedSlot: subComparePinnedTimingSlot,
                rows: subCompareRows,
                tracks: subCompareTracks,
                recommendedSlot: subCompareRecommendedSlot,
                speechIntervals: subCompareSpeechIntervals,
                sceneCutMs: subCompareSceneCutMs,
                preserveManualOverrides: true
            )
            refreshSubCompareLiveSubtitles()
        }
    }

    func setSubCompareTimingMode(
        _ mode: SubCompareMasterTimingMode,
        pinnedSlot: Int? = nil,
        undoManager: UndoManager? = nil
    ) {
        let prevMode = subCompareTimingMode
        let prevPinned = subComparePinnedTimingSlot
        let prevRows = subCompareRows

        subCompareTimingMode = mode
        subComparePinnedTimingSlot = mode == .recommendedTrack ? pinnedSlot : nil
        recomputeSubCompareTimingScores(reapplyMode: true)
        notifySubCompareMutated()

        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            model.subCompareTimingMode = prevMode
            model.subComparePinnedTimingSlot = prevPinned
            model.subCompareRows = prevRows
            model.refreshSubCompareLiveSubtitles()
            model.notifySubCompareMutated()
        }
        undoManager?.setActionName("Change Master Timing Mode")
    }

    func applySubCompareRowTimingOverride(
        rowID: UUID,
        source: SubCompareRowTimingSource,
        customStartMs: Int? = nil,
        customEndMs: Int? = nil,
        undoManager: UndoManager? = nil
    ) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let before = subCompareRows[idx]
        var after = TimingRecommendationEngine.applyRowTimingOverride(
            row: before,
            source: source,
            customStartMs: customStartMs,
            customEndMs: customEndMs,
            speechIntervals: subCompareSpeechIntervals,
            sceneCutMs: subCompareSceneCutMs
        )
        if before.masterStartMs != after.masterStartMs || before.masterEndMs != after.masterEndMs {
            after.userModifiedTiming = true
        }
        subCompareRows[idx] = after
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            if let i = model.subCompareRows.firstIndex(where: { $0.id == rowID }) {
                model.subCompareRows[i] = before
                model.refreshSubCompareLiveSubtitles()
                model.notifySubCompareMutated()
            }
        }
        undoManager?.setActionName("Override Row Timing")
    }

    func nudgeSubCompareRowTiming(
        rowID: UUID,
        deltaStartMs: Int,
        deltaEndMs: Int,
        undoManager: UndoManager? = nil
    ) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let before = subCompareRows[idx]
        var after = TimingRecommendationEngine.nudgeRowTiming(
            row: before,
            deltaStartMs: deltaStartMs,
            deltaEndMs: deltaEndMs
        )
        guard before.masterStartMs != after.masterStartMs || before.masterEndMs != after.masterEndMs else { return }
        after.userModifiedTiming = true
        subCompareRows[idx] = after
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            if let i = model.subCompareRows.firstIndex(where: { $0.id == rowID }) {
                model.subCompareRows[i] = before
                model.refreshSubCompareLiveSubtitles()
                model.notifySubCompareMutated()
            }
        }
        undoManager?.setActionName("Nudge Row Timing")
    }

    func setSubCompareRowStartFromPlayhead(_ ms: Int, undoManager: UndoManager? = nil) {
        guard let rowID = subCompareSelectedRowID ?? visibleSubCompareRows.first?.id,
              let row = subCompareRows.first(where: { $0.id == rowID })
        else { return }
        let newEnd = max(ms + 250, row.masterEndMs)
        applySubCompareRowTimingOverride(
            rowID: rowID,
            source: .manual,
            customStartMs: ms,
            customEndMs: newEnd,
            undoManager: undoManager
        )
    }

    func setSubCompareRowEndFromPlayhead(_ ms: Int, undoManager: UndoManager? = nil) {
        guard let rowID = subCompareSelectedRowID ?? visibleSubCompareRows.first?.id,
              let row = subCompareRows.first(where: { $0.id == rowID })
        else { return }
        let clampedEnd = max(row.masterStartMs + 250, ms)
        applySubCompareRowTimingOverride(
            rowID: rowID,
            source: .manual,
            customStartMs: row.masterStartMs,
            customEndMs: clampedEnd,
            undoManager: undoManager
        )
    }

    // MARK: - Master Track Editing (Full ⌘Z Undo)

    func selectTrackForSubCompareRow(
        rowID: UUID,
        slot: Int,
        undoManager: UndoManager? = nil
    ) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }),
              let cell = subCompareRows[idx].cells[slot]
        else { return }
        let before = subCompareRows[idx]
        if before.masterText != cell.text { subCompareRows[idx].userModifiedText = true }
        subCompareRows[idx].selectedTrackSlot = slot
        subCompareRows[idx].masterText = cell.text
        subCompareRows[idx].masterIsItalic = cell.isItalic
        subCompareRows[idx].masterIsTopZone = cell.isTopZone
        subCompareRows[idx].isReviewed = true
        subCompareSelectedRowID = rowID
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            if let i = model.subCompareRows.firstIndex(where: { $0.id == rowID }) {
                model.subCompareRows[i] = before
                model.refreshSubCompareLiveSubtitles()
                model.notifySubCompareMutated()
            }
        }
        undoManager?.setActionName("Select Track \(slot + 1)")
    }

    func updateSubCompareMasterText(
        rowID: UUID,
        text: String,
        undoManager: UndoManager? = nil
    ) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let previous = subCompareRows[idx].masterText
        let previousReviewed = subCompareRows[idx].isReviewed
        let previousModified = subCompareRows[idx].userModifiedText
        guard previous != text else { return }

        subCompareRows[idx].masterText = text
        subCompareRows[idx].userModifiedText = true
        subCompareRows[idx].isReviewed = true
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            if let i = model.subCompareRows.firstIndex(where: { $0.id == rowID }) {
                model.subCompareRows[i].masterText = previous
                model.subCompareRows[i].isReviewed = previousReviewed
                model.subCompareRows[i].userModifiedText = previousModified
                model.refreshSubCompareLiveSubtitles()
                model.notifySubCompareMutated()
            }
        }
        undoManager?.setActionName("Edit Master Subtitle")
    }

    func toggleSubCompareMasterItalic(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        subCompareRows[idx].masterIsItalic.toggle()
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            model.toggleSubCompareMasterItalic(rowID: rowID, undoManager: nil)
        }
        undoManager?.setActionName("Toggle Master Italic")
    }

    func toggleSubCompareMasterTopZone(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        subCompareRows[idx].masterIsTopZone.toggle()
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            model.toggleSubCompareMasterTopZone(rowID: rowID, undoManager: nil)
        }
        undoManager?.setActionName("Toggle Master Top Zone")
    }

    func toggleSubCompareRowReviewed(rowID: UUID) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        subCompareRows[idx].isReviewed.toggle()
        notifySubCompareMutated()
    }

    func splitSubCompareRow(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let snapshot = subCompareRows
        let row = subCompareRows[idx]
        let midMs = max(row.masterStartMs + 200, (row.masterStartMs + row.masterEndMs) / 2)
        let lines = row.masterText.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let firstText: String
        let secondText: String
        if lines.count >= 2 {
            firstText = lines[0]
            secondText = lines.dropFirst().joined(separator: "\n")
        } else {
            let words = row.masterText.split(separator: " ")
            let midWord = max(1, words.count / 2)
            firstText = words.prefix(midWord).joined(separator: " ")
            secondText = words.dropFirst(midWord).joined(separator: " ")
        }

        var firstRow = row
        firstRow.userModifiedText = true
        firstRow.userModifiedTiming = true
        firstRow.masterEndMs = midMs
        firstRow.masterText = firstText
        firstRow.timingSource = .manual

        var secondRow = SubCompareRow(
            rowIndex: row.rowIndex + 1,
            cells: [:],
            status: .minorDiff,
            selectedTrackSlot: nil,
            masterText: secondText.isEmpty ? firstText : secondText,
            masterStartMs: midMs,
            masterEndMs: max(midMs + 300, row.masterEndMs),
            masterIsItalic: row.masterIsItalic,
            masterIsTopZone: row.masterIsTopZone,
            timingSource: .manual,
            isReviewed: false,
            originalCC: row.originalCC,
            romaji: row.romaji,
            aiTranslation: row.aiTranslation
        )

        secondRow.userModifiedText = true
        secondRow.userModifiedTiming = true
        subCompareRows[idx] = firstRow
        subCompareRows.insert(secondRow, at: idx + 1)
        reindexSubCompareRows()
        subCompareSelectedRowID = secondRow.id
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            model.subCompareRows = snapshot
            model.refreshSubCompareLiveSubtitles()
            model.notifySubCompareMutated()
        }
        undoManager?.setActionName("Split Master Row")
    }

    func mergeSubCompareRowWithNext(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }),
              idx + 1 < subCompareRows.count
        else { return }
        let snapshot = subCompareRows
        let next = subCompareRows[idx + 1]
        let combinedText = [subCompareRows[idx].masterText, next.masterText]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        subCompareRows[idx].userModifiedText = true
        subCompareRows[idx].userModifiedTiming = true
        subCompareRows[idx].masterText = combinedText
        subCompareRows[idx].masterEndMs = max(subCompareRows[idx].masterEndMs, next.masterEndMs)
        subCompareRows[idx].timingSource = .manual
        subCompareRows[idx].isReviewed = true
        subCompareRows.remove(at: idx + 1)
        reindexSubCompareRows()
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            model.subCompareRows = snapshot
            model.refreshSubCompareLiveSubtitles()
            model.notifySubCompareMutated()
        }
        undoManager?.setActionName("Merge Master Row")
    }

    func deleteSubCompareRow(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let snapshot = subCompareRows
        subCompareRows.remove(at: idx)
        reindexSubCompareRows()
        if subCompareSelectedRowID == rowID {
            subCompareSelectedRowID = subCompareRows.indices.contains(idx)
                ? subCompareRows[idx].id
                : subCompareRows.last?.id
        }
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            model.subCompareRows = snapshot
            model.refreshSubCompareLiveSubtitles()
            model.notifySubCompareMutated()
        }
        undoManager?.setActionName("Delete Master Row")
    }

    private func reindexSubCompareRows() {
        for i in subCompareRows.indices {
            subCompareRows[i].rowIndex = i + 1
        }
    }

    // MARK: - Embedded libmpv Video Playback & Live Master .ass Reload

    func ensureSubComparePlayerReady() {
        if !subComparePlayer.probe.isAvailable {
            subComparePlayer.reloadEngine(
                preference: dependencies.mpvSourcePreference,
                customPath: dependencies.mpvCustomDylibPath
            )
        }
    }

    func reloadSubComparePlayerEngine() {
        subComparePlayer.reloadEngine(
            preference: dependencies.mpvSourcePreference,
            customPath: dependencies.mpvCustomDylibPath
        )
        refreshSubCompareLiveSubtitles()
    }

    func seekSubComparePlayer(toRowID rowID: UUID, autoPlay: Bool? = nil) {
        subCompareSelectedRowID = rowID
        guard let row = subCompareRows.first(where: { $0.id == rowID }) else { return }
        guard subComparePlayer.probe.isAvailable, subComparePlayer.loadedVideoURL != nil else { return }
        subComparePlayer.seek(toMs: row.masterStartMs, exact: true)
        if subComparePlayer.abLoopEnabled {
            subComparePlayer.setABLoop(startMs: row.masterStartMs, endMs: row.masterEndMs)
        }
        if autoPlay ?? subCompareAutoPlayOnSelect {
            subComparePlayer.play()
        }
    }

    func refreshSubCompareLiveSubtitles() {
        guard subComparePlayer.probe.isAvailable, subComparePlayer.loadedVideoURL != nil else { return }
        let exportables = makeSubCompareExportableCues()
        guard !exportables.isEmpty else { return }
        let presetStyle = resolvedSubComparePreset()?.assStyleOptions ?? .default
        subComparePlayer.updateLiveMasterSubtitles(
            cues: exportables,
            videoWidth: subCompareVideoWidth,
            videoHeight: subCompareVideoHeight,
            style: presetStyle
        )
    }

    var subCompareAudioLanguageTag: String? {
        let selected = subComparePlayer.selectedAudioTrackID
        if let track = subCompareAudioTracks.first(where: { $0.audioIndex == max(0, selected - 1) }) {
            return track.languageCode
        }
        return subComparePlayer.audioTracks.first { $0.id == selected }?.language
    }

    func attachVideoToSubCompare(url: URL) {
        cancelSubCompareBackgroundWork()
        subCompareSceneCutMs = []
        subCompareChapters = []
        subCompareVideoWidth = 1920
        subCompareVideoHeight = 1080
        recomputeSubCompareTimingScores(reapplyMode: false)
        subCompareAudioTracks = []
        subCompareSTTLanguageOverride = nil
        subCompareVideoURL = url
        subCompareErrorMessage = nil
        ensureSubComparePlayerReady()
        subComparePlayer.openVideo(
            url: url,
            initialSeekMs: subCompareSelectedRow?.masterStartMs
        )
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        let ffprobePath = dependencies.probes[.ffprobe]?.executablePath
        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let sourceLang = resolvedSubComparePreset()?.sourceLanguage ?? "jpn"
        let cacheRoot = presetAssetsRootDirectory

        let sessionID = subCompareSessionID
        let box = LocalProcessBox()
        subCompareAttachProcessBox = box
        subCompareAttachTask = Task { @MainActor [weak self] in
            guard let self, self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
            defer {
                if self.subCompareAttachProcessBox === box { self.subCompareAttachTask = nil }
            }
            if let ffprobePath, !ffprobePath.isEmpty {
                let probed = try? await MediaProbeService.probe(videoURL: url, ffprobePath: ffprobePath, processBox: box)
                guard self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
                if let probed {
                    self.subCompareAudioTracks = probed.audioTracks
                    self.subCompareVideoWidth = max(320, probed.width)
                    self.subCompareVideoHeight = max(240, probed.height)
                    self.subCompareChapters = probed.chapters
                    self.refreshSubCompareLiveSubtitles()
                    self.notifySubCompareMutated()
                    if self.subCompareOriginalCCCues.isEmpty, !self.isSubCompareBusy,
                       let track = OriginalCCReferenceHelper.findBestEmbeddedOriginalSubtitleTrack(
                           in: probed, sourceLanguage: sourceLang
                       ), let ffmpegPath, !ffmpegPath.isEmpty {
                        let output = FileManager.default.temporaryDirectory
                            .appending(path: "\(UUID().uuidString).\(track.preferredTextExtension)")
                        defer { try? FileManager.default.removeItem(at: output) }
                        let args = SoftsubExtractor.ffmpegArguments(inputPath: url.path, track: track, outputPath: output.path)
                        let result = try? await box.run(executable: ffmpegPath, arguments: args, timeout: 600, stdoutLimit: 0)
                        guard self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
                        if result?.status == 0, self.subCompareOriginalCCCues.isEmpty, !self.isSubCompareBusy {
                            self.loadOriginalCCReference(from: output, label: "Embedded \(track.shortCodecLabel) (\(track.languageCode ?? sourceLang))")
                        }
                    }
                }
            }

            let directory = cacheRoot.appending(path: "cache/scene_cuts", directoryHint: .isDirectory)
            let cuts: [Int]
            if let cached = SceneCutDetector.loadCachedSceneCuts(in: directory, videoURL: url) {
                cuts = cached
            } else if let ffmpegPath, !ffmpegPath.isEmpty {
                guard let detected = try? await Self.detectSceneCuts(video: url, ffmpeg: ffmpegPath, box: box),
                      self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
                cuts = detected
                SceneCutDetector.saveCachedSceneCuts(cuts, in: directory, videoURL: url)
            } else {
                return
            }
            self.subCompareSceneCutMs = cuts
            self.recomputeSubCompareTimingScores(reapplyMode: false)
            self.notifySubCompareMutated()
        }
    }

    private nonisolated static func detectSceneCuts(video: URL, ffmpeg: String, box: LocalProcessBox) async throws -> [Int] {
        let output = try await box.run(
            executable: ffmpeg, arguments: SceneCutDetector.ffmpegArguments(videoURL: video),
            timeout: 600, stdoutLimit: 0, stderrLimit: 32 * 1024 * 1024
        )
        guard output.status == 0, !output.stderrTruncated else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        return SceneCutDetector.parseShowinfoOutput(String(decoding: output.stderr, as: UTF8.self))
    }

    // MARK: - Local CC and independently requested STT / Stage 2.5 reference layers

    func attachExternalOriginalCC(url: URL) {
        loadOriginalCCReference(from: url, label: url.lastPathComponent)
    }

    /// Loading CC is local. Explicit mock responses retain the offline enrichment fixture.
    func loadOriginalCCReference(
        from url: URL,
        label: String,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        guard !isSubCompareBusy, subComparePolishTask == nil else { return }
        do {
            let cues = try SubtitleFileParser.parse(url: url)
            guard !cues.isEmpty else {
                subCompareErrorMessage = "No dialogue cues found in original-language CC file \(url.lastPathComponent)."
                return
            }
            subCompareOriginalCCCues = cues
            subCompareOriginalCCSourceLabel = "\(label) (\(cues.count) lines)"
            subCompareErrorMessage = nil

            alignSubCompareReference()
            recomputeSubCompareTimingScores(reapplyMode: false)
            subCompareStatusMessage = "Loaded \(cues.count) original-language cues."
            notifySubCompareMutated()
            if let mockBatchResponses {
                enrichSubCompareReference(launchOverride: launchOverride, mockBatchResponses: mockBatchResponses)
            }
        } catch {
            subCompareErrorMessage = "Could not parse CC file \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// Rebuild from cue times, including when the CC was loaded before the comparison tracks.
    private func alignSubCompareReference() {
        subCompareVerdicts.removeAll()
        subCompareRows = SubCompareReference.align(subCompareRows, cues: subCompareOriginalCCCues)
    }

    func enrichSubCompareReference(launchOverride: WorkerLaunchConfiguration? = nil, mockBatchResponses: [String]? = nil) {
        let language = resolvedSubComparePreset()?.sourceLanguage ?? "jpn"
        let segments = subCompareOriginalCCCues.map { cue in
            let ref = cue.reference
            return CachedSTTSegment(
                id: cue.id, startMs: cue.startMs, endMs: cue.endMs, language: ref?.language ?? language,
                text: cue.text, speakerLabel: ref?.speakerLabel, primaryDialogueText: ref?.primaryDialogueText,
                mossDialogueText: ref?.mossDialogueText, reconciliationSource: ref?.reconciliationSource,
                reconciliationNote: ref?.reconciliationNote
            )
        }
        runSubCompareStage25Enrichment(segments: segments, sourceLabel: subCompareOriginalCCSourceLabel ?? "CC",
                                       launchOverride: launchOverride, mockBatchResponses: mockBatchResponses)
    }

    /// On-demand Stage 1.5. Never send a new transcript to a translator automatically.
    func transcribeSubCompareJPAudio(
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockSTTResponses: [String]? = nil,
        mockEnrichResponses: [String]? = nil
    ) {
        guard let videoURL = subCompareVideoURL else {
            subCompareErrorMessage = "Attach a video file first before transcribing audio."
            return
        }
        guard !isSubCompareBusy, subComparePolishTask == nil else { return }

        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            subCompareErrorMessage = Stage15RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }
        launch.clearEndpointCredentials()

        let cfg = engines.configuration.forEpisode(languageOverride: subCompareSTTLanguageOverride)
        let presetSnapshot = makeSubComparePresetSnapshot()
        let remoteServer = cfg.stage15Engine == .remoteLAN
            ? engines.remoteServer(id: cfg.stage15RemoteServerID)
            : nil
        let resolvedBaseURL = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        if mockSTTResponses == nil {
            do {
                let secrets = try Stage15Runner.secretEnvironment(
                    for: cfg.stage15Engine,
                    model: cfg.stage15Model,
                    remoteServer: remoteServer,
                    readSecret: { [weak self] account in
                        (try? self?.engines.secretStore.read(account: account)) ?? nil
                    },
                    readRemoteToken: { [weak self] server in
                        self?.engines.readRemoteServerToken(for: server)
                    }
                )
                try launch.setEndpointEnvironment(secrets, for: .primary)
            } catch {
                subCompareErrorMessage = error.localizedDescription
                return
            }
        }

        let mossResolved: Stage15AuxiliaryTargets
        do {
            mossResolved = mockSTTResponses == nil
                ? try resolveStage15MossAndTieBreaker(for: cfg, launch: &launch)
                : Stage15AuxiliaryTargets()
        } catch {
            subCompareErrorMessage = error.localizedDescription
            return
        }

        let sessionUID = subCompareSessionID
        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let cacheRoot = presetAssetsRootDirectory
        let audioIndex = max(0, subComparePlayer.selectedAudioTrackID - 1)
        let inputs = StageCacheInputs(
            sourcePath: videoURL.path, videoWidth: subCompareVideoWidth, videoHeight: subCompareVideoHeight,
            durationSeconds: 0, selectedAudioTrackIndex: audioIndex, audioLanguageTag: subCompareAudioLanguageTag,
            preset: presetSnapshot, engines: cfg
        )
        let fingerprints = StageCacheManager.computeFingerprints(inputs: inputs)
        let sttRequest = Stage15RunRequest(
            jobUID: sessionUID,
            videoPath: videoURL.path,
            selectedAudioTrackIndex: audioIndex,
            audioLanguageTag: inputs.audioLanguageTag,
            ffmpegPath: ffmpegPath,
            preset: presetSnapshot,
            engines: cfg,
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: nil,
            fallbackModel: nil,
            fallbackBaseURL: nil,
            mossBaseURL: mossResolved.mossBaseURL,
            tieBreakerEngine: mossResolved.tieBreakerEngine,
            tieBreakerModel: mossResolved.tieBreakerModel,
            tieBreakerBaseURL: mossResolved.tieBreakerBaseURL,
            launchConfiguration: launch,
            cacheRootDirectory: cacheRoot,
            stage15Fingerprint: fingerprints.stage15,
            mockChunkResponses: mockSTTResponses
        )

        isSubCompareBusy = true
        subCompareErrorMessage = nil
        subCompareStatusMessage = "Transcribing original-language audio (Stage 1.5 STT)…"
        let capturedSessionID = subCompareSessionID
        let procBox = WorkerProcessBox()
        subCompareSTTProcessBox = procBox
        let ffmpegBox = ActiveProcessBox()
        subCompareAudioProcessBox = ffmpegBox
        subCompareSTTTask = Task { @MainActor [weak self] in
            guard let self, self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
            defer {
                if self.subCompareSTTProcessBox === procBox { self.subCompareSTTTask = nil }
            }
            let onProgress: @Sendable (Stage15ProgressUpdate) -> Void = { [weak self] update in
                Task { @MainActor in
                    guard let self, self.subCompareSessionID == capturedSessionID,
                          self.subCompareSTTProcessBox === procBox, self.subCompareSTTTask != nil else { return }
                    self.subCompareStatusMessage = update.message
                }
            }
            do {
                let outcome = try await Stage15Runner.run(
                    request: sttRequest,
                    processBox: procBox,
                    ffmpegProcessBox: ffmpegBox,
                    onProgress: onProgress
                )
                guard self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
                self.isSubCompareBusy = false
                guard !outcome.pausedRateLimited, !outcome.wasCancelled else {
                    self.subCompareStatusMessage = outcome.pausedRateLimited
                        ? "Transcription paused at the API limit. Transcribe again to resume from saved chunks."
                        : "Transcription cancelled."
                    return
                }
                guard !outcome.segments.isEmpty else {
                    self.subCompareStatusMessage = "No speech detected on this track."
                    return
                }
                self.subCompareOriginalCCCues = outcome.segments.enumerated().map { index, segment in
                    var cue = SubCompareCue(id: segment.id, index: index + 1, startMs: segment.startMs,
                                            endMs: segment.endMs, text: segment.text)
                    cue.confidence = segment.words?.compactMap(\.confidence).min()
                    cue.reference = CachedEnrichedSTTSegment(
                        id: segment.id, startMs: segment.startMs, endMs: segment.endMs,
                        language: segment.language, text: segment.text, speakerLabel: segment.speakerLabel,
                        primaryDialogueText: segment.primaryDialogueText, mossDialogueText: segment.mossDialogueText,
                        reconciliationSource: segment.reconciliationSource, reconciliationNote: segment.reconciliationNote
                    )
                    return cue
                }
                self.subCompareOriginalCCSourceLabel = "\(cfg.stage15Model) (\(outcome.segments.count) lines)"
                self.alignSubCompareReference()
                self.recomputeSubCompareTimingScores(reapplyMode: false)
                self.subCompareStatusMessage = "Transcribed \(outcome.segments.count) lines."
                self.notifySubCompareMutated()
                if let mockEnrichResponses {
                    self.runSubCompareStage25Enrichment(
                        segments: outcome.segments, sourceLabel: cfg.stage15Model, enrichmentFingerprint: fingerprints.stage25,
                        launchOverride: launchOverride, mockBatchResponses: mockEnrichResponses
                    )
                }
            } catch {
                guard self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
                self.isSubCompareBusy = false
                self.subCompareErrorMessage = error.localizedDescription
            }
        }
    }

    func runSubCompareStage25Enrichment(
        segments: [CachedSTTSegment],
        sourceLabel: String,
        enrichmentFingerprint: String? = nil,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        guard !segments.isEmpty, !isSubCompareBusy, subComparePolishTask == nil else { return }
        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            subCompareStatusMessage = "Loaded \(sourceLabel) (sync Python worker in Settings > Dependencies to generate Romaji & AI Translation)."
            return
        }
        launch.clearEndpointCredentials()

        let cfg = engines.configuration
        let presetSnapshot = makeSubComparePresetSnapshot()
        let remoteServer = cfg.translatorEngine == .remoteLAN
            ? engines.remoteServer(id: cfg.stage25RemoteServerID)
            : nil
        let resolvedBaseURL = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        var effectiveEngines = cfg
        if mockBatchResponses == nil {
            do {
                let secrets = try Stage25Runner.secretEnvironment(
                    for: cfg.translatorEngine,
                    romanizer: cfg.romanizerEngine,
                    model: cfg.translatorModel,
                    remoteServer: remoteServer,
                    readSecret: { [weak self] account in
                        (try? self?.engines.secretStore.read(account: account)) ?? nil
                    },
                    readRemoteToken: { [weak self] server in
                        self?.engines.readRemoteServerToken(for: server)
                    }
                )
                try launch.setEndpointEnvironment(secrets, for: .primary)
            } catch {
                // Still run offline deterministic Romaji even when cloud translation key isn't saved yet!
                effectiveEngines.translatorEngine = .disabled
                effectiveEngines.romanizerEngine = .deterministic
            }
        }

        let request = Stage25RunRequest(
            jobUID: subCompareSessionID,
            sttSegments: segments,
            preset: presetSnapshot,
            engines: effectiveEngines,
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: nil,
            fallbackModel: nil,
            fallbackBaseURL: nil,
            launchConfiguration: launch,
            cacheRootDirectory: presetAssetsRootDirectory,
            stage25Fingerprint: enrichmentFingerprint ?? "sub-compare-enrich-\(subCompareSessionID.uuidString)-\(segments.count)",
            mockBatchResponses: mockBatchResponses
        )

        isSubCompareBusy = true
        subCompareErrorMessage = nil
        subCompareStatusMessage = "Generating Romaji & AI English reference for \(sourceLabel)…"
        let capturedSessionID = subCompareSessionID
        let procBox = WorkerProcessBox()
        subCompareEnrichProcessBox = procBox
        subCompareEnrichTask = Task { @MainActor [weak self] in
            guard let self, self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
            defer {
                if self.subCompareEnrichProcessBox === procBox { self.subCompareEnrichTask = nil }
            }
            let onProgress: @Sendable (Stage25ProgressUpdate) -> Void = { [weak self] update in
                Task { @MainActor in
                    guard let self, self.subCompareSessionID == capturedSessionID,
                          self.subCompareEnrichProcessBox === procBox, self.subCompareEnrichTask != nil else { return }
                    self.subCompareStatusMessage = update.message
                }
            }
            do {
                let outcome = try await Stage25Runner.run(request: request, processBox: procBox, onProgress: onProgress)
                guard self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
                self.isSubCompareBusy = false
                guard !outcome.pausedRateLimited, !outcome.wasCancelled else {
                    self.subCompareStatusMessage = outcome.pausedRateLimited
                        ? "Translation paused at the API limit. Try again to resume."
                        : "Translation cancelled."
                    return
                }
                let enriched = Dictionary(outcome.segments.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                self.subCompareOriginalCCCues = self.subCompareOriginalCCCues.map { cue in
                    var copy = cue
                    if let reference = enriched[cue.id] { copy.reference = reference }
                    return copy
                }
                self.alignSubCompareReference()
                self.subCompareStatusMessage = request.engines.translatorEngine == .disabled
                    ? "Generated Romanization only. Check the translation engine and credentials in Settings."
                    : "Enriched \(outcome.segments.count) lines from \(sourceLabel)."
                self.notifySubCompareMutated()
            } catch {
                guard self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
                self.isSubCompareBusy = false
                self.subCompareErrorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - S-045 Conflict Judge

    var canJudgeSubCompareConflicts: Bool {
        subCompareTracks.count >= 2 && subCompareRows.contains(where: \.canJudge)
    }

    func cancelSubCompareJudge() {
        guard let task = subCompareJudgeTask else { return }
        task.cancel()
        subCompareJudgeProcessBox.terminateTreeAndClear()
        subCompareJudgeTask = nil
        isSubCompareBusy = false
        subCompareStatusMessage = nil
    }

    func judgeSubCompareConflicts() {
        guard canJudgeSubCompareConflicts, !isSubCompareBusy, subComparePolishTask == nil,
              subCompareJudgeTask == nil else { return }
        workerSync.syncSourcesOnLaunch()
        guard let launch = workerSync.makeLaunchConfiguration(uvPath: dependencies.probes[.uv]?.executablePath) else {
            subCompareErrorMessage = LinePolishRunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }
        let cfg = engines.configuration
        let target: LinePolishProviderTarget
        do {
            target = try ConflictJudgeRunner.target(engines: cfg, servers: engines.remoteServers)
        } catch {
            subCompareErrorMessage = error.localizedDescription
            return
        }
        let glossary = makeSubComparePresetSnapshot().glossaryEntries.map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }
        let rows = subCompareRows
        let capturedSessionID = subCompareSessionID
        let box = WorkerProcessBox()
        subCompareJudgeProcessBox = box
        isSubCompareBusy = true
        subCompareErrorMessage = nil
        subCompareStatusMessage = "Judging conflicts with \(target.model)…"
        subCompareJudgeTask = Task { @MainActor [weak self] in
            guard let self, self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
            defer {
                if self.subCompareJudgeProcessBox === box {
                    self.subCompareJudgeTask = nil
                    self.isSubCompareBusy = false
                }
            }
            let onEvent: @Sendable (WorkerEvent) -> Void = { [weak self] event in
                guard let message = event.message, event.kind == .progress || event.kind == .rateLimited else { return }
                Task { @MainActor in
                    guard let self, self.subCompareSessionID == capturedSessionID, !Task.isCancelled,
                          self.subCompareJudgeProcessBox === box, self.subCompareJudgeTask != nil else { return }
                    self.subCompareStatusMessage = message
                }
            }
            do {
                let verdicts = try await ConflictJudgeRunner.run(
                    rows: rows, glossary: glossary, target: target, secretStore: self.engines.secretStore,
                    remoteToken: target.remoteServer.flatMap { self.engines.readRemoteServerToken(for: $0) },
                    maxWait: cfg.geminiMaxRateLimitWaitSeconds, launch: launch, processBox: box, onEvent: onEvent
                )
                guard self.subCompareSessionID == capturedSessionID, !Task.isCancelled,
                      self.subCompareJudgeProcessBox === box else { return }
                let current = Set(self.subCompareRows.filter(\.canJudge).map(\.id))
                self.subCompareVerdicts = Dictionary(
                    verdicts.filter { current.contains($0.rowID) }.map { ($0.rowID, $0) },
                    uniquingKeysWith: { first, _ in first }
                )
                self.subCompareStatusMessage = "AI Judge returned \(self.subCompareVerdicts.count) picks for \(current.count) conflicts."
                self.notifySubCompareMutated()
            } catch {
                guard self.subCompareSessionID == capturedSessionID, !Task.isCancelled,
                      self.subCompareJudgeProcessBox === box else { return }
                self.subCompareStatusMessage = nil
                self.subCompareErrorMessage = error.localizedDescription
            }
        }
    }

    var hasHighConfidenceSubComparePicks: Bool {
        subCompareRows.contains { $0.applicablePick(verdict: subCompareVerdicts[$0.id]) != nil }
    }

    func applyHighConfidenceSubComparePicks(undoManager: UndoManager?) {
        guard !isSubCompareBusy else { return }
        let before = subCompareRows
        var updated = before
        var priorRows: [UUID: SubCompareRow] = [:]
        for (i, row) in before.enumerated() {
            guard let cell = row.applicablePick(verdict: subCompareVerdicts[row.id]) else { continue }
            updated[i].selectedTrackSlot = cell.slotIndex
            updated[i].masterText = cell.text
            updated[i].masterIsItalic = cell.isItalic
            updated[i].masterIsTopZone = cell.isTopZone
            updated[i].isReviewed = true
            priorRows[row.id] = row
        }
        let count = priorRows.count
        guard count > 0 else { return }
        let originals = priorRows
        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            // A new reference can arrive between applying the picks and undoing them.
            var restored = model.subCompareRows
            for i in restored.indices {
                guard let source = originals[restored[i].id] else { continue }
                restored[i].selectedTrackSlot = source.selectedTrackSlot
                restored[i].masterText = source.masterText
                restored[i].masterIsItalic = source.masterIsItalic
                restored[i].masterIsTopZone = source.masterIsTopZone
                restored[i].isReviewed = source.isReviewed
            }
            model.subCompareRows = restored
            model.refreshSubCompareLiveSubtitles()
            model.notifySubCompareMutated()
            model.subCompareStatusMessage = "Undid AI picks."
        }
        undoManager?.setActionName("Apply High-Confidence AI Picks")
        subCompareRows = updated
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
        subCompareStatusMessage = "Applied \(count) high-confidence AI picks (⌘Z to undo)."
    }

    // MARK: - S-034 AI Naturalness Polish (English + Romanization ONLY)

    func askAIToPolishSubCompareRow(
        rowID: UUID,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockResponses: [String]? = nil
    ) {
        guard !isSubCompareBusy, subComparePolishTask == nil else { return }
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let row = subCompareRows[idx]

        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            subCompareErrorMessage = LinePolishRunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }
        launch.clearEndpointCredentials()

        let target: LinePolishProviderTarget
        do {
            target = try LinePolishRunner.resolveTarget(engines: engines.configuration, remoteServers: engines.remoteServers)
        } catch {
            subCompareErrorMessage = error.localizedDescription
            return
        }
        if mockResponses == nil {
            do {
                let secrets = try LinePolishRunner.secretEnvironment(
                    for: target,
                    readSecret: { [weak self] account in
                        (try? self?.engines.secretStore.read(account: account)) ?? nil
                    },
                    readRemoteToken: { [weak self] server in
                        self?.engines.readRemoteServerToken(for: server)
                    }
                )
                try launch.setEndpointEnvironment(secrets, for: .primary)
            } catch {
                subCompareErrorMessage = error.localizedDescription
                return
            }
        }

        let candidates: [WorkerPolishCandidate] = subCompareTracks.compactMap { track in
            guard let cell = row.cells[track.slotIndex] else { return nil }
            return WorkerPolishCandidate(slotIndex: track.slotIndex, label: track.label, text: cell.text)
        }
        let prevContext = subCompareRows[max(0, idx - 2)..<idx].map {
            WorkerPolishContextLine(text: $0.masterText, romaji: $0.romaji)
        }
        let nextContext = subCompareRows[min(subCompareRows.count, idx + 1)..<min(subCompareRows.count, idx + 3)].map {
            WorkerPolishContextLine(text: $0.masterText, romaji: $0.romaji)
        }
        let presetSnapshot = makeSubComparePresetSnapshot()
        let glossary = presetSnapshot.glossaryEntries.map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }

        let request = LinePolishRunRequest(
            target: target,
            sourceLanguage: presetSnapshot.sourceLanguage,
            currentMasterText: row.masterText,
            candidates: candidates,
            originalCC: row.originalCC,
            romaji: row.romaji,
            aiTranslation: row.aiTranslation,
            prevContext: prevContext,
            nextContext: nextContext,
            glossary: glossary,
            toneHint: subComparePolishToneHint.rawValue,
            maxRateLimitWaitSeconds: engines.configuration.geminiMaxRateLimitWaitSeconds,
            launchConfiguration: launch,
            mockResponses: mockResponses
        )

        subComparePolishingRowID = rowID
        subCompareErrorMessage = nil
        subCompareStatusMessage = "Polishing row #\(row.rowIndex) with \(target.model)…"
        let capturedSessionID = subCompareSessionID
        let procBox = WorkerProcessBox()
        subComparePolishProcessBox = procBox
        subComparePolishTask = Task { @MainActor [weak self] in
            guard let self, self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
            defer {
                if self.subComparePolishProcessBox === procBox { self.subComparePolishTask = nil }
            }
            let onProgress: @Sendable (String) -> Void = { [weak self] msg in
                Task { @MainActor in
                    guard let self, self.subCompareSessionID == capturedSessionID,
                          self.subComparePolishProcessBox === procBox, self.subComparePolishTask != nil else { return }
                    self.subCompareStatusMessage = msg
                }
            }
            do {
                let outcome = try await LinePolishRunner.run(request: request, processBox: procBox, onProgress: onProgress)
                guard self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
                self.subComparePolishingRowID = nil
                guard self.subCompareRows.contains(where: { $0.id == rowID && $0.masterText == row.masterText }) else { return }
                self.subComparePolishSuggestions[rowID] = outcome.suggestions
                self.subCompareStatusMessage = "Generated \(outcome.suggestions.count) English suggestions for row #\(row.rowIndex)."
            } catch {
                guard self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
                self.subComparePolishingRowID = nil
                self.subCompareErrorMessage = error.localizedDescription
            }
        }
    }

    func applySubComparePolishSuggestion(
        rowID: UUID,
        suggestion: LinePolishSuggestion,
        undoManager: UndoManager? = nil
    ) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let before = subCompareRows[idx]
        if before.masterText != suggestion.text { subCompareRows[idx].userModifiedText = true }
        subCompareRows[idx].masterText = suggestion.text
        subCompareRows[idx].aiPolishNote = "[\(suggestion.tone)] \(suggestion.note)"
        subCompareRows[idx].isReviewed = true
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            if let i = model.subCompareRows.firstIndex(where: { $0.id == rowID }) {
                model.subCompareRows[i] = before
                model.refreshSubCompareLiveSubtitles()
                model.notifySubCompareMutated()
            }
        }
        undoManager?.setActionName("Apply AI Polish Suggestion")
    }

    // MARK: - Master Track Export

    func makeSubCompareExportableCues() -> [ExportableSubtitleCue] {
        subCompareRows.enumerated().compactMap { offset, row in
            let trimmed = row.masterText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return ExportableSubtitleCue(
                index: offset + 1,
                startMs: row.masterStartMs,
                endMs: row.masterEndMs,
                zone: row.masterIsTopZone ? .top : .bottom,
                text: trimmed,
                isItalic: row.masterIsItalic,
                speakerLabel: row.speakerLabel
            )
        }
    }

    func makeSubCompareReleaseNoteEntries() -> [TranslationRevisionEntry] {
        subCompareRows.compactMap { row in
            let pickedLabel: String = {
                if let slot = row.selectedTrackSlot,
                   let track = subCompareTracks.first(where: { $0.slotIndex == slot })
                {
                    return "Track \(slot + 1) (\(track.label))"
                }
                return "Master Edit"
            }()
            guard !row.aiPolishNote.isEmpty || row.status != .identical else { return nil }
            let anchorText = row.cells[subCompareAnchorSlot]?.text ?? row.masterText
            let note = row.aiPolishNote.isEmpty
                ? "Picked \(pickedLabel) · Timing \(row.timingSource.shortLabel)"
                : "Picked \(pickedLabel) · Timing \(row.timingSource.shortLabel) · \(row.aiPolishNote)"
            return TranslationRevisionEntry(
                cueID: row.id,
                timestampMs: row.masterStartMs,
                originalText: anchorText,
                revisedText: row.masterText,
                audioContext: row.romaji.isEmpty ? row.originalCC : row.romaji,
                rationale: note
            )
        }
    }

    func defaultSubCompareExportDirectory() -> URL {
        if let videoURL = subCompareVideoURL {
            let parent = videoURL.deletingLastPathComponent()
            if FileManager.default.isWritableFile(atPath: parent.path) {
                return parent
            }
        }
        if let firstPath = subCompareTracks.compactMap(\.sourcePath).first {
            let parent = URL(fileURLWithPath: firstPath).deletingLastPathComponent()
            if FileManager.default.isWritableFile(atPath: parent.path) {
                return parent
            }
        }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    @discardableResult
    func exportSubCompareMaster(
        to directory: URL,
        includeSRT: Bool = true,
        includeASS: Bool = true,
        includeReleaseNotes: Bool = false,
        styleOverride: ASSStyleOptions? = nil,
        extraASSBundles: [ASSNonDialogueBundle] = [],
        format: SubtitleExportFormat = .combined
    ) throws -> SubtitleExportResult {
        let cues = makeSubCompareExportableCues()
        guard !cues.isEmpty else {
            throw SubtitleExportError.noExportableCues
        }
        let preset = resolvedSubComparePreset()
        let stem = SubtitleExporter.baseFilenameStem(
            forVideoPath: subCompareVideoURL?.path ?? (format.isStandalone ? "" : subCompareTracks.compactMap(\.sourcePath).first ?? ""),
            fallbackTitle: subCompareSessionTitle.isEmpty ? "master_subtitles" : (format.isStandalone ? subCompareSessionTitle : "\(subCompareSessionTitle)_master")
        )
        let options = SubtitleExportOptions(
            exportSRT: includeSRT,
            exportASS: includeASS,
            exportReleaseNotes: includeReleaseNotes,
            videoWidth: subCompareVideoWidth,
            videoHeight: subCompareVideoHeight,
            title: subCompareSessionTitle,
            presetName: preset?.name ?? "Master Comparison",
            sourceLanguage: preset?.sourceLanguage ?? "jpn",
            assStyle: styleOverride ?? preset?.assStyleOptions ?? .default,
            assStyleMerge: resolvedSubCompareASSStyleMerge(),
            extraASSBundles: extraASSBundles
        )
        if format.isStandalone {
            return try SubtitleExporter.exportStandalone(
                cues: cues, stem: stem, to: directory, format: format, options: options
            )
        }
        return try SubtitleExporter.export(
            cues: cues,
            revisions: makeSubCompareReleaseNoteEntries(),
            stem: stem,
            to: directory,
            options: options,
            format: format
        )
    }

    // MARK: - Helpers

    func resolvedSubComparePreset() -> ShowPreset? {
        let presets = fetchPresets()
        if let selected = selectedPresetUID, let match = presets.first(where: { $0.uid == selected }) {
            return match
        }
        if let job = activeExportJob(), let match = resolvedPreset(for: job) {
            return match
        }
        return presets.first
    }

    private func makeSubComparePresetSnapshot() -> ShowPresetSnapshot {
        if let preset = resolvedSubComparePreset() {
            return ShowPresetSnapshot(
                sourceLanguage: preset.sourceLanguage,
                bottomZone: preset.bottomZone,
                hasTopZone: preset.hasTopZone,
                topZone: preset.topZone,
                exclusionMasks: preset.exclusionMasks,
                styleSampleFilenames: preset.styleSamples.map(\.filename),
                timingRules: preset.timingRules,
                glossaryEntries: preset.glossaryEntries
            )
        }
        return ShowPresetSnapshot(
            sourceLanguage: "jpn",
            bottomZone: .defaultBottomZone,
            hasTopZone: false,
            topZone: .defaultTopZone,
            exclusionMasks: [],
            styleSampleFilenames: [],
            timingRules: .default,
            glossaryEntries: []
        )
    }

    // MARK: - S-039 Consistency Linter & Non-Dialogue .ass Merger

    var subCompareTracksWithNonDialogueASS: [SubCompareTrack] {
        subCompareTracks.filter { track in
            if let pkg = track.nonDialogueASS {
                return !pkg.isEmpty
            }
            return false
        }
    }

    var subCompareConsistencyIssues: [MasterConsistencyIssue] {
        guard !subCompareRows.isEmpty else { return [] }
        let preset = resolvedSubComparePreset()
        let lines = subCompareRows.map { row in
            MasterConsistencyLine(
                id: row.id,
                index: row.rowIndex,
                startMs: row.masterStartMs,
                text: row.masterText,
                candidateTexts: row.cells.values.map(\.text)
            )
        }
        return MasterConsistencyLinter.lint(
            lines: lines,
            glossary: preset?.glossaryEntries ?? [],
            policy: preset?.honorificsPolicy ?? .flagMismatches
        )
    }

    func applySubCompareConsistencyFix(
        _ issue: MasterConsistencyIssue,
        undoManager: UndoManager? = nil
    ) {
        guard let suggested = issue.suggestedLineText else { return }
        updateSubCompareMasterText(rowID: issue.rowID, text: suggested, undoManager: undoManager)
        undoManager?.setActionName("Apply Canonical Fix")
    }

    func resolvedSubCompareASSStyleMerge() -> ASSMergeInput? {
        guard let slot = subCompareMergeNonDialogueSlot,
              let track = subCompareTracks.first(where: { $0.slotIndex == slot }),
              let pkg = track.nonDialogueASS,
              !pkg.isEmpty
        else { return nil }
        return ASSMergeInput(
            package: pkg,
            trackOffsetMs: track.effectiveOffsetMs,
            fpsScaleFactor: track.fpsScaleFactor
        )
    }

    // MARK: - S-041 Interactive Mini Audio Waveform Strip

    var subCompareCachedAudioWavURL: URL? {
        let sessionWav = stageCache.stage15AudioURL(for: subCompareSessionID)
        if AudioTrackExtractor.isValidWaveFile(at: sessionWav) {
            return sessionWav
        }
        for track in subCompareTracks {
            if let jobUID = track.sourceJobUID {
                let jobWav = stageCache.stage15AudioURL(for: jobUID)
                if AudioTrackExtractor.isValidWaveFile(at: jobWav) {
                    return jobWav
                }
            }
        }
        return nil
    }

    var subCompareHasWaveformMedia: Bool {
        subCompareCachedAudioWavURL != nil || subCompareVideoURL != nil
    }

    func subCompareNeighborSpans(for rowID: UUID) -> [WaveformNeighborSpan] {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return [] }
        var spans: [WaveformNeighborSpan] = []
        if idx > 0 {
            let prev = subCompareRows[idx - 1]
            spans.append(WaveformNeighborSpan(id: prev.id, startMs: prev.masterStartMs, endMs: prev.masterEndMs, label: "#\(prev.rowIndex)"))
        }
        if idx + 1 < subCompareRows.count {
            let next = subCompareRows[idx + 1]
            spans.append(WaveformNeighborSpan(id: next.id, startMs: next.masterStartMs, endMs: next.masterEndMs, label: "#\(next.rowIndex)"))
        }
        return spans
    }

    func loadSubCompareWaveformForSelectedRow() {
        subCompareWaveformTask?.cancel()
        subCompareWaveformTask = nil

        guard subCompareShowWaveformStrip,
              let row = subCompareSelectedRow,
              subCompareHasWaveformMedia
        else {
            isLoadingSubCompareWaveform = false
            subCompareWaveformError = nil
            if !subCompareHasWaveformMedia {
                subCompareWaveformWindow = nil
            }
            return
        }

        let mediaDurationMs: Int? = subComparePlayer.durationMs > 0 ? subComparePlayer.durationMs : nil
        let range = AudioWaveformExtractor.computeWindowRange(
            cueStartMs: row.masterStartMs,
            cueEndMs: row.masterEndMs,
            mediaDurationMs: mediaDurationMs
        )

        // Deterministic offline preview in snapshot / selftest environments (zero subprocess)
        if Store.isOverridden {
            subCompareWaveformWindow = AudioWaveformWindow.syntheticPreview(
                windowStartMs: range.startMs,
                windowEndMs: range.endMs
            )
            isLoadingSubCompareWaveform = false
            subCompareWaveformError = nil
            return
        }

        let cachedWav = subCompareCachedAudioWavURL
        let videoURL = subCompareVideoURL
        let audioTrackIdx = max(0, subComparePlayer.selectedAudioTrackID - 1)
        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let cache = subCompareWaveformCache
        let cueStart = row.masterStartMs
        let cueEnd = row.masterEndMs

        isLoadingSubCompareWaveform = true
        subCompareWaveformError = nil

        let sessionID = subCompareSessionID
        subCompareWaveformTask = Task { @MainActor [weak self] in
            do {
                let extracted = try await cache.loadWindow(
                    cachedWavURL: cachedWav,
                    videoURL: videoURL,
                    audioTrackIndex: audioTrackIdx,
                    ffmpegPath: ffmpegPath,
                    cueStartMs: cueStart,
                    cueEndMs: cueEnd,
                    mediaDurationMs: mediaDurationMs
                )
                guard let self, self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
                self.subCompareWaveformWindow = extracted
                self.isLoadingSubCompareWaveform = false
                self.subCompareWaveformError = nil
            } catch is CancellationError {
                // Superseded by rapid row stepping — leave the newer task in charge.
            } catch {
                guard let self, self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
                self.isLoadingSubCompareWaveform = false
                self.subCompareWaveformError = error.localizedDescription
            }
        }
    }

    // MARK: - S-036 Persistent Sessions, Consensus Auto-Fill & Conflict Stepping

    var subCompareUnreviewedConflictCount: Int {
        subCompareRows.filter { $0.status != .identical && !$0.isReviewed }.count
    }

    var subCompareConsensusEligibleCount: Int {
        let slots = subCompareTracks.map(\.slotIndex)
        guard slots.count >= 2 else { return 0 }
        return subCompareRows.filter { !$0.isReviewed && SubCompareConsensusEngine.isConsensusRow($0, loadedSlots: slots) }.count
    }

    func makeCurrentSubCompareSessionSnapshot() -> SubCompareSession {
        var session = SubCompareSession(
            id: subCompareSessionID,
            title: subCompareSessionTitle,
            tracks: subCompareTracks,
            anchorSlotIndex: subCompareAnchorSlot,
            alignmentMode: subCompareAlignmentMode,
            timingMode: subCompareTimingMode,
            pinnedTimingSlot: subComparePinnedTimingSlot,
            rows: subCompareRows,
            selectedRowID: subCompareSelectedRowID,
            attachedVideoPath: subCompareVideoURL?.path,
            videoWidth: subCompareVideoWidth,
            videoHeight: subCompareVideoHeight,
            originalCCSourceLabel: subCompareOriginalCCSourceLabel,
            originalCCCues: subCompareOriginalCCCues,
            sceneCutMs: subCompareSceneCutMs,
            trackScores: subCompareTrackScores,
            recommendedTimingSlot: subCompareRecommendedSlot,
            mergeNonDialogueSlot: subCompareMergeNonDialogueSlot
        )
        session.conflictVerdicts = subCompareVerdicts
        return session
    }

    func persistCurrentSubCompareSession() {
        guard !subCompareTracks.isEmpty || !subCompareRows.isEmpty else { return }
        let snapshot = makeCurrentSubCompareSessionSnapshot()
        try? subCompareSessionStore.save(snapshot, markAsLastActive: true)
        subCompareSavedSessions = subCompareSessionStore.listSummaries()
    }

    func refreshSubCompareSessionList() {
        subCompareSavedSessions = subCompareSessionStore.listSummaries()
    }

    func restoreLastSubCompareSessionIfNeeded() {
        refreshSubCompareSessionList()
        guard !Store.isOverridden, subCompareTracks.isEmpty else { return }
        guard let restored = subCompareSessionStore.loadLastActive() else { return }
        applySubCompareSession(restored)
    }

    func applySubCompareSession(_ session: SubCompareSession) {
        cancelSubCompareBackgroundWork()
        subComparePlayer.teardown()
        subCompareChapters = []
        subCompareAudioTracks = []
        subCompareSTTLanguageOverride = nil
        subCompareSessionID = session.id
        subCompareSessionTitle = session.title
        subCompareTracks = session.tracks
        subCompareAnchorSlot = session.anchorSlotIndex
        subCompareAlignmentMode = session.alignmentMode
        subCompareTimingMode = session.timingMode
        subComparePinnedTimingSlot = session.pinnedTimingSlot
        subCompareVerdicts = session.conflictVerdicts
        subCompareRows = session.rows.map { saved in
            guard saved.cells.values.contains(where: { $0.wordDiff == nil }) else { return saved }
            var row = saved
            let diffs = SubCompareWordDiff.compare(row.cells.mapValues(\.text), anchorSlot: session.anchorSlotIndex)
            for (slot, segments) in diffs { row.cells[slot]?.wordDiff = segments }
            return row
        }
        subCompareSelectedRowID = session.selectedRowID ?? session.rows.first?.id
        subCompareVideoWidth = session.videoWidth
        subCompareVideoHeight = session.videoHeight
        subCompareOriginalCCSourceLabel = session.originalCCSourceLabel
        subCompareOriginalCCCues = session.originalCCCues
        subCompareSceneCutMs = session.sceneCutMs
        subCompareTrackScores = session.trackScores
        subCompareRecommendedSlot = session.recommendedTimingSlot
        subCompareMergeNonDialogueSlot = session.mergeNonDialogueSlot
        subComparePolishSuggestions = [:]
        subCompareErrorMessage = nil

        if let path = session.attachedVideoPath, !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            subCompareVideoURL = url
            if !Store.isOverridden {
                ensureSubComparePlayerReady()
                subComparePlayer.openVideo(url: url, initialSeekMs: subCompareSelectedRow?.masterStartMs)
                refreshSubCompareLiveSubtitles()
            }
        } else {
            subCompareVideoURL = nil
        }
        refreshSubCompareSessionList()
    }

    func newSubCompareSession() {
        persistCurrentSubCompareSession()
        resetSubCompareSession()
    }

    private func resetSubCompareSession() {
        cancelSubCompareBackgroundWork()
        subComparePlayer.teardown()
        subCompareAudioTracks = []
        subCompareSTTLanguageOverride = nil
        subCompareVerdicts.removeAll()
        subCompareSessionID = UUID()
        subCompareSessionTitle = "Untitled Comparison"
        subCompareTracks = []
        subCompareAnchorSlot = 0
        subCompareMergeNonDialogueSlot = nil
        subCompareChapters = []
        subCompareAlignmentMode = .autoHybrid
        subCompareTimingMode = .recommendedTrack
        subComparePinnedTimingSlot = nil
        subCompareFilter = .all
        subCompareRows = []
        subCompareSelectedRowID = nil
        subCompareTrackScores = []
        subCompareRecommendedSlot = 0
        subCompareVideoURL = nil
        subCompareVideoWidth = 1920
        subCompareVideoHeight = 1080
        subCompareOriginalCCSourceLabel = nil
        subCompareOriginalCCCues = []
        subCompareSceneCutMs = []
        subComparePolishSuggestions = [:]
        subCompareErrorMessage = nil
        subCompareStatusMessage = "Started a new Sub Compare session."
        refreshSubCompareSessionList()
    }

    func openSubCompareSession(id: UUID) {
        if id == subCompareSessionID { return }
        persistCurrentSubCompareSession()
        do {
            let loaded = try subCompareSessionStore.load(id: id)
            applySubCompareSession(loaded)
            try? subCompareSessionStore.save(loaded, markAsLastActive: true)
            subCompareStatusMessage = "Restored session '\(loaded.title)'."
        } catch {
            subCompareErrorMessage = "Could not open session: \(error.localizedDescription)"
        }
    }

    func deleteSubCompareSession(id: UUID) {
        do {
            try subCompareSessionStore.delete(id: id)
            refreshSubCompareSessionList()
            if id == subCompareSessionID {
                if let next = subCompareSessionStore.loadLastActive() {
                    applySubCompareSession(next)
                } else {
                    resetSubCompareSession()
                }
            }
            subCompareStatusMessage = "Deleted Sub Compare session."
        } catch {
            subCompareErrorMessage = "Could not delete session: \(error.localizedDescription)"
        }
    }

    /// 1-click "Auto-Fill Consensus Rows" (S-036) with single atomic ⌘Z undo.
    @discardableResult
    func autoFillSubCompareConsensusRows(undoManager: UndoManager? = nil) -> Int {
        let loadedSlots = subCompareTracks.map(\.slotIndex)
        guard loadedSlots.count >= 2 else {
            subCompareStatusMessage = "Load at least 2 tracks to auto-fill consensus rows."
            return 0
        }
        let preferredSlot = subCompareTrackScores.first?.slotIndex ?? subCompareAnchorSlot
        let before = subCompareRows
        let (updated, filledCount) = SubCompareConsensusEngine.autoFillConsensusRows(
            in: before,
            loadedSlots: loadedSlots,
            preferredSlot: preferredSlot
        )
        guard filledCount > 0 else {
            subCompareStatusMessage = "No remaining unreviewed consensus rows to auto-fill."
            return 0
        }

        subCompareRows = updated
        refreshSubCompareLiveSubtitles()
        persistCurrentSubCompareSession()
        subCompareStatusMessage = "Auto-filled \(filledCount) consensus row\(filledCount == 1 ? "" : "s") (⌘Z to undo)."

        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { model in
            guard model.subCompareUndoEpoch == epoch else { return }
            model.subCompareRows = before
            model.refreshSubCompareLiveSubtitles()
            model.persistCurrentSubCompareSession()
            model.subCompareStatusMessage = "Undid Consensus Auto-Fill."
        }
        undoManager?.setActionName("Auto-Fill Consensus Rows")
        return filledCount
    }

    /// Jumps strictly to the next (`direction >= 0`) or previous (`direction < 0`) conflict row and seeks embedded mpv.
    @discardableResult
    func jumpToSubCompareConflict(direction: Int) -> UUID? {
        guard let nextID = SubCompareConsensusEngine.stepConflictRowID(
            in: subCompareRows,
            currentRowID: subCompareSelectedRowID,
            direction: direction
        ) else {
            subCompareStatusMessage = "All rows match with zero remaining conflicts."
            return nil
        }

        // Ensure target conflict row is visible if the active filter would hide it
        if !visibleSubCompareRows.contains(where: { $0.id == nextID }) {
            subCompareFilter = .all
        }
        seekSubComparePlayer(toRowID: nextID)
        return nextID
    }
}
