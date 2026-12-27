import Foundation

extension KaraokeBeamPalette {
    /// From the outer halo to the core. The last color is the muzzle light.
    var inks: [String] {
        switch self {
        case .positronCannon: ["#00E676", "#39FF88", "#7CFFEE", "#F2FFF8", "#C1FFDE"]
        case .azureWave: ["#0638FE", "#0096FF", "#62DFFF", "#F1FFFF", "#A5EEFF"]
        case .crimsonGold: ["#CF1438", "#FF5830", "#FFCB46", "#FFFAEC", "#FFDA81"]
        case .magentaParticle: ["#9338D1", "#FF2687", "#FF86DE", "#FFF6FC", "#FFD6FE"]
        }
    }
}

extension KaraokeLineAnimator {
    /// Draw in the same padded rectangle as the veil. A handoff has already replaced any conflicting stage.
    func epicStage(
        _ kind: KaraokeWholeLineTransition, window: Range<Int>, frame: CGRect, arrival: Bool,
        pieces: [KaraokeLineLayout.Piece], top: Int, limit: Int, ghost: String
    ) -> [KaraokeAnimatedEvent] {
        // 20b: a beam knows its way down a column, and water falls along it, like the edge that it follows.
        let turn = isVertical && kind != .hyperBeamSweep && kind != .cascadeCurtain ? KaraokeQuarterTurn(middle: CGPoint(x: frame.midX, y: frame.midY)) : nil
        let frame = turn?.line(frame) ?? frame, c = animation.lineTransition ?? .init(), u = unit, w = frame.width, h = frame.height
        var paint = KaraokeShapePass(durationMs: durationMs, unit: u, top: top, turn: turn)
        func at(_ x: Double, _ y: Double = 0) -> CGPoint { CGPoint(x: frame.midX + x * w, y: frame.midY + y * h) }
        func time(_ fraction: Double) -> Int { window.lowerBound + Int(Double(window.count) * fraction / 10) * 10 }
        let mid = at(0), left = at(-0.5), right = at(0.5)
        let engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0)
        switch kind {
        case .hyperBeamSweep:
            beam(c, window, frame, arrival, &paint)
        case .angelicWings:
            for side in [-1.0, 1] {
                for i in 0..<3 {
                    let opening = at(side * 0.24, -Double(i) * 0.12), closed = at(side * 0.03)
                    let mirror = side < 0 ? "\\fry180" : ""
                    let wide = "\\frx0\\frz\(Int(side) * i * 14)", folded = "\\frx72\\frz\(Int(side) * 74)"
                    paint.draw(IconicShape.wing, ["#96BDF4", "#D1EBFF", "#FFFEF8"][i], window, arrival ? opening : closed,
                               w * 0.59, h, to: arrival ? closed : opening, above: true, alpha: "30", blur: i == 0 ? 3 : 0,
                               tags: mirror + (arrival ? wide : folded), change: arrival ? folded : wide)
                }
                for i in 0..<6 {
                    let d = engine.draw(key: "wing", drawings: IconicShape.feathers, syllable: i)
                    paint.loose.draw(d.drawing, "#FCFEFF", time(Double(i) / 19)..<window.upperBound, at(side * Double(i) / 14, -0.4),
                               14 * u, 24 * u, to: at(side * Double(i + 1) / 12, 0.7), above: true, tags: d.turn, change: "\\fry135\\frz130")
                }
            }
        case .saberCrossCut:
            let color = switch c.saberColor ?? .pink { case .pink: "#FF389D"; case .emerald: "#34FFA8"; case .gold: "#FFBD32" }
            for hot in [false, true] {
                paint.draw(IconicShape.streak, hot ? "#FFFFFF" : color, time(0.12)..<time(0.78), left, h * 1.65, (hot ? 4 : 14) * u,
                           to: right, above: true, blur: hot ? 0 : 4, tags: "\\frz67", change: "\\frz104", zoom: 1.2)
            }
            paint.draw(IconicShape.streak, color, time(0.35)..<time(1), mid, w, 6 * u, above: true, blur: 2, change: "\\1a&HFF&\\fscy1")
        case .cycloneFunnel:
            for i in 0..<7 {
                let y = Double(i) / 6, dx = i % 2 == 0 ? 0.07 : -0.07
                let sway = "\\t(0,\(window.count / 2),\\frz-15)\\t(\(window.count / 2),\(window.count),\\frz12)"
                paint.draw(IconicShape.ring, i % 2 == 0 ? "#86EFED" : "#FFFFFF", window, at(-0.5 + dx, -y), w * (0.16 + 0.48 * y), h * 0.48,
                           to: at(0.5 - dx, -y), above: true, alpha: "68", blur: 1, tags: "\\frz14" + sway, zoom: 0.8)
                paint.loose.draw(IconicShape.shard, "#85AFA4", window, at(-0.4, y / 2), 6 * u, 8 * u, to: at(0.5 + dx, -y), above: true, change: "\\frz480")
            }
        case .cascadeCurtain:
            for i in 0..<12 {
                let x = (Double(i) + 0.5) / 12 - 0.5
                paint.draw(IconicShape.tile, i % 3 == 0 ? "#D1FFFF" : "#199AFF", window, at(x, -0.85), w / 10, h * 0.76,
                           to: at(x, 0.15), above: true, alpha: "78", blur: 1.4)
                paint.draw(IconicShape.disc, "#F5FFFF", window, at(x, -0.5), w / 9, h * 0.17, to: at(x, 0.5), above: true, alpha: "36", blur: 1)
                paint.loose.draw(IconicShape.ring, "#6EDFFF", time(0.65)..<time(1), at(x, 0.48), 9 * u, 9 * u, to: at(x * 1.1, 0.16), zoom: 0.38)
            }
        case .mirrorShatter:
            paint.draw(IconicShape.ring, "#B7F9FF", window, mid, w * 0.4, h * 0.5, above: true, blur: 1.3, zoom: 3)
            if !ghost.isEmpty, time(1) > time(0) {
                let flat = c.mirrorSeamFlip == true ? "\\fry90" : "\\frx180\\fry180", tilt = turn == nil ? flat : KaraokeQuarterTurn.first(flat)
                paint.events.append(.init(startCs: time(0) / 10, endCs: time(1) / 10, layer: 0,
                    text: "{\\an5\\pos(\(KaraokeShapePass.point(mid)))\(tags.joined())\(tilt)\\1c&HFFE9C2&\\alpha&H80&\\t(\\alpha&HFF&)}\(ghost)"))
            }
            if c.mirrorSeamFlip == true {
                paint.draw(IconicShape.tile, "#EEFFFF", window, mid, 3 * u, h, above: true, blur: 1)
            } else {
                for i in 0..<12 {
                    let x = Double(i % 6) / 5 - 0.5, side = i < 6 ? 1.0 : -1.0
                    if i < 4 {
                        paint.draw(IconicShape.fissure, "#DDFFFF", time(0)..<time(0.55), mid, w * 0.78, h, above: true, tags: "\\frz\(i * 45)", zoom: 1.23)
                    }
                    paint.loose.draw(IconicShape.shard, i % 2 == 0 ? "#92DBE6" : "#EEF9FF", time(0.4)..<time(1), at(x, side * 0.18), w / 4, h * 0.55,
                               to: at(x * 1.7, side), above: true, alpha: "49", tags: "\\frz\(i * 30)", change: "\\frx175\\fry230\\frz\(i * 30 + 175)", zoom: 0.23)
                }
            }
        case .lockOnHUD:
            if c.cockpitHorizon == true {
                paint.draw(IconicShape.grid, "#4FEDD5", window, at(0, 0.4), w * 1.3, h, alpha: "72", tags: "\\frx58")
                paint.draw(IconicShape.ring, "#7DEAFF", window, mid, h * 1.8, h * 1.8, alpha: "68")
            }
            let targets = pieces.filter { $0.endCs > $0.startCs }
            let count = min(targets.count, max(1, (limit - paint.events.count - 1) / 2))
            for i in 0..<count {
                let target = targets[i * targets.count / count]
                let start = time(0.68 * Double(i) / Double(count)), lock = time(0.9) - start
                let d = max(fontSize, target.length) + 8 * u
                let spot = turn?.line(target.center) ?? target.center
                let snap = "\\t(0,\(lock / 2),\\fscx\(Self.pixels(d))\\fscy\(Self.pixels(d)))\\t(\(lock / 2),\(lock),\\1c&H4034FF&)"
                paint.draw(IconicShape.bracket, "#49FF75", start..<time(0.96), spot, d * 1.55, d * 1.55, above: true, tags: snap, fade: 20)
                let ticks = "m 0 48 l 14 48 14 52 0 52 m 86 48 l 100 48 100 52 86 52 m 48 0 l 52 0 52 12 48 12 m 48 88 l 52 88 52 100 48 100"
                paint.draw(ticks, "#E8FFEF", start..<time(0.96), spot, d, d, above: true)
            }
            paint.draw(IconicShape.tile, "#FFFAE8", time(0.88)..<time(1), mid, w, h, above: true, alpha: "60", change: "\\1a&HFF&")
        case .starfieldJump, .dimensionalPortal:
            for i in 0..<18 {
                let a = Double(i) * .pi / 9
                let near = at(cos(a) * 0.04, sin(a) * 0.1), far = at(cos(a) * 0.78, sin(a) * 1.3)
                let warp = kind == .starfieldJump
                let angle = atan2(sin(a) * h * 1.2, cos(a) * w * 0.74) * 180 / .pi
                paint.draw(IconicShape.streak, warp ? "#BDFAFF" : "#D98AFF", window, arrival ? near : far, (warp ? 36 : 12) * u, 2 * u,
                           to: arrival ? far : near, tags: "\\frz\(Self.pixels(-angle))", change: warp ? "" : "\\frz\(i * 40)", zoom: arrival ? 2.5 : 0.25)
            }
            if kind == .dimensionalPortal {
                for i in 1...4 {
                    paint.draw(IconicShape.polygon(12, hollow: true), i % 2 == 0 ? "#AF5AFF" : "#67F9FF", window, mid, h * 1.8, h * 1.8,
                               alpha: "38", blur: 1, tags: "\\fry48\\frz\(i * 9)", change: "\\frz\(i * 65)", zoom: arrival ? 1.9 : 0.14)
                }
            }
        case .mangaPanel, .sumiBrush, .scrollUnroll:
            let ink = kind == .mangaPanel ? "#191823" : "#272129"
            if kind == .scrollUnroll {
                paint.draw(IconicShape.tile, "#FFE1A0", window, left, 32 * u, h * 1.2, to: right, above: true, tags: "\\bord\(Self.pixels(3 * u))\\3c&H355A84&")
                for side in [-0.5, 0.5] {
                    paint.draw(IconicShape.streak, "#91623F", window, at(0, side), w, 4 * u, alpha: "52")
                }
                paint.draw(IconicShape.brush, "#AF916B", window, left, 85 * u, h, to: right, alpha: "79", blur: 3)
            } else if kind == .mangaPanel {
                paint.draw(IconicShape.tile, ink, window, left, 9 * u, h * 1.4, to: right, above: true, tags: "\\frz-14")
                for i in 0..<15 {
                    let x = Double(i % 3) * 0.04, y = Double(i / 3) / 5 - 0.4, d = Double(4 + i % 3 * 3) * u
                    paint.draw(IconicShape.disc, ink, window, at(-0.5 - x, y), d, d, to: at(0.5 - x, y), above: true)
                }
            } else {
                for i in 0..<4 {
                    let y = Double(i) * 0.24 - 0.36
                    paint.draw(IconicShape.brush, ink, window, at(-0.5, y), w * 0.39, h * 0.35, to: at(0.5, y), above: true, alpha: "26", tags: "\\frz\(i * 3)")
                }
            }
        case .vhsTracking:
            for i in 0..<12 {
                let y = Double(i) / 12 - 0.46, sign = i % 2 == 0 ? 1.0 : -1.0
                paint.draw(IconicShape.tile, ["#EF2F66", "#54FFFE", "#FAFFFF"][i % 3], window, at(-0.15 * sign, y), w * 0.9, (i % 4 == 0 ? 5 : 1) * u,
                           to: at(0.2 * sign, y + 0.1), above: true, alpha: "72", tags: "\\t(0,\(window.count / 2),\\1a&HDD&)\\t(\(window.count / 2),\(window.count),\\1a&H42&)")
            }
        case .battleShutter:
            for side in [-1.0, 1] {
                for i in 0..<8 {
                    let x = Double(i) / 8 - 0.4375
                    let open = at(x, side * 0.84), closed = at(x, side * 0.26)
                    paint.draw(IconicShape.tile, i % 2 == 0 ? "#131426" : "#303354", window, arrival ? closed : open, w / 8, h * 0.55,
                               to: arrival ? open : closed, above: true, tags: "\\bord\(Self.pixels(u))\\3c&HAA864B&")
                }
            }
        default: break
        }
        return Array(paint.events.prefix(limit))
    }

    private func beam(_ c: KaraokeLineTransitionConfig, _ window: Range<Int>, _ frame: CGRect, _ arrival: Bool, _ paint: inout KaraokeShapePass) {
        let inks = (c.beamPalette ?? .positronCannon).inks, direction = c.sweep ?? .leftToRight
        let start = window.lowerBound, end = window.upperBound, fire = start + window.count / 40 * 10, hit = start + window.count * 8 / 100 * 10
        let u = unit, mid = CGPoint(x: frame.midX, y: frame.midY)
        let length = isVertical ? frame.height : frame.width
        let angle = isVertical ? "\\frz-90" : ""
        func along(_ d: Double, _ offset: Double = 0) -> CGPoint {
            isVertical ? CGPoint(x: mid.x + offset, y: mid.y + d) : CGPoint(x: mid.x + d, y: mid.y + offset)
        }
        func blast(_ from: CGPoint, _ to: CGPoint, _ range: Range<Int>, vertical: Bool) {
            // Move the center by half the length while scaling. The rear stays on the muzzle.
            let last = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
            let span = hypot(to.x - from.x, to.y - from.y)
            for (i, thick) in [42.0, 29, 17, 7].enumerated() {
                paint.draw(IconicShape.tile, inks[i], range, from, u, thick * u, to: last, above: true, alpha: i == 0 ? "55" : "00",
                           blur: [8, 4, 2, 0.7][i], tags: vertical ? "\\frz-90" : "", change: "\\fscx\(Self.pixels(span))", fade: 0)
            }
        }
        if direction == .orbitalDrop {
            let origin = CGPoint(x: mid.x, y: min(mid.y * 0.5, 92 * u))
            blast(origin, mid, start..<fire, vertical: true)
        }
        let sides: [Double] = switch direction {
        case .leftToRight: [-1]
        case .rightToLeft: [1]
        case .twinClash, .orbitalDrop: [-1, 1]
        }
        for side in sides {
            let orbital = direction == .orbitalDrop
            let d = orbital ? 0 : side * length / 2
            let source = along(d)
            // The overhead emitter fires once before the strike splits in two.
            if !orbital || side < 0 {
                let muzzle = orbital ? CGPoint(x: mid.x, y: min(mid.y * 0.5, 92 * u)) : source
                func offset(_ distance: Double, _ across: Double = 0) -> CGPoint {
                    if orbital { return CGPoint(x: muzzle.x + across, y: muzzle.y + distance) }
                    return along(d + distance, across)
                }
                if c.emitter == .cannon {
                    let sign = side > 0 ? "\\fry180" : ""
                    let back = offset(side * 124 * u, -22 * u), rest = offset(side * 39 * u), kick = offset(side * 52 * u)
                    let recoil = min(hit, fire + max(10, (hit - fire) / 4))
                    for detail in [false, true] {
                        let path = detail ? IconicShape.vents : IconicShape.barrel, color = detail ? "#93ABC4" : "#23334C"
                        let w = (detail ? 69.0 : 86.0) * u, h = (detail ? 20.0 : 32.0) * u
                        let straight = (orbital ? "\\frz-90" : angle) + sign, tilted = "\\frz\(isVertical || orbital ? -108 : -18)" + sign
                        paint.draw(path, color, start..<fire, back, w, h, to: rest, above: true, tags: tilted, change: straight, fade: 0)
                        paint.draw(path, color, fire..<recoil, rest, w, h, to: kick, above: true, tags: straight, fade: 0)
                        paint.draw(path, color, recoil..<hit, kick, w, h, to: rest, above: true, tags: straight, fade: 0)
                        paint.draw(path, color, hit..<end, rest, w, h, to: back, above: true, tags: straight, change: tilted, fade: 0)
                    }
                    for i in 0..<3 {
                        let vent = offset(side * Double(20 + i * 12) * u)
                        paint.loose.draw(IconicShape.tongue, "#ECF6FF", hit..<end, vent, 11 * u, 18 * u,
                                   to: CGPoint(x: vent.x + side * 18 * u, y: vent.y - 35 * u), above: true, alpha: "62", blur: 3, change: "\\1a&HFF&", zoom: 1.8)
                    }
                } else {
                    paint.draw(IconicShape.disc, inks[1], start..<fire, muzzle, 10 * u, 10 * u, above: true, blur: 4, zoom: 4)
                    for i in 0..<7 {
                        let a = Double(i) * 2 * .pi / 7
                        paint.loose.draw(IconicShape.glint, inks[3], start..<fire, offset(cos(a) * 54 * u, sin(a) * 54 * u), 7 * u, 7 * u,
                                   to: muzzle, above: true, zoom: 0.4)
                    }
                }
            }
            for i in 0..<3 {
                let span = Double(62 + 21 * i) * u
                paint.draw(IconicShape.ring, inks[4], start..<fire, along(d - side * Double(i * 12) * u), span * 0.36, span,
                           to: source, above: true, blur: 1, tags: angle, zoom: 0.18)
            }
            let target = direction == .twinClash ? mid : along((orbital ? side : -side) * length / 2)
            blast(source, target, fire..<hit, vertical: isVertical)
            paint.draw(IconicShape.ring, inks[4], fire..<hit, source, 14 * u, 49 * u, to: target, above: true, blur: 1, tags: angle)
        }
        paint.draw(IconicShape.streak, inks[2], hit..<end, mid, length, 17 * u, above: true, blur: 3, tags: angle, change: "\\fscy0\\1a&HFF&")
        if sides.count == 2 {
            paint.loose.draw(IconicShape.glint, inks[3], hit..<end, mid, 40 * u, 40 * u, above: true, blur: 2, change: "\\1a&HFF&", zoom: arrival ? 4 : 2)
        }
    }
}
