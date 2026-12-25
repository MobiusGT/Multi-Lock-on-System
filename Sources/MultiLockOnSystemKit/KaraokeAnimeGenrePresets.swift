import Foundation

// MARK: - 19l Presets for the genres of anime

extension KaraokeAnimationPreset {
    private typealias Amount = KaraokeEffectAmount

    /// Ten categories. Their names and drawings are about a genre, never about a series, a game or a brand.
    static let animeGenres: [KaraokePresetCategory: [KaraokeAnimationPreset]] = [
        .mechaSciFi: mechaSciFi, .battleShonen: battleShonen, .monsterTamer: monsterTamer, .magicalTransformation: magicalTransformation, .isekaiFantasy: isekaiFantasy,
        .idolStage: idolStage, .sliceOfLife: sliceOfLife, .darkFantasy: darkFantasy, .samuraiManga: samuraiManga, .retroOVA: retroOVA,
    ]

    // MARK: Short names for the parts

    private static func preset(
        _ name: String, _ mode: KaraokeFillMode, in entrances: [KaraokeLineEffect: Amount] = [:], out exits: [KaraokeLineEffect: Amount] = [:],
        beats: [KaraokeBeatEffect: Amount] = [:], _ particles: KaraokeParticleLayer? = nil, gradient: KaraokeGradientConfig? = nil, pop: PopReturnVariant? = nil,
        outline: GlowOutlineVariant? = nil, falls: PopOffFallConfig? = nil, behind: BehindSyllableBackdrop? = nil, icon: CompositeVectorIcon? = nil,
        guide: KaraokeGuideMotion? = nil, stage: KaraokeLineChoreography? = nil
    ) -> KaraokeAnimationPreset {
        KaraokeAnimationPreset(name: name, fill: mode.tag, animation: KaraokeAnimation(
            entrances: entrances, exits: exits, beats: beats, fillEffect: mode.effect, particles: particles, gradient: gradient, popReturn: pop.map { KaraokeVariant($0) },
            glowOutline: outline.map { KaraokeVariant($0) }, popOff: falls, backdrop: behind, choreography: stage, guideIcon: icon, guideMotion: guide
        ))
    }

    private static func amount(_ intensity: Double = 1, speed: Double = 1) -> Amount { Amount(intensity: intensity, speed: speed) }

    private static func shapes(
        _ shape: KaraokeParticleShape, _ path: KaraokeParticlePath, _ density: Double, scale: Double = 1, _ primary: String, _ accent: String
    ) -> KaraokeParticleLayer {
        KaraokeParticleLayer(shape: shape, path: path, density: density, scale: scale, primaryHex: primary, accentHex: accent)
    }

    private static func icons(_ icon: CompositeVectorIcon, _ path: KaraokeParticlePath, _ density: Double, scale: Double = 1.4, _ primary: String = "") -> KaraokeParticleLayer {
        KaraokeParticleLayer(path: path, density: density, scale: scale, primaryHex: primary, icon: icon)
    }

    private static func behind(
        _ shape: KaraokeBackdropShape, _ variant: BackdropPopVariant, scale: Double = 1, opacity: Double = 0.7, speed: Double = 1, _ primary: String, _ accent: String
    ) -> BehindSyllableBackdrop {
        BehindSyllableBackdrop(shape: shape, variant: variant, scale: scale, opacity: opacity, speed: speed, primaryHex: primary, accentHex: accent)
    }

    private static func behind(
        _ icon: CompositeVectorIcon, _ variant: BackdropPopVariant, scale: Double = 1, opacity: Double = 0.75, speed: Double = 1, _ primary: String = ""
    ) -> BehindSyllableBackdrop {
        BehindSyllableBackdrop(variant: variant, scale: scale, opacity: opacity, speed: speed, primaryHex: primary, icon: icon)
    }

    private static func colors(_ stops: [String], _ mode: GradientMode, _ target: GradientTarget = .fill) -> KaraokeGradientConfig {
        KaraokeGradientConfig(stops: stops, target: target, mode: mode)
    }

    private static func fall(_ structure: PopOffStructure, _ granularity: DetachGranularity, _ physics: PopOffPhysics, _ amount: Amount = Amount()) -> PopOffFallConfig {
        PopOffFallConfig(structure: structure, granularity: granularity, physics: physics, amount: amount)
    }

    private static func way(
        _ effect: KaraokeLineEffect, _ direction: LineDirection = .auto, ms: Int = 350, _ easing: EasingCurve = .gentleDecel, _ intensity: Double = LineTransitionSpec.usualIntensity,
        by unit: CascadeUnit = .wholeLine, _ order: CascadeOrder = .leftToRight, each staggerMs: Int = 30
    ) -> LineTransitionSpec {
        LineTransitionSpec(effect, direction: direction, durationMs: ms, easing: easing, intensity: intensity, unit: unit, order: order, staggerMs: staggerMs)
    }

    private static let fades: [KaraokeLineEffect: Amount] = [.fade: Amount()], soft: [KaraokeLineEffect: Amount] = [.fade: Amount(speed: 0.7)], quick: [KaraokeLineEffect: Amount] = [.fade: Amount(speed: 2)]
    private static let everything = KaraokeGuideMotion(squashes: true, spins: true, flashes: true, wobbles: true, pushesDown: true)

    // MARK: Machines and heroes

    private static let mechaSciFi = [
        preset("Multi-Lock-On Reticle", .instant, in: quick, out: quick, beats: [.flash: amount(0.6)], pop: .crispScalePop, behind: behind(.reticle, .preSyllableAnticipation, scale: 1.2, opacity: 0.9)),
        preset("HUD Boot-Up Brackets", .instant, out: quick, beats: [.dimUnsung: amount(0.8)], behind: behind(.hudBrackets, .solidStampPop, scale: 1.1, opacity: 0.85),
               stage: .init(entrance: way(.typewriterReveal, ms: 420, .linear), leadInMs: 420)),
        preset("Beam Blade Slash", .glossLightSweep, shapes(.diamond, .cometStreak, 0.6, "#FF5CF0", "#FFFFFF"), pop: .popWhiteBorderFlash,
               stage: .init(entrance: way(.diagonalKatanaSlash, ms: 240, .easeInRush), exit: way(.fade, ms: 250, .linear), leadInMs: 300)),
        preset("Beam Hilt Relay", .bouncingBallGuide, in: fades, out: fades, beats: [.glow: amount(0.5)], icon: .beamHilt, guide: .init(spins: true, flashes: true)),
        preset("Crystalline Frame Resonance", .dualBorderNeonTube, in: [.fade: amount(), .blur: amount(0.6)], out: fades, shapes(.diamond, .twinkleHalo, 0.6, scale: 0.8, "#9FF7FF", "#FFFFFF"),
               gradient: colors(["#F2FFFF", "#7FE8FF", "#3C8CFF"], .horizontalPerSyllable)),
        preset("Cockpit Telemetry Scanline", .laserScanline, in: [.typewriterReveal: amount()], out: quick, beats: [.dimUnsung: amount(0.6)], shapes(.pixelSquare, .matrixRain, 0.4, scale: 0.6, "#5CFFB0", "#D6FFE8")),
        preset("Hologram Glitch Echo", .chromaticSplitSweep, in: [.vhsTrackingWarp: amount(0.7)], out: [.fade: amount(speed: 1.5)], beats: [.motionEchoRibbon: amount(0.8)],
               gradient: colors(["#A6F7FF", "#D9B8FF", "#A6F7FF"], .horizontalLine)),
        preset("Hazard Warning Lock", .instant, in: [.zoomOutSlam: amount(0.8)], out: quick, beats: [.strobeFlash: amount(0.7)], behind: behind(.hazardFrame, .popAndHold, scale: 1.05, opacity: 0.8)),
        preset("Ace Pilot Wings", .instant, in: [.flip3D: amount(speed: 1.2)], out: fades, beats: [.glow: amount(0.8)], behind: behind(.mechaWings, .popAndHold, scale: 1.35, opacity: 0.8)),
        preset("Orbital Thruster Trail", .smoothSweep, shapes(.flameWisp, .syllableTrail, 0.7, scale: 0.8, "#6FD8FF", "#FFB36B"), pop: .elasticOvershoot,
               stage: .init(entrance: way(.whipPanBlur, .right, ms: 280, .easeOutSnap), exit: way(.whipPanBlur, .right, ms: 240, .easeInRush), leadInMs: 320, leadOutMs: 260)),
    ]

    private static let battleShonen = [
        preset("Flowing Water Wave", .liquidFill, in: fades, out: fades, beats: [.waveRipple: amount(0.9)], shapes(.raindrop, .sineRibbon, 1, scale: 0.8, "#4DB8FF", "#DDF5FF"),
               gradient: colors(["#E8FBFF", "#5EC8FF", "#1E6FE0"], .vertical)),
        preset("Blazing Flame Surge", .smoothSweep, in: quick, out: fades, beats: [.pop: amount(0.8)], shapes(.ember, .risingFloat, 0.7, "#FF8A2E", "#FFE08A"),
               gradient: colors(["#FFF1A8", "#FF9A2E", "#E8321E"], .vertical), behind: behind(.flameWisp, .auraFlameBackdrop, scale: 1.1, opacity: 0.5, "#FF5A1E", "#FFC23C")),
        preset("Rolling Thunder Strike", .instant, in: quick, out: quick, beats: [.strobeFlash: amount(0.8), .shakeJitter: amount(0.6)], behind: behind(.thunderBolt, .solidStampPop, scale: 1.15, opacity: 0.8, speed: 1.6)),
        preset("Wind Gale Slash", .smoothSweep, shapes(.feather, .cometStreak, 0.8, scale: 0.8, "#B8F5D8", "#FFFFFF"), pop: .tiltPop,
               stage: .init(entrance: way(.shearSkewSlide, ms: 320, .easeOutSnap), exit: way(.whipPanBlur, ms: 240, .easeInRush), leadInMs: 340, leadOutMs: 260)),
        preset("Spirit Ki Aura", .dualLayerGlow, in: [.scale: amount(1.2, speed: 1.4), .fade: amount(speed: 1.5)], out: fades, beats: [.glow: amount(1.2)], shapes(.sparkle, .risingFloat, 0.5, "#FFE65C", "#FFFFFF"),
               behind: behind(.flameWisp, .auraFlameBackdrop, scale: 1.3, opacity: 0.45, "#FFD83C", "#FFF6B8")),
        preset("Impact Frame Flash", .halftonePopFill, in: [.zoomOutSlam: amount(1.2)], out: quick, beats: [.flash: amount(1.2)], behind: behind(.speedlines, .solidStampPop, scale: 1.5, opacity: 0.6, speed: 1.8)),
        preset("Cursed Ink Bleed", .smoothSweep, in: [.blurDissolveExit: amount(0.7)], out: [.blurDissolveExit: amount(0.7, speed: 1.8)], beats: [.inkBleedBloom: amount(1.2)],
               gradient: colors(["#F3E6FF", "#B07CFF", "#6A2BD9"], .vertical), behind: behind(.inkSplash, .popAndHold, scale: 1.35, opacity: 0.9)),
        preset("Spinning 3-Petal Seal", .smoothSweep, in: fades, out: fades, pop: .crispScalePop, behind: behind(.spinningSeal, .rotatingShapeBloom, scale: 1.1, opacity: 0.8)),
    ]

    private static let monsterTamer = [
        preset("Capture Capsule Bounce", .bouncingBallGuide, in: fades, out: fades, icon: .captureCapsule, guide: .init(squashes: true, spins: true, pushesDown: true)),
        preset("Capture Catch-Wobble Finale", .bouncingBallGuide, in: [.dropBounce: amount(0.8)], out: fades, beats: [.flash: amount(0.5)], icon: .captureCapsule, guide: everything),
        preset("4-Star Amber Orb Guide", .bouncingBallGuide, in: fades, out: fades, shapes(.star, .radialBurst, 0.35, scale: 0.6, "#FFC24A", "#FFF3C2"),
               gradient: colors(["#FFF6C8", "#FFB02E", "#E86A00"], .vertical), icon: .amberOrb, guide: .init(squashes: true, spins: true, flashes: true)),
        preset("Elemental Type-Shift Gradient", .smoothSweep, in: fades, out: fades, beats: [.rainbowHueCycle: amount(0.8)], gradient: colors(["#FF6A4A", "#FFC24A", "#5CD98A", "#4DB2FF"], .horizontalLine),
               pop: .popGlowHalo),
        preset("Elemental Crest Orbit", .instant, in: [.fade: amount(), .scale: amount(0.7)], out: fades, icons(.elementalCrest, .orbitingAura, 0.35, scale: 1.1), pop: .squashPop),
        preset("Thunder Spark Arc", .glossLightSweep, in: quick, out: quick, beats: [.shakeJitter: amount(0.5)], shapes(.lightning, .radialBurst, 0.6, "#FFE93C", "#FFFFFF"), pop: .popWhiteBorderFlash),
        preset("Guild Badge Stamp", .instant, in: fades, out: fades, beats: [.pop: amount(0.7)], behind: behind(.guildCrest, .solidStampPop, scale: 1.2, opacity: 0.85)),
        preset("Adventure Horizon Sweep", .centerOutWipe, gradient: colors(["#FFE9A8", "#7FD8FF", "#3C8CE8"], .vertical), behind: behind(.underlineBar, .glowingUnderlineBar, "#FFD24A", "#FFFFFF"),
               stage: .init(entrance: way(.centerOutSplitCurtain, ms: 450, .easeOutSnap), exit: way(.fade, ms: 300, .linear), leadInMs: 450, leadOutMs: 300)),
    ]

    private static let magicalTransformation = [
        preset("Prism Star Wand Guide", .bouncingBallGuide, in: fades, out: fades, shapes(.sparkle, .syllableTrail, 0.35, scale: 0.8, "#FF9CEB", "#FFF3B8"), icon: .starWand, guide: .init(squashes: true, flashes: true, wobbles: true)),
        preset("Transformation Ribbon Wrap", .smoothSweep, in: [.carouselArc3D: amount(0.8)], out: fades, beats: [.wobbleJello: amount(0.6)], shapes(.confetti, .sineRibbon, 1, "#FF8FC7", "#FFFFFF"),
               gradient: colors(["#FFFFFF", "#FFB3DC", "#FF6FB5"], .horizontalPerSyllable)),
        preset("Crescent Moon Halo Ripple", .dualLayerGlow, in: soft, out: soft, shapes(.star, .twinkleHalo, 0.4, scale: 0.6, "#FFF1B8", "#FFFFFF"), behind: behind(.crescentHalo, .rotatingShapeBloom, scale: 1.15, opacity: 0.7, speed: 0.8)),
        preset("Crystal Heart Bloom", .instant, in: [.fade: amount(), .blur: amount(0.5)], out: fades, shapes(.heart, .radialBurst, 0.5, scale: 0.7, "#FF7FB5", "#FFE1EF"), pop: .elasticOvershoot,
               behind: behind(.heart, .hollowExpandingRipple, opacity: 0.75, "#FF9CC8", "#FFFFFF")),
        preset("Pastel Rainbow Wave", .smoothSweep, in: fades, out: fades, gradient: colors(["#FFC2E8", "#FFE9B8", "#C2FFD9", "#BFE3FF", "#E0C8FF"], .horizontalLine), pop: .perCharacterWavePop),
        preset("Diamond Stardust Burst", .instant, in: [.mosaicTileReveal: amount()], out: fades, beats: [.flash: amount(0.7)], shapes(.diamond, .fireworksBurst, 0.6, scale: 0.7, "#C9F2FF", "#FFFFFF")),
        preset("Starlight Curtain Reveal", .smoothSweep, shapes(.sparkle, .fallingDrift, 0.5, "#FFF3B8", "#FFD1F0"),
               stage: .init(entrance: way(.centerOutSplitCurtain, ms: 500), exit: way(.smokeMistEvaporate, ms: 550, .gentleDecel, 0.6), leadInMs: 500, leadOutMs: 550)),
        preset("Ribbon Pop & Hollow", .instant, in: fades, out: fades, shapes(.sparkle, .sineRibbon, 0.75, scale: 0.7, "#FFD1EC", "#FFFFFF"), outline: .popPlusHollow),
    ]

    // MARK: Magic and stages

    private static let isekaiFantasy = [
        preset("Rotating Arcane Magic Circle", .smoothSweep, in: fades, out: fades, beats: [.glow: amount(0.7)], behind: behind(.magicCircle, .rotatingShapeBloom, scale: 1.4, opacity: 0.85, speed: 0.7)),
        preset("RPG Status Window Frame", .instant, in: [.typewriterReveal: amount(speed: 1.3)], out: quick, beats: [.dimUnsung: amount(0.7)], behind: behind(.statusWindow, .popAndHold, scale: 1.05, opacity: 0.75)),
        preset("Summoning Light Pillar", .liquidFill, in: [.gravityCurtainDrop: amount(0.6)], out: fades, shapes(.sparkle, .risingFloat, 0.6, scale: 0.8, "#BFE9FF", "#FFFFFF"), behind: behind(.lightPillar, .popAndHold, scale: 1.4, opacity: 0.55)),
        preset("Floating Mana Crystal", .bouncingBallGuide, in: soft, out: soft, beats: [.glow: amount(0.6)], icon: .manaCrystal, guide: .init(squashes: true, wobbles: true)),
        preset("Level-Up Golden Flare", .instant, in: [.scale: amount(1.2, speed: 1.3), .fade: amount(speed: 1.5)], out: fades, shapes(.star, .risingFloat, 0.6, scale: 0.7, "#FFD24A", "#FFFFFF"),
               gradient: colors(["#FFFBE0", "#FFD24A", "#D98A00"], .vertical), pop: .popGlowHalo, behind: behind(.lensFlare, .lensFlareGlint, scale: 1.3, opacity: 0.9, "#FFE27A", "#FFFFFF")),
        preset("Guild Crest Pop", .instant, in: [.flip3D: amount()], out: fades, icons(.guildCrest, .radialBurst, 0.25, scale: 1), pop: .tiltPop),
        preset("Enchanted Rune Glow", .reverseFade, in: soft, out: soft, icons(.magicCircle, .twinkleHalo, 0.35, scale: 1.2), outline: .neonPulseHollow),
        preset("Portal Iris Reveal", .smoothSweep, behind: behind(.hollowRing, .doubleRingShockwave, scale: 1.1, opacity: 0.8, "#9C7BFF", "#5CF2FF"),
               stage: .init(entrance: way(.irisCircleExpand, ms: 480, .easeOutSnap), exit: way(.irisCircleExpand, ms: 420, .easeInRush), leadInMs: 480, leadOutMs: 420)),
    ]

    private static let idolStage = [
        preset("Concert Penlight Wave", .smoothSweep, in: fades, out: fades, beats: [.waveRipple: amount(0.7)], icons(.penlight, .twinkleHalo, 0.3, scale: 1.6)),
        preset("Crossing Stage Spotlights", .spotlightCutout, behind: behind(.bokeh, .spotlightBeam, scale: 1.1, opacity: 0.9, "#FFE8A8", "#FF9CEB"),
               stage: .init(entrance: way(.movingSpotlightWindow, ms: 700, .linear), exit: way(.fade, ms: 400, .linear), leadInMs: 700, leadOutMs: 400)),
        preset("Live Equalizer Bounce", .instant, in: fades, out: fades, beats: [.hop: amount(0.8)], behind: behind(.pixelSquare, .equalizerBars, opacity: 0.75, speed: 1.4, "#FF5FC8", "#5CE8FF")),
        preset("Confetti & Heart Cannon", .instant, in: [.scale: amount(), .fade: amount(speed: 1.5)], out: fades, shapes(.confetti, .fireworksBurst, 0.9, "#FF6FB5", "#5CE0FF"), pop: .elasticOvershoot,
               behind: behind(.heart, .solidStampPop, opacity: 0.6, "#FF8FC2", "#FFFFFF")),
        preset("Encore Spotlight Handoff", .smoothSweep, beats: [.dimUnsung: amount(0.9), .fadeSung: amount(0.7)], behind: behind(.bokeh, .spotlightBeam, scale: 1.2, opacity: 0.8, speed: 1.2, "#FFFFFF", "#FFE08A"),
               stage: .init(entrance: way(.slide, ms: 380), leadInMs: 400, leadOutMs: 350, staging: .dualRowStaging)),
        preset("Prism Stage Gradient", .glossLightSweep, in: [.curtainSplitCenter: amount()], out: [.curtainSplitCenter: amount()], gradient: colors(["#FF7AD9", "#B18CFF", "#5CD6FF"], .horizontalLine, .both), pop: .crispScalePop),
        preset("Star Crown Pop", .instant, in: [.dropBounce: amount(0.7)], out: fades, shapes(.star, .radialBurst, 0.4, scale: 0.6, "#FFE27A", "#FFFFFF"), pop: .squashPop, behind: behind(.crown, .solidStampPop, scale: 1.2, opacity: 0.8)),
    ]

    private static let sliceOfLife = [
        preset("Cat Paw Stamp Bounce", .bouncingBallGuide, in: fades, out: fades, icon: .catPaw, guide: .init(squashes: true, pushesDown: true)),
        preset("Sakura Petal Drift", .smoothSweep, in: soft, out: soft, beats: [.breathe: amount(0.5)], icons(.sakuraCluster, .fallingDrift, 0.35, scale: 1.2)),
        preset("Chalkboard Sketch Reveal", .calligraphyBrushReveal, in: [.wipe: amount(speed: 0.8)], out: fades, shapes(.bokeh, .fallingDrift, 0.5, scale: 0.5, "#F4F4EC", "#FFE9B8"), behind: behind(.brushstroke, .brushstrokeWipe, opacity: 0.35, "#E8F0E4", "#FFFFFF")),
        preset("Window Raindrop Ripple", .liquidFill, in: soft, out: [.blurDissolveExit: amount(0.6)], shapes(.raindrop, .snowfallDrift, 0.5, scale: 0.8, "#A8D8FF", "#FFFFFF"), behind: behind(.hollowRing, .hollowExpandingRipple, opacity: 0.6, speed: 0.8, "#BFE3FF", "#FFFFFF")),
        preset("Paper Plane Entry", .bouncingBallGuide, icon: .paperPlane, guide: .init(flashes: true, pushesDown: true),
               stage: .init(entrance: way(.slide, .right, ms: 420, .gentleDecel, 0.6), exit: way(.slide, .right, ms: 400, .easeInRush, 0.6), leadInMs: 440, leadOutMs: 400)),
        preset("Summer Festival Fireworks", .instant, in: fades, out: fades, icons(.firework, .fireworksBurst, 0.3, scale: 1.3), pop: .popGlowHalo),
        preset("Cozy Cafe Halation", .dualLayerGlow, in: [.filmBurnFlicker: amount(0.5, speed: 0.8)], out: soft, shapes(.bokeh, .risingFloat, 0.4, scale: 1.2, "#FFD9A0", "#FFF0D8"), gradient: colors(["#FFF8E8", "#FFDDB0", "#E8A86A"], .vertical)),
        preset("Blush Glow Fade", .reverseFade, in: soft, out: soft, beats: [.heartbeatDoublePulse: amount(0.6)], behind: behind(.bokeh, .solidStampPop, scale: 1.2, opacity: 0.35, speed: 0.7, "#FF9CB8", "#FFD6E2")),
    ]

    // MARK: Shadows, ink and tape

    private static let darkFantasy = [
        preset("Floating Talisman Drift", .smoothSweep, in: soft, out: soft, beats: [.dimUnsung: amount(0.6)], icons(.talisman, .fallingDrift, 0.3, scale: 1.5)),
        preset("Spirit Wisp Orbit", .dualLayerGlow, in: [.blur: amount(), .fade: amount(speed: 0.7)], out: [.smokeMistEvaporate: amount(0.7)], icons(.spiritWisp, .orbitingAura, 0.5, scale: 1.2)),
        preset("Blood-Moon Eclipse", .smoothSweep, in: soft, out: soft, beats: [.fadeSung: amount(0.6)], gradient: colors(["#FFE3DC", "#FF6A5A", "#A8142A"], .vertical), behind: behind(.bloodMoon, .popAndHold, scale: 1.25, opacity: 0.7)),
        preset("Shattered Mirror Pop-Off", .instant, in: [.mirrorReflection: amount()], out: [.shatterScatterOut: amount()], beats: [.glitchSlice: amount(0.6)],
               falls: fall(.twoLayerLeaveBehind, .multiCharacterChunk, .windScatter)),
        preset("Falling Crow Feathers", .smoothSweep, in: soft, out: soft, shapes(.feather, .fallingDrift, 0.6, scale: 1.1, "#2A2733", "#6B5C8A"), falls: fall(.twoLayerLeaveBehind, .wholeSyllable, .shrinkOutTumble)),
        preset("Crimson Thread Sweep", .laserScanline, in: [.wipe: amount()], out: [.wipe: amount()], gradient: colors(["#FFD6D0", "#FF4A5C", "#B0122E"], .horizontalLine), behind: behind(.underlineBar, .glowingUnderlineBar, opacity: 0.85, "#E0203C", "#FF8A96")),
        preset("Cursed Seal Burn", .halftonePopFill, in: [.filmBurnFlicker: amount(0.8)], out: fades, shapes(.ember, .radialBurst, 0.5, scale: 0.8, "#FF5A2E", "#3A2030"), behind: behind(.talisman, .solidStampPop, scale: 1.35, opacity: 0.7, speed: 0.8)),
    ]

    private static let samuraiManga = [
        preset("Calligraphy Brush Unfurl", .calligraphyBrushReveal, behind: behind(.brushstroke, .brushstrokeWipe, opacity: 0.6, speed: 0.9, "#C8302A", "#FFFFFF"),
               stage: .init(entrance: way(.wipe, .right, ms: 520, .easeOutSnap), exit: way(.fade, ms: 350, .linear), leadInMs: 520, leadOutMs: 350)),
        preset("Sumi-e Ink Splatter", .instant, in: [.blurDissolveExit: amount(0.6)], out: [.blurDissolveExit: amount(0.6, speed: 1.8)], beats: [.inkBleedBloom: amount(0.8)], shapes(.raindrop, .radialBurst, 0.6, scale: 0.6, "#2B2B33", "#6B6B78"),
               behind: behind(.inkSplash, .popAndHold, scale: 1.3, opacity: 0.9)),
        preset("Manga Speedline Impact", .instant, in: [.zoomOutSlam: amount(1.1, speed: 1.3)], out: quick, beats: [.shakeJitter: amount(0.7)], pop: .popWhiteBorderFlash, behind: behind(.speedlines, .rotatingShapeBloom, scale: 1.4, opacity: 0.55, speed: 2)),
        preset("Halftone Comic Flash", .halftonePopFill, in: [.scale: amount(1.1, speed: 1.5)], out: quick, pop: .squashPop, behind: behind(.halftoneDots, .solidStampPop, scale: 1.4, opacity: 0.7)),
        preset("Gold-Leaf Kintsugi Glow", .glossLightSweep, in: soft, out: soft, shapes(.confetti, .fallingDrift, 0.35, scale: 0.6, "#FFD86B", "#FFF3C2"), gradient: colors(["#FFF9DC", "#E8B83C", "#9C6A10"], .vertical), behind: behind(.kintsugi, .popAndHold, scale: 1.3, opacity: 0.8)),
        preset("Katana Diagonal Slash", .instant, beats: [.flash: amount()], behind: behind(.crossSlash, .solidStampPop, scale: 1.3, opacity: 0.85, speed: 1.7),
               stage: .init(entrance: way(.diagonalKatanaSlash, .left, ms: 220, .easeInRush), exit: way(.diagonalKatanaSlash, .right, ms: 220, .easeInRush), leadInMs: 260, leadOutMs: 240)),
        preset("Woodblock Stamp Pop", .instant, in: fades, out: fades, pop: .squashPop, behind: behind(.woodblockSeal, .solidStampPop, scale: 1.1, opacity: 0.85)),
    ]

    private static let retroOVA = [
        preset("Classic Broadcast Yellow Halation", .dualLayerGlow, in: [.fade: amount(speed: 0.8), .blur: amount(0.4)], out: [.fade: amount(speed: 0.8)], gradient: colors(["#FFFBD0", "#FFE23C", "#F0B000"], .vertical)),
        preset("City-Pop Chrome Sunset", .smoothSweep, in: [.slide: amount(0.7), .fade: amount()], out: [.slide: amount(0.7), .fade: amount()], shapes(.sparkle, .twinkleHalo, 0.4, scale: 0.8, "#FFFFFF", "#FFD0E8"),
               gradient: colors(["#FFFFFF", "#8CD8FF", "#FF8FC0", "#FFC46B"], .vertical, .both)),
        preset("VHS Tracking Tear", .instant, beats: [.glitchSlice: amount(0.8)],
               stage: .init(entrance: way(.vhsTrackingWarp, ms: 450, .linear), exit: way(.glitchTearSnapOut, ms: 160, .linear), leadInMs: 450, leadOutMs: 200)),
        preset("RGB Chromatic Split", .chromaticSplitSweep, pop: .crispScalePop,
               stage: .init(entrance: way(.chromaticSplitExit, ms: 340, .easeOutSnap), exit: way(.chromaticSplitExit, ms: 320, .easeInRush), leadInMs: 340, leadOutMs: 320)),
        preset("Arcade 8-Bit Pixel Heart", .bouncingBallGuide, in: [.mosaicTileReveal: amount(speed: 1.2)], out: quick, shapes(.pixelSquare, .radialBurst, 0.35, scale: 0.5, "#FF5C7A", "#FFE23C"), icon: .pixelHeart, guide: .init(flashes: true, pushesDown: true)),
        preset("Synthwave Horizon Grid", .glossLightSweep, in: [.blindsVenetian: amount()], out: fades, gradient: colors(["#5CF2FF", "#B96BFF", "#FF4FA8"], .vertical), behind: behind(.horizonGrid, .popAndHold, scale: 1.5, opacity: 0.55)),
        preset("Laserdisc Neon Glow", .dualBorderNeonTube, in: [.blur: amount(0.8), .fade: amount(speed: 1.2)], out: [.blur: amount(0.8), .fade: amount(speed: 1.2)], outline: .lingerPostSyllable),
    ]
}
