import Foundation

extension KaraokeTransitionPack {
    func stageGamesComedy() {
        switch kind.group {
        case .stage: stage()
        case .games: games()
        case .comedySport: comedySport()
        default: break
        }
    }

    // T43–T46
    private func stage() {
        switch kind {
        case .stageLift:
            draw(dot, ink, 0, 0.73, at(0, 0.32), w, h * 0.16, zoom: 0.73)
            for side in [-1.0, 1] {
                let base = at(side * 0.47, 0.31)
                draw(tile, "#AE7239", 0, 0.37, at(side * 0.23, 0.31), w * 0.46, h * 0.07, spin: side * 75, pivot: base)
                for i in 0..<12 {
                    let t = Double(i) * 0.032, x = side * sample(i, 0.39, 0.65)
                    loose { draw(IconicShape.streak, i.isMultiple(of: 2) ? gold : white, t, t + 0.55, base, h * 0.18, 3 * u,
                         to: at(x, sample(i + 12, -0.6, -0.27)), turn: 90, spin: side * 65, zoom: 0.35, blur: 0.6) }
                }
            }
        case .lightByLight:
            draw(tile, ink, 0, 0.61, mid, w * 0.75, h * 0.72, alpha: "54")
            let color = [pink, cyan, gold, mint][index % 4]
            draw(tile, steel, 0, 0.94, at(0, 0.37), 5 * u, h * 0.14)
            for blur in [5.0, 0.0] {
                draw(tile, color, 0.16, 0.94, at(0, 0.19), 8 * u, h * 0.29, turn: 16, spin: -16, blur: blur)
            }
        case .mirrorBall:
            for i in 0..<24 {
                let a = Double(i) * .pi / 12, x = sample(i, -0.39, 0.39)
                let turn = at(0.43 * cos(a + 1.2), 0.44 * sin(a + 1.2))
                let color = [cyan, white, gold, pink][i % 4]
                loose { draw(dot, color, 0, 0.39, at(0.76 * cos(a), sin(a)), 7 * u, 7 * u, to: turn, blur: 1) }
                loose { draw(dot, color, 0.39, 0.85, turn, 7 * u, 7 * u, to: at(x, sample(i + 24, -0.13, 0.13)), zoom: 0.38) }
            }
        case .marchingBandSplit:
            let sign = index.isMultiple(of: 2) ? 1.0 : -1.0
            for i in 0..<3 {
                let t = Double(i) * 0.23
                draw(KaraokeHandoffShape.chevron, i == 1 ? red : gold, t, t + 0.35,
                     at(sign * (0.86 - t), sign * (t - 0.55)), h * 0.14, h * 0.19, to: at(0, 0.29 * sign), turn: sign * 45)
            }
        default: break
        }
    }

    // T47–T52
    private func games() {
        switch kind {
        case .encounterSpiral:
            for i in 0..<24 {
                let t = Double(i) / 24, r = 0.81 - t * 0.66, a = t * .pi * 4
                let color = i.isMultiple(of: 2) ? ink : white
                draw(tile, color, t * 0.51, 0.48 + t * 0.5, at(r * cos(a), r * sin(a)), h * 0.33, h * 0.33,
                     to: at(r * 0.52 * cos(a + 1.1), r * 0.52 * sin(a + 1.1)), turn: -360 * t, spin: -360 * t - 90, zoom: 0.15)
            }
        case .fallingBlocks:
            let blocks = ["m 0 0 l 33 0 33 50 100 50 100 100 0 100",
                          "m 0 0 l 100 0 100 50 66 50 66 100 33 100 33 50 0 50",
                          "m 0 0 l 66 0 66 50 100 50 100 100 33 100 33 50 0 50"]
            for i in 0..<6 {
                let x = (Double(i) - 2.5) / 6, t = Double(i) * 0.065
                let block = blocks[i % 3], color = [mint, red, gold, pink, cyan, blue][i]
                draw(block, color, t, t + 0.34, at(x, -0.87), w * 0.16, h * 0.27, to: at(x, 0.23), turn: 90, spin: 0, fade: 0)
                draw(block, color, t + 0.34, 0.71, at(x, 0.23), w * 0.16, h * 0.27, fade: 0)
                draw(block, white, 0.71, 0.85, at(x, 0.23), w * 0.16, h * 0.27)
            }
        case .slotReels:
            draw(tile, gold, 0, 0.88, mid, w * 0.59, h * 0.92)
            draw(tile, ink, 0, 0.88, mid, w * 0.54, h * 0.88)
            for i in 0..<4 {
                let t = Double(i) * 0.17
                draw([dot, glint, KaraokeHandoffShape.diamond, ring][i], [red, gold, cyan, white][i], t, t + 0.2,
                     at(0, -0.3), h * 0.18, h * 0.18, to: at(0, 0.3))
            }
            draw(tile, white, 0.75, 0.94, at(0, 0.32), w * 0.6, 3 * u)
        case .craneClaw:
            let claw = "m 0 0 l 55 0 100 39 80 83 24 100 62 72 74 41 41 17 0 17"
            func lower(_ path: String, _ color: String, _ x: Double, _ y: Double, _ width: Double, _ height: Double, _ angle: Double = 0) {
                draw(path, color, 0, 0.65, at(x, y - 0.84), width, height, to: at(x, y), turn: angle, fade: 0)
                draw(path, color, 0.65, 1, at(x, y), width, height, to: at(x, y - 0.86), turn: angle, spin: angle * 1.84)
            }
            lower(tile, steel, 0, -0.72, 3 * u, h * 0.9)
            lower(dot, gold, 0, -0.31, h * 0.21, h * 0.21)
            let left = "m 100 0 l 100 17 59 17 26 41 38 72 76 100 20 83 0 39 45 0"
            lower(left, steel, -0.21, -0.2, w * 0.36, h * 0.28, -22)
            lower(claw, steel, 0.21, -0.2, w * 0.36, h * 0.28, 22)
        case .bootLogo:
            for i in 0..<3 {
                let x = Double(i) * 0.035
                draw(tile, i == 1 ? white : cyan, 0.51, 0.98, at(-0.55 + x), i == 1 ? 9 * u : 2 * u, h * 0.67,
                     to: at(0.48 + x), turn: -21, alpha: "55", blur: 1)
            }
        case .pipePop:
            draw(tile, "#068257", 0, 0.86, at(0, 0.44), w * 0.53, h * 0.35)
            draw(tile, mint, 0, 0.86, at(-0.16, 0.44), 4 * u, h * 0.33)
            draw(tile, "#13CC72", 0, 0.91, at(0, 0.26), w * 0.64, h * 0.13)
            draw(tile, "#A4FFE1", 0, 0.91, at(0, 0.21), w * 0.6, 2 * u)
        default: break
        }
    }

    // T53–T60
    private func comedySport() {
        switch kind {
        case .twinkleInTheSky:
            draw(KaraokeHandoffShape.star4, white, 0, 0.16, at(0, -skyHop), h * 0.08, h * 0.08, spin: 45, zoom: 5, blur: 1)
            draw(KaraokeHandoffShape.star4, white, 0.16, 0.32, at(0, -skyHop), h * 0.4, h * 0.4, turn: 45, spin: 90, zoom: 0.15)
        case .cartoonDash:
            for x in [-0.22, 0.22] {
                draw(IconicShape.loop, white, 0.43, 0.98, at(x, 0.31), h * 0.47, h * 0.28, spin: 690, blur: 1)
                draw(ring, steel, 0.34, 0.96, at(x, 0.31), h * 0.45, h * 0.36, spin: 260)
            }
            for i in 0..<6 { puff(sample(i, -0.43, 0.22), 0.22, 0.27, i, start: 0, end: 0.51) }
        case .giantMallet:
            let mallet = "m 0 22 l 24 22 24 44 100 44 100 57 24 57 24 100 0 100"
            let pivot = at(0.55, -0.19)
            for (path, color) in [(mallet, "#AF6127"), ("m 3 22 l 7 22 7 100 3 100 m 17 22 l 21 22 21 100 17 100", gold)] {
                draw(path, color, 0, 0.45, at(0.27, -0.19), w * 0.65, h * 0.63, turn: -24, spin: 0, fade: 0, pivot: pivot, isPart: true)
                draw(path, color, 0.45, 0.92, at(0.27, -0.19), w * 0.65, h * 0.63, spin: -86, pivot: pivot, isPart: true)
            }
            sparks(8, at: mid, start: 0.39, end: 0.84, color: gold)
        case .bananaSlip:
            let peel = "m 0 77 b 42 88 34 36 48 0 l 57 2 b 49 67 65 75 100 57 b 93 94 70 91 56 78 l 36 100 40 73 b 20 94 5 92 0 77"
            draw(peel, "#FFDD2C", 0.08, 0.91, at(-0.6, -0.15), h * 0.42, h * 0.31, to: at(0.14, 0.31), turn: -290, spin: 12)
        case .fishingHook:
            let hook = "m 60 0 l 74 0 74 61 b 74 115 0 115 0 60 l 0 36 28 60 13 58 b 13 94 60 94 60 60"
            for (path, y, width, height) in [(tile, -0.9, 2 * u, h * 1.4), (hook, -0.1, h * 0.28, h * 0.33)] {
                draw(path, white, 0, 0.62, at(0, y - 1.45), width, height, to: at(0, y), fade: 0)
                draw(path, white, 0.62, 1, at(0, y), width, height, to: at(0, y - 0.88))
            }
            loose { draw(glint, cyan, 0.55, 0.8, mid, h * 0.22, h * 0.22, spin: 90) }
        case .driftPark:
            for y in [0.24, 0.36] {
                draw(tile, ink, 0.16, 0.96, at(-0.37, y), w * 1.15, 5 * u, turn: -5, alpha: "30")
            }
            for i in 0..<7 { puff(sample(i, -0.62, 0.19), 0.28, 0.17, i, start: 0.35 + Double(i) * 0.04, end: 1) }
        case .checkeredFlag:
            let cell = h * 0.18
            for i in 0..<7 {
                let x = Double(i) * cell / w, wave = sin(Double(i)) * 0.1
                for j in 0..<4 {
                    let y = Double(j) * 0.18 - 0.27, color = (i + j).isMultiple(of: 2) ? ink : white
                    draw(tile, color, 0, 0.5, at(x - 0.5, y + wave), cell, cell, to: at(x, y - wave), fade: 0)
                    draw(tile, color, 0.5, 1, at(x, y - wave), cell, cell, to: at(x + 0.5, y + wave), fade: 0)
                }
            }
        case .finishTape:
            for side in [-1.0, 1] {
                let p = at(side * 0.33)
                let ribbon = "m 0 0 l 21 21 52 0 79 30 100 10 100 87 79 100 52 80 21 97 0 78"
                draw(tile, red, 0, 0.36, p, w * 0.66, h * 0.13, fade: 0)
                draw(ribbon, red, 0.36, 0.89, p, w * 0.66, h * 0.16, to: at(side, -0.35), spin: side * 147, zoom: 0.7)
                draw(ribbon, white, 0.36, 0.89, p, w * 0.66, h * 0.04, to: at(side, -0.35), spin: side * 147, zoom: 0.7)
            }
            sparks(6, at: mid, start: 0.34, end: 0.76, color: white)
        default: break
        }
    }
}
