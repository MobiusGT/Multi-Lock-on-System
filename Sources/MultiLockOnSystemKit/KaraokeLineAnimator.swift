import CoreGraphics
import Foundation

// MARK: - 19d-2 Values over the time of a line

/// A value that goes straight from point to point, and is constant before the first and after the last one. Times are milliseconds
/// from the start of the line.
struct KaraokeTrack: Equatable {
    struct Point: Equatable {
        var ms: Int
        var value: Double
    }

    /// One straight part that is not flat.
    struct Change: Equatable {
        var start: Int
        var end: Int
        var to: Double
    }

    /// In order of time.
    private(set) var points: [Point]

    init(_ points: [(ms: Int, value: Double)]) { self.points = points.map { Point(ms: $0.ms, value: $0.value) } }
    static func constant(_ value: Double) -> Self { Self([(0, value)]) }

    var peak: Double { points.map(\.value).max() ?? 0 }
    var floor: Double { points.map(\.value).min() ?? 0 }

    func value(at ms: Int) -> Double {
        guard let next = points.firstIndex(where: { $0.ms > ms }) else { return points.last?.value ?? 0 }
        guard next > 0 else { return points[0].value }
        let (a, b) = (points[next - 1], points[next])
        return a.value + (b.value - a.value) * Double(ms - a.ms) / Double(b.ms - a.ms)
    }

    func map(_ change: (Double) -> Double) -> Self { Self(points.map { ($0.ms, change($0.value)) }) }

    func merged(with other: Self, _ join: (Double, Double) -> Double) -> Self {
        let times = Set(points.map(\.ms)).union(other.points.map(\.ms)).sorted()
        return Self(times.map { ($0, join(value(at: $0), other.value(at: $0))) })
    }

    /// What changes in a part of the line, cut to that part.
    func changes(in window: Range<Int>) -> [Change] {
        zip(points, points.dropFirst()).compactMap { a, b in
            let start = max(a.ms, window.lowerBound), end = min(b.ms, window.upperBound)
            return a.value != b.value && start < end ? Change(start: start, end: end, to: value(at: end)) : nil
        }
    }
}

// MARK: - Times and places

/// A syllable with its times in hundredths of a second from the start of the line. Every event and every tag of a line comes from
/// these numbers, so one event ends exactly where the next one starts.
struct KaraokeTimedText: Equatable {
    var text: String
    var startCs: Int
    var endCs: Int

    /// Nothing goes on after the end of the line.
    static func timeline(_ syllables: [(text: String, durationCs: Int)], leadCs: Int, totalCs: Int) -> [Self] {
        var time = min(max(0, leadCs), totalCs)
        return syllables.map { syllable in
            let start = time
            time = min(totalCs, time + max(0, syllable.durationCs))
            return Self(text: syllable.text, startCs: start, endCs: time)
        }
    }
}

/// Where libass puts the syllables of a line, so each of them can be drawn alone at the same place.
struct KaraokeLineLayout: Equatable {
    struct Piece: Equatable {
        /// Without the spaces around it.
        var text: String
        var startCs: Int
        var endCs: Int
        var center: CGPoint
        /// Along the direction of reading.
        var length: Double
    }

    var pieces: [Piece] = []
    /// Around the text of the whole line.
    var box: CGRect = .null

    /// - Parameters:
    ///   - alignment: As on a number pad, like `\an`.
    ///   - span: What the margins leave.
    ///   - y: The edge or middle that the alignment names.
    ///   - wraps: Whether a line that is too long goes on in another row, as with `WrapStyle: 0`.
    static func horizontal(
        _ syllables: [KaraokeTimedText], config: RenderedWidthMeasureConfig, alignment: Int, span: ClosedRange<Double>, y: Double, wraps: Bool = true
    ) -> Self {
        // A line break inside a syllable divides it. Both parts are sung at the same time.
        var parts: [KaraokeTimedText] = [], hardBreaks: Set<Int> = []
        for syllable in syllables {
            for (place, text) in syllable.text.components(separatedBy: .newlines).enumerated() {
                if place > 0 { hardBreaks.insert(parts.count) }
                if place == 0 || !text.isEmpty { parts.append(KaraokeTimedText(text: text, startCs: syllable.startCs, endCs: syllable.endCs)) }
            }
        }
        let sizes = RenderedWidthMeasureEngine.measureSyllables(parts.map(\.text), config: config)
        let rows = rows(of: sizes, hardBreaks: hardBreaks, width: wraps ? span.upperBound - span.lowerBound : nil)
        let heights = rows.map { row in (ascent: sizes[row].map(\.ascent).max() ?? 0, descent: sizes[row].map(\.descent).max() ?? 0) }
        let height = heights.reduce(0) { $0 + $1.ascent + $1.descent }
        var layout = Self(), top = alignment > 6 ? y : alignment > 3 ? y - height / 2 : y - height
        for (row, extent) in zip(rows, heights) {
            // The spaces at both ends of a row take no room.
            let width = width(of: row, sizes)
            var x = switch alignment % 3 {
            case 1: span.lowerBound
            case 2: (span.lowerBound + span.upperBound - width) / 2
            default: span.upperBound - width
            }
            layout.box = layout.box.union(CGRect(x: x, y: top, width: width, height: extent.ascent + extent.descent))
            let start = letters(in: row, sizes).lowerBound
            for place in start..<row.upperBound {
                let size = sizes[place]
                if place > start { x += size.prespaceWidth }
                if !size.text.isEmpty {
                    layout.pieces.append(Piece(
                        text: size.text, startCs: parts[place].startCs, endCs: parts[place].endCs,
                        center: CGPoint(x: x + size.glyphWidth / 2, y: top + extent.ascent + (size.descent - size.ascent) / 2), length: size.glyphWidth
                    ))
                }
                x += size.glyphWidth + size.postspaceWidth
            }
            top += extent.ascent + extent.descent
        }
        return layout
    }

    /// A column that `\frz-90` turns: it starts at the top and its middle is at `x`.
    static func vertical(_ syllables: [KaraokeTimedText], config: RenderedWidthMeasureConfig, x: Double, top: Double) -> Self {
        let sizes = RenderedWidthMeasureEngine.measureSyllables(syllables.map(\.text), config: config)
        var layout = Self(), y = top
        for (syllable, size) in zip(syllables, sizes) {
            y += size.prespaceWidth
            if !size.text.isEmpty {
                layout.pieces.append(Piece(
                    text: size.text, startCs: syllable.startCs, endCs: syllable.endCs, center: CGPoint(x: x, y: y + size.glyphWidth / 2), length: size.glyphWidth
                ))
            }
            y += size.glyphWidth + size.postspaceWidth
        }
        layout.box = CGRect(x: x - config.fontSize / 2, y: top, width: config.fontSize, height: y - top)
        return layout
    }

    /// From the first syllable of a row with letters to the last one.
    private static func letters(in row: Range<Int>, _ sizes: [RenderedSyllableMeasurement]) -> Range<Int> {
        guard let first = row.first(where: { !sizes[$0].text.isEmpty }), let last = row.last(where: { !sizes[$0].text.isEmpty }) else { return row.upperBound..<row.upperBound }
        return first..<(last + 1)
    }

    private static func width(of row: Range<Int>, _ sizes: [RenderedSyllableMeasurement]) -> Double {
        let sung = letters(in: row, sizes)
        guard let first = sung.first, let last = sung.last else { return 0 }
        return max(0, sizes[sung].reduce(0) { $0 + $1.advance } - sizes[first].prespaceWidth - sizes[last].postspaceWidth)
    }

    /// Fills the rows from the top and then evens them out, as libass does. Only a space can end a row.
    private static func rows(of sizes: [RenderedSyllableMeasurement], hardBreaks: Set<Int>, width: Double?) -> [Range<Int>] {
        guard !sizes.isEmpty else { return [] }
        var rows: [(range: Range<Int>, isSoft: Bool)] = [], start = 0
        func canBreak(before place: Int) -> Bool { sizes[place - 1].postspaceWidth > 0 || sizes[place].prespaceWidth > 0 }
        for place in sizes.indices.dropFirst() where hardBreaks.contains(place) {
            rows.append((start..<place, false))
            start = place
        }
        rows.append((start..<sizes.count, false))
        guard let width else { return rows.map(\.range) }
        var filled: [(range: Range<Int>, isSoft: Bool)] = []
        for row in rows {
            var start = row.range.lowerBound, space: Int?
            for place in row.range.dropFirst() {
                if canBreak(before: place) { space = place }
                if let cut = space, self.width(of: start..<(place + 1), sizes) > width {
                    filled.append((start..<cut, true))
                    (start, space) = (cut, nil)
                }
            }
            filled.append((start..<row.range.upperBound, false))
        }
        // The last word of a row goes down while that makes the two rows more alike.
        var isDone = false
        while !isDone {
            isDone = true
            for row in filled.indices.dropLast() where filled[row].isSoft {
                let (upper, lower) = (filled[row].range, filled[row + 1].range)
                guard let word = upper.dropFirst().last(where: { canBreak(before: $0) }) else { continue }
                func difference(_ cut: Int) -> Double { abs(self.width(of: upper.lowerBound..<cut, sizes) - self.width(of: cut..<lower.upperBound, sizes)) }
                guard difference(word) < difference(upper.upperBound) else { continue }
                (filled[row].range, filled[row + 1].range, isDone) = (upper.lowerBound..<word, word..<lower.upperBound, false)
            }
        }
        return filled.map(\.range)
    }
}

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
/// above, and one after it. No drawings, and `\move` and `\clip` are for karaoke only.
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
        return motion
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
        motion.hop = hop(syllable, slide: line.slide)
        return motion
    }

    /// Up and down once. One event moves only once, so the way down is an event of its own. A sweep must not be cut in two, so the
    /// syllable then lands right after it was sung. A syllable that still slides does not hop.
    private func hop(_ syllable: Range<Int>, slide: KaraokeTrack) -> KaraokeTrack {
        guard let amount = animation.beats[.hop]?.safe, syllable.count >= 20 else { return .constant(0) }
        let height = 0.3 * fontSize * amount.intensity, half = syllable.count / 20 * 10
        let rise = min(half, max(10, Int((Double(syllable.count) / 2 / amount.speed / 10).rounded()) * 10)), start = syllable.lowerBound, end = syllable.upperBound
        let settles = fill == .kf && durationMs - end >= 40
        let points: [(ms: Int, value: Double)] = settles ? [(start, 0), (start + rise, height), (end, height), (end + min(rise, durationMs - end), 0)]
            : fill == .kf ? [(start, 0), (start + rise, height), (end - rise, height), (end, 0)]
            : [(start, 0), (start + rise, height), (start + 2 * rise, 0)]
        return slide.changes(in: start..<(points.last?.ms ?? end)).isEmpty ? KaraokeTrack(points) : .constant(0)
    }

    // MARK: Events

    /// The whole line in one event. A line that slides in and out again needs two, because an event moves only once.
    func lineEvents(_ syllables: [KaraokeTimedText], anchor: Anchor, look: Look, escape: (String) -> String = { $0 }) -> [KaraokeAnimatedEvent] {
        guard durationCs > 0 else { return [] }
        let motion = lineMotion, slides = motion.slide.changes(in: 0..<durationMs)
        var cut: Int?
        if let first = slides.first, let second = slides.dropFirst().first {
            // Between two syllables, so no sweep is cut. Without such a moment, the last sweep is a little faster.
            let edges = syllables.flatMap { [$0.startCs * 10, $0.endCs * 10] }
            cut = edges.last { $0 >= first.end && $0 <= second.start } ?? second.start
        }
        let windows = cut.map { [0..<$0, $0..<durationMs] } ?? [0..<durationMs]
        let usesAlpha = windows.contains { fade(in: $0) == nil }
        return windows.filter { !$0.isEmpty }.map { window in
            let place = self.place(anchor.point, motion, in: window, isMoving: anchor.isFixed || !slides.isEmpty)
            let head = tags + place + overrides(motion, look, in: window, isLead: false, usesAlpha: usesAlpha)
            return KaraokeAnimatedEvent(
                startCs: window.lowerBound / 10, endCs: window.upperBound / 10, layer: look.layer,
                text: (head.isEmpty ? "" : "{\(head.joined())}") + fillText(syllables, in: window, escape: escape)
            )
        }
    }

    /// Every syllable alone, at the place that it has in the line.
    func syllableEvents(_ pieces: [KaraokeLineLayout.Piece], look: Look, escape: (String) -> String = { $0 }) -> [KaraokeAnimatedEvent] {
        guard durationCs > 0 else { return [] }
        let line = lineMotion
        let parts = pieces.map { piece in
            let motion = motion(of: piece, on: line), start = piece.startCs * 10, end = piece.endCs * 10
            return (piece, motion, [0..<start, start..<end, end..<durationMs].map { moves(motion, in: $0) })
        }
        let usesAlpha = !animation.beats.keys.allSatisfy { $0 != .dimUnsung && $0 != .fadeSung }
            || parts.contains { $0.2.joined().contains { fade(in: $0) == nil } }
        return parts.flatMap { piece, motion, phases in
            phases.enumerated().flatMap { phase, windows in
                windows.enumerated().map { place, window in
                    var head = ["\\an5"] + self.place(piece.center, motion, in: window, isMoving: true) + tags
                    let isLead = phase == 0, isSung = phase == 1
                    if isLead, let next = look.colors?.next { head.append("\\1c\(next)") }
                    head += overrides(motion, look, in: window, isLead: isLead, usesAlpha: usesAlpha)
                    if isSung, place == 0, look.colors != nil { head.append("\(fill.tag)\(window.count / 10)") }
                    return KaraokeAnimatedEvent(
                        startCs: window.lowerBound / 10, endCs: window.upperBound / 10, layer: look.layer + (isSung && look.colors != nil ? 1 : 0),
                        text: "{\(head.joined())}\(escape(piece.text))"
                    )
                }
            }
        }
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

    private static func pixels(_ value: Double) -> String { ASSNumber.format(value, maxFractionDigits: 1) }

    /// `\pos`, or `\move` while the text slides or hops. Hops go away from the line: up, and to the right of a column.
    private func place(_ center: CGPoint, _ motion: Motion, in window: Range<Int>, isMoving: Bool) -> [String] {
        guard isMoving else { return [] }
        func point(at ms: Int) -> String {
            let along = motion.slide.value(at: ms), away = motion.hop.value(at: ms)
            return isVertical ? "\(Self.pixels(center.x + away)),\(Self.pixels(center.y + along))"
                : "\(Self.pixels(center.x + along)),\(Self.pixels(center.y - away))"
        }
        guard let move = (motion.slide.changes(in: window) + motion.hop.changes(in: window)).first, point(at: move.start) != point(at: move.end) else {
            return ["\\pos(\(point(at: window.lowerBound)))"]
        }
        return ["\\move(\(point(at: move.start)),\(point(at: move.end)),\(move.start - window.lowerBound),\(move.end - window.lowerBound))"]
    }

    /// Nil when an event starts or ends in the middle of a fade, which `\fad` cannot say. The event then has `\alpha` for it.
    private func fade(in window: Range<Int>) -> [String]? {
        let (start, end) = fades
        guard window.lowerBound == 0 || window.lowerBound >= start, window.upperBound == durationMs || window.upperBound <= durationMs - end else { return nil }
        let (opening, closing) = (window.lowerBound == 0 ? start : 0, window.upperBound == durationMs ? end : 0)
        return opening + closing > 0 ? ["\\fad(\(opening),\(closing))"] : []
    }

    /// Every value at the start of an event, and a `\t` for each change in it. Changes at the same time share one.
    private func overrides(_ motion: Motion, _ look: Look, in window: Range<Int>, isLead: Bool, usesAlpha: Bool) -> [String] {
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
        let fade = fade(in: window)
        start += fade ?? []
        if usesAlpha {
            let alpha = fade == nil ? motion.alpha.merged(with: opacity) { 255 - (255 - $0) * $1 } : motion.alpha
            add(alpha, rest: nil) { String(format: "\\alpha&H%02X&", Int(min(255, max(0, $0)).rounded())) }
        }
        add(motion.scale, rest: 100) { "\\fscx\(Self.pixels($0))\\fscy\(Self.pixels($0))" }
        add(motion.spacing, rest: 0) { "\\fsp\(Self.pixels($0))" }
        add(motion.blur.map { $0 + look.blur }, rest: 0) { "\\blur\(Self.pixels($0))" }
        // `\ko` shows the outline of a syllable only once it is sung.
        let outline = isLead && fill == .ko ? KaraokeTrack.constant(0) : motion.outline.map { $0 + look.outline }
        add(outline, rest: look.outline) { "\\bord\(Self.pixels($0))" }
        if isVertical { add(motion.angle.map { $0 - 90 }, rest: nil) { "\\frz\(Self.pixels($0))" } } else { add(motion.angle, rest: 0) { "\\frz\(Self.pixels($0))" } }
        if let colors = look.colors, !isLead {
            add(motion.flash, rest: 0) { "\\1c\(Self.mix(colors.sung, colors.flash, $0))\\3c\(Self.mix(colors.outline, colors.flashOutline, $0))" }
        }
        if let curtain = curtainTags(in: window) { write(curtain.first, curtain.changes, nil) }
        return start + steps.sorted { ($0.from, $0.to) < ($1.from, $1.to) }.map { "\\t(\($0.from),\($0.to),\($0.tags))" }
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
        let line = lineMotion, motions = animation.splitsSyllables ? pieces.map { motion(of: $0, on: line) } : [line]
        func peak(_ track: KeyPath<Motion, KaraokeTrack>) -> Double { motions.map { $0[keyPath: track].peak }.max() ?? 0 }
        // A blur reaches about twice as far as its number says.
        let around = looks.map { $0.outline + peak(\.outline) + $0.shadow + 2 * ($0.blur + peak(\.blur)) }.max() ?? 0
        let pad = (around + 2).rounded(.up)
        // A line grows as a whole, and a syllable of a split line only around its own middle.
        let isSplit = animation.splitsSyllables, along = isVertical ? box.height : box.width, across = isVertical ? box.width : box.height
        let longest = isSplit ? pieces.map(\.length).max() ?? 0 : along, letters = Double(isSplit ? pieces.map(\.text.count).max() ?? 0 : pieces.reduce(0) { $0 + $1.text.count })
        let growth = max(0, peak(\.scale) / 100 - 1), turn = sin(peak(\.angle) * .pi / 180)
        let side = growth * longest / 2 + max(0, peak(\.spacing)) * letters / 2 + turn * across / 2, top = growth * across + turn * longest / 2
        let hop = peak(\.hop), back = line.slide.floor, forth = line.slide.peak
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

    // MARK: All of a line

    /// The events of every look of a line, from the lowest layer up.
    func events(
        _ syllables: [KaraokeTimedText], layout: KaraokeLineLayout, anchor: Anchor, looks: [Look], curtain: CGRect? = nil, escape: (String) -> String = { $0 }
    ) -> [[KaraokeAnimatedEvent]] {
        var animator = self
        if animation.entrances[.wipe] != nil || animation.exits[.wipe] != nil {
            animator.curtainFrame = curtain ?? curtainBox(looks: looks, pieces: layout.pieces)
        }
        return looks.map { look in
            animation.splitsSyllables ? animator.syllableEvents(layout.pieces, look: look, escape: escape)
                : animator.lineEvents(syllables, anchor: anchor, look: look, escape: escape)
        }
    }
}
