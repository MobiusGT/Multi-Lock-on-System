import MultiLockOnSystemKit
import SwiftUI

// MARK: - 19g What the library shows

/// The filter, the search and the page of the animation library. It stays as it was left until the app quits.
@MainActor
@Observable
final class KaraokeGallery {
    enum Page: String, CaseIterable { case library = "Library", customize = "Customize" }

    enum Filter: Hashable, CaseIterable {
        case all, category(KaraokePresetCategory), custom

        static let allCases: [Filter] = [.all] + KaraokePresetCategory.allCases.map(Filter.category) + [.custom]

        var title: String {
            switch self {
            case .all: "All"
            case .category(let category): category.title
            case .custom: "Custom"
            }
        }

        var help: String {
            switch self {
            case .all: "Show every preset"
            case .category(let category): "Show only \(category.title) presets"
            case .custom: "Show only the presets that you saved"
            }
        }
    }

    /// Cards below one title.
    struct Shelf: Identifiable, Equatable {
        let title: String
        let presets: [KaraokeAnimationPreset]
        var id: String { title }
    }

    static let none = KaraokeAnimationPreset(name: "None", animation: .none)

    var page = Page.library
    var filter = Filter.all
    var search = ""
    /// The cards scroll. None of them moves until they rest.
    var isScrolling = false

    private struct Look: Hashable {
        let fill: KaraokeTagStyle?
        let animation: KaraokeAnimation
    }

    /// Counting the events of a preset takes a moment, and a card is drawn many times.
    @ObservationIgnored private var complexities: [Look: KaraokeComplexity] = [:]

    func complexity(of preset: KaraokeAnimationPreset) -> KaraokeComplexity {
        let look = Look(fill: preset.fill, animation: preset.animation)
        if let known = complexities[look] { return known }
        let complexity = preset.complexity
        complexities[look] = complexity
        return complexity
    }

    /// The cards for the filter and the search.
    func shelves(of shelf: KaraokeAnimationShelf) -> [Shelf] {
        let all: [Shelf] = switch filter {
        case .all:
            // **None** is the plainest of the plain ones.
            KaraokePresetCategory.allCases.map { Shelf(title: $0.title, presets: ($0 == .cleanBroadcast ? [Self.none] : []) + shelf.open($0.presets)) }
                + [
                    Shelf(title: "Custom", presets: shelf.saved), Shelf(title: "More Combinations", presets: shelf.open(KaraokeAnimationPreset.combos)),
                    Shelf(title: "Single Effects", presets: shelf.singles),
                ]
        case .category(let category): [Shelf(title: category.title, presets: shelf.open(category.presets))]
        case .custom: [Shelf(title: "Custom", presets: shelf.saved)]
        }
        let words = search.split(whereSeparator: \.isWhitespace)
        return all.compactMap { shelf in
            let found = words.isEmpty ? shelf.presets : shelf.presets.filter { preset in
                let text = "\(preset.name) \(shelf.title) \(preset.summary) \(complexity(of: preset).title)"
                return words.allSatisfy { text.localizedStandardContains($0) }
            }
            return found.isEmpty ? nil : Shelf(title: shelf.title, presets: found)
        }
    }
}

extension KaraokeAnimationPreset {
    /// `Entrance: Soft Fade · Beat: Glow Surge, Scale Pulse`.
    var summary: String {
        let mode = KaraokeFillMode(tag: fill ?? .kf, effect: animation.fillEffect)
        return [
            ("Entrance", KaraokeLineEffect.allCases.filter { animation.entrances[$0] != nil }.map(\.title)),
            ("Exit", KaraokeLineEffect.allCases.filter { animation.exits[$0] != nil }.map(\.title)),
            ("Fill", animation.fillEffect == nil ? [] : [mode.title]),
            ("Beat", KaraokeBeatEffect.allCases.filter { animation.beats[$0] != nil }.map(\.title)),
            ("Particles", animation.particles.map { ["\($0.shape.title), \($0.path.title)"] } ?? []),
        ].filter { !$0.1.isEmpty }.map { "\($0.0): \($0.1.joined(separator: ", "))" }.joined(separator: " · ")
    }
}

// MARK: - Words

extension KaraokeFillMode {
    var title: String {
        switch self {
        case .instant: "Instant"
        case .smoothSweep: "Smooth Sweep"
        case .outlineLead: "Outline Lead"
        case .verticalGradient: "Vertical Gradient"
        case .dualLayerGlow: "Dual-Layer Glow"
        case .reverseFade: "Reverse Fade"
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
        case .heavy: "Heavy FX: more than \(Self.mediumLimit) events for a usual line. Slow players and TVs can drop frames"
        }
    }
}
