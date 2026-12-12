import Foundation

enum SubtitleTime {
    static let limit = 360_000_000
    static func clamp(_ ms: Int) -> Int { min(limit, max(-limit, ms)) }
    static func scale(_ value: Double) -> Double { value.isFinite ? min(2, max(0.5, value)) : 1 }

    static func parse(_ text: String, allowShort: Bool = false) -> Int? {
        guard text.utf8.count <= 32 else { return nil }
        let fields = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 3 || (allowShort && fields.count == 2),
              let hours = fields.count == 3 ? Int(fields[0]) : 0, (0...99).contains(hours),
              let minutes = Int(fields[fields.count - 2]), (0..<60).contains(minutes) else { return nil }
        let parts = fields[fields.count - 1].split(omittingEmptySubsequences: false) {
            $0 == "." || (allowShort && $0 == ",")
        }
        guard let first = parts.first, parts.count <= 2,
              let seconds = Int(first), (0..<60).contains(seconds) else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : "0"
        guard !fraction.isEmpty, fraction.utf8.allSatisfy({ (48...57).contains($0) }),
              let ms = Int((fraction + "000").prefix(3)) else { return nil }
        return ((hours * 60 + minutes) * 60 + seconds) * 1000 + ms
    }
}
