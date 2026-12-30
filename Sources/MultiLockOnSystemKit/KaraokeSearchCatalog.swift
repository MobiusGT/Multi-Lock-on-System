/// 20c. Search metadata lives outside the Codable animation, icon and .gatx models.
public struct KaraokeSearchEntry<Value: Sendable>: KaraokeSearchableItem {
    public let id: String
    public let title: String
    public let subtitle: String
    public let groupTitle: String
    public let themeBucket: KaraokeSearchTheme
    public let keywords: [String]
    public let value: Value

    public init(id: String, title: String, subtitle: String = "", groupTitle: String, themeBucket: KaraokeSearchTheme,
                keywords: [String] = [], value: Value) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.groupTitle = groupTitle
        self.themeBucket = themeBucket
        self.keywords = keywords
        self.value = value
    }
}

public enum KaraokeSearchTheme: String, Sendable, CaseIterable {
    case action = "Action & Battle", mecha = "Mecha & Sci-Fi", magic = "Magical & Fantasy"
    case festival = "Festival & Old Japan", nature = "Nature & Weather", food = "Food & Cozy"
    case animals = "Animals & Cute", music = "Music & Stage", gaming = "Gaming & Retro"
    case iconic = "Iconic VFX", packs = "Themed Packs"

    public var categories: [KaraokePresetCategory] {
        // The four packs also appear under their own subjects.
        if self == .packs { return KaraokePresetCategory.themedPacks }
        return KaraokePresetCategory.allCases.filter { $0.searchTheme == self }
    }

    var tags: [String] {
        switch self {
        case .action: ["bold", "kinetic", "strike"]
        case .mecha: ["futuristic", "metallic", "energy"]
        case .magic: ["dreamy", "enchanted", "glow"]
        case .festival: ["traditional", "Japanese", "festive"]
        case .nature: ["organic", "flowing", "outdoors"]
        case .food: ["warm", "comfort", "playful"]
        case .animals: ["playful", "charming", "soft"]
        case .music: ["rhythm", "performance", "concert"]
        case .gaming: ["nostalgic", "arcade", "vintage"]
        case .iconic: ["cinematic", "dramatic", "dynamic"]
        case .packs: ["stylized", "colorful", "motion"]
        }
    }
}

extension KaraokePresetCategory {
    public var searchTheme: KaraokeSearchTheme {
        switch self {
        case .shonenAction, .battleShonen, .signatureKinetics, .popOffFall, .bounceImpacts, .fullTurnDrops: .action
        case .mechaSciFi, .neonCyber: .mecha
        case .magicalGirl, .magicalTransformation, .isekaiFantasy, .darkFantasy, .multiGhost, .mistAndEmblems: .magic
        case .festivalMatsuri, .samuraiManga: .festival
        case .spaceSkyWeather, .elementalForces, .romancePetals, .butterflyDrops: .nature
        case .foodAndTreats, .sliceOfLife: .food
        case .animalsAndTracks, .monsterTamer: .animals
        case .musicAndInstruments, .idolStage, .stageTransitions, .cleanBroadcast, .minimalist, .wholeLine: .music
        case .retroPop, .retroOVA, .gamingArcadeTabletop: .gaming
        case .mechaFields, .auraAndInk, .epicSweeps, .cinematicCuts, .asymmetricCinema, .perspective3D: .iconic
        case .creativeSignatures, .gradientsHollow, .flowingGradients: .iconic
        case .lineHandoffs, .guideMovements, .twoLineHandoffs, .guideTrails, .guidePacks, .stylizedGuides: .action
        case .lineScenes, .sungEffectsPack, .stylizedSungFX, .transitionPack, .stylizedTransitions: .music
        }
    }

    /// The mood and motion of a collection complement the individual preset's actual effects.
    fileprivate var descriptors: String {
        switch self {
        case .cleanBroadcast, .minimalist: "quiet simple clean subtle readable"
        case .magicalGirl, .magicalTransformation: "radiant pastel transformation shimmer"
        case .shonenAction, .battleShonen: "fierce explosive powerful punch"
        case .neonCyber: "electric luminous digital flicker"
        case .romancePetals: "tender romance floral gentle drift"
        case .retroPop, .retroOVA: "vibrant vintage pop analog"
        case .perspective3D: "depth camera rotate spin"
        case .popOffFall, .fullTurnDrops: "gravity tumble fall drop"
        case .gradientsHollow, .flowingGradients: "color bands outline blend"
        case .wholeLine, .asymmetricCinema: "staged entrance exit dramatic"
        case .mechaSciFi, .mechaFields: "mecha armor technology launch"
        case .monsterTamer: "adventure companion capture capsule bounce"
        case .isekaiFantasy: "adventure enchanted mystical quest"
        case .idolStage, .stageTransitions: "lively show performance reveal"
        case .sliceOfLife: "gentle relaxed everyday"
        case .darkFantasy: "ominous eerie shadow supernatural"
        case .samuraiManga: "comic brush sword slash"
        case .signatureKinetics: "dynamic rhythm camera movement"
        case .multiGhost: "echo afterimage copies trail"
        case .mistAndEmblems: "mysterious particles crest fade"
        case .lineHandoffs: "two lines handoff collision"
        case .foodAndTreats: "delicious snack sweet serve"
        case .animalsAndTracks: "creature pet tracks hop"
        case .bounceImpacts: "guide landing hit impact"
        case .butterflyDrops: "delicate wings flutter fall"
        case .auraAndInk: "intense power charge pulse"
        case .epicSweeps: "epic energy sweep wipe"
        case .cinematicCuts: "scene change transition cut"
        case .elementalForces: "elemental natural energy release"
        case .creativeSignatures: "whimsical playful animated"
        case .musicAndInstruments: "musical melody beat play"
        case .festivalMatsuri: "summer traditional festival Japan"
        case .spaceSkyWeather: "atmospheric celestial sky drift"
        case .gamingArcadeTabletop: "game arcade tabletop play"
        case .guideMovements: "bounce guide motion movement"
        case .lineScenes: "scene stage backdrop background scenery setting"
        case .twoLineHandoffs: "two lines handoff relay swap choreography transition"
        case .guideTrails: "bounce guide trail track path wake ribbon"
        case .guidePacks: "bounce guide pack icon warriors mecha magical yokai gothic school summer sports travel"
        case .stylizedGuides: "bounce guide stylized icon music tabletop food treats aquatic wildlife blades masks keepsakes gadgets magic cards vehicles oddities"
        case .sungEffectsPack: "sung syllable effect battle mecha magical comedy horror old Japan stage"
        case .transitionPack: "entry exit transitions handoffs"
        case .stylizedTransitions: "entry exit transitions title cards cinema doors worlds action stage flourish"
        case .stylizedSungFX: "sung syllable effect shonen action mecha sci fi magic fantasy mood drama comedy"
        }
    }
}

public enum KaraokeSearchCatalog {
    public typealias Preset = KaraokeSearchEntry<String>
    public typealias Icon = KaraokeSearchEntry<CompositeVectorIcon>
    public typealias EffectItem = KaraokeSearchEntry<Effect>

    public enum Effect: Sendable {
        case signature(KaraokeSignatureFXKind), style(KaraokeElementStyle)
        case foodAnimal(KaraokeFoodAnimalFXKind), thematic(KaraokeThematicFXKind)
        case track(KaraokeGuideTrackKind), impact(KaraokeBounceImpactKind)
        case transition(KaraokeWholeLineTransition), handoff(KaraokeLineHandoffMode)
        case beam(KaraokeBeamPalette), emitter(KaraokeBeamEmitter)
        case movement(KaraokeGuideMovement), scene(KaraokeLineSceneKind)
        case sung(KaraokeSungFXKind)
        case packMovement(KaraokePackMovement), packTrail(KaraokePackTrail), packRecipe(KaraokePackRecipeItem)
        case packGuide(KaraokePackGuideItem)
        case packHandoff(KaraokePackHandoff)
        case packTransition(KaraokePackTransition)
        case packSungFX(KaraokePackSungFX)
    }

    public static let presets = KaraokePresetCategory.allCases.flatMap { category in
        category.presets.map { preset($0, category: category) }
    }

    public static func preset(_ preset: KaraokeAnimationPreset, category: KaraokePresetCategory? = nil,
                              group: String = "Custom", extra: [String] = []) -> Preset {
        let animation = preset.animation
        let theme = category?.searchTheme ?? .packs
        var tags = theme.tags + extra + (preset.extras?.tags ?? [])
        if let category { tags.append(category.descriptors) }
        for fx in animation.signatures {
            tags += [fx.kind.title, fx.kind.searchTheme.rawValue]
            if let option = fx.option { tags.append(option.title) }
            if fx.element != .none { tags += [fx.element.title, fx.element.family.title] }
            if let icon = fx.icon { tags.append(icon.name) }
        }
        tags += animation.foodAnimalFX.map(\.kind.title) + animation.thematicFX.map(\.kind.title)
        tags += [animation.guideIcon, animation.particles?.icon, animation.backdrop?.icon].compactMap { $0?.name }
        if let motion = animation.guideMotion {
            if motion.movement != .classicHop { tags += [motion.movement.title, motion.movement.info.tags, motion.movement.help] }
            if motion.trackKind.isActive {
                tags += [motion.trackKind.title, motion.trackKind.help, motion.trackKind.category?.title ?? ""]
            }
            if motion.impact.isActive { tags.append(motion.impact.kind.title) }
            if motion.flutterDrop != nil { tags.append("Butterfly Flutter-Drop") }
        }
        if let scene = animation.scene { tags += ["Line Scene", scene.kind.title] + scene.kind.tags }
        for fx in animation.packSungFX { tags += [fx.title, fx.groupTitle, fx.themeBucket.rawValue] + fx.keywords }
        for fx in animation.sungFX { tags += [fx.kind.title, fx.kind.family.title, fx.kind.searchTheme.rawValue, fx.kind.searchGroup, fx.kind.tags] }
        if let line = animation.lineTransition {
            for cut in [line.entryTransition, line.exitTransition].compactMap({ $0 }) {
                tags += [cut.title, cut.searchTheme.rawValue, cut.group.rawValue]
            }
            for pack in [line.packEntryTransition, line.packExitTransition].compactMap({ $0 }) {
                tags += [pack.title, pack.groupTitle, pack.themeBucket.rawValue] + pack.keywords
            }
            if let pack = line.packHandoff { tags.append(pack.title) }
            if line.handoffMode != .none { tags.append(line.handoffMode.title) }
            if let beam = line.beamPalette { tags.append(beam.title) }
            if let emitter = line.emitter { tags.append(emitter.title) }
        }
        return Preset(id: "preset." + preset.name, title: preset.name, groupTitle: category?.title ?? group,
                      themeBucket: theme, keywords: tags, value: preset.name)
    }

    public static func icon(_ icon: CompositeVectorIcon, group: String = "My Icons", theme: KaraokeSearchTheme = .packs, extra: [String] = []) -> Icon {
        Icon(id: "icon." + icon.name, title: icon.name, groupTitle: group, themeBucket: theme,
             keywords: theme.tags + ["bounce", "guide", "hop"] + extra + icon.parts.map(\.label), value: icon)
    }

    public static let icons: [Icon] = {
        var items = CompositeVectorIcon.builtIn.map { icon($0, group: "Icons", theme: .iconic) }
        for group in KaraokeGuideTheme.allCases {
            let theme: KaraokeSearchTheme = switch group {
            case .mechaSciFi: .mecha
            case .captureCapsules: .animals
            case .battleShonen: .action
            case .magicalFantasy: .magic
            case .supernaturalRetro: .gaming
            }
            items += group.icons.map { icon($0, group: group.title, theme: theme) }
        }
        for group in KaraokeFoodAnimalGuideTheme.allCases {
            items += group.icons.map { icon($0, group: group.title, theme: group == .food ? .food : .animals) }
        }
        for group in KaraokeThematicGuideTheme.allCases {
            let theme: KaraokeSearchTheme = switch group {
            case .music: .music
            case .matsuri: .festival
            case .spaceWeather: .nature
            case .gaming: .gaming
            }
            items += group.icons.map { icon($0, group: group.title, theme: theme) }
        }
        for group in KaraokeGuidePackBatch1Theme.allCases {
            let (theme, tags): (KaraokeSearchTheme, [String]) = switch group {
            case .warriors: (.action, ["warrior", "warriors", "martial arts", "samurai", "ninja", "dojo", "combat", "weapon"])
            case .mecha: (.mecha, ["mecha", "robot", "sci-fi", "space", "tech", "machine", "orbital"])
            case .magicalGirl: (.magic, ["magical girl", "magical", "witch", "fantasy", "charm", "spell", "enchanted"])
            case .yokaiGothic: (.magic, ["yokai", "gothic", "spooky", "dark", "ghost", "folklore", "halloween", "supernatural"])
            case .schoolSummer: (.nature, ["school", "summer", "classroom", "slice of life", "nostalgia", "vacation", "heat"])
            case .sportsTravel: (.action, ["sports", "travel", "athlete", "vehicle", "journey", "ball", "court", "ride"])
            }
            items += group.icons.map { icon($0, group: group.title, theme: theme, extra: tags) }
        }
        for group in KaraokeGuidePackBatch2Theme.allCases {
            if group == .musicTabletop {
                let musicTags = ["music", "instrument", "stage", "concert", "band", "sound", "audio", "rhythm"]
                let tabletopTags = ["tabletop", "board game", "card game", "traditional", "japanese", "game"]
                items += group.icons.prefix(9).map { icon($0, group: group.title, theme: .music, extra: musicTags) }
                items += group.icons.dropFirst(9).map { icon($0, group: group.title, theme: .gaming, extra: tabletopTags) }
                continue
            }
            let (theme, tags): (KaraokeSearchTheme, [String]) = switch group {
            case .musicTabletop: (.music, [])
            case .foodTreats: (.food, ["food", "treat", "dessert", "sweet", "snack", "cafe", "pastry", "fruit", "tea"])
            case .aquaticWildlife: (.animals, ["animal", "wildlife", "aquatic", "ocean", "sea", "creature", "cute", "pet", "nature"])
            case .stylizedBlades: (.action, ["stylized", "blade", "sword", "weapon", "battle", "combat", "hero", "duel"])
            case .stylizedMasks: (.action, ["stylized", "mask", "wearable", "helmet", "glasses", "scarf", "ring", "costume"])
            case .stylizedSnacks: (.food, ["stylized", "food", "snack", "treat", "bento", "sweet", "fruit", "drink"])
            case .stylizedKeepsakes: (.magic, ["stylized", "keepsake", "charm", "relic", "memory", "key", "crystal", "ribbon"])
            case .stylizedGadgets: (.gaming, ["stylized", "gadget", "device", "retro", "toy", "tech", "tool", "mech"])
            case .stylizedMagicCards: (.magic, ["stylized", "magic", "card", "charm", "clover", "notebook", "pendulum", "arcane"])
            case .stylizedVehicles: (.mecha, ["stylized", "vehicle", "car", "bike", "tank", "boat", "train", "ride", "travel"])
            case .stylizedOddities: (.iconic, ["stylized", "oddity", "curio", "quirky", "charm", "relic", "forest", "box"])
            }
            items += group.icons.map { icon($0, group: group.title, theme: theme, extra: tags) }
        }
        return items + CompositeVectorIcon.settings.map { icon($0, group: "Frames & Bursts", theme: .iconic) }
    }()

    public static let effects: [EffectItem] = {
        var items: [EffectItem] = []
        func add(_ value: Effect, _ id: String, _ title: String, _ group: String, _ theme: KaraokeSearchTheme, _ tags: [String]) {
            items.append(EffectItem(id: id, title: title, groupTitle: group, themeBucket: theme, keywords: theme.tags + tags, value: value))
        }
        for kind in KaraokeSignatureFXKind.allCases {
            let theme = kind.searchTheme
            add(.signature(kind), "signature." + kind.rawValue, kind.title, kind.category.title, theme, kind.options.map(\.title) + ["syllable"])
        }
        for style in KaraokeElementStyle.all {
            add(.style(style), "element." + style.rawValue, style.title, style.family.title, .nature, ["elemental", "force", style.help])
        }
        for kind in KaraokeFoodAnimalFXKind.allCases {
            add(.foodAnimal(kind), "food." + kind.rawValue, kind.title, kind.category.title, kind.category == .food ? .food : .animals, [kind.help])
        }
        for kind in KaraokeThematicFXKind.activeCases {
            let theme: KaraokeSearchTheme = switch kind.category {
            case .music: .music
            case .matsuri: .festival
            case .spaceWeather: .nature
            case .gaming: .gaming
            case nil: .packs
            }
            add(.thematic(kind), "pack." + kind.rawValue, kind.title, kind.category?.title ?? theme.rawValue, theme, [kind.help])
        }
        for track in KaraokeGuideTrackKind.activeCases {
            let theme: KaraokeSearchTheme = switch track.category {
            case .motionLight, .stylized: .iconic
            case .elementalAction, .nature: .nature
            case .playfulStylized, .gamesCute: .gaming
            case .motion: .action
            case .japanese: .festival
            case .magicGothic: .magic
            case .mechaCyber: .mecha
            case nil: .iconic
            }
            add(.track(track), "track." + track.rawValue, track.title, "Guide Track", theme,
                ["Guide Tracks & Impacts", track.category?.title ?? "", "trail", "track", "arc", track.help])
        }
        for impact in KaraokeBounceImpactKind.activeCases {
            let theme: KaraokeSearchTheme = switch impact.family {
            case .nature: .nature
            case .cute: .animals
            case .fantasy: .magic
            default: .action
            }
            add(.impact(impact), "impact." + impact.rawValue, impact.title, "Bounce Impact", theme, [impact.family?.title ?? "", "landing", impact.help])
        }
        for transition in KaraokeWholeLineTransition.allCases {
            let theme = transition.searchTheme
            add(.transition(transition), "transition." + transition.rawValue, transition.title, "Transitions & Handoffs", theme, ["entry", "exit", "sweep", transition.group.rawValue])
        }
        for mode in KaraokeLineHandoffMode.allCases where mode != .none {
            add(.handoff(mode), "handoff." + mode.rawValue, mode.title, "Handoff", mode.searchTheme,
                ["two lines", "handoff", "transition", mode.group.rawValue] + mode.searchTags)
        }
        for palette in KaraokeBeamPalette.allCases {
            add(.beam(palette), "beam." + palette.rawValue, palette.title, "Hyper Energy Beam Sweep", .mecha, ["charge", "laser"])
        }
        for emitter in KaraokeBeamEmitter.allCases {
            add(.emitter(emitter), "emitter." + emitter.rawValue, emitter.title, "Hyper Energy Beam Sweep", .mecha, ["cannon", "pulse"])
        }
        for movement in KaraokeGuideMovement.activeCases {
            add(.movement(movement), "movement." + movement.rawValue, movement.title, "Guide Movement", movement.info.theme,
                ["Bounce Guide & Motion", movement.category.rawValue, movement.help, movement.info.tags])
        }
        for scene in KaraokeLineSceneKind.allCases {
            add(.scene(scene), "scene." + scene.rawValue, scene.title, "Line Scene", scene.searchTheme, ["scene", "background", "stage", scene.family.title, scene.help] + scene.tags)
        }
        for kind in KaraokeSungFXKind.allCases {
            add(.sung(kind), "sung." + kind.rawValue, kind.title, kind.searchGroup, kind.searchTheme, ["Sung FX", "Sung Syllable FX", kind.family.title, kind.help, kind.tags])
        }
        return items
    }()
}

private extension KaraokeSignatureFXKind {
    var searchTheme: KaraokeSearchTheme {
        switch self {
        case .plasmaWings, .prismaticWing, .orbitalPyramidShield, .cyberJack, .driveParticleSurge, .missileSwarm, .octagonalBarrier: .mecha
        case .terminalCursor, .rubberHoseMarch: .gaming
        case .spectrumBars, .balloonInflatePop: .music
        case .kintsugiCrackGlow: .festival
        case .syllableToMist, .windSweptStardust, .constellationMap: .nature
        case .spiritChain, .seraphPlume, .cathedralMosaic, .timeStopGears: .magic
        case .powerAura, .mangaImpact, .dropInCollisionExplode: .action
        default: .iconic
        }
    }
}

private extension KaraokeWholeLineTransition {
    var searchTheme: KaraokeSearchTheme {
        switch self {
        case .hyperBeamSweep, .saberCrossCut, .lockOnHUD: .mecha
        case .sumiBrush, .scrollUnroll, .paperPlaneFold: .festival
        case .velvetCurtain, .cascadeCurtain, .crossWipeCurtain: .music
        case .cardFlip, .battleShutter, .vhsTracking: .gaming
        case .dimensionalPortal, .angelicWings: .magic
        default:
            switch group {
            case .battle, .comedySport: .action
            case .mecha: .mecha
            case .magic, .supernatural: .magic
            case .romance: .nature
            case .stage: .music
            case .games: .gaming
            case .cardsAction: .action
            case .doorsWorlds: .magic
            case .stageFlourish: .music
            default: .iconic
            }
        }
    }
}

// MARK: - Shared display names for the catalog and editors

public extension KaraokeSignatureCategory {
    var title: String {
        switch self {
        case .depth: "3D & Camera"
        case .ghosts: "Ghosts"
        case .impacts: "Outline & Impact"
        case .particles: "Particles & Emblems"
        case .iconic: "Mecha, Cyber & Anime"
        case .creative: "Elements, Balloons & Creative"
        }
    }
}

public extension KaraokeSignatureFXKind {
    var title: String {
        switch self {
        case .seesaw3D: "3D Seesaw"
        case .doubleFlipVanish720: "Double Flip Vanish"
        case .cameraBeatPulse: "Camera Beat"
        case .carouselOrbit3D: "Orbit Turn"
        case .dominoWaveFlip: "Domino Flip"
        case .rotateDown360: "360° Rotate-Down"
        case .growingGlowWake: "Growing Glow"
        case .ghostLaunchDirectional: "Ghost Launch"
        case .chromaticFanSplit: "Pastel Fan"
        case .detachingLetterAuras: "Letter Auras"
        case .spiralVortexPeel: "Spiral Peel"
        case .mirrorFloorReflection: "Floor Reflection"
        case .echoStrobeTrail: "Echo Strobe"
        case .hollowOutlineFill: "Hollow to Filled"
        case .verticalRubberStretch: "Tall Stretch"
        case .slingshotDipBurst: "Slingshot"
        case .rotatingMergeBackground: "Turning Merge"
        case .dropInCollisionExplode: "Drop & Collide"
        case .windSweptStardust: "Stardust Wind"
        case .syllableToMist: "Turn to Mist"
        case .driveParticleSurge: "Drive Surge"
        case .emblemBannerFrame: "Banner & Crest"
        case .microJitterPop: "Jitter Pop"
        case .octagonalBarrier: "Octagonal Barrier Field"
        case .prismaticWing: "Prismatic Wing Ribbon"
        case .plasmaWings: "Twin Radiant Plume Wings"
        case .orbitalPyramidShield: "Orbital Prism Barrier Array"
        case .cyberJack: "Cyber-Net Jack-In & Jack-Out"
        case .powerAura: "Power-Up Ki Aura"
        case .seraphPlume: "Seraph Feather Plume"
        case .missileSwarm: "Micro-Missile Swarm Trails"
        case .timeStopGears: "Time-Stop Clockwork Gears"
        case .domainHorizon: "Domain Horizon Grid"
        case .spiritChain: "Spirit Chain Lock & Shatter"
        case .cathedralMosaic: "Cathedral Stained-Glass Mosaic"
        case .mangaImpact: "Manga Impact Frame & Speedlines"
        case .elementalForce: "Elemental Force"
        case .balloonInflatePop: "Balloon Inflate & Pop"
        case .neonTubeIgnite: "Neon Tube Buzz & Ignite"
        case .kintsugiCrackGlow: "Kintsugi Gold Crack Glow"
        case .constellationMap: "Constellation Connect-the-Dots"
        case .spectrumBars: "EQ Spectrum Bars"
        case .terminalCursor: "Retro Terminal Cursor"
        case .mercuryDrip: "Liquid Mercury Drip"
        case .rubberHoseMarch: "Rubber-Hose March"
        }
    }
}

public extension KaraokeSignatureOption {
    var title: String {
        switch self {
        case .perSyllable: "Each Syllable"
        case .steadyBeat: "Steady Beat"
        case .aroundX: "Head over Heels"
        case .aroundY: "Like a Door"
        case .aroundZ: "Like a Wheel"
        case .northEast: "Up Right"
        case .northWest: "Up Left"
        case .southEast: "Down Right"
        case .southWest: "Down Left"
        case .upAndDown: "Up and Down"
        case .fourWays: "Four Corners"
        case .eightWays: "Starburst"
        case .left: "Left"
        case .right: "Right"
        case .top: "Top"
        case .bottom: "Bottom"
        case .staysFilled: "Stays Filled"
        case .hollowAgain: "Hollow Again"
        case .vapor: "Smoke"
        case .sakura: "Petals"
        case .frost: "Snowflakes"
        case .ember: "Embers"
        case .starlight: "Stardust"
        case .water: "Water Drops"
        case .solarDrive: "Emerald Light"
        case .crimsonDrive: "Crimson Light"
        case .transAura: "Golden Aura"
        case .ownColor: "Own Color"
        case .cartwheel: "Cartwheel"
        case .somersault: "Somersault"
        case .spiralDrift: "Spiral Drift"
        case .afterLine: "After the Line"
        case .ripplePulse: "Ripple Pulse"
        case .barrierWall: "Barrier Wall"
        case .neutralizeShatter: "Neutralize & Shatter Exit"
        case .twinRibbons: "Twin Prismatic Ribbons"
        case .asymmetricSurge: "Asymmetric Nanomachine Surge"
        case .blazingPink: "Blazing Pink"
        case .azureCyan: "Azure Cyan"
        case .goldClassic: "Gold Classic"
        case .crimsonFury: "Crimson Fury"
        case .azureGod: "Azure God"
        case .rose: "Rose"
        case .silverInstinct: "Silver Surge"
        case .popAndVanish: "Pop & Vanish"
        case .colorReveal: "Inflate, Pop & Color Reveal"
        }
    }
}

public extension KaraokeWholeLineTransition {
    var title: String {
        switch self {
        case .conveyorRibbon: "Conveyor"
        case .gravitySlamBounce: "Gravity Slam"
        case .shatterReassembly: "Shatter & Rebuild"
        case .cinematicLetterbox: "Letterbox"
        case .magneticVacuum: "Magnet"
        case .pageFlipRevolving: "Revolving Page"
        case .crossWipeCurtain: "Light Wipe"
        case .hyperBeamSweep: "Hyper Energy Beam Sweep"
        case .angelicWings: "Angelic Wings Sweep"
        case .saberCrossCut: "Plasma Saber Cross-Cut"
        case .cycloneFunnel: "Cyclone Funnel Sweep"
        case .cascadeCurtain: "Cascade Curtain Wipe"
        case .mirrorShatter: "Mirror-World Glass Shatter"
        case .lockOnHUD: "Multi-Lock-On HUD Reticle Sweep"
        case .starfieldJump: "Hyperspace Starfield Jump"
        case .mangaPanel: "Manga Panel & Halftone Wipe"
        case .vhsTracking: "90s OVA VHS Tracking Glitch"
        case .dimensionalPortal: "Dimensional Portal Jump"
        case .sumiBrush: "Sumi-e Calligraphy Brush Wipe"
        case .scrollUnroll: "Ink-Wash Scroll Unroll"
        case .battleShutter: "Retro RPG Battle-Shutter Wipe"
        case .balloonFloatPop: "Balloon Float & Pop"
        case .splitFlapBoard: "Split-Flap Departure Board"
        case .paperPlaneFold: "Origami Fold & Paper Plane"
        case .cardFlip: "Tarot & Playing-Card Flip"
        case .velvetCurtain: "Velvet Curtain & Spotlights"
        case .eyecatchPlate: "Eyecatch Plate"
        case .previewCuts: "Preview Cuts"
        case .celStack: "Cel Stack"
        case .filmLeader: "Film Leader"
        case .storyboardToFinal: "Storyboard to Final"
        case .crtPowerOff: "CRT Power-Off"
        case .bladeRain: "Blade Rain"
        case .floorUppercut: "Floor Uppercut"
        case .flashStepApproach: "Flash-Step Approach"
        case .chainHaul: "Chain Haul"
        case .decoySwap: "Decoy Swap"
        case .wallBreak: "Wall Break"
        case .cutInStrip: "Cut-In Strip"
        case .catapultLaunch: "Catapult Launch"
        case .dockingLatch: "Docking Latch"
        case .hangarLift: "Hangar Lift"
        case .dropPods: "Drop Pods"
        case .selfDestruct: "Self-Destruct"
        case .printHead: "Print Head"
        case .hingeUnfold: "Hinge Unfold"
        case .drawnHeartOrStar: "Drawn Heart or Star"
        case .grimoire: "Grimoire"
        case .bloomingBud: "Blooming Bud"
        case .keyholeOfLight: "Keyhole of Light"
        case .midnightStrike: "Midnight Strike"
        case .teleportPad: "Teleport Pad"
        case .swallowedByShadow: "Swallowed by Shadow"
        case .endlessSlidingDoors: "Endless Sliding Doors"
        case .candleOut: "Candle Out"
        case .crowBurst: "Crow Burst"
        case .threadDescent: "Thread Descent"
        case .burningPaper: "Burning Paper"
        case .loveLetter: "Love Letter"
        case .passingTrain: "Passing Train"
        case .umbrellaReveal: "Umbrella Reveal"
        case .classroomCurtain: "Classroom Curtain"
        case .scatteredPhotos: "Scattered Photos"
        case .calendarTear: "Calendar Tear"
        case .chalkEraser: "Chalk Eraser"
        case .wakingEyes: "Waking Eyes"
        case .windshieldWiper: "Windshield Wiper"
        case .shoreline: "Shoreline"
        case .stageLift: "Stage Lift"
        case .lightByLight: "Light by Light"
        case .mirrorBall: "Mirror Ball"
        case .marchingBandSplit: "Marching Band Split"
        case .encounterSpiral: "Encounter Spiral"
        case .fallingBlocks: "Falling Blocks"
        case .slotReels: "Slot Reels"
        case .craneClaw: "Crane Claw"
        case .bootLogo: "Boot Logo"
        case .pipePop: "Pipe Pop"
        case .twinkleInTheSky: "Twinkle in the Sky"
        case .cartoonDash: "Cartoon Dash"
        case .giantMallet: "Giant Mallet"
        case .bananaSlip: "Banana Slip"
        case .fishingHook: "Fishing Hook"
        case .driftPark: "Drift Park"
        case .checkeredFlag: "Checkered Flag"
        case .finishTape: "Finish Tape"
        case .serifTitleCard: "Serif Title Card"
        case .flashCardCuts: "Flash-Card Cuts"
        case .hugeLetters: "One Huge Letter at a Time"
        case .redSlabTitles: "Red Slab Titles"
        case .jazzColorBlocks: "Jazz Color Blocks"
        case .recordScratch: "Record Scratch"
        case .freezeNameCard: "Freeze and Name Card"
        case .steelDoorSlam: "Steel Door Slam"
        case .shiftingCastleRooms: "Shifting Castle Rooms"
        case .endlessTatamiRooms: "Endless Tatami Rooms"
        case .doorInTheRuins: "Door in the Ruins"
        case .fourColorDoorDial: "Four-Color Door Dial"
        case .pinkDoor: "Pink Door"
        case .truthGate: "Truth Gate"
        case .upsideDownCastle: "Upside-Down Castle"
        case .sunbeamInTheRain: "Sunbeam in the Rain"
        case .nameReturn: "Name Return"
        case .treeOvernight: "Tree Overnight"
        case .sealIntoCard: "Seal into a Card"
        case .fiveSealedPieces: "Five Sealed Pieces"
        case .capsuleToss: "Capsule Toss"
        case .twoFingerTeleport: "Two-Finger Teleport"
        case .shellOfSand: "Shell of Sand"
        case .cloudSplitter: "Cloud Splitter"
        case .threeMachineCombine: "Three-Machine Combine"
        case .armorFromStatue: "Armor from the Statue"
        case .fallingColony: "Falling Colony"
        case .spaceDivide: "Space Divide"
        case .daysLeft: "Days Left"
        case .burntToWhiteAsh: "Burnt to White Ash"
        case .centerStageMark: "Center-Stage Mark"
        case .pictogramCrowd: "Pictogram Crowd"
        case .cardSweep: "Card Sweep"
        case .todaysResult: "Today's Result"
        case .pleaseStandBy: "Please Stand By"
        case .wrongShow: "Wrong Show"
        case .everyoneBackInside: "Everyone Back Inside"
        case .splitPanelRally: "Split-Panel Rally"
        case .conceptSketch: "Concept Sketch"
        case .endlessLoop: "Endless Loop"
        case .goldLeafPainting: "Gold-Leaf Painting"
        }
    }
}

public extension KaraokeLineHandoffMode {
    var title: String {
        switch self {
        case .none: "None"
        case .knockOff: "Knock Off"
        case .slashIntoPieces: "Slash into Pieces"
        case .batonPass: "Baton Pass"
        case .sharedLetters: "Shared Letters"
        case .zipper: "Zipper"
        case .orbitSwap: "Orbit Swap"
        case .gearMesh: "Gear Mesh"
        case .dripAndPool: "Drip and Pool"
        case .eclipsePass: "Eclipse Pass"
        case .tugOfWar: "Tug-of-War"
        case .tagTeamSwing: "Tag-Team Swing"
        case .seesawToss: "Seesaw Toss"
        case .samePoleMagnets: "Same-Pole Magnets"
        case .foldAndPass: "Fold and Pass"
        case .mirrorPoseFusion: "Mirror-Pose Fusion"
        case .clapSwap: "Clap Swap"
        case .twilightBodySwap: "Twilight Body Swap"
        case .otherSelf: "Other Self"
        case .crossCounter: "Cross-Counter"
        case .equalTrade: "Equal Trade"
        case .worldlineShift: "Worldline Shift"
        case .twoBirdsOneWing: "Two Birds, One Wing Each"
        case .hotAndColdSplash: "Hot and Cold Splash"
        case .purifyingArrow: "Purifying Arrow"
        }
    }
}

public extension KaraokeElementFamily {
    var title: String {
        switch self {
        case .none: "None"
        case .fire: "Fire"
        case .water: "Water"
        case .lightning: "Lightning"
        case .wind: "Wind"
        case .ice: "Ice & Frost"
        case .earth: "Earth & Magma"
        case .nature: "Nature & Blossom"
        case .lightAndVoid: "Light & Void"
        }
    }
}

public extension KaraokeElementStyle {
    var title: String {
        switch self {
        case .none: "None"
        case .flameTongues: "Roaring Flame Tongues"
        case .cinderEmbers: "Drifting Cinder & Ash"
        case .plasmaJet: "Blue Plasma Jet"
        case .fireballRing: "Expanding Fireball Ring"
        case .inkWave: "Ukiyo-e Ink Wave"
        case .risingBubbles: "Rising Ocean Bubbles"
        case .raindropRipples: "Raindrop Ripples"
        case .hydroSplash: "Hydro Splash"
        case .skyBolt: "Branching Sky-Bolt"
        case .sparkCage: "Static Spark Cage"
        case .railgunArc: "Railgun Arc"
        case .goldenCrackle: "Golden Crackling Aura"
        case .cycloneRibbons: "Cyclone Ribbons"
        case .leafGale: "Swirling Leaf Gale"
        case .airBlade: "Vacuum Air-Blade"
        case .dandelionDrift: "Dandelion Seed Drift"
        case .hexShardFreeze: "Hex-Shard Freeze"
        case .blizzardDrift: "Blizzard Snowdrift"
        case .glassShatter: "Frozen Glass Shatter"
        case .auroraVeil: "Aurora Borealis Veil"
        case .magmaSeam: "Magma Lava Seam"
        case .stoneDebris: "Levitating Stone Debris"
        case .sandstormSweep: "Desert Sandstorm Sweep"
        case .geodePop: "Crystal Geode Pop"
        case .sakuraTempest: "Sakura Petal Tempest"
        case .thornyVine: "Thorny Vine Unfurl"
        case .fireflyMeadow: "Golden Firefly Meadow"
        case .mapleDrift: "Maple Leaf Drift"
        case .haloBeam: "Feather & Halo Beam"
        case .eclipseCorona: "Solar Eclipse Corona"
        case .darkVortex: "Dark-Matter Vortex"
        case .realityRift: "Dimensional Reality Rift"
        }
    }

    var help: String {
        switch self {
        case .none: "Nothing is drawn"
        case .flameTongues: "Flames lick up behind each syllable"
        case .cinderEmbers: "Glowing cinders and gray ash drift up"
        case .plasmaJet: "A blue jet with shock diamonds stands behind each syllable"
        case .fireballRing: "Rings of fire spread and throw embers"
        case .inkWave: "Two waves with paper-white edges close in, as on a woodblock print"
        case .risingBubbles: "Bubbles wobble up, and some of them pop"
        case .raindropRipples: "A drop falls just before each syllable, and its rings spread"
        case .hydroSplash: "Water shoots up in a crown and to both sides"
        case .skyBolt: "A forked bolt strikes from above"
        case .sparkCage: "Small arcs flicker around the edges of each syllable"
        case .railgunArc: "A straight shot runs through the syllable with arcs around it"
        case .goldenCrackle: "A golden aura crackles in a new shape several times"
        case .cycloneRibbons: "Ribbons of wind circle the syllable on six levels"
        case .leafGale: "Green leaves tumble past in a gust"
        case .airBlade: "Crescents of air cut across from both sides"
        case .dandelionDrift: "Seeds sway up slowly and to one side"
        case .hexShardFreeze: "Crystals shoot up around the syllable and hold"
        case .blizzardDrift: "Snowflakes blow past and settle in a soft bank"
        case .glassShatter: "A pane of ice covers the syllable and breaks when it is over"
        case .auroraVeil: "Green and violet veils sway behind the line"
        case .magmaSeam: "The ground cracks open below the syllable and throws lava"
        case .stoneDebris: "Rocks rise from a ring of dust and turn slowly"
        case .sandstormSweep: "Clouds of sand sweep past"
        case .geodePop: "A stone splits, and crystals shoot out of it"
        case .sakuraTempest: "Petals whirl around a pale blossom"
        case .thornyVine: "Two vines with thorns grow along the syllable, and a rose opens"
        case .fireflyMeadow: "Fireflies blink above blades of grass"
        case .mapleDrift: "Red and orange leaves fall and sway"
        case .haloBeam: "A beam falls through a halo, with feathers in it"
        case .eclipseCorona: "A black sun with a crown of light, and a diamond at its edge"
        case .darkVortex: "Dark spirals pull in everything around them"
        case .realityRift: "A torn edge in cyan and magenta opens for a moment"
        }
    }
}

public extension KaraokeBeamPalette {
    var title: String {
        switch self {
        case .positronCannon: "Emerald Charge Cannon"
        case .azureWave: "Azure Wave"
        case .crimsonGold: "Crimson-Gold"
        case .magentaParticle: "Magenta Hyper-Beam"
        }
    }
}

public extension KaraokeBeamEmitter {
    var title: String { self == .cannon ? "Tactical Pulse Emitter" : "Energy Charge Orb" }
}


extension KaraokeSearchResult {
    /// Preserve the store's ranking and display-safe tag when routing a hit to the Customizer.
    package func mapItem<T>(_ transform: (Item) -> T) -> KaraokeSearchResult<T> {
        .init(item: transform(item), score: score, matchedTag: matchedTag)
    }
}

extension KaraokeSearchCatalog {
    public static func effect(for item: KaraokePackSearchItem) -> Effect {
        switch item.value {
        case .movement(let spec): .packMovement(spec)
        case .trail(let spec): .packTrail(spec)
        case .recipe(let spec): .packRecipe(spec)
        case .guide(let spec): .packGuide(spec)
        case .handoff(let spec): .packHandoff(spec)
        case .transition(let spec): .packTransition(spec)
        case .sungFX(let spec): .packSungFX(spec)
        }
    }
}
