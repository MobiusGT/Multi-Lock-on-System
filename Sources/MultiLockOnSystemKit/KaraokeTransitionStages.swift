import CoreGraphics
import Foundation

// MARK: - 19n What moves all of a line

extension KaraokeLineAnimator {
    /// A way in or out that is not one of `KaraokeLineEffect`: a transition, or one half of a handoff.
    struct Stage: Equatable {
        enum Kind: Equatable {
            case transition(KaraokeWholeLineTransition)
            case packTransition(KaraokePackTransition)
            case handoff(KaraokeLineHandoff)

            var pacedUnit: CascadeUnit? {
                switch self {
                case .transition(let kind): kind.pacedUnit
                case .packTransition(let pack): pack.ownUnit
                case .handoff: nil
                }
            }
        }

        var kind: Kind
        var isArrival: Bool
        /// How long it takes, and what moves as one piece.
        var spec: LineTransitionSpec

        var isHandoff: Bool { if case .handoff = kind { true } else { false } }
    }

    /// Those of the line at its place. A handoff comes before a transition.
    var stages: [Stage] {
        guard let choreography = animation.choreography else { return [] }
        func stage(isArrival: Bool) -> Stage? {
            if choreography.handsOver, let handoff = isArrival ? place.handoffBefore : place.handoffAfter {
                var spec = LineTransitionSpec(.fade, durationMs: isArrival ? handoff.lengthMs : handoff.lengthMs - handoff.contactMs, easing: .linear, staggerMs: 0)
                if let own = handoff.config.handoffUnit { spec.unit = own }
                return Stage(kind: .handoff(handoff), isArrival: isArrival, spec: spec)
            }
            guard let transition = choreography.transition else { return nil }
            var spec = LineTransitionSpec(.fade, durationMs: transition.durationMs, easing: .linear, staggerMs: LineTransitionSpec.staggerRange.lowerBound)
            if let pack = isArrival ? transition.packEntryTransition : transition.packExitTransition {
                if let own = pack.ownUnit {
                    spec.unit = own
                    spec.staggerMs = own == .perWord ? 70 : own == .perSyllable ? 45 : 24
                }
                return Stage(kind: .packTransition(pack), isArrival: isArrival, spec: spec)
            }
            guard let kind = isArrival ? transition.entryTransition : transition.exitTransition else { return nil }
            if kind == .cycloneFunnel { spec.unit = .perSyllable }
            if kind == .shatterReassembly { (spec.unit, spec.order) = (.perCharacter, .seededRandom) }
            // 19u: one after the other from the start of the line, or all balloons at once.
            if let own = kind.pacedUnit {
                (spec.unit, spec.staggerMs) = (own, own == .perSyllable ? 45 : 24)
                if kind == .balloonFloatPop, transition.balloonsPopTogether == true { spec.staggerMs = 0 }
            }
            return Stage(kind: .transition(kind), isArrival: isArrival, spec: spec)
        }
        return [stage(isArrival: true), stage(isArrival: false)].compactMap(\.self)
    }

    /// Two moments of a way at the same time would divide by nothing, so the later one counts.
    static func moments(_ points: [(share: Double, value: Double)], from time: Int, _ length: Int) -> KaraokeTrack {
        var kept: [(ms: Int, value: Double)] = []
        for point in points {
            let ms = time + Int(Double(length) * point.share / 10) * 10
            if let last = kept.last, last.ms >= ms { kept[kept.count - 1].value = point.value } else { kept.append((ms, point.value)) }
        }
        return KaraokeTrack(kept)
    }

    /// Around the line with everything that is drawn of it.
    func veiled(_ box: CGRect) -> CGRect {
        let pad = 0.35 * fontSize + 4 * unit
        return box.insetBy(dx: -pad, dy: -pad)
    }

    /// Adds a stage to the motion of a text. Shares go from 0, when the stage starts, to 1, when it ends.
    /// - Parameter center: The middle of the text, for one that is only a part of the line.
    func add(_ stage: Stage, _ passage: Passage, _ place: Int, at time: Int, isClear: Bool, to motion: inout Motion, center: CGPoint?) {
        typealias Path = [(share: Double, value: Double)]
        let length = passage.length, window = time..<(time + length), isArrival = stage.isArrival, frame = frameBox, unitBox = passage.units[place].box, px = unit
        let canCut = isClear && !detail.isThin
        func track(_ points: Path) -> KaraokeTrack { Self.moments(points, from: time, length) }
        /// The way in, seen from its end.
        func turned(_ points: Path) -> Path { points.reversed().map { (1 - $0.share, $0.value) } }
        /// To the right and down on the screen. A text that is sung meanwhile goes straight, because its event cannot be cut.
        func go(_ points: [(share: Double, right: Double, down: Double)]) {
            let way = isClear || points.count < 3 ? points : [points[0], points[points.count - 1]]
            let right = track(way.map { ($0.share, $0.right) }), down = track(way.map { ($0.share, $0.down) })
            motion.add(\.slide, isVertical ? down : right)
            motion.add(\.hop, isVertical ? right : down.map { -$0 })
            if isClear { motion.cuts += right.points.map(\.ms).filter { $0 > window.lowerBound && $0 < window.upperBound } }
        }
        func show(_ points: Path) { motion.show(track(points)) }
        func veil(_ kind: Veil.Kind, _ open: Path) {
            motion.veils.append(Veil(kind: kind, isArrival: isArrival, window: window, frame: veiled(unitBox), open: track(open)))
            motion.show(.constant(1))
        }
        /// `\fscx` and `\fscy` of all of the line. A part of it moves toward the middle by as much.
        func size(_ wide: Path, _ tall: Path) {
            let across = track(wide)
            motion.stretch(across, track(tall))
            guard let center else { return }
            let away = isVertical ? center.y - frame.midY : center.x - frame.midX
            // `\move` is straight, so it is enough for the part that a text can be seen in.
            if abs(away) > 0.5, isClear { motion.add(\.slide, across.map { away * ($0 - 1) }) }
        }

        switch stage.kind {
        case .packTransition(let pack):
            addPackTransition(pack, stage, passage, place, at: time, isClear: isClear, to: &motion)
        case .transition(.conveyorRibbon):
            // In from the end of the row, and out over its start.
            let far = isArrival ? (isVertical ? canvas.height - frame.minY : canvas.width - frame.minX) + 8 * px : -((isVertical ? frame.maxY : frame.maxX) + 8 * px)
            let points: [(share: Double, value: Double)] = [(0, 1), (0.55, 0.2), (1, 0)]
            go((isArrival ? points : turned(points)).map { isVertical ? ($0.share, 0, $0.value * far) : ($0.share, $0.value * far, 0) })
            let blur: [(share: Double, value: Double)] = [(0, 5 * px), (0.55, 1.5 * px), (1, 0)]
            motion.add(\.blur, track(isArrival ? blur : turned(blur)))
            motion.show(.constant(1))
        case .transition(.gravitySlamBounce):
            if isArrival {
                let height = min(0.45 * canvas.height, frame.maxY + 8 * px)
                go([(0, 0, -height), (0.3, 0, -0.7 * height), (0.55, 0, 0), (0.72, 0, -10 * px), (0.86, 0, 0)])
                motion.stretch(track([(0, 1), (0.5, 0.97), (0.58, 1.12), (0.72, 0.97), (0.86, 1.02), (1, 1)]), track([(0, 1), (0.5, 1.06), (0.58, 0.82), (0.72, 1.08), (0.86, 0.97), (1, 1)]))
                show([(0, 0), (0.2, 1)])
            } else {
                // The floor is gone.
                let height = canvas.height - frame.minY + 8 * px
                go([(0, 0, 0), (0.35, 0, 0.1 * height), (0.7, 0, 0.45 * height), (1, 0, height)])
                motion.add(\.angle, track([(0, 0), (1, 5)]))
                show([(0, 1), (0.8, 1), (1, 0.3)])
            }
        case .transition(.shatterReassembly):
            var dice = KaraokeDice(seed: seed, syllable: place, particle: isArrival ? -6 : -7)
            let own = center ?? CGPoint(x: unitBox.midX, y: unitBox.midY), along = dice.roll(), side = Int(dice.roll() * 4)
            let edge = switch side {
            case 0: CGPoint(x: -20 * px, y: canvas.height * along)
            case 1: CGPoint(x: canvas.width + 20 * px, y: canvas.height * along)
            case 2: CGPoint(x: canvas.width * along, y: -20 * px)
            default: CGPoint(x: canvas.width * along, y: canvas.height + 20 * px)
            }
            // Slowly first, and then as if a magnet had them.
            let points: [(share: Double, value: Double)] = [(0, 1), (0.6, 0.55), (1, 0)]
            go((isArrival ? points : turned(points)).map { ($0.share, (edge.x - own.x) * $0.value, (edge.y - own.y) * $0.value) })
            let spin = (place.isMultiple(of: 2) ? 1 : -1) * dice.between(180, 360)
            motion.add(\.angle, track(isArrival ? [(0, spin), (1, 0)] : [(0, 0), (1, spin)]))
            show(isArrival ? [(0, 0), (0.25, 1)] : [(0, 1), (0.75, 1), (1, 0)])
        case .transition(.cinematicLetterbox):
            let open: [(share: Double, value: Double)] = [(0, 0), (0.15, 0), (0.85, 1), (1, 1)]
            veil(.split(isAcross: true), isArrival ? open : turned(open))
        case .transition(.magneticVacuum):
            if isArrival {
                let far = (isVertical ? frame.maxY : frame.maxX) + 8 * px
                go([(0, -far), (0.7, -0.05 * far), (1, 0)].map { isVertical ? ($0.0, 0, $0.1) : ($0.0, $0.1, 0) })
                size([(0, 1.8), (0.7, 1.2), (1, 1)], [(0, 1)])
                motion.add(\.blur, track([(0, 4 * px), (0.7, px), (1, 0)]))
                show([(0, 0), (0.2, 1)])
            } else {
                size([(0, 1), (0.2, 1.1), (0.85, 0.02)], [(0, 1), (0.5, 1), (0.85, 0.3)])
                show([(0, 1), (0.75, 1), (0.88, 0)])
            }
        case .transition(.pageFlipRevolving):
            motion.add(\.lean, KaraokeTrack(points: isArrival ? [.init(ms: window.lowerBound, value: -90), .init(ms: window.upperBound, value: 0, accel: 0.6)]
                : [.init(ms: window.lowerBound, value: 0), .init(ms: window.upperBound, value: 90, accel: 1.6)]))
            motion.pivots.append(Pivot(window: window, point: CGPoint(x: frame.midX, y: frame.midY), isForLean: true))
            motion.show(.constant(1))
        case .transition(.crossWipeCurtain):
            // The seam goes the same way both times, so the next line opens where this one closes.
            veil(.edge(isArrival ? .left : .right), isArrival ? [(0, 0), (1, 1)] : [(0, 1), (1, 0)])
        case .transition(let kind) where kind.isPack:
            addPackMotion(kind, passage, place, at: time, isClear: isClear, center: center, to: &motion)
        case .transition(let kind):
            let config = animation.lineTransition ?? .init()
            let opening: Path = [(0, 0), (1, 1)]
            func wipe(_ path: Path = [(0, 0), (1, 1)], reversed: Bool = false, down: Bool = false) {
                let forward = isArrival != reversed
                let side: LineDirection = down ? (forward ? .up : .down) : (forward ? .left : .right)
                veil(.edge(side), isArrival ? path : path.map { ($0.share, 1 - $0.value) })
            }
            /// 20b: along the line and down, for a column too: down the column and to its left.
            typealias Step = (share: Double, right: Double, down: Double)
            func placed(_ step: Step) -> Step { isVertical ? (step.share, -step.down, step.right) : step }
            switch kind {
            case .hyperBeamSweep:
                let sweep: Path = [(0, 0), (0.25, 0), (0.8, 1), (1, 1)]
                switch config.sweep ?? .leftToRight {
                case .leftToRight, .rightToLeft: wipe(sweep, reversed: config.sweep == .rightToLeft)
                case .twinClash:
                    veil(.split(isAcross: false), isArrival ? [(0, 0), (0.8, 0), (1, 1)] : [(0, 1), (0.25, 1), (0.8, 0)])
                case .orbitalDrop:
                    veil(.split(isAcross: false), isArrival ? sweep : [(0, 1), (0.25, 1), (0.8, 0)])
                }
            case .angelicWings:
                veil(.split(isAcross: false), isArrival ? opening : turned(opening))
            case .saberCrossCut:
                wipe([(0, 0), (0.12, 0), (0.78, 1), (1, 1)])
                go(isArrival ? [(0, 0, -12 * px), (1, 0, 0)].map(placed) : [(0, 0, 0), (1, 0, 12 * px)].map(placed))
            case .cycloneFunnel:
                let lift = min(95 * px, max(36 * px, (isVertical ? frame.width : frame.height) * 1.4))
                let dx = (isVertical ? frame.midY - unitBox.midY : frame.midX - unitBox.midX) * 0.65
                go(isArrival ? [(0, dx, -lift), (1, 0, 0)].map(placed) : [(0, 0, 0), (1, dx, -lift)].map(placed))
                motion.grow(track(isArrival ? [(0, 0.16), (1, 1)] : [(0, 1), (1, 0.12)]))
                motion.add(\.angle, track(isArrival ? [(0, -135), (1, 0)] : [(0, 0), (1, 200)]))
                show(isArrival ? [(0, 0), (0.4, 1)] : [(0.6, 1), (1, 0)])
            case .cascadeCurtain:
                wipe(down: true)
                if !isArrival { go([(0, 0, 0), (1, 0, (isVertical ? frame.width : frame.height) * 0.65)]) }
            case .mirrorShatter:
                if config.mirrorSeamFlip == true {
                    motion.add(isVertical ? \.lean : \.spin, track(isArrival ? [(0, -90), (1, 0)] : [(0, 0), (1, 90)]))
                    motion.pivots.append(Pivot(window: window, point: CGPoint(x: frame.midX, y: frame.midY), isForLean: true))
                } else {
                    motion.add(\.blur, track(isArrival ? [(0, 6 * px), (1, 0)] : [(0, 0), (1, 6 * px)]))
                }
                show(isArrival ? [(0, 0), (0.4, 0), (1, 1)] : [(0, 1), (0.6, 0)])
            case .lockOnHUD:
                show(isArrival ? [(0, 0), (0.2, 1)] : [(0.8, 1), (1, 0)])
                motion.flash = motion.flash.merged(with: track([(0, 0), (0.78, 0), (0.9, 1), (1, 0)]), max)
            case .starfieldJump, .dimensionalPortal:
                motion.grow(track(isArrival ? [(0, 0.03), (1, 1)] : [(0, 1), (1, 0.03)]))
                if kind == .dimensionalPortal { motion.add(\.angle, track(isArrival ? [(0, -100), (1, 0)] : [(0, 0), (1, 100)])) }
                show(isArrival ? opening : turned(opening))
            case .mangaPanel, .sumiBrush, .scrollUnroll: wipe()
            case .vhsTracking:
                motion.add(\.slide, track([(0, 0), (0.2, 12 * px), (0.32, -9 * px), (0.6, 5 * px), (1, 0)]))
                show(isArrival ? [(0, 0), (0.3, 1), (0.5, 0.45), (1, 1)] : [(0, 1), (0.6, 0.4), (0.75, 1), (1, 0)])
            case .battleShutter: veil(.split(isAcross: true), isArrival ? opening : turned(opening))
            // 19u
            case .balloonFloatPop:
                let drift = balloonDrift(place, isArrival: isArrival)
                go(isArrival ? [(0, drift.right, drift.down), (0.7, 0, 0)] : [(0, 0, 0), (0.8, drift.right, drift.down)])
                motion.grow(track(isArrival ? [(0, 0.5), (0.2, 1.1), (0.35, 0.95), (0.66, 1), (0.72, 1.2), (1, 1)] : [(0, 1), (0.2, 1.18), (0.36, 0.98), (0.76, 1.06)]))
                motion.add(\.angle, track(isArrival ? [(0, -5), (0.35, 7), (0.66, -5), (0.76, 0)] : [(0, 0), (0.4, 7), (0.8, -5)]))
                show(isArrival ? [(0, 0), (0.12, 1)] : [(0, 1), (0.79, 1), (0.82, 0)])
                if isArrival { motion.flash = motion.flash.merged(with: track([(0.68, 0), (0.72, 1), (1, 0)]), max) }
            case .splitFlapBoard:
                // A letter that stands on its edge cannot be seen, and that is where it changes.
                let blink = 10.5 / Double(max(20, length)), shares = Self.flapShares
                let flips: Path = isArrival ? [(shares[0], -90), (shares[1], 90), (shares[1] + blink, -90), (shares[2], 90), (shares[2] + blink, -90), (1, 0)]
                    : [(0, 0), (shares[1], 90), (shares[1] + blink, -90), (shares[2], 90), (shares[2] + blink, -90), (1, 90)]
                motion.add(\.lean, track(flips))
                show(isArrival ? [(0, 0), (blink, 1)] : [(0, 1), (1 - blink, 1), (1, 0)])
            case .paperPlaneFold:
                func folded(_ points: Path) -> Path { isArrival ? turned(points) : points }
                size(folded([(0, 1), (0.14, 1), (0.33, 0.9), (0.55, 0.12)]), folded([(0, 1), (0.14, 1), (0.33, 0.6), (0.55, 0.3)]))
                motion.add(\.lean, track(folded([(0.14, 0), (0.33, 58), (0.55, 74)])))
                motion.pivots.append(Pivot(window: window, point: CGPoint(x: frame.midX, y: frame.midY), isForLean: true))
                show(folded([(0, 1), (0.4, 1), (0.52, 0), (1, 0)]))
            case .cardFlip:
                let blink = 10.5 / Double(max(20, length))
                motion.add(\.spin, track(isArrival ? [(0, -180), (0.25, -180), (0.75, 0)] : [(0.25, 0), (0.75, 180)]))
                show(isArrival ? [(0, 0), (0.5, 0), (0.5 + blink, 1)] : [(0, 1), (0.5, 1), (0.5 + blink, 0)])
            case .velvetCurtain:
                if config.stageShow == .dualSpotlights {
                    let light: Path = [(0, 0), (0.3, 0.18), (0.45, 0.7), (0.6, 0.35), (0.85, 1), (1, 1)]
                    show(isArrival ? light : turned(light))
                    motion.flash = motion.flash.merged(with: track(isArrival ? [(0.6, 0), (0.85, 0.8), (1, 0)] : [(0, 0), (0.15, 0.8), (0.4, 0)]), max)
                } else {
                    let parts: Path = [(0, 0), (0.12, 0), (1, 1)]
                    veil(.split(isAcross: false), isArrival ? parts : turned(parts))
                }
            default: break
            }
        case .handoff(let handoff) where handoff.config.handoffMode == .slashIntoPieces:
            let isForward = handoff.config.knockOffDirection.vector.dx >= 0
            if isArrival {
                let contact = Double(handoff.contactMs) / Double(handoff.lengthMs)
                veil(.edge(isForward ? .left : .right), [(0, 0), (contact, 0), (1, 1)])
                show([(0, 0), (contact, 0), (min(1, contact + 0.1), 1)])
            } else {
                show([(0, 1), (0.35, 1), (1, 0)])
                guard canCut else { return }
                motion.veils.append(Veil(
                    kind: .slices(handoff.config.slashBandCount, along: (isForward ? 34 : -34) * px, rise: 12 * px), isArrival: false, window: window, frame: veiled(unitBox),
                    open: track([(0, 1), (0.2, 1), (1, 0)])
                ))
                motion.cuts.append(window.lowerBound)
            }
        case .handoff(let handoff):
            if let pack = handoff.config.packHandoff {
                addPackHandoff(pack, stage, passage, place, at: time, isClear: isClear, to: &motion)
            } else if handoff.config.handoffMode.isExtended {
                addExtendedHandoff(handoff, stage, passage, place, at: time, isClear: isClear, to: &motion, center: center)
            } else {
                knock(handoff, isArrival: isArrival, window, go: go, turn: { motion.add(\.angle, track($0)) }, show: show) { point in
                    motion.pivots.append(Pivot(window: window, point: point))
                }
            }
        }
    }

    /// Where two lines touch, and how far each of them has to go. Pixels along the way of the line that leaves.
    func impact(_ handoff: KaraokeLineHandoff) -> (touch: Double, comes: Double, goes: Double) {
        let way = handoff.config.knockOffDirection.vector, box = frameBox, own = isVertical ? box.height : box.width, partner = handoff.partnerLength > 0 ? handoff.partnerLength : own
        let along = (own + partner) / 2 + 6 * unit, away = max(isVertical ? box.width : box.height, 1.1 * fontSize) + 2 * unit
        let (wide, tall) = isVertical ? (away, along) : (along, away)
        func least(_ right: Double, _ down: Double) -> Double {
            min(abs(way.dx) > 0.01 ? right / abs(way.dx) : .greatestFiniteMagnitude, abs(way.dy) > 0.01 ? down / abs(way.dy) : .greatestFiniteMagnitude)
        }
        let touch = least(wide, tall), most = abs(way.dx) > 0.01 && abs(way.dy) < 0.01 ? canvas.width : 0.35 * canvas.height
        // Out of the picture, as far as that is not half of the video away.
        let out = least(way.dx > 0 ? canvas.width - box.minX : box.maxX, way.dy > 0 ? canvas.height - box.minY : box.maxY)
        let from = least(way.dx > 0 ? box.maxX : canvas.width - box.minX, way.dy > 0 ? box.maxY : canvas.height - box.minY)
        return (touch, max(1.15 * touch, min(from, most)), max(1.15 * touch, min(out, most)))
    }

    /// One of the two lines of a knock-off.
    private func knock(
        _ handoff: KaraokeLineHandoff, isArrival: Bool, _ window: Range<Int>, go: ([(share: Double, right: Double, down: Double)]) -> Void,
        turn: ([(share: Double, value: Double)]) -> Void, show: ([(share: Double, value: Double)]) -> Void, pivot: (CGPoint) -> Void
    ) {
        let way = handoff.config.knockOffDirection.vector, (touch, comes, goes) = impact(handoff), physics = handoff.config.knockOffPhysics, px = unit
        func along(_ points: [(share: Double, value: Double)]) { go(points.map { ($0.share, way.dx * $0.value, way.dy * $0.value) }) }
        // Clockwise when it goes to the right or down.
        let roll: Double = way.dx > 0.01 || abs(way.dx) < 0.01 && way.dy > 0 ? -1 : 1
        if isArrival {
            let contact = Double(handoff.contactMs) / Double(handoff.lengthMs)
            along([(0, -comes), (contact, -touch)] + (physics == .springRicochet ? [(contact + 0.75 * (1 - contact), 12 * px)] : []) + [(1, 0)])
            show([(0, 0), (min(0.2, contact), 1)])
            return
        }
        switch physics {
        case .billiardBump:
            // Always a little ahead of the line that comes.
            along([(0, 0), (0.5, max(0.4 * goes, 0.55 * touch)), (1, goes)])
            show([(0, 1), (0.75, 1), (1, 0)])
        case .dominoTopple:
            let box = frameBox
            pivot(CGPoint(x: way.dx < -0.01 ? box.minX : box.maxX, y: way.dy < -0.01 ? box.minY : box.maxY))
            turn([(0, 0), (0.7, 90 * roll), (1, 90 * roll)])
            // On its side, the line falls along its own row.
            go([(0, 0, 0), (0.5, 0, 0), (1, -roll * 0.2 * canvas.height, 0)])
            show([(0, 1), (0.6, 1), (1, 0)])
        case .slidingPush:
            along([(0, 0), (1, touch)])
            show([(0, 1), (0.55, 1), (1, 0)])
        case .springRicochet:
            along([(0, 0), (0.4, max(0.5 * goes, 0.6 * touch)), (1, goes)])
            turn([(0, 0), (1, -18 * roll)])
            show([(0, 1), (0.75, 1), (1, 0)])
        case .tumbleKnockAway:
            let drop = 0.35 * canvas.height
            go([(0, 0, 0), (0.35, way.dx * 0.4 * goes, way.dy * 0.4 * goes - 18 * px), (1, way.dx * goes, way.dy * goes + drop)])
            turn([(0, 0), (1, 240 * roll)])
            show([(0, 1), (0.65, 1), (1, 0)])
        }
    }

    // MARK: Around the line

    /// Bars, seams, sparks and blades of the stages of a line, and the wake of one that runs through the picture.
    func stageShapes(
        _ syllables: [KaraokeTimedText], layout: KaraokeLineLayout, look: Look, limit: Int, escape: (String) -> String
    ) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        guard drawsFrame, particleLimit > 0, !ways.stages.isEmpty, limit > 8, let colors = look.colors else { return ([], []) }
        let sung = syllables.filter { $0.endCs > $0.startCs }
        let passages = isSplit ? passages(layout.pieces, rows: layout.rows).filter { $0.stage != nil } : wholeStages(sung: sung.first.map { $0.startCs * 10..<(sung.last ?? $0).endCs * 10 })
        var below: [KaraokeAnimatedEvent] = [], above: [KaraokeAnimatedEvent] = []
        let px = unit, frame = veiled(frameBox), middle = CGPoint(x: frame.midX, y: frame.midY)
        func point(_ point: CGPoint) -> String { "\(Self.pixels(point.x)),\(Self.pixels(point.y))" }
        /// A drawing with its times in milliseconds of the line.
        func shape(_ window: Range<Int>, _ place: String, _ tags: String, _ drawing: String, layer: Int) -> KaraokeAnimatedEvent? {
            let window = max(0, window.lowerBound)..<min(durationMs, max(0, window.upperBound))
            guard window.count >= 60 else { return nil }
            return KaraokeAnimatedEvent(startCs: window.lowerBound / 10, endCs: window.upperBound / 10, layer: layer, text: "{\\an5\(place)\\bord0\\shad0\(tags)\\p1}\(drawing){\\p0}")
        }
        // As wide as its `\fscx` says in pixels.
        let square = "m 0 0 l 100 0 l 100 100 l 0 100", top = look.layer + 2
        for passage in passages {
            guard let stage = passage.stage, let first = passage.starts.min() else { continue }
            let length = passage.length, window = first..<(first + length), isArrival = stage.isArrival
            func at(_ share: Double) -> Int { Int(Double(length) * share / 10) * 10 }
            switch stage.kind {
            case .transition(.cinematicLetterbox):
                let thick = Self.pixels(2 * px), long = Self.pixels(isVertical ? frame.height : frame.width)
                func size(_ part: Double) -> String { isVertical ? "\\fscx\(thick)\\fscy\(part > 0 ? long : "0")" : "\\fscx\(part > 0 ? long : "0")\\fscy\(thick)" }
                for side in [-1.0, 1] {
                    let edge = isVertical ? CGPoint(x: middle.x + side * frame.width / 2, y: middle.y) : CGPoint(x: middle.x, y: middle.y + side * frame.height / 2)
                    let color = "\\1c\(side < 0 ? colors.sung : colors.flashOutline)"
                    let bar = isArrival
                        ? shape(window.lowerBound..<(window.upperBound + 250), "\\move(\(point(middle)),\(point(edge)),\(at(0.15)),\(at(0.85)))", "\(color)\\fad(0,250)\(size(0))\\t(0,\(at(0.15)),\(size(1)))", square, layer: look.layer)
                        : shape((window.lowerBound - 150)..<window.upperBound, "\\move(\(point(edge)),\(point(middle)),\(at(0.15) + min(150, window.lowerBound)),\(at(0.85) + min(150, window.lowerBound)))",
                                "\(color)\\fad(120,0)\(size(1))\\t(\(at(0.85) + min(150, window.lowerBound)),\(length + min(150, window.lowerBound)),\(size(0)))", square, layer: look.layer)
                    if let bar { below.append(bar) }
                }
            case .transition(.magneticVacuum) where !isArrival:
                let start = first + at(0.6), half = max(10, (window.upperBound - start) / 20 * 10), large = Self.pixels(420 * px)
                if let spark = shape(start..<window.upperBound, "\\pos(\(point(middle)))", "\\1c&HFFFFFF&\\3c\(colors.flashOutline)\\bord\(Self.pixels(1.5 * px))\(Self.blurTag(3 * px))\\fscx0\\fscy0\\t(0,\(half),\\fscx\(large)\\fscy\(large))\\t(\(half),\(window.upperBound - start),\\fscx0\\fscy0)",
                                     Self.fromCorner(KaraokeParticleShape.sparkle.drawing), layer: KaraokeLayerOrder.particles) { below.append(spark) }
            case .transition(.crossWipeCurtain):
                let (from, to) = isVertical ? (CGPoint(x: middle.x, y: frame.minY), CGPoint(x: middle.x, y: frame.maxY)) : (CGPoint(x: frame.minX, y: middle.y), CGPoint(x: frame.maxX, y: middle.y))
                let thin = Self.pixels(3 * px), high = Self.pixels(isVertical ? frame.width : frame.height)
                if let seam = shape(window, "\\move(\(point(from)),\(point(to)))", "\\1c&HFFFFFF&\\3c\(colors.flashOutline)\\bord\(Self.pixels(2 * px))\\3a&H60&\(Self.blurTag(3 * px))\\fad(60,100)\\fscx\(isVertical ? high : thin)\\fscy\(isVertical ? thin : high)", square, layer: top) {
                    above.append(seam)
                }
            case .transition(.conveyorRibbon):
                let text = syllables.map(\.text).joined().trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty, layout.rows.count < 2 else { continue }
                // Two faint copies that are late, or that stay behind.
                let own = CGPoint(x: frameBox.midX, y: frameBox.midY), far = isArrival ? (isVertical ? canvas.height - frameBox.minY : canvas.width - frameBox.minX) : -(isVertical ? frameBox.maxY : frameBox.maxX)
                func away(_ share: Double) -> CGPoint { isVertical ? CGPoint(x: own.x, y: own.y + far * share) : CGPoint(x: own.x + far * share, y: own.y) }
                for (number, alpha) in ["90", "C0"].enumerated() {
                    let late = 40 * (number + 1), window = (first + late)..<(isArrival ? window.upperBound + 60 : window.upperBound)
                    guard window.lowerBound >= 0, window.upperBound <= durationMs, window.count >= 100 else { continue }
                    below.append(KaraokeAnimatedEvent(
                        startCs: window.lowerBound / 10, endCs: window.upperBound / 10, layer: look.layer,
                        text: "{\\an5\\move(\(point(away(isArrival ? 0.75 : 0))),\(point(away(isArrival ? 0 : 0.75))))\(tags.joined())\(isVertical ? "\\frz-90" : "")\\1c\(isArrival ? colors.next : colors.sung)\\3c\(colors.outline)\\shad0\\alpha&H\(alpha)&\(Self.blurTag(3 * px))\\t(\\alpha&HFF&)}\(escape(text))"
                    ))
                }
            case .handoff(let handoff) where handoff.config.handoffMode == .slashIntoPieces && !isArrival:
                // A blade of light, and a soft glow around it. It is a diamond of 200 by 6 pixels.
                let isForward = handoff.config.knockOffDirection.vector.dx >= 0, lean = isForward ? 14 : -14, long = 0.5 * (isVertical ? frame.height : frame.width) + 30 * px
                let blade = window.lowerBound..<(window.lowerBound + max(120, at(0.8))), cut = blade.count * 3 / 100 * 10
                // 19q: another blade for another line. A player turns it first and mirrors it then, so the angle is the other way around.
                let draw = variety?.draw(.blades, syllable: 0), isFlipped = draw?.isMirrored == true, angle = lean - (isVertical ? 90 : 0)
                for (wide, blur, alpha) in [(3.0, 6.0, "70"), (1, 1.5, "00")] {
                    if let light = shape(blade, "\\pos(\(point(middle)))", "\\1c\(alpha == "00" ? "&HFFFFFF&" : colors.flashOutline)\\1a&H\(alpha)&\(Self.blurTag(blur * px))\(isFlipped ? "\\fry180" : "")\\frz\(isFlipped ? -angle : angle)\\fscx0\\fscy\(Self.pixels(100 * wide * px))\\t(0,\(cut),0.6,\\fscx\(Self.pixels(long)))\\t(\(cut),\(blade.count),\\1a&HFF&\\fscy0)",
                                         draw?.drawing ?? "m 0 3 l 100 0 l 200 3 l 100 6", layer: top) { above.append(light) }
                }
            case .handoff(let handoff) where handoff.config.handoffMode.isExtended || handoff.config.packHandoff != nil:
                let room = min(limit, particleLimit) / max(1, passages.count)
                guard room > 0 else { continue }
                for event in handoffShapes(handoff, passage: passage, isArrival: isArrival, window: window, frame: frame, layout: layout, look: look, limit: room) {
                    if event.layer <= look.layer { below.append(event) } else { above.append(event) }
                }
            case .packTransition(let pack):
                let room = min(limit, particleLimit) / max(1, passages.count)
                let span = first..<((passage.starts.max() ?? first) + length)
                for event in packTransitionShapes(pack, arrival: isArrival, window: span, frame: frame, look: look, limit: room) {
                    if event.layer <= look.layer { below.append(event) } else { above.append(event) }
                }
            case .transition(let kind) where kind.isPack:
                let room = min(limit, particleLimit) / max(1, passages.count)
                let letters = kind.isStylized ? KaraokeTransitionLetters(syllables.map(\.text).joined(), rows: layout.rows.count, tags: tags.joined(), scale: fontScale, escape: escape) : nil
                let art = packShapes(kind, passage, layer: look.layer, back: look.layer - (hasBackLayer ? 1 : 0), limit: room, letters: letters)
                below += art.below
                above += art.above
            case .transition(let kind):
                let room = min(limit, particleLimit) / max(1, passages.count)
                guard room > 0 else { continue }
                let text = syllables.map(\.text).joined().trimmingCharacters(in: .whitespaces)
                // 19u: letters and syllables that go one by one have shapes of their own.
                let shapes = kind.isCreative ? creativeStage(kind, passage, frame: frame, pieces: layout.pieces, top: top, limit: room) : epicStage(kind, window: window, frame: frame, arrival: isArrival, pieces: layout.pieces,
                                       top: top, limit: room, ghost: layout.rows.count == 1 ? escape(text) : "")
                for event in shapes {
                    if event.layer < top { below.append(event) } else { above.append(event) }
                }
            default: break
            }
        }
        return (below, above)
    }
}
