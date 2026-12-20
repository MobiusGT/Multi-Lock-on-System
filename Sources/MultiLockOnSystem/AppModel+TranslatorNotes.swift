import Foundation
import MultiLockOnSystemKit

// MARK: - 12-21c-2 Cue-Attached Translator Notes (`Projects/<id>/translator_notes/notes.json`)

extension AppModel {
    func translatorNotesStore(for projectID: UUID) -> TranslatorNotesStore {
        projectStorage.project(projectID).translatorNotes
    }

    /// Cached notes for `projectID` (empty until loaded; call `ensureTranslatorNotesLoaded(for:)` on view appear).
    func translatorNotes(for projectID: UUID) -> [TranslatorNoteRecord] {
        _ = translatorNotesRevision
        return translatorNotesByProject[projectID] ?? []
    }

    /// Cached notes attached to a specific cue inside `projectID`.
    func translatorNotes(forCueID cueID: UUID, projectID: UUID) -> [TranslatorNoteRecord] {
        translatorNotes(for: projectID).filter { $0.cueID == cueID }
    }

    /// Synchronously loads and caches notes from `Projects/<id>/translator_notes/notes.json` (used by tests & export).
    @discardableResult
    func loadTranslatorNotesSync(for projectID: UUID) -> [TranslatorNoteRecord] {
        let store = translatorNotesStore(for: projectID)
        let loaded = (try? store.load()) ?? []
        translatorNotesByProject[projectID] = loaded
        return loaded
    }

    /// Loads translator notes off `@MainActor` for `projectID` and updates the in-memory cache.
    func ensureTranslatorNotesLoaded(for projectID: UUID) {
        guard translatorNotesByProject[projectID] == nil, translatorNotesLoadTasks[projectID] == nil else { return }
        let store = translatorNotesStore(for: projectID)
        translatorNotesLoadTasks[projectID] = Task { [weak self] in
            let loaded = await BackgroundIO.run { (try? store.load()) ?? [] }
            guard let self, !Task.isCancelled else { return }
            self.translatorNotesLoadTasks[projectID] = nil
            if self.translatorNotesByProject[projectID] == nil {
                self.translatorNotesByProject[projectID] = loaded
                self.translatorNotesRevision &+= 1
            }
        }
    }

    /// Adds or updates one cue-attached translator note under `Projects/<id>/translator_notes/notes.json`
    /// with atomic `⌘Z` undo/redo support. Never invalidates Stage 1–3.5 extraction caches.
    func upsertTranslatorNote(
        _ note: TranslatorNoteRecord,
        projectID: UUID,
        undoManager: UndoManager? = nil
    ) {
        let previous = translatorNotesByProject[projectID] ?? loadTranslatorNotesSync(for: projectID)
        var next = previous.filter { $0.id != note.id }
        var stamped = note
        stamped.updatedAtMs = EpisodeCheckpoint.milliseconds(since1970: .now)
        next.append(stamped)
        let ordered = TranslatorNotesStore.ordered(next)
        commitTranslatorNotes(
            ordered,
            previous: previous,
            projectID: projectID,
            actionName: previous.contains(where: { $0.id == note.id }) ? "Edit Translator Note" : "Add Translator Note",
            undoManager: undoManager
        )
    }

    /// Deletes one cue-attached translator note under `Projects/<id>/translator_notes/notes.json`
    /// with atomic `⌘Z` undo/redo support.
    func deleteTranslatorNote(
        id: UUID,
        projectID: UUID,
        undoManager: UndoManager? = nil
    ) {
        let previous = translatorNotesByProject[projectID] ?? loadTranslatorNotesSync(for: projectID)
        let next = previous.filter { $0.id != id }
        guard next.count != previous.count else { return }
        commitTranslatorNotes(
            next,
            previous: previous,
            projectID: projectID,
            actionName: "Delete Translator Note",
            undoManager: undoManager
        )
    }

    /// Persists a full translator-note list replacement synchronously to `Projects/<id>/translator_notes/notes.json`
    /// and updates reactive revisions without touching Stage 1–3.5 caches.
    func replaceTranslatorNotes(_ notes: [TranslatorNoteRecord], projectID: UUID) {
        let ordered = TranslatorNotesStore.ordered(notes)
        let store = translatorNotesStore(for: projectID)
        try? store.save(ordered)
        translatorNotesByProject[projectID] = ordered
        translatorNotesRevision &+= 1
        invalidateExportContext()
    }

    private func commitTranslatorNotes(
        _ next: [TranslatorNoteRecord],
        previous: [TranslatorNoteRecord],
        projectID: UUID,
        actionName: String,
        undoManager: UndoManager?
    ) {
        replaceTranslatorNotes(next, projectID: projectID)
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.commitTranslatorNotes(
                previous,
                previous: next,
                projectID: projectID,
                actionName: actionName,
                undoManager: undoManager
            )
        }
        undoManager?.setActionName(actionName)
    }
}
