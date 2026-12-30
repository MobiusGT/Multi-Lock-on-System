import CoreGraphics
import Foundation

// MARK: - 20e Where a scene stands, and how it is drawn

/// What a scene knows of its line. All places are those of a line that is read from side to side. A column turns every shape later.
struct KaraokeSceneStage {
    struct Beat {
        /// Milliseconds from the start of the line on screen.
        var time: Range<Int>
        var center: CGPoint
        /// Much longer than the others.
        var isHeld: Bool
        /// From 0 for the first one to 1 for the last one.
        var share: Double
    }

    /// The whole picture.
    let screen: CGRect
    /// Around the sung text.
    let line: CGRect
    /// Around every text of the line, for what must stay clear of all of them.
    let texts: [CGRect]
    /// Pixels of a 720p video in pixels of the script.
    let unit: Double
    /// The same for a text of 40 pixels, so what belongs to the text grows with it.
    let size: Double
    let durationMs: Int
    let beats: [Beat]
    let turn: KaraokeQuarterTurn?
    let staged: KaraokeStagedScene
    var plan = KaraokeScenePlan.alone
    /// Whose shapes are drawn now.
    private(set) var part: Part

    /// 20j: the scene or one of the line-wide effects.
    struct Part {
        var key: String
        var intensity: Double
        var density: Double
        var drawsForeground = false
        /// Every line of a song has the same stars and houses, so its scene stays where it is from line to line.
        var engine: KaraokeEffectVariationEngine

        init(_ scene: KaraokeLineScene) {
            (key, intensity, density, drawsForeground) = (scene.kind.rawValue, scene.intensity, scene.density, scene.drawsForeground)
            engine = KaraokeEffectVariationEngine(lineID: KaraokeDice.seed("scene.\(key)"), userSeed: 0)
        }

        init(_ effect: KaraokePackSungFX) {
            key = "\(effect.id).\(effect.seedOffset)"
            (intensity, density, drawsForeground) = (effect.intensity, effect.density, effect.foregroundEnabled)
            engine = KaraokeEffectVariationEngine(lineID: KaraokeDice.seed("sung.\(key)"), userSeed: 0)
        }

        init(_ effect: KaraokeSungFX) {
            (key, intensity, density) = (effect.kind.rawValue, effect.intensity, effect.density)
            engine = KaraokeEffectVariationEngine(lineID: KaraokeDice.seed("sung.\(key)"), userSeed: 0)
        }
    }

    /// The same stage for one of its effects.
    func with(_ effect: KaraokePackSungFX) -> Self {
        var copy = self
        copy.part = Part(effect)
        return copy
    }

    func with(_ effect: KaraokeSungFX) -> Self {
        var copy = self
        copy.part = Part(effect)
        return copy
    }

    /// - Parameters:
    ///   - pieces: The syllables of the sung text, with all of its columns.
    ///   - texts: The boxes of all texts of the line.
    init(
        _ staged: KaraokeStagedScene, pieces: [KaraokeLineLayout.Piece], box: CGRect, texts: [CGRect], canvas: CGSize, fontSize: Double, durationMs: Int, isVertical: Bool, plan: KaraokeScenePlan = .alone
    ) {
        let turn = isVertical ? KaraokeQuarterTurn(middle: CGPoint(x: box.midX, y: box.midY)) : nil, screen = CGRect(origin: .zero, size: canvas)
        (self.staged, self.turn, self.durationMs, self.plan) = (staged, turn, durationMs, plan)
        part = staged.scene.map(Part.init) ?? staged.effects.first.map(Part.init) ?? Part(staged.packEffects[0])
        (self.screen, line) = (turn?.line(screen) ?? screen, turn?.line(box) ?? box)
        self.texts = texts.filter { !$0.isNull }.map { turn?.line($0) ?? $0 }
        (unit, size) = (canvas.height / 720, max(canvas.height / 1_440, fontSize / 40))
        let sung = pieces.filter { $0.endCs > $0.startCs }, lengths = sung.map { ($0.endCs - $0.startCs) * 10 }.sorted()
        let usual = lengths.isEmpty ? 0 : lengths[lengths.count / 2]
        beats = sung.enumerated().map { number, piece in
            let length = (piece.endCs - piece.startCs) * 10
            return Beat(
                time: piece.startCs * 10..<piece.endCs * 10, center: turn?.line(piece.center) ?? piece.center, isHeld: length >= 400 && length * 5 >= usual * 8,
                share: sung.count > 1 ? Double(number) / Double(sung.count - 1) : 1
            )
        }
    }

    init(
        _ scene: KaraokeLineScene, pieces: [KaraokeLineLayout.Piece], box: CGRect, texts: [CGRect], canvas: CGSize, fontSize: Double, durationMs: Int, isVertical: Bool, plan: KaraokeScenePlan = .alone
    ) {
        guard let staged = KaraokeStagedScene(scene: scene) else { preconditionFailure("A scene is always something to draw.") }
        self.init(staged, pieces: pieces, box: box, texts: texts, canvas: canvas, fontSize: fontSize, durationMs: durationMs, isVertical: isVertical, plan: plan)
    }

    enum Side { case low, middle, high }

    /// Which part of the picture the line is in.
    var side: Side {
        let height = (line.midY - screen.minY) / max(1, screen.height)
        return height > 0.6 ? .low : height < 0.4 ? .high : .middle
    }

    /// The floor: the edge of the picture below a line at the bottom, or else a bit below the text.
    var ground: Double { side == .low ? max(screen.maxY, line.maxY) : line.maxY + 46 * size }
    /// The upper end of the stage around the text.
    var ceiling: Double { side == .high ? min(screen.minY, line.minY) : line.minY - (side == .low ? 96 : 46) * size }

    func number(_ key: String, _ one: Int, _ other: Int = 0, _ range: ClosedRange<Double>) -> Double {
        part.engine.sample(key: "\(part.key).\(key)", syllable: one, particle: other, low: range.lowerBound, high: range.upperBound)
    }

    /// Scenes with a highlight take the held syllables, or else the longest one.
    var climaxes: [Beat] {
        let held = beats.filter(\.isHeld)
        return held.isEmpty ? beats.max { $0.time.count < $1.time.count }.map { [$0] } ?? [] : held
    }
}

/// An original CC0 drawing with the size that its numbers have.
struct KaraokeSceneArt {
    var path: String
    var width = 100.0
    var height = 100.0
}

/// Collects the shapes of a scene and writes them as events.
struct KaraokeScenePass {
    /// What a scene goes without when its line has no room for all of it: first some of its props, then its finer layers.
    struct Detail: Equatable {
        var actors = 1.0
        var layers = 3

        static let full = Self()
        static let ladder = [full, Self(actors: 0.7), Self(actors: 0.45), Self(actors: 0.25), Self(actors: 0.25, layers: 2), Self(actors: 0.25, layers: 1)]
    }

    /// A change while a shape is there, in times of the line. It is written as a `\t`.
    struct Key {
        var time: Range<Int>
        var opacity: Double?
        var hex: String?
        /// Of the size of the shape.
        var zoom: CGSize?
        var angle: Double?

        init(_ time: Range<Int>, opacity: Double? = nil, hex: String? = nil, zoom: Double? = nil, stretch: CGSize? = nil, angle: Double? = nil) {
            (self.time, self.opacity, self.hex, self.angle) = (time, opacity, hex, angle)
            self.zoom = stretch ?? zoom.map { CGSize(width: $0, height: $0) }
        }
    }

    struct Shape {
        var art: KaraokeSceneArt
        var hex: String
        var time: Range<Int>
        var start: CGPoint
        var end: CGPoint
        var size: CGSize
        var opacity: Double
        var blur: Double
        var angle: Double
        var keys: [Key]
        /// Nil for the usual ones.
        var fade: (in: Int, out: Int)?
        var anchor: Int
        /// 0 for what makes the scene, 1 and 2 for what makes it finer.
        var layer: Int
        var isAccent: Bool
        /// How strong the colors of its scene or effect are.
        var gain = 1.0

        /// The same shape with less time: it is where it would be then.
        func trimmed(to range: Range<Int>) -> Self? {
            let first = max(time.lowerBound, range.lowerBound), last = min(time.upperBound, range.upperBound)
            guard last - first >= 20 else { return nil }
            func point(_ ms: Int) -> CGPoint {
                let share = Double(ms - time.lowerBound) / Double(max(1, time.count))
                return CGPoint(x: start.x + (end.x - start.x) * share, y: start.y + (end.y - start.y) * share)
            }
            var copy = self
            (copy.time, copy.start, copy.end) = (first..<last, point(first), point(last))
            for key in keys where key.time.upperBound <= first {
                (copy.opacity, copy.hex, copy.angle) = (key.opacity ?? copy.opacity, key.hex ?? copy.hex, key.angle ?? copy.angle)
            }
            // A size stays a part of the first one, so the last change of it goes on.
            let zoom = keys.last { $0.time.upperBound <= first && $0.zoom != nil }?.zoom
            copy.keys = (zoom.map { [Key(first..<first + 1, stretch: $0)] } ?? []) + keys.filter { $0.time.upperBound > first && $0.time.lowerBound < last }
            return copy
        }

        /// Everything that it may cover on its way.
        var reach: CGRect {
            let zoom = keys.compactMap(\.zoom).reduce(1) { max($0, $1.width, $1.height) }
            // A shape at another anchor than its middle turns around it.
            let half = hypot(size.width, size.height) * zoom / (anchor == 5 ? 2 : 1) + 3 * blur
            return CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)).insetBy(dx: -half, dy: -half)
        }
    }

    private(set) var stage: KaraokeSceneStage
    let detail: Detail
    private(set) var shapes: [Shape] = []

    init(_ stage: KaraokeSceneStage, detail: Detail) { (self.stage, self.detail) = (stage, detail) }

    /// 20j: what is drawn from here on belongs to one of the line-wide effects.
    mutating func begin(_ effect: KaraokePackSungFX) -> KaraokeSceneStage {
        stage = stage.with(effect)
        return stage
    }

    mutating func begin(_ effect: KaraokeSungFX) -> KaraokeSceneStage {
        stage = stage.with(effect)
        return stage
    }

    /// How many props of a kind there are.
    func count(_ usual: Int, atLeast least: Int = 1) -> Int { max(least, Int((Double(usual) * stage.part.density * detail.actors).rounded())) }

    /// The syllables that something happens on. Of too many, some that follow each other are one.
    func beats(atMost most: Int = 40) -> [KaraokeSceneStage.Beat] {
        let all = stage.beats, count = max(1, Int(Double(most) * detail.actors))
        guard all.count > count else { return all }
        return (0..<count).map { number in
            let own = all[number * all.count / count..<(number + 1) * all.count / count]
            var beat = own[own.startIndex]
            (beat.time, beat.isHeld) = (beat.time.lowerBound..<own[own.endIndex - 1].time.upperBound, own.contains(where: \.isHeld))
            return beat
        }
    }

    /// - Parameters:
    ///   - size: That of the drawing without one.
    ///   - time: All of the line without one.
    ///   - blur: In pixels of the script.
    ///   - layer: See `Shape.layer`.
    ///   - isAccent: Above the text. It is left out where it would come near a text.
    mutating func draw(
        _ art: KaraokeSceneArt, _ hex: String, _ start: CGPoint, _ size: CGSize? = nil, during time: Range<Int>? = nil, to end: CGPoint? = nil, opacity: Double = 1, blur: Double = 0,
        angle: Double = 0, keys: [Key] = [], fade: (in: Int, out: Int)? = nil, anchor: Int = 5, layer: Int = 0, isAccent: Bool = false
    ) {
        guard layer < detail.layers, !isAccent || stage.part.drawsForeground else { return }
        let size = size ?? CGSize(width: art.width, height: art.height)
        let whole = Shape(
            art: art, hex: hex, time: time ?? 0..<stage.durationMs, start: start, end: end ?? start, size: size, opacity: opacity, blur: blur, angle: angle, keys: keys, fade: fade,
            anchor: anchor, layer: layer, isAccent: isAccent, gain: stage.part.intensity
        )
        guard size.width > 0, size.height > 0, let shape = whole.trimmed(to: 0..<stage.durationMs) else { return }
        if isAccent, stage.texts.contains(where: { $0.insetBy(dx: -14 * stage.size, dy: -14 * stage.size).intersects(shape.reach) }) { return }
        shapes.append(shape)
    }

    // MARK: Beside the scene of another line

    /// The most shapes at one moment.
    static func peak(_ shapes: [Shape]) -> Int {
        let changes = shapes.flatMap { [($0.time.lowerBound, 1), ($0.time.upperBound, -1)] }.sorted { $0 < $1 }
        return changes.reduce(into: (now: 0, most: 0)) { count, change in
            count.now += change.1
            count.most = max(count.most, count.now)
        }.most
    }

    /// Up to `limit` of the shapes, those that make the scene first, and of the finer ones some from everywhere.
    private static func chosen(_ numbers: [Int], of shapes: [Shape], limit: Int) -> Set<Int> {
        var chosen: Set<Int> = []
        for layer in 0...2 {
            let own = numbers.filter { shapes[$0].layer == layer }, room = limit - chosen.count
            chosen.formUnion(own.count <= room ? own : (0..<max(0, room)).map { own[$0 * own.count / room] })
        }
        return chosen
    }

    /// The shapes with their final times and fades.
    func placed() -> [Shape] {
        let total = stage.durationMs, soft = min(320, max(60, total / 5)), half = Self.peak(shapes) / 2
        func shared(_ range: Range<Int>) -> Set<Int> { Self.chosen(shapes.indices.filter { shapes[$0].time.overlaps(range) }, of: shapes, limit: half) }
        var first = 0, last = total, before: Set<Int>?, after: Set<Int>?
        var fades = (in: soft, out: soft)
        switch stage.plan.before {
        case .alone: break
        case .seam(let ms): (first, fades.in) = (min(ms, total), 0)
        case .crossfade(let ms): (first, before) = (min(ms, total), shared(0..<min(ms, total)))
        }
        switch stage.plan.after {
        case .alone: break
        case .seam(let ms): (last, fades.out) = (max(0, total - ms), 0)
        case .crossfade(let ms): (last, after) = (max(0, total - ms), shared(max(0, total - ms)..<total))
        }
        return shapes.enumerated().compactMap { number, whole in
            let isEarly = before?.contains(number) == true, isLate = after?.contains(number) == true
            let from = isEarly ? 0 : first, to = isLate ? total : last
            guard from < to, var shape = whole.trimmed(to: from..<to) else { return nil }
            let length = shape.time.count
            var fade = whole.fade ?? (min(60, length / 4), min(140, length / 3))
            // At an edge of the scene, its own fade counts. In the middle of it, that of the shape.
            if isEarly, shape.time.lowerBound < first {
                fade.in = max(shape.time.lowerBound == 0 ? 0 : fade.in, first - shape.time.lowerBound)
            } else if shape.time.lowerBound == from, whole.time.lowerBound < from || whole.time.lowerBound == 0 && whole.fade == nil {
                fade.in = fades.in
            }
            if isLate, shape.time.upperBound > last {
                fade.out = max(shape.time.upperBound == total ? 0 : fade.out, shape.time.upperBound - last)
            } else if shape.time.upperBound == to, whole.time.upperBound > to || whole.time.upperBound == total && whole.fade == nil {
                fade.out = fades.out
            }
            // What comes and goes while the other scene is there is as faint as the rest.
            if isEarly, shape.time.upperBound <= first { shape.opacity *= Double(shape.time.lowerBound + shape.time.upperBound) / 2 / Double(max(1, first)) }
            if isLate, shape.time.lowerBound >= last { shape.opacity *= Double(2 * total - shape.time.lowerBound - shape.time.upperBound) / 2 / Double(max(1, total - last)) }
            if fade.in + fade.out > length {
                let share = Double(length) / Double(fade.in + fade.out)
                fade = (Int(Double(fade.in) * share), Int(Double(fade.out) * share))
            }
            shape.fade = fade
            return shape
        }
    }

    // MARK: Events

    /// - Parameter top: The layer of the accents.
    func event(_ shape: Shape, top: Int) -> KaraokeAnimatedEvent? {
        let first = shape.time.lowerBound / 10, last = shape.time.upperBound / 10
        guard last > first else { return nil }
        let length = (last - first) * 10, turn = stage.turn, quarter = turn == nil ? 0.0 : -90
        func point(_ p: CGPoint) -> String { KaraokeShapePass.point(turn?.column(p) ?? p) }
        func alpha(_ opacity: Double) -> String {
            let value = Int((255 * (1 - min(1, max(0, opacity * shape.gain)))).rounded()), digits = String(value, radix: 16, uppercase: true)
            return "\\1a&H\(digits.count < 2 ? "0" : "")\(digits)&"
        }
        func color(_ hex: String) -> String { "\\1c\(ASSExporter.assColorCode(fromHex: hex) ?? "&HFFFFFF&")" }
        func scale(_ zoom: CGSize) -> String {
            "\\fscx\(KaraokeLineAnimator.pixels(100 * shape.size.width * zoom.width / shape.art.width))\\fscy\(KaraokeLineAnimator.pixels(100 * shape.size.height * zoom.height / shape.art.height))"
        }
        func rotation(_ angle: Double) -> String { "\\frz\(KaraokeLineAnimator.pixels(angle + quarter))" }
        let isMoving = shape.start != shape.end, changes = shape.keys.map { key -> String in
            let from = max(0, key.time.lowerBound - shape.time.lowerBound), to = min(length, max(from + 1, key.time.upperBound - shape.time.lowerBound))
            let tags = [key.hex.map(color), key.opacity.map(alpha), key.zoom.map(scale), key.angle.map(rotation)].compactMap(\.self).joined()
            return from < to && !tags.isEmpty ? "\\t(\(from),\(to),\(tags))" : ""
        }.joined()
        let place = isMoving ? "\\move(\(point(shape.start)),\(point(shape.end)))" : "\\pos(\(point(shape.start)))"
        let fade = shape.fade.map { $0.in + $0.out > 0 ? "\\fad(\($0.in),\($0.out))" : "" } ?? ""
        let turned = shape.angle + quarter != 0 || shape.keys.contains { $0.angle != nil } ? rotation(shape.angle) : ""
        let head = "\\an\(shape.anchor)\(place)\\bord0\\shad0\(color(shape.hex))\(alpha(shape.opacity))\(shape.blur > 0 ? KaraokeLineAnimator.blurTag(shape.blur) : "")"
        return .init(
            startCs: first, endCs: last, layer: shape.isAccent ? top : KaraokeLineAnimator.sceneLayer,
            text: "{\(head)\(scale(CGSize(width: 1, height: 1)))\(fade)\(turned)\(changes)\\p1}\(shape.art.path){\\p0}"
        )
    }
}

extension KaraokeSceneStage {
    /// The events of the scene, below and above the text. With less room it has fewer props first, and then fewer layers. A scene that
    /// has no room even so is not drawn.
    func events(limit: Int, top: Int) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        guard plan.isDrawn, limit > 0, durationMs >= 100, !line.isNull else { return ([], []) }
        for detail in KaraokeScenePass.Detail.ladder {
            var pass = KaraokeScenePass(self, detail: detail)
            if let scene = staged.scene { scene.kind.draw(self, &pass) }
            for effect in staged.effects { effect.kind.drawStage(pass.begin(effect), effect.inks, &pass) }
            for effect in staged.packEffects { effect.drawPackScene(pass.begin(effect), &pass) }
            let placed = pass.placed()
            guard placed.count <= limit else { continue }
            return (placed.filter { !$0.isAccent }.compactMap { pass.event($0, top: top) }, placed.filter(\.isAccent).compactMap { pass.event($0, top: top) })
        }
        return ([], [])
    }
}

// MARK: - The scene of a line

extension KaraokeLineAnimator {
    /// The lowest one. Every text of a line with a scene is above it.
    static let sceneLayer = 0

    /// The scene of a line that is one text.
    func sceneEvents(_ layout: KaraokeLineLayout, above layer: Int, beside events: Int) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        guard drawsScene, isSung, let staged = animation.staged, !layout.pieces.isEmpty else { return ([], []) }
        let stage = KaraokeSceneStage(
            staged, pieces: layout.pieces, box: frameBox, texts: [frameBox], canvas: canvas, fontSize: fontSize, durationMs: durationMs, isVertical: isVertical, plan: place.scene
        )
        return stage.events(limit: KaraokeEventBudget.sceneRoom(staged, beside: events, limit: eventLimit), top: layer + 3)
    }
}
