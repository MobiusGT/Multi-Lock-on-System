import CoreGraphics
import Foundation

// MARK: - 19d-3a Lyrics from finished effects

/// A lyric line that was read from the rows of an effect.
public struct ReconstructedKaraokeLine: Equatable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var style: String
    public var text: String
    /// Nil when the rows don't tell when each syllable is sung.
    public var karaoke: CueKaraoke?

    /// The source line that a template can be applied to.
    var event: KaraokeScriptEvent {
        let source = karaoke ?? CueKaraoke(syllables: [.init(text: text, durationCs: max(0, endMs - startMs) / 10)])
        return KaraokeScriptEvent(isComment: true, startMs: startMs, endMs: endMs, style: style, effect: "karaoke", text: source.sourceText)
    }
}

extension ImportedKaraokeBlock {
    /// Reads the lyrics of a song that has only its finished rows. Shapes, symbols and the readings above kanji are left out, and
    /// rows that show the same letters at the same place are one. The result needs a look, because an effect can hide a lot.
    /// - Parameter fonts: With the fonts of the song, the spaces between the words are where they were.
    public func reconstructEditableLyrics(fonts: [SubtitleFontFile] = []) -> [ReconstructedKaraokeLine] {
        KaraokeLyricReconstructor(self, fonts: fonts).lines
    }

    /// Makes the reconstructed lyrics the lines of the song, so a template can be applied to them. Does nothing when there are lines.
    /// - Returns: Whether the song has lines now.
    @discardableResult public mutating func adoptReconstructedLyrics(fonts: [SubtitleFontFile] = []) -> Bool {
        guard lines.isEmpty else { return true }
        lines = reconstructEditableLyrics(fonts: fonts).map { ImportedKaraokeLine(event: $0.event) }
        return !lines.isEmpty
    }
}

struct KaraokeLyricReconstructor {
    private(set) var lines: [ReconstructedKaraokeLine] = []

    private struct Span: Hashable {
        var start: Int
        var end: Int
        var length: Int { end - start }
    }

    /// Letters at one place, from all of the rows that show them.
    private struct Piece {
        var text: String
        var style: String
        /// Of the middle of the text
        var x: Double
        var y: Double
        var width: Double
        var size: Double
        var spaceWidth: Double
        var span: Span
        /// The times of the rows, and those that a `\t` in them names
        var spans: Set<Span>
        /// When it is sung, from the `\k` before it
        var sung: Span?
        var karaoke: CueKaraoke?

        var left: Double { x - width / 2 }
        var right: Double { x + width / 2 }
        /// How far away the same letters are still at the same place
        var reach: Double { min(0.3 * size, max(1, 0.45 * width)) }
    }

    private struct Line {
        var pieces: [Piece]
        var span: Span

        init(_ piece: Piece) { (pieces, span) = ([piece], piece.span) }
    }

    private static let gapMs = 60
    /// A line can begin this much before the one before it has gone.
    private static let fadeMs = 600

    init(_ block: ImportedKaraokeBlock, fonts: [SubtitleFontFile]) {
        let resolution = block.resolution, canvas = resolution.playRes
        let styles = Dictionary(block.styles.compactMap { KaraokeScriptStyle(line: $0) }.map { ($0.name, $0) }) { first, _ in first }
        var measurer = ScriptTextMeasurer(attached: AttachedFonts(fonts), playRes: canvas, layoutRes: resolution.layoutRes)

        let rows = block.effects.enumerated().sorted { ($0.element.startMs, $0.offset) < ($1.element.startMs, $1.offset) }.map(\.element)
        var found: [Piece] = []
        for row in rows where !row.isDrawing && row.endMs > row.startMs && !row.style.hasSuffix(KaraokeScriptStyle.furiganaSuffix) {
            let text = ASSTextLexer.visibleLines(row.text).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            // Fonts of symbols are used with plain letters too, but nobody can tell those from words.
            guard text.unicodeScalars.contains(where: { $0.properties.isAlphabetic || $0.properties.isIdeographic || $0.properties.numericType != nil })
            else { continue }
            if let piece = Self.piece(row, text: text, style: styles[row.style], canvas: canvas, measurer: &measurer) { found.append(piece) }
        }
        let heights = Self.heights(found), ends = Self.lineEnds(found, heights: heights)
        var pieces: [Piece] = [], recent: [String: [Int]] = [:]
        for (piece, height) in zip(found, heights) {
            // The same letters at the same place, without a pause in between
            if let known = recent[piece.text]?.last(where: { index in
                let other = pieces[index]
                guard abs(other.x - piece.x) <= piece.reach, abs(other.y - piece.y) <= 0.3 * piece.size, piece.span.start <= other.span.end + Self.gapMs
                else { return false }
                if let one = other.sung, let two = piece.sung, abs(one.start - two.start) > Self.gapMs { return false }
                // They can also be in the next line, which often begins like this one.
                return !ends[height].contains { end in
                    other.span.end <= end + 30 && other.span.start < end - 30 && piece.span.end > end + 30 && piece.span.start >= end - Self.fadeMs
                }
            }) {
                pieces[known].span.end = max(pieces[known].span.end, piece.span.end)
                pieces[known].spans.formUnion(piece.spans)
                if pieces[known].karaoke == nil { (pieces[known].karaoke, pieces[known].sung) = (piece.karaoke, piece.sung) }
            } else {
                recent[piece.text, default: []].append(pieces.count)
                pieces.append(piece)
            }
        }
        lines = Self.merged(Self.grouped(pieces)).map(Self.line).sorted { ($0.startMs, $0.endMs, $0.style) < ($1.startMs, $1.endMs, $1.style) }
    }

    // MARK: Rows

    private static func numbers(_ text: Substring) -> [Double] { text.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) } }

    private static func piece(
        _ row: KaraokeScriptEvent, text: String, style: KaraokeScriptStyle?, canvas: (x: Int, y: Int), measurer: inout ScriptTextMeasurer
    ) -> Piece? {
        var look = style?.text ?? .init(fontName: "Arial", fontSize: 48)
        func field(_ column: Int, _ usual: Double) -> Double { style.flatMap { Double($0.fields[column]) } ?? usual }
        var alignment = Int(field(18, 2)), place: CGPoint?, spans: Set<Span> = [Span(start: row.startMs, end: row.endMs)], hasKaraoke = false
        for segment in ASSTextLexer.segments(row.text) where segment.kind == .overrideBlock {
            for tag in CueKaraoke.tags(in: String(segment.text.dropFirst().dropLast())) {
                let name = tag.dropFirst().prefix { $0.isLetter }, value = tag.dropFirst(1 + name.count)
                let inside = value.hasPrefix("(") ? value.dropFirst().prefix { $0 != ")" } : value
                switch name {
                case "pos":
                    let numbers = numbers(inside)
                    if numbers.count == 2 { place = CGPoint(x: numbers[0], y: numbers[1]) }
                case "move":
                    // It comes from somewhere, or it leaves. The way that a line comes in ends at its place.
                    let numbers = numbers(inside)
                    if numbers.count >= 4 {
                        let leaves = numbers.count >= 6 && numbers[4] > 0 && Int(numbers[5]) >= row.endMs - row.startMs
                        place = leaves ? CGPoint(x: numbers[0], y: numbers[1]) : CGPoint(x: numbers[2], y: numbers[3])
                    }
                case "an": alignment = Int(value) ?? alignment
                case "fn": if !value.isEmpty { look.fontName = String(value) }
                case "fs": look.fontSize = Double(value) ?? look.fontSize
                case "t":
                    let numbers = numbers(inside.prefix { $0 != "\\" })
                    if numbers.count >= 2, numbers[1] >= numbers[0], numbers[1] > 0 {
                        spans.insert(Span(start: row.startMs + Int(min(numbers[0], 1e8)), end: row.startMs + Int(min(numbers[1], 1e8))))
                    }
                case "k", "K", "kf", "ko": hasKaraoke = true
                default: break
                }
            }
        }
        guard (1...9).contains(alignment) else { return nil }
        let extents = measurer.extents(of: text, style: look), column = (alignment - 1) % 3, line = (alignment - 1) / 3
        let point = place ?? CGPoint(
            x: column == 0 ? field(19, 0) : column == 1 ? Double(canvas.x) / 2 : Double(canvas.x) - field(20, 0),
            y: line == 0 ? Double(canvas.y) - field(21, 0) : line == 1 ? Double(canvas.y) / 2 : field(21, 0)
        )
        guard point.x.isFinite, point.y.isFinite else { return nil }
        let karaoke = hasKaraoke ? CueKaraoke(sourceText: row.text) : nil
        var sung: Span?
        if let karaoke, let place = karaoke.syllables.firstIndex(where: { !$0.text.isEmpty }), karaoke.syllables.dropFirst(place + 1).allSatisfy(\.text.isEmpty) {
            let start = row.startMs + karaoke.syllables[..<place].reduce(0) { $0 + $1.durationCs } * 10
            sung = Span(start: start, end: start + karaoke.syllables[place].durationCs * 10)
        }
        return Piece(
            text: text, style: row.style, x: point.x + extents.width * [0.5, 0, -0.5][column], y: point.y + extents.height * [-0.5, 0, 0.5][line],
            width: extents.width, size: max(1, extents.height), spaceWidth: measurer.extents(of: " ", style: look).width,
            span: Span(start: row.startMs, end: row.endMs), spans: spans, sung: sung, karaoke: karaoke
        )
    }

    // MARK: Lines

    /// Which rows are at the same height.
    private static func heights(_ rows: [Piece]) -> [Int] {
        var known: [Double] = []
        return rows.map { row in
            if let height = known.firstIndex(where: { abs($0 - row.y) <= 0.3 * row.size }) { return height }
            // Letters that jump around have no height.
            guard known.count < 64 else { return 0 }
            known.append(row.y)
            return known.count - 1
        }
    }

    /// For each height, the times when a whole line goes. While a line is sung, only the rows of one or two syllables end at a time.
    private static func lineEnds(_ rows: [Piece], heights: [Int]) -> [[Int]] {
        struct Place: Hashable {
            var text: String
            var x: Int
        }
        typealias Row = (place: Place, span: Span)
        var ends = [[Int]](repeating: [], count: (heights.max() ?? 0) + 1)
        for height in ends.indices {
            var own: [Row] = [], known: [Place: [Int]] = [:]
            for (row, other) in zip(rows, heights) where other == height {
                let place = Place(text: row.text, x: Int((row.x / row.reach).rounded()))
                own.append((place, row.span))
                known[place, default: []].append(row.span.end)
            }
            let byEnd = own.sorted { $0.span.end < $1.span.end }
            var next = 0, open: [Row] = [], place = 0
            while place < byEnd.count {
                let end = byEnd[place].span.end
                var gone: Set<Place> = []
                while place < byEnd.count, byEnd[place].span.end <= end + 30 {
                    gone.insert(byEnd[place].place)
                    place += 1
                }
                while next < own.count, own[next].span.start < end - 30 {
                    open.append(own[next])
                    next += 1
                }
                open.removeAll { $0.span.end <= end + 30 }
                guard gone.count >= 3 else { continue }
                // What stays, except for the rows of a line that has just begun
                var staying: Set<Place> = []
                for row in open where !gone.contains(row.place) {
                    let goesOn = known[row.place, default: []].contains { abs($0 - row.span.start) <= gapMs }
                    if goesOn || row.span.start < end - fadeMs { staying.insert(row.place) }
                }
                if staying.count * 10 <= gone.count { ends[height].append(end) }
            }
        }
        return ends
    }

    /// Puts pieces of the same height and time next to each other.
    private static func grouped(_ pieces: [Piece]) -> [Line] {
        var lines: [Line] = []
        for piece in pieces.sorted(by: { ($0.span.start, $0.x) < ($1.span.start, $1.x) }) {
            // Songs have only a few lines at one time, and they begin in this order.
            var best: (index: Int, score: Double)?
            for index in lines.indices.suffix(24) {
                let line = lines[index]
                guard abs(line.pieces[0].y - piece.y) <= 0.3 * piece.size,
                      !line.pieces.contains(where: { min($0.right, piece.right) - max($0.left, piece.left) > 0.35 * min($0.width, piece.width) }) else { continue }
                let shared = min(line.span.end, piece.span.end) - max(line.span.start, piece.span.start)
                let score = Double(shared) / Double(max(1, min(line.span.length, piece.span.length)))
                // Syllables that show only while they are sung follow each other from left to right.
                let follows = shared > -300 && line.pieces.allSatisfy { $0.x < piece.x } && piece.left - (line.pieces.map(\.right).max() ?? 0) < 3 * piece.size
                guard score >= 0.5 || follows else { continue }
                if best.map({ score > $0.score }) ?? true { best = (index, score) }
            }
            if let best {
                lines[best.index].pieces.append(piece)
                lines[best.index].span.start = min(lines[best.index].span.start, piece.span.start)
                lines[best.index].span.end = max(lines[best.index].span.end, piece.span.end)
            } else {
                lines.append(Line(piece))
            }
        }
        for index in lines.indices { lines[index].pieces.sort { $0.x < $1.x } }
        return lines
    }

    /// One line for a text that some rows show in smaller parts than others, such as its letters before it is sung and its syllables
    /// after that. The small parts take over the times and spaces of the large ones.
    private static func merged(_ lines: [Line]) -> [Line] {
        func letters(_ text: String) -> String { text.filter { !$0.isWhitespace } }
        /// The places of the small parts below each large one. Nil when they show another text.
        func parts(_ small: Line, of large: Line) -> [[Int]]? {
            var parts: [[Int]] = []
            for piece in large.pieces {
                let own = small.pieces.indices.filter { small.pieces[$0].x > piece.left && small.pieces[$0].x < piece.right }
                guard letters(own.map { small.pieces[$0].text }.joined()) == letters(piece.text) else { return nil }
                parts.append(own)
            }
            return parts
        }
        var kept: [Line] = []
        for line in lines.sorted(by: { $0.span.start < $1.span.start }) {
            var isMerged = false
            for index in kept.indices.suffix(24).reversed() {
                let other = kept[index], shared = min(other.span.end, line.span.end) - max(other.span.start, line.span.start)
                guard shared * 2 >= min(other.span.length, line.span.length), abs(other.pieces[0].y - line.pieces[0].y) <= 0.3 * line.pieces[0].size
                else { continue }
                var result: Line
                if let parts = parts(other, of: line) {
                    result = other
                    for (piece, own) in zip(line.pieces, parts) { add(piece, to: own, of: &result) }
                } else if let parts = parts(line, of: other) {
                    result = line
                    for (piece, own) in zip(other.pieces, parts) { add(piece, to: own, of: &result) }
                } else {
                    continue
                }
                result.span = Span(start: min(other.span.start, line.span.start), end: max(other.span.end, line.span.end))
                kept[index] = result
                isMerged = true
                break
            }
            if !isMerged { kept.append(line) }
        }
        return kept
    }

    private static func add(_ piece: Piece, to parts: [Int], of line: inout Line) {
        var rest = Substring(piece.text)
        for index in parts {
            line.pieces[index].span = Span(start: min(line.pieces[index].span.start, piece.span.start), end: max(line.pieces[index].span.end, piece.span.end))
            line.pieces[index].spans.formUnion(piece.spans)
            guard piece.text.contains(" ") else { continue }
            var count = line.pieces[index].text.count { !$0.isWhitespace }, text = ""
            while let letter = rest.first, count > 0 || letter.isWhitespace {
                if !letter.isWhitespace { count -= 1 }
                text.append(rest.removeFirst())
            }
            line.pieces[index].text = text
        }
    }

    private static func line(_ line: Line) -> ReconstructedKaraokeLine {
        var pieces = line.pieces
        for index in pieces.indices.dropLast() where pieces[index + 1].left - pieces[index].right > 0.5 * pieces[index].spaceWidth {
            if pieces[index].text.last?.isWhitespace != true { pieces[index].text += " " }
        }
        var result = ReconstructedKaraokeLine(
            startMs: line.span.start, endMs: line.span.end, style: pieces[0].style, text: pieces.map(\.text).joined().trimmingCharacters(in: .whitespaces)
        )
        if pieces.count == 1 {
            // A whole line can have its `\k` tags.
            if var karaoke = pieces[0].karaoke, karaoke.syllables.count(where: { $0.durationCs > 0 }) > 1, karaoke.text.trimmingCharacters(in: .whitespaces) == result.text {
                karaoke.leadTags = nil
                for index in karaoke.syllables.indices { karaoke.syllables[index].overrides = nil }
                result.karaoke = karaoke
            }
        } else if let syllables = syllables(pieces, in: line.span) {
            result.karaoke = syllables
            result.text = syllables.text
        }
        return result
    }

    // MARK: Syllables

    /// When each piece is sung. Its rows show it before, while and after that, so the right ones follow each other without a gap.
    private static func syllables(_ all: [Piece], in line: Span) -> CueKaraoke? {
        var pieces: [Piece] = []
        if all.allSatisfy({ $0.sung != nil }) {
            pieces = all.map { piece in
                var piece = piece
                piece.spans = piece.sung.map { [$0] } ?? []
                return piece
            }
        } else {
            // One that nothing happens to while others are sung belongs to its neighbor.
            let hasTimes = all.contains { $0.spans.count > 1 }
            var opening = ""
            for var piece in all {
                if hasTimes, piece.spans.count < 2 {
                    if pieces.isEmpty { opening += piece.text } else { pieces[pieces.count - 1].text += piece.text }
                    continue
                }
                piece.text = opening + piece.text
                opening = ""
                pieces.append(piece)
            }
        }
        var ways: [[(span: Span, cost: Int, from: Int)]] = []
        for (index, piece) in pieces.enumerated() {
            let hasOthers = piece.spans.count > 1
            let own = piece.spans.sorted { ($0.start, $0.end) < ($1.start, $1.end) }.suffix(64).map { span in
                var cost = 0
                if hasOthers, span == piece.span { cost += 300 }
                if hasOthers, span.start <= piece.span.start { cost += 100 }
                var from = 0
                if index > 0 {
                    let costs = ways[index - 1].map { last in
                        last.cost + min(500, abs(span.start - last.span.end)) + (span.start < last.span.start - 10 ? 10_000 : 0)
                            // Letters of one syllable
                            - (span == last.span ? min(400, abs(span.start - last.span.end)) : 0)
                    }
                    from = costs.indices.min { costs[$0] < costs[$1] } ?? 0
                    cost += costs[from]
                }
                return (span: span, cost: cost, from: from)
            }
            ways.append(own)
        }
        guard let last = ways.last, var choice = last.indices.min(by: { last[$0].cost < last[$1].cost }) else { return nil }
        var spans: [Span] = []
        for way in ways.reversed() {
            spans.append(way[choice].span)
            choice = way[choice].from
        }
        spans.reverse()
        // All at one time is the time of the line, and going back is no singing.
        guard Set(spans.map(\.start)).count > 1, zip(spans, spans.dropFirst()).allSatisfy({ $0.start <= $1.start + 10 }) else { return nil }

        var parts: [(text: String, start: Int, end: Int)] = []
        for (piece, span) in zip(pieces, spans) {
            if let last = parts.last, abs(last.start - span.start) <= 10 {
                parts[parts.count - 1].text += piece.text
                parts[parts.count - 1].end = max(last.end, span.end)
            } else {
                parts.append((piece.text, span.start, span.end))
            }
        }
        let starts = parts.map { min(line.end, max(line.start, $0.start)) }
        let ends = starts.dropFirst() + [min(line.end, max(starts[starts.count - 1], parts[parts.count - 1].end))]
        let syllables = zip(parts, zip(starts, ends)).map { part, time in
            CueKaraoke.Syllable(text: part.text, durationCs: time.1 / 10 - time.0 / 10)
        }
        return CueKaraoke(leadCs: starts[0] / 10 - line.start / 10, syllables: syllables)
    }
}
