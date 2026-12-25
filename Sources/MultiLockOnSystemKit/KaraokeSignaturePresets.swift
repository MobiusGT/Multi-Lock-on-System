import Foundation

// MARK: - 19n Presets with the signature effects of fansubs

extension KaraokeAnimationPreset {
    private typealias Amount = KaraokeEffectAmount

    /// Five categories. Like the others, their names belong to nobody else.
    static let signature: [KaraokePresetCategory: [KaraokeAnimationPreset]] = [
        .signatureKinetics: signatureKinetics, .multiGhost: multiGhost, .mistAndEmblems: mistAndEmblems, .lineHandoffs: lineHandoffs, .flowingGradients: flowingGradients,
    ]

    // MARK: Short names for the parts

    private static func preset(
        _ name: String, _ mode: KaraokeFillMode, in entrances: [KaraokeLineEffect: Amount] = [:], out exits: [KaraokeLineEffect: Amount] = [:],
        _ signatures: [KaraokeSignatureFX] = [], beats: [KaraokeBeatEffect: Amount] = [:], gradient: KaraokeGradientConfig? = nil, pop: PopReturnVariant? = nil,
        stage: KaraokeLineChoreography? = nil
    ) -> KaraokeAnimationPreset {
        KaraokeAnimationPreset(name: name, fill: mode.tag, animation: KaraokeAnimation(
            entrances: entrances, exits: exits, beats: beats, fillEffect: mode.effect, gradient: gradient, popReturn: pop.map { KaraokeVariant($0) }, choreography: stage, signatures: signatures
        ))
    }

    /// A line that comes and goes with transitions, or hands over to the next one. Without either, it fades.
    private static func stage(_ transition: KaraokeLineTransitionConfig) -> KaraokeLineChoreography {
        KaraokeLineChoreography(
            leadInMs: max(KaraokeLineChoreography.usualLeadMs, transition.durationMs), leadOutMs: max(KaraokeLineChoreography.usualLeadMs, transition.durationMs), transition: transition
        )
    }

    private static func whole(_ entry: KaraokeWholeLineTransition, _ exit: KaraokeWholeLineTransition? = nil, ms: Int = KaraokeLineTransitionConfig.usualDurationMs) -> KaraokeLineChoreography {
        stage(.init(entry: entry, exit: exit ?? entry, durationMs: ms))
    }

    /// Lines that are too far from each other for it come and go with a transition.
    private static func knock(
        _ direction: KaraokeKnockOffDirection, _ physics: KaraokeKnockOffPhysics, _ alone: KaraokeWholeLineTransition, windowMs: Int = KaraokeLineTransitionConfig.usualWindowMs
    ) -> KaraokeLineChoreography {
        stage(.init(entry: alone, exit: alone, handoff: .knockOff, direction: direction, physics: physics, windowMs: windowMs))
    }

    private static func moving(_ stops: [String], _ mode: GradientMode, _ target: GradientTarget = .fill, isReversed: Bool = false, flow: Double? = nil) -> KaraokeGradientConfig {
        KaraokeGradientConfig(stops: stops, target: target, mode: mode, isReversed: isReversed, flowSeconds: flow, isMotionSynced: true)
    }

    private static let fades: [KaraokeLineEffect: Amount] = [.fade: Amount()], soft: [KaraokeLineEffect: Amount] = [.fade: Amount(speed: 0.7)], quick: [KaraokeLineEffect: Amount] = [.fade: Amount(speed: 2)]

    // MARK: Depth, outlines and impacts

    private static let signatureKinetics = [
        preset("Teeter-Totter Stage", .smoothSweep, in: fades, out: fades, [.init(.seesaw3D)]),
        preset("Metronome Seesaw", .smoothSweep, in: fades, out: fades, [.init(.seesaw3D, [16, 600], option: .steadyBeat)], beats: [.glow: Amount(intensity: 0.5)]),
        preset("Double-Flip Vanish", .instant, in: fades, out: quick, [.init(.doubleFlipVanish720)]),
        preset("Camera Kick", .smoothSweep, in: fades, out: fades, [.init(.cameraBeatPulse, [111])]),
        preset("Loudness Zoom", .smoothSweep, in: fades, out: fades, [.init(.cameraBeatPulse, [112], isOn: true)], gradient: moving(["#FFFFFF", "#FFD27A", "#FF7A59"], .vertical)),
        preset("Center-Stage Carousel", .instant, in: fades, out: fades, [.init(.carouselOrbit3D)]),
        preset("Stadium Card Wave", .smoothSweep, out: fades, [.init(.dominoWaveFlip)]),
        preset("Domino Farewell", .instant, in: fades, [.init(.dominoWaveFlip, [40], option: .aroundY, isOn: true)], pop: .crispScalePop),
        preset("Hollow Until Sung", .smoothSweep, in: fades, out: fades, [.init(.hollowOutlineFill)]),
        preset("Breath of Outline", .instant, in: soft, out: soft, [.init(.hollowOutlineFill, [3.5], option: .hollowAgain)], pop: .squashPop),
        preset("Rubber Tower", .instant, in: fades, out: fades, [.init(.verticalRubberStretch)]),
        preset("Slingshot Burst", .instant, in: fades, out: fades, [.init(.slingshotDipBurst)]),
        preset("Spin Into Place", .instant, in: fades, out: fades, [.init(.rotatingMergeBackground)]),
        preset("Meteor Drop Impact", .instant, in: fades, out: fades, [.init(.dropInCollisionExplode, [10], colors: ["#FFB36B"])]),
        preset("Micro-Jitter Spark", .instant, in: quick, out: quick, [.init(.microJitterPop, colors: ["#FFE45C"])], gradient: moving(["#FFFFFF", "#7FE8FF", "#4A7DFF"], .vertical)),
    ]

    // MARK: Copies

    private static let multiGhost = [
        preset("Growing Glow Wake", .smoothSweep, in: [.slide: Amount(), .fade: Amount()], out: fades, [.init(.growingGlowWake)]),
        preset("Diagonal Ghost Launch", .instant, in: fades, out: fades, [.init(.ghostLaunchDirectional)]),
        preset("Split Echo Lift", .instant, in: fades, out: fades, [.init(.ghostLaunchDirectional, [30, 4, 550], option: .upAndDown)], beats: [.glow: Amount(intensity: 0.6)]),
        preset("Crossfire Ghosts", .instant, in: quick, out: quick, [.init(.ghostLaunchDirectional, [40], option: .fourWays)], beats: [.flash: Amount(intensity: 0.6)]),
        preset("Eightfold Starburst", .instant, in: fades, out: fades, [.init(.ghostLaunchDirectional, [44, 5, 500], option: .eightWays)], pop: .crispScalePop),
        preset("Pastel Fan Split", .instant, in: fades, out: fades, [.init(.chromaticFanSplit)]),
        preset("Wide Fan Encore", .instant, in: fades, out: fades, [.init(.chromaticFanSplit, [28], option: .right, isOn: true)], pop: .elasticOvershoot),
        preset("Peeling Letter Auras", .smoothSweep, in: fades, out: fades, [.init(.detachingLetterAuras)]),
        preset("Ascending Letter Auras", .instant, in: soft, out: soft, [.init(.detachingLetterAuras, [80, 20], option: .top)]),
        preset("Spiral Vortex Peel", .instant, in: fades, out: fades, [.init(.spiralVortexPeel)]),
        preset("Mirror Floor", .smoothSweep, in: soft, out: soft, [.init(.mirrorFloorReflection)]),
        preset("Echo Strobe Trail", .instant, in: quick, out: quick, [.init(.echoStrobeTrail, [4, 40])], beats: [.hop: Amount(intensity: 0.7)]),
    ]

    // MARK: Particles and frames

    private static let mistAndEmblems = [
        preset("Wind-Swept Stardust", .dualLayerGlow, in: soft, out: soft, [.init(.windSweptStardust, colors: ["#FFE9A8"])]),
        preset("Vapor Dissolve", .smoothSweep, in: fades, out: fades, [.init(.syllableToMist)]),
        preset("Petal Dissolve", .smoothSweep, in: soft, out: soft, [.init(.syllableToMist, option: .sakura)], gradient: moving(["#FFFFFF", "#FFC2DA", "#FF8FB8"], .vertical)),
        preset("Frost Dissolve", .instant, in: fades, out: fades, [.init(.syllableToMist, option: .frost)], gradient: moving(["#FFFFFF", "#BDEBFF", "#6FC4FF"], .vertical)),
        preset("Ember Dissolve", .instant, in: quick, out: fades, [.init(.syllableToMist, [70], option: .ember)], gradient: moving(["#FFE9A8", "#FF9A3C", "#D9361E"], .vertical)),
        preset("Starlight Dissolve", .instant, in: soft, out: soft, [.init(.syllableToMist, option: .starlight, isOn: true)], beats: [.glow: Amount(intensity: 0.7)]),
        preset("Droplet Dissolve", .liquidFill, in: soft, out: soft, [.init(.syllableToMist, option: .water)]),
        preset("Solar Drive Surge", .instant, in: quick, out: fades, [.init(.driveParticleSurge)]),
        preset("Crimson Drive Surge", .instant, in: quick, out: fades, [.init(.driveParticleSurge, [58], option: .crimsonDrive)], beats: [.flash: Amount(intensity: 0.6)]),
        preset("Trans-Aura Surge", .smoothSweep, in: quick, out: fades, [.init(.driveParticleSurge, [48], option: .transAura)]),
        preset("Crest Banner Frame", .smoothSweep, in: fades, out: fades, [.init(.emblemBannerFrame, colors: ["#FFD27A"])]),
        preset("Crescent Emblem Rail", .smoothSweep, in: soft, out: soft, [.init(.emblemBannerFrame, [1.5], option: .right, colors: ["#C9B8FF"], icon: .crescentHalo), .init(.mirrorFloorReflection, [25, 10])]),
    ]

    // MARK: From line to line

    private static let lineHandoffs = [
        preset("Billiard Relay", .smoothSweep, stage: knock(.left, .billiardBump, .conveyorRibbon)),
        preset("Topple Relay", .smoothSweep, stage: knock(.right, .dominoTopple, .pageFlipRevolving)),
        preset("Shove-Along Relay", .instant, stage: knock(.left, .slidingPush, .conveyorRibbon, windowMs: 600)),
        preset("Ricochet Relay", .instant, stage: knock(.topRight, .springRicochet, .gravitySlamBounce)),
        preset("Tumble Knockout", .instant, stage: knock(.bottomLeft, .tumbleKnockAway, .gravitySlamBounce)),
        preset("Sideways Slash Handoff", .smoothSweep, stage: stage(.init(entry: .crossWipeCurtain, exit: .crossWipeCurtain, handoff: .slashIntoPieces, direction: .right))),
        preset("Four-Band Slash Handoff", .instant, stage: stage(.init(entry: .cinematicLetterbox, exit: .cinematicLetterbox, handoff: .slashIntoPieces, direction: .left, bands: 4, windowMs: 600))),
        preset("Conveyor Ribbon", .smoothSweep, stage: whole(.conveyorRibbon, ms: 500)),
        preset("Gravity Slam & Trapdoor", .smoothSweep, stage: whole(.gravitySlamBounce, ms: 500)),
        preset("Magnet Shatter Lock", .smoothSweep, stage: whole(.shatterReassembly, ms: 500)),
        preset("Cinema Letterbox", .smoothSweep, stage: whole(.cinematicLetterbox, ms: 500)),
        preset("Vacuum & Spark", .instant, stage: whole(.magneticVacuum, ms: 400)),
        preset("Revolving Page", .smoothSweep, stage: whole(.pageFlipRevolving, ms: 380)),
        preset("Seam of Light", .smoothSweep, stage: whole(.crossWipeCurtain, ms: 550)),
        preset("Counter-Pan Duet", .smoothSweep, stage: .init(pairedFX: .init())),
        preset("Inverted Colors Duet", .instant, stage: .init(pairedFX: .init(opposingColorInversion: true, counterPanDeltaPx: 0))),
    ]

    // MARK: Colors that move

    private static let flowingGradients = [
        preset("Flowing Aurora", .smoothSweep, in: fades, out: fades, gradient: moving(["#7CFFCB", "#5CC8FF", "#B48CFF"], .vertical, flow: 2.4)),
        preset("Upward Sunset", .smoothSweep, in: fades, out: fades, gradient: moving(["#FFE27A", "#FF8A5C", "#C2417C"], .vertical, isReversed: true)),
        preset("Diagonal Opal", .smoothSweep, in: soft, out: soft, gradient: moving(["#E8FBFF", "#C9B8FF", "#FFB8DC", "#FFF3C2"], .diagonal)),
        preset("Rolling Color Wave", .smoothSweep, in: fades, out: fades, gradient: moving(["#5CE8FF", "#6F8CFF", "#FF7AD9"], .wave, flow: 3)),
        preset("Leftward Neon Rim", .smoothSweep, in: fades, out: fades, gradient: moving(["#3CF2FF", "#FF4FD8"], .horizontalLine, .outline, isReversed: true)),
        preset("Dawn Before the Voice", .smoothSweep, in: fades, out: fades, gradient: moving(["#FFFFFF", "#FFD9B8", "#FFA6A6"], .vertical, .secondary)),
        preset("Locked Gradient Hop", .instant, in: fades, out: fades, beats: [.hop: Amount(), .pop: Amount(intensity: 0.7)], gradient: moving(["#FFF6C8", "#FFB02E", "#E8501E"], .vertical, .both)),
        preset("Clean-Spin Opal", .instant, in: fades, out: fades, beats: [.spin3D: Amount()], gradient: moving(["#F2FFFF", "#8CE0FF", "#7C6BFF"], .vertical)),
    ]
}
