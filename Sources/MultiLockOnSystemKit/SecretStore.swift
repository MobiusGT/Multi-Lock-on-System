import Darwin
import Foundation
import os

public enum APIKeyAccount: String, CaseIterable, Identifiable, Codable, Sendable {
    case gemini = "api-key.gemini"
    case openAICustom = "api-key.openai-custom"
    case cloudSTT = "api-key.cloud-stt"
    case deepl = "api-key.deepl"
    case translationQA = "api-key.translation-qa"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .gemini: "Gemini API Key"
        case .openAICustom: "OpenAI / Claude / Custom API Key"
        case .cloudSTT: "Cloud STT API Key"
        case .deepl: "DeepL / Translator API Key"
        case .translationQA: "Translation QA API Key"
        }
    }
}

public protocol SecretStoring: Sendable {
    var serviceName: String { get }
    func readSecret(forKey key: String) throws -> String?
    func saveSecret(_ secret: String, forKey key: String) throws
    func deleteSecret(forKey key: String) throws
}

public extension SecretStoring {
    func read(account: APIKeyAccount) throws -> String? {
        try readSecret(forKey: account.rawValue)
    }

    func save(_ secret: String, account: APIKeyAccount) throws {
        try saveSecret(secret, forKey: account.rawValue)
    }

    func delete(account: APIKeyAccount) throws {
        try deleteSecret(forKey: account.rawValue)
    }
}

/// Serialize read-modify-rename across instances and background presence checks.
/// The staging inode is private and excluded from backups before any bytes land.
public final class FileSecretStore: SecretStoring {
    public let serviceName = AppConstants.bundleIdentifier
    private static let lock = OSAllocatedUnfairLock()
    private let directory: URL
    private var file: URL { directory.appending(component: "secrets.json") }

    public init(directory: URL = AppConstants.applicationSupportDirectory()) {
        self.directory = directory
    }

    private func load() throws -> [String: String] {
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0, errno == ENOENT { return [:] }
        guard fd >= 0 else { throw POSIXError(.EACCES) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_uid == geteuid(), info.st_nlink == 1, info.st_mode & 0o777 == 0o600
        else { throw POSIXError(.EACCES) }
        return try JSONDecoder().decode([String: String].self, from: handle.readToEnd() ?? Data())
    }

    public func readSecret(forKey key: String) throws -> String? {
        try Self.lock.withLock { try load()[key] }
    }

    public func saveSecret(_ secret: String, forKey key: String) throws {
        try Self.lock.withLock {
            var values = try load()
            let value = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty && values[key] == nil { return }
            values[key] = value.isEmpty ? nil : value
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            var temporary = directory.appending(component: ".secrets-" + UUID().uuidString)
            let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { throw POSIXError(.EACCES) }
            defer { try? FileManager.default.removeItem(at: temporary) }
            let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var attributes = URLResourceValues()
            attributes.isExcludedFromBackup = true
            try temporary.setResourceValues(attributes)
            try handle.write(contentsOf: JSONEncoder().encode(values))
            try handle.synchronize()
            try handle.close()
            guard rename(temporary.path, file.path) == 0 else { throw POSIXError(.EIO) }
        }
    }

    public func deleteSecret(forKey key: String) throws {
        try saveSecret("", forKey: key)
    }
}

/// Thread-safe in-memory secret store for Swift Testing and isolated `/tmp` self-test runs.
public final class InMemorySecretStore: SecretStoring {
    public let serviceName: String
    private let storage = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    public init(serviceName: String = AppConstants.bundleIdentifier, initial: [APIKeyAccount: String] = [:]) {
        self.serviceName = serviceName
        let mapped = Dictionary(uniqueKeysWithValues: initial.map { ($0.key.rawValue, $0.value) })
        storage.withLock { $0 = mapped }
    }

    public func readSecret(forKey key: String) throws -> String? {
        storage.withLock { $0[key] }
    }

    public func saveSecret(_ secret: String, forKey key: String) throws {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        storage.withLock { state in
            if trimmed.isEmpty {
                state.removeValue(forKey: key)
            } else {
                state[key] = trimmed
            }
        }
    }

    public func deleteSecret(forKey key: String) throws {
        storage.withLock { _ = $0.removeValue(forKey: key) }
    }
}
