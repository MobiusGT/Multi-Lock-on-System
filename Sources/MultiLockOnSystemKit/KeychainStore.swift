import Foundation
import os
import Security

/// Keychain account identifiers for cloud API secrets.
/// Secrets live strictly in macOS Keychain (never in UserDefaults or SwiftData).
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

public enum KeychainError: Error, Equatable, Sendable {
    case encodingFailed
    case unexpectedStatus(OSStatus)
}

/// Abstract secret store allowing unit tests and isolated self-tests to avoid touching
/// the user's real login keychain while production uses macOS Security.framework.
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

/// Production macOS Keychain store scoped to `com.mobiusgt.multi-lock-on-system`.
public final class MacOSKeychainStore: SecretStoring {
    public let serviceName: String

    public init(serviceName: String = AppConstants.keychainService) {
        self.serviceName = serviceName
    }

    public func readSecret(forKey key: String) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
        guard let data = result as? Data, let value = String(data: data, encoding: .utf8) else {
            return nil
        }
        return value
    }

    public func saveSecret(_ secret: String, forKey key: String) throws {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            try deleteSecret(forKey: key)
            return
        }
        guard let data = trimmed.data(using: .utf8) else {
            throw KeychainError.encodingFailed
        }

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: key,
        ]

        let existingStatus = SecItemCopyMatching(baseQuery as CFDictionary, nil)
        if existingStatus == errSecSuccess {
            let update: [String: Any] = [kSecValueData as String: data]
            let status = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
            guard status == errSecSuccess else {
                throw KeychainError.unexpectedStatus(status)
            }
        } else if existingStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let status = SecItemAdd(addQuery as CFDictionary, nil)
            guard status == errSecSuccess else {
                throw KeychainError.unexpectedStatus(status)
            }
        } else {
            throw KeychainError.unexpectedStatus(existingStatus)
        }
    }

    public func deleteSecret(forKey key: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: key,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}

/// Thread-safe in-memory secret store for Swift Testing and isolated `/tmp` self-test runs.
public final class InMemorySecretStore: SecretStoring {
    public let serviceName: String
    private let storage = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    public init(serviceName: String = AppConstants.keychainService, initial: [APIKeyAccount: String] = [:]) {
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
