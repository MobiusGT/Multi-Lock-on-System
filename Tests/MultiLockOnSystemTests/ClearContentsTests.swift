import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("17c Clear buttons", .serialized)
@MainActor
final class ClearContentsTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "mls-17c-clear-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let model: AppModel
    private let job: ExtractionJob
    private let other: ExtractionJob
    private let undo = UndoManager()

    init() throws {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        model.subCompareOnSessionMutated = nil
        job = ExtractionJob(title: "Episode 01", sourcePath: "/tmp/offline-01.sup", status: .completed)
        job.inputSourceKind = .pgsSup
        other = ExtractionJob(title: "Episode 02", sourcePath: "/tmp/offline-02.mkv", status: .completed)
        for episode in [job, other] {
            episode.cueCount = 3
            container.mainContext.insert(episode)
            for index in 1...3 {
                container.mainContext.insert(SubtitleCue(
                    jobUID: episode.uid, index: index, startMs: index * 2_000, endMs: index * 2_000 + 1_500,
                    engineAText: "Raw \(index)", engineBText: "", editedText: "\(episode.title) line \(index)"
                ))
            }
        }
        try container.mainContext.save()
        undo.groupsByEvent = false
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func cues(_ job: ExtractionJob) -> [SubtitleCue] { model.fetchCues(for: job.uid) }
    private func states(_ job: ExtractionJob) -> [CueEditState] { cues(job).map(CueEditState.init) }

    /// Clicks a Clear button. One ⌘Z must bring everything back and ⇧⌘Z must clear it again.
    private func checkUndo<State: Equatable>(_ name: String, _ state: () -> State, clear: () -> Void) {
        let before = state()
        undo.beginUndoGrouping()
        clear()
        undo.endUndoGrouping()
        let after = state(), changed = after != before
        #expect(changed && undo.undoActionName == name)
        undo.undo()
        let restored = state() == before
        #expect(restored && !undo.canUndo)
        undo.redo()
        let repeated = state() == after
        #expect(repeated)
        undo.undo()
        let restoredAgain = state() == before
        #expect(restoredAgain)
    }

    // MARK: - Queue and cues

    @Test("Clear Queue removes every episode with its cues, and leaves presets and source files alone")
    func queue() throws {
        let source = root.appending(path: "source.sup")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("source".utf8).write(to: source)
        job.sourcePath = source.path
        model.addPreset(name: "Kept")
        model.isBatchPausedRateLimited = true
        model.interruptedBatchJobUIDs = [other.uid]
        model.honorificsSourceMatches[job.uid] = HonorificsSourceMatchEngine().match(lines: ["Hi"], source: .bitmap)

        model.isBatchRunning = true
        #expect(model.clearQueue() == 0)
        model.isBatchRunning = false
        #expect(model.fetchJobs().count == 2)

        #expect(model.clearQueue() == 2)
        #expect(model.fetchJobs().isEmpty)
        #expect(try model.container.mainContext.fetchCount(FetchDescriptor<SubtitleCue>()) == 0)
        #expect(model.selectedJobUID == nil && !model.isBatchPausedRateLimited && model.interruptedBatchJobUIDs.isEmpty)
        #expect(model.honorificsSourceMatches.isEmpty)
        #expect(model.fetchPresets().map(\.name) == ["Kept"])
        #expect(FileManager.default.fileExists(atPath: source.path))
        #expect(model.clearQueue() == 0)
    }

    @Test("Clear Cues deletes one episode's cues, comes back with ⌘Z and leaves the other episode alone")
    func flaggedReview() {
        let untouched = states(other)
        cues(job)[1].userApprovedText = true
        model.selectedCueUID = cues(job)[0].uid
        checkUndo("Clear Cues", { self.states(self.job) }) {
            #expect(model.clearCues(for: job.uid, undoManager: undo) == 3)
            #expect(cues(job).isEmpty && job.cueCount == 0 && model.selectedCueUID == nil)
        }
        #expect(states(other) == untouched)
        #expect(cues(job).count == 3 && job.cueCount == 3)
    }

    @Test("Locked cues stay, whichever lock they have", arguments: [CueLockFlags.text, .startTime, .endTime])
    func lockedCues(lock: CueLockFlags) {
        cues(job)[1].cueLocks = lock
        let kept = states(job)[1]
        #expect(model.clearCues(for: job.uid, undoManager: nil) == 2)
        #expect(states(job) == [kept])
        #expect(model.lastBatchSkippedLockedCount == 1)
        #expect(model.clearCues(for: job.uid, undoManager: undo) == 0)
        #expect(!undo.canUndo)
    }

    @Test("Nothing clears an episode while it is being extracted")
    func busyEpisode() {
        model.extractionJobUID = job.uid
        #expect(model.clearCues(for: job.uid, undoManager: undo) == 0)
        #expect(cues(job).count == 3 && !undo.canUndo)
    }

    @Test("Clear Bitmap Session clears the decoded cues, or removes the source with them")
    func bitmapSession() {
        checkUndo("Clear Bitmap Session", { self.states(self.job) }) {
            model.clearCues(for: job.uid, name: "Clear Bitmap Session", undoManager: undo)
        }
        #expect(model.fetchJob(uid: job.uid)?.inputSourceKind == .pgsSup)

        let uid = job.uid, untouched = states(other)
        #expect(model.deleteJobAndCues(uid: uid))
        #expect(model.fetchJob(uid: uid) == nil && model.fetchCues(for: uid).isEmpty)
        #expect(states(other) == untouched)
    }

    // MARK: - Drafts

    private func draft(_ index: Int) -> AIDraftCueRow {
        AIDraftCueRow(
            id: "\(index)", index: index, startMs: index * 1_000, endMs: index * 1_000 + 900, sourceText: "待って",
            englishText: "Wait \(index)", romajiText: "matte", speakerLabel: "", confidence: .high
        )
    }

    @Test("Clear Drafts empties the mode on screen and keeps its source cues")
    func drafts() {
        model.aiDraftsImportedCues = [WorkerAIDraftCueInput(id: "1", index: 1, startMs: 1_000, endMs: 1_900, text: "待って")]
        model.aiDraftsRows = [draft(1), draft(2)]
        model.aiDraftsSelectedRowID = "2"
        let source = model.aiDraftsImportedCues, episode = states(job)
        checkUndo("Clear Drafts", { self.model.aiDraftsRows }) { model.clearDrafts(undoManager: undo) }
        #expect(model.aiDraftsSelectedRowID == "2")
        #expect(model.aiDraftsImportedCues == source && states(job) == episode)

        model.aiDraftsIsGenerating = true
        #expect(!model.canClearDrafts)
        model.clearDrafts(undoManager: undo)
        #expect(model.aiDraftsRows.count == 2)
    }

    @Test("Translated drafts clear without their source, and undo stops once a new source is loaded")
    func relayDrafts() {
        model.aiDraftsWorkspaceMode = .translateCC
        model.relayPrimaryCues = [RelaySourceCue(index: 1, startMs: 0, endMs: 900, rawText: "待って")]
        let item = RelayCueDraftItem(index: 1, startMs: 0, endMs: 900, originalCueText: "待って", translatedText: "Wait")
        model.relayDraftItems = [item]
        model.relaySelectedCueID = item.cueID
        model.aiDraftsRows = [draft(1)]
        let source = model.relayPrimaryCues
        checkUndo("Clear Drafts", { self.model.relayDraftItems }) { model.clearDrafts(undoManager: undo) }
        #expect(model.relayPrimaryCues == source && model.relaySelectedCueID == item.cueID)
        #expect(model.aiDraftsRows.count == 1)

        undo.beginUndoGrouping()
        model.clearDrafts(undoManager: undo)
        undo.endUndoGrouping()
        model.relayPrimaryCues = []
        undo.undo()
        #expect(model.relayDraftItems.isEmpty)
    }

    // MARK: - Sub Compare

    @Test("Clear Comparison keeps the anchor and its lines, keeps locked lines and undoes in one step")
    func comparison() throws {
        model.subCompareTracks = [0, 1].map { slot in
            SubCompareTrack(slotIndex: slot, label: "Track \(slot)", cues: [
                .init(index: 1, startMs: 1_000, endMs: 2_000, text: "First \(slot)"),
                .init(index: 2, startMs: 4_000, endMs: 6_000, text: "Second \(slot)"),
            ])
        }
        model.realignSubCompareTracks(autoEstimateOffsets: false)
        model.subCompareOriginalCCCues = [.init(index: 1, startMs: 1_000, endMs: 2_000, text: "待って")]
        model.subCompareOriginalCCSourceLabel = "JP CC"
        let ids = model.subCompareRows.map(\.id)
        model.updateSubCompareMasterText(rowID: ids[0], text: "Edited")
        model.updateSubCompareMasterText(rowID: ids[1], text: "Edited and locked")
        let last = try #require(model.subCompareRows.firstIndex { $0.id == ids[1] })
        model.subCompareRows[last].cueLocks = [.text]
        let anchorCues = model.subCompareTracks[0].cues, episode = states(job)

        struct Comparison: Equatable { let tracks: [SubCompareTrack], rows: [SubCompareRow], reference: [SubCompareCue], label: String? }
        checkUndo("Clear Comparison", {
            Comparison(tracks: self.model.subCompareTracks, rows: self.model.subCompareRows,
                       reference: self.model.subCompareOriginalCCCues, label: self.model.subCompareOriginalCCSourceLabel)
        }) {
            #expect(model.canClearSubComparison && model.clearSubComparison(undoManager: undo))
            #expect(model.subCompareTracks.map(\.label) == ["Track 0"] && model.subCompareTracks[0].cues == anchorCues)
            #expect(model.subCompareRows.map(\.masterText) == ["First 0", "Edited and locked"])
            #expect(model.subCompareRows.allSatisfy { $0.cells.count == 1 })
            #expect(model.subCompareOriginalCCCues.isEmpty && model.subCompareOriginalCCSourceLabel == nil)
            #expect(!model.canClearSubComparison)
        }
        #expect(states(job) == episode)

        model.isSubCompareBusy = true
        #expect(!model.clearSubComparison(undoManager: undo))
        #expect(model.subCompareTracks.count == 2)
    }

    // MARK: - Timing Fixer

    @Test("Clear Timing Queue unloads a job's lines without touching its cues, and ⌘Z loads them again")
    func timingQueue() {
        #expect(model.activeExportJob() != nil)
        #expect(model.loadTimingFixerFromActiveJob())
        let episodes = [states(job), states(other)]
        checkUndo("Clear Timing Queue", { self.model.timingFixerCues }) {
            model.clearTimingFixerQueue(undoManager: undo)
            #expect(model.timingFixerCues.isEmpty && model.timingFixerAuditResults.isEmpty)
            #expect(model.timingFixerSourceJobUID == nil && model.timingFixerVideoURL == nil)
        }
        #expect(model.timingFixerSourceJobUID != nil && model.timingFixerCues.count == 3)
        #expect([states(job), states(other)] == episodes)
        model.cancelTimingFixerBackgroundWork()
    }

    // MARK: - Karaoke

    @Test("Clear Karaoke removes the timed lines, keeps the lyrics, and earlier edits stay undoable")
    func karaoke() {
        model.karaokeLyricsText = "夜明けの空に"
        let line = KaraokeLine(index: 0, startMs: 0, endMs: 2_000, text: "夜明けの空に", romaji: "yoake no sora ni", syllables: [])
        model.applyKaraokeDocument(KaraokeDocument(songStartMs: 0, songEndMs: 90_000, warnings: ["Check it"], lines: [line]), mediaPath: "/tmp/a.mkv")
        undo.beginUndoGrouping()
        model.updateKaraokeLineTranslation(0, text: "Into the sky", undoManager: undo)
        undo.endUndoGrouping()
        let edited = model.karaokeDocument

        undo.beginUndoGrouping()
        model.clearKaraoke(undoManager: undo)
        undo.endUndoGrouping()
        #expect(undo.undoActionName == "Clear Karaoke")
        #expect(model.karaokeDocument == nil && model.karaokeWarnings.isEmpty)
        #expect(model.karaokeLyricsText == "夜明けの空に")
        undo.undo()
        #expect(model.karaokeDocument == edited && model.karaokeWarnings.contains("Check it"))
        #expect(model.karaokeDocumentMediaPath == "/tmp/a.mkv" && model.karaokeSelectedLineIndex == 0)
        undo.undo()
        #expect(model.karaokeDocument?.lines.first?.translation == line.translation)
        undo.redo()
        undo.redo()
        #expect(model.karaokeDocument == nil)

        model.applyKaraokeDocument(KaraokeDocument(lines: [line]), mediaPath: nil)
        undo.undo()
        #expect(model.karaokeDocument?.lines == [line])
    }

    // MARK: - Presets & Glossary

    @Test("Clear Custom Entries removes what the user made and never a built-in preset")
    func customEntries() throws {
        model.addPreset(name: "Show A")
        let show = try #require(model.selectedPresetUID)
        model.addPreset(name: "Show B")
        for uid in model.fetchPresets().map(\.uid) {
            model.addGlossaryEntry(term: "Akari", to: uid)
            model.addGlossaryEntry(term: "Nightjar", to: uid)
        }
        let pipelines = PipelinePreset.allCases, configuration = model.engines.configuration
        func terms() -> [String: [String]] {
            Dictionary(uniqueKeysWithValues: model.fetchPresets().map { ($0.name, $0.glossaryEntries.map(\.term)) })
        }
        checkUndo("Clear Custom Entries", terms) {
            model.clearCustomEntries(glossaryOf: show, undoManager: undo)
            #expect(terms() == ["Show A": [], "Show B": ["Akari", "Nightjar"]])
        }
        checkUndo("Clear Custom Entries", terms) {
            model.clearCustomEntries(glossaryOf: nil, undoManager: undo)
            #expect(model.fetchPresets().isEmpty)
        }
        #expect(PipelinePreset.allCases == pipelines && model.engines.configuration == configuration)
        #expect(cues(job).count == 3)
    }

    // MARK: - Theater QC

    @Test("Clear QC Notes empties the notes and their file for one episode, and undoes in one step")
    func qcNotes() async throws {
        model.openTheaterQC(scope: .job(other.uid))
        let session = try #require(model.theaterQC)
        for _ in 0..<400 where !session.notesLoaded { try await Task.sleep(for: .milliseconds(10)) }
        let store = session.store, otherStore = model.theaterQCStore(for: .job(job.uid))
        let notes = [1, 2, 3].map { TheaterQCNote(timestampMs: $0 * 1_000, note: "Note \($0)") }
        for note in notes { try store.append(note) }
        try otherStore.append(notes[0])
        session.notes = notes

        checkUndo("Clear QC Notes", { session.notes.map(\.id) }) {
            model.clearTheaterQCNotes(undoManager: undo)
            #expect(session.notes.isEmpty)
        }
        await model.waitForCacheWrites()
        #expect(try store.load().map(\.note) == ["Note 1", "Note 2", "Note 3"])
        model.clearTheaterQCNotes(undoManager: nil)
        await model.waitForCacheWrites()
        #expect(try store.load().isEmpty)
        #expect(try otherStore.load().count == 1)
        #expect(cues(other).count == 3)
        model.closeTheaterQC()
        await model.theaterQCTeardownTask?.value
    }
}
