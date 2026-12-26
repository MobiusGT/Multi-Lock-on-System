import Foundation

extension KaraokeAnimationPreset {
    private static func iconic(_ title: String, _ kind: KaraokeSignatureFXKind, _ option: KaraokeSignatureOption? = nil,
                               size: Double = 100, width: Double = 1, toggle: Bool = false) -> Self {
        let fx = KaraokeSignatureFX(kind, [size, width], option: option, isOn: toggle)
        return Self(name: title, fill: .kf, animation: KaraokeAnimation(signatures: [fx]))
    }

    private static func scene(
        _ title: String, _ kind: KaraokeWholeLineTransition, palette: KaraokeBeamPalette? = nil,
        emitter: KaraokeBeamEmitter? = nil, sweep: KaraokeBeamSweep? = nil, blade: KaraokeSaberColor? = nil,
        flip: Bool? = nil, horizon: Bool? = nil
    ) -> Self {
        let transition = KaraokeLineTransitionConfig(entry: kind, exit: kind, durationMs: 600,
            beamPalette: palette, emitter: emitter, sweep: sweep, saberColor: blade, mirrorSeamFlip: flip, cockpitHorizon: horizon)
        let choreography = KaraokeLineChoreography(entrance: nil, leadInMs: 600, leadOutMs: 600, transition: transition)
        return Self(name: title, fill: .kf, animation: KaraokeAnimation(choreography: choreography))
    }

    /// 20b: presets of the app that have another name now, by the one that they had. Stars and the last used ones are kept by name.
    public static let renamed = ["Silver Instinct": "Silver Surge", "Positron Cannon Sweep": "Emerald Charge Cannon Sweep"]

    static let iconicPresets: [KaraokePresetCategory: [Self]] = [
        .mechaFields: [
            iconic("Amber Ripple Pulse", .octagonalBarrier, .ripplePulse),
            iconic("Sunset Barrier Wall", .octagonalBarrier, .barrierWall),
            iconic("Amber Fault Line", .octagonalBarrier, .neutralizeShatter),
            iconic("Twin Prismatic Ribbons", .prismaticWing, .twinRibbons),
            iconic("Asymmetric Nanomachine Surge", .prismaticWing, .asymmetricSurge),
            iconic("Pink Plasma Flight", .plasmaWings, .blazingPink),
            iconic("Azure Plasma Dawn", .plasmaWings, .azureCyan, size: 115, toggle: true),
            iconic("Emerald Orbital Cage", .orbitalPyramidShield),
            iconic("Neon Jack-In", .cyberJack),
            iconic("Looping Missile Salvo", .missileSwarm),
        ],
        .auraAndInk: [
            iconic("Golden Breakthrough", .powerAura, .goldClassic),
            iconic("Crimson Fury", .powerAura, .crimsonFury, size: 120, toggle: true),
            iconic("Azure Ascension", .powerAura, .azureGod, width: 100),
            iconic("Rosefire Pulse", .powerAura, .rose, size: 90),
            iconic("Silver Surge", .powerAura, .silverInstinct, width: 100, toggle: true),
            iconic("Pearl Feather Drift", .seraphPlume),
            iconic("The Hour Stands Still", .timeStopGears),
            iconic("Monolith Horizon", .domainHorizon),
            iconic("Spirit Chain Break", .spiritChain),
            iconic("Cathedral Rose Window", .cathedralMosaic),
            iconic("Manga Speed Burst", .mangaImpact),
        ],
        .epicSweeps: [
            scene("Emerald Charge Cannon Sweep", .hyperBeamSweep, palette: .positronCannon, emitter: .cannon, sweep: .leftToRight),
            scene("Azure Wave Reversal", .hyperBeamSweep, palette: .azureWave, emitter: .chargeOrb, sweep: .rightToLeft),
            scene("Crimson Gold Clash", .hyperBeamSweep, palette: .crimsonGold, emitter: .cannon, sweep: .twinClash),
            scene("Magenta Orbital Strike", .hyperBeamSweep, palette: .magentaParticle, emitter: .chargeOrb, sweep: .orbitalDrop),
            scene("Angelic Wing Veil", .angelicWings),
            scene("Pink Plasma Cross-Cut", .saberCrossCut, blade: .pink),
            scene("Emerald Blade Seam", .saberCrossCut, blade: .emerald),
            scene("Golden Arc Slash", .saberCrossCut, blade: .gold),
            scene("Cyclone Lift", .cycloneFunnel),
            scene("Whitewater Curtain", .cascadeCurtain),
        ],
        .cinematicCuts: [
            scene("Mirror World Fracture", .mirrorShatter),
            scene("Mirror Seam Flip", .mirrorShatter, flip: true),
            scene("Cockpit Lock Sequence", .lockOnHUD, horizon: true),
            scene("Hyperspace Jump", .starfieldJump),
            scene("Halftone Panel Break", .mangaPanel),
            scene("Tracking Error 1995", .vhsTracking),
            scene("Violet Portal Jump", .dimensionalPortal),
            scene("Sumi Brush Sweep", .sumiBrush),
            scene("Ink Scroll Unroll", .scrollUnroll),
            scene("Retro Battle Shutters", .battleShutter),
        ],
    ]
}
