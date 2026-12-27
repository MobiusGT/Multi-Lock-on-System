import CoreGraphics
import Foundation

// MARK: - 20k Mecha & Sci-Fi and Magic & Fantasy

extension KaraokeSungFXKind {
    func mechaMagic(_ s: Stage, _ main: String, _ accent: String, _ light: String, _ p: inout Pass) {
        let end = max(100, s.length), w = s.half, h = s.high
        switch self {
        case .intuitionFlash:
            p.draw(SungShape.bolt, main, -40..<180, -w, h, 28, 7, to: (w + 23, h + 4), blur: 1.2)
            p.loose.draw(SungShape.sparkle, light, -20..<230, -w, h, 11, 19, to: (w + 18, h + 4), way: -20..<100,
                   keys: [Key(0..<90, zoom: 2.1), Key(90..<220, zoom: 0.14, angle: 55)], edge: (main, 0.8), above: true)
        case .fallingSeedBurst:
            p.loose.draw(SungShape.petal, accent, -200..<60, 0, h + 46, 12, 19, to: (0, h), way: -200..<20, blur: 0.6, edge: (light, 1))
            for side in [-1.0, 1] {
                p.draw(SungShape.crescent, main, 20..<340, 0, h, 6, 14, to: (side * 24, h + 13), keys: [Key(20..<340, angle: side * 165)])
            }
            p.pulse(light, at: 20, radius: w + 16, y: h)
        case .blazingPalm:
            let grip = min(end - 40, 250)
            p.draw(SungShape.openPalm, main, -80..<grip + 120, 0, 6, 2 * w + 45, 68, blur: 1.4,
                   keys: [Key(-80..<grip, stretch: .by(0.7, 0.84), angle: -14), Key(grip..<grip + 60, hex: light, zoom: 1.45)], edge: (accent, 2))
            p.rays(light, at: grip, count: 9)
        case .spiralDrillBreak:
            for i in 0..<min(6, s.count(4, atLeast: 2)) {
                let t = i * 50, stop = t + end + 200
                p.draw(SungShape.swirl, i.isMultiple(of: 2) ? main : light, t..<stop, 0, 0, 11, angle: Double(i) * 90,
                       keys: [Key(t..<stop, opacity: 0.15, zoom: 7, angle: Double(i) * 90 + 520)], edge: (accent, 0.5))
                p.draw(.halo, main, t..<stop, 0, 0, 12, blur: 1.8, keys: [Key(t..<stop, opacity: 0, zoom: 6.5)])
            }
        case .polygonFlames:
            for i in 0..<min(12, s.count(9, atLeast: 4)) {
                let x = s.some("flame", i, -w - 6...w + 6), t = i * 20, tilt = s.some("tilt", i, -32...32)
                p.draw(SungShape.facetFire, s.pick([main, accent], i), t..<t + end + 80, x, -h, 14, 32, to: (x * 1.25, h + 12),
                       angle: tilt, keys: [Key(t..<t + 70, stretch: .by(1, 1.4)), Key(t + 70..<t + end + 80, zoom: 0.25, angle: -tilt)])
            }
        case .commandEye:
            p.draw(SungShape.slit, main, 0..<end, 0, h + 6, 16, 15, keys: [Key(0..<90, stretch: .by(1.5, 1))], edge: (light, 0.6))
            for side in [-1.0, 1] {
                p.draw(SungShape.sigilWing, main, 0..<360, 0, h, 24, 15, to: (side * (w + 29), h + 12), way: 0..<220,
                       keys: [Key(0..<220, angle: side * 16)], edge: (accent, 1), isMirrored: side < 0)
            }
        case .glowingTubeDigits:
            let y = h + 18, value = (s.index + 1) % 10
            p.draw(SungShape.tube, accent, -240..<end + 140, 0, y, 22, 35, edge: (light, 0.45))
            p.draw(.disc, main, -160..<end + 100, 0, y, 16, 25, opacity: 0.46, blur: 4)
            for i in 0...4 {
                let t = (i - 4) * 50, digit = (value + 3 * (4 - i)) % 10
                p.draw(SungShape.number(digit, digits: 1), i == 4 ? light : main, t..<(i == 4 ? end : t + 50), 0, y, 10, 18,
                       opacity: i.isMultiple(of: 2) ? 1 : 0.55, fade: (0, 0), edge: (main, 0.6))
            }
        case .vanishingCamouflage:
            for side in [-1.0, 1] {
                p.echo(side < 0 ? main : light, 0..<end + 130, side, 0, to: (side * 4, side * 2), opacity: 0.43, hollow: true)
                p.draw(SungShape.gust, main, 0..<end, w * side, -6, 9, 31, to: (w * side + side * 3, 10), opacity: 0.68,
                       keys: [Key(0..<end, hex: light)], edge: (light, 0.7), isMirrored: side < 0)
            }
        case .cloudedHue:
            p.draw(.disc, main, -s.start..<s.lineEnd - s.start, 0, 0, w * 2 + 24, h * 2, opacity: 0.56, blur: 5,
                   keys: [Key(-s.start..<s.lineEnd - s.start, hex: accent, zoom: 1.35)])
            for i in 0..<min(6, s.count(3)) {
                let x = s.some("fog", i, -w...w)
                p.loose.draw(s.pick(SungShape.puffs, i), accent, i * 30..<end + 520, x, -h, 36, to: (x + 14, h), opacity: 0.39, blur: 4)
            }
        case .dataReskin:
            p.draw(SungShape.mesh, main, 0..<end + 100, 0, 0, 2 * w + 10, 38, keys: [Key(0..<end, hex: accent, tilt: .by(0, 75))], above: true)
            for i in 0..<6 {
                let d = Self.direction(Double(i) * 60)
                p.draw(SungShape.triangleWire, light, 10..<end, w * d.x, h * d.y, 12, to: (d.x * 38, d.y * 38),
                       keys: [Key(10..<end, hex: main, zoom: 0.5, angle: 140)])
            }
        case .cartridgeLoad:
            guard s.isHeld || s.isLoud else { return }
            p.loose.draw(SungShape.casing, main, 0..<460, w, h, 21, 9, to: (w + 36, h + 26), angle: 14, keys: [Key(0..<460, angle: 510)], edge: (accent, 0.8))
            p.loose.draw(s.pick(SungShape.puffs), light, 0..<260, w, h, 12, to: (w + 6, h + 11), opacity: 0.7, blur: 1, keys: [Key(0..<260, zoom: 2)])
            p.loose.draw(SungShape.sparkle, light, 0..<150, w, h, 19, above: true)
        case .thrownRose:
            let t = min(140, end - 30)
            p.draw(SungShape.thorns, accent, -90..<end + 170, -w - 60, h + 52, 42, to: (-6, 5), way: -90..<t, angle: -54)
            p.draw(SungShape.rosePetals, main, -90..<end + 170, -w - 48, h + 40, 24, to: (w, 0), way: -90..<t, keys: [Key(-90..<t, angle: 135)], above: true)
            p.draw(SungShape.roseHeart, light, t..<end + 170, w, 0, 12, above: true)
            for i in 0..<5 {
                let d = Double(i) * 10, start = -80 + i * 30
                p.loose.draw(SungShape.sparkle, light, start..<start + 200, -w - 40 + d, h + 34 - d, 8, keys: [Key(start..<start + 200, zoom: 0.15, angle: 80)])
            }
        case .sixteenHitFlurry:
            // Eight moving pairs give sixteen individual strokes without borrowing another syllable's shapes.
            for i in 0..<8 {
                let t = i * min(40, max(10, end / 80 * 10)), side = i.isMultiple(of: 2) ? 1.0 : -1.0
                let y = s.some("cut", i, -8...8)
                p.draw(SungShape.twinCuts, side < 0 ? main : accent, t..<t + 120, -side * w, y + 15, 2 * w + 32, 8,
                       to: (side * w, y - 15), angle: -side * 39, fade: (0, 60), edge: (light, 0.5), above: true)
            }
        case .returnPoint:
            guard s.index == 0 else { return }
            p.draw(SungShape.groundCracks, main, -130..<210, 0, 0, 2 * w + 36, 54, keys: [Key(50..<210, zoom: 0.05)], above: true)
            p.loose.draw(s.pick(SungShape.puffs), accent, 50..<540, 0, 0, 48, opacity: 0.68, blur: 4, keys: [Key(50..<540, zoom: 2.1)])
            p.pulse(light, at: 110, radius: 44)
        default: break
        }
    }
}

extension SungShape {
    static let openPalm = art([box(0, 28, 106, 102, 30), Icon.bar(-37, 29, -88, -19, 15)]
        + [-42.0, -14, 14, 42].map { Icon.bar($0, 0, $0 * 1.27, -105 + abs($0) * 0.75, 11) }, side: 300)
    static let facetFire = art([poly([(-60, 70), (15, -98), (62, 35)])])
    static let sigilWing = art([poly([(0, -4), (100, -50), (68, -8), (84, -12), (42, 28), (59, 26), (21, 48)])])
    static let tube = art([box(0, 0, 106, 174, 46), box(0, 0, 96, 162, 42, isHole: true), box(0, 72, 110, 24, 7), box(-32, -22, 5, 72, 2)])
    static let triangleWire = art([poly([(0, -95), (91, 62), (-91, 62)]), poly([(0, -73), (73, 52), (-73, 52)], isHole: true)])
    static let mesh = art((-2...2).flatMap { i in
        let x = Double(i) * 40
        return [Icon.bar(x, -80, x + 40, 0, 2), Icon.bar(x, -80, x - 40, 0, 2), Icon.bar(x, 80, x - 40, 0, 2), Icon.bar(x, 80, x + 40, 0, 2)]
    } + [-80.0, 0, 80].map { box(0, $0, 160, 4) }, side: 300)
    static let casing = art([box(7, 0, 162, 74, 8), box(-90, 0, 12, 88, 3), box(-82, 0, 16, 49), box(9, -17, 126, 8, 2, isHole: true)])
    static let twinCuts = art([poly([(-100, -5), (79, -10), (100, -6), (61, -3)]), poly([(-96, 8), (-43, 3), (95, 5), (-35, 10)])])
}
