import Foundation
import MultiLockOnSystemKit
import SwiftData

/// Keep internal evidence, including the exact serialized geometry that interchange formats normalize.
struct CueEditState: Equatable {
    let record: ArchivedSubtitleCue
    let crop: String
    let bounds: String
    let visionDraft: Bool
    let frameTiming: String
    let importedASS: String?
    let songSection: String

    init(_ cue: SubtitleCue) {
        record = ArchivedSubtitleCue(record: cue)
        crop = cue.effectiveCropRectJSON
        bounds = cue.typesetBoundsJSON
        visionDraft = cue.visionDraft
        frameTiming = cue.frameTimingRaw
        importedASS = cue.importedASSStateJSON
        songSection = cue.songSectionRaw
    }

    var uid: UUID { record.uid }

    /// The same cue apart from its number, which changes when a line somewhere before it comes or goes.
    func isUnchanged(from other: Self) -> Bool {
        var numbered = record
        numbered.index = other.record.index
        return numbered == other.record && crop == other.crop && bounds == other.bounds
            && visionDraft == other.visionDraft && frameTiming == other.frameTiming
            && importedASS == other.importedASS && songSection == other.songSection
    }

    func makeCue() -> SubtitleCue {
        let cue = SubtitleCue(archived: record)
        restoreEvidence(on: cue)
        return cue
    }

    func install(on cue: SubtitleCue) {
        cue.restoreFields(from: record)
        restoreEvidence(on: cue)
    }

    private func restoreEvidence(on cue: SubtitleCue) {
        cue.visionDraft = visionDraft
        cue.frameTimingRaw = frameTiming
        cue.importedASSStateJSON = importedASS
        cue.songSectionRaw = songSection
        cue.effectiveCropRectJSON = crop
        cue.typesetBoundsJSON = bounds
    }
}

struct CueBatchState {
    struct ImportedDocumentSnapshot: Equatable {
        let json: String?
        let summary: String
        let media: AttachedMedia
    }

    /// Only fields attachment and applyProbedInfo can change. Leave unrelated job settings alone.
    struct AttachedMedia: Equatable {
        let sourcePath: String
        let videoWidth: Int
        let videoHeight: Int
        let videoCodec: String
        let sampleAspectRatio: String
        let displayAspectRatio: String
        let durationSeconds: Double
        let frameRate: Double
        let enableAudioCrossCheck: Bool
        let isAudioTrackManuallyPinned: Bool
        let selectedAudioTrackIndex: Int
        let selectedAudioTrackLabel: String
        let selectedSubtitleTrackIndex: Int
        let selectedSubtitleLanguage: String?
        let selectedSubtitleCodec: String
        let dvdSubtitleTrackLabel: String
        let hasOrderedChapters: Bool
        let resolution: String
        let descriptor: String?
        let audio: String
        let subtitles: String
        let chapters: String

        init(_ job: ExtractionJob) {
            sourcePath = job.sourcePath
            videoWidth = job.videoWidth
            videoHeight = job.videoHeight
            videoCodec = job.videoCodec
            sampleAspectRatio = job.sampleAspectRatio
            displayAspectRatio = job.displayAspectRatio
            durationSeconds = job.durationSeconds
            frameRate = job.frameRate
            enableAudioCrossCheck = job.enableAudioCrossCheck
            isAudioTrackManuallyPinned = job.isAudioTrackManuallyPinned
            selectedAudioTrackIndex = job.selectedAudioTrackIndex
            selectedAudioTrackLabel = job.selectedAudioTrackLabel
            selectedSubtitleTrackIndex = job.selectedSubtitleTrackIndex
            selectedSubtitleLanguage = job.selectedSubtitleLanguage
            selectedSubtitleCodec = job.selectedSubtitleCodec
            dvdSubtitleTrackLabel = job.dvdSubtitleTrackLabel
            hasOrderedChapters = job.hasOrderedChapters
            resolution = job.videoResolution
            descriptor = job.mediaSourceDescriptorJSON
            audio = job.probedAudioTracksJSON
            subtitles = job.probedSubtitleTracksJSON
            chapters = job.probedChaptersJSON
        }

        func install(on job: ExtractionJob) {
            job.videoResolution = resolution
            job.mediaSourceDescriptorJSON = descriptor
            job.probedAudioTracksJSON = audio
            job.probedSubtitleTracksJSON = subtitles
            job.probedChaptersJSON = chapters
            job.sourcePath = sourcePath
            job.videoWidth = videoWidth
            job.videoHeight = videoHeight
            job.videoCodec = videoCodec
            job.sampleAspectRatio = sampleAspectRatio
            job.displayAspectRatio = displayAspectRatio
            job.durationSeconds = durationSeconds
            job.frameRate = frameRate
            job.enableAudioCrossCheck = enableAudioCrossCheck
            job.isAudioTrackManuallyPinned = isAudioTrackManuallyPinned
            job.selectedAudioTrackIndex = selectedAudioTrackIndex
            job.selectedAudioTrackLabel = selectedAudioTrackLabel
            job.selectedSubtitleTrackIndex = selectedSubtitleTrackIndex
            job.selectedSubtitleLanguage = selectedSubtitleLanguage
            job.selectedSubtitleCodec = selectedSubtitleCodec
            job.dvdSubtitleTrackLabel = dvdSubtitleTrackLabel
            job.hasOrderedChapters = hasOrderedChapters
        }
    }

    let jobID: UUID
    /// Deleted episodes whose lines are part of the change. `jobID` can be one of them.
    let leftovers: Set<UUID>
    var cues: [UUID: CueEditState]
    let chapters: String?
    let draft: Bool?
    let importedDocument: ImportedDocumentSnapshot?
    let selection: UUID?
    let insertedJob: ArchivedExtractionJob?
    let count: Int
    let flagged: Int

    init(_ job: ExtractionJob, cues: [SubtitleCue], selection: UUID? = nil, chapters: Bool = false,
         draft: Bool = false, importedDocument: Bool = false, inserted: Bool = false, leftovers: Set<UUID> = []) {
        jobID = job.uid
        self.leftovers = leftovers
        self.cues = Dictionary(cues.map { ($0.uid, CueEditState($0)) }, uniquingKeysWith: { first, _ in first })
        self.chapters = chapters ? job.probedChaptersJSON : nil
        self.draft = draft ? job.isAIDraft : nil
        self.importedDocument = importedDocument
            ? ImportedDocumentSnapshot(json: job.importedSubtitleDocumentJSON, summary: job.activeStageSummary, media: AttachedMedia(job))
            : nil
        self.selection = selection
        insertedJob = inserted ? ArchivedExtractionJob(record: job) : nil
        count = job.cueCount
        flagged = job.flaggedCount
    }

    /// Lines whose episode was deleted. `jobID` is the episode of one of them.
    init(leftoversOf jobID: UUID, and others: Set<UUID> = [], cues: [SubtitleCue], selection: UUID? = nil) {
        self.jobID = jobID
        leftovers = others.union([jobID])
        self.cues = Dictionary(cues.map { ($0.uid, CueEditState($0)) }, uniquingKeysWith: { first, _ in first })
        self.selection = selection
        (chapters, draft, importedDocument, insertedJob, count, flagged) = (nil, nil, nil, nil, 0, 0)
    }

    var isWithoutJob: Bool { leftovers.contains(jobID) }
    var episodes: Set<UUID> { leftovers.union([jobID]) }
}

extension UndoManager {
    /// Takes the steps of a sheet that has closed, after the steps of its window. A sheet has a history of its own, and nothing
    /// could reach it any more. Each step stays one step, and can be redone.
    func takeSteps(ofClosed sheet: UndoManager?, name: String) {
        guard let sheet, sheet !== self, sheet.canUndo else { return }
        // AppKit closes the group of the last event only later.
        let steps = sheet.undoCount + (sheet.groupingLevel > 0 ? 1 : 0), groups = groupsByEvent
        groupsByEvent = false
        defer { groupsByEvent = groups }
        // Only the last step tells its name.
        for step in 1...steps { register(sheet, undoes: true, name: step == steps ? sheet.undoActionName : name) }
    }

    private func register(_ sheet: UndoManager, undoes: Bool, name: String) {
        beginUndoGrouping()
        registerUndo(withTarget: self) { manager in
            undoes ? sheet.undo() : sheet.redo()
            manager.register(sheet, undoes: !undoes, name: name)
        }
        setActionName(name)
        endUndoGrouping()
    }
}

extension AppModel {
    /// Capture only the changed subset in history. Replaying it never regenerates inserted IDs.
    @discardableResult
    func finishCueBatch(
        _ previous: CueBatchState, name: String, manager: UndoManager?, created: Bool = false,
        afterCommit: () -> Void = {}
    ) -> Bool {
        let job = fetchJob(uid: previous.jobID)
        guard job != nil || previous.isWithoutJob else { return false }
        let cues = previous.episodes.flatMap { fetchCues(for: $0) }
        if let job {
            job.cueCount = cues.count { $0.jobUID == job.uid }
            job.flaggedCount = cues.count { $0.jobUID == job.uid && $0.isFlagged }
        }
        do { try saveEditedModels() }
        catch {
            container.mainContext.rollback()
            extractionErrorMessage = error.localizedDescription
            return false
        }
        var next = job.map {
            CueBatchState($0, cues: cues, selection: selectedCueUID, chapters: previous.chapters != nil,
                          draft: previous.draft != nil, importedDocument: previous.importedDocument != nil,
                          inserted: created, leftovers: previous.leftovers)
        } ?? CueBatchState(leftoversOf: previous.jobID, and: previous.leftovers, cues: cues, selection: selectedCueUID)
        var before = previous
        for (id, state) in previous.cues where state == next.cues[id] {
            before.cues[id] = nil
            next.cues[id] = nil
        }
        if !before.cues.isEmpty || !next.cues.isEmpty || previous.chapters != next.chapters
            || previous.draft != next.draft || previous.importedDocument != next.importedDocument {
            // Do not open an undo group until the save succeeded and there is a change.
            let needsGroup = manager.map { !$0.groupsByEvent && $0.groupingLevel == 0 } ?? false
            if needsGroup { manager?.beginUndoGrouping() }
            registerCueBatch(before, inverse: next, name: name, manager: manager)
            afterCommit()
            if needsGroup { manager?.endUndoGrouping() }
        } else {
            afterCommit()
        }
        invalidateExportContext()
        syncMenuState()
        return true
    }

    private func registerCueBatch(_ target: CueBatchState, inverse: CueBatchState, name: String, manager: UndoManager?) {
        manager?.registerUndo(withTarget: self) { [weak manager] model in
            guard model.flushPendingCueEdits() else { return }
            let context = model.container.mainContext
            var job = model.fetchJob(uid: target.jobID)
            if let inserted = target.insertedJob, job == nil {
                let restored = ExtractionJob(archived: inserted)
                context.insert(restored)
                job = restored
            }
            guard job != nil || target.isWithoutJob else { return }
            let live = Dictionary(
                target.episodes.flatMap { model.fetchCues(for: $0) }.map { ($0.uid, $0) }, uniquingKeysWith: { first, _ in first }
            )
            for id in inverse.cues.keys where target.cues[id] == nil {
                if let cue = live[id] { context.delete(cue) }
            }
            for (id, state) in target.cues {
                if let cue = live[id] { state.install(on: cue) }
                else { context.insert(state.makeCue()) }
            }
            if let job {
                if let chapters = target.chapters { job.probedChaptersJSON = chapters }
                if let draft = target.draft { job.isAIDraft = draft }
                if let importedDoc = target.importedDocument {
                    job.importedSubtitleDocumentJSON = importedDoc.json
                    job.activeStageSummary = importedDoc.summary
                    importedDoc.media.install(on: job)
                }
                job.cueCount = target.count
                job.flaggedCount = target.flagged
                if inverse.insertedJob != nil { context.delete(job) }
            }
            do { try model.saveEditedModels() }
            catch {
                context.rollback()
                model.extractionErrorMessage = error.localizedDescription
                return
            }
            if target.importedDocument != nil {
                model.frameTimelines[target.jobID] = nil
                model.estimatedFrames[target.jobID] = nil
                model.refreshMediaStatus(for: target.jobID)
                model.cacheRevision &+= 1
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
