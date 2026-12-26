// 20j. Original CC0 showcases of the sung effects, from all seven groups. None of them follows the sound.
extension KaraokeAnimationPreset {
    static let sungEffectsPack: [KaraokeAnimationPreset] = {
        func show(
            _ name: String, _ effects: [KaraokeSungFX], _ palette: String, in entrance: KaraokeLineEffect = .fade, out exit: KaraokeLineEffect = .fade, beats: [KaraokeBeatEffect: KaraokeEffectAmount] = [:],
            fill: KaraokeTagStyle = .kf
        ) -> KaraokeAnimationPreset {
            KaraokeAnimationPreset(
                name: name, fill: fill, animation: KaraokeAnimation(entrances: [entrance: .init()], exits: [exit: .init()], beats: beats, sungFX: effects),
                palette: KaraokeColorPalette.builtIn.first { $0.name == palette }
            )
        }
        return [
            // Battle
            show("Training Day Breakthrough", [.init(.droppedWeights), .init(.craterPress, intensity: 0.9)], "Ember", fill: .k),
            show("One Quiet Draw", [.init(.delayedCut)], "Monochrome", in: .blur, fill: .k),
            show("Last Gauge Finish", [.init(.risingGauge), .init(.fistBarrage)], "Gold Stage", fill: .k),
            // Mecha & Cyber
            show("Launch Bay Release", [.init(.toggleLamps), .init(.cablePurge)], "Mint", fill: .k),
            show("Midnight Sonar", [.init(.radarSweep), .init(.phaseSync, intensity: 0.8)], "Mint"),
            show("Drafting Table Dawn", [.init(.blueprintTrace)], "Clear Sky"),
            // Magical & Shoujo
            show("Satin Metamorphosis", [.init(.transformationSilhouette), .init(.bowTieUp)], "Sakura"),
            show("Garden of Thorns", [.init(.roseCorners), .init(.laceFrill, intensity: 0.8, primaryHex: "#3A0F1E", accentHex: "#D9264E")], "Sakura", in: .blur, out: .blur),
            show("Staircase to Starlight", [.init(.stairsOfLight), .init(.outlineRunner)], "Violet Dream"),
            // Comedy
            show("Big Reaction Shot", [.init(.sweatDrop), .init(.dizzyStars), .init(.escapingSoul)], "Clear Sky"),
            show("Loud and Clear", [.init(.speechBubbles)], "Monochrome", beats: [.pop: .init(intensity: 0.7)], fill: .k),
            // Horror & Supernatural
            show("Something Is Watching", [.init(.eyesInTheDark), .init(.creepingVeins, intensity: 0.8)], "Violet Dream", in: .blur, out: .blur),
            show("A Candle for Each Word", [.init(.hundredCandles)], "Ember", in: .blur, out: .blur),
            show("Strings From Above", [.init(.puppetStrings), .init(.reachingHands)], "Violet Dream", fill: .k),
            // Old Japan
            show("Gates Without End", [.init(.endlessGates), .init(.norenSway)], "Ember"),
            show("Gilded Folding Screen", [.init(.goldenCloudBands), .init(.patternTiles, density: 0.8)], "Gold Stage"),
            // Stage, Game & Everyday
            show("Front Row Call", [.init(.danceTiles), .init(.fanChant)], "Neon City", fill: .k),
            show("Full Combo Chorus", [.init(.noteHighway)], "Neon City", beats: [.pop: .init(intensity: 0.7)], fill: .k),
            show("Roll Camera", [.init(.viewfinder), .init(.instantPhoto, intensity: 0.9)], "Monochrome", fill: .k),
            show("Snowed In Together", [.init(.snowGlobe)], "Clear Sky", in: .blur, out: .blur),
        ]
    }()
}
