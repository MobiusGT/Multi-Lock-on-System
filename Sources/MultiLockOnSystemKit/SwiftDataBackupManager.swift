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

    public var quarantine: SwiftDataQuarantineRecord {
        switch self {
        case .restoredFromBackup(_, let q), .quarantinedFreshStart(let q, _): q
        }
    }

    public var summaryTitle: String {
        switch self {
        case .restoredFromBackup:
            "Database Recovered from Pre-Open Backup"
        case .quarantinedFreshStart:
            "Original Database Quarantined Safely"
        }
    }

    public var summaryDetail: String {
        switch self {
        case .restoredFromBackup(let backup, let quarantine):
            let stamp = backup.createdAt.formatted(date: .abbreviated, time: .shortened)
            return "The primary database could not be opened and was preserved intact at \(quarantine.quarantinedDirectoryURL.lastPathComponent). Restored the last valid backup from \(stamp)."
        case .quarantinedFreshStart(let quarantine, _):
            return "The primary database could not be opened and no earlier valid backup was available. Your original database files were preserved untouched at \(quarantine.quarantinedDirectoryURL.lastPathComponent)."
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
public enum SwiftDataBackupManager: Sendable {
    public static let defaultMaxBackups = 5
    private static let sqliteMagic = Data("SQLite format 3\0".utf8)
    private static let manifestFilename = "backup_manifest.json"
    private static let quarantineFolderName = "quarantined"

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
        guard let handle = try? FileHandle(forReadingFrom: storeURL) else { return false }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 100),
              header.count == 100,
              header.prefix(16) == sqliteMagic
        else { return false }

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
        let fm = FileManager.default
        guard fm.fileExists(atPath: storeURL.path) else { return nil }
        guard isValidSQLiteStore(at: storeURL) else { return nil }

        let root = backupsDirectory ?? defaultBackupsDirectory(for: storeURL)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        let id = UUID()
        let createdAtMs = Int64((now.timeIntervalSince1970 * 1_000).rounded())
        let stamp = directoryStamp(for: now)
        let finalName = "\(stamp)_\(id.uuidString.prefix(8).lowercased())"
        let stagingDir = root.appending(component: ".staging-\(id.uuidString)", directoryHint: .isDirectory)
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
        guard isValidSQLiteStore(at: stagedStore) else {
            throw SwiftDataBackupError.invalidSQLiteStore(stagedStore.path)
        }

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
        pruneBackups(in: root, storeFilename: filename, maxBackups: max(1, maxBackups))
        return record
    }

    /// Lists all validated backups under `backupsDirectory` sorted newest-first.
    public static func listValidBackups(
        in backupsDirectory: URL,
        storeFilename: String? = nil
    ) -> [SwiftDataBackupRecord] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: backupsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var records: [SwiftDataBackupRecord] = []
        for dir in entries {
            let name = dir.lastPathComponent
            if name == quarantineFolderName || name.hasPrefix(".staging-") { continue }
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
            guard isValidSQLiteStore(at: record.storeFileURL) else { continue }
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
        let fm = FileManager.default
        let root = backupsDirectory ?? defaultBackupsDirectory(for: storeURL)
        let quarantineRoot = root.appending(component: quarantineFolderName, directoryHint: .isDirectory)
        try fm.createDirectory(at: quarantineRoot, withIntermediateDirectories: true)

        let id = UUID()
        let stamp = directoryStamp(for: now)
        let targetDir = quarantineRoot.appending(
            component: "\(stamp)_\(id.uuidString.prefix(8).lowercased())",
            directoryHint: .isDirectory
        )
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let filename = storeURL.lastPathComponent
        if fm.fileExists(atPath: storeURL.path) {
            try fm.moveItem(at: storeURL, to: targetDir.appending(component: filename))
        }
        let sidecars = companionSidecarURLs(for: storeURL)
        if fm.fileExists(atPath: sidecars.wal.path) {
            try fm.moveItem(at: sidecars.wal, to: targetDir.appending(component: filename + "-wal"))
        }
        if fm.fileExists(atPath: sidecars.shm.path) {
            try fm.moveItem(at: sidecars.shm, to: targetDir.appending(component: filename + "-shm"))
        }

        let note = "Quarantined at: \(now.ISO8601Format())\nOriginal path: \(storeURL.path)\nReason: \(reason)\n"
        try Data(note.utf8).write(to: targetDir.appending(component: "quarantine_reason.txt"), options: .atomic)

        return SwiftDataQuarantineRecord(
            quarantinedDirectoryPath: targetDir.path,
            originalStorePath: storeURL.path,
            reason: reason,
            quarantinedAtMs: Int64((now.timeIntervalSince1970 * 1_000).rounded())
        )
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
        let fm = FileManager.default
        guard isValidSQLiteStore(at: backup.storeFileURL) else {
            throw SwiftDataBackupError.invalidSQLiteStore(backup.storeFileURL.path)
        }

        var quarantine: SwiftDataQuarantineRecord? = nil
        let targetSidecars = companionSidecarURLs(for: storeURL)
        if fm.fileExists(atPath: storeURL.path)
            || fm.fileExists(atPath: targetSidecars.wal.path)
            || fm.fileExists(atPath: targetSidecars.shm.path)
        {
            quarantine = try quarantineStore(
                at: storeURL,
                backupsDirectory: backupsDirectory,
                reason: quarantineReason,
                now: now
            )
        }

        try copyStoreBundle(from: backup.storeFileURL, to: storeURL)
        return quarantine
    }

    /// Runs pre-open backup, attempts `open(storeURL)`, and if opening fails, quarantines the broken store
    /// (never wiping user data) and attempts automatic recovery from the newest valid pre-open backup.
    public static func openOrRecover<Container>(
        storeURL: URL,
        backupsDirectory: URL? = nil,
        maxBackups: Int = defaultMaxBackups,
        now: Date = .now,
        open: (URL) throws -> Container
    ) throws -> (container: Container, backup: SwiftDataBackupRecord?, recovery: SwiftDataRecoveryOutcome?) {
        let dir = backupsDirectory ?? defaultBackupsDirectory(for: storeURL)
        let preOpenBackup = try? createPreOpenBackup(
            of: storeURL,
            backupsDirectory: dir,
            maxBackups: maxBackups,
            now: now
        )

        do {
            let container = try open(storeURL)
            return (container, preOpenBackup, nil)
        } catch let primaryError {
            let quarantine = try quarantineStore(
                at: storeURL,
                backupsDirectory: dir,
                reason: String(describing: primaryError),
                now: now
            )

            let validBackups = listValidBackups(in: dir, storeFilename: storeURL.lastPathComponent)
            for candidate in validBackups {
                removeStoreBundleFiles(at: storeURL)
                do {
                    try copyStoreBundle(from: candidate.storeFileURL, to: storeURL)
                    let recovered = try open(storeURL)
                    return (
                        recovered,
                        nil,
                        .restoredFromBackup(backup: candidate, quarantine: quarantine)
                    )
                } catch {
                    removeStoreBundleFiles(at: storeURL)
                    continue
                }
            }

            // No backup could open — original files remain untouched in quarantine.
            removeStoreBundleFiles(at: storeURL)
            let fresh = try open(storeURL)
            return (
                fresh,
                nil,
                .quarantinedFreshStart(quarantine: quarantine, attemptedBackups: validBackups.count)
            )
        }
    }

    // MARK: - Internal Helpers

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
        let sidecars = companionSidecarURLs(for: storeURL)
        for url in [storeURL, sidecars.wal, sidecars.shm] where fm.fileExists(atPath: url.path) {
            try? fm.removeItem(at: url)
        }
    }

    private static func pruneBackups(in backupsDirectory: URL, storeFilename: String, maxBackups: Int) {
        let valid = listValidBackups(in: backupsDirectory, storeFilename: storeFilename)
        guard valid.count > maxBackups else { return }
        let fm = FileManager.default
        for stale in valid.dropFirst(maxBackups) {
            try? fm.removeItem(at: stale.backupDirectoryURL)
        }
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
