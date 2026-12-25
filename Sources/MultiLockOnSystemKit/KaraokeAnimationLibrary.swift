import Foundation

// MARK: - 19d-2 What karaoke can do

/// How a whole line comes in or goes out. All of them can be combined.
public enum KaraokeLineEffect: String, CaseIterable, Codable, Sendable {
    /// `\fad`.
    case fade
    /// `\blur`, as when a lens finds its focus.
    case blur
    /// `\fsp`: the letters start close together and spread out.
    case tracking
    /// `\fscx` and `\fscy`.
    case scale
    /// `\move`, along the direction of reading.
    case slide
    /// `\clip`, like a curtain.
    case wipe
    // 19g
    /// `\alpha` and `\move`: one letter after the other.
    case splitCharStagger
    /// `\frx`: the line unfolds toward you.
    case flip3D
    /// `\move`, `\fscx` and `\fscy`: the line falls into place and gives a little.
    case dropBounce
    /// `\clip` in steps, from letter to letter.
    case typewriterReveal
    /// `\clip` in strips, so the edge of the curtain leans.
    case diagonalWipe
    /// `\move`: both halves of the line meet in the middle.
    case splitHalfConverge

    /// 19g: whether a stronger or weaker one looks different. The others are there or not.
    public var hasIntensity: Bool {
        switch self {
        case .fade, .wipe, .flip3D, .typewriterReveal, .diagonalWipe: false
        case .blur, .tracking, .scale, .slide, .splitCharStagger, .dropBounce, .splitHalfConverge: true
        }
    }

    /// 19g: letters and halves have places of their own, so the line cannot stay in one event.
    var splitsLine: Bool { self == .splitCharStagger || self == .splitHalfConverge }
}

/// What a syllable does while it is sung. All of them can be combined.
public enum KaraokeBeatEffect: String, CaseIterable, Codable, Sendable {
    /// `\fscx` and `\fscy`.
    case pop
    /// `\blur` and `\bord`.
    case glow
    /// `\1c` and `\3c`.
    case flash
    /// `\fsp`.
    case breathe
    /// `\frz`.
    case tilt
    /// `\alpha`: syllables that come next are faint.
    case dimUnsung
    /// `\alpha`: syllables that were sung become faint.
    case fadeSung
    /// `\move`.
    case hop
    // 19g
    /// `\fscx` against `\fscy`: wide and low, then narrow and tall.
    case elasticSquashStretch
    /// `\move` in many small steps. A sweep must not be cut, so it shakes with `\frz` instead.
    case shakeJitter
    /// `\fry` once around, and `\frx` when it is strong.
    case spin3D
    /// A second, blurred syllable below that grows and goes away.
    case ghostAfterimage
    /// `\1c` through the colors of the rainbow.
    case rainbowHueCycle
}

/// 19g: how a syllable takes on its color, beyond what `\k`, `\kf` and `\ko` can do.
public enum KaraokeFillEffect: String, CaseIterable, Codable, Sendable {
    /// Bands with a `\clip` each, from the color of sung syllables to the one of those that come next.
    case verticalGradient
    /// A soft glow of its own below each syllable while it is sung.
    case dualLayerGlow
    /// A syllable lights up at once and fades back while it is sung.
    case reverseFade
}

/// 19g: every fill to choose from: a karaoke tag, and an effect on top of it.
public enum KaraokeFillMode: String, CaseIterable, Codable, Sendable {
    case instant, smoothSweep, outlineLead, verticalGradient, dualLayerGlow, reverseFade

    public init(tag: KaraokeTagStyle, effect: KaraokeFillEffect?) {
        self = switch effect {
        case .verticalGradient: .verticalGradient
        case .dualLayerGlow: .dualLayerGlow
        case .reverseFade: .reverseFade
        case nil: switch tag {
            case .k: .instant
            case .kf: .smoothSweep
            case .ko: .outlineLead
            }
        }
    }

    public var tag: KaraokeTagStyle {
        switch self {
        case .instant, .reverseFade: .k
        case .smoothSweep, .verticalGradient, .dualLayerGlow: .kf
        case .outlineLead: .ko
        }
    }

    public var effect: KaraokeFillEffect? {
        switch self {
        case .instant, .smoothSweep, .outlineLead: nil
        case .verticalGradient: .verticalGradient
        case .dualLayerGlow: .dualLayerGlow
        case .reverseFade: .reverseFade
        }
    }
}

/// How strong and how fast an effect is, as factors of its usual amount.
public struct KaraokeEffectAmount: Codable, Equatable, Hashable, Sendable {
    public static let intensityRange = 0.25...2.0
    public static let speedRange = 0.5...3.0

    public var intensity: Double
    public var speed: Double

    public init(intensity: Double = 1, speed: Double = 1) { (self.intensity, self.speed) = (intensity, speed) }

    /// Also for values from a file that someone edited.
    var safe: Self {
        func clamped(_ value: Double, _ range: ClosedRange<Double>) -> Double { value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : 1 }
        return Self(intensity: clamped(intensity, Self.intensityRange), speed: clamped(speed, Self.speedRange))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            intensity: (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? 1, speed: (try? c.decodeIfPresent(Double.self, forKey: .speed)) ?? 1
        )
        self = safe
    }
}

/// Any mix of effects for a line of karaoke. How its syllables fill with color is the `KaraokeTagStyle` of the line, and `fillEffect`
/// on top of it.
public struct KaraokeAnimation: Codable, Equatable, Hashable, Sendable {
    public static let none = KaraokeAnimation()

    public var entrances: [KaraokeLineEffect: KaraokeEffectAmount]
    public var exits: [KaraokeLineEffect: KaraokeEffectAmount]
    public var beats: [KaraokeBeatEffect: KaraokeEffectAmount]
    /// 19g: nil for a fill that the karaoke tag does alone.
    public var fillEffect: KaraokeFillEffect?
    /// 19g: nil without any.
    public var particles: KaraokeParticleLayer?

    public init(
        entrances: [KaraokeLineEffect: KaraokeEffectAmount] = [:], exits: [KaraokeLineEffect: KaraokeEffectAmount] = [:],
        beats: [KaraokeBeatEffect: KaraokeEffectAmount] = [:], fillEffect: KaraokeFillEffect? = nil, particles: KaraokeParticleLayer? = nil
    ) {
        (self.entrances, self.exits, self.beats, self.fillEffect, self.particles) = (entrances, exits, beats, fillEffect, particles)
    }

    public var isEmpty: Bool { entrances.isEmpty && exits.isEmpty && beats.isEmpty && fillEffect == nil && particles == nil }
    /// A beat belongs to one syllable, so each syllable needs events of its own. Effects of the whole line fit into one event, and
    /// what is drawn around it is an event of its own.
    public var splitsSyllables: Bool { !beats.isEmpty || fillEffect == .reverseFade || entrances.keys.contains(where: \.splitsLine) || exits.keys.contains(where: \.splitsLine) }
    public var effectCount: Int { Set(entrances.keys).union(exits.keys).count + beats.count + (fillEffect == nil ? 0 : 1) + (particles == nil ? 0 : 1) }

    /// Whether the places of single letters count.
    var needsLetters: Bool { [.splitCharStagger, .typewriterReveal].contains { entrances[$0] != nil || exits[$0] != nil } }

    /// 19g: for a text that nobody sings, such as a translation. It comes in and goes out with the others, and nothing else.
    var unsung: Self {
        func whole(_ effects: [KaraokeLineEffect: KaraokeEffectAmount]) -> [KaraokeLineEffect: KaraokeEffectAmount] {
            guard let split = effects.first(where: { $0.key.splitsLine }) else { return effects }
            return effects.filter { !$0.key.splitsLine }.merging([.fade: KaraokeEffectAmount(speed: split.value.speed)]) { own, _ in own }
        }
        return Self(entrances: whole(entrances), exits: whole(exits))
    }

    // MARK: Storage

    private enum CodingKeys: String, CodingKey { case entrances, exits, beats, fillEffect, particles }

    /// Effects that this version does not know are left out, and the others stay.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<Effect: RawRepresentable & Hashable>(_ key: CodingKeys) -> [Effect: KaraokeEffectAmount] where Effect.RawValue == String {
            let stored = (try? c.decodeIfPresent([String: KaraokeEffectAmount].self, forKey: key)) ?? [:]
            return Dictionary(uniqueKeysWithValues: stored.compactMap { name, amount in Effect(rawValue: name).map { ($0, amount) } })
        }
        self.init(
            entrances: read(.entrances), exits: read(.exits), beats: read(.beats),
            fillEffect: (try? c.decodeIfPresent(String.self, forKey: .fillEffect)).flatMap { KaraokeFillEffect(rawValue: $0) },
            particles: try? c.decodeIfPresent(KaraokeParticleLayer.self, forKey: .particles)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func names<Effect: RawRepresentable & Hashable>(_ effects: [Effect: KaraokeEffectAmount]) -> [String: KaraokeEffectAmount]? where Effect.RawValue == String {
            effects.isEmpty ? nil : Dictionary(uniqueKeysWithValues: effects.map { ($0.key.rawValue, $0.value) })
        }
        try c.encodeIfPresent(names(entrances), forKey: .entrances)
        try c.encodeIfPresent(names(exits), forKey: .exits)
        try c.encodeIfPresent(names(beats), forKey: .beats)
        try c.encodeIfPresent(fillEffect, forKey: .fillEffect)
        try c.encodeIfPresent(particles, forKey: .particles)
    }
}

// MARK: - The library

/// A combination of effects under a name: one of the app, or one that someone saved.
public struct KaraokeAnimationPreset: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var name: String
    /// Nil leaves the fill of a line as it is.
    public var fill: KaraokeTagStyle?
    public var animation: KaraokeAnimation
    /// 19g: nil leaves the colors of a line as they are. Only a saved preset has some.
    public var palette: KaraokeColorPalette?

    public var id: String { name }

    public init(name: String, fill: KaraokeTagStyle? = nil, animation: KaraokeAnimation, palette: KaraokeColorPalette? = nil) {
        (self.name, self.fill, self.animation, self.palette) = (name, fill, animation, palette)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try c.decode(String.self, forKey: .name), fill: try? c.decodeIfPresent(KaraokeTagStyle.self, forKey: .fill),
            animation: (try? c.decodeIfPresent(KaraokeAnimation.self, forKey: .animation)) ?? .none,
            palette: try? c.decodeIfPresent(KaraokeColorPalette.self, forKey: .palette)
        )
    }

    /// Whether a line looks as this preset leaves it.
    public func matches(fill: KaraokeTagStyle, animation: KaraokeAnimation) -> Bool {
        self.animation == animation && (self.fill ?? fill) == fill
    }

    // MARK: The ones of the app

    /// One effect each.
    public static let singles: [KaraokeAnimationPreset] = [
        .line("Soft Fade", .fade), .line("Focus Pull", .blur), .line("Tracking Expand", .tracking), .line("Scale Pop-In", .scale),
        .line("Slide In and Out", .slide), .line("Curtain Wipe", .wipe), .beat("Scale Pulse", .pop), .beat("Glow Surge", .glow),
        .beat("Color Flash", .flash), .beat("Letter Breathe", .breathe), .beat("Gentle Tilt", .tilt), .beat("Dim Unsung", .dimUnsung),
        .beat("Fade Sung", .fadeSung), .beat("Syllable Hop", .hop),
        // 19g
        .line("Letter Stagger", .splitCharStagger), .line("Flip Open", .flip3D), .line("Drop & Settle", .dropBounce),
        .line("Typewriter", .typewriterReveal), .line("Diagonal Wipe", .diagonalWipe), .line("Meet in the Middle", .splitHalfConverge),
        .beat("Elastic Squash", .elasticSquashStretch), .beat("Shake", .shakeJitter), .beat("3D Spin", .spin3D),
        .beat("Afterimage", .ghostAfterimage), .beat("Rainbow", .rainbowHueCycle),
    ]

    /// Several effects that go well together.
    public static let combos: [KaraokeAnimationPreset] = {
        let usual = KaraokeEffectAmount()
        return [
            KaraokeAnimationPreset(name: "Classic Sweep", fill: .kf, animation: KaraokeAnimation(entrances: [.fade: usual], exits: [.fade: usual])),
            KaraokeAnimationPreset(name: "Neon Glow Pulse", fill: .kf, animation: KaraokeAnimation(
                entrances: [.fade: usual, .blur: usual], exits: [.fade: usual],
                beats: [.glow: KaraokeEffectAmount(intensity: 1.25), .pop: KaraokeEffectAmount(intensity: 0.5)]
            )),
            KaraokeAnimationPreset(name: "Pop & Hop", fill: .k, animation: KaraokeAnimation(
                entrances: [.fade: usual, .scale: usual], exits: [.fade: usual], beats: [.pop: usual, .hop: usual]
            )),
            KaraokeAnimationPreset(name: "Slide & Curtain Wipe", fill: .kf, animation: KaraokeAnimation(
                entrances: [.slide: usual, .wipe: usual], exits: [.slide: usual, .wipe: usual]
            )),
            KaraokeAnimationPreset(name: "Shonen Flash", fill: .k, animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 1.5, speed: 1.5), .fade: KaraokeEffectAmount(speed: 2)],
                exits: [.fade: KaraokeEffectAmount(speed: 2)],
                beats: [.flash: usual, .pop: KaraokeEffectAmount(intensity: 1.5, speed: 1.5), .glow: usual]
            )),
            KaraokeAnimationPreset(name: "Soft Whisper", fill: .kf, animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(speed: 0.5), .tracking: usual], exits: [.fade: KaraokeEffectAmount(speed: 0.5), .blur: usual],
                beats: [.dimUnsung: usual, .breathe: KaraokeEffectAmount(intensity: 0.5)]
            )),
        ]
    }()

    /// 19g: the gallery first. The ones of `19d-2` stay, because lines and settings name them.
    public static let builtIn = curated + combos + singles

    /// The combos to choose from. A saved one with the name of another replaces it.
    public static func choices(saved: [KaraokeAnimationPreset]) -> [KaraokeAnimationPreset] {
        let names = Set(saved.map(\.name))
        return builtIn.filter { !names.contains($0.name) } + saved
    }

    /// `Pop & Hop Copy`, then `Pop & Hop Copy 2`.
    public static func copyName(of name: String, taken: Set<String>) -> String {
        var copy = "\(name) Copy", number = 2
        while taken.contains(copy) { (copy, number) = ("\(name) Copy \(number)", number + 1) }
        return copy
    }

    private static func line(_ name: String, _ effect: KaraokeLineEffect) -> Self {
        Self(name: name, animation: KaraokeAnimation(entrances: [effect: KaraokeEffectAmount()], exits: [effect: KaraokeEffectAmount()]))
    }

    private static func beat(_ name: String, _ effect: KaraokeBeatEffect) -> Self {
        Self(name: name, animation: KaraokeAnimation(beats: [effect: KaraokeEffectAmount()]))
    }
}
