import Foundation

// MARK: - 19k Syllables from a key that is held

/// A line with new times for its syllables. All of it is one change.
public struct KaraokeLineTake: Equatable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var karaoke: CueKaraoke

    public init(startMs: Int, endMs: Int, karaoke: CueKaraoke) { (self.startMs, self.endMs, self.karaoke) = (startMs, endMs, karaoke) }

    public var totalCs: Int { max(0, (endMs - startMs) / 10) }

    /// The same line with one divider a little earlier or later. Nil when it cannot go there.
    /// - Parameters:
    ///   - isTight: Whether the syllables fill all of the line. Its first and last divider are then the line itself.
    ///   - room: Where the line may be.
    public func nudging(boundary index: Int, byCs delta: Int, isTight: Bool, room: ClosedRange<Int>) -> Self? {
        var copy = self
        if isTight, index == 0 || index == karaoke.syllables.count, let first = karaoke.syllables.indices.first, let last = karaoke.syllables.indices.last {
            if index == 0 {
                copy.startMs = max(room.lowerBound, startMs + 10 * min(delta, karaoke.syllables[first].durationCs - 1))
                copy.karaoke.syllables[first].durationCs -= (copy.startMs - startMs) / 10
            } else {
                copy.endMs = min(room.upperBound, endMs + 10 * max(delta, 1 - karaoke.syllables[last].durationCs))
                copy.karaoke.syllables[last].durationCs += (copy.endMs - endMs) / 10
            }
        } else if karaoke.boundaries.indices.contains(index) {
            copy.karaoke = karaoke.movingBoundary(index, toCs: karaoke.boundaries[index] + delta, totalCs: totalCs)
        }
        return copy == self ? nil : copy
    }
}

/// Times the syllables of a line while it plays: a key goes down when a syllable starts and up when it ends. A short tap has no end of
/// its own, so the syllable then lasts until the next one. Nothing of the line changes until the whole take is there.
public struct KaraokeTapRecorder: Equatable, Sendable {
    /// Whoever holds the key at least this long also says when the syllable ends.
    public static let holdMs = 130
    /// A pause that is shorter than this comes from the finger and not from the song.
    public static let pauseMs = 60
    /// How far a syllable goes to a beat at most.
    public static let snapMs = 60.0

    public struct Tap: Equatable, Sendable {
        public var downMs: Int
        /// Nil while the key is held.
        public var upMs: Int?
    }

    /// What the line had before.
    public let line: KaraokeLineTake
    /// Whether the syllables fill all of the line, as on the Karaoke page. The line then starts and ends with them, and a pause belongs to
    /// the syllable before it.
    public let isTight: Bool
    /// Where the line may be, without running into its neighbors.
    public let room: ClosedRange<Int>
    public private(set) var taps: [Tap] = []
    /// The syllables that someone sings, by their place in the line.
    private let sung: [Int]

    /// Nil for a line without syllables, and for one with locked times.
    /// - Parameter room: Nil for only the time that the line has.
    public init?(_ line: KaraokeLineTake, isTight: Bool = false, room: ClosedRange<Int>? = nil, locks: CueLockFlags = []) {
        let sung = line.karaoke.syllables.indices.filter { !line.karaoke.syllables[$0].isPause && line.karaoke.syllables[$0].isSung }
        guard locks.canMutateTiming, !sung.isEmpty, line.endMs > line.startMs else { return nil }
        (self.line, self.isTight, self.sung) = (line, isTight, sung)
        self.room = min(room?.lowerBound ?? line.startMs, line.startMs)...max(room?.upperBound ?? line.endMs, line.endMs)
    }

    // MARK: The key

    public var count: Int { sung.count }
    public var isHolding: Bool { taps.last.map { $0.upMs == nil } ?? false }
    public var isComplete: Bool { taps.count == sung.count && !isHolding }
    /// The syllable that is sung right now, by its place in the line.
    public var current: Int? { isHolding ? sung[taps.count - 1] : nil }
    /// The one that the next press starts.
    public var next: Int? { taps.count < sung.count ? sung[taps.count] : nil }

    /// - Returns: Whether a syllable started. Not after the last one, and not at a time before the last press.
    @discardableResult public mutating func press(atMs ms: Int) -> Bool {
        let ms = min(max(ms, room.lowerBound), room.upperBound)
        guard taps.count < sung.count, taps.last.map({ ms >= $0.downMs + 10 }) ?? true else { return false }
        release(atMs: ms)
        taps.append(Tap(downMs: ms))
        return true
    }

    public mutating func release(atMs ms: Int) {
        guard isHolding else { return }
        taps[taps.count - 1].upMs = min(max(ms, taps[taps.count - 1].downMs), room.upperBound)
    }

    /// Takes the last syllable back, so it can be sung again.
    public mutating func undoLast() { _ = taps.popLast() }

    // MARK: The take

    /// The line with the times of all taps. Syllables that nobody tapped stay where they are, or share what is left of the line.
    /// - Parameter grid: Pulls the start of a syllable to a beat close to it.
    /// - Returns: Nil without a tap.
    public func take(snappingTo grid: KaraokeBeatGrid? = nil) -> KaraokeLineTake? {
        guard let first = taps.first else { return nil }
        let old = line.karaoke.boundaries.map { line.startMs + $0 * 10 }, count = sung.count
        func snapped(_ ms: Int) -> Int { min(max(Int((grid?.snapped(Double(ms), withinMs: Self.snapMs) ?? Double(ms)).rounded()), room.lowerBound), room.upperBound) }
        var starts = taps.map { snapped($0.downMs) }, ends: [Int?] = taps.map { tap in tap.upMs.flatMap { $0 - tap.downMs >= Self.holdMs ? $0 : nil } }
        // What was not sung again.
        if taps.count < count {
            let rest = sung[taps.count...], from = ends[taps.count - 1] ?? (starts[taps.count - 1] + 10)
            if old[rest[rest.startIndex]] >= from {
                for place in rest { (starts, ends) = (starts + [old[place]], ends + [old[place + 1]]) }
            } else {
                // A tap without an end keeps its old length here, because nothing comes to end it.
                let usual = 10 * line.karaoke.syllables[sung[taps.count - 1]].durationCs, stop = max(line.endMs, from)
                let begin = ends[taps.count - 1] ?? min(starts[taps.count - 1] + max(10, usual), max(from, stop - 10 * rest.count))
                let lengths = rest.map { Double(max(1, line.karaoke.syllables[$0].durationCs)) }, all = lengths.reduce(0, +)
                var gone = 0.0
                for length in lengths {
                    starts.append(begin + Int(Double(stop - begin) * gone / all))
                    ends.append(nil)
                    gone += length
                }
            }
        }
        // The line grows with its song, as far as there is room.
        let start = isTight ? max(room.lowerBound, (starts[0] + 5) / 10 * 10) : min(line.startMs, max(room.lowerBound, snapped(first.downMs) / 10 * 10))
        var end = isTight ? ends[count - 1] ?? max(line.endMs, starts[count - 1] + 10) : max(line.endMs, ends[count - 1] ?? starts[count - 1] + 10)
        end = min(max(end, start + 10 * count), max(room.upperBound, start + 10 * count))
        let total = (end - start) / 10
        func cs(_ ms: Int) -> Int { Int((Double(ms - start) / 10).rounded()) }
        // Every syllable keeps at least a hundredth of a second.
        var places = starts.map(cs)
        for place in places.indices { places[place] = max(places[place], place == 0 ? 0 : places[place - 1] + 1) }
        for place in places.indices.reversed() { places[place] = min(places[place], (place == count - 1 ? total : places[place + 1]) - 1) }
        var karaoke = line.karaoke
        (karaoke.leadCs, karaoke.syllables) = (isTight ? 0 : places[0], [])
        for (place, syllable) in line.karaoke.syllables.enumerated() where !syllable.isPause {
            var syllable = syllable
            guard let number = sung.firstIndex(of: place) else {
                // Spaces and tags of an imported line take no time.
                syllable.durationCs = 0
                karaoke.syllables.append(syllable)
                continue
            }
            let next = number == count - 1 ? total : places[number + 1]
            var stop = ends[number].map { min(next, max(places[number] + 1, cs($0))) } ?? next
            if number < count - 1, next - stop < Self.pauseMs / 10 || isTight { stop = next }
            if number == count - 1, isTight { stop = total }
            syllable.durationCs = stop - places[number]
            karaoke.syllables.append(syllable)
            if number < count - 1, next > stop { karaoke.syllables.append(.init(text: "", durationCs: next - stop)) }
        }
        return KaraokeLineTake(startMs: start, endMs: isTight ? start + total * 10 : end, karaoke: karaoke)
    }
}

extension CueKaraoke.Syllable {
    /// Time in which nobody sings, and nothing else.
    public var isPause: Bool { text.isEmpty && joinsLast != true && furigana == nil && overrides == nil }
    /// Not a space or a tag of an imported line.
    public var isSung: Bool { joinsLast == true || !text.allSatisfy(\.isWhitespace) }
}

// MARK: - The keys

/// What a key does with the line on the Karaoke page, after the audio keys of Aegisub.
public enum KaraokeTimingKey: Equatable, Hashable, Sendable {
    case playSyllable, playLine
    /// The time around the chosen divider.
    case playBefore, playAfter
    case previousSyllable, nextSyllable
    case scrollLeft, scrollRight
    /// In hundredths of a second.
    case nudge(Int)
    /// Keeps the changes and goes on with the next line.
    case commitAndAdvance, previousLine
    case record
    // While a take is recorded.
    case tap, takeBack, finish, cancel

    /// How much is played before or after a divider.
    public static let aroundMs = 300

    /// - Parameters:
    ///   - code: The key itself, for those without a letter.
    ///   - key: Its letter, in lowercase.
    public init?(code: UInt16, key: String, shift: Bool, isRecording: Bool) {
        let found: Self? = switch (code, isRecording) {
        case (49, true): .tap
        case (51, true), (117, true): .takeBack
        case (36, true), (76, true): .finish
        case (53, true): .cancel
        case (_, true): nil
        case (123, _): .nudge(shift ? -5 : -1)
        case (124, _): .nudge(shift ? 5 : 1)
        case (36, _), (76, _): shift ? .previousLine : .commitAndAdvance
        default: switch key {
            case "s": .playSyllable
            case "r": .playLine
            case "q": .playBefore
            case "w": .playAfter
            case "z": .previousSyllable
            case "x": .nextSyllable
            case "a": .scrollLeft
            case "f": .scrollRight
            case "g": shift ? .previousLine : .commitAndAdvance
            case "t": .record
            default: nil
            }
        }
        guard let found else { return nil }
        self = found
    }

    /// Whether holding the key does it again and again.
    public var repeats: Bool {
        switch self {
        case .nudge, .previousSyllable, .nextSyllable, .scrollLeft, .scrollRight: true
        default: false
        }
    }
}
