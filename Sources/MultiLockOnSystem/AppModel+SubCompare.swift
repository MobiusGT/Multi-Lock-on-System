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
/// overrides, Original-Language CC direct-to-Stage 2.5 (skipping Whisper) + on-demand JP Audio STT,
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
        let jobCues = fetchCues().filter { $0.jobUID == job.uid }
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
        let parsed = SubtitleFileParser.fromExportableCues(exportables)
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

        // Reuse the job's enriched STT layers directly if none loaded yet!
        if subCompareOriginalCCCues.isEmpty {
            let sttCues: [CachedEnrichedSTTSegment] = jobCues.compactMap { cue in
                guard !cue.sttOriginal.isEmpty || !cue.sttRomanized.isEmpty || !cue.sttEnglish.isEmpty else {
                    return nil
                }
                return CachedEnrichedSTTSegment(
                    id: cue.uid,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    language: resolvedPreset(for: job)?.sourceLanguage ?? "jpn",
                    text: cue.sttOriginal,
                    romanized: cue.sttRomanized,
                    englishTranslation: cue.sttEnglish
                )
            }
            if !sttCues.isEmpty {
                subCompareOriginalCCCues = sttCues.enumerated().map { idx, seg in
                    SubCompareCue(index: idx + 1, startMs: seg.startMs, endMs: seg.endMs, text: seg.text)
                }
                subCompareOriginalCCSourceLabel = "Job STT (\(sttCues.count) lines)"
            }
        }

        realignSubCompareTracks(autoEstimateOffsets: true, preserveMasterEdits: false)

        // Populate aligned reference fields from imported job cues if present
        let jobEnriched: [CachedEnrichedSTTSegment] = jobCues.compactMap { cue in
            guard !cue.sttOriginal.isEmpty || !cue.sttRomanized.isEmpty || !cue.sttEnglish.isEmpty else { return nil }
            return CachedEnrichedSTTSegment(
                id: cue.uid,
                startMs: cue.startMs,
                endMs: cue.endMs,
                language: resolvedPreset(for: job)?.sourceLanguage ?? "jpn",
                text: cue.sttOriginal,
                romanized: cue.sttRomanized,
                englishTranslation: cue.sttEnglish
            )
        }
        if !jobEnriched.isEmpty {
            subCompareRows = OriginalCCReferenceHelper.alignReferenceLayers(
                rows: subCompareRows,
                enrichedSegments: jobEnriched
            )
        }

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
        guard !subCompareTracks.isEmpty else {
            subCompareRows = []
            subCompareTrackScores = []
            notifySubCompareMutated()
            return
        }

        let previousByIndex = Dictionary(uniqueKeysWithValues: subCompareRows.map { ($0.rowIndex, $0) })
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
                    if prev.isReviewed {
                        mergedRows[i].masterText = prev.masterText
                        mergedRows[i].selectedTrackSlot = prev.selectedTrackSlot
                        mergedRows[i].isReviewed = prev.isReviewed
                        mergedRows[i].aiPolishNote = prev.aiPolishNote
                    }
                    if prev.timingSource == .manual {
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

        undoManager?.registerUndo(withTarget: self) { model in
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
        let after = TimingRecommendationEngine.applyRowTimingOverride(
            row: before,
            source: source,
            customStartMs: customStartMs,
            customEndMs: customEndMs,
            speechIntervals: subCompareSpeechIntervals,
            sceneCutMs: subCompareSceneCutMs
        )
        subCompareRows[idx] = after
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        undoManager?.registerUndo(withTarget: self) { model in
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
        subCompareRows[idx] = TimingRecommendationEngine.nudgeRowTiming(
            row: before,
            deltaStartMs: deltaStartMs,
            deltaEndMs: deltaEndMs
        )
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        undoManager?.registerUndo(withTarget: self) { model in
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
        subCompareRows[idx].selectedTrackSlot = slot
        subCompareRows[idx].masterText = cell.text
        subCompareRows[idx].masterIsItalic = cell.isItalic
        subCompareRows[idx].masterIsTopZone = cell.isTopZone
        subCompareRows[idx].isReviewed = true
        subCompareSelectedRowID = rowID
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        undoManager?.registerUndo(withTarget: self) { model in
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
        guard previous != text else { return }

        subCompareRows[idx].masterText = text
        subCompareRows[idx].isReviewed = true
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        undoManager?.registerUndo(withTarget: self) { model in
            if let i = model.subCompareRows.firstIndex(where: { $0.id == rowID }) {
                model.subCompareRows[i].masterText = previous
                model.subCompareRows[i].isReviewed = previousReviewed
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
        undoManager?.registerUndo(withTarget: self) { model in
            model.toggleSubCompareMasterItalic(rowID: rowID, undoManager: nil)
        }
        undoManager?.setActionName("Toggle Master Italic")
    }

    func toggleSubCompareMasterTopZone(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        subCompareRows[idx].masterIsTopZone.toggle()
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
        undoManager?.registerUndo(withTarget: self) { model in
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
        firstRow.masterEndMs = midMs
        firstRow.masterText = firstText
        firstRow.timingSource = .manual

        let secondRow = SubCompareRow(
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

        subCompareRows[idx] = firstRow
        subCompareRows.insert(secondRow, at: idx + 1)
        reindexSubCompareRows()
        subCompareSelectedRowID = secondRow.id
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        undoManager?.registerUndo(withTarget: self) { model in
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

        subCompareRows[idx].masterText = combinedText
        subCompareRows[idx].masterEndMs = max(subCompareRows[idx].masterEndMs, next.masterEndMs)
        subCompareRows[idx].timingSource = .manual
        subCompareRows[idx].isReviewed = true
        subCompareRows.remove(at: idx + 1)
        reindexSubCompareRows()
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        undoManager?.registerUndo(withTarget: self) { model in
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

        undoManager?.registerUndo(withTarget: self) { model in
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

    func attachVideoToSubCompare(url: URL) {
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

        Task { @MainActor [weak self] in
            guard let self else { return }

            // 1. Probe media off-main for resolution + embedded original-language text softsubs
            if let ffprobePath, !ffprobePath.isEmpty {
                let probed = try? await MediaProbeService.probe(videoURL: url, ffprobePath: ffprobePath)

                if let probed {
                    self.subCompareVideoWidth = max(320, probed.width)
                    self.subCompareVideoHeight = max(240, probed.height)
                    self.subCompareChapters = probed.chapters
                    self.refreshSubCompareLiveSubtitles()

                    // S-034: Auto-check embedded original-language text softsub (skipping Whisper!)
                    if self.subCompareOriginalCCCues.isEmpty,
                       let ccTrack = OriginalCCReferenceHelper.findBestEmbeddedOriginalSubtitleTrack(
                           in: probed,
                           sourceLanguage: sourceLang
                       ),
                       let ffmpegPath, !ffmpegPath.isEmpty
                    {
                        self.subCompareStatusMessage = "Found embedded \(ccTrack.displayLabel) — extracting original CC…"
                        let outURL = cacheRoot
                            .appending(path: "sub_compare_cc", directoryHint: .isDirectory)
                            .appending(path: "\(self.subCompareSessionID.uuidString).\(ccTrack.preferredTextExtension)", directoryHint: .notDirectory)

                        let extracted = await Task.detached(priority: .userInitiated) {
                            try? SoftsubExtractor.extract(
                                ffmpegPath: ffmpegPath,
                                inputPath: url.path,
                                track: ccTrack,
                                outputURL: outURL
                            )
                        }.value

                        if let extracted {
                            self.loadOriginalCCReference(from: extracted, label: "Embedded \(ccTrack.shortCodecLabel) (\(ccTrack.languageCode ?? sourceLang))")
                        }
                    }
                }
            }

            // 2. Load cached (or compute background) FFmpeg scene cuts for S-033 timing quality & snapping
            let sceneCacheDir = cacheRoot.appending(path: "cache/scene_cuts", directoryHint: .isDirectory)
            if let cached = SceneCutDetector.loadCachedSceneCuts(in: sceneCacheDir, videoURL: url) {
                self.subCompareSceneCutMs = cached
                self.recomputeSubCompareTimingScores(reapplyMode: false)
                self.notifySubCompareMutated()
            } else if let ffmpegPath, !ffmpegPath.isEmpty {
                let cuts: [Int] = await Task.detached(priority: .utility) {
                    let proc = Process()
                    proc.executableURL = URL(fileURLWithPath: ffmpegPath)
                    proc.arguments = SceneCutDetector.ffmpegArguments(videoURL: url)
                    let errPipe = Pipe()
                    proc.standardInput = FileHandle.nullDevice
                    proc.standardOutput = FileHandle.nullDevice
                    proc.standardError = errPipe
                    guard (try? proc.run()) != nil else { return [] }
                    let data = errPipe.fileHandleForReading.readDataToEndOfFile()
                    proc.waitUntilExit()
                    let stderr = String(data: data, encoding: .utf8) ?? ""
                    let parsed = SceneCutDetector.parseShowinfoOutput(stderr)
                    if !parsed.isEmpty {
                        SceneCutDetector.saveCachedSceneCuts(parsed, in: sceneCacheDir, videoURL: url)
                    }
                    return parsed
                }.value

                if !cuts.isEmpty {
                    self.subCompareSceneCutMs = cuts
                    self.recomputeSubCompareTimingScores(reapplyMode: false)
                    self.notifySubCompareMutated()
                }
            }
        }
    }

    // MARK: - S-034 Original-Language Reference (JP CC First -> Direct Stage 2.5, Whisper Fallback)

    func attachExternalOriginalCC(url: URL) {
        loadOriginalCCReference(from: url, label: url.lastPathComponent)
    }

    /// Parses Original-Language CC and runs it straight through Stage 2.5 (`cutlet` Romaji + single-shot AI JP->EN),
    /// completely skipping Stage 1.5 Whisper!
    func loadOriginalCCReference(
        from url: URL,
        label: String,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        do {
            let cues = try SubtitleFileParser.parse(url: url)
            guard !cues.isEmpty else {
                subCompareErrorMessage = "No dialogue cues found in original-language CC file \(url.lastPathComponent)."
                return
            }
            subCompareOriginalCCCues = cues
            subCompareOriginalCCSourceLabel = "\(label) (\(cues.count) lines)"
            subCompareErrorMessage = nil

            let lang = resolvedSubComparePreset()?.sourceLanguage ?? "jpn"
            let sttSegments = OriginalCCReferenceHelper.cachedSTTSegments(from: cues, language: lang)

            // Immediately attach raw Original CC to rows and rescore track timing against CC speech bounds
            let rawEnriched = sttSegments.map {
                CachedEnrichedSTTSegment(
                    id: $0.id,
                    startMs: $0.startMs,
                    endMs: $0.endMs,
                    language: $0.language,
                    text: $0.text,
                    romanized: "",
                    englishTranslation: ""
                )
            }
            subCompareRows = OriginalCCReferenceHelper.alignReferenceLayers(rows: subCompareRows, enrichedSegments: rawEnriched)
            recomputeSubCompareTimingScores(reapplyMode: false)
            notifySubCompareMutated()

            runSubCompareStage25Enrichment(
                segments: sttSegments,
                sourceLabel: label,
                launchOverride: launchOverride,
                mockBatchResponses: mockBatchResponses
            )
        } catch {
            subCompareErrorMessage = "Could not parse CC file \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// On-demand Stage 1.5 Audio STT -> Stage 2.5 Enrichment when no original-language CC file exists.
    func transcribeSubCompareJPAudio(
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockSTTResponses: [String]? = nil,
        mockEnrichResponses: [String]? = nil
    ) {
        guard let videoURL = subCompareVideoURL else {
            subCompareErrorMessage = "Attach a video file first before transcribing audio."
            return
        }
        guard !isSubCompareBusy else { return }

        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            subCompareErrorMessage = Stage15RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }

        let cfg = engines.configuration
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
                for (k, v) in secrets { launch.environmentOverrides[k] = v }
            } catch {
                subCompareErrorMessage = error.localizedDescription
                return
            }
        }

        let mossResolved = resolveStage15MossAndTieBreaker(for: cfg, launch: &launch)

        let sessionUID = subCompareSessionID
        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let cacheRoot = presetAssetsRootDirectory
        let sttRequest = Stage15RunRequest(
            jobUID: sessionUID,
            videoPath: videoURL.path,
            selectedAudioTrackIndex: max(0, subComparePlayer.selectedAudioTrackID - 1),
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
            stage15Fingerprint: "sub-compare-stt-\(sessionUID.uuidString)",
            mockChunkResponses: mockSTTResponses
        )

        isSubCompareBusy = true
        subCompareErrorMessage = nil
        subCompareStatusMessage = "Transcribing original-language audio (Stage 1.5 STT)…"
        let procBox = WorkerProcessBox()
        let ffmpegBox = ActiveProcessBox()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let onProgress: @Sendable (Stage15ProgressUpdate) -> Void = { [weak self] update in
                Task { @MainActor in
                    self?.subCompareStatusMessage = update.message
                }
            }
            do {
                let outcome = try await Stage15Runner.run(
                    request: sttRequest,
                    processBox: procBox,
                    ffmpegProcessBox: ffmpegBox,
                    onProgress: onProgress
                )
                self.isSubCompareBusy = false
                self.subCompareOriginalCCCues = outcome.segments.enumerated().map { idx, seg in
                    SubCompareCue(index: idx + 1, startMs: seg.startMs, endMs: seg.endMs, text: seg.text)
                }
                self.subCompareOriginalCCSourceLabel = "Whisper STT (\(outcome.segments.count) lines)"
                self.recomputeSubCompareTimingScores(reapplyMode: false)
                self.runSubCompareStage25Enrichment(
                    segments: outcome.segments,
                    sourceLabel: "Whisper STT",
                    launchOverride: launchOverride,
                    mockBatchResponses: mockEnrichResponses
                )
            } catch {
                self.isSubCompareBusy = false
                self.subCompareErrorMessage = error.localizedDescription
            }
        }
    }

    func runSubCompareStage25Enrichment(
        segments: [CachedSTTSegment],
        sourceLabel: String,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        guard !segments.isEmpty else { return }
        if launchOverride == nil {
            workerSync.syncSourcesOnLaunch()
        }
        let uvPath = dependencies.probes[.uv]?.executablePath
        guard var launch = launchOverride ?? workerSync.makeLaunchConfiguration(uvPath: uvPath) else {
            subCompareStatusMessage = "Loaded \(sourceLabel) (sync Python worker in Settings > Dependencies to generate Romaji & AI Translation)."
            return
        }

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
                for (k, v) in secrets { launch.environmentOverrides[k] = v }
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
            stage25Fingerprint: "sub-compare-enrich-\(subCompareSessionID.uuidString)-\(segments.count)",
            mockBatchResponses: mockBatchResponses
        )

        isSubCompareBusy = true
        subCompareStatusMessage = "Generating Romaji & AI English reference for \(sourceLabel)…"
        let procBox = WorkerProcessBox()

        Task { @MainActor [weak self] in
            guard let self else { return }
            let onProgress: @Sendable (Stage25ProgressUpdate) -> Void = { [weak self] update in
                Task { @MainActor in
                    self?.subCompareStatusMessage = update.message
                }
            }
            do {
                let outcome = try await Stage25Runner.run(request: request, processBox: procBox, onProgress: onProgress)
                self.isSubCompareBusy = false
                self.subCompareRows = OriginalCCReferenceHelper.alignReferenceLayers(
                    rows: self.subCompareRows,
                    enrichedSegments: outcome.segments
                )
                self.subCompareStatusMessage = "Enriched \(outcome.segments.count) \(sourceLabel) lines (Romaji + AI Reference ready)."
                self.notifySubCompareMutated()
            } catch {
                self.isSubCompareBusy = false
                self.subCompareErrorMessage = error.localizedDescription
            }
        }
    }

    // MARK: - S-034 AI Naturalness Polish (English + Romanization ONLY)

    func askAIToPolishSubCompareRow(
        rowID: UUID,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockResponses: [String]? = nil
    ) {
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

        let target = LinePolishRunner.resolveTarget(
            engines: engines.configuration,
            remoteServers: engines.remoteServers
        )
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
                for (k, v) in secrets { launch.environmentOverrides[k] = v }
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
        let procBox = subComparePolishProcessBox

        Task { @MainActor [weak self] in
            guard let self else { return }
            let onProgress: @Sendable (String) -> Void = { [weak self] msg in
                Task { @MainActor in
                    self?.subCompareStatusMessage = msg
                }
            }
            do {
                let outcome = try await LinePolishRunner.run(request: request, processBox: procBox, onProgress: onProgress)
                self.subComparePolishingRowID = nil
                self.subComparePolishSuggestions[rowID] = outcome.suggestions
                self.subCompareStatusMessage = "Generated \(outcome.suggestions.count) English suggestions for row #\(row.rowIndex)."
            } catch {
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
        subCompareRows[idx].masterText = suggestion.text
        subCompareRows[idx].aiPolishNote = "[\(suggestion.tone)] \(suggestion.note)"
        subCompareRows[idx].isReviewed = true
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        undoManager?.registerUndo(withTarget: self) { model in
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
        extraASSBundles: [ASSNonDialogueBundle] = []
    ) throws -> SubtitleExportResult {
        let cues = makeSubCompareExportableCues()
        guard !cues.isEmpty else {
            throw SubtitleExportError.noExportableCues
        }
        let preset = resolvedSubComparePreset()
        let stem = SubtitleExporter.baseFilenameStem(
            forVideoPath: subCompareVideoURL?.path ?? subCompareTracks.compactMap(\.sourcePath).first ?? "",
            fallbackTitle: subCompareSessionTitle.isEmpty ? "master_subtitles" : "\(subCompareSessionTitle)_master"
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
        return try SubtitleExporter.export(
            cues: cues,
            revisions: makeSubCompareReleaseNoteEntries(),
            stem: stem,
            to: directory,
            options: options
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
                guard !Task.isCancelled, let self else { return }
                self.subCompareWaveformWindow = extracted
                self.isLoadingSubCompareWaveform = false
                self.subCompareWaveformError = nil
            } catch is CancellationError {
                // Superseded by rapid row stepping — leave the newer task in charge.
            } catch {
                guard !Task.isCancelled, let self else { return }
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
        SubCompareSession(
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
        subCompareSessionID = session.id
        subCompareSessionTitle = session.title
        subCompareTracks = session.tracks
        subCompareAnchorSlot = session.anchorSlotIndex
        subCompareAlignmentMode = session.alignmentMode
        subCompareTimingMode = session.timingMode
        subComparePinnedTimingSlot = session.pinnedTimingSlot
        subCompareRows = session.rows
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
        subCompareSessionID = UUID()
        subCompareSessionTitle = "Untitled Comparison"
        subCompareTracks = []
        subCompareAnchorSlot = 0
        subCompareMergeNonDialogueSlot = nil
        subCompareChapters = []
        subCompareWaveformTask?.cancel()
        subCompareWaveformTask = nil
        subCompareWaveformWindow = nil
        subCompareWaveformError = nil
        isLoadingSubCompareWaveform = false
        let cacheToClear = subCompareWaveformCache
        Task { await cacheToClear.clear() }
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
        subComparePlayer.pause()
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
                    subCompareSessionID = UUID()
                    subCompareSessionTitle = "Untitled Comparison"
                    subCompareTracks = []
                    subCompareRows = []
                    subCompareSelectedRowID = nil
                    subCompareTrackScores = []
                    subCompareOriginalCCSourceLabel = nil
                    subCompareOriginalCCCues = []
                    subCompareSceneCutMs = []
                    subCompareVideoURL = nil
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

        undoManager?.registerUndo(withTarget: self) { model in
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
