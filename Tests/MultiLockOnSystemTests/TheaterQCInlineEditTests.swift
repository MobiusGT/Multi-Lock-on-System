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
        session.activePosition = .a

        try edit(session, to: "Hello again")
        #expect(model.subCompareRows[0].masterText == "Hello again")
        undo.undo()
        #expect(model.subCompareRows[0].masterText == "Hello there" && !undo.canUndo)
        undo.redo()
        #expect(model.subCompareRows[0].masterText == "Hello again")
        model.closeTheaterQC()
    }
}
