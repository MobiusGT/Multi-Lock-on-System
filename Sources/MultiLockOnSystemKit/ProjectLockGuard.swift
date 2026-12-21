import Darwin
import Foundation
import Synchronization

// MARK: - Simultaneous GUI/CLI Project Lock Guard (12-16a)

/// Identifies which process kind currently holds a project lock.
public enum ProjectLockOwner: String, Codable, Equatable, Sendable {
    case gui
    case cli
}

/// Metadata written inside `Projects/.locks/<id>.lock` while the advisory `flock` is held.
public struct ProjectLockMetadata: Codable, Equatable, Sendable {
    public var pid: Int32
    public var owner: ProjectLockOwner
    public var acquiredAt: String

    public init(pid: Int32 = getpid(), owner: ProjectLockOwner, acquiredAt: String = Self.currentISOTimestamp()) {
        self.pid = pid
        self.owner = owner
        self.acquiredAt = acquiredAt
    }

    public var summaryDescription: String {
        "\(owner.rawValue.uppercased()) process (PID \(pid), since \(acquiredAt))"
    }

    public static func currentISOTimestamp() -> String {
        Date.now.ISO8601Format(.iso8601)
    }
}

/// Errors thrown when acquiring or validating a `Projects/.locks/<id>.lock` advisory file lock.
public enum ProjectLockError: Error, Equatable, LocalizedError, Sendable {
    case cacheDirectoryNotAllowed(String)
    case unsafeLockPath(String)
    case lockedByAnotherProcess(ownerDescription: String)
    case systemError(code: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .cacheDirectoryNotAllowed(let path):
            "Project locks must live under Projects/.locks/, never Cache/: \(path)"
        case .unsafeLockPath(let path):
            "Refusing to acquire project lock at unsafe path: \(path)"
        case .lockedByAnotherProcess(let ownerDescription):
            "Project is currently locked by \(ownerDescription). Close the active operation and try again."
        case .systemError(let code, let message):
            "Could not acquire project lock (errno \(code)): \(message)"
        }
    }
}

/// Pure-Swift `Sendable` advisory file lock using non-blocking POSIX `flock(fd, LOCK_EX | LOCK_NB)`
/// on `Projects/.locks/<id>.lock`. Automatically releases and closes the file descriptor on `release()`
/// or `deinit`.
public final class ProjectLockGuard: Sendable {
    static func lockURL(for directory: URL) -> URL {
        let name = directory.lastPathComponent
        let key = UUID(uuidString: name)?.uuidString ?? name
        return directory.deletingLastPathComponent().appending(component: ".locks", directoryHint: .isDirectory)
            .appending(component: "\(key).lock", directoryHint: .notDirectory)
    }

    /// Resolve aliases by directory identity. A separate lower-case folder on a
    /// case-sensitive volume is distinct from the disposable Cache directory.
    private static func isCachePath(_ directory: URL) -> Bool {
        var cursor = directory
        while cursor.path != "/" {
            let parent = cursor.deletingLastPathComponent()
            if cursor.lastPathComponent == "Cache" { return true }
            var current = stat(), cache = stat()
            if stat(cursor.path, &current) == 0,
               stat(parent.appending(component: "Cache").path, &cache) == 0,
               current.st_dev == cache.st_dev && current.st_ino == cache.st_ino { return true }
            if cursor.lastPathComponent.lowercased() == "cache",
               (try? parent.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames) == false {
                return true
            }
            guard parent.path != cursor.path else { break }
            cursor = parent
        }
        return false
    }

    public let lockFileURL: URL
    public let metadata: ProjectLockMetadata

    private let descriptor: Mutex<Int32>

    private init(fileDescriptor: Int32, lockFileURL: URL, metadata: ProjectLockMetadata) {
        self.descriptor = Mutex(fileDescriptor)
        self.lockFileURL = lockFileURL
        self.metadata = metadata
    }

    deinit {
        release()
    }

    /// True while this guard still owns the active advisory lock.
    public var isLocked: Bool {
        descriptor.withLock { $0 >= 0 }
    }

    /// Releases the `flock` and closes the underlying file descriptor. Safe to call multiple times.
    public func release() {
        let fd = descriptor.withLock { current -> Int32 in
            let existing = current
            current = -1
            return existing
        }
        guard fd >= 0 else { return }
        _ = flock(fd, LOCK_UN)
        _ = close(fd)
    }

    /// Acquires a non-blocking exclusive lock on `Projects/.locks/<projectID>.lock`.
    public static func acquire(
        projectID: UUID,
        layout: ProjectStorageLayout,
        owner: ProjectLockOwner = .gui
    ) throws -> ProjectLockGuard {
        let projectDirectory = layout.project(projectID).directory
        return try acquire(projectDirectory: projectDirectory, owner: owner)
    }

    /// Acquires a non-blocking exclusive lock on `<parent>/.locks/<project>.lock`.
    /// Rejects `Cache/` paths and symlinked/traversal paths.
    public static func acquire(
        projectDirectory: URL,
        owner: ProjectLockOwner = .gui
    ) throws -> ProjectLockGuard {
        guard projectDirectory.isFileURL else {
            throw ProjectLockError.unsafeLockPath(projectDirectory.path)
        }
        guard !projectDirectory.pathComponents.contains(".."), !projectDirectory.lastPathComponent.isEmpty,
              projectDirectory.path != "/" else { throw ProjectLockError.unsafeLockPath(projectDirectory.path) }
        if isCachePath(projectDirectory) {
            throw ProjectLockError.cacheDirectoryNotAllowed(projectDirectory.path)
        }

        let lockURL = lockURL(for: projectDirectory)
        do {
            try ProjectStorageLayout.checkDirectory(projectDirectory)
            try ProjectStorageLayout.checkDirectory(lockURL.deletingLastPathComponent(), create: true)
        } catch {
            throw ProjectLockError.unsafeLockPath(projectDirectory.path)
        }

        let openPath = normalizedPOSIXPath(for: lockURL)
        guard !openPath.contains("\0") else {
            throw ProjectLockError.unsafeLockPath(lockURL.path)
        }

        let fd = open(openPath, O_CREAT | O_RDWR | O_NONBLOCK | O_NOFOLLOW_ANY | O_CLOEXEC, S_IRUSR | S_IWUSR)
        if fd < 0 {
            let err = errno
            if err == ELOOP {
                throw ProjectLockError.unsafeLockPath(lockURL.path)
            }
            throw ProjectLockError.systemError(code: err, message: String(cString: strerror(err)))
        }

        // Verify the opened descriptor is a regular file with no hard-link aliasing.
        var st = stat()
        if fstat(fd, &st) != 0 || (st.st_mode & S_IFMT) != S_IFREG || st.st_nlink != 1 {
            _ = close(fd)
            throw ProjectLockError.unsafeLockPath(lockURL.path)
        }

        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let err = errno
            let ownerDescription = readOwnerDescription(from: fd)
            _ = close(fd)
            if err == EWOULDBLOCK || err == EAGAIN {
                throw ProjectLockError.lockedByAnotherProcess(ownerDescription: ownerDescription)
            }
            throw ProjectLockError.systemError(code: err, message: String(cString: strerror(err)))
        }

        let metadata = ProjectLockMetadata(owner: owner)
        writeMetadata(metadata, to: fd)
        return ProjectLockGuard(fileDescriptor: fd, lockFileURL: lockURL, metadata: metadata)
    }

    /// Acquires `Projects/.locks/<projectID>.lock`, executes `body`, and guarantees release on exit.
    public static func withProjectLock<T>(
        projectID: UUID,
        layout: ProjectStorageLayout,
        owner: ProjectLockOwner = .gui,
        _ body: () throws -> T
    ) throws -> T {
        let guardLock = try acquire(projectID: projectID, layout: layout, owner: owner)
        defer { guardLock.release() }
        return try body()
    }

    /// Acquires `<parent>/.locks/<project>.lock`, executes `body`, and guarantees release on exit.
    public static func withProjectLock<T>(
        projectDirectory: URL,
        owner: ProjectLockOwner = .gui,
        _ body: () throws -> T
    ) throws -> T {
        let guardLock = try acquire(projectDirectory: projectDirectory, owner: owner)
        defer { guardLock.release() }
        return try body()
    }

    /// Async variant guaranteeing release even when the calling task throws or is cancelled.
    public static func withProjectLock<T: Sendable>(
        projectID: UUID,
        layout: ProjectStorageLayout,
        owner: ProjectLockOwner = .gui,
        _ body: () async throws -> T
    ) async throws -> T {
        let guardLock = try acquire(projectID: projectID, layout: layout, owner: owner)
        defer { guardLock.release() }
        return try await body()
    }

    /// Reads the lock metadata currently stored in `<parent>/.locks/<project>.lock`, if readable.
    public static func inspectMetadata(at lockFileURL: URL) -> ProjectLockMetadata? {
        guard let data = try? SafeFiles.read(lockFileURL, limit: 8_192) else { return nil }
        return try? JSONDecoder().decode(ProjectLockMetadata.self, from: data)
    }

    // MARK: - POSIX Helpers

    private static func normalizedPOSIXPath(for url: URL) -> String {
        var path = url.path
        if path.hasPrefix("/var/") || path.hasPrefix("/tmp/") {
            path = "/private" + path
        }
        return path
    }

    private static func writeMetadata(_ metadata: ProjectLockMetadata, to fd: Int32) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard var data = try? encoder.encode(metadata) else { return }
        data.append(0x0A)
        _ = ftruncate(fd, 0)
        _ = lseek(fd, 0, SEEK_SET)
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var remaining = rawBuffer.count
            var offset = 0
            while remaining > 0 {
                let written = Darwin.write(fd, base.advanced(by: offset), remaining)
                if written <= 0 { break }
                offset += written
                remaining -= written
            }
        }
    }

    private static func readOwnerDescription(from fd: Int32) -> String {
        var buffer = [UInt8](repeating: 0, count: 4_096)
        let readCount = pread(fd, &buffer, buffer.count, 0)
        guard readCount > 0 else { return "another process" }
        let data = Data(buffer.prefix(readCount))
        if let meta = try? JSONDecoder().decode(ProjectLockMetadata.self, from: data) {
            return meta.summaryDescription
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty
        {
            return text
        }
        return "another process"
    }
}
