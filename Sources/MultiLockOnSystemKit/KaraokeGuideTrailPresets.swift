// 20g. Original CC0 showcases of the 80 Bounce Guide Trails (R1–R80). Zero audioReactive by default.
extension KaraokeAnimationPreset {
    static let guideTrails: [KaraokeAnimationPreset] = {
        let cat = CompositeVectorIcon.animalBounceGuides.first { $0.name == "Black Cat" }
        let drive = KaraokeGuideTheme.mechaSciFi.icons.first { $0.name == "Solar Drive Cone" }
        let shell = KaraokeThematicGuideTheme.matsuri.icons.first { $0.name == "Hanabi Firework Shell" }
        let sky = CompositeVectorIcon.spaceWeatherBounceGuides.first
        let arcade = CompositeVectorIcon.gamingBounceGuides.first
        func showcase(
            _ name: String, _ track: KaraokeGuideTrackKind, _ icon: CompositeVectorIcon?, _ palette: String,
            movement: KaraokeGuideMovement = .classicHop, strokePx: Double = 3.5, opacity: Double = 0.88,
            colorHex: String = "", impact: KaraokeBounceImpactKind = .none, press: Bool = false
        ) -> KaraokeAnimationPreset {
            let guide = KaraokeGuideMotion(
                squashes: press, pushesDown: press, opticalHitboxEnabled: true,
                trackKind: track, trackColorHex: colorHex, trackOpacity: opacity, trackWidthPx: strokePx,
                impact: .init(impact), movement: movement
            )
            let animation = KaraokeAnimation(fillEffect: .bouncingBallGuide, guideIcon: icon, guideMotion: guide)
            return KaraokeAnimationPreset(
                name: name, fill: .kf, animation: animation,
                palette: KaraokeColorPalette.builtIn.first { $0.name == palette }
            )
        }
        return [
            // Motion (3)
            showcase("Prism Afterimage Rush", .afterimages, cat, "Sakura", strokePx: 3.5, opacity: 0.85, press: true),
            showcase("Supersonic Mach Wake", .machRings, drive, "Neon City", movement: .armsBackSprint, strokePx: 3.5),
            showcase("Twin Helix Orbit", .doubleHelix, .luminousButterfly, "Violet Dream", movement: .figureEightWeave, strokePx: 3.5),
            // Nature (3)
            showcase("Glacial Frost Slide", .iceSlide, sky, "Clear Sky", movement: .quadJump, strokePx: 4.0, impact: .frostShatter),
            showcase("Blossom Vine Trail", .growingVineWithFlowers, .luminousButterfly, "Mint", movement: .fallingLeaf, strokePx: 3.5),
            showcase("Starlight Twilight River", .riverOfStars, .penlight, "Violet Dream", movement: .moonGravity, strokePx: 4.0),
            // Japanese (3)
            showcase("Crimson Thread of Fate", .redThread, shell, "Ember", strokePx: 3.5, opacity: 0.92),
            showcase("Shrine Rope & Streamers", .sacredRopePaperStreamers, shell, "Gold Stage", strokePx: 4.0, opacity: 0.92),
            showcase("Festival Lantern Wire", .lanternString, shell, "Ember", movement: .ropeSwing, strokePx: 3.5),
            // Magic & Gothic (1)
            showcase("Arcane Rune Steps", .runeSteppingPlates, .penlight, "Violet Dream", movement: .blink, strokePx: 4.0),
            // Mecha & Cyber (1)
            showcase("Copper Circuit Path", .circuitTrace, drive, "Neon City", movement: .staircase, strokePx: 3.5),
            // Games & Cute (1)
            showcase("Arcade Coin Arc", .coinLine, arcade ?? .catPaw, "Gold Stage", movement: .pogoDouble, strokePx: 3.5, press: true),
            // Stylized (4)
            showcase("Forked Twilight Comet", .splittingComet, .luminousButterfly, "Sakura", movement: .skySurf, strokePx: 4.0),
            showcase("Soot & Star Candy", .sootCarryingStarCandy, cat, "Monochrome", movement: .baselineRoll, strokePx: 3.5),
            showcase("Overclocked Neon Echoes", .overclockedAfterimages, drive, "Neon City", movement: .skateboard, strokePx: 4.0),
            showcase("Paper Bird Flight", .paperBirdSwarm, .luminousButterfly, "Clear Sky", movement: .parachute, strokePx: 3.5),
        ]
    }()
}
