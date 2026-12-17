import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("12-18 Export sheet · Release Notes default with Theater QC notes")
struct ExportReleaseNotesDefaultTests {
    @Test("Release Notes start ON when logged Theater QC notes will be appended")
    func defaultRule() {
        #expect(ExportContext.defaultIncludesReleaseNotes(revisionCount: 0, theaterQCNoteCount: 2, includeTheaterQCNotes: true))
        #expect(ExportContext.defaultIncludesReleaseNotes(revisionCount: 3, theaterQCNoteCount: 0, includeTheaterQCNotes: false))
        #expect(!ExportContext.defaultIncludesReleaseNotes(revisionCount: 0, theaterQCNoteCount: 0, includeTheaterQCNotes: true))
        // Notes the user excluded from release notes in Theater QC never force the checkbox on.
        #expect(!ExportContext.defaultIncludesReleaseNotes(revisionCount: 0, theaterQCNoteCount: 4, includeTheaterQCNotes: false))
    }

    @Test("prepare counts the session's logged Theater QC notes and turns the default ON")
    func prepareReadsTheaterQCNotes() async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "ExportReleaseNotesDefaultTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let sessionID = UUID()
        let store = TheaterQCNoteStore.forSubCompareSession(sessionID, rootDirectory: root)
        try store.save([
            TheaterQCNote(timestampMs: 12_000, category: .other, note: "Sign is cut off"),
            TheaterQCNote(timestampMs: 48_500, category: .other, note: "Line flashes too fast", isResolved: true),
        ])

        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )

        var context = Self.makeComparisonContext(id: sessionID, directory: root)
        #expect(!context.defaultIncludesReleaseNotes)
        context.theaterQCStore = store
        context.includeTheaterQCNotes = true

        let prepared = try await context.prepare(container: container)
        #expect(prepared.theaterQCNoteCount == 2)
        #expect(prepared.revisions.isEmpty)
        #expect(prepared.defaultIncludesReleaseNotes)
        #expect(prepared.options.releaseNotesAppendix.contains("Sign is cut off"))

        context.includeTheaterQCNotes = false
        let excluded = try await context.prepare(container: container)
        #expect(excluded.theaterQCNoteCount == 2)
        #expect(!excluded.defaultIncludesReleaseNotes)
        #expect(excluded.options.releaseNotesAppendix.isEmpty)
    }

    private static func makeComparisonContext(id: UUID, directory: URL) -> ExportContext {
        ExportContext(
            id: id, isComparison: true, sourcePath: "", mediaPath: "",
            trackPath: directory.appending(path: "master.ass").path,
            revisions: [], chapters: [], hasOrderedChapters: false, durationMs: 60_000,
            honorificsPolicy: HonorificsPolicy.flagMismatches.rawValue,
            glossary: [], presetUID: nil, glossaryEntries: [], sceneBoundaries: [],
            sceneCutsCacheDirectory: nil, opening: nil, ending: nil,
            options: SubtitleExportOptions(
                videoWidth: 1920, videoHeight: 1080, title: "Theater QC", presetName: "Master Comparison",
                sourceLanguage: "jpn", assStyle: .default
            ),
            table: ExportCueTable(rows: [], cues: [])
        )
    }
}
