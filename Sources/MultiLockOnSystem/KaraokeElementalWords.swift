import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19u What elements, cards and shows are called

extension KaraokeElementFamily {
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

extension KaraokeElementStyle {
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

extension KaraokeCardFace {
    var title: String {
        switch self {
        case .tarot: "Tarot"
        case .playingCard: "Playing Cards"
        }
    }
}

extension KaraokeStageShow {
    var title: String {
        switch self {
        case .velvetCurtain: "Velvet Curtain"
        case .dualSpotlights: "Dual Spotlights"
        }
    }
}

extension KaraokeSignatureFXKind {
    /// What the search of the **Customize** page looks at: with the names of all styles for the elements.
    var searchOption: KaraokeEffectBrowser.Option {
        self == .elementalForce ? .init(title, ([help] + KaraokeElementFamily.all.map(\.title) + KaraokeElementStyle.all.map(\.title)).joined(separator: " ")) : .init(title, help)
    }

    /// The name of a dial. Some effects of 19t and 19u have a better one than all others.
    func dialTitle(_ role: KaraokeSignatureDial.Role) -> String {
        switch (self, role) {
        case (.powerAura, .width): "Spread"
        case (.balloonInflatePop, .stretch): "Peak Size"
        case (.neonTubeIgnite, .blur): "Bloom"
        case (.spectrumBars, .count): "Bars"
        case (.rubberHoseMarch, .height): "Hop"
        default: role.title
        }
    }

    func dialHelp(_ role: KaraokeSignatureDial.Role) -> String {
        switch (self, role) {
        case (.powerAura, .width): "From the active syllable to the full line"
        case (.balloonInflatePop, .stretch): "How large a syllable is when its balloon pops"
        case (.neonTubeIgnite, .blur): "How far the light of the tube spreads"
        case (.spectrumBars, .count): "How many bars there are behind each syllable"
        case (.rubberHoseMarch, .height): "How high each syllable hops"
        case (.kintsugiCrackGlow, .width): "How thick the seams of gold are"
        case (.elementalForce, .size), (.balloonInflatePop, .size), (.neonTubeIgnite, .size), (.kintsugiCrackGlow, .size), (.constellationMap, .size), (.spectrumBars, .size),
             (.terminalCursor, .size), (.mercuryDrip, .size), (.rubberHoseMarch, .size): "How large the shapes are, against the size of the text"
        default: role.help
        }
    }
}
