import CoreGraphics
import Foundation

// MARK: - 19n Copies that leave the text

extension KaraokeLineAnimator {
    /// A copy of a syllable or of one letter on a straight way. Points are right and down from where the text is.
    private struct Ghost {
        var text: String
        var center: CGPoint
        /// Milliseconds of the line.
        var window: Range<Int>
        var from = CGPoint.zero
        var to = CGPoint.zero
        var isAbove = false
        /// For its length in milliseconds.
        var tags: (Int) -> String
    }

    /// The copies of all signature effects, below the text and above it.
    /// - Parameter limit: How many events are left for them.
    func ghosts(
        _ pieces: [KaraokeLineLayout.Piece], rows: [CGRect], look: Look, limit: Int, escape: (String) -> String
    ) -> (below: [KaraokeAnimatedEvent], above: [KaraokeAnimatedEvent]) {
        let effects = animation.signatures.filter(\.kind.hasGhosts)
        // Copies of ruby would lie on the line below it.
        guard !effects.isEmpty, let colors = look.colors, particleLimit > 0, limit > 0 else { return ([], []) }
        let sung = pieces.filter { $0.endCs > $0.startCs }, stays = settled(pieces), shared = tags.joined()
        let ghosts = sung.enumerated().map { number, piece -> [Ghost] in
            let own = reacting(to: piece).animation
            return effects.flatMap { effect in self.ghosts(own[signature: effect.kind] ?? effect, of: piece, number: number, rows: rows, stays: stays, look: look, colors) }
        }
        var below: [KaraokeAnimatedEvent] = [], above: [KaraokeAnimatedEvent] = []
        for ghost in Self.fitting(ghosts, limit: limit) {
            let start = max(ghost.window.lowerBound, stays.lowerBound) / 10, end = min(ghost.window.upperBound, stays.upperBound) / 10
            guard end - start >= 6 else { continue }
            func point(_ away: CGPoint) -> String { "\(Self.pixels(ghost.center.x + away.x)),\(Self.pixels(ghost.center.y + away.y))" }
            let place = ghost.from == ghost.to ? "\\pos(\(point(ghost.from)))" : "\\move(\(point(ghost.from)),\(point(ghost.to)))"
            let event = KaraokeAnimatedEvent(
                startCs: start, endCs: end, layer: look.layer + (ghost.isAbove ? 2 : 0), text: "{\\an5\(place)\(shared)\(ghost.tags((end - start) * 10))}\(escape(ghost.text))"
            )
            if ghost.isAbove { above.append(event) } else { below.append(event) }
        }
        return (below, above)
    }

    /// As many of each syllable as there is room for, the most important ones first. When not even one of each fits, some syllables have none.
    static func fitting<Item>(_ groups: [[Item]], limit: Int) -> [Item] {
        guard groups.reduce(0, { $0 + $1.count }) > limit else { return groups.flatMap(\.self) }
        let groups = groups.filter { !$0.isEmpty }, each = limit / max(1, groups.count)
        guard each == 0 else { return groups.flatMap { $0.prefix(each) } }
        let step = (groups.count + limit - 1) / max(1, limit)
        return groups.enumerated().filter { $0.offset.isMultiple(of: step) }.compactMap { $0.element.first }
    }

    private func ghosts(
        _ effect: KaraokeSignatureFX, of piece: KaraokeLineLayout.Piece, number: Int, rows: [CGRect], stays: Range<Int>, look: Look,
        _ colors: (sung: String, next: String, outline: String, flash: String, flashOutline: String)
    ) -> [Ghost] {
        let px = unit, start = piece.startCs * 10, end = piece.endCs * 10, length = end - start, base = isVertical ? "\\frz-90" : ""
        func blur(_ size: Double) -> String { Self.blurTag(size * px) }
        /// In percent of the text.
        func size(_ percent: Double) -> String { "\\fscx\(Self.pixels(percent * fontScale.width))\\fscy\(Self.pixels(percent * fontScale.height))" }
        func turned(_ degrees: Double) -> String { "\\frz\(Self.pixels(degrees - (isVertical ? 90 : 0)))" }
        func paint(_ letters: String, _ edges: String, bord: Double? = nil) -> String { "\\1c\(letters)\\3c\(edges)\(bord.map { "\\bord\(Self.pixels($0))" } ?? "")\\shad0" }
        func ghost(_ from: Int, _ life: Int, _ way: (CGPoint, CGPoint) = (.zero, .zero), isAbove: Bool = false, _ tags: @escaping (Int) -> String) -> Ghost {
            // A line that is still on its way when a syllable starts has no time for a copy that comes before it.
            Ghost(text: piece.text, center: piece.center, window: from..<(from + max(0, life) / 10 * 10), from: way.0, to: way.1, isAbove: isAbove, tags: tags)
        }
        /// The letters of the syllable, each at its place.
        func letters(_ make: (_ place: Int, _ center: CGPoint, inout KaraokeDice) -> [(window: Range<Int>, from: CGPoint, to: CGPoint, tags: String)]) -> [Ghost] {
            var left = (isVertical ? piece.center.y : piece.center.x) - piece.length / 2
            return zip(piece.text, piece.edges(isVertical: isVertical)).enumerated().flatMap { place, letter -> [Ghost] in
                let middle = (left + letter.1) / 2, center = isVertical ? CGPoint(x: piece.center.x, y: middle) : CGPoint(x: middle, y: piece.center.y)
                left = letter.1
                guard !letter.0.isWhitespace else { return [] }
                var dice = KaraokeDice(seed: seed, syllable: number, particle: 4_000 + place)
                return make(place, center, &dice).map { part in Ghost(text: String(letter.0), center: center, window: part.window, from: part.from, to: part.to, tags: { _ in part.tags }) }
            }
        }
        /// Away from the text, in degrees from the right, counterclockwise.
        func toward(_ degrees: Double, _ far: Double) -> CGPoint { CGPoint(x: cos(degrees * .pi / 180) * far, y: -sin(degrees * .pi / 180) * far) }

        switch effect.kind {
        case .growingGlowWake:
            let color = effect.color() ?? colors.flashOutline, drift = effect.value(.drift) * px
            return [ghost(start, max(length, 450) + 200, (.zero, CGPoint(x: 0, y: drift))) { _ in
                "\(base)\(paint(color, color))\\1a&H38&\\3a&H50&\(blur(1.5))\\t(1.3,\(size(effect.value(.size)))\(blur(effect.value(.blur)))\\alpha&HFF&)"
            }]
        case .ghostLaunchDirectional:
            let ways: [Double] = switch effect.option {
            case .northWest: [135]
            case .southEast: [-45]
            case .southWest: [-135]
            case .upAndDown: [90, -90]
            case .fourWays: [45, -135, 135, -45]
            case .eightWays: [90, -90, 0, 180, 45, -135, 135, -45]
            default: [45]
            }
            let color = effect.color() ?? colors.sung
            return ways.map { way in
                ghost(start, Int(effect.value(.time)), (.zero, toward(way, effect.value(.distance) * px))) { _ in
                    "\(base)\(paint(color, colors.flashOutline))\\alpha&H\(ways.count > 2 ? "70" : "50")&\(blur(0.3 * effect.value(.blur)))\\t(\(blur(effect.value(.blur)))\\alpha&HFF&)"
                }
            }
        case .chromaticFanSplit:
            // Hours of a clock: 9 is to the left, and each hour is 30 degrees.
            let spread: Double = effect.isOn ? 60 : 30, far = effect.value(.distance) * px, isLeft = effect.option != .right
            return [-spread, 0, spread].enumerated().map { place, hour in
                let color = effect.color(place) ?? colors.sung
                return ghost(start, min(700, max(350, length)), (.zero, toward(isLeft ? 180 - hour : hour, far))) { _ in "\(base)\(paint(color, color, bord: 0.5 * px))\\alpha&H18&\(blur(0.6))\\t(1.8,\\alpha&HFF&)" }
            }
        case .detachingLetterAuras:
            let jitter = effect.value(.jitter) * px, step = Int(effect.value(.stagger) / 10) * 10
            return letters { place, center, dice in
                let from = start + place * step, side = dice.between(-1, 1) * jitter, rise = dice.between(0.6, 1.4) * jitter
                let to: CGPoint = switch effect.option {
                case .top: CGPoint(x: side, y: -center.y - fontSize)
                case .right: CGPoint(x: canvas.width - center.x + fontSize, y: side - rise)
                default: CGPoint(x: -center.x - fontSize, y: side - rise)
                }
                // As fast for a near edge as for a far one.
                let life = min(1_400, max(500, Int(max(abs(to.x), abs(to.y)) / (0.75 * canvas.height) * 100) * 10)), fades = life * 6 / 100 * 10
                return [(from..<(from + life), .zero, to, "\(base)\(paint(colors.sung, colors.flashOutline))\\alpha&H70&\(blur(1.5))\\t(\(blur(4)))\\t(\(fades),\(life),\\alpha&HFF&)")]
            }
        case .spiralVortexPeel:
            let radius = effect.value(.radius) * px, spin = effect.value(.angle)
            return letters { place, _, dice in
                let from = start + place * 40, angle = dice.between(60, 120), near = toward(angle, 0.6 * radius), far = toward(angle + 110, 1.2 * radius), paint = paint(colors.sung, colors.flashOutline)
                // A spiral in two straight ways.
                return [
                    (from..<(from + 240), .zero, near, "\(paint)\\alpha&H50&\(blur(1))\(turned(0))\\t(\(turned(spin / 2))\(size(88)))"),
                    ((from + 240)..<(from + 520), near, far, "\(paint)\\alpha&H70&\(blur(1.5))\(turned(spin / 2))\(size(88))\\t(\(turned(spin))\(size(50))\\alpha&HFF&)"),
                ]
            }
        case .mirrorFloorReflection:
            guard rows.count < 2, !stays.isEmpty else { return [] }
            // The feet of the letters meet, as in `reflection`.
            let row = across(rows.first ?? box), far = 0.58 * (row.upperBound - row.lowerBound) + effect.value(.offset) * px, away = isVertical ? CGPoint(x: -far, y: 0) : CGPoint(x: 0, y: far)
            let faint = String(format: "&H%02X&", Int((255 * (1 - effect.value(.opacity) / 100)).rounded())), bright = String(format: "&H%02X&", Int((255 * (1 - min(0.9, 1.5 * effect.value(.opacity) / 100))).rounded()))
            let first = start - stays.lowerBound, last = end - stays.lowerBound, middle = (first + last) / 20 * 10
            return [ghost(stays.lowerBound, stays.count, (away, away)) { life in
                "\\fad(150,150)\(base)\\frx180\\1c\(colors.next)\\3c\(colors.outline)\\shad0\\alpha\(faint)\(blur(1.5))"
                    + (first >= 0 && last <= life ? "\\t(\(first),\(middle),\\1c\(colors.sung)\\alpha\(bright)\(blur(4)))\\t(\(middle),\(last),\\alpha\(faint)\(blur(1.5)))" : "\\1c\(colors.sung)")
            }]
        case .echoStrobeTrail:
            return (1...max(1, Int(effect.value(.count)))).map { copy in
                let alpha = ["60", "88", "A8", "C0"][min(3, copy - 1)], rise = CGPoint(x: 0, y: -3 * px * Double(copy)), color = copy.isMultiple(of: 2) ? colors.flashOutline : colors.sung
                return ghost(start + copy * Int(effect.value(.stagger) / 10) * 10, 320, (.zero, isVertical ? CGPoint(x: -rise.y, y: 0) : rise)) { _ in
                    "\(base)\(paint(color, color, bord: 0.5 * px))\\alpha&H\(alpha)&\(blur(0.8))\(size(104 + 5 * Double(copy)))\\t(\(size(112 + 8 * Double(copy)))\\alpha&HFF&)"
                }
            }
        case .slingshotDipBurst:
            let dip = effect.value(.dip) * px, late = min(90, max(20, length / 30 * 10)), way = (CGPoint(x: 0, y: dip), CGPoint(x: 0, y: -1.2 * dip))
            return [ghost(start + late, 380, isVertical ? (CGPoint(x: -way.0.y, y: 0), CGPoint(x: -way.1.y, y: 0)) : way, isAbove: true) { life in
                "\(base)\(paint(colors.sung, colors.flashOutline))\\alpha&H20&\(size(100))\\t(0,\(life),0.7,\(size(effect.value(.burst)))\(blur(3)))\\t(\(life / 40 * 10),\(life),\\alpha&HFF&)"
            }]
        case .rotatingMergeBackground:
            let hit = start + min(200, max(40, length / 20 * 10)), from = max(stays.lowerBound, hit - 360), name = effect.option == .aroundZ ? nil : (effect.option == .aroundY) != isVertical ? "fry" : "frx"
            let (away, there) = name.map { ("\(base)\\\($0)360", "\\\($0)0") } ?? (turned(180), turned(0))
            return [ghost(from, hit - from, isAbove: true) { life in
                "\(away)\(paint(colors.sung, colors.outline))\(size(effect.value(.size)))\\alpha&HC0&\(blur(2))\\t(0,\(life),0.8,\(there)\(size(100))\\alpha&H20&\(blur(0)))"
            }]
        case .dropInCollisionExplode:
            let from = max(stays.lowerBound, start - 260), turn: Double = number.isMultiple(of: 2) ? 200 : -200
            let origin: CGPoint = switch effect.option {
            case .left: CGPoint(x: -min(0.6 * canvas.width, piece.center.x + fontSize), y: 0)
            case .right: CGPoint(x: min(0.6 * canvas.width, canvas.width - piece.center.x + fontSize), y: 0)
            case .bottom: CGPoint(x: 0, y: min(0.6 * canvas.height, canvas.height - piece.center.y + fontSize))
            default: CGPoint(x: 0, y: -min(0.6 * canvas.height, piece.center.y + fontSize))
            }
            // Back to where it came from, a little.
            let far = max(1, hypot(origin.x, origin.y)), leaves = CGPoint(x: origin.x / far * 60 * px, y: origin.y / far * 60 * px), rim = effect.color() ?? colors.flashOutline
            return [
                ghost(from, start - from, (origin, .zero), isAbove: true) { _ in "\(paint(colors.sung, rim))\(turned(turn))\(size(140))\\alpha&H50&\\t(1.4,\(turned(0))\(size(100))\\alpha&H00&)" },
                ghost(start + 20, 360, (.zero, leaves), isAbove: true) { _ in "\(paint(colors.sung, rim))\\alpha&H30&\(turned(0))\\t(\(turned(-0.6 * turn))\(size(70))\\alpha&HFF&)" },
            ]
        case .windSweptStardust:
            // A flare below the syllable.
            return [ghost(start, max(length, 250) + 150) { life in
                "\(base)\(paint(colors.flashOutline, effect.color() ?? colors.flashOutline))\\1a&H90&\\3a&H90&\(blur(3))\\t(0,\(life / 30 * 10),\\3a&H30&\(blur(7)))\\t(\(life / 30 * 10),\(life),\\alpha&HFF&\(blur(4)))"
            }]
        default: return []
        }
    }
}

extension KaraokeSignatureFXKind {
    /// Whether it draws copies of the text.
    var hasGhosts: Bool { category == .ghosts || self == .slingshotDipBurst || self == .rotatingMergeBackground || self == .dropInCollisionExplode || self == .windSweptStardust }
}
