import CoreGraphics
import Foundation

// MARK: - 19i The texts of a line with a choreography

extension KaraokeLineAnimator {
    /// Several syllables that come or go as one text: a word, half of a row, or all of it.
    private struct Group {
        var pieces: Range<Int>
        /// When the syllables take over from it, or it takes over from them.
        var handsOverMs: Int
    }

    /// How a syllable is there before it is sung, or after it was.
    private enum Carrier: Equatable {
        /// Its letters are texts of their own, until or from a time.
        case letters(Int)
        /// It is a part of a group, until or from a time.
        case group(Int)
        /// It moves as one text.
        case own

        var handsOverMs: Int? {
            switch self {
            case .letters(let ms), .group(let ms): ms
            case .own: nil
            }
        }
    }

    /// Every text of a line, when it has ways in or out. As long as nothing of it is sung, a word or a row is one text and moves as
    /// one. Syllables that are sung too early for that take their part of the way alone.
    func stagedCells(_ pieces: [KaraokeLineLayout.Piece], rows: [CGRect], passages: [Passage]) -> [Cell] {
        let line = lineMotion, count = needsLetters ? pieces.reduce(0) { $0 + $1.text.count } : 0, shares = shares(pieces, rows: rows), half = durationCs / 2 * 10
        let arrivals = passages.filter(\.isArrival), departures = passages.filter { !$0.isArrival }
        // A text that nobody sings changes hands in the middle of the line, where it stands still.
        let sung = pieces.map { isSung ? ($0.startCs * 10)..<($0.endCs * 10) : half..<half }
        let reaches = pieces.indices.map { place in reach(of: pieces[place], rows: rows, first: pieces[..<place].reduce(0) { $0 + $1.text.count }, count: count) }
        /// When a letter can be seen first, when it is at its place, when it leaves it, and when it is gone.
        func comes(_ piece: Int, _ letter: Int = 0) -> Int { arrivals.map { $0.start(piece, letter) }.max() ?? 0 }
        func arrives(_ piece: Int, _ letter: Int = 0) -> Int { arrivals.map { $0.start(piece, letter) + $0.length }.max() ?? 0 }
        func leaves(_ piece: Int, _ letter: Int = 0) -> Int { departures.map { $0.start(piece, letter) }.min() ?? durationMs }
        func goes(_ piece: Int, _ letter: Int = 0) -> Int { departures.map { $0.start(piece, letter) + $0.length }.min() ?? durationMs }
        /// A text in one piece looks better than its parts side by side, so they stay alone no longer than they have to.
        func handOver(_ settled: Int, _ sung: Int, isArrival: Bool) -> Int { abs(sung - settled) >= 100 ? settled : sung }

        // Who has each syllable on its way
        var groups: (arriving: [Group], leaving: [Group]) = ([], [])
        func carriers(_ side: [Passage], isArrival: Bool) -> [Carrier] {
            var carriers = Array(repeating: Carrier.own, count: pieces.count)
            guard let finest = side.max(by: { $0.units.count < $1.units.count }), detachesNothing || isArrival else { return carriers }
            if side.contains(where: { $0.spec.shownUnit == .perCharacter }) {
                guard detail.hasLetters else { return carriers }
                for place in pieces.indices {
                    let letters = 0..<pieces[place].text.count
                    guard !letters.isEmpty else { continue }
                    let settled = isArrival ? letters.map { arrives(place, $0) }.max() ?? 0 : letters.map { leaves(place, $0) }.min() ?? 0, edge = isArrival ? sung[place].lowerBound : sung[place].upperBound
                    if isArrival ? settled <= edge : settled >= edge { carriers[place] = .letters(handOver(settled, edge, isArrival: isArrival)) }
                }
                return carriers
            }
            guard isArrival ? animation.beats[.dimUnsung] == nil && !animation.signatures.contains(where: \.kind.changesNextText) : !changesSungText else { return carriers }
            for unit in finest.units where unit.pieces.count > 1 {
                let first = unit.pieces.lowerBound, last = unit.pieces.upperBound - 1
                let settled = isArrival ? arrives(first) : leaves(first), edge = isArrival ? unit.pieces.map { sung[$0].lowerBound }.min() ?? 0 : unit.pieces.map { sung[$0].upperBound }.max() ?? 0
                guard isArrival ? settled <= edge : settled >= edge, side.allSatisfy({ $0.start(first) == $0.start(last) }) else { continue }
                let ms = handOver(settled, edge, isArrival: isArrival)
                // Each row is a text of its own.
                for range in rowRanges(unit.pieces, pieces, rows) where range.count > 1 {
                    for place in range { carriers[place] = .group(ms) }
                    if isArrival { groups.arriving.append(Group(pieces: range, handsOverMs: ms)) } else { groups.leaving.append(Group(pieces: range, handsOverMs: ms)) }
                }
            }
            return carriers
        }
        let entering = carriers(arrivals, isArrival: true), leaving = carriers(departures, isArrival: false)

        func moving(_ base: Motion, _ side: [Passage], _ piece: Int, _ letter: Int = 0, isClear: Bool = true, center: CGPoint? = nil) -> Motion {
            var motion = base
            for passage in side { add(passage, passage.unit(piece, letter), at: passage.start(piece, letter), isClear: isClear, to: &motion, center: center) }
            if motion.presence == nil { motion.presence = .constant(1) }
            return motion
        }
        func cell(of group: Group, _ side: [Passage], _ phases: [Range<Int>]) -> Cell {
            let own = pieces[group.pieces], first = group.pieces.lowerBound, last = own[own.endIndex - 1]
            let low = (isVertical ? own[first].center.y : own[first].center.x) - own[first].length / 2, high = (isVertical ? last.center.y : last.center.x) + last.length / 2
            let text = own.enumerated().map { ($0 > 0 ? $1.space : "") + $1.text }.joined(), middle = (low + high) / 2, center = isVertical ? CGPoint(x: own[first].center.x, y: middle) : CGPoint(x: middle, y: own[first].center.y)
            return Cell(
                text: text, center: center, motion: moving(line, side, first, center: center), reach: Reach(rows: reaches[first].rows), phases: phases,
                piece: .init(text: text, startCs: own[first].startCs, endCs: last.endCs, center: center, length: high - low),
                shares: shares.map { shares in group.pieces.flatMap { place in (place > first ? pieces[place].space.map { _ in 0 } : []) + shares[place] } }
            )
        }
        var cells = groups.arriving.map { cell(of: $0, arrivals, [comes($0.pieces.lowerBound)..<max(comes($0.pieces.lowerBound), $0.handsOverMs), 0..<0, 0..<0]) }

        for (place, piece) in pieces.enumerated() {
            let (start, end) = (sung[place].lowerBound, sung[place].upperBound), places = 0..<piece.text.count
            var own = line
            var from = 0, until = durationMs
            if let ms = entering[place].handsOverMs {
                from = ms
            } else {
                // Whatever happens, a syllable is there when it is sung.
                for passage in arrivals {
                    let letter = passage.lead(place), time = passage.start(place, letter)
                    add(passage, passage.unit(place, letter), at: min(time, start), isClear: time + passage.length <= start, to: &own, center: piece.center)
                }
                from = min(arrivals.map { $0.start(place, $0.lead(place)) }.max() ?? 0, start)
            }
            if let ms = leaving[place].handsOverMs {
                until = ms
            } else {
                for passage in departures {
                    let letter = passage.lead(place), time = min(max(passage.start(place, letter), end - passage.length), durationMs - passage.length)
                    add(passage, passage.unit(place, letter), at: time, isClear: time >= end, to: &own, center: piece.center)
                }
                until = max(departures.map { $0.start(place, $0.lead(place)) + $0.length }.min() ?? durationMs, end)
            }
            var motion = isSung ? motion(of: piece, on: own) : own
            if motion.presence == nil { motion.presence = .constant(1) }
            /// The syllable as one text, in some of its parts.
            func whole(_ phases: [Range<Int>]) -> Cell {
                Cell(text: piece.text, center: piece.center, motion: motion, reach: reaches[place], phases: phases, piece: piece, shares: shares?[place])
            }
            func letters(_ side: [Passage], isLead: Bool, _ window: (Int) -> Range<Int>) -> [Cell] {
                singles(piece, reach: reaches[place], shares: shares?[place]).compactMap { number, letter in
                    let window = window(number)
                    guard !window.isEmpty else { return nil }
                    var letter = letter
                    letter.motion = moving(motion, side, place, number, center: letter.center)
                    letter.phases = isLead ? [window, 0..<0, 0..<0] : [0..<0, 0..<0, window]
                    return letter
                }
            }
            guard isSung else {
                // One text, from the first moment to the last one.
                if case .letters(let ms) = entering[place] { cells += letters(arrivals, isLead: true) { comes(place, $0)..<max(comes(place, $0), ms) } }
                cells.append(whole([from..<max(from, until), 0..<0, 0..<0]))
                if case .letters(let ms) = leaving[place] { cells += letters(departures, isLead: true) { ms..<max(ms, goes(place, $0)) } }
                continue
            }
            if case .letters(let ms) = entering[place] { cells += letters(arrivals, isLead: true) { comes(place, $0)..<max(comes(place, $0), ms) } }
            let lead = from..<max(from, start)
            if animation.popOff?.structure == .detachOnly, end > start {
                cells += [whole([lead, 0..<0, 0..<0])] + detached(piece, number: place, shares: shares?[place], reach: reaches[place], motion: motion)
                continue
            }
            if animation.scattersSyllables, end > start {
                cells += [whole([lead, start..<leavesAt(piece), 0..<0])] + scattered(piece, number: place, shares: shares?[place], reach: reaches[place], motion: motion)
                continue
            }
            if let wave = wave(piece, reach: reaches[place], shares: shares?[place], motion: motion, on: own, until: max(end, until)) {
                cells += [whole([lead, 0..<0, wave.end..<max(wave.end, until)])] + wave.cells
            } else {
                cells.append(whole([lead, start..<end, end..<max(end, until)]))
            }
            if !places.isEmpty, case .letters(let ms) = leaving[place] { cells += letters(departures, isLead: false) { ms..<max(ms, goes(place, $0)) } }
        }
        return cells + groups.leaving.map {
            let window = $0.handsOverMs..<max($0.handsOverMs, goes($0.pieces.lowerBound))
            return cell(of: $0, departures, isSung ? [0..<0, 0..<0, window] : [window, 0..<0, 0..<0])
        }
    }

    /// Whether something of a syllable is left when it was sung.
    private var detachesNothing: Bool { !animation.detachesSyllables }
    /// Whether a syllable that was sung looks different from the usual color, so it cannot be one text with the others.
    private var changesSungText: Bool { animation.glowOutline != nil || animation.popOff != nil || animation.scattersSyllables || animation.beats[.fadeSung] != nil || animation.fillEffect == .reverseFade || animation.signatures.contains(where: \.changesSungText) }

    private func rowRanges(_ range: Range<Int>, _ pieces: [KaraokeLineLayout.Piece], _ rows: [CGRect]) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        for place in range {
            // A letter of another font can stand higher, and one text for both would move it.
            if let last = ranges.last, row(of: pieces[place], rows) == row(of: pieces[last.lowerBound], rows), abs(crossing(pieces[place]) - crossing(pieces[last.lowerBound])) < 0.5 {
                ranges[ranges.count - 1] = last.lowerBound..<(place + 1)
            } else {
                ranges.append(place..<(place + 1))
            }
        }
        return ranges
    }

    private func crossing(_ piece: KaraokeLineLayout.Piece) -> Double { isVertical ? piece.center.x : piece.center.y }
}
