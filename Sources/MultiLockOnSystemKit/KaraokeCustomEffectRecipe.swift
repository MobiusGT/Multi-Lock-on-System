import Foundation

/// A Custom Studio design contains only values. Neither the name nor any file-supplied drawing goes into ASS.
public struct KaraokeCustomEffectRecipe: Identifiable, Codable, Hashable, Sendable {
    public enum Target: String, Codable, CaseIterable, Sendable { case syllable, line }
    public enum LayerPlacement: String, Codable, CaseIterable, Sendable { case behindText, inFrontOfText }
    public enum RecipeEasing: String, Codable, CaseIterable, Sendable { case linear, easeOut, easeInOut, popReturn }
    public enum RecipeShape: String, Codable, CaseIterable, Sendable {
        case circle, diamond, star4, star5, heart, petal, spark, ring, note, snowflake
    }
    public enum EmitterMotion: String, Codable, CaseIterable, Sendable {
        case burstOut, riseDrift, fallDrift, orbit, swirlUp, waveAcross
    }

    public struct TextTransform: Codable, Hashable, Sendable {
        public var scaleXPercent, scaleYPercent, offsetX, offsetY, rotationDeg, blur, outlineDelta: Double
        public var flashHex: String?
        public var easing: RecipeEasing

        public init(
            scaleXPercent: Double = 100, scaleYPercent: Double = 100, offsetX: Double = 0, offsetY: Double = 0,
            rotationDeg: Double = 0, blur: Double = 0, outlineDelta: Double = 0, flashHex: String? = nil, easing: RecipeEasing = .linear
        ) {
            (self.scaleXPercent, self.scaleYPercent, self.offsetX, self.offsetY) = (scaleXPercent, scaleYPercent, offsetX, offsetY)
            (self.rotationDeg, self.blur, self.outlineDelta, self.flashHex, self.easing) = (rotationDeg, blur, outlineDelta, flashHex, easing)
        }

        public func clamped() -> Self {
            Self(scaleXPercent: bounded(scaleXPercent, 50...220, 100), scaleYPercent: bounded(scaleYPercent, 50...220, 100),
                 offsetX: bounded(offsetX, -120...120), offsetY: bounded(offsetY, -120...120), rotationDeg: bounded(rotationDeg, -180...180),
                 blur: bounded(blur, 0...10), outlineDelta: bounded(outlineDelta, -2...8), flashHex: flashHex.flatMap(hex), easing: easing)
        }
    }

    public struct ParticleEmitter: Identifiable, Codable, Hashable, Sendable {
        public var id: UUID
        public var shape: RecipeShape
        public var count: Int
        public var colorHex: String
        public var secondaryColorHex: String?
        public var sizePx: Double
        public var motion: EmitterMotion
        public var spreadPx: Double
        public var durationMs: Int
        public var spinDeg, blur: Double
        public var fadeOut: Bool

        public init(
            id: UUID = UUID(), shape: RecipeShape = .circle, count: Int = 4, colorHex: String = "#FFFFFF", secondaryColorHex: String? = nil,
            sizePx: Double = 16, motion: EmitterMotion = .burstOut, spreadPx: Double = 64, durationMs: Int = 500,
            spinDeg: Double = 0, blur: Double = 0, fadeOut: Bool = true
        ) {
            (self.id, self.shape, self.count, self.colorHex, self.secondaryColorHex) = (id, shape, count, colorHex, secondaryColorHex)
            (self.sizePx, self.motion, self.spreadPx, self.durationMs) = (sizePx, motion, spreadPx, durationMs)
            (self.spinDeg, self.blur, self.fadeOut) = (spinDeg, blur, fadeOut)
        }

        public func clamped(for target: Target) -> Self {
            Self(id: id, shape: shape, count: min(target == .line ? 24 : KaraokeParticleLayer.maxPerSyllable, max(1, count)),
                 colorHex: hex(colorHex) ?? "#FFFFFF", secondaryColorHex: secondaryColorHex.flatMap(hex), sizePx: bounded(sizePx, 4...64, 16),
                 motion: motion, spreadPx: bounded(spreadPx, 8...240, 64), durationMs: min(2_000, max(150, durationMs)),
                 spinDeg: bounded(spinDeg, -360...360), blur: bounded(blur, 0...10), fadeOut: fadeOut)
        }
    }

    public static let maxRecipes = 4
    public static let maxEmitters = 3
    public static let maxJSONBytes = 256 * 1_024

    public var id: UUID
    public var name: String
    public var target: Target
    public var layer: LayerPlacement
    public var textTransform: TextTransform?
    public var emitters: [ParticleEmitter]

    public init(
        id: UUID = UUID(), name: String = "Custom Effect", target: Target = .syllable, layer: LayerPlacement = .behindText,
        textTransform: TextTransform? = nil, emitters: [ParticleEmitter] = []
    ) {
        (self.id, self.name, self.target, self.layer, self.textTransform, self.emitters) = (id, name, target, layer, textTransform, emitters)
    }

    private static func bounded(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double = 0) -> Double {
        value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
    }

    private static func hex(_ value: String) -> String? {
        guard value.utf8.count == 7, value.first == "#", value.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return value.uppercased()
    }

    /// Keep duplicate imports editable independently, including files with repeated identifiers.
    private static func unique(_ id: UUID, in seen: inout Set<UUID>) -> UUID {
        var bytes = id.uuid
        while !seen.insert(UUID(uuid: bytes)).inserted { bytes.15 &+= 1 }
        return UUID(uuid: bytes)
    }

    public func clamped() -> Self {
        var copy = self
        let clean = KaraokeGATXCodec.cleaned(name.filter { !"{}\\,".contains($0) && !$0.isNewline }, 64)
        copy.name = clean.isEmpty ? "Custom Effect" : clean
        copy.textTransform = textTransform?.clamped()
        var seen = Set<UUID>()
        copy.emitters = emitters.prefix(Self.maxEmitters).map {
            var value = $0.clamped(for: target)
            value.id = Self.unique(value.id, in: &seen)
            return value
        }
        if target == .syllable {
            let counts = KaraokeEventBudget.shares(copy.emitters.map(\.count), of: KaraokeParticleLayer.maxPerSyllable)
            for i in counts.indices { copy.emitters[i].count = counts[i] }
        }
        return copy
    }

    public static func clamped(_ recipes: [Self]) -> [Self] {
        var seen = Set<UUID>()
        return recipes.prefix(maxRecipes).map {
            var value = $0.clamped()
            value.id = unique(value.id, in: &seen)
            return value
        }
    }

    /// A recipe that this version cannot read is left out, and the others stay.
    struct StoredRecipes: Decodable {
        private struct One: Decodable {
            var recipe: KaraokeCustomEffectRecipe?
            init(from decoder: Decoder) { recipe = try? KaraokeCustomEffectRecipe(from: decoder) }
        }

        var recipes: [KaraokeCustomEffectRecipe]
        init(from decoder: Decoder) throws { recipes = try [One](from: decoder).compactMap(\.recipe) }
    }

    public enum JSONError: LocalizedError, Sendable {
        case tooLarge, invalid
        public var errorDescription: String? {
            switch self {
            case .tooLarge: "Choose a recipe of 256 KB or less."
            case .invalid: "This JSON isn’t a Custom Effect Recipe. Copy a recipe from Custom Studio to see the format."
            }
        }
    }

    public func encodeJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(clamped())
        guard data.count <= Self.maxJSONBytes else { throw JSONError.tooLarge }
        return data
    }

    public static func readJSON(_ url: URL) throws -> (recipe: Self, changes: [String]) {
        let file = url.resolvingSymlinksInPath()
        if let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxJSONBytes { throw JSONError.tooLarge }
        return try decodeJSON(SafeFiles.read(file, limit: maxJSONBytes))
    }

    public static func decodeJSON(_ data: Data) throws -> (recipe: Self, changes: [String]) {
        guard data.count <= maxJSONBytes else { throw JSONError.tooLarge }
        guard let source = try? JSONDecoder().decode(Self.self, from: data) else { throw JSONError.invalid }
        let safe = source.clamped()
        var changes = [String]()
        if source.name != safe.name { changes.append("Cleaned up the recipe name.") }
        if source.textTransform != safe.textTransform { changes.append("Adjusted the text transform or flash color.") }
        if source.emitters.count > maxEmitters { changes.append("Kept the first three emitters.") }
        for (index, emitter) in safe.emitters.enumerated() where emitter != source.emitters[index] {
            changes.append("Adjusted emitter \(index + 1) to the supported settings.")
        }
        return (safe, changes)
    }

    /// Original CC0 designs. IDs are stable across launches and never seed the drawing.
    public static let starterTemplates: [Self] = {
        func id(_ byte: UInt8) -> UUID { UUID(uuid: (0, 0, 0, 0, 0, 0, 64, 0, 128, 0, 0, 0, 0, 0, 0, byte)) }
        return [
            Self(id: id(1), name: "Starburst Pop", textTransform: .init(scaleXPercent: 123, scaleYPercent: 128, flashHex: "#FFF5BC", easing: .popReturn),
                 emitters: [.init(id: id(5), shape: .star5, count: 5, colorHex: "#FFCF51", secondaryColorHex: "#FF7865", spinDeg: 125),
                            .init(id: id(6), shape: .star4, count: 4, sizePx: 9, spreadPx: 88, durationMs: 360)]),
            Self(id: id(2), name: "Floating Petals", target: .line,
                 emitters: [.init(id: id(7), shape: .petal, count: 16, colorHex: "#FFB2D6", secondaryColorHex: "#FFE9F6", sizePx: 20,
                                  motion: .fallDrift, spreadPx: 112, durationMs: 1_600, spinDeg: 190)]),
            Self(id: id(3), name: "Neon Pulse Ring", textTransform: .init(outlineDelta: 2, flashHex: "#6BFFFF", easing: .easeInOut),
                 emitters: [.init(id: id(8), shape: .ring, count: 1, colorHex: "#53F3FF", secondaryColorHex: "#AC63FF", sizePx: 56,
                                  motion: .orbit, spreadPx: 12, durationMs: 440, blur: 1)]),
            Self(id: id(4), name: "Rising Embers", target: .line,
                 emitters: [.init(id: id(9), shape: .spark, count: 20, colorHex: "#FF7A38", secondaryColorHex: "#FFE581", sizePx: 12,
                                  motion: .riseDrift, spreadPx: 104, durationMs: 1_200, spinDeg: 28, blur: 0.6)])
        ]
    }()
}

// MARK: - Text

extension KaraokeLineAnimator {
    /// Both the single-event line and split cells use the same clock. Apply the line transform once per text,
    /// after the built-in effects, so a syllable beat cannot replace it.
    func addCustomTransforms(to motion: inout Motion, piece: KaraokeLineLayout.Piece?) {
        for recipe in animation.customRecipes {
            guard let t = recipe.textTransform else { continue }
            let start: Int, end: Int
            switch recipe.target {
            case .line: (start, end) = (0, durationCs)
            case .syllable:
                guard let piece else { continue }
                (start, end) = (piece.startCs, piece.endCs)
            }
            guard end > start else { continue }
            let peak = start + max(1, (end - start) / (t.easing == .popReturn ? 3 : 2))
            let strength: KaraokeTrack
            if peak == end {
                strength = KaraokeTrack([(start * 10 - 10, 0), (start * 10, 1), (end * 10, 0)])
            } else {
                let rise: Double = switch t.easing {
                case .linear: 1
                case .easeOut: 0.5
                case .easeInOut: 2
                case .popReturn: 0.35
                }
                strength = KaraokeTrack(points: [.init(ms: start * 10, value: 0), .init(ms: peak * 10, value: 1, accel: rise),
                                                 .init(ms: end * 10, value: 0, accel: t.easing == .linear ? 1 : 0.5)])
            }
            func add(_ track: inout KaraokeTrack, _ delta: Double) {
                if delta != 0 { track = track.merged(with: strength) { $0 + delta * $1 } }
            }
            if t.scaleXPercent != 100 { motion.wide = motion.wide.merged(with: strength) { $0 * (1 + (t.scaleXPercent / 100 - 1) * $1) } }
            if t.scaleYPercent != 100 { motion.tall = motion.tall.merged(with: strength) { $0 * (1 + (t.scaleYPercent / 100 - 1) * $1) } }
            add(&motion.angle, t.rotationDeg)
            add(&motion.blur, t.blur * unit)
            add(&motion.outline, t.outlineDelta * unit)
            if t.offsetX != 0 || t.offsetY != 0 {
                add(&motion.slide, (isVertical ? t.offsetY : t.offsetX) * unit)
                add(&motion.hop, (isVertical ? t.offsetX : -t.offsetY) * unit)
                if piece == nil { motion.cuts.append(peak * 10) }
            }
            if let color = t.flashHex.flatMap(ASSExporter.assColorCode(fromHex:)) {
                motion.tintColor = color
                motion.tint = motion.tint.merged(with: strength, max)
            }
        }
    }
}

// MARK: - Original CC0 paths in a 20 × 20 box

extension KaraokeCustomEffectRecipe.RecipeShape {
    var drawing: String {
        switch self {
        case .circle: "m 10 0 b 23 0 23 20 10 20 b -3 20 -3 0 10 0"
        case .diamond: "m 10 0 l 18 10 10 20 2 10"
        case .star4: "m 10 0 b 11 8 12 9 20 10 b 12 11 11 12 10 20 b 9 12 8 11 0 10 b 8 9 9 8 10 0"
        case .star5: "m 10 0 l 13 7 20 7 14 12 16 19 10 15 4 19 6 12 0 7 7 7"
        case .heart: "m 10 20 b 8 17 0 12 0 6 b 0 -1 8 -2 10 5 b 12 -2 20 -1 20 6 b 20 12 12 17 10 20"
        case .petal: "m 3 20 b 0 9 4 1 17 0 b 20 10 14 18 3 20"
        case .spark: "m 10 0 l 13 14 10 20 7 14"
        case .ring: "m 10 0 b 23 0 23 20 10 20 b -3 20 -3 0 10 0 m 10 3 b 1 3 1 17 10 17 b 19 17 19 3 10 3"
        case .note: "m 9 0 l 18 3 18 8 12 5 12 15 b 12 21 1 22 1 17 b 1 14 5 12 9 13"
        case .snowflake: "m 9 0 l 11 0 11 8 18 4 19 6 12 10 19 14 18 16 11 12 11 20 9 20 9 12 2 16 1 14 8 10 1 6 2 4 9 8"
        }
    }
}

// MARK: - Particles

extension KaraokeLineAnimator {
    private struct Source {
        let emitter: KaraokeCustomEffectRecipe.ParticleEmitter
        let seed: UInt64
        let layer: Int
    }

    /// One event per particle. Reserve room for the original particle slot, then share the remaining
    /// shapes across syllables and the line, and within each of those across emitters.
    func recipeParticles(_ pieces: [KaraokeLineLayout.Piece], look: Look, limit: Int) -> [KaraokeAnimatedEvent] {
        guard limit > 0, durationCs > 0 else { return [] }
        var line = [Source](), syllable = [Source]()
        for (index, recipe) in animation.customRecipes.enumerated() {
            for (slot, emitter) in recipe.emitters.enumerated() {
                let key = KaraokeDice.seed("\(index)/\(slot)/\(recipe.name)")
                // Only deliberately crossing accents may cover the letters. Loose bits always stay behind.
                let crosses = emitter.motion == .orbit || emitter.motion == .waveAcross
                let front = crosses && recipe.layer == .inFrontOfText
                let source = Source(emitter: emitter, seed: seed ^ key, layer: front ? look.layer + 2 : KaraokeLayerOrder.particles)
                if recipe.target == .syllable { syllable.append(source) }
                else if drawsFrame { line.append(source) }
            }
        }
        let sung = pieces.enumerated().filter { $0.element.endCs > $0.element.startCs }
        let cap = KaraokeParticleLayer.maxPerSyllable
        let counts = syllable.map(\.emitter.count)
        var legacy = 0, cost = 0
        if let layer = animation.particles {
            cost = layer.path.eventsEach * (layer.icon?.layers.count ?? 1)
            legacy = max(1, KaraokeEventBudget.shares([cap] + counts, of: cap)[0])
        }
        let perBeat = min(cap - legacy, counts.reduce(0, +))
        let lineCounts = line.map(\.emitter.count)
        let wanted = [legacy * cost * sung.count, lineCounts.reduce(0, +), perBeat * sung.count]
        let room = KaraokeEventBudget.shares(wanted, of: limit)
        var events = particleEvents(pieces, look: look, limit: room[0])
        let extra = room[0] - events.count
        let rest = KaraokeEventBudget.shares(Array(wanted.dropFirst()), of: room[1] + room[2] + extra)
        func emit(_ sources: [Source], counts: [Int], allowance: Int, center: CGPoint, start: Int, index: Int) {
            guard allowance > 0 else { return }
            // Rotate the first recipient of an indivisible slot, keeping the random streams independent.
            let order = counts.indices.map { ($0 + index) % counts.count }
            let shares = KaraokeEventBudget.shares(order.map { counts[$0] }, of: allowance)
            for (slot, count) in zip(order, shares) {
                for number in 0..<count {
                    events.append(recipeParticle(sources[slot], at: center, start: start, syllable: index, particle: number, count: count))
                }
            }
        }
        if rest[0] > 0 {
            let frame = wholeBox ?? box
            emit(line, counts: lineCounts, allowance: rest[0], center: CGPoint(x: frame.midX, y: frame.midY), start: 0, index: 0)
        }
        if rest[1] > 0 {
            let shares = KaraokeEventBudget.shares(Array(repeating: perBeat, count: sung.count), of: rest[1])
            for ((index, piece), share) in zip(sung, shares) {
                emit(syllable, counts: counts, allowance: share, center: piece.center, start: piece.startCs, index: index)
            }
        }
        return events
    }

    private func recipeParticle(_ source: Source, at center: CGPoint, start: Int, syllable: Int, particle: Int, count: Int) -> KaraokeAnimatedEvent {
        let e = source.emitter
        var dice = KaraokeDice(seed: source.seed, syllable: syllable, particle: particle)
        let end = min(durationCs, start + (e.durationMs + 5) / 10), life = (end - start) * 10
        let spread = e.spreadPx * unit, size = Self.pixels(e.sizePx * unit * 5)
        let angle = 2 * Double.pi * (Double(particle) + dice.between(-0.25, 0.25)) / Double(count)
        let distance = spread * dice.between(0.65, 1)
        func point(_ x: Double, _ y: Double) -> String { "\(Self.pixels(center.x + x)),\(Self.pixels(center.y + y))" }
        var from = point(0, 0), to = from, turn = e.spinDeg, origin = ""
        switch e.motion {
        case .burstOut:
            to = point(cos(angle) * distance, sin(angle) * distance)
        case .riseDrift, .fallDrift:
            let x = dice.between(-spread, spread), dy = e.motion == .riseDrift ? -distance : distance
            from = point(x, -dy / 2)
            to = point(x + dice.between(-0.3, 0.3) * spread, dy / 2)
        case .orbit:
            origin = "\\org(\(from))"
            from = point(cos(angle) * distance, sin(angle) * distance)
            to = from
            turn += turn < 0 ? -360 : 360
        case .swirlUp:
            origin = "\\org(\(point(0, -distance / 2)))"
            from = point(cos(angle) * distance / 3, 0)
            to = point(0, -distance / 2)
            turn += turn < 0 ? -360 : 360
        case .waveAcross:
            let y = sin(angle) * spread / 3, x = spread * cos(angle) / 3
            from = point(x - spread, y)
            to = point(x + spread, -y)
        }
        let place = from == to ? "\\pos(\(from))" : "\\move(\(from),\(to))"
        let color = ASSExporter.assColorCode(fromHex: e.colorHex) ?? "&HFFFFFF&"
        let change = e.secondaryColorHex.flatMap(ASSExporter.assColorCode(fromHex:)).map { "\\1c\($0)" } ?? ""
        let fade = e.fadeOut ? "\\fad(0,\(life))" : ""
        let tags = "\\an5\(place)\(origin)\\bord0\\shad0\(Self.blurTag(e.blur * unit))\\1c\(color)\\fscx\(size)\\fscy\(size)"
            + "\\frz0\\t(0,\(life),\\frz\(Self.pixels(turn))\(change))\(fade)\\p1"
        return KaraokeAnimatedEvent(startCs: start, endCs: end, layer: source.layer, text: "{\(tags)}\(e.shape.drawing){\\p0}")
    }
}
