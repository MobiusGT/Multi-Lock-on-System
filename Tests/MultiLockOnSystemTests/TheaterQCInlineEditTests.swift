import AppKit
import Foundation
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("17b Theater QC bands and inline cue editing", .serialized)
@MainActor
final class TheaterQCInlineEditTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "mls-17b-theater-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let model: AppModel
    private let job: ExtractionJob
    private let cue: SubtitleCue
    private let undo = UndoManager()

    init() throws {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        job = ExtractionJob(title: "Episode", sourcePath: "/tmp/offline-episode.mkv")
        cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 1_000, endMs: 3_000,
                          engineAText: "", engineBText: "", editedText: "Akari-san, wait!")
        container.mainContext.insert(job)
        container.mainContext.insert(cue)
        container.mainContext.insert(SubtitleCue(
            jobUID: job.uid, index: 2, startMs: 4_000, endMs: 5_000, engineAText: "", engineBText: "", editedText: "Untouched"
        ))
        try container.mainContext.save()
        // Each edit must be its own step without an event loop to close groups.
        undo.groupsByEvent = false
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func open() async throws -> TheaterQCSession {
        model.openTheaterQC(scope: .job(job.uid))
        let session = try #require(model.theaterQC)
        session.undoManager = undo
        try await until { session.slots != nil }
        // A silent stand-in for the player, so no media is needed.
        model.theaterQCPlayer.setPreviewState(videoTitle: "episode.mkv", currentMs: 1_500, isPlaying: true)
        session.playerOpened = true
        model.installTheaterQCSlotsIfReady()
        return session
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<400 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    private func shown(_ session: TheaterQCSession, _ position: TheaterSlotPosition) -> String? {
        session.slots?.slot(position).cues.first { $0.id == cue.uid }?.text
    }

    private func edit(_ session: TheaterQCSession, to text: String) throws {
        let line = try #require(session.visibleCues.first?.lines.first)
        #expect(model.beginTheaterQCInlineEdit(line))
        session.inlineEdit?.text = text
        undo.beginUndoGrouping()
        model.commitTheaterQCInlineEdit()
        undo.endUndoGrouping()
    }

    @Test("Burned-in video opens with bands. Bitmap subtitles keep the overlay.")
    func layoutDefaults() async throws {
        #expect(model.theaterQCDefaultLayout(for: .job(job.uid)) == .bands)
        for kind in InputSourceKind.allCases where kind != .burnedInVideo {
            job.inputSourceKind = kind
            #expect(model.theaterQCDefaultLayout(for: .job(job.uid)) == .overlay)
        }
        job.inputSourceKind = .burnedInVideo
        #expect(model.theaterQCDefaultLayout(for: .subCompareSession(UUID())) == .overlay)

        let session = try await open()
        #expect(session.layout == .bands && session.showsBands)
        await model.theaterQCSubtitleTask?.value
        #expect(!model.theaterQCPlayer.liveASSOverrideVisible)
        model.setTheaterQCLayout(.overlay)
        await model.theaterQCSubtitleTask?.value
        #expect(!session.showsBands && model.theaterQCPlayer.liveASSOverrideVisible)
        model.closeTheaterQC()
    }

    @Test("An eng or enm edit pauses, updates that track and undoes in one step", arguments: [TheaterSlotPosition.a, .b])
    func commitAndUndo(position: TheaterSlotPosition) async throws {
        let session = try await open()
        #expect(shown(session, .a) == "Akari, wait!" && shown(session, .b) == "Akari-san, wait!")
        model.flipTheaterQCTrack(to: position)
        #expect(model.theaterQCPlayer.isPlaying)
        let revision = model.exportRevision

        try edit(session, to: position == .a ? "Akari, hold\non!" : "Akari-san, hold\non!")
        #expect(!model.theaterQCPlayer.isPlaying)
        #expect(session.inlineEdit == nil)
        #expect(cue.editedText == "Akari-san, hold\non!" && cue.userModifiedText)
        #expect(session.visibleCues.first?.text == (position == .a ? "Akari, hold\non!" : "Akari-san, hold\non!"))
        #expect(model.exportRevision != revision)
        // The rebuilt scripts carry the edit into both tracks, with an explicit break.
        try await until { session.slots?.a.script.contains("Akari, hold\\Non!") == true }
        #expect(session.slots?.b?.script.contains("Akari-san, hold\\Non!") == true)
        #expect(session.activePosition == position)

        #expect(undo.canUndo)
        undo.undo()
        #expect(cue.editedText == "Akari-san, wait!" && !cue.userModifiedText)
        #expect(!undo.canUndo && undo.canRedo)
        try await until { self.shown(session, .a) == "Akari, wait!" }
        undo.redo()
        #expect(cue.editedText == "Akari-san, hold\non!")
        #expect(undo.canUndo && !undo.canRedo)
        #expect(model.fetchCues(for: job.uid).count == 2)
        model.closeTheaterQC()
    }

    @Test("Locked text refuses, Esc and empty text change nothing")
    func locksAndCancel() async throws {
        let session = try await open()
        let line = try #require(session.visibleCues.first?.lines.first)

        model.setCueLocks([.text], uid: cue.uid)
        #expect(!model.beginTheaterQCInlineEdit(line))
        #expect(session.inlineEdit == nil && session.refusedLockedCueID == cue.uid)
        #expect(session.transientPill?.contains("locked") == true)

        // A timing lock says nothing about text.
        model.setCueLocks([.timing], uid: cue.uid)
        #expect(model.beginTheaterQCInlineEdit(line))
        #expect(session.refusedLockedCueID == nil)
        session.inlineEdit?.text = "Changed"
        model.cancelTheaterQCInlineEdit()
        #expect(session.inlineEdit == nil && cue.editedText == "Akari-san, wait!")

        // Locked while the editor is open.
        #expect(model.beginTheaterQCInlineEdit(line))
        session.inlineEdit?.text = "Changed"
        model.setCueLocks([.text], uid: cue.uid)
        model.commitTheaterQCInlineEdit()
        #expect(session.inlineEdit == nil && cue.editedText == "Akari-san, wait!")

        model.setCueLocks([], uid: cue.uid)
        #expect(model.beginTheaterQCInlineEdit(line))
        session.inlineEdit?.text = "  \n"
        #expect(!model.commitTheaterQCInlineEdit() && session.inlineEdit != nil)
        session.inlineEdit?.text = line.text
        #expect(model.commitTheaterQCInlineEdit() && session.inlineEdit == nil)
        #expect(cue.editedText == "Akari-san, wait!" && !undo.canUndo)
        model.closeTheaterQC()
    }

    // MARK: 17e Delete, quiet buttons and Find & Replace

    /// One user action, closed as the event loop would.
    private func step(_ action: () -> Void) {
        undo.beginUndoGrouping()
        action()
        undo.endUndoGrouping()
    }

    @Test("One click deletes the line in either layout, and one ⌘Z restores the whole cue", arguments: TheaterQCSubtitleLayout.allCases)
    func deleteLine(layout: TheaterQCSubtitleLayout) async throws {
        let session = try await open()
        model.setTheaterQCLayout(layout)
        cue.sttOriginal = "待って"
        cue.isBookmarked = true
        try model.container.mainContext.save()
        let before = CueEditState(cue), id = cue.uid
        let line = try #require(session.visibleCues.first?.lines.first)
        model.toggleTheaterQCLoopCurrentCue()
        #expect(session.loopedCueRange != nil)
        // The loop starts a little before the cue. Stay on the cue.
        model.theaterQCPlayer.setPreviewState(videoTitle: "episode.mkv", currentMs: 1_500, isPlaying: true)

        step { #expect(model.deleteTheaterQCLine(line)) }
        #expect(model.fetchCue(uid: id) == nil && model.fetchCues(for: job.uid).map(\.editedText) == ["Untouched"])
        // Gone at once, without an editor, a question, a message or a pause.
        #expect(session.visibleCues.isEmpty && shown(session, .a) == nil && shown(session, .b) == nil)
        #expect(session.inlineEdit == nil && session.transientPill == nil && session.loopedCueRange == nil)
        #expect(model.theaterQCPlayer.isPlaying)
        try await until { session.slots?.a.script.contains("wait!") == false }

        undo.undo()
        let restored = try #require(model.fetchCue(uid: id))
        #expect(CueEditState(restored) == before && !undo.canUndo)
        try await until { session.slots?.slot(.b).cues.first { $0.id == id }?.text == "Akari-san, wait!" }
        #expect(session.visibleCues.first?.id == id)
        undo.redo()
        #expect(model.fetchCue(uid: id) == nil)
        model.closeTheaterQC()
    }

    @Test("Any lock refuses the delete and says so", arguments: [CueLockFlags.text, .timing, .startTime, [.text, .timing]])
    func deleteRefusesLocks(locks: CueLockFlags) async throws {
        let session = try await open()
        let line = try #require(session.visibleCues.first?.lines.first)
        model.setCueLocks(locks, uid: cue.uid)
        #expect(!model.deleteTheaterQCLine(line))
        #expect(model.fetchCues(for: job.uid).count == 2 && !undo.canUndo)
        #expect(session.refusedLockedCueID == cue.uid && session.transientPill?.contains("locked") == true)
        model.closeTheaterQC()
    }

    @Test("Deleting one of two speakers keeps the other", arguments: [false, true])
    func deleteOneSpeaker(second: Bool) async throws {
        cue.isDualSpeaker = true
        cue.secondaryText = "What is it?"
        try model.container.mainContext.save()
        let session = try await open()
        let lines = try #require(session.visibleCues.first?.lines)
        try #require(lines.count == 2)
        step { #expect(model.deleteTheaterQCLine(lines[second ? 1 : 0])) }
        #expect(cue.editedText == (second ? "Akari-san, wait!" : "What is it?"))
        #expect(cue.secondaryText.isEmpty && !cue.isDualSpeaker && session.visibleCues.first?.lines.count == 1)
        undo.undo()
        #expect(cue.editedText == "Akari-san, wait!" && cue.secondaryText == "What is it?" && cue.isDualSpeaker)
        model.closeTheaterQC()
    }

    @Test("Buttons that show their own state never add a popup")
    func quietButtons() async throws {
        let session = try await open()
        #expect(session.transientPill == nil)
        session.notesLoaded = true
        model.theaterQCPlayer.setPreviewState(videoTitle: "episode.mkv", currentMs: 1_500, durationMs: 60_000, isPlaying: true)
        session.viewingProgress.lastPositionMs = 1_000
        let actions: [(String, () -> Void)] = [
            ("Play/Pause", { self.model.toggleTheaterQCPlayback() }),
            ("Replay -5 s", { self.model.replayTheaterQCBack5s() }),
            ("Forward 5 s", { self.model.jumpTheaterQC(byMs: 5_000) }),
            ("Frame", { self.model.stepTheaterQC(frames: 1) }),
            ("Next cue", { self.model.stepTheaterQCCueOrRange(delta: 1) }),
            ("Loop on", { self.model.toggleTheaterQCLoopCurrentCue() }),
            ("Loop off", { self.model.toggleTheaterQCLoopCurrentCue() }),
            ("eng/enm", { self.model.flipTheaterQCTrack() }),
            ("Subtitles off", { self.model.toggleTheaterQCSubtitles() }),
            ("Subtitles on", { self.model.toggleTheaterQCSubtitles() }),
            ("Overlay", { self.model.setTheaterQCLayout(.overlay) }),
            ("Bands", { self.model.setTheaterQCLayout(.bands) }),
            ("Compare on", { self.model.toggleTheaterQCSideBySideCompare() }),
            ("Compare off", { self.model.toggleTheaterQCSideBySideCompare() }),
            ("Speed", { _ = self.model.theaterQCPlayer.setSpeed(1.5) }),
            ("Mute", { self.model.theaterQCPlayer.toggleMute() }),
            ("Resume", { self.model.resumeTheaterQCFromSavedPosition() }),
            ("Watched", { self.model.toggleTheaterQCFullViewingCompleted() }),
            ("Entire Episode", { self.model.setTheaterQCReviewMode(.entireEpisode) }),
            ("Quick Mark", { self.model.quickMarkTheaterQCNote(undoManager: nil) }),
            ("QC Notes", { session.showsDrawer.toggle() }),
            ("OP start", { self.model.setTheaterQCSong(.opening, .start, atMs: 1_000) }),
            ("Clear OP", { self.model.clearTheaterQCSong(.opening) }),
        ]
        for (name, action) in actions {
            action()
            #expect(session.transientPill == nil, "\(name)")
        }
        #expect(session.notes.count == 1 && session.loopedCueRange == nil && session.viewingProgress.hasCompletedFullViewing)

        // What the buttons can't show still does.
        model.setTheaterQCReviewMode(.changedCuesOnly)
        #expect(session.transientPill?.contains("No saved export") == true)
        model.closeTheaterQC()
    }

    @Test("Find & Replace pauses, opens here and goes to the picked cue")
    func findReplace() async throws {
        let session = try await open()
        model.toggleFindReplace()
        #expect(session.showsFindReplace && !model.isFindReplacePresented && !model.theaterQCPlayer.isPlaying)
        // Gamepad and keys wait.
        model.toggleTheaterQCPlayback()
        #expect(!model.theaterQCPlayer.isPlaying)

        let items = try await model.findReplaceItems(for: .job(job.uid), scope: .currentEpisode)
        let preview = ASSTagSafeReplaceEngine.preview(
            items, query: "wait", replacement: "stop", options: .init(caseSensitive: true, wholeWord: true)
        )
        step { model.replaceAll(preview.proposals, source: .job(job.uid), savesToSeasonMemory: false, undoManager: undo) }
        // The subtitles on screen follow.
        try await until { self.shown(session, .a) == "Akari, stop!" }
        undo.undo()
        try await until { self.shown(session, .a) == "Akari, wait!" }

        let other = try #require(model.fetchCues(for: job.uid).last)
        model.revealTheaterQCCue(other.uid)
        #expect(!session.showsFindReplace && model.theaterQCPlayer.currentPlayheadMs() == 4_000)
        model.closeTheaterQC()
    }

    @Test("Keys go to the text while the editor is open")
    func keysYield() async throws {
        for (code, key) in [(49, " "), (123, ""), (124, ""), (48, "\t"), (0, "a"), (1, "s"), (37, "l"), (45, "n")] as [(UInt16, String)] {
            #expect(TheaterQCKey(code: code, key: key, flags: [], isEditingText: false) != nil)
            #expect(TheaterQCKey(code: code, key: key, flags: [], isEditingText: true) == nil)
        }
        let session = try await open()
        #expect(model.beginTheaterQCInlineEdit(try #require(session.visibleCues.first?.lines.first)))
        model.toggleTheaterQCPlayback()
        model.flipTheaterQCTrack()
        model.jumpTheaterQC(byMs: 5_000)
        #expect(!model.theaterQCPlayer.isPlaying && model.theaterQCPlayer.currentPlayheadMs() == 1_500)
        #expect(session.activePosition == .a)

        var commits = 0, cancels = 0
        let editor = TheaterQCCueTextView(text: .constant(""), onCommit: { commits += 1 }, onCancel: { cancels += 1 })
        let view = NSTextView()
        view.string = "One"
        view.setSelectedRange(NSRange(location: 3, length: 0))
        let coordinator = editor.makeCoordinator()
        #expect(coordinator.handle(#selector(NSResponder.insertNewline(_:)), shift: true, in: view))
        #expect(view.string == "One\n" && commits == 0)
        #expect(coordinator.handle(#selector(NSResponder.insertNewline(_:)), shift: false, in: view))
        #expect(coordinator.handle(#selector(NSResponder.cancelOperation(_:)), shift: false, in: view))
        #expect(commits == 1 && cancels == 1)
        #expect(!coordinator.handle(#selector(NSResponder.moveLeft(_:)), shift: false, in: view))
        model.closeTheaterQC()
    }

    @Test("A Sub Compare Master edit is one undo step, and the reference track is read-only")
    func subCompareMaster() async throws {
        model.subCompareRows = [SubCompareRow(
            rowIndex: 1, cells: [:], status: .identical, masterText: "Hello there", masterStartMs: 1_000, masterEndMs: 3_000
        )]
        let row = try #require(model.subCompareRows.first)
        let session = TheaterQCSession(
            scope: .subCompareSession(model.subCompareSessionID), title: "Session",
            mediaURL: URL(fileURLWithPath: "/tmp/offline-episode.mkv"),
            store: TheaterQCNoteStore.forSubCompareSession(model.subCompareSessionID, rootDirectory: root)
        )
        let span = TheaterQCCueSpan(id: row.id, startMs: 1_000, endMs: 3_000, text: "Hello there")
        let slot = TheaterTrackSlot(label: "Master", badge: "A", script: "", cues: [span])
        session.slots = TheaterTrackSlotPair(source: .masterReference, a: slot, b: slot)
        session.slotsInstalled = true
        session.undoManager = undo
        model.theaterQC = session
        model.theaterQCPlayer.setPreviewState(videoTitle: "episode.mkv", currentMs: 1_500)
        model.updateTheaterQCVisibleCues()

        session.activePosition = .b
        #expect(!model.beginTheaterQCInlineEdit(try #require(span.lines.first)))
        #expect(session.transientPill?.contains("read-only") == true)
        #expect(!model.deleteTheaterQCLine(try #require(span.lines.first)) && model.subCompareRows.count == 1)
        #expect(session.transientPill?.contains("read-only") == true)
        session.activePosition = .a

        step { #expect(model.deleteTheaterQCLine(span.lines[0])) }
        #expect(model.subCompareRows.isEmpty && session.visibleCues.isEmpty)
        undo.undo()
        #expect(model.subCompareRows == [row] && !undo.canUndo)
        model.subCompareRows[0].cueLocks = [.endTime]
        #expect(!model.deleteTheaterQCLine(span.lines[0]) && session.refusedLockedCueID == row.id)
        model.subCompareRows[0].cueLocks = []
        undo.removeAllActions()
        session.slots = TheaterTrackSlotPair(source: .masterReference, a: slot, b: slot)
        model.updateTheaterQCVisibleCues()

        try edit(session, to: "Hello again")
        #expect(model.subCompareRows[0].masterText == "Hello again")
        undo.undo()
        #expect(model.subCompareRows[0].masterText == "Hello there" && !undo.canUndo)
        undo.redo()
        #expect(model.subCompareRows[0].masterText == "Hello again")
        model.closeTheaterQC()
    }
}
