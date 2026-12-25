import Foundation

// MARK: - 19i Presets for the line as a whole

extension KaraokeAnimationPreset {
    /// The two categories whose presets have a choreography.
    static let choreographed: [KaraokePresetCategory: [KaraokeAnimationPreset]] = [.wholeLine: wholeLine, .asymmetricCinema: asymmetricCinema]

    private static func preset(_ name: String, _ mode: KaraokeFillMode, _ choreography: KaraokeLineChoreography, _ rest: KaraokeAnimation = .none) -> KaraokeAnimationPreset {
        var animation = rest
        (animation.choreography, animation.fillEffect) = (choreography, mode.effect)
        return KaraokeAnimationPreset(name: name, fill: mode.tag, animation: animation)
    }

    private static func way(
        _ effect: KaraokeLineEffect, _ direction: LineDirection = .auto, ms: Int = 350, _ easing: EasingCurve = .gentleDecel, _ intensity: Double = LineTransitionSpec.usualIntensity,
        by unit: CascadeUnit = .wholeLine, _ order: CascadeOrder = .leftToRight, each staggerMs: Int = 30
    ) -> LineTransitionSpec {
        LineTransitionSpec(effect, direction: direction, durationMs: ms, easing: easing, intensity: intensity, unit: unit, order: order, staggerMs: staggerMs)
    }

    private static let wholeLine: [KaraokeAnimationPreset] = [
        preset("Dual-Row Opening", .smoothSweep, .init(entrance: way(.slide, ms: 400), leadInMs: 500, leadOutMs: 400, staging: .dualRowStaging)),
        preset("Dual-Row Whip", .instant, .init(entrance: way(.whipPanBlur, ms: 260, .easeOutSnap), leadInMs: 450, leadOutMs: 300, staging: .dualRowStaging), .init(popReturn: .init(.crispScalePop))),
        preset("Dual-Row Neon", .dualLayerGlow, .init(
            entrance: way(.chromaticSplitExit, ms: 320, .easeOutSnap), leadInMs: 450, leadOutMs: 350, staging: .dualRowStaging
        ), .init(beats: [.glow: .init(intensity: 0.6)])),
        preset("Side to Side", .smoothSweep, .init(entrance: way(.slide, ms: 380), staging: .alternateSides, mirrorsExit: true)),
        preset("Rise and Fall Relay", .smoothSweep, .init(entrance: way(.gravityCurtainDrop, ms: 380, .springOvershoot, 0.5), exit: way(.gravityCurtainDrop, ms: 300, .easeInRush, 0.5), staging: .alternateTopBottom)),
        preset("Word by Word Rise", .smoothSweep, .init(entrance: way(.slide, .down, ms: 300, by: .perWord, each: 50), exit: way(.fade, ms: 300, .linear), leadInMs: 500)),
        preset("Syllable Cascade", .instant, .init(entrance: way(.scale, ms: 280, .springOvershoot, by: .perSyllable, each: 35), exit: way(.fade, ms: 250, .linear), leadInMs: 500)),
        preset("Center-Out Bloom", .smoothSweep, .init(entrance: way(.blurDissolveExit, ms: 350, by: .perCharacter, .centerOut, each: 20), leadInMs: 500, leadOutMs: 450)),
        preset("Edges-In Assembly", .smoothSweep, .init(entrance: way(.slide, .edgesIn, ms: 350, .easeOutSnap, by: .perWord, .edgesIn, each: 40), exit: way(.slide, .centerOut, ms: 300, .easeInRush, by: .perWord, .centerOut, each: 25), leadInMs: 500)),
        preset("Letter Rain", .smoothSweep, .init(entrance: way(.gravityCurtainDrop, ms: 320, .springOvershoot, 0.45, by: .perCharacter, .seededRandom, each: 20), exit: way(.gravityCurtainDrop, ms: 300, .easeInRush, 0.45, by: .perCharacter, .seededRandom, each: 15), leadInMs: 600, leadOutMs: 500)),
        preset("Split Stage", .smoothSweep, .init(entrance: way(.centerOutSplitCurtain, ms: 420, .easeOutSnap), leadInMs: 450)),
        preset("Paired Lyrics", .smoothSweep, .init(entrance: way(.slide, ms: 420, .gentleDecel, 0.4), leadInMs: 450, leadOutMs: 450, pairedSync: .softComplementary)),
    ]

    private static let asymmetricCinema: [KaraokeAnimationPreset] = [
        preset("Iris In, Smoke Out", .smoothSweep, .init(entrance: way(.irisCircleExpand, ms: 450, .easeOutSnap), exit: way(.smokeMistEvaporate, ms: 600), leadInMs: 450, leadOutMs: 600)),
        preset("Slash In, Shatter Out", .instant, .init(entrance: way(.diagonalKatanaSlash, ms: 240, .easeInRush), exit: way(.shatterScatterOut, ms: 450, .easeOutSnap, by: .perCharacter, .centerOut, each: 15), leadInMs: 300, leadOutMs: 550), .init(beats: [.flash: .init(intensity: 0.8)])),
        preset("Focus In, Drift Out", .smoothSweep, .init(entrance: way(.blur, ms: 500), exit: way(.slide, .up, ms: 600, .easeInRush, 0.35), leadInMs: 500, leadOutMs: 600)),
        preset("Spotlight Overture", .smoothSweep, .init(entrance: way(.movingSpotlightWindow, ms: 700, .linear), exit: way(.fade, ms: 450, .linear), leadInMs: 700, leadOutMs: 450)),
        preset("Page Turner", .smoothSweep, .init(entrance: way(.pageTurnFold3D, .left, ms: 420, .easeOutSnap), exit: way(.pageTurnFold3D, .right, ms: 380, .easeInRush), leadInMs: 420, leadOutMs: 380)),
        preset("Curtain Call", .smoothSweep, .init(entrance: way(.centerOutSplitCurtain, ms: 450), exit: way(.gravityCurtainDrop, ms: 380, .easeInRush), leadInMs: 450, leadOutMs: 400)),
        preset("Broken Signal", .instant, .init(entrance: way(.vhsTrackingWarp, ms: 420, .linear), exit: way(.glitchTearSnapOut, ms: 150, .linear), leadInMs: 420, leadOutMs: 200), .init(beats: [.shakeJitter: .init(intensity: 0.5)])),
        preset("Last Reel", .smoothSweep, .init(entrance: way(.filmBurnFlicker, ms: 600, .linear), exit: way(.irisCircleExpand, ms: 450, .easeInRush), leadInMs: 600, leadOutMs: 450)),
        preset("Venetian Noir", .smoothSweep, .init(entrance: way(.venetianBlinds, ms: 420), exit: way(.smokeMistEvaporate, ms: 550, .gentleDecel, 0.5), leadInMs: 420, leadOutMs: 550)),
        preset("Slam In, Whip Out", .instant, .init(entrance: way(.zoomOutSlam, ms: 320, .easeOutSnap), exit: way(.whipPanBlur, ms: 240, .easeInRush), leadInMs: 350, leadOutMs: 260), .init(popReturn: .init(.squashPop))),
        preset("Trailer Title", .smoothSweep, .init(entrance: way(.tracking, ms: 900), exit: way(.chromaticSplitExit, ms: 350, .easeInRush), leadInMs: 700, leadOutMs: 350)),
    ]
}
