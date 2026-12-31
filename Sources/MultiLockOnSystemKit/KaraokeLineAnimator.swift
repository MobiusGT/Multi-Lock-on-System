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
///
/// 19h: this file has the motion of a line and writes the tags. What makes the cells of a line is in `KaraokeLetterFlights` and
/// `KaraokePopOff`, the bands and clips in `KaraokeClips`, the rest by the name of its slot. `KaraokeEventBudget` puts all of it
/// together and keeps a line within its limit.
struct KaraokeLineAnimator {
    func packTrailEvents(_ trail: KaraokePackTrail, hops: [KaraokeGuideHopArc], layer: Int, budget: Int) -> [KaraokeAnimatedEvent] {
        guard budget > 0 else { return [] }
        let shares = KaraokeEventBudget.trailShares(trail, hops: hops, limit: budget)
        return hops.indices.flatMap { i in
            var hop = hops[i]
            if i + 1 < hops.count { hop.nextHopLengthCs = hops[i + 1].length }
            return trail.draw(hop, animator: self, layer: layer, limit: shares[i])
        }
    }

    /// How a layer of the line is drawn. The glow is a layer of its own below the line.
    struct Look {
        /// Nil for a glow, which has one color.
        var colors: (sung: String, next: String, outline: String, flash: String, flashOutline: String)?
        /// All in pixels of the script.
        var outline: Double
        var shadow: Double
        var blur: Double
        var layer: Int
        /// 19n: for the text alone, after the ones of the line.
        var tags: [String] = []
    }

    /// Where the line is as a whole.
    struct Anchor {
        var point: CGPoint
        /// Whether the line is at a point of its own. Otherwise its style and margins decide, and only a slide needs the point.
        var isFixed: Bool
    }

    /// 19i: without what `takeWays` gave to the ways of the line.
    var animation: KaraokeAnimation
    let fill: KaraokeTagStyle
    let durationCs: Int
    /// Where the text is, for the curtain.
    let box: CGRect
    var isVertical = false
    /// `PlayResX` and `PlayResY`.
    let canvas: CGSize
    /// `\fs` in pixels of the script.
    let fontSize: Double
    /// 20n: whether the layer below the text belongs to the drawings of a transition.
    var hasBackLayer = false
    /// 19i: what the style has of its own, which `\fscx`, `\fscy` and `\fsp` would replace.
    var fontScale = CGSize(width: 1, height: 1)
    var fontSpacing = 0.0
    /// Tags for every event, such as `\i1`.
    var tags: [String] = []
    /// 19h: `\an8` or nothing, for an event with the whole line. Syllables have `\an5`.
    var alignment = ""
    /// Let an expanding line run past the frame without changing rows during the transition.
    var preventsAutoWrap = false
    private var wrapTags: [String] {
        preventsAutoWrap && !tags.contains(where: { $0.contains("\\q2") }) ? ["\\q2"] : []
    }
    /// 19g: for the shapes, so each line has its own and always the same ones.
    var seed: UInt64 = 0
    /// How many shapes the line may have. Zero for a text without any, such as ruby. 20b: otherwise it is `eventLimit`.
    var particleLimit = KaraokeAnimation.maxEventsPerLine
    /// 19h: for everything together.
    var eventLimit = KaraokeAnimation.maxEventsPerLine
    /// 19g: whether every syllable has events of its own. Nil decides by the animation alone.
    var splits: Bool?
    /// 19h: less of everything when a line has too many events.
    var detail = Detail.full
    // 19i
    /// Where the line is in its song, for the lines that take turns.
    var place = KaraokeLinePlace.alone
    var ways = Ways()
    /// False for a text without syllables, such as a translation. It has only one color, and `plainText` is all of it.
    var isSung = true
    var plainText: String?
    /// 19k: what effects with `audioReactive` listen to, in times of the line. Nil when nobody has read it.
    var sound: KaraokeSoundEnvelope?
    // 19n
    /// The syllables of the line, for what all of it does on each of them.
    var pulses: [KaraokeLineLayout.Piece] = []
    /// Around the line that this text is a part of, such as its ruby. Nil when it is the line.
    var wholeBox: CGRect?
    /// Whether bars, sparks and light of the whole line are drawn with this text.
    var drawsFrame = true
    // 20e
    /// Whether the scene of the line is drawn with this text. False for the texts of a line that has several: whoever puts them
    /// together draws it once.
    var drawsScene = true
    /// Whether the line has a scene, which every text of it is above. Nil when only the animation knows.
    var isOnStage: Bool?
    /// 21i: whether something that is on screen with this text draws particles, which are below all of it. Nil when only the animation knows.
    var isOverParticles: Bool?
    var drawsOverParticles: Bool { isOverParticles ?? animation.drawsParticles(at: place) }

    /// Text that is typed over two rows needs a clip for each syllable, because one for the line would open both rows at once.
    static func splits(_ animation: KaraokeAnimation, _ layout: KaraokeLineLayout) -> Bool {
        animation.splitsSyllables || needsSlices(animation, layout) || layout.rows.count > 1 && (animation.entrances[.typewriterReveal] != nil || animation.exits[.typewriterReveal] != nil)
    }

    var isSplit: Bool { splits ?? animation.splitsSyllables }
    var durationMs: Int { durationCs * 10 }
    /// Pixels of a 1080p video in pixels of the script.
    var scale: Double { canvas.height / 1080 }

    /// The colors of a style, and those of its flash: white letters with the color of the glow or of the letters around them. White
    /// letters flash in the color of the glow instead.
    static func colors(sung: String, next: String, outline: String, glow: String) -> (sung: String, next: String, outline: String, flash: String, flashOutline: String) {
        func code(_ hex: String, _ fallback: String) -> String { ASSExporter.assColorCode(fromHex: hex) ?? fallback }
        let sung = code(sung, "&HFFC85E&"), glow = code(glow, sung), white = "&HFFFFFF&"
        return (sung, code(next, white), code(outline, "&H141414&"), sung == white ? (glow == white ? "&H5ED7FF&" : glow) : white, glow)
    }

    // MARK: Tracks

    struct Motion {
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
        // 19h
        /// Whether the shadow stays as light as the one of the style while the letters come and go.
        var keepsShadow = false
        /// `\fax`: how far the letters lean.
        var shear = KaraokeTrack.constant(0)
        /// From 0 to 1: white edges, edges in the color of the glow, and black ones.
        var whiteEdge = KaraokeTrack.constant(0)
        var glowEdge = KaraokeTrack.constant(0)
        var blackEdge = KaraokeTrack.constant(0)
        /// From 0 to 1: how much of the inside of the letters is gone.
        var hollow = KaraokeTrack.constant(0)
        /// Added to the shadow, which then has the color of the glow.
        var drop = KaraokeTrack.constant(0)
        /// From 0 to 1, how much the letters have of another color: ice or warm light.
        var tint = KaraokeTrack.constant(0)
        var tintColor = "&HFFFFFF&"
        // Independently colored ends of the same text may share one ASS event.
        var transitionTints: [(color: String, amount: KaraokeTrack)] = []
        /// Around what a text turns when it is not its own middle.
        var origin: CGPoint?
        /// Whether the text may leave the curtain.
        var isFree = false
        // 19i
        var veils: [Veil] = []
        var pivots: [Pivot] = []
        /// Where an event has to end, because the next one draws the text in another way.
        var cuts: [Int] = []
        // 19l
        /// Pixels toward the line, while the guide stands on the syllable.
        var press = KaraokeTrack.constant(0)
        // 19n
        /// Pixels along the direction of reading, for as long as the line is there.
        var pan = KaraokeTrack.constant(0)
        /// How far a gradient has run, and how much its colors are all the one in the middle, from 0 to 1.
        var flow = KaraokeTrack.constant(0)
        var blend = KaraokeTrack.constant(0)
        /// When the text turns, for a gradient that follows it.
        var turns: [Range<Int>] = []
        /// Whether letters that come next have no inside while the syllable is sung.
        var isOpen = false
        /// The thinnest that the edges of the letters ever get.
        var leastOutline = 0.0
        /// Of edges that glow, in place of the usual one.
        var rim: String?
    }

    /// Whole hundredths of a second, and never more than half of the line.
    func length(_ amount: KaraokeEffectAmount, _ usual: Double) -> Int { min(max(1, Int((usual / amount.safe.speed / 10).rounded())), durationCs / 2) * 10 }

    /// From a value to the usual one while the line comes in, and to another one while it goes out.
    func track(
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

    var fades: (in: Int, out: Int) {
        (animation.entrances[.fade].map { length($0, 250) } ?? 0, animation.exits[.fade].map { length($0, 250) } ?? 0)
    }

    /// How much of the line can be seen, for the events that `\fad` has no words for.
    private var opacity: KaraokeTrack {
        let (start, end) = fades
        return KaraokeTrack((start > 0 ? [(0, 0), (start, 1)] : [(0, 1)]) + (end > 0 ? [(durationMs - end, 1), (durationMs, 0)] : []))
    }

    /// How far the curtain is open, and how far it has closed again from the other side.
    var curtain: (open: KaraokeTrack, closed: KaraokeTrack) {
        let start = animation.entrances[.wipe].map { length($0, 500) }, end = animation.exits[.wipe].map { length($0, 500) }
        return (start.map { KaraokeTrack([(0, 0), ($0, 1)]) } ?? .constant(1), end.map { KaraokeTrack([(durationMs - $0, 0), (durationMs, 1)]) } ?? .constant(0))
    }

    var lineMotion: Motion {
        var motion = Motion()
        motion.scale = track(.scale, 300, rest: 100, from: { max(5, 100 - 50 * $0) }, to: { max(5, 100 - 50 * $0) }, overshoot: 8)
        motion.blur = track(.blur, 350, rest: 0, from: { 12 * scale * $0 }, to: { 12 * scale * $0 })
        motion.spacing = track(.tracking, 450, rest: 0, from: { -0.15 * fontSize * $0 }, to: { 0.25 * fontSize * $0 })
        motion.slide = track(.slide, 400, rest: 0, from: { -0.08 * canvas.width * $0 }, to: { 0.08 * canvas.width * $0 })
        motion.lean = track(.flip3D, 420, rest: 0, from: { _ in 90 }, to: { _ in -90 })
        drop(&motion)
        addNewEffects(&motion)
        (motion.flow, motion.pan) = (flow, pan)
        addLineSignature(&motion)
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
    func converge(_ piece: KaraokeLineLayout.Piece, rows: [CGRect], _ motion: inout Motion) {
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

    /// 19k: as strong as the syllable is sung, when the animation listens.
    func motion(of piece: KaraokeLineLayout.Piece, on line: Motion) -> Motion { reacting(to: piece).sungMotion(of: piece, on: line) }

    private func sungMotion(of piece: KaraokeLineLayout.Piece, on line: Motion) -> Motion {
        let syllable = (piece.startCs * 10)..<(piece.endCs * 10)
        var motion = line
        if let pop = beat(.pop, syllable, 0.22) { motion.scale = line.scale.merged(with: pop) { $0 * (1 + $1) } }
        if let surge = beat(.glow, syllable, 1) {
            motion.blur = line.blur.merged(with: surge) { $0 + 6 * scale * $1 }
            motion.outline = surge.map { 2.5 * scale * $0 }
        }
        if let flash = beat(.flash, syllable, 1) { motion.flash = flash.map { min(1, $0) } }
        if let breath = beat(.breathe, syllable, 0.08 * fontSize) { motion.spacing = line.spacing.merged(with: breath, +) }
        if let tilt = beat(.tilt, syllable, 6) { motion.angle = line.angle.merged(with: tilt, +) }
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
        addSungEffects(syllable, piece, on: line, &motion)
        addSignature(syllable, piece, on: line, &motion)
        press(syllable, piece, &motion)
        addThematicMotion(syllable, piece, on: line, &motion)
        addSungMotion(syllable, piece, on: line, &motion)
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
            if turn.intensity > 1.25 { motion.lean = line.lean.merged(with: around, +) } else { motion.spin = line.spin.merged(with: around, +) }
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
        guard !hasRipple, let amount = animation.beats[.hop]?.safe, syllable.count >= 20 else { return .constant(0) }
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
    struct Reach {
        /// Where the letters are along the direction of reading, and the place of the first of them in the line.
        var edges: [Double] = []
        var first = 0
        var count = 0
        /// Across the direction of reading.
        var rows: [ClosedRange<Double>] = []
        /// 19n: what the text grows from, across the direction of reading. Nil for the middle of its row.
        var pivot: Double?
    }

    /// 19h: everything that the tags of one event depend on.
    struct Shot {
        /// Milliseconds from the start of the line.
        var window: Range<Int>
        /// Before the syllable is sung.
        var isLead = false
        /// Whether the text has the color of syllables that come next.
        var isNext = false
        var usesAlpha = false
        var band: Band?
        var reach = Reach()
        var stroke = Stroke.usual
        /// Whether every letter has colors of its own, so the text as a whole has none.
        var hasInks = false
        /// Whether the text flies on its own, away from every clip.
        var isFree = false
        /// How far its band is from where it belongs.
        var shift: (slide: KaraokeTrack?, hop: KaraokeTrack?) = (nil, nil)
        /// 19i: those of its time.
        var veils: [Veil] = []
        /// 19n: whether some of the text still has the color of syllables that come next.
        var showsNext = true

        func with(stroke: Stroke) -> Self {
            var copy = self
            copy.stroke = stroke
            return copy
        }
    }

    func across(_ box: CGRect) -> ClosedRange<Double> { isVertical ? box.minX...box.maxX : box.minY...box.maxY }

    /// The whole line in one event. A line that slides in and out again needs two, because an event moves only once.
    func lineEvents(
        _ syllables: [KaraokeTimedText], layout: KaraokeLineLayout = KaraokeLineLayout(), anchor: Anchor, look: Look, escape: (String) -> String = { $0 }
    ) -> [KaraokeAnimatedEvent] {
        guard durationCs > 0 else { return [] }
        let sung = syllables.filter { $0.endCs > $0.startCs }, singing = sung.first.map { $0.startCs * 10..<(sung.last ?? $0).endCs * 10 }
        var motion = ways.isEmpty ? lineMotion : wholeMotion(sung: singing)
        addCustomTransforms(to: &motion, piece: nil)
        settleColors(&motion, sweeps: sung.map { ($0.startCs * 10)..<($0.endCs * 10) })
        let warp = bandShift(0, of: nil).slide
        let moves = motion.slide.changes(in: 0..<durationMs) + motion.hop.changes(in: 0..<durationMs) + (warp?.changes(in: 0..<durationMs) ?? [])
        var cut: Int?, isDivided = false
        if let entered = moves.filter({ $0.start < durationMs / 2 }).map(\.end).max(), let leaves = moves.map(\.start).filter({ $0 >= durationMs / 2 }).min() {
            // Between two syllables, so no sweep is cut. Without such a moment, the last sweep is a little faster.
            let edges = syllables.flatMap { [$0.startCs * 10, $0.endCs * 10] }
            cut = edges.last { $0 >= entered && $0 <= leaves } ?? leaves
            isDivided = motion.cuts.contains { $0 >= entered && $0 <= leaves }
        }
        // 19n: a line that pans the whole time has an event for each of its other moves.
        if motion.pan.points.count > 1, let singing { motion.cuts += moves.flatMap { [$0.start, $0.end] }.filter { $0 <= singing.lowerBound || $0 >= singing.upperBound } }
        var windows = cut.map { [0..<$0, $0..<durationMs] } ?? [0..<durationMs]
        if !motion.cuts.isEmpty {
            let cuts = Set(motion.cuts + (isDivided ? [] : [cut].compactMap(\.self))).filter { $0 > 0 && $0 < durationMs }.sorted()
            windows = zip([0] + cuts, cuts + [durationMs]).map { $0..<$1 }
        }
        let usesAlpha = motion.presence != nil || windows.contains { fade(in: $0) == nil }
        // Rows that are typed at the same time follow the longest one.
        let rows = layout.rows.isEmpty ? [box] : layout.rows, longest = rows.max { (isVertical ? $0.height : $0.width) < (isVertical ? $1.height : $1.width) } ?? box
        let edges = needsLetters ? layout.pieces.filter { across(longest).contains(isVertical ? $0.center.x : $0.center.y) }.flatMap { $0.edges(isVertical: isVertical) } : []
        let reach = Reach(edges: edges, count: edges.count, rows: rows.map(across), pivot: isVertical ? anchor.point.x : anchor.point.y), inks = look.colors == nil ? nil : lineInks(layout, look)
        return windows.filter { !$0.isEmpty }.flatMap { window in
            var usual = Shot(window: window, usesAlpha: usesAlpha, reach: reach, hasInks: inks != nil)
            usual.veils = motion.veils.filter { $0.window.overlaps(window) }
            /// 19n: letters with colors in both directions have others in each band.
            func written(_ inks: (inks: [Ink], widths: [Double])?) -> String {
                let letters = inks.map { inks in inks.inks.map { colorTags(motion, look, $0, usual).joined() } } ?? []
                return plainText ?? fillText(syllables, in: window, inks: letters, widths: inks?.widths ?? [], escape: escape)
            }
            let usualText = written(inks), hasBoth = inks != nil && animation.gradient?.mode.isAcross == true
            return copies(usual.veils, look: look).flatMap { stroke in
                let shot = usual.with(stroke: stroke), solid = stroke.isSolid && plainText == nil ? syllables.map { escape($0.text) }.joined() : nil
                let bands = bands(look, shot, cell: nil, motion: motion)
                return bands.enumerated().map { number, band in
                    let row = bands.count / max(1, rows.count), share = row > 1 ? Double(number % row) / Double(row - 1) : 0.5
                    let text = solid ?? (hasBoth ? written(lineInks(layout, look, across: share)) : usualText)
                    var shot = shot
                    shot.band = band
                    if let band, band.across != nil { shot.shift = bandShift(band.share, of: nil) }
                    shot.shift.slide = shift(shot, adding: shot.shift.slide)
                    shot.shift.hop = lift(shot, adding: shot.shift.hop)
                    if let slide = stroke.slide { shot.shift.slide = shot.shift.slide?.merged(with: slide, +) ?? slide }
                    // Without a place of their own, several texts of the same time push each other away in libass, and the bands of a gradient would come apart.
                    let isMoving = anchor.isFixed || !moves.isEmpty || motion.veils.contains(where: \.movesText) || motion.pan.points.count > 1 || !motion.pivots.isEmpty || bands.count > 1 || isExtendedHandoff
                    let place = self.place(anchor.point, motion, in: window, isMoving: isMoving, shift: shot.shift)
                    let head = wrapTags + [alignment].filter { !$0.isEmpty } + tags + look.tags + place + overrides(motion, look, shot) + [stroke.tags].filter { !$0.isEmpty }
                    return KaraokeAnimatedEvent(
                        startCs: window.lowerBound / 10, endCs: window.upperBound / 10, layer: look.layer, text: (head.isEmpty ? "" : "{\(head.joined())}") + text
                    )
                }
            }
        }
    }

    /// A text with a place of its own: a syllable, or one letter of it while it comes in or goes out.
    struct Cell {
        var text: String
        var center: CGPoint
        var motion: Motion
        var reach: Reach
        /// Before the syllable is sung, while it is, and after it.
        var phases: [Range<Int>]
        // 19h
        /// The syllable that it belongs to.
        var piece: KaraokeLineLayout.Piece
        /// Its places in a gradient along the line, one for each character.
        var shares: [Double]?
        /// Above the usual one.
        var layer = 0
        /// When its part of a sweep starts and how long it is, in hundredths of a second. Nil for all of the time that it is sung.
        var sweep: (startCs: Int, lengthCs: Int)?
    }

    /// Every syllable alone, at the place that it has in the line.
    func syllableEvents(
        _ pieces: [KaraokeLineLayout.Piece], rows: [CGRect] = [], look: Look, escape: (String) -> String = { $0 }
    ) -> [KaraokeAnimatedEvent] {
        guard durationCs > 0 else { return [] }
        return events(of: cells(pieces, rows: rows), look: look, escape: escape)
    }

    /// 19h: every cell in each of its parts, as often as its fill, its gradient and its clips need it.
    func events(of cells: [Cell], look: Look, escape: (String) -> String) -> [KaraokeAnimatedEvent] {
        let cells = cells.map { cell in
            // 19n: a sweep stays in one event, and its colors with it.
            var cell = cell
            addCustomTransforms(to: &cell.motion, piece: cell.piece)
            settleColors(&cell.motion, sweeps: fill == .kf ? cell.phases.dropFirst().prefix(1).filter { !$0.isEmpty } : [])
            return cell
        }.map { cell in
            (cell, cell.phases.enumerated().map { phase, window in
                // 19i: a line on its way can have more than one move, and none of them is worth a sweep.
                phase == 1 && !ways.isEmpty && fill == .kf ? (window.isEmpty ? [] : [window]) : moves(cell.motion, in: window, shift: phase == 1 ? cell : nil)
            })
        }
        let usesAlpha = !animation.beats.keys.allSatisfy { $0 != .dimUnsung && $0 != .fadeSung }
            || cells.contains { $0.0.motion.presence != nil || $0.1.joined().contains { fade(in: $0) == nil } }
            // 19n: a syllable that stays faint after it was sung.
            || animation.signatures.contains(where: \.changesSungText)
        // 19n: a syllable that flipped away or turned to mist needs no event for the rest of the line.
        let canVanish = animation.signatures.contains(where: \.changesSungText)
        func isGone(_ motion: Motion, in window: Range<Int>) -> Bool {
            guard canVanish, let presence = motion.presence else { return false }
            return presence.changes(in: window).isEmpty && presence.value(at: window.lowerBound) == 0 && presence.value(at: window.upperBound) == 0
        }
        func each(_ cell: Cell, _ phases: [[Range<Int>]], _ body: (Int, Bool, Range<Int>, Stroke) -> Void) {
            for (phase, windows) in phases.enumerated() {
                for (place, window) in windows.enumerated() where !isGone(cell.motion, in: window) {
                    let veils = phase == 1 ? [] : cell.motion.veils.filter { $0.window.overlaps(window) }
                    for stroke in veils.isEmpty ? strokes(of: cell, phase: phase, look: look) : copies(veils, look: look) { body(phase, place == 0, window, stroke) }
                }
            }
        }
        var events: [KaraokeAnimatedEvent] = [], isCounted = detail.isLast
        for (place, (cell, phases)) in cells.enumerated() {
            // 20b: a line that will be made again with less in it is only counted from here on, because nobody will see any of it.
            if !isCounted, events.count > Self.countsAhead {
                isCounted = true
                var count = events.count
                for (cell, phases) in cells[place...] where count <= eventLimit {
                    each(cell, phases) { phase, _, window, stroke in
                        count += cellBands(cell, phase: phase, in: window, stroke: stroke, look: look, usesAlpha: usesAlpha).bands.count
                    }
                }
                if count > eventLimit { return events + Array(repeating: KaraokeAnimatedEvent(startCs: 0, endCs: 0, layer: 0, text: ""), count: max(0, eventLimit + 1 - events.count)) }
            }
            each(cell, phases) { phase, isFirst, window, stroke in
                events += cellEvents(cell, phase: phase, isFirst: isFirst, in: window, stroke: stroke, look: look, usesAlpha: usesAlpha, escape: escape)
            }
        }
        return events
    }

    /// 20b: a line with more events than this is counted before the rest of it is written.
    private static let countsAhead = 600

    /// The bands that a part of a syllable is drawn in, with one event for each, and what they are made from.
    private func cellBands(
        _ cell: Cell, phase: Int, in window: Range<Int>, stroke: Stroke, look: Look, usesAlpha: Bool
    ) -> (shot: Shot, inks: [Ink]?, bands: [Band?]) {
        let isSung = phase == 1, isNext = phase == 0 || stroke.paint == .next
        var shot = Shot(window: window, isLead: phase == 0, isNext: isNext, usesAlpha: usesAlpha, reach: cell.reach, stroke: stroke, isFree: cell.motion.isFree)
        shot.showsNext = isNext || isSung && fill == .kf && !stroke.isInstant
        let inks = letterInks(of: cell, shot, look: look)
        shot.hasInks = inks != nil
        shot.veils = cell.motion.veils.filter { $0.window.overlaps(window) }
        return (shot, inks, bands(look, shot, cell: isSung ? cell : nil, slices: slices(cell, shot, look: look), motion: cell.motion))
    }

    private func cellEvents(
        _ cell: Cell, phase: Int, isFirst: Bool, in window: Range<Int>, stroke: Stroke, look: Look, usesAlpha: Bool, escape: (String) -> String
    ) -> [KaraokeAnimatedEvent] {
        let isSung = phase == 1, isNext = phase == 0 || stroke.paint == .next, sweep = stroke.isInstant ? nil : cell.sweep
        var (shot, inks, bands) = cellBands(cell, phase: phase, in: window, stroke: stroke, look: look, usesAlpha: usesAlpha)
        let isTimed = isSung && isFirst && look.colors != nil && stroke.hasTime, time = sweep?.lengthCs ?? window.count / 10, name = stroke.isInstant ? "\\k" : fill.tag
        func written(_ inks: [Ink]?) -> String {
            let text = inks.map { inks in
                letters(cell.text, inks.map { colorTags(cell.motion, look, $0, shot).joined() }, widths: widths(of: cell), cs: isTimed ? time : nil, tag: name, escape: escape)
            } ?? escape(cell.text)
            // A letter that moves alone waits for its part of the sweep.
            guard isTimed, let sweep else { return text }
            return (sweep.startCs > 0 ? "{\\k\(sweep.startCs)}" : "") + (inks == nil ? "{\(name)\(time)}" : "") + text
        }
        // 19n: letters with colors in both directions have others in each band.
        let usualText = written(inks)
        let hasBoth = inks != nil && animation.gradient?.mode.isAcross == true && bands.count > 1
        return bands.enumerated().map { number, band in
            let text = hasBoth ? written(letterInks(of: cell, shot, look: look, across: Double(number) / Double(bands.count - 1))) : usualText
            shot.band = band
            shot.shift = band?.across == nil ? (nil, nil) : bandShift(band?.share ?? 0, of: isSung ? cell : nil)
            var shift = shot.shift
            if let slide = stroke.slide { shift.slide = shift.slide?.merged(with: slide, +) ?? slide }
            if !isSung { (shift.slide, shift.hop) = (self.shift(shot, adding: shift.slide), lift(shot, adding: shift.hop)) }
            shot.shift = shift
            var head = wrapTags + ["\\an5"] + place(cell.center, cell.motion, in: window, isMoving: true, shift: shift) + tags + look.tags
            if isNext, let next = look.colors?.next { head.append("\\1c\(next)") }
            head += overrides(cell.motion, look, shot) + [stroke.tags].filter { !$0.isEmpty }
            if isTimed, sweep == nil, inks == nil { head.append("\(name)\(time)") }
            return KaraokeAnimatedEvent(
                startCs: window.lowerBound / 10, endCs: window.upperBound / 10,
                layer: look.layer + (isSung && look.colors != nil ? 1 : 0) + cell.layer + stroke.layer, text: "{\(head.joined())}\(text)"
            )
        }
    }

    /// 19g: what the clips need to know about the letters of a syllable.
    func reach(of piece: KaraokeLineLayout.Piece, rows: [CGRect], first: Int, count: Int) -> Reach {
        // The middle of the letters of a row is the middle of the row.
        let middle = isVertical ? piece.center.x : piece.center.y, row = rows.first.map(across) ?? across(box), height = row.upperBound - row.lowerBound
        return Reach(
            edges: needsLetters ? piece.edges(isVertical: isVertical) : [], first: first, count: count, rows: [(middle - height / 2)...(middle + height / 2)]
        )
    }

    /// Divides a part of the line where a second move starts.
    /// - Parameter cell: 19h: one that is sung now, whose bands can have moves of their own.
    private func moves(_ motion: Motion, in window: Range<Int>, shift cell: Cell?) -> [Range<Int>] {
        guard !window.isEmpty else { return [] }
        let shift = bandShift(0, of: cell), own = [shift.slide, shift.hop].compactMap { $0?.changes(in: window) }.joined()
        let starts = Set((motion.slide.changes(in: window) + motion.hop.changes(in: window) + own).map(\.start)).sorted().dropFirst()
        var edges = [window.lowerBound] + starts + [window.upperBound]
        if !motion.cuts.isEmpty { edges = Set(edges + motion.cuts.filter { window.contains($0) }).sorted() }
        // 19n: a text that pans goes on when its other moves are over.
        if motion.pan.points.count > 1, fill != .kf || cell == nil {
            edges = Set(edges + (motion.slide.changes(in: window) + motion.hop.changes(in: window) + own).map(\.end)).sorted()
        }
        return zip(edges, edges.dropFirst()).filter { $0 < $1 }.map { $0..<$1 }
    }

    /// `{\k12}{\kf20}ko{\kf31}no `, from a moment of the line on. Syllables that were sung before it are `\k0`.
    /// - Parameter inks: 19h: the tags of every letter of the line that is no space, or nothing.
    func fillText(
        _ syllables: [KaraokeTimedText], in window: Range<Int>, inks: [String] = [], widths: [Double] = [], escape: (String) -> String
    ) -> String {
        let from = window.lowerBound / 10, to = window.upperBound / 10
        let next = syllables.firstIndex { from == 0 || $0.startCs >= from && $0.endCs > from } ?? syllables.count
        var first = 0
        return syllables.enumerated().map { place, syllable in
            var own: [String] = [], wide: [Double] = []
            if !inks.isEmpty {
                for character in syllable.text {
                    let isLetter = !character.isWhitespace && inks.indices.contains(first)
                    own.append(isLetter ? inks[first] : "")
                    wide.append(isLetter ? widths[first] : 0)
                    if isLetter { first += 1 }
                }
            }
            guard place >= next else { return "{\\k0}" + (own.isEmpty ? escape(syllable.text) : letters(syllable.text, own, widths: wide, cs: nil, tag: fill.tag, escape: escape)) }
            let lead = place == next ? syllable.startCs - from : 0, end = syllable.startCs < to ? min(syllable.endCs, to) : syllable.endCs, time = end - syllable.startCs
            return (lead > 0 ? "{\\k\(lead)}" : "")
                + (own.isEmpty ? "{\(fill.tag)\(time)}\(escape(syllable.text))" : letters(syllable.text, own, widths: wide, cs: time, tag: fill.tag, escape: escape))
        }.joined()
    }

    // MARK: Tags

    static func pixels(_ value: Double) -> String { ASSNumber.format(value, maxFractionDigits: 1) }

    /// `\pos`, or `\move` while the text slides or hops. Hops go away from the line: up, and to the right of a column.
    /// - Parameter shift: 19h: what a band or a copy adds to it.
    private func place(
        _ center: CGPoint, _ motion: Motion, in window: Range<Int>, isMoving: Bool, shift: (slide: KaraokeTrack?, hop: KaraokeTrack?)
    ) -> [String] {
        guard isMoving else { return [] }
        let (slide, hop, span) = travel(motion, shift, in: window)
        func turns(_ track: KaraokeTrack) -> Bool { track.value(at: window.lowerBound) != 0 || !track.changes(in: window).isEmpty }
        let pivot = motion.pivots.first { $0.window.overlaps(window) && (turns(motion.angle) || turns(motion.spin) || $0.isForLean && turns(motion.lean)) }?.point
        let origin = pivot ?? motion.origin.flatMap { turns(motion.angle) ? $0 : nil } ?? (isPressed(motion, in: window) ? pressOrigin(center) : nil)
        func point(at ms: Int) -> String {
            let along = slide.value(at: ms), away = hop.value(at: ms)
            var point = isVertical ? CGPoint(x: center.x + away, y: center.y + along) : CGPoint(x: center.x + along, y: center.y - away)
            // A column is turned already, and would turn around the new middle too. This is the place that brings it back.
            if let origin, isVertical { point = CGPoint(x: origin.x + (point.y - origin.y), y: origin.y - (point.x - origin.x)) }
            return "\(Self.pixels(point.x)),\(Self.pixels(point.y))"
        }
        let turn = origin.map { ["\\org(\(Self.pixels($0.x)),\(Self.pixels($0.y)))"] } ?? []
        guard let start = span?.lowerBound, let end = span?.upperBound, point(at: start) != point(at: end) else {
            return ["\\pos(\(point(at: window.lowerBound)))"] + turn
        }
        return ["\\move(\(point(at: start)),\(point(at: end)),\(start - window.lowerBound),\(end - window.lowerBound))"] + turn
    }

    /// Nil when an event starts or ends in the middle of a fade, which `\fad` cannot say. The event then has `\alpha` for it.
    func fade(in window: Range<Int>) -> [String]? {
        let (start, end) = fades
        guard window.lowerBound == 0 || window.lowerBound >= start, window.upperBound == durationMs || window.upperBound <= durationMs - end else { return nil }
        let (opening, closing) = (window.lowerBound == 0 ? start : 0, window.upperBound == durationMs ? end : 0)
        return opening + closing > 0 ? ["\\fad(\(opening),\(closing))"] : []
    }

    /// Every value at the start of an event, and a `\t` for each change in it. Changes at the same time share one.
    private func overrides(_ motion: Motion, _ look: Look, _ shot: Shot) -> [String] {
        let window = shot.window
        var start: [String] = [], steps: [(from: Int, to: Int, accel: Double, tags: String)] = []
        func write(_ first: String, _ changes: [(start: Int, end: Int, accel: Double, tag: String)], _ rest: String?) {
            var last = first, isChanged = false
            for change in changes where change.tag != last {
                (last, isChanged) = (change.tag, true)
                let (from, to) = (change.start - window.lowerBound, change.end - window.lowerBound)
                if let place = steps.firstIndex(where: { $0.from == from && $0.to == to && $0.accel == change.accel }) {
                    steps[place].tags += change.tag
                } else {
                    steps.append((from, to, change.accel, change.tag))
                }
            }
            if isChanged || first != rest { start.append(first) }
        }
        func add(_ track: KaraokeTrack, rest: Double?, _ tag: (Double) -> String) {
            write(tag(track.value(at: window.lowerBound)), track.changes(in: window).map { ($0.start, $0.end, $0.accel, tag($0.to)) }, rest.map(tag))
        }
        /// 19g: values that share a tag, such as both sides of a scale.
        func add(_ tracks: [KaraokeTrack], rest: [Double]?, _ tag: ([Double]) -> String) {
            let changes = Self.changes(tracks, in: window).map { ($0.start, $0.end, $0.accel, tag($0.to)) }
            write(tag(tracks.map { $0.value(at: window.lowerBound) }), changes, rest.map(tag))
        }
        /// 19g: a full turn is where it began.
        func addTurn(_ track: KaraokeTrack, _ name: String) {
            write("\\\(name)\(Self.pixels(track.value(at: window.lowerBound).truncatingRemainder(dividingBy: 360)))",
                  track.changes(in: window).map { ($0.start, $0.end, $0.accel, "\\\(name)\(Self.pixels($0.to))") }, "\\\(name)0")
        }
        func alphaCode(_ value: Double) -> String { String(format: "&H%02X&", Int(min(255, max(0, value)).rounded())) }
        /// 19h: the styles have a shadow that is half there.
        func shadowCode(_ alpha: Double) -> String { alphaCode(128 + 127 * alpha / 255) }
        let fade = fade(in: window), isHollow = motion.hollow.peak > 0 && look.colors != nil
        start += fade ?? []
        if shot.usesAlpha {
            var alpha = fade == nil ? motion.alpha.merged(with: opacity) { 255 - (255 - $0) * $1 } : motion.alpha
            if let presence = motion.presence { alpha = alpha.merged(with: presence) { 255 - (255 - $0) * $1 } }
            if isHollow {
                // `\alpha` is for the inside of the letters too, so both are written each time. The shadow would show through it.
                add([alpha, motion.hollow], rest: nil) {
                    let inside = 255 - (255 - $0[0]) * (1 - $0[1])
                    return "\\alpha\(alphaCode($0[0]))\\1a\(alphaCode(inside))\\4a\(shadowCode(inside))"
                }
            } else {
                // `\alpha` is for the shadow too, which would be darker than the one of the style.
                let keepsShadow = motion.keepsShadow && motion.drop.peak == 0
                add(alpha, rest: nil) { "\\alpha\(alphaCode($0))\(keepsShadow ? "\\4a\(shadowCode($0))" : "")" }
            }
        } else if isHollow {
            add(motion.hollow, rest: 0) { "\\1a\(alphaCode(255 * $0))\\4a\(shadowCode(255 * $0))" }
        }
        if motion.wide.points.count > 1 || motion.tall.points.count > 1 {
            add([motion.scale, motion.wide, motion.tall], rest: [100, 1, 1]) { "\\fscx\(Self.pixels($0[0] * $0[1] * fontScale.width))\\fscy\(Self.pixels($0[0] * $0[2] * fontScale.height))" }
        } else {
            add(motion.scale, rest: 100) { "\\fscx\(Self.pixels($0 * fontScale.width))\\fscy\(Self.pixels($0 * fontScale.height))" }
        }
        add(motion.spacing, rest: 0) { "\\fsp\(Self.pixels($0 + fontSpacing))" }
        add(motion.blur.map { $0 + look.blur }, rest: 0, Self.blurTag)
        // `\ko` shows the outline of a syllable only once it is sung.
        // 19n: a letter that is nothing but its outline has one before that too.
        let least = look.colors == nil ? 0 : motion.leastOutline
        let outline = shot.isLead && fill == .ko && !motion.isOpen ? KaraokeTrack.constant(0) : motion.outline.map { max(least, $0 + look.outline) }
        add(outline, rest: look.outline) { "\\bord\(Self.pixels($0))" }
        if isPressed(motion, in: window) {
            add(motion.press.map(pressAngle), rest: nil) { "\\frz\(ASSNumber.format($0, maxFractionDigits: 3))" }
        } else if isVertical {
            add(motion.angle.map { $0 - 90 }, rest: nil) { "\\frz\(Self.pixels($0))" }
        } else {
            add(motion.angle, rest: 0) { "\\frz\(Self.pixels($0))" }
        }
        // A column is turned already, so what leans in a row spins in it.
        addTurn(motion.lean, isVertical ? "fry" : "frx")
        addTurn(motion.spin, isVertical ? "frx" : "fry")
        add(motion.shear, rest: 0) { "\\fax\(ASSNumber.format($0, maxFractionDigits: 3))" }
        if let colors = look.colors, motion.drop.peak > 0 {
            if motion.drop.value(at: window.upperBound) > 0 { start.append("\\4c\(colors.flashOutline)\\4a&H00&") }
            add(motion.drop.map { $0 + look.shadow }, rest: look.shadow) { "\\shad\(Self.pixels($0))" }
        }
        if case .solid(let color) = shot.stroke.paint {
            start.append("\\1c\(color)\\3c\(color)")
        } else if let colors = look.colors, !shot.hasInks {
            let ink = shot.band?.ink ?? Ink(sung: colors.sung, outline: colors.outline), paint = paint(motion, colors, ink, isNext: shot.isNext)
            let isUsual = ink.outline == colors.outline && (shot.isNext || ink.sung == colors.sung) && ink.next == nil
            add(paint.tracks, rest: isUsual ? paint.tracks.map { _ in 0 } : nil, paint.tag)
        }
        // 19n: the part of a syllable that is not sung yet has no inside either.
        if motion.isOpen, !shot.isNext, look.colors != nil, fill == .kf { start.append("\\2a&HFF&") }
        if let clip = clip(motion, shot) { write(clip.first, clip.changes, nil) }
        return start + steps.sorted { ($0.from, $0.to, $0.accel) < ($1.from, $1.to, $1.accel) }.map {
            "\\t(\($0.from),\($0.to),\($0.accel == 1 ? "" : "\(ASSNumber.format($0.accel, maxFractionDigits: 2)),")\($0.tags))"
        }
    }

    /// 19h: what the colors of a text depend on, and their tags for some values of it.
    private func paint(
        _ motion: Motion, _ colors: (sung: String, next: String, outline: String, flash: String, flashOutline: String), _ ink: Ink, isNext: Bool
    ) -> (tracks: [KaraokeTrack], tag: ([Double]) -> String) {
        let hues = motion.hue.points.count > 1 && !isNext ? Self.rainbow(ink.sung, intensity: animation.beats[.rainbowHueCycle]?.safe.intensity ?? 1) : []
        // Edges of a hollow letter glow in the colors of its gradient.
        let glow = motion.rim ?? (animation.gradient == nil ? colors.flashOutline : animation.gradient?.target.hasOutline == true ? ink.outline : ink.sung)
        // Before a syllable of a whole line is sung, a player shows its second color.
        // 19n: so does the rest of a syllable, when the gradient is for it.
        let hasSecond = !isSplit && (motion.tint.peak > 0 || !motion.transitionTints.isEmpty) || !isNext && ink.next != nil
        let middle = motion.blend.peak > 0 ? animation.gradient.map { self.ink($0, at: 0.5, colors) } : nil, start = ink
        var tracks = [motion.flash, motion.hue, motion.faded, motion.tint, motion.whiteEdge, motion.glowEdge, motion.blackEdge, motion.flow, motion.blend]
        let firstTint = tracks.count
        for tint in motion.transitionTints { tracks.append(tint.amount) }
        return (tracks, { values in
            func mixed(_ color: String, _ other: String, _ part: Double) -> String { part > 0 ? Self.mix(color, other, part) : color }
            var ink = flowing(start, values[7], colors)
            if let middle, values[8] > 0 {
                (ink.sung, ink.outline) = (Self.mix(ink.sung, middle.sung, values[8]), Self.mix(ink.outline, middle.outline, values[8]))
                ink.next = ink.next.map { Self.mix($0, middle.next ?? $0, values[8]) }
            }
            let stop = min(3, Int(values[1])), next = ink.next ?? colors.next
            let base = isNext ? next : hues.isEmpty ? Self.mix(ink.sung, next, values[2]) : Self.mix(hues[stop], hues[stop + 1], values[1] - Double(stop))
            let edge = mixed(mixed(Self.mix(ink.outline, colors.flashOutline, values[0]), glow, values[5]), "&HFFFFFF&", values[4])
            func tinted(_ color: String) -> String {
                var result = mixed(color, motion.tintColor, values[3])
                for index in motion.transitionTints.indices {
                    result = mixed(result, motion.transitionTints[index].color, values[firstTint + index])
                }
                return result
            }
            return "\\1c\(tinted(Self.mix(base, colors.flash, values[0])))"
                + (hasSecond ? "\\2c\(tinted(next))" : "") + "\\3c\(mixed(edge, "&H000000&", values[6]))"
        })
    }

    /// 19h: the colors of one letter in the middle of a text, with everything that changes them.
    func colorTags(_ motion: Motion, _ look: Look, _ ink: Ink, _ shot: Shot) -> [String] {
        guard let colors = look.colors else { return [] }
        let paint = paint(motion, colors, ink, isNext: shot.isNext), start = shot.window.lowerBound
        var last = paint.tag(paint.tracks.map { $0.value(at: start) }), tags = [last]
        for change in Self.changes(paint.tracks, in: shot.window) {
            let tag = paint.tag(change.to)
            guard tag != last else { continue }
            tags.append("\\t(\(change.start - start),\(change.end - start),\(change.accel == 1 ? "" : "\(ASSNumber.format(change.accel, maxFractionDigits: 2)),")\(tag))")
            last = tag
        }
        return tags
    }

    /// The straight parts of several values together, each to what all of them are at its end.
    static func changes(_ tracks: [KaraokeTrack], in window: Range<Int>) -> [(start: Int, end: Int, accel: Double, to: [Double])] {
        var times = Set(tracks.flatMap { $0.points.map(\.ms) }).sorted(), accels: [Int: Double] = [:]
        if tracks.contains(where: \.isEased) {
            for (from, to) in zip(times, times.dropFirst()) {
                if let accel = KaraokeTrack.accel(tracks, from: from, to: to) { accels[from] = accel } else { times += KaraokeTrack.stops(from: from, to: to) }
            }
            times.sort()
        }
        return zip(times, times.dropFirst()).compactMap { from, to in
            let start = max(from, window.lowerBound), end = min(to, window.upperBound)
            guard start < end, tracks.contains(where: { $0.value(at: from) != $0.value(at: to) }) else { return nil }
            return (start, end, start == from && end == to ? accels[from] ?? 1 : 1, tracks.map { $0.value(at: end) })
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

    /// Set by the caller, so the line, its glow and its ruby all have the same curtain.
    var curtainFrame: CGRect = .null
}
