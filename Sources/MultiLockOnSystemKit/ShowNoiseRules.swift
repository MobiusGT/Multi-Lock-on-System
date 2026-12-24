import Foundation

/// 19e-2: on-screen text that a person marked as noise, such as a channel logo. Later episodes of the show ignore it.
public struct ShowNoiseRule: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    /// As OCR read it. `key` is what two readings are compared by.
    public var text: String
    /// Text at the other edge of the picture is another text.
    public var zone: ZoneKind
    public var savedAt: Date

    public init(id: UUID = UUID(), text: String, zone: ZoneKind, savedAt: Date = .now) {
        self.id = id
        self.text = Self.oneLine(text)
        self.zone = zone
        self.savedAt = savedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        text = Self.oneLine(try c.decode(String.self, forKey: .text))
        zone = try c.decodeIfPresent(ZoneKind.self, forKey: .zone) ?? .bottom
        savedAt = try c.decodeIfPresent(Date.self, forKey: .savedAt) ?? .distantPast
    }

    public var key: String { Self.key(of: text) }

    /// The text without case, width, spaces and punctuation, which OCR reads differently from one episode to the next. Empty
    /// for symbols alone: they would match every other line of symbols.
    public static func key(of text: String) -> String {
        CueClusterer.normalizeForComparison(text.precomposedStringWithCompatibilityMapping)
            .filter { ($0.isLetter || $0.isNumber) && !$0.isWhitespace }
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}

/// The noise of a show. Each text is there once per zone.
public struct ShowNoiseRules: Codable, Equatable, Sendable {
    public private(set) var rules: [ShowNoiseRule]

    public static let empty = ShowNoiseRules()
    public var isEmpty: Bool { rules.isEmpty }

    public init(_ rules: [ShowNoiseRule] = []) {
        self.rules = []
        for rule in rules { add(rule) }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decodeIfPresent([ShowNoiseRule].self, forKey: .rules) ?? [])
    }

    /// Only the whole text counts, so a line of dialogue that mentions a logo stays.
    public func match(_ text: String, zone: ZoneKind) -> ShowNoiseRule? {
        let key = ShowNoiseRule.key(of: text)
        return key.isEmpty ? nil : rules.first { $0.zone == zone && $0.key == key }
    }

    /// False when the text is already there or has nothing to compare.
    @discardableResult
    public mutating func add(_ rule: ShowNoiseRule) -> Bool {
        guard !rule.key.isEmpty, match(rule.text, zone: rule.zone) == nil, !rules.contains(where: { $0.id == rule.id }) else {
            return false
        }
        rules.append(rule)
        return true
    }

    /// Refused when the new text is empty or belongs to another rule.
    @discardableResult
    public mutating func update(_ rule: ShowNoiseRule) -> Bool {
        guard let place = rules.firstIndex(where: { $0.id == rule.id }), !rule.key.isEmpty,
              match(rule.text, zone: rule.zone).map({ $0.id == rule.id }) ?? true else { return false }
        rules[place] = rule
        return true
    }

    public mutating func remove(_ id: UUID) { rules.removeAll { $0.id == id } }

    /// Season Carryover keeps local rules and adds the ones they lack.
    public func mergingCarryover(from other: ShowNoiseRules) -> ShowNoiseRules {
        var merged = self
        for rule in other.rules { merged.add(rule) }
        return merged
    }
}
