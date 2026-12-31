import Foundation
import Testing
@testable import MultiLockOnSystemKit

@Suite("22v Workspace archives, frame rounding and rows")
struct Milestone22vKitTests {
    private let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    private var archive: URL { root.appending(component: "Series.stts") }
    private var layout: ProjectStorageLayout { .init(baseURL: root) }
    private var target: ProjectStorageLayout { .init(baseURL: root.appending(component: "opened")) }
    private static let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!

    private func episode(_ name: String, preset: UUID? = nil, text: String = "River") -> ArchivedWorkspaceEpisode {
        let job = ArchivedExtractionJob(uid: UUID(), title: name, sourcePath: "\(name).mov", presetUID: preset, presetName: "River")
        return .init(job: job, cues: [.init(jobUID: job.uid, index: 1, startMs: 0, endMs: 900, editedText: text)])
    }

    private func preset(_ name: String = "River", term: String = "sun") -> ArchivedShowPreset {
        let sample = StyleSampleReference(filename: "style.png", label: "Line", zone: .bottom, timestampSeconds: 1, pixelWidth: 1, pixelHeight: 1)
        return ArchivedShowPreset(uid: UUID(), name: name, styleSamples: [sample],
                                  glossaryEntries: [.init(term: term)])
    }

    private func save(_ workspace: ArchivedWorkspaceSnapshot, limits: SafeZipLimits = .default) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try ProjectArchiveEngine.createWorkspaceArchive(projectTitle: "Series", appVersion: "1.3.0", workspace: workspace,
                                                        storageLayout: layout, to: archive, limits: limits)
    }

    private func image(_ uid: UUID, in root: URL, data: Data = png) throws {
        _ = try StyleSampleStorage.writePNGData(data, filename: "style.png", rootDirectory: root, presetUID: uid)
    }

    /// Changes files of the saved archive and signs them again.
    private func rewrite(_ edit: (inout [String: Data]) throws -> Void) throws {
        var files = Dictionary(uniqueKeysWithValues: try SafeZipArchive.read(from: archive).map { ($0.path, $0.data) })
        let signed = try #require(files["manifest.json"])
        files["manifest.json"] = nil
        var manifest = try JSONDecoder().decode(ProjectArchiveManifest.self, from: signed)
        try edit(&files)
        manifest.files = files.map { .init(relativePath: $0, byteCount: $1.count, sha256Hex: ProjectArchiveEngine.sha256Hex($1)) }
        files["manifest.json"] = try JSONEncoder().encode(manifest)
        try SafeZipArchive.write(entries: files.map { .init(path: $0, data: $1) }, to: archive)
    }

    // MARK: A-01

    @Test func missingPresetBecomesNoPreset() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let known = preset(), kept = episode("One", preset: known.uid), lost = episode("Two", preset: UUID())
        try save(.init(episodes: [kept, lost], showPresets: [known]))
        let jobs = try #require(try ProjectArchiveEngine.inspect(archiveURL: archive).stateSnapshot.workspace).episodes.map(\.job)
        #expect(jobs.map(\.presetUID) == [known.uid, nil] && jobs.map(\.presetName) == ["River", "Default"])

        let single = root.appending(component: "One.stts")
        try ProjectArchiveEngine.createArchive(projectID: lost.job.uid, projectTitle: "One", episodeTitle: "One", appVersion: "1.3.0",
                                               stateSnapshot: .init(job: lost.job, cues: lost.cues), storageLayout: layout, to: single)
        #expect(try ProjectArchiveEngine.inspect(archiveURL: single).stateSnapshot.job?.presetUID == nil)
    }

    // MARK: A-02

    @Test func oneFileForEachEpisode() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let text = String(repeating: "Rain on the river. ", count: 3_000)
        let workspace = ArchivedWorkspaceSnapshot(episodes: (1...4).map { episode("Part \($0)", text: "\($0) " + text) })
        let limit = 100_000
        let combined = try JSONEncoder().encode(workspace).count
        #expect(combined > 2 * limit)
        try save(workspace, limits: .init(maxSingleEntryBytes: limit))

        let entries = try SafeZipArchive.read(from: archive)
        let preview = try ProjectArchiveEngine.inspect(archiveURL: archive, limits: .init(maxSingleEntryBytes: limit))
        #expect(preview.stateSnapshot.workspace == workspace && preview.manifest.schemaVersion == 2)
        for episode in workspace.episodes {
            let entry = try #require(entries.first { $0.path == "workspace/episodes/\(episode.job.uid.uuidString).json" })
            #expect(try JSONDecoder().decode(ArchivedWorkspaceEpisode.self, from: entry.data) == episode)
            #expect(!entry.data.contains(UInt8(ascii: "\n")))
            let digest = try #require(preview.manifest.files.first { $0.relativePath == entry.path })
            #expect(digest.sha256Hex == ProjectArchiveEngine.sha256Hex(entry.data))
        }
        let index = try #require(entries.first { $0.path == "snapshot/project_state.json" })
        #expect(index.data.count < 3_000 && !index.data.contains(UInt8(ascii: "\n")))

        let opened = try await ProjectArchiveEngine.restoreWorkspaceAndCommit(from: archive, to: target, policy: .replaceExisting) {
            #expect($0 == workspace)
        }
        #expect(opened == workspace)
        // One episode over the limit is still refused.
        #expect(throws: SafeZipError.self) { try save(workspace, limits: .init(maxSingleEntryBytes: 20_000)) }
        #expect(SafeZipLimits.default.maxSingleEntryBytes == 32 * 1_024 * 1_024)
    }

    @Test func inlineEpisodesStillOpen() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let show = preset()
        let workspace = ArchivedWorkspaceSnapshot(episodes: [episode("One", preset: show.uid), episode("Two")], showPresets: [show],
                                                  themeSignaturesByPreset: [show.uid: []])
        try save(workspace)
        try rewrite { files in
            files = files.filter { !$0.key.hasPrefix("workspace/episodes/") }
            files["snapshot/project_state.json"] = try JSONEncoder().encode(ProjectArchiveStateSnapshot(workspace: workspace))
        }
        #expect(try ProjectArchiveEngine.inspect(archiveURL: archive).stateSnapshot.workspace == workspace)
        let opened = try await ProjectArchiveEngine.restoreWorkspaceAndCommit(from: archive, to: target, policy: .replaceExisting) { _ in }
        #expect(opened == workspace)
    }

    @Test(arguments: ["missing", "extra", "owner", "inline"])
    func episodeFilesMustMatch(_ kind: String) throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = ArchivedWorkspaceSnapshot(episodes: [episode("One"), episode("Two")])
        let first = "workspace/episodes/\(workspace.episodes[0].job.uid.uuidString).json"
        try save(workspace)
        try rewrite { files in
            switch kind {
            case "missing": files[first] = nil
            case "extra": files["workspace/episodes/\(UUID().uuidString).json"] = files[first]
            case "owner": files[first] = files["workspace/episodes/\(workspace.episodes[1].job.uid.uuidString).json"]
            default: files["snapshot/project_state.json"] = try JSONEncoder().encode(ProjectArchiveStateSnapshot(workspace: workspace))
            }
        }
        #expect(throws: ProjectArchiveError.self) { try ProjectArchiveEngine.inspect(archiveURL: archive) }
    }

    // MARK: A-03 and A-05

    @Test func saveLeavesOutUnlinkedPresets() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let used = preset(), other = preset("Other")
        for uid in [used.uid, other.uid] { try image(uid, in: root) }
        try save(.init(episodes: [episode("One", preset: used.uid)], showPresets: [used, other],
                       themeSignaturesByPreset: [used.uid: [], other.uid: []]))
        let preview = try ProjectArchiveEngine.inspect(archiveURL: archive)
        #expect(preview.stateSnapshot.workspace?.showPresets.map(\.uid) == [used.uid] && preview.presetAssetFilesCount == 1)
        #expect(!preview.manifest.files.contains { $0.relativePath.contains(other.uid.uuidString) })
    }

    @Test func openAsksAboutDifferentPresets() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = preset(), added = preset("Added")
        for uid in [saved.uid, added.uid] { try image(uid, in: root) }
        try save(.init(episodes: [episode("One", preset: saved.uid), episode("Two", preset: added.uid)], showPresets: [saved, added]))
        try image(saved.uid, in: target.baseURL)
        func open(_ current: ArchivedShowPreset, _ policy: WorkspacePresetPolicy = .ask) async throws -> ArchivedWorkspaceSnapshot {
            try await ProjectArchiveEngine.restoreWorkspaceAndCommit(
                from: archive, to: target, policy: .replaceExisting, existingPresetIDs: [current.uid],
                currentPresets: [.init(preset: current)], presetPolicy: policy) { _ in }
        }
        var newer = saved
        newer.glossaryEntries.append(.init(term: "ame"))
        newer.name = "River 2"
        await #expect(throws: WorkspacePresetConflict(names: ["River 2"])) { try await open(newer) }
        #expect(!FileManager.default.fileExists(atPath: target.projectsRoot.path))

        let same = try await open(saved)
        #expect(same.showPresets.map(\.uid) == [added.uid] && same.episodes[0].job.presetUID == saved.uid)
        let kept = try await open(newer, .keepCurrent)
        #expect(kept.showPresets.map(\.uid) == [added.uid])
        #expect(kept.episodes[0].job.presetUID == saved.uid && kept.episodes[0].job.presetName == "River 2")
        let replaced = try await open(newer, .useProject)
        #expect(replaced.showPresets == [saved, added])

        // Another image is a difference too.
        let directory = StyleSampleStorage.presetDirectory(rootDirectory: target.baseURL, presetUID: saved.uid)
        try FileManager.default.removeItem(at: directory.appending(path: "samples/style.png"))
        await #expect(throws: WorkspacePresetConflict.self) { try await open(saved) }
    }

    @Test func importReusesEqualPresets() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let equal = preset("Equal"), different = preset("Different"), unlinked = preset("Unlinked")
        for uid in [equal.uid, different.uid] {
            try image(uid, in: root)
            try image(uid, in: target.baseURL)
        }
        let workspace = ArchivedWorkspaceSnapshot(episodes: [episode("One", preset: equal.uid), episode("Two", preset: different.uid)],
                                                  showPresets: [equal, different])
        try save(workspace)
        // An older file can still have a Show Preset that no episode uses.
        try rewrite { files in
            files = files.filter { !$0.key.hasPrefix("workspace/episodes/") }
            var old = workspace
            old.showPresets.append(unlinked)
            files["snapshot/project_state.json"] = try JSONEncoder().encode(ProjectArchiveStateSnapshot(workspace: old))
        }
        var newer = different
        newer.sourceLanguage = "eng"
        let copy = try await ProjectArchiveEngine.restoreWorkspaceAndCommit(
            from: archive, to: target, policy: .createAsNewCopy, existingPresetIDs: [equal.uid, different.uid],
            currentPresets: [.init(preset: equal), .init(preset: newer)]) { _ in }
        #expect(copy.showPresets.count == 1 && copy.showPresets[0].name == "Different")
        #expect(copy.showPresets[0].uid != different.uid)
        #expect(copy.episodes.map(\.job.presetUID) == [equal.uid, copy.showPresets[0].uid])
        #expect(StyleSampleStorage.readPNGData(filename: "style.png", rootDirectory: target.baseURL, presetUID: copy.showPresets[0].uid) != nil)
    }

    // MARK: A-07

    @Test func newFieldsAreOptional() throws {
        var job = ArchivedExtractionJob(uid: UUID(), title: "One", sourcePath: "", vocalIsolationModeRaw: "off", isSpotlightIndexingEnabled: true)
        var show = ArchivedShowPreset(uid: UUID(), name: "River", cleanCopy: true)
        func older<T: Codable>(_ value: T, without keys: [String]) throws -> T {
            var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
            for key in keys {
                #expect(fields[key] != nil)
                fields[key] = nil
            }
            return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        #expect(try JSONDecoder().decode(ArchivedExtractionJob.self, from: JSONEncoder().encode(job)) == job)
        #expect(try JSONDecoder().decode(ArchivedShowPreset.self, from: JSONEncoder().encode(show)) == show)
        let oldJob = try older(job, without: ["vocalIsolationModeRaw", "isSpotlightIndexingEnabled"])
        let oldShow = try older(show, without: ["cleanCopy"])
        (job.vocalIsolationModeRaw, job.isSpotlightIndexingEnabled, show.cleanCopy) = (nil, nil, nil)
        #expect(oldJob == job && oldShow == show)
    }

    // MARK: A-11

    @Test(arguments: [FrameRate.film, FrameRate(24), FrameRate(25)])
    func roundingIsNoCrossing(_ rate: FrameRate) {
        let timeline = VideoFrameTimeline(rate: rate)
        func detect(_ cut: Int) -> SceneCutCrossing? {
            SceneCutCrossingEngine.crossing(startMs: 1_000, endMs: 3_000, majorCutsMs: [cut], timeline: timeline)
        }
        for ms in [1, 5, 10, 19] { #expect(detect(1_000 + ms) == nil && detect(3_000 - ms) == nil) }
        for frames in 1...5 {
            let ms = Int((Double(frames) * 1_000 / rate.fps).rounded())
            #expect(detect(1_000 + ms)?.badgeTitle == "Start +\(frames)f")
            #expect(detect(3_000 - ms)?.badgeTitle == "End +\(frames)f")
        }
    }

    // MARK: KaraokeLineLayout

    @Test func breakAtTheEndHidesNoSoftWrap() throws {
        let style = try #require(KaraokeScriptStyle(line: "Style: Default,Arial,40,&H00FFFFFF,&H000000FF,&H00000000,&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,16,16,24,1"))
        let line = KaraokeStyledLine(style: style, canvas: CGSize(width: 1_280, height: 720))
        let zoom = LineTransitionSpec(.zoomOutSlam, durationMs: 400, easing: .linear, intensity: 0.65)
        let animation = KaraokeAnimation(choreography: .init(entrance: zoom, exit: zoom, leadInMs: 400, leadOutMs: 400))
        func check(_ syllables: [KaraokeTimedText], rows: ClosedRange<Int>, wraps: Bool) {
            let layout = line.layout(syllables).layout
            #expect(rows.contains(layout.rows.count) && layout.hasSoftWrap == wraps)
            let events = line.events(syllables, fill: .kf, animation: animation, place: .alone, durationCs: 200, isFixed: false, escape: { $0 })
            #expect(!events.isEmpty && events.allSatisfy { $0.text.contains("\\q2") != wraps })
        }
        var wide = KaraokeStyledLine.words(Array(repeating: "TAIL", count: 16).joined(separator: " "), durationCs: 200)
        check(wide, rows: 2...2, wraps: true)
        for end in ["\n", "\n\n"] {
            var ended = wide
            ended[ended.count - 1].text += end
            check(ended, rows: 2...2, wraps: true)
        }
        wide[0].text = "TA\nIL"
        check(wide, rows: 3...4, wraps: true)
        for text in ["TAIL\n", "TA\nIL", "TA\nIL\n"] {
            check([.init(text: text, startCs: 0, endCs: 200)], rows: 1...2, wraps: false)
        }
    }
}
