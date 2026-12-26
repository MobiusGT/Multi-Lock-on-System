import CoreGraphics
import Foundation

// MARK: - 19g The gallery

/// What a curated preset feels like. The gallery has a filter for each.
public enum KaraokePresetCategory: String, CaseIterable, Codable, Sendable {
    case cleanBroadcast, magicalGirl, shonenAction, neonCyber, romancePetals, retroPop, perspective3D, minimalist
    // 19h
    case popOffFall, gradientsHollow
    // 19i
    case wholeLine, asymmetricCinema
    // 19l
    case mechaSciFi, battleShonen, monsterTamer, magicalTransformation, isekaiFantasy, idolStage, sliceOfLife, darkFantasy, samuraiManga, retroOVA
    // 19n
    case signatureKinetics, multiGhost, mistAndEmblems, lineHandoffs, flowingGradients
    // 19w
    case foodAndTreats, animalsAndTracks
    // 19r
    case bounceImpacts, butterflyDrops, fullTurnDrops
    case mechaFields, auraAndInk, epicSweeps, cinematicCuts
    // 19u
    case elementalForces, creativeSignatures, stageTransitions
    // 19x
    case musicAndInstruments, festivalMatsuri, spaceSkyWeather, gamingArcadeTabletop
    case guideMovements
    // 20e
    case lineScenes
    // 20f
    case twoLineHandoffs
    // 20g
    case guideTrails
    // 20h
    case guidePacks
    // 20i
    case stylizedGuides
    // 20j
    case sungEffectsPack
    // 20k
    case stylizedSungFX
    // 20l
    case transitionPack
    // 20m
    case stylizedTransitions

    public var title: String {
        switch self {
        case .cleanBroadcast: "Clean Broadcast"
        case .magicalGirl: "Magical Girl"
        case .shonenAction: "Shonen Action"
        case .neonCyber: "Neon & Cyber"
        case .romancePetals: "Romance & Petals"
        case .retroPop: "Retro Pop"
        case .perspective3D: "3D Perspective"
        case .minimalist: "Minimalist"
        case .popOffFall: "Pop-Off & Fall"
        case .gradientsHollow: "Gradients & Hollow Glow"
        case .wholeLine: "Whole-Line Choreography & Dual-Row"
        case .asymmetricCinema: "Asymmetric Cinema"
        case .mechaSciFi: "Mecha & Sci-Fi"
        case .battleShonen: "Battle Shonen & Martial Arts"
        case .monsterTamer: "Monster Tamer & Adventure"
        case .magicalTransformation: "Magical Girl Transformation"
        case .isekaiFantasy: "Isekai & Fantasy RPG"
        case .idolStage: "Idol & Stage Live"
        case .sliceOfLife: "Slice of Life & Romance"
        case .darkFantasy: "Dark Fantasy & Supernatural"
        case .samuraiManga: "Samurai & Manga"
        case .retroOVA: "Retro OVA & City Pop"
        case .signatureKinetics: "Signature Kinetics"
        case .multiGhost: "Multi-Ghost & Auras"
        case .mistAndEmblems: "Mist, Dust & Emblems"
        case .lineHandoffs: "Line Handoffs & Transitions"
        case .flowingGradients: "Flowing & Synced Gradients"
        case .foodAndTreats: "Food & Culinary"
        case .animalsAndTracks: "Animals & Guide Tracks"
        case .bounceImpacts: "Bounce Impacts"
        case .butterflyDrops: "Butterfly Flutter-Drops"
        case .fullTurnDrops: "360° Rotate-Downs"
        case .mechaFields: "Mecha & Cyber Fields"
        case .auraAndInk: "Power Auras & Anime Ink"
        case .epicSweeps: "Energy & Elemental Sweeps"
        case .cinematicCuts: "Cinematic Cuts"
        case .elementalForces: "Elemental Suite"
        case .creativeSignatures: "Balloons & Creative FX"
        case .stageTransitions: "Stagecraft Transitions"
        case .musicAndInstruments: "Music & Instruments"
        case .festivalMatsuri: "Festival & Matsuri"
        case .spaceSkyWeather: "Space, Sky & Weather"
        case .gamingArcadeTabletop: "Gaming & Tabletop"
        case .guideMovements: "Guide Movements"
        case .lineScenes: "Line Scenes"
        case .twoLineHandoffs: "Two-Line Handoffs"
        case .guideTrails: "Guide Trails"
        case .guidePacks: "Guide Packs"
        case .stylizedGuides: "Stylized Guides"
        case .sungEffectsPack: "Sung FX Pack"
        case .stylizedSungFX: "Stylized Sung FX"
        case .transitionPack: "Transitions Pack"
        case .stylizedTransitions: "Stylized Transitions"
        }
    }

    /// 19l: the ones for a genre of anime, which the gallery shows as a group of their own.
    public static let genres: [KaraokePresetCategory] = [
        .mechaSciFi, .battleShonen, .monsterTamer, .magicalTransformation, .isekaiFantasy, .idolStage, .sliceOfLife, .darkFantasy, .samuraiManga, .retroOVA,
    ]

    /// 19n: the ones with signature effects, another group of the gallery.
    public static let signatures: [KaraokePresetCategory] = [.signatureKinetics, .multiGhost, .mistAndEmblems, .lineHandoffs, .flowingGradients]

    /// 19w: Food & Animal bounce guides, guide tracks and impact FX.
    public static let foodAndAnimals: [KaraokePresetCategory] = [.foodAndTreats, .animalsAndTracks]

    /// 19r: guides that set something off, butterflies, and texts that turn as they fall.
    public static let impactsAndDrops: [KaraokePresetCategory] = [.bounceImpacts, .butterflyDrops, .fullTurnDrops]

    public static let iconic: [KaraokePresetCategory] = [.mechaFields, .auraAndInk, .epicSweeps, .cinematicCuts]

    /// 19u: elements, balloons, seven creative effects, and what a stage can do with a line.
    public static let elementsAndStage: [KaraokePresetCategory] = [.elementalForces, .creativeSignatures, .stageTransitions]

    /// 19x: Music, Japanese Festival/Matsuri, Space/Sky/Weather, and Gaming/Tabletop bounce guides & FX.
    public static let themedPacks: [KaraokePresetCategory] = [.musicAndInstruments, .festivalMatsuri, .spaceSkyWeather, .gamingArcadeTabletop]

    public var presets: [KaraokeAnimationPreset] { Self.shelves[self] ?? [] }

    /// 19q: their shapes take turns.
    private static let shelves = Dictionary(uniqueKeysWithValues: allCases.map { category in
        let own: [KaraokeAnimationPreset]
        if category == .guideMovements {
            own = KaraokeAnimationPreset.guideMovements
        } else if category == .lineScenes {
            own = KaraokeAnimationPreset.lineScenes
        } else if category == .twoLineHandoffs {
            own = KaraokeAnimationPreset.twoLineHandoffs
        } else if category == .guideTrails {
            own = KaraokeAnimationPreset.guideTrails
        } else if category == .guidePacks {
            own = KaraokeAnimationPreset.guidePacks
        } else if category == .stylizedGuides {
            own = KaraokeAnimationPreset.stylizedGuides
        } else if category == .sungEffectsPack {
            own = KaraokeAnimationPreset.sungEffectsPack
        } else if category == .stylizedSungFX {
            own = KaraokeAnimationPreset.stylizedSungFX
        } else if category == .transitionPack {
            own = KaraokeAnimationPreset.transitionPack
        } else if category == .stylizedTransitions {
            own = KaraokeAnimationPreset.stylizedTransitions
        } else {
            let early = KaraokeAnimationPreset.gallery[category] ?? KaraokeAnimationPreset.choreographed[category] ?? KaraokeAnimationPreset.animeGenres[category]
            let guides = KaraokeAnimationPreset.signature[category] ?? KaraokeAnimationPreset.foodAndAnimals[category] ?? KaraokeAnimationPreset.impactsAndDrops[category]
            own = early ?? guides ?? KaraokeAnimationPreset.iconicPresets[category] ?? KaraokeAnimationPreset.elementalCreative[category] ?? KaraokeAnimationPreset.themedPacks[category] ?? []
        }
        return (category, own.map { preset in
            var preset = preset
            preset.animation = preset.animation.varied
            return preset
        })
    })

    /// Nil for a preset that is not one of the gallery.
    public init?(of name: String) {
        guard let category = Self.allCases.first(where: { $0.presets.contains { $0.name == name } }) else { return nil }
        self = category
    }
}

/// How much a player has to draw for a line.
public enum KaraokeComplexity: String, CaseIterable, Codable, Sendable {
    case light, medium, heavy

    /// A Medium preset has at most this many events on a usual line.
    public static let mediumLimit = 80

    public var title: String {
        switch self {
        case .light: "Light"
        case .medium: "Medium"
        case .heavy: "Heavy FX"
        }
    }

    /// - Parameters:
    ///   - hasShapes: Particles, or shapes behind the text.
    ///   - hasManyClips: 19h: many clips that move cost more than their number says.
    public init(events: Int, hasShapes: Bool, hasManyClips: Bool = false) {
        self = events > Self.mediumLimit || hasManyClips ? .heavy : events <= 2 && !hasShapes ? .light : .medium
    }
}

extension KaraokeAnimation {
    /// The events of a usual line: 12 syllables in 3 seconds, without a glow.
    public func usualEventCount(fill: KaraokeTagStyle) -> Int {
        let syllables = KaraokeTimedText.timeline((0..<12).map { _ in ("la", 20) }, leadCs: 30, totalCs: 300)
        let pieces = syllables.enumerated().map { place, syllable in
            KaraokeLineLayout.Piece(text: syllable.text, startCs: syllable.startCs, endCs: syllable.endCs, center: CGPoint(x: 630 + 60 * place, y: 1_000), length: 48)
        }
        let box = CGRect(x: 606, y: 974, width: 708, height: 52), layout = KaraokeLineLayout(pieces: pieces, box: box, rows: [box])
        let animator = KaraokeLineAnimator(animation: self, fill: fill, durationCs: 300, box: box, canvas: CGSize(width: 1_920, height: 1_080), fontSize: 52, seed: 1)
        let look = KaraokeLineAnimator.Look(colors: KaraokeLineAnimator.colors(sung: "", next: "", outline: "", glow: ""), outline: 2.5, shadow: 1, blur: 0, layer: 0)
        return animator.events(syllables, layout: layout, anchor: .init(point: CGPoint(x: 960, y: 1_026), isFixed: false), looks: [look]).reduce(0) { $0 + $1.count }
    }

    public func complexity(fill: KaraokeTagStyle) -> KaraokeComplexity {
        let cutsLetters = gradient?.mode == .vertical && popOff?.granularity == .singleCharacter
        return KaraokeComplexity(
            events: usualEventCount(fill: fill), hasShapes: particles != nil || backdrop != nil || scene != nil || signatures.contains(where: \.kind.hasShapes) || !foodAnimalFX.isEmpty || !thematicFX.isEmpty || !sungFX.isEmpty || (fillEffect == .bouncingBallGuide && (guideMotion?.trackKind.isActive == true || guideMotion?.impact.isActive == true || guideMotion?.flutterDrop != nil)), hasManyClips: cutsLetters || beats[.glitchSlice] != nil
        )
    }
}

extension KaraokeAnimationPreset {
    /// A preset without a fill of its own counts with a sweep.
    public var complexity: KaraokeComplexity { animation.complexity(fill: fill ?? .kf) }

    /// All of them, in the order of their categories.
    public static let curated: [KaraokeAnimationPreset] = KaraokePresetCategory.allCases.flatMap(\.presets)

    fileprivate static let gallery: [KaraokePresetCategory: [KaraokeAnimationPreset]] = {
        typealias Amount = KaraokeEffectAmount
        func amount(_ intensity: Double = 1, speed: Double = 1) -> Amount { Amount(intensity: intensity, speed: speed) }
        func preset(
            _ name: String, _ mode: KaraokeFillMode, in entrances: [KaraokeLineEffect: Amount] = [:], out exits: [KaraokeLineEffect: Amount] = [:],
            beats: [KaraokeBeatEffect: Amount] = [:], _ particles: KaraokeParticleLayer? = nil, gradient: KaraokeGradientConfig? = nil,
            pop: PopReturnVariant? = nil, outline: GlowOutlineVariant? = nil, falls: PopOffFallConfig? = nil, behind: BehindSyllableBackdrop? = nil
        ) -> KaraokeAnimationPreset {
            KaraokeAnimationPreset(name: name, fill: mode.tag, animation: KaraokeAnimation(
                entrances: entrances, exits: exits, beats: beats, fillEffect: mode.effect, particles: particles, gradient: gradient,
                popReturn: pop.map { KaraokeVariant($0) }, glowOutline: outline.map { KaraokeVariant($0) }, popOff: falls, backdrop: behind
            ))
        }
        func shapes(
            _ shape: KaraokeParticleShape, _ path: KaraokeParticlePath, _ density: Double, scale: Double = 1, _ primary: String, _ accent: String
        ) -> KaraokeParticleLayer {
            KaraokeParticleLayer(shape: shape, path: path, density: density, scale: scale, primaryHex: primary, accentHex: accent)
        }
        func shape(
            _ shape: KaraokeBackdropShape, _ variant: BackdropPopVariant, scale: Double = 1, opacity: Double = 0.7, speed: Double = 1, _ primary: String, _ accent: String
        ) -> BehindSyllableBackdrop {
            BehindSyllableBackdrop(shape: shape, variant: variant, scale: scale, opacity: opacity, speed: speed, primaryHex: primary, accentHex: accent)
        }
        func fall(_ structure: PopOffStructure, _ granularity: DetachGranularity, _ physics: PopOffPhysics, _ amount: Amount = Amount()) -> PopOffFallConfig {
            PopOffFallConfig(structure: structure, granularity: granularity, physics: physics, amount: amount)
        }
        func colors(_ palette: KaraokeGradientPalette, _ mode: GradientMode, _ target: GradientTarget = .fill, isUltra: Bool = false) -> KaraokeGradientConfig {
            KaraokeGradientConfig(palette, target: target, mode: mode, isUltra: isUltra)
        }
        let usual = Amount(), soft: [KaraokeLineEffect: Amount] = [.fade: amount(speed: 0.7)], fades: [KaraokeLineEffect: Amount] = [.fade: usual], quick: [KaraokeLineEffect: Amount] = [.fade: amount(speed: 2)]
        return [
            .cleanBroadcast: [
                preset("Classic Smooth Sweep", .smoothSweep, in: [.fade: amount(speed: 0.8)], out: [.fade: amount(speed: 0.8)]),
                preset("Crisp Outline Lead", .outlineLead, in: [.fade: amount(speed: 2)], out: [.fade: amount(speed: 2)]),
                preset("Soft Broadcast Fade", .smoothSweep, in: [.fade: amount(speed: 0.6), .blur: amount(0.5)], out: [.fade: amount(speed: 0.6), .blur: amount(0.5)]),
                preset("Dual-Tone Minimal", .instant, in: [.fade: amount(speed: 3)], out: [.fade: amount(speed: 3)]),
                // 19h
                preset("Center-Out Broadcast", .centerOutWipe, in: soft, out: soft),
                preset("Sing-Along Ball", .bouncingBallGuide, in: fades, out: fades),
                preset("Glossy Title", .glossLightSweep, in: fades, out: fades),
                preset("Underline Guide", .smoothSweep, in: fades, out: fades, behind: shape(.underlineBar, .glowingUnderlineBar, "#5EC8FF", "#FFFFFF")),
                preset("Dreamy Ending", .smoothSweep, in: [.blurDissolveExit: usual], out: [.blurDissolveExit: usual]),
                preset("Stage Curtain Opening", .smoothSweep, in: [.curtainSplitCenter: usual], out: [.curtainSplitCenter: usual]),
            ],
            .magicalGirl: [
                preset("Starlight Trail", .smoothSweep, in: [.fade: usual], out: [.fade: usual], beats: [.glow: amount(0.5), .flash: amount(0.6)],
                       shapes(.sparkle, .syllableTrail, 0.6, "#FFE9A8", "#FFFFFF")),
                preset("Prism Sparkle Burst", .instant, in: [.fade: usual, .scale: usual], out: [.fade: usual], beats: [.pop: amount(0.8), .flash: amount(0.6)],
                       shapes(.star, .radialBurst, 0.75, "#FF9CEB", "#9CE8FF")),
                preset("Dreamy Heart Float", .smoothSweep, in: [.fade: amount(speed: 0.6), .tracking: amount(0.5)], out: [.fade: amount(speed: 0.6)],
                       beats: [.breathe: amount(0.5)], shapes(.heart, .risingFloat, 0.5, "#FF8FB8", "#FFD1E3")),
                preset("Ribbon Twinkle", .smoothSweep, in: [.fade: usual, .slide: amount(0.6)], out: [.fade: usual], beats: [.tilt: amount(0.5)],
                       shapes(.sparkle, .sineRibbon, 1, scale: 0.8, "#FFF4C2", "#FFB3E6")),
                preset("Crystal Halo", .dualLayerGlow, in: [.fade: usual, .blur: usual], out: [.fade: usual, .blur: amount(0.5)], beats: [:],
                       shapes(.diamond, .twinkleHalo, 0.6, scale: 0.8, "#BFEFFF", "#FFFFFF")),
                // 19h
                preset("Butterfly Garden", .smoothSweep, in: fades, out: fades, beats: [.breathe: amount(0.5)], shapes(.butterfly, .risingFloat, 0.5, "#B79CFF", "#FFC2EC")),
                preset("Moonlight Wish", .smoothSweep, in: soft, out: soft, beats: [.glow: amount(0.5)], shapes(.crescentMoon, .twinkleHalo, 0.4, "#FFF1B8", "#C9D6FF")),
                preset("Frozen Palace", .instant, in: [.fade: usual, .blur: usual], out: fades, shapes(.snowflake, .twinkleHalo, 0.5, "#DDF3FF", "#FFFFFF"),
                       gradient: colors(.ice, .horizontalPerSyllable), pop: .popGlowHalo),
                preset("Star Stamp", .instant, in: fades, out: fades, pop: .crispScalePop, behind: shape(.star, .solidStampPop, scale: 1.2, "#FFD75E", "#FF9CEB")),
                preset("Twirling Star Bloom", .smoothSweep, in: fades, out: fades, behind: shape(.sparkle, .rotatingShapeBloom, scale: 1.6, opacity: 0.8, "#FFB3E6", "#FFF4C2")),
                preset("Magic Circle", .instant, in: fades, out: fades, beats: [.flash: amount(0.6)], shapes(.sparkle, .radialBurst, 0.4, scale: 0.8, "#FFE9A8", "#FFFFFF"),
                       behind: shape(.hollowRing, .preSyllableAnticipation, "#FF9CEB", "#9CE8FF")),
                preset("Fairy Fireworks", .instant, in: fades, out: fades, beats: [.pop: amount(0.6)], shapes(.star, .fireworksBurst, 0.8, scale: 0.7, "#FFE27A", "#FF9CEB")),
            ],
            .shonenAction: [
                preset("Impact Pop & Shake", .instant, in: [.scale: amount(1.5, speed: 1.5), .fade: amount(speed: 2)], out: [.fade: amount(speed: 2)],
                       beats: [.pop: amount(1.3, speed: 1.5), .shakeJitter: usual]),
                preset("Ember Surge", .smoothSweep, in: [.fade: usual], out: [.fade: usual, .blur: amount(0.5)], beats: [.glow: amount(1.25), .flash: amount(0.5)],
                       shapes(.ember, .risingFloat, 0.8, scale: 0.8, "#FF8A3C", "#FFD75E")),
                preset("Lightning Strike", .instant, in: [.diagonalWipe: amount(speed: 2)], out: [.fade: amount(speed: 2)],
                       beats: [.flash: amount(1.5, speed: 1.5), .shakeJitter: amount(0.75)], shapes(.lightning, .radialBurst, 0.5, scale: 1.1, "#FFF36B", "#7FD4FF")),
                preset("Kinetic Drop Bounce", .instant, in: [.dropBounce: usual, .fade: amount(speed: 2)], out: [.fade: amount(speed: 2)],
                       beats: [.hop: usual, .elasticSquashStretch: amount(0.75)]),
                preset("Afterimage Dash", .instant, in: [.slide: amount(1.5, speed: 1.5), .fade: amount(speed: 2)], out: [.slide: amount(1.5, speed: 1.5), .fade: amount(speed: 2)],
                       beats: [.ghostAfterimage: usual, .pop: amount(0.5)]),
                // 19h
                preset("Title Card Slam", .instant, in: [.zoomOutSlam: usual], out: quick, pop: .popWhiteBorderFlash),
                preset("Speed Skew", .instant, in: [.shearSkewSlide: usual, .fade: amount(speed: 2)], out: [.shearSkewSlide: usual, .fade: amount(speed: 2)], beats: [.typeJumpHold: usual]),
                preset("Shockwave Hit", .instant, in: quick, out: quick, pop: .crispScalePop, behind: shape(.hollowRing, .doubleRingShockwave, opacity: 0.9, "#FFD75E", "#FFFFFF")),
                preset("Flame Aura", .smoothSweep, in: fades, out: fades, beats: [.glow: usual], behind: shape(.flameWisp, .auraFlameBackdrop, opacity: 0.6, "#FF7A2E", "#FFD75E")),
                preset("Comic Impact", .halftonePopFill, in: [.scale: amount(1.5, speed: 1.5), .fade: amount(speed: 2)], out: quick, pop: .squashPop),
                preset("Shattered Ice", .instant, in: quick, out: [.freezeShatter: usual], beats: [.flash: amount(0.75)]),
                preset("Ink Slash", .instant, in: quick, out: quick, pop: .tiltPop, behind: shape(.brushstroke, .brushstrokeWipe, opacity: 0.85, "#C8102E", "#141414")),
                preset("Comet Rush", .instant, in: [.slide: amount(1.2, speed: 1.5), .fade: amount(speed: 2)], out: quick, beats: [.motionEchoRibbon: usual],
                       shapes(.sparkle, .cometStreak, 1, scale: 1.1, "#9CE8FF", "#FFFFFF")),
            ],
            .neonCyber: [
                preset("Cyber Glow Sweep", .dualLayerGlow, in: [.wipe: usual], out: [.wipe: usual], beats: [.glow: amount(0.75), .flash: amount(0.6)]),
                preset("Neon Diamond Orbit", .smoothSweep, in: [.fade: usual], out: [.fade: usual], beats: [.glow: amount(0.75), .flash: amount(0.6)],
                       shapes(.diamond, .orbitingAura, 0.7, scale: 0.7, "#3CF2FF", "#FF4FD8")),
                preset("Glitch Jitter", .instant, in: [.typewriterReveal: amount(speed: 2)], out: [.typewriterReveal: amount(speed: 3)],
                       beats: [.shakeJitter: amount(1.25, speed: 1.5), .flash: amount(0.75, speed: 1.5)]),
                preset("Hologram 3D Flip", .smoothSweep, in: [.flip3D: usual, .fade: usual], out: [.flip3D: usual, .fade: usual],
                       beats: [.glow: amount(0.75), .flash: amount(0.6), .dimUnsung: amount(0.75)]),
                preset("Synthwave Gradient", .verticalGradient, in: [.slide: amount(0.75), .fade: usual], out: [.fade: usual], beats: [.glow: amount(0.5), .flash: amount(0.4)]),
                // 19h
                preset("VHS Rewind", .chromaticSplitSweep, in: [.vhsTrackingWarp: usual], out: [.vhsTrackingWarp: usual]),
                preset("Glitch Slicer", .instant, in: quick, out: quick, beats: [.glitchSlice: usual, .flash: amount(0.5, speed: 2)]),
                preset("Neon Tube Sign", .dualBorderNeonTube, in: fades, out: fades),
                preset("Laser Scanner", .laserScanline, in: quick, out: fades),
                preset("Matrix Cascade", .instant, in: [.typewriterReveal: amount(speed: 2)], out: fades, beats: [.dimUnsung: amount(0.75)],
                       shapes(.pixelSquare, .matrixRain, 0.6, scale: 0.8, "#39FF88", "#C2FFD9")),
                preset("Strobe Drop", .instant, in: [.zoomOutSlam: amount(1.2, speed: 1.25)], out: quick, beats: [.strobeFlash: usual, .heartbeatDoublePulse: amount(0.6)]),
                preset("Equalizer Pulse", .smoothSweep, in: fades, out: fades, behind: shape(.pixelSquare, .equalizerBars, opacity: 0.6, "#3CF2FF", "#FF4FD8")),
                preset("Hex Grid", .instant, in: fades, out: fades, beats: [.flash: amount(0.5)], behind: shape(.hexagon, .popAndHold, scale: 0.9, opacity: 0.35, "#3CF2FF", "#8A5CFF")),
                preset("Chromatic Echo", .chromaticSplitSweep, in: fades, out: fades, beats: [.motionEchoRibbon: amount(0.8)]),
                preset("Split Signal", .instant, in: [.blindsVenetian: usual], out: [.blindsVenetian: usual], beats: [.verticalSplitSnap: usual]),
            ],
            .romancePetals: [
                preset("Falling Sakura", .smoothSweep, in: [.fade: amount(speed: 0.7)], out: [.fade: amount(speed: 0.7)], beats: [.breathe: amount(0.4)],
                       shapes(.sakuraPetal, .fallingDrift, 0.7, "#FFB7D5", "#FFE3EF")),
                preset("Gentle Bokeh Drift", .smoothSweep, in: [.fade: amount(speed: 0.6), .blur: amount(0.75)], out: [.fade: amount(speed: 0.6)], beats: [:],
                       shapes(.bokeh, .risingFloat, 0.4, scale: 1.6, "#FFE0A8", "#FFC2D9")),
                preset("Soft Feather Float", .smoothSweep, in: [.fade: amount(speed: 0.6)], out: [.fade: amount(speed: 0.6)], beats: [.tilt: amount(0.5)],
                       shapes(.feather, .fallingDrift, 0.5, scale: 1.1, "#FFFFFF", "#DCE9FF")),
                preset("Warm Heartbeat", .instant, in: [.fade: usual], out: [.fade: usual], beats: [.pop: amount(0.75, speed: 1.5), .elasticSquashStretch: amount(0.4)],
                       shapes(.heart, .radialBurst, 0.25, scale: 0.8, "#FF6B81", "#FFB3C1")),
                preset("Sunset Vertical Gradient", .verticalGradient, in: [.fade: amount(speed: 0.7), .tracking: amount(0.5)], out: [.fade: amount(speed: 0.7)]),
                // 19h
                preset("Rainy Window", .smoothSweep, in: [.blurDissolveExit: amount(0.75)], out: [.blurDissolveExit: amount(0.75)],
                       shapes(.raindrop, .fallingDrift, 0.6, scale: 0.7, "#9CC8FF", "#DCEBFF")),
                preset("Watercolor Bloom", .liquidFill, in: soft, out: soft, beats: [.inkBleedBloom: usual]),
                preset("Calligraphy Letter", .calligraphyBrushReveal, in: soft, out: soft),
                preset("Lakeside Mirror", .smoothSweep, in: [.mirrorReflection: usual, .fade: amount(speed: 0.7)], out: [.mirrorReflection: usual, .fade: amount(speed: 0.7)]),
                preset("First Snow", .smoothSweep, in: soft, out: soft, shapes(.snowflake, .snowfallDrift, 0.7, "#FFFFFF", "#CFE6FF")),
                preset("Candle Flicker", .smoothSweep, in: [.filmBurnFlicker: amount(0.8)], out: fades, shapes(.flameWisp, .risingFloat, 0.4, scale: 0.8, "#FFB45A", "#FFE9A8")),
            ],
            .retroPop: [
                preset("Elastic Arcade Hop", .instant, in: [.scale: usual, .fade: usual], out: [.fade: usual], beats: [.elasticSquashStretch: usual, .hop: amount(0.8)]),
                preset("Confetti Party", .instant, in: [.dropBounce: amount(0.8), .fade: usual], out: [.fade: usual], beats: [.hop: amount(0.6)],
                       shapes(.confetti, .fallingDrift, 1, "#FFD23F", "#3BCEAC")),
                preset("Bubble Pop", .instant, in: [.scale: usual, .fade: usual], out: [.fade: usual], beats: [.pop: usual],
                       shapes(.bubble, .risingFloat, 0.6, scale: 1.1, "#9CE8FF", "#FFC2F0")),
                preset("Rainbow Wave", .instant, in: [.splitCharStagger: usual], out: [.fade: usual], beats: [.rainbowHueCycle: usual, .hop: amount(0.6)]),
                // 19h
                preset("Vintage Film", .smoothSweep, in: [.filmBurnFlicker: usual], out: [.filmBurnFlicker: usual]),
                preset("Jelly Wobble", .instant, in: [.elasticAccordion: usual], out: fades, beats: [.wobbleJello: usual]),
                preset("Rubber Stretch", .instant, in: [.scale: usual, .fade: usual], out: fades, beats: [.rubberBandStretch: usual]),
                preset("Swinging Sign", .instant, in: [.dropBounce: amount(0.8), .fade: usual], out: fades, beats: [.pendulumSwing: usual]),
                preset("Pixel Arcade", .instant, in: [.typewriterReveal: amount(speed: 2)], out: quick, beats: [.typeJumpHold: usual],
                       shapes(.pixelSquare, .radialBurst, 0.5, scale: 0.8, "#FFD23F", "#FF5E8A")),
                preset("Letter Wave Party", .smoothSweep, in: fades, out: fades, beats: [.waveRipple: usual], gradient: colors(.rainbow, .perCharacterStep)),
                preset("Accordion Spring", .instant, in: [.elasticAccordion: usual], out: [.elasticAccordion: usual], pop: .elasticOvershoot),
                preset("Mosaic Tiles", .instant, in: [.mosaicTileReveal: usual], out: [.mosaicTileReveal: usual], pop: .crispScalePop),
                preset("Double Heartbeat", .instant, in: fades, out: fades, beats: [.heartbeatDoublePulse: usual], behind: shape(.heart, .solidStampPop, opacity: 0.45, "#FF6B81", "#FFB3C1")),
            ],
            .perspective3D: [
                preset("3D Card Flip", .instant, in: [.flip3D: usual, .fade: amount(speed: 1.5)], out: [.flip3D: usual, .fade: amount(speed: 1.5)], beats: [.flash: amount(0.5)]),
                preset("Spinning Lyric", .instant, in: [.fade: usual], out: [.fade: usual], beats: [.spin3D: usual]),
                preset("Perspective Curtain", .smoothSweep, in: [.flip3D: amount(speed: 0.8), .wipe: usual], out: [.fade: usual]),
                preset("Diagonal Stage Reveal", .smoothSweep, in: [.diagonalWipe: usual], out: [.diagonalWipe: usual]),
                // 19h
                preset("Carousel Ride", .instant, in: [.carouselArc3D: usual], out: [.carouselArc3D: usual], beats: [.flash: amount(0.5)]),
                preset("Tornado Twist", .instant, in: [.tornadoVortex: usual], out: [.tornadoVortex: usual], beats: [.pop: amount(0.75)]),
                preset("Scattered Letters", .smoothSweep, in: [.scatterAssemble: usual], out: [.scatterAssemble: usual]),
                preset("Zoom Tunnel", .instant, in: [.zoomOutSlam: usual], out: [.zoomOutSlam: usual], behind: shape(.hollowRing, .hollowExpandingRipple, opacity: 0.6, "#9CE8FF", "#FFFFFF")),
                preset("Tilted Stage Light", .smoothSweep, in: [.flip3D: usual, .fade: usual], out: fades, behind: shape(.underlineBar, .spotlightBeam, opacity: 0.9, "#FFF1B8", "#FFFFFF")),
                preset("Mirror Hall", .instant, in: [.mirrorReflection: usual, .flip3D: usual], out: [.mirrorReflection: usual, .fade: usual], beats: [.spin3D: amount(speed: 1.25)]),
            ],
            .minimalist: [
                preset("Typewriter Focus", .instant, in: [.typewriterReveal: usual], out: [.fade: usual], beats: [.dimUnsung: amount(0.6)]),
                preset("Split-Half Converge", .smoothSweep, in: [.splitHalfConverge: usual, .fade: usual], out: [.splitHalfConverge: usual, .fade: usual]),
                preset("Tracking Breathe", .smoothSweep, in: [.tracking: usual, .fade: usual], out: [.tracking: usual, .fade: usual], beats: [.breathe: amount(0.75)]),
                preset("Quiet Reverse Fade", .reverseFade, in: [.fade: amount(speed: 0.8)], out: [.fade: amount(speed: 0.8)]),
                // 19h
                preset("Spotlight Whisper", .spotlightCutout, in: soft, out: soft),
                preset("Venetian Blinds", .smoothSweep, in: [.blindsVenetian: usual], out: [.blindsVenetian: usual]),
                preset("Quiet Liquid", .liquidFill, in: soft, out: soft),
                preset("Glint Accent", .instant, in: fades, out: fades, behind: shape(.lensFlare, .lensFlareGlint, opacity: 0.9, "#FFFFFF", "#BFE9FF")),
                preset("Held Note", .smoothSweep, in: soft, out: soft, beats: [.typeJumpHold: amount(0.6)]),
                preset("Soft Ripple", .smoothSweep, in: soft, out: soft, behind: shape(.hollowRing, .hollowExpandingRipple, scale: 0.8, opacity: 0.4, speed: 0.8, "#FFFFFF", "#C8CDD3")),
            ],
            // 19h
            .popOffFall: [
                preset("Falling Letters", .smoothSweep, in: fades, out: fades, falls: fall(.twoLayerLeaveBehind, .singleCharacter, .gravityArcDrop)),
                preset("Letter Plunge", .smoothSweep, in: fades, out: fades, falls: fall(.twoLayerLeaveBehind, .singleCharacter, .straightPlunge)),
                preset("Autumn Wind", .smoothSweep, in: soft, out: soft, gradient: colors(.sunset, .horizontalLine), falls: fall(.twoLayerLeaveBehind, .singleCharacter, .windScatter)),
                preset("Shrinking Sparks", .instant, in: fades, out: fades, falls: fall(.twoLayerLeaveBehind, .multiCharacterChunk, .shrinkOutTumble)),
                preset("Flip & Fall", .instant, in: fades, out: fades, falls: fall(.twoLayerLeaveBehind, .wholeSyllable, .flip3DFall)),
                preset("Rising Steam", .smoothSweep, in: soft, out: soft, falls: fall(.twoLayerLeaveBehind, .singleCharacter, .floatUpEvaporate)),
                preset("Heavy Drop", .instant, in: quick, out: quick, pop: .crispScalePop, falls: fall(.twoLayerLeaveBehind, .multiCharacterChunk, .gravityArcDrop, amount(1.25))),
                preset("Echoing Fall", .smoothSweep, in: fades, out: fades, outline: .lingerPostSyllable, falls: fall(.twoLayerLeaveBehind, .wholeSyllable, .gravityArcDrop)),
                preset("Petal Shed", .smoothSweep, in: soft, out: soft, shapes(.sakuraPetal, .fallingDrift, 0.3, "#FFB7D5", "#FFE3EF"),
                       gradient: colors(.sakura, .perCharacterStep), falls: fall(.twoLayerLeaveBehind, .singleCharacter, .windScatter, amount(0.8, speed: 0.8))),
                preset("Neon Drop", .instant, in: fades, out: fades, beats: [.glow: amount(0.75)], gradient: colors(.neonCyber, .horizontalLine),
                       falls: fall(.twoLayerLeaveBehind, .wholeSyllable, .straightPlunge)),
                preset("Molten Letters", .instant, in: fades, out: fades, gradient: colors(.fire, .vertical), falls: fall(.twoLayerLeaveBehind, .singleCharacter, .straightPlunge)),
                preset("Crumbling Lyrics", .instant, in: fades, out: quick, falls: fall(.detachOnly, .singleCharacter, .gravityArcDrop)),
                preset("Trapdoor", .instant, in: fades, out: quick, falls: fall(.detachOnly, .wholeSyllable, .straightPlunge)),
                preset("Blown Away", .instant, in: fades, out: quick, falls: fall(.detachOnly, .multiCharacterChunk, .windScatter)),
                preset("Vanishing Tumble", .instant, in: fades, out: quick, falls: fall(.detachOnly, .wholeSyllable, .shrinkOutTumble)),
                preset("Domino Flip", .instant, in: fades, out: quick, falls: fall(.detachOnly, .singleCharacter, .flip3DFall)),
                preset("Departing Souls", .instant, in: soft, out: soft, falls: fall(.detachOnly, .singleCharacter, .floatUpEvaporate, amount(speed: 0.8))),
            ],
            .gradientsHollow: [
                preset("Sunset Horizon", .smoothSweep, in: fades, out: fades, gradient: colors(.sunset, .vertical)),
                preset("Neon Line", .smoothSweep, in: fades, out: fades, beats: [.glow: amount(0.5)], gradient: colors(.neonCyber, .horizontalLine)),
                preset("Pastel Mint Steps", .instant, in: fades, out: fades, gradient: colors(.pastelMint, .perCharacterStep), pop: .perCharacterWavePop),
                preset("Rainbow Outline", .smoothSweep, in: fades, out: fades, gradient: colors(.rainbow, .perCharacterStep, .outline)),
                preset("Ice Crystal", .smoothSweep, in: [.fade: usual, .blur: usual], out: fades, gradient: colors(.ice, .vertical, isUltra: true)),
                preset("Fire Core", .instant, in: fades, out: fades, gradient: KaraokeGradientConfig(
                    stops: KaraokeGradientPalette.fire.stops, outlineStops: ["#5A1200", "#A82A00"], target: .both, mode: .vertical
                )),
                preset("Sakura Syllables", .smoothSweep, in: soft, out: soft, gradient: colors(.sakura, .horizontalPerSyllable)),
                preset("Gold Plate", .glossLightSweep, in: fades, out: fades, gradient: colors(.gold, .vertical)),
                preset("Twilight Sky", .smoothSweep, in: soft, out: soft, gradient: KaraokeGradientConfig(
                    stops: KaraokeGradientPalette.twilight.stops, outlineStops: ["#5A2A45", "#1B1F5A"], target: .both, mode: .horizontalLine
                )),
                preset("Emerald Flow", .liquidFill, in: fades, out: fades, gradient: colors(.emerald, .horizontalPerSyllable)),
                preset("Crimson Edge", .smoothSweep, in: fades, out: fades, gradient: colors(.crimson, .vertical, .outline)),
                preset("Hologram Shift", .chromaticSplitSweep, in: fades, out: fades, gradient: colors(.hologram, .horizontalLine)),
                preset("Hollow Dissolve", .smoothSweep, in: fades, out: fades, outline: .softDissolveHollow),
                preset("Flare to Outline", .instant, in: fades, out: fades, outline: .flashFlareToHollow),
                preset("Pop to Hollow", .instant, in: fades, out: fades, outline: .popPlusHollow),
                preset("Neon Hollow Pulse", .instant, in: fades, out: fades, gradient: colors(.neonCyber, .horizontalLine, .outline), outline: .neonPulseHollow),
                preset("Lingering Outline", .smoothSweep, in: soft, out: soft, outline: .lingerPostSyllable),
                preset("Rainbow Hollow", .instant, in: fades, out: fades, gradient: colors(.rainbow, .horizontalLine, .both), outline: .flashFlareToHollow),
            ],
        ]
    }()
}

// MARK: - Colors

/// Colors for a line and its shapes under a name, all `#RRGGBB`.
public struct KaraokeColorPalette: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var sungHex: String
    public var nextHex: String
    public var outlineHex: String
    /// The shapes, and a glow if the line has one in the second color.
    public var particleHex: String
    public var accentHex: String

    public var id: String { name }

    public init(name: String, sung: String, next: String, outline: String, particle: String, accent: String) {
        (self.name, sungHex, nextHex, outlineHex, particleHex, accentHex) = (name, sung, next, outline, particle, accent)
    }

    /// What a line looks like now. Shapes that follow the colors of the line have those. The ones behind a syllable only count
    /// without any around it.
    public init(name: String = "", of style: KaraokeStyle, particles: KaraokeParticleLayer?, backdrop: BehindSyllableBackdrop? = nil) {
        let glow = style.hasGlow ? style.glowHex : style.primaryHex, shapes = particles.map { ($0.primaryHex, $0.accentHex) } ?? backdrop.map { ($0.primaryHex, $0.accentHex) }
        self.init(
            name: name, sung: style.primaryHex, next: style.secondaryHex, outline: style.outlineHex,
            particle: shapes.flatMap { $0.0.isEmpty ? nil : $0.0 } ?? style.primaryHex, accent: shapes.flatMap { $0.1.isEmpty ? nil : $0.1 } ?? glow
        )
    }

    /// Gives a line these colors. A line without a glow or without shapes gets none.
    public func color(_ style: KaraokeStyle) -> KaraokeStyle {
        var copy = style
        (copy.primaryHex, copy.secondaryHex, copy.outlineHex) = (sungHex, nextHex, outlineHex)
        if copy.hasGlow { copy.glowHex = accentHex }
        copy.animation = color(copy.animation)
        return copy
    }

    public func color(_ animation: KaraokeAnimation) -> KaraokeAnimation {
        var copy = animation
        copy.particles?.primaryHex = particleHex
        copy.particles?.accentHex = accentHex
        copy.backdrop?.primaryHex = particleHex
        copy.backdrop?.accentHex = accentHex
        return copy
    }

    /// The same for the Karaoke page, except for its animation.
    public func color(_ config: inout KaraokeRenderConfig) {
        (config.highlightColorHex, config.baseColorHex, config.outlineColorHex) = (sungHex, nextHex, outlineHex)
        if config.hasGlow { config.glowColorHex = accentHex }
    }

    /// Whether the colors are the same, whatever their name is.
    public func looks(like other: Self) -> Bool {
        func colors(_ palette: Self) -> [String] {
            [palette.sungHex, palette.nextHex, palette.outlineHex, palette.particleHex, palette.accentHex].map { $0.uppercased() }
        }
        return colors(self) == colors(other)
    }

    public static let builtIn: [KaraokeColorPalette] = [
        .init(name: "Clear Sky", sung: "#5EC8FF", next: "#FFFFFF", outline: "#141414", particle: "#BFE9FF", accent: "#FFFFFF"),
        .init(name: "Sakura", sung: "#FF9EC7", next: "#FFF3F8", outline: "#5A2A45", particle: "#FFB7D5", accent: "#FFE3EF"),
        .init(name: "Neon City", sung: "#3CF2FF", next: "#E6D9FF", outline: "#1B1035", particle: "#3CF2FF", accent: "#FF4FD8"),
        .init(name: "Gold Stage", sung: "#FFD75E", next: "#FFFFFF", outline: "#3A2500", particle: "#FFE9A8", accent: "#FF9A2E"),
        .init(name: "Ember", sung: "#FF8A3C", next: "#FFE9D6", outline: "#3A0F00", particle: "#FF8A3C", accent: "#FFD75E"),
        .init(name: "Mint", sung: "#5FE3B0", next: "#F2FFFA", outline: "#0E3328", particle: "#A8F5D6", accent: "#FFFFFF"),
        .init(name: "Violet Dream", sung: "#B79CFF", next: "#F4EFFF", outline: "#2A1B52", particle: "#D9C8FF", accent: "#9CE8FF"),
        .init(name: "Monochrome", sung: "#FFFFFF", next: "#9AA0A8", outline: "#101214", particle: "#FFFFFF", accent: "#C8CDD3"),
    ]
}
