import CoreGraphics
import Foundation

// MARK: - 19h Pop-Off & Fall

/// What stays when a sung syllable pops off.
public enum PopOffStructure: String, CaseIterable, Codable, Sendable {
    /// Nothing: the letters themselves fall away.
    case detachOnly
    /// The whole karaoke line. A copy in the layer above pops off it.
    case twoLayerLeaveBehind
}

/// How much of a syllable pops off at once.
public enum DetachGranularity: String, CaseIterable, Codable, Sendable {
    case singleCharacter
    /// Two or three letters.
    case multiCharacterChunk
    case wholeSyllable

    /// Letters that go together. Never one letter alone behind a pair, as far as that works out.
    func chunks(of count: Int) -> [Range<Int>] {
        switch self {
        case .wholeSyllable: return count > 0 ? [0..<count] : []
        case .singleCharacter: return (0..<count).map { $0..<($0 + 1) }
        case .multiCharacterChunk:
            var chunks: [Range<Int>] = [], start = 0
            while start < count {
                let left = count - start, size = left <= 3 ? left : left == 4 ? 2 : 3
                chunks.append(start..<(start + size))
                start += size
            }
            return chunks
        }
    }
}

/// How the letters fly.
public enum PopOffPhysics: String, CaseIterable, Codable, Sendable {
    /// A little up, then down in a tumble: two moves.
    case gravityArcDrop
    /// Straight down, faster and faster: two moves.
    case straightPlunge
    /// Down and to the side.
    case windScatter
    /// Up, around, and smaller.
    case shrinkOutTumble
    /// `\frx` or `\fry` half around while they fall.
    case flip3DFall
    /// Up, out of focus.
    case floatUpEvaporate
}

public struct PopOffFallConfig: Codable, Equatable, Hashable, Sendable {
    public var structure: PopOffStructure
    public var granularity: DetachGranularity
    public var physics: PopOffPhysics
    /// How far they fly, and how fast.
    public var amount: KaraokeEffectAmount

    public init(
        structure: PopOffStructure = .twoLayerLeaveBehind, granularity: DetachGranularity = .singleCharacter, physics: PopOffPhysics = .gravityArcDrop,
        amount: KaraokeEffectAmount = KaraokeEffectAmount()
    ) {
        (self.structure, self.granularity, self.physics, self.amount) = (structure, granularity, physics, amount)
    }

    /// What this version does not know is an error, and the animation then has no Pop-Off.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            structure: try c.decode(PopOffStructure.self, forKey: .structure), granularity: try c.decode(DetachGranularity.self, forKey: .granularity),
            physics: try c.decode(PopOffPhysics.self, forKey: .physics), amount: (try? c.decodeIfPresent(KaraokeEffectAmount.self, forKey: .amount)) ?? KaraokeEffectAmount()
        )
    }
}

// MARK: - Their events

extension KaraokeLineAnimator {
    /// The parts of a syllable that pop off, each as a text of its own from when the syllable starts, or from when it leaves the copy
    /// that stays.
    /// - Parameter motion: What the syllable does besides.
    func detached(_ piece: KaraokeLineLayout.Piece, number: Int, shares: [Double]?, reach: Reach, motion: Motion) -> [Cell] {
        guard let config = animation.popOff, piece.endCs > piece.startCs else { return [] }
        let start = piece.startCs * 10, length = (piece.endCs - piece.startCs) * 10, amount = config.amount.safe, stays = config.structure == .twoLayerLeaveBehind
        let letters = Array(piece.text), edges = piece.edges(isVertical: isVertical), origin = (isVertical ? piece.center.y : piece.center.x) - piece.length / 2
        guard edges.count == letters.count else { return [] }
        let chunks = (detail.hasLetters ? config.granularity : .wholeSyllable).chunks(of: letters.count).filter { !letters[$0].allSatisfy(\.isWhitespace) }
        // The last one leaves before the syllable is over.
        let usual = config.granularity == .singleCharacter ? 48.0 : 72, step = min(usual / amount.speed, 0.8 * Double(length) / Double(max(1, chunks.count)))
        return chunks.enumerated().compactMap { place, chunk -> Cell? in
            let leaves = start + Int(step * Double(place) / 10) * 10, left = durationMs - leaves
            // At the end of the line they have to hurry.
            let life = min(left, max(200, Int(700 / amount.speed / 10) * 10)), flies = life >= 60
            guard flies || !stays else { return nil }
            let from = chunk.lowerBound == 0 ? origin : edges[chunk.lowerBound - 1], to = edges[chunk.upperBound - 1], middle = (from + to) / 2
            var flight = motion
            if flies {
                var dice = KaraokeDice(seed: seed, syllable: number, particle: 1_000 + place)
                fly(config.physics, from: leaves, life: life, strength: amount.intensity, isOdd: !(place + number).isMultiple(of: 2), dice: &dice, &flight)
            }
            flight.isFree = true
            var spot = reach
            (spot.edges, spot.first) = (Array(edges[chunk]), reach.first + chunk.lowerBound)
            return Cell(
                text: String(letters[chunk]), center: isVertical ? CGPoint(x: piece.center.x, y: middle) : CGPoint(x: middle, y: piece.center.y), motion: flight, reach: spot,
                phases: [0..<0, 0..<0, (stays ? leaves : start)..<(flies ? leaves + life : durationMs)], piece: piece,
                shares: shares.map { Array($0[chunk]) }, layer: stays && isSplit ? 2 : 1
            )
        }
    }

    /// What one flight adds to the motion of a text. Numbers are pixels of a 720p video.
    private func fly(_ physics: PopOffPhysics, from start: Int, life: Int, strength: Double, isOdd: Bool, dice: inout KaraokeDice, _ motion: inout Motion) {
        let end = start + life, side: Double = isOdd ? 1 : -1, px = unit * strength
        func time(_ share: Double) -> Int { start + Int(Double(life) * share / 10) * 10 }
        func path(_ points: [(share: Double, x: Double, y: Double)]) {
            // Down and to the right on the screen, also for a column.
            let right = KaraokeTrack(points.map { (time($0.share), $0.x * px) }), down = KaraokeTrack(points.map { (time($0.share), $0.y * px) })
            motion.slide = motion.slide.merged(with: isVertical ? down : right, +)
            motion.hop = motion.hop.merged(with: isVertical ? right : down.map { -$0 }, +)
        }
        func turn(_ degrees: Double) { motion.angle = motion.angle.merged(with: KaraokeTrack([(start, 0), (end, degrees)]), +) }
        var fades = 0.5
        switch physics {
        case .gravityArcDrop:
            let drift = side * dice.between(4, 16)
            path([(0, 0, 0), (0.3, 0.3 * drift, -18), (1, drift, 70)])
            turn(-side * dice.between(25, 65))
        case .straightPlunge: path([(0, 0, 0), (0.45, 0, 20), (1, 0, 85)])
        case .windScatter:
            path([(0, 0, 0), (1, side * dice.between(35, 55), dice.between(28, 40))])
            turn(side * dice.between(10, 30))
        case .shrinkOutTumble:
            path([(0, 0, 0), (1, side * dice.between(4, 12), -26)])
            turn(side * 90)
            motion.scale = motion.scale.merged(with: KaraokeTrack([(start, 1), (end, 0.3)]), *)
        case .flip3DFall:
            path([(0, 0, 0), (1, 0, 70)])
            let half = KaraokeTrack([(start, 0), (end, 180)])
            if isOdd { motion.spin = motion.spin.merged(with: half, +) } else { motion.lean = motion.lean.merged(with: half, +) }
        case .floatUpEvaporate:
            path([(0, 0, 0), (1, side * dice.between(0, 8), -55)])
            motion.blur = motion.blur.merged(with: KaraokeTrack([(start, 0), (end, 3 * unit)]), +)
            fades = 0.2
        }
        let there = KaraokeTrack([(time(fades), 1), (end, 0)])
        motion.show(there)
    }

    /// The copies that pop off a line that stays.
    func copies(_ pieces: [KaraokeLineLayout.Piece], rows: [CGRect], look: Look, escape: (String) -> String) -> [KaraokeAnimatedEvent] {
        guard animation.popOff?.structure == .twoLayerLeaveBehind else { return [] }
        let shares = shares(pieces, rows: rows), line = lineMotion
        var first = 0
        let cells = pieces.enumerated().flatMap { number, piece -> [Cell] in
            defer { first += piece.text.count }
            return detached(piece, number: number, shares: shares?[number], reach: reach(of: piece, rows: rows, first: first, count: 0), motion: line)
        }
        return events(of: cells, look: look, escape: escape)
    }
}
