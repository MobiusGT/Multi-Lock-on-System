import CoreGraphics
import Foundation

// MARK: - 19j A picture of several colors

/// A drawing in up to twelve colors for `\p1`, which knows only one color for each event. Its layers lie on top of each other, the
/// first one at the bottom, and all of them have the same box, so a player puts them down at the same place.
///
/// An icon is always within its limits: what comes from a file is cut down to them. Bouncing guides, particles and the shapes behind
/// syllables can show one in place of a shape of the app.
public struct CompositeVectorIcon: Codable, Equatable, Hashable, Sendable {
    public static let maxLayers = 12
    /// Of all layers together. A curve has three.
    public static let maxVertices = 400
    /// The box around the point 0, 0, in units of a drawing. That is ten times the box of a `KaraokeParticleShape`, because the points
    /// of a drawing are whole numbers.
    public static let side = 200
    static let sizeFactor = Double(side) / 20
    /// 19q: letters of the name of a part.
    static let maxPartLabel = 40

    /// One color of an icon.
    public struct Layer: Codable, Equatable, Hashable, Sendable {
        /// `m`, `l` and `b` with whole numbers around the point 0, 0.
        public private(set) var drawing: String
        /// `#RRGGBB`. Empty follows the color that the line has at this place.
        public var colorHex: String
        public var opacity: Double
        /// 19q: what this layer is of the picture, such as `Top Dome`. Layers of one part share a color. Nil for a picture that someone
        /// imported, and for everything that was saved before.
        public private(set) var partLabel: String?

        /// Nil for a drawing without an area.
        public init?(drawing: String, colorHex: String, opacity: Double = 1, partLabel: String? = nil) {
            self.init(VectorOutline(drawing: drawing), colorHex: colorHex, opacity: opacity, partLabel: partLabel)
        }

        init?(_ outline: VectorOutline, colorHex: String, opacity: Double, partLabel: String? = nil) {
            let outline = outline.rounded(within: CompositeVectorIcon.side / 2)
            guard !outline.contours.isEmpty else { return nil }
            drawing = outline.drawing
            self.colorHex = ASSExporter.assColorCode(fromHex: colorHex) == nil ? "" : "#" + colorHex.filter(\.isHexDigit).uppercased()
            self.opacity = opacity.isFinite ? min(max(opacity, 0.05), 1) : 1
            let label = KaraokeGATXCodec.cleaned(partLabel ?? "", CompositeVectorIcon.maxPartLabel)
            self.partLabel = label.isEmpty ? nil : label
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard let layer = Self(
                drawing: try c.decode(String.self, forKey: .drawing), colorHex: (try? c.decodeIfPresent(String.self, forKey: .colorHex)) ?? "",
                opacity: (try? c.decodeIfPresent(Double.self, forKey: .opacity)) ?? 1, partLabel: try? c.decodeIfPresent(String.self, forKey: .partLabel)
            ) else { throw DecodingError.dataCorruptedError(forKey: .drawing, in: c, debugDescription: "This drawing has no area.") }
            self = layer
        }

        var outline: VectorOutline { VectorOutline(drawing: drawing) }
        public var vertexCount: Int { outline.vertexCount }
        /// For a view: around the point 0, 0, with the vertical axis pointing down.
        public var path: CGPath { outline.path }
    }

    public var name: String
    public private(set) var layers: [Layer]

    public var vertexCount: Int { layers.reduce(0) { $0 + $1.vertexCount } }
    /// 19l: how much a player has to draw for one of it.
    public var weight: KaraokeComplexity { vertexCount <= 120 ? .light : vertexCount <= 260 ? .medium : .heavy }
    /// The colors that it has of its own.
    public var colors: [String] { layers.map(\.colorHex).filter { !$0.isEmpty }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }

    /// Takes as many layers and vertices as the limits allow, from the bottom up. Nil when nothing is left to draw.
    public init?(name: String, layers: [Layer]) {
        var room = Self.maxVertices, kept: [Layer] = []
        for layer in layers.prefix(Self.maxLayers) {
            let outline = layer.outline.first(vertices: room)
            guard let cut = Layer(outline, colorHex: layer.colorHex, opacity: layer.opacity, partLabel: layer.partLabel) else { continue }
            room -= cut.vertexCount
            kept.append(cut)
        }
        guard !kept.isEmpty else { return nil }
        (self.name, self.layers) = (String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80)), kept)
    }

    /// Also for a file that someone edited: a layer that can't be read is left out, and the limits hold.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let layers = try c.decode([Readable].self, forKey: .layers).compactMap(\.layer)
        guard let icon = Self(name: (try? c.decodeIfPresent(String.self, forKey: .name)) ?? "", layers: layers) else {
            throw DecodingError.dataCorruptedError(forKey: .layers, in: c, debugDescription: "This icon has no layers.")
        }
        self = icon
    }

    private struct Readable: Decodable {
        var layer: Layer?
        init(from decoder: Decoder) { layer = try? Layer(from: decoder) }
    }

    /// The same icon with another color in a layer. Empty lets it follow the line.
    public mutating func setColor(_ hex: String, ofLayer place: Int) {
        guard layers.indices.contains(place), hex.isEmpty || ASSExporter.assColorCode(fromHex: hex) != nil else { return }
        layers[place].colorHex = hex.isEmpty ? "" : "#" + hex.filter(\.isHexDigit).uppercased()
    }

    // MARK: 19q Parts

    /// Layers that change their color together.
    public struct Part: Identifiable, Equatable, Sendable {
        public var label: String
        /// Of its lowest layer. Empty follows the line.
        public var colorHex: String
        public var id: String { label }
    }

    /// The name of a layer. One without a label is counted, so an imported picture has parts too.
    public func partLabel(ofLayer place: Int) -> String { (layers.indices.contains(place) ? layers[place].partLabel : nil) ?? "Layer \(place + 1)" }

    /// Each part once, from the bottom up.
    public var parts: [Part] {
        layers.indices.reduce(into: []) { parts, place in
            let label = partLabel(ofLayer: place)
            if !parts.contains(where: { $0.label == label }) { parts.append(Part(label: label, colorHex: layers[place].colorHex)) }
        }
    }

    /// The same icon with other colors for some of its parts. A layer that can be seen through stays that way, and a color that can be
    /// seen through makes it more so. A name that the icon does not have changes nothing.
    public func painted(_ colors: [String: ASSColor]) -> Self {
        guard !colors.isEmpty else { return self }
        var icon = self
        for place in layers.indices {
            guard let color = colors[partLabel(ofLayer: place)] else { continue }
            icon.layers[place].colorHex = CharacterDialogueStyleOverride.hexString(from: ASSColor(red: color.red, green: color.green, blue: color.blue)).uppercased()
            icon.layers[place].opacity *= 1 - Double(color.alpha) / 255
        }
        return icon
    }

    // MARK: For `\p1`

    /// One event of the icon.
    struct Ink: Equatable {
        /// A color of `.ass`. Nil for a layer that follows the line.
        var color: String?
        var opacity: Double
        /// From the corner 0, 0. Both corners of the box are marked with a point, because a player measures each drawing alone and would
        /// put a small layer somewhere else than a large one.
        var drawing: String
    }

    /// - Parameter limit: How many layers a line has room for.
    func inks(limit: Int = maxLayers) -> [Ink] {
        let half = Double(Self.side / 2)
        return layers.prefix(max(1, limit)).map { layer in
            let shifted = layer.outline.map { CGPoint(x: $0.x + half, y: $0.y + half) }
            return Ink(
                color: ASSExporter.assColorCode(fromHex: layer.colorHex), opacity: layer.opacity,
                drawing: "m 0 0 l 0 0 m \(Self.side) \(Self.side) l \(Self.side) \(Self.side) \(shifted.drawing)"
            )
        }
    }
}

extension CompositeVectorIcon.Ink {
    /// `\1a` for how much of it can be seen, from 0 to 1.
    func alpha(_ part: Double = 1) -> String { String(format: "&H%02X&", Int((255 * (1 - min(1, max(0, part * opacity)))).rounded())) }
}

// MARK: - From paths

extension CompositeVectorIcon {
    /// A colored area on its way to an icon, in any units.
    struct Area {
        var path: CGPath
        var colorHex: String
        var opacity: Double
    }

    /// Puts areas into the box of an icon and gets them below its limits. Areas of one color that follow each other become one layer.
    /// - Returns: The icon, and what had to be left out for it.
    static func fitted(name: String, areas: [Area]) -> (icon: CompositeVectorIcon, notes: [String])? {
        var areas = joined(areas.filter { !$0.path.isEmpty }), notes: [String] = []
        let box = areas.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
        guard !box.isNull, box.width.isFinite, box.height.isFinite, max(box.width, box.height) > 0 else { return nil }
        let count = areas.count
        while areas.count > maxLayers { mergeClosest(&areas) }
        if count > maxLayers { notes.append("Its \(count) color areas became \(maxLayers), the most that an icon can have.") }
        let scale = Double(side) / max(box.width, box.height)
        var fit = CGAffineTransform(translationX: -box.midX, y: -box.midY).concatenating(CGAffineTransform(scaleX: scale, y: scale))
        let outlines = areas.map { VectorOutline($0.path.copy(using: &fit) ?? $0.path) }
        func layers(_ outlines: [VectorOutline]) -> [Layer] {
            zip(outlines, areas).compactMap { outline, area in Layer(outline, colorHex: area.colorHex, opacity: area.opacity) }
        }
        var drawn = layers(outlines), tolerance = 0.5
        // Fewer points, as far as nobody sees it at the size of a letter, and then a little further.
        while drawn.reduce(0, { $0 + $1.vertexCount }) > maxVertices, tolerance <= 16 {
            drawn = layers(outlines.map { $0.simplified(tolerance) })
            tolerance *= 1.5 // grid: ok a tolerance in units of a drawing
        }
        if tolerance > 0.5 { notes.append("It was simplified to \(maxVertices) points, the most that an icon can have.") }
        if drawn.reduce(0, { $0 + $1.vertexCount }) > maxVertices { drawn = largest(drawn) }
        return CompositeVectorIcon(name: name, layers: drawn).map { ($0, notes) }
    }

    private static func joined(_ areas: [Area]) -> [Area] {
        areas.reduce(into: []) { result, area in
            if let last = result.last, last.colorHex == area.colorHex, last.opacity == area.opacity { result[result.count - 1].path = union(last.path, area.path) } else { result.append(area) }
        }
    }

    /// Two areas that touch and turn in opposite directions would cut a hole into each other.
    private static func union(_ one: CGPath, _ other: CGPath) -> CGPath {
        guard one.boundingBoxOfPath.intersects(other.boundingBoxOfPath) else {
            let both = CGMutablePath()
            both.addPath(one)
            both.addPath(other)
            return both
        }
        return one.union(other, using: .winding)
    }

    /// Of two neighbors with nearly the same color, the larger one gives its color to both.
    private static func mergeClosest(_ areas: inout [Area]) {
        func parts(_ hex: String) -> [Double] {
            guard let color = CharacterDialogueStyleOverride.parseColor(hex) else { return [128, 128, 128] }
            return [Double(color.red), Double(color.green), Double(color.blue)]
        }
        func distance(_ place: Int) -> Double { zip(parts(areas[place].colorHex), parts(areas[place + 1].colorHex)).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) } }
        guard let place = areas.indices.dropLast().min(by: { distance($0) < distance($1) }) else { return }
        func size(_ area: Area) -> Double { area.path.boundingBoxOfPath.width * area.path.boundingBoxOfPath.height }
        let keeper = size(areas[place]) >= size(areas[place + 1]) ? areas[place] : areas[place + 1]
        areas[place] = Area(path: union(areas[place].path, areas[place + 1].path), colorHex: keeper.colorHex, opacity: keeper.opacity)
        areas.remove(at: place + 1)
    }

    /// The largest pieces that fit, for a picture of very many small ones.
    private static func largest(_ layers: [Layer]) -> [Layer] {
        let pieces = layers.enumerated().flatMap { layer, item in item.outline.contours.enumerated().map { (layer: layer, place: $0.offset, contour: $0.element) } }
        var room = maxVertices, kept: Set<[Int]> = []
        for piece in pieces.sorted(by: { ($0.contour.size, $1.layer, $1.place) > ($1.contour.size, $0.layer, $0.place) }) where piece.contour.vertexCount <= room {
            room -= piece.contour.vertexCount
            kept.insert([piece.layer, piece.place])
        }
        return layers.enumerated().compactMap { layer, item in
            let contours = item.outline.contours.enumerated().filter { kept.contains([layer, $0.offset]) }.map(\.element)
            return Layer(VectorOutline(contours: contours), colorHex: item.colorHex, opacity: item.opacity, partLabel: item.partLabel)
        }
    }
}

// MARK: - Outlines

/// The contours of a drawing, between `.ass`, Core Graphics and the limits of an icon.
struct VectorOutline: Equatable {
    enum Step: Equatable {
        case line(CGPoint)
        case curve(CGPoint, CGPoint, CGPoint)

        var points: [CGPoint] {
            switch self {
            case .line(let end): [end]
            case .curve(let first, let second, let end): [first, second, end]
            }
        }
    }

    struct Contour: Equatable {
        var start: CGPoint
        var steps: [Step] = []

        var vertexCount: Int { steps.reduce(1) { $0 + $1.points.count } }

        /// The area of the box around it.
        var size: Double {
            let points = [start] + steps.flatMap(\.points), x = points.map(\.x), y = points.map(\.y)
            return ((x.max() ?? 0) - (x.min() ?? 0)) * ((y.max() ?? 0) - (y.min() ?? 0))
        }

        /// Its corners, with curves as short lines.
        var corners: [CGPoint] {
            var points = [start]
            for step in steps {
                switch step {
                case .line(let end): points.append(end)
                case .curve(let first, let second, let end):
                    let from = points[points.count - 1], count = 12
                    points += (1...count).map { place in
                        let t = Double(place) / Double(count), u = 1 - t
                        let (a, b, c, d) = (u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t)
                        return CGPoint(x: a * from.x + b * first.x + c * second.x + d * end.x, y: a * from.y + b * first.y + c * second.y + d * end.y)
                    }
                }
            }
            return points
        }
    }

    var contours: [Contour] = []

    init(contours: [Contour] = []) { self.contours = contours }

    /// Reads `m 0 0 l 10 0 10 10 b …`. What comes after something else is left out.
    init(drawing: String) {
        var command: Character = " ", numbers: [Double] = []
        func point(_ place: Int) -> CGPoint { CGPoint(x: numbers[place], y: numbers[place + 1]) }
        for word in drawing.split(whereSeparator: \.isWhitespace) {
            if word.count == 1, let letter = word.first, letter.isLetter {
                guard "mnlb".contains(letter) else { break }
                (command, numbers) = (letter, [])
                continue
            }
            guard let number = Double(word), number.isFinite, abs(number) < 1_000_000 else { break }
            numbers.append(number)
            switch command {
            case "m", "n":
                guard numbers.count == 2 else { continue }
                contours.append(Contour(start: point(0)))
            case "l":
                guard numbers.count == 2 else { continue }
                guard !contours.isEmpty else { return }
                contours[contours.count - 1].steps.append(.line(point(0)))
            case "b":
                guard numbers.count == 6 else { continue }
                guard !contours.isEmpty else { return }
                contours[contours.count - 1].steps.append(.curve(point(0), point(2), point(4)))
            default: return
            }
            numbers = []
        }
    }

    init(_ path: CGPath) {
        var contours: [Contour] = [], last = CGPoint.zero
        func add(_ step: Step) {
            if contours.isEmpty || contours[contours.count - 1].start.x.isNaN { contours.append(Contour(start: last)) }
            contours[contours.count - 1].steps.append(step)
            last = step.points[step.points.count - 1]
        }
        path.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint:
                last = points[0]
                contours.append(Contour(start: last))
            case .addLineToPoint: add(.line(points[0]))
            case .addQuadCurveToPoint:
                let (control, end) = (points[0], points[1])
                func third(_ from: CGPoint) -> CGPoint { CGPoint(x: from.x + 2 / 3 * (control.x - from.x), y: from.y + 2 / 3 * (control.y - from.y)) }
                add(.curve(third(last), third(end), end))
            case .addCurveToPoint: add(.curve(points[0], points[1], points[2]))
            case .closeSubpath:
                // A drawing closes itself. What comes next without a move begins at the same point.
                guard let start = contours.last?.start else { return }
                last = start
                contours.append(Contour(start: start))
            @unknown default: break
            }
        }
        self.contours = contours.filter { !$0.steps.isEmpty }
    }

    var vertexCount: Int { contours.reduce(0) { $0 + $1.vertexCount } }

    func map(_ change: (CGPoint) -> CGPoint) -> Self {
        Self(contours: contours.map { contour in
            Contour(start: change(contour.start), steps: contour.steps.map { step in
                switch step {
                case .line(let end): .line(change(end))
                case .curve(let first, let second, let end): .curve(change(first), change(second), change(end))
                }
            })
        })
    }

    /// Whole numbers, without steps that then go nowhere and without contours that have no area.
    func rounded(within half: Int) -> Self {
        let limit = Double(half)
        let whole = map { CGPoint(x: min(max($0.x.rounded(), -limit), limit) + 0, y: min(max($0.y.rounded(), -limit), limit) + 0) }
        return Self(contours: whole.contours.compactMap { contour in
            var last = contour.start, steps: [Step] = []
            for step in contour.steps {
                guard step.points.contains(where: { $0 != last }) else { continue }
                steps.append(step)
                last = step.points[step.points.count - 1]
            }
            if case .line(let end) = steps.last, end == contour.start { steps.removeLast() }
            let clean = Contour(start: contour.start, steps: steps), corners = clean.corners
            // Twice the area, by the shoelace formula.
            let area = corners.indices.reduce(0.0) { sum, place in
                let (one, next) = (corners[place], corners[(place + 1) % corners.count])
                return sum + one.x * next.y - next.x * one.y
            }
            return corners.count > 2 && (abs(area) >= 1 || clean.size >= 4) ? clean : nil
        })
    }

    var drawing: String {
        func text(_ point: CGPoint) -> String { "\(Int(point.x)) \(Int(point.y))" }
        return contours.map { contour in
            var words = ["m \(text(contour.start))"], last: Character = "m"
            for step in contour.steps {
                let (letter, points): (Character, String) = switch step {
                case .line(let end): ("l", text(end))
                case .curve(let first, let second, let end): ("b", "\(text(first)) \(text(second)) \(text(end))")
                }
                words.append(letter == last ? points : "\(letter) \(points)")
                last = letter
            }
            return words.joined(separator: " ")
        }.joined(separator: " ")
    }

    var path: CGPath {
        let path = CGMutablePath()
        for contour in contours {
            path.move(to: contour.start)
            for step in contour.steps {
                switch step {
                case .line(let end): path.addLine(to: end)
                case .curve(let first, let second, let end): path.addCurve(to: end, control1: first, control2: second)
                }
            }
            path.closeSubpath()
        }
        return path
    }

    /// The contours that fit into a number of vertices, from the first one on.
    func first(vertices: Int) -> Self {
        var room = vertices
        return Self(contours: contours.prefix { contour in
            room -= contour.vertexCount
            return room >= 0
        })
    }

    /// Fewer points: none of the old ones is farther from the new outline than the tolerance (Douglas and Peucker).
    func simplified(_ tolerance: Double) -> Self {
        Self(contours: contours.compactMap { contour in
            var points = contour.corners
            if let last = points.last, points.count > 1, hypot(last.x - points[0].x, last.y - points[0].y) < 0.01 { points.removeLast() }
            guard points.count > 2 else { return nil }
            // A closed outline has no ends, so it is cut at the point that is farthest from its start.
            let far = points.indices.max { hypot(points[$0].x - points[0].x, points[$0].y - points[0].y) < hypot(points[$1].x - points[0].x, points[$1].y - points[0].y) } ?? 0
            let kept = Self.reduce(Array(points[0...far]), tolerance).dropLast() + Self.reduce(Array(points[far...]) + [points[0]], tolerance).dropLast()
            guard kept.count > 2 else { return nil }
            return Contour(start: kept[0], steps: kept.dropFirst().map { .line($0) })
        })
    }

    private static func reduce(_ points: [CGPoint], _ tolerance: Double) -> [CGPoint] {
        guard points.count > 2, let first = points.first, let last = points.last else { return points }
        var keeps = Array(repeating: false, count: points.count), open = [(0, points.count - 1)]
        (keeps[0], keeps[points.count - 1]) = (true, true)
        while let (from, to) = open.popLast() {
            guard to - from > 1 else { continue }
            let (a, b) = (points[from], points[to]), length = hypot(b.x - a.x, b.y - a.y)
            func distance(_ point: CGPoint) -> Double {
                length < 0.001 ? hypot(point.x - a.x, point.y - a.y) : abs((b.x - a.x) * (a.y - point.y) - (a.x - point.x) * (b.y - a.y)) / length
            }
            guard let far = ((from + 1)..<to).max(by: { distance(points[$0]) < distance(points[$1]) }), distance(points[far]) > tolerance else { continue }
            keeps[far] = true
            open += [(from, far), (far, to)]
        }
        return first == last && points.count < 3 ? points : zip(points, keeps).filter(\.1).map(\.0)
    }
}
