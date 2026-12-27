import CoreGraphics
import Foundation

// MARK: - 20k Mood, Drama & Comedy

extension KaraokeSungFXKind {
    func moodDrama(_ s: Stage, _ main: String, _ accent: String, _ light: String, _ p: inout Pass) {
        let end = max(100, s.length), w = s.half, h = s.high
        switch self {
        case .stillPatternFabric:
            let crop = CGSize.by(2 * w, 2 * h)
            p.draw(.block, accent, 0..<end + 100, 0, 0, 2 * w + 4, 2 * h + 4, opacity: 0.65, crop: crop)
            // The pattern stays pinned to the script. Only the lyric moves.
            p.draw(SungShape.damask, main, 0..<end + 100, 0, 0, 2 * w + 30, 2 * h + 24, edge: (light, 0.4), crop: crop)
        case .medicineSellersScales:
            let x = w + 16, y = h + 9, angle = s.pick([-14.0, 12, -9])
            p.draw(SungShape.stand, accent, -60..<end + 240, x, y - 4, 14, 28, edge: (light, 0.4))
            p.draw(SungShape.balance, main, -60..<end + 240, x, y, 36, 18, angle: angle,
                   keys: [Key(0..<end, angle: -angle), Key(end..<end + 190, angle: 0)], edge: (light, 0.35))
            for i in 0..<3 {
                let t = 80 * i
                p.draw(.halo, light, t..<t + 390, x, y, 10, keys: [Key(t..<t + 390, opacity: 0, zoom: 4)])
            }
        case .outOfStepReflection:
            p.echo(main, 110..<end + 500, 0, -h * 2, to: (8, -h * 2 - 12), opacity: 0.45, inverted: true)
            p.draw(SungShape.wave(turns: 2, wide: 120, high: 6, half: 1.8), light, 60..<end + 490, 0, -h - 3, w * 2 + 24,
                   to: (5, -h - 4), opacity: 0.62, keys: [Key(60..<end + 420, hex: accent, stretch: .by(1.3, 1))])
        case .colorlessToColor:
            let t = s.bloomMs - s.start
            p.draw(.disc, accent, -s.start..<s.lineEnd - s.start, 0, 0, 2 * w + 18, 2 * h, opacity: 0.22, blur: 5,
                   keys: [Key(t..<t + 150, opacity: 0.74, hex: main), Key(t + 150..<t + 530, opacity: 0.28, zoom: 1.3)])
            p.loose.draw(SungShape.sparkle, light, t..<t + 380, w, h, 14, to: (w + 5, h + 9), keys: [Key(t..<t + 380, opacity: 0, angle: 90)])
        case .pencilSketchSeconds:
            let t = s.lineEnd * 3 / 50 * 10 - s.start
            for i in 0..<min(5, s.count(3, atLeast: 2)) {
                let begin = t + i * 60
                p.draw(SungShape.hatching, i.isMultiple(of: 2) ? main : light, begin..<begin + s.lineEnd, -w, 0, 2 * w, 2 * h,
                       to: (0, 0), way: begin..<begin + 120, opacity: 0.45, angle: i.isMultiple(of: 2) ? 0 : 90, above: true)
            }
        case .puzzleLock:
            for i in 0..<4 {
                let a = Double(i) * 90, d = Self.direction(a), t = i * 30
                p.draw(SungShape.jigsaw, i.isMultiple(of: 2) ? main : accent, t..<end + 250, d.x * (w + 40), d.y * (h + 40), 22, 26,
                       to: (d.x * (w + 2), d.y * (h + 2)), way: t..<t + 140, angle: a, edge: (light, 0.8))
            }
            p.pulse(light, at: 230, radius: w + 15)
        case .curiosityVines:
            let x = s.after.map { Double($0.x) } ?? (1.6 * w), reach = min(360, end)
            p.draw(SungShape.vine, main, 0..<end + 420, 0, -h, 0.03 * abs(x), 19, to: (x / 2, -h + 2), way: 0..<reach,
                   keys: [Key(0..<reach, stretch: .by(33, 1))], isMirrored: x < 0)
            for i in 1...3 {
                let t = reach * i / 30 * 10, dx = x * Double(i) / 3, y = -h + (i == 2 ? -3 : 6)
                p.draw(SungShape.rosePetals, i == 2 ? light : accent, t..<end + 440, dx, y, 3, keys: [Key(t..<t + 180, zoom: 3, angle: 90)])
                p.draw(SungShape.leaf, main, t..<end + 360, dx - 4, y + 2, 8, angle: 40)
            }
        case .starPupil:
            let color = s.index.isMultiple(of: 2) ? light : accent
            p.draw(SungShape.eyelids, main, -60..<end + 160, 0, 0, 2 * w + 42, 44, keys: [Key(end..<end + 140, stretch: .by(1, 0.08))], edge: (accent, 1))
            p.draw(.disc, s.index.isMultiple(of: 2) ? accent : light, 0..<end + 50, 0, 0, 34)
            p.loose.draw(SungShape.sparkle, color, 0..<end + 100, 0, 0, 12, keys: [Key(0..<90, zoom: 3.6), Key(90..<end + 90, zoom: 1.5, angle: 90)], above: true)
        case .socialMeltdown:
            for i in 0..<4 {
                let t = i * 40, shift = i.isMultiple(of: 2) ? 5.0 : -5
                p.echo(i < 2 ? main : accent, t..<t + 80, shift, 0, to: (-shift, -4), opacity: 0.54)
                p.draw(.block, light, t..<t + 100, w, h - Double(i) * 9, w, 3, to: (-w, h - Double(i) * 9), above: true)
            }
            p.draw(s.pick(SungShape.puffs), main, end - 50..<end + 420, 0, -4, w * 2, 24, to: (0, -h - 5), way: end - 50..<end + 100,
                   keys: [Key(end..<end + 110, stretch: .by(1.8, 0.44)), Key(end + 110..<end + 240, stretch: .by(1.4, 0.6))], edge: (accent, 1.2))
        case .xRayZap:
            p.draw(SungShape.eyelids, accent, 0..<230, 0, 0, w * 2 + 14, h * 2 + 4, blur: 1.6)
            p.draw(SungShape.ribs, light, 0..<230, 0, 0, 2 * w, h * 2, keys: [Key(50..<100, hex: main), Key(100..<140, hex: light)], fade: (0, 60), above: true)
            for side in [-1.0, 1] {
                p.draw(SungShape.bolt, main, 0..<280, w * side, -8, 42, 12, to: (side * (w + 9), 9), angle: 72, edge: (light, 0.5), above: true)
            }
        default: break
        }
    }
}

extension SungShape {
    static let damask = art((-2...2).flatMap { row in
        (-2...2).flatMap { col in
            moved([poly([(0, -21), (16, 0), (0, 21), (-16, 0)]), poly([(0, -12), (9, 0), (0, 12), (-9, 0)], isHole: true), Icon.disc(0, 0, 3)],
                  x: Double(col) * 42, y: Double(row) * 48)
        }
    }, side: 400)
    static let stand = art([box(0, 0, 8, 143), box(0, 71, 80, 12, 4), Icon.disc(0, -70, 12)])
    static let balance: Art = {
        let pan = [Icon.bar(0, -35, -27, 21, 2), Icon.bar(0, -35, 27, 21, 2), poly([(-32, 21), (32, 21), (14, 39), (-14, 39)])]
        return art([box(0, -35, 144, 7)] + moved(pan, x: -66) + moved(pan, x: 66))
    }()
    static let hatching = art((-4...4).map { i in Icon.bar(Double(i) * 19 - 18, 67, Double(i) * 19 + 18, -67, 1.5) })
    static let jigsaw = art([box(0, 0, 116, 134, 8), Icon.disc(0, -66, 22), Icon.disc(0, 65, 23, isHole: true), Icon.disc(58, 0, 19)])
    static let vine = art([stroke([(-100, 0, 5), (-63, -21, 4), (-27, -5, 4), (22, 21, 3), (74, 10, 3), (85, -20, 2), (62, -28, 2), (58, -10, 1)])])
    static let ribs = art([box(0, 0, 9, 180, 3)] + (0..<5).flatMap { i in
        let y = Double(i) * 30 - 68, w = 76 - Double(i * 6)
        return [-1.0, 1].map { side in stroke([(0, y, 5), (side * w * 0.7, y - 6, 5), (side * w, y + 8, 4), (side * w * 0.6, y + 17, 1)]) }
    })
}
