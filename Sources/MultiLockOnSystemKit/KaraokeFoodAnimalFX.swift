import CoreGraphics
import Foundation

// MARK: - 19w 13 Food & Animal Karaoke / Impact FX

private typealias Art = KaraokeIconArt

/// Two thematic groups for the 13 Food & Animal Karaoke / Impact FX.
public enum KaraokeFoodAnimalFXCategory: String, CaseIterable, Codable, Sendable {
    case food
    case animals

    public var title: String {
        switch self {
        case .food: "Food FX"
        case .animals: "Animal FX"
        }
    }

    public var kinds: [KaraokeFoodAnimalFXKind] {
        KaraokeFoodAnimalFXKind.allCases.filter { $0.category == self }
    }
}

/// 13 deterministic, libass-safe Food (6) & Animal (7) karaoke impact FX wired into `KaraokeEffectVariationEngine`.
public enum KaraokeFoodAnimalFXKind: String, CaseIterable, Codable, Sendable {
    // Food FX (6)
    case aromaticSteamSizzle
    case rainbowSprinklesFrostingPop
    case bobaPearlBounceTeaSplash
    case pastryCrunchCrumbScatter
    case syrupChocolateGlazeDrip
    case spicyChiliFlameFlash
    // Animal FX (7)
    case pawPrintStampParade
    case downyFeatherBunnyFluffPoof
    case koiPondRippleGlide
    case honeycombShimmerBeeOrbit
    case playfulEarTailFlickPop
    case birdFlockOrigamiCraneAscent
    case jellyfishBioluminescentPulse

    public var category: KaraokeFoodAnimalFXCategory {
        switch self {
        case .aromaticSteamSizzle, .rainbowSprinklesFrostingPop, .bobaPearlBounceTeaSplash,
             .pastryCrunchCrumbScatter, .syrupChocolateGlazeDrip, .spicyChiliFlameFlash:
            .food
        case .pawPrintStampParade, .downyFeatherBunnyFluffPoof, .koiPondRippleGlide,
             .honeycombShimmerBeeOrbit, .playfulEarTailFlickPop, .birdFlockOrigamiCraneAscent,
             .jellyfishBioluminescentPulse:
            .animals
        }
    }

    public var title: String {
        switch self {
        case .aromaticSteamSizzle: "Aromatic Steam & Sizzle"
        case .rainbowSprinklesFrostingPop: "Rainbow Sprinkles & Frosting Pop"
        case .bobaPearlBounceTeaSplash: "Boba Pearl Bounce & Tea Splash"
        case .pastryCrunchCrumbScatter: "Pastry Crunch & Crumb Scatter"
        case .syrupChocolateGlazeDrip: "Syrup & Chocolate Glaze Drip"
        case .spicyChiliFlameFlash: "Spicy Chili Flame Flash"
        case .pawPrintStampParade: "Paw-Print Stamp Parade"
        case .downyFeatherBunnyFluffPoof: "Downy Feather & Bunny Fluff Poof"
        case .koiPondRippleGlide: "Koi Pond Ripple & Glide"
        case .honeycombShimmerBeeOrbit: "Honeycomb Shimmer & Bee Orbit"
        case .playfulEarTailFlickPop: "Playful Ear & Tail Flick Pop"
        case .birdFlockOrigamiCraneAscent: "Bird-Flock & Origami Crane Ascent"
        case .jellyfishBioluminescentPulse: "Jellyfish Bioluminescent Pulse"
        }
    }

    public var help: String {
        switch self {
        case .aromaticSteamSizzle: "Curling steam wisps rising softly above each sung syllable with crisp sizzle pops"
        case .rainbowSprinklesFrostingPop: "Pastel frosting puff behind the beat followed by spinning rainbow sprinkles"
        case .bobaPearlBounceTeaSplash: "Glossy boba pearls hopping off the beat alongside warm milk-tea splashes"
        case .pastryCrunchCrumbScatter: "Crispy golden pastry crumbs snapping outward and tumbling down"
        case .syrupChocolateGlazeDrip: "Glossy caramel or cocoa glaze droplets pooling and dripping down the letters"
        case .spicyChiliFlameFlash: "Fiery chili flame flares and bright pepper embers popping on impact"
        case .pawPrintStampParade: "Playful tilted pawprint stamps marching along every sung syllable"
        case .downyFeatherBunnyFluffPoof: "Soft cotton fluff tufts and floating downy feathers poofing softly outward"
        case .koiPondRippleGlide: "Expanding aqua pond ripples beneath gliding vermilion koi silhouettes"
        case .honeycombShimmerBeeOrbit: "Shimmering golden honeycomb hexes behind the text with orbiting honeybees"
        case .playfulEarTailFlickPop: "Perky animal ear pops and playful swishing tail flicks above the syllable"
        case .birdFlockOrigamiCraneAscent: "Folded origami cranes and birds lifting off each beat and ascending on exit"
        case .jellyfishBioluminescentPulse: "Glowing bioluminescent jellyfish bells pulsing gently with luminous motes"
        }
    }

    /// Default signature primary and accent hex colors (`#RRGGBB`) for this effect.
    public var defaultHexes: (primary: String, accent: String) {
        switch self {
        case .aromaticSteamSizzle: ("#F4F8FC", "#FFD166")
        case .rainbowSprinklesFrostingPop: ("#FF85B3", "#FFE066")
        case .bobaPearlBounceTeaSplash: ("#36221B", "#DFA978")
        case .pastryCrunchCrumbScatter: ("#E8A344", "#FFE099")
        case .syrupChocolateGlazeDrip: ("#A84E1A", "#5C2A18")
        case .spicyChiliFlameFlash: ("#F23D2E", "#FFB02E")
        case .pawPrintStampParade: ("#FF9EB8", "#FFF0F5")
        case .downyFeatherBunnyFluffPoof: ("#FFFBF7", "#FFD6E5")
        case .koiPondRippleGlide: ("#56D6E8", "#F25430")
        case .honeycombShimmerBeeOrbit: ("#FFC838", "#2B241E")
        case .playfulEarTailFlickPop: ("#242838", "#FFBA2E")
        case .birdFlockOrigamiCraneAscent: ("#E8F4FF", "#9ED9FF")
        case .jellyfishBioluminescentPulse: ("#48E5FF", "#C47AFF")
        }
    }

    var canMirror: Bool { true }

    var maxTilt: Double {
        switch self {
        case .syrupChocolateGlazeDrip, .aromaticSteamSizzle, .jellyfishBioluminescentPulse: 8
        case .spicyChiliFlameFlash, .playfulEarTailFlickPop, .honeycombShimmerBeeOrbit: 14
        default: 22
        }
    }

    /// Variation key used inside `KaraokeEffectVariationEngine`.
    public var variationKey: String { "foodAnimalFX.\(rawValue)" }

    /// 3–4 original CC0 `\p1` silhouettes for deterministic, zero-adjacent-repeat dealing via `KaraokeEffectVariationEngine`.
    public var silhouetteDeck: [String] { FoodAnimalFXDecks.all[self] ?? [] }
}

/// Configured Food or Animal impact FX entry on `KaraokeAnimation`.
public struct KaraokeFoodAnimalFX: Codable, Equatable, Hashable, Sendable {
    public var kind: KaraokeFoodAnimalFXKind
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
        _ kind: KaraokeFoodAnimalFXKind, intensity: Double = 1.0, density: Double = 1.0, primaryHex: String = "", accentHex: String = ""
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
        let kind = try c.decode(KaraokeFoodAnimalFXKind.self, forKey: .kind)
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
    /// Get or set one Food or Animal FX on this animation. Nil removes it.
    public subscript(foodAnimal kind: KaraokeFoodAnimalFXKind) -> KaraokeFoodAnimalFX? {
        get { foodAnimalFX.first { $0.kind == kind } }
        set { foodAnimalFX = Self.orderedFoodAnimal(foodAnimalFX.filter { $0.kind != kind } + (newValue.map { [$0] } ?? [])) }
    }

    static func orderedFoodAnimal(_ effects: [KaraokeFoodAnimalFX]) -> [KaraokeFoodAnimalFX] {
        KaraokeFoodAnimalFXKind.allCases.compactMap { kind in effects.last { $0.kind == kind } }
    }

    /// Forgiving decoder so unknown future FX kinds are ignored without invalidating the animation.
    struct StoredFoodAnimalFX: Decodable {
        private struct One: Decodable {
            var effect: KaraokeFoodAnimalFX?
            init(from decoder: Decoder) { effect = try? KaraokeFoodAnimalFX(from: decoder) }
        }

        var effects: [KaraokeFoodAnimalFX]
        init(from decoder: Decoder) throws { effects = try [One](from: decoder).compactMap(\.effect) }
    }
}

// MARK: - 13 CC0 Silhouette Decks (3–4 distinct variants each)

private enum FoodAnimalFXDecks {
    static let all: [KaraokeFoodAnimalFXKind: [String]] = Dictionary(uniqueKeysWithValues: KaraokeFoodAnimalFXKind.allCases.map { kind in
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

    private static func raw(_ kind: KaraokeFoodAnimalFXKind) -> [[Art.Contour]] {
        switch kind {
        case .aromaticSteamSizzle:
            return [
                [Art.soft([(-24, 90), (8, 34), (-22, -26), (12, -90), (34, -82), (4, -24), (34, 36), (2, 92)])],
                [Art.soft([(-34, 86), (-8, 22), (24, -18), (-10, -88), (12, -92), (46, -16), (14, 28), (-10, 90)])],
                [Art.soft([(-18, 92), (16, 44), (-14, -4), (20, -56), (-6, -92), (16, -92), (42, -52), (12, 0), (42, 46), (10, 94)])],
                [Art.disc(-28, 32, 34), Art.disc(16, -8, 42), Art.disc(-8, -56, 30)],
            ]
        case .rainbowSprinklesFrostingPop:
            return [
                [Art.capsule(0, -86, 86, 30)],
                [Art.oval(0, 0, 32, 84, 24)],
                [Art.slab(0, 0, 28, 76, 24)],
                [Art.star(5, 86, 42)],
            ]
        case .bobaPearlBounceTeaSplash:
            return [
                [Art.disc(0, 0, 88), Art.disc(-26, -28, 20, isHole: true)],
                [Art.oval(0, 6, 82, 72, 0), Art.disc(-22, -20, 16, isHole: true)],
                [Art.drop(180, -84, 84, 52)],
                [Art.disc(0, 12, 76), Art.disc(56, -56, 24)],
            ]
        case .pastryCrunchCrumbScatter:
            return [
                [Art.poly([(-82, -24), (-10, -86), (86, -30), (54, 72), (-46, 82)])],
                [Art.poly([(-74, -52), (42, -80), (84, 18), (14, 86), (-80, 34)])],
                [Art.poly([(-86, 12), (-24, -76), (68, -42), (76, 48), (-18, 84)])],
                [Art.poly([(-62, -68), (58, -54), (86, 38), (-34, 80)])],
            ]
        case .syrupChocolateGlazeDrip:
            return [
                [Art.soft([(-52, -88), (52, -88), (38, 12), (42, 64), (0, 94), (-42, 64), (-38, 12)])],
                [Art.drop(180, -90, 90, 56)],
                [Art.soft([(-40, -92), (40, -92), (24, -6), (50, 58), (0, 94), (-50, 58), (-24, -6)])],
                [Art.disc(0, 24, 62), Art.oval(0, -48, 24, 48, 0)],
            ]
        case .spicyChiliFlameFlash:
            return [
                [Art.flame(92, 62)],
                [Art.soft([(44, -92), (76, -34), (58, 48), (-24, 90), (-74, 52), (-40, 2), (4, -36)])],
                [Art.flame(86, 48), Art.flame(52, 28, y: 24)],
                [Art.soft([(-10, -92), (56, -24), (72, 46), (0, 92), (-68, 44), (-54, -28)])],
            ]
        case .pawPrintStampParade:
            return [
                Art.paw(0),
                Art.paw(4),
                [Art.oval(0, 32, 46, 36, 0), Art.disc(-56, -12, 20), Art.disc(-20, -44, 22), Art.disc(20, -44, 22), Art.disc(56, -12, 20)],
                [Art.oval(0, 28, 48, 38, -8), Art.oval(-54, -14, 16, 22, -20), Art.oval(-18, -46, 17, 24, -6), Art.oval(22, -44, 17, 24, 10), Art.oval(58, -10, 16, 22, 24)],
            ]
        case .downyFeatherBunnyFluffPoof:
            return [
                [Art.disc(-30, 14, 48), Art.disc(28, 10, 48), Art.disc(0, -28, 46), Art.disc(0, 36, 42)],
                [Art.soft([(-14, -92), (46, -42), (52, 26), (12, 86), (-6, 92), (-44, 34), (-38, -38)])],
                [Art.soft([(20, -92), (56, -24), (36, 46), (-22, 90), (-42, 40), (-30, -30)])],
                [Art.blob([74, 52, 82, 56, 78, 50, 84, 54])],
            ]
        case .koiPondRippleGlide:
            return [
                [Art.soft([(-86, 0), (-38, -42), (32, -28), (88, -50), (68, 0), (88, 50), (32, 28), (-38, 42)])],
                [Art.soft([(-84, -10), (-32, -46), (34, -20), (88, -38), (70, 12), (82, 54), (24, 32), (-36, 34)])],
                [Art.soft([(-84, 10), (-34, -34), (24, -32), (82, -54), (70, -12), (88, 38), (34, 20), (-32, 46)])],
                Art.ring(88, 18),
            ]
        case .honeycombShimmerBeeOrbit:
            return [
                Art.frame(6, 92, 66),
                [Art.poly((0..<6).map { Art.point(88, Double($0) * 60 + 30) })],
                [Art.oval(0, 14, 62, 44, 0), Art.oval(-24, -40, 26, 20, -26), Art.oval(24, -40, 26, 20, 26)],
                [Art.oval(0, 12, 58, 40, -12), Art.oval(-18, -42, 28, 18, -16), Art.oval(26, -38, 24, 18, 28)],
            ]
        case .playfulEarTailFlickPop:
            return [
                Art.both([(18, 42), (56, -86), (86, 42)]),
                [Art.soft([(-72, 68), (-28, 38), (12, -26), (56, -84), (82, -62), (44, 2), (6, 62), (-52, 88)])],
                Art.both([(12, 50), (48, -86), (78, 22), (46, 56)]),
                [Art.soft([(-64, 72), (-44, 8), (8, -56), (72, -78), (84, -44), (32, -16), (-12, 40), (-34, 86)])],
            ]
        case .birdFlockOrigamiCraneAscent:
            return [
                [Art.poly([(-92, -18), (-18, -14), (8, -82), (24, -10), (92, -26), (34, 22), (56, 78), (0, 32), (-58, 72), (-30, 18)])],
                [Art.poly([(-92, 16), (-18, -28), (14, -74), (36, -12), (92, 12), (26, 28), (4, 80), (-24, 22)])],
                [Art.poly([(-88, -36), (-14, -8), (22, -78), (30, -4), (92, -42), (38, 28), (0, 74), (-34, 24)])],
                [Art.poly([(-90, 0), (-26, -48), (12, -16), (62, -66), (92, -12), (28, 26), (-16, 68), (-34, 16)])],
            ]
        case .jellyfishBioluminescentPulse:
            return [
                [Art.dome(-86, 12, 74), Art.bar(-44, 12, -52, 84, 7), Art.bar(0, 12, 6, 92, 7), Art.bar(44, 12, 52, 84, 7)],
                [Art.dome(-80, 16, 68), Art.bar(-36, 16, -24, 88, 7), Art.bar(0, 16, -8, 92, 7), Art.bar(36, 16, 48, 86, 7)],
                [Art.dome(-88, 6, 78), Art.bar(-48, 6, -60, 80, 6), Art.bar(-16, 6, -8, 90, 6), Art.bar(16, 6, 24, 90, 6), Art.bar(48, 6, 60, 80, 6)],
                [Art.dome(-76, 14, 64), Art.disc(-22, -32, 12, isHole: true), Art.disc(22, -28, 10, isHole: true), Art.bar(-24, 14, -32, 86, 7), Art.bar(24, 14, 32, 86, 7)],
            ]
        }
    }
}

// MARK: - KaraokeLineAnimator emission (100% libass-safe, up to `KaraokeEventBudget.hardEventCeiling` events a line)

extension KaraokeLineAnimator {
    private struct ThemedSpark {
        var window: Range<Int>
        var from: CGPoint
        var to: CGPoint
        /// Above the others of its syllable. All of them are below the text.
        var isAbove: Bool
        var tags: String
        var drawing: String
    }

    /// Emits Food & Animal FX events (`below` text and `above` text), strictly capped to `limit` and compliant with `PlayerRules`.
    func foodAnimalFXEvents(
        _ pieces: [KaraokeLineLayout.Piece], rows: [CGRect], look: Look, limit: Int
    ) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        guard !animation.foodAnimalFX.isEmpty, look.colors != nil, limit > 0 else { return ([], []) }
        let sung = pieces.filter { $0.endCs > $0.startCs }
        guard !sung.isEmpty else { return ([], []) }

        let engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0)
        let cap = min(limit, particleLimit)
        let lastIndex = sung.count - 1

        let groups: [[ThemedSpark]] = sung.enumerated().map { number, piece in
            let ownFX = reacting(to: piece).animation.foodAnimalFX
            return KaraokeEventBudget.fairly(ownFX.map { fx in
                emitFoodAnimalSparks(fx, piece: piece, number: number, isLast: number == lastIndex, engine: engine)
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

    private func emitFoodAnimalSparks(
        _ fx: KaraokeFoodAnimalFX, piece: KaraokeLineLayout.Piece, number: Int, isLast: Bool, engine: KaraokeEffectVariationEngine
    ) -> [ThemedSpark] {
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
        func beside(_ along: Double, _ away: Double) -> CGPoint {
            isVertical ? CGPoint(x: center.x + away, y: center.y + along) : CGPoint(x: center.x + along, y: center.y - away)
        }
        func count(_ base: Double) -> Int { max(1, min(6, Int((base * density).rounded()))) }

        switch fx.kind {
        case .aromaticSteamSizzle:
            var out: [ThemedSpark] = []
            let n = count(3)
            for idx in 0..<n {
                let d = dealt(idx)
                let offsetAlong = (Double(idx) - Double(n - 1) / 2) * max(12 * px, piece.length * 0.34)
                let from = beside(offsetAlong, fontSize * 0.32)
                let to = beside(offsetAlong + (d.isMirrored ? -10 : 10) * px * d.spread, fontSize * 0.32 + (36 + 18 * intensity) * px * d.spread)
                let life = Int(Double(520 + idx * 70) / d.speed)
                let w = (16 + 10 * intensity) * d.scale
                out.append(ThemedSpark(
                    window: (start + idx * 40)..<(start + idx * 40 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(primary)\\1a&H60&\(Self.blurTag(4.2 * px))\(d.turn)\(scaleTag(w * 0.7))\\fad(70,\(min(260, life / 2)))\\t(0,\(life),\(scaleTag(w * 1.45))\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            // Crisp golden sizzle pop near baseline.
            let sparkDraw = engine.draw(.glints, syllable: number, particle: n)
            let sizzleFrom = beside((sparkDraw.isMirrored ? -1 : 1) * piece.length * 0.28, -fontSize * 0.18)
            let sizzleTo = beside((sparkDraw.isMirrored ? -1.4 : 1.4) * piece.length * 0.36, fontSize * 0.16)
            out.append(ThemedSpark(
                window: start..<(start + 240), from: sizzleFrom, to: sizzleTo, isAbove: true,
                tags: "\\bord0\\1c\(accent)\\1a&H10&\(Self.blurTag(0.8 * px))\(sparkDraw.turn)\(scaleTag(11 * intensity * sparkDraw.scale))\\t(0,240,\\1a&HFF&\(scaleTag(4 * intensity)))",
                drawing: sparkDraw.drawing
            ))
            return out

        case .rainbowSprinklesFrostingPop:
            let rainbow = [primary, accent, ASSExporter.assColorCode(fromHex: "#6CE8FF") ?? accent, ASSExporter.assColorCode(fromHex: "#7CF29C") ?? primary, ASSExporter.assColorCode(fromHex: "#C78BFF") ?? primary]
            var out: [ThemedSpark] = []
            // Soft pastel frosting puff behind the syllable.
            let puff = engine.draw(.puffs, syllable: number, particle: 0)
            let puffSize = max(fontSize * 0.72, piece.length * 0.75) / px * intensity * 0.85
            out.append(ThemedSpark(
                window: start..<(start + 320), from: center, to: center, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H78&\(Self.blurTag(4.5 * px))\(scaleTag(puffSize * 0.6))\\t(0,120,\(scaleTag(puffSize)))\\t(120,320,\\1a&HFF&)",
                drawing: puff.drawing
            ))
            // Spinning rainbow sprinkles.
            let n = count(4)
            for idx in 0..<n {
                let d = dealt(idx)
                let angle = (Double(idx) / Double(max(1, n)) * 2 - 1) * 1.15
                let reach = (24 + 18 * intensity) * d.spread * px
                let to = CGPoint(x: center.x + sin(angle) * reach, y: center.y - cos(angle) * reach * 0.7 + 12 * px)
                let life = Int(420 / d.speed)
                let w = (10 + 5 * intensity) * d.scale
                let tint = rainbow[(number + idx) % rainbow.count]
                let spin = d.isMirrored ? -180.0 : 180.0
                out.append(ThemedSpark(
                    window: start..<(start + life), from: center, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H10&\(Self.blurTag(0.4 * px))\(d.turn)\(scaleTag(w))\\fad(20,\(min(180, life / 2)))\\t(0,\(life),\\frz\(Self.pixels(d.tilt + spin))\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .bobaPearlBounceTeaSplash:
            var out: [ThemedSpark] = []
            let n = count(3)
            for idx in 0..<n {
                let d = dealt(idx)
                let isTea = idx == n - 1 && n >= 2
                let side: Double = idx.isMultiple(of: 2) ? -1 : 1
                let from = beside(side * (6 + Double(idx) * 8) * px, 0)
                let to = beside(side * (16 + 14 * d.spread) * px, (isTea ? 26 : 32) * intensity * d.spread * px)
                let life = Int(380 / d.speed)
                let w = (isTea ? 14 : 11 + 4 * intensity) * d.scale
                out.append(ThemedSpark(
                    window: (start + idx * 30)..<(start + idx * 30 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(isTea ? accent : primary)\\1a&H15&\(Self.blurTag(0.4 * px))\(d.turn)\(scaleTag(w * 1.15))\\fad(20,\(min(180, life / 2)))\\t(0,\(life / 2),\(scaleTag(w)))\\t(\(life / 2),\(life),\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .pastryCrunchCrumbScatter:
            let n = count(4)
            return (0..<n).map { idx in
                let d = dealt(idx)
                let spreadAngle = (Double(idx) / Double(max(1, n)) - 0.5) * 2.4
                let reach = (22 + 16 * intensity) * d.spread * px
                let from = beside(sin(spreadAngle) * piece.length * 0.25, 0)
                let to = CGPoint(x: from.x + sin(spreadAngle) * reach, y: from.y + (18 + 14 * intensity) * d.spread * px)
                let life = Int(400 / d.speed)
                let w = (9 + 5 * intensity) * d.scale
                let tint = idx.isMultiple(of: 2) ? primary : accent
                return ThemedSpark(
                    window: start..<(start + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H10&\(d.turn)\(scaleTag(w))\\fad(15,\(min(170, life / 2)))\\t(0,\(life),\\frz\(Self.pixels(d.tilt + (d.isMirrored ? -200 : 200)))\\1a&HFF&)",
                    drawing: d.drawing
                )
            }

        case .syrupChocolateGlazeDrip:
            let n = count(3)
            return (0..<n).map { idx in
                let d = dealt(idx)
                let along = (Double(idx) - Double(n - 1) / 2) * max(10 * px, piece.length * 0.35)
                let from = beside(along, fontSize * 0.28)
                let to = beside(along, -fontSize * 0.38 - 14 * intensity * d.spread * px)
                let life = Int(max(Double(length), 460) / d.speed)
                let w = (11 + 5 * intensity) * d.scale
                let tint = idx.isMultiple(of: 2) ? primary : accent
                return ThemedSpark(
                    window: (start + idx * 35)..<(start + idx * 35 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H22&\(Self.blurTag(0.6 * px))\(d.turn)\(scaleTag(w))\\fad(40,\(min(220, life / 2)))\\t(0,\(life),\\fscy\(Self.pixels(w * 0.72 * px))\\1a&HFF&)",
                    drawing: d.drawing
                )
            }

        case .spicyChiliFlameFlash:
            let n = count(3)
            return (0..<n).map { idx in
                let d = dealt(idx)
                let along = (Double(idx) - Double(n - 1) / 2) * max(10 * px, piece.length * 0.32)
                let from = beside(along, -fontSize * 0.08)
                let to = beside(along + (d.isMirrored ? -8 : 8) * px, fontSize * 0.45 + 18 * intensity * d.spread * px)
                let life = Int(320 / d.speed)
                let w = (16 + 10 * intensity) * d.scale
                let tint = idx == 0 ? primary : accent
                return ThemedSpark(
                    window: (start + idx * 25)..<(start + idx * 25 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H12&\(Self.blurTag(2.2 * px))\(d.turn)\(scaleTag(w * 0.75))\\fad(15,\(min(160, life / 2)))\\t(0,\(life / 2),\(scaleTag(w * 1.25)))\\t(\(life / 2),\(life),\(scaleTag(w * 0.5))\\1a&HFF&)",
                    drawing: d.drawing
                )
            }

        case .pawPrintStampParade:
            let n = count(2)
            return (0..<n).map { idx in
                let d = dealt(idx)
                let side: Double = (number + idx).isMultiple(of: 2) ? 1 : -1
                let pos = beside((Double(idx) - Double(n - 1) / 2) * max(14 * px, piece.length * 0.4), side * (fontSize * 0.48 + 8 * px))
                let life = Int(460 / d.speed)
                let w = (15 + 6 * intensity) * d.scale
                let tint = idx.isMultiple(of: 2) ? primary : accent
                return ThemedSpark(
                    window: (start + idx * 60)..<(start + idx * 60 + life), from: pos, to: pos, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H18&\(Self.blurTag(0.4 * px))\(d.turn)\(scaleTag(w * 1.35))\\fad(25,\(min(220, life / 2)))\\t(0,90,\(scaleTag(w)))\\t(\(max(100, life / 2)),\(life),\\1a&HFF&)",
                    drawing: d.drawing
                )
            }

        case .downyFeatherBunnyFluffPoof:
            let n = count(4)
            return (0..<n).map { idx in
                let d = dealt(idx)
                let angle = (Double(idx) / Double(max(1, n)) * 2 - 1) * 1.3
                let reach = (24 + 16 * intensity) * d.spread * px
                let from = beside(sin(angle) * piece.length * 0.2, 0)
                let to = CGPoint(x: from.x + sin(angle) * reach, y: from.y - cos(angle) * reach * 0.55 - 8 * px)
                let life = Int(520 / d.speed)
                let w = (14 + 7 * intensity) * d.scale
                let tint = idx.isMultiple(of: 2) ? primary : accent
                return ThemedSpark(
                    window: (start + idx * 30)..<(start + idx * 30 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H28&\(Self.blurTag(1.4 * px))\(d.turn)\(scaleTag(w * 0.7))\\fad(40,\(min(240, life / 2)))\\t(0,\(life),\(scaleTag(w * 1.25))\\frz\(Self.pixels(d.tilt + (d.isMirrored ? -75 : 75)))\\1a&HFF&)",
                    drawing: d.drawing
                )
            }

        case .koiPondRippleGlide:
            var out: [ThemedSpark] = []
            // Expanding aqua ripple ring behind syllable.
            let ringDraw = deck.last ?? dealt(0).drawing
            let ringStart = max(fontSize * 0.45, piece.length * 0.4) / px * intensity
            out.append(ThemedSpark(
                window: start..<(start + 460), from: center, to: center, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H55&\(Self.blurTag(1.6 * px))\(scaleTag(ringStart * 0.7))\\fad(30,220)\\t(0,460,\(scaleTag(ringStart * 1.85))\\1a&HFF&)",
                drawing: ringDraw
            ))
            // Gliding koi silhouette(s) arcing gently past the syllable.
            let koiDeck = Array(deck.prefix(max(1, deck.count - 1)))
            let n = count(2)
            for idx in 0..<n {
                let d = engine.draw(key: "\(fx.kind.variationKey).koi", drawings: koiDeck, canMirror: true, maxTilt: 14, syllable: number, particle: idx)
                let dir: Double = d.isMirrored ? -1 : 1
                let from = beside(-dir * (16 + 8 * d.spread) * px, (idx == 0 ? 1 : -1) * fontSize * 0.42)
                let to = beside(dir * (24 + 14 * d.spread) * px, (idx == 0 ? 1.2 : -0.8) * fontSize * 0.42)
                let life = Int(500 / d.speed)
                let w = (18 + 6 * intensity) * d.scale
                out.append(ThemedSpark(
                    window: (start + idx * 45)..<(start + idx * 45 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(accent)\\1a&H20&\(Self.blurTag(0.5 * px))\(d.turn)\(scaleTag(w))\\fad(50,\(min(220, life / 2)))\\t(0,\(life),\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .honeycombShimmerBeeOrbit:
            var out: [ThemedSpark] = []
            let hexDeck = Array(deck.prefix(2))
            let beeDeck = Array(deck.dropFirst(2))
            // Shimmering honeycomb hexes behind the syllable.
            let hexDraw = engine.draw(key: "\(fx.kind.variationKey).hex", drawings: hexDeck, canMirror: false, maxTilt: 0, syllable: number, particle: 0)
            let hexSize = max(fontSize * 0.62, piece.length * 0.6) / px * intensity
            out.append(ThemedSpark(
                window: start..<(start + 420), from: center, to: center, isAbove: false,
                tags: "\\bord0\\1c\(primary)\\1a&H65&\(Self.blurTag(1.2 * px))\(scaleTag(hexSize * 0.8))\\fad(35,200)\\t(0,180,\(scaleTag(hexSize)))\\t(180,420,\\1a&HFF&)",
                drawing: hexDraw.drawing
            ))
            // Orbiting honeybees darting around the syllable.
            let n = count(2)
            for idx in 0..<n {
                let d = engine.draw(key: "\(fx.kind.variationKey).bee", drawings: beeDeck.isEmpty ? deck : beeDeck, canMirror: true, maxTilt: 16, syllable: number, particle: idx)
                let side: Double = idx.isMultiple(of: 2) ? 1 : -1
                let from = beside(-side * piece.length * 0.45, fontSize * 0.34)
                let to = beside(side * (piece.length * 0.55 + 14 * d.spread * px), fontSize * 0.52 + 8 * px)
                let life = Int(420 / d.speed)
                let w = (13 + 5 * intensity) * d.scale
                out.append(ThemedSpark(
                    window: (start + idx * 50)..<(start + idx * 50 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(idx == 0 ? primary : accent)\\1a&H10&\(d.turn)\(scaleTag(w))\\fad(30,\(min(180, life / 2)))\\t(0,\(life),\\1a&HFF&)",
                    drawing: d.drawing
                ))
            }
            return out

        case .playfulEarTailFlickPop:
            let d = dealt(0)
            let isEar = d.variant.isMultiple(of: 2)
            let pos = beside(0, isEar ? fontSize * 0.56 : -fontSize * 0.44)
            let life = Int(380 / d.speed)
            let w = (20 + 8 * intensity) * d.scale
            let flick = d.isMirrored ? -22.0 : 22.0
            let tint = isEar ? primary : accent
            return [
                ThemedSpark(
                    window: start..<(start + life), from: pos, to: pos, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H12&\(Self.blurTag(0.5 * px))\(d.turn)\(scaleTag(w * 0.65))\\fad(20,\(min(160, life / 2)))\\t(0,90,\(scaleTag(w * 1.15))\\frz\(Self.pixels(d.tilt + flick)))\\t(90,\(life),\(scaleTag(w * 0.9))\\frz\(Self.pixels(d.tilt - flick * 0.4))\\1a&HFF&)",
                    drawing: d.drawing
                ),
            ]

        case .birdFlockOrigamiCraneAscent:
            let baseCount = isLast ? count(4) : count(2)
            return (0..<baseCount).map { idx in
                let d = dealt(idx)
                let along = (Double(idx) - Double(baseCount - 1) / 2) * max(14 * px, piece.length * 0.45)
                let from = beside(along, fontSize * 0.25)
                let liftX = (d.isMirrored ? -1.0 : 1.0) * (24 + 18 * d.spread + (isLast ? 18 : 0)) * px
                let liftY = (34 + 22 * intensity + (isLast ? 20 : 0)) * d.spread * px
                let to = beside(along + liftX, fontSize * 0.25 + liftY)
                let life = Int((isLast ? 620.0 : 460.0) / d.speed)
                let w = (15 + 6 * intensity) * d.scale
                let tint = idx.isMultiple(of: 2) ? primary : accent
                return ThemedSpark(
                    window: (start + idx * 45)..<(start + idx * 45 + life), from: from, to: to, isAbove: true,
                    tags: "\\bord0\\1c\(tint)\\1a&H15&\(Self.blurTag(0.6 * px))\(d.turn)\(scaleTag(w * 0.75))\\fad(35,\(min(240, life / 2)))\\t(0,\(life),\(scaleTag(w * 1.15))\\frz\(Self.pixels(d.tilt + (d.isMirrored ? -24 : 24)))\\1a&HFF&)",
                    drawing: d.drawing
                )
            }

        case .jellyfishBioluminescentPulse:
            let audioBoost = 0.85 + 0.55 * level(of: piece).loudness
            let n = count(2)
            return (0..<n).map { idx in
                let d = dealt(idx)
                let side: Double = idx.isMultiple(of: 2) ? -1 : 1
                let from = beside(side * piece.length * 0.32, fontSize * 0.16)
                let to = beside(side * (piece.length * 0.36 + 6 * px), fontSize * 0.58 + 20 * intensity * audioBoost * px)
                let life = Int(540 / d.speed)
                let w = (18 + 7 * intensity * audioBoost) * d.scale
                let tint = idx.isMultiple(of: 2) ? primary : accent
                return ThemedSpark(
                    window: (start + idx * 40)..<(start + idx * 40 + life), from: from, to: to, isAbove: idx == 0,
                    tags: "\\bord0\\1c\(tint)\\1a&H38&\(Self.blurTag(3.2 * px))\(d.turn)\(scaleTag(w * 0.85))\\fad(45,\(min(240, life / 2)))\\t(0,\(life / 2),\(scaleTag(w * 1.25))\\1a&H18&)\\t(\(life / 2),\(life),\(scaleTag(w * 0.95))\\1a&HFF&)",
                    drawing: d.drawing
                )
            }
        }
    }
}
