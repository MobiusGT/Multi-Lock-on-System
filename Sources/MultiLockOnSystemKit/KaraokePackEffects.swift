import CoreGraphics
import Foundation

func packBound(_ value: Double, _ range: ClosedRange<Double>, _ fallback: Double = 0) -> Double {
    value.isFinite ? min(range.upperBound, max(range.lowerBound, value)) : fallback
}

func packHex(_ value: String?) -> String? {
    guard let value, value.utf8.count == 7, value.first == "#",
          value.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
    return value.uppercased()
}

public struct KaraokePackMovement: Identifiable, PackItem {
    public enum CurveProfile: String, Codable, CaseIterable, Sendable {
        case parabolicArc, flatGlide, highFloat, doubleHop, tripleStep, zigzagWeave, figureEight, pendulumSwing
        case boomerangLoop, ceilingBounce, diveTunnel, blinkWarp, stepStaircase, hoverSkim, spikeDrop
        case spiralOrbit, waveSurf, dashLean, tumbleRoll, slingshotSnap
    }
    public enum CompanionMode: String, Codable, CaseIterable, Sendable {
        case single, twinOrbit, relayPass, afterimageEcho, mirrorGhost
    }
    public enum PropAccent: String, Codable, CaseIterable, Sendable {
        case none, tetherLine, airRings, landingSparks, speedStreaks, dustPuff, shadowUnder, ribbonTail, haloPulse
    }
    /// Interior poses in fractions of hop duration and distance, with lift in 720p pixels.
    public struct Keyframe: Codable, Hashable, Sendable {
        public var time, progress, lift, tiltDeg: Double
        public init(time: Double, progress: Double, lift: Double, tiltDeg: Double = 0) {
            (self.time, self.progress, self.lift, self.tiltDeg) = (time, progress, lift, tiltDeg)
        }
    }

    public var id, title, help, groupTitle: String
    public var themeBucket: KaraokeSearchTheme
    public var keywords, searchAliases: [String]
    public var curveProfile: CurveProfile
    public var companionMode: CompanionMode
    public var propAccent: PropAccent
    public var peakLift, lateralDrift, oscillations, tiltPeakDeg, yawTurns, squashX, squashY, hangBias: Double
    public var midAlpha, segments: Int
    public var staysOnPlane: Bool
    public var accentColorHex: String?
    public var keyframes: [Keyframe]?

    public init(id: String, title: String, help: String = "", themeBucket: KaraokeSearchTheme = .packs, groupTitle: String = "",
                keywords: [String] = [], searchAliases: [String] = [], curveProfile: CurveProfile = .parabolicArc,
                companionMode: CompanionMode = .single, propAccent: PropAccent = .none,
                peakLift: Double = 24, lateralDrift: Double = 0, oscillations: Double = 2, tiltPeakDeg: Double = 0,
                yawTurns: Double = 0, squashX: Double = 1, squashY: Double = 1, hangBias: Double = 0,
                midAlpha: Int = 0, segments: Int = 10, staysOnPlane: Bool = false, accentColorHex: String? = nil,
                keyframes: [Keyframe]? = nil) {
        (self.id, self.title, self.help, self.themeBucket, self.groupTitle) = (id, title, help, themeBucket, groupTitle)
        (self.keywords, self.searchAliases) = (keywords, searchAliases)
        (self.curveProfile, self.companionMode, self.propAccent) = (curveProfile, companionMode, propAccent)
        (self.peakLift, self.lateralDrift, self.oscillations, self.tiltPeakDeg) = (peakLift, lateralDrift, oscillations, tiltPeakDeg)
        (self.yawTurns, self.squashX, self.squashY, self.hangBias) = (yawTurns, squashX, squashY, hangBias)
        (self.midAlpha, self.segments, self.staysOnPlane, self.accentColorHex) = (midAlpha, segments, staysOnPlane, accentColorHex)
        self.keyframes = keyframes
    }

    public func clamped() -> Self {
        var copy = cleanedMetadata()
        copy.help = KaraokePackCodec.clean(help, 320)
        copy.peakLift = packBound(peakLift, 0...64)
        copy.lateralDrift = packBound(lateralDrift, -28...28)
        copy.oscillations = packBound(oscillations, 0...6)
        copy.tiltPeakDeg = packBound(tiltPeakDeg, -720...720)
        copy.yawTurns = packBound(yawTurns, 0...4)
        copy.squashX = packBound(squashX, 0.55...1.65, 1)
        copy.squashY = packBound(squashY, 0.55...1.65, 1)
        copy.hangBias = packBound(hangBias, -0.35...0.35)
        copy.midAlpha = min(255, max(0, midAlpha))
        copy.segments = min(14, max(2, segments))
        copy.accentColorHex = packHex(accentColorHex)
        copy.keyframes = keyframes?.prefix(16).map {
            Keyframe(time: packBound($0.time, 0...1), progress: packBound($0.progress, -0.5...1.5),
                     lift: packBound($0.lift, -64...64), tiltDeg: packBound($0.tiltDeg, -720...720))
        }.sorted { $0.time < $1.time }
        return copy
    }

    var drawsParticles: Bool { propAccent == .landingSparks || propAccent == .dustPuff }
}

public struct KaraokePackTrail: Identifiable, PackItem {
    public enum RenderStyle: String, Codable, CaseIterable, Sendable {
        case ribbon, doubleRibbon, dottedBeads, dashedLine, sparkleWake, stampTrail, petalStream, flameExhaust
        case lightningArc, inkBrush, prismSpectrum, pixelBlocks, ringPulses, sineWave, braidHelix, landingMarkers
        case shardScatter, bubbleWake
    }
    public enum StampShape: String, Codable, CaseIterable, Sendable {
        case disc, square, diamond, triangle, hexagon, star, spark, ring, petal, flame
        case shard, blossom, butterfly, bird, fish, puzzle, cross, bolt, arrow, heart
    }
    public var allowSystemFontFallback: Bool { false }
    public var id, title, help, groupTitle: String
    public var themeBucket: KaraokeSearchTheme
    public var keywords, searchAliases: [String]
    public var renderStyle: RenderStyle
    public var stampShape: StampShape
    public var primaryColorHex: String
    public var secondaryColorHex, accentColorHex: String?
    public var widthPx, blur, opacity: Double
    public var density: Int
    public var tailScale, driftSpeedPx, driftVerticalPx, waveAmplitudePx, waveCycles, spinDeg: Double
    public var taperTail, landingBurst, usesParticlesLayer: Bool

    public init(id: String, title: String, help: String = "", themeBucket: KaraokeSearchTheme = .packs, groupTitle: String = "",
                keywords: [String] = [], searchAliases: [String] = [], renderStyle: RenderStyle = .ribbon,
                stampShape: StampShape = .star, primaryColorHex: String = "#FFFFFF", secondaryColorHex: String? = nil,
                accentColorHex: String? = nil, widthPx: Double = 3, blur: Double = 0, opacity: Double = 0.85, density: Int = 6,
                tailScale: Double = 0.7, driftSpeedPx: Double = 0, driftVerticalPx: Double = 0, waveAmplitudePx: Double = 4,
                waveCycles: Double = 2, spinDeg: Double = 0, taperTail: Bool = true, landingBurst: Bool = false,
                usesParticlesLayer: Bool = false) {
        (self.id, self.title, self.help, self.themeBucket, self.groupTitle) = (id, title, help, themeBucket, groupTitle)
        (self.keywords, self.searchAliases) = (keywords, searchAliases)
        (self.renderStyle, self.stampShape) = (renderStyle, stampShape)
        (self.primaryColorHex, self.secondaryColorHex, self.accentColorHex) = (primaryColorHex, secondaryColorHex, accentColorHex)
        (self.widthPx, self.blur, self.opacity, self.density, self.tailScale) = (widthPx, blur, opacity, density, tailScale)
        (self.driftSpeedPx, self.driftVerticalPx, self.waveAmplitudePx) = (driftSpeedPx, driftVerticalPx, waveAmplitudePx)
        (self.waveCycles, self.spinDeg, self.taperTail) = (waveCycles, spinDeg, taperTail)
        (self.landingBurst, self.usesParticlesLayer) = (landingBurst, usesParticlesLayer)
    }

    public func clamped() -> Self {
        var copy = cleanedMetadata()
        copy.help = KaraokePackCodec.clean(help, 320)
        copy.primaryColorHex = packHex(primaryColorHex) ?? "#FFFFFF"
        copy.secondaryColorHex = packHex(secondaryColorHex)
        copy.accentColorHex = packHex(accentColorHex)
        copy.widthPx = packBound(widthPx, 1...10, 3)
        copy.blur = packBound(blur, 0...10)
        copy.opacity = packBound(opacity, 0.15...1, 0.85)
        copy.density = min(10, max(2, density))
        copy.tailScale = packBound(tailScale, 0.4...1.5, 1)
        copy.driftSpeedPx = packBound(driftSpeedPx, 0...36)
        copy.driftVerticalPx = packBound(driftVerticalPx, -28...28)
        copy.waveAmplitudePx = packBound(waveAmplitudePx, 0...14)
        copy.waveCycles = packBound(waveCycles, 0...6)
        copy.spinDeg = packBound(spinDeg, -360...360)
        return copy
    }

    var loose: Bool {
        switch renderStyle {
        case .sparkleWake, .petalStream, .flameExhaust, .pixelBlocks, .shardScatter, .bubbleWake: true
        default: usesParticlesLayer
        }
    }
    var drawsParticles: Bool { loose || landingBurst }
}

extension KaraokePackMovement {
    /// Fractions are evaluated in guide space. Endpoints always belong to the optical contacts.
    private func pose(_ t: Double) -> (progress: Double, lift: Double, tilt: Double, alpha: Int) {
        let u = t + hangBias * sin(2 * .pi * t) / .pi
        let arch = 4 * u * (1 - u), wave = sin(2 * .pi * oscillations * u)
        var p = u, height = arch, tilt = tiltPeakDeg * arch, alpha = Int((Double(midAlpha) * arch).rounded())
        switch curveProfile {
        case .parabolicArc: break
        case .flatGlide: height = 0
        case .highFloat: height = sqrt(arch)
        case .doubleHop: height = abs(sin(2 * .pi * u))
        case .tripleStep: height = abs(sin(3 * .pi * u)) * (1 - 0.45 * u)
        case .zigzagWeave: height = arch * (0.5 + asin(wave) / .pi)
        case .figureEight: p += 0.3 * sin(2 * .pi * u); height = arch * (0.5 + 0.5 * sin(4 * .pi * u))
        case .pendulumSwing: p = 0.5 - 0.5 * cos(.pi * u); height = arch * (1 - 0.8 * arch)
        case .boomerangLoop: p += 0.52 * sin(.pi * u); height = arch * (1 - u)
        case .ceilingBounce: height = 1 - abs(1 - 1.5 * arch)
        case .diveTunnel: height = -arch
        case .blinkWarp:
            p = u < 0.5 ? 0 : 1
            height = 0
            if (0.3...0.7).contains(u) { alpha = 255 }
        case .stepStaircase: p = floor(4 * u) / 4; height = (ceil(4 * u) / 4) * (1 - u)
        case .hoverSkim: height = arch * (0.18 + 0.08 * wave)
        case .spikeDrop: height = u < 0.8 ? u / 0.8 : 5 * (1 - u)
        case .spiralOrbit: p += 0.2 * arch * wave; height = arch * (0.6 + 0.4 * cos(2 * .pi * oscillations * u))
        case .waveSurf: height = arch * (0.65 + 0.35 * wave)
        case .dashLean: p = 1 - pow(1 - u, 3); height = 0.15 * arch; tilt -= 32 * arch
        case .tumbleRoll: height = 0.4 * arch; tilt -= 360 * u
        case .slingshotSnap: p = u * u - 0.3 * sin(2 * .pi * u); height = arch * u
        }
        return (p, peakLift * height, tilt, alpha)
    }

    func frames(_ arc: KaraokeGuideHopArc, unit: Double, slots: Int, spin: Double,
                clearance: (CGSize, Double) -> Double) -> [KaraokeGuideFrame] {
        let normal = CGSize(width: 1, height: 1), rest = clearance(normal, 0)
        let waypoints = (keyframes ?? []).filter { $0.time > 0 && $0.time < 1 }
        let requested = waypoints.isEmpty ? segments : min(segments, waypoints.count + 1)
        let count = max(1, min(arc.length, requested, companionMode == .single ? slots : slots / 2))
        var previous = arc.startCs - 1
        return (0...count).map { i in
            let endpoint = i == 0 || i == count
            let fraction = Double(i) / Double(count)
            let frame = endpoint || waypoints.isEmpty ? nil : waypoints[i * (waypoints.count + 1) / count - 1]
            let t = frame?.time ?? fraction
            let cs = min(arc.endCs - (count - i), max(previous + 1, arc.startCs + Int((Double(arc.length) * t).rounded())))
            previous = cs
            let pose = pose(t), p = frame?.progress ?? pose.progress, arch = 4 * t * (1 - t)
            let angle = (frame?.tiltDeg ?? pose.tilt) * arc.direction + spin * t
            let size = CGSize(width: 1 + (squashX - 1) * arch, height: 1 + (squashY - 1) * arch)
            let base = CGPoint(x: arc.from.x + (arc.to.x - arc.from.x) * p, y: arc.from.y + (arc.to.y - arc.from.y) * p)
            let lift = staysOnPlane ? 0 : (frame?.lift ?? pose.lift) * unit
            let point = arc.translated(base, along: unit * lateralDrift * arch * arc.direction,
                                       up: lift + clearance(size, angle) - rest)
            return KaraokeGuideFrame(cs: cs, point: endpoint ? (i == 0 ? arc.from : arc.to) : point,
                                     angle: angle, yaw: yawTurns * 360 * t, scale: size, alpha: endpoint ? 0 : pose.alpha)
        }
    }
}

extension KaraokeLineAnimator {
    func packLegs(_ movement: KaraokePackMovement, arc: KaraokeGuideHopArc, slots: Int, radius: Double) -> [Leg] {
        // The built-in blink is binary. Supply the continuous alpha track separately.
        var opaque = arc
        for i in opaque.path.indices { opaque.path[i].alpha = 0 }
        var legs = movementLegs(.classicHop, arc: opaque, waiting: arc.from, slots: slots)
        for i in legs.indices {
            let a = arc.path[i], b = arc.path[i + 1]
            if a.alpha != 0 || b.alpha != 0 {
                func alpha(_ value: Int) -> String { String(format: "\\alpha&H%02X&", value) }
                legs[i].transforms += alpha(a.alpha) + "\\t(0,\((b.cs - a.cs) * 10),\(alpha(b.alpha)))"
            }
        }
        guard movement.companionMode != .single, slots >= legs.count * 2 else { return legs }
        func companion(_ point: CGPoint, _ cs: Int) -> CGPoint {
            let t = Double(cs - arc.startCs) / Double(arc.length)
            switch movement.companionMode {
            case .twinOrbit:
                return arc.translated(point, along: 2 * radius * cos(2 * .pi * t), up: 2 * radius * sin(2 * .pi * t))
            case .relayPass: return t < 0.5 ? arc.to : arc.from
            case .afterimageEcho: return arc.point(at: max(0, t - 0.16))
            case .mirrorGhost:
                return CGPoint(x: 2 * arc.middle.x - point.x, y: 2 * arc.middle.y - point.y)
            case .single: return point
            }
        }
        let others = legs.map { leg in
            var other = leg
            other.from = companion(leg.from, leg.startCs)
            other.to = companion(leg.to, leg.endCs)
            other.transforms += movement.companionMode == .afterimageEcho ? "\\alpha&HAD&" : "\\alpha&H68&"
            return other
        }
        return legs + others
    }
}

extension KaraokePackTrail.StampShape {
    /// Original CC0 contours, in the same coordinates as the flight. No font lookup.
    func contours(_ p: CGPoint, radius r: Double, angle: Double) -> [[CGPoint]] {
        typealias Shape = KaraokeGuideTrailShapes
        func polygon(_ points: [(Double, Double)]) -> [[CGPoint]] {
            [Shape.orientedPolygon(center: p, local: points, angle: angle, scale: r)]
        }
        switch self {
        case .disc: return [KaraokeLineAnimator.discPoints(center: p, radius: r)]
        case .square: return [KaraokeLineAnimator.rotatedBox(center: p, halfW: r, halfH: r, angle: angle)]
        case .diamond: return [Shape.diamondPoints(center: p, halfW: r, halfH: 1.4 * r, angle: angle)]
        case .triangle: return [Shape.trianglePoints(center: p, radius: r, angle: angle)]
        case .hexagon: return [Shape.hexPoints(center: p, radius: r, angle: angle)]
        case .star, .spark: return [Shape.starPoints(center: p, outerR: r, innerR: 0.35 * r, points: self == .star ? 5 : 4, angle: angle)]
        case .ring: return Shape.ringContours(center: p, rx: r, ry: r, thickness: 0.3 * r)
        case .petal: return [Shape.ellipsePoints(center: p, rx: r, ry: r * 0.45, angle: angle)]
        case .flame: return polygon([(-1.7,0),(-0.3,-0.8),(0,-0.45),(0.55,-0.7),(1,0),(0.5,0.75),(-0.2,0.6)])
        case .shard: return polygon([(-1.6,0),(0.6,-0.45),(1,0.5)])
        case .blossom: return Shape.blossomContours(center: p, radius: r, angle: angle)
        case .butterfly: return Shape.butterflyContours(center: p, span: 2 * r, angle: angle)
        case .bird: return Shape.paperBirdContours(center: p, span: 2 * r, angle: angle)
        case .fish: return [Shape.fishWaveContour(center: p, length: 2 * r, height: r, angle: angle)]
        case .puzzle: return [Shape.puzzleTileContour(center: p, half: r, angle: angle, tabSign: 1)]
        case .cross: return [angle, angle + .pi / 2].map { KaraokeLineAnimator.rotatedBox(center: p, halfW: r, halfH: 0.3 * r, angle: $0) }
        case .bolt: return polygon([(0,-1.4),(-0.8,0.2),(-0.1,0.2),(-0.4,1.4),(0.8,-0.2),(0.1,-0.2)])
        case .arrow: return polygon([(-1,-1),(1,0),(-1,1),(-0.45,0)])
        case .heart: return polygon([(0,1),(-1,0),(-1,-0.6),(-0.55,-1),(0,-0.5),(0.55,-1),(1,-0.6),(1,0)])
        }
    }
}

extension KaraokePackTrail {
    var strands: Int {
        switch renderStyle {
        case .prismSpectrum: 3
        case .doubleRibbon, .braidHelix: 2
        default: 1
        }
    }

    private var stamp: StampShape? {
        switch renderStyle {
        case .dottedBeads: .disc
        case .sparkleWake: .spark
        case .stampTrail: stampShape
        case .petalStream: .petal
        case .flameExhaust: .flame
        case .pixelBlocks: .square
        case .ringPulses, .bubbleWake: .ring
        case .shardScatter: .shard
        default: nil
        }
    }

    func drift(on segment: KaraokeGuideTrailSegment, unit: Double) -> CGVector {
        // The perpendicular component has zero forward projection, even in a dive or reversal.
        let v = segment.travelUnit
        return CGVector(dx: (-v.dx * driftSpeedPx + v.dy * driftVerticalPx) * unit,
                        dy: (-v.dy * driftSpeedPx - v.dx * driftVerticalPx) * unit)
    }

    func draw(_ hop: KaraokeGuideHopArc, animator: KaraokeLineAnimator, layer: Int, limit: Int) -> [KaraokeAnimatedEvent] {
        guard limit > 0 else { return [] }
        let unit = animator.unit, width = widthPx * unit, blur = min(10, blur * unit)
        let ink = ASSExporter.assColorCode(fromHex: primaryColorHex) ?? "&HFFFFFF&"
        let other = secondaryColorHex.flatMap { ASSExporter.assColorCode(fromHex: $0) } ?? ink
        let accent = accentColorHex.flatMap { ASSExporter.assColorCode(fromHex: $0) } ?? other
        let palette = [ink, other, accent]
        let baseLayer = loose ? KaraokeLayerOrder.particles : layer
        var events = [KaraokeAnimatedEvent]()
        if renderStyle == .landingMarkers || landingBurst {
            let shape: StampShape = landingBurst ? .spark : stampShape
            if let event = animator.landingMarkerEvent(hop: hop, layer: landingBurst ? KaraokeLayerOrder.particles : baseLayer,
                contours: shape.contours(hop.to, radius: 2.5 * width, angle: 0), color: accent, opacity: opacity, blur: blur,
                lifeTags: { "\\t(0,\($0),\\fscx170\\fscy170)" }) { events.append(event) }
            if renderStyle == .landingMarkers { return events }
        }
        let room = limit - events.count
        guard room > 0 else { return events }
        let seed = animator.seed ^ KaraokeDice.seed(id)
        if let stamp {
            let count = min(density, room, max(1, hop.length / 2))
            for index in 0..<count {
                let s = KaraokeGuideHopArc.stampShare(index: index, count: count)
                guard let segment = hop.segmentContaining(share: s, unit: unit) else { continue }
                var dice = KaraokeDice(seed: seed, syllable: hop.hopIndex, particle: index)
                let jitter = loose ? dice.between(-1, 1) : 0
                let p = hop.translated(hop.point(at: s), up: jitter * waveAmplitudePx * unit)
                let angle = atan2(segment.travelUnit.dy, segment.travelUnit.dx) + jitter * 0.65
                let radius = width * (stamp == .disc ? 0.7 : 1.35) * (loose ? dice.between(0.65, 1.2) : 1)
                let scale = renderStyle == .ringPulses ? 2.0 : taperTail ? tailScale : 1
                let size = KaraokeLineAnimator.pixels(scale * 100)
                let turn = KaraokeLineAnimator.pixels(spinDeg)
                if let event = animator.trailingStampEvent(share: s, hop: hop, layer: baseLayer,
                    contours: stamp.contours(p, radius: radius, angle: angle), drift: drift(on: segment, unit: unit),
                    color: palette[index % 3], opacity: opacity, blur: blur, peakScale: max(1, scale), rotationPad: 2 * radius,
                    lifeTags: { "\\t(0,\($0),\\fscx\(size)\\fscy\(size)\\frz\(turn))" }) { events.append(event) }
            }
            return events
        }

        // Never merge across a turn to meet a tight budget. Thin out entire slices instead.
        let bands = min(strands, room)
        let target = animator.trailSegmentCount(for: hop, layersPerSegment: bands, limit: room, preferred: density)
        let slices = hop.trailSegments(maxCount: max(target, hop.path.count - 1), unit: unit)
        let count = min(room / bands, slices.count)
        for i in 0..<count {
            let segment = slices[i * slices.count / count]
            for band in 0..<bands {
                let side = Double(band) - Double(bands - 1) / 2
                let spread = waveAmplitudePx * unit
                let start = renderStyle == .dashedLine ? segment.s0 + (segment.s1 - segment.s0) * 0.32 : segment.sampleStart
                let points = (0...6).map { step -> CGPoint in
                    let s = start + (segment.s1 - start) * Double(step) / 6
                    let wave = sin(s * 2 * .pi * waveCycles)
                    var offset = side * width * 1.4
                    switch renderStyle {
                    case .sineWave: offset = wave * spread
                    case .braidHelix: offset = wave * spread * side * 2
                    case .lightningArc where step > 0 && step < 6:
                        var dice = KaraokeDice(seed: seed, syllable: hop.hopIndex, particle: i * 7 + step)
                        offset = dice.between(-spread, spread)
                    default: break
                    }
                    return hop.translated(hop.point(at: s), up: offset)
                }
                let half = width * (renderStyle == .inkBrush ? 1 : 0.5)
                let tip = renderStyle == .inkBrush ? 0.15 : 1.0
                let contour = KaraokeGuideTrailShapes.taperedRibbon(points, startHW: half * (taperTail ? tailScale : 1), endHW: half * tip)
                if let event = animator.trailingSegmentEvent(segment: segment, hop: hop, layer: baseLayer,
                    contours: [contour], drift: drift(on: segment, unit: unit), color: palette[band], opacity: opacity, blur: blur) {
                    events.append(event)
                }
            }
        }
        return events
    }
}

extension KaraokeLineAnimator {
    func packProps(_ movement: KaraokePackMovement, arc: KaraokeGuideHopArc, radius: Double, layer: Int,
                   color: String, limit: Int) -> [KaraokeAnimatedEvent] {
        guard limit > 0, movement.propAccent != .none else { return [] }
        let ink = movement.accentColorHex.flatMap { ASSExporter.assColorCode(fromHex: $0) } ?? color
        switch movement.propAccent {
        case .none: return []
        case .tetherLine:
            return movementProps(.ropeSwing, arc: arc, radius: radius, final: false, layer: layer, color: ink, limit: limit)
        case .landingSparks, .dustPuff:
            let dust = movement.propAccent == .dustPuff
            return (0..<min(4, limit)).compactMap { i in
                var dice = KaraokeDice(seed: seed, syllable: arc.hopIndex, particle: i)
                let center = arc.translated(arc.contactTo, along: dice.between(-radius, radius), up: dice.between(0, radius))
                let shape: KaraokePackTrail.StampShape = dust ? .disc : .spark
                return landingMarkerEvent(hop: arc, layer: KaraokeLayerOrder.particles,
                    contours: shape.contours(center, radius: radius * 0.6, angle: dice.roll()), color: ink, opacity: 0.85,
                    blur: dust ? 3 * unit : 0, lifeTags: { "\\t(0,\($0),\\fscx180\\fscy180)" })
            }
        case .shadowUnder:
            let angle = arc.isVertical ? Double.pi / 2 : 0
            let contour = KaraokeGuideTrailShapes.ellipsePoints(center: arc.contactFrom, rx: radius, ry: radius / 3, angle: angle)
            let drift = CGVector(dx: arc.contactTo.x - arc.contactFrom.x, dy: arc.contactTo.y - arc.contactFrom.y)
            return [movingEvent(window: (arc.startCs, arc.endCs), layer: layer, contours: [contour],
                                drift: drift, color: ink, opacity: 0.45, blur: unit)].compactMap { $0 }
        case .airRings, .speedStreaks, .ribbonTail, .haloPulse:
            let style: KaraokePackTrail.RenderStyle = switch movement.propAccent {
            case .airRings: .ringPulses
            case .speedStreaks: .doubleRibbon
            case .haloPulse: .landingMarkers
            default: .ribbon
            }
            let trail = KaraokePackTrail(id: movement.id, title: movement.title, renderStyle: style, stampShape: .ring,
                primaryColorHex: movement.accentColorHex ?? "#FFFFFF", widthPx: 3, opacity: 0.65, density: 3)
            return trail.draw(arc, animator: self, layer: layer, limit: limit)
        }
    }
}
