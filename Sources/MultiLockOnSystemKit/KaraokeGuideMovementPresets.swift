// 20d. Original CC0 showcases. Each keeps its icon, palette and movement independently editable.
extension KaraokeAnimationPreset {
    static let guideMovements: [KaraokeAnimationPreset] = {
        let cat = CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat" }
        let drive = KaraokeGuideTheme.mechaSciFi.icons.first { $0.name == "Solar Drive Cone" }
        let shell = KaraokeThematicGuideTheme.matsuri.icons.first { $0.name == "Hanabi Firework Shell" }
        func show(
            _ name: String, _ movement: KaraokeGuideMovement, _ icon: CompositeVectorIcon?, _ palette: String,
            track: KaraokeGuideTrackKind = .none, impact: KaraokeBounceImpactKind = .none, press: Bool = false
        ) -> KaraokeAnimationPreset {
            let guide = KaraokeGuideMotion(squashes: press, pushesDown: press, trackKind: track, trackOpacity: track == .none ? KaraokeGuideMotion.defaultTrackOpacity : 0.55,
                                           impact: .init(impact), movement: movement)
            let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: guide)
            return KaraokeAnimationPreset(name: name, fill: .kf, animation: animation,
                                           palette: KaraokeColorPalette.builtIn.first { $0.name == palette })
        }
        return [
            show("Lantern Wheel", .baselineRoll, shell, "Ember", impact: .starburstSparks),
            show("Velvet Pendulum", .ropeSwing, cat, "Violet Dream", impact: .pawStamp),
            show("Lunar Garden", .moonGravity, .luminousButterfly, "Clear Sky", track: .stardustSparkleCrumbs),
            show("Springboard Paws", .pogoDouble, .catPaw, "Sakura", press: true),
            show("Steps in the Score", .staircase, .penlight, "Gold Stage", track: .musicalStaffWire, impact: .noteBurst),
            show("Midnight Catch", .catch, cat, "Neon City"),
            show("Tandem Vault", .leapfrog, .catPaw, "Mint", track: .pawprintSteppingTrail),
            show("Petal Descent", .fallingLeaf, .luminousButterfly, "Sakura", track: .sakuraFeatherWake),
            show("Twin Winch", .wireAndGas, drive, "Monochrome", impact: .driveParticlePuff),
            show("Infinity Ribbon", .figureEightWeave, .penlight, "Violet Dream", track: .glowingCometRibbon),
            show("Alley Brake", .bikeSlide, cat, "Ember"),
            show("Spike at Noon", .quickSet, nil, "Gold Stage", impact: .shockwaveRing, press: true),
            show("Four Turns on Ice", .quadJump, shell, "Clear Sky", impact: .frostShatter),
            show("Held in Starlight", .neverQuiteLands, drive, "Violet Dream", track: .dottedBreadcrumbArc),
            show("Spark Rivals", .spinningClash, shell, "Neon City"),
            show("Sea Glass Dash", .runningOnWaves, cat, "Mint", impact: .waterSplash),
        ]
    }()
}
