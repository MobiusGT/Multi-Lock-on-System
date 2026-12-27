import CoreGraphics
import Foundation

extension KaraokeLineAnimator {
    /// Small original CC0 drawings. Every prop has a placement and shares the guide's time window and budget.
    func movementProps(
        _ kind: KaraokeGuideMovement, arc: KaraokeGuideHopArc, radius: Double, final: Bool, layer: Int, color: String, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        guard limit > 0 else { return [] }
        var events: [KaraokeAnimatedEvent] = []
        let white = "&HFFFFFF&", ice = "&HFFE9B5&", gold = "&H72DCFF&"
        let disc = Self.fromCorner(KaraokeParticleShape.bokeh.drawing), spark = Self.fromCorner(KaraokeParticleShape.star.drawing)
        let scale = 100 * unit, forward = arc.direction * unit
        let pairs = zip(arc.path, arc.path.dropFirst())
        func number(_ value: Double) -> String { Self.pixels(value) }
        func xy(_ p: CGPoint) -> String { "\(number(p.x)),\(number(p.y))" }
        func cs(_ t: Double) -> Int { arc.startCs + Int((Double(arc.length) * t).rounded()) }
        func size(_ w: Double, _ h: Double) -> String { "\\fscx\(number(w))\\fscy\(number(h))" }
        func draw(_ path: String, _ ink: String, _ start: Int, _ end: Int, _ a: CGPoint, _ b: CGPoint,
                  _ tags: String = "", blur: Double = 0, above: Bool = false, isLoose: Bool = false) {
            guard events.count < limit, end > start, start >= 0, end <= durationCs else { return }
            let place = a == b ? "\\pos(\(xy(a)))" : "\\move(\(xy(a)),\(xy(b)))"
            let angle = arc.isVertical ? "\\frz-90" : ""
            let paint = "\\1c\(ink)\\bord0\\shad0\(blur > 0 ? Self.blurTag(blur * unit) : "")"
            events.append(KaraokeAnimatedEvent(startCs: start, endCs: end, layer: isLoose ? KaraokeLayerOrder.particles : above ? layer + 1 : layer,
                text: "{\\an5\(place)\(paint)\(size(scale, scale))\(angle)\(tags)\\p1}\(path){\\p0}"))
        }

        // A line rotates around its moving midpoint. Scaling its length keeps the far end at the anchor.
        func line(_ start: Int, _ end: Int, _ a: CGPoint, _ b: CGPoint, anchor: CGPoint, ink: String, cast: Bool = false) {
            func middle(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x + anchor.x) / 2, y: (p.y + anchor.y) / 2) }
            let first = atan2(a.y - anchor.y, anchor.x - a.x)
            let delta = atan2(b.y - anchor.y, anchor.x - b.x) - first
            let last = first + atan2(sin(delta), cos(delta))
            func pose(_ p: CGPoint, _ angle: Double) -> String {
                size(10 * hypot(p.x - anchor.x, p.y - anchor.y), 60 * unit) + "\\frz\(number(angle * 180 / .pi))"
            }
            let initial = cast ? size(0, 60 * unit) + "\\frz\(number(last * 180 / .pi))" : pose(a, first)
            draw("m 0 0 l 10 0 10 2 0 2", ink, start, end, cast ? a : middle(a), middle(b),
                 initial + "\\t(0,\((end - start) * 10),\(pose(b, last)))")
        }
        /// 21i: sparks, chips and puffs of gas are loose bits, below the letters. The rings that the guide kicks off from go with it.
        func burst(_ path: String, _ ink: String, at t: Double, along: Double, up: Double, lift: Double = 0, blur: Double = 0, isLoose: Bool = true) {
            let start = min(arc.endCs - 1, cs(t)), end = min(arc.endCs, start + 16)
            let p = arc.translated(arc.point(at: t), up: lift), q = arc.translated(p, along: forward * along, up: up * unit)
            let ms = (end - start) * 10
            draw(path, ink, start, end, p, q, size(18 * unit, 18 * unit) + "\\t(0,\(ms),\(size(scale, scale))\\alpha&HFF&)", blur: blur, above: true, isLoose: isLoose)
        }
        switch kind {
        case .ropeSwing:
            let anchor = arc.translated(arc.middle, up: min(85 * unit, max(45 * unit, abs(arc.span) * 0.7)))
            for (a, b) in pairs { line(a.cs, b.cs, a.point, b.point, anchor: anchor, ink: color) }
            draw(disc, white, arc.startCs, arc.endCs, anchor, anchor, size(22 * unit, 22 * unit))
        case .grapple, .wireAndGas:
            let twin = kind == .wireAndGas
            for side in twin ? [-1.0, 1] : [0.0] {
                let anchor = arc.translated(twin ? arc.to : arc.contactTo, along: side * 10 * unit, up: twin ? 22 * unit : 0)
                for (a, b) in pairs {
                    let cast = a.cs == arc.startCs
                    line(a.cs, b.cs, a.point, b.point, anchor: anchor, ink: twin ? ice : white, cast: cast)
                    if cast { draw("m 0 0 l 8 0 8 8 4 8 4 4 0 4", gold, a.cs, b.cs, a.point, anchor) }
                }
            }
            if twin {
                burst(disc, ice, at: 0.8, along: -19, up: 6, blur: 2)
                burst(disc, white, at: 0.86, along: -12, up: 14, blur: 3)
            }
        case .catch:
            for (a, b) in pairs {
                draw(disc, gold, a.cs, b.cs, a.point, b.point, size(78 * unit, 78 * unit), blur: 3, above: true)
                draw(disc, white, a.cs, b.cs, a.point, b.point, size(36 * unit, 36 * unit), above: true)
            }
        case .tightrope:
            line(arc.startCs, arc.endCs, arc.contactFrom, arc.contactFrom, anchor: arc.contactTo, ink: color)
        case .parachute:
            let canopy = "m 0 12 b 1 -4 31 -4 32 12 b 26 7 21 9 16 12 b 11 9 6 7 0 12 m 0 12 l 2 12 16 27 m 32 12 l 30 12 16 27"
            for (a, b) in pairs where b.cs > cs(0.14) {
                let pop = a.cs <= cs(0.14) ? size(12 * unit, 12 * unit) + "\\t(\(size(scale, scale)))" : ""
                let height = radius + 10 * unit
                draw(canopy, color, a.cs, b.cs, arc.translated(a.point, up: height), arc.translated(b.point, up: height), pop)
            }
        case .bikeSlide where final:
            for i in 0..<4 {
                burst("m 0 0 l 9 2 2 3", i.isMultiple(of: 2) ? gold : white, at: 0.41 + Double(i) * 0.12,
                      along: -Double(19 + i * 3), up: Double(3 + i * 2), lift: -radius, blur: 0.5)
            }
        case .skySurf, .runningOnWaves:
            let running = kind == .runningOnWaves
            let wave = "m 0 12 b 9 12 12 0 24 0 b 34 0 38 12 48 12 b 33 17 20 10 0 12"
            for (a, b) in pairs {
                let p = arc.translated(a.point, up: -radius - 5 * unit), q = arc.translated(b.point, up: -radius - 5 * unit)
                let rise = running && (isVertical ? q.x > p.x : q.y < p.y)
                let tags = rise ? size(scale, 45 * unit) + "\\t(\\fscy\(number(scale)))" : ""
                draw(wave, running ? ice : color, a.cs, b.cs, p, q, "\\alpha&H76&" + tags)
                if rise { draw(disc, white, a.cs, b.cs, p, arc.translated(q, along: -15 * forward, up: 9 * unit), size(24 * unit, 14 * unit)) }
            }
        case .propellerHover:
            for (a, b) in pairs {
                let height = radius + 4 * unit
                draw("m 0 1 l 14 0 30 1 30 3 16 4 0 3", ice, a.cs, b.cs, arc.translated(a.point, up: height), arc.translated(b.point, up: height),
                     "\\fry0\\t(\\fry360)")
            }
        case .airKicks:
            let ring = "m 0 5 b 0 -1 26 -1 26 5 26 11 0 11 0 5 m 3 5 b 3 9 23 9 23 5 23 1 3 1 3 5"
            for t in [0.3, 0.6] { burst(ring, ice, at: t, along: -8, up: -13, lift: -radius, isLoose: false) }
        case .spinningClash:
            burst(spark, gold, at: 0.5, along: 0, up: 0, blur: 1)
            burst(spark, white, at: 0.5, along: 0, up: 9)
        case .bulletDodge:
            for i in 0..<3 {
                let start = cs(0.24 + Double(i) * 0.1), end = cs(0.54 + Double(i) * 0.1)
                let p = arc.translated(arc.middle, up: radius + Double(i * 5) * unit)
                let dist = abs(arc.span) / 2 + 32 * unit
                let a = arc.translated(p, along: dist * arc.direction), b = arc.translated(p, along: -dist * arc.direction)
                draw("m 0 0 l 36 0 36 2 0 2", gold, start, end, a, b, blur: 2)
                draw("m 0 0 l 32 0 32 1 0 1", white, start, end, a, b)
            }
        default: break
        }
        return events
    }
}
