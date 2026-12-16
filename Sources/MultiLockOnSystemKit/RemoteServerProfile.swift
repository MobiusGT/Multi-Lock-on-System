import Darwin
import Foundation

/// Supported LAN / NAS / remote inference server kinds selectable in Settings > Engines & Pipeline.
public enum RemoteServerKind: String, CaseIterable, Identifiable, Codable, Sendable {
    case openAICompatible = "openAICompatible"
    case ollama = "ollama"
    case llamaCpp = "llamaCpp"
    case oMLX = "oMLX"
    case remoteWhisperSTT = "remoteWhisperSTT"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .openAICompatible: "OpenAI-Compatible Vision/LLM"
        case .ollama: "Ollama"
        case .llamaCpp: "llama.cpp"
        case .oMLX: "oMLX"
        case .remoteWhisperSTT: "Remote Whisper STT (/v1/audio/transcriptions)"
        }
    }

    public var shortBadge: String {
        switch self {
        case .openAICompatible: "OpenAI API"
        case .ollama: "Ollama"
        case .llamaCpp: "llama.cpp"
        case .oMLX: "oMLX"
        case .remoteWhisperSTT: "Whisper STT"
        }
    }

    public var supportsVisionAndLLM: Bool {
        self != .remoteWhisperSTT
    }

    public var supportsAudioSTT: Bool {
        self == .remoteWhisperSTT || self == .openAICompatible
    }

    public var placeholderURL: String {
        switch self {
        case .openAICompatible: "http://192.168.1.50:8000/v1"
        case .ollama: "http://192.168.1.50:11434/v1"
        case .llamaCpp: "http://192.168.1.50:8080/v1"
        case .oMLX: "http://my-mac.local:8000/v1"
        case .remoteWhisperSTT: "http://192.168.1.50:8000/v1"
        }
    }
}

/// Reusable named LAN / NAS / remote server profile shared across Stage 1.5, 2, 2.5, and 3.5.
/// Optional Bearer Tokens are stored exclusively in macOS Keychain under `keychainAccountKey` (never serialized here).
public struct RemoteServerProfile: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var baseURL: String
    public var kind: RemoteServerKind
    public var discoveredModels: [String]
    public var lastCheckedSummary: String?
    /// Optional for profiles saved before token intent was tracked. Secrets remain in Keychain.
    public var requiresBearerToken: Bool?

    public var keychainAccountKey: String {
        "api-key.remote-server.\(id.uuidString)"
    }

    public var normalizedBaseURL: String {
        RemoteServerDiscovery.normalizedBaseURL(baseURL)
    }

    public init(
        id: UUID = UUID(),
        name: String,
        baseURL: String,
        kind: RemoteServerKind,
        discoveredModels: [String] = [],
        lastCheckedSummary: String? = nil
    ) {
        self.id = id
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.baseURL = RemoteServerDiscovery.normalizedBaseURL(baseURL)
        self.kind = kind
        self.discoveredModels = discoveredModels
        self.lastCheckedSummary = lastCheckedSummary
    }

    /// Suggested single-line launch command for running Qwen 4 35B-A3B locally via `llama-server` on 32 GB Apple Silicon Macs.
    public static let localLlamaCppQwen4LaunchCommand =
        "llama-server -hf unsloth/Qwen4-35B-A3B-GGUF:UD-IQ4_XS --port 9931 --ctx-size 32768"

    /// 1-click preset profile targeting a local OpenAI-compatible `llama.cpp` server (`http://127.0.0.1:9931/v1`).
    public static func localLlamaCppQwen4Preset() -> RemoteServerProfile {
        RemoteServerProfile(
            name: "Local llama.cpp (Qwen 4)",
            baseURL: "http://127.0.0.1:9931/v1",
            kind: .llamaCpp
        )
    }
}

public enum RemoteServerDiscoveryError: Error, LocalizedError, Sendable {
    case invalidURL(String)
    case httpError(Int)
    case invalidPayload

    public var errorDescription: String? {
        switch self {
        case .invalidURL:
            "Invalid server URL. Use HTTPS or a local network address without credentials, a query, or a fragment."
        case .httpError(let code):
            "Server returned HTTP \(code). Check the URL, port, and optional Bearer token."
        case .invalidPayload:
            "Server responded, but its model list format could not be parsed."
        }
    }
}

/// Pure URL construction and JSON parsing helpers for LAN / NAS server model discovery & routing.
public enum RemoteServerDiscovery: Sendable {
    public static func normalizedBaseURL(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }

    /// Plain HTTP is confined to literal local addresses and Bonjour names.
    /// No DNS lookups, shortened IPv4, zone identifiers, or encoded authorities.
    public static func validatedBaseURL(_ raw: String, allowPlainHTTPForSecrets: Bool = true) throws -> String {
        let invalid = RemoteServerDiscoveryError.invalidURL("[redacted]")
        let value = normalizedBaseURL(raw)
        guard !value.contains("\\"), !value.utf8.contains(where: { $0 <= 32 || $0 >= 127 }),
              let separator = value.range(of: "://"),
              let parts = URLComponents(string: value),
              let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let url = parts.url, var host = url.host(percentEncoded: false)?.lowercased(),
              !host.isEmpty else { throw invalid }
        let authority = value[separator.upperBound...].prefix { $0 != "/" }
        guard !authority.contains("%"), !authority.hasSuffix(":"),
              (1...65535).contains(parts.port ?? 443) else { throw invalid }
        if host.hasPrefix("["), host.hasSuffix("]") { host = String(host.dropFirst().dropLast()) }

        let hostPart = host.contains(":") ? "[\(host)]" : host
        let portPart = parts.port.map { ":\($0)" } ?? ""
        guard authority.lowercased() == hostPart + portPart else { throw invalid }
        let local: Bool
        var ipv4 = in_addr()
        var ipv6 = in6_addr()
        if inet_pton(AF_INET, host, &ipv4) == 1 {
            let ip = UInt32(bigEndian: ipv4.s_addr)
            guard ip >> 16 != 0xa9fe else { throw invalid }
            local = ip == 0x7f000001 || ip >> 24 == 10 || ip >> 20 == 0xac1
                || ip >> 16 == 0xc0a8 || ip >> 22 == 0x191
        } else if inet_pton(AF_INET6, host, &ipv6) == 1 {
            let bytes = withUnsafeBytes(of: ipv6) { Array($0) }
            guard !(bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80),
                  !(bytes.prefix(10).allSatisfy { $0 == 0 } && bytes[10] == 255 && bytes[11] == 255)
            else { throw invalid }
            local = (bytes.prefix(15).allSatisfy { $0 == 0 } && bytes[15] == 1) || bytes[0] & 0xfe == 0xfc
        } else {
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            guard host.count <= 253, inet_aton(host, &ipv4) == 0,
                  labels.allSatisfy({ label in
                      (1...63).contains(label.count) && label.first != "-" && label.last != "-"
                          && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
                  }) else { throw invalid }
            local = host == "localhost" || host.hasSuffix(".local")
        }
        guard scheme == "https" || (allowPlainHTTPForSecrets && local) else { throw invalid }
        return value
    }

    /// Builds the discovery request (`GET /v1/models` or Ollama `GET /api/tags`) with optional Bearer token.
    public static func makeDiscoveryRequest(
        for profile: RemoteServerProfile,
        bearerToken: String? = nil
    ) -> URLRequest? {
        guard let base = try? validatedBaseURL(profile.baseURL) else { return nil }

        let endpointString: String
        switch profile.kind {
        case .ollama:
            if base.hasSuffix("/v1") {
                let root = String(base.dropLast(3))
                endpointString = "\(root)/api/tags"
            } else {
                endpointString = "\(base)/api/tags"
            }
        case .openAICompatible, .llamaCpp, .oMLX, .remoteWhisperSTT:
            if base.hasSuffix("/v1") {
                endpointString = "\(base)/models"
            } else {
                endpointString = "\(base)/v1/models"
            }
        }

        guard let url = URL(string: endpointString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 2
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            guard token.rangeOfCharacter(from: .controlCharacters) == nil else { return nil }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    /// Parses OpenAI `{"data":[{"id":...}]}` or Ollama `{"models":[{"name":...}]}` responses into sorted model IDs.
    public static func parseDiscoveredModels(from data: Data, kind: RemoteServerKind) throws -> [String] {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw RemoteServerDiscoveryError.invalidPayload
        }

        var found: [String] = []
        if let openAIData = root["data"] as? [[String: Any]] {
            for item in openAIData {
                if let id = item["id"] as? String, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    found.append(id.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
        }
        if let ollamaModels = root["models"] as? [[String: Any]] {
            for item in ollamaModels {
                let candidate = (item["name"] as? String) ?? (item["model"] as? String)
                if let name = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    found.append(name)
                }
            }
        }

        // Preserve OpenAI/Ollama discovery while deduplicating and sorting deterministically.
        var seen = Set<String>()
        var unique: [String] = []
        for name in found where name.utf8.count <= 200 &&
            name.rangeOfCharacter(from: .controlCharacters) == nil && seen.insert(name).inserted {
            unique.append(name)
            if unique.count == 500 { break }
        }
        if unique.isEmpty && (root["data"] as? [Any])?.isEmpty != true && (root["models"] as? [Any])?.isEmpty != true {
            throw RemoteServerDiscoveryError.invalidPayload
        }
        return unique.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Returns the base URL normalized for OpenAI-compatible or Ollama chat requests in the Python worker.
    public static func inferenceBaseURL(for profile: RemoteServerProfile) -> String {
        let base = normalizedBaseURL(profile.baseURL)
        switch profile.kind {
        case .ollama:
            return base
        case .openAICompatible, .llamaCpp, .oMLX, .remoteWhisperSTT:
            return base.hasSuffix("/v1") ? base : "\(base)/v1"
        }
    }

    /// Returns the full `/v1/audio/transcriptions` endpoint URL for Remote Whisper STT servers.
    public static func audioTranscriptionsURL(for profile: RemoteServerProfile) -> String {
        let v1Base = inferenceBaseURL(for: profile)
        return "\(v1Base)/audio/transcriptions"
    }
}
