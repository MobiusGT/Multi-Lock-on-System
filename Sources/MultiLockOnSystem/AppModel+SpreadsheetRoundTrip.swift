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
    func spreadsheetCueInputs(for scope: CheckpointScope) async throws -> [SpreadsheetCueInput] {
        guard flushPendingCueEdits() else { throw CocoaError(.fileWriteUnknown) }
        let projectID: UUID
        switch scope {
        case .job(let id), .subCompareSession(let id):
            projectID = id
        }
        let notesByCue = Dictionary(
            grouping: try await readNotes(translatorNotesStore(for: projectID)),
            by: \.cueID
        )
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
                    notes: notesByCue[cue.uid] ?? [],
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
                    notes: notesByCue[row.id] ?? [],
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
        let cues = try await spreadsheetCueInputs(for: scope)
        try await BackgroundIO.run {
            try SpreadsheetRoundTripEngine.export(cues: cues, format: format, to: url, options: options)
        }
    }

    /// Parses and plans a `.csv` or `.xlsx` re-import off `@MainActor` without mutating any cue.
    func inspectSpreadsheet(
        at url: URL,
        for scope: CheckpointScope
    ) async throws -> SpreadsheetImportPlan {
        let currentCues = try await spreadsheetCueInputs(for: scope)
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
    private struct SpreadsheetState {
        var notes: [TranslatorNoteRecord]
        var expected: [UUID: SpreadsheetCueInput] = [:]
        var text: [UUID: (String, Bool)] = [:]
        var rows: [SubCompareRow]?
    }

    @discardableResult
    func applySpreadsheetImport(_ plan: SpreadsheetApplyPlan, scope: CheckpointScope, undoManager: UndoManager?) async -> Int {
        guard flushPendingCueEdits() else { return 0 }
        let id: UUID
        switch scope {
        case .job(let uid), .subCompareSession(let uid): id = uid
        }
        let epoch = subCompareUndoEpoch
        lastBatchSkippedLockedCount = plan.skippedLockedCount
        lastBatchSkippedStaleCount = plan.skippedStaleCount
        do {
            let notes = try await readNotes(translatorNotesStore(for: id))
            guard flushPendingCueEdits() else { return 0 }
            let live = Dictionary(currentCheckpointCues(for: scope).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let byCue = Dictionary(grouping: notes.filter { $0.visibility != .hiddenInternal }, by: \.cueID)
            let stale = Set(plan.expectedCues.compactMap { uid, expected -> UUID? in
                guard let cue = live[uid], cue.text == expected.currentText,
                      cue.startMs == expected.startMs, cue.endMs == expected.endMs,
                      (byCue[uid] ?? []) == expected.notes else { return uid }
                return nil
            })
            lastBatchSkippedStaleCount = plan.skippedStaleCount + stale.count
            if lastBatchSkippedStaleCount > 0 {
                extractionErrorMessage = "Skipped \(lastBatchSkippedStaleCount) cues edited after the spreadsheet preview."
            }
            let eligible = plan.expectedCues.filter { !stale.contains($0.key) }
            let updates = plan.noteUpdates.filter { !stale.contains($0.cueID) }
            var previous = SpreadsheetState(notes: notes, expected: eligible)
            var next = SpreadsheetState(notes: Self.applyingSpreadsheetNoteUpdates(updates, to: notes))
            var count = next.notes == previous.notes ? 0 : 1
            switch scope {
            case .job:
                for cue in fetchCues(for: id) {
                    guard !stale.contains(cue.uid), let text = plan.textUpdatesByCueID[cue.uid], text != cue.editedText else { continue }
                    guard cue.cueLocks.canMutateText else { lastBatchSkippedLockedCount += 1; continue }
                    previous.text[cue.uid] = (cue.editedText, cue.userModifiedText)
                    next.text[cue.uid] = (text, true)
                    count += 1
                }
            case .subCompareSession:
                guard subCompareSessionID == id, subCompareUndoEpoch == epoch else { return 0 }
                var rows = subCompareRows
                for i in rows.indices {
                    guard !stale.contains(rows[i].id), let text = plan.textUpdatesByCueID[rows[i].id], text != rows[i].masterText else { continue }
                    guard rows[i].cueLocks.canMutateText else { lastBatchSkippedLockedCount += 1; continue }
                    rows[i].masterText = text
                    rows[i].userModifiedText = true
                    count += 1
                }
                previous.rows = subCompareRows
                next.rows = rows
            }
            guard count > 0 else { return 0 }
            try await commitSpreadsheet(next, from: previous, id: id, epoch: epoch)
            let sessionBound = previous.rows != nil
            registerNoteUndo(name: "Import Spreadsheet Translations", manager: undoManager, isCurrent: { model in
                !sessionBound || (id == model.subCompareSessionID && epoch == model.subCompareUndoEpoch)
            }) { [previous, next] model, undo in
                try await model.commitSpreadsheet(undo ? previous : next, from: undo ? next : previous, id: id, epoch: epoch)
            }
            return count
        } catch {
            extractionErrorMessage = error.localizedDescription
            return 0
        }
    }

    private func commitSpreadsheet(_ next: SpreadsheetState, from previous: SpreadsheetState,
                                   id: UUID, epoch: UInt64) async throws {
        func checkSession() throws {
            if previous.rows != nil && (id != subCompareSessionID || epoch != subCompareUndoEpoch) {
                throw CocoaError(.userCancelled)
            }
        }
        try checkSession()
        try await replaceTranslatorNotes(next.notes, previous: previous.notes, projectID: id) {
            try checkSession()
            guard flushPendingCueEdits() else { throw CocoaError(.fileWriteUnknown) }
            if let rows = next.rows {
                guard subCompareRows == previous.rows else { throw CocoaError(.fileWriteFileExists) }
                if rows != subCompareRows { restoreSubCompareMasterRows(rows) }
            } else {
                let cues = Dictionary(fetchCues(for: id).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
                for (uid, expected) in previous.expected {
                    guard let cue = cues[uid], cue.editedText == expected.currentText,
                          cue.startMs == expected.startMs, cue.endMs == expected.endMs else {
                        lastBatchSkippedStaleCount += 1
                        throw CocoaError(.fileWriteFileExists)
                    }
                }
                for (uid, state) in previous.text {
                    guard let cue = cues[uid], cue.editedText == state.0, cue.cueLocks.canMutateText else {
                        throw CocoaError(.fileWriteFileExists)
                    }
                }
                func apply(_ state: SpreadsheetState) {
                    for (uid, value) in state.text {
                        cues[uid]?.editedText = value.0
                        cues[uid]?.userModifiedText = value.1
                    }
                }
                apply(next)
                do { try saveEditedModels() }
                catch { apply(previous); throw error }
                invalidateExportContext()
                syncMenuState()
            }
        }
    }

    private static func applyingSpreadsheetNoteUpdates(
        _ updates: [SpreadsheetNoteUpdate], to existing: [TranslatorNoteRecord]
    ) -> [TranslatorNoteRecord] {
        var next = existing
        for update in updates {
            let text = TranslatorNoteRecord.sanitizedNoteText(update.updatedNote)
            if let i = next.firstIndex(where: {
                $0.id == update.noteID && $0.cueID == update.cueID && $0.visibility != .hiddenInternal
            }) {
                if text.isEmpty { next.remove(at: i) }
                else {
                    next[i].noteText = text
                    next[i].updatedAtMs = EpisodeCheckpoint.milliseconds(since1970: .now)
                }
            } else if !text.isEmpty {
                let suggestedID = update.noteID ?? UUID()
                let id = next.contains { $0.id == suggestedID } ? UUID() : suggestedID
                next.append(TranslatorNoteRecord(id: id, cueID: update.cueID, startMs: update.startMs, endMs: update.endMs,
                                                 noteText: text, visibility: update.visibility))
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
        let uid: UUID? = if case .job(let id) = scope { id } else { nil }
        let run = activity("Export Spreadsheet", page: uid == nil ? .subCompare : .sttCompare, jobUID: uid)
        _ = run.task { [self] in
            do {
                try await exportSpreadsheet(for: scope, format: format, to: url)
                projectArchiveNotice = ProjectArchiveNotice(
                    title: "Spreadsheet Exported",
                    message: "Saved \(url.lastPathComponent).",
                    isError: false
                )
            } catch {
                run.fail(error)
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
