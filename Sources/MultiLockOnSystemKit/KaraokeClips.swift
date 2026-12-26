import CoreGraphics
import Foundation

// MARK: - 19g Bands and clips

extension KaraokeLineAnimator {
    /// A part of a text as an event of its own, with a clip around it.
    struct Band {
        /// Across the direction of reading. Nil for a text that stays whole and only has other colors.
        var across: ClosedRange<Double>?
        /// 19h: the part of it that letters are in, without what the first and the last band have around them.
        var inner: ClosedRange<Double> = 0...0
        /// 19h: along the direction of reading. Nil for all of it.
        var along: ClosedRange<Double>?
        /// How far down its row it is, from 0 to 1.
        var share = 0.5
        /// Nil when it keeps the colors of the line.
        var ink: Ink?
    }

    static let bandCount = 6

    private func has(_ effect: KaraokeLineEffect) -> Bool { animation.entrances[effect] != nil || animation.exits[effect] != nil }

    /// Whether the curtain has other shapes than one straight edge.
    private var opensInSteps: Bool { [.typewriterReveal, .diagonalWipe, .curtainSplitCenter].contains(where: has) }

    var usesClips: Bool { opensInSteps || has(.wipe) }

    /// Everything that the clips of the line may show.
    var stage: CGRect { curtainFrame.isNull ? CGRect(origin: .zero, size: canvas) : curtainFrame }

    /// Nil alone for an event that stays whole.
    /// - Parameters:
    ///   - cell: 19h: a text that is sung now, whose bands can have moves of their own.
    ///   - slices: 19h: of a single letter with a gradient along it.
    ///   - motion: 19n: of the text. While it turns, a gradient that follows it is one color, because a clip never turns.
    func bands(_ look: Look, _ shot: Shot, cell: Cell?, slices: [Band] = [], motion: Motion) -> [Band?] {
        let isColored = look.colors != nil && !shot.stroke.isSolid, gradient = animation.gradient?.mode.isAcross == true ? animation.gradient : nil
        let hasTint = isColored && !shot.isNext && animation.fillEffect == .verticalGradient, isFlat = isFlat(motion, in: shot.window)
        let hasGradient = isColored && gradient.map { shows($0, shot) } ?? false, hasColors = hasTint || hasGradient
        func ink(_ number: Int, of count: Int) -> Ink? {
            // 19n: with colors in both directions, the letters have them.
            guard hasColors, let colors = look.colors, !(hasGradient && gradient?.mode.isAlong == true) else { return nil }
            var ink = hasGradient ? self.ink(at: count > 1 && !isFlat ? Double(number) / Double(count - 1) : 0.5, look) : nil
            // The colors of a gradient come before the usual second color.
            if hasTint, gradient?.target.hasFill != true {
                ink = Ink(sung: Self.mix(colors.sung, colors.next, (Double(number) + 0.5) / Double(count)), outline: ink?.outline ?? colors.outline)
            }
            return ink
        }
        var count = 1
        func needs(_ number: Int) { count = max(count, min(number, detail.bands)) }
        if hasGradient, !isFlat, let gradient { needs(gradient.bands) }
        if hasTint || leans(in: shot.window) { needs(Self.bandCount) }
        if isMoving(slats, in: shot.window) { needs(5) }
        for veil in shot.veils where veil.bands > 1 { needs(veil.bands) }
        let shift = bandShift(0, of: cell)
        if isMoving(shift.slide, in: shot.window) { needs(cell.flatMap { cutTrack(0, of: $0) } == nil ? 3 : 2) }
        if isMoving(shift.hop, in: shot.window) { needs(isMoving(shift.slide, in: shot.window) ? 6 : 2) }
        if let strips = shot.stroke.strips { needs(strips) }
        // 19n: what a letter with a gradient of its own along it is cut into turns with it no better.
        let slices = isFlat ? [] : slices
        // A letter that flies takes its color along. A clip would stay where it is.
        if shot.isFree { return [ink(0, of: 1).map { Band(ink: $0) }] }
        guard !shot.reach.rows.isEmpty, count > 1 else { return slices.isEmpty ? [ink(0, of: 1).map { Band(ink: $0) }] : slices }
        let outer = across(stage), rows = shot.reach.rows
        return rows.enumerated().flatMap { place, row in
            // Letters fill only the middle of their row. The first and the last band also have what is around them.
            let height = row.upperBound - row.lowerBound, low = row.lowerBound + (hasColors ? 0.16 * height : 0), high = row.upperBound - (hasColors ? 0.14 * height : 0)
            func inner(_ number: Int) -> Double { (low + (high - low) * Double(number) / Double(count)).rounded() }
            func edge(_ number: Int) -> Double {
                switch number {
                case 0: place == 0 ? outer.lowerBound : row.lowerBound
                case count: place == rows.count - 1 ? outer.upperBound : row.upperBound
                default: inner(number)
                }
            }
            return (0..<count).flatMap { number -> [Band] in
                let from = edge(number), band = Band(
                    across: from...max(from, edge(number + 1)), inner: inner(number)...inner(number + 1), share: (Double(number) + 0.5) / Double(count), ink: ink(number, of: count)
                )
                return slices.isEmpty ? [band] : slices.map { slice in
                    var part = band
                    (part.along, part.ink) = (slice.along, slice.ink)
                    return part
                }
            }
        }
    }

    /// 19h: a syllable of one letter with a gradient of its own along it.
    func slices(_ cell: Cell, _ shot: Shot, look: Look) -> [Band] {
        guard let gradient = animation.gradient, gradient.mode == .horizontalPerSyllable, cell.piece.text.count == 1, look.colors != nil, !shot.stroke.isSolid,
              !cell.motion.isFree, shows(gradient, shot), detail.bands > 1, !isFlat(cell.motion, in: shot.window) else { return [] }
        let count = 4, middle = isVertical ? cell.center.y : cell.center.x, low = middle - cell.piece.length / 2, frame = stage
        func edge(_ number: Int) -> Double {
            switch number {
            case 0: isVertical ? frame.minY : frame.minX
            case count: isVertical ? frame.maxY : frame.maxX
            default: (low + cell.piece.length * Double(number) / Double(count)).rounded()
            }
        }
        return (0..<count).map { number in Band(along: edge(number)...max(edge(number), edge(number + 1)), ink: ink(at: Double(number) / Double(count - 1), look)) }
    }

    private func isMoving(_ track: KaraokeTrack?, in window: Range<Int>) -> Bool {
        track.map { $0.value(at: window.lowerBound) != 0 || !$0.changes(in: window).isEmpty } ?? false
    }

    /// 19h: how far the slats of the blinds are closed.
    private var slats: KaraokeTrack? {
        has(.blindsVenetian) ? track(.blindsVenetian, 450, rest: 0, from: { _ in 1 }, to: { _ in 1 }) : nil
    }

    /// 19h: how far a band is from its place along the direction of reading, and away from the line.
    /// - Parameter cell: A text that is sung now.
    func bandShift(_ share: Double, of cell: Cell?) -> (slide: KaraokeTrack?, hop: KaraokeTrack?) {
        let third = min(2, Int(share * 3))
        var slide: KaraokeTrack?, hop: KaraokeTrack?
        if has(.vhsTrackingWarp) {
            let offset = [14.0, -9, 6][third] * unit
            slide = track(.vhsTrackingWarp, 420, rest: 0, from: { offset * $0 }, to: { -offset * $0 })
        }
        // 20j: a cut has the syllable for itself.
        if let cell, let cut = cutTrack(share, of: cell) { return (slide.map { $0.merged(with: cut, +) } ?? cut, hop) }
        guard let cell, let amount = (animation.beats[.glitchSlice] ?? animation.beats[.verticalSplitSnap])?.safe else { return (slide, hop) }
        // Both snap at the same time. A sweep must not be cut, so there it only works on a syllable that stands still.
        let syllable = (cell.piece.startCs * 10)..<(cell.piece.endCs * 10), holds = min(120, max(60, Int(80 / amount.speed / 10) * 10))
        guard syllable.count >= holds + 40, fill != .kf || cell.motion.slide.changes(in: syllable).isEmpty && cell.motion.hop.changes(in: syllable).isEmpty else { return (slide, hop) }
        func snap(_ offset: Double) -> KaraokeTrack {
            KaraokeTrack([(syllable.lowerBound, offset), (syllable.lowerBound + holds, offset), (syllable.lowerBound + holds + 20, 0)])
        }
        if let glitch = animation.beats[.glitchSlice]?.safe {
            let glitched = snap([6.0, -8, 4][third] * unit * glitch.intensity) // grid: ok how far a band jumps in a script, not layout
            slide = slide?.merged(with: glitched, +) ?? glitched
        }
        if let split = animation.beats[.verticalSplitSnap]?.safe { hop = snap((share < 0.5 ? 4 : -4) * unit * split.intensity) }
        return (slide, hop)
    }

    private var diagonal: (in: Int, out: Int) {
        (animation.entrances[.diagonalWipe].map { length($0, 550) } ?? 0, animation.exits[.diagonalWipe].map { length($0, 550) } ?? 0)
    }

    /// Whether the edge of a leaning curtain goes through the text in a part of the line.
    private func leans(in window: Range<Int>) -> Bool {
        let (start, end) = diagonal
        return window.lowerBound < start || end > 0 && window.upperBound > durationMs - end
    }

    // MARK: Where a text can be seen

    /// Along the direction of reading: a curtain, a leaning curtain, one that opens from the middle, and a typewriter at once.
    private func opening(_ share: Double, _ reach: Reach) -> (from: KaraokeTrack, to: KaraokeTrack) {
        let frame = stage, low = isVertical ? frame.minY : frame.minX, high = isVertical ? frame.maxY : frame.maxX, length = high - low, curtain = curtain
        var from = curtain.closed.map { low + length * $0 }, to = curtain.open.map { low + length * $0 }
        // The edge goes twice as far along the row as the row is high. The top is first.
        let slope = 2 * (reach.rows.first.map { $0.upperBound - $0.lowerBound } ?? fontSize), late = min(0.5, slope / max(1, length + slope))
        func edge(_ start: Int, _ ms: Int) -> KaraokeTrack {
            let lag = Double(ms) * late
            return KaraokeTrack([(start + Int(lag * share / 10) * 10, low), (start + ms - Int(lag * (1 - share) / 10) * 10, high)])
        }
        let (opens, closes) = diagonal
        if opens > 0 { to = to.merged(with: edge(0, opens), min) }
        if closes > 0 { from = from.merged(with: edge(durationMs - closes, closes), max) }
        if has(.curtainSplitCenter) {
            let shut = track(.curtainSplitCenter, 500, rest: 0, from: { _ in 1 }, to: { _ in 1 })
            from = from.merged(with: shut.map { low + length / 2 * $0 }, max)
            to = to.merged(with: shut.map { high - length / 2 * $0 }, min)
        }
        if let step = typing(animation.entrances[.typewriterReveal], letters: reach.count) {
            to = to.merged(with: .steps(from: low, reach.edges.enumerated().map { place, edge in
                (Int(step * Double(reach.first + place + 1) / 10) * 10, place == reach.edges.count - 1 ? high : edge)
            }), min)
        }
        if let step = typing(animation.exits[.typewriterReveal], letters: reach.count) {
            from = from.merged(with: .steps(from: low, reach.edges.enumerated().map { place, edge in
                (durationMs - Int(step * Double(reach.count - 1 - reach.first - place) / 10) * 10, place == reach.edges.count - 1 ? high : edge)
            }), max)
        }
        return (from, to)
    }

    /// Milliseconds from letter to letter, so all of them take no more than half of the line.
    private func typing(_ amount: KaraokeEffectAmount?, letters: Int) -> Double? {
        guard let amount = amount?.safe, letters > 0 else { return nil }
        return min(45 / amount.speed, Double(durationCs / 2 * 10) / Double(letters))
    }

    /// Nil while the curtain is open, because it hides nothing then.
    private func curtainTags(in window: Range<Int>) -> (first: String, changes: [(start: Int, end: Int, accel: Double, tag: String)])? {
        guard !curtainFrame.isNull else { return nil }
        let curtain = curtain, frame = curtainFrame
        func clip(at ms: Int) -> String {
            let from = curtain.closed.value(at: ms), to = curtain.open.value(at: ms)
            func edge(_ part: Double) -> Int { Int((isVertical ? frame.minY + frame.height * part : frame.minX + frame.width * part).rounded()) }
            let (minX, minY, maxX, maxY) = (Int(frame.minX), Int(frame.minY), Int(frame.maxX), Int(frame.maxY))
            return isVertical ? "\\clip(\(minX),\(edge(from)),\(maxX),\(edge(to)))" : "\\clip(\(edge(from)),\(minY),\(edge(to)),\(maxY))"
        }
        let changes = curtain.open.changes(in: window) + curtain.closed.changes(in: window)
        let isOpen = curtain.open.value(at: window.lowerBound) == 1 && curtain.closed.value(at: window.lowerBound) == 0
        if isOpen, changes.isEmpty { return nil }
        return (clip(at: window.lowerBound), changes.map { (start: $0.start, end: $0.end, accel: 1, tag: clip(at: $0.end)) })
    }

    /// The one clip of an event, from everything that hides a part of it. An event cannot have two.
    func clip(_ motion: Motion, _ shot: Shot) -> (first: String, changes: [(start: Int, end: Int, accel: Double, tag: String)])? {
        guard !motion.isFree else { return nil }
        let window = shot.window, band = shot.band.flatMap { $0.across == nil && $0.along == nil ? nil : $0 }, own = shot.stroke.clip?(band?.share ?? 0.5)
        if let hole = hole(shot) { return hole }
        let veiled = shot.veils.map(opening), hidden = veiled.contains { $0.along != nil || $0.across != nil }
        guard band != nil || opensInSteps || own != nil || hidden || shot.veils.contains(where: \.hasOutline) else { return curtainTags(in: window) }
        var (from, to) = opening(band?.share ?? 0.5, shot.reach)
        let frame = stage, side: ClosedRange<Double> = band?.across ?? across(frame)
        var low = KaraokeTrack.constant(side.lowerBound), high = KaraokeTrack.constant(side.upperBound)
        if let slats, let band, band.across != nil, isMoving(slats, in: window) {
            // Each slat opens downward and closes the same way. One that is open has all of its band.
            let closed = animation.entrances[.blindsVenetian] != nil && window.lowerBound < durationMs / 2 ? band.inner.lowerBound : band.inner.upperBound
            let shut = slats
            low = shut.map { side.lowerBound + (closed - side.lowerBound) * $0 }
            high = shut.map { side.upperBound + (closed - side.upperBound) * $0 }
        }
        if let (shut, edge) = self.slats(shot), let band, band.across != nil {
            let closed = band.inner.lowerBound + (band.inner.upperBound - band.inner.lowerBound) * edge
            low = shut.map { side.lowerBound + (closed - side.lowerBound) * $0 }
            high = shut.map { side.upperBound + (closed - side.upperBound) * $0 }
        }
        for part in veiled {
            if let part = part.along { (from, to) = (from.merged(with: part.from, max), to.merged(with: part.to, min)) }
            if let part = part.across { (low, high) = (low.merged(with: part.from, max), high.merged(with: part.to, min)) }
        }
        // 19n: a band that belongs to its letters goes where they go.
        if let own = follow(motion, shot, band) {
            (low, high) = (low.merged(with: own.low, +), high.merged(with: own.high, +))
        } else if let hop = shot.shift.hop {
            low = low.merged(with: hop) { isVertical ? $0 + $1 : $0 - $1 }
            high = high.merged(with: hop) { isVertical ? $0 + $1 : $0 - $1 }
        }
        if let along = band?.along {
            let own = followAlong(motion, shot, along)
            (from, to) = (from.merged(with: own.from, max), to.merged(with: own.to, min))
        }
        let isWhole = band == nil && Self.changes([from, to], in: window).isEmpty && from.value(at: window.lowerBound) == (isVertical ? frame.minY : frame.minX)
            && to.value(at: window.lowerBound) == (isVertical ? frame.maxY : frame.maxX)
        if let own {
            // Without its hole, the text is below the part that fills it, so nobody sees the difference.
            if own.isInverse, !isWhole || !curtainFrame.isNull { return band == nil && isWhole ? nil : clip(motion, shot.with(stroke: .usual)) }
            if let part = own.along { (from, to) = (from.merged(with: part.from, max), to.merged(with: part.to, min)) }
            if let part = own.across { (low, high) = (low.merged(with: part.from, max), high.merged(with: part.to, min)) }
        }
        if shot.veils.contains(where: \.hasOutline) {
            let edges = [from, to, low, high].map { $0.value(at: window.lowerBound) }
            if let shape = outline(shot, along: edges[0]...max(edges[0], edges[1]), across: edges[2]...max(edges[2], edges[3])) { return (shape, []) }
        }
        let tracks = [from, to, low, high], changes = Self.changes(tracks, in: window), isMoving = !changes.isEmpty, name = own?.isInverse == true ? "\\iclip" : "\\clip"
        func written(_ edges: [Double]) -> String {
            // While a clip moves, libass cuts off the fractions of all its sides, so bands share a pixel and leave no seam.
            let (low, high) = (Int(edges[2].rounded()), Int(max(edges[2], edges[3]).rounded()) + (band?.across != nil && isMoving ? 1 : 0)), (from, to) = (Int(edges[0].rounded()), Int(max(edges[0], edges[1]).rounded()))
            return isVertical ? "\(name)(\(low),\(from),\(high),\(to))" : "\(name)(\(from),\(low),\(to),\(high))"
        }
        let first = written(tracks.map { $0.value(at: window.lowerBound) })
        if band == nil, own == nil, isWhole, !hidden { return nil }
        return (first, changes.map { (start: $0.start, end: $0.end, accel: $0.accel, tag: written($0.to)) })
    }

    // MARK: The curtain

    /// The text with everything around it that is drawn, so the curtain never cuts an outline, a glow or a syllable that moves.
    func curtainBox(looks: [Look], pieces: [KaraokeLineLayout.Piece]) -> CGRect {
        let line = lineMotion
        let motions = isSplit ? pieces.map { piece in
            var own = line
            converge(piece, rows: [], &own)
            return motion(of: piece, on: own)
        } : [line]
        func peak(_ track: KeyPath<Motion, KaraokeTrack>) -> Double { motions.map { $0[keyPath: track].peak }.max() ?? 0 }
        // A blur reaches about twice as far as its number says.
        let around = looks.map { $0.outline + peak(\.outline) + $0.shadow + peak(\.drop) + 2 * ($0.blur + peak(\.blur)) }.max() ?? 0
        let pad = (around + 2).rounded(.up)
        // A line grows as a whole, and a syllable of a split line only around its own middle.
        let along = isVertical ? box.height : box.width, across = isVertical ? box.width : box.height
        let longest = isSplit ? pieces.map(\.length).max() ?? 0 : along, letters = Double(isSplit ? pieces.map(\.text.count).max() ?? 0 : pieces.reduce(0) { $0 + $1.text.count })
        let turn = sin(peak(\.angle) * .pi / 180), wide = max(0, peak(\.scale) / 100 * peak(\.wide) - 1), tall = max(0, peak(\.scale) / 100 * peak(\.tall) - 1)
        // 19g: what turns toward you gets larger.
        let near = motions.contains { $0.lean.points.count > 1 || $0.spin.points.count > 1 } ? 0.2 * across : 0
        // 19g: some effects go below the line too.
        let below = max(0, -(motions.map(\.hop.floor).min() ?? 0), peak(\.press), needsLetters && isSplit ? 0.6 * fontSize : 0)
        let side = wide * longest / 2 + max(0, peak(\.spacing)) * letters / 2 + turn * across / 2, top = tall * across + turn * longest / 2 + near + below
        let hop = peak(\.hop), back = (motions.map(\.slide.floor).min() ?? 0) + line.pan.floor, forth = (motions.map(\.slide.peak).max() ?? 0) + line.pan.peak
        let grown = isVertical
            ? CGRect(x: box.minX - top, y: box.minY - side + back, width: box.width + 2 * top + hop, height: box.height + 2 * side + forth - back)
            : CGRect(x: box.minX - side + back, y: box.minY - top - hop, width: box.width + 2 * side + forth - back, height: box.height + 2 * top + hop)
        return grown.insetBy(dx: -pad, dy: -pad).integral
    }
}
