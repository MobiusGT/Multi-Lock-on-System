import CoreGraphics
import Foundation
import ImageIO

public enum KaraokeImageError: Error, Equatable, LocalizedError, Sendable {
    case unsupported, tooLarge, empty, tooDetailed

    public var errorDescription: String? {
        switch self {
        case .unsupported: "This file can’t be read as a PNG, WebP or JPEG picture."
        case .tooLarge: "This picture is too large. Choose one below 40 MB and 16,000 pixels."
        case .empty: "Nothing of this picture is left. Lower Remove Background, or choose a picture with a visible subject."
        case .tooDetailed: "This picture has too many small parts for an icon. Choose a simpler one."
        }
    }
}

// MARK: - 19l A picture as an icon

/// Turns a PNG, WebP or JPEG picture into a `CompositeVectorIcon`, with nothing but ImageIO and Core Graphics. The same picture with the
/// same options always gives the same icon.
///
/// A smooth trace is for logos, emblems and drawings with flat colors: a few colors, their outlines (marching squares), and fewer
/// points (Douglas and Peucker) with curves between them. Pixel art becomes one rectangle for each run of squares, so its edges stay hard.
public enum KaraokeImageVectorImporter {
    public static let maxBytes = 40 * 1_024 * 1_024
    public static let maxPixels = 16_000
    /// A picture up to this size is taken for pixel art.
    public static let spriteSide = 48
    /// The longest side of the picture that is traced.
    static let canvasSides = 64.0...128.0
    /// How much of a picture is read, before its empty edges are cut off.
    static let readSide = 256
    /// 19q: the most that is read of a picture with wide empty edges. 16 MB for a moment.
    static let maxReadSide = 2_048

    public enum Mode: String, CaseIterable, Codable, Sendable { case smooth, pixel }

    public struct Options: Equatable, Hashable, Sendable {
        public static let colorRange = 2...CompositeVectorIcon.maxLayers
        public static let backgroundRange = 0.0...0.4

        public var mode: Mode
        public var colorCount: Int
        /// From 0, very smooth, to 1, close to every edge.
        public var detail: Double
        /// How far a color may be from the one in the corners and still be background, for a picture without transparency. 0 keeps all of it.
        public var background: Double

        public init(mode: Mode = .smooth, colorCount: Int = 6, detail: Double = 0.6, background: Double = 0.1) {
            (self.mode, self.colorCount, self.detail, self.background) = (mode, colorCount, detail, background)
        }

        var safe: Self {
            func clamped(_ value: Double, _ range: ClosedRange<Double>, _ usual: Double) -> Double { value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : usual }
            return Self(
                mode: mode, colorCount: min(max(colorCount, Self.colorRange.lowerBound), Self.colorRange.upperBound), detail: clamped(detail, 0...1, 0.6),
                background: clamped(background, Self.backgroundRange, 0)
            )
        }
    }

    /// A picture that was read once, so a slider does not read the file again.
    public struct Source: Equatable, Sendable {
        public let name: String
        /// Of the file.
        public let width: Int
        public let height: Int
        /// Whether no part of it can be seen through, so a background can be removed.
        public let isOpaque: Bool
        /// Pixel art that was made larger is here at its own size.
        let sprite: Raster
        let picture: Raster

        /// Pixel art when it is small, and what usually fits.
        public var suggested: Options {
            let isSprite = max(sprite.width, sprite.height) <= KaraokeImageVectorImporter.spriteSide
            return Options(mode: isSprite ? .pixel : .smooth, colorCount: isSprite ? 12 : 6, background: isOpaque ? 0.1 : 0)
        }
    }

    // MARK: Reading

    /// - Parameter name: The name of the file, which the icon gets too.
    public static func source(from data: Data, name: String) throws -> Source {
        guard data.count <= maxBytes else { throw KaraokeImageError.tooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary), CGImageSourceGetCount(source) > 0,
              let type = CGImageSourceGetType(source) as String?, ["public.png", "public.jpeg", "org.webmproject.webp"].contains(type),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let width = facts[kCGImagePropertyPixelWidth] as? Int,
              let height = facts[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { throw KaraokeImageError.unsupported }
        guard max(width, height) <= maxPixels else { throw KaraokeImageError.tooLarge }
        /// ImageIO makes the picture smaller as it reads it, so a very large one never takes its full size in memory.
        func image(_ side: Int) -> CGImage? {
            CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: side,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        }
        guard let picture = image(readSide).flatMap({ Raster($0) }) else { throw KaraokeImageError.unsupported }
        let isOpaque = picture.isOpaque
        // Pixel art is often shared at many times its size. Only its own size shows where the squares are.
        let sprite = max(width, height) <= 1_024 ? image(max(width, height)).flatMap { Raster($0) }?.atOwnSize() : nil
        return Source(name: name, width: width, height: height, isOpaque: isOpaque, sprite: sprite ?? picture, picture: withoutPadding(picture, of: max(width, height)) { image($0).flatMap { Raster($0) } })
    }

    /// 19q: a small subject in the middle of a large transparent picture would have only a few pixels left. So its empty edges are cut off
    /// first, and what is left is read again as large as any other picture. Its icon then ends where its paint ends, which is what a guide
    /// lands with.
    private static func withoutPadding(_ picture: Raster, of side: Int, read: (Int) -> Raster?) -> Raster {
        guard let cut = picture.trimmed(), max(cut.width, cut.height) < max(picture.width, picture.height) else { return picture }
        let share = Double(max(cut.width, cut.height)) / Double(max(picture.width, picture.height)), wanted = min(side, maxReadSide, Int((Double(readSide) / share).rounded(.up)))
        guard wanted > readSide, let large = read(wanted)?.trimmed() else { return cut }
        return large
    }

    // MARK: Converting

    /// The icon, always within its limits, and what had to change for that.
    public static func icon(from source: Source, options: Options) throws -> KaraokeSVGImporter.Imported {
        let options = options.safe
        return try options.mode == .pixel ? sprite(source, options) : trace(source, options)
    }

    private static func trace(_ source: Source, _ options: Options) throws -> KaraokeSVGImporter.Imported {
        var picture = source.picture
        if source.isOpaque { picture.removeBackground(options.background) }
        guard let cut = picture.trimmed() else { throw KaraokeImageError.empty }
        let side = canvasSides.lowerBound + (canvasSides.upperBound - canvasSides.lowerBound) * options.detail
        let canvas = try cut.scaled(toFit: Int(side.rounded()))
        try Task.checkCancellation()
        var indexed = Indexed(canvas, colors: options.colorCount, isExact: false)
        indexed.removeSpecks(smallerThan: Int((2 + 14 * (1 - options.detail)).rounded()))
        let tolerance = 0.25 + 1.25 * (1 - options.detail) // grid: ok pixels of the traced picture, not layout
        var found: [(hex: String, outline: VectorOutline)] = []
        for (hex, mask) in indexed.stack() {
            try Task.checkCancellation()
            let outline = VectorOutline(contours: MarchingSquares.contours(mask, width: indexed.width, height: indexed.height)).simplified(tolerance)
            // A line that is thinner than the grid has no outline.
            if !outline.contours.isEmpty { found.append((hex, outline)) }
        }
        // What is left of the points makes edges round, the large areas first.
        var room = CompositeVectorIcon.maxVertices - found.reduce(0) { $0 + $1.outline.vertexCount }
        let areas = found.map { CompositeVectorIcon.Area(path: $0.outline.smoothed(&room).path, colorHex: $0.hex, opacity: 1) }
        guard let fitted = CompositeVectorIcon.fitted(name: source.name, areas: areas) else { throw KaraokeImageError.empty }
        return KaraokeSVGImporter.Imported(icon: fitted.icon, notes: fitted.notes)
    }

    private static func sprite(_ source: Source, _ options: Options) throws -> KaraokeSVGImporter.Imported {
        var sprite = source.sprite, notes: [String] = []
        if source.isOpaque { sprite.removeBackground(options.background) }
        guard var cut = sprite.trimmed() else { throw KaraokeImageError.empty }
        if max(cut.width, cut.height) > spriteSide {
            notes.append("It was made \(spriteSide) pixels wide, the most for pixel art.")
            cut = try cut.scaled(toFit: spriteSide, isSmooth: false)
        }
        // Fewer colors have longer runs. When that is not enough, squares become larger.
        while true {
            for colors in stride(from: options.colorCount, through: 2, by: -1) {
                try Task.checkCancellation()
                let indexed = Indexed(cut, colors: colors, isExact: true), layers = layers(indexed)
                guard layers.reduce(0, { $0 + $1.vertexCount }) <= CompositeVectorIcon.maxVertices, let icon = CompositeVectorIcon(name: source.name, layers: layers) else { continue }
                if colors < options.colorCount, indexed.wanted > colors { notes.append("It has \(colors) colors, so it stays below \(CompositeVectorIcon.maxVertices) points.") }
                return KaraokeSVGImporter.Imported(icon: icon, notes: notes)
            }
            guard max(cut.width, cut.height) > 12 else { throw KaraokeImageError.tooDetailed }
            cut = try cut.scaled(toFit: max(8, max(cut.width, cut.height) * 3 / 4), isSmooth: false)
            if !notes.contains(where: { $0.hasPrefix("Its squares") }) { notes.append("Its squares are larger, so it stays below \(CompositeVectorIcon.maxVertices) points.") }
        }
    }

    /// Whole numbers for every corner, because a square that is cut in the middle of a point gets a soft edge.
    private static func layers(_ indexed: Indexed) -> [CompositeVectorIcon.Layer] {
        let cell = max(1, CompositeVectorIcon.side / max(indexed.width, indexed.height)), left = -(indexed.width * cell) / 2, top = -(indexed.height * cell) / 2
        return indexed.stack().compactMap { hex, mask in
            let rows = (0..<indexed.height).map { Array(mask[($0 * indexed.width)..<(($0 + 1) * indexed.width)]) }
            let contours = KaraokePixelRuns.rectangles(rows).map { run in
                func corner(_ x: Int, _ y: Int) -> CGPoint { CGPoint(x: left + x * cell, y: top + y * cell) }
                return VectorOutline.Contour(start: corner(run.x, run.y), steps: [
                    .line(corner(run.x + run.width, run.y)), .line(corner(run.x + run.width, run.y + run.height)), .line(corner(run.x, run.y + run.height)),
                ])
            }
            return CompositeVectorIcon.Layer(VectorOutline(contours: contours), colorHex: hex, opacity: 1)
        }
    }
}

// MARK: - Round edges

extension VectorOutline {
    /// Curves in place of lines, through the same points. A corner of 45 degrees or more stays a corner.
    /// - Parameter room: How many points this may add. The largest contours come first, and what is left is for the next outline.
    func smoothed(_ room: inout Int) -> Self {
        var contours = contours
        for place in contours.indices.sorted(by: { (contours[$0].size, $1) > (contours[$1].size, $0) }) {
            guard let round = contours[place].smoothed, round.vertexCount - contours[place].vertexCount <= room else { continue }
            room -= round.vertexCount - contours[place].vertexCount
            contours[place] = round
        }
        return Self(contours: contours)
    }
}

private extension VectorOutline.Contour {
    /// Nil when it has nothing but corners.
    var smoothed: Self? {
        var points = corners
        if points.last == points.first { points.removeLast() }
        guard points.count >= 5 else { return nil }
        let count = points.count
        /// How a curve goes through each point: a way to the next one, as long as the shorter of its two sides lets it be. Nil for a corner.
        let ways: [CGVector?] = points.indices.map { place in
            let (before, here, after) = (points[(place + count - 1) % count], points[place], points[(place + 1) % count])
            let (one, two) = (CGVector(dx: here.x - before.x, dy: here.y - before.y), CGVector(dx: after.x - here.x, dy: after.y - here.y))
            let (first, second) = (hypot(one.dx, one.dy), hypot(two.dx, two.dy))
            guard first > 0, second > 0, (0.72...0.9986).contains((one.dx * two.dx + one.dy * two.dy) / (first * second)) else { return nil } // grid: ok the cosines of 44 and 3 degrees
            // Closer to the direction of the shorter side, as on a circle.
            let sum = CGVector(dx: one.dx / first * second + two.dx / second * first, dy: one.dy / first * second + two.dy / second * first), length = hypot(sum.dx, sum.dy), reach = min(first, second) / 3
            return CGVector(dx: sum.dx / length * reach, dy: sum.dy / length * reach)
        }
        guard ways.contains(where: { $0 != nil }) else { return nil }
        return Self(start: points[0], steps: points.indices.map { place in
            let next = (place + 1) % count, (from, to) = (points[place], points[next])
            guard ways[place] != nil || ways[next] != nil else { return .line(to) }
            let side = CGVector(dx: (to.x - from.x) / 3, dy: (to.y - from.y) / 3), (out, into) = (ways[place] ?? side, ways[next] ?? side)
            return .curve(CGPoint(x: from.x + out.dx, y: from.y + out.dy), CGPoint(x: to.x - into.dx, y: to.y - into.dy), to)
        })
    }
}

// MARK: - Pixels

/// Red, green, blue and alpha of every pixel, not multiplied.
struct Raster: Equatable, Sendable {
    private(set) var width: Int
    private(set) var height: Int
    private(set) var bytes: [UInt8]

    init(width: Int, height: Int, bytes: [UInt8]) { (self.width, self.height, self.bytes) = (width, height, bytes) }

    init?(_ image: CGImage) { self.init(image, width: image.width, height: image.height, isSmooth: false) }

    private init?(_ image: CGImage, width: Int, height: Int, isSmooth: Bool) {
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            context.interpolationQuality = isSmooth ? .high : .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return nil }
        for place in stride(from: 0, to: bytes.count, by: 4) where bytes[place + 3] < 255 && bytes[place + 3] > 0 {
            let alpha = Int(bytes[place + 3])
            for part in place..<(place + 3) { bytes[part] = UInt8(min(255, (Int(bytes[part]) * 255 + alpha / 2) / alpha)) }
        }
        self.init(width: width, height: height, bytes: bytes)
    }

    var isOpaque: Bool { stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] >= 250 } }

    func alpha(_ place: Int) -> UInt8 { bytes[place * 4 + 3] }
    func color(_ place: Int) -> SIMD3<Double> { SIMD3(Double(bytes[place * 4]), Double(bytes[place * 4 + 1]), Double(bytes[place * 4 + 2])) }

    /// From 0 for the same color to 1 for black and white.
    static func distance(_ one: SIMD3<Double>, _ other: SIMD3<Double>) -> Double {
        let gap = one - other
        return ((gap * gap).sum() / 3).squareRoot() / 255
    }

    /// Pixel art that was made larger, at its own size again: each square is one pixel. Everything else stays as it is.
    func atOwnSize() -> Raster {
        let pixels = bytes.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) }
        // Colors can only change where a new square starts, so the size of a square divides all of these places.
        var cell = 0
        func add(_ place: Int) {
            var (one, other) = (cell, place)
            while other != 0 { (one, other) = (other, one % other) }
            cell = one
        }
        add(width)
        add(height)
        for y in 0..<height {
            for x in 0..<width where cell > 1 {
                let place = y * width + x
                if x > 0, pixels[place] != pixels[place - 1] { add(x) }
                if y > 0, pixels[place] != pixels[place - width] { add(y) }
            }
            if cell <= 1 { return self }
        }
        guard cell > 1, width / cell >= 4 || height / cell >= 4 else { return self }
        var small: [UInt8] = []
        for y in stride(from: 0, to: height, by: cell) { for x in stride(from: 0, to: width, by: cell) { small += bytes[((y * width + x) * 4)..<((y * width + x) * 4 + 4)] } }
        return Raster(width: width / cell, height: height / cell, bytes: small)
    }

    /// Makes everything transparent that is connected to the edge of the picture and has the color of its corners.
    mutating func removeBackground(_ threshold: Double) {
        guard threshold > 0, width > 2, height > 2 else { return }
        let corners = [0, width - 1, (height - 1) * width, height * width - 1].map(color)
        // The color that most corners have. An odd one belongs to the subject.
        let counts = corners.map { corner in corners.count { Self.distance(corner, $0) <= max(threshold, 0.05) } }
        guard let most = counts.max(), most >= 2, let first = counts.firstIndex(of: most) else { return }
        let alike = corners.filter { Self.distance(corners[first], $0) <= max(threshold, 0.05) }, background = alike.reduce(.zero, +) / Double(alike.count)
        func isBackground(_ place: Int) -> Bool { alpha(place) > 0 && Self.distance(color(place), background) <= threshold }
        var open = (0..<width).flatMap { [$0, (height - 1) * width + $0] } + (0..<height).flatMap { [$0 * width, $0 * width + width - 1] }
        while let place = open.popLast() {
            guard isBackground(place) else { continue }
            bytes[place * 4 + 3] = 0
            let x = place % width, y = place / width
            if x > 0 { open.append(place - 1) }
            if x < width - 1 { open.append(place + 1) }
            if y > 0 { open.append(place - width) }
            if y < height - 1 { open.append(place + width) }
        }
    }

    /// Without its empty edges. Nil when nothing can be seen.
    func trimmed() -> Raster? {
        var (left, right, top, bottom) = (width, -1, height, -1)
        for y in 0..<height { for x in 0..<width where alpha(y * width + x) >= 128 { (left, right, top, bottom) = (min(left, x), max(right, x), min(top, y), max(bottom, y)) } }
        guard right >= left, bottom >= top else { return nil }
        let rows = (top...bottom).flatMap { y in bytes[((y * width + left) * 4)..<((y * width + right + 1) * 4)] }
        return Raster(width: right - left + 1, height: bottom - top + 1, bytes: Array(rows))
    }

    /// The same picture with this longest side.
    func scaled(toFit side: Int, isSmooth: Bool = true) throws -> Raster {
        let scale = Double(side) / Double(max(width, height)), size = (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
        guard size != (width, height) else { return self }
        guard let image, let scaled = Raster(image, width: size.0, height: size.1, isSmooth: isSmooth) else { throw KaraokeImageError.unsupported }
        return scaled
    }

    private var image: CGImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        )
    }
}

/// A picture with a number for the color of each pixel, and -1 where there is none.
struct Indexed: Sendable {
    let width: Int
    let height: Int
    private(set) var places: [Int]
    private(set) var palette: [SIMD3<Double>]
    /// How many colors the picture has, or one more than `colors` when it has more.
    private(set) var wanted: Int

    /// - Parameter isExact: Whether every pixel counts, as in pixel art. Otherwise the soft edges between two areas give no color.
    init(_ raster: Raster, colors: Int, isExact: Bool) {
        (width, height) = (raster.width, raster.height)
        let solid = (0..<(raster.width * raster.height)).filter { raster.alpha($0) >= 128 }
        var counts: [SIMD3<Double>: Double] = [:]
        for place in solid { counts[raster.color(place), default: 0] += 1 }
        wanted = min(colors + 1, counts.count)
        if counts.count > colors {
            let flat = isExact ? solid : solid.filter { Self.isFlat(raster, $0) }
            if !isExact, flat.count * 5 >= solid.count {
                counts = [:]
                for place in flat { counts[raster.color(place), default: 0] += 1 }
            }
            palette = Self.palette(counts, colors)
        } else {
            palette = counts.sorted { Self.isBefore($0, $1) }.map(\.key)
        }
        places = Array(repeating: -1, count: raster.width * raster.height)
        for place in solid { places[place] = Self.nearest(raster.color(place), palette) }
    }

    /// The same order every time, for a dictionary has none.
    private static func isBefore(_ one: (key: SIMD3<Double>, value: Double), _ other: (key: SIMD3<Double>, value: Double)) -> Bool {
        (one.value, one.key.x, one.key.y, one.key.z) > (other.value, other.key.x, other.key.y, other.key.z)
    }

    private static func nearest(_ color: SIMD3<Double>, _ palette: [SIMD3<Double>]) -> Int {
        var best = 0, least = Double.infinity
        for (number, other) in palette.enumerated() {
            let gap = color - other, distance = (gap * gap).sum()
            if distance < least { (best, least) = (number, distance) }
        }
        return best
    }

    /// Whether a pixel is in the middle of an area.
    private static func isFlat(_ raster: Raster, _ place: Int) -> Bool {
        let x = place % raster.width, y = place / raster.width, color = raster.color(place)
        return [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)].allSatisfy { x, y in
            guard x >= 0, y >= 0, x < raster.width, y < raster.height, raster.alpha(y * raster.width + x) >= 128 else { return false }
            return Raster.distance(color, raster.color(y * raster.width + x)) < 0.05
        }
    }

    /// Median cut, and then a few rounds of k-means that move each color into the middle of its pixels.
    private static func palette(_ counts: [SIMD3<Double>: Double], _ colors: Int) -> [SIMD3<Double>] {
        let samples = counts.sorted { isBefore($0, $1) }.map { (color: $0.key, count: $0.value) }
        func range(_ box: [(color: SIMD3<Double>, count: Double)]) -> (axis: Int, width: Double) {
            (0..<3).map { axis in (axis, (box.map { $0.color[axis] }.max() ?? 0) - (box.map { $0.color[axis] }.min() ?? 0)) }.max { $0.1 < $1.1 } ?? (0, 0)
        }
        var boxes = [samples]
        while boxes.count < colors {
            // The box whose colors differ most, where many pixels count a little more.
            let scores = boxes.map { box in box.count < 2 ? 0 : range(box).width * pow(box.reduce(0) { $0 + $1.count }, 0.25) }
            guard let most = scores.max(), most > 0, let place = scores.firstIndex(of: most) else { break }
            let axis = range(boxes[place]).axis, box = boxes[place].sorted { ($0.color[axis], $0.color.x, $0.color.y, $0.color.z) < ($1.color[axis], $1.color.x, $1.color.y, $1.color.z) }
            let half = box.reduce(0) { $0 + $1.count } / 2
            var sum = 0.0, cut = 0
            while cut < box.count - 1, sum + box[cut].count <= half || cut == 0 { (sum, cut) = (sum + box[cut].count, cut + 1) }
            boxes[place] = Array(box[..<cut])
            boxes.append(Array(box[cut...]))
        }
        func middle(_ box: [(color: SIMD3<Double>, count: Double)]) -> SIMD3<Double> { box.reduce(.zero) { $0 + $1.color * $1.count } / max(1, box.reduce(0) { $0 + $1.count }) }
        var palette = boxes.map(middle)
        for _ in 0..<8 {
            var groups = Array(repeating: [(color: SIMD3<Double>, count: Double)](), count: palette.count)
            for sample in samples { groups[nearest(sample.color, palette)].append(sample) }
            let next = zip(groups, palette).map { $0.isEmpty ? $1 : middle($0) }
            if next == palette { break }
            palette = next
        }
        // Two colors that nobody can tell apart are one.
        return palette.reduce(into: []) { kept, color in if !kept.contains(where: { Raster.distance($0, color) < 0.02 }) { kept.append(color) } }
    }

    /// Gives small areas the color of what is around them, and removes those that stand alone.
    mutating func removeSpecks(smallerThan size: Int) {
        var isSeen = Array(repeating: false, count: places.count)
        for start in places.indices where places[start] >= 0 && !isSeen[start] {
            let color = places[start]
            var area = [start], next = 0, around: [Int: Int] = [:]
            isSeen[start] = true
            while next < area.count {
                let place = area[next], x = place % width, y = place / width
                next += 1
                for (x, y) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] {
                    guard x >= 0, y >= 0, x < width, y < height else { continue }
                    let other = y * width + x
                    if places[other] == color {
                        if !isSeen[other] { isSeen[other] = true; area.append(other) }
                    } else {
                        around[places[other], default: 0] += 1
                    }
                }
            }
            guard area.count < size, let neighbor = around.max(by: { ($0.value, $0.key) < ($1.value, $1.key) })?.key else { continue }
            for place in area { places[place] = neighbor }
        }
    }

    /// The colors with the area that each covers, the largest first. A color also covers everything that is painted on top of it later, so
    /// no gap shows between two of them.
    func stack() -> [(hex: String, mask: [Bool])] {
        var counts = Array(repeating: 0, count: palette.count)
        for place in places where place >= 0 { counts[place] += 1 }
        let order = palette.indices.filter { counts[$0] > 0 }.sorted { (counts[$0], $1) > (counts[$1], $0) }
        var rank = Array(repeating: 0, count: palette.count)
        for (number, color) in order.enumerated() { rank[color] = number }
        return order.enumerated().map { number, color in
            let hex = "#" + (0..<3).map { String(format: "%02X", Int(min(255, max(0, palette[color][$0])).rounded())) }.joined()
            return (hex, places.map { $0 >= 0 && rank[$0] >= number })
        }
    }
}

// MARK: - Outlines

/// Runs of squares, and those of the next rows that are exactly below them.
enum KaraokePixelRuns {
    struct Run: Equatable { var x, y, width, height: Int }

    static func rectangles(_ rows: [[Bool]]) -> [Run] {
        var runs: [Run] = [], open: [Int] = []
        for (y, row) in rows.enumerated() {
            var next: [Int] = [], x = 0
            while x < row.count {
                guard row[x] else { x += 1; continue }
                let start = x
                while x < row.count, row[x] { x += 1 }
                if let above = open.first(where: { runs[$0].x == start && runs[$0].width == x - start }) {
                    runs[above].height += 1
                    next.append(above)
                } else {
                    runs.append(Run(x: start, y: y, width: x - start, height: 1))
                    next.append(runs.count - 1)
                }
            }
            open = next
        }
        return runs
    }
}

/// The outlines of an area of pixels. What is inside is on the left of each, so holes run the other way than what is around them.
enum MarchingSquares {
    static func contours(_ mask: [Bool], width: Int, height: Int) -> [VectorOutline.Contour] {
        // A little softer, so the outline finds its way between the steps of the pixels.
        func inside(_ x: Int, _ y: Int) -> Double { x >= 0 && y >= 0 && x < width && y < height && mask[y * width + x] ? 1 : 0 }
        let wide = width + 2, high = height + 2
        var field = [Double](repeating: 0, count: wide * high)
        for y in 0..<high {
            for x in 0..<wide {
                let (px, py) = (x - 1, y - 1)
                field[y * wide + x] = (4 * inside(px, py) + inside(px - 1, py) + inside(px + 1, py) + inside(px, py - 1) + inside(px, py + 1)) / 8
            }
        }
        // An edge between two pixels has a number: the one to the right of a pixel, or the one below it.
        func right(_ x: Int, _ y: Int) -> Int { 2 * (y * wide + x) }
        func below(_ x: Int, _ y: Int) -> Int { 2 * (y * wide + x) + 1 }
        let level = 0.45
        func cross(_ one: Double, _ other: Double) -> Double { min(0.95, max(0.05, (level - one) / (other - one))) }
        func point(_ edge: Int) -> CGPoint {
            let x = edge / 2 % wide, y = edge / 2 / wide, one = field[edge / 2]
            return edge.isMultiple(of: 2) ? CGPoint(x: Double(x) + cross(one, field[edge / 2 + 1]), y: Double(y)) : CGPoint(x: Double(x), y: Double(y) + cross(one, field[edge / 2 + wide]))
        }
        var next: [Int: Int] = [:]
        for y in 0..<(high - 1) {
            for x in 0..<(wide - 1) {
                let values = [field[y * wide + x], field[y * wide + x + 1], field[(y + 1) * wide + x + 1], field[(y + 1) * wide + x]]
                let kind = values.enumerated().reduce(0) { $0 | ($1.element >= level ? 1 << $1.offset : 0) }
                let (top, side, bottom, left) = (right(x, y), below(x + 1, y), right(x, y + 1), below(x, y))
                let isFull = values.reduce(0, +) / 4 >= level
                // From one edge to another with the inside on the left.
                let ways: [(Int, Int)] = switch kind {
                case 1: [(left, top)]
                case 2: [(top, side)]
                case 3: [(left, side)]
                case 4: [(side, bottom)]
                case 5: isFull ? [(left, bottom), (side, top)] : [(left, top), (side, bottom)]
                case 6: [(top, bottom)]
                case 7: [(left, bottom)]
                case 8: [(bottom, left)]
                case 9: [(bottom, top)]
                case 10: isFull ? [(top, left), (bottom, side)] : [(top, side), (bottom, left)]
                case 11: [(bottom, side)]
                case 12: [(side, left)]
                case 13: [(side, top)]
                case 14: [(top, left)]
                default: []
                }
                for (from, to) in ways { next[from] = to }
            }
        }
        var contours: [VectorOutline.Contour] = []
        for start in next.keys.sorted() where next[start] != nil {
            var points: [CGPoint] = [], edge = start
            while let to = next.removeValue(forKey: edge) {
                points.append(point(edge))
                edge = to
            }
            if edge == start, points.count > 2 { contours.append(.init(start: points[0], steps: points.dropFirst().map { .line($0) })) }
        }
        return contours
    }
}
