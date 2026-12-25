import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

/// The lines of an episode for the page that shows them.
@Suite("19c Lines of an episode", .serialized, .onScreen)
@MainActor
struct EpisodeLinesTests {
    /// Counts how often a view of the lines would be drawn again.
    @MainActor
    private final class Reader {
        private(set) var changes = 0
        let lines: EpisodeLines

        init(_ lines: EpisodeLines) {
            self.lines = lines
            follow()
        }

        private func follow() {
            withObservationTracking { _ = lines.cues } onChange: {
                MainActor.assumeIsolated { self.changes += 1 }
                Task { @MainActor in self.follow() }
            }
        }
    }

    private func texts(_ lines: EpisodeLines) -> [String] { lines.cues.map(\.editedText) }

    @Test("A letter reads no line again, saved or not")
    func keepsLines() async throws {
        let page = try Page(lines: 5, mode: .classic)
        defer { page.close() }
        let context = page.container.mainContext, reader = Reader(EpisodeLines(jobUID: page.cues[0].jobUID, container: page.container))
        let known = reader.lines.cues
        page.cues[2].editedText = "Changed"
        try await page.settle()
        try context.save()
        try await page.settle()
        #expect(reader.changes == 0)
        #expect(zip(reader.lines.cues, known).allSatisfy { $0 === $1 })
        #expect(texts(reader.lines) == ["Line 1", "Line 2", "Changed", "Line 4", "Line 5"], "The line itself has the new text")
    }

    @Test("Lines that come, go, or come back with an undo are there right away, in order")
    func followsLines() async throws {
        let page = try Page(lines: 4, mode: .classic), undo = UndoManager()
        defer { page.close() }
        undo.groupsByEvent = false
        let reader = Reader(EpisodeLines(jobUID: page.cues[0].jobUID, container: page.container))
        #expect(reader.lines.cues.count == 4)

        undo.beginUndoGrouping()
        page.model.deleteCue(uid: page.cues[1].uid, undoManager: undo)
        undo.endUndoGrouping()
        #expect(texts(reader.lines) == ["Line 1", "Line 3", "Line 4"])
        #expect(reader.changes == 1, "And the page was told")

        undo.undo()
        #expect(texts(reader.lines) == ["Line 1", "Line 2", "Line 3", "Line 4"])

        try #require(page.model.splitCue(uid: page.cues[3].uid) != nil)
        #expect(reader.lines.cues.count == 5)
        #expect(reader.lines.cues.map(\.index) == reader.lines.cues.map(\.index).sorted())
    }

    @Test("Lines that another context saves are there too, as after an archive was restored")
    func followsOtherContexts() async throws {
        let page = try Page(lines: 2, mode: .classic), job = page.cues[0].jobUID
        defer { page.close() }
        let reader = Reader(EpisodeLines(jobUID: job, container: page.container)), other = ModelContext(page.container)
        other.insert(SubtitleCue(jobUID: job, index: 3, startMs: 3_000, endMs: 3_900, engineAText: "New", engineBText: "", editedText: "New"))
        try other.save()
        #expect(texts(reader.lines) == ["Line 1", "Line 2", "New"])
        #expect(reader.changes == 1)
    }

    @Test("One episode leaves out the lines of the others, and no episode has them all")
    func separatesEpisodes() throws {
        let page = try Page(lines: 3, mode: .classic, episodes: 2)
        defer { page.close() }
        let second = try #require(page.cues.last?.jobUID)
        #expect(texts(EpisodeLines(jobUID: second, container: page.container)) == (1...3).map { "Line \($0) of episode 2" })
        #expect(EpisodeLines(jobUID: nil, container: page.container).cues.count == 6)
    }

    @Test("The page shows a line of another episode and a deleted one no more", arguments: [STTCompareViewMode.classic, .compact])
    func pageFollows(mode: STTCompareViewMode) async throws {
        let page = try Page(lines: 4, mode: mode, episodes: 2)
        defer { page.close() }
        try await page.wait("Both episodes") { page.model.sttCompareRows.count == 8 }
        page.model.selectedJobUID = page.cues[0].jobUID
        try await page.wait("The first episode") { page.model.sttCompareRows == page.cues[0..<4].map(\.uid) }
        page.model.deleteCue(uid: page.cues[1].uid)
        try await page.wait("Without the line") { page.model.sttCompareRows == [0, 2, 3].map { page.cues[$0].uid } }
        page.model.selectedJobUID = page.cues[4].jobUID
        try await page.wait("The second episode") { page.model.sttCompareRows == page.cues[4...].map(\.uid) }
    }
}
