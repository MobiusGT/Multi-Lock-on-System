import CoreGraphics
import Foundation

// MARK: - 19u Balloons and seven creative effects

/// Original CC0 paths in a box of 100 by 100. Decks have three drawings or more.
enum CreativeShape {
    static let balloons = [
        "m 50 0 b 82 0 98 24 96 48 b 94 74 70 92 54 94 l 60 100 40 100 46 94 b 30 92 6 74 4 48 b 2 24 18 0 50 0",
        "m 50 0 b 78 0 92 20 92 42 b 92 68 68 82 55 94 l 60 100 40 100 45 94 b 32 82 8 68 8 42 b 8 20 22 0 50 0",
        "m 50 0 b 90 2 100 30 98 52 b 94 78 72 90 54 94 l 60 100 40 100 46 94 b 28 90 6 78 2 52 b 0 30 10 2 50 0",
    ]
    /// A window that is mirrored in the rubber.
    static let gloss = "m 8 100 b -8 58 22 8 80 0 b 104 6 96 26 74 34 b 44 44 30 66 26 94 b 22 104 12 106 8 100"
    static let knot = "m 38 0 l 62 0 58 30 100 100 50 82 0 100 42 30"
    /// 20b: it hangs from its upper edge, so it starts at its corner, like the veins below.
    static let string = KaraokeLineAnimator.fromCorner("m 46 0 b 82 22 14 40 50 58 b 80 74 30 84 46 100 l 54 100 b 40 86 92 74 58 56 b 24 38 92 20 54 0")
    static let shreds = [
        "m 0 34 b 22 -8 72 0 100 26 b 82 34 74 58 86 88 b 58 62 34 70 18 100 b 22 76 14 50 0 34", "m 6 0 b 44 10 84 -2 100 40 b 76 40 66 62 70 100 b 44 78 26 60 0 66 b 20 46 18 20 6 0",
        "m 0 60 b 14 20 46 0 96 6 b 74 24 78 46 100 62 b 66 62 40 72 32 100 b 26 76 16 64 0 60", "m 20 0 b 40 26 74 22 100 10 b 84 40 88 70 70 100 b 56 74 30 74 0 84 b 18 60 26 30 20 0",
    ]
    static let veins = [
        ElementalShape.jagged([(0, 38), (22, 52), (40, 34), (62, 60), (80, 46), (100, 62)], 7, upright: false) + " " + ElementalShape.jagged([(40, 34), (48, 12), (58, 0)], 5),
        ElementalShape.jagged([(0, 66), (18, 46), (38, 62), (58, 36), (78, 50), (100, 30)], 7, upright: false) + " " + ElementalShape.jagged([(38, 62), (44, 84), (56, 100)], 5),
        ElementalShape.jagged([(0, 24), (24, 40), (46, 58), (64, 48), (84, 72), (100, 78)], 7, upright: false) + " " + ElementalShape.jagged([(64, 48), (72, 22), (68, 0)], 5),
        ElementalShape.jagged([(0, 52), (26, 30), (44, 44), (66, 24), (86, 40), (100, 20)], 7, upright: false) + " " + ElementalShape.jagged([(44, 44), (38, 72), (48, 100)], 5),
    ].map(KaraokeLineAnimator.fromCorner)
    static let stars = [
        IconicShape.glint, "m 50 0 l 56 44 100 50 56 56 50 100 44 56 0 50 44 44", "m 50 0 l 55 32 72 28 62 44 100 50 62 56 72 72 55 68 50 100 45 68 28 72 38 56 0 50 38 44 28 28 45 32",
    ]
    static let puffs = [
        "m 14 86 b -8 80 -2 50 18 50 b 14 20 48 12 56 32 b 74 16 98 36 86 56 b 108 66 98 94 76 88 b 62 104 28 102 14 86", "m 10 74 b -8 54 14 32 30 42 b 34 10 72 12 74 36 b 100 34 106 70 84 78 b 74 100 48 92 42 84 b 30 96 14 90 10 74",
        "m 20 90 b 0 86 -4 60 14 54 b 6 28 34 18 46 32 b 60 6 92 22 86 46 b 106 54 100 86 78 86 b 64 100 36 100 20 90",
    ]
    /// A stroke of the pen that shows the way of a jump.
    static let hop = "m 78 0 b 20 22 0 62 14 100 l 46 100 b 34 66 48 34 100 18"
    static let scan = (0..<7).map { "m 0 \($0 * 15) l 100 \($0 * 15) 100 \($0 * 15 + 5) 0 \($0 * 15 + 5)" }.joined(separator: " ")
    static let spark = "m 50 0 l 59 30 86 12 70 40 100 50 70 60 88 88 59 70 50 100 41 70 12 88 30 60 0 50 30 40 14 12 41 30"
    /// Of balloons, one after the other.
    static let party = ["#FF4F79", "#FFB02E", "#38BDF8", "#7BD957", "#B06CFF"]
}

/// What a balloon leaves when it pops. The three take turns.
enum KaraokeBalloonBurst: Int, CaseIterable { case shreds, bubbles, comic }

extension KaraokeSignatureFXKind {
    /// What it does to its colors while nobody chose one, in the order of `usualColors`.
    var usualInks: [String] {
        switch self {
        case .balloonInflatePop: [CreativeShape.party[0]]
        case .neonTubeIgnite: ["#FF4FB4"]
        case .kintsugiCrackGlow: ["#1E2B3A", "#F2C14E"]
        case .constellationMap: ["#E8F1FF", "#7FB2FF"]
        case .spectrumBars: ["#25E6FF", "#FF3DC8"]
        case .terminalCursor: ["#4DFF88"]
        case .mercuryDrip: ["#C3CEDB", "#FFFFFF"]
        case .rubberHoseMarch: ["#FFF4DC"]
        default: []
        }
    }

    /// Whether it deals drawings that take turns.
    var dealsDrawings: Bool {
        switch self {
        case .elementalForce, .balloonInflatePop, .kintsugiCrackGlow, .constellationMap, .mercuryDrip, .rubberHoseMarch: true
        default: false
        }
    }
}

extension KaraokeSignatureFX {
    /// The colors of an element or a creative effect, with its own in place of the empty ones.
    public var inks: [String] {
        let usual = kind == .elementalForce ? element.inks : kind.usualInks
        return usual.enumerated().map { place, ink in colors.indices.contains(place) && !colors[place].isEmpty ? colors[place] : ink }
    }
}

// MARK: - The text

extension KaraokeLineAnimator {
    /// When the balloon of a syllable pops: as it ends, and early enough for the shreds to be seen.
    func balloonPop(_ piece: KaraokeLineLayout.Piece) -> Int { max(piece.startCs * 10 + 40, min(piece.endCs * 10, durationMs - 160)) / 10 * 10 }

    /// The color of a balloon: the chosen one, or the next one of the party.
    private func balloonInk(_ fx: KaraokeSignatureFX, _ piece: KaraokeLineLayout.Piece) -> String {
        guard fx.colors.first?.isEmpty != false else { return fx.inks[0] }
        return CreativeShape.party[max(0, pulses.firstIndex { $0.startCs == piece.startCs } ?? piece.syllable) % CreativeShape.party.count]
    }

    /// What a syllable does with one of the creative effects. The shapes around it are in `creativeBeat`.
    func addCreative(_ fx: KaraokeSignatureFX, _ piece: KaraokeLineLayout.Piece, start: Int, end: Int, _ motion: inout Motion) {
        let px = unit, length = end - start, inks = fx.inks
        /// Shares of a time from the start of the syllable on.
        func path(_ span: Int, _ points: [(Double, Double)]) -> KaraokeTrack { course(points.map { (start + Int(Double(span) * $0.0), $0.1) }) }
        switch fx.kind {
        case .balloonInflatePop:
            let pop = balloonPop(piece), peak = fx.value(.stretch) / 100, reveals = fx.option == .colorReveal
            func size(_ share: Double) -> Double { 1 + (peak - 1) * share }
            // Two breaths, each a little too much, and then it is as tight as it gets.
            let breaths = [(0, 1), (0.3, size(0.62)), (0.42, size(0.48)), (0.72, size(0.94)), (0.82, size(0.86)), (1, peak)]
            motion.grow(course(breaths.map { (start + Int(Double(pop - start) * $0.0), $0.1) } + (reveals ? [(pop + 40, 0.9), (pop + 130, 1.05), (pop + 210, 1)] : [])))
            motion.tint = motion.tint.merged(with: course([(start, 0), (start + 30, reveals ? 1 : 0.55), (pop - 10, reveals ? 1 : 0.55), (pop, 0)]), max)
            motion.tintColor = Self.code(balloonInk(fx, piece))
            motion.flash = motion.flash.merged(with: course([(pop - 10, 0), (pop, reveals ? 1 : 0), (pop + 180, 0)]), max)
            if !reveals { motion.show(course([(pop - 10, 1), (pop, 0)])) }
        case .neonTubeIgnite:
            let span = min(220, max(80, length * 6 / 10)), bloom = fx.value(.blur) * px
            let lit = path(span, [(0, 0), (0.14, 0.85), (0.28, 0.05), (0.52, 0.05), (0.62, 0.95), (0.78, 0.25), (1, 1)])
            motion.tint = motion.tint.merged(with: lit.map { 0.78 * (1 - $0) }, max)
            motion.tintColor = "&H40302A&"
            // The edge of an unlit tube still has a little of its color, or nobody could read it.
            motion.glowEdge = motion.glowEdge.merged(with: lit.map { 0.3 + 0.7 * $0 }, max)
            motion.rim = Self.code(inks[0])
            motion.add(\.outline, lit.map { 1.1 * px * $0 })
            var glow = [(start, 0.0), (start + span * 14 / 100, 0.6 * bloom), (start + span * 28 / 100, 0), (start + span * 62 / 100, 0.8 * bloom), (start + span * 78 / 100, 0.2 * bloom), (start + span, bloom)]
            let calm = max(start + span + 60, end)
            if fx.isOn { glow += stride(from: start + span + 70, to: calm, by: 70).prefix(8).enumerated().map { ($0.element, ($0.offset.isMultiple(of: 2) ? 0.5 : 0.85) * bloom) } }
            motion.add(\.blur, course(glow + [(calm + 80, 0.55 * bloom)]))
            motion.flash = motion.flash.merged(with: path(span, [(0.9, 0), (1, 0.85), (1.7, 0)]), max)
        case .kintsugiCrackGlow:
            motion.tint = motion.tint.merged(with: course([(start, 0), (start + 90, 0.9)]), max)
            motion.tintColor = Self.code(inks[0])
            motion.glowEdge = motion.glowEdge.merged(with: course([(start, 0), (start + 120, 1)]), max)
            motion.rim = Self.code(inks[1])
            motion.add(\.blur, course([(start, 0), (start + 120, 2.2 * px), (end + 200, 0.6 * px)]))
        case .terminalCursor:
            motion.tint = motion.tint.merged(with: course([(start - 10, 0.45), (start, 1), (start + 180, 0.65)]), max)
            motion.tintColor = Self.code(inks[0])
            motion.glowEdge = motion.glowEdge.merged(with: course([(start - 10, 0), (start, 1), (start + 220, 0.45)]), max)
            motion.rim = Self.code(inks[0])
            motion.add(\.blur, course([(start - 10, 0), (start, 3 * px), (start + 220, 0.9 * px)]))
            motion.grow(course([(start - 10, 1), (start, 1.16), (start + 80, 1)]))
            if fx.isOn { motion.show(course([(start - 10, 0), (start, 1)])) }
        case .mercuryDrip:
            let sag = max(end, start + 160)
            motion.tint = motion.tint.merged(with: course([(start, 0), (start + 60, 0.88), (sag, 0.88), (sag + 220, 0)]), max)
            motion.tintColor = Self.code(inks[0])
            motion.stretch(course([(start, 1), (sag, 1.05), (sag + 90, 0.97), (sag + 220, 1)]), course([(start, 1), (start + (sag - start) / 2, 1.12), (sag, 1.24), (sag + 90, 0.92), (sag + 220, 1)]))
            motion.press = motion.press.merged(with: course([(start, 0), (sag, 0.12 * fontSize), (sag + 90, -0.03 * fontSize), (sag + 220, 0)]), +)
        case .rubberHoseMarch:
            let span = min(max(length, 220), 420), high = fx.value(.height) * px
            motion.press = motion.press.merged(with: path(span, [(0, 0), (0.12, 0.16 * high), (0.46, -high), (0.76, 0.12 * high), (1, 0)]), +)
            motion.stretch(path(span, [(0, 1), (0.12, 1.16), (0.34, 0.86), (0.52, 1), (0.78, 1.2), (1, 1)]), path(span, [(0, 1), (0.12, 0.8), (0.34, 1.2), (0.52, 1.04), (0.78, 0.78), (1, 1)]))
            motion.add(\.shear, path(span, [(0, 0), (0.3, 0.1), (0.62, -0.08), (1, 0)]))
            // The others keep time with small steps, the closest ones at least.
            guard fx.isOn, let own = pulses.firstIndex(where: { $0.startCs == piece.startCs && $0.center == piece.center }) else { return }
            for place in pulses.indices where place != own && abs(place - own) <= 3 {
                let beat = pulses[place].startCs * 10, step = min(240, max(80, (pulses[place].endCs - pulses[place].startCs) * 10)), small = high * (abs(place - own).isMultiple(of: 2) ? -0.34 : 0.18)
                motion.press = motion.press.merged(with: course([(beat, 0), (beat + step / 2, small), (beat + step, 0)]), +)
            }
        default: break
        }
    }

    // MARK: - The shapes

    /// What is drawn around one syllable, at most 12 shapes, with the most important ones first.
    func creativeBeat(_ fx: KaraokeSignatureFX, _ sung: [KaraokeLineLayout.Piece], _ index: Int, _ engine: KaraokeEffectVariationEngine, _ paint: inout KaraokeShapePass) {
        var stage = KaraokeBeatStage(
            piece: sung[index], index: index, engine: engine, px: fontSize / 40 * fx.value(.size) / 100, isVertical: isVertical, lineEnd: durationMs, inks: fx.inks
        )
        switch fx.kind {
        case .elementalForce:
            stage.density = fx.value(.density) / 100
            elementalBeat(fx.element, stage, &paint)
        case .balloonInflatePop: balloon(fx, stage, &paint)
        case .neonTubeIgnite: neon(stage, &paint)
        case .kintsugiCrackGlow: kintsugi(fx, stage, &paint)
        case .constellationMap: constellation(fx, sung, stage, &paint)
        case .spectrumBars: spectrum(fx, stage, &paint)
        case .terminalCursor: terminal(sung, stage, &paint)
        case .mercuryDrip: mercury(stage, &paint)
        case .rubberHoseMarch: march(stage, &paint)
        default: break
        }
    }

    private func balloon(_ fx: KaraokeSignatureFX, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, ink = balloonInk(fx, s.piece), pop = balloonPop(s.piece), air = s.start..<pop, breath = pop - s.start, peak = fx.value(.stretch) / 100
        let card = s.engine.draw(key: "balloon.body", drawings: CreativeShape.balloons, syllable: s.index), wide = 2 * s.half + 10 * px, tall = max(46 * px, wide * 0.8)
        func blown(_ wide: Double, _ tall: Double) -> String {
            [(0.0, 0.3, 0.62), (0.3, 0.42, 0.48), (0.42, 0.72, 0.94), (0.72, 0.82, 0.86), (0.82, 1, 1)].map { from, to, share in
                let size = 1 + (peak - 1) * share
                return "\\t(\(Int(Double(breath) * from)),\(Int(Double(breath) * to)),\\fscx\(Self.pixels(wide * size))\\fscy\(Self.pixels(tall * size)))"
            }.joined()
        }
        paint.draw(card.drawing, ink, air, s.at(0, -3), wide, tall, alpha: "48", tags: "\\bord\(Self.pixels(0.9 * px))\\3c\(Self.code(ink))\\3a&H20&\(blown(wide, tall))", fade: 0)
        // The light on the rubber gets thinner and brighter until it cannot take any more.
        let light = s.spot(-0.27 * wide, 0.2 * tall), lit = s.spot(-0.27 * wide * peak, 0.24 * tall * peak)
        paint.draw(CreativeShape.gloss, "#FFFFFF", air, light, wide * 0.24, tall * 0.4, to: lit, above: true, alpha: "48", blur: 0.5, tags: blown(wide * 0.24, tall * 0.4) + "\\t(0,\(breath),\\1a&H10&)", fade: 0)
        switch KaraokeBalloonBurst.allCases[s.engine.variantIndex(key: "balloon.burst", count: KaraokeBalloonBurst.allCases.count, syllable: s.index)] {
        case .shreds:
            for i in 0..<7 {
                let shred = s.engine.draw(key: "balloon.shreds", drawings: CreativeShape.shreds, syllable: s.index, particle: i), angle = Double(i) * 0.898 + 0.3, x = cos(angle), y = sin(angle)
                paint.loose.draw(shred.drawing, ink, pop..<(pop + 340), s.spot(x * wide * 0.4, y * tall * 0.4), 15 * px * shred.scale, 11 * px * shred.scale, to: s.spot(x * (wide * 0.75 + 24 * px * shred.spread), y * tall - 16 * px), above: true,
                           tags: "\\frz\(Int(angle * 180 / .pi))", change: "\\frz\(Int(angle * 180 / .pi) + 200)\\fry120", zoom: 0.45, fade: 130)
            }
        case .bubbles:
            for i in 0..<7 {
                let bubble = s.engine.draw(key: "balloon.bubbles", drawings: ElementalShape.bubbles, syllable: s.index, particle: i), angle = Double(i) * 0.898, x = cos(angle), y = sin(angle), size = (7 + Double(i % 3) * 4) * px
                paint.loose.draw(bubble.drawing, i.isMultiple(of: 2) ? "#FFFFFF" : ink, pop..<(pop + 420 + i * 20), s.spot(x * wide * 0.35, y * tall * 0.35), size, size, to: s.spot(x * (wide * 0.7 + 14 * px), y * tall * 0.7 + 16 * px), above: true, alpha: "18", zoom: 1.4, fade: 160)
            }
        case .comic:
            for (i, part) in [1.0, 0.72].enumerated() {
                paint.loose.draw(CreativeShape.spark, i == 0 ? ink : "#FFFFFF", pop..<(pop + 230), s.at(0), wide * part, tall * 1.2 * part, above: i == 1, alpha: i == 0 ? "10" : "38", tags: "\\frz\(card.isMirrored ? 10 : -10)" + (i == 0 ? "\\bord\(Self.pixels(1.4 * px))\\3c&H1A1414&" : ""), zoom: 1.7, fade: 110)
            }
            for i in 0..<5 {
                let angle = Double(i) * 1.257 + 0.5, x = cos(angle), y = sin(angle)
                paint.loose.draw(IconicShape.streak, i.isMultiple(of: 2) ? "#FFE14A" : ink, pop..<(pop + 220), s.spot(x * wide * 0.7, y * tall * 0.7), 16 * px, 4 * px, to: s.spot(x * (wide + 14 * px), y * (tall + 6 * px)), above: true, tags: "\\frz\(Int(angle * 180 / .pi))", zoom: 0.3)
            }
        }
        paint.loose.draw(IconicShape.ring, "#FFFFFF", pop..<(pop + 170), s.at(0), wide * 1.2, tall * 1.2, above: true, alpha: "38", blur: 0.8, change: "\\1a&HFF&", zoom: 1.5, fade: 80)
        paint.draw(CreativeShape.knot, ink, air, s.spot(0, -0.52 * tall - 3 * px), 8 * px, 7 * px, to: s.spot(0, -0.52 * tall * peak - 3 * px), alpha: "20", fade: 0)
        paint.draw(CreativeShape.string, "#FFFFFF", air, s.spot(0, -0.52 * tall - 5 * px), 7 * px, 26 * px, to: s.spot(0, -0.52 * tall * peak - 5 * px), alpha: "40", tags: "\\t(0,\(breath / 2),\\frz8)\\t(\(breath / 2),\(breath),\\frz-8)", fade: 0, anchor: isVertical ? 5 : 8)
    }

    private func neon(_ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, ink = s.inks[0], span = min(220, max(80, s.length * 6 / 10)), lives = s.start..<s.lineEnd
        func at(_ share: Double) -> Int { Int(Double(span) * share) }
        // It flickers twice with the tube, and stays as a soft light on the wall.
        let flicker = "\\1a&HFF&" + [(0, 0.14, "70"), (0.14, 0.28, "F0"), (0.52, 0.62, "58"), (0.62, 0.78, "D8"), (0.78, 1, "50")].map { "\\t(\(at($0.0)),\(at($0.1)),\\1a&H\($0.2)&)" }.joined()
        paint.draw(IconicShape.disc, ink, lives, s.at(0), 2.7 * s.half + 14 * px, 66 * px, blur: 10, tags: "\(flicker)\\t(\(span + 60),\(span + 460),\\1a&HB0&)", fade: 160)
        paint.draw(IconicShape.streak, "#FFFFFF", s.time(at(0.9), 240), s.at(0), 2 * s.half, 5 * px, above: true, alpha: "28", blur: 2, change: "\\1a&HFF&\\fscy0", zoom: nil, fade: 100)
        for side in [-1.0, 1] {
            // The caps of the tube, and the arcs that start it.
            paint.draw(IconicShape.tile, "#39404E", lives, s.spot(side * (s.half + 5 * px), -15 * px), 5 * px, 8 * px, tags: "\\bord\(Self.pixels(0.6 * px))\\3c&HA59A8E&", fade: 160)
            paint.loose.draw(ElementalShape.sparks[(s.index + (side > 0 ? 1 : 0)) % 4], "#FFFFFF", s.time(0, at(0.7)), s.spot(side * (s.half - 4 * px), -14 * px), 16 * px, 9 * px, above: true, blur: 0.6, tags: "\\t(20,30,\\1a&HC0&)\\t(50,60,\\1a&H00&)", fade: 20)
        }
        for i in 0..<5 {
            let side = Double(i) - 2
            paint.loose.draw(IconicShape.glint, i.isMultiple(of: 2) ? "#FFFFFF" : ink, s.time(at(0.6) + i * 14, 300), s.spot(side * s.half * 0.4, 0), 6 * px, 6 * px, to: s.spot(side * (s.half * 0.5 + 9 * px), (abs(side) * -14 + 34) * px), above: true, blur: 0.4, zoom: 0.2)
        }
    }

    private func kintsugi(_ fx: KaraokeSignatureFX, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, gold = s.inks[1], thick = fx.value(.width) / 100, life = s.start..<s.lineEnd, trace = min(420, max(140, s.length))
        for i in 0..<3 {
            let vein = s.engine.draw(key: "kintsugi.veins", drawings: CreativeShape.veins, syllable: s.index, particle: i), wide = 2 * s.half * [0.96, 0.62, 0.54][i], tall = [21.0, 26, 22][i] * px * (0.7 + 0.3 * thick)
            let from = s.spot(-s.half * [0.96, 0.2, 0.9][i], [1.0, -4, 5][i] * px), turn = isVertical ? "\\frz-90" : "\\frz\([0, 12, -16][i])", late = i * trace / 5, window = min(s.start + late, s.lineEnd - 10)..<s.lineEnd
            // The seam is drawn from one end to the other, and stays until the line is gone.
            let traced = "\(turn)\\t(0,\(trace),0.8,\\fscx\(Self.pixels(wide)))"
            if i == 0 { paint.draw(vein.drawing, gold, window, from, 1, tall, above: true, alpha: "50", blur: 3.2, tags: "\(traced)\\t(\(trace),\(trace + 400),\\1a&HA0&)", fade: 200, anchor: 4) }
            paint.draw(vein.drawing, i == 0 ? "#FFF0B8" : gold, window, from, 1, tall, above: true, tags: "\(traced)\\bord\(Self.pixels(0.35 * px * thick))\\3c\(Self.code(gold))", fade: 200, anchor: 4)
        }
        paint.draw(IconicShape.glint, "#FFFBE6", s.time(0, trace), s.spot(-s.half, 2 * px), 17 * px, 17 * px, to: s.spot(s.half, -3 * px), above: true, blur: 1, change: "\\frz90", fade: 90)
        for i in 0..<5 {
            let along = s.some("kintsugi.dust", i, -1, 1) * s.half
            paint.loose.draw(IconicShape.disc, i.isMultiple(of: 2) ? gold : "#FFF0B8", s.time(40 + i * trace / 6, 420), s.spot(along, -4 * px), 3 * px, 3 * px, to: s.spot(along + s.some("kintsugi.blow", i, -14, 14) * px, 26 * px), above: true, blur: 0.4, zoom: 0.3, fade: 160)
        }
        paint.draw(IconicShape.disc, gold, life, s.at(0, -2), 2.3 * s.half, 34 * px, alpha: "C8", blur: 8, fade: 200)
    }

    /// Where the star of a syllable is: above the line and below it in turns.
    private func star(_ sung: [KaraokeLineLayout.Piece], _ place: Int, _ s: KaraokeBeatStage) -> CGPoint {
        let away = (place.isMultiple(of: 2) ? 29 : -26) * s.px + s.engine.sample(key: "constellation.star", syllable: place, low: -5, high: 5) * s.px, center = sung[place].center
        return isVertical ? CGPoint(x: center.x + away, y: center.y) : CGPoint(x: center.x, y: center.y - away)
    }

    private func constellation(_ fx: KaraokeSignatureFX, _ sung: [KaraokeLineLayout.Piece], _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, own = star(sung, s.index, s), stays = fx.isOn ? s.start..<s.lineEnd : s.time(0, s.length + 700)
        let card = s.engine.draw(key: "constellation.stars", drawings: CreativeShape.stars, maxTilt: 24, syllable: s.index), size = 19 * px * card.scale
        paint.draw(IconicShape.disc, s.inks[1], stays, own, 5 * px, 5 * px, above: true, alpha: "30", blur: 5, tags: "\\t(0,110,\\fscx\(Self.pixels(30 * px))\\fscy\(Self.pixels(30 * px)))\\t(110,420,\\fscx\(Self.pixels(17 * px))\\fscy\(Self.pixels(17 * px)))", fade: 220)
        paint.draw(card.drawing, s.inks[0], stays, own, 2 * px, 2 * px, above: true, blur: 0.3, tags: "\\frz\(Self.pixels(card.tilt))\\t(0,110,\\fscx\(Self.pixels(1.5 * size))\\fscy\(Self.pixels(1.5 * size)))\\t(110,300,\\fscx\(Self.pixels(size))\\fscy\(Self.pixels(size)))", fade: 220)
        if s.index > 0 {
            let before = sung[s.index - 1].center, last = star(sung, s.index - 1, s), dx = own.x - last.x, dy = own.y - last.y, far = hypot(dx, dy)
            // Rows are pictures of their own.
            if abs(isVertical ? before.x - s.piece.center.x : before.y - s.piece.center.y) < fontSize / 2, far > 1 {
                let turn = "\\frz\(Self.pixels(-atan2(dy, dx) * 180 / .pi))\\t(0,130,\\fscx\(Self.pixels(far)))"
                paint.draw(IconicShape.tile, s.inks[1], stays, last, 1, 3.4 * px, above: true, alpha: "70", blur: 2, tags: turn, fade: 220, anchor: 4)
                paint.draw(IconicShape.tile, s.inks[0], stays, last, 1, 1.1 * px, above: true, alpha: "20", tags: turn, fade: 220, anchor: 4)
            }
        }
        for i in 0..<6 {
            // Stars that belong to no picture.
            let spot = s.spot(s.some("constellation.along", i, -1.3, 1.3) * s.half, s.some("constellation.away", i, 16, 46) * (i.isMultiple(of: 2) ? 1 : -1) * px), tiny = s.some("constellation.size", i, 3, 7) * px
            paint.loose.draw(CreativeShape.stars[i % 3], i % 3 == 0 ? s.inks[1] : s.inks[0], s.time(i * 40, 620), spot, tiny, tiny, alpha: "28", blur: 0.3, tags: "\\t(0,150,\\1a&HA0&)\\t(150,300,\\1a&H10&)\\t(300,460,\\1a&HB0&)", change: "\\frz40", fade: 150)
        }
    }

    /// How high the bars of a syllable are, in steps of a twelfth of a second. They follow the sound when the animation listens to it.
    /// Otherwise they swing, with a hit on every other step.
    private func levels(_ s: KaraokeBeatStage, bar: Int, of bars: Int) -> [Double] {
        let step = 80, count = min(9, max(3, (s.length + 120) / step)), listens = animation.audioReactive?.targets.contains(.particles) == true
        return (0..<count).map { number in
            let from = s.start + number * step, wave = abs(sin(.pi * (Double(number) * 0.5 + Double(bar) * 0.41 + Double(s.index % 4) * 0.23 + 0.18)))
            let shape = 0.62 + 0.38 * cos(.pi * (Double(bar) / Double(max(1, bars - 1)) - 0.5))
            if listens {
                let heard = sound?.level(fromMs: from, toMs: from + step) ?? level(of: s.piece)
                return min(1, max(0.08, (0.72 * heard.loudness + 0.28 * heard.accent) * (0.55 + 0.45 * wave) * (0.7 + 0.3 * shape) * 1.25))
            }
            return min(1, max(0.12, (0.28 + 0.72 * wave) * shape * (number.isMultiple(of: 2) ? 1 : 0.72)))
        }
    }

    private func spectrum(_ fx: KaraokeSignatureFX, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, bars = Int(fx.value(.count)), room = 2 * s.half / Double(bars), thick = room * 0.68, high = 62 * px, foot = -22 * px
        for bar in 0..<bars {
            let along = -s.half + room * (Double(bar) + 0.5), heights = levels(s, bar: bar, of: bars), life = s.time(0, heights.count * 80 + 120), spot = s.spot(along, foot)
            func size(_ share: Double) -> String { isVertical ? "\\fscx\(Self.pixels(high * share))" : "\\fscy\(Self.pixels(high * share))" }
            let dance = heights.enumerated().map { "\\t(\($0.offset * 80),\($0.offset * 80 + 80),\(size($0.element)))" }.joined() + "\\t(\(heights.count * 80),\(heights.count * 80 + 120),\(size(0.02)))"
            paint.draw(IconicShape.tile, s.inks[0], life, spot, isVertical ? 1 : thick, isVertical ? thick : 1, alpha: "30", tags: "\(dance)\\t(0,\(life.count),\\1c\(Self.code(s.inks[1])))", fade: 90, anchor: isVertical ? 4 : 2)
            guard let peak = heights.max(), let when = heights.firstIndex(of: peak) else { continue }
            if fx.isOn {
                // As on a shiny floor.
                let floor = dance.replacing(isVertical ? "\\fscx" : "\\fscy", with: "\\blur0.6\(isVertical ? "\\fscx" : "\\fscy")")
                paint.draw(IconicShape.tile, s.inks[0], life, s.spot(along, foot - 2 * px), isVertical ? 1 : thick, isVertical ? thick : 1, alpha: "B0", tags: floor, fade: 90, anchor: isVertical ? 6 : 8)
            } else {
                // What the highest level leaves behind sinks slowly.
                let top = foot + high * peak + 4 * px
                paint.draw(IconicShape.tile, s.inks[1], s.time(when * 80 + 70, 380), s.spot(along, top), isVertical ? 2.4 * px : thick, isVertical ? thick : 2.4 * px, to: s.spot(along, foot + high * peak * 0.35), alpha: "18", fade: 150)
            }
        }
    }

    private func terminal(_ sung: [KaraokeLineLayout.Piece], _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, ink = s.inks[0], tall = 34 * px, next = sung.indices.contains(s.index + 1) ? max(s.start + 40, sung[s.index + 1].startCs * 10) : min(s.lineEnd, s.end + 640)
        func block(_ along: Double, _ away: Double) -> (Double, Double) { isVertical ? (away, along) : (along, away) }
        let whole = block(2 * s.half + 4 * px, tall), cursor = block(9 * px, 28 * px)
        // It stamps the syllable, and waits behind it.
        paint.draw(IconicShape.tile, ink, s.time(-20, 110), s.spot(0, 0), whole.0, whole.1, above: true, alpha: "10", blur: 0.6, change: "\\1a&HF0&", fade: 30)
        let blinks = stride(from: 150, to: next - s.start, by: 300).prefix(6).map { "\\t(\($0),\($0 + 10),\\1a&HFF&)\\t(\($0 + 140),\($0 + 150),\\1a&H00&)" }.joined()
        paint.draw(IconicShape.tile, ink, s.start..<next, s.spot(s.half + 8 * px, -1 * px), cursor.0, cursor.1, above: true, tags: "\\bord\(Self.pixels(1.2 * px))\\3c\(Self.code(ink))\\3a&HA0&\(Self.blurTag(1.4 * px))\(blinks)", fade: 0)
        paint.draw(CreativeShape.scan, ink, s.time(0, s.length + 260), s.at(0), whole.0 + 12 * px, whole.1 + 8 * px, alpha: "A0", blur: 0.5, change: "\\1a&HE8&", fade: 180)
        paint.draw(IconicShape.tile, ink, s.time(0, s.length + 260), s.at(0), whole.0 + 10 * px, whole.1 + 4 * px, alpha: "B8", blur: 9, fade: 200)
        for i in 0..<6 {
            let along = (Double(i) / 5 - 0.5) * 2 * s.half, bit = s.some("terminal.bits", i, 2.4, 5) * px
            paint.loose.draw(IconicShape.tile, i % 3 == 0 ? "#FFFFFF" : ink, s.time(i * 25, 260), s.spot(along, (i.isMultiple(of: 2) ? 20 : -20) * px), bit, bit, to: s.spot(along, (i.isMultiple(of: 2) ? 38 : -34) * px), above: true, alpha: "20", fade: 90)
        }
    }

    private func mercury(_ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, silver = s.inks[0], shine = s.inks[1], foot = -15 * px, hangs = max(160, s.length * 7 / 10)
        for i in 0..<3 {
            let card = s.engine.draw(key: "mercury.drops", drawings: ElementalShape.drops, canMirror: false, maxTilt: 0, syllable: s.index, particle: i), along = s.half * [0.1, -0.62, 0.66][i] + s.some("mercury.along", i, -5, 5) * px
            let wide = [10.0, 7.5, 6][i] * px * card.scale, tall = wide * 1.5, late = [0, 70, 130][i], breaks = late + hangs, deep = foot - tall * 0.9
            // It grows on the lower edge of the letters, gets a neck, and lets go.
            paint.draw(card.drawing, silver, s.time(late, hangs), s.spot(along, foot), wide * 0.5, 2 * px, to: s.spot(along, foot - 3 * px), above: true, tags: "\\bord\(Self.pixels(0.5 * px))\\3c&H5B5048&\\t(0,\(hangs),1.8,\\fscx\(Self.pixels(wide))\\fscy\(Self.pixels(tall * 1.35)))", fade: 0, anchor: isVertical ? 5 : 8)
            paint.loose.draw(card.drawing, silver, s.time(breaks, 340), s.spot(along, deep), wide, tall, to: s.spot(along, deep - 62 * px), above: true, tags: "\\bord\(Self.pixels(0.5 * px))\\3c&H5B5048&", change: "\\fscx\(Self.pixels(wide * 0.8))\\fscy\(Self.pixels(tall * 1.2))", fade: 90)
            paint.loose.draw(IconicShape.disc, shine, s.time(breaks, 340), s.spot(along - wide * 0.16, deep - tall * 0.12), wide * 0.26, tall * 0.26, to: s.spot(along - wide * 0.16, deep - 62 * px), above: true, blur: 0.3, fade: 90)
        }
        paint.draw(IconicShape.streak, shine, s.time(0, max(200, s.length)), s.spot(-0.7 * s.half, 9 * px), s.half * 0.7, 3.4 * px, to: s.spot(0.7 * s.half, 9 * px), above: true, alpha: "40", blur: 1, fade: 120)
        paint.draw(IconicShape.ring, silver, s.time(hangs + 330, 360), s.spot(s.half * 0.1, foot - 76 * px), 9 * px, 3 * px, above: true, alpha: "20", change: "\\1a&HFF&", zoom: 4, fade: 140)
        paint.draw(IconicShape.disc, silver, s.time(0, s.length + 200), s.at(0, -15), 1.9 * s.half, 8 * px, alpha: "58", blur: 3, fade: 200)
    }

    private func march(_ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, ink = s.inks[0], span = min(max(s.length, 220), 420), lands = span * 74 / 100, edge = "\\bord\(Self.pixels(1.3 * px))\\3c&H1C1A18&"
        for i in 0..<4 {
            let puff = s.engine.draw(key: "march.puffs", drawings: CreativeShape.puffs, maxTilt: 10, syllable: s.index, particle: i), side = i.isMultiple(of: 2) ? 1.0 : -1, size = (i < 2 ? 15.0 : 10) * px * puff.scale
            paint.loose.draw(puff.drawing, ink, s.time(i < 2 ? lands : lands + 30, 300), s.spot(side * s.half * 0.7, -19 * px), size, size * 0.8, to: s.spot(side * (s.half + (i < 2 ? 22 : 10) * px * puff.spread), (i < 2 ? -17 : -6) * px), above: true, tags: edge + puff.turn, zoom: 1.35, fade: 130)
        }
        paint.draw(IconicShape.disc, "#1C1A18", s.time(0, span + 80), s.at(0, -23), 1.9 * s.half, 7 * px, alpha: "78", blur: 1.6, tags: "\\t(0,\(span * 46 / 100),\\fscx\(Self.pixels(1.1 * s.half))\\1a&HA8&)\\t(\(span * 46 / 100),\(lands),\\fscx\(Self.pixels(2.1 * s.half))\\1a&H68&)", fade: 90)
        for side in [-1.0, 1] {
            // Two strokes that show how it jumped, and two when it lands.
            paint.draw(CreativeShape.hop, ink, s.time(span / 10, span / 2), s.spot(side * (s.half + 8 * px), -10 * px), 11 * px, 20 * px, to: s.spot(side * (s.half + 9 * px), 2 * px), above: true, tags: edge + (side > 0 ? "\\fry180" : ""), fade: 90)
            paint.draw(IconicShape.streak, ink, s.time(lands, 180), s.spot(side * (s.half + 6 * px), 8 * px), 12 * px, 4 * px, to: s.spot(side * (s.half + 18 * px), 15 * px), above: true, tags: edge + "\\frz\(side > 0 ? 30 : 150)", zoom: 0.4)
        }
        for i in 0..<2 {
            paint.loose.draw(CreativeShape.stars[(s.index + i) % 3], "#FFD84A", s.time(lands + i * 40, 280), s.at(Double(i * 20 - 10), 24), 5 * px, 5 * px, to: s.at(Double(i * 36 - 18), 38), above: true, tags: edge, change: "\\frz120", zoom: 2.2, fade: 110)
        }
    }
}
