import CoreGraphics
import Foundation

// MARK: - 20j Where a sung effect is drawn

/// One syllable and what an effect knows of it. Places are those of a line that is read from side to side: along the text, and up from
/// it, from the middle of the syllable. Both are in fortieths of the size of the text, so everything grows with it. A column turns
/// every shape later.
struct KaraokeSungStage {
    let index: Int
    /// The name of the effect, for the numbers that it draws.
    let key: String
    let engine: KaraokeEffectVariationEngine
    /// In pixels of the script.
    let center: CGPoint
    let unit: Double
    /// Half as wide as the syllable, but not much less than a letter, and half as high as its letters.
    let half: Double
    let high: Double
    /// In milliseconds of the line.
    let start: Int
    let length: Int
    let lineEnd: Int
    /// The syllables beside it in the same row, from here.
    var before: CGPoint?
    var after: CGPoint?
    var isLast = false
    /// Much longer than the others.
    var isHeld = false
    /// Sung with force: by the sound when the effects follow it, or else the held ones and the last one.
    var isLoud = false
    var density = 1.0
    /// Whether the color runs through the syllable. Nothing may cut it in two then.
    var sweeps = false
    /// Only lyric echoes use text. The exporter has already escaped it.
    var lyric = ""
    var bloomMs = 0

    /// What is left of the line when the syllable starts. Never less than a moment, so nothing ends before it begins.
    var rest: Int { max(240, lineEnd - start) }

    func count(_ usual: Int, atLeast least: Int = 1) -> Int { max(least, Int((Double(usual) * density).rounded())) }
    /// The same number for the same line and syllable every time.
    func some(_ name: String, _ particle: Int, _ range: ClosedRange<Double>) -> Double {
        engine.sample(key: "sung.\(key).\(name)", syllable: index, particle: particle, low: range.lowerBound, high: range.upperBound)
    }
    /// One of some drawings, never the same for two syllables in a row.
    func pick<Item>(_ items: [Item], _ particle: Int = 0) -> Item { items[engine.variantIndex(key: "sung.\(key)", count: items.count, syllable: index, particle: particle)] }
    /// From -1 to 1, evenly.
    func across(_ place: Int, of count: Int) -> Double { count < 2 ? 0 : 2 * Double(place) / Double(count - 1) - 1 }
}

/// The shapes of one effect around one syllable. The ones that it cannot do without come first, because a full line takes the last ones.
struct KaraokeSungPass {
    typealias Art = KaraokeSceneArt

    /// A change while a shape is there, in milliseconds from the start of the syllable. It is written as a `\t`.
    struct Key {
        var time: Range<Int>
        var opacity: Double?
        var hex: String?
        var zoom: CGSize?
        var angle: Double?
        var tilt: CGSize?

        init(_ time: Range<Int>, opacity: Double? = nil, hex: String? = nil, zoom: Double? = nil, stretch: CGSize? = nil, angle: Double? = nil, tilt: CGSize? = nil) {
            (self.time, self.opacity, self.hex, self.angle, self.tilt) = (time, opacity, hex, angle, tilt)
            self.zoom = stretch ?? zoom.map { CGSize(width: $0, height: $0) }
        }
    }

    let stage: KaraokeSungStage
    let turn: KaraokeQuarterTurn?
    /// Of the shapes below and above the text.
    let layers: (below: Int, above: Int)
    /// Pixels of a 720p video, for `\blur`.
    let pixel: Double
    private(set) var shapes: [(event: KaraokeAnimatedEvent, isAbove: Bool)] = []
    private var isLoose = false

    /// 21i: for loose bits, such as glints, stones, petals and dust: `p.loose.draw(…)`. They get the layer of the particles, below the
    /// glow and every text, whatever `above` says.
    var loose: Self {
        get {
            var copy = self
            copy.isLoose = true
            return copy
        }
        _modify {
            isLoose = true
            defer { isLoose = false }
            yield &self
        }
    }

    init(_ stage: KaraokeSungStage, turn: KaraokeQuarterTurn?, layers: (below: Int, above: Int), pixel: Double) {
        (self.stage, self.turn, self.layers, self.pixel) = (stage, turn, layers, pixel)
    }

    /// - Parameters:
    ///   - time: From the start of the syllable. It can start before that.
    ///   - x: Along the text, and `y` up from it.
    ///   - high: The one that belongs to `wide` without it.
    ///   - way: When it moves. All of the time without one.
    ///   - angle: Against the clock.
    ///   - tilt: `\frx` and `\fry`.
    ///   - edge: A line around it, with its width.
    ///   - pivot: What it turns around when that is not its own middle.
    ///   - isUpright: Whether it stays upright in a column, such as a drop that falls or a word.
    mutating func draw(
        _ art: Art, _ hex: String, _ time: Range<Int>, _ x: Double, _ y: Double, _ wide: Double, _ high: Double? = nil, to end: (x: Double, y: Double)? = nil, way: Range<Int>? = nil,
        opacity: Double = 1, blur: Double = 0, angle: Double = 0, tilt: CGSize = .zero, keys: [Key] = [], fade: (in: Int, out: Int) = (30, 90), edge: (hex: String, width: Double)? = nil,
        above: Bool = false, pivot: (x: Double, y: Double)? = nil, isUpright: Bool = false, isMirrored: Bool = false, crop: CGSize? = nil
    ) {
        let origin = stage.start, first = max(0, origin + time.lowerBound) / 10 * 10, last = min(stage.lineEnd, origin + time.upperBound) / 10 * 10
        let size = CGSize(width: wide * stage.unit, height: (high ?? wide * art.height / art.width) * stage.unit)
        guard last - first >= 30, size.width > 0, size.height > 0 else { return }
        let length = last - first, quarter = turn != nil && !isUpright ? -90.0 : 0

        func turned(_ x: Double, _ y: Double) -> CGPoint {
            let point = CGPoint(x: stage.center.x + x * stage.unit, y: stage.center.y - y * stage.unit)
            return turn?.column(point) ?? point
        }
        func place(_ x: Double, _ y: Double) -> CGPoint {
            guard let pivot, turn != nil else { return turned(x, y) }
            // The quarter turn of a column goes around the pivot too, so the place is the one from before it.
            let middle = turned(pivot.x, pivot.y)
            return CGPoint(x: middle.x + (x - pivot.x) * stage.unit, y: middle.y - (y - pivot.y) * stage.unit)
        }
        func rotation(_ angle: Double) -> String { "\\frz\(KaraokeLineAnimator.pixels(angle + quarter))" }
        func lean(_ tilt: CGSize) -> String {
            let spin = tilt.height + (isMirrored ? 180 : 0)
            // What leans over one axis of a line does so over the other one of a column.
            let (x, y) = quarter == 0 ? (tilt.width, spin) : (spin == 0 ? 0 : -spin, tilt.width)
            return "\\frx\(KaraokeLineAnimator.pixels(x))\\fry\(KaraokeLineAnimator.pixels(y))"
        }
        func scale(_ zoom: CGSize) -> String {
            "\\fscx\(KaraokeLineAnimator.pixels(100 * size.width * zoom.width / art.width))\\fscy\(KaraokeLineAnimator.pixels(100 * size.height * zoom.height / art.height))"
        }
        func alpha(_ opacity: Double) -> String {
            let code = KaraokeLineAnimator.assAlpha(opacity)
            return edge == nil ? "\\1a\(code)" : "\\1a\(code)\\3a\(code)"
        }
        func color(_ hex: String) -> String { "\\1c\(ASSExporter.assColorCode(fromHex: hex) ?? "&HFFFFFF&")" }

        // What was over before the shape is on screen is how it starts.
        var (opacity, hex, zoom, angle, tilt) = (opacity, hex, CGSize(width: 1, height: 1), angle, tilt), changes = ""
        for key in keys.sorted(by: { $0.time.lowerBound < $1.time.lowerBound }) {
            let from = (origin + key.time.lowerBound - first) / 10 * 10, to = (origin + key.time.upperBound - first) / 10 * 10
            guard to > 0 else {
                (opacity, hex, zoom, angle, tilt) = (key.opacity ?? opacity, key.hex ?? hex, key.zoom ?? zoom, key.angle ?? angle, key.tilt ?? tilt)
                continue
            }
            let begin = max(0, from), stop = min(length, max(to, begin + 10))
            let tags = [key.hex.map(color), key.opacity.map(alpha), key.zoom.map(scale), key.angle.map(rotation), key.tilt.map(lean)].compactMap(\.self).joined()
            if begin < stop, !tags.isEmpty { changes += "\\t(\(begin),\(stop),\(tags))" }
        }
        let start = place(x, y)
        var position = "\\pos(\(KaraokeShapePass.point(start)))"
        if let end, (end.x, end.y) != (x, y) {
            let way = way ?? time, (from, to) = (origin + way.lowerBound - first, origin + max(way.upperBound, way.lowerBound + 10) - first)
            func point(_ ms: Int) -> CGPoint {
                let share = min(1, max(0, Double(ms - from) / Double(max(1, to - from))))
                return place(x + (end.x - x) * share, y + (end.y - y) * share)
            }
            let begin = min(max(0, from), length) / 10 * 10, stop = min(max(0, to), length) / 10 * 10
            if stop > begin, KaraokeShapePass.point(point(begin)) != KaraokeShapePass.point(point(stop)) {
                position = "\\move(\(KaraokeShapePass.point(point(begin))),\(KaraokeShapePass.point(point(stop)))\(begin > 0 || stop < length ? ",\(begin),\(stop)" : ""))"
            } else {
                position = "\\pos(\(KaraokeShapePass.point(point(stop))))"
            }
        }
        if let pivot { position += "\\org(\(KaraokeShapePass.point(turned(pivot.x, pivot.y))))" }
        if let crop {
            let a = turned(-crop.width / 2, crop.height / 2), b = turned(crop.width / 2, -crop.height / 2)
            position += "\\clip(\(Int(min(a.x, b.x))),\(Int(min(a.y, b.y))),\(Int(max(a.x, b.x))),\(Int(max(a.y, b.y))))"
        }
        var (rise, fall) = (first > max(0, origin + time.lowerBound) + 10 ? 0 : fade.in, fade.out)
        if rise + fall > length { (rise, fall) = (rise * length / (rise + fall), fall * length / (rise + fall)) }
        let turns = angle + quarter != 0 || pivot != nil || keys.contains { $0.angle != nil }, leans = tilt != .zero || isMirrored || keys.contains { $0.tilt != nil }
        let border = edge.map { "\\bord\(KaraokeLineAnimator.pixels($0.width * stage.unit))\\3c\(ASSExporter.assColorCode(fromHex: $0.hex) ?? "&H000000&")" } ?? "\\bord0"
        let head = "\\an5\(position)\(border)\\shad0\(color(hex))\(alpha(opacity))\(blur > 0 ? KaraokeLineAnimator.blurTag(blur * pixel) : "")\(scale(zoom))"
        let text = "{\(head)\(turns ? rotation(angle) : "")\(leans ? lean(tilt) : "")\(rise + fall > 0 ? "\\fad(\(rise),\(fall))" : "")\(changes)\\p1}\(art.path){\\p0}"
        shapes.append((KaraokeAnimatedEvent(startCs: first / 10, endCs: last / 10, layer: isLoose ? KaraokeLayerOrder.particles : above ? layers.above : layers.below, text: text), above && !isLoose))
    }

    /// Escaped copies share the same allowance as the drawings. No font override, karaoke tags or independent text track.
    mutating func echo(_ hex: String, _ time: Range<Int>, _ x: Double, _ y: Double, to end: (Double, Double), opacity: Double, hollow: Bool = false, inverted: Bool = false) {
        let first = max(0, stage.start + time.lowerBound) / 10, last = min(stage.lineEnd, stage.start + time.upperBound) / 10
        guard last > first, !stage.lyric.isEmpty, let ink = ASSExporter.assColorCode(fromHex: hex) else { return }
        func place(_ x: Double, _ y: Double) -> String {
            let point = CGPoint(x: stage.center.x + x * stage.unit, y: stage.center.y - y * stage.unit)
            return KaraokeShapePass.point(turn?.column(point) ?? point)
        }
        let a = place(x, y), b = place(end.0, end.1), alpha = KaraokeLineAnimator.assAlpha(opacity)
        let position = a == b ? "\\pos(\(a))" : "\\move(\(a),\(b))"
        let orientation = (turn == nil ? "" : "\\frz-90") + (inverted ? (turn == nil ? "\\frx180" : "\\fry180") : "")
        let fill = hollow ? "&HFF&" : alpha, fade = min(12, (last - first) / 2) * 10
        let tags = "\\an5\(position)\(orientation)\\shad0\\bord\(KaraokeLineAnimator.pixels(pixel))\\1c\(ink)\\3c\(ink)\\1a\(fill)\\3a\(alpha)\\fad(0,\(fade))"
        shapes.append((KaraokeAnimatedEvent(startCs: first, endCs: last, layer: layers.below, text: "{\(tags)}\(stage.lyric)"), false))
    }

    /// A line that grows from one point to another, and stays.
    mutating func trace(
        _ hex: String, _ from: (x: Double, y: Double), _ to: (x: Double, y: Double), _ thick: Double, _ time: Range<Int>, grows: Int, opacity: Double = 1, blur: Double = 0, above: Bool = false,
        fade: (in: Int, out: Int) = (10, 120)
    ) {
        let long = hypot(to.x - from.x, to.y - from.y), angle = atan2(to.y - from.y, to.x - from.x) * 180 / .pi, grown = time.lowerBound..<time.lowerBound + grows, small = 0.02
        guard long > 0 else { return }
        // Its middle goes along while it gets longer, so its first end stays where it is.
        draw(.block, hex, time, from.x + (to.x - from.x) * small, from.y + (to.y - from.y) * small, long * small, thick, to: ((from.x + to.x) / 2, (from.y + to.y) / 2), way: grown,
             opacity: opacity, blur: blur, angle: angle, keys: [Key(grown, stretch: CGSize(width: 1 / small, height: 1))], fade: fade, above: above)
    }
}

// MARK: - Around the syllables

extension KaraokeLineAnimator {
    var hasSungShapes: Bool { particleLimit > 0 && animation.hasSyllableSungFX }

    /// The shapes below and above the text: at most 12 for a syllable, however many effects it has.
    func sungFXEvents(_ pieces: [KaraokeLineLayout.Piece], look: Look, limit: Int, escape: (String) -> String = { $0 }) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        let effects = animation.syllableSungFX, sung = pieces.filter { $0.endCs > $0.startCs }
        guard animation.hasSyllableSungFX, look.colors != nil, limit > 0, !sung.isEmpty else { return ([], []) }
        let turn = columnTurn, engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0), text = fontSize / 40
        let lengths = sung.map { ($0.endCs - $0.startCs) * 10 }, usual = lengths.sorted()[lengths.count / 2], longest = lengths.max() ?? 0
        let centers = sung.map { turn?.line($0.center) ?? $0.center }

        let bloom = effects.contains { $0.kind == .colorlessToColor } ? firstStrongBeatMs : 0
        let groups = sung.indices.map { place -> [(event: KaraokeAnimatedEvent, isAbove: Bool)] in
            let piece = sung[place], length = lengths[place], isHeld = length >= 400 && length * 5 >= usual * 8
            let isLoud = animation.audioReactive != nil ? level(of: piece).loudness > 0.62 : isHeld || place == sung.count - 1 || length == longest && length * 4 >= usual * 5
            let active = reacting(to: piece).animation
            func makeStage(key: String, intensity: Double, density: Double, lyric: String = "") -> KaraokeSungStage {
                let unit = text * min(1.6, 0.4 + 0.6 * intensity)
                func neighbor(_ other: Int) -> CGPoint? {
                    guard centers.indices.contains(other), abs(centers[other].y - centers[place].y) < fontSize / 2 else { return nil }
                    return CGPoint(x: (centers[other].x - centers[place].x) / unit, y: 0)
                }
                var stage = KaraokeSungStage(
                    index: place, key: key, engine: engine, center: centers[place], unit: unit, half: max(piece.length / 2, 10 * text) / unit, high: 17 * text / unit,
                    start: piece.startCs * 10, length: length, lineEnd: durationMs, before: neighbor(place - 1), after: neighbor(place + 1), isLast: place == sung.count - 1, isHeld: isHeld,
                    isLoud: isLoud, density: density * (detail.isThin ? 0.6 : 1), sweeps: fill == .kf
                )
                stage.lyric = lyric
                stage.bloomMs = bloom
                return stage
            }
            var drawings = active.syllableSungFX.map { effect in
                let effect = effect.safe
                let lyric = switch effect.kind {
                case .cloneCrowd, .skippedSecond, .vanishingCamouflage, .outOfStepReflection, .socialMeltdown: escape(piece.text)
                default: ""
                }
                let stage = makeStage(key: effect.kind.rawValue, intensity: effect.intensity, density: effect.density, lyric: lyric)
                var pass = KaraokeSungPass(stage, turn: turn, layers: (drawsOverParticles ? KaraokeLayerOrder.stage : look.layer - 1, look.layer + 2), pixel: self.unit)
                effect.kind.drawSyllable(stage, effect.inks, &pass)
                return pass.shapes
            }
            for effect in active.syllablePackSungFX {
                let stage = makeStage(key: "\(effect.id).\(effect.seedOffset)", intensity: effect.intensity, density: effect.density)
                // A base text may itself have a nonzero layer. Reserve layer 1 exclusively for loose shapes.
                var pass = KaraokeSungPass(stage, turn: turn, layers: (KaraokeLayerOrder.stage, look.layer + 2), pixel: self.unit)
                effect.drawPackSyllable(&pass)
                drawings.append(pass.shapes)
            }
            // fairly gives every nonempty effect at least one shape. When there are more
            // effects than places, rotate the first place so a pack cannot starve.
            let capacity = KaraokeParticleLayer.maxPerSyllable
            if !active.packSungFX.isEmpty, drawings.count > capacity {
                drawings.removeAll(where: \.isEmpty)
                if drawings.count > capacity {
                    let first = place * capacity % drawings.count
                    drawings = (0..<capacity).map { drawings[(first + $0) % drawings.count] }
                }
            }
            return KaraokeEventBudget.fairly(drawings)
        }
        let shown = Self.fitting(groups, limit: min(limit, particleLimit))
        return (shown.filter { !$0.isAbove }.map(\.event), shown.filter(\.isAbove).map(\.event))
    }

    // MARK: The letters

    /// When a cut goes through a syllable, and when it is closed again. The two halves are apart in between.
    private func cut(of syllable: Range<Int>) -> (opens: Int, closes: Int)? {
        guard animation.sungFX.contains(where: { $0.kind == .delayedCut }), syllable.count >= 120 else { return nil }
        let opens = syllable.lowerBound + min(240, syllable.count * 2 / 50 * 10)
        // A sweep must not be cut in two, so there the halves only close when the next syllable starts.
        return (opens, fill == .kf ? syllable.upperBound : min(syllable.upperBound - 20, opens + 160))
    }

    /// 20j: how far one half of a syllable is from the other after a cut.
    func cutTrack(_ share: Double, of cell: Cell) -> KaraokeTrack? {
        guard let cut = cut(of: cell.piece.startCs * 10..<cell.piece.endCs * 10), cell.motion.slide.points.count < 2, let effect = animation[sung: .delayedCut] else { return nil }
        let away = (share < 0.5 ? 4.0 : -4) * fontSize / 40 * min(1.6, 0.4 + 0.6 * effect.safe.intensity), opened = [(cut.opens, 0), (cut.opens + 20, away)]
        return KaraokeTrack(fill == .kf ? opened : opened + [(cut.closes, away), (cut.closes + 20, 0)])
    }

    /// 20j: what the letters do with the sung effects.
    func addSungMotion(_ syllable: Range<Int>, _ piece: KaraokeLineLayout.Piece, on line: Motion, _ motion: inout Motion) {
        guard !syllable.isEmpty, animation.hasSungMotion else { return }
        let start = syllable.lowerBound / 10 * 10, end = syllable.upperBound / 10 * 10, span = max(40, end - start), struck = min(end, start + max(20, min(60, span / 50 * 10)))
        let own = pulses.firstIndex { $0.startCs == piece.startCs && $0.center == piece.center } ?? piece.syllable, isOdd = !own.isMultiple(of: 2), turn = columnTurn
        /// Up or down in one move, and back only after the syllable, so a sweep stays whole.
        func lift(_ height: Double) -> KaraokeTrack { KaraokeTrack([(start, 0), (struck, height), (end, height)] + (durationMs - end >= 40 ? [(min(durationMs, end + 90), 0)] : [])) }
        /// Points of a shake, evenly over some time.
        func shake(_ angles: [Double], over ms: Int) -> KaraokeTrack {
            let step = max(20, ms / max(1, angles.count) / 10 * 10)
            return course([(start, 0)] + angles.enumerated().map { (start + ($0.offset + 1) * step, $0.element) })
        }
        /// A point beside the syllable that it turns around, up from its middle.
        func pivot(_ up: Double) -> CGPoint {
            let center = turn?.line(piece.center) ?? piece.center, point = CGPoint(x: center.x, y: center.y - up)
            return turn?.column(point) ?? point
        }
        for effect in animation.packSungFX where effect.movesText {
            let force = effect.intensity
            func pulse(_ peak: Double, base: Double = 0) -> KaraokeTrack {
                course([(start, base), (struck, peak), (max(end, struck + 10), base)])
            }
            switch effect.textMotion {
            case .none: break
            case .recoilShake: motion.add(\.angle, shake([6 * force, -4 * force, 0], over: min(180, span)))
            case .impactSquash: motion.stretch(pulse(1 + 0.15 * force, base: 1), pulse(1 - 0.2 * force, base: 1))
            case .liftPop:
                motion.add(\.hop, lift(6 * fontSize / 40 * force))
                motion.grow(pulse(1 + 0.12 * force, base: 1))
            case .flashRim:
                motion.rim = ASSExporter.assColorCode(fromHex: effect.accentHex)
                motion.glowEdge = motion.glowEdge.merged(with: pulse(1), max)
                motion.add(\.outline, pulse(force * unit * 2))
            case .hollowPhase:
                motion.isOpen = true
                motion.leastOutline = max(motion.leastOutline, 1.2 * unit)
                motion.hollow = motion.hollow.merged(with: pulse(min(1, force)), max)
            case .tintPulse:
                motion.tintColor = ASSExporter.assColorCode(fromHex: effect.primaryHex) ?? "&HFFFFFF&"
                motion.tint = pulse(min(1, force))
            case .tiltSwing: motion.add(\.angle, pulse((isOdd ? -12 : 12) * force))
            }
        }
        for effect in animation.sungFX where effect.kind.movesText {
            let size = min(1.6, 0.4 + 0.6 * effect.safe.intensity), px = fontSize / 40 * size
            switch effect.kind {
            case .fistBarrage:
                let step = max(40, min(100, span / 50 * 10))
                motion.add(\.angle, course([(start, 0)] + [5.0, -6, 4, -3].enumerated().map { (start + ($0.offset + 1) * step, $0.element * size) } + [(start + 5 * step, 0)]))
                motion.grow(course([(start, 1), (start + step, 0.94), (start + 2 * step, 1.03), (start + 3 * step, 0.95), (start + 5 * step, 1)]))
            case .weightlessRubble: motion.add(\.hop, lift(4 * px))
            case .craterPress:
                motion.add(\.hop, KaraokeTrack([(start, 0), (struck, -5 * px)]))
                motion.stretch(course([(start, 1), (struck, 1.1), (struck + 120, 1)]), course([(start, 1), (struck, 0.84), (struck + 120, 1)]))
            case .pressureLean:
                // Each syllable leans away from the one that is sung now, and is upright while it is its own turn.
                func lean(_ sung: Int) -> Double {
                    let far = own - sung, row = turn?.line(piece.center).y ?? piece.center.y, other = turn?.line(pulses[sung].center).y ?? pulses[sung].center.y
                    return far == 0 || abs(far) > 2 || abs(row - other) > fontSize / 2 ? 0 : (far > 0 ? -13.0 : 13) / Double(abs(far)) * size
                }
                var points: [(ms: Int, value: Double)] = [], last = 0.0
                for place in pulses.indices {
                    let from = pulses[place].startCs * 10, angle = lean(place)
                    if angle != last { points += [(from, last), (from + 90, angle)] }
                    last = angle
                }
                if last != 0, let from = pulses.last.map({ $0.endCs * 10 }) { points += [(from, last), (from + 160, 0)] }
                guard points.count > 1 else { continue }
                motion.add(\.angle, course(points))
                motion.origin = motion.origin ?? pivot(-14 * px)
            case .droppedWeights:
                motion.add(\.hop, lift(8 * px))
                motion.stretch(course([(start, 1), (struck, 0.94), (struck + 120, 1)]), course([(start, 1), (struck, 1.1), (struck + 120, 1)]))
            case .flashStep:
                let from = fill == .kf ? max(0, start - 170) : start
                guard fill == .kf ? start - from >= 150 : span >= 180, line.slide.changes(in: from..<from + 170).isEmpty else { continue }
                motion.hollow = motion.hollow.merged(with: course([(from, 0), (from + 10, 1), (from + 80, 1), (from + 90, 0)]), max)
                motion.show(course([(from, 1), (from + 10, 0.7), (from + 80, 0.05), (from + 90, 0.3), (from + 150, 1)]))
                motion.add(\.slide, KaraokeTrack([(from + 80, 0), (from + 90, (isOdd ? 26 : -26) * px), (from + 150, 0)]))
            case .overheatVent: motion.flash = motion.flash.merged(with: course([(start, 0), (start + 60, 1), (start + span * 3 / 50 * 10, 0.85), (end, 0)]), max)
            case .armorUp: motion.stretch(course([(start + 50, 1), (start + 90, 0.93), (start + 180, 1)]), course([(start + 50, 1), (start + 90, 0.93), (start + 180, 1)]))
            case .cablePurge: motion.add(\.angle, shake([3 * size, -2 * size, 0], over: 150))
            case .blueprintTrace:
                let filled = start + (fill == .kf ? 10 : min(220, max(20, span / 20 * 10)))
                motion.hollow = motion.hollow.merged(with: course([(start, 1), (filled, 0)]), max)
                // The part that a sweep has not reached yet keeps its shining edges.
                motion.glowEdge = motion.glowEdge.merged(with: course([(start, 0.9), (fill == .kf ? max(end, filled + 20) : filled + 20, 0)]), max)
                (motion.isOpen, motion.leastOutline) = (true, max(motion.leastOutline, 1.2 * unit))
            case .cipherDecode:
                let from = max(0, start - 200), read = start + min(180, max(20, span * 2 / 50 * 10))
                motion.show(course([(from, 1), (from + 40, 0.12), (read, 0.12), (read + 30, 1)]))
            case .transformationSilhouette:
                let over = min(640, max(120, span * 4 / 50 * 10))
                motion.hue = KaraokeTrack((0...4).map { (start + over * $0 / 40 * 10, Double($0)) })
                motion.whiteEdge = motion.whiteEdge.merged(with: course([(start, 0), (start + 40, 1), (start + over, 1), (start + over + 80, 0)]), max)
            case .angerVeinPop: motion.add(\.angle, shake([2, -2, 2, -2, 0].map { $0 * size }, over: min(300, span)))
            case .dizzyStars: motion.add(\.angle, shake([6, -6, 5, -4, 0].map { $0 * size }, over: min(900, max(300, span))))
            case .dustCloudBrawl: motion.add(\.angle, shake([8, -7, 6, -8, 5, 0].map { $0 * size }, over: min(600, span)))
            case .giantSoundLetters: motion.grow(course([(start, 1), (start + 60, 1 + 0.14 * size), (start + 200, 1)]))
            case .puppetStrings:
                let limp = (isOdd ? 13 : -13) * size
                motion.add(\.angle, course([(start, limp), (struck, -0.4 * limp), (struck + 70, 0)]))
                motion.add(\.hop, KaraokeTrack([(start, -5 * px), (struck, 0)]))
            case .norenSway:
                motion.add(\.angle, shake([7, -6, 4, -2, 0].map { $0 * size * (isOdd ? -1 : 1) }, over: min(900, max(400, span))))
                motion.origin = motion.origin ?? pivot(22 * px)
            case .paperScreenShadow: motion.show(course([(start, 0.45), (start + 110, 1)]))
            case .fanChant:
                motion.add(\.hop, lift(5 * px))
                motion.grow(course([(start, 1), (start + 60, 1 + 0.08 * size), (start + 180, 1)]))
            case .instantPhoto:
                let tilt = Self.photoTilt(own, variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0))
                motion.add(\.angle, course([(start + 30, 0), (start + 70, tilt), (end + 180, tilt), (end + 280, 0)]))
            default: stylizedMotion(effect, start: start, end: end, piece: piece, px: px, &motion)
            }
        }
    }

    /// The photo and the letters in it lean by the same angle.
    static func photoTilt(_ index: Int, _ engine: KaraokeEffectVariationEngine) -> Double {
        engine.sample(key: "sung.instantPhoto.tilt", syllable: index, low: 3, high: 6) * (index.isMultiple(of: 2) ? 1 : -1)
    }
}

// MARK: - 20k Motion of the actual letters

extension KaraokeLineAnimator {
    /// When the song has no accents, its last beat opens the palette.
    var firstStrongBeatMs: Int {
        let strong = pulses.first { piece in
            if animation.audioReactive != nil { return level(of: piece).loudness > 0.62 }
            return piece.endCs - piece.startCs >= 40
        }
        return ((strong ?? pulses.last)?.startCs ?? 0) * 10
    }

    func stylizedMotion(_ fx: KaraokeSungFX, start: Int, end: Int, piece: KaraokeLineLayout.Piece, px: Double, _ motion: inout Motion) {
        let hit = start + 50, release = end + 100
        func ink(_ slot: Int) -> String { ASSExporter.assColorCode(fromHex: fx.inks[slot]) ?? "&HFFFFFF&" }
        func pulse(_ peak: Double) -> KaraokeTrack { course([(start, 0), (hit, peak), (max(end, hit + 10), 0)]) }
        func color(_ slot: Int, _ track: KaraokeTrack) { motion.tintColor = ink(slot); motion.tint = track }
        /// 20n: away in one move, and back only when nothing is swept anymore. A second move would cut a sweep in two.
        func stays(_ from: Int, _ height: Double) -> KaraokeTrack {
            KaraokeTrack([(from, 0), (from + 20, height), (max(end, from + 20), height)] + (durationMs - end >= 40 ? [(min(durationMs, max(end, from + 20) + 90), 0)] : []))
        }
        let isSwept = fill == .kf
        switch fx.kind {
        case .blackSparkHit:
            motion.add(\.angle, course([(start, 0), (hit, -9), (hit + 60, 4), (hit + 130, 0)]))
            motion.stretch(course([(start, 1), (hit, 1.24), (hit + 110, 1)]), course([(start, 1), (hit, 0.78), (hit + 110, 1)]))
        case .cloneCrowd:
            motion.grow(course([(start, 1), (hit, 1.1), (hit + 130, 1)]))
        case .thousandPetalBlades:
            color(0, pulse(0.94))
            motion.whiteEdge = pulse(1)
        case .wantedPoster:
            motion.grow(course([(max(0, start - 80), 1), (start, 1.42), (hit, 0.88), (hit + 60, 1)]))
            color(1, pulse(1))
        case .alreadyOver:
            motion.grow(course([(end, 1), (end + 50, 1.52), (end + 170, 1)]))
            motion.flash = course([(end, 0), (end + 40, 1), (end + 170, 0)])
        case .skippedSecond:
            motion.add(\.slide, course([(start, 0), (start + 10, 14 * px), (max(start + 20, end), 14 * px), (release, 0)]))
        case .strangePalette:
            let loud = animation.audioReactive == nil ? end - start >= 400 || piece == pulses.last : level(of: piece).loudness > 0.62
            motion.hue = course([(start, 0), (start + 10, loud ? 3 : 1), (max(hit, end), 4)])
            motion.rim = ink(loud ? 1 : 0)
            motion.glowEdge = pulse(1)
        case .petrifySweep:
            let sweep = max(0, start / 40 * 10 - 180)
            color(1, course([(sweep, 0), (min(start, sweep + 40), 1), (start + 10, 0)]))
        case .fallingSeedBurst:
            motion.add(\.outline, pulse(px * 1.5))
            motion.rim = ink(2)
            motion.glowEdge = pulse(1)
            color(0, pulse(0.88))
        case .commandEye:
            var flashes: [(Int, Double)] = []
            for beat in pulses {
                let t = beat.startCs * 10, span = (beat.endCs - beat.startCs) * 10
                guard span >= 30, t >= (flashes.last?.0 ?? 0) else { continue }
                flashes += [(t, 0), (t + 10, 0.58), (t + min(170, span - 10), 0)]
            }
            if !flashes.isEmpty { color(0, course(flashes)) }
        case .vanishingCamouflage:
            motion.hollow = course([(start, 0), (hit, 1), (max(hit + 10, end), 1), (release, 0)])
            motion.show(course([(start, 1), (hit, 0.45), (hit + 60, 0.8), (hit + 120, 0.39), (max(release, hit + 180), 1)]))
            motion.isOpen = true
            motion.leastOutline = max(motion.leastOutline, 1.1 * unit)
            motion.rim = ink(0)
            motion.glowEdge = motion.hollow
        case .cloudedHue:
            motion.rim = ink(0)
            motion.glowEdge = course([(0, 1), (durationMs, 0)])
            color(1, course([(0, 0), (durationMs, 0.8)]))
        case .dataReskin:
            motion.hollow = pulse(0.94)
            motion.isOpen = true
            color(0, course([(start, 0), (end, 0.95)]))
        case .returnPoint:
            let t = (pulses.first?.startCs ?? 0) * 10, shift = piece.syllable.isMultiple(of: 2) ? -5.0 : 5.0
            motion.add(\.hop, isSwept && start == t ? stays(t, shift * px) : course([(t - 30, 0), (t + 20, shift * px), (t + 100, 0)]))
        case .grayCrowd:
            color(1, .steps(from: 1, [(start, 0), (end, 1)]))
        case .stillPatternFabric, .outOfStepReflection:
            motion.add(\.hop, isSwept ? stays(start, px * 6) : course([(start, 0), (min(hit, end), px * 6), (release, 0)]))
        case .colorlessToColor:
            let t = firstStrongBeatMs
            color(1, course([(t, 1), (t + 160, 0)]))
            motion.rim = ink(0)
            motion.glowEdge = course([(t, 0), (t + 140, 1), (t + 500, 0)])
        case .deepWaterSilence:
            motion.add(\.hop, course([(0, 0), (durationMs, -15 * px)]))
            motion.add(\.blur, course([(0, 0.4 * px), (durationMs, 2.8 * px)]))
        case .pencilSketchSeconds:
            color(1, course([(durationMs * 3 / 50 * 10, 0), (durationMs * 4 / 50 * 10, 1)]))
            motion.blackEdge = motion.tint
        case .starPupil:
            motion.whiteEdge = pulse(0.84)
        case .socialMeltdown:
            if isSwept {
                // 20n: a turn cuts nothing, so the letters shiver around their middle while they are swept.
                motion.add(\.angle, course([(start, 0), (start + 30, 4), (start + 60, -5), (start + 90, 0)]))
            } else {
                motion.add(\.slide, course([(start, 0), (start + 30, 3 * px), (start + 60, -4 * px), (start + 90, 0)]))
            }
            motion.add(\.hop, course([(start, 0), (end, -8 * px), (release, -13 * px), (release + 160, 0)]))
            motion.stretch(course([(end, 1), (release, 1.5), (release + 160, 1)]), course([(end, 1), (release, 0.28), (release + 160, 1)]))
        case .xRayZap:
            color(1, pulse(1))
            motion.whiteEdge = pulse(1)
        default: break
        }
    }
}
