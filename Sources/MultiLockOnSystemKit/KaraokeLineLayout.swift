import CoreGraphics
import Foundation

// MARK: - 19d-2 Values over the time of a line

/// A value that goes straight from point to point, and is constant before the first and after the last one. Times are milliseconds
/// from the start of the line.
///
/// 19i: a part can also start fast and settle, or the other way round, like `\t(t1,t2,accel,…)`.
struct KaraokeTrack: Equatable {
    struct Point: Equatable {
        var ms: Int
        var value: Double
        /// 19i: how the way to this point goes: 1 for straight, less for a fast start, more for a fast end.
        var accel = 1.0
    }

    /// One straight part that is not flat.
    struct Change: Equatable {
        var start: Int
        var end: Int
        var to: Double
        var accel = 1.0
    }

    /// In order of time.
    private(set) var points: [Point]

    init(_ points: [(ms: Int, value: Double)]) { self.points = points.map { Point(ms: $0.ms, value: $0.value) } }
    init(points: [Point]) { self.points = points }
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
        guard b.accel == 1 else { return a.value + (b.value - a.value) * pow(Double(ms - a.ms) / Double(b.ms - a.ms), b.accel) }
        return a.value + (b.value - a.value) * Double(ms - a.ms) / Double(b.ms - a.ms)
    }

    func map(_ change: (Double) -> Double) -> Self { Self(points: points.map { Point(ms: $0.ms, value: change($0.value), accel: $0.accel) }) }

    func merged(with other: Self, _ join: (Double, Double) -> Double) -> Self {
        var times = Set(points.map(\.ms)).union(other.points.map(\.ms)).sorted(), accels: [Int: Double] = [:]
        if isEased || other.isEased {
            for (from, to) in zip(times, times.dropFirst()) {
                if let accel = Self.accel([self, other], from: from, to: to) { accels[to] = accel } else { times += Self.stops(from: from, to: to) }
            }
            times.sort()
        }
        return Self(points: times.map { Point(ms: $0, value: join(value(at: $0), other.value(at: $0)), accel: accels[$0] ?? 1) })
    }

    /// What changes in a part of the line, cut to that part.
    func changes(in window: Range<Int>) -> [Change] {
        zip(points, points.dropFirst()).compactMap { a, b in
            let start = max(a.ms, window.lowerBound), end = min(b.ms, window.upperBound)
            // A piece of an eased part is short, so it is drawn straight.
            return a.value != b.value && start < end ? Change(start: start, end: end, to: value(at: end), accel: start == a.ms && end == b.ms ? b.accel : 1) : nil
        }
    }

    // MARK: 19i Easing

    var isEased: Bool { points.contains { $0.accel != 1 } }

    /// How several values together go from one of their points to the next one. Nil when they go different ways, so nothing but some
    /// straight pieces is close to it.
    static func accel(_ tracks: [Self], from: Int, to: Int) -> Double? {
        var shared: Double?
        for track in tracks {
            guard let next = track.points.firstIndex(where: { $0.ms > from }), next > 0 else { continue }
            let (a, b) = (track.points[next - 1], track.points[next])
            guard a.value != b.value else { continue }
            if b.accel != 1, a.ms != from || b.ms != to { return nil }
            if let shared, shared != b.accel { return nil }
            shared = b.accel
        }
        return shared ?? 1
    }

    /// Three moments between two others.
    static func stops(from: Int, to: Int) -> [Int] {
        Set((1...3).map { from + (to - from) * $0 / 40 * 10 }).filter { $0 > from && $0 < to }.sorted()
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
        /// 19i: the spaces between it and the piece before it. Empty in the middle of a word and at the start of a row.
        var space = ""
        /// 19j: which of the syllables it is of.
        var syllable = 0
        /// 19q: how far its letters reach from the middle toward a guide. Nil without letters, and when nobody asked.
        var inkReach: Double?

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
    /// Only a break added to fit the resting width needs the player's automatic wrapping.
    var hasSoftWrap = false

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
    ///   - hasInk: 19q: whether to measure what the letters paint.
    ///   - configs: 19j: one for each syllable, for a line that several vocalists share. Nil for one font.
    static func horizontal(
        _ syllables: [KaraokeTimedText], config: RenderedWidthMeasureConfig, alignment: Int, span: ClosedRange<Double>, y: Double, wraps: Bool = true,
        hasLetters: Bool = false, hasInk: Bool = false, configs: [RenderedWidthMeasureConfig]? = nil
    ) -> Self {
        // A line break inside a syllable divides it. Both parts are sung at the same time.
        var parts: [KaraokeTimedText] = [], hardBreaks: Set<Int> = [], owners: [Int] = []
        for (number, syllable) in syllables.enumerated() {
            for (place, text) in syllable.text.components(separatedBy: .newlines).enumerated() {
                if place > 0 { hardBreaks.insert(parts.count) }
                if place == 0 || !text.isEmpty {
                    parts.append(KaraokeTimedText(text: text, startCs: syllable.startCs, endCs: syllable.endCs))
                    owners.append(number)
                }
            }
        }
        func font(_ place: Int) -> RenderedWidthMeasureConfig { configs.map { $0[owners[place]] } ?? config }
        let sizes = configs == nil ? RenderedWidthMeasureEngine.measureSyllables(parts.map(\.text), config: config) : parts.indices.chunked { font($0) == font($1) }.flatMap { run in
            RenderedWidthMeasureEngine.measureSyllables(run.map { parts[$0].text }, config: font(run[0]))
        }
        let inks: [Double?] = !hasInk ? [] : configs == nil ? KaraokeOpticalHitbox.reaches(sizes, config: config) : parts.indices.chunked { font($0) == font($1) }.flatMap { run in
            KaraokeOpticalHitbox.reaches(run.map { sizes[$0] }, config: font(run[0]))
        }
        let reaches = KaraokeOpticalHitbox.leveled(inks, sizes)
        let rows = rows(of: sizes, hardBreaks: hardBreaks, width: wraps ? span.upperBound - span.lowerBound : nil)
        let heights = rows.map { row in (ascent: sizes[row].map(\.ascent).max() ?? 0, descent: sizes[row].map(\.descent).max() ?? 0) }
        let height = heights.reduce(0) { $0 + $1.ascent + $1.descent }
        var layout = Self(), top = alignment > 6 ? y : alignment > 3 ? y - height / 2 : y - height
        // A break at the end of the line has no row after it.
        layout.hasSoftWrap = rows.count > hardBreaks.count { $0 < parts.count } + 1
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
                        letters: hasLetters ? letters(of: size.text, length: size.glyphWidth, config: font(place)) : [],
                        space: place > start ? space(between: parts[place - 1].text, and: parts[place].text) : "", syllable: owners[place], inkReach: hasInk ? reaches[place] : nil
                    ))
                }
                x += size.glyphWidth + size.postspaceWidth
            }
            top += extent.ascent + extent.descent
        }
        return layout
    }

    /// A column that `\frz-90` turns: it starts at the top and its middle is at `x`.
    static func vertical(_ syllables: [KaraokeTimedText], config: RenderedWidthMeasureConfig, x: Double, top: Double, hasLetters: Bool = false, hasInk: Bool = false) -> Self {
        let sizes = RenderedWidthMeasureEngine.measureSyllables(syllables.map(\.text), config: config)
        let reaches = hasInk ? KaraokeOpticalHitbox.reaches(sizes, config: config, isVertical: true) : []
        var layout = Self(), y = top
        for (place, (syllable, size)) in zip(syllables, sizes).enumerated() {
            y += size.prespaceWidth
            if !size.text.isEmpty {
                layout.pieces.append(Piece(
                    text: size.text, startCs: syllable.startCs, endCs: syllable.endCs, center: CGPoint(x: x, y: y + size.glyphWidth / 2), length: size.glyphWidth,
                    letters: hasLetters ? letters(of: size.text, length: size.glyphWidth, config: config) : [],
                    space: place > 0 ? space(between: syllables[place - 1].text, and: syllable.text) : "", syllable: place, inkReach: hasInk ? reaches[place] : nil
                ))
            }
            y += size.glyphWidth + size.postspaceWidth
        }
        layout.box = CGRect(x: x - config.fontSize / 2, y: top, width: config.fontSize, height: y - top)
        layout.rows = [layout.box]
        return layout
    }

    private static func space(between last: String, and next: String) -> String {
        String(last.reversed().prefix(while: \.isWhitespace).reversed()) + String(next.prefix(while: \.isWhitespace))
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

extension Collection {
    /// Neighbors that belong together, as arrays.
    func chunked(by belongs: (Element, Element) -> Bool) -> [[Element]] {
        reduce(into: []) { groups, element in
            if let last = groups.last?.last, belongs(last, element) { groups[groups.count - 1].append(element) } else { groups.append([element]) }
        }
    }
}
