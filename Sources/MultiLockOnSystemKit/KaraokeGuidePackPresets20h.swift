// 20h. Original CC0 showcases of the 90 Bounce Guides Batch 1 (G1–G90, 2 per theme). Zero audioReactive by default.
extension KaraokeAnimationPreset {
    static let guidePacks: [KaraokeAnimationPreset] = {
        func guide(_ name: String) -> CompositeVectorIcon {
            guard let icon = CompositeVectorIcon.guidePackBatch1BounceGuides.first(where: { $0.name == name }) else {
                preconditionFailure("Missing 20h guide icon: \(name)")
            }
            return icon
        }
        func showcase(
            _ name: String,
            _ iconName: String,
            _ palette: String,
            movement: KaraokeGuideMovement,
            track: KaraokeGuideTrackKind,
            impact: KaraokeBounceImpactKind = .none,
            on trigger: KaraokeBounceImpactTrigger = .everySyllable,
            strokePx: Double = 3.5,
            opacity: Double = 0.88,
            press: Bool = false
        ) -> KaraokeAnimationPreset {
            let motion = KaraokeGuideMotion(
                squashes: press,
                pushesDown: press,
                opticalHitboxEnabled: true,
                trackKind: track,
                trackOpacity: opacity,
                trackWidthPx: strokePx,
                impact: .init(impact, trigger: trigger),
                movement: movement
            )
            let animation = KaraokeAnimation(
                fillEffect: .bouncingBallGuide,
                guideIcon: guide(iconName),
                guideMotion: motion
            )
            return KaraokeAnimationPreset(
                name: name,
                fill: .kf,
                animation: animation,
                palette: KaraokeColorPalette.builtIn.first { $0.name == palette }
            )
        }

        return [
            // Warriors (2)
            showcase("Sheathed Iaido Draw", "Sheathed Katana", "Ember", movement: .armsBackSprint, track: .sumiEInkBrushstroke, impact: .mangaCrossGlint, press: true),
            // 20n: a ring on each syllable took it over 1,500 events, so only held ones strike one.
            showcase("Oni Mask Kabuki Strike", "Oni Mask", "Gold Stage", movement: .spinningClash, track: .redThread, impact: .shockwaveRing, on: .heldSyllables, press: true),
            // Mecha (2)
            showcase("Spiral Drill Breakthrough", "Drill Cone", "Neon City", movement: .wireAndGas, track: .greenSpiralBore, impact: .starburstSparks, strokePx: 4.0),
            showcase("Orbital Fighter Sortie", "Star Fighter", "Clear Sky", movement: .skySurf, track: .thrusterDiamonds, strokePx: 3.5),
            // Magical Girl (2)
            showcase("Prism Mirror Compact", "Mirror Compact", "Sakura", movement: .figureEightWeave, track: .gymnastRibbon, impact: .glitterSpray, strokePx: 3.5),
            showcase("Starlight Grimoire Spell", "Grimoire", "Violet Dream", movement: .moonGravity, track: .runeSteppingPlates, impact: .arcaneSigil, strokePx: 4.0),
            // Yokai & Gothic (2)
            showcase("Midnight Bat Flight", "Bat", "Violet Dream", movement: .neverQuiteLands, track: .spiderSilk, strokePx: 3.5),
            showcase("One-Eyed Umbrella Hop", "One-Eyed Umbrella", "Monochrome", movement: .pogoDouble, track: .woodenSandalPrints, impact: .smokePoof, press: true),
            // School & Summer (2)
            showcase("Summer Watermelon Splash", "Watermelon Slice", "Mint", movement: .leapfrog, track: .waterDropletWake, impact: .waterSplash, press: true),
            showcase("Sparkler Night Breeze", "Handheld Sparkler", "Gold Stage", movement: .fallingLeaf, track: .fairyLights, strokePx: 3.5),
            // Sports & Travel (2)
            showcase("Baseline Court Bounce", "Basketball", "Ember", movement: .ceilingRicochet, track: .smearFrame, strokePx: 4.0, press: true),
            showcase("Mountain Pass Drift", "Drift Car", "Clear Sky", movement: .gutterDrift, track: .tireMarks, strokePx: 4.0),
        ]
    }()
}
