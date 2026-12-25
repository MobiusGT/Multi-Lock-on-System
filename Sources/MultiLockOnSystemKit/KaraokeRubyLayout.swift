import Foundation

// MARK: - 19j Furigana above its letters

/// Whether the reading of a syllable may stick out over the letters before it: the `!` and `<` of karaskel.
public enum KaraokeRubyFlow: String, CaseIterable, Codable, Sendable {
    /// Goes on from the reading before it, and only sticks out to the right.
    case joined
    /// `|!`: starts anew at its own letters.
    case breaks
    /// `|<`: starts anew, and may stick out on both sides.
    case spills

    public var mark: String {
        switch self {
        case .joined: ""
        case .breaks: "!"
        case .spills: "<"
        }
    }

    /// The mark of a reading, and the reading without it.
    static func split(_ furigana: String) -> (flow: Self, text: String) {
        switch furigana.first {
        case "!", "！": (.breaks, String(furigana.dropFirst()))
        case "<", "＜": (.spills, String(furigana.dropFirst()))
        default: (.joined, furigana)
        }
    }
}

/// Finds the places of letters and readings, so no reading touches another one. It counts as karaskel does, so a line that the app draws
/// looks like one of a template.
public enum KaraokeRubyLayout {
    /// The size of a reading, as a part of the size of its letters.
    public static let scale = 0.45

    /// One syllable with its letters and readings, all in pixels.
    public struct Cell: Equatable, Sendable {
        /// With the spaces around it.
        public var width: Double
        /// One for each part of the reading. Empty without one.
        public var ruby: [Double]
        public var flow: KaraokeRubyFlow

        public init(width: Double, ruby: [Double] = [], flow: KaraokeRubyFlow = .joined) { (self.width, self.ruby, self.flow) = (width, ruby, flow) }
    }

    public struct Place: Equatable, Sendable {
        /// Where the syllable starts.
        public var left: Double
        /// Where each part of its reading starts.
        public var ruby: [Double]
    }

    /// The places in a row that starts at 0, and how wide the row is.
    public static func places(_ cells: [Cell]) -> (places: [Place], width: Double) {
        struct Group {
            var cells: [Int] = []
            var width = 0.0, ruby = 0.0
            var spills = false
        }
        var groups: [Group] = [], group = Group(), hasRuby = false
        for (number, cell) in cells.enumerated() {
            if group.width > 0, cell.ruby.isEmpty || cell.flow != .joined || !hasRuby {
                groups.append(group)
                (group, hasRuby) = (Group(), false)
            }
            group.cells.append(number)
            group.width += cell.width
            group.ruby += cell.ruby.reduce(0, +)
            if !cell.ruby.isEmpty { (group.spills, hasRuby) = (group.spills || cell.flow == .spills, true) }
        }
        if !group.cells.isEmpty { groups.append(group) }
        var places = Array(repeating: Place(left: 0, ruby: []), count: cells.count), x = 0.0
        /// How far the last reading reaches over what comes next.
        var spill = 0.0
        for group in groups {
            var left = x
            if group.ruby == 0 {
                spill = max(0, spill - group.width)
            } else {
                left += spill
                let over = max(0, (group.ruby - group.width) / (group.spills ? 2 : 1))
                // At the start of a row there is nothing to stick out over, and room enough.
                if group.spills, left > 0 { left += max(0, over - free(before: left, groups: places, cells: cells)) }
                spill = over
            }
            x = left + group.width
            var letters = left, ruby = group.ruby < group.width || group.spills ? left + (group.width - group.ruby) / 2 : left
            for number in group.cells {
                places[number].left = letters
                letters += cells[number].width
                places[number].ruby = cells[number].ruby.map { width in
                    defer { ruby += width }
                    return ruby
                }
            }
        }
        return (places, max(x, x + spill))
    }

    /// The room between the end of the last reading and a place. All of the row when it has no reading yet.
    private static func free(before x: Double, groups places: [Place], cells: [Cell]) -> Double {
        let ends = zip(places, cells).flatMap { place, cell in zip(place.ruby, cell.ruby).map { $0 + $1 } }
        return ends.max().map { max(0, x - $0) } ?? x
    }
}

// MARK: - The style of a reading

extension KaraokeScriptStyle {
    /// A `-furigana` style for this one, at `KaraokeRubyLayout.scale`. A template uses it in place of the one that it would make itself.
    var ruby: Self {
        var copy = self
        copy.name += Self.furiganaSuffix
        for (column, usual) in [(2, 48.0), (16, 0.0), (17, 0.0)] {
            copy.fields[column] = ASSNumber.format((Double(fields[column]).flatMap { $0.isFinite ? $0 : nil } ?? usual) * KaraokeRubyLayout.scale, maxFractionDigits: 1)
        }
        return copy
    }
}

extension ImportedKaraokeBlock {
    /// Gives every style that a line with a reading has a `-furigana` style. One that is there already stays as it is.
    /// - Returns: The names of the new ones.
    @discardableResult public mutating func addFuriganaStyles() -> [String] {
        let known = styles.compactMap { KaraokeScriptStyle(line: $0) }, names = Set(known.map(\.name))
        let used = Set(lines.filter { line in line.event.text.contains { $0 == "|" || $0 == "｜" } }.map(\.event.style))
        let new = known.filter { used.contains($0.name) && !$0.name.hasSuffix(KaraokeScriptStyle.furiganaSuffix) }.map(\.ruby).filter { !names.contains($0.name) }
        styles += new.map(\.line)
        return new.map(\.name)
    }
}
