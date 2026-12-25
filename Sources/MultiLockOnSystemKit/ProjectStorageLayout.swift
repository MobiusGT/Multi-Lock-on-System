import Darwin
import Foundation
import Synchronization

/// The base is MLS's Application Support directory, or an isolated fixture.
public struct ProjectStorageLayout: Sendable, Equatable {
    public let baseURL: URL
    private static let migrationLock = Mutex<Void>(())
    private static var files: FileManager { .default }

    public init(baseURL: URL = AppConstants.applicationSupportDirectory()) {
        self.baseURL = baseURL
    }

    public var projectsRoot: URL { baseURL.appending(component: "Projects", directoryHint: .isDirectory) }
    /// 19s: rotating pre-open backups of the SwiftData SQLite store, strictly outside disposable `Cache/`.
    public var swiftDataBackupsRoot: URL { baseURL.appending(path: "Backups/swiftdata", directoryHint: .isDirectory) }
    public var cacheRoot: URL { baseURL.appending(component: "Cache", directoryHint: .isDirectory) }
    public var packetIndexCacheRoot: URL { cacheRoot.appending(component: "packet_index", directoryHint: .isDirectory) }
    /// 19g: the moving pictures of the karaoke gallery.
    public var karaokePreviewCacheRoot: URL { cacheRoot.appending(component: "karaoke_previews", directoryHint: .isDirectory) }
    /// 19j: the presets that someone made for karaoke. They stay when the cache is emptied.
    public var karaokePresetsURL: URL { baseURL.appending(path: "karaoke_presets/presets.gatx") }
    /// 19l: the icons that someone imported, beside them.
    public var karaokeIconsURL: URL { baseURL.appending(path: "karaoke_presets/icons.json") }
    var legacyJobs: URL { baseURL.appending(component: "jobs", directoryHint: .isDirectory) }
    var sessions: URL { baseURL.appending(component: "sub_compare_sessions", directoryHint: .isDirectory) }

    package func karaokeStateURL(_ id: UUID) -> URL { baseURL.appending(path: "karaoke_states/\(id).json") }
    package func signaturesURL(_ id: UUID) -> URL { baseURL.appending(path: "theme_signatures/\(id).json") }

    public enum Folder: String, CaseIterable, Sendable {
        case checkpoints
        case theaterQC = "theater_qc"
        case frames = "qc_frames"
        case exportHistory = "export_history"
        case translatorNotes = "translator_notes"
    }

    public struct Project: Equatable, Sendable {
        let layout: ProjectStorageLayout
        public let id: UUID

        public var directory: URL { layout.projectsRoot.appending(component: id.uuidString, directoryHint: .isDirectory) }
        func path(_ folder: Folder) -> URL { directory.appending(component: folder.rawValue, directoryHint: .isDirectory) }

        public func directory(for folder: Folder, create: Bool = false) throws -> URL {
            try layout.migrateLegacyData(for: id)
            let url = path(folder)
            try ProjectStorageLayout.checkDirectory(url, create: create)
            return url
        }

        public var checkpoints: EpisodeCheckpointStore { EpisodeCheckpointStore(project: self) }
        public var theaterQC: TheaterQCNoteStore { TheaterQCNoteStore(project: self) }
        public var exportHistory: EpisodeExportRecordStore { EpisodeExportRecordStore(project: self) }
        public var translatorNotes: TranslatorNotesStore { TranslatorNotesStore(project: self) }
        public var lockFileURL: URL { ProjectLockGuard.lockURL(for: directory) }

        /// Acquires an advisory non-blocking `flock` on `Projects/.locks/<id>.lock`.
        public func acquireLock(owner: ProjectLockOwner = .gui) throws -> ProjectLockGuard {
            try ProjectLockGuard.acquire(projectID: id, layout: layout, owner: owner)
        }

        /// Executes `body` while holding an exclusive advisory lock on `Projects/.locks/<id>.lock`.
        public func withLock<T>(owner: ProjectLockOwner = .gui, _ body: () throws -> T) throws -> T {
            try ProjectLockGuard.withProjectLock(projectID: id, layout: layout, owner: owner, body)
        }
    }

    public func project(_ id: UUID) -> Project { Project(layout: self, id: id) }

    /// Both jobs and sessions use UUIDs. Never interpolate untrusted path components.
    public func projectDirectory(for id: String) throws -> URL {
        let uid = try Self.parseID(id)
        try migrateLegacyData(for: uid)
        return project(uid).directory
    }

    public func cacheDirectory(for id: String, create: Bool = true) throws -> URL {
        try cacheDirectory(for: Self.parseID(id), create: create)
    }

    private static func parseID(_ value: String) throws -> UUID {
        guard let id = UUID(uuidString: value), id.uuidString == value.uppercased() else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        return id
    }

    public func cacheDirectory(for id: UUID, create: Bool = true) throws -> URL {
        let directory = cacheRoot.appending(component: id.uuidString, directoryHint: .isDirectory)
        if create {
            try Self.ensureDisposable(cacheRoot)
            try Self.ensureDisposable(directory)
        } else {
            try Self.checkDirectory(directory)
        }
        return directory
    }

    /// Backup-excluded `Cache/<id>/preflight/` directory for Pre-Flight contact sheets and frame diagnostics.
    /// Never touches `Projects/`; purged cleanly during job or global cache purges.
    public func preflightCacheDirectory(for id: UUID, create: Bool = true) throws -> URL {
        let base = try cacheDirectory(for: id, create: create)
        let directory = base.appending(component: "preflight", directoryHint: .isDirectory)
        if create {
            try Self.ensureDisposable(directory)
        } else {
            try Self.checkDirectory(directory)
        }
        return directory
    }

    /// Backup-excluded `Cache/<id>/stage15/vocal_isolated/` directory for opt-in isolated vocal WAVs (12-22).
    /// Never touches `Projects/` and never mutates raw source media.
    public func vocalIsolatedCacheDirectory(for id: UUID, create: Bool = true) throws -> URL {
        let base = try cacheDirectory(for: id, create: create)
        let stage15 = base.appending(component: "stage15", directoryHint: .isDirectory)
        let directory = stage15.appending(component: "vocal_isolated", directoryHint: .isDirectory)
        if create {
            try Self.ensureDisposable(stage15)
            try Self.ensureDisposable(directory)
        } else {
            try Self.checkDirectory(directory)
        }
        return directory
    }

    /// Backup-excluded `Cache/<id>/reextract/` directory for recaptured frames, temporal medians & slices (12-22).
    public func reextractCacheDirectory(for id: UUID, create: Bool = true) throws -> URL {
        let base = try cacheDirectory(for: id, create: create)
        let directory = base.appending(component: "reextract", directoryHint: .isDirectory)
        if create {
            try Self.ensureDisposable(directory)
        } else {
            try Self.checkDirectory(directory)
        }
        return directory
    }

    /// Backup-excluded `Cache/<id>/shootout/` directory for Engine Shootout scratch runs (12-22).
    public func shootoutCacheDirectory(for id: UUID, create: Bool = true) throws -> URL {
        let base = try cacheDirectory(for: id, create: create)
        let directory = base.appending(component: "shootout", directoryHint: .isDirectory)
        if create {
            try Self.ensureDisposable(directory)
        } else {
            try Self.checkDirectory(directory)
        }
        return directory
    }

    /// Backup-excluded `Cache/packet_index/` directory for `PsychoFrame.PacketIndexCache`.
    /// Never touches `Projects/`; purged cleanly during global cache purges.
    public func packetIndexCacheDirectory(create: Bool = true) throws -> URL { try sharedCache(packetIndexCacheRoot, create: create) }

    /// 19g: backup-excluded `Cache/karaoke_previews/`, with a folder for each preset and its colors. All of it can be drawn again.
    public func karaokePreviewCacheDirectory(create: Bool = true) throws -> URL { try sharedCache(karaokePreviewCacheRoot, create: create) }

    /// Belongs to the app and not to one job.
    private func sharedCache(_ directory: URL, create: Bool) throws -> URL {
        if create {
            try Self.ensureDisposable(cacheRoot)
            try Self.ensureDisposable(directory)
        } else {
            try Self.checkDirectory(directory)
        }
        return directory
    }

    /// Removes cached `PsychoFrame` packet index records under `Cache/packet_index/` without touching `Projects/`.
    public func clearPacketIndexCache() throws { try clearSharedCache(packetIndexCacheRoot) }

    /// 19g: removes `Cache/karaoke_previews/`. The next visit to the gallery draws what it shows.
    public func clearKaraokePreviewCache() throws { try clearSharedCache(karaokePreviewCacheRoot) }

    private func clearSharedCache(_ directory: URL) throws {
        try Self.migrationLock.withLock { _ in
            if try Self.checkDirectory(directory) {
                try Self.files.removeItem(at: directory)
            }
        }
    }

    private static func ensureDisposable(_ directory: URL) throws {
        try checkDirectory(directory, create: true)
        var url = directory
        if try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup != true {
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try url.setResourceValues(values)
        }
    }

    /// Check the whole chain, including dangling links. macOS exposes its temporary
    /// directory through /var or /tmp. Expand only those system-owned aliases.
    @discardableResult
    package static func checkDirectory(_ url: URL, create: Bool = false) throws -> Bool {
        var path = url.path
        guard url.isFileURL, path.hasPrefix("/"), !path.contains("\0"),
              !path.split(separator: "/").contains("..") else { throw CocoaError(.fileReadInvalidFileName) }
        if path.hasPrefix("/var/") || path.hasPrefix("/tmp/") { path = "/private" + path }
        let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        if fd >= 0 {
            close(fd)
            return true
        }
        guard errno == ENOENT else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        guard create else { return false }
        try files.createDirectory(at: url, withIntermediateDirectories: true)
        guard try checkDirectory(url) else { throw CocoaError(.fileWriteUnknown) }
        return true
    }

    /// lstat never follows a leaf link, even one pointing back inside the project.
    private static func entry(_ url: URL) throws -> stat? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let kind = info.st_mode & S_IFMT
        guard kind == S_IFDIR || (kind == S_IFREG && info.st_nlink == 1) else {
            throw CocoaError(.fileReadNoPermission)
        }
        return info
    }

    private func legacyJob(_ id: UUID) -> URL {
        legacyJobs.appending(component: id.uuidString, directoryHint: .isDirectory)
    }

    private func legacySession(_ id: UUID, _ folder: Folder) -> URL {
        sessions.appending(component: "\(id.uuidString)_\(folder.rawValue)", directoryHint: .isDirectory)
    }

    func projectOccupied(_ id: UUID) throws -> Bool {
        let paths = [project(id).directory, legacyJob(id)]
            + [Folder.checkpoints, .theaterQC, .frames].map { legacySession(id, $0) }
        return try paths.contains { try Self.checkDirectory($0) }
    }

    func legacyProjectArtifacts(for id: UUID) throws -> [URL] {
        var paths: [URL] = []
        let job = legacyJob(id)
        if try Self.checkDirectory(job) {
            paths += (Folder.allCases.map(\.rawValue) + Self.legacyNotes).map { job.appending(component: $0) }
        }
        if try Self.checkDirectory(sessions) {
            paths += [Folder.checkpoints, .theaterQC, .frames].map { legacySession(id, $0) }
        }
        return try paths.filter { try Self.entry($0) != nil }
    }

    private static let legacyNotes = [TheaterQCNoteStore.notesFilename, "theater_qc.json"]

    /// Lazy, restartable migration. No completion marker can get ahead of the actual files.
    public func migrateLegacyData(for id: UUID) throws {
        try Self.migrationLock.withLock { _ in
            let destination = project(id)
            try Self.checkDirectory(destination.directory)
            let job = legacyJob(id)
            let hasJob = try Self.checkDirectory(job)
            let legacyFolders = [Folder.checkpoints, .theaterQC, .frames].map { legacySession(id, $0) }
            guard try hasJob || legacyFolders.contains(where: { try Self.checkDirectory($0) }) else { return }
            let lock = try destination.acquireLock()
            defer { lock.release() }
            if hasJob {
                for folder in Folder.allCases {
                    try migrate(job.appending(component: folder.rawValue), to: destination.path(folder), project: destination)
                }
                for filename in Self.legacyNotes {
                    try migrate(job.appending(component: filename),
                                to: destination.path(.theaterQC).appending(component: TheaterQCNoteStore.notesFilename),
                                project: destination)
                }
                Self.removeEmptyDirectory(job)
            }
            if try Self.checkDirectory(sessions) {
                for folder in [Folder.checkpoints, .theaterQC, .frames] {
                    try migrate(legacySession(id, folder), to: destination.path(folder), project: destination)
                }
            }
        }
    }

    private func migrate(_ source: URL, to target: URL, project: Project) throws {
        guard let original = try Self.entry(source) else { return }
        try Task.checkCancellation()
        if original.st_mode & S_IFMT == S_IFDIR {
            try Self.checkDirectory(target)
            for name in try Self.files.contentsOfDirectory(atPath: source.path) {
                guard !name.contains("\\"), name != ".." else { throw CocoaError(.fileReadInvalidFileName) }
                let nestedFrames = target == project.path(.theaterQC) && name == Folder.frames.rawValue
                let child = nestedFrames ? project.path(.frames) : target.appending(component: name)
                try migrate(source.appending(component: name), to: child, project: project)
            }
            Self.removeEmptyDirectory(source)
            return
        }

        try Self.checkDirectory(target.deletingLastPathComponent(), create: true)
        var output = target
        if try Self.entry(target) != nil {
            // Keep both versions without letting a later checkpoint deletion resurrect the old one.
            let archive = project.directory.appending(component: "migration_conflicts", directoryHint: .isDirectory)
                .appending(component: UUID().uuidString, directoryHint: .isDirectory)
            try Self.checkDirectory(archive, create: true)
            output = archive.appending(component: source.lastPathComponent)
        }
        try Self.moveExclusively(source, to: output, original: original)
    }

    private static func moveExclusively(_ source: URL, to output: URL, original: stat) throws {
        // One filesystem, exclusive rename. A failed move (including EXDEV) leaves the source intact.
        guard renamex_np(source.path, output.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard let moved = try Self.entry(output), moved.st_dev == original.st_dev,
              moved.st_ino == original.st_ino, moved.st_size == original.st_size else {
            throw CocoaError(.fileWriteUnknown)
        }
    }

    private static func removeEmptyDirectory(_ url: URL) {
        // Never recursively delete a directory after enumerating it. A new file may have arrived.
        _ = rmdir(url.path)
    }

    // Never promote arbitrary entries from the old mixed directory into disposable storage.
    // Publish the manifest last so an interrupted adoption can resume before stages are reused.
    private static let legacyArtifacts = [
        "stage1", "stage15", "stage2", "stage25", "stage35", "waveform_peaks", "waveform_peaks.json", "manifest.json"
    ]

    func stageDirectory(for id: UUID, create: Bool) throws -> URL {
        let old = legacyJob(id)
        if try Self.checkDirectory(old) {
            try Self.migrationLock.withLock { _ in
                guard try Self.checkDirectory(old) else { return }
                let lock = try project(id).acquireLock()
                defer { lock.release() }
                for name in Self.legacyArtifacts {
                    let source = old.appending(component: name)
                    guard let original = try Self.entry(source) else { continue }
                    try Task.checkCancellation()
                    let target = try cacheDirectory(for: id).appending(component: name)
                    if try Self.entry(target) == nil {
                        try Self.moveExclusively(source, to: target, original: original)
                    }
                }
                Self.removeEmptyDirectory(old)
            }
        }
        return try cacheDirectory(for: id, create: create)
    }

    /// Legacy jobs mixed human data and caches. Never recurse into a human folder during a purge.
    func clearCache(for id: UUID) throws {
        try Self.migrationLock.withLock { _ in
            let cache = try cacheDirectory(for: id, create: false)
            if try Self.checkDirectory(cache) { try Self.files.removeItem(at: cache) }
            let job = legacyJob(id)
            guard try Self.checkDirectory(job) else { return }
            let lock = try project(id).acquireLock()
            defer { lock.release() }
            for name in Self.legacyArtifacts {
                let child = job.appending(component: name)
                guard try Self.entry(child) != nil else { continue }
                try Self.files.removeItem(at: child)
            }
            Self.removeEmptyDirectory(job)
        }
    }

    /// Explicit deletion only. Validate all roots before removing any of them.
    public func deleteProject(_ id: UUID) throws {
        let lock = try project(id).acquireLock()
        defer { lock.release() }
        try deleteProject(id, holding: lock)
    }

    package func deleteProject(_ id: UUID, holding lock: ProjectLockGuard) throws {
        guard lock.isLocked, lock.lockFileURL == project(id).lockFileURL else {
            throw ProjectLockError.unsafeLockPath(lock.lockFileURL.path)
        }
        try Self.migrationLock.withLock { _ in
            let roots = [project(id).directory, try cacheDirectory(for: id, create: false), legacyJob(id)]
                + [Folder.checkpoints, .theaterQC, .frames].map { legacySession(id, $0) }
            let existing = try roots.filter { try Self.checkDirectory($0) }
            for url in existing { try Self.files.removeItem(at: url) }
        }
    }
}
