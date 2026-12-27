import CoreGraphics
import Foundation

// MARK: - 20g / 21h 44 General Bounce Guide Trails (R1–R44)

extension KaraokeLineAnimator {
    /// Dispatches all 44 general bounce guide trails (Motion, Nature, Japanese, Magic & Gothic, Mecha & Cyber, Games & Cute).
    func emitGeneralGuideTrail(_ kind: KaraokeGuideTrackKind, ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        switch kind {
        // Motion (R1–R8)
        case .afterimages: return emitGuideCloneAfterimages(ctx: ctx, neonRainbow: false)
        case .machRings: return emitMachRings(ctx)
        case .doubleHelix: return emitDoubleHelix(ctx)
        case .contrail: return emitContrail(ctx)
        case .tireMarks: return emitTireMarks(ctx)
        case .lightWall: return emitLightWall(ctx)
        case .brokenTracerDashes: return emitBrokenTracerDashes(ctx)
        case .smearFrame: return emitSmearFrame(ctx)
        // Nature (R9–R17)
        case .iceSlide: return emitIceSlide(ctx)
        case .growingVineWithFlowers: return emitGrowingVineWithFlowers(ctx)
        case .lavaCrack: return emitLavaCrack(ctx)
        case .sandPlume: return emitSandPlume(ctx)
        case .riverOfStars: return emitRiverOfStars(ctx)
        case .burningFuse: return emitBurningFuse(ctx)
        case .snowPrints: return emitSnowPrints(ctx)
        case .tallGrassParting: return emitTallGrassParting(ctx)
        case .mossAndMushrooms: return emitMossAndMushrooms(ctx)
        // Japanese (R18–R25)
        case .redThread: return emitRedThread(ctx)
        case .prayerBeads: return emitPrayerBeads(ctx)
        case .sacredRopePaperStreamers: return emitSacredRopePaperStreamers(ctx)
        case .lanternString: return emitLanternString(ctx)
        case .floatingRiverLanterns: return emitFloatingRiverLanterns(ctx)
        case .carpStreamers: return emitCarpStreamers(ctx)
        case .fallingKana: return emitFallingKana(ctx)
        case .woodenSandalPrints: return emitWoodenSandalPrints(ctx)
        // Magic & Gothic (R26–R30)
        case .runeSteppingPlates: return emitRuneSteppingPlates(ctx)
        case .gymnastRibbon: return emitGymnastRibbon(ctx)
        case .clockTicks: return emitClockTicks(ctx)
        case .spiderSilk: return emitSpiderSilk(ctx)
        case .drippingShadow: return emitDrippingShadow(ctx)
        // Mecha & Cyber (R31–R36)
        case .circuitTrace: return emitCircuitTrace(ctx)
        case .thrusterDiamonds: return emitThrusterDiamonds(ctx)
        case .hexPlates: return emitHexPlates(ctx)
        case .binaryStream: return emitBinaryStream(ctx)
        case .chainLinks: return emitChainLinks(ctx)
        case .hazardTape: return emitHazardTape(ctx)
        // Games & Cute (R37–R44)
        case .popUpPlatforms: return emitPopUpPlatforms(ctx)
        case .coinLine: return emitCoinLine(ctx)
        case .treasureMapDashes: return emitTreasureMapDashes(ctx)
        case .fallingDominoes: return emitFallingDominoes(ctx)
        case .yarn: return emitYarn(ctx)
        case .runningStitch: return emitRunningStitch(ctx)
        case .crayonScribble: return emitCrayonScribble(ctx)
        case .fairyLights: return emitFairyLights(ctx)
        default: return []
        }
    }

    // MARK: Motion (R1–R8)

    /// R2: Angled supersonic pressure rings expanding behind the guide.
    private func emitMachRings(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let rx = max(2.2 * unit, ctx.width * 0.9), ry = max(5.5 * unit, ctx.width * 2.4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let contours = KaraokeGuideTrailShapes.ringContours(
                center: p, rx: rx, ry: ry, thickness: max(1.2 * unit, ctx.width * 0.55), angle: atan2(t.dy, t.dx)
            )
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: contours,
                color: idx == 0 ? ctx.color : (idx.isMultiple(of: 2) ? ctx.color : "&HFFFFFF&"),
                opacity: ctx.opacity * (0.94 - Double(idx) * 0.08),
                blur: min(2.0 * unit, ctx.width * 0.5), peakScale: 1.55,
                lifeTags: { lifeMs in
                    "\\fscx72\\fscy72\\t(0,\(lifeMs),\\fscx155\\fscy155)"
                }
            ) { out.append(ev) }
        }
        return out
    }

    /// R3: Two intertwining glowing sine strands twisting strictly behind the guide.
    private func emitDoubleHelix(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let layers = min(ctx.limit, 3)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: layers, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 5
        let amp = max(4.2 * unit, ctx.width * 1.9)
        let hw = max(0.85 * unit, ctx.width * 0.36)
        func strand(_ seg: KaraokeGuideTrailSegment, phase: Double) -> [CGPoint] {
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let d = sin(t * 4.0 * .pi + phase) * amp * sin(.pi * t)
                return CGPoint(x: p.x + n.dx * d, y: p.y + n.dy * d)
            }
            return Self.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))
        }
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            if let a = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [strand(seg, phase: 0)],
                color: ctx.color, opacity: ctx.opacity, blur: min(2.4 * unit, ctx.width * 0.6)
            ) { out.append(a) }
            if layers >= 2, out.count < ctx.limit, let b = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [strand(seg, phase: .pi)],
                color: ctx.accent("#7CE8FF"), opacity: ctx.opacity * 0.90, blur: min(2.4 * unit, ctx.width * 0.6)
            ) { out.append(b) }
            if layers >= 3, out.count < ctx.limit {
                let midT = (seg.s0 + seg.s1) * 0.5
                let p = hop.point(at: midT), n = hop.normal(at: midT)
                let d = amp * sin(.pi * midT) * 0.85
                let rung = KaraokeGuideTrailShapes.segmentRibbon(
                    from: CGPoint(x: p.x - n.dx * d, y: p.y - n.dy * d),
                    to: CGPoint(x: p.x + n.dx * d, y: p.y + n.dy * d), halfWidth: max(0.65 * unit, hw * 0.6)
                )
                if let r = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [rung],
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.70, blur: 0.6 * unit
                ) { out.append(r) }
            }
        }
        return out
    }

    /// R4: Twin wispy high-altitude vapor ribbons thinning and fading behind.
    private func emitContrail(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let sep = max(3.6 * unit, ctx.width * 1.45)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let ribbons: [[CGPoint]] = [-1.0, 1.0].map { side in
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    let spread = sep * (0.65 + 0.55 * (1 - t))
                    return CGPoint(x: p.x + n.dx * side * spread, y: p.y + n.dy * side * spread)
                }
                let hws = (0...subSteps).map { i -> Double in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    return max(0.75 * unit, ctx.width * (0.28 + 0.52 * sin(.pi * t)))
                }
                return Self.ribbonContour(pts, halfWidths: hws)
            }
            if let misty = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: ribbons, color: ctx.color,
                opacity: ctx.opacity * 0.78, blur: min(5.0 * unit, ctx.width * 1.5)
            ) { out.append(misty) }
            if twoLayers, out.count < ctx.limit {
                let thin: [[CGPoint]] = [-1.0, 1.0].map { side in
                    let pts = (0...subSteps).map { i -> CGPoint in
                        let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                        let p = hop.point(at: t), n = hop.normal(at: t)
                        let spread = sep * (0.65 + 0.55 * (1 - t))
                        return CGPoint(x: p.x + n.dx * side * spread, y: p.y + n.dy * side * spread)
                    }
                    return KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.55 * unit, ctx.width * 0.14), endHW: max(0.8 * unit, ctx.width * 0.24))
                }
                if let core = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: thin,
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.62, blur: 1.4 * unit
                ) { out.append(core) }
            }
        }
        return out
    }

    /// R5: Paired dark rubber tread skid marks stamped along the grounded baseline.
    private func emitTireMarks(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let trackHalf = max(3.0 * unit, ctx.width * 1.2)
        let treadHW = max(1.0 * unit, ctx.width * 0.42)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            var contours: [[CGPoint]] = []
            for side in [-1.0, 1.0] {
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.lowPathPoint(at: t, blend: 0.28), n = hop.normal(at: t)
                    return CGPoint(x: p.x + n.dx * side * trackHalf, y: p.y + n.dy * side * trackHalf)
                }
                contours.append(Self.ribbonContour(pts, halfWidths: Array(repeating: treadHW, count: pts.count)))
            }
            if let tracks = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: contours,
                color: ctx.color, opacity: ctx.opacity * 0.88, blur: 0.4 * unit
            ) { out.append(tracks) }
            if twoLayers, out.count < ctx.limit {
                let midT = (seg.s0 + seg.s1) * 0.5
                let p = hop.lowPathPoint(at: midT, blend: 0.28), tan = hop.tangent(at: midT), n = hop.normal(at: midT)
                let ang = atan2(tan.dy, tan.dx) + 0.45
                let chevrons: [[CGPoint]] = [-1.0, 1.0].map { side in
                    let c = CGPoint(x: p.x + n.dx * side * trackHalf, y: p.y + n.dy * side * trackHalf)
                    return Self.rotatedBox(center: c, halfW: max(0.7 * unit, treadHW * 0.45), halfH: treadHW * 1.15, angle: ang)
                }
                if let chev = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: chevrons,
                    color: ctx.accent("#16181F"), opacity: ctx.opacity * 0.58, blur: 0
                ) { out.append(chev) }
            }
        }
        return out
    }

    /// R6: Solid glowing vertical ribbon wall standing behind the guide down to the baseline.
    private func emitLightWall(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let wallDepth = max(10 * unit, ctx.width * 3.6)
        let u = hop.upVector
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let topPts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            let botPts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let c = hop.baselinePoint(at: t), top = topPts[i]
                let dist = hypot(top.x - c.x, top.y - c.y)
                return dist > 4 * unit ? c : CGPoint(x: top.x - u.dx * wallDepth, y: top.y - u.dy * wallDepth)
            }
            let wallPoly = topPts + botPts.reversed()
            if let wall = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [wallPoly],
                color: ctx.color, opacity: ctx.opacity * 0.52, blur: min(3.2 * unit, ctx.width * 0.9)
            ) { out.append(wall) }
            if twoLayers, out.count < ctx.limit {
                let rim = Self.ribbonContour(topPts, halfWidths: Array(repeating: max(1.0 * unit, ctx.width * 0.42), count: topPts.count))
                if let cap = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [rim],
                    color: "&HFFFFFF&", opacity: min(1, ctx.opacity * 0.96), blur: 1.0 * unit
                ) { out.append(cap) }
            }
        }
        return out
    }

    /// R7: Crisp staggered high-speed dashed tracer bars.
    private func emitBrokenTracerDashes(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 6)
        let halfH = max(0.95 * unit, ctx.width * 0.36)
        let sep = max(2.8 * unit, ctx.width * 1.15)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share), t = hop.tangent(at: share), n = hop.normal(at: share)
            let side: Double = idx.isMultiple(of: 2) ? 1 : -1
            let halfW = max(3.2 * unit, ctx.width * (1.8 + 0.5 * Double(idx % 3)))
            let center = CGPoint(x: p.x + n.dx * side * sep * 0.55, y: p.y + n.dy * side * sep * 0.55)
            let bar = Self.rotatedBox(center: center, halfW: halfW, halfH: halfH, angle: atan2(t.dy, t.dx))
            let col = idx == 0 ? ctx.color : (idx.isMultiple(of: 3) ? "&HFFFFFF&" : ctx.color)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [bar],
                color: col, opacity: ctx.opacity * (0.72 + 0.25 * share), blur: 0.6 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R8: Stretched, curved hand-drawn motion-blur wedge trailing immediately behind the guide.
    private func emitSmearFrame(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            let hws = (0...subSteps).map { i -> Double in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                return max(0.8 * unit, ctx.width * (0.35 + 2.05 * pow(t, 0.72) * (1.0 - 0.18 * t)))
            }
            if let wedge = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
                color: ctx.color, opacity: ctx.opacity * 0.82, blur: min(2.2 * unit, ctx.width * 0.65)
            ) { out.append(wedge) }
            if twoLayers, out.count < ctx.limit {
                let streaks: [[CGPoint]] = [-0.52, 0.52].map { side in
                    let sPts = (0...subSteps).map { i -> CGPoint in
                        let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                        let p = hop.point(at: t), n = hop.normal(at: t)
                        return CGPoint(x: p.x + n.dx * side * hws[i] * 0.7, y: p.y + n.dy * side * hws[i] * 0.7)
                    }
                    return KaraokeGuideTrailShapes.taperedRibbon(sPts, startHW: max(0.5 * unit, ctx.width * 0.14), endHW: max(0.85 * unit, ctx.width * 0.28))
                }
                if let lines = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: streaks,
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.78, blur: 0.4 * unit
                ) { out.append(lines) }
            }
        }
        return out
    }

    // MARK: Nature (R9–R17)

    /// R9: Crystalline pale-cyan ice ramp + frost glints forming beneath the guide.
    private func emitIceSlide(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let layers = min(ctx.limit, 3)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: layers, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let u = hop.upVector
        let offset = max(3.5 * unit, ctx.width * 1.2)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i -> CGPoint in
                let p = hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps))
                return CGPoint(x: p.x - u.dx * offset, y: p.y - u.dy * offset)
            }
            let hws = (0...subSteps).map { i -> Double in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                return max(1.6 * unit, ctx.width * (0.75 + 0.65 * sin(.pi * t)))
            }
            if let ramp = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
                color: ctx.color, opacity: ctx.opacity * 0.84, blur: 1.0 * unit
            ) { out.append(ramp) }
            if layers >= 2, out.count < ctx.limit {
                let sheen = KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.6 * unit, ctx.width * 0.2), endHW: max(0.9 * unit, ctx.width * 0.32))
                if let top = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [sheen],
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.88, blur: 0.4 * unit
                ) { out.append(top) }
            }
            if layers >= 3, out.count < ctx.limit {
                let p = hop.point(at: (seg.s0 + seg.s1) * 0.5)
                let glint = KaraokeGuideTrailShapes.starPoints(
                    center: CGPoint(x: p.x - u.dx * offset * 0.5, y: p.y - u.dy * offset * 0.5),
                    outerR: max(3.2 * unit, ctx.width * 1.2), innerR: max(0.9 * unit, ctx.width * 0.35), points: 4
                )
                if let frost = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [glint],
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.92, blur: 0.6 * unit
                ) { out.append(frost) }
            }
        }
        return out
    }

    /// R10: Curling green vine unfurling behind with tiny blooming blossoms.
    private func emitGrowingVineWithFlowers(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let flowerSlots = min(max(0, ctx.limit - 2), detail.isThin ? 2 : 3)
        let vineBudget = max(1, ctx.limit - flowerSlots)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: vineBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let waveAmp = max(2.8 * unit, ctx.width * 1.15)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < vineBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let curl = sin(t * 3.0 * .pi + Double(hop.hopIndex)) * waveAmp * sin(.pi * t)
                return CGPoint(x: p.x + n.dx * curl, y: p.y + n.dy * curl)
            }
            let vine = KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.9 * unit, ctx.width * 0.45), endHW: max(0.7 * unit, ctx.width * 0.26))
            if let stalk = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [vine],
                color: ctx.color, opacity: ctx.opacity, blur: 0.3 * unit
            ) { out.append(stalk) }
        }
        let flowerColors = [ctx.accent("#FFB7D5"), ctx.accent("#FFE67A"), ctx.accent("#FFA8B8")]
        for idx in 0..<flowerSlots {
            guard out.count < ctx.limit else { break }
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: flowerSlots)
            let p = hop.point(at: share), n = hop.normal(at: share)
            let side = idx.isMultiple(of: 2) ? 1.0 : -1.0
            let center = CGPoint(x: p.x + n.dx * side * (waveAmp * 0.9), y: p.y + n.dy * side * (waveAmp * 0.9))
            let r = max(3.0 * unit, ctx.width * 1.15)
            let rot = ctx.engine.sample(key: "vineFlower", syllable: hop.hopIndex, particle: idx, low: 0, high: 1.2)
            let contours = KaraokeGuideTrailShapes.blossomContours(center: center, radius: r, petals: 5, angle: rot)
            let col = flowerColors[(hop.hopIndex + idx) % flowerColors.count]
            let pop = "\\fscx30\\fscy30\\t(0,110,\\fscx100\\fscy100)"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: contours,
                color: col, opacity: ctx.opacity, blur: 0.2 * unit, extraTags: pop
            ) { out.append(ev) }
        }
        return out
    }

    /// R11: Glowing molten fissure line splitting beneath the path with trailing ember sparks.
    private func emitLavaCrack(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let segsCount = detail.isThin ? 7 : 10
        let jag = max(3.4 * unit, ctx.width * 1.4)
        let fullPts = (0...segsCount).map { i -> CGPoint in
            let t = Double(i) / Double(segsCount)
            let p = hop.lowPathPoint(at: t, blend: 0.30), n = hop.normal(at: t)
            let jitter = (i == 0 || i == segsCount) ? 0 : ctx.engine.sample(key: "lavaJag", syllable: hop.hopIndex, particle: i, low: -jag, high: jag)
            return CGPoint(x: p.x + n.dx * jitter, y: p.y + n.dy * jitter)
        }
        let embers = min(max(0, ctx.limit - 2), detail.isThin ? 1 : 3)
        let fissureBudget = max(1, ctx.limit - embers)
        let twoLayers = fissureBudget >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: fissureBudget, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < fissureBudget else { break }
            let pts = KaraokeGuideTrailShapes.slicePolyline(fullPts, from: seg.sampleStart, to: seg.s1)
            guard pts.count >= 2 else { continue }
            let glowRibbon = Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.6 * unit, ctx.width * 0.75), count: pts.count))
            if let fissure = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [glowRibbon],
                color: ctx.color, opacity: ctx.opacity, blur: min(3.0 * unit, ctx.width * 0.9)
            ) { out.append(fissure) }
            if twoLayers, out.count < fissureBudget {
                let coreRibbon = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.75 * unit, ctx.width * 0.28), count: pts.count))
                if let molten = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [coreRibbon],
                    color: ctx.accent("#FFF08A"), opacity: min(1, ctx.opacity), blur: 0.5 * unit
                ) { out.append(molten) }
            }
        }
        for idx in 0..<embers {
            guard out.count < ctx.limit else { break }
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: embers)
            let p = hop.lowPathPoint(at: share, blend: 0.32)
            let upShift = ctx.engine.sample(key: "lavaUp", syllable: hop.hopIndex, particle: idx, low: 8 * unit, high: 16 * unit)
            let backShift = ctx.engine.sample(key: "lavaAlong", syllable: hop.hopIndex, particle: idx, low: 1 * unit, high: 5 * unit)
            let drift = hop.trailingDrift(back: backShift, up: upShift, at: share)
            let spark = KaraokeGuideTrailShapes.diamondPoints(center: p, halfW: max(1.4 * unit, ctx.width * 0.5), halfH: max(2.2 * unit, ctx.width * 0.8))
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [spark], drift: drift,
                color: ctx.accent("#FFBA42"), opacity: ctx.opacity, blur: 0.8 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R12: Warm ochre dust clouds kicking up behind each hop.
    private func emitSandPlume(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: idx == 0 ? 0.25 : 0.55)
            let r = max(3.0 * unit, ctx.width * ctx.engine.sample(key: "sandR", syllable: hop.hopIndex, particle: idx, low: 1.0, high: 1.65))
            let puffs = [
                Self.discPoints(center: p, radius: r, sides: 8),
                Self.discPoints(center: CGPoint(x: p.x + r * 0.65, y: p.y - r * 0.2), radius: r * 0.72, sides: 8),
                Self.discPoints(center: CGPoint(x: p.x - r * 0.55, y: p.y - r * 0.15), radius: r * 0.65, sides: 8),
            ]
            let drift = hop.trailingDrift(back: 6 * unit, up: 7 * unit + Double(idx) * unit, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: puffs, drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.80, blur: min(4.0 * unit, ctx.width * 1.15), peakScale: 1.40,
                lifeTags: { lifeMs in
                    "\\fscx75\\fscy75\\t(0,\(lifeMs),\\fscx140\\fscy140)"
                }
            ) { out.append(ev) }
        }
        return out
    }

    /// R13: Flowing translucent twilight band packed with twinkling star motes.
    private func emitRiverOfStars(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let stars = min(max(0, ctx.limit - 2), detail.isThin ? 2 : 5)
        let bandBudget = max(1, ctx.limit - stars)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: bandBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < bandBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            let hws = (0...subSteps).map { i -> Double in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                return max(3.0 * unit, ctx.width * (1.2 + 1.1 * sin(.pi * t)))
            }
            if let band = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
                color: ctx.color, opacity: ctx.opacity * 0.58, blur: min(4.5 * unit, ctx.width * 1.4)
            ) { out.append(band) }
        }
        for idx in 0..<stars {
            guard out.count < ctx.limit else { break }
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: stars)
            let p = hop.point(at: share), n = hop.normal(at: share)
            let spread = ctx.engine.sample(key: "starRiverOff", syllable: hop.hopIndex, particle: idx, low: -ctx.width * 1.5, high: ctx.width * 1.5)
            let center = CGPoint(x: p.x + n.dx * spread, y: p.y + n.dy * spread)
            let r = max(2.2 * unit, ctx.width * ctx.engine.sample(key: "starRiverR", syllable: hop.hopIndex, particle: idx, low: 0.7, high: 1.35))
            let contour = KaraokeGuideTrailShapes.starPoints(center: center, outerR: r, innerR: r * 0.34, points: 4)
            let col = idx.isMultiple(of: 2) ? "&HFFFFFF&" : ctx.accent("#FFE985")
            let twinkle = "\\t(0,110,\\fscx125\\fscy125)\\t(110,220,\\fscx80\\fscy80)"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [contour],
                color: col, opacity: ctx.opacity, blur: 0.5 * unit, peakScale: 1.25, extraTags: twinkle
            ) { out.append(ev) }
        }
        return out
    }

    /// R14: Braided cord with a crackling spark head sizzling strictly behind the guide.
    private func emitBurningFuse(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let sparks = min(max(0, ctx.limit - 2), detail.isThin ? 2 : 4)
        let cordBudget = max(1, ctx.limit - sparks)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: cordBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let cordHW = max(1.0 * unit, ctx.width * 0.44)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < cordBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            if let cord = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer,
                contours: [Self.ribbonContour(pts, halfWidths: Array(repeating: cordHW, count: pts.count))],
                color: ctx.color, opacity: ctx.opacity * 0.90, blur: 0.2 * unit
            ) { out.append(cord) }
        }
        for idx in 0..<sparks {
            guard out.count < ctx.limit else { break }
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: sparks)
            let p = hop.point(at: share)
            let r = max(3.5 * unit, ctx.width * 1.45)
            let rot = ctx.engine.sample(key: "fuseRot", syllable: hop.hopIndex, particle: idx, low: 0, high: 1.5)
            let burst = KaraokeGuideTrailShapes.starPoints(center: p, outerR: r, innerR: r * 0.30, points: 6, angle: rot)
            let col = idx.isMultiple(of: 2) ? ctx.accent("#FFF176") : ctx.accent("#FF7B29")
            let drift = hop.trailingDrift(back: 3.5 * unit, up: 4 * unit, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [burst], drift: drift,
                color: col, opacity: min(1, ctx.opacity), blur: 1.1 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R15: Soft indented white-blue footprints fading cleanly in snow behind the guide.
    private func emitSnowPrints(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        let rx = max(2.6 * unit, ctx.width * 1.05), ry = max(1.6 * unit, ctx.width * 0.62)
        let sep = max(2.4 * unit, ctx.width * 0.95)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: 0.32), tan = hop.tangent(at: share), n = hop.normal(at: share)
            let side: Double = (hop.hopIndex + idx).isMultiple(of: 2) ? 1 : -1
            let center = CGPoint(x: p.x + n.dx * side * sep, y: p.y + n.dy * side * sep)
            let ang = atan2(tan.dy, tan.dx)
            let sole = KaraokeGuideTrailShapes.ellipsePoints(center: center, rx: rx, ry: ry, angle: ang, sides: 10)
            let heel = KaraokeGuideTrailShapes.ellipsePoints(center: CGPoint(x: center.x - tan.dx * rx * 1.1, y: center.y - tan.dy * rx * 1.1), rx: rx * 0.58, ry: ry * 0.78, angle: ang, sides: 8)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [sole, heel],
                color: ctx.color, opacity: ctx.opacity * 0.88, blur: 1.2 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R16: Layered green grass blades leaning outward as the guide passes.
    private func emitTallGrassParting(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        let bladeH = max(9 * unit, ctx.width * 3.4), bladeW = max(1.2 * unit, ctx.width * 0.45)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let base = hop.lowPathPoint(at: share, blend: 0.30)
            let side: Double = idx.isMultiple(of: 2) ? -1 : 1
            let lean = ctx.engine.sample(key: "grassLean", syllable: hop.hopIndex, particle: idx, low: 14, high: 28) * side
            let blade1 = KaraokeGuideTrailShapes.alongUpPolygon(center: base, points: [
                (-bladeW, 0), (bladeW, 0), (bladeW * 0.2 + side * bladeH * 0.3, bladeH),
            ], hop: hop)
            let blade2 = KaraokeGuideTrailShapes.alongUpPolygon(center: base, points: [
                (bladeW * 0.6, 0), (bladeW * 2.0, 0), (bladeW * 1.6 - side * bladeH * 0.25, bladeH * 0.78),
            ], hop: hop)
            let sway = "\\frz0\\t(0,150,\\frz\(Self.pixels(lean)))"
            let col = idx == 0 ? ctx.color : (idx.isMultiple(of: 2) ? ctx.color : ctx.accent("#7BD66A"))
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [blade1, blade2],
                color: col, opacity: ctx.opacity * 0.92, blur: 0.2 * unit, rotationPad: bladeH * 0.45, extraTags: sway
            ) { out.append(ev) }
        }
        return out
    }

    /// R17: Velvety moss patches with tiny capped mushrooms sprouting behind the guide.
    private func emitMossAndMushrooms(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let shrooms = min(max(0, (ctx.limit - 2) / 2), detail.isThin ? 1 : 2)
        let mossBudget = max(1, ctx.limit - shrooms * 2)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: mossBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < mossBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.lowPathPoint(at: s0 + (s1 - s0) * Double(i) / Double(subSteps), blend: 0.28) }
            let hws = (0...subSteps).map { i -> Double in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                return max(1.6 * unit, ctx.width * (0.65 + 0.55 * abs(sin(t * 3 * .pi))))
            }
            if let moss = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
                color: ctx.color, opacity: ctx.opacity * 0.88, blur: 0.8 * unit
            ) { out.append(moss) }
        }
        for idx in 0..<shrooms {
            guard out.count < ctx.limit else { break }
            let share = shrooms == 1 ? 0.46 : (idx == 0 ? 0.24 : 0.72)
            let base = hop.lowPathPoint(at: share, blend: 0.28)
            let sz = max(5.2 * unit, ctx.width * ctx.engine.sample(key: "shroomSz", syllable: hop.hopIndex, particle: idx, low: 1.5, high: 2.1))
            let parts = KaraokeGuideTrailShapes.mushroomContours(base: base, size: sz, hop: hop)
            let sprout = "\(hop.stretch(along: 100, up: 25))\\t(0,130,\(hop.stretch(along: 100, up: 100)))"
            if let stem = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [parts.stem],
                color: ctx.accent("#F4ECD8"), opacity: ctx.opacity, blur: 0, extraTags: sprout
            ) { out.append(stem) }
            if out.count < ctx.limit, let cap = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [parts.cap],
                color: ctx.accent("#E85D4A"), opacity: ctx.opacity, blur: 0.2 * unit, extraTags: sprout
            ) { out.append(cap) }
        }
        return out
    }

    // MARK: Japanese (R18–R25)

    /// R18: Taut crimson thread trailing strictly behind the guide with a fate knot appearing on landing.
    private func emitRedThread(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let knotSlots = ctx.limit >= 2 ? 1 : 0
        let threadBudget = max(1, ctx.limit - knotSlots)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: threadBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let hw = max(0.85 * unit, ctx.width * 0.34)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < threadBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            let thread = Self.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))
            if let ev = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [thread],
                color: ctx.color, opacity: ctx.opacity, blur: 0.5 * unit
            ) { out.append(ev) }
        }
        if knotSlots > 0, out.count < ctx.limit {
            let knot = KaraokeGuideTrailShapes.ringContours(
                center: hop.contactTo, rx: max(2.2 * unit, ctx.width * 0.85),
                ry: max(2.2 * unit, ctx.width * 0.85), thickness: hw * 1.4
            )
            if let ev = landingMarkerEvent(
                hop: hop, layer: ctx.layer, contours: knot,
                color: ctx.color, opacity: ctx.opacity, blur: 0.4 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R19: Strung wooden/jade orb beads trailing in a smooth catenary curve.
    private func emitPrayerBeads(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let beadR = max(2.4 * unit, ctx.width * 0.92)
        let u = hop.upVector
        func sagPoint(_ t: Double) -> CGPoint {
            let p = hop.point(at: t)
            let sag = sin(.pi * t) * 4.5 * unit
            return CGPoint(x: p.x - u.dx * sag, y: p.y - u.dy * sag)
        }
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let midT = (seg.s0 + seg.s1) * 0.5
            let center = sagPoint(midT)
            let bead = Self.discPoints(center: center, radius: beadR, sides: 10)
            if let ev = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [bead],
                color: ctx.color, opacity: ctx.opacity, blur: 0.2 * unit
            ) { out.append(ev) }
            if twoLayers, out.count < ctx.limit {
                let cordPts = (0...3).map { i in sagPoint(seg.sampleStart + (seg.s1 - seg.sampleStart) * Double(i) / 3.0) }
                let cord = Self.ribbonContour(cordPts, halfWidths: Array(repeating: max(0.6 * unit, ctx.width * 0.2), count: cordPts.count))
                let glint = Self.discPoints(center: CGPoint(x: center.x - beadR * 0.25, y: center.y - beadR * 0.25), radius: max(0.8 * unit, beadR * 0.26), sides: 6)
                if let spec = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [cord, glint],
                    color: ctx.accent("#E6FFF2"), opacity: ctx.opacity * 0.76, blur: 0.2 * unit
                ) { out.append(spec) }
            }
        }
        return out
    }

    /// R20: Twisted *shimenawa* rope with zigzag white *shide* paper streamers.
    private func emitSacredRopePaperStreamers(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let amp = max(1.6 * unit, ctx.width * 0.55)
        let sz = max(5.5 * unit, ctx.width * 1.9)
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let ropeContours: [[CGPoint]] = [0.0, .pi].map { phase in
                let pts = (0...subSteps).map { i -> CGPoint in
                    let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    let d = sin(t * 5.0 * .pi + phase) * amp
                    return CGPoint(x: p.x + n.dx * d, y: p.y + n.dy * d)
                }
                return Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.1 * unit, ctx.width * 0.45), count: pts.count))
            }
            if let rope = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: ropeContours,
                color: ctx.color, opacity: ctx.opacity, blur: 0.2 * unit
            ) { out.append(rope) }
            if twoLayers, out.count < ctx.limit, (segs.count <= 3 || idx.isMultiple(of: 2) || idx == segs.count - 1) {
                let shide = KaraokeGuideTrailShapes.shideContour(top: hop.point(at: (seg.s0 + seg.s1) * 0.5), size: sz, hop: hop)
                if let paper = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [shide],
                    color: "&HFFFFFF&", opacity: min(1, ctx.opacity * 0.96), blur: 0
                ) { out.append(paper) }
            }
        }
        return out
    }

    /// R21: Festive wire strung with glowing miniature paper lanterns trailing behind the guide.
    private func emitLanternString(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let u = hop.upVector
        let lanternR = max(3.6 * unit, ctx.width * 1.35)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let midP = hop.point(at: (seg.s0 + seg.s1) * 0.5)
            let center = CGPoint(x: midP.x - u.dx * lanternR * 1.15, y: midP.y - u.dy * lanternR * 1.15)
            let parts = KaraokeGuideTrailShapes.lanternContours(center: center, radius: lanternR, hop: hop)
            if let glow = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [parts.body],
                color: ctx.color, opacity: ctx.opacity, blur: min(2.0 * unit, ctx.width * 0.6)
            ) { out.append(glow) }
            if twoLayers, out.count < ctx.limit {
                let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
                let wire = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.65 * unit, ctx.width * 0.22), count: pts.count))
                if let frame = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [wire] + parts.caps,
                    color: ctx.accent("#221E24"), opacity: ctx.opacity * 0.92, blur: 0
                ) { out.append(frame) }
            }
        }
        return out
    }

    /// R22: Soft warm square lanterns drifting gently behind along the baseline.
    private func emitFloatingRiverLanterns(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 3)
        let sz = max(4.2 * unit, ctx.width * 1.5)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: 0.34)
            let box = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (-sz * 0.72, 0), (sz * 0.72, 0), (sz * 0.65, sz * 1.15), (-sz * 0.65, sz * 1.15),
            ], hop: hop)
            let drift = hop.trailingDrift(back: 4.5 * unit, up: 0, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [box], drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.90, blur: min(2.4 * unit, ctx.width * 0.7)
            ) { out.append(ev) }
        }
        return out
    }

    /// R23: Colorful miniature *koinobori* windsocks fluttering in the wake.
    private func emitCarpStreamers(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 3)
        let len = max(8.5 * unit, ctx.width * 3.1)
        let palette = [ctx.color, ctx.accent("#3B8BFF"), ctx.accent("#FFB833")]
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let ang = atan2(t.dy, t.dx)
            let parts = KaraokeGuideTrailShapes.koinoboriContours(center: p, length: len, angle: ang)
            let col = idx == 0 ? ctx.color : palette[(hop.hopIndex + idx) % palette.count]
            let flutter = "\\t(0,120,\\fscy88)\\t(120,240,\\fscy108)"
            let drift = hop.trailingDrift(back: 4 * unit, up: 2 * unit, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [parts.body, parts.tail], drift: drift,
                color: col, opacity: ctx.opacity * 0.94, blur: 0.2 * unit, peakScale: 1.08, extraTags: flutter
            ) { out.append(ev) }
        }
        return out
    }

    /// R24: Stylized `\p1` vector kana-inspired brush strokes drifting downward (100% font-portability safe).
    private func emitFallingKana(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let sz = max(6.8 * unit, ctx.width * 2.4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share)
            let variant = ctx.engine.variantIndex(key: "fallingKana", count: 6, syllable: hop.hopIndex, particle: idx)
            let baseAngle = hop.isVertical ? (.pi / 2) : 0.0
            let tilt = ctx.engine.sample(key: "kanaTilt", syllable: hop.hopIndex, particle: idx, low: -0.22, high: 0.22)
            let glyph = KaraokeGuideTrailShapes.vectorKanaGlyphContours(variant: variant, center: p, size: sz, angle: baseAngle + tilt)
            let drift = hop.trailingDrift(back: 2.5 * unit, up: -14 * unit, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: glyph, drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0.25 * unit, rotationPad: sz * 0.35,
                lifeTags: { lifeMs in
                    "\\frz0\\t(0,\(lifeMs),\\frz\(Self.pixels(tilt * 45)))"
                }
            ) { out.append(ev) }
        }
        return out
    }

    /// R25: Paired two-tooth *geta* wooden sandal imprint stamps along the line.
    private func emitWoodenSandalPrints(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 4)
        let toothW = max(1.1 * unit, ctx.width * 0.42), toothH = max(3.0 * unit, ctx.width * 1.15)
        let toothGap = max(2.4 * unit, ctx.width * 0.92), stepSep = max(2.6 * unit, ctx.width * 1.0)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: 0.34), tan = hop.tangent(at: share), n = hop.normal(at: share)
            let side: Double = (hop.hopIndex + idx).isMultiple(of: 2) ? 1 : -1
            let c = CGPoint(x: p.x + n.dx * side * stepSep, y: p.y + n.dy * side * stepSep)
            let ang = atan2(tan.dy, tan.dx)
            let front = Self.rotatedBox(center: CGPoint(x: c.x + tan.dx * toothGap, y: c.y + tan.dy * toothGap), halfW: toothW, halfH: toothH, angle: ang)
            let back = Self.rotatedBox(center: CGPoint(x: c.x - tan.dx * toothGap, y: c.y - tan.dy * toothGap), halfW: toothW, halfH: toothH, angle: ang)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [front, back],
                color: ctx.color, opacity: ctx.opacity * 0.90, blur: 0
            ) { out.append(ev) }
        }
        return out
    }

    // MARK: Magic & Gothic (R26–R30)

    /// R26: Glowing geometric arcane sigil discs flaring behind the guide.
    private func emitRuneSteppingPlates(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 3)
        let rx = max(6.5 * unit, ctx.width * 2.4), ry = max(3.0 * unit, ctx.width * 1.1)
        let baseAngle = hop.isVertical ? (.pi / 2) : 0.0
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: idx == 0 ? 0.30 : 0.65)
            let ring = KaraokeGuideTrailShapes.ringContours(center: p, rx: rx, ry: ry, thickness: max(0.9 * unit, ctx.width * 0.35), angle: baseAngle)
            let sigil = KaraokeGuideTrailShapes.diamondPoints(center: p, halfW: rx * 0.72, halfH: ry * 0.72, angle: baseAngle)
            let flare = "\\fscx70\\fscy70\\t(0,110,\\fscx112\\fscy112)"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: ring + [sigil],
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: min(2.0 * unit, ctx.width * 0.6), peakScale: 1.12, extraTags: flare
            ) { out.append(ev) }
        }
        return out
    }

    /// R27: Wide flowing satin ribbon twisting in smooth S-curves behind the guide.
    private func emitGymnastRibbon(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 5
        let swirl = max(4.2 * unit, ctx.width * 1.8)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let sCurve = sin(t * 2.5 * .pi + Double(hop.hopIndex)) * swirl * sin(.pi * t)
                return CGPoint(x: p.x + n.dx * sCurve, y: p.y + n.dy * sCurve)
            }
            let hws = (0...subSteps).map { i -> Double in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                return max(0.8 * unit, ctx.width * (0.35 + 1.35 * abs(cos(t * 2.5 * .pi))))
            }
            if let satin = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
                color: ctx.color, opacity: ctx.opacity * 0.90, blur: 0.7 * unit
            ) { out.append(satin) }
            if twoLayers, out.count < ctx.limit {
                let edge = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.6 * unit, ctx.width * 0.2), count: pts.count))
                if let sheen = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [edge],
                    color: "&HFFFFFF&", opacity: ctx.opacity * 0.68, blur: 0.4 * unit
                ) { out.append(sheen) }
            }
        }
        return out
    }

    /// R28: Arcing dial ticks and a sweeping clock hand appearing behind the guide.
    private func emitClockTicks(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let handSlots = ctx.limit >= 2 ? 1 : 0
        let tickBudget = max(1, ctx.limit - handSlots)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: tickBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        var out: [KaraokeAnimatedEvent] = []
        for (idx, seg) in segs.enumerated() {
            guard out.count < tickBudget else { break }
            let shares = [seg.s0 + (seg.s1 - seg.s0) * 0.35, seg.s0 + (seg.s1 - seg.s0) * 0.78]
            let ticks: [[CGPoint]] = shares.enumerated().map { sub, share in
                let p = hop.point(at: share), t = hop.tangent(at: share)
                let major = (idx * 2 + sub).isMultiple(of: 3)
                let halfW = max(0.7 * unit, ctx.width * (major ? 0.34 : 0.22))
                let halfH = max(2.2 * unit, ctx.width * (major ? 1.45 : 0.85))
                return Self.rotatedBox(center: p, halfW: halfW, halfH: halfH, angle: atan2(t.dy, t.dx))
            }
            if let dial = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: ticks,
                color: ctx.color, opacity: ctx.opacity, blur: 0.2 * unit
            ) { out.append(dial) }
        }
        if handSlots > 0, out.count < ctx.limit {
            let share = 0.48
            let r = max(4.8 * unit, ctx.width * 1.8)
            let center = hop.point(at: share)
            let hand = KaraokeGuideTrailShapes.segmentRibbon(
                from: center, to: CGPoint(x: center.x + r, y: center.y),
                halfWidth: max(0.65 * unit, ctx.width * 0.22)
            )
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [hand],
                color: "&HFFFFFF&", opacity: ctx.opacity * 0.92, blur: 0.3 * unit, rotationPad: r,
                lifeTags: { lifeMs in
                    // 20n: turns around the middle of the dial and not around its own.
                    "\\org(\(Self.pixels(center.x)),\(Self.pixels(center.y)))\\frz0\\t(0,\(lifeMs),\\frz-180)"
                }
            ) { out.append(ev) }
        }
        return out
    }

    /// R29: Delicate shimmering silver web strands spinning strictly behind the guide.
    private func emitSpiderSilk(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let hw = max(0.65 * unit, ctx.width * 0.24)
        let u = hop.upVector
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let arcPts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            let catPts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let base = hop.baselinePoint(at: t)
                let sag = sin(.pi * t) * 5.0 * unit
                return CGPoint(x: base.x - u.dx * sag, y: base.y - u.dy * sag)
            }
            let midT = (seg.s0 + seg.s1) * 0.5
            let spoke = KaraokeGuideTrailShapes.segmentRibbon(
                from: hop.point(at: midT), to: hop.baselinePoint(at: midT), halfWidth: hw * 0.75
            )
            let strands: [[CGPoint]] = [
                Self.ribbonContour(arcPts, halfWidths: Array(repeating: hw, count: arcPts.count)),
                Self.ribbonContour(catPts, halfWidths: Array(repeating: hw * 0.85, count: catPts.count)),
                spoke,
            ]
            if let ev = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: strands,
                color: ctx.color, opacity: ctx.opacity * 0.88, blur: 0.6 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R30: Inky black tendrils dripping softly downward from the trailing path.
    private func emitDrippingShadow(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let drops = min(max(0, ctx.limit - 2), detail.isThin ? 2 : 4)
        let inkBudget = max(1, ctx.limit - drops)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: inkBudget, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < inkBudget else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            let ribbon = Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.3 * unit, ctx.width * 0.55), count: pts.count))
            if let ink = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [ribbon],
                color: ctx.color, opacity: ctx.opacity * 0.92, blur: 1.2 * unit
            ) { out.append(ink) }
        }
        for idx in 0..<drops {
            guard out.count < ctx.limit else { break }
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: drops)
            let p = hop.point(at: share)
            let len = max(5.5 * unit, ctx.width * ctx.engine.sample(key: "dripLen", syllable: hop.hopIndex, particle: idx, low: 1.6, high: 2.6))
            let drop = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (0, 0), (len * 0.24, -len * 0.68), (0, -len), (-len * 0.24, -len * 0.68),
            ], hop: hop)
            let drift = hop.trailingDrift(back: 0, up: -10 * unit, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [drop], drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.88, blur: 0.9 * unit, peakScale: 1.35,
                lifeTags: { lifeMs in
                    "\(hop.stretch(along: 100, up: 75))\\t(0,\(lifeMs),\(hop.stretch(along: 85, up: 135)))"
                }
            ) { out.append(ev) }
        }
        return out
    }

    // MARK: Mecha & Cyber (R31–R36)

    /// R31: Orthogonal 45°/90° PCB copper traces with glowing solder-pad nodes trailing behind the guide.
    private func emitCircuitTrace(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let hw = max(0.85 * unit, ctx.width * 0.35)
        let padR = max(2.5 * unit, ctx.width * 0.95)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let a = seg.p0, b = seg.p1
            // Orthogonal elbow stays strictly inside the segment's axis-aligned span so it never leaks ahead on loops or arcs.
            let elbow = hop.isVertical
                ? CGPoint(x: b.x, y: a.y + (b.y - a.y) * 0.45)
                : CGPoint(x: a.x + (b.x - a.x) * 0.45, y: b.y)
            let traceContours: [[CGPoint]] = [
                KaraokeGuideTrailShapes.segmentRibbon(from: a, to: elbow, halfWidth: hw),
                KaraokeGuideTrailShapes.segmentRibbon(from: elbow, to: b, halfWidth: hw),
            ]
            if let trace = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: traceContours,
                color: ctx.color, opacity: ctx.opacity, blur: 0.4 * unit
            ) { out.append(trace) }
            if twoLayers, out.count < ctx.limit {
                let pad = KaraokeGuideTrailShapes.ringContours(center: elbow, rx: padR, ry: padR, thickness: max(0.9 * unit, hw * 1.1))
                if let ev = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: pad,
                    color: ctx.accent("#9EFFDF"), opacity: ctx.opacity, blur: 0.8 * unit
                ) { out.append(ev) }
            }
        }
        return out
    }

    /// R32: Pulsing shock-diamond exhaust cones trailing each jump.
    private func emitThrusterDiamonds(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let ang = atan2(t.dy, t.dx)
            let scale = 1.15 - Double(idx) * 0.14
            let halfW = max(4.2 * unit, ctx.width * 1.75) * scale, halfH = max(2.2 * unit, ctx.width * 0.88) * scale
            let diamond = KaraokeGuideTrailShapes.diamondPoints(center: p, halfW: halfW, halfH: halfH, angle: ang)
            let col = idx == 0 ? ctx.color : (idx.isMultiple(of: 2) ? ctx.color : "&HFFFFFF&")
            let pulse = "\\fscx115\\fscy115\\t(0,110,\\fscx75\\fscy75)"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [diamond],
                color: col, opacity: ctx.opacity * 0.95, blur: min(2.2 * unit, ctx.width * 0.65), peakScale: 1.15, extraTags: pulse
            ) { out.append(ev) }
        }
        return out
    }

    /// R33: Interlocking hexagonal tiles illuminating beneath the guide.
    private func emitHexPlates(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 4)
        let r = max(4.5 * unit, ctx.width * 1.65)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: 0.45), n = hop.normal(at: share)
            let shift: Double = idx.isMultiple(of: 2) ? 0.5 : -0.5
            let c = CGPoint(x: p.x + n.dx * shift * r * 0.7, y: p.y + n.dy * shift * r * 0.7)
            let hex = KaraokeGuideTrailShapes.hexPoints(center: c, radius: r, angle: hop.isVertical ? (.pi / 6) : 0)
            let pop = "\\fscx60\\fscy60\\t(0,90,\\fscx100\\fscy100)"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [hex],
                color: ctx.color, opacity: ctx.opacity * 0.80, blur: 0.6 * unit, extraTags: pop
            ) { out.append(ev) }
        }
        return out
    }

    /// R34: Crisp `\p1` vector `0`/`1` bit-blocks streaming behind the guide (100% font-portability safe).
    private func emitBinaryStream(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        let sz = max(5.6 * unit, ctx.width * 2.0)
        let baseAngle = hop.isVertical ? (.pi / 2) : 0.0
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share), n = hop.normal(at: share)
            let off = ctx.engine.sample(key: "binOff", syllable: hop.hopIndex, particle: idx, low: -2.4 * unit, high: 2.4 * unit)
            let center = CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off)
            let bit = ctx.engine.variantIndex(key: "binBit", count: 2, syllable: hop.hopIndex, particle: idx)
            let glyph = KaraokeGuideTrailShapes.vectorBitContours(bit: bit, center: center, size: sz, angle: baseAngle)
            let drift = hop.trailingDrift(back: 3 * unit, up: 2 * unit, at: share)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: glyph, drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.35 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R35: Interlocking metallic chain links trailing across the hop curve.
    private func emitChainLinks(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 4 : 7)
        let rx = max(3.4 * unit, ctx.width * 1.25), ry = max(1.8 * unit, ctx.width * 0.65)
        let thick = max(0.95 * unit, ctx.width * 0.36)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let ang = atan2(t.dy, t.dx)
            let isEven = idx.isMultiple(of: 2)
            let link = KaraokeGuideTrailShapes.ringContours(center: p, rx: rx, ry: isEven ? ry : ry * 0.65, thickness: thick, angle: ang)
            let col = isEven ? ctx.color : ctx.accent("#E8EFF8")
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: link,
                color: col, opacity: isEven ? ctx.opacity : ctx.opacity * 0.92, blur: 0.2 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R36: Diagonal yellow-and-black caution stripe ribbon unfurling behind the guide.
    private func emitHazardTape(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let twoLayers = ctx.limit >= 2
        let segCount = trailSegmentCount(for: hop, layersPerSegment: twoLayers ? 2 : 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let halfH = max(2.2 * unit, ctx.width * 0.85)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
            if let tape = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer,
                contours: [Self.ribbonContour(pts, halfWidths: Array(repeating: halfH, count: pts.count))],
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0
            ) { out.append(tape) }
            if twoLayers, out.count < ctx.limit {
                let midT = (seg.s0 + seg.s1) * 0.5
                let p = hop.point(at: midT), t = hop.tangent(at: midT)
                let stripe = Self.rotatedBox(center: p, halfW: max(1.1 * unit, halfH * 0.48), halfH: halfH * 0.95, angle: atan2(t.dy, t.dx) + 0.62)
                if let black = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [stripe],
                    color: ctx.accent("#14151A"), opacity: ctx.opacity * 0.94, blur: 0
                ) { out.append(black) }
            }
        }
        return out
    }

    // MARK: Games & Cute (R37–R44)

    /// R37: Classic floating tiled ledges snapping into place behind the guide.
    private func emitPopUpPlatforms(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 2 : 3)
        let halfW = max(7.0 * unit, ctx.width * 2.5), halfH = max(2.4 * unit, ctx.width * 0.85)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: idx == 0 ? 0.30 : 0.60)
            let body = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (-halfW, -halfH * 2), (halfW, -halfH * 2), (halfW, 0), (-halfW, 0),
            ], hop: hop)
            let startOffset = hop.offsetVector(along: 0, up: -6 * unit)
            let shifted = body.map { CGPoint(x: $0.x + startOffset.dx, y: $0.y + startOffset.dy) }
            let rise = hop.offsetVector(along: 0, up: 6 * unit)
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [shifted], drift: rise,
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0
            ) { out.append(ev) }
        }
        return out
    }

    /// R38: Arc of gleaming spinning gold coins tracing behind the guide.
    private func emitCoinLine(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        let r = max(3.0 * unit, ctx.width * 1.1)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.point(at: share)
            let coin = KaraokeGuideTrailShapes.ellipsePoints(center: p, rx: r * 0.88, ry: r, angle: hop.isVertical ? (.pi / 2) : 0, sides: 10)
            let spin = "\\t(0,110,\\fscx22)\\t(110,220,\\fscx100)"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [coin],
                color: ctx.color, opacity: ctx.opacity, blur: 0.35 * unit, extraTags: spin
            ) { out.append(ev) }
        }
        return out
    }

    /// R39: Parchment-ink dashed route trailing behind, ending in a bold `X` upon landing on the last syllable.
    private func emitTreasureMapDashes(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let xSlots = (ctx.isLastHop && ctx.limit >= 2) ? 1 : 0
        let dashCount = min(max(1, ctx.limit - xSlots), detail.isThin ? 3 : 5)
        let halfW = max(2.6 * unit, ctx.width * 1.05), halfH = max(0.95 * unit, ctx.width * 0.38)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<dashCount {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: dashCount)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let dash = Self.rotatedBox(center: p, halfW: halfW, halfH: halfH, angle: atan2(t.dy, t.dx))
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [dash],
                color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0
            ) { out.append(ev) }
        }
        if xSlots > 0, out.count < ctx.limit {
            let xCenter = hop.contactTo
            let arm = max(6.0 * unit, ctx.width * 2.2), thick = max(1.3 * unit, ctx.width * 0.5)
            let xMark = [
                Self.rotatedBox(center: xCenter, halfW: arm, halfH: thick, angle: .pi / 4),
                Self.rotatedBox(center: xCenter, halfW: arm, halfH: thick, angle: -.pi / 4),
            ]
            if let mark = landingMarkerEvent(
                hop: hop, layer: ctx.layer, contours: xMark,
                color: ctx.accent("#D93838"), opacity: ctx.opacity, blur: 0.2 * unit,
                lifeTags: { _ in
                    "\\fscx40\\fscy40\\t(0,110,\\fscx115\\fscy115)\\t(110,180,\\fscx100\\fscy100)"
                }
            ) { out.append(mark) }
        }
        return out
    }

    /// R40: Row of upright domino tiles tipping as the guide passes.
    private func emitFallingDominoes(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let count = min(ctx.limit, detail.isThin ? 3 : 4)
        let halfW = max(1.6 * unit, ctx.width * 0.62), halfH = max(4.6 * unit, ctx.width * 1.75)
        let tipAngle = hop.direction * -68.0
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: count)
            let p = hop.lowPathPoint(at: share, blend: 0.35)
            let tile = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (-halfW, 0), (halfW, 0), (halfW, halfH * 2), (-halfW, halfH * 2),
            ], hop: hop)
            let tip = "\\frz0\\t(0,150,\\frz\(Self.pixels(tipAngle)))"
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [tile],
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0, rotationPad: halfH * 2.0, extraTags: tip
            ) { out.append(ev) }
        }
        return out
    }

    /// R41: Soft looped wool thread unspooling loosely behind the guide.
    private func emitYarn(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let segCount = trailSegmentCount(for: hop, layersPerSegment: 1, limit: ctx.limit, preferred: 6)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 5
        let loopAmp = max(3.6 * unit, ctx.width * 1.55)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let pts = (0...subSteps).map { i -> CGPoint in
                let t = s0 + (s1 - s0) * Double(i) / Double(subSteps)
                let p = hop.point(at: t), tan = hop.tangent(at: t), n = hop.normal(at: t)
                let theta = t * 5.0 * .pi
                let alongOff = cos(theta) * loopAmp * 0.45 * sin(.pi * t)
                let normOff = sin(theta) * loopAmp * sin(.pi * t)
                return CGPoint(x: p.x + tan.dx * alongOff + n.dx * normOff, y: p.y + tan.dy * alongOff + n.dy * normOff)
            }
            let ribbon = Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.1 * unit, ctx.width * 0.46), count: pts.count))
            if let ev = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [ribbon],
                color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.5 * unit
            ) { out.append(ev) }
        }
        return out
    }

    /// R42: Neat dashed needlework seam stitching along behind the guide.
    private func emitRunningStitch(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let stitches = min(ctx.limit, detail.isThin ? 4 : 6)
        let halfW = max(2.2 * unit, ctx.width * 0.95), halfH = max(0.75 * unit, ctx.width * 0.30)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<stitches {
            let share = KaraokeGuideHopArc.stampShare(index: idx, count: stitches)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let box = Self.rotatedBox(center: p, halfW: halfW, halfH: halfH, angle: atan2(t.dy, t.dx))
            if let ev = trailingStampEvent(
                share: share, hop: hop, layer: ctx.layer, contours: [box],
                color: ctx.color, opacity: ctx.opacity * 0.95, blur: 0
            ) { out.append(ev) }
        }
        return out
    }

    /// R43: Textured wobbly multi-stroke wax crayon arc trailing behind the guide.
    private func emitCrayonScribble(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let steps = detail.isThin ? 9 : 14
        let strokes = min(ctx.limit, detail.isThin ? 2 : 3)
        let wobble = max(1.8 * unit, ctx.width * 0.72)
        let fullStrokes: [(pts: [CGPoint], widths: [Double])] = (0..<strokes).map { sIdx in
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let j = ctx.engine.sample(key: "crayon\(sIdx)", syllable: hop.hopIndex, particle: i, low: -wobble, high: wobble)
                return CGPoint(x: p.x + n.dx * j, y: p.y + n.dy * j)
            }
            let hws = (0...steps).map { i in
                max(0.8 * unit, ctx.width * ctx.engine.sample(key: "crayonW\(sIdx)", syllable: hop.hopIndex, particle: i, low: 0.25, high: 0.65))
            }
            return (pts, hws)
        }
        let segCount = trailSegmentCount(for: hop, layersPerSegment: strokes, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            for sIdx in 0..<strokes {
                guard out.count < ctx.limit else { break }
                let pts = KaraokeGuideTrailShapes.slicePolyline(fullStrokes[sIdx].pts, from: seg.sampleStart, to: seg.s1)
                guard pts.count >= 2 else { continue }
                let avgW = fullStrokes[sIdx].widths[min(fullStrokes[sIdx].widths.count - 1, Int((seg.s0 + seg.s1) * 0.5 * Double(steps)))]
                let hws = Array(repeating: avgW, count: pts.count)
                if let ev = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
                    color: ctx.color, opacity: ctx.opacity * (0.88 - Double(sIdx) * 0.16), blur: 0.45 * unit
                ) { out.append(ev) }
            }
        }
        return out
    }

    /// R44: Delicate dark wire draped with warm glowing micro-bulbs trailing behind the guide.
    private func emitFairyLights(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        let layers = min(ctx.limit, 3)
        let segCount = trailSegmentCount(for: hop, layersPerSegment: layers, limit: ctx.limit, preferred: 5)
        let segs = hop.trailSegments(maxCount: segCount, unit: unit)
        let subSteps = 4
        let bulbR = max(2.2 * unit, ctx.width * 0.85)
        var out: [KaraokeAnimatedEvent] = []
        for seg in segs {
            guard out.count < ctx.limit else { break }
            let s0 = seg.sampleStart, s1 = seg.s1
            let midP = hop.point(at: (seg.s0 + seg.s1) * 0.5)
            let halo = Self.discPoints(center: midP, radius: bulbR * 1.55, sides: 8)
            if let glow = trailingSegmentEvent(
                segment: seg, hop: hop, layer: ctx.layer, contours: [halo],
                color: ctx.color, opacity: ctx.opacity * 0.72, blur: min(3.5 * unit, ctx.width * 1.15)
            ) { out.append(glow) }
            if layers >= 2, out.count < ctx.limit {
                let pts = (0...subSteps).map { i in hop.point(at: s0 + (s1 - s0) * Double(i) / Double(subSteps)) }
                let wire = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.55 * unit, ctx.width * 0.18), count: pts.count))
                if let wEv = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [wire],
                    color: ctx.accent("#2B2832"), opacity: ctx.opacity * 0.82, blur: 0
                ) { out.append(wEv) }
            }
            if layers >= 3, out.count < ctx.limit {
                let core = Self.discPoints(center: midP, radius: max(1.1 * unit, bulbR * 0.65), sides: 8)
                if let cEv = trailingSegmentEvent(
                    segment: seg, hop: hop, layer: ctx.layer, contours: [core],
                    color: "&HFFFFFF&", opacity: min(1, ctx.opacity), blur: 0.4 * unit
                ) { out.append(cEv) }
            }
        }
        return out
    }
}
