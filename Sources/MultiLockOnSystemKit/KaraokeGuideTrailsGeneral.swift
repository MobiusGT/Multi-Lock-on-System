import CoreGraphics
import Foundation

// MARK: - 20g 44 General Bounce Guide Trails (R1–R44)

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
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let rx = max(2.2 * unit, ctx.width * 0.9), ry = max(5.5 * unit, ctx.width * 2.4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, min(durationCs, appear + 24)) else { continue }
            let lifeMs = (win.1 - win.0) * 10
            let contours = KaraokeGuideTrailShapes.ringContours(
                center: p, rx: rx, ry: ry, thickness: max(1.2 * unit, ctx.width * 0.55), angle: atan2(t.dy, t.dx)
            )
            let extra = "\\fscx72\\fscy72\\t(0,\(lifeMs),\\fscx155\\fscy155\\1a&HFF&)"
            if let ev = staticEvent(
                window: win, layer: ctx.layer, contours: contours,
                color: idx == 0 ? ctx.color : (idx.isMultiple(of: 2) ? ctx.color : "&HFFFFFF&"),
                opacity: ctx.opacity * (0.92 - Double(idx) * 0.1), blur: min(2.0 * unit, ctx.width * 0.5),
                fadeInMs: 15, fadeOutMs: 120, extraTags: extra
            ) { out.append(ev) }
        }
        return out
    }

    /// R3: Two intertwining glowing sine strands twisting along the hop path.
    private func emitDoubleHelix(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 24) else { return [] }
        let steps = detail.isThin ? 12 : 18
        let amp = max(4.2 * unit, ctx.width * 1.9)
        let hw = max(0.85 * unit, ctx.width * 0.36)
        func strand(_ phase: Double) -> [CGPoint] {
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let d = sin(t * 4.0 * .pi + phase) * amp * sin(.pi * t)
                return CGPoint(x: p.x + n.dx * d, y: p.y + n.dy * d)
            }
            return Self.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let a = staticEvent(
            window: win, layer: ctx.layer, contours: [strand(0)],
            color: ctx.color, opacity: ctx.opacity, blur: min(2.4 * unit, ctx.width * 0.6), fadeInMs: 35, fadeOutMs: 200
        ) { out.append(a) }
        if ctx.limit >= 2, let b = staticEvent(
            window: win, layer: ctx.layer, contours: [strand(.pi)],
            color: ctx.accent("#7CE8FF"), opacity: ctx.opacity * 0.88, blur: min(2.4 * unit, ctx.width * 0.6), fadeInMs: 40, fadeOutMs: 200
        ) { out.append(b) }
        if ctx.limit >= 3 {
            let rungs: [[CGPoint]] = [0.25, 0.50, 0.75].map { t in
                let p = hop.point(at: t), n = hop.normal(at: t)
                let d = amp * sin(.pi * t) * 0.85
                return KaraokeGuideTrailShapes.segmentRibbon(
                    from: CGPoint(x: p.x - n.dx * d, y: p.y - n.dy * d),
                    to: CGPoint(x: p.x + n.dx * d, y: p.y + n.dy * d), halfWidth: max(0.65 * unit, hw * 0.6)
                )
            }
            if let r = staticEvent(window: win, layer: ctx.layer, contours: rungs, color: "&HFFFFFF&", opacity: ctx.opacity * 0.65, blur: 0.6 * unit) {
                out.append(r)
            }
        }
        return out
    }

    /// R4: Twin wispy high-altitude vapor ribbons thinning and fading behind.
    private func emitContrail(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let sep = max(3.6 * unit, ctx.width * 1.45)
        let ribbons: [[CGPoint]] = [-1.0, 1.0].map { side in
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let spread = sep * (0.65 + 0.55 * (1 - t))
                return CGPoint(x: p.x + n.dx * side * spread, y: p.y + n.dy * side * spread)
            }
            let hws = (0...steps).map { i -> Double in
                let t = Double(i) / Double(steps)
                return max(0.75 * unit, ctx.width * (0.28 + 0.52 * sin(.pi * t)))
            }
            return Self.ribbonContour(pts, halfWidths: hws)
        }
        var out: [KaraokeAnimatedEvent] = []
        if let misty = staticEvent(
            window: win, layer: ctx.layer, contours: ribbons, color: ctx.color,
            opacity: ctx.opacity * 0.72, blur: min(5.0 * unit, ctx.width * 1.5), fadeInMs: 45, fadeOutMs: 260
        ) { out.append(misty) }
        if ctx.limit >= 2 {
            let thin: [[CGPoint]] = [-1.0, 1.0].map { side in
                let pts = (0...steps).map { i -> CGPoint in
                    let t = Double(i) / Double(steps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    let spread = sep * (0.65 + 0.55 * (1 - t))
                    return CGPoint(x: p.x + n.dx * side * spread, y: p.y + n.dy * side * spread)
                }
                return KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.55 * unit, ctx.width * 0.14), endHW: max(0.8 * unit, ctx.width * 0.24))
            }
            if let core = staticEvent(window: win, layer: ctx.layer, contours: thin, color: "&HFFFFFF&", opacity: ctx.opacity * 0.55, blur: 1.4 * unit, fadeInMs: 35, fadeOutMs: 220) {
                out.append(core)
            }
        }
        return out
    }

    /// R5: Paired dark rubber tread skid marks stamped along the grounded baseline.
    private func emitTireMarks(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let steps = detail.isThin ? 8 : 12
        let trackHalf = max(3.0 * unit, ctx.width * 1.2)
        let treadHW = max(1.0 * unit, ctx.width * 0.42)
        var contours: [[CGPoint]] = []
        for side in [-1.0, 1.0] {
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.lowPathPoint(at: t, blend: 0.28), n = hop.normal(at: t)
                return CGPoint(x: p.x + n.dx * side * trackHalf, y: p.y + n.dy * side * trackHalf)
            }
            contours.append(Self.ribbonContour(pts, halfWidths: Array(repeating: treadHW, count: pts.count)))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let tracks = staticEvent(window: win, layer: ctx.layer, contours: contours, color: ctx.color, opacity: ctx.opacity * 0.85, blur: 0.4 * unit, fadeInMs: 30, fadeOutMs: 220) {
            out.append(tracks)
        }
        if ctx.limit >= 2 {
            let count = detail.isThin ? 4 : 7
            var chevrons: [[CGPoint]] = []
            for idx in 1...count {
                let t = Double(idx) / Double(count + 1)
                let p = hop.lowPathPoint(at: t, blend: 0.28), tan = hop.tangent(at: t), n = hop.normal(at: t)
                let ang = atan2(tan.dy, tan.dx) + 0.45
                for side in [-1.0, 1.0] {
                    let c = CGPoint(x: p.x + n.dx * side * trackHalf, y: p.y + n.dy * side * trackHalf)
                    chevrons.append(Self.rotatedBox(center: c, halfW: max(0.7 * unit, treadHW * 0.45), halfH: treadHW * 1.15, angle: ang))
                }
            }
            if let chev = staticEvent(window: win, layer: ctx.layer, contours: chevrons, color: ctx.accent("#16181F"), opacity: ctx.opacity * 0.55, blur: 0) {
                out.append(chev)
            }
        }
        return out
    }

    /// R6: Solid glowing vertical ribbon wall standing behind the guide down to the baseline.
    private func emitLightWall(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 26) else { return [] }
        let steps = detail.isThin ? 8 : 12
        let topPts = (0...steps).map { hop.point(at: Double($0) / Double(steps)) }
        let wallDepth = max(10 * unit, ctx.width * 3.6)
        let u = hop.upVector
        let botPts = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let c = hop.contactPoint(at: t), top = topPts[i]
            // Ensure minimum wall thickness even on flat movements like baselineRoll.
            let dist = hypot(top.x - c.x, top.y - c.y)
            return dist > 4 * unit ? c : CGPoint(x: top.x - u.dx * wallDepth, y: top.y - u.dy * wallDepth)
        }
        let wallPoly = topPts + botPts.reversed()
        var out: [KaraokeAnimatedEvent] = []
        if let wall = staticEvent(
            window: win, layer: ctx.layer, contours: [wallPoly], color: ctx.color,
            opacity: ctx.opacity * 0.46, blur: min(3.2 * unit, ctx.width * 0.9), fadeInMs: 30, fadeOutMs: 200
        ) { out.append(wall) }
        if ctx.limit >= 2 {
            let rim = Self.ribbonContour(topPts, halfWidths: Array(repeating: max(1.0 * unit, ctx.width * 0.42), count: topPts.count))
            if let cap = staticEvent(window: win, layer: ctx.layer, contours: [rim], color: "&HFFFFFF&", opacity: min(1, ctx.opacity * 0.95), blur: 1.0 * unit, fadeInMs: 20, fadeOutMs: 180) {
                out.append(cap)
            }
        }
        return out
    }

    /// R7: Crisp staggered high-speed dashed tracer bars.
    private func emitBrokenTracerDashes(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 6)
        let halfH = max(0.95 * unit, ctx.width * 0.36)
        let sep = max(2.8 * unit, ctx.width * 1.15)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share), n = hop.normal(at: share)
            let side: Double = idx.isMultiple(of: 2) ? 1 : -1
            let halfW = max(3.2 * unit, ctx.width * (1.8 + 0.5 * Double(idx % 3)))
            let center = CGPoint(x: p.x + n.dx * side * sep * 0.55, y: p.y + n.dy * side * sep * 0.55)
            let bar = Self.rotatedBox(center: center, halfW: halfW, halfH: halfH, angle: atan2(t.dy, t.dx))
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 18) else { continue }
            let col = idx == 0 ? ctx.color : (idx.isMultiple(of: 3) ? "&HFFFFFF&" : ctx.color)
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [bar], color: col, opacity: ctx.opacity * (0.65 + 0.3 * share), blur: 0.6 * unit, fadeInMs: 15, fadeOutMs: 130) {
                out.append(ev)
            }
        }
        return out
    }

    /// R8: One stretched, curved hand-drawn motion-blur wedge snapping between hops.
    private func emitSmearFrame(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, min(durationCs, hop.endCs + 10)) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let pts = hop.sampledPoints(steps: steps)
        let hws = (0...steps).map { i -> Double in
            let t = Double(i) / Double(steps)
            return max(0.8 * unit, ctx.width * (0.25 + 2.15 * pow(t, 0.72) * (1.0 - 0.18 * t)))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let wedge = staticEvent(
            window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
            color: ctx.color, opacity: ctx.opacity * 0.78, blur: min(2.2 * unit, ctx.width * 0.65), fadeInMs: 10, fadeOutMs: 90
        ) { out.append(wedge) }
        if ctx.limit >= 2 {
            let streaks: [[CGPoint]] = [-0.52, 0.52].map { side in
                let sPts = (2...steps).map { i -> CGPoint in
                    let t = Double(i) / Double(steps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    return CGPoint(x: p.x + n.dx * side * hws[i] * 0.7, y: p.y + n.dy * side * hws[i] * 0.7)
                }
                return KaraokeGuideTrailShapes.taperedRibbon(sPts, startHW: max(0.5 * unit, ctx.width * 0.12), endHW: max(0.85 * unit, ctx.width * 0.28))
            }
            if let lines = staticEvent(window: win, layer: ctx.layer, contours: streaks, color: "&HFFFFFF&", opacity: ctx.opacity * 0.72, blur: 0.4 * unit, fadeInMs: 10, fadeOutMs: 80) {
                out.append(lines)
            }
        }
        return out
    }

    // MARK: Nature (R9–R17)

    /// R9: Crystalline pale-cyan ice ramp + frost glints forming beneath the arc.
    private func emitIceSlide(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let steps = detail.isThin ? 8 : 12
        let u = hop.upVector
        let offset = max(3.5 * unit, ctx.width * 1.2)
        let pts = (0...steps).map { i -> CGPoint in
            let p = hop.point(at: Double(i) / Double(steps))
            return CGPoint(x: p.x - u.dx * offset, y: p.y - u.dy * offset)
        }
        let hws = (0...steps).map { i -> Double in
            let t = Double(i) / Double(steps)
            return max(1.6 * unit, ctx.width * (0.75 + 0.65 * sin(.pi * t)))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let ramp = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)], color: ctx.color, opacity: ctx.opacity * 0.80, blur: 1.0 * unit, fadeInMs: 35, fadeOutMs: 220) {
            out.append(ramp)
        }
        if ctx.limit >= 2 {
            let sheen = KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.6 * unit, ctx.width * 0.2), endHW: max(0.9 * unit, ctx.width * 0.32))
            if let top = staticEvent(window: win, layer: ctx.layer, contours: [sheen], color: "&HFFFFFF&", opacity: ctx.opacity * 0.85, blur: 0.4 * unit, fadeInMs: 25, fadeOutMs: 200) {
                out.append(top)
            }
        }
        if ctx.limit >= 3 {
            let glints: [[CGPoint]] = [0.22, 0.52, 0.80].map { t in
                let p = hop.point(at: t)
                return KaraokeGuideTrailShapes.starPoints(center: CGPoint(x: p.x - u.dx * offset * 0.5, y: p.y - u.dy * offset * 0.5), outerR: max(3.2 * unit, ctx.width * 1.2), innerR: max(0.9 * unit, ctx.width * 0.35), points: 4)
            }
            if let frost = staticEvent(window: win, layer: ctx.layer, contours: glints, color: "&HFFFFFF&", opacity: ctx.opacity * 0.9, blur: 0.6 * unit, fadeInMs: 30, fadeOutMs: 180) {
                out.append(frost)
            }
        }
        return out
    }

    /// R10: Curling green vine unfurling behind with tiny blooming blossoms.
    private func emitGrowingVineWithFlowers(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 10 : 16
        let waveAmp = max(2.8 * unit, ctx.width * 1.15)
        let pts = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let curl = sin(t * 3.0 * .pi + Double(hop.hopIndex)) * waveAmp * sin(.pi * t)
            return CGPoint(x: p.x + n.dx * curl, y: p.y + n.dy * curl)
        }
        var out: [KaraokeAnimatedEvent] = []
        let vine = KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.9 * unit, ctx.width * 0.45), endHW: max(0.7 * unit, ctx.width * 0.26))
        if let stalk = staticEvent(window: win, layer: ctx.layer, contours: [vine], color: ctx.color, opacity: ctx.opacity, blur: 0.3 * unit, fadeInMs: 40, fadeOutMs: 220) {
            out.append(stalk)
        }
        let flowerSlots = min(max(0, ctx.limit - out.count), detail.isThin ? 2 : 3)
        let flowerColors = [ctx.accent("#FFB7D5"), ctx.accent("#FFE67A"), ctx.accent("#FFA8B8")]
        for idx in 0..<flowerSlots {
            let share = Double(idx + 1) / Double(flowerSlots + 1)
            let p = hop.point(at: share), n = hop.normal(at: share)
            let side = idx.isMultiple(of: 2) ? 1.0 : -1.0
            let center = CGPoint(x: p.x + n.dx * side * (waveAmp * 0.9), y: p.y + n.dy * side * (waveAmp * 0.9))
            let appear = hop.startCs + Int(Double(span) * share)
            guard let bWin = clampWindow(appear, hop.endCs + 32) else { continue }
            let r = max(3.0 * unit, ctx.width * 1.15)
            let rot = ctx.engine.sample(key: "vineFlower", syllable: hop.hopIndex, particle: idx, low: 0, high: 1.2)
            let contours = KaraokeGuideTrailShapes.blossomContours(center: center, radius: r, petals: 5, angle: rot)
            let col = flowerColors[(hop.hopIndex + idx) % flowerColors.count]
            let pop = "\\fscx30\\fscy30\\t(0,120,\\fscx100\\fscy100)"
            if let ev = staticEvent(window: bWin, layer: ctx.layer, contours: contours, color: col, opacity: ctx.opacity, blur: 0.2 * unit, fadeInMs: 20, fadeOutMs: 200, extraTags: pop) {
                out.append(ev)
            }
        }
        return out
    }

    /// R11: Glowing molten fissure line splitting beneath the path with ember sparks.
    private func emitLavaCrack(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let segs = detail.isThin ? 7 : 10
        let jag = max(3.4 * unit, ctx.width * 1.4)
        let pts = (0...segs).map { i -> CGPoint in
            let t = Double(i) / Double(segs)
            let p = hop.lowPathPoint(at: t, blend: 0.30), n = hop.normal(at: t)
            let jitter = (i == 0 || i == segs) ? 0 : ctx.engine.sample(key: "lavaJag", syllable: hop.hopIndex, particle: i, low: -jag, high: jag)
            return CGPoint(x: p.x + n.dx * jitter, y: p.y + n.dy * jitter)
        }
        var out: [KaraokeAnimatedEvent] = []
        let glowRibbon = Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.6 * unit, ctx.width * 0.75), count: pts.count))
        if let fissure = staticEvent(window: win, layer: ctx.layer, contours: [glowRibbon], color: ctx.color, opacity: ctx.opacity, blur: min(3.0 * unit, ctx.width * 0.9), fadeInMs: 30, fadeOutMs: 220) {
            out.append(fissure)
        }
        if ctx.limit >= 2 {
            let coreRibbon = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.75 * unit, ctx.width * 0.28), count: pts.count))
            if let molten = staticEvent(window: win, layer: ctx.layer, contours: [coreRibbon], color: ctx.accent("#FFF08A"), opacity: min(1, ctx.opacity), blur: 0.5 * unit, fadeInMs: 20, fadeOutMs: 200) {
                out.append(molten)
            }
        }
        let embers = min(max(0, ctx.limit - out.count), detail.isThin ? 1 : 3)
        for idx in 0..<embers {
            let share = Double(idx + 1) / Double(embers + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.32)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let eWin = clampWindow(appear, min(durationCs, appear + 24)) else { continue }
            let upShift = ctx.engine.sample(key: "lavaUp", syllable: hop.hopIndex, particle: idx, low: 8 * unit, high: 18 * unit)
            let drift = hop.offsetVector(along: ctx.engine.sample(key: "lavaAlong", syllable: hop.hopIndex, particle: idx, low: -4 * unit, high: 4 * unit), up: upShift)
            let spark = KaraokeGuideTrailShapes.diamondPoints(center: p, halfW: max(1.4 * unit, ctx.width * 0.5), halfH: max(2.2 * unit, ctx.width * 0.8))
            if let ev = movingEvent(window: eWin, layer: ctx.layer, contours: [spark], drift: drift, color: ctx.accent("#FFBA42"), opacity: ctx.opacity, blur: 0.8 * unit, fadeInMs: 15, fadeOutMs: 160) {
                out.append(ev)
            }
        }
        return out
    }

    /// R12: Warm ochre dust clouds kicking up at every landing and hop.
    private func emitSandPlume(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx) / Double(max(1, count))
            let p = hop.lowPathPoint(at: share, blend: idx == 0 ? 0.15 : 0.55)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, min(durationCs, appear + 28)) else { continue }
            let r = max(3.0 * unit, ctx.width * ctx.engine.sample(key: "sandR", syllable: hop.hopIndex, particle: idx, low: 1.0, high: 1.65))
            let puffs = [
                Self.discPoints(center: p, radius: r, sides: 8),
                Self.discPoints(center: CGPoint(x: p.x + r * 0.65, y: p.y - r * 0.2), radius: r * 0.72, sides: 8),
                Self.discPoints(center: CGPoint(x: p.x - r * 0.55, y: p.y - r * 0.15), radius: r * 0.65, sides: 8),
            ]
            let drift = hop.offsetVector(along: -6 * unit, up: 7 * unit + Double(idx) * unit)
            let lifeMs = (win.1 - win.0) * 10
            let expand = "\\fscx75\\fscy75\\t(0,\(lifeMs),\\fscx140\\fscy140)"
            if let ev = movingEvent(
                window: win, layer: ctx.layer, contours: puffs, drift: drift,
                color: ctx.color, opacity: ctx.opacity * 0.76, blur: min(4.0 * unit, ctx.width * 1.15),
                fadeInMs: 25, fadeOutMs: 190, extraTags: expand
            ) { out.append(ev) }
        }
        return out
    }

    /// R13: Flowing translucent twilight band packed with twinkling star motes.
    private func emitRiverOfStars(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let pts = hop.sampledPoints(steps: steps)
        let hws = (0...steps).map { i -> Double in
            let t = Double(i) / Double(steps)
            return max(3.0 * unit, ctx.width * (1.2 + 1.1 * sin(.pi * t)))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let band = staticEvent(
            window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)],
            color: ctx.color, opacity: ctx.opacity * 0.52, blur: min(4.5 * unit, ctx.width * 1.4), fadeInMs: 45, fadeOutMs: 240
        ) { out.append(band) }
        let stars = min(max(0, ctx.limit - out.count), detail.isThin ? 2 : 5)
        for idx in 0..<stars {
            let share = Double(idx + 1) / Double(stars + 1)
            let p = hop.point(at: share), n = hop.normal(at: share)
            let spread = ctx.engine.sample(key: "starRiverOff", syllable: hop.hopIndex, particle: idx, low: -ctx.width * 1.5, high: ctx.width * 1.5)
            let center = CGPoint(x: p.x + n.dx * spread, y: p.y + n.dy * spread)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let sWin = clampWindow(appear, hop.endCs + 30) else { continue }
            let r = max(2.2 * unit, ctx.width * ctx.engine.sample(key: "starRiverR", syllable: hop.hopIndex, particle: idx, low: 0.7, high: 1.35))
            let contour = KaraokeGuideTrailShapes.starPoints(center: center, outerR: r, innerR: r * 0.34, points: 4)
            let col = idx.isMultiple(of: 2) ? "&HFFFFFF&" : ctx.accent("#FFE985")
            let twinkle = "\\t(0,120,\\fscx125\\fscy125)\\t(120,240,\\fscx80\\fscy80)"
            if let ev = staticEvent(window: sWin, layer: ctx.layer, contours: [contour], color: col, opacity: ctx.opacity, blur: 0.5 * unit, fadeInMs: 20, fadeOutMs: 180, extraTags: twinkle) {
                out.append(ev)
            }
        }
        return out
    }

    /// R14: Braided cord with a crackling spark head sizzling along the arc.
    private func emitBurningFuse(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        guard let win = clampWindow(hop.startCs, hop.endCs + 24) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let pts = hop.sampledPoints(steps: steps)
        let cordHW = max(1.0 * unit, ctx.width * 0.44)
        var out: [KaraokeAnimatedEvent] = []
        if let cord = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: Array(repeating: cordHW, count: pts.count))], color: ctx.color, opacity: ctx.opacity * 0.88, blur: 0.2 * unit, fadeInMs: 25, fadeOutMs: 180) {
            out.append(cord)
        }
        let sparks = min(max(0, ctx.limit - out.count), detail.isThin ? 2 : 4)
        for idx in 0..<sparks {
            let share = Double(idx + 1) / Double(sparks + 1)
            let p = hop.point(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let sWin = clampWindow(appear, min(durationCs, appear + 16)) else { continue }
            let r = max(3.5 * unit, ctx.width * 1.45)
            let rot = ctx.engine.sample(key: "fuseRot", syllable: hop.hopIndex, particle: idx, low: 0, high: 1.5)
            let burst = KaraokeGuideTrailShapes.starPoints(center: p, outerR: r, innerR: r * 0.30, points: 6, angle: rot)
            let col = idx.isMultiple(of: 2) ? ctx.accent("#FFF176") : ctx.accent("#FF7B29")
            let drift = hop.offsetVector(along: -3 * unit, up: 4 * unit)
            if let ev = movingEvent(window: sWin, layer: ctx.layer, contours: [burst], drift: drift, color: col, opacity: min(1, ctx.opacity), blur: 1.1 * unit, fadeInMs: 10, fadeOutMs: 110) {
                out.append(ev)
            }
        }
        return out
    }

    /// R15: Soft indented white-blue footprints/imprints fading in snow.
    private func emitSnowPrints(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        let rx = max(2.6 * unit, ctx.width * 1.05), ry = max(1.6 * unit, ctx.width * 0.62)
        let sep = max(2.4 * unit, ctx.width * 0.95)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.32), tan = hop.tangent(at: share), n = hop.normal(at: share)
            let side: Double = (hop.hopIndex + idx).isMultiple(of: 2) ? 1 : -1
            let center = CGPoint(x: p.x + n.dx * side * sep, y: p.y + n.dy * side * sep)
            let ang = atan2(tan.dy, tan.dx)
            let sole = KaraokeGuideTrailShapes.ellipsePoints(center: center, rx: rx, ry: ry, angle: ang, sides: 10)
            let heel = KaraokeGuideTrailShapes.ellipsePoints(center: CGPoint(x: center.x - tan.dx * rx * 1.1, y: center.y - tan.dy * rx * 1.1), rx: rx * 0.58, ry: ry * 0.78, angle: ang, sides: 8)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 32) else { continue }
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [sole, heel], color: ctx.color, opacity: ctx.opacity * 0.85, blur: 1.2 * unit, fadeInMs: 25, fadeOutMs: 240) {
                out.append(ev)
            }
        }
        return out
    }

    /// R16: Layered green grass blades leaning outward as the guide passes.
    private func emitTallGrassParting(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        let bladeH = max(9 * unit, ctx.width * 3.4), bladeW = max(1.2 * unit, ctx.width * 0.45)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let base = hop.lowPathPoint(at: share, blend: 0.30)
            let side: Double = idx.isMultiple(of: 2) ? -1 : 1
            let lean = ctx.engine.sample(key: "grassLean", syllable: hop.hopIndex, particle: idx, low: 14, high: 28) * side
            let blade1 = KaraokeGuideTrailShapes.alongUpPolygon(center: base, points: [
                (-bladeW, 0), (bladeW, 0), (bladeW * 0.2 + side * bladeH * 0.3, bladeH),
            ], hop: hop)
            let blade2 = KaraokeGuideTrailShapes.alongUpPolygon(center: base, points: [
                (bladeW * 0.6, 0), (bladeW * 2.0, 0), (bladeW * 1.6 - side * bladeH * 0.25, bladeH * 0.78),
            ], hop: hop)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 28) else { continue }
            let sway = "\\frz0\\t(0,160,\\frz\(Self.pixels(lean)))"
            let col = idx == 0 ? ctx.color : (idx.isMultiple(of: 2) ? ctx.color : ctx.accent("#7BD66A"))
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [blade1, blade2], color: col, opacity: ctx.opacity * 0.9, blur: 0.2 * unit, fadeInMs: 25, fadeOutMs: 200, extraTags: sway) {
                out.append(ev)
            }
        }
        return out
    }

    /// R17: Velvety moss patches with tiny capped mushrooms sprouting on landings.
    private func emitMossAndMushrooms(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        guard let win = clampWindow(hop.startCs, hop.endCs + 34) else { return [] }
        let steps = detail.isThin ? 8 : 12
        let pts = (0...steps).map { hop.lowPathPoint(at: Double($0) / Double(steps), blend: 0.28) }
        let hws = (0...steps).map { i -> Double in
            let t = Double(i) / Double(steps)
            return max(1.6 * unit, ctx.width * (0.65 + 0.55 * abs(sin(t * 3 * .pi))))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let moss = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)], color: ctx.color, opacity: ctx.opacity * 0.85, blur: 0.8 * unit, fadeInMs: 40, fadeOutMs: 240) {
            out.append(moss)
        }
        let shrooms = min(max(0, (ctx.limit - out.count) / 2), detail.isThin ? 1 : 2)
        for idx in 0..<shrooms {
            let share = shrooms == 1 ? 0.5 : (idx == 0 ? 0.25 : 0.78)
            let base = hop.lowPathPoint(at: share, blend: 0.28)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let mWin = clampWindow(appear, hop.endCs + 34) else { continue }
            let sz = max(5.2 * unit, ctx.width * ctx.engine.sample(key: "shroomSz", syllable: hop.hopIndex, particle: idx, low: 1.5, high: 2.1))
            let parts = KaraokeGuideTrailShapes.mushroomContours(base: base, size: sz, hop: hop)
            let sprout = "\(hop.stretch(along: 100, up: 25))\\t(0,140,\(hop.stretch(along: 100, up: 100)))"
            if let stem = staticEvent(window: mWin, layer: ctx.layer, contours: [parts.stem], color: ctx.accent("#F4ECD8"), opacity: ctx.opacity, blur: 0, fadeInMs: 20, fadeOutMs: 200, extraTags: sprout) {
                out.append(stem)
            }
            if out.count < ctx.limit, let cap = staticEvent(window: mWin, layer: ctx.layer, contours: [parts.cap], color: ctx.accent("#E85D4A"), opacity: ctx.opacity, blur: 0.2 * unit, fadeInMs: 20, fadeOutMs: 200, extraTags: sprout) {
                out.append(cap)
            }
        }
        return out
    }

    // MARK: Japanese (R18–R25)

    /// R18: Continuous taut crimson thread tied from the first syllable through the guide to the last.
    private func emitRedThread(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let firstAnchor = ctx.hops.first?.contactFrom, let lastAnchor = ctx.hops.last?.contactTo else { return [] }
        let steps = detail.isThin ? 6 : 10
        let hw = max(0.85 * unit, ctx.width * 0.34)
        var out: [KaraokeAnimatedEvent] = []
        // Drawn continuously from the line's first anchor through the current hop curve toward the final anchor.
        let lineEnd = min(durationCs, (ctx.hops.last?.endCs ?? hop.endCs) + 28)
        if ctx.isFirstHop, let fullWin = clampWindow(hop.startCs, lineEnd) {
            var spine: [CGPoint] = [firstAnchor]
            for h in ctx.hops {
                spine.append(h.point(at: 0.5))
                spine.append(h.contactTo)
            }
            if spine.last != lastAnchor { spine.append(lastAnchor) }
            let baseThread = Self.ribbonContour(spine, halfWidths: Array(repeating: hw * 0.72, count: spine.count))
            if let ev = staticEvent(window: fullWin, layer: ctx.layer, contours: [baseThread], color: ctx.color, opacity: ctx.opacity * 0.62, blur: 0.4 * unit, fadeInMs: 40, fadeOutMs: 220) {
                out.append(ev)
            }
        }
        // Taut active crimson thread drawn along this hop's live path + fate knot loop at landing.
        if out.count < ctx.limit, let win = clampWindow(hop.startCs, hop.endCs + 26) {
            let pts = hop.sampledPoints(steps: steps)
            let thread = Self.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))
            let knot = KaraokeGuideTrailShapes.ringContours(center: hop.contactTo, rx: max(2.2 * unit, ctx.width * 0.85), ry: max(2.2 * unit, ctx.width * 0.85), thickness: hw * 1.4)
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [thread] + knot, color: ctx.color, opacity: ctx.opacity, blur: 0.5 * unit, fadeInMs: 25, fadeOutMs: 200) {
                out.append(ev)
            }
        }
        return out
    }

    /// R19: Strung wooden/jade orb beads trailing in a smooth catenary curve.
    private func emitPrayerBeads(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 28) else { return [] }
        let count = detail.isThin ? 4 : 6
        let beadR = max(2.4 * unit, ctx.width * 0.92)
        let u = hop.upVector
        let centers = (0...count).map { i -> CGPoint in
            let t = Double(i) / Double(count)
            let p = hop.point(at: t)
            let sag = sin(.pi * t) * 4.5 * unit
            return CGPoint(x: p.x - u.dx * sag, y: p.y - u.dy * sag)
        }
        var out: [KaraokeAnimatedEvent] = []
        let beads = centers.map { Self.discPoints(center: $0, radius: beadR, sides: 10) }
        if let ev = staticEvent(window: win, layer: ctx.layer, contours: beads, color: ctx.color, opacity: ctx.opacity, blur: 0.2 * unit, fadeInMs: 35, fadeOutMs: 210) {
            out.append(ev)
        }
        if ctx.limit >= 2 {
            let cord = Self.ribbonContour(centers, halfWidths: Array(repeating: max(0.6 * unit, ctx.width * 0.2), count: centers.count))
            let glints = centers.map { Self.discPoints(center: CGPoint(x: $0.x - beadR * 0.25, y: $0.y - beadR * 0.25), radius: max(0.8 * unit, beadR * 0.26), sides: 6) }
            if let spec = staticEvent(window: win, layer: ctx.layer, contours: [cord] + glints, color: ctx.accent("#E6FFF2"), opacity: ctx.opacity * 0.72, blur: 0.2 * unit) {
                out.append(spec)
            }
        }
        return out
    }

    /// R20: Twisted *shimenawa* rope with zigzag white *shide* paper streamers.
    private func emitSacredRopePaperStreamers(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let amp = max(1.6 * unit, ctx.width * 0.55)
        let ropeContours: [[CGPoint]] = [0.0, .pi].map { phase in
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let d = sin(t * 5.0 * .pi + phase) * amp
                return CGPoint(x: p.x + n.dx * d, y: p.y + n.dy * d)
            }
            return Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.1 * unit, ctx.width * 0.45), count: pts.count))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let rope = staticEvent(window: win, layer: ctx.layer, contours: ropeContours, color: ctx.color, opacity: ctx.opacity, blur: 0.2 * unit, fadeInMs: 35, fadeOutMs: 220) {
            out.append(rope)
        }
        if ctx.limit >= 2 {
            let shideShares = detail.isThin ? [0.35, 0.70] : [0.25, 0.52, 0.78]
            let sz = max(5.5 * unit, ctx.width * 1.9)
            let shides = shideShares.map { KaraokeGuideTrailShapes.shideContour(top: hop.point(at: $0), size: sz, hop: hop) }
            if let paper = staticEvent(window: win, layer: ctx.layer, contours: shides, color: "&HFFFFFF&", opacity: min(1, ctx.opacity * 0.95), blur: 0, fadeInMs: 40, fadeOutMs: 220) {
                out.append(paper)
            }
        }
        return out
    }

    /// R21: Festive wire strung with glowing miniature paper lanterns.
    private func emitLanternString(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let pts = hop.sampledPoints(steps: 10)
        let u = hop.upVector
        let lanternR = max(3.6 * unit, ctx.width * 1.35)
        let shares = detail.isThin ? [0.35, 0.70] : [0.25, 0.50, 0.75]
        let centers = shares.map { t -> CGPoint in
            let p = hop.point(at: t)
            return CGPoint(x: p.x - u.dx * lanternR * 1.15, y: p.y - u.dy * lanternR * 1.15)
        }
        let bodies = centers.map { KaraokeGuideTrailShapes.lanternContours(center: $0, radius: lanternR, hop: hop).body }
        var out: [KaraokeAnimatedEvent] = []
        if let glow = staticEvent(window: win, layer: ctx.layer, contours: bodies, color: ctx.color, opacity: ctx.opacity, blur: min(2.0 * unit, ctx.width * 0.6), fadeInMs: 35, fadeOutMs: 220) {
            out.append(glow)
        }
        if ctx.limit >= 2 {
            let wire = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.65 * unit, ctx.width * 0.22), count: pts.count))
            let caps = centers.flatMap { KaraokeGuideTrailShapes.lanternContours(center: $0, radius: lanternR, hop: hop).caps }
            if let frame = staticEvent(window: win, layer: ctx.layer, contours: [wire] + caps, color: ctx.accent("#221E24"), opacity: ctx.opacity * 0.9, blur: 0) {
                out.append(frame)
            }
        }
        return out
    }

    /// R22: Soft warm square lanterns drifting gently along the baseline.
    private func emitFloatingRiverLanterns(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 3)
        let sz = max(4.2 * unit, ctx.width * 1.5)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.34)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 34) else { continue }
            let box = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (-sz * 0.72, 0), (sz * 0.72, 0), (sz * 0.65, sz * 1.15), (-sz * 0.65, sz * 1.15),
            ], hop: hop)
            let drift = hop.offsetVector(along: 5.5 * unit, up: 0)
            if let ev = movingEvent(window: win, layer: ctx.layer, contours: [box], drift: drift, color: ctx.color, opacity: ctx.opacity * 0.88, blur: min(2.4 * unit, ctx.width * 0.7), fadeInMs: 40, fadeOutMs: 240) {
                out.append(ev)
            }
        }
        return out
    }

    /// R23: Colorful miniature *koinobori* windsocks fluttering in the wake.
    private func emitCarpStreamers(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 3)
        let len = max(8.5 * unit, ctx.width * 3.1)
        let palette = [ctx.color, ctx.accent("#3B8BFF"), ctx.accent("#FFB833")]
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 28) else { continue }
            let ang = atan2(t.dy, t.dx)
            let parts = KaraokeGuideTrailShapes.koinoboriContours(center: p, length: len, angle: ang)
            let col = idx == 0 ? ctx.color : palette[(hop.hopIndex + idx) % palette.count]
            let flutter = "\\t(0,140,\\fscy88)\\t(140,280,\\fscy108)"
            let drift = hop.offsetVector(along: 4 * unit, up: 2 * unit)
            if let ev = movingEvent(window: win, layer: ctx.layer, contours: [parts.body, parts.tail], drift: drift, color: col, opacity: ctx.opacity * 0.92, blur: 0.2 * unit, fadeInMs: 25, fadeOutMs: 200, extraTags: flutter) {
                out.append(ev)
            }
        }
        return out
    }

    /// R24: Stylized `\p1` vector kana-inspired brush strokes drifting downward (100% font-portability safe).
    private func emitFallingKana(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let sz = max(6.8 * unit, ctx.width * 2.4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, min(durationCs, appear + 30)) else { continue }
            let variant = ctx.engine.variantIndex(key: "fallingKana", count: 6, syllable: hop.hopIndex, particle: idx)
            let baseAngle = hop.isVertical ? (.pi / 2) : 0.0
            let tilt = ctx.engine.sample(key: "kanaTilt", syllable: hop.hopIndex, particle: idx, low: -0.22, high: 0.22)
            let glyph = KaraokeGuideTrailShapes.vectorKanaGlyphContours(variant: variant, center: p, size: sz, angle: baseAngle + tilt)
            let drift = hop.offsetVector(along: -2.5 * unit, up: -14 * unit)
            let lifeMs = (win.1 - win.0) * 10
            let spin = "\\frz0\\t(0,\(lifeMs),\\frz\(Self.pixels(tilt * 45)))"
            if let ev = movingEvent(window: win, layer: ctx.layer, contours: glyph, drift: drift, color: ctx.color, opacity: ctx.opacity * 0.9, blur: 0.25 * unit, fadeInMs: 20, fadeOutMs: 200, extraTags: spin) {
                out.append(ev)
            }
        }
        return out
    }

    /// R25: Paired two-tooth *geta* wooden sandal imprint stamps along the line.
    private func emitWoodenSandalPrints(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 4)
        let toothW = max(1.1 * unit, ctx.width * 0.42), toothH = max(3.0 * unit, ctx.width * 1.15)
        let toothGap = max(2.4 * unit, ctx.width * 0.92), stepSep = max(2.6 * unit, ctx.width * 1.0)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.34), tan = hop.tangent(at: share), n = hop.normal(at: share)
            let side: Double = (hop.hopIndex + idx).isMultiple(of: 2) ? 1 : -1
            let c = CGPoint(x: p.x + n.dx * side * stepSep, y: p.y + n.dy * side * stepSep)
            let ang = atan2(tan.dy, tan.dx)
            let front = Self.rotatedBox(center: CGPoint(x: c.x + tan.dx * toothGap, y: c.y + tan.dy * toothGap), halfW: toothW, halfH: toothH, angle: ang)
            let back = Self.rotatedBox(center: CGPoint(x: c.x - tan.dx * toothGap, y: c.y - tan.dy * toothGap), halfW: toothW, halfH: toothH, angle: ang)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 32) else { continue }
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [front, back], color: ctx.color, opacity: ctx.opacity * 0.88, blur: 0, fadeInMs: 20, fadeOutMs: 220) {
                out.append(ev)
            }
        }
        return out
    }

    // MARK: Magic & Gothic (R26–R30)

    /// R26: Glowing geometric arcane sigil discs flaring under each landing.
    private func emitRuneSteppingPlates(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 3)
        let rx = max(6.5 * unit, ctx.width * 2.4), ry = max(3.0 * unit, ctx.width * 1.1)
        let baseAngle = hop.isVertical ? (.pi / 2) : 0.0
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx) / Double(max(1, count))
            let p = hop.lowPathPoint(at: share, blend: idx == 0 ? 0.25 : 0.65)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 28) else { continue }
            let ring = KaraokeGuideTrailShapes.ringContours(center: p, rx: rx, ry: ry, thickness: max(0.9 * unit, ctx.width * 0.35), angle: baseAngle)
            let sigil = KaraokeGuideTrailShapes.diamondPoints(center: p, halfW: rx * 0.72, halfH: ry * 0.72, angle: baseAngle)
            let flare = "\\fscx70\\fscy70\\t(0,120,\\fscx112\\fscy112)"
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: ring + [sigil], color: ctx.color, opacity: ctx.opacity * 0.92, blur: min(2.0 * unit, ctx.width * 0.6), fadeInMs: 20, fadeOutMs: 200, extraTags: flare) {
                out.append(ev)
            }
        }
        return out
    }

    /// R27: Wide flowing satin ribbon twisting in smooth S-curves.
    private func emitGymnastRibbon(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let steps = detail.isThin ? 12 : 18
        let swirl = max(4.2 * unit, ctx.width * 1.8)
        let pts = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let sCurve = sin(t * 2.5 * .pi + Double(hop.hopIndex)) * swirl * sin(.pi * t)
            return CGPoint(x: p.x + n.dx * sCurve, y: p.y + n.dy * sCurve)
        }
        let hws = (0...steps).map { i -> Double in
            let t = Double(i) / Double(steps)
            return max(0.8 * unit, ctx.width * (0.35 + 1.35 * abs(cos(t * 2.5 * .pi))))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let satin = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)], color: ctx.color, opacity: ctx.opacity * 0.88, blur: 0.7 * unit, fadeInMs: 35, fadeOutMs: 220) {
            out.append(satin)
        }
        if ctx.limit >= 2 {
            let edge = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.6 * unit, ctx.width * 0.2), count: pts.count))
            if let sheen = staticEvent(window: win, layer: ctx.layer, contours: [edge], color: "&HFFFFFF&", opacity: ctx.opacity * 0.65, blur: 0.4 * unit, fadeInMs: 30, fadeOutMs: 200) {
                out.append(sheen)
            }
        }
        return out
    }

    /// R28: Arcing dial ticks and tiny Roman/hand notches marking each hop.
    private func emitClockTicks(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 28) else { return [] }
        let tickCount = detail.isThin ? 5 : 9
        var ticks: [[CGPoint]] = []
        for idx in 0..<tickCount {
            let share = Double(idx + 1) / Double(tickCount + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let major = idx.isMultiple(of: 3)
            let halfW = max(0.7 * unit, ctx.width * (major ? 0.34 : 0.22))
            let halfH = max(2.2 * unit, ctx.width * (major ? 1.45 : 0.85))
            ticks.append(Self.rotatedBox(center: p, halfW: halfW, halfH: halfH, angle: atan2(t.dy, t.dx)))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let dial = staticEvent(window: win, layer: ctx.layer, contours: ticks, color: ctx.color, opacity: ctx.opacity, blur: 0.2 * unit, fadeInMs: 30, fadeOutMs: 200) {
            out.append(dial)
        }
        if ctx.limit >= 2 {
            let r = max(4.8 * unit, ctx.width * 1.8)
            let center = hop.point(at: 0.5)
            let hand = KaraokeGuideTrailShapes.segmentRibbon(from: center, to: CGPoint(x: center.x + r, y: center.y), halfWidth: max(0.65 * unit, ctx.width * 0.22))
            let lifeMs = (win.1 - win.0) * 10
            // 20n: it turns around the middle of the dial and not around its own.
            let sweep = "\\org(\(Self.pixels(center.x)),\(Self.pixels(center.y)))\\frz0\\t(0,\(lifeMs),\\frz-180)"
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [hand], color: "&HFFFFFF&", opacity: ctx.opacity * 0.9, blur: 0.3 * unit, fadeInMs: 20, fadeOutMs: 180, extraTags: sweep) {
                out.append(ev)
            }
        }
        return out
    }

    /// R29: Delicate shimmering silver web strands linking consecutive landing points.
    private func emitSpiderSilk(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 8 : 12
        let hw = max(0.65 * unit, ctx.width * 0.24)
        let arcPts = hop.sampledPoints(steps: steps)
        let u = hop.upVector
        let catPts = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let base = hop.contactPoint(at: t)
            let sag = sin(.pi * t) * 5.0 * unit
            return CGPoint(x: base.x - u.dx * sag, y: base.y - u.dy * sag)
        }
        var strands: [[CGPoint]] = [
            Self.ribbonContour(arcPts, halfWidths: Array(repeating: hw, count: arcPts.count)),
            Self.ribbonContour(catPts, halfWidths: Array(repeating: hw * 0.85, count: catPts.count)),
        ]
        for t in [0.25, 0.50, 0.75] {
            strands.append(KaraokeGuideTrailShapes.segmentRibbon(from: hop.point(at: t), to: hop.contactPoint(at: t), halfWidth: hw * 0.75))
        }
        guard let ev = staticEvent(window: win, layer: ctx.layer, contours: strands, color: ctx.color, opacity: ctx.opacity * 0.85, blur: 0.6 * unit, fadeInMs: 35, fadeOutMs: 240) else { return [] }
        return [ev]
    }

    /// R30: Inky black tendrils dripping softly downward from the path.
    private func emitDrippingShadow(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let pts = hop.sampledPoints(steps: detail.isThin ? 8 : 12)
        var out: [KaraokeAnimatedEvent] = []
        let ribbon = Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.3 * unit, ctx.width * 0.55), count: pts.count))
        if let ink = staticEvent(window: win, layer: ctx.layer, contours: [ribbon], color: ctx.color, opacity: ctx.opacity * 0.9, blur: 1.2 * unit, fadeInMs: 30, fadeOutMs: 220) {
            out.append(ink)
        }
        let drops = min(max(0, ctx.limit - out.count), detail.isThin ? 2 : 4)
        for idx in 0..<drops {
            let share = Double(idx + 1) / Double(drops + 1)
            let p = hop.point(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let dWin = clampWindow(appear, min(durationCs, appear + 28)) else { continue }
            let len = max(5.5 * unit, ctx.width * ctx.engine.sample(key: "dripLen", syllable: hop.hopIndex, particle: idx, low: 1.6, high: 2.6))
            let drop = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (0, 0), (len * 0.24, -len * 0.68), (0, -len), (-len * 0.24, -len * 0.68),
            ], hop: hop)
            let drift = hop.offsetVector(along: 0, up: -10 * unit)
            let lifeMs = (dWin.1 - dWin.0) * 10
            let stretch = "\(hop.stretch(along: 100, up: 75))\\t(0,\(lifeMs),\(hop.stretch(along: 85, up: 135)))"
            if let ev = movingEvent(window: dWin, layer: ctx.layer, contours: [drop], drift: drift, color: ctx.color, opacity: ctx.opacity * 0.85, blur: 0.9 * unit, fadeInMs: 20, fadeOutMs: 200, extraTags: stretch) {
                out.append(ev)
            }
        }
        return out
    }

    // MARK: Mecha & Cyber (R31–R36)

    /// R31: Orthogonal 45°/90° PCB copper traces with glowing solder-pad nodes.
    private func emitCircuitTrace(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let a = hop.from, mid = hop.point(at: 0.5), b = hop.to
        let p1 = hop.isVertical ? CGPoint(x: mid.x, y: a.y + (mid.y - a.y) * 0.35) : CGPoint(x: a.x + (mid.x - a.x) * 0.35, y: mid.y)
        let p2 = hop.isVertical ? CGPoint(x: mid.x, y: b.y - (b.y - mid.y) * 0.35) : CGPoint(x: b.x - (b.x - mid.x) * 0.35, y: mid.y)
        let route = [a, p1, mid, p2, b]
        let hw = max(0.85 * unit, ctx.width * 0.35)
        var traceContours: [[CGPoint]] = []
        for (u, v) in zip(route, route.dropFirst()) {
            traceContours.append(KaraokeGuideTrailShapes.segmentRibbon(from: u, to: v, halfWidth: hw))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let trace = staticEvent(window: win, layer: ctx.layer, contours: traceContours, color: ctx.color, opacity: ctx.opacity, blur: 0.4 * unit, fadeInMs: 25, fadeOutMs: 200) {
            out.append(trace)
        }
        if ctx.limit >= 2 {
            let padR = max(2.5 * unit, ctx.width * 0.95)
            let pads = [p1, mid, p2].flatMap { KaraokeGuideTrailShapes.ringContours(center: $0, rx: padR, ry: padR, thickness: max(0.9 * unit, hw * 1.1)) }
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: pads, color: ctx.accent("#9EFFDF"), opacity: ctx.opacity, blur: 0.8 * unit, fadeInMs: 20, fadeOutMs: 180) {
                out.append(ev)
            }
        }
        return out
    }

    /// R32: Pulsing shock-diamond exhaust cones trailing each jump.
    private func emitThrusterDiamonds(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let ang = atan2(t.dy, t.dx)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, min(durationCs, appear + 20)) else { continue }
            let scale = 1.15 - Double(idx) * 0.14
            let halfW = max(4.2 * unit, ctx.width * 1.75) * scale, halfH = max(2.2 * unit, ctx.width * 0.88) * scale
            let diamond = KaraokeGuideTrailShapes.diamondPoints(center: p, halfW: halfW, halfH: halfH, angle: ang)
            let col = idx == 0 ? ctx.color : (idx.isMultiple(of: 2) ? ctx.color : "&HFFFFFF&")
            let pulse = "\\fscx115\\fscy115\\t(0,120,\\fscx75\\fscy75)"
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [diamond], color: col, opacity: ctx.opacity * 0.95, blur: min(2.2 * unit, ctx.width * 0.65), fadeInMs: 12, fadeOutMs: 120, extraTags: pulse) {
                out.append(ev)
            }
        }
        return out
    }

    /// R33: Interlocking hexagonal tiles illuminating beneath each landing.
    private func emitHexPlates(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 4)
        let r = max(4.5 * unit, ctx.width * 1.65)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.45), n = hop.normal(at: share)
            let shift: Double = idx.isMultiple(of: 2) ? 0.5 : -0.5
            let c = CGPoint(x: p.x + n.dx * shift * r * 0.7, y: p.y + n.dy * shift * r * 0.7)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 26) else { continue }
            let hex = KaraokeGuideTrailShapes.hexPoints(center: c, radius: r, angle: hop.isVertical ? (.pi / 6) : 0)
            let pop = "\\fscx60\\fscy60\\t(0,90,\\fscx100\\fscy100)"
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [hex], color: ctx.color, opacity: ctx.opacity * 0.75, blur: 0.6 * unit, fadeInMs: 15, fadeOutMs: 180, extraTags: pop) {
                out.append(ev)
            }
        }
        return out
    }

    /// R34: Crisp `\p1` vector `0`/`1` bit-blocks streaming along the arc (100% font-portability safe).
    private func emitBinaryStream(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        let sz = max(5.6 * unit, ctx.width * 2.0)
        let baseAngle = hop.isVertical ? (.pi / 2) : 0.0
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share), n = hop.normal(at: share)
            let off = ctx.engine.sample(key: "binOff", syllable: hop.hopIndex, particle: idx, low: -2.4 * unit, high: 2.4 * unit)
            let center = CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off)
            let bit = ctx.engine.variantIndex(key: "binBit", count: 2, syllable: hop.hopIndex, particle: idx)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 24) else { continue }
            let glyph = KaraokeGuideTrailShapes.vectorBitContours(bit: bit, center: center, size: sz, angle: baseAngle)
            let drift = hop.offsetVector(along: -3 * unit, up: 2 * unit)
            if let ev = movingEvent(window: win, layer: ctx.layer, contours: glyph, drift: drift, color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0.35 * unit, fadeInMs: 15, fadeOutMs: 160) {
                out.append(ev)
            }
        }
        return out
    }

    /// R35: Interlocking metallic chain links draping across the hop curve.
    private func emitChainLinks(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 28) else { return [] }
        let count = detail.isThin ? 4 : 7
        let rx = max(3.4 * unit, ctx.width * 1.25), ry = max(1.8 * unit, ctx.width * 0.65)
        let thick = max(0.95 * unit, ctx.width * 0.36)
        var evenLinks: [[CGPoint]] = [], oddLinks: [[CGPoint]] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let ang = atan2(t.dy, t.dx)
            let link = KaraokeGuideTrailShapes.ringContours(center: p, rx: rx, ry: idx.isMultiple(of: 2) ? ry : ry * 0.65, thickness: thick, angle: ang)
            if idx.isMultiple(of: 2) { evenLinks += link } else { oddLinks += link }
        }
        var out: [KaraokeAnimatedEvent] = []
        if let a = staticEvent(window: win, layer: ctx.layer, contours: evenLinks, color: ctx.color, opacity: ctx.opacity, blur: 0.2 * unit, fadeInMs: 30, fadeOutMs: 200) {
            out.append(a)
        }
        if ctx.limit >= 2, !oddLinks.isEmpty, let b = staticEvent(window: win, layer: ctx.layer, contours: oddLinks, color: ctx.accent("#E8EFF8"), opacity: ctx.opacity * 0.9, blur: 0.2 * unit, fadeInMs: 30, fadeOutMs: 200) {
            out.append(b)
        }
        return out
    }

    /// R36: Diagonal yellow-and-black caution stripe ribbon unfurling beneath.
    private func emitHazardTape(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let steps = detail.isThin ? 8 : 12
        let halfH = max(2.2 * unit, ctx.width * 0.85)
        let pts = hop.sampledPoints(steps: steps)
        var out: [KaraokeAnimatedEvent] = []
        if let tape = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: Array(repeating: halfH, count: pts.count))], color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0, fadeInMs: 30, fadeOutMs: 200) {
            out.append(tape)
        }
        if ctx.limit >= 2 {
            let stripes = detail.isThin ? 4 : 7
            let boxes: [[CGPoint]] = (1...stripes).map { idx in
                let share = Double(idx) / Double(stripes + 1)
                let p = hop.point(at: share), t = hop.tangent(at: share)
                return Self.rotatedBox(center: p, halfW: max(1.1 * unit, halfH * 0.48), halfH: halfH * 0.95, angle: atan2(t.dy, t.dx) + 0.62)
            }
            if let black = staticEvent(window: win, layer: ctx.layer, contours: boxes, color: ctx.accent("#14151A"), opacity: ctx.opacity * 0.92, blur: 0, fadeInMs: 30, fadeOutMs: 200) {
                out.append(black)
            }
        }
        return out
    }

    // MARK: Games & Cute (R37–R44)

    /// R37: Classic floating tiled ledges snapping into place under landings.
    private func emitPopUpPlatforms(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 3)
        let halfW = max(7.0 * unit, ctx.width * 2.5), halfH = max(2.4 * unit, ctx.width * 0.85)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx) / Double(max(1, count))
            let p = hop.lowPathPoint(at: share, blend: idx == 0 ? 0.22 : 0.60)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 28) else { continue }
            let body = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (-halfW, -halfH * 2), (halfW, -halfH * 2), (halfW, 0), (-halfW, 0),
            ], hop: hop)
            let startOffset = hop.offsetVector(along: 0, up: -6 * unit)
            let shifted = body.map { CGPoint(x: $0.x + startOffset.dx, y: $0.y + startOffset.dy) }
            let rise = hop.offsetVector(along: 0, up: 6 * unit)
            if let ev = movingEvent(window: win, layer: ctx.layer, contours: [shifted], drift: rise, color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0, fadeInMs: 15, fadeOutMs: 180) {
                out.append(ev)
            }
        }
        return out
    }

    /// R38: Arc of gleaming spinning gold coins tracing the parabola.
    private func emitCoinLine(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        let r = max(3.0 * unit, ctx.width * 1.1)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 24) else { continue }
            let coin = KaraokeGuideTrailShapes.ellipsePoints(center: p, rx: r * 0.88, ry: r, angle: hop.isVertical ? (.pi / 2) : 0, sides: 10)
            let spin = "\\t(0,110,\\fscx22)\\t(110,220,\\fscx100)"
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [coin], color: ctx.color, opacity: ctx.opacity, blur: 0.35 * unit, fadeInMs: 15, fadeOutMs: 160, extraTags: spin) {
                out.append(ev)
            }
        }
        return out
    }

    /// R39: Parchment-ink dashed route ending in a bold `X` on the last syllable.
    private func emitTreasureMapDashes(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let dashes = detail.isThin ? 3 : 5
        let halfW = max(2.6 * unit, ctx.width * 1.05), halfH = max(0.95 * unit, ctx.width * 0.38)
        let contours: [[CGPoint]] = (1...dashes).map { idx in
            let share = Double(idx) / Double(dashes + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            return Self.rotatedBox(center: p, halfW: halfW, halfH: halfH, angle: atan2(t.dy, t.dx))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let route = staticEvent(window: win, layer: ctx.layer, contours: contours, color: ctx.color, opacity: ctx.opacity * 0.9, blur: 0, fadeInMs: 30, fadeOutMs: 220) {
            out.append(route)
        }
        if ctx.isLastHop, ctx.limit >= 2 {
            let xCenter = hop.contactTo
            let arm = max(6.0 * unit, ctx.width * 2.2), thick = max(1.3 * unit, ctx.width * 0.5)
            let xMark = [
                Self.rotatedBox(center: xCenter, halfW: arm, halfH: thick, angle: .pi / 4),
                Self.rotatedBox(center: xCenter, halfW: arm, halfH: thick, angle: -.pi / 4),
            ]
            let pop = "\\fscx40\\fscy40\\t(0,110,\\fscx115\\fscy115)\\t(110,180,\\fscx100\\fscy100)"
            if let mark = staticEvent(window: win, layer: ctx.layer, contours: xMark, color: ctx.accent("#D93838"), opacity: ctx.opacity, blur: 0.2 * unit, fadeInMs: 15, fadeOutMs: 220, extraTags: pop) {
                out.append(mark)
            }
        }
        return out
    }

    /// R40: Row of upright domino tiles tipping forward as the guide passes.
    private func emitFallingDominoes(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 4)
        let halfW = max(1.6 * unit, ctx.width * 0.62), halfH = max(4.6 * unit, ctx.width * 1.75)
        let tipAngle = hop.direction * -68.0
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.35)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 26) else { continue }
            let tile = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (-halfW, 0), (halfW, 0), (halfW, halfH * 2), (-halfW, halfH * 2),
            ], hop: hop)
            let tip = "\\frz0\\t(0,160,\\frz\(Self.pixels(tipAngle)))"
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [tile], color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0, fadeInMs: 15, fadeOutMs: 180, extraTags: tip) {
                out.append(ev)
            }
        }
        return out
    }

    /// R41: Soft looped wool thread unspooling loosely behind the guide.
    private func emitYarn(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 12 : 18
        let loopAmp = max(3.6 * unit, ctx.width * 1.55)
        let pts = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let p = hop.point(at: t), tan = hop.tangent(at: t), n = hop.normal(at: t)
            let theta = t * 5.0 * .pi
            let alongOff = cos(theta) * loopAmp * 0.45 * sin(.pi * t)
            let normOff = sin(theta) * loopAmp * sin(.pi * t)
            return CGPoint(x: p.x + tan.dx * alongOff + n.dx * normOff, y: p.y + tan.dy * alongOff + n.dy * normOff)
        }
        let ribbon = Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.1 * unit, ctx.width * 0.46), count: pts.count))
        guard let ev = staticEvent(window: win, layer: ctx.layer, contours: [ribbon], color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0.5 * unit, fadeInMs: 35, fadeOutMs: 220) else { return [] }
        return [ev]
    }

    /// R42: Neat dashed needlework seam stitching along the hop line.
    private func emitRunningStitch(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let stitches = detail.isThin ? 4 : 7
        let halfW = max(2.2 * unit, ctx.width * 0.95), halfH = max(0.75 * unit, ctx.width * 0.30)
        var contours: [[CGPoint]] = []
        for idx in 1...stitches {
            let share = Double(idx) / Double(stitches + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            contours.append(Self.rotatedBox(center: p, halfW: halfW, halfH: halfH, angle: atan2(t.dy, t.dx)))
        }
        guard let ev = staticEvent(window: win, layer: ctx.layer, contours: contours, color: ctx.color, opacity: ctx.opacity * 0.95, blur: 0, fadeInMs: 25, fadeOutMs: 200) else { return [] }
        return [ev]
    }

    /// R43: Textured wobbly multi-stroke wax crayon arc.
    private func emitCrayonScribble(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let steps = detail.isThin ? 9 : 14
        let strokes = min(ctx.limit, detail.isThin ? 2 : 3)
        var out: [KaraokeAnimatedEvent] = []
        for sIdx in 0..<strokes {
            let wobble = max(1.8 * unit, ctx.width * 0.72)
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let j = ctx.engine.sample(key: "crayon\(sIdx)", syllable: hop.hopIndex, particle: i, low: -wobble, high: wobble)
                return CGPoint(x: p.x + n.dx * j, y: p.y + n.dy * j)
            }
            let hws = (0...steps).map { i in
                max(0.8 * unit, ctx.width * ctx.engine.sample(key: "crayonW\(sIdx)", syllable: hop.hopIndex, particle: i, low: 0.25, high: 0.65))
            }
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)], color: ctx.color, opacity: ctx.opacity * (0.85 - Double(sIdx) * 0.16), blur: 0.45 * unit, fadeInMs: 30, fadeOutMs: 210) {
                out.append(ev)
            }
        }
        return out
    }

    /// R44: Delicate dark wire draped with warm glowing micro-bulbs.
    private func emitFairyLights(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 34) else { return [] }
        let pts = hop.sampledPoints(steps: 10)
        let bulbCount = detail.isThin ? 3 : 5
        let bulbR = max(2.2 * unit, ctx.width * 0.85)
        let centers = (1...bulbCount).map { hop.point(at: Double($0) / Double(bulbCount + 1)) }
        var out: [KaraokeAnimatedEvent] = []
        let halos = centers.map { Self.discPoints(center: $0, radius: bulbR * 1.55, sides: 8) }
        if let glow = staticEvent(window: win, layer: ctx.layer, contours: halos, color: ctx.color, opacity: ctx.opacity * 0.68, blur: min(3.5 * unit, ctx.width * 1.15), fadeInMs: 35, fadeOutMs: 240) {
            out.append(glow)
        }
        if ctx.limit >= 2 {
            let wire = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.55 * unit, ctx.width * 0.18), count: pts.count))
            if let wEv = staticEvent(window: win, layer: ctx.layer, contours: [wire], color: ctx.accent("#2B2832"), opacity: ctx.opacity * 0.78, blur: 0, fadeInMs: 30, fadeOutMs: 220) {
                out.append(wEv)
            }
        }
        if ctx.limit >= 3 {
            let cores = centers.map { Self.discPoints(center: $0, radius: max(1.1 * unit, bulbR * 0.65), sides: 8) }
            if let cEv = staticEvent(window: win, layer: ctx.layer, contours: cores, color: "&HFFFFFF&", opacity: min(1, ctx.opacity), blur: 0.4 * unit, fadeInMs: 25, fadeOutMs: 200) {
                out.append(cEv)
            }
        }
        return out
    }
}
