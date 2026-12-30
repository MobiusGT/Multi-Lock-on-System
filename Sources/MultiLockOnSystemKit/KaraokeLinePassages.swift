import CoreGraphics
import Foundation

// MARK: - 19i The ways in and out of a line

extension KaraokeLineAnimator {
    /// The ways that a line takes in, and those that it takes out.
    struct Ways: Equatable {
        var entrances: [LineTransitionSpec] = []
        var exits: [LineTransitionSpec] = []
        /// 19n: at most one for each side.
        var stages: [Stage] = []

        var isEmpty: Bool { entrances.isEmpty && exits.isEmpty && stages.isEmpty }
        var needsLetters: Bool { (entrances + exits + stages.map(\.spec)).contains { $0.shownUnit == .perCharacter } }
    }

    /// A part of the text that moves as one.
    struct Unit {
        var pieces: Range<Int>
        var box: CGRect
        /// From -1 at the start of its row to 1 at its end.
        var share: Double
        /// 20f: character for per-character handoffs such as `H2` **Shared Letters**.
        var letter: Character? = nil
    }

    /// The way in or the way out, with a time for each unit of the line. Times are milliseconds from the start of the line.
    struct Passage {
        var spec: LineTransitionSpec
        var isArrival: Bool
        var units: [Unit]
        /// The unit of every letter of every piece.
        var places: [[Int]]
        /// How long each unit takes, and when it starts.
        var length: Int
        var starts: [Int]
        /// 19n: nil for a way of `LineTransitionSpec`.
        var stage: Stage?
        /// 20n: how far each unit is from the same letter of the other line, for **Shared Letters**.
        var letterDeltas: [Int: Double] = [:]

        func unit(_ piece: Int, _ letter: Int = 0) -> Int { places[piece].isEmpty ? 0 : places[piece][min(letter, places[piece].count - 1)] }
        func start(_ piece: Int, _ letter: Int = 0) -> Int { starts[unit(piece, letter)] }
        /// The letter that a syllable follows when it goes as one text: the first one to come, or the last one to leave.
        func lead(_ piece: Int) -> Int {
            let letters = places[piece].indices
            return (isArrival ? letters.min { start(piece, $0) < start(piece, $1) } : letters.max { start(piece, $0) < start(piece, $1) }) ?? 0
        }
        /// When its last unit has arrived, or its first one leaves.
        var settles: Int { isArrival ? (starts.max() ?? 0) + length : starts.min() ?? 0 }
    }

    /// Gives each side what it has of a choreography, and of the effects that came with it. Those of before stay with the line, except
    /// that a line cannot have its letters in two places.
    mutating func takeWays() {
        if splits == nil { splits = animation.splitsSyllables }
        let own = stages
        ways.stages = own
        var turns = animation.choreography?.transitions(at: place)
        // 19n: one side has one way.
        for stage in own { if stage.isArrival { turns?.entrance = nil } else { turns?.exit = nil } }
        func divide(_ effects: [KaraokeLineEffect: KaraokeEffectAmount], _ spec: LineTransitionSpec?, isExit: Bool) -> ([KaraokeLineEffect: KaraokeEffectAmount], [LineTransitionSpec]) {
            var rest = effects, ways = spec.map { [$0] } ?? []
            if let spec { rest[spec.effect] = nil }
            for effect in KaraokeLineEffect.allCases {
                guard let amount = rest[effect]?.safe, effect.isPassage || (spec != nil || own.contains { $0.isArrival != isExit }) && (effect.splitsLine || effect == .typewriterReveal) else { continue }
                var way = LineTransitionSpec.usual(effect, isExit: isExit)
                (way.durationMs, way.intensity) = (Int(Double(way.durationMs) / amount.speed), way.intensity * amount.intensity)
                rest[effect] = nil
                ways.append(way)
            }
            // Its picture in the water is an event of its own.
            if let spec, spec.effect == .mirrorReflection { rest[spec.effect] = KaraokeEffectAmount(speed: 900 / Double(spec.durationMs)).safe }
            return (rest, ways)
        }
        (animation.entrances, ways.entrances) = divide(animation.entrances, turns?.entrance, isExit: false)
        (animation.exits, ways.exits) = divide(animation.exits, turns?.exit, isExit: true)
    }

    var needsLetters: Bool { animation.needsLetters || ways.needsLetters }

    // MARK: Units and times

    func along(_ box: CGRect) -> ClosedRange<Double> { isVertical ? box.minY...box.maxY : box.minX...box.maxX }

    private func box(of piece: KaraokeLineLayout.Piece, row: CGRect) -> CGRect {
        isVertical ? CGRect(x: row.minX, y: piece.center.y - piece.length / 2, width: row.width, height: piece.length)
            : CGRect(x: piece.center.x - piece.length / 2, y: row.minY, width: piece.length, height: row.height)
    }

    func row(of piece: KaraokeLineLayout.Piece, _ rows: [CGRect]) -> Int { rows.firstIndex { $0.insetBy(dx: -1, dy: -1).contains(piece.center) } ?? 0 }

    /// Divides the line, and says which unit each letter belongs to.
    private func units(_ spec: LineTransitionSpec, _ pieces: [KaraokeLineLayout.Piece], rows: [CGRect]) -> (units: [Unit], places: [[Int]]) {
        let rows = rows.isEmpty ? [box] : rows, numbers = pieces.map { row(of: $0, rows) }
        func share(_ box: CGRect, _ row: Int) -> Double {
            let (own, whole) = (along(box), along(rows[row])), half = (whole.upperBound - whole.lowerBound) / 2
            return half > 0 ? min(1, max(-1, ((own.lowerBound + own.upperBound) / 2 - whole.lowerBound - half) / half)) : 0
        }
        /// Units of whole pieces, which start where `isFirst` says so.
        func groups(_ isFirst: (Int) -> Bool) -> (units: [Unit], places: [[Int]]) {
            let firsts = pieces.indices.filter { $0 == 0 || isFirst($0) }, ends = firsts.dropFirst() + [pieces.count]
            let units = zip(firsts, ends).map { first, end in
                let box = pieces[first..<end].indices.reduce(CGRect.null) { $0.union(box(of: pieces[$1], row: rows[numbers[$1]])) }
                return Unit(pieces: first..<end, box: box, share: share(box, numbers[first]))
            }
            return (units, units.enumerated().flatMap { number, unit in unit.pieces.map { Array(repeating: number, count: max(1, pieces[$0].text.count)) } })
        }
        switch spec.shownUnit {
        case .wholeLine where spec.effect == .splitHalfConverge:
            func isLate(_ place: Int) -> Bool { share(box(of: pieces[place], row: rows[numbers[place]]), numbers[place]) >= 0 }
            return groups { numbers[$0] != numbers[$0 - 1] || isLate($0) != isLate($0 - 1) }
        case .wholeLine: return groups { _ in false }
        case .perWord: return groups { numbers[$0] != numbers[$0 - 1] || !pieces[$0].space.isEmpty }
        case .perSyllable: return groups { _ in true }
        case .perCharacter:
            var units: [Unit] = []
            let places = pieces.enumerated().map { number, piece -> [Int] in
                let row = rows[numbers[number]]
                var left = along(box(of: piece, row: row)).lowerBound
                return zip(piece.text, piece.edges(isVertical: isVertical)).map { letter, edge in
                    defer { left = edge }
                    if !letter.isWhitespace || units.isEmpty {
                        let spot = isVertical ? CGRect(x: row.minX, y: left, width: row.width, height: max(1, edge - left)) : CGRect(x: left, y: row.minY, width: max(1, edge - left), height: row.height)
                        units.append(Unit(pieces: number..<(number + 1), box: spot, share: share(spot, numbers[number]), letter: letter))
                    }
                    return units.count - 1
                }
            }
            return (units, places)
        }
    }

    /// How long the line has for a unit before anything of it is sung, or after all of it was.
    private func spare(_ pieces: some Collection<KaraokeLineLayout.Piece>, isArrival: Bool) -> Int {
        guard isSung else { return durationCs / 2 * 10 }
        return isArrival ? (pieces.map(\.startCs).min() ?? 0) * 10 : durationMs - (pieces.map(\.endCs).max() ?? 0) * 10
    }

    /// Every way of the line. All units together take no more than half of it.
    func passages(_ pieces: [KaraokeLineLayout.Piece], rows: [CGRect]) -> [Passage] {
        guard !ways.isEmpty, !pieces.isEmpty, durationCs >= 4 else { return [] }
        return ways.entrances.compactMap { passage($0, isArrival: true, units($0, pieces, rows: rows), pieces) }
            + ways.exits.compactMap { passage($0, isArrival: false, units($0, pieces, rows: rows), pieces) }
            + ways.stages.compactMap { stage in
                var spec = stage.spec
                let parts = units(spec, pieces, rows: rows)
                // 19u: a long line does not take longer than a short one, so its letters are all there before it is sung.
                if case .transition(let kind) = stage.kind, kind.pacedUnit != nil {
                    let room = min(durationCs / 2 * 10, max(100, spare(pieces, isArrival: stage.isArrival)))
                    spec.staggerMs = min(spec.staggerMs, 6 * room / 10 / max(1, parts.units.count - 1))
                } else if case .handoff(let handoff) = stage.kind, stage.isArrival, handoff.config.handoffUnit != nil {
                    let room = spare(pieces, isArrival: true)
                    if room >= 40 { spec.durationMs = min(spec.durationMs, room) }
                }
                var passage = passage(spec, isArrival: stage.isArrival, parts, pieces, isPatient: stage.isHandoff)
                passage?.stage = stage
                if case .handoff(let handoff) = stage.kind, handoff.config.sharesLetters {
                    let frame = frameBox, own = isVertical ? frame.height : frame.width
                    // Pack columns compare the same full-width forms that the layout gave the units.
                    let partner = isVertical && handoff.config.packHandoff != nil ? KaraokeEngine.verticalForms(handoff.partnerText) : handoff.partnerText
                    passage?.letterDeltas = KaraokeSharedLettersMatcher.alongDeltas(
                        ownUnits: parts.units, partnerText: partner, ownLength: own, partnerLength: handoff.partnerLength > 1 ? handoff.partnerLength : own,
                        frame: frame, isVertical: isVertical, isArrival: stage.isArrival
                    )
                }
                return passage
            }
    }

    /// - Parameter isPatient: 19n: whether it takes its time even when a syllable is sung meanwhile.
    private func passage(
        _ spec: LineTransitionSpec, isArrival: Bool, _ parts: (units: [Unit], places: [[Int]]), _ pieces: [KaraokeLineLayout.Piece], isPatient: Bool = false
    ) -> Passage? {
        let count = parts.units.count, half = durationCs / 2 * 10, isTyped = spec.effect == .typewriterReveal
        guard count > 0 else { return nil }
        var ranks = Array(repeating: 0, count: count)
        for (rank, place) in spec.order.places(count, lineIndex: place.index, effect: spec.effect).enumerated() { ranks[place] = isArrival ? rank : count - 1 - rank }
        var length = isTyped ? 10 : min(max(10, spec.durationMs / 10 * 10), half)
        // Letters that move at the same time have no order. A typewriter needs one, so its time is divided between them.
        let wanted = spec.unit != .wholeLine ? Double(spec.staggerMs) : isTyped ? Double(spec.durationMs) / Double(count) : 0
        var step = min(wanted, Double(half - length) / Double(max(1, count - 1)))
        // A little faster when that is all it takes for a syllable to be there before it is sung.
        let shares: [Double] = zip(parts.units, ranks).map { unit, rank in
            let needed: Double = step * Double(rank) + Double(length)
            return Double(spare(pieces[unit.pieces], isArrival: isArrival)) / needed
        }
        let squeeze: Double = isPatient ? 1 : shares.filter { $0 >= 0.5 && $0 < 1 }.min() ?? 1
        (length, step) = (max(10, Int(Double(length) * squeeze / 10) * 10), step * squeeze)
        let starts = ranks.map { rank in
            let late = Int(step * Double(rank) / 10) * 10
            return isArrival ? late : durationMs - late - length
        }
        return Passage(spec: spec, isArrival: isArrival, units: parts.units, places: parts.places, length: length, starts: starts)
    }

    /// The motion of a line in one text, with all of its ways.
    /// - Parameter sung: From the first syllable to the end of the last one, in milliseconds.
    func wholeMotion(sung: Range<Int>?) -> Motion {
        var motion = lineMotion
        for (specs, isArrival) in [(ways.entrances, true), (ways.exits, false)] {
            for var spec in specs {
                // Letters cannot move here, so they come and go together.
                if spec.shownUnit != .wholeLine || spec.effect == .splitHalfConverge { spec.effect = spec.effect.movesLetters || spec.effect == .typewriterReveal || spec.effect == .splitHalfConverge ? .fade : spec.effect }
                spec.unit = .wholeLine
                let unit = Unit(pieces: 0..<0, box: box, share: 0), half = durationCs / 2 * 10
                let free = sung.map { isArrival ? $0.lowerBound : durationMs - $0.upperBound } ?? half
                var length = min(max(10, spec.durationMs / 10 * 10), half)
                if free < length, free * 2 >= length { length = max(10, free / 10 * 10) }
                let start = isArrival ? 0 : durationMs - length
                let passage = Passage(spec: spec, isArrival: isArrival, units: [unit], places: [], length: length, starts: [start])
                add(passage, 0, at: start, isClear: free >= length, to: &motion)
            }
        }
        for passage in wholeStages(sung: sung) { add(passage, 0, at: passage.starts[0], isClear: isClear(passage, sung: sung), to: &motion) }
        return motion
    }

    /// 19n: the ways of a line in one text that move all of it.
    func wholeStages(sung: Range<Int>?) -> [Passage] {
        ways.stages.map { stage in
            let half = durationCs / 2 * 10, free = sung.map { stage.isArrival ? $0.lowerBound : durationMs - $0.upperBound } ?? half
            var length = min(max(10, stage.spec.durationMs / 10 * 10), half), stage = stage
            if !stage.isHandoff, free < length, free * 2 >= length { length = max(10, free / 10 * 10) }
            stage.spec.unit = .wholeLine
            return Passage(
                spec: stage.spec, isArrival: stage.isArrival, units: [Unit(pieces: 0..<0, box: box, share: 0)], places: [], length: length,
                starts: [stage.isArrival ? 0 : durationMs - length], stage: stage
            )
        }
    }

    private func isClear(_ passage: Passage, sung: Range<Int>?) -> Bool {
        guard let sung else { return true }
        return passage.isArrival ? passage.length <= sung.lowerBound : passage.starts[0] >= sung.upperBound
    }
}

// MARK: - 19i What each effect does

extension KaraokeLineAnimator {
    /// Something that hides a part of a text, or draws it more than once, while it comes in or goes out.
    struct Veil {
        enum Kind: Equatable {
            /// A straight edge. The text is there on this side of it first, or last.
            case edge(LineDirection)
            /// Across a row or column, starting at its baseline.
            case fromBaseline
            /// Three separate cropped views, or stacked ink, shadow and fill.
            case preview, cels
            /// From the middle to both sides, along the direction of reading or across it.
            case split(isAcross: Bool)
            /// From both ends to the middle, with `\iclip`.
            case hole
            /// From the middle to both ends and up and down at once.
            case box
            case circle
            /// An edge that leans: so many pixels along for each one down.
            case slash(Double, isMirrored: Bool)
            /// Bands of the row that open one like the other.
            case slats(Int, fromMiddle: Bool)
            /// Three bands that jump from side to side, and three that drift apart. Pixels.
            case tear(Double), drift(Double)
            /// 19n: a row in pieces that move apart: how many, and how far the first one goes along the row and away from it. Pixels.
            case slices(Int, along: Double, rise: Double)
            /// Cyan and magenta copies, and how far they go.
            case ghosts(Double)
            /// A window with light that passes over a faint line.
            case light
        }

        var kind: Kind
        var isArrival: Bool
        var window: Range<Int>
        /// The unit with everything around it that is drawn.
        var frame: CGRect
        /// From 0, where nothing can be seen, to 1.
        var open: KaraokeTrack

        /// Whether the text is not where the line says.
        var movesText: Bool {
            switch kind {
            case .tear, .drift, .ghosts, .slices, .cels: true
            default: false
            }
        }
    }

    /// A point that a text turns around for some time.
    struct Pivot {
        var window: Range<Int>
        var point: CGPoint
        /// 19n: whether `\frx` turns around it too, not only `\frz` and `\fry`.
        var isForLean = false
    }

    /// Adds a way to the motion of a text. Numbers are pixels of a 720p video at the usual intensity.
    /// - Parameters:
    ///   - time: When it starts.
    ///   - isClear: Whether nothing of the text is sung meanwhile. Then its events can be cut, for what a player cannot do in one.
    ///   - center: 19n: the middle of the text, for one that is only a part of the line.
    func add(_ passage: Passage, _ place: Int, at time: Int, isClear: Bool, to motion: inout Motion, center: CGPoint? = nil) {
        if let stage = passage.stage { return add(stage, passage, place, at: time, isClear: isClear, to: &motion, center: center) }
        let spec = passage.spec, isArrival = passage.isArrival, unit = passage.units[place], force = spec.intensity / LineTransitionSpec.usualIntensity
        let end = time + passage.length, px = self.unit * force, window = time..<end, isSpring = spec.easing == .springOvershoot && passage.length >= 60
        let bend = isSpring ? 1 : spec.easing.accel, canCut = isClear && !detail.isThin
        typealias Point = KaraokeTrack.Point

        /// From a value to the one of a text that is where it belongs, or the other way round.
        func way(_ away: Double, rest: Double = 0) -> KaraokeTrack {
            let (from, to) = isArrival ? (away, rest) : (rest, away)
            guard isSpring else { return KaraokeTrack(points: [Point(ms: time, value: from), Point(ms: end, value: to, accel: bend)]) }
            // It swings through its place on the way in, and takes a run on the way out.
            let turn = time + passage.length * (isArrival ? 60 : 35) / 1_000 * 10
            return KaraokeTrack(points: [
                Point(ms: time, value: from), Point(ms: turn, value: rest + (rest - away) * 0.18, accel: EasingCurve.springOvershoot.accel), Point(ms: end, value: to, accel: EasingCurve.settling),
            ])
        }
        /// With steps between. Shares go from 0, which is away, to 1.
        func path(_ rest: Double, _ points: [(share: Double, value: Double)]) -> KaraokeTrack {
            let all = points + [(1, rest)]
            func at(_ share: Double) -> Int { time + Int(Double(passage.length) * pow(share, 1 / bend) / 10) * 10 }
            let times = isArrival ? all.map { (ms: at($0.share), value: $0.value) } : all.reversed().map { (ms: at(1 - $0.share), value: $0.value) }
            var kept: [(ms: Int, value: Double)] = []
            for (number, point) in times.enumerated() {
                if let last = kept.last, last.ms >= point.ms {
                    if number == times.count - 1 { kept[kept.count - 1].value = point.value }
                } else {
                    kept.append(point)
                }
            }
            return KaraokeTrack(kept)
        }
        func show() { motion.show(way(0, rest: 1).map { min(1, max(0, $0)) }) }
        /// There early, for effects that are worth to be seen.
        func appear(_ share: Double = 0.4) { motion.show(path(1, [(0, 0), (share, 1)])) }
        func blur(_ size: Double) { motion.add(\.blur, way(size).map { max(0, $0) }) }

        /// Moves the text away from its place, or lets it come from there. `\move` is always straight, so a text that is not sung goes
        /// in several of them.
        func shift(_ along: Double, _ up: Double) {
            var slide = way(along), hop = way(up)
            if !isClear {
                func straight(_ away: Double) -> KaraokeTrack { KaraokeTrack([(time, isArrival ? away : 0), (end, isArrival ? 0 : away)]) }
                (slide, hop) = (straight(along), straight(up))
            } else if canCut, along != 0 || up != 0 {
                let track = along != 0 ? slide : hop, isOne = passage.units.count == 1
                for (a, b) in zip(track.points, track.points.dropFirst()) {
                    let parts = b.accel == 1 ? 1 : isSpring ? 2 : isOne ? 4 : 3
                    motion.cuts += (1..<max(1, parts)).map { a.ms + Int(Double(b.ms - a.ms) * pow(Double($0) / Double(parts), 1 / b.accel) / 10) * 10 } + (b.ms < end ? [b.ms] : [])
                }
            }
            if along != 0 { motion.add(\.slide, slide) }
            if up != 0 { motion.add(\.hop, hop) }
        }
        /// To one side of the screen. The usual one is named as in a row: a column goes down where a row goes right.
        func move(_ usual: LineDirection, along: Double, across: Double) {
            var side = spec.direction
            if side == .centerOut || side == .edgesIn {
                // What is in the middle has no side to go to.
                guard abs(unit.share) < 0.01 else { return shift((unit.share < 0 ? -along : along) * ((side == .edgesIn) == isArrival ? 1 : -1), 0) }
                side = .auto
            }
            switch side == .auto ? usual : side {
            case .left: isVertical && side != .auto ? shift(0, -along) : shift(-along, 0)
            case .right: isVertical && side != .auto ? shift(0, along) : shift(along, 0)
            case .up: isVertical && side != .auto ? shift(-across, 0) : shift(0, across)
            default: isVertical && side != .auto ? shift(across, 0) : shift(0, -across)
            }
        }
        func veil(_ kind: Veil.Kind) {
            let pad = 0.35 * fontSize + 4 * self.unit
            motion.veils.append(Veil(kind: kind, isArrival: isArrival, window: window, frame: unit.box.insetBy(dx: -pad, dy: -pad), open: way(0, rest: 1).map { min(1, max(0, $0)) }))
            // The text is there from the first moment to the last one, and only the clip hides it.
            motion.show(.constant(1))
        }
        /// For a veil that needs events of its own.
        func cut(_ parts: Int = 1) { motion.cuts += (0...max(1, parts)).map { time + passage.length * $0 / max(1, parts) / 10 * 10 } }
        func turn(around point: CGPoint) {
            motion.pivots.append(Pivot(window: window, point: point))
            if canCut { motion.cuts.append(isArrival ? end : time) }
        }
        let side: LineDirection = switch spec.direction {
        case .auto, .centerOut, .edgesIn: isArrival ? .left : .right
        default: spec.direction
        }
        var dice = KaraokeDice(seed: seed, syllable: place, particle: isArrival ? -4 : -5)
        let turns: Double = place.isMultiple(of: 2) ? 1 : -1

        switch spec.effect {
        // Fades and focus
        case .fade, .mirrorReflection: show()
        case .blur:
            blur(12 * scale * force)
            appear()
        case .blurDissolveExit:
            blur(12 * scale * force)
            show()
        case .smokeMistEvaporate:
            blur(14 * px)
            motion.add(\.spacing, way(10 * px))
            move(isArrival ? .down : .up, along: 28 * px, across: 28 * px)
            show()
        case .filmBurnFlicker:
            (motion.tint, motion.tintColor) = (motion.tint.merged(with: path(0, [(0, 1.5 * force), (0.2, 0.3 * force), (0.35, 0.9 * force), (0.55, 0.15 * force), (0.7, 0.5 * force)]).map { min(1, $0) }, max), "&H5AB4FF&")
            motion.add(\.blur, path(0, [(0, 4 * px), (0.35, 2.5 * px), (0.55, 0.5 * px), (0.7, 1.5 * px)]))
            motion.show(path(1, [(0, 0), (0.15, 1), (0.25, 0.6), (0.35, 1)]))
        // Slides
        case .slide:
            move(isArrival ? .left : .right, along: 0.08 * canvas.width * force, across: 36 * px)
            show()
        case .shearSkewSlide:
            let lean = spec.direction == .right ? 0.35 : -0.35
            motion.add(\.shear, path(0, [(0, lean * force), (0.65, lean * force), (0.85, -0.17 * lean * force)]))
            move(isArrival ? .left : .right, along: 0.1 * canvas.width * force, across: 36 * px)
            appear()
        case .whipPanBlur:
            move(isArrival ? .left : .right, along: 140 * px, across: 85 * px)
            motion.stretch(way(1 + 0.65 * force, rest: 1), .constant(1))
            blur(6 * px)
            show()
        case .splitHalfConverge:
            shift(unit.share < 0 ? -40 * px : 40 * px, 0)
            show()
        case .gravityCurtainDrop:
            move(isArrival ? .up : .down, along: 85 * px, across: 85 * px)
            show()
        // Masks
        case .wipe, .curtainSplitCenter, .centerOutSplitCurtain:
            let isHole = spec.direction == (isArrival ? .edgesIn : .centerOut)
            // An event has one clip, so a hole needs one of its own: the other side of the line has a mask too, most of the time.
            if isHole, canCut { cut() }
            switch spec.direction {
            case .centerOut, .edgesIn: veil(isHole ? .hole : .split(isAcross: false))
            default: veil(spec.effect == .wipe ? .edge(side) : .split(isAcross: spec.direction == .up || spec.direction == .down))
            }
        case .diagonalWipe, .diagonalKatanaSlash:
            // 25 degrees for a sword, and 45 for the usual one.
            guard canCut else { return veil(.edge(side)) }
            veil(.slash(spec.effect == .diagonalWipe ? 1 : 1 / tan(25 * .pi / 180), isMirrored: side == .right && isArrival || side == .left && !isArrival)) // grid: ok an angle, not layout
            cut(min(passage.units.count == 1 ? 12 : 5, max(2, passage.length / 30)))
        case .irisCircleExpand:
            guard canCut else { return veil(.box) }
            veil(.circle)
            cut(min(passage.units.count == 1 ? 12 : 5, max(2, passage.length / 30)))
        case .blindsVenetian, .venetianBlinds:
            veil(spec.effect == .blindsVenetian ? .slats(5, fromMiddle: false) : .slats(4, fromMiddle: true))
            if canCut { cut() }
        case .movingSpotlightWindow:
            guard canCut, passage.length >= 60 else { return veil(.edge(side)) }
            veil(.light)
            cut()
        case .typewriterReveal: motion.show(.constant(1))
        // Size
        case .scale:
            motion.grow(way(max(0.05, 1 - 0.5 * force), rest: 1))
            appear()
        case .zoomOutSlam:
            motion.grow(way(1 + 1.2 * force, rest: 1))
            blur(6 * px)
            appear(0.6)
        case .dropBounce:
            let height = (spec.direction == .down ? -36 : 36) * px, give = 0.12 * force // grid: ok a share of a letter, not layout
            if isArrival {
                motion.add(\.hop, path(0, [(0, height), (0.6, 0)]))
                motion.stretch(path(1, [(0, 1), (0.6, 1), (0.75, 1 + give)]), path(1, [(0, 1), (0.6, 1), (0.75, 1 - give)]))
                appear(0.3)
            } else {
                move(.down, along: 36 * px, across: 36 * px)
                show()
            }
        case .elasticAccordion:
            motion.stretch(way(max(0.05, 1 - 0.8 * force), rest: 1), .constant(1))
            appear()
        case .tracking:
            motion.add(\.spacing, way((isArrival ? -0.15 : 0.25) * fontSize * force))
            show()
        case .mosaicTileReveal:
            motion.grow(way(0.05, rest: 1))
            show()
        // Depth
        case .flip3D:
            let angle: Double = isArrival ? 90 : -90
            switch spec.direction {
            case .left: motion.add(\.spin, way(-angle))
            case .right: motion.add(\.spin, way(angle))
            case .down: motion.add(\.lean, way(-angle))
            default: motion.add(\.lean, way(angle))
            }
            motion.show(.constant(1))
        case .carouselArc3D:
            move(isArrival ? .left : .right, along: 26 * px, across: 26 * px)
            motion.add(\.hop, way(isVertical ? 0 : 22 * px))
            motion.add(\.spin, way((isArrival ? 65 : -65) * min(1.3, force)))
            show()
        case .pageTurnFold3D:
            // Like a page that is held on one side.
            let isLast = spec.direction == .right || spec.direction == .down, box = along(unit.box), edge = isLast ? box.upperBound : box.lowerBound
            turn(around: isVertical ? CGPoint(x: unit.box.midX, y: edge) : CGPoint(x: edge, y: unit.box.midY))
            motion.add(\.spin, way(isLast ? -90 : 90))
            show()
        case .tornadoVortex:
            turn(around: CGPoint(x: box.midX, y: box.midY))
            motion.add(\.angle, way((isArrival ? 180 : -180) * force))
            motion.grow(way(0.05, rest: 1))
            show()
        // 19r: full turns that fall
        case .cartwheelDrop360, .spiralDrop360, .lineDrop360, .somersaultDrop360:
            // It comes from above, and leaves below.
            let far = (isArrival ? -92 : 92) * px, isRolling = spec.effect != .somersaultDrop360, clock = isRolling && side == .left ? 1.0 : -1, around = clock * KaraokeRotateDown.degrees
            if isRolling {
                motion.add(\.angle, way(around))
            } else {
                motion.add(\.lean, way(around))
                motion.grow(way(KaraokeRotateDown.smallest, rest: 1))
            }
            if spec.effect == .spiralDrop360 { blur(3 * px) }
            show()
            guard canCut else { return isVertical ? shift(far, 0) : shift(0, -far) }
            let gone = way(1), fall = fallingWay(
                isRolling ? center : nil, of: unit.box, turn: around, far: far, sway: spec.effect == .spiralDrop360 ? -clock * 15 * px : 0, in: window, isOne: passage.units.count == 1
            ) { gone.value(at: $0) }
            motion.add(\.slide, fall.slide)
            motion.add(\.hop, fall.hop)
            motion.cuts += fall.hop.points.map(\.ms)
        // Letters
        case .splitCharStagger:
            move(isArrival ? .down : .up, along: 0.3 * fontSize * force, across: 0.3 * fontSize * force)
            show()
        case .scatterAssemble:
            shift((dice.roll() < 0.5 ? -1 : 1) * dice.between(18, 70) * px, (dice.roll() < 0.5 ? -1 : 1) * dice.between(14, 46) * px)
            motion.add(\.angle, way(turns * dice.between(40, 140) * force))
            show()
        case .shatterScatterOut:
            // Away from the middle of the line, and each one a little different.
            shift((unit.share * 60 + dice.between(-28, 28)) * px, (dice.roll() < 0.5 ? -1 : 1) * dice.between(26, 64) * px)
            motion.add(\.angle, way(turns * 95 * dice.between(0.7, 1) * force))
            motion.grow(way(max(0.05, 1 - 0.6 * force), rest: 1))
            show()
        case .freezeShatter:
            motion.tint = motion.tint.merged(with: path(0, [(0, 1), (0.7, 1)]), max)
            shift(turns * dice.between(8, 30) * px, -dice.between(4, 34) * px)
            motion.add(\.angle, way(turns * dice.between(15, 50) * force))
            appear(0.5)
        // Glitches
        case .vhsTrackingWarp:
            motion.add(\.shear, path(0, [(0, 0.2 * force), (0.2, -0.16 * force), (0.45, 0.12 * force), (0.7, -0.06 * force)]))
            motion.show(path(1, [(0, 0), (0.15, 0.8), (0.3, 0.35), (0.45, 1)]))
            if canCut {
                veil(.drift(px))
                cut()
            }
        case .glitchTearSnapOut:
            guard canCut, passage.length >= 40 else { return show() }
            veil(.tear(18 * px))
            cut(min(4, max(2, passage.length / 30)))
        case .chromaticSplitExit:
            show()
            guard canCut else { return }
            veil(.ghosts(22 * px))
            cut()
        }
    }
}
