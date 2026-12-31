import Darwin
import Foundation

extension ProjectArchiveEngine {
    struct Occupancy: Sendable {
        let layout: ProjectStorageLayout?
        let assetsRoot: URL?
        let jobs: Set<UUID>
        let presets: Set<UUID>
        let sessions: Set<UUID>
        var cues: Set<UUID> = []

        // Jobs and sessions have independent IDs, but both own a Projects/<id> subtree.
        // Even an empty session can later delete that subtree when it is removed.
        func project(_ id: UUID) throws -> Bool {
            if try jobs.contains(id) || session(id) { return true }
            guard let layout else { return false }
            return try layout.projectOccupied(id) || Self.fileExists(layout.karaokeStateURL(id))
        }

        func preset(_ id: UUID) throws -> Bool {
            if presets.contains(id) { return true }
            guard let assetsRoot else { return false }
            let dir = StyleSampleStorage.presetDirectory(rootDirectory: assetsRoot, presetUID: id)
            return try ProjectStorageLayout.checkDirectory(dir)
                || Self.fileExists(ProjectStorageLayout(baseURL: assetsRoot).signaturesURL(id))
        }

        func session(_ id: UUID) throws -> Bool {
            if sessions.contains(id) { return true }
            guard let assetsRoot else { return false }
            return try SubCompareSessionStore(rootDirectory: assetsRoot).contains(id)
        }

        private static func fileExists(_ file: URL) throws -> Bool {
            try ProjectStorageLayout.checkDirectory(file.deletingLastPathComponent())
            guard SafeFiles.regular(file, limit: Int.max, allowMissing: true) else {
                throw ProjectArchiveError.unsafeArchivePath(file.lastPathComponent)
            }
            return FileManager.default.fileExists(atPath: file.path)
        }
    }

    /// Each change is either a new item, a swap with an old item, or a reversible removal.
    /// Staging and backups are on the same volume as their destinations.
    struct Installation: Sendable {
        struct Change: Sendable {
            let staged: URL
            let destination: URL
            let directory: Bool
            let remove: Bool
        }

        var result: ProjectArchiveExtractedResult
        let occupied: Occupancy
        let policy: RestoreConflictPolicy
        let locks: [ProjectLockGuard]
        var roots: [URL] = []
        var changes: [Change] = []
        var undo: [(from: URL, to: URL, swap: Bool)] = []

        mutating func temporaryRoot(under root: URL) throws -> URL {
            try ProjectStorageLayout.checkDirectory(root, create: true)
            let directory = root.appending(component: ".restore-\(UUID())", directoryHint: .isDirectory)
            guard mkdir(directory.path, 0o700) == 0 else { throw CocoaError(.fileWriteNoPermission) }
            roots.append(directory)
            return directory
        }

        mutating func add(_ staged: URL, _ destination: URL, directory: Bool = false, remove: Bool = false) {
            changes.append(Change(staged: staged, destination: destination, directory: directory, remove: remove))
        }

        mutating func publish() throws {
            try Task.checkCancellation()
            let snapshot = result.remappedSnapshot
            if policy == .createAsNewCopy, let workspace = snapshot.workspace {
                guard try !workspace.projectIDs.contains(where: occupied.project),
                      try !workspace.showPresets.contains(where: { try occupied.preset($0.uid) }) else {
                    throw ProjectArchiveError.ioFailed("A restore destination became occupied.")
                }
            } else if policy == .createAsNewCopy {
                guard try !occupied.project(result.targetProjectID),
                      try result.targetPresetID.map(occupied.preset) != true,
                      try snapshot.subCompareSession.map({ try occupied.project($0.id) }) != true else {
                    throw ProjectArchiveError.ioFailed("A restore destination became occupied.")
                }
            }
            for item in changes {
                try Task.checkCancellation()
                let destination = item.destination
                try ProjectStorageLayout.checkDirectory(destination.deletingLastPathComponent(), create: !item.remove)
                var info = stat()
                let exists = lstat(destination.path, &info) == 0
                guard exists || errno == ENOENT else { throw CocoaError(.fileReadNoPermission) }
                if exists {
                    guard policy == .replaceExisting,
                          item.directory ? info.st_mode & S_IFMT == S_IFDIR :
                            info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1 else {
                        throw ProjectArchiveError.unsafeArchivePath(destination.lastPathComponent)
                    }
                }
                if item.remove {
                    guard exists else { continue }
                    try ProjectStorageLayout.checkDirectory(item.staged.deletingLastPathComponent(), create: true)
                    try Self.move(destination, item.staged)
                    undo.append((item.staged, destination, false))
                } else {
                    try Self.move(item.staged, destination, swap: exists)
                    undo.append((destination, item.staged, exists))
                }
            }
        }

        private static func move(_ from: URL, _ to: URL, swap: Bool = false) throws {
            let flags = UInt32(swap ? RENAME_SWAP : RENAME_EXCL)
            guard renamex_np(from.path, to.path, flags) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }

        func rollback() throws {
            var failure: Error?
            for item in undo.reversed() {
                do { try Self.move(item.from, item.to, swap: item.swap) }
                catch { failure = error }
            }
            if let failure {
                // Retain every backup if an external change prevents rollback.
                throw ProjectArchiveError.ioFailed("Rollback needs attention. Backups in \(roots.map(\.path)): \(failure.localizedDescription)")
            }
            finish()
        }

        func finish() {
            for root in roots { try? FileManager.default.removeItem(at: root) }
            for lock in locks { lock.release() }
        }
    }

    static func stage(
        _ archiveURL: URL, layout: ProjectStorageLayout, occupied: Occupancy,
        policy: RestoreConflictPolicy, limits: SafeZipLimits
    ) throws -> Installation {
        let verified = try readAndVerifyArchive(at: archiveURL, limits: limits, throwOnIntegrityFailure: true)
        guard verified.snapshot.workspace == nil else {
            throw ProjectArchiveError.ioFailed("Open or import this workspace with the project commands.")
        }
        let original = verified.manifest.projectID
        var snapshot = verified.snapshot
        let newCopy = policy == .createAsNewCopy
        let sessionOnly = snapshot.job == nil
        let assets = occupied.assetsRoot ?? layout.baseURL
        var project = original
        if newCopy {
            while try occupied.project(project) { project = UUID() }
        }
        let preset = try snapshot.showPreset.map { value in
            var uid = value.uid
            if newCopy { while try occupied.preset(uid) { uid = UUID() } }
            return uid
        }
        let session = try snapshot.subCompareSession.map { value in
            if sessionOnly { return project }
            var uid = value.id
            if newCopy {
                while try occupied.project(uid) || uid == project { uid = UUID() }
            }
            return uid
        }
        // References may point to deleted cues absent from the top-level snapshot.
        let remap = newCopy && (project != original || session != snapshot.subCompareSession?.id
            || !occupied.cues.isEmpty)
        var ids = CueMap(remapping: remap)
        ids.update(&snapshot, project: project, preset: preset, session: session)
        if var comparison = snapshot.subCompareSession, remap {
            ids.updateSession(&comparison, originalJob: verified.snapshot.job?.uid, project: project)
            snapshot.subCompareSession = comparison
        }

        let projectFiles = verified.entries.filter { $0.path.hasPrefix(projectsDirPrefix) }
        let assetFiles = verified.entries.filter { $0.path.hasPrefix("preset_assets/") }
        let result = ProjectArchiveExtractedResult(
            targetProjectID: project, targetPresetID: preset, remappedSnapshot: snapshot,
            restoredProjectFileCount: projectFiles.count, restoredPresetAssetCount: assetFiles.count
        )
        var locks = [try layout.project(project).acquireLock()]
        if let session, session != project { locks.append(try layout.project(session).acquireLock()) }
        if let preset {
            let dir = StyleSampleStorage.presetDirectory(rootDirectory: assets, presetUID: preset)
            locks.append(try ProjectLockGuard.acquire(projectDirectory: dir))
        }
        var install = Installation(result: result, occupied: occupied, policy: policy, locks: locks)
        do {
            let root = try install.temporaryRoot(under: layout.baseURL)
            let assetRoot = assets == layout.baseURL ? root : try install.temporaryRoot(under: assets)
            let staged = ProjectStorageLayout(baseURL: root)
            try stageProject(project, files: projectFiles, ids: &ids, staged: staged, layout: layout, install: &install)
            if let preset {
                try stagePreset(preset, files: assetFiles, signatures: snapshot.themeSignatures, assetRoot: assetRoot,
                                assets: assets, install: &install)
            }
            if snapshot.job != nil {
                let state = staged.karaokeStateURL(project)
                if let karaoke = snapshot.karaokeState { try stageData(encodeJSON(karaoke), at: state) }
                install.add(state, layout.karaokeStateURL(project), remove: snapshot.karaokeState == nil)
            }
            if let comparison = snapshot.subCompareSession {
                let store = SubCompareSessionStore(rootDirectory: assetRoot)
                try store.save(comparison, markAsLastActive: false)
                install.add(store.sessionURL(for: comparison.id),
                            SubCompareSessionStore(rootDirectory: assets).sessionURL(for: comparison.id))
            }
            return install
        } catch {
            install.finish()
            throw error
        }
    }

    private static func stageProject(_ project: UUID, files projectFiles: [SafeZipEntry], ids: inout CueMap,
                                     staged: ProjectStorageLayout, layout: ProjectStorageLayout,
                                     install: inout Installation) throws {
        let directory = staged.project(project).directory
        // Even snapshot-only replacements must displace obsolete checkpoints and notes.
        try ProjectStorageLayout.checkDirectory(directory, create: true)
        for entry in projectFiles {
            try Task.checkCancellation()
            let relative = String(entry.path.dropFirst(projectsDirPrefix.count))
            guard let kind = Artifact(relative) else { throw ProjectArchiveError.unsafeArchivePath(relative) }
            let data = try kind.process(entry.data, ids: &ids)
            try stageData(data, at: directory.appending(path: relative))
        }
        install.add(directory, layout.project(project).directory, directory: true)
        if install.policy == .replaceExisting {
            for old in try layout.legacyProjectArtifacts(for: project) {
                let isDirectory = try old.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                install.add(staged.baseURL.appending(component: UUID().uuidString), old, directory: isDirectory, remove: true)
            }
        }
    }

    private static func stagePreset(_ preset: UUID, files assetFiles: [SafeZipEntry], signatures values: [AcousticThemeSignature],
                                    assetRoot: URL, assets: URL, install: inout Installation) throws {
        let stagedPreset = StyleSampleStorage.presetDirectory(rootDirectory: assetRoot, presetUID: preset)
        try ProjectStorageLayout.checkDirectory(stagedPreset, create: true)
        for entry in assetFiles {
            try Task.checkCancellation()
            if entry.path.hasPrefix(presetCharactersPrefix) {
                _ = try CharacterThumbnailStorage.writePNGData(
                    entry.data, filename: String(entry.path.dropFirst(presetCharactersPrefix.count)),
                    rootDirectory: assetRoot, presetUID: preset
                )
            } else {
                _ = try StyleSampleStorage.writePNGData(
                    entry.data, filename: String(entry.path.dropFirst(presetSamplesPrefix.count)),
                    rootDirectory: assetRoot, presetUID: preset
                )
            }
        }
        let target = StyleSampleStorage.presetDirectory(rootDirectory: assets, presetUID: preset)
        install.add(stagedPreset, target, directory: true)
        let signatures = ProjectStorageLayout(baseURL: assetRoot).signaturesURL(preset)
        if !values.isEmpty { try stageData(encodeJSON(values), at: signatures) }
        install.add(signatures, ProjectStorageLayout(baseURL: assets).signaturesURL(preset),
                    remove: values.isEmpty)
    }

    private static func stageData(_ data: Data, at url: URL) throws {
        try ProjectStorageLayout.checkDirectory(url.deletingLastPathComponent(), create: true)
        try data.write(to: url, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

extension ProjectArchiveEngine {
    /// One set of locks and one reverse-order undo list for the entire workspace.
    static func stageWorkspace(_ url: URL, layout: ProjectStorageLayout, occupied: Occupancy,
                               policy: RestoreConflictPolicy, current: [CurrentShowPreset] = [],
                               presetPolicy: WorkspacePresetPolicy = .ask, limits: SafeZipLimits) throws -> Installation {
        let verified = try readAndVerifyArchive(at: url, limits: limits, throwOnIntegrityFailure: true)
        try verified.snapshot.normalizedWorkspace.validate()
        let original = verified.snapshot.normalizedWorkspace.keepingLinkedPresets()
        let files = try WorkspaceFiles(verified.snapshot, entries: verified.entries, projectID: verified.manifest.projectID)
        let copy = policy == .createAsNewCopy
        let assets = occupied.assetsRoot ?? layout.baseURL
        // Current Show Presets that stay as they are, with their names.
        let currentPresets = Dictionary(current.map { ($0.preset.uid, $0) }, uniquingKeysWith: { first, _ in first })
        var kept: [UUID: String] = [:]
        var conflicts: [String] = []
        for preset in original.showPresets {
            try Task.checkCancellation()
            guard let live = currentPresets[preset.uid] else { continue }
            let isSame = (try? isCurrent(preset, signatures: original.themeSignaturesByPreset[preset.uid] ?? [],
                                         files: files.presets[preset.uid] ?? [], current: live, assets: assets)) ?? false
            if isSame || (!copy && presetPolicy == .keepCurrent) { kept[preset.uid] = live.preset.name }
            else if !copy && presetPolicy == .ask { conflicts.append(live.preset.name) }
        }
        guard conflicts.isEmpty else { throw WorkspacePresetConflict(names: conflicts) }
        let written = original.showPresets.filter { kept[$0.uid] == nil }
        var workspace = original
        var projects: [UUID: UUID] = [:]
        var presets: [UUID: UUID] = [:]
        var locks: [ProjectLockGuard] = []
        for id in original.projectIDs {
            var target = id
            if copy {
                repeat { target = UUID() } while try occupied.project(target) || projects.values.contains(target)
            } else if id == original.subCompareSession?.id ? occupied.jobs.contains(id) : try occupied.session(id) {
                throw ProjectArchiveError.ioFailed("An episode and a comparison share a storage folder.")
            }
            projects[id] = target
            locks.append(try layout.project(target).acquireLock())
        }
        for uid in kept.keys { presets[uid] = uid }
        for preset in written {
            var target = preset.uid
            if copy {
                while try occupied.preset(target) || presets.values.contains(target) { target = UUID() }
            }
            presets[preset.uid] = target
            let directory = StyleSampleStorage.presetDirectory(rootDirectory: assets, presetUID: target)
            locks.append(try ProjectLockGuard.acquire(projectDirectory: directory))
        }
        let assetCount = written.reduce(0) { $0 + (files.presets[$1.uid]?.count ?? 0) }
        let result = ProjectArchiveExtractedResult(
            targetProjectID: projects[verified.manifest.projectID] ?? verified.manifest.projectID, targetPresetID: nil,
            remappedSnapshot: .init(), restoredProjectFileCount: files.projects.values.reduce(0) { $0 + $1.count },
            restoredPresetAssetCount: assetCount
        )
        var install = Installation(result: result, occupied: occupied, policy: policy, locks: locks)
        do {
            let root = try install.temporaryRoot(under: layout.baseURL)
            let assetRoot = assets == layout.baseURL ? root : try install.temporaryRoot(under: assets)
            let staged = ProjectStorageLayout(baseURL: root)
            var sharedIDs = CueMap(remapping: copy)
            for (i, episode) in original.episodes.enumerated() {
                let old = episode.job.uid
                guard let uid = projects[old] else { throw ProjectArchiveError.missingStateSnapshot }
                // An orphaned song link can never bind to a live cue of another episode.
                var ids = CueMap(remapping: copy)
                var value = ProjectArchiveStateSnapshot(job: episode.job, cues: episode.cues, karaokeState: episode.karaokeState)
                if copy {
                    ids.update(&value, project: uid, preset: episode.job.presetUID.flatMap { presets[$0] }, session: nil)
                }
                guard var job = value.job else { throw ProjectArchiveError.missingStateSnapshot }
                job.title = episode.job.title
                if let name = episode.job.presetUID.flatMap({ kept[$0] }) { job.presetName = name }
                for (before, after) in zip(episode.cues, value.cues) { sharedIDs.bind(before.uid, to: after.uid) }
                workspace.episodes[i] = .init(job: job, cues: value.cues, karaokeState: value.karaokeState)
                try stageProject(uid, files: files.projects[old] ?? [], ids: &ids, staged: staged, layout: layout, install: &install)
                let state = staged.karaokeStateURL(uid)
                if let karaoke = value.karaokeState { try stageData(encodeJSON(karaoke), at: state) }
                install.add(state, layout.karaokeStateURL(uid), remove: value.karaokeState == nil)
            }
            workspace.selectedJobUID = original.selectedJobUID.flatMap { projects[$0] }
            workspace.themeSignaturesByPreset = [:]
            workspace.showPresets = []
            for preset in written {
                guard let uid = presets[preset.uid] else { throw ProjectArchiveError.missingStateSnapshot }
                var value = preset
                value.uid = uid
                if copy { sharedIDs.updatePreset(&value, projects: projects) }
                workspace.showPresets.append(value)
                let signatures = original.themeSignaturesByPreset[preset.uid]
                workspace.themeSignaturesByPreset[uid] = signatures
                try stagePreset(uid, files: files.presets[preset.uid] ?? [], signatures: signatures ?? [],
                                assetRoot: assetRoot, assets: assets, install: &install)
            }
            if var session = original.subCompareSession, let uid = projects[session.id] {
                let old = session.id
                session.id = uid
                if copy {
                    for i in session.tracks.indices {
                        session.tracks[i].sourceJobUID = session.tracks[i].sourceJobUID.flatMap { projects[$0] }
                    }
                    sharedIDs.updateSession(&session, originalJob: nil, project: uid)
                }
                workspace.subCompareSession = session
                if verified.snapshot.workspace != nil || verified.snapshot.job == nil {
                    try stageProject(uid, files: files.projects[old] ?? [], ids: &sharedIDs,
                                     staged: staged, layout: layout, install: &install)
                }
                let store = SubCompareSessionStore(rootDirectory: assetRoot)
                try store.save(session, markAsLastActive: false)
                install.add(store.sessionURL(for: uid), SubCompareSessionStore(rootDirectory: assets).sessionURL(for: uid))
            }
            if copy {
                let cueIDs = workspace.episodes.flatMap { $0.cues.map(\.uid) }
                guard occupied.cues.isDisjoint(with: cueIDs) else {
                    throw ProjectArchiveError.ioFailed("A cue destination became occupied.")
                }
            }
            install.result.remappedSnapshot.workspace = workspace
            return install
        } catch {
            install.finish()
            throw error
        }
    }

    /// The workspace for `commit` has only the Show Presets to add or replace. Episodes can also link to `currentPresets` that stay.
    @concurrent
    @discardableResult
    public static func restoreWorkspaceAndCommit(
        from url: URL, to layout: ProjectStorageLayout, policy: RestoreConflictPolicy,
        existingProjectIDs: Set<UUID> = [], existingPresetIDs: Set<UUID> = [], existingSessionIDs: Set<UUID> = [],
        existingCueIDs: Set<UUID> = [], currentPresets: [CurrentShowPreset] = [], presetPolicy: WorkspacePresetPolicy = .ask,
        limits: SafeZipLimits = .default,
        prepare: @MainActor @Sendable () async throws -> Void = {},
        commit: @MainActor @Sendable (ArchivedWorkspaceSnapshot) throws -> Void
    ) async throws -> ArchivedWorkspaceSnapshot {
        let occupied = Occupancy(layout: layout, assetsRoot: layout.baseURL, jobs: existingProjectIDs,
                                 presets: existingPresetIDs, sessions: existingSessionIDs, cues: existingCueIDs)
        var install = try stageWorkspace(url, layout: layout, occupied: occupied, policy: policy, current: currentPresets,
                                         presetPolicy: presetPolicy, limits: limits)
        do {
            try Task.checkCancellation()
            try await prepare()
            try install.publish()
            try Task.checkCancellation()
            let workspace = install.result.remappedSnapshot.normalizedWorkspace
            try await commit(workspace)
            install.finish()
            return workspace
        } catch {
            try install.rollback()
            throw error
        }
    }
}
