import CoreGraphics
import Foundation

// MARK: - 19x 16 Thematic Karaoke / Impact FX (Music, Matsuri, Space/Weather, Gaming)

private typealias Art = KaraokeIconArt

/// Four thematic groups for the 16 `19x` karaoke / impact FX.
public enum KaraokeThematicFXCategory: String, CaseIterable, Codable, Sendable {
    case music
    case matsuri
    case spaceWeather
    case gaming

    public var title: String {
        switch self {
        case .music: "Music & Instruments FX"
        case .matsuri: "Festival & Matsuri FX"
        case .spaceWeather: "Space, Sky & Weather FX"
        case .gaming: "Gaming & Tabletop FX"
        }
    }

    public var kinds: [KaraokeThematicFXKind] {
        KaraokeThematicFXKind.activeCases.filter { $0.category == self }
    }
}

/// 16 deterministic, libass-safe thematic karaoke / impact FX across 4 groups, wired into `KaraokeEffectVariationEngine`.
/// Unknown future raw values decode cleanly as `.none` and draw nothing.
public enum KaraokeThematicFXKind: String, CaseIterable, Codable, Sendable {
    case none
    // Music & Instruments (4)
    case vinylGrooveSpin
    case pianoKeyPress
    case taikoShockRipple
    case acousticStringPluckVibration
    // Japanese Festival / Matsuri (4)
    case multiRingHanabiFireworkBurst
    case lanternWarmSway
    case furinChimeRipple
    case goldfishSwimWake
    // Space, Sky & Weather (4)
    case meteorShowerDiagonalStreak
    case rainOnWindowStreaks
    case auroraCurtainShimmer
    case orbitalMoonPhaseCycle
    // Gaming, Arcade & Tabletop (4)
    case rpgCriticalHitComboPop
    case goldenLevelUpLightPillar
    case eightBitCoinCollectBounce
    case pixelDitherDissolve

    /// All 16 active thematic FX kinds (excludes `.none`).
    public static let activeCases: [Self] = allCases.filter(\.isActive)

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .none
    }

    public var isActive: Bool { self != .none }

    public var category: KaraokeThematicFXCategory? {
        switch self {
        case .none: nil
        case .vinylGrooveSpin, .pianoKeyPress, .taikoShockRipple, .acousticStringPluckVibration:
            .music
        case .multiRingHanabiFireworkBurst, .lanternWarmSway, .furinChimeRipple, .goldfishSwimWake:
            .matsuri
        case .meteorShowerDiagonalStreak, .rainOnWindowStreaks, .auroraCurtainShimmer, .orbitalMoonPhaseCycle:
            .spaceWeather
        case .rpgCriticalHitComboPop, .goldenLevelUpLightPillar, .eightBitCoinCollectBounce, .pixelDitherDissolve:
            .gaming
        }
    }

    public var title: String {
        switch self {
        case .none: "None"
        case .vinylGrooveSpin: "Vinyl Groove Spin"
        case .pianoKeyPress: "Piano Key Press"
        case .taikoShockRipple: "Taiko Shock-Ripple"
        case .acousticStringPluckVibration: "Acoustic String Pluck Vibration"
        case .multiRingHanabiFireworkBurst: "Multi-Ring Hanabi Firework Burst"
        case .lanternWarmSway: "Lantern Warm Sway"
        case .furinChimeRipple: "Furin Chime Ripple"
        case .goldfishSwimWake: "Goldfish Swim Wake"
        case .meteorShowerDiagonalStreak: "Meteor Shower Diagonal Streak"
        case .rainOnWindowStreaks: "Rain-on-Window Streaks"
        case .auroraCurtainShimmer: "Aurora Curtain Shimmer"
        case .orbitalMoonPhaseCycle: "Orbital Moon-Phase Cycle"
        case .rpgCriticalHitComboPop: "RPG Critical-Hit / Combo Pop"
        case .goldenLevelUpLightPillar: "Golden Level-Up Light Pillar"
        case .eightBitCoinCollectBounce: "8-Bit Coin Collect Bounce"
        case .pixelDitherDissolve: "Pixel Dither Dissolve"
        }
    }

    public var help: String {
        switch self {
        case .none: "No thematic pack effect"
        case .vinylGrooveSpin: "Spinning vinyl record grooves and stylus glints revolving behind each sung syllable"
        case .pianoKeyPress: "Syllables depress cleanly like struck ivory piano keys with beveled key-press blocks"
        case .taikoShockRipple: "Concentric taiko drumhead shock-ripples and wooden bachi impact flashes on every beat"
        case .acousticStringPluckVibration: "Plucked guitar string vibration waves and shimmering harmonic notes ringing out"
        case .multiRingHanabiFireworkBurst: "Layered chrysanthemum hanabi spark rings blooming across sung and climax syllables"
        case .lanternWarmSway: "Warm amber chochin lantern glow and gentle pendulum sway rocking each sung syllable"
        case .furinChimeRipple: "Delicate glass wind-chime sound ripples and fluttering paper strips on a summer breeze"
        case .goldfishSwimWake: "Graceful festival kingyo goldfish silhouettes darting over expanding pond wake rings"
        case .meteorShowerDiagonalStreak: "Diagonal shooting meteors and glowing starlight streaks slashing across each beat"
        case .rainOnWindowStreaks: "Slanted silver-blue raindrops streaking across the syllable window with crisp beads"
        case .auroraCurtainShimmer: "Translucent emerald and violet polar aurora curtains shimmering softly behind the lyrics"
        case .orbitalMoonPhaseCycle: "Waxing to full lunar phases orbiting across syllables with twinkling celestial glints"
        case .rpgCriticalHitComboPop: "Explosive critical-hit starburst pops and crisp combo impact slashes on each beat"
        case .goldenLevelUpLightPillar: "Radiant golden light pillars surging upward from glowing blessing rings behind the beat"
        case .eightBitCoinCollectBounce: "Crisp arcade gold coins hopping upward above each sung syllable with pixel sparkles"
        case .pixelDitherDissolve: "Retro pixel dither checker blocks scattering cleanly off each sung syllable"
        }
    }

    /// Default signature primary and accent hex colors (`#RRGGBB`) for this effect.
    public var defaultHexes: (primary: String, accent: String) {
        switch self {
        case .none: ("#FFFFFF", "#FFD75E")
        case .vinylGrooveSpin: ("#4A5E82", "#FF5266")
        case .pianoKeyPress: ("#FFFBF0", "#2A2E3D")
        case .taikoShockRipple: ("#E83A3A", "#FFD154")
        case .acousticStringPluckVibration: ("#FFD15C", "#78E8FF")
        case .multiRingHanabiFireworkBurst: ("#FF5488", "#FFD84D")
        case .lanternWarmSway: ("#FF9E3D", "#FF4B3A")
        case .furinChimeRipple: ("#7EE8FF", "#FF6B7D")
        case .goldfishSwimWake: ("#FF5232", "#7CE4FF")
        case .meteorShowerDiagonalStreak: ("#7CF0FF", "#FFE169")
        case .rainOnWindowStreaks: ("#8AD4FF", "#E2F4FF")
        case .auroraCurtainShimmer: ("#42F5B3", "#9E6BFF")
        case .orbitalMoonPhaseCycle: ("#FFE27A", "#B4D4FF")
        case .rpgCriticalHitComboPop: ("#FFD238", "#FF3B54")
        case .goldenLevelUpLightPillar: ("#FFD84A", "#FFF8CC")
        case .eightBitCoinCollectBounce: ("#FFD43B", "#FFF5B8")
        case .pixelDitherDissolve: ("#62F2FF", "#FF66C4")
        }
    }

    /// Whether this effect animates syllable motion directly in addition to its `\p1` vector drawings.
    var splitsSyllables: Bool {
        switch self {
        case .pianoKeyPress, .acousticStringPluckVibration, .lanternWarmSway, .rpgCriticalHitComboPop, .eightBitCoinCollectBounce:
            true
        default:
            false
        }
    }

    var canMirror: Bool {
        switch self {
        case .pianoKeyPress, .goldenLevelUpLightPillar, .orbitalMoonPhaseCycle, .rainOnWindowStreaks:
            false
        default:
            true
        }
    }

    var maxTilt: Double {
        switch self {
        case .pianoKeyPress, .goldenLevelUpLightPillar, .auroraCurtainShimmer, .pixelDitherDissolve: 0
        case .rainOnWindowStreaks, .lanternWarmSway, .orbitalMoonPhaseCycle: 8
        case .vinylGrooveSpin, .taikoShockRipple, .multiRingHanabiFireworkBurst, .rpgCriticalHitComboPop: 24
        default: 16
        }
    }

    /// Variation key used inside `KaraokeEffectVariationEngine`.
    public var variationKey: String { "thematicFX.\(rawValue)" }

    /// 4 distinct original CC0 `\p1` silhouettes for deterministic, zero-adjacent-repeat dealing via `KaraokeEffectVariationEngine`.
    public var silhouetteDeck: [String] { ThematicFXDecks.all[self] ?? [] }
}

/// Configured `19x` thematic karaoke / impact FX entry on `KaraokeAnimation`.
public struct KaraokeThematicFX: Codable, Equatable, Hashable, Sendable {
    public var kind: KaraokeThematicFXKind
    /// Visual scale & prominence (`0.25...2.0`).
    public var intensity: Double
    /// Spawn density (`0.5...2.0`).
    public var density: Double
    /// Optional `#RRGGBB` primary override; empty uses `kind.defaultHexes.primary`.
    public var primaryHex: String
    /// Optional `#RRGGBB` accent override; empty uses `kind.defaultHexes.accent`.
    public var accentHex: String

    public static let intensityRange = 0.25...2.0
    public static let densityRange = 0.5...2.0

    public init(
        _ kind: KaraokeThematicFXKind, intensity: Double = 1.0, density: Double = 1.0, primaryHex: String = "", accentHex: String = ""
    ) {
        self.kind = kind
        self.intensity = intensity.isFinite ? min(max(intensity, Self.intensityRange.lowerBound), Self.intensityRange.upperBound) : 1.0
        self.density = density.isFinite ? min(max(density, Self.densityRange.lowerBound), Self.densityRange.upperBound) : 1.0
        self.primaryHex = ASSExporter.assColorCode(fromHex: primaryHex) == nil ? "" : primaryHex
        self.accentHex = ASSExporter.assColorCode(fromHex: accentHex) == nil ? "" : accentHex
    }

    var safeIntensity: Double { intensity.isFinite ? min(max(intensity, Self.intensityRange.lowerBound), Self.intensityRange.upperBound) : 1.0 }
    var safeDensity: Double { density.isFinite ? min(max(density, Self.densityRange.lowerBound), Self.densityRange.upperBound) : 1.0 }
    var resolvedPrimaryHex: String { ASSExporter.assColorCode(fromHex: primaryHex) != nil ? primaryHex : kind.defaultHexes.primary }
    var resolvedAccentHex: String { ASSExporter.assColorCode(fromHex: accentHex) != nil ? accentHex : kind.defaultHexes.accent }

    func scaled(by gain: Double) -> Self {
        Self(kind, intensity: safeIntensity * gain, density: safeDensity, primaryHex: primaryHex, accentHex: accentHex)
    }

    // MARK: Storage

    private enum CodingKeys: String, CodingKey { case kind, intensity, density, primaryHex, accentHex }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = (try? c.decode(KaraokeThematicFXKind.self, forKey: .kind)) ?? .none
        self.init(
            kind,
            intensity: (try? c.decodeIfPresent(Double.self, forKey: .intensity)) ?? 1.0,
            density: (try? c.decodeIfPresent(Double.self, forKey: .density)) ?? 1.0,
            primaryHex: (try? c.decodeIfPresent(String.self, forKey: .primaryHex)) ?? "",
            accentHex: (try? c.decodeIfPresent(String.self, forKey: .accentHex)) ?? ""
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        if abs(safeIntensity - 1.0) > 1e-6 { try c.encode(safeIntensity, forKey: .intensity) }
        if abs(safeDensity - 1.0) > 1e-6 { try c.encode(safeDensity, forKey: .density) }
        if ASSExporter.assColorCode(fromHex: primaryHex) != nil { try c.encode(primaryHex, forKey: .primaryHex) }
        if ASSExporter.assColorCode(fromHex: accentHex) != nil { try c.encode(accentHex, forKey: .accentHex) }
    }
}

// MARK: - KaraokeAnimation integration

extension KaraokeAnimation {
    /// Get or set one `19x` thematic FX on this animation. Setting nil or `.none` removes it.
    public subscript(thematic kind: KaraokeThematicFXKind) -> KaraokeThematicFX? {
        get { kind.isActive ? thematicFX.first { $0.kind == kind } : nil }
        set {
            guard kind.isActive else { return }
            let filtered = thematicFX.filter { $0.kind != kind }
            let added = newValue.flatMap { $0.kind.isActive ? [$0] : nil } ?? []
            thematicFX = Self.orderedThematic(filtered + added)
        }
    }

    static func orderedThematic(_ effects: [KaraokeThematicFX]) -> [KaraokeThematicFX] {
        KaraokeThematicFXKind.activeCases.compactMap { kind in effects.last { $0.kind == kind } }
    }

    /// Forgiving decoder so unknown future FX kinds (decoded as `.none`) are skipped without invalidating the animation.
    struct StoredThematicFX: Decodable {
        private struct One: Decodable {
            var effect: KaraokeThematicFX?
            init(from decoder: Decoder) {
                if let decoded = try? KaraokeThematicFX(from: decoder), decoded.kind.isActive {
                    effect = decoded
                }
            }
        }

        var effects: [KaraokeThematicFX]
        init(from decoder: Decoder) throws { effects = try [One](from: decoder).compactMap(\.effect) }
    }
}

// MARK: - 16 CC0 Silhouette Decks (4 distinct variants each)

private enum ThematicFXDecks {
    static let all: [KaraokeThematicFXKind: [String]] = Dictionary(uniqueKeysWithValues: KaraokeThematicFXKind.activeCases.map { kind in
        (kind, raw(kind).map(fitted))
    })

    private static func fitted(_ contours: [Art.Contour]) -> String {
        let outline = VectorOutline(contours: contours)
        let box = outline.path.boundingBoxOfPath
        let span = max(1, max(box.width, box.height))
        let scale = Double(CompositeVectorIcon.side) / span
        return KaraokeLineAnimator.fromCorner(
            outline.map { CGPoint(x: ($0.x - box.midX) * scale, y: ($0.y - box.midY) * scale) }
                .rounded(within: CompositeVectorIcon.side / 2).drawing
        )
    }

    private static func raw(_ kind: KaraokeThematicFXKind) -> [[Art.Contour]] {
        switch kind {
        case .none:
            return []
        // Music & Instruments (4)
        case .vinylGrooveSpin:
            return [
                Art.ring(92, 16) + Art.ring(52, 10),
                Art.ring(90, 22) + [Art.disc(0, 0, 18, isHole: true)],
                [Art.arcBand(0, 0, 92, 68, -60, 40), Art.arcBand(0, 0, 92, 68, 120, 220)],
                [Art.arcBand(0, 0, 88, 72, -30, 80), Art.star(4, 24, 8, x: 56, y: -56)],
            ]
        case .pianoKeyPress:
            return [
                [Art.slab(0, 0, 44, 88, 10)],
                [Art.slab(0, -10, 32, 74, 6), Art.slab(0, 48, 38, 12, 4)],
                [Art.slab(-28, 0, 24, 84, 6), Art.slab(28, 0, 24, 84, 6)],
                [Art.slab(0, 0, 72, 36, 8), Art.hole(Art.slab(0, -18, 22, 22, 4))],
            ]
        case .taikoShockRipple:
            return [
                Art.ring(94, 14) + Art.ring(62, 10),
                [Art.star(12, 96, 72), Art.disc(0, 0, 56, isHole: true)],
                [Art.bar(-78, -78, 78, 78, 10), Art.bar(78, -78, -78, 78, 10)],
                [Art.arcBand(0, 0, 94, 72, -70, 70), Art.arcBand(0, 0, 94, 72, 110, 250)],
            ]
        case .acousticStringPluckVibration:
            return [
                [Art.soft([(-94, 0), (-48, -32), (0, 0), (48, 32), (94, 0), (94, 12), (48, 44), (0, 12), (-48, -20), (-94, 12)])],
                [Art.soft([(-94, 6), (-62, -26), (-30, 26), (0, -24), (30, 26), (62, -26), (94, 6), (94, 16), (62, -14), (30, 36), (0, -12), (-30, 36), (-62, -14), (-94, 16)])],
                [Art.poly([(-92, 0), (0, -26), (92, 0), (0, 26)]), Art.hole(Art.poly([(-58, 0), (0, -10), (58, 0), (0, 10)]))],
                [Art.disc(-28, 44, 24), Art.bar(-8, 44, -8, -68, 8), Art.poly([(-8, -68), (52, -48), (52, -22), (-8, -42)])],
            ]
        // Japanese Festival / Matsuri (4)
        case .multiRingHanabiFireworkBurst:
            return [
                (0..<12).map { Art.drop(Double($0) * 30, 32, 96, 8) },
                (0..<8).map { Art.drop(Double($0) * 45 + 22.5, 22, 92, 11) },
                [Art.star(12, 96, 32)],
                (0..<8).map { idx -> Art.Contour in
                    let pt = Art.point(74, Double(idx) * 45)
                    return Art.disc(pt.x, pt.y, 13)
                } + [Art.star(8, 42, 14)],
            ]
        case .lanternWarmSway:
            return [
                [Art.oval(0, 0, 64, 78, 0), Art.slab(0, -76, 34, 10, 4), Art.slab(0, 76, 34, 10, 4)],
                [Art.slab(0, 0, 52, 74, 22), Art.slab(0, -74, 30, 8, 3), Art.slab(0, 74, 30, 8, 3)],
                [Art.disc(0, 0, 86), Art.disc(0, 0, 44, isHole: true)],
                [Art.oval(0, -16, 48, 56, 0), Art.poly([(-12, 42), (12, 42), (18, 92), (-18, 92)])],
            ]
        case .furinChimeRipple:
            return [
                [Art.dome(-74, 0, 56), Art.slab(0, 46, 14, 42, 3)],
                Art.ring(92, 10) + Art.ring(58, 8),
                [Art.poly([(-16, -84), (18, -84), (30, 84), (-4, 84)])],
                [Art.star(4, 82, 22), Art.arcBand(0, 0, 94, 80, -45, 45)],
            ]
        case .goldfishSwimWake:
            return [
                [Art.oval(-16, 0, 46, 34, -8), Art.soft([(22, -4), (82, -52), (88, -14), (48, 2)]), Art.soft([(22, 8), (86, 20), (74, 56), (22, 18)])],
                [Art.oval(0, -10, 42, 32, 6), Art.soft([(32, -8), (88, -40), (74, 24), (30, 12)]), Art.soft([(-26, -34), (4, -66), (26, -28)])],
                [Art.arcBand(0, 0, 92, 74, -80, 70), Art.arcBand(0, 0, 62, 48, 100, 240)],
                Art.ring(90, 11) + [Art.disc(42, -36, 12)],
            ]
        // Space, Sky & Weather (4)
        case .meteorShowerDiagonalStreak:
            return [
                [Art.poly([(-82, 82), (88, -88), (24, -4), (-64, 92)])],
                [Art.poly([(-76, 76), (86, -86), (34, -18), (-46, 86)]), Art.star(4, 34, 12, x: -64, y: 64)],
                [Art.streak(45, 96, 14), Art.star(4, 28, 10, x: -58, y: 58)],
                [Art.poly([(-86, 86), (76, -76), (48, -32), (-68, 92)]), Art.disc(14, -42, 10), Art.disc(42, -14, 8)],
            ]
        case .rainOnWindowStreaks:
            return [
                [Art.poly([(22, -92), (34, -88), (-18, 88), (-32, 84)])],
                [Art.poly([(14, -86), (24, -82), (-8, 56), (-22, 52)]), Art.oval(-18, 72, 14, 18, 16)],
                [Art.poly([(-42, -86), (-32, -82), (-62, 38), (-72, 34)]), Art.poly([(44, -42), (54, -38), (18, 86), (8, 82)])],
                [Art.oval(0, 32, 74, 24, 0), Art.oval(0, 32, 54, 14, 0, isHole: true)],
            ]
        case .auroraCurtainShimmer:
            return [
                [Art.soft([(-42, -94), (16, -94), (36, -24), (14, 44), (44, 94), (-14, 94), (-38, 34), (-18, -32)])],
                [Art.soft([(-64, -88), (-22, -88), (-8, 88), (-52, 88)]), Art.soft([(14, -92), (62, -92), (44, 88), (2, 88)])],
                [Art.soft([(-52, -92), (24, -76), (52, 18), (12, 92), (-44, 78), (-18, -6)])],
                [Art.slab(-34, 0, 18, 92, 12), Art.slab(26, -6, 22, 84, 14)],
            ]
        case .orbitalMoonPhaseCycle:
            return [
                [Art.crescent(88)],
                [Art.slice(88, 0, 180, isFlat: true)],
                [Art.disc(0, 0, 88), Art.crescent(82)],
                [Art.disc(0, 0, 86), Art.disc(-28, -24, 14, isHole: true), Art.disc(26, 22, 18, isHole: true)],
            ]
        // Gaming, Arcade & Tabletop (4)
        case .rpgCriticalHitComboPop:
            return [
                [Art.star(8, 96, 36)],
                [Art.star(4, 96, 22, turn: 18), Art.star(4, 62, 16, turn: 63)],
                [Art.poly([(-84, 52), (0, -84), (84, 52), (48, 52), (0, -28), (-48, 52)])],
                [Art.streak(45, 96, 18), Art.streak(-45, 96, 18)],
            ]
        case .goldenLevelUpLightPillar:
            return [
                [Art.poly([(-34, -94), (34, -94), (56, 94), (-56, 94)])],
                [Art.poly([(-66, 24), (0, -68), (66, 24), (36, 24), (0, -24), (-36, 24)]), Art.poly([(-48, 84), (0, 14), (48, 84), (24, 84), (0, 48), (-24, 84)])],
                [Art.oval(0, 44, 88, 28, 0), Art.oval(0, 44, 64, 16, 0, isHole: true)],
                [Art.poly([(0, -90), (42, 0), (0, 90), (-42, 0)])],
            ]
        case .eightBitCoinCollectBounce:
            return [
                Art.pixels([
                    "....######....",
                    "..##########..",
                    ".###......###.",
                    ".##..####..##.",
                    "##...####...##",
                    "##...####...##",
                    "##...####...##",
                    "##...####...##",
                    "##...####...##",
                    ".##..####..##.",
                    ".###......###.",
                    "..##########..",
                    "....######....",
                ]),
                Art.pixels([
                    ".....####.....",
                    "....######....",
                    "....##..##....",
                    "....##..##....",
                    "....##..##....",
                    "....##..##....",
                    "....##..##....",
                    "....##..##....",
                    "....##..##....",
                    "....##..##....",
                    "....######....",
                    ".....####.....",
                ]),
                Art.pixels([
                    "......##......",
                    "......##......",
                    "......##......",
                    "....######....",
                    "##############",
                    "##############",
                    "....######....",
                    "......##......",
                    "......##......",
                    "......##......",
                ]),
                Art.pixels([
                    "....##..##....",
                    "..##......##..",
                    ".....####.....",
                    "...########...",
                    ".....####.....",
                    "..##......##..",
                    "....##..##....",
                ]),
            ]
        case .pixelDitherDissolve:
            return [
                Art.pixels([
                    "####....####..",
                    "####....####..",
                    "....####....##",
                    "....####....##",
                    "####....####..",
                    "####....####..",
                ]),
                Art.pixels([
                    "####..........",
                    "####..####....",
                    "......####....",
                    "..####....####",
                    "..####....####",
                    "..........####",
                ]),
                Art.pixels([
                    "##########....",
                    "##......##....",
                    "##......##....",
                    "##########....",
                    "........####..",
                    "........####..",
                ]),
                Art.pixels([
                    "........####..",
                    "........####..",
                    "....####......",
                    "....####......",
                    "####..........",
                    "####..........",
                ]),
            ]
        }
    }
}

// MARK: - KaraokeLineAnimator syllable motion + libass-safe vector emission (up to `KaraokeEventBudget.hardEventCeiling` events a line)

extension KaraokeLineAnimator {
    /// Applies authentic syllable motion for thematic FX that animate the letters directly
    /// (e.g. ivory depression for Piano Key Press, pendulum sway for Lantern Warm Sway, punch for RPG Critical-Hit).
    func addThematicMotion(_ syllable: Range<Int>, _ piece: KaraokeLineLayout.Piece, on line: Motion, _ motion: inout Motion) {
        guard !animation.thematicFX.isEmpty, !syllable.isEmpty else { return }
        let start = (syllable.lowerBound / 10) * 10
        let end = (syllable.upperBound / 10) * 10
        let span = max(40, end - start)
        func quant(_ ms: Int) -> Int { (ms / 10) * 10 }
        // 20b: an event moves only once, and a sweep must not be cut in two. So the letters stay where they were struck until the syllable
        // was sung, as they do below a guide, and everything else that moves them comes after that.
        let isSwept = fill == .kf, struck = min(end, start + max(20, min(50, quant(span / 5))))
        func swept(_ height: Double, _ after: [(ms: Int, height: Double)]) -> KaraokeTrack {
            KaraokeTrack([(start, 0), (struck, height), (end, height)] + (durationMs - end >= 40 ? after.map { (min(durationMs, end + $0.ms), $0.height) } : []))
        }

        for fx in animation.thematicFX {
            let intensity = fx.safeIntensity
            switch fx.kind {
            case .pianoKeyPress:
                // Syllable depresses cleanly downward like a struck ivory piano key and releases smoothly.
                let depth = 8.5 * unit * intensity
                let strike = start + max(20, min(50, quant(span / 5)))
                let holdEnd = max(strike + 10, end - max(10, min(30, quant(span / 6))))
                let release = min(durationMs, end + max(30, min(90, quant(span / 3))))
                motion.add(\.hop, isSwept ? swept(-depth, [(max(40, release - end), 0)]) : KaraokeTrack([(start, 0), (strike, -depth), (holdEnd, -depth * 0.85), (release, 0)]))
                let pressWide = KaraokeTrack([(start, 1), (strike, 1 + 0.04 * intensity), (holdEnd, 1 + 0.02 * intensity), (release, 1)])
                let pressTall = KaraokeTrack([(start, 1), (strike, max(0.76, 1 - 0.08 * intensity)), (holdEnd, max(0.82, 1 - 0.05 * intensity)), (release, 1)])
                motion.stretch(pressWide, pressTall)

            case .acousticStringPluckVibration:
                // Fast damped string-pluck micro-vibration on attack (whole 10 ms steps for ASS \move parity).
                let amp = 5.0 * unit * intensity
                let step = max(20, min(40, quant(span / 5)))
                motion.add(\.hop, isSwept ? swept(amp, [(step, -amp * 0.72), (step * 2, amp * 0.42), (step * 3, -amp * 0.18), (step * 4, 0)]) : KaraokeTrack([
                    (start, 0),
                    (min(durationMs, start + step), amp),
                    (min(durationMs, start + step * 2), -amp * 0.72),
                    (min(durationMs, start + step * 3), amp * 0.42),
                    (min(durationMs, start + step * 4), -amp * 0.18),
                    (min(durationMs, start + step * 5), 0),
                ]))

            case .lanternWarmSway:
                // Gentle warm festival lantern pendulum tilt on the sung syllable.
                let swing = 5.5 * intensity * (piece.syllable.isMultiple(of: 2) ? 1.0 : -1.0)
                let q1 = start + max(30, quant(span / 3))
                let q2 = start + max(60, quant((span * 2) / 3))
                let settle = min(durationMs, end + 80)
                motion.angle = motion.angle.merged(with: KaraokeTrack([(start, 0), (q1, swing), (q2, -swing * 0.65), (settle, 0)]), +)

            case .rpgCriticalHitComboPop:
                // Crisp critical-hit scale punch and rebound.
                let peak = start + max(20, min(50, quant(span / 4)))
                let settle = min(durationMs, start + max(90, min(220, span)))
                let boost = 0.24 * intensity
                motion.scale = motion.scale.merged(with: KaraokeTrack([(start, 1), (peak, 1 + boost), (settle, 1)])) { $0 * $1 }

            case .eightBitCoinCollectBounce:
                // Crisp arcade coin-collect upward hop.
                let lift = 12.0 * unit * intensity
                let peak = start + max(30, min(80, quant(span / 3)))
                let land = min(durationMs, start + max(80, min(220, span)))
                motion.add(\.hop, isSwept ? swept(lift, [(max(40, land - peak), 0)]) : KaraokeTrack([(start, 0), (peak, lift), (land, 0)]))

            default:
                break
            }
        }
    }

    private struct ThematicSpark {
        var window: Range<Int>
        var from: CGPoint
        var to: CGPoint
        /// Above the others of its syllable. All of them are below the text.
        var isAbove: Bool
        var tags: String
        var drawing: String
    }

    /// Emits `19x` thematic karaoke / impact FX events (`below` text and `above` text), strictly capped to `limit` and compliant with `PlayerRules`.
    func thematicFXEvents(
        _ pieces: [KaraokeLineLayout.Piece], rows: [CGRect], look: Look, limit: Int
    ) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        guard !animation.thematicFX.isEmpty, look.colors != nil, limit > 0 else { return ([], []) }
        let sung = pieces.filter { $0.endCs > $0.startCs }
        guard !sung.isEmpty else { return ([], []) }

        let engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0)
        let cap = min(limit, particleLimit)
        let lastIndex = sung.count - 1
        let maxLengthCs = sung.map { $0.endCs - $0.startCs }.max() ?? 0

        let groups: [[ThematicSpark]] = sung.enumerated().map { number, piece in
            let ownFX = reacting(to: piece).animation.thematicFX
            let isClimax = number == lastIndex || (maxLengthCs >= 35 && (piece.endCs - piece.startCs) == maxLengthCs)
            return KaraokeEventBudget.fairly(ownFX.map { fx in
                emitThematicSparks(fx, piece: piece, number: number, isClimax: isClimax, engine: engine)
            })
        }

        var below: [KaraokeAnimatedEvent] = [], above: [KaraokeAnimatedEvent] = []
        for spark in Self.fitting(groups, limit: cap) {
            let start = max(0, spark.window.lowerBound) / 10
            let end = min(durationMs, spark.window.upperBound) / 10
            guard end - start >= 6 else { continue }
            func pt(_ p: CGPoint) -> String { "\(Self.pixels(p.x)),\(Self.pixels(p.y))" }
            let place = spark.from == spark.to ? "\\pos(\(pt(spark.from)))" : "\\move(\(pt(spark.from)),\(pt(spark.to)))"
            let event = KaraokeAnimatedEvent(
                startCs: start, endCs: end, layer: KaraokeLayerOrder.particles,
                text: "{\\an5\(place)\\shad0\(spark.tags)\\p1}\(spark.drawing){\\p0}"
            )
            if spark.isAbove { above.append(event) } else { below.append(event) }
        }
        return (below + above, [])
    }

    private func emitThematicSparks(
        _ fx: KaraokeThematicFX, piece: KaraokeLineLayout.Piece, number: Int, isClimax: Bool, engine: KaraokeEffectVariationEngine
    ) -> [ThematicSpark] {
        guard fx.kind.isActive else { return [] }
        let px = unit
        let start = piece.startCs * 10
        let length = max(60, (piece.endCs - piece.startCs) * 10)
        let center = piece.center
        let intensity = fx.safeIntensity
        let density = fx.safeDensity * (detail.isThin ? 0.6 : 1.0)
        let deck = fx.kind.silhouetteDeck
        let primary = ASSExporter.assColorCode(fromHex: fx.resolvedPrimaryHex) ?? "&HFFFFFF&"
        let accent = ASSExporter.assColorCode(fromHex: fx.resolvedAccentHex) ?? "&HFFD75E&"

        func dealt(_ particle: Int) -> KaraokeEffectVariationEngine.Draw {
            engine.draw(key: fx.kind.variationKey, drawings: deck, canMirror: fx.kind.canMirror, maxTilt: fx.kind.maxTilt, syllable: number, particle: particle)
        }
        /// Scale for a 200×200 silhouette drawing so `diameterPx` is its 720p pixel width.
        func scaleTag(_ diameterPx: Double) -> String {
            let pct = Self.pixels(diameterPx * 0.5 * px)
            return "\\fscx\(pct)\\fscy\(pct)"
        }
        func stretchTag(_ widthPx: Double, _ heightPx: Double) -> String {
            "\\fscx\(Self.pixels(widthPx * 0.5 * px))\\fscy\(Self.pixels(heightPx * 0.5 * px))"
        }
        /// 20b: what is as long as its syllable, or stands on it, turns with a column.
        let lying = isVertical ? "\\frz-90" : ""
        func beside(_ along: Double, _ away: Double) -> CGPoint {
            isVertical ? CGPoint(x: center.x + away, y: center.y + along) : CGPoint(x: center.x + along, y: center.y - away)
        }
        func count(_ base: Double) -> Int { max(1, min(6, Int((base * density).rounded()))) }

        switch fx.kind {
        case .none:
            return []

        // MARK: Music & Instruments (4)

        case .vinylGrooveSpin:
            var out: [ThematicSpark] = []
            let disc = dealt(0)
            let life = Int(max(Double(length), 460) / disc.speed)
            let baseW = max(fontSize * 0.68, piece.length * 0.65) / px * intensity
            let spin = disc.isMirrored ? -180.0 : 180.0
            out.append(ThematicSpark(
                window: start..<(start + life), from: center, to: center, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H42&\(Self.blurTag(0.8 * px))\(disc.turn)\(scaleTag(baseW * 0.8))\\fad(30,\(min(220, life / 2)))\\t(0,\(life),\(scaleTag(baseW * 1.3))\\frz\(Self.pixels(disc.tilt + spin))\\1a&HFF&)",
                drawing: disc.drawing
            ))
            let n = count(2)
            for idx in 1...n {
                let d = dealt(idx)
                let angle = (Double(idx) / Double(n + 1) * 2 - 1) * 1.4
                let from = beside(sin(angle) * piece.length * 0.35, fontSize * 0.12)
                let to = beside(sin(angle) * (piece.length * 0.55 + 16 * d.spread * px), fontSize * 0.44 + 12 * intensity * px)
                let sparkLife = Int(380 / d.speed)
                let w = (12 + 5 * intensity) * d.scale
                out.append(ThematicSpark(
                    window: (start + idx * 35)..<(start + idx * 35 + sparkLife), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(accent)\\1a&H18&\(Self.blurTag(0.5 * px))\(d.turn)\(scaleTag(w))\\fad(20,\(min(180, sparkLife / 2)))\\t(0,\(sparkLife),\\frz\(Self.pixels(d.tilt + spin * 0.8))\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .pianoKeyPress:
            var out: [ThematicSpark] = []
            let key = dealt(0)
            let life = Int(max(Double(length), 360) / key.speed)
            let keyW = max(18.0, piece.length / px * 0.78) * intensity
            let keyH = (fontSize / px * 0.72) * intensity
            let restPos = beside(0, -fontSize * 0.08)
            let pressedPos = beside(0, -fontSize * 0.24 - 5 * intensity * px)
            out.append(ThematicSpark(
                window: start..<(start + life), from: restPos, to: pressedPos, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H58&\(Self.blurTag(0.6 * px))\(lying)\(stretchTag(keyW, keyH))\\fad(15,\(min(180, life / 2)))\\t(0,\(life),\\1a&HFF&)",
                drawing: key.drawing
            ))
            let n = count(2)
            for idx in 1...n {
                let d = dealt(idx)
                let side: Double = idx.isMultiple(of: 2) ? 1 : -1
                let from = beside(side * piece.length * 0.28, -fontSize * 0.16)
                let to = beside(side * piece.length * 0.34, fontSize * 0.36 + 10 * intensity * px)
                let sparkLife = Int(320 / d.speed)
                let w = (10 + 4 * intensity) * d.scale
                out.append(ThematicSpark(
                    window: (start + idx * 25)..<(start + idx * 25 + sparkLife), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(idx == 1 ? accent : primary)\\1a&H28&\(Self.blurTag(0.4 * px))\(scaleTag(w))\\fad(15,\(min(160, sparkLife / 2)))\\t(0,\(sparkLife),\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .taikoShockRipple:
            var out: [ThematicSpark] = []
            let ring = dealt(0)
            let ringLife = Int(460 / ring.speed)
            let ringSize = max(fontSize * 0.56, piece.length * 0.55) / px * intensity
            out.append(ThematicSpark(
                window: start..<(start + ringLife), from: center, to: center, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H30&\(Self.blurTag(1.4 * px))\(ring.turn)\(scaleTag(ringSize * 0.55))\\fad(15,\(min(220, ringLife / 2)))\\t(0,\(ringLife),\(scaleTag(ringSize * 1.9))\\1a&HFF&)",
                drawing: ring.drawing
            ))
            let n = count(2)
            for idx in 1...n {
                let d = dealt(idx)
                let side: Double = idx.isMultiple(of: 2) ? 1 : -1
                let from = center
                let to = beside(side * (18 + 14 * d.spread) * px, (16 + 12 * intensity) * d.spread * px)
                let life = Int(340 / d.speed)
                let w = (16 + 6 * intensity) * d.scale
                out.append(ThematicSpark(
                    window: (start + idx * 30)..<(start + idx * 30 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(accent)\\1a&H14&\(Self.blurTag(0.8 * px))\(d.turn)\(scaleTag(w * 0.75))\\fad(15,\(min(170, life / 2)))\\t(0,\(life),\(scaleTag(w * 1.35))\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .acousticStringPluckVibration:
            var out: [ThematicSpark] = []
            let wave = dealt(0)
            let life = Int(max(Double(length), 420) / wave.speed)
            let waveW = max(fontSize * 0.85, piece.length * 1.05) / px * intensity
            let waveH = (16 + 8 * intensity) * wave.scale
            out.append(ThematicSpark(
                window: start..<(start + life), from: center, to: center, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H24&\(Self.blurTag(0.8 * px))\(lying)\(stretchTag(waveW, waveH * 1.35))\\fad(20,\(min(200, life / 2)))\\t(0,\(life / 2),\(stretchTag(waveW * 1.12, waveH * 0.55)))\\t(\(life / 2),\(life),\(stretchTag(waveW * 1.18, waveH * 0.25))\\1a&HFF&)",
                drawing: wave.drawing
            ))
            let n = count(2)
            for idx in 1...n {
                let d = dealt(idx)
                let along = (Double(idx) - Double(n + 1) / 2) * max(12 * px, piece.length * 0.36)
                let from = beside(along, fontSize * 0.16)
                let to = beside(along + (d.isMirrored ? -12 : 12) * px, fontSize * 0.56 + 14 * intensity * px)
                let sparkLife = Int(420 / d.speed)
                let w = (12 + 5 * intensity) * d.scale
                out.append(ThematicSpark(
                    window: (start + idx * 40)..<(start + idx * 40 + sparkLife), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(accent)\\1a&H18&\(Self.blurTag(0.6 * px))\(d.turn)\(scaleTag(w))\\fad(25,\(min(180, sparkLife / 2)))\\t(0,\(sparkLife),\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        // MARK: Japanese Festival / Matsuri (4)

        case .multiRingHanabiFireworkBurst:
            var out: [ThematicSpark] = []
            let boost = isClimax ? 1.3 : 1.0
            let outer = dealt(0)
            let outerLife = Int(540 / outer.speed)
            let burstSize = max(fontSize * 0.72, piece.length * 0.75) / px * intensity * boost
            let height = fontSize * (isClimax ? 0.24 : 0.12), bloomCenter = beside(0, height)
            // Outer chrysanthemum petal ring
            out.append(ThematicSpark(
                window: start..<(start + outerLife), from: bloomCenter, to: bloomCenter, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H20&\(Self.blurTag(1.6 * px))\(outer.turn)\(scaleTag(burstSize * 0.4))\\fad(20,\(min(240, outerLife / 2)))\\t(0,\(outerLife),\(scaleTag(burstSize * 1.75))\\1a&HFF&)",
                drawing: outer.drawing
            ))
            // Inner golden spark crown (delayed bloom)
            let inner = dealt(1)
            let innerLife = Int(460 / inner.speed)
            out.append(ThematicSpark(
                window: (start + 45)..<(start + 45 + innerLife), from: bloomCenter, to: bloomCenter, isAbove: true,
                tags: "\\bord0\\1c\(accent)\\1a&H15&\(Self.blurTag(1.0 * px))\(inner.turn)\(scaleTag(burstSize * 0.3))\\fad(20,\(min(220, innerLife / 2)))\\t(0,\(innerLife),\(scaleTag(burstSize * 1.25))\\1a&HFF&)",
                drawing: inner.drawing
            ))
            // Drifting radial chrysanthemum embers
            let n = count(isClimax ? 3 : 2)
            for idx in 0..<n {
                let d = dealt(idx + 2)
                let angle = (Double(idx) / Double(max(1, n)) * 2 - 1) * 1.45
                let reach = (24 + 18 * intensity * boost) * d.spread * px
                let to = beside(sin(angle) * reach, height + cos(angle) * reach * 0.7 - 12 * px)
                let life = Int(480 / d.speed)
                let w = (10 + 5 * intensity) * d.scale
                let tint = idx.isMultiple(of: 2) ? accent : primary
                out.append(ThematicSpark(
                    window: (start + 55 + idx * 30)..<(start + 55 + idx * 30 + life), from: bloomCenter, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H10&\(Self.blurTag(0.8 * px))\(d.turn)\(scaleTag(w))\\fad(25,\(min(220, life / 2)))\\t(0,\(life),\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .lanternWarmSway:
            var out: [ThematicSpark] = []
            let glow = dealt(0)
            let glowLife = Int(max(Double(length), 500) / glow.speed)
            let glowSize = max(fontSize * 0.78, piece.length * 0.78) / px * intensity
            out.append(ThematicSpark(
                window: start..<(start + glowLife), from: center, to: center, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H62&\(Self.blurTag(4.8 * px))\(scaleTag(glowSize * 0.85))\\fad(50,\(min(240, glowLife / 2)))\\t(0,\(glowLife / 2),\(scaleTag(glowSize * 1.15))\\1a&H42&)\\t(\(glowLife / 2),\(glowLife),\(scaleTag(glowSize * 0.9))\\1a&HFF&)",
                drawing: glow.drawing
            ))
            let n = count(2)
            for idx in 1...n {
                let d = dealt(idx)
                let side: Double = (number + idx).isMultiple(of: 2) ? 1 : -1
                let from = beside(side * piece.length * 0.25, fontSize * 0.42)
                let to = beside(side * (piece.length * 0.28 + 10 * px), fontSize * 0.68 + 12 * intensity * px)
                let life = Int(520 / d.speed)
                let w = (14 + 6 * intensity) * d.scale
                let sway = side * 14.0
                out.append(ThematicSpark(
                    window: (start + idx * 45)..<(start + idx * 45 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(idx == 1 ? accent : primary)\\1a&H20&\(Self.blurTag(1.1 * px))\\frz\(Self.pixels(-sway))\(scaleTag(w))\\fad(40,\(min(220, life / 2)))\\t(0,\(life),\\frz\(Self.pixels(sway))\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .furinChimeRipple:
            var out: [ThematicSpark] = []
            let ring = dealt(0)
            let ringLife = Int(500 / ring.speed)
            let ringSize = max(fontSize * 0.52, piece.length * 0.48) / px * intensity
            out.append(ThematicSpark(
                window: start..<(start + ringLife), from: center, to: center, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H45&\(Self.blurTag(1.2 * px))\(scaleTag(ringSize * 0.6))\\fad(25,\(min(220, ringLife / 2)))\\t(0,\(ringLife),\(scaleTag(ringSize * 1.8))\\1a&HFF&)",
                drawing: ring.drawing
            ))
            let n = count(2)
            for idx in 1...n {
                let d = dealt(idx)
                let from = beside((Double(idx) - 1.5) * max(12 * px, piece.length * 0.34), fontSize * 0.34)
                let to = beside((Double(idx) - 1.5) * max(12 * px, piece.length * 0.34) + 22 * d.spread * px, fontSize * 0.46 + 8 * px)
                let life = Int(460 / d.speed)
                let w = (13 + 5 * intensity) * d.scale
                out.append(ThematicSpark(
                    window: (start + idx * 40)..<(start + idx * 40 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(idx == 1 ? accent : primary)\\1a&H22&\(Self.blurTag(0.5 * px))\(d.turn)\(scaleTag(w))\\fad(30,\(min(200, life / 2)))\\t(0,\(life),\\frz\(Self.pixels(d.tilt + 18))\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .goldfishSwimWake:
            var out: [ThematicSpark] = []
            let wake = dealt(0)
            let wakeLife = Int(480 / wake.speed)
            let wakeSize = max(fontSize * 0.5, piece.length * 0.48) / px * intensity
            out.append(ThematicSpark(
                window: start..<(start + wakeLife), from: center, to: center, isAbove: false,
                tags: "\\bord0\\1c\(accent)\\1a&H50&\(Self.blurTag(1.5 * px))\(scaleTag(wakeSize * 0.65))\\fad(30,\(min(220, wakeLife / 2)))\\t(0,\(wakeLife),\(scaleTag(wakeSize * 1.85))\\1a&HFF&)",
                drawing: wake.drawing
            ))
            let n = count(2)
            for idx in 1...n {
                let d = dealt(idx)
                let dir: Double = d.isMirrored ? -1 : 1
                let from = beside(-dir * (18 + 8 * d.spread) * px, (idx == 1 ? 1 : -1) * fontSize * 0.42)
                let to = beside(dir * (26 + 14 * d.spread) * px, (idx == 1 ? 1.15 : -0.75) * fontSize * 0.42)
                let life = Int(500 / d.speed)
                let w = (17 + 6 * intensity) * d.scale
                out.append(ThematicSpark(
                    window: (start + idx * 45)..<(start + idx * 45 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(primary)\\1a&H18&\(Self.blurTag(0.5 * px))\(d.turn)\(scaleTag(w))\\fad(40,\(min(220, life / 2)))\\t(0,\(life),\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        // MARK: Space, Sky & Weather (4)

        case .meteorShowerDiagonalStreak:
            let n = count(3)
            return (0..<n).map { idx in
                let d = dealt(idx)
                let along = (Double(idx) - Double(n - 1) / 2) * max(14 * px, piece.length * 0.4)
                let travel = (34 + 22 * intensity) * d.spread * px
                let from = beside(along + travel * 0.7, fontSize * 0.52 + travel * 0.55)
                let to = beside(along - travel * 0.7, -fontSize * 0.36 - travel * 0.45)
                let life = Int(340 / d.speed)
                let w = (18 + 8 * intensity) * d.scale
                let tint = idx == 0 ? primary : accent
                return ThematicSpark(
                    window: (start + idx * 35)..<(start + idx * 35 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H10&\(Self.blurTag(1.1 * px))\(d.turn)\(scaleTag(w * 0.85))\\fad(15,\(min(160, life / 2)))\\t(0,\(life),\(scaleTag(w * 1.25))\\1a&HFF&)",
                    drawing: d.drawing
                )
            }

        case .rainOnWindowStreaks:
            let n = count(4)
            return (0..<n).map { idx in
                let d = dealt(idx)
                let along = (Double(idx) - Double(n - 1) / 2) * max(11 * px, piece.length * 0.34)
                let from = beside(along + 10 * px, fontSize * 0.62 + 10 * px)
                let to = beside(along - 12 * px, -fontSize * 0.52 - 14 * intensity * d.spread * px)
                let life = Int(420 / d.speed)
                let w = (13 + 5 * intensity) * d.scale
                let tint = idx.isMultiple(of: 2) ? primary : accent
                return ThematicSpark(
                    window: (start + idx * 35)..<(start + idx * 35 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H34&\(Self.blurTag(0.5 * px))\(d.turn)\(scaleTag(w))\\fad(25,\(min(180, life / 2)))\\t(0,\(life),\\1a&HFF&)",
                    drawing: d.drawing
                )
            }

        case .auroraCurtainShimmer:
            let n = count(2)
            return (0..<n).map { idx in
                let d = dealt(idx)
                let along = (Double(idx) - Double(n - 1) / 2) * max(16 * px, piece.length * 0.45)
                let from = beside(along, fontSize * 0.14)
                let to = beside(along + (idx == 0 ? 12 : -12) * px, fontSize * 0.36 + 10 * intensity * px)
                let life = Int(max(Double(length), 560) / d.speed)
                let curtainW = max(24.0, piece.length / px * 0.72) * intensity * d.scale
                let curtainH = (fontSize / px * 1.35) * intensity * d.scale
                let tint = idx.isMultiple(of: 2) ? primary : accent
                return ThematicSpark(
                    window: (start + idx * 45)..<(start + idx * 45 + life), from: from, to: to, isAbove: false,
                    tags: "\\bord0\\1c\(tint)\\1a&H64&\(Self.blurTag(5.0 * px))\(lying)\(stretchTag(curtainW * 0.85, curtainH * 0.85))\\fad(65,\(min(260, life / 2)))\\t(0,\(life / 2),\(stretchTag(curtainW * 1.15, curtainH * 1.2))\\1a&H3E&)\\t(\(life / 2),\(life),\(stretchTag(curtainW, curtainH * 0.95))\\1a&HFF&)",
                    drawing: d.drawing
                )
            }

        case .orbitalMoonPhaseCycle:
            var out: [ThematicSpark] = []
            let phase = dealt(0)
            let life = Int(max(Double(length), 480) / phase.speed)
            let from = beside(-piece.length * 0.22, fontSize * 0.44)
            let to = beside(piece.length * 0.22, fontSize * 0.54 + 8 * intensity * px)
            let moonSize = (20 + 8 * intensity) * phase.scale
            out.append(ThematicSpark(
                window: start..<(start + life), from: from, to: to, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H28&\(Self.blurTag(1.4 * px))\(phase.turn)\(scaleTag(moonSize * 0.85))\\fad(35,\(min(220, life / 2)))\\t(0,\(life),\(scaleTag(moonSize * 1.15))\\1a&HFF&)",
                drawing: phase.drawing
            ))
            let glint = engine.draw(.glints, syllable: number, particle: 1)
            let starPos = beside((number.isMultiple(of: 2) ? 1 : -1) * piece.length * 0.42, fontSize * 0.36)
            out.append(ThematicSpark(
                window: (start + 30)..<(start + 360), from: starPos, to: starPos, isAbove: true,
                tags: "\\bord0\\1c\(accent)\\1a&H18&\(Self.blurTag(0.6 * px))\(glint.turn)\(scaleTag(11 * intensity * glint.scale))\\fad(20,160)\\t(0,330,\\1a&HFF&)",
                drawing: glint.drawing
            ))
            return out

        // MARK: Gaming, Arcade & Tabletop (4)

        case .rpgCriticalHitComboPop:
            var out: [ThematicSpark] = []
            let burst = dealt(0)
            let burstLife = Int(340 / burst.speed)
            let burstW = max(fontSize * 0.65, piece.length * 0.65) / px * intensity
            out.append(ThematicSpark(
                window: start..<(start + burstLife), from: center, to: center, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H18&\(Self.blurTag(1.0 * px))\(burst.turn)\(scaleTag(burstW * 0.5))\\fad(10,\(min(160, burstLife / 2)))\\t(0,90,\(scaleTag(burstW * 1.45)))\\t(90,\(burstLife),\(scaleTag(burstW * 1.1))\\1a&HFF&)",
                drawing: burst.drawing
            ))
            let n = count(3)
            for idx in 1...n {
                let d = dealt(idx)
                let angle = (Double(idx) / Double(n + 1) * 2 - 1) * 1.5
                let reach = (24 + 18 * intensity) * d.spread * px
                let to = beside(sin(angle) * reach, cos(angle) * reach * 0.75)
                let life = Int(300 / d.speed)
                let w = (12 + 5 * intensity) * d.scale
                out.append(ThematicSpark(
                    window: (start + idx * 20)..<(start + idx * 20 + life), from: center, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(idx.isMultiple(of: 2) ? primary : accent)\\1a&H10&\(d.turn)\(scaleTag(w))\\fad(10,\(min(150, life / 2)))\\t(0,\(life),\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .goldenLevelUpLightPillar:
            var out: [ThematicSpark] = []
            let pillar = dealt(0)
            let life = Int(max(Double(length), 500) / pillar.speed)
            let beamW = max(22.0, piece.length / px * 0.75) * intensity
            let beamH = (fontSize / px * 1.65) * intensity
            let from = beside(0, -fontSize * 0.12)
            let to = beside(0, fontSize * 0.34 + 14 * intensity * px)
            out.append(ThematicSpark(
                window: start..<(start + life), from: from, to: to, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H4A&\(Self.blurTag(3.2 * px))\(lying)\(stretchTag(beamW * 0.7, beamH * 0.65))\\fad(30,\(min(220, life / 2)))\\t(0,\(life / 2),\(stretchTag(beamW * 1.1, beamH * 1.25))\\1a&H26&)\\t(\(life / 2),\(life),\(stretchTag(beamW * 0.9, beamH * 1.35))\\1a&HFF&)",
                drawing: pillar.drawing
            ))
            let n = count(2)
            for idx in 1...n {
                let d = dealt(idx)
                let side: Double = idx.isMultiple(of: 2) ? 1 : -1
                let mFrom = beside(side * piece.length * 0.3, -fontSize * 0.2)
                let mTo = beside(side * piece.length * 0.34, fontSize * 0.65 + 18 * intensity * px)
                let mLife = Int(460 / d.speed)
                let w = (13 + 5 * intensity) * d.scale
                out.append(ThematicSpark(
                    window: (start + idx * 45)..<(start + idx * 45 + mLife), from: mFrom, to: mTo, isAbove: true,
                    tags: "\\bord0\\1c\(accent)\\1a&H18&\(Self.blurTag(0.8 * px))\(scaleTag(w))\\fad(25,\(min(200, mLife / 2)))\\t(0,\(mLife),\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .eightBitCoinCollectBounce:
            var out: [ThematicSpark] = []
            let coin = dealt(0)
            let coinLife = Int(420 / coin.speed)
            let coinW = (18 + 6 * intensity) * coin.scale
            let from = beside(0, fontSize * 0.25)
            let to = beside(0, fontSize * 0.78 + 20 * intensity * px)
            out.append(ThematicSpark(
                window: start..<(start + coinLife), from: from, to: to, isAbove: true,
                tags: "\\bord0\\1c\(primary)\\1a&H08&\(scaleTag(coinW))\\fad(15,\(min(180, coinLife / 2)))\\t(0,\(coinLife / 3),\(stretchTag(coinW * 0.35, coinW)))\\t(\(coinLife / 3),\(coinLife * 2 / 3),\(scaleTag(coinW)))\\t(\(coinLife * 2 / 3),\(coinLife),\\1a&HFF&)",
                drawing: coin.drawing
            ))
            let n = count(2)
            for idx in 1...n {
                let d = dealt(idx)
                let side: Double = idx.isMultiple(of: 2) ? 1 : -1
                let sFrom = beside(side * 10 * px, fontSize * 0.56)
                let sTo = beside(side * (24 + 10 * d.spread) * px, fontSize * 0.74 + 14 * intensity * px)
                let sLife = Int(320 / d.speed)
                let w = (10 + 4 * intensity) * d.scale
                out.append(ThematicSpark(
                    window: (start + 60 + idx * 25)..<(start + 60 + idx * 25 + sLife), from: sFrom, to: sTo, isAbove: true,
                    tags: "\\bord0\\1c\(accent)\\1a&H10&\(scaleTag(w))\\fad(10,\(min(140, sLife / 2)))\\t(0,\(sLife),\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .pixelDitherDissolve:
            let n = count(4)
            return (0..<n).map { idx in
                let d = dealt(idx)
                let along = (Double(idx) - Double(n - 1) / 2) * max(12 * px, piece.length * 0.36)
                let rowY = (idx.isMultiple(of: 2) ? 1.0 : -1.0) * fontSize * 0.24
                let from = beside(along, rowY)
                let to = beside(along + (d.isMirrored ? -14 : 14) * d.spread * px, rowY + (18 + 14 * intensity) * d.spread * px)
                let life = Int(400 / d.speed)
                let w = (12 + 5 * intensity) * d.scale
                let tint = idx.isMultiple(of: 2) ? primary : accent
                return ThematicSpark(
                    window: (start + idx * 30)..<(start + idx * 30 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H12&\(scaleTag(w))\\fad(15,\(min(180, life / 2)))\\t(0,\(life),\(scaleTag(w * 0.6))\\1a&HFF&)",
                    drawing: d.drawing
                )
            }
        }
    }
}
