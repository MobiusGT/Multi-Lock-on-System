import Foundation

// MARK: - 19x 32 Curated Presets across 4 Thematic Packs (Music, Matsuri, Space/Weather, Gaming)

extension KaraokeAnimationPreset {
    /// 32 curated presets showcasing all 4 `19x` thematic bounce guide categories and all 16 thematic karaoke / impact FX.
    /// Zero presets enable `audioReactive` by default; all stay below `KaraokeEventBudget.playbackWarningThreshold` on a usual line.
    static let themedPacks: [KaraokePresetCategory: [KaraokeAnimationPreset]] = [
        .musicAndInstruments: musicPresets,
        .festivalMatsuri: matsuriPresets,
        .spaceSkyWeather: spaceWeatherPresets,
        .gamingArcadeTabletop: gamingPresets,
    ]

    private static func guideNamed(_ name: String) -> CompositeVectorIcon {
        guard let icon = CompositeVectorIcon.thematicBounceGuides.first(where: { $0.name == name }) else {
            preconditionFailure("Missing 19x guide named \(name)")
        }
        return icon
    }

    // MARK: - Music & Instruments (8)

    private static let musicPresets: [KaraokeAnimationPreset] = [
        // 1. Spinning Vinyl Record + Vinyl Groove Spin
        KaraokeAnimationPreset(
            name: "Vinyl Turntable Groove", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Spinning Vinyl Record"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, opticalHitboxEnabled: true,
                    trackKind: .dottedBreadcrumbArc, trackColorHex: "#FF5266", trackOpacity: 0.85, trackWidthPx: 3.5
                ),
                thematicFX: [KaraokeThematicFX(.vinylGrooveSpin, intensity: 1.15, density: 1.0)]
            )
        ),
        // 2. Grand Piano Key + Piano Key Press
        KaraokeAnimationPreset(
            name: "Ivory Key Sonata", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.85, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.85, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Grand Piano Key"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .musicalStaffWire, trackColorHex: "#F5E6B3", trackOpacity: 0.88, trackWidthPx: 3.2
                ),
                thematicFX: [KaraokeThematicFX(.pianoKeyPress, intensity: 1.1, density: 1.0)]
            )
        ),
        // 3. Taiko Drum + Taiko Shock-Ripple
        KaraokeAnimationPreset(
            name: "Festival Taiko Thunder", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 1.0, speed: 1.2)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Taiko Drum"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .fireSmokeExhaust, trackColorHex: "#FF6842", trackOpacity: 0.85, trackWidthPx: 4.0
                ),
                thematicFX: [KaraokeThematicFX(.taikoShockRipple, intensity: 1.2, density: 1.05)]
            )
        ),
        // 4. Electric Guitar Pick + Acoustic String Pluck Vibration
        KaraokeAnimationPreset(
            name: "Acoustic Fretboard Pluck", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.slide: KaraokeEffectAmount(intensity: 0.85, speed: 1.15)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Electric Guitar Pick"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .musicalStaffWire, trackColorHex: "#FFD15C", trackOpacity: 0.86, trackWidthPx: 3.0
                ),
                thematicFX: [KaraokeThematicFX(.acousticStringPluckVibration, intensity: 1.15, density: 1.05)]
            )
        ),
        // 5. Shamisen Bachi + Acoustic String Pluck Vibration (crimson/ivory)
        KaraokeAnimationPreset(
            name: "Shamisen Recital Strum", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.wipe: KaraokeEffectAmount(intensity: 0.95, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Shamisen Bachi"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .sumiEInkBrushstroke, trackColorHex: "#C72E3A", trackOpacity: 0.82, trackWidthPx: 3.5
                ),
                thematicFX: [KaraokeThematicFX(.acousticStringPluckVibration, intensity: 1.1, density: 1.0, primaryHex: "#FDF5E0", accentHex: "#E83E4C")]
            )
        ),
        // 6. Retro Cassette Tape + Vinyl Groove Spin (teal/coral)
        KaraokeAnimationPreset(
            name: "Lo-Fi Cassette Spin", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.blur: KaraokeEffectAmount(intensity: 0.8, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 0.95)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Retro Cassette Tape"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .glowingCometRibbon, trackColorHex: "#36B8C4", trackOpacity: 0.82, trackWidthPx: 3.5
                ),
                thematicFX: [KaraokeThematicFX(.vinylGrooveSpin, intensity: 1.0, density: 0.95, primaryHex: "#36B8C4", accentHex: "#F25C54")]
            )
        ),
        // 7. Twin Concert Glowsticks + Taiko Shock-Ripple (cyan/magenta)
        KaraokeAnimationPreset(
            name: "Concert Glowstick Encore", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.dropBounce: KaraokeEffectAmount(intensity: 0.9, speed: 1.15)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Twin Concert Glowsticks"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .neonLaserSightline, trackColorHex: "#2CE0FF", trackOpacity: 0.88, trackWidthPx: 3.6
                ),
                thematicFX: [KaraokeThematicFX(.taikoShockRipple, intensity: 1.15, density: 1.1, primaryHex: "#2CE0FF", accentHex: "#FF4FA6")]
            )
        ),
        // 8. Stage Mic + Piano Key Press (warm studio spotlight)
        KaraokeAnimationPreset(
            name: "Studio Mic Harmony", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.tracking: KaraokeEffectAmount(intensity: 0.8, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Stage Mic"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .stardustSparkleCrumbs, trackColorHex: "#FFE08A", trackOpacity: 0.85, trackWidthPx: 3.2
                ),
                thematicFX: [KaraokeThematicFX(.pianoKeyPress, intensity: 1.0, density: 1.0, primaryHex: "#FFF4D8", accentHex: "#7A8CA8")]
            )
        ),
    ]

    // MARK: - Japanese Festival / Matsuri (8)

    private static let matsuriPresets: [KaraokeAnimationPreset] = [
        // 9. Hanabi Firework Shell + Multi-Ring Hanabi Firework Burst
        KaraokeAnimationPreset(
            name: "Chrysanthemum Hanabi Sky", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.05)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Hanabi Firework Shell"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .stardustSparkleCrumbs, trackColorHex: "#FFD147", trackOpacity: 0.9, trackWidthPx: 3.8
                ),
                thematicFX: [KaraokeThematicFX(.multiRingHanabiFireworkBurst, intensity: 1.2, density: 1.05)]
            )
        ),
        // 10. Chochin Paper Lantern + Lantern Warm Sway
        KaraokeAnimationPreset(
            name: "Chochin Alley Glow", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.85, speed: 0.95)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 0.95)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Chochin Paper Lantern"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .fireSmokeExhaust, trackColorHex: "#FF9F3D", trackOpacity: 0.8, trackWidthPx: 3.4
                ),
                thematicFX: [KaraokeThematicFX(.lanternWarmSway, intensity: 1.15, density: 1.0)]
            )
        ),
        // 11. Glass Wind Chime (Furin) + Furin Chime Ripple
        KaraokeAnimationPreset(
            name: "Summer Furin Breeze", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.slide: KaraokeEffectAmount(intensity: 0.75, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 0.95)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Glass Wind Chime (Furin)"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .waterDropletWake, trackColorHex: "#8CE8FF", trackOpacity: 0.85, trackWidthPx: 3.2
                ),
                thematicFX: [KaraokeThematicFX(.furinChimeRipple, intensity: 1.15, density: 1.05)]
            )
        ),
        // 12. Goldfish (Kingyo) + Goldfish Swim Wake
        KaraokeAnimationPreset(
            name: "Kingyo Scoop Ripple", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Goldfish (Kingyo)"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .waterDropletWake, trackColorHex: "#7CE4FF", trackOpacity: 0.86, trackWidthPx: 3.5
                ),
                thematicFX: [KaraokeThematicFX(.goldfishSwimWake, intensity: 1.15, density: 1.0)]
            )
        ),
        // 13. Folding Fan (Sensu) + Multi-Ring Hanabi Firework Burst (crimson/gold)
        KaraokeAnimationPreset(
            name: "Sensu Stage Flourish", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 0.95, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Folding Fan (Sensu)"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .sakuraFeatherWake, trackColorHex: "#F7C948", trackOpacity: 0.86, trackWidthPx: 3.5
                ),
                thematicFX: [KaraokeThematicFX(.multiRingHanabiFireworkBurst, intensity: 1.1, density: 0.95, primaryHex: "#E8384A", accentHex: "#FFD447")]
            )
        ),
        // 14. Torii Crest + Lantern Warm Sway (vermilion dusk)
        KaraokeAnimationPreset(
            name: "Shrine Torii Dusk", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 0.9)],
                exits: [.blur: KaraokeEffectAmount(intensity: 0.85, speed: 0.9)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Torii Crest"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .sakuraFeatherWake, trackColorHex: "#FF8470", trackOpacity: 0.84, trackWidthPx: 3.2
                ),
                thematicFX: [KaraokeThematicFX(.lanternWarmSway, intensity: 1.1, density: 1.0, primaryHex: "#FF6842", accentHex: "#FFD04D")]
            )
        ),
        // 15. Origami Crane + Furin Chime Ripple (rose/gold)
        KaraokeAnimationPreset(
            name: "Origami Crane Wish", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.85, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.95, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Origami Crane"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .sakuraFeatherWake, trackColorHex: "#FFB8CC", trackOpacity: 0.88, trackWidthPx: 3.2
                ),
                thematicFX: [KaraokeThematicFX(.furinChimeRipple, intensity: 1.05, density: 1.0, primaryHex: "#FFB8CC", accentHex: "#FFD25A")]
            )
        ),
        // 16. Daruma Doll + Goldfish Swim Wake (scarlet festival charm)
        KaraokeAnimationPreset(
            name: "Daruma Lucky Charm", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.dropBounce: KaraokeEffectAmount(intensity: 0.9, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Daruma Doll"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .dottedBreadcrumbArc, trackColorHex: "#F4C244", trackOpacity: 0.88, trackWidthPx: 3.5
                ),
                thematicFX: [KaraokeThematicFX(.goldfishSwimWake, intensity: 1.05, density: 0.95, primaryHex: "#E8323A", accentHex: "#FFD24A")]
            )
        ),
    ]

    // MARK: - Space, Sky & Weather (8)

    private static let spaceWeatherPresets: [KaraokeAnimationPreset] = [
        // 17. Shooting Comet + Meteor Shower Diagonal Streak
        KaraokeAnimationPreset(
            name: "Perseid Meteor Slash", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.slide: KaraokeEffectAmount(intensity: 0.9, speed: 1.2)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Shooting Comet"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .glowingCometRibbon, trackColorHex: "#7EF5FF", trackOpacity: 0.9, trackWidthPx: 4.0
                ),
                thematicFX: [KaraokeThematicFX(.meteorShowerDiagonalStreak, intensity: 1.2, density: 1.1)]
            )
        ),
        // 18. Fluffy Raincloud + Rain-on-Window Streaks
        KaraokeAnimationPreset(
            name: "Glass Window Downpour", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.85, speed: 0.95)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.95, speed: 0.95)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Fluffy Raincloud"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .waterDropletWake, trackColorHex: "#76C8FF", trackOpacity: 0.88, trackWidthPx: 3.4
                ),
                thematicFX: [KaraokeThematicFX(.rainOnWindowStreaks, intensity: 1.15, density: 1.15)]
            )
        ),
        // 19. Crystal Star Compass + Aurora Curtain Shimmer
        KaraokeAnimationPreset(
            name: "Polar Aurora Curtain", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.blur: KaraokeEffectAmount(intensity: 0.85, speed: 0.9)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.95, speed: 0.9)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Crystal Star Compass"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, opticalHitboxEnabled: true,
                    trackKind: .prismaticRainbowArc, trackColorHex: "#42F5B3", trackOpacity: 0.84, trackWidthPx: 3.8
                ),
                thematicFX: [KaraokeThematicFX(.auroraCurtainShimmer, intensity: 1.2, density: 1.0)]
            )
        ),
        // 20. Crescent Moon + Orbital Moon-Phase Cycle
        KaraokeAnimationPreset(
            name: "Lunar Phase Orbit", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 0.95)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 0.95)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Crescent Moon"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .stardustSparkleCrumbs, trackColorHex: "#FFE27A", trackOpacity: 0.88, trackWidthPx: 3.4
                ),
                thematicFX: [KaraokeThematicFX(.orbitalMoonPhaseCycle, intensity: 1.15, density: 1.0)]
            )
        ),
        // 21. Ringed Saturn + Orbital Moon-Phase Cycle (amber/cyan)
        KaraokeAnimationPreset(
            name: "Saturn Ring Drift", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 0.85, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.95, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Ringed Saturn"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, opticalHitboxEnabled: true,
                    trackKind: .neonLaserSightline, trackColorHex: "#7CE8FF", trackOpacity: 0.82, trackWidthPx: 3.2
                ),
                thematicFX: [KaraokeThematicFX(.orbitalMoonPhaseCycle, intensity: 1.1, density: 1.0, primaryHex: "#F5B84C", accentHex: "#7CE8FF")]
            )
        ),
        // 22. Wagasa Paper Umbrella + Rain-on-Window Streaks (plum/sky)
        KaraokeAnimationPreset(
            name: "Wagasa Monsoon Walk", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.95, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Wagasa Paper Umbrella"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .sumiEInkBrushstroke, trackColorHex: "#CC2944", trackOpacity: 0.8, trackWidthPx: 3.2
                ),
                thematicFX: [KaraokeThematicFX(.rainOnWindowStreaks, intensity: 1.1, density: 1.05, primaryHex: "#9ED8FF", accentHex: "#FFB8CC")]
            )
        ),
        // 23. Retro UFO Saucer + Aurora Curtain Shimmer (lime/magenta)
        KaraokeAnimationPreset(
            name: "Saucer Beam Flyby", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.slide: KaraokeEffectAmount(intensity: 0.9, speed: 1.2)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Retro UFO Saucer"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .lightningTether, trackColorHex: "#64F5B8", trackOpacity: 0.86, trackWidthPx: 3.6
                ),
                thematicFX: [KaraokeThematicFX(.auroraCurtainShimmer, intensity: 1.15, density: 1.0, primaryHex: "#64F5B8", accentHex: "#FF54B8")]
            )
        ),
        // 24. Sunburst + Meteor Shower Diagonal Streak (golden flare)
        KaraokeAnimationPreset(
            name: "Sunburst Starfall", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 0.95, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Sunburst"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .glowingCometRibbon, trackColorHex: "#FFC832", trackOpacity: 0.88, trackWidthPx: 3.8
                ),
                thematicFX: [KaraokeThematicFX(.meteorShowerDiagonalStreak, intensity: 1.15, density: 1.05, primaryHex: "#FFD447", accentHex: "#FFF7CC")]
            )
        ),
    ]

    // MARK: - Gaming, Arcade & Tabletop (8)

    private static let gamingPresets: [KaraokeAnimationPreset] = [
        // 25. 20-Sided Die (D20) + RPG Critical-Hit / Combo Pop
        KaraokeAnimationPreset(
            name: "Natural Twenty Critical", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 1.0, speed: 1.2)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("20-Sided Die (D20)"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .lightningTether, trackColorHex: "#7664F2", trackOpacity: 0.88, trackWidthPx: 3.6
                ),
                thematicFX: [KaraokeThematicFX(.rpgCriticalHitComboPop, intensity: 1.2, density: 1.1)]
            )
        ),
        // 26. Treasure Chest + Golden Level-Up Light Pillar
        KaraokeAnimationPreset(
            name: "Golden Level-Up Blessing", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Treasure Chest"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .stardustSparkleCrumbs, trackColorHex: "#FFD84A", trackOpacity: 0.9, trackWidthPx: 3.8
                ),
                thematicFX: [KaraokeThematicFX(.goldenLevelUpLightPillar, intensity: 1.2, density: 1.05)]
            )
        ),
        // 27. Spinning Gold Coin + 8-Bit Coin Collect Bounce
        KaraokeAnimationPreset(
            name: "Arcade Coin Rush", fill: .k,
            animation: KaraokeAnimation(
                entrances: [.dropBounce: KaraokeEffectAmount(intensity: 0.95, speed: 1.2)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Spinning Gold Coin"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .retroPixelBreadcrumbs, trackColorHex: "#FFD43B", trackOpacity: 0.9, trackWidthPx: 3.6
                ),
                thematicFX: [KaraokeThematicFX(.eightBitCoinCollectBounce, intensity: 1.15, density: 1.05)]
            )
        ),
        // 28. Retro D-Pad + Pixel Dither Dissolve
        KaraokeAnimationPreset(
            name: "Retro Bit Dither", fill: .k,
            animation: KaraokeAnimation(
                entrances: [.slide: KaraokeEffectAmount(intensity: 0.85, speed: 1.15)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Retro D-Pad"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .retroPixelBreadcrumbs, trackColorHex: "#62F2FF", trackOpacity: 0.88, trackWidthPx: 3.5
                ),
                thematicFX: [KaraokeThematicFX(.pixelDitherDissolve, intensity: 1.15, density: 1.1)]
            )
        ),
        // 29. Pixel Broadsword + RPG Critical-Hit / Combo Pop (steel/gold)
        KaraokeAnimationPreset(
            name: "Broadsword Combo Strike", fill: .k,
            animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 1.0, speed: 1.25)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Pixel Broadsword"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .neonLaserSightline, trackColorHex: "#7CE8FF", trackOpacity: 0.86, trackWidthPx: 3.6
                ),
                thematicFX: [KaraokeThematicFX(.rpgCriticalHitComboPop, intensity: 1.15, density: 1.05, primaryHex: "#7CE8FF", accentHex: "#FFD042")]
            )
        ),
        // 30. Health Potion Flask + Golden Level-Up Light Pillar (ruby heal)
        KaraokeAnimationPreset(
            name: "Ruby Potion Surge", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Health Potion Flask"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .waterDropletWake, trackColorHex: "#FF6688", trackOpacity: 0.88, trackWidthPx: 3.4
                ),
                thematicFX: [KaraokeThematicFX(.goldenLevelUpLightPillar, intensity: 1.1, density: 1.0, primaryHex: "#F02E54", accentHex: "#FFB8CC")]
            )
        ),
        // 31. Arcade Joystick + 8-Bit Coin Collect Bounce (crimson/yellow)
        KaraokeAnimationPreset(
            name: "Joystick Bonus Stage", fill: .k,
            animation: KaraokeAnimation(
                entrances: [.dropBounce: KaraokeEffectAmount(intensity: 0.9, speed: 1.15)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Arcade Joystick"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .rollercoasterRailTrack, trackColorHex: "#FFD038", trackOpacity: 0.88, trackWidthPx: 3.6
                ),
                thematicFX: [KaraokeThematicFX(.eightBitCoinCollectBounce, intensity: 1.1, density: 1.0, primaryHex: "#E82C42", accentHex: "#FFD038")]
            )
        ),
        // 32. Red-Dragon Mahjong Tile + Pixel Dither Dissolve (jade/crimson)
        KaraokeAnimationPreset(
            name: "Red Dragon Tile Flip", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.flip3D: KaraokeEffectAmount(intensity: 0.9, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Red-Dragon Mahjong Tile"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .dottedBreadcrumbArc, trackColorHex: "#269E68", trackOpacity: 0.88, trackWidthPx: 3.5
                ),
                thematicFX: [KaraokeThematicFX(.pixelDitherDissolve, intensity: 1.1, density: 1.0, primaryHex: "#269E68", accentHex: "#D9262E")]
            )
        ),
    ]
}
