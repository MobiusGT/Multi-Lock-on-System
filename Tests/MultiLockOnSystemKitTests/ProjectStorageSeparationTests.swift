import Foundation
import MultiLockOnSystemKit
import Testing

@Suite("12-10b · Project storage separation")
struct ProjectStorageSeparationTests {
    private let root = URL.temporaryDirectory.appending(component: UUID().uuidString, directoryHint: .isDirectory)
    private let id = UUID()
    private var layout: ProjectStorageLayout { .init(baseURL: root) }
    private var cache: StageCacheManager { .init(rootDirectory: root) }
    private var job: URL { root.appending(path: "jobs/\(id.uuidString)") }
    private var sessions: SubCompareSessionStore { .init(rootDirectory: root) }
    private let fm = FileManager.default

    @Test("A2-39 Speaker centroids are private, bounded and scoped to one completed run")
    func privateSpeakerCentroids() throws {
        defer { try? fm.removeItem(at: root) }
        let speakers = [EpisodeSpeakerCentroid(speakerID: "A", embedding: [0, 1])]
        try cache.saveStage15STT([], fingerprint: "one", jobUID: id, speakerCentroids: speakers)
        let file = cache.stage15SpeakerCentroidsURL(for: id)
        let saved = try Data(contentsOf: file)
        #expect(try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(cache.loadStage15SpeakerCentroids(jobUID: id, fingerprint: "one") == speakers)
        #expect(cache.loadStage15SpeakerCentroids(jobUID: id, fingerprint: "other") == nil)
        var padded = saved
        padded.append(Data(repeating: 32, count: StageCacheManager.centroidByteLimit))
        try padded.write(to: file)
        #expect(cache.loadStage15SpeakerCentroids(jobUID: id) == nil)
        try cache.saveStage15STT([], fingerprint: "one", jobUID: id)
        #expect(!fm.fileExists(atPath: file.path))
        try saved.write(to: file)
        #expect(cache.loadStage15SpeakerCentroids(jobUID: id, fingerprint: "one") == nil)
    }

    private func write(_ bytes: String, to url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes.utf8).write(to: url)
    }

    @Test("Single and global purges leave every human file intact", arguments: [false, true])
    func separation(all: Bool) throws {
        defer { try? fm.removeItem(at: root) }
        let other = UUID()
        let project = layout.project(id)
        var originals: [URL: Data] = [:]
        for folder in ProjectStorageLayout.Folder.allCases {
            let file = try project.directory(for: folder, create: true).appending(component: "original")
            try write(folder.rawValue, to: file)
            originals[file] = Data(folder.rawValue.utf8)
        }
        for uid in [id, other] {
            try cache.saveStage1Cues([], fingerprint: "stage", jobUID: uid)
            try write("peaks", to: cache.jobDirectory(for: uid).appending(component: "peaks.bin"))
        }
        for url in [layout.cacheRoot, cache.jobDirectory(for: id)] {
            #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        }
        for url in [layout.projectsRoot, project.directory] {
            #expect(try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true)
        }
        if all { cache.clearAllJobCaches() } else { cache.clearJobCache(jobUID: id) }
        #expect(!fm.fileExists(atPath: cache.jobDirectory(for: id).path))
        #expect(fm.fileExists(atPath: cache.jobDirectory(for: other).path) == !all)
        for (file, data) in originals { #expect(try Data(contentsOf: file) == data) }
    }

    @Test("Existing stage results remain resumable, with human data outside the adopted cache")
    func adoptStages() throws {
        defer { try? fm.removeItem(at: root) }
        let cue = CachedStage1Cue(index: 1, startMs: 10, endMs: 2_000, rawText: "Original")
        try write("untouched", to: job.appending(path: "translator_notes/one"))
        try write("untouched", to: job.appending(path: "unrecognized/other"))
        try write("[]", to: job.appending(path: "stage1/cues.json"))
        try JSONEncoder().encode([cue]).write(to: job.appending(path: "stage1/cues.json"))
        #expect(cache.loadStage1Cues(jobUID: id) == [cue])
        #expect(cache.stage1CuesURL(for: id).path.hasSuffix("Cache/\(id)/stage1/cues.json"))
        try write("[]", to: job.appending(path: "stage1/cues.json"))
        #expect(cache.loadStage1Cues(jobUID: id) == [cue])
        cache.clearAllJobCaches()
        #expect(cache.loadStage1Cues(jobUID: id) == nil)
        #expect(try Data(contentsOf: job.appending(path: "translator_notes/one")) == Data("untouched".utf8))
        #expect(try Data(contentsOf: job.appending(path: "unrecognized/other")) == Data("untouched".utf8))
    }

    @Test("Clear before migration protects legacy checkpoints, notes, frames and reserved folders")
    func legacyPurge() throws {
        defer { try? fm.removeItem(at: root) }
        let paths = ["checkpoints/one", "theater_qc/qc_frames/one", "qc_frames/two",
                     "theater_qc_notes.json", "export_history/one", "translator_notes/one"]
        for path in paths { try write(path, to: job.appending(path: path)) }
        try write("discard", to: job.appending(path: "stage1/cues.json"))
        cache.clearAllJobCaches()
        #expect(!fm.fileExists(atPath: job.appending(path: "stage1").path))
        for path in paths { #expect(try Data(contentsOf: job.appending(path: path)) == Data(path.utf8)) }
        try layout.migrateLegacyData(for: id)
        #expect(!fm.fileExists(atPath: job.path))
        #expect(try Data(contentsOf: layout.project(id).theaterQC.notesURL) == Data("theater_qc_notes.json".utf8))
        for file in ["one", "two"] {
            #expect(fm.fileExists(atPath: layout.project(id).theaterQC.framesDirectory.appending(component: file).path))
        }
    }

    @Test("Project access migrates both layouts once, preserving existing and conflicting data", arguments: [false, true])
    func migrate(session: Bool) throws {
        defer { try? fm.removeItem(at: root) }
        let oldCheckpoints = session ? sessions.sessionsDirectory.appending(component: "\(id)_checkpoints")
            : job.appending(component: "checkpoints")
        let oldQC = session ? sessions.sessionsDirectory.appending(component: "\(id)_theater_qc")
            : job.appending(component: "theater_qc")
        let checkpoint = EpisodeCheckpoint(name: "Take 1", sourceKind: session ? .subCompareSession : .extractionJob,
                                           episodeTitle: "Episode", cues: [])
        try EpisodeCheckpointStore(directory: oldCheckpoints).save(checkpoint)
        let note = TheaterQCNote(timestampMs: 100, category: .typo, note: "Review")
        let legacy = TheaterQCNoteStore(directory: oldQC)
        try legacy.save([note])
        let png = Data([137, 80, 78, 71, 13, 10, 26, 10])
        let relative = try legacy.writeFrame(pngData: png, filename: "grab.png")
        let project = layout.project(id)
        let conflict = project.checkpoints.directory.appending(component: "other.json")
        try write("legacy", to: oldCheckpoints.appending(component: "other.json"))
        try write("current", to: conflict)
        #expect(try project.checkpoints.load(id: checkpoint.id) == checkpoint)
        #expect(try project.theaterQC.load() == [note])
        let frame = try #require(project.theaterQC.frameURL(relativePath: relative))
        #expect(try Data(contentsOf: frame) == png)
        #expect(frame.deletingLastPathComponent().lastPathComponent == "qc_frames")
        #expect(frame.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == id.uuidString)
        #expect(!fm.fileExists(atPath: oldCheckpoints.path))
        #expect(!fm.fileExists(atPath: oldQC.path))
        let archive = project.directory.appending(component: "migration_conflicts")
        let archived = try #require(fm.contentsOfDirectory(at: archive, includingPropertiesForKeys: nil).first)
        #expect(try Data(contentsOf: archived.appending(component: "other.json")) == Data("legacy".utf8))
        let before = try fm.subpathsOfDirectory(atPath: root.path).sorted()
        try layout.migrateLegacyData(for: id)
        #expect(try fm.subpathsOfDirectory(atPath: root.path).sorted() == before)
        #expect(try Data(contentsOf: conflict) == Data("current".utf8))
    }

    @Test("An interrupted migration resumes after removing an unsafe legacy file")
    func retry() throws {
        defer { try? fm.removeItem(at: root) }
        let target = root.appending(component: "outside")
        try write("safe", to: target)
        try write("saved", to: job.appending(path: "checkpoints/file"))
        let bad = job.appending(component: "theater_qc_notes.json")
        try fm.createSymbolicLink(at: bad, withDestinationURL: target)
        #expect(throws: (any Error).self) { try layout.migrateLegacyData(for: id) }
        try fm.removeItem(at: bad)
        try write("notes", to: bad)
        try layout.migrateLegacyData(for: id)
        #expect(try Data(contentsOf: target) == Data("safe".utf8))
        #expect(try Data(contentsOf: layout.project(id).checkpoints.directory.appending(component: "file")) == Data("saved".utf8))
        #expect(try Data(contentsOf: layout.project(id).theaterQC.notesURL) == Data("notes".utf8))
    }

    @Test("Reject invalid IDs and symlinks in parent, project, cache, stage and legacy paths")
    func confinement() throws {
        defer { try? fm.removeItem(at: root) }
        for invalid in ["", "..", "../\(id)", "\(id)/", "\(id)\\file", "\(id)\0"] {
            #expect(throws: (any Error).self) { try layout.projectDirectory(for: invalid) }
            #expect(throws: (any Error).self) { try layout.cacheDirectory(for: invalid) }
        }
        let outside = root.appending(component: "outside")
        let sentinel = outside.appending(path: "\(id)/stage1/cues.json")
        try write("safe", to: sentinel)
        for path in ["Projects", "Projects/\(id)", "Projects/\(id)/theater_qc", "jobs", "jobs/\(id)/checkpoints",
                     "Cache", "Cache/\(id)", "Cache/\(id)/stage1"] {
            let link = root.appending(path: path)
            try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.createSymbolicLink(at: link, withDestinationURL: outside)
            if path.hasPrefix("Cache") {
                #expect(throws: (any Error).self) { try cache.saveStage1Cues([], fingerprint: "", jobUID: id) }
                cache.clearAllJobCaches()
            } else {
                #expect(throws: (any Error).self) { try layout.project(id).theaterQC.save([]) }
            }
            #expect(try Data(contentsOf: sentinel) == Data("safe".utf8))
            if fm.fileExists(atPath: link.path) { try fm.removeItem(at: link) }
        }
    }

    @Test("Only explicit deletion removes current and legacy project data", arguments: [false, true])
    func deletion(session: Bool) throws {
        defer { try? fm.removeItem(at: root) }
        try layout.project(id).theaterQC.save([])
        try cache.saveStage15STT([], fingerprint: "speech", jobUID: id)
        let legacy = ["\(id)_checkpoints", "\(id)_theater_qc"].map { sessions.sessionsDirectory.appending(component: $0) }
        for url in legacy + [job] { try write("old", to: url.appending(component: "item")) }
        if session {
            try sessions.save(SubCompareSession(id: id))
            try sessions.delete(id: id)
            #expect(sessions.loadLastActive() == nil)
        } else {
            try cache.deleteJob(jobUID: id)
        }
        for url in legacy + [job, layout.project(id).directory, cache.jobDirectory(for: id)] {
            #expect(!fm.fileExists(atPath: url.path))
        }
    }
}
