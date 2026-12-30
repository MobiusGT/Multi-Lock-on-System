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
            // 20m: an event with all of the line grows from its anchor, so it is moved along to keep its middle.
            if kind.isStylized, center == nil, isClear, !alignment.contains("\\an5") {
                let away = isVertical ? box.minY - frame.midY : frame.midY - (alignment.contains("\\an8") ? box.minY : box.maxY)
                let shift = (isVertical ? along : tall.map(track) ?? along).map { away * ($0 - 1) }
                motion.add(isVertical ? \.slide : \.hop, shift)
                motion.cuts += shift.points.map(\.ms).filter { $0 > time && $0 < window.upperBound }
            }
            if let center, isClear {
                let offset = isVertical ? center.y - frame.midY : center.x - frame.midX
                if abs(offset) > 0.5 { motion.add(\.slide, along.map { offset * ($0 - 1) }) }
            }
        }
        /// 20m: a page sorts events by their start, so what is behind the letters stays behind them only when they start anew after it.
        func seam(_ shares: Double...) {
            guard isClear else { return }
            motion.cuts += shares.map { time + Int((Double(length / 10) * (passage.isArrival ? $0 : 1 - $0)).rounded()) * 10 }.filter { $0 > time && $0 < window.upperBound }
        }
        /// Hard cuts have one side before the line and one after it, when the drawing runs forward both times.
        func cut(in arrives: Double, out leaves: Double) { let at = passage.isArrival ? arrives : 1 - leaves; show(at - 0.02, at) }
        let parted: Veil.Kind = .split(isAcross: false)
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
        // 20m: T61–T67, T89 and T94–T96
        case .serifTitleCard: show(0.6, 0.62); size([(0, 1.1), (0.62, 1.1), (0.8, 1), (1, 1)])
        case .flashCardCuts: show(0.63, 0.65)
        case .hugeLetters: show(0.72, 0.76); size([(0, 1.16), (0.74, 1.16), (0.9, 1), (1, 1)])
        case .redSlabTitles: show(0.6, 0.62)
        case .jazzColorBlocks: show(0.38, 0.4)
        case .recordScratch:
            show(0, 0.12); slide([(0, -0.5), (0.34, 0.06), (0.52, -0.26), (0.6, -0.26), (0.82, 0.03), (0.92, 0), (1, 0)]); seam(0.34, 0.52, 0.6, 0.92)
        case .freezeNameCard: show(0, 0.08); size([(0, 1.35), (0.16, 1), (1, 1)]); flash(0.16)
        case .daysLeft: cut(in: 0.68, out: 0.04)
        case .todaysResult: cut(in: 0.3, out: 0.34); size([(0, 1.12), (0.3, 1.12), (0.46, 1), (1, 1)])
        case .pleaseStandBy: show(0.6, 0.62)
        case .wrongShow: show(0.28, 0.3)
        // T68–T78
        case .steelDoorSlam: clip(parted, [(0, 0), (0.3, 0), (0.9, 1), (1, 1)])
        case .shiftingCastleRooms: show(0.42, 0.44)
        case .endlessTatamiRooms: show(0.32, 0.66); size([(0, 0.22), (0.82, 1), (1, 1)]); seam(0.86)
        case .doorInTheRuins: clip(parted, [(0, 0), (0.42, 0), (0.9, 1), (1, 1)]); seam(0.2, 0.95); flash(0.62)
        case .fourColorDoorDial: clip(parted, [(0, 0), (0.66, 0), (0.95, 1), (1, 1)])
        case .pinkDoor: clip(.edge(.left), [(0, 0.999), (1, 1)]); slide([(0, -1.02), (0.28, -1.02), (0.86, 0), (1, 0)]); seam(0.14, 0.95)
        case .truthGate: clip(parted, [(0, 0), (0.34, 0), (0.95, 1), (1, 1)]); seam(0.95)
        case .upsideDownCastle: show(0.3, 0.72); rise([(0, 0.26), (0.8, 0)]); flash(0.64); seam(0.28, 0.95)
        case .sunbeamInTheRain: show(0.34, 0.72); flash(0.66); seam(0.3, 0.95)
        case .nameReturn: show(0.54, 0.82); rise([(0, 0.18), (0.54, 0.18), (0.86, 0)]); motion.add(\.shear, track([(0, -0.3), (0.54, -0.3), (0.86, 0)])); seam(0.6)
        case .treeOvernight: show(0.36, 0.64); size([(0, 0.72), (0.36, 0.72), (0.82, 1), (1, 1)]); seam(0.36, 0.95)
        // T79–T88, T90 and T93
        case .sealIntoCard: show(0.28, 0.44); size([(0, 0.04), (0.3, 0.04), (0.86, 1.03), (1, 1)]); seam(0.36, 0.92)
        case .fiveSealedPieces: show(0.55, 0.62); size([(0, 1.25), (0.56, 1.25), (0.74, 1), (1, 1)]); flash(0.64); seam(0.56, 0.95)
        case .capsuleToss: show(0.46, 0.64); size([(0, 0.2), (0.46, 0.2), (0.74, 1.08), (0.88, 1), (1, 1)])
        case .twoFingerTeleport:
            show(0.14, 0.3)
            size([(0, 1.7), (0.4, 1.22), (0.62, 1), (1, 1)], [(0, 0.04), (0.4, 0.26), (0.62, 1), (1, 1)])
            slide([(0, 0.03), (0.4, -0.02), (0.62, 0.014), (0.72, -0.012), (0.82, 0.006), (0.92, 0), (1, 0)])
        case .shellOfSand: clip(parted, [(0, 0), (0.5, 0), (0.95, 1), (1, 1)])
        case .cloudSplitter: clip(.split(isAcross: true), [(0, 0), (0.38, 0), (0.92, 1), (1, 1)])
        case .threeMachineCombine: show(0.58, 0.68); size([(0, 0.8), (0.58, 0.8), (0.8, 1.04), (1, 1)]); flash(0.68)
        case .armorFromStatue: show(0.32, 0.54); size([(0, 0.68), (0.32, 0.68), (0.62, 1), (1, 1)]); flash(0.68)
        case .fallingColony: cut(in: 0.6, out: 0.6)
        case .spaceDivide: clip(parted, [(0, 0), (0.3, 0), (0.94, 1), (1, 1)])
        case .burntToWhiteAsh:
            clip(.edge(.left), [(0, 0), (0.62, 1), (1, 1)])
            motion.tintColor = "&HE4EAEC&"
            motion.add(\.tint, track([(0, 1), (0.62, 1), (1, 0)]))
        case .cardSweep:
            show(0, 0.14); slide([(0, 1.5), (0.1, 1.5), (0.64, 0), (1, 0)]); motion.add(\.angle, track([(0, -16), (0.1, -16), (0.64, 0), (1, 0)]))
        // T91, T92 and T97–T101
        case .centerStageMark: show(0.28, 0.48); rise([(0, -0.3), (0.28, -0.3), (0.5, 0.05), (0.62, 0), (1, 0)]); seam(0.28, 0.94)
        case .pictogramCrowd: clip(parted, [(0, 0), (0.1, 0), (0.88, 1), (1, 1)])
        case .everyoneBackInside:
            // Out of the house, or back into it, whatever row a syllable is in.
            let house = veiled(frameBox), dx = isVertical ? house.midY - frame.midY : house.midX - frame.midX, dy = isVertical ? house.midX - frame.midX : frame.midY - house.midY
            show(0, 0.2)
            slide([(0, dx / w), (0.42, 0.45 * dx / w), (0.78, 0), (1, 0)])
            rise([(0, dy / h - 0.1), (0.2, dy / h + 0.52), (0.42, 0), (0.6, 0.3), (0.78, 0), (1, 0)])
            motion.stretch(track([(0, 0.35), (0.42, 1), (1, 1)]), track([(0, 0.35), (0.36, 1), (0.42, 0.8), (0.52, 1.08), (0.78, 0.92), (1, 1)]))
        case .splitPanelRally: show(0.38, 0.4)
        case .conceptSketch:
            clip(.edge(.left), [(0, 0), (0.72, 1), (1, 1)])
            motion.add(\.hollow, track([(0, 1), (0.6, 1), (0.92, 0)]))
        case .endlessLoop:
            // The second time around, everything is a little off.
            let loop = KaraokeEndlessLoop(variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0), kind)
            motion.show(track([(0, 0), (0.1, 1), (0.4, 1), (0.44, 0), (0.54, 1), (1, 1)]))
            slide([(0, -loop.reach), (0.28, 0), (0.42, 0), (0.44, loop.side * loop.reach), (0.76, 0), (1, 0)])
            rise([(0, 0), (0.42, 0), (0.44, loop.drop), (0.76, 0), (1, 0)])
            motion.add(\.angle, track([(0, 0), (0.42, 0), (0.44, loop.tilt), (0.76, 0), (1, 0)]))
            motion.tintColor = ASSExporter.assColorCode(fromHex: loop.second) ?? "&HFFFFFF&"
            motion.add(\.tint, track([(0, 0), (0.42, 0), (0.44, 0.7), (0.9, 0), (1, 0)]))
        case .goldLeafPainting: show(0.18, 0.6); size([(0, 0.93), (0.8, 1), (1, 1)]); flash(0.62)
        default: break
        }
        if kind.hasBackSeams, isClear { motion.cuts += backSeams(kind, passage, index, in: window, motion) }
    }

    /// 20n: when the letters start anew, so a page, which sorts events by their start, keeps every drawing behind them that starts while
    /// they are on screen. One moment is enough for all of those that start before the letters can be seen.
    private func backSeams(_ kind: KaraokeWholeLineTransition, _ passage: Passage, _ index: Int, in window: Range<Int>, _ motion: Motion) -> [Int] {
        let engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0), own = veiled(passage.units[index].box)
        // Syllables take turns, and what is drawn for one of them reaches into the ones beside it. In one house they share its time.
        let near = kind.ownUnit == .perSyllable && !kind.isShared
            ? passage.units.indices.filter { $0 != index && abs($0 - index) < 3 && veiled(passage.units[$0].box).intersects(own) } : []
        let starts = ([index] + near).flatMap { unit in
            let late = window.lowerBound + passage.starts[unit] - passage.starts[index]
            let time = kind.isShared ? window.lowerBound + passage.shared.lowerBound - passage.starts[index]..<window.lowerBound + passage.shared.upperBound - passage.starts[index] : late..<late + passage.length
            return KaraokeTransitionPack.backOpenings(kind, arrival: passage.isArrival, isStar: KaraokeTransitionPack.drawsStar(kind, engine, unit)).map { KaraokeTransitionPack.moment($0, in: time) }
        }
        let curtains = [motion.presence].compactMap(\.self) + motion.veils.filter { $0.window == window }.map(\.open)
        let seen = stride(from: window.lowerBound, through: window.upperBound, by: 10).filter { ms in !curtains.contains { $0.value(at: ms) <= 0 } }
        guard let first = seen.first, let last = seen.last else { return [] }
        return starts.filter { $0 > first && $0 < last } + [starts.filter { $0 <= first }.max()].compactMap(\.self)
    }

    /// 20n: whether a handoff of the line draws behind the letters, its own or those of the other line.
    var handsOverBehind: Bool {
        stages.contains { stage in
            guard case .handoff(let handoff) = stage.kind else { return false }
            return handoff.config.handoffMode.drawsBehind || handoff.config.packHandoff?.drawsBehind == true
        }
    }

    /// 20n: whether a syllable is sung while its drawings come or go, as in a line without time around it. Its sweep cannot start anew then, so
    /// the letters get a layer of their own instead.
    func singsOverPack(_ pieces: [KaraokeLineLayout.Piece], rows: [CGRect]) -> Bool {
        // A shared pack prop spans every staggered unit. Even with free lead time, its
        // exit can start after the text event, so it always needs the lower layer.
        let active = stages
        if active.contains(where: { if case .packTransition(let pack) = $0.kind { pack.drawsBehind } else { false } }) { return true }
        let sung = pieces.filter { $0.endCs > $0.startCs }
        guard let first = sung.map(\.startCs).min(), let last = sung.map(\.endCs).max(),
              active.contains(where: { if case .transition(let kind) = $0.kind { kind.drawsBehind } else { false } }) else { return false }
        return (isSplit ? passages(pieces, rows: rows) : wholeStages(sung: first * 10..<last * 10)).contains { passage in
            guard case .transition(let kind) = passage.stage?.kind, kind.drawsBehind else { return false }
            return zip(passage.units, passage.starts).contains { unit, start in
                let own = unit.pieces.isEmpty ? sung[...] : pieces[unit.pieces].filter { $0.endCs > $0.startCs }[...]
                return own.contains { passage.isArrival ? start + passage.length > $0.startCs * 10 : start < $0.endCs * 10 }
            }
        }
    }
}

private extension KaraokeLineAnimator.Passage {
    /// From the first moment to the last one of all of its units.
    var shared: Range<Int> { (starts.min() ?? 0)..<(starts.max() ?? 0) + length }
}

// MARK: - Drawings in local row coordinates

extension KaraokeLineAnimator {
    func packShapes(
        _ kind: KaraokeWholeLineTransition, _ passage: Passage, layer: Int, back: Int, limit: Int, letters: KaraokeTransitionLetters? = nil
    ) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        guard limit > 0, passage.length > 0, let first = passage.starts.min(), let last = passage.starts.max() else { return ([], []) }
        let engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0)
        // 20m: syllables that share one house have one drawing, for as long as any of them is on its way.
        let isShared = kind.isShared
        let pieces = (isShared ? 0..<1 : passage.units.indices).map { index in
            let box = veiled(isShared ? frameBox : passage.units[index].box), start = isShared ? first : passage.starts[index], end = isShared ? last : start
            // 21i: any layer but the one of the particles, which tells loose bits from the rest.
            let paint = KaraokeShapePass(durationMs: durationMs, unit: unit, top: KaraokeLayerOrder.particles + 1, turn: columnTurn)
            let art = KaraokeTransitionPack(paint, frame: columnTurn?.line(box) ?? box, index: index,
                window: start..<(end + passage.length), arrival: passage.isArrival, engine: engine, kind: kind, skyHop: skyHop(box), letters: letters)
            art.drawAll()
            return art.placed
        }
        let events = Self.fitting(pieces, limit: limit)
        // 20n: what is in front has a layer above the letters, because a page sorts events by their start and letters can start anew after it.
        func placed(_ isBehind: Bool, _ layer: Int) -> [KaraokeAnimatedEvent] {
            events.filter { ($0.isBehind || $0.event.layer == KaraokeLayerOrder.particles) == isBehind }.map { shape in
                var event = shape.event
                if event.layer != KaraokeLayerOrder.particles { event.layer = layer }
                return event
            }
        }
        return (placed(true, back), placed(false, layer + 2))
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
        default: isStylized
        }
    }

    /// Syllables that share one drawing.
    var isShared: Bool { self == .everyoneBackInside }

    /// 20n: whether some of its drawings are behind the letters.
    var drawsBehind: Bool { isPack && (!isCover || isStylized) }

    /// 20n: the ones whose letters start anew with each drawing behind them. The others of 20m name those moments themselves.
    var hasBackSeams: Bool {
        switch self {
        case .everyoneBackInside, .conceptSketch, .endlessLoop, .goldLeafPainting: true
        default: isPack && !isStylized && !isCover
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
    let letters: KaraokeTransitionLetters?
    /// 20m: the events that a cover draws behind the letters.
    private var behindRuns: [Range<Int>] = []
    private var isBack = false
    /// 21i: whether what is drawn is a loose bit, on the layer of the particles.
    private var isLoose = false
    /// 20n: when each drawing behind the letters starts, as a share of the window.
    private var openings: [Double] = []
    /// 20n: whether a line is drawn as a star or a heart around the letters.
    let isStar: Bool
    var placed: [(event: KaraokeAnimatedEvent, isBehind: Bool)] {
        paint.events.enumerated().map { number, event in (event, !kind.isCover || behindRuns.contains { $0.contains(number) }) }
    }
    var w: Double { frame.width }
    var h: Double { frame.height }
    var u: Double { paint.unit }
    var mid: CGPoint { at(0) }
    let white = "#FFFDF2", ink = "#17192B", gold = "#FFBE44", red = "#FF4057"
    let cyan = "#4BE8FF", pink = "#FF83C4", blue = "#356BE5", steel = "#91ACCD", mint = "#45F6AC"
    let tile = IconicShape.tile, dot = IconicShape.disc, ring = IconicShape.ring, glint = IconicShape.glint

    init(_ paint: KaraokeShapePass, frame: CGRect, index: Int, window: Range<Int>, arrival: Bool,
         engine: KaraokeEffectVariationEngine, kind: KaraokeWholeLineTransition, skyHop: Double, letters: KaraokeTransitionLetters? = nil, isStar: Bool? = nil) {
        self.paint = paint
        self.frame = frame
        self.index = index
        self.window = window
        self.arrival = arrival
        self.engine = engine
        self.kind = kind
        self.skyHop = skyHop
        self.letters = letters
        self.isStar = isStar ?? Self.drawsStar(kind, engine, index)
    }

    static func drawsStar(_ kind: KaraokeWholeLineTransition, _ engine: KaraokeEffectVariationEngine, _ index: Int) -> Bool {
        kind == .drawnHeartOrStar && engine.variantIndex(key: "drawnHeartOrStar", count: 2, syllable: index) == 1
    }

    static func moment(_ share: Double, in window: Range<Int>) -> Int {
        window.lowerBound + Int((Double(window.count / 10) * min(1, max(0, share))).rounded()) * 10
    }

    private struct Opening: Hashable {
        let kind: KaraokeWholeLineTransition
        let arrival: Bool
        let isStar: Bool
    }

    /// 20n: when the drawings behind the letters start, found once by drawing each of them into nothing.
    private static let backOpenings: [Opening: [Double]] = {
        var found: [Opening: [Double]] = [:]
        for kind in KaraokeWholeLineTransition.allCases where kind.hasBackSeams {
            for arrival in [true, false] {
                for isStar in kind == .drawnHeartOrStar ? [false, true] : [false] {
                    let art = KaraokeTransitionPack(
                        KaraokeShapePass(durationMs: 1_000, unit: 1, top: 0), frame: CGRect(x: 0, y: 0, width: 400, height: 40), index: 0, window: 0..<1_000, arrival: arrival,
                        engine: KaraokeEffectVariationEngine(lineID: 0, userSeed: 0), kind: kind, skyHop: 1, isStar: isStar
                    )
                    art.drawAll()
                    found[Opening(kind: kind, arrival: arrival, isStar: isStar)] = Set(art.openings).sorted()
                }
            }
        }
        return found
    }()

    /// 21i: the ones with loose bits, found the same way.
    private static let loose = Set(KaraokeWholeLineTransition.allCases.filter { kind in
        kind.isPack && [true, false].contains { arrival in
            let art = KaraokeTransitionPack(
                KaraokeShapePass(durationMs: 1_000, unit: 1, top: KaraokeLayerOrder.particles + 1), frame: CGRect(x: 0, y: 0, width: 400, height: 40), index: 0, window: 0..<1_000,
                arrival: arrival, engine: KaraokeEffectVariationEngine(lineID: 0, userSeed: 0), kind: kind, skyHop: 1
            )
            art.drawAll()
            return art.paint.events.contains { $0.layer == KaraokeLayerOrder.particles }
        }
    })

    static func drawsParticles(_ kind: KaraokeWholeLineTransition) -> Bool { loose.contains(kind) }

    static func backOpenings(_ kind: KaraokeWholeLineTransition, arrival: Bool, isStar: Bool) -> [Double] {
        backOpenings[Opening(kind: kind, arrival: arrival, isStar: isStar)] ?? []
    }

    func drawAll() {
        switch kind.group {
        case .tvFilm, .battle, .mecha: filmBattleMecha()
        case .magic, .supernatural, .romance: magicSuperRomance()
        case .stage, .games, .comedySport: stageGamesComedy()
        case .titleCards, .doorsWorlds: stylizedCardsDoors()
        case .cardsAction, .stageFlourish: stylizedActionStage()
        default: break
        }
    }

    /// 20m: whether another drawing goes on where this one stops, or stopped where this one starts. Neither of them fades there.
    enum Link { case none, goesOn, joins }

    func behind(_ body: () -> Void) {
        let first = paint.events.count
        isBack = true
        body()
        isBack = false
        behindRuns.append(first..<paint.events.count)
    }

    /// 21i: sparks, dust, petals and shards, below the letters and their glow. What hides the line while it changes stays in front.
    func loose(_ body: () -> Void) {
        isLoose = true
        body()
        isLoose = false
    }

    func at(_ x: Double, _ y: Double = 0) -> CGPoint { CGPoint(x: frame.midX + x * w, y: frame.midY + y * h) }
    func sample(_ i: Int, _ low: Double, _ high: Double) -> Double {
        engine.sample(key: kind.rawValue, syllable: index, particle: i, low: low, high: high)
    }

    /// The times of a drawing in the line. A countdown always runs forwards, even when the line is leaving, and so does what falls on it.
    func clock(_ start: Double, _ end: Double, cap: Int? = nil) -> (start: Int, length: Int, forward: Bool)? {
        let forward = switch kind {
        case .filmLeader, .selfDestruct, .midnightStrike, .daysLeft, .todaysResult, .fallingColony: true
        default: arrival
        }
        func time(_ share: Double) -> Int { Self.moment(share, in: window) }
        let first = time(forward ? start : 1 - end), last = time(forward ? end : 1 - start)
        guard last > first else { return nil }
        let duration = min(last - first, cap ?? window.count)
        return (forward ? first : last - duration, duration, forward)
    }

    func draw(
        _ path: String, _ color: String, _ start: Double, _ end: Double, _ from: CGPoint, _ width: Double, _ height: Double,
        to: CGPoint? = nil, turn: Double = 0, spin: Double? = nil, zoom: Double = 1, alpha: String = "00",
        blur: Double = 0, fade: Int = 30, cap: Int? = nil, pivot: CGPoint? = nil, flip: Double? = nil, reshape: (wide: Double, tall: Double)? = nil, link: Link = .none, isPart: Bool = false
    ) {
        guard let (a, duration, forward) = clock(start, end, cap: cap) else { return }
        if isBack || !kind.isCover { openings.append(forward ? start : 1 - end) }
        let angle = forward ? turn : spin ?? turn
        let origin = pivot.map { "\\org(\(KaraokeShapePass.point(paint.turn?.column($0) ?? $0)))" } ?? ""
        var tags = origin + "\\frz\(KaraokeLineAnimator.pixels(angle))"
        var change = spin.map { "\\frz\(KaraokeLineAnimator.pixels(forward ? $0 : turn))" } ?? ""
        if let flip {
            tags += "\\fry\(forward ? 0 : Int(flip))"
            change += "\\fry\(forward ? Int(flip) : 0)"
        }
        // 20m: a new width and a new height, in script pixels.
        var (width, height) = (width, height)
        if let reshape {
            change += "\\fscx\(KaraokeLineAnimator.pixels(forward ? reshape.wide : width))\\fscy\(KaraokeLineAnimator.pixels(forward ? reshape.tall : height))"
            if !forward { (width, height) = reshape }
        }
        let scale = forward ? 1 : zoom
        let target = zoom == 1 ? nil : forward ? zoom : 1 / zoom
        let ends: (in: Bool, out: Bool)? = switch link {
        case .none: nil
        case .goesOn: (forward, !forward)
        case .joins: (!forward, forward)
        }
        // 20n: a part of a drawing keeps its place in the square of 100 units that all of them share. A player only moves a path that starts
        // at 0 0 to its middle, so the path goes there and its place takes over the way that it was moved.
        let part = isPart ? KaraokeLineAnimator.partOfSquare(path) : (path: path, x: 0, y: 0)
        let away = CGVector(dx: part.x * width, dy: part.y * height)
        // A player turns a shape around `\org` after it is put into its place, so in a column the place is the one of the row there.
        func placed(_ p: CGPoint) -> CGPoint {
            let p = CGPoint(x: p.x + away.dx, y: p.y + away.dy)
            guard let pivot, let turn = paint.turn else { return p }
            let hinge = turn.column(pivot)
            return turn.line(CGPoint(x: hinge.x + p.x - pivot.x, y: hinge.y + p.y - pivot.y))
        }
        var surface = isLoose ? paint.loose : paint
        surface.events = []
        surface.draw(part.path, color, a..<(a + duration), placed(forward ? from : to ?? from), width * scale, height * scale,
                     to: forward ? to.map(placed) : to.map { _ in placed(from) }, above: true, alpha: alpha, blur: blur, tags: tags,
                     change: change, zoom: target, fade: min(fade, duration / 30 * 10), ends: ends)
        paint.events += surface.events
    }

    func sparks(_ n: Int, at p: CGPoint, start: Double, end: Double, color: String, reach: Double = 0.42) {
        for i in 0..<n {
            let angle = Double(i) * 2 * .pi / Double(n)
            let r = sample(i, 0.55, 1.1) * h * reach
            let q = CGPoint(x: p.x + cos(angle) * r, y: p.y + sin(angle) * r)
            loose { draw(glint, color, start, end, p, h * 0.09, h * 0.13, to: q, spin: 85, zoom: 0.2) }
        }
    }

    /// Smoke that `hides` the line while it changes stays in front of it.
    func puff(_ x: Double, _ y: Double, _ radius: Double, _ i: Int, start: Double, end: Double, down: Bool = false, hides: Bool = false) {
        let q = at(x + sample(i, -0.08, 0.08), y + (down ? 0.24 : -0.24))
        func smoke() { draw(dot, white, start, end, at(x, y), h * radius, h * radius, to: q, zoom: 1.8, alpha: "64", blur: 4) }
        if hides { smoke() } else { loose(smoke) }
    }
}
