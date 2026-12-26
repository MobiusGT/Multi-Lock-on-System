import CoreGraphics
import Foundation

/// 20d. Stable storage identifiers, in picker order. Keep new paths at the end.
public enum KaraokeGuideMovement: String, CaseIterable, Codable, Sendable {
    case classicHop
    case baselineRoll, skateboard, blink, ropeSwing
    case grapple, moonGravity, pogoDouble, ceilingRicochet
    case boomerang, staircase, `catch`, tightrope
    case parachute, leapfrog, tunnel, fallingLeaf
    case wireAndGas, figureEightWeave, bikeSlide, gutterDrift
    case quickSet, quadJump, skySurf, propellerHover
    case airKicks, armsBackSprint, timeTumble, neverQuiteLands
    case everywhereAtOnce, spinningClash, runningOnWaves, bulletDodge

    public static let activeCases = Array(allCases.dropFirst())

    public init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: value) ?? .classicHop
    }

    public enum Category: String, CaseIterable, Sendable {
        case classic = "Classic"
        case general = "General Motion"
        case action = "Action & Stylized"

        public var movements: [KaraokeGuideMovement] { KaraokeGuideMovement.allCases.filter { $0.category == self } }
    }

    public var category: Category {
        switch self {
        case .classicHop: .classic
        case .baselineRoll, .skateboard, .blink, .ropeSwing, .grapple, .moonGravity, .pogoDouble, .ceilingRicochet,
             .boomerang, .staircase, .catch, .tightrope, .parachute, .leapfrog, .tunnel, .fallingLeaf: .general
        case .wireAndGas, .figureEightWeave, .bikeSlide, .gutterDrift, .quickSet, .quadJump, .skySurf, .propellerHover,
             .airKicks, .armsBackSprint, .timeTumble, .neverQuiteLands, .everywhereAtOnce, .spinningClash, .runningOnWaves, .bulletDodge: .action
        }
    }

    var staysOnPlane: Bool {
        switch self {
        case .baselineRoll, .skateboard, .blink, .tightrope, .bikeSlide, .gutterDrift, .quadJump,
             .armsBackSprint, .timeTumble, .neverQuiteLands, .everywhereAtOnce: true
        default: false
        }
    }

    public var title: String { info.title }
    public var help: String { info.help }

    var info: (title: String, help: String, theme: KaraokeSearchTheme, tags: String) {
        switch self {
        case .classicHop: ("Classic Hop", "A simple arc between syllables", .music, "gentle bounce traditional")
        case .baselineRoll: ("Baseline Roll", "Rolls along the tops of the letters", .gaming, "smooth grounded wheel spin")
        case .skateboard: ("Skateboard", "Glides on the letters and tilts into an ollie over gaps", .action, "playful street glide angled jump")
        case .blink: ("Blink", "Shrinks to a flash and reappears at the next syllable", .magic, "magic vanish instant flash")
        case .ropeSwing: ("Rope Swing", "Swings from a fixed point overhead", .nature, "playful pendulum aerial cable")
        case .grapple: ("Grapple", "Casts a line to the next syllable and reels in", .action, "fast taut hook tether zip")
        case .moonGravity: ("Moon Gravity", "Floats in a high arc with a long pause at the top", .nature, "dreamy slow float weightless space")
        case .pogoDouble: ("Pogo Double", "Takes a small bounce before the big jump", .gaming, "cheerful spring double hop")
        case .ceilingRicochet: ("Ceiling Ricochet", "Flattens against a ceiling and rebounds", .action, "sharp launch squash rebound")
        case .boomerang: ("Boomerang", "Loops past the next syllable on long notes", .action, "playful return curve wide loop")
        case .staircase: ("Staircase", "Steps with the voice pitch or follows a repeating tune when pitch is unavailable", .music, "melodic stairs piano pitch notes rhythm")
        case .catch: ("Catch", "Two guides take turns catching a spot of light", .music, "playful pair toss relay light")
        case .tightrope: ("Tightrope", "Balances on a thin wire above the letters", .music, "delicate balance wobble circus")
        case .parachute: ("Parachute", "Opens a canopy and sways down on held notes", .nature, "gentle glider drift float descent")
        case .leapfrog: ("Leapfrog", "Two guides take turns jumping over each other", .animals, "playful pair vault hop")
        case .tunnel: ("Tunnel", "Dives out of sight and pops up at the next syllable", .gaming, "sneaky dive underground vanish")
        case .fallingLeaf: ("Falling Leaf", "Rocks from side to side on the way down", .nature, "autumn gentle flutter sway drift")
        case .wireAndGas: ("Wire and Gas", "Twin hooks pull the guide forward through a puff of gas", .mecha, "aerial twin grapple cables steam burst")
        case .figureEightWeave: ("Figure-Eight Weave", "Weaves faster through two crossing loops", .magic, "flowing infinity loop acceleration")
        case .bikeSlide: ("Bike Slide", "Speeds ahead and brakes sideways in a shower of sparks", .action, "motorcycle fast skid racing sparks")
        case .gutterDrift: ("Gutter Drift", "Leans against each turn just above the letters", .gaming, "low racing drift corner countersteer")
        case .quickSet: ("Quick Set", "Hangs high and drops straight down", .action, "volleyball spike slam sports")
        case .quadJump: ("Quad Jump", "Spins four times in the air and lands on one edge", .action, "ice skating four turns flip")
        case .skySurf: ("Sky Surf", "Carves a smooth path over translucent swells", .nature, "airy flowing surf sky waves")
        case .propellerHover: ("Propeller Hover", "Bobs along under a spinning rotor", .mecha, "playful helicopter steady flight hover")
        case .airKicks: ("Air Kicks", "Kicks off two air rings between syllables", .action, "martial double kick aerial rebound")
        case .armsBackSprint: ("Arms-Back Sprint", "Leans forward and dashes along the letters", .action, "fast run speed dash lean")
        case .timeTumble: ("Time Tumble", "Turns head over heels and bounces to a stop", .gaming, "kinetic tumble roll spin frantic")
        case .neverQuiteLands: ("Never Quite Lands", "Slows to a hover just above each syllable", .magic, "suspended gentle hover levitate near miss")
        case .everywhereAtOnce: ("Everywhere at Once", "Leaves faint copies on neighboring syllables", .magic, "fast speed blur clone echo afterimage")
        case .spinningClash: ("Spinning Clash", "Two spinning guides collide in a flash and fly apart", .action, "pair duel orbit collision sparks")
        case .runningOnWaves: ("Running on Waves", "Sprints over water that rises underfoot", .nature, "water sprint surf crest splash")
        case .bulletDodge: ("Bullet Dodge", "Leans back as glowing streaks pass overhead", .action, "cinematic slow motion tracer streak evade")
        }
    }
}

/// Times are absolute centiseconds. Distances are in script coordinates after placement.
/// The guide and track both sample this same, already quantized path.
struct KaraokeGuideFrame {
    var cs: Int
    var point: CGPoint
    var angle: Double
    var yaw: Double
    var scale: CGSize
    var alpha: Int
}

extension KaraokeGuideHopArc {
    func translated(_ point: CGPoint, along: Double = 0, up: Double = 0) -> CGPoint {
        isVertical ? CGPoint(x: point.x + up, y: point.y + along) : CGPoint(x: point.x + along, y: point.y - up)
    }

    var span: Double { isVertical ? to.y - from.y : to.x - from.x }
    var direction: Double { span < 0 ? -1 : 1 }
    var length: Int { endCs - startCs }
    var middle: CGPoint { CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2) }
}

extension KaraokeLineAnimator {
    /// Each key specifies time, progress along the line and lift above the contact plane.
    /// Turns, drift and helper props use the same axes for horizontal and vertical text.
    func movementPath(
        _ kind: KaraokeGuideMovement, arc: KaraokeGuideHopArc, limit: Int, gap: Bool, final: Bool,
        spin: Double, clearance: (CGSize, Double) -> Double
    ) -> [KaraokeGuideFrame] {
        let sign = arc.direction, index = arc.hopIndex, side = index.isMultiple(of: 2) ? 1.0 : -1.0
        let length = arc.length, width = abs(arc.span) / unit
        let normal = CGSize(width: 1, height: 1)
        let restingReach = clearance(normal, 0)
        let rise = (isVertical ? arc.to.x - arc.from.x : arc.from.y - arc.to.y) / unit
        func key(_ t: Double, _ progress: Double, _ lift: Double = 0, tilt: Double = 0, drift: Double = 0,
                 x: Double = 1, y: Double = 1, yaw: Double = 0, alpha: Int = 0) -> KaraokeGuideFrame {
            let angle = tilt * sign + spin * t, scale = CGSize(width: x, height: y)
            let base = CGPoint(x: arc.from.x + (arc.to.x - arc.from.x) * progress, y: arc.from.y + (arc.to.y - arc.from.y) * progress)
            let rotated = scale != normal || angle != 0
            let correction = rotated && t > 0 && t < 1 ? clearance(scale, angle) - restingReach : 0
            let point = arc.translated(base, along: drift * unit * sign, up: lift * unit + correction)
            return KaraokeGuideFrame(cs: arc.startCs + Int((Double(length) * t).rounded()), point: point,
                                     angle: angle, yaw: yaw, scale: scale, alpha: alpha)
        }
        func curve(_ parts: Int, _ frame: (Double) -> KaraokeGuideFrame) -> [KaraokeGuideFrame] {
            (0...parts).map { frame(Double($0) / Double(parts)) }
        }
        func arch(_ t: Double) -> Double { 4 * t * (1 - t) }
        let start = key(0, 0), end = key(1, 1)
        let frames: [KaraokeGuideFrame]
        switch kind {
        case .classicHop:
            return []
        case .baselineRoll:
            // A complete revolution returns even an off-center drawing to its original footprint.
            frames = curve(8) { key($0, $0, tilt: -360 * $0) }
        case .skateboard:
            frames = gap ? [start, key(0.26, 0.3), key(0.44, 0.48, 16, tilt: 32), key(0.6, 0.64, 19, tilt: 12),
                            key(0.8, 0.82, 11, tilt: -24), key(0.94, 0.96), end] : [start, end]
        case .blink:
            frames = [start, key(0.2, 0, 2, x: 1.22, y: 1.22), key(0.33, 0, 6, x: 0.08, y: 0.08, alpha: 255),
                      key(0.68, 1, 6, x: 0.08, y: 0.08, alpha: 255), key(0.82, 1, 3, x: 1.18, y: 1.18), end]
        case .ropeSwing:
            // Leave the letter, swing through the low point under the anchor, then let go.
            frames = [start, key(0.14, 0, 17, tilt: -28), key(0.3, 0.13, 10, tilt: -20), key(0.5, 0.5, 3),
                      key(0.7, 0.87, 10, tilt: 20), key(0.86, 1, 17, tilt: 28), end]
        case .grapple, .wireAndGas:
            frames = [start, key(0.22, 0), key(0.32, 0.04, tilt: -20), key(0.82, 0.97, tilt: -20), end]
        case .moonGravity:
            frames = curve(10) { t in
                let phase = t + 0.09 * sin(2 * .pi * t)
                return key(t, t, 46 * arch(phase))
            }
        case .pogoDouble:
            frames = [start, key(0.12, 0.06, 7), key(0.24, 0.12, 0, x: 1.12, y: 0.82),
                      key(0.42, 0.32, 22), key(0.61, 0.55, 31), key(0.8, 0.78, 23), end]
        case .ceilingRicochet:
            let peak = arc.apexHeight / unit
            frames = [start, key(0.44, 0.45, peak - 5, tilt: -12), key(0.5, 0.5, peak + 4, x: 1.35, y: 0.62),
                      key(0.56, 0.55, peak - 5, tilt: 12), end]
        case .boomerang:
            if length >= 42 || width >= 80 {
                frames = [start, key(0.18, 0.32, 26, tilt: -70), key(0.38, 0.93, 38, tilt: -150),
                          key(0.56, 1, 31, tilt: -215, drift: 22), key(0.7, 1, 16, tilt: -265, drift: 26),
                          key(0.84, 1, 6, tilt: -320, drift: 14), key(1, 1, tilt: -360)]
            } else {
                frames = curve(4) { key($0, $0, 12 * arch($0)) }
            }
        case .staircase:
            let steps = (0..<3).map { step in
                let cs = arc.startCs + length * (2 * step + 1) / 6
                return sound?.stairHeight(atMs: cs * 10) ?? [10.0, 20, 30, 20, 15, 25, 15, 5][(index * 3 + step) % 8]
            }
            var stairs = [start], previous = 0.0
            for i in 0..<4 {
                // Cancel the slope between unequal ink heights so each tread stays level.
                let x = Double(i + 1) / 4, next = i < 3 ? steps[i] + max(0, rise) : rise
                stairs += [key(x - 0.09, x, previous - x * rise), key(x, x, next - x * rise)]
                previous = next
            }
            frames = stairs
        case .catch:
            frames = curve(6) { key($0, $0, 30 * arch($0)) }
        case .tightrope:
            frames = curve(8) { key($0, $0, tilt: 15 * sin(4 * .pi * $0)) }
        case .parachute:
            let sway = length >= 40 ? 11.0 : 4.0
            frames = [start, key(0.12, 0.13, 30), key(0.23, 0.24, 40)] + (1...6).map { i in
                let t = Double(i) / 6, rock = sin(3 * .pi * t)
                return key(0.23 + 0.77 * t, 0.24 + 0.76 * t, 40 * (1 - t), tilt: -10 * rock, drift: sway * rock)
            }
        case .leapfrog:
            frames = curve(8) { key($0, $0, 42 * arch($0), tilt: -side * 18 * sin(2 * .pi * $0)) }
        case .tunnel:
            frames = [start, key(0.15, 0, 4), key(0.32, 0.1, -14, alpha: 255), key(0.67, 0.9, -14, alpha: 255),
                      key(0.86, 1, 8), end]
        case .fallingLeaf:
            frames = [start, key(0.15, 0.18, 34, tilt: 18)] + (1...9).map { i in
                let t = Double(i) / 9, sway = sin(4 * .pi * t)
                return key(0.15 + 0.85 * t, 0.18 + 0.82 * t, 34 * (1 - t), tilt: 34 * sway, drift: 14 * sway)
            }
        case .figureEightWeave:
            frames = curve(14) { t in
                let phase = 2 * .pi * t
                return key(sqrt(t), t, 16 * sin(.pi * t) + 10 * sin(2 * phase), tilt: 26 * sin(phase), drift: 19 * sin(phase))
            }
        case .bikeSlide:
            frames = final
                ? [start, key(0.24, 0.6, 2, tilt: -30), key(0.4, 0.78, tilt: 65), key(0.76, 0.97, tilt: 54), end]
                : [start, key(0.16, 0.2, tilt: -28), key(0.84, 0.95, tilt: -16), end]
        case .gutterDrift:
            frames = [start, key(0.22, 0.16, 2, tilt: 34 * side), key(0.64, 0.78, 1, tilt: -38 * side),
                      key(0.88, 0.96, 2, tilt: -22 * side), end]
        case .quickSet:
            frames = [start, key(0.2, 0.35, 31), key(0.42, 0.75, 45), key(0.6, 1, 49), key(0.81, 1, 49), end]
        case .quadJump:
            frames = [start] + (0...8).map { i in
                let t = Double(i) / 8
                return key(0.14 + 0.72 * t, 0.18 + 0.74 * t, 35 * arch(t), tilt: -12 * t,
                           x: i.isMultiple(of: 2) ? 1 : 0.7, yaw: 1_440 * t)
            } + [key(1, 1, yaw: 1_440)]
        case .skySurf, .runningOnWaves:
            let running = kind == .runningOnWaves
            frames = curve(12) { t in
                let wave = sin((running ? 3 : 2) * .pi * t)
                return key(t, t, (running ? 14 : 24) * wave * wave, tilt: running ? -24 * arch(t) : 24 * sin(4 * .pi * t))
            }
        case .propellerHover:
            frames = curve(10) { t in key(t, t, min(1, 5 * min(t, 1 - t)) * (21 + 3 * sin(4 * .pi * t))) }
        case .airKicks:
            frames = [start, key(0.15, 0.12, 21, tilt: -24), key(0.3, 0.27, 12, tilt: 18),
                      key(0.46, 0.44, 36, tilt: -20), key(0.6, 0.58, 23, tilt: 22),
                      key(0.76, 0.76, 43, tilt: -25), key(0.9, 0.91, 27, tilt: -10), end]
        case .armsBackSprint:
            frames = [start, key(0.09, 0.03, tilt: -48), key(0.82, 0.93, tilt: -48), end]
        case .timeTumble:
            frames = [start, key(0.18, 0.23, 16, tilt: -180), key(0.36, 0.46, 23, tilt: -360),
                      key(0.56, 0.69, 17, tilt: -540), key(0.75, 0.87, tilt: -735, x: 1.2, y: 0.8),
                      key(0.88, 0.96, 7, tilt: -704), key(1, 1, tilt: -720)]
        case .neverQuiteLands:
            frames = [start, key(0.24, 0.22, 13), key(0.5, 0.72, 14), key(0.7, 0.98, 3), key(0.8, 1, 0.3), end]
        case .everywhereAtOnce:
            frames = [start, key(0.34, 0), key(0.54, 1), end]
        case .spinningClash:
            frames = curve(10) { t in
                let orbit = sin(2 * .pi * t)
                return key(t, t, 25 * arch(t) + 13 * orbit, tilt: -720 * t, drift: 10 * sin(4 * .pi * t))
            }
        case .bulletDodge:
            frames = [start, key(0.19, 0.32, 1, tilt: 10), key(0.34, 0.45, 2, tilt: 67),
                      key(0.69, 0.6, 2, tilt: 72), key(0.83, 0.75, 2, tilt: 38), end]
        }

        // Short notes and full lines lose intermediate poses evenly. Endpoints always survive.
        let count = min(length, max(1, limit), frames.count - 1)
        var result = [start]
        for i in 1...count {
            var frame = frames[(i * (frames.count - 1) + count / 2) / count]
            frame.cs = min(arc.endCs - (count - i), max(result[i - 1].cs + 1, frame.cs))
            result.append(frame)
        }
        return result
    }
}

extension KaraokeGuideMovement {
    /// One slot holds every layer of the selected icon for a single interval.
    func legLimit(_ slots: Int) -> Int {
        switch self {
        case .spinningClash: max(1, (slots - 1) / 2)
        case .leapfrog: max(1, slots - 1)
        case .everywhereAtOnce: max(1, slots - 2)
        case .catch: 6 // Only the point of light follows this path.
        default: max(1, slots)
        }
    }
}

extension KaraokeLineAnimator {
    func movementLegs(_ movement: KaraokeGuideMovement, arc: KaraokeGuideHopArc, waiting: CGPoint, slots: Int) -> [Leg] {
        func held(_ point: CGPoint, _ tags: String = "") -> Leg {
            Leg(startCs: arc.startCs, endCs: arc.endCs, from: point, to: point, transforms: tags)
        }
        if movement == .catch, slots >= 2 {
            // The catcher is the sender on the next beat.
            var sender = held(arc.from), receiver = held(arc.to)
            let ms = arc.length * 10, lean = 18 * arc.direction, turn = arc.length / 3 * 10
            if turn > 0 {
                sender.angles = [(0, turn, lean), (turn, ms, 0)]
                receiver.angles = [(0, ms - turn, -lean), (ms - turn, ms, 0)]
            }
            return [sender, receiver]
        }
        // 20n: the way of a catch is the one of its light, so a guide that is alone waits where the light comes from.
        if movement == .catch { return [held(arc.from)] }
        var legs: [Leg] = []
        for (a, b) in zip(arc.path, arc.path.dropFirst()) {
            let ms = (b.cs - a.cs) * 10
            var leg = Leg(startCs: a.cs, endCs: b.cs, from: a.point, to: b.point, size: a.scale, angle: a.angle)
            if a.scale != b.scale { leg.sizes = [(0, ms, b.scale)] }
            if a.angle != 0 || b.angle != 0 { leg.angles = [(0, ms, b.angle)] }
            if a.yaw != 0 || b.yaw != 0 {
                leg.transforms += "\\fry\(Self.pixels(a.yaw))\\t(0,\(ms),\\fry\(Self.pixels(b.yaw)))"
            }
            if a.alpha != 0 || b.alpha != 0 {
                func alpha(_ n: Int) -> String { n == 0 ? "\\alpha&H00&" : "\\alpha&HFF&" }
                leg.transforms += alpha(a.alpha) + "\\t(0,\(ms),\(alpha(b.alpha)))"
            }
            legs.append(leg)
        }
        switch movement {
        case .leapfrog where legs.count < slots:
            legs.append(held(waiting))
        case .everywhereAtOnce where legs.count + 2 <= slots:
            legs += [held(arc.from, "\\alpha&HBC&"), held(arc.to, "\\alpha&HD0&")]
        case .spinningClash where legs.count * 2 <= slots:
            // A half turn about the moving midpoint puts the two guides on opposite sides of the same orbit.
            func opposite(_ p: CGPoint, _ cs: Int) -> CGPoint {
                let t = Double(cs - arc.startCs) / Double(arc.length)
                let center = arc.translated(arc.middle, up: 100 * unit * t * (1 - t))
                return CGPoint(x: 2 * center.x - p.x, y: 2 * center.y - p.y)
            }
            legs += legs.map { leg in
                var other = leg
                other.from = opposite(leg.from, leg.startCs)
                other.to = opposite(leg.to, leg.endCs)
                other.angle = -leg.angle
                other.angles = leg.angles.map { ($0.from, $0.to, -$0.angle) }
                return other
            }
        default: break
        }
        return legs
    }
}
