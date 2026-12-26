import CoreGraphics
import Foundation

// MARK: - 20e The scenes to choose from

/// A new scene goes last, because its name is kept in files.
public enum KaraokeLineSceneKind: String, CaseIterable, Codable, Sendable {
    // Stage backdrops
    case amberBarrierGrid, prismBeaconArray, cyberGridHorizon, clockworkBrassGears, horizonMonolithGrid, chainedStageFrame
    // Scenes that follow the syllables
    case cockpitIndicatorLamps, starlitNightSky, citySkylineDusk, festivalLanternCanopy, stageSpotlightRig, oceanSwellHorizon

    public enum Family: String, CaseIterable, Sendable {
        case backdrops = "Stage Backdrops", places = "Living Scenes"
        public var title: String { rawValue }
        public var kinds: [KaraokeLineSceneKind] { KaraokeLineSceneKind.allCases.filter { $0.family == self } }
    }

    public var family: Family {
        switch self {
        case .amberBarrierGrid, .prismBeaconArray, .cyberGridHorizon, .clockworkBrassGears, .horizonMonolithGrid, .chainedStageFrame: .backdrops
        case .cockpitIndicatorLamps, .starlitNightSky, .citySkylineDusk, .festivalLanternCanopy, .stageSpotlightRig, .oceanSwellHorizon: .places
        }
    }

    public var title: String {
        switch self {
        case .amberBarrierGrid: "Amber Barrier Grid"
        case .prismBeaconArray: "Prism Beacon Array"
        case .cyberGridHorizon: "Cyber Grid Horizon"
        case .clockworkBrassGears: "Clockwork Brass Gears"
        case .horizonMonolithGrid: "Horizon Monolith Grid"
        case .chainedStageFrame: "Chained Stage Frame"
        case .cockpitIndicatorLamps: "Cockpit Indicator Lamps"
        case .starlitNightSky: "Starlit Night Sky"
        case .citySkylineDusk: "City Skyline Dusk"
        case .festivalLanternCanopy: "Festival Lantern Canopy"
        case .stageSpotlightRig: "Stage Spotlight Rig"
        case .oceanSwellHorizon: "Ocean Swell Horizon"
        }
    }

    public var help: String {
        switch self {
        case .amberBarrierGrid: "A wall of amber cells behind the line. Each syllable lights the cell behind it."
        case .prismBeaconArray: "Crystal beacons in a row. Each syllable lights the nearest one and its beam."
        case .cyberGridHorizon: "A neon floor that runs toward you below a striped sun. Each syllable sends a line of light over it."
        case .clockworkBrassGears: "Brass gears that turn by one tooth on each syllable."
        case .horizonMonolithGrid: "Dark stone slabs on the horizon. Each syllable lights a mark that stays lit."
        case .chainedStageFrame: "Steel chains above and below the line. They shake on each syllable."
        case .cockpitIndicatorLamps: "A row of lamps along the line. Each syllable switches on the next one."
        case .starlitNightSky: "Drifting, twinkling stars with two constellations. Each syllable lights a star beside it."
        case .citySkylineDusk: "Houses in the evening. Windows light up across the line as it is sung."
        case .festivalLanternCanopy: "Paper lanterns that sway on a rope above the line. Each syllable lights the nearest one."
        case .stageSpotlightRig: "Concert beams that sweep behind the line and are brightest on held syllables."
        case .oceanSwellHorizon: "Waves that roll behind the line. Each syllable throws up drops, and a held one lifts the sea."
        }
    }

    /// Whether it has accents for the edge of the picture.
    public var hasForeground: Bool { family == .places }

    /// What people may type to find it. Never shown.
    var tags: [String] {
        switch self {
        case .amberBarrierGrid: ["barrier shield hexagon honeycomb defense energy field wall orange", "force field"]
        case .prismBeaconArray: ["crystal obelisk rainbow light tower laser pillars", "pylon"]
        case .cyberGridHorizon: ["neon retro synthwave floor sunset perspective", "vaporwave outrun digital"]
        case .clockworkBrassGears: ["steampunk cogs clock mechanical machine tick", "gear wheel"]
        case .horizonMonolithGrid: ["stone slabs ancient ruins eclipse monument", "obelisk"]
        case .chainedStageFrame: ["chains lock metal prison border heavy", "shackle"]
        case .cockpitIndicatorLamps: ["mecha control panel dashboard lights warning hud", "indicator bulb console"]
        case .starlitNightSky: ["stars constellation galaxy space night shooting star", "cosmos meteor"]
        case .citySkylineDusk: ["buildings windows evening urban town sunset", "skyscraper night lights"]
        case .festivalLanternCanopy: ["matsuri paper lanterns summer Japanese warm rope", "chochin lampion"]
        case .stageSpotlightRig: ["concert beams live idol show truss", "stage light"]
        case .oceanSwellHorizon: ["sea waves water beach spray blue tide", "surf"]
        }
    }

    var searchTheme: KaraokeSearchTheme {
        switch self {
        case .amberBarrierGrid, .prismBeaconArray, .cockpitIndicatorLamps: .mecha
        case .cyberGridHorizon: .gaming
        case .clockworkBrassGears: .magic
        case .horizonMonolithGrid, .chainedStageFrame: .iconic
        case .starlitNightSky, .oceanSwellHorizon: .nature
        case .citySkylineDusk, .stageSpotlightRig: .music
        case .festivalLanternCanopy: .festival
        }
    }

    func draw(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        switch self {
        case .amberBarrierGrid: Self.barrier(stage, &pass)
        case .prismBeaconArray: Self.beacons(stage, &pass)
        case .cyberGridHorizon: Self.neonFloor(stage, &pass)
        case .clockworkBrassGears: Self.gears(stage, &pass)
        case .horizonMonolithGrid: Self.monoliths(stage, &pass)
        case .chainedStageFrame: Self.chains(stage, &pass)
        case .cockpitIndicatorLamps: Self.lamps(stage, &pass)
        case .starlitNightSky: Self.stars(stage, &pass)
        case .citySkylineDusk: Self.skyline(stage, &pass)
        case .festivalLanternCanopy: Self.lanterns(stage, &pass)
        case .stageSpotlightRig: Self.spotlights(stage, &pass)
        case .oceanSwellHorizon: Self.waves(stage, &pass)
        }
    }
}

// MARK: - Drawings

/// Original CC0 drawings. Those with a size are in pixels of the script, so their lines are as thick at every length.
extension KaraokeSceneArt {
    static let block = Self(path: IconicShape.tile)
    static let disc = Self(path: "m 50 0 b 78 0 100 22 100 50 b 100 78 78 100 50 100 b 22 100 0 78 0 50 b 0 22 22 0 50 0")
    static let ring = Self(path: "m 50 0 b 78 0 100 22 100 50 b 100 78 78 100 50 100 b 22 100 0 78 0 50 b 0 22 22 0 50 0 m 50 9 b 27 9 9 27 9 50 b 9 73 27 91 50 91 b 73 91 91 73 91 50 b 91 27 73 9 50 9")
    static let halo = Self(path: IconicShape.ring)
    static let glint = Self(path: IconicShape.glint)
    static let cell = Self(path: IconicShape.polygon(6))
    static let cellEdge = Self(path: IconicShape.polygon(6, hollow: true))
    static let crystal = Self(path: "m 50 0 l 100 24 78 100 22 100 0 24")
    static let facet = Self(path: "m 60 0 l 100 24 66 100 0 100")
    static let gear = Self(path: IconicShape.gear)
    static let slab = Self(path: "m 8 0 l 92 0 100 100 0 100")
    static let beam = Self(path: "m 47 0 l 53 0 100 91 b 100 103 0 103 0 91")
    static let head = Self(path: "m 26 0 l 74 0 74 30 100 100 0 100 26 30")
    static let link = Self(path: "m 20 0 l 80 0 b 107 0 107 100 80 100 l 20 100 b -7 100 -7 0 20 0 m 24 24 b 10 24 10 76 24 76 l 76 76 b 90 76 90 24 76 24")
    static let bar = Self(path: "m 12 0 l 88 0 b 104 0 104 100 88 100 l 12 100 b -4 100 -4 0 12 0")
    static let lock = Self(path: "m 50 0 l 100 30 100 78 50 100 0 78 0 30")
    static let keyhole = Self(path: "m 50 0 b 4 0 4 38 34 50 l 20 100 80 100 66 50 b 96 38 96 0 50 0")
    static let lantern = Self(path: "m 30 0 l 70 0 70 8 b 108 22 108 78 70 92 l 70 100 30 100 30 92 b -8 78 -8 22 30 8")
    static let ribs = Self(path: "m 26 0 l 74 0 74 6 26 6 m 6 26 l 94 26 94 28 6 28 m 0 46 l 100 46 100 48 0 48 m 6 66 l 94 66 94 68 6 68 m 26 86 l 74 86 74 92 26 92 m 47 92 l 53 92 53 100 47 100")
    static let drop = Self(path: "m 50 0 b 62 34 100 48 100 70 b 100 90 78 100 50 100 b 22 100 0 90 0 70 b 0 48 38 34 50 0")
    static let tail = Self(path: "m 0 50 l 88 0 100 50 88 100")
    static let bracket = Self(path: "m 0 0 l 100 0 100 6 6 6 6 100 0 100")
    static let sun = Self(path: "m 0 100 b 0 34 26 0 50 0 b 74 0 100 34 100 100 l 97 86 3 86 5 74 95 74 91 64 9 64 13 52 87 52 81 44 19 44 25 32 75 32 69 26 31 26 34 20 66 20 63 16 37 16 0 100")

    /// Lit windows, some of them dark.
    static func windows(_ pattern: Int) -> Self {
        let dark = pattern % 6
        let path = (0..<6).filter { $0 != dark }.map { number -> String in
            let x = number % 2 * 60, y = number / 2 * 36
            return "m \(x) \(y) l \(x + 40) \(y) \(x + 40) \(y + 28) \(x) \(y + 28)"
        }
        return Self(path: path.joined(separator: " "))
    }

    private static func path(_ points: [(Double, Double)]) -> String {
        let all = points.map { "\(Int($0.0.rounded())) \(Int($0.1.rounded()))" }
        return "m \(all[0]) l \(all.dropFirst().joined(separator: " "))"
    }

    /// A wide panel with a point at each end.
    static func panel(_ width: Double, _ height: Double, edge: Double? = nil) -> Self {
        let tip = height * 0.36
        func outline(_ inset: Double) -> [(Double, Double)] {
            let lean = inset * 1.3
            return [(tip + lean / 2, inset), (width - tip - lean / 2, inset), (width - lean, height / 2), (width - tip - lean / 2, height - inset), (tip + lean / 2, height - inset), (lean, height / 2)]
        }
        return Self(path: path(outline(0)) + (edge.map { " " + path(outline($0).reversed()) } ?? ""), width: width, height: height)
    }

    /// Lines from the horizon to the floor, wider toward the viewer.
    static func fan(_ width: Double, _ height: Double, lines: Int, thickness: Double) -> Self {
        let each = (0..<lines).map { number -> String in
            let share = lines > 1 ? Double(number) / Double(lines - 1) : 0.5, far = width * (0.36 + 0.28 * share), near = width * share, x = min(max(near, thickness), width - thickness)
            return path([(far - thickness / 5, 0), (far + thickness / 5, 0), (x + thickness, height), (x - thickness, height)])
        }
        return Self(path: each.joined(separator: " "), width: width, height: height)
    }

    /// Two bars with struts between them.
    static func truss(_ width: Double, _ height: Double, thickness: Double) -> Self {
        let bays = max(2, Int(width / (height * 1.6))), bay = width / Double(bays)
        var parts = [path([(0, 0), (width, 0), (width, thickness), (0, thickness)]), path([(0, height - thickness), (width, height - thickness), (width, height), (0, height)])]
        for number in 0..<bays {
            let x = Double(number) * bay, isUp = number.isMultiple(of: 2), (from, to) = isUp ? (0, height) : (height, 0.0)
            parts.append(path([(x, from), (x + thickness, from), (x + bay, to), (x + bay - thickness, to)]))
        }
        return Self(path: parts.joined(separator: " "), width: width, height: height)
    }

    /// A rope that hangs between posts.
    static func rope(_ width: Double, _ sag: Double, thickness: Double, spans: Int) -> Self {
        let bay = width / Double(spans)
        func point(_ x: Double, _ y: Double) -> String { "\(Int(x.rounded())) \(Int(y.rounded()))" }
        var path = "m " + point(0, 0)
        for number in 0..<spans {
            let x = Double(number) * bay
            path += " b \(point(x + bay * 0.25, sag * 1.3)) \(point(x + bay * 0.75, sag * 1.3)) \(point(x + bay, 0))"
        }
        path += " l " + point(width, thickness)
        for number in (0..<spans).reversed() {
            let x = Double(number) * bay
            path += " b \(point(x + bay * 0.75, sag * 1.3 + thickness)) \(point(x + bay * 0.25, sag * 1.3 + thickness)) \(point(x, thickness))"
        }
        return Self(path: path, width: width, height: sag + thickness)
    }

    /// Crests of a wave: the water below them, or only their foam.
    static func swell(_ width: Double, _ height: Double, crests: Int, rise: Double, foam: Double? = nil) -> Self {
        let each = width / Double(crests)
        func point(_ x: Double, _ y: Double) -> String { "\(Int(x.rounded())) \(Int(y.rounded()))" }
        var path = "m " + point(0, rise)
        for number in 0..<crests {
            let x = Double(number) * each
            path += " b \(point(x + each * 0.3, rise)) \(point(x + each * 0.42, 0)) \(point(x + each * 0.6, 0)) b \(point(x + each * 0.74, 0)) \(point(x + each * 0.72, rise)) \(point(x + each, rise))"
        }
        guard let foam else { return Self(path: path + " l \(point(width, height)) \(point(0, height))", width: width, height: height) }
        // It has a point at the floor, so it is as large as its water and rises with it.
        path += " l " + point(width, rise + foam)
        for number in (0..<crests).reversed() {
            let x = Double(number) * each
            path += " b \(point(x + each * 0.74, rise + foam)) \(point(x + each * 0.76, foam * 2)) \(point(x + each * 0.6, foam * 2)) b \(point(x + each * 0.44, foam * 2)) \(point(x + each * 0.3, rise + foam)) \(point(x, rise + foam))"
        }
        return Self(path: path + " m \(point(0, height - 1)) l \(point(1, height)) \(point(0, height))", width: width, height: height)
    }

    /// Thin lines between the points, which are from 0 to 1.
    static func figure(_ points: [CGPoint], _ size: CGSize, thickness: Double) -> Self {
        let path = zip(points, points.dropFirst()).map { a, b -> String in
            let (ax, ay, bx, by) = (a.x * size.width, a.y * size.height, b.x * size.width, b.y * size.height), length = max(1, hypot(bx - ax, by - ay))
            let (nx, ny) = (-(by - ay) / length * thickness / 2, (bx - ax) / length * thickness / 2)
            return Self.path([(ax + nx, ay + ny), (bx + nx, by + ny), (bx - nx, by - ny), (ax - nx, ay - ny)])
        }
        return Self(path: path.joined(separator: " "), width: size.width, height: size.height)
    }
}

// MARK: - Helpers

private extension KaraokeSceneStage {
    typealias Key = KaraokeScenePass.Key
    /// Width and height.
    func box(_ width: Double, _ height: Double) -> CGSize { CGSize(width: width, height: height) }

    /// Bright for a beat, and back again.
    func flash(_ beat: Beat, from usual: Double, to peak: Double) -> [Key] {
        let rise = min(90, max(20, beat.time.count / 3)), end = beat.time.upperBound
        return [Key(beat.time.lowerBound..<beat.time.lowerBound + rise, opacity: peak), Key(max(end - 40, beat.time.lowerBound + rise)..<end + 160, opacity: usual)]
    }

    /// Back and forth for as long as the line is there.
    func sway(_ angle: Double, every ms: Int, isOdd: Bool) -> (start: Double, keys: [Key]) {
        let turns = min(12, max(1, durationMs / ms)), length = durationMs / turns, side = isOdd ? -angle : angle
        return (-side, (0..<turns).map { Key($0 * length..<($0 + 1) * length, angle: $0.isMultiple(of: 2) ? side : -side) })
    }

    /// The one of `count` props between `left` and `right` that is nearest to a syllable.
    func nearest(_ beat: Beat, of count: Int, _ left: Double, _ right: Double) -> Int {
        guard count > 1, right > left else { return 0 }
        return min(count - 1, max(0, Int(((beat.center.x - left) / (right - left) * Double(count - 1)).rounded())))
    }

    func place(_ number: Int, of count: Int, _ left: Double, _ right: Double) -> Double { count > 1 ? left + (right - left) * Double(number) / Double(count - 1) : (left + right) / 2 }

    /// A place near the edge of the picture: left, right, and the two upper corners in turns.
    func rim(_ number: Int) -> CGPoint {
        let deep = this("rim.deep", number, 0.02...0.09), along = this("rim.along", number, 0.06...0.94)
        return switch number % 4 {
        case 0: CGPoint(x: screen.minX + screen.width * deep, y: screen.minY + screen.height * along)
        case 1: CGPoint(x: screen.maxX - screen.width * deep, y: screen.minY + screen.height * along)
        case 2: CGPoint(x: screen.minX + screen.width * along * 0.24, y: screen.minY + screen.height * deep)
        default: CGPoint(x: screen.maxX - screen.width * along * 0.24, y: screen.minY + screen.height * deep)
        }
    }

    func this(_ key: String, _ number: Int, _ range: ClosedRange<Double>) -> Double { self.number(key, number, 0, range) }
}

private extension KaraokeScenePass {
    /// Soft lights that drift along the edge of the picture, above the text and never near it.
    mutating func motes(_ colors: [String], _ stage: KaraokeSceneStage, usual: Int, size: ClosedRange<Double>, drift: CGVector, opacity: Double, blur: Double) {
        for number in 0..<count(usual, atLeast: 4) {
            let at = stage.rim(number), width = stage.this("mote", number, size) * stage.unit, away = stage.this("mote.way", number, 0.6...1.3) * stage.unit
            let flicker = stage.durationMs / 3, first = stage.this("mote.flicker", number, 0...0.5)
            let dim = Key(Int(Double(flicker) * first)..<Int(Double(flicker) * (first + 1)), opacity: opacity * 0.45), bright = Key(flicker * 2..<stage.durationMs, opacity: opacity)
            draw(.disc, colors[number % colors.count], at, stage.box(width, width), to: CGPoint(x: at.x + drift.dx * away, y: at.y + drift.dy * away), opacity: opacity, blur: blur * stage.unit, keys: [dim, bright], layer: 2, isAccent: true)
        }
    }
}

// MARK: - Stage backdrops

private extension KaraokeLineSceneKind {
    static func barrier(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, middle = CGPoint(x: stage.line.midX, y: stage.line.midY), width = stage.line.width + 170 * s, height = stage.line.height + 58 * s
        pass.draw(.panel(width, height), "#FF6A00", middle, opacity: 0.24)
        pass.draw(.panel(width, height, edge: 2.4 * s), "#FFB830", middle, opacity: 0.85, blur: 0.6 * s)
        pass.draw(.panel(width - 26 * s, height - 14 * s, edge: 1.2 * s), "#FFE2A0", middle, opacity: 0.4, layer: 1)
        let count = pass.count(18, atLeast: 5), left = middle.x - width / 2 + height * 0.42, right = middle.x + width / 2 - height * 0.42
        let cell = min(height * 0.62, max(14 * s, (right - left) / Double(count) * 1.5))
        func center(_ number: Int) -> CGPoint { CGPoint(x: stage.place(number, of: count, left, right), y: middle.y + (number.isMultiple(of: 2) ? -1 : 1) * height * 0.17) }
        for number in 0..<count {
            // A wave of light runs along the wall.
            let start = stage.durationMs * number / (count * 2)
            pass.draw(.cellEdge, "#FFB830", center(number), stage.box(cell, cell), opacity: 0.34, keys: [Key(start..<start + 260, opacity: 0.75), Key(start + 260..<start + 760, opacity: 0.34)])
        }
        for beat in pass.beats() {
            let at = center(stage.nearest(beat, of: count, left, right)), time = beat.time.lowerBound..<beat.time.upperBound + 180
            pass.draw(.cell, "#FFD27A", at, stage.box(cell, cell), during: time, opacity: 0.62, keys: [Key(time, zoom: 1.18)], fade: (30, 170), layer: 1)
            if beat.isHeld { pass.draw(.cellEdge, "#FFF3D0", at, stage.box(cell, cell), during: time, opacity: 0.8, blur: 1 * s, keys: [Key(time, zoom: 2.6)], fade: (20, 260), layer: 2) }
        }
    }

    static func beacons(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, half = stage.line.width / 2 + 76 * s, left = stage.line.midX - half, right = stage.line.midX + half, floor = stage.line.maxY + 14 * s
        let count = pass.count(9, atLeast: 3), height = stage.line.height + 40 * s, hues = ["#7DF9FF", "#9DB4FF", "#D6A2FF", "#FF9EDB", "#FFD08A", "#C8FF9A"]
        pass.draw(.block, "#9DB4FF", CGPoint(x: stage.line.midX, y: floor), stage.box(2 * half + 40 * s, 2 * s), opacity: 0.7, blur: 0.8 * s)
        pass.draw(.block, "#EAF6FF", CGPoint(x: stage.line.midX, y: floor - height * 0.76), stage.box(2 * half, 1.2 * s), opacity: 0.45, layer: 1)
        func tall(_ number: Int) -> Double { height * (number.isMultiple(of: 2) ? 1 : 0.78) }
        for number in 0..<count {
            let x = stage.place(number, of: count, left, right), own = tall(number), at = CGPoint(x: x, y: floor - own / 2), hue = hues[number % hues.count]
            pass.draw(.crystal, "#22305A", at, stage.box(22 * s, own), opacity: 0.72)
            pass.draw(.facet, hue, CGPoint(x: x + 5 * s, y: at.y), stage.box(10 * s, own), opacity: 0.55, layer: 1)
            pass.draw(.beam, hue, CGPoint(x: x, y: floor - own - 30 * s), stage.box(20 * s, 60 * s), opacity: 0.16, blur: 2 * s, angle: 180, layer: 2)
        }
        for beat in pass.beats() {
            let number = stage.nearest(beat, of: count, left, right), x = stage.place(number, of: count, left, right), own = tall(number), hue = hues[number % hues.count]
            let time = beat.time.lowerBound..<beat.time.upperBound + 160
            pass.draw(.crystal, hue, CGPoint(x: x, y: floor - own / 2), stage.box(24 * s, own + 2 * s), during: time, opacity: 0.85, blur: 1.4 * s, fade: (30, 150), layer: 1)
            pass.draw(.glint, "#FFFFFF", CGPoint(x: x, y: floor - own), stage.box(26 * s, 26 * s), during: time, opacity: 0.95, keys: [Key(time, zoom: beat.isHeld ? 2.2 : 1.4, angle: 45)], fade: (20, 150), layer: 2)
        }
    }

    static func neonFloor(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, ground = stage.ground
        // A line at the bottom has little room below it, and the floor then starts above the text.
        let horizon = min(stage.line.minY + stage.line.height * 0.32, stage.side == .low ? ground - 84 * s : .infinity), depth = max(30 * s, ground - horizon), middle = stage.line.midX
        let width = 2 * max(middle - stage.screen.minX, stage.screen.maxX - middle, stage.line.width / 2 + 100 * s)
        pass.draw(.sun, "#FF5FA8", CGPoint(x: middle, y: horizon - 34 * s), stage.box(150 * s, 68 * s), opacity: 0.62, blur: 0.6 * s)
        pass.draw(.block, "#1A0838", CGPoint(x: middle, y: horizon + depth / 2), stage.box(width, depth), opacity: 0.42)
        pass.draw(.fan(width, depth, lines: 17, thickness: 1.6 * s), "#B45CFF", CGPoint(x: middle, y: horizon + depth / 2), opacity: 0.75, blur: 0.5 * s)
        pass.draw(.block, "#FF9BE8", CGPoint(x: middle, y: horizon), stage.box(width, 2.4 * s), opacity: 0.95, blur: 1.6 * s)
        func y(_ share: Double) -> CGPoint { CGPoint(x: middle, y: horizon + depth * share * share) }
        let rows = pass.count(6, atLeast: 3), turns = min(6, max(1, stage.durationMs / 900)), length = stage.durationMs / turns
        for turn in 0..<turns {
            // Every row takes the place of the next one, so the floor never stands still.
            let time = turn * length..<(turn + 1 == turns ? stage.durationMs : (turn + 1) * length)
            for row in 0..<rows {
                pass.draw(.block, "#4CE8FF", y(Double(row) / Double(rows)), stage.box(width, (0.8 + 1.6 * Double(row) / Double(rows)) * s), during: time, to: y(Double(row + 1) / Double(rows)), opacity: 0.7,
                          fade: (turn == 0 ? 200 : 0, turn + 1 == turns ? 200 : 0))
            }
        }
        for beat in pass.beats() {
            let time = beat.time.lowerBound..<beat.time.lowerBound + (beat.isHeld ? 900 : 520)
            pass.draw(.block, "#E8FFFF", y(0.05), stage.box(width, (beat.isHeld ? 5 : 3) * s), during: time, to: y(1), opacity: 0.85, blur: 1.6 * s, fade: (20, 260), layer: 1)
            pass.draw(.disc, "#FFD1F2", CGPoint(x: beat.center.x, y: horizon), stage.box(70 * s, 7 * s), during: beat.time, opacity: 0.8, blur: 2 * s, fade: (40, 120), layer: 2)
        }
    }

    static func gears(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, half = stage.line.width / 2 + 46 * s, count = pass.count(7, atLeast: 3), left = stage.line.midX - half, right = stage.line.midX + half
        let beats = pass.beats(atMost: 32), brass = ["#C8923C", "#A86F2C", "#DDB25C"]
        func size(_ number: Int) -> Double { min(stage.this("size", number, 66...104) * s, max(60 * s, 2.1 * half / Double(count))) }
        func center(_ number: Int) -> CGPoint { CGPoint(x: stage.place(number, of: count, left, right), y: stage.line.midY + stage.this("height", number, -13...13) * s) }
        pass.draw(.block, "#4A2F12", CGPoint(x: stage.line.midX, y: stage.line.midY), stage.box(2 * half, 5 * s), opacity: 0.7)
        for number in 0..<count {
            let side = number.isMultiple(of: 2) ? 1.0 : -1, first = stage.this("angle", number, 0...30)
            // One tooth of twelve on each syllable, with a bit of recoil.
            let ticks = beats.enumerated().flatMap { place, beat -> [Key] in
                let angle = first + side * 30 * Double(place + 1), start = beat.time.lowerBound
                return [Key(start..<start + 90, angle: angle + side * 5), Key(start + 90..<start + 160, angle: angle)]
            }
            pass.draw(.gear, "#2B1A08", CGPoint(x: center(number).x + 3 * s, y: center(number).y + 3 * s), stage.box(size(number), size(number)), opacity: 0.5, angle: first, keys: ticks, layer: 2)
            pass.draw(.gear, brass[number % 3], center(number), stage.box(size(number), size(number)), opacity: 0.8, angle: first, keys: ticks)
            pass.draw(.ring, "#FFE3A3", center(number), stage.box(size(number) * 0.3, size(number) * 0.3), opacity: 0.8, layer: 1)
        }
        for (place, beat) in beats.enumerated() {
            let number = stage.nearest(beat, of: count, left, right), angle = stage.number("spark", place, 0, 0...360) * .pi / 180, reach = size(number) * 0.47
            let at = CGPoint(x: center(number).x + cos(angle) * reach, y: center(number).y + sin(angle) * reach), time = beat.time.lowerBound..<beat.time.lowerBound + 320
            pass.draw(.glint, "#FFF3C8", at, stage.box(24 * s, 24 * s), during: time, opacity: 0.95, keys: [Key(time, zoom: 0.4, angle: 90)], fade: (0, 160), layer: 1)
            if beat.isHeld { pass.draw(.halo, "#FFD98A", center(number), stage.box(size(number), size(number)), during: beat.time, opacity: 0.6, blur: 1.4 * s, keys: [Key(beat.time, zoom: 1.5)], fade: (30, 260), layer: 2) }
        }
    }

    static func monoliths(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, half = max(stage.line.width / 2 + 90 * s, 310 * s), left = stage.line.midX - half, right = stage.line.midX + half, floor = stage.line.maxY + 12 * s
        let count = pass.count(11, atLeast: 4), wide = min(46 * s, 1.5 * half / Double(count))
        func tall(_ number: Int) -> Double { stage.line.height + (18 + 46 * abs(2 * Double(number) / Double(max(1, count - 1)) - 1) + stage.this("tall", number, -7...7)) * s }
        pass.draw(.halo, "#CFE6FF", CGPoint(x: stage.line.midX, y: floor - 62 * s), stage.box(150 * s, 150 * s), opacity: 0.4, blur: 2.4 * s, layer: 1)
        pass.draw(.block, "#0B1322", CGPoint(x: stage.line.midX, y: floor + 5 * s), stage.box(2 * half + 160 * s, 10 * s), opacity: 0.6)
        for number in 0..<count {
            let x = stage.place(number, of: count, left, right), own = tall(number)
            pass.draw(.slab, "#0F1828", CGPoint(x: x, y: floor - own / 2), stage.box(wide, own), opacity: 0.82)
            pass.draw(.block, "#6FB8FF", CGPoint(x: x - wide * 0.46, y: floor - own / 2), stage.box(1.4 * s, own), opacity: 0.6, blur: 0.6 * s, layer: 1)
        }
        pass.draw(.block, "#8FD3FF", CGPoint(x: stage.line.midX, y: floor), stage.box(2 * half + 200 * s, 2 * s), opacity: 0.9, blur: 1.4 * s)
        var marks: [Int: Int] = [:]
        for beat in pass.beats() {
            let number = stage.nearest(beat, of: count, left, right), row = marks[number, default: 0], own = tall(number), x = stage.place(number, of: count, left, right)
            marks[number] = row + 1
            let at = CGPoint(x: x + (Double(row % 3) - 1) * wide * 0.24, y: floor - own + (9 + 9 * Double(row / 3 % 3)) * s), rest = beat.time.lowerBound..<stage.durationMs
            pass.draw(.block, "#BFF0FF", at, stage.box(5 * s, 6 * s), during: rest, opacity: 1, keys: [Key(beat.time.upperBound..<beat.time.upperBound + 200, opacity: 0.62)], layer: 1)
            pass.draw(.slab, "#6FB8FF", CGPoint(x: x, y: floor - own / 2), stage.box(wide, own), during: beat.time.lowerBound..<beat.time.upperBound + 200, opacity: beat.isHeld ? 0.6 : 0.36, blur: 2 * s, fade: (30, 190), layer: 2)
        }
    }

    static func chains(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, half = stage.line.width / 2 + 70 * s, left = stage.line.midX - half, right = stage.line.midX + half, rows = [stage.line.minY - 15 * s, stage.line.maxY + 15 * s]
        let count = pass.count(max(8, min(22, Int(2 * half / (34 * s)))), atLeast: 4), wide = min(2 * half / Double(count) * 1.24, 90 * s), beats = pass.beats(atMost: 32)
        for (row, y) in rows.enumerated() {
            let shakes = beats.enumerated().flatMap { place, beat -> [Key] in
                let start = beat.time.lowerBound, angle = (place + row).isMultiple(of: 2) ? 5.0 : -5
                return [Key(start..<start + 50, angle: beat.isHeld ? 2 * angle : angle), Key(start + 50..<start + 200, angle: 0)]
            }
            for number in 0..<count {
                let at = CGPoint(x: stage.place(number, of: count, left + wide / 2, right - wide / 2), y: y)
                // A link seen from its side is between two that lie flat.
                if number.isMultiple(of: 2) {
                    pass.draw(.link, "#B4BECC", at, stage.box(wide, 17 * s), opacity: 0.92, keys: shakes)
                } else {
                    pass.draw(.bar, "#8792A3", at, stage.box(wide * 0.86, 5.5 * s), opacity: 0.92, keys: shakes)
                }
            }
            for x in [left, right] {
                pass.draw(.lock, "#3A4250", CGPoint(x: x, y: y), stage.box(28 * s, 32 * s), opacity: 0.95)
                pass.draw(.halo, "#D8E2F0", CGPoint(x: x, y: y), stage.box(38 * s, 38 * s), opacity: 0.5, layer: 1)
                pass.draw(.keyhole, "#E4ECF6", CGPoint(x: x, y: y), stage.box(7 * s, 13 * s), opacity: 0.9, layer: 1)
            }
        }
        for (place, beat) in beats.enumerated() {
            let y = rows[place % 2], time = beat.time.lowerBound..<beat.time.lowerBound + 300
            pass.draw(.glint, "#FFFFFF", CGPoint(x: beat.center.x, y: y), stage.box(26 * s, 26 * s), during: time, opacity: 0.95, keys: [Key(time, zoom: 0.4, angle: 60)], fade: (0, 150), layer: 1)
            guard beat.isHeld else { continue }
            for y in rows { pass.draw(.block, "#FF5A4A", CGPoint(x: stage.line.midX, y: y), stage.box(2 * half, 4 * s), during: beat.time, opacity: 0.6, blur: 3 * s, fade: (60, 200), layer: 2) }
        }
    }
}

// MARK: - Living scenes

private extension KaraokeLineSceneKind {
    static func lamps(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, y = stage.side == .high ? stage.line.maxY + 20 * s : stage.line.minY - 20 * s, width = max(stage.line.width + 70 * s, 280 * s), middle = stage.line.midX
        let beats = pass.beats(atMost: 48), left = middle - width / 2 + 26 * s, right = middle + width / 2 - 26 * s, lamp = min(15 * s, (right - left) / Double(max(1, beats.count)) * 0.8)
        pass.draw(.panel(width + 20 * s, 26 * s), "#121A24", CGPoint(x: middle, y: y), opacity: 0.84)
        pass.draw(.panel(width + 20 * s, 26 * s, edge: 1.4 * s), "#6E8AA6", CGPoint(x: middle, y: y), opacity: 0.8, layer: 1)
        for (number, beat) in beats.enumerated() {
            let at = CGPoint(x: stage.place(number, of: beats.count, left, right), y: y), share = beats.count > 1 ? Double(number) / Double(beats.count - 1) : 1
            let (off, on) = share < 0.6 ? ("#12382A", "#57F2A0") : share < 0.86 ? ("#3F3010", "#FFC94A") : ("#431613", "#FF5D4D"), start = beat.time.lowerBound
            pass.draw(.disc, off, at, stage.box(lamp, lamp), opacity: 1, keys: [Key(start..<start + 40, hex: on)])
            pass.draw(.ring, "#8FA4BA", at, stage.box(lamp * 1.3, lamp * 1.3), opacity: 0.8, layer: 1)
            // It stays on, and a held syllable makes it glow for longer.
            let glow = start..<stage.durationMs, calm = start + (beat.isHeld ? beat.time.count : 160)
            pass.draw(.disc, on, at, stage.box(lamp * 1.9, lamp * 1.9), during: glow, opacity: 0.85, blur: 3 * s, keys: [Key(calm..<calm + 220, opacity: 0.34)], fade: (30, 200), layer: 2)
        }
        let inset = 0.045 * stage.screen.height, length = 0.07 * stage.screen.height, blink = max(300, stage.durationMs / 4)
        for number in 0..<4 {
            let isRight = number % 2 == 1, isLow = number > 1
            let at = CGPoint(x: isRight ? stage.screen.maxX - inset - length / 2 : stage.screen.minX + inset + length / 2, y: isLow ? stage.screen.maxY - inset - length / 2 : stage.screen.minY + inset + length / 2)
            let keys = (0..<4).map { Key($0 * blink..<($0 + 1) * blink, opacity: $0.isMultiple(of: 2) ? 0.3 : 0.75) }
            pass.draw(.bracket, "#57F2A0", at, stage.box(length, length), opacity: 0.7, angle: [0, -90, 90, 180][number], keys: keys, layer: 2, isAccent: true)
        }
    }

    static func stars(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, u = stage.unit, screen = stage.screen, line = stage.line, colors = ["#FFFFFF", "#CFE0FF", "#FFE9C4", "#E3D0FF"]
        pass.draw(.block, "#0A0F33", CGPoint(x: screen.midX, y: screen.midY), stage.box(screen.width, screen.height), opacity: 0.36)
        for number in 0..<pass.count(54, atLeast: 12) {
            // Half of the stars are around the line. The nearest ones are the largest and drift the farthest.
            let depth = number % 3, isNear = number.isMultiple(of: 2), size = (stage.this("star", number, 2...3.6) + 2.2 * Double(depth)) * u
            let at = CGPoint(
                x: isNear ? line.midX + stage.this("x", number, -0.62...0.62) * (line.width + 200 * s) : screen.minX + screen.width * stage.this("x", number, 0.02...0.98),
                y: isNear ? line.midY + stage.this("y", number, -1...1) * (line.height / 2 + 54 * s) : screen.minY + screen.height * stage.this("y", number, 0.03...0.97)
            )
            let period = max(200, stage.durationMs / (2 + number % 3)), usual = 0.55 + 0.15 * Double(depth)
            let twinkle = (0..<(2 + number % 3)).flatMap { [Key($0 * period..<$0 * period + period / 2, opacity: usual * 0.3), Key($0 * period + period / 2..<($0 + 1) * period, opacity: usual)] }
            pass.draw(depth == 2 ? .glint : .disc, colors[number % 4], at, stage.box(depth == 2 ? 2.4 * size : size, depth == 2 ? 2.4 * size : size),
                      to: CGPoint(x: at.x - Double(5 + 11 * depth) * u, y: at.y + Double(depth) * 2 * u), opacity: usual, keys: twinkle, layer: number % 3 == 0 ? 0 : number.isMultiple(of: 2) ? 0 : 1)
        }
        let figures: [[(Double, Double)]] = [[(0, 0.75), (0.22, 0.3), (0.45, 0.52), (0.68, 0), (1, 0.38), (0.8, 1)], [(0, 0.2), (0.3, 0), (0.52, 0.42), (0.86, 0.3), (1, 0.85), (0.6, 1)]]
        for (number, figure) in figures.enumerated() {
            let points = figure.map { CGPoint(x: $0.0, y: $0.1) }, size = stage.box(150 * s, 74 * s)
            let center = CGPoint(x: line.midX + (number == 0 ? -1 : 1) * (line.width / 2 + 96 * s), y: line.midY - 10 * s), drift = CGPoint(x: center.x - 16 * u, y: center.y + 2 * u)
            pass.draw(.figure(points, size, thickness: 1.4 * s), "#9FC2FF", center, to: drift, opacity: 0.55, layer: 1)
            for (place, point) in points.enumerated() {
                func at(_ middle: CGPoint) -> CGPoint { CGPoint(x: middle.x + (point.x - 0.5) * size.width, y: middle.y + (point.y - 0.5) * size.height) }
                let start = stage.durationMs * (place + 1) / 8
                pass.draw(.glint, "#EAF2FF", at(center), stage.box(13 * s, 13 * s), to: at(drift), opacity: 0.75, keys: [Key(start..<start + 160, opacity: 1, zoom: 1.7), Key(start + 160..<start + 460, opacity: 0.75, zoom: 1)], layer: 1)
            }
        }
        for (number, beat) in pass.beats().enumerated() {
            let y = number.isMultiple(of: 2) ? line.minY - 9 * s : line.maxY + 9 * s, time = beat.time.lowerBound..<beat.time.upperBound + 240, size = (beat.isHeld ? 46.0 : 30) * s
            pass.draw(.glint, "#FFFBE0", CGPoint(x: beat.center.x, y: y), stage.box(size, size), during: time, opacity: 1, blur: 0.6 * s, keys: [Key(time, zoom: 0.5, angle: 45)], fade: (40, 200), layer: 1)
            if beat.isHeld { pass.draw(.disc, "#BFD4FF", CGPoint(x: beat.center.x, y: y), stage.box(60 * s, 60 * s), during: time, opacity: 0.4, blur: 9 * s, fade: (80, 240), layer: 2) }
        }
        for number in 0..<pass.count(4, atLeast: 2) {
            // Down and away from the upper corners, one after the other.
            let isRight = number % 2 == 1, start = stage.durationMs * (2 * number + 1) / 10, way = 150 * u, x = (isRight ? 0.9 : 0.1) + stage.this("glint", number, -0.05...0.05)
            let at = CGPoint(x: screen.minX + screen.width * x, y: screen.minY + screen.height * stage.this("glint.y", number, 0.05...0.13)), end = CGPoint(x: at.x + (isRight ? 0.7 : -0.7) * way, y: at.y + 0.4 * way)
            pass.draw(.tail, "#FFFFFF", at, stage.box(74 * u, 2.6 * u), during: start..<start + 460, to: end, opacity: 0.85, blur: 0.5 * u, angle: isRight ? -30 : 210, fade: (60, 260), layer: 2, isAccent: true)
        }
    }

    static func skyline(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, screen = stage.screen, line = stage.line, ground = stage.ground, left = screen.minX, width = screen.width, lift = max(0, ground - line.maxY)
        for (number, band) in [("#FF8F5E", 0.26), ("#C2548E", 0.2), ("#5B3E99", 0.18)].enumerated() {
            let height = (line.height + lift) * (0.75 + 0.42 * Double(number))
            pass.draw(.block, band.0, CGPoint(x: screen.midX, y: ground - height / 2), stage.box(width, height), opacity: band.1, blur: 8 * s, layer: number == 0 ? 0 : 1)
        }
        /// Houses of one row, from the left to the right.
        func houses(_ key: String, _ usual: Int, _ range: ClosedRange<Double>) -> [CGRect] {
            let count = pass.count(usual, atLeast: 5), each = width / Double(count)
            return (0..<count).map { number in
                let wide = each * stage.this("\(key).wide", number, 0.72...1.12), tall = lift + stage.this("\(key).tall", number, range) * s
                return CGRect(x: left + each * (Double(number) + 0.5) - wide / 2, y: ground - tall, width: wide, height: tall)
            }
        }
        let far = houses("far", min(26, max(10, Int(width / (62 * s)))), 44...92), near = houses("near", min(22, max(8, Int(width / (76 * s)))), 20...62)
        for (houses, hex, opacity) in [(far, "#41346B", 0.7), (near, "#17132F", 0.9)] {
            for house in houses { pass.draw(.block, hex, CGPoint(x: house.midX, y: house.midY), house.size, opacity: opacity) }
        }
        for number in stride(from: 1, to: far.count, by: 4) {
            let top = CGPoint(x: far[number].midX, y: far[number].minY - 9 * s), keys = (0..<4).map { Key($0 * stage.durationMs / 4..<($0 + 1) * stage.durationMs / 4, opacity: $0.isMultiple(of: 2) ? 0.2 : 1) }
            pass.draw(.block, "#41346B", top, stage.box(1.6 * s, 18 * s), opacity: 0.8, layer: 1)
            pass.draw(.disc, "#FF6A5A", CGPoint(x: top.x, y: top.y - 9 * s), stage.box(4.5 * s, 4.5 * s), opacity: 1, blur: 0.8 * s, keys: keys, layer: 2)
        }
        let beats = pass.beats()
        for (number, beat) in beats.enumerated() {
            // In front around the text, and far away over the whole picture. They stay lit.
            let share = beats.count > 1 ? Double(number) / Double(beats.count - 1) : 0.5, rest = beat.time.lowerBound..<stage.durationMs
            for (row, houses) in [near, far].enumerated() {
                let x = row == 0 ? line.midX + (beat.center.x - line.midX) * 1.5 : left + width * (0.06 + 0.88 * share)
                guard let house = houses.min(by: { abs($0.midX - x) < abs($1.midX - x) }) else { continue }
                let size = stage.box(min(15 * s, house.width * 0.5), min(24 * s, house.height * 0.7)), pattern = Int(stage.number("window", number, row, 0...5.99))
                let at = CGPoint(x: house.midX + stage.number("window.x", number, row, -0.2...0.2) * house.width, y: house.minY + size.height / 2 + 6 * s)
                pass.draw(.windows(pattern), row == 0 ? "#FFD98A" : "#FFB870", at, size, during: rest, opacity: 1, keys: [Key(beat.time.upperBound..<beat.time.upperBound + 240, opacity: 0.8)], layer: row)
            }
            if beat.isHeld { pass.draw(.disc, "#FFE7B0", CGPoint(x: beat.center.x, y: ground - lift - 30 * s), stage.box(80 * s, 50 * s), during: beat.time, opacity: 0.36, blur: 10 * s, fade: (90, 220), layer: 2) }
        }
        pass.motes(["#FFD98A", "#FFB38A", "#FFE9C8"], stage, usual: 12, size: 4...9, drift: CGVector(dx: 6, dy: -34), opacity: 0.7, blur: 1.6)
    }

    static func lanterns(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, screen = stage.screen, line = stage.line, count = pass.count(9, atLeast: 4), width = max(line.width + 240 * s, screen.width * 0.86)
        let left = line.midX - width / 2, right = line.midX + width / 2, top = stage.side == .high ? line.minY - 26 * s : line.minY - 34 * s, sag = 12 * s, bays = 3
        pass.draw(.rope(width * 1.06, sag, thickness: 2 * s, spans: bays), "#5A3420", CGPoint(x: line.midX, y: top + sag / 2), opacity: 0.95)
        let hues = ["#F0452E", "#FFA62E", "#FF6F7F"]
        func hook(_ number: Int) -> CGPoint {
            let x = stage.place(number, of: count, left + 24 * s, right - 24 * s), share = ((x - (line.midX - width * 0.53)) / (width * 1.06) * Double(bays)).truncatingRemainder(dividingBy: 1)
            return CGPoint(x: x, y: top + 4 * sag * share * (1 - share))
        }
        let beats = pass.beats()
        for number in 0..<count {
            let at = hook(number), size = stage.box(36 * s * stage.this("size", number, 0.9...1.12), 46 * s * stage.this("size", number, 0.9...1.12)), sway = stage.sway(5, every: 700, isOdd: !number.isMultiple(of: 2))
            let sung = beats.filter { stage.nearest($0, of: count, left, right) == number }.flatMap { stage.flash($0, from: 0.78, to: 1) }
            pass.draw(.lantern, hues[number % 3], at, size, opacity: 0.78, angle: sway.start, keys: sway.keys + sung, anchor: 8)
            pass.draw(.ribs, "#4A1C10", at, stage.box(size.width, size.height * 1.1), opacity: 0.62, angle: sway.start, keys: sway.keys, anchor: 8, layer: 1)
            pass.draw(.disc, "#FFF0B8", CGPoint(x: at.x, y: at.y + size.height * 0.52), stage.box(size.width * 0.5, size.height * 0.5), opacity: 0.34, blur: 5 * s, layer: 2)
        }
        for beat in beats {
            let at = hook(stage.nearest(beat, of: count, left, right)), time = beat.time.lowerBound..<beat.time.upperBound + 220
            pass.draw(.disc, "#FFE08A", CGPoint(x: at.x, y: at.y + 24 * s), stage.box(52 * s, 56 * s), during: time, opacity: beat.isHeld ? 0.72 : 0.5, blur: 8 * s, keys: [Key(time, zoom: beat.isHeld ? 1.7 : 1.3)], fade: (50, 210), layer: 1)
        }
        pass.motes(["#FFC56B", "#FF9A6B", "#FFE6A8"], stage, usual: 14, size: 14...34, drift: CGVector(dx: 10, dy: -26), opacity: 0.34, blur: 4)
    }

    static func spotlights(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, screen = stage.screen, line = stage.line, count = pass.count(6, atLeast: 3), width = max(line.width + 200 * s, screen.width * 0.8), left = line.midX - width / 2
        let rig = stage.side == .high ? min(screen.minY + 4 * s, line.minY) : line.minY - (stage.side == .low ? 120 : 40) * s, floor = line.maxY + 16 * s, reach = (floor - rig) * 1.16
        let hues = ["#FFE7B0", "#9FD8FF", "#FF9AD5", "#C7B0FF"], climaxes = stage.climaxes
        func x(_ number: Int) -> Double { stage.place(number, of: count, left + 30 * s, left + width - 30 * s) }
        for number in 0..<count {
            // Toward the middle, and slowly to both sides of it.
            let toward = atan2(x(number) - line.midX, max(1, floor - rig)) * 180 / .pi * 0.6, sway = stage.sway(11, every: 1_100, isOdd: !number.isMultiple(of: 2)), hue = hues[number % hues.count]
            let sweep = sway.keys.map { Key($0.time, angle: ($0.angle ?? 0) - toward) }, at = CGPoint(x: x(number), y: rig + 6 * s)
            func strong(_ usual: Double, _ peak: Double) -> [Key] { climaxes.prefix(6).flatMap { stage.flash($0, from: usual, to: peak) } }
            pass.draw(.beam, hue, at, stage.box(132 * s, reach), opacity: 0.2, blur: 3 * s, angle: sway.start - toward, keys: sweep + strong(0.2, 0.46), anchor: 8)
            pass.draw(.beam, "#FFFFFF", at, stage.box(54 * s, reach), opacity: 0.12, blur: 3 * s, angle: sway.start - toward, keys: sweep + strong(0.12, 0.36), anchor: 8, layer: 1)
            pass.draw(.head, "#1D222D", CGPoint(x: at.x, y: rig - 2 * s), stage.box(20 * s, 24 * s), opacity: 0.95, angle: sway.start - toward, keys: sweep, anchor: 8, layer: 1)
        }
        pass.draw(.truss(width, 14 * s, thickness: 2.4 * s), "#39414F", CGPoint(x: line.midX, y: rig - 2 * s), opacity: 0.95)
        pass.draw(.disc, "#FFF3D8", CGPoint(x: line.midX, y: floor), stage.box(line.width + 120 * s, 20 * s), opacity: 0.24, blur: 6 * s)
        for beat in pass.beats() {
            pass.draw(.disc, "#FFFFFF", CGPoint(x: beat.center.x, y: floor), stage.box(64 * s, 13 * s), during: beat.time.lowerBound..<beat.time.upperBound + 160, opacity: beat.isHeld ? 0.8 : 0.5, blur: 4 * s, fade: (40, 150), layer: 2)
        }
        pass.motes(["#FFFFFF", "#FFE7B0", "#9FD8FF"], stage, usual: 12, size: 3...7, drift: CGVector(dx: 12, dy: 20), opacity: 0.6, blur: 1)
    }

    static func waves(_ stage: KaraokeSceneStage, _ pass: inout KaraokeScenePass) {
        let s = stage.size, screen = stage.screen, line = stage.line, ground = stage.ground, width = screen.width * 1.5, middle = screen.midX, held = stage.beats.filter(\.isHeld).prefix(8)
        let sea: [(hex: String, top: Double, way: Double, crests: Int, opacity: Double)] = [("#0C4A7E", -26, -70, 9, 0.6), ("#1A83B0", -4, 90, 7, 0.55), ("#5CCFDA", 20, -120, 6, 0.5)]
        for (number, wave) in sea.enumerated() {
            let top = line.midY + wave.top * s, height = max(20 * s, ground - top) + 10 * s, rise = (15.0 - 2 * Double(number)) * s, way = wave.way * stage.unit
            // The sea rises from the ground, so its lower edge stays where it is.
            let lift = held.flatMap { beat -> [Key] in
                let start = beat.time.lowerBound, half = max(80, beat.time.count / 2)
                return [Key(start..<start + half, stretch: CGSize(width: 1, height: 1.2)), Key(start + half..<beat.time.upperBound + 200, stretch: CGSize(width: 1, height: 1))]  // grid: ok a scale
            }
            pass.draw(.swell(width, height, crests: wave.crests, rise: rise), wave.hex, CGPoint(x: middle - way / 2, y: top + height), to: CGPoint(x: middle + way / 2, y: top + height), opacity: wave.opacity, keys: lift, anchor: 2)
            pass.draw(.swell(width, height, crests: wave.crests, rise: rise, foam: 1.7 * s), "#E9FFFF", CGPoint(x: middle - way / 2, y: top + height), to: CGPoint(x: middle + way / 2, y: top + height),
                      opacity: 0.55, keys: lift, anchor: 2, layer: 1)
        }
        for number in 0..<pass.count(16, atLeast: 4) {
            let at = CGPoint(x: screen.minX + screen.width * stage.this("glitter", number, 0.03...0.97), y: line.midY + stage.this("glitter.y", number, 6...44) * s)
            let period = max(240, stage.durationMs / 3), first = Int(stage.this("glitter.time", number, 0...0.9) * Double(period))
            let keys = (0..<3).flatMap { [Key(first + $0 * period..<first + $0 * period + 160, opacity: 0.9), Key(first + $0 * period + 160..<first + $0 * period + 420, opacity: 0.12)] }
            pass.draw(.tail, "#FFFFFF", at, stage.box(24 * s, 2 * s), to: CGPoint(x: at.x + 20 * s, y: at.y), opacity: 0.12, keys: keys, layer: 1)
        }
        for (number, beat) in pass.beats(atMost: 30).enumerated() {
            let start = beat.time.lowerBound, foot = CGPoint(x: beat.center.x, y: line.minY + 4 * s)
            for side in beat.isHeld ? [-1.6, -0.5, 0.5, 1.6] : [-1.0, 1] {
                let up = stage.number("drop", number, Int(side * 10), 18...30) * s, time = start..<start + 420
                pass.draw(.drop, "#D9FBFF", CGPoint(x: foot.x + side * 4 * s, y: foot.y), stage.box(7 * s, 9 * s), during: time, to: CGPoint(x: foot.x + side * 15 * s, y: foot.y - up), opacity: 0.95, keys: [Key(time, zoom: 0.5)], fade: (20, 220), layer: abs(side) < 1 ? 2 : 1)
            }
        }
        pass.motes(["#E9FFFF", "#BDF3FA", "#FFFFFF"], stage, usual: 14, size: 3...8, drift: CGVector(dx: 16, dy: -18), opacity: 0.75, blur: 0.8)
    }
}

private typealias Key = KaraokeScenePass.Key
