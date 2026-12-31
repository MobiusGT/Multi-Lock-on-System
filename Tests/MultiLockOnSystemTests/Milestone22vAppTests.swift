import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("22v Project safety", .serialized, .onScreen)
@MainActor
struct Milestone22vAppTests {
    private let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    private var archive: URL { root.appending(component: "River.stts") }
    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!

    private actor Spotlight: SpotlightIndexClient {
        var indexed: [String] = []
        var deleted: Set<String> = []

        func index(documents: [SpotlightIndexDocument]) { indexed += documents.map(\.domainIdentifier) }
        func delete(domainIdentifiers: [String]) { deleted.formUnion(domainIdentifiers) }
    }

    private func fixture(_ client: Spotlight = Spotlight()) throws -> AppModel {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = try ModelContainer(for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
                                            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root, spotlightClient: client)
    }

    @discardableResult
    private func add(_ name: String, to model: AppModel, order: Int = 1, preset: ShowPreset? = nil) throws -> ExtractionJob {
        let job = ExtractionJob(title: name, sourcePath: "", presetUID: preset?.uid, presetName: preset?.name ?? "Default",
                                cueCount: 1, videoCodec: "offline")
        job.queueOrder = order
        model.container.mainContext.insert(job)
        model.container.mainContext.insert(SubtitleCue(jobUID: job.uid, index: 1, startMs: 0, endMs: 900,
                                                       engineAText: "", engineBText: "", editedText: name))
        try model.container.mainContext.save()
        try model.projectStorage.project(job.uid).translatorNotes.save([.init(cueID: UUID(), startMs: 0, endMs: 900, noteText: name)])
        return job
    }

    /// With local paths and an image, as after real work.
    private func addPreset(_ name: String, to model: AppModel) throws -> ShowPreset {
        let preset = ShowPreset(name: name)
        model.container.mainContext.insert(preset)
        let sample = StyleSampleReference(filename: "style.png", label: "Line", zone: .bottom, timestampSeconds: 1, pixelWidth: 1, pixelHeight: 1)
        preset.styleSamples = [sample]
        preset.glossaryEntries = [.init(term: "kawa", readingOrAlias: "River")]
        preset.characterSheet = ShowCharacterSheet(characters: [CharacterSheetEntry(canonicalName: "Mio")])
        preset.openingTemplateASSPath = "/Users/private/opening.ass"
        var series = ShowSeries()
        series.title = "River"
        preset.series = series
        _ = try StyleSampleStorage.writePNGData(Self.png, filename: sample.filename, rootDirectory: root, presetUID: preset.uid)
        try model.container.mainContext.save()
        return preset
    }

    private func directory(_ uid: UUID, _ model: AppModel) -> String { model.projectStorage.project(uid).directory.path }

    private func close(_ model: AppModel) async {
        await model.waitForSpotlightTasks()
        await model.teardownAllPlaybackControllers()
    }

    // MARK: A-01

    @Test(arguments: [false, true])
    func deletedPresetNeverBlocksAProject(clearsAll: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try fixture(), undo = UndoManager()
        undo.groupsByEvent = false
        let preset = try addPreset("River", to: model), uid = preset.uid
        let job = try add("One", to: model, preset: preset), other = try add("Two", to: model, order: 2)
        func delete() {
            undo.beginUndoGrouping()
            if clearsAll { model.clearCustomEntries(glossaryOf: nil, undoManager: undo) }
            else { model.deletePreset(uid: uid, undoManager: undo) }
            undo.endUndoGrouping()
        }
        delete()
        #expect(job.presetUID == nil && job.presetName == "Default" && model.fetchPresets().isEmpty)
        undo.undo()
        #expect(job.presetUID == uid && job.presetName == "River" && other.presetUID == nil)
        undo.redo()
        #expect(job.presetUID == nil && model.fetchPresets().isEmpty)
        // A link that an older version left behind.
        other.presetUID = UUID()
        let ids = [job.uid, other.uid]
        try await model.saveActiveProject(to: archive)
        try await model.newProject()
        try await model.openProject(from: archive)
        #expect(model.orderedQueueJobs().map(\.uid) == ids && model.fetchJobs().allSatisfy { $0.presetUID == nil })
        await close(model)
    }

    // MARK: A-03 and A-05

    @Test func openNeverOverwritesNewerPresets() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try fixture(), preset = try addPreset("River", to: model), unlinked = try addPreset("Other", to: model)
        let uid = preset.uid, job = try add("One", to: model, preset: preset).uid
        // An old episode that knows its Show Preset only by name.
        let named = try addPreset("Named", to: model), old = try add("Two", to: model, order: 2)
        old.presetName = "Named"
        let oldUID = old.uid, namedUID = named.uid
        try await model.saveActiveProject(to: archive)
        let saved = try await model.inspectProjectArchive(at: archive).stateSnapshot.workspace
        #expect(Set(saved?.showPresets.map(\.uid) ?? []) == [uid, namedUID])

        unlinked.sourceLanguage = "eng"
        try await model.openProject(from: archive)
        #expect(preset.openingTemplateASSPath == "/Users/private/opening.ass" && unlinked.sourceLanguage == "eng")
        #expect(model.fetchPresets().count == 3 && model.fetchJob(uid: oldUID)?.presetUID == namedUID)

        preset.glossaryEntries.append(.init(term: "ame", readingOrAlias: "Rain"))
        try model.container.mainContext.save()
        try add("Stays", to: model, order: 3)
        let titles = model.orderedQueueJobs().map(\.title)
        try await model.openProjectOrAsk(from: archive, undoManager: nil)
        let request = try #require(model.presentation.projectPresetConflict)
        #expect(request.conflict.names == ["River"] && request.url == archive)
        #expect(model.orderedQueueJobs().map(\.title) == titles && preset.glossaryEntries.count == 2)
        #expect(!model.presentation.projectBusy)

        let host = NSHostingView(rootView: Text("Project").modifier(WorkspaceProjectAlerts()).environment(model))
        host.layoutSubtreeIfNeeded()
        model.resolveProjectPresetConflict(request, presets: .keepCurrent, undoManager: nil)
        try await settle(model) { model.fetchJobs().count == 2 }
        #expect(model.presentation.projectPresetConflict == nil && model.presentation.projectError == nil)
        #expect(preset.glossaryEntries.count == 2 && model.fetchJob(uid: job)?.presetUID == uid)

        try await model.openProject(from: archive, presets: .useProject)
        #expect(preset.glossaryEntries.map(\.term) == ["kawa"] && model.fetchPresets().count == 3)
        #expect(model.styleSampleData(filename: "style.png", presetUID: uid) != nil)

        model.deletePreset(uid: uid)
        try await model.openProject(from: archive)
        #expect(model.fetchPresets().contains { $0.uid == uid } && model.fetchJob(uid: job)?.presetUID == uid)
        await close(model)
    }

    @Test func importAddsOnlyDifferentPresets() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try fixture(), same = try addPreset("Same", to: model), changed = try addPreset("Changed", to: model)
        try add("One", to: model, preset: same)
        try add("Two", to: model, order: 2, preset: changed)
        try await model.saveActiveProject(to: archive)
        try await model.importProject(from: archive)
        #expect(model.fetchPresets().count == 2 && model.fetchJobs().count == 4)
        #expect(model.fetchJobs().count { $0.presetUID == same.uid } == 2)

        changed.sourceLanguage = "eng"
        try await model.importProject(from: archive)
        let copy = try #require(model.fetchPresets().first { ![same.uid, changed.uid].contains($0.uid) })
        #expect(model.fetchPresets().count == 3 && copy.sourceLanguage == "jpn" && changed.sourceLanguage == "eng")
        #expect(model.fetchJobs().count { $0.presetUID == same.uid } == 3 && model.fetchJobs().count { $0.presetUID == copy.uid } == 1)
        await close(model)
    }

    // MARK: A-04

    @Test(arguments: [false, true])
    func draftsStayInTheirProject(opens: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try fixture(), undo = UndoManager()
        try add("One", to: model)
        try await model.saveActiveProject(to: archive)
        #expect(model.loadTimingFixerFromActiveJob() && !model.timingFixerCues.isEmpty)
        model.aiDraftsRows = [.init(id: "old", index: 1, startMs: 0, endMs: 900, sourceText: "kawa", englishText: "Old draft",
                                    romajiText: "kawa", speakerLabel: "", confidence: .high)]
        model.aiDraftsSelectedRowID = "old"
        model.aiDraftsIsGenerating = true
        let running = Task<Void, Never> { while !Task.isCancelled { await Task.yield() } }
        model.aiDraftsTask = running
        model.relayPrimaryCues = [.init(index: 1, startMs: 0, endMs: 900, rawText: "kawa")]
        model.clearTimingFixerQueue(undoManager: undo)
        undo.undo()
        #expect(!model.timingFixerCues.isEmpty)
        // This undo manager is not the one that a new project empties.
        model.clearTimingFixerQueue(undoManager: undo)

        if opens { try await model.openProject(from: archive) } else { try await model.newProject() }
        await running.value
        #expect(model.aiDraftsRows.isEmpty && model.aiDraftsSelectedRowID == nil && !model.aiDraftsIsGenerating && model.aiDraftsTask == nil)
        #expect(model.relayPrimaryCues.isEmpty && model.relayDraftItems.isEmpty)
        #expect(model.timingFixerCues.isEmpty && model.timingFixerSourceJobUID == nil && model.timingFixerSelectedCueID == nil)
        undo.undo()
        #expect(model.timingFixerCues.isEmpty)
        if !opens { try add("New", to: model) }
        #expect(model.commitAIDraftToActiveJob() == 0)
        #expect(model.fetchCues().map(\.editedText) == [opens ? "One" : "New"])
        await close(model)
    }

    // MARK: A-06 and A-07

    @Test func replacedEpisodesLeaveNoFiles() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let client = Spotlight(), model = try fixture(client), files = FileManager.default
        let preset = try addPreset("River", to: model)
        preset.cleanCopy = true
        let first = try add("One", to: model, preset: preset), one = first.uid
        first.vocalIsolationModeOverride = .spectralVocalFocus
        first.isSpotlightIndexingEnabled = true
        try model.container.mainContext.save()
        try await model.saveActiveProject(to: archive)
        let two = try add("Two", to: model, order: 2).uid
        #expect(files.fileExists(atPath: directory(two, model)))

        // A failed save keeps all files.
        model.beforeModelSave = { throw CocoaError(.fileWriteNoPermission) }
        await #expect(throws: CocoaError.self) { try await model.openProject(from: archive) }
        model.beforeModelSave = nil
        #expect(files.fileExists(atPath: directory(two, model)) && model.fetchJobs().count == 2)

        try await model.openProject(from: archive)
        await model.waitForSpotlightTasks()
        #expect(!files.fileExists(atPath: directory(two, model)) && files.fileExists(atPath: directory(one, model)))
        #expect(try model.projectStorage.project(one).translatorNotes.load().first?.noteText == "One")
        #expect(await client.deleted.contains(SpotlightIndexEngine.domainIdentifier(for: two)))
        #expect(await client.indexed.contains(SpotlightIndexEngine.domainIdentifier(for: one)))

        model.deletePreset(uid: preset.uid)
        try await model.newProject()
        await model.waitForSpotlightTasks()
        #expect(!files.fileExists(atPath: directory(one, model)) && model.fetchJobs().isEmpty)
        #expect(await client.deleted.contains(SpotlightIndexEngine.domainIdentifier(for: one)))

        try await model.openProject(from: archive)
        let opened = try #require(model.fetchJob(uid: one))
        #expect(opened.vocalIsolationModeOverride == .spectralVocalFocus && opened.isSpotlightIndexingEnabled)
        #expect(model.fetchPresets().first?.cleanCopy == true && files.fileExists(atPath: directory(one, model)))
        await close(model)
    }

    @Test func olderArchivesKeepTheNewSettings() {
        let job = ExtractionJob(title: "One", sourcePath: ""), preset = ShowPreset(name: "River")
        job.vocalIsolationModeOverride = .off
        job.isSpotlightIndexingEnabled = true
        preset.cleanCopy = true
        ArchivedExtractionJob(uid: job.uid, title: "Older", sourcePath: "").apply(to: job)
        ArchivedShowPreset(uid: preset.uid, name: "Older").apply(to: preset)
        #expect(job.title == "Older" && job.vocalIsolationModeOverride == .off && job.isSpotlightIndexingEnabled)
        #expect(preset.name == "Older" && preset.cleanCopy)
        let fresh = ExtractionJob(archived: .init(uid: UUID(), title: "New", sourcePath: ""))
        #expect(fresh.vocalIsolationModeOverride == nil && !fresh.isSpotlightIndexingEnabled)
    }

    // MARK: A-08

    @Test func savedProjectsGoWithoutAQuestion() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try fixture()
        #expect(try !model.needsSaveBeforeTransition())
        let job = try add("One", to: model)
        #expect(try model.needsSaveBeforeTransition() && !model.hasProjectFile)
        model.requestNewProject(undoManager: nil)
        #expect(model.presentation.projectTransition == .newProject && model.fetchJobs().count == 1)
        model.presentation.projectTransition = nil

        try await model.saveActiveProject(to: archive)
        #expect(try !model.needsSaveBeforeTransition() && model.hasProjectFile)
        model.updateCueText(uid: try #require(model.fetchCues(for: job.uid).first).uid, newText: "Edit")
        model.requestOpenProject(undoManager: nil)
        #expect(model.presentation.projectTransition == .openProject)
        model.presentation.projectTransition = nil
        try await model.saveActiveProject(to: archive)

        // Without its file, a project is the only copy.
        let moved = root.appending(component: "Moved.stts")
        try FileManager.default.moveItem(at: archive, to: moved)
        #expect(try model.needsSaveBeforeTransition())
        try FileManager.default.moveItem(at: moved, to: archive)

        model.requestNewProject(undoManager: nil)
        #expect(model.presentation.projectTransition == nil)
        try await settle(model) { model.fetchJobs().isEmpty }
        #expect(model.presentation.projectError == nil && model.activeProjectFileURL == nil)
        await close(model)
    }

    private func settle(_ model: AppModel, until done: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while !done() || model.presentation.projectBusy, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(done() && !model.presentation.projectBusy)
    }
}
