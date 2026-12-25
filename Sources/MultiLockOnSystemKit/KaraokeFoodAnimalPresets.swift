import Foundation

// MARK: - 19w 26 Curated Presets for Bounce Guide Tracks, Food & Animal Guides, and Food/Animal FX

extension KaraokeAnimationPreset {
    /// 26 curated presets showcasing all 15 Bounce Guide Line Tracks, Black Cat & Black Cat Silhouette,
    /// Food & Animal bounce guides, and all 13 Food & Animal karaoke / impact FX.
    static let foodAndAnimals: [KaraokePresetCategory: [KaraokeAnimationPreset]] = [
        .foodAndTreats: foodPresets,
        .animalsAndTracks: animalPresets,
    ]

    private static func guideNamed(_ name: String) -> CompositeVectorIcon {
        guard let icon = CompositeVectorIcon.foodAnimalBounceGuides.first(where: { $0.name == name }) else {
            preconditionFailure("Missing 19w guide named \(name)")
        }
        return icon
    }

    private static let foodPresets: [KaraokeAnimationPreset] = [
        // 1. Ramen + Fire/Smoke Exhaust + Aromatic Steam & Sizzle
        KaraokeAnimationPreset(
            name: "Midnight Ramen Steam", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Steaming Ramen Bowl"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .fireSmokeExhaust, trackColorHex: "#FF9F45", trackOpacity: 0.82, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.aromaticSteamSizzle, intensity: 1.15, density: 1.1)]
            )
        ),
        // 2. Salmon Nigiri + Water Droplet Wake + Koi Pond Ripple & Glide
        KaraokeAnimationPreset(
            name: "Salmon Sushi Hop", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.slide: KaraokeEffectAmount(intensity: 0.8, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Salmon Nigiri"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .waterDropletWake, trackColorHex: "#7CE0FF", trackOpacity: 0.85, trackWidthPx: 3.0
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.koiPondRippleGlide, intensity: 0.95, density: 1.0)]
            )
        ),
        // 3. Strawberry Shortcake + Dotted Breadcrumb Arc + Rainbow Sprinkles & Frosting Pop
        KaraokeAnimationPreset(
            name: "Strawberry Frosting Pop", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.dropBounce: KaraokeEffectAmount(intensity: 0.9, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                popReturn: KaraokeVariant(.elasticOvershoot),
                guideIcon: guideNamed("Strawberry Shortcake"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, wobbles: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .dottedBreadcrumbArc, trackColorHex: "#FF8DB8", trackOpacity: 0.9, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.rainbowSprinklesFrostingPop, intensity: 1.1, density: 1.1)]
            )
        ),
        // 4. Iced Boba Milk Tea + Water Droplet Wake + Boba Pearl Bounce & Tea Splash
        KaraokeAnimationPreset(
            name: "Boba Cafe Bounce", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 0.9, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Iced Boba Milk Tea"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .waterDropletWake, trackColorHex: "#E6B68A", trackOpacity: 0.85, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.bobaPearlBounceTeaSplash, intensity: 1.15, density: 1.1)]
            )
        ),
        // 5. Golden Croissant + Stardust Sparkle Crumbs + Pastry Crunch & Crumb Scatter
        KaraokeAnimationPreset(
            name: "Golden Bakery Crunch", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                beats: [.pop: KaraokeEffectAmount(intensity: 0.75, speed: 1.1)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Golden Croissant"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .stardustSparkleCrumbs, trackColorHex: "#FFE082", trackOpacity: 0.88, trackWidthPx: 3.0
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.pastryCrunchCrumbScatter, intensity: 1.1, density: 1.2)]
            )
        ),
        // 6. Fluffy Pancake Stack + Glowing Comet Ribbon Tail + Syrup & Chocolate Glaze Drip
        KaraokeAnimationPreset(
            name: "Maple Pancake Stack", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.dropBounce: KaraokeEffectAmount(intensity: 0.8, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Fluffy Pancake Stack"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .glowingCometRibbon, trackColorHex: "#FFB84D", trackOpacity: 0.85, trackWidthPx: 4.0
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.syrupChocolateGlazeDrip, intensity: 1.1, density: 1.1)]
            )
        ),
        // 7. Takoyaki + Fire & Smoke Jet Exhaust + Spicy Chili Flame Flash
        KaraokeAnimationPreset(
            name: "Spicy Takoyaki Sizzle", fill: .k,
            animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 1.0, speed: 1.2)],
                exits: [.blur: KaraokeEffectAmount(intensity: 0.9, speed: 1.1)],
                fillEffect: .bouncingBallGuide,
                glowOutline: KaraokeVariant(.neonPulseHollow),
                guideIcon: guideNamed("Takoyaki"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, flashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .fireSmokeExhaust, trackColorHex: "#FF5E3A", trackOpacity: 0.9, trackWidthPx: 4.0
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.spicyChiliFlameFlash, intensity: 1.2, density: 1.15)]
            )
        ),
        // 8. Glazed Pink Donut + Prismatic Rainbow Arc + Rainbow Sprinkles & Frosting Pop
        KaraokeAnimationPreset(
            name: "Pink Donut Carnival", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.splitCharStagger: KaraokeEffectAmount(intensity: 0.9, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Glazed Pink Donut"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .prismaticRainbowArc, trackOpacity: 0.88, trackWidthPx: 4.0
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.rainbowSprinklesFrostingPop, intensity: 1.2, density: 1.15)]
            )
        ),
        // 9. Matcha Parfait + Sakura & Feather Wake + Syrup & Chocolate Glaze Drip
        KaraokeAnimationPreset(
            name: "Matcha Parfait Swirl", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 0.9)],
                exits: [.blurDissolveExit: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Matcha Parfait"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .sakuraFeatherWake, trackColorHex: "#9BE08A", trackOpacity: 0.85, trackWidthPx: 3.2
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.syrupChocolateGlazeDrip, intensity: 1.0, density: 1.0, primaryHex: "#6AA84F", accentHex: "#FFE6F0")]
            )
        ),
        // 10. Melonpan + Retro 8-Bit Pixel Breadcrumbs + Pastry Crunch & Crumb Scatter
        KaraokeAnimationPreset(
            name: "Melonpan Crumb Dash", fill: .k,
            animation: KaraokeAnimation(
                entrances: [.typewriterReveal: KaraokeEffectAmount(intensity: 1.0, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Melonpan"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .retroPixelBreadcrumbs, trackColorHex: "#FFD15C", trackOpacity: 0.92, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.pastryCrunchCrumbScatter, intensity: 1.05, density: 1.1)]
            )
        ),
        // 11. Taiyaki Fish Waffle + Musical Staff & Melody Wire + Aromatic Steam & Sizzle
        KaraokeAnimationPreset(
            name: "Taiyaki Festival Glow", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.wipe: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Taiyaki Fish Waffle"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .musicalStaffWire, trackColorHex: "#F5CA6B", trackOpacity: 0.85, trackWidthPx: 3.0
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.aromaticSteamSizzle, intensity: 1.0, density: 1.0)]
            )
        ),
        // 12. Melty Pizza Slice + Neon Laser Sightline + Spicy Chili Flame Flash
        KaraokeAnimationPreset(
            name: "Pepperoni Arcade Slice", fill: .k,
            animation: KaraokeAnimation(
                entrances: [.zoomOutSlam: KaraokeEffectAmount(intensity: 0.9, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Melty Pizza Slice"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, flashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .neonLaserSightline, trackColorHex: "#FF6B3D", trackOpacity: 0.9, trackWidthPx: 3.0
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.spicyChiliFlameFlash, intensity: 1.1, density: 1.05)]
            )
        ),
    ]

    private static let animalPresets: [KaraokeAnimationPreset] = [
        // 13. Black Cat + Pawprint Stepping Trail + Playful Ear & Tail Flick Pop
        KaraokeAnimationPreset(
            name: "Black Cat Moonlit Prowl", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                exits: [.blurDissolveExit: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                glowOutline: KaraokeVariant(.softDissolveHollow),
                guideIcon: guideNamed("Black Cat"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, wobbles: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .pawprintSteppingTrail, trackColorHex: "#FFCA45", trackOpacity: 0.9, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.playfulEarTailFlickPop, intensity: 1.15, density: 1.1, primaryHex: "#1C1F2E", accentHex: "#FFCA45")]
            )
        ),
        // 14. Black Cat Silhouette + Neon Laser Sightline + Paw-Print Stamp Parade
        KaraokeAnimationPreset(
            name: "Shadow Cat Neon Leap", fill: .k,
            animation: KaraokeAnimation(
                entrances: [.slide: KaraokeEffectAmount(intensity: 0.95, speed: 1.15)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                glowOutline: KaraokeVariant(.neonPulseHollow),
                guideIcon: guideNamed("Black Cat Silhouette"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .neonLaserSightline, trackColorHex: "#7CE8FF", trackOpacity: 0.92, trackWidthPx: 3.0
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.pawPrintStampParade, intensity: 1.1, density: 1.1, primaryHex: "#7CE8FF", accentHex: "#FFD54F")]
            )
        ),
        // 15. Calico Cat + Musical Staff & Melody Wire + Paw-Print Stamp Parade
        KaraokeAnimationPreset(
            name: "Calico Melody Step", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.dropBounce: KaraokeEffectAmount(intensity: 0.85, speed: 1.0)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Calico Cat"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .musicalStaffWire, trackColorHex: "#F5AE6E", trackOpacity: 0.85, trackWidthPx: 3.0
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.pawPrintStampParade, intensity: 1.05, density: 1.05)]
            )
        ),
        // 16. Shiba Inu + Dotted Breadcrumb Arc + Playful Ear & Tail Flick Pop
        KaraokeAnimationPreset(
            name: "Shiba Sunny Trail", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.scale: KaraokeEffectAmount(intensity: 0.85, speed: 1.05)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                beats: [.hop: KaraokeEffectAmount(intensity: 0.8, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Shiba Inu"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .dottedBreadcrumbArc, trackColorHex: "#F2A552", trackOpacity: 0.88, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.playfulEarTailFlickPop, intensity: 1.1, density: 1.0, primaryHex: "#DF8E42", accentHex: "#FFF3DC")]
            )
        ),
        // 17. Fluffy Lop Bunny + Sakura & Feather Wake + Downy Feather & Bunny Fluff Poof
        KaraokeAnimationPreset(
            name: "Lop Bunny Fluff Hop", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 0.95)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 0.95)],
                fillEffect: .bouncingBallGuide,
                popReturn: KaraokeVariant(.popGlowHalo),
                guideIcon: guideNamed("Fluffy Lop Bunny"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .sakuraFeatherWake, trackColorHex: "#FFB8D2", trackOpacity: 0.88, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.downyFeatherBunnyFluffPoof, intensity: 1.15, density: 1.15)]
            )
        ),
        // 18. Nine-Tail Kitsune + Sumi-e Ink Brushstroke Arc + Spicy Chili Flame Flash
        KaraokeAnimationPreset(
            name: "Kitsune Ink Brush", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.wipe: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                exits: [.blurDissolveExit: KaraokeEffectAmount(intensity: 0.9, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Nine-Tail Kitsune"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, opticalHitboxEnabled: true,
                    trackKind: .sumiEInkBrushstroke, trackColorHex: "#2A1C26", trackOpacity: 0.9, trackWidthPx: 4.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.spicyChiliFlameFlash, intensity: 1.05, density: 1.0, primaryHex: "#E84545", accentHex: "#FFD166")]
            )
        ),
        // 19. Koi Fish + Water Droplet Wake + Koi Pond Ripple & Glide
        KaraokeAnimationPreset(
            name: "Koi Pond Zen Glide", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.blur: KaraokeEffectAmount(intensity: 0.85, speed: 0.9)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 0.9)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Koi Fish"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, opticalHitboxEnabled: true,
                    trackKind: .waterDropletWake, trackColorHex: "#5AD8F0", trackOpacity: 0.85, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.koiPondRippleGlide, intensity: 1.2, density: 1.1)]
            )
        ),
        // 20. Golden Honeybee + Glowing Comet Ribbon Tail + Honeycomb Shimmer & Bee Orbit
        KaraokeAnimationPreset(
            name: "Honeybee Golden Orbit", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.splitCharStagger: KaraokeEffectAmount(intensity: 0.85, speed: 1.05)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Golden Honeybee"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .glowingCometRibbon, trackColorHex: "#FFD245", trackOpacity: 0.88, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.honeycombShimmerBeeOrbit, intensity: 1.15, density: 1.15)]
            )
        ),
        // 21. Bioluminescent Jellyfish + Heartbeat Waveform Line + Jellyfish Bioluminescent Pulse
        KaraokeAnimationPreset(
            name: "Deep Sea Biolume Pulse", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.95, speed: 0.85)],
                exits: [.blurDissolveExit: KaraokeEffectAmount(intensity: 1.0, speed: 0.9)],
                fillEffect: .bouncingBallGuide,
                glowOutline: KaraokeVariant(.softDissolveHollow),
                guideIcon: guideNamed("Bioluminescent Jellyfish"),
                audioReactive: KaraokeAudioReactiveConfig(driver: .both, targets: [.glow, .particles], sensitivity: 1.1),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, opticalHitboxEnabled: true,
                    trackKind: .heartbeatWaveformLine, trackColorHex: "#4CEBFF", trackOpacity: 0.88, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.jellyfishBioluminescentPulse, intensity: 1.2, density: 1.1)]
            )
        ),
        // 22. Snow Fairy Bird + Stardust Sparkle Crumbs + Bird-Flock & Origami Crane Ascent
        KaraokeAnimationPreset(
            name: "Snow Fairy Winter Drift", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 0.95)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 0.95)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Snow Fairy Bird"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .stardustSparkleCrumbs, trackColorHex: "#D6F2FF", trackOpacity: 0.9, trackWidthPx: 3.0
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.birdFlockOrigamiCraneAscent, intensity: 1.15, density: 1.15)]
            )
        ),
        // 23. Baby Wyvern + Lightning Tether + Spicy Chili Flame Flash
        KaraokeAnimationPreset(
            name: "Wyvern Thunder Tether", fill: .k,
            animation: KaraokeAnimation(
                entrances: [.zoomOutSlam: KaraokeEffectAmount(intensity: 1.0, speed: 1.15)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                glowOutline: KaraokeVariant(.flashFlareToHollow),
                guideIcon: guideNamed("Baby Wyvern"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, flashes: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .lightningTether, trackColorHex: "#5EF5D6", trackOpacity: 0.95, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.spicyChiliFlameFlash, intensity: 1.15, density: 1.05, primaryHex: "#38D6B4", accentHex: "#FFD15C")]
            )
        ),
        // 24. Red Panda + Stylized Rail Track + Playful Ear & Tail Flick Pop
        KaraokeAnimationPreset(
            name: "Red Panda Coaster Rush", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.shearSkewSlide: KaraokeEffectAmount(intensity: 0.9, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Red Panda"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, spins: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .rollercoasterRailTrack, trackColorHex: "#E8844A", trackOpacity: 0.88, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.playfulEarTailFlickPop, intensity: 1.1, density: 1.05, primaryHex: "#D45828", accentHex: "#FFF5E8")]
            )
        ),
        // 25. Capybara with Yuzu + Prismatic Rainbow Arc + Aromatic Steam & Sizzle
        KaraokeAnimationPreset(
            name: "Capybara Yuzu Steam", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 0.85)],
                exits: [.fade: KaraokeEffectAmount(intensity: 0.9, speed: 0.85)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Capybara with Yuzu"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, wobbles: true, opticalHitboxEnabled: true,
                    trackKind: .prismaticRainbowArc, trackColorHex: "#FFD045", trackOpacity: 0.82, trackWidthPx: 3.2
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.aromaticSteamSizzle, intensity: 1.1, density: 1.05, primaryHex: "#FFF9E6", accentHex: "#FFD045")]
            )
        ),
        // 26. Pink Axolotl + Retro 8-Bit Pixel Breadcrumbs + Boba Pearl Bounce & Tea Splash
        KaraokeAnimationPreset(
            name: "Axolotl Pixel Bounce", fill: .kf,
            animation: KaraokeAnimation(
                entrances: [.dropBounce: KaraokeEffectAmount(intensity: 0.9, speed: 1.1)],
                exits: [.fade: KaraokeEffectAmount(intensity: 1.0, speed: 1.0)],
                fillEffect: .bouncingBallGuide,
                guideIcon: guideNamed("Pink Axolotl"),
                guideMotion: KaraokeGuideMotion(
                    squashes: true, flashes: true, wobbles: true, pushesDown: true, opticalHitboxEnabled: true,
                    trackKind: .retroPixelBreadcrumbs, trackColorHex: "#FF8FC0", trackOpacity: 0.9, trackWidthPx: 3.5
                ),
                foodAnimalFX: [KaraokeFoodAnimalFX(.bobaPearlBounceTeaSplash, intensity: 1.05, density: 1.05, primaryHex: "#F25595", accentHex: "#FFC2D9")]
            )
        ),
    ]
}
