import CoreGraphics
import Foundation
import MultiLockOnSystemKit

// MARK: - 17b Theater QC Letterbox Bands & Inline Cue Editing

/// Where Theater QC shows the subtitles under review.
enum TheaterQCSubtitleLayout: String, CaseIterable, Identifiable {
    /// Beside the picture, so they never cover the burned-in text they are compared with.
    case bands
    /// On the picture, exactly as exported.
    case overlay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bands: "Bands"
        case .overlay: "Overlay"
        }
    }
}

/// The cue line being typed over in place.
struct TheaterQCInlineEdit: Equatable {
    let line: TheaterQCCueLine
    let position: TheaterSlotPosition
    /// Normalized video area the line covered, for the on-video editor.
    let area: CGRect?
    /// What the editor opened with. An unchanged commit adds no undo step.
    let original: String
    var text: String

    var cueID: UUID? { line.cueID }
}

extension AppModel {
    /// Bands compare extracted text with burned-in subtitles. Bitmap subtitles, discs and Sub Compare
    /// sessions have none on the picture, so they keep the full-frame overlay.
    func theaterQCDefaultLayout(for scope: TheaterQCScope) -> TheaterQCSubtitleLayout {
        guard case .job(let uid) = scope, fetchJob(uid: uid)?.inputSourceKind == .burnedInVideo else { return .overlay }
        return .bands
    }

    func setTheaterQCLayout(_ layout: TheaterQCSubtitleLayout) {
        guard let session = theaterQC, session.layout != layout, session.inlineEdit == nil else { return }
        session.layout = layout
        applyTheaterQCSubtitleState()
    }

    /// Rebuilds both live scripts after any cue edit, undo or redo while Theater QC is open.
    func refreshTheaterQCSlots() {
        guard let session = theaterQC, session.slots != nil || session.isPreparingSlots else { return }
        prepareTheaterQCSlots(session)
    }

    /// Writes only when the cues on screen change, so views never redraw per clock tick.
    func updateTheaterQCVisibleCues(atMs ms: Int? = nil) {
        guard let session = theaterQC else { return }
        let visible = TheaterQCEngine.visibleCues(
            atMs: ms ?? theaterQCPlayer.currentPlayheadMs(), in: session.activeSlot?.cues ?? []
        )
        guard session.visibleCues != visible else { return }
        session.visibleCues = visible
        if !visible.contains(where: { $0.id == session.refusedLockedCueID }) { session.refusedLockedCueID = nil }
    }

    // MARK: Inline Editor

    /// Pauses and opens the editor over `line`. Locked text, and Sub Compare's reference track, refuse.
    @discardableResult
    func beginTheaterQCInlineEdit(_ line: TheaterQCCueLine, area: CGRect? = nil) -> Bool {
        guard let session = theaterQC, session.draft == nil else { return false }
        if session.inlineEdit != nil, !commitTheaterQCInlineEdit() { return false }
        theaterQCPlayer.pause()
        session.refusedLockedCueID = nil

        guard let id = line.cueID, let locks = theaterQCLocks(for: id) else {
            showTheaterQCPill("This line can’t be edited here")
            return false
        }
        guard !(session.slots?.source == .masterReference && session.activePosition == .b) else {
            showTheaterQCPill("The reference track is read-only. Switch to Master to edit.")
            return false
        }
        guard locks.canMutateText else {
            session.refusedLockedCueID = id
            showTheaterQCPill("Text is locked. Unlock it in \(theaterQCUnlockPlace(session)) to edit.")
            return false
        }
        let text = line.text.replacingOccurrences(of: "\\N", with: "\n")
        session.inlineEdit = TheaterQCInlineEdit(
            line: line, position: session.activePosition, area: area, original: text, text: text
        )
        applyTheaterQCSubtitleState()
        return true
    }

    func cancelTheaterQCInlineEdit() {
        guard let session = theaterQC, session.inlineEdit != nil else { return }
        session.inlineEdit = nil
        applyTheaterQCSubtitleState()
    }

    /// Saves the open edit to the shown track as one undo step. Returns false when the editor stays open.
    @discardableResult
    func commitTheaterQCInlineEdit() -> Bool {
        guard let session = theaterQC, let edit = session.inlineEdit, let id = edit.cueID else { return false }
        let typed = edit.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed != edit.original.trimmingCharacters(in: .whitespacesAndNewlines) else {
            cancelTheaterQCInlineEdit()
            return true
        }
        guard !typed.isEmpty else {
            showTheaterQCPill("Subtitle text can’t be empty")
            return false
        }
        guard theaterQCLocks(for: id)?.canMutateText == true else {
            session.refusedLockedCueID = id
            cancelTheaterQCInlineEdit()
            showTheaterQCPill("Text is locked. Nothing was changed.")
            return true
        }
        // Keep the break style the cue already uses. The exporter writes either one as \N.
        let text = edit.line.text.contains("\\N") ? typed.replacingOccurrences(of: "\n", with: "\\N") : typed
        let saved = switch session.scope {
        case .job: saveTheaterQCJobText(text, cueID: id, edit: edit, session: session)
        case .subCompareSession: saveTheaterQCRowText(text, rowID: id, edit: edit, session: session)
        }
        guard saved else {
            showTheaterQCPill("Couldn’t save this edit")
            return false
        }
        session.inlineEdit = nil
        // Show the new text now. The rebuilt scripts replace it as soon as they are ready.
        session.slots?.setText(text, cueID: id, isSecondary: edit.line.isSecondary, at: edit.position)
        updateTheaterQCVisibleCues()
        applyTheaterQCSubtitleState()
        return true
    }

    // MARK: Find & Replace

    /// Saves an open edit, pauses and shows Find & Replace for the subtitles on screen.
    func openTheaterQCFindReplace() {
        guard let session = theaterQC, session.draft == nil, session.slots != nil else { return }
        if session.inlineEdit != nil, !commitTheaterQCInlineEdit() { return }
        theaterQCPlayer.pause()
        session.showsFindReplace = true
    }

    /// Goes to a cue picked in Find & Replace.
    func revealTheaterQCCue(_ id: UUID) {
        guard let session = theaterQC, let cue = session.slots?.a.cues.first(where: { $0.id == id }) else { return }
        session.showsFindReplace = false
        theaterQCPlayer.seek(toMs: cue.startMs, exact: true)
    }

    // MARK: Delete

    /// Deletes one line on screen as one `⌘Z` step, without a question and without pausing. A cue with two
    /// speakers on separate lines loses only the clicked one. Any lock refuses.
    @discardableResult
    func deleteTheaterQCLine(_ line: TheaterQCCueLine) -> Bool {
        guard let session = theaterQC, session.draft == nil else { return false }
        // The open editor is dropped with its own line and saved for any other.
        if let edit = session.inlineEdit {
            if edit.line.id == line.id { cancelTheaterQCInlineEdit() } else if !commitTheaterQCInlineEdit() { return false }
        }
        session.refusedLockedCueID = nil
        guard let id = line.cueID, let locks = theaterQCLocks(for: id) else {
            showTheaterQCPill("This line can’t be deleted here")
            return false
        }
        guard !(session.slots?.source == .masterReference && session.activePosition == .b) else {
            showTheaterQCPill("The reference track is read-only. Switch to Master to delete.")
            return false
        }
        guard locks.permits(structural: true) else {
            session.refusedLockedCueID = id
            showTheaterQCPill("This line is locked. Unlock it in \(theaterQCUnlockPlace(session)) to delete it.")
            return false
        }
        let span = session.activeSlot?.cues.first { $0.id == id }
        let keepsOtherLine = session.scope.isJob && span?.lines.count == 2
        let deleted: Bool
        if keepsOtherLine {
            deleted = deleteTheaterQCSpeaker(isSecondary: line.isSecondary, cueID: id, session: session)
        } else {
            switch session.scope {
            case .job:
                deleteCue(uid: id, undoManager: session.undoManager)
                deleted = fetchCue(uid: id) == nil
            case .subCompareSession:
                deleteSubCompareRow(rowID: id, undoManager: session.undoManager)
                deleted = !subCompareRows.contains { $0.id == id }
            }
        }
        guard deleted else {
            showTheaterQCPill("Couldn’t delete this line")
            return false
        }
        // Take it off the screen now. The rebuilt scripts follow as soon as they are ready.
        session.slots?.removeLine(cueID: id, isSecondary: keepsOtherLine ? line.isSecondary : nil)
        if !keepsOtherLine, let span, let loop = session.loopedCueRange, loop.contains(span.startMs), loop.contains(span.endMs) {
            session.loopedCueRange = nil
            theaterQCPlayer.clearABLoop()
        }
        updateTheaterQCVisibleCues()
        return true
    }

    /// Removes one speaker of a dual-speaker cue. The other keeps the cue and its times.
    private func deleteTheaterQCSpeaker(isSecondary: Bool, cueID: UUID, session: TheaterQCSession) -> Bool {
        guard flushPendingCueEdits(), let cue = fetchCue(uid: cueID), let job = fetchJob(uid: cue.jobUID) else { return false }
        let before = CueBatchState(job, cues: fetchCues(for: job.uid), selection: selectedCueUID)
        if !isSecondary { cue.editedText = cue.secondaryText }
        cue.secondaryText = ""
        cue.isDualSpeaker = false
        cue.userModifiedText = true
        return finishCueBatch(before, name: "Delete Line", manager: session.undoManager)
    }

    private func theaterQCUnlockPlace(_ session: TheaterQCSession) -> String {
        session.scope.isJob ? "Flagged Review" : "Sub Compare"
    }

    private func theaterQCLocks(for id: UUID) -> CueLockFlags? {
        switch theaterQC?.scope {
        case .job: fetchCue(uid: id)?.cueLocks
        case .subCompareSession: subCompareRows.first { $0.id == id }?.cueLocks
        case nil: nil
        }
    }

    /// `eng` and `enm` share one stored line. An `enm` edit is that line; an `eng` edit puts the
    /// honorifics it hides back, so the other track keeps them.
    private func theaterQCStoredText(
        _ text: String, original: HonorificsExportCue, edit: TheaterQCInlineEdit, session: TheaterQCSession
    ) -> String {
        guard session.slots?.source == .honorifics, edit.position == .a, !edit.line.isSecondary else { return text }
        return session.honorifics.sourceText(forEditedPlain: text, of: original)
    }

    private func saveTheaterQCJobText(
        _ text: String, cueID: UUID, edit: TheaterQCInlineEdit, session: TheaterQCSession
    ) -> Bool {
        guard flushPendingCueEdits(), let cue = fetchCue(uid: cueID), let job = fetchJob(uid: cue.jobUID) else { return false }
        let before = CueBatchState(job, cues: fetchCues(for: job.uid), selection: selectedCueUID)
        if edit.line.isSecondary {
            cue.secondaryText = text
        } else {
            let original = CueHonorificEvidence.exportCue(
                ExportableSubtitleCue(record: cue), id: cueID.uuidString, json: cue.sttHonorificsJSON
            )
            cue.editedText = theaterQCStoredText(text, original: original, edit: edit, session: session)
        }
        cue.userModifiedText = true
        return finishCueBatch(before, name: "Edit Subtitle Text", manager: session.undoManager)
    }

    private func saveTheaterQCRowText(
        _ text: String, rowID: UUID, edit: TheaterQCInlineEdit, session: TheaterQCSession
    ) -> Bool {
        guard let row = subCompareRows.first(where: { $0.id == rowID }) else { return false }
        let cue = ExportableSubtitleCue(
            index: row.rowIndex, startMs: row.masterStartMs, endMs: row.masterEndMs, text: row.masterText
        )
        let evidence = row.applicableHonorificEvidence
        let original = HonorificsExportCue(
            cue, englishWithHonorifics: evidence?.englishWithHonorifics, honorificSpans: evidence?.spans
        )
        updateSubCompareMasterText(
            rowID: rowID, text: theaterQCStoredText(text, original: original, edit: edit, session: session),
            undoManager: session.undoManager
        )
        return true
    }
}
