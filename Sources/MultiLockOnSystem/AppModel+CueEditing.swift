import Foundation
import MultiLockOnSystemKit
import SwiftData

/// One typing burst owns one undo action and, for tracked translations, one revision ID.
struct PendingCueEdit: Equatable {
    let uid: UUID
    let jobUID: UUID
    let secondary: Bool
    let rationale: String?
    let managerID: ObjectIdentifier?
    let revisionID: UUID?
    /// 19c: a pause stores it and does not end it. Only a click, a key or another change does.
    var isOneStep = false
}

private struct CueEditSnapshot {
    let text: String
    let modified: Bool
    let qaNote: String
    let qaFlagReason: String
    let qaSuggestion: String
    let qaSuggestionIsAI: Bool
    let flagReasons: String
    let revision: TranslationRevisionEntry?

    init(_ cue: SubtitleCue, edit: PendingCueEdit, job: ExtractionJob?) {
        text = edit.secondary ? cue.secondaryText : cue.editedText
        modified = cue.userModifiedText
        qaNote = cue.qaNote
        qaFlagReason = cue.qaFlagReason
        qaSuggestion = cue.qaSuggestion
        qaSuggestionIsAI = cue.qaSuggestionIsAI
        flagReasons = cue.flagReasonsRaw
        revision = edit.revisionID.flatMap { id in job?.translationRevisions.first { $0.id == id } }
    }
}

extension AppModel {
    func updateCueText(
        uid: UUID,
        newText: String,
        logReleaseNoteIfTracked: Bool = false,
        rationale: String = "Manual translation edit",
        undoManager: UndoManager? = nil
    ) {
        guard let cue = fetchCue(uid: uid) else { return }
        updateText(
            of: cue, newText: newText, logReleaseNoteIfTracked: logReleaseNoteIfTracked, rationale: rationale, undoManager: undoManager
        )
    }

    /// The same for a line and an episode that are at hand. Looking them up again for each letter that someone types takes longer than storing it.
    func updateText(
        of cue: SubtitleCue, in episode: ExtractionJob? = nil, newText: String, logReleaseNoteIfTracked: Bool, rationale: String,
        isOneStep: Bool = false, undoManager: UndoManager?
    ) {
        guard cue.editedText != newText else { return }
        let job = logReleaseNoteIfTracked ? episode ?? fetchJob(uid: cue.jobUID) : nil
        let tracked = job.map {
            $0.enableTranslationQA || !cue.qaSuggestion.isEmpty || (!$0.translationRevisionsJSON.isEmpty && $0.translationRevisionsJSON != "[]")
        } ?? false
        editCue(cue, text: newText, secondary: false, job: tracked ? job : nil,
                rationale: tracked ? rationale : nil, isOneStep: isOneStep, undoManager: undoManager)
    }

    func updateCueSecondaryText(uid: UUID, newText: String, undoManager: UndoManager? = nil) {
        guard let cue = fetchCue(uid: uid), cue.secondaryText != newText else { return }
        editCue(cue, text: newText, secondary: true, job: nil, rationale: nil, undoManager: undoManager)
    }

    @discardableResult
    func acceptQASuggestion(
        for cueUID: UUID,
        in jobUID: UUID,
        revisedTextOverride: String? = nil,
        rationaleOverride: String? = nil,
        undoManager: UndoManager? = nil
    ) -> TranslationRevisionEntry? {
        guard let job = fetchJob(uid: jobUID), let cue = fetchCue(uid: cueUID), cue.jobUID == jobUID else { return nil }
        guard cue.cueLocks.canMutateText else {
            lastBatchSkippedLockedCount = 1
            return nil
        }
        let text = (revisedTextOverride ?? cue.qaSuggestion).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text != cue.editedText, flushPendingCueEdits() else { return nil }
        let reason = rationaleOverride ?? (cue.qaFlagReason.isEmpty ? "User-approved translation revision" : cue.qaFlagReason)
        editCue(cue, text: text, secondary: false, job: job, rationale: reason, undoManager: undoManager)
        guard flushPendingCueEdits() else { return nil }
        return job.translationRevisions.last
    }

    private func editCue(
        _ cue: SubtitleCue, text: String, secondary: Bool, job: ExtractionJob?,
        rationale: String?, isOneStep: Bool = false, undoManager: UndoManager?
    ) {
        let managerID = undoManager.map(ObjectIdentifier.init)
        if pendingCueEdit?.uid != cue.uid || pendingCueEdit?.secondary != secondary
            || pendingCueEdit?.rationale != rationale || pendingCueEdit?.managerID != managerID || pendingCueEdit?.isOneStep != isOneStep {
            guard flushPendingCueEdits() else { return }
            let edit = PendingCueEdit(uid: cue.uid, jobUID: cue.jobUID, secondary: secondary,
                                      rationale: rationale, managerID: managerID, revisionID: job == nil ? nil : UUID(), isOneStep: isOneStep)
            markProjectEdited()
            pendingCueEdit = edit
            registerCueEditUndo(edit, snapshot: CueEditSnapshot(cue, edit: edit, job: job), undoManager: undoManager)
        }
        if let job, let id = pendingCueEdit?.revisionID, let rationale {
            var revisions = job.translationRevisions
            if let index = revisions.lastIndex(where: { $0.id == id }) {
                revisions[index].revisedText = text
            } else {
                let context = [cue.sttOriginal, cue.sttEnglish]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }.joined(separator: " / ")
                revisions.append(TranslationRevisionEntry(
                    id: id, cueID: cue.uid, timestampMs: cue.startMs, originalText: cue.editedText,
                    revisedText: text, audioContext: context,
                    rationale: rationale.trimmingCharacters(in: .whitespacesAndNewlines)
                ))
                cue.qaFlagReason = ""
                cue.qaSuggestion = ""
                cue.qaSuggestionIsAI = false
                cue.qaNote = ""
                cue.flagReasonsRaw = cue.flagReasons.filter { $0 != "Translation QA" }.joined(separator: "|")
                updateFlaggedCount(for: job.uid)
            }
            job.translationRevisions = revisions
        }
        if secondary { cue.secondaryText = text } else { cue.editedText = text }
        cue.userModifiedText = true
        cueSaveTask?.cancel()
        cueSaveTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(350))
                try await self?.waitForPauseInTyping()
            } catch { return }
            self?.flushPendingCueEdits(keepsOneStep: true)
        }
    }

    /// 20o: for work that takes longer than a frame. It must not start between two letters in a row of **Classic**.
    func waitForPauseInTyping() async throws {
        while storeTyping != nil { try await Task.sleep(for: .milliseconds(60)) }
    }

    private func registerCueEditUndo(_ edit: PendingCueEdit, snapshot: CueEditSnapshot, undoManager: UndoManager?) {
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.storeTyping?()
            guard let cue = model.fetchCue(uid: edit.uid), cue.jobUID == edit.jobUID else { return }
            let job = model.fetchJob(uid: edit.jobUID)
            guard edit.revisionID == nil || job != nil else { return }
            if model.pendingCueEdit != edit, !model.flushPendingCueEdits() { return }
            let redo = CueEditSnapshot(cue, edit: edit, job: job)
            if edit.secondary { cue.secondaryText = snapshot.text } else { cue.editedText = snapshot.text }
            cue.userModifiedText = snapshot.modified
            if let job, let id = edit.revisionID {
                cue.qaNote = snapshot.qaNote
                cue.qaFlagReason = snapshot.qaFlagReason
                cue.qaSuggestion = snapshot.qaSuggestion
                cue.qaSuggestionIsAI = snapshot.qaSuggestionIsAI
                cue.flagReasonsRaw = snapshot.flagReasons
                var revisions = job.translationRevisions.filter { $0.id != id }
                if let entry = snapshot.revision { revisions.append(entry) }
                job.translationRevisions = revisions
                model.updateFlaggedCount(for: edit.jobUID)
            }
            model.pendingCueEdit = edit
            model.flushPendingCueEdits()
            model.registerCueEditUndo(edit, snapshot: redo, undoManager: undoManager)
        }
        undoManager?.setActionName(edit.secondary ? "Edit Secondary Speaker" : "Edit Subtitle Text")
    }

    /// Commit text, QA fields and the matching release note in the same main-context save. `keepsOneStep` leaves the step of a
    /// row of Classic open, so what is typed next belongs to it too.
    @discardableResult
    func flushPendingCueEdits(keepsOneStep: Bool = false) -> Bool {
        storeTyping?()
        cueSaveTask?.cancel()
        cueSaveTask = nil
        guard let edit = pendingCueEdit else { return true }
        do {
            try container.mainContext.save()
        } catch {
            extractionErrorMessage = error.localizedDescription
            return false
        }
        if edit.jobUID == karaokeJobUID,
           karaokeCues.imported?.rows.contains(where: { $0.cues.contains(edit.uid) }) == true ||
           karaokeCues.trackList.tracks.contains(where: { $0.cueLinks?.contains(where: { $0.cues.contains(edit.uid) }) == true }) ||
           fetchCue(uid: edit.uid)?.song.section != SongSection.none {
            synchronizeKaraokeCues()
        }
        if keepsOneStep, edit.isOneStep { return true }
        pendingCueEdit = nil
        if edit.revisionID != nil, let job = fetchJob(uid: edit.jobUID) {
            let revisions = job.translationRevisions
            let uid = edit.jobUID
            // The disposable mirror follows committed SwiftData edits in order, including undo.
            enqueueCacheWrite { cache in try? cache.saveTranslationRevisions(revisions, jobUID: uid) }
        }
        refreshTheaterQCSlots()
        return true
    }

    func toggleCueBookmark(uid: UUID, undoManager: UndoManager? = nil) {
        guard let cue = fetchCue(uid: uid), flushPendingCueEdits() else { return }
        cue.isBookmarked.toggle()
        do {
            try container.mainContext.save()
        } catch {
            cue.isBookmarked.toggle()
            extractionErrorMessage = error.localizedDescription
            return
        }
        undoManager?.registerUndo(withTarget: self) { [weak self, weak undoManager] _ in
            self?.toggleCueBookmark(uid: uid, undoManager: undoManager)
        }
        undoManager?.setActionName("Bookmark Line")
    }

    func toggleCueTextApproval(uid: UUID, undoManager: UndoManager? = nil) {
        guard let cue = fetchCue(uid: uid), flushPendingCueEdits() else { return }
        cue.userApprovedText.toggle()
        do {
            try container.mainContext.save()
        } catch {
            cue.userApprovedText.toggle()
            extractionErrorMessage = error.localizedDescription
            return
        }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.toggleCueTextApproval(uid: uid, undoManager: undoManager)
        }
        undoManager?.setActionName("Approve Text")
    }

    func toggleCueTimingApproval(uid: UUID, undoManager: UndoManager? = nil) {
        guard let cue = fetchCue(uid: uid), flushPendingCueEdits() else { return }
        cue.userApprovedTiming.toggle()
        do {
            try container.mainContext.save()
        } catch {
            cue.userApprovedTiming.toggle()
            extractionErrorMessage = error.localizedDescription
            return
        }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.toggleCueTimingApproval(uid: uid, undoManager: undoManager)
        }
        undoManager?.setActionName("Approve Timing")
    }

    // MARK: - 12-21b Independent Per-Cue Text & Timing Locks (Atomic ⌘Z, Zero Cache/Fingerprint Churn)

    func toggleCueTextLock(uid: UUID, undoManager: UndoManager? = nil) {
        guard let cue = fetchCue(uid: uid) else { return }
        var next = cue.cueLocks
        if next.contains(.text) { next.remove(.text) } else { next.insert(.text) }
        setCueLocks(next, uid: uid, actionName: next.contains(.text) ? "Lock Cue Text" : "Unlock Cue Text", undoManager: undoManager)
    }

    func toggleCueTimingLock(uid: UUID, undoManager: UndoManager? = nil) {
        guard let cue = fetchCue(uid: uid) else { return }
        var next = cue.cueLocks
        if next.isTimingLocked { next.remove(.timing) } else { next.formUnion(.timing) }
        setCueLocks(next, uid: uid, actionName: next.isTimingLocked ? "Lock Cue Timing" : "Unlock Cue Timing", undoManager: undoManager)
    }

    func setCueLocks(_ locks: CueLockFlags, uid: UUID, actionName: String = "Update Cue Locks", undoManager: UndoManager? = nil) {
        guard let cue = fetchCue(uid: uid), flushPendingCueEdits() else { return }
        let previous = cue.cueLocks
        guard previous != locks else { return }
        cue.cueLocks = locks
        do {
            try container.mainContext.save()
        } catch {
            cue.cueLocks = previous
            extractionErrorMessage = error.localizedDescription
            return
        }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.setCueLocks(previous, uid: uid, actionName: actionName, undoManager: undoManager)
        }
        undoManager?.setActionName(actionName)
    }

    /// Atomically updates start/end timestamps across one or more SwiftData cues with full `⌘Z` undo/redo.
    /// Respects independent `.startTime` / `.endTime` cue locks and records `lastBatchSkippedLockedCount`.
    @discardableResult
    func applyBatchCueTimings(
        _ updates: [(uid: UUID, startMs: Int, endMs: Int)],
        actionName: String,
        undoManager: UndoManager? = nil
    ) -> Int {
        guard !updates.isEmpty, flushPendingCueEdits() else { return 0 }
        var previousSnapshots: [(uid: UUID, startMs: Int, endMs: Int, modified: Bool)] = []
        previousSnapshots.reserveCapacity(updates.count)
        var skippedLocked = 0

        for item in updates {
            guard let cue = fetchCue(uid: item.uid) else { continue }
            let locks = cue.cueLocks
            let wantsStart = item.startMs != cue.startMs
            let wantsEnd = item.endMs != cue.endMs
            let blockedStart = wantsStart && !locks.canMutateStart
            let blockedEnd = wantsEnd && !locks.canMutateEnd
            if blockedStart || blockedEnd {
                skippedLocked += 1
            }
            let targetStart = locks.canMutateStart ? item.startMs : cue.startMs
            let targetEnd = locks.canMutateEnd ? item.endMs : cue.endMs
            let clampedStart = max(0, min(359_999_999, targetStart))
            let clampedEnd = locks.canMutateEnd
                ? max(clampedStart + 100, min(360_000_000, targetEnd))
                : max(0, min(360_000_000, targetEnd))
            guard clampedStart < clampedEnd else { continue }
            guard cue.startMs != clampedStart || cue.endMs != clampedEnd else { continue }
            previousSnapshots.append((cue.uid, cue.startMs, cue.endMs, cue.userModifiedTiming))
            cue.startMs = clampedStart
            cue.endMs = clampedEnd
            cue.userModifiedTiming = true
        }
        lastBatchSkippedLockedCount = skippedLocked
        guard !previousSnapshots.isEmpty else { return 0 }

        do {
            try container.mainContext.save()
        } catch {
            for snap in previousSnapshots {
                if let cue = fetchCue(uid: snap.uid) {
                    cue.startMs = snap.startMs
                    cue.endMs = snap.endMs
                    cue.userModifiedTiming = snap.modified
                }
            }
            extractionErrorMessage = error.localizedDescription
            return 0
        }

        registerBatchCueTimingUndo(previousSnapshots, actionName: actionName, undoManager: undoManager)
        return previousSnapshots.count
    }

    private func registerBatchCueTimingUndo(
        _ snapshots: [(uid: UUID, startMs: Int, endMs: Int, modified: Bool)],
        actionName: String,
        undoManager: UndoManager?
    ) {
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            guard model.flushPendingCueEdits() else { return }
            var redoSnapshots: [(uid: UUID, startMs: Int, endMs: Int, modified: Bool)] = []
            for snap in snapshots {
                guard let cue = model.fetchCue(uid: snap.uid) else { continue }
                redoSnapshots.append((cue.uid, cue.startMs, cue.endMs, cue.userModifiedTiming))
                cue.startMs = snap.startMs
                cue.endMs = snap.endMs
                cue.userModifiedTiming = snap.modified
            }
            try? model.container.mainContext.save()
            model.syncTimingFixerFromLinkedJobIfNeeded()
            if !redoSnapshots.isEmpty {
                model.registerBatchCueTimingUndo(redoSnapshots, actionName: actionName, undoManager: undoManager)
            }
        }
        undoManager?.setActionName(actionName)
    }
}
