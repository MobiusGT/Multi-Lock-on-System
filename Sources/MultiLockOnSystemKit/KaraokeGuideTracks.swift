import CoreGraphics
import Foundation

// MARK: - 19w Optional bounce guide line tracks & trails

/// Families for the optional bounce guide tracks and trails that follow the guide's path.
public enum KaraokeGuideTrackCategory: String, CaseIterable, Codable, Sendable {
    case motionLight
    case elementalAction
    case playfulStylized
    // 20g: 44 general + 36 stylized bounce guide trails (appended last)
    case motion
    case nature
    case japanese
    case magicGothic
    case mechaCyber
    case gamesCute
    case stylized

    /// The original 3 categories from 19w.
    public static let classicCases: [KaraokeGuideTrackCategory] = [.motionLight, .elementalAction, .playfulStylized]

    public var title: String {
        switch self {
        case .motionLight: "Motion & Light"
        case .elementalAction: "Elemental & Action"
        case .playfulStylized: "Playful & Stylized"
        case .motion: "Motion"
        case .nature: "Nature"
        case .japanese: "Japanese"
        case .magicGothic: "Magic & Gothic"
        case .mechaCyber: "Mecha & Cyber"
        case .gamesCute: "Games & Cute"
        case .stylized: "Stylized"
        }
    }

    public var tracks: [KaraokeGuideTrackKind] {
        KaraokeGuideTrackKind.activeCases.filter { $0.category == self }
    }
}

/// Optional libass-safe `\p1` trail or guide line following the bouncing guide's path and syllable contact points.
public enum KaraokeGuideTrackKind: String, CaseIterable, Codable, Sendable {
    case none
    // Motion & Light (5 — 19w)
    case dottedBreadcrumbArc
    case glowingCometRibbon
    case prismaticRainbowArc
    case stardustSparkleCrumbs
    case neonLaserSightline
    // Elemental & Action (5 — 19w)
    case lightningTether
    case fireSmokeExhaust
    case waterDropletWake
    case sakuraFeatherWake
    case sumiEInkBrushstroke
    // Playful & Stylized (5 — 19w)
    case musicalStaffWire
    case pawprintSteppingTrail
    case retroPixelBreadcrumbs
    case rollercoasterRailTrack
    case heartbeatWaveformLine
    // 20g: Motion (8 — R1–R8)
    case afterimages
    case machRings
    case doubleHelix
    case contrail
    case tireMarks
    case lightWall
    case brokenTracerDashes
    case smearFrame
    // 20g: Nature (9 — R9–R17)
    case iceSlide
    case growingVineWithFlowers
    case lavaCrack
    case sandPlume
    case riverOfStars
    case burningFuse
    case snowPrints
    case tallGrassParting
    case mossAndMushrooms
    // 20g: Japanese (8 — R18–R25)
    case redThread
    case prayerBeads
    case sacredRopePaperStreamers
    case lanternString
    case floatingRiverLanterns
    case carpStreamers
    case fallingKana
    case woodenSandalPrints
    // 20g: Magic & Gothic (5 — R26–R30)
    case runeSteppingPlates
    case gymnastRibbon
    case clockTicks
    case spiderSilk
    case drippingShadow
    // 20g: Mecha & Cyber (6 — R31–R36)
    case circuitTrace
    case thrusterDiamonds
    case hexPlates
    case binaryStream
    case chainLinks
    case hazardTape
    // 20g: Games & Cute (8 — R37–R44)
    case popUpPlatforms
    case coinLine
    case treasureMapDashes
    case fallingDominoes
    case yarn
    case runningStitch
    case crayonScribble
    case fairyLights
    // 20g: Stylized (36 — R45–R80)
    case splittingComet
    case braidedCord
    case bloomAndWitherSteps
    case fishShapedWaves
    case sootCarryingStarCandy
    case railsOverWater
    case railsIntoTheStars
    case redTaillightStreaks
    case overclockedAfterimages
    case windingSerpentRoad
    case rubberArmStretch
    case sandStream
    case wireAndGasJets
    case pinkGumLine
    case zigzagThunderStep
    case iceWallSurge
    case shadowRiderSmoke
    case pipeSmokeRibbon
    case riverOfLivingLight
    case goldenButterflies
    case dreamParade
    case blueFlowerPath
    case greenSpiralBore
    case unravelingRedSeam
    case puzzlePiecePath
    case skateTracings
    case rainbowAirCurrent
    case gondolaWake
    case tankTreads
    case redCellStream
    case musketRow
    case utilityPoles
    case paperBirdSwarm
    case spinningTopGroove
    case triangleEmbers
    case notebookScrawl

    /// All 95 active tracks and trails, excluding `.none`.
    public static let activeCases: [KaraokeGuideTrackKind] = allCases.filter { $0 != .none }
    /// The original 15 active tracks from 19w.
    public static let classicCases: [KaraokeGuideTrackKind] = Array(activeCases.prefix(15))
    /// The 80 bounce guide trails (`R1–R80`) added in 20g.
    public static let extendedCases: [KaraokeGuideTrackKind] = Array(activeCases.dropFirst(15))
    /// Unambiguous non-`.none` check (avoids `Optional.none` ambiguity when chained).
    public var isActive: Bool { self != .none }
    /// Whether this track is one of the 80 `R1–R80` bounce guide trails added in 20g.
    public var isExtended: Bool {
        switch category {
        case .motion, .nature, .japanese, .magicGothic, .mechaCyber, .gamesCute, .stylized: true
        default: false
        }
    }

    public var category: KaraokeGuideTrackCategory? {
        switch self {
        case .none: nil
        case .dottedBreadcrumbArc, .glowingCometRibbon, .prismaticRainbowArc, .stardustSparkleCrumbs, .neonLaserSightline:
            .motionLight
        case .lightningTether, .fireSmokeExhaust, .waterDropletWake, .sakuraFeatherWake, .sumiEInkBrushstroke:
            .elementalAction
        case .musicalStaffWire, .pawprintSteppingTrail, .retroPixelBreadcrumbs, .rollercoasterRailTrack, .heartbeatWaveformLine:
            .playfulStylized
        case .afterimages, .machRings, .doubleHelix, .contrail, .tireMarks, .lightWall, .brokenTracerDashes, .smearFrame:
            .motion
        case .iceSlide, .growingVineWithFlowers, .lavaCrack, .sandPlume, .riverOfStars, .burningFuse, .snowPrints, .tallGrassParting, .mossAndMushrooms:
            .nature
        case .redThread, .prayerBeads, .sacredRopePaperStreamers, .lanternString, .floatingRiverLanterns, .carpStreamers, .fallingKana, .woodenSandalPrints:
            .japanese
        case .runeSteppingPlates, .gymnastRibbon, .clockTicks, .spiderSilk, .drippingShadow:
            .magicGothic
        case .circuitTrace, .thrusterDiamonds, .hexPlates, .binaryStream, .chainLinks, .hazardTape:
            .mechaCyber
        case .popUpPlatforms, .coinLine, .treasureMapDashes, .fallingDominoes, .yarn, .runningStitch, .crayonScribble, .fairyLights:
            .gamesCute
        case .splittingComet, .braidedCord, .bloomAndWitherSteps, .fishShapedWaves, .sootCarryingStarCandy, .railsOverWater,
             .railsIntoTheStars, .redTaillightStreaks, .overclockedAfterimages, .windingSerpentRoad, .rubberArmStretch, .sandStream,
             .wireAndGasJets, .pinkGumLine, .zigzagThunderStep, .iceWallSurge, .shadowRiderSmoke, .pipeSmokeRibbon,
             .riverOfLivingLight, .goldenButterflies, .dreamParade, .blueFlowerPath, .greenSpiralBore, .unravelingRedSeam,
             .puzzlePiecePath, .skateTracings, .rainbowAirCurrent, .gondolaWake, .tankTreads, .redCellStream, .musketRow,
             .utilityPoles, .paperBirdSwarm, .spinningTopGroove, .triangleEmbers, .notebookScrawl:
            .stylized
        }
    }

    public var title: String {
        switch self {
        case .none: "None"
        case .dottedBreadcrumbArc: "Dotted Breadcrumb Arc"
        case .glowingCometRibbon: "Glowing Comet Ribbon Tail"
        case .prismaticRainbowArc: "Prismatic Rainbow Arc"
        case .stardustSparkleCrumbs: "Stardust Sparkle Crumbs"
        case .neonLaserSightline: "Neon Laser Sightline"
        case .lightningTether: "Lightning Tether"
        case .fireSmokeExhaust: "Fire & Smoke Jet Exhaust"
        case .waterDropletWake: "Water Droplet Wake"
        case .sakuraFeatherWake: "Sakura & Feather Wake"
        case .sumiEInkBrushstroke: "Sumi-e Ink Brushstroke Arc"
        case .musicalStaffWire: "Musical Staff & Melody Wire"
        case .pawprintSteppingTrail: "Pawprint Stepping Trail"
        case .retroPixelBreadcrumbs: "Retro 8-Bit Pixel Breadcrumbs"
        case .rollercoasterRailTrack: "Stylized Rail Track"
        case .heartbeatWaveformLine: "Heartbeat Waveform Line"
        // R1–R8
        case .afterimages: "Afterimages"
        case .machRings: "Mach Rings"
        case .doubleHelix: "Double Helix"
        case .contrail: "Contrail"
        case .tireMarks: "Tire Marks"
        case .lightWall: "Light Wall"
        case .brokenTracerDashes: "Broken Tracer Dashes"
        case .smearFrame: "Smear Frame"
        // R9–R17
        case .iceSlide: "Ice Slide"
        case .growingVineWithFlowers: "Growing Vine with Flowers"
        case .lavaCrack: "Lava Crack"
        case .sandPlume: "Sand Plume"
        case .riverOfStars: "River of Stars"
        case .burningFuse: "Burning Fuse"
        case .snowPrints: "Snow Prints"
        case .tallGrassParting: "Tall Grass Parting"
        case .mossAndMushrooms: "Moss and Mushrooms"
        // R18–R25
        case .redThread: "Red Thread"
        case .prayerBeads: "Prayer Beads"
        case .sacredRopePaperStreamers: "Sacred Rope with Paper Streamers"
        case .lanternString: "Lantern String"
        case .floatingRiverLanterns: "Floating River Lanterns"
        case .carpStreamers: "Carp Streamers"
        case .fallingKana: "Falling Kana"
        case .woodenSandalPrints: "Wooden Sandal Prints"
        // R26–R30
        case .runeSteppingPlates: "Rune Stepping Plates"
        case .gymnastRibbon: "Gymnast Ribbon"
        case .clockTicks: "Clock Ticks"
        case .spiderSilk: "Spider Silk"
        case .drippingShadow: "Dripping Shadow"
        // R31–R36
        case .circuitTrace: "Circuit Trace"
        case .thrusterDiamonds: "Thruster Diamonds"
        case .hexPlates: "Hex Plates"
        case .binaryStream: "Binary Stream"
        case .chainLinks: "Chain Links"
        case .hazardTape: "Hazard Tape"
        // R37–R44
        case .popUpPlatforms: "Pop-Up Platforms"
        case .coinLine: "Coin Line"
        case .treasureMapDashes: "Treasure Map Dashes"
        case .fallingDominoes: "Falling Dominoes"
        case .yarn: "Yarn"
        case .runningStitch: "Running Stitch"
        case .crayonScribble: "Crayon Scribble"
        case .fairyLights: "Fairy Lights"
        // R45–R80
        case .splittingComet: "Splitting Comet"
        case .braidedCord: "Braided Cord"
        case .bloomAndWitherSteps: "Bloom and Wither Steps"
        case .fishShapedWaves: "Fish-Shaped Waves"
        case .sootCarryingStarCandy: "Soot Carrying Star Candy"
        case .railsOverWater: "Rails over Water"
        case .railsIntoTheStars: "Rails into the Stars"
        case .redTaillightStreaks: "Red Taillight Streaks"
        case .overclockedAfterimages: "Overclocked Afterimages"
        case .windingSerpentRoad: "Winding Serpent Road"
        case .rubberArmStretch: "Rubber Arm Stretch"
        case .sandStream: "Sand Stream"
        case .wireAndGasJets: "Wire and Gas Jets"
        case .pinkGumLine: "Pink Gum Line"
        case .zigzagThunderStep: "Zigzag Thunder Step"
        case .iceWallSurge: "Ice Wall Surge"
        case .shadowRiderSmoke: "Shadow Rider Smoke"
        case .pipeSmokeRibbon: "Pipe-Smoke Ribbon"
        case .riverOfLivingLight: "River of Living Light"
        case .goldenButterflies: "Golden Butterflies"
        case .dreamParade: "Dream Parade"
        case .blueFlowerPath: "Blue Flower Path"
        case .greenSpiralBore: "Green Spiral Bore"
        case .unravelingRedSeam: "Unraveling Red Seam"
        case .puzzlePiecePath: "Puzzle-Piece Path"
        case .skateTracings: "Skate Tracings"
        case .rainbowAirCurrent: "Rainbow Air Current"
        case .gondolaWake: "Gondola Wake"
        case .tankTreads: "Tank Treads"
        case .redCellStream: "Red Cell Stream"
        case .musketRow: "Musket Row"
        case .utilityPoles: "Utility Poles"
        case .paperBirdSwarm: "Paper Bird Swarm"
        case .spinningTopGroove: "Spinning Top Groove"
        case .triangleEmbers: "Triangle Embers"
        case .notebookScrawl: "Notebook Scrawl"
        }
    }

    public var help: String {
        switch self {
        case .none: "No line or trail behind the bouncing guide"
        case .dottedBreadcrumbArc: "Crisp dotted stepping stones tracing each parabolic hop"
        case .glowingCometRibbon: "Tapered glowing comet ribbon trailing cleanly behind the guide"
        case .prismaticRainbowArc: "Multi-band rainbow ribbon arching from syllable to syllable"
        case .stardustSparkleCrumbs: "Twinkling stardust sparkles scattered along the hop arc"
        case .neonLaserSightline: "Glowing sightline arc with a target reticle locking onto the next syllable"
        case .lightningTether: "Crackling electric tether chaining the previous syllable to the guide"
        case .fireSmokeExhaust: "Flame jet wisps and soft smoke puffs trailing off each leap"
        case .waterDropletWake: "Splashing water droplets and shimmering bubbles left in the wake"
        case .sakuraFeatherWake: "Drifting sakura petals and light feathers spinning along the arc"
        case .sumiEInkBrushstroke: "Calligraphic brush arc with expressive ink splatters"
        case .musicalStaffWire: "Three curved staff lines with melody notes perched along the bounce"
        case .pawprintSteppingTrail: "Alternating cute pawprints stamped along the hop curve"
        case .retroPixelBreadcrumbs: "Chunky 8-bit quantized pixel blocks tracing the jump"
        case .rollercoasterRailTrack: "Twin stylized track rails with perpendicular cross-ties"
        case .heartbeatWaveformLine: "Audio-reactive waveform line driven by RMS loudness and beats, with a smooth heartbeat fallback"
        // R1–R8
        case .afterimages: "Fading copies of the active guide icon trailing along the hop arc"
        case .machRings: "Angled supersonic pressure rings expanding behind the guide"
        case .doubleHelix: "Two intertwining glowing sine strands twisting along the hop path"
        case .contrail: "Twin wispy high-altitude vapor ribbons thinning and fading behind"
        case .tireMarks: "Paired dark rubber tread skid marks stamped along the baseline"
        case .lightWall: "A solid glowing vertical ribbon wall remaining upright behind the guide"
        case .brokenTracerDashes: "Crisp staggered high-speed dashed tracer bars"
        case .smearFrame: "A stretched, curved motion-blur wedge snapping between hops"
        // R9–R17
        case .iceSlide: "Crystalline pale-cyan ice ramp with frost glints forming beneath the arc"
        case .growingVineWithFlowers: "Curling green vine unfurling behind with tiny blooming blossoms"
        case .lavaCrack: "Glowing molten fissure line splitting beneath the path with ember sparks"
        case .sandPlume: "Warm ochre dust clouds kicking up at every landing and hop"
        case .riverOfStars: "Flowing translucent twilight band packed with twinkling star motes"
        case .burningFuse: "Braided cord with a crackling spark head sizzling along the arc"
        case .snowPrints: "Soft indented white-blue footprints fading in snow"
        case .tallGrassParting: "Layered green grass blades leaning outward as the guide passes"
        case .mossAndMushrooms: "Velvety moss patches with tiny capped mushrooms sprouting on landings"
        // R18–R25
        case .redThread: "Continuous taut crimson thread tied from the first syllable through the guide to the last"
        case .prayerBeads: "Strung wooden or jade orb beads trailing in a smooth catenary curve"
        case .sacredRopePaperStreamers: "Twisted braided shrine rope with zigzag white paper streamers"
        case .lanternString: "Festive wire strung with glowing miniature paper lanterns"
        case .floatingRiverLanterns: "Soft warm square lanterns drifting gently along the baseline"
        case .carpStreamers: "Colorful miniature carp windsocks fluttering in the wake"
        case .fallingKana: "Stylized vector kana-inspired brush strokes drifting downward"
        case .woodenSandalPrints: "Paired two-tooth wooden sandal imprint stamps along the line"
        // R26–R30
        case .runeSteppingPlates: "Glowing geometric sigil discs flaring under each landing"
        case .gymnastRibbon: "Wide flowing satin ribbon twisting in smooth S-curves"
        case .clockTicks: "Arcing dial ticks and tiny hand notches marking each hop"
        case .spiderSilk: "Delicate shimmering silver web strands linking consecutive landing points"
        case .drippingShadow: "Inky black tendrils dripping softly downward from the path"
        // R31–R36
        case .circuitTrace: "Orthogonal copper circuit traces with glowing solder-pad nodes"
        case .thrusterDiamonds: "Pulsing shock-diamond exhaust cones trailing each jump"
        case .hexPlates: "Interlocking hexagonal tiles illuminating beneath each landing"
        case .binaryStream: "Crisp vector binary bit-blocks streaming along the arc"
        case .chainLinks: "Interlocking metallic chain links draping across the hop curve"
        case .hazardTape: "Diagonal yellow-and-black caution stripe ribbon unfurling beneath"
        // R37–R44
        case .popUpPlatforms: "Classic floating tiled ledges snapping into place under landings"
        case .coinLine: "Arc of gleaming spinning gold coins tracing the parabola"
        case .treasureMapDashes: "Parchment-ink dashed route ending in a bold X on the last syllable"
        case .fallingDominoes: "Row of upright domino tiles tipping forward as the guide passes"
        case .yarn: "Soft looped wool thread unspooling loosely behind the guide"
        case .runningStitch: "Neat dashed needlework seam stitching along the hop line"
        case .crayonScribble: "Textured wobbly multi-stroke wax crayon arc"
        case .fairyLights: "Delicate dark wire draped with warm glowing micro-bulbs"
        // R45–R80
        case .splittingComet: "Luminous twin-tailed comet streak splitting into cyan and rose forks"
        case .braidedCord: "Multicolor woven braided cord twisting cleanly across syllables"
        case .bloomAndWitherSteps: "Tiny flowers bloom brightly on landing, then gently wilt and fade"
        case .fishShapedWaves: "Lively azure wave crests sculpted like leaping water-fish"
        case .sootCarryingStarCandy: "Tiny fuzzy soot specks carrying pastel star-shaped candies"
        case .railsOverWater: "Submerged twin train rails shimmering with shallow water ripples"
        case .railsIntoTheStars: "Glowing twin railway tracks arching upward into starry mist"
        case .redTaillightStreaks: "Long glowing crimson light-trails streaking smoothly through curves"
        case .overclockedAfterimages: "Staggered guide silhouettes stepping through neon rainbow hues"
        case .windingSerpentRoad: "Long golden-emerald winding causeway above wispy clouds"
        case .rubberArmStretch: "Elastic snapping band stretching from the previous syllable and rebounding"
        case .sandStream: "Cohesive ribbon of swirling golden sand grains flowing continuously"
        case .wireAndGasJets: "Taut twin steel cables paired with white pressurized gas puffs"
        case .pinkGumLine: "Glossy stretchy magenta-pink elastic strand linking landings"
        case .zigzagThunderStep: "Sharp electric-gold jagged lightning zigzags snapping point to point"
        case .iceWallSurge: "Jagged glacial ice spires erupting upward along the wake"
        case .shadowRiderSmoke: "Billowing jet-black smoke wisps edged with faint violet shimmer"
        case .pipeSmokeRibbon: "Ornate curling indigo-violet smoke tendrils with delicate loops"
        case .riverOfLivingLight: "Serene pale-emerald luminescent stream pulsing with drifting motes"
        case .goldenButterflies: "Fluttering warm gold butterflies scattering along the arc"
        case .dreamParade: "Whimsical procession of tiny colorful carnival pennants and sparkles"
        case .blueFlowerPath: "Delicate sky-blue petals blooming cleanly along every landing"
        case .greenSpiralBore: "Rotating emerald drill-helix rings spiraling forward through the arc"
        case .unravelingRedSeam: "Glowing crimson thread unraveling with crisp spark snips"
        case .puzzlePiecePath: "Interlocking cobalt puzzle tiles snapping together under the guide"
        case .skateTracings: "Crisp twin silver ice-blade arcs etched into shimmering frost"
        case .rainbowAirCurrent: "Luminous translucent rainbow thermal ribbons curling behind"
        case .gondolaWake: "Gentle V-shaped turquoise canal ripples fanning behind the guide"
        case .tankTreads: "Chunky twin armored track imprints rolling cleanly along the baseline"
        case .redCellStream: "Buoyant crimson biconcave discs drifting through a soft rose flow"
        case .musketRow: "Slender antique silhouettes forming a neat rhythmic row behind the arc"
        case .utilityPoles: "Silhouette power poles connected by gently swaying overhead wires"
        case .paperBirdSwarm: "Tiny crisp white folded paper birds fluttering out in formation"
        case .spinningTopGroove: "Concentric carved stadium rings trailing sparks behind each landing"
        case .triangleEmbers: "Bold flat geometric pink-and-teal triangular flame shards"
        case .notebookScrawl: "Faint ruled-paper stripes with crisp handwritten ink-stroke marks"
        }
    }

    /// Whether this track deals varied silhouettes or arc patterns through `KaraokeEffectVariationEngine`.
    public var usesVariation: Bool {
        switch self {
        case .lightningTether, .stardustSparkleCrumbs, .fireSmokeExhaust, .waterDropletWake, .sakuraFeatherWake, .sumiEInkBrushstroke,
             .growingVineWithFlowers, .lavaCrack, .sandPlume, .riverOfStars, .burningFuse, .tallGrassParting, .mossAndMushrooms,
             .fallingKana, .drippingShadow, .binaryStream, .crayonScribble, .bloomAndWitherSteps, .sootCarryingStarCandy,
             .sandStream, .zigzagThunderStep, .iceWallSurge, .shadowRiderSmoke, .goldenButterflies, .blueFlowerPath,
             .paperBirdSwarm, .triangleEmbers, .notebookScrawl:
            true
        default:
            false
        }
    }

    /// Whether this track reacts to the line's `KaraokeSoundEnvelope`.
    public var isAudioReactive: Bool { self == .heartbeatWaveformLine }
}

// MARK: - Hop geometry & libass-safe track emission

/// The guide and all its tracks share the same path. Classic hops use the original parabola.
struct KaraokeGuideHopArc {
    var hopIndex: Int
    var startCs: Int
    var endCs: Int
    var from: CGPoint
    var to: CGPoint
    var contactFrom: CGPoint
    var contactTo: CGPoint
    var apexHeight: Double
    var isVertical: Bool
    var path: [KaraokeGuideFrame] = []
    /// Duration (cs) of the following hop in the same line, used to catch up the tail cleanly on landing.
    var nextHopLengthCs: Int? = nil

    func point(at share: Double) -> CGPoint {
        if let first = path.first {
            let cs = Double(startCs) + Double(length) * share
            var a = first
            for b in path.dropFirst() {
                if cs <= Double(b.cs) {
                    let t = max(0, (cs - Double(a.cs)) / Double(b.cs - a.cs))
                    return CGPoint(x: a.point.x + (b.point.x - a.point.x) * t, y: a.point.y + (b.point.y - a.point.y) * t)
                }
                a = b
            }
            return a.point
        }
        let up = 4 * apexHeight * share * (1 - share)
        let x = from.x + (to.x - from.x) * share
        let y = from.y + (to.y - from.y) * share
        return isVertical ? CGPoint(x: x + up, y: y) : CGPoint(x: x, y: y - up)
    }

    func tangent(at share: Double) -> CGVector {
        let eps = 0.02
        let a = point(at: max(0, share - eps)), b = point(at: min(1, share + eps))
        let dx = b.x - a.x, dy = b.y - a.y, len = hypot(dx, dy)
        guard len > 0.001 else { return isVertical ? CGVector(dx: 0, dy: 1) : CGVector(dx: 1, dy: 0) }
        return CGVector(dx: dx / len, dy: dy / len)
    }

    func normal(at share: Double) -> CGVector {
        let t = tangent(at: share)
        return CGVector(dx: -t.dy, dy: t.dx)
    }
}

extension KaraokeLineAnimator {
    /// Emits 100% libass-safe `\p1` track/trail events strictly inside `budget` events (never more than `KaraokeAnimation.maxEventsPerLine`).
    func guideTrackEvents(
        hops: [KaraokeGuideHopArc], guide: KaraokeGuideMotion, look: Look, sungColor: String, budget: Int
    ) -> [KaraokeAnimatedEvent] {
        let kind = guide.trackKind
        guard kind != .none, !hops.isEmpty, budget > 0 else { return [] }
        let px = unit
        let rawWidth = guide.clampedTrackWidth
        let baseWidth = rawWidth * px
        let baseOpacity = guide.clampedTrackOpacity
        let customColor = guide.safeTrackColorHex.isEmpty ? nil : ASSExporter.assColorCode(fromHex: guide.safeTrackColorHex)
        let primaryColor = customColor ?? defaultTrackColor(for: kind, sungColor: sungColor)
        let trackLayer = look.layer + 1
        let engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0)

        var scheduledHops = hops
        for idx in scheduledHops.indices where idx + 1 < scheduledHops.count {
            scheduledHops[idx].nextHopLengthCs = scheduledHops[idx + 1].length
        }

        var out: [KaraokeAnimatedEvent] = []
        let perHopCap = max(1, budget / max(1, scheduledHops.count))

        for (hopPos, hop) in scheduledHops.enumerated() {
            let remaining = budget - out.count
            guard remaining > 0 else { break }
            let hopLimit = min(remaining, max(1, perHopCap))
            let made: [KaraokeAnimatedEvent]
            switch kind {
            case .none:
                made = []
            case .dottedBreadcrumbArc:
                made = emitDottedBreadcrumbs(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .glowingCometRibbon:
                made = emitCometRibbon(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .prismaticRainbowArc:
                made = emitPrismaticRainbow(hop: hop, customColor: customColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .stardustSparkleCrumbs:
                made = emitStardustCrumbs(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .neonLaserSightline:
                made = emitNeonLaserSightline(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .lightningTether:
                made = emitLightningTether(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .fireSmokeExhaust:
                made = emitFireSmokeExhaust(hop: hop, customColor: customColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .waterDropletWake:
                made = emitWaterDropletWake(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .sakuraFeatherWake:
                made = emitSakuraFeatherWake(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .sumiEInkBrushstroke:
                made = emitSumiEInkBrushstroke(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .musicalStaffWire:
                made = emitMusicalStaffWire(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .pawprintSteppingTrail:
                made = emitPawprintTrail(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .retroPixelBreadcrumbs:
                made = emitRetroPixelBreadcrumbs(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .rollercoasterRailTrack:
                made = emitRollercoasterRailTrack(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .heartbeatWaveformLine:
                made = emitHeartbeatWaveform(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            default:
                let ctx = KaraokeGuideTrailContext(
                    hops: scheduledHops, hop: hop, hopPosition: hopPos, isFirstHop: hopPos == 0, isLastHop: hopPos == scheduledHops.count - 1,
                    color: primaryColor, customColor: customColor, opacity: baseOpacity, width: baseWidth,
                    layer: trackLayer, engine: engine, guide: guide, sungColor: sungColor, limit: hopLimit
                )
                made = kind.category == .stylized ? emitStylizedGuideTrail(kind, ctx: ctx) : emitGeneralGuideTrail(kind, ctx: ctx)
            }
            out.append(contentsOf: made.prefix(remaining))
        }
        return Array(out.prefix(budget))
    }

    private func defaultTrackColor(for kind: KaraokeGuideTrackKind, sungColor: String) -> String {
        func code(_ hex: String) -> String { ASSExporter.assColorCode(fromHex: hex) ?? sungColor }
        switch kind {
        case .none, .dottedBreadcrumbArc, .glowingCometRibbon, .prismaticRainbowArc, .afterimages, .overclockedAfterimages:
            return sungColor
        case .stardustSparkleCrumbs: return code("#FFE57F")
        case .neonLaserSightline: return code("#3CF2FF")
        case .lightningTether: return code("#6CE8FF")
        case .fireSmokeExhaust: return code("#FF7A2E")
        case .waterDropletWake: return code("#66D9FF")
        case .sakuraFeatherWake: return code("#FFB5D6")
        case .sumiEInkBrushstroke: return code("#1C1F26")
        case .musicalStaffWire: return code("#F5E6B3")
        case .pawprintSteppingTrail: return code("#FFADC7")
        case .retroPixelBreadcrumbs: return code("#5CF2A0")
        case .rollercoasterRailTrack: return code("#D8E2F0")
        case .heartbeatWaveformLine: return code("#FF5C8A")
        // R2–R8 Motion
        case .machRings: return code("#9CF4FF")
        case .doubleHelix: return code("#FF6CE6")
        case .contrail: return code("#E4F2FF")
        case .tireMarks: return code("#2E313B")
        case .lightWall: return code("#38E8FF")
        case .brokenTracerDashes: return code("#FFCE47")
        case .smearFrame: return code("#FF8C52")
        // R9–R17 Nature
        case .iceSlide: return code("#8BEBFF")
        case .growingVineWithFlowers: return code("#48C768")
        case .lavaCrack: return code("#FF4D1F")
        case .sandPlume: return code("#D9A86C")
        case .riverOfStars: return code("#4C5BFF")
        case .burningFuse: return code("#B88958")
        case .snowPrints: return code("#DDF4FF")
        case .tallGrassParting: return code("#3FA854")
        case .mossAndMushrooms: return code("#4D9E5B")
        // R18–R25 Japanese
        case .redThread: return code("#E62E43")
        case .prayerBeads: return code("#42B883")
        case .sacredRopePaperStreamers: return code("#D9B26F")
        case .lanternString: return code("#FF5C47")
        case .floatingRiverLanterns: return code("#FFD07A")
        case .carpStreamers: return code("#F04E4E")
        case .fallingKana: return code("#F0E6FF")
        case .woodenSandalPrints: return code("#B58052")
        // R26–R30 Magic & Gothic
        case .runeSteppingPlates: return code("#A678FF")
        case .gymnastRibbon: return code("#FF68B4")
        case .clockTicks: return code("#F2CF78")
        case .spiderSilk: return code("#DCE8F5")
        case .drippingShadow: return code("#201B2B")
        // R31–R36 Mecha & Cyber
        case .circuitTrace: return code("#2CE6A8")
        case .thrusterDiamonds: return code("#4EDBFF")
        case .hexPlates: return code("#47C7FF")
        case .binaryStream: return code("#42FF8E")
        case .chainLinks: return code("#A8B7CC")
        case .hazardTape: return code("#FFD426")
        // R37–R44 Games & Cute
        case .popUpPlatforms: return code("#68C959")
        case .coinLine: return code("#FFD53D")
        case .treasureMapDashes: return code("#C98E4B")
        case .fallingDominoes: return code("#F2F4F8")
        case .yarn: return code("#FF82A9")
        case .runningStitch: return code("#FFF0C9")
        case .crayonScribble: return code("#FF6B5C")
        case .fairyLights: return code("#FFE58F")
        // R45–R80 Stylized
        case .splittingComet: return code("#54F2FF")
        case .braidedCord: return code("#E84359")
        case .bloomAndWitherSteps: return code("#FF7DB8")
        case .fishShapedWaves: return code("#3DBEFF")
        case .sootCarryingStarCandy: return code("#FFE07A")
        case .railsOverWater: return code("#62D2E8")
        case .railsIntoTheStars: return code("#8FA8FF")
        case .redTaillightStreaks: return code("#FF2942")
        case .windingSerpentRoad: return code("#4CC985")
        case .rubberArmStretch: return code("#F2C29B")
        case .sandStream: return code("#E6B86A")
        case .wireAndGasJets: return code("#C2CEDE")
        case .pinkGumLine: return code("#FF52B8")
        case .zigzagThunderStep: return code("#FFE047")
        case .iceWallSurge: return code("#7AE8FF")
        case .shadowRiderSmoke: return code("#8F5BFF")
        case .pipeSmokeRibbon: return code("#7D6BFF")
        case .riverOfLivingLight: return code("#6BFFB8")
        case .goldenButterflies: return code("#FFD454")
        case .dreamParade: return code("#FF75B5")
        case .blueFlowerPath: return code("#66C2FF")
        case .greenSpiralBore: return code("#38EB8A")
        case .unravelingRedSeam: return code("#F02E4C")
        case .puzzlePiecePath: return code("#3B84FF")
        case .skateTracings: return code("#D6ECFF")
        case .rainbowAirCurrent: return code("#FF6B9D")
        case .gondolaWake: return code("#4AE0D8")
        case .tankTreads: return code("#5B635E")
        case .redCellStream: return code("#E6324B")
        case .musketRow: return code("#C9A96E")
        case .utilityPoles: return code("#2D3042")
        case .paperBirdSwarm: return code("#F5F7FA")
        case .spinningTopGroove: return code("#5CC4FF")
        case .triangleEmbers: return code("#FF4D94")
        case .notebookScrawl: return code("#2C3240")
        }
    }

    // MARK: Track alpha & placement helpers

    static func assAlpha(_ opacity: Double) -> String {
        let clamped = min(max(opacity, 0), 1)
        let byte = min(255, max(0, Int(((1 - clamped) * 255).rounded())))
        return String(format: "&H%02X&", byte)
    }

    /// Converts script-space closed contours into an integer `\p1` drawing with exact `\an5\pos` center so libass aligns every vertex cleanly.
    static func placedDrawing(_ contours: [[CGPoint]]) -> (center: CGPoint, drawing: String)? {
        let valid = contours.compactMap { pts -> [(Int, Int)]? in
            guard pts.count >= 3 else { return nil }
            let rounded = pts.compactMap { pt -> (Int, Int)? in
                guard pt.x.isFinite, pt.y.isFinite else { return nil }
                return (Int(pt.x.rounded()), Int(pt.y.rounded()))
            }
            return rounded.count >= 3 ? rounded : nil
        }
        guard !valid.isEmpty else { return nil }
        var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
        for contour in valid {
            for (x, y) in contour {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        let center = CGPoint(x: Double(minX + maxX) / 2, y: Double(minY + maxY) / 2)
        let drawing = valid.map { contour in
            let first = contour[0]
            let rest = contour.dropFirst().map { "\($0.0 - minX) \($0.1 - minY)" }.joined(separator: " ")
            return "m \(first.0 - minX) \(first.1 - minY) l \(rest)"
        }.joined(separator: " ")
        return (center, drawing)
    }

    /// Builds a closed variable-width ribbon contour along `centerline` with half-widths `halfWidths`.
    static func ribbonContour(_ centerline: [CGPoint], halfWidths: [Double]) -> [CGPoint] {
        guard centerline.count >= 2, centerline.count == halfWidths.count else { return [] }
        var left: [CGPoint] = [], right: [CGPoint] = []
        for idx in centerline.indices {
            let prev = centerline[max(0, idx - 1)]
            let next = centerline[min(centerline.count - 1, idx + 1)]
            let dx = next.x - prev.x, dy = next.y - prev.y
            let len = max(0.001, hypot(dx, dy))
            let nx = -dy / len, ny = dx / len
            let hw = max(0.75, halfWidths[idx])
            left.append(CGPoint(x: centerline[idx].x + nx * hw, y: centerline[idx].y + ny * hw))
            right.append(CGPoint(x: centerline[idx].x - nx * hw, y: centerline[idx].y - ny * hw))
        }
        return left + right.reversed()
    }

    static func discPoints(center: CGPoint, radius: Double, sides: Int = 10) -> [CGPoint] {
        let r = max(1, radius)
        return (0..<sides).map { i in
            let a = Double(i) * 2 * .pi / Double(sides)
            return CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
        }
    }

    static func rotatedBox(center: CGPoint, halfW: Double, halfH: Double, angle: Double) -> [CGPoint] {
        let c = cos(angle), s = sin(angle)
        let corners = [(-halfW, -halfH), (halfW, -halfH), (halfW, halfH), (-halfW, halfH)]
        return corners.map { (x, y) in CGPoint(x: center.x + x * c - y * s, y: center.y + x * s + y * c) }
    }

    func clampWindow(_ startCs: Int, _ endCs: Int, minSpan: Int = 4) -> (Int, Int)? {
        let s = max(0, min(startCs, durationCs))
        let e = max(s, min(endCs, durationCs))
        if e - s >= minSpan { return (s, e) }
        let expanded = min(durationCs, s + minSpan)
        return expanded > s ? (s, expanded) : nil
    }

    func staticEvent(
        window: (Int, Int), layer: Int, contours: [[CGPoint]], color: String, opacity: Double, blur: Double = 0, fadeInMs: Int = 40, fadeOutMs: Int = 180, extraTags: String = ""
    ) -> KaraokeAnimatedEvent? {
        guard let placed = Self.placedDrawing(contours) else { return nil }
        let lifeMs = (window.1 - window.0) * 10
        let fIn = min(fadeInMs, max(0, lifeMs / 3)), fOut = min(fadeOutMs, max(0, lifeMs / 2))
        let blurStr = blur > 0 ? Self.blurTag(blur) : ""
        let alpha = Self.assAlpha(opacity)
        return KaraokeAnimatedEvent(
            startCs: window.0, endCs: window.1, layer: layer,
            text: "{\\an5\\pos(\(Self.pixels(placed.center.x)),\(Self.pixels(placed.center.y)))\\1c\(color)\\1a\(alpha)\\bord0\\shad0\(blurStr)\\fad(\(fIn),\(fOut))\(extraTags)\\p1}\(placed.drawing){\\p0}"
        )
    }

    // MARK: Motion & Light (5)

    private func emitDottedBreadcrumbs(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, max(2, detail.isThin ? 3 : 5))
        let dotR = max(1.6 * unit, width * 0.72)
        var events: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let center = hop.point(at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: layer,
                contours: [Self.discPoints(center: center, radius: dotR, sides: 8)],
                color: color, opacity: opacity, blur: 0.4 * unit
            ) {
                events.append(ev)
            }
        }
        return events
    }

    private func emitCometRibbon(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let twoLayers = limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        var out: [KaraokeAnimatedEvent] = []
        let subSteps = 4
        for seg in segs {
            guard out.count < limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                return hop.point(at: t)
            }
            let outerWidths = (0...subSteps).map { i -> Double in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                return width * (0.42 + 1.08 * pow(t, 0.75))
            }
            let coreWidths = outerWidths.map { $0 * 0.45 }
            if let glow = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer,
                contours: [Self.ribbonContour(pts, halfWidths: outerWidths)],
                color: color, opacity: opacity * 0.62, blur: min(7 * unit, width * 1.6)
            ) { out.append(glow) }
            if twoLayers, out.count < limit, let core = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer,
                contours: [Self.ribbonContour(pts, halfWidths: coreWidths)],
                color: "&HFFFFFF&", opacity: min(1, opacity * 0.95), blur: 0.6 * unit
            ) { out.append(core) }
        }
        return out
    }

    private func emitPrismaticRainbow(
        hop: KaraokeGuideHopArc, customColor: String?, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let palette = ["#FF5E7E", "#FFAF45", "#5EE6A0", "#4FD4FF", "#B57CFF"].compactMap { ASSExporter.assColorCode(fromHex: $0) }
        let bandCount = min(limit, detail.isThin ? 3 : 5)
        let chosenColors: [String] = (0..<bandCount).map { idx in
            if idx == 0, let customColor { return customColor }
            return palette[(idx * palette.count / max(1, bandCount)) % palette.count]
        }
        let segCount = trailSegmentCount(for: hop, layersPerSegment: bandCount, limit: limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let bandHalf = max(0.8 * unit, width * 0.36)
        let spacing = bandHalf * 1.85
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            let s0 = seg.sampleStart, s1 = seg.s1
            for (idx, bandColor) in chosenColors.enumerated() {
                guard out.count < limit else { break }
                let offset = (Double(idx) - Double(bandCount - 1) / 2) * spacing
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    return CGPoint(x: p.x + n.dx * offset, y: p.y + n.dy * offset)
                }
                let widths = (0...subSteps).map { i -> Double in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    return bandHalf * (0.55 + 0.55 * sin(.pi * t))
                }
                if let ev = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: layer,
                    contours: [Self.ribbonContour(pts, halfWidths: widths)],
                    color: bandColor, opacity: opacity * 0.88, blur: 0.5 * unit
                ) { out.append(ev) }
            }
        }
        return out
    }

    private func emitStardustCrumbs(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 3 : 5)
        let px = unit
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let base = hop.point(at: share)
            let draw = engine.draw(.glints, syllable: hop.hopIndex, particle: idx)
            let drift = hop.trailingDrift(
                back: (5 + 6 * draw.spread) * px,
                up: (idx.isMultiple(of: 2) ? 1.0 : -1.0) * (5 + 6 * draw.spread) * px,
                at: share
            )
            let to = CGPoint(x: base.x + drift.dx, y: base.y + drift.dy)
            let scVal = (5.0 + width / px * 0.85) * px * draw.scale
            let blurPx = 0.8 * px
            let half = max(8 * px, scVal * 1.2 + ceil(blurPx * 2.5) + 3)
            let box = CGRect(
                x: min(base.x, to.x) - half, y: min(base.y, to.y) - half,
                width: abs(to.x - base.x) + half * 2, height: abs(to.y - base.y) + half * 2
            )
            guard let sched = trailingStampSchedule(forBox: box, share: share, hop: hop) else { continue }
            let scale = Self.pixels(scVal)
            let small = Self.pixels((2.2 + width / px * 0.4) * px * draw.scale)
            let tint = idx.isMultiple(of: 2) ? color : "&HFFFFFF&"
            let lifeMs = (sched.endCs - sched.startCs) * 10
            out.append(KaraokeAnimatedEvent(
                startCs: sched.startCs, endCs: sched.endCs, layer: layer,
                text: "{\\an5\\move(\(Self.pixels(base.x)),\(Self.pixels(base.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\\1c\(tint)\\1a\(Self.assAlpha(opacity))\\bord0\\shad0\(Self.blurTag(blurPx))\(draw.turn)\\fscx\(scale)\\fscy\(scale)\\fad(0,\(lifeMs))\(sched.clipTags)\\t(0,\(lifeMs),\\fscx\(small)\\fscy\(small))\\p1}\(draw.drawing){\\p0}"
            ))
        }
        return out
    }

    private func emitNeonLaserSightline(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        // Reserve 1 slot for the landing-only target reticle whenever budget >= 3.
        let reticleSlots = limit >= 3 ? 1 : 0
        let beamBudget = max(1, limit - reticleSlots)
        let twoLayers = beamBudget >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: beamBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < beamBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in
                hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps))
            }
            let outerHW = Array(repeating: max(1.4 * unit, width * 0.85), count: pts.count)
            let innerHW = Array(repeating: max(0.75 * unit, width * 0.34), count: pts.count)
            if let beamGlow = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer,
                contours: [Self.ribbonContour(pts, halfWidths: outerHW)],
                color: color, opacity: opacity * 0.65, blur: min(5 * unit, width * 1.4)
            ) { out.append(beamGlow) }
            if twoLayers, out.count < beamBudget, let core = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer,
                contours: [Self.ribbonContour(pts, halfWidths: innerHW)],
                color: "&HFFFFFF&", opacity: min(1, opacity), blur: 0.4 * unit
            ) { out.append(core) }
        }
        // 21h special case: target reticle appears ONLY upon landing (`startCs == hop.endCs`), never before arrival.
        if reticleSlots > 0, out.count < limit {
            let target = hop.contactTo
            let r = max(6 * unit, width * 2.6), tick = max(3 * unit, width * 1.1), halfStroke = max(0.8 * unit, width * 0.28)
            var contours: [[CGPoint]] = []
            let ringOuter = Self.discPoints(center: target, radius: r, sides: 12)
            let ringInner = Self.discPoints(center: target, radius: max(1, r - halfStroke * 2), sides: 12).reversed()
            contours.append(ringOuter)
            contours.append(Array(ringInner))
            contours.append(Self.rotatedBox(center: CGPoint(x: target.x - r - tick * 0.4, y: target.y), halfW: tick, halfH: halfStroke, angle: 0))
            contours.append(Self.rotatedBox(center: CGPoint(x: target.x + r + tick * 0.4, y: target.y), halfW: tick, halfH: halfStroke, angle: 0))
            contours.append(Self.rotatedBox(center: CGPoint(x: target.x, y: target.y - r - tick * 0.4), halfW: halfStroke, halfH: tick, angle: 0))
            contours.append(Self.rotatedBox(center: CGPoint(x: target.x, y: target.y + r + tick * 0.4), halfW: halfStroke, halfH: tick, angle: 0))
            if let reticle = landingMarkerEvent(
                hop: hop, layer: layer, contours: contours,
                color: color, opacity: min(1, opacity * 0.95), blur: 0.6 * unit,
                lifeTags: { lifeMs in
                    "\\fscx135\\fscy135\\t(0,\(min(lifeMs, max(20, lifeMs * 2 / 3))),\\fscx100\\fscy100)"
                }
            ) {
                out.append(reticle)
            }
        }
        return out
    }

    // MARK: Elemental & Action (5)

    private func emitLightningTether(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        // Deterministic, zero-adjacent-repeat crackle pattern selected via KaraokeEffectVariationEngine.
        let patternIndex = engine.variantIndex(key: "track.lightningTether", count: 5, syllable: hop.hopIndex)
        let patterns: [[Double]] = [
            [0, 0.85, -0.65, 1.0, -0.8, 0.55, -0.4, 0],
            [0, -0.9, 0.7, -0.5, 0.95, -0.75, 0.45, 0],
            [0, 0.6, 0.9, -0.95, 0.4, -0.6, 0.8, 0],
            [0, -0.55, -0.85, 0.8, -0.95, 0.65, -0.35, 0],
            [0, 0.95, -0.45, -0.85, 0.75, 0.4, -0.8, 0],
        ]
        let offsets = patterns[patternIndex]
        let jitterAmp = max(5 * unit, width * 2.4) * engine.sample(key: "track.lightningTether.amp", syllable: hop.hopIndex, low: 0.82, high: 1.24)
        let count = offsets.count - 1
        let fullPts = offsets.enumerated().map { idx, sign -> CGPoint in
            let t = Double(idx) / Double(count)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let disp = sign * jitterAmp
            return CGPoint(x: p.x + n.dx * disp, y: p.y + n.dy * disp)
        }
        let twoLayers = limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < limit else { break }
            let pts = KaraokeGuideTrailShapes.slicePolyline(fullPts, from: seg.sampleStart, to: seg.s1)
            guard pts.count >= 2 else { continue }
            let outerHW = pts.indices.map { i -> Double in
                let t = seg.sampleStart + (seg.s1 - seg.sampleStart) * Double(i) / Double(max(1, pts.count - 1))
                return max(1.1 * unit, width * (0.45 + 0.55 * sin(.pi * t)))
            }
            let coreHW = outerHW.map { max(0.6 * unit, $0 * 0.42) }
            if let glow = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer,
                contours: [Self.ribbonContour(pts, halfWidths: outerHW)],
                color: color, opacity: opacity * 0.78, blur: min(6 * unit, width * 1.5)
            ) { out.append(glow) }
            if twoLayers, out.count < limit, let core = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer,
                contours: [Self.ribbonContour(pts, halfWidths: coreHW)],
                color: "&HFFFFFF&", opacity: min(1, opacity), blur: 0.4 * unit
            ) { out.append(core) }
        }
        return out
    }

    private func emitFireSmokeExhaust(
        hop: KaraokeGuideHopArc, customColor: String?, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 3 : 5)
        let px = unit
        let flameColor = customColor ?? (ASSExporter.assColorCode(fromHex: "#FF7A2E") ?? "&H2E7AFF&")
        let emberColor = ASSExporter.assColorCode(fromHex: "#FFD166") ?? "&H66D1FF&"
        let smokeColor = ASSExporter.assColorCode(fromHex: "#98A4B3") ?? "&HB3A498&"
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let base = hop.point(at: share)
            let isSmoke = idx.isMultiple(of: 2)
            let deck: KaraokeSilhouetteDeck = isSmoke ? .puffs : .flames
            let draw = engine.draw(deck, syllable: hop.hopIndex, particle: idx)
            let drift = hop.trailingDrift(back: (10 + 8 * draw.spread) * px, up: (isSmoke ? 12 : 7) * px, at: share)
            let to = CGPoint(x: base.x + drift.dx, y: base.y + drift.dy)
            let wUnit = width / px
            let s0Val = (isSmoke ? (5.5 + wUnit * 0.7) : (4.8 + wUnit * 0.75)) * px * draw.scale
            let s1Val = (isSmoke ? (9.5 + wUnit * 1.0) : (2.0 + wUnit * 0.35)) * px * draw.scale
            let blurPx = isSmoke ? min(5 * px, 2.5 * px + width * 0.4) : 1.0 * px
            let half = max(10 * px, max(s0Val, s1Val) * 1.2 + ceil(blurPx * 2.5) + 3)
            let box = CGRect(
                x: min(base.x, to.x) - half, y: min(base.y, to.y) - half,
                width: abs(to.x - base.x) + half * 2, height: abs(to.y - base.y) + half * 2
            )
            guard let sched = trailingStampSchedule(forBox: box, share: share, hop: hop) else { continue }
            let s0 = Self.pixels(s0Val), s1 = Self.pixels(s1Val)
            let tint = idx == 0 ? flameColor : (isSmoke ? smokeColor : (idx % 3 == 1 ? emberColor : flameColor))
            let lifeMs = (sched.endCs - sched.startCs) * 10
            out.append(KaraokeAnimatedEvent(
                startCs: sched.startCs, endCs: sched.endCs, layer: layer,
                text: "{\\an5\\move(\(Self.pixels(base.x)),\(Self.pixels(base.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\\1c\(tint)\\1a\(Self.assAlpha(isSmoke ? opacity * 0.62 : opacity))\\bord0\\shad0\(Self.blurTag(blurPx))\(draw.turn)\\fscx\(s0)\\fscy\(s0)\\fad(0,\(lifeMs))\(sched.clipTags)\\t(0,\(lifeMs),\\fscx\(s1)\\fscy\(s1))\\p1}\(draw.drawing){\\p0}"
            ))
        }
        return out
    }

    private func emitWaterDropletWake(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 3 : 5)
        let px = unit
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let base = hop.point(at: share)
            let isBubble = idx.isMultiple(of: 2)
            let draw = engine.draw(.splashes, syllable: hop.hopIndex, particle: idx)
            let drift = hop.trailingDrift(back: (6 + 5 * draw.spread) * px, up: (isBubble ? 10.0 : -11.0) * draw.spread * px, at: share)
            if isBubble {
                let r = max(2.2 * px, width * 0.95) * draw.scale
                let bubbleRing = [
                    Self.discPoints(center: base, radius: r, sides: 10),
                    Array(Self.discPoints(center: base, radius: max(0.8, r * 0.62), sides: 10).reversed()),
                ]
                if let ev = trailingStampEvent(
                    share: share, hop: hop, layer: layer, contours: bubbleRing, drift: drift,
                    color: color, opacity: opacity * 0.88, blur: 0.5 * px, peakScale: 1.20,
                    lifeTags: { lifeMs in "\\t(0,\(lifeMs),\\fscx120\\fscy120)" }
                ) {
                    out.append(ev)
                }
            } else {
                let to = CGPoint(x: base.x + drift.dx, y: base.y + drift.dy)
                let scVal = (4.5 + width / px * 0.7) * px * draw.scale
                let blurPx = 0.5 * px
                let half = max(8 * px, scVal * 1.2 + ceil(blurPx * 2.5) + 3)
                let box = CGRect(
                    x: min(base.x, to.x) - half, y: min(base.y, to.y) - half,
                    width: abs(to.x - base.x) + half * 2, height: abs(to.y - base.y) + half * 2
                )
                guard let sched = trailingStampSchedule(forBox: box, share: share, hop: hop) else { continue }
                let lifeMs = (sched.endCs - sched.startCs) * 10
                let sc = Self.pixels(scVal)
                out.append(KaraokeAnimatedEvent(
                    startCs: sched.startCs, endCs: sched.endCs, layer: layer,
                    text: "{\\an5\\move(\(Self.pixels(base.x)),\(Self.pixels(base.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\\1c\(color)\\1a\(Self.assAlpha(opacity))\\bord0\\shad0\(Self.blurTag(blurPx))\(draw.turn)\\fscx\(sc)\\fscy\(sc)\\fad(0,\(lifeMs))\(sched.clipTags)\\p1}\(draw.drawing){\\p0}"
                ))
            }
        }
        return out
    }

    private func emitSakuraFeatherWake(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 3 : 5)
        let px = unit
        let featherColor = ASSExporter.assColorCode(fromHex: "#FFF5FA") ?? "&HFAF5FF&"
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let base = hop.point(at: share)
            let draw = engine.draw(.petals, syllable: hop.hopIndex, particle: idx)
            let isFeather = idx > 0 && idx.isMultiple(of: 3)
            let drift = hop.trailingDrift(back: (10 + 8 * draw.spread) * px, up: -(8 + 6 * draw.spread) * px, at: share)
            let to = CGPoint(x: base.x + drift.dx, y: base.y + drift.dy)
            let wUnit = width / px
            let scVal = (5.0 + wUnit * 0.8) * px * draw.scale * (isFeather ? CompositeVectorIcon.sizeFactor : 1)
            let blurPx = 0.5 * px
            let half = max(10 * px, scVal * 1.2 + ceil(blurPx * 2.5) + 3)
            let box = CGRect(
                x: min(base.x, to.x) - half, y: min(base.y, to.y) - half,
                width: abs(to.x - base.x) + half * 2, height: abs(to.y - base.y) + half * 2
            )
            guard let sched = trailingStampSchedule(forBox: box, share: share, hop: hop) else { continue }
            let lifeMs = (sched.endCs - sched.startCs) * 10
            let sc = Self.pixels(scVal)
            let shape = isFeather ? Self.fromCorner(KaraokeParticleShape.feather.drawing) : draw.drawing
            let tint = isFeather ? featherColor : color
            let spin = draw.isMirrored ? -120.0 : 120.0
            out.append(KaraokeAnimatedEvent(
                startCs: sched.startCs, endCs: sched.endCs, layer: layer,
                text: "{\\an5\\move(\(Self.pixels(base.x)),\(Self.pixels(base.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\\1c\(tint)\\1a\(Self.assAlpha(opacity))\\bord0\\shad0\(Self.blurTag(blurPx))\(draw.turn)\\fscx\(sc)\\fscy\(sc)\\fad(0,\(lifeMs))\(sched.clipTags)\\t(0,\(lifeMs),\\frz\(Self.pixels(draw.tilt + spin)))\\p1}\(shape){\\p0}"
            ))
        }
        return out
    }

    private func emitSumiEInkBrushstroke(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let splatCount = min(max(0, limit - 2), detail.isThin ? 1 : 2)
        let strokeBudget = max(1, limit - splatCount)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: strokeBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < strokeBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in
                hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps))
            }
            let brushHW = (0...subSteps).map { i -> Double in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let pressure = sin(.pi * pow(t, 0.82))
                return max(0.75 * unit, width * (0.28 + 1.35 * pressure))
            }
            if let stroke = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer,
                contours: [Self.ribbonContour(pts, halfWidths: brushHW)],
                color: color, opacity: opacity, blur: 0.7 * unit
            ) { out.append(stroke) }
        }
        // Deterministic ink splatter droplets off the crest via KaraokeEffectVariationEngine.
        for idx in 0..<splatCount {
            guard out.count < limit else { break }
            let draw = engine.draw(.inkBlots, syllable: hop.hopIndex, particle: idx)
            let share = idx == 0 ? 0.38 : 0.68
            let p = hop.point(at: share), n = hop.normal(at: share)
            let off = (idx == 0 ? 1.0 : -1.0) * (7 + 6 * draw.spread) * unit
            let pos = CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off)
            let scVal = (4.2 + width / unit * 0.65) * unit * draw.scale
            let blurPx = 0.5 * unit
            let half = max(8 * unit, scVal * 1.2 + ceil(blurPx * 2.5) + 3)
            let box = CGRect(x: pos.x - half, y: pos.y - half, width: half * 2, height: half * 2)
            guard let sched = trailingStampSchedule(forBox: box, share: share, hop: hop) else { continue }
            let lifeMs = (sched.endCs - sched.startCs) * 10
            let sc = Self.pixels(scVal)
            out.append(KaraokeAnimatedEvent(
                startCs: sched.startCs, endCs: sched.endCs, layer: layer,
                text: "{\\an5\\pos(\(Self.pixels(pos.x)),\(Self.pixels(pos.y)))\\1c\(color)\\1a\(Self.assAlpha(opacity * 0.88))\\bord0\\shad0\(Self.blurTag(blurPx))\(draw.turn)\\fscx\(sc)\\fscy\(sc)\\fad(0,\(lifeMs))\(sched.clipTags)\\p1}\(draw.drawing){\\p0}"
            ))
        }
        return out
    }

    // MARK: Playful & Stylized (5)

    private func emitMusicalStaffWire(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let noteCount = min(max(0, limit - 2), detail.isThin ? 1 : 2)
        let staffBudget = max(1, limit - noteCount)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: staffBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let wireHW = max(0.65 * unit, width * 0.24)
        let gap = max(2.8 * unit, width * 1.15)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < staffBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            var wireContours: [[CGPoint]] = []
            for lane in [-1.0, 0.0, 1.0] {
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    return CGPoint(x: p.x + n.dx * lane * gap, y: p.y + n.dy * lane * gap)
                }
                wireContours.append(Self.ribbonContour(pts, halfWidths: Array(repeating: wireHW, count: pts.count)))
            }
            if let staff = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer, contours: wireContours,
                color: color, opacity: opacity * 0.82, blur: 0.3 * unit
            ) { out.append(staff) }
        }
        // Perched melody notes appearing behind the guide along the staff.
        for idx in 0..<noteCount {
            guard out.count < limit else { break }
            let share = noteCount == 1 ? 0.48 : (idx == 0 ? 0.34 : 0.68)
            let p = hop.point(at: share), n = hop.normal(at: share)
            let lane: Double = idx.isMultiple(of: 2) ? -0.5 : 0.5
            let pos = CGPoint(x: p.x + n.dx * lane * gap, y: p.y + n.dy * lane * gap)
            let scVal = (42 + width / unit * 6) * unit
            let half = max(8 * unit, scVal * 0.16 + 4)
            let box = CGRect(x: pos.x - half, y: pos.y - half, width: half * 2, height: half * 2)
            guard let sched = trailingStampSchedule(forBox: box, share: share, hop: hop) else { continue }
            let sc = Self.pixels(scVal)
            let lifeMs = (sched.endCs - sched.startCs) * 10
            out.append(KaraokeAnimatedEvent(
                startCs: sched.startCs, endCs: sched.endCs, layer: layer,
                text: "{\\an5\\pos(\(Self.pixels(pos.x)),\(Self.pixels(pos.y)))\\1c\(color)\\1a\(Self.assAlpha(opacity))\\bord0\\shad0\\fscx\(sc)\\fscy\(sc)\\fad(0,\(lifeMs))\(sched.clipTags)\\p1}\(Self.fromCorner(KaraokeParticleShape.musicNote.drawing)){\\p0}"
            ))
        }
        return out
    }

    private func emitPawprintTrail(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 2 : 4)
        let padR = max(2.2 * unit, width * 0.85)
        let strideOffset = max(3.0 * unit, width * 1.1)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share), t = hop.tangent(at: share), n = hop.normal(at: share)
            let side: Double = idx.isMultiple(of: 2) ? 1 : -1
            let center = CGPoint(x: p.x + n.dx * side * strideOffset, y: p.y + n.dy * side * strideOffset)
            let angle = atan2(t.dy, t.dx) + side * 0.22
            let c = cos(angle), s = sin(angle)
            func local(_ lx: Double, _ ly: Double) -> CGPoint {
                CGPoint(x: center.x + lx * c - ly * s, y: center.y + lx * s + ly * c)
            }
            let contours: [[CGPoint]] = [
                Self.discPoints(center: local(-padR * 0.25, 0), radius: padR, sides: 8),
                Self.discPoints(center: local(padR * 1.05, -padR * 0.72), radius: padR * 0.48, sides: 6),
                Self.discPoints(center: local(padR * 1.32, 0), radius: padR * 0.52, sides: 6),
                Self.discPoints(center: local(padR * 1.05, padR * 0.72), radius: padR * 0.48, sides: 6),
            ]
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: layer, contours: contours,
                color: color, opacity: opacity, blur: 0.3 * unit
            ) { out.append(ev) }
        }
        return out
    }

    private func emitRetroPixelBreadcrumbs(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 3 : 6)
        let cell = max(3.0 * unit, (width * 1.35).rounded())
        let half = max(1.5 * unit, cell * 0.46)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let raw = hop.point(at: share)
            let snapped = CGPoint(x: (raw.x / cell).rounded() * cell, y: (raw.y / cell).rounded() * cell)
            let box = Self.rotatedBox(center: snapped, halfW: half, halfH: half, angle: 0)
            let tint = idx > 0 && idx.isMultiple(of: 3) ? "&HFFFFFF&" : color
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: layer, contours: [box],
                color: tint, opacity: opacity, blur: 0
            ) { out.append(ev) }
        }
        return out
    }

    private func emitRollercoasterRailTrack(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let twoLayers = limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let railHW = max(0.8 * unit, width * 0.32)
        let trackGap = max(3.4 * unit, width * 1.35)
        let tieHalfLen = trackGap + railHW * 1.5
        let tieHalfThick = max(0.75 * unit, width * 0.26)
        let tieColor = ASSExporter.assColorCode(fromHex: "#6D7A8F") ?? color
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            if twoLayers {
                let tieMid = (seg.s0 + seg.s1) * 0.5
                let p = hop.point(at: tieMid), t = hop.tangent(at: tieMid)
                let tieContour = Self.rotatedBox(center: p, halfW: tieHalfThick, halfH: tieHalfLen, angle: atan2(t.dy, t.dx))
                if let ties = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: layer, contours: [tieContour],
                    color: tieColor, opacity: opacity * 0.82, blur: 0
                ) { out.append(ties) }
            }
            guard out.count < limit else { break }
            let railContours: [[CGPoint]] = [-1.0, 1.0].map { side in
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    return CGPoint(x: p.x + n.dx * side * trackGap, y: p.y + n.dy * side * trackGap)
                }
                return Self.ribbonContour(pts, halfWidths: Array(repeating: railHW, count: pts.count))
            }
            if let rails = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer, contours: railContours,
                color: color, opacity: opacity, blur: 0.3 * unit
            ) { out.append(rails) }
        }
        return out
    }

    private func emitHeartbeatWaveform(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let steps = detail.isThin ? 12 : 20
        let ampMax = max(6 * unit, width * 3.0)
        let startMs = hop.startCs * 10
        let spanMs = max(20, (hop.endCs - hop.startCs) * 10)
        let reactSensitivity = animation.audioReactive?.sensitivity ?? 1.0
        let fullPts = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let windowEnv = sin(.pi * t)
            let wave: Double
            let sampleMs = startMs + Int(Double(spanMs) * t)
            if let sound, let level = sound.level(fromMs: max(0, sampleMs - 20), toMs: sampleMs + 20) {
                let baseEnergy = 0.25 + level.loudness * 0.95 + level.accent * 0.75
                let energy = min(1.8, baseEnergy * max(0.5, reactSensitivity))
                let sign = sin(Double(i) * 1.9 + Double(hop.hopIndex) * 0.7) >= 0 ? 1.0 : -1.0
                wave = sign * energy * windowEnv
            } else {
                let qrs1 = exp(-pow((t - 0.34) / 0.055, 2)) - 0.55 * exp(-pow((t - 0.41) / 0.045, 2))
                let qrs2 = 0.65 * exp(-pow((t - 0.66) / 0.065, 2))
                let carrier = 0.25 * sin(t * 6 * .pi)
                wave = (qrs1 + qrs2 + carrier) * windowEnv
            }
            let disp = wave * ampMax
            return CGPoint(x: p.x + n.dx * disp, y: p.y + n.dy * disp)
        }
        let twoLayers = limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < limit else { break }
            let pts = KaraokeGuideTrailShapes.slicePolyline(fullPts, from: seg.sampleStart, to: seg.s1)
            guard pts.count >= 2 else { continue }
            let glowHW = Array(repeating: max(1.1 * unit, width * 0.68), count: pts.count)
            let coreHW = Array(repeating: max(0.65 * unit, width * 0.32), count: pts.count)
            if let glow = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer,
                contours: [Self.ribbonContour(pts, halfWidths: glowHW)],
                color: color, opacity: opacity * 0.72, blur: min(4 * unit, width * 1.2)
            ) { out.append(glow) }
            if twoLayers, out.count < limit, let core = trailingSegmentEvent(
                segment: seg, hop: hop, layer: layer,
                contours: [Self.ribbonContour(pts, halfWidths: coreHW)],
                color: "&HFFFFFF&", opacity: min(1, opacity), blur: 0.3 * unit
            ) { out.append(core) }
        }
        return out
    }
}
