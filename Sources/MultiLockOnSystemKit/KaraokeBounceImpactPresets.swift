import Foundation

// MARK: - 19r Presets with bounce impacts, butterflies and full turns

extension KaraokeAnimationPreset {
    /// Every one of the 25 impacts is in at least one of them.
    static let impactsAndDrops: [KaraokePresetCategory: [KaraokeAnimationPreset]] = [
        .bounceImpacts: bounceImpacts, .butterflyDrops: butterflyDrops, .fullTurnDrops: fullTurnDrops,
    ]

    private typealias Amount = KaraokeEffectAmount

    private static func guide(_ name: String) -> CompositeVectorIcon {
        guard let icon = (CompositeVectorIcon.bounceGuides + CompositeVectorIcon.foodAnimalBounceGuides).first(where: { $0.name == name }) else { preconditionFailure("No guide is named \(name)") }
        return icon
    }

    /// A line with a guide that comes and goes softly.
    private static func preset(
        _ name: String, _ icon: CompositeVectorIcon?, _ motion: KaraokeGuideMotion, in entrances: [KaraokeLineEffect: Amount] = [.fade: Amount()], out exits: [KaraokeLineEffect: Amount] = [.fade: Amount()],
        beats: [KaraokeBeatEffect: Amount] = [:], pop: PopReturnVariant? = nil, outline: GlowOutlineVariant? = nil, choreography: KaraokeLineChoreography? = nil, signatures: [KaraokeSignatureFX] = []
    ) -> KaraokeAnimationPreset {
        KaraokeAnimationPreset(name: name, fill: .kf, animation: KaraokeAnimation(
            entrances: entrances, exits: exits, beats: beats, fillEffect: .bouncingBallGuide, popReturn: pop.map { KaraokeVariant($0) }, glowOutline: outline.map { KaraokeVariant($0) },
            choreography: choreography, guideIcon: icon, guideMotion: motion, signatures: signatures
        ))
    }

    // MARK: Impacts

    private static let bounceImpacts = [
        preset("Fireball Relay", guide("Flame Sword Guard"), KaraokeGuideMotion(squashes: true, pushesDown: true, trackKind: .fireSmokeExhaust, trackOpacity: 0.7, impact: KaraokeBounceImpact(.miniFireball, colorMode: .customAccent))),
        preset(
            "Shockwave Stomp", guide("Master-Tier Dual-Bump Capsule"), KaraokeGuideMotion(squashes: true, pushesDown: true, impact: KaraokeBounceImpact(.shockwaveRing, intensity: .dramatic)),
            in: [.dropBounce: Amount(speed: 1.2)]
        ),
        preset(
            "Starburst Stage Drop", guide("4-Star Amber Sphere"), KaraokeGuideMotion(squashes: true, wobbles: true, impact: KaraokeBounceImpact(.starburstSparks, colorMode: .rainbowCycle)),
            in: [.scale: Amount(intensity: 0.8)], beats: [.pop: Amount(intensity: 0.6)]
        ),
        preset(
            "Thundercrack Tail", guide("Lightning Tail Bolt"),
            KaraokeGuideMotion(squashes: true, flashes: true, trackKind: .lightningTether, trackOpacity: 0.7, trackWidthPx: 2.5, impact: KaraokeBounceImpact(.lightningCrack, colorMode: .customAccent, accentHex: "#FFE45E")),
            beats: [.flash: Amount(intensity: 0.6)]
        ),
        preset(
            "Cross-Glint Duel", guide("Ringed Kunai"), KaraokeGuideMotion(spins: true, impact: KaraokeBounceImpact(.mangaCrossGlint, trigger: .beatPeaks, colorMode: .customAccent, accentHex: "#9FE8FF", intensity: .dramatic)),
            in: [.whipPanBlur: Amount()], outline: .flashFlareToHollow
        ),
        preset("Ember Crest March", guide("Checkered Haori Emblem"), KaraokeGuideMotion(squashes: true, pushesDown: true, impact: KaraokeBounceImpact(.flamePuffEmbers, colorMode: .customAccent)), beats: [.glow: Amount(intensity: 0.7)]),
        preset(
            "Drive Core Landing", guide("Solar Drive Cone"), KaraokeGuideMotion(squashes: true, trackKind: .neonLaserSightline, trackColorHex: "#5CFFC4", trackOpacity: 0.6, trackWidthPx: 2, impact: KaraokeBounceImpact(.driveParticlePuff)),
            in: [.blur: Amount()], beats: [.glow: Amount(intensity: 0.8)]
        ),
        preset("Smoke Bomb Escape", guide("Spinning 4-Blade Shuriken"), KaraokeGuideMotion(spins: true, impact: KaraokeBounceImpact(.smokePoof, trigger: .heldSyllables, colorMode: .customAccent, intensity: .dramatic)), out: [.smokeMistEvaporate: Amount()]),
        preset("Winter Gem Shatter", guide("Filigree Teardrop Gem"), KaraokeGuideMotion(squashes: true, trackKind: .stardustSparkleCrumbs, trackColorHex: "#CFF3FF", trackOpacity: 0.7, impact: KaraokeBounceImpact(.frostShatter, colorMode: .customAccent)), in: [.blur: Amount()]),
        preset("Pond Ripple Reverie", guide("Translucent Bouncing Slime"), KaraokeGuideMotion(squashes: true, wobbles: true, pushesDown: true, impact: KaraokeBounceImpact(.rippleRings))),
        preset("Rain Cloud Splashdown", guide("Nimbus Cloud"), KaraokeGuideMotion(squashes: true, pushesDown: true, trackKind: .waterDropletWake, trackColorHex: "#7CDDFF", trackOpacity: 0.7, impact: KaraokeBounceImpact(.waterSplash, colorMode: .customAccent)), in: [.slide: Amount(intensity: 0.7)]),
        preset("Autumn Gust Parade", guide("Woven Straw Hat"), KaraokeGuideMotion(squashes: true, wobbles: true, impact: KaraokeBounceImpact(.leafGust, colorMode: .customAccent, accentHex: "#F2A03D")), in: [.slide: Amount(intensity: 0.6)], beats: [.tilt: Amount(intensity: 0.7)]),
        preset("Confetti Encore", guide("Retro 1-Up Cap"), KaraokeGuideMotion(squashes: true, wobbles: true, impact: KaraokeBounceImpact(.confettiCannon, colorMode: .rainbowCycle)), in: [.dropBounce: Amount()], pop: .elasticOvershoot),
        preset("Backbeat Note Hop", guide("Buddy Bot"), KaraokeGuideMotion(squashes: true, trackKind: .musicalStaffWire, trackOpacity: 0.5, trackWidthPx: 1.5, impact: KaraokeBounceImpact(.noteBurst, trigger: .beatPeaks, colorMode: .matchSyllable)), beats: [.pop: Amount(intensity: 0.7)]),
        preset("Midnight Paw Stamps", guide("Black Cat Silhouette"), KaraokeGuideMotion(squashes: true, pushesDown: true, trackKind: .pawprintSteppingTrail, trackColorHex: "#FFD98A", trackOpacity: 0.6, impact: KaraokeBounceImpact(.pawStamp, colorMode: .customAccent, accentHex: "#FFD98A"))),
        preset("Arcane Circle Descent", guide("Transmutation Ring"), KaraokeGuideMotion(spins: true, impact: KaraokeBounceImpact(.arcaneSigil)), in: [.blur: Amount(), .fade: Amount()], outline: .neonPulseHollow),
        preset("Ink Fox Procession", guide("Porcelain Fox Mask"), KaraokeGuideMotion(squashes: true, trackKind: .sumiEInkBrushstroke, trackColorHex: "#D9482F", trackOpacity: 0.7, impact: KaraokeBounceImpact(.sumiInkSplatter, colorMode: .customAccent)), beats: [.inkBleedBloom: Amount(intensity: 0.6)]),
    ]

    // MARK: Butterflies

    private static func butterfly(_ colors: [String: String] = [:]) -> [String: ASSColor] { colors.compactMapValues { CharacterDialogueStyleOverride.parseColor($0) } }

    private static let butterflyDrops = [
        preset(
            "Luminous Ink Butterfly Drop", CompositeVectorIcon.luminousButterfly,
            KaraokeGuideMotion(squashes: true, impact: KaraokeBounceImpact(.glitterSpray, intensity: .subtle), flutterDrop: KaraokeFlutterDrop(scattersSyllables: true)), in: [.blur: Amount(), .fade: Amount()], out: [:]
        ),
        preset(
            "Swarm Swallowtail Cascade", CompositeVectorIcon.luminousButterfly,
            KaraokeGuideMotion(
                pushesDown: true, guidePartColorOverrides: butterfly(["Glow": "#FFD75E", "Wings": "#2A1E12", "Wing Light": "#FFE07A", "Sparks": "#FFF6D6"]),
                impact: KaraokeBounceImpact(.spiritWisp, trigger: .heldSyllables, intensity: .subtle), flutterDrop: KaraokeFlutterDrop(.trailingSwarm)
            )
        ),
        preset(
            "Moonlight Morpho Drop", CompositeVectorIcon.luminousButterfly,
            KaraokeGuideMotion(
                guidePartColorOverrides: butterfly(["Glow": "#5E8CFF", "Wings": "#101A44", "Wing Light": "#6FB4FF", "Sparks": "#E8F1FF"]), trackKind: .stardustSparkleCrumbs, trackColorHex: "#BFD4FF",
                trackOpacity: 0.7, impact: KaraokeBounceImpact(.spiritWisp, intensity: .subtle), flutterDrop: KaraokeFlutterDrop(scattersSyllables: true)
            ), in: [.smokeMistEvaporate: Amount()], out: [:]
        ),
        preset(
            "Sakura Butterfly Drift", CompositeVectorIcon.luminousButterfly,
            KaraokeGuideMotion(
                guidePartColorOverrides: butterfly(["Glow": "#FF9CC8", "Wings": "#5A2440", "Wing Light": "#FFC4DC", "Sparks": "#FFF0F6"]), trackKind: .sakuraFeatherWake, trackColorHex: "#FFC4DC", trackOpacity: 0.6,
                impact: KaraokeBounceImpact(.sakuraScatter), flutterDrop: KaraokeFlutterDrop()
            ), beats: [.breathe: Amount(intensity: 0.6)]
        ),
        preset(
            "Crystal Chrysalis Swarm", CompositeVectorIcon.luminousButterfly,
            KaraokeGuideMotion(
                squashes: true, pushesDown: true, guidePartColorOverrides: butterfly(["Glow": "#8FF0E4", "Wings": "#0F3A3A", "Wing Light": "#B8FFF4"]),
                impact: KaraokeBounceImpact(.crystalShardBurst, trigger: .beatPeaks, intensity: .subtle), flutterDrop: KaraokeFlutterDrop(.trailingSwarm, scattersSyllables: true)
            ), out: [:]
        ),
    ]

    // MARK: Full turns

    private static func leaves(_ effect: KaraokeLineEffect, _ direction: LineDirection = .auto, unit: CascadeUnit, order: CascadeOrder = .leftToRight, ms: Int = 620) -> KaraokeLineChoreography {
        KaraokeLineChoreography(
            entrance: LineTransitionSpec(.fade, durationMs: 300, easing: .gentleDecel),
            exit: LineTransitionSpec(effect, direction: direction, durationMs: ms, easing: .gravity, unit: unit, order: order, staggerMs: 50)
        )
    }

    private static let fullTurnDrops = [
        preset("Cartwheel Curtain Call", nil, KaraokeGuideMotion(squashes: true, impact: KaraokeBounceImpact(.bubblePop, colorMode: .rainbowCycle)), out: [:], signatures: [KaraokeSignatureFX(.rotateDown360)]),
        preset(
            "Somersault Heartbreak", guide("Retro Pixel Heart"), KaraokeGuideMotion(squashes: true, pushesDown: true, impact: KaraokeBounceImpact(.heartPop)), out: [:],
            signatures: [KaraokeSignatureFX(.rotateDown360, [84, 550], option: .somersault)]
        ),
        preset(
            "Spiral Feather Fall", guide("Winged Moon Brooch"), KaraokeGuideMotion(wobbles: true, impact: KaraokeBounceImpact(.fallingFeathers, colorMode: .customAccent)), in: [.blur: Amount()], out: [:],
            signatures: [KaraokeSignatureFX(.rotateDown360, [110, 800], option: .spiralDrift, isOn: true)]
        ),
        preset("Last Note Avalanche", guide("Pyramid Pendant"), KaraokeGuideMotion(squashes: true, impact: KaraokeBounceImpact(.shockwaveRing, intensity: .subtle)), out: [:], signatures: [KaraokeSignatureFX(.rotateDown360, [120, 500], option: .afterLine)]),
        preset(
            "Full-Turn Line Drop", guide("Pocket Crest Core"), KaraokeGuideMotion(squashes: true, spins: true, impact: KaraokeBounceImpact(.crystalShardBurst)), in: [:], out: [:],
            choreography: leaves(.lineDrop360, unit: .wholeLine, ms: 700)
        ),
        preset(
            "Center-Out Pinwheels", guide("Narutomaki Swirl"), KaraokeGuideMotion(squashes: true, spins: true, impact: KaraokeBounceImpact(.blossomBloom, colorMode: .customAccent)), in: [:], out: [:],
            choreography: leaves(.cartwheelDrop360, .left, unit: .perSyllable, order: .centerOut)
        ),
        preset("Tumbling Letters Farewell", guide("Tri-Color Dango"), KaraokeGuideMotion(squashes: true, wobbles: true, impact: KaraokeBounceImpact(.blossomBloom, intensity: .subtle)), out: [.somersaultDrop360: Amount()]),
        preset("Maple Spiral Goodbye", nil, KaraokeGuideMotion(squashes: true, impact: KaraokeBounceImpact(.leafGust, colorMode: .matchSyllable)), in: [.slide: Amount(intensity: 0.6)], out: [.spiralDrop360: Amount()]),
    ]
}
