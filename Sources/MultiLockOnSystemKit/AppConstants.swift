import Foundation

/// Canonical metadata and filesystem locations shared across the app and kit targets.
public enum AppConstants: Sendable {
    public static let displayName = "Multi Lock-on System"
    public static let bundleIdentifier = "com.mobiusgt.multi-lock-on-system"
    public static let keychainService = "com.mobiusgt.multi-lock-on-system"
    public static let repositoryURLString = "https://github.com/MobiusGT/Multi-Lock-on-System"
    public static let repositoryURL = URL(string: repositoryURLString)!
    public static let appSupportFolderName = "Multi Lock-on System"
    public static let storeFilename = "MultiLockOnSystem.store"

    /// Default ~/Library/Application Support/Multi Lock-on System directory.
    public static func applicationSupportDirectory(
        baseDirectory: URL = URL.applicationSupportDirectory
    ) -> URL {
        baseDirectory.appending(path: appSupportFolderName, directoryHint: .isDirectory)
    }

    public static func managedBinDirectory(
        baseDirectory: URL = URL.applicationSupportDirectory
    ) -> URL {
        applicationSupportDirectory(baseDirectory: baseDirectory)
            .appending(path: "bin", directoryHint: .isDirectory)
    }

    public static func workerDirectory(
        baseDirectory: URL = URL.applicationSupportDirectory
    ) -> URL {
        applicationSupportDirectory(baseDirectory: baseDirectory)
            .appending(path: "worker", directoryHint: .isDirectory)
    }

    public static func modelsDirectory(
        baseDirectory: URL = URL.applicationSupportDirectory
    ) -> URL {
        applicationSupportDirectory(baseDirectory: baseDirectory)
            .appending(path: "models", directoryHint: .isDirectory)
    }

    public static func jobsDirectory(
        baseDirectory: URL = URL.applicationSupportDirectory
    ) -> URL {
        applicationSupportDirectory(baseDirectory: baseDirectory)
            .appending(path: "jobs", directoryHint: .isDirectory)
    }
}
