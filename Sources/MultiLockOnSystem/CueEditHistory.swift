import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Keep internal evidence, including the exact serialized geometry that interchange formats normalize.
struct CueEditState: Equatable {
    let record: ArchivedSubtitleCue
    let crop: String
    let bounds: String

    init(_ cue: SubtitleCue) {
        record = ArchivedSubtitleCue(record: cue)
        crop = cue.effectiveCropRectJSON
        bounds = cue.typesetBoundsJSON
    }

    var uid: UUID { record.uid }

    func makeCue() -> SubtitleCue {
        let cue = SubtitleCue(archived: record)
        cue.effectiveCropRectJSON = crop
        cue.typesetBoundsJSON = bounds
        return cue
    }

    func install(on cue: SubtitleCue) {
        cue.restoreFields(from: record)
        cue.effectiveCropRectJSON = crop
        cue.typesetBoundsJSON = bounds
    }
}

struct CueBatchState {
    let jobID: UUID
    var cues: [UUID: CueEditState]
    let chapters: String?
    let draft: Bool?
    let selection: UUID?
    let insertedJob: ArchivedExtractionJob?
    let count: Int
    let flagged: Int

    init(_ job: ExtractionJob, cues: [SubtitleCue], selection: UUID? = nil, chapters: Bool = false,
         draft: Bool = false, inserted: Bool = false) {
        jobID = job.uid
        self.cues = Dictionary(cues.map { ($0.uid, CueEditState($0)) }, uniquingKeysWith: { first, _ in first })
        self.chapters = chapters ? job.probedChaptersJSON : nil
        self.draft = draft ? job.isAIDraft : nil
        self.selection = selection
        insertedJob = inserted ? ArchivedExtractionJob(record: job) : nil
        count = job.cueCount
        flagged = job.flaggedCount
    }
}

extension AppModel {
    /// Capture only the changed subset in history. Replaying it never regenerates inserted IDs.
    @discardableResult
    func finishCueBatch(_ previous: CueBatchState, name: String, manager: UndoManager?, created: Bool = false) -> Bool {
        guard let job = fetchJob(uid: previous.jobID) else { return false }
        let cues = fetchCues(for: job.uid)
        job.cueCount = cues.count
        job.flaggedCount = cues.count(where: \.isFlagged)
        do { try saveEditedModels() }
        catch {
            container.mainContext.rollback()
            extractionErrorMessage = error.localizedDescription
            return false
        }
        var next = CueBatchState(job, cues: cues, selection: selectedCueUID, chapters: previous.chapters != nil,
                                 draft: previous.draft != nil, inserted: created)
        var before = previous
        for (id, state) in previous.cues where state == next.cues[id] {
            before.cues[id] = nil
            next.cues[id] = nil
        }
        if !before.cues.isEmpty || !next.cues.isEmpty || previous.chapters != next.chapters || previous.draft != next.draft {
            registerCueBatch(before, inverse: next, name: name, manager: manager)
        }
        invalidateExportContext()
        syncMenuState()
        return true
    }

    private func registerCueBatch(_ target: CueBatchState, inverse: CueBatchState, name: String, manager: UndoManager?) {
        manager?.registerUndo(withTarget: self) { [weak manager] model in
            guard model.flushPendingCueEdits() else { return }
            let context = model.container.mainContext
            let existing = model.fetchJob(uid: target.jobID)
            let job: ExtractionJob
            if let inserted = target.insertedJob, existing == nil {
                job = ExtractionJob(archived: inserted)
                context.insert(job)
            } else if let existing { job = existing }
            else { return }
            let live = Dictionary(model.fetchCues(for: target.jobID).map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first })
            for id in inverse.cues.keys where target.cues[id] == nil {
                if let cue = live[id] { context.delete(cue) }
            }
            for (id, state) in target.cues {
                if let cue = live[id] { state.install(on: cue) }
                else { context.insert(state.makeCue()) }
            }
            if let chapters = target.chapters { job.probedChaptersJSON = chapters }
            if let draft = target.draft { job.isAIDraft = draft }
            job.cueCount = target.count
            job.flaggedCount = target.flagged
            if inverse.insertedJob != nil { context.delete(job) }
            do { try model.saveEditedModels() }
            catch {
                context.rollback()
                model.extractionErrorMessage = error.localizedDescription
                return
            }
            if target.selection != inverse.selection { model.selectedCueUID = target.selection }
            if inverse.insertedJob != nil { model.selectedJobUID = nil }
            if target.insertedJob != nil { model.selectedJobUID = target.jobID }
            model.invalidateExportContext()
            model.syncMenuState()
            model.registerCueBatch(inverse, inverse: target, name: name, manager: manager)
        }
        manager?.setActionName(name)
    }
}
