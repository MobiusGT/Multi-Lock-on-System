// Original CC0 pairings of the stylized transitions, with a lead at each end and no sound analysis.
extension KaraokeAnimationPreset {
    static let stylizedTransitions: [KaraokeAnimationPreset] = {
        func show(_ name: String, _ palette: String, _ entry: KaraokeWholeLineTransition,
                  _ exit: KaraokeWholeLineTransition, _ ms: Int = 720) -> KaraokeAnimationPreset {
            let stage = KaraokeLineChoreography(leadInMs: ms, leadOutMs: ms, transition: .init(entry: entry, exit: exit, durationMs: ms))
            return .init(name: name, fill: .kf, animation: .init(choreography: stage),
                         palette: KaraokeColorPalette.builtIn.first { $0.name == palette })
        }
        return [
            show("Act One, White on Black", "Monochrome", .serifTitleCard, .flashCardCuts),
            show("Headline in Crimson", "Ember", .redSlabTitles, .hugeLetters, 800),
            show("Late Set at the Blue Room", "Gold Stage", .jazzColorBlocks, .recordScratch, 900),
            show("Introducing the Rival", "Neon City", .freezeNameCard, .splitPanelRally),
            show("Three Days and Counting", "Ember", .daysLeft, .fallingColony, 1_000),
            show("Verdict of the Day", "Sakura", .todaysResult, .wrongShow, 800),
            show("Technical Difficulties", "Mint", .pleaseStandBy, .steelDoorSlam),
            show("House of Moving Walls", "Gold Stage", .shiftingCastleRooms, .endlessTatamiRooms, 900),
            show("Dusk Behind the Door", "Violet Dream", .doorInTheRuins, .fourColorDoorDial, 900),
            show("Out Through the Pink Frame", "Sakura", .pinkDoor, .sealIntoCard, 800),
            show("What the Gate Keeps", "Monochrome", .truthGate, .shellOfSand, 900),
            show("Light from the Hanging Spire", "Violet Dream", .upsideDownCastle, .sunbeamInTheRain, 900),
            show("A Name on Old Paper", "Clear Sky", .nameReturn, .conceptSketch, 900),
            show("Acorn at Midnight", "Mint", .treeOvernight, .cardSweep, 800),
            show("Fifth Card on the Table", "Gold Stage", .fiveSealedPieces, .goldLeafPainting, 900),
            show("Pop, Smoke, Gone", "Clear Sky", .capsuleToss, .twoFingerTeleport),
            show("Triple Dock over the Clouds", "Neon City", .threeMachineCombine, .cloudSplitter, 800),
            show("Bronze Crest Awakens", "Gold Stage", .armorFromStatue, .burntToWhiteAsh, 900),
            show("Floor of Light", "Neon City", .spaceDivide, .endlessLoop, 900),
            show("Crown on Spot Zero", "Sakura", .centerStageMark, .everyoneBackInside, 900),
        ]
    }()
}
