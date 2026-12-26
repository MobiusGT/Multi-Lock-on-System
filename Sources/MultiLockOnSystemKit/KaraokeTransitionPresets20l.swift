// Original CC0 pairings, with a lead at each end and no sound analysis.
extension KaraokeAnimationPreset {
    static let transitionPack: [KaraokeAnimationPreset] = {
        func show(_ name: String, _ palette: String, _ entry: KaraokeWholeLineTransition,
                  _ exit: KaraokeWholeLineTransition, _ ms: Int = 600) -> KaraokeAnimationPreset {
            let stage = KaraokeLineChoreography(leadInMs: ms, leadOutMs: ms, transition: .init(entry: entry, exit: exit, durationMs: ms))
            return .init(name: name, fill: .kf, animation: .init(choreography: stage),
                         palette: KaraokeColorPalette.builtIn.first { $0.name == palette })
        }
        return [
            show("Last Broadcast", "Neon City", .eyecatchPlate, .crtPowerOff),
            show("From the Cutting Room", "Monochrome", .filmLeader, .previewCuts, 900),
            show("Pencils to Paint", "Clear Sky", .storyboardToFinal, .celStack),
            show("Steel Downpour", "Ember", .bladeRain, .chainHaul),
            show("Feint at the Wall", "Gold Stage", .wallBreak, .decoySwap),
            show("Green Deck", "Mint", .catapultLaunch, .dockingLatch),
            show("Red Alert Bay", "Ember", .dropPods, .selfDestruct, 800),
            show("Forged in Layers", "Clear Sky", .printHead, .hingeUnfold),
            show("Gilded Pages", "Gold Stage", .grimoire, .keyholeOfLight, 720),
            show("Last Dance at Twelve", "Violet Dream", .drawnHeartOrStar, .midnightStrike, 840),
            show("A Door into Dusk", "Monochrome", .endlessSlidingDoors, .crowBurst),
            show("Ash on the Water", "Ember", .burningPaper, .swallowedByShadow),
            show("Another Day in June", "Sakura", .wakingEyes, .calendarTear, 720),
            show("Letters from the Coast", "Clear Sky", .loveLetter, .shoreline),
            show("Rain on the Platform", "Neon City", .passingTrain, .umbrellaReveal),
            show("Balcony of Lights", "Violet Dream", .lightByLight, .mirrorBall),
            show("Brass on Parade", "Gold Stage", .stageLift, .marchingBandSplit),
            show("One More Token", "Mint", .fallingBlocks, .encounterSpiral),
            show("Prize Counter", "Sakura", .slotReels, .craneClaw),
            show("Victory Lap", "Ember", .driftPark, .checkeredFlag),
        ]
    }()
}
