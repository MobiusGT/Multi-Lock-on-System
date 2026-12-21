import Foundation
@testable import MultiLockOnSystem
import MultiLockOnSystemKit
import SwiftData
import Testing

@Suite("14b ZGMFX internal cue history")
struct ZGMFXImportTests {
    @Test("A2-22 import retains evidence, chapters and locked records and rolls back a failed save", arguments: [false, true])
    @MainActor func completeHistory(_ matchingID: Bool) throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let schema = Schema([ExtractionJob.self, SubtitleCue.self, ShowPreset.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        let job = ExtractionJob(title: "Episode", sourcePath: "")
        let cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 0, endMs: 800, engineAText: "A",
                              engineBText: "B", editedText: "edited", isItalic: true, sttOriginal: "STT", cropFilename: "one.png")
        cue.sttEnglish = "evidence"
        cue.sttRomanized = "romaji"
        cue.sttSpeakerLabel = "Lead"
        cue.stage2Confidence = 0.37
        cue.effectiveCropRectJSON = "{\"x\":0.123}"
        cue.userApprovedText = true
        cue.userApprovedTiming = true
        cue.isBookmarked = true
        cue.typesetCategory = "Title"
        cue.textColorHex = "FFFFFF"
        cue.qaNote = "Check"
        let locked = SubtitleCue(jobUID: job.uid, index: 2, startMs: 1100, endMs: 2000, engineAText: "lock",
                                 engineBText: "", editedText: "protected")
        locked.cueLocks = .all
        job.probedChapters = [.init(id: 1, title: "Local", startMs: 0, endMs: 2000)]
        job.cueCount = 2
        container.mainContext.insert(job)
        container.mainContext.insert(cue)
        container.mainContext.insert(locked)
        try container.mainContext.save()
        let chapters = job.probedChapters
        func snapshot() -> [CueEditState] { model.fetchCues(for: job.uid).map(CueEditState.init) }
        let before = snapshot()
        let incoming = ZGMFXCueSheet(cues: [
            .init(id: matchingID ? cue.uid : UUID(), index: 1, startMs: 0, endMs: 900, text: "new"),
            .init(id: locked.uid, index: 2, startMs: 1000, endMs: 2000, text: "must skip"),
        ], chapters: [.init(id: 2, title: "Imported", startMs: 0, endMs: 2000)])
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.beforeModelSave = { throw CocoaError(.fileWriteUnknown) }
        #expect(throws: CocoaError.self) { try model.replaceZGMFXCues(incoming, for: job.uid, undoManager: undo) }
        #expect(snapshot() == before && job.probedChapters == chapters && !undo.canUndo)
        model.beforeModelSave = nil
        undo.beginUndoGrouping()
        try model.replaceZGMFXCues(incoming, for: job.uid, undoManager: undo)
        undo.endUndoGrouping()
        let after = snapshot()
        #expect(model.lastBatchSkippedLockedCount == 1)
        #expect(after.count == 2 && after.first?.record.uid == incoming.cues[0].id && after.last == before.last)
        #expect(after.first?.record.editedText == "new")
        #expect(job.probedChapters == incoming.chapters)
        undo.undo()
        #expect(snapshot() == before && job.probedChapters == chapters && !undo.canUndo)
        undo.redo()
        #expect(snapshot() == after && job.probedChapters == incoming.chapters)
        undo.undo()
        #expect(snapshot() == before && job.probedChapters == chapters)
    }
}
