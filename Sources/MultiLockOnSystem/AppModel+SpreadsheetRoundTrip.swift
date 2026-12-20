import AppKit
import Foundation
import MultiLockOnSystemKit
import Observation
import UniformTypeIdentifiers

// MARK: - 12-21c-2 CSV & XLSX Round-Trip App Integration

/// Live state for one Spreadsheet (`.csv` / `.xlsx`) import preview & stale-conflict resolution sheet.
@Observable
final class SpreadsheetImportSession: Identifiable {
    let id = UUID()
    let scope: CheckpointScope
    let episodeTitle: String
    let sourceURL: URL

    var isLoading = true
    var plan: SpreadsheetImportPlan?
    var resolutions: [UUID: SpreadsheetConflictResolution] = [:]
    var excludedCueIDs: Set<UUID> = []
    var errorMessage: String?

    @ObservationIgnored var task: Task<Void, Never>?

    init(scope: CheckpointScope, episodeTitle: String, sourceURL: URL) {
        self.scope = scope
        self.episodeTitle = episodeTitle
        self.sourceURL = sourceURL
    }
}

extension AppModel {
    /// Active episode scope for Spreadsheet Round-Trip (prefers Sub Compare when active, else reviewed/selected job).
    var defaultSpreadsheetScope: CheckpointScope? {
        defaultCheckpointScope
    }

    /// Collects current live cues, locks, and attached translator notes for CSV/XLSX export or conflict comparison.
    func spreadsheetCueInputs(for scope: CheckpointScope) -> [SpreadsheetCueInput] {
        flushPendingCueEdits()
        let projectID: UUID
        switch scope {
        case .job(let id), .subCompareSession(let id):
            projectID = id
        }
        let notesByCue = Dictionary(
            grouping: loadTranslatorNotesSync(for: projectID),
            by: \.cueID
        )
        func combinedNote(for cueID: UUID) -> String {
            (notesByCue[cueID] ?? [])
                .map(\.noteText)
                .filter { !$0.isEmpty }
                .joined(separator: "\n")
        }

        switch scope {
        case .job(let jobUID):
            return fetchCues(for: jobUID).map { cue in
                let style = cue.isTypeset ? "Typeset" : (cue.zoneRaw == "top" ? "Top" : "Default")
                let source = !cue.sttOriginal.isEmpty ? cue.sttOriginal : cue.engineAText
                return SpreadsheetCueInput(
                    id: cue.uid,
                    index: cue.index,
                    startMs: cue.startMs,
                    endMs: cue.endMs,
                    speaker: cue.sttSpeakerLabel,
                    style: style,
                    isTypeset: cue.isTypeset,
                    sourceText: source,
                    currentText: cue.editedText,
                    translatorNote: combinedNote(for: cue.uid),
                    locks: cue.cueLocks
                )
            }
        case .subCompareSession(let sessionID):
            guard sessionID == subCompareSessionID else { return [] }
            return subCompareRows.map { row in
                SpreadsheetCueInput(
                    id: row.id,
                    index: row.rowIndex,
                    startMs: row.masterStartMs,
                    endMs: row.masterEndMs,
                    speaker: row.speakerLabel,
                    style: row.masterIsTopZone ? "Top" : "Default",
                    isTypeset: false,
                    sourceText: row.originalCC,
                    currentText: row.masterText,
                    translatorNote: combinedNote(for: row.id),
                    locks: row.cueLocks
                )
            }
        }
    }

    func spreadsheetLocksByCueID(for scope: CheckpointScope) -> [UUID: CueLockFlags] {
        switch scope {
        case .job(let jobUID):
            return Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0.cueLocks) }, uniquingKeysWith: { first, _ in first })
        case .subCompareSession(let sessionID):
            guard sessionID == subCompareSessionID else { return [:] }
            return Dictionary(subCompareRows.map { ($0.id, $0.cueLocks) }, uniquingKeysWith: { first, _ in first })
        }
    }

    /// Exports the active episode or Sub Compare session to `.csv` or `.xlsx` off `@MainActor`.
    func exportSpreadsheet(
        for scope: CheckpointScope,
        format: SpreadsheetFormat,
        to url: URL,
        options: SpreadsheetExportOptions = .default
    ) async throws {
        let cues = spreadsheetCueInputs(for: scope)
        try await BackgroundIO.run {
            try SpreadsheetRoundTripEngine.export(cues: cues, format: format, to: url, options: options)
        }
    }

    /// Parses and plans a `.csv` or `.xlsx` re-import off `@MainActor` without mutating any cue.
    func inspectSpreadsheet(
        at url: URL,
        for scope: CheckpointScope
    ) async throws -> SpreadsheetImportPlan {
        let currentCues = spreadsheetCueInputs(for: scope)
        return try await BackgroundIO.run {
            let parsed = try SpreadsheetRoundTripEngine.parseFile(at: url)
            return SpreadsheetRoundTripEngine.planImport(
                parsedRows: parsed.rows,
                currentCues: currentCues,
                format: parsed.format
            )
        }
    }

    /// Computes the live `CheckpointDiffResult` and `SpreadsheetApplyPlan` for the current import session choices.
    func buildSpreadsheetApplyPlan(for session: SpreadsheetImportSession) -> SpreadsheetApplyPlan? {
        guard let plan = session.plan else { return nil }
        let snapshots = currentCheckpointCues(for: session.scope)
        let locks = spreadsheetLocksByCueID(for: session.scope)
        let included: Set<UUID>? = session.excludedCueIDs.isEmpty
            ? nil
            : Set(plan.rows.compactMap(\.cueID).filter { !session.excludedCueIDs.contains($0) })
        return SpreadsheetRoundTripEngine.buildApplyPlan(
            plan: plan,
            currentSnapshots: snapshots,
            locksByCueID: locks,
            resolutions: session.resolutions,
            includedCueIDs: included
        )
    }

    /// Commits approved spreadsheet text edits and translator-note changes in ONE single atomic `⌘Z` step
    /// with full redo support, strictly respecting `CueLockFlags`.
    @discardableResult
    func applySpreadsheetImport(
        _ applyPlan: SpreadsheetApplyPlan,
        scope: CheckpointScope,
        undoManager: UndoManager?
    ) -> Int {
        flushPendingCueEdits()
        lastBatchSkippedLockedCount = applyPlan.skippedLockedCount

        let projectID: UUID
        switch scope {
        case .job(let id), .subCompareSession(let id):
            projectID = id
        }

        let previousNotes = translatorNotesByProject[projectID] ?? loadTranslatorNotesSync(for: projectID)
        let updatedNotes = Self.applyingSpreadsheetNoteUpdates(applyPlan.noteUpdates, to: previousNotes)
        let notesChanged = updatedNotes != previousNotes

        switch scope {
        case .job(let jobUID):
            return applyJobSpreadsheetImport(
                textUpdates: applyPlan.textUpdatesByCueID,
                previousNotes: previousNotes,
                updatedNotes: updatedNotes,
                notesChanged: notesChanged,
                jobUID: jobUID,
                undoManager: undoManager
            )
        case .subCompareSession(let sessionID):
            return applySubCompareSpreadsheetImport(
                textUpdates: applyPlan.textUpdatesByCueID,
                previousNotes: previousNotes,
                updatedNotes: updatedNotes,
                notesChanged: notesChanged,
                sessionID: sessionID,
                undoManager: undoManager
            )
        }
    }

    private struct SpreadsheetCueTextState {
        let cueID: UUID
        let text: String
        let userModifiedText: Bool
    }

    private func applyJobSpreadsheetImport(
        textUpdates: [UUID: String],
        previousNotes: [TranslatorNoteRecord],
        updatedNotes: [TranslatorNoteRecord],
        notesChanged: Bool,
        jobUID: UUID,
        undoManager: UndoManager?
    ) -> Int {
        let cues = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        var beforeStates: [SpreadsheetCueTextState] = []
        var afterStates: [SpreadsheetCueTextState] = []
        var extraSkippedLocked = 0

        for (cueID, newText) in textUpdates {
            guard let cue = cues[cueID] else { continue }
            guard cue.cueLocks.canMutateText else {
                extraSkippedLocked += 1
                continue
            }
            guard cue.editedText != newText else { continue }
            beforeStates.append(SpreadsheetCueTextState(cueID: cueID, text: cue.editedText, userModifiedText: cue.userModifiedText))
            afterStates.append(SpreadsheetCueTextState(cueID: cueID, text: newText, userModifiedText: true))
        }

        if extraSkippedLocked > 0 {
            lastBatchSkippedLockedCount += extraSkippedLocked
        }
        guard !beforeStates.isEmpty || notesChanged else { return 0 }

        commitJobSpreadsheetStates(
            targetStates: afterStates,
            inverseStates: beforeStates,
            targetNotes: updatedNotes,
            inverseNotes: previousNotes,
            notesChanged: notesChanged,
            jobUID: jobUID,
            undoManager: undoManager
        )
        return afterStates.count + (notesChanged ? 1 : 0)
    }

    private func commitJobSpreadsheetStates(
        targetStates: [SpreadsheetCueTextState],
        inverseStates: [SpreadsheetCueTextState],
        targetNotes: [TranslatorNoteRecord],
        inverseNotes: [TranslatorNoteRecord],
        notesChanged: Bool,
        jobUID: UUID,
        undoManager: UndoManager?
    ) {
        flushPendingCueEdits()
        let cues = Dictionary(fetchCues(for: jobUID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
        for state in targetStates {
            guard let cue = cues[state.cueID] else { continue }
            cue.editedText = state.text
            cue.userModifiedText = state.userModifiedText
        }
        if notesChanged {
            replaceTranslatorNotes(targetNotes, projectID: jobUID)
        }
        try? container.mainContext.save()
        invalidateExportContext()
        syncMenuState()

        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.commitJobSpreadsheetStates(
                targetStates: inverseStates,
                inverseStates: targetStates,
                targetNotes: inverseNotes,
                inverseNotes: targetNotes,
                notesChanged: notesChanged,
                jobUID: jobUID,
                undoManager: undoManager
            )
        }
        undoManager?.setActionName("Import Spreadsheet Translations")
    }

    private func applySubCompareSpreadsheetImport(
        textUpdates: [UUID: String],
        previousNotes: [TranslatorNoteRecord],
        updatedNotes: [TranslatorNoteRecord],
        notesChanged: Bool,
        sessionID: UUID,
        undoManager: UndoManager?
    ) -> Int {
        guard sessionID == subCompareSessionID else { return 0 }
        let beforeRows = subCompareRows
        var nextRows = beforeRows
        var changedCount = 0
        var extraSkippedLocked = 0

        for idx in nextRows.indices {
            let rowID = nextRows[idx].id
            guard let newText = textUpdates[rowID] else { continue }
            guard nextRows[idx].cueLocks.canMutateText else {
                extraSkippedLocked += 1
                continue
            }
            guard nextRows[idx].masterText != newText else { continue }
            nextRows[idx].masterText = newText
            nextRows[idx].userModifiedText = true
            changedCount += 1
        }
        if extraSkippedLocked > 0 {
            lastBatchSkippedLockedCount += extraSkippedLocked
        }
        guard changedCount > 0 || notesChanged else { return 0 }

        let epoch = subCompareUndoEpoch
        commitSubCompareSpreadsheetRows(
            targetRows: nextRows,
            inverseRows: beforeRows,
            rowsChanged: changedCount > 0,
            targetNotes: updatedNotes,
            inverseNotes: previousNotes,
            notesChanged: notesChanged,
            sessionID: sessionID,
            epoch: epoch,
            undoManager: undoManager
        )
        return changedCount + (notesChanged ? 1 : 0)
    }

    private func commitSubCompareSpreadsheetRows(
        targetRows: [SubCompareRow],
        inverseRows: [SubCompareRow],
        rowsChanged: Bool,
        targetNotes: [TranslatorNoteRecord],
        inverseNotes: [TranslatorNoteRecord],
        notesChanged: Bool,
        sessionID: UUID,
        epoch: UInt64,
        undoManager: UndoManager?
    ) {
        if rowsChanged, subCompareUndoEpoch == epoch, subCompareSessionID == sessionID {
            restoreSubCompareMasterRows(targetRows)
        }
        if notesChanged {
            replaceTranslatorNotes(targetNotes, projectID: sessionID)
        }
        undoManager?.registerUndo(withTarget: self) { [weak undoManager] model in
            model.commitSubCompareSpreadsheetRows(
                targetRows: inverseRows,
                inverseRows: targetRows,
                rowsChanged: rowsChanged,
                targetNotes: inverseNotes,
                inverseNotes: targetNotes,
                notesChanged: notesChanged,
                sessionID: sessionID,
                epoch: epoch,
                undoManager: undoManager
            )
        }
        undoManager?.setActionName("Import Spreadsheet Translations")
    }

    private static func applyingSpreadsheetNoteUpdates(
        _ updates: [SpreadsheetNoteUpdate],
        to existing: [TranslatorNoteRecord]
    ) -> [TranslatorNoteRecord] {
        guard !updates.isEmpty else { return existing }
        var next = existing
        for update in updates {
            let trimmed = TranslatorNoteRecord.sanitizedNoteText(update.updatedNote)
            if trimmed.isEmpty {
                next.removeAll { $0.cueID == update.cueID }
            } else if let idx = next.firstIndex(where: { $0.cueID == update.cueID }) {
                next[idx].noteText = trimmed
                next[idx].updatedAtMs = EpisodeCheckpoint.milliseconds(since1970: .now)
            } else {
                next.append(
                    TranslatorNoteRecord(
                        cueID: update.cueID,
                        startMs: update.startMs,
                        endMs: update.endMs,
                        noteText: trimmed,
                        visibility: .releaseNotesMarkdown
                    )
                )
            }
        }
        return TranslatorNotesStore.ordered(next)
    }

    // MARK: - Save & Open Panels

    func presentExportSpreadsheetPanel(scope requested: CheckpointScope? = nil, format: SpreadsheetFormat = .xlsx) {
        guard let scope = requested ?? defaultSpreadsheetScope else { return }
        let title: String = switch scope {
        case .job(let uid): fetchJob(uid: uid)?.title ?? "Subtitles"
        case .subCompareSession: subCompareSessionTitle
        }
        let stem = SubtitleExporter.baseFilenameStem(forVideoPath: "", fallbackTitle: title)
        let panel = NSSavePanel()
        panel.title = "Export Spreadsheet (\(format.title))"
        panel.message = "Save cues with stable UUIDs, baseline hashes, locks, and translator notes for external translation."
        panel.prompt = "Export"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowedContentTypes = [
            format == .csv ? .commaSeparatedText : (UTType(filenameExtension: "xlsx") ?? .data),
        ]
        panel.nameFieldStringValue = "\(stem)_translation.\(format.fileExtension)"
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension.lowercased() != format.fileExtension {
            url.appendPathExtension(format.fileExtension)
        }
        Task {
            do {
                try await exportSpreadsheet(for: scope, format: format, to: url)
                projectArchiveNotice = ProjectArchiveNotice(
                    title: "Spreadsheet Exported",
                    message: "Saved \(url.lastPathComponent).",
                    isError: false
                )
            } catch {
                projectArchiveNotice = ProjectArchiveNotice(
                    title: "Spreadsheet Export Failed",
                    message: error.localizedDescription,
                    isError: true
                )
            }
        }
    }

    func presentImportSpreadsheetPanel(scope requested: CheckpointScope? = nil) {
        guard let scope = requested ?? defaultSpreadsheetScope, spreadsheetImportSession == nil else { return }
        let title: String = switch scope {
        case .job(let uid): fetchJob(uid: uid)?.title ?? "Episode"
        case .subCompareSession: subCompareSessionTitle
        }
        let panel = NSOpenPanel()
        panel.title = "Import Spreadsheet (.csv / .xlsx)"
        panel.message = "Choose a CSV or Excel workbook to preview changes and resolve any stale conflicts before applying."
        panel.prompt = "Inspect"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [
            .commaSeparatedText,
            UTType(filenameExtension: "xlsx") ?? .data,
        ]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let session = SpreadsheetImportSession(scope: scope, episodeTitle: title, sourceURL: url)
        spreadsheetImportSession = session
        session.task = Task { [weak self, weak session] in
            guard let self, let session else { return }
            do {
                let plan = try await self.inspectSpreadsheet(at: url, for: scope)
                guard !Task.isCancelled, self.spreadsheetImportSession === session else { return }
                session.plan = plan
                // Safe default: stale conflicts default to Keep Current until explicitly resolved.
                for row in plan.staleConflictRows {
                    if let cueID = row.cueID {
                        session.resolutions[cueID] = .keepCurrent
                    }
                }
                session.isLoading = false
            } catch {
                guard !Task.isCancelled, self.spreadsheetImportSession === session else { return }
                session.errorMessage = error.localizedDescription
                session.isLoading = false
            }
        }
    }

    func closeSpreadsheetImportSession() {
        spreadsheetImportSession?.task?.cancel()
        spreadsheetImportSession = nil
    }
}
