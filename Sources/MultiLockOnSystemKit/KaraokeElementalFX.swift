import CoreGraphics
import Foundation

// MARK: - 19u Eight elements with four styles each

/// The elements of `KaraokeSignatureFXKind.elementalForce`.
public enum KaraokeElementFamily: String, CaseIterable, Codable, Sendable {
    case none
    case fire, water, lightning, wind, ice, earth, nature, lightAndVoid

    /// Those that someone can choose.
    public static let all: [Self] = allCases.filter { $0 != .none }

    public var styles: [KaraokeElementStyle] { KaraokeElementStyle.allCases.filter { $0 != .none && $0.family == self } }

    /// A family that this version does not know draws nothing.
    public init(from decoder: Decoder) throws { self = (try? decoder.singleValueContainer().decode(String.self)).flatMap(Self.init) ?? Self.none }
}

/// How an element looks. Each one has shapes that take turns, so two syllables next to each other never look the same.
public enum KaraokeElementStyle: String, CaseIterable, Codable, Sendable {
    /// Of a file that has none, or one that this version does not know.
    case none
    case flameTongues, cinderEmbers, plasmaJet, fireballRing
    case inkWave, risingBubbles, raindropRipples, hydroSplash
    case skyBolt, sparkCage, railgunArc, goldenCrackle
    case cycloneRibbons, leafGale, airBlade, dandelionDrift
    case hexShardFreeze, blizzardDrift, glassShatter, auroraVeil
    case magmaSeam, stoneDebris, sandstormSweep, geodePop
    case sakuraTempest, thornyVine, fireflyMeadow, mapleDrift
    case haloBeam, eclipseCorona, darkVortex, realityRift

    /// Those that someone can choose.
    public static let all: [Self] = allCases.filter { $0 != .none }

    public var family: KaraokeElementFamily {
        switch self {
        case .none: .none
        case .flameTongues, .cinderEmbers, .plasmaJet, .fireballRing: .fire
        case .inkWave, .risingBubbles, .raindropRipples, .hydroSplash: .water
        case .skyBolt, .sparkCage, .railgunArc, .goldenCrackle: .lightning
        case .cycloneRibbons, .leafGale, .airBlade, .dandelionDrift: .wind
        case .hexShardFreeze, .blizzardDrift, .glassShatter, .auroraVeil: .ice
        case .magmaSeam, .stoneDebris, .sandstormSweep, .geodePop: .earth
        case .sakuraTempest, .thornyVine, .fireflyMeadow, .mapleDrift: .nature
        case .haloBeam, .eclipseCorona, .darkVortex, .realityRift: .lightAndVoid
        }
    }

    public init(from decoder: Decoder) throws { self = (try? decoder.singleValueContainer().decode(String.self)).flatMap(Self.init) ?? Self.none }

    /// Its own colors: the main one, the accent, and the light. The first two can be changed.
    public var inks: [String] {
        switch self {
        case .none: ["#FFFFFF", "#FFFFFF", "#FFFFFF"]
        case .flameTongues: ["#FF4A12", "#FFB21F", "#FFF3B8"]
        case .cinderEmbers: ["#FF6A1F", "#7D6E68", "#FFD98A"]
        case .plasmaJet: ["#1E6BFF", "#52D6FF", "#F2FCFF"]
        case .fireballRing: ["#FF3D0A", "#FFA726", "#FFF6D0"]
        case .inkWave: ["#17457E", "#5FA9D6", "#F6F3E6"]
        case .risingBubbles: ["#5CD0F0", "#B9F1FF", "#FFFFFF"]
        case .raindropRipples: ["#58A6E8", "#BCE4FF", "#FFFFFF"]
        case .hydroSplash: ["#1C9BF0", "#8AE3FF", "#FFFFFF"]
        case .skyBolt: ["#7A6BFF", "#BFD4FF", "#FFFFFF"]
        case .sparkCage: ["#29C7FF", "#A6F0FF", "#FFFFFF"]
        case .railgunArc: ["#2F7BFF", "#8CF4FF", "#FFFFFF"]
        case .goldenCrackle: ["#FFB300", "#FFE45C", "#FFFBE0"]
        case .cycloneRibbons: ["#7FE3D0", "#D3FFF4", "#FFFFFF"]
        case .leafGale: ["#4FA84A", "#B7D957", "#EAF7D0"]
        case .airBlade: ["#8FD8EA", "#E4FBFF", "#FFFFFF"]
        case .dandelionDrift: ["#FFF8E8", "#E7D9A8", "#FFFFFF"]
        case .hexShardFreeze: ["#6FCBFF", "#D5F4FF", "#FFFFFF"]
        case .blizzardDrift: ["#FFFFFF", "#BFE3FF", "#FFFFFF"]
        case .glassShatter: ["#9BDCF5", "#EAFBFF", "#FFFFFF"]
        case .auroraVeil: ["#3DF0A2", "#8F6BFF", "#C9FFF0"]
        case .magmaSeam: ["#FF4B0F", "#FFC53D", "#2B1A18"]
        case .stoneDebris: ["#7C6F64", "#B9AA98", "#E9DFCF"]
        case .sandstormSweep: ["#D9A95B", "#F3D79B", "#FFF1CE"]
        case .geodePop: ["#8E4DE0", "#D79BFF", "#5C5360"]
        case .sakuraTempest: ["#FF9DBF", "#FFD3E2", "#FFF4F8"]
        case .thornyVine: ["#2F7D46", "#86C46B", "#D8325A"]
        case .fireflyMeadow: ["#FFD83A", "#3F7B45", "#FFFBD0"]
        case .mapleDrift: ["#D9441E", "#F29A2E", "#FFD98A"]
        case .haloBeam: ["#FFE79A", "#FFFDF2", "#FFFFFF"]
        case .eclipseCorona: ["#FF9A2A", "#0B0A12", "#FFF6DC"]
        case .darkVortex: ["#5B2BB8", "#C06BFF", "#0D0716"]
        case .realityRift: ["#22E5FF", "#FF2FB4", "#120A26"]
        }
    }

    /// The drawings that take turns, dealt by `KaraokeEffectVariationEngine`.
    var deck: [String] {
        switch self {
        case .none: []
        case .flameTongues: ElementalShape.flames
        case .cinderEmbers: ElementalShape.cinders
        case .plasmaJet: ElementalShape.jets
        case .fireballRing: ElementalShape.fireRings
        case .inkWave: ElementalShape.inkWaves
        case .risingBubbles: ElementalShape.bubbles
        case .raindropRipples: ElementalShape.ripples
        case .hydroSplash: ElementalShape.splashes
        case .skyBolt: ElementalShape.skyBolts
        case .sparkCage: ElementalShape.sparks
        case .railgunArc: ElementalShape.railArcs
        case .goldenCrackle: ElementalShape.crackles
        case .cycloneRibbons: ElementalShape.ribbons
        case .leafGale: ElementalShape.leaves
        case .airBlade: ElementalShape.airBlades
        case .dandelionDrift: ElementalShape.dandelions
        case .hexShardFreeze: ElementalShape.hexShards
        case .blizzardDrift: ElementalShape.flakes
        case .glassShatter: ElementalShape.glassShards
        case .auroraVeil: ElementalShape.veils
        case .magmaSeam: ElementalShape.seams
        case .stoneDebris: ElementalShape.rocks
        case .sandstormSweep: ElementalShape.sand
        case .geodePop: ElementalShape.crystals
        case .sakuraTempest: ElementalShape.petals
        case .thornyVine: ElementalShape.vines
        case .fireflyMeadow: ElementalShape.lights
        case .mapleDrift: ElementalShape.maples
        case .haloBeam: ElementalShape.beams
        case .eclipseCorona: ElementalShape.coronas
        case .darkVortex: ElementalShape.vortices
        case .realityRift: ElementalShape.rifts
        }
    }

    var deckKey: String { "element.\(rawValue)" }
}

// MARK: - A syllable and its element

/// Where one syllable is, and the times and colors of what is drawn around it. All sizes follow the text, so a large line has large flames.
struct KaraokeBeatStage {
    let piece: KaraokeLineLayout.Piece
    let index: Int
    let engine: KaraokeEffectVariationEngine
    /// A fortieth of the size of the font, larger or smaller with the slider of the effect.
    let px: Double
    let isVertical: Bool
    let lineEnd: Int
    let inks: [String]
    /// How many of its shapes an effect draws, from 0 to 1.
    var density = 1.0

    var start: Int { piece.startCs * 10 }
    var end: Int { piece.endCs * 10 }
    var length: Int { end - start }
    /// Half as wide as the syllable, but not much less than a letter.
    var half: Double { max(piece.length / 2, 14 * px) }

    /// Along the text and away from it, in units of `px`.
    func at(_ along: Double, _ away: Double = 0) -> CGPoint { spot(along * px, away * px) }
    /// The same with script pixels along the text.
    func spot(_ along: Double, _ away: Double) -> CGPoint {
        isVertical ? CGPoint(x: piece.center.x + away, y: piece.center.y + along) : CGPoint(x: piece.center.x + along, y: piece.center.y - away)
    }
    /// From a moment of the syllable on, in milliseconds.
    func time(_ from: Int, _ long: Int) -> Range<Int> { (start + from)..<max(start + from + 10, start + from + long) }
    func count(_ usual: Int) -> Int { max(1, Int((Double(usual) * density).rounded())) }
    /// The same number for the same line and syllable every time.
    func some(_ key: String, _ particle: Int, _ low: Double, _ high: Double) -> Double { engine.sample(key: key, syllable: index, particle: particle, low: low, high: high) }
}

extension KaraokeLineAnimator {
    /// What an element does around one syllable: 12 shapes at most. The ones that it cannot do without come first, because a long line
    /// takes the last ones away.
    func elementalBeat(_ style: KaraokeElementStyle, _ stage: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        switch style.family {
        case .none: break
        case .fire: fire(style, stage, &paint)
        case .water: water(style, stage, &paint)
        case .lightning: lightning(style, stage, &paint)
        case .wind: wind(style, stage, &paint)
        case .ice: ice(style, stage, &paint)
        case .earth: earth(style, stage, &paint)
        case .nature: nature(style, stage, &paint)
        case .lightAndVoid: lightAndVoid(style, stage, &paint)
        }
    }

    private func card(_ style: KaraokeElementStyle, _ s: KaraokeBeatStage, _ particle: Int = 0) -> KaraokeEffectVariationEngine.Draw {
        s.engine.draw(key: style.deckKey, drawings: style.deck, syllable: s.index, particle: particle)
    }

    /// From one side to the other, evenly: -1, 0 and 1 for three.
    private func across(_ place: Int, of count: Int) -> Double { count < 2 ? 0 : 2 * Double(place) / Double(count - 1) - 1 }

    // MARK: Fire

    private func fire(_ style: KaraokeElementStyle, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, main = s.inks[0], accent = s.inks[1], light = s.inks[2], burn = s.time(0, s.length + 220)
        switch style {
        case .flameTongues:
            let count = s.count(5)
            for i in 0..<count {
                let card = card(style, s, i), side = across(i, of: count), tall = (58 - 16 * abs(side)) * px * card.scale, wide = (26 - 5 * abs(side)) * px
                let foot = s.spot(side * s.half * 0.9, tall * 0.5 - 20 * px), tip = s.spot(side * s.half * 0.8, tall * 0.5 - 12 * px), mirror = card.isMirrored ? "\\fry180" : ""
                // It licks up twice while it is there.
                let lick = "\(mirror)\\t(0,140,\\fscy\(Self.pixels(tall * 1.18))\\frz\(Self.pixels(card.tilt / 3)))\\t(140,300,\\fscy\(Self.pixels(tall * 0.9))\\frz\(Self.pixels(-card.tilt / 3)))"
                paint.draw(card.drawing, main, burn, foot, wide, tall, to: tip, alpha: "28", blur: 2.4, tags: lick, change: "\\1a&H90&", fade: 160)
                paint.draw(ElementalShape.flameCore, i.isMultiple(of: 2) ? accent : light, burn, foot, wide * 0.5, tall * 0.62, to: s.spot(side * s.half * 0.8, tall * 0.4 - 14 * px), alpha: "20", blur: 0.8, tags: licks(tall * 0.62, card), fade: 140)
            }
            for i in 0..<2 { paint.loose.draw(IconicShape.disc, accent, s.time(60 * i, 420), s.at(Double(i * 22 - 11), 4), 3 * px, 3 * px, to: s.at(Double(i * 30 - 15), 48), above: true, zoom: 0.2) }
        case .cinderEmbers:
            paint.draw(IconicShape.disc, main, burn, s.at(0, -14), 2.4 * s.half, 20 * px, alpha: "70", blur: 7, fade: 200)
            for i in 0..<s.count(10) {
                let card = card(style, s, i), isAsh = i % 3 == 2, dx = card.tilt * 0.9 + (Double(i) - 4.5) * 4
                paint.loose.draw(card.drawing, isAsh ? accent : i.isMultiple(of: 2) ? main : light, s.time(i * 35, Int(620 * card.speed)), s.spot(s.half * across(i, of: 10), -16 * px), (isAsh ? 6 : 4.5) * px * card.scale, (isAsh ? 5 : 4.5) * px * card.scale,
                           to: s.at(dx + Double(i % 2) * 12, 40 * card.spread + 6), above: true, alpha: isAsh ? "30" : "00", blur: isAsh ? 0 : 0.8, tags: card.turn, change: "\\frz\(200 + i * 40)\\1a&HB0&", zoom: 0.35, fade: 160)
            }
        case .plasmaJet:
            let card = card(style, s), tall = 86 * px * card.scale, wide = 24 * px, flight = s.time(0, s.length + 120), foot = s.spot(0, tall * 0.36 - 20 * px), top = s.spot(0, tall * 0.42 - 16 * px)
            for (ink, part, soft) in [(main, 1.0, 5.0), (accent, 0.66, 1.6), (light, 0.32, 0.6)] {
                paint.draw(card.drawing, ink, flight, foot, wide * part, tall * (0.55 + 0.45 * part), to: top, alpha: part == 1 ? "30" : "10", blur: soft,
                           tags: "\\t(0,80,\\fscx\(Self.pixels(wide * part * 1.3)))\\t(80,180,\\fscx\(Self.pixels(wide * part * 0.8)))", fade: 110)
            }
            paint.draw(ElementalShape.shockDiamonds, light, flight, foot, wide * 0.36, tall * 0.8, to: top, blur: 0.6, tags: "\\t(0,90,\\1a&H60&)\\t(90,180,\\1a&H00&)")
            for side in [-1.0, 1] { paint.draw(ElementalShape.flameCore, accent, flight, s.spot(side * s.half * 0.8, -6 * px), 9 * px, 30 * px, to: s.spot(side * s.half * 0.86, 2 * px), alpha: "30", blur: 1.6, fade: 120) }
            for i in 0..<s.count(5) { paint.loose.draw(IconicShape.glint, light, s.time(i * 45, 260), s.at(Double(i * 7 - 14), -10), 6 * px, 6 * px, to: s.at(Double(i * 13 - 26), 34 + Double(i % 2) * 16), above: true, zoom: 0.2) }
        case .fireballRing:
            let burst = s.time(0, min(620, s.length + 260))
            for i in 0..<3 {
                let card = card(style, s, i), size = Double(46 - i * 10) * px
                paint.draw(card.drawing, [main, accent, light][i], s.time(i * 40, min(620, s.length + 220)), s.at(0), size, size, alpha: i == 0 ? "20" : "10", blur: i == 0 ? 2.6 : 0.8, tags: card.turn, change: "\\frz\(i.isMultiple(of: 2) ? 80 : -80)\\1a&HFF&", zoom: 2.7)
            }
            paint.draw(IconicShape.disc, light, s.time(0, 180), s.at(0), 26 * px, 26 * px, alpha: "40", blur: 5, change: "\\1a&HFF&", zoom: 2.2, fade: 90)
            for i in 0..<s.count(8) {
                let angle = Double(i) * .pi / 4 + 0.3, far = 52.0 + Double(i % 3) * 8
                paint.loose.draw(ElementalShape.cinders[i % 4], i.isMultiple(of: 2) ? accent : main, burst, s.at(14 * cos(angle), 14 * sin(angle)), 6 * px, 5 * px, to: s.at(far * cos(angle), far * sin(angle)), above: true, change: "\\frz\(120 + i * 30)", zoom: 0.3)
            }
        default: break
        }
    }

    private func licks(_ tall: Double, _ card: KaraokeEffectVariationEngine.Draw) -> String {
        "\(card.isMirrored ? "\\fry180" : "")\\t(0,140,\\fscy\(Self.pixels(tall * 1.2)))\\t(140,300,\\fscy\(Self.pixels(tall * 0.85)))"
    }

    // MARK: Water

    private func water(_ style: KaraokeElementStyle, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, main = s.inks[0], accent = s.inks[1], light = s.inks[2], flow = s.time(0, s.length + 260)
        switch style {
        case .inkWave:
            for i in 0..<2 {
                let card = card(style, s, i), side = i == 0 ? 1.0 : -1, turn = i == 0 ? "" : "\\fry180", wide = max(2.4 * s.half, 54 * px) * (i == 0 ? 1 : 0.8), tall = (i == 0 ? 56 : 42) * px
                let from = s.spot(-side * 16 * px, -20 * px), to = s.spot(side * 8 * px, 2 * px)
                // Paper white around the ink, as on a woodblock print.
                paint.draw(card.drawing, main, flow, from, wide, tall, to: to, tags: "\\bord\(Self.pixels(1.4 * px))\\3c\(Self.code(light))\(turn)", change: "\\frz\(side > 0 ? 6 : -6)", fade: 180)
                paint.draw(ElementalShape.waveStripes, accent, flow, s.spot(-side * 16 * px - side * wide * 0.16, -22 * px), wide * 0.56, tall * 0.8, to: s.spot(side * 8 * px - side * wide * 0.16, 0), tags: turn, change: "\\frz\(side > 0 ? 6 : -6)", fade: 180)
            }
            for i in 0..<s.count(6) {
                let angle = 0.5 + Double(i) * 0.42
                paint.loose.draw(IconicShape.disc, i.isMultiple(of: 2) ? light : accent, s.time(60 + i * 25, 420), s.at(18 * cos(angle), 18), 5 * px, 5 * px, to: s.at(46 * cos(angle), 20 + 30 * sin(angle)), above: true, zoom: 0.3)
            }
        case .risingBubbles:
            for i in 0..<s.count(9) {
                let card = card(style, s, i), size = Double([15, 9, 12, 7, 17, 8, 11, 6, 10][i % 9]) * px * card.scale, away = i.isMultiple(of: 2) ? 1.0 : -1
                paint.loose.draw(card.drawing, i % 3 == 1 ? light : i % 3 == 2 ? accent : main, s.time(i * 45, Int(700 * card.speed)), s.spot(s.half * across(i, of: 9), -20 * px), size, size, to: s.spot(s.half * across(i, of: 9) + away * 9 * px, 42 * px * card.spread), above: true, alpha: "18",
                           tags: "\\t(0,160,\\frx14\\fscx\(Self.pixels(size * 0.88)))\\t(160,360,\\fscx\(Self.pixels(size * 1.1)))", change: "\\1a&H50&", fade: 90)
            }
            for i in 0..<2 { paint.loose.draw(ElementalShape.crackles[i], light, s.time(500 + i * 90, 160), s.at(Double(i * 26 - 13), 40), 8 * px, 8 * px, above: true, alpha: "30", change: "\\1a&HFF&", zoom: 2.2) }
            paint.draw(IconicShape.disc, main, flow, s.at(0, -16), 2.4 * s.half, 16 * px, alpha: "98", blur: 6, fade: 200)
        case .raindropRipples:
            for i in 0..<s.count(4) {
                let card = card(style, s, i), wide = 30 * px
                paint.draw(card.drawing, i.isMultiple(of: 2) ? main : accent, s.time(i * 110, 640), s.at(0, -16), wide, wide * 0.32, alpha: "10", blur: 0.5, change: "\\1a&HFF&\\fscx\(Self.pixels(4.6 * wide))\\fscy\(Self.pixels(1.5 * wide))", fade: 220)
            }
            let fall = max(0, s.start - 170)..<max(10, s.start)
            paint.loose.draw(ElementalShape.drops[s.index % 3], accent, fall, s.at(0, 76), 8 * px, 15 * px, to: s.at(0, -10), above: true, tags: "\\bord\(Self.pixels(0.6 * px))\\3c\(Self.code(main))", fade: 0)
            for i in 0..<s.count(5) {
                let side = across(i, of: 5)
                paint.loose.draw(ElementalShape.drops[i % 3], i.isMultiple(of: 2) ? light : accent, s.time(10 * i, 300), s.at(4 * side, -14), 5 * px, 7 * px, to: s.at(34 * side, 22 - 16 * abs(side)), above: true, tags: "\\frz\(Int(-28 * side))", zoom: 0.4)
            }
        case .hydroSplash:
            let card = card(style, s), wide = max(2.3 * s.half, 56 * px), tall = 62 * px * card.scale, crown = s.time(0, min(560, s.length + 260))
            for (ink, part, soft) in [(main, 1.0, 1.2), (accent, 0.7, 0.4)] {
                paint.draw(card.drawing, ink, crown, s.spot(0, 0.12 * tall * part - 16 * px), wide * part, tall * part * 0.4, to: s.spot(0, 0.5 * tall * part - 20 * px), alpha: "20", blur: soft, tags: card.isMirrored ? "\\fry180" : "", change: "\\fscy\(Self.pixels(tall * part * 1.2))\\1a&H90&", fade: 170)
            }
            for side in [-1.0, 1] { paint.loose.draw(IconicShape.streak, light, s.time(0, 240), s.spot(side * s.half * 0.4, -14 * px), 34 * px, 6 * px, to: s.spot(side * (s.half + 34 * px), -6 * px), above: true, blur: 0.5, tags: side < 0 ? "\\fry180" : "", zoom: 0.5) }
            for i in 0..<s.count(8) {
                let side = across(i, of: 8), rise = 46 - 22 * abs(side)
                paint.loose.draw(ElementalShape.drops[i % 3], i.isMultiple(of: 2) ? accent : light, s.time(i % 3 * 30, 380), s.spot(side * s.half * 0.5, -8 * px), 6 * px, 9 * px, to: s.spot(side * (s.half + 22 * px), rise * px), above: true, tags: "\\frz\(Int(-36 * side))", zoom: 0.35)
            }
        default: break
        }
    }

    // MARK: Lightning

    private func lightning(_ style: KaraokeElementStyle, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, main = s.inks[0], accent = s.inks[1], light = s.inks[2]
        let flicker = "\\t(40,50,\\1a&HB0&)\\t(90,100,\\1a&H00&)\\t(140,150,\\1a&HA0&)\\t(180,190,\\1a&H10&)"
        switch style {
        case .skyBolt:
            let strike = s.time(-20, 300)
            for i in 0..<2 {
                let card = card(style, s, i), tall = (i == 0 ? 128.0 : 96) * px, wide = (i == 0 ? 46.0 : 34) * px, spot = s.spot(Double(i) * 0.6 * s.half, tall / 2 - 16 * px), mirror = card.isMirrored ? "\\fry180" : ""
                paint.draw(card.drawing, i == 0 ? main : accent, i == 0 ? strike : s.time(70, 210), spot, wide, tall, alpha: "30", blur: 4, tags: mirror + flicker, fade: 90)
                paint.draw(card.drawing, light, i == 0 ? strike : s.time(70, 210), spot, wide, tall, alpha: i == 0 ? "00" : "40", blur: 0.5, tags: mirror + flicker, fade: 90)
            }
            paint.draw(IconicShape.disc, accent, s.time(0, 240), s.at(0, -14), 1.6 * s.half, 14 * px, alpha: "30", blur: 5, change: "\\1a&HFF&", zoom: 2)
            for i in 0..<s.count(6) {
                let angle = 0.25 + Double(i) * 0.53
                paint.loose.draw(IconicShape.streak, i.isMultiple(of: 2) ? light : accent, s.time(10, 260), s.at(8 * cos(angle), -12), 13 * px, 2.4 * px, to: s.at(46 * cos(angle), -12 + 30 * sin(angle)), above: true, tags: "\\frz\(Int(angle * 180 / .pi))", zoom: 0.3)
            }
        case .sparkCage:
            let slots = s.count(12), step = max(40, (s.length + 60) / 6)
            for i in 0..<slots {
                let card = card(style, s, i), side = i % 4, wide = max(1.1 * s.half, 26 * px) * card.scale, high = 11 * px
                let spot = switch side { case 0: s.spot(-0.35 * s.half, 24 * px); case 1: s.spot(0.35 * s.half, -22 * px); case 2: s.spot(s.half + 8 * px, 0); default: s.spot(-s.half - 8 * px, 0) }
                let turn = side < 2 ? "\\frz\(Self.pixels(card.tilt / 3))" : "\\frz\(Self.pixels(90 + card.tilt / 2))"
                paint.loose.draw(card.drawing, i % 3 == 0 ? light : i % 3 == 1 ? accent : main, s.time(i / 2 * step, step + 70), spot, side < 2 ? wide : 34 * px, high, above: true, blur: i % 3 == 2 ? 2 : 0.6, tags: turn + "\\t(20,30,\\1a&H90&)\\t(50,60,\\1a&H00&)", fade: 30)
            }
        case .railgunArc:
            let long = 2 * s.half + 46 * px, shot = s.time(0, 330)
            paint.draw(IconicShape.streak, main, shot, s.spot(-0.2 * long, 0), long * 0.5, 13 * px, to: s.spot(0, 0), alpha: "28", blur: 4, change: "\\fscx\(Self.pixels(1.5 * long))\\1a&HB0&", fade: 120)
            paint.draw(IconicShape.streak, light, shot, s.spot(-0.2 * long, 0), long * 0.5, 4 * px, to: s.spot(0, 0), blur: 0.6, change: "\\fscx\(Self.pixels(1.5 * long))\\1a&H70&", fade: 120)
            for i in 0..<s.count(4) {
                let card = card(style, s, i)
                paint.draw(card.drawing, i.isMultiple(of: 2) ? accent : light, s.time(40 + i * 70, 170), s.spot(0, Double(i % 2 == 0 ? 14 : -13) * px), long, 15 * px, above: true, blur: 0.6, tags: (card.isMirrored ? "\\fry180" : "") + "\\t(40,50,\\1a&HA0&)\\t(80,90,\\1a&H00&)", fade: 60)
            }
            for i in 0..<3 { paint.draw(IconicShape.ring, accent, s.time(i * 50, 260), s.spot(-0.5 * long + Double(i) * 0.24 * long, 0), 8 * px, 32 * px, alpha: "20", blur: 0.8, change: "\\1a&HFF&", zoom: 1.7) }
            for i in 0..<3 { paint.loose.draw(IconicShape.glint, light, s.time(60 + i * 20, 220), s.spot(0.5 * long, 0), 9 * px, 9 * px, to: s.spot(0.5 * long + 18 * px, Double(i - 1) * 18 * px), above: true, zoom: 0.2) }
        case .goldenCrackle:
            let life = s.time(0, s.length + 160), size = max(2.6 * s.half, 74 * px)
            paint.draw(IconicShape.disc, main, life, s.at(0), size, 62 * px, alpha: "80", blur: 9, tags: "\\t(0,120,\\1a&H50&)\\t(120,260,\\1a&H90&)", fade: 160)
            for i in 0..<s.count(5) {
                let card = card(style, s, i), long = max(60, (s.length + 120) / 4)
                paint.draw(card.drawing, i.isMultiple(of: 2) ? accent : light, s.time(i * long * 3 / 4, long + 60), s.at(0), size * card.scale, 66 * px * card.scale, alpha: "20", blur: 0.6, tags: "\\frz\(i * 23)", change: "\\frz\(i * 23 + 14)", zoom: 1.16, fade: 50)
            }
            for i in 0..<s.count(6) {
                let angle = Double(i) * .pi / 3 + 0.4
                paint.loose.draw(ElementalShape.sparks[(i + s.index) % 4], i.isMultiple(of: 2) ? light : accent, s.time(i * 40, 190), s.spot(cos(angle) * (s.half + 10 * px), sin(angle) * 28 * px), 22 * px, 8 * px, above: true, blur: 0.5, tags: "\\frz\(Int(angle * 180 / .pi))", change: "\\1a&H80&", zoom: 1.4)
            }
        default: break
        }
    }

    // MARK: Wind

    private func wind(_ style: KaraokeElementStyle, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, main = s.inks[0], accent = s.inks[1], light = s.inks[2], life = s.time(0, s.length + 260)
        switch style {
        case .cycloneRibbons:
            for i in 0..<s.count(6) {
                let card = card(style, s, i), level = across(i, of: 6), wide = (2 * s.half + 20 * px) * (1 + 0.24 * level), turn = i.isMultiple(of: 2) ? 1 : -1
                // Around the syllable, like a ribbon that someone swings.
                paint.draw(card.drawing, [main, accent, light][i % 3], s.time(i * 30, s.length + 260), s.at(0, 26 * level - 6), wide, 20 * px, to: s.at(Double(4 * turn), 26 * level + 6), above: i.isMultiple(of: 2), alpha: i % 3 == 2 ? "30" : "18", blur: 0.7,
                           tags: "\\frz\(8 * turn)", change: "\\fry\(300 * turn)\\frz\(-8 * turn)", fade: 150)
            }
            for i in 0..<s.count(6) {
                let side = i.isMultiple(of: 2) ? 1.0 : -1
                paint.loose.draw(IconicShape.glint, light, s.time(i * 50, 420), s.spot(side * s.half, -18 * px), 5 * px, 5 * px, to: s.spot(-side * (s.half + 10 * px), 34 * px), above: true, change: "\\frz360", zoom: 0.4)
            }
        case .leafGale:
            for i in 0..<s.count(8) {
                let card = card(style, s, i), high = 30 * across(i * 3 % 8, of: 8)
                paint.loose.draw(card.drawing, i % 3 == 1 ? accent : main, s.time(i * 45, Int(560 * card.speed)), s.spot(-s.half - 24 * px, (high - 10) * px), 14 * px * card.scale, 11 * px * card.scale, to: s.spot(s.half + 34 * px * card.spread, (high + 14) * px), above: !i.isMultiple(of: 3),
                           tags: "\(card.turn)\\t(0,200,\\frx160\\frz120)\\t(200,480,\\frx320\\frz290)", fade: 130)
            }
            for i in 0..<s.count(3) { paint.draw(ElementalShape.ribbons[(i + s.index) % 3], light, s.time(i * 60, 420), s.spot(-0.6 * s.half, Double(i * 18 - 18) * px), 1.5 * s.half, 9 * px, to: s.spot(0.8 * s.half, Double(i * 20 - 14) * px), alpha: "60", blur: 1, zoom: 1.4, fade: 160) }
        case .airBlade:
            for i in 0..<s.count(3) {
                let card = card(style, s, i), side = i.isMultiple(of: 2) ? 1.0 : -1, tall = 66 * px * card.scale, cut = s.time(i * 80, 260), angle = "\\frz\(Int(side * 24))" + (side < 0 ? "\\fry180" : "")
                let from = s.spot(-side * (s.half + 24 * px), 14 * px), to = s.spot(side * (s.half + 30 * px), -10 * px)
                paint.draw(card.drawing, main, cut, from, 36 * px, tall, to: to, above: true, alpha: "48", blur: 2.4, tags: angle, zoom: 1.25, fade: 110)
                paint.draw(card.drawing, light, cut, from, 24 * px, tall * 0.92, to: to, above: true, alpha: "10", blur: 0.4, tags: angle, zoom: 1.2, fade: 110)
                paint.draw(IconicShape.streak, accent, s.time(i * 80 + 60, 300), s.at(0, Double(i * 6 - 6)), 2.6 * s.half, 2 * px, above: true, tags: "\\frz\(Int(side * -14))", change: "\\1a&HFF&\\fscy0", fade: 140)
            }
            for i in 0..<s.count(3) { paint.loose.draw(IconicShape.glint, light, s.time(70 + i * 60, 220), s.at(Double(i * 16 - 16)), 6 * px, 6 * px, to: s.at(Double(i * 34 - 34), 22), above: true, zoom: 0.3) }
        case .dandelionDrift:
            for i in 0..<s.count(8) {
                let card = card(style, s, i), size = 17 * px * card.scale, along = s.half * across(i, of: 8)
                // Nobody is in a hurry here.
                paint.loose.draw(card.drawing, i % 3 == 2 ? accent : main, s.time(i * 70, Int(1_100 * card.speed)), s.spot(along, -8 * px), size, size * 1.25, to: s.spot(along + 40 * px * card.spread, (30 + Double(i % 3) * 12) * px), above: true, alpha: "08",
                           tags: "\\frz\(Self.pixels(-card.tilt))\\t(0,360,\\frz\(Self.pixels(card.tilt)))\\t(360,760,\\frz\(Self.pixels(-card.tilt - 12)))", fade: 260)
            }
            for i in 0..<s.count(3) { paint.draw(ElementalShape.ribbons[i], light, life, s.at(Double(i * 10 - 30), Double(i * 14 - 8)), 40 * px, 5 * px, to: s.at(Double(i * 10 + 20), Double(i * 14 + 2)), alpha: "88", blur: 1, fade: 200) }
        default: break
        }
    }

    // MARK: Ice

    private func ice(_ style: KaraokeElementStyle, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, main = s.inks[0], accent = s.inks[1], light = s.inks[2], life = s.time(0, s.length + 320)
        switch style {
        case .hexShardFreeze:
            for i in 0..<s.count(7) {
                let card = card(style, s, i), side = across(i, of: 7), tall = (44 - 18 * abs(side)) * px * card.scale, wide = 13 * px
                let foot = s.spot(side * (s.half + 5 * px), -20 * px + tall * 0.1), up = s.spot(side * (s.half + 9 * px), -20 * px + tall * 0.45)
                paint.draw(card.drawing, i.isMultiple(of: 2) ? main : accent, s.time(i % 3 * 25, s.length + 320), foot, wide, tall * 0.1, to: up, alpha: "28", tags: "\\frz\(Int(-26 * side))\\bord\(Self.pixels(0.7 * px))\\3c\(Self.code(light))\\3a&H30&\\t(0,150,\\fscy\(Self.pixels(tall)))", fade: 200, within: 0..<150)
            }
            paint.draw(ElementalShape.flakes[s.index % 3], accent, life, s.at(0), 40 * px, 40 * px, alpha: "60", blur: 0.5, change: "\\frz50", zoom: 1.6, fade: 220)
            for i in 0..<s.count(4) { paint.loose.draw(IconicShape.glint, light, s.time(120 + i * 70, 240), s.spot(s.half * across(i, of: 4), Double(i % 2 == 0 ? 22 : -14) * px), 9 * px, 9 * px, above: true, blur: 0.4, change: "\\frz45", zoom: 0.2) }
        case .blizzardDrift:
            for i in 0..<s.count(9) {
                let card = card(style, s, i), size = Double([15, 9, 12, 8, 14, 9, 11, 7, 13][i % 9]) * px * card.scale, along = across(i * 4 % 9, of: 9) * max(1.15 * s.half, 40 * px), high = Double(44 - i % 3 * 7) * px
                paint.loose.draw(card.drawing, i.isMultiple(of: 2) ? main : accent, s.time(i * 45, Int(620 * card.speed)), s.spot(along - 26 * px, high), size, size, to: s.spot(along + 24 * px * card.spread, high - 62 * px), above: !i.isMultiple(of: 3),
                           change: "\\frz\(180 + i * 25)", fade: 170)
            }
            for i in 0..<s.count(2) { paint.draw(IconicShape.streak, accent, s.time(i * 90, 360), s.spot(-s.half, Double(16 - i * 22) * px), 34 * px, 1.6 * px, to: s.spot(s.half, Double(2 - i * 22) * px), alpha: "50", blur: 0.6, tags: "\\frz-14") }
            paint.draw(IconicShape.disc, main, life, s.at(0, -21), 2.2 * s.half, 11 * px, alpha: "38", blur: 2.4, fade: 260)
        case .glassShatter:
            // The pane is there while the syllable is sung, and breaks right after it.
            let breaks = max(s.start + 40, min(s.end, s.lineEnd - 200)), wide = 2 * s.half + 16 * px, tall = 50 * px, pane = s.start..<breaks
            paint.draw(IconicShape.tile, main, pane, s.at(0), wide, tall, alpha: "90", tags: "\\bord\(Self.pixels(0.9 * px))\\3c\(Self.code(light))\\3a&H40&", fade: 0)
            for i in 0..<s.count(8) {
                let card = card(style, s, i), angle = Double(i) * .pi / 4 + 0.35, x = cos(angle), y = sin(angle)
                paint.loose.draw(card.drawing, i.isMultiple(of: 2) ? accent : main, breaks..<(breaks + 480), s.spot(x * wide * 0.3, y * tall * 0.3), wide * 0.3, tall * 0.42, to: s.spot(x * (wide * 0.5 + 34 * px), (y * 46 - 26) * px), above: true, alpha: "28", tags: "\(card.turn)\\bord\(Self.pixels(0.5 * px))\\3c\(Self.code(light))",
                           change: "\\fry\(160 + i * 20)\\frz\(i * 40)", zoom: 0.35, fade: 180)
            }
            paint.draw(ElementalShape.iceCracks, light, max(s.start, breaks - 130)..<breaks, s.at(0), wide, tall, above: true, tags: s.index.isMultiple(of: 2) ? "" : "\\fry180", fade: 0)
            paint.loose.draw(IconicShape.glint, light, breaks..<(breaks + 200), s.at(0), 34 * px, 34 * px, above: true, blur: 1.4, change: "\\1a&HFF&", zoom: 1.8)
        case .auroraVeil:
            for i in 0..<s.count(4) {
                let card = card(style, s, i), wide = (2.4 * s.half + 40 * px) * (1 - 0.12 * Double(i)), tall = (92 - Double(i) * 14) * px, lean = i.isMultiple(of: 2) ? 0.16 : -0.16
                paint.draw(card.drawing, [main, accent, main, light][i], s.time(i * 60, s.length + 620), s.at(Double(i * 14 - 20), 24), wide, tall, to: s.at(Double(20 - i * 14), 28), alpha: i == 3 ? "B0" : "88", blur: 7,
                           tags: "\(card.isMirrored ? "\\fry180" : "")\\fax\(lean)\\t(0,340,\\fax\(-lean))\\t(340,760,\\fax\(lean))", fade: 300)
            }
            for i in 0..<s.count(5) { paint.loose.draw(IconicShape.glint, light, s.time(i * 90, 380), s.spot(s.half * 1.3 * across(i, of: 5), Double(34 + i % 2 * 16) * px), 6 * px, 6 * px, blur: 0.4, tags: "\\t(0,160,\\frz45)", zoom: 0.3, fade: 160) }
        default: break
        }
    }

    // MARK: Earth

    private func earth(_ style: KaraokeElementStyle, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, main = s.inks[0], accent = s.inks[1], third = s.inks[2]
        switch style {
        case .magmaSeam:
            let card = card(style, s), wide = 2 * s.half + 34 * px, life = s.time(0, s.length + 420), spot = s.at(0, -20), mirror = card.isMirrored ? "\\fry180" : ""
            for (ink, part, soft, alpha) in [(main, 1.7, 6.0, "50"), (third, 1.35, 0, "00"), (main, 1.0, 1.0, "00"), (accent, 0.5, 0.6, "00")] {
                paint.draw(card.drawing, ink, life, spot, wide * 0.1, 22 * px * part, alpha: alpha, blur: soft, tags: "\(mirror)\\t(0,170,\\fscx\(Self.pixels(wide)))", fade: 260)
            }
            for i in 0..<s.count(5) {
                let side = across(i, of: 5)
                paint.loose.draw(ElementalShape.drops[(i + s.index) % 3], i.isMultiple(of: 2) ? main : accent, s.time(90 + i * 60, 400), s.spot(side * s.half * 0.8, -18 * px), 8 * px, 10 * px, to: s.spot(side * (s.half + 8 * px), (22 + Double(i % 2) * 16) * px), above: true, blur: 0.5, tags: "\\frz\(Int(-24 * side))", zoom: 0.3)
            }
            for i in 0..<s.count(2) { paint.loose.draw(IconicShape.disc, third, s.time(160 + i * 120, 620), s.at(Double(i * 26 - 13), -8), 16 * px, 13 * px, to: s.at(Double(i * 34 - 17), 38), alpha: "98", blur: 4, zoom: 2, fade: 240) }
        case .stoneDebris:
            for i in 0..<s.count(5) {
                let card = card(style, s, i), side = across(i, of: 5), size = Double([16, 11, 13, 10, 18][i]) * px * card.scale, life = s.time(i * 40, s.length + 480), from = s.spot(side * (s.half + 10 * px), -24 * px), to = s.spot(side * (s.half + 18 * px), (6 + Double(i % 2) * 22) * px), turn = "\\frz\(Int(card.tilt * 5 + 60))"
                paint.loose.draw(card.drawing, main, life, from, size, size * 0.9, to: to, above: !i.isMultiple(of: 2), tags: "\(card.isMirrored ? "\\fry180" : "")\\bord\(Self.pixels(0.8 * px))\\3c&H2A2E33&", change: turn, fade: 220)
                paint.loose.draw(ElementalShape.facets, accent, life, from, size * 0.62, size * 0.5, to: to, above: !i.isMultiple(of: 2), change: turn, fade: 220)
            }
            paint.draw(IconicShape.ring, third, s.time(0, 380), s.at(0, -22), 1.4 * s.half, 9 * px, alpha: "50", blur: 1.6, change: "\\1a&HFF&", zoom: 2.2, fade: 160)
            paint.draw(IconicShape.disc, main, s.time(0, s.length + 300), s.at(0, -23), 2.4 * s.half, 9 * px, alpha: "90", blur: 4, fade: 220)
        case .sandstormSweep:
            for i in 0..<s.count(5) {
                let card = card(style, s, i), wide = 1.8 * s.half + 30 * px, high = 18 * across(i, of: 5)
                paint.loose.draw(card.drawing, [main, accent, third][i % 3], s.time(i * 60, Int(520 * card.speed)), s.spot(-s.half - 20 * px, (high - 4) * px), wide, 36 * px, to: s.spot(s.half + 26 * px * card.spread, (high + 8) * px), above: !i.isMultiple(of: 2), tags: card.isMirrored ? "\\frx180" : "", zoom: 1.35, fade: 190)
            }
            for i in 0..<s.count(3) {
                paint.draw(ElementalShape.sandRibbon, i == 1 ? accent : main, s.time(i * 80, 520), s.spot(-0.8 * s.half, Double(i * 16 - 18) * px), 2 * s.half, 15 * px, to: s.spot(0.9 * s.half, Double(i * 18 - 12) * px), alpha: "68", blur: 1.6, zoom: 1.5, fade: 200)
            }
            paint.draw(IconicShape.disc, main, s.time(0, s.length + 320), s.at(-12), 3 * s.half, 46 * px, to: s.at(14), alpha: "B4", blur: 9, fade: 240)
        case .geodePop:
            let card = card(style, s), life = s.time(40, s.length + 420), size = 52 * px * card.scale
            for (ink, part, soft) in [(main, 1.14, 2.4), (accent, 1.0, 0)] {
                paint.draw(card.drawing, ink, life, s.at(0, -6), size * 0.2, size * 0.2, to: s.at(0, 8), alpha: soft > 0 ? "50" : "10", blur: soft,
                           tags: "\(card.isMirrored ? "\\fry180" : "")\\t(0,110,\\fscx\(Self.pixels(1.5 * size * part))\\fscy\(Self.pixels(1.15 * size * part)))\\t(110,190,\\fscx\(Self.pixels(1.34 * size * part))\\fscy\(Self.pixels(size * part)))", fade: 240)
            }
            for side in [-1.0, 1] {
                // The two halves of the stone.
                paint.draw(ElementalShape.shell, third, s.time(0, s.length + 380), s.at(5 * side, -4), 22 * px, 44 * px, to: s.spot(side * (s.half + 22 * px), -14 * px), tags: "\(side < 0 ? "\\fry180" : "")\\bord\(Self.pixels(1.2 * px))\\3c\(Self.code(accent))", change: "\\frz\(Int(-38 * side))", fade: 220)
            }
            for i in 0..<s.count(7) {
                let angle = 0.3 + Double(i) * 0.42
                paint.loose.draw(i.isMultiple(of: 2) ? IconicShape.glint : ElementalShape.hexShards[i % 4], i.isMultiple(of: 2) ? "#FFFFFF" : accent, s.time(60 + i * 20, 420), s.at(10 * cos(angle), 4), 8 * px, 10 * px, to: s.at(54 * cos(angle), 4 + 44 * sin(angle)), above: true, change: "\\frz\(i * 50)", zoom: 0.3)
            }
        default: break
        }
    }

    // MARK: Blossom

    private func nature(_ style: KaraokeElementStyle, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, main = s.inks[0], accent = s.inks[1], light = s.inks[2]
        switch style {
        case .sakuraTempest:
            for i in 0..<s.count(10) {
                let card = card(style, s, i), angle = Double(i) * 0.628 + 0.2, radius = 24.0 + Double(i % 3) * 8
                // Around the syllable and off to the side, as if the wind had turned.
                paint.loose.draw(card.drawing, [main, accent, light][i % 3], s.time(i * 40, Int(680 * card.speed)), s.spot(cos(angle) * (s.half + 6 * px), sin(angle) * radius * px), 12 * px * card.scale, 14 * px * card.scale,
                           to: s.spot(cos(angle + 1.7) * (s.half + 34 * px * card.spread) + 22 * px, sin(angle + 1.7) * (radius + 18) * px), above: !i.isMultiple(of: 3), tags: "\(card.turn)\\t(0,240,\\frx150\\frz110)\\t(240,560,\\frx300\\frz250)", fade: 190)
            }
            for i in 0..<2 { paint.draw(ElementalShape.blossom, i == 0 ? main : light, s.time(0, s.length + 300), s.at(0), (i == 0 ? 62 : 44) * px, (i == 0 ? 62 : 44) * px, alpha: "78", blur: i == 0 ? 1.4 : 0.4, tags: "\\frz\(i * 36)", change: "\\frz\(i * 36 + 70)", zoom: 1.2, fade: 220) }
        case .thornyVine:
            let life = s.time(0, s.length + 460), wide = 2 * s.half + 30 * px
            for i in 0..<2 {
                let card = card(style, s, i), away = Double(i == 0 ? -21 : 24) * px, from = s.spot((i == 0 ? -0.5 : 0.5) * wide, away)
                // It grows from one end to the other.
                paint.draw(card.drawing, i == 0 ? main : accent, life, from, 4 * px, 16 * px, to: s.spot(0, away), tags: "\(i == 0 ? "" : "\\fry180")\\bord\(Self.pixels(0.7 * px))\\3c&H1F3314&\\t(0,260,\\fscx\(Self.pixels(wide)))", fade: 240, within: 0..<260)
            }
            for i in 0..<s.count(6) {
                let side = across(i, of: 6), isTop = !i.isMultiple(of: 2)
                paint.draw(ElementalShape.leaves[(i + s.index) % 4], i % 3 == 1 ? main : accent, s.time(90 + i * 35, s.length + 330), s.spot(side * s.half, (isTop ? 25 : -20) * px), 3 * px, 2.4 * px,
                           tags: "\\frz\(Int(side * -50) + (isTop ? 0 : 150))\\t(0,140,\\fscx\(Self.pixels(15 * px))\\fscy\(Self.pixels(12 * px)))", fade: 200)
            }
            for i in 0..<2 { paint.draw(ElementalShape.blossom, i == 0 ? light : "#FFB7C6", s.time(180, s.length + 220), s.spot(s.half + 9 * px, 24 * px), 2 * px, 2 * px, above: true, tags: "\\t(0,150,\\fscx\(Self.pixels((i == 0 ? 19 : 9) * px))\\fscy\(Self.pixels((i == 0 ? 19 : 9) * px))\\frz40)", fade: 180) }
        case .fireflyMeadow:
            for i in 0..<s.count(5) {
                let card = card(style, s, i), side = across(i, of: 5), high = Double([8, 30, -10, 24, 14][i]), life = s.time(i * 60, Int(900 * card.speed)), from = s.spot(side * (s.half + 4 * px), (high - 10) * px), to = s.spot(side * (s.half + 16 * px) + card.tilt * px * 0.6, (high + 14) * px)
                let blink = "\\t(0,200,\\1a&HA8&)\\t(200,380,\\1a&H10&)\\t(380,620,\\1a&HB8&)\\t(620,760,\\1a&H20&)"
                paint.loose.draw(IconicShape.disc, main, life, from, 17 * px, 17 * px, to: to, above: true, alpha: "30", blur: 6, tags: blink, fade: 220)
                paint.loose.draw(card.drawing, light, life, from, 6 * px, 6 * px, to: to, above: true, blur: 0.6, tags: blink, fade: 220)
            }
            for side in [-1.0, 1] { paint.draw(ElementalShape.grass, accent, s.time(0, s.length + 400), s.spot(side * s.half * 0.7, -16 * px), 30 * px, 26 * px, alpha: "18", tags: side < 0 ? "\\fry180\\t(0,400,\\fax0.12)" : "\\t(0,400,\\fax0.12)", fade: 240) }
        case .mapleDrift:
            for i in 0..<s.count(9) {
                let card = card(style, s, i), side = across(i * 4 % 9, of: 9), size = 17 * px * card.scale
                paint.loose.draw(card.drawing, [main, accent, light][i % 4 == 3 ? 2 : i % 2], s.time(i * 55, Int(860 * card.speed)), s.spot(side * (s.half + 8 * px), (30 + Double(i % 3) * 8) * px), size, size, to: s.spot(side * (s.half + 8 * px) + card.tilt * px * 1.4, -34 * px * card.spread), above: !i.isMultiple(of: 3),
                           tags: "\(card.turn)\\t(0,280,\\fry60\\frz\(Self.pixels(card.tilt + 40)))\\t(280,700,\\fry-50\\frz\(Self.pixels(card.tilt - 60)))", fade: 230)
            }
            for i in 0..<2 { paint.draw(ElementalShape.ribbons[(i + s.index) % 3], light, s.time(i * 120, 560), s.spot(-0.7 * s.half, Double(18 - i * 26) * px), 1.6 * s.half, 8 * px, to: s.spot(0.7 * s.half, Double(6 - i * 26) * px), alpha: "88", blur: 1.2, fade: 200) }
        default: break
        }
    }

    // MARK: Light and void

    private func lightAndVoid(_ style: KaraokeElementStyle, _ s: KaraokeBeatStage, _ paint: inout KaraokeShapePass) {
        let px = s.px, main = s.inks[0], accent = s.inks[1], third = s.inks[2], life = s.time(0, s.length + 320)
        switch style {
        case .haloBeam:
            let card = card(style, s), tall = 124 * px, wide = 2 * s.half + 24 * px
            paint.draw(card.drawing, main, life, s.spot(0, tall / 2 - 26 * px), wide * 0.7, tall, alpha: "90", blur: 6, tags: "\(card.isMirrored ? "\\fry180" : "")\\t(0,180,\\1a&H60&\\fscx\(Self.pixels(wide)))", fade: 220)
            paint.draw(card.drawing, third, life, s.spot(0, tall / 2 - 26 * px), wide * 0.3, tall, alpha: "A0", blur: 4, tags: card.isMirrored ? "\\fry180" : "", fade: 220)
            for i in 0..<2 { paint.draw(IconicShape.ring, i == 0 ? main : third, life, s.at(0, 44), (i == 0 ? 46 : 42) * px, (i == 0 ? 15 : 13) * px, to: s.at(0, 34), above: true, blur: i == 0 ? 3 : 0.5, fade: 180) }
            for i in 0..<s.count(5) {
                let feather = s.engine.draw(key: "element.halo.feathers", drawings: IconicShape.feathers, syllable: s.index, particle: i), side = across(i, of: 5)
                paint.loose.draw(feather.drawing, i.isMultiple(of: 2) ? accent : third, s.time(60 + i * 60, 900), s.spot(side * s.half, 34 * px), 12 * px * feather.scale, 23 * px * feather.scale, to: s.spot(side * (s.half + 20 * px), -30 * px), above: true,
                           tags: "\\fry-40\\frz-20\\t(0,360,\\frz26)\\t(360,760,\\frz-18)", change: "\\fry120", fade: 260)
            }
            for i in 0..<s.count(3) { paint.loose.draw(IconicShape.glint, third, s.time(i * 90, 320), s.at(Double(i * 24 - 24), 40), 8 * px, 8 * px, above: true, blur: 0.5, change: "\\frz45", zoom: 0.2) }
        case .eclipseCorona:
            let size = max(2.1 * s.half, 74 * px)
            for i in 0..<s.count(3) {
                let card = card(style, s, i), part = [1.5, 1.24, 1.06][i]
                paint.draw(card.drawing, i == 2 ? third : main, life, s.at(0), size * part * 0.86, size * part * 0.86, alpha: i == 0 ? "60" : "20", blur: [5, 2, 0.8][i], tags: "\\frz\(i * 17)", change: "\\frz\(i.isMultiple(of: 2) ? 46 : -46 + i * 17)", zoom: 1.12, fade: 220)
            }
            paint.draw(IconicShape.disc, accent, life, s.at(0), size * 0.76, size * 0.76, tags: "\\bord\(Self.pixels(1.2 * px))\\3c\(Self.code(third))", zoom: 1.08, fade: 220)
            // The diamond at the edge, a moment before the light comes back.
            for i in 0..<2 { paint.loose.draw(IconicShape.glint, third, s.time(max(0, s.length - 160), 360), s.spot(0.27 * size, 0.27 * size), (i == 0 ? 34 : 16) * px, (i == 0 ? 34 : 16) * px, above: true, blur: i == 0 ? 2 : 0.4,
                                        tags: "\\t(0,140,\\fscx\(Self.pixels((i == 0 ? 58 : 26) * px))\\fscy\(Self.pixels((i == 0 ? 58 : 26) * px)))", change: "\\frz30", fade: 160) }
            for i in 0..<s.count(5) {
                let angle = Double(i) * 1.256 + 0.5
                paint.draw(ElementalShape.flameCore, main, s.time(i * 50, 460), s.spot(cos(angle) * size * 0.38, sin(angle) * size * 0.38), 9 * px, 20 * px, to: s.spot(cos(angle) * size * 0.58, sin(angle) * size * 0.58), alpha: "30", blur: 1.2, tags: "\\frz\(Int(angle * 180 / .pi) - 90)", zoom: 0.4)
            }
        case .darkVortex:
            let size = max(2.6 * s.half, 88 * px)
            paint.draw(IconicShape.disc, third, life, s.at(0), size * 0.94, size * 0.62, alpha: "50", blur: 7, tags: "\\t(0,200,\\1a&H28&)", fade: 240)
            for i in 0..<s.count(3) {
                let card = card(style, s, i)
                paint.draw(card.drawing, [main, accent, main][i], s.time(i * 60, s.length + 300), s.at(0), size * [1.3, 1.0, 0.8][i], size * [0.9, 0.7, 0.56][i], alpha: ["30", "18", "00"][i], blur: [2.4, 0.8, 1.4][i], change: "\\frz\(-240 - i * 60)", zoom: 0.55, fade: 200)
            }
            paint.draw(IconicShape.ring, accent, life, s.at(0), size * 1.2, size * 0.3, blur: 1.6, tags: "\\frz12", change: "\\frz-10", zoom: 0.8, fade: 200)
            for i in 0..<s.count(7) {
                let angle = Double(i) * 0.897, far = size * 0.8
                paint.loose.draw(i.isMultiple(of: 2) ? IconicShape.disc : ElementalShape.cinders[i % 4], i % 3 == 0 ? third : accent, s.time(i * 45, 420), s.spot(cos(angle) * far, sin(angle) * far * 0.7), 6 * px, 6 * px,
                           to: s.spot(cos(angle + 0.9) * 8 * px, sin(angle + 0.9) * 6 * px), above: true, blur: 0.4, change: "\\frz-200", zoom: 0.1, fade: 60)
            }
        case .realityRift:
            let card = card(style, s), tall = 112 * px * card.scale, wide = max(1.1 * s.half, 34 * px), mirror = card.isMirrored ? "\\fry180" : ""
            func opens(_ size: Double) -> String { "\(mirror)\\t(0,120,\\fscx\(Self.pixels(size * 1.2)))\\t(120,220,\\fscx\(Self.pixels(size)))" }
            for (ink, shift, soft) in [(main, -4.0, 1.6), (accent, 4.0, 1.6), (third, 0, 0.0)] {
                paint.draw(card.drawing, ink, life, s.at(shift), 2 * px, tall, to: s.at(-shift * 0.6), alpha: shift == 0 ? "00" : "20", blur: soft, tags: opens(wide * (shift == 0 ? 0.86 : 1.06)), fade: 160)
            }
            for i in 0..<s.count(5) {
                let away = s.some("rift.away", i, -34, 34), along = s.some("rift.along", i, -1, 1) * s.half, jump = i.isMultiple(of: 2) ? 14.0 : -14
                let wide = s.some("rift.wide", i, 16, 38) * px, tall = s.some("rift.tall", i, 2, 4.5) * px
                paint.draw(IconicShape.tile, i.isMultiple(of: 2) ? main : accent, s.time(i * 55, 130), s.spot(along, away * px), wide, tall, to: s.spot(along + jump * px, away * px), above: true, alpha: "28", fade: 20)
            }
            for i in 0..<s.count(4) {
                let angle = Double(i) * .pi / 2 + 0.6
                paint.loose.draw(ElementalShape.glassShards[(i + s.index) % 5], i.isMultiple(of: 2) ? accent : main, s.time(80 + i * 30, 520), s.at(8 * cos(angle), 16 * sin(angle)), 11 * px, 15 * px,
                           to: s.spot(cos(angle) * (s.half + 26 * px), sin(angle) * 48 * px), above: true, alpha: "20", change: "\\fry200\\frz\(90 + i * 40)", zoom: 0.4)
            }
        default: break
        }
    }

    /// A color of a tag. White when it is none.
    static func code(_ hex: String) -> String { ASSExporter.assColorCode(fromHex: hex) ?? "&HFFFFFF&" }
}
