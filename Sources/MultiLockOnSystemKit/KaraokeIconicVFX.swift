import Foundation

extension KaraokeSignatureFXKind {
    /// Whether it is a scene of 19t or one of the effects of 19u, which share one allowance for their shapes.
    var hasIconicArt: Bool { category == .iconic || category == .creative }
}

extension KaraokeLineAnimator {
    /// Scene elements are drawn once per line. Beat elements share the remaining allowance across syllables.
    func iconicShapes(_ effects: [KaraokeSignatureFX], _ sung: [KaraokeLineLayout.Piece], look: Look, limit: Int) -> [KaraokeAnimatedEvent] {
        guard limit > 0, !effects.isEmpty, !sung.isEmpty else { return [] }
        let engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0)
        let pass = KaraokeShapePass(durationMs: durationMs, unit: unit, top: look.layer + 2)
        func drawn(_ draw: (inout KaraokeShapePass) -> Void) -> [KaraokeAnimatedEvent] {
            var pass = pass
            draw(&pass)
            return pass.events
        }
        // 20b: what one effect leaves of a syllable goes to the others, whichever kind it is.
        let scenes = effects.filter { $0.kind.category == .iconic }, creative = effects.filter { $0.kind.category == .creative }
        let groups = sung.enumerated().map { index, piece in
            let own = creative.isEmpty ? animation : reacting(to: piece).animation
            return KaraokeEventBudget.fairly(
                scenes.map { fx in drawn { iconicBeat(fx, piece, index, engine, &$0) } } + creative.map { fx in drawn { creativeBeat(own[signature: fx.kind] ?? fx, sung, index, engine, &$0) } }
            )
        }
        // The scenes around the line leave half of the shapes for its syllables, if those need it.
        let fixed = KaraokeEventBudget.fairly(
            drawsFrame ? effects.map { fx in drawn { scenery(fx, sung, &$0) } } : [], limit: max(limit / 2, limit - groups.reduce(0) { $0 + $1.count })
        )
        return fixed + Self.fitting(groups, limit: limit - fixed.count)
    }

    private func scenery(_ fx: KaraokeSignatureFX, _ sung: [KaraokeLineLayout.Piece], _ paint: inout KaraokeShapePass) {
        let u = unit * fx.value(.size) / 100, life = 0..<durationMs, turn = columnTurn, frameBox = turn?.line(frameBox) ?? frameBox
        let screen = CGRect(origin: .zero, size: canvas), edges = turn?.line(screen) ?? screen
        paint.turn = turn
        let w = max(frameBox.width + 36 * u, 120 * u), h = max(frameBox.height + 26 * u, 64 * u)
        func at(_ x: Double = 0, _ y: Double = 0) -> CGPoint { CGPoint(x: frameBox.midX + x, y: frameBox.midY + y) }
        let span = min(400, durationMs / 3), exit = durationMs - span
        switch fx.kind {
        case .octagonalBarrier where fx.option != .ripplePulse:
            let shatter = fx.option == .neutralizeShatter
            let wall = 0..<(shatter ? exit : durationMs)
            let tilt = "\\fry-34\\frx12"
            paint.draw(IconicShape.polygon(8), "#FF6A00", wall, at(), w * 1.5, h * 1.9, alpha: "BC", tags: tilt)
            for factor in [1.48, 1.25, 1.02] {
                paint.draw(IconicShape.polygon(8, hollow: true), "#FFB830", wall, at(), w * factor, h * factor, alpha: "48", blur: 1, tags: tilt)
            }
            if shatter {
                paint.draw(IconicShape.fissure, "#FFFBD6", max(0, exit - 160)..<exit, at(), w, h, above: true, zoom: 1.2)
                for i in 0..<10 {
                    let a = Double(i) * .pi / 5, x = cos(a) * w, y = sin(a) * h
                    paint.loose.draw(IconicShape.shard, i % 2 == 0 ? "#FFB830" : "#FF6A00", exit..<durationMs, at(x / 5, y / 5), w / 6, h / 2,
                               to: at(x, y * 2), above: true, change: "\\fry230\\frz\(i * 65)", zoom: 0.15)
                }
            }
        case .orbitalPyramidShield:
            let corners = [at(0, -h), at(-w * 0.6, h * 0.45), at(0, h * 0.7), at(w * 0.6, h * 0.45)]
            for (i, pos) in corners.enumerated() {
                let far = CGPoint(x: i % 2 == 0 ? pos.x : (i == 1 ? edges.minX - w : edges.maxX + w), y: i < 2 ? edges.minY - h : edges.maxY + h)
                let angle = "\\frz\(i * 90)"
                for inner in [false, true] {
                    let path = inner ? IconicShape.inlay : IconicShape.pylon, color = inner ? "#162944" : "#FAFCFF"
                    let x = (inner ? 7.0 : 15) * u, y = (inner ? 19.0 : 28) * u
                    paint.draw(path, color, 0..<span, far, x, y, to: pos, tags: "\\frz-130", change: angle, fade: 0)
                    paint.draw(path, color, span..<exit, pos, x, y, tags: angle, fade: 0)
                    paint.draw(path, color, exit..<durationMs, pos, x, y, to: far, tags: angle, change: "\\frz480", fade: 0)
                }
            }
            for side in [-1.0, 1] {
                let pos = at(side * w * 0.29, -h * 0.15)
                let mirror = side < 0 ? "\\fry180" : ""
                paint.draw("m 0 0 l 100 83 0 100", "#4CFF9A", span..<exit, pos, w * 0.58, h * 1.7, alpha: "B4", blur: 1, tags: mirror)
                paint.draw("m 0 0 l 100 83 0 100 m 2 5 l 2 97 95 82", "#4CFF9A", span..<exit, pos, w * 0.58, h * 1.7, blur: 1, tags: mirror)
            }
        case .cyberJack:
            paint.draw(IconicShape.grid, "#17FF97", life, at(0, h / 3), w * 1.6, h * 1.4, alpha: "66", blur: 0.6, tags: "\\frx32")
            for opening in [true, false] {
                let range = opening ? 0..<span : exit..<durationMs
                paint.draw(IconicShape.tile, "#36FFF3", range, at(), (opening ? 3 : 42) * u, h * 2, above: true, alpha: "78", blur: 3, change: "\\fscx\(Self.pixels((opening ? 42 : 3) * u))")
                for i in 1...3 {
                    let r = (opening ? 0.12 : 1.0) * Double(i)
                    paint.draw(IconicShape.polygon(6, hollow: true), "#5EFFCB", range, at(), w * r / 2, h * r / 2,
                               above: true, tags: "\\fry36", change: "\\frz60", zoom: opening ? 8 : 0.12)
                }
            }
            for i in 0..<6 {
                let start = exit + span / 2 + i * span / 16
                paint.loose.draw(i == 0 ? IconicShape.disc : IconicShape.polygon(6), "#75FFF6", start..<durationMs, at(), (i == 0 ? 15 : 7) * u, 10 * u,
                           to: at(w * (1 - Double(i) / 9), h * 0.5), above: true, blur: 1)
            }
        case .timeStopGears:
            let held = sung.max { $0.endCs - $0.startCs < $1.endCs - $1.startCs }
            let stop = (held?.startCs ?? 0) * 10, restart = min(durationMs, stop + min(320, ((held?.endCs ?? 0) * 10 - stop)))
            for i in 0..<3 {
                let sign = i == 1 ? -1 : 1, d = (i == 1 ? 112.0 : 78.0) * u
                // 20b: a change that takes no time is one over the whole line for a player, so a line that starts with its longest
                // syllable stands still at once.
                let spin = (stop > 0 ? "\\t(0,\(stop),\\frz\(sign * 120))" : "\\frz\(sign * 120)") + (restart < durationMs ? "\\t(\(restart),\(durationMs),\\frz\(sign * 300))" : "")
                paint.draw(IconicShape.gear, i == 1 ? "#C78531" : "#FFDA72", life, at(Double(i - 1) * w * 0.34), d, d, alpha: "64", tags: spin)
            }
            paint.draw(IconicShape.ring, "#FFFBE2", stop..<restart, at(), 38 * u, 38 * u, above: true, zoom: 4)
        case .domainHorizon:
            for i in 0..<7 {
                let x = Double(i - 3) * w / 5, rise = Double(20 + (i * 31) % 60) * u
                paint.draw(IconicShape.tile, "#171933", life, at(x, -rise / 2), 23 * u, rise, to: at(x, -rise / 2 - 12 * u),
                           tags: "\\3c&HFFD177&\\bord\(Self.pixels(unit))\\fry28", change: "\\fry-28")
            }
            paint.draw(IconicShape.grid, "#61EFFF", life, at(0, h * 0.6), w * 2, h, alpha: "36", blur: 0.8, zoom: 1.25)
        case .spiritChain:
            for i in 0..<12 {
                let sign = i % 2 == 0 ? 1.0 : -1.0, x = (Double(i) - 5.5) * w / 12
                let pos = at(x, h * 0.38), angle = "\\frx\(i % 2 == 0 ? 15 : 66)"
                let color = i % 2 == 0 ? "#DDEAFF" : "#8DA5BF"
                paint.draw(IconicShape.link, color, 0..<span, at(x - w, -h * sign), w / 9, 17 * u, to: pos, tags: angle, fade: 0)
                let shakes = sung.prefix(32).map { piece in
                    let hit = max(0, piece.startCs * 10 - span)
                    return "\\t(\(hit),\(hit + 50),\\frz\(Int(sign) * 12))\\t(\(hit + 50),\(hit + 120),\\frz0)"
                }.joined()
                paint.draw(IconicShape.link, color, span..<exit, pos, w / 9, 17 * u, tags: angle + shakes, fade: 0)
                paint.draw(IconicShape.link, color, exit..<durationMs, pos, w / 9, 17 * u, to: at(x * 2, sign * h * 2), tags: angle, change: "\\frz370\\fry240", fade: 0)
            }
        default: break
        }
    }

    private func iconicBeat(
        _ fx: KaraokeSignatureFX, _ piece: KaraokeLineLayout.Piece, _ index: Int, _ engine: KaraokeEffectVariationEngine, _ paint: inout KaraokeShapePass
    ) {
        let u = unit * fx.value(.size) / 100, start = piece.startCs * 10, end = piece.endCs * 10
        // Feathers fall in a column too, and the lines of a manga are around the picture.
        let turn = fx.kind == .seraphPlume || fx.kind == .mangaImpact ? nil : columnTurn, frameBox = turn?.line(frameBox) ?? frameBox
        paint.turn = turn
        let beat = start..<end, trail = start..<(end + 200), center = turn?.line(piece.center) ?? piece.center
        func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: center.x + x * u, y: center.y + y * u) }
        let middle = CGPoint(x: frameBox.midX, y: frameBox.midY)
        switch fx.kind {
        case .octagonalBarrier:
            if fx.option == .neutralizeShatter && start >= durationMs - min(400, durationMs / 3) { return }
            for (i, color) in ["#FF6A00", "#FFB830", "#FFFBD6"].enumerated() {
                let d = Double(62 - i * 14) * u
                paint.draw(IconicShape.polygon(8, hollow: true), color, trail, center, d, d, blur: i == 2 ? 0 : 1.5,
                           tags: "\\fry-34\\frx12", change: "\\1a&HFF&", zoom: fx.option == .ripplePulse ? 2.3 : 1.22)
            }
        case .prismaticWing:
            if fx.option == .asymmetricSurge {
                for (i, color) in ["#975DFF", "#00C799", "#5AEDD1", "#FFB635"].enumerated() {
                    let y = Double(i) * 7
                    paint.draw(IconicShape.flare, color, trail, at(-54, -46 + y), (172 - 13 * Double(i)) * u, (94 - y) * u,
                               to: at(36, -34 + y), alpha: "45", blur: i == 0 ? 3 : 0.6, change: "\\frz-12")
                }
                for i in 0..<3 {
                    let arc = engine.draw(.bolts, syllable: index, particle: i)
                    paint.draw(arc.drawing, "#E7FFE0", beat, at(Double(i * 27 - 34), -19), 22 * u, 32 * u, above: true, tags: arc.turn, zoom: 1.4)
                }
            } else {
                for (i, color) in ["#FFFDF4", "#5CEAFF", "#80FFD4", "#FFCE69", "#FF87AC", "#B08AFF"].enumerated() {
                    // Two reflected contours share an event and the same opening angle.
                    let wings = "m 50 100 b 39 36 25 70 0 0 b 17 77 37 52 50 100 m 50 100 b 61 36 75 70 100 0 b 83 77 63 52 50 100"
                    paint.draw(wings, color, trail, at(0, -21 - Double(i * 4)), 164 * u, (40 + Double(i * 7)) * u, alpha: "38", blur: 1.2,
                               tags: "\\frx44", change: "\\frx0", zoom: 1.16)
                }
                for i in 0..<6 {
                    let x = Double((i % 2 == 0 ? -1 : 1) * (48 + i * 5))
                    paint.loose.draw(IconicShape.glint, "#E5FFFF", start..<(end + 350), at(x, -32), 4 * u, 5 * u, to: at(x * 1.4, 10), above: true, zoom: 0.1)
                }
            }
        case .plasmaWings:
            let color = fx.option == .azureCyan ? "#38D9FF" : "#FF3B8D", base = fx.isOn ? middle : center
            for sign in [-1.0, 1] {
                let pos = CGPoint(x: base.x + sign * 54 * u, y: base.y - 28 * u)
                let angle = "\\frz\(Int(sign * 29))"
                paint.draw(IconicShape.streak, color, trail, pos, 140 * u, 36 * u, blur: 6, tags: angle, zoom: 1.2)
                paint.draw(IconicShape.streak, "#FFFFFF", beat, pos, 129 * u, 11 * u, blur: 1.1, tags: angle, zoom: 1.15)
                for i in 0..<3 {
                    let far = CGPoint(x: pos.x + sign * 80 * u, y: pos.y - Double(18 + i * 19) * u)
                    paint.loose.draw(IconicShape.streak, color, trail, pos, 23 * u, 2 * u, to: far, above: true, tags: angle, zoom: 0.25)
                }
            }
        case .orbitalPyramidShield:
            paint.draw(IconicShape.polygon(3, hollow: true), "#4CFF9A", beat, middle, frameBox.width + 80 * u, 128 * u,
                       alpha: "30", blur: 2, tags: "\\frz90", change: "\\1a&HFF&", zoom: 1.12)
        case .powerAura:
            let palette: (String, String) = switch fx.option {
            case .crimsonFury: ("#EC173C", "#FF9574")
            case .azureGod: ("#0783FF", "#5DF9FF")
            case .rose: ("#F51F96", "#FFAAE2")
            case .silverInstinct: ("#A8B9E5", "#FCFEFF")
            default: ("#FFB41C", "#FFF590")
            }
            let spread = (fx.value(.width) - 1) / 99
            let reach = 25 * u + spread * frameBox.width / 2
            let x = center.x + (middle.x - center.x) * spread
            for i in 0..<6 {
                let offset = Double(i % 3 - 1) * reach * 0.78
                let height = Double(i < 3 ? 84 : 55) * u
                let base = CGPoint(x: x + offset, y: center.y - height / 5)
                paint.draw(IconicShape.tongue, i < 3 ? palette.0 : palette.1, trail, base, reach, height,
                           to: CGPoint(x: base.x - offset * 0.25, y: base.y - height / 3), alpha: "55", blur: i < 3 ? 4 : 1.5,
                           tags: "\\frz\(i * 5 - 14)", change: "\\frz\(18 - i * 6)", zoom: 1.18)
            }
            for i in 0..<2 {
                let arc = engine.draw(.bolts, syllable: index, particle: i)
                paint.draw(arc.drawing, "#F3FCFF", beat, at(i == 0 ? -22 : 22, -12), 14 * u, 33 * u, above: true, tags: arc.turn, zoom: 1.3)
            }
            for i in 0..<4 {
                let side = Double(i * 21 - 31)
                paint.loose.draw(IconicShape.polygon(5), "#756662", trail, at(side, 22), 5 * u, 4 * u, to: at(side * 1.3, -26), change: "\\frz210", zoom: 0.5)
            }
        case .seraphPlume:
            for i in 0..<5 {
                let feather = engine.draw(key: "seraph", drawings: IconicShape.feathers, syllable: index, particle: i)
                let dx = Double(i - 2) * 18, size = u * feather.scale
                let flight = start..<(start + 760 + i * 70)
                for glow in [true, false] {
                    paint.loose.draw(feather.drawing, glow ? "#ACD7FF" : "#FFFDF8", flight, at(dx / 3, -12), 15 * size, 27 * size,
                               to: at(dx, 48), above: true, blur: glow ? 4 : 0, tags: "\\fry-48\\frz-24\\t(0,360,\\frz30)\\t(360,740,\\frz-22)",
                               change: "\\fry150", fade: 210)
                }
            }
        case .missileSwarm:
            for i in 0..<3 {
                let dx = Double(54 + 22 * i) * (i == 1 ? 1 : -1), dy = Double(-25 - 11 * i)
                let range = max(0, start - 230 + i * 40)..<(start + 100)
                let side = dx > 0 ? "\\fry180" : ""
                paint.draw(IconicShape.loop, "#D3DFEE", range, at(dx / 2, dy / 2), abs(dx) * u, abs(dy) * u, alpha: "52", blur: 1, tags: side)
                paint.draw(IconicShape.glint, "#FFB022", range, at(dx, dy), 9 * u, 9 * u, to: center, above: true, blur: 1)
                paint.loose.draw(IconicShape.glint, "#FFF293", start..<(start + 210), center, 17 * u, 17 * u, above: true, tags: "\\frz\(i * 30)", change: "\\1a&HFF&", zoom: 2)
            }
        case .cathedralMosaic:
            let glass = ["#FF436F", "#4E8AFF", "#00DDBA", "#FFBA46", "#AF69F1"]
            for i in 0..<10 {
                let a = Double(i) * .pi / 5
                paint.draw(IconicShape.petal, glass[i % 5], trail, at(sin(a) * 58, -cos(a) * 58), 21 * u, 39 * u,
                           to: at(sin(a) * 19, -cos(a) * 19), alpha: "60", tags: "\\frz\(-i * 36)\\bord\(Self.pixels(unit))\\3c&H49351F&")
            }
            paint.draw(IconicShape.ring, "#FFDD8B", trail, center, 82 * u, 82 * u, tags: "\\frx25", change: "\\frx0")
        case .mangaImpact:
            let punch = start..<(start + 190)
            if fx.isOn { paint.draw(IconicShape.tile, "#FFFFFF", start..<(start + 80), middle, canvas.width * 2, canvas.height * 2, alpha: "70", fade: 0) }
            for i in 0..<10 {
                let angle = Double(i) * .pi / 5, dx = cos(angle), dy = sin(angle)
                let length = min(canvas.width * 0.26, u * 195)
                let edge = CGPoint(x: canvas.width * (0.5 + dx * 0.51), y: canvas.height * (0.5 + dy * 0.51))
                let ink = "m 0 50 l 100 29 100 69 m 20 0 l 100 6 100 13 m 30 100 l 100 88 100 96"
                paint.draw(ink, i % 2 == 0 ? "#101021" : "#FFFFFF", punch, edge, length, 93 * u,
                           to: CGPoint(x: edge.x - dx * length / 3, y: edge.y - dy * length / 3), above: true, tags: "\\frz\(-i * 36)")
            }
        default: break
        }
    }
}
