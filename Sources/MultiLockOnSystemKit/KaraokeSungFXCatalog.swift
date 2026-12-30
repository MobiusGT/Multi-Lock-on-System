import Foundation

// MARK: - 20j Sung effects

/// What happens around a syllable while it is sung, or along the whole line as it is sung. A new effect goes last, because its name is
/// kept in files and its place is its number.
public enum KaraokeSungFXKind: String, CaseIterable, Codable, Sendable {
    // Battle, E1–E11
    case fistBarrage, weightlessRubble, craterPress, delayedCut, bladeLock, pressureLean, droppedWeights, flashStep, risingGauge, powerReading, bandageUnwrap
    // Mecha & Cyber, E12–E21
    case overheatVent, toggleLamps, armorUp, cablePurge, phaseSync, blueprintTrace, radarSweep, wedgeDrones, cipherDecode, wireframeTurntable
    // Magical & Shoujo, E22–E30
    case transformationSilhouette, bowTieUp, compactFlash, stairsOfLight, outlineRunner, laceFrill, charmBracelet, roseCorners, incantationRing
    // Comedy, E31–E40
    case sweatDrop, angerVeinPop, gloomLines, googlyEyes, dizzyStars, escapingSoul, dustCloudBrawl, speechBubbles, sleepBubble, giantSoundLetters
    // Horror & Supernatural, E41–E47
    case eyesInTheDark, reachingHands, puppetStrings, webThreads, creepingVeins, hundredCandles, endlessGates
    // Old Japan, E48–E52
    case norenSway, kabukiStripes, paperScreenShadow, patternTiles, goldenCloudBands
    // Stage, Game & Everyday, E53–E60
    case fanChant, autographFlourish, danceTiles, noteHighway, viewfinder, instantPhoto, metroLine, snowGlobe

    // Shonen & Action, E61–E88
    case redBlueCollapse, blackSparkHit, untouchableGap, giantFoxBite, ripCordRev, cloneCrowd
    case handSignChain, paperBomb, blackCrescent, maskCreep, thousandPetalBlades, orbsFromEveryone
    case wantedPoster, sixStepThunder, sunDanceWheel, stretchyPinkElastic, waterDivination, percentToExplosion
    case halfFrostHalfFlame, snapIgnition, clapAndTransmute, ninePointStrike, alreadyOver, skippedSecond
    case strangePalette, riseFromTheShadow, colossalSteam, petrifySweep
    // Mecha & Sci-Fi, E89–E101
    case crossShapedBlast, threePanelVote, intuitionFlash, fallingSeedBurst, blazingPalm, spiralDrillBreak
    case polygonFlames, commandEye, glowingTubeDigits, vanishingCamouflage, cloudedHue, dataReskin
    case endlessPunch
    // Magic & Fantasy, E102–E111
    case fieldOfBlades, goldenArmory, stackedCircleExplosion, flowerFieldSpell, cartridgeLoad, ribbonMuskets
    case paperCollageLabyrinth, thrownRose, sixteenHitFlurry, returnPoint
    // Mood, Drama & Comedy, E112–E128
    case fortySeconds, countingDownBySeven, redSpiderLilies, grayCrowd, stillPatternFabric, medicineSellersScales
    case outOfStepReflection, hummingWires, colorlessToColor, deepWaterSilence, pencilSketchSeconds, puzzleLock
    case stoneOnTheBoard, curiosityVines, starPupil, socialMeltdown, xRayZap

    public enum Family: String, CaseIterable, Sendable {
        case battle = "Battle", mecha = "Mecha & Cyber", magical = "Magical & Shoujo", comedy = "Comedy", horror = "Horror & Supernatural"
        case oldJapan = "Old Japan", stage = "Stage, Game & Everyday"

        case shonenAction = "Shonen & Action", mechaSciFi = "Mecha & Sci-Fi"
        case magicFantasy = "Magic & Fantasy", moodDrama = "Mood, Drama & Comedy"

        public var title: String { rawValue }
        public var kinds: [KaraokeSungFXKind] { KaraokeSungFXKind.allCases.filter { $0.family == self } }
    }

    /// From 1 on.
    public var number: Int { (Self.allCases.firstIndex(of: self) ?? 0) + 1 }

    public var family: Family {
        switch number {
        case ...11: .battle
        case ...21: .mecha
        case ...30: .magical
        case ...40: .comedy
        case ...47: .horror
        case ...52: .oldJapan
        case ...60: .stage
        case ...88: .shonenAction
        case ...101: .mechaSciFi
        case ...111: .magicFantasy
        default: .moodDrama
        }
    }

    /// Drawn once for the line behind all of its texts, in the room of a scene, and not around each syllable.
    public var isLineWide: Bool {
        switch self {
        case .risingGauge, .toggleLamps, .radarSweep, .stairsOfLight, .charmBracelet, .roseCorners, .eyesInTheDark, .reachingHands, .hundredCandles, .endlessGates, .goldenCloudBands,
             .danceTiles, .noteHighway, .viewfinder, .metroLine, .snowGlobe: true
        case .orbsFromEveryone, .sixStepThunder, .percentToExplosion, .riseFromTheShadow, .colossalSteam,
             .crossShapedBlast, .threePanelVote, .endlessPunch, .fieldOfBlades, .goldenArmory,
             .stackedCircleExplosion, .flowerFieldSpell, .ribbonMuskets, .paperCollageLabyrinth, .fortySeconds,
             .countingDownBySeven, .redSpiderLilies, .grayCrowd, .hummingWires, .deepWaterSilence,
             .stoneOnTheBoard: true
        default: false
        }
    }

    /// Whether the letters of a syllable do something too, so each syllable needs events of its own.
    var movesText: Bool {
        switch self {
        case .fistBarrage, .weightlessRubble, .craterPress, .delayedCut, .pressureLean, .droppedWeights, .flashStep, .overheatVent, .armorUp, .cablePurge, .blueprintTrace, .cipherDecode,
             .transformationSilhouette, .angerVeinPop, .dizzyStars, .dustCloudBrawl, .giantSoundLetters, .puppetStrings, .norenSway, .paperScreenShadow, .fanChant, .instantPhoto: true
        case .blackSparkHit, .cloneCrowd, .thousandPetalBlades, .wantedPoster, .alreadyOver, .skippedSecond,
             .strangePalette, .petrifySweep, .fallingSeedBurst, .commandEye, .vanishingCamouflage, .cloudedHue,
             .dataReskin, .returnPoint, .grayCrowd, .stillPatternFabric, .outOfStepReflection, .colorlessToColor,
             .deepWaterSilence, .pencilSketchSeconds, .starPupil, .socialMeltdown, .xRayZap: true
        default: false
        }
    }

    public var title: String { info.title }
    public var help: String { info.help }
    /// What people may type to find it. Never shown.
    var tags: String { info.tags }

    private var info: (title: String, help: String, tags: String) {
        switch self {
        case .fistBarrage: ("Fist Barrage", "Ghostly punches hit the syllable from all sides and knock it about", "punch fists flurry rapid hits martial arts sparks")
        case .weightlessRubble: ("Weightless Rubble", "Pebbles and slabs of stone float up under a syllable and drop when it ends", "stones rocks levitate floating gravity power up debris")
        case .craterPress: ("Crater Press", "The syllable sinks into the ground, and its cracks stay until the line ends", "crater heavy cracked ground fissure weight stomp")
        case .delayedCut: ("Delayed Cut", "A glint, a short wait, and then the syllable comes apart in two and closes again", "slice sheath sword draw split halves iaido")
        case .bladeLock: ("Blade Lock", "Two crossed blades of energy grind against each other and throw sparks", "crossed swords clash duel grind sparks")
        case .pressureLean: ("Pressure Lean", "The syllables beside the one that is sung lean away from it", "force neighbors push bend aura wind pressure")
        case .droppedWeights: ("Dropped Weights", "Iron plates fall off the syllable, and it springs up without them", "training iron plates heavy release light")
        case .flashStep: ("Flash-Step", "The syllable is gone for a moment and comes back in from the other side", "vanish teleport speed dash blink disappear")
        case .risingGauge: ("Rising Gauge", "A gauge below the line fills up with each syllable and bursts on the last one", "energy bar meter charge fill limit super")
        case .powerReading: ("Power Reading", "A scanner locks on to the syllable while its numbers race up", "digits numbers level measure readout hud")
        case .bandageUnwrap: ("Bandage Unwrap", "Strips of cloth come off the syllable and flutter away", "cloth wrap mummy strips peel reveal seal")
        case .overheatVent: ("Overheat Vent", "The syllable glows white, slats open, and steam shoots out on both sides", "steam exhaust hot louver cooling radiator")
        case .toggleLamps: ("Toggle Lamps", "A lamp above each syllable switches from amber to green as it is sung", "indicator switch cockpit amber green status lights")
        case .armorUp: ("Armor Up", "Armored plates slide in from all sides and close around the syllable", "plates suit metal clamp shield docking")
        case .cablePurge: ("Cable Purge", "Thick cables come loose with a spark and swing away", "umbilical plug disconnect launch cord detach")
        case .phaseSync: ("Phase Sync", "Two waves run over the word and lock on to each other", "sine wave signal match resonance oscilloscope")
        case .blueprintTrace: ("Blueprint Trace", "Construction lines are drawn first, and then the letters fill in", "drafting technical drawing plan cyan dimensions architect")
        case .radarSweep: ("Radar Sweep", "A beam turns behind the line, and each syllable lights up as it passes", "sonar scan blip rotating detection")
        case .wedgeDrones: ("Wedge Drones", "Small drones circle the syllable and fire thin beams at it", "bits lasers orbit remote weapons converge")
        case .cipherDecode: ("Cipher Decode", "Invented signs flicker over the syllable until the real letters appear", "code scramble encrypted glyphs hacking computer")
        case .wireframeTurntable: ("Wireframe Turntable", "A solid made of thin lines turns behind the syllable", "polygon vector 80s retro computer graphics rotate cad")
        case .transformationSilhouette: ("Transformation Silhouette", "The syllable is a flat shape in all colors of the rainbow before it takes its own", "rainbow henshin silhouette glow sequence")
        case .bowTieUp: ("Bow Tie-Up", "Two satin ribbons come together and tie a bow", "ribbon satin knot present gift")
        case .compactFlash: ("Compact Flash", "A round mirror opens behind the syllable and throws a beam of light", "makeup mirror case beam jewel brooch")
        case .stairsOfLight: ("Stairs of Light", "A glowing step appears below each syllable, one higher than the other", "steps staircase climb heaven glow")
        case .outlineRunner: ("Outline Runner", "A bright spark runs once around the syllable", "border chase light perimeter trace")
        case .laceFrill: ("Lace Frill", "Fine lace opens around the word", "frills scallop trim dress doily maid")
        case .charmBracelet: ("Charm Bracelet", "A chain hangs along the line, with a small charm for each syllable", "jewelry chain pendant star heart keepsake")
        case .roseCorners: ("Rose Corners", "Roses with thorns open in the four corners around the line", "thorns flowers corner frame gothic romance")
        case .incantationRing: ("Incantation Ring", "Small signs turn around the syllable in a shining ring", "spell circle runes chant orbit magic writing")
        case .sweatDrop: ("Sweat Drop", "A large blue drop swells beside the syllable and slides down", "embarrassed awkward nervous comic drip")
        case .angerVeinPop: ("Anger Vein Pop", "A red cross of veins throbs at the corner of the syllable", "angry mad cross mark temper annoyed")
        case .gloomLines: ("Gloom Lines", "Blue lines sink over the syllable from above", "depressed sad shadow despair vertical shading")
        case .googlyEyes: ("Googly Eyes", "Eyes open on the syllable, blink, and look toward the next one", "cartoon eyes blink glance funny face")
        case .dizzyStars: ("Dizzy Stars", "Small stars circle above the syllable while it sways", "stunned knocked out birds confused spin")
        case .escapingSoul: ("Escaping Soul", "A small ghost sighs and floats out of the last syllable", "spirit wisp faint exhausted leaves body")
        case .dustCloudBrawl: ("Dust-Cloud Brawl", "A cloud of dust rolls over the syllable, with stars and fists in it", "cartoon fight scuffle puff smoke")
        case .speechBubbles: ("Speech Bubbles", "A comic bubble around each syllable, round for soft ones and spiky for loud ones", "manga balloon shout talk dialogue")
        case .sleepBubble: ("Sleep Bubble", "A bubble grows with the syllable and pops when it ends", "nose snot snore nap tired zzz")
        case .giantSoundLetters: ("Giant Sound Letters", "Huge brush strokes of a sound slam in behind the word", "sfx onomatopoeia manga don gogogo menacing impact")
        case .eyesInTheDark: ("Eyes in the Dark", "Eyes open behind the line and follow the syllable that is sung", "watching stare shadow creepy monsters")
        case .reachingHands: ("Reaching Hands", "Dark hands rise from below and reach for the line", "zombie grasp shadows arms grave")
        case .puppetStrings: ("Puppet Strings", "Threads from above pull each hanging letter upright", "marionette strings control thread doll")
        case .webThreads: ("Web Threads", "Silver threads run from the last syllable to the next one", "spider silk cobweb spin strands")
        case .creepingVeins: ("Creeping Veins", "Dark veins grow out of the syllable", "corruption curse tendrils infection blood")
        case .hundredCandles: ("Hundred Candles", "A candle burns above each syllable and goes out as it is sung", "ghost stories flame smoke wax snuff")
        case .endlessGates: ("Endless Gates", "Red shrine gates glide past behind the line, one after the other", "torii shrine tunnel path inari")
        case .norenSway: ("Noren Sway", "Each syllable hangs on a shop curtain that swings as it is sung", "curtain shop cloth izakaya ramen indigo")
        case .kabukiStripes: ("Kabuki Stripes", "Bold red strokes of stage makeup shoot in behind the syllable", "kumadori face paint theater actor")
        case .paperScreenShadow: ("Paper-Screen Shadow", "The syllable is a shadow behind a paper screen until its light comes on", "shoji lattice silhouette lamp room")
        case .patternTiles: ("Pattern Tiles", "Tiles with waves, hemp leaves and arrow feathers unfold behind the word", "seigaiha asanoha yagasuri kimono traditional textile")
        case .goldenCloudBands: ("Golden Cloud Bands", "Flat bands of golden clouds drift behind the line, as on a folding screen", "suyari gasumi gold leaf byobu painting mist")
        case .fanChant: ("Fan Chant", "The crowd shouts HEY! above each syllable", "audience call response shout cheer concert crowd")
        case .autographFlourish: ("Autograph Flourish", "A pen draws loops below the line and signs it with a heart", "signature sign pen ink idol underline")
        case .danceTiles: ("Dance Tiles", "Squares of a dance floor light up below each syllable", "disco floor lights step pads neon")
        case .noteHighway: ("Note Highway", "Notes slide down their lanes and hit the bar as each syllable starts", "rhythm game lanes guitar hit bar music")
        case .viewfinder: ("Viewfinder", "The frame of a camera that records, with a focus mark on each syllable", "camera rec video recording autofocus reticle film")
        case .instantPhoto: ("Instant Photo", "A flash, and the syllable is in a tilted instant photo", "camera picture snapshot frame shutter")
        case .metroLine: ("Metro Line", "The map of a train line, whose stations light up one by one", "subway train station route map transit")
        case .snowGlobe: ("Snow Globe", "A dome of glass over the line, with snow that whirls up on held syllables", "glass dome snowflakes winter souvenir christmas")
        case .redBlueCollapse: ("Red-Blue Collapse", "Two orbs collide in a violet flash", "crimson azure energy blast")
        case .blackSparkHit: ("Black Spark Hit", "Black lightning kicks the letters back on impact", "crimson electric recoil")
        case .untouchableGap: ("Untouchable Gap", "Shards stop just short of the letters", "freeze barrier shards")
        case .giantFoxBite: ("Giant Fox Bite", "Two rows of fox teeth snap shut in a flash", "jaws fang bite")
        case .ripCordRev: ("Rip-Cord Rev", "A pull cord sets two saws spinning", "saw teeth starter metal")
        case .cloneCrowd: ("Clone Crowd", "Copies of the letters appear in rings of smoke", "ghost doubles smoke")
        case .handSignChain: ("Hand-Sign Chain", "A seal flashes on each beat and bursts on the last", "hands ninja seal")
        case .paperBomb: ("Paper Bomb", "A paper charm spits sparks and bursts into smoke", "talisman embers fuse")
        case .blackCrescent: ("Black Crescent", "A dark curved blade sweeps through a red glow", "obsidian slash sword")
        case .maskCreep: ("Mask Creep", "A pale mask closes over the letters and breaks apart", "bone shards crack")
        case .thousandPetalBlades: ("Thousand Petal Blades", "Pink steel petals drift away from each note", "cherry blossom metallic")
        case .orbsFromEveryone: ("Orbs from Everyone", "Motes rise from the line to feed one sphere", "energy sky glow")
        case .wantedPoster: ("Wanted Poster", "The letters stamp down as a bounty rises beneath them", "reward parchment digits")
        case .sixStepThunder: ("Six-Step Thunder", "One bolt zigzags between syllables", "gold lightning dash")
        case .sunDanceWheel: ("Sun Dance Wheel", "An ink circle of fire spins behind the note", "flame wheel ring")
        case .stretchyPinkElastic: ("Stretchy Pink Elastic", "Glossy strands stretch to the next note and recoil", "pink rubber tether")
        case .waterDivination: ("Water Divination", "A leaf floats on a glass of changing colors", "water ripple leaf")
        case .percentToExplosion: ("Percent to Explosion", "A rising percentage hits a hundred in rainbow waves", "counter rainbow digits")
        case .halfFrostHalfFlame: ("Half Frost, Half Flame", "Ice grows on one side and fire on the other", "crystal ice fire")
        case .snapIgnition: ("Snap Ignition", "A white glint trails sparks into a flare", "fire snap flash")
        case .clapAndTransmute: ("Clap and Transmute", "Blue arcs pull stone spikes out of the ground", "lightning alchemy earth")
        case .ninePointStrike: ("Nine-Point Strike", "Nine blades close in from different angles", "sword slashes impact")
        case .alreadyOver: ("Already Over", "A quiet glint gives way to a burst after the note", "delayed swell sparks")
        case .skippedSecond: ("Skipped Second", "The letters skip ahead and leave a red echo", "time jump afterimage")
        case .strangePalette: ("Strange Palette", "Strong beats flip the letters into contrasting colors", "pop art hue shift")
        case .riseFromTheShadow: ("Rise from the Shadow", "Violet outlines reveal figures rising from the baseline", "sentinel silhouette army")
        case .colossalSteam: ("Colossal Steam", "A golden strike sends steam rolling off the letters", "lightning clouds giant")
        case .petrifySweep: ("Petrify Sweep", "Emerald light turns letters to stone until their notes break free", "gray rock crack")
        case .crossShapedBlast: ("Cross-Shaped Blast", "A cross of amber light rises behind the final note", "rose pillar climax")
        case .threePanelVote: ("Three-Panel Vote", "Three terminals flash a decision together", "approve deny vote")
        case .intuitionFlash: ("Intuition Flash", "A sharp spark races past the upper corner", "four point cyan")
        case .fallingSeedBurst: ("Falling Seed Burst", "A falling seed opens in a flash of color", "metal seed focus")
        case .blazingPalm: ("Blazing Palm", "A glowing hand closes around the note and flares", "fire grasp hand")
        case .spiralDrillBreak: ("Spiral Drill Break", "Green spirals bore through the letters", "emerald vortex rings")
        case .polygonFlames: ("Polygon Flames", "Pink and teal triangles flicker like fire", "neon geometric fire")
        case .commandEye: ("Command Eye", "A winged eye opens in a wash of ruby light", "sigil wings red")
        case .glowingTubeDigits: ("Glowing Tube Digits", "Amber numerals flicker into place in glass tubes", "counter display clock")
        case .vanishingCamouflage: ("Vanishing Camouflage", "The fill disappears between shimmering silver outlines", "invisible cyan ghost")
        case .cloudedHue: ("Clouded Hue", "Clear blue light clouds over as the line goes on", "cyan slate haze")
        case .dataReskin: ("Data Reskin", "A mesh peels back to reveal a new color", "wireframe triangles neon")
        case .endlessPunch: ("Endless Punch", "A metal fist shoots along the line through shock rings", "gauntlet piston stretch")
        case .fieldOfBlades: ("Field of Blades", "Swords line the ground beneath turning brass gears at dusk", "clockwork swords sunset")
        case .goldenArmory: ("Golden Armory", "Spears launch from rippling gold portals", "gold blades gates")
        case .stackedCircleExplosion: ("Stacked-Circle Explosion", "Magic rings stack above the line and erupt", "spell circle column")
        case .flowerFieldSpell: ("Flower Field Spell", "Meadow flowers spring up with each note", "bloom garden petals")
        case .cartridgeLoad: ("Cartridge Load", "A brass shell spins free on a held or accented note", "casing spark eject")
        case .ribbonMuskets: ("Ribbon Muskets", "A fan of ribboned muskets fires in time", "antique volley silk")
        case .paperCollageLabyrinth: ("Paper-Collage Labyrinth", "Stitched scraps and checks creep behind the line", "paper cutout patchwork")
        case .thrownRose: ("Thrown Rose", "A red rose streaks in and pins the syllable", "flower sparkle trail")
        case .sixteenHitFlurry: ("Sixteen-Hit Flurry", "Sixteen silver and blue cuts cross the note", "dual blade diagonal")
        case .returnPoint: ("Return Point", "Cracks close in violet mist as the line begins", "fracture reset pulse")
        case .fortySeconds: ("Forty Seconds", "A clock ticks beside handwriting on ruled paper", "notebook ink scrawl")
        case .countingDownBySeven: ("Counting Down by Seven", "A flickering number drops by seven on each note", "countdown digits counter")
        case .redSpiderLilies: ("Red Spider Lilies", "Crimson lilies open on curved stems", "flower petals autumn")
        case .grayCrowd: ("Gray Crowd", "Only the current note keeps its color among gray silhouettes", "monochrome figures people")
        case .stillPatternFabric: ("Still-Pattern Fabric", "Letters bob over a pattern that stays in place", "damask cloth textile")
        case .medicineSellersScales: ("Medicine Seller's Scales", "A brass balance tips and rings beside the letters", "gold balance chime")
        case .outOfStepReflection: ("Out-of-Step Reflection", "A reflection below the line moves a little late", "mirror water delay")
        case .hummingWires: ("Humming Wires", "Overhead cables sway as shadows flicker below", "power lines static")
        case .colorlessToColor: ("Colorless to Color", "Muted letters warm up at the first strong note", "grayscale bloom warmth")
        case .deepWaterSilence: ("Deep-Water Silence", "The line sinks under dark currents and rising bubbles", "underwater ocean drift")
        case .pencilSketchSeconds: ("Pencil-Sketch Seconds", "The last notes lose their color under pencil hatching", "gray graphite strokes")
        case .puzzleLock: ("Puzzle Lock", "Four blue pieces fit together around the note", "jigsaw pieces cobalt")
        case .stoneOnTheBoard: ("Stone on the Board", "A polished stone sends pulses along a grid", "game board grid")
        case .curiosityVines: ("Curiosity Vines", "Flowering tendrils reach toward the next syllable", "curling stem flowers")
        case .starPupil: ("Star Pupil", "Stars flash white and black inside an iris", "eye sparkle contrast")
        case .socialMeltdown: ("Social Meltdown", "The letters jitter and sag into a pastel puddle", "pixel glitch squish")
        case .xRayZap: ("X-Ray Zap", "A blue jolt reveals a flash of ribs", "electric skeleton bones")
        }
    }

    /// The main color, a second one, and one for lights.
    public var defaultHexes: (primary: String, accent: String, light: String) {
        switch self {
        case .fistBarrage: ("#FF9A3C", "#FFE27A", "#FFFFFF")
        case .weightlessRubble: ("#CDBBA5", "#94816D", "#EBDFD0")
        case .craterPress: ("#2A2420", "#B7A28C", "#FFB35C")
        case .delayedCut: ("#E9F4FF", "#7EC8FF", "#FFFFFF")
        case .bladeLock: ("#4FD8FF", "#FF5A6E", "#FFFFFF")
        case .pressureLean: ("#FFD45E", "#FF7A3C", "#FFF6D8")
        case .droppedWeights: ("#59626E", "#8E9AA8", "#D9E1EA")
        case .flashStep: ("#BFD9FF", "#5C7CFF", "#FFFFFF")
        case .risingGauge: ("#FFB01F", "#FF5C2E", "#FFF3C4")
        case .powerReading: ("#7DFF6A", "#FF5B4A", "#E6FFD9")
        case .bandageUnwrap: ("#F1E8D6", "#CDBFA5", "#FFFFFF")
        case .overheatVent: ("#FF6A2B", "#E8F1F7", "#FFF1D0")
        case .toggleLamps: ("#FFB02E", "#4DF08A", "#DCE6F0")
        case .armorUp: ("#7F92A8", "#3E4C5E", "#EAF4FF")
        case .cablePurge: ("#4A5361", "#FFC23D", "#FFF7D9")
        case .phaseSync: ("#2FE6D0", "#FF5FA8", "#FFFFFF")
        case .blueprintTrace: ("#5FE3FF", "#2E8BC9", "#EAFBFF")
        case .radarSweep: ("#46F08C", "#1C6B45", "#D5FFE4")
        case .wedgeDrones: ("#C9D6E6", "#FF4FA0", "#FFFFFF")
        case .cipherDecode: ("#58FFB0", "#1FB57A", "#E8FFF4")
        case .wireframeTurntable: ("#4FF0D8", "#FF62C8", "#FFFFFF")
        case .transformationSilhouette: ("#FF86C8", "#8FD8FF", "#FFF5B8")
        case .bowTieUp: ("#FF6FA5", "#D93A78", "#FFD9E8")
        case .compactFlash: ("#F2C14E", "#FF8FC0", "#FFF7D6")
        case .stairsOfLight: ("#FFE9A8", "#B8D8FF", "#FFFFFF")
        case .outlineRunner: ("#FFD84F", "#FF8AD0", "#FFFFFF")
        case .laceFrill: ("#FFFFFF", "#FFB9D6", "#FFF3F8")
        case .charmBracelet: ("#E8C468", "#FF8FB8", "#FFF6DA")
        case .roseCorners: ("#D9264E", "#3FA05F", "#FF9DB0")
        case .incantationRing: ("#D2B4FF", "#8FEBFF", "#F8F2FF")
        case .sweatDrop: ("#5FC2FF", "#1E6FB8", "#FFFFFF")
        case .angerVeinPop: ("#F0282D", "#FFFFFF", "#FFD0C8")
        case .gloomLines: ("#3A4C9C", "#1B2350", "#8E9BD8")
        case .googlyEyes: ("#FFFFFF", "#161616", "#FFFFFF")
        case .dizzyStars: ("#FFD83A", "#FFF2A6", "#FFFFFF")
        case .escapingSoul: ("#EAF6FF", "#7FA6C9", "#FFFFFF")
        case .dustCloudBrawl: ("#E4D6BE", "#B39E7E", "#FFD23F")
        case .speechBubbles: ("#FFFFFF", "#1A1A1A", "#FFE04D")
        case .sleepBubble: ("#A9E1FF", "#4FA6DE", "#FFFFFF")
        case .giantSoundLetters: ("#E6283C", "#1A1216", "#FFD9A0")
        case .eyesInTheDark: ("#F4E04D", "#140A1E", "#D0263A")
        case .reachingHands: ("#120B1C", "#3B2A52", "#6A4C93")
        case .puppetStrings: ("#E9E2F2", "#8A5A34", "#FFFFFF")
        case .webThreads: ("#DDE6EE", "#9FB3C4", "#FFFFFF")
        case .creepingVeins: ("#7A1022", "#1C0C14", "#FF4A5E")
        case .hundredCandles: ("#F3E6C8", "#FF9A2E", "#FFF2B0")
        case .endlessGates: ("#D8402A", "#1F1416", "#FFC98A")
        case .norenSway: ("#27407A", "#F2EEE2", "#7E95C8")
        case .kabukiStripes: ("#D9291E", "#1A1114", "#FFF4E6")
        case .paperScreenShadow: ("#FFE9BE", "#5A3A22", "#FFC05A")
        case .patternTiles: ("#23508C", "#F4EFE2", "#C9822B")
        case .goldenCloudBands: ("#D9A93A", "#F6DC8C", "#FFF6CF")
        case .fanChant: ("#FFD62E", "#E8316E", "#FFFFFF")
        case .autographFlourish: ("#FFD86B", "#F0609A", "#FFFFFF")
        case .danceTiles: ("#FF3FA4", "#36D9FF", "#FFF36B")
        case .noteHighway: ("#36D9FF", "#FF4FA0", "#FFFFFF")
        case .viewfinder: ("#FFFFFF", "#FF3333", "#8CFF7A")
        case .instantPhoto: ("#FAF7F0", "#2B2F3A", "#FFFFFF")
        case .metroLine: ("#1FA35C", "#F5F7FA", "#FFD23F")
        case .snowGlobe: ("#CFEAFF", "#8C5A36", "#FFFFFF")
        case .redBlueCollapse: ("#FF2146", "#2585FF", "#942CFF")
        case .blackSparkHit: ("#100A12", "#E72641", "#FFFFFF")
        case .untouchableGap: ("#7CDCFF", "#B497FF", "#FFFFFF")
        case .giantFoxBite: ("#FF722C", "#351626", "#FFE7BF")
        case .ripCordRev: ("#CCD4E0", "#FF6026", "#FFFFFF")
        case .cloneCrowd: ("#B8D6FF", "#759FFF", "#FFFFFF")
        case .handSignChain: ("#E7B955", "#EE5848", "#FFF5DA")
        case .paperBomb: ("#FFEEBF", "#DD3926", "#FFAB36")
        case .blackCrescent: ("#110D1D", "#FF2145", "#FF8D85")
        case .maskCreep: ("#F6EAD4", "#392530", "#FF4950")
        case .thousandPetalBlades: ("#FF98CB", "#B882A2", "#FFF0F6")
        case .orbsFromEveryone: ("#5BBEFF", "#A5FCFF", "#FFFFFF")
        case .wantedPoster: ("#ECCA85", "#50291B", "#AD421E")
        case .sixStepThunder: ("#FFD12E", "#FF8328", "#FFF9CD")
        case .sunDanceWheel: ("#FF6E20", "#431A1A", "#FFD256")
        case .stretchyPinkElastic: ("#FF48AE", "#9C196F", "#FFDDF5")
        case .waterDivination: ("#62D4FF", "#8BDC62", "#E8FFF9")
        case .percentToExplosion: ("#FF406B", "#6DE5FC", "#FFFFFF")
        case .halfFrostHalfFlame: ("#A5F3FF", "#FF6824", "#FFE689")
        case .snapIgnition: ("#FF702E", "#FFB430", "#FFFFFF")
        case .clapAndTransmute: ("#22AEFF", "#83746F", "#CBFBFF")
        case .ninePointStrike: ("#75DEFF", "#F75244", "#FFFFFF")
        case .alreadyOver: ("#F33544", "#772038", "#FFD6A4")
        case .skippedSecond: ("#FA324E", "#7C1744", "#FFA6BC")
        case .strangePalette: ("#FF37AB", "#29FFCC", "#FFFF53")
        case .riseFromTheShadow: ("#151029", "#8F44FF", "#DCB8FF")
        case .colossalSteam: ("#FFD04F", "#D7CDC9", "#FFFFFF")
        case .petrifySweep: ("#44FFAC", "#878690", "#DCDDDD")
        case .crossShapedBlast: ("#FFBD52", "#FF6186", "#FFF8CF")
        case .threePanelVote: ("#28F3A0", "#F93F51", "#E1FFEC")
        case .intuitionFlash: ("#74ECFF", "#52B5FF", "#FFFFFF")
        case .fallingSeedBurst: ("#61CBFF", "#BEAEFF", "#FFFFFF")
        case .blazingPalm: ("#FF9A18", "#F85228", "#FFF36F")
        case .spiralDrillBreak: ("#00E98F", "#1CA974", "#B1FFED")
        case .polygonFlames: ("#FF2D9F", "#12FFD9", "#FFFFFF")
        case .commandEye: ("#E91643", "#6D0524", "#FFA6B6")
        case .glowingTubeDigits: ("#FF9D36", "#825442", "#FFF3AB")
        case .vanishingCamouflage: ("#89E5F6", "#B4CADA", "#F2FCFF")
        case .cloudedHue: ("#3DF3FF", "#444169", "#ABB5DF")
        case .dataReskin: ("#18FFD0", "#9271FF", "#EAFFFE")
        case .endlessPunch: ("#E3BB60", "#345990", "#FFF4D2")
        case .fieldOfBlades: ("#291C29", "#C29250", "#FD8051")
        case .goldenArmory: ("#FCAA27", "#FFD567", "#FFFCE0")
        case .stackedCircleExplosion: ("#FF9630", "#FFC348", "#FFF3B2")
        case .flowerFieldSpell: ("#FF92C7", "#92DD8A", "#FFE077")
        case .cartridgeLoad: ("#D69D37", "#8E5325", "#FFE790")
        case .ribbonMuskets: ("#775334", "#F8C244", "#FFECC0")
        case .paperCollageLabyrinth: ("#B7456A", "#303044", "#FEE6AD")
        case .thrownRose: ("#ED214E", "#408B63", "#FFD3DC")
        case .sixteenHitFlurry: ("#64F3FF", "#C8D8F5", "#FFFFFF")
        case .returnPoint: ("#301B3E", "#A270F3", "#DCCBFF")
        case .fortySeconds: ("#E2D9C6", "#493B3B", "#C3343F")
        case .countingDownBySeven: ("#F1F1F1", "#B5193D", "#331729")
        case .redSpiderLilies: ("#E92543", "#8F2238", "#FF9675")
        case .grayCrowd: ("#575F71", "#939DB0", "#E1E3EC")
        case .stillPatternFabric: ("#CE5077", "#493B77", "#F1CA87")
        case .medicineSellersScales: ("#D7A449", "#754A2B", "#FFF1A3")
        case .outOfStepReflection: ("#6797C9", "#476892", "#D6F1FF")
        case .hummingWires: ("#231F32", "#524D61", "#C2BFD3")
        case .colorlessToColor: ("#FFBE63", "#9897A0", "#FFF8D4")
        case .deepWaterSilence: ("#09435D", "#137A86", "#94ECFA")
        case .pencilSketchSeconds: ("#4B4752", "#BFC0C3", "#F1EEEA")
        case .puzzleLock: ("#2979FA", "#184BB6", "#B7F9FF")
        case .stoneOnTheBoard: ("#151C36", "#BA9056", "#D8F7FF")
        case .curiosityVines: ("#5CB77A", "#FF96BA", "#FFE6AC")
        case .starPupil: ("#A265E2", "#171122", "#FFFFFF")
        case .socialMeltdown: ("#FFA3C9", "#7EE5EA", "#FFE1AD")
        case .xRayZap: ("#80D8FF", "#1D2A53", "#FFFFFF")
        }
    }

    /// The heading above it in a search over everything.
    var searchGroup: String { isLineWide ? "Line Scene" : "Sung Syllable FX" }

    var searchTheme: KaraokeSearchTheme {
        switch self {
        case .roseCorners, .bowTieUp, .laceFrill, .charmBracelet: .magic
        case .eyesInTheDark, .reachingHands, .puppetStrings, .webThreads, .creepingVeins: .magic
        case .hundredCandles, .endlessGates: .festival
        case .danceTiles, .fanChant, .autographFlourish: .music
        case .noteHighway, .wireframeTurntable: .gaming
        case .snowGlobe: .nature
        default:
            switch family {
            case .battle: .action
            case .mecha: .mecha
            case .magical: .magic
            case .comedy: .animals
            case .horror: .magic
            case .oldJapan: .festival
            case .stage, .moodDrama: .iconic
            case .shonenAction: .action
            case .mechaSciFi: .mecha
            case .magicFantasy: .magic
            }
        }
    }
}

// MARK: - One of them, with its settings

/// A sung effect of an animation. What is not set stays out of files.
public struct KaraokeSungFX: Codable, Equatable, Hashable, Sendable {
    public static let intensityRange = 0.25...2.0
    public static let densityRange = 0.5...2.0

    public var kind: KaraokeSungFXKind
    /// How large the shapes around a syllable are, or how strong the colors of a line-wide effect.
    public var intensity: Double
    /// How many shapes there are, of the usual number.
    public var density: Double
    /// `#RRGGBB`, or empty for the usual one of the effect.
    public var primaryHex: String
    public var accentHex: String

    public init(_ kind: KaraokeSungFXKind, intensity: Double = 1, density: Double = 1, primaryHex: String = "", accentHex: String = "") {
        func color(_ hex: String) -> String { ASSExporter.assColorCode(fromHex: hex) == nil ? "" : hex }
        self.kind = kind
        (self.intensity, self.density) = (Self.clamped(intensity, Self.intensityRange), Self.clamped(density, Self.densityRange))
        (self.primaryHex, self.accentHex) = (color(primaryHex), color(accentHex))
    }

    private static func clamped(_ value: Double, _ range: ClosedRange<Double>) -> Double { value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : 1 }

    /// Also for values that someone set since.
    var safe: Self { Self(kind, intensity: intensity, density: density, primaryHex: primaryHex, accentHex: accentHex) }

    /// The main color, the second one, and one for lights.
    var inks: [String] {
        let own = safe, usual = kind.defaultHexes
        return [own.primaryHex.isEmpty ? usual.primary : own.primaryHex, own.accentHex.isEmpty ? usual.accent : own.accentHex, usual.light]
    }

    func scaled(by gain: Double) -> Self { Self(kind, intensity: safe.intensity * gain, density: density, primaryHex: primaryHex, accentHex: accentHex) }

    // MARK: Storage

    private enum CodingKeys: String, CodingKey { case kind, intensity, density, primaryHex, accentHex }

    /// An effect that this version does not know is an error, and the animation then goes without it.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) -> Double { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? 1 }
        func color(_ key: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: key)) ?? "" }
        self.init(try c.decode(KaraokeSungFXKind.self, forKey: .kind), intensity: number(.intensity), density: number(.density), primaryHex: color(.primaryHex), accentHex: color(.accentHex))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        let own = safe
        try c.encode(kind, forKey: .kind)
        if own.intensity != 1 { try c.encode(own.intensity, forKey: .intensity) }
        if own.density != 1 { try c.encode(own.density, forKey: .density) }
        if !own.primaryHex.isEmpty { try c.encode(own.primaryHex, forKey: .primaryHex) }
        if !own.accentHex.isEmpty { try c.encode(own.accentHex, forKey: .accentHex) }
    }
}

// MARK: - In an animation

extension KaraokeAnimation {
    /// One of the sung effects. Nil takes it away.
    public subscript(sung kind: KaraokeSungFXKind) -> KaraokeSungFX? {
        get { sungFX.first { $0.kind == kind } }
        set { sungFX = Self.orderedSung(sungFX.filter { $0.kind != kind } + [newValue].compactMap(\.self).filter { $0.kind == kind }) }
    }

    public mutating func clearSungFX() { sungFX = []; packSungFX = [] }

    static func orderedSung(_ effects: [KaraokeSungFX]) -> [KaraokeSungFX] {
        effects.isEmpty ? [] : KaraokeSungFXKind.allCases.compactMap { kind in effects.last { $0.kind == kind } }
    }

    /// Those that are drawn around each syllable.
    var syllableSungFX: [KaraokeSungFX] { sungFX.filter { !$0.kind.isLineWide } }

    /// Reads the effects that this version knows, and leaves the others out.
    struct StoredSungFX: Decodable {
        private struct One: Decodable {
            var effect: KaraokeSungFX?
            init(from decoder: Decoder) { effect = try? KaraokeSungFX(from: decoder) }
        }

        var effects: [KaraokeSungFX]
        init(from decoder: Decoder) throws { effects = try [One](from: decoder).compactMap(\.effect) }
    }

    /// 20n-QA2: whether something is drawn once behind the whole line, which is then as wide as the picture.
    public var isStaged: Bool { staged != nil }

    /// The scene of a line and its line-wide effects. Both have the same stage, the same room and the same way from line to line.
    var staged: KaraokeStagedScene? { KaraokeStagedScene(scene: scene, effects: sungFX.filter(\.kind.isLineWide), packEffects: lineWidePackSungFX) }
}

/// Everything that is drawn once behind a whole line.
struct KaraokeStagedScene: Equatable, Hashable, Sendable {
    let scene: KaraokeLineScene?
    let effects: [KaraokeSungFX]

    let packEffects: [KaraokePackSungFX]
    init?(scene: KaraokeLineScene?, effects: [KaraokeSungFX] = [], packEffects: [KaraokePackSungFX] = []) {
        guard scene != nil || !effects.isEmpty || !packEffects.isEmpty else { return nil }
        self.packEffects = packEffects
        (self.scene, self.effects) = (scene?.safe, effects.map(\.safe))
    }

    /// The most events that all of it together takes from those of its line.
    var eventBudget: Int { scene?.eventBudget ?? KaraokeEventBudget.defaultSceneBudget }
}

extension KaraokeEventBudget {
    static func sceneRoom(_ staged: KaraokeStagedScene, beside events: Int, limit: Int = hardEventCeiling) -> Int { min(staged.eventBudget, max(0, limit - events)) }
}
