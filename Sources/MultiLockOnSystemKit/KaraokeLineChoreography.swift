import Foundation

// MARK: - 19i How a whole line comes in and goes out

/// Where a line comes from and where it goes. After `docs/reference/karaoke_line_choreography.md`, like everything in this file.
public enum LineDirection: String, CaseIterable, Codable, Sendable {
    /// The usual one of the effect.
    case auto
    case left, right, up, down
    /// From the middle to both ends, and from both ends to the middle.
    case centerOut, edgesIn

    /// The other side of the picture.
    var mirrored: Self {
        switch self {
        case .left: .right
        case .right: .left
        default: self
        }
    }
}

/// How fast a transition is on its way: the acceleration of `\t(t1,t2,accel,…)`.
public enum EasingCurve: String, CaseIterable, Codable, Sendable {
    case linear, easeOutSnap, easeInRush, gentleDecel
    /// Two `\t` in a row: a little too far, and back.
    case springOvershoot
    /// 19r: like something that falls.
    case gravity

    /// Of the first part, for the one with two.
    public var accel: Double {
        switch self {
        case .linear: 1
        case .easeOutSnap: 0.4
        case .easeInRush: 2.4
        case .gentleDecel: 0.6
        case .springOvershoot: 0.45
        case .gravity: KaraokeRotateDown.gravity
        }
    }

    /// Of the way back to rest.
    static let settling = 0.7

    /// The same way, seen from its end.
    var reversed: Self {
        switch self {
        case .linear, .springOvershoot: self
        case .easeOutSnap, .gentleDecel: .easeInRush
        case .easeInRush, .gravity: .easeOutSnap
        }
    }
}

/// What moves as one piece.
public enum CascadeUnit: String, CaseIterable, Codable, Sendable { case wholeLine, perWord, perSyllable, perCharacter }

/// Which piece is the first one.
public enum CascadeOrder: String, CaseIterable, Codable, Sendable {
    case leftToRight, rightToLeft, centerOut, edgesIn
    /// Looks random, and is always the same for a line and an effect.
    case seededRandom

    /// The places of the pieces, in the order that they move.
    public func places(_ count: Int, lineIndex: Int = 0, effect: KaraokeLineEffect = .fade) -> [Int] {
        guard count > 0 else { return [] }
        let usual = Array(0..<count)
        /// How far from the middle, in halves of a place. Of two that are as far, the left one is first.
        func sorted(_ isFirst: (Int, Int) -> Bool) -> [Int] {
            usual.sorted { one, other in
                let (near, far) = (abs(2 * one - count + 1), abs(2 * other - count + 1))
                return near == far ? one < other : isFirst(near, far)
            }
        }
        switch self {
        case .leftToRight: return usual
        case .rightToLeft: return usual.reversed()
        case .centerOut: return sorted(<)
        case .edgesIn: return sorted(>)
        case .seededRandom:
            var dice = KaraokeDice(seed: KaraokeDice.seed(effect.rawValue), syllable: lineIndex, particle: count), places = usual
            for place in places.indices.dropFirst().reversed() { places.swapAt(place, min(place, Int(dice.roll() * Double(place + 1)))) }
            return places
        }
    }
}

/// What happens when the next line is close.
public enum LineCollisionMode: String, CaseIterable, Codable, Sendable {
    /// Both lines wait for each other, also on two rows.
    case clampToGap
    /// On two rows, a line comes in while the one before it is still sung.
    case allowCrossfadeInDualRow
}

/// How lines take turns. The first line of a song is odd.
public enum AlternatingStagingMode: String, CaseIterable, Codable, Sendable {
    case none
    /// Odd lines from the left and even ones from the right.
    case alternateSides
    /// Odd lines from above and even ones from below.
    case alternateTopBottom
    /// Odd and even lines each have a row of their own, and come from different sides.
    case dualRowStaging
}

/// What lines do that belong to a sung one and have no syllables: a translation, or its kanji.
public enum PairedTrackSyncMode: String, CaseIterable, Codable, Sendable {
    case off
    /// All that the sung line does.
    case mirrorExact
    /// At the same time, but only a soft fade and a small slide, so a translation can be read.
    case softComplementary
}

/// The way in or the way out.
public struct LineTransitionSpec: Codable, Equatable, Hashable, Sendable {
    public static let durationRange = 100...1_200
    public static let staggerRange = 15...80
    public static let intensityRange = 0.0...1.0
    public static let usualIntensity = 0.65

    public var effect: KaraokeLineEffect
    public var direction: LineDirection
    /// Of each piece.
    public var durationMs: Int
    public var easing: EasingCurve
    public var intensity: Double
    public var unit: CascadeUnit
    public var order: CascadeOrder
    /// From piece to piece. The whole line has no use for it.
    public var staggerMs: Int

    public init(
        _ effect: KaraokeLineEffect = .fade, direction: LineDirection = .auto, durationMs: Int = 350, easing: EasingCurve = .easeOutSnap,
        intensity: Double = usualIntensity, unit: CascadeUnit = .wholeLine, order: CascadeOrder = .leftToRight, staggerMs: Int = 30
    ) {
        (self.effect, self.direction, self.durationMs, self.easing) = (effect, direction, durationMs, easing)
        (self.intensity, self.unit, self.order, self.staggerMs) = (intensity, unit, order, staggerMs)
    }

    /// Also for values from a file that someone edited.
    var safe: Self {
        var copy = self
        copy.durationMs = min(max(durationMs, Self.durationRange.lowerBound), Self.durationRange.upperBound)
        copy.staggerMs = min(max(staggerMs, Self.staggerRange.lowerBound), Self.staggerRange.upperBound)
        copy.intensity = intensity.isFinite ? min(max(intensity, Self.intensityRange.lowerBound), Self.intensityRange.upperBound) : Self.usualIntensity
        return copy
    }

    /// The same way back.
    var reversed: Self {
        var copy = self
        copy.easing = easing.reversed
        return copy
    }

    /// An effect that this version does not know is an error, and the line then goes without. Everything else has a usual value.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), usual = Self()
        func read<Value: Decodable>(_ key: CodingKeys, _ usual: Value) -> Value { (try? c.decodeIfPresent(Value.self, forKey: key)) ?? usual }
        self.init(
            try c.decode(KaraokeLineEffect.self, forKey: .effect), direction: read(.direction, usual.direction), durationMs: read(.durationMs, usual.durationMs),
            easing: read(.easing, usual.easing), intensity: read(.intensity, usual.intensity), unit: read(.unit, usual.unit), order: read(.order, usual.order),
            staggerMs: read(.staggerMs, usual.staggerMs)
        )
        self = safe
    }

    /// How an effect looks best before anybody changes it.
    public static func usual(_ effect: KaraokeLineEffect, isExit: Bool) -> Self {
        var spec = Self(effect, easing: isExit ? .easeInRush : .easeOutSnap)
        switch effect {
        case .fade, .blur, .blurDissolveExit: spec.easing = isExit ? .linear : .gentleDecel
        case .scale, .elasticAccordion, .dropBounce: spec.easing = isExit ? .easeInRush : .springOvershoot
        case .wipe, .curtainSplitCenter, .centerOutSplitCurtain, .blindsVenetian, .venetianBlinds, .irisCircleExpand, .diagonalWipe:
            (spec.easing, spec.durationMs) = (.gentleDecel, 450)
        case .diagonalKatanaSlash: (spec.easing, spec.durationMs) = (.easeInRush, 240)
        case .movingSpotlightWindow: (spec.easing, spec.durationMs) = (.linear, 700)
        case .smokeMistEvaporate: (spec.easing, spec.durationMs) = (.gentleDecel, 600)
        case .filmBurnFlicker, .vhsTrackingWarp: (spec.easing, spec.durationMs) = (.linear, 500)
        case .glitchTearSnapOut: (spec.easing, spec.durationMs) = (.linear, 120)
        case .whipPanBlur: spec.durationMs = 260
        case .splitCharStagger, .carouselArc3D, .typewriterReveal: spec.unit = .perCharacter
        case .scatterAssemble, .shatterScatterOut, .tornadoVortex, .freezeShatter: (spec.unit, spec.durationMs, spec.staggerMs) = (.perCharacter, 450, 15)
        case .mosaicTileReveal: (spec.unit, spec.order, spec.durationMs) = (.perCharacter, .seededRandom, 180)
        // 19r: out of a picture they fall, and into it they slow down.
        case .cartwheelDrop360, .somersaultDrop360, .spiralDrop360: (spec.easing, spec.unit, spec.durationMs, spec.staggerMs) = (isExit ? .gravity : .gentleDecel, .perSyllable, 520, 45)
        case .lineDrop360: (spec.easing, spec.durationMs, spec.staggerMs) = (isExit ? .gravity : .gentleDecel, 620, 45)
        default: break
        }
        return spec
    }
}

/// How a line comes in and goes out: each side has its own effect, before the first syllable is sung and after the last one.
/// `LineChoreographyConfig` in the reference.
public struct KaraokeLineChoreography: Codable, Equatable, Hashable, Sendable {
    public static let leadRange = 0...1_000
    public static let usualLeadMs = 350
    /// What stays free between two lines.
    static let clearanceMs = 20

    /// Nil when the line has none, and then only the effects of the first slot are there.
    public var entrance: LineTransitionSpec?
    /// Only used while the sides are not linked.
    public var exit: LineTransitionSpec?
    /// Whether the line goes out the way it came in.
    public var isLinked: Bool
    /// How long before the first syllable and after the last one the line can be seen.
    public var leadInMs: Int
    public var leadOutMs: Int
    public var collisionMode: LineCollisionMode
    public var staging: AlternatingStagingMode
    /// Whether a line that takes turns leaves on the side that it came from.
    public var mirrorsExit: Bool
    public var pairedSync: PairedTrackSyncMode
    // 19n: nil without any, as in everything that was saved before.
    /// Ways in and out with bars, sparks or light, and what happens between two lines that are close.
    public var transition: KaraokeLineTransitionConfig?
    /// What this line and another one do that are sung together.
    public var pairedFX: KaraokePairedTrackFXConfig?

    public init(
        entrance: LineTransitionSpec? = LineTransitionSpec(), exit: LineTransitionSpec? = nil, isLinked: Bool? = nil, leadInMs: Int = usualLeadMs,
        leadOutMs: Int = usualLeadMs, collisionMode: LineCollisionMode = .allowCrossfadeInDualRow, staging: AlternatingStagingMode = .none, mirrorsExit: Bool = false,
        pairedSync: PairedTrackSyncMode = .off, transition: KaraokeLineTransitionConfig? = nil, pairedFX: KaraokePairedTrackFXConfig? = nil
    ) {
        (self.entrance, self.exit, self.isLinked) = (entrance, exit, isLinked ?? (exit == nil))
        (self.leadInMs, self.leadOutMs, self.collisionMode) = (leadInMs, leadOutMs, collisionMode)
        (self.staging, self.mirrorsExit, self.pairedSync) = (staging, mirrorsExit, pairedSync)
        (self.transition, self.pairedFX) = (transition, pairedFX)
    }

    /// The way out that the line has.
    public var shownExit: LineTransitionSpec? { isLinked ? entrance?.reversed : exit }

    public var hasLanes: Bool { staging == .dualRowStaging }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), usual = Self()
        func read<Value: Decodable>(_ key: CodingKeys, _ usual: Value) -> Value { (try? c.decodeIfPresent(Value.self, forKey: key)) ?? usual }
        func lead(_ key: CodingKeys) -> Int { min(max(read(key, Self.usualLeadMs), Self.leadRange.lowerBound), Self.leadRange.upperBound) }
        self.init(
            entrance: try? c.decodeIfPresent(LineTransitionSpec.self, forKey: .entrance), exit: try? c.decodeIfPresent(LineTransitionSpec.self, forKey: .exit),
            isLinked: read(.isLinked, usual.isLinked), leadInMs: lead(.leadInMs), leadOutMs: lead(.leadOutMs), collisionMode: read(.collisionMode, usual.collisionMode),
            staging: read(.staging, usual.staging), mirrorsExit: read(.mirrorsExit, false), pairedSync: read(.pairedSync, usual.pairedSync),
            transition: try? c.decodeIfPresent(KaraokeLineTransitionConfig.self, forKey: .transition), pairedFX: try? c.decodeIfPresent(KaraokePairedTrackFXConfig.self, forKey: .pairedFX)
        )
    }
}

// MARK: - A line among the others

/// Where a line is in its song, and how much time there is around it.
public struct KaraokeLinePlace: Equatable, Hashable, Sendable {
    /// One text on the screen.
    public struct Span: Equatable, Hashable, Sendable {
        public var startMs: Int
        public var endMs: Int
        /// Whether it has a choreography on two rows.
        public var hasLanes: Bool
        /// False for a text that takes no turn, such as a translation.
        public var isSung: Bool
        /// Lines in different parts of the picture, such as its top and its bottom, do not wait for each other.
        public var zone: Int
        // 19n
        /// Romaji hands over to Romaji, and Japanese to Japanese.
        public var track: Int
        /// Of the text, in pixels of the script. 0 when nobody measured it.
        public var length: Double
        /// 20f: raw text of the line for `H2` **Shared Letters** matching.
        public var text: String
        public var transition: KaraokeLineTransitionConfig?
        public var pairedFX: KaraokePairedTrackFXConfig?

        public init(
            startMs: Int, endMs: Int, hasLanes: Bool = false, isSung: Bool = true, zone: Int = 0, track: Int = 0, length: Double = 0, text: String = "", choreography: KaraokeLineChoreography? = nil
        ) {
            (self.startMs, self.endMs, self.hasLanes, self.isSung, self.zone) = (startMs, max(startMs, endMs), hasLanes, isSung, zone)
            (self.track, self.length, self.text, transition, pairedFX) = (track, length, text, choreography?.transition, choreography?.pairedFX)
        }
    }

    /// From 0. An even number is an odd line, as people count.
    public var index: Int
    /// Nil without a line there.
    public var gapBeforeMs: Int?
    public var gapAfterMs: Int?
    /// Only to lines on the same row, which are two places away.
    public var laneGapBeforeMs: Int?
    public var laneGapAfterMs: Int?
    // 19n
    /// With the line before it, and with the one after it. Nil for a line that comes or goes on its own.
    public var handoffBefore: KaraokeLineHandoff?
    public var handoffAfter: KaraokeLineHandoff?
    /// Nil for a line that nobody sings another text to.
    public var pair: KaraokeTrackPair?
    /// 20e: what its scene does while the scene of another line is on screen.
    var scene = KaraokeScenePlan.alone

    public init(index: Int = 0, gapBeforeMs: Int? = nil, gapAfterMs: Int? = nil, laneGapBeforeMs: Int? = nil, laneGapAfterMs: Int? = nil) {
        (self.index, self.gapBeforeMs, self.gapAfterMs) = (index, gapBeforeMs, gapAfterMs)
        (self.laneGapBeforeMs, self.laneGapAfterMs) = (laneGapBeforeMs, laneGapAfterMs)
    }

    /// A line that nobody has to wait for.
    public static let alone = Self()

    /// A pause that is longer than this is between two songs, and the next line is the first one again.
    static let songGapMs = 10_000

    /// The place of every span. Two that are on screen at the same time belong together, so neither waits for the other.
    public static func places(of spans: [Span]) -> [Self] {
        let order = spans.indices.sorted { (spans[$0].startMs, $0) < (spans[$1].startMs, $1) }
        var numbers = Array(repeating: 0, count: spans.count), next = 0, last: Span?
        for place in order where spans[place].isSung {
            let span = spans[place]
            if let last, span.startMs - last.endMs > songGapMs { next = 0 }
            // Two sung texts of the same moment, such as romaji and kanji, take the same turn.
            if let last, isPaired(last, span) { next = max(0, next - 1) }
            (numbers[place], next, last) = (next, next + 1, span)
        }
        let handoffs = handoffs(spans, order)
        return spans.indices.map { place in
            let own = spans[place]
            var all: (before: Int?, after: Int?) = (nil, nil), lane = all
            for other in spans.indices where other != place && spans[other].zone == own.zone {
                let gap = gaps(own, spans[other])
                guard gap.before != nil || gap.after != nil else { continue }
                func least(_ a: Int?, _ b: Int?) -> Int? { a.map { a in b.map { min(a, $0) } ?? a } ?? b }
                all = (least(all.before, gap.before), least(all.after, gap.after))
                let isOnOtherLane = own.hasLanes && spans[other].hasLanes && spans[other].isSung && !(numbers[other] - numbers[place]).isMultiple(of: 2)
                if !isOnOtherLane { lane = (least(lane.before, gap.before), least(lane.after, gap.after)) }
            }
            var result = Self(index: numbers[place], gapBeforeMs: all.before, gapAfterMs: all.after, laneGapBeforeMs: lane.before, laneGapAfterMs: lane.after)
            (result.handoffBefore, result.handoffAfter) = (handoffs[place]?.before, handoffs[place]?.after)
            // 19n: of three texts that are sung together, the third one does what the first one does.
            if own.isSung, let config = own.pairedFX, !config.isEmpty {
                let partners = order.filter { $0 != place && spans[$0].isSung && isPaired(own, spans[$0]) }
                if !partners.isEmpty { result.pair = KaraokeTrackPair(config: config, isSecond: !partners.count { $0 < place }.isMultiple(of: 2)) }
            }
            return result
        }
    }

    /// 19n: every line that hands over to the next one of its track. Both of them need a handoff of their own, so no line moves that
    /// nobody chose one for. Lines on two rows never meet.
    private static func handoffs(_ spans: [Span], _ order: [Int]) -> [Int: (before: KaraokeLineHandoff?, after: KaraokeLineHandoff?)] {
        func hands(_ span: Span) -> Bool { span.isSung && !span.hasLanes && span.transition?.hasHandoff == true }
        var result: [Int: (before: KaraokeLineHandoff?, after: KaraokeLineHandoff?)] = [:]
        for (number, place) in order.enumerated() where hands(spans[place]) {
            let own = spans[place], later = order[(number + 1)...].filter { spans[$0].isSung && spans[$0].zone == own.zone && !isPaired(own, spans[$0]) && spans[$0].endMs > own.endMs }
            guard let config = own.transition, let next = later.min(by: { (spans[$0].startMs, spans[$0].track == own.track ? 0 : 1) < (spans[$1].startMs, spans[$1].track == own.track ? 0 : 1) }),
                  hands(spans[next]), result[next]?.before == nil else { continue }
            let gap = spans[next].startMs - own.endMs
            guard (0...config.handoffWindowMs).contains(gap) else { continue }
            let sharesLetters = config.sharesLetters
            result[place, default: (nil, nil)].after = KaraokeLineHandoff(config: config, gapMs: gap, partnerLength: spans[next].length, partnerText: sharesLetters ? spans[next].text : "")
            result[next, default: (nil, nil)].before = KaraokeLineHandoff(config: config, gapMs: gap, partnerLength: own.length, partnerText: sharesLetters ? own.text : "")
        }
        return result
    }

    /// The time between a line and one before or after it. None is left when one of them starts before the other one ends. A line that
    /// is there all the time has to share the picture anyway.
    private static func gaps(_ own: Span, _ other: Span) -> (before: Int?, after: Int?) {
        if other.endMs <= own.startMs { return (own.startMs - other.endMs, nil) }
        if other.startMs >= own.endMs { return (nil, other.startMs - own.endMs) }
        if isPaired(own, other) { return (nil, nil) }
        return (other.startMs < own.startMs && other.endMs < own.endMs ? 0 : nil, other.startMs > own.startMs && other.endMs > own.endMs ? 0 : nil)
    }

    /// Whether two texts are sung at the same time: most of the longer one is also in the other.
    static func isPaired(_ one: Span, _ other: Span) -> Bool {
        let shared = min(one.endMs, other.endMs) - max(one.startMs, other.startMs)
        return shared > 0 && shared * 5 >= max(one.endMs - one.startMs, other.endMs - other.startMs) * 4
    }
}

extension KaraokeLineChoreography {
    /// How much of the time around a line it may use. Two lines share what is between them, and a bit stays free.
    static func clamped(_ leadMs: Int, gapMs: Int?) -> Int {
        let lead = min(max(leadMs, leadRange.lowerBound), leadRange.upperBound)
        return gapMs.map { min(lead, max(0, ($0 - clearanceMs) / 2)) } ?? lead
    }

    /// The leads of a line at its place, in whole hundredths of a second.
    /// - Parameter usesLanes: False for a text that is on the same row each time, whatever the sung line does.
    public func leads(at place: KaraokeLinePlace, startMs: Int = .max, usesLanes: Bool = true) -> (inMs: Int, outMs: Int) {
        let crosses = usesLanes && hasLanes && collisionMode == .allowCrossfadeInDualRow
        // 19n: two lines that meet share all of the time between them.
        let before = (handsOver ? place.handoffBefore?.leadInMs : nil) ?? Self.clamped(leadInMs, gapMs: crosses ? place.laneGapBeforeMs : place.gapBeforeMs)
        let after = (handsOver ? place.handoffAfter?.leadOutMs : nil) ?? Self.clamped(leadOutMs, gapMs: crosses ? place.laneGapAfterMs : place.gapAfterMs)
        return (min(before, max(0, startMs)) / 10 * 10, after / 10 * 10)
    }

    /// Which row a line is on: 0 for the usual one.
    public func lane(at place: KaraokeLinePlace) -> Int { hasLanes ? abs(place.index) % 2 : 0 }

    /// The two ways of a line at its place, with the side that it takes there.
    public func transitions(at place: KaraokeLinePlace) -> (entrance: LineTransitionSpec?, exit: LineTransitionSpec?) {
        let isOdd = place.index.isMultiple(of: 2)
        var (entrance, exit) = (entrance?.safe, shownExit?.safe)
        switch staging {
        case .none: break
        case .alternateSides, .dualRowStaging:
            // The side that someone chose is the one of the first line.
            func side(_ direction: LineDirection) -> LineDirection {
                let first = direction == .right ? LineDirection.right : .left
                return isOdd ? first : first.mirrored
            }
            let from = side(entrance?.direction ?? .left)
            entrance?.direction = from
            exit?.direction = mirrorsExit ? from : from.mirrored
        case .alternateTopBottom:
            let from: LineDirection = isOdd ? .up : .down
            entrance?.direction = from
            exit?.direction = mirrorsExit ? from : isOdd ? .down : .up
        }
        return (entrance, exit)
    }

    /// What a text without syllables does beside a sung line. Nil when it stays as it is.
    public var paired: Self? {
        var copy = self
        switch pairedSync {
        case .off: return nil
        case .mirrorExact: break
        case .softComplementary:
            func soft(_ spec: LineTransitionSpec?) -> LineTransitionSpec? {
                spec.map { LineTransitionSpec(.slide, direction: $0.direction, durationMs: max(300, $0.durationMs), easing: $0.easing == .springOvershoot ? .gentleDecel : $0.easing, intensity: 0.2) }
            }
            (copy.entrance, copy.exit, copy.isLinked) = (soft(entrance), soft(shownExit), false)
            copy.transition = nil
        }
        // 19n: only sung texts are pairs.
        copy.pairedFX = nil
        // It stays on its own row and only takes the same turns.
        if copy.staging == .dualRowStaging { copy.staging = .alternateSides }
        return copy
    }

    /// Whether a side needs events for single words, syllables or letters.
    var splitsLine: Bool {
        [entrance, shownExit].contains { $0.map { $0.shownUnit != .wholeLine || $0.effect == .splitHalfConverge } ?? false }
            || hasOwnUnits { _ in true }
    }
    /// Whether the places of single letters count.
    var needsLetters: Bool { [entrance, shownExit].contains { $0?.shownUnit == .perCharacter } || hasOwnUnits { $0 == .perCharacter } }
    /// 19n: whether it has something to do with a line that is close.
    var handsOver: Bool { transition?.hasHandoff == true }
    private func hasOwnUnits(_ fits: (CascadeUnit) -> Bool) -> Bool {
        [transition?.entryTransition, transition?.exitTransition].contains { $0?.ownUnit.map(fits) == true }
            || [transition?.packEntryTransition, transition?.packExitTransition].contains { $0?.ownUnit.map(fits) == true }
            || (transition?.handoffUnit.map(fits) == true)
    }
}

extension KaraokeAnimation {
    /// How long a line can be seen before and after its own times when no other one is close, for a player that shows only this line.
    public func shownLeads(startMs: Int) -> (inMs: Int, outMs: Int) { choreography?.leads(at: .alone, startMs: startMs) ?? (0, 0) }
}

extension LineTransitionSpec {
    /// Some effects only make sense with letters. As a whole line, all of them then move at the same time.
    public var shownUnit: CascadeUnit { isAlwaysLetters ? .perCharacter : unit }
    public var isAlwaysLetters: Bool { effect.movesLetters || effect == .typewriterReveal }

    /// The sides to choose from, besides the usual one. Empty for an effect that has none.
    public var directions: [LineDirection] {
        switch effect {
        case .slide, .shearSkewSlide, .whipPanBlur, .smokeMistEvaporate, .gravityCurtainDrop, .carouselArc3D, .splitCharStagger:
            // One piece has no middle to come from.
            [.left, .right, .up, .down] + (shownUnit == .wholeLine ? [] : [.centerOut, .edgesIn])
        case .wipe: [.left, .right, .up, .down, .centerOut, .edgesIn]
        case .curtainSplitCenter, .centerOutSplitCurtain: [.centerOut, .edgesIn, .up]
        case .diagonalWipe, .diagonalKatanaSlash, .pageTurnFold3D: [.left, .right]
        // Which way it turns, like a wheel that rolls there.
        case .cartwheelDrop360, .spiralDrop360, .lineDrop360: [.left, .right]
        case .flip3D: [.left, .right, .up, .down]
        case .dropBounce: [.up, .down]
        case .fade, .blur, .blurDissolveExit, .filmBurnFlicker, .splitHalfConverge, .irisCircleExpand, .blindsVenetian, .venetianBlinds, .movingSpotlightWindow,
             .typewriterReveal, .scale, .zoomOutSlam, .elasticAccordion, .tracking, .mosaicTileReveal, .mirrorReflection, .tornadoVortex, .scatterAssemble,
             .shatterScatterOut, .freezeShatter, .vhsTrackingWarp, .glitchTearSnapOut, .chromaticSplitExit, .somersaultDrop360: []
        }
    }
}
