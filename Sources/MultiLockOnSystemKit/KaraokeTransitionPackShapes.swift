import Foundation

// MARK: - 20l Line Transitions

extension KaraokeLineAnimator {
    /// Positive hop moves right in a column. Use the inner side of either column, and
    /// leave space above a horizontal line for the full four-point star.
    private func skyHop(_ frame: CGRect) -> Double {
        if isVertical { return frame.midX > canvas.width / 2 ? -1.5 : 1.5 }
        return min(1.5, max(0, frame.midY / max(1, frame.height) - 0.24))
    }

    /// Motion tracks read from hidden to settled. Reversing the same keys keeps the two ends in register
    /// even when a short lead collapses several keys to the same centisecond.
    func addPackMotion(
        _ kind: KaraokeWholeLineTransition, _ passage: Passage, _ index: Int, at time: Int,
        isClear: Bool, center: CGPoint?, to motion: inout Motion
    ) {
        let length = passage.length
        guard length >= 10 else { return }
        let frame = veiled(passage.units[index].box), window = time..<(time + length)
        let w = isVertical ? frame.height : frame.width, h = isVertical ? frame.width : frame.height
        let sign = index.isMultiple(of: 2) ? 1.0 : -1.0
        typealias Keys = [(Double, Double)]
        func track(_ keys: Keys) -> KaraokeTrack {
            let points = passage.isArrival ? keys : keys.reversed().map { (1 - $0.0, $0.1) }
            return Self.moments(points, from: time, length)
        }
        func show(_ start: Double, _ end: Double) { motion.show(track([(0, 0), (start, 0), (end, 1), (1, 1)])) }
        func flash(_ at: Double) {
            motion.flash = motion.flash.merged(with: track([(0, 0), (max(0, at - 0.12), 0), (at, 1), (min(1, at + 0.2), 0), (1, 0)]), max)
        }
        func clip(_ kind: Veil.Kind, _ keys: Keys = [(0, 0), (1, 1)]) {
            motion.veils.append(Veil(kind: kind, isArrival: passage.isArrival, window: window, frame: frame, open: track(keys)))
            motion.show(.constant(1))
        }
        func move(_ path: WritableKeyPath<Motion, KaraokeTrack>, _ keys: Keys) {
            // Only a silent stretch can split into several straight moves.
            let way = track(isClear ? keys : [keys[0], (1, 0)])
            motion.add(path, way)
            if isClear { motion.cuts += way.points.map(\.ms).filter { $0 > time && $0 < window.upperBound } }
        }
        func slide(_ keys: Keys) { move(\.slide, keys.map { ($0.0, $0.1 * w) }) }
        func rise(_ keys: Keys) { move(\.hop, keys.map { ($0.0, $0.1 * h) }) }
        func size(_ wide: Keys, _ tall: Keys? = nil) {
            let along = track(wide)
            motion.stretch(along, tall.map(track) ?? along)
            if let center, isClear {
                let offset = isVertical ? center.y - frame.midY : center.x - frame.midX
                if abs(offset) > 0.5 { motion.add(\.slide, along.map { offset * ($0 - 1) }) }
            }
        }
        switch kind {
        case .eyecatchPlate:
            show(0.2, 0.36)
            slide([(0, -0.7), (0.35, 0.03), (0.52, 0)])
            motion.add(\.angle, track([(0, 22), (0.42, 0)]))
        case .previewCuts:
            clip(.preview, [(0, 0), (0.24, 0), (0.26, 1), (0.49, 1), (0.51, 2), (0.74, 2), (0.76, 3), (1, 3)])
            motion.show(track([(0, 0), (0.06, 1), (0.23, 1), (0.25, 0), (0.29, 1), (0.5, 0), (0.54, 1), (0.75, 0), (0.79, 1), (1, 1)]))
        case .celStack:
            if isClear { motion.cuts += [time, time + length] }
            clip(.cels, [(0, 0), (0.8, 1), (1, 1)])
            show(0, 0.22)
            motion.add(\.hollow, track([(0, 1), (0.32, 1), (0.54, 0)]))
            slide([(0, -0.24), (0.42, 0)])
        case .filmLeader, .selfDestruct:
            // Count down before the flash on either side of the line.
            let reveal = passage.isArrival ? 0.7 : 0.03
            clip(.split(isAcross: false), [(0, 0), (reveal, 0), (reveal + 0.27, 1), (1, 1)])
            flash(passage.isArrival ? 0.8 : 0.2)
        case .storyboardToFinal:
            show(0, 0.25)
            motion.add(\.hollow, track([(0, 1), (0.44, 1), (0.7, 0)]))
            motion.add(\.blur, track([(0, 2 * unit), (0.47, 0)]))
            flash(0.66)
        case .crtPowerOff:
            size([(0, 0.01), (0.42, 1), (1, 1)], [(0, 0.01), (0.44, 0.04), (0.88, 1.06), (1, 1)])
            show(0.34, 0.48)
            flash(0.48)
        case .bladeRain: show(0.34, 0.52); rise([(0, 0.22), (0.54, 0)]); flash(0.51)
        case .floorUppercut, .stageLift:
            show(0.08, 0.29)
            rise([(0, -0.44), (0.48, 0.32), (0.78, -0.05), (1, 0)])
        case .flashStepApproach:
            size([(0, 0.38), (0.25, 0.38), (0.29, 0.62), (0.52, 0.62), (0.56, 0.83), (0.78, 0.83), (0.82, 1.05), (1, 1)])
            motion.show(track([(0, 0), (0.05, 0.5), (0.25, 0), (0.29, 0.7), (0.52, 0), (0.56, 0.9), (0.78, 0), (0.82, 1), (1, 1)]))
        case .chainHaul:
            show(0, 0.16); slide([(0, -1.2), (0.72, 0.06), (0.86, -0.025), (1, 0)])
        case .decoySwap: show(0.38, 0.53); motion.add(\.blur, track([(0, 6 * unit), (0.7, 0)]))
        case .wallBreak, .finishTape:
            show(0.23, 0.4); size([(0, 0.28), (0.55, 1.2), (1, 1)]); flash(0.4)
        case .cutInStrip:
            show(0, 0.23); slide([(0, -1.5), (0.44, 0)]); motion.add(\.shear, track([(0, -0.35), (0.62, 0)]))
        case .catapultLaunch:
            show(0.37, 0.5); slide([(0, -1.4), (0.45, -1.4), (0.85, 0.04), (1, 0)])
        case .dockingLatch: clip(.box, [(0, 0), (0.6, 1), (1, 1)]); flash(0.62)
        case .hangarLift, .grimoire, .loveLetter, .pipePop:
            rise([(0, -0.58), (0.22, -0.47), (0.88, 0)])
            show(0.16, 0.48)
            if kind == .grimoire { flash(0.55) }
        case .dropPods: clip(.split(isAcross: false), [(0, 0), (0.48, 0), (0.93, 1), (1, 1)])
        case .printHead, .teleportPad: clip(.fromBaseline)
        case .hingeUnfold:
            motion.add(index.isMultiple(of: 2) ? \.lean : \.spin, track([(0, sign * 90), (0.8, -sign * 5), (1, 0)]))
            show(0, 0.2)
        case .drawnHeartOrStar, .keyholeOfLight, .midnightStrike:
            clip(.box, [(0, 0), (0.42, 0), (0.94, 1), (1, 1)]); flash(0.7)
        case .bloomingBud, .mirrorBall: show(0.18, 0.74); size([(0, 0.48), (0.8, 1.06), (1, 1)])
        case .swallowedByShadow:
            rise([(0, -0.53), (1, 0)]); show(0.16, 0.55)
            motion.add(\.blackEdge, track([(0, 1), (0.9, 0)]))
        case .endlessSlidingDoors, .classroomCurtain:
            clip(.split(isAcross: false), [(0, 0), (kind == .classroomCurtain ? 0.12 : 0.38, 0), (1, 1)])
        case .candleOut: show(0.32, 0.66); motion.add(\.shear, track([(0, 0.45), (0.74, 0)]))
        case .crowBurst: show(0.46, 0.72); rise([(0, 0.87), (1, 0)]); slide([(0, sign * 0.62), (1, 0)])
        case .threadDescent, .craneClaw:
            show(0, 0.24); rise([(0, 0.84), (0.65, -0.035), (0.73, 0)])
        case .burningPaper, .passingTrain, .umbrellaReveal, .chalkEraser, .windshieldWiper, .checkeredFlag:
            clip(.edge(.left))
        case .scatteredPhotos: show(0.62, 0.89); motion.add(\.angle, track([(0, 12), (0.9, 0)]))
        case .calendarTear: show(0.6, 0.8); motion.add(\.lean, track([(0, 70), (0.88, 0)]))
        case .wakingEyes:
            clip(.split(isAcross: true))
            motion.add(\.blur, track([(0, 10 * unit), (0.25, 8 * unit), (1, 0)]))
        case .shoreline: clip(.fromBaseline, [(0, 0), (0.27, 0.05), (1, 1)])
        case .lightByLight: show(0.08, 0.44); flash(0.38)
        case .marchingBandSplit:
            show(0, 0.18)
            slide([(0, sign * 1.1), (0.42, sign * 0.58), (0.56, sign * 0.58), (1, 0)])
            rise([(0, sign * 0.6), (0.42, sign * 0.18), (0.56, sign * 0.25), (1, 0)])
        case .encounterSpiral:
            clip(.box); motion.add(\.angle, track([(0, -80), (0.8, 0)]))
        case .fallingBlocks: show(0.57, 0.72); flash(0.72)
        case .slotReels:
            show(0.32, 0.63); rise([(0, 0.65), (0.68, -0.08), (0.8, 0)])
        case .bootLogo: show(0, 0.38); rise([(0, 0.85), (0.58, 0)]); flash(0.7)
        case .twinkleInTheSky:
            show(0.14, 0.29); size([(0, 0.01), (0.28, 0.08), (1, 1)]); rise([(0, skyHop(frame)), (0.26, skyHop(frame)), (1, 0)])
        case .cartoonDash: show(0.1, 0.26); slide([(0, 1.8), (0.58, 0)])
        case .giantMallet:
            show(0.06, 0.27)
            size([(0, 0.55), (0.45, 1.33), (0.78, 0.92), (1, 1)], [(0, 0.03), (0.45, 0.13), (0.78, 1.18), (1, 1)])
        case .bananaSlip:
            show(0, 0.22); slide([(0, 1.35), (0.78, 0)])
            motion.add(\.angle, track([(0, -78), (0.55, -45), (0.78, 12), (1, 0)]))
        case .fishingHook: show(0, 0.18); rise([(0, 1.45), (0.62, 0)])
        case .driftPark:
            show(0, 0.2); slide([(0, -1.35), (0.75, 0.07), (1, 0)])
            motion.add(\.angle, track([(0, 16), (0.68, -9), (1, 0)]))
        default: break
        }
    }
}

// MARK: - Drawings in local row coordinates

extension KaraokeLineAnimator {
    func packShapes(
        _ kind: KaraokeWholeLineTransition, _ passage: Passage, layer: Int, limit: Int
    ) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        guard limit > 0, passage.length > 0 else { return ([], []) }
        let engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0)
        let pieces = passage.units.indices.map { index in
            let box = veiled(passage.units[index].box), start = passage.starts[index]
            let paint = KaraokeShapePass(durationMs: durationMs, unit: unit, top: layer, turn: columnTurn)
            let art = KaraokeTransitionPack(paint, frame: columnTurn?.line(box) ?? box, index: index,
                window: start..<(start + passage.length), arrival: passage.isArrival, engine: engine, kind: kind, skyHop: skyHop(box))
            switch kind.group {
            case .tvFilm, .battle, .mecha: art.filmBattleMecha()
            case .magic, .supernatural, .romance: art.magicSuperRomance()
            case .stage, .games, .comedySport: art.stageGamesComedy()
            default: break
            }
            return art.paint.events
        }
        let events = Self.fitting(pieces, limit: limit)
        return kind.isCover ? ([], events) : (events, [])
    }
}

private extension KaraokeWholeLineTransition {
    var isCover: Bool {
        switch self {
        case .filmLeader, .crtPowerOff, .bladeRain, .decoySwap, .wallBreak, .dropPods, .selfDestruct, .printHead,
             .keyholeOfLight, .teleportPad, .swallowedByShadow, .endlessSlidingDoors, .crowBurst, .burningPaper,
             .loveLetter, .passingTrain, .umbrellaReveal, .classroomCurtain, .scatteredPhotos, .calendarTear,
             .chalkEraser, .wakingEyes, .windshieldWiper, .shoreline, .encounterSpiral, .craneClaw, .bootLogo,
             .pipePop, .giantMallet, .fishingHook, .checkeredFlag, .finishTape: true
        default: false
        }
    }
}

/// One temporary painter per word, letter or line. All geometry stays in the row until the final
/// quarter turn. Shape windows follow the same clock as the lyric, including a reversed exit.
final class KaraokeTransitionPack {
    var paint: KaraokeShapePass
    let frame: CGRect
    let index: Int
    let window: Range<Int>
    let arrival: Bool
    let engine: KaraokeEffectVariationEngine
    let kind: KaraokeWholeLineTransition
    let skyHop: Double
    var w: Double { frame.width }
    var h: Double { frame.height }
    var u: Double { paint.unit }
    var mid: CGPoint { at(0) }
    let white = "#FFFDF2", ink = "#17192B", gold = "#FFBE44", red = "#FF4057"
    let cyan = "#4BE8FF", pink = "#FF83C4", blue = "#356BE5", steel = "#91ACCD", mint = "#45F6AC"
    let tile = IconicShape.tile, dot = IconicShape.disc, ring = IconicShape.ring, glint = IconicShape.glint

    init(_ paint: KaraokeShapePass, frame: CGRect, index: Int, window: Range<Int>, arrival: Bool,
         engine: KaraokeEffectVariationEngine, kind: KaraokeWholeLineTransition, skyHop: Double) {
        self.paint = paint
        self.frame = frame
        self.index = index
        self.window = window
        self.arrival = arrival
        self.engine = engine
        self.kind = kind
        self.skyHop = skyHop
    }

    func at(_ x: Double, _ y: Double = 0) -> CGPoint { CGPoint(x: frame.midX + x * w, y: frame.midY + y * h) }
    func sample(_ i: Int, _ low: Double, _ high: Double) -> Double {
        engine.sample(key: kind.rawValue, syllable: index, particle: i, low: low, high: high)
    }

    func draw(
        _ path: String, _ color: String, _ start: Double, _ end: Double, _ from: CGPoint, _ width: Double, _ height: Double,
        to: CGPoint? = nil, turn: Double = 0, spin: Double? = nil, zoom: Double = 1, alpha: String = "00",
        blur: Double = 0, fade: Int = 30, cap: Int? = nil, pivot: CGPoint? = nil, flip: Double? = nil
    ) {
        // A countdown always runs forwards, even when the line is leaving.
        let forward = arrival || kind == .filmLeader || kind == .selfDestruct || kind == .midnightStrike
        func time(_ share: Double) -> Int {
            window.lowerBound + Int((Double(window.count / 10) * min(1, max(0, share))).rounded()) * 10
        }
        let first = time(forward ? start : 1 - end), last = time(forward ? end : 1 - start)
        guard last > first else { return }
        let duration = min(last - first, cap ?? window.count)
        let a = forward ? first : last - duration
        let angle = forward ? turn : spin ?? turn
        let origin = pivot.map { "\\org(\(KaraokeShapePass.point(paint.turn?.column($0) ?? $0)))" } ?? ""
        var tags = origin + "\\frz\(KaraokeLineAnimator.pixels(angle))"
        var change = spin.map { "\\frz\(KaraokeLineAnimator.pixels(forward ? $0 : turn))" } ?? ""
        if let flip {
            tags += "\\fry\(forward ? 0 : Int(flip))"
            change += "\\fry\(forward ? Int(flip) : 0)"
        }
        let scale = forward ? 1 : zoom
        let target = zoom == 1 ? nil : forward ? zoom : 1 / zoom
        paint.draw(path, color, a..<(a + duration), forward ? from : to ?? from, width * scale, height * scale,
                   to: forward ? to : to.map { _ in from }, above: true, alpha: alpha, blur: blur, tags: tags,
                   change: change, zoom: target, fade: min(fade, duration / 30 * 10))
    }

    func sparks(_ n: Int, at p: CGPoint, start: Double, end: Double, color: String, reach: Double = 0.42) {
        for i in 0..<n {
            let angle = Double(i) * 2 * .pi / Double(n)
            let r = sample(i, 0.55, 1.1) * h * reach
            let q = CGPoint(x: p.x + cos(angle) * r, y: p.y + sin(angle) * r)
            draw(glint, color, start, end, p, h * 0.09, h * 0.13, to: q, spin: 85, zoom: 0.2)
        }
    }

    func puff(_ x: Double, _ y: Double, _ radius: Double, _ i: Int, start: Double, end: Double, down: Bool = false) {
        let q = at(x + sample(i, -0.08, 0.08), y + (down ? 0.24 : -0.24))
        draw(dot, white, start, end, at(x, y), h * radius, h * radius, to: q, zoom: 1.8, alpha: "64", blur: 4)
    }
}
