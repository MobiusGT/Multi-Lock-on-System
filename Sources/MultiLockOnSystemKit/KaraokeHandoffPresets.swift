// 20f. Original CC0 showcases of the 22 Two-Line Handoffs (H1–H22). Zero audioReactive by default.
extension KaraokeAnimationPreset {
    static let twoLineHandoffs: [KaraokeAnimationPreset] = {
        func showcase(
            _ name: String, _ mode: KaraokeLineHandoffMode, _ palette: String,
            fill: KaraokeTagStyle = .kf, fillEffect: KaraokeFillEffect? = nil,
            beats: [KaraokeBeatEffect: KaraokeEffectAmount] = [:], windowMs: Int = KaraokeLineTransitionConfig.usualWindowMs
        ) -> KaraokeAnimationPreset {
            let transition = KaraokeLineTransitionConfig(handoff: mode, windowMs: windowMs)
            let choreography = KaraokeLineChoreography(entrance: nil, transition: transition)
            let animation = KaraokeAnimation(beats: beats, fillEffect: fillEffect, choreography: choreography)
            return KaraokeAnimationPreset(
                name: name, fill: fill, animation: animation,
                palette: KaraokeColorPalette.builtIn.first { $0.name == palette }
            )
        }
        return [
            showcase("Relay Baton Arc", .batonPass, "Gold Stage", beats: [.pop: .init(intensity: 0.7)], windowMs: 520),
            showcase("Gliding Shared Letters", .sharedLetters, "Clear Sky", windowMs: 560),
            showcase("Metallic Seam Zipper", .zipper, "Monochrome", fill: .k, windowMs: 480),
            showcase("Celestial Orbit Swap", .orbitSwap, "Violet Dream", windowMs: 540),
            showcase("Liquid Drip & Pool", .dripAndPool, "Mint", fillEffect: .liquidFill, windowMs: 500),
            showcase("Solar Eclipse Pass", .eclipsePass, "Gold Stage", windowMs: 520),
            showcase("Seesaw Fulcrum Toss", .seesawToss, "Ember", fill: .k, windowMs: 500),
            showcase("Mirror-Pose Fusion Flash", .mirrorPoseFusion, "Neon City", beats: [.flash: .init(intensity: 0.7)], windowMs: 520),
            showcase("Instant Clap Swap", .clapSwap, "Clear Sky", fill: .k, windowMs: 460),
            showcase("Alchemy Ring Trade", .equalTrade, "Neon City", windowMs: 540),
            showcase("Amber Worldline Shift", .worldlineShift, "Ember", fill: .k, windowMs: 500),
            showcase("Rose Purifying Arrow", .purifyingArrow, "Sakura", beats: [.pop: .init(intensity: 0.6)], windowMs: 520),
        ]
    }()
}
