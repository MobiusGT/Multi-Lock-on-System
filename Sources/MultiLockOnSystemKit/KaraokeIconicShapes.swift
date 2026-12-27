import Foundation

/// Original CC0 paths. A hundred drawing units span one axis, so a scale of 1% gives one script pixel.
enum IconicShape {
    static let tile = "m 0 0 l 100 0 100 100 0 100"
    static let shard = "m 0 0 l 100 28 32 100"
    static let glint = "m 50 0 l 58 41 100 50 58 59 50 100 42 59 0 50 42 41"
    static let streak = "m 0 50 l 91 0 100 50 91 100"
    static let ribbon = "m 0 100 b 19 36 49 70 100 0 b 67 77 27 52 0 100"
    static let wing = "m 0 98 b 7 40 45 9 100 0 l 79 28 97 23 67 51 83 48 49 70 65 69 29 86 36 88 0 100"
    static let flare = "m 0 100 l 34 47 30 66 100 0 60 63 74 57 23 94 39 78"
    static let pylon = "m 0 5 l 17 0 89 6 100 21 89 100 67 77 60 25 19 21 6 59"
    static let inlay = "m 0 0 l 100 7 86 100 46 75 35 23 0 15"
    static let tongue = "m 45 100 b -4 88 18 65 0 36 l 25 51 b 12 33 52 26 46 0 b 87 29 62 56 78 61 l 99 40 b 91 67 110 90 45 100"
    static let loop = "m 0 12 b 56 72 83 3 48 8 b 7 14 23 80 100 100 b 15 84 9 7 48 2 b 93 -2 60 77 0 12"
    static let link = "m 22 0 l 78 0 100 32 100 68 78 100 22 100 0 68 0 32 m 24 17 l 10 39 10 61 24 83 76 83 90 61 90 39 76 17"
    static let fissure = "m 0 51 l 28 42 36 48 52 37 62 0 56 36 71 27 100 40 72 31 52 44 42 51 63 62 80 100 59 66 29 48"
    static let petal = "m 50 100 l 3 43 16 9 50 0 84 9 97 43"
    static let barrel = "m 0 23 l 26 23 33 0 70 0 78 15 94 15 100 22 100 79 93 85 75 85 67 100 31 100 23 77 0 77"
    static let vents = "m 0 25 l 100 25 100 50 0 50 m 12 64 l 19 64 24 100 17 100 m 25 64 l 32 64 37 100 30 100 m 38 64 l 45 64 50 100 43 100"
    static let brush = "m 0 6 l 69 0 47 7 100 5 83 13 90 22 100 29 86 33 99 48 94 65 62 69 100 72 70 77 89 85 42 87 97 94 0 100"
    static let bracket = "m 0 28 l 0 0 28 0 28 5 5 5 5 28 m 72 0 l 100 0 100 28 95 28 95 5 72 5 m 100 72 l 100 100 72 100 72 95 95 95 95 72 m 0 72 l 5 72 5 95 28 95 28 100 0 100"
    static let feathers = [
        "m 9 100 b 35 83 9 28 85 0 l 67 29 80 21 49 55 67 47 b 48 86 27 72 9 100",
        "m 0 100 b 44 70 7 50 100 0 l 61 41 80 31 50 66 63 63 b 39 85 27 74 0 100",
        "m 15 100 b 59 69 3 42 71 0 l 62 35 80 13 64 61 75 47 b 60 82 39 74 15 100",
        "m 0 100 b 46 78 10 11 98 0 l 75 21 84 19 47 52 67 44 39 79",
        "m 5 100 b 36 71 30 7 87 0 l 71 12 90 7 73 24 86 19 b 70 66 34 71 5 100",
    ]

    private static func contour(_ n: Int, inward: Bool = false, radius: (Int) -> Double) -> String {
        let points = (0..<n).map { i in
            let a = (Double(i) + 0.5) * 2 * .pi / Double(n)
            return "\(Int((50 + radius(i) * cos(a)).rounded())) \(Int((50 + radius(i) * sin(a)).rounded()))"
        }
        let ordered = inward ? Array(points.reversed()) : points
        return "m \(ordered[0]) l " + ordered.dropFirst().joined(separator: " ")
    }

    static func polygon(_ n: Int, hollow: Bool = false) -> String {
        contour(n) { _ in 50 } + (hollow ? " " + contour(n, inward: true) { _ in 46 } : "")
    }

    static let ring = polygon(32, hollow: true)
    static let disc = polygon(24)
    static let gear = contour(48) { $0 % 4 < 2 ? 50 : 42 } + " " + contour(24, inward: true) { _ in 31 } + " " + polygon(6, hollow: true)
    static let grid = (0...8).map { i in
        let x = 12 * i, y = i * i * 3 / 2
        return "m \(38 + 3 * i) 0 l \(39 + 3 * i) 0 \(x + 1) 100 \(x) 100 m 0 \(y) l 100 \(y) 100 \(y + 1) 0 \(y + 1)"
    }.joined(separator: " ")
}

/// 20b: a column is a line that turned once to the right: what was along it goes down, and what was above it is on its right. A scene
/// is drawn for the line, and each of its shapes takes the same turn.
struct KaraokeQuarterTurn {
    let middle: CGPoint

    /// From the line to the column.
    func column(_ p: CGPoint) -> CGPoint { CGPoint(x: middle.x - (p.y - middle.y), y: middle.y + (p.x - middle.x)) }

    /// From the column to the line.
    func line(_ p: CGPoint) -> CGPoint { CGPoint(x: middle.x + (p.y - middle.y), y: middle.y - (p.x - middle.x)) }

    func line(_ box: CGRect) -> CGRect {
        let corner = line(CGPoint(x: box.maxX, y: box.minY))
        return CGRect(x: corner.x, y: corner.y, width: box.height, height: box.width)
    }

    /// The same turns of a shape, seen from the column. A player turns a shape in the plane first and leans it then, so a lean over
    /// one axis is one over the other axis.
    static func tags(_ tags: String) -> String {
        let parts = tags.components(separatedBy: "\\fr")
        return parts.dropFirst().reduce(into: parts[0]) { text, part in
            let number = part.dropFirst().prefix { $0.isNumber || $0 == "." || $0 == "-" }, rest = part.dropFirst(1 + number.count)
            guard let axis = part.first, let angle = Double(number) else { return text += "\\fr" + part }
            let turned = switch axis {
            case "x": ("y", angle)
            case "y": ("x", angle == 0 ? 0 : -angle)
            default: ("z", angle - 90)
            }
            text += "\\fr\(turned.0)\(KaraokeLineAnimator.pixels(turned.1))\(rest)"
        }
    }

    /// The tags of an event from its start on. A shape that did not turn has its quarter turn now.
    static func first(_ tags: String) -> String {
        let isTurned = tags.components(separatedBy: "\\t(")[0].contains("\\frz")
        return (isTurned ? "" : "\\frz-90") + self.tags(tags)
    }
}

extension KaraokeLineAnimator {
    /// Nil for a line that is read from side to side.
    var columnTurn: KaraokeQuarterTurn? { isVertical ? KaraokeQuarterTurn(middle: CGPoint(x: frameBox.midX, y: frameBox.midY)) : nil }
}

/// A short-lived drawing surface for one stage or one beat. Positions and dimensions are in script pixels.
struct KaraokeShapePass {
    let durationMs: Int
    let unit: Double
    let top: Int
    var events: [KaraokeAnimatedEvent] = []
    /// 20b: positions, sizes and turns are the ones of a line, and the shapes are for a column.
    var turn: KaraokeQuarterTurn?
    private var isLoose = false

    /// 21i: the same surface for loose bits, such as sparks, petals, drops and shards: `paint.loose.draw(…)`. They get the layer of the
    /// particles, below the glow and every text, whatever `above` says.
    var loose: Self {
        get {
            var copy = self
            copy.isLoose = true
            return copy
        }
        _modify {
            isLoose = true
            defer { isLoose = false }
            yield &self
        }
    }

    init(durationMs: Int, unit: Double, top: Int, turn: KaraokeQuarterTurn? = nil) { (self.durationMs, self.unit, self.top, self.turn) = (durationMs, unit, top, turn) }

    static func point(_ p: CGPoint) -> String { "\(KaraokeLineAnimator.pixels(p.x)),\(KaraokeLineAnimator.pixels(p.y))" }

    mutating func draw(
        _ path: String, _ hex: String, _ time: Range<Int>, _ point: CGPoint, _ width: Double, _ height: Double,
        to end: CGPoint? = nil, above: Bool = false, alpha: String = "00", blur: Double = 0,
        tags: String = "", change: String = "", zoom: Double? = nil, fade: Int = 70, anchor: Int = 5, within: Range<Int>? = nil, ends: (in: Bool, out: Bool)? = nil
    ) {
        let first = max(0, time.lowerBound / 10), last = min(durationMs, time.upperBound) / 10
        guard last > first, width > 0, height > 0 else { return }
        let length = (last - first) * 10, point = turn?.column(point) ?? point, end = turn.map { turn in end.map(turn.column) } ?? end
        let tags = turn == nil ? tags : KaraokeQuarterTurn.first(tags), change = turn == nil ? change : KaraokeQuarterTurn.tags(change)
        // 19u: a way that takes only a part of the time. It never ends after its event.
        let times = within.map { ",\(min($0.lowerBound, length)),\(min($0.upperBound, length))" } ?? ""
        let pos = end.map { "\\move(\(Self.point(point)),\(Self.point($0))\(times))" } ?? "\\pos(\(Self.point(point)))"
        func size(_ factor: Double) -> String {
            "\\fscx\(KaraokeLineAnimator.pixels(width * factor))\\fscy\(KaraokeLineAnimator.pixels(height * factor))"
        }
        let color = ASSExporter.assColorCode(fromHex: hex) ?? "&HFFFFFF&"
        let target = change + (zoom.map(size) ?? "")
        let motion = target.isEmpty ? "" : "\\t(0,\(length),\(target))"
        let soft = blur > 0 ? KaraokeLineAnimator.blurTag(blur * unit) : ""
        let edge = min(fade, length / 3)
        // 20m: a drawing that goes on where another one stopped fades on its other side only.
        let fades = edge <= 0 ? "" : ends.map { "\\fad(\($0.in ? edge : 0),\($0.out ? edge : 0))" } ?? "\\fad(\(min(30, edge)),\(edge))"
        let style = "\\bord0\\shad0\\1c\(color)\\1a&H\(alpha)&\(soft)\(size(1))"
        events.append(.init(startCs: first, endCs: last, layer: isLoose ? KaraokeLayerOrder.particles : above ? top : KaraokeLayerOrder.stage,
                            text: "{\\an\(anchor)\(pos)\(style)\(fades)\(tags)\(motion)\\p1}\(path){\\p0}"))
    }
}
