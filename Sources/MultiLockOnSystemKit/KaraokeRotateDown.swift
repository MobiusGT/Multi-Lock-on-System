import CoreGraphics
import Foundation

// MARK: - 19r Once around, down and gone

/// A full turn that gets faster like something that falls. A syllable does it once it was sung (`KaraokeSignatureFXKind.rotateDown360`),
/// and a line does it on its way out, as one body or piece by piece (`KaraokeLineEffect.lineDrop360` and the three before it).
enum KaraokeRotateDown {
    /// The acceleration of `\t`, and of the way down.
    static let gravity = 1.8
    static let degrees = 360.0
    /// What is left of a text at the end of a somersault.
    static let smallest = 0.7
}

extension KaraokeLineAnimator {
    /// The third slot: a syllable falls once it was sung. When the line is over soon after that it falls faster, and only then a little earlier.
    func rotateDown(_ effect: KaraokeSignatureFX, _ piece: KaraokeLineLayout.Piece, start: Int, end: Int, _ motion: inout Motion) {
        let isTogether = effect.option == .afterLine, sung = isTogether ? (pulses.map(\.endCs).max() ?? piece.endCs) * 10 : end, usual = Int(effect.value(.time) / 10) * 10
        // One after the other needs some of the time that is left.
        let free = (durationMs - sung) * (isTogether ? 7 : 10) / 100 * 10, life = min(usual, max(min(300, usual), free), max(20, durationCs / 2 * 10))
        let far = effect.value(.distance) * unit, latest = durationMs - life, clock = effect.isOn ? 1.0 : -1
        var from = min(end, max(start + (end - start) / 20 * 10, latest))
        if isTogether {
            // All of them wait for the last one, and then go one after the other. Without time for that they go together.
            let count = max(1, pulses.count), number = pulses.firstIndex { $0.startCs == piece.startCs && $0.center == piece.center } ?? min(piece.syllable, count - 1)
            let over = min(sung, latest), step = min(60, Double(latest - over) / Double(max(1, count - 1)))
            from = max(from, over + Int(step * Double(number) / 10) * 10)
        }
        let to = min(durationMs, from + life), isSpiral = effect.option == .spiralDrift, parts = detail.isThin ? 1 : isSpiral ? 4 : 3
        func time(_ part: Int) -> Int { part == parts ? to : from + (to - from) * part / parts / 10 * 10 }
        func gone(_ part: Int) -> Double { pow(Double(part) / Double(parts), KaraokeRotateDown.gravity) }
        /// The first part of a curve like this one is such a curve again, and a player draws the short ones after it straight.
        func turn(_ degrees: Double) -> KaraokeTrack {
            KaraokeTrack(points: [.init(ms: from, value: 0)] + (1...parts).map { .init(ms: max(from + 10, time($0)), value: degrees * gone($0), accel: $0 == 1 ? KaraokeRotateDown.gravity : 1) })
        }
        guard to - from >= 10 * parts else { return motion.show(course([(from, 1), (to, 0)])) }

        if effect.option == .somersault {
            motion.add(\.lean, turn(clock * KaraokeRotateDown.degrees))
            motion.grow(course([(from, 1), (to, KaraokeRotateDown.smallest)]))
        } else {
            motion.add(\.angle, turn(clock * KaraokeRotateDown.degrees))
        }
        let falls = course((0...parts).map { (time($0), far * gone($0)) })
        // Down on the screen, also for a column.
        if isVertical { motion.add(\.slide, falls) } else { motion.add(\.hop, falls.map { -$0 }) }
        if isSpiral {
            let sway = course((0...parts).map { (time($0), -clock * 0.16 * far * sin(2 * .pi * Double($0) / Double(parts)) * ($0 * 2 > parts ? 0.7 : 1)) })
            if isVertical { motion.add(\.hop, sway) } else { motion.add(\.slide, sway) }
            motion.add(\.blur, course([(from, 0), (to, 3 * unit)]))
        }
        motion.show(course([(from, 1), (from + (to - from) * 55 / 1_000 * 10, 0.9), (to, 0)]))
    }

    /// The way of a text that is a part of a body which turns and falls: along the reading, and away from the line. Every part of the
    /// body is cut at the same moments, so a line stays a line while it turns.
    /// - Parameters:
    ///   - center: The middle of the text. Nil for the whole body.
    ///   - turn: Degrees as in `\frz`, when all of the way is done.
    ///   - far: Pixels down on the screen.
    ///   - gone: How much of the way is done, from 0 to 1.
    func fallingWay(_ center: CGPoint?, of body: CGRect, turn: Double, far: Double, sway: Double, in window: Range<Int>, isOne: Bool, gone: (Int) -> Double) -> (slide: KaraokeTrack, hop: KaraokeTrack) {
        let arm = center.map { CGVector(dx: $0.x - body.midX, dy: $0.y - body.midY) } ?? .zero, isPart = hypot(arm.dx, arm.dy) > 2 * unit
        let parts = min(max(2, window.count / 40), isPart ? (isOne ? 9 : 5) : sway != 0 ? 4 : isOne ? 5 : 3)
        let points = (0...parts).map { part -> (ms: Int, along: Double, away: Double) in
            let ms = part == parts ? window.upperBound : window.lowerBound + window.count * part / parts / 10 * 10, share = gone(ms), angle = turn * share * .pi / 180
            // Around the middle of the body, against the clock as in `\frz`.
            var x = isPart ? arm.dx * (cos(angle) - 1) + arm.dy * sin(angle) : 0, y = isPart ? arm.dy * (cos(angle) - 1) - arm.dx * sin(angle) : 0
            x += sway * sin(2 * .pi * Double(part) / Double(parts))
            y += far * share
            return isVertical ? (ms, y, x) : (ms, x, -y)
        }
        return (KaraokeTrack(points.map { ($0.ms, $0.along) }), KaraokeTrack(points.map { ($0.ms, $0.away) }))
    }
}
