import CoreGraphics
import Foundation

/// A complete two-line transition. Rendering never consults the pack library.
public struct KaraokePackHandoff: Identifiable, PackItem {
    public enum Archetype: String, Codable, CaseIterable, Sendable {
        case relayPass, collisionKnock, orbitExchange, hingeSwing, seesawLaunch, magneticRepel, zipperSeam, liquidMeltPool
        case eclipseVeil, tugPull, origamiFold, mirrorConverge, instantSwap, phantomPhase, crossClash, beamTransfer
    }

    public enum Accent: String, Codable, CaseIterable, Sendable {
        case none, sparkBurst, shockRing, slashArc, ribbonTether, portalRing, cogMesh, dropletSplash
        case petalScatter, wingSpread, beamSweep, hexSeal, prismShard, smokePuff, crescentHalo, vectorDial
    }

    public enum UnitScope: String, Codable, CaseIterable, Sendable {
        case wholeLine, perSyllable, perCharacter
    }

    public var id, title, help, groupTitle: String
    public var themeBucket: KaraokeSearchTheme
    public var keywords, searchAliases: [String]
    public var archetype: Archetype
    public var accent: Accent
    public var unitScope: UnitScope
    public var usesSharedLetters: Bool
    public var direction: KaraokeKnockOffDirection
    public var motionDistancePx, arcLiftPx, spinDegrees, scalePulse, blurPx, flashIntensity: Double
    public var accentCount: Int
    public var drawsBehind: Bool
    public var primaryColorHex, secondaryColorHex, accentColorHex: String
    public var seedOffset: Int

    public init(id: String, title: String, help: String = "", themeBucket: KaraokeSearchTheme = .packs, groupTitle: String = "",
                keywords: [String] = [], searchAliases: [String] = [], archetype: Archetype = .relayPass, accent: Accent = .none,
                unitScope: UnitScope = .wholeLine, usesSharedLetters: Bool = false, direction: KaraokeKnockOffDirection = .right,
                motionDistancePx: Double = 100, arcLiftPx: Double = 36, spinDegrees: Double = 0, scalePulse: Double = 1.1,
                blurPx: Double = 1, flashIntensity: Double = 0.5, accentCount: Int = 3, drawsBehind: Bool = false,
                primaryColorHex: String = "#5EC8FF", secondaryColorHex: String = "#FFE39A", accentColorHex: String = "#FFFFFF",
                seedOffset: Int = 0) {
        (self.id, self.title, self.help, self.themeBucket, self.groupTitle) = (id, title, help, themeBucket, groupTitle)
        (self.keywords, self.searchAliases) = (keywords, searchAliases)
        (self.archetype, self.accent, self.unitScope) = (archetype, accent, unitScope)
        (self.usesSharedLetters, self.direction) = (usesSharedLetters, direction)
        (self.motionDistancePx, self.arcLiftPx, self.spinDegrees) = (motionDistancePx, arcLiftPx, spinDegrees)
        (self.scalePulse, self.blurPx, self.flashIntensity) = (scalePulse, blurPx, flashIntensity)
        (self.accentCount, self.drawsBehind, self.seedOffset) = (accentCount, drawsBehind, seedOffset)
        (self.primaryColorHex, self.secondaryColorHex, self.accentColorHex) = (primaryColorHex, secondaryColorHex, accentColorHex)
    }

    public var ownUnit: CascadeUnit? {
        switch unitScope {
        case .wholeLine: nil
        case .perSyllable: .perSyllable
        case .perCharacter: .perCharacter
        }
    }

    public var drawsParticles: Bool {
        accentCount > 0 && [.sparkBurst, .dropletSplash, .petalScatter, .prismShard, .smokePuff].contains(accent)
    }

    public func clamped() -> Self {
        var copy = cleanedMetadata()
        copy.help = KaraokePackCodec.clean(help, 320)
        copy.usesSharedLetters = usesSharedLetters && unitScope == .perCharacter
        copy.motionDistancePx = packBound(motionDistancePx, 20...280, 100)
        copy.arcLiftPx = packBound(arcLiftPx, -120...120)
        copy.spinDegrees = packBound(spinDegrees, -180...180)
        copy.scalePulse = packBound(scalePulse, 0.75...1.30, 1)
        copy.blurPx = packBound(blurPx, 0...6)
        copy.flashIntensity = packBound(flashIntensity, 0...1)
        copy.accentCount = min(8, max(0, accentCount))
        copy.primaryColorHex = packHex(primaryColorHex) ?? "#5EC8FF"
        copy.secondaryColorHex = packHex(secondaryColorHex) ?? "#FFE39A"
        copy.accentColorHex = packHex(accentColorHex) ?? "#FFFFFF"
        return copy
    }
}

extension KaraokeLineAnimator {
    /// Paths start at rest. Reverse the clock and approach from the opposite side for the incoming line.
    func addPackHandoff(_ pack: KaraokePackHandoff, _ stage: Stage, _ passage: Passage, _ place: Int,
                        at time: Int, isClear: Bool, to motion: inout Motion) {
        typealias Path = [(Double, Double)]
        let arriving = stage.isArrival, side = arriving ? -1.0 : 1.0
        let alternate = place.isMultiple(of: 2) ? 1.0 : -1.0
        let distance = pack.motionDistancePx * unit * side, lift = pack.arcLiftPx * unit
        let along = pack.direction.vector.dx * distance, across = -pack.direction.vector.dy * distance
        let turn = pack.spinDegrees * side * (isVertical ? -1 : 1)
        func track(_ points: Path) -> KaraokeTrack {
            let path: Path = arriving ? points.reversed().map { (1 - $0.0, $0.1) } : points
            return Self.moments(path, from: time, passage.length)
        }
        func travel(_ points: [(Double, Double, Double)]) {
            let path = isClear && !detail.isThin ? points : [points[0], points[points.count - 1]]
            let slide = track(path.map { ($0.0, $0.1) })
            motion.add(\.slide, slide)
            motion.add(\.hop, track(path.map { ($0.0, $0.2) }))
            motion.cuts += slide.points.map(\.ms).filter { $0 > time && $0 < time + passage.length }
        }
        let rest = (0.0, 0.0, 0.0)
        var opacity: Path = [(0, 1), (0.3, 0.94), (1, 0)]
        var wide = 1.0, tall = 1.0
        if let delta = passage.letterDeltas[place] {
            travel([rest, (0.5, delta * 0.5, alternate * lift * 0.25), (1, delta, 0)])
        } else {
            switch pack.archetype {
            case .relayPass:
                travel([rest, (0.5, along * 0.45, across * 0.45 + lift), (1, along, across)])
            case .collisionKnock:
                travel([rest, (0.2, -along * 0.12, -across * 0.12), (1, along, across + lift * 0.3)])
            case .orbitExchange:
                travel([rest, (0.3, along * 0.2 - across * 0.35, across * 0.2 + along * 0.35),
                        (0.7, along * 0.8 - across * 0.35, across * 0.8 + along * 0.35), (1, along, across)])
            case .hingeSwing:
                let box = passage.units[place].box
                let hinge = isVertical ? CGPoint(x: box.midX, y: box.minY) : CGPoint(x: box.minX, y: box.midY)
                motion.pivots.append(Pivot(window: time..<(time + passage.length), point: hinge))
                motion.add(\.lean, track([(0, 0), (1, side * 86)]))
                travel([rest, (1, along * 0.15, across * 0.15)])
            case .seesawLaunch:
                travel([rest, (0.28, 0, -lift * 0.4), (1, along, across + lift)])
                motion.add(\.angle, track([(0, 0), (0.28, -12 * side), (1, 24 * side)]))
            case .magneticRepel:
                travel([rest, (0.45, -along * 0.2, -across * 0.2), (0.64, 0, 0), (1, along, across)])
                wide = 0.7
            case .zipperSeam:
                let delay = 0.5 * Double(place) / Double(max(1, passage.units.count - 1))
                travel([rest, (delay, 0, 0), (1, along * 0.28, alternate * distance * 0.48)])
                opacity = [(0, 1), (delay, 1), (1, 0)]
            case .liquidMeltPool:
                travel([rest, (0.65, 0, -abs(lift)), (1, along * 0.4, -abs(lift))])
                wide = 1.5
                tall = 0.06
            case .eclipseVeil:
                travel([rest, (1, along * 0.3, across * 0.3)])
                wide = 0.05
                opacity = [(0, 1), (0.6, 0.85), (1, 0)]
            case .tugPull:
                travel([rest, (0.23, along * 0.3, across * 0.3), (0.48, 0, 0), (1, along, across)])
                wide = 1.6
            case .origamiFold:
                motion.add(\.spin, track([(0, 0), (0.5, alternate * 65), (1, alternate * 90)]))
                travel([rest, (1, along * 0.25, lift)])
                tall = 0.35
            case .mirrorConverge:
                let box = passage.units[place].box
                let offset = isVertical ? frameBox.midY - box.midY : frameBox.midX - box.midX
                travel([rest, (1, offset + along * 0.12, across * 0.12)])
                wide = 0.1
            case .instantSwap:
                travel([rest, (0.42, 0, 0), (0.56, along, across), (1, along, across)])
                opacity = [(0, 1), (0.42, 1), (0.56, 0), (1, 0)]
            case .phantomPhase:
                travel([rest, (0.5, along * 0.25, lift), (1, along * 0.65, across)])
                opacity = [(0, 1), (0.28, 0.2), (0.54, 0.75), (1, 0)]
            case .crossClash:
                travel([rest, (0.25, 0, 0), (1, along + distance * 0.3, across + alternate * lift)])
            case .beamTransfer:
                travel([rest, (0.42, 0, 0), (1, along, across)])
                wide = 2
                tall = 0.05
            }
        }
        motion.show(track(opacity))
        motion.stretch(track([(0, 1), (0.38, pack.scalePulse), (1, wide)]), track([(0, 1), (0.38, pack.scalePulse), (1, tall)]))
        motion.add(\.angle, track([(0, 0), (1, turn)]))
        motion.add(\.blur, track([(0, 0), (1, pack.blurPx * unit)]))
        motion.flash = motion.flash.merged(with: track([(0, 0), (0.45, pack.flashIntensity), (1, 0)]), max)
        motion.tintColor = ASSExporter.assColorCode(fromHex: arriving ? pack.secondaryColorHex : pack.primaryColorHex) ?? motion.tintColor
        motion.tint = motion.tint.merged(with: track([(0, 0), (0.4, 0.85), (1, 1)]), max)
    }

    /// One bounded pass per side. The anchor stays fixed as each original vector turns and grows.
    func packHandoffShapes(_ pack: KaraokePackHandoff, arrival: Bool, window: Range<Int>, frame: CGRect,
                           look: Look, limit: Int) -> [KaraokeAnimatedEvent] {
        typealias Shape = KaraokeHandoffShape
        let count = min(limit, pack.accentCount)
        guard count > 0, pack.accent != .none else { return [] }
        let box = columnTurn?.line(frame) ?? frame
        var pass = KaraokeShapePass(durationMs: durationMs, unit: unit, top: look.layer + 2, turn: columnTurn)
        let side = arrival ? 1 : 2
        var dice = KaraokeDice(seed: seed, syllable: side, particle: pack.seedOffset)
        func pick(_ deck: [String], _ i: Int) -> String {
            let key = "handoff.\(pack.accent.rawValue).\(pack.seedOffset)"
            return variety?.draw(key: key, drawings: deck, canMirror: false, maxTilt: 0, syllable: side, particle: i).drawing
                ?? deck[Int(dice.roll() * Double(deck.count))]
        }
        for i in 0..<count {
            let fraction = (Double(i) + 0.5) / Double(count), angle = fraction * .pi * 2
            let sign = i.isMultiple(of: 2) ? -1.0 : 1.0
            var point = CGPoint(x: box.midX, y: box.midY)
            var width = fontSize * (0.65 + fraction), height = width, zoom = arrival ? 0.45 : 1.65
            var rotation = sign * (20 + 60 * fraction)
            let path: String
            switch pack.accent {
            case .none: continue
            case .sparkBurst, .dropletSplash, .petalScatter, .prismShard, .smokePuff:
                switch pack.accent {
                case .sparkBurst: path = pick(Shape.sparkDeck, i)
                case .dropletSplash: path = pick(Shape.dropletDeck, i)
                case .petalScatter: path = pick(Shape.petalDeck, i)
                case .prismShard: path = IconicShape.shard
                default: path = IconicShape.disc
                }
                point.x += cos(angle) * box.width * dice.between(0.2, 0.52)
                point.y += sin(angle) * fontSize * dice.between(0.35, 0.8)
                width = fontSize * dice.between(0.18, 0.36)
                height = width
                zoom = pack.accent == .smokePuff ? 2.4 : 0.25
            case .shockRing: path = Shape.thinRing
            case .slashArc:
                path = sign < 0 ? Shape.arcLeft : Shape.arcRight
                point.x += sign * box.width * fraction * 0.4
            case .ribbonTether, .beamSweep:
                path = pack.accent == .beamSweep ? IconicShape.streak : IconicShape.ribbon
                width = box.width
                height = fontSize * 0.16
                point.y += (fraction - 0.5) * fontSize
                rotation = 0
            case .portalRing:
                path = Shape.ring
                width *= 0.45
                point.x += sign * box.width * 0.4
            case .cogMesh:
                path = IconicShape.gear
                point.x = box.minX + fraction * box.width
            case .wingSpread:
                path = sign < 0 ? Shape.halfWingLeft : Shape.halfWingRight
                point.x += sign * box.width * 0.48
                point.y -= fraction * fontSize * 0.4
            case .hexSeal: path = i.isMultiple(of: 2) ? Shape.hexagram : IconicShape.polygon(6, hollow: true)
            case .crescentHalo:
                path = Shape.crescent
                rotation = fraction * 360
            case .vectorDial:
                path = i == 0 ? Shape.ring : Shape.centeredWedge
                if i > 0 {
                    point.x += cos(angle) * fontSize * 0.56
                    point.y += sin(angle) * fontSize * 0.56
                    width = fontSize * 0.14
                    height = width
                    rotation = -fraction * 360 - 90
                }
            }
            let ink = i.isMultiple(of: 2) ? pack.accentColorHex : arrival ? pack.secondaryColorHex : pack.primaryColorHex
            let turn = "\\frz\(Self.pixels(rotation))"
            let change = "\\frz\(Self.pixels(rotation + pack.spinDegrees * sign))\\1a&HFF&"
            let drawing = Self.fromCorner(path)
            if pack.drawsParticles {
                pass.loose.draw(drawing, ink, window, point, width, height, blur: pack.blurPx, tags: turn, change: change, zoom: zoom)
            } else {
                pass.draw(drawing, ink, window, point, width, height, above: !pack.drawsBehind, alpha: "40",
                          blur: pack.blurPx, tags: turn, change: change, zoom: zoom)
            }
        }
        return pass.events.map { event in
            var copy = event
            if copy.layer == KaraokeLayerOrder.stage { copy.layer = look.layer - (hasBackLayer ? 1 : 0) }
            return copy
        }
    }
}
