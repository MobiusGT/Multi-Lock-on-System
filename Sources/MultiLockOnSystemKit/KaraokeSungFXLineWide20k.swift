import CoreGraphics
import Foundation

// MARK: - 20k One stage per lyric, E72–E124

extension KaraokeSungFXKind {
    func drawStylizedStage(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        guard isLineWide, stage.durationMs >= 20 else { return }
        let set = SungSet(stage, beats: pass.beats(atMost: 48), main: main, accent: accent, light: light)
        switch family {
        case .shonenAction, .mechaSciFi: set.action(self, &pass)
        case .magicFantasy: set.fantasy(self, &pass)
        case .moodDrama: set.mood(self, &pass)
        default: break
        }
    }
}

/// Positions are along and across the line in fortieths of the font size. ScenePass turns the whole set for a column,
/// thins the props before the layers, and clips every movement to the handoff.
private struct SungSet {
    typealias Key = KaraokeScenePass.Key
    typealias Beat = KaraokeSceneStage.Beat
    let stage: KaraokeSceneStage
    let beats: [Beat]
    let main: String, accent: String, light: String
    let end: Int, climax: Int
    let half: Double, top: Double, bottom: Double

    init(_ stage: KaraokeSceneStage, beats: [Beat], main: String, accent: String, light: String) {
        self.stage = stage
        (self.main, self.accent, self.light) = (main, accent, light)
        end = stage.durationMs
        let duration = stage.durationMs
        self.beats = beats.filter { $0.time.lowerBound < duration }
        climax = min(max(0, duration - 100), stage.climaxes.last?.time.lowerBound ?? duration / 2)
        half = max(48, stage.line.width / stage.size / 2 + 12)
        top = -stage.line.height / stage.size / 2
        bottom = -top
    }

    func at(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: stage.line.midX + x * stage.size, y: stage.line.midY + y * stage.size)
    }
    func box(_ width: Double, _ height: Double) -> CGSize { .by(width * stage.size, height * stage.size) }
    func x(_ beat: Beat) -> Double { (beat.center.x - stage.line.midX) / stage.size }
    func across(_ i: Int, _ count: Int) -> Double { half * (2 * (Double(i) + 0.5) / Double(count) - 1) }
    func untilEnd(_ start: Int) -> Range<Int> { start..<max(start, end) }
    func variant(_ i: Int, _ count: Int) -> Int {
        stage.part.engine.variantIndex(key: stage.part.key, count: count, syllable: i)
    }

    func action(_ kind: KaraokeSungFXKind, _ p: inout KaraokeScenePass) {
        let last = beats.last?.time.lowerBound ?? climax
        switch kind {
        case .orbsFromEveryone:
            let sky = at(0, top - 42), growth = [Key(0..<end, zoom: 4.8)]
            p.draw(.disc, main, sky, box(19, 19), opacity: 0.7, blur: 7 * stage.size, keys: growth)
            p.draw(.disc, light, sky, box(11, 11), keys: growth, layer: 1)
            p.draw(.halo, accent, sky, box(16, 16), keys: growth, layer: 2)
            for (i, b) in beats.enumerated() {
                let t = b.time.lowerBound, from = at(x(b), bottom), travel = t..<t + 470
                p.draw(.disc, i.isMultiple(of: 2) ? main : accent, from, box(10, 10), during: travel, to: sky, blur: stage.size * 1.8)
                p.draw(.disc, light, from, box(4, 4), during: travel, to: sky, layer: 1)
            }
        case .sixStepThunder:
            p.draw(SungShape.bolt, accent, at(0, top - 11), box(half * 2, 14), opacity: 0.38, blur: 2 * stage.size)
            var previous = at(-half, bottom)
            for (i, b) in beats.enumerated() {
                let point = at(x(b), i.isMultiple(of: 2) ? top - 10 : bottom + 5)
                let t = b.time.lowerBound, stop = i + 1 < beats.count ? beats[i + 1].time.lowerBound : end
                guard stop > t else { continue }
                let angle = atan2(previous.y - point.y, point.x - previous.x) * 180 / Double.pi
                p.draw(SungShape.bolt, main, previous, box(68, 16), during: t..<stop, to: point, angle: angle, fade: (0, 0))
                p.draw(SungShape.bolt, light, previous, box(59, 6), during: t..<stop, to: point, angle: angle, fade: (0, 0), layer: 1)
                p.draw(SungShape.sparkle, light, point, box(22, 35), during: stop - 100..<stop + 130, layer: 2)
                previous = point
            }
        case .percentToExplosion:
            let y = top - 25, center = at(0, y)
            p.draw(.block, "#131329", center, box(104, 41), opacity: 0.83)
            p.draw(SungShape.percent, light, at(34, y), box(21, 27))
            let steps = min(100, max(1, last / 50))
            for i in 0...steps {
                let t = last * i / (steps * 10) * 10, stop = i == steps ? end : last * (i + 1) / (steps * 10) * 10
                guard stop > t else { continue }
                let value = 100 * i / steps
                p.draw(SungShape.number(value, digits: String(value).count), i == steps ? main : light, at(-12, y),
                       box(Double(String(value).count) * 19, 29), during: t..<stop, fade: (0, 0))
            }
            for (i, color) in [main, "#FF9B21", "#FFEB54", "#56FF80", accent, "#B86FFF"].enumerated() {
                let t = last + 30 * i
                p.draw(.halo, color, center, box(48, 27), during: t..<t + 700, keys: [Key(t..<t + 700, opacity: 0, zoom: 9)], layer: 1)
            }
        case .riseFromTheShadow:
            p.draw(.disc, main, at(0, bottom), box(half * 2.3, 24), opacity: 0.87, blur: 4 * stage.size)
            let n = p.count(7, atLeast: 3)
            for i in 0..<n {
                let x = across(i, n), t = i * end / (n * 20) * 10, height = stage.this("guard", i, 60...98)
                for rim in [true, false] {
                    p.draw(SungShape.sentinel, rim ? accent : main, at(x, bottom), box(rim ? 53 : 48, height), during: untilEnd(t),
                           to: at(x, top - height / 4), blur: rim ? 3 * stage.size : 0, keys: [Key(t..<t + 500, opacity: 1)], layer: rim ? 1 : 0)
                }
                p.draw(.block, light, at(x, bottom - height * 0.34), box(9, 1.6), during: untilEnd(t), to: at(x, top - height * 0.59), layer: 2)
            }
        case .colossalSteam:
            let strike = beats.first?.time.lowerBound ?? 0
            p.draw(.disc, accent, at(0, bottom), box(2 * half, 23), opacity: 0.3, blur: 5 * stage.size)
            p.draw(SungShape.bolt, main, at(0, top - 80), box(232, 58), during: strike..<strike + 340, blur: 2 * stage.size, angle: -85)
            p.draw(SungShape.bolt, light, at(0, top - 80), box(232, 24), during: strike..<strike + 250, angle: -85, layer: 1)
            for (i, beat) in beats.enumerated() {
                let t = beat.time.lowerBound + 100, pos = x(beat)
                p.draw(SungShape.puffs[variant(i, SungShape.puffs.count)], light, at(pos, bottom), box(32, 27), during: t..<t + 960,
                       to: at(pos + stage.this("steam", i, -28...28), top - 64), opacity: 0.78, blur: 3 * stage.size, keys: [Key(t..<t + 960, opacity: 0.08, zoom: 3)])
                p.draw(SungShape.wisp, accent, at(pos, bottom), box(16, 58), during: t..<t + 710, to: at(pos - 10, top - 18), blur: stage.size, layer: 2)
            }
        case .crossShapedBlast:
            let x = stage.climaxes.last.map { self.x($0) } ?? 0
            p.draw(.disc, accent, at(x, 0), box(85, 24), opacity: 0.6, blur: 6 * stage.size)
            for i in 0..<3 {
                let t = max(0, climax - 80 + i * 30), width = [36.0, 23, 8][i], color = [accent, main, light][i]
                let grow = [Key(t..<t + 170, stretch: .by(1, 28)), Key(t + 170..<t + 610, opacity: 0, stretch: .by(0.3, 34))]
                p.draw(.block, color, at(x, bottom), box(width, 10), during: t..<t + 620, blur: Double(2 - i) * 3 * stage.size, keys: grow, anchor: 2, layer: i)
                p.draw(.block, color, at(x, top - 55), box(6, width * 0.64), during: t..<t + 620, blur: Double(2 - i) * 2 * stage.size,
                       keys: [Key(t..<t + 180, stretch: .by(26, 1)), Key(t + 180..<t + 620, opacity: 0, stretch: .by(39, 0.2))], layer: i)
            }
        case .threePanelVote:
            let width = half * 0.6, y = top - 22
            for i in -1...1 {
                let center = at(Double(i) * (width + 5), y)
                p.draw(.panel(width * stage.size, 39 * stage.size), "#111D28", center)
                p.draw(SungShape.camera, light, center, box(width, 39), opacity: 0.74, layer: 1)
                for (j, beat) in beats.enumerated() {
                    let t = beat.time.lowerBound, stop = j + 1 < beats.count ? beats[j + 1].time.lowerBound : end
                    guard stop > t else { continue }
                    let yes = j.isMultiple(of: 2), tint = yes ? main : accent
                    p.draw(.block, tint, center, box(width - 6, 30), during: t..<stop, opacity: 0.42, fade: (0, 0), layer: 2)
                    p.draw(yes ? SungShape.check : SungShape.deny, tint, center, box(21, 3), during: t..<stop,
                           keys: [Key(t..<t + 80, stretch: .by(1, 7))], fade: (0, 0))
                }
            }
        case .endlessPunch:
            let start = at(-half, top - 18), finish = at(half, top - 18)
            p.draw(.block, accent, start, box(3, 18), keys: [Key(0..<end, stretch: .by(2 * half / 3, 1))], anchor: 4)
            p.draw(.block, light, start, box(3, 3), keys: [Key(0..<end, stretch: .by(2 * half / 3, 1))], anchor: 4, layer: 1)
            p.draw(SungShape.fist, main, start, box(60, 42), to: finish)
            for (i, b) in beats.enumerated() {
                let t = b.time.lowerBound, x = -half + 2 * half * Double(t) / Double(end)
                p.draw(.halo, i.isMultiple(of: 2) ? main : light, at(x, top - 18), box(12, 35), during: t..<t + 440, keys: [Key(t..<t + 440, opacity: 0, zoom: 2.4)], layer: 1)
            }
        default: break
        }
    }

    func fantasy(_ kind: KaraokeSungFXKind, _ p: inout KaraokeScenePass) {
        switch kind {
        case .fieldOfBlades:
            p.draw(.disc, light, at(0, 0), box(half * 2.6, 96), opacity: 0.44, blur: stage.size * 7)
            for i in 0..<3 {
                let x = Double(i - 1) * half * 0.72, diameter = i == 1 ? 100.0 : 68.0
                p.draw(SungShape.cog, accent, at(x, top - 14), box(diameter, diameter), opacity: 0.55,
                       keys: [Key(0..<end, angle: i == 1 ? 95 : -75)], layer: 1)
            }
            let n = p.count(12, atLeast: 3)
            for i in 0..<n {
                let length = stage.this("blade", i, 56...106)
                p.draw(SungShape.blade, main, at(across(i, n), bottom - length * 0.35), box(length, 23),
                       angle: -90 + stage.this("lean", i, -17...17))
            }
        case .goldenArmory:
            p.draw(.halo, accent, at(0, top - 22), box(half * 1.8, 67), opacity: 0.57, keys: [Key(0..<end, zoom: 1.24)])
            for (i, b) in beats.enumerated() {
                let t = b.time.lowerBound, offset = i.isMultiple(of: 2) ? -30.0 : 30.0, origin = at(x(b) + offset, top - 48)
                for j in 0..<3 {
                    let from = t - 240 + j * 50
                    p.draw(.halo, j == 1 ? light : main, origin, box(11, 7), during: from..<t + 330,
                           keys: [Key(from..<t + 330, opacity: 0, zoom: 5)], layer: j)
                }
                let angle = atan2(origin.y - b.center.y, b.center.x - origin.x) * 180 / .pi
                p.draw(SungShape.blade, accent, origin, box(49, 11), during: t - 100..<t + 180, to: b.center, angle: angle)
                p.draw(SungShape.bladeLight, light, origin, box(38, 2), during: t - 100..<t + 180, to: b.center, angle: angle, layer: 1)
            }
        case .stackedCircleExplosion:
            let n = p.count(5, atLeast: 3), last = beats.last?.time.lowerBound ?? climax
            p.draw(.disc, main, at(0, top - 34), box(68, 92), opacity: 0.4, blur: 7 * stage.size)
            for i in 0..<n {
                let t = i * last / (n * 10) * 10, y = top - Double(i) * 86 / Double(n), w = 78 + 13 * Double(i)
                p.draw(SungShape.runeRing, accent, at(0, y), box(w, 25), during: untilEnd(t),
                       keys: [Key(t..<t + 200, zoom: 1.35), Key(last..<last + 240, opacity: 0.04, zoom: 2.3)])
                p.draw(.halo, light, at(0, y), box(w, 20), during: untilEnd(t), blur: stage.size, layer: 1)
            }
            p.draw(SungShape.burst, light, at(0, top - 35), box(39, 39), during: last..<last + 510, blur: 2 * stage.size,
                   keys: [Key(last..<last + 420, opacity: 0.1, zoom: 7, angle: 64)])
        case .flowerFieldSpell:
            p.draw(SungShape.vine, accent, at(0, bottom + 4), box(2 * half, 19), opacity: 0.82)
            let colors = [main, light, "#AD90FF", "#64D6FF"]
            for (i, b) in beats.enumerated() {
                for j in 0..<3 {
                    let t = b.time.lowerBound + 70 * j, pos = x(b) + [0.0, -15, 15][j], y = bottom - stage.number("stem", i, j, 6...27)
                    let grow = [Key(t..<t + 280, zoom: 4.6, angle: 65)]
                    p.draw(SungShape.vine, accent, at(pos, bottom + 5), box(4, 5), during: untilEnd(t),
                           angle: 90, keys: [Key(t..<t + 280, stretch: .by((bottom + 5 - y) / 4, 1))], anchor: 4, layer: j)
                    p.draw(SungShape.rosePetals, colors[(variant(i, 4) + j) % 4], at(pos, y), box(4, 4), during: untilEnd(t), keys: grow, layer: j)
                    p.draw(.disc, light, at(pos, y), box(5, 5), during: untilEnd(t + 140), layer: 2)
                }
            }
        case .ribbonMuskets:
            let count = p.count(9, atLeast: 3)
            for i in 0..<count {
                let x = across(i, count), y = top - 14 - 51 * sqrt(max(0, 1 - x * x / (half * half))), a = 90 - x / half * 56
                let origin = at(x, y), way = KaraokeSungFXKind.direction(a), tip = at(x + 36 * way.x, y - 36 * way.y)
                p.draw(SungShape.musket, main, origin, box(74, 14), angle: a)
                p.draw(SungShape.ribbonStrand, accent, origin, box(29, 13), angle: a - 92, keys: [Key(0..<end, angle: a - 61)], layer: 1)
                for (j, b) in beats.enumerated() where j % count == i {
                    let t = b.time.lowerBound
                    p.draw(SungShape.burst, light, tip, box(12, 12), during: t..<t + 240, blur: stage.size, keys: [Key(t..<t + 200, opacity: 0, zoom: 3)])
                }
            }
        case .paperCollageLabyrinth:
            let count = p.count(13, atLeast: 4)
            p.draw(SungShape.stitch, light, at(-12, bottom), box(2 * half, 18), to: at(12, bottom - 5))
            for i in 0..<count {
                let x = across(i, count), y = stage.this("scrap", i, top - 21...bottom), a = stage.this("turn", i, -36...36)
                let art = [SungShape.checker, SungShape.facetFire, SungShape.talisman][variant(i, 3)]
                p.draw(art, i.isMultiple(of: 2) ? main : accent, at(x, y), box(43, 41), to: at(x + 26, y - 12),
                       angle: a, keys: [Key(0..<end, angle: a + 47)])
                p.draw(SungShape.stitch, light, at(x, y), box(47, 11), to: at(x + 26, y - 12), angle: a, layer: 1)
            }
        default: break
        }
    }

    func mood(_ kind: KaraokeSungFXKind, _ p: inout KaraokeScenePass) {
        switch kind {
        case .fortySeconds:
            let center = at(-half - 20, top - 8)
            p.draw(.block, main, at(0, 0), box(2 * half, 92), opacity: 0.72)
            for i in -3...3 { p.draw(.block, accent, at(0, Double(i) * 13), box(2 * half, 0.8), opacity: 0.38, layer: 1) }
            p.draw(SungShape.dial, accent, center, box(46, 46))
            let ticks = min(40, max(1, end / 1_000))
            let turns = (0..<ticks).map { i in Key(i * 1_000..<i * 1_000 + 50, angle: -6 * Double(i + 1)) }
            p.draw(.block, light, center, box(2, 19), keys: turns, anchor: 2)
            for (i, b) in beats.enumerated() {
                let t = b.time.lowerBound, pen = at(x(b), i.isMultiple(of: 2) ? -32 : 19)
                p.draw(SungShape.scrawl, accent, pen, box(2, 11), during: untilEnd(t), angle: -6,
                       keys: [Key(t..<t + 190, stretch: .by(15, 1))], anchor: 4, layer: 1)
            }
        case .countingDownBySeven:
            let center = at(0, top - 21)
            p.draw(.block, light, center, box(130, 52), opacity: 0.73)
            for (i, b) in beats.enumerated() {
                let value = 1000 - i * 7, digits = String(value).count, t = b.time.lowerBound
                let stop = i + 1 < beats.count ? beats[i + 1].time.lowerBound : end
                guard t < stop else { continue }
                let art = SungShape.number(value, digits: digits), size = box(Double(digits) * 27, 43)
                p.draw(art, accent, at(2, top - 19), size, during: t..<stop, blur: 2 * stage.size, layer: 1)
                p.draw(art, main, center, size, during: t..<stop, keys: [Key(t..<t + 40, opacity: 0.17), Key(t + 40..<t + 90, opacity: 1)], fade: (0, 0))
            }
        case .redSpiderLilies:
            p.draw(.disc, accent, at(0, bottom), box(2 * half, 18), opacity: 0.38, blur: stage.size * 5)
            let held = beats.filter(\.isHeld)
            for (i, b) in (held.isEmpty ? beats : held).enumerated() {
                let t = b.time.lowerBound, pos = x(b), y = top - 18, time = untilEnd(t)
                p.draw(SungShape.wisp, accent, at(pos, bottom), box(13, bottom - y), during: time, anchor: 2)
                for j in 0..<3 {
                    let a = Double(j) * 37 + Double(i) * 23, turn = j == 0 ? 36.0 : -26.0
                    p.draw(SungShape.lily, j == 1 ? light : main, at(pos, y), box(9, 8), during: time, angle: a,
                           keys: [Key(t..<t + (b.isHeld ? 620 : 360), zoom: 4.8, angle: a + turn)], layer: j)
                }
            }
        case .grayCrowd:
            let count = p.count(16, atLeast: 4)
            for i in 0..<count {
                let pos = across(i, count), y = stage.this("head", i, top...4), drift = i.isMultiple(of: 2) ? -22.0 : 19.0
                p.draw(SungShape.figure, [main, accent, light][variant(i, 3)], at(pos, y), box(38, 71),
                       to: at(pos + drift, y + 4), opacity: 0.77, layer: i % 3)
            }
        case .hummingWires:
            for side in [-1.0, 1] {
                p.draw(SungShape.pole, main, at(half * side, top), box(39, 108), angle: -side * 5)
            }
            for i in 0..<3 {
                let y = top - 40 + Double(i) * 8
                p.draw(SungShape.thread(200, 13, half: 0.6), main, at(0, y), box(half * 2, 16), angle: -1,
                       keys: [Key(0..<end / 20 * 10, stretch: .by(1, 1.34), angle: 1), Key(end / 20 * 10..<end, stretch: .by(1, 1), angle: -1)])
            }
            for i in 0..<p.count(28, atLeast: 5) {
                let x = stage.this("fleck", i, -half...half), y = stage.this("shade", i, top...bottom)
                p.draw(SungShape.rocks[variant(i, SungShape.rocks.count)], accent, at(x, y), box(4, 3), to: at(x + 18, y + 14),
                       keys: [Key(0..<end, opacity: 0.1, angle: 140)], layer: 1)
            }
        case .deepWaterSilence:
            p.draw(.block, main, at(0, 0), box(2 * half + 56, 115), opacity: 0.56, blur: 8 * stage.size)
            for i in 0..<3 {
                let y = top + Double(i) * 24
                p.draw(SungShape.wave(turns: 2.5, wide: 300, high: 18, half: 4), accent, at(-23, y), box(half * 2.4, 26),
                       to: at(23, y + 9), opacity: 0.62, blur: stage.size * 3)
            }
            let count = p.count(20, atLeast: 5)
            for i in 0..<count {
                let x = across(i, count), t = i * end / (count * 10) * 10, d = stage.this("air", i, 4...14)
                p.draw(SungShape.bubble, light, at(x, bottom + 30), box(d, d), during: t..<t + 1_460,
                       to: at(x + 14, top - 56), opacity: 0.8, keys: [Key(t..<t + 1_460, zoom: 1.32)], layer: 1)
            }
        case .stoneOnTheBoard:
            let step = 24.0, count = max(2, min(24, Int(half / step))), y = top - 24
            for i in -count...count { p.draw(.block, accent, at(Double(i) * step, y + 24), box(1, 96), opacity: 0.67) }
            for i in -1...3 { p.draw(.block, accent, at(0, y + Double(i) * step), box(Double(count) * 2 * step, 1), opacity: 0.67) }
            let t = max(140, climax), center = at(0, y)
            p.draw(.disc, main, at(0, y - 55), box(25, 24), during: t - 140..<t, to: center, fade: (20, 0))
            p.draw(.disc, main, center, box(25, 24), during: untilEnd(t), fade: (0, 90))
            p.draw(.disc, light, at(-4, y - 5), box(9, 4), during: untilEnd(t), blur: stage.size, angle: 25, layer: 1)
            for i in 0..<4 {
                let d = KaraokeSungFXKind.direction(Double(i) * 90), distance = i.isMultiple(of: 2) ? Double(count) * step : (i == 1 ? 72 : 24)
                p.draw(.tail, light, center, box(32, 3), during: t..<t + 480, to: at(d.x * distance, y + d.y * distance),
                       blur: stage.size, angle: -Double(i) * 90, layer: 1)
            }
        default: break
        }
    }
}

// Original CC0 stage props. All counters, terminal marks and notebook strokes are paths.
extension SungShape {
    static let percent = art([Icon.bar(-35, 75, 35, -75, 6)] + moved(Icon.ring(17, 5), x: -32, y: -44) + moved(Icon.ring(17, 5), x: 32, y: 44))
    static let sentinel = art([poly([(-85, 100), (-60, -10), (-93, -45), (-29, -33), (-34, -90), (0, -67), (34, -90), (29, -33), (93, -45), (60, -10), (85, 100)])])
    static let check = art([poly([(-85, 2), (-64, -18), (-26, 18), (67, -73), (89, -52), (-25, 62)])])
    static let deny = art([Icon.bar(-70, -70, 70, 70, 14), Icon.bar(-70, 70, 70, -70, 14)])
    static let musket = art([poly([(-99, -7), (89, -7), (89, 1), (-42, 4), (-95, 22)]), box(90, -3, 7, 13), box(-51, -11, 6, 18)] + moved(Icon.ring(10, 3), x: -36, y: 4))
    static let stitch = art((0..<12).map { i in box(Double(i) * 17, i.isMultiple(of: 2) ? 0 : 5, 11, 3) }, side: 300)
    static let checker = art((0..<6).flatMap { row in
        (0...row).filter { ($0 + row).isMultiple(of: 2) }.map { box(Double($0) * 28, Double(row) * 28, 28, 28) }
    }, side: 400)
    static let dial = art(Icon.ring(94, 6) + (0..<12).flatMap { moved([box(0, -77, 6, 17)], turn: Double($0) * 30) } + [Icon.disc(0, 0, 9)])
    static let scrawl = art([stroke([(-95, 24, 3), (-45, -36, 3), (-71, 30, 3), (0, -18, 3), (-10, 27, 3), (39, -21, 3), (23, 14, 3), (93, -8, 1)])])
    static let lily = art((0..<6).flatMap { i in
        moved([stroke([(0, 0, 4), (-23, -46, 7), (6, -74, 4), (18, -53, 0.8)]),
               stroke([(0, 0, 2), (14, -43, 1.5), (43, -89, 1)]), Icon.disc(43, -89, 4)], turn: Double(i) * 60)
    }, side: 400)
    static let figure = art([Icon.oval(0, -61, 31, 38, 0), box(0, -21, 29, 38), soft([(-53, 80), (-47, 1), (0, -20), (47, 1), (53, 80)])])
    static let pole = art([box(0, 0, 10, 198), box(0, -67, 80, 6), box(0, -48, 72, 6), box(-31, -76, 6, 21), box(31, -76, 6, 21)])
}
