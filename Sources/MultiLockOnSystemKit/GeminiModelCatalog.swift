import Foundation

/// Gemini `thinking_level` parameter, from the least to the most thinking. Only Gemini Helium accepts `minimal`.
public enum GeminiThinkingLevel: String, CaseIterable, Identifiable, Codable, Sendable {
    case minimal
    case low
    case medium
    case high
    case xhigh

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .minimal: "Minimal"
        case .low: "Low"
        case .medium: "Medium"
        case .high: "High"
        case .xhigh: "XHigh"
        }
    }
}

/// Parsed Gemini model descriptor returned from Google's `/v1beta/models` API.
public struct GeminiModelDescriptor: Identifiable, Hashable, Codable, Sendable {
    public var id: String
    public var displayName: String
    public var pricingTier: HostedPricingTier { HostedModelDescriptor(id: id).pricingTier }
    public var tierBadgeTitle: String? { HostedModelDescriptor(id: id).tierBadgeTitle }
    public var freeTierSummary: String? { HostedModelDescriptor(id: id).freeTierSummary }

    public init(id: String, displayName: String? = nil) {
        self.id = id
        self.displayName = displayName ?? (id == GeminiModelCatalog.heliumModelID ? "Gemini Helium" : id)
    }
}

/// Paid API prices in US dollars and token limits of a hosted model.
public struct HostedModelSpec: Hashable, Sendable {
    public let inputPerMillion: Double
    public let outputPerMillion: Double
    public let contextTokens: Int
    public let maxOutputTokens: Int

    public func costUSD(inputTokens: Int, outputTokens: Int) -> Double {
        (Double(inputTokens) * inputPerMillion + Double(outputTokens) * outputPerMillion) / 1_000_000
    }
}

/// Manages curated Gemini API slugs, supported `thinking_level` options, and live
/// `/v1beta/models` response parsing & sorting (surfacing Gemini Helium and Gemini 4 first, excluding
/// deprecated `gemini-4-argon` and non-generateContent models).
public enum GeminiModelCatalog: Sendable {
    public static let modelsEndpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!

    public static let heliumModelID = "gemini-helium"

    /// The same numbers as `MODELS` in the worker's `gemini.py`.
    public static let heliumSpec = HostedModelSpec(
        inputPerMillion: 1.50, outputPerMillion: 7.50, contextTokens: 1_000_000, maxOutputTokens: 65_536
    )

    /// Settings saved before 19e name Gemini 4 Hydrogen, which Gemini Helium replaced. Every other name stays as it is.
    public static func canonicalModelID(_ id: String) -> String {
        let raw = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return raw == "gemini-4-hydrogen" || raw == "models/gemini-4-hydrogen" ? heliumModelID : id
    }

    /// Fast, 1M-context multimodal default for Stage 2 Vision OCR and Stage 2.5 Translation.
    public static let defaultVisionModelID = heliumModelID
    /// Free-tier default for Stage 3.5 Translation QA and Line Polish.
    public static let defaultQAModelID = defaultVisionModelID
    /// Optional Gemini Cloud STT slug for Stage 1.5.
    public static let defaultCloudSTTModelID = "gemini-transcribe-1"

    /// Deprecated model slugs excluded from curated defaults and live model lists.
    public static let deprecatedModelIDs: Set<String> = [
        "gemini-4-argon", "gemini-3.5-transcribe", "gemini-3.6-flash", "gemini-3.7-flash",
        "gemini-2.5-flash-image", "gemini-2.5-flash-native-audio-preview-12-2025",
    ]

    public static func isValidSlug(_ slug: String) -> Bool {
        slug.utf8.count <= 200 && slug.wholeMatch(of: /gemini-[A-Za-z0-9][A-Za-z0-9._-]*/) != nil
    }

    public static func isRetiring(_ id: String) -> Bool {
        let raw = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let slug = raw.hasPrefix("models/") ? String(raw.dropFirst(7)) : raw
        return slug.hasPrefix("gemini-2.0-") || slug.hasPrefix("gemini-1.5-")
            || deprecatedModelIDs.contains { slug == $0 || slug.hasPrefix($0 + "-") }
    }

    /// Curated Gemini API model defaults ordered by recommended role (Gemini Helium and Gemini 4 first,
    /// followed by low-cost / high-volume Gemini 3.x fallbacks).
    public static let fallbackModels: [String] = [
        heliumModelID,
        "gemini-4-neon",
        "gemini-4-carbon",
        "gemini-3.8-flash",
        "gemini-3.5-flash-lite",
    ]

    /// Supported `thinking_level` values for a Gemini model slug.
    /// `gemini-4-carbon` supports `low`, `medium`, `high`; `gemini-4-neon` also supports `xhigh`, and
    /// `gemini-helium` supports `xhigh` and `minimal`.
    public static func supportedThinkingLevels(for modelID: String) -> [GeminiThinkingLevel] {
        let lower = canonicalModelID(modelID).lowercased()
        if lower == heliumModelID || lower == "models/" + heliumModelID { return GeminiThinkingLevel.allCases }
        if lower.contains("carbon") {
            return [.low, .medium, .high]
        }
        return [.low, .medium, .high, .xhigh]
    }

    /// Clamps a selected `thinking_level` so switching to a model like `gemini-4-carbon`
    /// never leaves an unsupported level (`minimal` or `xhigh`) active.
    public static func clampedThinkingLevel(
        _ level: GeminiThinkingLevel,
        for modelID: String
    ) -> GeminiThinkingLevel {
        let supported = supportedThinkingLevels(for: modelID)
        if supported.contains(level) {
            return level
        }
        return (level == .minimal ? supported.first : supported.last) ?? .low
    }

    public static func makeListModelsRequest(apiKey: String, pageToken: String? = nil) -> URLRequest {
        var query = [URLQueryItem(name: "pageSize", value: "1000")]
        if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
        var request = URLRequest(url: modelsEndpoint.appending(queryItems: query), timeoutInterval: 8.0)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public static func fetchModels(apiKey: String) async throws -> [GeminiModelDescriptor] {
        struct Page: Decodable { let nextPageToken: String? }
        var token: String?
        var pages = Set<String>()
        var seen = Set<String>()
        var models: [GeminiModelDescriptor] = []
        for _ in 0..<8 {
            try Task.checkCancellation()
            let request = makeListModelsRequest(apiKey: apiKey, pageToken: token)
            let data = try await BoundedHTTP.data(for: request, limit: 2_097_152)
            for model in try parseAndSortModels(from: data) where seen.insert(model.id).inserted {
                models.append(model)
                if models.count == 500 { break }
            }
            guard models.count < 500,
                  let next = try JSONDecoder().decode(Page.self, from: data).nextPageToken,
                  !next.isEmpty, next.utf8.count <= 2048, pages.insert(next).inserted else { break }
            token = next
        }
        return sortedModels(models)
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
            let listed = item.name.hasPrefix("models/")
                ? String(item.name.dropFirst("models/".count))
                : item.name
            let slug = canonicalModelID(listed)
            let lower = slug.lowercased()
            guard isValidSlug(slug) else { continue }
            // Exclude deprecated slugs (e.g. gemini-4-argon) and non-vision utility models.
            if isRetiring(lower)
                || lower.contains("embedding")
                || lower.contains("aqa")
                || lower.contains("tts")
                || lower.contains("transcribe")
            {
                continue
            }
            guard seen.insert(slug).inserted else { continue }
            filtered.append(GeminiModelDescriptor(id: slug, displayName: slug == listed ? item.displayName.map { String($0.prefix(200)) } : nil))
            if filtered.count == 500 { break }
        }

        return sortedModels(filtered)
    }

    private static func sortedModels(_ filtered: [GeminiModelDescriptor]) -> [GeminiModelDescriptor] {
        filtered.sorted { lhs, rhs in
            let lKey = sortKey(for: lhs.id)
            let rKey = sortKey(for: rhs.id)
            if lKey != rKey { return lKey > rKey }
            return lhs.id < rhs.id
        }
    }

    /// Computes a deterministic descending version tuple `(major, minor, tierRank, stabilityRank)`
    /// sorting Gemini Helium, then Gemini 4 (`neon` > `carbon` > other Gemini 4) ahead of Gemini 3.x.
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
        if lower.contains("helium") {
            major = max(major, 4)  // The name has no version number.
            tierRank = 7
        } else if lower.contains("neon") {
            tierRank = 6
        } else if lower.contains("carbon") {
            tierRank = 5
        } else if lower.contains("ultra") {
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
