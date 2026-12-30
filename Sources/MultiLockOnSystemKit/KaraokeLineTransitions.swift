import CoreGraphics
import Foundation

// MARK: - 19n Whole lines that enter, leave, and knock each other away

/// A way in or out that moves all of a line, with bars, sparks or light around it. After section 4 of
/// `docs/reference/karaoke_signature_fx_line_to_line_transitions_reference.md`, like everything in this file.
public enum KaraokeWholeLineTransition: String, CaseIterable, Codable, Sendable {
    /// From one edge of the picture to the other, with a faint wake.
    case conveyorRibbon
    /// Falls, gives way and springs up. A trapdoor opens below it at the end.
    case gravitySlamBounce
    /// Letters from the edges of the picture lock into place.
    case shatterReassembly
    /// Two thin bars open and uncover the line.
    case cinematicLetterbox
    /// Pulled in and stretched, and drawn together into one spark.
    case magneticVacuum
    /// Around its own middle, so the next line takes the same place.
    case pageFlipRevolving
    /// Behind a seam of light.
    case crossWipeCurtain
    case hyperBeamSweep, angelicWings, saberCrossCut, cycloneFunnel, cascadeCurtain, mirrorShatter, lockOnHUD
    case starfieldJump, mangaPanel, vhsTracking, dimensionalPortal, sumiBrush, scrollUnroll, battleShutter
    // 19u
    /// Letters float away in balloons that pop one after the other, or come in with them.
    case balloonFloatPop
    /// Flaps fall over each letter, like the sign in a station.
    case splitFlapBoard
    /// The line is folded and flies off as a paper plane.
    case paperPlaneFold
    /// Each syllable is on a card that turns over.
    case cardFlip
    /// A curtain or two spotlights, with confetti for the encore.
    case velvetCurtain

    // T1–T6 TV & Film
    case eyecatchPlate, previewCuts, celStack, filmLeader, storyboardToFinal, crtPowerOff
    // T7–T13 Battle
    case bladeRain, floorUppercut, flashStepApproach, chainHaul, decoySwap, wallBreak, cutInStrip
    // T14–T20 Mecha
    case catapultLaunch, dockingLatch, hangarLift, dropPods, selfDestruct, printHead, hingeUnfold
    // T21–T26 Magic
    case drawnHeartOrStar, grimoire, bloomingBud, keyholeOfLight, midnightStrike, teleportPad
    // T27–T32 Supernatural
    case swallowedByShadow, endlessSlidingDoors, candleOut, crowBurst, threadDescent, burningPaper
    // T33–T42 Romance & Everyday Life
    case loveLetter, passingTrain, umbrellaReveal, classroomCurtain, scatteredPhotos, calendarTear, chalkEraser, wakingEyes, windshieldWiper, shoreline
    // T43–T46 Stage
    case stageLift, lightByLight, mirrorBall, marchingBandSplit
    // T47–T52 Games
    case encounterSpiral, fallingBlocks, slotReels, craneClaw, bootLogo, pipePop
    // T53–T60 Comedy & Sport
    case twinkleInTheSky, cartoonDash, giantMallet, bananaSlip, fishingHook, driftPark, checkeredFlag, finishTape
    // 20m: the stylized ones keep the order of their numbers, so a group is not one run of cases.
    // T61–T67 Title Cards & Cinema
    case serifTitleCard, flashCardCuts, hugeLetters, redSlabTitles, jazzColorBlocks, recordScratch, freezeNameCard
    // T68–T78 Doors & Worlds
    case steelDoorSlam, shiftingCastleRooms, endlessTatamiRooms, doorInTheRuins, fourColorDoorDial, pinkDoor, truthGate, upsideDownCastle, sunbeamInTheRain, nameReturn, treeOvernight
    // T79–T88 Cards & Action
    case sealIntoCard, fiveSealedPieces, capsuleToss, twoFingerTeleport, shellOfSand, cloudSplitter, threeMachineCombine, armorFromStatue, fallingColony, spaceDivide
    // T89–T101
    case daysLeft, burntToWhiteAsh, centerStageMark, pictogramCrowd, cardSweep, todaysResult, pleaseStandBy, wrongShow, everyoneBackInside, splitPanelRally, conceptSketch, endlessLoop, goldLeafPainting

    public enum Group: String, CaseIterable, Sendable {
        case classic = "Classic", epic = "Epic", creative = "Stagecraft"
        case tvFilm = "TV & Film"
        case battle = "Battle"
        case mecha = "Mecha"
        case magic = "Magic"
        case supernatural = "Supernatural"
        case romance = "Romance & Everyday Life"
        case stage = "Stage"
        case games = "Games"
        case comedySport = "Comedy & Sport"
        // 20m
        case titleCards = "Title Cards & Cinema"
        case doorsWorlds = "Doors & Worlds"
        case cardsAction = "Cards & Action"
        case stageFlourish = "Stage & Flourish"

        public var kinds: [KaraokeWholeLineTransition] { KaraokeWholeLineTransition.allCases.filter { $0.group == self } }
    }

    public var group: Group {
        switch self {
        case .conveyorRibbon, .gravitySlamBounce, .shatterReassembly, .cinematicLetterbox, .magneticVacuum, .pageFlipRevolving, .crossWipeCurtain: .classic
        case .hyperBeamSweep, .angelicWings, .saberCrossCut, .cycloneFunnel, .cascadeCurtain, .mirrorShatter, .lockOnHUD,
             .starfieldJump, .mangaPanel, .vhsTracking, .dimensionalPortal, .sumiBrush, .scrollUnroll, .battleShutter: .epic
        case .balloonFloatPop, .splitFlapBoard, .paperPlaneFold, .cardFlip, .velvetCurtain: .creative
        case .eyecatchPlate, .previewCuts, .celStack, .filmLeader, .storyboardToFinal, .crtPowerOff: .tvFilm
        case .bladeRain, .floorUppercut, .flashStepApproach, .chainHaul, .decoySwap, .wallBreak, .cutInStrip: .battle
        case .catapultLaunch, .dockingLatch, .hangarLift, .dropPods, .selfDestruct, .printHead, .hingeUnfold: .mecha
        case .drawnHeartOrStar, .grimoire, .bloomingBud, .keyholeOfLight, .midnightStrike, .teleportPad: .magic
        case .swallowedByShadow, .endlessSlidingDoors, .candleOut, .crowBurst, .threadDescent, .burningPaper: .supernatural
        case .loveLetter, .passingTrain, .umbrellaReveal, .classroomCurtain, .scatteredPhotos, .calendarTear, .chalkEraser, .wakingEyes, .windshieldWiper, .shoreline: .romance
        case .stageLift, .lightByLight, .mirrorBall, .marchingBandSplit: .stage
        case .encounterSpiral, .fallingBlocks, .slotReels, .craneClaw, .bootLogo, .pipePop: .games
        case .twinkleInTheSky, .cartoonDash, .giantMallet, .bananaSlip, .fishingHook, .driftPark, .checkeredFlag, .finishTape: .comedySport
        case .serifTitleCard, .flashCardCuts, .hugeLetters, .redSlabTitles, .jazzColorBlocks, .recordScratch, .freezeNameCard, .daysLeft, .todaysResult, .pleaseStandBy, .wrongShow: .titleCards
        case .steelDoorSlam, .shiftingCastleRooms, .endlessTatamiRooms, .doorInTheRuins, .fourColorDoorDial, .pinkDoor, .truthGate, .upsideDownCastle, .sunbeamInTheRain,
             .nameReturn, .treeOvernight: .doorsWorlds
        case .sealIntoCard, .fiveSealedPieces, .capsuleToss, .twoFingerTeleport, .shellOfSand, .cloudSplitter, .threeMachineCombine, .armorFromStatue, .fallingColony,
             .spaceDivide, .burntToWhiteAsh, .cardSweep: .cardsAction
        case .centerStageMark, .pictogramCrowd, .everyoneBackInside, .splitPanelRally, .conceptSketch, .endlessLoop, .goldLeafPainting: .stageFlourish
        }
    }

    var isPack: Bool {
        switch group {
        case .classic, .epic, .creative: false
        default: true
        }
    }

    /// The ones of 20m. Each of their drawings says whether it is behind the letters.
    var isStylized: Bool {
        switch group {
        case .titleCards, .doorsWorlds, .cardsAction, .stageFlourish: true
        default: false
        }
    }

    /// Unit transitions which stagger in reading order and share the available lead.
    var pacedUnit: CascadeUnit? { isPack || isPaced ? ownUnit : nil }

    /// Stable T numbers follow the original 26 unnumbered transitions.
    public var number: Int? { isPack ? Self.allCases.firstIndex(of: self).map { $0 - 25 } : nil }
}

public enum KaraokeBeamPalette: String, CaseIterable, Codable, Sendable {
    case positronCannon, azureWave, crimsonGold, magentaParticle
}
public enum KaraokeBeamEmitter: String, CaseIterable, Codable, Sendable { case chargeOrb, cannon }
public enum KaraokeBeamSweep: String, CaseIterable, Codable, Sendable { case leftToRight, rightToLeft, twinClash, orbitalDrop }
public enum KaraokeSaberColor: String, CaseIterable, Codable, Sendable { case pink, emerald, gold }

/// What happens between two lines that are close.
public enum KaraokeLineHandoffMode: String, CaseIterable, Codable, Sendable {
    case none
    /// The next line pushes this one out of its place.
    case knockOff
    /// A blade of light cuts this line into bands, and the next line is behind it.
    case slashIntoPieces
    // 20f: 12 General Handoffs (H1–H12) — appended last
    case batonPass
    case sharedLetters
    case zipper
    case orbitSwap
    case gearMesh
    case dripAndPool
    case eclipsePass
    case tugOfWar
    case tagTeamSwing
    case seesawToss
    case samePoleMagnets
    case foldAndPass
    // 20f: 10 Stylized Handoffs (H13–H22) — appended last
    case mirrorPoseFusion
    case clapSwap
    case twilightBodySwap
    case otherSelf
    case crossCounter
    case equalTrade
    case worldlineShift
    case twoBirdsOneWing
    case hotAndColdSplash
    case purifyingArrow
}

/// Where the line that leaves is knocked to. The next one comes from the other side.
public enum KaraokeKnockOffDirection: String, CaseIterable, Codable, Sendable {
    case left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight

    /// Right and down on the screen, one long.
    public var vector: CGVector {
        let half = 0.5.squareRoot()
        return switch self {
        case .left: CGVector(dx: -1, dy: 0)
        case .right: CGVector(dx: 1, dy: 0)
        case .top: CGVector(dx: 0, dy: -1)
        case .bottom: CGVector(dx: 0, dy: 1)
        case .topLeft: CGVector(dx: -half, dy: -half)
        case .topRight: CGVector(dx: half, dy: -half)
        case .bottomLeft: CGVector(dx: -half, dy: half)
        case .bottomRight: CGVector(dx: half, dy: half)
        }
    }
}

/// How two lines hit each other.
public enum KaraokeKnockOffPhysics: String, CaseIterable, Codable, Sendable {
    /// The next line stops at its place, and this one speeds away.
    case billiardBump
    /// This line falls over its far corner.
    case dominoTopple
    /// Both move together, edge to edge.
    case slidingPush
    /// The next line goes a little too far and comes back.
    case springRicochet
    /// This line spins and falls out of the picture.
    case tumbleKnockAway
}

/// How a line comes in, goes out, and hands over to the next one.
public struct KaraokeLineTransitionConfig: Codable, Equatable, Hashable, Sendable {
    public static let bandRange = 2...4
    public static let windowRange = 100...1_000
    public static let durationRange = 150...1_200
    public static let usualWindowMs = 450
    public static let usualDurationMs = 450

    /// Nil leaves the side to the entrance and the exit of the choreography.
    public var entryTransition: KaraokeWholeLineTransition? {
        didSet { if entryTransition != nil { embeddedEntry = nil } }
    }
    public var exitTransition: KaraokeWholeLineTransition? {
        didSet { if exitTransition != nil { embeddedExit = nil } }
    }
    /// Between two lines that both have one, and in place of the transitions above.
    public var handoffMode: KaraokeLineHandoffMode {
        didSet { if handoffMode != .none { packHandoff = nil } }
    }
    // Keep the full pack payload out of the stack frame of every preset, including the 619 without one.
    // Indirection preserves value semantics and encodes just the spec under the original key.
    private indirect enum Embedded<Spec: Encodable & Hashable & Sendable>: Encodable, Hashable, Sendable {
        case spec(Spec)
        var value: Spec { switch self { case .spec(let value): value } }
        func encode(to encoder: Encoder) throws {
            try value.encode(to: encoder)
        }
    }
    private var embeddedHandoff: Embedded<KaraokePackHandoff>?
    private var embeddedEntry, embeddedExit: Embedded<KaraokePackTransition>?
    private enum CodingKeys: String, CodingKey {
        case entryTransition, exitTransition, handoffMode, knockOffDirection, knockOffPhysics, slashBandCount
        case handoffWindowMs, durationMs, beamPalette, emitter, sweep, saberColor, mirrorSeamFlip, cockpitHorizon
        case balloonsPopTogether, balloonStrings, cardFace, stageShow, encoreConfetti
        case embeddedEntry = "packEntryTransition", embeddedExit = "packExitTransition"
        case embeddedHandoff = "packHandoff"
    }
    public var packEntryTransition: KaraokePackTransition? {
        get { embeddedEntry?.value }
        set {
            if newValue != nil { entryTransition = nil }
            embeddedEntry = newValue.map { .spec($0.clamped()) }
        }
    }
    public var packExitTransition: KaraokePackTransition? {
        get { embeddedExit?.value }
        set {
            if newValue != nil { exitTransition = nil }
            embeddedExit = newValue.map { .spec($0.clamped()) }
        }
    }
    public var hasEntryTransition: Bool { entryTransition != nil || embeddedEntry != nil }
    public var hasExitTransition: Bool { exitTransition != nil || embeddedExit != nil }
    public var packHandoff: KaraokePackHandoff? {
        get { embeddedHandoff?.value }
        set {
            if newValue != nil { handoffMode = .none }
            embeddedHandoff = newValue.map { .spec($0.clamped()) }
        }
    }
    public var hasHandoff: Bool { handoffMode != .none || embeddedHandoff != nil }
    var sharesLetters: Bool { handoffMode == .sharedLetters || packHandoff?.usesSharedLetters == true }
    var handoffUnit: CascadeUnit? { packHandoff?.ownUnit ?? handoffMode.ownUnit }
    public var knockOffDirection: KaraokeKnockOffDirection
    public var knockOffPhysics: KaraokeKnockOffPhysics
    /// Of a line that is cut.
    public var slashBandCount: Int
    /// Lines that are further apart than this come and go on their own.
    public var handoffWindowMs: Int
    /// Of an entry or an exit.
    public var durationMs: Int

    /// No extra keys on old transitions. Each choice has a fallback for older documents.
    public var beamPalette: KaraokeBeamPalette?
    public var emitter: KaraokeBeamEmitter?
    public var sweep: KaraokeBeamSweep?
    public var saberColor: KaraokeSaberColor?
    public var mirrorSeamFlip: Bool?
    public var cockpitHorizon: Bool?
    /// 19u: whether all balloons pop at once, and whether they have strings.
    public var balloonsPopTogether: Bool?
    public var balloonStrings: Bool?
    public var cardFace: KaraokeCardFace?
    public var stageShow: KaraokeStageShow?
    public var encoreConfetti: Bool?

    public init(
        entry: KaraokeWholeLineTransition? = nil, exit: KaraokeWholeLineTransition? = nil, handoff: KaraokeLineHandoffMode = .none,
        packEntryTransition: KaraokePackTransition? = nil, packExitTransition: KaraokePackTransition? = nil,
        packHandoff: KaraokePackHandoff? = nil, direction: KaraokeKnockOffDirection = .left,
        physics: KaraokeKnockOffPhysics = .billiardBump, bands: Int = 3, windowMs: Int = usualWindowMs, durationMs: Int = usualDurationMs,
        beamPalette: KaraokeBeamPalette? = nil, emitter: KaraokeBeamEmitter? = nil, sweep: KaraokeBeamSweep? = nil,
        saberColor: KaraokeSaberColor? = nil, mirrorSeamFlip: Bool? = nil, cockpitHorizon: Bool? = nil,
        balloonsPopTogether: Bool? = nil, balloonStrings: Bool? = nil, cardFace: KaraokeCardFace? = nil, stageShow: KaraokeStageShow? = nil, encoreConfetti: Bool? = nil
    ) {
        (self.balloonsPopTogether, self.balloonStrings, self.cardFace) = (balloonsPopTogether, balloonStrings, cardFace)
        (self.stageShow, self.encoreConfetti) = (stageShow, encoreConfetti)
        (self.beamPalette, self.emitter, self.sweep) = (beamPalette, emitter, sweep)
        (self.saberColor, self.mirrorSeamFlip, self.cockpitHorizon) = (saberColor, mirrorSeamFlip, cockpitHorizon)
        func clamped(_ value: Int, _ range: ClosedRange<Int>) -> Int { min(max(value, range.lowerBound), range.upperBound) }
        (entryTransition, exitTransition, handoffMode, knockOffDirection, knockOffPhysics) = (entry, exit, packHandoff == nil ? handoff : .none, direction, physics)
        embeddedHandoff = packHandoff.map { .spec($0.clamped()) }
        (slashBandCount, handoffWindowMs, self.durationMs) = (clamped(bands, Self.bandRange), clamped(windowMs, Self.windowRange), clamped(durationMs, Self.durationRange))
        self.packEntryTransition = packEntryTransition
        self.packExitTransition = packExitTransition
    }

    public var isEmpty: Bool { !hasEntryTransition && !hasExitTransition && !hasHandoff }

    /// What this version does not know is left out, and numbers are put into their ranges.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), usual = Self()
        func read<Value: Decodable>(_ key: CodingKeys, _ usual: Value) -> Value { (try? c.decodeIfPresent(Value.self, forKey: key)) ?? usual }
        self.init(
            entry: try? c.decodeIfPresent(KaraokeWholeLineTransition.self, forKey: .entryTransition), exit: try? c.decodeIfPresent(KaraokeWholeLineTransition.self, forKey: .exitTransition),
            handoff: read(.handoffMode, .none), packEntryTransition: read(.embeddedEntry, nil), packExitTransition: read(.embeddedExit, nil),
            packHandoff: read(.embeddedHandoff, nil), direction: read(.knockOffDirection, usual.knockOffDirection), physics: read(.knockOffPhysics, usual.knockOffPhysics),
            bands: read(.slashBandCount, usual.slashBandCount), windowMs: read(.handoffWindowMs, usual.handoffWindowMs), durationMs: read(.durationMs, usual.durationMs),
            beamPalette: read(.beamPalette, nil), emitter: read(.emitter, nil), sweep: read(.sweep, nil),
            saberColor: read(.saberColor, nil), mirrorSeamFlip: read(.mirrorSeamFlip, nil), cockpitHorizon: read(.cockpitHorizon, nil),
            balloonsPopTogether: read(.balloonsPopTogether, nil), balloonStrings: read(.balloonStrings, nil), cardFace: read(.cardFace, nil),
            stageShow: read(.stageShow, nil), encoreConfetti: read(.encoreConfetti, nil)
        )
    }
}

// MARK: - Two lines and the time between them

/// A line that hands over to the next one. Both of them know the same times.
public struct KaraokeLineHandoff: Equatable, Hashable, Sendable {
    /// Two lines that follow each other at once still need some time, half of it before and half of it after the change.
    static let shortestMs = 360

    /// Of the line that leaves.
    public var config: KaraokeLineTransitionConfig
    /// From the end of one line to the start of the other, in whole hundredths of a second.
    public var gapMs: Int
    /// How long the text of the other line is, in pixels of the script. 0 when nobody measured it.
    public var partnerLength: Double
    /// 20f: text of the partner line, used by `H2` **Shared Letters** to match shared characters.
    public var partnerText: String

    public init(config: KaraokeLineTransitionConfig, gapMs: Int, partnerLength: Double = 0, partnerText: String = "") {
        (self.config, self.gapMs, self.partnerLength, self.partnerText) = (config, max(0, gapMs) / 10 * 10, partnerLength, partnerText)
    }

    /// From when the next line can be seen to when this one is gone.
    var lengthMs: Int { max(gapMs, Self.shortestMs) }
    /// How long the next line can be seen before this one was sung.
    var earlyMs: Int { (lengthMs - gapMs) / 20 * 10 }
    /// When they touch, from the start of the handoff: never before this line was sung.
    var contactMs: Int { earlyMs + gapMs / 20 * 10 }
    /// Before the next line is sung, and after this one was.
    var leadInMs: Int { gapMs + earlyMs }
    var leadOutMs: Int { lengthMs - earlyMs }
}

/// A line of a pair, such as Romaji and Japanese that are sung together.
public struct KaraokeTrackPair: Equatable, Hashable, Sendable {
    public var config: KaraokePairedTrackFXConfig
    /// False for the first one of the script, and for Romaji on the Karaoke page.
    public var isSecond: Bool

    public init(config: KaraokePairedTrackFXConfig, isSecond: Bool) { (self.config, self.isSecond) = (config, isSecond) }
}

/// What two texts do against each other while they are sung together. It does nothing to a line that is alone.
public struct KaraokePairedTrackFXConfig: Codable, Equatable, Hashable, Sendable {
    /// Pixels of a 720p video.
    public static let panRange = 0.0...60.0
    public static let usualPan = 18.0

    /// The second text goes from the color of sung syllables to the one of those that come next.
    public var opposingColorInversion: Bool
    /// How far the first text goes to the right of its place, and starts to the left of it. The second one goes the other way. 0 for still ones.
    public var counterPanDeltaPx: Double

    public init(opposingColorInversion: Bool = true, counterPanDeltaPx: Double = usualPan) {
        self.opposingColorInversion = opposingColorInversion
        self.counterPanDeltaPx = counterPanDeltaPx.isFinite ? min(max(counterPanDeltaPx, Self.panRange.lowerBound), Self.panRange.upperBound) : 0
    }

    public var isEmpty: Bool { !opposingColorInversion && counterPanDeltaPx == 0 }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            opposingColorInversion: (try? c.decodeIfPresent(Bool.self, forKey: .opposingColorInversion)) ?? false,
            counterPanDeltaPx: (try? c.decodeIfPresent(Double.self, forKey: .counterPanDeltaPx)) ?? 0
        )
    }
}

// MARK: - In an animation

extension KaraokeAnimation {
    /// The transitions of its choreography. A line without a choreography gets an empty one for them, which goes away with them.
    public var lineTransition: KaraokeLineTransitionConfig? {
        get { choreography?.transition }
        set { change(\.transition, newValue.flatMap { $0.isEmpty ? nil : $0 }) }
    }

    /// What its choreography does with a line that is sung at the same time.
    public var pairedTrackFX: KaraokePairedTrackFXConfig? {
        get { choreography?.pairedFX }
        set { change(\.pairedFX, newValue.flatMap { $0.isEmpty ? nil : $0 }) }
    }

    private mutating func change<Value>(_ part: WritableKeyPath<KaraokeLineChoreography, Value?>, _ value: Value?) {
        let empty = KaraokeLineChoreography(entrance: nil)
        guard choreography != nil || value != nil else { return }
        var choreography = choreography ?? empty
        choreography[keyPath: part] = value
        self.choreography = value == nil && choreography == empty ? nil : choreography
    }
}

// MARK: - In the animator

extension KaraokeLineAnimator {
    /// Around the whole line, also for a part of it.
    var frameBox: CGRect { wholeBox ?? box }

    /// The way of a text that has a partner, over all of its time: `\move(x-Δ,y,x+Δ,y)`, or the other way round.
    var pan: KaraokeTrack {
        guard let pair = place.pair, pair.config.counterPanDeltaPx > 0, durationMs > 0 else { return .constant(0) }
        let reach = pair.config.counterPanDeltaPx * unit * (pair.isSecond ? 1 : -1)
        return KaraokeTrack([(0, reach), (durationMs, -reach)])
    }

    /// The looks of the second text of a pair, with its two colors changed for each other.
    func paired(_ looks: [Look]) -> [Look] {
        guard let pair = place.pair, pair.isSecond, pair.config.opposingColorInversion, isSung else { return looks }
        return looks.map { look in
            guard var colors = look.colors else { return look }
            var look = look
            (colors.sung, colors.next) = (colors.next, colors.sung)
            look.colors = colors
            look.tags.append("\\1c\(colors.sung)\\2c\(colors.next)")
            return look
        }
    }

    /// Syllables where they are while they are sung, for everything that is drawn around them.
    func panned(_ pieces: [KaraokeLineLayout.Piece]) -> [KaraokeLineLayout.Piece] {
        let pan = pan
        guard pan.points.count > 1 else { return pieces }
        return pieces.map { piece in
            let away = pan.value(at: (piece.startCs + piece.endCs) * 5)
            var piece = piece
            if isVertical { piece.center.y += away } else { piece.center.x += away }
            return piece
        }
    }
}
