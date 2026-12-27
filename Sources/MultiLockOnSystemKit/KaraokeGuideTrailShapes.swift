import CoreGraphics
import Foundation

// MARK: - 20g Shared geometry, pure \p1 glyphs & active-guide cloning for Bounce Guide Trails (R1–R80)

/// Shared per-hop inputs passed to all 80 extended bounce guide trail emitters.
struct KaraokeGuideTrailContext {
    let hops: [KaraokeGuideHopArc]
    let hop: KaraokeGuideHopArc
    let hopPosition: Int
    let isFirstHop: Bool
    let isLastHop: Bool
    let color: String
    let customColor: String?
    let opacity: Double
    let width: Double
    let layer: Int
    let engine: KaraokeEffectVariationEngine
    let guide: KaraokeGuideMotion
    let sungColor: String
    let limit: Int

    /// Picks a fallback hex color unless the user explicitly chose a custom `trackColorHex`.
    func palette(_ hex: String) -> String {
        customColor ?? ASSExporter.assColorCode(fromHex: hex) ?? color
    }

    /// Resolves a fixed secondary accent hex color.
    func accent(_ hex: String) -> String {
        ASSExporter.assColorCode(fromHex: hex) ?? color
    }
}

extension KaraokeGuideHopArc {
    /// Linearly interpolated point along the syllable contact baseline.
    func contactPoint(at share: Double) -> CGPoint {
        CGPoint(
            x: contactFrom.x + (contactTo.x - contactFrom.x) * share,
            y: contactFrom.y + (contactTo.y - contactFrom.y) * share
        )
    }

    /// Point on the syllable contact baseline directly beneath `point(at: share)` along the reading axis.
    func baselinePoint(at share: Double) -> CGPoint {
        let arc = point(at: share)
        if path.isEmpty { return contactPoint(at: share) }
        if isVertical {
            let dy = contactTo.y - contactFrom.y
            let prog = abs(dy) > 0.5 ? min(1, max(0, (arc.y - contactFrom.y) / dy)) : share
            return CGPoint(x: contactFrom.x + (contactTo.x - contactFrom.x) * prog, y: arc.y)
        } else {
            let dx = contactTo.x - contactFrom.x
            let prog = abs(dx) > 0.5 ? min(1, max(0, (arc.x - contactFrom.x) / dx)) : share
            return CGPoint(x: arc.x, y: contactFrom.y + (contactTo.y - contactFrom.y) * prog)
        }
    }

    /// Grounded trajectory hugging the contact baseline directly under the guide while still reflecting the active movement path.
    func lowPathPoint(at share: Double, blend: Double = 0.35) -> CGPoint {
        let arc = point(at: share), base = baselinePoint(at: share)
        return CGPoint(x: base.x + (arc.x - base.x) * blend, y: base.y + (arc.y - base.y) * blend)
    }

    /// Unit vector pointing "up" away from the text baseline (`-y` horizontally, `+x` vertically).
    var upVector: CGVector { isVertical ? CGVector(dx: 1, dy: 0) : CGVector(dx: 0, dy: -1) }

    /// Unit vector pointing along reading progression (`±x` horizontally, `±y` vertically).
    var alongVector: CGVector { isVertical ? CGVector(dx: 0, dy: direction) : CGVector(dx: direction, dy: 0) }

    /// Converts local `(along, up)` offsets into script-space offset vector.
    func offsetVector(along: Double, up: Double) -> CGVector {
        let a = alongVector, u = upVector
        return CGVector(dx: a.dx * along + u.dx * up, dy: a.dy * along + u.dy * up)
    }

    /// 20n: the size of a drawing along the text and away from it, in percent. A drawing of a column is not turned, so there the two change places.
    func stretch(along: Int, up: Int) -> String { isVertical ? "\\fscx\(up)\\fscy\(along)" : "\\fscx\(along)\\fscy\(up)" }

    /// Interpolates the guide's point, angle and scale along `path` (or defaults for Classic Hop).
    func frameState(at share: Double) -> (point: CGPoint, angle: Double, scale: CGSize) {
        if let first = path.first {
            let cs = Double(startCs) + Double(length) * share
            var a = first
            for b in path.dropFirst() {
                if cs <= Double(b.cs) {
                    let denom = max(1.0, Double(b.cs - a.cs))
                    let t = max(0, min(1, (cs - Double(a.cs)) / denom))
                    return (
                        CGPoint(x: a.point.x + (b.point.x - a.point.x) * t, y: a.point.y + (b.point.y - a.point.y) * t),
                        a.angle + (b.angle - a.angle) * t,
                        CGSize(
                            width: a.scale.width + (b.scale.width - a.scale.width) * t,
                            height: a.scale.height + (b.scale.height - a.scale.height) * t
                        )
                    )
                }
                a = b
            }
            return (a.point, a.angle, a.scale)
        }
        return (point(at: share), 0, CGSize(width: 1, height: 1))
    }

    /// Samples `steps + 1` points evenly along `point(at:)`.
    func sampledPoints(steps: Int) -> [CGPoint] {
        let count = max(2, steps)
        return (0...count).map { point(at: Double($0) / Double(count)) }
    }
}

/// Pure-Swift `\p1` vector contour primitives shared across `R1–R80`. All coordinates are finite and deterministic.
enum KaraokeGuideTrailShapes {
    /// Oriented polygon transformed from `(x, y)` local coordinates by `angle` (radians) and `scale`.
    static func orientedPolygon(center: CGPoint, local: [(Double, Double)], angle: Double, scale: Double = 1) -> [CGPoint] {
        let c = cos(angle), s = sin(angle)
        return local.map { (lx, ly) in
            let sx = lx * scale, sy = ly * scale
            return CGPoint(x: center.x + sx * c - sy * s, y: center.y + sx * s + sy * c)
        }
    }

    /// Oriented polygon expressed in `(along, up)` coordinates relative to `hop` so vertical columns orient naturally.
    static func alongUpPolygon(center: CGPoint, points: [(Double, Double)], hop: KaraokeGuideHopArc, scale: Double = 1) -> [CGPoint] {
        let a = hop.alongVector, u = hop.upVector
        return points.map { (al, up) in
            CGPoint(
                x: center.x + (a.dx * al + u.dx * up) * scale,
                y: center.y + (a.dy * al + u.dy * up) * scale
            )
        }
    }

    /// Closed uniform-thickness segment quad between two script-space points.
    static func segmentRibbon(from a: CGPoint, to b: CGPoint, halfWidth: Double) -> [CGPoint] {
        let dx = b.x - a.x, dy = b.y - a.y, len = hypot(dx, dy)
        let hw = max(0.75, halfWidth)
        guard len > 0.001 else {
            return [
                CGPoint(x: a.x - hw, y: a.y - hw), CGPoint(x: a.x + hw, y: a.y - hw),
                CGPoint(x: a.x + hw, y: a.y + hw), CGPoint(x: a.x - hw, y: a.y + hw),
            ]
        }
        let nx = -dy / len * hw, ny = dx / len * hw
        return [
            CGPoint(x: a.x + nx, y: a.y + ny), CGPoint(x: b.x + nx, y: b.y + ny),
            CGPoint(x: b.x - nx, y: b.y - ny), CGPoint(x: a.x - nx, y: a.y - ny),
        ]
    }

    /// Closed ribbon along a polyline with linearly tapered half-width.
    static func taperedRibbon(_ pts: [CGPoint], startHW: Double, endHW: Double) -> [CGPoint] {
        guard pts.count >= 2 else { return [] }
        let denom = Double(max(1, pts.count - 1))
        let widths = pts.indices.map { i in
            let t = Double(i) / denom
            return max(0.75, startHW + (endHW - startHW) * t)
        }
        return KaraokeLineAnimator.ribbonContour(pts, halfWidths: widths)
    }

    /// Ellipse polygon rotated by `angle` radians.
    static func ellipsePoints(center: CGPoint, rx: Double, ry: Double, angle: Double = 0, sides: Int = 12) -> [CGPoint] {
        let aRx = max(1, rx), aRy = max(1, ry), c = cos(angle), s = sin(angle)
        return (0..<max(4, sides)).map { i in
            let theta = Double(i) * 2 * .pi / Double(max(4, sides))
            let lx = cos(theta) * aRx, ly = sin(theta) * aRy
            return CGPoint(x: center.x + lx * c - ly * s, y: center.y + lx * s + ly * c)
        }
    }

    /// Hollow elliptical ring rendered as two winding-independent half-arc ribbon contours so libass always draws a clean ring.
    static func ringContours(center: CGPoint, rx: Double, ry: Double, thickness: Double, angle: Double = 0, segments: Int = 12) -> [[CGPoint]] {
        let half = max(4, segments / 2)
        let hw = max(0.8, thickness * 0.5)
        let c = cos(angle), s = sin(angle)
        func arc(from start: Double, to end: Double) -> [CGPoint] {
            let pts = (0...half).map { i -> CGPoint in
                let theta = start + (end - start) * Double(i) / Double(half)
                let lx = cos(theta) * max(1.5, rx), ly = sin(theta) * max(1.5, ry)
                return CGPoint(x: center.x + lx * c - ly * s, y: center.y + lx * s + ly * c)
            }
            return KaraokeLineAnimator.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))
        }
        return [arc(from: -0.05, to: .pi + 0.05), arc(from: .pi - 0.05, to: 2 * .pi + 0.05)]
    }

    /// Multi-point star polygon.
    static func starPoints(center: CGPoint, outerR: Double, innerR: Double, points: Int = 4, angle: Double = 0) -> [CGPoint] {
        let count = max(3, points)
        return (0..<(count * 2)).map { i in
            let r = i.isMultiple(of: 2) ? max(1.2, outerR) : max(0.6, innerR)
            let a = angle + Double(i) * .pi / Double(count)
            return CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
        }
    }

    /// Rotated diamond polygon.
    static func diamondPoints(center: CGPoint, halfW: Double, halfH: Double, angle: Double = 0) -> [CGPoint] {
        orientedPolygon(center: center, local: [(halfW, 0), (0, halfH), (-halfW, 0), (0, -halfH)], angle: angle)
    }

    /// Regular hexagon polygon.
    static func hexPoints(center: CGPoint, radius: Double, angle: Double = 0) -> [CGPoint] {
        let r = max(1.5, radius)
        return (0..<6).map { i in
            let a = angle + Double(i) * .pi / 3
            return CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
        }
    }

    /// Sharp graphic triangle polygon.
    static func trianglePoints(center: CGPoint, radius: Double, angle: Double = 0) -> [CGPoint] {
        let r = max(1.5, radius)
        return orientedPolygon(center: center, local: [(r * 1.15, 0), (-r * 0.85, r * 0.78), (-r * 0.85, -r * 0.78)], angle: angle)
    }

    /// 5-petal blossom contours around `center`.
    static func blossomContours(center: CGPoint, radius: Double, petals: Int = 5, angle: Double = 0) -> [[CGPoint]] {
        let n = max(3, petals), r = max(2, radius)
        return (0..<n).map { i in
            let a = angle + Double(i) * 2 * .pi / Double(n)
            let pCenter = CGPoint(x: center.x + cos(a) * r * 0.52, y: center.y + sin(a) * r * 0.52)
            return ellipsePoints(center: pCenter, rx: r * 0.48, ry: r * 0.30, angle: a, sides: 8)
        }
    }

    /// Twin-winged butterfly contours (`upper` + `lower` wings + slender body).
    static func butterflyContours(center: CGPoint, span: Double, angle: Double = 0) -> [[CGPoint]] {
        let s = max(3, span)
        let leftUpper = orientedPolygon(center: center, local: [(0, 0), (-s * 0.95, -s * 0.65), (-s * 1.05, s * 0.05), (-s * 0.25, s * 0.15)], angle: angle)
        let rightUpper = orientedPolygon(center: center, local: [(0, 0), (s * 0.95, -s * 0.65), (s * 1.05, s * 0.05), (s * 0.25, s * 0.15)], angle: angle)
        let leftLower = orientedPolygon(center: center, local: [(0, s * 0.05), (-s * 0.72, s * 0.2), (-s * 0.55, s * 0.72), (-s * 0.1, s * 0.45)], angle: angle)
        let rightLower = orientedPolygon(center: center, local: [(0, s * 0.05), (s * 0.72, s * 0.2), (s * 0.55, s * 0.72), (s * 0.1, s * 0.45)], angle: angle)
        return [leftUpper, rightUpper, leftLower, rightLower]
    }

    /// Leaping fish-shaped wave silhouette oriented along `angle`.
    static func fishWaveContour(center: CGPoint, length: Double, height: Double, angle: Double) -> [CGPoint] {
        let l = max(4, length), h = max(2.5, height)
        let pts: [(Double, Double)] = [
            (l * 0.55, 0), (l * 0.22, -h * 0.52), (-l * 0.18, -h * 0.36), (-l * 0.55, -h * 0.65),
            (-l * 0.34, 0), (-l * 0.55, h * 0.58), (-l * 0.16, h * 0.28), (l * 0.24, h * 0.42),
        ]
        return orientedPolygon(center: center, local: pts, angle: angle)
    }

    /// Folded geometric paper bird (origami crane-style twin wing + dart body).
    static func paperBirdContours(center: CGPoint, span: Double, angle: Double) -> [[CGPoint]] {
        let s = max(3, span)
        let body = orientedPolygon(center: center, local: [(s * 0.95, 0), (-s * 0.15, s * 0.22), (-s * 0.75, 0), (-s * 0.15, -s * 0.22)], angle: angle)
        let wingTop = orientedPolygon(center: center, local: [(s * 0.22, -s * 0.12), (-s * 0.28, -s * 0.95), (-s * 0.45, -s * 0.12)], angle: angle)
        let wingBot = orientedPolygon(center: center, local: [(s * 0.22, s * 0.12), (-s * 0.28, s * 0.85), (-s * 0.45, s * 0.12)], angle: angle)
        return [body, wingTop, wingBot]
    }

    /// Interlocking puzzle tile with projecting tab and opposite indent.
    static func puzzleTileContour(center: CGPoint, half: Double, angle: Double, tabSign: Double) -> [CGPoint] {
        let h = max(3, half), t = h * 0.38 * tabSign
        let pts: [(Double, Double)] = [
            (-h, -h), (-h * 0.25, -h), (-h * 0.25, -h - t), (h * 0.25, -h - t), (h * 0.25, -h),
            (h, -h), (h, -h * 0.25), (h + t, -h * 0.25), (h + t, h * 0.25), (h, h * 0.25),
            (h, h), (-h, h),
        ]
        return orientedPolygon(center: center, local: pts, angle: angle)
    }

    /// Hanging zigzag Japanese *shide* paper streamer hanging down from `top`.
    static func shideContour(top: CGPoint, size: Double, hop: KaraokeGuideHopArc) -> [CGPoint] {
        let s = max(3, size)
        let pts: [(Double, Double)] = [
            (-s * 0.18, 0), (s * 0.18, 0), (s * 0.22, -s * 0.38), (s * 0.48, -s * 0.56),
            (s * 0.16, -s * 0.95), (s * 0.42, -s * 1.18), (s * 0.06, -s * 1.65),
            (-s * 0.26, -s * 1.48), (s * 0.04, -s * 1.12), (-s * 0.26, -s * 0.88),
            (s * 0.04, -s * 0.52), (-s * 0.22, -s * 0.36),
        ]
        return alongUpPolygon(center: top, points: pts, hop: hop)
    }

    /// Miniature Japanese lantern (`body`, top/bottom `caps`) hanging in `hop`'s frame.
    static func lanternContours(center: CGPoint, radius: Double, hop: KaraokeGuideHopArc) -> (body: [CGPoint], caps: [[CGPoint]]) {
        let r = max(2.5, radius)
        let body = alongUpPolygon(center: center, points: [
            (-r * 0.55, r * 0.85), (r * 0.55, r * 0.85), (r * 0.85, r * 0.35), (r * 0.85, -r * 0.35),
            (r * 0.55, -r * 0.85), (-r * 0.55, -r * 0.85), (-r * 0.85, -r * 0.35), (-r * 0.85, r * 0.35),
        ], hop: hop)
        let topCap = alongUpPolygon(center: center, points: [
            (-r * 0.42, r * 1.08), (r * 0.42, r * 1.08), (r * 0.42, r * 0.80), (-r * 0.42, r * 0.80),
        ], hop: hop)
        let botCap = alongUpPolygon(center: center, points: [
            (-r * 0.42, -r * 0.80), (r * 0.42, -r * 0.80), (r * 0.42, -r * 1.08), (-r * 0.42, -r * 1.08),
        ], hop: hop)
        return (body, [topCap, botCap])
    }

    /// Miniature *koinobori* carp streamer (`body` + forked `tail`).
    static func koinoboriContours(center: CGPoint, length: Double, angle: Double) -> (body: [CGPoint], tail: [CGPoint]) {
        let l = max(5, length), h = l * 0.34
        let body = orientedPolygon(center: center, local: [
            (l * 0.55, -h * 0.55), (l * 0.55, h * 0.55), (-l * 0.28, h * 0.36), (-l * 0.28, -h * 0.36),
        ], angle: angle)
        let tail = orientedPolygon(center: center, local: [
            (-l * 0.24, -h * 0.34), (-l * 0.68, -h * 0.68), (-l * 0.46, 0), (-l * 0.68, h * 0.68), (-l * 0.24, h * 0.34),
        ], angle: angle)
        return (body, tail)
    }

    /// Tiny mushroom (`cap` + `stem`) grounded at `base` growing along `hop.upVector`.
    static func mushroomContours(base: CGPoint, size: Double, hop: KaraokeGuideHopArc) -> (cap: [CGPoint], stem: [CGPoint]) {
        let s = max(3, size)
        let stem = alongUpPolygon(center: base, points: [
            (-s * 0.22, 0), (s * 0.22, 0), (s * 0.18, s * 0.65), (-s * 0.18, s * 0.65),
        ], hop: hop)
        let cap = alongUpPolygon(center: base, points: [
            (-s * 0.72, s * 0.56), (-s * 0.55, s * 1.08), (0, s * 1.28), (s * 0.55, s * 1.08), (s * 0.72, s * 0.56),
        ], hop: hop)
        return (cap, stem)
    }

    // MARK: Pure \p1 Vector Glyphs (ZERO font tags — allowSystemFontFallback: false safe!)

    /// R34 Binary Stream: crisp vector `0` or `1` built strictly from `\p1` stroke bars.
    static func vectorBitContours(bit: Int, center: CGPoint, size: Double, angle: Double) -> [[CGPoint]] {
        let h = max(4, size), w = h * 0.64, t = max(1.0, h * 0.20)
        func bar(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> [CGPoint] {
            let p = orientedPolygon(center: center, local: [(x1, y1), (x2, y2)], angle: angle)
            return segmentRibbon(from: p[0], to: p[1], halfWidth: t * 0.5)
        }
        if bit == 0 {
            return [
                bar(-w * 0.5, -h * 0.5, w * 0.5, -h * 0.5),
                bar(w * 0.5, -h * 0.5, w * 0.5, h * 0.5),
                bar(w * 0.5, h * 0.5, -w * 0.5, h * 0.5),
                bar(-w * 0.5, h * 0.5, -w * 0.5, -h * 0.5),
            ]
        } else {
            return [
                bar(0, -h * 0.5, 0, h * 0.5),
                bar(-w * 0.34, -h * 0.28, 0, -h * 0.5),
                bar(-w * 0.38, h * 0.5, w * 0.38, h * 0.5),
            ]
        }
    }

    /// R24 Falling Kana: 6 stylized kana-inspired calligraphic brush strokes rendered purely as `\p1` vector ribbons.
    static func vectorKanaGlyphContours(variant: Int, center: CGPoint, size: Double, angle: Double) -> [[CGPoint]] {
        let s = max(4.5, size), sw = max(0.95, s * 0.13)
        func stroke(_ pts: [(Double, Double)], startW: Double = 1.0, endW: Double = 0.65) -> [CGPoint] {
            let world = orientedPolygon(center: center, local: pts, angle: angle, scale: s)
            return taperedRibbon(world, startHW: sw * startW, endHW: sw * endW)
        }
        switch abs(variant) % 6 {
        case 0: // Sweeping top bar + curved hook & descending sweep (ア-inspired)
            return [
                stroke([(-0.55, -0.45), (0.52, -0.48), (0.18, -0.05)], startW: 1.05, endW: 0.55),
                stroke([(0.02, -0.18), (-0.04, 0.22), (-0.38, 0.56)], startW: 1.0, endW: 0.45),
            ]
        case 1: // Angular wing + twin sweeps (カ-inspired)
            return [
                stroke([(-0.52, -0.22), (0.48, -0.26), (0.36, 0.48), (0.10, 0.36)], startW: 1.0, endW: 0.6),
                stroke([(0.0, -0.58), (-0.12, 0.05), (-0.48, 0.52)], startW: 1.05, endW: 0.45),
            ]
        case 2: // Graceful sweeping brush slash + twin accent dots (ツ-inspired)
            return [
                stroke([(-0.48, -0.48), (-0.30, -0.08)], startW: 1.1, endW: 0.6),
                stroke([(-0.08, -0.54), (0.04, -0.14)], startW: 1.1, endW: 0.6),
                stroke([(0.46, -0.46), (0.20, 0.14), (-0.36, 0.54)], startW: 1.1, endW: 0.42),
            ]
        case 3: // Triple parallel diagonal brush strokes (ミ-inspired)
            return [
                stroke([(-0.36, -0.52), (0.34, -0.34)], startW: 1.05, endW: 0.55),
                stroke([(-0.40, -0.08), (0.38, 0.10)], startW: 1.0, endW: 0.55),
                stroke([(-0.44, 0.34), (0.44, 0.56)], startW: 1.05, endW: 0.55),
            ]
        case 4: // Twin diverging sweeps (ハ-inspired)
            return [
                stroke([(-0.18, -0.44), (-0.32, 0.08), (-0.56, 0.52)], startW: 1.1, endW: 0.48),
                stroke([(0.16, -0.44), (0.34, 0.06), (0.58, 0.50)], startW: 1.1, endW: 0.48),
            ]
        default: // Curved bow sweep + crossing slash (メ-inspired)
            return [
                stroke([(0.36, -0.54), (0.04, 0.04), (-0.48, 0.54)], startW: 1.1, endW: 0.45),
                stroke([(-0.32, -0.22), (0.05, 0.04), (0.42, 0.34)], startW: 1.0, endW: 0.55),
            ]
        }
    }

    /// R80 Notebook Scrawl: 5 crisp pure-`\p1` cursive ink-stroke marks (zero font tags).
    static func vectorScrawlContours(variant: Int, center: CGPoint, size: Double, angle: Double) -> [[CGPoint]] {
        let s = max(4.5, size), sw = max(0.85, s * 0.10)
        func ink(_ pts: [(Double, Double)]) -> [CGPoint] {
            let world = orientedPolygon(center: center, local: pts, angle: angle, scale: s)
            return taperedRibbon(world, startHW: sw * 0.9, endHW: sw * 0.55)
        }
        switch abs(variant) % 5 {
        case 0: // Cursive wave scribble
            return [ink([(-0.75, 0.15), (-0.42, -0.35), (-0.12, 0.25), (0.20, -0.30), (0.48, 0.20), (0.78, -0.18)])]
        case 1: // Sharp underline + check accent
            return [
                ink([(-0.68, 0.28), (0.05, 0.18), (0.72, 0.24)]),
                ink([(-0.32, -0.05), (-0.08, 0.16), (0.42, -0.38)]),
            ]
        case 2: // Crossed ink scrawl
            return [
                ink([(-0.56, -0.36), (0.56, 0.36)]),
                ink([(-0.48, 0.34), (0.52, -0.34)]),
            ]
        case 3: // Looped cursive flourish
            return [ink([(-0.70, 0.20), (-0.25, -0.42), (0.05, 0.28), (0.35, -0.34), (0.68, 0.12)])]
        default: // Fast slanted ink slashes
            return [
                ink([(-0.55, 0.32), (-0.18, -0.34)]),
                ink([(-0.10, 0.32), (0.24, -0.34)]),
                ink([(0.32, 0.30), (0.64, -0.30)]),
            ]
        }
    }
}

// MARK: - Moving event & Active Guide Icon Cloning Helpers on KaraokeLineAnimator

extension KaraokeLineAnimator {
    /// Emits a `\p1` shape event that translates by `drift` over `window` via `\move` (or `\pos` when stationary).
    func movingEvent(
        window: (Int, Int), layer: Int, contours: [[CGPoint]], drift: CGVector,
        color: String, opacity: Double, blur: Double = 0, fadeInMs: Int = 40, fadeOutMs: Int = 180, extraTags: String = ""
    ) -> KaraokeAnimatedEvent? {
        guard let placed = Self.placedDrawing(contours) else { return nil }
        let lifeMs = (window.1 - window.0) * 10
        let fIn = min(fadeInMs, max(0, lifeMs / 3)), fOut = min(fadeOutMs, max(0, lifeMs / 2))
        let blurStr = blur > 0 ? Self.blurTag(blur) : ""
        let alpha = Self.assAlpha(opacity)
        let to = CGPoint(x: placed.center.x + drift.dx, y: placed.center.y + drift.dy)
        let place = (abs(drift.dx) < 0.05 && abs(drift.dy) < 0.05)
            ? "\\pos(\(Self.pixels(placed.center.x)),\(Self.pixels(placed.center.y)))"
            : "\\move(\(Self.pixels(placed.center.x)),\(Self.pixels(placed.center.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))"
        return KaraokeAnimatedEvent(
            startCs: window.0, endCs: window.1, layer: layer,
            text: "{\\an5\(place)\\1c\(color)\\1a\(alpha)\\bord0\\shad0\(blurStr)\\fad(\(fIn),\(fOut))\(extraTags)\\p1}\(placed.drawing){\\p0}"
        )
    }

    /// R1 Afterimages & R53 Overclocked Afterimages: clones the active guide icon (all layers up to budget) or fallback ball along the hop arc.
    func emitGuideCloneAfterimages(ctx: KaraokeGuideTrailContext, neonRainbow: Bool) -> [KaraokeAnimatedEvent] {
        guard ctx.limit > 0 else { return [] }
        let hop = ctx.hop
        let icon = animation.paintedGuide
        let radius = (icon == nil ? (ctx.guide.moves ? 7 : 6) : (ctx.guide.moves ? 13 : 10)) * unit
        let usual = 10 * radius / (icon == nil ? 1 : CompositeVectorIcon.sizeFactor)
        let widthBoost = max(0.75, min(1.35, 0.72 + (ctx.guide.clampedTrackWidth / 10.0) * 0.55))

        // Fit ghost count and layers-per-ghost strictly inside ctx.limit.
        let desiredGhosts = detail.isThin ? 3 : (neonRainbow ? 5 : 4)
        let totalIconLayers = icon?.layers.count ?? 1
        let ghosts: Int
        let layerLimit: Int
        if let icon {
            if neonRainbow {
                // Overclocked silhouettes prioritize crisp color-stepped copies; keep top/silhouette layers inside budget.
                layerLimit = max(1, min(icon.layers.count, max(1, ctx.limit / max(1, min(desiredGhosts, ctx.limit)))))
                ghosts = min(desiredGhosts, max(1, ctx.limit / layerLimit))
            } else {
                // Standard afterimages keep full icon artwork whenever room allows.
                if totalIconLayers * 2 <= ctx.limit {
                    layerLimit = totalIconLayers
                    ghosts = min(desiredGhosts, max(1, ctx.limit / totalIconLayers))
                } else {
                    ghosts = min(desiredGhosts, max(1, ctx.limit >= 2 ? 2 : 1))
                    layerLimit = max(1, min(totalIconLayers, ctx.limit / ghosts))
                }
            }
        } else {
            ghosts = min(desiredGhosts, ctx.limit)
            layerLimit = 1
        }

        let inks = icon?.inks(limit: layerLimit) ?? []
        let neonPalette = [
            ctx.customColor ?? ctx.accent("#FF2A85"),
            ctx.accent("#FF9E2C"),
            ctx.accent("#FFE63B"),
            ctx.accent("#2EFFA8"),
            ctx.accent("#2CD8FF"),
            ctx.accent("#9B5CFF"),
        ]
        var out: [KaraokeAnimatedEvent] = []
        let blurPx = min(3.2 * unit, (neonRainbow ? 1.8 : 0.9) * unit)
        let blurStr = Self.blurTag(blurPx)

        for idx in 0..<ghosts {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: ghosts)
            let state = hop.frameState(at: share)
            let ghostScale = widthBoost * (neonRainbow ? (0.86 + 0.05 * Double(idx % 3)) : (0.76 + 0.20 * share))
            let sx = max(0.45, abs(state.scale.width)) * ghostScale
            let sy = max(0.45, abs(state.scale.height)) * ghostScale
            let fscx = Self.pixels(usual * sx), fscy = Self.pixels(usual * sy)
            let rot = abs(state.angle) > 0.1 ? "\\frz\(Self.pixels(state.angle))" : ""
            let ghostOpacity = ctx.opacity * (neonRainbow ? (0.58 + 0.34 * share) : (0.40 + 0.44 * share))
            let tangent = hop.tangent(at: share)
            // Drift strictly trailing behind the guide (never forward into the guide's path).
            let lag = neonRainbow ? (Double(ghosts - idx) * 1.8 * unit) : 0
            let fromPt = state.point
            let toPt = CGPoint(x: state.point.x - tangent.dx * lag, y: state.point.y - tangent.dy * lag)
            let halfExtent = radius * max(sx, sy) * 1.25 + ceil(blurPx * 2.5) + 4
            let minX = min(fromPt.x, toPt.x) - halfExtent, maxX = max(fromPt.x, toPt.x) + halfExtent
            let minY = min(fromPt.y, toPt.y) - halfExtent, maxY = max(fromPt.y, toPt.y) + halfExtent
            let cloneBox = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            guard let sched = trailingStampSchedule(forBox: cloneBox, share: share, hop: hop) else { continue }
            let lifeMs = (sched.endCs - sched.startCs) * 10
            let place = neonRainbow
                ? "\\move(\(Self.pixels(fromPt.x)),\(Self.pixels(fromPt.y)),\(Self.pixels(toPt.x)),\(Self.pixels(toPt.y)))"
                : "\\pos(\(Self.pixels(fromPt.x)),\(Self.pixels(fromPt.y)))"
            let stepColor = neonPalette[(idx + ctx.hopPosition) % neonPalette.count]
            let firstOverride = (idx == 0 && ctx.customColor != nil) ? ctx.color : stepColor

            if icon == nil {
                guard out.count < ctx.limit else { break }
                let fillColor = neonRainbow ? firstOverride : ctx.color
                let alpha = Self.assAlpha(ghostOpacity)
                let drawing = Self.fromCorner(KaraokeParticleShape.bokeh.drawing)
                out.append(KaraokeAnimatedEvent(
                    startCs: sched.startCs, endCs: sched.endCs, layer: ctx.layer,
                    text: "{\\an5\(place)\\1c\(fillColor)\\1a\(alpha)\\bord0\\shad0\(blurStr)\\fscx\(fscx)\\fscy\(fscy)\(rot)\\fad(0,\(lifeMs))\(sched.clipTags)\\p1}\(drawing){\\p0}"
                ))
            } else {
                for ink in inks {
                    guard out.count < ctx.limit else { break }
                    let fillColor: String
                    if neonRainbow {
                        fillColor = firstOverride
                    } else if let custom = ctx.customColor {
                        fillColor = custom
                    } else {
                        fillColor = ink.color ?? ctx.sungColor
                    }
                    let alpha = Self.assAlpha(ghostOpacity * ink.opacity)
                    out.append(KaraokeAnimatedEvent(
                        startCs: sched.startCs, endCs: sched.endCs, layer: ctx.layer,
                        text: "{\\an5\(place)\\1c\(fillColor)\\1a\(alpha)\\bord0\\shad0\(blurStr)\\fscx\(fscx)\\fscy\(fscy)\(rot)\\fad(0,\(lifeMs))\(sched.clipTags)\\p1}\(ink.drawing){\\p0}"
                    ))
                }
            }
        }
        return out
    }
}
