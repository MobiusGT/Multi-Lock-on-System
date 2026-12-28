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

        let result: ProjectArchiveExtractedResult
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
            if policy == .createAsNewCopy {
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
            if !newCopy {
                for old in try layout.legacyProjectArtifacts(for: project) {
                    let isDirectory = try old.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                    install.add(root.appending(component: UUID().uuidString), old, directory: isDirectory, remove: true)
                }
            }
            if let preset {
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
                if !snapshot.themeSignatures.isEmpty { try stageData(encodeJSON(snapshot.themeSignatures), at: signatures) }
                install.add(signatures, ProjectStorageLayout(baseURL: assets).signaturesURL(preset),
                            remove: snapshot.themeSignatures.isEmpty)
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

    private static func stageData(_ data: Data, at url: URL) throws {
        try ProjectStorageLayout.checkDirectory(url.deletingLastPathComponent(), create: true)
        try data.write(to: url, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
