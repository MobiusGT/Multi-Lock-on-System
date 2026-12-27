import Foundation

// Original CC0 drawings. Coordinates are in a 100-unit square.
extension KaraokeTransitionPack {
    func filmBattleMecha() {
        switch kind.group {
        case .tvFilm: film()
        case .battle: battle()
        case .mecha: mecha()
        default: break
        }
    }

    // T1–T6
    private func film() {
        switch kind {
        case .eyecatchPlate:
            for side in [-1.0, 1] {
                let y = side * 0.18
                draw(tile, side < 0 ? blue : red, 0, 0.34, at(-1.3, y), w, h * 0.36, to: at(0, y), turn: 24, spin: 0, fade: 0)
                draw(tile, side < 0 ? blue : red, 0.34, 0.75, at(0, y), w, h * 0.36, fade: 0)
                draw(tile, side < 0 ? blue : red, 0.75, 0.94, at(0, y), w, h * 0.36, to: at(1.3, y), spin: -12, fade: 0)
            }
            draw(IconicShape.bracket, gold, 0.32, 0.78, mid, w * 1.05, h * 0.8)
        case .previewCuts:
            for i in 0..<3 {
                let start = 0.25 * Double(i)
                draw(IconicShape.bracket, [cyan, pink, gold][i], start, start + 0.24, at([-0.27, 0.27, 0][i]), w * 0.46, h * 0.8)
            }
        case .celStack:
            for i in 0..<3 {
                let start = Double(i) * 0.15
                draw(IconicShape.bracket, [ink, cyan, gold][i], start, start + 0.55, at(Double(i - 1) * 0.23, -0.18), w, h * 0.7, to: mid)
            }
        case .filmLeader:
            draw(dot, ink, 0, 0.73, mid, h, h, alpha: "20")
            for radius in [0.94, 0.81] { draw(ring, white, 0, 0.73, mid, h * radius, h * radius) }
            for angle in [0.0, 90] { draw(tile, steel, 0, 0.73, mid, h * 1.14, u, turn: angle) }
            draw(tile, gold, 0, 0.72, at(0, -0.23), u * 2, h * 0.46, spin: -360, pivot: mid)
            countdown(white)
        case .storyboardToFinal:
            for i in 0...6 {
                let x = Double(i) / 6 - 0.5
                draw(tile, steel, 0, 0.6, at(x), u, h * 0.78, turn: sample(i, -5, 5), spin: 0, alpha: "55")
                for y in [-0.4, 0.4] { draw(tile, ink, 0.12, 0.72, at(x, y), u * 2, h * 0.09) }
            }
            draw(IconicShape.bracket, ink, 0, 0.7, mid, w * 1.04, h * 0.9, turn: -4, spin: 0, zoom: 0.96)
            draw(IconicShape.streak, white, 0.4, 0.9, at(-0.5), 5 * u, h, to: at(0.5), blur: 2)
        case .crtPowerOff:
            draw(dot, white, 0, 0.29, mid, 10 * u, 10 * u, zoom: 1.4, blur: 3)
            for i in 0..<7 {
                let t = Double(i) / 7
                draw(tile, white, 0.18 + t * 0.32, 0.18 + (t + 1 / 7) * 0.32, mid, w * (t + 1 / 7), 3 * u, blur: 1, fade: 0)
            }
        default: break
        }
    }

    /// The numbers always read three, two, one, including on exit.
    private func countdown(_ color: String) {
        for i in 0..<3 {
            let t = Double(i) * 0.24
            draw(KaraokeHandoffShape.centeredDigit(3 - i), color, t, t + 0.24, mid, h * 0.37, h * 0.6, blur: 0.4, fade: 10)
        }
    }

    // T7–T13
    private func battle() {
        switch kind {
        case .bladeRain:
            let sword = "m 42 0 l 58 0 58 20 100 20 100 25 62 25 62 87 50 100 38 87 38 25 0 25 0 20 42 20"
            draw(sword, steel, 0, 0.48, at(0.32, -0.92), h * 0.24, h, to: at(0, -0.18), turn: -19, fade: 0)
            draw(sword, white, 0.48, 0.77, at(0, -0.18), h * 0.24, h, turn: -19)
            sparks(5, at: at(-0.06, 0.28), start: 0.46, end: 0.95, color: gold)
        case .floorUppercut:
            draw(ring, gold, 0, 0.68, at(0, 0.26), w * 0.42, h * 0.16, zoom: 2)
            draw(IconicShape.flare, white, 0.08, 0.62, at(0, 0.28), w * 0.28, h * 0.4, to: at(0, -0.21))
            sparks(4, at: at(0, 0.25), start: 0.12, end: 0.68, color: gold)
        case .flashStepApproach:
            for i in 0..<3 {
                let t = Double(i) * 0.26, s = 0.38 + Double(i) * 0.23
                draw(IconicShape.bracket, cyan, t, t + 0.25, mid, w * s, h * s, zoom: 1.23)
            }
        case .chainHaul:
            let step = h * 0.19 / w
            for i in 0..<12 {
                let x = 0.45 + Double(i) * step
                let tall = h * (i.isMultiple(of: 2) ? 0.13 : 0.06)
                draw(IconicShape.link, steel, 0, 0.72, at(x - 1.2), h * 0.25, tall, to: at(x + 0.06), fade: 0)
                draw(IconicShape.link, white, 0.72, 0.94, at(x + 0.06), h * 0.25, tall, to: at(x - 0.025))
            }
        case .decoySwap:
            let log = "m 0 10 l 87 0 100 12 100 88 87 100 0 90"
            draw(log, "#975632", 0, 0.66, mid, h * 0.72, h * 0.33, to: at(-0.42, 0.5), spin: 217)
            draw(IconicShape.link, "#F5BC78", 0, 0.66, mid, h * 0.64, h * 0.21, to: at(-0.42, 0.5), spin: 217)
            for i in 0..<10 { puff(sample(i, -0.36, 0.36), sample(i + 10, -0.12, 0.22), 0.32, i, start: 0.16, end: 0.84, hides: true) }
        case .wallBreak:
            for row in 0..<3 {
                for i in 0..<6 {
                    let x = (Double(i) - 2.5 + (row == 1 ? 0.32 : 0)) / 6, y = Double(row - 1) * 0.24
                    let color = (row + i).isMultiple(of: 2) ? "#A74639" : "#D27354"
                    draw(tile, color, 0, 0.31, at(x, y), w * 0.16, h * 0.225, fade: 0)
                    draw(tile, color, 0.31, 0.94, at(x, y), w * 0.16, h * 0.225, to: at(x * 2.6, y * 3 + sample(row * 6 + i, -0.35, 0.35)), spin: x * 410, zoom: 0.35)
                }
            }
            draw(IconicShape.fissure, ink, 0.04, 0.33, mid, w * 0.43, h * 0.42, zoom: 1.7)
        case .cutInStrip:
            let band = "m 10 0 l 100 0 90 100 0 100"
            for (color, height) in [(gold, 0.81), (ink, 0.75), (red, 0.63)] {
                draw(band, color, 0, 0.44, at(-1.5), w * 1.65, h * height, to: mid, turn: 5, fade: 0)
                draw(band, color, 0.44, 0.73, mid, w * 1.65, h * height, turn: 5, fade: 0)
                draw(band, color, 0.73, 1, mid, w * 1.65, h * height, to: at(1.5), turn: 5)
            }
        default: break
        }
    }

    // T14–T20
    private func mecha() {
        switch kind {
        case .catapultLaunch:
            for side in [-1.0, 1] {
                draw(tile, steel, 0, 0.91, at(0, side * 0.37), w * 1.4, 2 * u)
                for i in 0..<6 {
                    let pt = at(-0.5 + Double(i) / 5, side * 0.37)
                    draw(tile, gold, Double(i) * 0.06, 0.44, pt, w * 0.09, 5 * u, blur: 1)
                    draw(tile, mint, 0.44, 0.87, pt, w * 0.09, 5 * u, blur: 1)
                }
            }
            draw(IconicShape.streak, cyan, 0.44, 0.94, at(-1.35), w, h * 0.22, to: at(-0.33), blur: 4)
        case .dockingLatch:
            let clamp = "m 0 0 l 100 0 100 24 30 24 24 30 24 100 0 100"
            for i in 0..<4 {
                let x = i == 0 || i == 3 ? -1.0 : 1, y = i < 2 ? -1.0 : 1
                let end = at(x * 0.45, y * 0.28)
                draw(clamp, steel, 0, 0.6, at(x * 0.68, y * 0.7), h * 0.28, h * 0.28, to: end, turn: -90 * Double(i), fade: 0)
                draw(clamp, white, 0.6, 0.96, end, h * 0.28, h * 0.28, turn: -90 * Double(i))
                sparks(3, at: end, start: 0.58, end: 0.94, color: cyan, reach: 0.23)
            }
        case .hangarLift:
            draw(tile, steel, 0, 0.93, at(0, 0.92), w, h * 0.14, to: at(0, 0.31))
            for i in 0..<8 {
                let x = Double(i) * 0.13 - 0.455
                for j in 0..<3 {
                    let t = Double(j) * 0.3
                    draw(tile, gold, t, t + 0.3, at(x, 0.92 - t * 0.66), w * 0.07, h * 0.07, to: at(x, 0.72 - t * 0.66), blur: 1)
                }
            }
        case .dropPods:
            let pod = "m 20 0 l 80 0 100 22 100 83 89 100 11 100 0 83 0 22"
            for i in -1...1 {
                let x = Double(i) * 0.33
                draw(pod, ink, 0, 0.43, at(x, -0.92), w * 0.32, h * 0.82, to: at(x), fade: 0)
                for side in [-1.0, 1] {
                    let part = at(x + side * 0.08)
                    draw(pod, steel, 0.43, 0.91, part, w * 0.16, h * 0.8, spin: -side * 92, pivot: at(x + side * 0.16, 0.39))
                }
                sparks(4, at: at(x, 0.33), start: 0.41, end: 0.8, color: gold)
            }
        case .selfDestruct:
            countdown(red)
            for i in 0..<3 {
                let t = Double(i) * 0.24
                draw(IconicShape.bracket, red, t, t + 0.2, mid, w, h * 0.9, zoom: 0.87)
            }
            draw(tile, white, 0.7, 0.95, mid, w * 1.4, h * 1.3, fade: 0, cap: 80)
        case .printHead:
            let head = "m 0 0 l 100 0 100 52 68 52 55 100 45 100 32 52 0 52"
            for i in 0..<4 {
                let t = Double(i) / 4, x = i.isMultiple(of: 2) ? -0.5 : 0.5
                draw(head, steel, t, t + 0.25, at(x, 0.35 - t), h * 0.23, h * 0.3, to: at(-x, 0.1 - t), fade: 0)
                draw(dot, gold, t, t + 0.25, at(x, 0.5 - t), 6 * u, 6 * u, to: at(-x, 0.25 - t), blur: 1)
            }
        case .hingeUnfold:
            draw(IconicShape.bracket, steel, 0, 0.82, mid, w * 0.53, h * 0.58, flip: 87)
            draw(tile, cyan, 0.68, 0.9, at(0, 0.25), w * 0.46, 2 * u)
        default: break
        }
    }
}
