import Foundation
import MultiLockOnSystemKit
import SwiftData
import Synchronization
import Testing
@testable import MultiLockOnSystem

@Suite("17e Find & Replace with Season OCR Memory, and cast import", .serialized)
@MainActor
final class FindReplaceAndCastImportTests {
    private let root = FileManager.default.temporaryDirectory
        .appending(path: "mls-17e-\(UUID().uuidString)", directoryHint: .isDirectory)
    private let model: AppModel
    private let preset = ShowPreset(name: "Yohko", sourceLanguage: "jpn")
    private let job = ExtractionJob(title: "Episode 01", sourcePath: "/tmp/offline-episode.mkv")
    private let undo = UndoManager()

    init() throws {
        let container = try ModelContainer(
            for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        model = AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
        container.mainContext.insert(preset)
        job.presetUID = preset.uid
        container.mainContext.insert(job)
        try container.mainContext.save()
        undo.groupsByEvent = false
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    private func add(_ text: String, to job: ExtractionJob? = nil, locks: CueLockFlags = [], secondary: String = "") -> SubtitleCue {
        let owner = job ?? self.job
        let index = model.fetchCues(for: owner.uid).count + 1
        let cue = SubtitleCue(jobUID: owner.uid, index: index, startMs: index * 2_000, endMs: index * 2_000 + 1_500,
                              engineAText: text, engineBText: "", editedText: text, isDualSpeaker: !secondary.isEmpty, secondaryText: secondary)
        cue.cueLocks = locks
        model.container.mainContext.insert(cue)
        try? model.container.mainContext.save()
        return cue
    }

    private func proposals(_ find: String, _ replace: String, source: CueRewriteSource? = nil) async throws -> FindReplacePreview {
        let source = source ?? .job(job.uid)
        return ASSTagSafeReplaceEngine.preview(
            try await model.findReplaceItems(for: source, scope: .currentEpisode), query: find, replacement: replace,
            options: FindReplaceOptions(caseSensitive: false, wholeWord: false), engine: model.findReplaceEngine(for: source)
        )
    }

    @Test("Replace All fixes a name everywhere, keeps locked cues and comes back with one ⌘Z")
    func replaceAll() async throws {
        let cues = [add("Ychko-san, wait!"), add("It’s Ychko.", secondary: "Ychko!"), add("Nothing")]
        let locked = add("Ychko is locked", locks: [.text]), timed = add("Ychko on time", locks: [.timing])
        let preview = try await proposals("Ychko", "Yohko")
        #expect(preview.skippedLockedCount == 1 && preview.totalMatches == 4)

        undo.beginUndoGrouping()
        let result = model.replaceAll(preview.proposals, source: .job(job.uid), savesToSeasonMemory: false, undoManager: undo)
        undo.endUndoGrouping()
        #expect(result.changed == 3 && result.savedRules == 0 && preset.ocrCorrectionMemory.isEmpty)
        #expect(cues.map(\.editedText) == ["Yohko-san, wait!", "It’s Yohko.", "Nothing"] && cues[1].secondaryText == "Yohko!")
        #expect(locked.editedText == "Ychko is locked" && timed.editedText == "Yohko on time")

        undo.undo()
        #expect(cues.map(\.editedText) == ["Ychko-san, wait!", "It’s Ychko.", "Nothing"] && cues[1].secondaryText == "Ychko!")
        #expect(!cues[0].userModifiedText && !undo.canUndo)
        undo.redo()
        #expect(cues[1].editedText == "It’s Yohko." && cues[1].secondaryText == "Yohko!" && timed.editedText == "Yohko on time")
    }

    @Test("Saving to Season OCR Memory shares the ⌘Z, never duplicates and fixes the next episode")
    func seasonMemory() async throws {
        let cue = add("Ychko, wait!")
        let found = try await proposals("Ychko", "Yohko").proposals
        let result = model.replaceAll(found, source: .job(job.uid), savesToSeasonMemory: true, undoManager: undo)
        #expect(result.changed == 1 && result.savedRules == 1 && preset.ocrCorrectionMemory.rules.map(\.pattern) == ["Ychko"])
        undo.undo()
        #expect(cue.editedText == "Ychko, wait!" && preset.ocrCorrectionMemory.isEmpty && !undo.canUndo)
        undo.redo()
        #expect(cue.editedText == "Yohko, wait!" && preset.ocrCorrectionMemory.rules.count == 1)

        add("Ychko again")
        let more = try await proposals("Ychko", "Yohko").proposals
        model.replaceAll(more, source: .job(job.uid), savesToSeasonMemory: true, undoManager: undo)
        #expect(preset.ocrCorrectionMemory.rules.count == 1)

        // The next episode of the season, read by Stage 2.
        let next = ExtractionJob(title: "Episode 02", sourcePath: "/tmp/offline-episode-2.mkv")
        next.presetUID = preset.uid
        model.container.mainContext.insert(next)
        let fresh = add("", to: next), locked = add("Mine", to: next, locks: [.text])
        model.applyStage2Outputs([
            CachedStage2Cue(id: fresh.uid.uuidString, text: "Ychko is back"), CachedStage2Cue(id: locked.uid.uuidString, text: "Ychko"),
        ], to: next)
        #expect(fresh.editedText == "Yohko is back" && fresh.engineBText == "Ychko is back" && locked.editedText == "Mine")
        // Run Cleanup starts from the raw reading and must not bring the misreading back.
        model.runStage3Cleanup(for: next.uid)
        #expect(fresh.editedText == "Yohko is back" && fresh.engineBText == "Ychko is back")
    }

    @Test("Sub Compare Master rows use the same Replace All")
    func subCompare() async throws {
        model.subCompareRows = ["Ychko here", "Ychko there"].enumerated().map { index, text in
            SubCompareRow(rowIndex: index + 1, cells: [:], status: .identical, masterText: text,
                          masterStartMs: index * 1_000, masterEndMs: index * 1_000 + 900)
        }
        model.subCompareRows[1].cueLocks = [.text]
        let source = CueRewriteSource.subCompare(sessionID: model.subCompareSessionID)
        let preview = try await proposals("Ychko", "Yohko", source: source)
        #expect(preview.skippedLockedCount == 1)
        undo.beginUndoGrouping()
        model.replaceAll(preview.proposals, source: source, savesToSeasonMemory: false, undoManager: undo)
        undo.endUndoGrouping()
        #expect(model.subCompareRows.map(\.masterText) == ["Yohko here", "Ychko there"])
        undo.undo()
        #expect(model.subCompareRows.map(\.masterText) == ["Ychko here", "Ychko there"])
    }

    // MARK: Cast import

    private func session(preset uid: UUID?) async throws -> AnimeCastImportSession {
        let session = AnimeCastImportSession(presetUID: uid, engine: AnimeCastImportEngine { _ in Data(Self.cast.utf8) })
        session.input = "https://anilist.co/anime/2196/"
        session.search()
        #expect(session.phase == .loading)
        await session.task?.value
        return session
    }

    @Test("An import adds cards and terms as one ⌘Z step and only once")
    func importCast() async throws {
        let session = try await session(preset: preset.uid)
        #expect(session.cast?.anime.title == "Leda" && session.selection == [1, 2] && session.results.isEmpty)
        #expect(session.addsToSheet && session.addsToGlossary)
        #expect(model.importAnimeCast(session, undoManager: undo) == 2)
        #expect(preset.characterSheet.characters.map(\.canonicalName) == ["Yohko Asagiri", "Zell"])
        #expect(preset.glossaryEntries.map(\.term) == ["Yohko Asagiri", "Yohko", "Asagiri", "Zell"])
        #expect(model.importAnimeCast(session, undoManager: undo) == 0)

        undo.undo()
        #expect(preset.characterSheet.isEmpty && preset.glossaryEntries.isEmpty && !undo.canUndo)
        undo.redo()
        #expect(preset.characterSheet.characters.count == 2 && preset.glossaryEntries.count == 4)

        session.select(roles: Set(AnimeCastRole.allCases))
        #expect(session.selection.count == 3)
        #expect(model.animeCastPlan(session, members: session.selectedMembers).contributors == [3])
    }

    @Test("Without a Show Preset the import makes one named after the anime")
    func importIntoNewPreset() async throws {
        let session = try await session(preset: nil)
        #expect(model.importAnimeCast(session, undoManager: undo) == 2)
        let made = try #require(model.fetchPresets().first { $0.name == "Leda" })
        #expect(made.uid == model.selectedPresetUID && made.characterSheet.characters.count == 2)
        #expect(preset.characterSheet.isEmpty)
        undo.undo()
        #expect(model.fetchPresets().map(\.name) == ["Yohko"] && !undo.canUndo)
    }

    @Test("18i: Default names are the ones that the app gives, with their numbers and copies", arguments: [
        ("New Show Preset", true), ("  new show preset ", true), ("NEW PRESET", true), ("Untitled Preset", true), ("Untitled Show", true),
        ("New Show Preset 2", true), ("New Show Preset (2)", true), ("Untitled Show 14", true), ("New Show Preset Copy", true),
        ("", true), (" \n", true), (ShowPreset.defaultName, true),
        ("My Custom Preset", false), ("Gundam 0079 BD", false), ("New Show", false), ("New Show Preset BD", false),
        ("My New Show Preset", false), ("Untitled", false), ("Preset 2", false), ("New Show Preset (BD)", false), ("2", false),
    ])
    func defaultNames(name: String, isDefault: Bool) {
        #expect(ShowPreset.isDefaultPlaceholderName(name) == isDefault)
    }

    @Test("18i: A preset with a default name takes the title of its anime, and a chosen name stays", arguments: [
        ("New Show Preset", "Leda"), ("untitled show (3)", "Leda"), ("My Custom Preset", "My Custom Preset"), ("Gundam 0079 BD", "Gundam 0079 BD"),
    ])
    func namesDefaultPreset(old: String, new: String) async throws {
        (preset.name, job.presetName) = (old, old)
        let session = try await session(preset: preset.uid)
        #expect(model.animeName("Leda", forPreset: preset.uid) == (old == new ? nil : "Leda"))
        #expect(model.importAnimeCast(session, undoManager: undo) == 2)
        #expect(preset.name == new && job.presetName == new && !model.container.mainContext.hasChanges)
        #expect(try ModelContext(model.container).fetch(FetchDescriptor<ShowPreset>()).map(\.name) == [new], "It is in the store")
        undo.undo()
        #expect(preset.name == old && job.presetName == old && preset.characterSheet.isEmpty && !undo.canUndo)
        undo.redo()
        #expect(preset.name == new && job.presetName == new && preset.characterSheet.characters.count == 2)
    }

    @Test("18i: A preset with every character can still take the title, and a taken title gets a number")
    func namesPresetWithCast() async throws {
        let session = try await session(preset: preset.uid)
        model.importAnimeCast(session, undoManager: undo)
        #expect(preset.name == "Yohko" && model.importAnimeCast(session, undoManager: undo) == 0)
        preset.name = "New Show Preset 2"
        model.addPreset(name: "LEDA")
        let other = try #require(model.selectedPresetUID)
        #expect(model.importAnimeCast(session, undoManager: undo) == 0 && preset.name == "Leda (2)")
        #expect(model.fetchPresets().first { $0.uid == other }?.name == "LEDA" && preset.characterSheet.characters.count == 2)
        undo.undo()
        #expect(preset.name == "New Show Preset 2")
    }

    @Test("A title search lists its matches, and going back to them asks nothing again")
    func chooseFromResults() async throws {
        let requests = Mutex(0)
        let session = AnimeCastImportSession(presetUID: preset.uid, engine: AnimeCastImportEngine { request in
            requests.withLock { $0 += 1 }
            let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            if body.contains("SEARCH_MATCH") {
                return Data(#"{"data":{"Page":{"media":[{"id":2196,"title":{"romaji":"Leda"}},{"id":7,"title":{"romaji":"Leda OVA"}}]}}}"#.utf8)
            }
            if body.contains(#""id":7"#) { return Data(#"{"data":{"Media":{"id":7}}}"#.utf8) }
            return Data(Self.cast.utf8)
        })
        session.input = "Leda"
        session.search()
        #expect(session.phase == .searching && session.isBusy)
        await session.task?.value
        #expect(session.phase == .results(session.results) && session.results.map(\.title) == ["Leda", "Leda OVA"])
        #expect(session.cast == nil && session.selection.isEmpty && model.importAnimeCast(session, undoManager: undo) == 0)

        session.loadCast(of: session.results[1].id)
        #expect(session.phase == .loading)
        await session.task?.value
        #expect(session.phase == .failed(AnimeCastImportError.noCharacters.localizedDescription))
        session.backToResults()
        session.loadCast(of: session.results[0].id)
        session.cancelFetch()
        #expect(session.phase == .results(session.results), "Cancel returns to the list")

        session.loadCast(of: session.results[0].id)
        await session.task?.value
        #expect(session.cast?.anime.title == "Leda" && session.selection == [1, 2])
        let sent = requests.withLock { $0 }
        session.backToResults()
        #expect(session.phase == .results(session.results) && session.selection.isEmpty && requests.withLock { $0 } == sent)

        session.input = "https://anilist.co/anime/2196/"
        session.search()
        await session.task?.value
        #expect(session.cast != nil && session.results.isEmpty, "a link has no results to go back to")
    }

    @Test("Errors show their reason, and Cancel leaves nothing behind")
    func importErrors() async throws {
        let failing = AnimeCastImportSession(presetUID: nil, engine: AnimeCastImportEngine { _ in throw URLError(.notConnectedToInternet) })
        failing.input = "Leda"
        failing.search()
        await failing.task?.value
        #expect(failing.phase == .failed(AnimeCastImportError.offline.localizedDescription))
        failing.input = "https://example.com/1"
        failing.search()
        #expect(failing.phase == .failed(AnimeCastImportError.unsupportedLink.localizedDescription))

        let slow = AnimeCastImportSession(presetUID: nil, engine: AnimeCastImportEngine { _ in
            try await Task.sleep(for: .seconds(30))
            return Data()
        })
        slow.input = "Leda"
        slow.search()
        slow.cancelFetch()
        await slow.task?.value
        #expect(slow.phase == .idle && slow.cast == nil)
    }

    private nonisolated static let cast = """
    {"data":{"Media":{"id":2196,"title":{"romaji":"Leda"},"characters":{"pageInfo":{"hasNextPage":false},"edges":[
      {"role":"BACKGROUND","node":{"id":3,"name":{"full":"Guard"}}},
      {"role":"SUPPORTING","node":{"id":2,"name":{"full":"Zell","first":"Zell"}}},
      {"role":"MAIN","node":{"id":1,"name":{"full":"Yohko Asagiri","first":"Yohko","last":"Asagiri","native":"朝霧陽子"}}}
    ]}}}}
    """
}
