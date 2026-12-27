import CoreGraphics
import Foundation

// MARK: - 20g / 21h 36 Stylized / Anime-Inspired Bounce Guide Trails (R45–R80)

extension KaraokeLineAnimator {
    /// Dispatches all 36 stylized bounce guide trails (`R45–R80`). All titles and shapes are original CC0 and 100% libass-safe.
    func emitStylizedGuideTrail(_ kind: KaraokeGuideTrackKind, ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        switch kind {
        case .splittingComet: return emitSplittingComet(ctx)
        case .braidedCord: return emitBraidedCord(ctx)
        case .bloomAndWitherSteps: return emitBloomAndWitherSteps(ctx)
        case .fishShapedWaves: return emitFishShapedWaves(ctx)
        case .sootCarryingStarCandy: return emitSootCarryingStarCandy(ctx)
        case .railsOverWater: return emitRailsOverWater(ctx)
        case .railsIntoTheStars: return emitRailsIntoTheStars(ctx)
        case .redTaillightStreaks: return emitRedTaillightStreaks(ctx)
        case .overclockedAfterimages: return emitGuideCloneAfterimages(ctx: ctx, neonRainbow: true)
        case .windingSerpentRoad: return emitWindingSerpentRoad(ctx)
        case .rubberArmStretch: return emitRubberArmStretch(ctx)
        case .sandStream: return emitSandStream(ctx)
        case .wireAndGasJets: return emitWireAndGasJets(ctx)
        case .pinkGumLine: return emitPinkGumLine(ctx)
        case .zigzagThunderStep: return emitZigzagThunderStep(ctx)
        case .iceWallSurge: return emitIceWallSurge(ctx)
        case .shadowRiderSmoke: return emitShadowRiderSmoke(ctx)
        case .pipeSmokeRibbon: return emitPipeSmokeRibbon(ctx)
        case .riverOfLivingLight: return emitRiverOfLivingLight(ctx)
        case .goldenButterflies: return emitGoldenButterflies(ctx)
        case .dreamParade: return emitDreamParade(ctx)
        case .blueFlowerPath: return emitBlueFlowerPath(ctx)
        case .greenSpiralBore: return emitGreenSpiralBore(ctx)
        case .unravelingRedSeam: return emitUnravelingRedSeam(ctx)
        case .puzzlePiecePath: return emitPuzzlePiecePath(ctx)
        case .skateTracings: return emitSkateTracings(ctx)
        case .rainbowAirCurrent: return emitRainbowAirCurrent(ctx)
        case .gondolaWake: return emitGondolaWake(ctx)
        case .tankTreads: return emitTankTreads(ctx)
        case .redCellStream: return emitRedCellStream(ctx)
        case .musketRow: return emitMusketRow(ctx)
        case .utilityPoles: return emitUtilityPoles(ctx)
        case .paperBirdSwarm: return emitPaperBirdSwarm(ctx)
        case .spinningTopGroove: return emitSpinningTopGroove(ctx)
        case .triangleEmbers: return emitTriangleEmbers(ctx)
        case .notebookScrawl: return emitNotebookScrawl(ctx)
        default: return []
        }
    }

    /// R45: Luminous twin-tailed comet streak splitting into cyan and rose forks behind the guide.
    private func emitSplittingComet(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let flareSlots = ctx.limit >= 3 ? 1 : 0
        let forkBudget = max(1, ctx.limit - flareSlots)
        let twoLayers = forkBudget >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: forkBudget, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let splitSpread = max(7.5 * unit, ctx.width * 2.8)
        func forkRibbon(_ seg: KaraokeGuideTrailSegment, side: Double) -> [CGPoint] {
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let diverge = max(0, (t - 0.35) / 0.65)
                let off = side * diverge * diverge * splitSpread
                return CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off)
            }
            return KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.7 * unit, ctx.width * 0.25), endHW: max(1.6 * unit, ctx.width * 0.78))
        }
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < forkBudget else { break }
            if let cyan = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [forkRibbon(seg, side: 1)],
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: min(3.2 * unit, ctx.width * 0.95)
            ) { out.append(cyan) }
            if twoLayers, out.count < forkBudget, let rose = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [forkRibbon(seg, side: -1)],
                color: ctx.accent("#FF64A8"), opacity: ctx.opacity * 0.92, blur: min(3.2 * unit, ctx.width * 0.95)
            ) { out.append(rose) }
        }
        if flareSlots > 0, out.count < ctx.limit {
            let share = 0.38
            let star = KaraokeGuideTrailShapes.starPoints(
                center: hop.point(at: share), outerR: max(5.5 * unit, ctx.width * 2.0),
                innerR: max(1.6 * unit, ctx.width * 0.55), points: 4
            )
            if let flare = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [star],
                color: "&HFFFFFF&", opacity: min(1, ctx.opacity), blur: 1.0 * unit
            ) { out.append(flare) }
        }
        return out
    }

    /// R46: Multicolor woven *kumihimo* braided cord twisting cleanly behind the guide.
    private func emitBraidedCord(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let strands: [(phase: Double, color: String)] = [
            (0, ctx.color),
            (2 * .pi / 3, ctx.accent("#3B84FF")),
            (4 * .pi / 3, ctx.accent("#F6C84C")),
        ]
        let activeStrands = Array(strands.prefix(ctx.limit))
        let segCount = trailSegmentCount(for: hop, layersPerSegment: activeStrands.count, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 5
        let amp = max(2.4 * unit, ctx.width * 0.95)
        let hw = max(0.85 * unit, ctx.width * 0.35)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            let s0 = seg.sampleStart, s1 = seg.s1
            for s in activeStrands {
                guard out.count < ctx.limit else { break }
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    let off = sin(t * 5.0 * .pi + s.phase) * amp
                    return CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off)
                }
                if let ev = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer,
                    contours: [Self.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))],
                    color: s.color, opacity: ctx.opacity * 0.94, blur: 0.25 * unit
                ) { out.append(ev) }
            }
        }
        return out
    }

    /// R47: Tiny flowers bloom brightly behind the guide, then gently wilt and fade.
    private func emitBloomAndWitherSteps(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let r = max(3.6 * unit, ctx.width * 1.35)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: 0.42)
            let rot = ctx.engine.sample(key: "witherRot", syllable: hop.hopIndex, particle: idx, low: 0, high: 1.2)
            let petals = KaraokeGuideTrailShapes.blossomContours(center: p, radius: r, petals: 5, angle: rot)
            let col = idx == 0 ? ctx.color : (idx.isMultiple(of: 2) ? ctx.color : ctx.accent("#FFD3E6"))
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: petals,
                color: col, opacity: ctx.opacity, blur: 0.3 * unit, peakScale: 1.12, rotationPad: r * 0.4,
                lifeTags: { lifeMs in
                    let bloomMs = min(100, max(20, lifeMs / 3))
                    return "\\fscx25\\fscy25\\t(0,\(bloomMs),\\fscx112\\fscy112)\\t(\(bloomMs),\(lifeMs),\\fscx62\\fscy62\\frz26)"
                }
            ) { out.append(ev) }
        }
        return out
    }

    /// R48: Lively azure wave crests sculpted like leaping water-fish behind the guide.
    private func emitFishShapedWaves(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let fishSlots = min(max(0, ctx.limit - 2), detail.isThin ? 1 : 3)
        let waveBudget = max(1, ctx.limit - fishSlots)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: waveBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < waveBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            let waveRibbon = KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(1.0 * unit, ctx.width * 0.42), endHW: max(1.8 * unit, ctx.width * 0.78))
            if let crest = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [waveRibbon],
                color: ctx.color, opacity: ctx.opacity * 0.78, blur: 1.0 * unit
            ) { out.append(crest) }
        }
        let fishLen = max(9.5 * unit, ctx.width * 3.4), fishH = max(4.6 * unit, ctx.width * 1.6)
        for idx in 0..<fishSlots {
            guard out.count < ctx.limit else { break }
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: fishSlots)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let fish = KaraokeGuideTrailShapes.fishWaveContour(center: p, length: fishLen, height: fishH, angle: atan2(t.dy, t.dx))
            let drift = hop.trailingDrift(back: 4.5 * unit, up: 3 * unit, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [fish], drift: drift,
                color: idx == 0 ? ctx.accent("#B8F2FF") : ctx.color, opacity: ctx.opacity * 0.94, blur: 0.5 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R49: Tiny fuzzy soot specks carrying pastel star-shaped candies behind the guide.
    private func emitSootCarryingStarCandy(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let pairSlots = min(max(1, ctx.limit / 2), detail.isThin ? 2 : 3)
        let sootR = max(3.2 * unit, ctx.width * 1.15)
        let candyColors = [ctx.color, ctx.accent("#FFE07A"), ctx.accent("#FF9FD2"), ctx.accent("#8AF2D8")]
        let u = hop.upVector
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<pairSlots {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: pairSlots)
            let p = hop.lowPathPoint(at: share, blend: 0.45)
            let drift = hop.trailingDrift(back: 4 * unit, up: 1.5 * unit, at: share)
            let candyCenter = CGPoint(x: p.x + u.dx * sootR * 1.45, y: p.y + u.dy * sootR * 1.45)
            let candy = KaraokeGuideTrailShapes.starPoints(center: candyCenter, outerR: sootR * 0.85, innerR: sootR * 0.42, points: 5, angle: Double(idx) * 0.5)
            let candyCol = idx == 0 ? ctx.color : candyColors[(hop.hopIndex + idx) % candyColors.count]
            if out.count < ctx.limit, let cEv = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [candy], drift: drift,
                color: candyCol, opacity: ctx.opacity, blur: 0.25 * unit
            ) { out.append(cEv) }
            if out.count < ctx.limit {
                let fuzzy = KaraokeGuideTrailShapes.starPoints(
                    center: p, outerR: sootR, innerR: sootR * 0.72, points: 9,
                    angle: ctx.engine.sample(key: "sootRot", syllable: hop.hopIndex, particle: idx, low: 0, high: 0.7)
                )
                if let sEv = trailingStampEvent(
                    share: share, hop: hop, layer: ctx.layer, contours: [fuzzy], drift: drift,
                    color: ctx.accent("#1A1A20"), opacity: ctx.opacity * 0.95, blur: 0.3 * unit
                ) { out.append(sEv) }
            }
        }
        return out
    }

    /// R50: Submerged twin train rails shimmering with shallow water ripples behind the guide.
    private func emitRailsOverWater(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let gap = max(2.8 * unit, ctx.width * 1.15), railHW = max(0.75 * unit, ctx.width * 0.28)
        let rippleRx = max(6.5 * unit, ctx.width * 2.5), rippleRy = max(2.2 * unit, ctx.width * 0.85)
        let ang = hop.isVertical ? (.pi / 2) : 0.0
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let rails: [[CGPoint]] = [-1.0, 1.0].map { side in
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.lowPathPoint(at: t, blend: 0.35), n = hop.normal(at: t)
                    return CGPoint(x: p.x + n.dx * side * gap, y: p.y + n.dy * side * gap)
                }
                return Self.ribbonContour(pts, halfWidths: Array(repeating: railHW, count: pts.count))
            }
            if let water = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: rails,
                color: ctx.color, opacity: ctx.opacity * 0.88, blur: 0.6 * unit
            ) { out.append(water) }
            if twoLayers, out.count < ctx.limit, (segs.count <= 2 || idx.isMultiple(of: 2)) {
                let midT = (seg.s0 + seg.s1) * 0.5
                let rings = KaraokeGuideTrailShapes.ringContours(
                    center: hop.lowPathPoint(at: midT, blend: 0.35), rx: rippleRx, ry: rippleRy,
                    thickness: max(0.8 * unit, ctx.width * 0.28), angle: ang
                )
                if let rEv = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: rings,
                    color: ctx.accent("#BFF7FF"), opacity: ctx.opacity * 0.76, blur: 0.8 * unit
                ) { out.append(rEv) }
            }
        }
        return out
    }

    /// R51: Glowing twin railway tracks arching behind the guide into starry mist.
    private func emitRailsIntoTheStars(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let gap = max(2.8 * unit, ctx.width * 1.15), railHW = max(0.75 * unit, ctx.width * 0.30)
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            var trackContours: [[CGPoint]] = [-1.0, 1.0].map { side in
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    return CGPoint(x: p.x + n.dx * side * gap, y: p.y + n.dy * side * gap)
                }
                return Self.ribbonContour(pts, halfWidths: Array(repeating: railHW, count: pts.count))
            }
            let midT = (seg.s0 + seg.s1) * 0.5
            let p = hop.point(at: midT), tan = hop.tangent(at: midT)
            // 20n: keep cross-tie winding identical to rails so intersections never punch a hole.
            trackContours.append(Self.rotatedBox(center: p, halfW: max(0.7 * unit, railHW * 0.9), halfH: gap + railHW, angle: atan2(tan.dy, tan.dx)).reversed())
            if let tracks = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: trackContours,
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: min(2.0 * unit, ctx.width * 0.6)
            ) { out.append(tracks) }
            if twoLayers, out.count < ctx.limit, (segs.count <= 3 || idx.isMultiple(of: 2)) {
                let n = hop.normal(at: midT)
                let side: Double = idx.isMultiple(of: 2) ? 1 : -1
                let star = KaraokeGuideTrailShapes.starPoints(
                    center: CGPoint(x: p.x + n.dx * side * gap * 2.0, y: p.y + n.dy * side * gap * 2.0),
                    outerR: max(2.8 * unit, ctx.width * 1.1), innerR: max(0.9 * unit, ctx.width * 0.35), points: 4
                )
                if let mist = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [star],
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.90, blur: 0.7 * unit
                ) { out.append(mist) }
            }
        }
        return out
    }

    /// R52: Glowing crimson light-trails streaking smoothly behind the guide through curves.
    private func emitRedTaillightStreaks(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let sep = max(2.8 * unit, ctx.width * 1.1)
        func twinRibbons(_ seg: KaraokeGuideTrailSegment, hwScale: Double) -> [[CGPoint]] {
            let s0 = seg.sampleStart, s1 = seg.s1
            return [-1.0, 1.0].map { side in
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    return CGPoint(x: p.x + n.dx * side * sep, y: p.y + n.dy * side * sep)
                }
                return KaraokeGuideTrailShapes.taperedRibbon(
                    pts,
                    startHW: max(0.55 * unit, ctx.width * 0.20 * hwScale),
                    endHW: max(1.1 * unit, ctx.width * 0.62 * hwScale)
                )
            }
        }
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            if let glow = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: twinRibbons(seg, hwScale: 1.45),
                color: ctx.color, opacity: ctx.opacity * 0.88, blur: min(4.2 * unit, ctx.width * 1.3)
            ) { out.append(glow) }
            if twoLayers, out.count < ctx.limit, let core = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: twinRibbons(seg, hwScale: 0.55),
                color: ctx.accent("#FFD6DC"), opacity: min(1, ctx.opacity), blur: 0.6 * unit
            ) { out.append(core) }
        }
        return out
    }

    /// R54: Golden-emerald winding causeway above wispy clouds unfurling behind the guide.
    private func emitWindingSerpentRoad(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let wave = max(3.6 * unit, ctx.width * 1.45)
        let u = hop.upVector
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let d = sin(t * 2.5 * .pi + Double(hop.hopIndex)) * wave * sin(.pi * t)
                return CGPoint(x: p.x + n.dx * d, y: p.y + n.dy * d)
            }
            let road = Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.8 * unit, ctx.width * 0.72), count: pts.count))
            if let causeway = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [road],
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.4 * unit
            ) { out.append(causeway) }
            if twoLayers, out.count < ctx.limit, (segs.count <= 2 || idx.isMultiple(of: 2)) {
                let p = hop.point(at: (seg.s0 + seg.s1) * 0.5)
                let cloud = KaraokeGuideTrailShapes.ellipsePoints(
                    center: CGPoint(x: p.x - u.dx * 6 * unit, y: p.y - u.dy * 6 * unit),
                    rx: max(5.5 * unit, ctx.width * 2.1), ry: max(2.2 * unit, ctx.width * 0.85),
                    angle: hop.isVertical ? (.pi / 2) : 0, sides: 10
                )
                if let mist = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [cloud],
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.68, blur: min(3.2 * unit, ctx.width * 1.0)
                ) { out.append(mist) }
            }
        }
        return out
    }

    /// R55: Elastic snapping band stretching behind the guide and rebounding cleanly.
    private func emitRubberArmStretch(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 3
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            let band = KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(1.2 * unit, ctx.width * 0.52), endHW: max(1.8 * unit, ctx.width * 0.78))
            let mid = hop.point(at: (seg.s0 + seg.s1) * 0.5)
            // 20n: keep knob contour winding identical to the band so it never punches a hole.
            let cap = Array(Self.discPoints(center: mid, radius: max(2.8 * unit, ctx.width * 1.1), sides: 10).reversed())
            let snap = "\\fscx106\\fscy94\\t(0,90,\\fscx92\\fscy106)\\t(90,180,\\fscx100\\fscy100)"
            if let ev = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [band, cap],
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.3 * unit, peakScale: 1.08, extraTags: snap
            ) { out.append(ev) }
        }
        return out
    }

    /// R56: Cohesive ribbon of swirling golden sand grains flowing strictly behind the guide.
    private func emitSandStream(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let swirl = max(3.0 * unit, ctx.width * 1.25)
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let d = sin(t * 3.0 * .pi + Double(hop.hopIndex)) * swirl * sin(.pi * t)
                return CGPoint(x: p.x + n.dx * d, y: p.y + n.dy * d)
            }
            let hws = (0...subSteps).map { i -> Double in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                return max(1.2 * unit, ctx.width * (0.55 + 0.75 * sin(.pi * t)))
            }
            if let stream = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
                color: ctx.color, opacity: ctx.opacity * 0.88, blur: min(2.0 * unit, ctx.width * 0.65)
            ) { out.append(stream) }
            if twoLayers, out.count < ctx.limit {
                let midT = (seg.s0 + seg.s1) * 0.5
                let grains: [[CGPoint]] = [0.30, 0.72].enumerated().map { gIdx, frac in
                    let t = seg.s0 + (seg.s1 - seg.s0) * frac
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    let pIdx = idx * 2 + gIdx
                    let off = ctx.engine.sample(key: "sandGrainOff", syllable: hop.hopIndex, particle: pIdx, low: -swirl * 1.5, high: swirl * 1.5)
                    let r = max(1.0 * unit, ctx.width * ctx.engine.sample(key: "sandGrainR", syllable: hop.hopIndex, particle: pIdx, low: 0.25, high: 0.55))
                    return Self.discPoints(center: CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off), radius: r, sides: 6)
                }
                let drift = hop.trailingDrift(back: 4.5 * unit, up: 2 * unit, at: midT)
                if let gEv = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: grains, drift: drift,
                    color: ctx.accent("#FFF0BE"), opacity: ctx.opacity * 0.90, blur: 0.2 * unit
                ) { out.append(gEv) }
            }
        }
        return out
    }

    /// R57: Taut twin steel cables paired with white pressurized gas puffs behind the guide.
    private func emitWireAndGasJets(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let puffs = min(max(0, ctx.limit - 2), detail.isThin ? 1 : 3)
        let wireBudget = max(1, ctx.limit - puffs)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: wireBudget, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let sep = max(2.2 * unit, ctx.width * 0.85), hw = max(0.65 * unit, ctx.width * 0.22)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < wireBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let midT = (s0 + s1) * 0.5
            let n0 = hop.normal(at: midT)
            let p0 = hop.point(at: s0), pm = hop.point(at: midT), p1 = hop.point(at: s1)
            let cables: [[CGPoint]] = [-1.0, 1.0].map { side in
                let offX = n0.dx * side * sep, offY = n0.dy * side * sep
                return Self.ribbonContour([
                    CGPoint(x: p0.x + offX, y: p0.y + offY),
                    CGPoint(x: pm.x + offX, y: pm.y + offY),
                    CGPoint(x: p1.x + offX, y: p1.y + offY),
                ], halfWidths: [hw, hw, hw])
            }
            if let wire = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: cables,
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.2 * unit
            ) { out.append(wire) }
        }
        for idx in 0..<puffs {
            guard out.count < ctx.limit else { break }
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: puffs)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let r = max(3.5 * unit, ctx.width * 1.35)
            let jet = [
                Self.discPoints(center: p, radius: r, sides: 8),
                Self.discPoints(center: CGPoint(x: p.x - t.dx * r * 1.1, y: p.y - t.dy * r * 1.1), radius: r * 0.72, sides: 8),
            ]
            let drift = hop.trailingDrift(back: 10 * unit, up: 0, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: jet, drift: drift,
                color: "&HFFFFFF&", opacity: ctx.opacity * 0.82, blur: min(3.8 * unit, ctx.width * 1.2)
            ) { out.append(ev) }
        }
        return out
    }

    /// R58: Glossy stretchy magenta-pink elastic strand trailing behind the guide.
    private func emitPinkGumLine(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.lowPathPoint(at: s0 + (s1 - s0) * Double(i) / Double(subSteps), blend: 0.65) }
            let hws = (0...subSteps).map { i -> Double in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                return max(0.85 * unit, ctx.width * (0.95 - 0.58 * sin(.pi * t)))
            }
            if let gum = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
                color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0.55 * unit
            ) { out.append(gum) }
            if twoLayers, out.count < ctx.limit {
                let gloss = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.55 * unit, ctx.width * 0.16), count: pts.count))
                if let hi = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [gloss],
                    color: ctx.accent("#FFE6F5"), opacity: ctx.opacity * 0.82, blur: 0.25 * unit
                ) { out.append(hi) }
            }
        }
        return out
    }

    /// R59: Sharp electric-gold jagged lightning zigzags crackling behind the guide.
    private func emitZigzagThunderStep(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let segsCount = detail.isThin ? 6 : 9
        let jag = max(6.0 * unit, ctx.width * 2.4)
        let fullPts = (0...segsCount).map { i -> CGPoint in
            let t = Double(i) / Double(segsCount)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let sign: Double = i.isMultiple(of: 2) ? 1 : -1
            let off = (i == 0 || i == segsCount) ? 0 : sign * ctx.engine.sample(key: "thunderJag", syllable: hop.hopIndex, particle: i, low: jag * 0.55, high: jag)
            return CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off)
        }
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let pts = KaraokeGuideTrailShapes.slicePolyline(fullPts, from: seg.sampleStart, to: seg.s1)
            guard pts.count >= 2 else { continue }
            if let bolt = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer,
                contours: [Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.4 * unit, ctx.width * 0.62), count: pts.count))],
                color: ctx.color, opacity: ctx.opacity, blur: min(2.8 * unit, ctx.width * 0.9)
            ) { out.append(bolt) }
            if twoLayers, out.count < ctx.limit, let core = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer,
                contours: [Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.7 * unit, ctx.width * 0.26), count: pts.count))],
                color: "&HFFFFFF&", opacity: min(1, ctx.opacity), blur: 0.35 * unit
            ) { out.append(core) }
        }
        return out
    }

    /// R60: Jagged glacial ice spires erupting upward along the wake.
    private func emitIceWallSurge(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: 0.38)
            let h = max(10 * unit, ctx.width * ctx.engine.sample(key: "iceSpireH", syllable: hop.hopIndex, particle: idx, low: 3.0, high: 4.6))
            let w = max(2.6 * unit, ctx.width * 1.05)
            let lean = ctx.engine.sample(key: "iceLean", syllable: hop.hopIndex, particle: idx, low: -w * 0.7, high: w * 0.7)
            let spire = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (-w, 0), (w, 0), (w * 0.55 + lean * 0.4, h * 0.58), (lean, h), (-w * 0.55 + lean * 0.4, h * 0.52),
            ], hop: hop)
            let erupt = "\(hop.stretch(along: 100, up: 20))\\t(0,100,\(hop.stretch(along: 100, up: 100)))"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [spire],
                color: ctx.color, opacity: ctx.opacity * 0.90, blur: 0.6 * unit, extraTags: erupt
            ) { out.append(ev) }
        }
        return out
    }

    /// R61: Billowing jet-black smoke wisps edged with faint violet shimmer behind the guide.
    private func emitShadowRiderSmoke(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let pairs = min(max(1, ctx.limit / 2), detail.isThin ? 2 : 3)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<pairs {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: pairs)
            let p = hop.point(at: share)
            let r = max(4.2 * unit, ctx.width * ctx.engine.sample(key: "shadowSmR", syllable: hop.hopIndex, particle: idx, low: 1.3, high: 2.0))
            let cloud = [
                Self.discPoints(center: p, radius: r, sides: 8),
                Self.discPoints(center: CGPoint(x: p.x + r * 0.65, y: p.y - r * 0.3), radius: r * 0.75, sides: 8),
            ]
            let drift = hop.trailingDrift(back: 6 * unit, up: 7 * unit, at: share)
            if out.count < ctx.limit, let aura = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: cloud, drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.70, blur: min(4.8 * unit, ctx.width * 1.45)
            ) { out.append(aura) }
            if out.count < ctx.limit {
                let inner = [Self.discPoints(center: p, radius: r * 0.72, sides: 8)]
                if let ink = trailingStampEvent(
                    share: share, hop: hop, layer: ctx.layer, contours: inner, drift: drift,
                    color: ctx.accent("#14121D"), opacity: ctx.opacity * 0.94, blur: min(2.4 * unit, ctx.width * 0.7)
                ) { out.append(ink) }
            }
        }
        return out
    }

    /// R62: Ornate curling indigo-violet smoke tendrils with delicate loops trailing behind the guide.
    private func emitPipeSmokeRibbon(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let amp = max(4.5 * unit, ctx.width * 1.8)
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let curl = sin(t * 3.0 * .pi) * amp * sin(.pi * t)
                return CGPoint(x: p.x + n.dx * curl, y: p.y + n.dy * curl)
            }
            var contours: [[CGPoint]] = [KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.75 * unit, ctx.width * 0.28), endHW: max(1.4 * unit, ctx.width * 0.65))]
            let midT = (seg.s0 + seg.s1) * 0.5
            if idx.isMultiple(of: 2) {
                let p = hop.point(at: midT), n = hop.normal(at: midT)
                let side: Double = (idx / 2).isMultiple(of: 2) ? 1 : -1
                let c = CGPoint(x: p.x + n.dx * side * amp * 1.15, y: p.y + n.dy * side * amp * 1.15)
                contours += KaraokeGuideTrailShapes.ringContours(center: c, rx: max(3.2 * unit, ctx.width * 1.15), ry: max(2.6 * unit, ctx.width * 0.95), thickness: max(0.9 * unit, ctx.width * 0.34))
            }
            let drift = hop.trailingDrift(back: 3 * unit, up: 6 * unit, at: midT)
            if let ev = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: contours, drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.82, blur: min(2.6 * unit, ctx.width * 0.8)
            ) { out.append(ev) }
        }
        return out
    }

    /// R63: Serene pale-emerald luminescent stream pulsing with rising motes behind the guide.
    private func emitRiverOfLivingLight(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            let hws = (0...subSteps).map { i -> Double in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                return max(2.2 * unit, ctx.width * (0.95 + 0.85 * sin(.pi * t)))
            }
            if let river = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
                color: ctx.color, opacity: ctx.opacity * 0.70, blur: min(4.2 * unit, ctx.width * 1.3)
            ) { out.append(river) }
            if twoLayers, out.count < ctx.limit {
                let midT = (seg.s0 + seg.s1) * 0.5
                let p = hop.point(at: midT), n = hop.normal(at: midT)
                let side: Double = idx.isMultiple(of: 2) ? 1 : -1
                let mote = Self.discPoints(
                    center: CGPoint(x: p.x + n.dx * side * ctx.width, y: p.y + n.dy * side * ctx.width),
                    radius: max(1.4 * unit, ctx.width * 0.48), sides: 8
                )
                let drift = hop.trailingDrift(back: 0, up: 8 * unit, at: midT)
                if let ev = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [mote], drift: drift,
                    color: ctx.accent("#E8FFF5"), opacity: ctx.opacity * 0.94, blur: 1.0 * unit
                ) { out.append(ev) }
            }
        }
        return out
    }

    /// R64: Fluttering warm gold `\p1` butterflies scattering behind the guide.
    private func emitGoldenButterflies(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let wingSpan = max(5.6 * unit, ctx.width * 2.0)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share)
            let ang = ctx.engine.sample(key: "bfAng", syllable: hop.hopIndex, particle: idx, low: -0.5, high: 0.5)
            let butterfly = KaraokeGuideTrailShapes.butterflyContours(center: p, span: wingSpan, angle: ang)
            let back = ctx.engine.sample(key: "bfAl", syllable: hop.hopIndex, particle: idx, low: 2 * unit, high: 7 * unit)
            let up = ctx.engine.sample(key: "bfUp", syllable: hop.hopIndex, particle: idx, low: 6 * unit, high: 14 * unit)
            let drift = hop.trailingDrift(back: back, up: up, at: share)
            let flap = "\\t(0,110,\\fscx42)\\t(110,220,\\fscx100)"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: butterfly, drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.95, blur: 0.5 * unit, extraTags: flap
            ) { out.append(ev) }
        }
        return out
    }

    /// R65: Whimsical procession of tiny colorful carnival pennants trailing behind the guide.
    private func emitDreamParade(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 3
        let flagLen = max(5.2 * unit, ctx.width * 1.9)
        let u = hop.upVector
        let palette = [ctx.color, ctx.accent("#FF6699"), ctx.accent("#42D8FF"), ctx.accent("#FFE159")]
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < ctx.limit else { break }
            let midT = (seg.s0 + seg.s1) * 0.5
            let p = hop.point(at: midT), t = hop.tangent(at: midT)
            let half = max(2.2 * unit, ctx.width * 0.85)
            let p1 = CGPoint(x: p.x - t.dx * half, y: p.y - t.dy * half)
            let p2 = CGPoint(x: p.x + t.dx * half, y: p.y + t.dy * half)
            let tip = CGPoint(x: p.x - u.dx * flagLen, y: p.y - u.dy * flagLen)
            let col = idx == 0 ? ctx.color : palette[(hop.hopIndex + idx) % palette.count]
            if let ev = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [[p1, p2, tip]],
                color: col, opacity: ctx.opacity * 0.95, blur: 0
            ) { out.append(ev) }
            if twoLayers, out.count < ctx.limit {
                let s0 = seg.sampleStart, s1 = seg.s1
                let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
                let cord = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.6 * unit, ctx.width * 0.20), count: pts.count))
                if let ev = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [cord],
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.88, blur: 0.2 * unit
                ) { out.append(ev) }
            }
        }
        return out
    }

    /// R66: Delicate sky-blue petals blooming cleanly behind the guide.
    private func emitBlueFlowerPath(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let r = max(3.8 * unit, ctx.width * 1.4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: 0.48)
            let rot = ctx.engine.sample(key: "blueFlRot", syllable: hop.hopIndex, particle: idx, low: 0, high: 1.2)
            let blossom = KaraokeGuideTrailShapes.blossomContours(center: p, radius: r, petals: 5, angle: rot)
            let bloom = "\\fscx30\\fscy30\\t(0,120,\\fscx100\\fscy100)"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: blossom,
                color: ctx.color, opacity: ctx.opacity * 0.95, blur: 0.35 * unit, extraTags: bloom
            ) { out.append(ev) }
        }
        return out
    }

    /// R67: Rotating emerald drill-helix rings spiraling behind the guide.
    private func emitGreenSpiralBore(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let cone = 0.55 + 0.85 * share
            let rx = max(2.2 * unit, ctx.width * 0.85 * cone), ry = max(5.2 * unit, ctx.width * 2.1 * cone)
            let ring = KaraokeGuideTrailShapes.ringContours(center: p, rx: rx, ry: ry, thickness: max(1.1 * unit, ctx.width * 0.42), angle: atan2(t.dy, t.dx))
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: ring,
                color: ctx.color, opacity: ctx.opacity * 0.96, blur: min(2.0 * unit, ctx.width * 0.6), rotationPad: max(rx, ry),
                lifeTags: { lifeMs in
                    "\\frz0\\t(0,\(lifeMs),\\frz-360)"
                }
            ) { out.append(ev) }
        }
        return out
    }

    /// R68: Glowing crimson thread unraveling behind the guide with a crisp spark snip.
    private func emitUnravelingRedSeam(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let snipSlots = ctx.limit >= 2 ? 1 : 0
        let seamBudget = max(1, ctx.limit - snipSlots)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: seamBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let hw = max(0.85 * unit, ctx.width * 0.34)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < seamBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let mainPts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            var seamContours = [Self.ribbonContour(mainPts, halfWidths: Array(repeating: hw, count: mainPts.count))]
            if s1 > 0.48 {
                let f0 = max(0.48, s0)
                let frayPts = (0...subSteps).map { i -> CGPoint in
                    let t = f0 + (s1 - f0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    let peel = pow(max(0, (t - 0.48) * 2.0), 1.4) * max(7 * unit, ctx.width * 2.6)
                    return CGPoint(x: p.x + n.dx * peel, y: p.y + n.dy * peel)
                }
                seamContours.append(Self.ribbonContour(frayPts, halfWidths: Array(repeating: hw * 0.78, count: frayPts.count)))
            }
            if let seam = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: seamContours,
                color: ctx.color, opacity: ctx.opacity, blur: 0.6 * unit
            ) { out.append(seam) }
        }
        if snipSlots > 0, out.count < ctx.limit {
            let share = 0.50
            let snip = KaraokeGuideTrailShapes.starPoints(
                center: hop.point(at: share), outerR: max(4.6 * unit, ctx.width * 1.75),
                innerR: max(1.2 * unit, ctx.width * 0.42), points: 4
            )
            if let spark = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [snip],
                color: ctx.accent("#FFF2A8"), opacity: min(1, ctx.opacity), blur: 0.8 * unit
            ) { out.append(spark) }
        }
        return out
    }

    /// R69: Interlocking cobalt puzzle tiles snapping together behind the guide.
    private func emitPuzzlePiecePath(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let half = max(4.0 * unit, ctx.width * 1.45)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: 0.45), t = hop.tangent(at: share)
            let tile = KaraokeGuideTrailShapes.puzzleTileContour(center: p, half: half, angle: atan2(t.dy, t.dx), tabSign: idx.isMultiple(of: 2) ? 1 : -1)
            let snap = "\\fscx125\\fscy125\\t(0,90,\\fscx100\\fscy100)"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [tile],
                color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0, peakScale: 1.25, extraTags: snap
            ) { out.append(ev) }
        }
        return out
    }

    /// R70: Crisp twin silver ice-blade arcs etched behind the guide into shimmering frost.
    private func emitSkateTracings(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let sep = max(2.2 * unit, ctx.width * 0.85), hw = max(0.65 * unit, ctx.width * 0.24)
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let blades: [[CGPoint]] = [-1.0, 1.0].map { side in
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    let edge = sep * (0.7 + 0.5 * sin(.pi * t))
                    return CGPoint(x: p.x + n.dx * side * edge, y: p.y + n.dy * side * edge)
                }
                return Self.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))
            }
            if let etch = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: blades,
                color: ctx.color, opacity: ctx.opacity * 0.95, blur: 0.35 * unit
            ) { out.append(etch) }
            if twoLayers, out.count < ctx.limit, (segs.count <= 2 || idx.isMultiple(of: 2)) {
                let glint = KaraokeGuideTrailShapes.starPoints(
                    center: hop.point(at: (seg.s0 + seg.s1) * 0.5),
                    outerR: max(3.0 * unit, ctx.width * 1.1), innerR: max(0.8 * unit, ctx.width * 0.32), points: 4
                )
                if let frost = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [glint],
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.88, blur: 0.6 * unit
                ) { out.append(frost) }
            }
        }
        return out
    }

    /// R71: Luminous translucent rainbow thermal ribbons curling behind the guide.
    private func emitRainbowAirCurrent(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let palette = [
            ctx.customColor ?? ctx.accent("#FF6B9D"),
            ctx.accent("#FFB85C"),
            ctx.accent("#6EF2A5"),
            ctx.accent("#5CD6FF"),
            ctx.accent("#B58BFF"),
        ]
        let bandCount = min(ctx.limit, detail.isThin ? 3 : 5)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: bandCount, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let bandGap = max(2.2 * unit, ctx.width * 0.85)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            let s0 = seg.sampleStart, s1 = seg.s1
            for idx in 0..<bandCount {
                guard out.count < ctx.limit else { break }
                let offset = (Double(idx) - Double(bandCount - 1) / 2.0) * bandGap
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    let wave = sin(t * 2.0 * .pi + Double(idx) * 0.5) * 2.2 * unit
                    return CGPoint(x: p.x + n.dx * (offset + wave), y: p.y + n.dy * (offset + wave))
                }
                let ribbon = KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.75 * unit, ctx.width * 0.25), endHW: max(1.3 * unit, ctx.width * 0.55))
                if let ev = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [ribbon],
                    color: palette[idx % palette.count], opacity: ctx.opacity * 0.68, blur: min(3.4 * unit, ctx.width * 1.0)
                ) { out.append(ev) }
            }
        }
        return out
    }

    /// R72: Gentle V-shaped turquoise canal ripples fanning behind the guide.
    private func emitGondolaWake(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let fanMax = max(8.5 * unit, ctx.width * 3.1)
        let hw = max(0.95 * unit, ctx.width * 0.36)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let wakeContours: [[CGPoint]] = [-1.0, 1.0].map { side in
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.lowPathPoint(at: t, blend: 0.42), n = hop.normal(at: t)
                    let spread = (1.0 - t) * fanMax * side
                    return CGPoint(x: p.x + n.dx * spread, y: p.y + n.dy * spread)
                }
                return Self.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))
            }
            if let wake = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: wakeContours,
                color: ctx.color, opacity: ctx.opacity * 0.84, blur: 1.2 * unit
            ) { out.append(wake) }
            if twoLayers, out.count < ctx.limit {
                let cPts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
                let foam = KaraokeGuideTrailShapes.taperedRibbon(cPts, startHW: max(0.5 * unit, ctx.width * 0.16), endHW: max(0.9 * unit, ctx.width * 0.30))
                if let crest = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [foam],
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.70, blur: 0.7 * unit
                ) { out.append(crest) }
            }
        }
        return out
    }

    /// R73: Chunky twin armored track imprints rolling cleanly behind the guide along the baseline.
    private func emitTankTreads(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let cleats = min(ctx.limit, detail.isThin ? 4 : 6)
        let trackGap = max(3.6 * unit, ctx.width * 1.4)
        let cleatW = max(1.4 * unit, ctx.width * 0.52), cleatH = max(2.2 * unit, ctx.width * 0.82)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<cleats {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: cleats)
            let p = hop.lowPathPoint(at: share, blend: 0.30), tan = hop.tangent(at: share), n = hop.normal(at: share)
            let ang = atan2(tan.dy, tan.dx)
            let pair: [[CGPoint]] = [-1.0, 1.0].map { side in
                let c = CGPoint(x: p.x + n.dx * side * trackGap, y: p.y + n.dy * side * trackGap)
                return Self.rotatedBox(center: c, halfW: cleatW, halfH: cleatH, angle: ang)
            }
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: pair,
                color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0
            ) { out.append(ev) }
        }
        return out
    }

    /// R74: Buoyant crimson biconcave discs drifting behind through a soft rose flow.
    private func emitRedCellStream(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let discCount = min(max(1, ctx.limit - 2), detail.isThin ? 2 : 3)
        let plasmaBudget = max(0, ctx.limit - discCount)
        let r = max(3.6 * unit, ctx.width * 1.35)
        var out: [KaraokeAnimatedEvent] = []
        // Emit crimson discs first so custom trackColorHex is always present even when limit == 1.
        for idx in 0..<discCount {
            guard out.count < ctx.limit else { break }
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: discCount)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let ang = atan2(t.dy, t.dx)
            let disc = KaraokeGuideTrailShapes.ellipsePoints(center: p, rx: r, ry: r * 0.72, angle: ang, sides: 10)
            let drift = hop.trailingDrift(back: 4.5 * unit, up: 1.5 * unit, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [disc], drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.4 * unit
            ) { out.append(ev) }
        }
        if plasmaBudget > 0 {
            let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: plasmaBudget, preferred: 5)
            let segs = hop.trailSegments(maxCount: segCount, unit: unit)
            let subSteps = 3
            for seg in segs {
                guard out.count < ctx.limit else { break }
                let s0 = seg.sampleStart, s1 = seg.s1
                let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
                let plasma = Self.ribbonContour(pts, halfWidths: Array(repeating: max(2.2 * unit, ctx.width * 0.95), count: pts.count))
                if let ev = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [plasma],
                    color: ctx.accent("#FFA6BA"), opacity: ctx.opacity * 0.46, blur: min(3.5 * unit, ctx.width * 1.1)
                ) { out.append(ev) }
            }
        }
        return out
    }

    /// R75: Slender antique silhouettes forming a neat rhythmic row behind the guide.
    private func emitMusketRow(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let len = max(11 * unit, ctx.width * 3.8), thick = max(1.0 * unit, ctx.width * 0.36)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share)
            let silhouette = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (-thick * 1.8, -len * 0.45), (thick * 0.9, -len * 0.45), (thick * 0.55, len * 0.55),
                (-thick * 0.55, len * 0.55), (-thick * 0.65, -len * 0.12), (-thick * 1.8, -len * 0.25),
            ], hop: hop)
            let glint = KaraokeGuideTrailShapes.starPoints(
                center: hop.translated(p, along: 0, up: len * 0.58),
                outerR: max(2.4 * unit, ctx.width * 0.85), innerR: max(0.7 * unit, ctx.width * 0.28), points: 4
            )
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [silhouette, glint],
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.25 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R76: Silhouette power poles connected by gently swaying overhead wires behind the guide.
    private func emitUtilityPoles(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: ctx.limit, preferred: 4)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let poleH = max(14 * unit, ctx.width * 4.8), mastW = max(1.0 * unit, ctx.width * 0.35), armW = max(4.2 * unit, ctx.width * 1.55)
        let u = hop.upVector
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let wirePts = (0...4).map { i -> CGPoint in
                let f = Double(i) / 4.0
                let t = s0 + (s1 - s0) * f
                let p = hop.lowPathPoint(at: t, blend: 0.32)
                let h = poleH * 0.88 - sin(.pi * f) * 3.2 * unit
                return CGPoint(x: p.x + u.dx * h, y: p.y + u.dy * h)
            }
            var contours: [[CGPoint]] = [Self.ribbonContour(wirePts, halfWidths: Array(repeating: max(0.55 * unit, ctx.width * 0.18), count: wirePts.count))]
            if segs.count <= 3 || idx.isMultiple(of: 2) || idx == segs.count - 1 {
                let base = hop.lowPathPoint(at: (seg.s0 + seg.s1) * 0.5, blend: 0.32)
                let mast = KaraokeGuideTrailShapes.alongUpPolygon(center: base, points: [(-mastW, 0), (mastW, 0), (mastW * 0.75, poleH), (-mastW * 0.75, poleH)], hop: hop)
                let arm1 = KaraokeGuideTrailShapes.alongUpPolygon(center: base, points: [(-armW, poleH * 0.84), (armW, poleH * 0.84), (armW, poleH * 0.92), (-armW, poleH * 0.92)], hop: hop)
                let arm2 = KaraokeGuideTrailShapes.alongUpPolygon(center: base, points: [(-armW * 0.75, poleH * 0.68), (armW * 0.75, poleH * 0.68), (armW * 0.75, poleH * 0.75), (-armW * 0.75, poleH * 0.75)], hop: hop)
                contours += [mast, arm1, arm2]
            }
            if let ev = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: contours,
                color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0
            ) { out.append(ev) }
        }
        return out
    }

    /// R77: Tiny crisp white folded paper birds fluttering behind the guide in formation.
    private func emitPaperBirdSwarm(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let wingSpan = max(5.8 * unit, ctx.width * 2.1)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share), t = hop.tangent(at: share), n = hop.normal(at: share)
            let spread = ctx.engine.sample(key: "birdSpread", syllable: hop.hopIndex, particle: idx, low: -5 * unit, high: 5 * unit)
            let center = CGPoint(x: p.x + n.dx * spread, y: p.y + n.dy * spread)
            let bird = KaraokeGuideTrailShapes.paperBirdContours(center: center, span: wingSpan, angle: atan2(t.dy, t.dx))
            let drift = hop.trailingDrift(back: 7 * unit, up: 7 * unit + Double(idx) * 1.5 * unit, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: bird, drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.95, blur: 0.2 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R78: Concentric carved stadium rings trailing sparks behind the guide.
    private func emitSpinningTopGroove(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 4)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let ang = hop.isVertical ? (.pi / 2) : 0.0
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let midT = (seg.s0 + seg.s1) * 0.5
            let base = hop.lowPathPoint(at: midT, blend: 0.35)
            let outer = KaraokeGuideTrailShapes.ringContours(center: base, rx: max(6.5 * unit, ctx.width * 2.4), ry: max(2.6 * unit, ctx.width * 0.95), thickness: max(0.9 * unit, ctx.width * 0.34), angle: ang)
            let inner = KaraokeGuideTrailShapes.ringContours(center: base, rx: max(3.8 * unit, ctx.width * 1.4), ry: max(1.5 * unit, ctx.width * 0.55), thickness: max(0.8 * unit, ctx.width * 0.28), angle: ang)
            if let rings = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: outer + inner,
                color: ctx.color, opacity: ctx.opacity * 0.90, blur: 0.5 * unit
            ) { out.append(rings) }
            if twoLayers, out.count < ctx.limit {
                let p = hop.point(at: midT), tan = hop.tangent(at: midT)
                let spark = Self.rotatedBox(center: p, halfW: max(3.2 * unit, ctx.width * 1.25), halfH: max(0.75 * unit, ctx.width * 0.28), angle: atan2(tan.dy, tan.dx))
                let drift = hop.trailingDrift(back: 7 * unit, up: 4 * unit, at: midT)
                if let sEv = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [spark], drift: drift,
                    color: ctx.accent("#FFA93A"), opacity: min(1, ctx.opacity), blur: 0.8 * unit
                ) { out.append(sEv) }
            }
        }
        return out
    }

    /// R79: Bold flat geometric pink-and-teal triangular flame shards trailing behind the guide.
    private func emitTriangleEmbers(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share)
            let r = max(3.8 * unit, ctx.width * ctx.engine.sample(key: "triR", syllable: hop.hopIndex, particle: idx, low: 1.15, high: 1.95))
            let ang = ctx.engine.sample(key: "triAng", syllable: hop.hopIndex, particle: idx, low: -2.0, high: 2.0)
            let shard = KaraokeGuideTrailShapes.trianglePoints(center: p, radius: r, angle: ang)
            let col = idx == 0 ? ctx.color : (idx.isMultiple(of: 2) ? ctx.color : ctx.accent("#2CE6D2"))
            let drift = hop.trailingDrift(back: 3 * unit, up: 10 * unit, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [shard], drift: drift,
                color: col, opacity: ctx.opacity * 0.95, blur: 0
            ) { out.append(ev) }
        }
        return out
    }

    /// R80: Faint ruled-paper stripes with crisp `\p1` handwritten ink-stroke marks behind the guide (100% font-portability safe).
    private func emitNotebookScrawl(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let ruleGap = max(4.2 * unit, ctx.width * 1.55)
        let u = hop.upVector
        var out: [KaraokeAnimatedEvent] = []
        // Crisp \p1 ink scrawl marks first so custom trackColorHex is always present even when limit == 1.
        let scrawlCount = min(max(1, ctx.limit - 2), detail.isThin ? 2 : 3)
        let ruleBudget = max(0, ctx.limit - scrawlCount)
        let sz = max(6.4 * unit, ctx.width * 2.3)
        let baseAngle = hop.isVertical ? (.pi / 2) : 0.0
        for idx in 0..<scrawlCount {
            guard out.count < ctx.limit else { break }
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: scrawlCount)
            let p = hop.point(at: share)
            let variant = ctx.engine.variantIndex(key: "scrawlVar", count: 5, syllable: hop.hopIndex, particle: idx)
            let strokes = KaraokeGuideTrailShapes.vectorScrawlContours(variant: variant, center: p, size: sz, angle: baseAngle)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: strokes,
                color: ctx.color, opacity: ctx.opacity * 0.95, blur: 0
            ) { out.append(ev) }
        }
        if ruleBudget > 0 {
            let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: ruleBudget, preferred: 5)
            let segs = hop.trailSegments(maxCount: segCount, unit: unit)
            let subSteps = 3
            for seg in segs {
                guard out.count < ctx.limit else { break }
                let s0 = seg.sampleStart, s1 = seg.s1
                let rules: [[CGPoint]] = [-1.0, 0.0, 1.0].map { row in
                    let pts = (0...subSteps).map { i -> CGPoint in
                        let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                        let p = hop.lowPathPoint(at: t, blend: 0.45)
                        return CGPoint(x: p.x + u.dx * row * ruleGap, y: p.y + u.dy * row * ruleGap)
                    }
                    return Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.55 * unit, ctx.width * 0.18), count: pts.count))
                }
                if let lines = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: rules,
                    color: ctx.accent("#7DB8F0"), opacity: ctx.opacity * 0.50, blur: 0
                ) { out.append(lines) }
            }
        }
        return out
    }
}
