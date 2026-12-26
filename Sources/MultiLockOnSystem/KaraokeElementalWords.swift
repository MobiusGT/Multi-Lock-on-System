import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19u What elements, cards and shows are called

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
