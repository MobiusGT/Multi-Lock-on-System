import Foundation

extension KaraokeTransitionPack {
    func magicSuperRomance() {
        switch kind.group {
        case .magic: magic()
        case .supernatural: supernatural()
        case .romance: everyday()
        default: break
        }
    }

    // T21–T26
    private func magic() {
        switch kind {
        case .drawnHeartOrStar:
            let star = engine.variantIndex(key: "drawnHeartOrStar", count: 2, syllable: index) == 1
            let n = star ? 10 : 28
            func vertex(_ i: Int) -> CGPoint {
                let angle = Double(i) * 2 * .pi / Double(n)
                if star {
                    let r = i.isMultiple(of: 2) ? 0.59 : 0.31
                    return at(r * sin(angle), -r * cos(angle))
                }
                let y = 13 * cos(angle) - 5 * cos(2 * angle) - 2 * cos(3 * angle) - cos(4 * angle)
                return at(0.55 * pow(sin(angle), 3), -0.036 * y)
            }
            for i in 0..<n {
                let a = vertex(i), b = vertex(i + 1), dx = b.x - a.x, dy = b.y - a.y
                let t = 0.76 * Double(i) / Double(n), color = star ? gold : pink
                draw(tile, color, t, 0.98, CGPoint(x: a.x + dx / 2, y: a.y + dy / 2), hypot(dx, dy) + u, 3 * u,
                     turn: -atan2(dy, dx) * 180 / .pi, blur: 1)
                draw(glint, white, t, t + 0.76 / Double(n), a, 14 * u, 14 * u, to: b, fade: 0)
            }
        case .grimoire:
            let leaf = "m 0 8 l 79 0 100 18 100 100 80 84 0 91"
            for side in [-1.0, 1] {
                for (color, scale) in [("#72302E", 1.0), (gold, 0.94), ("#FFF1CD", 0.81)] {
                    draw(leaf, color, 0, 0.66, at(0, 0.48), w * 0.42 * scale, h * 0.28 * scale,
                         to: at(side * 0.21, 0.32), turn: side * 85, spin: side * 7)
                }
                for i in 0..<4 {
                    draw(tile, "#CBA466", 0.56, 0.86, at(side * 0.2, 0.28 + 0.03 * Double(i)), w * 0.29, u, turn: side * 7)
                }
            }
            sparks(9, at: at(0, 0.3), start: 0.3, end: 0.95, color: gold)
        case .bloomingBud:
            for i in 0..<16 {
                let a = Double(i) * .pi / 8
                let r = i.isMultiple(of: 2) ? 0.46 : 0.33
                draw(IconicShape.petal, i.isMultiple(of: 2) ? pink : "#FECCDC", 0, 0.95, mid, h * 0.21, h * 0.48,
                     to: at(sin(a) * r, -cos(a) * r), spin: -Double(i) * 22.5, zoom: 1.25, alpha: "45")
            }
        case .keyholeOfLight:
            let hole = "m 50 0 b 88 0 91 38 65 49 l 89 100 11 100 35 49 b 9 38 12 0 50 0"
            let key = "m 0 24 l 25 0 46 37 100 37 100 91 89 91 89 66 77 66 77 96 66 96 66 60 46 60 25 100 0 76 m 12 37 l 12 63 25 77 34 50 25 23"
            draw(hole, gold, 0, 0.68, mid, h * 0.52, h * 0.86, blur: 3)
            draw(hole, ink, 0, 0.66, mid, h * 0.46, h * 0.78)
            draw(key, gold, 0.04, 0.55, at(-0.24), h * 0.68, h * 0.32, to: mid, spin: -92)
            for i in 0..<12 {
                let a = Double(i) * .pi / 6
                draw(IconicShape.streak, i.isMultiple(of: 2) ? white : gold, 0.43, 0.91, mid, h * 0.6, h * 0.07,
                     to: at(cos(a) * 0.56, sin(a) * 0.64), turn: -Double(i) * 30, blur: 2)
            }
        case .midnightStrike:
            draw(ring, gold, 0, 0.72, mid, h, h)
            for i in 1...12 {
                let a = Double(i) * .pi / 6
                let tick = CGPoint(x: mid.x + sin(a) * h * 0.41, y: mid.y - cos(a) * h * 0.41)
                draw(tile, i == 12 ? white : gold, Double(i - 1) * 0.05, 0.69, tick, 3 * u, h * 0.1, turn: -Double(i) * 30, fade: 0)
                draw(glint, white, 0.65, 1, tick, h * 0.12, h * 0.12, to: at(sin(a) * 0.55, -cos(a) * 0.68), spin: 94, zoom: 0.2)
            }
            draw(tile, gold, 0, 0.61, at(0, -0.17), 2 * u, h * 0.34, spin: -360, pivot: mid)
        case .teleportPad:
            for i in 0..<3 {
                let s = 1 - 0.18 * Double(i)
                draw(ring, cyan, 0, 0.91, at(0, 0.39), w * s, h * 0.24 * s, blur: 1)
                let t = 0.06 * Double(i)
                draw(ring, i == 1 ? white : cyan, t, t + 0.87, at(0, 0.47), w, h * 0.12, to: at(0, -0.51), blur: 1)
            }
        default: break
        }
    }

    // T27–T32
    private func supernatural() {
        switch kind {
        case .swallowedByShadow:
            draw(dot, "#080719", 0, 0.97, at(0, 0.32), w, h * 0.27, zoom: 0.3, blur: 2)
            for i in 0..<4 {
                let t = Double(i) * 0.12
                draw(ring, "#503475", t, t + 0.55, at(0, 0.33), w * 0.46, h * 0.15, zoom: 2.1, blur: 1)
            }
        case .endlessSlidingDoors:
            for i in (0..<3).reversed() {
                let t = Double(i) * 0.18
                for side in [-1.0, 1] {
                    func panel(_ path: String, _ color: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double) {
                        let from = at(x * side, y)
                        draw(path, color, 0, t, from, width, height, fade: 0)
                        draw(path, color, t, t + 0.62, from, width, height, to: at((x + 0.56) * side, y), fade: 0)
                    }
                    panel(tile, ink, 0.25, 0, w * 0.5, h)
                    panel(tile, ["#F3E6C5", "#CEDFCF", "#F9D3BD"][i], 0.25, 0, w * 0.48, h * 0.95)
                    panel(dot, red, 0.31, -0.15, h * 0.24, h * 0.24)
                    panel(KaraokeHandoffShape.wedge, "#487470", 0.26, 0.18, w * 0.42, h * 0.42)
                    panel(dot, ink, 0.055, 0, h * 0.08, h * 0.08)
                }
            }
        case .candleOut:
            draw(tile, white, 0.2, 0.97, at(0, 0.31), h * 0.12, h * 0.32)
            draw(IconicShape.tongue, gold, 0.39, 0.98, at(0.08, 0.13), h * 0.12, h * 0.21, to: mid, turn: -65, spin: 0, zoom: 1.4, blur: 1)
            draw(IconicShape.streak, white, 0.32, 0.73, at(0.24), w * 0.3, 4 * u, to: at(-0.37), alpha: "65")
            draw(IconicShape.loop, white, 0, 0.42, at(0.14, -0.38), h * 0.44, h * 0.65, to: at(0, 0.11), zoom: 0.21, alpha: "58", blur: 2)
        case .crowBurst:
            let wings = "m 0 0 l 28 10 48 47 58 28 70 32 100 4 79 57 60 61 52 100 37 78 39 60 15 51"
            let side = index.isMultiple(of: 2) ? 1.0 : -1.0
            for i in 0..<3 {
                let t = Double(i) / 3
                draw(wings, "#0B0920", t * 0.63, (t + 1 / 3) * 0.63, at(side * (1 - t), -1 + 0.62 * t),
                     h * 0.43, h * (i == 1 ? 0.1 : 0.28), to: at(side * (2 / 3 - t), -0.79 + 0.62 * t), turn: sample(i, -28, 28), fade: 0)
            }
        case .threadDescent:
            draw(tile, steel, 0, 0.7, at(0, -1.51), u, h * 1.16, to: at(0, -0.71))
            draw(glint, white, 0.12, 0.88, at(0, -0.96), h * 0.12, h * 0.12, to: at(0, -0.15), spin: 90)
        case .burningPaper:
            for (color, size) in [(ink, 0.1), (red, 0.074), (gold, 0.044)] {
                draw(IconicShape.brush, color, 0, 1, at(-0.5), h, h * size, to: at(0.5), turn: 90, blur: color == ink ? 0 : 2)
            }
            for i in 0..<16 {
                let t = Double(i) / 20, x = t - 0.5
                draw(IconicShape.shard, i.isMultiple(of: 2) ? gold : ink, t, t + 0.27, at(x, sample(i, -0.2, 0.23)), 4 * u, 6 * u, to: at(x + 0.08, -0.54), spin: 196)
            }
        default: break
        }
    }

    // T33–T42
    private func everyday() {
        switch kind {
        case .loveLetter:
            let flap = "m 0 0 l 100 0 50 100"
            draw(tile, "#FFF4D9", 0, 0.9, at(0, 0.13), w * 0.77, h * 0.56, to: at(0, 0.77))
            draw(flap, "#FFBCB7", 0, 0.42, mid, w * 0.77, h * 0.4, to: at(0, -0.37), spin: 180)
            draw(dot, red, 0, 0.35, at(0, 0.16), h * 0.17, h * 0.17, to: at(0, -0.48), spin: 120)
        case .passingTrain:
            let nose = "m 0 0 l 85 0 100 67 100 100 0 100"
            draw(nose, ink, 0, 1, mid, w * 1.1, h * 0.8, to: at(1.08))
            draw(tile, red, 0, 1, at(0, 0.2), w * 1.1, h * 0.08, to: at(1.08, 0.2))
            for i in 0..<9 {
                let x = Double(i) * 0.107 - 0.48
                draw(tile, "#FFF4B2", 0, 1, at(x, -0.1), w * 0.077, h * 0.28, to: at(x + 1.08, -0.1))
            }
        case .umbrellaReveal:
            draw(IconicShape.polygon(8), red, 0, 1, at(-0.5), h, h, to: at(0.5), spin: 330)
            for i in 0..<4 {
                let angle = Double(i) * 45
                draw(tile, white, 0, 1, at(-0.5), h, 2 * u, to: at(0.5), turn: angle, spin: angle + 330)
            }
            draw(dot, gold, 0, 1, at(-0.5), h * 0.12, h * 0.12, to: at(0.5))
        case .classroomCurtain:
            let cloth = "m 0 0 l 100 0 b 68 37 120 62 90 100 l 0 96 b 22 62 -12 47 0 0"
            for side in [-1.0, 1] {
                draw(tile, gold, 0, 0.98, at(side * 0.51), 3 * u, h)
                for i in 0..<5 {
                    let x = side * (Double(i) + 0.5) / 10
                    draw(cloth, i.isMultiple(of: 2) ? "#FFF1C8" : white, 0.12, 1, at(x), w * 0.135, h, to: at(x + side * 0.55), spin: side * 12, alpha: "62")
                }
            }
        case .scatteredPhotos:
            for i in -2...2 {
                let x = Double(i) * 0.17, tilt = Double(i) * -12
                for (color, scale) in [(white, 1.0), ([blue, pink, cyan, gold, mint][i + 2], 0.8)] {
                    draw(tile, color, 0, 0.47, at(x, -0.82), w * 0.2 * scale, h * 0.62 * scale, to: at(x, abs(x) * 0.37), turn: -tilt, spin: tilt, fade: 0)
                    draw(tile, color, 0.47, 0.83, at(x, abs(x) * 0.37), w * 0.2 * scale, h * 0.62 * scale, to: at(x), turn: tilt, spin: 0, zoom: 0.72)
                }
            }
        case .calendarTear:
            for i in (0..<3).reversed() {
                let t = 0.13 + Double(i) * 0.23
                func page(_ path: String, _ color: String, _ width: Double, _ height: Double) {
                    draw(path, color, 0, t, mid, width, height, fade: 0)
                    draw(path, color, t, t + 0.36, mid, width, height, to: at(0.36, -0.67), spin: -142, zoom: 0.5, flip: 130)
                }
                page(tile, white, h * 0.7, h * 0.83)
                page(KaraokeHandoffShape.vectorDigit(i + 5), red, h * 0.33, h * 0.57)
            }
        case .chalkEraser:
            draw(tile, "#67483E", 0, 1, at(-0.5), h * 0.27, h * 0.75, to: at(0.5), turn: -9)
            draw(tile, steel, 0, 1, at(-0.52), h * 0.08, h * 0.74, to: at(0.48), turn: -9)
            for i in 0..<12 {
                let t = Double(i) / 14
                puff(t - 0.5, 0.19, 0.12, i, start: t, end: t + 0.28, down: true)
            }
        case .wakingEyes:
            for side in [-1.0, 1] {
                draw(tile, "#101224", 0, 1, at(0, side * 0.25), w, h * 0.5, to: at(0, side * 0.75), blur: 2)
            }
        case .windshieldWiper:
            for i in 0..<16 {
                let t = (Double(i) + 1) / 16, x = t - 0.5
                draw(tile, steel, 0, t, at(x, -0.4), 2 * u, h * 0.48, to: at(x - 0.08, sample(i, 0, 0.43)), turn: -25, alpha: "46")
            }
            let radius = hypot(w * 0.5, h * 0.62), angle = atan2(w * 0.5, h * 0.62) * 180 / .pi
            draw(tile, ink, 0, 1, at(0, 0.62 - radius / h / 2), 6 * u, radius, turn: angle, spin: -angle, pivot: at(0, 0.62))
        case .shoreline:
            for i in 0..<17 {
                let x = Double(i) / 16 - 0.5, y = 0.08 * sin(Double(i) * 0.73)
                for (color, shift) in [(cyan, 0.09), (white, 0.0)] {
                    let crest = at(x, y + shift)
                    draw(dot, color, 0, 0.3, at(x - 0.08, 0.51), w * 0.12, h * 0.19, to: crest, alpha: "43")
                    draw(dot, color, 0.3, 1, crest, w * 0.12, h * 0.19, to: at(x + 0.08, 0.5), zoom: 0.5, alpha: "43")
                }
            }
        default: break
        }
    }
}
