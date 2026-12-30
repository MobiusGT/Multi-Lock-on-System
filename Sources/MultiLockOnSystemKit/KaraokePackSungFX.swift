import CoreGraphics
import Foundation

/// A complete, portable effect. The only drawing instructions are the closed sets below.
public struct KaraokePackSungFX: Identifiable, PackItem {
    public enum SyllableStyle: String, Codable, CaseIterable, Sendable {
        case impactBurst, orbitalRing, slashCross, risingSparks, shockwavePulse, frameLock, elementalSwirl, petalScatter
        case ribbonTether, lightningArc, comicMark, sealGlyph, shadowTendril, dropletSplash, prismShard, vectorCounter
    }

    public enum SceneStyle: String, Codable, CaseIterable, Sendable {
        case horizonPillars, celestialOrbit, gateCorridor, arenaSpotlights, bloomField, weaponArmory
        case clockworkGears, spiritProcession, energyConvergence, retroGrid, cloudScroll, festivalLanterns
    }

    public enum TextMotion: String, Codable, CaseIterable, Sendable {
        case none, recoilShake, impactSquash, liftPop, flashRim, hollowPhase, tintPulse, tiltSwing
    }

    public enum ShapeDeck: String, Codable, CaseIterable, Sendable {
        case flames, blades, blooms, weather, instruments, crests, comics, phantoms, stars, ribbons, gems, bubbles

        /// Original CC0 silhouettes, in stable dealing order.
        var art: [KaraokeSceneArt] {
            typealias S = SungShape
            switch self {
            case .flames: return [S.flame, S.wisp, S.candle]
            case .blades: return [S.blade, S.slash, S.arrowFeather]
            case .blooms: return [S.petal, S.rosePetals, S.leaf]
            case .weather: return [S.flake, S.gust, S.gloomCloud]
            case .instruments: return [S.scanner, .gear, S.drone]
            case .crests: return [S.crest, S.hempLeaf, S.runeRingInner]
            case .comics: return [S.heart, S.vein, S.softBurst]
            case .phantoms: return [S.ghost, S.slit, S.pupil]
            case .stars: return [S.star, S.sparkle, S.burst]
            case .ribbons: return [S.bow, S.ribbonStrand, S.swirl]
            case .gems: return [.crystal, .facet, .cellEdge]
            case .bubbles: return [S.bubble, S.sweat, .drop]
            }
        }
    }

    public static let maxPerAnimation = 4
    public var id, title, help, groupTitle: String
    public var themeBucket: KaraokeSearchTheme
    public var keywords, searchAliases: [String]
    public var isLineWide: Bool
    public var syllableStyle: SyllableStyle
    public var sceneStyle: SceneStyle
    public var textMotion: TextMotion
    public var shapeDeck: ShapeDeck
    public var intensity, density, blurPx: Double
    public var shapeCount: Int
    public var primaryHex, secondaryHex, accentHex: String
    public var foregroundEnabled: Bool
    public var seedOffset: Int

    public init(id: String, title: String, help: String = "", themeBucket: KaraokeSearchTheme = .packs,
                groupTitle: String = "", keywords: [String] = [], searchAliases: [String] = [], isLineWide: Bool = false,
                syllableStyle: SyllableStyle = .impactBurst, sceneStyle: SceneStyle = .horizonPillars,
                textMotion: TextMotion = .none, shapeDeck: ShapeDeck = .stars,
                intensity: Double = 1, density: Double = 1, blurPx: Double = 0, shapeCount: Int = 6,
                primaryHex: String = "#5EC8FF", secondaryHex: String = "#FFE39A", accentHex: String = "#FFFFFF",
                foregroundEnabled: Bool = false, seedOffset: Int = 0) {
        (self.id, self.title, self.help, self.themeBucket, self.groupTitle) = (id, title, help, themeBucket, groupTitle)
        (self.keywords, self.searchAliases, self.isLineWide) = (keywords, searchAliases, isLineWide)
        (self.syllableStyle, self.sceneStyle, self.textMotion, self.shapeDeck) = (syllableStyle, sceneStyle, textMotion, shapeDeck)
        (self.intensity, self.density, self.blurPx, self.shapeCount) = (intensity, density, blurPx, shapeCount)
        (self.primaryHex, self.secondaryHex, self.accentHex) = (primaryHex, secondaryHex, accentHex)
        (self.foregroundEnabled, self.seedOffset) = (foregroundEnabled, seedOffset)
    }

    public var movesText: Bool { !isLineWide && textMotion != .none }
    public var drawsParticles: Bool {
        !isLineWide && [.risingSparks, .petalScatter, .dropletSplash, .prismShard].contains(syllableStyle)
    }

    public func clamped() -> Self {
        var copy = cleanedMetadata()
        copy.help = KaraokePackCodec.clean(help, 320)
        copy.intensity = packBound(intensity, 0.25...2, 1)
        copy.density = packBound(density, 0.5...2, 1)
        copy.blurPx = packBound(blurPx, 0...6)
        copy.shapeCount = min(10, max(1, shapeCount))
        copy.primaryHex = packHex(primaryHex) ?? "#5EC8FF"
        copy.secondaryHex = packHex(secondaryHex) ?? "#FFE39A"
        copy.accentHex = packHex(accentHex) ?? "#FFFFFF"
        return copy
    }

    public static func clamped(_ items: [Self]) -> [Self] {
        var result: [Self] = [], ids = Set<String>()
        for item in items {
            let safe = item.clamped()
            guard !safe.id.isEmpty, !safe.title.isEmpty, ids.insert(safe.id).inserted else { continue }
            result.append(safe)
            if result.count == maxPerAnimation { break }
        }
        return result
    }
}

extension KaraokeAnimation {
    public var syllablePackSungFX: [KaraokePackSungFX] { packSungFX.filter { !$0.isLineWide } }
    public var lineWidePackSungFX: [KaraokePackSungFX] { packSungFX.filter(\.isLineWide) }
    var hasSyllableSungFX: Bool { sungFX.contains { !$0.kind.isLineWide } || packSungFX.contains { !$0.isLineWide } }
    var hasSungMotion: Bool { sungFX.contains(where: \.kind.movesText) || packSungFX.contains(where: \.movesText) }

    public mutating func togglePackSungFX(_ item: KaraokePackSungFX) {
        if packSungFX.contains(where: { $0.id == item.id }) { removePackSungFX(id: item.id) }
        else if packSungFX.count < KaraokePackSungFX.maxPerAnimation { packSungFX.append(item) }
    }

    public mutating func updatePackSungFX(_ item: KaraokePackSungFX) {
        if let index = packSungFX.firstIndex(where: { $0.id == item.id }) { packSungFX[index] = item }
    }

    public mutating func removePackSungFX(id: String) { packSungFX.removeAll { $0.id == id } }

    struct StoredPackSungFX: Decodable {
        let effects: [KaraokePackSungFX]
        init(from decoder: Decoder) throws {
            var list = try decoder.unkeyedContainer(), values = [KaraokePackSungFX]()
            while !list.isAtEnd && values.count < KaraokePackSungFX.maxPerAnimation {
                let entry = try list.superDecoder()
                guard let item = try? KaraokePackSungFX(from: entry).clamped(),
                      !item.id.isEmpty, !item.title.isEmpty, !values.contains(where: { $0.id == item.id }) else { continue }
                values.append(item)
            }
            effects = values
        }
    }
}

// MARK: - Syllable drawings

extension KaraokePackSungFX {
    private static let bolt = SungShape.art([SungShape.poly([
        (-95, 10), (-12, -32), (-20, -8), (95, -46), (4, 14), (10, -4), (-95, 32)
    ])])

    func drawPackSyllable(_ pass: inout KaraokeSungPass) {
        typealias S = SungShape
        let s = pass.stage, deck = shapeDeck.art
        let count = min(KaraokeParticleLayer.maxPerSyllable, s.count(shapeCount))
        let duration = min(900, max(240, s.length + 80))
        let inks = [primaryHex, secondaryHex, accentHex]
        let radius = max(22, s.high + 5)
        for i in 0..<count {
            let art = s.pick(deck, i), ink = inks[i % inks.count]
            let side = i.isMultiple(of: 2) ? 1.0 : -1.0
            let a = 2 * Double.pi * Double(i) / Double(count) + s.some("phase", 0, 0...0.8)
            let x = cos(a), y = sin(a), u = s.across(i, of: count)
            let time = min(i * 10, duration / 3)..<duration
            let spin = s.some("spin", i, -75...75)
            let pop = KaraokeSungPass.Key(time, opacity: 0.25, zoom: 1.45, angle: spin)
            switch syllableStyle {
            case .impactBurst:
                if i == 0 {
                    pass.draw(S.burst, ink, time, 0, 0, 58, opacity: 0.78, blur: blurPx, keys: [pop])
                } else {
                    pass.draw(art, ink, time, x * 16, y * 16, 12, 10, to: (x * 46, y * 46), angle: spin, keys: [pop])
                }
            case .orbitalRing:
                if i == 0 {
                    pass.draw(.ring, ink, time, 0, 0, 2 * s.half + 28, radius, blur: blurPx, angle: -17)
                } else {
                    pass.draw(art, ink, time, x * (s.half + 11), y * radius * 0.6, 9, 9, keys: [.init(time, angle: 300)], pivot: (0, 0))
                }
            case .slashCross:
                pass.draw(i < 2 ? S.slash : art, ink, time, -14, u * 9, i < 2 ? 72 : 25, 6,
                          to: (14, u * 9), blur: blurPx, angle: side * 32, keys: [.init(time, zoom: 0.5)])
            case .risingSparks, .petalScatter, .dropletSplash, .prismShard:
                let start = u * s.half
                let end: (Double, Double)
                let shape: KaraokeSceneArt
                switch syllableStyle {
                case .risingSparks: (shape, end) = (art, (start + x * 12, radius + 24 + y * 12))
                case .petalScatter: (shape, end) = (i.isMultiple(of: 2) ? S.petal : art, (start + 19, -radius - 16 + y * 14))
                case .dropletSplash: (shape, end) = (i.isMultiple(of: 2) ? .drop : art, (u * (s.half + 24), 38 - 35 * u * u))
                default: (shape, end) = (i.isMultiple(of: 2) ? .crystal : art, (x * 44, y * 44))
                }
                pass.loose.draw(shape, ink, time, start, syllableStyle == .petalScatter ? radius : -6, 8, 12,
                                to: end, blur: blurPx, angle: -spin, keys: [pop])
            case .shockwavePulse:
                pass.draw(i == 0 ? art : .ring, ink, time, 0, 0, 12 + Double(i * 3), opacity: 0.68, blur: blurPx,
                          keys: [.init(time, opacity: 0, zoom: 3.5)])
            case .frameLock:
                pass.draw(i == 0 ? S.scanner : art, ink, time, i == 0 ? 0 : side * (s.half + 8), i == 0 ? 0 : u * radius,
                          i == 0 ? 2 * s.half + 24 : 8, i == 0 ? 50 : 8, blur: blurPx, keys: [.init(time, zoom: 0.8)])
            case .elementalSwirl:
                pass.draw(i == 0 ? S.swirl : art, ink, time, x * radius, y * radius, 18, 15, blur: blurPx,
                          keys: [.init(time, zoom: 0.5, angle: 220)], pivot: (0, 0))
            case .ribbonTether:
                let reach = s.after?.x ?? (s.half + 20)
                pass.draw(i == 0 ? S.ribbonStrand : art, ink, time, reach / 2, -radius + u * 5,
                          i == 0 ? reach : 12, 10, to: (reach / 2 + u * 8, -radius - u * 5), blur: blurPx)
            case .lightningArc:
                pass.draw(i == 0 ? art : Self.bolt, ink, time, x * radius, y * radius, i == 0 ? 12 : 34, 14,
                          blur: blurPx, angle: -a * 180 / .pi, keys: [.init(time, opacity: 0, hex: accentHex)])
            case .comicMark:
                pass.draw(art, ink, time, u * (s.half + 9), radius, 14, 14, to: (u * (s.half + 14), radius + 12),
                          blur: blurPx, angle: -spin, keys: [pop], edge: (secondaryHex, 0.7))
            case .sealGlyph:
                pass.draw(i == 0 ? S.runeRing : art, ink, time, i == 0 ? 0 : 27 * x, i == 0 ? 0 : 27 * y,
                          i == 0 ? 61 : 10, blur: blurPx, keys: [.init(time, angle: side * 60)])
            case .shadowTendril:
                pass.draw(i == 0 ? art : S.wisp, ink, time, u * s.half, -radius, 13, 30, to: (u * s.half + x * 8, 4),
                          opacity: 0.76, blur: blurPx, keys: [.init(time, stretch: .by(0.5, 1.8))])
            case .vectorCounter:
                let digit = KaraokeSceneArt(path: KaraokeHandoffShape.centeredDigit((s.index + 1) % 10))
                pass.draw(i == 0 ? digit : art, ink, time, i == 0 ? 0 : u * s.half, radius + 11,
                          i == 0 ? 12 : 4, i == 0 ? 19 : 5, blur: blurPx, keys: [.init(time, hex: accentHex)])
            }
        }
    }
}

// MARK: - One stage per logical line

extension KaraokePackSungFX {
    func drawPackScene(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let frame = stage.screen, unit = stage.unit, deck = shapeDeck.art
        let count = pass.count(shapeCount, atLeast: 2), span = 0..<stage.durationMs
        let middle = CGPoint(x: frame.midX, y: frame.midY)
        let blur = blurPx * unit
        func prop(_ i: Int) -> KaraokeSceneArt {
            deck[stage.part.engine.variantIndex(key: stage.part.key, count: deck.count, syllable: i)]
        }
        for i in 0..<count {
            let f = (Double(i) + 0.5) / Double(count), angle = f * 2 * .pi
            let x = frame.minX + frame.width * f, y = frame.minY + frame.height * f
            let ink = i.isMultiple(of: 2) ? primaryHex : secondaryHex
            let size = stage.number("size", i, 0, 54...118) * unit
            let orbit = CGPoint(x: frame.midX + cos(angle) * frame.width * 0.38, y: frame.midY + sin(angle) * frame.height * 0.34)
            let drift = stage.number("drift", i, 0, -40...40) * unit
            switch sceneStyle {
            case .horizonPillars:
                let height = size * 3
                pass.draw(.slab, ink, .init(x: x, y: frame.maxY - height / 2), .by(size * 0.7, height),
                          opacity: 0.42, blur: blur, keys: [.init(span, stretch: .by(1, 1.24))])
                pass.draw(.bar, accentHex, .init(x: x, y: frame.maxY - height), .by(size, 6 * unit), layer: 1)
            case .celestialOrbit:
                if i == 0 { pass.draw(.ring, secondaryHex, middle, .by(frame.width * 0.76, frame.height * 0.68), opacity: 0.36) }
                pass.draw(.disc, ink, orbit, .by(size, size), opacity: 0.55, blur: blur, keys: [.init(span, zoom: 0.65)])
                pass.draw(.ring, accentHex, orbit, .by(size * 1.6, size * 0.36), angle: drift / unit, layer: 1)
            case .gateCorridor:
                pass.draw(SungShape.gate, ink, middle, .by(frame.width * f, frame.height * f), opacity: 0.36, blur: blur,
                          keys: [.init(span, opacity: 0.1, zoom: 1.6)])
            case .arenaSpotlights:
                pass.draw(.beam, ink, .init(x: x, y: frame.midY), .by(size * 2, frame.height), opacity: 0.28, blur: blur,
                          angle: -24, keys: [.init(span, angle: 24)])
            case .bloomField:
                let stem = CGPoint(x: x, y: frame.maxY - size * 1.5)
                pass.draw(SungShape.rosePetals, ink, stem, .by(size * 2, size * 2), opacity: 0.62, blur: blur,
                          keys: [.init(span, zoom: 1.3, angle: 60)])
                pass.draw(SungShape.roseHeart, accentHex, stem, .by(size, size), layer: 1)
            case .weaponArmory:
                pass.draw(SungShape.blade, ink, orbit, .by(size * 3, size * 0.32), opacity: 0.74, blur: blur,
                          angle: -360 * f, keys: [.init(span, zoom: 1.4)])
            case .clockworkGears:
                pass.draw(.gear, ink, orbit, .by(size * 2, size * 2), opacity: 0.52, blur: blur,
                          keys: [.init(span, angle: i.isMultiple(of: 2) ? 110 : -110)])
            case .spiritProcession:
                let row = frame.midY + sin(angle) * size
                pass.draw(SungShape.ghost, ink, .init(x: x, y: row), .by(size, size * 1.2),
                          to: .init(x: x + size, y: row - drift), opacity: 0.57, blur: blur)
            case .energyConvergence:
                pass.draw(SungShape.flame, ink, orbit, .by(size, size * 1.8), to: middle, opacity: 0.54, blur: blur,
                          angle: 90 - 360 * f, keys: [.init(span, hex: accentHex, zoom: 0.4)])
            case .retroGrid:
                pass.draw(.block, ink, .init(x: x, y: frame.midY), .by(3 * unit, frame.height), opacity: 0.56, blur: blur)
                pass.draw(.block, ink, .init(x: frame.midX, y: y), .by(frame.width, 3 * unit), opacity: 0.56, blur: blur)
                pass.draw(.cellEdge, accentHex, .init(x: x, y: y), .by(size, size), keys: [.init(span, angle: 120)], layer: 1)
            case .cloudScroll:
                pass.draw(SungShape.clouds(i), ink, .init(x: x, y: y), .by(size * 4, size),
                          to: .init(x: x + 180 * unit, y: y + drift), opacity: 0.46, blur: blur)
            case .festivalLanterns:
                let center = CGPoint(x: x, y: frame.minY + size * 1.6)
                pass.draw(.lantern, ink, center, .by(size, size * 1.4), opacity: 0.74, blur: blur)
                pass.draw(.ribs, accentHex, center, .by(size, size * 1.4), opacity: 0.65, layer: 1)
            }
            pass.draw(prop(i), accentHex, orbit, .by(size * 0.32, size * 0.32), opacity: 0.73, layer: 1)
            let edge = i.isMultiple(of: 2) ? frame.minY + 36 * unit : frame.maxY - 36 * unit
            pass.draw(prop(i), ink, .init(x: x, y: edge), .by(26 * unit, 26 * unit),
                      to: .init(x: x + drift, y: edge), blur: blur, layer: 2, isAccent: true)
        }
        for (i, beat) in pass.beats(atMost: 24).enumerated() {
            let point = CGPoint(x: beat.center.x, y: stage.line.midY - 54 * stage.size)
            pass.draw(prop(i), accentHex, point, .by(26 * unit, 26 * unit), during: beat.time,
                      keys: [.init(beat.time, opacity: 0, zoom: beat.isHeld ? 2 : 1.3)], layer: 2)
        }
    }
}
