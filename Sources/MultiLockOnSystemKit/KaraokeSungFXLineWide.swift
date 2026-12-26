import CoreGraphics
import Foundation

// MARK: - 20j The 16 effects that belong to a whole line

/// They are drawn by the pass of the scenes: once for a line, behind all of its texts, and handed over to the next line at one moment.
/// Places are pixels of the script, with `y` down. What a line with little room goes without has a higher `layer`.
extension KaraokeSungFXKind {
    typealias Scene = KaraokeSceneStage
    typealias ScenePass = KaraokeScenePass
    private typealias SceneKey = KaraokeScenePass.Key

    /// Nothing for an effect around single syllables.
    func drawStage(_ stage: KaraokeSceneStage, _ inks: [String], _ pass: inout KaraokeScenePass) {
        let (main, accent, light) = (inks[0], inks[1], inks[2])
        switch self {
        case .risingGauge: Self.gauge(stage, main, accent, light, &pass)
        case .toggleLamps: Self.toggles(stage, main, accent, light, &pass)
        case .radarSweep: Self.radar(stage, main, accent, light, &pass)
        case .stairsOfLight: Self.stairs(stage, main, accent, light, &pass)
        case .charmBracelet: Self.bracelet(stage, main, accent, light, &pass)
        case .roseCorners: Self.roses(stage, main, accent, light, &pass)
        case .eyesInTheDark: Self.eyes(stage, main, accent, light, &pass)
        case .reachingHands: Self.hands(stage, main, accent, light, &pass)
        case .hundredCandles: Self.candles(stage, main, accent, light, &pass)
        case .endlessGates: Self.gates(stage, main, accent, light, &pass)
        case .goldenCloudBands: Self.clouds(stage, main, accent, light, &pass)
        case .danceTiles: Self.tiles(stage, main, accent, light, &pass)
        case .noteHighway: Self.highway(stage, main, accent, light, &pass)
        case .viewfinder: Self.viewfinder(stage, main, accent, light, &pass)
        case .metroLine: Self.metro(stage, main, accent, light, &pass)
        case .snowGlobe: Self.globe(stage, main, accent, light, &pass)
        default: drawStylizedStage(stage, main, accent, light, &pass)
        }
    }

    /// Where the props of the syllables are along the line: at the syllables, or evenly when the text has more than one row.
    private static func spots(_ beats: [Scene.Beat], _ stage: Scene) -> [Double] {
        let isRow = zip(beats, beats.dropFirst()).allSatisfy { abs($0.center.y - $1.center.y) < 8 * stage.size && $0.center.x < $1.center.x }
        return beats.indices.map { isRow ? beats[$0].center.x : stage.place($0, of: beats.count, stage.line.minX + 14 * stage.size, stage.line.maxX - 14 * stage.size) }
    }

    /// How far these props are from each other, at least.
    private static func gap(_ spots: [Double], usual: Double) -> Double { zip(spots, spots.dropFirst()).map { $1 - $0 }.min().map { min($0, usual) } ?? usual }

    /// Never the wrong way around, for what would start after the end of a short line. The pass leaves such a shape out.
    private static func span(_ from: Int, _ to: Int) -> Range<Int> { from..<max(from, to) }

    /// A frame around the line that is still in the picture.
    private static func framed(_ box: CGRect, _ stage: Scene, edge: Double) -> CGRect {
        let room = box.intersection(stage.screen.insetBy(dx: edge * stage.size, dy: edge * stage.size))
        return room.isNull || room.width < stage.line.width / 2 || room.height < stage.line.height ? box : room
    }

    private static let circle = SungShape.art(KaraokeIconArt.ring(100, 1.3), side: 400)

    // MARK: Battle, Mecha & Cyber

    private static func gauge(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, beats = pass.beats(atMost: 40), wide = max(stage.line.width + 36 * s, 180 * s), high = 9 * s, left = stage.line.midX - wide / 2, y = stage.line.maxY + 13 * s
        let middle = CGPoint(x: stage.line.midX, y: y), part = wide / Double(max(1, beats.count)), end = stage.durationMs
        pass.draw(.panel(wide + 10 * s, high + 8 * s), "#10141C", middle, opacity: 0.86)
        pass.draw(.panel(wide + 10 * s, high + 8 * s, edge: 1.3 * s), light, middle, opacity: 0.8, layer: 1)
        for (number, beat) in beats.enumerated() {
            let start = beat.time.lowerBound, over = max(60, min(beat.time.count, 420)), isLast = number == beats.count - 1, hex = isLast || number * 3 >= beats.count * 2 ? accent : main
            let fill = SceneKey(start..<start + over, stretch: .by(1, 1)), at = CGPoint(x: left + part * Double(number), y: y)
            let small = SceneKey(start..<start + 1, stretch: .by(0.02, 1))
            pass.draw(.block, hex, at, stage.box(part + 0.6 * s, high), during: span(start, end), opacity: 1,
                keys: [small, fill] + (isLast ? [] : [SceneKey(max(start + over, beats[beats.count - 1].time.lowerBound)..<max(start + over, beats[beats.count - 1].time.lowerBound) + 160, hex: accent)]), fade: (0, 120), anchor: 4)
            pass.draw(.block, light, CGPoint(x: at.x, y: y - high * 0.24), stage.box(part, high * 0.22), during: span(start, end), opacity: 0.6, keys: [small, fill], fade: (0, 120), anchor: 4, layer: 1)
            // The level that it has reached shines.
            pass.draw(.disc, light, CGPoint(x: at.x, y: y), stage.box(9 * s, high * 2.2), during: start..<start + over + 160, to: CGPoint(x: at.x + part, y: y), opacity: 0.9, blur: 3 * s, fade: (20, 130), layer: 2)
            if number > 0 { pass.draw(.block, "#10141C", at, stage.box(1.2 * s, high), during: span(start, end), opacity: 0.8, fade: (0, 120), layer: 2) }
        }
        guard let last = beats.last else { return }
        let burst = last.time.lowerBound + min(420, max(60, last.time.count)) * 2 / 3, tip = CGPoint(x: left + wide, y: y)
        pass.draw(SungShape.softBurst, light, tip, stage.box(48 * s, 48 * s), during: burst..<burst + 520, opacity: 0.95, blur: 1.4 * s,
            keys: [SceneKey(burst..<burst + 110, zoom: 1.5, angle: 20), SceneKey(burst + 110..<burst + 520, opacity: 0.05, zoom: 1)], fade: (10, 160))
        pass.draw(.block, accent, middle, stage.box(wide + 20 * s, high * 2.6), during: burst..<burst + 700, opacity: 0.7, blur: 7 * s, keys: [SceneKey(burst + 160..<burst + 700, opacity: 0.1)], fade: (30, 200), layer: 1)
        pass.draw(.halo, light, tip, stage.box(24 * s, 24 * s), during: burst..<burst + 480, opacity: 0.9, keys: [SceneKey(burst..<burst + 480, opacity: 0.05, zoom: 4)], fade: (0, 100), layer: 1)
        for number in 0..<pass.count(8, atLeast: 3) {
            let angle = Double(number) * 45 + stage.this("spark", number, -14...14), way = direction(angle), far = stage.this("spark.far", number, 34...62) * s
            pass.draw(.tail, number.isMultiple(of: 2) ? light : accent, tip, stage.box(16 * s, 2.6 * s), during: burst..<burst + 420,
                to: CGPoint(x: tip.x + way.x * far, y: tip.y - way.y * far), opacity: 1, angle: angle, fade: (0, 200), layer: 2)
        }
    }

    private static func toggles(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, beats = pass.beats(atMost: 40), spots = spots(beats, stage), size = min(15 * s, gap(spots, usual: 18 * s) * 0.82), y = stage.line.minY - 14 * s, end = stage.durationMs
        guard let first = spots.first, let last = spots.last else { return }
        let middle = CGPoint(x: (first + last) / 2, y: y), wide = last - first + size + 20 * s
        pass.draw(.panel(wide, size + 11 * s), "#1A212B", middle, opacity: 0.88)
        pass.draw(.panel(wide, size + 11 * s, edge: 1.2 * s), light, middle, opacity: 0.55, layer: 1)
        for side in [-1.0, 1] {
            pass.draw(.disc, light, CGPoint(x: middle.x + side * (wide / 2 - 4 * s), y: y), stage.box(3 * s, 3 * s), opacity: 0.8, layer: 2)
            pass.draw(.block, "#1A212B", CGPoint(x: middle.x + side * wide * 0.36, y: y - size / 2 - 11 * s), stage.box(3 * s, 12 * s), opacity: 0.88, layer: 1)
        }
        for (number, beat) in beats.enumerated() {
            let at = CGPoint(x: spots[number], y: y), start = beat.time.lowerBound
            pass.draw(.disc, "#0B0F14", at, stage.box(size * 1.22, size * 1.22), opacity: 0.95, layer: 1)
            // One bang, and it is green from then on.
            pass.draw(.disc, main, at, stage.box(size * 0.94, size * 0.94), opacity: 0.82, keys: [
                SceneKey(start..<start + 30, opacity: 1, hex: accent, zoom: 1.25), SceneKey(start + 30..<start + 160, opacity: 1, zoom: 1),
            ])
            pass.draw(.disc, accent, at, stage.box(size * 2.4, size * 2.4), during: span(start, end), opacity: 0.95, blur: 4 * s,
                keys: [SceneKey(start + 60..<start + (beat.isHeld ? beat.time.count : 260) + 60, opacity: 0.4)], fade: (20, 200), layer: 1)
            pass.draw(.disc, "#FFFFFF", CGPoint(x: at.x - size * 0.2, y: at.y - size * 0.22), stage.box(size * 0.26, size * 0.2), opacity: 0.75, layer: 2)
            pass.draw(.beam, accent, CGPoint(x: at.x, y: y + size * 0.6), stage.box(size * 2.2, stage.line.height + 12 * s), during: start..<start + 420, opacity: 0.4, blur: 2.4 * s, fade: (20, 300), anchor: 8, layer: 2)
        }
    }

    private static func radar(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, beats = pass.beats(atMost: 30), flat = 0.42, end = stage.durationMs, center = CGPoint(x: stage.line.midX, y: stage.line.maxY + 30 * s)
        let reach = stage.beats.map { hypot($0.center.x - center.x, ($0.center.y - center.y) / flat) }.max() ?? 0, radius = max(reach * 1.1 + 16 * s, 150 * s)
        /// From the middle to the edge, for an angle against the clock from the right.
        func long(_ angle: Double) -> Double { let way = direction(angle); return radius / hypot(way.x, way.y / flat) }
        func angle(_ point: CGPoint) -> Double { atan2(center.y - point.y, point.x - center.x) * 180 / .pi }
        func ring(_ share: Double) -> CGSize { stage.box(2 * radius * share, 2 * radius * share * flat) }
        pass.draw(.disc, "#04140C", center, ring(1.02), opacity: 0.55)
        pass.draw(.disc, accent, center, ring(1), opacity: 0.34)
        for (number, share) in [1.0, 0.68, 0.36].enumerated() { pass.draw(circle, main, center, ring(share), opacity: 0.75, layer: number == 0 ? 0 : 1) }
        pass.draw(.block, main, center, stage.box(2 * radius, 0.9 * s), opacity: 0.45, layer: 1)
        for number in 0..<6 {
            let way = Double(30 + number * 24)
            pass.draw(.block, main, CGPoint(x: center.x + direction(way).x * long(way) / 2, y: center.y - direction(way).y * long(way) / 2), stage.box(long(way), 0.7 * s), opacity: 0.3, angle: way, layer: 2)
        }
        // The beam goes through each syllable when it starts, from the left to the right.
        guard let first = beats.first, let last = beats.last else { return }
        var points = [(ms: 0, angle: min(176, angle(first.center) + 26))]
        for beat in beats where beat.time.lowerBound > points[points.count - 1].ms + 20 { points.append((beat.time.lowerBound, min(points[points.count - 1].angle, angle(beat.center)))) }
        if end > last.time.upperBound + 20, last.time.upperBound > points[points.count - 1].ms { points.append((last.time.upperBound, min(points[points.count - 1].angle, max(6, angle(last.center) - 14)))) }
        for trail in 0..<4 {
            let late = Double(trail) * 7, from = points[0].angle + late, base = long(from)
            let keys = zip(points, points.dropFirst()).map { one, other in SceneKey(one.ms..<other.ms, stretch: .by(1, long(other.angle + late) / base), angle: other.angle + late + 90) }
            pass.draw(.beam, trail == 0 ? light : main, center, stage.box((trail == 0 ? 15 : 46) * s, base), opacity: [0.85, 0.42, 0.28, 0.16][trail], blur: trail == 0 ? 0.8 * s : 2.4 * s,
                angle: from + 90, keys: keys, anchor: 8, layer: trail == 0 ? 0 : trail < 2 ? 1 : 2)
        }
        for beat in beats {
            let start = beat.time.lowerBound, shown = span(start, min(end, start + max(700, beat.time.count)))
            pass.draw(.disc, light, beat.center, stage.box(34 * s, 26 * s), during: shown, opacity: 0.95, blur: 5 * s, keys: [SceneKey(span(start + 80, shown.upperBound), opacity: 0.15)], fade: (0, 200))
            pass.draw(.halo, main, beat.center, stage.box(24 * s, 20 * s), during: start..<start + 480, opacity: 0.9, keys: [SceneKey(start..<start + 480, opacity: 0.05, zoom: 2.6)], fade: (0, 120), layer: 1)
        }
        for number in 0..<pass.count(9, atLeast: 3) {
            let way = stage.this("dot", number, 14...166), far = long(way) * stage.this("dot.far", number, 0.3...0.94), at = CGPoint(x: center.x + direction(way).x * far, y: center.y - direction(way).y * far)
            pass.draw(.disc, main, at, stage.box(3.4 * s, 3 * s), opacity: 0.35, keys: (0..<3).map { SceneKey($0 * end / 3..<($0 + 1) * end / 3, opacity: ($0 + number).isMultiple(of: 2) ? 0.85 : 0.2) }, layer: 2)
        }
        pass.draw(.disc, light, center, stage.box(7 * s, 5 * s), opacity: 0.95, layer: 1)
    }

    // MARK: Magical & Shoujo

    private static func stairs(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, beats = pass.beats(atMost: 36), spots = spots(beats, stage), wide = max(8 * s, gap(spots, usual: 60 * s) * 0.94), end = stage.durationMs, thick = 5 * s
        let low = max(9 * s, min(24 * s, stage.screen.maxY - stage.line.maxY - 5 * s))
        func y(_ number: Int) -> Double { stage.line.maxY + low - (low - 4 * s) * (beats.count > 1 ? Double(number) / Double(beats.count - 1) : 1) }
        for (number, beat) in beats.enumerated() {
            let at = CGPoint(x: spots[number], y: y(number)), start = beat.time.lowerBound
            pass.draw(.block, accent, at, stage.box(wide, thick), opacity: 0.32, keys: [SceneKey(start..<start + 60, opacity: 1, hex: main)])
            // Light falls from the step while the syllable is sung, and a little of it stays.
            pass.draw(.slab, main, CGPoint(x: at.x, y: at.y + thick / 2), stage.box(wide, 30 * s), during: span(start, end), opacity: 0.6, blur: 3 * s,
                keys: [SceneKey(beat.time.upperBound..<beat.time.upperBound + 240, opacity: 0.22)], fade: (60, 200), anchor: 8, layer: 1)
            pass.draw(.disc, light, CGPoint(x: at.x, y: at.y - 2 * s), stage.box(wide * 1.5, 26 * s), during: start..<max(start + 300, beat.time.upperBound + 200), opacity: 0.85, blur: 6 * s, fade: (40, 220), layer: 1)
            pass.draw(.block, light, CGPoint(x: at.x, y: at.y - thick / 2), stage.box(wide, 1.3 * s), during: span(start, end), opacity: 1, fade: (20, 200))
            pass.draw(.glint, light, CGPoint(x: at.x + stage.this("glint", number, -0.4...0.4) * wide, y: at.y - 2 * s), stage.box(13 * s, 13 * s), during: start..<start + 460, opacity: 1,
                keys: [SceneKey(start..<start + 150, zoom: 1.4, angle: 45), SceneKey(start + 150..<start + 460, zoom: 0.2, angle: 90)], fade: (10, 100), layer: 2)
        }
        for number in 0..<pass.count(10, atLeast: 3) {
            let x = stage.line.minX + stage.this("mote", number, 0...1) * stage.line.width, from = Int(stage.this("mote.from", number, 0...0.7) * Double(end))
            pass.draw(.disc, light, CGPoint(x: x, y: stage.line.maxY + 34 * s), stage.box(3 * s, 3 * s), during: span(from, min(end, from + 1_400)),
                to: CGPoint(x: x + 8 * s, y: stage.line.minY - 12 * s), opacity: 0.8, blur: 0.8 * s, fade: (200, 400), layer: 2)
        }
    }

    /// Below the line, or above it when the picture ends too soon.
    private static func bracelet(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, beats = pass.beats(atMost: 36), spots = spots(beats, stage), wide = stage.line.width + 64 * s, sag = min(13 * s, wide * 0.05), hasRoom = stage.screen.maxY - stage.line.maxY > sag + 28 * s,
            top = hasRoom ? stage.line.maxY + 5 * s : stage.line.minY - sag - 25 * s, end = stage.durationMs, middle = stage.line.midX
        func y(_ x: Double) -> Double { let share = min(1, max(0, (x - middle) / wide + 0.5)); return top + 4 * sag * share * (1 - share) }
        let chain = SungShape.chain(wide / s, sag / s, link: 8.4), size = stage.box(wide + 8 * s, sag + 6 * s)
        pass.draw(chain, "#5A4214", CGPoint(x: middle, y: top + sag / 2 + 1.2 * s), size, opacity: 0.7, layer: 1)
        pass.draw(chain, main, CGPoint(x: middle, y: top + sag / 2), size)
        for side in [-1.0, 1] { pass.draw(.halo, main, CGPoint(x: middle + side * (wide / 2 + 5 * s), y: top), stage.box(11 * s, 11 * s)) }
        for (number, beat) in beats.enumerated() {
            let kind = stage.part.engine.variantIndex(key: "sung.charm", count: SungShape.charms.count, syllable: number, particle: 0), art = SungShape.charms[kind], hook = CGPoint(x: spots[number], y: y(spots[number]) + 2 * s)
            let start = beat.time.lowerBound, high = 19 * s, size = stage.box(high * art.width / art.height, high), side = number.isMultiple(of: 2) ? 1.0 : -1
            let swing = [26.0, -20, 14, -9, 5, 0].enumerated().map { SceneKey(start + $0.offset * 170..<start + ($0.offset + 1) * 170, angle: $0.element * side) }
            // A small bead waits for the charm that hangs there later.
            pass.draw(.disc, light, hook, stage.box(4.4 * s, 4.4 * s), opacity: 0.9, layer: 1)
            pass.draw(art, "#5A4214", CGPoint(x: hook.x + s, y: hook.y + 1.4 * s), size, during: span(start, end), opacity: 0.7, keys: swing, fade: (40, 160), anchor: 8, layer: 1)
            pass.draw(art, number.isMultiple(of: 2) ? accent : main, hook, size, during: span(start, end), keys: swing, fade: (40, 160), anchor: 8)
            pass.draw(.glint, light, CGPoint(x: hook.x + 4 * s, y: hook.y + 6 * s), stage.box(13 * s, 13 * s), during: start..<start + 420,
                keys: [SceneKey(start..<start + 140, zoom: 1.4, angle: 45), SceneKey(start + 140..<start + 420, zoom: 0.2, angle: 90)], fade: (10, 90), layer: 2)
        }
        for number in 0..<pass.count(6, atLeast: 2) {
            let x = stage.place(number, of: 6, middle - wide * 0.46, middle + wide * 0.46), from = Int(stage.this("shine", number, 0...0.75) * Double(end))
            pass.draw(.glint, light, CGPoint(x: x, y: y(x)), stage.box(9 * s, 9 * s), during: span(from, min(end, from + 520)), keys: [SceneKey(from..<from + 240, zoom: 1.5, angle: 60)], fade: (120, 260), layer: 2)
        }
    }

    private static func roses(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, box = framed(stage.line.insetBy(dx: -26 * s, dy: -14 * s), stage, edge: 15), end = stage.durationMs, stem = min(120 * s, max(46 * s, box.width * 0.24)),
            tall = min(36 * s, box.height * 0.5), quick = min(1, Double(end) / 2_400)
        func late(_ ms: Double) -> Int { Int(ms * quick / 10) * 10 }
        func grow(_ from: Int, _ over: Double, _ stretch: CGSize = CGSize.by(1, 1), turn: Double? = nil) -> [SceneKey] {
            [SceneKey(from..<from + 1, stretch: .by(0.06, 0.3)), SceneKey(from + 1..<from + max(40, late(over)), stretch: stretch, angle: turn)]
        }
        for corner in 0..<4 {
            let right = corner % 2 == 1, low = corner > 1, x = right ? box.maxX : box.minX, y = low ? box.maxY : box.minY, way = CGPoint(x: right ? -1 : 1, y: low ? -1 : 1), from = late(Double(corner) * 90)
            // The stems grow out of the rose along both sides of the line.
            pass.draw(SungShape.thorns, accent, CGPoint(x: x, y: y), stage.box(stem, 10 * s), during: span(from, end), angle: right ? 180 : 0, keys: grow(from, 520), fade: (20, 220), anchor: 4)
            pass.draw(SungShape.thorns, accent, CGPoint(x: x, y: y), stage.box(tall, 7 * s), during: span(from, end), angle: low ? 90 : -90, keys: grow(from, 480), fade: (20, 220), anchor: 4, layer: 1)
            for leaf in 0..<3 {
                let share = [0.34, 0.62, 0.2][leaf], turn = [38.0, -30, 140][leaf], at = CGPoint(x: x + way.x * stem * share, y: y + (leaf == 1 ? 3 : -3) * s), open = from + late(160 + 140 * Double(leaf))
                pass.draw(SungShape.leaf, accent, at, stage.box(18 * s, 8.6 * s), during: span(open, end), angle: right ? 180 - turn : turn, keys: grow(open, 300), fade: (20, 220), anchor: 4, layer: leaf == 0 ? 1 : 2)
            }
            let bloom = from + late(260), size = (corner == 0 || corner == 3 ? 33.0 : 26) * s
            func unfurl(_ turn: Double) -> [SceneKey] { [SceneKey(bloom..<bloom + 1, zoom: 0.2), SceneKey(bloom + 1..<bloom + max(60, late(420)), zoom: 1.08, angle: turn),
                SceneKey(bloom + max(60, late(420))..<bloom + max(60, late(420)) + 120, zoom: 1)] }
            pass.draw(.disc, main, CGPoint(x: x, y: y), stage.box(size * 1.5, size * 1.5), during: span(bloom, end), opacity: 0.4, blur: 6 * s, fade: (120, 220), layer: 2)
            pass.draw(SungShape.rosePetals, main, CGPoint(x: x, y: y), stage.box(size, size), during: span(bloom, end), angle: -80, keys: unfurl(0), fade: (40, 220))
            pass.draw(SungShape.rosePetals, light, CGPoint(x: x, y: y), stage.box(size * 0.74, size * 0.74), during: span(bloom, end), opacity: 0.55, angle: 120, keys: unfurl(30), fade: (40, 220), layer: 1)
            pass.draw(SungShape.roseHeart, "#7A0F28", CGPoint(x: x, y: y), stage.box(size * 0.5, size * 0.5), during: span(bloom, end), opacity: 0.9, angle: -160, keys: unfurl(0), fade: (40, 220))
        }
        // One petal falls for each syllable.
        for (number, beat) in pass.beats(atMost: 16).enumerated() {
            let start = beat.time.lowerBound, right = number.isMultiple(of: 2), at = CGPoint(x: right ? box.maxX - stage.this("fall", number, 0...40) * s : box.minX + stage.this("fall", number, 0...40) * s, y: box.minY)
            let far = CGPoint(x: at.x + (right ? -1 : 1) * stage.this("away", number, 10...46) * s, y: box.maxY + 20 * s), turn = stage.this("turn", number, -60...60)
            pass.draw(SungShape.petal, number.isMultiple(of: 3) ? light : main, at, stage.box(6 * s, 9 * s), during: span(start, min(end, start + 1_500)), to: far, opacity: 0.95,
                angle: turn, keys: [SceneKey(start..<start + 700, angle: turn + 120), SceneKey(start + 700..<start + 1_500, angle: turn - 20)], fade: (120, 320), layer: 2)
        }
    }

    // MARK: Horror & Supernatural

    private static func eyes(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, end = stage.durationMs, line = stage.line, beats = pass.beats(atMost: 10), pairs = pass.count(5, atLeast: 2)
        let dark = CGPoint(x: line.midX, y: line.midY), size = stage.box(line.width + 150 * s, line.height + 104 * s)
        pass.draw(.disc, accent, dark, size, opacity: 0.72, blur: 10 * s)
        pass.draw(.disc, accent, dark, stage.box(size.width * 0.8, size.height * 1.12), opacity: 0.4, blur: 10 * s, layer: 1)
        for number in 0..<pairs {
            // Above and below the text in turns, never two of the same height beside each other.
            let isLow = !number.isMultiple(of: 2), x = stage.place(number, of: pairs, line.minX + 6 * s, line.maxX - 6 * s) + stage.this("x", number, -8...8) * s
            let y = isLow ? line.maxY + stage.this("y", number, 13...19) * s : line.minY - stage.this("y", number, 13...21) * s, wide = stage.this("size", number, 15...22) * s, apart = wide * 0.68, isSlit = number % 3 == 1
            let opens = min(end / 4, number * 130) / 10 * 10, blink = opens + (end - opens) * Int(stage.this("blink", number, 38...78)) / 1_000 * 10
            let lids = [SceneKey(opens..<opens + 1, stretch: .by(1, 0.04)), SceneKey(opens + 1..<opens + 190, stretch: .by(1, 1)), SceneKey(blink..<blink + 60, stretch: .by(1.04, 0.05)),
                SceneKey(blink + 90..<blink + 170, stretch: .by(1, 1))]
            func look(_ target: CGPoint, _ eye: CGPoint) -> CGPoint {
                let far = max(1, hypot(target.x - eye.x, target.y - eye.y)), step = min(1, far / (90 * s))
                return CGPoint(x: eye.x + (target.x - eye.x) / far * wide * 0.22 * step, y: eye.y + (target.y - eye.y) / far * wide * 0.09 * step)
            }
            for side in [-1.0, 1] {
                let eye = CGPoint(x: x + side * apart, y: y)
                pass.draw(.disc, main, eye, stage.box(wide * 1.5, wide), during: span(opens, end), opacity: 0.4, blur: 5 * s, fade: (160, 200), layer: 2)
                pass.draw(SungShape.eyelids, isSlit ? light : main, eye, stage.box(wide, wide * 0.5), during: span(opens, end), angle: side * (isLow ? 9 : -11), keys: lids, fade: (0, 200))
                // They follow the syllable that is sung.
                let targets = [(ms: opens, at: beats.first?.center ?? dark)] + beats.filter { $0.time.lowerBound > opens + 40 }.map { (ms: $0.time.lowerBound, at: $0.center) }
                for (place, target) in targets.enumerated() {
                    let next = place + 1 < targets.count ? targets[place + 1] : (ms: end, at: target.at), time = span(target.ms, next.ms)
                    pass.draw(.disc, "#120616", look(target.at, eye), stage.box(wide * (isSlit ? 0.13 : 0.3), wide * 0.4), during: time, to: look(next.at, eye),
                        keys: lids.filter { $0.time.upperBound <= time.lowerBound || $0.time.overlaps(time) }, fade: (0, next.ms == end ? 200 : 0))
                }
            }
        }
        for number in 0..<pass.count(4) {
            let x = stage.place(number, of: 4, line.minX, line.maxX), drift = stage.this("smoke", number, -30...30) * s
            pass.draw(.disc, "#2A1640", CGPoint(x: x, y: line.maxY + 26 * s), stage.box(120 * s, 30 * s), to: CGPoint(x: x + drift, y: line.maxY + 14 * s), opacity: 0.5, blur: 9 * s, layer: 2)
        }
    }

    private static func hands(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, end = stage.durationMs, line = stage.line, count = pass.count(max(5, min(9, Int(line.width / (74 * s)))), atLeast: 3), floor = line.maxY + 24 * s
        for number in 0..<count {
            let x = stage.place(number, of: count, line.minX - 4 * s, line.maxX + 4 * s) + stage.this("x", number, -9...9) * s, beat = stage.beats.isEmpty ? nil : stage.beats[number * stage.beats.count / count]
            let rises = max(0, min((beat?.time.lowerBound ?? 0) - 160, end * 6 / 10)) / 10 * 10, tall = line.height + stage.this("tall", number, 14...34) * s,
                art = SungShape.hands[(number + (number / 3)) % 3], wide = tall * art.width / art.height
            let lean = stage.this("lean", number, -13...13), over = min(420, max(120, end / 6)), step = max(260, (end - rises - over) / 4)
            let keys = [SceneKey(rises..<rises + 1, stretch: .by(0.8, 0.05)), SceneKey(rises + 1..<rises + over, stretch: .by(1, 1.05))]
                + (0..<4).map { SceneKey(rises + over + $0 * step..<rises + over + ($0 + 1) * step, stretch: .by(1, $0.isMultiple(of: 2) ? 0.93 : 1.05), angle: lean + ($0.isMultiple(of: 2) ? -7 : 6)) }
            let foot = CGPoint(x: x, y: floor)
            pass.draw(art, light, foot, stage.box(wide * 1.1, tall * 1.04), during: span(rises, end), opacity: 0.75, blur: 3.4 * s, angle: lean, keys: keys, fade: (60, 260), anchor: 2, layer: 1)
            pass.draw(art, main, foot, stage.box(wide, tall), during: span(rises, end), opacity: 0.97, angle: lean, keys: keys, fade: (40, 260), anchor: 2)
        }
        pass.draw(.disc, main, CGPoint(x: line.midX, y: floor + 4 * s), stage.box(line.width + 130 * s, 40 * s), opacity: 0.9, blur: 8 * s)
        pass.draw(.disc, accent, CGPoint(x: line.midX, y: floor + 6 * s), stage.box(line.width + 60 * s, 22 * s), opacity: 0.6, blur: 7 * s, layer: 1)
        for number in 0..<pass.count(9, atLeast: 3) {
            let x = stage.place(number, of: 9, line.minX, line.maxX), from = Int(stage.this("wisp", number, 0...0.6) * Double(end))
            pass.draw(SungShape.wisp, number.isMultiple(of: 2) ? accent : light, CGPoint(x: x, y: floor), stage.box(9 * s, 34 * s), during: span(from, min(end, from + 1_500)),
                to: CGPoint(x: x + stage.this("away", number, -16...16) * s, y: line.minY - 8 * s), opacity: 0.6, blur: 1.6 * s, keys: [SceneKey(from..<from + 1_500, stretch: .by(1.8, 1.3))], fade: (240, 500), layer: 2)
        }
    }

    private static func candles(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, end = stage.durationMs, beats = pass.beats(atMost: 32), spots = spots(beats, stage), wide = min(7.4 * s, gap(spots, usual: 20 * s) * 0.5), foot = stage.line.minY - 5 * s
        guard let first = spots.first, let last = spots.last else { return }
        pass.draw(.block, "#2A1C12", CGPoint(x: (first + last) / 2, y: foot + s), stage.box(last - first + 34 * s, 2.4 * s), opacity: 0.9)
        func flicker(_ until: Int, _ number: Int) -> [SceneKey] {
            let turns = min(9, max(1, until / 170))
            return (0..<turns).map { SceneKey($0 * until / turns..<($0 + 1) * until / turns,
                stretch: .by(($0 + number).isMultiple(of: 2) ? 0.86 : 1.08, ($0 + number).isMultiple(of: 2) ? 1.14 : 0.92), angle: ($0 + number).isMultiple(of: 2) ? 5 : -5) }
        }
        for (number, beat) in beats.enumerated() {
            let x = spots[number], tall = stage.this("tall", number, 10...16) * s, out = max(30, beat.time.lowerBound), wick = CGPoint(x: x, y: foot - tall)
            pass.draw(SungShape.candle, main, CGPoint(x: x, y: foot), stage.box(wide, tall), keys: [SceneKey(out..<out + 160, hex: "#A08E74")], anchor: 2)
            pass.draw(.disc, accent, CGPoint(x: x, y: wick.y - 5 * s), stage.box(34 * s, 34 * s), during: 0..<out, opacity: 0.6, blur: 7 * s, fade: (0, 40), layer: 1)
            pass.draw(SungShape.flame, accent, CGPoint(x: x, y: wick.y + s), stage.box(wide * 0.86, 13 * s), during: 0..<out, keys: flicker(out, number), fade: (0, 30), anchor: 2)
            pass.draw(SungShape.flame, light, CGPoint(x: x, y: wick.y + 0.4 * s), stage.box(wide * 0.44, 7 * s), during: 0..<out, keys: flicker(out, number), fade: (0, 30), anchor: 2, layer: 1)
            pass.draw(SungShape.wisp, "#C9CDD6", CGPoint(x: x, y: wick.y - 6 * s), stage.box(6 * s, 16 * s), during: span(out, min(end, out + 1_000)),
                to: CGPoint(x: x + stage.this("away", number, -8...8) * s, y: wick.y - 34 * s), opacity: 0.85, blur: 1.2 * s, keys: [SceneKey(out..<out + 1_000, opacity: 0.1, stretch: .by(1.8, 1.5))], fade: (20, 400))
        }
        // Many more are far away, and go out one after the other too.
        let far = pass.count(20, atLeast: 6), width = stage.line.width + 180 * s
        for number in 0..<far {
            let x = stage.place(number, of: far, stage.line.midX - width / 2, stage.line.midX + width / 2) + stage.this("far.x", number, -8...8) * s,
                y = foot - stage.this("far.y", number, 26...52) * s, out = max(30, end * (number + 1) / (far + 1))
            pass.draw(.disc, accent, CGPoint(x: x, y: y), stage.box(9 * s, 9 * s), during: 0..<out, opacity: 0.5, blur: 2.6 * s, fade: (0, 200), layer: 2)
            pass.draw(SungShape.flame, light, CGPoint(x: x, y: y + 2 * s), stage.box(2.6 * s, 5.6 * s), during: 0..<out, opacity: 0.9, fade: (0, 120), anchor: 2, layer: 2)
        }
    }

    private static func gates(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, end = stage.durationMs, line = stage.line, center = CGPoint(x: line.midX, y: line.midY - 4 * s), wide = max(line.width * 1.5, 420 * s), high = max(line.height * 2.6, wide * 0.34)
        let way = 2_600, usual = 5 * pass.detail.actors * min(1.6, stage.part.density), every = max(way / max(2, Int(usual.rounded())), (end + way) / 40), births = Array(stride(from: -way + every / 2, to: end - 60, by: every))
        /// Slow far away and quick when it is near, as it is when somebody walks through them.
        func size(_ share: Double) -> Double { 0.09 * pow(14, share) }
        pass.draw(.disc, accent, center, stage.box(wide * 0.9, high * 1.1), opacity: 0.55, blur: 10 * s)
        pass.draw(.disc, light, center, stage.box(wide * 0.16, high * 0.3), opacity: 0.75, blur: 9 * s, layer: 1)
        pass.draw(SungShape.stage, accent, CGPoint(x: center.x, y: center.y + high * 0.42), stage.box(wide * 0.8, high * 0.3), opacity: 0.5, blur: 4 * s, layer: 1)
        // The nearest one last, so it is in front.
        for (number, birth) in births.enumerated().reversed() {
            let first = max(0, birth), last = min(end, birth + way), base = size(Double(first - birth) / Double(way)), steps = 6
            let keys = (1...steps).compactMap { step -> SceneKey? in
                let from = max(first, birth + way * (step - 1) / steps), to = birth + way * step / steps
                return to > first && from < last ? SceneKey(from..<max(to, from + 10), opacity: step < 2 ? 0.7 : step == steps ? 0.06 : 0.92, zoom: size(Double(step) / Double(steps)) / base) : nil
            }
            let share = Double(first - birth) / Double(way), start = share < 0.05 ? 0.2 : share > 0.84 ? 0.4 : 0.85, fade = (in: birth < 0 ? 0 : 260, out: 60), box = stage.box(wide * base, high * base)
            pass.draw(SungShape.gate, accent, CGPoint(x: center.x + 1.4 * s, y: center.y + 1.8 * s), box, during: span(first, last), opacity: start * 0.8, keys: keys, fade: fade, layer: number.isMultiple(of: 2) ? 1 : 2)
            pass.draw(SungShape.gate, main, center, box, during: span(first, last), opacity: start, keys: keys, fade: fade)
        }
        for (number, beat) in pass.beats(atMost: 18).enumerated() {
            let start = beat.time.lowerBound, right = !number.isMultiple(of: 2), at = CGPoint(x: center.x + (right ? 1 : -1) * wide * 0.36, y: line.maxY + 6 * s)
            pass.draw(.disc, light, at, stage.box(30 * s, 30 * s), during: start..<max(start + 360, beat.time.upperBound), opacity: 0.8, blur: 6 * s, fade: (40, 260), layer: 1)
            pass.draw(.lantern, light, at, stage.box(9 * s, 13 * s), during: start..<max(start + 360, beat.time.upperBound), opacity: 0.95, fade: (40, 260), layer: 2)
        }
    }

    // MARK: Old Japan

    private static func clouds(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, end = stage.durationMs, line = stage.line, bands = pass.count(6, atLeast: 3), long = max(200 * s, line.width * 0.62)
        for number in 0..<bands {
            let isLow = !number.isMultiple(of: 2), row = Double(number / 2), y = isLow ? line.maxY + (2 + 15 * row) * s : line.minY - (2 + 15 * row) * s,
                wide = long * stage.this("wide", number, 0.8...1.2), art = SungShape.clouds(number), high = wide * art.height / art.width * 0.62
            let x = line.midX + [-0.34, 0.36, 0.3, -0.38, -0.02, 0.06][number % 6] * line.width, away = (isLow ? -1 : 1) * Double(end) / 1_000 * stage.this("speed", number, 6...11) * s,
                at = CGPoint(x: x - away / 2, y: y), far = CGPoint(x: x + away / 2, y: y)
            pass.draw(art, "#6E4B12", CGPoint(x: at.x, y: at.y + 2 * s), stage.box(wide, high), to: CGPoint(x: far.x, y: far.y + 2 * s), opacity: 0.6, layer: 1)
            pass.draw(art, number % 3 == 2 ? accent : main, at, stage.box(wide, high), to: far, opacity: 0.93)
            pass.draw(art, light, CGPoint(x: at.x, y: at.y - 0.8 * s), stage.box(wide * 0.94, high * 0.5), to: CGPoint(x: far.x, y: far.y - 0.8 * s), opacity: 0.3, layer: 1)
        }
        // Gold leaf shines for each syllable.
        for (number, beat) in pass.beats(atMost: 24).enumerated() {
            let start = beat.time.lowerBound, isLow = !number.isMultiple(of: 2),
                at = CGPoint(x: beat.center.x + stage.this("leaf", number, -16...16) * s, y: isLow ? line.maxY + stage.this("leaf.y", number, 4...20) * s : line.minY - stage.this("leaf.y", number, 4...20) * s)
            pass.draw(.disc, light, at, stage.box(70 * s, 20 * s), during: start..<max(start + 420, beat.time.upperBound), opacity: 0.75, blur: 6 * s, fade: (80, 280), layer: 1)
            pass.draw(.glint, light, at, stage.box(12 * s, 12 * s), during: start..<start + 520,
                keys: [SceneKey(start..<start + 180, zoom: 1.5, angle: 45), SceneKey(start + 180..<start + 520, zoom: 0.2, angle: 90)], fade: (20, 120), layer: 2)
        }
        for number in 0..<pass.count(22, atLeast: 6) {
            let at = CGPoint(x: line.minX + stage.this("fleck", number, -0.05...1.05) * line.width, y: line.midY + stage.this("fleck.y", number, -1...1) * (line.height / 2 + 26 * s)), size = stage.this("fleck.size", number, 2...5) * s
            pass.draw(.crystal, number.isMultiple(of: 2) ? accent : main, at, stage.box(size, size),
                to: CGPoint(x: at.x + stage.this("fleck.x", number, -10...22) * s, y: at.y + stage.this("fleck.fall", number, 4...18) * s), opacity: 0.85,
                angle: stage.this("fleck.turn", number, 0...90), keys: [SceneKey(0..<end, angle: stage.this("fleck.turn", number, 0...90) + 140)], layer: 2)
        }
    }

    // MARK: Stage, Game & Everyday

    private static func tiles(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, end = stage.durationMs, beats = pass.beats(atMost: 30), spots = spots(beats, stage), wide = max(9 * s, gap(spots, usual: 58 * s)), colors = [main, accent, light], middle = stage.line.midX
        let far = stage.line.maxY + 9 * s, near = far + 15 * s, deep = near + 21 * s
        pass.draw(.slab, "#0A0716", CGPoint(x: middle, y: far - 7 * s), stage.box(((spots.last ?? 0) - (spots.first ?? 0) + wide) * 1.2 + 24 * s, 44 * s), opacity: 0.72, anchor: 8)
        for (number, beat) in beats.enumerated() {
            let start = beat.time.lowerBound, x = spots[number], own = colors[number % 3], other = colors[(number + 1) % 3]
            /// The rows in front are wider, so their tiles are further from the middle.
            func tile(_ y: Double, _ grow: Double, _ high: Double, _ hex: String, _ layer: Int,
                _ lit: [SceneKey]) { pass.draw(.facet, hex, CGPoint(x: middle + (x - middle) * grow, y: y), stage.box(wide * grow * 0.9, high * s), opacity: 0.28, keys: lit, layer: layer) }
            func switches(_ peak: Double, _ late: Int) -> [SceneKey] {
                var keys = [SceneKey(start + late..<start + late + 30, opacity: peak)]
                // The color of a tile goes on with the next syllables.
                for step in 1...2 where number + step < beats.count { keys.append(SceneKey(beats[number + step].time.lowerBound + late..<beats[number + step].time.lowerBound + late + 40,
                    opacity: peak * (step == 1 ? 0.62 : 0.34), hex: colors[(number + step) % 3])) }
                return keys
            }
            tile(far, 1, 12, own, 0, switches(1, 0))
            tile(near, 1.08, 16, other, 1, switches(0.85, 40))
            tile(deep, 1.18, 21, own, 2, switches(0.6, 80))
            pass.draw(.disc, own, CGPoint(x: x, y: far), stage.box(wide * 1.7, 40 * s), during: start..<max(start + 260, beat.time.upperBound), opacity: 0.75, blur: 7 * s, fade: (20, 200), layer: 1)
            pass.draw(.beam, own, CGPoint(x: x, y: far + 6 * s), stage.box(wide * 1.1, stage.line.height + 30 * s), during: start..<max(start + 260, beat.time.upperBound), opacity: 0.42,
                blur: 3 * s, angle: 180, fade: (20, 220), anchor: 8, layer: 2)
        }
        for number in 0..<pass.count(6, atLeast: 2) {
            let x = stage.place(number, of: 6, stage.line.minX, stage.line.maxX), step = max(200, end / 8)
            pass.draw(.disc, colors[number % 3], CGPoint(x: x, y: deep + 9 * s), stage.box(5 * s, 3 * s), opacity: 0.4, blur: s,
                keys: (0..<8).map { SceneKey($0 * step..<$0 * step + 60, opacity: ($0 + number).isMultiple(of: 2) ? 0.95 : 0.3) }, layer: 2)
        }
    }

    private static func highway(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, end = stage.durationMs, line = stage.line, beats = pass.beats(atMost: 36), spots = spots(beats, stage), hasRoom = line.minY - stage.screen.minY > 90 * s
        // Above the text, or behind it for a line at the top.
        let hit = hasRoom ? line.minY - 7 * s : line.maxY + 12 * s, top = hasRoom ? max(stage.screen.minY + 4 * s, hit - 118 * s) : line.minY - 14 * s, wide = line.width + 30 * s, tall = hit - top, narrow = 0.16
        guard !beats.isEmpty, tall > 0 else { return }
        let road = SungShape.art([SungShape.poly([(-wide * narrow / 2, -tall / 2), (wide * narrow / 2, -tall / 2), (wide / 2, tall / 2), (-wide / 2, tall / 2)])], side: 600), middle = CGPoint(x: line.midX, y: (hit + top) / 2)
        func far(_ x: Double) -> Double { line.midX + (x - line.midX) * narrow }
        pass.draw(road, "#0A0F1E", middle, stage.box(wide, tall), opacity: 0.66)
        let lanes = pass.count(5, atLeast: 3)
        for lane in 0..<lanes {
            let x = stage.place(lane, of: lanes, line.midX - wide / 2, line.midX + wide / 2), long = hypot(x - far(x), tall)
            pass.draw(.block, main, CGPoint(x: (x + far(x)) / 2, y: middle.y), stage.box(1.1 * s, long), opacity: 0.6, angle: atan2(x - far(x), tall) * 180 / .pi, layer: lane == 0 || lane == lanes - 1 ? 0 : 1)
        }
        pass.draw(.block, main, CGPoint(x: line.midX, y: hit), stage.box(wide, 8 * s), opacity: 0.6, blur: 4 * s, layer: 1)
        pass.draw(.block, light, CGPoint(x: line.midX, y: hit), stage.box(wide, 2.6 * s))
        // A note is on the bar at the moment when its syllable starts.
        let lead = 760, size = stage.box(min(26 * s, max(10 * s, gap(spots, usual: 34 * s) * 0.8)), 8.4 * s)
        for (number, beat) in beats.enumerated() {
            let start = beat.time.lowerBound, x = spots[number], hex = number.isMultiple(of: 2) ? main : accent, first = max(0, start - lead)
            if start - first >= 40 {
                let share = Double(first - start + lead) / Double(lead), small = 0.22 + 0.78 * share, from = CGPoint(x: far(x) + (x - far(x)) * share, y: top + tall * share),
                    full = [SceneKey(first..<start, zoom: 1 / small)], to = CGPoint(x: x, y: hit)
                pass.draw(.bar, hex, from, stage.box(size.width * small, size.height * small), during: first..<start, to: to, keys: full, fade: (share > 0 ? 0 : 120, 0))
                pass.draw(.bar, light, from, stage.box(size.width * 0.5 * small, size.height * 0.36 * small), during: first..<start, to: to, opacity: 0.95, keys: full, fade: (share > 0 ? 0 : 120, 0), layer: 1)
            }
            pass.draw(.disc, hex, CGPoint(x: x, y: hit), stage.box(40 * s, 26 * s), during: start..<start + max(260, min(beat.time.count, 900)), opacity: 0.95, blur: 5 * s, fade: (0, 200))
            pass.draw(.halo, light, CGPoint(x: x, y: hit), stage.box(18 * s, 10 * s), during: start..<start + 300, opacity: 0.95, keys: [SceneKey(start..<start + 300, opacity: 0.05, zoom: 2.8)], fade: (0, 80), layer: 1)
            pass.draw(.glint, light, CGPoint(x: x, y: hit), stage.box(20 * s, 20 * s), during: start..<start + 240,
                keys: [SceneKey(start..<start + 80, zoom: 1.4, angle: 45), SceneKey(start + 80..<start + 240, zoom: 0.2)], fade: (0, 60), layer: 2)
        }
        // Lines on the road come nearer all of the time.
        let bars = max(2, Int(Double(end) / 420 * pass.detail.actors)), every = max(200, end / min(24, bars))
        for number in 0..<min(24, bars) {
            let from = number * every, until = min(end, from + lead)
            guard until - from > 200 else { continue }
            pass.draw(.block, main, CGPoint(x: line.midX, y: top), stage.box(wide * narrow, 0.9 * s), during: span(from, until),
                to: CGPoint(x: line.midX, y: top + tall * Double(until - from) / Double(lead)), opacity: 0.45, keys: [SceneKey(from..<from + lead, stretch: .by(1 / narrow, 1.8))], fade: (80, 60), layer: 2)
        }
    }

    private static func viewfinder(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, end = stage.durationMs, line = stage.line, box = framed(line.insetBy(dx: -44 * s, dy: -25 * s), stage, edge: 6), beats = pass.beats(atMost: 40), arm = min(26 * s, box.height * 0.34)
        for corner in 0..<4 {
            let right = corner % 2 == 1, low = corner > 1, at = CGPoint(x: right ? box.maxX - arm / 2 : box.minX + arm / 2, y: low ? box.maxY - arm / 2 : box.minY + arm / 2)
            pass.draw(.bracket, main, at, stage.box(arm, arm), opacity: 0.95, angle: [0, -90, 90, 180][corner])
        }
        let word = CGPoint(x: box.minX + 37 * s, y: box.minY + 11 * s), blinks = min(16, max(2, end / 500))
        pass.draw(SungShape.rec, main, word, stage.box(24 * s, 24 * s * SungShape.rec.height / SungShape.rec.width), opacity: 0.95)
        pass.draw(.disc, accent, CGPoint(x: box.minX + 14 * s, y: word.y), stage.box(8 * s, 8 * s), keys: (0..<blinks).map { SceneKey($0 * end / blinks..<$0 * end / blinks + 30, opacity: $0.isMultiple(of: 2) ? 1 : 0.08) })
        pass.draw(.disc, accent, CGPoint(x: box.minX + 14 * s, y: word.y), stage.box(17 * s, 17 * s), opacity: 0.7, blur: 3 * s,
            keys: (0..<blinks).map { SceneKey($0 * end / blinks..<$0 * end / blinks + 30, opacity: $0.isMultiple(of: 2) ? 0.7 : 0) }, layer: 1)
        // The battery, and how sharp the picture is.
        pass.draw(.panel(20 * s, 9 * s, edge: 1.2 * s), main, CGPoint(x: box.maxX - 22 * s, y: word.y), opacity: 0.9, layer: 1)
        for cell in 0..<3 { pass.draw(.block, light, CGPoint(x: box.maxX - (28 - 6 * Double(cell)) * s, y: word.y), stage.box(4.2 * s, 5.4 * s), opacity: 0.9,
            keys: cell == 2 ? [SceneKey(end * 2 / 3..<end * 2 / 3 + 40, opacity: 0.15)] : [], layer: 1) }
        for number in 0..<pass.count(17, atLeast: 7) {
            let isLong = number.isMultiple(of: 4), x = stage.place(number, of: pass.count(17, atLeast: 7), line.midX - 60 * s, line.midX + 60 * s)
            pass.draw(.block, main, CGPoint(x: x, y: box.maxY - 6 * s), stage.box(1.1 * s, (isLong ? 8 : 4.6) * s), opacity: 0.75, layer: 2)
        }
        for side in [-1.0, 1] { pass.draw(.block, main, CGPoint(x: box.midX + side * box.width / 6, y: box.midY), stage.box(0.7 * s, box.height), opacity: 0.22, layer: 2) }
        for side in [-1.0, 1] { pass.draw(.block, main, CGPoint(x: box.midX, y: box.midY + side * box.height / 6), stage.box(box.width, 0.7 * s), opacity: 0.22, layer: 2) }
        let spots = spots(beats, stage), wide = min(56 * s, max(30 * s, gap(spots, usual: 60 * s) * 1.1)), size = stage.box(wide, min(line.height + 14 * s, 54 * s))
        for (number, beat) in beats.enumerated() {
            let start = beat.time.lowerBound, last = number + 1 < beats.count ? beats[number + 1].time.lowerBound : end,
                before = number > 0 ? beats[number - 1].center : CGPoint(x: line.midX, y: line.midY), jump = min(90, (last - start) / 2 / 10 * 10)
            guard last - start >= 60 else { continue }
            if number == 0, start >= 60 { pass.draw(SungShape.camera, main, before, stage.box(size.width * 1.5, size.height * 1.3), during: 0..<start, opacity: 0.8, keys: [SceneKey(0..<start, zoom: 0.9)], fade: (100, 0)) }
            pass.draw(SungShape.camera, main, before, size, during: start..<start + jump, to: beat.center, keys: [SceneKey(start..<start + jump, zoom: 1.16)], fade: (0, 0))
            // Sharp: it closes around the syllable and turns green.
            pass.draw(SungShape.camera, main, beat.center, stage.box(size.width * 1.16, size.height * 1.16), during: span(start + jump, last),
                keys: [SceneKey(start + jump..<start + jump + 60, hex: light, zoom: 0.84), SceneKey(start + jump + 60..<start + jump + 130, zoom: 0.9)], fade: (0, number + 1 < beats.count ? 0 : 160))
            pass.draw(.disc, light, CGPoint(x: beat.center.x + size.width * 0.42, y: beat.center.y - size.height * 0.62), stage.box(4 * s, 4 * s), during: span(start + jump, last), fade: (20, 60), layer: 2)
        }
    }

    private static func metro(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, end = stage.durationMs, beats = pass.beats(atMost: 34), spots = spots(beats, stage), y = stage.line.maxY + 13 * s, thick = 5.4 * s, size = min(12 * s, gap(spots, usual: 26 * s) * 0.72)
        guard let first = spots.first, let last = spots.last else { return }
        let left = first - 26 * s, right = last + 26 * s, middle = CGPoint(x: (left + right) / 2, y: y)
        pass.draw(.bar, "#0E1318", middle, stage.box(right - left + 16 * s, thick + 15 * s), opacity: 0.62)
        pass.draw(.bar, "#8A949E", middle, stage.box(right - left, thick), opacity: 0.9)
        for side in [-1.0, 1] { pass.draw(.block, "#8A949E", CGPoint(x: side < 0 ? left : right, y: y), stage.box(2.6 * s, 14 * s), opacity: 0.9, layer: 1) }
        for (number, beat) in beats.enumerated() {
            let start = beat.time.lowerBound, x = spots[number], before = number > 0 ? spots[number - 1] : left, from = number > 0 ? beats[number - 1].time.lowerBound : 0, over = start - from
            // The line gets its color as far as the train has come.
            if over >= 40 { pass.draw(.block, main, CGPoint(x: before, y: y), stage.box(x - before, thick), during: span(from, end),
                keys: [SceneKey(from..<from + 1, stretch: .by(0.02, 1)), SceneKey(from + 1..<start, stretch: .by(1, 1))], fade: (0, 200), anchor: 4) }
        }
        for (number, beat) in beats.enumerated() {
            let start = beat.time.lowerBound, at = CGPoint(x: spots[number], y: y), isLast = number == beats.count - 1, size = isLast || number == 0 ? size * 1.24 : size
            pass.draw(.disc, "#8A949E", at, stage.box(size * 1.36, size * 1.36), during: 0..<max(0, start), fade: (0, 0))
            pass.draw(.disc, accent, at, stage.box(size * 0.86, size * 0.86), during: 0..<max(0, start), fade: (0, 0))
            // Lit, it is a shape of its own, so it stays above the line that has come to it.
            pass.draw(.disc, main, at, stage.box(size * 1.46, size * 1.46), during: span(start, end), keys: [SceneKey(start..<start + 40, zoom: 1.3), SceneKey(start + 40..<start + 200, zoom: 1)], fade: (0, 200))
            pass.draw(.disc, light, at, stage.box(size * 0.86, size * 0.86), during: span(start, end), keys: [SceneKey(start..<start + 40, zoom: 1.3), SceneKey(start + 40..<start + 200, zoom: 1)], fade: (0, 200))
            pass.draw(.disc, light, at, stage.box(size * 3, size * 3), during: start..<max(start + 360, beat.time.upperBound), opacity: 0.8, blur: 4 * s, fade: (20, 260), layer: 1)
            pass.draw(.block, accent, CGPoint(x: at.x, y: y - size * 0.68 - 3.4 * s), stage.box(1.4 * s, 4.4 * s), opacity: 0.7, layer: 2)
            pass.draw(.halo, light, at, stage.box(size * 1.5, size * 1.5), during: start..<start + 360, opacity: 0.9, keys: [SceneKey(start..<start + 360, opacity: 0.05, zoom: 2.4)], fade: (0, 90), layer: 2)
        }
        for number in beats.indices {
            let start = beats[number].time.lowerBound, until = number + 1 < beats.count ? beats[number + 1].time.lowerBound : end, to = number + 1 < beats.count ? spots[number + 1] : right
            if until - start >= 40 { pass.draw(.bar, "#FFFFFF", CGPoint(x: spots[number], y: y), stage.box(17 * s, 6.4 * s), during: span(start, until), to: CGPoint(x: to, y: y), opacity: 1,
                fade: (0, number + 1 < beats.count ? 0 : 160), layer: 1) }
        }
    }

    private static func globe(_ stage: Scene, _ main: String, _ accent: String, _ light: String, _ pass: inout ScenePass) {
        let s = stage.size, end = stage.durationMs, line = stage.line, wide = line.width * 1.24 + 80 * s, floor = line.maxY + 13 * s, middle = line.midX,
            high = max(line.height * 1.5, min(line.height * 2.2 + 58 * s, wide * 0.6, floor - stage.screen.minY - 6 * s))
        let glass = SungShape.dome(wide / s, high / s, half: 1.1), room = SungShape.domeFill(wide / s, high / s), foot = CGPoint(x: middle, y: floor)
        /// How far up the glass is there.
        func roof(_ x: Double) -> Double { let share = min(1, abs(x - middle) / (wide / 2)); return high * (1 - share * share).squareRoot() }
        pass.draw(room, "#16325A", foot, stage.box(wide, high), opacity: 0.34, anchor: 2)
        pass.draw(room, main, foot, stage.box(wide, high), opacity: 0.12, anchor: 2, layer: 1)
        pass.draw(glass, main, foot, stage.box(wide, high), opacity: 0.45, blur: 3 * s, anchor: 2, layer: 1)
        pass.draw(glass, main, foot, stage.box(wide, high), opacity: 0.95, anchor: 2)
        pass.draw(.disc, light, CGPoint(x: middle, y: floor - 1 * s), stage.box(wide * 0.94, 13 * s), opacity: 0.85, blur: 1.4 * s)
        pass.draw(SungShape.base, "#3E2414", CGPoint(x: middle, y: floor + 9 * s), stage.box(wide * 0.98, 13 * s), opacity: 0.95)
        pass.draw(SungShape.base, accent, CGPoint(x: middle, y: floor + 7.4 * s), stage.box(wide * 0.98, 11 * s))
        pass.draw(.block, light, CGPoint(x: middle, y: floor + 4 * s), stage.box(wide * 0.9, 1.2 * s), opacity: 0.4, layer: 2)
        for (number, x) in [-0.36, -0.29].enumerated() {
            let share = middle + x * wide, y = floor - roof(share) * 0.74
            pass.draw(.disc, light, CGPoint(x: share, y: y), stage.box((number == 0 ? 7 : 4) * s, (number == 0 ? 24 : 9) * s), opacity: 0.4, blur: 1.2 * s, angle: -34, layer: 2)
        }
        let flakes = pass.count(30, atLeast: 8), held = stage.beats.filter(\.isHeld)
        for number in 0..<flakes {
            // From top to bottom again and again, each one from a moment of its own, so the snow is there from the start.
            let fall = 3_400 + Int(stage.this("fall", number, 0...1_800)), phase = Int(stage.this("phase", number, 0...1) * Double(fall)),
                x = middle + stage.this("x", number, -0.44...0.44) * wide, tall = roof(x) * 0.94, size = stage.this("size", number, 3...8) * s
            let art = number.isMultiple(of: 3) ? SungShape.flake : .disc, layer = number % 3, drift = stage.this("drift", number, -14...14) * s
            for turn in 0..<2 {
                let from = turn * fall - phase, time = span(max(0, from), min(end, from + fall))
                guard time.count >= 200, from < end else { continue }
                func at(_ ms: Int) -> CGPoint { let share = Double(ms - from) / Double(fall); return CGPoint(x: x + drift * share, y: floor - tall * (1 - share)) }
                let side = art.path == KaraokeSceneArt.disc.path ? size * 0.6 : size * 1.5
                pass.draw(art, light, at(time.lowerBound), stage.box(side, side), during: time, to: at(time.upperBound), opacity: 0.95,
                    keys: art.path == KaraokeSceneArt.disc.path ? [] : [SceneKey(time, angle: number.isMultiple(of: 2) ? 160 : -160)], fade: (from < 0 ? 0 : 200, 200), layer: layer)
            }
        }
        // A held syllable shakes the globe, and the snow goes up in a whirl.
        for (place, beat) in (held.isEmpty ? stage.climaxes : held).prefix(4).enumerated() {
            for number in 0..<pass.count(12, atLeast: 4) {
                let side = number.isMultiple(of: 2) ? -1.0 : 1, x = beat.center.x + side * stage.number("whirl", number, place, 4...40) * s, start = beat.time.lowerBound + number * 30,
                    far = x - side * stage.number("whirl.far", number, place, 20...76) * s, size = stage.number("whirl.size", number, place, 3...6) * s
                pass.draw(.disc, light, CGPoint(x: x, y: floor - 5 * s), stage.box(size, size), during: start..<max(start + 700, beat.time.upperBound),
                    to: CGPoint(x: far, y: floor - roof(far) * stage.number("whirl.high", number, place, 0.4...0.9)), opacity: 0.95, keys: [SceneKey(start..<start + 700, zoom: 1.3)], fade: (60, 300), layer: number % 3 == 0 ? 0 : 2)
            }
        }
    }
}
