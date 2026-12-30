import CoreGraphics
import Foundation

// MARK: - 20f Original CC0 vector shapes for Two-Line Handoffs (H1–H22)

/// Vector shapes (`0...100` coordinate space, `\an5`-centered) used by `H1`–`H22`.
/// All digits for `H19` **Worldline Shift** are pure `\p1` 7-segment vector paths — never system fonts.
enum KaraokeHandoffShape {
    static let bar = "m 0 38 l 100 38 100 62 0 62"
    /// 20n-QA2: the same drawings from their own corners. libass puts the middle of a drawing on its place and leaves out the empty
    /// room before it, so one that starts at 0, 38 stands too low.
    static let centeredBar = KaraokeLineAnimator.fromCorner(bar)
    static let centeredWedge = KaraokeLineAnimator.fromCorner(wedge)
    static let centeredPetal = KaraokeLineAnimator.fromCorner(petal)
    static let diamond = "m 50 0 l 100 50 50 100 0 50"
    static let star4 = "m 50 0 l 61 39 100 50 61 61 50 100 39 61 0 50 39 39"
    static let ring = IconicShape.ring
    static let thinRing = IconicShape.polygon(28, hollow: true)
    static let arcRight = "m 24 8 b 62 18 76 38 76 50 b 76 62 62 82 24 92 l 34 84 b 60 74 66 60 66 50 b 66 40 60 26 34 16"
    static let arcLeft = "m 76 8 b 38 18 24 38 24 50 b 24 62 38 82 76 92 l 66 84 b 40 74 34 60 34 50 b 34 40 40 26 66 16"
    static let droplet = "m 50 4 b 66 30 82 54 82 70 b 82 88 68 96 50 96 b 32 96 18 88 18 70 b 18 54 34 30 50 4"
    static let puddle = "m 6 50 b 6 34 26 24 50 24 b 74 24 94 34 94 50 b 94 66 74 76 50 76 b 26 76 6 66 6 50"
    static let zipperSlider = "m 18 14 l 82 14 74 52 84 60 68 94 32 94 16 60 26 52 m 38 62 l 62 62 58 82 42 82"
    static let ropeSegment = "m 0 42 l 100 42 100 58 0 58 m 10 38 l 24 62 18 62 4 38 m 34 38 l 48 62 42 62 28 38 m 58 38 l 72 62 66 62 52 38 m 82 38 l 96 62 90 62 76 38"
    static let wedge = "m 50 12 l 92 90 8 90"
    static let origamiNote = "m 8 18 l 92 18 92 84 8 84 m 14 24 l 50 56 86 24 86 30 50 62 14 30"
    static let chevron = "m 12 16 l 54 16 88 50 54 84 12 84 46 50"
    static let hexagram = "m 50 6 l 88 72 12 72 m 50 94 l 12 28 88 28 m 50 16 l 20 68 80 68 m 50 84 l 80 32 20 32"
    static let slash = "m 4 86 l 86 4 96 14 14 96"
    static let halfWingLeft = "m 96 66 b 74 54 46 34 10 10 b 18 32 34 46 54 54 b 30 48 16 38 4 28 b 14 50 32 62 56 68 b 34 68 20 64 10 58 b 24 76 48 84 92 82"
    static let halfWingRight = "m 4 66 b 26 54 54 34 90 10 b 82 32 66 46 46 54 b 70 48 84 38 96 28 b 86 50 68 62 44 68 b 66 68 80 64 90 58 b 76 76 52 84 8 82"
    static let petal = "m 50 6 b 74 18 84 48 50 94 b 16 48 26 18 50 6"
    static let arrow = "m 2 45 l 70 45 64 26 98 50 64 74 70 55 2 55 12 66 4 66 0 50 4 34 12 34"
    static let crescent = "m 64 8 b 32 14 14 32 14 50 b 14 68 32 86 64 92 b 44 82 34 68 34 50 b 34 32 44 18 64 8"
    static let tubeShell = "m 18 6 l 82 6 90 16 90 88 82 96 18 96 10 88 10 16 m 22 14 l 22 88 78 88 78 14"

    /// Decks of at least three variants dealt deterministically by `KaraokeEffectVariationEngine`.
    static let sparkDeck = [star4, diamond, "m 50 6 l 58 42 94 50 58 58 50 94 42 58 6 50 42 42"]
    static let dropletDeck = [droplet, "m 50 8 b 70 36 80 56 76 74 b 72 90 60 96 50 96 b 36 96 24 88 24 72 b 24 54 36 34 50 8", "m 48 6 b 64 28 78 52 78 68 b 78 86 66 94 50 94 b 34 94 22 84 24 68 b 26 50 38 28 48 6"]
    static let petalDeck = [petal, "m 50 8 b 78 24 80 56 50 92 b 22 56 24 24 50 8", "m 46 8 b 72 20 86 46 54 92 b 18 52 24 22 46 8"]

    // MARK: Pure \p1 7-segment vector tube digits (H19 Worldline Shift)

    private static let segA = "m 20 8 l 80 8 74 18 26 18"
    private static let segB = "m 82 12 l 88 18 84 46 74 42 77 20"
    private static let segC = "m 84 54 l 80 84 72 90 70 80 73 58"
    private static let segD = "m 20 92 l 26 82 72 82 78 92"
    private static let segE = "m 18 54 l 28 58 24 80 16 88 12 82"
    private static let segF = "m 20 12 l 29 20 26 42 16 46 14 18"
    private static let segG = "m 24 50 l 30 44 72 44 78 50 72 56 30 56"
    static let dot = "m 40 78 l 60 78 60 94 40 94"

    private static let digitMasks: [[String]] = [
        [segA, segB, segC, segD, segE, segF],             // 0
        [segB, segC],                                     // 1
        [segA, segB, segG, segE, segD],                   // 2
        [segA, segB, segG, segC, segD],                   // 3
        [segF, segG, segB, segC],                         // 4
        [segA, segF, segG, segC, segD],                   // 5
        [segA, segF, segG, segE, segC, segD],             // 6
        [segA, segB, segC],                               // 7
        [segA, segB, segC, segD, segE, segF, segG],       // 8
        [segA, segB, segC, segD, segF, segG],             // 9
    ]

    static func vectorDigit(_ value: Int) -> String {
        digitMasks[((value % 10) + 10) % 10].joined(separator: " ")
    }

    /// 20n: a digit alone, from its own corner, so a player puts its middle where it belongs. The two bars of a 1 are far on one side otherwise.
    static func centeredDigit(_ value: Int) -> String { KaraokeLineAnimator.fromCorner(vectorDigit(value)) }
}

// MARK: - Handoff shape pass for H1–H22

extension KaraokeLineAnimator {
    /// Draws `\p1` vector accents for `H1`–`H22`.
    /// Uses `KaraokeShapePass` with `columnTurn` so horizontal and vertical columns share one coordinate frame,
    /// places below-text props below `look.layer` (above any layer-0 Line Scene), and respects `limit`.
    func handoffShapes(
        _ handoff: KaraokeLineHandoff, passage: Passage, isArrival: Bool, window: Range<Int>, frame: CGRect, layout: KaraokeLineLayout, look: Look, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        guard limit > 0, window.count >= 60 else { return [] }
        if let pack = handoff.config.packHandoff {
            return packHandoffShapes(pack, arrival: isArrival, window: window, frame: frame, look: look, limit: limit)
        }
        let mode = handoff.config.handoffMode
        guard mode.isExtended else { return [] }
        let turn = columnTurn
        let box = turn?.line(frame) ?? frame
        let px = unit, top = look.layer + 2
        let mid = CGPoint(x: box.midX, y: box.midY)
        let contact = window.lowerBound + Int(Double(window.count) * Double(handoff.contactMs) / Double(max(1, handoff.lengthMs)) / 10) * 10
        let first = window.lowerBound, last = window.upperBound
        var pass = KaraokeShapePass(durationMs: durationMs, unit: px, top: top, turn: turn)
        var dice = KaraokeDice(seed: seed, syllable: isArrival ? 71 : 73, particle: mode.rawValue.count)

        func pick(_ deck: [String], key: String, index: Int) -> String {
            if let variety {
                return variety.draw(key: key, drawings: deck, canMirror: false, maxTilt: 0, syllable: isArrival ? 1 : 2, particle: index).drawing
            }
            return deck[Int(dice.roll() * Double(deck.count)) % deck.count]
        }

        func sample(_ key: String, index: Int, low: Double, high: Double) -> Double {
            if let variety { return variety.sample(key: key, syllable: isArrival ? 1 : 2, particle: index, low: low, high: high) }
            return dice.between(low, high)
        }

        let colors = look.colors ?? Self.colors(sung: "", next: "", outline: "", glow: "")
        let accentHex = Self.hex(fromASS: colors.flashOutline) ?? "#FFE39A"
        let sungHex = Self.hex(fromASS: colors.sung) ?? "#5EC8FF"

        switch mode {
        case .batonPass:
            if !isArrival {
                let startPt = CGPoint(x: box.maxX - 10 * px, y: mid.y)
                let peakPt = CGPoint(x: box.minX + 14 * px, y: mid.y - 44 * px)
                pass.draw(KaraokeHandoffShape.bar, accentHex, first..<last, startPt, 30 * px, 6 * px, to: peakPt, above: true, alpha: "10", blur: 2.2, tags: "\\frz-22", change: "\\frz18\\1a&HFF&")
                pass.loose.draw(pick(KaraokeHandoffShape.sparkDeck, key: "baton", index: 0), "#FFFFFF", first..<min(last, first + 150), startPt, 24 * px, 24 * px, above: true, blur: 1.5, zoom: 0.3)
            } else {
                let landPt = CGPoint(x: box.minX + 14 * px, y: mid.y)
                let ringWin = max(first, last - 180)..<last
                pass.draw(KaraokeHandoffShape.thinRing, accentHex, ringWin, landPt, 16 * px, 16 * px, above: true, alpha: "20", blur: 1.4, change: "\\1a&HFF&", zoom: 2.4)
            }

        case .sharedLetters:
            let count = min(3, max(1, layout.pieces.count))
            for i in 0..<count {
                let share = count == 1 ? 0.5 : Double(i) / Double(count - 1)
                let x0 = box.minX + box.width * (0.15 + 0.7 * share)
                let x1 = box.minX + box.width * (0.85 - 0.7 * share)
                let spark = pick(KaraokeHandoffShape.sparkDeck, key: "shared", index: i)
                if !isArrival {
                    pass.loose.draw(spark, accentHex, first..<last, CGPoint(x: x0, y: mid.y), 11 * px, 11 * px, to: CGPoint(x: x1, y: mid.y), above: true, alpha: "40", blur: 1.4, change: "\\1a&HFF&")
                } else {
                    pass.loose.draw(spark, "#FFFFFF", contact..<last, CGPoint(x: x0, y: mid.y), 10 * px, 10 * px, above: true, alpha: "50", blur: 1.2, change: "\\1a&HFF&", zoom: 1.5)
                }
            }

        case .zipper:
            if !isArrival {
                let startPt = CGPoint(x: box.minX, y: mid.y), endPt = CGPoint(x: box.maxX, y: mid.y)
                pass.draw(KaraokeHandoffShape.bar, "#B8C4D4", first..<last, mid, box.width, 3 * px, above: false, alpha: "30", blur: 0.6)
                pass.draw(KaraokeHandoffShape.zipperSlider, "#E4ECF5", first..<last, startPt, 24 * px, 32 * px, to: endPt, above: true, blur: 0.5, tags: "\\frz-8", change: "\\frz0")
                for i in 0..<4 {
                    let frac = 0.16 + 0.22 * Double(i)
                    let t0 = first + Int(Double(window.count) * frac / 10) * 10
                    let x = box.minX + box.width * frac
                    pass.loose.draw(KaraokeHandoffShape.diamond, "#FFFFFF", t0..<min(last, t0 + 90), CGPoint(x: x, y: mid.y), 9 * px, 9 * px, above: true, alpha: "20", blur: 0.8, change: "\\1a&HFF&")
                }
            }

        case .orbitSwap:
            if !isArrival {
                pass.draw(KaraokeHandoffShape.thinRing, accentHex, first..<last, mid, box.width * 0.72, max(44 * px, box.height * 1.4), above: false, alpha: "60", blur: 1.6, tags: "\\frz-8", change: "\\frz8\\1a&HFF&")
                let p0 = CGPoint(x: box.minX + box.width * 0.2, y: mid.y - 26 * px), p1 = CGPoint(x: box.maxX - box.width * 0.2, y: mid.y - 22 * px)
                pass.loose.draw(pick(KaraokeHandoffShape.sparkDeck, key: "orbit", index: 0), "#FFFFFF", first..<last, p0, 14 * px, 14 * px, to: p1, above: true, blur: 1.6, change: "\\1a&HFF&")
            } else {
                let p0 = CGPoint(x: box.maxX - box.width * 0.2, y: mid.y + 24 * px), p1 = CGPoint(x: box.minX + box.width * 0.2, y: mid.y + 18 * px)
                pass.loose.draw(pick(KaraokeHandoffShape.sparkDeck, key: "orbit", index: 1), sungHex, contact..<last, p0, 14 * px, 14 * px, to: p1, above: true, alpha: "20", blur: 1.6, change: "\\1a&HFF&")
            }

        case .gearMesh:
            if !isArrival {
                let leftCog = CGPoint(x: box.minX + 18 * px, y: box.minY + 8 * px)
                let rightCog = CGPoint(x: box.maxX - 18 * px, y: box.maxY - 8 * px)
                pass.draw(IconicShape.gear, "#D4B475", first..<last, rightCog, 42 * px, 42 * px, above: false, alpha: "35", blur: 0.8, tags: "\\frz0", change: "\\frz-95\\1a&HFF&")
                pass.draw(IconicShape.gear, "#9BB3C9", first..<last, leftCog, 36 * px, 36 * px, above: false, alpha: "35", blur: 0.8, tags: "\\frz15", change: "\\frz110\\1a&HFF&")
            } else {
                let hinge = CGPoint(x: box.minX + 18 * px, y: box.minY + 8 * px)
                pass.loose.draw(pick(KaraokeHandoffShape.sparkDeck, key: "gear", index: 0), "#FFE5A8", contact..<min(last, contact + 140), hinge, 18 * px, 18 * px, above: true, blur: 1.2, change: "\\1a&HFF&", zoom: 1.6)
            }

        case .dripAndPool:
            let baseY = box.maxY + 4 * px
            if !isArrival {
                pass.draw(KaraokeHandoffShape.puddle, sungHex, first..<last, CGPoint(x: mid.x, y: baseY), box.width * 0.45, 10 * px, above: false, alpha: "28", blur: 1.6, change: "\\fscx\(Self.pixels(box.width * 0.92))\\fscy\(Self.pixels(14 * px))")
                for i in 0..<4 {
                    let x = box.minX + box.width * (0.14 + 0.24 * Double(i)) + sample("drip", index: i, low: -8, high: 8) * px
                    let drop = pick(KaraokeHandoffShape.dropletDeck, key: "drip", index: i)
                    let t0 = first + Int(Double(window.count) * (0.06 * Double(i)) / 10) * 10
                    pass.loose.draw(drop, sungHex, t0..<last, CGPoint(x: x, y: box.minY + 8 * px), 11 * px, 18 * px, to: CGPoint(x: x, y: baseY), above: true, alpha: "15", blur: 1.0, change: "\\1a&HFF&")
                }
            } else {
                pass.draw(KaraokeHandoffShape.puddle, accentHex, contact..<last, CGPoint(x: mid.x, y: baseY), box.width * 0.9, 13 * px, above: false, alpha: "30", blur: 1.6, change: "\\fscx\(Self.pixels(box.width * 0.25))\\fscy\(Self.pixels(4 * px))\\1a&HFF&")
            }

        case .eclipsePass:
            if isArrival {
                pass.draw(KaraokeHandoffShape.thinRing, "#FFD98A", first..<last, CGPoint(x: box.maxX, y: mid.y), 68 * px, 68 * px, to: mid, above: false, alpha: "25", blur: 3.0, change: "\\1a&HFF&", zoom: 1.25)
                pass.draw(KaraokeHandoffShape.crescent, "#FFF3CC", contact..<last, CGPoint(x: mid.x - 16 * px, y: mid.y), 46 * px, 56 * px, to: CGPoint(x: mid.x + 10 * px, y: mid.y), above: true, alpha: "20", blur: 2.2, change: "\\1a&HFF&")
            }

        case .tugOfWar:
            if !isArrival {
                let startMid = CGPoint(x: mid.x + 40 * px, y: mid.y), endMid = CGPoint(x: mid.x - 75 * px, y: mid.y)
                pass.draw(KaraokeHandoffShape.ropeSegment, "#D9B37C", first..<last, startMid, box.width * 1.15, 10 * px, to: endMid, above: false, alpha: "15", blur: 0.5, change: "\\1a&HFF&")
                for i in 0..<2 {
                    let yOff = (i == 0 ? -10.0 : 10.0) * px
                    pass.loose.draw(IconicShape.disc, "#EFE2C8", first..<min(last, first + 140), CGPoint(x: box.minX, y: mid.y + yOff), 14 * px, 14 * px, to: CGPoint(x: box.minX - 36 * px, y: mid.y + yOff * 1.5), above: true, alpha: "50", blur: 2.4, change: "\\1a&HFF&", zoom: 1.7)
                }
            }

        case .tagTeamSwing:
            let hinge = CGPoint(x: box.minX + 6 * px, y: mid.y)
            if !isArrival {
                pass.draw(IconicShape.disc, accentHex, first..<last, hinge, 14 * px, 14 * px, above: true, alpha: "15", blur: 1.0, change: "\\1a&HFF&")
                pass.draw(KaraokeHandoffShape.arcRight, accentHex, first..<last, CGPoint(x: box.minX + box.width * 0.45, y: mid.y), box.width * 0.5, box.height * 1.6, above: false, alpha: "55", blur: 1.8, tags: "\\frz18", change: "\\frz-26\\1a&HFF&")
            }

        case .seesawToss:
            let baseY = box.maxY + 8 * px
            if !isArrival {
                pass.draw(KaraokeHandoffShape.wedge, "#E2B26B", first..<last, CGPoint(x: mid.x, y: baseY + 6 * px), 24 * px, 18 * px, above: false, alpha: "20", blur: 0.6, change: "\\1a&HFF&")
                pass.draw(KaraokeHandoffShape.bar, "#F4D59B", first..<last, CGPoint(x: mid.x, y: baseY - 2 * px), box.width * 0.85, 6 * px, above: false, alpha: "15", blur: 0.6, tags: "\\frz-10", change: "\\frz14\\1a&HFF&")
            } else {
                pass.loose.draw(IconicShape.disc, "#FFFFFF", contact..<min(last, contact + 140), CGPoint(x: box.minX + box.width * 0.25, y: baseY), 22 * px, 8 * px, above: true, alpha: "40", blur: 2.0, change: "\\1a&HFF&", zoom: 2.1)
            }

        case .samePoleMagnets:
            if !isArrival {
                let leftArc = CGPoint(x: mid.x - 16 * px, y: mid.y), rightArc = CGPoint(x: mid.x + 16 * px, y: mid.y)
                pass.draw(KaraokeHandoffShape.arcLeft, "#FF6482", first..<last, leftArc, 34 * px, box.height * 1.35, to: CGPoint(x: mid.x - 42 * px, y: mid.y), above: true, alpha: "20", blur: 1.8, change: "\\1a&HFF&", zoom: 1.3)
                pass.draw(KaraokeHandoffShape.arcRight, "#58C8FF", first..<last, rightArc, 34 * px, box.height * 1.35, to: CGPoint(x: mid.x + 36 * px, y: mid.y), above: true, alpha: "20", blur: 1.8, change: "\\1a&HFF&", zoom: 1.3)
            } else {
                pass.draw(KaraokeHandoffShape.arcRight, "#58C8FF", contact..<min(last, contact + 150), CGPoint(x: mid.x + 10 * px, y: mid.y), 26 * px, box.height * 1.1, above: true, alpha: "35", blur: 1.5, change: "\\1a&HFF&", zoom: 1.4)
            }

        case .foldAndPass:
            if !isArrival {
                let midTime = first + window.count / 2 / 10 * 10
                pass.draw(KaraokeHandoffShape.origamiNote, "#F7F3EA", midTime..<last, CGPoint(x: mid.x, y: mid.y - 4 * px), 46 * px, 32 * px, to: CGPoint(x: mid.x - 28 * px, y: mid.y - 12 * px), above: true, alpha: "10", blur: 0.6, tags: "\\frz-4", change: "\\frz8\\1a&HFF&")
            } else {
                pass.draw(KaraokeHandoffShape.origamiNote, "#FFFDF7", first..<max(first + 60, contact + 60), CGPoint(x: mid.x + 28 * px, y: mid.y - 12 * px), 46 * px, 32 * px, to: mid, above: true, alpha: "15", blur: 0.6, tags: "\\frz8", change: "\\frz0\\1a&HFF&")
            }

        case .mirrorPoseFusion:
            if !isArrival {
                pass.draw(KaraokeHandoffShape.chevron, "#FF78C8", first..<last, CGPoint(x: box.minX, y: mid.y), 36 * px, box.height * 0.9, to: mid, above: true, alpha: "30", blur: 1.8, change: "\\1a&HFF&")
                pass.draw(KaraokeHandoffShape.chevron, "#70E4FF", first..<last, CGPoint(x: box.maxX, y: mid.y), 36 * px, box.height * 0.9, to: mid, above: true, alpha: "30", blur: 1.8, tags: "\\fry180", change: "\\1a&HFF&")
            } else {
                let flashWin = contact..<min(last, contact + 180)
                pass.loose.draw(KaraokeHandoffShape.star4, "#FFFFFF", flashWin, mid, 44 * px, 44 * px, above: true, blur: 2.8, change: "\\1a&HFF&", zoom: 2.3)
                pass.draw(KaraokeHandoffShape.thinRing, "#FFE39A", flashWin, mid, 32 * px, 32 * px, above: true, alpha: "20", blur: 2.0, change: "\\1a&HFF&", zoom: 3.0)
            }

        case .clapSwap:
            if isArrival {
                let burst = contact..<min(last, contact + 160)
                pass.draw(KaraokeHandoffShape.thinRing, "#FFFFFF", burst, mid, 26 * px, 26 * px, above: true, blur: 1.5, change: "\\1a&HFF&", zoom: 3.4)
                pass.loose.draw(KaraokeHandoffShape.star4, accentHex, burst, mid, 36 * px, 36 * px, above: true, blur: 2.0, change: "\\1a&HFF&", zoom: 1.9)
                for i in 0..<4 {
                    let angle = Double(i) * 90 + sample("clap", index: i, low: 15, high: 35)
                    let rad = angle * .pi / 180
                    let from = CGPoint(x: mid.x + cos(rad) * 18 * px, y: mid.y + sin(rad) * 12 * px)
                    let to = CGPoint(x: mid.x + cos(rad) * 58 * px, y: mid.y + sin(rad) * 34 * px)
                    pass.draw(KaraokeHandoffShape.bar, "#FFFFFF", burst, from, 16 * px, 3 * px, to: to, above: true, blur: 0.8, tags: "\\frz\(Self.pixels(-angle))", change: "\\1a&HFF&")
                }
            }

        case .twilightBodySwap:
            if !isArrival {
                pass.draw(KaraokeHandoffShape.centeredBar, "#FFB46E", first..<last, CGPoint(x: mid.x - 36 * px, y: mid.y), box.width * 0.95, box.height * 1.15, to: CGPoint(x: mid.x + 36 * px, y: mid.y), above: false, alpha: "88", blur: 4.5, change: "\\1a&HFF&")
                pass.draw(KaraokeHandoffShape.centeredBar, "#B478E8", first..<last, CGPoint(x: mid.x + 36 * px, y: mid.y), box.width * 0.95, box.height * 1.15, to: CGPoint(x: mid.x - 36 * px, y: mid.y), above: false, alpha: "88", blur: 4.5, change: "\\1a&HFF&")
            } else {
                for i in 0..<3 {
                    let x = box.minX + box.width * (0.2 + 0.3 * Double(i))
                    let y = mid.y + sample("dusk", index: i, low: -18, high: 18) * px
                    pass.loose.draw(pick(KaraokeHandoffShape.sparkDeck, key: "dusk", index: i), i == 1 ? "#FFD49E" : "#DFB8FF", contact..<last, CGPoint(x: x, y: y), 10 * px, 10 * px, to: CGPoint(x: x + 16 * px, y: y - 14 * px), above: true, alpha: "30", blur: 1.4, change: "\\1a&HFF&")
                }
            }

        case .otherSelf:
            if isArrival {
                pass.draw(KaraokeHandoffShape.centeredBar, "#A6E4FF", first..<last, CGPoint(x: mid.x, y: mid.y - 16 * px), box.width * 0.94, box.height * 0.88, to: mid, above: false, alpha: "82", blur: 5.0, change: "\\1a&HFF&")
                for i in 0..<3 {
                    let x = box.minX + box.width * (0.18 + 0.32 * Double(i))
                    pass.loose.draw(IconicShape.disc, "#D2F4FF", first..<last, CGPoint(x: x, y: box.maxY), 9 * px, 14 * px, to: CGPoint(x: x, y: box.minY - 14 * px), above: true, alpha: "55", blur: 2.2, change: "\\1a&HFF&")
                }
            }

        case .crossCounter:
            if !isArrival {
                pass.draw(KaraokeHandoffShape.slash, "#FF7858", first..<last, mid, 88 * px, 64 * px, above: true, alpha: "10", blur: 1.8, tags: "\\frz-6", change: "\\1a&HFF&", zoom: 1.25)
                pass.draw(KaraokeHandoffShape.slash, "#5EE0FF", first..<last, mid, 88 * px, 64 * px, above: true, alpha: "10", blur: 1.8, tags: "\\fry180\\frz6", change: "\\1a&HFF&", zoom: 1.25)
            } else {
                let burst = contact..<min(last, contact + 150)
                pass.loose.draw(KaraokeHandoffShape.star4, "#FFFFFF", burst, mid, 42 * px, 42 * px, above: true, blur: 2.2, change: "\\1a&HFF&", zoom: 2.1)
                for i in 0..<3 {
                    let dx = (i == 0 ? -42.0 : i == 1 ? 46.0 : 12.0) * px
                    let dy = (i == 2 ? -34.0 : 22.0) * px
                    pass.loose.draw(pick(KaraokeHandoffShape.sparkDeck, key: "counter", index: i), "#FFE082", burst, mid, 12 * px, 12 * px, to: CGPoint(x: mid.x + dx, y: mid.y + dy), above: true, blur: 1.0, change: "\\1a&HFF&")
                }
            }

        case .equalTrade:
            if !isArrival {
                pass.draw(KaraokeHandoffShape.thinRing, "#9CEBFF", first..<last, mid, 68 * px, 68 * px, above: false, alpha: "20", blur: 2.2, tags: "\\frz0", change: "\\frz60\\1a&HFF&", zoom: 1.2)
                pass.draw(KaraokeHandoffShape.hexagram, "#E0FAFF", first..<last, mid, 58 * px, 58 * px, above: false, alpha: "30", blur: 1.6, tags: "\\frz0", change: "\\frz-60\\1a&HFF&")
                for i in 0..<4 {
                    let x = box.minX + box.width * (0.15 + 0.23 * Double(i))
                    pass.loose.draw(pick(KaraokeHandoffShape.sparkDeck, key: "trade", index: i), "#C4F6FF", first..<last, CGPoint(x: x, y: box.maxY), 10 * px, 10 * px, to: CGPoint(x: x, y: box.minY - 22 * px), above: true, alpha: "20", blur: 1.4, change: "\\1a&HFF&")
                }
            } else {
                pass.draw(KaraokeHandoffShape.thinRing, "#B8F4FF", contact..<last, mid, 72 * px, 72 * px, above: false, alpha: "25", blur: 2.0, tags: "\\frz30", change: "\\frz90\\1a&HFF&", zoom: 0.75)
            }

        case .worldlineShift:
            // Pure \p1 7-segment vector tube digits — zero text characters, zero system font fallback.
            if !isArrival {
                let tubes = 4
                let tubeW = 20 * px, tubeH = 30 * px, pitch = 26 * px
                let startX = mid.x - Double(tubes - 1) * pitch * 0.5
                let stepMs = max(20, window.count / 3 / 10 * 10)
                let baseCode = Int(sample("worldline", index: 0, low: 1000, high: 9999))
                for tube in 0..<tubes {
                    let cx = startX + Double(tube) * pitch
                    let pt = CGPoint(x: cx, y: mid.y)
                    pass.draw(Self.fromCorner(KaraokeHandoffShape.tubeShell), "#8C4C1E", first..<last, pt, tubeW * 1.15, tubeH * 1.15, above: false, alpha: "55", blur: 1.2, fade: 20)
                    let finalDigit = (baseCode / (tube == 0 ? 1000 : tube == 1 ? 100 : tube == 2 ? 10 : 1)) % 10
                    for frameIdx in 0..<3 {
                        let t0 = first + frameIdx * stepMs
                        let t1 = frameIdx == 2 ? last : min(last, t0 + stepMs)
                        guard t1 - t0 >= 10 else { continue }
                        let digit = frameIdx == 2 ? finalDigit : (finalDigit + frameIdx * 3 + tube * 7 + 1) % 10
                        let col = frameIdx == 2 ? "#FFB854" : "#FF8A34"
                        pass.draw(KaraokeHandoffShape.centeredDigit(digit), col, t0..<t1, pt, tubeW * 0.72, tubeH * 0.72, above: true, alpha: frameIdx == 2 ? "00" : "28", blur: frameIdx == 2 ? 1.8 : 1.0, fade: 0)
                    }
                }
                // Decimal point dot between tube 0 and tube 1
                pass.draw(Self.fromCorner(KaraokeHandoffShape.dot), "#FFB854", first..<last, CGPoint(x: startX + pitch * 0.5, y: mid.y + tubeH * 0.33), 8 * px, 8 * px, above: true, blur: 1.2, fade: 20)
            }

        case .twoBirdsOneWing:
            if !isArrival {
                let wingW = max(84 * px, box.width * 0.48), wingH = max(56 * px, box.height * 1.55)
                pass.draw(KaraokeHandoffShape.halfWingLeft, "#FF5E78", first..<last, CGPoint(x: box.minX - 24 * px, y: mid.y), wingW, wingH, to: CGPoint(x: mid.x - wingW * 0.28, y: mid.y - 4 * px), above: false, alpha: "28", blur: 1.6, change: "\\1a&HFF&")
                pass.draw(KaraokeHandoffShape.halfWingRight, "#4CC9FF", first..<last, CGPoint(x: box.maxX + 24 * px, y: mid.y), wingW, wingH, to: CGPoint(x: mid.x + wingW * 0.28, y: mid.y - 4 * px), above: false, alpha: "28", blur: 1.6, change: "\\1a&HFF&")
            } else {
                for i in 0..<2 {
                    let from = CGPoint(x: mid.x + (i == 0 ? -24.0 : 24.0) * px, y: mid.y)
                    let to = CGPoint(x: mid.x + (i == 0 ? -56.0 : 56.0) * px, y: mid.y - 26 * px)
                    pass.loose.draw(pick(KaraokeHandoffShape.petalDeck, key: "wing", index: i), i == 0 ? "#FF7E96" : "#70DAFF", contact..<last, from, 12 * px, 16 * px, to: to, above: true, alpha: "25", blur: 1.0, tags: "\\frz\(i == 0 ? -28 : 28)", change: "\\frz\(i == 0 ? -54 : 54)\\1a&HFF&")
                }
            }

        case .hotAndColdSplash:
            if !isArrival {
                pass.draw(KaraokeHandoffShape.arcRight, "#FF745C", first..<last, CGPoint(x: box.minX, y: mid.y), 46 * px, box.height * 1.35, to: CGPoint(x: box.maxX, y: mid.y), above: true, alpha: "22", blur: 2.0, change: "\\1a&HFF&")
                pass.draw(KaraokeHandoffShape.arcRight, "#5EEBFF", first..<last, CGPoint(x: box.minX + 12 * px, y: mid.y), 42 * px, box.height * 1.25, to: CGPoint(x: box.maxX + 12 * px, y: mid.y), above: true, alpha: "22", blur: 2.0, change: "\\1a&HFF&")
                for i in 0..<4 {
                    let x0 = box.minX + box.width * (0.15 + 0.22 * Double(i))
                    let yOff = sample("splash", index: i, low: -26, high: 26) * px
                    let col = i.isMultiple(of: 2) ? "#FF745C" : "#5EEBFF"
                    pass.loose.draw(pick(KaraokeHandoffShape.dropletDeck, key: "splash", index: i), col, first..<last, CGPoint(x: x0, y: mid.y), 11 * px, 16 * px, to: CGPoint(x: x0 + 38 * px, y: mid.y + yOff), above: true, alpha: "18", blur: 1.0, tags: "\\frz\(i.isMultiple(of: 2) ? -35 : 35)", change: "\\1a&HFF&")
                }
            }

        case .purifyingArrow:
            if !isArrival {
                let startPt = CGPoint(x: box.minX - 24 * px, y: mid.y), endPt = CGPoint(x: box.maxX + 24 * px, y: mid.y)
                pass.draw(KaraokeHandoffShape.arrow, "#FF7EC8", first..<last, startPt, 58 * px, 18 * px, to: endPt, above: true, alpha: "10", blur: 1.8, change: "\\1a&HFF&")
                pass.draw(KaraokeHandoffShape.bar, "#FFE3F4", first..<last, startPt, 46 * px, 4 * px, to: endPt, above: true, alpha: "00", blur: 1.4, change: "\\1a&HFF&")
            } else {
                let burst = contact..<min(last, contact + 180)
                pass.loose.draw(KaraokeHandoffShape.star4, "#FFE6F5", burst, mid, 38 * px, 38 * px, above: true, blur: 2.4, change: "\\1a&HFF&", zoom: 2.2)
                for i in 0..<4 {
                    let angle = Double(i) * 90 + sample("arrow", index: i, low: 20, high: 45)
                    let rad = angle * .pi / 180
                    let to = CGPoint(x: mid.x + cos(rad) * 52 * px, y: mid.y + sin(rad) * 32 * px)
                    pass.loose.draw(pick(KaraokeHandoffShape.petalDeck, key: "arrow", index: i), "#FF8DD0", burst, mid, 12 * px, 16 * px, to: to, above: true, alpha: "15", blur: 1.0, tags: "\\frz\(Self.pixels(angle))", change: "\\frz\(Self.pixels(angle + 45))\\1a&HFF&")
                }
            }

        case .none, .knockOff, .slashIntoPieces:
            break
        }

        // Remap below-text events (layer 0 from KaraokeShapePass) so layer-0 Line Scenes always stay behind.
        // 20n: onto the layer below the text. A page sorts its events by their start, so on the layer of the letters they came out above them.
        return pass.events.prefix(limit).map { event in
            var copy = event
            if copy.layer == 0 { copy.layer = look.layer - (hasBackLayer ? 1 : 0) }
            return copy
        }
    }

    private static func hex(fromASS code: String) -> String? {
        let cleaned = code.replacingOccurrences(of: "&H", with: "").replacingOccurrences(of: "&", with: "")
        guard cleaned.count == 6 else { return nil }
        let b = cleaned.prefix(2), g = cleaned.dropFirst(2).prefix(2), r = cleaned.suffix(2)
        return "#\(r)\(g)\(b)"
    }
}
