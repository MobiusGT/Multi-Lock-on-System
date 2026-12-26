import CoreGraphics
import Foundation

// MARK: - 20g 36 Stylized / Anime-Inspired Bounce Guide Trails (R45–R80)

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

    /// R45: Luminous twin-tailed comet streak splitting into cyan and rose forks.
    private func emitSplittingComet(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let splitSpread = max(7.5 * unit, ctx.width * 2.8)
        func forkRibbon(_ side: Double) -> [CGPoint] {
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let diverge = max(0, (t - 0.35) / 0.65)
                let off = side * diverge * diverge * splitSpread
                return CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off)
            }
            return KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.7 * unit, ctx.width * 0.25), endHW: max(1.6 * unit, ctx.width * 0.78))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let cyan = staticEvent(window: win, layer: ctx.layer, contours: [forkRibbon(1)], color: ctx.color, opacity: ctx.opacity * 0.92, blur: min(3.2 * unit, ctx.width * 0.95), fadeInMs: 25, fadeOutMs: 220) {
            out.append(cyan)
        }
        if ctx.limit >= 2, let rose = staticEvent(window: win, layer: ctx.layer, contours: [forkRibbon(-1)], color: ctx.accent("#FF64A8"), opacity: ctx.opacity * 0.90, blur: min(3.2 * unit, ctx.width * 0.95), fadeInMs: 25, fadeOutMs: 220) {
            out.append(rose)
        }
        if ctx.limit >= 3 {
            let star = KaraokeGuideTrailShapes.starPoints(center: hop.point(at: 0.38), outerR: max(5.5 * unit, ctx.width * 2.0), innerR: max(1.6 * unit, ctx.width * 0.55), points: 4)
            if let flare = staticEvent(window: win, layer: ctx.layer, contours: [star], color: "&HFFFFFF&", opacity: min(1, ctx.opacity), blur: 1.0 * unit, fadeInMs: 15, fadeOutMs: 180) {
                out.append(flare)
            }
        }
        return out
    }

    /// R46: Multicolor woven *kumihimo* braided cord twisting cleanly across syllables.
    private func emitBraidedCord(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 12 : 18
        let amp = max(2.4 * unit, ctx.width * 0.95)
        let hw = max(0.85 * unit, ctx.width * 0.35)
        let strands: [(phase: Double, color: String)] = [
            (0, ctx.color),
            (2 * .pi / 3, ctx.accent("#3B84FF")),
            (4 * .pi / 3, ctx.accent("#F6C84C")),
        ]
        var out: [KaraokeAnimatedEvent] = []
        for s in strands.prefix(ctx.limit) {
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let off = sin(t * 5.0 * .pi + s.phase) * amp
                return CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off)
            }
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))], color: s.color, opacity: ctx.opacity * 0.92, blur: 0.25 * unit, fadeInMs: 30, fadeOutMs: 220) {
                out.append(ev)
            }
        }
        return out
    }

    /// R47: Tiny flowers bloom brightly on landing, then gently wilt and fade.
    private func emitBloomAndWitherSteps(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let r = max(3.6 * unit, ctx.width * 1.35)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.42)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 34) else { continue }
            let lifeMs = (win.1 - win.0) * 10
            let bloomMs = min(110, lifeMs / 3)
            let rot = ctx.engine.sample(key: "witherRot", syllable: hop.hopIndex, particle: idx, low: 0, high: 1.2)
            let petals = KaraokeGuideTrailShapes.blossomContours(center: p, radius: r, petals: 5, angle: rot)
            let anim = "\\fscx25\\fscy25\\t(0,\(bloomMs),\\fscx112\\fscy112)\\t(\(bloomMs),\(lifeMs),\\fscx62\\fscy62\\frz26\\1a&HD8&)"
            let col = idx == 0 ? ctx.color : (idx.isMultiple(of: 2) ? ctx.color : ctx.accent("#FFD3E6"))
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: petals, color: col, opacity: ctx.opacity, blur: 0.3 * unit, fadeInMs: 15, fadeOutMs: 200, extraTags: anim) {
                out.append(ev)
            }
        }
        return out
    }

    /// R48: Lively azure wave crests sculpted like leaping water-fish.
    private func emitFishShapedWaves(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        guard let win = clampWindow(hop.startCs, hop.endCs + 28) else { return [] }
        let pts = hop.sampledPoints(steps: detail.isThin ? 8 : 12)
        let waveRibbon = KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(1.0 * unit, ctx.width * 0.42), endHW: max(1.8 * unit, ctx.width * 0.78))
        var out: [KaraokeAnimatedEvent] = []
        if let crest = staticEvent(window: win, layer: ctx.layer, contours: [waveRibbon], color: ctx.color, opacity: ctx.opacity * 0.75, blur: 1.0 * unit, fadeInMs: 30, fadeOutMs: 200) {
            out.append(crest)
        }
        let fishSlots = min(max(0, ctx.limit - out.count), detail.isThin ? 1 : 3)
        let fishLen = max(9.5 * unit, ctx.width * 3.4), fishH = max(4.6 * unit, ctx.width * 1.6)
        for idx in 0..<fishSlots {
            let share = Double(idx + 1) / Double(fishSlots + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let fWin = clampWindow(appear, hop.endCs + 26) else { continue }
            let fish = KaraokeGuideTrailShapes.fishWaveContour(center: p, length: fishLen, height: fishH, angle: atan2(t.dy, t.dx))
            let drift = hop.offsetVector(along: 5 * unit, up: 3 * unit)
            if let ev = movingEvent(window: fWin, layer: ctx.layer, contours: [fish], drift: drift, color: idx == 0 ? ctx.accent("#B8F2FF") : ctx.color, opacity: ctx.opacity * 0.92, blur: 0.5 * unit, fadeInMs: 20, fadeOutMs: 180) {
                out.append(ev)
            }
        }
        return out
    }

    /// R49: Tiny fuzzy soot specks carrying pastel star-shaped candies.
    private func emitSootCarryingStarCandy(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let pairSlots = min(max(1, ctx.limit / 2), detail.isThin ? 2 : 3)
        let sootR = max(3.2 * unit, ctx.width * 1.15)
        let candyColors = [ctx.color, ctx.accent("#FFE07A"), ctx.accent("#FF9FD2"), ctx.accent("#8AF2D8")]
        let u = hop.upVector
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<pairSlots {
            let share = Double(idx + 1) / Double(pairSlots + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.45)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 28) else { continue }
            let drift = hop.offsetVector(along: 4.5 * unit, up: 1.5 * unit)
            let candyCenter = CGPoint(x: p.x + u.dx * sootR * 1.45, y: p.y + u.dy * sootR * 1.45)
            let candy = KaraokeGuideTrailShapes.starPoints(center: candyCenter, outerR: sootR * 0.85, innerR: sootR * 0.42, points: 5, angle: Double(idx) * 0.5)
            let candyCol = idx == 0 ? ctx.color : candyColors[(hop.hopIndex + idx) % candyColors.count]
            if out.count < ctx.limit, let cEv = movingEvent(window: win, layer: ctx.layer, contours: [candy], drift: drift, color: candyCol, opacity: ctx.opacity, blur: 0.25 * unit, fadeInMs: 20, fadeOutMs: 180) {
                out.append(cEv)
            }
            if out.count < ctx.limit {
                let fuzzy = KaraokeGuideTrailShapes.starPoints(center: p, outerR: sootR, innerR: sootR * 0.72, points: 9, angle: ctx.engine.sample(key: "sootRot", syllable: hop.hopIndex, particle: idx, low: 0, high: 0.7))
                if let sEv = movingEvent(window: win, layer: ctx.layer, contours: [fuzzy], drift: drift, color: ctx.accent("#1A1A20"), opacity: ctx.opacity * 0.95, blur: 0.3 * unit, fadeInMs: 20, fadeOutMs: 180) {
                    out.append(sEv)
                }
            }
        }
        return out
    }

    /// R50: Submerged twin train rails shimmering with shallow water ripples.
    private func emitRailsOverWater(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 8 : 12
        let gap = max(2.8 * unit, ctx.width * 1.15), railHW = max(0.75 * unit, ctx.width * 0.28)
        let rails: [[CGPoint]] = [-1.0, 1.0].map { side in
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.lowPathPoint(at: t, blend: 0.35), n = hop.normal(at: t)
                return CGPoint(x: p.x + n.dx * side * gap, y: p.y + n.dy * side * gap)
            }
            return Self.ribbonContour(pts, halfWidths: Array(repeating: railHW, count: pts.count))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let water = staticEvent(window: win, layer: ctx.layer, contours: rails, color: ctx.color, opacity: ctx.opacity * 0.85, blur: 0.6 * unit, fadeInMs: 35, fadeOutMs: 220) {
            out.append(water)
        }
        if ctx.limit >= 2 {
            let rippleRx = max(6.5 * unit, ctx.width * 2.5), rippleRy = max(2.2 * unit, ctx.width * 0.85)
            let ang = hop.isVertical ? (.pi / 2) : 0.0
            let rings = [0.25, 0.75].flatMap { KaraokeGuideTrailShapes.ringContours(center: hop.lowPathPoint(at: $0, blend: 0.35), rx: rippleRx, ry: rippleRy, thickness: max(0.8 * unit, ctx.width * 0.28), angle: ang) }
            if let rEv = staticEvent(window: win, layer: ctx.layer, contours: rings, color: ctx.accent("#BFF7FF"), opacity: ctx.opacity * 0.72, blur: 0.8 * unit, fadeInMs: 25, fadeOutMs: 220) {
                out.append(rEv)
            }
        }
        return out
    }

    /// R51: Glowing twin railway tracks arching upward into starry mist.
    private func emitRailsIntoTheStars(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 8 : 12
        let gap = max(2.8 * unit, ctx.width * 1.15), railHW = max(0.75 * unit, ctx.width * 0.30)
        var trackContours: [[CGPoint]] = [-1.0, 1.0].map { side in
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                return CGPoint(x: p.x + n.dx * side * gap, y: p.y + n.dy * side * gap)
            }
            return Self.ribbonContour(pts, halfWidths: Array(repeating: railHW, count: pts.count))
        }
        for idx in 1...4 {
            let t = Double(idx) / 5.0
            let p = hop.point(at: t), tan = hop.tangent(at: t)
            // 20n: a tie runs the way of the rails, or it would cut a hole where it crosses them.
            trackContours.append(Self.rotatedBox(center: p, halfW: max(0.7 * unit, railHW * 0.9), halfH: gap + railHW, angle: atan2(tan.dy, tan.dx)).reversed())
        }
        var out: [KaraokeAnimatedEvent] = []
        if let tracks = staticEvent(window: win, layer: ctx.layer, contours: trackContours, color: ctx.color, opacity: ctx.opacity * 0.92, blur: min(2.0 * unit, ctx.width * 0.6), fadeInMs: 35, fadeOutMs: 220) {
            out.append(tracks)
        }
        if ctx.limit >= 2 {
            let stars: [[CGPoint]] = [0.20, 0.50, 0.82].map { t in
                let p = hop.point(at: t), n = hop.normal(at: t)
                let side: Double = t < 0.5 ? 1 : -1
                return KaraokeGuideTrailShapes.starPoints(center: CGPoint(x: p.x + n.dx * side * gap * 2.0, y: p.y + n.dy * side * gap * 2.0), outerR: max(2.8 * unit, ctx.width * 1.1), innerR: max(0.9 * unit, ctx.width * 0.35), points: 4)
            }
            if let mist = staticEvent(window: win, layer: ctx.layer, contours: stars, color: "&HFFFFFF&", opacity: ctx.opacity * 0.88, blur: 0.7 * unit, fadeInMs: 30, fadeOutMs: 220) {
                out.append(mist)
            }
        }
        return out
    }

    /// R52: Long glowing crimson light-trails streaking smoothly through curves.
    private func emitRedTaillightStreaks(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let sep = max(2.8 * unit, ctx.width * 1.1)
        func twinRibbons(hwScale: Double) -> [[CGPoint]] {
            [-1.0, 1.0].map { side in
                let pts = (0...steps).map { i -> CGPoint in
                    let t = Double(i) / Double(steps)
                    let p = hop.point(at: t), n = hop.normal(at: t)
                    return CGPoint(x: p.x + n.dx * side * sep, y: p.y + n.dy * side * sep)
                }
                return KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.55 * unit, ctx.width * 0.16 * hwScale), endHW: max(1.1 * unit, ctx.width * 0.62 * hwScale))
            }
        }
        var out: [KaraokeAnimatedEvent] = []
        if let glow = staticEvent(window: win, layer: ctx.layer, contours: twinRibbons(hwScale: 1.45), color: ctx.color, opacity: ctx.opacity * 0.85, blur: min(4.2 * unit, ctx.width * 1.3), fadeInMs: 20, fadeOutMs: 240) {
            out.append(glow)
        }
        if ctx.limit >= 2, let core = staticEvent(window: win, layer: ctx.layer, contours: twinRibbons(hwScale: 0.55), color: ctx.accent("#FFD6DC"), opacity: min(1, ctx.opacity), blur: 0.6 * unit, fadeInMs: 15, fadeOutMs: 200) {
            out.append(core)
        }
        return out
    }

    /// R54: Long golden-emerald winding causeway above wispy clouds.
    private func emitWindingSerpentRoad(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 10 : 16
        let wave = max(3.6 * unit, ctx.width * 1.45)
        let pts = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let d = sin(t * 2.5 * .pi + Double(hop.hopIndex)) * wave * sin(.pi * t)
            return CGPoint(x: p.x + n.dx * d, y: p.y + n.dy * d)
        }
        var out: [KaraokeAnimatedEvent] = []
        let road = Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.8 * unit, ctx.width * 0.72), count: pts.count))
        if let causeway = staticEvent(window: win, layer: ctx.layer, contours: [road], color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0.4 * unit, fadeInMs: 35, fadeOutMs: 220) {
            out.append(causeway)
        }
        if ctx.limit >= 2 {
            let u = hop.upVector
            let clouds: [[CGPoint]] = [0.25, 0.72].map { t in
                let p = hop.point(at: t)
                return KaraokeGuideTrailShapes.ellipsePoints(center: CGPoint(x: p.x - u.dx * 6 * unit, y: p.y - u.dy * 6 * unit), rx: max(5.5 * unit, ctx.width * 2.1), ry: max(2.2 * unit, ctx.width * 0.85), angle: hop.isVertical ? (.pi / 2) : 0, sides: 10)
            }
            if let mist = staticEvent(window: win, layer: ctx.layer, contours: clouds, color: "&HFFFFFF&", opacity: ctx.opacity * 0.65, blur: min(3.2 * unit, ctx.width * 1.0), fadeInMs: 35, fadeOutMs: 240) {
                out.append(mist)
            }
        }
        return out
    }

    /// R55: Elastic snapping band stretching from the previous syllable and rebounding.
    private func emitRubberArmStretch(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, min(durationCs, hop.endCs + 14)) else { return [] }
        let mid = hop.point(at: 0.65)
        let pts = [hop.from, hop.point(at: 0.35), mid, hop.to]
        let band = KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(1.2 * unit, ctx.width * 0.52), endHW: max(1.8 * unit, ctx.width * 0.78))
        // 20n: the knob runs the way of the band, or it would be a hole in it.
        let cap = Array(Self.discPoints(center: mid, radius: max(3.0 * unit, ctx.width * 1.15), sides: 10).reversed())
        let lifeMs = (win.1 - win.0) * 10
        let snap = "\\fscx108\\fscy92\\t(0,\(max(20, lifeMs / 2)),\\fscx88\\fscy108)\\t(\(max(20, lifeMs / 2)),\(lifeMs),\\fscx100\\fscy100)"
        guard let ev = staticEvent(window: win, layer: ctx.layer, contours: [band, cap], color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0.3 * unit, fadeInMs: 12, fadeOutMs: 100, extraTags: snap) else { return [] }
        return [ev]
    }

    /// R56: Cohesive ribbon of swirling golden sand grains flowing continuously.
    private func emitSandStream(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let steps = detail.isThin ? 10 : 16
        let swirl = max(3.0 * unit, ctx.width * 1.25)
        let pts = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let d = sin(t * 3.0 * .pi + Double(hop.hopIndex)) * swirl * sin(.pi * t)
            return CGPoint(x: p.x + n.dx * d, y: p.y + n.dy * d)
        }
        let hws = (0...steps).map { i -> Double in
            let t = Double(i) / Double(steps)
            return max(1.2 * unit, ctx.width * (0.55 + 0.75 * sin(.pi * t)))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let stream = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)], color: ctx.color, opacity: ctx.opacity * 0.85, blur: min(2.0 * unit, ctx.width * 0.65), fadeInMs: 30, fadeOutMs: 220) {
            out.append(stream)
        }
        if ctx.limit >= 2 {
            let grainCount = detail.isThin ? 5 : 9
            let grains: [[CGPoint]] = (0..<grainCount).map { idx in
                let t = Double(idx + 1) / Double(grainCount + 1)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let off = ctx.engine.sample(key: "sandGrainOff", syllable: hop.hopIndex, particle: idx, low: -swirl * 1.5, high: swirl * 1.5)
                let r = max(1.0 * unit, ctx.width * ctx.engine.sample(key: "sandGrainR", syllable: hop.hopIndex, particle: idx, low: 0.25, high: 0.55))
                return Self.discPoints(center: CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off), radius: r, sides: 6)
            }
            let drift = hop.offsetVector(along: 5 * unit, up: 2 * unit)
            if let gEv = movingEvent(window: win, layer: ctx.layer, contours: grains, drift: drift, color: ctx.accent("#FFF0BE"), opacity: ctx.opacity * 0.88, blur: 0.2 * unit, fadeInMs: 25, fadeOutMs: 200) {
                out.append(gEv)
            }
        }
        return out
    }

    /// R57: Taut twin steel cables paired with white pressurized gas puffs.
    private func emitWireAndGasJets(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        guard let win = clampWindow(hop.startCs, hop.endCs + 24) else { return [] }
        let sep = max(2.2 * unit, ctx.width * 0.85), hw = max(0.65 * unit, ctx.width * 0.22)
        let n0 = hop.normal(at: 0.5)
        let mid = hop.point(at: 0.5)
        let cables: [[CGPoint]] = [-1.0, 1.0].map { side in
            let offX = n0.dx * side * sep, offY = n0.dy * side * sep
            return Self.ribbonContour([
                CGPoint(x: hop.from.x + offX, y: hop.from.y + offY),
                CGPoint(x: mid.x + offX, y: mid.y + offY),
                CGPoint(x: hop.to.x + offX, y: hop.to.y + offY),
            ], halfWidths: [hw, hw, hw])
        }
        var out: [KaraokeAnimatedEvent] = []
        if let wire = staticEvent(window: win, layer: ctx.layer, contours: cables, color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0.2 * unit, fadeInMs: 20, fadeOutMs: 180) {
            out.append(wire)
        }
        let puffs = min(max(0, ctx.limit - out.count), detail.isThin ? 1 : 3)
        for idx in 0..<puffs {
            let share = Double(idx + 1) / Double(puffs + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let pWin = clampWindow(appear, min(durationCs, appear + 20)) else { continue }
            let r = max(3.5 * unit, ctx.width * 1.35)
            let jet = [
                Self.discPoints(center: p, radius: r, sides: 8),
                Self.discPoints(center: CGPoint(x: p.x - t.dx * r * 1.1, y: p.y - t.dy * r * 1.1), radius: r * 0.72, sides: 8),
            ]
            let drift = CGVector(dx: -t.dx * 10 * unit, dy: -t.dy * 10 * unit)
            if let ev = movingEvent(window: pWin, layer: ctx.layer, contours: jet, drift: drift, color: "&HFFFFFF&", opacity: ctx.opacity * 0.78, blur: min(3.8 * unit, ctx.width * 1.2), fadeInMs: 12, fadeOutMs: 140) {
                out.append(ev)
            }
        }
        return out
    }

    /// R58: Glossy stretchy magenta-pink elastic strand linking landings.
    private func emitPinkGumLine(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 30) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let pts = (0...steps).map { hop.lowPathPoint(at: Double($0) / Double(steps), blend: 0.65) }
        // Pinched thin in the middle and wider at the sticky landing anchors.
        let hws = (0...steps).map { i -> Double in
            let t = Double(i) / Double(steps)
            return max(0.85 * unit, ctx.width * (0.95 - 0.58 * sin(.pi * t)))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let gum = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)], color: ctx.color, opacity: ctx.opacity * 0.90, blur: 0.55 * unit, fadeInMs: 25, fadeOutMs: 210) {
            out.append(gum)
        }
        if ctx.limit >= 2 {
            let gloss = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.55 * unit, ctx.width * 0.16), count: pts.count))
            if let hi = staticEvent(window: win, layer: ctx.layer, contours: [gloss], color: ctx.accent("#FFE6F5"), opacity: ctx.opacity * 0.80, blur: 0.25 * unit, fadeInMs: 20, fadeOutMs: 190) {
                out.append(hi)
            }
        }
        return out
    }

    /// R59: Sharp electric-gold jagged lightning zigzags snapping point to point.
    private func emitZigzagThunderStep(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 18) else { return [] }
        let segs = detail.isThin ? 6 : 9
        let jag = max(6.0 * unit, ctx.width * 2.4)
        let pts = (0...segs).map { i -> CGPoint in
            let t = Double(i) / Double(segs)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let sign: Double = i.isMultiple(of: 2) ? 1 : -1
            let off = (i == 0 || i == segs) ? 0 : sign * ctx.engine.sample(key: "thunderJag", syllable: hop.hopIndex, particle: i, low: jag * 0.55, high: jag)
            return CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off)
        }
        var out: [KaraokeAnimatedEvent] = []
        if let bolt = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: Array(repeating: max(1.4 * unit, ctx.width * 0.62), count: pts.count))], color: ctx.color, opacity: ctx.opacity, blur: min(2.8 * unit, ctx.width * 0.9), fadeInMs: 10, fadeOutMs: 130) {
            out.append(bolt)
        }
        if ctx.limit >= 2, let core = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.7 * unit, ctx.width * 0.26), count: pts.count))], color: "&HFFFFFF&", opacity: min(1, ctx.opacity), blur: 0.35 * unit, fadeInMs: 10, fadeOutMs: 110) {
            out.append(core)
        }
        return out
    }

    /// R60: Jagged glacial ice spires erupting upward along the wake.
    private func emitIceWallSurge(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.38)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 30) else { continue }
            let h = max(10 * unit, ctx.width * ctx.engine.sample(key: "iceSpireH", syllable: hop.hopIndex, particle: idx, low: 3.0, high: 4.6))
            let w = max(2.6 * unit, ctx.width * 1.05)
            let lean = ctx.engine.sample(key: "iceLean", syllable: hop.hopIndex, particle: idx, low: -w * 0.7, high: w * 0.7)
            let spire = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (-w, 0), (w, 0), (w * 0.55 + lean * 0.4, h * 0.58), (lean, h), (-w * 0.55 + lean * 0.4, h * 0.52),
            ], hop: hop)
            let erupt = "\(hop.stretch(along: 100, up: 20))\\t(0,110,\(hop.stretch(along: 100, up: 100)))"
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [spire], color: ctx.color, opacity: ctx.opacity * 0.88, blur: 0.6 * unit, fadeInMs: 15, fadeOutMs: 200, extraTags: erupt) {
                out.append(ev)
            }
        }
        return out
    }

    /// R61: Billowing jet-black smoke wisps edged with faint violet shimmer.
    private func emitShadowRiderSmoke(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let pairs = min(max(1, ctx.limit / 2), detail.isThin ? 2 : 3)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<pairs {
            let share = Double(idx + 1) / Double(pairs + 1)
            let p = hop.point(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, min(durationCs, appear + 30)) else { continue }
            let r = max(4.2 * unit, ctx.width * ctx.engine.sample(key: "shadowSmR", syllable: hop.hopIndex, particle: idx, low: 1.3, high: 2.0))
            let cloud = [
                Self.discPoints(center: p, radius: r, sides: 8),
                Self.discPoints(center: CGPoint(x: p.x + r * 0.65, y: p.y - r * 0.3), radius: r * 0.75, sides: 8),
            ]
            let drift = hop.offsetVector(along: -6 * unit, up: 7 * unit)
            // Outer violet aura uses ctx.color (respecting custom trackColorHex).
            if out.count < ctx.limit, let aura = movingEvent(window: win, layer: ctx.layer, contours: cloud, drift: drift, color: ctx.color, opacity: ctx.opacity * 0.65, blur: min(4.8 * unit, ctx.width * 1.45), fadeInMs: 25, fadeOutMs: 220) {
                out.append(aura)
            }
            if out.count < ctx.limit {
                let inner = [Self.discPoints(center: p, radius: r * 0.72, sides: 8)]
                if let ink = movingEvent(window: win, layer: ctx.layer, contours: inner, drift: drift, color: ctx.accent("#14121D"), opacity: ctx.opacity * 0.92, blur: min(2.4 * unit, ctx.width * 0.7), fadeInMs: 20, fadeOutMs: 200) {
                    out.append(ink)
                }
            }
        }
        return out
    }

    /// R62: Ornate curling indigo-violet smoke tendrils with delicate loops.
    private func emitPipeSmokeRibbon(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 34) else { return [] }
        let steps = detail.isThin ? 12 : 18
        let amp = max(4.5 * unit, ctx.width * 1.8)
        let pts = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let curl = sin(t * 3.0 * .pi) * amp * sin(.pi * t)
            return CGPoint(x: p.x + n.dx * curl, y: p.y + n.dy * curl)
        }
        var contours: [[CGPoint]] = [KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.75 * unit, ctx.width * 0.28), endHW: max(1.4 * unit, ctx.width * 0.65))]
        for t in [0.32, 0.68] {
            let p = hop.point(at: t), n = hop.normal(at: t)
            let side: Double = t < 0.5 ? 1 : -1
            let c = CGPoint(x: p.x + n.dx * side * amp * 1.15, y: p.y + n.dy * side * amp * 1.15)
            contours += KaraokeGuideTrailShapes.ringContours(center: c, rx: max(3.2 * unit, ctx.width * 1.15), ry: max(2.6 * unit, ctx.width * 0.95), thickness: max(0.9 * unit, ctx.width * 0.34))
        }
        let drift = hop.offsetVector(along: -3 * unit, up: 6 * unit)
        guard let ev = movingEvent(window: win, layer: ctx.layer, contours: contours, drift: drift, color: ctx.color, opacity: ctx.opacity * 0.78, blur: min(2.6 * unit, ctx.width * 0.8), fadeInMs: 45, fadeOutMs: 260) else { return [] }
        return [ev]
    }

    /// R63: Serene pale-emerald luminescent stream pulsing with drifting motes.
    private func emitRiverOfLivingLight(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 34) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let pts = hop.sampledPoints(steps: steps)
        let hws = (0...steps).map { i -> Double in
            let t = Double(i) / Double(steps)
            return max(2.2 * unit, ctx.width * (0.95 + 0.85 * sin(.pi * t)))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let river = staticEvent(window: win, layer: ctx.layer, contours: [Self.ribbonContour(pts, halfWidths: hws)], color: ctx.color, opacity: ctx.opacity * 0.65, blur: min(4.2 * unit, ctx.width * 1.3), fadeInMs: 45, fadeOutMs: 260) {
            out.append(river)
        }
        if ctx.limit >= 2 {
            let motes: [[CGPoint]] = (1...5).map { idx in
                let t = Double(idx) / 6.0
                let p = hop.point(at: t), n = hop.normal(at: t)
                let side: Double = idx.isMultiple(of: 2) ? 1 : -1
                return Self.discPoints(center: CGPoint(x: p.x + n.dx * side * ctx.width, y: p.y + n.dy * side * ctx.width), radius: max(1.4 * unit, ctx.width * 0.48), sides: 8)
            }
            let drift = hop.offsetVector(along: 0, up: 8 * unit)
            if let ev = movingEvent(window: win, layer: ctx.layer, contours: motes, drift: drift, color: ctx.accent("#E8FFF5"), opacity: ctx.opacity * 0.92, blur: 1.0 * unit, fadeInMs: 30, fadeOutMs: 240) {
                out.append(ev)
            }
        }
        return out
    }

    /// R64: Fluttering warm gold `\p1` butterflies scattering along the arc.
    private func emitGoldenButterflies(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let wingSpan = max(5.6 * unit, ctx.width * 2.0)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, min(durationCs, appear + 30)) else { continue }
            let ang = ctx.engine.sample(key: "bfAng", syllable: hop.hopIndex, particle: idx, low: -0.5, high: 0.5)
            let butterfly = KaraokeGuideTrailShapes.butterflyContours(center: p, span: wingSpan, angle: ang)
            let drift = hop.offsetVector(
                along: ctx.engine.sample(key: "bfAl", syllable: hop.hopIndex, particle: idx, low: -6 * unit, high: 6 * unit),
                up: ctx.engine.sample(key: "bfUp", syllable: hop.hopIndex, particle: idx, low: 6 * unit, high: 14 * unit)
            )
            let flap = "\\t(0,110,\\fscx42)\\t(110,220,\\fscx100)"
            if let ev = movingEvent(window: win, layer: ctx.layer, contours: butterfly, drift: drift, color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.5 * unit, fadeInMs: 20, fadeOutMs: 200, extraTags: flap) {
                out.append(ev)
            }
        }
        return out
    }

    /// R65: Whimsical procession of tiny colorful carnival pennants and sparkles.
    private func emitDreamParade(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let pts = hop.sampledPoints(steps: 10)
        let flagLen = max(5.2 * unit, ctx.width * 1.9)
        let u = hop.upVector
        let palette = [ctx.color, ctx.accent("#FF6699"), ctx.accent("#42D8FF"), ctx.accent("#FFE159")]
        var out: [KaraokeAnimatedEvent] = []
        let flagCount = min(max(1, ctx.limit - 1), detail.isThin ? 2 : 4)
        for idx in 0..<flagCount {
            let share = Double(idx + 1) / Double(flagCount + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let half = max(2.2 * unit, ctx.width * 0.85)
            let p1 = CGPoint(x: p.x - t.dx * half, y: p.y - t.dy * half)
            let p2 = CGPoint(x: p.x + t.dx * half, y: p.y + t.dy * half)
            let tip = CGPoint(x: p.x - u.dx * flagLen, y: p.y - u.dy * flagLen)
            let col = idx == 0 ? ctx.color : palette[(hop.hopIndex + idx) % palette.count]
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [[p1, p2, tip]], color: col, opacity: ctx.opacity * 0.94, blur: 0, fadeInMs: 25, fadeOutMs: 200) {
                out.append(ev)
            }
        }
        if out.count < ctx.limit {
            let cord = Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.6 * unit, ctx.width * 0.20), count: pts.count))
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [cord], color: "&HFFFFFF&", opacity: ctx.opacity * 0.85, blur: 0.2 * unit) {
                out.append(ev)
            }
        }
        return out
    }

    /// R66: Delicate sky-blue petals blooming cleanly along every landing.
    private func emitBlueFlowerPath(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let r = max(3.8 * unit, ctx.width * 1.4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.48)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 34) else { continue }
            let rot = ctx.engine.sample(key: "blueFlRot", syllable: hop.hopIndex, particle: idx, low: 0, high: 1.2)
            let blossom = KaraokeGuideTrailShapes.blossomContours(center: p, radius: r, petals: 5, angle: rot)
            let bloom = "\\fscx30\\fscy30\\t(0,130,\\fscx100\\fscy100)"
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: blossom, color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.35 * unit, fadeInMs: 20, fadeOutMs: 220, extraTags: bloom) {
                out.append(ev)
            }
        }
        return out
    }

    /// R67: Rotating emerald drill-helix rings spiraling forward through the arc.
    private func emitGreenSpiralBore(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 22) else { continue }
            let cone = 0.55 + 0.85 * share
            let rx = max(2.2 * unit, ctx.width * 0.85 * cone), ry = max(5.2 * unit, ctx.width * 2.1 * cone)
            let ring = KaraokeGuideTrailShapes.ringContours(center: p, rx: rx, ry: ry, thickness: max(1.1 * unit, ctx.width * 0.42), angle: atan2(t.dy, t.dx))
            let lifeMs = (win.1 - win.0) * 10
            let spin = "\\frz0\\t(0,\(lifeMs),\\frz-360)"
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: ring, color: ctx.color, opacity: ctx.opacity * 0.95, blur: min(2.0 * unit, ctx.width * 0.6), fadeInMs: 15, fadeOutMs: 160, extraTags: spin) {
                out.append(ev)
            }
        }
        return out
    }

    /// R68: Glowing crimson thread unraveling with crisp spark snips.
    private func emitUnravelingRedSeam(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 26) else { return [] }
        let steps = detail.isThin ? 8 : 12
        let hw = max(0.85 * unit, ctx.width * 0.34)
        let mainPts = hop.sampledPoints(steps: steps)
        let frayPts = (steps / 2...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let peel = pow((t - 0.5) * 2.0, 1.4) * max(7 * unit, ctx.width * 2.6)
            return CGPoint(x: p.x + n.dx * peel, y: p.y + n.dy * peel)
        }
        var out: [KaraokeAnimatedEvent] = []
        let seamContours = [
            Self.ribbonContour(mainPts, halfWidths: Array(repeating: hw, count: mainPts.count)),
            Self.ribbonContour(frayPts, halfWidths: Array(repeating: hw * 0.78, count: frayPts.count)),
        ]
        if let seam = staticEvent(window: win, layer: ctx.layer, contours: seamContours, color: ctx.color, opacity: ctx.opacity, blur: 0.6 * unit, fadeInMs: 20, fadeOutMs: 180) {
            out.append(seam)
        }
        if ctx.limit >= 2 {
            let snip = KaraokeGuideTrailShapes.starPoints(center: hop.point(at: 0.5), outerR: max(4.6 * unit, ctx.width * 1.75), innerR: max(1.2 * unit, ctx.width * 0.42), points: 4)
            if let spark = staticEvent(window: win, layer: ctx.layer, contours: [snip], color: ctx.accent("#FFF2A8"), opacity: min(1, ctx.opacity), blur: 0.8 * unit, fadeInMs: 10, fadeOutMs: 140) {
                out.append(spark)
            }
        }
        return out
    }

    /// R69: Interlocking cobalt puzzle tiles snapping together under the guide.
    private func emitPuzzlePiecePath(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let half = max(4.0 * unit, ctx.width * 1.45)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.45), t = hop.tangent(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 30) else { continue }
            let tile = KaraokeGuideTrailShapes.puzzleTileContour(center: p, half: half, angle: atan2(t.dy, t.dx), tabSign: idx.isMultiple(of: 2) ? 1 : -1)
            let snap = "\\fscx125\\fscy125\\t(0,90,\\fscx100\\fscy100)"
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [tile], color: ctx.color, opacity: ctx.opacity * 0.90, blur: 0, fadeInMs: 15, fadeOutMs: 200, extraTags: snap) {
                out.append(ev)
            }
        }
        return out
    }

    /// R70: Crisp twin silver ice-blade arcs etched into shimmering frost.
    private func emitSkateTracings(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 34) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let sep = max(2.2 * unit, ctx.width * 0.85), hw = max(0.65 * unit, ctx.width * 0.24)
        let blades: [[CGPoint]] = [-1.0, 1.0].map { side in
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let edge = sep * (0.7 + 0.5 * sin(.pi * t))
                return CGPoint(x: p.x + n.dx * side * edge, y: p.y + n.dy * side * edge)
            }
            return Self.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let etch = staticEvent(window: win, layer: ctx.layer, contours: blades, color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.35 * unit, fadeInMs: 20, fadeOutMs: 240) {
            out.append(etch)
        }
        if ctx.limit >= 2 {
            let glints: [[CGPoint]] = [0.28, 0.72].map { KaraokeGuideTrailShapes.starPoints(center: hop.point(at: $0), outerR: max(3.0 * unit, ctx.width * 1.1), innerR: max(0.8 * unit, ctx.width * 0.32), points: 4) }
            if let frost = staticEvent(window: win, layer: ctx.layer, contours: glints, color: "&HFFFFFF&", opacity: ctx.opacity * 0.85, blur: 0.6 * unit) {
                out.append(frost)
            }
        }
        return out
    }

    /// R71: Luminous translucent rainbow thermal ribbons curling behind.
    private func emitRainbowAirCurrent(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 10 : 14
        let palette = [
            ctx.customColor ?? ctx.accent("#FF6B9D"),
            ctx.accent("#FFB85C"),
            ctx.accent("#6EF2A5"),
            ctx.accent("#5CD6FF"),
            ctx.accent("#B58BFF"),
        ]
        let bandCount = min(ctx.limit, detail.isThin ? 3 : 5)
        let bandGap = max(2.2 * unit, ctx.width * 0.85)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<bandCount {
            let offset = (Double(idx) - Double(bandCount - 1) / 2.0) * bandGap
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                let wave = sin(t * 2.0 * .pi + Double(idx) * 0.5) * 2.2 * unit
                return CGPoint(x: p.x + n.dx * (offset + wave), y: p.y + n.dy * (offset + wave))
            }
            let ribbon = KaraokeGuideTrailShapes.taperedRibbon(pts, startHW: max(0.75 * unit, ctx.width * 0.25), endHW: max(1.3 * unit, ctx.width * 0.55))
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [ribbon], color: palette[idx % palette.count], opacity: ctx.opacity * 0.62, blur: min(3.4 * unit, ctx.width * 1.0), fadeInMs: 35, fadeOutMs: 240) {
                out.append(ev)
            }
        }
        return out
    }

    /// R72: Gentle V-shaped turquoise canal ripples fanning behind the guide.
    private func emitGondolaWake(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 8 : 12
        let fanMax = max(8.5 * unit, ctx.width * 3.1)
        let hw = max(0.95 * unit, ctx.width * 0.36)
        let wakeContours: [[CGPoint]] = [-1.0, 1.0].map { side in
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.lowPathPoint(at: t, blend: 0.42), n = hop.normal(at: t)
                let spread = (1.0 - t) * fanMax * side
                return CGPoint(x: p.x + n.dx * spread, y: p.y + n.dy * spread)
            }
            return Self.ribbonContour(pts, halfWidths: Array(repeating: hw, count: pts.count))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let wake = staticEvent(window: win, layer: ctx.layer, contours: wakeContours, color: ctx.color, opacity: ctx.opacity * 0.80, blur: 1.2 * unit, fadeInMs: 30, fadeOutMs: 240) {
            out.append(wake)
        }
        if ctx.limit >= 2 {
            let foam = KaraokeGuideTrailShapes.taperedRibbon(hop.sampledPoints(steps: steps), startHW: max(0.5 * unit, ctx.width * 0.16), endHW: max(0.9 * unit, ctx.width * 0.30))
            if let crest = staticEvent(window: win, layer: ctx.layer, contours: [foam], color: "&HFFFFFF&", opacity: ctx.opacity * 0.65, blur: 0.7 * unit) {
                out.append(crest)
            }
        }
        return out
    }

    /// R73: Chunky twin armored track imprints rolling cleanly along the baseline.
    private func emitTankTreads(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let cleats = detail.isThin ? 4 : 7
        let trackGap = max(3.6 * unit, ctx.width * 1.4)
        let cleatW = max(1.4 * unit, ctx.width * 0.52), cleatH = max(2.2 * unit, ctx.width * 0.82)
        var contours: [[CGPoint]] = []
        for idx in 1...cleats {
            let share = Double(idx) / Double(cleats + 1)
            let p = hop.lowPathPoint(at: share, blend: 0.30), tan = hop.tangent(at: share), n = hop.normal(at: share)
            let ang = atan2(tan.dy, tan.dx)
            for side in [-1.0, 1.0] {
                let c = CGPoint(x: p.x + n.dx * side * trackGap, y: p.y + n.dy * side * trackGap)
                contours.append(Self.rotatedBox(center: c, halfW: cleatW, halfH: cleatH, angle: ang))
            }
        }
        guard let ev = staticEvent(window: win, layer: ctx.layer, contours: contours, color: ctx.color, opacity: ctx.opacity * 0.90, blur: 0, fadeInMs: 20, fadeOutMs: 220) else { return [] }
        return [ev]
    }

    /// R74: Buoyant crimson biconcave discs drifting through a soft rose flow.
    private func emitRedCellStream(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(max(1, ctx.limit - 1), detail.isThin ? 2 : 3)
        let r = max(3.6 * unit, ctx.width * 1.35)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 26) else { continue }
            let ang = atan2(t.dy, t.dx)
            let disc = KaraokeGuideTrailShapes.ellipsePoints(center: p, rx: r, ry: r * 0.72, angle: ang, sides: 10)
            let drift = hop.offsetVector(along: 5 * unit, up: 1.5 * unit)
            if let ev = movingEvent(window: win, layer: ctx.layer, contours: [disc], drift: drift, color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0.4 * unit, fadeInMs: 20, fadeOutMs: 180) {
                out.append(ev)
            }
        }
        if out.count < ctx.limit, let win = clampWindow(hop.startCs, hop.endCs + 28) {
            let plasma = Self.ribbonContour(hop.sampledPoints(steps: 10), halfWidths: Array(repeating: max(2.2 * unit, ctx.width * 0.95), count: 11))
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [plasma], color: ctx.accent("#FFA6BA"), opacity: ctx.opacity * 0.40, blur: min(3.5 * unit, ctx.width * 1.1)) {
                out.append(ev)
            }
        }
        return out
    }

    /// R75: Slender antique silhouettes forming a neat rhythmic row behind the arc.
    private func emitMusketRow(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let len = max(11 * unit, ctx.width * 3.8), thick = max(1.0 * unit, ctx.width * 0.36)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 26) else { continue }
            let silhouette = KaraokeGuideTrailShapes.alongUpPolygon(center: p, points: [
                (-thick * 1.8, -len * 0.45), (thick * 0.9, -len * 0.45), (thick * 0.55, len * 0.55),
                (-thick * 0.55, len * 0.55), (-thick * 0.65, -len * 0.12), (-thick * 1.8, -len * 0.25),
            ], hop: hop)
            let glint = KaraokeGuideTrailShapes.starPoints(center: hop.translated(p, along: 0, up: len * 0.58), outerR: max(2.4 * unit, ctx.width * 0.85), innerR: max(0.7 * unit, ctx.width * 0.28), points: 4)
            if let ev = staticEvent(window: win, layer: ctx.layer, contours: [silhouette, glint], color: ctx.color, opacity: ctx.opacity * 0.92, blur: 0.25 * unit, fadeInMs: 18, fadeOutMs: 190) {
                out.append(ev)
            }
        }
        return out
    }

    /// R76: Silhouette power poles connected by gently swaying overhead wires.
    private func emitUtilityPoles(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 34) else { return [] }
        let poleH = max(14 * unit, ctx.width * 4.8), mastW = max(1.0 * unit, ctx.width * 0.35), armW = max(4.2 * unit, ctx.width * 1.55)
        let poles: [[CGPoint]] = [0.20, 0.80].flatMap { share -> [[CGPoint]] in
            let base = hop.lowPathPoint(at: share, blend: 0.32)
            let mast = KaraokeGuideTrailShapes.alongUpPolygon(center: base, points: [(-mastW, 0), (mastW, 0), (mastW * 0.75, poleH), (-mastW * 0.75, poleH)], hop: hop)
            let arm1 = KaraokeGuideTrailShapes.alongUpPolygon(center: base, points: [(-armW, poleH * 0.84), (armW, poleH * 0.84), (armW, poleH * 0.92), (-armW, poleH * 0.92)], hop: hop)
            let arm2 = KaraokeGuideTrailShapes.alongUpPolygon(center: base, points: [(-armW * 0.75, poleH * 0.68), (armW * 0.75, poleH * 0.68), (armW * 0.75, poleH * 0.75), (-armW * 0.75, poleH * 0.75)], hop: hop)
            return [mast, arm1, arm2]
        }
        let u = hop.upVector
        let wirePts = (0...8).map { i -> CGPoint in
            let t = Double(i) / 8.0
            let p = hop.lowPathPoint(at: 0.20 + 0.60 * t, blend: 0.32)
            let h = poleH * 0.88 - sin(.pi * t) * 4.0 * unit
            return CGPoint(x: p.x + u.dx * h, y: p.y + u.dy * h)
        }
        let wire = Self.ribbonContour(wirePts, halfWidths: Array(repeating: max(0.55 * unit, ctx.width * 0.18), count: wirePts.count))
        guard let ev = staticEvent(window: win, layer: ctx.layer, contours: poles + [wire], color: ctx.color, opacity: ctx.opacity * 0.90, blur: 0, fadeInMs: 30, fadeOutMs: 220) else { return [] }
        return [ev]
    }

    /// R77: Tiny crisp white folded paper birds fluttering out in formation.
    private func emitPaperBirdSwarm(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 2 : 4)
        let wingSpan = max(5.8 * unit, ctx.width * 2.1)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share), n = hop.normal(at: share)
            let spread = ctx.engine.sample(key: "birdSpread", syllable: hop.hopIndex, particle: idx, low: -5 * unit, high: 5 * unit)
            let center = CGPoint(x: p.x + n.dx * spread, y: p.y + n.dy * spread)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, min(durationCs, appear + 30)) else { continue }
            let bird = KaraokeGuideTrailShapes.paperBirdContours(center: center, span: wingSpan, angle: atan2(t.dy, t.dx))
            let drift = hop.offsetVector(along: 8 * unit, up: 7 * unit + Double(idx) * 1.5 * unit)
            if let ev = movingEvent(window: win, layer: ctx.layer, contours: bird, drift: drift, color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0.2 * unit, fadeInMs: 20, fadeOutMs: 200) {
                out.append(ev)
            }
        }
        return out
    }

    /// R78: Concentric carved stadium rings trailing sparks behind each landing.
    private func emitSpinningTopGroove(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop
        guard let win = clampWindow(hop.startCs, hop.endCs + 28) else { return [] }
        let base = hop.lowPathPoint(at: 0.5, blend: 0.35)
        let ang = hop.isVertical ? (.pi / 2) : 0.0
        let outer = KaraokeGuideTrailShapes.ringContours(center: base, rx: max(9.5 * unit, ctx.width * 3.4), ry: max(3.6 * unit, ctx.width * 1.3), thickness: max(0.9 * unit, ctx.width * 0.34), angle: ang)
        let inner = KaraokeGuideTrailShapes.ringContours(center: base, rx: max(5.6 * unit, ctx.width * 2.0), ry: max(2.0 * unit, ctx.width * 0.72), thickness: max(0.8 * unit, ctx.width * 0.28), angle: ang)
        var out: [KaraokeAnimatedEvent] = []
        if let rings = staticEvent(window: win, layer: ctx.layer, contours: outer + inner, color: ctx.color, opacity: ctx.opacity * 0.88, blur: 0.5 * unit, fadeInMs: 20, fadeOutMs: 200) {
            out.append(rings)
        }
        if ctx.limit >= 2 {
            let sparks: [[CGPoint]] = [0.25, 0.75].map { t in
                let p = hop.point(at: t), tan = hop.tangent(at: t)
                return Self.rotatedBox(center: p, halfW: max(3.2 * unit, ctx.width * 1.25), halfH: max(0.75 * unit, ctx.width * 0.28), angle: atan2(tan.dy, tan.dx))
            }
            let drift = hop.offsetVector(along: -7 * unit, up: 4 * unit)
            if let sEv = movingEvent(window: win, layer: ctx.layer, contours: sparks, drift: drift, color: ctx.accent("#FFA93A"), opacity: min(1, ctx.opacity), blur: 0.8 * unit, fadeInMs: 12, fadeOutMs: 150) {
                out.append(sEv)
            }
        }
        return out
    }

    /// R79: Bold flat geometric pink-and-teal triangular flame shards.
    private func emitTriangleEmbers(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        let count = min(ctx.limit, detail.isThin ? 3 : 5)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, min(durationCs, appear + 24)) else { continue }
            let r = max(3.8 * unit, ctx.width * ctx.engine.sample(key: "triR", syllable: hop.hopIndex, particle: idx, low: 1.15, high: 1.95))
            let ang = ctx.engine.sample(key: "triAng", syllable: hop.hopIndex, particle: idx, low: -2.0, high: 2.0)
            let shard = KaraokeGuideTrailShapes.trianglePoints(center: p, radius: r, angle: ang)
            let col = idx == 0 ? ctx.color : (idx.isMultiple(of: 2) ? ctx.color : ctx.accent("#2CE6D2"))
            let drift = hop.offsetVector(along: -3 * unit, up: 10 * unit)
            if let ev = movingEvent(window: win, layer: ctx.layer, contours: [shard], drift: drift, color: col, opacity: ctx.opacity * 0.94, blur: 0, fadeInMs: 12, fadeOutMs: 160) {
                out.append(ev)
            }
        }
        return out
    }

    /// R80: Faint ruled-paper stripes with crisp `\p1` handwritten ink-stroke marks (100% font-portability safe).
    private func emitNotebookScrawl(_ ctx: KaraokeGuideTrailContext) -> [KaraokeAnimatedEvent] {
        let hop = ctx.hop, span = max(1, hop.endCs - hop.startCs)
        guard let win = clampWindow(hop.startCs, hop.endCs + 32) else { return [] }
        let steps = detail.isThin ? 6 : 8
        let ruleGap = max(4.2 * unit, ctx.width * 1.55)
        let u = hop.upVector
        var out: [KaraokeAnimatedEvent] = []
        // Crisp \p1 ink scrawl marks first so custom trackColorHex is always present even when limit == 1.
        let scrawlCount = min(max(1, ctx.limit - 1), detail.isThin ? 2 : 3)
        let sz = max(6.4 * unit, ctx.width * 2.3)
        let baseAngle = hop.isVertical ? (.pi / 2) : 0.0
        for idx in 0..<scrawlCount {
            let share = Double(idx + 1) / Double(scrawlCount + 1)
            let p = hop.point(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let sWin = clampWindow(appear, hop.endCs + 32) else { continue }
            let variant = ctx.engine.variantIndex(key: "scrawlVar", count: 5, syllable: hop.hopIndex, particle: idx)
            let strokes = KaraokeGuideTrailShapes.vectorScrawlContours(variant: variant, center: p, size: sz, angle: baseAngle)
            if let ev = staticEvent(window: sWin, layer: ctx.layer, contours: strokes, color: ctx.color, opacity: ctx.opacity * 0.94, blur: 0, fadeInMs: 18, fadeOutMs: 220) {
                out.append(ev)
            }
        }
        if out.count < ctx.limit {
            let rules: [[CGPoint]] = [-1.0, 0.0, 1.0].map { row in
                let pts = (0...steps).map { i -> CGPoint in
                    let p = hop.lowPathPoint(at: Double(i) / Double(steps), blend: 0.45)
                    return CGPoint(x: p.x + u.dx * row * ruleGap, y: p.y + u.dy * row * ruleGap)
                }
                return Self.ribbonContour(pts, halfWidths: Array(repeating: max(0.55 * unit, ctx.width * 0.18), count: pts.count))
            }
            if let lines = staticEvent(window: win, layer: ctx.layer, contours: rules, color: ctx.accent("#7DB8F0"), opacity: ctx.opacity * 0.45, blur: 0, fadeInMs: 30, fadeOutMs: 240) {
                out.append(lines)
            }
        }
        return out
    }
}
