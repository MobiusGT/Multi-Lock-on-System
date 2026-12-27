import CoreGraphics
import Foundation

// MARK: - 21h (S-172) Flash-Style Following Guide Trail Engine

/// Lifetime schedule for a single hop's trailing segments and stamps:
/// ~1 hop tail during flight, catching up and clearing cleanly into the landing syllable.
struct KaraokeGuideTrailTiming {
    /// Duration (in centiseconds) a freshly emitted trail segment persists while the guide flies.
    let flightTailCs: Int
    /// Maximum catch-up duration (in centiseconds) after `hop.endCs` for the final tip to vanish cleanly.
    let postLandCs: Int

    init(hopLengthCs: Int, nextHopLengthCs: Int?) {
        let len = max(1, hopLengthCs)
        self.flightTailCs = min(48, max(10, Int((Double(len) * 0.88).rounded())))
        if let next = nextHopLengthCs, next > 0 {
            self.postLandCs = min(self.flightTailCs, max(10, min(20, Int((Double(next) * 0.65).rounded()))))
        } else {
            self.postLandCs = min(self.flightTailCs, 18)
        }
    }

    /// Computes the monotonic fade-out end centisecond for a segment or stamp reaching `endShare` at `fullCs`.
    func endCs(fullCs: Int, endShare: Double, hopEndCs: Int, durationCs: Int) -> Int {
        let s = min(1.0, max(0.0, endShare))
        let naturalEnd = fullCs + flightTailCs
        let catchUpEnd = hopEndCs + Int((Double(postLandCs) * s).rounded())
        let chosen = min(naturalEnd, catchUpEnd)
        return min(durationCs, max(fullCs + 3, chosen))
    }
}

/// One monotonic path slice `[s0, s1]` of a hop with exact guide endpoints and leading-edge clip orientation.
struct KaraokeGuideTrailSegment {
    enum ClipAxis: Equatable {
        case xPositive // guide moves right -> clip x <= guideX
        case xNegative // guide moves left  -> clip x >= guideX
        case yPositive // guide moves down  -> clip y <= guideY
        case yNegative // guide moves up    -> clip y >= guideY
    }

    var s0: Double
    var s1: Double
    var startCs: Int
    var fullCs: Int
    var p0: CGPoint
    var p1: CGPoint
    var clipAxis: ClipAxis
    /// True when linear clip interpolation from `p0` to `p1` over `[startCs, fullCs]` never leads ahead of the guide.
    var isLinearMotion: Bool

    /// Slightly overlaps backward into the previous segment so curved joins never crack, while never extending past `s1`.
    var sampleStart: Double {
        s0 > 0 ? max(0, s0 - min(0.015, (s1 - s0) * 0.15)) : 0
    }

    /// Unit travel direction along this segment (used to keep particle drift strictly behind or lateral, never ahead).
    var travelUnit: CGVector {
        let dx = p1.x - p0.x, dy = p1.y - p0.y
        let len = hypot(dx, dy)
        if len > 0.001 { return CGVector(dx: dx / len, dy: dy / len) }
        switch clipAxis {
        case .xPositive: return CGVector(dx: 1, dy: 0)
        case .xNegative: return CGVector(dx: -1, dy: 0)
        case .yPositive: return CGVector(dx: 0, dy: 1)
        case .yNegative: return CGVector(dx: 0, dy: -1)
        }
    }
}

extension KaraokeGuideHopArc {
    var trailTiming: KaraokeGuideTrailTiming {
        KaraokeGuideTrailTiming(hopLengthCs: length, nextHopLengthCs: nextHopLengthCs)
    }

    /// True when the active movement path reverses direction or loops (e.g., Boomerang, Figure-Eight Weave, Falling Leaf).
    var hasLoopOrReversal: Bool {
        guard path.count >= 3 else { return false }
        var seenPos = false, seenNeg = false
        for (a, b) in zip(path, path.dropFirst()) {
            let delta = isVertical ? (b.point.y - a.point.y) : (b.point.x - a.point.x)
            if delta > 0.5 { seenPos = true }
            if delta < -0.5 { seenNeg = true }
            if seenPos && seenNeg { return true }
        }
        return false
    }

    /// Evenly spaced shares in `(0, 1)` for discrete trailing stamps so early, mid-hop and pre-landing all show a live trail.
    static func stampShare(index: Int, count: Int) -> Double {
        guard count > 1 else { return 0.18 }
        let first = 0.12
        let last = count == 2 ? 0.62 : 0.84
        return first + (last - first) * Double(index) / Double(count - 1)
    }

    /// Chooses the safest axis for a segment's leading-edge clip (`p0 -> p1`).
    func segmentClipAxis(from p0: CGPoint, to p1: CGPoint, unit: Double) -> KaraokeGuideTrailSegment.ClipAxis {
        let dx = p1.x - p0.x, dy = p1.y - p0.y
        if isVertical {
            if abs(dy) >= 2.0 * unit && abs(dy) >= 0.45 * abs(dx) {
                return dy >= 0 ? .yPositive : .yNegative
            }
            if abs(dx) >= 0.5 * unit {
                return dx >= 0 ? .xPositive : .xNegative
            }
            return direction >= 0 ? .yPositive : .yNegative
        } else {
            if abs(dx) >= 2.0 * unit && abs(dx) >= 0.45 * abs(dy) {
                return dx >= 0 ? .xPositive : .xNegative
            }
            if abs(dy) >= 0.5 * unit {
                return dy >= 0 ? .yPositive : .yNegative
            }
            return direction >= 0 ? .xPositive : .xNegative
        }
    }

    /// Partitions the hop into monotonic following segments up to `maxCount`, preserving every reversal/vertical leg boundary.
    func trailSegments(maxCount: Int, unit: Double) -> [KaraokeGuideTrailSegment] {
        guard length > 0, maxCount > 0 else { return [] }

        // Classic Hop (and single-syllable drop) — path is empty.
        if path.isEmpty {
            let n = max(1, min(maxCount, max(1, length / 3)))
            let isLinearSpan = abs(span) >= 2.0 * unit
            let defaultAxis: KaraokeGuideTrailSegment.ClipAxis = isVertical
                ? (direction >= 0 ? .yPositive : .yNegative)
                : (direction >= 0 ? .xPositive : .xNegative)
            return (0..<n).map { idx in
                let s0 = Double(idx) / Double(n)
                let s1 = Double(idx + 1) / Double(n)
                let cs0 = startCs + Int(floor(Double(length) * s0))
                let cs1 = max(cs0, startCs + Int(ceil(Double(length) * s1 - 1e-9)))
                let p0 = point(at: s0), p1 = point(at: s1)
                let axis = isLinearSpan ? defaultAxis : segmentClipAxis(from: p0, to: p1, unit: unit)
                return KaraokeGuideTrailSegment(
                    s0: s0, s1: s1, startCs: cs0, fullCs: cs1,
                    p0: p0, p1: p1, clipAxis: axis, isLinearMotion: true
                )
            }
        }

        // Movement path with explicit linear keyframes (`hop.path`).
        struct RawLeg {
            var a: KaraokeGuideFrame
            var b: KaraokeGuideFrame
            var axis: KaraokeGuideTrailSegment.ClipAxis
            var interiorPoints: [(cs: Int, point: CGPoint)] = []
            var isLinear: Bool = true
        }

        var legs: [RawLeg] = []
        for (a, b) in zip(path, path.dropFirst()) where b.cs > a.cs {
            if hypot(b.point.x - a.point.x, b.point.y - a.point.y) < 0.5 { continue }
            legs.append(RawLeg(a: a, b: b, axis: segmentClipAxis(from: a.point, to: b.point, unit: unit)))
        }
        if legs.isEmpty {
            for (a, b) in zip(path, path.dropFirst()) where b.cs > a.cs {
                legs.append(RawLeg(a: a, b: b, axis: segmentClipAxis(from: a.point, to: b.point, unit: unit)))
            }
        }
        guard !legs.isEmpty else { return [] }

        // Subdivide long linear legs when we have fewer legs than `maxCount` so even 1-leg dashes fade smoothly.
        while legs.count < maxCount {
            guard let longestIdx = legs.indices.max(by: { (legs[$0].b.cs - legs[$0].a.cs) < (legs[$1].b.cs - legs[$1].a.cs) }) else { break }
            let leg = legs[longestIdx]
            let dur = leg.b.cs - leg.a.cs
            guard dur >= 6 else { break }
            let midCs = leg.a.cs + dur / 2
            let frac = Double(midCs - leg.a.cs) / Double(dur)
            let midPt = CGPoint(
                x: leg.a.point.x + (leg.b.point.x - leg.a.point.x) * frac,
                y: leg.a.point.y + (leg.b.point.y - leg.a.point.y) * frac
            )
            let midFrame = KaraokeGuideFrame(
                cs: midCs, point: midPt,
                angle: leg.a.angle + (leg.b.angle - leg.a.angle) * frac,
                yaw: leg.a.yaw + (leg.b.yaw - leg.a.yaw) * frac,
                scale: CGSize(
                    width: leg.a.scale.width + (leg.b.scale.width - leg.a.scale.width) * frac,
                    height: leg.a.scale.height + (leg.b.scale.height - leg.a.scale.height) * frac
                ),
                alpha: leg.a.alpha
            )
            legs.replaceSubrange(longestIdx...longestIdx, with: [
                RawLeg(a: leg.a, b: midFrame, axis: leg.axis),
                RawLeg(a: midFrame, b: leg.b, axis: leg.axis),
            ])
        }

        // Helper checking if every merged interior knot stays at or ahead of the linear chord along `axis`.
        func axisCoord(_ p: CGPoint, _ axis: KaraokeGuideTrailSegment.ClipAxis) -> Double {
            switch axis {
            case .xPositive, .xNegative: p.x
            case .yPositive, .yNegative: p.y
            }
        }
        func isConservativeMerge(_ first: RawLeg, _ second: RawLeg) -> Bool {
            guard first.axis == second.axis else { return false }
            let totalCs = max(1, second.b.cs - first.a.cs)
            let v0 = axisCoord(first.a.point, first.axis)
            let v1 = axisCoord(second.b.point, first.axis)
            let checkPts = first.interiorPoints + [(first.b.cs, first.b.point)] + second.interiorPoints
            for (cs, pt) in checkPts {
                let frac = Double(cs - first.a.cs) / Double(totalCs)
                let chord = v0 + (v1 - v0) * frac
                let actual = axisCoord(pt, first.axis)
                switch first.axis {
                case .xPositive, .yPositive:
                    if actual < chord - 0.5 { return false }
                case .xNegative, .yNegative:
                    if actual > chord + 0.5 { return false }
                }
            }
            return true
        }

        // Merge same-axis adjacent legs if `legs.count > maxCount` (never merging across reversals unless strictly forced by tiny budget).
        while legs.count > maxCount {
            var bestPair: Int?
            var bestDur = Int.max
            for idx in 0..<(legs.count - 1) where legs[idx].axis == legs[idx + 1].axis {
                let combinedDur = legs[idx + 1].b.cs - legs[idx].a.cs
                if combinedDur < bestDur {
                    bestDur = combinedDur
                    bestPair = idx
                }
            }
            if let idx = bestPair {
                let first = legs[idx], second = legs[idx + 1]
                let merged = RawLeg(
                    a: first.a, b: second.b, axis: first.axis,
                    interiorPoints: first.interiorPoints + [(first.b.cs, first.b.point)] + second.interiorPoints,
                    isLinear: isConservativeMerge(first, second)
                )
                legs.replaceSubrange(idx...(idx + 1), with: [merged])
            } else {
                // Forced merge across a direction change under extreme budget compression:
                // mark `isLinear = false` so the merged piece only appears at `b.cs` after the guide has already passed all of it.
                var shortest = 0, shortestDur = Int.max
                for idx in 0..<(legs.count - 1) {
                    let dur = legs[idx + 1].b.cs - legs[idx].a.cs
                    if dur < shortestDur { shortestDur = dur; shortest = idx }
                }
                let first = legs[shortest], second = legs[shortest + 1]
                let merged = RawLeg(
                    a: first.a, b: second.b, axis: second.axis,
                    interiorPoints: first.interiorPoints + [(first.b.cs, first.b.point)] + second.interiorPoints,
                    isLinear: false
                )
                legs.replaceSubrange(shortest...(shortest + 1), with: [merged])
            }
        }

        let invLen = 1.0 / Double(length)
        return legs.map { leg in
            let s0 = min(1.0, max(0.0, Double(leg.a.cs - startCs) * invLen))
            let s1 = min(1.0, max(s0, Double(leg.b.cs - startCs) * invLen))
            return KaraokeGuideTrailSegment(
                s0: s0, s1: s1, startCs: leg.a.cs, fullCs: leg.b.cs,
                p0: leg.a.point, p1: leg.b.point, clipAxis: leg.axis, isLinearMotion: leg.isLinear
            )
        }
    }

    /// Finds the exact linear monotonic leg of the hop containing `share` (used for behind-guide stamp clipping).
    func segmentContaining(share: Double, unit: Double) -> KaraokeGuideTrailSegment? {
        guard length > 0 else { return nil }
        if path.isEmpty {
            let isLinearSpan = abs(span) >= 2.0 * unit
            let axis: KaraokeGuideTrailSegment.ClipAxis = isLinearSpan
                ? (isVertical ? (direction >= 0 ? .yPositive : .yNegative) : (direction >= 0 ? .xPositive : .xNegative))
                : segmentClipAxis(from: from, to: to, unit: unit)
            return KaraokeGuideTrailSegment(
                s0: 0, s1: 1, startCs: startCs, fullCs: endCs,
                p0: from, p1: to, clipAxis: axis, isLinearMotion: true
            )
        }
        // Use exact raw moving legs from `hop.path` without artificial subdivision so stamps reveal smoothly across the whole leg.
        var movingLegs: [KaraokeGuideTrailSegment] = []
        let invLen = 1.0 / Double(length)
        for (a, b) in zip(path, path.dropFirst()) where b.cs > a.cs {
            if hypot(b.point.x - a.point.x, b.point.y - a.point.y) < 0.5 { continue }
            let s0 = min(1.0, max(0.0, Double(a.cs - startCs) * invLen))
            let s1 = min(1.0, max(s0, Double(b.cs - startCs) * invLen))
            movingLegs.append(KaraokeGuideTrailSegment(
                s0: s0, s1: s1, startCs: a.cs, fullCs: b.cs,
                p0: a.point, p1: b.point,
                clipAxis: segmentClipAxis(from: a.point, to: b.point, unit: unit),
                isLinearMotion: true
            ))
        }
        if movingLegs.isEmpty {
            return trailSegments(maxCount: max(1, path.count), unit: unit).first
        }
        return movingLegs.first { share <= $0.s1 + 1e-6 } ?? movingLegs.last
    }

    /// Returns a strictly trailing-or-lateral drift vector so particles never chase or overtake the guide.
    func trailingDrift(back: Double, up: Double = 0, normal: Double = 0, at share: Double) -> CGVector {
        let t = tangent(at: share)
        let n = self.normal(at: share)
        let u = upVector
        let backDist = max(0, back)
        return CGVector(
            dx: -t.dx * backDist + u.dx * up + n.dx * normal,
            dy: -t.dy * backDist + u.dy * up + n.dy * normal
        )
    }
}

extension KaraokeGuideTrailShapes {
    /// Slices an evenly-sampled polyline (`0...1`) to the exact sub-interval `[s0, s1]`, preserving every interior vertex.
    static func slicePolyline(_ pts: [CGPoint], from s0: Double, to s1: Double) -> [CGPoint] {
        guard pts.count >= 2 else { return pts }
        let a = min(1.0, max(0.0, s0)), b = min(1.0, max(a, s1))
        guard b > a + 1e-6 else { return [] }
        let lastIdx = Double(pts.count - 1)
        func sample(_ s: Double) -> CGPoint {
            let u = s * lastIdx
            let i0 = min(pts.count - 1, max(0, Int(floor(u))))
            let i1 = min(pts.count - 1, i0 + 1)
            let f = u - Double(i0)
            return CGPoint(
                x: pts[i0].x + (pts[i1].x - pts[i0].x) * f,
                y: pts[i0].y + (pts[i1].y - pts[i0].y) * f
            )
        }
        var out: [CGPoint] = [sample(a)]
        for idx in 1..<(pts.count - 1) {
            let s = Double(idx) / lastIdx
            if s > a + 1e-6 && s < b - 1e-6 {
                out.append(pts[idx])
            }
        }
        out.append(sample(b))
        return out
    }

    /// Computes a world-space bounding box covering `contours` (plus optional `drift`, peak scaling around center, and blur halo).
    static func visualBounds(
        of contours: [[CGPoint]], drift: CGVector = .zero, peakScale: Double = 1.0, blur: Double = 0, extraPad: Double = 0
    ) -> CGRect? {
        var minX = Double.greatestFiniteMagnitude, minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        var count = 0
        for contour in contours {
            for pt in contour where pt.x.isFinite && pt.y.isFinite {
                minX = min(minX, pt.x); maxX = max(maxX, pt.x)
                minY = min(minY, pt.y); maxY = max(maxY, pt.y)
                count += 1
            }
        }
        guard count > 0 else { return nil }
        let cx = (minX + maxX) * 0.5, cy = (minY + maxY) * 0.5
        let scale = max(1.0, peakScale)
        let hw = (maxX - minX) * 0.5 * scale, hh = (maxY - minY) * 0.5 * scale
        let sx1 = min(cx - hw, cx - hw + drift.dx)
        let sx2 = max(cx + hw, cx + hw + drift.dx)
        let sy1 = min(cy - hh, cy - hh + drift.dy)
        let sy2 = max(cy + hh, cy + hh + drift.dy)
        let pad = ceil(max(2.0, blur * 2.5)) + 2.0 + max(0, extraPad)
        return CGRect(x: sx1 - pad, y: sy1 - pad, width: (sx2 - sx1) + pad * 2, height: (sy2 - sy1) + pad * 2)
    }
}

// MARK: - Flash-style segmented & stamp emitters on KaraokeLineAnimator

extension KaraokeLineAnimator {
    /// Adaptive segment count for continuous trails: rich smoothness on normal lines and looping paths, graceful compression under budget pressure.
    func trailSegmentCount(for hop: KaraokeGuideHopArc, layersPerSegment: Int, limit: Int, preferred: Int = 6) -> Int {
        guard limit > 0 else { return 0 }
        let layers = max(1, layersPerSegment)
        let affordable = max(1, limit / layers)
        let timeCap = max(2, hop.length / 3)
        let baseTarget = min(timeCap, detail.isThin ? min(preferred, 4) : preferred)
        let loopBoost = hop.hasLoopOrReversal ? min(timeCap, min(max(baseTarget, hop.path.count - 1), detail.isThin ? 6 : 10)) : baseTarget
        return min(affordable, max(1, loopBoost))
    }

    /// Computes ASS `\clip` (and optional progressive `\t(\clip)`) tags keeping an event strictly behind the guide at every millisecond.
    private func segmentClipTags(
        box: CGRect, axis: KaraokeGuideTrailSegment.ClipAxis,
        pStart: CGPoint, pEnd: CGPoint, growMs: Int, isLinear: Bool
    ) -> (initial: String, grow: String) {
        let rx1 = Int(floor(box.minX)), ry1 = Int(floor(box.minY))
        let rx2 = Int(ceil(box.maxX)), ry2 = Int(ceil(box.maxY))

        switch axis {
        case .xPositive:
            let x0 = Int(floor(pStart.x)), x1 = max(x0, Int(floor(pEnd.x)))
            let minX = min(rx1, x0)
            if isLinear && growMs > 0 && x1 > x0 {
                return ("\\clip(\(minX),\(ry1),\(x0),\(ry2))", "\\t(0,\(growMs),\\clip(\(minX),\(ry1),\(x1),\(ry2)))")
            }
            return ("\\clip(\(min(rx1, x1)),\(ry1),\(x1),\(ry2))", "")
        case .xNegative:
            let x0 = Int(ceil(pStart.x)), x1 = min(x0, Int(ceil(pEnd.x)))
            let maxX = max(rx2, x0)
            if isLinear && growMs > 0 && x1 < x0 {
                return ("\\clip(\(x0),\(ry1),\(maxX),\(ry2))", "\\t(0,\(growMs),\\clip(\(x1),\(ry1),\(maxX),\(ry2)))")
            }
            return ("\\clip(\(x1),\(ry1),\(max(rx2, x1)),\(ry2))", "")
        case .yPositive:
            let y0 = Int(floor(pStart.y)), y1 = max(y0, Int(floor(pEnd.y)))
            let minY = min(ry1, y0)
            if isLinear && growMs > 0 && y1 > y0 {
                return ("\\clip(\(rx1),\(minY),\(rx2),\(y0))", "\\t(0,\(growMs),\\clip(\(rx1),\(minY),\(rx2),\(y1)))")
            }
            return ("\\clip(\(rx1),\(min(ry1, y1)),\(rx2),\(y1))", "")
        case .yNegative:
            let y0 = Int(ceil(pStart.y)), y1 = min(y0, Int(ceil(pEnd.y)))
            let maxY = max(ry2, y0)
            if isLinear && growMs > 0 && y1 < y0 {
                return ("\\clip(\(rx1),\(y0),\(rx2),\(maxY))", "\\t(0,\(growMs),\\clip(\(rx1),\(y1),\(rx2),\(maxY)))")
            }
            return ("\\clip(\(rx1),\(y1),\(rx2),\(max(ry2, y1)))", "")
        }
    }

    /// Emits one Flash-style following trail segment strictly behind the guide, brightest at the head and fading cleanly toward the tail.
    func trailingSegmentEvent(
        segment: KaraokeGuideTrailSegment, hop: KaraokeGuideHopArc, layer: Int,
        contours: [[CGPoint]], drift: CGVector = .zero,
        color: String, opacity: Double, blur: Double = 0, peakScale: Double = 1.0, extraTags: String = ""
    ) -> KaraokeAnimatedEvent? {
        guard let placed = Self.placedDrawing(contours),
              let box = KaraokeGuideTrailShapes.visualBounds(of: contours, drift: drift, peakScale: peakScale, blur: blur)
        else { return nil }

        let timing = hop.trailTiming
        let useLinear = segment.isLinearMotion && segment.fullCs > segment.startCs
        let startCs = max(0, min(durationCs, useLinear ? segment.startCs : segment.fullCs))
        let endCs = timing.endCs(fullCs: segment.fullCs, endShare: segment.s1, hopEndCs: hop.endCs, durationCs: durationCs)
        guard endCs > startCs else { return nil }

        let lifeMs = (endCs - startCs) * 10
        let growMs = useLinear ? min(lifeMs, max(0, (segment.fullCs - startCs) * 10)) : 0
        let clip = segmentClipTags(
            box: box, axis: segment.clipAxis,
            pStart: segment.p0, pEnd: segment.p1, growMs: growMs, isLinear: useLinear
        )
        let blurStr = blur > 0 ? Self.blurTag(blur) : ""
        let alpha = Self.assAlpha(opacity)
        let to = CGPoint(x: placed.center.x + drift.dx, y: placed.center.y + drift.dy)
        let place = (abs(drift.dx) < 0.05 && abs(drift.dy) < 0.05)
            ? "\\pos(\(Self.pixels(placed.center.x)),\(Self.pixels(placed.center.y)))"
            : "\\move(\(Self.pixels(placed.center.x)),\(Self.pixels(placed.center.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))"
        return KaraokeAnimatedEvent(
            startCs: startCs, endCs: endCs, layer: layer,
            text: "{\\an5\(place)\\1c\(color)\\1a\(alpha)\\bord0\\shad0\(blurStr)\\fad(0,\(lifeMs))\(clip.initial)\(clip.grow)\(extraTags)\\p1}\(placed.drawing){\\p0}"
        )
    }

    /// Computes exact `(startCs, endCs, clipTags)` for a discrete stamp/particle at `share` with visual bounding box `box`.
    func trailingStampSchedule(
        forBox box: CGRect, share: Double, hop: KaraokeGuideHopArc
    ) -> (startCs: Int, endCs: Int, clipTags: String)? {
        guard hop.length > 0 else { return nil }
        let s = min(0.99, max(0.01, share))
        guard let seg = hop.segmentContaining(share: s, unit: unit) else { return nil }

        let rawAppear = hop.startCs + Int(ceil(Double(hop.length) * s - 1e-9))
        let appearCs = seg.isLinearMotion ? max(seg.startCs, min(seg.fullCs, rawAppear)) : seg.fullCs
        let timing = hop.trailTiming
        let endCs = timing.endCs(fullCs: appearCs, endShare: s, hopEndCs: hop.endCs, durationCs: durationCs)
        guard appearCs >= 0, endCs > appearCs, endCs <= durationCs else { return nil }

        let appearShare = Double(appearCs - hop.startCs) / Double(hop.length)
        let guideAtAppear = hop.point(at: appearShare)

        // Determine if and when the guide clears the stamp's leading edge within this monotonic segment.
        let useLinear = seg.isLinearMotion && seg.fullCs > appearCs
        let segDur = max(1, seg.fullCs - appearCs)
        let lifeMs = (endCs - appearCs) * 10
        let growMs: Int
        let pEnd: CGPoint

        if useLinear {
            let leadCoord: Double
            let g0: Double, g1: Double
            switch seg.clipAxis {
            case .xPositive: (leadCoord, g0, g1) = (box.maxX, guideAtAppear.x, seg.p1.x)
            case .xNegative: (leadCoord, g0, g1) = (box.minX, guideAtAppear.x, seg.p1.x)
            case .yPositive: (leadCoord, g0, g1) = (box.maxY, guideAtAppear.y, seg.p1.y)
            case .yNegative: (leadCoord, g0, g1) = (box.minY, guideAtAppear.y, seg.p1.y)
            }
            let span = g1 - g0
            let needed = leadCoord - g0
            let sameDir = (span > 0.001 && needed > 0) || (span < -0.001 && needed < 0)
            if !sameDir {
                // Stamp leading edge is already strictly behind the guide at `appearCs`!
                growMs = 0
                pEnd = guideAtAppear
            } else {
                let frac = min(1.0, max(0.0, needed / span))
                let clearCs = appearCs + Int(ceil(Double(segDur) * frac - 1e-9))
                growMs = min(lifeMs, max(0, (clearCs - appearCs) * 10))
                let endShare = Double(min(seg.fullCs, clearCs) - hop.startCs) / Double(hop.length)
                pEnd = hop.point(at: endShare)
            }
        } else {
            growMs = 0
            pEnd = seg.isLinearMotion ? guideAtAppear : seg.p1
        }

        let clip = segmentClipTags(
            box: box, axis: seg.clipAxis,
            pStart: guideAtAppear, pEnd: pEnd, growMs: growMs, isLinear: growMs > 0
        )
        return (appearCs, endCs, clip.initial + clip.grow)
    }

    /// Emits a discrete stamp or drifting particle strictly behind the guide at `share`, brightest on reveal and fading cleanly toward the tail.
    func trailingStampEvent(
        share: Double, hop: KaraokeGuideHopArc, layer: Int,
        contours: [[CGPoint]], drift: CGVector = .zero,
        color: String, opacity: Double, blur: Double = 0,
        peakScale: Double = 1.0, rotationPad: Double = 0,
        extraTags: String = "", lifeTags: ((Int) -> String)? = nil
    ) -> KaraokeAnimatedEvent? {
        guard let placed = Self.placedDrawing(contours),
              let box = KaraokeGuideTrailShapes.visualBounds(
                  of: contours, drift: drift, peakScale: peakScale, blur: blur, extraPad: rotationPad
              ),
              let sched = trailingStampSchedule(forBox: box, share: share, hop: hop)
        else { return nil }
        let lifeMs = (sched.endCs - sched.startCs) * 10
        let blurStr = blur > 0 ? Self.blurTag(blur) : ""
        let alpha = Self.assAlpha(opacity)
        let to = CGPoint(x: placed.center.x + drift.dx, y: placed.center.y + drift.dy)
        let place = (abs(drift.dx) < 0.05 && abs(drift.dy) < 0.05)
            ? "\\pos(\(Self.pixels(placed.center.x)),\(Self.pixels(placed.center.y)))"
            : "\\move(\(Self.pixels(placed.center.x)),\(Self.pixels(placed.center.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))"
        let dynamicTags = lifeTags?(lifeMs) ?? extraTags
        return KaraokeAnimatedEvent(
            startCs: sched.startCs, endCs: sched.endCs, layer: layer,
            text: "{\\an5\(place)\\1c\(color)\\1a\(alpha)\\bord0\\shad0\(blurStr)\\fad(0,\(lifeMs))\(sched.clipTags)\(dynamicTags)\\p1}\(placed.drawing){\\p0}"
        )
    }

    /// Emits a landing-only marker (e.g., Neon Laser Sightline reticle, Red Thread knot, Treasure Map X) starting strictly at `hop.endCs`.
    func landingMarkerEvent(
        hop: KaraokeGuideHopArc, layer: Int, contours: [[CGPoint]],
        color: String, opacity: Double, blur: Double = 0,
        durationCs overrideCs: Int? = nil, lifeTags: ((Int) -> String)? = nil
    ) -> KaraokeAnimatedEvent? {
        let startCs = hop.endCs
        let markerSpan = overrideCs ?? max(12, hop.trailTiming.postLandCs)
        let endCs = min(durationCs, startCs + markerSpan)
        guard startCs >= 0, endCs > startCs, let placed = Self.placedDrawing(contours) else { return nil }
        let lifeMs = (endCs - startCs) * 10
        let blurStr = blur > 0 ? Self.blurTag(blur) : ""
        let alpha = Self.assAlpha(opacity)
        let extra = lifeTags?(lifeMs) ?? ""
        return KaraokeAnimatedEvent(
            startCs: startCs, endCs: endCs, layer: layer,
            text: "{\\an5\\pos(\(Self.pixels(placed.center.x)),\(Self.pixels(placed.center.y)))\\1c\(color)\\1a\(alpha)\\bord0\\shad0\(blurStr)\\fad(0,\(lifeMs))\(extra)\\p1}\(placed.drawing){\\p0}"
        )
    }
}
