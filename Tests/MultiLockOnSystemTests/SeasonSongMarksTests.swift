import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("17d OP / ED ranges, lyrics and chapters")
struct SeasonSongEngineTests {
    private let episode = UUID()

    private func cue(_ start: Int, _ end: Int, _ text: String, locks: CueLockFlags = []) -> SeasonSongCue {
        SeasonSongCue(id: UUID(), startMs: start, endMs: end, text: text, locks: locks)
    }

    private func mark(_ range: Range<Int> = 60_000..<150_000, lines: [SeasonSongLine] = []) throws -> SeasonSongMark {
        try #require(SeasonSongMark(
            kind: .opening, episodeID: episode, episodeTitle: "Episode 01",
            startMs: range.lowerBound, endMs: range.upperBound, lines: lines
        ))
    }

    @Test("A range must end after it starts", arguments: [(10, 10), (10, 9), (-1, 5)])
    func ordering(start: Int, end: Int) {
        #expect(SeasonSongMark(kind: .opening, episodeID: episode, episodeTitle: "", startMs: start, endMs: end) == nil)
    }

    @Test("An end at or before the start is refused, and a start after the old end begins a new range")
    func draft() {
        var draft = SeasonSongRangeDraft()
        #expect(draft.set(.start, atMs: 72_000) && draft.range == nil)
        #expect(!draft.set(.end, atMs: 72_000) && !draft.set(.end, atMs: 1_000))
        #expect(draft == SeasonSongRangeDraft(startMs: 72_000))
        #expect(draft.set(.end, atMs: 162_000) && draft.range == 72_000..<162_000)
        #expect(draft.set(.start, atMs: 70_000) && draft.range == 70_000..<162_000)
        #expect(draft.set(.start, atMs: 200_000) && draft.range == nil && draft.endMs == nil)
        // The end can come first.
        var reversed = SeasonSongRangeDraft()
        #expect(reversed.set(.end, atMs: 90_000) && reversed.range == nil)
        #expect(reversed.set(.start, atMs: 5_000) && reversed.range == 5_000..<90_000)
    }

    @Test("A saved range that ends before it starts is not read back")
    func decoding() throws {
        let json = try #require(String(data: JSONEncoder().encode(mark()), encoding: .utf8))
        #expect(try JSONDecoder().decode(SeasonSongMark.self, from: Data(json.utf8)).durationMs == 90_000)
        let broken = json.replacingOccurrences(of: "\"endMs\":150000", with: "\"endMs\":1")
        #expect(broken != json)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SeasonSongMark.self, from: Data(broken.utf8)) }
    }

    @Test("Lyrics are the lines with their middle in the range, timed from its start and cut to it")
    func capturedLyrics() {
        let lines = SeasonSongEngine.lines(in: 10_000..<20_000, from: [
            cue(15_000, 17_000, "Second"), cue(9_500, 12_000, "First"), cue(4_000, 10_500, "Dialogue before"),
            cue(19_800, 24_000, "Dialogue after"), cue(12_000, 13_000, "{\\an8}  "),
        ])
        #expect(lines == [
            SeasonSongLine(offsetMs: 0, durationMs: 2_000, text: "First"),
            SeasonSongLine(offsetMs: 5_000, durationMs: 2_000, text: "Second"),
        ])
        #expect(SeasonSongEngine.range(of: [cue(5, 9, "b"), cue(1, 3, "a")]) == 1..<9)
        #expect(SeasonSongEngine.range(of: []) == nil)
    }

    @Test("The marked chapter moves or is added, its neighbors give way, and nothing overlaps")
    func chapters() {
        let whole = [MediaChapter(id: 4, title: "Episode", startMs: 0, endMs: 1_400_000)]
        let added = SeasonSongEngine.chapters(whole, marking: .opening, 60_000..<150_000)
        #expect(added.map(\.startMs) == [0, 60_000, 150_000] && added.map(\.endMs) == [60_000, 150_000, 1_400_000])
        #expect(added.map(\.kind) == [.other, .opening, .other] && added.map(\.id) == [0, 1, 2])

        let moved = SeasonSongEngine.chapters(added, marking: .opening, 70_000..<160_000)
        #expect(moved.count == 3 && moved.count { $0.kind == .opening } == 1)
        #expect(moved[1].startMs == 70_000 && moved[1].endMs == 160_000 && moved[2].startMs == 160_000)
        // A chapter that already describes the range keeps its exact times.
        #expect(SeasonSongEngine.chapters(added, marking: .opening, 60_400..<149_700) == added)
    }

    @Test("Clearing takes out only the chapter that matches the mark")
    func clearing() throws {
        let chapters = SeasonSongEngine.chapters([], marking: .opening, 60_000..<150_000)
        #expect(try SeasonSongEngine.chapters(chapters, clearing: mark()).isEmpty)
        #expect(try SeasonSongEngine.chapters(chapters, clearing: mark(1_000..<91_000)) == chapters)
    }

    @Test("Each episode keeps one OP and one ED, and the newest one elsewhere is offered")
    func marks() throws {
        func make(_ kind: OPEDKind, _ id: UUID, _ savedAt: Double) throws -> SeasonSongMark {
            try #require(SeasonSongMark(kind: kind, episodeID: id, episodeTitle: "E\(savedAt)", startMs: 0, endMs: 90_000,
                                        savedAt: Date(timeIntervalSince1970: savedAt)))
        }
        let other = UUID()
        var marks = SeasonSongMarks([try make(.opening, episode, 1), try make(.ending, episode, 2), try make(.opening, other, 3)])
        marks.upsert(try make(.opening, episode, 4))
        #expect(marks.marks.count == 3 && marks.mark(.opening, episodeID: episode)?.episodeTitle == "E4.0")
        #expect(marks.latest(.opening, excluding: episode)?.episodeID == other)
        #expect(marks.latest(.ending, excluding: episode) == nil)
        let local = SeasonSongMarks([try make(.opening, episode, 9)])
        let merged = local.mergingCarryover(from: marks)
        #expect(merged.marks.count == 3 && merged.mark(.opening, episodeID: episode)?.episodeTitle == "E9.0")
    }

    // MARK: Apply

    private let lyrics = [
        SeasonSongLine(offsetMs: 1_000, durationMs: 3_000, text: "Running through the falling stars"),
        SeasonSongLine(offsetMs: 6_000, durationMs: 3_000, text: "I will find you in the dawn"),
        SeasonSongLine(offsetMs: 12_000, durationMs: 3_000, text: "Never letting go again"),
    ]

    @Test("The song is found by its lyrics, then its chapter, then the same time")
    func placement() throws {
        let mark = try mark(lines: lyrics)
        let sung = [cue(31_000, 34_000, lyrics[0].text), cue(36_100, 39_000, "I will find you in the down")]
        let chapter = [MediaChapter(id: 0, title: "OP", startMs: 5_000, endMs: 95_000, kind: .opening)]
        func plan(_ cues: [SeasonSongCue], _ chapters: [MediaChapter], _ duration: Int = 1_400_000) -> SeasonSongPlan? {
            SeasonSongEngine.plan(mark, cues: cues, chapters: chapters, durationMs: duration, addsMissingLines: true)
        }
        let byLyrics = try #require(plan(sung, chapter))
        #expect(byLyrics.basis == .lyrics && abs(byLyrics.startMs - 30_000) <= 100)
        #expect(byLyrics.textChanges.map(\.text) == [lyrics[1].text] && byLyrics.newCues.map(\.text) == [lyrics[2].text])
        #expect(try #require(plan([], chapter)).startMs == 5_000)
        let sameTime = try #require(plan([], []))
        #expect(sameTime.basis == .sameTime && sameTime.startMs == 60_000 && sameTime.newCues.count == 3)
        #expect(plan([], [], 100_000) == nil, "The song does not fit into a short episode")
    }

    @Test("Locked lyrics stay, and dialogue over the song is neither replaced nor covered")
    func protection() throws {
        let locked = cue(61_000, 64_000, "Running through the failing stars", locks: .text)
        let dialogue = cue(66_500, 68_000, "Akari, get down!")
        let plan = try #require(SeasonSongEngine.plan(
            mark(lines: lyrics), cues: [locked, dialogue], chapters: [], durationMs: 0, addsMissingLines: true
        ))
        #expect(plan.textChanges.isEmpty && plan.skippedLocked == 1)
        #expect(plan.newCues.map(\.text) == [lyrics[2].text])
        let templated = try #require(SeasonSongEngine.plan(
            mark(lines: lyrics), cues: [], chapters: [], durationMs: 0, addsMissingLines: false
        ))
        #expect(templated.newCues.isEmpty)
    }
}

@Suite("17d OP / ED marking saved with the season", .serialized)
@MainActor
final class SeasonSongMarksTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "mls-17d-songs-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let container: ModelContainer
    private let model: AppModel
    private let preset = ShowPreset(name: "Show")
    private let first: ExtractionJob
    private let second: ExtractionJob
    private let undo = UndoManager()

    init() throws {
        container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        let context = container.mainContext
        context.insert(preset)
        first = ExtractionJob(title: "Episode 01", sourcePath: "/tmp/offline-01.mkv")
        second = ExtractionJob(title: "Episode 02", sourcePath: "/tmp/offline-02.mkv")
        for job in [first, second] {
            job.presetUID = preset.uid
            job.durationSeconds = 1_400
            job.probedChapters = [MediaChapter(id: 0, title: "Episode", startMs: 0, endMs: 1_400_000)]
            context.insert(job)
        }
        add(first, 1, 72_500, 75_000, "Running through the falling stars")
        add(first, 2, 80_000, 83_000, "I will find you in the dawn")
        add(first, 3, 200_000, 202_000, "Good morning, Akari")
        try context.save()
        undo.groupsByEvent = false
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    private func add(_ job: ExtractionJob, _ index: Int, _ start: Int, _ end: Int, _ text: String) -> SubtitleCue {
        let cue = SubtitleCue(jobUID: job.uid, index: index, startMs: start, endMs: end,
                              engineAText: "", engineBText: "", editedText: text)
        container.mainContext.insert(cue)
        return cue
    }

    private func texts(_ job: ExtractionJob) -> [String] { model.fetchCues(for: job.uid).map(\.editedText) }

    @Test("A complete range in Theater QC saves itself with its lyrics and chapter, and one ⌘Z takes all of it back")
    func theater() async throws {
        model.openTheaterQC(scope: .job(first.uid))
        let session = try #require(model.theaterQC)
        session.undoManager = undo
        let chapters = first.probedChapters

        model.setTheaterQCSong(.opening, .start, atMs: 72_000)
        #expect(session.songDrafts[.opening]?.startMs == 72_000 && preset.seasonSongMarks.isEmpty)
        model.setTheaterQCSong(.opening, .end, atMs: 60_000)
        #expect(session.transientPill == "The OP must end after it starts" && preset.seasonSongMarks.isEmpty)
        #expect(first.probedChapters == chapters && !undo.canUndo)

        model.setTheaterQCSong(.opening, .end, atMs: 162_000)
        let mark = try #require(preset.seasonSongMarks.mark(.opening, episodeID: first.uid))
        #expect(mark.startMs == 72_000 && mark.durationMs == 90_000 && mark.episodeTitle == "Episode 01")
        #expect(mark.lines.map(\.offsetMs) == [500, 8_000])
        #expect(SeasonSongCopy.saved(mark) == "OP 01:12–02:42 Saved to Season" && session.songDrafts.isEmpty)
        #expect(first.probedChapters.contains { $0.kind == .opening && $0.startMs == 72_000 && $0.endMs == 162_000 })

        undo.undo()
        #expect(preset.seasonSongMarks.isEmpty && first.probedChapters == chapters && texts(first).count == 3)
        #expect(!undo.canUndo)
        undo.redo()
        #expect(preset.seasonSongMarks.marks == [mark] && first.probedChapters.count == 3)

        model.clearTheaterQCSong(.opening)
        #expect(preset.seasonSongMarks.isEmpty && !first.probedChapters.contains { $0.kind == .opening })
        undo.undo()
        #expect(preset.seasonSongMarks.marks == [mark] && first.probedChapters.count == 3)
        model.closeTheaterQC()
        await model.theaterQCTeardownTask?.value
    }

    @Test("Selected lines become the ED from the first start to the last end, and no cue changes")
    func selection() throws {
        model.sidebar = .flaggedReview
        let cues = model.fetchCues(for: first.uid)
        model.selectedCueUID = cues[0].uid
        model.clickCue(cues[1].uid, in: cues.map(\.uid), modifiers: .shift)
        model.toggleCueTextLock(uid: cues[0].uid)
        let mark = try #require(model.markSelectionAsSong(.ending, at: cues[1].uid, undoManager: undo))
        #expect(mark.startMs == 72_500 && mark.endMs == 83_000 && mark.lines.count == 2)
        #expect(model.seasonSongNotice == "ED 01:12–01:23 Saved to Season")
        #expect(texts(first) == ["Running through the falling stars", "I will find you in the dawn", "Good morning, Akari"])
        // A line outside the selection stands for itself.
        #expect(model.markSelectionAsSong(.opening, at: cues[2].uid, undoManager: undo)?.startMs == 200_000)
    }

    @Test("Marks survive a save, a reload and a shared Show Preset, and never change the preset's cache key")
    func persistence() throws {
        let hash = preset.presetHash
        let mark = try #require(model.saveSeasonSong(.opening, 72_000..<162_000, scope: .job(first.uid), undoManager: nil))
        #expect(preset.presetHash == hash)
        let uid = preset.uid
        let reloaded = try #require(ModelContext(container).fetch(
            FetchDescriptor<ShowPreset>(predicate: #Predicate { $0.uid == uid })
        ).first)
        #expect(reloaded.seasonSongMarks.marks == [mark])

        let data = try JSONEncoder().encode(preset.shareableBundle)
        #expect(try JSONDecoder().decode(ShowPresetBundle.self, from: data).seasonSongMarks?.marks == [mark])
        let snapshot = try JSONDecoder().decode(ShowPresetSnapshot.self, from: JSONEncoder().encode(preset.snapshot))
        #expect(snapshot.seasonSongMarks?.marks == [mark])
        let restored = ShowPreset(name: "Restored")
        ArchivedShowPreset(record: preset).apply(to: restored)
        #expect(restored.seasonSongMarks.marks == [mark])
    }

    @Test("Marking the same range again adds no Undo step")
    func sameRange() {
        for _ in 0..<2 { model.saveSeasonSong(.opening, 72_000..<162_000, scope: .job(first.uid), undoManager: undo) }
        undo.undo()
        #expect(!undo.canUndo && preset.seasonSongMarks.marks.isEmpty)
    }

    @Test("Ordered chapters are locked, so a mark is saved and leaves them alone")
    func orderedChapters() {
        first.hasOrderedChapters = true
        let chapters = first.probedChapters
        #expect(model.saveSeasonSong(.opening, 72_000..<162_000, scope: .job(first.uid), undoManager: undo) != nil)
        #expect(first.probedChapters == chapters)
    }

    @Test("Applying to another episode corrects and adds lyrics, keeps locked cues, and undoes in one step")
    func apply() throws {
        let mark = try #require(model.saveSeasonSong(.opening, 72_000..<162_000, scope: .job(first.uid), undoManager: nil))
        #expect(texts(second).isEmpty, "Saving never touches another episode")
        let locked = add(second, 1, 32_500, 35_000, "Running through the failing stars")
        locked.cueLocks = .text
        let noisy = add(second, 2, 40_000, 43_000, "I will find you in the down")
        add(second, 3, 300_000, 302_000, "See you tomorrow")
        let chapters = second.probedChapters

        let result = model.applySeasonSong(mark, toJob: second.uid, undoManager: undo)
        #expect(result == "OP at 00:32: 1 corrected, 1 locked and kept")
        #expect(locked.editedText == "Running through the failing stars" && noisy.editedText == "I will find you in the dawn")
        #expect(model.lastBatchSkippedLockedCount == 1)
        #expect(second.probedChapters.contains { $0.kind == .opening && $0.startMs == 32_000 })

        // A second time changes nothing, so it adds no Undo step.
        model.applySeasonSong(mark, toJob: second.uid, undoManager: undo)
        undo.undo()
        #expect(texts(second) == ["Running through the failing stars", "I will find you in the down", "See you tomorrow"])
        #expect(second.probedChapters == chapters && !undo.canUndo)
        #expect(preset.seasonSongMarks.marks == [mark])
    }

    @Test("An episode without the song gets its lines, unless a template already adds them")
    func missingLines() throws {
        let mark = try #require(model.saveSeasonSong(.opening, 72_000..<162_000, scope: .job(first.uid), undoManager: nil))
        preset.openingTemplateASSPath = "/tmp/op.ass"
        model.applySeasonSong(mark, toJob: second.uid, undoManager: undo)
        #expect(texts(second).isEmpty && second.probedChapters.contains { $0.kind == .opening })
        undo.undo()
        preset.openingTemplateASSPath = nil
        #expect(model.applySeasonSong(mark, toJob: second.uid, undoManager: undo) == "OP at 01:12: 2 added")
        #expect(texts(second) == ["Running through the falling stars", "I will find you in the dawn"])
        #expect(second.cueCount == 2)
        undo.undo()
        #expect(texts(second).isEmpty && second.cueCount == 0)
    }
}
