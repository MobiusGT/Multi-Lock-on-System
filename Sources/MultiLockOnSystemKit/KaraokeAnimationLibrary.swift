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

/// Any mix of effects for a line of karaoke. How its syllables fill with color is the `KaraokeTagStyle` of the line.
public struct KaraokeAnimation: Codable, Equatable, Hashable, Sendable {
    public static let none = KaraokeAnimation()

    public var entrances: [KaraokeLineEffect: KaraokeEffectAmount]
    public var exits: [KaraokeLineEffect: KaraokeEffectAmount]
    public var beats: [KaraokeBeatEffect: KaraokeEffectAmount]

    public init(
        entrances: [KaraokeLineEffect: KaraokeEffectAmount] = [:], exits: [KaraokeLineEffect: KaraokeEffectAmount] = [:],
        beats: [KaraokeBeatEffect: KaraokeEffectAmount] = [:]
    ) {
        (self.entrances, self.exits, self.beats) = (entrances, exits, beats)
    }

    public var isEmpty: Bool { entrances.isEmpty && exits.isEmpty && beats.isEmpty }
    /// A beat belongs to one syllable, so each syllable needs events of its own. Effects of the whole line fit into one event.
    public var splitsSyllables: Bool { !beats.isEmpty }
    public var effectCount: Int { Set(entrances.keys).union(exits.keys).count + beats.count }

    // MARK: Storage

    private enum CodingKeys: String, CodingKey { case entrances, exits, beats }

    /// Effects that this version does not know are left out, and the others stay.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<Effect: RawRepresentable & Hashable>(_ key: CodingKeys) -> [Effect: KaraokeEffectAmount] where Effect.RawValue == String {
            let stored = (try? c.decodeIfPresent([String: KaraokeEffectAmount].self, forKey: key)) ?? [:]
            return Dictionary(uniqueKeysWithValues: stored.compactMap { name, amount in Effect(rawValue: name).map { ($0, amount) } })
        }
        self.init(entrances: read(.entrances), exits: read(.exits), beats: read(.beats))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func names<Effect: RawRepresentable & Hashable>(_ effects: [Effect: KaraokeEffectAmount]) -> [String: KaraokeEffectAmount]? where Effect.RawValue == String {
            effects.isEmpty ? nil : Dictionary(uniqueKeysWithValues: effects.map { ($0.key.rawValue, $0.value) })
        }
        try c.encodeIfPresent(names(entrances), forKey: .entrances)
        try c.encodeIfPresent(names(exits), forKey: .exits)
        try c.encodeIfPresent(names(beats), forKey: .beats)
    }
}

// MARK: - The library

/// A combination of effects under a name: one of the app, or one that someone saved.
public struct KaraokeAnimationPreset: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var name: String
    /// Nil leaves the fill of a line as it is.
    public var fill: KaraokeTagStyle?
    public var animation: KaraokeAnimation

    public var id: String { name }

    public init(name: String, fill: KaraokeTagStyle? = nil, animation: KaraokeAnimation) {
        (self.name, self.fill, self.animation) = (name, fill, animation)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try c.decode(String.self, forKey: .name), fill: try? c.decodeIfPresent(KaraokeTagStyle.self, forKey: .fill),
            animation: (try? c.decodeIfPresent(KaraokeAnimation.self, forKey: .animation)) ?? .none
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

    public static let builtIn = combos + singles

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
