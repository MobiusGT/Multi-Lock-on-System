import AppKit
import Foundation
import MultiLockOnSystemKit
import PsychoFrame
import SwiftData
import UniformTypeIdentifiers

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
/// embedded `PsychoFrame` playback with dual-slot live Master `.ass` swap, AI English+Romaji-only polish, and Master export.
extension AppModel {
    /// ASS annotations belong to source cues. Only rebuild the lookup after
    /// changing tracks, never on an edit to the master text or on playback.
    func reviewSourceInfo(for row: SubCompareRow) -> CompareSourceInfo {
        if compareSourceRevision != subCompareTrackRevision {
            compareSourceInfo.removeAll(keepingCapacity: true)
            compareSourceRevision = subCompareTrackRevision
        }
        var result = CompareSourceInfo()
        for cell in row.cells.values {
            guard let track = subCompareTracks.first(where: { $0.id == cell.trackID }) else { continue }
            for index in cell.cueIndices where index > 0 {
                let key = CompareSourceKey(trackID: track.id, index: index)
                let info: CompareSourceInfo
                if let cached = compareSourceInfo[key] {
                    info = cached
                } else {
                    let offset = index - 1
                    let source = track.cues.indices.contains(offset) && track.cues[offset].index == index
                        ? track.cues[offset] : track.cues.first { $0.index == index }
                    guard let source else { continue }
                    if source.styleName == nil && source.actorName == nil && source.effectField == nil &&
                        source.inlineEffectTags.isEmpty && !source.rawText.contains("{") { continue }
                    info = CompareSourceInfo(
                        sign: SubtitleTimingAuditEngine.signReason(for: TimingAuditCueInput(source)),
                        effects: ASSEffectDescriptor.describe(
                            effectField: source.effectField, inlineTags: source.inlineEffectTags
                        ).hasEffects
                    )
                    compareSourceInfo[key] = info
                }
                result.sign = result.sign ?? info.sign
                result.effects = result.effects || info.effects
            }
        }
        return result
    }

    // Re-diff only the immutable source cells. Realignment would replace stable row IDs,
    // timing choices, approvals, bookmarks, and the user's undo history.
    func refreshComparisonDiff(ignoreNoise: Bool) async {
        let revision = exportRevision
        let rows = subCompareRows
        let anchor = subCompareAnchorSlot
        let count = subCompareTracks.count
        let refreshed = await BackgroundIO.run { () -> [SubCompareRow]? in
            var result = rows
            var changed = false
            for i in rows.indices
            where rows[i].ignorePunctuationAndCasingNoise != ignoreNoise || rows[i].needsCharacterDiff {
                if Task.isCancelled { return nil }
                SubCompareAligner.updateDiff(&result[i], anchorSlot: anchor, trackCount: count,
                                             ignorePunctuationAndCasingNoise: ignoreNoise)
                changed = true
            }
            return changed ? result : nil
        }
        guard let refreshed, !Task.isCancelled, revision == exportRevision else { return }
        subCompareRows = refreshed
    }

    func saveComparisonPDF(options: SubComparePDFExportOptions, visibleIDs: Set<UUID>) async throws -> Bool {
        let presetStyles = resolvedSubComparePreset()?.portableStyles ?? [:]
        let exporter = SubComparePDFExporter(
            tracks: subCompareTracks, rows: subCompareRows, anchorSlot: subCompareAnchorSlot,
            verdicts: subCompareVerdicts, visibleIDs: visibleIDs,
            excludedSignStyles: Set(presetStyles["ignored"] ?? [])
        )
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Sub Compare.pdf"
        guard await panel.begin() == .OK, let url = panel.url else { return false }
        try Task.checkCancellation()
        let task = Task { try await exporter.export(to: url, options: options) }
        let run = activity("Export PDF", page: .subCompare, step: "Writing comparison…") { task.cancel() }
        defer { run.finish() }
        do { try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() } }
        catch { run.fail(error); throw error }
        return true
    }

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

    /// 12-13: JP CC scores on its aligned (Tier A / Tier B + nudge) video timeline once paired,
    /// so post-eyecatch and offset dialogue is measured where it is spoken. Transcripts are
    /// already video-locked.
    var subCompareSpeechIntervals: [SpeechInterval] {
        if !subCompareOriginalCCIsTranscript, !subCompareJPCCRetimedCues.isEmpty {
            return JPCCAligner.speechIntervals(retimedCues: subCompareJPCCRetimedCues)
        }
        return SpeechInterval.fromCues(subCompareOriginalCCCues)
    }

    /// 12-13 Stage 2.5 span parity for Master exports (see `SubCompareHonorificEvidence`).
    private func refreshSubCompareHonorificEvidence() {
        let references = subCompareOriginalCCIsTranscript ? subCompareOriginalCCCues : subCompareJPCCRetimedCues
        let updated = SubCompareHonorificEvidence.attach(
            to: subCompareRows, tracks: subCompareTracks, referenceCues: references
        )
        if updated != subCompareRows { subCompareRows = updated }
    }

    private func notifySubCompareMutated() {
        subCompareOnSessionMutated?()
    }

    private func invalidateSubCompareUndo() {
        subCompareUndoEpoch &+= 1
        subCompareAlignmentTask?.cancel()
        subCompareAlignmentTask = nil
        subCompareRealignmentSummary = nil
        cancelRealignmentWork()
    }

    private func cancelRealignmentWork() {
        cancelSubCompareJudge()
        subCompareJPCCTask?.cancel()
        subCompareJPCCTask = nil
        subCompareJPCCGeneration &+= 1
        isSubCompareJPCCPairing = false
        subComparePolishTask?.cancel()
        subComparePolishProcessBox.terminateTreeAndClear()
        subComparePolishTask = nil
        subComparePolishingRowID = nil
        subComparePolishSuggestions.removeAll()
    }

    func cancelSubCompareBackgroundWork() {
        stopSubCompareSectionPlayback()
        invalidateSubCompareUndo()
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
        subCompareExtractedPeaksCache = nil
        subComparePCMCache = AudioPCMWindowCache()
        subCompareLastDetailWindow = nil
        subCompareWordTimingTask?.cancel()
        subCompareWordTimingTask = nil
        subCompareWordTimingKey = nil
        subCompareWordTimedSegments = []
        subCompareAudioCheckTask?.cancel()
        subCompareAudioCheckTask = nil
        subCompareWavSources = nil
        subCompareCachedAudioWavURL = nil
    }

    // MARK: - Track Management (Slots 0..3)

    func cancelSubCompareImports() {
        subCompareReferenceTask?.cancel()
        subCompareReferenceTask = nil
        for task in subCompareImportTasks.values { task.cancel() }
        subCompareImportTasks.removeAll()
    }

    func nextAvailableSubCompareSlot() -> Int? {
        let used = Set(subCompareTracks.map(\.slotIndex))
        return (0..<4).first { !used.contains($0) && subCompareImportTasks[$0] == nil }
    }

    @discardableResult
    func addSubCompareTrack(from url: URL, preferredSlot: Int? = nil) -> Bool {
        guard let slot = preferredSlot ?? nextAvailableSubCompareSlot() else {
            subCompareErrorMessage = "All 4 comparison slots are full. Remove a track first to load another."
            return false
        }
        // The in-process fixture consumes the parsed tracks synchronously.
        if Store.isOverridden {
            do { return installSubCompareTrack(try Self.readTrack(url, slot: slot), from: url) }
            catch {
                subCompareErrorMessage = "Could not load \(url.lastPathComponent): \(error.localizedDescription)"
                return false
            }
        }
        subCompareImportTasks.removeValue(forKey: slot)?.cancel()
        let prior = Array(subCompareImportTasks.values)
        let sessionID = subCompareSessionID
        subCompareImportTasks[slot] = Task { [weak self] in
            defer { if !Task.isCancelled { self?.subCompareImportTasks[slot] = nil } }
            do {
                let track = try await BackgroundIO.run { try Self.readTrack(url, slot: slot) }
                // Preserve the user's selection order for the first track and its anchor.
                for task in prior { await task.value }
                guard let self, !Task.isCancelled, self.subCompareSessionID == sessionID else { return }
                _ = self.installSubCompareTrack(track, from: url)
            } catch {
                guard !Task.isCancelled else { return }
                self?.subCompareErrorMessage = "Could not load \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
        return true
    }

    private nonisolated static func readTrack(_ url: URL, slot: Int) throws -> SubCompareTrack {
        try Task.checkCancellation()
        let parsed = try SubtitleFileParser.parseTrack(url: url)
        let stem = url.deletingPathExtension().lastPathComponent
        return SubCompareTrack(slotIndex: slot, label: stem.isEmpty ? "Track \(slot + 1)" : stem,
                               sourcePath: url.path, cues: parsed.cues, nonDialogueASS: parsed.nonDialogueASS)
    }

    private func installSubCompareTrack(_ track: SubCompareTrack, from url: URL) -> Bool {
        guard !track.cues.isEmpty else {
            subCompareErrorMessage = "No subtitle cues found in \(url.lastPathComponent)."
            return false
        }
        let slot = track.slotIndex
        invalidateSubCompareUndo()
        subCompareTracks.removeAll { $0.slotIndex == slot }
        subCompareTracks.append(track)
        subCompareTracks.sort { $0.slotIndex < $1.slotIndex }
        if subCompareTracks.count == 1 {
            subCompareAnchorSlot = slot
            if subCompareSessionTitle == "Untitled Comparison" { subCompareSessionTitle = track.label }
        }
        subCompareErrorMessage = nil
        subCompareStatusMessage = "Loaded \(track.label) (\(track.cues.count) cues) into Track \(slot + 1)."
        realignSubCompareTracks(autoEstimateOffsets: true)
        return true
    }

    @discardableResult
    func importActiveJobAsSubCompareTrack() -> Bool {
        guard let job = activeExportJob() else {
            subCompareErrorMessage = "No extraction job with cues is available to import."
            return false
        }
        let jobCues = fetchCues(for: job.uid).sorted {
            $0.startMs == $1.startMs ? $0.index < $1.index : $0.startMs < $1.startMs
        }
        let exportables = jobCues.map { ExportableSubtitleCue(record: $0) }
        var parsed = SubtitleFileParser.fromExportableCues(exportables)
        // Match the parser's stable sort, noise filtering and cue limit. Stage 1 alone has no score.
        let dialogue = jobCues.lazy.filter { !$0.isNoise && !$0.editedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let sourceLanguage = resolvedPreset(for: job)?.sourceLanguage ?? "jpn"
        for (i, cue) in zip(parsed.indices, dialogue) {
            if !cue.engineBText.isEmpty { parsed[i].confidence = cue.textConfidence }
            if cue.isSign { parsed[i].styleName = "Typeset" }
            else if !cue.typesetCategory.isEmpty { parsed[i].styleName = cue.typesetCategory }
            // 12-13: keep Stage 2.5 honorific spans with the track so Master exports match jobs.
            if let evidence = CueHonorificEvidence(json: cue.sttHonorificsJSON) {
                parsed[i].reference = CachedEnrichedSTTSegment(
                    id: cue.uid, startMs: cue.startMs, endMs: cue.endMs, language: sourceLanguage,
                    text: cue.sttOriginal, romanized: cue.sttRomanized, englishTranslation: evidence.english,
                    englishWithHonorifics: evidence.withHonorifics, honorificSpans: evidence.spans
                )
            }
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
        invalidateSubCompareUndo()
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
                let evidence = CueHonorificEvidence(json: cue.sttHonorificsJSON)
                return CachedEnrichedSTTSegment(
                    id: cue.uid, startMs: cue.startMs, endMs: cue.endMs, language: language, text: cue.sttOriginal,
                    romanized: cue.sttRomanized, englishTranslation: cue.sttEnglish, speakerLabel: cue.sttSpeakerLabel,
                    primaryDialogueText: cue.sttPrimaryDialogueText, mossDialogueText: cue.sttMossDialogueText,
                    reconciliationSource: cue.sttReconciliationSource, reconciliationNote: cue.sttReconciliationNote,
                    englishWithHonorifics: evidence?.withHonorifics, honorificSpans: evidence?.spans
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
                subCompareOriginalCCIsTranscript = true
            }
        }
        realignSubCompareTracks(autoEstimateOffsets: true)

        // Files can be on slow or unmounted volumes. Respect a manual attachment made while checking.
        let media = job.effectiveMediaPath
        let trackID = track.id
        if subCompareVideoURL == nil, !media.isEmpty {
            let sessionID = subCompareSessionID
            subCompareAttachTask?.cancel()
            subCompareAttachTask = Task { [weak self] in
                let exists = await BackgroundIO.run { FileManager.default.fileExists(atPath: media) }
                guard let self, !Task.isCancelled, self.subCompareSessionID == sessionID else { return }
                self.subCompareAttachTask = nil
                guard exists, self.subCompareVideoURL == nil,
                      self.subCompareTracks.contains(where: { $0.id == trackID }) else { return }
                self.attachVideoToSubCompare(url: URL(fileURLWithPath: media))
            }
        }

        subCompareErrorMessage = nil
        subCompareStatusMessage = "Imported \(parsed.count) cues from '\(job.title)' into Track \(slot + 1)."
        notifySubCompareMutated()
        return true
    }

    func removeSubCompareTrack(slot: Int) {
        subCompareImportTasks.removeValue(forKey: slot)?.cancel()
        invalidateSubCompareUndo()
        subCompareTracks.removeAll { $0.slotIndex == slot }
        if subComparePinnedTimingSlot == slot {
            subComparePinnedTimingSlot = nil
        }
        if !subCompareTracks.contains(where: { $0.slotIndex == subCompareAnchorSlot }) {
            subCompareAnchorSlot = subCompareTracks.first?.slotIndex ?? 0
        }
        realignSubCompareTracks(autoEstimateOffsets: true)
    }

    func renameSubCompareTrack(slot: Int, label: String) {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let idx = subCompareTracks.firstIndex(where: { $0.slotIndex == slot }),
              subCompareTracks[idx].label != trimmed
        else { return }
        invalidateSubCompareUndo()
        subCompareTracks[idx].label = trimmed
        recomputeSubCompareTimingScores(reapplyMode: false)
        notifySubCompareMutated()
    }

    /// Only the alignment and its dependent state belong to this undo step. Do not
    /// reload a session, reopen media, or invalidate earlier row edits on undo.
    private struct AlignmentSnapshot {
        let tracks: [SubCompareTrack]
        let anchor: Int
        let mode: SubCompareAlignmentMode
        let rows: [SubCompareRow]
        let selected: UUID?
        let scores: [TrackTimingScore]
        let recommended: Int
        let verdicts: [UUID: WorkerConflictVerdict]
        let summary: SubCompareRealignmentSummary?
        let report: JPCCAlignmentReport?
        let unpaired: [SubCompareCue]
        let retimed: [SubCompareCue]
        let pairing: Bool
    }

    private var alignmentSnapshot: AlignmentSnapshot {
        AlignmentSnapshot(
            tracks: subCompareTracks, anchor: subCompareAnchorSlot, mode: subCompareAlignmentMode,
            rows: subCompareRows, selected: subCompareSelectedRowID, scores: subCompareTrackScores,
            recommended: subCompareRecommendedSlot, verdicts: subCompareVerdicts,
            summary: subCompareRealignmentSummary, report: subCompareJPCCReport,
            unpaired: subCompareJPCCUnpairedCues, retimed: subCompareJPCCRetimedCues, pairing: isSubCompareJPCCPairing
        )
    }

    private func registerAlignmentUndo(_ snapshot: AlignmentSnapshot, undoManager: UndoManager?) {
        let epoch = subCompareUndoEpoch
        let sessionID = subCompareSessionID
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.subCompareSessionID == sessionID, model.subCompareUndoEpoch == epoch else { return }
            model.registerAlignmentUndo(model.alignmentSnapshot, undoManager: undoManager)
            model.install(snapshot)
        }
        undoManager?.setActionName("Realign Sub Compare")
    }

    private func install(_ snapshot: AlignmentSnapshot) {
        subCompareAlignmentTask?.cancel()
        subCompareAlignmentTask = nil
        cancelRealignmentWork()
        subCompareTracks = snapshot.tracks
        subCompareAnchorSlot = snapshot.anchor
        subCompareAlignmentMode = snapshot.mode
        subCompareRows = snapshot.rows
        subCompareSelectedRowID = snapshot.selected
        subCompareTrackScores = snapshot.scores
        subCompareRecommendedSlot = snapshot.recommended
        subCompareVerdicts = snapshot.verdicts
        subCompareRealignmentSummary = snapshot.summary
        subCompareJPCCReport = snapshot.report
        subCompareJPCCUnpairedCues = snapshot.unpaired
        subCompareJPCCRetimedCues = snapshot.retimed
        if snapshot.pairing { alignSubCompareReference(keepVerdicts: true) }
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
    }

    private struct ComparisonSnapshot {
        let alignment: AlignmentSnapshot
        let timingMode: SubCompareMasterTimingMode
        let pinnedSlot: Int?
        let ccLabel: String?
        let cc: [SubCompareCue]
        let ccIsTranscript: Bool
        let ccNudgeMs: Int
    }

    private var comparisonSnapshot: ComparisonSnapshot {
        ComparisonSnapshot(
            alignment: alignmentSnapshot, timingMode: subCompareTimingMode, pinnedSlot: subComparePinnedTimingSlot,
            ccLabel: subCompareOriginalCCSourceLabel, cc: subCompareOriginalCCCues,
            ccIsTranscript: subCompareOriginalCCIsTranscript, ccNudgeMs: subCompareJPCCNudgeMs
        )
    }

    var canClearSubComparison: Bool {
        !isSubCompareBusy && subComparePolishTask == nil
            && (subCompareTracks.count > 1 || !subCompareOriginalCCCues.isEmpty)
    }

    /// Unloads every track but the anchor, plus the original-language reference, and lists the anchor's own
    /// lines again. Locked lines keep their Master text and timing. Jobs, files and the video are not touched.
    @discardableResult
    func clearSubComparison(undoManager: UndoManager?) -> Bool {
        guard canClearSubComparison,
              let anchor = subCompareTracks.first(where: { $0.slotIndex == subCompareAnchorSlot }) ?? subCompareTracks.first
        else { return false }
        cancelSubCompareImports()
        subCompareAlignmentTask?.cancel()
        subCompareAlignmentTask = nil
        stopSubCompareSectionPlayback()
        let before = comparisonSnapshot
        let locked = subCompareRows.filter { !$0.cueLocks.isEmpty }
        subCompareOriginalCCSourceLabel = nil
        subCompareOriginalCCCues = []
        subCompareOriginalCCIsTranscript = false
        subCompareJPCCNudgeMs = 0
        subCompareJPCCReport = nil
        subCompareJPCCUnpairedCues = []
        subCompareJPCCRetimedCues = []
        if subComparePinnedTimingSlot != anchor.slotIndex { subComparePinnedTimingSlot = nil }
        subCompareAnchorSlot = anchor.slotIndex
        subCompareRows = locked
        installAlignment(
            SubCompareAligner.align(
                tracks: [anchor], anchorSlotIndex: anchor.slotIndex, mode: subCompareAlignmentMode, autoEstimateOffsets: false
            ),
            preserveMasterEdits: true
        )
        subCompareRealignmentSummary = nil
        lastBatchSkippedLockedCount = locked.count
        registerComparisonUndo(before, undoManager: undoManager)
        return true
    }

    private func registerComparisonUndo(_ snapshot: ComparisonSnapshot, undoManager: UndoManager?) {
        let epoch = subCompareUndoEpoch
        let sessionID = subCompareSessionID
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.subCompareSessionID == sessionID, model.subCompareUndoEpoch == epoch else { return }
            model.registerComparisonUndo(model.comparisonSnapshot, undoManager: undoManager)
            model.subCompareOriginalCCSourceLabel = snapshot.ccLabel
            model.subCompareOriginalCCCues = snapshot.cc
            model.subCompareOriginalCCIsTranscript = snapshot.ccIsTranscript
            model.subCompareJPCCNudgeMs = snapshot.ccNudgeMs
            model.subCompareTimingMode = snapshot.timingMode
            model.subComparePinnedTimingSlot = snapshot.pinnedSlot
            model.install(snapshot.alignment)
        }
        undoManager?.setActionName("Clear Comparison")
    }

    func setSubCompareAnchor(slot: Int, undoManager: UndoManager? = nil) {
        guard slot != subCompareAnchorSlot, subCompareTracks.contains(where: { $0.slotIndex == slot }) else { return }
        changeAlignment(tracks: subCompareTracks, anchor: slot, mode: subCompareAlignmentMode,
                        estimate: true, undoManager: undoManager)
    }

    func setSubCompareManualOffset(slot: Int, offsetMs: Int, undoManager: UndoManager? = nil) {
        var tracks = subCompareTracks
        guard let idx = tracks.firstIndex(where: { $0.slotIndex == slot }), tracks[idx].manualOffsetMs != offsetMs else { return }
        tracks[idx].manualOffsetMs = offsetMs
        changeAlignment(tracks: tracks, anchor: subCompareAnchorSlot, mode: subCompareAlignmentMode,
                        estimate: false, undoManager: undoManager)
    }

    func setSubCompareAlignmentMode(_ mode: SubCompareAlignmentMode, undoManager: UndoManager? = nil) {
        guard mode != subCompareAlignmentMode else { return }
        changeAlignment(tracks: subCompareTracks, anchor: subCompareAnchorSlot, mode: mode,
                        estimate: mode != .dialogueOnly, undoManager: undoManager)
    }

    private func changeAlignment(
        tracks: [SubCompareTrack], anchor: Int, mode: SubCompareAlignmentMode, estimate: Bool, undoManager: UndoManager?
    ) {
        subCompareAlignmentTask?.cancel()
        let revision = subCompareTrackRevision
        let ignoreNoise = subCompareRows.first?.ignorePunctuationAndCasingNoise ?? false
        let run = activity("Align Tracks", page: .subCompare, step: "Matching cues…") { [weak self] in self?.subCompareAlignmentTask = nil }
        subCompareAlignmentTask = run.task { [weak self, weak undoManager] in
            guard !Task.isCancelled else { return }
            let result = await BackgroundIO.run {
                SubCompareAligner.align(tracks: tracks, anchorSlotIndex: anchor, mode: mode,
                                        autoEstimateOffsets: estimate, ignorePunctuationAndCasingNoise: ignoreNoise)
            }
            guard let self, !Task.isCancelled else { return }
            subCompareAlignmentTask = nil
            guard revision == subCompareTrackRevision else { return }
            // Snapshot and remap the latest edits, including any made while the aligner ran.
            let before = alignmentSnapshot
            subCompareAnchorSlot = anchor
            subCompareAlignmentMode = mode
            installAlignment(result, preserveMasterEdits: true)
            registerAlignmentUndo(before, undoManager: undoManager)
        }
    }

    /// Synchronous track installation also serves the seeded workspace.
    @discardableResult
    func realignSubCompareTracks(autoEstimateOffsets: Bool, preserveMasterEdits: Bool = true) -> SubCompareRealignmentSummary {
        let result = SubCompareAligner.align(
            tracks: subCompareTracks, anchorSlotIndex: subCompareAnchorSlot, mode: subCompareAlignmentMode,
            autoEstimateOffsets: autoEstimateOffsets
        )
        return installAlignment(result, preserveMasterEdits: preserveMasterEdits)
    }

    @discardableResult
    private func installAlignment(
        _ result: (normalizedTracks: [SubCompareTrack], rows: [SubCompareRow]), preserveMasterEdits: Bool
    ) -> SubCompareRealignmentSummary {
        cancelRealignmentWork()
        subCompareVerdicts.removeAll()
        subCompareTracks = result.normalizedTracks
        recomputeSubCompareTimingScores(reapplyMode: false)
        let timed = TimingRecommendationEngine.applyTimingMode(
            subCompareTimingMode, pinnedSlot: subComparePinnedTimingSlot, rows: result.rows, tracks: subCompareTracks,
            recommendedSlot: subCompareRecommendedSlot, speechIntervals: subCompareSpeechIntervals, sceneCutMs: subCompareSceneCutMs
        )
        let (rows, summary) = SubCompareAligner.preservingMasterEdits(from: preserveMasterEdits ? subCompareRows : [], onto: timed)
        subCompareRows = rows
        subCompareRealignmentSummary = summary.preservedEditCount + summary.unmatchedRetainedCount > 0 ? summary : nil
        refreshSubCompareHonorificEvidence()
        if !subCompareOriginalCCCues.isEmpty { alignSubCompareReference() }
        if !subCompareRows.contains(where: { $0.id == subCompareSelectedRowID }) {
            subCompareSelectedRowID = subCompareRows.first?.id
        }
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
        return summary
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
            var skipped = Set<UUID>()
            subCompareRows = TimingRecommendationEngine.applyTimingMode(
                subCompareTimingMode,
                pinnedSlot: subComparePinnedTimingSlot,
                rows: subCompareRows,
                tracks: subCompareTracks,
                recommendedSlot: subCompareRecommendedSlot,
                speechIntervals: subCompareSpeechIntervals,
                sceneCutMs: subCompareSceneCutMs,
                preserveManualOverrides: true,
                onLocked: { skipped.insert($0) }
            )
            lastBatchSkippedLockedCount = skipped.count
            refreshSubCompareLiveSubtitles()
        }
    }

    /// Keep only changed rows for nonstructural edits. Refreshes may have added new reference cells.
    func registerMasterChange(
        _ before: [SubCompareRow], name: String, manager: UndoManager?,
        timing: (SubCompareMasterTimingMode, Int?)? = nil, picksOnly: Bool = false
    ) {
        guard let manager else { return }
        let after = subCompareRows
        let structural = !before.elementsEqual(after, by: { $0.id == $1.id })
        let changed = structural ? before : zip(before, after).compactMap { $0 == $1 ? nil : $0 }
        let epoch = subCompareUndoEpoch
        let session = subCompareSessionID
        guard !changed.isEmpty || timing != nil || structural else { return }
        manager.registerUndo(withTarget: self) { [weak manager] model in
            guard model.subCompareUndoEpoch == epoch, model.subCompareSessionID == session else { return }
            let inverse = model.subCompareRows
            let inverseTiming = timing.map { _ in (model.subCompareTimingMode, model.subComparePinnedTimingSlot) }
            if let timing {
                model.subCompareTimingMode = timing.0
                model.subComparePinnedTimingSlot = timing.1
            }
            var rows = structural ? changed : inverse
            if !structural {
                let byID = Dictionary(changed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for i in rows.indices {
                    guard let prior = byID[rows[i].id] else { continue }
                    if picksOnly {
                        rows[i].selectedTrackSlot = prior.selectedTrackSlot
                        rows[i].masterText = prior.masterText
                        rows[i].masterIsItalic = prior.masterIsItalic
                        rows[i].masterIsTopZone = prior.masterIsTopZone
                        rows[i].isReviewed = prior.isReviewed
                        rows[i].userModifiedText = prior.userModifiedText
                    } else { rows[i] = prior }
                }
            }
            model.restoreSubCompareMasterRows(rows)
            model.registerMasterChange(inverse, name: name, manager: manager, timing: inverseTiming, picksOnly: picksOnly)
        }
        manager.setActionName(name)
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

        let changedMode = prevMode != subCompareTimingMode || prevPinned != subComparePinnedTimingSlot
        registerMasterChange(prevRows, name: "Change Master Timing Mode", manager: undoManager,
                             timing: changedMode ? (prevMode, prevPinned) : nil)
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
        let previousRows = subCompareRows
        lastBatchSkippedLockedCount = 0
        var after = TimingRecommendationEngine.applyRowTimingOverride(
            row: before,
            source: source,
            customStartMs: customStartMs,
            customEndMs: customEndMs,
            speechIntervals: subCompareSpeechIntervals,
            sceneCutMs: subCompareSceneCutMs,
            onLocked: { lastBatchSkippedLockedCount = 1 }
        )
        guard before != after else { return }
        if before.masterStartMs != after.masterStartMs || before.masterEndMs != after.masterEndMs || before.timingSource != source {
            after.userModifiedTiming = true
        }
        subCompareRows[idx] = after
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        registerMasterChange(previousRows, name: "Override Row Timing", manager: undoManager)
    }

    /// 12-12 Magnetic Timeline commit: every row a drag touched (two for a `⇧`-chained boundary)
    /// becomes a manual Master timing override, registered as one `⌘Z` step.
    func applySubCompareMagneticTimingEdits(
        _ updates: [MagneticCueUpdate],
        mode: MagneticTimelineEditMode,
        undoManager: UndoManager? = nil
    ) {
        let previous = subCompareRows
        var skippedLocked = Set<UUID>()
        for update in updates {
            guard let idx = subCompareRows.firstIndex(where: { $0.id == update.id }) else { continue }
            let before = subCompareRows[idx]
            let locks = before.cueLocks
            if (update.startMs != before.masterStartMs && !locks.canMutateStart)
                || (update.endMs != before.masterEndMs && !locks.canMutateEnd) {
                skippedLocked.insert(before.id)
            }
            let targetStart = locks.canMutateStart ? update.startMs : before.masterStartMs
            let targetEnd = locks.canMutateEnd ? update.endMs : before.masterEndMs
            guard targetStart < targetEnd else { continue }
            var after = TimingRecommendationEngine.applyRowTimingOverride(
                row: before, source: .manual, customStartMs: targetStart, customEndMs: targetEnd,
                onLocked: { skippedLocked.insert(before.id) }
            )
            guard before.masterStartMs != after.masterStartMs || before.masterEndMs != after.masterEndMs else { continue }
            after.userModifiedTiming = true
            subCompareRows[idx] = after
        }
        lastBatchSkippedLockedCount = skippedLocked.count
        guard previous != subCompareRows else { return }
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        registerMasterChange(previous, name: mode.title, manager: undoManager)
    }

    var subCompareMagneticCues: [MagneticTimelineCue] {
        let warningCPS = ReadingSpeedPreset.standard.warningCPS
        return subCompareRows.map { row in
            var cue = MagneticTimelineCue(
                id: row.id, startMs: row.masterStartMs, endMs: row.masterEndMs,
                lane: row.masterIsTopZone ? .top : .bottom, label: row.masterText
            )
            cue.isWarning = cue.charactersPerSecond > warningCPS
            return cue
        }
    }

    /// Clicking empty lane space seeks the video and auditions from there on the 12-6a audio-only player.
    func seekAndAuditionSubCompare(atMs ms: Int, rowID: UUID) {
        if subComparePlayer.loadedVideoURL != nil, !subComparePlayer.isPlaying {
            subComparePlayer.seek(toMs: ms, exact: true)
        }
        auditionSubCompareInterval(rowID: rowID, startMs: ms, endMs: ms + Self.laneAuditionMs)
    }

    private static let laneAuditionMs = 1_500

    func nudgeSubCompareRowTiming(
        rowID: UUID,
        deltaStartMs: Int,
        deltaEndMs: Int,
        undoManager: UndoManager? = nil
    ) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let before = subCompareRows[idx]
        lastBatchSkippedLockedCount = 0
        let previousRows = subCompareRows
        let locks = before.cueLocks
        let effStart = locks.canMutateStart ? deltaStartMs : 0
        let effEnd = locks.canMutateEnd ? deltaEndMs : 0
        if (deltaStartMs != 0 && !locks.canMutateStart) || (deltaEndMs != 0 && !locks.canMutateEnd) {
            lastBatchSkippedLockedCount = 1
        }
        guard effStart != 0 || effEnd != 0 else { return }
        var after = TimingRecommendationEngine.applyRowTimingOverride(
            row: before, source: .manual, customStartMs: before.masterStartMs + effStart,
            customEndMs: before.masterEndMs + effEnd, onLocked: { lastBatchSkippedLockedCount = 1 }
        )
        guard before.masterStartMs != after.masterStartMs || before.masterEndMs != after.masterEndMs else { return }
        after.userModifiedTiming = true
        subCompareRows[idx] = after
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        registerMasterChange(previousRows, name: "Nudge Row Timing", manager: undoManager)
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
        lastBatchSkippedLockedCount = 0
        guard before.cueLocks.permits(text: true) else { lastBatchSkippedLockedCount = 1; return }
        let previousRows = subCompareRows
        if before.masterText != cell.text { subCompareRows[idx].userModifiedText = true }
        subCompareRows[idx].selectedTrackSlot = slot
        subCompareRows[idx].masterText = cell.text
        subCompareRows[idx].masterIsItalic = cell.isItalic
        subCompareRows[idx].masterIsTopZone = cell.isTopZone
        subCompareRows[idx].isReviewed = true
        subCompareSelectedRowID = rowID
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        registerMasterChange(previousRows, name: "Select Track \(slot + 1)", manager: undoManager, picksOnly: true)
    }

    // MARK: - 12-13 Smart Rewrap (strictly manual)

    /// Rewrap candidates for Master text. Signs stay untouched; rows are cross-track alignments,
    /// so merging is not offered here.
    func subCompareSmartRewrapInputs() -> [SubtitleRewrapInput] {
        subCompareRows.map { row in
            SubtitleRewrapInput(
                id: row.id, startMs: row.masterStartMs, endMs: row.masterEndMs, text: row.masterText,
                isTopZone: row.masterIsTopZone, speaker: row.speakerLabel,
                isTypeset: reviewSourceInfo(for: row).sign != nil,
                locks: row.cueLocks
            )
        }
    }

    /// Commits checked line-break proposals to Master text in one `⌘Z` step (with redo).
    /// Review and approval states are kept; the edit counts as user-modified text so realignment
    /// keeps it. Locked rows are skipped cleanly and reported in `lastBatchSkippedLockedCount`.
    func applySubCompareSmartRewrap(_ proposals: [SubtitleRewrapProposal], undoManager: UndoManager?) {
        let before = subCompareRows
        var rows = subCompareRows
        var applied = 0
        var skippedLocked = 0
        for proposal in proposals where !proposal.isMerge {
            guard let index = rows.firstIndex(where: { $0.id == proposal.id }),
                  rows[index].masterText == proposal.originalTexts[0] else { continue }
            guard rows[index].cueLocks.canMutateText else {
                skippedLocked += 1
                continue
            }
            rows[index].masterText = proposal.proposedText
            rows[index].userModifiedText = true
            applied += 1
        }
        lastBatchSkippedLockedCount = skippedLocked
        guard applied > 0 else { return }
        subCompareRows = rows
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        let actionName = applied == 1 ? "Smart Rewrap" : "Smart Rewrap (\(applied) Lines)"
        registerMasterChange(before, name: actionName, manager: undoManager, picksOnly: true)
    }

    // MARK: - 12-18 Find & Replace and QC Fix-It (undo registered by `AppModel+Review`)

    func subCompareFindReplaceItems(sessionID: UUID) -> [FindReplaceItem] {
        let engine = findReplaceEngine(for: .subCompare(sessionID: sessionID))
        return subCompareRows.map { row in
            let evidence = row.applicableHonorificEvidence
            let exported = HonorificsExportCue(
                ExportableSubtitleCue(index: row.rowIndex, startMs: row.masterStartMs, endMs: row.masterEndMs, text: row.masterText),
                englishWithHonorifics: evidence?.englishWithHonorifics, honorificSpans: evidence?.spans
            )
            return FindReplaceItem(
                id: row.id, cueIndex: row.rowIndex, startMs: row.masterStartMs, text: row.masterText,
                episodeID: sessionID, episodeTitle: subCompareSessionTitle, locks: row.cueLocks,
                trackTexts: FindReplaceTrackTexts(exported, engine: engine)
            )
        }
    }

    /// QC Fix-It candidates for Master rows, matching the export sheet's QC inputs. Sign rows are marked
    /// typeset so no fix ever touches them.
    func subCompareQCInputs() -> [SubtitleQCCueInput] {
        var inputs = ExportCueTable.qcInputs(rows: subCompareRows)
        for (offset, row) in subCompareRows.enumerated() where reviewSourceInfo(for: row).sign != nil {
            inputs[offset].isTypeset = true
        }
        return inputs
    }

    /// Rewrites Master rows whose text still reads `expectedText` (and flips them to Top when asked).
    /// Respects `.text` cue locks and returns `skippedLocked`.
    func rewriteSubCompareMasterRows(_ rewrites: [CueRewrite]) -> (before: [SubCompareRow], applied: Int, skippedLocked: Int)? {
        let before = subCompareRows
        var rows = subCompareRows
        let positions = Dictionary(rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var applied = 0
        var skippedLocked = 0
        for rewrite in rewrites {
            guard let index = positions[rewrite.cueID], rows[index].masterText == rewrite.expectedText else { continue }
            let wantsTextChange = rows[index].masterText != rewrite.newText
            let changesText = wantsTextChange && rows[index].cueLocks.canMutateText
            if wantsTextChange && !rows[index].cueLocks.canMutateText {
                skippedLocked += 1
            }
            let moves = rewrite.moveToTopZone && !rows[index].masterIsTopZone
            guard changesText || moves else { continue }
            if changesText {
                rows[index].masterText = rewrite.newText
                rows[index].userModifiedText = true
            }
            if moves { rows[index].masterIsTopZone = true }
            applied += 1
        }
        guard applied > 0 else {
            if skippedLocked > 0 { lastBatchSkippedLockedCount = skippedLocked }
            return nil
        }
        subCompareRows = rows
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
        return (before, applied, skippedLocked)
    }

    // MARK: - 12-21b Sub Compare Independent Per-Row Text & Timing Locks (Atomic ⌘Z)

    func toggleSubCompareRowTextLock(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        var next = subCompareRows[idx].cueLocks
        if next.contains(.text) { next.remove(.text) } else { next.insert(.text) }
        setSubCompareRowLocks(next, rowID: rowID, actionName: next.contains(.text) ? "Lock Row Text" : "Unlock Row Text", undoManager: undoManager)
    }

    func toggleSubCompareRowTimingLock(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        var next = subCompareRows[idx].cueLocks
        if next.isTimingLocked { next.remove(.timing) } else { next.formUnion(.timing) }
        setSubCompareRowLocks(next, rowID: rowID, actionName: next.isTimingLocked ? "Lock Row Timing" : "Unlock Row Timing", undoManager: undoManager)
    }

    func setSubCompareRowLocks(_ locks: CueLockFlags, rowID: UUID, actionName: String = "Update Row Locks", undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let previous = subCompareRows[idx].cueLocks
        guard previous != locks else { return }
        subCompareRows[idx].cueLocks = locks
        notifySubCompareMutated()
        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.subCompareUndoEpoch == epoch else { return }
            model.setSubCompareRowLocks(previous, rowID: rowID, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    /// 12-21b Measures rendered pixel width for a Sub Compare Master row against the resolved Show Preset ASS style profile.
    func renderedWidthReport(for row: SubCompareRow) -> RenderedCueWidthReport? {
        guard !row.masterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              reviewSourceInfo(for: row).sign == nil,
              let preset = resolvedSubComparePreset()
        else { return nil }
        let profile = preset.effectiveASSStyleProfile
        let role: ASSStyleRole = row.masterIsTopZone ? .top : .default
        return RenderedWidthMeasureEngine.measureCue(
            row.masterText,
            profile: profile,
            role: role,
            playResX: max(320, subCompareVideoWidth),
            playResY: max(240, subCompareVideoHeight)
        )
    }

    /// 12-21b Applies an approved `CueSplitPreview` onto a Sub Compare Master row in one atomic `⌘Z` step.
    @discardableResult
    func applyIntelligentSubCompareRowSplit(
        _ preview: CueSplitPreview,
        undoManager: UndoManager? = nil
    ) -> UUID? {
        guard preview.canApply, let first = preview.firstHalf, let second = preview.secondHalf else {
            if preview.blockedByLock { lastBatchSkippedLockedCount = 1 }
            return nil
        }
        guard let idx = subCompareRows.firstIndex(where: { $0.id == preview.originalCue.id }) else { return nil }
        let original = subCompareRows[idx]
        lastBatchSkippedStaleCount = 0
        lastBatchSkippedLockedCount = 0
        guard original.masterText == preview.originalCue.text, original.masterStartMs == preview.originalCue.startMs,
              original.masterEndMs == preview.originalCue.endMs else {
            lastBatchSkippedStaleCount = 1
            subCompareStatusMessage = "Skipped 1 cue edited after preview."
            return nil
        }
        guard original.cueLocks.permits(structural: true) else {
            lastBatchSkippedLockedCount = 1
            return nil
        }

        let before = subCompareRows
        var rows = before
        rows[idx].masterStartMs = first.startMs
        rows[idx].masterEndMs = first.endMs
        rows[idx].masterText = first.text
        rows[idx].timingSource = .manual
        rows[idx].userModifiedText = true
        rows[idx].userModifiedTiming = true

        let secondID = UUID()
        let secondRow = SubCompareRow(
            id: secondID,
            rowIndex: original.rowIndex + 1,
            cells: [:],
            status: .minorDiff,
            masterText: second.text,
            masterStartMs: second.startMs,
            masterEndMs: second.endMs,
            masterIsItalic: original.masterIsItalic,
            masterIsTopZone: original.masterIsTopZone,
            timingSource: .manual,
            isReviewed: false,
            originalCC: original.originalCC,
            romaji: original.romaji,
            aiTranslation: original.aiTranslation,
            speakerLabel: original.speakerLabel
        )
        rows.insert(secondRow, at: idx + 1)
        for i in rows.indices { rows[i].rowIndex = i + 1 }

        restoreSubCompareMasterRows(rows)
        registerMasterChange(before, name: "Split Cue", manager: undoManager)
        return secondID
    }

    func restoreSubCompareMasterRows(_ rows: [SubCompareRow]) {
        subCompareRows = rows
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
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
        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let model = self, model.subCompareUndoEpoch == epoch else { return }
            if let i = model.subCompareRows.firstIndex(where: { $0.id == rowID }) {
                let currentText = model.subCompareRows[i].masterText
                model.subCompareRows[i].masterText = previous
                model.subCompareRows[i].isReviewed = previousReviewed
                model.subCompareRows[i].userModifiedText = previousModified
                model.refreshSubCompareLiveSubtitles()
                model.notifySubCompareMutated()
                undoManager?.registerUndo(withTarget: model) { [weak model, weak undoManager] _ in
                    guard let target = model, target.subCompareUndoEpoch == epoch else { return }
                    target.updateSubCompareMasterText(rowID: rowID, text: currentText, undoManager: undoManager)
                }
            }
        }
        undoManager?.setActionName("Edit Master Subtitle")
    }

    func toggleSubCompareMasterItalic(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let before = subCompareRows
        subCompareRows[idx].masterIsItalic.toggle()
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
        registerMasterChange(before, name: "Toggle Master Italic", manager: undoManager, picksOnly: true)
    }

    func toggleSubCompareMasterTopZone(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let before = subCompareRows
        subCompareRows[idx].masterIsTopZone.toggle()
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
        registerMasterChange(before, name: "Toggle Master Top Zone", manager: undoManager, picksOnly: true)
    }

    func toggleSubCompareBookmark(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let i = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        subCompareRows[i].isBookmarked.toggle()
        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let self, self.subCompareUndoEpoch == epoch else { return }
            self.toggleSubCompareBookmark(rowID: rowID, undoManager: undoManager)
        }
        undoManager?.setActionName("Bookmark Line")
        notifySubCompareMutated()
    }

    func toggleSubCompareTextApproval(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let i = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        subCompareRows[i].userApprovedText.toggle()
        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let self, self.subCompareUndoEpoch == epoch else { return }
            self.toggleSubCompareTextApproval(rowID: rowID, undoManager: undoManager)
        }
        undoManager?.setActionName("Approve Text")
        notifySubCompareMutated()
    }

    func toggleSubCompareTimingApproval(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let i = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        subCompareRows[i].userApprovedTiming.toggle()
        let epoch = subCompareUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            guard let self, self.subCompareUndoEpoch == epoch else { return }
            self.toggleSubCompareTimingApproval(rowID: rowID, undoManager: undoManager)
        }
        undoManager?.setActionName("Approve Timing")
        notifySubCompareMutated()
    }

    func toggleSubCompareRowReviewed(rowID: UUID) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        subCompareRows[idx].isReviewed.toggle()
        notifySubCompareMutated()
    }

    func splitSubCompareRow(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        lastBatchSkippedLockedCount = subCompareRows[idx...idx].count { !$0.cueLocks.permits(structural: true) }
        guard lastBatchSkippedLockedCount == 0 else { return }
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

        registerMasterChange(snapshot, name: "Split Master Row", manager: undoManager)
    }

    /// Combines a row with the next one in its zone, with one `⌘Z` step.
    func combineSubCompareRowWithNext(rowID: UUID, undoManager: UndoManager? = nil) {
        lastBatchSkippedLockedCount = 0
        guard let next = CueCoalescingEngine.next(after: rowID, in: combinableLines(selected: [rowID])) else { return }
        combineSubCompareRows([rowID, next], undoManager: undoManager)
    }

    /// Combines consecutive rows into the first one, with one `⌘Z` step. Locked rows are never changed.
    @discardableResult
    func combineSubCompareRows(_ ids: Set<UUID>, undoManager: UndoManager? = nil) -> Bool {
        let lines = combinableLines(selected: ids)
        lastBatchSkippedLockedCount = lines.count { ids.contains($0.id) && !$0.canCombine }
        guard CueCoalescingEngine.issue(combining: ids, in: lines) == nil,
              let combination = CueCoalescingEngine.combine(lines.filter { ids.contains($0.id) }) else { return false }
        applyRowCombinations([combination], name: "Combine Lines", marksReviewed: true, undoManager: undoManager)
        return true
    }

    /// Combines every group of near-duplicate rows in one `⌘Z` step and returns how many groups there were.
    @discardableResult
    func combineNearDuplicateSubCompareRows(undoManager: UndoManager? = nil) -> Int {
        lastBatchSkippedLockedCount = 0
        let found = CueCoalescingEngine.suggestions(in: nearDuplicateSubCompareLines())
        guard !found.isEmpty else { return 0 }
        applyRowCombinations(found, name: "Combine Near-Duplicates", marksReviewed: false, undoManager: undoManager)
        return found.count
    }

    /// Why the selected rows cannot be combined, or nil.
    var subCompareCombineIssue: CueCoalescingEngine.CombineIssue? {
        guard lineSelection.ids.count > 1 else { return nil }
        return CueCoalescingEngine.issue(combining: lineSelection.ids, in: combinableLines(selected: lineSelection.ids))
    }

    /// The rows that `selected` belongs with: signs or dialogue.
    private func combinableLines(selected: Set<UUID>) -> [CoalescingCue] {
        let isSign = subCompareRows.first { selected.contains($0.id) }.map { reviewSourceInfo(for: $0).sign != nil }
        return subCompareRows.filter { selected.contains($0.id) || (reviewSourceInfo(for: $0).sign != nil) == isSign }
            .map { $0.coalescing(canCombine: $0.cueLocks.permits(structural: true)) }
    }

    private func applyRowCombinations(
        _ found: [CueCombination], name: String, marksReviewed: Bool, undoManager: UndoManager?
    ) {
        let before = subCompareRows
        let byID = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let kept = Dictionary(found.map { ($0.ids[0], $0) }, uniquingKeysWith: { first, _ in first })
        let removed = Set(found.flatMap { $0.ids.dropFirst() })
        let selection = subCompareSelectedRowID
        subCompareRows = before.filter { !removed.contains($0.id) }.map { row in
            guard let combination = kept[row.id] else { return row }
            let parts = combination.ids.compactMap { byID[$0] }
            // Reference lines belong to a time range, so the parts of one line often repeat them.
            func reference(_ text: KeyPath<SubCompareRow, String>) -> String {
                parts.map { $0[keyPath: text] }
                    .reduce(into: [String]()) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
                    .joined(separator: " ")
            }
            var row = row
            if combination.sourceIDs.count == 1, let source = byID[combination.sourceIDs[0]] {
                row.masterIsItalic = source.masterIsItalic
            }
            row.masterText = combination.text
            row.masterStartMs = combination.startMs
            row.masterEndMs = combination.endMs
            row.originalCC = reference(\.originalCC)
            row.romaji = reference(\.romaji)
            row.aiTranslation = reference(\.aiTranslation)
            row.timingSource = .manual
            row.userModifiedText = true
            row.userModifiedTiming = true
            row.userApprovedText = parts.allSatisfy(\.userApprovedText)
            row.userApprovedTiming = parts.allSatisfy(\.userApprovedTiming)
            row.isBookmarked = parts.contains(where: \.isBookmarked)
            row.isReviewed = marksReviewed || parts.allSatisfy(\.isReviewed)
            return row
        }
        reindexSubCompareRows()
        if let selection, removed.contains(selection) {
            subCompareSelectedRowID = found.first { $0.ids.contains(selection) }?.ids[0]
        }
        lineSelection = LineSelection()
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
        registerMasterChange(before, name: name, manager: undoManager)
    }

    func deleteSubCompareRow(rowID: UUID, undoManager: UndoManager? = nil) {
        guard let idx = subCompareRows.firstIndex(where: { $0.id == rowID }) else { return }
        let row = subCompareRows[idx]
        // 19e: a locked line that belongs to no loaded track stays through every import and Clear, so Delete must remove it.
        let isLeftover = row.cells.isEmpty
        lastBatchSkippedLockedCount = isLeftover || row.cueLocks.permits(structural: true) ? 0 : 1
        guard lastBatchSkippedLockedCount == 0 else {
            subCompareStatusMessage = "This line is locked. Unlock its text and timing to delete it."
            return
        }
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

        registerMasterChange(snapshot, name: "Delete Master Row", manager: undoManager)
    }

    private func reindexSubCompareRows() {
        for i in subCompareRows.indices {
            subCompareRows[i].rowIndex = i + 1
        }
    }

    // MARK: - Embedded PsychoFrame Video Playback & Dual-Slot Live Master .ass Swap

    private func subCompareProjectFontDirectories() -> [URL] {
        var dirs: [URL] = []
        if let videoURL = subCompareVideoURL {
            dirs.append(videoURL.deletingLastPathComponent())
        }
        for track in subCompareTracks {
            if let path = track.sourcePath, !path.isEmpty {
                dirs.append(URL(fileURLWithPath: path).deletingLastPathComponent())
            }
        }
        return dirs
    }

    func seekSubComparePlayer(toRowID rowID: UUID, autoPlay: Bool? = nil) {
        subCompareSelectedRowID = rowID
        guard let row = subCompareRows.first(where: { $0.id == rowID }) else { return }
        guard subComparePlayer.loadedVideoURL != nil else { return }
        if subComparePlayer.abLoopEnabled {
            subComparePlayer.setABLoop(startMs: row.masterStartMs, endMs: row.masterEndMs)
            return
        }
        subComparePlayer.seek(toMs: row.masterStartMs, exact: true)
        if autoPlay ?? subCompareAutoPlayOnSelect {
            subComparePlayer.play()
        }
    }

    func refreshSubCompareLiveSubtitles(preview: (rowID: UUID, range: ClosedRange<Int>)? = nil) {
        guard subComparePlayer.loadedVideoURL != nil else { return }
        var exportables = makeSubCompareExportableCues()
        guard !exportables.isEmpty else { return }
        let slot: LiveASSSlot
        if let preview, let offset = subCompareRows.firstIndex(where: { $0.id == preview.rowID }),
           let index = exportables.firstIndex(where: { $0.index == offset + 1 }) {
            exportables[index].startMs = preview.range.lowerBound
            exportables[index].endMs = preview.range.upperBound
            slot = .secondary
        } else {
            slot = .primary
        }
        let presetStyle = resolvedSubComparePreset()?.assStyleOptions ?? .default
        subComparePlayer.updateLiveMasterSubtitles(
            cues: exportables,
            videoWidth: subCompareVideoWidth,
            videoHeight: subCompareVideoHeight,
            style: presetStyle,
            slot: slot,
            activate: true,
            projectFontDirectories: subCompareProjectFontDirectories()
        )
    }

    /// Restores the `.primary` Master live `.ass` slot with zero reparsing after a `.secondary` Suggested preview.
    func activateSubCompareMasterSubtitleSlot() {
        guard subComparePlayer.loadedVideoURL != nil else { return }
        subComparePlayer.switchLiveASSSlot(.primary)
    }

    var subCompareAudioLanguageTag: String? {
        let ordinal = subComparePlayer.selectedAudioTrackOrdinal
        if let track = subCompareAudioTracks.first(where: { $0.audioIndex == ordinal }) {
            return track.languageCode
        }
        if let selectedID = subComparePlayer.selectedAudioTrackID,
           let track = subComparePlayer.audioTracks.first(where: { $0.id == selectedID }),
           !track.language.isEmpty
        {
            return track.language
        }
        return nil
    }

    func attachVideoToSubCompare(url: URL) {
        cancelSubCompareBackgroundWork()
        subCompareSceneCutMs = []
        subCompareChapters = []
        subCompareHasOrderedChapters = false
        subCompareVideoWidth = 1920
        subCompareVideoHeight = 1080
        recomputeSubCompareTimingScores(reapplyMode: false)
        subCompareAudioTracks = []
        subCompareSTTLanguageOverride = nil
        subCompareVideoURL = url
        subCompareMediaSourceDescriptor = .file(path: url.standardizedFileURL.path)
        subCompareMediaStatus = .available
        subCompareErrorMessage = nil
        subComparePlayer.openVideo(
            url: url,
            initialSeekMs: subCompareSelectedRow?.masterStartMs,
            projectFontDirectories: subCompareProjectFontDirectories()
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
        let run = activity("Scene Cuts", page: .subCompare, step: "Reading video…") { box.cancel() }
        subCompareAttachTask = run.task { [weak self] in
            guard let self, self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
            defer {
                if self.subCompareAttachProcessBox === box { self.subCompareAttachTask = nil }
            }
            var probedDurationMs = 0
            if let ffprobePath, !ffprobePath.isEmpty {
                let probed = try? await MediaProbeService.probe(videoURL: url, ffprobePath: ffprobePath, processBox: box)
                guard self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
                if let probed {
                    probedDurationMs = Int((probed.durationSeconds * 1000.0).rounded())
                    self.subComparePlayer.videoInfo = probed
                    self.subCompareAudioTracks = probed.audioTracks
                    self.subCompareVideoWidth = max(320, probed.width)
                    self.subCompareVideoHeight = max(240, probed.height)
                    self.subCompareChapters = probed.chapters
                    self.subCompareHasOrderedChapters = probed.hasOrderedChapters
                    self.refreshSubCompareLiveSubtitles()
                    self.notifySubCompareMutated()
                    if self.subCompareOriginalCCCues.isEmpty, !self.isSubCompareBusy,
                       let track = OriginalCCReferenceHelper.findBestEmbeddedOriginalSubtitleTrack(
                           in: probed, sourceLanguage: sourceLang
                       ), let ffmpegPath, !ffmpegPath.isEmpty {
                        let cues = try? await Self.readEmbeddedCC(video: url, track: track, ffmpeg: ffmpegPath, box: box)
                        guard self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
                        if let cues, self.subCompareOriginalCCCues.isEmpty, self.subCompareReferenceTask == nil {
                            self.installOriginalCC(cues, label: "Embedded \(track.shortCodecLabel) (\(track.languageCode ?? sourceLang))")
                        }
                    }
                }
            }
            let capturedDurationMs = probedDurationMs
            let fp = await BackgroundIO.run {
                try? ZGMFXMediaFingerprint.make(fileURL: url, durationMs: capturedDurationMs)
            }
            if let fp, !Task.isCancelled, self.subCompareSessionID == sessionID,
               self.subCompareVideoURL?.standardizedFileURL == url.standardizedFileURL
            {
                self.subCompareMediaSourceDescriptor = .file(
                    path: url.standardizedFileURL.path,
                    provenance: .init(
                        fingerprintSummary: MediaSourceDescriptor.formatFingerprintSummary(fp),
                        mediaFingerprint: fp
                    )
                )
                self.notifySubCompareMutated()
            }

            let directory = cacheRoot.appending(path: "cache/scene_cuts", directoryHint: .isDirectory)
            let cuts: [SceneCutBoundary]
            let cachedCuts = await BackgroundIO.run {
                SceneCutDetector.loadCachedSceneBoundaries(in: directory, videoURL: url)
            }
            guard !Task.isCancelled, self.subCompareSessionID == sessionID else { return }
            if let cached = cachedCuts {
                cuts = cached
            } else if let ffmpegPath, !ffmpegPath.isEmpty {
                let detected: [SceneCutBoundary]
                do { detected = try await Self.detectSceneCuts(video: url, ffmpeg: ffmpegPath, box: box) }
                catch { run.fail(error); return }
                guard self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
                cuts = detected
                await BackgroundIO.run {
                    SceneCutDetector.saveCachedSceneBoundaries(detected, in: directory, videoURL: url)
                }
                guard !Task.isCancelled, self.subCompareSessionID == sessionID else { return }
            } else {
                return
            }
            self.subCompareSceneCutMs = cuts.map(\.timestampMs)
            self.subCompareBoundaries = cuts
            self.recomputeSubCompareTimingScores(reapplyMode: false)
            self.notifySubCompareMutated()
        }
    }

    /// 12-11 Direct Blu-ray `.bdmvPlaylist` preview in `Sub Compare` without requiring lossless `.mkv` remux.
    func attachBDMVPlaylistToSubCompare(
        descriptor: MediaSourceDescriptor,
        catalog: BDMVCatalog? = nil
    ) {
        guard case let .bdmvPlaylist(rootPath, playlistID, angle, _) = descriptor.kind else { return }
        cancelSubCompareBackgroundWork()
        subCompareSceneCutMs = []
        subCompareChapters = []
        subCompareHasOrderedChapters = false
        subCompareAudioTracks = []
        subCompareSTTLanguageOverride = nil

        let rootURL = URL(fileURLWithPath: rootPath)
        subCompareMediaSourceDescriptor = descriptor
        subCompareVideoURL = catalog?.playlist(playlistID)?.fileURL ?? rootURL
        subCompareMediaStatus = .available
        subCompareShowVideoPane = true
        subCompareErrorMessage = nil
        subCompareStatusMessage = "Loaded Blu-ray preview: \(descriptor.displayLabel)."
        pauseOtherPlaybackControllers(except: subComparePlayer)
        subComparePlayer.openBDMVPlaylist(
            folderURL: rootURL,
            playlistID: playlistID,
            angle: angle,
            catalog: catalog,
            initialSeekMs: subCompareSelectedRow?.masterStartMs,
            projectFontDirectories: subCompareProjectFontDirectories()
        )
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()
    }

    @concurrent
    private nonisolated static func detectSceneCuts(video: URL, ffmpeg: String, box: LocalProcessBox) async throws -> [SceneCutBoundary] {
        let output = try await box.run(
            executable: ffmpeg, arguments: SceneCutDetector.ffmpegArguments(videoURL: video),
            timeout: 600, stdoutLimit: 0, stderrLimit: 32 * 1024 * 1024
        )
        guard output.status == 0, !output.stderrTruncated else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        return SceneCutDetector.parseSceneBoundaries(String(decoding: output.stderr, as: UTF8.self))
    }

    // MARK: - Local CC and independently requested STT / Stage 2.5 reference layers

    @concurrent
    private nonisolated static func readEmbeddedCC(
        video: URL, track: MultiLockOnSystemKit.SubtitleTrackInfo, ffmpeg: String, box: LocalProcessBox
    ) async throws -> [SubCompareCue] {
        let output = FileManager.default.temporaryDirectory
            .appending(path: "\(UUID().uuidString).\(track.preferredTextExtension)")
        defer { try? FileManager.default.removeItem(at: output) }
        let args = SoftsubExtractor.ffmpegArguments(inputPath: video.path, track: track, outputPath: output.path)
        let result = try await box.run(executable: ffmpeg, arguments: args, timeout: 600, stdoutLimit: 0)
        try Task.checkCancellation()
        guard result.status == 0 else { throw CocoaError(.fileReadCorruptFile) }
        return try SubtitleFileParser.parse(url: output)
    }

    func attachExternalOriginalCC(url: URL) {
        guard !isSubCompareBusy, subComparePolishTask == nil else { return }
        subCompareReferenceTask?.cancel()
        let sessionID = subCompareSessionID
        subCompareReferenceTask = Task { [weak self] in
            defer { if !Task.isCancelled { self?.subCompareReferenceTask = nil } }
            do {
                let cues = try await BackgroundIO.run { try SubtitleFileParser.parse(url: url) }
                guard let self, !Task.isCancelled, self.subCompareSessionID == sessionID else { return }
                self.installOriginalCC(cues, label: url.lastPathComponent)
            } catch {
                guard !Task.isCancelled else { return }
                self?.subCompareErrorMessage = "Could not parse CC file \(url.lastPathComponent): \(error.localizedDescription)"
            }
        }
    }

    /// Explicit mock responses retain the synchronous offline enrichment fixture.
    func loadOriginalCCReference(
        from url: URL,
        label: String,
        launchOverride: WorkerLaunchConfiguration? = nil,
        mockBatchResponses: [String]? = nil
    ) {
        guard Store.isOverridden else { return attachExternalOriginalCC(url: url) }
        do {
            let cues = try SubtitleFileParser.parse(url: url)
            guard installOriginalCC(cues, label: label) else { return }
            if let mockBatchResponses {
                enrichSubCompareReference(launchOverride: launchOverride, mockBatchResponses: mockBatchResponses)
            }
        } catch {
            subCompareErrorMessage = "Could not parse CC file \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    @discardableResult
    private func installOriginalCC(_ cues: [SubCompareCue], label: String) -> Bool {
        guard !isSubCompareBusy, subComparePolishTask == nil else { return false }
        guard !cues.isEmpty else {
            subCompareErrorMessage = "No dialogue cues found in original-language CC file \(label)."
            return false
        }
        subCompareOriginalCCCues = cues
        subCompareOriginalCCSourceLabel = "\(label) (\(cues.count) lines)"
        subCompareOriginalCCIsTranscript = false
        subCompareJPCCNudgeMs = 0
        subCompareErrorMessage = nil
        alignSubCompareReference()
        recomputeSubCompareTimingScores(reapplyMode: false)
        subCompareStatusMessage = "Loaded \(cues.count) original-language cues."
        notifySubCompareMutated()
        return true
    }

    /// Rebuild the reference layer, including when the CC was loaded before the comparison tracks.
    /// A video-locked transcript pairs by time. JP CC runs the 12-6a two-tier aligner off the main actor.
    private func alignSubCompareReference(keepVerdicts: Bool = false) {
        if !keepVerdicts { subCompareVerdicts.removeAll() }
        subCompareJPCCTask?.cancel()
        subCompareJPCCTask = nil
        subCompareJPCCGeneration &+= 1
        isSubCompareJPCCPairing = false
        guard !subCompareOriginalCCCues.isEmpty, !subCompareOriginalCCIsTranscript else {
            subCompareJPCCReport = nil
            subCompareJPCCUnpairedCues = []
            subCompareJPCCRetimedCues = []
            subCompareRows = SubCompareReference.align(subCompareRows, cues: subCompareOriginalCCCues)
            refreshSubCompareHonorificEvidence()
            return
        }
        let rows = subCompareRows
        let cues = subCompareOriginalCCCues
        let nudge = subCompareJPCCNudgeMs
        let cache = stageCache
        let anchorJobs = [subCompareSessionID] + subCompareTracks.compactMap(\.sourceJobUID)
        // The in-process fixture reads rows synchronously after attaching CC.
        if Store.isOverridden {
            let anchors = Self.stage15Anchors(cache: cache, jobUIDs: anchorJobs)
            applyJPCCPairing(JPCCAligner.align(rows: rows, cues: cues, asrSegments: anchors, nudgeMs: nudge))
            return
        }
        let generation = subCompareJPCCGeneration
        let sessionID = subCompareSessionID
        isSubCompareJPCCPairing = true
        subCompareJPCCTask = Task { [weak self] in
            let pairing = await BackgroundIO.run { () -> JPCCPairing? in
                let anchors = Self.stage15Anchors(cache: cache, jobUIDs: anchorJobs)
                guard !Task.isCancelled else { return nil }
                return JPCCAligner.align(rows: rows, cues: cues, asrSegments: anchors, nudgeMs: nudge)
            }
            guard let self, !Task.isCancelled, self.subCompareJPCCGeneration == generation,
                  self.subCompareSessionID == sessionID else { return }
            self.subCompareJPCCTask = nil
            self.isSubCompareJPCCPairing = false
            guard let pairing else { return }
            self.applyJPCCPairing(pairing)
            self.notifySubCompareMutated()
        }
    }

    /// The first non-empty Stage 1.5 transcript cached for this session or an imported job.
    private nonisolated static func stage15Anchors(cache: StageCacheManager, jobUIDs: [UUID]) -> [CachedSTTSegment]? {
        for id in jobUIDs {
            if let segments = cache.loadStage15STT(jobUID: id), !segments.isEmpty { return segments }
        }
        return nil
    }

    /// Rows are matched by ID, so edits made while pairing ran keep their text and timing.
    private func applyJPCCPairing(_ pairing: JPCCPairing) {
        subCompareRows = JPCCAligner.apply(pairing, to: subCompareRows)
        subCompareJPCCReport = pairing.report
        subCompareJPCCUnpairedCues = pairing.unpairedCues
        subCompareJPCCRetimedCues = pairing.retimedCues
        refreshSubCompareHonorificEvidence()
        // 12-13: re-score tracks against the shifted CC timeline.
        recomputeSubCompareTimingScores(reapplyMode: false)
    }

    /// Offset Nudge & Re-pair: re-runs the two-tier aligner with an explicit manual shift.
    func repairSubCompareJPCC(nudgeMs: Int? = nil) {
        guard !subCompareOriginalCCCues.isEmpty, !subCompareOriginalCCIsTranscript,
              !isSubCompareBusy, subComparePolishTask == nil else { return }
        if let nudgeMs { subCompareJPCCNudgeMs = max(-600_000, min(600_000, nudgeMs)) }
        alignSubCompareReference()
        notifySubCompareMutated()
    }

    // MARK: - 12-6a Split Audio-Only vs. Audio + Video Section Playback

    var isSubCompareSectionAudioPlaying: Bool {
        subCompareSection.mode == .audioOnly && audioClipPlayer.isPlaying
            && audioClipPlayer.playingCueUID == subCompareSection.rowID
    }

    func isSubCompareSectionPlaying(_ mode: SectionPlaybackMode, rowID: UUID) -> Bool {
        subCompareSection.isPlaying(mode, rowID: rowID, audioPlaying: isSubCompareSectionAudioPlaying,
                                    videoPlaying: subComparePlayer.isPlaying)
    }

    var canPlaySubCompareSectionAudio: Bool { subCompareHasWaveformMedia }
    var canPlaySubCompareSectionVideo: Bool { subComparePlayer.loadedVideoURL != nil }

    /// Space / `play.fill`: the row's audio only. The video pane and decoder stay untouched.
    func toggleSubCompareSectionPlayback(_ mode: SectionPlaybackMode, rowID: UUID) {
        guard let row = subCompareRows.first(where: { $0.id == rowID }) else { return }
        if mode == .audioOnly, !canPlaySubCompareSectionAudio { return }
        subCompareSelectedRowID = rowID
        let commands = subCompareSection.toggle(
            mode, rowID: rowID, startMs: row.masterStartMs, endMs: row.masterEndMs,
            audioPlaying: isSubCompareSectionAudioPlaying, videoPlaying: subComparePlayer.isPlaying,
            videoAvailable: canPlaySubCompareSectionVideo, videoPaneVisible: subCompareShowVideoPane
        )
        runSubCompareSectionCommands(commands, rowID: rowID)
    }

    /// Stops both players. Used on close, session changes and video replacement.
    func stopSubCompareSectionPlayback() {
        let audio = subCompareSection.mode == .audioOnly || isSubCompareSectionAudioPlaying
        let commands = subCompareSection.stop(audioPlaying: audio, videoPlaying: subComparePlayer.isPlaying)
        runSubCompareSectionCommands(commands, rowID: nil)
    }

    /// Called when a player reports idle, so a section that ended at `endMs` clears its state.
    /// A range start can pause briefly while seeking, so A/V clears only at its end bound.
    func subCompareSectionDidFinish(_ mode: SectionPlaybackMode) {
        if mode == .audioVideo,
           !subCompareSection.hasReachedEnd(playheadMs: subComparePlayer.currentPlayheadMs() + Self.sectionEndSlackMs) {
            return
        }
        subCompareSection.finished(mode)
    }

    private static let sectionEndSlackMs = 120

    /// Any video start (transport, waveform preview or A/V section) silences the audio-only clip.
    func subCompareVideoDidStart() {
        guard isSubCompareSectionAudioPlaying else { return }
        audioClipPlayer.stop()
        subCompareSection.finished(.audioOnly)
    }

    private func runSubCompareSectionCommands(_ commands: [SectionPlaybackCommand], rowID: UUID?) {
        for command in commands {
            switch command {
            case .stopAudio:
                audioClipPlayer.stop()
            case .pauseVideo:
                subComparePlayer.pause()
            case .playAudio(let start, let end):
                guard let rowID else { continue }
                audioClipPlayer.togglePlay(
                    cueUID: rowID, startMs: start, endMs: end,
                    stage15AudioWavURL: subCompareCachedAudioWavURL,
                    videoPath: subCompareVideoURL?.path,
                    audioTrackIndex: subComparePlayer.selectedAudioTrackOrdinal,
                    ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath
                )
            case .playVideo(let start, let end, let reveal):
                if reveal { subCompareShowVideoPane = true }
                subComparePlayer.playRange(startMs: start, endMs: end, preRollMs: 0, loop: false)
            }
        }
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

        let cfg = engines.configuration.forEpisode(languageOverride: subCompareSTTLanguageOverride)
        let presetSnapshot = makeSubComparePresetSnapshot()
        let native = cfg.usesAppleEngine(for: .stage15AudioSTT)
        var launch = stageWorkerLaunch(native: native, override: launchOverride)
        guard native || launch != nil else {
            subCompareErrorMessage = Stage15RunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }

        let remoteServer = cfg.stage15Engine == .remoteLAN
            ? engines.remoteServer(id: cfg.stage15RemoteServerID)
            : nil
        let resolvedBaseURL = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        if !native && mockSTTResponses == nil {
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
                try launch?.setEndpointEnvironment(secrets, for: .primary)
            } catch {
                subCompareErrorMessage = error.localizedDescription
                return
            }
        }

        let mossResolved: Stage15AuxiliaryTargets
        do {
            if var worker = launch, mockSTTResponses == nil {
                mossResolved = try resolveStage15MossAndTieBreaker(for: cfg, launch: &worker)
                launch = worker
            } else {
                mossResolved = Stage15AuxiliaryTargets()
            }
        } catch {
            subCompareErrorMessage = error.localizedDescription
            return
        }

        let sessionUID = subCompareSessionID
        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let cacheRoot = presetAssetsRootDirectory
        let audioIndex = subComparePlayer.selectedAudioTrackOrdinal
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
            engines: modelCache.executionConfiguration(cfg, language: presetSnapshot.sourceLanguage),
            resolvedBaseURL: resolvedBaseURL,
            fallbackEngine: nil,
            fallbackModel: nil,
            fallbackBaseURL: nil,
            mossModel: mossResolved.mossModel,
            mossBaseURL: mossResolved.mossBaseURL,
            tieBreakerEngine: mossResolved.tieBreakerEngine,
            tieBreakerModel: mossResolved.tieBreakerModel,
            tieBreakerBaseURL: mossResolved.tieBreakerBaseURL,
            launchConfiguration: launch,
            cacheRootDirectory: cacheRoot,
            stage15Fingerprint: fingerprints.stage15,
            mockChunkResponses: mockSTTResponses
        )

        let keepsAttachedCC = !subCompareOriginalCCCues.isEmpty && !subCompareOriginalCCIsTranscript
        isSubCompareBusy = true
        subCompareErrorMessage = nil
        subCompareStatusMessage = keepsAttachedCC
            ? "Transcribing audio to anchor JP CC pairing (Stage 1.5 STT)…"
            : "Transcribing original-language audio (Stage 1.5 STT)…"
        let capturedSessionID = subCompareSessionID
        let run = activity("Audio STT", page: .subCompare) { [weak self] in
            self?.isSubCompareBusy = false
            self?.subCompareAudioProcessBox.terminateAndClear()
        }
        let procBox = run.workerBox()
        subCompareSTTProcessBox = procBox
        let ffmpegBox = ActiveProcessBox()
        subCompareAudioProcessBox = ffmpegBox
        subCompareSTTTask = run.task { [weak self] in
            guard let self, self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
            defer {
                if self.subCompareSTTProcessBox === procBox { self.subCompareSTTTask = nil }
            }
            let onProgress: @Sendable (Stage15ProgressUpdate) -> Void = { [weak self] update in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.subCompareSessionID == capturedSessionID,
                          self.subCompareSTTProcessBox === procBox, self.subCompareSTTTask != nil else { return }
                    run.report(update.message, fraction: update.fraction)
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
                self.cacheRevision &+= 1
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
                // 12-13: an attached JP CC stays. The transcript (cached for this session by
                // Stage 1.5) becomes the Tier A anchor and the aligner re-pairs against it.
                if keepsAttachedCC, !self.subCompareOriginalCCCues.isEmpty, !self.subCompareOriginalCCIsTranscript {
                    if native { self.refreshSubCompareWordTimings() }
                    self.alignSubCompareReference()
                    self.subCompareStatusMessage = "Transcribed \(outcome.segments.count) lines. Re-pairing JP CC against the transcript…"
                    self.notifySubCompareMutated()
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
                let engineLabel = native ? cfg.stage15Engine.title : cfg.stage15Model
                self.subCompareOriginalCCSourceLabel = "\(engineLabel) (\(outcome.segments.count) lines)"
                if native { self.refreshSubCompareWordTimings() }
                self.subCompareOriginalCCIsTranscript = true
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
                run.fail(error)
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
        let cfg = engines.configuration
        let presetSnapshot = makeSubComparePresetSnapshot()
        let native = cfg.usesAppleEngine(for: .stage25Enrichment)
        var launch = stageWorkerLaunch(native: native, override: launchOverride)
        guard native || launch != nil else {
            subCompareStatusMessage = "Loaded \(sourceLabel) (sync Python worker in Settings > Dependencies to generate Romaji & AI Translation)."
            return
        }

        let remoteServer = cfg.translatorEngine == .remoteLAN
            ? engines.remoteServer(id: cfg.stage25RemoteServerID)
            : nil
        let resolvedBaseURL = remoteServer.map { RemoteServerDiscovery.inferenceBaseURL(for: $0) }

        var effectiveEngines = cfg
        if !native && mockBatchResponses == nil {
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
                try launch?.setEndpointEnvironment(secrets, for: .primary)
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
            honorificsPolicy: resolvedSubComparePreset()?.honorificsPolicy ?? .flagMismatches,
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
        let run = activity("Translate & Romanize", page: .subCompare) { [weak self] in
            self?.isSubCompareBusy = false
        }
        let procBox = run.workerBox()
        subCompareEnrichProcessBox = procBox
        subCompareEnrichTask = run.task { [weak self] in
            guard let self, self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
            defer {
                if self.subCompareEnrichProcessBox === procBox { self.subCompareEnrichTask = nil }
            }
            let onProgress: @Sendable (Stage25ProgressUpdate) -> Void = { [weak self] update in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.subCompareSessionID == capturedSessionID,
                          self.subCompareEnrichProcessBox === procBox, self.subCompareEnrichTask != nil else { return }
                    run.report(update.message, fraction: update.fraction)
                }
            }
            do {
                let outcome = try await Stage25Runner.run(
                    request: request, processBox: procBox,
                    isCurrent: { [weak self] in self?.subCompareSessionID == capturedSessionID && self?.subCompareEnrichProcessBox === procBox },
                    onProgress: onProgress
                )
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
                    : "Enriched \(outcome.segments.count - outcome.missingLines.count) lines from \(sourceLabel)."
                self.subCompareErrorMessage = WorkerStage25MissingLine.notice(for: outcome.missingLines, again: "Choose Translate & Romanize")
                self.notifySubCompareMutated()
            } catch {
                run.fail(error)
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
        let cfg = engines.configuration
        let target: LinePolishProviderTarget
        do {
            target = try ConflictJudgeRunner.target(
                engines: cfg, servers: engines.remoteServers, installedModel: modelCache.installedModelFolder
            )
        } catch {
            subCompareErrorMessage = error.localizedDescription
            return
        }
        guard target != .apple else {
            subCompareErrorMessage = "Select a worker-backed text engine for AI Conflict Judge."
            return
        }
        guard let launch = stageWorkerLaunch(native: false, override: nil) else {
            subCompareErrorMessage = LinePolishRunnerError.workerEnvironmentUnavailable.localizedDescription
            return
        }
        let glossary = makeSubComparePresetSnapshot().glossaryEntries.map {
            WorkerGlossaryTerm(term: $0.term, reading: $0.readingOrAlias, category: $0.category)
        }
        let rows = subCompareRows
        let capturedSessionID = subCompareSessionID
        let run = activity("AI Conflict Judge", page: .subCompare) { [weak self] in
            self?.isSubCompareBusy = false
        }
        let box = run.workerBox()
        subCompareJudgeProcessBox = box
        isSubCompareBusy = true
        subCompareErrorMessage = nil
        subCompareStatusMessage = "Judging conflicts with \(target.model)…"
        subCompareJudgeTask = run.task { [weak self] in
            guard let self, self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
            defer {
                if self.subCompareJudgeProcessBox === box {
                    self.subCompareJudgeTask = nil
                    self.isSubCompareBusy = false
                }
            }
            let onEvent: @Sendable (WorkerEvent) -> Void = { [weak self] event in
                guard let message = event.message, event.kind == .progress || event.kind == .rateLimited else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.subCompareSessionID == capturedSessionID,
                          self.subCompareJudgeProcessBox === box, self.subCompareJudgeTask != nil else { return }
                    run.report(message, fraction: event.fraction)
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
                run.fail(error)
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
        var count = 0
        lastBatchSkippedLockedCount = 0
        for (i, row) in before.enumerated() {
            guard let cell = row.applicablePick(verdict: subCompareVerdicts[row.id]) else { continue }
            guard row.cueLocks.permits(text: true) else { lastBatchSkippedLockedCount += 1; continue }
            updated[i].selectedTrackSlot = cell.slotIndex
            updated[i].masterText = cell.text
            updated[i].masterIsItalic = cell.isItalic
            updated[i].masterIsTopZone = cell.isTopZone
            updated[i].isReviewed = true
            count += 1
        }
        guard count > 0 else { return }
        subCompareRows = updated
        registerMasterChange(before, name: "Apply High-Confidence AI Picks", manager: undoManager, picksOnly: true)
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

        let target: LinePolishProviderTarget
        let launch: WorkerLaunchConfiguration?
        do {
            (target, launch) = try textEngineLaunch(override: launchOverride, mocked: mockResponses != nil)
        } catch {
            subCompareErrorMessage = error.localizedDescription
            return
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
        let run = activity("Dialogue Polish", page: .subCompare) { [weak self] in
            self?.subComparePolishingRowID = nil
        }
        let procBox = run.workerBox()
        subComparePolishProcessBox = procBox
        subComparePolishTask = run.task { [weak self] in
            guard let self, self.subCompareSessionID == capturedSessionID, !Task.isCancelled else { return }
            defer {
                if self.subComparePolishProcessBox === procBox { self.subComparePolishTask = nil }
            }
            let onProgress: @Sendable (String) -> Void = { [weak self] msg in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.subCompareSessionID == capturedSessionID,
                          self.subComparePolishProcessBox === procBox, self.subComparePolishTask != nil else { return }
                    run.report(msg)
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
                run.fail(error)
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
        let before = subCompareRows
        lastBatchSkippedLockedCount = 0
        if before[idx].masterText != suggestion.text {
            guard before[idx].cueLocks.permits(text: true) else { lastBatchSkippedLockedCount = 1; return }
            subCompareRows[idx].userModifiedText = true
        }
        subCompareRows[idx].masterText = suggestion.text
        subCompareRows[idx].aiPolishNote = "[\(suggestion.tone)] \(suggestion.note)"
        subCompareRows[idx].isReviewed = true
        refreshSubCompareLiveSubtitles()
        notifySubCompareMutated()

        registerMasterChange(before, name: "Apply AI Polish Suggestion", manager: undoManager)
    }

    // MARK: - Master Track Export

    func makeSubCompareExportableCues() -> [ExportableSubtitleCue] {
        subCompareRows.enumerated().compactMap { offset, row in
            let trimmed = row.masterText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let verdict = subCompareVerdicts[row.id]
            let lowText = row.textConfidence(verdict: verdict) == .low
            let timingWarning = row.timingWarning.flatMap { reviewSourceInfo(for: row).sign == nil ? $0 : nil }
            return ExportableSubtitleCue(
                index: offset + 1,
                startMs: row.masterStartMs,
                endMs: row.masterEndMs,
                zone: row.masterIsTopZone ? .top : .bottom,
                text: trimmed,
                isItalic: row.masterIsItalic,
                speakerLabel: row.speakerLabel,
                hasLowTextConfidence: lowText,
                lowTextConfidenceReason: lowText ? verdict?.rationale : nil,
                hasLowTimingConfidence: timingWarning != nil,
                timingWarningReason: timingWarning,
                userModifiedText: row.userModifiedText,
                userModifiedTiming: row.userModifiedTiming,
                userApprovedText: row.userApprovedText,
                userApprovedTiming: row.userApprovedTiming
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
                glossaryEntries: preset.glossaryEntries,
                customHonorifics: preset.customHonorifics,
                honorificsPolicy: preset.honorificsPolicy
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

    /// Non-view callers can still request a synchronous snapshot.
    var subCompareConsistencyIssues: [MasterConsistencyIssue] {
        let preset = resolvedSubComparePreset()
        return Self.lintComparison(
            subCompareRows, glossary: preset?.glossaryEntries ?? [],
            policy: preset?.honorificsPolicy ?? .flagMismatches
        )
    }

    func reviewConsistencyIssues() async -> [MasterConsistencyIssue] {
        guard !subCompareRows.isEmpty else { return [] }
        let preset = resolvedSubComparePreset()
        let glossary = preset?.glossaryEntries ?? []
        let policy = preset?.honorificsPolicy ?? .flagMismatches
        let rows = subCompareRows
        return await BackgroundIO.run { Self.lintComparison(rows, glossary: glossary, policy: policy) }
    }

    private nonisolated static func lintComparison(
        _ rows: [SubCompareRow], glossary: [ShowGlossaryEntry], policy: HonorificsPolicy
    ) -> [MasterConsistencyIssue] {
        var lines: [MasterConsistencyLine] = []
        for row in rows {
            guard !Task.isCancelled else { return [] }
            lines.append(MasterConsistencyLine(
                id: row.id, index: row.rowIndex, startMs: row.masterStartMs,
                text: row.masterText, candidateTexts: row.cells.values.map(\.text)
            ))
        }
        return MasterConsistencyLinter.lint(lines: lines, glossary: glossary, policy: policy)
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

    /// Cache negative probes too. Reading the waveform controls never opens a file.
    func refreshSubCompareAudioCache() {
        let ids = [subCompareSessionID] + subCompareTracks.compactMap(\.sourceJobUID)
        guard subCompareWavSources != ids || subCompareWavRevision != cacheRevision else { return }
        subCompareAudioCheckTask?.cancel()
        subCompareWavSources = ids
        subCompareWavRevision = cacheRevision
        subCompareCachedAudioWavURL = nil
        let cache = stageCache
        subCompareAudioCheckTask = Task { [weak self] in
            await self?.waitForCacheWrites()
            guard !Task.isCancelled else { return }
            let url = await BackgroundIO.run {
                ids.lazy.map { cache.stage15AudioURL(for: $0, prepareForWrite: false) }.first {
                    !Task.isCancelled && AudioTrackExtractor.isValidWaveFile(at: $0)
                }
            }
            guard let self, !Task.isCancelled, self.subCompareWavSources == ids else { return }
            self.subCompareAudioCheckTask = nil
            self.subCompareCachedAudioWavURL = url
            if self.sidebar == .subCompare, url != nil || self.subCompareVideoURL == nil {
                self.loadSubCompareWaveformForSelectedRow()
            }
        }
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
        refreshSubCompareAudioCache()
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

        // Fast path: slice directly from PsychoFrame's active-track exact-PTS peaks (zero subprocess).
        if let liveWindow = subComparePlayer.sliceActiveAudioPeaks(
            windowStartMs: range.startMs,
            windowEndMs: range.endMs
        ) {
            subCompareWaveformWindow = liveWindow
            isLoadingSubCompareWaveform = false
            subCompareWaveformError = nil
            return
        }

        let cachedWav = subCompareCachedAudioWavURL
        let videoURL = subCompareVideoURL
        let audioTrackOrdinal = subComparePlayer.selectedAudioTrackOrdinal
        let audioTrackStreamID = subComparePlayer.selectedAudioTrackID
        let probeStartTime = subComparePlayer.probeResult?.startTime
        let ffmpegPath = dependencies.probes[.ffmpeg]?.executablePath
        let cache = subCompareWaveformCache
        let cueStart = row.masterStartMs
        let cueEnd = row.masterEndMs

        // If we already extracted full PsychoFrame peaks for this exact (video, audio stream), slice immediately.
        if let videoURL,
           let streamIndex = audioTrackStreamID,
           let cached = subCompareExtractedPeaksCache,
           cached.key == "\(videoURL.path)#\(streamIndex)"
        {
            subCompareWaveformWindow = PsychoFrameWaveformSlicer.sliceWindow(
                from: cached.peaks,
                probeStartTime: cached.probeStartTime,
                mediaDurationMs: mediaDurationMs ?? cached.durationMs,
                windowStartMs: range.startMs,
                windowEndMs: range.endMs
            )
            isLoadingSubCompareWaveform = false
            subCompareWaveformError = nil
            return
        }

        subCompareWaveformWindow = nil
        isLoadingSubCompareWaveform = true
        subCompareWaveformError = nil

        let sessionID = subCompareSessionID
        subCompareWaveformTask = Task { @MainActor [weak self] in
            defer { if !Task.isCancelled { self?.subCompareWaveformTask = nil } }
            do {
                if let videoURL {
                    // Use PsychoFrameTools exact-PTS waveform extractor whenever video is attached
                    // (especially when switching dual-audio MKV tracks where cached Stage 1.5 WAV only holds track 0).
                    let useCachedWAVFirst = cachedWav != nil && audioTrackOrdinal == 0
                    if !useCachedWAVFirst {
                        let resolvedProbe = self?.subComparePlayer.probeResult
                        let probe: MediaProbeResult
                        if let resolvedProbe {
                            probe = resolvedProbe
                        } else {
                            probe = try await PsychoFrameTools.probe(.file(videoURL))
                        }
                        try Task.checkCancellation()
                        let targetStream = audioTrackStreamID
                            ?? probe.audioTracks.dropFirst(audioTrackOrdinal).first?.streamIndex
                            ?? probe.audioTracks.first?.streamIndex
                        if let targetStream {
                            let peaks = try await PsychoFrameTools.extractWaveformPeaks(
                                from: .file(videoURL),
                                trackIndex: targetStream,
                                bucketCount: 2_400
                            )
                            try Task.checkCancellation()
                            guard let self, self.subCompareSessionID == sessionID, !Task.isCancelled else { return }
                            let effectiveStart = probeStartTime ?? probe.startTime
                            let effectiveDurationMs = mediaDurationMs ?? (self.subComparePlayer.durationMs > 0 ? self.subComparePlayer.durationMs : nil)
                            self.subCompareExtractedPeaksCache = (
                                key: "\(videoURL.path)#\(targetStream)",
                                peaks: peaks,
                                probeStartTime: effectiveStart,
                                durationMs: effectiveDurationMs
                            )
                            self.subCompareWaveformWindow = PsychoFrameWaveformSlicer.sliceWindow(
                                from: peaks,
                                probeStartTime: effectiveStart,
                                mediaDurationMs: effectiveDurationMs,
                                windowStartMs: range.startMs,
                                windowEndMs: range.endMs
                            )
                            self.isLoadingSubCompareWaveform = false
                            self.subCompareWaveformError = nil
                            return
                        }
                    }
                }

                let extracted = try await cache.loadWindow(
                    cachedWavURL: cachedWav,
                    videoURL: videoURL,
                    audioTrackIndex: audioTrackOrdinal,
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

    // MARK: - 12-6b Detailed / Super Detailed Waveform

    /// The PCM the expanded canvas reads. Its `identity` changes with the audio track or media.
    var subComparePCMSource: AudioPCMSource {
        AudioPCMSource(
            cachedWavURL: subCompareCachedAudioWavURL,
            videoURL: subCompareVideoURL,
            audioTrackIndex: subComparePlayer.selectedAudioTrackOrdinal,
            ffmpegPath: dependencies.probes[.ffmpeg]?.executablePath
        )
    }

    var subCompareMediaDurationMs: Int? {
        subComparePlayer.durationMs > 0 ? subComparePlayer.durationMs : nil
    }

    /// A padded Peak + RMS window covering `viewport`: cached WAV byte seek, then an ffmpeg slice,
    /// then PsychoFrame's coarse active-track peaks when ffmpeg is missing.
    func loadSubCompareDetailWindow(for viewport: WaveformViewport) async throws -> AudioWaveformDetailWindow {
        let duration = subCompareMediaDurationMs
        if Store.isOverridden {
            let range = WaveformZoom.paddedCacheRange(for: viewport, mediaDurationMs: duration)
            let synthetic = AudioWaveformDetailWindow.syntheticPreview(startMs: range.startMs, endMs: range.endMs)
            subCompareLastDetailWindow = synthetic
            return synthetic
        }
        let source = subComparePCMSource
        let window: AudioWaveformDetailWindow
        do {
            window = try await subComparePCMCache.window(for: viewport, source: source, mediaDurationMs: duration)
        } catch AudioWaveformExtractionError.missingFFmpeg {
            let range = WaveformZoom.paddedCacheRange(for: viewport, mediaDurationMs: duration)
            let buckets = max(16, (range.endMs - range.startMs) / 20)
            guard let coarse = subComparePlayer.sliceActiveAudioPeaks(
                windowStartMs: range.startMs, windowEndMs: range.endMs, bucketCount: buckets
            ) else { throw AudioWaveformExtractionError.missingFFmpeg }
            window = AudioWaveformDetailWindow(compact: coarse, mediaIdentity: source.identity)
        }
        subCompareLastDetailWindow = window
        return window
    }

    /// The last loaded window when it still covers `viewport` for the current media and track.
    func cachedSubCompareDetailWindow(for viewport: WaveformViewport) -> AudioWaveformDetailWindow? {
        guard let window = subCompareLastDetailWindow, window.covers(viewport),
              Store.isOverridden || window.mediaIdentity == subComparePCMSource.identity else { return nil }
        return window
    }

    func loadSubCompareSpectrogram(for window: AudioWaveformDetailWindow) async throws -> SpectrogramFrame {
        try await subComparePCMCache.spectrogram(for: window)
    }

    /// Loads cached Stage 1.5 word timings for the session or an imported job, off the main actor.
    func refreshSubCompareWordTimings() {
        let ids = [subCompareSessionID] + subCompareTracks.compactMap(\.sourceJobUID)
        let key = ids.map(\.uuidString).joined(separator: ",") + "#\(cacheRevision)"
        guard subCompareWordTimingKey != key else { return }
        subCompareWordTimingKey = key
        subCompareWordTimingTask?.cancel()
        if Store.isOverridden {
            subCompareWordTimedSegments = Self.stage15Anchors(cache: stageCache, jobUIDs: ids) ?? []
            return
        }
        let cache = stageCache
        let sessionID = subCompareSessionID
        subCompareWordTimingTask = Task { [weak self] in
            let segments = await BackgroundIO.run { Self.stage15Anchors(cache: cache, jobUIDs: ids) }
            guard let self, !Task.isCancelled, self.subCompareSessionID == sessionID,
                  self.subCompareWordTimingKey == key else { return }
            self.subCompareWordTimingTask = nil
            self.subCompareWordTimedSegments = segments ?? []
        }
    }

    /// Super Detailed lane for the visible window: Stage 1.5 words first, then JP CC (retimed onto
    /// the video) or the transcript with its Stage 2.5 Romaji as proportional estimates.
    func subCompareIntervalLane(for viewport: WaveformViewport, script: WaveformIntervalScript) -> WaveformTranscriptLane {
        let cues = subCompareOriginalCCIsTranscript ? subCompareOriginalCCCues : subCompareJPCCRetimedCues
        let references = cues.map { cue in
            WaveformTranscriptReference(
                startMs: cue.startMs, endMs: cue.endMs, japanese: cue.text, romaji: cue.reference?.romanized ?? ""
            )
        }
        return WaveformTranscriptIntervalBuilder.build(
            wordSegments: subCompareWordTimedSegments, references: references,
            windowStartMs: viewport.startMs, windowEndMs: viewport.endMs, script: script
        )
    }

    private static let intervalAuditionMinimumMs = 400

    /// Clicking a lane interval auditions it on the 12-6a audio-only player (video pauses first).
    /// Clicking the interval that is already playing stops it.
    func auditionSubCompareInterval(rowID: UUID, startMs: Int, endMs: Int) {
        guard canPlaySubCompareSectionAudio, subCompareRows.contains(where: { $0.id == rowID }) else { return }
        let bounds = SectionPlaybackState.bounds(
            startMs: startMs, endMs: max(endMs, startMs + Self.intervalAuditionMinimumMs)
        )
        if isSubCompareSectionAudioPlaying {
            if subCompareSection.rowID == rowID, subCompareSection.startMs == bounds.start {
                stopSubCompareSectionPlayback()
                return
            }
            audioClipPlayer.stop()
            subCompareSection.finished(.audioOnly)
        }
        let commands = subCompareSection.toggle(
            .audioOnly, rowID: rowID, startMs: bounds.start, endMs: bounds.end,
            audioPlaying: false, videoPlaying: subComparePlayer.isPlaying,
            videoAvailable: canPlaySubCompareSectionVideo, videoPaneVisible: subCompareShowVideoPane
        )
        runSubCompareSectionCommands(commands, rowID: rowID)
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
            attachedVideoPath: {
                if let desc = subCompareMediaSourceDescriptor, case .bdmvPlaylist = desc.kind {
                    return nil
                }
                return subCompareVideoURL?.path
            }(),
            videoWidth: subCompareVideoWidth,
            videoHeight: subCompareVideoHeight,
            originalCCSourceLabel: subCompareOriginalCCSourceLabel,
            originalCCCues: subCompareOriginalCCCues,
            sceneCutMs: subCompareSceneCutMs,
            trackScores: subCompareTrackScores,
            recommendedTimingSlot: subCompareRecommendedSlot,
            mergeNonDialogueSlot: subCompareMergeNonDialogueSlot,
            mediaSourceDescriptor: subCompareMediaSourceDescriptor
        )
        session.conflictVerdicts = subCompareVerdicts
        session.originalCCIsTranscript = subCompareOriginalCCIsTranscript
        session.originalCCNudgeMs = subCompareJPCCNudgeMs
        return session
    }

    func persistCurrentSubCompareSession() {
        guard !deletingSessionIDs.contains(subCompareSessionID) else { return }
        // 19e: a saved comparison that is empty now must be saved too, or its deleted lines return at the next launch.
        guard !subCompareTracks.isEmpty || !subCompareRows.isEmpty || pendingSessionSave?.id == subCompareSessionID
                || subCompareSavedSessions.contains(where: { $0.id == subCompareSessionID }) else { return }
        let snapshot = makeCurrentSubCompareSessionSnapshot()
        let store = subCompareSessionStore
        if Store.isOverridden {
            do {
                try store.save(snapshot, markAsLastActive: true)
                recordSavedSession(snapshot.summary)
            } catch {
                subCompareErrorMessage = error.localizedDescription
            }
            return
        }
        if pendingSessionSave?.id == snapshot.id { pendingSessionSave?.work.cancel() }
        let token = UUID()
        let work = DispatchWorkItem { @Sendable [weak self] in
            let errorMessage: String?
            do {
                try store.save(snapshot, markAsLastActive: true)
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
            let summary = snapshot.summary
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                if self.pendingSessionSave?.token == token { self.pendingSessionSave = nil }
                if let errorMessage { self.subCompareErrorMessage = errorMessage }
                else { self.recordSavedSession(summary) }
            }
        }
        pendingSessionSave = (snapshot.id, token, work)
        sessionFiles.async(execute: work)
    }

    private func recordSavedSession(_ summary: SubCompareSessionSummary) {
        subCompareSavedSessions.removeAll { $0.id == summary.id }
        subCompareSavedSessions.insert(summary, at: 0)
    }

    func restoreLastSubCompareSessionIfNeeded() {
        loadSubCompareSession(id: nil)
    }

    private func loadSubCompareSession(id: UUID?) {
        sessionLoadTask?.cancel()
        sessionFileGeneration &+= 1
        let generation = sessionFileGeneration
        let currentID = subCompareSessionID
        let store = subCompareSessionStore
        let queue = sessionFiles
        sessionLoadTask = Task { [weak self] in
            defer { if !Task.isCancelled { self?.sessionLoadTask = nil } }
            do {
                let (session, summaries): (SubCompareSession?, [SubCompareSessionSummary]) =
                    try await withCheckedThrowingContinuation { continuation in
                        queue.async {
                            continuation.resume(with: Result {
                                let loaded = try id.map { try store.load(id: $0) } ?? store.loadLastActive()
                                return (loaded, store.listSummaries())
                            })
                        }
                    }
                guard let self, !Task.isCancelled, self.sessionFileGeneration == generation,
                      self.subCompareSessionID == currentID else { return }
                self.subCompareSavedSessions = summaries
                guard let session, id != nil || (self.subCompareTracks.isEmpty && self.subCompareImportTasks.isEmpty
                    && self.subCompareReferenceTask == nil && self.subCompareVideoURL == nil && self.subCompareOriginalCCCues.isEmpty) else { return }
                self.applySubCompareSession(session)
                if id != nil {
                    self.persistCurrentSubCompareSession()
                    self.subCompareStatusMessage = "Restored session '\(session.title)'."
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.subCompareErrorMessage = "Could not open session: \(error.localizedDescription)"
            }
        }
    }

    func applySubCompareSession(_ session: SubCompareSession) {
        cancelSubCompareImports()
        cancelSubCompareBackgroundWork()
        let detached = session.mediaSourceDescriptor?.primaryPath.hasPrefix("/") == false
        let willReopenVideo = !detached && (session.attachedVideoPath?.isEmpty == false || session.mediaSourceDescriptor != nil) && !Store.isOverridden
        if !willReopenVideo {
            let player = subComparePlayer
            Task { await player.teardown() }
        }
        subCompareChapters = []
        subCompareHasOrderedChapters = false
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
        subCompareOriginalCCIsTranscript = session.originalCCIsTranscript
        subCompareJPCCNudgeMs = session.originalCCNudgeMs
        subCompareJPCCReport = nil
        subCompareJPCCUnpairedCues = []
        subCompareJPCCRetimedCues = []
        subCompareSceneCutMs = session.sceneCutMs
        subCompareTrackScores = session.trackScores
        subCompareRecommendedSlot = session.recommendedTimingSlot
        subCompareMergeNonDialogueSlot = session.mergeNonDialogueSlot
        subComparePolishSuggestions = [:]
        subCompareErrorMessage = nil

        subCompareMediaSourceDescriptor = session.mediaSourceDescriptor
        if detached, let descriptor = session.mediaSourceDescriptor {
            subCompareVideoURL = nil
            subCompareMediaStatus = .missing(expectedPath: descriptor.primaryPath)
        } else if let descriptor = session.mediaSourceDescriptor,
           case let .bdmvPlaylist(rootPath, playlistID, angle, _) = descriptor.kind
        {
            let rootURL = URL(fileURLWithPath: rootPath)
            subCompareVideoURL = rootURL
            let exists = BDMVLocationDetector.detect(rootURL) != nil
            subCompareMediaStatus = exists ? .available : .missing(expectedPath: rootPath)
            if exists, !Store.isOverridden {
                subComparePlayer.openBDMVPlaylist(
                    folderURL: rootURL,
                    playlistID: playlistID,
                    angle: angle,
                    initialSeekMs: subCompareSelectedRow?.masterStartMs,
                    projectFontDirectories: subCompareProjectFontDirectories()
                )
                refreshSubCompareLiveSubtitles()
            } else if !exists {
                let player = subComparePlayer
                Task { await player.teardown() }
            }
        } else if let path = session.attachedVideoPath, !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            subCompareVideoURL = url
            if subCompareMediaSourceDescriptor == nil {
                subCompareMediaSourceDescriptor = .file(path: path)
            }
            let exists = FileManager.default.fileExists(atPath: path)
            subCompareMediaStatus = exists ? .available : .missing(expectedPath: path)
            if exists, !Store.isOverridden {
                subComparePlayer.openVideo(
                    url: url,
                    initialSeekMs: subCompareSelectedRow?.masterStartMs,
                    projectFontDirectories: subCompareProjectFontDirectories()
                )
                refreshSubCompareLiveSubtitles()
            } else if !exists {
                let player = subComparePlayer
                Task { await player.teardown() }
            }
        } else {
            subCompareVideoURL = nil
            subCompareMediaStatus = .available
        }
        refreshSubCompareMediaStatus()
        // Rebuild the JP CC status pill. Pairing is deterministic, so saved verdicts stay valid.
        if !subCompareOriginalCCCues.isEmpty, !subCompareOriginalCCIsTranscript {
            alignSubCompareReference(keepVerdicts: true)
        }
    }

    func newSubCompareSession() {
        persistCurrentSubCompareSession()
        resetSubCompareSession()
    }

    private func resetSubCompareSession() {
        sessionLoadTask?.cancel()
        sessionLoadTask = nil
        cancelSubCompareImports()
        cancelSubCompareBackgroundWork()
        let player = subComparePlayer
        Task { await player.teardown() }
        subCompareAudioTracks = []
        subCompareSTTLanguageOverride = nil
        subCompareVerdicts.removeAll()
        subCompareSessionID = UUID()
        subCompareSessionTitle = "Untitled Comparison"
        subCompareTracks = []
        subCompareAnchorSlot = 0
        subCompareMergeNonDialogueSlot = nil
        subCompareChapters = []
        subCompareHasOrderedChapters = false
        subCompareAlignmentMode = .autoHybrid
        subCompareTimingMode = .recommendedTrack
        subComparePinnedTimingSlot = nil
        subCompareFilter = .all
        subCompareRows = []
        subCompareSelectedRowID = nil
        subCompareTrackScores = []
        subCompareRecommendedSlot = 0
        subCompareVideoURL = nil
        subCompareMediaSourceDescriptor = nil
        subCompareMediaStatus = .available
        subCompareVideoWidth = 1920
        subCompareVideoHeight = 1080
        subCompareOriginalCCSourceLabel = nil
        subCompareOriginalCCCues = []
        subCompareOriginalCCIsTranscript = false
        subCompareJPCCTask?.cancel()
        subCompareJPCCTask = nil
        subCompareJPCCGeneration &+= 1
        isSubCompareJPCCPairing = false
        subCompareJPCCReport = nil
        subCompareJPCCUnpairedCues = []
        subCompareJPCCRetimedCues = []
        subCompareJPCCNudgeMs = 0
        subCompareSceneCutMs = []
        subComparePolishSuggestions = [:]
        subCompareErrorMessage = nil
        subCompareStatusMessage = "Started a new Sub Compare session."
    }

    func openSubCompareSession(id: UUID) {
        guard id != subCompareSessionID, !deletingSessionIDs.contains(id) else { return }
        persistCurrentSubCompareSession()
        loadSubCompareSession(id: id)
    }

    func deleteSubCompareSession(id: UUID) {
        guard deletingSessionIDs.insert(id).inserted else { return }
        sessionLoadTask?.cancel()
        sessionLoadTask = nil
        let store = subCompareSessionStore
        if pendingSessionSave?.id == id {
            pendingSessionSave?.work.cancel()
            pendingSessionSave = nil
        }
        let writes = cacheFiles
        sessionFiles.async { [weak self] in
            let errorMessage: String?
            do {
                try writes.sync { try store.delete(id: id) }
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.deletingSessionIDs.remove(id)
                if let errorMessage {
                    self.subCompareErrorMessage = "Could not delete session: \(errorMessage)"
                    if self.subCompareSessionID == id { self.persistCurrentSubCompareSession() }
                    return
                }
                self.subCompareSavedSessions.removeAll { $0.id == id }
                if self.subCompareSessionID == id {
                    self.resetSubCompareSession()
                    self.loadSubCompareSession(id: nil)
                }
                self.subCompareStatusMessage = "Deleted Sub Compare session."
            }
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
        let (updated, filledCount, skipped) = SubCompareConsensusEngine.autoFillConsensusRowsWithLockReport(
            in: before,
            loadedSlots: loadedSlots,
            preferredSlot: preferredSlot
        )
        lastBatchSkippedLockedCount = skipped
        guard filledCount > 0 else {
            subCompareStatusMessage = "No remaining unreviewed consensus rows to auto-fill."
            return 0
        }

        subCompareRows = updated
        refreshSubCompareLiveSubtitles()
        persistCurrentSubCompareSession()
        subCompareStatusMessage = "Auto-filled \(filledCount) consensus row\(filledCount == 1 ? "" : "s") (⌘Z to undo)."

        registerMasterChange(before, name: "Auto-Fill Consensus Rows", manager: undoManager)
        return filledCount
    }

    /// Jumps strictly to the next (`direction >= 0`) or previous (`direction < 0`) conflict row and seeks embedded playback.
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

struct CompareSourceKey: Hashable {
    let trackID: UUID
    let index: Int
}

struct CompareSourceInfo {
    var sign: String?
    var effects = false
}
