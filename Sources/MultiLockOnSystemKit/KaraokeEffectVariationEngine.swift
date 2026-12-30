import CoreGraphics
import Foundation

// MARK: - 19q Shapes that take turns

/// What an animation has when its shapes are **Varied**. Without it every syllable gets the same shape, as in everything that was saved
/// before.
public struct KaraokeEffectVariation: Codable, Equatable, Hashable, Sendable {
    /// Another number deals the shapes in another order. A file keeps it exactly, also one that is read by another program.
    public private(set) var seed: UInt64

    public init(seed: UInt64 = 0) { self.seed = seed & 0xFFFF_FFFF }

    /// The next order, which is always another one.
    public var shuffled: Self {
        var generator = SplitMix64(state: seed ^ 0x5348_5546_464C_4521)
        let next = Self(seed: generator.next())
        return next == self ? Self(seed: seed + 1) : next
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(seed: (try? c.decodeIfPresent(UInt64.self, forKey: .seed)) ?? 0)
    }
}

/// Steele, Lea and Flood, 2014. The generators of the standard library are allowed to change with a new version, and a line must not.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// From one number to another, in whole hundredths.
    mutating func between(_ low: Double, _ high: Double) -> Double {
        (100 * (low + (high - low) * Double(next() >> 11) / Double(UInt64(1) << 53))).rounded() / 100
    }
}

/// Deals the shapes of a line. Which one a syllable gets depends on nothing but the line, the number of the syllable and the seed that
/// someone chose, so a preview, an export and the next export are the same byte for byte.
///
/// The shapes of a deck are dealt like cards: all of them once in some order, then all of them again. Two syllables that follow each
/// other never get the same one, and neither do two that fly out of one syllable side by side.
public struct KaraokeEffectVariationEngine: Equatable, Sendable {
    /// A number for the words of the line. A line that is split, moved or imported again keeps it as long as its words stay.
    public let lineID: UInt64
    public let userSeed: UInt64

    public init(lineID: UInt64, userSeed: UInt64) { (self.lineID, self.userSeed) = (lineID, userSeed) }

    /// How one shape differs from the drawing of its deck.
    public struct Draw: Equatable, Sendable {
        /// Which drawing of the deck it is.
        public var variant: Int
        public var drawing: String
        /// `\fry180`
        public var isMirrored: Bool
        /// `\frz`, in degrees.
        public var tilt: Double
        /// Of its size.
        public var scale: Double
        /// How far it flies in a burst, and how fast.
        public var spread: Double
        public var speed: Double

        /// For a shape that nothing else turns.
        var turn: String { (isMirrored ? "\\fry180" : "") + (tilt == 0 ? "" : "\\frz\(KaraokeLineAnimator.pixels(tilt))") }
        /// Percent of the drawings that were there before are ten times as much as those of a deck.
        var factor: Double { scale / CompositeVectorIcon.sizeFactor }
    }

    static let scales = 0.85...1.18, spreads = 0.85...1.18, speeds = 0.88...1.18

    /// - Parameters:
    ///   - syllable: Its number among the sung ones of the line.
    ///   - particle: Its number among the shapes of this syllable.
    public func draw(_ deck: KaraokeSilhouetteDeck, syllable: Int, particle: Int = 0) -> Draw {
        let drawings = deck.drawings, variant = (card(of: syllable, in: drawings.count, deck: deck) + max(0, particle)) % drawings.count
        var dice = generator(deck, 0x4A49_5454, syllable, particle)
        // The coin comes first and is always thrown, so the other numbers do not depend on what a deck allows.
        let isMirrored = dice.next() & 1 == 1 && deck.canMirror
        return Draw(
            variant: variant, drawing: drawings[variant], isMirrored: isMirrored, tilt: dice.between(-deck.maxTilt, deck.maxTilt), scale: dice.between(Self.scales.lowerBound, Self.scales.upperBound),
            spread: dice.between(Self.spreads.lowerBound, Self.spreads.upperBound), speed: dice.between(Self.speeds.lowerBound, Self.speeds.upperBound)
        )
    }

    /// 19w: deals drawings from any keyed deck with the same deterministic SplitMix64 deck-shuffle and zero-adjacent-repeat guarantee.
    public func draw(key: String, drawings: [String], canMirror: Bool = true, maxTilt: Double = 18, syllable: Int, particle: Int = 0) -> Draw {
        guard !drawings.isEmpty else {
            return Draw(variant: 0, drawing: "", isMirrored: false, tilt: 0, scale: 1, spread: 1, speed: 1)
        }
        let keySeed = KaraokeDice.seed(key)
        let variant = (card(of: syllable, in: drawings.count, keySeed: keySeed) + max(0, particle)) % drawings.count
        var dice = generator(keySeed: keySeed, 0x4A49_5454, syllable, particle)
        let isMirrored = dice.next() & 1 == 1 && canMirror
        return Draw(
            variant: variant, drawing: drawings[variant], isMirrored: isMirrored,
            tilt: dice.between(-maxTilt, maxTilt),
            scale: dice.between(Self.scales.lowerBound, Self.scales.upperBound),
            spread: dice.between(Self.spreads.lowerBound, Self.spreads.upperBound),
            speed: dice.between(Self.speeds.lowerBound, Self.speeds.upperBound)
        )
    }

    /// 19w: deterministic non-repeating sequence index across syllables (and sibling particles) for a keyed effect or track.
    public func variantIndex(key: String, count: Int, syllable: Int, particle: Int = 0) -> Int {
        guard count > 1 else { return 0 }
        return (card(of: syllable, in: count, keySeed: KaraokeDice.seed(key)) + max(0, particle)) % count
    }

    /// 19w: deterministic value in `low...high` rounded to hundredths for a keyed stream.
    func sample(key: String, syllable: Int, particle: Int = 0, low: Double, high: Double) -> Double {
        var dice = generator(keySeed: KaraokeDice.seed(key), 0x534D_504C, syllable, particle)
        return dice.between(low, high)
    }

    /// The card that a syllable gets.
    func card(of syllable: Int, in count: Int, deck: KaraokeSilhouetteDeck) -> Int {
        card(of: syllable, in: count, keySeed: KaraokeDice.seed(deck.rawValue))
    }

    private func card(of syllable: Int, in count: Int, keySeed: UInt64) -> Int {
        let syllable = max(0, syllable)
        guard count > 2 else { return count == 2 ? syllable % 2 : 0 }
        var cards = round(syllable / count, count, keySeed: keySeed)
        // The first card of a round is never the last one of the round before. With three cards or more, changing the first two leaves
        // the last one where it is, so nobody has to deal all the rounds before.
        if syllable >= count, cards[0] == round(syllable / count - 1, count, keySeed: keySeed)[count - 1] { cards.swapAt(0, 1) }
        return cards[syllable % count]
    }

    /// Fisher and Yates.
    private func round(_ number: Int, _ count: Int, keySeed: UInt64) -> [Int] {
        var generator = generator(keySeed: keySeed, 0x4445_434B, number, 0), cards = Array(0..<count)
        for place in stride(from: count - 1, to: 0, by: -1) { cards.swapAt(place, Int(generator.next() % UInt64(place + 1))) }
        return cards
    }

    private func generator(_ deck: KaraokeSilhouetteDeck, _ use: UInt64, _ one: Int, _ other: Int) -> SplitMix64 {
        generator(keySeed: KaraokeDice.seed(deck.rawValue), use, one, other)
    }

    private func generator(keySeed: UInt64, _ use: UInt64, _ one: Int, _ other: Int) -> SplitMix64 {
        var generator = SplitMix64(state: lineID)
        for part in [userSeed, keySeed, use, UInt64(truncatingIfNeeded: one), UInt64(truncatingIfNeeded: other)] { generator.state = generator.next() ^ part }
        return generator
    }
}

// MARK: - What takes turns

/// What the shapes of an effect are about.
public enum KaraokeEffectFamily: String, CaseIterable, Sendable {
    case electricity, explosions, flowers, heartsStarsNotes, waterSplashes, inkSplatters, crystalShards, smokeMist, slashesGlints

    public var decks: [KaraokeSilhouetteDeck] { KaraokeSilhouetteDeck.allCases.filter { $0.family == self } }
}

/// Three to five drawings that stand for the same thing, so a heart takes turns with other hearts and never with a note.
public enum KaraokeSilhouetteDeck: String, CaseIterable, Sendable {
    case bolts, blasts, flames, petals, hearts, stars, notes, splashes, inkBlots, inkStrokes, shards, snowflakes, puffs, glints, blades
    // 19r: what lands with a guide
    case rings, blossoms, feathers, leaves, bubbles, confetti, paws, sigils, wisps

    public var family: KaraokeEffectFamily {
        switch self {
        case .bolts: .electricity
        case .blasts, .flames, .rings: .explosions
        case .petals, .blossoms, .feathers, .leaves: .flowers
        case .hearts, .stars, .notes, .confetti, .paws: .heartsStarsNotes
        case .splashes, .bubbles: .waterSplashes
        case .inkBlots, .inkStrokes: .inkSplatters
        case .shards, .snowflakes: .crystalShards
        case .puffs, .wisps: .smokeMist
        case .glints, .blades, .sigils: .slashesGlints
        }
    }

    /// Whether it still means the same the other way around. A note that is mirrored is a mistake.
    var canMirror: Bool { self != .notes }

    /// Degrees to each side. Flames and drops know where up is, and a blade follows its cut.
    var maxTilt: Double {
        switch self {
        case .blasts, .petals, .inkBlots, .shards, .snowflakes, .puffs, .rings, .blossoms, .feathers, .leaves, .confetti, .sigils: 25
        case .bolts, .stars, .paws: 18
        case .hearts, .notes, .splashes, .glints, .bubbles: 12
        case .flames, .wisps: 8
        case .inkStrokes: 3
        case .blades: 0
        }
    }

    init?(_ shape: KaraokeParticleShape) {
        switch shape {
        case .lightning: self = .bolts
        case .ember, .flameWisp: self = .flames
        case .sakuraPetal: self = .petals
        case .heart: self = .hearts
        case .star: self = .stars
        case .musicNote: self = .notes
        case .raindrop: self = .splashes
        case .diamond: self = .shards
        case .snowflake: self = .snowflakes
        case .bokeh: self = .puffs
        case .sparkle: self = .glints
        case .feather, .bubble, .confetti, .butterfly, .crescentMoon, .pixelSquare: return nil
        }
    }

    /// Behind a syllable a flame is a fireball, and a brushstroke is a blot of ink.
    init?(_ backdrop: BehindSyllableBackdrop) {
        switch backdrop.variant {
        case .brushstrokeWipe: self = .inkStrokes
        case .lensFlareGlint: self = .glints
        case .glowingUnderlineBar, .equalizerBars, .spotlightBeam: return nil
        case .auraFlameBackdrop where backdrop.shape == .flameWisp || backdrop.shape == .ember: self = .flames
        default:
            switch backdrop.shape {
            case .brushstroke: self = .inkBlots
            case .lensFlare: self = .glints
            case .ember, .flameWisp: self = .blasts
            default:
                guard let deck = backdrop.shape.particle.flatMap(Self.init(_:)) else { return nil }
                self = deck
            }
        }
    }

    /// Nil for a signature effect without shapes that could take turns.
    init?(_ effect: KaraokeSignatureFX) {
        switch effect.kind {
        case .syllableToMist:
            guard let deck = effect.option?.mist.flatMap({ Self($0.shape) }) else { return nil }
            self = deck
        case .dropInCollisionExplode: self = .blasts
        case .driveParticleSurge: self = .puffs
        default: return nil
        }
    }
}

extension KaraokeAnimation {
    /// Whether it has shapes that can take turns. An icon is always drawn as it is.
    public var canVary: Bool {
        if let particles, particles.icon == nil, KaraokeSilhouetteDeck(particles.shape) != nil { return true }
        if let backdrop, backdrop.shownIcon == nil, KaraokeSilhouetteDeck(backdrop) != nil { return true }
        if hasGuide, guideMotion?.trackKind.usesVariation == true || guideMotion?.impact.isActive == true { return true }
        let variedSignature = signatures.contains { fx in
            KaraokeSilhouetteDeck(fx) != nil || fx.kind == .seraphPlume || fx.kind == .powerAura || fx.option == .asymmetricSurge || fx.kind.dealsDrawings
        }
        return !foodAnimalFX.isEmpty || !thematicFX.isEmpty || !syllableSungFX.isEmpty || variedSignature || lineTransition?.dealsDrawings == true || choreography?.transition?.handoffMode == .slashIntoPieces || choreography?.transition?.handoffMode.dealsDrawings == true
            || choreography?.transition?.packHandoff != nil
    }

    /// The usual look of an animation that was just put together: with shapes that take turns, if it has any.
    public var varied: Self {
        guard canVary, variation == nil else { return self }
        var copy = self
        copy.variation = KaraokeEffectVariation()
        return copy
    }

    /// Shapes that were just chosen take turns. Those of an older line stay as they are until someone changes that, and an order without
    /// shapes goes away.
    public func varied(since before: Self) -> Self {
        if canVary { return before.canVary ? self : varied }
        var copy = self
        copy.variation = nil
        return copy
    }

    /// What it was before its shapes took turns and its guide landed on the ink of the letters, so a line of before still shows which
    /// preset it has.
    var before19q: Self {
        var copy = self
        copy.variation = nil
        copy.guideMotion?.opticalHitboxEnabled = false
        if copy.guideMotion?.isEmpty == true { copy.guideMotion = nil }
        return copy
    }
}

extension KaraokeLineAnimator {
    /// Nil while every syllable has the same shape.
    var variety: KaraokeEffectVariationEngine? { animation.variation.map { KaraokeEffectVariationEngine(lineID: seed, userSeed: $0.seed) } }
}
