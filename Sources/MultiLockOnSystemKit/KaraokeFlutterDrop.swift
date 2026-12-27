import CoreGraphics
import Foundation

// MARK: - 19r A guide that flies like a butterfly

/// The guide beats its wings on every hop and leans into its way. Nil in everything that was saved before 19r.
public struct KaraokeFlutterDrop: Codable, Equatable, Hashable, Sendable {
    public enum Flight: String, CaseIterable, Codable, Sendable {
        case single
        /// Two smaller ones follow the first.
        case trailingSwarm

        public var title: String {
            switch self {
            case .single: "Single Guide"
            case .trailingSwarm: "Three-Butterfly Swarm"
            }
        }
    }

    public var flight: Flight
    /// Letters that were sung come off, tumble down to the left and leave pollen behind.
    public var scattersSyllables: Bool

    public init(_ flight: Flight = .single, scattersSyllables: Bool = false) { (self.flight, self.scattersSyllables) = (flight, scattersSyllables) }

    private enum CodingKeys: String, CodingKey { case flight, scattersSyllables }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init((try? c.decodeIfPresent(Flight.self, forKey: .flight)) ?? .single, scattersSyllables: (try? c.decodeIfPresent(Bool.self, forKey: .scattersSyllables)) ?? false)
    }

    // MARK: Its wings

    /// How wide it is with closed wings.
    static let closed = 0.45
    /// Degrees, in the middle of a hop.
    static let bank = 13.0
    /// Milliseconds of a beat: open, closed and open again.
    static let beatMs = 190.0

    /// The wings in a part of a way that has whole beats, so they are open where the guide lands.
    /// - Parameters:
    ///   - ms: How long the whole way takes.
    ///   - window: The part of it. The times of the changes count from its start.
    static func flaps(over ms: Int, in window: Range<Int>, more: Int = 0) -> (first: Double, changes: [(from: Int, to: Int, share: Double)]) {
        guard ms >= 80, !window.isEmpty else { return (1, []) }
        let beats = min(12, max(1, Int((Double(ms) / beatMs).rounded()) + more)), half = Double(ms) / Double(2 * beats)
        func wing(_ at: Double) -> Double {
            let phase = (at / half).truncatingRemainder(dividingBy: 2)
            return 1 - (1 - closed) * (phase <= 1 ? phase : 2 - phase)
        }
        var changes: [(from: Int, to: Int, share: Double)] = [], last = window.lowerBound
        for turn in 1...(2 * beats) {
            let at = Int((Double(turn) * half).rounded())
            guard at > last else { continue }
            let to = min(at, window.upperBound)
            changes.append((last - window.lowerBound, to - window.lowerBound, to == at ? (turn.isMultiple(of: 2) ? 1 : closed) : wing(Double(to))))
            last = to
            if to == window.upperBound { break }
        }
        return (wing(Double(window.lowerBound)), changes)
    }
}

extension CompositeVectorIcon {
    /// The one that a Flutter-Drop starts with.
    public static let luminousButterfly = bounceGuides.first { $0.name == "Luminous Ink Butterfly" }
}

extension KaraokeAnimation {
    /// Whether letters come off once they were sung. A Pop-Off that takes them off does it instead.
    var scattersSyllables: Bool { hasGuide && guideMotion?.flutterDrop?.scattersSyllables == true && popOff?.structure != .detachOnly }
    /// Whether nothing of a syllable stays in the line.
    var detachesSyllables: Bool { popOff?.structure == .detachOnly || scattersSyllables }

    /// A guide that starts to flutter is the butterfly, unless it was one already. Without it, the guide stays what it is.
    public mutating func setFlutterDrop(_ flutter: KaraokeFlutterDrop?) {
        if flutter != nil, guideMotion?.flutterDrop == nil, guideIcon?.name != CompositeVectorIcon.luminousButterfly?.name { setGuideIcon(CompositeVectorIcon.luminousButterfly) }
        setGuide(\.flutterDrop, flutter)
    }
}

// MARK: - The two that follow

extension KaraokeLineAnimator {
    /// One straight part of the way of a butterfly that follows.
    struct SwarmStep {
        var startCs: Int
        var endCs: Int
        var from: CGPoint
        var to: CGPoint
        var fade = ""
        var angles: (first: Double, last: Double) = (0, 0)
        var flaps: (first: Double, changes: [(from: Int, to: Int, share: Double)])
        /// Of the size of the first one, and how many of its layers it has.
        var size: Double
        var layers: Int
    }

    /// They fly the arcs of the first one a little later, a little higher and behind it, and never land.
    /// - Parameter room: How many events they may have. Without enough of it there is only one, or none.
    func swarm(behind arcs: [KaraokeGuideHopArc], room: Int, fly: (SwarmStep) -> [KaraokeAnimatedEvent]) -> [KaraokeAnimatedEvent] {
        guard let last = arcs.last, room > 0 else { return [] }
        let steps = 2 * arcs.count + 1, both = min(3, room / (2 * steps)), count = both > 0 ? 2 : 1, layers = both > 0 ? both : min(1, room / steps)
        guard layers > 0 else { return [] }
        // The last one is the lowest.
        return (1...count).reversed().flatMap { number -> [KaraokeAnimatedEvent] in
            let lag = 8 * number, size = number == 1 ? 0.72 : 0.54, behind = Double(-13 * number) * unit, above = Double(8 * number) * unit
            func placed(_ point: CGPoint) -> CGPoint { isVertical ? CGPoint(x: point.x + above, y: point.y + behind) : CGPoint(x: point.x + behind, y: point.y - above) }
            var events: [KaraokeAnimatedEvent] = []
            func add(_ from: CGPoint, _ to: CGPoint, _ startCs: Int, _ endCs: Int, over way: Range<Int>, fade: String = "", angles: (Double, Double) = (0, 0)) {
                let end = min(endCs, durationCs)
                guard end - startCs >= 2 else { return }
                let share = Double(end - startCs) / Double(endCs - startCs)
                events += fly(SwarmStep(
                    startCs: startCs, endCs: end, from: from, to: CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share), fade: fade, angles: angles,
                    flaps: KaraokeFlutterDrop.flaps(over: way.count * 10, in: ((startCs - way.lowerBound) * 10)..<((end - way.lowerBound) * 10), more: number), size: size, layers: layers
                ))
            }
            for (place, arc) in arcs.enumerated() {
                let next = arcs.indices.contains(place + 1) ? arcs[place + 1] : nil, start = arc.startCs + lag, end = (next?.startCs ?? arc.endCs) + lag, middle = (start + end) / 2
                var way = arc
                way.to = next?.from ?? arc.to
                let lean = (isVertical || way.to.x >= way.from.x ? -1 : 1) * KaraokeFlutterDrop.bank, fade = place == 0 ? "\\fad(80,0)" : ""
                add(placed(way.from), placed(way.point(at: 0.5)), start, middle, over: start..<max(start + 1, end), fade: fade, angles: (0, lean))
                add(placed(way.point(at: 0.5)), placed(way.to), middle, end, over: start..<max(start + 1, end), angles: (lean, 0))
            }
            let start = last.endCs + lag, end = placed(last.to), rise = Double(14 + 8 * number) * unit
            add(end, isVertical ? CGPoint(x: end.x + rise, y: end.y + rise) : CGPoint(x: end.x + rise, y: end.y - rise), start, start + 36, over: start..<(start + 36), fade: "\\fad(0,200)")
            return events
        }
    }

    // MARK: Letters that come off

    /// When a syllable comes apart: once it was sung. The last one of a line may have to start a little earlier.
    func leavesAt(_ piece: KaraokeLineLayout.Piece) -> Int {
        let start = piece.startCs * 10, end = piece.endCs * 10
        return min(end, max(start + max(10, (end - start) / 20 * 10), durationMs - 420))
    }

    /// Its letters, one after the other: a little up, and then in a tumble down to the left.
    func scattered(_ piece: KaraokeLineLayout.Piece, number: Int, shares: [Double]?, reach: Reach, motion: Motion) -> [Cell] {
        let letters = Array(piece.text), edges = piece.edges(isVertical: isVertical), origin = (isVertical ? piece.center.y : piece.center.x) - piece.length / 2, apart = leavesAt(piece)
        guard edges.count == letters.count, durationMs - apart >= 60 else { return [] }
        let chunks = (detail.hasLetters ? DetachGranularity.singleCharacter : .wholeSyllable).chunks(of: letters.count).filter { !letters[$0].allSatisfy(\.isWhitespace) }
        let step = min(60, Double(max(0, durationMs - apart - 300)) / Double(max(1, chunks.count)))
        return chunks.enumerated().map { place, chunk in
            let leaves = apart + Int(step * Double(place) / 10) * 10, end = min(durationMs, leaves + 760)
            let from = chunk.lowerBound == 0 ? origin : edges[chunk.lowerBound - 1], to = edges[chunk.upperBound - 1], middle = (from + to) / 2
            var flight = motion, spot = reach, dice = KaraokeDice(seed: seed, syllable: number, particle: 3_000 + place)
            let left = dice.between(38, 62) * unit, down = dice.between(58, 84) * unit, lift = leaves + max(20, (end - leaves) / 40 * 10)
            func path(_ first: Double, _ second: Double) -> KaraokeTrack { course([(leaves, 0), (lift, first), (end, second)]) }
            let across = path(-0.2 * left, -left), falls = path(-0.14 * down, down)
            flight.add(\.slide, isVertical ? falls : across)
            flight.add(\.hop, isVertical ? across : falls.map { -$0 })
            // Against the clock, because it goes to the left.
            flight.add(\.angle, course([(leaves, 0), (end, dice.between(130, 260))]))
            flight.grow(course([(leaves, 1), (end, 0.6)]))
            flight.add(\.blur, course([(lift, 0), (end, 2 * unit)]))
            flight.show(course([(lift, 1), (end, 0)]))
            flight.isFree = true
            (spot.edges, spot.first) = (Array(edges[chunk]), reach.first + chunk.lowerBound)
            return Cell(
                text: String(letters[chunk]), center: isVertical ? CGPoint(x: piece.center.x, y: middle) : CGPoint(x: middle, y: piece.center.y), motion: flight, reach: spot,
                phases: [0..<0, 0..<0, apart..<end], piece: piece, shares: shares.map { Array($0[chunk]) }
            )
        }
    }

    /// Small lights that drift after the letters and go out.
    func pollenEvents(_ pieces: [KaraokeLineLayout.Piece], look: Look, limit: Int) -> [KaraokeAnimatedEvent] {
        guard animation.scattersSyllables, let colors = look.colors, limit > 0 else { return [] }
        let sung = pieces.filter { $0.endCs > $0.startCs }, color = animation.paintedGuide?.signalColorHex.flatMap { ASSExporter.assColorCode(fromHex: $0) } ?? colors.sung
        let light = Self.mix(color, "&HFFFFFF&", 0.6), drawing = Self.fromCorner(KaraokeParticleShape.bokeh.drawing)
        let groups = sung.enumerated().map { number, piece in
            (0..<(detail.isThin ? 2 : 4)).compactMap { place -> KaraokeAnimatedEvent? in
                var dice = KaraokeDice(seed: seed, syllable: number, particle: 4_000 + place)
                let start = leavesAt(piece) / 10 + 5 * place, end = min(durationCs, start + Int(dice.between(70, 105))), life = (end - start) * 10
                guard end - start >= 12 else { return nil }
                let along = (Double(place) / 3 - 0.5) * piece.length * dice.between(0.5, 0.9), away = dice.between(-0.2, 0.25) * fontSize, size = dice.between(3.5, 6.5) * 5 * unit
                let from = isVertical ? CGPoint(x: piece.center.x + away, y: piece.center.y + along) : CGPoint(x: piece.center.x + along, y: piece.center.y - away)
                let to = CGPoint(x: from.x - dice.between(26, 58) * unit, y: from.y + dice.between(18, 46) * unit)
                func pair(_ point: CGPoint) -> String { "\(Self.pixels(point.x)),\(Self.pixels(point.y))" }
                func wide(_ part: Double) -> String { "\\fscx\(Self.pixels(size * part))\\fscy\(Self.pixels(size * part))" }
                return KaraokeAnimatedEvent(
                    startCs: start, endCs: end, layer: KaraokeLayerOrder.particles,
                    text: "{\\an5\\move(\(pair(from)),\(pair(to)))\\1c\(light)\\3c\(color)\\3a&H60&\\bord\(Self.pixels(1.2 * unit))\\shad0\(Self.blurTag(1.6 * unit))\(wide(1))"
                        + "\\fad(60,\(life / 2))\\t(0,\(life),\(wide(0.4)))\\p1}\(drawing){\\p0}"
                )
            }
        }
        return Self.fitting(groups, limit: limit)
    }

    /// Everything that a landing leaves behind: what it sets off, and the pollen of the letters.
    var landsWithShapes: Bool { animation.bounceImpact != nil || (animation.hasGuide && animation.guideMotion?.flutterDrop != nil) }

    func landingEvents(_ pieces: [KaraokeLineLayout.Piece], look: Look, limit: Int) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        let pollen = pollenEvents(pieces, look: look, limit: animation.bounceImpact == nil ? limit : limit / 2)
        var struck = bounceImpactEvents(pieces, look: look, limit: limit - pollen.count)
        struck.below += pollen
        return struck
    }
}
