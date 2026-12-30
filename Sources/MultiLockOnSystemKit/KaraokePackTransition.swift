import CoreGraphics
import Foundation

/// A complete line entrance or exit. Rendering never consults the pack library.
public struct KaraokePackTransition: Identifiable, PackItem {
    public enum Archetype: String, Codable, CaseIterable, Sendable {
        case glideSweep, slamBounce, curtainWipe, irisReveal, bladeSlash, flipCard3D, spiralVortex, shatterGather
        case beamWash, glitchSnap, spotlightPan, filmBurnFade, accordionScale, dropRoll, ribbonUnfurl, portalEmerge
    }

    public enum Accent: String, Codable, CaseIterable, Sendable {
        case none, sparkTrail, slashBeam, curtainPanel, spotlightCone, prismShards, petalGust, rainStreaks
        case smokeCloud, cogFrame, sealRing, speedLines, paperFold, starBurst, waterSplash, frameBracket
    }

    public enum UnitScope: String, Codable, CaseIterable, Sendable {
        case wholeLine, perWord, perSyllable, perCharacter
    }

    public var id, title, help, groupTitle: String
    public var themeBucket: KaraokeSearchTheme
    public var keywords, searchAliases: [String]
    public var archetype: Archetype
    public var accent: Accent
    public var unitScope: UnitScope
    public var direction: KaraokeKnockOffDirection
    public var travelPx, arcLiftPx, tiltDegrees, scaleFactor, blurPx, flashIntensity: Double
    public var accentCount: Int
    public var drawsBehind: Bool
    public var primaryHex, secondaryHex, accentHex: String
    public var seedOffset: Int

    public init(id: String, title: String, help: String = "", themeBucket: KaraokeSearchTheme = .packs, groupTitle: String = "",
                keywords: [String] = [], searchAliases: [String] = [], archetype: Archetype = .glideSweep, accent: Accent = .none,
                unitScope: UnitScope = .wholeLine, direction: KaraokeKnockOffDirection = .right,
                travelPx: Double = 100, arcLiftPx: Double = 36, tiltDegrees: Double = 0, scaleFactor: Double = 1.1,
                blurPx: Double = 1, flashIntensity: Double = 0.5, accentCount: Int = 3, drawsBehind: Bool = false,
                primaryHex: String = "#5EC8FF", secondaryHex: String = "#FFE39A", accentHex: String = "#FFFFFF",
                seedOffset: Int = 0) {
        (self.id, self.title, self.help, self.themeBucket, self.groupTitle) = (id, title, help, themeBucket, groupTitle)
        (self.keywords, self.searchAliases) = (keywords, searchAliases)
        (self.archetype, self.accent, self.unitScope) = (archetype, accent, unitScope)
        self.direction = direction
        (self.travelPx, self.arcLiftPx, self.tiltDegrees) = (travelPx, arcLiftPx, tiltDegrees)
        (self.scaleFactor, self.blurPx, self.flashIntensity) = (scaleFactor, blurPx, flashIntensity)
        (self.accentCount, self.drawsBehind, self.seedOffset) = (accentCount, drawsBehind, seedOffset)
        (self.primaryHex, self.secondaryHex, self.accentHex) = (primaryHex, secondaryHex, accentHex)
    }

    public var ownUnit: CascadeUnit? {
        switch unitScope {
        case .wholeLine: nil
        case .perWord: .perWord
        case .perSyllable: .perSyllable
        case .perCharacter: .perCharacter
        }
    }

    public var drawsParticles: Bool {
        accentCount > 0 && [.sparkTrail, .prismShards, .petalGust, .rainStreaks, .smokeCloud, .starBurst, .waterSplash].contains(accent)
    }

    public func clamped() -> Self {
        var copy = cleanedMetadata()
        copy.help = KaraokePackCodec.clean(help, 320)
        copy.travelPx = packBound(travelPx, 20...320, 100)
        copy.arcLiftPx = packBound(arcLiftPx, -120...120)
        copy.tiltDegrees = packBound(tiltDegrees, -180...180)
        copy.scaleFactor = packBound(scaleFactor, 0.25...1.60, 1)
        copy.blurPx = packBound(blurPx, 0...6)
        copy.flashIntensity = packBound(flashIntensity, 0...1)
        copy.accentCount = min(8, max(0, accentCount))
        copy.primaryHex = packHex(primaryHex) ?? "#5EC8FF"
        copy.secondaryHex = packHex(secondaryHex) ?? "#FFE39A"
        copy.accentHex = packHex(accentHex) ?? "#FFFFFF"
        return copy
    }
}

extension KaraokeLineAnimator {
    /// Describe the exit from rest in row coordinates. An entrance plays that path backwards.
    func addPackTransition(_ pack: KaraokePackTransition, _ stage: Stage, _ passage: Passage, _ place: Int,
                           at time: Int, isClear: Bool, to motion: inout Motion) {
        typealias Path = [(Double, Double)]
        let arrival = stage.isArrival, length = passage.length
        let window = time..<(time + length), box = passage.units[place].box
        let distance = pack.travelPx * unit, lift = pack.arcLiftPx * unit
        let along = distance * pack.direction.vector.dx, across = -distance * pack.direction.vector.dy
        let sign = along < 0 ? -1.0 : 1.0
        let detailed = isClear && !detail.isThin
        func track(_ points: Path) -> KaraokeTrack {
            let path = arrival ? points.reversed().map { (1 - $0.0, $0.1) } : points
            return Self.moments(path, from: time, length)
        }
        // Never split the sweep of a syllable for a bend in the path.
        func travel(_ x: Double, _ y: Double, via: [(Double, Double, Double)] = []) {
            let path: [(Double, Double, Double)] = [(0, 0, 0)] + (detailed ? via : []) + [(1, x, y)]
            let slide = track(path.map { ($0.0, $0.1) })
            motion.add(\.slide, slide)
            motion.add(\.hop, track(path.map { ($0.0, $0.2) }))
            motion.cuts += slide.points.map(\.ms).filter { $0 > time && $0 < window.upperBound }
        }
        func veil(_ kind: Veil.Kind, _ open: Path = [(0, 1), (0.2, 1), (1, 0)]) {
            let veil = Veil(kind: kind, isArrival: arrival, window: window, frame: veiled(box), open: track(open))
            motion.veils.append(veil)
            // Vector masks are static in libass. Give each slice its own clip,
            // and keep the spotlight's second copy within its own window.
            if veil.hasOutline || kind == .light {
                let steps = veil.hasOutline ? min(passage.units.count == 1 ? 12 : 5, max(2, length / 30)) : 1
                motion.cuts += (0...steps).map { time + length * $0 / steps / 10 * 10 }
            }
        }
        var presence: Path = [(0, 1), (0.32, 1), (1, 0)]
        var wide: Path = [(0, 1), (1, pack.scaleFactor)], tall = wide
        var rotation = pack.tiltDegrees
        var flashAt = 0.45
        switch pack.archetype {
        case .glideSweep:
            travel(along, across, via: [(0.55, along * 0.28, across * 0.28 + lift)])
        case .slamBounce:
            travel(along, across, via: [(0.21, 0, abs(lift) * 0.45), (0.4, 0, 0)])
            wide = [(0, 1), (0.4, 1.24), (1, pack.scaleFactor)]
            tall = [(0, 1), (0.4, 0.67), (1, pack.scaleFactor)]
            flashAt = 0.4
        case .curtainWipe:
            veil(.split(isAcross: false))
            tall = [(0, 1), (0.7, 1), (1, 0.45)]
        case .irisReveal:
            veil(detailed ? .circle : .box, [(0, 1), (0.62, 0.34), (1, 0)])
        case .bladeSlash:
            veil(detailed ? .slash(0.55, isMirrored: sign < 0) : .edge(sign < 0 ? .left : .right))
            travel(along * 0.2, lift * 0.25)
        case .flipCard3D:
            motion.add(\.lean, track([(0, 0), (0.33, -8 * sign), (1, 90 * sign)]))
            motion.pivots.append(Pivot(window: window, point: CGPoint(x: box.midX, y: box.midY), isForLean: true))
        case .spiralVortex:
            travel(along, across, via: [(0.35, -across * 0.22, along * 0.22),
                                        (0.7, along * 0.5 - across * 0.45, across * 0.5 + along * 0.45)])
            rotation += 180 * sign
        case .shatterGather:
            var dice = KaraokeDice(seed: seed, syllable: place, particle: pack.seedOffset)
            travel(along * 0.45 + distance * dice.between(-0.6, 0.6), across * 0.5 + lift * dice.between(-1, 1))
            rotation += dice.between(-100, 100)
        case .beamWash:
            veil(.split(isAcross: true))
            wide = [(0, 1), (1, 1.6)]
            tall = [(0, 1), (0.58, pack.scaleFactor), (1, 0.04)]
            flashAt = 0.62
        case .glitchSnap:
            travel(along * 0.25, across * 0.25, via: [(0.38, 0, 0), (0.45, 12 * unit, 0), (0.62, -8 * unit, 0)])
            presence = [(0, 1), (0.35, 1), (0.45, 0.25), (0.62, 0.95), (1, 0)]
        case .spotlightPan:
            veil(detailed && length >= 60 ? .light : .edge(sign < 0 ? .right : .left))
            travel(along * 0.22, across * 0.22)
        case .filmBurnFade:
            presence = [(0, 1), (0.48, 0.9), (0.65, 0.35), (1, 0)]
            flashAt = 0.55
            motion.add(\.blur, track([(0, 0), (0.65, 3 * unit), (1, 0)]))
        case .accordionScale:
            wide = [(0, 1), (0.25, 1.15), (0.52, pack.scaleFactor), (0.68, 0.8), (1, 0.04)]
            tall = [(0, 1), (0.52, 1.24), (1, 0.72)]
        case .dropRoll:
            travel(along, -distance, via: [(0.36, along * 0.18, abs(lift))])
            rotation += 90 * sign
        case .ribbonUnfurl:
            veil(.edge(sign < 0 ? .right : .left))
            motion.add(\.spin, track([(0, 0), (0.48, -18 * sign), (1, 76 * sign)]))
            travel(along * 0.12, lift * 0.32)
        case .portalEmerge:
            veil(.box)
            wide = [(0, 1), (0.28, 1.12), (1, 0.05)]
            tall = [(0, 1), (0.6, pack.scaleFactor), (1, 0.1)]
            rotation += 50 * sign
        }
        motion.show(track(presence))
        motion.stretch(track(wide), track(tall))
        motion.add(\.angle, track([(0, 0), (1, rotation)]))
        motion.add(\.blur, track([(0, 0), (1, pack.blurPx * unit)]))
        motion.flash = motion.flash.merged(with: track([(0, 0), (flashAt, pack.flashIntensity), (1, 0)]), max)
        if let ink = ASSExporter.assColorCode(fromHex: arrival ? pack.secondaryHex : pack.primaryHex) {
            motion.transitionTints.append((ink, track([(0, 0), (0.5, 0.75), (1, 1)])))
        }
    }

    /// One accent pass for the full row, even when the words are staggered.
    func packTransitionShapes(_ pack: KaraokePackTransition, arrival: Bool, window: Range<Int>, frame: CGRect,
                              look: Look, limit: Int) -> [KaraokeAnimatedEvent] {
        typealias Shape = KaraokeHandoffShape
        let count = min(pack.accentCount, limit)
        guard count > 0, pack.accent != .none else { return [] }
        let box = columnTurn?.line(frame) ?? frame
        var pass = KaraokeShapePass(durationMs: durationMs, unit: unit, top: look.layer + 2, turn: columnTurn)
        let side = arrival ? 0 : 1
        var dice = KaraokeDice(seed: seed, syllable: side, particle: pack.seedOffset)
        func pick(_ deck: [String], _ i: Int) -> String {
            let key = "transition.\(pack.accent.rawValue).\(pack.seedOffset)"
            return variety?.draw(key: key, drawings: deck, canMirror: false, maxTilt: 0, syllable: side, particle: i).drawing
                ?? deck[Int(dice.roll() * Double(deck.count))]
        }
        for i in 0..<count {
            let t = (Double(i) + 0.5) / Double(count), sign = i.isMultiple(of: 2) ? -1.0 : 1.0
            var point = CGPoint(x: box.minX + t * box.width, y: box.midY)
            var width = fontSize, height = fontSize, tilt = 0.0, turn = pack.tiltDegrees * sign
            var zoom = 0.25, alpha = "40"
            let path: String
            switch pack.accent {
            case .none: continue
            case .sparkTrail, .prismShards, .petalGust, .rainStreaks, .smokeCloud, .starBurst, .waterSplash:
                point.y += fontSize * sign * dice.between(0.18, 0.73)
                width *= dice.between(0.18, 0.38)
                height = width
                tilt = dice.between(-35, 35)
                switch pack.accent {
                case .sparkTrail: path = pick(Shape.sparkDeck, i)
                case .prismShards: path = IconicShape.shard
                case .petalGust: path = pick(Shape.petalDeck, i)
                case .rainStreaks:
                    path = IconicShape.streak
                    (width, height, tilt, turn) = (fontSize * 0.78, 2 * unit, 76, 0)
                case .smokeCloud:
                    path = IconicShape.disc
                    (zoom, alpha) = (2.8, "88")
                case .starBurst:
                    path = IconicShape.glint
                    point.x = box.midX + cos(t * 2 * .pi) * box.width * 0.42
                    point.y = box.midY + sin(t * 2 * .pi) * box.height * 0.42
                default: path = pick(Shape.dropletDeck, i)
                }
            case .slashBeam, .speedLines:
                path = IconicShape.streak
                point = CGPoint(x: box.midX, y: box.minY + t * box.height)
                (width, height) = (box.width, fontSize * (pack.accent == .slashBeam ? 0.16 : 0.06))
                (tilt, turn) = (pack.accent == .slashBeam ? sign * 12 : 0, 0)
            case .curtainPanel:
                path = IconicShape.tile
                (width, height, turn) = (box.width / Double(count), box.height, 0)
            case .spotlightCone:
                path = "m 46 0 l 54 0 100 100 0 100"
                (width, height, tilt, alpha) = (box.width * 0.45, box.height * 1.5, sign * 16, "98")
            case .cogFrame:
                path = IconicShape.gear
                turn += sign * 60
            case .sealRing:
                path = i == 0 ? Shape.hexagram : Shape.thinRing
                point.x = box.midX
                width = box.height * (0.55 + t)
                height = width
                zoom = 1.5
            case .paperFold:
                path = IconicShape.inlay
                (width, height, tilt) = (box.width / Double(count), box.height, sign * 8)
            case .frameBracket:
                path = IconicShape.bracket
                point.x = box.midX
                (width, height, zoom, turn) = (box.width * (1 + t * 0.1), box.height, 1.2, 0)
            }
            let ink = i.isMultiple(of: 2) ? pack.accentHex : arrival ? pack.secondaryHex : pack.primaryHex
            let start = arrival ? zoom : 1, end = arrival ? 1 / zoom : zoom
            let tags = "\\frz\(Self.pixels(tilt + (arrival ? turn : 0)))"
            let change = "\\frz\(Self.pixels(tilt + (arrival ? 0 : turn)))"
            let art = Self.fromCorner(path)
            if pack.drawsParticles {
                pass.loose.draw(art, ink, window, point, width * start, height * start, alpha: alpha,
                                blur: pack.blurPx, tags: tags, change: change, zoom: end)
            } else {
                pass.draw(art, ink, window, point, width * start, height * start, above: !pack.drawsBehind,
                          alpha: alpha, blur: pack.blurPx, tags: tags, change: change, zoom: end)
            }
        }
        return pass.events.map { event in
            var copy = event
            if copy.layer == KaraokeLayerOrder.stage { copy.layer = look.layer - (hasBackLayer ? 1 : 0) }
            return copy
        }
    }
}
