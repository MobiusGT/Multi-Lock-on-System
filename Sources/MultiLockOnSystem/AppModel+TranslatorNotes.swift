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

    func saveEditedModels() throws {
        try beforeModelSave?()
        try container.mainContext.save()
    }

    func ensureTranslatorNotesLoaded(for projectID: UUID) {
        guard translatorNotesByProject[projectID] == nil, translatorNotesLoadTasks[projectID] == nil else { return }
        let store = translatorNotesStore(for: projectID)
        let read = readNotes
        translatorNotesLoadTasks[projectID] = Task { [weak self] in
            defer { if !Task.isCancelled { self?.translatorNotesLoadTasks[projectID] = nil } }
            do {
                let loaded = try await read(store)
                guard let self, !Task.isCancelled, translatorNotesByProject[projectID] == nil else { return }
                translatorNotesByProject[projectID] = loaded
                translatorNotesRevision &+= 1
            } catch {
                if !Task.isCancelled { self?.extractionErrorMessage = error.localizedDescription }
            }
        }
    }

    func upsertTranslatorNote(_ note: TranslatorNoteRecord, projectID: UUID, undoManager: UndoManager? = nil) async throws {
        let previous = try await readNotes(translatorNotesStore(for: projectID))
        var next = previous.filter { $0.id != note.id }
        var stamped = note
        stamped.updatedAtMs = EpisodeCheckpoint.milliseconds(since1970: .now)
        next.append(stamped)
        try await commitNoteEdit(TranslatorNotesStore.ordered(next), previous: previous, projectID: projectID,
                                 name: next.count > previous.count ? "Add Translator Note" : "Edit Translator Note",
                                 undoManager: undoManager)
    }

    func deleteTranslatorNote(id: UUID, projectID: UUID, undoManager: UndoManager? = nil) async throws {
        let previous = try await readNotes(translatorNotesStore(for: projectID))
        let next = previous.filter { $0.id != id }
        guard next.count != previous.count else { return }
        try await commitNoteEdit(next, previous: previous, projectID: projectID,
                                 name: "Delete Translator Note", undoManager: undoManager)
    }

    /// The synchronous model commit is the last step. Never suspend with dirty SwiftData records.
    func replaceTranslatorNotes(_ notes: [TranslatorNoteRecord], previous: [TranslatorNoteRecord], projectID: UUID,
                                commit: () throws -> Void) async throws {
        guard notesBeingSaved.insert(projectID).inserted else { throw CocoaError(.fileWriteFileExists) }
        defer { notesBeingSaved.remove(projectID) }
        let store = translatorNotesStore(for: projectID)
        let check = beforeNoteWrite
        let changed = notes != previous
        let existed = try await BackgroundIO.run {
            try Task.checkCancellation()
            guard try store.load() == previous else { throw CocoaError(.fileWriteFileExists) }
            let existed = FileManager.default.fileExists(atPath: store.notesURL.path)
            if changed {
                try check?()
                try store.save(notes)
            }
            return existed
        }
        do {
            try Task.checkCancellation()
            try commit()
        } catch {
            if changed {
                try await BackgroundIO.run {
                    if existed { try store.save(previous) }
                    else { try FileManager.default.removeItem(at: store.notesURL) }
                }
            }
            throw error
        }
        if changed {
            translatorNotesLoadTasks.removeValue(forKey: projectID)?.cancel()
            markProjectEdited()
            translatorNotesByProject[projectID] = notes
            translatorNotesRevision &+= 1
            invalidateExportContext()
        }
    }

    private func commitNoteEdit(_ next: [TranslatorNoteRecord], previous: [TranslatorNoteRecord], projectID: UUID,
                                name: String, undoManager: UndoManager?) async throws {
        try await replaceTranslatorNotes(next, previous: previous, projectID: projectID) {}
        registerNoteUndo(name: name, manager: undoManager) { model, undo in
            try await model.replaceTranslatorNotes(undo ? previous : next, previous: undo ? next : previous,
                                                   projectID: projectID) {}
        }
    }

    /// UndoManager captures the reciprocal synchronously. Serialize disk-backed callbacks, even on rapid redo.
    func registerNoteUndo(name: String, manager: UndoManager?, undo: Bool = true,
                          isCurrent: @escaping @MainActor (AppModel) -> Bool = { _ in true },
                          operation: @escaping @MainActor (AppModel, Bool) async throws -> Void) {
        manager?.registerUndo(withTarget: self) { [weak manager] model in
            guard isCurrent(model) else { return }
            let prior = model.noteUndoTask
            model.noteUndoTask = Task {
                await prior?.value
                do { try await operation(model, undo) }
                catch { model.extractionErrorMessage = error.localizedDescription }
            }
            model.registerNoteUndo(name: name, manager: manager, undo: !undo, isCurrent: isCurrent, operation: operation)
        }
        manager?.setActionName(name)
    }
}
