import CoreGraphics
import Foundation

// MARK: - 19j Where a song is in the picture

/// How far a song is from the place that its styles give it, in pixels of the script.
public struct KaraokeBlockPlacement: Codable, Equatable, Hashable, Sendable {
    public static let none = Self()
    /// More room between two rows, or less.
    public static let laneSpacingRange = -40.0...200.0

    public var x: Double
    public var y: Double
    /// Between the rows of vocalists and those of a choreography in two rows.
    public var laneSpacing: Double

    public init(x: Double = 0, y: Double = 0, laneSpacing: Double = 0) {
        func whole(_ value: Double) -> Double { value.isFinite ? min(max(value, -8_192), 8_192).rounded() + 0 : 0 }
        (self.x, self.y) = (whole(x), whole(y))
        self.laneSpacing = min(max(whole(laneSpacing), Self.laneSpacingRange.lowerBound), Self.laneSpacingRange.upperBound)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) -> Double { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? 0 }
        self.init(x: number(.x), y: number(.y), laneSpacing: number(.laneSpacing))
    }

    /// Not farther than one picture away in any direction.
    func confined(to canvas: CGSize) -> Self {
        Self(x: min(max(x, -canvas.width), canvas.width), y: min(max(y, -canvas.height), canvas.height), laneSpacing: laneSpacing)
    }
}

/// Moves finished rows of an effect. All that a row says about places moves: `\pos`, `\move`, `\org` and `\clip`, also inside of a `\t`.
struct KaraokeRowMover {
    let dx: Double
    let dy: Double
    private let canvas: CGSize
    private let styles: [String: KaraokeScriptStyle]

    init(dx: Double, dy: Double, styles: [String], canvas: CGSize) {
        (self.dx, self.dy, self.canvas) = (dx, dy, canvas)
        self.styles = Dictionary(styles.compactMap { KaraokeScriptStyle(line: $0) }.map { ($0.name, $0) }) { first, _ in first }
    }

    func moved(_ rows: [KaraokeScriptEvent]) -> [KaraokeScriptEvent] {
        guard dx != 0 || dy != 0 else { return rows }
        return rows.map { row in
            var row = row
            row.text = moved(row)
            return row
        }
    }

    private static let names = ["\\pos(", "\\move(", "\\org(", "\\clip(", "\\iclip("].map { Array($0.utf8) }

    private func moved(_ row: KaraokeScriptEvent) -> String {
        // Bytes, because an effect can have tens of thousands of rows.
        let bytes = Array(row.text.utf8)
        var result: [UInt8] = [], place = 0, hasPlace = false
        result.reserveCapacity(bytes.count + 16)
        while place < bytes.count {
            guard bytes[place] == UInt8(ascii: "\\"), let name = Self.names.first(where: { bytes[place...].starts(with: $0) }), let end = bytes[place...].firstIndex(of: UInt8(ascii: ")")) else {
                result.append(bytes[place])
                place += 1
                continue
            }
            let inside = String(decoding: bytes[(place + name.count)..<end], as: UTF8.self), kind = Self.names.firstIndex(of: name) ?? 0
            if kind < 2 { hasPlace = true }
            result += name + Array((kind < 3 ? point(inside, count: kind == 1 ? 4 : 2) : clip(inside)).utf8)
            place = end
        }
        let text = String(decoding: result, as: UTF8.self)
        return hasPlace ? text : "{\\pos(\(anchor(of: row)))}" + text
    }

    private func format(_ value: Double) -> String { ASSNumber.format(value, maxFractionDigits: 3) }

    /// The first numbers of a list are places, and the rest are times.
    private func point(_ inside: String, count: Int) -> String {
        let parts = inside.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= count, parts.prefix(count).allSatisfy({ Double($0) != nil }) else { return inside }
        return parts.enumerated().map { number, part in number < count ? format((Double(part) ?? 0) + (number.isMultiple(of: 2) ? dx : dy)) : part }.joined(separator: ",")
    }

    private func clip(_ inside: String) -> String {
        let parts = inside.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        if parts.count == 4 { return point(inside, count: 4) }
        // `\clip(m 0 0 l …)`, or `\clip(4,m 0 0 …)` with places in eighths of a pixel.
        guard let drawing = parts.last, parts.count <= 2 else { return inside }
        let scale = parts.count == 2 ? pow(2, Double(min(max(Int(parts[0]) ?? 1, 1), 12) - 1)) : 1
        var number = 0
        let moved = drawing.split(separator: " ").map { word in
            guard let value = Double(word) else { return String(word) }
            defer { number += 1 }
            return format(value + (number.isMultiple(of: 2) ? dx : dy) * scale)
        }.joined(separator: " ")
        return (parts.count == 2 ? "\(parts[0])," : "") + moved
    }

    /// Where a row without a place of its own belongs now.
    private func anchor(of row: KaraokeScriptEvent) -> String {
        guard let style = styles[row.style] ?? styles["Default"] else { return "\(format(canvas.width / 2 + dx)),\(format(canvas.height + dy))" }
        var line = KaraokeStyledLine(style: style, leadTags: String(row.text.prefix { $0 != "}" }) + "}", canvas: canvas)
        func margin(_ text: String, _ usual: Double) -> Double { Double(text).flatMap { $0 > 0 ? $0 : nil } ?? usual }
        line.margins = (margin(row.marginL, line.margins.left), margin(row.marginR, line.margins.right), margin(row.marginV, line.margins.vertical))
        return "\(format(line.room.point.x + dx)),\(format(line.room.point.y + dy))"
    }
}
