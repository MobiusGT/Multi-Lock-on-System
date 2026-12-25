import CoreGraphics
import Foundation

// MARK: - 19h How the line comes and goes

extension KaraokeLineAnimator {
    /// Those of `19h` that work on the line as a whole. The ones with a clip of their own are in `KaraokeClips`.
    func addNewEffects(_ motion: inout Motion) {
        func has(_ effect: KaraokeLineEffect) -> Bool { animation.entrances[effect] != nil || animation.exits[effect] != nil }
        /// Like `track`, with as many steps on the way as it needs. Shares of the time go from the edge of the line to its middle.
        func curve(_ effect: KaraokeLineEffect, _ usualMs: Double, rest: Double, _ points: @escaping (_ intensity: Double) -> [(share: Double, value: Double)]) -> KaraokeTrack {
            var times: [(ms: Int, value: Double)] = []
            if let amount = animation.entrances[effect] {
                let ms = Double(length(amount, usualMs))
                times += points(amount.safe.intensity).map { (Int(ms * $0.share / 10) * 10, $0.value) } + [(Int(ms), rest)]
            }
            if let amount = animation.exits[effect] {
                let ms = Double(length(amount, usualMs))
                times += [(durationMs - Int(ms), rest)] + points(amount.safe.intensity).reversed().map { (durationMs - Int(ms * $0.share / 10) * 10, $0.value) }
            }
            // Two points at the same time would divide by nothing.
            var last = -1
            return times.isEmpty ? .constant(rest) : KaraokeTrack(times.filter { point in
                defer { last = max(last, point.ms) }
                return point.ms > last
            })
        }
        if has(.shearSkewSlide) {
            motion.add(\.shear, curve(.shearSkewSlide, 450, rest: 0) { [(0, -0.35 * $0), (0.65, -0.35 * $0), (0.85, 0.06 * $0)] })
            motion.add(\.slide, track(.shearSkewSlide, 450, rest: 0, from: { -0.1 * canvas.width * $0 }, to: { 0.1 * canvas.width * $0 }))
        }
        if has(.zoomOutSlam) {
            motion.scale = motion.scale.merged(with: curve(.zoomOutSlam, 320, rest: 1) { [(0, 1 + 1.2 * $0), (0.8, 0.96)] }, *)
            motion.add(\.blur, curve(.zoomOutSlam, 320, rest: 0) { [(0, 6 * unit * $0), (0.8, 0)] })
            motion.show(curve(.zoomOutSlam, 320, rest: 1) { _ in [(0, 0), (0.6, 1)] })
        }
        if has(.elasticAccordion) {
            motion.stretch(curve(.elasticAccordion, 450, rest: 1) { [(0, max(0.05, 1 - 0.8 * $0)), (0.65, 1 + 0.1 * $0)] }, .constant(1))
            motion.show(curve(.elasticAccordion, 450, rest: 1) { _ in [(0, 0), (0.25, 1)] })
        }
        if has(.blurDissolveExit) {
            motion.add(\.blur, track(.blurDissolveExit, 600, rest: 0, from: { 12 * scale * $0 }, to: { 12 * scale * $0 }))
            motion.show(track(.blurDissolveExit, 600, rest: 1, from: { _ in 0 }, to: { _ in 0 }))
        }
        if has(.vhsTrackingWarp) {
            motion.add(\.shear, curve(.vhsTrackingWarp, 420, rest: 0) { [(0, 0.2 * $0), (0.2, -0.16 * $0), (0.45, 0.12 * $0), (0.7, -0.06 * $0)] })
            motion.show(curve(.vhsTrackingWarp, 420, rest: 1) { _ in [(0, 0), (0.15, 0.8), (0.3, 0.35), (0.45, 1)] })
        }
        if has(.filmBurnFlicker) {
            // Amber light, as from a lamp behind the film.
            let light = curve(.filmBurnFlicker, 600, rest: 0) { [(0, 1.5 * $0), (0.2, 0.3 * $0), (0.35, 0.9 * $0), (0.55, 0.15 * $0), (0.7, 0.5 * $0)] }
            (motion.tint, motion.tintColor) = (light.map { min(1, $0) }, "&H5AB4FF&")
            motion.add(\.blur, curve(.filmBurnFlicker, 600, rest: 0) { [(0, 4 * unit * $0), (0.35, 2.5 * unit * $0), (0.55, 0.5 * unit * $0), (0.7, 1.5 * unit * $0)] })
            motion.show(curve(.filmBurnFlicker, 600, rest: 1) { _ in [(0, 0), (0.15, 1), (0.25, 0.6), (0.35, 1)] })
        }
    }
}

// MARK: - 19h Letters that come and go alone

extension KaraokeLineAnimator {
    /// Letters that come or go one after the other, within half of the line.
    struct LetterFlight {
        var effect: KaraokeLineEffect
        var isArrival: Bool
        var step: Double
        /// How long each of them takes.
        var rise: Int
        var intensity: Double
        /// When the first one starts.
        var start = 0
        /// The place of each letter in time, when it is not the one in the line.
        var order: [Int] = []

        func time(_ letter: Int) -> Int { start + Int(step * Double(order.indices.contains(letter) ? order[letter] : letter) / 10) * 10 }
    }

    private func flights(_ effects: [KaraokeLineEffect: KaraokeEffectAmount], letters: Int, isArrival: Bool) -> [LetterFlight] {
        let half = durationCs / 2 * 10
        guard letters > 0, half >= 20 else { return [] }
        return KaraokeLineEffect.allCases.compactMap { effect in
            guard effect.movesLetters, let amount = effects[effect]?.safe else { return nil }
            let (usual, step): (Double, Double) = switch effect {
            case .scatterAssemble: (45, 12)
            case .carouselArc3D: (42, 30)
            case .tornadoVortex: (52, 18)
            case .freezeShatter: (38, 10)
            case .mosaicTileReveal: (16, 28)
            default: (18, 35)
            }
            let rise = min(half, max(20, Int((usual / amount.speed).rounded()) * 10))
            var flight = LetterFlight(
                effect: effect, isArrival: isArrival, step: min(step / amount.speed, Double(half - rise) / Double(max(1, letters - 1))), rise: rise, intensity: amount.intensity
            )
            if !isArrival { flight.start = durationMs - Int(flight.step * Double(letters - 1) / 10) * 10 - rise }
            if effect == .mosaicTileReveal {
                // The same order every time, and another one for the exit.
                var dice = KaraokeDice(seed: seed, syllable: letters, particle: isArrival ? -2 : -3), places = Array(0..<letters)
                for place in places.indices.dropFirst().reversed() { places.swapAt(place, min(place, Int(dice.roll() * Double(place + 1)))) }
                flight.order = places
            }
            return flight
        }
    }

    /// What a flight adds to the motion of a text. Numbers are pixels of a 720p video.
    /// - Parameters:
    ///   - letter: Its place in the line, or that of the first letter of a syllable that comes as a whole.
    ///   - time: When it starts.
    private func add(_ flight: LetterFlight, letter: Int, at time: Int, _ motion: inout Motion) {
        let end = time + flight.rise, px = unit * flight.intensity
        /// From a value to the one of a text that is where it belongs, or the other way round.
        func way(_ away: Double, rest: Double = 0) -> KaraokeTrack { KaraokeTrack(flight.isArrival ? [(time, away), (end, rest)] : [(time, rest), (end, away)]) }
        /// Right and down on the screen, also for a column.
        func move(_ right: Double, _ down: Double) {
            motion.add(\.slide, way(isVertical ? down : right))
            motion.add(\.hop, way(isVertical ? right : -down))
        }
        var dice = KaraokeDice(seed: seed, syllable: letter, particle: flight.isArrival ? -4 : -5)
        let side: Double = letter.isMultiple(of: 2) ? 1 : -1
        switch flight.effect {
        case .scatterAssemble:
            move((dice.roll() < 0.5 ? -1 : 1) * dice.between(18, 70) * px, (dice.roll() < 0.5 ? -1 : 1) * dice.between(14, 46) * px)
            motion.add(\.angle, way(side * dice.between(40, 140) * flight.intensity))
            motion.show(way(0, rest: 1))
        case .carouselArc3D:
            move((flight.isArrival ? -26 : 26) * px, -22 * px)
            motion.add(\.spin, way((flight.isArrival ? 65 : -65) * min(1.3, flight.intensity)))
            motion.show(way(0, rest: 1))
        case .tornadoVortex:
            motion.origin = CGPoint(x: box.midX, y: box.midY)
            motion.add(\.angle, way((flight.isArrival ? 180 : -180) * flight.intensity))
            motion.grow(way(0.05, rest: 1))
            motion.show(way(0, rest: 1))
        case .freezeShatter:
            // White all over first, and only then in pieces. What comes together does so the other way round.
            let ice = flight.rise / 40 * 10
            motion.tint = motion.tint.merged(with: KaraokeTrack(flight.isArrival ? [(end - ice, 1), (end, 0)] : [(time, 0), (time + ice, 1)]), max)
            move(side * dice.between(8, 30) * px, dice.between(4, 34) * px)
            motion.add(\.angle, way(side * dice.between(15, 50) * flight.intensity))
            motion.show(KaraokeTrack(flight.isArrival ? [(time, 0), (time + 2 * ice, 1)] : [(end - 2 * ice, 1), (end, 0)]))
        case .mosaicTileReveal:
            motion.grow(way(0.05, rest: 1))
            motion.show(way(0, rest: 1))
        default:
            let height = 0.3 * fontSize * flight.intensity
            motion.show(way(0, rest: 1), isNew: false)
            motion.hop = motion.hop.merged(with: way(flight.isArrival ? -height : height), +)
        }
    }

    /// Every text of a line with a place of its own.
    func cells(_ pieces: [KaraokeLineLayout.Piece], rows: [CGRect]) -> [Cell] {
        let passages = passages(pieces, rows: rows)
        if !passages.isEmpty { return stagedCells(pieces, rows: rows, passages: passages) }
        let line = lineMotion, count = needsLetters ? pieces.reduce(0) { $0 + $1.text.count } : 0, shares = shares(pieces, rows: rows)
        let arrivals = flights(animation.entrances, letters: count, isArrival: true), departures = flights(animation.exits, letters: count, isArrival: false)
        var first = 0
        return pieces.enumerated().flatMap { number, piece -> [Cell] in
            var own = line
            converge(piece, rows: rows, &own)
            let start = piece.startCs * 10, end = piece.endCs * 10, reach = reach(of: piece, rows: rows, first: first, count: count), places = first..<(first + reach.edges.count)
            defer { first += piece.text.count }
            /// The syllable as one text, in some of its parts.
            func whole(_ motion: Motion, _ phases: [Range<Int>]) -> Cell {
                Cell(text: piece.text, center: piece.center, motion: motion, reach: reach, phases: phases, piece: piece, shares: shares?[number])
            }
            // Letters come alone only when all of them are there before the syllable is sung. Otherwise it comes as a whole.
            func comes(_ letter: Int) -> Int { arrivals.map { $0.time(letter) }.max() ?? 0 }
            func goes(_ letter: Int) -> Int { departures.map { $0.time(letter) + $0.rise }.min() ?? durationMs }
            let arrived = arrivals.isEmpty ? nil : places.flatMap { letter in arrivals.map { $0.time(letter) + $0.rise } }.max()
            let leaves = departures.isEmpty ? nil : places.flatMap { letter in departures.map { $0.time(letter) } }.min()
            let comesInLetters = detail.hasLetters && arrived.map { $0 <= start } ?? false, leavesInLetters = detail.hasLetters && leaves.map { $0 >= end } ?? false
            let isLetterLine = arrived != nil || leaves != nil
            if isLetterLine {
                for flight in (comesInLetters ? [] : arrivals) + (leavesInLetters ? [] : departures) {
                    add(flight, letter: first, at: places.map(flight.time).min() ?? 0, &own)
                }
            }
            var motion = motion(of: piece, on: own)
            if isLetterLine, motion.presence == nil { motion.presence = .constant(1) }
            // A syllable in one piece looks better than its letters side by side, so they stay alone no longer than they have to.
            let together = comesInLetters ? arrived.map { start - $0 >= 100 ? $0 : start } ?? 0 : 0
            let apart = leavesInLetters ? leaves.map { $0 - end >= 100 ? $0 : end } ?? durationMs : durationMs
            func letters(_ flights: [LetterFlight], isLead: Bool, _ window: (Int) -> Range<Int>) -> [Cell] {
                singles(piece, reach: reach, shares: shares?[number]).compactMap { place, letter in
                    let window = window(first + place)
                    guard !window.isEmpty else { return nil }
                    var letter = letter
                    letter.motion = motion
                    for flight in flights { add(flight, letter: first + place, at: flight.time(first + place), &letter.motion) }
                    letter.phases = isLead ? [window, 0..<0, 0..<0] : [0..<0, 0..<0, window]
                    return letter
                }
            }
            let arriving = comesInLetters ? letters(arrivals, isLead: true) { comes($0)..<max(comes($0), together) } : []
            let lead = together..<max(together, start)
            if animation.popOff?.structure == .detachOnly, end > start {
                // Nothing of it is left to leave with the line.
                return arriving + [whole(motion, [lead, 0..<0, 0..<0])] + detached(piece, number: number, shares: shares?[number], reach: reach, motion: motion)
            }
            if animation.scattersSyllables, end > start {
                let leaves = leavesAt(piece)
                return arriving + [whole(motion, [lead, start..<leaves, 0..<0])] + scattered(piece, number: number, shares: shares?[number], reach: reach, motion: motion)
            }
            let leaving = leavesInLetters ? letters(departures, isLead: false) { apart..<max(apart, goes($0)) } : []
            guard let wave = wave(piece, reach: reach, shares: shares?[number], motion: motion, on: own, until: max(end, apart)) else {
                return arriving + [whole(motion, [lead, start..<end, end..<max(end, apart)])] + leaving
            }
            return arriving + [whole(motion, [lead, 0..<0, wave.end..<max(wave.end, apart)])] + wave.cells + leaving
        }
    }

    /// The letters of a syllable, each at its place, for whoever moves them.
    func singles(_ piece: KaraokeLineLayout.Piece, reach: Reach, shares: [Double]?) -> [(place: Int, letter: Cell)] {
        var left = (isVertical ? piece.center.y : piece.center.x) - piece.length / 2
        return zip(piece.text, reach.edges).enumerated().compactMap { place, letter in
            let middle = (left + letter.1) / 2
            defer { left = letter.1 }
            guard !letter.0.isWhitespace else { return nil }
            var spot = reach
            (spot.edges, spot.first) = ([letter.1], reach.first + place)
            return (place, Cell(
                text: String(letter.0), center: isVertical ? CGPoint(x: piece.center.x, y: middle) : CGPoint(x: middle, y: piece.center.y), motion: Motion(), reach: spot,
                phases: [], piece: piece, shares: shares.map { [$0[place]] }
            ))
        }
    }

    /// Letters that go up, or grow, one after the other while the syllable is sung. Each of them has its own part of a sweep. A move
    /// must not cut that part, so the letter stays up until it is over.
    /// - Returns: The letters, and when the syllable is one text again. Nil without such an effect.
    func wave(
        _ piece: KaraokeLineLayout.Piece, reach: Reach, shares: [Double]?, motion: Motion, on line: Motion, until limit: Int
    ) -> (cells: [Cell], end: Int)? {
        guard animation.movesSungLetters, detail.hasLetters, piece.endCs > piece.startCs, !reach.edges.isEmpty else { return nil }
        let start = piece.startCs * 10, length = (piece.endCs - piece.startCs) * 10, letters = singles(piece, reach: reach, shares: shares)
        let animation = reacting(to: piece).animation
        let ripple = animation.beats[.waveRipple]?.safe, pop = animation.popReturn?.kind == .perCharacterWavePop ? animation.popReturn?.amount.safe : nil
        let speed = max(ripple?.speed ?? 0, pop?.speed ?? 0), rise = max(20, Int(100 / speed / 10) * 10), step = min(50 / speed, 0.6 * Double(length) / Double(max(1, letters.count)))
        var end = start + length, gone = 0.0, left = (isVertical ? piece.center.y : piece.center.x) - piece.length / 2
        let isStill = line.slide.changes(in: start..<limit).isEmpty && line.hop.changes(in: start..<limit).isEmpty
        var cells: [Cell] = []
        for (number, single) in letters.enumerated() {
            var cell = single.letter, from = start + Int(step * Double(number) / 10) * 10, stays = 0
            let edge = reach.edges[single.place], share = max(0, edge - left)
            left = edge
            if fill == .kf {
                // Whole hundredths of a second that together are all of the syllable.
                let began = Int((Double(length) * gone / max(1, piece.length) / 10).rounded()), next = number == letters.count - 1 ? length / 10 : Int((Double(length) * (gone + share) / max(1, piece.length) / 10).rounded())
                (cell.sweep, from, stays) = ((began, max(0, next - began)), start + began * 10, (next - began) * 10)
            }
            gone += share
            cell.motion = motion
            let top = from + rise, falls = from + max(rise, stays)
            if let ripple, isStill {
                let height = 8 * unit * ripple.intensity
                cell.motion.add(\.hop, KaraokeTrack([(from, 0), (top, height)] + (falls > top ? [(falls, height)] : []) + [(falls + rise, 0)]))
                end = max(end, falls + rise)
            }
            if let pop {
                cell.motion.grow(KaraokeTrack([(from, 1), (top, 1 + 0.3 * pop.intensity), (top + 2 * rise, 1)]))
                end = max(end, top + 2 * rise)
            }
            cells.append(cell)
        }
        end = min(end, limit)
        return (cells.map { cell in
            var cell = cell
            cell.phases = [0..<0, start..<end, 0..<0]
            return cell
        }, end)
    }
}
