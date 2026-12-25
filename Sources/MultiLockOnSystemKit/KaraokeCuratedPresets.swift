import CoreGraphics
import Foundation

// MARK: - 19g The gallery

/// What a curated preset feels like. The gallery has a filter for each.
public enum KaraokePresetCategory: String, CaseIterable, Codable, Sendable {
    case cleanBroadcast, magicalGirl, shonenAction, neonCyber, romancePetals, retroPop, perspective3D, minimalist

    public var title: String {
        switch self {
        case .cleanBroadcast: "Clean Broadcast"
        case .magicalGirl: "Magical Girl"
        case .shonenAction: "Shonen Action"
        case .neonCyber: "Neon & Cyber"
        case .romancePetals: "Romance & Petals"
        case .retroPop: "Retro Pop"
        case .perspective3D: "3D Perspective"
        case .minimalist: "Minimalist"
        }
    }

    public var presets: [KaraokeAnimationPreset] { KaraokeAnimationPreset.gallery[self] ?? [] }

    /// Nil for a preset that is not one of the gallery.
    public init?(of name: String) {
        guard let category = Self.allCases.first(where: { $0.presets.contains { $0.name == name } }) else { return nil }
        self = category
    }
}

/// How much a player has to draw for a line.
public enum KaraokeComplexity: String, CaseIterable, Codable, Sendable {
    case light, medium, heavy

    /// A Medium preset has at most this many events on a usual line.
    public static let mediumLimit = 80

    public var title: String {
        switch self {
        case .light: "Light"
        case .medium: "Medium"
        case .heavy: "Heavy FX"
        }
    }

    public init(events: Int, hasParticles: Bool) { self = events <= 2 && !hasParticles ? .light : events <= Self.mediumLimit ? .medium : .heavy }
}

extension KaraokeAnimation {
    /// The events of a usual line: 12 syllables in 3 seconds, without a glow.
    public func usualEventCount(fill: KaraokeTagStyle) -> Int {
        let syllables = KaraokeTimedText.timeline((0..<12).map { _ in ("la", 20) }, leadCs: 30, totalCs: 300)
        let pieces = syllables.enumerated().map { place, syllable in
            KaraokeLineLayout.Piece(text: syllable.text, startCs: syllable.startCs, endCs: syllable.endCs, center: CGPoint(x: 630 + 60 * place, y: 1_000), length: 48)
        }
        let box = CGRect(x: 606, y: 974, width: 708, height: 52), layout = KaraokeLineLayout(pieces: pieces, box: box, rows: [box])
        let animator = KaraokeLineAnimator(animation: self, fill: fill, durationCs: 300, box: box, canvas: CGSize(width: 1_920, height: 1_080), fontSize: 52, seed: 1)
        let look = KaraokeLineAnimator.Look(colors: KaraokeLineAnimator.colors(sung: "", next: "", outline: "", glow: ""), outline: 2.5, shadow: 1, blur: 0, layer: 0)
        return animator.events(syllables, layout: layout, anchor: .init(point: CGPoint(x: 960, y: 1_026), isFixed: false), looks: [look]).reduce(0) { $0 + $1.count }
    }

    public func complexity(fill: KaraokeTagStyle) -> KaraokeComplexity {
        KaraokeComplexity(events: usualEventCount(fill: fill), hasParticles: particles != nil)
    }
}

extension KaraokeAnimationPreset {
    /// A preset without a fill of its own counts with a sweep.
    public var complexity: KaraokeComplexity { animation.complexity(fill: fill ?? .kf) }

    /// All 36, in the order of their categories.
    public static let curated: [KaraokeAnimationPreset] = KaraokePresetCategory.allCases.flatMap { gallery[$0] ?? [] }

    fileprivate static let gallery: [KaraokePresetCategory: [KaraokeAnimationPreset]] = {
        typealias Amount = KaraokeEffectAmount
        func amount(_ intensity: Double = 1, speed: Double = 1) -> Amount { Amount(intensity: intensity, speed: speed) }
        func preset(
            _ name: String, _ mode: KaraokeFillMode, in entrances: [KaraokeLineEffect: Amount] = [:], out exits: [KaraokeLineEffect: Amount] = [:],
            beats: [KaraokeBeatEffect: Amount] = [:], _ particles: KaraokeParticleLayer? = nil
        ) -> KaraokeAnimationPreset {
            KaraokeAnimationPreset(name: name, fill: mode.tag, animation: KaraokeAnimation(
                entrances: entrances, exits: exits, beats: beats, fillEffect: mode.effect, particles: particles
            ))
        }
        func shapes(
            _ shape: KaraokeParticleShape, _ path: KaraokeParticlePath, _ density: Double, scale: Double = 1, _ primary: String, _ accent: String
        ) -> KaraokeParticleLayer {
            KaraokeParticleLayer(shape: shape, path: path, density: density, scale: scale, primaryHex: primary, accentHex: accent)
        }
        let usual = Amount()
        return [
            .cleanBroadcast: [
                preset("Classic Smooth Sweep", .smoothSweep, in: [.fade: amount(speed: 0.8)], out: [.fade: amount(speed: 0.8)]),
                preset("Crisp Outline Lead", .outlineLead, in: [.fade: amount(speed: 2)], out: [.fade: amount(speed: 2)]),
                preset("Soft Broadcast Fade", .smoothSweep, in: [.fade: amount(speed: 0.6), .blur: amount(0.5)], out: [.fade: amount(speed: 0.6), .blur: amount(0.5)]),
                preset("Dual-Tone Minimal", .instant, in: [.fade: amount(speed: 3)], out: [.fade: amount(speed: 3)]),
            ],
            .magicalGirl: [
                preset("Starlight Trail", .smoothSweep, in: [.fade: usual], out: [.fade: usual], beats: [.glow: amount(0.5), .flash: amount(0.6)],
                       shapes(.sparkle, .syllableTrail, 0.6, "#FFE9A8", "#FFFFFF")),
                preset("Prism Sparkle Burst", .instant, in: [.fade: usual, .scale: usual], out: [.fade: usual], beats: [.pop: amount(0.8), .flash: amount(0.6)],
                       shapes(.star, .radialBurst, 0.75, "#FF9CEB", "#9CE8FF")),
                preset("Dreamy Heart Float", .smoothSweep, in: [.fade: amount(speed: 0.6), .tracking: amount(0.5)], out: [.fade: amount(speed: 0.6)],
                       beats: [.breathe: amount(0.5)], shapes(.heart, .risingFloat, 0.5, "#FF8FB8", "#FFD1E3")),
                preset("Ribbon Twinkle", .smoothSweep, in: [.fade: usual, .slide: amount(0.6)], out: [.fade: usual], beats: [.tilt: amount(0.5)],
                       shapes(.sparkle, .sineRibbon, 1, scale: 0.8, "#FFF4C2", "#FFB3E6")),
                preset("Crystal Halo", .dualLayerGlow, in: [.fade: usual, .blur: usual], out: [.fade: usual, .blur: amount(0.5)], beats: [:],
                       shapes(.diamond, .twinkleHalo, 0.6, scale: 0.8, "#BFEFFF", "#FFFFFF")),
            ],
            .shonenAction: [
                preset("Impact Pop & Shake", .instant, in: [.scale: amount(1.5, speed: 1.5), .fade: amount(speed: 2)], out: [.fade: amount(speed: 2)],
                       beats: [.pop: amount(1.3, speed: 1.5), .shakeJitter: usual]),
                preset("Ember Surge", .smoothSweep, in: [.fade: usual], out: [.fade: usual, .blur: amount(0.5)], beats: [.glow: amount(1.25), .flash: amount(0.5)],
                       shapes(.ember, .risingFloat, 0.8, scale: 0.8, "#FF8A3C", "#FFD75E")),
                preset("Lightning Strike", .instant, in: [.diagonalWipe: amount(speed: 2)], out: [.fade: amount(speed: 2)],
                       beats: [.flash: amount(1.5, speed: 1.5), .shakeJitter: amount(0.75)], shapes(.lightning, .radialBurst, 0.5, scale: 1.1, "#FFF36B", "#7FD4FF")),
                preset("Kinetic Drop Bounce", .instant, in: [.dropBounce: usual, .fade: amount(speed: 2)], out: [.fade: amount(speed: 2)],
                       beats: [.hop: usual, .elasticSquashStretch: amount(0.75)]),
                preset("Afterimage Dash", .instant, in: [.slide: amount(1.5, speed: 1.5), .fade: amount(speed: 2)], out: [.slide: amount(1.5, speed: 1.5), .fade: amount(speed: 2)],
                       beats: [.ghostAfterimage: usual, .pop: amount(0.5)]),
            ],
            .neonCyber: [
                preset("Cyber Glow Sweep", .dualLayerGlow, in: [.wipe: usual], out: [.wipe: usual], beats: [.glow: amount(0.75), .flash: amount(0.6)]),
                preset("Neon Diamond Orbit", .smoothSweep, in: [.fade: usual], out: [.fade: usual], beats: [.glow: amount(0.75), .flash: amount(0.6)],
                       shapes(.diamond, .orbitingAura, 0.7, scale: 0.7, "#3CF2FF", "#FF4FD8")),
                preset("Glitch Jitter", .instant, in: [.typewriterReveal: amount(speed: 2)], out: [.typewriterReveal: amount(speed: 3)],
                       beats: [.shakeJitter: amount(1.25, speed: 1.5), .flash: amount(0.75, speed: 1.5)]),
                preset("Hologram 3D Flip", .smoothSweep, in: [.flip3D: usual, .fade: usual], out: [.flip3D: usual, .fade: usual],
                       beats: [.glow: amount(0.75), .flash: amount(0.6), .dimUnsung: amount(0.75)]),
                preset("Synthwave Gradient", .verticalGradient, in: [.slide: amount(0.75), .fade: usual], out: [.fade: usual], beats: [.glow: amount(0.5), .flash: amount(0.4)]),
            ],
            .romancePetals: [
                preset("Falling Sakura", .smoothSweep, in: [.fade: amount(speed: 0.7)], out: [.fade: amount(speed: 0.7)], beats: [.breathe: amount(0.4)],
                       shapes(.sakuraPetal, .fallingDrift, 0.7, "#FFB7D5", "#FFE3EF")),
                preset("Gentle Bokeh Drift", .smoothSweep, in: [.fade: amount(speed: 0.6), .blur: amount(0.75)], out: [.fade: amount(speed: 0.6)], beats: [:],
                       shapes(.bokeh, .risingFloat, 0.4, scale: 1.6, "#FFE0A8", "#FFC2D9")),
                preset("Soft Feather Float", .smoothSweep, in: [.fade: amount(speed: 0.6)], out: [.fade: amount(speed: 0.6)], beats: [.tilt: amount(0.5)],
                       shapes(.feather, .fallingDrift, 0.5, scale: 1.1, "#FFFFFF", "#DCE9FF")),
                preset("Warm Heartbeat", .instant, in: [.fade: usual], out: [.fade: usual], beats: [.pop: amount(0.75, speed: 1.5), .elasticSquashStretch: amount(0.4)],
                       shapes(.heart, .radialBurst, 0.25, scale: 0.8, "#FF6B81", "#FFB3C1")),
                preset("Sunset Vertical Gradient", .verticalGradient, in: [.fade: amount(speed: 0.7), .tracking: amount(0.5)], out: [.fade: amount(speed: 0.7)]),
            ],
            .retroPop: [
                preset("Elastic Arcade Hop", .instant, in: [.scale: usual, .fade: usual], out: [.fade: usual], beats: [.elasticSquashStretch: usual, .hop: amount(0.8)]),
                preset("Confetti Party", .instant, in: [.dropBounce: amount(0.8), .fade: usual], out: [.fade: usual], beats: [.hop: amount(0.6)],
                       shapes(.confetti, .fallingDrift, 1, "#FFD23F", "#3BCEAC")),
                preset("Bubble Pop", .instant, in: [.scale: usual, .fade: usual], out: [.fade: usual], beats: [.pop: usual],
                       shapes(.bubble, .risingFloat, 0.6, scale: 1.1, "#9CE8FF", "#FFC2F0")),
                preset("Rainbow Wave", .instant, in: [.splitCharStagger: usual], out: [.fade: usual], beats: [.rainbowHueCycle: usual, .hop: amount(0.6)]),
            ],
            .perspective3D: [
                preset("3D Card Flip", .instant, in: [.flip3D: usual, .fade: amount(speed: 1.5)], out: [.flip3D: usual, .fade: amount(speed: 1.5)], beats: [.flash: amount(0.5)]),
                preset("Spinning Lyric", .instant, in: [.fade: usual], out: [.fade: usual], beats: [.spin3D: usual]),
                preset("Perspective Curtain", .smoothSweep, in: [.flip3D: amount(speed: 0.8), .wipe: usual], out: [.fade: usual]),
                preset("Diagonal Stage Reveal", .smoothSweep, in: [.diagonalWipe: usual], out: [.diagonalWipe: usual]),
            ],
            .minimalist: [
                preset("Typewriter Focus", .instant, in: [.typewriterReveal: usual], out: [.fade: usual], beats: [.dimUnsung: amount(0.6)]),
                preset("Split-Half Converge", .smoothSweep, in: [.splitHalfConverge: usual, .fade: usual], out: [.splitHalfConverge: usual, .fade: usual]),
                preset("Tracking Breathe", .smoothSweep, in: [.tracking: usual, .fade: usual], out: [.tracking: usual, .fade: usual], beats: [.breathe: amount(0.75)]),
                preset("Quiet Reverse Fade", .reverseFade, in: [.fade: amount(speed: 0.8)], out: [.fade: amount(speed: 0.8)]),
            ],
        ]
    }()
}

// MARK: - Colors

/// Colors for a line and its shapes under a name, all `#RRGGBB`.
public struct KaraokeColorPalette: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var sungHex: String
    public var nextHex: String
    public var outlineHex: String
    /// The shapes, and a glow if the line has one in the second color.
    public var particleHex: String
    public var accentHex: String

    public var id: String { name }

    public init(name: String, sung: String, next: String, outline: String, particle: String, accent: String) {
        (self.name, sungHex, nextHex, outlineHex, particleHex, accentHex) = (name, sung, next, outline, particle, accent)
    }

    /// What a line looks like now. Shapes that follow the colors of the line have those.
    public init(name: String = "", of style: KaraokeStyle, particles: KaraokeParticleLayer?) {
        let glow = style.hasGlow ? style.glowHex : style.primaryHex
        self.init(
            name: name, sung: style.primaryHex, next: style.secondaryHex, outline: style.outlineHex,
            particle: particles.flatMap { $0.primaryHex.isEmpty ? nil : $0.primaryHex } ?? style.primaryHex,
            accent: particles.flatMap { $0.accentHex.isEmpty ? nil : $0.accentHex } ?? glow
        )
    }

    /// Gives a line these colors. A line without a glow or without shapes gets none.
    public func color(_ style: KaraokeStyle) -> KaraokeStyle {
        var copy = style
        (copy.primaryHex, copy.secondaryHex, copy.outlineHex) = (sungHex, nextHex, outlineHex)
        if copy.hasGlow { copy.glowHex = accentHex }
        copy.animation = color(copy.animation)
        return copy
    }

    public func color(_ animation: KaraokeAnimation) -> KaraokeAnimation {
        var copy = animation
        copy.particles?.primaryHex = particleHex
        copy.particles?.accentHex = accentHex
        return copy
    }

    /// The same for the Karaoke page, except for its animation.
    public func color(_ config: inout KaraokeRenderConfig) {
        (config.highlightColorHex, config.baseColorHex, config.outlineColorHex) = (sungHex, nextHex, outlineHex)
        if config.hasGlow { config.glowColorHex = accentHex }
    }

    /// Whether the colors are the same, whatever their name is.
    public func looks(like other: Self) -> Bool {
        func colors(_ palette: Self) -> [String] {
            [palette.sungHex, palette.nextHex, palette.outlineHex, palette.particleHex, palette.accentHex].map { $0.uppercased() }
        }
        return colors(self) == colors(other)
    }

    public static let builtIn: [KaraokeColorPalette] = [
        .init(name: "Clear Sky", sung: "#5EC8FF", next: "#FFFFFF", outline: "#141414", particle: "#BFE9FF", accent: "#FFFFFF"),
        .init(name: "Sakura", sung: "#FF9EC7", next: "#FFF3F8", outline: "#5A2A45", particle: "#FFB7D5", accent: "#FFE3EF"),
        .init(name: "Neon City", sung: "#3CF2FF", next: "#E6D9FF", outline: "#1B1035", particle: "#3CF2FF", accent: "#FF4FD8"),
        .init(name: "Gold Stage", sung: "#FFD75E", next: "#FFFFFF", outline: "#3A2500", particle: "#FFE9A8", accent: "#FF9A2E"),
        .init(name: "Ember", sung: "#FF8A3C", next: "#FFE9D6", outline: "#3A0F00", particle: "#FF8A3C", accent: "#FFD75E"),
        .init(name: "Mint", sung: "#5FE3B0", next: "#F2FFFA", outline: "#0E3328", particle: "#A8F5D6", accent: "#FFFFFF"),
        .init(name: "Violet Dream", sung: "#B79CFF", next: "#F4EFFF", outline: "#2A1B52", particle: "#D9C8FF", accent: "#9CE8FF"),
        .init(name: "Monochrome", sung: "#FFFFFF", next: "#9AA0A8", outline: "#101214", particle: "#FFFFFF", accent: "#C8CDD3"),
    ]
}
