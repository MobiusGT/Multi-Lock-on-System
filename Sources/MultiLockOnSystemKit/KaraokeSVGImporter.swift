import CoreGraphics
import Foundation

public enum KaraokeSVGError: Error, Equatable, LocalizedError, Sendable {
    case notSVG, tooLarge, noShapes

    public var errorDescription: String? {
        switch self {
        case .notSVG: "This file can’t be read as an SVG picture."
        case .tooLarge: "This SVG picture is too large. An icon needs only a few shapes."
        case .noShapes: "This SVG picture has no filled or outlined shapes. Convert its text and pictures to paths first."
        }
    }
}

// MARK: - 19j An SVG picture as an icon

/// Reads the shapes of an SVG file with their colors, and makes a `CompositeVectorIcon` of them. It opens nothing but the bytes that it
/// gets: no link, no other file and no script of the picture is followed.
public enum KaraokeSVGImporter {
    public static let maxBytes = 2 * 1_024 * 1_024
    static let maxElements = 4_000
    static let maxDepth = 64

    public struct Imported: Equatable, Sendable {
        public var icon: CompositeVectorIcon
        /// What the picture had and the icon does not.
        public var notes: [String]

        public init(icon: CompositeVectorIcon, notes: [String]) { (self.icon, self.notes) = (icon, notes) }
    }

    /// - Parameter name: The name of the file, for an icon without one of its own.
    public static func icon(from data: Data, name: String) throws -> Imported {
        guard data.count <= maxBytes else { throw KaraokeSVGError.tooLarge }
        // An entity can grow without end while it is read, and no icon needs one.
        guard data.range(of: Data("<!ENTITY".utf8)) == nil else { throw KaraokeSVGError.notSVG }
        let reader = SVGReader(), parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), let root = reader.root, root.name == "svg" else { throw reader.isTooLarge ? KaraokeSVGError.tooLarge : KaraokeSVGError.notSVG }
        var painter = SVGPainter(root)
        painter.paint(root, SVGPainter.Paint(), .identity)
        guard let fitted = CompositeVectorIcon.fitted(name: name, areas: painter.areas) else { throw KaraokeSVGError.noShapes }
        return Imported(icon: fitted.icon, notes: painter.notes + fitted.notes)
    }
}

// MARK: Elements

private final class SVGElement {
    let name: String
    let attributes: [String: String]
    var children: [SVGElement] = []
    var text = ""

    init(name: String, attributes: [String: String]) { (self.name, self.attributes) = (name, attributes) }
}

private final class SVGReader: NSObject, XMLParserDelegate {
    private(set) var root: SVGElement?
    private(set) var isTooLarge = false
    private var open: [SVGElement] = [], count = 0

    /// `svg:path` and `path` are the same.
    private static func plain(_ name: String) -> String { name.split(separator: ":").last.map(String.init) ?? name }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        count += 1
        guard count <= KaraokeSVGImporter.maxElements, open.count < KaraokeSVGImporter.maxDepth else {
            isTooLarge = true
            return parser.abortParsing()
        }
        let element = SVGElement(name: Self.plain(name), attributes: attributes)
        if let parent = open.last { parent.children.append(element) } else if root == nil { root = element }
        open.append(element)
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) { _ = open.popLast() }
    func parser(_ parser: XMLParser, foundCharacters text: String) { if open.last?.name == "style" { open.last?.text += text } }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { if open.last?.name == "style" { open.last?.text += String(decoding: data, as: UTF8.self) } }
}

// MARK: Colors and shapes

private struct SVGPainter {
    /// What a shape gets from the groups around it.
    struct Paint {
        /// Only those that go on to what is inside.
        var values: [String: String] = [:]
        var opacity = 1.0

        func number(_ name: String, _ usual: Double) -> Double { values[name].flatMap(SVGPainter.number) ?? usual }
    }

    private(set) var areas: [CompositeVectorIcon.Area] = []
    private(set) var notes: [String] = []
    /// `.name { fill: red }`, by `.name`, `#name` or the name of an element.
    private var rules: [String: [String: String]] = [:]
    /// The middle color of each gradient, because a layer of an icon has only one.
    private var gradients: [String: String] = [:]
    private var links: [String: String] = [:]
    /// For lengths in percent.
    private var size = CGSize(width: 100, height: 100)

    private static let inherited: Set<String> = [
        "fill", "stroke", "stroke-width", "fill-rule", "fill-opacity", "stroke-opacity", "stroke-linecap", "stroke-linejoin", "stroke-miterlimit", "color", "visibility",
    ]
    /// Nothing in these is a part of the picture.
    private static let hidden: Set<String> = ["defs", "clipPath", "mask", "symbol", "pattern", "marker", "linearGradient", "radialGradient", "metadata", "title", "desc", "style", "script", "filter"]

    init(_ root: SVGElement) {
        let box = Self.numbers(root.attributes["viewBox"] ?? "")
        if box.count == 4, box[2] > 0, box[3] > 0 {
            size = CGSize(width: box[2], height: box[3])
        } else if let width = root.attributes["width"].flatMap(Self.number), let height = root.attributes["height"].flatMap(Self.number), width > 0, height > 0 {
            size = CGSize(width: width, height: height)
        }
        collect(root)
        for (id, other) in links where gradients[id] == nil { gradients[id] = gradients[other] }
    }

    private mutating func note(_ text: String) { if !notes.contains(text) { notes.append(text) } }

    /// Rules and gradients can come after the shapes that use them.
    private mutating func collect(_ element: SVGElement) {
        switch element.name {
        case "style":
            let css = element.text.replacing(/\/\*[\s\S]*?\*\//, with: "")
            for rule in css.matches(of: /([^{}]+)\{([^{}]*)\}/) {
                let values = Self.declarations(String(rule.output.2))
                for name in rule.output.1.split(separator: ",") { rules[name.trimmingCharacters(in: .whitespacesAndNewlines), default: [:]].merge(values) { $1 } }
            }
        case "linearGradient", "radialGradient":
            guard let id = element.attributes["id"] else { break }
            let stops = element.children.filter { $0.name == "stop" }.compactMap { stop -> ASSColor? in
                let own = properties(of: stop)
                return own["stop-color"].flatMap { Self.color($0)?.hex }.flatMap(CharacterDialogueStyleOverride.parseColor)
            }
            if stops.isEmpty {
                // `href="#other"`: the same colors in another direction.
                if let other = element.attributes["href"] ?? element.attributes["xlink:href"], other.hasPrefix("#") { links[id] = String(other.dropFirst()) }
            } else {
                func middle(_ part: KeyPath<ASSColor, UInt8>) -> UInt8 { UInt8(stops.reduce(0) { $0 + Int($1[keyPath: part]) } / stops.count) }
                gradients[id] = CharacterDialogueStyleOverride.hexString(from: ASSColor(red: middle(\.red), green: middle(\.green), blue: middle(\.blue)))
            }
        default: break
        }
        element.children.forEach { collect($0) }
    }

    private static func declarations(_ text: String) -> [String: String] {
        Dictionary(text.split(separator: ";").compactMap { item in
            let parts = item.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            return parts.count == 2 ? (parts[0].lowercased(), parts[1].replacing("!important", with: "").trimmingCharacters(in: .whitespaces)) : nil
        }) { $1 }
    }

    /// Attributes, then the rules of a style sheet, then the `style` of the element.
    private func properties(of element: SVGElement) -> [String: String] {
        var values = element.attributes
        var names = [element.name] + (element.attributes["class"] ?? "").split(whereSeparator: \.isWhitespace).map { ".\($0)" }
        if let id = element.attributes["id"] { names.append("#\(id)") }
        for name in names { if let rule = rules[name] { values.merge(rule) { $1 } } }
        return values.merging(Self.declarations(element.attributes["style"] ?? "")) { $1 }
    }

    // MARK: The picture

    mutating func paint(_ element: SVGElement, _ outer: Paint, _ transform: CGAffineTransform) {
        guard !Self.hidden.contains(element.name) else { return }
        switch element.name {
        case "text": return note("Its text was left out. Convert text to paths to keep it.")
        case "image", "foreignObject": return note("Pictures inside it were left out.")
        case "use": return note("Repeated symbols were left out. Expand them to keep them.")
        default: break
        }
        let own = properties(of: element)
        guard own["display"] != "none" else { return }
        var paint = outer
        for (name, value) in own where Self.inherited.contains(name) && value != "inherit" { paint.values[name] = value }
        paint.opacity *= min(1, max(0, own["opacity"].flatMap(Self.number) ?? 1))
        let transform = Self.transform(own["transform"] ?? "").concatenating(transform)
        if let path = path(of: element), paint.values["visibility"] != "hidden" { add(path, isOpen: element.name == "line", paint, transform) }
        element.children.forEach { self.paint($0, paint, transform) }
    }

    private mutating func add(_ path: CGPath, isOpen: Bool, _ paint: Paint, _ transform: CGAffineTransform) {
        var transform = transform
        func area(_ path: CGPath, _ color: (hex: String, alpha: Double), _ opacity: Double) -> CompositeVectorIcon.Area? {
            let opacity = color.alpha * min(1, max(0, opacity)) * paint.opacity
            guard opacity > 0.02, let placed = path.copy(using: &transform) else { return nil }
            return .init(path: placed, colorHex: color.hex, opacity: (opacity * 100).rounded() / 100)
        }
        if !isOpen, let color = resolved(paint.values["fill"] ?? "black", paint) {
            let filled = paint.values["fill-rule"] == "evenodd" ? path.normalized(using: .evenOdd) : path
            areas += [area(filled, color, paint.number("fill-opacity", 1))].compactMap(\.self)
        }
        let width = paint.number("stroke-width", 1)
        guard width > 0, let color = resolved(paint.values["stroke"] ?? "none", paint) else { return }
        let cap: CGLineCap = switch paint.values["stroke-linecap"] {
        case "round": .round
        case "square": .square
        default: .butt
        }
        let join: CGLineJoin = switch paint.values["stroke-linejoin"] {
        case "round": .round
        case "bevel": .bevel
        default: .miter
        }
        // A line of a drawing has no width, so its edge becomes an area.
        let edge = path.copy(strokingWithWidth: width, lineCap: cap, lineJoin: join, miterLimit: max(1, paint.number("stroke-miterlimit", 4))).normalized(using: .winding)
        areas += [area(edge, color, paint.number("stroke-opacity", 1))].compactMap(\.self)
    }

    /// Nil for no color at all. An empty one follows the line.
    private mutating func resolved(_ value: String, _ paint: Paint) -> (hex: String, alpha: Double)? {
        if value.lowercased() == "currentcolor" { return paint.values["color"].flatMap(Self.color) ?? ("", 1) }
        if value.hasPrefix("url(") {
            let id = value.dropFirst(4).prefix { $0 != ")" }.filter { !"#'\" ".contains($0) }
            guard let hex = gradients[id] else { return nil }
            note("Its gradients became single colors.")
            return (hex, 1)
        }
        return Self.color(value)
    }

    // MARK: Shapes

    private func path(of element: SVGElement) -> CGPath? {
        let values = element.attributes, path = CGMutablePath()
        func length(_ name: String, of whole: Double) -> Double? {
            guard let text = values[name], let number = Self.number(text) else { return nil }
            return text.hasSuffix("%") ? number / 100 * whole : number
        }
        let wide = Double(size.width), high = Double(size.height)
        switch element.name {
        case "path": return SVGPathData.path(values["d"] ?? "")
        case "circle":
            guard let radius = length("r", of: hypot(wide, high) / 2.squareRoot()), radius > 0 else { return nil }
            path.addEllipse(in: CGRect(x: (length("cx", of: wide) ?? 0) - radius, y: (length("cy", of: high) ?? 0) - radius, width: 2 * radius, height: 2 * radius))
        case "ellipse":
            guard let rx = length("rx", of: wide), let ry = length("ry", of: high), rx > 0, ry > 0 else { return nil }
            path.addEllipse(in: CGRect(x: (length("cx", of: wide) ?? 0) - rx, y: (length("cy", of: high) ?? 0) - ry, width: 2 * rx, height: 2 * ry))
        case "rect":
            guard let width = length("width", of: wide), let height = length("height", of: high), width > 0, height > 0 else { return nil }
            let box = CGRect(x: length("x", of: wide) ?? 0, y: length("y", of: high) ?? 0, width: width, height: height)
            let rx = length("rx", of: wide) ?? length("ry", of: high) ?? 0, ry = length("ry", of: high) ?? rx
            if rx > 0, ry > 0 { path.addRoundedRect(in: box, cornerWidth: min(rx, width / 2), cornerHeight: min(ry, height / 2)) } else { path.addRect(box) }
        case "polygon", "polyline":
            let numbers = Self.numbers(values["points"] ?? "")
            guard numbers.count >= 4 else { return nil }
            path.addLines(between: stride(from: 0, to: numbers.count - 1, by: 2).map { CGPoint(x: numbers[$0], y: numbers[$0 + 1]) })
            if element.name == "polygon" { path.closeSubpath() }
        case "line":
            path.move(to: CGPoint(x: length("x1", of: wide) ?? 0, y: length("y1", of: high) ?? 0))
            path.addLine(to: CGPoint(x: length("x2", of: wide) ?? 0, y: length("y2", of: high) ?? 0))
        default: return nil
        }
        return path
    }

    // MARK: Values

    /// The number of `12px`, `50%` or `-1.5e2`.
    static func number(_ text: String) -> Double? {
        var scanner = SVGPathData.Scanner(text)
        return scanner.number()
    }

    private static func numbers(_ text: String) -> [Double] {
        var scanner = SVGPathData.Scanner(text), numbers: [Double] = []
        while let number = scanner.number() { numbers.append(number) }
        return numbers
    }

    private static func transform(_ text: String) -> CGAffineTransform {
        text.matches(of: /([A-Za-z]+)\s*\(([^)]*)\)/).reduce(.identity) { all, match in
            let values = numbers(String(match.output.2))
            func value(_ place: Int, _ usual: Double = 0) -> Double { values.indices.contains(place) ? values[place] : usual }
            let own: CGAffineTransform
            switch match.output.1 {
            case "matrix": own = CGAffineTransform(a: value(0, 1), b: value(1), c: value(2), d: value(3, 1), tx: value(4), ty: value(5))
            case "translate": own = CGAffineTransform(translationX: value(0), y: value(1))
            case "scale": own = CGAffineTransform(scaleX: value(0, 1), y: value(1, value(0, 1)))
            case "rotate":
                own = CGAffineTransform(translationX: -value(1), y: -value(2)).concatenating(CGAffineTransform(rotationAngle: value(0) * .pi / 180))
                    .concatenating(CGAffineTransform(translationX: value(1), y: value(2)))
            case "skewX": own = CGAffineTransform(a: 1, b: 0, c: tan(value(0) * .pi / 180), d: 1, tx: 0, ty: 0)
            case "skewY": own = CGAffineTransform(a: 1, b: tan(value(0) * .pi / 180), c: 0, d: 1, tx: 0, ty: 0)
            default: own = .identity
            }
            // The one that is written last happens first.
            return own.concatenating(all)
        }
    }

    /// Nil for `none` and for a color that is not one.
    static func color(_ text: String) -> (hex: String, alpha: Double)? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func hex(_ parts: [Double]) -> String { "#" + parts.prefix(3).map { String(format: "%02X", Int(min(255, max(0, $0)).rounded())) }.joined() }
        if text.hasPrefix("#") {
            var digits = Array(text.dropFirst())
            guard digits.allSatisfy(\.isHexDigit), [3, 4, 6, 8].contains(digits.count) else { return nil }
            if digits.count < 6 { digits = digits.flatMap { [$0, $0] } }
            return ("#" + String(digits.prefix(6)).uppercased(), digits.count == 8 ? Double(Int(String(digits.suffix(2)), radix: 16) ?? 255) / 255 : 1)
        }
        if let match = text.wholeMatch(of: /(rgb|hsl)a?\((.*)\)/) {
            let words = match.output.2.split { $0 == "," || $0 == "/" || $0.isWhitespace }.map(String.init), values = words.compactMap(number)
            guard values.count == words.count, values.count >= 3 else { return nil }
            let alpha = values.count > 3 ? min(1, max(0, words[3].hasSuffix("%") ? values[3] / 100 : values[3])) : 1
            if match.output.1 == "rgb" { return (hex(zip(words, values).map { $0.hasSuffix("%") ? $1 * 2.55 : $1 }), alpha) }
            let (hue, strength, light) = (values[0], values[1] / 100, values[2] / 100), reach = strength * min(light, 1 - light)
            return (hex([0.0, 8, 4].map { step in
                let place = (step + hue / 30).truncatingRemainder(dividingBy: 12)
                return 255 * (light - reach * max(-1, min(place - 3, 9 - place, 1)))
            }), alpha)
        }
        return names[text].map { ("#" + $0, 1) }
    }

    /// The names that drawing apps and people write.
    private static let names: [String: String] = [
        "black": "000000", "white": "FFFFFF", "red": "FF0000", "green": "008000", "blue": "0000FF", "yellow": "FFFF00", "cyan": "00FFFF", "aqua": "00FFFF",
        "magenta": "FF00FF", "fuchsia": "FF00FF", "gray": "808080", "grey": "808080", "silver": "C0C0C0", "maroon": "800000", "olive": "808000", "lime": "00FF00",
        "teal": "008080", "navy": "000080", "purple": "800080", "orange": "FFA500", "pink": "FFC0CB", "hotpink": "FF69B4", "deeppink": "FF1493", "crimson": "DC143C",
        "tomato": "FF6347", "coral": "FF7F50", "salmon": "FA8072", "gold": "FFD700", "khaki": "F0E68C", "violet": "EE82EE", "orchid": "DA70D6", "plum": "DDA0DD",
        "indigo": "4B0082", "rebeccapurple": "663399", "lavender": "E6E6FA", "skyblue": "87CEEB", "deepskyblue": "00BFFF", "dodgerblue": "1E90FF", "royalblue": "4169E1",
        "steelblue": "4682B4", "turquoise": "40E0D0", "aquamarine": "7FFFD4", "springgreen": "00FF7F", "limegreen": "32CD32", "forestgreen": "228B22", "darkgreen": "006400",
        "brown": "A52A2A", "chocolate": "D2691E", "sienna": "A0522D", "tan": "D2B48C", "beige": "F5F5DC", "ivory": "FFFFF0", "darkred": "8B0000", "darkblue": "00008B",
        "darkgray": "A9A9A9", "darkgrey": "A9A9A9", "lightgray": "D3D3D3", "lightgrey": "D3D3D3", "dimgray": "696969", "dimgrey": "696969", "slategray": "708090",
        "firebrick": "B22222", "mistyrose": "FFE4E1", "lightpink": "FFB6C1", "lightblue": "ADD8E6", "lightyellow": "FFFFE0", "lightgreen": "90EE90",
    ]
}

// MARK: - Path data

/// The `d` of a path. As the standard says, a path with a mistake is drawn up to it.
enum SVGPathData {
    struct Scanner {
        private let letters: [Character]
        private var place = 0

        init(_ text: some StringProtocol) { letters = Array(text) }

        private var next: Character? { place < letters.count ? letters[place] : nil }

        private mutating func skip() { while let letter = next, letter.isWhitespace || letter == "," { place += 1 } }

        mutating func command() -> Character? {
            skip()
            guard let letter = next, letter.isLetter else { return nil }
            place += 1
            return letter
        }

        /// `.5.5` and `1-2` are two numbers each.
        mutating func number() -> Double? {
            skip()
            let start = place
            var hasDigit = false, hasPoint = false
            if next == "-" || next == "+" { place += 1 }
            while let letter = next {
                if letter.isASCII, letter.isNumber { hasDigit = true } else if letter == ".", !hasPoint { hasPoint = true } else { break }
                place += 1
            }
            guard hasDigit else {
                place = start
                return nil
            }
            let end = place
            if next == "e" || next == "E" {
                place += 1
                if next == "-" || next == "+" { place += 1 }
                let digits = place
                while let letter = next, letter.isASCII, letter.isNumber { place += 1 }
                if place == digits { place = end }
            }
            return Double(String(letters[start..<place])).flatMap { $0.isFinite && abs($0) < 1e7 ? $0 : nil }
        }

        /// The flags of an arc can stand without anything between them.
        mutating func flag() -> Bool? {
            skip()
            guard let letter = next, letter == "0" || letter == "1" else { return nil }
            place += 1
            return letter == "1"
        }
    }

    static func path(_ text: String) -> CGPath? {
        var scanner = Scanner(text), path = CGMutablePath(), current = CGPoint.zero, start = CGPoint.zero
        /// The last control point, for `S` and `T`.
        var cubic: CGPoint?, quadratic: CGPoint?, command: Character = " "
        while true {
            if let next = scanner.command() { command = next } else if command == " " || command.lowercased() == "z" { break }
            let isRelative = command.isLowercase, base = isRelative ? current : .zero
            func point() -> CGPoint? {
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                return CGPoint(x: base.x + x, y: base.y + y)
            }
            func mirrored(_ control: CGPoint?) -> CGPoint { control.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current }
            var lastCubic: CGPoint?, lastQuadratic: CGPoint?
            guard !path.isEmpty || command.lowercased() == "m" else { break }
            switch command.lowercased() {
            case "m":
                guard let to = point() else { return finished(path) }
                path.move(to: to)
                (current, start) = (to, to)
                // More points after a move are lines.
                command = isRelative ? "l" : "L"
            case "l":
                guard let to = point() else { return finished(path) }
                path.addLine(to: to)
                current = to
            case "h":
                guard let x = scanner.number() else { return finished(path) }
                current.x = base.x + x
                path.addLine(to: current)
            case "v":
                guard let y = scanner.number() else { return finished(path) }
                current.y = base.y + y
                path.addLine(to: current)
            case "c", "s":
                guard let first = command.lowercased() == "c" ? point() : mirrored(cubic), let second = point(), let to = point() else { return finished(path) }
                path.addCurve(to: to, control1: first, control2: second)
                (current, lastCubic) = (to, second)
            case "q", "t":
                guard let control = command.lowercased() == "q" ? point() : mirrored(quadratic), let to = point() else { return finished(path) }
                path.addQuadCurve(to: to, control: control)
                (current, lastQuadratic) = (to, control)
            case "a":
                guard let rx = scanner.number(), let ry = scanner.number(), let turn = scanner.number(), let isLarge = scanner.flag(), let isClockwise = scanner.flag(), let to = point()
                else { return finished(path) }
                addArc(path, from: current, to: to, rx: abs(rx), ry: abs(ry), turn: turn * .pi / 180, isLarge: isLarge, isClockwise: isClockwise)
                current = to
            case "z":
                path.closeSubpath()
                current = start
            default: return finished(path)
            }
            (cubic, quadratic) = (lastCubic, lastQuadratic)
        }
        return finished(path)
    }

    private static func finished(_ path: CGPath) -> CGPath? { path.isEmpty ? nil : path }

    /// An arc between two points as curves of at most a quarter of a turn (appendix B.2.4 of SVG 2).
    private static func addArc(
        _ path: CGMutablePath, from: CGPoint, to: CGPoint, rx: Double, ry: Double, turn: Double, isLarge: Bool, isClockwise: Bool
    ) {
        guard from != to else { return }
        guard rx > 0, ry > 0 else { return path.addLine(to: to) }
        let (c, s) = (cos(turn), sin(turn)), half = CGPoint(x: (from.x - to.x) / 2, y: (from.y - to.y) / 2)
        let x = c * half.x + s * half.y, y = c * half.y - s * half.x, needed = x * x / (rx * rx) + y * y / (ry * ry)
        // Radii that are too small to reach both points grow until they do.
        let grown = max(1, needed.squareRoot()), a = rx * grown, b = ry * grown
        let part = max(0, (a * a * b * b - a * a * y * y - b * b * x * x) / (a * a * y * y + b * b * x * x)).squareRoot() * (isLarge == isClockwise ? -1 : 1)
        let cx = part * a * y / b, cy = -part * b * x / a
        let center = CGPoint(x: c * cx - s * cy + (from.x + to.x) / 2, y: s * cx + c * cy + (from.y + to.y) / 2)
        let first = atan2((y - cy) / b, (x - cx) / a)
        var sweep = atan2((-y - cy) / b, (-x - cx) / a) - first
        if isClockwise, sweep < 0 { sweep += 2 * .pi } else if !isClockwise, sweep > 0 { sweep -= 2 * .pi }
        func place(_ angle: Double, _ along: Double = 0) -> CGPoint {
            let x = a * (cos(angle) - along * sin(angle)), y = b * (sin(angle) + along * cos(angle))
            return CGPoint(x: center.x + c * x - s * y, y: center.y + s * x + c * y)
        }
        let count = max(1, Int((abs(sweep) / (.pi / 2)).rounded(.up))), step = sweep / Double(count), reach = 4 / 3 * tan(step / 4)
        for number in 0..<count {
            let start = first + Double(number) * step, end = start + step
            path.addCurve(to: number == count - 1 ? to : place(end), control1: place(start, reach), control2: place(end, -reach))
        }
    }
}
