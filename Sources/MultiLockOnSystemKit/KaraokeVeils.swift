import CoreGraphics
import Foundation

// MARK: - 19i What hides a text on its way

extension KaraokeLineAnimator {
    /// The copies of a text while it comes in or goes out, from the lowest up. One, for most ways.
    func copies(_ veils: [Veil], look: Look) -> [Stroke] {
        if look.colors != nil, let cel = veils.first(where: { $0.kind == .cels }) {
            let ink = Stroke(paint: .solid("&H342222&"), tags: "\\shad0\\1a&HFF&", slide: cel.open.map { fontSize * 0.45 * ($0 - 1) })
            let shade = Stroke(paint: .solid("&H814338&"), tags: "\\shad0", slide: cel.open.map { fontSize * min(0.55, 1 - $0) })
            return [shade, ink, .usual]
        }
        guard look.colors != nil, let veil = veils.first(where: { $0.kind == .light || $0.isGhost }) else {
            // The glow of a line that is mostly dark would give it away.
            return veils.contains { $0.kind == .light } ? [Stroke(clip: { _ in Stroke.Clip(along: veils.first { $0.kind == .light }.map(light)) })] : [.usual]
        }
        switch veil.kind {
        case .ghosts(let reach):
            func ghost(_ color: String, _ side: Double) -> Stroke { Stroke(paint: .solid(color), tags: "\\shad0", slide: veil.open.map { reach * side * (1 - $0) }) }
            return [ghost("&HFFFF00&", -1), ghost("&HFF00FF&", 1), .usual]
        default:
            // Faint first, and as clear as the window once that has passed.
            let length = veil.window.count, part = length * 3 / 100 * 10
            let dim = veil.isArrival ? "\\alpha&HFF&\\t(0,\(part),\\alpha&HA0&)" : "\\alpha&HA0&\\t(\(length - part),\(length),\\alpha&HFF&)"
            return [Stroke(tags: dim), Stroke(clip: { _ in Stroke.Clip(along: light(veil)) })]
        }
    }

    /// The edges of the window: over the line in most of the time, and then as wide as the line. Going out, it is the other way round.
    private func light(_ veil: Veil) -> (from: KaraokeTrack, to: KaraokeTrack) {
        let side = along(veil.frame), length = side.upperBound - side.lowerBound, width = max(0.2 * length, 1.5 * fontSize)
        let (start, end) = (veil.window.lowerBound, veil.window.upperBound), pass = veil.window.count * 7 / 100 * 10
        let (low, high) = (side.lowerBound, side.upperBound)
        return veil.isArrival
            ? (KaraokeTrack([(start, low - width), (start + pass, high - width), (end, low)]), KaraokeTrack([(start, low), (start + pass, high), (end, high)]))
            : (KaraokeTrack([(start, low), (end - pass, low), (end, high)]), KaraokeTrack([(start, high), (end - pass, low + width), (end, high + width)]))
    }

    /// How far a band jumps or drifts, on top of everything else. A jump is where the next event starts, so nothing moves in between.
    func shift(_ shot: Shot, adding slide: KaraokeTrack?) -> KaraokeTrack? {
        guard let band = shot.band, band.across != nil else { return slide }
        let third = min(2, Int(band.share * 3))
        var own: KaraokeTrack?
        for veil in shot.veils {
            switch veil.kind {
            case .tear(let reach):
                let steps = max(1, min(4, veil.window.count / 30)), step = min(steps - 1, (shot.window.lowerBound - veil.window.lowerBound) * steps / max(1, veil.window.count))
                own = .constant(reach * [1, -1, 1][third] * [1, -0.7, 0.9, -1][veil.isArrival ? steps - 1 - step : step])
            case .slices(let count, let reach, _): own = veil.open.map { reach * Veil.side(band.share, of: count) * (1 - $0) }
            case .drift(let px): own = veil.open.map { (veil.isArrival ? 1 : -1) * [14.0, -9, 6][third] * px * (1 - $0) }
            default: break
            }
        }
        guard let own else { return slide }
        return slide?.merged(with: own, +) ?? own
    }

    /// 19n: how far a band rises from its row, on top of everything else.
    func lift(_ shot: Shot, adding hop: KaraokeTrack?) -> KaraokeTrack? {
        guard let band = shot.band, band.across != nil else { return hop }
        for veil in shot.veils {
            guard case .slices(let count, _, let rise) = veil.kind else { continue }
            // In a column, the first band is the one on the left.
            let own = veil.open.map { (isVertical ? -rise : rise) * Veil.side(band.share, of: count) * (1 - $0) }
            return hop?.merged(with: own, +) ?? own
        }
        return hop
    }

    /// `\iclip` for a text whose middle is hidden: it opens from both ends, or a hole in it grows. Nil when something else hides a part
    /// of it too, because an event has one clip. It then opens from the middle instead.
    func hole(_ shot: Shot) -> (first: String, changes: [(start: Int, end: Int, accel: Double, tag: String)])? {
        guard shot.veils.count == 1, let veil = shot.veils.first, veil.kind == .hole, shot.band?.across == nil, shot.band?.along == nil, shot.stroke.clip == nil, !usesClips else { return nil }
        let side = along(veil.frame), high = across(veil.frame), half = (side.upperBound - side.lowerBound) / 2
        func tag(_ open: Double) -> String {
            let (from, to) = (Int((side.lowerBound + half * open).rounded()), Int((side.upperBound - half * open).rounded())), (low, high) = (Int(high.lowerBound.rounded()), Int(high.upperBound.rounded()))
            return isVertical ? "\\iclip(\(low),\(from),\(high),\(to))" : "\\iclip(\(from),\(low),\(to),\(high))"
        }
        return (tag(veil.open.value(at: shot.window.lowerBound)), veil.open.changes(in: shot.window).map { ($0.start, $0.end, $0.accel, tag($0.to)) })
    }

    /// Where a text can be seen because of a veil: along the direction of reading, and across it. Nil for one that does not do that,
    /// or not with a rectangle.
    func opening(of veil: Veil) -> (along: (from: KaraokeTrack, to: KaraokeTrack)?, across: (from: KaraokeTrack, to: KaraokeTrack)?) {
        func edge(_ side: ClosedRange<Double>, isFromStart: Bool) -> (from: KaraokeTrack, to: KaraokeTrack) {
            let length = side.upperBound - side.lowerBound
            return isFromStart ? (.constant(side.lowerBound), veil.open.map { side.lowerBound + length * $0 }) : (veil.open.map { side.upperBound - length * $0 }, .constant(side.upperBound))
        }
        func middle(_ side: ClosedRange<Double>) -> (from: KaraokeTrack, to: KaraokeTrack) {
            let half = (side.upperBound - side.lowerBound) / 2
            return (veil.open.map { side.lowerBound + half * (1 - $0) }, veil.open.map { side.upperBound - half * (1 - $0) })
        }
        let own = (along: along(veil.frame), across: across(veil.frame))
        switch veil.kind {
        case .preview:
            let left = own.along.lowerBound, width = own.along.upperBound - left
            let from = veil.open.map { left + width * [0, 0.54, 0.27, 0][Int($0)] }
            let to = veil.open.map { left + width * [0.46, 1, 0.73, 1][Int($0)] }
            return ((from, to), nil)
        case .fromBaseline: return (nil, edge(own.across, isFromStart: isVertical))
        case .edge(let direction):
            let isStart = direction == .left || direction == .up, isUsual = direction == .left || direction == .right
            // A side that nobody chose is the one of reading. A column also goes down then.
            return isUsual || isVertical ? (edge(own.along, isFromStart: isStart), nil) : (nil, edge(own.across, isFromStart: isStart))
        case .split(let isAcross): return isAcross ? (nil, middle(own.across)) : (middle(own.along), nil)
        case .hole: return (middle(own.along), nil)
        case .box: return (middle(own.along), middle(own.across))
        default: return (nil, nil)
        }
    }

    /// How far the slats of a veil are closed, and to which of their edges: 0 for the first one, and 1 for the last.
    func slats(_ shot: Shot) -> (shut: KaraokeTrack, edge: Double)? {
        for veil in shot.veils {
            if case .slats(_, let fromMiddle) = veil.kind { return (veil.open.map { 1 - $0 }, fromMiddle ? 0.5 : veil.isArrival ? 0 : 1) }
        }
        return nil
    }

    // MARK: Shapes

    /// `\clip(m …)` of a shape that no rectangle has. A player cannot change one over time, so each event has its own.
    /// - Parameter limits: What else the event may show: along the direction of reading, and across it.
    func outline(_ shot: Shot, along limitAlong: ClosedRange<Double>, across limitAcross: ClosedRange<Double>) -> String? {
        guard let veil = shot.veils.first(where: \.hasOutline) else { return nil }
        let open = veil.open.value(at: (shot.window.lowerBound + shot.window.upperBound) / 2), own = (along: along(veil.frame), across: across(veil.frame))
        // Along the direction of reading, and across it.
        var shape: [CGPoint]
        switch veil.kind {
        case .circle:
            let middle = CGPoint(x: (own.along.lowerBound + own.along.upperBound) / 2, y: (own.across.lowerBound + own.across.upperBound) / 2)
            let radius = open * hypot(own.along.upperBound - middle.x, own.across.upperBound - middle.y)
            shape = (0..<40).map { CGPoint(x: middle.x + radius * cos(Double($0) * .pi / 20), y: middle.y + radius * sin(Double($0) * .pi / 20)) }
        case .slash(let slope, let isMirrored):
            // The first row of the text is reached first.
            let height = own.across.upperBound - own.across.lowerBound, length = own.along.upperBound - own.along.lowerBound, reach = open * (length + slope * height)
            func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: isMirrored ? own.along.upperBound - x : own.along.lowerBound + x, y: own.across.lowerBound + y) }
            // Going out, the edge comes from the other side, and what is behind it is gone.
            shape = veil.isArrival ? [point(-slope * height, 0), point(reach, 0), point(reach - slope * height, height), point(-slope * height, height)]
                : [point(length + slope * height, 0), point(length + slope * height - reach, 0), point(length - reach, height), point(length + slope * height, height)]
        default: return nil
        }
        shape = Self.cut(shape, along: limitAlong, across: limitAcross)
        guard shape.count > 2 else { return "\\clip(0,0,0,0)" }
        let points = shape.map { isVertical ? "\(Int($0.y.rounded())) \(Int($0.x.rounded()))" : "\(Int($0.x.rounded())) \(Int($0.y.rounded()))" }
        return "\\clip(m \(points[0]) l \(points.dropFirst().joined(separator: " ")))"
    }

    /// The part of a shape without dents that is in a rectangle (Sutherland and Hodgman).
    static func cut(_ shape: [CGPoint], along: ClosedRange<Double>, across: ClosedRange<Double>) -> [CGPoint] {
        /// How far a point is on the right side of an edge.
        let edges: [(CGPoint) -> Double] = [{ $0.x - along.lowerBound }, { along.upperBound - $0.x }, { $0.y - across.lowerBound }, { across.upperBound - $0.y }]
        return edges.reduce(shape) { shape, inside in
            shape.indices.flatMap { place -> [CGPoint] in
                let (from, to) = (shape[place], shape[(place + 1) % shape.count]), (a, b) = (inside(from), inside(to))
                let crossing = CGPoint(x: from.x + (to.x - from.x) * a / (a - b), y: from.y + (to.y - from.y) * a / (a - b))
                return a >= 0 ? (b >= 0 ? [to] : [crossing]) : b >= 0 ? [crossing, to] : []
            }
        }
    }
}

extension KaraokeLineAnimator.Veil {
    /// 19n: from 1 for the first piece of a row to -1 for the last one.
    static func side(_ share: Double, of count: Int) -> Double { count > 1 ? 1 - 2 * Double(min(count - 1, max(0, Int(share * Double(count))))) / Double(count - 1) : 0 }

    var isGhost: Bool { if case .ghosts = kind { true } else { false } }
    var hasOutline: Bool {
        switch kind {
        case .circle, .slash: true
        default: false
        }
    }
    /// How many bands of a row it needs.
    var bands: Int {
        switch kind {
        case .slats(let count, _): count
        case .tear, .drift: 3
        case .slices(let count, _, _): count
        default: 1
        }
    }
}
