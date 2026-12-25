import Foundation

// MARK: - 19i Effects by what they are like

/// A group of effects in the picker of a slot. Every effect belongs to exactly one.
public protocol KaraokeEffectCategory: CaseIterable, Hashable, Sendable {
    var title: String { get }
}

/// Slot 1: how a line comes in and goes out.
public enum KaraokeLineEffectCategory: String, KaraokeEffectCategory {
    case fades, slides, masks, scale, perspective, scatter, glitch

    public var title: String {
        switch self {
        case .fades: "Fades & Focus"
        case .slides: "Slides & Whip-Pans"
        case .masks: "Wipes & Geometric Masks"
        case .scale: "Scale & Elastic Pop"
        case .perspective: "3D Perspective & Shear"
        case .scatter: "Stagger & Kinetic Scatter"
        case .glitch: "Glitch & Optical Exits"
        }
    }

    public var effects: [KaraokeLineEffect] { KaraokeLineEffect.allCases.filter { $0.category == self } }
}

extension KaraokeLineEffect {
    public var category: KaraokeLineEffectCategory {
        switch self {
        case .fade, .blur, .blurDissolveExit, .smokeMistEvaporate, .filmBurnFlicker: .fades
        case .slide, .shearSkewSlide, .whipPanBlur, .splitHalfConverge, .gravityCurtainDrop: .slides
        case .wipe, .curtainSplitCenter, .centerOutSplitCurtain, .diagonalWipe, .diagonalKatanaSlash, .blindsVenetian, .venetianBlinds, .irisCircleExpand,
             .movingSpotlightWindow, .typewriterReveal: .masks
        case .scale, .zoomOutSlam, .dropBounce, .elasticAccordion, .tracking, .mosaicTileReveal: .scale
        case .flip3D, .carouselArc3D, .pageTurnFold3D, .mirrorReflection, .tornadoVortex, .cartwheelDrop360, .somersaultDrop360, .spiralDrop360, .lineDrop360: .perspective
        case .splitCharStagger, .scatterAssemble, .shatterScatterOut, .freezeShatter: .scatter
        case .vhsTrackingWarp, .glitchTearSnapOut, .chromaticSplitExit: .glitch
        }
    }
}

/// Slot 2: how syllables fill with color.
public enum KaraokeFillCategory: String, KaraokeEffectCategory {
    case classic, gradients, glow, guides

    public var title: String {
        switch self {
        case .classic: "Classic Timing"
        case .gradients: "Multi-Color Gradients"
        case .glow: "Glow & Optical Sweeps"
        case .guides: "Guides & Cutouts"
        }
    }

    public var modes: [KaraokeFillMode] { KaraokeFillMode.allCases.filter { $0.category == self } }
}

extension KaraokeFillMode {
    public var category: KaraokeFillCategory {
        switch self {
        case .instant, .smoothSweep, .outlineLead, .reverseFade, .halftonePopFill: .classic
        case .verticalGradient: .gradients
        case .dualLayerGlow, .glossLightSweep, .chromaticSplitSweep, .dualBorderNeonTube, .laserScanline: .glow
        case .centerOutWipe, .liquidFill, .spotlightCutout, .bouncingBallGuide, .calligraphyBrushReveal: .guides
        }
    }
}

/// Slot 3: what a syllable does while it is sung.
public enum KaraokeBeatCategory: String, KaraokeEffectCategory {
    /// Also every `PopReturnVariant`.
    case popReturn
    /// Also every `GlowOutlineVariant`.
    case glowOutline
    /// Only `PopOffFallConfig`.
    case popOff
    case kinetic, color

    public var title: String {
        switch self {
        case .popReturn: "Pop & Return / Scale"
        case .glowOutline: "Glow & Hollow Outline"
        case .popOff: "Pop-Off & Fall"
        case .kinetic: "Kinetic Motion & Wave"
        case .color: "Color, Strobe & Glitch"
        }
    }

    public var beats: [KaraokeBeatEffect] { KaraokeBeatEffect.allCases.filter { $0.category == self } }
}

extension KaraokeBeatEffect {
    public var category: KaraokeBeatCategory {
        switch self {
        case .pop, .elasticSquashStretch, .heartbeatDoublePulse, .rubberBandStretch: .popReturn
        case .glow, .inkBleedBloom, .dimUnsung, .fadeSung: .glowOutline
        case .hop, .tilt, .breathe, .waveRipple, .pendulumSwing, .typeJumpHold, .motionEchoRibbon, .wobbleJello, .spin3D: .kinetic
        case .flash, .rainbowHueCycle, .shakeJitter, .glitchSlice, .strobeFlash, .verticalSplitSnap, .ghostAfterimage: .color
        }
    }
}

/// Slot 4: what flies around a syllable.
public enum KaraokeParticleShapeCategory: String, KaraokeEffectCategory {
    case celestial, nature, action, festive

    public var title: String {
        switch self {
        case .celestial: "Celestial & Magic"
        case .nature: "Nature & Petals"
        case .action: "Action & Energy"
        case .festive: "Geometric & Festive"
        }
    }

    public var shapes: [KaraokeParticleShape] { KaraokeParticleShape.allCases.filter { $0.category == self } }
}

extension KaraokeParticleShape {
    public var category: KaraokeParticleShapeCategory {
        switch self {
        case .sparkle, .star, .crescentMoon, .diamond: .celestial
        case .sakuraPetal, .feather, .snowflake, .raindrop, .butterfly: .nature
        case .ember, .flameWisp, .lightning, .pixelSquare: .action
        case .heart, .bokeh, .musicNote, .bubble, .confetti: .festive
        }
    }
}

/// Slot 4: how it flies.
public enum KaraokeParticlePathCategory: String, KaraokeEffectCategory {
    case orbital, drift, burst

    public var title: String {
        switch self {
        case .orbital: "Orbital & Halo"
        case .drift: "Drift & Flow"
        case .burst: "Burst & Trail"
        }
    }

    public var paths: [KaraokeParticlePath] { KaraokeParticlePath.allCases.filter { $0.category == self } }
}

extension KaraokeParticlePath {
    public var category: KaraokeParticlePathCategory {
        switch self {
        case .orbitingAura, .twinkleHalo, .sineRibbon: .orbital
        case .risingFloat, .fallingDrift, .snowfallDrift, .matrixRain: .drift
        case .radialBurst, .syllableTrail, .fireworksBurst, .cometStreak: .burst
        }
    }
}

/// Slot 5: what is behind a syllable.
public enum KaraokeBackdropCategory: String, KaraokeEffectCategory {
    case stamps, underlines, light

    public var title: String {
        switch self {
        case .stamps: "Shape Ripples & Stamps"
        case .underlines: "Underlines & Brushstrokes"
        case .light: "Light, Glow & Equalizer"
        }
    }

    public var variants: [BackdropPopVariant] { BackdropPopVariant.allCases.filter { $0.category == self } }
}

extension BackdropPopVariant {
    public var category: KaraokeBackdropCategory {
        switch self {
        case .hollowExpandingRipple, .solidStampPop, .doubleRingShockwave, .rotatingShapeBloom, .popAndHold, .preSyllableAnticipation: .stamps
        case .glowingUnderlineBar, .brushstrokeWipe: .underlines
        case .lensFlareGlint, .equalizerBars, .spotlightBeam, .auraFlameBackdrop: .light
        }
    }
}
