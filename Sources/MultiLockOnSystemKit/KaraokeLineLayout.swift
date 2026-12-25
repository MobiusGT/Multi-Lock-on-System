import CoreGraphics
import Foundation

// MARK: - 19d-2 Values over the time of a line

/// A value that goes straight from point to point, and is constant before the first and after the last one. Times are milliseconds
/// from the start of the line.
struct KaraokeTrack: Equatable {
    struct Point: Equatable {
        var ms: Int
        var value: Double
    }

    /// One straight part that is not flat.
    struct Change: Equatable {
        var start: Int
        var end: Int
        var to: Double
    }

    /// In order of time.
    private(set) var points: [Point]

    init(_ points: [(ms: Int, value: Double)]) { self.points = points.map { Point(ms: $0.ms, value: $0.value) } }
    static func constant(_ value: Double) -> Self { Self([(0, value)]) }

    /// 19g: jumps from value to value. A jump takes a hundredth of a second, which no video shows.
    static func steps(from first: Double, _ jumps: [(ms: Int, value: Double)]) -> Self {
        var points: [(ms: Int, value: Double)] = [(0, first)]
        for jump in jumps {
            let last = points[points.count - 1]
            if jump.ms - 10 > last.ms { points.append((jump.ms - 10, last.value)) }
            if jump.ms > last.ms { points.append(jump) } else { points[points.count - 1].value = jump.value }
        }
        return Self(points)
    }

    var peak: Double { points.map(\.value).max() ?? 0 }
    var floor: Double { points.map(\.value).min() ?? 0 }

    func value(at ms: Int) -> Double {
        guard let next = points.firstIndex(where: { $0.ms > ms }) else { return points.last?.value ?? 0 }
        guard next > 0 else { return points[0].value }
        let (a, b) = (points[next - 1], points[next])
        return a.value + (b.value - a.value) * Double(ms - a.ms) / Double(b.ms - a.ms)
    }

    func map(_ change: (Double) -> Double) -> Self { Self(points.map { ($0.ms, change($0.value)) }) }

    func merged(with other: Self, _ join: (Double, Double) -> Double) -> Self {
        let times = Set(points.map(\.ms)).union(other.points.map(\.ms)).sorted()
        return Self(times.map { ($0, join(value(at: $0), other.value(at: $0))) })
    }

    /// What changes in a part of the line, cut to that part.
    func changes(in window: Range<Int>) -> [Change] {
        zip(points, points.dropFirst()).compactMap { a, b in
            let start = max(a.ms, window.lowerBound), end = min(b.ms, window.upperBound)
            return a.value != b.value && start < end ? Change(start: start, end: end, to: value(at: end)) : nil
        }
    }
}

// MARK: - Times and places

/// A syllable with its times in hundredths of a second from the start of the line. Every event and every tag of a line comes from
/// these numbers, so one event ends exactly where the next one starts.
struct KaraokeTimedText: Equatable {
    var text: String
    var startCs: Int
    var endCs: Int

    /// Nothing goes on after the end of the line.
    static func timeline(_ syllables: [(text: String, durationCs: Int)], leadCs: Int, totalCs: Int) -> [Self] {
        var time = min(max(0, leadCs), totalCs)
        return syllables.map { syllable in
            let start = time
            time = min(totalCs, time + max(0, syllable.durationCs))
            return Self(text: syllable.text, startCs: start, endCs: time)
        }
    }
}

/// Where libass puts the syllables of a line, so each of them can be drawn alone at the same place.
struct KaraokeLineLayout: Equatable {
    struct Piece: Equatable {
        /// Without the spaces around it.
        var text: String
        var startCs: Int
        var endCs: Int
        var center: CGPoint
        /// Along the direction of reading.
        var length: Double
        /// 19g: where each letter ends, from the start of the piece. Empty when nobody asked, and all are then as wide as each other.
        var letters: [Double] = []

        func edges(isVertical: Bool) -> [Double] {
            let start = (isVertical ? center.y : center.x) - length / 2, count = text.count
            return letters.count == count ? letters.map { start + $0 } : (1...max(1, count)).map { start + length * Double($0) / Double(max(1, count)) }
        }
    }

    var pieces: [Piece] = []
    /// Around the text of the whole line.
    var box: CGRect = .null
    /// 19g: around each row of it, from the top.
    var rows: [CGRect] = []

    private static func letters(of text: String, length: Double, config: RenderedWidthMeasureConfig) -> [Double] {
        var end = 0.0
        let ends = RenderedWidthMeasureEngine.measureSyllables(text.map(String.init), config: config).map { letter in
            end += letter.advance
            return end
        }
        return end > 0 ? ends.map { $0 / end * length } : []
    }

    /// - Parameters:
    ///   - alignment: As on a number pad, like `\an`.
    ///   - span: What the margins leave.
    ///   - y: The edge or middle that the alignment names.
    ///   - wraps: Whether a line that is too long goes on in another row, as with `WrapStyle: 0`.
    ///   - hasLetters: 19g: whether to measure single letters too.
    static func horizontal(
        _ syllables: [KaraokeTimedText], config: RenderedWidthMeasureConfig, alignment: Int, span: ClosedRange<Double>, y: Double, wraps: Bool = true,
        hasLetters: Bool = false
    ) -> Self {
        // A line break inside a syllable divides it. Both parts are sung at the same time.
        var parts: [KaraokeTimedText] = [], hardBreaks: Set<Int> = []
        for syllable in syllables {
            for (place, text) in syllable.text.components(separatedBy: .newlines).enumerated() {
                if place > 0 { hardBreaks.insert(parts.count) }
                if place == 0 || !text.isEmpty { parts.append(KaraokeTimedText(text: text, startCs: syllable.startCs, endCs: syllable.endCs)) }
            }
        }
        let sizes = RenderedWidthMeasureEngine.measureSyllables(parts.map(\.text), config: config)
        let rows = rows(of: sizes, hardBreaks: hardBreaks, width: wraps ? span.upperBound - span.lowerBound : nil)
        let heights = rows.map { row in (ascent: sizes[row].map(\.ascent).max() ?? 0, descent: sizes[row].map(\.descent).max() ?? 0) }
        let height = heights.reduce(0) { $0 + $1.ascent + $1.descent }
        var layout = Self(), top = alignment > 6 ? y : alignment > 3 ? y - height / 2 : y - height
        for (row, extent) in zip(rows, heights) {
            // The spaces at both ends of a row take no room.
            let width = width(of: row, sizes)
            var x = switch alignment % 3 {
            case 1: span.lowerBound
            case 2: (span.lowerBound + span.upperBound - width) / 2
            default: span.upperBound - width
            }
            layout.rows.append(CGRect(x: x, y: top, width: width, height: extent.ascent + extent.descent))
            layout.box = layout.box.union(layout.rows[layout.rows.count - 1])
            let start = letters(in: row, sizes).lowerBound
            for place in start..<row.upperBound {
                let size = sizes[place]
                if place > start { x += size.prespaceWidth }
                if !size.text.isEmpty {
                    layout.pieces.append(Piece(
                        text: size.text, startCs: parts[place].startCs, endCs: parts[place].endCs,
                        center: CGPoint(x: x + size.glyphWidth / 2, y: top + extent.ascent + (size.descent - size.ascent) / 2), length: size.glyphWidth,
                        letters: hasLetters ? letters(of: size.text, length: size.glyphWidth, config: config) : []
                    ))
                }
                x += size.glyphWidth + size.postspaceWidth
            }
            top += extent.ascent + extent.descent
        }
        return layout
    }

    /// A column that `\frz-90` turns: it starts at the top and its middle is at `x`.
    static func vertical(_ syllables: [KaraokeTimedText], config: RenderedWidthMeasureConfig, x: Double, top: Double, hasLetters: Bool = false) -> Self {
        let sizes = RenderedWidthMeasureEngine.measureSyllables(syllables.map(\.text), config: config)
        var layout = Self(), y = top
        for (syllable, size) in zip(syllables, sizes) {
            y += size.prespaceWidth
            if !size.text.isEmpty {
                layout.pieces.append(Piece(
                    text: size.text, startCs: syllable.startCs, endCs: syllable.endCs, center: CGPoint(x: x, y: y + size.glyphWidth / 2), length: size.glyphWidth,
                    letters: hasLetters ? letters(of: size.text, length: size.glyphWidth, config: config) : []
                ))
            }
            y += size.glyphWidth + size.postspaceWidth
        }
        layout.box = CGRect(x: x - config.fontSize / 2, y: top, width: config.fontSize, height: y - top)
        layout.rows = [layout.box]
        return layout
    }

    /// From the first syllable of a row with letters to the last one.
    private static func letters(in row: Range<Int>, _ sizes: [RenderedSyllableMeasurement]) -> Range<Int> {
        guard let first = row.first(where: { !sizes[$0].text.isEmpty }), let last = row.last(where: { !sizes[$0].text.isEmpty }) else { return row.upperBound..<row.upperBound }
        return first..<(last + 1)
    }

    private static func width(of row: Range<Int>, _ sizes: [RenderedSyllableMeasurement]) -> Double {
        let sung = letters(in: row, sizes)
        guard let first = sung.first, let last = sung.last else { return 0 }
        return max(0, sizes[sung].reduce(0) { $0 + $1.advance } - sizes[first].prespaceWidth - sizes[last].postspaceWidth)
    }

    /// Fills the rows from the top and then evens them out, as libass does. Only a space can end a row.
    private static func rows(of sizes: [RenderedSyllableMeasurement], hardBreaks: Set<Int>, width: Double?) -> [Range<Int>] {
        guard !sizes.isEmpty else { return [] }
        var rows: [(range: Range<Int>, isSoft: Bool)] = [], start = 0
        func canBreak(before place: Int) -> Bool { sizes[place - 1].postspaceWidth > 0 || sizes[place].prespaceWidth > 0 }
        for place in sizes.indices.dropFirst() where hardBreaks.contains(place) {
            rows.append((start..<place, false))
            start = place
        }
        rows.append((start..<sizes.count, false))
        guard let width else { return rows.map(\.range) }
        var filled: [(range: Range<Int>, isSoft: Bool)] = []
        for row in rows {
            var start = row.range.lowerBound, space: Int?
            for place in row.range.dropFirst() {
                if canBreak(before: place) { space = place }
                if let cut = space, self.width(of: start..<(place + 1), sizes) > width {
                    filled.append((start..<cut, true))
                    (start, space) = (cut, nil)
                }
            }
            filled.append((start..<row.range.upperBound, false))
        }
        // The last word of a row goes down while that makes the two rows more alike.
        var isDone = false
        while !isDone {
            isDone = true
            for row in filled.indices.dropLast() where filled[row].isSoft {
                let (upper, lower) = (filled[row].range, filled[row + 1].range)
                guard let word = upper.dropFirst().last(where: { canBreak(before: $0) }) else { continue }
                func difference(_ cut: Int) -> Double { abs(self.width(of: upper.lowerBound..<cut, sizes) - self.width(of: cut..<lower.upperBound, sizes)) }
                guard difference(word) < difference(upper.upperBound) else { continue }
                (filled[row].range, filled[row + 1].range, isDone) = (upper.lowerBound..<word, word..<lower.upperBound, false)
            }
        }
        return filled.map(\.range)
    }
}
