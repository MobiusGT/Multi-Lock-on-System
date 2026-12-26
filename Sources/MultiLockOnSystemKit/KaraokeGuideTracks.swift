import CoreGraphics
import Foundation

// MARK: - 19w Optional bounce guide line tracks & trails

/// Three families for the 15 optional bounce guide tracks that follow the guide's path.
public enum KaraokeGuideTrackCategory: String, CaseIterable, Codable, Sendable {
    case motionLight
    case elementalAction
    case playfulStylized

    public var title: String {
        switch self {
        case .motionLight: "Motion & Light"
        case .elementalAction: "Elemental & Action"
        case .playfulStylized: "Playful & Stylized"
        }
    }

    public var tracks: [KaraokeGuideTrackKind] {
        KaraokeGuideTrackKind.activeCases.filter { $0.category == self }
    }
}

/// Optional libass-safe `\p1` trail or guide line following the bouncing guide's path and syllable contact points.
public enum KaraokeGuideTrackKind: String, CaseIterable, Codable, Sendable {
    case none
    // Motion & Light (5)
    case dottedBreadcrumbArc
    case glowingCometRibbon
    case prismaticRainbowArc
    case stardustSparkleCrumbs
    case neonLaserSightline
    // Elemental & Action (5)
    case lightningTether
    case fireSmokeExhaust
    case waterDropletWake
    case sakuraFeatherWake
    case sumiEInkBrushstroke
    // Playful & Stylized (5)
    case musicalStaffWire
    case pawprintSteppingTrail
    case retroPixelBreadcrumbs
    case rollercoasterRailTrack
    case heartbeatWaveformLine

    /// All 15 active tracks, excluding `.none`.
    public static let activeCases: [KaraokeGuideTrackKind] = allCases.filter { $0 != .none }
    /// Unambiguous non-`.none` check (avoids `Optional.none` ambiguity when chained).
    public var isActive: Bool { self != .none }

    public var category: KaraokeGuideTrackCategory? {
        switch self {
        case .none: nil
        case .dottedBreadcrumbArc, .glowingCometRibbon, .prismaticRainbowArc, .stardustSparkleCrumbs, .neonLaserSightline:
            .motionLight
        case .lightningTether, .fireSmokeExhaust, .waterDropletWake, .sakuraFeatherWake, .sumiEInkBrushstroke:
            .elementalAction
        case .musicalStaffWire, .pawprintSteppingTrail, .retroPixelBreadcrumbs, .rollercoasterRailTrack, .heartbeatWaveformLine:
            .playfulStylized
        }
    }

    public var title: String {
        switch self {
        case .none: "None"
        case .dottedBreadcrumbArc: "Dotted Breadcrumb Arc"
        case .glowingCometRibbon: "Glowing Comet Ribbon Tail"
        case .prismaticRainbowArc: "Prismatic Rainbow Arc"
        case .stardustSparkleCrumbs: "Stardust Sparkle Crumbs"
        case .neonLaserSightline: "Neon Laser Sightline"
        case .lightningTether: "Lightning Tether"
        case .fireSmokeExhaust: "Fire & Smoke Jet Exhaust"
        case .waterDropletWake: "Water Droplet Wake"
        case .sakuraFeatherWake: "Sakura & Feather Wake"
        case .sumiEInkBrushstroke: "Sumi-e Ink Brushstroke Arc"
        case .musicalStaffWire: "Musical Staff & Melody Wire"
        case .pawprintSteppingTrail: "Pawprint Stepping Trail"
        case .retroPixelBreadcrumbs: "Retro 8-Bit Pixel Breadcrumbs"
        case .rollercoasterRailTrack: "Stylized Rail Track"
        case .heartbeatWaveformLine: "Heartbeat Waveform Line"
        }
    }

    public var help: String {
        switch self {
        case .none: "No line or trail behind the bouncing guide"
        case .dottedBreadcrumbArc: "Crisp dotted stepping stones tracing each parabolic hop"
        case .glowingCometRibbon: "Tapered glowing comet ribbon trailing cleanly behind the guide"
        case .prismaticRainbowArc: "Multi-band rainbow ribbon arching from syllable to syllable"
        case .stardustSparkleCrumbs: "Twinkling stardust sparkles scattered along the hop arc"
        case .neonLaserSightline: "Glowing sightline arc with a target reticle locking onto the next syllable"
        case .lightningTether: "Crackling electric tether chaining the previous syllable to the guide"
        case .fireSmokeExhaust: "Flame jet wisps and soft smoke puffs trailing off each leap"
        case .waterDropletWake: "Splashing water droplets and shimmering bubbles left in the wake"
        case .sakuraFeatherWake: "Drifting sakura petals and light feathers spinning along the arc"
        case .sumiEInkBrushstroke: "Calligraphic brush arc with expressive ink splatters"
        case .musicalStaffWire: "Three curved staff lines with melody notes perched along the bounce"
        case .pawprintSteppingTrail: "Alternating cute pawprints stamped along the hop curve"
        case .retroPixelBreadcrumbs: "Chunky 8-bit quantized pixel blocks tracing the jump"
        case .rollercoasterRailTrack: "Twin stylized track rails with perpendicular cross-ties"
        case .heartbeatWaveformLine: "Audio-reactive waveform line driven by RMS loudness and beats, with a smooth heartbeat fallback"
        }
    }

    /// Whether this track deals varied silhouettes or arc patterns through `KaraokeEffectVariationEngine`.
    public var usesVariation: Bool {
        switch self {
        case .lightningTether, .stardustSparkleCrumbs, .fireSmokeExhaust, .waterDropletWake, .sakuraFeatherWake, .sumiEInkBrushstroke:
            true
        default:
            false
        }
    }

    /// Whether this track reacts to the line's `KaraokeSoundEnvelope`.
    public var isAudioReactive: Bool { self == .heartbeatWaveformLine }
}

// MARK: - Hop geometry & libass-safe track emission

/// The guide and all its tracks share the same path. Classic hops use the original parabola.
struct KaraokeGuideHopArc {
    var hopIndex: Int
    var startCs: Int
    var endCs: Int
    var from: CGPoint
    var to: CGPoint
    var contactFrom: CGPoint
    var contactTo: CGPoint
    var apexHeight: Double
    var isVertical: Bool
    var path: [KaraokeGuideFrame] = []

    func point(at share: Double) -> CGPoint {
        if let first = path.first {
            let cs = Double(startCs) + Double(length) * share
            var a = first
            for b in path.dropFirst() {
                if cs <= Double(b.cs) {
                    let t = max(0, (cs - Double(a.cs)) / Double(b.cs - a.cs))
                    return CGPoint(x: a.point.x + (b.point.x - a.point.x) * t, y: a.point.y + (b.point.y - a.point.y) * t)
                }
                a = b
            }
            return a.point
        }
        let up = 4 * apexHeight * share * (1 - share)
        let x = from.x + (to.x - from.x) * share
        let y = from.y + (to.y - from.y) * share
        return isVertical ? CGPoint(x: x + up, y: y) : CGPoint(x: x, y: y - up)
    }

    func tangent(at share: Double) -> CGVector {
        let eps = 0.02
        let a = point(at: max(0, share - eps)), b = point(at: min(1, share + eps))
        let dx = b.x - a.x, dy = b.y - a.y, len = hypot(dx, dy)
        guard len > 0.001 else { return isVertical ? CGVector(dx: 0, dy: 1) : CGVector(dx: 1, dy: 0) }
        return CGVector(dx: dx / len, dy: dy / len)
    }

    func normal(at share: Double) -> CGVector {
        let t = tangent(at: share)
        return CGVector(dx: -t.dy, dy: t.dx)
    }
}

extension KaraokeLineAnimator {
    /// Emits 100% libass-safe `\p1` track/trail events strictly inside `budget` events (never more than `KaraokeAnimation.maxEventsPerLine`).
    func guideTrackEvents(
        hops: [KaraokeGuideHopArc], guide: KaraokeGuideMotion, look: Look, sungColor: String, budget: Int
    ) -> [KaraokeAnimatedEvent] {
        let kind = guide.trackKind
        guard kind != .none, !hops.isEmpty, budget > 0 else { return [] }
        let px = unit
        let rawWidth = guide.clampedTrackWidth
        let baseWidth = rawWidth * px
        let baseOpacity = guide.clampedTrackOpacity
        let customColor = guide.safeTrackColorHex.isEmpty ? nil : ASSExporter.assColorCode(fromHex: guide.safeTrackColorHex)
        let primaryColor = customColor ?? defaultTrackColor(for: kind, sungColor: sungColor)
        let trackLayer = look.layer + 1
        let engine = variety ?? KaraokeEffectVariationEngine(lineID: seed, userSeed: 0)

        var out: [KaraokeAnimatedEvent] = []
        let perHopCap = max(1, budget / max(1, hops.count))

        for hop in hops {
            let remaining = budget - out.count
            guard remaining > 0 else { break }
            let hopLimit = min(remaining, max(1, perHopCap))
            let made: [KaraokeAnimatedEvent]
            switch kind {
            case .none:
                made = []
            case .dottedBreadcrumbArc:
                made = emitDottedBreadcrumbs(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .glowingCometRibbon:
                made = emitCometRibbon(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .prismaticRainbowArc:
                made = emitPrismaticRainbow(hop: hop, customColor: customColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .stardustSparkleCrumbs:
                made = emitStardustCrumbs(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .neonLaserSightline:
                made = emitNeonLaserSightline(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .lightningTether:
                made = emitLightningTether(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .fireSmokeExhaust:
                made = emitFireSmokeExhaust(hop: hop, customColor: customColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .waterDropletWake:
                made = emitWaterDropletWake(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .sakuraFeatherWake:
                made = emitSakuraFeatherWake(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .sumiEInkBrushstroke:
                made = emitSumiEInkBrushstroke(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, engine: engine, limit: hopLimit)
            case .musicalStaffWire:
                made = emitMusicalStaffWire(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .pawprintSteppingTrail:
                made = emitPawprintTrail(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .retroPixelBreadcrumbs:
                made = emitRetroPixelBreadcrumbs(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .rollercoasterRailTrack:
                made = emitRollercoasterRailTrack(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            case .heartbeatWaveformLine:
                made = emitHeartbeatWaveform(hop: hop, color: primaryColor, opacity: baseOpacity, width: baseWidth, layer: trackLayer, limit: hopLimit)
            }
            out.append(contentsOf: made.prefix(remaining))
        }
        return Array(out.prefix(budget))
    }

    private func defaultTrackColor(for kind: KaraokeGuideTrackKind, sungColor: String) -> String {
        func code(_ hex: String) -> String { ASSExporter.assColorCode(fromHex: hex) ?? sungColor }
        switch kind {
        case .none, .dottedBreadcrumbArc, .glowingCometRibbon, .prismaticRainbowArc:
            return sungColor
        case .stardustSparkleCrumbs: return code("#FFE57F")
        case .neonLaserSightline: return code("#3CF2FF")
        case .lightningTether: return code("#6CE8FF")
        case .fireSmokeExhaust: return code("#FF7A2E")
        case .waterDropletWake: return code("#66D9FF")
        case .sakuraFeatherWake: return code("#FFB5D6")
        case .sumiEInkBrushstroke: return code("#1C1F26")
        case .musicalStaffWire: return code("#F5E6B3")
        case .pawprintSteppingTrail: return code("#FFADC7")
        case .retroPixelBreadcrumbs: return code("#5CF2A0")
        case .rollercoasterRailTrack: return code("#D8E2F0")
        case .heartbeatWaveformLine: return code("#FF5C8A")
        }
    }

    // MARK: Track alpha & placement helpers

    private static func assAlpha(_ opacity: Double) -> String {
        let clamped = min(max(opacity, 0), 1)
        let byte = min(255, max(0, Int(((1 - clamped) * 255).rounded())))
        return String(format: "&H%02X&", byte)
    }

    /// Converts script-space closed contours into an integer `\p1` drawing with exact `\an5\pos` center so libass aligns every vertex cleanly.
    private static func placedDrawing(_ contours: [[CGPoint]]) -> (center: CGPoint, drawing: String)? {
        let valid = contours.compactMap { pts -> [(Int, Int)]? in
            guard pts.count >= 3 else { return nil }
            let rounded = pts.compactMap { pt -> (Int, Int)? in
                guard pt.x.isFinite, pt.y.isFinite else { return nil }
                return (Int(pt.x.rounded()), Int(pt.y.rounded()))
            }
            return rounded.count >= 3 ? rounded : nil
        }
        guard !valid.isEmpty else { return nil }
        var minX = Int.max, maxX = Int.min, minY = Int.max, maxY = Int.min
        for contour in valid {
            for (x, y) in contour {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        let center = CGPoint(x: Double(minX + maxX) / 2, y: Double(minY + maxY) / 2)
        let drawing = valid.map { contour in
            let first = contour[0]
            let rest = contour.dropFirst().map { "\($0.0 - minX) \($0.1 - minY)" }.joined(separator: " ")
            return "m \(first.0 - minX) \(first.1 - minY) l \(rest)"
        }.joined(separator: " ")
        return (center, drawing)
    }

    /// Builds a closed variable-width ribbon contour along `centerline` with half-widths `halfWidths`.
    private static func ribbonContour(_ centerline: [CGPoint], halfWidths: [Double]) -> [CGPoint] {
        guard centerline.count >= 2, centerline.count == halfWidths.count else { return [] }
        var left: [CGPoint] = [], right: [CGPoint] = []
        for idx in centerline.indices {
            let prev = centerline[max(0, idx - 1)]
            let next = centerline[min(centerline.count - 1, idx + 1)]
            let dx = next.x - prev.x, dy = next.y - prev.y
            let len = max(0.001, hypot(dx, dy))
            let nx = -dy / len, ny = dx / len
            let hw = max(0.75, halfWidths[idx])
            left.append(CGPoint(x: centerline[idx].x + nx * hw, y: centerline[idx].y + ny * hw))
            right.append(CGPoint(x: centerline[idx].x - nx * hw, y: centerline[idx].y - ny * hw))
        }
        return left + right.reversed()
    }

    private static func discPoints(center: CGPoint, radius: Double, sides: Int = 10) -> [CGPoint] {
        let r = max(1, radius)
        return (0..<sides).map { i in
            let a = Double(i) * 2 * .pi / Double(sides)
            return CGPoint(x: center.x + cos(a) * r, y: center.y + sin(a) * r)
        }
    }

    private static func rotatedBox(center: CGPoint, halfW: Double, halfH: Double, angle: Double) -> [CGPoint] {
        let c = cos(angle), s = sin(angle)
        let corners = [(-halfW, -halfH), (halfW, -halfH), (halfW, halfH), (-halfW, halfH)]
        return corners.map { (x, y) in CGPoint(x: center.x + x * c - y * s, y: center.y + x * s + y * c) }
    }

    private func clampWindow(_ startCs: Int, _ endCs: Int, minSpan: Int = 4) -> (Int, Int)? {
        let s = max(0, min(startCs, durationCs))
        let e = max(s, min(endCs, durationCs))
        if e - s >= minSpan { return (s, e) }
        let expanded = min(durationCs, s + minSpan)
        return expanded > s ? (s, expanded) : nil
    }

    private func staticEvent(
        window: (Int, Int), layer: Int, contours: [[CGPoint]], color: String, opacity: Double, blur: Double = 0, fadeInMs: Int = 40, fadeOutMs: Int = 180, extraTags: String = ""
    ) -> KaraokeAnimatedEvent? {
        guard let placed = Self.placedDrawing(contours) else { return nil }
        let lifeMs = (window.1 - window.0) * 10
        let fIn = min(fadeInMs, max(0, lifeMs / 3)), fOut = min(fadeOutMs, max(0, lifeMs / 2))
        let blurStr = blur > 0 ? Self.blurTag(blur) : ""
        let alpha = Self.assAlpha(opacity)
        return KaraokeAnimatedEvent(
            startCs: window.0, endCs: window.1, layer: layer,
            text: "{\\an5\\pos(\(Self.pixels(placed.center.x)),\(Self.pixels(placed.center.y)))\\1c\(color)\\1a\(alpha)\\bord0\\shad0\(blurStr)\\fad(\(fIn),\(fOut))\(extraTags)\\p1}\(placed.drawing){\\p0}"
        )
    }

    // MARK: Motion & Light (5)

    private func emitDottedBreadcrumbs(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, max(2, detail.isThin ? 3 : 5))
        let span = max(1, hop.endCs - hop.startCs)
        let dotR = max(1.6 * unit, width * 0.72)
        var events: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let center = hop.point(at: share)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 26) else { continue }
            if let ev = staticEvent(window: win, layer: layer, contours: [Self.discPoints(center: center, radius: dotR, sides: 8)], color: color, opacity: opacity, blur: 0.4 * unit, fadeInMs: 30, fadeOutMs: 200) {
                events.append(ev)
            }
        }
        return events
    }

    private func emitCometRibbon(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        guard let win = clampWindow(hop.startCs, hop.endCs + 24) else { return [] }
        let steps = 12
        let pts = (0...steps).map { hop.point(at: Double($0) / Double(steps)) }
        // Tapered comet profile: slim tail to bright head.
        let outerWidths = (0...steps).map { i -> Double in
            let t = Double(i) / Double(steps)
            return width * (0.35 + 1.15 * pow(t, 0.75))
        }
        let coreWidths = outerWidths.map { $0 * 0.45 }
        var out: [KaraokeAnimatedEvent] = []
        if let glow = staticEvent(
            window: win, layer: layer, contours: [Self.ribbonContour(pts, halfWidths: outerWidths)],
            color: color, opacity: opacity * 0.55, blur: min(7 * unit, width * 1.6), fadeInMs: 50, fadeOutMs: 200
        ) { out.append(glow) }
        if limit >= 2, let core = staticEvent(
            window: win, layer: layer, contours: [Self.ribbonContour(pts, halfWidths: coreWidths)],
            color: "&HFFFFFF&", opacity: min(1, opacity * 0.92), blur: 0.6 * unit, fadeInMs: 40, fadeOutMs: 170
        ) { out.append(core) }
        return out
    }

    private func emitPrismaticRainbow(
        hop: KaraokeGuideHopArc, customColor: String?, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        guard let win = clampWindow(hop.startCs, hop.endCs + 26) else { return [] }
        let palette = ["#FF5E7E", "#FFAF45", "#5EE6A0", "#4FD4FF", "#B57CFF"].compactMap { ASSExporter.assColorCode(fromHex: $0) }
        let bandCount = min(limit, detail.isThin ? 3 : 5)
        let chosenColors: [String] = (0..<bandCount).map { idx in
            if idx == 0, let customColor { return customColor }
            return palette[(idx * palette.count / max(1, bandCount)) % palette.count]
        }
        let steps = 10
        let bandHalf = max(0.8 * unit, width * 0.36)
        let spacing = bandHalf * 1.85
        var out: [KaraokeAnimatedEvent] = []
        for (idx, bandColor) in chosenColors.enumerated() {
            let offset = (Double(idx) - Double(bandCount - 1) / 2) * spacing
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                return CGPoint(x: p.x + n.dx * offset, y: p.y + n.dy * offset)
            }
            let widths = (0...steps).map { i -> Double in
                let t = Double(i) / Double(steps)
                return bandHalf * (0.55 + 0.55 * sin(.pi * t))
            }
            if let ev = staticEvent(window: win, layer: layer, contours: [Self.ribbonContour(pts, halfWidths: widths)], color: bandColor, opacity: opacity * 0.85, blur: 0.5 * unit, fadeInMs: 45, fadeOutMs: 210) {
                out.append(ev)
            }
        }
        return out
    }

    private func emitStardustCrumbs(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 3 : 5)
        let span = max(1, hop.endCs - hop.startCs)
        let px = unit
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let base = hop.point(at: share)
            let draw = engine.draw(.glints, syllable: hop.hopIndex, particle: idx)
            let driftX = (draw.isMirrored ? -1.0 : 1.0) * (6 + 8 * draw.spread) * px
            let driftY = (idx.isMultiple(of: 2) ? -1.0 : 1.0) * (5 + 6 * draw.spread) * px
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, appear + 34) else { continue }
            let scale = Self.pixels((5.0 + width / px * 0.85) * px * draw.scale)
            let small = Self.pixels((2.2 + width / px * 0.4) * px * draw.scale)
            let tint = idx.isMultiple(of: 2) ? color : "&HFFFFFF&"
            let lifeMs = (win.1 - win.0) * 10
            let to = CGPoint(x: base.x + driftX, y: base.y + driftY)
            out.append(KaraokeAnimatedEvent(
                startCs: win.0, endCs: win.1, layer: layer,
                text: "{\\an5\\move(\(Self.pixels(base.x)),\(Self.pixels(base.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\\1c\(tint)\\1a\(Self.assAlpha(opacity))\\bord0\\shad0\(Self.blurTag(0.8 * px))\(draw.turn)\\fscx\(scale)\\fscy\(scale)\\fad(30,\(min(180, lifeMs / 2)))\\t(0,\(lifeMs),\\fscx\(small)\\fscy\(small)\\1a&HFF&)\\p1}\(draw.drawing){\\p0}"
            ))
        }
        return out
    }

    private func emitNeonLaserSightline(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        guard let win = clampWindow(hop.startCs, hop.endCs + 18) else { return [] }
        let steps = 10
        let pts = (0...steps).map { hop.point(at: Double($0) / Double(steps)) }
        let outerHW = Array(repeating: max(1.4 * unit, width * 0.85), count: pts.count)
        let innerHW = Array(repeating: max(0.75 * unit, width * 0.34), count: pts.count)
        var out: [KaraokeAnimatedEvent] = []
        if let beamGlow = staticEvent(
            window: win, layer: layer, contours: [Self.ribbonContour(pts, halfWidths: outerHW)],
            color: color, opacity: opacity * 0.6, blur: min(5 * unit, width * 1.4), fadeInMs: 30, fadeOutMs: 140
        ) { out.append(beamGlow) }
        if limit >= 2, let core = staticEvent(
            window: win, layer: layer, contours: [Self.ribbonContour(pts, halfWidths: innerHW)],
            color: "&HFFFFFF&", opacity: min(1, opacity), blur: 0.4 * unit, fadeInMs: 25, fadeOutMs: 120
        ) { out.append(core) }
        // Target reticle locking onto the next syllable's contact point.
        if limit >= 3 {
            let target = hop.contactTo
            let r = max(6 * unit, width * 2.6), tick = max(3 * unit, width * 1.1), halfStroke = max(0.8 * unit, width * 0.28)
            var contours: [[CGPoint]] = []
            // Outer diamond reticle + 4 crosshair ticks.
            let ringOuter = Self.discPoints(center: target, radius: r, sides: 12)
            let ringInner = Self.discPoints(center: target, radius: max(1, r - halfStroke * 2), sides: 12).reversed()
            contours.append(ringOuter)
            contours.append(Array(ringInner))
            contours.append(Self.rotatedBox(center: CGPoint(x: target.x - r - tick * 0.4, y: target.y), halfW: tick, halfH: halfStroke, angle: 0))
            contours.append(Self.rotatedBox(center: CGPoint(x: target.x + r + tick * 0.4, y: target.y), halfW: tick, halfH: halfStroke, angle: 0))
            contours.append(Self.rotatedBox(center: CGPoint(x: target.x, y: target.y - r - tick * 0.4), halfW: halfStroke, halfH: tick, angle: 0))
            contours.append(Self.rotatedBox(center: CGPoint(x: target.x, y: target.y + r + tick * 0.4), halfW: halfStroke, halfH: tick, angle: 0))
            let lifeMs = (win.1 - win.0) * 10
            let extra = "\\fscx135\\fscy135\\t(0,\(min(lifeMs, max(20, lifeMs * 2 / 3))),\\fscx100\\fscy100)"
            if let reticle = staticEvent(window: win, layer: layer, contours: contours, color: color, opacity: min(1, opacity * 0.95), blur: 0.6 * unit, fadeInMs: 25, fadeOutMs: 140, extraTags: extra) {
                out.append(reticle)
            }
        }
        return out
    }

    // MARK: Elemental & Action (5)

    private func emitLightningTether(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        guard let win = clampWindow(hop.startCs, hop.endCs + 14) else { return [] }
        // Deterministic, zero-adjacent-repeat crackle pattern selected via KaraokeEffectVariationEngine.
        let patternIndex = engine.variantIndex(key: "track.lightningTether", count: 5, syllable: hop.hopIndex)
        let patterns: [[Double]] = [
            [0, 0.85, -0.65, 1.0, -0.8, 0.55, -0.4, 0],
            [0, -0.9, 0.7, -0.5, 0.95, -0.75, 0.45, 0],
            [0, 0.6, 0.9, -0.95, 0.4, -0.6, 0.8, 0],
            [0, -0.55, -0.85, 0.8, -0.95, 0.65, -0.35, 0],
            [0, 0.95, -0.45, -0.85, 0.75, 0.4, -0.8, 0],
        ]
        let offsets = patterns[patternIndex]
        let jitterAmp = max(5 * unit, width * 2.4) * engine.sample(key: "track.lightningTether.amp", syllable: hop.hopIndex, low: 0.82, high: 1.24)
        let count = offsets.count - 1
        let pts = offsets.enumerated().map { idx, sign -> CGPoint in
            let t = Double(idx) / Double(count)
            let p = hop.point(at: t), n = hop.normal(at: t)
            let disp = sign * jitterAmp
            return CGPoint(x: p.x + n.dx * disp, y: p.y + n.dy * disp)
        }
        let outerHW = (0...count).map { i -> Double in
            let t = Double(i) / Double(count)
            return max(1.1 * unit, width * (0.45 + 0.55 * sin(.pi * t)))
        }
        let coreHW = outerHW.map { max(0.6 * unit, $0 * 0.42) }
        var out: [KaraokeAnimatedEvent] = []
        if let glow = staticEvent(
            window: win, layer: layer, contours: [Self.ribbonContour(pts, halfWidths: outerHW)],
            color: color, opacity: opacity * 0.75, blur: min(6 * unit, width * 1.5), fadeInMs: 20, fadeOutMs: 110
        ) { out.append(glow) }
        if limit >= 2, let core = staticEvent(
            window: win, layer: layer, contours: [Self.ribbonContour(pts, halfWidths: coreHW)],
            color: "&HFFFFFF&", opacity: min(1, opacity), blur: 0.4 * unit, fadeInMs: 15, fadeOutMs: 90
        ) { out.append(core) }
        return out
    }

    private func emitFireSmokeExhaust(
        hop: KaraokeGuideHopArc, customColor: String?, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 3 : 5)
        let span = max(1, hop.endCs - hop.startCs)
        let px = unit
        let flameColor = customColor ?? (ASSExporter.assColorCode(fromHex: "#FF7A2E") ?? "&H2E7AFF&")
        let emberColor = ASSExporter.assColorCode(fromHex: "#FFD166") ?? "&H66D1FF&"
        let smokeColor = ASSExporter.assColorCode(fromHex: "#98A4B3") ?? "&HB3A498&"
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let base = hop.point(at: share), tang = hop.tangent(at: share)
            let isSmoke = idx.isMultiple(of: 2)
            let deck: KaraokeSilhouetteDeck = isSmoke ? .puffs : .flames
            let draw = engine.draw(deck, syllable: hop.hopIndex, particle: idx)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, appear + (isSmoke ? 40 : 28)) else { continue }
            let to = CGPoint(x: base.x - tang.dx * (10 + 8 * draw.spread) * px, y: base.y - tang.dy * (6 * px) - (isSmoke ? 16 : 10) * px)
            let wUnit = width / px
            let s0 = Self.pixels((isSmoke ? (5.5 + wUnit * 0.7) : (4.8 + wUnit * 0.75)) * px * draw.scale)
            let s1 = Self.pixels((isSmoke ? (9.5 + wUnit * 1.0) : (2.0 + wUnit * 0.35)) * px * draw.scale)
            let tint = isSmoke ? smokeColor : (idx % 3 == 1 ? emberColor : flameColor)
            let blur = isSmoke ? min(5 * px, 2.5 * px + width * 0.4) : 1.0 * px
            let lifeMs = (win.1 - win.0) * 10
            out.append(KaraokeAnimatedEvent(
                startCs: win.0, endCs: win.1, layer: layer,
                text: "{\\an5\\move(\(Self.pixels(base.x)),\(Self.pixels(base.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\\1c\(tint)\\1a\(Self.assAlpha(isSmoke ? opacity * 0.55 : opacity))\\bord0\\shad0\(Self.blurTag(blur))\(draw.turn)\\fscx\(s0)\\fscy\(s0)\\fad(25,\(min(220, lifeMs / 2)))\\t(0,\(lifeMs),\\fscx\(s1)\\fscy\(s1)\\1a&HFF&)\\p1}\(draw.drawing){\\p0}"
            ))
        }
        return out
    }

    private func emitWaterDropletWake(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 3 : 5)
        let span = max(1, hop.endCs - hop.startCs)
        let px = unit
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let base = hop.point(at: share)
            let isBubble = idx.isMultiple(of: 2)
            let draw = engine.draw(.splashes, syllable: hop.hopIndex, particle: idx)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, appear + 36) else { continue }
            let driftX = (draw.isMirrored ? -1.0 : 1.0) * (7 + 6 * draw.spread) * px
            let driftY = (isBubble ? -12.0 : 14.0) * draw.spread * px
            let to = CGPoint(x: base.x + driftX, y: base.y + driftY)
            let lifeMs = (win.1 - win.0) * 10
            if isBubble {
                let r = max(2.2 * px, width * 0.95) * draw.scale
                let bubbleRing = [
                    Self.discPoints(center: base, radius: r, sides: 10),
                    Array(Self.discPoints(center: base, radius: max(0.8, r * 0.62), sides: 10).reversed()),
                ]
                guard let placed = Self.placedDrawing(bubbleRing) else { continue }
                let dest = CGPoint(x: placed.center.x + driftX, y: placed.center.y + driftY)
                out.append(KaraokeAnimatedEvent(
                    startCs: win.0, endCs: win.1, layer: layer,
                    text: "{\\an5\\move(\(Self.pixels(placed.center.x)),\(Self.pixels(placed.center.y)),\(Self.pixels(dest.x)),\(Self.pixels(dest.y)))\\1c\(color)\\1a\(Self.assAlpha(opacity * 0.85))\\bord0\\shad0\(Self.blurTag(0.5 * px))\\fad(25,\(min(200, lifeMs / 2)))\\t(0,\(lifeMs),\\fscx120\\fscy120\\1a&HFF&)\\p1}\(placed.drawing){\\p0}"
                ))
            } else {
                let sc = Self.pixels((4.5 + width / px * 0.7) * px * draw.scale)
                out.append(KaraokeAnimatedEvent(
                    startCs: win.0, endCs: win.1, layer: layer,
                    text: "{\\an5\\move(\(Self.pixels(base.x)),\(Self.pixels(base.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\\1c\(color)\\1a\(Self.assAlpha(opacity))\\bord0\\shad0\(Self.blurTag(0.5 * px))\(draw.turn)\\fscx\(sc)\\fscy\(sc)\\fad(20,\(min(180, lifeMs / 2)))\\t(0,\(lifeMs),\\1a&HFF&)\\p1}\(draw.drawing){\\p0}"
                ))
            }
        }
        return out
    }

    private func emitSakuraFeatherWake(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 3 : 5)
        let span = max(1, hop.endCs - hop.startCs)
        let px = unit
        let featherColor = ASSExporter.assColorCode(fromHex: "#FFF5FA") ?? "&HFAF5FF&"
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let base = hop.point(at: share)
            let draw = engine.draw(.petals, syllable: hop.hopIndex, particle: idx)
            let isFeather = idx.isMultiple(of: 3)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, appear + 44) else { continue }
            let driftX = (draw.isMirrored ? -1.0 : 1.0) * (12 + 10 * draw.spread) * px
            let driftY = (10 + 8 * draw.spread) * px
            let to = CGPoint(x: base.x + driftX, y: base.y + driftY)
            let lifeMs = (win.1 - win.0) * 10
            let wUnit = width / px
            let sc = Self.pixels((5.0 + wUnit * 0.8) * px * draw.scale * (isFeather ? CompositeVectorIcon.sizeFactor : 1))
            let shape = isFeather ? Self.fromCorner(KaraokeParticleShape.feather.drawing) : draw.drawing
            let tint = isFeather ? featherColor : color
            let spin = draw.isMirrored ? -120.0 : 120.0
            out.append(KaraokeAnimatedEvent(
                startCs: win.0, endCs: win.1, layer: layer,
                text: "{\\an5\\move(\(Self.pixels(base.x)),\(Self.pixels(base.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\\1c\(tint)\\1a\(Self.assAlpha(opacity))\\bord0\\shad0\(Self.blurTag(0.5 * px))\(draw.turn)\\fscx\(sc)\\fscy\(sc)\\fad(35,\(min(220, lifeMs / 2)))\\t(0,\(lifeMs),\\frz\(Self.pixels(draw.tilt + spin))\\1a&HFF&)\\p1}\(shape){\\p0}"
            ))
        }
        return out
    }

    private func emitSumiEInkBrushstroke(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, engine: KaraokeEffectVariationEngine, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        guard let win = clampWindow(hop.startCs, hop.endCs + 28) else { return [] }
        let steps = 12
        let pts = (0...steps).map { hop.point(at: Double($0) / Double(steps)) }
        // Expressive calligraphy brush pressure: narrow entry, full belly, dry wispy flick tail.
        let brushHW = (0...steps).map { i -> Double in
            let t = Double(i) / Double(steps)
            let pressure = sin(.pi * pow(t, 0.82))
            return max(0.75 * unit, width * (0.28 + 1.35 * pressure))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let stroke = staticEvent(
            window: win, layer: layer, contours: [Self.ribbonContour(pts, halfWidths: brushHW)],
            color: color, opacity: opacity, blur: 0.7 * unit, fadeInMs: 30, fadeOutMs: 220
        ) { out.append(stroke) }
        // Deterministic ink splatter droplets off the crest via KaraokeEffectVariationEngine.
        let splats = min(max(0, limit - out.count), detail.isThin ? 1 : 2)
        for idx in 0..<splats {
            let draw = engine.draw(.inkBlots, syllable: hop.hopIndex, particle: idx)
            let share = idx == 0 ? 0.42 : 0.68
            let p = hop.point(at: share), n = hop.normal(at: share)
            let off = (idx == 0 ? 1.0 : -1.0) * (7 + 6 * draw.spread) * unit
            let pos = CGPoint(x: p.x + n.dx * off, y: p.y + n.dy * off)
            let sc = Self.pixels((4.2 + width / unit * 0.65) * unit * draw.scale)
            let lifeMs = (win.1 - win.0) * 10
            out.append(KaraokeAnimatedEvent(
                startCs: win.0, endCs: win.1, layer: layer,
                text: "{\\an5\\pos(\(Self.pixels(pos.x)),\(Self.pixels(pos.y)))\\1c\(color)\\1a\(Self.assAlpha(opacity * 0.85))\\bord0\\shad0\(Self.blurTag(0.5 * unit))\(draw.turn)\\fscx\(sc)\\fscy\(sc)\\fad(25,\(min(200, lifeMs / 2)))\\p1}\(draw.drawing){\\p0}"
            ))
        }
        return out
    }

    // MARK: Playful & Stylized (5)

    private func emitMusicalStaffWire(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        guard let win = clampWindow(hop.startCs, hop.endCs + 26) else { return [] }
        let steps = 10
        let wireHW = max(0.65 * unit, width * 0.24)
        let gap = max(2.8 * unit, width * 1.15)
        // Three parallel staff wires packed into a single multi-contour `\p1` event.
        var wireContours: [[CGPoint]] = []
        for lane in [-1.0, 0.0, 1.0] {
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                return CGPoint(x: p.x + n.dx * lane * gap, y: p.y + n.dy * lane * gap)
            }
            wireContours.append(Self.ribbonContour(pts, halfWidths: Array(repeating: wireHW, count: pts.count)))
        }
        var out: [KaraokeAnimatedEvent] = []
        if let staff = staticEvent(window: win, layer: layer, contours: wireContours, color: color, opacity: opacity * 0.78, blur: 0.3 * unit, fadeInMs: 45, fadeOutMs: 210) {
            out.append(staff)
        }
        // Perched melody notes along the staff.
        let noteCount = min(max(0, limit - out.count), detail.isThin ? 1 : 2)
        let span = max(1, hop.endCs - hop.startCs)
        for idx in 0..<noteCount {
            let share = noteCount == 1 ? 0.5 : (idx == 0 ? 0.34 : 0.68)
            let p = hop.point(at: share), n = hop.normal(at: share)
            let lane: Double = idx.isMultiple(of: 2) ? -0.5 : 0.5
            let pos = CGPoint(x: p.x + n.dx * lane * gap, y: p.y + n.dy * lane * gap)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let noteWin = clampWindow(appear, hop.endCs + 28) else { continue }
            let sc = Self.pixels((42 + width / unit * 6) * unit)
            let lifeMs = (noteWin.1 - noteWin.0) * 10
            out.append(KaraokeAnimatedEvent(
                startCs: noteWin.0, endCs: noteWin.1, layer: layer,
                text: "{\\an5\\pos(\(Self.pixels(pos.x)),\(Self.pixels(pos.y)))\\1c\(color)\\1a\(Self.assAlpha(opacity))\\bord0\\shad0\\fscx\(sc)\\fscy\(sc)\\fad(25,\(min(200, lifeMs / 2)))\\p1}\(Self.fromCorner(KaraokeParticleShape.musicNote.drawing)){\\p0}"
            ))
        }
        return out
    }

    private func emitPawprintTrail(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 2 : 4)
        let span = max(1, hop.endCs - hop.startCs)
        let padR = max(2.2 * unit, width * 0.85)
        let strideOffset = max(3.0 * unit, width * 1.1)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share), n = hop.normal(at: share)
            let side: Double = idx.isMultiple(of: 2) ? 1 : -1
            let center = CGPoint(x: p.x + n.dx * side * strideOffset, y: p.y + n.dy * side * strideOffset)
            let angle = atan2(t.dy, t.dx) + side * 0.22
            let c = cos(angle), s = sin(angle)
            func local(_ lx: Double, _ ly: Double) -> CGPoint {
                CGPoint(x: center.x + lx * c - ly * s, y: center.y + lx * s + ly * c)
            }
            // Main paw pad + 3 toe beans in one multi-contour `\p1` event.
            let contours: [[CGPoint]] = [
                Self.discPoints(center: local(-padR * 0.25, 0), radius: padR, sides: 8),
                Self.discPoints(center: local(padR * 1.05, -padR * 0.72), radius: padR * 0.48, sides: 6),
                Self.discPoints(center: local(padR * 1.32, 0), radius: padR * 0.52, sides: 6),
                Self.discPoints(center: local(padR * 1.05, padR * 0.72), radius: padR * 0.48, sides: 6),
            ]
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 32) else { continue }
            if let ev = staticEvent(window: win, layer: layer, contours: contours, color: color, opacity: opacity, blur: 0.3 * unit, fadeInMs: 25, fadeOutMs: 220) {
                out.append(ev)
            }
        }
        return out
    }

    private func emitRetroPixelBreadcrumbs(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        let count = min(limit, detail.isThin ? 3 : 6)
        let span = max(1, hop.endCs - hop.startCs)
        let cell = max(3.0 * unit, (width * 1.35).rounded())
        let half = max(1.5 * unit, cell * 0.46)
        var out: [KaraokeAnimatedEvent] = []
        for idx in 0..<count {
            let share = Double(idx + 1) / Double(count + 1)
            let raw = hop.point(at: share)
            // Quantize onto a crisp 8-bit pixel grid.
            let snapped = CGPoint(x: (raw.x / cell).rounded() * cell, y: (raw.y / cell).rounded() * cell)
            let box = Self.rotatedBox(center: snapped, halfW: half, halfH: half, angle: 0)
            let appear = hop.startCs + Int(Double(span) * share)
            guard let win = clampWindow(appear, hop.endCs + 26) else { continue }
            let tint = idx.isMultiple(of: 3) ? "&HFFFFFF&" : color
            if let ev = staticEvent(window: win, layer: layer, contours: [box], color: tint, opacity: opacity, blur: 0, fadeInMs: 15, fadeOutMs: 160) {
                out.append(ev)
            }
        }
        return out
    }

    private func emitRollercoasterRailTrack(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        guard let win = clampWindow(hop.startCs, hop.endCs + 26) else { return [] }
        let steps = 10
        let railHW = max(0.8 * unit, width * 0.32)
        let trackGap = max(3.4 * unit, width * 1.35)
        let tieHalfLen = trackGap + railHW * 1.5
        let tieHalfThick = max(0.75 * unit, width * 0.26)
        var out: [KaraokeAnimatedEvent] = []
        // Event 1: perpendicular cross-ties along the parabola.
        let tieCount = detail.isThin ? 4 : 6
        let tieContours: [[CGPoint]] = (1...tieCount).map { idx in
            let share = Double(idx) / Double(tieCount + 1)
            let p = hop.point(at: share), t = hop.tangent(at: share)
            return Self.rotatedBox(center: p, halfW: tieHalfThick, halfH: tieHalfLen, angle: atan2(t.dy, t.dx))
        }
        let tieColor = ASSExporter.assColorCode(fromHex: "#6D7A8F") ?? color
        if limit >= 2, let ties = staticEvent(window: win, layer: layer, contours: tieContours, color: tieColor, opacity: opacity * 0.8, blur: 0, fadeInMs: 40, fadeOutMs: 200) {
            out.append(ties)
        }
        // Event 2: twin parallel steel rails.
        let railContours: [[CGPoint]] = [-1.0, 1.0].map { side in
            let pts = (0...steps).map { i -> CGPoint in
                let t = Double(i) / Double(steps)
                let p = hop.point(at: t), n = hop.normal(at: t)
                return CGPoint(x: p.x + n.dx * side * trackGap, y: p.y + n.dy * side * trackGap)
            }
            return Self.ribbonContour(pts, halfWidths: Array(repeating: railHW, count: pts.count))
        }
        if let rails = staticEvent(window: win, layer: layer, contours: railContours, color: color, opacity: opacity, blur: 0.3 * unit, fadeInMs: 40, fadeOutMs: 200) {
            out.append(rails)
        }
        return out
    }

    private func emitHeartbeatWaveform(
        hop: KaraokeGuideHopArc, color: String, opacity: Double, width: Double, layer: Int, limit: Int
    ) -> [KaraokeAnimatedEvent] {
        guard let win = clampWindow(hop.startCs, hop.endCs + 24) else { return [] }
        let steps = detail.isThin ? 12 : 20
        let ampMax = max(6 * unit, width * 3.0)
        let startMs = hop.startCs * 10
        let spanMs = max(20, (hop.endCs - hop.startCs) * 10)
        let reactSensitivity = animation.audioReactive?.sensitivity ?? 1.0
        let pts = (0...steps).map { i -> CGPoint in
            let t = Double(i) / Double(steps)
            let p = hop.point(at: t), n = hop.normal(at: t)
            // Taper to 0 at endpoints so the waveform joins cleanly to the syllable contact points.
            let windowEnv = sin(.pi * t)
            let wave: Double
            let sampleMs = startMs + Int(Double(spanMs) * t)
            if let sound, let level = sound.level(fromMs: max(0, sampleMs - 20), toMs: sampleMs + 20) {
                let baseEnergy = 0.25 + level.loudness * 0.95 + level.accent * 0.75
                let energy = min(1.8, baseEnergy * max(0.5, reactSensitivity))
                let sign = sin(Double(i) * 1.9 + Double(hop.hopIndex) * 0.7) >= 0 ? 1.0 : -1.0
                wave = sign * energy * windowEnv
            } else {
                // Graceful deterministic ECG heartbeat + harmonic sine fallback when no audio envelope is attached.
                let qrs1 = exp(-pow((t - 0.34) / 0.055, 2)) - 0.55 * exp(-pow((t - 0.41) / 0.045, 2))
                let qrs2 = 0.65 * exp(-pow((t - 0.66) / 0.065, 2))
                let carrier = 0.25 * sin(t * 6 * .pi)
                wave = (qrs1 + qrs2 + carrier) * windowEnv
            }
            let disp = wave * ampMax
            return CGPoint(x: p.x + n.dx * disp, y: p.y + n.dy * disp)
        }
        let glowHW = Array(repeating: max(1.1 * unit, width * 0.68), count: pts.count)
        let coreHW = Array(repeating: max(0.65 * unit, width * 0.32), count: pts.count)
        var out: [KaraokeAnimatedEvent] = []
        if let glow = staticEvent(
            window: win, layer: layer, contours: [Self.ribbonContour(pts, halfWidths: glowHW)],
            color: color, opacity: opacity * 0.68, blur: min(4 * unit, width * 1.2), fadeInMs: 35, fadeOutMs: 180
        ) { out.append(glow) }
        if limit >= 2, let core = staticEvent(
            window: win, layer: layer, contours: [Self.ribbonContour(pts, halfWidths: coreHW)],
            color: "&HFFFFFF&", opacity: min(1, opacity), blur: 0.3 * unit, fadeInMs: 30, fadeOutMs: 160
        ) { out.append(core) }
        return out
    }
}
