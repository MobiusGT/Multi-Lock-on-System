import CoreGraphics
import Foundation

// MARK: - The animator

/// One event of a line. Times are hundredths of a second from the start of the line.
struct KaraokeAnimatedEvent: Equatable {
    var startCs: Int
    var endCs: Int
    var layer: Int
    var text: String
}

/// Writes a line of karaoke with its effects as `.ass` events, after `docs/reference/karaoke_animation_mechanics.md`. Effects of the
/// whole line fit into one event. With a beat, every syllable has an event before it is sung, one while it is sung in the layer
/// above, and one after it. `\p` drawings, `\move` and `\clip` are for karaoke only.
///
/// 19g: a gradient and a leaning curtain cut an event into bands with a `\clip` each. Glows, afterimages and shapes are events of
/// their own, below or above those of the line.
struct KaraokeLineAnimator {
    /// How a layer of the line is drawn. The glow is a layer of its own below the line.
    struct Look {
        /// Nil for a glow, which has one color.
        var colors: (sung: String, next: String, outline: String, flash: String, flashOutline: String)?
        /// All in pixels of the script.
        var outline: Double
        var shadow: Double
        var blur: Double
        var layer: Int
    }

    /// Where the line is as a whole.
    struct Anchor {
        var point: CGPoint
        /// Whether the line is at a point of its own. Otherwise its style and margins decide, and only a slide needs the point.
        var isFixed: Bool
    }

    let animation: KaraokeAnimation
    let fill: KaraokeTagStyle
    let durationCs: Int
    /// Where the text is, for the curtain.
    let box: CGRect
    var isVertical = false
    /// `PlayResX` and `PlayResY`.
    let canvas: CGSize
    /// `\fs` in pixels of the script.
    let fontSize: Double
    /// Tags for every event, such as `\i1`.
    var tags: [String] = []
    /// 19g: for the shapes, so each line has its own and always the same ones.
    var seed: UInt64 = 0
    var particleLimit = KaraokeParticleLayer.maxEventsPerLine
    /// 19g: whether every syllable has events of its own. Nil decides by the animation alone.
    var splits: Bool?

    /// Text that is typed over two rows needs a clip for each syllable, because one for the line would open both rows at once.
    static func splits(_ animation: KaraokeAnimation, _ layout: KaraokeLineLayout) -> Bool {
        animation.splitsSyllables || layout.rows.count > 1 && (animation.entrances[.typewriterReveal] != nil || animation.exits[.typewriterReveal] != nil)
    }

    private var isSplit: Bool { splits ?? animation.splitsSyllables }
    private var durationMs: Int { durationCs * 10 }
    private var scale: Double { canvas.height / 1080 }

    /// The colors of a style, and those of its flash: white letters with the color of the glow or of the letters around them. White
    /// letters flash in the color of the glow instead.
    static func colors(sung: String, next: String, outline: String, glow: String) -> (sung: String, next: String, outline: String, flash: String, flashOutline: String) {
        func code(_ hex: String, _ fallback: String) -> String { ASSExporter.assColorCode(fromHex: hex) ?? fallback }
        let sung = code(sung, "&HFFC85E&"), glow = code(glow, sung), white = "&HFFFFFF&"
        return (sung, code(next, white), code(outline, "&H141414&"), sung == white ? (glow == white ? "&H5ED7FF&" : glow) : white, glow)
    }

    // MARK: Tracks

    private struct Motion {
        var scale = KaraokeTrack.constant(100)
        /// Added to what the look has.
        var blur = KaraokeTrack.constant(0)
        var outline = KaraokeTrack.constant(0)
        var spacing = KaraokeTrack.constant(0)
        var angle = KaraokeTrack.constant(0)
        /// From 0 to 1.
        var flash = KaraokeTrack.constant(0)
        /// From 0, which is all there, to 255.
        var alpha = KaraokeTrack.constant(0)
        /// Pixels along the direction of reading, and away from the line.
        var slide = KaraokeTrack.constant(0)
        var hop = KaraokeTrack.constant(0)
        // 19g
        /// Factors of the scale.
        var wide = KaraokeTrack.constant(1)
        var tall = KaraokeTrack.constant(1)
        /// Degrees around the direction of reading, and across it.
        var lean = KaraokeTrack.constant(0)
        var spin = KaraokeTrack.constant(0)
        /// From 0 to 4 once through the rainbow.
        var hue = KaraokeTrack.constant(0)
        /// From 0, the color of sung syllables, to 1, the one of those that come next.
        var faded = KaraokeTrack.constant(0)
        /// How much of a letter is there. Nil when all of the line comes and goes together.
        var presence: KaraokeTrack?
    }

    /// Whole hundredths of a second, and never more than half of the line.
    private func length(_ amount: KaraokeEffectAmount, _ usual: Double) -> Int { min(max(1, Int((usual / amount.safe.speed / 10).rounded())), durationCs / 2) * 10 }

    /// From a value to the usual one while the line comes in, and to another one while it goes out.
    private func track(
        _ effect: KaraokeLineEffect, _ usualMs: Double, rest: Double, from: (Double) -> Double, to: (Double) -> Double, overshoot: Double = 0
    ) -> KaraokeTrack {
        var points: [(Int, Double)] = []
        if let amount = animation.entrances[effect] {
            let ms = length(amount, usualMs), top = ms * 7 / 100 * 10, strength = amount.safe.intensity
            points.append((0, from(strength)))
            if overshoot > 0, top > 0, top < ms { points.append((top, rest + overshoot * strength)) }
            points.append((ms, rest))
        }
        if let amount = animation.exits[effect] {
            points += [(durationMs - length(amount, usualMs), rest), (durationMs, to(amount.safe.intensity))]
        }
        return points.isEmpty ? .constant(rest) : KaraokeTrack(points)
    }

    private var fades: (in: Int, out: Int) {
        (animation.entrances[.fade].map { length($0, 250) } ?? 0, animation.exits[.fade].map { length($0, 250) } ?? 0)
    }

    /// How much of the line can be seen, for the events that `\fad` has no words for.
    private var opacity: KaraokeTrack {
        let (start, end) = fades
        return KaraokeTrack((start > 0 ? [(0, 0), (start, 1)] : [(0, 1)]) + (end > 0 ? [(durationMs - end, 1), (durationMs, 0)] : []))
    }

    /// How far the curtain is open, and how far it has closed again from the other side.
    private var curtain: (open: KaraokeTrack, closed: KaraokeTrack) {
        let start = animation.entrances[.wipe].map { length($0, 500) }, end = animation.exits[.wipe].map { length($0, 500) }
        return (start.map { KaraokeTrack([(0, 0), ($0, 1)]) } ?? .constant(1), end.map { KaraokeTrack([(durationMs - $0, 0), (durationMs, 1)]) } ?? .constant(0))
    }

    private var lineMotion: Motion {
        var motion = Motion()
        motion.scale = track(.scale, 300, rest: 100, from: { max(5, 100 - 50 * $0) }, to: { max(5, 100 - 50 * $0) }, overshoot: 8)
        motion.blur = track(.blur, 350, rest: 0, from: { 12 * scale * $0 }, to: { 12 * scale * $0 })
        motion.spacing = track(.tracking, 450, rest: 0, from: { -0.15 * fontSize * $0 }, to: { 0.25 * fontSize * $0 })
        motion.slide = track(.slide, 400, rest: 0, from: { -0.08 * canvas.width * $0 }, to: { 0.08 * canvas.width * $0 })
        motion.lean = track(.flip3D, 420, rest: 0, from: { _ in 90 }, to: { _ in -90 })
        drop(&motion)
        return motion
    }

    /// 19g: falls from above, gives way as it lands, and falls out of the line in the end.
    private func drop(_ motion: inout Motion) {
        let entrance = animation.entrances[.dropBounce], exit = animation.exits[.dropBounce]
        guard entrance != nil || exit != nil else { return }
        var away: [(Int, Double)] = [], wide: [(Int, Double)] = [], tall: [(Int, Double)] = []
        if let amount = entrance?.safe {
            let ms = length(amount, 400), landed = ms * 6 / 100 * 10, squashed = ms * 75 / 1000 * 10, give = 0.12 * amount.intensity // grid: ok a share of time and size
            away += [(0, 36 * unit * amount.intensity), (landed, 0)]
            if landed > 0, landed < squashed, squashed < ms {
                wide += [(landed, 1), (squashed, 1 + give), (ms, 1)]
                tall += [(landed, 1), (squashed, 1 - give), (ms, 1)]
            }
        }
        if let amount = exit?.safe { away += [(durationMs - length(amount, 300), 0), (durationMs, -36 * unit * amount.intensity)] }
        motion.hop = KaraokeTrack(away)
        if !wide.isEmpty { (motion.wide, motion.tall) = (KaraokeTrack(wide), KaraokeTrack(tall)) }
    }

    /// 19g: the two halves of a row come from outside and leave the same way.
    private func converge(_ piece: KaraokeLineLayout.Piece, rows: [CGRect], _ motion: inout Motion) {
        guard animation.entrances[.splitHalfConverge] != nil || animation.exits[.splitHalfConverge] != nil else { return }
        let row = rows.first { $0.insetBy(dx: -1, dy: -1).contains(piece.center) } ?? box
        let side: Double = (isVertical ? piece.center.y < row.midY : piece.center.x < row.midX) ? -1 : 1
        let track = track(.splitHalfConverge, 420, rest: 0, from: { 40 * unit * side * $0 }, to: { 40 * unit * side * $0 })
        motion.slide = motion.slide.merged(with: track, +)
    }

    /// Up in the first half of the syllable and back down in the second one, faster or slower with its speed.
    private func beat(_ effect: KaraokeBeatEffect, _ syllable: Range<Int>, _ usual: Double) -> KaraokeTrack? {
        guard let amount = animation.beats[effect]?.safe, !syllable.isEmpty else { return nil }
        let half = max(10, Int((Double(syllable.count) / 2 / amount.speed).rounded())), start = syllable.lowerBound
        return KaraokeTrack([(start, 0), (start + half, usual * amount.intensity), (start + 2 * half, 0)])
    }

    private func motion(of piece: KaraokeLineLayout.Piece, on line: Motion) -> Motion {
        let syllable = (piece.startCs * 10)..<(piece.endCs * 10)
        var motion = line
        if let pop = beat(.pop, syllable, 0.22) { motion.scale = line.scale.merged(with: pop) { $0 * (1 + $1) } }
        if let surge = beat(.glow, syllable, 1) {
            motion.blur = line.blur.merged(with: surge) { $0 + 6 * scale * $1 }
            motion.outline = surge.map { 2.5 * scale * $0 }
        }
        if let flash = beat(.flash, syllable, 1) { motion.flash = flash.map { min(1, $0) } }
        if let breath = beat(.breathe, syllable, 0.08 * fontSize) { motion.spacing = line.spacing.merged(with: breath, +) }
        if let tilt = beat(.tilt, syllable, 6) { motion.angle = tilt }
        if let dim = animation.beats[.dimUnsung]?.safe {
            let clear = max(10, Int((Double(syllable.count) / 2 / dim.speed).rounded()))
            motion.alpha = KaraokeTrack([(syllable.lowerBound, min(230, 150 * dim.intensity)), (syllable.lowerBound + clear, 0)])
        }
        if let dim = animation.beats[.fadeSung]?.safe {
            let sung = KaraokeTrack([(syllable.upperBound, 0), (syllable.upperBound + max(10, Int((300 / dim.speed).rounded())), min(230, 130 * dim.intensity))])
            motion.alpha = motion.alpha.merged(with: sung) { max($0, $1) }
        }
        let hop = hop(syllable, on: line)
        motion.hop = line.hop.points.count > 1 ? line.hop.merged(with: hop, +) : hop
        addNewBeats(syllable, piece, on: line, &motion)
        return motion
    }

    // MARK: 19g beats

    private func addNewBeats(_ syllable: Range<Int>, _ piece: KaraokeLineLayout.Piece, on line: Motion, _ motion: inout Motion) {
        guard !syllable.isEmpty else { return }
        let start = syllable.lowerBound
        /// The time that a beat takes, in hundredths of a second.
        func span(_ amount: KaraokeEffectAmount, atLeast: Int) -> Int { max(atLeast, Int((Double(syllable.count) / amount.speed / 10).rounded()) * 10) }
        if let elastic = animation.beats[.elasticSquashStretch]?.safe {
            let span = span(elastic, atLeast: 40), force = elastic.intensity
            func track(_ first: Double, _ second: Double) -> KaraokeTrack {
                KaraokeTrack([(start, 1), (start + span / 4, max(0.3, 1 + first * force)), (start + span * 11 / 20, max(0.3, 1 + second * force)), (start + span, 1)])
            }
            motion.wide = line.wide.merged(with: track(0.18, -0.06), *)
            motion.tall = line.tall.merged(with: track(-0.16, 0.08), *)
        }
        if let turn = animation.beats[.spin3D]?.safe {
            let around = KaraokeTrack([(start, 0), (start + span(turn, atLeast: 80), 360)])
            if turn.intensity > 1.25 { motion.lean = line.lean.merged(with: around, +) } else { motion.spin = around }
        }
        if let rainbow = animation.beats[.rainbowHueCycle]?.safe {
            let span = span(rainbow, atLeast: 40)
            motion.hue = KaraokeTrack((0...4).map { (start + span * $0 / 4, Double($0)) })
        }
        if animation.fillEffect == .reverseFade { motion.faded = KaraokeTrack([(start, 0), (syllable.upperBound, 1)]) }
        shake(syllable, piece, on: line, &motion)
    }

    /// Each step is a move, so each is an event. A sweep would start again in every one of them, so it stays whole and shakes around
    /// its middle.
    private func shake(_ syllable: Range<Int>, _ piece: KaraokeLineLayout.Piece, on line: Motion, _ motion: inout Motion) {
        guard let amount = animation.beats[.shakeJitter]?.safe else { return }
        let span = min(syllable.count, max(80, Int(Double(syllable.count) / amount.speed))), steps = min(6, span / 40), length = steps > 0 ? span / steps / 10 * 10 : 0
        guard steps >= 2, length >= 10, line.slide.changes(in: syllable).isEmpty, line.hop.changes(in: syllable).isEmpty else { return }
        var dice = KaraokeDice(seed: seed, syllable: piece.startCs, particle: -1)
        func track(_ low: Double, _ high: Double) -> KaraokeTrack {
            KaraokeTrack((0...steps).map { step in
                let isOut = step > 0 && step < steps
                return (syllable.lowerBound + step * length, isOut ? dice.between(low, high) * (step.isMultiple(of: 2) ? -1 : 1) * amount.intensity : 0)
            })
        }
        if fill == .kf {
            motion.angle = motion.angle.merged(with: track(1.2, 2.4), +)
        } else {
            motion.slide = motion.slide.merged(with: track(2 * unit, 4 * unit), +)
            motion.hop = motion.hop.merged(with: track(-2 * unit, 3 * unit), +)
        }
    }

    /// From a color of `.ass` around the circle of hues and back. White and gray have no hue, so they get a clear one on the way.
    static func rainbow(_ color: String, intensity: Double) -> [String] {
        let digits = Array(color.filter(\.isHexDigit).suffix(6)), parts = stride(from: 0, to: digits.count - 1, by: 2).map { Double(Int(String(digits[$0...($0 + 1)]), radix: 16) ?? 0) / 255 }
        guard parts.count == 3 else { return Array(repeating: color, count: 5) }
        let (blue, green, red) = (parts[0], parts[1], parts[2]), high = max(red, green, blue), range = high - min(red, green, blue)
        let hue = range == 0 ? 0 : high == red ? (green - blue) / range : high == green ? 2 + (blue - red) / range : 4 + (red - green) / range
        let strength = min(1, max(high > 0 ? range / high : 0, 0.75) * (0.5 + 0.5 * intensity)), light = max(high, 0.95)
        return [color] + (1...3).map { step in
            func part(_ offset: Double) -> Int {
                let place = (offset + hue + 1.5 * Double(step) + 12).truncatingRemainder(dividingBy: 6)
                return Int((255 * light * (1 - strength * max(0, min(place, 4 - place, 1)))).rounded())
            }
            return String(format: "&H%02X%02X%02X&", part(1), part(3), part(5))
        } + [color]
    }

    /// Up and down once. One event moves only once, so the way down is an event of its own. A sweep must not be cut in two, so the
    /// syllable then lands right after it was sung. A syllable that still slides does not hop.
    private func hop(_ syllable: Range<Int>, on line: Motion) -> KaraokeTrack {
        guard let amount = animation.beats[.hop]?.safe, syllable.count >= 20 else { return .constant(0) }
        let height = 0.3 * fontSize * amount.intensity, half = syllable.count / 20 * 10
        let rise = min(half, max(10, Int((Double(syllable.count) / 2 / amount.speed / 10).rounded()) * 10)), start = syllable.lowerBound, end = syllable.upperBound
        let settles = fill == .kf && durationMs - end >= 40
        let points: [(ms: Int, value: Double)] = settles ? [(start, 0), (start + rise, height), (end, height), (end + min(rise, durationMs - end), 0)]
            : fill == .kf ? [(start, 0), (start + rise, height), (end - rise, height), (end, 0)]
            : [(start, 0), (start + rise, height), (start + 2 * rise, 0)]
        let window = start..<(points.last?.ms ?? end)
        return line.slide.changes(in: window).isEmpty && line.hop.changes(in: window).isEmpty ? KaraokeTrack(points) : .constant(0)
    }

    // MARK: Events

    /// 19g: what the clips of an event need to know about its text.
    private struct Reach {
        /// Where the letters are along the direction of reading, and the place of the first of them in the line.
        var edges: [Double] = []
        var first = 0
        var count = 0
        /// Across the direction of reading.
        var rows: [ClosedRange<Double>] = []
    }

    private func across(_ box: CGRect) -> ClosedRange<Double> { isVertical ? box.minX...box.maxX : box.minY...box.maxY }

    /// The whole line in one event. A line that slides in and out again needs two, because an event moves only once.
    func lineEvents(
        _ syllables: [KaraokeTimedText], layout: KaraokeLineLayout = KaraokeLineLayout(), anchor: Anchor, look: Look, escape: (String) -> String = { $0 }
    ) -> [KaraokeAnimatedEvent] {
        guard durationCs > 0 else { return [] }
        let motion = lineMotion, moves = motion.slide.changes(in: 0..<durationMs) + motion.hop.changes(in: 0..<durationMs)
        var cut: Int?
        if let entered = moves.filter({ $0.start < durationMs / 2 }).map(\.end).max(), let leaves = moves.map(\.start).filter({ $0 >= durationMs / 2 }).min() {
            // Between two syllables, so no sweep is cut. Without such a moment, the last sweep is a little faster.
            let edges = syllables.flatMap { [$0.startCs * 10, $0.endCs * 10] }
            cut = edges.last { $0 >= entered && $0 <= leaves } ?? leaves
        }
        let windows = cut.map { [0..<$0, $0..<durationMs] } ?? [0..<durationMs]
        let usesAlpha = windows.contains { fade(in: $0) == nil }
        // Rows that are typed at the same time follow the longest one.
        let rows = layout.rows.isEmpty ? [box] : layout.rows, longest = rows.max { (isVertical ? $0.height : $0.width) < (isVertical ? $1.height : $1.width) } ?? box
        let edges = animation.needsLetters ? layout.pieces.filter { across(longest).contains(isVertical ? $0.center.x : $0.center.y) }.flatMap { $0.edges(isVertical: isVertical) } : []
        let reach = Reach(edges: edges, count: edges.count, rows: rows.map(across))
        return windows.filter { !$0.isEmpty }.flatMap { window in
            let place = self.place(anchor.point, motion, in: window, isMoving: anchor.isFixed || !moves.isEmpty), text = fillText(syllables, in: window, escape: escape)
            return bands(look, reach, in: window, isLead: false).map { band in
                let head = tags + place + overrides(motion, look, in: window, isLead: false, usesAlpha: usesAlpha, band: band, reach: reach)
                return KaraokeAnimatedEvent(
                    startCs: window.lowerBound / 10, endCs: window.upperBound / 10, layer: look.layer, text: (head.isEmpty ? "" : "{\(head.joined())}") + text
                )
            }
        }
    }

    /// A text with a place of its own: a syllable, or one letter of it while it comes in or goes out.
    private struct Cell {
        var text: String
        var center: CGPoint
        var motion: Motion
        var reach: Reach
        /// Before the syllable is sung, while it is, and after it.
        var phases: [Range<Int>]
    }

    /// Every syllable alone, at the place that it has in the line.
    func syllableEvents(
        _ pieces: [KaraokeLineLayout.Piece], rows: [CGRect] = [], look: Look, escape: (String) -> String = { $0 }
    ) -> [KaraokeAnimatedEvent] {
        guard durationCs > 0 else { return [] }
        let cells = cells(pieces, rows: rows).map { cell in (cell, cell.phases.map { moves(cell.motion, in: $0) }) }
        let usesAlpha = !animation.beats.keys.allSatisfy { $0 != .dimUnsung && $0 != .fadeSung }
            || cells.contains { $0.0.motion.presence != nil || $0.1.joined().contains { fade(in: $0) == nil } }
        return cells.flatMap { cell, phases in
            phases.enumerated().flatMap { phase, windows in
                windows.enumerated().flatMap { place, window in
                    let isLead = phase == 0, isSung = phase == 1
                    return bands(look, cell.reach, in: window, isLead: isLead).map { band in
                        var head = ["\\an5"] + self.place(cell.center, cell.motion, in: window, isMoving: true) + tags
                        if isLead, let next = look.colors?.next { head.append("\\1c\(next)") }
                        head += overrides(cell.motion, look, in: window, isLead: isLead, usesAlpha: usesAlpha, band: band, reach: cell.reach)
                        if isSung, place == 0, look.colors != nil { head.append("\(fill.tag)\(window.count / 10)") }
                        return KaraokeAnimatedEvent(
                            startCs: window.lowerBound / 10, endCs: window.upperBound / 10, layer: look.layer + (isSung && look.colors != nil ? 1 : 0),
                            text: "{\(head.joined())}\(escape(cell.text))"
                        )
                    }
                }
            }
        }
    }

    private func cells(_ pieces: [KaraokeLineLayout.Piece], rows: [CGRect]) -> [Cell] {
        let line = lineMotion, count = animation.needsLetters ? pieces.reduce(0) { $0 + $1.text.count } : 0
        let arrival = stagger(animation.entrances[.splitCharStagger], letters: count), departure = stagger(animation.exits[.splitCharStagger], letters: count)
        var first = 0
        return pieces.flatMap { piece -> [Cell] in
            var own = line
            converge(piece, rows: rows, &own)
            let start = piece.startCs * 10, end = piece.endCs * 10, edges = animation.needsLetters ? piece.edges(isVertical: isVertical) : []
            // The middle of the letters of a row is the middle of the row.
            let middle = isVertical ? piece.center.x : piece.center.y, height = (rows.first.map(across) ?? across(box)).upperBound - (rows.first.map(across) ?? across(box)).lowerBound
            var reach = Reach(edges: edges, first: first, count: count, rows: [(middle - height / 2)...(middle + height / 2)])
            defer { first += piece.text.count }
            guard arrival != nil || departure != nil, !edges.isEmpty else {
                return [Cell(text: piece.text, center: piece.center, motion: motion(of: piece, on: own), reach: reach, phases: [0..<start, start..<end, end..<durationMs])]
            }
            // Letters come alone only when all of them are there before the syllable is sung. Otherwise it comes as a whole.
            let last = first + edges.count - 1, arrives = arrival.map { $0.time(first)...($0.time(last) + $0.rise) }
            let exitStart = departure.map { durationMs - $0.time(count - 1) - $0.rise } ?? durationMs, leaves = departure.map { (exitStart + $0.time(first))...(exitStart + $0.time(last) + $0.rise) }
            let comesInLetters = arrives.map { $0.upperBound <= start } ?? false, leavesInLetters = leaves.map { $0.lowerBound >= end } ?? false
            var there: [(Int, Double)] = [], away: [(Int, Double)] = []
            if let arrival, let arrives, !comesInLetters {
                there += [(arrives.lowerBound, 0), (arrives.lowerBound + arrival.rise, 1)]
                away += [(arrives.lowerBound, -arrival.height), (arrives.lowerBound + arrival.rise, 0)]
            }
            if let departure, let leaves, !leavesInLetters {
                there += [(leaves.lowerBound, 1), (leaves.lowerBound + departure.rise, 0)]
                away += [(leaves.lowerBound, 0), (leaves.lowerBound + departure.rise, departure.height)]
            }
            if !away.isEmpty { own.hop = own.hop.merged(with: KaraokeTrack(away), +) }
            var motion = motion(of: piece, on: own)
            motion.presence = there.isEmpty ? .constant(1) : KaraokeTrack(there)
            // A syllable in one piece looks better than its letters side by side, so they stay alone no longer than they have to.
            let whole = comesInLetters ? arrives.map { start - $0.upperBound >= 100 ? $0.upperBound : start } ?? 0 : 0
            let apart = leavesInLetters ? leaves.map { $0.lowerBound - end >= 100 ? $0.lowerBound : end } ?? durationMs : durationMs
            func letters(_ window: (Int) -> Range<Int>, isLead: Bool, _ change: (Int) -> (there: KaraokeTrack, away: KaraokeTrack)) -> [Cell] {
                var left = (isVertical ? piece.center.y : piece.center.x) - piece.length / 2
                return zip(piece.text, edges).enumerated().compactMap { place, letter in
                    let middle = (left + letter.1) / 2, window = window(first + place), change = change(first + place)
                    defer { left = letter.1 }
                    guard !letter.0.isWhitespace, !window.isEmpty else { return nil }
                    var single = motion, spot = reach
                    single.presence = change.there
                    single.hop = motion.hop.merged(with: change.away, +)
                    (spot.edges, spot.first) = ([letter.1], first + place)
                    return Cell(
                        text: String(letter.0), center: isVertical ? CGPoint(x: piece.center.x, y: middle) : CGPoint(x: middle, y: piece.center.y), motion: single, reach: spot,
                        phases: isLead ? [window, 0..<0, 0..<0] : [0..<0, 0..<0, window]
                    )
                }
            }
            var cells: [Cell] = []
            if comesInLetters, let arrival {
                cells += letters({ arrival.time($0)..<max(arrival.time($0), whole) }, isLead: true) {
                    let time = arrival.time($0)
                    return (KaraokeTrack([(time, 0), (time + arrival.rise, 1)]), KaraokeTrack([(time, -arrival.height), (time + arrival.rise, 0)]))
                }
            }
            reach.edges = edges
            cells.append(Cell(text: piece.text, center: piece.center, motion: motion, reach: reach, phases: [whole..<max(whole, start), start..<end, end..<max(end, apart)]))
            if leavesInLetters, let departure {
                cells += letters({ apart..<max(apart, exitStart + departure.time($0) + departure.rise) }, isLead: false) {
                    let time = exitStart + departure.time($0)
                    return (KaraokeTrack([(time, 1), (time + departure.rise, 0)]), KaraokeTrack([(time, 0), (time + departure.rise, departure.height)]))
                }
            }
            return cells
        }
    }

    /// 19g: letters that come or go one after the other, within half of the line.
    private struct Stagger {
        var step: Double
        /// How long each of them takes, and from how far it comes.
        var rise: Int
        var height: Double

        func time(_ letter: Int) -> Int { Int(step * Double(letter) / 10) * 10 }
    }

    private func stagger(_ amount: KaraokeEffectAmount?, letters: Int) -> Stagger? {
        let half = durationCs / 2 * 10
        guard let amount = amount?.safe, letters > 0, half >= 20 else { return nil }
        let rise = min(half, max(20, Int((18 / amount.speed).rounded()) * 10))
        return Stagger(step: min(35 / amount.speed, Double(half - rise) / Double(max(1, letters - 1))), rise: rise, height: 0.3 * fontSize * amount.intensity) // grid: ok how far a letter rises in a script, not layout
    }

    /// Divides a part of the line where a second move starts.
    private func moves(_ motion: Motion, in window: Range<Int>) -> [Range<Int>] {
        guard !window.isEmpty else { return [] }
        let starts = (motion.slide.changes(in: window) + motion.hop.changes(in: window)).map(\.start).sorted().dropFirst()
        let edges = [window.lowerBound] + starts + [window.upperBound]
        return zip(edges, edges.dropFirst()).filter { $0 < $1 }.map { $0..<$1 }
    }

    /// `{\k12}{\kf20}ko{\kf31}no `, from a moment of the line on. Syllables that were sung before it are `\k0`.
    private func fillText(_ syllables: [KaraokeTimedText], in window: Range<Int>, escape: (String) -> String) -> String {
        let from = window.lowerBound / 10, to = window.upperBound / 10
        let next = syllables.firstIndex { from == 0 || $0.startCs >= from && $0.endCs > from } ?? syllables.count
        return syllables.enumerated().map { place, syllable in
            let text = escape(syllable.text)
            guard place >= next else { return "{\\k0}\(text)" }
            let lead = place == next ? syllable.startCs - from : 0, end = syllable.startCs < to ? min(syllable.endCs, to) : syllable.endCs
            return (lead > 0 ? "{\\k\(lead)}" : "") + "{\(fill.tag)\(end - syllable.startCs)}\(text)"
        }.joined()
    }

    // MARK: Tags

    static func pixels(_ value: Double) -> String { ASSNumber.format(value, maxFractionDigits: 1) }

    /// `\pos`, or `\move` while the text slides or hops. Hops go away from the line: up, and to the right of a column.
    private func place(_ center: CGPoint, _ motion: Motion, in window: Range<Int>, isMoving: Bool) -> [String] {
        guard isMoving else { return [] }
        func point(at ms: Int) -> String {
            let along = motion.slide.value(at: ms), away = motion.hop.value(at: ms)
            return isVertical ? "\(Self.pixels(center.x + away)),\(Self.pixels(center.y + along))"
                : "\(Self.pixels(center.x + along)),\(Self.pixels(center.y - away))"
        }
        // 19g: two moves at the same time are one, from where the first starts to where the last ends.
        let moves = motion.slide.changes(in: window) + motion.hop.changes(in: window)
        guard let start = moves.map(\.start).min(), let end = moves.map(\.end).max(), point(at: start) != point(at: end) else {
            return ["\\pos(\(point(at: window.lowerBound)))"]
        }
        return ["\\move(\(point(at: start)),\(point(at: end)),\(start - window.lowerBound),\(end - window.lowerBound))"]
    }

    /// Nil when an event starts or ends in the middle of a fade, which `\fad` cannot say. The event then has `\alpha` for it.
    private func fade(in window: Range<Int>) -> [String]? {
        let (start, end) = fades
        guard window.lowerBound == 0 || window.lowerBound >= start, window.upperBound == durationMs || window.upperBound <= durationMs - end else { return nil }
        let (opening, closing) = (window.lowerBound == 0 ? start : 0, window.upperBound == durationMs ? end : 0)
        return opening + closing > 0 ? ["\\fad(\(opening),\(closing))"] : []
    }

    /// Every value at the start of an event, and a `\t` for each change in it. Changes at the same time share one.
    private func overrides(
        _ motion: Motion, _ look: Look, in window: Range<Int>, isLead: Bool, usesAlpha: Bool, band: Band? = nil, reach: Reach = Reach()
    ) -> [String] {
        var start: [String] = [], steps: [(from: Int, to: Int, tags: String)] = []
        func write(_ first: String, _ changes: [(start: Int, end: Int, tag: String)], _ rest: String?) {
            var last = first, isChanged = false
            for change in changes where change.tag != last {
                (last, isChanged) = (change.tag, true)
                let (from, to) = (change.start - window.lowerBound, change.end - window.lowerBound)
                if let place = steps.firstIndex(where: { $0.from == from && $0.to == to }) { steps[place].tags += change.tag } else { steps.append((from, to, change.tag)) }
            }
            if isChanged || first != rest { start.append(first) }
        }
        func add(_ track: KaraokeTrack, rest: Double?, _ tag: (Double) -> String) {
            write(tag(track.value(at: window.lowerBound)), track.changes(in: window).map { ($0.start, $0.end, tag($0.to)) }, rest.map(tag))
        }
        /// 19g: values that share a tag, such as both sides of a scale.
        func add(_ tracks: [KaraokeTrack], rest: [Double]?, _ tag: ([Double]) -> String) {
            let changes = Self.changes(tracks, in: window).map { ($0.start, $0.end, tag($0.to)) }
            write(tag(tracks.map { $0.value(at: window.lowerBound) }), changes, rest.map(tag))
        }
        /// 19g: a full turn is where it began.
        func addTurn(_ track: KaraokeTrack, _ name: String) {
            write("\\\(name)\(Self.pixels(track.value(at: window.lowerBound).truncatingRemainder(dividingBy: 360)))",
                  track.changes(in: window).map { ($0.start, $0.end, "\\\(name)\(Self.pixels($0.to))") }, "\\\(name)0")
        }
        let fade = fade(in: window)
        start += fade ?? []
        if usesAlpha {
            var alpha = fade == nil ? motion.alpha.merged(with: opacity) { 255 - (255 - $0) * $1 } : motion.alpha
            if let presence = motion.presence { alpha = alpha.merged(with: presence) { 255 - (255 - $0) * $1 } }
            add(alpha, rest: nil) { String(format: "\\alpha&H%02X&", Int(min(255, max(0, $0)).rounded())) }
        }
        if motion.wide.points.count > 1 {
            add([motion.scale, motion.wide, motion.tall], rest: [100, 1, 1]) { "\\fscx\(Self.pixels($0[0] * $0[1]))\\fscy\(Self.pixels($0[0] * $0[2]))" }
        } else {
            add(motion.scale, rest: 100) { "\\fscx\(Self.pixels($0))\\fscy\(Self.pixels($0))" }
        }
        add(motion.spacing, rest: 0) { "\\fsp\(Self.pixels($0))" }
        add(motion.blur.map { $0 + look.blur }, rest: 0) { "\\blur\(Self.pixels($0))" }
        // `\ko` shows the outline of a syllable only once it is sung.
        let outline = isLead && fill == .ko ? KaraokeTrack.constant(0) : motion.outline.map { $0 + look.outline }
        add(outline, rest: look.outline) { "\\bord\(Self.pixels($0))" }
        if isVertical { add(motion.angle.map { $0 - 90 }, rest: nil) { "\\frz\(Self.pixels($0))" } } else { add(motion.angle, rest: 0) { "\\frz\(Self.pixels($0))" } }
        // A column is turned already, so what leans in a row spins in it.
        addTurn(motion.lean, isVertical ? "fry" : "frx")
        addTurn(motion.spin, isVertical ? "frx" : "fry")
        if let colors = look.colors, !isLead {
            let sung = band?.tint.map { Self.mix(colors.sung, colors.next, $0) } ?? colors.sung
            let hues = motion.hue.points.count > 1 ? Self.rainbow(sung, intensity: animation.beats[.rainbowHueCycle]?.safe.intensity ?? 1) : []
            add([motion.flash, motion.hue, motion.faded], rest: sung == colors.sung ? [0, 0, 0] : nil) { values in
                let stop = min(3, Int(values[1])), base = hues.isEmpty ? Self.mix(sung, colors.next, values[2]) : Self.mix(hues[stop], hues[stop + 1], values[1] - Double(stop))
                return "\\1c\(Self.mix(base, colors.flash, values[0]))\\3c\(Self.mix(colors.outline, colors.flashOutline, values[0]))"
            }
        }
        if let clip = band != nil || opensInSteps ? clipTags(in: window, band: band, reach: reach) : curtainTags(in: window) { write(clip.first, clip.changes, nil) }
        return start + steps.sorted { ($0.from, $0.to) < ($1.from, $1.to) }.map { "\\t(\($0.from),\($0.to),\($0.tags))" }
    }

    /// The straight parts of several values together, each to what all of them are at its end.
    private static func changes(_ tracks: [KaraokeTrack], in window: Range<Int>) -> [(start: Int, end: Int, to: [Double])] {
        let times = Set(tracks.flatMap { $0.points.map(\.ms) }).sorted()
        return zip(times, times.dropFirst()).compactMap { from, to in
            let start = max(from, window.lowerBound), end = min(to, window.upperBound)
            guard start < end, tracks.contains(where: { $0.value(at: from) != $0.value(at: to) }) else { return nil }
            return (start, end, tracks.map { $0.value(at: end) })
        }
    }

    /// Between two colors like `&H00FF00&`.
    static func mix(_ a: String, _ b: String, _ part: Double) -> String {
        func parts(_ code: String) -> [Double] {
            let digits = Array(code.filter(\.isHexDigit).suffix(6))
            return stride(from: 0, to: digits.count - 1, by: 2).map { Double(Int(String(digits[$0...($0 + 1)]), radix: 16) ?? 0) }
        }
        let share = min(1, max(0, part))
        return "&H" + zip(parts(a), parts(b)).map { String(format: "%02X", Int(($0 + ($1 - $0) * share).rounded())) }.joined() + "&"
    }

    // MARK: The curtain

    /// The text with everything around it that is drawn, so the curtain never cuts an outline, a glow or a syllable that moves.
    func curtainBox(looks: [Look], pieces: [KaraokeLineLayout.Piece]) -> CGRect {
        let line = lineMotion
        let motions = isSplit ? pieces.map { piece in
            var own = line
            converge(piece, rows: [], &own)
            return motion(of: piece, on: own)
        } : [line]
        func peak(_ track: KeyPath<Motion, KaraokeTrack>) -> Double { motions.map { $0[keyPath: track].peak }.max() ?? 0 }
        // A blur reaches about twice as far as its number says.
        let around = looks.map { $0.outline + peak(\.outline) + $0.shadow + 2 * ($0.blur + peak(\.blur)) }.max() ?? 0
        let pad = (around + 2).rounded(.up)
        // A line grows as a whole, and a syllable of a split line only around its own middle.
        let along = isVertical ? box.height : box.width, across = isVertical ? box.width : box.height
        let longest = isSplit ? pieces.map(\.length).max() ?? 0 : along, letters = Double(isSplit ? pieces.map(\.text.count).max() ?? 0 : pieces.reduce(0) { $0 + $1.text.count })
        let turn = sin(peak(\.angle) * .pi / 180), wide = max(0, peak(\.scale) / 100 * peak(\.wide) - 1), tall = max(0, peak(\.scale) / 100 * peak(\.tall) - 1)
        // 19g: what turns toward you gets larger.
        let near = motions.contains { $0.lean.points.count > 1 || $0.spin.points.count > 1 } ? 0.2 * across : 0
        // 19g: some effects go below the line too.
        let below = max(0, -(motions.map(\.hop.floor).min() ?? 0), animation.needsLetters && isSplit ? 0.6 * fontSize : 0)
        let side = wide * longest / 2 + max(0, peak(\.spacing)) * letters / 2 + turn * across / 2, top = tall * across + turn * longest / 2 + near + below
        let hop = peak(\.hop), back = motions.map(\.slide.floor).min() ?? 0, forth = motions.map(\.slide.peak).max() ?? 0
        let grown = isVertical
            ? CGRect(x: box.minX - top, y: box.minY - side + back, width: box.width + 2 * top + hop, height: box.height + 2 * side + forth - back)
            : CGRect(x: box.minX - side + back, y: box.minY - top - hop, width: box.width + 2 * side + forth - back, height: box.height + 2 * top + hop)
        return grown.insetBy(dx: -pad, dy: -pad).integral
    }

    /// Set by the caller, so the line, its glow and its ruby all have the same curtain.
    var curtainFrame: CGRect = .null

    /// Nil while it is open, because it hides nothing then.
    private func curtainTags(in window: Range<Int>) -> (first: String, changes: [(start: Int, end: Int, tag: String)])? {
        guard !curtainFrame.isNull else { return nil }
        let curtain = curtain, frame = curtainFrame
        func clip(at ms: Int) -> String {
            let from = curtain.closed.value(at: ms), to = curtain.open.value(at: ms)
            func edge(_ part: Double) -> Int { Int((isVertical ? frame.minY + frame.height * part : frame.minX + frame.width * part).rounded()) }
            let (minX, minY, maxX, maxY) = (Int(frame.minX), Int(frame.minY), Int(frame.maxX), Int(frame.maxY))
            return isVertical ? "\\clip(\(minX),\(edge(from)),\(maxX),\(edge(to)))" : "\\clip(\(edge(from)),\(minY),\(edge(to)),\(maxY))"
        }
        let changes = curtain.open.changes(in: window) + curtain.closed.changes(in: window)
        let isOpen = curtain.open.value(at: window.lowerBound) == 1 && curtain.closed.value(at: window.lowerBound) == 0
        if isOpen, changes.isEmpty { return nil }
        return (clip(at: window.lowerBound), changes.map { (start: $0.start, end: $0.end, tag: clip(at: $0.end)) })
    }

    // MARK: 19g Bands and steps

    /// A part of a text across the direction of reading, as an event of its own.
    private struct Band {
        var across: ClosedRange<Double>
        /// How far down its row it is, from 0 to 1.
        var share: Double
        /// How much of the second color it has. Nil when it keeps the first.
        var tint: Double?
    }

    static let bandCount = 6

    /// Whether the curtain has other shapes than one straight edge.
    private var opensInSteps: Bool {
        [.typewriterReveal, .diagonalWipe].contains { animation.entrances[$0] != nil || animation.exits[$0] != nil }
    }

    private var usesClips: Bool { opensInSteps || animation.entrances[.wipe] != nil || animation.exits[.wipe] != nil }

    /// Everything that the clips of the line may show.
    private var stage: CGRect { curtainFrame.isNull ? CGRect(origin: .zero, size: canvas) : curtainFrame }

    /// Nil alone for an event that stays whole.
    private func bands(_ look: Look, _ reach: Reach, in window: Range<Int>, isLead: Bool) -> [Band?] {
        let hasColors = animation.fillEffect == .verticalGradient && look.colors != nil && !isLead
        guard !reach.rows.isEmpty, hasColors || leans(in: window) else { return [nil] }
        let outer = across(stage)
        return reach.rows.enumerated().flatMap { place, row in
            // Letters fill only the middle of their row. The first and the last band also have what is around them.
            let height = row.upperBound - row.lowerBound, low = row.lowerBound + (hasColors ? 0.16 * height : 0), high = row.upperBound - (hasColors ? 0.14 * height : 0)
            func edge(_ number: Int) -> Double {
                switch number {
                case 0: place == 0 ? outer.lowerBound : row.lowerBound
                case Self.bandCount: place == reach.rows.count - 1 ? outer.upperBound : row.upperBound
                default: (low + (high - low) * Double(number) / Double(Self.bandCount)).rounded()
                }
            }
            return (0..<Self.bandCount).map { number in
                let share = (Double(number) + 0.5) / Double(Self.bandCount), from = edge(number)
                return Band(across: from...max(from, edge(number + 1)), share: share, tint: hasColors ? share : nil)
            }
        }
    }

    private var diagonal: (in: Int, out: Int) {
        (animation.entrances[.diagonalWipe].map { length($0, 550) } ?? 0, animation.exits[.diagonalWipe].map { length($0, 550) } ?? 0)
    }

    /// Whether the edge of a leaning curtain goes through the text in a part of the line.
    private func leans(in window: Range<Int>) -> Bool {
        let (start, end) = diagonal
        return window.lowerBound < start || end > 0 && window.upperBound > durationMs - end
    }

    /// Where a text can be seen along the direction of reading: a curtain, a leaning curtain and a typewriter at once.
    private func opening(_ share: Double, _ reach: Reach) -> (from: KaraokeTrack, to: KaraokeTrack) {
        let frame = stage, low = isVertical ? frame.minY : frame.minX, high = isVertical ? frame.maxY : frame.maxX, length = high - low, curtain = curtain
        var from = curtain.closed.map { low + length * $0 }, to = curtain.open.map { low + length * $0 }
        // The edge goes twice as far along the row as the row is high. The top is first.
        let slope = 2 * (reach.rows.first.map { $0.upperBound - $0.lowerBound } ?? fontSize), late = min(0.5, slope / max(1, length + slope))
        func edge(_ start: Int, _ ms: Int) -> KaraokeTrack {
            let lag = Double(ms) * late
            return KaraokeTrack([(start + Int(lag * share / 10) * 10, low), (start + ms - Int(lag * (1 - share) / 10) * 10, high)])
        }
        let (opens, closes) = diagonal
        if opens > 0 { to = to.merged(with: edge(0, opens), min) }
        if closes > 0 { from = from.merged(with: edge(durationMs - closes, closes), max) }
        if let step = typing(animation.entrances[.typewriterReveal], letters: reach.count) {
            to = to.merged(with: .steps(from: low, reach.edges.enumerated().map { place, edge in
                (Int(step * Double(reach.first + place + 1) / 10) * 10, place == reach.edges.count - 1 ? high : edge)
            }), min)
        }
        if let step = typing(animation.exits[.typewriterReveal], letters: reach.count) {
            from = from.merged(with: .steps(from: low, reach.edges.enumerated().map { place, edge in
                (durationMs - Int(step * Double(reach.count - 1 - reach.first - place) / 10) * 10, place == reach.edges.count - 1 ? high : edge)
            }), max)
        }
        return (from, to)
    }

    /// Milliseconds from letter to letter, so all of them take no more than half of the line.
    private func typing(_ amount: KaraokeEffectAmount?, letters: Int) -> Double? {
        guard let amount = amount?.safe, letters > 0 else { return nil }
        return min(45 / amount.speed, Double(durationCs / 2 * 10) / Double(letters))
    }

    private func clipTags(in window: Range<Int>, band: Band?, reach: Reach) -> (first: String, changes: [(start: Int, end: Int, tag: String)])? {
        let opening = opening(band?.share ?? 0.5, reach), frame = stage, across: ClosedRange<Double> = band?.across ?? self.across(frame)
        let isMoving = !Self.changes([opening.from, opening.to], in: window).isEmpty
        func clip(_ edges: [Double]) -> String {
            // While a clip moves, libass cuts off the fractions of all its sides, so bands share a pixel and leave no seam.
            let (low, high) = (Int(across.lowerBound.rounded()), Int(across.upperBound.rounded()) + (band != nil && isMoving ? 1 : 0)), (from, to) = (Int(edges[0].rounded()), Int(max(edges[0], edges[1]).rounded()))
            return isVertical ? "\\clip(\(low),\(from),\(high),\(to))" : "\\clip(\(from),\(low),\(to),\(high))"
        }
        let first = clip([opening.from.value(at: window.lowerBound), opening.to.value(at: window.lowerBound)])
        let changes = Self.changes([opening.from, opening.to], in: window).map { (start: $0.start, end: $0.end, tag: clip($0.to)) }
        let isOpen = first == clip(isVertical ? [frame.minY, frame.maxY] : [frame.minX, frame.maxX])
        if band == nil, isOpen, changes.isEmpty { return nil }
        return (first, changes)
    }

    // MARK: 19g Below the line

    /// When the line is where it belongs. A glow or an afterimage of its own would not follow it before and after that.
    private var settled: Range<Int> {
        let effects: [(KaraokeLineEffect, Double)] = [
            (.scale, 300), (.tracking, 450), (.slide, 400), (.wipe, 500), (.flip3D, 420), (.dropBounce, 400), (.diagonalWipe, 550), (.splitHalfConverge, 420),
        ]
        func longest(_ amounts: [KaraokeLineEffect: KaraokeEffectAmount]) -> Int { effects.compactMap { effect, usual in amounts[effect].map { length($0, usual) } }.max() ?? 0 }
        let start = longest(animation.entrances)
        return start..<max(start, durationMs - longest(animation.exits))
    }

    /// The glow of `dualLayerGlow` and the afterimage of a syllable, both around its middle.
    private func echoes(_ pieces: [KaraokeLineLayout.Piece], look: Look, escape: (String) -> String) -> [KaraokeAnimatedEvent] {
        let ghost = animation.beats[.ghostAfterimage]?.safe, hasGlow = animation.fillEffect == .dualLayerGlow, stays = settled
        guard let colors = look.colors, ghost != nil || hasGlow else { return [] }
        let shared = tags.filter { !$0.hasPrefix("\\an") }.joined() + (isVertical ? "\\frz-90" : "")
        func event(_ piece: KaraokeLineLayout.Piece, _ window: Range<Int>, _ tags: (Int) -> String) -> KaraokeAnimatedEvent? {
            let start = max(window.lowerBound, stays.lowerBound), end = min(window.upperBound, stays.upperBound)
            guard end - start >= 100 else { return nil }
            return KaraokeAnimatedEvent(
                startCs: start / 10, endCs: end / 10, layer: look.layer,
                text: "{\\an5\\pos(\(Self.pixels(piece.center.x)),\(Self.pixels(piece.center.y)))\(shared)\(tags(end - start))}\(escape(piece.text))"
            )
        }
        func blur(_ size: Double) -> String { "\\blur\(Self.pixels(size * unit))" }
        func glow(_ piece: KaraokeLineLayout.Piece) -> KaraokeAnimatedEvent? {
            event(piece, (piece.startCs * 10)..<(piece.endCs * 10 + 200)) { length in
                let color = colors.flashOutline, half = length / 2
                return "\\1c\(color)\\3c\(color)\\1a&H80&\\3a&H80&\\shad0\\bord\(Self.pixels(look.outline + 2 * unit))\(blur(4))"
                    + "\\t(0,\(half),\\3a&H40&\(blur(7)))\\t(\(half),\(length),\\1a&HFF&\\3a&HFF&\(blur(4)))"
            }
        }
        func echo(_ piece: KaraokeLineLayout.Piece, _ amount: KaraokeEffectAmount) -> KaraokeAnimatedEvent? {
            let start = piece.startCs * 10, length = Double(max(400, piece.endCs * 10 - start)) / amount.speed, size = Self.pixels(100 + 30 * amount.intensity)
            return event(piece, start..<(start + Int(length / 10) * 10)) { _ in
                "\\1c\(colors.sung)\\3c\(colors.flashOutline)\\shad0\\alpha&H90&\(blur(2))\\t(\\fscx\(size)\\fscy\(size)\\alpha&HFF&)"
            }
        }
        return pieces.filter { $0.endCs > $0.startCs }.flatMap { piece in
            [hasGlow ? glow(piece) : nil, ghost.flatMap { echo(piece, $0) }].compactMap(\.self)
        }
    }

    // MARK: All of a line

    /// The events of every look of a line, from the lowest layer up.
    func events(
        _ syllables: [KaraokeTimedText], layout: KaraokeLineLayout, anchor: Anchor, looks: [Look], curtain: CGRect? = nil, escape: (String) -> String = { $0 }
    ) -> [[KaraokeAnimatedEvent]] {
        var animator = self
        if usesClips { animator.curtainFrame = curtain ?? curtainBox(looks: looks, pieces: layout.pieces) }
        return looks.map { look in
            let text = isSplit ? animator.syllableEvents(layout.pieces, rows: layout.rows, look: look, escape: escape)
                : animator.lineEvents(syllables, layout: layout, anchor: anchor, look: look, escape: escape)
            // In the same layer, what comes first is below. The events of the glow keep to the text.
            return look.colors == nil ? text : animator.echoes(layout.pieces, look: look, escape: escape) + text + animator.particleEvents(layout.pieces, look: look)
        }
    }
}
