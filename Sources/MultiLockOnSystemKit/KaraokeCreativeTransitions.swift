import CoreGraphics
import Foundation

// MARK: - 19u Balloons, flaps, paper, cards and curtains

/// What is on the cards of `cardFlip`.
public enum KaraokeCardFace: String, CaseIterable, Codable, Sendable { case tarot, playingCard }

/// What the stage of `velvetCurtain` has.
public enum KaraokeStageShow: String, CaseIterable, Codable, Sendable { case velvetCurtain, dualSpotlights }

extension KaraokeWholeLineTransition {
    /// Whether every letter or syllable has a way of its own. Nil for a line that moves as one.
    var ownUnit: CascadeUnit? {
        switch self {
        case .cardFlip, .cycloneFunnel: .perSyllable
        case .balloonFloatPop, .splitFlapBoard, .shatterReassembly: .perCharacter
        case .bladeRain, .craneClaw: .perWord
        case .floorUppercut, .lightByLight, .marchingBandSplit, .slotReels, .everyoneBackInside: .perSyllable
        case .hingeUnfold, .crowBurst, .threadDescent, .pipePop: .perCharacter
        default: nil
        }
    }

    /// The ones of 19u.
    var isCreative: Bool { isPaced || self == .paperPlaneFold || self == .velvetCurtain }

    /// Whether its units start one after the other, no matter how many there are.
    var isPaced: Bool { self == .cardFlip || self == .balloonFloatPop || self == .splitFlapBoard }
}

extension KaraokeLineTransitionConfig {
    /// Whether it deals drawings that take turns.
    var dealsDrawings: Bool {
        packEntryTransition != nil || packExitTransition != nil || [entryTransition, exitTransition].contains { kind in
            switch kind {
            case .balloonFloatPop, .cardFlip: true
            case .velvetCurtain: encoreConfetti == true
            default: false
            }
        }
    }
}

/// Original CC0 paths in a box of 100 by 100.
private enum StageShape {
    static let flap = "m 6 0 l 94 0 100 12 100 100 0 100 0 12"
    static let board = "m 8 0 l 92 0 100 8 100 92 92 100 8 100 0 92 0 8"
    /// The nose is at one corner of the box of each part: the lower right one, or the upper right one.
    static let planeLight = "m 100 50 l 0 0 26 50"
    static let planeDark = "m 100 0 l 26 0 0 38 34 16 22 50 48 22"
    static let planeFold = "m 74 0 l 0 0 8 16"
    /// The lines of a sheet that will be folded.
    static let creases = "m 0 49 l 100 49 100 51 0 51 m 49 0 l 51 0 51 100 49 100 m 0 0 l 3 0 50 47 50 51"
    static let card = "m 8 0 l 92 0 b 97 0 100 3 100 6 l 100 94 b 100 97 97 100 92 100 l 8 100 b 3 100 0 97 0 94 l 0 6 b 0 3 3 0 8 0"
    static let frame = "m 0 0 l 100 0 100 100 0 100 0 0 m 5 4 l 5 96 95 96 95 4 5 4"
    /// Sun, moon, eye and star for the one deck. Spade, heart, diamond and club for the other.
    static let arcana = [
        CreativeShape.spark, "m 64 0 b 20 4 4 34 10 60 b 18 94 58 108 88 84 b 54 84 34 62 38 38 b 40 20 50 8 64 0",
        "m 0 50 b 22 12 78 12 100 50 b 78 88 22 88 0 50 m 50 28 b 26 28 26 72 50 72 b 74 72 74 28 50 28 m 50 40 l 60 50 50 60 40 50", IconicShape.glint,
    ]
    static let suits = [
        "m 50 0 b 58 24 100 40 98 66 b 96 86 70 88 58 72 l 66 100 34 100 42 72 b 30 88 4 86 2 66 b 0 40 42 24 50 0", "m 50 100 b 40 74 0 56 2 28 b 4 4 38 -2 50 24 b 62 -2 96 4 98 28 b 100 56 60 74 50 100",
        "m 50 0 b 58 22 72 38 92 50 b 72 62 58 78 50 100 b 42 78 28 62 8 50 b 28 38 42 22 50 0", "m 50 0 b 78 0 80 30 66 42 b 92 34 104 62 86 76 b 72 84 58 76 56 64 l 64 100 36 100 44 64 b 42 76 28 84 14 76 b -4 62 8 34 34 42 b 20 30 22 0 50 0",
    ]
    static let lattice = (0..<3).flatMap { row in (0..<3).map { column in "m \(17 + 33 * column) \(33 * row) l \(33 + 33 * column) \(16 + 33 * row) \(17 + 33 * column) \(32 + 33 * row) \(33 * column) \(16 + 33 * row)" } }.joined(separator: " ")
    static let drape = "m 0 0 l 100 0 100 92 b 94 102 88 102 83 92 b 76 102 70 102 66 92 b 60 102 54 102 50 92 b 44 102 38 102 33 92 b 28 102 22 102 17 92 b 10 102 4 102 0 92"
    /// The dark sides of its folds.
    static let folds = (0..<6).map { "m \($0 * 17) 0 l \($0 * 17 + 6) 0 \($0 * 17 + 5) 94 \($0 * 17 + 1) 96" }.joined(separator: " ")
    static let hem = "m 0 0 l 100 0 100 40 b 94 100 88 100 83 40 b 76 100 70 100 66 40 b 60 100 54 100 50 40 b 44 100 38 100 33 40 b 28 100 22 100 17 40 b 10 100 4 100 0 40"
    static let confetti = [IconicShape.tile, "m 0 0 l 100 30 100 70 0 100 20 50", IconicShape.disc, "m 0 40 b 24 -10 44 -10 54 40 b 62 84 80 84 100 30 l 100 60 b 80 112 56 112 44 60 b 36 20 24 20 0 70"]
}

extension KaraokeLineAnimator {
    /// A letter or syllable on its way, and when.
    private struct StageUnit {
        var box: CGRect
        var window: Range<Int>
    }

    /// Letters that move together because the line has too many of them get one shape for all.
    private func shapeUnits(_ passage: Passage, _ pieces: [KaraokeLineLayout.Piece]) -> [StageUnit] {
        func window(_ place: Int) -> Range<Int> { passage.starts[place]..<(passage.starts[place] + passage.length) }
        guard !detail.hasLetters, passage.spec.shownUnit == .perCharacter else { return passage.units.indices.map { StageUnit(box: passage.units[$0].box, window: window($0)) } }
        return pieces.indices.compactMap { place in
            let own = Set(passage.places[place]).filter(passage.units.indices.contains)
            guard !own.isEmpty else { return nil }
            return StageUnit(box: own.reduce(CGRect.null) { $0.union(passage.units[$1].box) }, window: window(passage.unit(place, passage.lead(place))))
        }
    }

    /// The balloons, flaps, planes, cards and curtains around a line that comes or goes. Nothing is drawn outside of `frame` in time.
    func creativeStage(_ kind: KaraokeWholeLineTransition, _ passage: Passage, frame: CGRect, pieces: [KaraokeLineLayout.Piece], top: Int, limit: Int) -> [KaraokeAnimatedEvent] {
        let config = animation.lineTransition ?? .init(), engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0), isArrival = passage.isArrival
        let first = passage.starts.min() ?? 0, window = first..<(first + passage.length), pass = KaraokeShapePass(durationMs: durationMs, unit: unit, top: top)
        func each(_ draw: (Int, StageUnit, inout KaraokeShapePass) -> Void) -> [KaraokeAnimatedEvent] {
            Self.fitting(shapeUnits(passage, pieces).enumerated().map { place, unit in
                var paint = pass
                draw(place, unit, &paint)
                return paint.events
            }, limit: limit)
        }
        var paint = pass
        switch kind {
        case .balloonFloatPop: return each { floatingBalloon($0, $1, config, engine, isArrival, &$2) }
        case .splitFlapBoard: return each { flaps($0, $1, isArrival, &$2) }
        case .cardFlip: return each { card($0, $1, config, engine, isArrival, &$2) }
        case .paperPlaneFold: paperPlane(window, frame, isArrival, &paint)
        case .velvetCurtain:
            if config.stageShow == .dualSpotlights { spotlights(window, frame, isArrival, &paint) } else { curtain(window, frame, isArrival, &paint) }
            if config.encoreConfetti == true { confetti(window, frame, engine, isArrival, &paint) }
        default: break
        }
        return Array(paint.events.prefix(limit))
    }

    // MARK: Balloons

    /// How far a letter floats: to one side and up, or in from below.
    func balloonDrift(_ place: Int, isArrival: Bool) -> (right: Double, down: Double) {
        var dice = KaraokeDice(seed: seed, syllable: place, particle: isArrival ? -26 : -27)
        return (dice.between(-16, 16) * unit, (isArrival ? dice.between(52, 74) : -dice.between(48, 78)) * unit)
    }

    private func floatingBalloon(_ place: Int, _ unit: StageUnit, _ config: KaraokeLineTransitionConfig, _ engine: KaraokeEffectVariationEngine, _ isArrival: Bool, _ paint: inout KaraokeShapePass) {
        let px = self.unit, box = unit.box, start = unit.window.lowerBound, length = unit.window.count, drift = balloonDrift(place, isArrival: isArrival), home = CGPoint(x: box.midX, y: box.midY)
        let away = CGPoint(x: home.x + drift.right, y: home.y + drift.down), from = isArrival ? away : home, to = isArrival ? home : away, pop = start + length * (isArrival ? 7 : 8) / 100 * 10
        let ink = CreativeShape.party[engine.variantIndex(key: "balloon.ink", count: CreativeShape.party.count, syllable: place)], body = engine.draw(key: "balloon.float", drawings: CreativeShape.balloons, syllable: place), wide = max(box.width, 0.55 * box.height) * 1.45, tall = max(wide * 1.1, box.height * 1.05)
        let long = pop - start, air = start..<pop, sway = "\\t(0,\(long / 2),\\frz7)\\t(\(long / 2),\(long),\\frz-5)"
        func size(_ share: Double) -> String { "\\fscx\(Self.pixels(wide * share))\\fscy\(Self.pixels(tall * share))" }
        let breath = "\\t(0,\(long / 4),\(size(1.1)))\\t(\(long / 4),\(long / 2),\(size(1)))", edge = "\\bord\(Self.pixels(0.8 * px))\\3c\(Self.code(ink))"
        paint.draw(body.drawing, ink, air, from, wide * 0.5, tall * 0.5, to: to, alpha: "38", tags: edge + breath + sway, fade: 0)
        let light = CGPoint(x: from.x - 0.24 * wide, y: from.y - 0.22 * tall)
        paint.draw(CreativeShape.gloss, "#FFFFFF", air, light, wide * 0.24, tall * 0.32, to: CGPoint(x: to.x - 0.24 * wide, y: to.y - 0.22 * tall), above: true, alpha: "30", blur: 0.4, tags: sway, fade: 0)
        paint.loose.draw(IconicShape.ring, "#FFFFFF", pop..<(pop + 150), to, wide * 0.8, wide * 0.8, above: true, alpha: "28", blur: 0.6, change: "\\1a&HFF&", zoom: 1.7, fade: 70)
        for i in 0..<3 {
            let isBubble = place % 3 == 1, angle = Double(i) * 2.09 + 0.5
            let card = engine.draw(key: isBubble ? "balloon.bubbles" : "balloon.shreds", drawings: isBubble ? ElementalShape.bubbles : CreativeShape.shreds, syllable: place, particle: i)
            let far = CGPoint(x: to.x + cos(angle) * (wide * 0.6 + 12 * px), y: to.y - sin(angle) * (tall * 0.5 + 8 * px))
            paint.loose.draw(card.drawing, isBubble ? "#FFFFFF" : ink, pop..<(pop + 220), to, 10 * px * card.scale, 8 * px * card.scale, to: far, above: true, tags: card.turn, change: "\\frz160", zoom: 0.5, fade: 100)
        }
        guard config.balloonStrings != false else { return }
        let low = 0.55 * tall
        paint.draw(CreativeShape.string, "#FFFFFF", air, CGPoint(x: from.x, y: from.y + low), 6 * px, 24 * px, to: CGPoint(x: to.x, y: to.y + low), alpha: "38", tags: sway, fade: 0, anchor: 8)
    }

    // MARK: Split flaps

    /// When a flap falls, in shares of the way of its letter. The last one shows the letter.
    static let flapShares = [0.0, 0.32, 0.64, 1.0]

    private func flaps(_ place: Int, _ unit: StageUnit, _ isArrival: Bool, _ paint: inout KaraokeShapePass) {
        let px = self.unit, box = unit.box, start = unit.window.lowerBound, length = unit.window.count, middle = CGPoint(x: box.midX, y: box.midY), wide = box.width + 1.6 * px, tall = box.height + 5 * px
        let hinge = isVertical ? "\\fry" : "\\frx"
        paint.draw(StageShape.board, "#181B22", unit.window, middle, wide, tall, tags: "\\bord\(Self.pixels(0.7 * px))\\3c&H5A4B43&", fade: min(180, length / 3))
        // The upper half falls over the lower one, three times, like the sign in a station.
        for i in 0..<3 {
            let from = start + Int(Double(length) * Self.flapShares[i] / 10) * 10, to = start + Int(Double(length) * Self.flapShares[i + 1] / 10) * 10
            guard to - from >= 20 else { continue }
            paint.draw(StageShape.flap, i.isMultiple(of: 2) ? "#2B303B" : "#232731", from..<to, middle, isVertical ? wide / 2 : wide, isVertical ? tall : tall / 2, above: true, alpha: "18",
                       tags: "\\bord\(Self.pixels(0.5 * px))\\3c&H6B5B50&\\t(0,\(to - from),1.6,\(hinge)\(isVertical ? 176 : -176))", fade: 0, anchor: isVertical ? 4 : 2)
        }
        paint.draw(IconicShape.tile, "#07080B", unit.window, middle, isVertical ? 1.3 * px : wide, isVertical ? tall : 1.3 * px, above: true, alpha: "20", fade: min(180, length / 3))
    }

    // MARK: Paper

    private func paperPlane(_ window: Range<Int>, _ frame: CGRect, _ isArrival: Bool, _ paint: inout KaraokeShapePass) {
        let px = unit, start = window.lowerBound, length = window.count, middle = CGPoint(x: frame.midX, y: frame.midY)
        func at(_ share: Double) -> Int { start + Int(Double(length) * share / 10) * 10 }
        // Up and out of the picture, or down when the line is at the top of it.
        let climbs = frame.midY > canvas.height / 3, rise = (climbs ? -1 : 1) * min(200 * px, 0.32 * canvas.height)
        let outside = isArrival ? CGPoint(x: -70 * px, y: middle.y + rise * 0.8) : CGPoint(x: canvas.width + 70 * px, y: middle.y + rise)
        let sheet = isArrival ? at(0.45)..<window.upperBound : start..<at(0.55), flight = isArrival ? start..<at(0.55) : at(0.45)..<window.upperBound
        let flat = "\\fscx\(Self.pixels(frame.width))\\fscy\(Self.pixels(frame.height))", half = "\\fscx\(Self.pixels(frame.width * 0.9))\\fscy\(Self.pixels(frame.height * 0.6))\\frx58", small = "\\fscx\(Self.pixels(62 * px))\\fscy\(Self.pixels(34 * px))\\frx40\\fry35"
        for (path, ink, alpha) in [(IconicShape.tile, "#FBF6E9", "10"), (StageShape.creases, "#C9BEA5", "50")] {
            let steps = sheet.count, folds = isArrival ? "\(small)\\t(0,\(steps * 45 / 100),\(half))\\t(\(steps * 45 / 100),\(steps * 85 / 100),\(flat)\\frx0\\fry0)\\t(\(steps * 60 / 100),\(steps),\\1a&HFF&\\3a&HFF&)"
                : "\\1a&HFF&\\3a&HFF&\\t(0,\(steps * 25 / 100),\\1a&H\(alpha)&\\3a&H20&)\\t(\(steps * 25 / 100),\(steps * 60 / 100),\(half))\\t(\(steps * 60 / 100),\(steps),\(small))"
            paint.draw(path, ink, sheet, middle, frame.width, frame.height, alpha: alpha, tags: "\\bord\(Self.pixels(0.6 * px))\\3c&H9DB0BC&\(folds)", fade: 0)
        }
        let from = isArrival ? outside : middle, to = isArrival ? middle : outside, turn = -atan2(to.y - from.y, to.x - from.x) * 180 / .pi
        for (path, ink) in [(StageShape.planeDark, "#C5CEDB"), (StageShape.planeLight, "#FFFFFF"), (StageShape.planeFold, "#E3E8F0")] {
            let tilt = "\\frz\(Self.pixels(turn - 5))\\t(0,\(flight.count / 2),\\frz\(Self.pixels(turn + 5)))\\t(\(flight.count / 2),\(flight.count),\\frz\(Self.pixels(turn)))"
            // All three parts turn around the nose, a corner of each, so the plane stays in one piece. A player does not move a drawing to its own corner.
            paint.draw(path, ink, flight, from, 74 * px, 46 * px, to: to, above: true, tags: "\\bord\(Self.pixels(0.7 * px))\\3c&H6E5A4A&\(tilt)", fade: 0, anchor: path == StageShape.planeLight ? 3 : 9)
        }
        for i in 0..<9 {
            let share = Double(i) / 10, passes = flight.lowerBound + Int(Double(flight.count) * share / 10) * 10
            let spot = CGPoint(x: from.x + (to.x - from.x) * share - 34 * px, y: from.y + (to.y - from.y) * share + sin(share * 7) * 5 * px)
            paint.draw(IconicShape.streak, "#FFFFFF", passes..<min(window.upperBound, passes + 260), spot, 13 * px, 2 * px, above: true, alpha: "48", tags: "\\frz\(Self.pixels(turn))", change: "\\1a&HE0&", fade: 80)
        }
        paint.loose.draw(IconicShape.glint, "#FFFFFF", (isArrival ? at(0.45) : at(0.42))..<(isArrival ? at(0.7) : at(0.66)), middle, 30 * px, 30 * px, above: true, blur: 1.4, change: "\\frz45\\1a&HFF&", zoom: 1.7, fade: 80)
    }

    // MARK: Cards

    private func card(_ place: Int, _ unit: StageUnit, _ config: KaraokeLineTransitionConfig, _ engine: KaraokeEffectVariationEngine, _ isArrival: Bool, _ paint: inout KaraokeShapePass) {
        let px = self.unit, box = unit.box, start = unit.window.lowerBound, length = unit.window.count, middle = CGPoint(x: box.midX, y: box.midY), wide = max(box.width + 7 * px, 24 * px), tall = max(box.height + 14 * px, 38 * px)
        func at(_ share: Double) -> Int { start + Int(Double(length) * share / 10) * 10 }
        let half = at(0.5), turns = half - at(0.25), isTarot = config.cardFace != .playingCard, hinge = isVertical ? "\\frx" : "\\fry", gold = "#E9BE58"
        // Half of the turn belongs to one side of the card, and half to the other.
        let shows = "\\t(\(at(0.25) - start),\(half - start),\(hinge)90)", comes = "\(hinge)-90\\t(0,\(turns),\(hinge)0)"
        let back = isArrival ? start..<half : half..<unit.window.upperBound, front = isArrival ? half..<unit.window.upperBound : start..<half, isRed = place.isMultiple(of: 2)
        let backTurn = isArrival ? shows : comes, frontTurn = isArrival ? comes : shows, fade = min(150, length / 5)
        let mark = engine.draw(key: isTarot ? "cards.arcana" : "cards.suits", drawings: isTarot ? StageShape.arcana : StageShape.suits, canMirror: false, maxTilt: 0, syllable: place)
        let suit = isTarot ? gold : mark.variant == 1 || mark.variant == 2 ? "#C8202F" : "#20242C"
        paint.draw(StageShape.card, isTarot ? "#FFF4D6" : "#FFFFFF", front, middle, wide, tall, tags: "\\bord\(Self.pixels(1.2 * px))\\3c\(Self.code(gold))\(frontTurn)", fade: isArrival ? fade : 0)
        paint.draw(StageShape.card, isTarot ? "#2A1B55" : isRed ? "#9E1B32" : "#1D3C78", back, middle, wide, tall, above: true, tags: "\\bord\(Self.pixels(1.2 * px))\\3c\(Self.code(gold))\(backTurn)", fade: isArrival ? 0 : fade)
        paint.draw(isTarot ? mark.drawing : StageShape.lattice, gold, back, middle, isTarot ? min(wide * 0.6, 22 * px) : wide * 0.74, isTarot ? min(wide * 0.6, 22 * px) : tall * 0.8, above: true, tags: backTurn, fade: isArrival ? 0 : fade)
        paint.draw(StageShape.frame, isTarot ? gold : suit, front, middle, wide * 0.86, tall * 0.9, alpha: "40", tags: frontTurn, fade: isArrival ? fade : 0)
        // The small mark of a corner is nearer to the edge the more the card turns, so it goes with a shape as large as the card.
        paint.draw(Self.corner(mark.drawing), suit, front, middle, wide * 0.82, tall * 0.84, tags: frontTurn, fade: isArrival ? fade : 0)
        paint.loose.draw(IconicShape.glint, "#FFF9E0", (half - 20)..<min(unit.window.upperBound, half + 160), CGPoint(x: middle.x + wide * 0.36, y: middle.y - tall * 0.36), 12 * px, 12 * px, above: true, blur: 0.6, change: "\\frz60", zoom: 0.3, fade: 60)
    }

    /// A mark in two corners of a card: a quarter as wide, and an eighth as high.
    private static func corner(_ mark: String) -> String {
        func placed(_ left: Double, _ top: Double, isTurned: Bool) -> String {
            var isX = true
            return mark.split(separator: " ").map { word in
                guard let value = Double(word) else { return String(word) }
                defer { isX.toggle() }
                let share = (isTurned ? 100 - value : value) / 100
                return "\(Int((isX ? left + 22 * share : top + 14 * share).rounded()))"
            }.joined(separator: " ")
        }
        return placed(0, 0, isTurned: false) + " " + placed(78, 86, isTurned: true)
    }

    // MARK: The stage

    private func curtain(_ window: Range<Int>, _ frame: CGRect, _ isArrival: Bool, _ paint: inout KaraokeShapePass) {
        let px = unit, wide = frame.width / 2 + 6 * px, bunch = max(26 * px, wide * 0.14), tall = frame.height + 34 * px, y = frame.midY - 3 * px
        // The first moment belongs to the closed curtain. `\move` and `\t` have the same times as the opening of the line behind it.
        let still = Int(Double(window.count) * 0.12 / 10) * 10, moves = isArrival ? still..<window.count : 0..<(window.count - still)
        for side in [-1.0, 1] {
            let edge = frame.midX + side * (frame.width / 2 + 6 * px + bunch * 0.75), closed = CGPoint(x: edge - side * (wide + bunch * 0.75) / 2, y: y), open = CGPoint(x: edge - side * bunch / 2, y: y)
            let from = isArrival ? closed : open, to = isArrival ? open : closed, start = isArrival ? wide + bunch * 0.75 : bunch, end = isArrival ? bunch : wide + bunch * 0.75
            let widens = "\\t(\(moves.lowerBound),\(moves.upperBound),\\fscx\(Self.pixels(end)))"
            for (path, ink, alpha, high) in [(StageShape.drape, "#9C1230", "00", 1.0), (StageShape.folds, "#4E0719", "38", 1.0)] {
                paint.draw(path, ink, window, from, start, tall * high, to: to, above: true, alpha: alpha, tags: "\\bord\(alpha == "00" ? Self.pixels(0.8 * px) : "0")\\3c&H17062E&\(widens)", fade: 90, within: moves)
            }
            let low = CGPoint(x: from.x, y: y + tall / 2 - 4 * px), last = CGPoint(x: to.x, y: y + tall / 2 - 4 * px)
            paint.draw(StageShape.hem, "#F0C25A", window, low, start, 9 * px, to: last, above: true, tags: widens, fade: 90, within: moves)
        }
        // What hangs above them.
        let beam = CGPoint(x: frame.midX, y: y - tall / 2 + 3 * px), wing = frame.width + 2 * bunch + 18 * px
        paint.draw(StageShape.hem, "#7D0D26", window, beam, wing, 20 * px, above: true, tags: "\\bord\(Self.pixels(0.8 * px))\\3c&H5AC2F0&", fade: 90)
        paint.draw(IconicShape.tile, "#F0C25A", window, CGPoint(x: beam.x, y: beam.y - 9 * px), wing, 3 * px, above: true, fade: 90)
        paint.draw(IconicShape.disc, "#FFE9B0", window, CGPoint(x: frame.midX, y: frame.midY + 6 * px), isArrival ? 40 * px : frame.width, frame.height * 1.1, alpha: "A8", blur: 8, tags: "\\t(\(moves.lowerBound),\(moves.upperBound),\\fscx\(Self.pixels(isArrival ? frame.width : 40 * px)))", fade: 120)
    }

    private func spotlights(_ window: Range<Int>, _ frame: CGRect, _ isArrival: Bool, _ paint: inout KaraokeShapePass) {
        let px = unit, length = window.count, reach = frame.height + 150 * px, sweep = min(38, atan2(frame.width * 0.5, reach) * 180 / .pi + 6)
        let beam = "m 44 0 l 56 0 100 100 0 100"
        for side in [-1.0, 1] {
            // From two lamps above the line, across each other, and together in the middle.
            let lamp = CGPoint(x: frame.midX + side * 0.3 * frame.width, y: frame.maxY + 8 * px - reach), ink = side < 0 ? "#7CC8FF" : "#FFB6E6"
            let angles = [-side * sweep, side * sweep * 0.7, side * sweep * 0.55 * -1].map { "\\frz\(Self.pixels($0))" }
            let swing = isArrival ? "\(angles[0])\\t(0,\(length * 45 / 100),\(angles[1]))\\t(\(length * 45 / 100),\(length * 85 / 100),\(angles[2]))" : "\(angles[2])\\t(0,\(length * 45 / 100),\(angles[1]))\\t(\(length * 45 / 100),\(length),\(angles[0]))"
            for (part, alpha, soft) in [(1.0, "A0", 6.0), (0.5, "88", 3.0)] {
                paint.draw(beam, part == 1 ? ink : "#FFFFFF", window, lamp, 96 * px * part, reach, above: true, alpha: alpha, blur: soft, tags: swing, fade: 160, anchor: 8)
            }
            let far = CGPoint(x: frame.midX - side * frame.width * 0.45, y: frame.maxY - 4 * px), near = CGPoint(x: frame.midX + side * frame.width * 0.18, y: frame.maxY - 4 * px)
            paint.draw(IconicShape.disc, ink, window, isArrival ? far : near, 110 * px, 22 * px, to: isArrival ? near : far, alpha: "80", blur: 6, fade: 160)
            paint.draw(IconicShape.glint, "#FFFFFF", window, lamp, 26 * px, 26 * px, above: true, blur: 1.4, change: "\\frz60", zoom: 1.3, fade: 140)
        }
    }

    private func confetti(_ window: Range<Int>, _ frame: CGRect, _ engine: KaraokeEffectVariationEngine, _ isArrival: Bool, _ paint: inout KaraokeShapePass) {
        let px = unit, metals = ["#F6C945", "#E8EDF5", "#FF8FB1", "#8FD3FF"]
        for i in 0..<18 {
            let piece = engine.draw(key: "stage.confetti", drawings: StageShape.confetti, syllable: i), along = (Double(i * 7 % 18) + 0.5) / 18 - 0.5, late = i % 6 * window.count / 14 / 10 * 10
            let from = CGPoint(x: frame.midX + along * frame.width * 1.05, y: frame.minY - 46 * px * piece.spread), to = CGPoint(x: from.x + piece.tilt * px, y: frame.maxY + 26 * px)
            let falls = (window.lowerBound + late)..<window.upperBound, spin = max(80, falls.count / 3)
            paint.loose.draw(piece.drawing, metals[i % 4], falls, from, 8 * px * piece.scale, 5 * px * piece.scale, to: to, above: true, tags: "\(piece.turn)\\t(0,\(spin),\\frx180\\frz60)\\t(\(spin),\(2 * spin),\\frx380\\frz140)\\t(\(2 * spin),\(falls.count),\\frx560\\frz220)", fade: 120)
        }
    }
}
