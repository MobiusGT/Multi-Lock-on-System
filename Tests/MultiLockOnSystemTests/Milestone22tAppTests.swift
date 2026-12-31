import AppKit
import MultiLockOnSystemKit
import SwiftData
import SwiftUI
import Testing
@testable import MultiLockOnSystem

@Suite("22t Project files and episode switching", .serialized, .onScreen)
@MainActor
struct Milestone22tAppTests {
    private let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    private var archive: URL { root.appending(component: "projectA.stts") }

    private func fixture() throws -> AppModel {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let container = try ModelContainer(for: ExtractionJob.self, SubtitleCue.self, ShowPreset.self,
                                            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        return AppModel(container: container, audioOutputEnabled: false, assetsRootOverride: root)
    }

    @discardableResult
    private func add(_ name: String, to model: AppModel, order: Int, preset: UUID? = nil) throws -> UUID {
        let job = ExtractionJob(title: name, sourcePath: "", presetUID: preset, cueCount: 1, videoCodec: "offline")
        job.queueOrder = order
        let cue = SubtitleCue(jobUID: job.uid, index: 1, startMs: 0, endMs: 900, engineAText: "", engineBText: "", editedText: name)
        model.container.mainContext.insert(job)
        model.container.mainContext.insert(cue)
        try model.container.mainContext.save()
        let event = KaraokeScriptEvent(isComment: false, layer: 0, startMs: 0, endMs: 900, style: "OP", text: "sun")
        let song = ImportedKaraokeBlock(name: "Song", section: .op, scriptInfo: [], styles: [],
                                        lines: [.init(event: event, sourceCueID: cue.uid)])
        try model.zgmfxStore.saveKaraokeState(.init(rawLyrics: "sun", songStartMs: 0, songEndMs: 900,
                                                    importedBlocks: [song]), jobUID: job.uid)
        return job.uid
    }

    @Test func saveNewOpen() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try fixture(), preset = ShowPreset(name: "River")
        model.container.mainContext.insert(preset)
        let first = try add("A1", to: model, order: 1, preset: preset.uid)
        let second = try add("A2", to: model, order: 2, preset: preset.uid)
        #expect(model.hasUnsavedProjectChanges)
        model.selectEpisode(uid: second)
        model.subCompareTracks = [.init(slotIndex: 0, label: "Review", sourceJobUID: first, cues: [])]
        let session = model.subCompareSessionID
        let edited = try #require(model.selectedCueUID)
        model.updateCueText(uid: edited, newText: "Last edit")
        try await model.saveActiveProject(to: archive)
        #expect(model.windowProjectSubtitle == "projectA.stts")
        model.requestNewProject(undoManager: nil)
        #expect(model.presentation.projectTransition == .newProject)
        model.presentation.projectTransition = nil
        try await model.newProject()
        #expect(model.fetchJobs().isEmpty && model.fetchCues().isEmpty && model.subCompareTracks.isEmpty)
        #expect(model.activeProjectFileURL == nil && model.windowProjectSubtitle == "Untitled Project")
        #expect(model.fetchPresets().map(\.uid) == [preset.uid])
        let b = try add("B", to: model, order: 1)
        model.selectEpisode(uid: b)
        let bad = root.appending(component: "broken.stts")
        try Data("broken".utf8).write(to: bad)
        await #expect(throws: (any Error).self) { try await model.openProject(from: bad) }
        #expect(model.fetchJobs().map(\.uid) == [b] && model.selectedJobUID == b)
        #expect(model.fetchCues().first?.editedText == "B" && model.activeProjectFileURL == nil)
        model.beforeModelSave = { throw CocoaError(.fileWriteNoPermission) }
        await #expect(throws: CocoaError.self) { try await model.openProject(from: archive) }
        model.beforeModelSave = nil
        #expect(model.fetchJobs().map(\.uid) == [b] && model.fetchCues().first?.editedText == "B")
        #expect(model.activeProjectFileURL == nil && model.selectedJobUID == b)
        try await model.openProject(from: archive)
        #expect(model.orderedQueueJobs().map(\.uid) == [first, second] && model.selectedJobUID == second)
        #expect(model.fetchCue(uid: edited)?.editedText == "Last edit")
        #expect(model.subCompareSessionID == session && model.subCompareTracks.count == 1)
        #expect(model.activeProjectFileURL == archive && !model.hasUnsavedProjectChanges)
        #expect(model.fetchPresets().count == 1)
        await model.karaokeStateRestoreTask?.value
        #expect(model.karaokeLyricsText == "sun")
        model.karaokeLyricsText = "rain"
        #expect(model.hasUnsavedProjectChanges)
        model.updateCueText(uid: edited, newText: "Another edit")
        #expect(model.windowProjectSubtitle == "projectA.stts — Edited")
        try await model.saveActiveProject(to: archive)
        try await model.openProject(from: archive)
        #expect(model.fetchCue(uid: edited)?.editedText == "Another edit")
        #expect(!model.hasUnsavedProjectChanges)
        await model.teardownAllPlaybackControllers()
    }

    @Test func importAlongside() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try fixture()
        let a = try add("A1", to: model, order: 1)
        let other = try add("A2", to: model, order: 2)
        model.selectEpisode(uid: other)
        let oldCues = Set(model.fetchCues().map(\.uid))
        try await model.saveActiveProject(to: archive)
        try await model.newProject()
        let b = try add("B", to: model, order: 1)
        model.selectEpisode(uid: b)
        let ongoing = model.selectedCueUID
        let destination = root.appending(component: "B.stts")
        try await model.saveActiveProject(to: destination)
        try await model.importProject(from: archive)
        let jobs = model.orderedQueueJobs()
        try #require(jobs.count == 3 && model.fetchCues().count == 3)
        #expect(jobs.map(\.title) == ["B", "A1", "A2"])
        #expect(jobs[0].uid == b && model.fetchCues(for: b).first?.uid == ongoing)
        #expect(model.activeProjectFileURL == destination && model.hasUnsavedProjectChanges)
        #expect(model.selectedJobUID == jobs[1].uid)
        for job in jobs.dropFirst() {
            #expect(![a, other].contains(job.uid))
            let cue = try #require(model.fetchCues(for: job.uid).first)
            #expect(!oldCues.contains(cue.uid))
            let state = try #require(model.zgmfxStore.loadKaraokeState(jobUID: job.uid))
            #expect(state.importedBlocks?.first?.lines.first?.sourceCueID == cue.uid)
        }
        await model.teardownAllPlaybackControllers()
    }

    @Test func switchAndQuickAdd() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try fixture()
        model.sidebar = .karaoke
        let last = try add(String(repeating: "Episode ", count: 80), to: model, order: 2)
        let first = try add("First", to: model, order: 1)
        model.selectEpisode(uid: first)
        model.switchToNextEpisode()
        #expect(model.selectedJobUID == last && model.karaokeJobUID == last)
        #expect(model.selectedCueUID == model.fetchCues(for: last).first?.uid)
        model.switchToPreviousEpisode()
        #expect(model.selectedJobUID == first)
        let subtitles = root.appending(component: "Third.srt")
        try "1\n00:00:01,000 --> 00:00:02,000\nThird line\n".write(to: subtitles, atomically: true, encoding: .utf8)
        await model.beginSubtitleImport(subtitleURL: subtitles, asEpisode: true).value
        #expect(model.sidebar == .karaoke && model.fetchJobs().count == 3)
        #expect(model.selectedJobUID == model.orderedQueueJobs().last?.uid)
        model.switchToPreviousEpisode()
        #expect(model.selectedJobUID == last)
        let host = NSHostingView(rootView: EpisodeSwitcherToolbarMenu().environment(model).modelContainer(model.container))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 880, height: 560),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        #expect(host.fittingSize.width > 0 && host.fittingSize.width < 240)
        #expect(host.fittingSize.height < 56)
        await model.teardownAllPlaybackControllers()
    }

    @Test func transitionGuard() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let model = try fixture()
        let uid = try add("Keep", to: model, order: 1)
        model.isExtracting = true
        model.requestNewProject(undoManager: nil)
        #expect(model.presentation.projectError != nil && model.presentation.projectTransition == nil)
        model.presentation.projectError = nil
        model.requestOpenProject(undoManager: nil)
        #expect(model.presentation.projectError != nil && model.presentation.projectTransition == nil)
        await #expect(throws: ProjectArchiveError.self) { try await model.newProject() }
        model.isExtracting = false
        model.subReviewTools.run(.timingSyllables(line: 1, of: 2), process: {}) {}
        await #expect(throws: ProjectArchiveError.self) { try await model.openProject(from: archive) }
        #expect(model.fetchJobs().map(\.uid) == [uid])
        await model.subReviewTools.finish()
        await model.teardownAllPlaybackControllers()
    }
}
