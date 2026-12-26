// 20i. Original CC0 showcases of the 96 Bounce Guides Batch 2 (G91–G186, 16 presets across all 8 domains). Zero audioReactive by default.
extension KaraokeAnimationPreset {
    static let stylizedGuides: [KaraokeAnimationPreset] = {
        func guide(_ name: String) -> CompositeVectorIcon {
            guard let icon = CompositeVectorIcon.guidePackBatch2BounceGuides.first(where: { $0.name == name }) else {
                preconditionFailure("Missing 20i guide icon: \(name)")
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
            // Music & Tabletop (2)
            showcase("Concert Violin Bow", "Violin", "Gold Stage", movement: .staircase, track: .musicalStaffWire, impact: .noteBurst, strokePx: 3.5),
            showcase("Midnight Disco Mirror", "Mirror Ball", "Neon City", movement: .quadJump, track: .fairyLights, impact: .glitterSpray, strokePx: 3.5),
            // Food Treats (2)
            showcase("Caramel Pudding Bounce", "Caramel Pudding", "Ember", movement: .pogoDouble, track: .dreamParade, impact: .heartPop, press: true),
            showcase("Konpeito Star Shower", "Star Candy", "Sakura", movement: .moonGravity, track: .sootCarryingStarCandy, impact: .glitterSpray, strokePx: 3.5),
            // Aquatic & Wildlife (2)
            showcase("Ocean Dolphin Surf", "Dolphin", "Clear Sky", movement: .runningOnWaves, track: .fishShapedWaves, impact: .waterSplash, strokePx: 4.0, press: true),
            showcase("Emerald Dragon Glide", "Long Eastern Dragon", "Mint", movement: .skySurf, track: .riverOfLivingLight, impact: .starburstSparks, strokePx: 4.0),
            // Stylized Blades & Masks (2)
            showcase("Scissor Seam Slash", "Half-Scissor Blade", "Ember", movement: .armsBackSprint, track: .unravelingRedSeam, impact: .mangaCrossGlint, strokePx: 4.0, press: true),
            // 20n: a ring on each syllable took it over 1,500 events, so only held ones strike one.
            showcase("Boar Charge Rush", "Boar Mask", "Gold Stage", movement: .spinningClash, track: .zigzagThunderStep, impact: .shockwaveRing, on: .heldSyllables, strokePx: 4.0, press: true),
            // Stylized Food & Keepsakes (2)
            showcase("Swirled Fruit Leap", "Swirled Fruit", "Violet Dream", movement: .boomerang, track: .rubberArmStretch, impact: .smokePoof, press: true),
            showcase("Braided Fate Thread", "Braided Cord", "Sakura", movement: .figureEightWeave, track: .braidedCord, impact: .sakuraScatter, strokePx: 3.5),
            // Stylized Gadgets (2)
            showcase("Core Drill Ascension", "Core Drill Pendant", "Gold Stage", movement: .wireAndGas, track: .greenSpiralBore, impact: .starburstSparks, strokePx: 4.0),
            showcase("Launch Top Stadium", "Launch Top", "Clear Sky", movement: .baselineRoll, track: .spinningTopGroove, impact: .lightningCrack, strokePx: 3.5, press: true),
            // Stylized Magic & Cards (2)
            showcase("Karuta Poem Sweep", "Poem Card", "Mint", movement: .fallingLeaf, track: .paperBirdSwarm, impact: .blossomBloom, strokePx: 3.5),
            showcase("Obsidian Ledger Scrawl", "Black Notebook", "Monochrome", movement: .neverQuiteLands, track: .notebookScrawl, impact: .sumiInkSplatter, strokePx: 3.5),
            // Stylized Vehicles & Oddities (2)
            showcase("Crimson Bike Lightwall", "Red Motorcycle", "Ember", movement: .bikeSlide, track: .redTaillightStreaks, impact: .flamePuffEmbers, strokePx: 4.0, press: true),
            showcase("Starlight Express Crossing", "Space Express", "Violet Dream", movement: .skySurf, track: .railsIntoTheStars, impact: .glitterSpray, strokePx: 3.5),
        ]
    }()
}
