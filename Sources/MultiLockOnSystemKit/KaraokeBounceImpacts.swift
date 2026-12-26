import CoreGraphics
import Foundation

// MARK: - 19r What a landing of the guide sets off

/// The groups of the 25 impacts, as a picker shows them.
public enum KaraokeBounceImpactFamily: String, CaseIterable, Sendable {
    case explosions, nature, cute, fantasy

    public var title: String {
        switch self {
        case .explosions: "Explosions & Action"
        case .nature: "Flowers & Nature"
        case .cute: "Cute, Romance & Idol"
        case .fantasy: "Fantasy & Ink"
        }
    }

    public var impacts: [KaraokeBounceImpactKind] { KaraokeBounceImpactKind.activeCases.filter { $0.family == self } }
}

/// Shapes that jump out of the point where the guide touches a syllable. Their drawings come from `KaraokeSilhouetteDeck`, so two
/// landings in a row never look the same.
public enum KaraokeBounceImpactKind: String, CaseIterable, Codable, Sendable {
    case none
    // Explosions & Action
    case miniFireball, shockwaveRing, starburstSparks, lightningCrack, mangaCrossGlint, flamePuffEmbers, driveParticlePuff, smokePoof
    // Flowers & Nature
    case blossomBloom, sakuraScatter, waterSplash, rippleRings, frostShatter, fallingFeathers, leafGust
    // Cute, Romance & Idol
    case heartPop, glitterSpray, confettiCannon, noteBurst, bubblePop, pawStamp
    // Fantasy & Ink
    case arcaneSigil, crystalShardBurst, spiritWisp, sumiInkSplatter

    public static let activeCases: [Self] = allCases.filter { $0 != .none }

    /// Nil for none.
    public var family: KaraokeBounceImpactFamily? {
        switch self {
        case .none: nil
        case .miniFireball, .shockwaveRing, .starburstSparks, .lightningCrack, .mangaCrossGlint, .flamePuffEmbers, .driveParticlePuff, .smokePoof: .explosions
        case .blossomBloom, .sakuraScatter, .waterSplash, .rippleRings, .frostShatter, .fallingFeathers, .leafGust: .nature
        case .heartPop, .glitterSpray, .confettiCannon, .noteBurst, .bubblePop, .pawStamp: .cute
        case .arcaneSigil, .crystalShardBurst, .spiritWisp, .sumiInkSplatter: .fantasy
        }
    }

    public var title: String {
        switch self {
        case .none: "None"
        case .miniFireball: "Mini Fireball Explosion"
        case .shockwaveRing: "Expanding Shockwave Ring"
        case .starburstSparks: "Starburst Spark Shower"
        case .lightningCrack: "Lightning Crack"
        case .mangaCrossGlint: "Manga Cross-Glint Flash"
        case .flamePuffEmbers: "Flame Puff & Embers"
        case .driveParticlePuff: "Drive Particle Puff"
        case .smokePoof: "Smoke Poof"
        case .blossomBloom: "Blossom Bloom"
        case .sakuraScatter: "Sakura Petal Scatter"
        case .waterSplash: "Water Splash & Droplets"
        case .rippleRings: "Concentric Ripple Rings"
        case .frostShatter: "Frost & Snowflake Shatter"
        case .fallingFeathers: "Falling Feathers"
        case .leafGust: "Leaf Gust"
        case .heartPop: "Heart Pop & Float"
        case .glitterSpray: "Glitter Stardust Spray"
        case .confettiCannon: "Confetti Cannon"
        case .noteBurst: "Musical Note Burst"
        case .bubblePop: "Bubble Pop"
        case .pawStamp: "Cat Paw Stamp"
        case .arcaneSigil: "Arcane Sigil Flash"
        case .crystalShardBurst: "Crystal Shard Burst"
        case .spiritWisp: "Spirit Wisp Puff"
        case .sumiInkSplatter: "Sumi-e Ink Splatter"
        }
    }

    public var help: String {
        switch self {
        case .none: "The guide lands without setting anything off"
        case .miniFireball: "A small ball of fire bursts under the guide and throws out tongues of flame"
        case .shockwaveRing: "A ring of pressure spreads out from the landing"
        case .starburstSparks: "Stars and sparks shower up from the landing"
        case .lightningCrack: "Bolts crack out to all sides and flicker once"
        case .mangaCrossGlint: "Two thin cuts of light cross in a flash, as on a manga page"
        case .flamePuffEmbers: "Flames puff up and embers drift away above them"
        case .driveParticlePuff: "A soft cloud of light with particles that rise out of it"
        case .smokePoof: "Clouds of smoke roll away to both sides"
        case .blossomBloom: "A blossom opens where the guide lands and loses a few petals"
        case .sakuraScatter: "Cherry petals jump up and turn as they sink"
        case .waterSplash: "A crown of water with drops that fly up and fall back"
        case .rippleRings: "Three flat rings run out one after the other, as on a pond"
        case .frostShatter: "A snowflake flashes and breaks into splinters of ice"
        case .fallingFeathers: "Feathers sway down slowly from the landing"
        case .leafGust: "A gust carries leaves away to one side"
        case .heartPop: "A heart pops up and floats away with smaller ones"
        case .glitterSpray: "A fine spray of glitter that twinkles as it goes out"
        case .confettiCannon: "Paper in many colors shoots up and tumbles down"
        case .noteBurst: "Notes hop up from the syllable and sway"
        case .bubblePop: "Bubbles rise, and one of them pops"
        case .pawStamp: "A paw stamps the syllable, with a little dust"
        case .arcaneSigil: "A circle of signs flashes, and a second one turns against it"
        case .crystalShardBurst: "Splinters of crystal shoot out around a glint"
        case .spiritWisp: "Pale wisps rise and lose their shape"
        case .sumiInkSplatter: "A blot of ink bursts open and throws drops"
        }
    }

    /// With **Custom Accent** and no color of its own.
    public var usualColorHex: String {
        switch self {
        case .none: ""
        case .miniFireball: "#FF7A2E"
        case .shockwaveRing: "#BFE9FF"
        case .starburstSparks: "#FFD75E"
        case .lightningCrack: "#8CD8FF"
        case .mangaCrossGlint: "#FFFFFF"
        case .flamePuffEmbers: "#FF6A3D"
        case .driveParticlePuff: "#5CFFC4"
        case .smokePoof: "#D9DDE6"
        case .blossomBloom: "#FF9CC8"
        case .sakuraScatter: "#FFC4DC"
        case .waterSplash: "#7CDDFF"
        case .rippleRings: "#A6ECFF"
        case .frostShatter: "#CFF3FF"
        case .fallingFeathers: "#F6F1FF"
        case .leafGust: "#9BD75C"
        case .heartPop: "#FF6F9F"
        case .glitterSpray: "#FFE7A3"
        case .confettiCannon: "#FF7FB2"
        case .noteBurst: "#FFD05E"
        case .bubblePop: "#A8E8FF"
        case .pawStamp: "#FFB089"
        case .arcaneSigil: "#B794FF"
        case .crystalShardBurst: "#8FF0E4"
        case .spiritWisp: "#9DFFE9"
        case .sumiInkSplatter: "#23222E"
        }
    }

    /// Where its shapes come from.
    public var decks: [KaraokeSilhouetteDeck] {
        switch self {
        case .none: []
        case .miniFireball: [.blasts, .flames]
        case .shockwaveRing: [.rings, .glints]
        case .starburstSparks: [.stars, .glints]
        case .lightningCrack: [.bolts, .glints]
        case .mangaCrossGlint: [.blades, .glints]
        case .flamePuffEmbers: [.flames, .puffs]
        case .driveParticlePuff: [.puffs, .glints]
        case .smokePoof: [.puffs]
        case .blossomBloom: [.blossoms, .petals]
        case .sakuraScatter: [.petals]
        case .waterSplash: [.splashes]
        case .rippleRings: [.rings, .splashes]
        case .frostShatter: [.snowflakes, .shards]
        case .fallingFeathers: [.feathers]
        case .leafGust: [.leaves]
        case .heartPop: [.hearts]
        case .glitterSpray: [.glints, .stars]
        case .confettiCannon: [.confetti]
        case .noteBurst: [.notes]
        case .bubblePop: [.bubbles, .splashes]
        case .pawStamp: [.paws, .puffs]
        case .arcaneSigil: [.sigils, .glints]
        case .crystalShardBurst: [.shards, .glints]
        case .spiritWisp: [.wisps, .puffs]
        case .sumiInkSplatter: [.inkBlots]
        }
    }
}

/// Which landings set it off.
public enum KaraokeBounceImpactTrigger: String, CaseIterable, Codable, Sendable {
    case everySyllable
    case heldSyllables
    /// The hits of `KaraokeSoundEnvelope`.
    case beatPeaks

    public var title: String {
        switch self {
        case .everySyllable: "Every Syllable"
        case .heldSyllables: "Held Syllables Only"
        case .beatPeaks: "Audio Beat Peaks"
        }
    }

    public var help: String {
        switch self {
        case .everySyllable: "Each landing sets it off"
        case .heldSyllables: "Only syllables that are held longer than the others of their line"
        case .beatPeaks: "Only landings on a hit in the sound of the line"
        }
    }
}

public enum KaraokeBounceImpactColorMode: String, CaseIterable, Codable, Sendable {
    /// The clearest color of the guide.
    case matchGuide
    case matchSyllable
    case customAccent
    case rainbowCycle

    public var title: String {
        switch self {
        case .matchGuide: "Match Guide"
        case .matchSyllable: "Match Active Syllable"
        case .customAccent: "Custom Accent"
        case .rainbowCycle: "Rainbow Cycle"
        }
    }
}

public enum KaraokeBounceImpactIntensity: String, CaseIterable, Codable, Sendable {
    case subtle, normal, dramatic

    public var title: String {
        switch self {
        case .subtle: "Subtle"
        case .normal: "Normal"
        case .dramatic: "Dramatic"
        }
    }

    /// Of the size and of the way.
    var force: Double {
        switch self {
        case .subtle: 0.7
        case .normal: 1
        case .dramatic: 1.4
        }
    }

    /// Of the number of shapes.
    var share: Double {
        switch self {
        case .subtle: 0.6
        case .normal: 1
        case .dramatic: 1.5
        }
    }
}

/// What the guide sets off as it lands. `.none` in everything that was saved before 19r.
public struct KaraokeBounceImpact: Codable, Equatable, Hashable, Sendable {
    public var kind: KaraokeBounceImpactKind
    public var trigger: KaraokeBounceImpactTrigger
    public var colorMode: KaraokeBounceImpactColorMode
    /// `#RRGGBB` for **Custom Accent**. Empty for the usual color of the impact.
    public var accentHex: String
    public var intensity: KaraokeBounceImpactIntensity

    public static let none = Self(.none)

    public init(
        _ kind: KaraokeBounceImpactKind, trigger: KaraokeBounceImpactTrigger = .everySyllable, colorMode: KaraokeBounceImpactColorMode = .matchGuide, accentHex: String = "",
        intensity: KaraokeBounceImpactIntensity = .normal
    ) {
        (self.kind, self.trigger, self.colorMode, self.intensity) = (kind, trigger, colorMode, intensity)
        self.accentHex = ASSExporter.assColorCode(fromHex: accentHex) == nil ? "" : accentHex
    }

    public var isActive: Bool { kind != .none }
    /// Also for a value that someone put in later.
    var safeAccentHex: String { ASSExporter.assColorCode(fromHex: accentHex) == nil ? "" : accentHex }

    private enum CodingKeys: String, CodingKey { case kind, trigger, colorMode, accentHex, intensity }

    /// An impact that this version does not know is none. Everything else has a usual value.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: RawRepresentable>(_ key: CodingKeys, _ usual: Value) -> Value where Value.RawValue == String {
            (try? c.decodeIfPresent(String.self, forKey: key)).flatMap(Value.init(rawValue:)) ?? usual
        }
        let kind = read(.kind, KaraokeBounceImpactKind.none)
        guard kind != .none else {
            self = .none
            return
        }
        self.init(
            kind, trigger: read(.trigger, .everySyllable), colorMode: read(.colorMode, .matchGuide), accentHex: (try? c.decodeIfPresent(String.self, forKey: .accentHex)) ?? "",
            intensity: read(.intensity, .normal)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(trigger, forKey: .trigger)
        try c.encode(colorMode, forKey: .colorMode)
        if !safeAccentHex.isEmpty { try c.encode(safeAccentHex, forKey: .accentHex) }
        try c.encode(intensity, forKey: .intensity)
    }
}

extension KaraokeAnimation {
    /// What its guide sets off, or nil without a guide.
    var bounceImpact: KaraokeBounceImpact? {
        guard fillEffect == .bouncingBallGuide, let impact = guideMotion?.impact, impact.isActive else { return nil }
        return impact
    }

    public var needsPitch: Bool { fillEffect == .bouncingBallGuide && guideMotion?.movement == .staircase }

    /// Staircase uses the stored pitch independently of Follow the Sound.
    public var needsSound: Bool { audioReactive != nil || bounceImpact?.trigger == .beatPeaks || needsPitch }

    /// Without an impact nothing of its settings stays, so the guide is the one of before again.
    public mutating func setBounceImpact(_ kind: KaraokeBounceImpactKind) {
        var impact = guideMotion?.impact ?? .none
        impact.kind = kind
        setGuide(\.impact, kind == .none ? .none : impact)
    }
}

// MARK: - Which landings

extension KaraokeBounceImpactTrigger {
    /// Held syllables: half a second, or half as long again as the middle one of the line.
    static func isHeld(_ lengthCs: Int, median: Int) -> Bool { lengthCs >= 50 || lengthCs >= 28 && 2 * lengthCs >= 3 * median }

    /// The hits of a line: as strong as most of the others, and loud enough to be one.
    static func peaks(_ levels: [KaraokeSoundLevel]) -> [Bool] {
        let scores = levels.map { 0.75 * $0.accent + 0.25 * $0.loudness }, usual = scores.reduce(0, +) / Double(max(1, scores.count))
        return levels.indices.map { levels[$0].accent >= 0.35 && scores[$0] >= usual - 1e-9 }
    }
}

extension KaraokeLineAnimator {
    /// The places of the landings that set the impact off, among the sung syllables.
    func struckLandings(_ sung: [KaraokeLineLayout.Piece], by trigger: KaraokeBounceImpactTrigger) -> [Int] {
        switch trigger {
        case .everySyllable: return Array(sung.indices)
        case .heldSyllables:
            let lengths = sung.map { $0.endCs - $0.startCs }, median = lengths.sorted()[lengths.count / 2]
            return sung.indices.filter { KaraokeBounceImpactTrigger.isHeld(lengths[$0], median: median) }
        case .beatPeaks:
            let peaks = KaraokeBounceImpactTrigger.peaks(sung.map { level(of: $0) })
            return sung.indices.filter { peaks[$0] }
        }
    }
}

// MARK: - Their colors

extension CompositeVectorIcon {
    /// The clearest color that it shows, so a dark cat with yellow eyes sets off yellow sparks. Nil when all of it follows the line.
    var signalColorHex: String? {
        layers.filter { $0.opacity > 0.2 }.compactMap { layer -> (hex: String, score: Double)? in
            guard let color = CharacterDialogueStyleOverride.parseColor(layer.colorHex) else { return nil }
            let parts = [color.red, color.green, color.blue].map { Double($0) }, high = parts.max() ?? 0, low = parts.min() ?? 0
            return (layer.colorHex, high - low + 0.35 * high)
        }.max { $0.score < $1.score }?.hex
    }
}

/// The colors of one landing, as codes of `.ass`.
struct KaraokeImpactPaint {
    var main: String
    /// Nearly white, for the hottest part.
    var light: String
    /// For shapes that have more than one color.
    var others: [String]

    static let rainbow = ["#FF6B6B", "#FFB04D", "#FFE45E", "#6CF29A", "#5ED7FF", "#A58BFF", "#FF7FD1"]

    init(_ impact: KaraokeBounceImpact, landing: Int, guide: CompositeVectorIcon?, sungColor: String) {
        func code(_ hex: String) -> String { ASSExporter.assColorCode(fromHex: hex) ?? sungColor }
        let hues = Self.rainbow.map(code)
        switch impact.colorMode {
        case .matchGuide: main = guide?.signalColorHex.map(code) ?? sungColor
        case .matchSyllable: main = sungColor
        case .customAccent: main = code(impact.safeAccentHex.isEmpty ? impact.kind.usualColorHex : impact.safeAccentHex)
        case .rainbowCycle: main = hues[landing % hues.count]
        }
        light = KaraokeLineAnimator.mix(main, "&HFFFFFF&", 0.7)
        // Confetti always comes in many colors, and the chosen one is the most frequent.
        others = [main, hues[(landing + 3) % hues.count], light, main, hues[(landing + 5) % hues.count]]
    }
}

// MARK: - Their events

extension KaraokeLineAnimator {
    /// A shape on its way, in pixels of a 720p video from the point of contact: along the reading and away from the text.
    private struct Spark {
        /// Milliseconds after the landing.
        var delay = 0
        var life: Int
        var from = CGVector.zero
        var to = CGVector.zero
        var isAbove = true
        var drawing: String
        /// Everything but its place, for the time that is really left for it.
        var tags: (Int) -> String
    }

    /// The shapes of all landings, those below the text and those above it, never more than `limit` of them.
    func bounceImpactEvents(_ pieces: [KaraokeLineLayout.Piece], look: Look, limit: Int) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        guard let impact = animation.bounceImpact, let guide = animation.guideMotion, let colors = look.colors, limit > 0 else { return ([], []) }
        let sung = pieces.filter { $0.endCs > $0.startCs }
        guard !sung.isEmpty else { return ([], []) }
        let engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0), icon = animation.paintedGuide, points = guideContacts(sung, guide, look: look)
        let groups = struckLandings(sung, by: impact.trigger).enumerated().map { turn, place in
            // Cards are dealt to the landings that are struck, so two of them in a row differ also when others are left out.
            let paint = KaraokeImpactPaint(impact, landing: turn, guide: icon, sungColor: colors.sung), force = impact.intensity.force * min(1.5, max(0.5, gain(.particles, of: sung[place])))
            return sparks(impact, turn: turn, paint: paint, force: force, engine: engine).prefix(KaraokeParticleLayer.maxPerSyllable).compactMap { event($0, at: points[place], sung[place].startCs, look: look) }
        }
        let kept = Self.fitting(groups, limit: limit)
        return (kept.filter { $0.layer == look.layer }, kept.filter { $0.layer != look.layer })
    }

    /// Nil when the line is over before anybody could see it.
    private func event(_ spark: Spark, at contact: CGPoint, _ startCs: Int, look: Look) -> KaraokeAnimatedEvent? {
        let start = startCs + spark.delay / 10, end = min(durationCs, start + spark.life / 10)
        guard end - start >= 6 else { return nil }
        // Where it is when it has to stop early.
        let share = Double(end - start) / Double(max(1, spark.life / 10))
        func point(_ way: CGVector) -> CGPoint {
            isVertical ? CGPoint(x: contact.x + way.dy * unit, y: contact.y + way.dx * unit) : CGPoint(x: contact.x + way.dx * unit, y: contact.y - way.dy * unit)
        }
        func text(_ point: CGPoint) -> String { "\(Self.pixels(point.x)),\(Self.pixels(point.y))" }
        let from = text(point(spark.from)), to = text(point(CGVector(dx: spark.from.dx + (spark.to.dx - spark.from.dx) * share, dy: spark.from.dy + (spark.to.dy - spark.from.dy) * share)))
        return KaraokeAnimatedEvent(
            startCs: start, endCs: end, layer: look.layer + (spark.isAbove ? 1 : 0),
            text: "{\\an5\(from == to ? "\\pos(\(from))" : "\\move(\(from),\(to))")\\shad0\(spark.tags((end - start) * 10))\\p1}\(spark.drawing){\\p0}"
        )
    }

    /// The shapes of one landing, the most important ones first.
    private func sparks(_ impact: KaraokeBounceImpact, turn: Int, paint: KaraokeImpactPaint, force: Double, engine: KaraokeEffectVariationEngine) -> [Spark] {
        func many(_ usual: Int) -> Int { max(1, Int((Double(usual) * impact.intensity.share * (detail.isThin ? 0.6 : 1)).rounded())) }
        func draw(_ deck: KaraokeSilhouetteDeck, _ number: Int = 0) -> KaraokeEffectVariationEngine.Draw { engine.draw(deck, syllable: turn, particle: number) }
        /// How wide and high a drawing of 200 by 200 is, in pixels of a 720p video.
        func size(_ wide: Double, _ high: Double? = nil) -> String { "\\fscx\(Self.pixels(wide * 0.5 * unit))\\fscy\(Self.pixels((high ?? wide) * 0.5 * unit))" }
        func alpha(_ gone: Int) -> String { gone == 0 ? "" : "\\1a\(String(format: "&H%02X&", gone))" }
        func blur(_ size: Double) -> String { size > 0 ? Self.blurTag(size * unit) : "" }
        /// Beside a column a flame points to the right, but a heart stays upright.
        func pointsAway(_ deck: KaraokeSilhouetteDeck) -> Bool { isVertical && [.flames, .splashes, .bolts, .shards].contains(deck) }
        func frz(_ degrees: Double, _ deck: KaraokeSilhouetteDeck = .hearts) -> String { "\\frz\(Self.pixels(degrees - (pointsAway(deck) ? 90 : 0)))" }
        /// Lower than it is wide, seen from the text.
        func size(_ wide: Double, flat: Double, _ deck: KaraokeSilhouetteDeck) -> String { isVertical && !pointsAway(deck) ? size(wide * flat, wide) : size(wide, wide * flat) }

        /// One shape that opens at its place and is gone.
        func bloom(
            _ deck: KaraokeSilhouetteDeck, _ number: Int = 0, from small: Double, to large: Double, flat: Double = 1, life: Int, _ color: String, gone: Int = 0, blur soft: Double = 0, turns: Double = 0,
            pace: Double = 0.5, rise: Double = 0, away: CGVector = .zero, delay: Int = 0, isAbove: Bool = true, extra: String = ""
        ) -> Spark {
            let draw = draw(deck, number), one = small * force * draw.scale, other = large * force * draw.scale
            return Spark(
                delay: delay, life: life, from: away, to: CGVector(dx: away.dx, dy: away.dy + rise * force * draw.speed), isAbove: isAbove, drawing: draw.drawing,
                tags: { life in
                    "\\1c\(color)\(alpha(gone))\\bord0\(extra)\(blur(soft))\(draw.isMirrored ? "\\fry180" : "")\(frz(draw.tilt, deck))\(size(one, flat: flat, deck))\\fad(0,\(life * 6 / 10))"
                        + "\\t(0,\(life),\(pace),\(size(other, flat: flat, deck))\(turns == 0 ? "" : frz(draw.tilt + turns, deck)))"
                }
            )
        }
        /// Shapes that fly out of the point, spread over an arc. 0 degrees is away from the text, and 90 is along the reading.
        func burst(
            _ deck: KaraokeSilhouetteDeck, _ count: Int, first: Int = 0, size sizes: ClosedRange<Double>, reach: Double, arc: ClosedRange<Double> = -80...80, life: Int, _ colors: [String], gone: Int = 0,
            blur soft: Double = 0, spin: Double = 0, falls: Double = 0, isAimed: Bool = false, shrinks: Double = 0.4, extra: (Int) -> String = { _ in "" }
        ) -> [Spark] {
            (0..<count).map { number in
                let draw = draw(deck, first + number), step = (arc.upperBound - arc.lowerBound) / Double(count)
                let degrees = arc.lowerBound + step * (Double(number) + 0.5) + step * 0.3 * draw.tilt / max(1, deck.maxTilt), angle = degrees * .pi / 180
                let far = reach * force * draw.spread, near = 0.18 * far, wide = (number.isMultiple(of: 2) ? sizes.upperBound : sizes.lowerBound) * force * draw.scale, own = extra(number)
                let start = isAimed ? -degrees : draw.tilt, end = start + (draw.isMirrored ? -spin : spin)
                return Spark(
                    life: Int(Double(life) / draw.speed / 10) * 10, from: CGVector(dx: sin(angle) * near, dy: cos(angle) * near), to: CGVector(dx: sin(angle) * far, dy: cos(angle) * far - falls * force),
                    drawing: draw.drawing,
                    tags: { life in
                        "\\1c\(colors[number % colors.count])\(alpha(gone))\\bord0\(own)\(blur(soft))\(draw.isMirrored && !isAimed ? "\\fry180" : "")\(frz(start, deck))\(size(wide))\\fad(0,\(life / 2))"
                            + "\\t(0,\(life),\(size(wide * shrinks))\(spin == 0 ? "" : frz(end, deck)))"
                    }
                )
            }
        }
        /// The edge of a circle, as thin at the end as at the start.
        func ring(from small: Double, to large: Double, flat: Double = 1, width: Double, life: Int, _ color: String, gone: Int = 0, delay: Int = 0) -> Spark {
            Spark(
                delay: delay, life: life, drawing: Self.fromCorner(KaraokeParticleShape.bokeh.drawing),
                tags: { life in
                    // A drawing of 20 by 20.
                    func wide(_ size: Double) -> String { "\\fscx\(Self.pixels(size * 5 * unit * force * (isVertical ? flat : 1)))\\fscy\(Self.pixels(size * 5 * unit * force * (isVertical ? 1 : flat)))" }
                    return "\\1a&HFF&\\3c\(color)\\3a\(String(format: "&H%02X&", gone))\\bord\(Self.pixels(width * unit))\(blur(0.4))\(wide(small))\\t(0,\(life),0.55,\(wide(large))\\3a&HFF&)"
                }
            )
        }

        let main = paint.main, light = paint.light
        switch impact.kind {
        case .none: return []
        // Explosions & Action
        case .miniFireball:
            return [bloom(.blasts, from: 12, to: 46, life: 340, main, blur: 1.6, turns: 20, isAbove: false), bloom(.blasts, 1, from: 8, to: 24, life: 240, light, blur: 0.8)]
                + burst(.flames, many(4), size: 9...15, reach: 32, life: 380, [main, light], blur: 0.6, isAimed: true, shrinks: 0.25)
        case .shockwaveRing:
            return [
                ring(from: 6, to: 78, flat: 0.8, width: 2.2, life: 380, main), bloom(.rings, from: 10, to: 58, flat: 0.8, life: 420, light, gone: 0x30, blur: 0.6, isAbove: false), // grid: ok a line of a drawing, in pixels of a 720p video
                bloom(.glints, from: 26, to: 8, life: 220, light, blur: 0.4),
            ] + (many(2) > 1 ? [ring(from: 4, to: 52, flat: 0.8, width: 1.4, life: 360, light, gone: 0x40, delay: 90)] : []) // grid: ok a line of a drawing, in pixels of a 720p video
        case .starburstSparks:
            return [bloom(.glints, from: 34, to: 10, life: 260, light, blur: 0.6)] + burst(.stars, many(4), size: 9...16, reach: 44, life: 480, [main, light], blur: 0.3, spin: 90, falls: 12)
                + burst(.glints, many(3), first: 1, size: 9...14, reach: 32, arc: -60...60, life: 400, [light], falls: 8)
        case .lightningCrack:
            // On, off and on again, before it goes out.
            return burst(.bolts, many(3), size: 26...34, reach: 24, arc: -100...100, life: 280, [main, light], blur: 0.5, isAimed: true, shrinks: 0.9) { _ in "\\t(60,70,\\1a&HE0&)\\t(100,110,\\1a&H00&)" }
                + [bloom(.glints, from: 14, to: 30, life: 200, light, blur: 0.8), bloom(.bolts, 4, from: 20, to: 34, life: 220, light, gone: 0x20, blur: 0.4, delay: 60)]
        case .mangaCrossGlint:
            func cut(_ number: Int, _ degrees: Double) -> Spark {
                let draw = draw(.blades, number), long = 92 * force * draw.scale
                return Spark(life: 260, drawing: draw.drawing, tags: { life in
                    "\\1c\(number == 0 ? light : main)\\bord0\(blur(0.4))\(frz(degrees))\(size(long * 0.3, 150))\\t(0,\(life * 3 / 10),0.5,\(size(long, 190)))\\t(\(life * 3 / 10),\(life),\(size(long * 1.15, 10))\\1a&H60&)"
                })
            }
            return [cut(0, 38), cut(1, -38), bloom(.glints, from: 12, to: 34, life: 240, light, blur: 0.6)] + burst(.glints, many(2), first: 1, size: 5...7, reach: 34, life: 300, [main])
        case .flamePuffEmbers:
            return burst(.flames, many(3), size: 18...28, reach: 14, arc: -55...55, life: 380, [main, light], blur: 0.8, shrinks: 1.3)
                + [bloom(.puffs, from: 14, to: 38, life: 420, main, gone: 0x90, blur: 4, rise: 14, isAbove: false)]
                + burst(.flames, many(3), first: 3, size: 3...5, reach: 46, arc: -40...40, life: 620, [light, main], blur: 0.3, shrinks: 0.5)
        case .driveParticlePuff:
            return [bloom(.puffs, from: 16, to: 52, life: 460, main, gone: 0x70, blur: 5, isAbove: false), bloom(.puffs, 1, from: 8, to: 22, life: 300, light, gone: 0x30, blur: 2)]
                + burst(.glints, many(5), size: 5...9, reach: 44, arc: -120...120, life: 560, [main, light], blur: 0.4)
        case .smokePoof:
            return burst(.puffs, many(4), size: 18...26, reach: 30, arc: -100...100, life: 520, [main, light], gone: 0x50, blur: 2.4, shrinks: 1.6)
        // Flowers & Nature
        case .blossomBloom:
            return [bloom(.blossoms, from: 6, to: 40, life: 560, main, blur: 0.3, turns: 50, pace: 0.4), bloom(.blossoms, 1, from: 3, to: 17, life: 480, light, turns: -40, pace: 0.4)]
                + burst(.petals, many(3), size: 7...11, reach: 34, life: 640, [main, light], spin: 120, falls: 20)
        case .sakuraScatter:
            return burst(.petals, many(5), size: 9...14, reach: 38, arc: -85...85, life: 760, [main, light], spin: 160, falls: 30, shrinks: 0.8) { "\\t(0,600,\\fry\($0.isMultiple(of: 2) ? 200 : -200))" }
        case .waterSplash:
            return [bloom(.splashes, from: 18, to: 38, flat: 0.8, life: 320, main, gone: 0x20, blur: 0.4, rise: 4), ring(from: 8, to: 50, flat: 0.3, width: 1.4, life: 380, light, gone: 0x30)] // grid: ok a line of a drawing, in pixels of a 720p video
                + burst(.splashes, many(4), first: 1, size: 5...9, reach: 36, arc: -65...65, life: 440, [light, main], falls: 18, shrinks: 0.6)
        case .rippleRings:
            return [0, 100, 200].map { ring(from: 6, to: 74 - Double($0) / 12, flat: 0.32, width: 1.6, life: 520, $0 == 100 ? light : main, gone: 0x18, delay: $0) } // grid: ok a line of a drawing, in pixels of a 720p video
                + [bloom(.rings, from: 6, to: 48, flat: 0.32, life: 480, light, gone: 0x50, blur: 0.8, isAbove: false)] + burst(.splashes, many(1), size: 4...6, reach: 16, arc: -20...20, life: 260, [light])
        case .frostShatter:
            return [bloom(.snowflakes, from: 10, to: 34, life: 420, light, blur: 0.3, turns: 40), bloom(.snowflakes, 1, from: 6, to: 46, life: 360, main, gone: 0x80, blur: 1.6, isAbove: false)]
                + burst(.shards, many(4), size: 7...12, reach: 40, life: 460, [main, light], isAimed: true, shrinks: 0.5)
        case .fallingFeathers:
            return burst(.feathers, many(3), size: 14...20, reach: 30, arc: -75...75, life: 1_000, [main, light], falls: 44, shrinks: 0.9) { number in
                let side = number.isMultiple(of: 2) ? 1.0 : -1
                return "\\t(0,300,0.7,\(frz(24 * side)))\\t(300,650,\(frz(-20 * side)))\\t(650,1000,\(frz(16 * side)))"
            }
        case .leafGust:
            // All to one side, and the next gust comes from the other one.
            let side = turn.isMultiple(of: 2) ? 1.0 : -1
            return burst(.leaves, many(4), size: 9...14, reach: 50, arc: side > 0 ? 20...95 : -95...(-20), life: 700, [main, light], spin: 220, falls: 10, shrinks: 0.8)
        // Cute, Romance & Idol
        case .heartPop:
            return [bloom(.hearts, from: 8, to: 26, life: 620, main, blur: 0.3, pace: 0.35, rise: 30)] + burst(.hearts, many(3), first: 1, size: 6...10, reach: 36, arc: -60...60, life: 640, [light, main], shrinks: 0.7)
        case .glitterSpray:
            return burst(.glints, many(6), size: 9...16, reach: 46, arc: -95...95, life: 600, [light, main], blur: 0.3, spin: 90) { "\\t(\(100 + 40 * $0),\(140 + 40 * $0),\\1a&HB0&)\\t(\(180 + 40 * $0),\(220 + 40 * $0),\\1a&H00&)" }
                + burst(.stars, many(2), size: 7...11, reach: 34, arc: -50...50, life: 520, [main], spin: 60)
        case .confettiCannon:
            return burst(.confetti, many(7), size: 5...8, reach: 58, arc: -58...58, life: 760, paint.others, spin: 240, falls: 26, shrinks: 0.9) { "\\t(0,700,\\frx\($0.isMultiple(of: 2) ? 540 : -420))" }
        case .noteBurst:
            return burst(.notes, many(3), size: 14...20, reach: 40, arc: -65...65, life: 680, [main, light], blur: 0.2, shrinks: 0.8) { number in
                let side = number.isMultiple(of: 2) ? 1.0 : -1
                return "\\t(0,220,\(frz(14 * side)))\\t(220,440,\(frz(-12 * side)))"
            }
        case .bubblePop:
            return burst(.bubbles, many(3), size: 9...15, reach: 38, arc: -45...45, life: 620, [light, main], gone: 0x18, shrinks: 1.25)
                + [bloom(.bubbles, 3, from: 10, to: 24, life: 260, main, gone: 0x10, rise: 8)] + burst(.splashes, many(3), size: 3...4, reach: 24, life: 260, [light])
        case .pawStamp:
            let draw = draw(.paws), wide = 30 * force * draw.scale
            // Down on the letter, a moment there, and gone.
            return [Spark(life: 620, from: CGVector(dx: 0, dy: -4), to: CGVector(dx: 0, dy: -4), drawing: draw.drawing, tags: { life in
                "\\1c\(main)\\bord\(Self.pixels(1.2 * unit))\\3c\(light)\(draw.isMirrored ? "\\fry180" : "")\(frz(draw.tilt))\(size(wide * 1.5))\\fad(30,\(life * 4 / 10))\\t(0,\(life * 15 / 100),0.5,\(size(wide)))"
            })] + burst(.puffs, many(2), size: 9...13, reach: 28, arc: -100...100, life: 380, [light], gone: 0x70, blur: 1.6, shrinks: 1.4)
        // Fantasy & Ink
        case .arcaneSigil:
            return [
                bloom(.sigils, from: 16, to: 54, life: 520, main, blur: 0.5, turns: 90, pace: 0.4), bloom(.sigils, 1, from: 34, to: 28, life: 460, light, gone: 0x30, blur: 0.4, turns: -120),
                bloom(.sigils, 2, from: 20, to: 62, life: 420, main, gone: 0xA0, blur: 3, isAbove: false),
            ] + burst(.glints, many(2), size: 5...7, reach: 34, life: 420, [light])
        case .crystalShardBurst:
            return [bloom(.glints, from: 32, to: 10, life: 260, light, blur: 0.5)] + burst(.shards, many(5), size: 12...19, reach: 42, arc: -90...90, life: 480, [main, light], blur: 0.2, isAimed: true, shrinks: 0.45)
        case .spiritWisp:
            return burst(.wisps, many(3), size: 16...24, reach: 44, arc: -35...35, life: 820, [main, light], gone: 0x40, blur: 2, shrinks: 1.3) { number in
                let side = number.isMultiple(of: 2) ? 1.0 : -1
                return "\\t(0,400,\(frz(16 * side)))\\t(400,800,\(frz(-14 * side)))"
            } + [bloom(.puffs, from: 12, to: 34, life: 520, main, gone: 0x90, blur: 4, isAbove: false)]
        case .sumiInkSplatter:
            // Ink needs a light edge on a dark picture.
            let edge = "\\bord\(Self.pixels(0.9 * unit))\\3c\(KaraokeLineAnimator.mix(main, "&HFFFFFF&", 0.85))\\3a&H50&"
            return [bloom(.inkBlots, from: 14, to: 42, life: 560, main, pace: 0.25, extra: edge)] + burst(.inkBlots, many(4), first: 1, size: 5...10, reach: 44, arc: -100...100, life: 460, [main], falls: 14, shrinks: 0.8) { _ in edge }
        }
    }
}
