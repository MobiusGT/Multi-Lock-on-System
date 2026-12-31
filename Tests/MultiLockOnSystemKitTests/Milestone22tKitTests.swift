import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("22t Workspace archives")
struct Milestone22tKitTests {
    private let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    private var archive: URL { root.appending(component: "Series.stts") }
    private var layout: ProjectStorageLayout { .init(baseURL: root) }
    private var target: ProjectStorageLayout { .init(baseURL: root.appending(component: "opened")) }

    private func write(_ count: Int) throws -> ArchivedWorkspaceSnapshot {
        let sample = StyleSampleReference(filename: "style.png", label: "Line", zone: .bottom,
                                          timestampSeconds: 1, pixelWidth: 1, pixelHeight: 1)
        let preset = ArchivedShowPreset(uid: UUID(), name: "River", styleSamples: [sample])
        let png = try #require(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="))
        _ = try StyleSampleStorage.writePNGData(png, filename: sample.filename, rootDirectory: root, presetUID: preset.uid)
        var episodes: [ArchivedWorkspaceEpisode] = []
        for n in 1...count {
            let job = ArchivedExtractionJob(uid: UUID(), title: "Part \(n)", sourcePath: "/Users/private/\(n).mov",
                                            presetUID: preset.uid, cueCount: 1, queueOrder: n)
            let text = #"Plan B:\NGo /whispers/ now"#
            let cue = ArchivedSubtitleCue(jobUID: job.uid, index: 1, startMs: 0, endMs: 850, editedText: text)
            let event = KaraokeScriptEvent(isComment: false, layer: 0, startMs: 0, endMs: 850, style: "OP", text: "hi")
            let block = ImportedKaraokeBlock(name: "OP", section: .op, scriptInfo: [], styles: [],
                                            lines: [.init(event: event, sourceCueID: cue.uid)])
            let karaoke = ZGMFXKaraokeState(rawLyrics: "hi", songStartMs: 0, songEndMs: 850, importedBlocks: [block])
            episodes.append(.init(job: job, cues: [cue], karaokeState: karaoke))
            let project = layout.project(job.uid)
            try project.checkpoints.save(.init(name: "One", sourceKind: .extractionJob, episodeTitle: job.title,
                                               cues: [], karaokeBlocks: [block]))
            try project.translatorNotes.save([.init(cueID: cue.uid, startMs: 0, endMs: 850, noteText: "River \(n)")])
            try project.theaterQC.save([.init(timestampMs: 0, cueID: cue.uid, cueTextSnapshot: text,
                                              category: .translation, note: "Check \(n)")])
            try project.exportHistory.save(.init(format: .ass, destinationPaths: ["/Users/private/\(n).ass"], subtitleRevision: n))
            try Data("secret".utf8).write(to: project.directory.appending(component: "secrets.json"))
        }
        let signature = AcousticThemeSignature(label: "OP", sampleRate: 8000, frameLength: 80, hopLength: 40,
                                               bandCount: 1, frameCount: 1, durationMs: 10, scale: 1, quantizedFrames: Data([8]))
        let session = SubCompareSession(title: "Mix", tracks: [
            .init(slotIndex: 0, label: "One", sourcePath: "/Users/private/1.srt", sourceJobUID: episodes[0].job.uid, cues: [])
        ])
        var workspace = ArchivedWorkspaceSnapshot(episodes: episodes, showPresets: [preset],
            themeSignaturesByPreset: [preset.uid: [signature]], selectedJobUID: episodes.last?.job.uid, subCompareSession: session)
        try ProjectArchiveEngine.createWorkspaceArchive(projectTitle: "Series", appVersion: "1.3.0",
            workspace: workspace, storageLayout: layout, to: archive)
        for i in episodes.indices { workspace.episodes[i].job.sourcePath = "\(i + 1).mov" }
        workspace.subCompareSession?.tracks[0].sourcePath = nil
        return workspace
    }

    @Test func completeWorkspace() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let expected = try write(3)
        let preview = try ProjectArchiveEngine.inspect(archiveURL: archive)
        let manifest = preview.manifest
        #expect(preview.integrityStatus.isVerified)
        #expect(manifest.schemaVersion == 2 && manifest.resolvedEpisodeCount == 3)
        #expect(manifest.cueCount == 3 && manifest.theaterQCNoteCount == 3 && manifest.checkpointCount == 3)
        #expect(manifest.translatorNoteCount == 3 && manifest.exportRecordCount == 3)
        #expect(preview.stateSnapshot.workspace == expected)
        for entry in try SafeZipArchive.read(from: archive) {
            let text = String(decoding: entry.data, as: UTF8.self)
            #expect(!text.contains("private") && !text.contains("secret"))
            if entry.path == "manifest.json" { continue }
            let digest = try #require(manifest.files.first { $0.relativePath == entry.path })
            #expect(digest.sha256Hex == ProjectArchiveEngine.sha256Hex(entry.data))
        }
        let result = try await ProjectArchiveEngine.restoreWorkspaceAndCommit(from: archive, to: target, policy: .replaceExisting) {
            #expect($0 == expected)
        }
        #expect(preview.presetAssetFilesCount == 1)
        #expect(StyleSampleStorage.readPNGData(filename: "style.png", rootDirectory: target.baseURL,
                                                presetUID: result.showPresets[0].uid) != nil)
        for ep in result.episodes {
            let project = target.project(ep.job.uid)
            #expect(try project.theaterQC.load().first?.cueID == ep.cues[0].uid)
            #expect(try project.translatorNotes.load().first?.cueID == ep.cues[0].uid)
            #expect(try project.checkpoints.list().count == 1)
            #expect(try project.exportHistory.list().count == 1)
        }
    }

    @Test func remapAndRollback() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let expected = try write(2)
        let originalIDs = Set(expected.episodes.map(\.job.uid))
        let copy = try await ProjectArchiveEngine.restoreWorkspaceAndCommit(
            from: archive, to: layout, policy: .createAsNewCopy, existingProjectIDs: originalIDs,
            existingPresetIDs: [expected.showPresets[0].uid], existingCueIDs: Set(expected.episodes.flatMap { $0.cues.map(\.uid) })
        ) { _ in }
        #expect(copy.subCompareSession?.id != expected.subCompareSession?.id)
        #expect(copy.subCompareSession?.tracks.first?.sourceJobUID == copy.episodes[0].job.uid)
        #expect(copy.selectedJobUID == copy.episodes[1].job.uid)
        #expect(copy.showPresets[0].uid != expected.showPresets[0].uid)
        for (before, after) in zip(expected.episodes, copy.episodes) {
            #expect(!originalIDs.contains(after.job.uid))
            #expect(after.job.presetUID == copy.showPresets[0].uid)
            #expect(after.cues[0].uid != before.cues[0].uid && after.cues[0].jobUID == after.job.uid)
            #expect(after.karaokeState?.importedBlocks?.first?.lines.first?.sourceCueID == after.cues[0].uid)
            for ep in [before, after] {
                #expect(try layout.project(ep.job.uid).translatorNotes.load().first?.cueID == ep.cues[0].uid)
            }
        }
        let marker = layout.project(expected.episodes[1].job.uid).directory.appending(component: "secrets.json")
        do {
            try await ProjectArchiveEngine.restoreWorkspaceAndCommit(from: archive, to: layout, policy: .replaceExisting) { _ in
                throw CancellationError()
            }
            Issue.record("A failed model save must roll back every file.")
        } catch is CancellationError {}
        #expect(try String(contentsOf: marker, encoding: .utf8) == "secret")
    }

    @Test func limitsAndLocksProtectTheDestination() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let value = try write(2)
        let bytes = try Data(contentsOf: archive)
        #expect(throws: SafeZipError.self) {
            try ProjectArchiveEngine.createWorkspaceArchive(projectTitle: "Series", appVersion: "1.3.0",
                workspace: value, storageLayout: layout, to: archive, limits: .init(maxEntryCount: 2))
        }
        #expect(try Data(contentsOf: archive) == bytes)
        let lock = try target.project(value.episodes[1].job.uid).acquireLock()
        defer { lock.release() }
        await #expect(throws: ProjectLockError.self) {
            try await ProjectArchiveEngine.restoreWorkspaceAndCommit(from: archive, to: target, policy: .replaceExisting) { _ in
                Issue.record("A locked episode must prevent the entire commit.")
            }
        }
        #expect(!FileManager.default.fileExists(atPath: target.project(value.episodes[0].job.uid).directory.path))
    }

    @Test func legacyAndInvalid() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let job = ArchivedExtractionJob(uid: UUID(), title: "One", sourcePath: "one.mov")
        let v1 = ProjectArchiveStateSnapshot(job: job)
        try ProjectArchiveEngine.createArchive(projectID: job.uid, projectTitle: "Series", episodeTitle: job.title,
                                               appVersion: "1.3.0", stateSnapshot: v1, storageLayout: layout, to: archive)
        let preview = try ProjectArchiveEngine.inspect(archiveURL: archive)
        #expect(preview.manifest.episodeCount == nil && preview.manifest.resolvedEpisodeCount == 1)
        #expect(preview.stateSnapshot.workspace == nil)
        let old = try ProjectArchiveEngine.restoreFiles(from: archive, to: target)
        #expect(old.remappedSnapshot == v1)
        let new = try await ProjectArchiveEngine.restoreWorkspaceAndCommit(from: archive, to: target, policy: .replaceExisting) { _ in }
        #expect(new.episodes.first?.job == job)
        _ = try write(2)
        var entries = try SafeZipArchive.read(from: archive)
        let index = try #require(entries.firstIndex { $0.path == "manifest.json" })
        var manifest = try JSONDecoder().decode(ProjectArchiveManifest.self, from: entries[index].data)
        manifest.files[0].sha256Hex = String(repeating: "0", count: 64)
        entries[index].data = try JSONEncoder().encode(manifest)
        try SafeZipArchive.write(entries: entries, to: archive)
        #expect(throws: ProjectArchiveError.self) { try ProjectArchiveEngine.inspect(archiveURL: archive) }
        manifest.schemaVersion = 3
        entries[index].data = try JSONEncoder().encode(manifest)
        try SafeZipArchive.write(entries: entries, to: archive)
        #expect(throws: ProjectArchiveError.unsupportedVersion(3)) { try ProjectArchiveEngine.inspect(archiveURL: archive) }
    }
}
