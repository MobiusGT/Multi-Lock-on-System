// 20k. Original CC0 pairings. Each shelf entry works without audio analysis.
extension KaraokeAnimationPreset {
    static let stylizedSungFX: [KaraokeAnimationPreset] = {
        func show(_ name: String, _ palette: String, _ kinds: KaraokeSungFXKind..., fill: KaraokeTagStyle = .kf) -> KaraokeAnimationPreset {
            let animation = KaraokeAnimation(entrances: [.fade: .init()], exits: [.fade: .init()], sungFX: kinds.map { KaraokeSungFX($0) })
            return KaraokeAnimationPreset(name: name, fill: fill, animation: animation, palette: KaraokeColorPalette.builtIn.first { $0.name == palette })
        }
        return [
            // Shonen & Action
            show("Violet Collision", "Violet Dream", .redBlueCollapse, .blackSparkHit, fill: .k),
            show("Sky Full of Sparks", "Clear Sky", .orbsFromEveryone, .untouchableGap),
            show("Gold on the Run", "Gold Stage", .sixStepThunder, .ninePointStrike),
            show("One Last Bounty", "Ember", .wantedPoster, .paperBomb, fill: .k),
            show("At the Breaking Point", "Neon City", .percentToExplosion, .strangePalette),
            // Mecha & Sci-Fi
            show("Terminal Verdict", "Mint", .threePanelVote, .intuitionFlash),
            show("Afterburner Halo", "Ember", .crossShapedBlast, .blazingPalm),
            show("Signal in the Glass", "Gold Stage", .glowingTubeDigits),
            show("Ghost in the Rain", "Clear Sky", .vanishingCamouflage, fill: .k),
            show("Piston Drive", "Mint", .endlessPunch, .spiralDrillBreak),
            // Magic & Fantasy
            show("Brass at Sundown", "Ember", .fieldOfBlades, .cartridgeLoad),
            show("Sixteen Cuts of Light", "Clear Sky", .goldenArmory, .sixteenHitFlurry),
            show("Spell Above the Clouds", "Gold Stage", .stackedCircleExplosion),
            show("Pinned to a Petal", "Sakura", .flowerFieldSpell, .thrownRose),
            show("A Tear in the Paper", "Violet Dream", .paperCollageLabyrinth, .returnPoint, fill: .k),
            // Mood, Drama & Comedy
            show("Ink Before Midnight", "Monochrome", .fortySeconds, .pencilSketchSeconds),
            show("Seven Steps into Dusk", "Monochrome", .countingDownBySeven, .grayCrowd),
            show("The Meadow Wakes", "Sakura", .redSpiderLilies, .colorlessToColor),
            show("Under the Undertow", "Clear Sky", .deepWaterSilence, .outOfStepReflection, fill: .k),
            show("Pastel Panic", "Sakura", .socialMeltdown, fill: .k),
        ]
    }()
}
