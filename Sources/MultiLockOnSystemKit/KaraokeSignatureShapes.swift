import CoreGraphics
import Foundation

// MARK: - 19n Dust, mist, light and frames

extension KaraokeSignatureOption {
    /// The shape and the two colors of a kind of mist, as `#RRGGBB`.
    var mist: (shape: KaraokeParticleShape, hexes: (String, String))? {
        switch self {
        case .vapor: (.bokeh, ("#F2F5F8", "#C9D3DE"))
        case .sakura: (.sakuraPetal, ("#FFC2DA", "#FF9CC2"))
        case .frost: (.snowflake, ("#E6F8FF", "#9ADCFF"))
        case .ember: (.ember, ("#FFB05A", "#FF5E3A"))
        case .starlight: (.sparkle, ("#FFF3B8", "#FFD75E"))
        case .water: (.raindrop, ("#A8E0FF", "#4FB4F0"))
        default: nil
        }
    }

    /// The two colors of a kind of drive. Nil for the ones of the line.
    public var driveHexes: (String, String)? {
        switch self {
        case .solarDrive: ("#3CF5A0", "#C8FFE4")
        case .crimsonDrive: ("#FF4A2E", "#FFB48C")
        case .transAura: ("#FFC93C", "#FFF2BE")
        default: nil
        }
    }
}

extension KaraokeLineAnimator {
    /// A drawing on a straight way. Times are milliseconds of the line.
    private struct Spark {
        var window: Range<Int>
        var from: CGPoint
        var to: CGPoint
        var isAbove = true
        /// 21i: a loose bit, below the text. False for the parts of a frame.
        var isLoose = true
        var tags: String
        var drawing: String
    }

    /// The shapes of all signature effects, below the text and above it. Ruby has none.
    func signatureShapes(
        _ pieces: [KaraokeLineLayout.Piece], rows: [CGRect], look: Look, limit: Int
    ) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        let effects = animation.signatures.filter { $0.kind.hasShapes && !$0.kind.hasIconicArt }
        let iconic = animation.signatures.filter(\.kind.hasIconicArt)
        let limit = min(limit, particleLimit)
        guard !effects.isEmpty || !iconic.isEmpty, let colors = look.colors, limit > 0 else { return ([], []) }
        // The frame is for all of the line, so it comes first.
        let frame = drawsFrame ? animation[signature: .emblemBannerFrame].map { banner($0, pieces, colors, limit: limit) } ?? [] : []
        let sung = pieces.filter { $0.endCs > $0.startCs }
        let sparks = effects.isEmpty ? [] : sung.enumerated().map { number, piece -> [Spark] in
            let own = reacting(to: piece).animation
            return KaraokeEventBudget.fairly(effects.map { self.sparks(own[signature: $0.kind] ?? $0, of: piece, number: number, colors) })
        }
        var below: [KaraokeAnimatedEvent] = [], above: [KaraokeAnimatedEvent] = []
        // 20b: the scenes that are drawn after them keep their half when there is not enough for both.
        let room = max(0, limit - frame.count)
        for spark in frame + Self.fitting(sparks, limit: iconic.isEmpty || !detail.isThin ? room : room / 2) {
            let start = max(0, spark.window.lowerBound) / 10, end = min(durationMs, spark.window.upperBound) / 10
            // What is left of it would only flash up.
            guard end - start >= 6 else { continue }
            func point(_ point: CGPoint) -> String { "\(Self.pixels(point.x)),\(Self.pixels(point.y))" }
            let place = spark.from == spark.to ? "\\pos(\(point(spark.from)))" : "\\move(\(point(spark.from)),\(point(spark.to)))"
            let event = KaraokeAnimatedEvent(startCs: start, endCs: end, layer: spark.isLoose ? KaraokeLayerOrder.particles : look.layer + (spark.isAbove ? 2 : 0), text: "{\\an5\(place)\\shad0\(spark.tags)\\p1}\(spark.drawing){\\p0}")
            if spark.isAbove, !spark.isLoose { above.append(event) } else { below.append(event) }
        }
        for event in iconicShapes(iconic, sung, look: look, limit: limit - below.count - above.count) {
            if event.layer < look.layer + 2 { below.append(event) } else { above.append(event) }
        }
        return (below, above)
    }

    private func sparks(
        _ effect: KaraokeSignatureFX, of piece: KaraokeLineLayout.Piece, number: Int, _ colors: (sung: String, next: String, outline: String, flash: String, flashOutline: String)
    ) -> [Spark] {
        let px = unit, start = piece.startCs * 10, length = (piece.endCs - piece.startCs) * 10, center = piece.center
        func code(_ hex: String) -> String { ASSExporter.assColorCode(fromHex: hex) ?? "&HFFFFFF&" }
        /// In pixels of a 720p video. A drawing has a box of 20 by 20.
        func size(_ wide: Double) -> String { "\\fscx\(Self.pixels(5 * wide * px))\\fscy\(Self.pixels(5 * wide * px))" }
        /// 19q: the drawing that a shape gets, with its place among those of this syllable. Nil draws the one of the effect.
        func dealt(_ deck: KaraokeSilhouetteDeck?, _ place: Int) -> KaraokeEffectVariationEngine.Draw? { deck.flatMap { variety?.draw($0, syllable: number, particle: place) } }
        /// Along the direction of reading, and away from the line.
        func beside(_ along: Double, _ away: Double) -> CGPoint { isVertical ? CGPoint(x: center.x + away, y: center.y + along) : CGPoint(x: center.x + along, y: center.y - away) }
        func each(_ count: Int, _ make: (Int, inout KaraokeDice) -> [Spark]) -> [Spark] {
            (0..<max(0, count)).flatMap { place -> [Spark] in
                var dice = KaraokeDice(seed: seed, syllable: number, particle: 5_000 + 100 * (KaraokeSignatureFXKind.allCases.firstIndex(of: effect.kind) ?? 0) + place)
                return make(place, &dice)
            }
        }
        switch effect.kind {
        case .windSweptStardust:
            let wind = effect.value(.wind) * px, color = effect.color() ?? colors.flashOutline
            // Two ways for each, up and down like a wave.
            return each(max(1, Int((effect.value(.density) / 100 * 6).rounded()))) { place, dice in
                let from = start + Int(dice.roll() * Double(max(length, 200)) / 20) * 10, life = Int(dice.between(28, 42)) * 10, isSoft = place.isMultiple(of: 3), wide = isSoft ? dice.between(10, 18) : dice.between(6, 12)
                let first = CGPoint(x: center.x + dice.between(-0.4, 0.7) * max(piece.length, fontSize), y: center.y + dice.between(-0.9, 0.7) * fontSize), wave = dice.between(6, 14) * px * (place.isMultiple(of: 2) ? 1 : -1)
                let second = CGPoint(x: first.x - 0.9 * wind, y: first.y - wave), last = CGPoint(x: first.x - 2 * wind, y: first.y + 0.6 * wave)
                let paint = isSoft ? "\\1c\(color)\(Self.blurTag(3 * px))" : "\\1c\(place.isMultiple(of: 2) ? "&HFFFFFF&" : color)\(Self.blurTag(0.6 * px))", drawing = Self.fromCorner((isSoft ? KaraokeParticleShape.bokeh : .sparkle).drawing)
                return [
                    Spark(window: from..<(from + life), from: first, to: second, tags: "\\bord0\(paint)\\1a&HFF&\(size(0.5 * wide))\\t(\\1a&H\(isSoft ? "70" : "10")&\(size(wide)))", drawing: drawing),
                    Spark(window: (from + life)..<(from + 2 * life), from: second, to: last, tags: "\\bord0\(paint)\\1a&H\(isSoft ? "70" : "10")&\(size(wide))\\t(\\1a&HFF&\(size(0.4 * wide)))", drawing: drawing),
                ]
            }
        case .syllableToMist:
            guard let option = effect.option, let mist = option.mist else { return [] }
            // Heavy things fall, and light ones rise.
            let falls = option == .sakura || option == .frost || option == .water, begins = start + length * 4 / 100 * 10
            return each(max(2, Int((effect.value(.density) / 100 * 12).rounded()))) { place, dice in
                let draw = dealt(KaraokeSilhouetteDeck(mist.shape), place), factor = draw?.factor ?? 1
                let from = begins + Int(dice.between(0, 18)) * 10, life = Int(dice.between(45, 85) / (draw?.speed ?? 1)) * 10, wide = (option == .vapor ? dice.between(18, 30) : dice.between(7, 14)) * factor
                let first = beside(dice.between(-0.5, 0.5) * piece.length, dice.between(-0.3, 0.3) * fontSize)
                let drift = effect.isOn ? -dice.between(28, 60) * px : dice.between(-18, 18) * px, high = dice.between(18, 46) * px * (effect.isOn ? 0.5 : 1)
                let last = CGPoint(x: first.x + drift, y: first.y + (falls ? high : -high))
                let color = code(place.isMultiple(of: 2) ? mist.hexes.0 : mist.hexes.1), turn = (draw?.turn ?? "") + (option == .vapor || option == .water ? "" : "\\t(\\frz\(Self.pixels(dice.between(-220, 220))))")
                let alpha = option == .vapor ? "90" : "20", grows = option == .vapor ? 1.7 : 0.6
                return [Spark(
                    window: from..<(from + life), from: first, to: last,
                    tags: "\\bord0\\1c\(color)\\1a&H\(alpha)&\(Self.blurTag((option == .vapor ? 6 : 0.7) * px))\(size(wide))\(turn)\\t(\(life / 30 * 10),\(life),\\1a&HFF&\(size(grows * wide)))", drawing: draw?.drawing ?? Self.fromCorner(mist.shape.drawing)
                )]
            }
        case .driveParticleSurge:
            let hexes = effect.option?.driveHexes, high = effect.value(.height) * px
            let hues = hexes.map { (code($0.0), code($0.1)) } ?? (effect.color() ?? colors.flashOutline, "&HFFFFFF&")
            return each(12) { place, dice in
                // 19q: puffs of light, and a glint in the lighter color between them.
                let draw = dealt(place % 3 == 0 ? .glints : .puffs, place), factor = draw?.factor ?? 1
                let isUp = place.isMultiple(of: 2), from = start + Int(dice.roll() * Double(max(length - 100, 100)) / 10) * 10, life = Int(dice.between(40, 70) / (draw?.speed ?? 1)) * 10, wide = dice.between(9, 22) * factor
                let along = dice.between(-0.55, 0.55) * max(piece.length, 0.8 * fontSize), first = beside(along, (isUp ? 0.1 : -0.1) * fontSize), last = beside(along * dice.between(0.9, 1.25), (isUp ? 1 : -1) * high * dice.between(0.65, 1.1))
                let color = place % 3 == 0 ? hues.1 : hues.0
                return [Spark(
                    window: from..<(from + life), from: first, to: last,
                    tags: "\\1c\(color)\\3c\(hues.0)\\bord\(Self.pixels(1.5 * px))\\1a&H50&\\3a&HA0&\(Self.blurTag(3.5 * px))\(size(wide))\(draw?.turn ?? "")\\t(\(life / 20 * 10),\(life),\\1a&HFF&\\3a&HFF&)\\t(\(size(0.45 * wide)))",
                    drawing: draw?.drawing ?? Self.fromCorner(KaraokeParticleShape.bokeh.drawing)
                )]
            }
        case .dropInCollisionExplode:
            let count = Int(effect.value(.sparks)), color = effect.color() ?? colors.flashOutline
            return each(count) { place, dice in
                let draw = dealt(.blasts, place)
                let angle = 2 * .pi * (Double(place) + dice.between(-0.3, 0.3)) / Double(max(1, count)), far = dice.between(36, 66) * px * (draw?.spread ?? 1), wide = dice.between(8, 15) * (draw?.factor ?? 1)
                let life = Int(dice.between(26, 40) / (draw?.speed ?? 1)) * 10
                return [Spark(
                    window: start..<(start + life), from: center, to: CGPoint(x: center.x + cos(angle) * far, y: center.y + sin(angle) * far),
                    tags: "\\bord0\\1c\(place.isMultiple(of: 2) ? "&HFFFFFF&" : color)\(Self.blurTag(0.8 * px))\(size(wide))\(draw?.turn ?? "")\\t(0.7,\\1a&HFF&\(size(0.3 * wide)))", drawing: draw?.drawing ?? Self.fromCorner(KaraokeParticleShape.sparkle.drawing)
                )]
            }
        default: return []
        }
    }

    /// Bars above and below the line, a crest at one end, and beads that come one after the other.
    private func banner(
        _ effect: KaraokeSignatureFX, _ pieces: [KaraokeLineLayout.Piece], _ colors: (sung: String, next: String, outline: String, flash: String, flashOutline: String), limit: Int
    ) -> [Spark] {
        guard let first = pieces.first, let last = pieces.last, limit >= 3 else { return [] }
        let px = unit, frame = frameBox.insetBy(dx: isVertical ? -8 * px : -14 * px, dy: isVertical ? -14 * px : -8 * px), color = effect.color() ?? colors.flashOutline
        let long = isVertical ? frame.height : frame.width, thick = effect.value(.width) * px, opens = min(420, durationMs / 30 * 10), closes = min(260, durationMs / 40 * 10)
        /// Along the direction of reading from the middle of the frame, and away from the line.
        func beside(_ along: Double, _ away: Double) -> CGPoint { isVertical ? CGPoint(x: frame.midX + away, y: frame.midY + along) : CGPoint(x: frame.midX + along, y: frame.midY - away) }
        let half = (isVertical ? frame.width : frame.height) / 2, square = "m 0 0 l 100 0 l 100 100 l 0 100"
        var parts: [Spark] = [1.0, -1].map { side in
            let point = beside(0, side * half)
            func size(_ part: Double) -> String { "\\fscx\(Self.pixels(isVertical ? thick : part * long))\\fscy\(Self.pixels(isVertical ? part * long : thick))" }
            return Spark(
                window: 0..<durationMs, from: point, to: point, isAbove: false, isLoose: false,
                tags: "\\fad(80,\(closes))\\1c\(color)\\3c\(color)\\bord\(Self.pixels(0.6 * px))\\3a&H80&\(Self.blurTag(0.8 * px))\(size(0))\\t(0,\(opens),0.5,\(size(1)))", drawing: square
            )
        }
        // The crest sits on the frame and does not hide a letter.
        let side: Double = effect.option == .right ? 1 : -1, large = 1.15 * fontSize, inks = (effect.icon ?? .banner).inks(limit: max(1, min(CompositeVectorIcon.maxLayers, limit - 2)))
        let point = beside(side * (long / 2 + 0.55 * large), 0), scale = 100 * large / Double(CompositeVectorIcon.side)
        func size(_ part: Double) -> String { "\\fscx\(Self.pixels(scale * part))\\fscy\(Self.pixels(scale * part))" }
        parts += inks.map { ink in
            Spark(
                window: 0..<durationMs, from: point, to: point, isLoose: false,
                tags: "\\fad(80,\(closes))\\bord0\\1c\(ink.color ?? color)\(ink.opacity < 1 ? "\\1a\(ink.alpha())" : "")\(size(0.1))\\t(0,\(opens * 6 / 100 * 10),\(size(1.15)))\\t(\(opens * 6 / 100 * 10),\(opens),\(size(1)))", drawing: ink.drawing
            )
        }
        guard effect.isOn else { return parts }
        // As the line is sung, so they are all there at its end.
        let count = min(24, max(0, limit - parts.count), max(4, Int(long / (26 * px)))), from = first.startCs * 10, until = max(from, last.endCs * 10), step = Double(until - from) / Double(max(1, count))
        guard count > 0 else { return parts }
        parts += (0..<count).map { bead in
            let point = beside(long * ((Double(bead) + 0.5) / Double(count) - 0.5), -half - 6 * px - thick), start = min(durationMs - 60, from + Int(step * Double(bead) / 10) * 10)
            func size(_ part: Double) -> String { "\\fscx\(Self.pixels(24 * px * part))\\fscy\(Self.pixels(24 * px * part))" }
            return Spark(
                window: max(0, start)..<durationMs, from: point, to: point, isAbove: false, isLoose: false,
                tags: "\\fad(0,\(closes))\\bord0\\1c\(bead.isMultiple(of: 3) ? colors.sung : color)\(Self.blurTag(0.4 * px))\(size(0))\\t(0,90,\(size(1.5)))\\t(90,180,\(size(1)))", drawing: Self.fromCorner(KaraokeParticleShape.bokeh.drawing)
            )
        }
        return parts
    }
}

extension KaraokeSignatureFXKind {
    /// Whether it draws shapes with `\p1`.
    public var hasShapes: Bool { hasIconicArt || self == .windSweptStardust || self == .syllableToMist || self == .driveParticleSurge || self == .dropInCollisionExplode || self == .emblemBannerFrame }
}

extension CompositeVectorIcon {
    /// The crest of a frame that has none of its own.
    public static var banner: Self { guildCrest }
}
