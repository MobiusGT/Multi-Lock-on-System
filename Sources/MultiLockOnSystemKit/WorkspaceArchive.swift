import Foundation

public struct ArchivedWorkspaceEpisode: Codable, Equatable, Sendable {
    public var job: ArchivedExtractionJob
    public var cues: [ArchivedSubtitleCue]
    public var karaokeState: ZGMFXKaraokeState?

    public init(job: ArchivedExtractionJob, cues: [ArchivedSubtitleCue], karaokeState: ZGMFXKaraokeState? = nil) {
        self.job = job
        self.cues = cues
        self.karaokeState = karaokeState
    }
}

/// A Show Preset as it is on this Mac now, to compare with the one in a project file.
public struct CurrentShowPreset: Equatable, Sendable {
    public var preset: ArchivedShowPreset
    public var themeSignatures: [AcousticThemeSignature]

    public init(preset: ArchivedShowPreset, themeSignatures: [AcousticThemeSignature] = []) {
        self.preset = preset
        self.themeSignatures = themeSignatures
    }
}

/// What Open Project does with a Show Preset that differs from the current one with the same ID.
public enum WorkspacePresetPolicy: Sendable {
    /// Stops with `WorkspacePresetConflict` before anything changes.
    case ask
    case keepCurrent, useProject
}

/// The project has other versions of these current Show Presets. Nothing was changed.
public struct WorkspacePresetConflict: LocalizedError, Equatable, Sendable {
    public let names: [String]

    public var errorDescription: String? {
        "The project has a different version of \(names.map { "“\($0)”" }.formatted(.list(type: .and))). Choose which Show Presets to keep."
    }
}

public struct ArchivedWorkspaceSnapshot: Codable, Equatable, Sendable {
    public var episodes: [ArchivedWorkspaceEpisode]
    public var showPresets: [ArchivedShowPreset]
    public var themeSignaturesByPreset: [UUID: [AcousticThemeSignature]]
    public var selectedJobUID: UUID?
    public var subCompareSession: SubCompareSession?
    /// 22v: the order of the episodes in `project_state.json`, where each one is a file of its own.
    /// Nil once they are loaded, and in archives that still have them inline.
    var episodeIDs: [UUID]?

    public init(episodes: [ArchivedWorkspaceEpisode], showPresets: [ArchivedShowPreset] = [],
                themeSignaturesByPreset: [UUID: [AcousticThemeSignature]] = [:],
                selectedJobUID: UUID? = nil, subCompareSession: SubCompareSession? = nil) {
        self.episodes = episodes
        self.showPresets = showPresets
        self.themeSignaturesByPreset = themeSignaturesByPreset
        self.selectedJobUID = selectedJobUID
        self.subCompareSession = subCompareSession
    }

    var projectIDs: [UUID] {
        episodes.map(\.job.uid) + (subCompareSession.map { [$0.id] } ?? [])
    }

    var cueCount: Int { episodes.reduce(0) { $0 + $1.cues.count } }

    /// Only the Show Presets that episodes use. An episode whose Show Preset is gone loses the link, never the project.
    public func keepingLinkedPresets() -> Self {
        var copy = self
        let known = Set(showPresets.map(\.uid))
        for i in copy.episodes.indices { copy.episodes[i].job.unlinkPreset(unlessIn: known) }
        let linked = Set(copy.episodes.compactMap(\.job.presetUID))
        copy.showPresets.removeAll { !linked.contains($0.uid) }
        copy.themeSignaturesByPreset = themeSignaturesByPreset.filter { linked.contains($0.key) }
        return copy
    }

    func validate() throws {
        try ProjectArchiveEngine.requireUnique(projectIDs)
        try ProjectArchiveEngine.requireUnique(showPresets.map(\.uid))
        try ProjectArchiveEngine.requireUnique(episodes.flatMap { $0.cues.map(\.uid) })
        let presets = Dictionary(uniqueKeysWithValues: showPresets.map { ($0.uid, $0) })
        guard themeSignaturesByPreset.keys.allSatisfy({ presets[$0] != nil }),
              selectedJobUID == nil || episodes.contains(where: { $0.job.uid == selectedJobUID }) else {
            throw ProjectArchiveError.corruptSnapshot("Unknown episode or Show Preset.")
        }
        for episode in episodes {
            let value = ProjectArchiveStateSnapshot(job: episode.job, cues: episode.cues,
                                                   showPreset: episode.job.presetUID.flatMap { presets[$0] })
            try ProjectArchiveEngine.validateOwnership(value, projectID: episode.job.uid)
        }
        if let session = subCompareSession {
            try ProjectArchiveEngine.validateOwnership(.init(subCompareSession: session), projectID: session.id)
        }
    }
}

extension ArchivedExtractionJob {
    mutating func unlinkPreset(unlessIn known: Set<UUID>) {
        guard let uid = presetUID, !known.contains(uid) else { return }
        presetUID = nil
        presetName = "Default"
    }
}

extension ProjectArchiveStateSnapshot {
    public var normalizedWorkspace: ArchivedWorkspaceSnapshot {
        workspace ?? .init(
            episodes: job.map { [.init(job: $0, cues: cues, karaokeState: karaokeState)] } ?? [],
            showPresets: showPreset.map { [$0] } ?? [],
            themeSignaturesByPreset: showPreset.map { [$0.uid: themeSignatures] } ?? [:],
            selectedJobUID: job?.uid, subCompareSession: subCompareSession
        )
    }
}

extension ProjectArchiveEngine {
    static let workspaceProjects = "workspace/projects/"
    static let workspacePresets = "workspace/presets/"
    static let workspaceEpisodes = "workspace/episodes/"

    private static func episodePath(_ id: UUID) -> String { workspaceEpisodes + id.uuidString + ".json" }

    private static func compactJSON<T: Encodable>(_ value: T) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try portableJSON(encoder.encode(value))
    }

    /// Puts the episode files back into the workspace. Older v2 archives have all episodes inline and no such files.
    static func joinEpisodes(_ snapshot: inout ProjectArchiveStateSnapshot, files: [String: Data]) throws {
        let found = Set(files.keys.filter { $0.hasPrefix(workspaceEpisodes) })
        guard var workspace = snapshot.workspace, let ids = workspace.episodeIDs else {
            if let path = found.first { throw ProjectArchiveError.unsafeArchivePath(path) }
            return
        }
        try requireUnique(ids)
        guard workspace.episodes.isEmpty, found == Set(ids.map(episodePath)) else {
            throw ProjectArchiveError.corruptSnapshot("Episode files do not match the workspace.")
        }
        let decoder = JSONDecoder()
        workspace.episodes = try ids.map { id in
            try Task.checkCancellation()
            let path = episodePath(id)
            guard let data = files[path], let episode = try? decoder.decode(ArchivedWorkspaceEpisode.self, from: data),
                  episode.job.uid == id else { throw ProjectArchiveError.corruptSnapshot(path) }
            return episode
        }
        workspace.episodeIDs = nil
        snapshot.workspace = workspace
    }

    @discardableResult
    public static func createWorkspaceArchive(
        projectTitle: String, appVersion: String, workspace: ArchivedWorkspaceSnapshot,
        storageLayout: ProjectStorageLayout, presetAssetsRoot: URL? = nil,
        to destinationURL: URL, limits: SafeZipLimits = .default
    ) throws -> ProjectArchiveManifest {
        let workspace = workspace.keepingLinkedPresets()
        try workspace.validate()
        var portable = workspace
        let session = ProjectArchiveStateSnapshot(subCompareSession: workspace.subCompareSession)
        var sources = sourceIdentities(session)
        portable.subCompareSession = portableSnapshot(session).subCompareSession
        for i in workspace.episodes.indices {
            let value = ProjectArchiveStateSnapshot(job: workspace.episodes[i].job)
            sources += sourceIdentities(value)
            if let job = portableSnapshot(value).job { portable.episodes[i].job = job }
        }
        for i in workspace.showPresets.indices {
            let value = ProjectArchiveStateSnapshot(showPreset: workspace.showPresets[i])
            sources += sourceIdentities(value)
            portable.showPresets[i].series = portableSnapshot(value).showPreset?.series
        }
        guard destinationURL.isFileURL, destinationURL.pathExtension.lowercased() == pathExtension,
              !sources.contains(where: { $0.matches(destinationURL) }) else { throw ProjectArchiveError.invalidDestination }
        // One file for each episode, so the size limit of a file never adds up over a season.
        var files: [String: Data] = [:]
        for episode in portable.episodes {
            try Task.checkCancellation()
            files[episodePath(episode.job.uid)] = try compactJSON(episode)
        }
        portable.episodeIDs = portable.episodes.map(\.job.uid)
        portable.episodes = []
        let index = try compactJSON(ProjectArchiveStateSnapshot(workspace: portable))
        var written = try JSONDecoder().decode(ProjectArchiveStateSnapshot.self, from: index)
        try joinEpisodes(&written, files: files)
        try written.normalizedWorkspace.validate()
        files[stateSnapshotPath] = index
        var budget = ArchiveBudget(limits: limits)
        var entries: [SafeZipEntry] = []
        for (path, data) in files.sorted(by: { $0.key < $1.key }) {
            try budget.reserve(path, bytes: data.count)
            entries.append(SafeZipEntry(path: path, data: data, compressionMethod: .deflated))
        }
        let selected = workspace.selectedJobUID ?? workspace.episodes.first?.job.uid
        var manifest = ProjectArchiveManifest(
            schemaVersion: ProjectArchiveManifest.currentWorkspaceSchemaVersion, appVersion: appVersion,
            projectID: selected ?? workspace.subCompareSession?.id ?? UUID(), projectTitle: projectTitle,
            episodeTitle: workspace.episodes.first { $0.job.uid == selected }?.job.title ?? "",
            cueCount: workspace.cueCount, episodeCount: workspace.episodes.count,
            hasSubCompareSession: workspace.subCompareSession != nil
        )
        manifest.subCompareSessionID = workspace.subCompareSession?.id
        for id in workspace.projectIDs {
            try Task.checkCancellation()
            let project = storageLayout.project(id)
            try storageLayout.migrateLegacyData(for: id)
            try project.withLock {
                try collectProjectFiles(project.directory, sources: sources, prefix: workspaceProjects + id.uuidString + "/",
                                        budget: &budget, entries: &entries)
                manifest.checkpointCount += (try? project.checkpoints.list().count) ?? 0
                manifest.theaterQCNoteCount += (try? project.theaterQC.load().count) ?? 0
                manifest.exportRecordCount += (try? project.exportHistory.list().count) ?? 0
                manifest.translatorNoteCount += (try? project.translatorNotes.load().count) ?? 0
                if let episode = workspace.episodes.first(where: { $0.job.uid == id }),
                   detectUnsnapshottedEdits(stateSnapshot: .init(job: episode.job, cues: episode.cues), project: project) {
                    manifest.hasUnsnapshottedEdits = true
                }
            }
        }
        let assets = presetAssetsRoot ?? storageLayout.baseURL
        for preset in workspace.showPresets {
            let directory = StyleSampleStorage.presetDirectory(rootDirectory: assets, presetUID: preset.uid)
            let lock = try ProjectLockGuard.acquire(projectDirectory: directory)
            defer { lock.release() }
            try collectPresetFiles(preset, assetsRoot: assets, sources: sources, prefix: workspacePresets + preset.uid.uuidString + "/",
                                   budget: &budget, entries: &entries)
        }
        entries.sort { $0.path < $1.path }
        manifest.files = entries.map { .init(relativePath: $0.path, byteCount: $0.data.count, sha256Hex: sha256Hex($0.data)) }
        try Task.checkCancellation()
        return try writeArchive(manifest, entries, to: destinationURL, limits: limits)
    }

    /// Normalize only known owners and exact, canonical prefixes. The suffix must still pass
    /// the same artifact allowlist and decoded-content checks as a single-episode archive.
    struct WorkspaceFiles {
        var projects: [UUID: [SafeZipEntry]] = [:]
        var presets: [UUID: [SafeZipEntry]] = [:]

        init(_ snapshot: ProjectArchiveStateSnapshot, entries: [SafeZipEntry], projectID: UUID) throws {
            let workspace = snapshot.normalizedWorkspace
            var roots: [String: UUID] = [:]
            if snapshot.workspace != nil {
                for id in workspace.projectIDs { roots[workspaceProjects + id.uuidString] = id }
                for preset in workspace.showPresets { roots[workspacePresets + preset.uid.uuidString] = preset.uid }
            }
            var seen = Set<String>()
            // `joinEpisodes` already matched the episode files with the workspace.
            for var entry in entries where entry.path != manifestPath && entry.path != stateSnapshotPath
                && !(snapshot.workspace != nil && entry.path.hasPrefix(workspaceEpisodes)) {
                try Task.checkCancellation()
                let path = entry.path
                guard seen.insert(path.lowercased()).inserted else { throw ProjectArchiveError.unsafeArchivePath(path) }
                if snapshot.workspace == nil {
                    if path.hasPrefix(projectsDirPrefix) { projects[projectID, default: []].append(entry) }
                    else if let preset = snapshot.showPreset { presets[preset.uid, default: []].append(entry) }
                    continue
                }
                let parts = path.split(separator: "/", maxSplits: 3, omittingEmptySubsequences: false)
                guard parts.count == 4, let id = roots[parts.prefix(3).joined(separator: "/")] else {
                    throw ProjectArchiveError.unsafeArchivePath(path)
                }
                if path.hasPrefix(workspaceProjects) {
                    entry.path = projectsDirPrefix + parts[3]
                    projects[id, default: []].append(entry)
                } else {
                    entry.path = "preset_assets/" + parts[3]
                    presets[id, default: []].append(entry)
                }
            }
        }
    }

    static func verifyWorkspace(_ snapshot: ProjectArchiveStateSnapshot, manifest: ProjectArchiveManifest,
                                entries: [SafeZipEntry]) throws {
        guard let workspace = snapshot.workspace, snapshot == .init(workspace: workspace),
              manifest.episodeCount == workspace.episodes.count, manifest.cueCount == workspace.cueCount,
              manifest.hasSubCompareSession == (workspace.subCompareSession != nil),
              manifest.subCompareSessionID == workspace.subCompareSession?.id else {
            throw ProjectArchiveError.corruptSnapshot("Manifest does not match the workspace.")
        }
        try workspace.validate()
        let files = try WorkspaceFiles(snapshot, entries: entries, projectID: manifest.projectID)
        var ids = CueMap(remapping: false)
        for group in files.projects.values {
            for entry in group {
                try Task.checkCancellation()
                guard let kind = Artifact(String(entry.path.dropFirst(projectsDirPrefix.count))) else {
                    throw ProjectArchiveError.unsafeArchivePath(entry.path)
                }
                _ = try kind.process(entry.data, ids: &ids)
            }
        }
        for preset in workspace.showPresets {
            let allowed = try presetPaths(preset)
            for entry in files.presets[preset.uid] ?? [] {
                guard allowed.contains(entry.path) else { throw ProjectArchiveError.unsafeArchivePath(entry.path) }
                try validateAsset(entry.path, data: entry.data)
            }
        }
    }
}
