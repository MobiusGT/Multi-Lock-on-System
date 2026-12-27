import CoreGraphics
import Foundation

/// A syllable can be shorter than a part of its effect. That part then has no time and is not drawn, where the range of Swift would stop the app.
private func ..< (start: Int, end: Int) -> Range<Int> { Range(uncheckedBounds: (start, max(start, end))) }

// MARK: - 20j Battle, Mecha & Cyber, Magical & Shoujo: E1–E30

extension KaraokeSungFXKind {
    typealias Stage = KaraokeSungStage
    typealias Pass = KaraokeSungPass
    typealias Key = KaraokeSungPass.Key

    /// The shapes around one syllable. A line-wide effect has none.
    func drawSyllable(_ s: KaraokeSungStage, _ inks: [String], _ p: inout KaraokeSungPass) {
        switch family {
        case .battle: battle(s, inks[0], inks[1], inks[2], &p)
        case .mecha: mecha(s, inks[0], inks[1], inks[2], &p)
        case .magical: magical(s, inks[0], inks[1], inks[2], &p)
        case .comedy: comedy(s, inks[0], inks[1], inks[2], &p)
        case .horror, .oldJapan: horrorAndOldJapan(s, inks[0], inks[1], inks[2], &p)
        case .stage: everyday(s, inks[0], inks[1], inks[2], &p)
        case .shonenAction: shonen(s, inks[0], inks[1], inks[2], &p)
        case .mechaSciFi, .magicFantasy: mechaMagic(s, inks[0], inks[1], inks[2], &p)
        case .moodDrama: moodDrama(s, inks[0], inks[1], inks[2], &p)
        }
    }

    static func direction(_ degrees: Double) -> (x: Double, y: Double) { (cos(degrees * .pi / 180), sin(degrees * .pi / 180)) }

    // MARK: Battle

    private func battle(_ s: Stage, _ main: String, _ accent: String, _ light: String, _ p: inout Pass) {
        let length = s.length, half = s.half, high = s.high
        switch self {
        case .fistBarrage:
            let step = max(40, min(100, length / 50 * 10))
            for place in 0..<s.count(5) {
                let angle = [18.0, 164, -32, 212, 76, -88][place % 6] + s.some("angle", place, -9...9), way = Self.direction(angle), hit = place * step
                let near = (x: way.x * (half + 7), y: way.y * (high + 5)), far = (x: way.x * (half + 46), y: way.y * (high + 36)), isFromRight = way.x > 0
                p.draw(SungShape.fist, main, hit - 70..<hit + 140, far.x, far.y, 21, to: near, way: hit - 70..<hit, opacity: 0.88, angle: isFromRight ? -angle : angle + 180,
                       fade: (20, 90), edge: ("#3A1C0C", 0.8), above: true, isMirrored: isFromRight)
                p.draw(SungShape.burst, accent, hit..<hit + 190, near.x, near.y, 10, opacity: 0.95, angle: angle, keys: [Key(hit..<hit + 70, zoom: 2.4), Key(hit + 70..<hit + 190, opacity: 0.1)], fade: (0, 60), above: true)
            }
            p.draw(SungShape.softBurst, light, 0..<min(420, length + 80), 0, 0, 2 * half + 30, 46, opacity: 0.4, blur: 2, keys: [Key(0..<120, zoom: 1.2), Key(120..<240, zoom: 0.95), Key(240..<360, zoom: 1.15)])
        case .weightlessRubble:
            p.draw(.disc, light, -60..<length + 60, 0, -high - 3, 2 * half + 24, 9, opacity: 0.38, blur: 4, fade: (90, 120))
            let count = s.count(5)
            for place in 0..<count {
                let isSlab = place % 3 == 1, art = isSlab ? SungShape.slab : s.pick(SungShape.rocks, place), wide = isSlab ? s.some("slab", place, 13...18) : s.some("size", place, 6...11)
                let x = s.across(place, of: count) * (half + 13) + s.some("x", place, -4...4), low = -high - s.some("low", place, 2...8), top = low + s.some("rise", place, 26...62), turn = s.some("turn", place, -50...50)
                let hex = place.isMultiple(of: 2) ? main : accent, edge = (hex: "#2B2420", width: 0.6), before = -60 + place * 25 // grid: ok a line of a drawing, in pixels of a 720p video
                p.loose.draw(art, hex, before..<length, x, low, wide, to: (x + turn / 14, top), angle: turn / 3, keys: [Key(before..<length, angle: turn)], fade: (110, 0), edge: edge, above: place % 2 == 1)
                // It hangs in the air for the whole syllable, and falls at once.
                p.loose.draw(art, hex, length..<length + 190, x + turn / 14, top, wide, to: (x + turn / 14, low - 4), angle: turn, keys: [Key(length..<length + 190, angle: turn * 1.5)], fade: (0, 50), edge: edge, above: place % 2 == 1)
            }
        case .craterPress:
            let wide = 2 * half + 48, y = -high - 5
            p.draw(SungShape.groundCracks, main, 10..<s.rest, 0, y, wide, 21, keys: [Key(10..<90, zoom: 1.1), Key(90..<160, zoom: 1)], fade: (0, 220), edge: ("#0E0A08", 0.5))
            p.draw(SungShape.groundCracks, light, 10..<s.rest, 0, y, wide * 0.94, 18, opacity: 0.95, blur: 1.2, keys: [Key(120..<620, opacity: 0.22)], fade: (0, 220))
            p.draw(.halo, accent, 0..<360, 0, y, 2 * half, 9, opacity: 0.9, keys: [Key(0..<360, opacity: 0.1, zoom: 2.4)])
            for side in [-1.0, 1] { p.loose.draw(s.pick(SungShape.puffs, side > 0 ? 1 : 0), accent, 20..<520, side * half * 0.6, y, 15, to: (side * (half + 24), y + 4), opacity: 0.7, blur: 0.8,
                keys: [Key(20..<520, zoom: 1.7, angle: side * 70)], fade: (20, 260)) }
            for place in 0..<s.count(4) {
                let side = s.across(place, of: 4), top = s.some("top", place, 10...24)
                p.loose.draw(s.pick(SungShape.rocks, place), accent, 0..<340, side * half * 0.7, y + 2, s.some("chip", place, 4...7), to: (side * (half + 14), y + top),
                    keys: [Key(0..<340, angle: side * 220)], fade: (0, 130), edge: ("#2B2420", 0.5), above: true)
            }
        case .delayedCut:
            let cut = min(240, length * 2 / 50 * 10), glint = max(100, cut)
            p.draw(SungShape.slash, light, cut - 20..<cut + 190, 0, 0, 2 * half + 70, 8, angle: 12,
                keys: [Key(cut - 20..<cut + 40, stretch: .by(1.06, 1.6)), Key(cut + 40..<cut + 190, opacity: 0.2, stretch: .by(1.15, 0.2))], fade: (0, 60), above: true)
            p.loose.draw(SungShape.sparkle, light, 0..<glint, -half - 6, -high * 0.5, 16, angle: 0, keys: [Key(0..<glint / 2, zoom: 1.7, angle: 40), Key(glint / 2..<glint, zoom: 0.2, angle: 70)], fade: (0, 40), above: true)
            p.draw(.block, accent, 0..<glint, -half - 14, -high * 0.5, 20, 1.3, opacity: 0.9, blur: 0.5, keys: [Key(0..<glint, stretch: .by(0.2, 1))], fade: (0, 40), above: true)
            p.draw(SungShape.slash, accent, cut - 20..<cut + 260, 0, 0, 2 * half + 84, 15, opacity: 0.8, blur: 4, angle: 12, fade: (0, 180))
            for place in 0..<s.count(3) {
                let along = s.across(place, of: 3), way = place.isMultiple(of: 2) ? 1.0 : -1
                p.loose.draw(SungShape.sparkle, light, cut..<cut + 260, along * half * 0.7, along * 5, 6, to: (along * half + 6 * way, along * 5 + 17 * way), keys: [Key(cut..<cut + 260, zoom: 0.2, angle: 90)], above: true)
            }
            // The click of the sheath once it is closed.
            if cut + 200 < length { p.loose.draw(SungShape.sparkle, light, cut + 160..<cut + 340, half + 5, high * 0.5, 13,
                keys: [Key(cut + 160..<cut + 230, zoom: 1.5, angle: 45), Key(cut + 230..<cut + 340, zoom: 0.2)], fade: (0, 30), above: true) }
        case .bladeLock:
            let long = 88 + half * 0.5, time = -60..<length + 120, step = 90, beats = min(6, max(2, length / step))
            for (place, angle) in [34.0, 146].enumerated() {
                let grind = (0..<beats).map { Key($0 * step..<($0 + 1) * step, angle: angle + ($0.isMultiple(of: 2) ? 3.5 : -2.5) * (place == 0 ? 1 : -1)) }, from = (x: place == 0 ? -34.0 : 34, y: -6.0)
                p.draw(SungShape.blade, place == 0 ? main : accent, time, from.x, from.y, long, 13, to: (0, 5), way: -60..<30, opacity: 0.8, blur: 2.6, angle: angle, keys: grind, fade: (30, 120))
                p.draw(SungShape.bladeLight, light, time, from.x, from.y, long * 0.94, 4, to: (0, 5), way: -60..<30, blur: 0.4, angle: angle, keys: grind, fade: (30, 120))
            }
            p.loose.draw(SungShape.sparkle, light, 0..<length + 60, 0, 6, 26, opacity: 0.95, keys: (0..<beats).map { Key($0 * step..<($0 + 1) * step, zoom: $0.isMultiple(of: 2) ? 1.35 : 0.8, angle: Double($0) * 30) })
            for place in 0..<s.count(6) {
                let angle = 40.0 + s.some("spark", place, -32...132), way = Self.direction(angle), from = 20 + place * max(30, length / 8)
                p.loose.draw(.tail, place.isMultiple(of: 2) ? light : accent, from..<from + 230, way.x * 8, 6 + way.y * 6, 10, 1.8, to: (way.x * 42, 6 + way.y * 34), angle: angle, keys: [Key(from..<from + 230, zoom: 0.4)], above: true)
            }
        case .pressureLean:
            p.draw(.halo, main, 0..<320, 0, 0, 2 * half, 34, opacity: 0.75, blur: 0.6, keys: [Key(0..<320, opacity: 0.05, zoom: 1.9)])
            for wave in 0..<max(1, s.count(2)) {
                for side in [-1.0, 1] {
                    let from = wave * 150
                    p.draw(SungShape.gust, wave == 0 ? main : accent, from..<from + 360, side * (half + 4), 0, 10, 2 * high + 8, to: (side * (half + 30), 0), opacity: 0.85, blur: 0.5,
                        keys: [Key(from..<from + 360, zoom: 1.35)], fade: (30, 200), isMirrored: side < 0)
                }
            }
            for side in [-1.0, 1] { p.draw(SungShape.rush, light, 0..<300, side * half * 0.8, -high - 3, 26, 3, to: (side * (half + 34), -high - 3), opacity: 0.9, fade: (10, 160), isMirrored: side < 0) }
        case .droppedWeights:
            for (place, side) in [-1.0, 1].enumerated() {
                let x = side * half * 0.72, y = -high - 5, fall = 20 + place * 40, edge = (hex: "#20262E", width: 0.8) // grid: ok a line of a drawing, in pixels of a 720p video
                p.draw(SungShape.plate, main, fall..<fall + 170, x, y, 18, to: (x + side * 4, y - 34), angle: 0, keys: [Key(fall..<fall + 170, angle: side * -16)], fade: (0, 0), edge: edge)
                p.draw(SungShape.plate, main, -200..<fall, x, y, 18, fade: (70, 0), edge: edge)
                p.loose.draw(s.pick(SungShape.puffs, place), accent, fall + 160..<fall + 560, x + side * 4, y - 40, 10, to: (x + side * 16, y - 36), opacity: 0.8,
                    keys: [Key(fall + 160..<fall + 560, opacity: 0.1, zoom: 2.4, angle: side * -50)], fade: (0, 160))
                p.draw(.halo, light, fall + 160..<fall + 420, x + side * 4, y - 43, 12, 4, opacity: 0.9, keys: [Key(fall + 160..<fall + 420, opacity: 0.05, zoom: 2.8)], fade: (0, 80))
                p.draw(SungShape.rush, light, fall..<fall + 240, x, -high, 22, 2.4, to: (x, high + 14), opacity: 0.8, angle: 90, fade: (20, 130))
            }
        case .flashStep:
            // A sweep stays whole, so the step is over when the syllable starts.
            let from = s.sweeps ? -170 : 0, side = s.index.isMultiple(of: 2) ? -1.0 : 1
            for place in 0..<max(2, s.count(4)) {
                let y = high * [0.6, -0.55, 0.05, -0.95][place % 4], late = from + 80 + place * 12
                p.draw(SungShape.rush, place % 2 == 0 ? main : light, late..<late + 170, side * (half + 40), y, 46, 3.4, to: (side * 4, y), opacity: 0.9, blur: 0.5,
                    keys: [Key(late..<late + 170, stretch: .by(0.3, 0.8))], fade: (10, 90), isMirrored: side > 0)
            }
            p.loose.draw(s.pick(SungShape.puffs), main, from..<from + 380, -side * 6, -high - 1, 13, to: (-side * (half + 16), -high + 3), opacity: 0.6, blur: 0.8, keys: [Key(from..<from + 380, opacity: 0.05, zoom: 2)], fade: (0, 200))
            p.draw(.halo, accent, from..<from + 260, 0, 0, half * 1.2, 24, opacity: 0.8, keys: [Key(from..<from + 260, opacity: 0.05, zoom: 2)], fade: (0, 80))
            p.loose.draw(SungShape.sparkle, light, from + 140..<from + 340, side * -half * 0.8, high * 0.8, 9,
                keys: [Key(from + 140..<from + 220, zoom: 1.8, angle: 45), Key(from + 220..<from + 340, zoom: 0.2, angle: 80)], fade: (0, 40), above: true)
        case .powerReading:
            let lock = min(420, max(120, length * 3 / 50 * 10)), end = length + 200, steps = max(3, s.count(5)), step = max(40, lock / steps / 10 * 10), wide = 2 * half + 32, x = half + 22, y = high + 14
            p.draw(SungShape.scanner, main, -80..<end, 0, 0, wide, 2 * high + 16, opacity: 0.95, keys: [Key(-80..<60, zoom: 0.72), Key(lock..<lock + 30, hex: accent, zoom: 0.8), Key(lock + 30..<lock + 100, zoom: 0.72)], fade: (40, 120))
            p.draw(.block, "#06140C", -40..<end, x, y, 38, 15, opacity: 0.62, fade: (40, 120), above: true, isUpright: true)
            let most = s.some("reading", 0, 5_200...9_800)
            for number in 0..<steps {
                let share = pow(Double(number + 1) / Double(steps), 1.7), isLast = number == steps - 1
                p.draw(SungShape.number(Int(most * share), digits: 4), isLast ? accent : main, number * step..<(isLast ? end : (number + 1) * step), x, y + 1, 32, 10.5, fade: (0, isLast ? 120 : 0), above: true, isUpright: true)
            }
            p.trace(light, (x - 17, y - 9), (x + 17, y - 9), 1.4, 0..<end, grows: max(60, lock), above: true)
            p.draw(SungShape.rush, main, 0..<lock + 60, half + 6, -high, 14, 5, to: (half + 6, high), opacity: 0.9, angle: 90, fade: (20, 60), above: true)
        case .bandageUnwrap:
            for place in 0..<4 {
                let y = high * [0.74, -0.28, 0.24, -0.78][place], side = place.isMultiple(of: 2) ? 1.0 : -1, off = place * 45, lean = s.some("lean", place, -7...7),
                    art = SungShape.bandages[place % 3], edge = (hex: accent, width: 0.7) // grid: ok a line of a drawing, in pixels of a 720p video
                p.draw(art, main, off..<off + 440, 0, y, 2 * half + 16, 9.5, to: (side * (half + 26), y + s.some("fly", place, 8...26)), opacity: 0.96, angle: lean, keys: [
                    Key(off..<off + 160, stretch: .by(0.82, 1.2), angle: lean + side * 34), Key(off + 160..<off + 440, stretch: .by(0.5, 0.8), angle: lean + side * 120),
                ], fade: (0, 200), edge: edge, above: true)
                p.draw(art, main, -280 + place * 30..<off, 0, y, 2 * half + 16, 9.5, opacity: 0.96, angle: lean, fade: (90, 0), edge: edge, above: true)
            }
            p.draw(.disc, light, 60..<360, 0, 0, 2 * half + 18, 36, opacity: 0.6, blur: 6, keys: [Key(60..<360, opacity: 0.05, zoom: 1.5)])
            for place in 0..<s.count(3) {
                let side = s.across(place, of: 3)
                p.draw(SungShape.bandages[place % 3], accent, 90 + place * 50..<620 + place * 40, side * half * 0.6, high * 0.5, 9, 4, to: (side * (half + 18), -high - 12),
                    keys: [Key(90..<360, angle: 140), Key(360..<640, angle: 20)], fade: (30, 200), above: true)
            }
        default: break
        }
    }

    // MARK: Mecha & Cyber

    private func mecha(_ s: Stage, _ main: String, _ accent: String, _ light: String, _ p: inout Pass) {
        let length = s.length, half = s.half, high = s.high
        switch self {
        case .overheatVent:
            p.draw(.disc, main, -40..<length + 160, 0, 0, 2 * half + 34, 44, opacity: 0.6, blur: 8, keys: [Key(0..<80, opacity: 0.8, zoom: 1.12), Key(80..<max(120, length), opacity: 0.35, zoom: 1)], fade: (40, 160))
            for place in 0..<s.count(3) {
                let y = -high - 4 - Double(place) * 5
                p.draw(SungShape.louver, light, -40..<length + 160, 0, y, 1.7 * half, 4, keys: [Key(-40..<0, stretch: .by(1, 0.25)), Key(0..<70, hex: main, stretch: .by(1, 1.1))], fade: (20, 120), edge: ("#39414C", 0.6))
            }
            for jet in 0..<3 {
                for side in [-1.0, 1] {
                    let from = 40 + jet * 100
                    p.loose.draw(s.pick(SungShape.steam, jet), accent, from..<from + 430, side * (half + 8), -2, 15, to: (side * (half + 42 + Double(jet) * 5), 5 + Double(jet) * 5), opacity: 0.85,
                        blur: 1.2, keys: [Key(from..<from + 430, opacity: 0.15, zoom: 2)], fade: (10, 180), isMirrored: side < 0)
                }
            }
            for side in [-1.0, 1] { p.draw(SungShape.rush, light, 20..<260, side * (half + 10), -2, 30, 4, to: (side * (half + 32), 0), opacity: 0.95, blur: 0.6, fade: (0, 140), isMirrored: side < 0) }
        case .armorUp:
            let time = -60..<length + 160, way = -60..<60, edge = (hex: accent, width: 0.9), wide = 2 * half + 28 // grid: ok a line of a drawing, in pixels of a 720p video
            p.draw(SungShape.armorTop, main, time, 0, high + 36, wide, 12, to: (0, high + 6), way: way, fade: (30, 120), edge: edge)
            p.draw(SungShape.armorTop, main, time, 0, -high - 36, wide, 12, to: (0, -high - 6), way: way, angle: 180, fade: (30, 120), edge: edge)
            for side in [-1.0, 1] { p.draw(SungShape.armorSide, main, time, side * (half + 40), 0, 7, 2 * high + 6, to: (side * (half + 9), 0), way: -30..<90, fade: (30, 120), edge: edge, isMirrored: side < 0) }
            for side in [-1.0, 1] { p.draw(.block, light, 70..<length + 120, 0, side * (high + 9), wide * 0.62, 1.1, opacity: 0.9, fade: (30, 120)) }
            // The metal shines once from one side to the other.
            p.loose.draw(SungShape.sparkle, light, 90..<420, -half - 12, high + 8, 15, to: (half + 12, high + 8), keys: [Key(90..<420, angle: 90)], fade: (20, 90), above: true)
            for place in 0..<s.count(4) {
                let x = place % 2 == 0 ? -1.0 : 1, y = place < 2 ? 1.0 : -1
                p.loose.draw(.tail, light, 60..<240, x * (half + 10), y * (high + 6), 9, 1.6, to: (x * (half + 26), y * (high + 18)), angle: atan2(y * 12, x * 16) * 180 / .pi, fade: (0, 110), above: true)
            }
        case .cablePurge:
            let ends: [(x: Double, y: Double, angle: Double, right: Bool)] = [(-half - 3, -high * 0.4, -12, false), (half + 3, -high * 0.5, 10, true), (half * 0.5, high, 62, true)]
            for (place, end) in ends.enumerated() {
                let off = place * 60, way = Self.direction(end.right ? end.angle : 180 + end.angle), middle = (x: end.x + way.x * 20, y: end.y + way.y * 18 - 2),
                    edge = (hex: "#14181E", width: 0.7), art = SungShape.cable // grid: ok a line of a drawing, in pixels of a 720p video
                let swing = end.right ? -58.0 : 58, turn = end.right ? -end.angle : end.angle
                p.draw(art, main, off..<off + 470, middle.x, middle.y, 42, to: (middle.x + (end.right ? 14 : -14), middle.y - 28), angle: turn,
                    keys: [Key(off..<off + 200, angle: turn + (end.right ? -swing : swing) * 0.7), Key(off + 200..<off + 470, angle: turn + (end.right ? -swing : swing))],
                       fade: (0, 200), edge: edge, isMirrored: end.right)
                p.draw(art, main, -240..<off, middle.x, middle.y, 42, angle: turn, fade: (80, 0), edge: edge, isMirrored: end.right)
                p.loose.draw(SungShape.sparkle, accent, off..<off + 170, end.x, end.y, 15, keys: [Key(off..<off + 60, zoom: 1.6, angle: 45), Key(off + 60..<off + 170, zoom: 0.2, angle: 90)], fade: (0, 40), above: true)
                p.loose.draw(.tail, light, off..<off + 210, end.x, end.y, 9, 1.6, to: (end.x + way.x * 20, end.y + 14), angle: end.right ? 40 : 140, fade: (0, 110), above: true)
            }
        case .phaseSync:
            let wide = 2 * half + 56, lock = min(460, max(100, length / 20 * 10)), end = length + 200, turns = max(2, (wide / 30).rounded())
            let wave = SungShape.wave(turns: turns, wide: wide, high: 34, half: 1.4), away = wide / turns / 2
            p.draw(wave, main, -100..<lock, -away * 1.5, 0, wide, 35, to: (0, 0), opacity: 0.85, blur: 0.4, fade: (80, 0))
            p.draw(wave, accent, -100..<lock, away * 1.5, 0, wide, 35, to: (0, 0), opacity: 0.85, blur: 0.4, fade: (80, 0))
            p.draw(wave, light, lock..<end, 0, 0, wide, 35, keys: [Key(lock..<lock + 60, stretch: .by(1, 1.35)), Key(lock + 60..<lock + 180, stretch: .by(1, 1))], fade: (0, 150))
            p.draw(wave, main, lock..<end, 0, 0, wide, 38, opacity: 0.8, blur: 3.4, fade: (0, 150))
            for side in [-1.0, 1] {
                p.draw(.block, accent, lock - 60..<end, side * (wide / 2 + 14), 0, 1.6, 2 * high, to: (side * (wide / 2 + 2), 0), way: lock - 60..<lock + 20, fade: (40, 120))
                p.loose.draw(SungShape.sparkle, light, lock..<lock + 200, side * wide / 2, 0, 9, keys: [Key(lock..<lock + 70, zoom: 1.8, angle: 45), Key(lock + 70..<lock + 200, zoom: 0.2)], fade: (0, 40))
            }
            p.draw(.halo, light, lock..<lock + 300, 0, 0, 2 * half, 30, opacity: 0.7, keys: [Key(lock..<lock + 300, opacity: 0.05, zoom: 1.7)], fade: (0, 80))
        case .blueprintTrace:
            let end = length + 160, x = half + 5, y = high + 3
            p.draw(.block, accent, -260..<end, 0, 0, 2 * x + 14, 2 * y + 10, opacity: 0.16, fade: (120, 140))
            p.trace(main, (-x - 9, y), (x + 9, y), 0.9, -260..<end, grows: 170)
            p.trace(main, (x + 9, -y), (-x - 9, -y), 0.9, -230..<end, grows: 170)
            p.trace(main, (-x, -y - 8), (-x, y + 8), 0.9, -200..<end, grows: 160)
            p.trace(main, (x, y + 8), (x, -y - 8), 0.9, -170..<end, grows: 160)
            p.draw(SungShape.dimension, light, -140..<end, 0, -y - 13, 2 * x, 8, keys: [Key(-140 ..< -130, stretch: .by(0.05, 1)), Key(-130..<20, stretch: .by(1, 1))], fade: (20, 120))
            p.trace(main, (-x, -y), (x, y), 0.6, -120..<end, grows: 200, opacity: 0.55)
            p.draw(.halo, main, -160..<end, 0, 0, 2 * y + 6, 2 * y + 6, opacity: 0.45, keys: [Key(-160 ..< -150, zoom: 0.3), Key(-150..<60, zoom: 1)], fade: (60, 140))
            for side in [-1.0, 1] { p.draw(SungShape.cross, light, -100..<end, side * x, side * y, 9, keys: [Key(-100..<60, angle: 90)], fade: (60, 120)) }
        case .wedgeDrones:
            let radius = min(46, max(half + 15, 28)), time = -80..<length + 180, sweep = 150 + 90 * Double(length + 260) / 700, middle = (x: 0.0, y: 0.0)
            for place in 0..<3 {
                let first = 30 + Double(place) * 120, on = 40 + place * 70, blink = max(80, (length - on) / 3 / 10 * 10)
                p.draw(SungShape.drone, main, time, radius, 0, 19, angle: first, keys: [Key(time, angle: first + sweep)], fade: (70, 120), edge: ("#1A212B", 0.7), pivot: middle, isMirrored: false)
                p.draw(.block, accent, on..<max(on + 90, length + 40), radius / 2 - 2, 0, radius - 11, 2, opacity: 0.95, blur: 0.8, angle: first + sweep * Double(on + 80) / Double(length + 260), keys: [
                    Key(on..<max(on + 90, length + 40), angle: first + sweep * Double(max(on + 90, length + 40) + 80) / Double(length + 260)),
                        Key(on + blink..<on + blink + 30, opacity: 0.2), Key(on + blink + 60..<on + blink + 90, opacity: 0.95),
                ], fade: (10, 60), pivot: middle)
            }
            for place in 0..<s.count(2) { p.loose.draw(SungShape.sparkle, light, 50 + place * 160..<230 + place * 160, 0, 0, 14, keys: [Key(50 + place * 160..<230 + place * 160, zoom: 2, angle: 60)], fade: (10, 100), above: true) }
            p.draw(.halo, accent, time, 0, 0, 2 * radius, 2 * radius, opacity: 0.3, fade: (100, 140))
            for place in 0..<s.count(3) {
                let first = 30 + Double(place) * 120
                p.draw(.disc, light, time, radius + 9, 0, 5, 3, opacity: 0.8, blur: 1.4, angle: first, keys: [Key(time, angle: first + sweep)], fade: (70, 120), pivot: middle)
            }
        case .cipherDecode:
            let read = min(180, max(20, length * 2 / 50 * 10)), steps = max(3, s.count(6)), step = max(30, (200 + read) / steps / 10 * 10), letters = max(1, min(5, Int((half / 9).rounded())))
            for place in 0..<steps {
                let first = s.engine.variantIndex(key: "sung.cipher", count: 8, syllable: s.index, particle: place), signs = (0..<letters).map { first + $0 * (3 + place % 2) + place * 5 }
                p.draw(SungShape.cipher(signs), place == steps - 1 ? light : main, -200 + place * step ..< -200 + (place + 1) * step, 0, 0, 2 * half * 0.92, 1.62 * high, fade: (0, 0), above: true)
            }
            p.draw(.block, accent, -200..<read + 40, 0, high + 2, 2 * half + 12, 1.8, to: (0, -high - 2), opacity: 0.85, blur: 0.8, fade: (20, 40), above: true)
            p.draw(.block, light, read..<read + 200, 0, 0, 2 * half + 8, 2 * high, opacity: 0.55, blur: 2, keys: [Key(read..<read + 200, opacity: 0.02, stretch: .by(1.2, 0.1))], fade: (0, 60))
            for side in [-1.0, 1] { p.draw(.bracket, accent, -200..<length + 120, side * (half + 6), side * (high + 3), 8, 8, angle: side < 0 ? 90 : -90, fade: (40, 120)) }
        case .wireframeTurntable:
            let radius = min(44, max(high + 13, half * 0.7 + 12)), time = -100..<length + 220, spin = 180 * max(1, Double(length + 320) / 1_100)
            for place in 0..<max(2, s.count(4)) {
                let first = Double(place) * 180 / Double(max(2, s.count(4)))
                p.draw(SungShape.wireframe, place.isMultiple(of: 2) ? main : accent, time, 0, 2, 1.48 * radius, 2 * radius, opacity: 0.95, tilt: .by(0, first), keys: [Key(time, tilt: .by(0, first + spin))], fade: (90, 150))
            }
            p.draw(SungShape.turntable, main, time, 0, -radius, 2 * radius, opacity: 0.7, keys: [Key(0..<100, hex: light), Key(100..<400, hex: main)], fade: (90, 150))
            p.draw(.disc, accent, time, 0, 2, 1.9 * radius, 1.9 * radius, opacity: 0.16, blur: 7, fade: (90, 150))
        default: break
        }
    }

    // MARK: Magical & Shoujo

    private func magical(_ s: Stage, _ main: String, _ accent: String, _ light: String, _ p: inout Pass) {
        let length = s.length, half = s.half, high = s.high
        switch self {
        case .transformationSilhouette:
            let over = min(640, max(120, length * 4 / 50 * 10)), step = over / 5, rainbow = ["#FF6F91", "#FFC75F", "#7CF2A4", "#5EC8FF", "#C79BFF"]
            p.draw(.disc, rainbow[0], -20..<over + 160, 0, 0, 2 * half + 40, 52, opacity: 0.75, blur: 8, keys: (1..<5).map { Key(($0 - 1) * step..<$0 * step, hex: rainbow[$0]) }, fade: (40, 180))
            p.draw(SungShape.lightBeam, light, 0..<over + 120, 0, 16, 2 * half + 20, 84, opacity: 0.4, blur: 3, keys: [Key(0..<over, stretch: .by(0.6, 1.2))], fade: (40, 180))
            for (place, side) in [-1.0, 1].enumerated() {
                let from = place * 90
                p.draw(SungShape.ribbonStrand, place == 0 ? main : accent, from..<from + 460, side * (half + 26), -high - 8, 50, 13, to: (-side * (half + 12), high + 10),
                    way: from..<from + 400, opacity: 0.9, angle: side * -20, keys: [Key(from..<from + 460, angle: side * 24)], fade: (40, 160), above: place == 1, isMirrored: side < 0)
            }
            for place in 0..<s.count(7) {
                let x = s.across(place, of: 7) * (half + 14), from = place * 50
                p.loose.draw(place % 3 == 0 ? SungShape.star : SungShape.sparkle, rainbow[place % 5], from..<from + 480, x, -high, s.some("star", place, 6...10),
                    to: (x + s.some("drift", place, -8...8), high + s.some("rise", place, 6...26)), keys: [Key(from..<from + 480, zoom: 0.3, angle: 160)], above: true)
            }
        case .bowTieUp:
            let tied = min(240, max(80, length * 2 / 50 * 10)), end = length + 280, y = high + 11
            p.draw(SungShape.bow, main, tied - 20..<end, 0, y, 36, 24,
                keys: [Key(tied - 20..<tied - 10, zoom: 0.2), Key(tied - 10..<tied + 90, zoom: 1.18), Key(tied + 90..<tied + 170, zoom: 1)], fade: (0, 180), edge: (accent, 0.9), above: true)
            p.draw(SungShape.knot, light, tied..<end, 0, y + 3, 6.5, 7.5, keys: [Key(tied..<tied + 80, zoom: 1.15), Key(tied + 80..<tied + 160, zoom: 1)], fade: (20, 180), edge: (accent, 0.7), above: true)
            for side in [-1.0, 1] {
                p.draw(SungShape.ribbonStrand, side < 0 ? main : accent, -80..<tied + 40, side * (half + 46), -high - 6, 56, 14, to: (side * 14, y), way: -80..<tied, angle: side * 28,
                    keys: [Key(-80..<tied, stretch: .by(0.6, 1), angle: side * -16)], fade: (50, 60), above: true, isMirrored: side > 0)
                // The ribbon goes around the word below its bow.
                p.trace(main, (side * (half + 7), high + 7), (side * (half + 7), -high - 4), 2.2, tied - 40..<end, grows: 110, fade: (10, 180))
            }
            p.trace(main, (-half - 7, -high - 4), (half + 7, -high - 4), 2.2, tied + 40..<end, grows: 120, fade: (10, 180))
            for place in 0..<s.count(3) { p.loose.draw(SungShape.sparkle, light, tied + place * 60..<tied + 320 + place * 60, [-19.0, 20, 3][place % 3], y + [9.0, 5, 15][place % 3], 7,
                keys: [Key(tied + place * 60..<tied + 160 + place * 60, zoom: 1.6, angle: 45), Key(tied + 160 + place * 60..<tied + 320 + place * 60, zoom: 0.2)], fade: (10, 60), above: true) }
        case .compactFlash:
            let radius = high + 11, time = -60..<length + 220, open = CGSize.by(0, 0), shut = CGSize.by(82, 0)
            p.draw(.disc, main, time, 0, -high - 6, 2 * radius, 13, fade: (60, 150), edge: ("#9A6A1E", 0.9))
            p.draw(.disc, accent, time, 0, -high - 5, 1.6 * radius, 8, fade: (60, 150))
            p.draw(SungShape.compactLid, main, time, 0, 5, 2 * radius, 2 * radius, tilt: shut, keys: [Key(-20..<150, tilt: open)], fade: (60, 150), edge: ("#9A6A1E", 0.9))
            p.draw(SungShape.mirror, "#DDF1FF", time, 0, 5, 1.6 * radius, 1.6 * radius, tilt: shut, keys: [Key(-20..<150, tilt: open)], fade: (60, 150))
            p.draw(SungShape.lightBeam, light, 120..<length + 200, 30, 32, 44, 104, opacity: 0.62, blur: 3, angle: -38, keys: [Key(120..<130, stretch: .by(0.2, 0.7)), Key(130..<260, stretch: .by(1, 1))], fade: (20, 160))
            p.draw(SungShape.heart, accent, time, 0, radius + 9, 9, fade: (60, 150), edge: ("#9A6A1E", 0.6))
            for place in 0..<s.count(4) {
                let from = 130 + place * 70, far = 20 + Double(place) * 13
                p.loose.draw(SungShape.sparkle, place.isMultiple(of: 2) ? light : accent, from..<from + 320, far * 0.7, far, 10, to: (far * 0.9, far + 9),
                    keys: [Key(from..<from + 150, zoom: 1.5, angle: 45), Key(from + 150..<from + 320, zoom: 0.2, angle: 90)], fade: (10, 80), above: true)
            }
        case .outlineRunner:
            let x = half + 8, y = high + 5, corners = [(x: -x, y: y), (x: x, y: y), (x: x, y: -y), (x: -x, y: -y)], total = max(240, min(1_400, length)), around = 4 * (x + y)
            var from = 0
            for side in 0..<4 {
                let one = corners[side], other = corners[(side + 1) % 4], long = side.isMultiple(of: 2) ? 2 * x : 2 * y, to = side == 3 ? total : from + Int(Double(total) * long / around / 10) * 10
                p.loose.draw(SungShape.sparkle, light, from..<to + 20, one.x, one.y, 17, to: other, way: from..<to, keys: [Key(from..<to, angle: 180)], fade: (side == 0 ? 20 : 0, side == 3 ? 60 : 0), above: true)
                p.trace(side.isMultiple(of: 2) ? main : accent, one, other, 1.7, from..<total + 260, grows: max(20, to - from), blur: 0.5, fade: (0, 200))
                from = to
            }
            p.draw(.block, main, total..<total + 220, 0, 0, 2 * x, 2 * y, opacity: 0.4, blur: 3, keys: [Key(total..<total + 220, opacity: 0.02, zoom: 1.18)], fade: (0, 60))
            for place in 0..<s.count(3) {
                let corner = corners[place + 1 < 4 ? place + 1 : 0]
                p.loose.draw(SungShape.sparkle, main, total * (place + 1) / 4..<total * (place + 1) / 4 + 260, corner.x, corner.y, 6, to: (corner.x * 1.25, corner.y * 1.6),
                    keys: [Key(total * (place + 1) / 4..<total * (place + 1) / 4 + 260, zoom: 0.2, angle: 120)], above: true)
            }
        case .laceFrill:
            let deep = 5.0, wide = 2 * half + 16, tall = 2 * high + 9, end = length + 280, grow = [Key(0..<10, zoom: 0.72), Key(10..<150, zoom: 1.05), Key(150..<230, zoom: 1)]
            p.draw(SungShape.lace(wide + 9, tall + 9, deep: deep * 1.15), accent, 0..<end, 0, 0, wide + 9 + 2.1 * deep, tall + 9 + 2.1 * deep, opacity: 0.55,
                keys: [Key(0..<10, zoom: 0.62), Key(30..<220, zoom: 1.05), Key(220..<300, zoom: 1)], fade: (20, 200))
            p.draw(SungShape.lace(wide, tall, deep: deep), main, 0..<end, 0, 0, wide + 1.84 * deep, tall + 1.84 * deep, keys: grow, fade: (20, 200), edge: (accent, 0.6))
            for place in 0..<4 {
                let x = place % 2 == 0 ? -1.0 : 1, y = place < 2 ? 1.0 : -1
                p.draw(.disc, light, 120 + place * 40..<end, x * wide / 2, y * tall / 2, 5, 5, keys: [Key(120 + place * 40..<200 + place * 40, zoom: 1.2)], fade: (30, 200), edge: (accent, 0.6))
            }
            p.draw(SungShape.bow, accent, 140..<end, 0, -tall / 2 - 3, 17, 11, keys: [Key(140..<220, zoom: 1.2), Key(220..<300, zoom: 1)], fade: (30, 200), edge: (main, 0.6))
            for place in 0..<s.count(2) { p.loose.draw(SungShape.sparkle, light, 160 + place * 120..<440 + place * 120, (place == 0 ? 1 : -1) * wide * 0.36, tall / 2 + 3, 9,
                keys: [Key(160 + place * 120..<440 + place * 120, zoom: 0.2, angle: 90)], above: true) }
        case .incantationRing:
            let radius = min(58, max(half, high) + 17), time = -60..<length + 240, spin = Double(length + 300) / 8, grow = Key(-60..<100, zoom: 1.12), rest = Key(100..<200, zoom: 1)
            p.draw(SungShape.runeRing, main, time, 0, 0, 1.8 * radius, opacity: 0.95, keys: [Key(time, angle: spin), grow, rest], fade: (90, 170))
            p.draw(SungShape.runeRingInner, accent, time, 0, 0, 1.3 * radius, opacity: 0.55, keys: [Key(time, angle: -spin * 1.3), grow, rest], fade: (90, 170))
            p.draw(SungShape.runeRing, main, time, 0, 0, 1.8 * radius, opacity: 0.6, blur: 4, keys: [Key(time, angle: spin), grow, rest], fade: (90, 170))
            p.draw(.disc, accent, time, 0, 0, 1.7 * radius, 1.7 * radius, opacity: 0.16, blur: 8, fade: (90, 170))
            for place in 0..<s.count(5) {
                let way = Self.direction(Double(place) * 72 + 20), from = place * 60
                p.loose.draw(SungShape.sparkle, light, from..<from + 360, way.x * radius * 0.9, way.y * radius * 0.9, 7, to: (way.x * radius * 1.15, way.y * radius * 1.15 + 6),
                    keys: [Key(from..<from + 160, zoom: 1.6, angle: 45), Key(from + 160..<from + 360, zoom: 0.2)], fade: (10, 80), above: true)
            }
        default: break
        }
    }
}
