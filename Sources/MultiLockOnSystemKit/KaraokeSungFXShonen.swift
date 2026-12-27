import CoreGraphics
import Foundation

// MARK: - 20k Shonen & Action, E61–E88

extension KaraokeSungFXKind {
    func shonen(_ s: Stage, _ main: String, _ accent: String, _ light: String, _ p: inout Pass) {
        let end = max(80, s.length), hit = min(160, max(40, end / 20 * 10)), w = s.half, h = s.high
        switch self {
        case .redBlueCollapse:
            for side in [-1.0, 1] {
                let color = side < 0 ? main : accent
                p.draw(.disc, color, -90..<hit + 40, side * (w + 30), side * 9, 22, to: (0, 0), way: -90..<hit,
                       blur: 2, keys: [Key(0..<hit, zoom: 0.6)], fade: (30, 20))
                p.draw(.disc, "#FFFFFF", -90..<hit, side * (w + 30), side * 9, 8, to: (0, 0), blur: 1, fade: (20, 10))
            }
            p.draw(SungShape.softBurst, light, hit..<hit + 340, 0, 0, 18, blur: 2, keys: [Key(hit..<hit + 250, zoom: 5, angle: 50)])
            p.pulse(light, at: hit, radius: w + 34)
        case .blackSparkHit:
            for i in 0..<min(8, s.count(5, atLeast: 3)) {
                let a = Double(i) * 137 + s.some("spark", i, -12...12), d = Self.direction(a), t = i * 20
                p.draw(SungShape.bolt, main, t..<t + 160, d.x * w, d.y * h, 34, 12, to: (d.x * (w + 18), d.y * (h + 20)),
                       angle: a, keys: [Key(t..<t + 110, zoom: 1.5, angle: a + 16)], fade: (0, 70), edge: (accent, 1.2), above: true)
            }
        case .untouchableGap:
            let count = min(6, s.count(5, atLeast: 3))
            for i in 0..<count {
                let a = Double(i) * 360 / Double(count) + s.pick([0.0, 12, 23]), d = Self.direction(a)
                let x = d.x * (w + 15), y = d.y * (h + 15), art = s.pick(SungShape.rocks, i)
                let near = (x + 5 * d.x, y + 5 * d.y), color = i.isMultiple(of: 2) ? main : accent
                p.draw(art, color, -80..<50, x + 54 * d.x, y + 54 * d.y, 12, to: near, angle: a, fade: (20, 0))
                p.draw(art, color, 50..<end + 240, near.0, near.1, 12, to: (x, y), way: 50..<200, angle: a, fade: (0, 120), edge: (light, 0.5))
            }
        case .giantFoxBite:
            for side in [-1.0, 1] {
                p.draw(SungShape.foxJaw, main, -80..<hit + 190, 0, side * (h + 21), 2 * w + 32, 21,
                       to: (0, side * 8), way: 0..<hit, angle: side > 0 ? 0 : 180, edge: (accent, 1), above: true)
            }
            p.draw(SungShape.burst, light, hit..<hit + 190, 0, 0, 22, blur: 1, keys: [Key(hit..<hit + 140, zoom: 3)], fade: (0, 140), above: true)
        case .ripCordRev:
            p.trace(accent, (w, 0), (w + 55, 18), 1.6, 0..<hit + 120, grows: hit)
            p.draw(SungShape.puppetBar, main, 0..<hit + 120, w, 0, 16, to: (w + 55, 18), way: 0..<hit, angle: 108)
            for side in [-1.0, 1] {
                p.draw(SungShape.cog, main, hit..<end + 260, -w * side, h * side, 21, to: (w * side, h * side),
                       keys: [Key(hit..<end + 260, angle: side * 700)], edge: (light, 0.7))
                p.draw(SungShape.rush, accent, hit..<end + 130, -w * side, h * side, w * 2 + 15, 2, to: (w * side, h * side))
            }
        case .cloneCrowd:
            for i in 0..<min(6, s.count(4, atLeast: 2)) {
                let side = i.isMultiple(of: 2) ? -1.0 : 1.0, x = side * (w + 10 + 7 * Double(i / 2)), y = i < 2 ? 8.0 : -15.0
                p.echo(i < 2 ? main : accent, 0..<end + 120, 0, 0, to: (x, y), opacity: 0.52)
                p.draw(.halo, light, 20..<420, x, y, 15, blur: 0.45, keys: [Key(20..<380, opacity: 0.12, zoom: 2.5)], edge: (light, 0.9))
            }
        case .handSignChain:
            p.draw(s.pick(SungShape.hands), main, 0..<end + 60, 0, h + 14, 16, 26, keys: [Key(0..<100, zoom: 1.3)], edge: (accent, 0.7))
            p.draw(SungShape.crest, light, 0..<end, 0, h + 14, 34, opacity: 0.55, keys: [Key(0..<end, angle: 100)])
            if s.isLast { p.rays(accent, at: hit, count: 9) }
        case .paperBomb:
            let t = min(260, end - 40)
            p.draw(SungShape.talisman, main, -70..<t, w, h, 16, 31, angle: -16, keys: [Key(-70..<0, angle: 14), Key(0..<t, angle: -8)], edge: (accent, 0.6))
            p.loose.draw(s.pick(SungShape.puffs), "#C8C3B8", t..<t + 480, w, h, 22, to: (w - 9, h + 21), opacity: 0.7, blur: 2, keys: [Key(t..<t + 360, zoom: 2.6)])
            for i in 0..<min(8, s.count(6)) {
                let a = s.some("ember", i, -36...206), d = Self.direction(a), ms = i < 2 ? i * 20 : t
                p.loose.draw(SungShape.sparkle, light, ms..<ms + 240, w, h, 6, to: (w + 32 * d.x, h + 32 * d.y), keys: [Key(ms..<ms + 220, hex: accent, zoom: 0.4)])
            }
        case .blackCrescent:
            for rim in [true, false] {
                p.draw(SungShape.crescent, rim ? accent : main, -40..<hit + 170, -w - 22, -12, 28, 59, to: (w + 22, 12),
                       blur: rim ? 3.6 : 0, angle: -24, keys: [Key(-40..<hit + 170, angle: 41)], edge: rim ? (accent, 2) : nil, above: true)
            }
        case .maskCreep:
            for side in [-1.0, 1] {
                p.draw(SungShape.maskHalf, main, -40..<end, side * (w + 14), 0, 19, 41, to: (side * 9, 0), way: -40..<hit,
                       opacity: 0.86, fade: (30, 20), edge: (accent, 0.8), above: true, isMirrored: side < 0)
            }
            p.draw(SungShape.groundCracks, accent, hit..<end + 60, 0, 0, 36, above: true)
            for i in 0..<6 {
                let x = s.across(i, of: 6)
                p.loose.draw(s.pick(SungShape.rocks, i), main, end..<end + 460, 14 * x, 3, 10, to: (34 * x, -46), keys: [Key(end..<end + 460, angle: 220 * x)], above: true)
            }
        case .thousandPetalBlades:
            p.draw(SungShape.slash, light, 0..<180, -w, -5, 2 * w + 14, to: (w, 7), above: true)
            for i in 0..<min(11, s.count(10)) {
                let t = i * 20, x = s.some("petal", i, -w...w), drift = s.some("drift", i, 10...54)
                p.loose.draw(SungShape.petal, s.pick([main, accent, light], i), t..<t + 720, x, 12, 5, 14, to: (x + drift, -36),
                       angle: drift, keys: [Key(t..<t + 720, angle: 250, tilt: .by(0, 180))], edge: (light, 0.4))
            }
        case .wantedPoster:
            let width = max(54, w * 2 + 12)
            p.draw(.block, main, -60..<end + 220, 0, -6, width, 2 * h + 24, angle: -3, edge: (accent, 1))
            p.draw(SungShape.camera, light, -60..<end + 220, 0, -6, width - 4, 2 * h + 20, angle: -3)
            let step = min(80, max(40, end / 50 * 10))
            for i in 0..<5 {
                let t = i * step, amount = 1000 + (s.index % 80) * 1000 + i * 225
                p.draw(SungShape.number(amount, digits: 5), accent, t..<(i == 4 ? end + 220 : t + step), 1, -h - 9, 39, 11, angle: -3, fade: (0, 0), above: true)
            }
        case .sunDanceWheel:
            let diameter = max(48, w * 2 + 14)
            p.draw(.halo, accent, 0..<end + 240, 0, 0, diameter, edge: (accent, 2))
            for i in 0..<9 {
                let a = Double(i) * 40, d = Self.direction(a)
                p.draw(SungShape.flame, i.isMultiple(of: 2) ? main : light, 0..<end + 200, d.x * diameter / 2, d.y * diameter / 2, 15, 32,
                       angle: a - 32, keys: [Key(0..<end + 200, angle: a + 220)], edge: (accent, 0.9), pivot: (0, 0))
            }
        case .stretchyPinkElastic:
            let x = (s.after ?? s.before).map { Double($0.x) } ?? (w * 2), pull = max(60, end - 80)
            for i in 0..<3 {
                let y = Double(i - 1) * 6
                p.draw(SungShape.ribbonStrand, i == 1 ? light : main, 0..<end + 110, x / 2, y, abs(x), 8, to: (0, y), way: pull..<pull + 90,
                       keys: [Key(0..<pull, stretch: .by(1, 0.28)), Key(pull..<pull + 90, stretch: .by(0.04, 1.3))], edge: (accent, 0.5))
            }
        case .waterDivination:
            let color = s.pick([main, "#BD99FF", "#6EEFC5", "#FFABBA"])
            p.draw(SungShape.glass, light, -60..<end + 120, 0, h + 11, 22, 19, opacity: 0.65)
            p.draw(.disc, color, -60..<end + 120, 0, h + 17, 20, 5, opacity: 0.72)
            p.draw(SungShape.leaf, accent, -60..<end + 120, -3, h + 20, 11, to: (4, h + 21), angle: -10, keys: [Key(0..<end, angle: 25)])
            p.pulse(color, at: 0, radius: s.pick([12.0, 15, 19]), y: h + 17, flat: 0.3)
        case .halfFrostHalfFlame:
            for i in 0..<min(5, s.count(4, atLeast: 2)) {
                let x = w * (1 + s.across(i, of: 6)), height = s.some("height", i, 20...39), t = i * 20
                p.draw(SungShape.crystal, main, t..<end + 160, -x - 4, -h, 11, height, to: (-x - 4, 0), way: t..<t + 120, angle: x, edge: (light, 0.6))
                p.draw(SungShape.flame, accent, t..<end + 160, x + 4, -h, 14, height, to: (x + 4, h), keys: [Key(t..<end + 160, hex: light, angle: -20)])
            }
        case .snapIgnition:
            p.loose.draw(SungShape.sparkle, light, -90..<90, -w - 24, h, 23, above: true)
            for i in 0..<6 {
                let t = i * 20
                p.loose.draw(.disc, i.isMultiple(of: 2) ? main : accent, t..<t + 120, -w - 24, h, 6, to: (0, 0), blur: 1)
            }
            p.draw(SungShape.flame, main, 120..<end + 340, 0, -7, 31, 38, to: (0, 21), blur: 2, keys: [Key(120..<250, hex: accent, zoom: 1.8)])
            p.pulse(light, at: 120, radius: w + 18)
        case .clapAndTransmute:
            for i in 0..<5 {
                let x = s.across(i, of: 5) * (w + 9), t = 20 * abs(2 - i)
                p.draw(SungShape.bolt, main, t..<t + 180, x, -h, 24, 9, angle: x, edge: (light, 0.6))
                p.draw(SungShape.crystal, accent, t + 60..<end + 300, x, -h - 18, 16, 29, to: (x, -h + 4), way: t + 60..<t + 170, angle: -x, edge: (main, 0.7))
            }
        case .ninePointStrike:
            for i in 0..<9 {
                let a = Double(i) * 40, d = Self.direction(a), t = i * 10
                p.draw(SungShape.impactTick, i.isMultiple(of: 3) ? accent : main, t..<t + 150, 60 * d.x, 60 * d.y, 42, 6,
                       to: (9 * d.x, 9 * d.y), way: t..<t + 80, angle: a, fade: (0, 60), above: true)
            }
            p.draw(SungShape.burst, light, 100..<280, 0, 0, 31, blur: 1)
        case .alreadyOver:
            p.loose.draw(SungShape.sparkle, main, 0..<end, w, h, 10, opacity: 0.5, keys: [Key(0..<end, angle: 90)])
            p.rays(light, at: end, count: 9)
        case .skippedSecond:
            p.echo(main, 0..<260, 0, 0, to: (-4, 0), opacity: 0.76, hollow: true)
            p.draw(SungShape.rush, accent, 0..<180, 0, 0, 2 * w, 3, to: (21, 0), edge: (main, 0.7))
        case .strangePalette:
            let colors = s.isLoud ? [main, accent, light] : [accent, main, light]
            for i in 0..<3 {
                p.draw(SungShape.louver, colors[i], 0..<end + 90, 0, Double(i - 1) * 13, w * 2 + 18, 11,
                       keys: [Key(40..<100, hex: colors[(i + 1) % 3], angle: s.isLoud ? -14 : -5)])
            }
        case .petrifySweep:
            let delay = max(0, s.start / 40 * 10 - 180) - s.start
            if delay < 0 {
                p.draw(SungShape.groundCracks, "#47454A", delay..<0, 0, 0, w * 2, 30, opacity: 0.74, fade: (20, 0), above: true)
                p.draw(.block, main, delay..<delay + 120, -w, 0, 4, h * 2, to: (w, 0), blur: 2, above: true)
            }
            for i in 0..<6 {
                let x = s.across(i, of: 6)
                p.loose.draw(s.pick(SungShape.rocks, i), accent, 0..<360, w * x, 4, 8, to: (x * 40, -31), keys: [Key(0..<320, angle: x * 240)])
            }
        default: break // Stage effects
        }
    }
}

extension KaraokeSungPass {
    mutating func pulse(_ color: String, at t: Int, radius: Double, y: Double = 0, flat: Double = 1) {
        draw(.halo, color, t..<t + 370, 0, y, radius * 0.4, radius * 0.4 * flat, blur: 0.6,
             keys: [Key(t..<t + 370, opacity: 0, zoom: 5)], fade: (0, 80))
    }

    mutating func rays(_ color: String, at t: Int, count: Int) {
        for i in 0..<count {
            let a = 360 * Double(i) / Double(count), d = KaraokeSungFXKind.direction(a)
            draw(.tail, color, t..<t + 290, 4 * d.x, 4 * d.y, 19, 3, to: (48 * d.x, 48 * d.y), angle: a, keys: [Key(t..<t + 290, zoom: 0.3)], fade: (0, 150))
        }
    }
}

// Original CC0 contours in the common, clockwise drawing space.
extension SungShape {
    static let bolt = art([poly([(-100, -9), (-19, -33), (-34, -3), (32, -23), (23, 4), (100, -4), (3, 31), (9, 6), (-58, 26), (-46, 0)])])
    static let foxJaw = art([poly([(-100, -42), (-58, -21), (-14, -31), (0, -20), (14, -31), (58, -21), (100, -42),
                                   (69, 14), (58, -2), (45, 46), (27, 2), (12, 18), (0, 7), (-12, 18), (-27, 2), (-45, 46), (-58, -2), (-69, 14)])])
    static let cog = art(Icon.ring(80, 15) + (0..<12).flatMap { moved([box(0, -88, 22, 25, 2)], turn: Double($0) * 30) }
        + (0..<6).flatMap { moved([box(0, -36, 8, 72)], turn: Double($0) * 60) })
    static let talisman = art([box(0, 0, 84, 166), box(0, 0, 68, 148, isHole: true), box(0, 0, 56, 138),
                               poly([(-20, -48), (19, -48), (2, -8), (16, -8), (-17, 47), (-6, 4), (-19, 4)], isHole: true)])
    static let crescent = art([stroke([(-45, -100, 0.6), (20, -55, 12), (41, 0, 19), (20, 55, 12), (-45, 100, 0.6)])])
    static let maskHalf = art([poly([(0, -90), (70, -68), (83, -12), (64, 40), (10, 94), (2, 34), (16, 12), (0, -20)]),
                               poly([(16, -6), (69, -39), (55, -6), (27, 6)], isHole: true), box(35, 37, 14, 35, isHole: true)])
    static let glass = art([poly([(-90, -85), (90, -85), (66, 85), (-66, 85)]), poly([(-78, -76), (78, -76), (57, 68), (-57, 68)], isHole: true)])
    static let crystal = art([poly([(-38, 71), (-24, -20), (0, -100), (36, -4), (42, 90), (-9, 100)])])
    static let impactTick = art([poly([(-80, -4), (100, 0), (-80, 4)]), box(-92, 0, 6, 24), box(-79, 0, 5, 15)])
}
