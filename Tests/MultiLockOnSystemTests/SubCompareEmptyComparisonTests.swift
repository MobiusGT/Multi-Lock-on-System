import Foundation
import MultiLockOnSystemKit
import SwiftData
import Testing
@testable import MultiLockOnSystem

@Suite("19e Every Sub Compare line can be deleted", .serialized)
@MainActor
final class SubCompareEmptyComparisonTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "mls-19e-compare-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let undo = UndoManager()

    init() { undo.groupsByEvent = false }
    deinit { try? FileManager.default.removeItem(at: root) }

    private func open() throws -> AppModel {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
    }

    private func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition(), what)
    }

    private func delete(_ id: UUID, in model: AppModel) {
        undo.beginUndoGrouping()
        model.deleteSubCompareRow(rowID: id, undoManager: undo)
        undo.endUndoGrouping()
    }

    /// The line that a test of an older version left in the saved comparisons: locked, and in no track.
    private func leftover() -> SubCompareRow {
        var row = SubCompareRow(rowIndex: 1, cells: [:], status: .missingInTrack,
                                masterText: "Original line", masterStartMs: 100, masterEndMs: 1_400, originalCC: "source")
        row.cueLocks = .all
        return row
    }

    private func track() -> SubCompareTrack {
        SubCompareTrack(slotIndex: 0, label: "Track", cues: [.init(index: 1, startMs: 5_000, endMs: 6_000, text: "Hello")])
    }

    @Test("The leftover “Original line” is deleted, stays away after a relaunch and an import, and ⌘Z restores it")
    func leftoverLine() async throws {
        let store = SubCompareSessionStore(rootDirectory: root)
        let saved = SubCompareSession(title: "Episode 01", rows: [leftover()])
        try store.save(saved)
        let model = try open()
        model.restoreLastSubCompareSessionIfNeeded()
        try await wait("The saved comparison opens") { model.subCompareRows.count == 1 }
        let row = model.subCompareRows[0]

        delete(row.id, in: model)
        #expect(model.subCompareRows.isEmpty && model.subCompareSelectedRowID == nil)
        try await wait("The empty comparison is saved") { (try? store.load(id: saved.id))?.rows.isEmpty == true }
        undo.undo()
        #expect(model.subCompareRows == [row])
        undo.redo()
        #expect(model.subCompareRows.isEmpty)
        try await wait("Saved again") { (try? store.load(id: saved.id))?.rows.isEmpty == true }
        await model.teardownAllPlaybackControllers()

        let next = try open()
        next.restoreLastSubCompareSessionIfNeeded()
        try await wait("The relaunch opens the empty comparison") { next.subCompareSessionID == saved.id }
        #expect(next.subCompareRows.isEmpty && next.subCompareTracks.isEmpty)
        next.subCompareTracks = [track()]
        next.realignSubCompareTracks(autoEstimateOffsets: false)
        #expect(next.subCompareRows.map(\.masterText) == ["Hello"])
        await next.teardownAllPlaybackControllers()
    }

    @Test("All lines of a loaded track can go one by one, and a locked line of a track says why it stays")
    func everyLine() async throws {
        let model = try open()
        model.subCompareTracks = [SubCompareTrack(slotIndex: 0, label: "Track", cues: (0..<3).map {
            .init(index: $0 + 1, startMs: $0 * 2_000, endMs: $0 * 2_000 + 1_000, text: "Line \($0)")
        })]
        model.realignSubCompareTracks(autoEstimateOffsets: false)
        let all = model.subCompareRows
        #expect(all.count == 3)
        model.subCompareRows[0].cueLocks = .text
        model.deleteSubCompareRow(rowID: all[0].id, undoManager: nil)
        #expect(model.subCompareRows.count == 3 && model.subCompareStatusMessage?.contains("locked") == true)
        model.subCompareRows[0].cueLocks = []
        for row in all { delete(row.id, in: model) }
        #expect(model.subCompareRows.isEmpty)
        for _ in all { undo.undo() }
        #expect(model.subCompareRows == all)
        await model.teardownAllPlaybackControllers()
    }

    @Test("A new, empty comparison writes no file")
    func emptyIsNotSaved() async throws {
        let model = try open()
        model.persistCurrentSubCompareSession()
        model.newSubCompareSession()
        try await Task.sleep(for: .milliseconds(100))
        #expect(SubCompareSessionStore(rootDirectory: root).listSummaries().isEmpty)
        await model.teardownAllPlaybackControllers()
    }

    @Test("Saved engine settings, the custom preset and the cached model list open with Gemini Helium and no notice")
    func heliumDefaults() throws {
        let suite = "mls-19e-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var saved = EngineConfiguration()
        (saved.stage2Model, saved.translatorModel, saved.stage35Model) = ("gemini-4-hydrogen", "gemini-4-hydrogen", "gemini-4-hydrogen")
        defaults.set(try JSONEncoder().encode(saved), forKey: "engines.configuration")
        defaults.set(["gemini-4-hydrogen", "gemini-4-neon"], forKey: "engines.cachedGeminiModels")
        let engines = EngineManager(secretStore: InMemorySecretStore(), defaults: defaults)
        #expect(engines.configuration.stage2Model == "gemini-helium" && engines.configuration.translatorModel == "gemini-helium")
        #expect(engines.configuration.stage35Model == "gemini-helium" && engines.lastModelMigrationNotice == nil)
        #expect(engines.cachedGeminiModels == ["gemini-helium", "gemini-4-neon"] && engines.preferredGeminiModel == "gemini-helium")
    }
}
