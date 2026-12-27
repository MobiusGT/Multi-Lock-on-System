import CoreGraphics
import Foundation

/// A syllable can be shorter than a part of its effect. That part then has no time and is not drawn, where the range of Swift would stop the app.
private func ..< (start: Int, end: Int) -> Range<Int> { Range(uncheckedBounds: (start, max(start, end))) }

// MARK: - 20j Comedy, Horror, Old Japan, Stage & Everyday: E31–E60

extension KaraokeSungFXKind {
    // MARK: Comedy

    func comedy(_ s: Stage, _ main: String, _ accent: String, _ light: String, _ p: inout Pass) {
        let length = s.length, half = s.half, high = s.high
        switch self {
        case .sweatDrop:
            let end = length + 260, slide = max(160, length * 2 / 50 * 10)
            for (place, x, y, wide, from) in [(0, half + 4, high + 2, 15.0, 0), (1, -half - 5, high - 6, 9.5, 150)] {
                p.draw(SungShape.sweat, main, from..<end, x, y, wide, to: (x + 1, y - 13), way: from + slide..<end, opacity: 0.96, keys: [
                    Key(from..<from + 10, zoom: 0.25), Key(from + 10..<from + 110, zoom: 1.16), Key(from + 110..<from + 190, zoom: 1), Key(from + slide..<end, stretch: .by(0.92, 1.14)),
                ], fade: (0, 140), edge: (accent, 0.9), above: true, isUpright: true)
                p.draw(SungShape.gloss, light, from + 110..<end, x - (place == 0 ? 2.6 : 1.6), y - 2.4, wide * 0.2, to: (x + 1 - (place == 0 ? 2.6 : 1.6), y - 15.4), way: from + slide..<end,
                    opacity: 0.95, fade: (40, 140), above: true, isUpright: true)
            }
            for place in 0..<s.count(3) {
                let way = Self.direction(118 - Double(place) * 34)
                p.loose.draw(SungShape.sweat, main, 20 + place * 30..<340 + place * 30, way.x * (half + 2), high + 3, 5, to: (way.x * (half + 18), high + 8 + way.y * 15), opacity: 0.9,
                    angle: (90 - (118 - Double(place) * 34)) * -1, fade: (20, 140), edge: (accent, 0.5), above: true)
            }
        case .angerVeinPop:
            let end = length + 180, step = 180, beats = min(6, max(2, end / step)), x = half + 5, y = high + 4
            p.draw(SungShape.vein, main, 0..<end, x, y, 21, 21,
                keys: [Key(0..<10, zoom: 0.2), Key(10..<90, zoom: 1.3), Key(90..<step, zoom: 1)] + (1..<beats).flatMap { [Key($0 * step..<$0 * step + 60, zoom: 1.22), Key($0 * step + 60..<($0 + 1) * step, zoom: 0.98)] },
                   fade: (0, 90), edge: (accent, 1.5), above: true, isUpright: true)
            p.draw(.disc, main, 0..<end, 0, 0, 2 * half + 26, 44, opacity: 0.34, blur: 7, keys: (0..<beats).flatMap { [Key($0 * step..<$0 * step + 60, opacity: 0.5), Key($0 * step + 60..<($0 + 1) * step, opacity: 0.2)] }, fade: (40, 120))
            for place in 0..<s.count(3) {
                let side = place.isMultiple(of: 2) ? -1.0 : 1, from = 40 + place * 110
                p.loose.draw(s.pick(SungShape.puffs, place), light, from..<from + 380, side * half * 0.7, high + 4, 8, to: (side * (half + 12), high + 20), opacity: 0.85, blur: 0.6,
                    keys: [Key(from..<from + 380, opacity: 0.1, zoom: 2.1, angle: side * -40)], fade: (20, 160), above: true)
            }
        case .gloomLines:
            let end = length + 320, count = s.count(6, atLeast: 3), wide = 2 * half + 14, long = 2 * high + 20
            p.draw(.disc, accent, -20..<end, 0, -2, wide + 22, 2 * high + 26, opacity: 0.42, blur: 7, fade: (120, 200))
            p.draw(SungShape.gloomCloud, accent, 0..<end, 0, high + 14, wide + 12, 11, opacity: 0.9, blur: 1, keys: [Key(0..<160, stretch: .by(1.08, 1.15))], fade: (60, 200), above: true)
            for place in 0..<count {
                let x = s.across(place, of: count) * wide / 2, from = place * 30, tall = long * s.some("long", place, 0.66...1), top = high + 11
                p.draw(SungShape.shade, place.isMultiple(of: 3) ? light : main, from..<end, x, top - tall * 0.05, 2.6, tall * 0.1, to: (x, top - tall / 2), way: from..<from + 260,
                    opacity: 0.86, keys: [Key(from..<from + 260, stretch: .by(1, 10))], fade: (30, 220), above: place % 2 == 0)
            }
        case .googlyEyes:
            let end = length + 180, y = high + 7, wide = min(17, max(13, half * 0.9)), apart = wide * 0.52, look = s.after == nil ? -1.0 : 1, turn = max(90, min(260, length * 2 / 50 * 10)), blink = max(turn + 80, length * 7 / 100 * 10)
            let shut = CGSize.by(1.05, 0.08), open = CGSize.by(1, 1)
            for side in [-1.0, 1] {
                let blinks = [Key(blink..<blink + 50, stretch: shut), Key(blink + 70..<blink + 130, stretch: open)], size = side < 0 ? wide : wide * 0.88
                p.draw(.disc, main, 0..<end, side * apart, y, size, size, keys: [Key(0..<10, zoom: 0.2), Key(10..<80, zoom: 1.15), Key(80..<130, zoom: 1)] + blinks, fade: (0, 100), edge: (accent, 1), above: true, isUpright: true)
                p.draw(SungShape.pupil, accent, 50..<end, side * apart - look * size * 0.12, y - 2, size * 0.48, to: (side * apart + look * size * 0.22, y - 0.6), way: turn..<turn + 90,
                    keys: blinks, fade: (20, 100), above: true, isUpright: true)
            }
            for place in 0..<s.count(2) { p.loose.draw(SungShape.sparkle, light, 20..<260, (place == 0 ? -1 : 1) * (half + 8), y + 7, 7, keys: [Key(20..<120, zoom: 1.5, angle: 45), Key(120..<260, zoom: 0.2)], fade: (0, 60), above: true) }
        case .dizzyStars:
            let end = length + 160, around = max(300, min(700, length)), wide = half + 9, y = high + 7
            p.draw(SungShape.swirl, accent, 0..<end, 0, y + 3, 15, 12, opacity: 0.85, keys: [Key(0..<end, angle: -Double(end) * 0.7)], fade: (50, 110), above: true)
            for place in 0..<3 {
                for turn in 0..<(length >= 900 ? 2 : 1) {
                    let from = turn * around + place * around / 3, half = around / 2 / 10 * 10, size = 11.0
                    // In front of the head from one side to the other, and back behind it.
                    p.loose.draw(SungShape.star, main, from..<from + half, -wide, y, size, to: (wide, y),
                        keys: [Key(from..<from + half / 2, zoom: 1.25, angle: -90), Key(from + half / 2..<from + half, zoom: 1, angle: -180)], fade: (20, 20), edge: ("#7A4A00", 0.7), above: true)
                    p.loose.draw(SungShape.star, accent, from + half..<from + 2 * half, wide, y + 4, size * 0.8, to: (-wide, y + 4), opacity: 0.9, keys: [Key(from + half..<from + 2 * half, angle: 160)], fade: (20, 20), edge: ("#7A4A00", 0.6))
                }
            }
        case .escapingSoul:
            // Only the last syllable gives up its ghost.
            guard s.isLast else { return }
            let end = max(240, min(s.rest, length + 900)), top = high + 46, wide = 24.0
            let sway = [Key(0..<end / 4, angle: 9), Key(end / 4..<end * 2 / 4, angle: -8), Key(end * 2 / 4..<end * 3 / 4, angle: 7), Key(end * 3 / 4..<end, opacity: 0.35, angle: -6)]
            p.draw(SungShape.ghost, main, 0..<end, 2, high * 0.2, wide, to: (10, top), opacity: 0.92, keys: sway, fade: (90, min(300, end / 3)), edge: (accent, 0.8), above: true, isUpright: true)
            p.draw(SungShape.ghost, light, 0..<end, 2, high * 0.2, wide * 1.12, to: (10, top), opacity: 0.45, blur: 5, keys: sway, fade: (90, min(300, end / 3)), isUpright: true)
            for place in 0..<s.count(2) {
                let from = 60 + place * 130
                p.draw(SungShape.wisp, main, from..<end, -6 + Double(place) * 14, high * 0.4, 5, 20, to: (Double(place) * 14 - 4, high + 26), opacity: 0.6, blur: 1.4,
                    keys: [Key(from..<end, opacity: 0.05, stretch: .by(1.6, 1.2))], fade: (80, 120), above: true, isUpright: true)
            }
            p.draw(.halo, light, 0..<min(end, 420), 2, high * 0.3, 16, 8, opacity: 0.8, keys: [Key(0..<min(end, 420), opacity: 0.05, zoom: 2)], fade: (20, 100), above: true)
        case .dustCloudBrawl:
            let end = length + 200, step = 130, beats = min(7, max(2, end / step)), wide = 2 * half + 34, edge = (hex: accent, width: 0.9) // grid: ok a line of a drawing, in pixels of a 720p video
            func churn(_ place: Int) -> [Key] { (0..<beats).map { Key($0 * step..<($0 + 1) * step, zoom: ($0 + place).isMultiple(of: 2) ? 1.14 : 0.92, angle: Double($0 + 1) * (place.isMultiple(of: 2) ? 24 : -24)) } }
            p.draw(SungShape.puffs[0], main, -20..<end, 0, 0, wide, 48, opacity: 0.95, keys: (0..<beats).map { Key($0 * step..<($0 + 1) * step, zoom: $0.isMultiple(of: 2) ? 1.07 : 0.96) }, fade: (40, 160), edge: edge)
            for place in 0..<s.count(4, atLeast: 2) {
                let x = [-1.0, 1, -0.7, 0.8][place % 4] * (half + 12), y = [-0.8, -0.7, 0.95, 0.85][place % 4] * high
                p.draw(SungShape.puffs[(place + 1) % 3], main, place * 30..<end, x, y, 21, opacity: 0.97, keys: churn(place), fade: (40, 160), edge: edge, above: place < 2)
            }
            for place in 0..<s.count(2) {
                let angle = [38.0, 146][place % 2] + s.some("fist", place, -14...14), way = Self.direction(angle), isFromRight = way.x < 0, from = 60 + place * 150
                p.draw(SungShape.fist, "#FFD2A6", from..<from + 260, way.x * half * 0.7, way.y * high * 0.6, 15, to: (way.x * (half + 20), way.y * (high + 17)),
                    angle: isFromRight ? angle - 180 : angle, fade: (20, 100), edge: ("#5A3418", 0.8), above: true, isMirrored: isFromRight)
            }
            for place in 0..<s.count(3) {
                let way = Self.direction([70.0, 160, 14][place % 3]), from = place * 120
                p.loose.draw(SungShape.star, light, from..<from + 340, way.x * half, way.y * high, 9, to: (way.x * (half + 28), way.y * (high + 20)),
                    keys: [Key(from..<from + 340, zoom: 0.6, angle: 200)], fade: (10, 100), edge: ("#7A4A00", 0.6), above: true)
            }
        case .speechBubbles:
            let end = length + 160, art = s.isLoud ? s.pick(SungShape.spikyBubbles) : s.pick(SungShape.roundBubbles), wide = 2 * half + (s.isLoud ? 48 : 30), tall = 2 * high + (s.isLoud ? 42 : 27), middle = s.isLoud ? 0.0 : -5
            let pop = [Key(0..<10, zoom: 0.3), Key(10..<80, zoom: s.isLoud ? 1.2 : 1.08), Key(80..<150, zoom: 1)]
            p.draw(art, accent, 0..<end, 2, middle - 2.4, wide, tall, opacity: 0.4, keys: pop, fade: (0, 110), isUpright: true)
            p.draw(art, main, 0..<end, 0, middle, wide, tall, keys: pop, fade: (0, 110), edge: (accent, s.isLoud ? 1.5 : 1), isUpright: true)
            guard s.isLoud else { return }
            for place in 0..<s.count(4) {
                let angle = [26.0, 154, -28, 208][place % 4], way = Self.direction(angle)
                p.draw(SungShape.rush, light, 40..<300, way.x * (wide / 2), way.y * (tall / 2), 18, 4, to: (way.x * (wide / 2 + 14), way.y * (tall / 2 + 10)), angle: angle, fade: (10, 130), edge: (accent, 0.6), above: true)
            }
        case .sleepBubble:
            let full = 10 + 14 * min(1, Double(length) / 900), x = half + 2, y = high * 0.5, far = (x: x + full * 0.62, y: y + full * 0.62), grow = max(80, length)
            p.loose.draw(.disc, main, 0..<grow, x, y, full * 2, to: far, opacity: 0.34, keys: [Key(0..<10, zoom: 0.12), Key(10..<grow, zoom: 1)], fade: (30, 0), above: true)
            p.loose.draw(SungShape.bubble, light, 0..<grow, x, y, full * 2, to: far, opacity: 0.95, keys: [Key(0..<10, zoom: 0.12), Key(10..<grow, zoom: 1)], fade: (30, 0), above: true, isUpright: true)
            p.loose.draw(.halo, accent, grow..<grow + 170, far.x, far.y, full * 2, full * 2, opacity: 0.9, keys: [Key(grow..<grow + 170, opacity: 0.05, zoom: 1.35)], fade: (0, 50), above: true)
            for place in 0..<s.count(5, atLeast: 3) {
                let way = Self.direction(Double(place) * 72 + s.some("drop", place, -18...18))
                p.loose.draw(.disc, place.isMultiple(of: 2) ? main : light, grow..<grow + 240, far.x + way.x * full * 0.8, far.y + way.y * full * 0.8, 3.4, 3.4,
                    to: (far.x + way.x * full * 1.7, far.y + way.y * full * 1.5 - 5), opacity: 0.95, keys: [Key(grow..<grow + 240, zoom: 0.5)], fade: (0, 100), edge: (accent, 0.4), above: true)
            }
            for place in 0..<s.count(2) {
                let from = 40 + place * max(140, length / 3)
                p.draw(SungShape.snore, accent, from..<from + 520, -half - 2, high + 3, 6 + Double(place) * 2.4, to: (-half - 11 - Double(place) * 5, high + 21 + Double(place) * 5),
                    opacity: 0.95, angle: 12, keys: [Key(from..<from + 520, zoom: 1.3, angle: -10)], fade: (60, 200), edge: (light, 0.6), above: true, isUpright: true)
            }
        case .giantSoundLetters:
            let art = s.pick(SungShape.sounds), end = length + 240, wide = max(74, 2 * half + 44), tilt = (s.index.isMultiple(of: 2) ? 1 : -1) * s.some("tilt", 0, 7...13)
            let slam = [Key(0..<10, zoom: 2), Key(10..<90, zoom: 0.94), Key(90..<150, zoom: 1.04), Key(150..<200, zoom: 1)]
            p.draw(art, accent, 0..<end, 2.6, 1, wide, 60, opacity: 0.85, angle: tilt, keys: slam, fade: (0, 160), isUpright: true)
            p.draw(art, main, 0..<end, 0, 4, wide, 60, opacity: 0.96, angle: tilt, keys: slam, fade: (0, 160), edge: (light, 1.1), isUpright: true)
            for place in 0..<s.count(6, atLeast: 2) {
                let angle = Double(place) * 60 + 30 + s.some("line", place, -10...10), way = Self.direction(angle)
                p.draw(SungShape.rush, light, 70..<330, way.x * wide * 0.56, way.y * 36, 26, 4.4, to: (way.x * (wide * 0.56 + 16), way.y * 48), opacity: 0.9, angle: angle, fade: (0, 150))
            }
            p.draw(SungShape.burst, light, 60..<240, 0, 4, wide * 0.9, 56, opacity: 0.45, blur: 2, keys: [Key(60..<240, opacity: 0.02, zoom: 1.5)], fade: (0, 60))
        default: break
        }
    }

    // MARK: Horror & Supernatural, Old Japan

    func horrorAndOldJapan(_ s: Stage, _ main: String, _ accent: String, _ light: String, _ p: inout Pass) {
        let length = s.length, half = s.half, high = s.high
        switch self {
        case .puppetStrings:
            let end = length + 200, jerk = max(20, min(60, length / 50 * 10)), top = high + 48, wide = half * 0.86
            let rock = [Key(0..<jerk, angle: 12), Key(jerk..<jerk + 90, angle: -5), Key(jerk + 90..<jerk + 190, angle: 0)]
            p.draw(SungShape.puppetBar, accent, -160..<end, 0, top - 5, 2 * wide + 14, 13, to: (0, top), way: 0..<jerk, angle: -9, keys: rock, fade: (90, 130), edge: ("#2A170B", 0.7), above: true)
            for (place, x) in [-wide, wide, 0].enumerated() {
                p.draw(.block, main, -160..<end, x, (high + top) / 2 - 7, 0.9, top - high + 4, to: (x, (high + top) / 2), way: 0..<jerk, opacity: 0.92, angle: place == 0 ? -1.6 : 1.6,
                    keys: [Key(0..<jerk, angle: 0)], fade: (90, 130), above: true)
            }
            for x in [-wide, wide] { p.draw(.halo, light, 0..<end, x, high - 1, 4.4, 4.4, opacity: 0.95, fade: (20, 130), above: true) }
            for place in 0..<s.count(2) {
                let side = place == 0 ? -1.0 : 1
                p.draw(SungShape.gust, light, jerk..<jerk + 200, side * (half + 6), high * 0.4, 5, 16, to: (side * (half + 14), high * 0.6), opacity: 0.8, fade: (10, 110), above: true, isMirrored: side < 0)
            }
        case .webThreads:
            let end = length + 300, from = s.before.map { (x: Double($0.x), y: Double($0.y)) } ?? (x: -half - 44, y: 0), wide = max(20, hypot(from.x, from.y))
            for place in 0..<3 {
                let y = [high + 2, 3, -high - 2][place], sag = [7.0, 11, 5][place], late = place * 40, small = 0.05
                p.draw(SungShape.thread(wide, sag, half: 0.55), place == 1 ? accent : main, -60 + late..<end, from.x * (1 - small / 2), from.y + y - sag / 2, wide * small, sag + 1.1,
                    to: (from.x / 2, from.y / 2 + y - sag / 2), way: -60 + late..<60 + late,
                       opacity: 0.95, keys: [Key(-60 + late..<60 + late, stretch: .by(1 / small, 1))], fade: (10, 220), edge: ("#3A4652", 0.25))
            }
            p.draw(SungShape.web, main, 40..<end, half + 2, high * 0.55, 32, opacity: 0.9, keys: [Key(40..<50, zoom: 0.3), Key(50..<200, zoom: 1)], fade: (20, 220), edge: ("#3A4652", 0.25))
            p.draw(SungShape.web, main, 80..<end, -half - 2, -high * 0.55, 24, opacity: 0.75, angle: 180, keys: [Key(80..<90, zoom: 0.3), Key(90..<240, zoom: 1)], fade: (20, 220), edge: ("#3A4652", 0.25))
            for place in 0..<s.count(4) {
                let share = [0.3, 0.55, 0.78, 0.42][place % 4], y = place < 3 ? high + 2 - 28 * share * (1 - share) : 3 - 44 * share * (1 - share), at = 60 + place * 60
                p.draw(.disc, light, at..<end, from.x * (1 - share), y - 1, 3, 3.6, keys: [Key(at..<at + 120, zoom: 1.4), Key(at + 120..<at + 260, zoom: 0.9)], fade: (30, 200), above: true, isUpright: true)
            }
        case .creepingVeins:
            let end = length + 420, count = s.count(6, atLeast: 3)
            p.draw(.disc, accent, -20..<end, 0, 0, 2 * half + 30, 2 * high + 18, opacity: 0.5, blur: 7, fade: (120, 260))
            for place in 0..<count {
                let angle = [152.0, 28, -30, -150, 88, -90][place % 6] + s.some("angle", place, -10...10), way = Self.direction(angle), from = place * 25, long = s.some("long", place, 27...38), art = s.pick(SungShape.veins, place)
                let root = (x: way.x * half * 0.72, y: way.y * high * 0.72), small = 0.08, grown = from..<from + 280
                p.draw(art, main, from..<end, root.x + way.x * long * small / 2, root.y + way.y * long * small / 2, long * small, 3, to: (root.x + way.x * long / 2, root.y + way.y * long / 2), way: grown, angle: angle,
                       keys: [Key(grown, stretch: .by(1 / small, 4.4))], fade: (20, 260), edge: ("#1C0306", 0.35), above: place % 3 == 0)
            }
            // They beat like a heart as long as it is sung.
            let step = 260, beats = min(4, max(1, length / step))
            p.draw(.disc, light, 60..<end, 0, 0, 2 * half + 10, 2 * high, opacity: 0.1, blur: 6,
                keys: (0..<beats).flatMap { [Key(60 + $0 * step..<120 + $0 * step, opacity: 0.5), Key(120 + $0 * step..<60 + ($0 + 1) * step, opacity: 0.1)] }, fade: (40, 200))
        case .norenSway:
            let end = length + 360, wide = 2 * half + 22, tall = 2 * high + 9, top = high + 9, side = s.index.isMultiple(of: 2) ? 1.0 : -1, pivot = (x: 0.0, y: top), over = min(900, max(400, length)) / 5
            let sway = [7.0, -6, 4, -2, 0].enumerated().map { Key($0.offset * over..<($0.offset + 1) * over, angle: $0.element * side) }
            p.draw(SungShape.noren(wide, tall), main, -120..<end, 0, top - tall / 2, wide, tall, opacity: 0.94, keys: sway, fade: (110, 220), edge: ("#141F3E", 0.6), pivot: pivot)
            for place in 0..<2 {
                let x = (place == 0 ? -1.0 : 1) * wide / 4
                p.draw(SungShape.crest, accent, -120..<end, x, top - tall * 0.5, min(wide / 2.6, 19), opacity: 0.5, keys: sway, fade: (110, 220), pivot: pivot)
                p.draw(.block, light, -120..<end, x, top - tall + 3.4, wide / 2 - 4, 1.3, opacity: 0.85, keys: sway, fade: (110, 220), pivot: pivot)
            }
            p.draw(.block, "#8A5B36", -120..<end, 0, top + 1.2, wide + 10, 2.8, fade: (110, 220), edge: ("#3A2110", 0.5), above: true)
            for place in 0..<s.count(3) { p.draw(.block, accent, -120..<end, s.across(place, of: 3) * wide * 0.36, top - 0.6, 3.6, 5, fade: (110, 220), edge: ("#141F3E", 0.4), above: true) }
        case .kabukiStripes:
            let end = length + 320, art = s.pick(SungShape.makeup), wide = half + 26, edge = (hex: light, width: 0.8) // grid: ok a line of a drawing, in pixels of a 720p video
            for (place, side) in [-1.0, 1].enumerated() {
                let from = place * 50, x = side * (half * 0.62 + 7), slash = [Key(from..<from + 100, stretch: .by(1.05, 1.1)), Key(from + 100..<from + 180, stretch: .by(1, 1))]
                func stroke(_ art: KaraokeSceneArt, _ hex: String, _ y: Double, _ wide: Double, _ high: Double, _ late: Int) {
                    p.draw(art, hex, from + late..<end, side * (half + 24), y, wide, high, to: (x, y), way: from + late..<from + late + 110, opacity: 0.97,
                        keys: [Key(from + late..<from + late + 10, stretch: .by(0.12, 0.5))] + slash.map { Key($0.time.lowerBound + late + 10..<$0.time.upperBound + late + 10, stretch: $0.zoom) },
                           fade: (0, 200), edge: edge, isMirrored: side < 0)
                }
                stroke(art, main, high * 0.62, wide, 22, 0)
                stroke(art, main, -high * 0.66, wide * 0.9, 18, 60)
                stroke(SungShape.makeup[(place + 1) % 3], accent, -2, wide * 0.7, 9, 110)
            }
            p.draw(SungShape.softBurst, light, 0..<260, 0, 0, 2 * half + 46, 50, opacity: 0.7, blur: 2, keys: [Key(0..<260, opacity: 0.03, zoom: 1.35)], fade: (0, 80))
            for place in 0..<s.count(3) {
                let angle = [58.0, 120, 90][place % 3], way = Self.direction(angle)
                p.draw(SungShape.rush, main, 40..<280, way.x * half, high + 4, 15, 3.4, to: (way.x * (half + 14), high + 20), angle: angle, fade: (10, 130), above: true)
            }
        case .paperScreenShadow:
            let end = length + 260, wide = 2 * half + 24, tall = 2 * high + 17
            p.draw(.block, light, -260..<end, 0, 0, wide + 14, tall + 12, opacity: 0.02, blur: 7, keys: [Key(0..<120, opacity: 0.85), Key(length..<end, opacity: 0.1)], fade: (0, 140))
            p.draw(.block, main, -260..<end, 0, 0, wide, tall, opacity: 0.34, keys: [Key(0..<110, opacity: 0.97), Key(length..<end, opacity: 0.5)], fade: (140, 180))
            p.draw(SungShape.lattice(wide, tall, half: 0.8), accent, -260..<end, 0, 0, wide, tall, opacity: 0.96, fade: (140, 180))
            // The lamp behind the paper moves once.
            p.draw(.disc, "#FFFBEA", 0..<length + 60, -half * 0.5, -3, half + 18, high + 16, to: (half * 0.4, 5), opacity: 0.85, blur: 6, keys: [Key(0..<120, zoom: 1.2)], fade: (60, 160))
            for place in 0..<s.count(2) {
                let way = place == 0 ? -1.0 : 1
                p.loose.draw(SungShape.petal, "#F08FA6", 40 + place * 120..<760 + place * 120, way * wide * 0.3, tall / 2 + 5, 4, 6, to: (way * wide * 0.3 + 14, -tall / 2 - 4), opacity: 0.9,
                    angle: 20, keys: [Key(40 + place * 120..<760 + place * 120, angle: 230)], fade: (80, 180), above: true, isUpright: true)
            }
        case .patternTiles:
            let end = length + 260, count = 3, wide = max(24, (2 * half + 14) / 3), tall = 2 * high + 13, first = s.engine.variantIndex(key: "sung.patternTiles", count: 3, syllable: s.index, particle: 0)
            for place in 0..<count {
                let x = Double(place - 1) * (wide + 1), from = place * 60, flat = CGSize.by(0, 88), unfold = [Key(from..<from + 170, tilt: .zero)], pattern = (first + place) % 3
                let art = [SungShape.waves, SungShape.hempLeaf, SungShape.arrowFeather][pattern], (ground, ink) = pattern == 1 ? (accent, light) : pattern == 0 ? (main, accent) : (light, accent)
                p.draw(.block, ground, from..<end, x, 0, wide, tall, opacity: 0.95, tilt: flat, keys: unfold, fade: (10, 170), edge: ("#D9B45A", 0.7))
                p.draw(art, ink, from..<end, x, 0, min(wide, tall) * 0.92, min(wide, tall) * 0.92, opacity: 0.75, tilt: flat, keys: unfold, fade: (10, 170))
            }
            for place in 0..<s.count(4) {
                let x = [-1.0, 1, -1, 1][place % 4] * (1.5 * wide + 2), y = (place < 2 ? 1.0 : -1) * tall / 2
                p.loose.draw(SungShape.sparkle, "#F6DC8C", 160 + place * 50..<460 + place * 50, x, y, 8,
                    keys: [Key(160 + place * 50..<280 + place * 50, zoom: 1.6, angle: 45), Key(280 + place * 50..<460 + place * 50, zoom: 0.2)], fade: (10, 60), above: true)
            }
        default: break
        }
    }

    // MARK: Stage, Game & Everyday

    func everyday(_ s: Stage, _ main: String, _ accent: String, _ light: String, _ p: inout Pass) {
        let length = s.length, half = s.half, high = s.high
        switch self {
        case .fanChant:
            // Two heights, so the calls of syllables beside each other are not on top of each other.
            let isOdd = !s.index.isMultiple(of: 2), y = high + (isOdd ? 31.0 : 17), end = max(260, length + 60), lean = (isOdd ? -1 : 1) * s.some("lean", 0, 5...10)
            let pop = [Key(0..<10, zoom: 0.3), Key(10..<80, zoom: 1.22), Key(80..<150, zoom: 1)]
            p.draw(SungShape.burst, accent, 0..<end, 0, y, 47, 27, angle: lean, keys: pop, fade: (0, 100), edge: ("#4A0A20", 0.9), above: true, isUpright: true)
            p.draw(SungShape.hey, main, 0..<end, 0, y, 28, 9.6, angle: lean, keys: pop, fade: (0, 100), edge: ("#4A0A20", 0.7), above: true, isUpright: true)
            for place in 0..<s.count(6, atLeast: 2) {
                let side = place.isMultiple(of: 2) ? -1.0 : 1, row = Double(place / 2), angle = 90 - side * (28 + 24 * row), way = Self.direction(angle), from = 20 + place / 2 * 40
                p.draw(SungShape.rush, place < 2 ? main : light, from..<from + 260, side * (half * 0.55) + way.x * 8, high * 0.75 + way.y * 5, 14, 3,
                    to: (side * (half * 0.55) + way.x * 24, high * 0.75 + way.y * 17), angle: angle, fade: (10, 130), above: true)
            }
        case .autographFlourish:
            let over = max(120, min(900, length)), end = max(s.rest, over + 200), y = -high - 7, pieces = max(2, min(4, Int((half / 7).rounded()))), wide = (2 * half + 6) / Double(pieces),
                step = over / pieces / 10 * 10, art = SungShape.loops(1, wide: wide, high: 9.5, half: 1.1)
            for place in 0..<pieces {
                let x = -half - 3 + (Double(place) + 0.5) * wide, from = place * step, small = 0.07
                p.draw(art, main, from..<end, x - wide * (1 - small) / 2, y, wide * 1.04 * small, 11, to: (x, y), way: from..<from + max(20, step),
                    keys: [Key(from..<from + max(20, step), stretch: .by(1 / small, 1))], fade: (10, 220), edge: ("#3A1730", 0.5), above: true)
            }
            let tip = (x: 7.0, y: 9.0), write = [Key(0..<over / 4, angle: 14), Key(over / 4..<over / 2, angle: -8), Key(over / 2..<over * 3 / 4, angle: 12), Key(over * 3 / 4..<over, angle: 0)]
            p.draw(SungShape.nib, "#D7B56A", 0..<over + 60, -half - 3 + tip.x, y + tip.y, 15, to: (half + 3 + tip.x, y + tip.y), way: 0..<over, keys: write, fade: (30, 90), edge: ("#3A2A12", 0.7), above: true)
            if s.isLast {
                p.draw(SungShape.heart, accent, over..<end, half + 13, y + 1, 13,
                    keys: [Key(over..<over + 10, zoom: 0.2), Key(over + 10..<over + 100, zoom: 1.35), Key(over + 100..<over + 180, zoom: 1)], fade: (0, 180), edge: (light, 0.8), above: true, isUpright: true)
                for place in 0..<s.count(3) {
                    let way = Self.direction(40 + Double(place) * 100)
                    p.loose.draw(SungShape.sparkle, light, over + 60 + place * 40..<over + 380 + place * 40, half + 13 + way.x * 7, y + way.y * 7, 8, to: (half + 13 + way.x * 15, y + way.y * 14),
                        keys: [Key(over + 60 + place * 40..<over + 380 + place * 40, zoom: 0.3, angle: 90)], fade: (10, 90), above: true)
                }
            } else {
                p.loose.draw(SungShape.sparkle, light, over - 40..<over + 220, half + 3, y, 7, keys: [Key(over - 40..<over + 60, zoom: 1.5, angle: 45), Key(over + 60..<over + 220, zoom: 0.2)], fade: (0, 60), above: true)
            }
        case .instantPhoto:
            let end = length + 280, wide = 2 * half + 15, tall = 2 * high + 9, edge = 3.6, tilt = KaraokeLineAnimator.photoTilt(s.index, s.engine), lean = [Key(30..<70, angle: tilt)], photo = SungShape.photo(wide, tall, edge: edge)
            p.draw(photo, main, 30..<end, 0, -edge * 0.8, wide + 2 * edge, tall + 3.6 * edge, keys: lean + [Key(30..<40, zoom: 1.12), Key(40..<120, zoom: 1)], fade: (20, 170), edge: ("#8C8574", 0.35))
            p.draw(.block, accent, 30..<end, 0, 0, wide, tall, opacity: 0.72, keys: lean + [Key(30..<40, zoom: 1.12), Key(40..<120, zoom: 1)], fade: (20, 170))
            p.draw(.block, "#FFFFFF", 0..<190, 0, 0, wide + 16, tall + 18, opacity: 0.88, blur: 3, keys: [Key(50..<190, opacity: 0.02, zoom: 1.12)], fade: (0, 30), above: true)
            // The picture develops: light first, then its colors.
            p.draw(.block, light, 60..<max(200, min(560, length + 100)), 0, 0, wide, tall, opacity: 0.5, keys: lean + [Key(60..<max(200, min(560, length + 100)), opacity: 0.02)], fade: (0, 40), above: true)
            for side in [-1.0, 1] { p.loose.draw(SungShape.sparkle, light, 0..<240, side * (half + 14), high + 8, 14, keys: [Key(0..<70, zoom: 1.7, angle: 45), Key(70..<240, zoom: 0.2, angle: 90)], fade: (0, 60), above: true) }
        default: break
        }
    }
}
