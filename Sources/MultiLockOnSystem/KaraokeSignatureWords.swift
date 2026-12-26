import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19n What signature effects, transitions and handoffs are called

extension KaraokeSignatureCategory {
    var kinds: [KaraokeSignatureFXKind] { KaraokeSignatureFXKind.allCases.filter { $0.category == self } }
}

extension KaraokeSignatureFXKind {
    var help: String {
        switch self {
        case .seesaw3D: "The two ends of the line come closer in turns, like a seesaw"
        case .doubleFlipVanish720: "Each syllable turns over twice after it is sung, and is gone"
        case .cameraBeatPulse: "All of the line comes a little closer on each syllable"
        case .carouselOrbit3D: "Each syllable turns past you while it is sung"
        case .dominoWaveFlip: "One syllable after the other turns over once"
        case .rotateDown360: "Each sung syllable turns once around, falls faster and faster and is gone"
        case .growingGlowWake: "A soft copy grows behind each sung syllable and sinks"
        case .ghostLaunchDirectional: "Copies of each sung syllable fly off, to one side or to all of them"
        case .chromaticFanSplit: "A red, a green and a blue copy open to one side like a fan"
        case .detachingLetterAuras: "Copies of single letters leave the picture one by one"
        case .spiralVortexPeel: "Copies of the letters come off in a spiral"
        case .mirrorFloorReflection: "The line has a reflection below it, as on a wet floor"
        case .echoStrobeTrail: "Copies light up in the same place shortly after each other"
        case .hollowOutlineFill: "Letters are only an outline until they are sung"
        case .verticalRubberStretch: "Each syllable gets tall like rubber and comes back"
        case .slingshotDipBurst: "Each syllable goes down first and then bursts toward you. A faint one stays"
        case .rotatingMergeBackground: "A large copy turns behind each syllable and becomes one with it"
        case .dropInCollisionExplode: "A copy flies in, hits the dark syllable and lights it up with sparks"
        case .windSweptStardust: "Fine dust blows off each sung syllable"
        case .syllableToMist: "Each sung syllable turns into smoke, petals, snow, ash, stars or drops"
        case .driveParticleSurge: "Columns of light rise around each sung syllable"
        case .emblemBannerFrame: "Two bars open above and below the line, with a crest at one end"
        case .microJitterPop: "Each syllable starts large, shaking and in two colors"
        case .octagonalBarrier: "Amber octagons ripple, form a wall or crack apart as the line leaves"
        case .prismaticWing: "Choose twin rainbow ribbons or an asymmetric nanomachine surge"
        case .plasmaWings: "White-hot plumes flare from each syllable or the center of the line"
        case .orbitalPyramidShield: "Four pylons fly in and project an emerald shield"
        case .cyberJack: "A grid lights up and the line contracts into a node that races away"
        case .powerAura: "Raise flames and lightning around a syllable or across the line"
        case .seraphPlume: "Five pearl feathers turn and drift down from each syllable"
        case .missileSwarm: "Looping contrails converge in a small burst of sparks"
        case .timeStopGears: "Brass gears pause on the longest syllable"
        case .domainHorizon: "Monoliths float over a glowing floor behind the line"
        case .spiritChain: "Metal links rattle on each beat and fly apart at the end"
        case .cathedralMosaic: "Colored glass assembles into a rose window"
        case .mangaImpact: "Radial strokes frame each beat at the edges of the picture"
        case .elementalForce: "Fire, water, lightning, wind, ice, earth, blossom or light around each syllable, in four styles each"
        case .balloonInflatePop: "Each syllable swells into a shiny balloon and pops as it ends"
        case .neonTubeIgnite: "Dark glass tubes flicker twice and light up as they are sung"
        case .kintsugiCrackGlow: "Letters turn to dark ceramic, and seams of gold run across them"
        case .constellationMap: "A star lights up for each syllable, and threads of light join them into a map"
        case .spectrumBars: "Bars dance behind each syllable. They follow the voice with Follow the Sound"
        case .terminalCursor: "A block cursor stamps each syllable in glowing phosphor and blinks behind it"
        case .mercuryDrip: "The letters turn to liquid silver, sag and drip"
        case .rubberHoseMarch: "Every syllable hops and squashes in time, like an old cartoon"
        }
    }

    /// Of the picker for its options. Empty for an effect that has none.
    var optionTitle: String {
        switch self {
        case .seesaw3D: "Rhythm"
        case .doubleFlipVanish720, .dominoWaveFlip, .rotatingMergeBackground: "Turns"
        case .rotateDown360: "Falls"
        case .ghostLaunchDirectional: "Direction"
        case .chromaticFanSplit, .detachingLetterAuras: "Side"
        case .dropInCollisionExplode: "Comes From"
        case .emblemBannerFrame: "Crest"
        case .hollowOutlineFill: "After It Is Sung"
        case .syllableToMist: "Mist"
        case .driveParticleSurge, .plasmaWings, .powerAura: "Colors"
        case .octagonalBarrier, .prismaticWing, .balloonInflatePop: "Mode"
        case .elementalForce, .neonTubeIgnite, .kintsugiCrackGlow, .constellationMap, .spectrumBars, .terminalCursor, .mercuryDrip, .rubberHoseMarch: ""
        case .orbitalPyramidShield, .cyberJack, .seraphPlume, .missileSwarm, .timeStopGears, .domainHorizon, .spiritChain, .cathedralMosaic, .mangaImpact: ""
        case .cameraBeatPulse, .carouselOrbit3D, .growingGlowWake, .spiralVortexPeel, .mirrorFloorReflection, .echoStrobeTrail, .verticalRubberStretch, .slingshotDipBurst,
             .windSweptStardust, .microJitterPop: ""
        }
    }

    /// What there is to switch on or off, with an explanation.
    var toggle: (title: String, help: String)? {
        switch self {
        case .plasmaWings: ("Line Center", "Start the wings in the middle of the line")
        case .powerAura: ("Climax Tremor", "Shake the line slightly on the longest syllable")
        case .mangaImpact: ("Two-Frame Flash", "Add a brief contrast flash on each beat, about two frames at 24 fps")
        case .cameraBeatPulse: ("Follow the Voice", "Louder syllables bring the line closer. The exported .ass keeps the result and needs no audio")
        case .dominoWaveFlip: ("On the Way Out", "The syllables turn over after the line was sung, not before it")
        case .rotateDown360: ("Counter-Clockwise", "It turns the other way around")
        case .chromaticFanSplit: ("Wide Fan", "The copies go from 7 to 11 o’clock. Off, they go from 8 to 10")
        case .verticalRubberStretch: ("Keep the Volume", "A syllable gets narrower while it is tall")
        case .syllableToMist: ("Sweep Back", "The mist blows back over the syllables that were sung. Off, it rises")
        case .emblemBannerFrame: ("Beaded Rail", "A row of beads fills below the line while it is sung")
        case .neonTubeIgnite: ("Buzz While Lit", "The light trembles until the syllable is over")
        case .constellationMap: ("Keep the Map", "Stars and threads stay until the line is gone. Off, they fade one by one")
        case .spectrumBars: ("Floor Reflection", "The bars have a reflection below them. Off, a mark shows the highest level")
        case .terminalCursor: ("Type It In", "Nobody sees a syllable before the cursor gets there")
        case .rubberHoseMarch: ("March Along", "The syllables next to the sung one keep time with small steps")
        default: nil
        }
    }

    /// The names of its colors.
    func colorTitle(_ place: Int) -> String { usualColors.count == 1 ? "Color" : category == .creative ? ["Main Color", "Accent"][min(place, 1)] : ["First Copy", "Second Copy", "Third Copy"][min(place, 2)] }
}

extension KaraokeSignatureDial.Role {
    var title: String {
        switch self {
        case .angle: "Angle"
        case .beat: "Beat"
        case .turns: "Turns"
        case .time: "Time"
        case .size: "Size"
        case .depth: "Depth"
        case .stagger: "Delay"
        case .drift: "Sinks"
        case .distance: "Distance"
        case .blur: "Blur"
        case .height: "Height"
        case .radius: "Radius"
        case .opacity: "Opacity"
        case .offset: "Gap"
        case .count: "Copies"
        case .width: "Thickness"
        case .stretch: "Stretch"
        case .dip: "Dip"
        case .burst: "Burst"
        case .anchor: "What Stays"
        case .sparks: "Sparks"
        case .wind: "Wind"
        case .density: "Density"
        case .jitter: "Jitter"
        }
    }

    var help: String {
        switch self {
        case .angle: "How far it turns"
        case .beat: "The time from one side to the other"
        case .turns: "How often it turns over"
        case .time: "How long it takes"
        case .size: "How large it gets"
        case .depth: "How much closer it comes"
        case .stagger: "How much later each one starts than the one before it"
        case .drift: "How far it sinks"
        case .distance: "How far the copies go"
        case .blur: "How soft the copies are"
        case .height: "How high the light goes"
        case .radius: "How wide the spiral is"
        case .opacity: "How clear the reflection is"
        case .offset: "The room between the line and its reflection"
        case .count: "How many copies there are"
        case .width: "How thick the lines are"
        case .stretch: "How tall a syllable gets"
        case .dip: "How far a syllable goes down first"
        case .burst: "How large a syllable gets"
        case .anchor: "How much of the syllable stays afterward"
        case .sparks: "How many sparks there are"
        case .wind: "How far the dust is blown"
        case .density: "How many shapes each syllable has"
        case .jitter: "How far the letters are from their place"
        }
    }
}

// MARK: Whole lines

extension KaraokeWholeLineTransition {
    func help(isExit: Bool) -> String {
        switch self {
        case .conveyorRibbon: isExit ? "Rolls on and out of the picture" : "Rolls in from the edge of the picture"
        case .gravitySlamBounce: isExit ? "Drops away as if a trapdoor opened" : "Falls into place, gives way and bounces"
        case .shatterReassembly: isExit ? "Breaks into letters that fly to the edges of the picture" : "Letters from the edges of the picture lock into place"
        case .cinematicLetterbox: isExit ? "Two thin bars close over it" : "Two thin bars part and uncover it"
        case .magneticVacuum: isExit ? "Is drawn together into one spark" : "Is pulled in and stretched, and snaps to its place"
        case .pageFlipRevolving: isExit ? "Turns away around its middle" : "Turns in around its middle"
        case .crossWipeCurtain: isExit ? "Goes behind a seam of light" : "Comes out behind a seam of light"
        case .hyperBeamSweep: "Choose an energy charge orb or a tactical pulse emitter, and a palette such as Emerald Charge Cannon"
        case .angelicWings: "White wings fold and unfold in a flurry of feathers"
        case .saberCrossCut: "An energy blade leaves a glowing seam"
        case .cycloneFunnel: "A whirlwind lifts and drops the syllables"
        case .cascadeCurtain: "Foaming water pours down across the line"
        case .mirrorShatter: "A reflection breaks into shards or turns at a mirror seam"
        case .lockOnHUD: "Brackets turn red as they lock onto each syllable"
        case .starfieldJump: "The line rushes through streaks of starlight"
        case .mangaPanel: "A slanted panel slides past a screen of dots"
        case .vhsTracking: "The text slips sideways under bands of video noise"
        case .dimensionalPortal: "The line spins through rings of light"
        case .sumiBrush: "A broad ink brush sweeps across the words"
        case .scrollUnroll: "A painted scroll rolls along the row"
        case .battleShutter: "Two rows of shutters meet along the middle"
        case .balloonFloatPop: isExit ? "Each letter floats up in a balloon, and they pop from left to right" : "Each letter floats in from below in a balloon that pops at its place"
        case .splitFlapBoard: isExit ? "Flaps fall three times over each letter, until the board is empty" : "Flaps fall three times until each letter is there"
        case .paperPlaneFold: isExit ? "Is folded flat and flies out of the picture as a paper plane" : "A paper plane lands and unfolds into the line"
        case .cardFlip: isExit ? "Each syllable is on a card that turns its back to you" : "A card for each syllable turns over and shows it"
        case .velvetCurtain: isExit ? "A curtain closes over it, or two spotlights leave it" : "A curtain parts, or two spotlights cross and find it"
        }
    }
}

extension KaraokeLineHandoffMode {
    var help: String {
        switch self {
        case .none: "Every line comes and goes on its own"
        case .knockOff: "The next line comes in and knocks this one out of its place"
        case .slashIntoPieces: "A blade of light cuts this line into bands, and the next line is behind it"
        case .batonPass: "The last syllable arcs across and lands as the first syllable of the next line"
        case .sharedLetters: "Matching letters glide into their new spots while other letters crossfade"
        case .zipper: "A metallic zipper pulls across the seam, closing this line out as the next zips in"
        case .orbitSwap: "Both lines circle around a shared midpoint in opposing elliptical arcs"
        case .gearMesh: "Both lines pivot along opposing rotational arcs like interlocking gears"
        case .dripAndPool: "This line melts into glossy droplets at the baseline, and the next rises from the pool"
        case .eclipsePass: "The next line sweeps across as a backlit silhouette with a rim halo, then blooms into color"
        case .tugOfWar: "A taut braided rope yanks this line off one edge while hauling the next onto the stage"
        case .tagTeamSwing: "Both lines pivot smoothly together around a shared corner hinge"
        case .seesawToss: "The next line drops onto a fulcrum bar, flinging this line spinning upward and away"
        case .samePoleMagnets: "Magnetic field pulses repel this line rapidly off-screen before the next touches it"
        case .foldAndPass: "This line folds flat into a paper note that glides over and unfolds into the next line"
        case .mirrorPoseFusion: "Both lines mirror each other, slide together into a bright flash, and resolve as the next"
        case .clapSwap: "A radial shockwave clap flashes at the seam and both lines swap instantaneously"
        case .twilightBodySwap: "Both lines cross through an amber-violet dusk veil while trading colors mid-crossing"
        case .otherSelf: "A luminous translucent outline rises behind this line and steps forward into solid opacity"
        case .crossCounter: "Both lines lunge diagonally into an impact burst, and this line recoils and drops away"
        case .equalTrade: "Glowing blue-white geometric rings dissolve this line into sparks to rebuild the next"
        case .worldlineShift: "Warm amber tube digits roll rapidly across the seam before locking in the next line"
        case .twoBirdsOneWing: "Crimson and azure half-wings glide in from opposite edges and interlock behind the lines"
        case .hotAndColdSplash: "A coral and aqua splash burst washes across this line and unveils the next"
        case .purifyingArrow: "A rose-pink energy arrow fires across the gap and lights up the next line with petals"
        }
    }
}

extension KaraokeKnockOffDirection {
    var title: String {
        switch self {
        case .left: "Left"
        case .right: "Right"
        case .top: "Up"
        case .bottom: "Down"
        case .topLeft: "Up Left"
        case .topRight: "Up Right"
        case .bottomLeft: "Down Left"
        case .bottomRight: "Down Right"
        }
    }
}

extension KaraokeKnockOffPhysics {
    var title: String {
        switch self {
        case .billiardBump: "Billiard"
        case .dominoTopple: "Domino"
        case .slidingPush: "Push"
        case .springRicochet: "Spring"
        case .tumbleKnockAway: "Tumble"
        }
    }

    var help: String {
        switch self {
        case .billiardBump: "The next line stops at its place, and this one speeds away"
        case .dominoTopple: "This line falls over its far corner"
        case .slidingPush: "Both lines move together, edge to edge"
        case .springRicochet: "The next line goes a little too far and springs back"
        case .tumbleKnockAway: "This line spins and falls out of the picture"
        }
    }
}
