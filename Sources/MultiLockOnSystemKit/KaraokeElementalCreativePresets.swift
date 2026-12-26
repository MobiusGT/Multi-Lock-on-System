import Foundation

// MARK: - 19u 37 presets with elements, balloons, creative effects and stagecraft

extension KaraokeAnimationPreset {
    private static func element(_ title: String, _ style: KaraokeElementStyle, size: Double = 100, density: Double = 100, beats: [KaraokeBeatEffect: KaraokeEffectAmount] = [:]) -> Self {
        Self(name: title, fill: .kf, animation: KaraokeAnimation(beats: beats, signatures: [KaraokeSignatureFX(.elementalForce, [size, density], element: style)]))
    }

    private static func creative(
        _ title: String, _ kind: KaraokeSignatureFXKind, _ values: [Double] = [], option: KaraokeSignatureOption? = nil, toggle: Bool? = nil, colors: [String] = []
    ) -> Self {
        Self(name: title, fill: .kf, animation: KaraokeAnimation(signatures: [KaraokeSignatureFX(kind, values, option: option, isOn: toggle, colors: colors)]))
    }

    private static func stage(
        _ title: String, _ kind: KaraokeWholeLineTransition, together: Bool? = nil, strings: Bool? = nil, card: KaraokeCardFace? = nil, show: KaraokeStageShow? = nil, confetti: Bool? = nil
    ) -> Self {
        let transition = KaraokeLineTransitionConfig(
            entry: kind, exit: kind, durationMs: 600, balloonsPopTogether: together, balloonStrings: strings, cardFace: card, stageShow: show, encoreConfetti: confetti
        )
        return Self(name: title, fill: .kf, animation: KaraokeAnimation(choreography: KaraokeLineChoreography(entrance: nil, leadInMs: 600, leadOutMs: 600, transition: transition)))
    }

    static let elementalCreative: [KaraokePresetCategory: [Self]] = [
        .elementalForces: [
            element("Roaring Lantern Flame", .flameTongues),
            element("Cinder Drift Elegy", .cinderEmbers, beats: [.glow: .init(intensity: 0.7)]),
            element("Blue Jet Ignition", .plasmaJet),
            element("Woodblock Wave Crest", .inkWave),
            element("Rain on the Pond", .raindropRipples),
            element("Pressure Valve Splash", .hydroSplash),
            element("Thunderhead Strike", .skyBolt),
            element("Golden Crackle Surge", .goldenCrackle, beats: [.pop: .init(intensity: 0.8)]),
            element("Cyclone Ribbon Dance", .cycloneRibbons),
            element("Dandelion Wish", .dandelionDrift),
            element("Hex Frost Bloom", .hexShardFreeze),
            element("Frozen Glass Farewell", .glassShatter),
            element("Aurora Over the Fjord", .auroraVeil),
            element("Magma Seam Rising", .magmaSeam),
            element("Amethyst Geode Pop", .geodePop),
            element("Hanami Petal Tempest", .sakuraTempest),
            element("Firefly Meadow Night", .fireflyMeadow),
            element("Seraphic Halo Beam", .haloBeam),
            element("Eclipse Corona Hymn", .eclipseCorona),
            element("Torn Reality Rift", .realityRift),
        ],
        .creativeSignatures: [
            creative("Party Balloon Pop", .balloonInflatePop, option: .popAndVanish),
            creative("Balloon Color Reveal", .balloonInflatePop, [145], option: .colorReveal),
            creative("Neon Sign Buzz", .neonTubeIgnite),
            creative("Kintsugi Gold Repair", .kintsugiCrackGlow),
            creative("Connect the Stars", .constellationMap),
            creative("Night Drive Equalizer", .spectrumBars, [100, 6], toggle: true),
            creative("Green Phosphor Terminal", .terminalCursor),
            creative("Liquid Mercury Melt", .mercuryDrip),
            creative("Rubber-Hose Parade", .rubberHoseMarch),
        ],
        .stageTransitions: [
            stage("Balloon Release Finale", .balloonFloatPop),
            stage("All Balloons at Once", .balloonFloatPop, together: true, strings: false),
            stage("Departure Board Clack", .splitFlapBoard),
            stage("Origami Plane Farewell", .paperPlaneFold),
            stage("Gilded Tarot Reveal", .cardFlip, card: .tarot),
            stage("House of Cards Flip", .cardFlip, card: .playingCard),
            stage("Velvet Opening Night", .velvetCurtain, show: .velvetCurtain),
            stage("Twin Spotlight Encore", .velvetCurtain, show: .dualSpotlights, confetti: true),
        ],
    ]
}
