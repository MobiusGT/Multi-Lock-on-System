import Darwin
import Foundation
import SQLite3

// MARK: - 19s SwiftData Pre-Open Backup & Recovery

/// Metadata recorded alongside each validated pre-open SQLite store backup.
public struct SwiftDataBackupRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var directoryName: String
    public var createdAtMs: Int64
    public var storeFilename: String
    public var hasWAL: Bool
    public var hasSHM: Bool
    public var totalBytes: Int64
    public var backupDirectoryPath: String

    public var createdAt: Date {
        Date(timeIntervalSince1970: Double(createdAtMs) / 1_000)
    }

    public var backupDirectoryURL: URL {
        URL(fileURLWithPath: backupDirectoryPath, isDirectory: true)
    }

    public var storeFileURL: URL {
        backupDirectoryURL.appending(component: storeFilename, directoryHint: .notDirectory)
    }

    public init(
        id: UUID = UUID(),
        directoryName: String,
        createdAtMs: Int64,
        storeFilename: String,
        hasWAL: Bool,
        hasSHM: Bool,
        totalBytes: Int64,
        backupDirectoryPath: String
    ) {
        self.id = id
        self.directoryName = directoryName
        self.createdAtMs = createdAtMs
        self.storeFilename = storeFilename
        self.hasWAL = hasWAL
        self.hasSHM = hasSHM
        self.totalBytes = totalBytes
        self.backupDirectoryPath = backupDirectoryPath
    }
}

/// Record of an unreadable primary SQLite store preserved safely in quarantine (never wiped).
public struct SwiftDataQuarantineRecord: Codable, Equatable, Sendable {
    public var quarantinedDirectoryPath: String
    public var originalStorePath: String
    public var reason: String
    public var quarantinedAtMs: Int64

    public var quarantinedDirectoryURL: URL {
        URL(fileURLWithPath: quarantinedDirectoryPath, isDirectory: true)
    }

    public init(
        quarantinedDirectoryPath: String,
        originalStorePath: String,
        reason: String,
        quarantinedAtMs: Int64
    ) {
        self.quarantinedDirectoryPath = quarantinedDirectoryPath
        self.originalStorePath = originalStorePath
        self.reason = reason
        self.quarantinedAtMs = quarantinedAtMs
    }
}

/// Outcome returned when `SwiftDataBackupManager.openOrRecover` had to recover from a store open failure.
public enum SwiftDataRecoveryOutcome: Equatable, Sendable {
    /// Primary store was quarantined safely and the latest valid pre-open backup was restored.
    case restoredFromBackup(backup: SwiftDataBackupRecord, quarantine: SwiftDataQuarantineRecord)
    /// Primary store was quarantined safely and no valid backup could be opened, so a clean store was created.
    case quarantinedFreshStart(quarantine: SwiftDataQuarantineRecord, attemptedBackups: Int)
    /// The primary store was gone, and the latest valid backup took its place.
    case restoredMissingStore(backup: SwiftDataBackupRecord)
    /// The primary store was gone and none of its backups could be opened, so a clean store was created.
    case missingStoreFreshStart(attemptedBackups: Int)

    /// The preserved copy of an unreadable store. A missing store left nothing to preserve.
    public var quarantine: SwiftDataQuarantineRecord? {
        switch self {
        case .restoredFromBackup(_, let q), .quarantinedFreshStart(let q, _): q
        case .restoredMissingStore, .missingStoreFreshStart: nil
        }
    }

    public var summaryTitle: String {
        switch self {
        case .restoredFromBackup:
            "Database Recovered from Pre-Open Backup"
        case .quarantinedFreshStart:
            "Original Database Quarantined Safely"
        case .restoredMissingStore:
            "Missing Database Restored from Backup"
        case .missingStoreFreshStart:
            "Database Was Missing"
        }
    }

    public var summaryDetail: String {
        switch self {
        case .restoredFromBackup(let backup, let quarantine):
            let stamp = backup.createdAt.formatted(date: .abbreviated, time: .shortened)
            return "The primary database could not be opened and was preserved intact at \(quarantine.quarantinedDirectoryURL.lastPathComponent). Restored the last valid backup from \(stamp)."
        case .quarantinedFreshStart(let quarantine, _):
            return "The primary database could not be opened and no earlier valid backup was available. Your original database files were preserved untouched at \(quarantine.quarantinedDirectoryURL.lastPathComponent)."
        case .restoredMissingStore(let backup):
            let stamp = backup.createdAt.formatted(date: .abbreviated, time: .shortened)
            return "The primary database was missing at launch. Restored the last valid backup from \(stamp)."
        case .missingStoreFreshStart:
            return "The primary database was missing at launch and none of its backups could be opened, so the library starts empty. The backups were kept."
        }
    }
}

public enum SwiftDataBackupError: Error, LocalizedError, Equatable, Sendable {
    case storeNotFound(String)
    case invalidSQLiteStore(String)
    case backupNotFound(String)
    case noValidBackupAvailable

    public var errorDescription: String? {
        switch self {
        case .storeNotFound(let path):
            "Database file not found at \(path)."
        case .invalidSQLiteStore(let path):
            "Database file at \(path) failed SQLite integrity verification."
        case .backupNotFound(let path):
            "Backup directory not found at \(path)."
        case .noValidBackupAvailable:
            "No valid pre-open database backup is available."
        }
    }
}

/// Creates rotating validated pre-open backups of the SwiftData SQLite store (`*.store` + `-wal`/`-shm`
/// if present, retaining the last `5` valid snapshots outside disposable `Cache/`) and provides safe
/// quarantine + automatic or user-triggered recovery if the primary store fails to open.
///
/// A small marker beside the backups says how far a recovery got. A launch that finds an unfinished one
/// puts the original files back first and starts the recovery again, so no crash ends in an empty library.
public enum SwiftDataBackupManager: Sendable {
    public static let defaultMaxBackups = 5
    private static let sqliteMagic = Data("SQLite format 3\0".utf8)
    private static let manifestFilename = "backup_manifest.json"
    private static let quarantineFolderName = "quarantined"
    private static let quarantineNoteFilename = "quarantine_reason.txt"
    private static let stagingPrefix = ".staging-"
    /// A staging folder this old belongs to a launch that ended early, not to one that is still copying.
    static let staleStagingAge: TimeInterval = 600

    /// Default backup directory beside `storeURL` under `Backups/swiftdata/` — strictly outside `Cache/`.
    public static func defaultBackupsDirectory(for storeURL: URL) -> URL {
        storeURL.deletingLastPathComponent()
            .appending(path: "Backups/swiftdata", directoryHint: .isDirectory)
    }

    public static func companionSidecarURLs(for storeURL: URL) -> (wal: URL, shm: URL) {
        (
            URL(fileURLWithPath: storeURL.path + "-wal"),
            URL(fileURLWithPath: storeURL.path + "-shm")
        )
    }

    /// Validates that `storeURL` is a regular SQLite 3 database file whose pages (including any
    /// sibling `-wal` / `-shm` files) pass `PRAGMA quick_check(1)` without mutating `storeURL`.
    public static func isValidSQLiteStore(at storeURL: URL) -> Bool {
        let fm = FileManager.default
        guard isRegularFile(storeURL) else { return false }
        guard hasSQLiteHeader(storeURL) else { return false }

        // Validate B-tree + WAL integrity inside an ephemeral temp directory so we never mutate
        // the source store or backup's -wal/-shm sidecars.
        let scratch = fm.temporaryDirectory.appending(
            component: "mls-sqlite-check-\(UUID().uuidString)",
            directoryHint: .isDirectory
        )
        do {
            try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
            defer { try? fm.removeItem(at: scratch) }

            let copyStore = scratch.appending(component: storeURL.lastPathComponent, directoryHint: .notDirectory)
            try fm.copyItem(at: storeURL, to: copyStore)
            let sidecars = companionSidecarURLs(for: storeURL)
            let copySidecars = companionSidecarURLs(for: copyStore)
            if isRegularFile(sidecars.wal) {
                try fm.copyItem(at: sidecars.wal, to: copySidecars.wal)
            }
            if isRegularFile(sidecars.shm) {
                try fm.copyItem(at: sidecars.shm, to: copySidecars.shm)
            }
            return runSQLiteQuickCheck(at: copyStore)
        } catch {
            return false
        }
    }

    private static func hasSQLiteHeader(_ storeURL: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: storeURL) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 100) else { return false }
        return header.count == 100 && header.prefix(16) == sqliteMagic
    }

    private static func runSQLiteQuickCheck(at pathURL: URL) -> Bool {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE
        guard sqlite3_open_v2(pathURL.path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return false
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA quick_check(1);", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return false
        }
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW,
              let cText = sqlite3_column_text(stmt, 0)
        else { return false }
        return String(cString: cText).lowercased() == "ok"
    }

    /// Creates a rotating pre-open backup of `storeURL` (+ `-wal` / `-shm` if present) before
    /// SwiftData opens it. Returns `nil` cleanly on first launch (when `storeURL` does not exist yet)
    /// or when the primary store fails validation (never displacing good backups with corrupt files).
    @discardableResult
    public static func createPreOpenBackup(
        of storeURL: URL,
        backupsDirectory: URL? = nil,
        maxBackups: Int = defaultMaxBackups,
        now: Date = .now
    ) throws -> SwiftDataBackupRecord? {
        let root = backupsDirectory ?? defaultBackupsDirectory(for: storeURL)
        guard let record = try copyIntoBackups(storeURL, root: root, now: now) else { return nil }
        pruneBackups(in: root, storeFilename: record.storeFilename, maxBackups: maxBackups)
        return record
    }

    /// Makes one validated backup and leaves the others alone. The copy is the only thing that is checked:
    /// it holds the same pages as the store, and the older backups were checked when they were made.
    private static func copyIntoBackups(_ storeURL: URL, root: URL, now: Date) throws -> SwiftDataBackupRecord? {
        let fm = FileManager.default
        guard isRegularFile(storeURL), hasSQLiteHeader(storeURL) else { return nil }

        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let id = UUID()
        let createdAtMs = milliseconds(now)
        let stamp = directoryStamp(for: now)
        let finalName = "\(stamp)_\(id.uuidString.prefix(8).lowercased())"
        let stagingDir = root.appending(component: stagingPrefix + id.uuidString, directoryHint: .isDirectory)
        let finalDir = root.appending(component: finalName, directoryHint: .isDirectory)

        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stagingDir) }

        let filename = storeURL.lastPathComponent
        let stagedStore = stagingDir.appending(component: filename, directoryHint: .notDirectory)
        try fm.copyItem(at: storeURL, to: stagedStore)

        let sourceSidecars = companionSidecarURLs(for: storeURL)
        let stagedSidecars = companionSidecarURLs(for: stagedStore)
        var hasWAL = false
        var hasSHM = false
        if isRegularFile(sourceSidecars.wal) {
            try fm.copyItem(at: sourceSidecars.wal, to: stagedSidecars.wal)
            hasWAL = true
        }
        if isRegularFile(sourceSidecars.shm) {
            try fm.copyItem(at: sourceSidecars.shm, to: stagedSidecars.shm)
            hasSHM = true
        }

        // Verify the staged copy before publishing it into rotation.
        guard isValidSQLiteStore(at: stagedStore) else { return nil }

        let totalBytes = fileSize(stagedStore)
            + (hasWAL ? fileSize(stagedSidecars.wal) : 0)
            + (hasSHM ? fileSize(stagedSidecars.shm) : 0)

        let record = SwiftDataBackupRecord(
            id: id,
            directoryName: finalName,
            createdAtMs: createdAtMs,
            storeFilename: filename,
            hasWAL: hasWAL,
            hasSHM: hasSHM,
            totalBytes: totalBytes,
            backupDirectoryPath: finalDir.path
        )
        let manifestData = try JSONEncoder().encode(record)
        try manifestData.write(to: stagingDir.appending(component: manifestFilename), options: .atomic)

        try fm.moveItem(at: stagingDir, to: finalDir)
        return record
    }

    /// Lists all validated backups under `backupsDirectory` sorted newest-first.
    public static func listValidBackups(
        in backupsDirectory: URL,
        storeFilename: String? = nil
    ) -> [SwiftDataBackupRecord] {
        backupRecords(in: backupsDirectory, storeFilename: storeFilename)
            .filter { isValidSQLiteStore(at: $0.storeFileURL) }
    }

    /// Every backup under `backupsDirectory`, newest first, without reading a page of any database.
    private static func backupRecords(in backupsDirectory: URL, storeFilename: String?) -> [SwiftDataBackupRecord] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: backupsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var records: [SwiftDataBackupRecord] = []
        for dir in entries {
            let name = dir.lastPathComponent
            if name == quarantineFolderName || name.hasPrefix(stagingPrefix) { continue }
            guard (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }

            let manifestURL = dir.appending(component: manifestFilename)
            let record: SwiftDataBackupRecord
            if let data = try? Data(contentsOf: manifestURL),
               var decoded = try? JSONDecoder().decode(SwiftDataBackupRecord.self, from: data)
            {
                decoded.backupDirectoryPath = dir.path
                record = decoded
            } else if let fallbackName = storeFilename {
                let candidate = dir.appending(component: fallbackName)
                guard fm.fileExists(atPath: candidate.path) else { continue }
                let mod = (try? candidate.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let sidecars = companionSidecarURLs(for: candidate)
                let wal = isRegularFile(sidecars.wal)
                let shm = isRegularFile(sidecars.shm)
                record = SwiftDataBackupRecord(
                    directoryName: name,
                    createdAtMs: Int64((mod.timeIntervalSince1970 * 1_000).rounded()),
                    storeFilename: fallbackName,
                    hasWAL: wal,
                    hasSHM: shm,
                    totalBytes: fileSize(candidate) + (wal ? fileSize(sidecars.wal) : 0) + (shm ? fileSize(sidecars.shm) : 0),
                    backupDirectoryPath: dir.path
                )
            } else {
                continue
            }

            if let storeFilename, record.storeFilename != storeFilename { continue }
            guard isRegularFile(record.storeFileURL) else { continue }
            records.append(record)
        }

        return records.sorted { lhs, rhs in
            if lhs.createdAtMs != rhs.createdAtMs { return lhs.createdAtMs > rhs.createdAtMs }
            return lhs.directoryName > rhs.directoryName
        }
    }

    /// Moves `storeURL` and any `-wal`/`-shm` sidecars into `quarantined/<timestamp>_<id>/`
    /// without deleting any user data.
    @discardableResult
    public static func quarantineStore(
        at storeURL: URL,
        backupsDirectory: URL? = nil,
        reason: String,
        now: Date = .now
    ) throws -> SwiftDataQuarantineRecord {
        let root = backupsDirectory ?? defaultBackupsDirectory(for: storeURL)
        let folder = try makeQuarantineFolder(in: root, now: now)
        return try moveStoreBundle(at: storeURL, into: folder, reason: reason, now: now)
    }

    private static func makeQuarantineFolder(in root: URL, now: Date) throws -> URL {
        let folder = root.appending(component: quarantineFolderName, directoryHint: .isDirectory)
            .appending(
                component: "\(directoryStamp(for: now))_\(UUID().uuidString.prefix(8).lowercased())",
                directoryHint: .isDirectory
            )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func moveStoreBundle(
        at storeURL: URL,
        into folder: URL,
        reason: String,
        now: Date
    ) throws -> SwiftDataQuarantineRecord {
        let fm = FileManager.default
        let target = folder.appending(component: storeURL.lastPathComponent, directoryHint: .notDirectory)
        for (source, destination) in zip(bundleURLs(for: storeURL), bundleURLs(for: target))
        where fm.fileExists(atPath: source.path) {
            try fm.moveItem(at: source, to: destination)
        }

        let note = "Quarantined at: \(now.ISO8601Format())\nOriginal path: \(storeURL.path)\nReason: \(reason)\n"
        // The files are safe already, so a note that cannot be written is no reason to stop.
        try? Data(note.utf8).write(to: folder.appending(component: quarantineNoteFilename), options: .atomic)

        return SwiftDataQuarantineRecord(
            quarantinedDirectoryPath: folder.path,
            originalStorePath: storeURL.path,
            reason: reason,
            quarantinedAtMs: milliseconds(now)
        )
    }

    /// Moves the files of a quarantine folder back to where they came from, and drops the folder once it is empty.
    /// A file that never left its place stays there.
    private static func returnStoreBundle(from folder: URL, to storeURL: URL) throws {
        let fm = FileManager.default
        let source = folder.appending(component: storeURL.lastPathComponent, directoryHint: .notDirectory)
        for (kept, original) in zip(bundleURLs(for: source), bundleURLs(for: storeURL))
        where fm.fileExists(atPath: kept.path) && !fm.fileExists(atPath: original.path) {
            try fm.moveItem(at: kept, to: original)
        }
        if !bundleURLs(for: source).contains(where: { fm.fileExists(atPath: $0.path) }) {
            try? fm.removeItem(at: folder)
        }
    }

    /// Restores a validated backup into `storeURL`, quarantining any existing store first so no data is silently lost.
    @discardableResult
    public static func restoreBackup(
        _ backup: SwiftDataBackupRecord,
        to storeURL: URL,
        backupsDirectory: URL? = nil,
        quarantineReason: String = "User-triggered backup restore",
        now: Date = .now
    ) throws -> SwiftDataQuarantineRecord? {
        guard isValidSQLiteStore(at: backup.storeFileURL) else {
            throw SwiftDataBackupError.invalidSQLiteStore(backup.storeFileURL.path)
        }

        var quarantine: SwiftDataQuarantineRecord? = nil
        if storeBundleExists(at: storeURL) {
            quarantine = try quarantineStore(
                at: storeURL,
                backupsDirectory: backupsDirectory,
                reason: quarantineReason,
                now: now
            )
        }

        do {
            try copyStoreBundle(from: backup.storeFileURL, to: storeURL)
        } catch {
            if let quarantine {
                removeStoreBundleFiles(at: storeURL)
                try? returnStoreBundle(from: quarantine.quarantinedDirectoryURL, to: storeURL)
            }
            throw error
        }
        return quarantine
    }

    /// Runs pre-open backup, attempts `open(storeURL)`, and if opening fails, quarantines the broken store
    /// (never wiping user data) and attempts automatic recovery from the newest valid pre-open backup.
    ///
    /// A store that is missing beside its own backups is restored from the latest valid one. When nothing opens at
    /// all, not even an empty store, the original files go back to `storeURL` before the error is thrown.
    /// Old backups are only dropped after the primary store opened, never by a launch that had to recover.
    public static func openOrRecover<Container>(
        storeURL: URL,
        backupsDirectory: URL? = nil,
        maxBackups: Int = defaultMaxBackups,
        now: Date = .now,
        open: (URL) throws -> Container
    ) throws -> (container: Container, backup: SwiftDataBackupRecord?, recovery: SwiftDataRecoveryOutcome?) {
        let root = backupsDirectory ?? defaultBackupsDirectory(for: storeURL)
        let filename = storeURL.lastPathComponent
        sweepStaleStaging(in: root)
        rewindUnfinishedRecovery(of: storeURL, root: root, now: now)

        if !FileManager.default.fileExists(atPath: storeURL.path),
           !backupRecords(in: root, storeFilename: filename).isEmpty
        {
            let restored = try restoreMissingStore(at: storeURL, root: root, now: now, open: open)
            return (restored.container, nil, restored.outcome)
        }

        let preOpenBackup = (try? copyIntoBackups(storeURL, root: root, now: now)) ?? nil
        do {
            let container = try open(storeURL)
            if preOpenBackup != nil {
                pruneBackups(in: root, storeFilename: filename, maxBackups: maxBackups)
            }
            return (container, preOpenBackup, nil)
        } catch let primaryError {
            let recovered = try recover(
                storeURL,
                from: primaryError,
                preOpenBackup: preOpenBackup,
                root: root,
                now: now,
                open: open
            )
            return (recovered.container, nil, recovered.outcome)
        }
    }

    private static func recover<Container>(
        _ storeURL: URL,
        from primaryError: any Error,
        preOpenBackup: SwiftDataBackupRecord?,
        root: URL,
        now: Date,
        open: (URL) throws -> Container
    ) throws -> (container: Container, outcome: SwiftDataRecoveryOutcome) {
        let folder = try makeQuarantineFolder(in: root, now: now)
        var marker = readMarker(in: root, for: storeURL)
        marker.quarantineFolder = folder.lastPathComponent
        marker.phase = .quarantining
        writeMarker(marker, in: root, for: storeURL)

        do {
            let quarantine = try moveStoreBundle(
                at: storeURL,
                into: folder,
                reason: String(describing: primaryError),
                now: now
            )
            marker.phase = .restoring
            writeMarker(marker, in: root, for: storeURL)

            let attempt = openNewestBackup(for: storeURL, root: root, preOpenBackup: preOpenBackup, open: open)
            if let (container, backup) = attempt.opened {
                settleMarker(marker, in: root, for: storeURL, keepingBackupsThrough: now)
                return (container, .restoredFromBackup(backup: backup, quarantine: quarantine))
            }

            // No backup could open — original files remain untouched in quarantine.
            let fresh = try open(storeURL)
            settleMarker(marker, in: root, for: storeURL, keepingBackupsThrough: now)
            return (fresh, .quarantinedFreshStart(quarantine: quarantine, attemptedBackups: attempt.attempted))
        } catch {
            // Not even an empty store opens, so the store is not what is broken. Its files go back to their place.
            if marker.phase == .restoring {
                removeStoreBundleFiles(at: storeURL)
                marker.phase = .quarantining
                writeMarker(marker, in: root, for: storeURL)
            }
            if (try? returnStoreBundle(from: folder, to: storeURL)) != nil {
                settleMarker(marker, in: root, for: storeURL, keepingBackupsThrough: nil)
            }
            throw primaryError
        }
    }

    /// Fills the place of a store that is gone, although its backups are there, with the latest valid one.
    private static func restoreMissingStore<Container>(
        at storeURL: URL,
        root: URL,
        now: Date,
        open: (URL) throws -> Container
    ) throws -> (container: Container, outcome: SwiftDataRecoveryOutcome) {
        // Sidecars without their store are kept, because SQLite would read them into the restored one.
        if storeBundleExists(at: storeURL) {
            try quarantineStore(at: storeURL, backupsDirectory: root, reason: "Sidecar files without a database", now: now)
        }
        var marker = readMarker(in: root, for: storeURL)
        marker.quarantineFolder = nil
        marker.phase = .restoring
        writeMarker(marker, in: root, for: storeURL)

        let attempt = openNewestBackup(for: storeURL, root: root, preOpenBackup: nil, open: open)
        if let (container, backup) = attempt.opened {
            settleMarker(marker, in: root, for: storeURL, keepingBackupsThrough: now)
            return (container, .restoredMissingStore(backup: backup))
        }
        do {
            let fresh = try open(storeURL)
            settleMarker(marker, in: root, for: storeURL, keepingBackupsThrough: now)
            return (fresh, .missingStoreFreshStart(attemptedBackups: attempt.attempted))
        } catch {
            // The place stays empty, so the next launch looks for the backups again.
            removeStoreBundleFiles(at: storeURL)
            settleMarker(marker, in: root, for: storeURL, keepingBackupsThrough: nil)
            throw error
        }
    }

    /// Copies one valid backup after the other to `storeURL`, newest first, until one opens. Leaves nothing at
    /// `storeURL` when none does.
    private static func openNewestBackup<Container>(
        for storeURL: URL,
        root: URL,
        preOpenBackup: SwiftDataBackupRecord?,
        open: (URL) throws -> Container
    ) -> (opened: (container: Container, backup: SwiftDataBackupRecord)?, attempted: Int) {
        var attempted = 0
        for candidate in backupRecords(in: root, storeFilename: storeURL.lastPathComponent)
        where isValidSQLiteStore(at: candidate.storeFileURL) {
            attempted += 1
            do {
                try copyStoreBundle(from: candidate.storeFileURL, to: storeURL)
                return ((try open(storeURL), candidate), attempted)
            } catch {
                removeStoreBundleFiles(at: storeURL)
                // The backup of this launch is a second copy of the store that does not open.
                if candidate.id == preOpenBackup?.id {
                    try? FileManager.default.removeItem(at: candidate.backupDirectoryURL)
                }
            }
        }
        return (nil, attempted)
    }

    // MARK: - Recovery Marker

    /// How far a recovery got, on disk beside the backups.
    struct RecoveryMarker: Codable, Equatable {
        enum Phase: String, Codable {
            /// No recovery is under way.
            case settled
            /// The original files are moving out. What is still at the store's place is the original.
            case quarantining
            /// The original files are in quarantine. What is at the store's place is a copy of a backup.
            case restoring
        }

        var phase = Phase.settled
        var quarantineFolder: String?
        /// Backups up to this moment are from before a recovery and are never dropped to make room.
        var keepsBackupsThroughMs: Int64?
    }

    static func markerURL(in root: URL, for storeURL: URL) -> URL {
        root.appending(component: "recovery_marker.\(storeURL.lastPathComponent).json", directoryHint: .notDirectory)
    }

    static func readMarker(in root: URL, for storeURL: URL) -> RecoveryMarker {
        guard let data = try? Data(contentsOf: markerURL(in: root, for: storeURL)) else { return RecoveryMarker() }
        return (try? JSONDecoder().decode(RecoveryMarker.self, from: data)) ?? RecoveryMarker()
    }

    @discardableResult
    static func writeMarker(_ marker: RecoveryMarker, in root: URL, for storeURL: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try JSONEncoder().encode(marker).write(to: markerURL(in: root, for: storeURL), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func settleMarker(
        _ marker: RecoveryMarker,
        in root: URL,
        for storeURL: URL,
        keepingBackupsThrough date: Date?
    ) {
        var settled = marker
        settled.phase = .settled
        settled.quarantineFolder = nil
        if let date {
            settled.keepsBackupsThroughMs = max(marker.keepsBackupsThroughMs ?? .min, milliseconds(date))
        }
        // An unfinished marker must not outlive the recovery: the next launch would take the store for a copy.
        if settled == RecoveryMarker() || !writeMarker(settled, in: root, for: storeURL) {
            try? FileManager.default.removeItem(at: markerURL(in: root, for: storeURL))
        }
    }

    /// Puts the original files back when the last launch ended in the middle of a recovery. The launch then goes on
    /// as if that recovery never began: it opens them, or restores the latest valid backup.
    private static func rewindUnfinishedRecovery(of storeURL: URL, root: URL, now: Date) {
        var marker = readMarker(in: root, for: storeURL)
        guard marker.phase != .settled else { return }
        do {
            if marker.phase == .restoring, storeBundleExists(at: storeURL) {
                // A copy of a backup, or a part of one. It is kept all the same.
                try quarantineStore(
                    at: storeURL,
                    backupsDirectory: root,
                    reason: "Left by a recovery that did not finish",
                    now: now
                )
            }
            if let name = marker.quarantineFolder {
                marker.phase = .quarantining
                writeMarker(marker, in: root, for: storeURL)
                let folder = root.appending(component: quarantineFolderName, directoryHint: .isDirectory)
                    .appending(component: name, directoryHint: .isDirectory)
                try returnStoreBundle(from: folder, to: storeURL)
            }
            settleMarker(marker, in: root, for: storeURL, keepingBackupsThrough: nil)
        } catch {
            // The marker stays, so the next launch tries again.
        }
    }

    // MARK: - Internal Helpers

    private static func bundleURLs(for storeURL: URL) -> [URL] {
        let sidecars = companionSidecarURLs(for: storeURL)
        return [storeURL, sidecars.wal, sidecars.shm]
    }

    private static func storeBundleExists(at storeURL: URL) -> Bool {
        bundleURLs(for: storeURL).contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func copyStoreBundle(from sourceStoreURL: URL, to destinationStoreURL: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationStoreURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        removeStoreBundleFiles(at: destinationStoreURL)
        try fm.copyItem(at: sourceStoreURL, to: destinationStoreURL)

        let srcSidecars = companionSidecarURLs(for: sourceStoreURL)
        let dstSidecars = companionSidecarURLs(for: destinationStoreURL)
        if isRegularFile(srcSidecars.wal) {
            try fm.copyItem(at: srcSidecars.wal, to: dstSidecars.wal)
        }
        if isRegularFile(srcSidecars.shm) {
            try fm.copyItem(at: srcSidecars.shm, to: dstSidecars.shm)
        }
    }

    private static func removeStoreBundleFiles(at storeURL: URL) {
        let fm = FileManager.default
        for url in bundleURLs(for: storeURL) where fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: url)
        }
    }

    /// Keeps the newest `maxBackups`, and every backup from before the last recovery.
    private static func pruneBackups(in backupsDirectory: URL, storeFilename: String, maxBackups: Int) {
        let storeURL = backupsDirectory.appending(component: storeFilename, directoryHint: .notDirectory)
        let keepsThroughMs = readMarker(in: backupsDirectory, for: storeURL).keepsBackupsThroughMs ?? .min
        let rotating = backupRecords(in: backupsDirectory, storeFilename: storeFilename)
            .filter { $0.createdAtMs > keepsThroughMs }
        for stale in rotating.dropFirst(max(1, maxBackups)) {
            try? FileManager.default.removeItem(at: stale.backupDirectoryURL)
        }
    }

    /// Removes the staging folders of launches that ended while they made a backup.
    static func sweepStaleStaging(in backupsDirectory: URL) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: backupsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        for entry in entries where entry.lastPathComponent.hasPrefix(stagingPrefix) {
            let changed = try? entry.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            guard let changed, Date.now.timeIntervalSince(changed) > staleStagingAge else { continue }
            try? fm.removeItem(at: entry)
        }
    }

    private static func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000).rounded())
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return (info.st_mode & S_IFMT) == S_IFREG
    }

    private static func fileSize(_ url: URL) -> Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private static func directoryStamp(for date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withYear, .withMonth, .withDay, .withTime]
        return formatter.string(from: date)
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "Z", with: "")
    }
}
