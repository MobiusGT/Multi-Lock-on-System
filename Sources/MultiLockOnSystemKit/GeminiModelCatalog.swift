import Foundation

/// Parsed Gemini model descriptor returned from Google's `/v1beta/models` API.
public struct GeminiModelDescriptor: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var displayName: String

    public init(id: String, displayName: String? = nil) {
        self.id = id
        self.displayName = displayName ?? id
    }
}

/// Manages current Gemini 3.x defaults and live `/v1beta/models` response parsing & sorting
/// (automatically surfacing Gemini 4.x and 3.x newest-first while excluding non-generateContent models).
public enum GeminiModelCatalog: Sendable {
    public static let modelsEndpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!

    public static let defaultVisionModelID = "gemini-3.5-flash"
    public static let defaultQAModelID = "gemini-3.5-pro"

    public static let fallbackModels: [String] = [
        "gemini-3.5-pro",
        "gemini-3.5-flash",
        "gemini-3.1-pro",
        "gemini-3-flash",
    ]

    public static func makeListModelsRequest(apiKey: String) -> URLRequest {
        var request = URLRequest(url: modelsEndpoint, timeoutInterval: 8.0)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public static func parseAndSortModels(from data: Data) throws -> [GeminiModelDescriptor] {
        struct Response: Decodable {
            struct Item: Decodable {
                var name: String
                var displayName: String?
                var supportedGenerationMethods: [String]?
            }
            var models: [Item]?
        }

        let decoded = try JSONDecoder().decode(Response.self, from: data)
        let items = decoded.models ?? []

        var seen = Set<String>()
        var filtered: [GeminiModelDescriptor] = []

        for item in items {
            let methods = item.supportedGenerationMethods ?? []
            guard methods.contains("generateContent") else { continue }
            let slug = item.name.hasPrefix("models/")
                ? String(item.name.dropFirst("models/".count))
                : item.name
            guard slug.lowercased().hasPrefix("gemini-") else { continue }
            // Exclude pure embedding/aqa/audio-only tuning entries.
            let lower = slug.lowercased()
            if lower.contains("embedding") || lower.contains("aqa") || lower.contains("tts") {
                continue
            }
            guard seen.insert(slug).inserted else { continue }
            filtered.append(GeminiModelDescriptor(id: slug, displayName: item.displayName))
        }

        return filtered.sorted { lhs, rhs in
            let lKey = sortKey(for: lhs.id)
            let rKey = sortKey(for: rhs.id)
            if lKey != rKey { return lKey > rKey }
            return lhs.id < rhs.id
        }
    }

    /// Computes a deterministic descending version tuple `(major, minor, tierRank, stabilityRank)`
    /// so Gemini 4.x > Gemini 3.5 Pro > Gemini 3.5 Flash > Gemini 3.1 Pro > Gemini 3 Flash.
    public static func sortKey(for modelID: String) -> (Int, Int, Int, Int) {
        let lower = modelID.lowercased()
        let pattern = /gemini-(\d+)(?:\.(\d+))?/
        var major = 0
        var minor = 0
        if let match = lower.firstMatch(of: pattern) {
            major = Int(match.1) ?? 0
            minor = match.2.flatMap { Int($0) } ?? 0
        }

        let tierRank: Int
        if lower.contains("ultra") {
            tierRank = 4
        } else if lower.contains("pro") {
            tierRank = 3
        } else if lower.contains("flash-lite") || lower.contains("lite") {
            tierRank = 1
        } else if lower.contains("flash") {
            tierRank = 2
        } else {
            tierRank = 0
        }

        let stabilityRank: Int
        if lower.contains("exp") || lower.contains("preview") {
            stabilityRank = 0
        } else {
            stabilityRank = 1
        }

        return (major, minor, tierRank, stabilityRank)
    }
}
