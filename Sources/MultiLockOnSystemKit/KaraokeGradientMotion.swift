import CoreGraphics
import Foundation

// MARK: - 19n Gradients that move

extension KaraokeLineAnimator {
    // MARK: Colors that flow

    /// How far the colors have run, in lengths of the gradient. Two of them are once to the last color and back to the first one.
    var flow: KaraokeTrack {
        guard let gradient = animation.gradient, let seconds = gradient.flowSeconds, detail.bands > 1 else { return .constant(0) }
        // As many steps as it has colors to reach, but no more than a player reads easily.
        let stops = Double(max(gradient.stops.count, gradient.outlineStops.count)), cycle = seconds * 1_000
        // 20b: one color has nowhere to run to, and a file can say any number of seconds.
        guard stops >= 2, seconds.isFinite, seconds > 0 else { return .constant(0) }
        let step = max(20, Int(max(cycle / (4 * (stops - 1)), Double(durationMs) / 40) / 10) * 10)
        return KaraokeTrack((0...max(1, (durationMs + step - 1) / step)).map { ($0 * step, 2 * Double($0 * step) / cycle) })
    }

    /// The colors of a letter or band after the gradient has run on. They go down, or on along the line.
    func flowing(_ ink: Ink, _ run: Double, _ colors: (sung: String, next: String, outline: String, flash: String, flashOutline: String)) -> Ink {
        guard run != 0, let gradient = animation.gradient, let place = ink.place else { return ink }
        let way = (place - run).truncatingRemainder(dividingBy: 2), turned = way < 0 ? way + 2 : way
        return self.ink(gradient, at: turned > 1 ? 2 - turned : turned, colors)
    }

    // MARK: Bands that follow the letters

    /// Whether the bands of the gradient do what the letters do.
    var followsMotion: Bool { animation.gradient?.isMotionSynced == true }

    /// Whether the text turns in a part of the line, so its gradient is one color there.
    func isFlat(_ motion: Motion, in window: Range<Int>) -> Bool { motion.turns.contains { $0.overlaps(window) } }

    /// When a text is turned, or turns. Two times that are close are one.
    static func turning(_ motion: Motion, until end: Int) -> [Range<Int>] {
        func isTurned(_ value: Double) -> Bool { abs(value.remainder(dividingBy: 360)) > 0.5 }
        var spans: [Range<Int>] = []
        for track in [motion.angle, motion.lean, motion.spin] {
            let points = track.points
            guard let first = points.first, let last = points.last else { continue }
            if isTurned(first.value), first.ms > 0 { spans.append(0..<first.ms) }
            for (a, b) in zip(points, points.dropFirst()) where a.ms < b.ms && (a.value != b.value || isTurned(a.value)) { spans.append(a.ms..<b.ms) }
            if isTurned(last.value), last.ms < end { spans.append(last.ms..<end) }
        }
        return joined(spans)
    }

    private static func joined(_ spans: [Range<Int>]) -> [Range<Int>] {
        spans.sorted { $0.lowerBound < $1.lowerBound }.reduce(into: []) { result, span in
            if let last = result.last, span.lowerBound - last.upperBound < 200 {
                result[result.count - 1] = last.lowerBound..<max(last.upperBound, span.upperBound)
            } else {
                result.append(span)
            }
        }
    }

    /// Finds the times in which the text turns, and lets its colors run together before them and apart again after them.
    /// - Parameter sweeps: Parts of the line that no event may divide.
    func settleColors(_ motion: inout Motion, sweeps: [Range<Int>]) {
        guard followsMotion, let mode = animation.gradient?.mode, mode.isAcross || mode == .horizontalPerSyllable else { return }
        let spans = Self.joined(Self.turning(motion, until: durationMs).map { span in
            sweeps.reduce(span) { $1.overlaps(span) ? min($0.lowerBound, $1.lowerBound)..<max($0.upperBound, $1.upperBound) : $0 }
        })
        guard !spans.isEmpty else { return }
        motion.turns = spans
        var points: [(ms: Int, value: Double)] = [(0, spans[0].lowerBound > 0 ? 0 : 1)]
        for span in spans {
            for point in [(span.lowerBound - 80, 0.0), (span.lowerBound, 1), (span.upperBound, 1), (span.upperBound + 120, 0)] where point.0 > points[points.count - 1].ms {
                points.append(point)
            }
        }
        motion.blend = KaraokeTrack(points)
        motion.cuts += spans.flatMap { [$0.lowerBound, $0.upperBound] }.filter { $0 > 0 && $0 < durationMs }
    }

    /// What a band adds to its two edges, across the direction of reading. Nil without a gradient that follows its letters.
    func follow(_ motion: Motion, _ shot: Shot, _ band: Band?) -> (low: KaraokeTrack, high: KaraokeTrack)? {
        guard followsMotion, let side = band?.across, let row = shot.reach.rows.first(where: { $0.lowerBound <= side.upperBound && $0.upperBound >= side.lowerBound }) else { return nil }
        let middle = shot.reach.pivot ?? (row.lowerBound + row.upperBound) / 2, picture = across(stage), away = travel(motion, shot.shift, in: shot.window)
        // `\move` goes straight from its start to its end, whatever is between them, and so does the band.
        let hop = away.span.map { KaraokeTrack([($0.lowerBound, away.hop.value(at: $0.lowerBound)), ($0.upperBound, away.hop.value(at: $0.upperBound))]) }
            ?? .constant(away.hop.value(at: shot.window.lowerBound))
        let size = motion.scale.merged(with: motion.tall) { $0 / 100 * $1 }
        func edge(_ place: Double) -> KaraokeTrack {
            // The first and the last band reach to the edge of the picture, wherever the letters are.
            guard place > picture.lowerBound, place < picture.upperBound else { return .constant(0) }
            return size.map { (place - middle) * ($0 - 1) }.merged(with: hop) { isVertical ? $0 + $1 : $0 - $1 }
        }
        return (edge(side.lowerBound), edge(side.upperBound))
    }

    /// The edges of a slice of one letter, along the direction of reading.
    func followAlong(_ motion: Motion, _ shot: Shot, _ side: ClosedRange<Double>) -> (from: KaraokeTrack, to: KaraokeTrack) {
        let still = (from: KaraokeTrack.constant(side.lowerBound), to: KaraokeTrack.constant(side.upperBound))
        guard followsMotion else { return still }
        let picture = along(stage), way = travel(motion, shot.shift, in: shot.window)
        let slide = way.span.map { KaraokeTrack([($0.lowerBound, way.slide.value(at: $0.lowerBound)), ($0.upperBound, way.slide.value(at: $0.upperBound))]) }
            ?? .constant(way.slide.value(at: shot.window.lowerBound))
        func edge(_ place: Double) -> KaraokeTrack { place > picture.lowerBound && place < picture.upperBound ? slide.map { place + $0 } : .constant(place) }
        return (edge(side.lowerBound), edge(side.upperBound))
    }

    /// Where a text goes in one event, and when it is on its way. A pan goes on all the time, also when nothing else moves.
    func travel(_ motion: Motion, _ shift: (slide: KaraokeTrack?, hop: KaraokeTrack?), in window: Range<Int>) -> (slide: KaraokeTrack, hop: KaraokeTrack, span: Range<Int>?) {
        let slide = shift.slide.map { motion.slide.merged(with: $0, +) } ?? motion.slide, hop = shift.hop.map { motion.hop.merged(with: $0, +) } ?? motion.hop
        // 19g: two moves at the same time are one, from where the first starts to where the last ends.
        let moves = slide.changes(in: window) + hop.changes(in: window)
        let span = moves.map(\.start).min().flatMap { start in moves.map(\.end).max().map { start..<$0 } }
        guard motion.pan.points.count > 1 else { return (slide, hop, span) }
        return (slide.merged(with: motion.pan, +), hop, span ?? window)
    }
}
