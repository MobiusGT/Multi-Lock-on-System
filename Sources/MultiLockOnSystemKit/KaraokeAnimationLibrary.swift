import Foundation

// MARK: - 19d-2 What karaoke can do

/// How a whole line comes in or goes out. All of them can be combined.
public enum KaraokeLineEffect: String, CaseIterable, Codable, Sendable {
    /// `\fad`.
    case fade
    /// `\blur`, as when a lens finds its focus.
    case blur
    /// `\fsp`: the letters start close together and spread out.
    case tracking
    /// `\fscx` and `\fscy`.
    case scale
    /// `\move`, along the direction of reading.
    case slide
    /// `\clip`, like a curtain.
    case wipe
    // 19g
    /// `\alpha` and `\move`: one letter after the other.
    case splitCharStagger
    /// `\frx`: the line unfolds toward you.
    case flip3D
    /// `\move`, `\fscx` and `\fscy`: the line falls into place and gives a little.
    case dropBounce
    /// `\clip` in steps, from letter to letter.
    case typewriterReveal
    /// `\clip` in strips, so the edge of the curtain leans.
    case diagonalWipe
    /// `\move`: both halves of the line meet in the middle.
    case splitHalfConverge
    // 19h
    /// `\fax` and `\move`: the line leans forward as it comes, and then snaps upright.
    case shearSkewSlide
    /// `\frx180`: a faint copy below the line, upside down.
    case mirrorReflection
    /// Letters fly together from places around the line, and turn as they do.
    case scatterAssemble
    /// `\fscx`, `\fscy`, `\blur` and `\alpha`: from much too large down to its size.
    case zoomOutSlam
    /// `\fscx`: the line is pressed together and springs open.
    case elasticAccordion
    /// `\blur` and `\alpha` together, as at the end of many an ending.
    case blurDissolveExit
    /// `\clip` from the middle of the line to both sides.
    case curtainSplitCenter
    /// `\clip` in slats that open together.
    case blindsVenetian
    /// `\fry` and `\move`: letters come around a curve.
    case carouselArc3D
    /// `\org` in the middle of the line and `\frz`: letters spiral in.
    case tornadoVortex
    /// Letters turn white like ice and break apart.
    case freezeShatter
    /// `\clip` in bands that sit beside each other and `\fax`, until the picture locks in.
    case vhsTrackingWarp
    /// `\1c` and `\blur`: warm light that flickers.
    case filmBurnFlicker
    /// `\fscx` and `\fscy`: letters pop up in an order that looks random.
    case mosaicTileReveal
    // 19i
    /// `\clip` from the middle of the line, and back into it.
    case centerOutSplitCurtain
    /// `\clip(m …)` with an edge that leans by 25 degrees.
    case diagonalKatanaSlash
    /// `\clip` in four slats that open from their middle.
    case venetianBlinds
    /// `\clip(m …)` in a circle around the middle of the line.
    case irisCircleExpand
    /// `\clip`: a window with light passes over a faint line.
    case movingSpotlightWindow
    /// `\move`, `\fscx` and `\blur`, like a camera that swings around.
    case whipPanBlur
    /// Letters fly away from the middle of the line.
    case shatterScatterOut
    /// `\move`: the line falls like a curtain.
    case gravityCurtainDrop
    /// `\blur`, `\fsp` and `\move`: the line goes up like smoke.
    case smokeMistEvaporate
    /// `\clip` in three bands that jump from side to side.
    case glitchTearSnapOut
    /// `\org` at one end of the line and `\fry`, like a page.
    case pageTurnFold3D
    /// Cyan and magenta copies part from the line.
    case chromaticSplitExit
    // 19r: full turns down and away
    /// `\frz` once around like a wheel.
    case cartwheelDrop360
    /// `\frx` once around, and smaller.
    case somersaultDrop360
    /// Down in a soft curve from side to side.
    case spiralDrop360
    /// The whole line as one body, or one piece after the other.
    case lineDrop360

    /// 19g: whether a stronger or weaker one looks different. The others are there or not.
    public var hasIntensity: Bool {
        switch self {
        case .fade, .wipe, .flip3D, .typewriterReveal, .diagonalWipe, .mirrorReflection, .curtainSplitCenter, .blindsVenetian, .mosaicTileReveal,
             .centerOutSplitCurtain, .diagonalKatanaSlash, .venetianBlinds, .irisCircleExpand, .movingSpotlightWindow, .pageTurnFold3D: false
        case .blur, .tracking, .scale, .slide, .splitCharStagger, .dropBounce, .splitHalfConverge, .shearSkewSlide, .scatterAssemble, .zoomOutSlam,
             .elasticAccordion, .blurDissolveExit, .carouselArc3D, .tornadoVortex, .freezeShatter, .vhsTrackingWarp, .filmBurnFlicker,
             .whipPanBlur, .shatterScatterOut, .gravityCurtainDrop, .smokeMistEvaporate, .glitchTearSnapOut, .chromaticSplitExit, .cartwheelDrop360, .somersaultDrop360,
             .spiralDrop360, .lineDrop360: true
        }
    }

    /// 19g: letters and halves have places of their own, so the line cannot stay in one event.
    var splitsLine: Bool { self == .splitHalfConverge || movesLetters }
    /// 19h: each letter comes and goes alone.
    var movesLetters: Bool {
        switch self {
        case .splitCharStagger, .scatterAssemble, .carouselArc3D, .tornadoVortex, .freezeShatter, .mosaicTileReveal, .shatterScatterOut: true
        default: false
        }
    }
    /// 19i: those that are always a way of the line, as with a choreography. The older ones keep what they always wrote.
    var isPassage: Bool {
        switch self {
        case .centerOutSplitCurtain, .diagonalKatanaSlash, .venetianBlinds, .irisCircleExpand, .movingSpotlightWindow, .whipPanBlur, .shatterScatterOut,
             .gravityCurtainDrop, .smokeMistEvaporate, .glitchTearSnapOut, .pageTurnFold3D, .chromaticSplitExit, .cartwheelDrop360, .somersaultDrop360, .spiralDrop360, .lineDrop360: true
        default: false
        }
    }
}

/// What a syllable does while it is sung. All of them can be combined.
public enum KaraokeBeatEffect: String, CaseIterable, Codable, Sendable {
    /// `\fscx` and `\fscy`.
    case pop
    /// `\blur` and `\bord`.
    case glow
    /// `\1c` and `\3c`.
    case flash
    /// `\fsp`.
    case breathe
    /// `\frz`.
    case tilt
    /// `\alpha`: syllables that come next are faint.
    case dimUnsung
    /// `\alpha`: syllables that were sung become faint.
    case fadeSung
    /// `\move`.
    case hop
    // 19g
    /// `\fscx` against `\fscy`: wide and low, then narrow and tall.
    case elasticSquashStretch
    /// `\move` in many small steps. A sweep must not be cut, so it shakes with `\frz` instead.
    case shakeJitter
    /// `\fry` once around, and `\frx` when it is strong.
    case spin3D
    /// A second, blurred syllable below that grows and goes away.
    case ghostAfterimage
    /// `\1c` through the colors of the rainbow.
    case rainbowHueCycle
    // 19h
    /// Letters go up and down one after the other.
    case waveRipple
    /// `\org` above the syllable and `\frz`: it swings like a sign.
    case pendulumSwing
    /// `\fscx` and `\fscy` twice in a row.
    case heartbeatDoublePulse
    /// Three bands of the syllable sit beside each other for a moment.
    case glitchSlice
    /// A copy below the syllable that spreads out like ink.
    case inkBleedBloom
    /// `\1c` and `\3c` on and off.
    case strobeFlash
    /// `\move`: up while it is sung, and down after it.
    case typeJumpHold
    /// Three faint copies that catch up with the syllable.
    case motionEchoRibbon
    /// `\fscx` against `\fscy`: pulled wide, then narrow.
    case rubberBandStretch
    /// `\fax` from side to side.
    case wobbleJello
    /// The upper and the lower half part and snap shut.
    case verticalSplitSnap

    /// 19h: letters have places of their own while they are sung.
    var movesLetters: Bool { self == .waveRipple }
}

/// 19g: how a syllable takes on its color, beyond what `\k`, `\kf` and `\ko` can do.
public enum KaraokeFillEffect: String, CaseIterable, Codable, Sendable {
    /// Bands with a `\clip` each, from the color of sung syllables to the one of those that come next.
    case verticalGradient
    /// A soft glow of its own below each syllable while it is sung.
    case dualLayerGlow
    /// A syllable lights up at once and fades back while it is sung.
    case reverseFade
    // 19h
    /// `\clip` from the middle of the syllable to both sides.
    case centerOutWipe
    /// `\clip` from the bottom up.
    case liquidFill
    /// A narrow band of light that passes over the syllable.
    case glossLightSweep
    /// Cyan and magenta copies that come together.
    case chromaticSplitSweep
    /// White edges with a wide halo around them.
    case dualBorderNeonTube
    /// A band of color that passes over a faint syllable (`\iclip` and `\clip`).
    case spotlightCutout
    /// A thin line of light from the top down.
    case laserScanline
    /// Legacy pre-21g encoding for an enabled bouncing guide with no separate fill effect.
    /// Migrated to `KaraokeAnimation.hasGuide = true` + `fillEffect = nil` on init and decode.
    case bouncingBallGuide
    /// `\clip` in three strips, one after the other, as with a brush.
    case calligraphyBrushReveal
    /// Black edges and a colored shadow that snap in.
    case halftonePopFill

    /// 21g (S-171): Active syllable fill effects (excludes legacy `.bouncingBallGuide`, which is now independent via `KaraokeAnimation.hasGuide`).
    public static let allCases: [Self] = [
        .verticalGradient, .dualLayerGlow, .reverseFade, .centerOutWipe, .liquidFill, .glossLightSweep,
        .chromaticSplitSweep, .dualBorderNeonTube, .spotlightCutout, .laserScanline, .calligraphyBrushReveal, .halftonePopFill,
    ]

    /// Whether each syllable needs events of its own.
    var splitsSyllables: Bool {
        switch self {
        case .verticalGradient, .dualLayerGlow, .bouncingBallGuide: false
        default: true
        }
    }
}

/// 19g: every fill to choose from: a karaoke tag, and an effect on top of it. Those with an effect have its name.
public enum KaraokeFillMode: String, CaseIterable, Codable, Sendable {
    case instant, smoothSweep, outlineLead, verticalGradient, dualLayerGlow, reverseFade
    // 19h
    case centerOutWipe, liquidFill, glossLightSweep, chromaticSplitSweep, dualBorderNeonTube, spotlightCutout, laserScanline, bouncingBallGuide,
         calligraphyBrushReveal, halftonePopFill

    /// 21g (S-171): Selectable Syllable Fill modes (excludes legacy `.bouncingBallGuide`, now independent via `KaraokeAnimation.hasGuide`).
    public static let allCases: [Self] = [
        .instant, .smoothSweep, .outlineLead, .verticalGradient, .dualLayerGlow, .reverseFade,
        .centerOutWipe, .liquidFill, .glossLightSweep, .chromaticSplitSweep, .dualBorderNeonTube,
        .spotlightCutout, .laserScanline, .calligraphyBrushReveal, .halftonePopFill,
    ]

    public init(tag: KaraokeTagStyle, effect: KaraokeFillEffect?) {
        let usual: Self = switch tag {
        case .k: .instant
        case .kf: .smoothSweep
        case .ko: .outlineLead
        }
        guard let effect, effect != .bouncingBallGuide else { self = usual; return }
        self = Self(rawValue: effect.rawValue) ?? usual
    }

    public var tag: KaraokeTagStyle {
        switch self {
        case .smoothSweep, .verticalGradient, .dualLayerGlow, .chromaticSplitSweep, .bouncingBallGuide: .kf
        case .outlineLead: .ko
        case .instant, .reverseFade, .centerOutWipe, .liquidFill, .glossLightSweep, .dualBorderNeonTube, .spotlightCutout, .laserScanline,
             .calligraphyBrushReveal, .halftonePopFill: .k
        }
    }

    public var effect: KaraokeFillEffect? { KaraokeFillEffect(rawValue: rawValue) }
}

/// How strong and how fast an effect is, as factors of its usual amount.
public struct KaraokeEffectAmount: Codable, Equatable, Hashable, Sendable {
    public static let intensityRange = 0.25...2.0
    public static let speedRange = 0.5...3.0

    public var intensity: Double
    public var speed: Double

    public init(intensity: Double = 1, speed: Double = 1) { (self.intensity, self.speed) = (intensity, speed) }

    /// Also for values from a file that someone edited.
    var safe: Self {
        func clamped(_ value: Double, _ range: ClosedRange<Double>) -> Double { value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : 1 }
        return Self(intensity: clamped(intensity, Self.intensityRange), speed: clamped(speed, Self.speedRange))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            intensity: (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? 1, speed: (try? c.decodeIfPresent(Double.self, forKey: .speed)) ?? 1
        )
        self = safe
    }
}

/// 19h: one of several ways to do the same thing, with its strength and speed.
public struct KaraokeVariant<Kind: Codable & Hashable & Sendable>: Codable, Equatable, Hashable, Sendable {
    public var kind: Kind
    public var amount: KaraokeEffectAmount

    public init(_ kind: Kind, _ amount: KaraokeEffectAmount = KaraokeEffectAmount()) { (self.kind, self.amount) = (kind, amount) }

    /// A kind that this version does not know is an error, and the animation then goes without.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(try c.decode(Kind.self, forKey: .kind), (try? c.decodeIfPresent(KaraokeEffectAmount.self, forKey: .amount)) ?? KaraokeEffectAmount())
    }
}

/// Any mix of effects for a line of karaoke. How its syllables fill with color is the `KaraokeTagStyle` of the line, and `fillEffect`
/// on top of it.
///
/// 19h: five slots. How the line comes and goes, how its syllables fill (with a gradient if there is one), what a sung syllable does
/// (beats, `popReturn`, `glowOutline` and `popOff`), the shapes around it, and the ones behind it.
///
/// 19i: `choreography` is for the line as a whole, before and after it is sung.
public struct KaraokeAnimation: Codable, Equatable, Hashable, Sendable {
    public static let none = KaraokeAnimation()

    public var entrances: [KaraokeLineEffect: KaraokeEffectAmount]
    public var exits: [KaraokeLineEffect: KaraokeEffectAmount]
    public var beats: [KaraokeBeatEffect: KaraokeEffectAmount]
    /// 19g: nil for a fill that the karaoke tag does alone.
    /// 21g: assigning legacy `.bouncingBallGuide` migrates into `hasGuide = true` without overwriting fill semantics.
    public var fillEffect: KaraokeFillEffect? {
        didSet {
            if fillEffect == .bouncingBallGuide {
                fillEffect = nil
                hasGuide = true
            }
        }
    }
    /// 19g: nil without any.
    public var particles: KaraokeParticleLayer?
    // 19h: nil without any.
    public var gradient: KaraokeGradientConfig?
    public var popReturn: KaraokeVariant<PopReturnVariant>?
    public var glowOutline: KaraokeVariant<GlowOutlineVariant>?
    public var popOff: PopOffFallConfig?
    public var backdrop: BehindSyllableBackdrop?
    /// 19i: nil without any, as in everything that was saved before.
    public var choreography: KaraokeLineChoreography?
    /// 21g (S-171): whether the bouncing guide is enabled, independent of Syllable Fill (`fillEffect` and `KaraokeTagStyle`).
    public var hasGuide: Bool
    /// 19j: what bounces from syllable to syllable when `hasGuide` is true. Nil for the Classic Ball.
    public var guideIcon: CompositeVectorIcon?
    /// 19k: which effects follow the voice or the beat. Nil for none, as in everything that was saved before.
    public var audioReactive: KaraokeAudioReactiveConfig?
    /// 19l: what the guide does as it lands. Nil for one that only hops, as in everything that was saved before.
    public var guideMotion: KaraokeGuideMotion?
    /// 19n: each kind once. Empty in everything that was saved before.
    public internal(set) var signatures: [KaraokeSignatureFX]
    /// 19w: each Food & Animal FX kind once. Empty in everything that was saved before.
    public internal(set) var foodAnimalFX: [KaraokeFoodAnimalFX]
    /// 19x: each Thematic Pack FX kind once. Empty in everything that was saved before.
    public internal(set) var thematicFX: [KaraokeThematicFX]
    /// 19q: lets the shapes of an effect take turns, in the order of its seed. Nil gives every syllable the same one, as in everything
    /// that was saved before.
    public var variation: KaraokeEffectVariation?
    /// 20e: what stands behind the whole line, once. Nil without any, as in everything that was saved before.
    public var scene: KaraokeLineScene?
    /// 20j: each kind once, around a syllable or along the whole line. Empty in everything that was saved before.
    public internal(set) var sungFX: [KaraokeSungFX]
    public var packSungFX: [KaraokePackSungFX] {
        didSet { packSungFX = KaraokePackSungFX.clamped(packSungFX) }
    }
    public var customRecipes: [KaraokeCustomEffectRecipe] {
        didSet { customRecipes = KaraokeCustomEffectRecipe.clamped(customRecipes) }
    }

    public init(
        entrances: [KaraokeLineEffect: KaraokeEffectAmount] = [:], exits: [KaraokeLineEffect: KaraokeEffectAmount] = [:],
        beats: [KaraokeBeatEffect: KaraokeEffectAmount] = [:], fillEffect: KaraokeFillEffect? = nil, particles: KaraokeParticleLayer? = nil,
        gradient: KaraokeGradientConfig? = nil, popReturn: KaraokeVariant<PopReturnVariant>? = nil, glowOutline: KaraokeVariant<GlowOutlineVariant>? = nil,
        popOff: PopOffFallConfig? = nil, backdrop: BehindSyllableBackdrop? = nil, choreography: KaraokeLineChoreography? = nil,
        hasGuide: Bool? = nil, guideIcon: CompositeVectorIcon? = nil, audioReactive: KaraokeAudioReactiveConfig? = nil, guideMotion: KaraokeGuideMotion? = nil,
        signatures: [KaraokeSignatureFX] = [], foodAnimalFX: [KaraokeFoodAnimalFX] = [], thematicFX: [KaraokeThematicFX] = [], variation: KaraokeEffectVariation? = nil,
        scene: KaraokeLineScene? = nil, sungFX: [KaraokeSungFX] = [], packSungFX: [KaraokePackSungFX] = [], customRecipes: [KaraokeCustomEffectRecipe] = []
    ) {
        (self.entrances, self.exits, self.beats, self.particles) = (entrances, exits, beats, particles)
        if fillEffect == .bouncingBallGuide {
            self.fillEffect = nil
            self.hasGuide = hasGuide ?? true
        } else {
            self.fillEffect = fillEffect
            self.hasGuide = hasGuide ?? false
        }
        (self.gradient, self.popReturn, self.glowOutline, self.popOff, self.backdrop) = (gradient, popReturn, glowOutline, popOff, backdrop)
        (self.choreography, self.guideIcon, self.audioReactive, self.guideMotion) = (choreography, guideIcon, audioReactive, guideMotion)
        self.signatures = Self.ordered(signatures)
        self.foodAnimalFX = Self.orderedFoodAnimal(foodAnimalFX)
        self.thematicFX = Self.orderedThematic(thematicFX)
        (self.variation, self.scene) = (variation, scene)
        self.sungFX = Self.orderedSung(sungFX)
        self.packSungFX = KaraokePackSungFX.clamped(packSungFX)
        self.customRecipes = KaraokeCustomEffectRecipe.clamped(customRecipes)
    }

    /// 19k: a sound to follow does nothing without an effect. 19q: and neither does an order for shapes that are not there.
    public var isEmpty: Bool {
        guard customRecipes.isEmpty, packSungFX.isEmpty else { return false }
        guard audioReactive != nil || variation != nil else { return self == .none }
        var own = self
        (own.audioReactive, own.variation) = (nil, nil)
        return own == .none
    }

    /// A beat belongs to one syllable, so each syllable needs events of its own. Effects of the whole line fit into one event, and
    /// what is drawn around it is an event of its own.
    public var splitsSyllables: Bool {
        !beats.isEmpty || pushesDown || fillEffect?.splitsSyllables == true || popReturn != nil || glowOutline != nil || detachesSyllables
            || entrances.keys.contains(where: \.splitsLine) || exits.keys.contains(where: \.splitsLine) || choreography?.splitsLine == true
            || signatures.contains(where: \.kind.splitsSyllables)
            || thematicFX.contains(where: \.kind.splitsSyllables) || hasSungMotion
            || customRecipes.contains { $0.target == .syllable && $0.textTransform != nil }
    }

    public var effectCount: Int {
        let single: [Bool] = [fillEffect != nil, hasGuide, particles != nil, gradient != nil, popReturn != nil, glowOutline != nil, popOff != nil, backdrop != nil, choreography != nil, scene != nil]
        return Set(entrances.keys).union(exits.keys).count + beats.count + single.count(where: \.self) + signatures.count + foodAnimalFX.count + thematicFX.count + sungFX.count + packSungFX.count + customRecipes.count
    }

    /// Whether the places of single letters count.
    var needsLetters: Bool {
        func moves(_ effect: KaraokeLineEffect) -> Bool { effect.movesLetters || effect == .typewriterReveal }
        return entrances.keys.contains(where: moves) || exits.keys.contains(where: moves) || movesSungLetters || gradient?.mode.isAlong == true
            || popOff.map { $0.granularity != .wholeSyllable } == true || scattersSyllables || choreography?.needsLetters == true || signatures.contains(where: \.kind.needsLetters)
    }

    /// 19h: whether the letters of a syllable have events of their own while it is sung.
    var movesSungLetters: Bool { beats.keys.contains(where: \.movesLetters) || popReturn?.kind == .perCharacterWavePop }

    /// 19g: for a text that nobody sings, such as a translation. It comes in and goes out with the others, and nothing else.
    var unsung: Self {
        func whole(_ effects: [KaraokeLineEffect: KaraokeEffectAmount]) -> [KaraokeLineEffect: KaraokeEffectAmount] {
            func isOwn(_ effect: KaraokeLineEffect) -> Bool { !effect.splitsLine && effect != .mirrorReflection && !effect.isPassage }
            // The slowest one, so the text does not come at another speed each time.
            guard let split = effects.filter({ !isOwn($0.key) }).min(by: { $0.value.safe.speed < $1.value.safe.speed }) else { return effects }
            return effects.filter { isOwn($0.key) }.merging([.fade: KaraokeEffectAmount(speed: split.value.speed)]) { own, _ in own }
        }
        return Self(entrances: whole(entrances), exits: whole(exits))
    }

    // MARK: Storage

    private enum CodingKeys: String, CodingKey {
        case entrances, exits, beats, fillEffect, particles, gradient, popReturn, glowOutline, popOff, backdrop, choreography, hasGuide, guideIcon, audioReactive, guideMotion, signatures, foodAnimalFX, variation, thematicFX, scene, sungFX, packSungFX, customRecipes
    }

    /// Effects that this version does not know are left out, and the others stay.
    /// 21g: Legacy `"fillEffect": "bouncingBallGuide"` migrates cleanly to `hasGuide = true` with `fillEffect = nil`.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<Effect: RawRepresentable & Hashable>(_ key: CodingKeys) -> [Effect: KaraokeEffectAmount] where Effect.RawValue == String {
            let stored = (try? c.decodeIfPresent([String: KaraokeEffectAmount].self, forKey: key)) ?? [:]
            return Dictionary(uniqueKeysWithValues: stored.compactMap { name, amount in Effect(rawValue: name).map { ($0, amount) } })
        }
        func one<Slot: Decodable>(_ key: CodingKeys) -> Slot? { try? c.decodeIfPresent(Slot.self, forKey: key) }
        let rawFill = (try? c.decodeIfPresent(String.self, forKey: .fillEffect)).flatMap { KaraokeFillEffect(rawValue: $0) }
        let storedGuide = try? c.decodeIfPresent(Bool.self, forKey: .hasGuide)
        let migratedGuide = storedGuide ?? (rawFill == .bouncingBallGuide)
        let migratedFill = rawFill == .bouncingBallGuide ? nil : rawFill
        self.init(
            entrances: read(.entrances), exits: read(.exits), beats: read(.beats),
            fillEffect: migratedFill, particles: one(.particles),
            gradient: one(.gradient), popReturn: one(.popReturn), glowOutline: one(.glowOutline), popOff: one(.popOff), backdrop: one(.backdrop),
            choreography: one(.choreography), hasGuide: migratedGuide, guideIcon: one(.guideIcon), audioReactive: one(.audioReactive), guideMotion: one(.guideMotion),
            signatures: one(.signatures).map { (stored: StoredSignatures) in stored.effects } ?? [],
            foodAnimalFX: one(.foodAnimalFX).map { (stored: StoredFoodAnimalFX) in stored.effects } ?? [],
            thematicFX: one(.thematicFX).map { (stored: StoredThematicFX) in stored.effects } ?? [],
            variation: one(.variation), scene: one(.scene), sungFX: one(.sungFX).map { (stored: StoredSungFX) in stored.effects } ?? [],
            packSungFX: one(.packSungFX).map { (stored: StoredPackSungFX) in stored.effects } ?? [],
            customRecipes: one(.customRecipes).map { (stored: KaraokeCustomEffectRecipe.StoredRecipes) in stored.recipes } ?? []
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func names<Effect: RawRepresentable & Hashable>(_ effects: [Effect: KaraokeEffectAmount]) -> [String: KaraokeEffectAmount]? where Effect.RawValue == String {
            effects.isEmpty ? nil : Dictionary(uniqueKeysWithValues: effects.map { ($0.key.rawValue, $0.value) })
        }
        try c.encodeIfPresent(names(entrances), forKey: .entrances)
        try c.encodeIfPresent(names(exits), forKey: .exits)
        try c.encodeIfPresent(names(beats), forKey: .beats)
        // 21g: Keep legacy JSON byte parity when a guide has no separate fill effect, and persist `hasGuide` explicitly whenever paired with another fill effect.
        if hasGuide, fillEffect == nil {
            try c.encode(KaraokeFillEffect.bouncingBallGuide, forKey: .fillEffect)
        } else {
            try c.encodeIfPresent(fillEffect, forKey: .fillEffect)
            if hasGuide { try c.encode(true, forKey: .hasGuide) }
        }
        try c.encodeIfPresent(particles, forKey: .particles)
        try c.encodeIfPresent(gradient, forKey: .gradient)
        try c.encodeIfPresent(popReturn, forKey: .popReturn)
        try c.encodeIfPresent(glowOutline, forKey: .glowOutline)
        try c.encodeIfPresent(popOff, forKey: .popOff)
        try c.encodeIfPresent(backdrop, forKey: .backdrop)
        try c.encodeIfPresent(choreography, forKey: .choreography)
        try c.encodeIfPresent(guideIcon, forKey: .guideIcon)
        try c.encodeIfPresent(audioReactive, forKey: .audioReactive)
        try c.encodeIfPresent(guideMotion, forKey: .guideMotion)
        if !signatures.isEmpty { try c.encode(signatures, forKey: .signatures) }
        if !foodAnimalFX.isEmpty { try c.encode(foodAnimalFX, forKey: .foodAnimalFX) }
        if !thematicFX.isEmpty { try c.encode(thematicFX, forKey: .thematicFX) }
        try c.encodeIfPresent(variation, forKey: .variation)
        try c.encodeIfPresent(scene, forKey: .scene)
        if !packSungFX.isEmpty { try c.encode(packSungFX, forKey: .packSungFX) }
        if !sungFX.isEmpty { try c.encode(sungFX, forKey: .sungFX) }
        if !customRecipes.isEmpty { try c.encode(customRecipes, forKey: .customRecipes) }
    }
}

// MARK: - The library

/// A combination of effects under a name: one of the app, or one that someone saved.
public struct KaraokeAnimationPreset: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var name: String
    /// Nil leaves the fill of a line as it is.
    public var fill: KaraokeTagStyle?
    public var animation: KaraokeAnimation
    /// 19g: nil leaves the colors of a line as they are. Only a saved preset has some.
    public var palette: KaraokeColorPalette?
    /// 19j: what else a saved preset brings. Nil for one that is only an animation, as they all were before.
    public var extras: KaraokePresetExtras?

    public var id: String { name }

    public init(name: String, fill: KaraokeTagStyle? = nil, animation: KaraokeAnimation, palette: KaraokeColorPalette? = nil, extras: KaraokePresetExtras? = nil) {
        (self.name, self.fill, self.animation, self.palette) = (name, fill, animation, palette)
        self.extras = extras?.isEmpty == false ? extras : nil
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try c.decode(String.self, forKey: .name), fill: try? c.decodeIfPresent(KaraokeTagStyle.self, forKey: .fill),
            animation: (try? c.decodeIfPresent(KaraokeAnimation.self, forKey: .animation)) ?? .none,
            palette: try? c.decodeIfPresent(KaraokeColorPalette.self, forKey: .palette), extras: try? c.decodeIfPresent(KaraokePresetExtras.self, forKey: .extras)
        )
    }

    /// Whether a line looks as this preset leaves it. 19q: or as it left lines before its shapes took turns.
    public func matches(fill: KaraokeTagStyle, animation: KaraokeAnimation) -> Bool {
        (self.animation == animation || self.animation.before19q == animation) && (self.fill ?? fill) == fill
    }

    // MARK: The ones of the app

    /// One effect each.
    public static let singles: [KaraokeAnimationPreset] = [
        .line("Soft Fade", .fade), .line("Focus Pull", .blur), .line("Tracking Expand", .tracking), .line("Scale Pop-In", .scale),
        .line("Slide In and Out", .slide), .line("Curtain Wipe", .wipe), .beat("Scale Pulse", .pop), .beat("Glow Surge", .glow),
        .beat("Color Flash", .flash), .beat("Letter Breathe", .breathe), .beat("Gentle Tilt", .tilt), .beat("Dim Unsung", .dimUnsung),
        .beat("Fade Sung", .fadeSung), .beat("Syllable Hop", .hop),
        // 19g
        .line("Letter Stagger", .splitCharStagger), .line("Flip Open", .flip3D), .line("Drop & Settle", .dropBounce),
        .line("Typewriter", .typewriterReveal), .line("Diagonal Wipe", .diagonalWipe), .line("Meet in the Middle", .splitHalfConverge),
        .beat("Elastic Squash", .elasticSquashStretch), .beat("Shake", .shakeJitter), .beat("3D Spin", .spin3D),
        .beat("Afterimage", .ghostAfterimage), .beat("Rainbow", .rainbowHueCycle),
        // 19h
        .line("Lean & Snap", .shearSkewSlide), .line("Mirror", .mirrorReflection), .line("Scatter", .scatterAssemble), .line("Zoom Slam", .zoomOutSlam),
        .line("Accordion", .elasticAccordion), .line("Blur Dissolve", .blurDissolveExit), .line("Center Curtain", .curtainSplitCenter),
        .line("Blinds", .blindsVenetian), .line("Carousel", .carouselArc3D), .line("Vortex", .tornadoVortex), .line("Freeze & Shatter", .freezeShatter),
        .line("VHS Tracking", .vhsTrackingWarp), .line("Film Burn", .filmBurnFlicker), .line("Mosaic", .mosaicTileReveal),
        .beat("Wave Ripple", .waveRipple), .beat("Pendulum", .pendulumSwing), .beat("Heartbeat", .heartbeatDoublePulse), .beat("Glitch Slice", .glitchSlice),
        .beat("Ink Bleed", .inkBleedBloom), .beat("Strobe", .strobeFlash), .beat("Jump & Hold", .typeJumpHold), .beat("Echo Ribbon", .motionEchoRibbon),
        .beat("Rubber Band", .rubberBandStretch), .beat("Jello", .wobbleJello), .beat("Split Snap", .verticalSplitSnap),
        // 19i
        .line("Split Curtain", .centerOutSplitCurtain), .line("Katana Slash", .diagonalKatanaSlash), .line("Four Slats", .venetianBlinds),
        .line("Iris", .irisCircleExpand), .line("Spotlight Pass", .movingSpotlightWindow), .line("Whip Pan", .whipPanBlur), .line("Shatter", .shatterScatterOut),
        .line("Curtain Drop", .gravityCurtainDrop), .line("Smoke", .smokeMistEvaporate), .line("Glitch Tear", .glitchTearSnapOut),
        .line("Page Turn", .pageTurnFold3D), .line("Chromatic Split", .chromaticSplitExit), .line("Cartwheel Drop", .cartwheelDrop360),
        .line("Somersault Drop", .somersaultDrop360), .line("Spiral Drop", .spiralDrop360), .line("360 Line Drop", .lineDrop360),
    ]

    /// Several effects that go well together.
    public static let combos: [KaraokeAnimationPreset] = {
        let usual = KaraokeEffectAmount()
        return [
            KaraokeAnimationPreset(name: "Classic Sweep", fill: .kf, animation: KaraokeAnimation(entrances: [.fade: usual], exits: [.fade: usual])),
            KaraokeAnimationPreset(name: "Neon Glow Pulse", fill: .kf, animation: KaraokeAnimation(
                entrances: [.fade: usual, .blur: usual], exits: [.fade: usual],
                beats: [.glow: KaraokeEffectAmount(intensity: 1.25), .pop: KaraokeEffectAmount(intensity: 0.5)]
            )),
            KaraokeAnimationPreset(name: "Pop & Hop", fill: .k, animation: KaraokeAnimation(
                entrances: [.fade: usual, .scale: usual], exits: [.fade: usual], beats: [.pop: usual, .hop: usual]
            )),
            KaraokeAnimationPreset(name: "Slide & Curtain Wipe", fill: .kf, animation: KaraokeAnimation(
                entrances: [.slide: usual, .wipe: usual], exits: [.slide: usual, .wipe: usual]
            )),
            KaraokeAnimationPreset(name: "Shonen Flash", fill: .k, animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 1.5, speed: 1.5), .fade: KaraokeEffectAmount(speed: 2)],
                exits: [.fade: KaraokeEffectAmount(speed: 2)],
                beats: [.flash: usual, .pop: KaraokeEffectAmount(intensity: 1.5, speed: 1.5), .glow: usual]
            )),
            KaraokeAnimationPreset(name: "Soft Whisper", fill: .kf, animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(speed: 0.5), .tracking: usual], exits: [.fade: KaraokeEffectAmount(speed: 0.5), .blur: usual],
                beats: [.dimUnsung: usual, .breathe: KaraokeEffectAmount(intensity: 0.5)]
            )),
        ]
    }()

    /// 19g: the gallery first. The ones of `19d-2` stay, because lines and settings name them.
    public static let builtIn = curated + combos + singles

    /// The combos to choose from. A saved one with the name of another replaces it.
    public static func choices(saved: [KaraokeAnimationPreset]) -> [KaraokeAnimationPreset] {
        let names = Set(saved.map(\.name))
        return builtIn.filter { !names.contains($0.name) } + saved
    }

    /// `Pop & Hop Copy`, then `Pop & Hop Copy 2`.
    public static func copyName(of name: String, taken: Set<String>) -> String {
        var copy = "\(name) Copy", number = 2
        while taken.contains(copy) { (copy, number) = ("\(name) Copy \(number)", number + 1) }
        return copy
    }

    private static func line(_ name: String, _ effect: KaraokeLineEffect) -> Self {
        Self(name: name, animation: KaraokeAnimation(entrances: [effect: KaraokeEffectAmount()], exits: [effect: KaraokeEffectAmount()]))
    }

    private static func beat(_ name: String, _ effect: KaraokeBeatEffect) -> Self {
        Self(name: name, animation: KaraokeAnimation(beats: [effect: KaraokeEffectAmount()]))
    }
}
