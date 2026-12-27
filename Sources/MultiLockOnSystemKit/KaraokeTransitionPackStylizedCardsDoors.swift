import CoreGraphics
import Foundation

// MARK: - 20m What the stylized transitions share

/// The letters of a line for its title cards: in its own font and never in another one.
struct KaraokeTransitionLetters {
    /// Without the spaces.
    let all: [String]
    /// Nil for a line of more than one row, which has no room for a copy of all of it.
    let whole: String?
    /// Its first word, or its first letters when it has no spaces.
    let word: String
    let tags: String
    let scale: CGSize

    init(_ text: String, rows: Int, tags: String, scale: CGSize, escape: (String) -> String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        all = text.filter { !$0.isWhitespace }.map { escape(String($0)) }
        whole = rows < 2 && !text.isEmpty ? escape(text) : nil
        word = escape(String((text.split(whereSeparator: \.isWhitespace).first ?? "").prefix(text.contains(where: \.isWhitespace) ? 9 : 4)))
        (self.tags, self.scale) = (tags, scale)
    }

    /// Up to so many letters from all over the line, in their order.
    func picks(_ count: Int) -> [String] {
        guard all.count > count, count > 1 else { return Array(all.prefix(count)) }
        return (0..<count).map { all[$0 * (all.count - 1) / (count - 1)] }
    }
}

/// Original CC0 drawings in a box of 100 by 100. A drawing gets its real sides where it is drawn.
enum StylizedShape {
    typealias Icon = KaraokeIconArt
    typealias Contour = VectorOutline.Contour
    typealias Sung = SungShape

    /// Fills the box on both sides, so the width and the height of a drawing are exactly the ones that it is given.
    static func fill(_ contours: [Contour]) -> String {
        let outline = VectorOutline(contours: contours), box = outline.path.boundingBoxOfPath
        guard box.width > 0, box.height > 0 else { return IconicShape.tile }
        let moved = outline.map { CGPoint(x: ($0.x - box.midX) / box.width * 100, y: ($0.y - box.midY) / box.height * 100) }.rounded(within: 50)
        return KaraokeLineAnimator.fromCorner(moved.drawing)
    }

    static func box(_ x: Double, _ y: Double, _ wide: Double, _ high: Double, _ round: Double = 0, hole: Bool = false) -> Contour {
        Sung.box(x, y, wide, high, round, isHole: hole)
    }

    /// The hollow frame of a card or a door, `edge` thick.
    static func frame(_ wide: Double, _ high: Double, _ edge: Double, _ round: Double = 0) -> [Contour] {
        [box(0, 0, wide, high, round), box(0, 0, wide - 2 * edge, high - 2 * edge, max(0, round - edge), hole: true)]
    }

    /// The same on both sides: the body gets -1 and 1.
    static func both(_ body: (Double) -> [Contour]) -> [Contour] { body(-1) + body(1) }

    // Panels
    static let slant = "m 14 0 l 100 0 86 100 0 100"
    static let banner = fill([Icon.poly([(-96, -50), (100, -50), (92, 50), (-100, 50)])])
    static let grooves: String = {
        let rings: [Contour] = [100.0, 84, 68, 52].flatMap { Icon.ring($0, 3) }
        return fill(rings)
    }()
    static let gleam = fill([Icon.poly([(0, 0), (-16, -100), (16, -100)]), Icon.poly([(0, 0), (16, 100), (-16, 100)])])
    // Doors
    static let steelPlate: String = {
        let panes: [Contour] = both { x in [box(x * 24, -24, 38, 40, 4, hole: true), box(x * 24, 25, 38, 38, 4, hole: true)] }
        return fill([box(0, 0, 100, 100)] + panes)
    }()
    static let hazard: String = {
        let stripes: [Contour] = (0..<8).map { (place: Int) -> Contour in
            let y = Double(place) * 25
            return Icon.poly([(-50, y - 88), (50, y - 100), (50, y - 88), (-50, y - 76)])
        }
        return fill(stripes)
    }()
    static let timberRoom: String = {
        let bars: [Contour] = [box(0, -20, 100, 4), box(0, 24, 100, 4), box(-25, 2, 2.4, 40), box(0, 2, 2.4, 100), box(25, 2, 2.4, 40)]
        return fill(frame(100, 100, 5) + bars)
    }()
    static let nestedRoom: String = {
        let edges: [Contour] = both { x in [Icon.bar(x * 37, -37, x * 96, -96, 1.6), Icon.bar(x * 37, 37, x * 96, 96, 1.6)] }
        return fill(frame(200, 200, 7) + frame(76, 76, 3) + edges)
    }()
    static let doorFrame = fill([Icon.poly([(-50, 100), (-50, -100), (50, -100), (50, 100), (39, 100), (39, -88), (-39, -88), (-39, 100)])])
    static let plankLeaf = fill([box(0, 0, 78, 188), box(-13, 0, 2.4, 176, hole: true), box(13, 0, 2.4, 176, hole: true), box(28, 6, 6, 14, 3, hole: true)])
    static let panelLeaf: String = {
        let panes: [Contour] = both { x in
            [box(x * 17, -52, 26, 66, 3, hole: true), box(x * 17, -52, 20, 60, 2), box(x * 17, 34, 26, 66, 3, hole: true), box(x * 17, 34, 20, 60, 2)]
        }
        return fill([box(0, 0, 78, 188, 3)] + panes)
    }()
    static let quarter = "m 0 0 b 55 0 100 45 100 100 l 0 100"
    static let stoneCarving: String = {
        let stem: [Contour] = [box(0, 0, 4, 84), box(0, -30, 60, 3), box(0, 26, 60, 3)]
        let branches: [Contour] = both { x in
            [Icon.bar(0, -8, x * 34, -26, 2), Icon.bar(0, 8, x * 34, -4, 2), Icon.bar(0, 40, x * 28, 14, 2), Icon.disc(x * 34, -26, 5), Icon.disc(x * 34, -4, 4)]
        }
        return fill(frame(100, 100, 3) + stem + branches)
    }()
    static let eye: String = {
        let lid = Sung.soft([(-100, 0), (-54, -40), (0, -54), (54, -40), (100, 0), (54, 40), (0, 54), (-54, 40)])
        let opening = Sung.soft([(-80, 0), (-44, -28), (0, -38), (44, -28), (80, 0), (44, 28), (0, 38), (-44, 28)], isHole: true)
        let lashes: [Contour] = [-40.0, -20, 0, 20, 40].map { Icon.wedge(58, 84, 5, $0) }
        return fill([lid, opening, Icon.disc(0, 0, 28), Icon.disc(0, 0, 10, isHole: true)] + lashes)
    }()
    static let castle: String = {
        let towers: [Contour] = both { x in
            [box(x * 52, 26, 34, 70), Icon.poly([(x * 52 - 24, -8), (x * 52, -76), (x * 52 + 24, -8)]), box(x * 86, 34, 24, 54), Icon.poly([(x * 86 - 17, 8), (x * 86, -40), (x * 86 + 17, 8)])]
        }
        return fill([box(0, 60, 200, 34), box(0, 20, 60, 90), Icon.poly([(-38, -24), (0, -120), (38, -24)])] + towers)
    }()
    static let castleLights: String = {
        let windows: [Contour] = both { x in [box(x * 14, 34, 8, 16, 4), box(x * 52, 22, 8, 18, 4), box(x * 86, 34, 6, 14, 3)] }
        return fill([box(0, -4, 10, 22, 5)] + windows)
    }()
    static let shaft = "m 36 0 l 64 0 100 100 0 100"
    static let cloud = fill([Icon.oval(-50, 12, 52, 34, 0), Icon.oval(0, -14, 50, 46, 0), Icon.oval(48, 8, 54, 38, 0), Icon.oval(0, 26, 88, 24, 0)])
    static let strokes = [
        Sung.stroke([(-50, 10, 1), (-20, -14, 7), (12, 2, 5), (50, -18, 1)]), Sung.stroke([(-14, -50, 2), (10, -10, 8), (-8, 24, 5), (22, 50, 1)]),
        Sung.stroke([(-40, -30, 1), (0, -36, 6), (30, -4, 7), (-6, 40, 1)]), Sung.stroke([(-44, 0, 6), (-10, 6, 4), (20, -8, 7), (48, 14, 1)]),
    ].map { fill([$0]) }
    static let sprout = fill([Sung.stroke([(0, 100, 4), (-4, 40, 4), (0, 0, 3)]), Sung.soft([(0, 4), (-34, -26), (-78, -22), (-54, 12)]), Sung.soft([(0, 4), (30, -36), (76, -44), (58, 2)])])
    static let trunk = fill([Sung.stroke([(0, 100, 30), (-4, 40, 17), (4, -20, 13), (0, -100, 9)]), Sung.stroke([(2, 0, 9), (30, -40, 6), (56, -84, 2)]), Sung.stroke([(0, 14, 9), (-30, -24, 6), (-58, -62, 2)])])
    static let canopy = [fill([Icon.blob([100, 82, 98, 78, 96, 84, 100, 80, 94])]), fill([Icon.blob([88, 100, 80, 96, 78, 100, 84, 98])]), fill([Icon.blob([96, 80, 100, 86, 94, 76, 100, 82, 90, 78])])]
    // Cards
    static let sealFrame: String = {
        let ribs: [Contour] = both { x in [box(x * 62, 0, 6, 62), box(x * 83, -20, 22, 7), box(x * 83, 0, 22, 7), box(x * 83, 20, 22, 7)] }
        return fill(frame(220, 100, 7, 10) + frame(196, 78, 2.5, 5) + ribs)
    }()
    static let verdict = fill(Icon.ring(100, 20) + [Icon.star(5, 58, 25)])
    static let splat = fill([Icon.blob([100, 40, 84, 36, 96, 44, 72, 38, 100, 42, 80, 36])])
    /// A small face for a break in the program.
    static let wink = fill(Icon.ring(100, 9) + [Icon.disc(-36, -24, 13), box(36, -24, 34, 9, 4), Sung.stroke([(-46, 26, 4), (0, 58, 7), (46, 26, 4)])])
    /// The two sides of a tear, which fit into each other.
    private static let tear: [(Double, Double)] = [(66, 0), (56, 13), (64, 24), (50, 38), (58, 50), (42, 63), (50, 75), (36, 88), (34, 100)]
    static let tornLeft = fill([Icon.poly([(0, 0)] + tear + [(0, 100)])])
    static let tornRight = fill([Icon.poly([(100, 0)] + tear + [(100, 100)])])
    static let scallops: String = {
        let rounds: [Contour] = (0..<13).map { Icon.disc(Double($0) * 16 - 96, 5, 7) }
        return fill([box(0, 0, 200, 10)] + rounds)
    }()
}

extension KaraokeTransitionPack {
    /// So many times the height of the row, in the units that `at` has along it.
    func tall(_ share: Double) -> Double { share * h / w }

    /// A copy of letters in the font of the line. Sizes are shares of the size that its style has.
    func write(
        _ text: String, _ color: String, _ start: Double, _ end: Double, _ from: CGPoint, wide: Double, high: Double,
        to: CGPoint? = nil, turn: Double = 0, zoom: Double = 1, edge: String? = nil, border: Double = 0
    ) {
        guard let letters, !text.isEmpty, let (a, duration, forward) = clock(start, end) else { return }
        let first = max(0, a / 10), last = min(paint.durationMs, a + duration) / 10
        guard last > first, let ink = ASSExporter.assColorCode(fromHex: color), let rim = ASSExporter.assColorCode(fromHex: edge ?? color) else { return }
        func place(_ p: CGPoint) -> String { KaraokeShapePass.point(paint.turn?.column(p) ?? p) }
        func size(_ zoom: Double) -> String { "\\fscx\(KaraokeLineAnimator.pixels(100 * wide * zoom * letters.scale.width))\\fscy\(KaraokeLineAnimator.pixels(100 * high * zoom * letters.scale.height))" }
        let position = to.map { "\\move(\(place(forward ? from : $0)),\(place(forward ? $0 : from)))" } ?? "\\pos(\(place(from)))"
        let angle = "\\frz\(KaraokeLineAnimator.pixels(turn))", turned = paint.turn == nil ? angle : KaraokeQuarterTurn.first(angle)
        let change = zoom == 1 ? "" : "\\t(0,\((last - first) * 10),\(size(forward ? zoom : 1)))"
        let look = "\\1c\(ink)\\2c\(ink)\\3c\(rim)\\bord\(KaraokeLineAnimator.pixels(border * u))\\shad0"
        paint.events.append(.init(startCs: first, endCs: last, layer: paint.top, text: "{\\an5\(position)\(letters.tags)\(look)\(size(forward ? 1 : zoom))\(turned)\(change)}\(text)"))
    }

    /// Four thin bars around the row.
    func edges(_ color: String, _ start: Double, _ end: Double, wide: Double, high: Double, thick: Double) {
        for side in [-1.0, 1] {
            draw(tile, color, start, end, at(0, side * high / 2), w * wide, thick, fade: 0)
            draw(tile, color, start, end, at(side * wide / 2), thick, h * high, fade: 0)
        }
    }

    /// Two halves that cover the row and part from its middle.
    func halves(_ path: String, _ color: String, shut: Double, open: Double, wide: Double = 0.5, high: Double = 1, x: Double = 0.25, shakes: Double = 0, alpha: String = "00") {
        for side in [-1.0, 1] {
            let place = at(side * x)
            if shakes > 0 {
                for (number, jolt) in [shakes, -shakes, 0].enumerated() {
                    draw(path, color, shut * Double(number) / 3, shut * Double(number + 1) / 3, CGPoint(x: place.x, y: place.y + jolt * u), w * wide, h * high, alpha: alpha, fade: 0)
                }
            } else {
                draw(path, color, 0, shut, place, w * wide, h * high, alpha: alpha, fade: 0)
            }
            draw(path, color, shut, open, place, w * wide, h * high, to: at(side * (x + 0.5)), alpha: alpha, fade: 10, link: .joins)
        }
    }

    func stylizedCardsDoors() { if kind.group == .titleCards { titleCards() } else { doorsAndWorlds() } }

    // MARK: T61–T67, T89 and T94–T96

    private func titleCards() {
        typealias Art = StylizedShape
        let crimson = "#C3142D"
        switch kind {
        case .serifTitleCard:
            draw(tile, "#050507", 0, 0.62, mid, w, h, fade: 0)
            edges(white, 0.04, 0.62, wide: 0.97, high: 0.84, thick: 2 * u)
            draw(tile, white, 0.1, 0.62, at(0, 0.24), w * 0.34, 1.5 * u, fade: 0)
            guard let letters, let first = letters.all.first, let last = letters.all.last else { return }
            write(first, white, 0.06, 0.62, at(-0.46 + min(0.2, tall(0.36))), wide: 1.05, high: 2.1)
            write(last, white, 0.3, 0.62, at(0.46 - min(0.2, tall(0.36))), wide: 1.05, high: 2.1)
            if let whole = letters.whole { write(whole, white, 0.18, 0.62, at(0, -0.04), wide: 0.5, high: 0.78) }
        case .flashCardCuts:
            let cards = [crimson, "#0B0B10", white, crimson, "#0B0B10"]
            for i in 0..<5 {
                let t = Double(i) * 0.13, mark = i == 2 ? crimson : white, y = [0.16, -0.2, 0.04, 0.22, -0.1][i]
                draw(tile, cards[i], t, t + 0.13, mid, w, h, fade: 0)
                draw(tile, mark, t, t + 0.13, at([-0.24, 0.2, 0, 0.27, -0.16][i], y), w * [0.36, 0.22, 0.6, 0.16, 0.44][i], [3, 9, 2, 14, 3][i] * u, fade: 0)
                draw(i.isMultiple(of: 2) ? tile : dot, mark, t, t + 0.13, at([0.33, -0.36, -0.4, -0.2, 0.3][i], -y), h * 0.16, h * 0.16, fade: 0)
            }
        case .hugeLetters:
            guard let picks = letters?.picks(5), !picks.isEmpty else { return }
            let step = 0.74 / Double(picks.count), papers = [crimson, ink, gold, ink, blue]
            for (i, letter) in picks.enumerated() {
                let t = Double(i) * step, x = picks.count == 1 ? 0 : -0.38 + 0.76 * Double(i) / Double(picks.count - 1)
                draw(tile, papers[i], t, t + step, at(x), h * 1.42, h * 1.36, turn: i.isMultiple(of: 2) ? 4 : -4, fade: 0)
                write(letter, white, t, t + step, at(x, -0.03), wide: 3.2, high: 3.4, zoom: 0.93)
            }
        case .redSlabTitles:
            for i in 0..<3 {
                let t = Double(i) * 0.09, y = Double(i - 1) * 0.33, side = i.isMultiple(of: 2) ? -1.0 : 1, color = i == 1 ? "#96091D" : crimson
                draw(tile, color, t, t + 0.14, at(side * 1.3, y), w * 1.06, h * 0.36, to: at(0, y), fade: 0)
                draw(tile, color, t + 0.14, 0.62, at(0, y), w * 1.06, h * 0.36, fade: 0)
                draw(tile, color, 0.62, 0.95, at(0, y), w * 1.06, h * 0.36, to: at(-side * 1.3, y), fade: 0)
            }
            if let letters { write(letters.whole ?? letters.word, white, 0.33, 0.62, mid, wide: 1.12, high: 1.6, zoom: 0.93, edge: ink, border: 3) }
            for side in [-1.0, 1] { draw(IconicShape.streak, white, 0.32, 0.5, at(side * 0.2, side * 0.44), w * 0.6, 4 * u, to: at(side * 0.55, side * 0.44)) }
        case .jazzColorBlocks:
            let hues = ["#E0A030", "#1F7A80", "#C8452D", "#F0E2C0", "#26365E", "#D9682A", "#3C8C7A"], turns = [3, 0, 5, 1, 6, 2, 4], width = w / 6 / 0.86
            for i in 0..<7 {
                let x = Double(i - 3) / 6, leaves = 0.44 + 0.08 * Double(turns[i]), t = Double(i) * 0.045
                draw(Art.slant, hues[i], t, leaves, at(x), width, h, fade: 0)
                let motif = [dot, KaraokeHandoffShape.diamond, tile, KaraokeHandoffShape.star4][i % 4]
                draw(motif, i == 3 ? "#26365E" : "#F0E2C0", t + 0.05, leaves, at(x, i.isMultiple(of: 2) ? 0.2 : -0.18), h * (i % 4 == 2 ? 0.08 : 0.26), h * (i % 4 == 2 ? 0.52 : 0.26), turn: i % 4 == 2 ? -14 : 0, fade: 0)
            }
        case .recordScratch:
            let s = h * 1.42
            behind {
                draw(dot, "#14151D", 0, 0.92, mid, s, s)
                draw(Art.grooves, "#454A60", 0, 0.92, mid, s * 0.94, s * 0.94)
                for (from, to, a, b) in [(0.0, 0.34, 0.0, -150.0), (0.34, 0.52, -150, 30), (0.52, 0.6, 30, 30), (0.6, 0.92, 30, -170)] {
                    draw(Art.gleam, white, from, to, mid, s * 0.3, s * 0.9, turn: a, spin: b, alpha: "78", fade: 0)
                }
                draw(dot, red, 0, 0.92, mid, s * 0.34, s * 0.34)
                draw(dot, white, 0, 0.92, mid, s * 0.05, s * 0.05)
            }
            for i in 0..<5 {
                let y = Double(i - 2) * 0.17
                draw(IconicShape.streak, i.isMultiple(of: 2) ? gold : cyan, 0.34, 0.54, at(0.38 - sample(i, 0, 0.1), y), w * 0.2, 3 * u, to: at(-0.2 - sample(i, 0, 0.14), y), turn: 180, alpha: "20")
            }
        case .freezeNameCard:
            draw(tile, white, 0.12, 0.2, mid, w, h, alpha: "58", fade: 0)
            edges(white, 0.16, 0.9, wide: 1, high: 1, thick: 5 * u)
            let rest = at(0.22, 0.42), side = min(w * 0.54, h * 3)
            for (color, shift, high) in [(ink, 5.0, 0.42), (gold, -3, 0.42), (crimson, 0, 0.36)] {
                func moved(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + shift * u, y: p.y + shift * u) }
                draw(Art.banner, color, 0.26, 0.38, moved(at(1.1, 0.3)), side, h * high, to: moved(rest), turn: 5, fade: 0)
                draw(Art.banner, color, 0.38, 0.82, moved(rest), side, h * high, turn: 5, fade: 0)
                draw(Art.banner, color, 0.82, 1, moved(rest), side, h * high, to: moved(at(1.1, 0.3)), turn: 5, link: .joins)
            }
            if let letters { write(letters.word, white, 0.38, 0.82, rest, wide: 0.6, high: 0.6, turn: 5) }
        case .daysLeft:
            draw(tile, "#0E0F16", 0, 0.68, mid, w, h, fade: 0)
            for side in [-1.0, 1] {
                for i in 0..<3 { draw(tile, i == 1 ? white : crimson, 0.02, 0.68, at(side * 0.33, Double(i - 1) * 0.2), w * [0.22, 0.28, 0.22][i], h * 0.07, fade: 0) }
            }
            draw(tile, "#F3EAD2", 0, 0.68, mid, h * 1.18, h * 0.9, fade: 0)
            for i in 0..<3 {
                let number = SungShape.number(3 - i, digits: 2), size = 68 * h / number.height, t = Double(i) * 0.68 / 3
                draw(number.path, crimson, t, t + 0.68 / 3, at(0, -0.01), size, size, fade: 0)
                // The upper half falls over the lower one.
                draw(tile, "#D9CDB0", t, t + 0.06, at(0, -0.225), h * 1.18, h * 0.45, fade: 0, reshape: (h * 1.18, h * 0.02))
            }
            draw(tile, "#0E0F16", 0, 0.68, mid, h * 1.18, 2.5 * u, fade: 0)
        case .todaysResult:
            let wide = min(w * 0.96, h * 2.3)
            for (path, width, high) in [(Art.sealFrame, wide, h * 1.02), (Art.verdict, h * 0.58, h * 0.58)] {
                draw(path, crimson, 0, 0.3, at(0, -0.1), width * 2.5, high * 2.5, to: mid, turn: -13, spin: -6, zoom: 0.4, link: .goesOn)
                draw(path, crimson, 0.3, 0.74, mid, width, high, turn: -6, fade: 0)
                draw(path, crimson, 0.74, 1, mid, width, high, turn: -6, zoom: 1.04, link: .joins)
            }
            draw(ring, crimson, 0.3, 0.6, mid, h * 0.8, h * 0.8, zoom: 2.2, alpha: "50")
            for i in 0..<10 {
                let angle = (Double(i) * 36 + sample(i, -12, 12)) * .pi / 180, r = sample(i, 0.55, 0.85), size = h * sample(i, 0.07, 0.16)
                draw(Art.splat, crimson, 0.3, 0.72, at(cos(angle) * wide / w * 0.42, sin(angle) * 0.36), size, size, to: at(cos(angle) * wide / w * r, sin(angle) * r * 0.9), turn: Double(i) * 40)
            }
        case .pleaseStandBy:
            let bars = ["#D8D8D2", "#D9C93A", "#3FC4C8", "#46B44C", "#C64BB4", "#CB3A32", "#2F45B8"]
            for i in 0..<7 {
                draw(tile, bars[i], 0, 0.6, at((Double(i) - 3) / 7, -0.11), w / 7 + u, h * 0.78, fade: 0)
                draw(tile, i.isMultiple(of: 2) ? "#101116" : bars[6 - i], 0, 0.6, at((Double(i) - 3) / 7, 0.39), w / 7 + u, h * 0.23, fade: 0)
            }
            draw(dot, "#101116", 0, 0.6, mid, h * 0.94, h * 0.94, fade: 0)
            draw(Art.wink, white, 0, 0.6, mid, h * 0.82, h * 0.82, fade: 0)
            for i in 0..<2 { draw(tile, white, Double(i) * 0.3, Double(i) * 0.3 + 0.3, at(0, -0.46), w, h * 0.06, to: at(0, 0.46), alpha: "90", fade: 0) }
        case .wrongShow:
            let pastel = "#FFC4DE", trim = "#FFF1FA"
            draw(tile, pastel, 0, 0.4, mid, w, h, fade: 0)
            for side in [-1.0, 1] { draw(Art.scallops, trim, 0, 0.4, at(0, side * 0.42), w, h * 0.16, turn: side > 0 ? 180 : 0, fade: 0) }
            for i in 0..<7 {
                let x = (Double(i) - 3) / 7.4, art = [SungShape.heart, SungShape.star, SungShape.sparkle][i % 3], size = h * 0.3 * 100 / max(art.width, art.height)
                draw(art.path, ["#FF6FA8", "#8FD8FF", "#FFE07A"][i % 3], Double(i) * 0.02, 0.4, at(x, i.isMultiple(of: 2) ? -0.06 : 0.08), size, size, turn: -16, spin: 16, zoom: 1.12, fade: 0)
            }
            for (path, side) in [(Art.tornLeft, -1.0), (Art.tornRight, 1)] {
                // Both sides keep their place until they are apart. One has 66 of 100 units of the ribbon, and so has the other one.
                draw(path, pastel, 0.4, 0.52, at(side * 0.17), w * 0.66, h, to: at(side * 0.2, side * 0.04), fade: 0)
                draw(path, pastel, 0.52, 0.96, at(side * 0.2, side * 0.04), w * 0.66, h, to: at(side * 0.86, side * 0.6), spin: -side * 9, link: .joins)
            }
            sparks(9, at: mid, start: 0.42, end: 0.8, color: "#FFE07A", reach: 0.8)
        default: break
        }
    }

    // MARK: T68–T78

    private func doorsAndWorlds() {
        typealias Art = StylizedShape
        switch kind {
        case .steelDoorSlam:
            halves(tile, "#46586B", shut: 0.3, open: 0.9, shakes: 2.4)
            halves(Art.steelPlate, "#8CA0B4", shut: 0.3, open: 0.9, wide: 0.47, high: 0.94, shakes: 2.4)
            halves(Art.hazard, gold, shut: 0.3, open: 0.9, wide: 0.02, high: 1, x: 0.014, shakes: 2.4)
            draw(tile, white, 0.24, 0.44, mid, 5 * u, h * 1.04, alpha: "20", blur: 2)
            for side in [-1.0, 1] { sparks(6, at: at(0, side * 0.44), start: 0.26, end: 0.62, color: gold, reach: 0.5) }
        case .shiftingCastleRooms:
            for i in 0..<4 {
                let x = (Double(i) - 1.5) / 4, t = Double(i) * 0.05, side = i.isMultiple(of: 2) ? -1.0 : 1, opens = 0.48 + Double(i) * 0.05
                for (path, color) in [(tile, i.isMultiple(of: 2) ? "#F0DDB0" : "#E6CB92"), (Art.timberRoom, "#5B3A22")] {
                    draw(path, color, t, t + 0.2, at(x, side * 1.15), w / 4 + u, h, to: at(x), turn: side * 90, spin: 0, fade: 0)
                    draw(path, color, t + 0.2, opens, at(x), w / 4 + u, h, fade: 0)
                    draw(path, color, opens, opens + 0.32, at(x), w / 4 + u, h, to: at(x, side * 0.12), fade: 0, flip: side * 88)
                }
            }
            draw(dot, gold, 0.4, 0.9, mid, h * 0.5, h * 0.5, zoom: 2.4, alpha: "A0", blur: 6)
        case .endlessTatamiRooms:
            behind { draw(tile, "#77803F", 0, 0.86, mid, w, h, alpha: "38", blur: 2) }
            for i in 0..<6 {
                let t = Double(i) * 0.11
                draw(Art.nestedRoom, i.isMultiple(of: 2) ? "#3C2A1C" : "#C8B26A", t, t + 0.45, mid, w * 0.12, h * 0.12, zoom: 11, alpha: "10", fade: 0)
            }
        case .doorInTheRuins:
            let wide = h * 0.62, high = h * 1.14, night = "#25245E"
            behind {
                draw(dot, "#6A5BD6", 0, 0.95, mid, h * 1.3, h * 1.3, zoom: 1.5, alpha: "70", blur: 8)
                draw(tile, night, 0, 0.95, at(0, 0.03), wide * 0.8, high * 0.92)
                for i in 0..<7 { loose { draw(glint, i % 3 == 0 ? gold : white, 0, 0.95, at(tall(sample(i, -0.2, 0.2)), sample(i + 20, -0.42, 0.4)), 8 * u, 8 * u, spin: 60) } }
                draw(Art.doorFrame, "#75593E", 0, 0.95, mid, wide, high)
                draw(Art.plankLeaf, "#9A7B57", 0, 0.16, at(0, 0.03), wide * 0.78, high * 0.92, fade: 0)
                draw(Art.plankLeaf, "#9A7B57", 0.16, 0.42, at(0, 0.03), wide * 0.78, high * 0.92, fade: 0, pivot: at(-tall(0.24), 0.03), flip: 84)
            }
            for i in 0..<12 {
                let side = i.isMultiple(of: 2) ? -1.0 : 1, y = sample(i, 0.3, 0.52) * (i % 4 < 2 ? 1 : -1), size = sample(i, 6, 13) * u
                loose { draw(glint, [white, "#C9C2FF", gold][i % 3], 0.34 + Double(i) * 0.02, 0.96, at(side * 0.02, y * 0.6), size, size, to: at(side * sample(i + 30, 0.12, 0.5), y), spin: 90) }
            }
        case .fourColorDoorDial:
            let hues = ["#D8434E", "#2F74D0", "#E9A92E", "#2C9A6B"], s = h * 0.9
            let place = CGPoint(x: mid.x + s / 4, y: mid.y - s / 4)
            for click in 0..<4 {
                let t = Double(click) * 0.16, ends = click == 3 ? 0.66 : t + 0.16
                draw(tile, hues[click], t, ends, mid, w, h, fade: 0)
                draw(dot, white, t, ends, mid, s * 1.1, s * 1.1, fade: 0)
                // A quick turn, and a rest until the next click.
                for (from, to, a, b) in [(t, t + 0.09, 90 * Double(click), 90 * Double(click + 1)), (t + 0.09, ends, 90 * Double(click + 1), 90 * Double(click + 1))] {
                    for q in 0..<4 { draw(Art.quarter, hues[q], from, to, place, s / 2, s / 2, turn: a - 90 * Double(q), spin: b - 90 * Double(q), fade: 0, pivot: mid) }
                    draw(dot, white, from, to, mid, s * 0.18, s * 0.18, fade: 0)
                    draw(KaraokeHandoffShape.centeredWedge, ink, from, to, at(0, -0.42), h * 0.17, h * 0.17, turn: 180, fade: 0)
                }
            }
            for side in [-1.0, 1] { draw(tile, hues[3], 0.66, 0.95, at(side * 0.25), w * 0.5, h, to: at(side * 0.75), fade: 10, link: .joins) }
            draw(dot, white, 0.66, 0.84, mid, s * 1.1, s * 1.1, zoom: 0.06, fade: 0)
            for q in 0..<4 { draw(Art.quarter, hues[q], 0.66, 0.84, place, s / 2, s / 2, to: mid, turn: -90 * Double(q), spin: 180 - 90 * Double(q), zoom: 0.06, fade: 0, pivot: mid) }
        case .pinkDoor:
            let wide = h * 0.62, high = h * 1.12, x = -0.5 - tall(0.1), hinge = CGPoint(x: at(x).x - wide * 0.39, y: mid.y)
            behind {
                draw(tile, "#FFF7E2", 0, 0.95, at(x, 0.03), wide * 0.8, high * 0.92)
                draw(dot, "#FFF7E2", 0, 0.95, at(x), h * 1.1, h * 1.3, alpha: "90", blur: 8)
                draw(Art.doorFrame, "#C93F7C", 0, 0.95, at(x), wide, high)
                draw(Art.panelLeaf, "#FF86B8", 0, 0.12, at(x, 0.03), wide * 0.78, high * 0.92, fade: 0)
                draw(Art.panelLeaf, "#FF86B8", 0.12, 0.34, at(x, 0.03), wide * 0.78, high * 0.92, fade: 0, pivot: hinge, flip: 78)
                draw(dot, gold, 0, 0.12, CGPoint(x: at(x).x + wide * 0.28, y: mid.y), 7 * u, 7 * u, fade: 0)
            }
            for i in 0..<6 { draw(SungShape.heart.path, pink, 0.3 + Double(i) * 0.05, 0.95, at(x + tall(0.3), sample(i, -0.3, 0.3)), 6 * u, 6 * u, to: at(sample(i, -0.42, 0.1), sample(i + 9, -0.62, -0.38)), spin: 40, alpha: "20") }
        case .truthGate:
            behind { draw(tile, "#FBF6EA", 0, 0.95, mid, w * 0.98, h * 0.96, alpha: "60", blur: 6) }
            halves(tile, "#77726A", shut: 0.34, open: 0.95)
            halves(Art.stoneCarving, "#3F3B36", shut: 0.34, open: 0.95, wide: 0.46, high: 0.92)
            draw(dot, "#77726A", 0, 0.32, mid, h * 0.98, h * 0.66)
            draw(Art.eye, "#FBF6EA", 0, 0.32, mid, h * 0.86, h * 0.54)
            for i in 0..<6 {
                let side = i.isMultiple(of: 2) ? -1.0 : 1, y = Double(i / 2 - 1) * 0.3, art = SungShape.hands[i % 3], size = h * 0.44 * 100 / max(art.width, art.height)
                draw(art.path, "#17131C", 0.34 + Double(i) * 0.015, 0.84, at(side * tall(0.06), y), size, size, to: at(side * tall(0.62), y * 1.2), turn: -side * 82, zoom: 1.12, alpha: "18")
            }
        case .upsideDownCastle:
            let up = skyHop < 0 ? -1.0 : 1, upright = up > 0 ? 180.0 : 0, long = min(w * 0.6, h * 2.6)
            behind {
                for i in 0..<5 {
                    let x = Double(i - 2) * 0.17
                    draw(Art.shaft, i.isMultiple(of: 2) ? "#FFD978" : "#FFF0B8", 0.08 + Double(i) * 0.05, 0.95, at(x * 0.6, -0.5 * up), w * 0.09, h * 1.5, to: at(x, 0.02), turn: upright - 180 + Double(i - 2) * 7, zoom: 1.25, alpha: "88", blur: 4)
                }
            }
            for (path, color, inset) in [(Art.castle, "#3B2F66", 1.0), (Art.castleLights, "#FFD978", 0.9)] {
                let y = inset == 1 ? -0.92 : -0.87
                draw(path, color, 0, 0.5, at(0, y * up), long * inset, h * (inset == 1 ? 0.95 : 0.34), turn: upright - 6, spin: upright, link: .goesOn)
                draw(path, color, 0.5, 1, at(0, y * up), long * inset, h * (inset == 1 ? 0.95 : 0.34), turn: upright, spin: upright + 5, fade: 90, link: .joins)
            }
            for i in 0..<10 { loose { draw(glint, gold, 0.25 + Double(i) * 0.04, 0.98, at(sample(i, -0.42, 0.42), -0.55 * up), 8 * u, 8 * u, to: at(sample(i + 12, -0.46, 0.46), 0.42 * up), spin: 80) } }
        case .sunbeamInTheRain:
            let up = skyHop < 0 ? -1.0 : 1
            behind {
                for (wide, alpha) in [(0.42, "A0"), (0.24, "78")] {
                    draw(Art.shaft, "#FFD36B", 0.28, 0.95, at(-tall(0.3), -0.42 * up), w * wide, h * 1.9, to: at(0, -0.1 * up), turn: up > 0 ? 8 : 188, zoom: 1.3, alpha: alpha, blur: 5)
                }
            }
            for i in 0..<20 {
                let t = Double(i % 5) * 0.09, x = (Double(i) + 0.5) / 20 - 0.5, away = x < 0 ? -0.1 : 0.1
                draw(tile, i.isMultiple(of: 3) ? white : "#A9C4DE", t, t + 0.36, at(x + 0.04, -0.75), 2 * u, h * 0.34, to: at(x + away * (t + 0.2), 0.62), turn: -9, alpha: "30")
            }
            for i in 0..<6 {
                let side = i < 3 ? -1.0 : 1, x = side * (0.06 + Double(i % 3) * 0.15)
                draw(Art.cloud, i % 3 == 1 ? "#C6D3E2" : "#E9EFF6", 0, 0.92, at(x, -0.46 * up), w * 0.24, h * 0.46, to: at(x + side * 0.24, -0.62 * up), alpha: "28", blur: 2)
            }
        case .nameReturn:
            behind {
                draw(tile, "#F4E7C6", 0, 0.62, mid, w * 0.94, h * 0.86)
                for side in [-1.0, 1] {
                    draw(IconicShape.barrel, "#A9824E", 0, 0.62, at(side * 0.48), h * 1.02, h * 0.16, turn: 90)
                }
                draw(tile, "#D8C08C", 0, 0.62, at(0, 0.34), w * 0.84, 1.5 * u)
                draw(tile, "#D8C08C", 0, 0.62, at(0, -0.34), w * 0.84, 1.5 * u)
            }
            // As many strokes as there is room for, so they never run into each other.
            let count = min(14, max(4, Int(w / h / 0.4)))
            for i in 0..<count {
                let x = (Double(i) + 0.5) / Double(count) - 0.5, t = 0.16 + Double(i) * 0.26 / Double(count), size = h * sample(i, 0.26, 0.34), path = Art.strokes[i % 4]
                draw(path, "#211A24", 0, t, at(x * 0.86), size, size * 0.8, fade: 0)
                let lift = at(x * 0.94 + sample(i, -0.04, 0.04), -sample(i + 20, 0.62, 0.92))
                draw(path, "#211A24", t, 0.52, at(x * 0.86), size, size * 0.8, to: lift, spin: sample(i, -130, 130), zoom: 0.8, fade: 0)
                draw(path, "#211A24", 0.52, 0.84, lift, size * 0.8, size * 0.64, to: at(x, 0.04), turn: sample(i, -130, 130), spin: 0, zoom: 0.55, fade: 60, link: .joins)
            }
        case .treeOvernight:
            let greens = ["#2F7D3C", "#4FA64A", "#86C55A"]
            behind {
                draw(Art.sprout, "#6CC24A", 0, 0.16, at(0, 0.44), h * 0.08, h * 0.1, to: at(0, 0.3), fade: 0, reshape: (h * 0.4, h * 0.42))
                draw(Art.trunk, "#7A5636", 0.12, 0.34, at(0, 0.44), h * 0.1, h * 0.12, to: at(0, 0.06), fade: 0, reshape: (h * 0.62, h * 0.98))
                draw(Art.trunk, "#7A5636", 0.34, 0.95, at(0, 0.06), h * 0.62, h * 0.98, fade: 0)
                for i in 0..<9 {
                    let place = [0, -1, 1, -2, 2, -3, 3, -4, 4][i], x = Double(place) * 0.105, y = -0.14 - 0.1 * cos(Double(place) * 0.9), size = h * (0.86 - 0.07 * Double(abs(place)))
                    let t = 0.2 + Double(abs(place)) * 0.03
                    draw(Art.canopy[i % 3], greens[i % 3], t, 0.95, at(x * 0.3, 0.1), size * 0.22, size * 0.2, to: at(x, y), spin: place > 0 ? -14 : 14, zoom: 5.4, alpha: "18", fade: 90)
                }
            }
            for i in 0..<9 { loose { draw(KaraokeHandoffShape.centeredPetal, greens[i % 3], 0.42 + Double(i) * 0.03, 1, at(sample(i, -0.4, 0.4), -0.42), 7 * u, 12 * u, to: at(sample(i + 10, -0.46, 0.46), 0.5), turn: 20, spin: 260) } }
        default: break
        }
    }
}
