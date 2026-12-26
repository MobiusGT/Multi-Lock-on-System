// 20e. Original CC0 showcases of the line scenes. Text effects stay calm, so the scene has the stage.
extension KaraokeAnimationPreset {
    static let lineScenes: [KaraokeAnimationPreset] = {
        func show(
            _ name: String, _ scene: KaraokeLineScene, _ palette: String, in entrance: KaraokeLineEffect = .fade, out exit: KaraokeLineEffect = .fade, beats: [KaraokeBeatEffect: KaraokeEffectAmount] = [:],
            fill: KaraokeTagStyle = .kf
        ) -> KaraokeAnimationPreset {
            KaraokeAnimationPreset(
                name: name, fill: fill, animation: KaraokeAnimation(entrances: [entrance: .init()], exits: [exit: .init()], beats: beats, scene: scene), palette: KaraokeColorPalette.builtIn.first { $0.name == palette }
            )
        }
        return [
            show("All Systems Lit", .init(.cockpitIndicatorLamps, foregroundEnabled: true), "Mint", fill: .k),
            show("Constellation Serenade", .init(.starlitNightSky, foregroundEnabled: true), "Clear Sky", in: .blur, out: .blur),
            show("Windows After Sunset", .init(.citySkylineDusk, foregroundEnabled: true), "Gold Stage"),
            show("Lantern Street Chorus", .init(.festivalLanternCanopy, foregroundEnabled: true), "Ember", beats: [.pop: .init(intensity: 0.8)]),
            show("Center Stage Tonight", .init(.stageSpotlightRig, foregroundEnabled: true), "Gold Stage", beats: [.pop: .init()]),
            show("Tide Below the Chorus", .init(.oceanSwellHorizon, foregroundEnabled: true), "Clear Sky"),
            show("Neon Vanishing Point", .init(.cyberGridHorizon), "Neon City", beats: [.pop: .init(intensity: 0.6)]),
            show("Clockmaker's Refrain", .init(.clockworkBrassGears), "Gold Stage", fill: .k),
        ]
    }()
}
