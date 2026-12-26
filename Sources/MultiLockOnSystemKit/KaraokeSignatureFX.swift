import Foundation

// MARK: - 19n Signature effects of fansubs

/// What a line or its syllables do in the style of the well-known fansub scripts, after section 2 of
/// `docs/reference/karaoke_signature_fx_line_to_line_transitions_reference.md`. A line can have several of them, each one once.
///
/// The guide that presses syllables down is not one of them: `KaraokeGuideMotion.pushesDown` has done that since 19l.
public enum KaraokeSignatureFXKind: String, CaseIterable, Codable, Sendable {
    // Depth and camera
    /// `\org` in the middle of the line and `\fry`: its two ends come closer in turns.
    case seesaw3D
    /// `\frx` twice around, smaller and fainter, once a syllable was sung.
    case doubleFlipVanish720
    /// `\fscx` and `\fscy` of all of the line on every syllable.
    case cameraBeatPulse
    /// `\fry` and a little depth: a syllable turns past you as it is sung.
    case carouselOrbit3D
    /// `\frx` once around, one syllable after the other.
    case dominoWaveFlip
    // Copies that leave
    case growingGlowWake
    case ghostLaunchDirectional
    /// Three colors to one side, like a fan.
    case chromaticFanSplit
    /// Copies of single letters that leave the picture.
    case detachingLetterAuras
    case spiralVortexPeel
    /// `\frx180` below each syllable.
    case mirrorFloorReflection
    case echoStrobeTrail
    // Outlines and impacts
    /// Only an outline until a syllable is sung.
    case hollowOutlineFill
    case verticalRubberStretch
    /// Down first, and then toward the viewer.
    case slingshotDipBurst
    /// A large copy turns and becomes one with the syllable.
    case rotatingMergeBackground
    /// A copy flies in, hits the dark syllable and turns away.
    case dropInCollisionExplode
    // Particles and frames
    case windSweptStardust
    /// The syllable becomes one of six kinds of mist.
    case syllableToMist
    /// Columns of light around the syllable.
    case driveParticleSurge
    /// Two bars and a crest around the whole line.
    case emblemBannerFrame
    /// Large and shaking at first, in two colors.
    case microJitterPop
    // New ones go last: `KaraokeSignatureShapes` deals the shapes of an effect by its place in this list.
    /// 19r, of the first group: `\frz` or `\frx` once around while it falls, once a syllable was sung.
    case rotateDown360
    case octagonalBarrier, prismaticWing, plasmaWings, orbitalPyramidShield, cyberJack, powerAura, seraphPlume
    case missileSwarm, timeStopGears, domainHorizon, spiritChain, cathedralMosaic, mangaImpact
    // 19u
    /// One of 32 styles of `KaraokeElementStyle`.
    case elementalForce
    /// Two breaths into a balloon, and a pop.
    case balloonInflatePop
    case neonTubeIgnite, kintsugiCrackGlow, constellationMap, spectrumBars, terminalCursor, mercuryDrip, rubberHoseMarch
}

/// The groups of the gallery.
public enum KaraokeSignatureCategory: String, CaseIterable, Sendable { case depth, ghosts, impacts, particles, iconic, creative }

/// One of several ways to do an effect. Which ones an effect has is in `KaraokeSignatureFXKind.options`.
public enum KaraokeSignatureOption: String, CaseIterable, Codable, Sendable {
    case perSyllable, steadyBeat
    case aroundX, aroundY, aroundZ
    case northEast, northWest, southEast, southWest, upAndDown, fourWays, eightWays
    case left, right, top, bottom
    case staysFilled, hollowAgain
    case vapor, sakura, frost, ember, starlight, water
    case solarDrive, crimsonDrive, transAura, ownColor
    // 19r
    case cartwheel, somersault, spiralDrift, afterLine
    case ripplePulse, barrierWall, neutralizeShatter, twinRibbons, asymmetricSurge, blazingPink, azureCyan
    case goldClassic, crimsonFury, azureGod, rose, silverInstinct
    // 19u
    case popAndVanish, colorReveal
}

/// A number of an effect, with its range.
public struct KaraokeSignatureDial: Equatable, Sendable {
    /// What it is for. The app has a name for each.
    public enum Role: String, CaseIterable, Sendable {
        case angle, beat, turns, time, size, depth, stagger, drift, distance, blur, height, radius, opacity, offset, count, width, stretch, dip, burst, anchor, sparks, wind, density, jitter
    }

    public enum Unit: Sendable { case degrees, percent, pixels, milliseconds, count }

    public var role: Role
    public var range: ClosedRange<Double>
    public var usual: Double
    public var step: Double
    public var unit: Unit
    /// Where the effect would do nothing, for effects that follow the sound.
    var rest: Double

    init(_ role: Role, _ range: ClosedRange<Double>, _ usual: Double, step: Double = 1, _ unit: Unit, rest: Double = 0) {
        (self.role, self.range, self.usual, self.step, self.unit, self.rest) = (role, range, usual, step, unit, rest)
    }

    func clamped(_ value: Double) -> Double { value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : usual }
}

extension KaraokeSignatureFXKind {
    public var category: KaraokeSignatureCategory {
        switch self {
        case .seesaw3D, .doubleFlipVanish720, .cameraBeatPulse, .carouselOrbit3D, .dominoWaveFlip, .rotateDown360: .depth
        case .growingGlowWake, .ghostLaunchDirectional, .chromaticFanSplit, .detachingLetterAuras, .spiralVortexPeel, .mirrorFloorReflection, .echoStrobeTrail: .ghosts
        case .hollowOutlineFill, .verticalRubberStretch, .slingshotDipBurst, .rotatingMergeBackground, .dropInCollisionExplode: .impacts
        case .windSweptStardust, .syllableToMist, .driveParticleSurge, .emblemBannerFrame, .microJitterPop: .particles
        case .octagonalBarrier, .prismaticWing, .plasmaWings, .orbitalPyramidShield, .cyberJack, .powerAura, .seraphPlume,
             .missileSwarm, .timeStopGears, .domainHorizon, .spiritChain, .cathedralMosaic, .mangaImpact: .iconic
        case .elementalForce, .balloonInflatePop, .neonTubeIgnite, .kintsugiCrackGlow, .constellationMap, .spectrumBars, .terminalCursor, .mercuryDrip, .rubberHoseMarch: .creative
        }
    }

    /// The first one is the usual one. Empty for an effect that has only one way.
    public var options: [KaraokeSignatureOption] {
        switch self {
        case .seesaw3D: [.perSyllable, .steadyBeat]
        case .doubleFlipVanish720, .dominoWaveFlip: [.aroundX, .aroundY]
        case .rotateDown360: [.cartwheel, .somersault, .spiralDrift, .afterLine]
        case .ghostLaunchDirectional: [.northEast, .northWest, .southEast, .southWest, .upAndDown, .fourWays, .eightWays]
        case .chromaticFanSplit, .emblemBannerFrame: [.left, .right]
        case .detachingLetterAuras: [.left, .top, .right]
        case .hollowOutlineFill: [.staysFilled, .hollowAgain]
        case .rotatingMergeBackground: [.aroundZ, .aroundY, .aroundX]
        case .dropInCollisionExplode: [.top, .left, .right, .bottom]
        case .syllableToMist: [.vapor, .sakura, .frost, .ember, .starlight, .water]
        case .driveParticleSurge: [.solarDrive, .crimsonDrive, .transAura, .ownColor]
        case .cameraBeatPulse, .carouselOrbit3D, .growingGlowWake, .spiralVortexPeel, .mirrorFloorReflection, .echoStrobeTrail, .verticalRubberStretch, .slingshotDipBurst,
             .windSweptStardust, .microJitterPop: []
        case .octagonalBarrier: [.ripplePulse, .barrierWall, .neutralizeShatter]
        case .prismaticWing: [.twinRibbons, .asymmetricSurge]
        case .plasmaWings: [.blazingPink, .azureCyan]
        case .powerAura: [.goldClassic, .crimsonFury, .azureGod, .rose, .silverInstinct]
        case .orbitalPyramidShield, .cyberJack, .seraphPlume, .missileSwarm, .timeStopGears, .domainHorizon, .spiritChain, .cathedralMosaic, .mangaImpact: []
        case .balloonInflatePop: [.popAndVanish, .colorReveal]
        case .elementalForce, .neonTubeIgnite, .kintsugiCrackGlow, .constellationMap, .spectrumBars, .terminalCursor, .mercuryDrip, .rubberHoseMarch: []
        }
    }

    public var dials: [KaraokeSignatureDial] {
        switch self {
        case .seesaw3D: [.init(.angle, 10...40, 28, .degrees), .init(.beat, 300...1_200, 500, step: 10, .milliseconds)]
        case .doubleFlipVanish720: [.init(.turns, 1...2, 2, .count), .init(.time, 200...1_000, 450, step: 50, .milliseconds)]
        case .cameraBeatPulse: [.init(.size, 103...120, 108, .percent, rest: 100)]
        case .carouselOrbit3D: [.init(.angle, 20...75, 50, step: 5, .degrees), .init(.depth, 0...40, 15, step: 5, .percent)]
        case .dominoWaveFlip: [.init(.stagger, 20...120, 50, step: 10, .milliseconds)]
        case .rotateDown360: [.init(.distance, 30...180, 96, step: 2, .pixels), .init(.time, 300...1_200, 600, step: 50, .milliseconds)]
        case .growingGlowWake: [.init(.size, 110...180, 135, step: 5, .percent, rest: 100), .init(.blur, 1...10, 6, .pixels), .init(.drift, 0...30, 10, step: 2, .pixels)]
        case .ghostLaunchDirectional: [.init(.distance, 12...80, 36, step: 2, .pixels), .init(.blur, 0...10, 3, .pixels), .init(.time, 200...1_000, 450, step: 50, .milliseconds)]
        case .chromaticFanSplit: [.init(.distance, 8...48, 24, step: 2, .pixels)]
        case .detachingLetterAuras: [.init(.stagger, 20...120, 60, step: 10, .milliseconds), .init(.jitter, 0...40, 14, step: 2, .pixels)]
        case .spiralVortexPeel: [.init(.radius, 12...70, 30, step: 2, .pixels), .init(.angle, 90...720, 360, step: 90, .degrees)]
        case .mirrorFloorReflection: [.init(.opacity, 15...70, 40, step: 5, .percent), .init(.offset, 0...30, 4, .pixels)]
        case .echoStrobeTrail: [.init(.count, 2...4, 3, .count), .init(.stagger, 20...120, 40, step: 10, .milliseconds)]
        case .hollowOutlineFill: [.init(.width, 3...8, 4, step: 0.5, .pixels)]
        case .verticalRubberStretch: [.init(.stretch, 140...240, 180, step: 5, .percent, rest: 100)]
        case .slingshotDipBurst: [.init(.dip, 4...24, 12, .pixels), .init(.burst, 150...260, 210, step: 5, .percent, rest: 100), .init(.anchor, 20...100, 65, step: 5, .percent)]
        case .rotatingMergeBackground: [.init(.size, 120...260, 180, step: 5, .percent, rest: 100)]
        case .dropInCollisionExplode: [.init(.sparks, 4...12, 8, .count)]
        case .windSweptStardust: [.init(.density, 20...100, 60, step: 5, .percent), .init(.wind, 20...120, 60, step: 5, .pixels)]
        case .syllableToMist: [.init(.density, 20...100, 60, step: 5, .percent)]
        case .driveParticleSurge: [.init(.height, 24...90, 52, step: 2, .pixels)]
        case .emblemBannerFrame: [.init(.width, 1...5, 2, step: 0.5, .pixels)]
        case .powerAura: [.init(.size, 50...160, 100, step: 5, .percent), .init(.width, 1...100, 1, .percent)]
        case .octagonalBarrier, .prismaticWing, .plasmaWings, .orbitalPyramidShield, .cyberJack, .seraphPlume,
             .missileSwarm, .timeStopGears, .domainHorizon, .spiritChain, .cathedralMosaic, .mangaImpact:
            [.init(.size, 50...160, 100, step: 5, .percent)]
        case .microJitterPop: [.init(.size, 120...200, 160, step: 5, .percent, rest: 100), .init(.jitter, 0.5...4, 1.5, step: 0.5, .pixels)]
        // How far something goes comes first, because that is what follows the sound.
        case .elementalForce: [.init(.size, 50...160, 100, step: 5, .percent), .init(.density, 30...100, 100, step: 5, .percent)]
        case .balloonInflatePop: [.init(.stretch, 120...180, 155, step: 5, .percent, rest: 100), .init(.size, 50...160, 100, step: 5, .percent)]
        case .neonTubeIgnite: [.init(.blur, 2...10, 7, step: 0.5, .pixels), .init(.size, 50...160, 100, step: 5, .percent)]
        case .kintsugiCrackGlow: [.init(.size, 50...160, 100, step: 5, .percent), .init(.width, 50...200, 100, step: 10, .percent)]
        case .spectrumBars: [.init(.size, 50...160, 100, step: 5, .percent), .init(.count, 3...6, 5, .count)]
        case .rubberHoseMarch: [.init(.height, 4...24, 13, .pixels), .init(.size, 50...160, 100, step: 5, .percent)]
        case .constellationMap, .terminalCursor, .mercuryDrip: [.init(.size, 50...160, 100, step: 5, .percent)]
        }
    }

    /// The colors that it lets you choose, in the order of its copies. An empty one follows the line.
    public var usualColors: [String] {
        switch self {
        case .chromaticFanSplit: ["#FF8C8C", "#9CFF9C", "#8CBAFF"]
        case .growingGlowWake, .ghostLaunchDirectional, .dropInCollisionExplode, .windSweptStardust, .driveParticleSurge, .emblemBannerFrame, .microJitterPop: [""]
        // An empty one is the usual one of the effect or its element, which `KaraokeSignatureFX.inks` knows.
        case .elementalForce, .kintsugiCrackGlow, .constellationMap, .spectrumBars, .mercuryDrip: ["", ""]
        case .balloonInflatePop, .neonTubeIgnite, .terminalCursor, .rubberHoseMarch: [""]
        default: []
        }
    }

    /// Whether it has something to turn on or off, and what that is without a choice.
    public var usualToggle: Bool? {
        switch self {
        // Whether it follows the sound.
        case .cameraBeatPulse, .powerAura, .plasmaWings, .mangaImpact: false
        // On the way out in place of the way in.
        case .dominoWaveFlip: false
        // Against the clock.
        case .rotateDown360: false
        // From 7 to 11 o'clock in place of 8 to 10.
        case .chromaticFanSplit: false
        // Whether a syllable gets thinner as it gets taller.
        case .verticalRubberStretch: true
        // Whether the mist goes back over what was sung, not up.
        case .syllableToMist: false
        // Whether there are beads below the line.
        case .emblemBannerFrame: true
        // Whether a tube goes on flickering, stars stay for all of the line, and the other syllables march along.
        case .neonTubeIgnite, .constellationMap, .rubberHoseMarch: true
        // Whether there is a reflection below the bars, and whether nobody sees a syllable before the cursor was there.
        case .spectrumBars, .terminalCursor: false
        default: nil
        }
    }

    /// Whether every syllable needs events of its own.
    public var splitsSyllables: Bool {
        switch self {
        case .doubleFlipVanish720, .carouselOrbit3D, .dominoWaveFlip, .rotateDown360, .hollowOutlineFill, .verticalRubberStretch, .slingshotDipBurst, .rotatingMergeBackground,
             .dropInCollisionExplode, .syllableToMist, .driveParticleSurge, .microJitterPop: true
        case .seesaw3D, .cameraBeatPulse, .growingGlowWake, .ghostLaunchDirectional, .chromaticFanSplit, .detachingLetterAuras, .spiralVortexPeel, .mirrorFloorReflection,
             .echoStrobeTrail, .windSweptStardust, .emblemBannerFrame: false
        case .octagonalBarrier, .prismaticWing, .plasmaWings, .orbitalPyramidShield, .cyberJack, .powerAura, .seraphPlume,
             .missileSwarm, .timeStopGears, .domainHorizon, .spiritChain, .cathedralMosaic, .mangaImpact: false
        case .balloonInflatePop, .neonTubeIgnite, .kintsugiCrackGlow, .terminalCursor, .mercuryDrip, .rubberHoseMarch: true
        case .elementalForce, .constellationMap, .spectrumBars: false
        }
    }

    var needsLetters: Bool { self == .detachingLetterAuras || self == .spiralVortexPeel }
    /// Whether a syllable looks different before it is sung.
    var changesNextText: Bool { self == .hollowOutlineFill || self == .dropInCollisionExplode || self == .neonTubeIgnite || self == .terminalCursor }

    /// What of it can follow the sound.
    var reactiveTarget: KaraokeAudioReactiveConfig.Target? {
        switch self {
        case .cameraBeatPulse, .carouselOrbit3D, .verticalRubberStretch, .slingshotDipBurst, .microJitterPop: .pop
        case .growingGlowWake, .ghostLaunchDirectional, .chromaticFanSplit, .echoStrobeTrail: .glow
        case .windSweptStardust, .syllableToMist, .driveParticleSurge: .particles
        case .seesaw3D, .doubleFlipVanish720, .dominoWaveFlip, .rotateDown360, .detachingLetterAuras, .spiralVortexPeel, .mirrorFloorReflection, .hollowOutlineFill, .rotatingMergeBackground,
             .dropInCollisionExplode, .emblemBannerFrame: nil
        case .octagonalBarrier, .prismaticWing, .plasmaWings, .orbitalPyramidShield, .cyberJack, .powerAura, .seraphPlume,
             .missileSwarm, .timeStopGears, .domainHorizon, .spiritChain, .cathedralMosaic, .mangaImpact: nil
        case .balloonInflatePop, .rubberHoseMarch: .pop
        case .neonTubeIgnite: .glow
        case .elementalForce, .spectrumBars: .particles
        case .kintsugiCrackGlow, .constellationMap, .terminalCursor, .mercuryDrip: nil
        }
    }
}

/// One signature effect of a line with everything that can be set. Values are always within their ranges.
public struct KaraokeSignatureFX: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let kind: KaraokeSignatureFXKind
    /// One for each of `kind.dials`.
    public private(set) var values: [Double]
    /// Nil for an effect without options.
    public private(set) var option: KaraokeSignatureOption?
    /// Does nothing for an effect without `usualToggle`.
    public var isOn: Bool
    /// `#RRGGBB`, one for each of `kind.usualColors`. An empty one follows the line.
    public private(set) var colors: [String]
    /// The crest of `emblemBannerFrame`. Nil for the usual one.
    public var icon: CompositeVectorIcon?
    /// 19u: the style of `elementalForce`. Nothing for every other effect.
    public private(set) var element: KaraokeElementStyle

    public var id: String { kind.rawValue }

    /// - Parameter values: The first ones may be enough. The others are the usual ones.
    public init(
        _ kind: KaraokeSignatureFXKind, _ values: [Double] = [], option: KaraokeSignatureOption? = nil, isOn: Bool? = nil, colors: [String] = [], icon: CompositeVectorIcon? = nil,
        element: KaraokeElementStyle = .flameTongues
    ) {
        self.kind = kind
        self.values = kind.dials.enumerated().map { place, dial in values.indices.contains(place) ? dial.clamped(values[place]) : dial.usual }
        self.option = option.flatMap { kind.options.contains($0) ? $0 : nil } ?? kind.options.first
        self.isOn = isOn ?? kind.usualToggle ?? false
        self.colors = kind.usualColors.enumerated().map { place, usual in colors.indices.contains(place) ? Self.color(colors[place], usual) : usual }
        self.icon = kind == .emblemBannerFrame ? icon : nil
        self.element = kind == .elementalForce ? element : KaraokeElementStyle.none
    }

    /// Only a color or nothing, because it is written into tags.
    private static func color(_ hex: String, _ usual: String) -> String {
        hex.isEmpty ? "" : ASSExporter.assColorCode(fromHex: hex) == nil ? usual : "#" + hex.filter(\.isHexDigit).uppercased()
    }

    public mutating func setValue(_ value: Double, at place: Int) { if values.indices.contains(place) { values[place] = kind.dials[place].clamped(value) } }
    public mutating func setOption(_ option: KaraokeSignatureOption) { if kind.options.contains(option) { self.option = option } }
    public mutating func setColor(_ hex: String, at place: Int) { if colors.indices.contains(place) { colors[place] = Self.color(hex, colors[place]) } }
    /// 19u: the colors of the last style stay only if someone chose them.
    public mutating func setElement(_ element: KaraokeElementStyle) { if kind == .elementalForce { self.element = element } }

    /// The value of a dial, or 0 when the effect has none like it.
    func value(_ role: KaraokeSignatureDial.Role) -> Double { zip(kind.dials, values).first { $0.0.role == role }?.1 ?? 0 }
    /// A color of `.ass`, or nil for the one of the line.
    func color(_ place: Int = 0) -> String? { colors.indices.contains(place) ? ASSExporter.assColorCode(fromHex: colors[place]) : nil }

    /// Whether a syllable that was sung looks different from the usual color.
    var changesSungText: Bool {
        switch kind {
        case .doubleFlipVanish720, .rotateDown360, .slingshotDipBurst, .syllableToMist, .driveParticleSurge: true
        case .hollowOutlineFill: option == .hollowAgain
        case .balloonInflatePop: option == .popAndVanish
        case .kintsugiCrackGlow, .terminalCursor: true
        default: false
        }
    }

    /// As strong as a syllable is sung. Only its first value changes, and never beyond its own slider.
    func scaled(by gain: Double) -> Self {
        guard let dial = kind.dials.first else { return self }
        var copy = self
        copy.values[0] = dial.clamped(dial.rest + (values[0] - dial.rest) * gain)
        return copy
    }

    // MARK: Storage

    private enum CodingKeys: String, CodingKey { case kind, values, option, isOn, colors, icon, element }

    /// A kind that this version does not know is an error, and the animation then goes without. Everything else has a usual value.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            try c.decode(KaraokeSignatureFXKind.self, forKey: .kind), (try? c.decodeIfPresent([Double].self, forKey: .values)) ?? [],
            option: (try? c.decodeIfPresent(String.self, forKey: .option)).flatMap(KaraokeSignatureOption.init), isOn: try? c.decodeIfPresent(Bool.self, forKey: .isOn),
            colors: (try? c.decodeIfPresent([String].self, forKey: .colors)) ?? [], icon: try? c.decodeIfPresent(CompositeVectorIcon.self, forKey: .icon),
            // A file without a style, or with one that this version does not know, draws none.
            element: (try? c.decodeIfPresent(KaraokeElementStyle.self, forKey: .element)) ?? KaraokeElementStyle.none
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        try c.encode(values, forKey: .values)
        try c.encodeIfPresent(option, forKey: .option)
        if kind.usualToggle != nil { try c.encode(isOn, forKey: .isOn) }
        if !colors.isEmpty { try c.encode(colors, forKey: .colors) }
        try c.encodeIfPresent(icon, forKey: .icon)
        if kind == .elementalForce { try c.encode(element, forKey: .element) }
    }
}

// MARK: - In an animation

extension KaraokeAnimation {
    /// The signature effect of a kind. Nil takes it away.
    public subscript(signature kind: KaraokeSignatureFXKind) -> KaraokeSignatureFX? {
        get { signatures.first { $0.kind == kind } }
        set { signatures = Self.ordered(signatures.filter { $0.kind != kind } + (newValue.map { [$0] } ?? [])) }
    }

    /// Each kind once, in the order of the gallery, so the same effects are always the same animation.
    static func ordered(_ signatures: [KaraokeSignatureFX]) -> [KaraokeSignatureFX] { KaraokeSignatureFXKind.allCases.compactMap { kind in signatures.last { $0.kind == kind } } }

    /// Those that a file has, without the ones that this version does not know.
    struct StoredSignatures: Decodable {
        private struct One: Decodable {
            var effect: KaraokeSignatureFX?
            init(from decoder: Decoder) { effect = try? KaraokeSignatureFX(from: decoder) }
        }

        var effects: [KaraokeSignatureFX]
        init(from decoder: Decoder) throws { effects = try [One](from: decoder).compactMap(\.effect) }
    }
}
