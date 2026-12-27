import CoreGraphics
import Foundation

/// How the second round of **Endless Loop** differs from the first one. A line always has the same difference.
struct KaraokeEndlessLoop {
    let side: Double
    /// Shares of the length and the height of the row.
    let reach: Double
    let drop: Double
    let tilt: Double
    let first: String
    let second: String

    init(_ engine: KaraokeEffectVariationEngine, _ kind: KaraokeWholeLineTransition) {
        func roll(_ place: Int, _ low: Double, _ high: Double) -> Double { engine.sample(key: kind.rawValue, syllable: 0, particle: place, low: low, high: high) }
        let hues = ["#4BE8FF", "#7FB4FF", "#B79CFF", "#FF9BD0", "#FFB37A", "#9BE86F"], place = min(hues.count - 1, Int(roll(0, 0, Double(hues.count))))
        // The next color or the one after it, so the change is a small one.
        (first, second) = (hues[place], hues[(place + (roll(1, 0, 1) < 0.5 ? 1 : 2)) % hues.count])
        side = roll(2, 0, 1) < 0.5 ? -1 : 1
        reach = roll(3, 0.3, 0.48)
        drop = roll(4, 0.14, 0.32) * (roll(5, 0, 1) < 0.5 ? -1 : 1)
        tilt = roll(6, 2, 6) * (roll(7, 0, 1) < 0.5 ? -1 : 1)
    }
}

/// Original CC0 drawings of the second half, all of them exactly as large as they are drawn.
private enum ActionShape {
    typealias Icon = KaraokeIconArt
    typealias Sung = SungShape
    typealias Base = StylizedShape

    // Cards
    private static let cardFrame = Base.frame(100, 150, 7, 9) + Base.frame(80, 130, 2.5, 5)
    static let seal = Base.fill(cardFrame + Icon.ring(30, 4) + [Icon.star(4, 26, 9), Icon.disc(0, -48, 6), Icon.disc(0, 48, 6)])
    static let pieces: [String] = {
        let marks: [[VectorOutline.Contour]] = [
            [Icon.star(8, 28, 15)], [Icon.crescent(28)], Icon.ring(28, 6) + [Icon.disc(0, 0, 10)], [Icon.star(5, 30, 13)], [Icon.poly([(0, -32), (22, 0), (0, 32), (-22, 0)])],
        ]
        return marks.map { Base.fill(cardFrame + $0) }
    }()
    static let flare = Base.fill([Icon.star(16, 100, 34)])
    static let swirl = Base.fill([Sung.stroke([(-100, 24, 1), (-52, -22, 9), (4, 6, 11), (52, -24, 8), (100, 18, 1)])])
    // The body of the capsule has the outline of all of it, so both parts turn around the same middle.
    static let capsule = Base.fill([Icon.capsule(0, -100, 100, 44)])
    static let capsuleCap = Base.fill([Icon.capsule(0, -100, 100, 44), Base.box(0, 46, 70, 84, 26, hole: true)])
    // Sand
    static let shellLeft = Base.fill([Sung.soft([(100, -100), (30, -86), (-60, -44), (-100, 6), (-66, 52), (20, 90), (100, 100)]), Icon.poly([(60, -96), (100, -100), (100, 100), (60, 94)])])
    static let sandBands: String = {
        let bands: [VectorOutline.Contour] = [-60.0, -28, 4, 36, 66].map { (y: Double) in Sung.stroke([(-86 + abs(y) * 0.6, y, 1), (-30, y - 9, 5), (30, y + 7, 5), (96, y - 5, 2)]) }
        return Base.fill(bands)
    }()
    // Three machines, all with the nose to the right
    static let machines: [String] = {
        let dart = Icon.poly([(-100, -10), (-60, -16), (-74, -66), (-40, -62), (10, -18), (62, -14), (100, 0), (62, 14), (10, 18), (-40, 62), (-74, 66), (-60, 16), (-100, 10)])
        let twin = Icon.poly([
            (-100, -58), (30, -58), (58, -40), (30, -26), (-30, -24), (-20, -14), (64, -12), (100, 0),
            (64, 12), (-20, 14), (-30, 24), (30, 26), (58, 40), (30, 58), (-100, 58), (-84, 24), (-84, -24),
        ])
        let crawler = [Base.box(-10, 0, 170, 74, 26), Base.box(82, 0, 36, 24, 8), Base.box(-20, -46, 110, 20, 6), Base.box(-20, 46, 110, 20, 6), Base.box(26, 0, 48, 26, 10, hole: true)]
        return [Base.fill([dart, Icon.oval(44, 0, 18, 6, 0, isHole: true)]), Base.fill([twin, Icon.oval(50, 0, 16, 5, 0, isHole: true)]), Base.fill(crawler)]
    }()
    // Armor
    static let corner = "m 0 0 l 100 0 80 30 40 30 30 44 30 80 0 100"
    static let cornerTrim = "m 0 0 l 100 0 92 12 14 12 12 90 0 100"
    static let guardPlate = Base.fill([Icon.poly([(-30, -100), (30, -76), (30, 76), (-30, 100), (-10, 0)])])
    static let helm = Base.fill([Icon.poly([(0, -100), (26, -34), (92, -70), (60, 4), (74, 60), (30, 44), (0, 100), (-30, 44), (-74, 60), (-60, 4), (-92, -70), (-26, -34)]), Icon.poly([CGPoint(x: 0, y: -30), CGPoint(x: 16, y: 6), CGPoint(x: 0, y: 40), CGPoint(x: -16, y: 6)], isHole: true)])
    // A colony
    static let hull = Base.fill([Base.box(0, 0, 200, 60, 8), Base.box(-104, 0, 24, 74, 6), Base.box(104, 0, 24, 74, 6), Icon.poly([(116, -20), (150, 0), (116, 20)]), Base.box(-124, 0, 24, 30, 6)])
    static let hullWindows: String = {
        let rows: [VectorOutline.Contour] = [-20.0, 0, 20].flatMap { (y: Double) in (0..<9).map { Base.box(Double($0) * 21 - 84, y, 14, 7) } }
        return Base.fill(rows)
    }()
    // Stage
    static let tape = Base.fill([Icon.bar(-100, -100, 100, 100, 15), Icon.bar(-100, 100, 100, -100, 15)])
    static let crown = Base.fill([Icon.poly([(-90, 60), (-100, -40), (-48, 4), (0, -76), (48, 4), (100, -40), (90, 60)]), Icon.disc(0, -82, 12), Icon.disc(-100, -46, 10), Icon.disc(100, -46, 10), Base.box(0, 40, 160, 7, hole: true)])
    /// Two steps of one walk.
    static let walkers: [String] = {
        let body: [VectorOutline.Contour] = [Icon.disc(0, -82, 18), Base.box(0, -26, 34, 74, 14)]
        let wide: [VectorOutline.Contour] = [Icon.bar(-4, 6, -34, 90, 9), Icon.bar(4, 6, 32, 90, 9), Icon.bar(0, -48, -36, 2, 7), Icon.bar(0, -48, 36, 0, 7)]
        let close: [VectorOutline.Contour] = [Icon.bar(-3, 6, -12, 90, 9), Icon.bar(3, 6, 36, 60, 9), Icon.bar(0, -48, -36, -20, 7), Icon.bar(0, -48, 16, 8, 7)]
        return [Base.fill(body + wide), Base.fill(body + close)]
    }()
    /// A sleeve and a flat hand that reaches to the right.
    static let sweepHand = Base.fill([
        Icon.poly([(-150, -46), (-54, -30), (-48, 34), (-150, 58)]), Sung.soft([(-60, -24), (-10, -30), (20, -26), (24, 10), (0, 30), (-56, 26)]),
        Sung.stroke([(6, -22, 8), (52, -26, 7.5), (100, -22, 5)]), Sung.stroke([(10, -8, 8), (60, -9, 7.5), (112, -4, 5)]), Sung.stroke([(8, 7, 8), (54, 9, 7), (98, 13, 5)]), Sung.stroke([(-20, 18, 9), (14, 34, 8), (40, 40, 5)]),
    ])
    static let house = Base.fill([
        Icon.poly([(-100, -8), (0, -96), (100, -8)]), Base.box(56, -66, 20, 44), Base.box(0, 44, 156, 106), Base.box(0, 62, 40, 70, 4, hole: true),
        Base.box(-48, 30, 32, 30, 3, hole: true), Base.box(48, 30, 32, 30, 3, hole: true),
    ])
    static let dash = "m 0 40 l 86 0 100 50 86 100 0 60"
    static let cross = Base.fill([Base.box(0, 0, 100, 3), Base.box(0, 0, 3, 100)])
    static let loopArrow = Base.fill([Icon.band(100, 82, 30, 325), Icon.poly([(56, -108), (34, -62), (8, -100)])])
    static let mosaic: [String] = {
        let steps: [VectorOutline.Contour] = [Base.box(-26, 0, 44, 100), Base.box(26, -26, 44, 44), Base.box(26, 26, 44, 44)]
        let sail: [VectorOutline.Contour] = [Icon.poly([(0, -50), (50, 50), (-50, 50)]), Icon.oval(0, 20, 12, 12, 0, isHole: true)]
        return [Base.fill(Base.frame(100, 100, 12) + [Base.box(0, 0, 44, 44)]), Base.fill(steps), Base.fill(Base.frame(100, 100, 9) + Icon.ring(30, 9)), Base.fill(sail)]
    }()
    static let spiral: String = {
        let points: [(Double, Double, Double)] = (0...26).map { (place: Int) in
            let share = Double(place) / 26, angle = share * 5.2 * Double.pi, radius = 6 + 90 * share
            return (radius * cos(angle), radius * sin(angle), 4 + 3 * share)
        }
        return Base.fill([Sung.stroke(points, steps: 2)])
    }()
}

extension KaraokeTransitionPack {
    func stylizedActionStage() { if kind.group == .cardsAction { cardsAndAction() } else { stageAndFlourish() } }

    /// Parts of one drawing in different colors, the later ones on top.
    private func layers(_ parts: [(path: String, color: String)], _ body: (String, String) -> Void) { for part in parts { body(part.path, part.color) } }

    // MARK: T79–T88, T90 and T93

    private func cardsAndAction() {
        typealias Art = ActionShape
        switch kind {
        case .sealIntoCard:
            let high = h * 1.06, wide = high * 0.66
            behind {
                draw(dot, "#FFE3A0", 0, 0.92, mid, h * 1.1, h * 1.1, zoom: 1.5, alpha: "90", blur: 8)
                for i in 0..<8 {
                    let side = i.isMultiple(of: 2) ? -1.0 : 1, y = (Double(i / 2) - 1.5) * 0.26
                    draw(Art.swirl, [pink, gold, "#FF5C93", "#FFE3A0"][i / 2], 0.2 + Double(i) * 0.02, 0.92, at(side * 0.02, y * 0.3), h * 0.4, h * 0.14, to: at(side * 0.27, y),
                         turn: side * 40, spin: -side * 6, alpha: "18", reshape: (w * 0.46, h * 0.3))
                }
            }
            layers([(tile, "#7A1E4B"), (Art.seal, gold)]) { path, color in
                let inset = path == tile ? 0.95 : 1
                draw(path, color, 0, 0.2, mid, wide * inset, high * inset, fade: 0)
                draw(path, color, 0.2, 0.36, mid, wide * inset, high * inset, fade: 0, flip: 88)
            }
            sparks(10, at: mid, start: 0.3, end: 0.8, color: gold, reach: 0.9)
        case .fiveSealedPieces:
            let high = h * 0.92, wide = high * 0.66
            behind {
                draw(Art.flare, "#FFD45C", 0.54, 0.95, mid, h * 0.6, h * 0.6, alpha: "30", blur: 1, reshape: (min(w * 1.1, h * 6), h * 2))
                draw(Art.flare, white, 0.54, 0.8, mid, h * 0.4, h * 0.4, alpha: "50", blur: 2, reshape: (min(w * 0.8, h * 4), h * 1.4))
            }
            for i in 0..<5 {
                let slot = Double(i - 2), place = at(slot * tall(0.62), abs(slot) * abs(slot) * 0.07 - 0.04), lean = -slot * 9, t = Double(i) * 0.03
                layers([(tile, "#2B1A3E"), (Art.pieces[i], "#F6C64B")]) { path, color in
                    let inset = path == tile ? 0.95 : 1
                    draw(path, color, t, 0.26, at(0, 0.7), wide * inset, high * inset, to: place, turn: 0, spin: lean, fade: 0)
                    draw(path, color, 0.26, 0.42, place, wide * inset, high * inset, turn: lean, fade: 0)
                    draw(path, color, 0.42, 0.55, place, wide * inset, high * inset, to: mid, turn: lean, spin: 0, fade: 0)
                }
            }
            draw(ring, white, 0.55, 0.85, mid, h * 0.7, h * 0.7, zoom: 3.4, alpha: "30")
            sparks(14, at: mid, start: 0.55, end: 0.95, color: "#FFE9A8", reach: 1.2)
        case .capsuleToss:
            let high = h * 0.72, wide = high * 0.44, start = at(-0.46, 0.2), top = at(-0.2, -0.62)
            let number = SungShape.number(3, digits: 1), size = 30 * h / number.height
            layers([(Art.capsule, white), (Art.capsuleCap, red)]) { path, color in
                draw(path, color, 0, 0.14, start, wide, high, turn: 24, fade: 0)
                draw(path, color, 0.14, 0.29, start, wide, high, to: top, turn: 24, spin: -220, fade: 0)
                draw(path, color, 0.29, 0.45, top, wide, high, to: mid, turn: 140, spin: -90, fade: 0)
            }
            draw(number.path, white, 0, 0.14, CGPoint(x: start.x - high * 0.09, y: start.y - high * 0.2), size, size, turn: 24, fade: 0)
            loose { draw(glint, gold, 0.04, 0.2, CGPoint(x: start.x + wide * 0.4, y: start.y - high * 0.55), h * 0.16, h * 0.16, zoom: 1.8) }
            for i in 0..<16 {
                let angle = Double(i) * 2.4, r = i < 6 ? 0.1 : sample(i, 0.3, 0.62), from = at(cos(angle) * tall(0.08), sin(angle) * 0.08)
                draw(dot, i % 3 == 0 ? "#DDE5EE" : white, 0.42 + Double(i % 4) * 0.015, 0.94, from, h * 0.4, h * 0.4, to: at(cos(angle) * (tall(r) + r * 0.36), sin(angle) * r * 0.8), zoom: i < 6 ? 1.9 : 1.4, alpha: "38", blur: 3, fade: 110)
            }
            draw(ring, white, 0.42, 0.7, mid, h * 0.4, h * 0.4, zoom: 3.6, alpha: "40")
        case .twoFingerTeleport:
            for i in 0..<14 {
                let side = i.isMultiple(of: 2) ? -1.0 : 1, y = (Double(i) - 6.5) / 14, t = sample(i, 0, 0.14)
                draw(IconicShape.streak, i % 3 == 0 ? white : cyan, t, t + 0.42, at(side * sample(i + 20, 0.5, 0.86), y), w * 0.36, sample(i + 40, 1.5, 4) * u, to: at(side * 0.04, y * 0.7), turn: side > 0 ? 180 : 0, alpha: "20", reshape: (w * 0.06, 1.5 * u))
            }
            // The two fingers that everything starts from.
            for side in [-1.0, 1] { draw(StylizedShape.fill([StylizedShape.box(0, 0, 30, 100, 15)]), "#FFE2C4", 0, 0.24, at(side * tall(0.055), 0.04), h * 0.09, h * 0.42, turn: 4) }
            for i in 0..<3 { draw(ring, i == 1 ? white : cyan, Double(i) * 0.12, Double(i) * 0.12 + 0.36, at(0, -0.14), h * 0.2, h * 0.2, zoom: 4.6, alpha: "30") }
        case .shellOfSand:
            let sands = ["#C6964A", "#8F6227", "#E6C583"]
            for i in 0..<8 {
                let angle = Double(i) * .pi / 4
                draw(StylizedShape.cloud, sands[2], 0, 0.24, at(cos(angle) * tall(0.55), sin(angle) * 0.5), h * 0.34, h * 0.24, to: at(cos(angle) * tall(0.08), sin(angle) * 0.08), zoom: 0.5, alpha: "38", blur: 2)
            }
            for (path, color, inset) in [(Art.shellLeft, sands[0], 1.0), (Art.sandBands, sands[1], 0.86)] {
                for side in [-1.0, 1] {
                    let turn = side < 0 ? 0.0 : 180
                    draw(path, color, 0.06, 0.42, at(side * tall(0.05)), h * 0.14 * inset, h * 0.2 * inset, to: at(side * 0.255), turn: turn, fade: 0, reshape: (w * 0.52 * inset, h * 1.12 * inset))
                    draw(path, color, 0.42, 0.5, at(side * 0.255), w * 0.52 * inset, h * 1.12 * inset, turn: turn, fade: 0)
                    draw(path, color, 0.5, 0.95, at(side * 0.255), w * 0.52 * inset, h * 1.12 * inset, to: at(side * 0.755), turn: turn, fade: 90, link: .joins)
                }
            }
            for i in 0..<22 {
                let side = i.isMultiple(of: 2) ? -1.0 : 1, y = sample(i, -0.5, 0.5), t = 0.4 + Double(i % 7) * 0.05, size = sample(i + 60, 3, 8) * u
                loose { draw(IconicShape.shard, sands[i % 3], t, min(1, t + 0.4), at(side * sample(i + 30, 0.02, 0.2), y), size, size, to: at(side * sample(i + 30, 0.4, 0.62), y + 0.34), spin: 300) }
            }
        case .cloudSplitter:
            for side in [-1.0, 1] {
                for (from, to, a, b) in [(0.0, 0.36, 0.0, 0.0), (0.36, 0.94, 0.0, 0.62)] {
                    draw(tile, "#EDF3FA", from, to, at(0, side * (0.25 + a)), w * 0.98, h * 0.54, to: b == 0 ? nil : at(0, side * (0.25 + b)), blur: 5, fade: b == 0 ? 0 : 90, link: .joins)
                    for i in 0..<7 {
                        let x = (Double(i) - 3) / 7.2, color = i.isMultiple(of: 2) ? white : "#D3DFEC", y = 0.3 + (i.isMultiple(of: 2) ? 0.05 : -0.04)
                        draw(StylizedShape.cloud, color, from, to, at(x, side * (y + a)), w * 0.21, h * 0.54, to: b == 0 ? nil : at(x * 1.08, side * (y + b * 1.15)), turn: side < 0 ? 0 : 180, blur: 1, fade: b == 0 ? 0 : 90, link: .joins)
                    }
                }
            }
            draw(Art.dash, white, 0.16, 0.36, at(-0.7), w * 0.5, 10 * u, to: at(0.5), fade: 0)
            draw(tile, white, 0.28, 0.6, mid, w * 1.04, 5 * u, blur: 1, reshape: (w * 1.04, h * 0.9 * 0.02))
            draw(ring, "#BFE4FF", 0.3, 0.72, at(0.46), h * 0.24, h * 0.5, zoom: 2.6, alpha: "20")
        case .threeMachineCombine:
            let hues = [red, gold, blue], orders = [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]]
            let order = orders[engine.variantIndex(key: kind.rawValue, count: orders.count, syllable: index)], side = h * 0.78
            for (turn, craft) in order.enumerated() {
                let dock = at(Double(craft - 1) * tall(0.74)), t = Double(turn) * 0.14, from = [at(-0.8, -0.9), at(0, 1.5), at(0.8, -0.9)][(craft + (sample(9, 0, 1) < 0.5 ? 0 : 1)) % 3]
                let heading = atan2(from.y - dock.y, dock.x - from.x) * 180 / .pi
                draw(IconicShape.streak, white, t, t + 0.2, CGPoint(x: from.x, y: from.y), h * 0.9, h * 0.12, to: dock, turn: heading, alpha: "60", blur: 2)
                draw(Art.machines[craft], hues[craft], t, t + 0.18, from, side, side * 0.72, to: dock, turn: heading, spin: 0, fade: 0)
                draw(Art.machines[craft], hues[craft], t + 0.18, 0.54, dock, side, side * 0.72, fade: 0)
                draw(Art.machines[craft], hues[craft], 0.54, 0.84, dock, side, side * 0.72, to: at(Double(craft - 1) * tall(0.3)), zoom: 1.7, alpha: "10", fade: 110, link: .joins)
                loose { draw(glint, white, t + 0.16, t + 0.32, dock, h * 0.3, h * 0.3, spin: 90, zoom: 1.9) }
            }
            draw(ring, white, 0.52, 0.84, mid, h * 0.6, h * 0.6, zoom: 4, alpha: "10")
            sparks(12, at: mid, start: 0.52, end: 0.94, color: gold, reach: 1.2)
        case .armorFromStatue:
            let corners = [(-1.0, -1.0, 0.0), (1, -1, -90), (1, 1, 180), (-1, 1, 90)]
            for (number, corner) in corners.enumerated() {
                let home = at(corner.0 * tall(0.26), corner.1 * 0.25), rest = at(corner.0 * (0.5 - tall(0.2)), corner.1 * 0.36), t = 0.24 + Double(number) * 0.03
                layers([(Art.corner, "#C9D6E6"), (Art.cornerTrim, "#F2B93B")]) { path, color in
                    draw(path, color, 0, t, home, h * 0.46, h * 0.46, turn: corner.2, fade: 0)
                    draw(path, color, t, 0.62, home, h * 0.46, h * 0.46, to: rest, turn: corner.2, spin: corner.2 + (number.isMultiple(of: 2) ? 360 : -360), fade: 0)
                    draw(path, color, 0.62, 0.96, rest, h * 0.46, h * 0.46, turn: corner.2, link: .joins)
                }
                loose { draw(glint, white, 0.6, 0.82, rest, h * 0.2, h * 0.2, spin: 90, zoom: 2) }
            }
            for side in [-1.0, 1] {
                draw(Art.guardPlate, "#8FA6C2", 0, 0.28, at(side * tall(0.42)), h * 0.16, h * 0.72, turn: side < 0 ? 180 : 0, fade: 0)
                draw(Art.guardPlate, "#8FA6C2", 0.28, 0.62, at(side * tall(0.42)), h * 0.16, h * 0.72, to: at(side * 0.52), turn: side < 0 ? 180 : 0, fade: 0)
                draw(Art.guardPlate, "#8FA6C2", 0.62, 0.96, at(side * 0.52), h * 0.16, h * 0.72, turn: side < 0 ? 180 : 0, link: .joins)
            }
            draw(Art.helm, "#F2B93B", 0, 0.26, mid, h * 0.5, h * 0.56, fade: 0)
            draw(Art.helm, "#F2B93B", 0.26, 0.56, mid, h * 0.5, h * 0.56, zoom: 1.9, alpha: "20", fade: 110, link: .joins)
            draw(IconicShape.streak, white, 0.04, 0.24, at(-tall(0.5), -0.3), h * 0.5, h * 0.08, to: at(tall(0.4), 0.3), turn: -36, blur: 2)
        case .fallingColony:
            let up = skyHop < 0 ? -1.0 : 1, long = min(w * 0.86, h * 5), high = h * 1.25, from = at(0.4, -2.3 * up)
            draw(IconicShape.streak, "#FF8A3C", 0.06, 0.56, CGPoint(x: from.x + long * 0.3, y: from.y - high * 0.7 * up), long, high * 0.7, to: CGPoint(x: mid.x + long * 0.3, y: mid.y - high * 0.6 * up), turn: 208 * up, alpha: "60", blur: 7)
            layers([(Art.hull, "#333E52"), (Art.hullWindows, "#FFE0A0")]) { path, color in
                let inset = path == Art.hull ? (long, high) : (long * 0.64, high * 0.64)
                draw(path, color, 0, 0.56, from, inset.0, inset.1, to: at(0, -0.1 * up), turn: 214 * up, spin: 196 * up, fade: 0)
            }
            draw(tile, white, 0.56, 0.95, mid, w * 1.5, h * 1.5, fade: 0, cap: 80)
            for (i, color) in [white, "#FFB56B", "#8FA6C2"].enumerated() { draw(ring, color, 0.6 + Double(i) * 0.06, 0.94, mid, h * 0.5, h * 0.4, alpha: "30", reshape: (w * 1.2, h * 1.7)) }
            for i in 0..<14 {
                let x = sample(i, -0.4, 0.4), size = sample(i + 30, 4, 11) * u
                loose { draw(IconicShape.shard, i.isMultiple(of: 2) ? "#333E52" : "#FFB56B", 0.6, sample(i + 40, 0.8, 1), at(x, 0.1), size, size, to: at(x * 1.5, sample(i + 20, -0.95, -0.3) * up), spin: 400) }
            }
        case .spaceDivide:
            draw(tile, white, 0, 0.3, mid, 3 * u, h * 0.08, blur: 1, fade: 0, reshape: (5 * u, h * 1.16))
            draw(tile, cyan, 0, 0.3, mid, 9 * u, h * 0.08, alpha: "60", blur: 5, fade: 0, reshape: (18 * u, h * 1.16))
            for side in [-1.0, 1] {
                // The edges of the cut run with the opening, so the letters come out of the light.
                draw(tile, "#22D3FF", 0.3, 0.94, at(side * 0.005), 20 * u, h * 1.16, to: at(side * 0.5), alpha: "50", blur: 6, link: .joins)
                draw(tile, white, 0.3, 0.94, mid, 4 * u, h * 1.16, to: at(side * 0.5), blur: 1, link: .joins)
                draw(tile, "#1C2B47", 0, 0.3, at(side * 0.25, 0.42), w * 0.5, h * 0.13, fade: 0)
                draw(tile, "#1C2B47", 0.3, 0.94, at(side * 0.25, 0.42), w * 0.5, h * 0.13, to: at(side * 0.72, 0.42), link: .joins)
                draw(tile, cyan, 0, 0.3, at(side * 0.25, 0.355), w * 0.5, 2 * u, fade: 0)
                draw(tile, cyan, 0.3, 0.94, at(side * 0.25, 0.355), w * 0.5, 2 * u, to: at(side * 0.72, 0.355), link: .joins)
                for i in 0..<4 {
                    let x = side * (0.06 + Double(i) * 0.12)
                    draw(tile, cyan, 0, 0.3, at(x, 0.42), 2 * u, h * 0.13, turn: side * 24, alpha: "50", fade: 0)
                    draw(tile, cyan, 0.3, 0.94, at(x, 0.42), 2 * u, h * 0.13, to: at(x + side * 0.47, 0.42), turn: side * 24, alpha: "50", link: .joins)
                }
            }
            sparks(8, at: at(0, 0.38), start: 0.26, end: 0.66, color: white, reach: 0.6)
        case .burntToWhiteAsh:
            for i in 0..<30 {
                let share = (Double(i) + 0.5) / 30, t = share * 0.62, isEmber = i % 5 == 0, size = sample(i, 3, isEmber ? 5 : 10) * u, y = sample(i + 40, -0.3, 0.3)
                // Ash comes together here, so on the way out the same flakes drift off the letters that are gone.
                loose { draw(isEmber ? dot : IconicShape.shard, isEmber ? "#FF8A3C" : i.isMultiple(of: 2) ? "#ECEFF2" : "#B4BAC4", max(0, t - 0.34), t + 0.05, at(share - 0.5 + sample(i + 80, 0.06, 0.22), y - sample(i + 60, 0.35, 0.8)),
                     size, size, to: at(share - 0.5, y), turn: sample(i, -160, 160), spin: 0, blur: isEmber ? 1 : 0, fade: 60) }
            }
            draw(tile, "#FFB070", 0, 0.62, at(-0.5), 3 * u, h * 0.8, to: at(0.5), alpha: "60", blur: 3)
        case .cardSweep:
            let wide = h * 2.1, high = h * 0.84
            for (shift, color) in [(3.0, white), (0, "#1A1B2B")] {
                func hand(_ x: Double) -> CGPoint { let p = at(x, 0.06); return CGPoint(x: p.x - shift * u, y: p.y - shift * u) }
                let rest = hand(-0.5 - tall(0.72))
                draw(Art.sweepHand, color, 0.1, 0.64, hand(1.05), wide, high, to: rest, turn: 6, spin: 0, fade: 0)
                draw(Art.sweepHand, color, 0.64, 1, rest, wide, high, to: hand(-0.5 - tall(1.8)), link: .joins)
            }
            for i in 0..<5 { draw(IconicShape.streak, i.isMultiple(of: 2) ? white : "#E8C88A", 0.1 + Double(i) * 0.03, 0.6, at(0.9, (Double(i) - 2) * 0.17), w * 0.4, 2.5 * u, to: at(-0.1, (Double(i) - 2) * 0.17), turn: 180, alpha: "40") }
            for i in 0..<4 {
                let y = sample(i, -0.3, 0.3)
                for (color, inset) in [("#3F6B52", 1.0), ("#FAF3DF", 0.86)] {
                    draw(tile, color, 0.06, 0.5 + Double(i) * 0.06, at(0.7 + Double(i) * 0.06, y - 0.8), h * 0.22 * inset, h * 0.32 * inset, to: at(sample(i + 8, -0.3, 0.3), y), turn: 260 + Double(i) * 70, spin: 10, zoom: 0.7, fade: 60)
                }
            }
        default: break
        }
    }

    // MARK: T91, T92 and T97–T101

    private func stageAndFlourish() {
        typealias Art = ActionShape
        switch kind {
        case .centerStageMark:
            behind {
                draw(StylizedShape.shaft, "#FFE9A8", 0, 0.94, at(0, -0.45), h * 1.2, h * 1.9, zoom: 1.2, alpha: "A8", blur: 5)
                draw(Art.tape, "#FF3FA4", 0, 0.1, at(0, 0.1), h * 1.5, h * 1.3, turn: 14, spin: 0, fade: 0, reshape: (h * 0.86, h * 0.66))
                draw(Art.tape, "#FF3FA4", 0.1, 0.94, at(0, 0.1), h * 0.86, h * 0.66, link: .joins)
                draw(Art.tape, "#FF3FA4", 0.1, 0.94, at(0, 0.1), h * 0.94, h * 0.74, alpha: "80", blur: 6)
            }
            for (color, shift) in [("#9A6410", 2.5), (gold, 0.0)] {
                func crown(_ y: Double) -> CGPoint { let p = at(0, y); return CGPoint(x: p.x, y: p.y + shift * u) }
                draw(Art.crown, color, 0.16, 0.46, crown(-1.9), h * 0.56, h * 0.4, to: crown(-0.6), turn: 26, spin: 0, fade: 0)
                draw(Art.crown, color, 0.46, 0.58, crown(-0.6), h * 0.56, h * 0.4, to: crown(-0.78), fade: 0)
                draw(Art.crown, color, 0.58, 0.7, crown(-0.78), h * 0.56, h * 0.4, to: crown(-0.6), fade: 0)
                draw(Art.crown, color, 0.7, 1, crown(-0.6), h * 0.56, h * 0.4, link: .joins)
            }
            for i in 0..<3 { loose { draw(glint, white, 0.5 + Double(i) * 0.1, 0.72 + Double(i) * 0.1, at(tall([-0.26, 0.24, 0.02][i]), [-0.64, -0.7, -0.86][i]), h * 0.14, h * 0.14, spin: 60, zoom: 1.7) } }
            sparks(8, at: at(0, -0.6), start: 0.46, end: 0.86, color: gold, reach: 0.7)
        case .pictogramCrowd:
            for i in 0..<12 {
                let side = i.isMultiple(of: 2) ? -1.0 : 1, start = side * (0.02 + Double(i / 2) * 0.082), goes = side * (0.44 + Double(i / 2) * 0.03), high = h * (i % 3 == 0 ? 0.98 : 0.88)
                for step in 0..<4 {
                    func along(_ share: Double) -> CGPoint { at(start + goes * share, 0.02 + (i.isMultiple(of: 4) ? 0.03 : -0.02)) }
                    let t = 0.1 + Double(step) * 0.21, from = step == 0 ? 0 : t
                    draw(Art.walkers[(step + i) % 2], i % 3 == 0 ? white : i % 3 == 1 ? "#2F6FE0" : ink, from, t + 0.21, along(Double(step) / 4), high * 0.42, high, to: along(Double(step + 1) / 4), fade: step == 3 ? 30 : 0, link: .joins)
                }
            }
        case .everyoneBackInside:
            behind {
                // It gives way when the syllables land in it, and springs up again.
                let sizes = [(1.0, 1.0), (1.22, 0.74), (0.88, 1.16), (1.12, 0.86), (1.0, 1.0)], base = 0.5
                for (path, color, inset) in [(tile, "#FFE9A8", 0.72), (Art.house, "#E4573D", 1.0)] {
                    for step in 0..<4 {
                        let (a, b) = (sizes[step], sizes[step + 1]), t = Double(step) * 0.13, last = step == 3
                        let wide = h * 1.28 * inset, high = h * 1.16 * (inset < 1 ? 0.5 : 1)
                        func foot(_ s: Double) -> CGPoint { CGPoint(x: mid.x, y: at(0, base).y - high * s / 2) }
                        draw(path, color, t, last ? 0.52 : t + 0.13, foot(a.1), wide * a.0, high * a.1, to: foot(b.1), fade: 0, reshape: (wide * b.0, high * b.1))
                    }
                    draw(path, color, 0.52, 0.9, CGPoint(x: mid.x, y: at(0, base).y - h * 1.16 * (inset < 1 ? 0.5 : 1) / 2), h * 1.28 * inset, h * 1.16 * (inset < 1 ? 0.5 : 1), fade: 90, link: .joins)
                }
            }
            for i in 0..<5 { puff((Double(i) - 2) * tall(0.24), 0.42, 0.16, i, start: 0.1 + Double(i) * 0.06, end: 0.5 + Double(i) * 0.06) }
            for i in 0..<4 { loose { draw(SungShape.star.path, [gold, pink, cyan, mint][i], 0.3, 0.8, at(0, -0.4), h * 0.05, h * 0.05, to: at((Double(i) - 1.5) * tall(0.5), -0.86), spin: 160) } }
        case .splitPanelRally:
            for i in 0..<4 {
                let x = (Double(i) - 1.5) / 4, side = i.isMultiple(of: 2) ? -1.0 : 1, t = Double(i) * 0.08, goes = 0.42 + Double([1, 3, 0, 2][i]) * 0.12, width = w / 4 / 0.86
                draw(StylizedShape.slant, ink, t, t + 0.12, at(x, side * 1.2), width + 8 * u, h, to: at(x), fade: 0)
                draw(StylizedShape.slant, ink, t + 0.12, goes, at(x), width + 8 * u, h, fade: 0)
                draw(StylizedShape.slant, ink, goes, goes + 0.16, at(x), width + 8 * u, h, to: at(x, -side * 1.2), fade: 0)
                let paper = i % 3 == 0 ? white : "#D9DBE0"
                draw(StylizedShape.slant, paper, t, t + 0.12, at(x, side * 1.2), width - 5 * u, h * 0.92, to: at(x), fade: 0)
                draw(StylizedShape.slant, paper, t + 0.12, goes, at(x), width - 5 * u, h * 0.92, fade: 0)
                draw(StylizedShape.slant, paper, goes, goes + 0.16, at(x), width - 5 * u, h * 0.92, to: at(x, -side * 1.2), fade: 0)
                // Each shot has lines of speed of its own.
                for j in 0..<6 {
                    let y = (Double(j) - 2.5) * 0.15, way = side * 0.035
                    draw(IconicShape.streak, ink, t + 0.12, goes, at(x - way + sample(i * 8 + j, -0.02, 0.02), y), w * sample(i * 8 + j + 40, 0.07, 0.14), sample(j, 1.5, 4.5) * u, to: at(x + way, y), turn: side > 0 ? 0 : 180, fade: 0)
                }
            }
        case .conceptSketch:
            let washes = ["#A9D8F0", "#FFD2DC", "#FFEFB0", "#C9EBC4", "#D9CCF5"]
            behind {
                for i in 0..<9 {
                    let x = (Double(i) - 4) / 9.2, t = Double(i) * 0.05
                    draw(StylizedShape.canopy[i % 3], washes[i % 5], t, 0.92, at(x - 0.1, sample(i, -0.12, 0.12)), h * 0.3, h * 0.24, to: at(x, sample(i, -0.12, 0.12)), turn: sample(i + 9, -40, 40), zoom: 4.2, alpha: "58", blur: 6, fade: 110)
                }
            }
            for (i, y) in [-0.34, 0.27, 0.36].enumerated() {
                draw(tile, "#5B6B86", Double(i) * 0.06, 0.42 + Double(i) * 0.06, at(-0.5, y), 4 * u, 1.5 * u, to: at(0, y), alpha: "28", fade: 0, reshape: (w, 1.5 * u))
                draw(tile, "#5B6B86", 0.42 + Double(i) * 0.06, 0.94, at(0, y), w, 1.5 * u, alpha: "28", fade: 90, link: .joins)
            }
            for i in 0..<7 {
                let x = (Double(i) - 3) / 7.2, t = 0.04 + Double(i) * 0.08
                draw(tile, "#5B6B86", t, 0.86, at(x, 0.02), 1.5 * u, h * 0.06, turn: i.isMultiple(of: 3) ? -14 : 0, alpha: "38", fade: 90, reshape: (1.5 * u, h * 0.98))
                if i.isMultiple(of: 2) { draw(i % 4 == 0 ? KaraokeHandoffShape.thinRing : Art.cross, "#5B6B86", t, 0.8, at(x, -0.02), h * 0.1, h * 0.1, spin: 50, zoom: 6, alpha: "50", fade: 90) }
            }
            // The pencil that all of it comes from.
            draw(StylizedShape.fill([KaraokeIconArt.poly([(0, 0), (22, -8), (100, -8), (100, 8), (22, 8)])]), "#E9A92E", 0, 0.72, at(-0.5 + tall(0.32), -0.18), h * 0.66, h * 0.1, to: at(0.5 + tall(0.32), -0.18), turn: 40, fade: 0)
        case .endlessLoop:
            let loop = KaraokeEndlessLoop(engine, kind)
            behind {
                for (from, to, color, way) in [(0.0, 0.42, loop.first, 1.0), (0.44, 0.94, loop.second, loop.side)] {
                    let place = from == 0 ? mid : at(0, loop.drop * 0.4), base = from == 0 ? 0 : loop.tilt * 6
                    draw(Art.loopArrow, color, from, to, place, h * 1.2, h * 1.2, turn: base, spin: base - way * 330, alpha: "40")
                    draw(Art.loopArrow, white, from, to, place, h * 0.84, h * 0.84, turn: base + 180, spin: base + 180 + way * 250, alpha: "70")
                }
            }
            for (from, color, sign) in [(0.0, loop.first, -1.0), (0.44, loop.second, loop.side)] {
                for i in 0..<5 {
                    let y = (Double(i) - 2) * 0.17
                    draw(IconicShape.streak, color, from + Double(i) * 0.015, from + 0.28, at(sign * 0.72, y), w * 0.34, 2.5 * u, to: at(sign * 0.2, y), turn: sign < 0 ? 0 : 180, alpha: "38")
                }
            }
            // The cut back to the start.
            for i in 0..<4 { draw(tile, i.isMultiple(of: 2) ? loop.second : white, 0.4, 0.46, at(sample(i, -0.1, 0.1), sample(i + 6, -0.42, 0.42)), w * 0.9, 3 * u, alpha: "30", fade: 0) }
        case .goldLeafPainting:
            let golds = ["#E3B04B", "#F6D77A", "#C98F34", "#FFE9A8", "#2F7F72"]
            behind {
                draw(tile, "#C08A2E", 0, 0.94, mid, w * 0.5, h * 0.6, alpha: "88", blur: 7, reshape: (w * 0.98, h * 0.92))
                for i in 0..<8 {
                    let place = Double([0, 1, -1, 2, -2, 3, -3, 4][i]), x = place * 0.118, y = i.isMultiple(of: 2) ? -0.2 : 0.2
                    draw(Art.spiral, golds[i % 2], 0.06 + abs(place) * 0.08, 0.94, at(x * 0.7, y), h * 0.08, h * 0.08, to: at(x, y), spin: place < 0 ? 200 : -200, zoom: 6.4, alpha: "30")
                }
            }
            for i in 0..<26 {
                let row = i.isMultiple(of: 2) ? -1.0 : 1, column = Double(i / 2) - 6, x = column / 13.2, size = h * sample(i, 0.17, 0.26), t = 0.08 + abs(column) * 0.055
                draw(Art.mosaic[i % 4], golds[(i / 2 + i) % 5], t, 0.98, at(x * 0.8, row * 0.3), size * 0.2, size * 0.2, to: at(x, row * 0.47), turn: 90, spin: 0, zoom: 5, fade: 70)
            }
            for i in 0..<6 { loose { draw(glint, white, 0.44 + Double(i) * 0.07, 0.62 + Double(i) * 0.07, at(sample(i, -0.46, 0.46), i.isMultiple(of: 2) ? -0.42 : 0.42), h * 0.13, h * 0.13, spin: 60, zoom: 1.6) } }
        default: break
        }
    }
}
