import CoreGraphics
import Foundation

// MARK: - 21i What is above what in a karaoke line

/// The layers of a karaoke line, from the lowest one up. A player sorts the events of one layer by their start, so what has to stay below
/// something else needs a lower layer, whatever starts later.
///
///     0    stage       backdrops, Line Scenes and the large shapes that an effect draws behind its syllable
///     1    particles   sparks, petals, drops, bubbles, bokeh, dust, shards and what a landing guide throws up
///     2…   texts       the glow, the translation, Romaji and Japanese, and ruby, each on the layer that it had above 0
///     +1   of a text   syllables while they are sung, and the trail of the guide
///     +2   of a text   the guide, and effects that cross the letters: blades, beams, bolts and props
///
/// Loose bits are always particles. An effect that draws both puts each of its parts where it belongs. A line without particles keeps the
/// layers that it had before 21i, so its file stays the same byte for byte.
enum KaraokeLayerOrder {
    static let stage = 0
    static let particles = 1

    /// How many layers all texts of a line move up, to have the stage and the particles below their glow.
    static func room(hasStage: Bool, hasParticles: Bool) -> Int { hasParticles ? particles + 1 : hasStage ? stage + 1 : 0 }
}

extension KaraokeAnimation {
    /// Whether a line with it has particles, at its place among the other lines. All texts of the line then make room for them.
    func drawsParticles(at place: KaraokeLinePlace = .alone) -> Bool {
        particles != nil || customRecipes.contains { !$0.emitters.isEmpty } || !foodAnimalFX.isEmpty || thematicFX.contains(where: \.kind.isActive) || signatures.contains(where: \.drawsParticles)
            || packSungFX.contains(where: \.drawsParticles) || syllableSungFX.contains(where: \.kind.drawsParticles) || guideDrawsParticles || choreography?.drawsParticles(at: place) == true
    }

    /// What the guide throws up where it lands, and on its way.
    private var guideDrawsParticles: Bool {
        guard hasGuide else { return false }
        if guideMotion?.packMovement?.drawsParticles == true || guideMotion?.packTrail?.drawsParticles == true { return true }
        if bounceImpact != nil || scattersSyllables { return true }
        return switch guideMotion?.movement {
        case .wireAndGas, .bikeSlide, .spinningClash: true
        default: false
        }
    }
}

extension KaraokeSignatureFX {
    var drawsParticles: Bool {
        switch kind {
        case .windSweptStardust, .syllableToMist, .driveParticleSurge, .dropInCollisionExplode: true
        case .octagonalBarrier: option == .neutralizeShatter
        case .prismaticWing: option != .asymmetricSurge
        case .plasmaWings, .cyberJack, .powerAura, .seraphPlume, .missileSwarm: true
        case .elementalForce: element != .none && element != .thornyVine
        case .balloonInflatePop, .neonTubeIgnite, .kintsugiCrackGlow, .constellationMap, .terminalCursor, .mercuryDrip, .rubberHoseMarch: true
        default: false
        }
    }
}

extension KaraokeSungFXKind {
    var drawsParticles: Bool { Self.loose.contains(self) }

    /// Found once by drawing each of them into nothing, for every kind of syllable that has shapes of its own.
    private static let loose = Set(allCases.filter { kind in
        !kind.isLineWide && [(false, false), (false, true), (true, false), (true, true)].contains { isLast, isLoud in
            let stage = KaraokeSungStage(
                index: 0, key: kind.rawValue, engine: KaraokeEffectVariationEngine(lineID: 0, userSeed: 0), center: CGPoint(x: 400, y: 200), unit: 1, half: 40, high: 17, start: 400, length: 600,
                lineEnd: 2_000, before: CGPoint(x: -80, y: 0), after: isLast ? nil : CGPoint(x: 80, y: 0), isLast: isLast, isHeld: isLoud, isLoud: isLoud
            )
            var pass = KaraokeSungPass(stage, turn: nil, layers: (KaraokeLayerOrder.stage, KaraokeLayerOrder.particles + 1), pixel: 1)
            kind.drawSyllable(stage, KaraokeSungFX(kind).inks, &pass)
            return pass.shapes.contains { $0.event.layer == KaraokeLayerOrder.particles }
        }
    })
}

extension KaraokeLineChoreography {
    /// The same when nobody knows the lines beside it.
    var canDrawParticles: Bool { drawsParticles(at: .alone) || transition?.handoffMode.drawsParticles == true || transition?.packHandoff?.drawsParticles == true }

    /// A line that hands over to another one has no transition of its own on that side.
    func drawsParticles(at place: KaraokeLinePlace) -> Bool {
        guard let transition else { return false }
        return [(place.handoffBefore, transition.entryTransition, true), (place.handoffAfter, transition.exitTransition, false)].contains { handoff, own, isArrival in
            if handsOver, let handoff { return handoff.config.handoffMode.drawsParticles || handoff.config.packHandoff?.drawsParticles == true }
            if let pack = isArrival ? transition.packEntryTransition : transition.packExitTransition { return pack.drawsParticles }
            return own.map { transition.drawsParticles($0, isArrival: isArrival) } == true
        }
    }
}

private extension KaraokeLineTransitionConfig {
    func drawsParticles(_ kind: KaraokeWholeLineTransition, isArrival: Bool) -> Bool {
        switch kind {
        case .magneticVacuum: !isArrival
        case .hyperBeamSweep, .angelicWings, .cycloneFunnel, .cascadeCurtain, .balloonFloatPop, .paperPlaneFold, .cardFlip: true
        case .mirrorShatter: mirrorSeamFlip != true
        case .velvetCurtain: encoreConfetti == true
        default: kind.isPack && KaraokeTransitionPack.drawsParticles(kind)
        }
    }
}

private extension KaraokeLineHandoffMode {
    var drawsParticles: Bool {
        switch self {
        case .none, .knockOff, .slashIntoPieces, .eclipsePass, .tagTeamSwing, .samePoleMagnets, .foldAndPass, .worldlineShift: false
        case .batonPass, .sharedLetters, .zipper, .orbitSwap, .gearMesh, .dripAndPool, .tugOfWar, .seesawToss, .mirrorPoseFusion, .clapSwap, .twilightBodySwap, .otherSelf, .crossCounter,
             .equalTrade, .twoBirdsOneWing, .hotAndColdSplash, .purifyingArrow: true
        }
    }
}
