import MultiLockOnSystemKit
import SwiftUI

// MARK: - What the parts of a karaoke animation are called

extension KaraokeLineEffect {
    var title: String {
        switch self {
        case .fade: "Soft Fade"
        case .blur: "Focus Pull"
        case .tracking: "Tracking Expand"
        case .scale: "Scale Pop"
        case .slide: "Slide"
        case .wipe: "Curtain Wipe"
        case .splitCharStagger: "Letter Stagger"
        case .flip3D: "Flip Open"
        case .dropBounce: "Drop & Settle"
        case .typewriterReveal: "Typewriter"
        case .diagonalWipe: "Diagonal Wipe"
        case .splitHalfConverge: "Meet in the Middle"
        case .shearSkewSlide: "Lean & Snap"
        case .mirrorReflection: "Mirror"
        case .scatterAssemble: "Scatter"
        case .zoomOutSlam: "Zoom Slam"
        case .elasticAccordion: "Accordion"
        case .blurDissolveExit: "Blur Dissolve"
        case .curtainSplitCenter: "Center Curtain"
        case .blindsVenetian: "Blinds"
        case .carouselArc3D: "Carousel"
        case .tornadoVortex: "Vortex"
        case .freezeShatter: "Freeze & Shatter"
        case .vhsTrackingWarp: "VHS Tracking"
        case .filmBurnFlicker: "Film Burn"
        case .mosaicTileReveal: "Mosaic"
        }
    }

    func help(isExit: Bool) -> String {
        switch self {
        case .fade: isExit ? "Turns transparent at the end" : "Appears out of nothing"
        case .blur: isExit ? "Goes out of focus" : "Comes into focus"
        case .tracking: isExit ? "The letters move apart at the end" : "The letters start close together and spread out"
        case .scale: isExit ? "Shrinks at the end" : "Grows to its size"
        case .slide: isExit ? "Moves out along the line" : "Moves in along the line"
        case .wipe: isExit ? "Closes like a curtain" : "Opens like a curtain"
        case .splitCharStagger: isExit ? "The letters leave one after the other" : "The letters rise into place one after the other"
        case .flip3D: isExit ? "Folds away from you" : "Unfolds toward you"
        case .dropBounce: isExit ? "Falls out of its place" : "Falls into place and gives a little"
        case .typewriterReveal: isExit ? "Goes away letter by letter" : "Appears letter by letter"
        case .diagonalWipe: isExit ? "Closes with a slanted edge" : "Opens with a slanted edge"
        case .splitHalfConverge: isExit ? "Both halves move apart" : "Both halves come from the sides and meet"
        case .shearSkewSlide: isExit ? "Leans forward and speeds away" : "Speeds in leaning forward and snaps upright"
        case .mirrorReflection: isExit ? "A faint reflection sinks away below the line" : "A faint reflection comes up below the line"
        case .scatterAssemble: isExit ? "The letters fly apart in all directions" : "The letters fly together from all directions"
        case .zoomOutSlam: isExit ? "Grows toward you and is gone" : "Drops from much too large to its size"
        case .elasticAccordion: isExit ? "Is pressed together at the end" : "Springs open like an accordion"
        case .blurDissolveExit: isExit ? "Dissolves in a soft blur, as in many an ending" : "Forms out of a soft blur"
        case .curtainSplitCenter: isExit ? "Closes from both sides toward the middle" : "Opens from the middle to both sides"
        case .blindsVenetian: isExit ? "Closes in slats like blinds" : "Opens in slats like blinds"
        case .carouselArc3D: isExit ? "The letters swing away around a curve" : "The letters swing in around a curve"
        case .tornadoVortex: isExit ? "The letters spiral into the middle of the line" : "The letters spiral out of the middle of the line"
        case .freezeShatter: isExit ? "The letters freeze to white and break apart" : "White shards come together as letters"
        case .vhsTrackingWarp: isExit ? "Loses its tracking like an old tape" : "Jumps into place like an old tape"
        case .filmBurnFlicker: isExit ? "Flickers out in warm light" : "Flickers in with warm light"
        case .mosaicTileReveal: isExit ? "The letters vanish in a mixed order" : "The letters pop up in a mixed order"
        }
    }
}

extension KaraokeBeatEffect {
    var title: String {
        switch self {
        case .pop: "Scale Pulse"
        case .glow: "Glow Surge"
        case .flash: "Color Flash"
        case .breathe: "Letter Breathe"
        case .tilt: "Gentle Tilt"
        case .dimUnsung: "Dim Unsung"
        case .fadeSung: "Fade Sung"
        case .hop: "Syllable Hop"
        case .elasticSquashStretch: "Elastic Squash"
        case .shakeJitter: "Shake"
        case .spin3D: "3D Spin"
        case .ghostAfterimage: "Afterimage"
        case .rainbowHueCycle: "Rainbow"
        case .waveRipple: "Wave Ripple"
        case .pendulumSwing: "Pendulum"
        case .heartbeatDoublePulse: "Heartbeat"
        case .glitchSlice: "Glitch Slice"
        case .inkBleedBloom: "Ink Bleed"
        case .strobeFlash: "Strobe"
        case .typeJumpHold: "Jump & Hold"
        case .motionEchoRibbon: "Echo Ribbon"
        case .rubberBandStretch: "Rubber Band"
        case .wobbleJello: "Jello"
        case .verticalSplitSnap: "Split Snap"
        }
    }

    var help: String {
        switch self {
        case .pop: "Each syllable grows for a moment while it is sung"
        case .glow: "Each syllable lights up while it is sung"
        case .flash: "Each syllable flashes in a bright color when it starts"
        case .breathe: "The letters of a syllable move apart and back"
        case .tilt: "Each syllable leans to one side and back"
        case .dimUnsung: "Syllables that come next are faint"
        case .fadeSung: "Syllables that were sung become faint"
        case .hop: "Each syllable jumps up and lands"
        case .elasticSquashStretch: "Each syllable is squashed and springs back"
        case .shakeJitter: "Each syllable trembles while it is sung"
        case .spin3D: "Each syllable turns around once. A strong one tumbles over"
        case .ghostAfterimage: "A blurred copy of each syllable grows and goes away"
        case .rainbowHueCycle: "Each syllable goes once through the colors of the rainbow"
        case .waveRipple: "The letters of each syllable go up and down in a wave"
        case .pendulumSwing: "Each syllable swings like a sign on a hook"
        case .heartbeatDoublePulse: "Each syllable beats twice"
        case .glitchSlice: "Each syllable breaks into three strips for a moment"
        case .inkBleedBloom: "A soft copy spreads out below each syllable like ink"
        case .strobeFlash: "Each syllable flashes three times"
        case .typeJumpHold: "Each syllable jumps up, stays there while it is sung, and drops back"
        case .motionEchoRibbon: "Three faint copies trail behind each syllable"
        case .rubberBandStretch: "Each syllable is pulled wide and snaps back"
        case .wobbleJello: "Each syllable wobbles from side to side"
        case .verticalSplitSnap: "The upper and the lower half of each syllable part and snap shut"
        }
    }
}

extension KaraokeFillMode {
    var title: String {
        switch self {
        case .instant: "Instant"
        case .smoothSweep: "Smooth Sweep"
        case .outlineLead: "Outline Lead"
        case .verticalGradient: "Vertical Gradient"
        case .dualLayerGlow: "Dual-Layer Glow"
        case .reverseFade: "Reverse Fade"
        case .centerOutWipe: "Center-Out Wipe"
        case .liquidFill: "Liquid Fill"
        case .glossLightSweep: "Gloss Sweep"
        case .chromaticSplitSweep: "Chromatic Split"
        case .dualBorderNeonTube: "Neon Tube"
        case .spotlightCutout: "Spotlight"
        case .laserScanline: "Laser Scan"
        case .bouncingBallGuide: "Bouncing Ball"
        case .calligraphyBrushReveal: "Brush Reveal"
        case .halftonePopFill: "Comic Pop"
        }
    }

    var help: String {
        switch self {
        case .instant: "Each syllable changes its color at once (\\k)"
        case .smoothSweep: "The color sweeps across each syllable (\\kf)"
        case .outlineLead: "The outline of a syllable shows only once it is sung (\\ko)"
        case .verticalGradient: "Sung syllables shade from the sung color to the one that comes next (stacked \\clip)"
        case .dualLayerGlow: "A soft glow below each syllable swells while it is sung"
        case .reverseFade: "Each syllable lights up at once and fades back"
        case .centerOutWipe: "The color opens from the middle of each syllable to both sides"
        case .liquidFill: "The color rises in each syllable like water in a glass"
        case .glossLightSweep: "A narrow light passes over each syllable"
        case .chromaticSplitSweep: "Cyan and magenta copies close in on each syllable while the color sweeps across it"
        case .dualBorderNeonTube: "Each syllable lights up like a neon tube, with white edges and a wide glow"
        case .spotlightCutout: "A light passes over each syllable, and the rest of it stays dark"
        case .laserScanline: "A thin line of light uncovers the color from the top down"
        case .bouncingBallGuide: "A ball lands on each syllable when it is sung"
        case .calligraphyBrushReveal: "The color comes in slanted strokes, as from a brush"
        case .halftonePopFill: "Thick black edges and a colored shadow snap in, as in a comic"
        }
    }
}

extension KaraokeParticleShape {
    var title: String {
        switch self {
        case .sparkle: "Sparkle"
        case .star: "Star"
        case .heart: "Heart"
        case .sakuraPetal: "Sakura Petal"
        case .bokeh: "Bokeh"
        case .musicNote: "Music Note"
        case .diamond: "Diamond"
        case .feather: "Feather"
        case .ember: "Ember"
        case .lightning: "Lightning"
        case .bubble: "Bubble"
        case .confetti: "Confetti"
        case .snowflake: "Snowflake"
        case .raindrop: "Raindrop"
        case .flameWisp: "Flame"
        case .butterfly: "Butterfly"
        case .crescentMoon: "Crescent Moon"
        case .pixelSquare: "Pixel"
        }
    }
}

extension KaraokeParticlePath {
    var title: String {
        switch self {
        case .orbitingAura: "Orbiting Aura"
        case .risingFloat: "Rising Float"
        case .fallingDrift: "Falling Drift"
        case .radialBurst: "Radial Burst"
        case .syllableTrail: "Syllable Trail"
        case .sineRibbon: "Sine Ribbon"
        case .twinkleHalo: "Twinkle Halo"
        case .fireworksBurst: "Fireworks"
        case .snowfallDrift: "Snowfall"
        case .cometStreak: "Comet Streak"
        case .matrixRain: "Matrix Rain"
        }
    }

    var help: String {
        switch self {
        case .orbitingAura: "The shapes circle around each syllable"
        case .risingFloat: "The shapes float up from each syllable"
        case .fallingDrift: "The shapes fall past each syllable and sway"
        case .radialBurst: "The shapes burst out of the middle of each syllable"
        case .syllableTrail: "The shapes follow the singing along each syllable"
        case .sineRibbon: "The shapes travel along each syllable in a wave"
        case .twinkleHalo: "The shapes stay around each syllable and twinkle"
        case .fireworksBurst: "A shape rises from each syllable and bursts into sparks that fall"
        case .snowfallDrift: "The shapes drift down slowly past each syllable"
        case .cometStreak: "The shapes streak across each syllable with a long tail"
        case .matrixRain: "The shapes fall in straight columns over each syllable"
        }
    }
}

extension KaraokeComplexity {
    var tone: StatusTone {
        switch self {
        case .light: .ready
        case .medium: .info
        case .heavy: .warning
        }
    }

    var help: String {
        switch self {
        case .light: "Light: one or two events for each line. Every player draws it"
        case .medium: "Medium: up to \(Self.mediumLimit) events for a usual line"
        case .heavy: "Heavy FX: more than \(Self.mediumLimit) events for a usual line, or many moving clips. Slow players and TVs can drop frames"
        }
    }
}

// MARK: - 19h

extension GradientTarget {
    var title: String {
        switch self {
        case .fill: "Letters"
        case .outline: "Outline"
        case .both: "Both"
        }
    }
}

extension GradientMode {
    var title: String {
        switch self {
        case .vertical: "Top to Bottom"
        case .horizontalLine: "Along the Line"
        case .horizontalPerSyllable: "In Each Syllable"
        case .perCharacterStep: "Letter by Letter"
        }
    }

    var help: String {
        switch self {
        case .vertical: "The colors go from the top of the letters to the bottom (stacked \\clip)"
        case .horizontalLine: "The colors go from one end of a row to the other"
        case .horizontalPerSyllable: "Every syllable has all of the colors"
        case .perCharacterStep: "Every letter is one step further, also in the next row"
        }
    }
}

extension PopReturnVariant {
    var title: String {
        switch self {
        case .crispScalePop: "Crisp Pop"
        case .popWhiteBorderFlash: "White Edge Flash"
        case .elasticOvershoot: "Elastic"
        case .popGlowHalo: "Glow Halo"
        case .tiltPop: "Tilt Pop"
        case .perCharacterWavePop: "Letter Wave"
        case .squashPop: "Squash Pop"
        }
    }

    var help: String {
        switch self {
        case .crispScalePop: "Each syllable jumps to a larger size and back"
        case .popWhiteBorderFlash: "Each syllable jumps up with white edges for a moment"
        case .elasticOvershoot: "Each syllable swings back past its size like a spring"
        case .popGlowHalo: "Each syllable jumps up, and a soft glow spreads out below it"
        case .tiltPop: "Each syllable jumps up with a quick tilt"
        case .perCharacterWavePop: "The letters of each syllable jump up one after the other"
        case .squashPop: "Each syllable ducks first and then jumps up"
        }
    }
}

extension GlowOutlineVariant {
    var title: String {
        switch self {
        case .softDissolveHollow: "Soft Dissolve"
        case .flashFlareToHollow: "Flash Flare"
        case .popPlusHollow: "Pop to Outline"
        case .neonPulseHollow: "Neon Pulse"
        case .lingerPostSyllable: "Linger"
        }
    }

    var help: String {
        switch self {
        case .softDissolveHollow: "The inside of each syllable fades while it is sung, and its glowing edges stay"
        case .flashFlareToHollow: "Thick white edges flare up and leave a thin glowing outline"
        case .popPlusHollow: "Each syllable jumps up with white edges and lands as an outline"
        case .neonPulseHollow: "Each syllable is an outline at once, and its glow pulses"
        case .lingerPostSyllable: "Each syllable stays full while it is sung, and becomes an outline after it"
        }
    }
}

extension PopOffStructure {
    var title: String {
        switch self {
        case .detachOnly: "Letters Leave"
        case .twoLayerLeaveBehind: "Copy Leaves"
        }
    }

    var help: String {
        switch self {
        case .detachOnly: "The sung letters fall away themselves, and nothing stays"
        case .twoLayerLeaveBehind: "The line stays, and a copy in the layer above pops off it"
        }
    }
}

extension DetachGranularity {
    var title: String {
        switch self {
        case .singleCharacter: "Letters"
        case .multiCharacterChunk: "Two or Three Letters"
        case .wholeSyllable: "Syllables"
        }
    }
}

extension PopOffPhysics {
    var title: String {
        switch self {
        case .gravityArcDrop: "Arc Drop"
        case .straightPlunge: "Straight Down"
        case .windScatter: "Wind"
        case .shrinkOutTumble: "Shrink & Tumble"
        case .flip3DFall: "3D Flip"
        case .floatUpEvaporate: "Float Up"
        }
    }

    var help: String {
        switch self {
        case .gravityArcDrop: "Up a little first, and then down in a tumble"
        case .straightPlunge: "Straight down, faster and faster"
        case .windScatter: "Down and to the side, as in the wind"
        case .shrinkOutTumble: "Up and around while they get small"
        case .flip3DFall: "Down while they turn over"
        case .floatUpEvaporate: "Up, out of focus, like steam"
        }
    }
}

extension KaraokeBackdropShape {
    var title: String {
        switch self {
        case .hollowRing: "Ring"
        case .hexagon: "Hexagon"
        case .underlineBar: "Bar"
        case .brushstroke: "Brushstroke"
        case .lensFlare: "Lens Flare"
        default: particle?.title ?? rawValue
        }
    }
}

extension BackdropPopVariant {
    var title: String {
        switch self {
        case .hollowExpandingRipple: "Ripple"
        case .solidStampPop: "Stamp"
        case .doubleRingShockwave: "Shockwave"
        case .rotatingShapeBloom: "Turning Bloom"
        case .popAndHold: "Pop & Hold"
        case .preSyllableAnticipation: "Closing In"
        case .glowingUnderlineBar: "Underline"
        case .brushstrokeWipe: "Brush Wipe"
        case .lensFlareGlint: "Glint"
        case .equalizerBars: "Equalizer"
        case .spotlightBeam: "Light Beam"
        case .auraFlameBackdrop: "Aura"
        }
    }

    var help: String {
        switch self {
        case .hollowExpandingRipple: "Outlines of the shape spread out behind each syllable"
        case .solidStampPop: "The shape pops up behind each syllable and fades"
        case .doubleRingShockwave: "Two outlines of the shape burst out close behind each other"
        case .rotatingShapeBloom: "The shape grows and turns behind each syllable"
        case .popAndHold: "The shape pops up behind each syllable and stays until the line ends"
        case .preSyllableAnticipation: "An outline closes in on each syllable just before it is sung"
        case .glowingUnderlineBar: "A glowing bar grows below each syllable"
        case .brushstrokeWipe: "A stroke of paint is drawn behind each syllable"
        case .lensFlareGlint: "A glint flashes at the corner of each syllable"
        case .equalizerBars: "Small bars move up and down behind each syllable"
        case .spotlightBeam: "A soft beam of light passes behind each syllable"
        case .auraFlameBackdrop: "The shape flickers behind each syllable like a flame"
        }
    }
}
