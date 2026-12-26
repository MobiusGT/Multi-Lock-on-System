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
    nonisolated func help(isExit: Bool) -> String {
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
        case .eyecatchPlate: isExit ? "The title plate carries the line away" : "A two-tone title plate swings in behind the line"
        case .previewCuts: isExit ? "The full line cuts to three cropped flashes" : "Three cropped flashes settle into the full line"
        case .celStack: isExit ? "Ink, color and shadow slide apart" : "Ink, color and shadow slide into register"
        case .filmLeader: isExit ? "A circular countdown wipes the line away" : "A circular leader counts down to the line"
        case .storyboardToFinal: isExit ? "The color drains back into a sketch" : "A sketch grid gives way to full color"
        case .crtPowerOff: isExit ? "The picture shrinks to a scan line and a glowing dot" : "A bright dot opens into a scan line and the full picture"
        case .bladeRain: isExit ? "Swords lift away and release the words" : "A falling sword pins each word in a shower of sparks"
        case .floorUppercut: isExit ? "Syllables fall back into a ripple along the floor" : "A ripple along the floor lifts each syllable"
        case .flashStepApproach: isExit ? "The line blinks away in three jumps" : "The line blinks closer in three jumps"
        case .chainHaul: isExit ? "Chains haul the line off to the side" : "Chains pull the line in and snap taut"
        case .decoySwap: isExit ? "A puff of smoke swaps the line for a tumbling log" : "Smoke clears to reveal the line in place of a log"
        case .wallBreak: isExit ? "Flying bricks close over the line" : "The line breaks through a wall of bricks"
        case .cutInStrip: isExit ? "A slanted stripe carries the line away" : "The line rides in on a slanted stripe of color"
        case .catapultLaunch: isExit ? "The line streaks back along the launch rail" : "Deck lights go green and the line takes off"
        case .dockingLatch: isExit ? "The clamps release as the line contracts" : "Four clamps lock onto the corners"
        case .hangarLift: isExit ? "The platform lowers the line past warning lights" : "A steel platform lifts the line past warning lights"
        case .dropPods: isExit ? "Capsules close around the line and lift off" : "Capsules land and their doors swing open"
        case .selfDestruct: isExit ? "A countdown flashes white to clear the line" : "A countdown flashes white to reveal the line"
        case .printHead: isExit ? "A nozzle removes the line from the top down" : "A nozzle prints the line from the bottom up"
        case .hingeUnfold: isExit ? "Letters fold away on alternating hinges" : "Letters unfold a quarter turn on alternating hinges"
        case .drawnHeartOrStar: isExit ? "A spark retraces the outline as the letters vanish" : "A spark draws a heart or a star around the line"
        case .grimoire: isExit ? "Letters sink into a book as it closes" : "Letters rise from the pages of a glowing book"
        case .bloomingBud: isExit ? "Petals fold over the fading line" : "Translucent petals open around the line"
        case .keyholeOfLight: isExit ? "The line shrinks into a keyhole and the key turns" : "A turning key releases rays of light"
        case .midnightStrike: isExit ? "The clock strikes midnight as the line turns to dust" : "Twelve ticks light up the line at midnight"
        case .teleportPad: isExit ? "Light rings take the letters back to the pad" : "Light rings scan the line from the ground up"
        case .swallowedByShadow: isExit ? "A pool of shadow swallows the line" : "The line rises out of a rippling shadow"
        case .endlessSlidingDoors: isExit ? "Painted doors close in pairs" : "Painted doors slide apart in pairs"
        case .candleOut: isExit ? "A gust blows out a flame and a ribbon of smoke rises" : "A curl of smoke becomes a flame and lights the line"
        case .crowBurst: isExit ? "Letters scatter into a flock of dark birds" : "A flock of dark birds gathers into letters"
        case .threadDescent: isExit ? "Fine threads pull the letters up and away" : "Fine threads lower each letter into place"
        case .burningPaper: isExit ? "An ember burns the line away, shedding ash" : "An ember burns across the page to reveal the line"
        case .loveLetter: isExit ? "The line slips into an envelope and the flap closes" : "The line slides out from under a sealed flap"
        case .passingTrain: isExit ? "A passing train hides the line" : "A passing train uncovers the line"
        case .umbrellaReveal: isExit ? "A spinning umbrella sweeps the line away" : "A spinning umbrella uncovers the line"
        case .classroomCurtain: isExit ? "Sunlit curtains draw together" : "Sheer curtains billow apart in the sunlight"
        case .scatteredPhotos: isExit ? "The row breaks into a fan of photos" : "White-bordered photos fan out and snap into a row"
        case .calendarTear: isExit ? "Calendar pages flutter back into a stack" : "Numbered calendar pages tear away"
        case .chalkEraser: isExit ? "An eraser wipes away the line" : "An eraser uncovers the line in a cloud of dust"
        case .wakingEyes: isExit ? "The letters blur as the eyelids close" : "Two eyelids part as the letters come into focus"
        case .windshieldWiper: isExit ? "Rain returns behind the wiper" : "A pivoting blade clears streaks of rain"
        case .shoreline: isExit ? "A foamy wave washes over the line" : "A foamy wave recedes to reveal the line"
        case .stageLift: isExit ? "The line drops through a trapdoor between sparks" : "Letters spring from a trapdoor between spark fountains"
        case .lightByLight: isExit ? "Concert lights go dark one by one" : "Concert lights switch on one by one"
        case .mirrorBall: isExit ? "Colored spots swirl away from the letters" : "Colored spots swirl together on the letters"
        case .marchingBandSplit: isExit ? "Syllables march away in alternating ranks" : "Syllables step into line in alternating ranks"
        case .encounterSpiral: isExit ? "Square tiles spiral outward over the line" : "Square tiles spiral inward to reveal the line"
        case .fallingBlocks: isExit ? "A row of blocks flashes and flies apart" : "Colored blocks fall into a row and flash"
        case .slotReels: isExit ? "Reels spin the syllables away" : "Spinning reels stop one syllable at a time"
        case .craneClaw: isExit ? "A claw lifts each word away" : "A mechanical claw lowers each word"
        case .bootLogo: isExit ? "A metallic gleam sends the line upward" : "A metallic gleam crosses the descending line"
        case .pipePop: isExit ? "Letters sink into emerald pipes" : "Letters rise out of emerald pipes"
        case .twinkleInTheSky: isExit ? "The line shrinks to a distant star" : "A distant star grows into the line"
        case .cartoonDash: isExit ? "Spinning wheels leave a puff of dust" : "The line skids to a stop on spinning wheels"
        case .giantMallet: isExit ? "A wooden mallet squashes the line flat" : "The line springs up as the mallet lifts"
        case .bananaSlip: isExit ? "A banana peel sends the line sliding sideways" : "The line slides in and regains its balance"
        case .fishingHook: isExit ? "A hook catches the line and lifts it away" : "A hook lowers the line and lets go"
        case .driftPark: isExit ? "The line skids away, leaving two tire marks" : "The line skids sideways into place"
        case .checkeredFlag: isExit ? "A checkered ribbon sweeps over the line" : "A waving checkered ribbon uncovers the line"
        case .finishTape: isExit ? "Two halves of a ribbon snap shut over the line" : "The line breaks through a taut ribbon"
        case .serifTitleCard: isExit ? "The line cuts to a stark card with tall letters" : "A stark card with tall letters cuts to the line"
        case .flashCardCuts: isExit ? "Crimson, black and white cards flick past in place of the line" : "Crimson, black and white cards flick past before the line"
        case .hugeLetters: isExit ? "The line gives way to its own letters at a huge size, one after another" : "Letters of the line flash past at a huge size, one after another"
        case .redSlabTitles: isExit ? "Red slabs slam over the line with heavy letters" : "Red slabs and heavy letters slam in, then part"
        case .jazzColorBlocks: isExit ? "Flat color panels cut in on the beat until the line is covered" : "Flat color panels cut away on the beat"
        case .recordScratch: isExit ? "The line jerks back over a spinning record and slips away" : "The line jerks back over a spinning record and drops in on the beat"
        case .freezeNameCard: isExit ? "A slanted banner names the frozen line before it goes" : "A bright frame freezes the line and a slanted banner names it"
        case .steelDoorSlam: isExit ? "Two steel doors slide shut with a clang" : "Two steel doors shake and slide open"
        case .shiftingCastleRooms: isExit ? "Timber rooms swing shut and turn away with the line" : "Timber rooms turn into place and swing open"
        case .endlessTatamiRooms: isExit ? "The line sinks back through room after room" : "Room after room rushes past until the line is there"
        case .doorInTheRuins: isExit ? "The line returns to a starry dusk and the weathered door closes" : "A weathered door opens to a starry dusk and the line spreads from it"
        case .fourColorDoorDial: isExit ? "The last color closes and the dial clicks back through the others" : "A dial clicks through four colors and the last one opens"
        case .pinkDoor: isExit ? "The line glides back through a pink door, which closes" : "A pink door swings open and the line glides out"
        case .truthGate: isExit ? "Dark hands and carved stone doors close over the line" : "Carved stone doors part slowly on a pale glow and dark hands"
        case .upsideDownCastle: isExit ? "The castle above turns away and takes its light along" : "Light falls on the line from a castle that hangs upside down"
        case .sunbeamInTheRain: isExit ? "Clouds close over the light and the rain returns" : "Rain and clouds part for a warm beam of light"
        case .nameReturn: isExit ? "The line lifts off as ink strokes and settles on a parchment" : "Ink strokes peel off a parchment and settle into the line"
        case .treeOvernight: isExit ? "The canopy behind the line shrinks back to a sprout" : "A sprout shoots up into a wide green canopy behind the line"
        case .sealIntoCard: isExit ? "Ribbons draw the line into a gilded card, which turns shut" : "A gilded card turns over and ribbons carry the line out"
        case .fiveSealedPieces: isExit ? "A burst of light folds the line back into five gilded cards" : "Five gilded cards fan out, snap together and burst into light"
        case .capsuleToss: isExit ? "The line goes up in smoke and a capsule flies away" : "A capsule flies in an arc and pops into smoke and the line"
        case .twoFingerTeleport: isExit ? "The line shivers into thin streaks and is gone" : "Thin streaks snap together into the line"
        case .shellOfSand: isExit ? "Walls of sand close around the line and crush to dust" : "A shell of sand swells up and breaks open"
        case .cloudSplitter: isExit ? "Two banks of clouds close over the line" : "One strike splits a bank of clouds in two"
        case .threeMachineCombine: isExit ? "The line breaks up into three machines that fly off" : "Three machines dock in an order that depends on the line"
        case .armorFromStatue: isExit ? "The plates around the line fly back into a crest" : "A crest breaks into plates that lock around the line"
        case .fallingColony: isExit ? "A huge cylinder falls and takes the line with one white flash" : "A huge cylinder falls, and one white flash later the line is there"
        case .spaceDivide: isExit ? "The floor closes and leaves only a seam of light" : "A seam of light splits the floor and pushes it apart"
        case .daysLeft: isExit ? "A counter runs from three to one in place of the line" : "A counter runs from three to one before the line"
        case .burntToWhiteAsh: isExit ? "The letters turn chalk white and crumble to ash and embers" : "Ash and embers gather into chalk-white letters that regain their color"
        case .centerStageMark: isExit ? "The crown lifts off and the pink tape on the floor is pulled up" : "Pink tape marks the spot and a golden crown drops above the line"
        case .pictogramCrowd: isExit ? "A crowd of sign figures walks together over the line" : "A crowd of sign figures walks apart around the line"
        case .cardSweep: isExit ? "A hand sweeps the line away like a card" : "A hand deals the line in from the side like a card"
        case .todaysResult: isExit ? "A red seal slams down on the line and takes it along" : "A red seal slams down with a burst of ink and leaves the line"
        case .pleaseStandBy: isExit ? "A test card interrupts the line" : "A test card interrupts the picture and cuts to the line"
        case .wrongShow: isExit ? "A pastel ribbon of another show closes over the line" : "A pastel ribbon of another show tears apart over the line"
        case .everyoneBackInside: isExit ? "Syllables hop into a small house that gives way and bounces" : "Syllables hop out of a small house that bounces along"
        case .splitPanelRally: isExit ? "Comic panels slam over the line shot by shot" : "Comic panels slam in and leave shot by shot"
        case .conceptSketch: isExit ? "The line fades back to pencil lines and pale washes" : "Pencil lines and pale washes put the line together"
        case .endlessLoop: isExit ? "The line leaves twice, and one time is a little different" : "The line comes in twice, and the second time is a little different"
        case .goldLeafPainting: isExit ? "Golden spirals and tiles fold up around the line" : "Golden spirals and tiles bloom around the line"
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
