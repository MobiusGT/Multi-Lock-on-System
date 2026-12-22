import Foundation
import MultiLockOnSystemKit

/// 17c Clear buttons for cues, drafts and custom entries. Each one is a single `⌘Z` step. Clears that need
/// a workspace's private state live beside that workspace's other mutations.
extension AppModel {
    // MARK: - Cues

    /// Deletes an episode's cues. Locked cues stay and are counted in `lastBatchSkippedLockedCount`.
    @discardableResult
    func clearCues(for jobUID: UUID, name: String = "Clear Cues", undoManager: UndoManager?) -> Int {
        guard extractionJobUID != jobUID, flushPendingCueEdits(), let job = fetchJob(uid: jobUID) else { return 0 }
        let cues = fetchCues(for: jobUID)
        let removable = cues.filter { $0.cueLocks.permits(structural: true) }
        lastBatchSkippedLockedCount = cues.count - removable.count
        guard !removable.isEmpty else { return 0 }
        let previous = CueBatchState(job, cues: cues, selection: selectedCueUID)
        if let selected = selectedCueUID, removable.contains(where: { $0.uid == selected }) { selectedCueUID = nil }
        for cue in removable { container.mainContext.delete(cue) }
        guard finishCueBatch(previous, name: name, manager: undoManager) else { return 0 }
        audioClipPlayer.stop()
        return removable.count
    }

    // MARK: - Drafts

    var canClearDrafts: Bool {
        aiDraftsWorkspaceMode == .episodeDraft
            ? !aiDraftsRows.isEmpty && !aiDraftsIsGenerating
            : !(relayDraftItems.isEmpty && relayOmittedIntervals.isEmpty) && !relayIsTranslating
    }

    /// Clears the drafts of the AI Drafts mode on screen. Source cues, transcripts and the episode's cues stay.
    func clearDrafts(undoManager: UndoManager?) {
        guard canClearDrafts else { return }
        if aiDraftsWorkspaceMode == .episodeDraft {
            aiDraftsPlayer.pause()
            installEpisodeDrafts([], selection: nil, undoManager: undoManager)
        } else {
            relayPendingDiffApply = nil
            installRelayDrafts(RelayDrafts(), undoManager: undoManager)
        }
    }

    private func installEpisodeDrafts(_ rows: [AIDraftCueRow], selection: String?, undoManager: UndoManager?) {
        let previous = (rows: aiDraftsRows, selection: aiDraftsSelectedRowID)
        aiDraftsRows = rows
        aiDraftsSelectedRowID = selection
        aiDraftsStatusMessage = nil
        syncAIDraftsLiveASSPreview()
        let epoch = aiDraftsUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.aiDraftsUndoEpoch == epoch, !model.aiDraftsIsGenerating else { return }
            model.installEpisodeDrafts(previous.rows, selection: previous.selection, undoManager: undoManager)
        }
        undoManager?.setActionName("Clear Drafts")
    }

    private struct RelayDrafts {
        var items: [RelayCueDraftItem] = []
        var omitted: [RelayOmittedTranscriptInterval] = []
        var selection: UUID?
        var run: RelayRun?
    }

    private func installRelayDrafts(_ drafts: RelayDrafts, undoManager: UndoManager?) {
        let previous = RelayDrafts(
            items: relayDraftItems, omitted: relayOmittedIntervals, selection: relaySelectedCueID, run: relayDraftRun
        )
        relayDraftItems = drafts.items
        relayOmittedIntervals = drafts.omitted
        relaySelectedCueID = drafts.selection
        relayDraftRun = drafts.run
        relayStatusMessage = nil
        let epoch = relayUndoEpoch
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.relayUndoEpoch == epoch, !model.relayIsTranslating else { return }
            model.installRelayDrafts(previous, undoManager: undoManager)
        }
        undoManager?.setActionName("Clear Drafts")
    }

    // MARK: - Show Presets

    /// Removes the Show Glossary terms of one preset, or of every preset together with the presets themselves.
    /// Every Show Preset is made by the user. The built-in pipeline presets are code and cannot be removed.
    func clearCustomEntries(glossaryOf presetUID: UUID?, undoManager: UndoManager?) {
        undoManager?.beginUndoGrouping()
        if let presetUID {
            replaceGlossaryEntries([], for: presetUID, undoManager: undoManager)
        } else {
            for preset in fetchPresets() { deletePreset(uid: preset.uid, undoManager: undoManager) }
        }
        undoManager?.endUndoGrouping()
        undoManager?.setActionName("Clear Custom Entries")
    }
}
