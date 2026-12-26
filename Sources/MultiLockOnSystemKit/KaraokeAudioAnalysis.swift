import Accelerate
import Foundation

// MARK: - 19k What karaoke needs to know about its sound

/// Beats at the same distance from each other, with thinner lines between them.
public struct KaraokeBeatGrid: Codable, Equatable, Hashable, Sendable {
    public static let bpmRange = 40.0...240.0
    /// Parts of a beat: quarters, eighths, triplets and sixteenths.
    public static let subdivisions = [1, 2, 3, 4]

    /// Beats per minute, in hundredths.
    public private(set) var bpm: Double
    /// When one of the beats is, in milliseconds of the video. Always the first one after 0.
    public private(set) var offsetMs: Double
    public var subdivision: Int { didSet { if !Self.subdivisions.contains(subdivision) { subdivision = oldValue } } }

    public init(bpm: Double, offsetMs: Double = 0, subdivision: Int = 1) {
        self.bpm = bpm.isFinite ? (100 * min(max(bpm, Self.bpmRange.lowerBound), Self.bpmRange.upperBound)).rounded() / 100 : 120
        self.subdivision = Self.subdivisions.contains(subdivision) ? subdivision : 1
        let beat = 60_000 / self.bpm, rest = (offsetMs.isFinite ? offsetMs : 0).truncatingRemainder(dividingBy: beat)
        self.offsetMs = rest < 0 ? rest + beat : rest
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            bpm: try c.decode(Double.self, forKey: .bpm), offsetMs: (try? c.decodeIfPresent(Double.self, forKey: .offsetMs)) ?? 0,
            subdivision: (try? c.decodeIfPresent(Int.self, forKey: .subdivision)) ?? 1
        )
    }

    public var beatMs: Double { 60_000 / bpm }

    /// The same beats, all of them earlier or later.
    public func moved(byMs delta: Double) -> Self { Self(bpm: bpm, offsetMs: offsetMs + delta, subdivision: subdivision) }

    /// Another tempo. The beat next to a moment stays where it is, so the grid does not jump there.
    public func with(bpm: Double, keepingMs ms: Double) -> Self { Self(bpm: bpm, offsetMs: nearestBeat(to: ms), subdivision: subdivision) }

    private func nearestBeat(to ms: Double) -> Double { offsetMs + ((ms - offsetMs) / beatMs).rounded() * beatMs }

    public struct Line: Equatable, Sendable {
        public var ms: Double
        /// False for a part of a beat.
        public var isBeat: Bool
    }

    /// The lines between two times, in order. Nothing when they are so close that they would be one area.
    public func lines(fromMs start: Double, toMs end: Double, limit: Int = 400) -> [Line] {
        let step = beatMs / Double(subdivision), first = Int(((start - offsetMs) / step).rounded(.up)), last = Int(((end - offsetMs) / step).rounded(.down))
        guard first <= last, last - first < limit else { return [] }
        return (first...last).map { Line(ms: offsetMs + Double($0) * step, isBeat: $0.isMultiple(of: subdivision)) }
    }

    /// The next line of the grid when it is at most that far away, and otherwise the same time.
    public func snapped(_ ms: Double, withinMs reach: Double) -> Double {
        let step = beatMs / Double(subdivision), line = offsetMs + ((ms - offsetMs) / step).rounded() * step
        return abs(line - ms) <= reach ? line : ms
    }
}

/// Finds a tempo from taps: a straight line through all of them, so one late tap changes little.
public struct KaraokeTapTempo: Equatable, Sendable {
    /// After a pause as long as this, the next tap starts anew.
    public static let pauseMs = 2_000.0
    static let most = 32

    private(set) var taps: [Double] = []

    public init() {}

    public var count: Int { taps.count }

    /// - Parameter ms: A time of the sound while it plays, so its speed does not matter. Any clock will do otherwise.
    public mutating func tap(atMs ms: Double) {
        if let last = taps.last, ms <= last || ms - last > Self.pauseMs { taps = [] }
        taps = Array((taps + [ms]).suffix(Self.most))
    }

    /// Nil until the third tap. The offset is a time of the clock of the taps.
    public var grid: KaraokeBeatGrid? {
        guard taps.count > 2, let first = taps.first else { return nil }
        // Someone can miss a beat, so each tap has the number of the beat that it is on.
        let gaps = zip(taps.dropFirst(), taps).map { $0 - $1 }.sorted(), usual = gaps[gaps.count / 2]
        var numbers = [0.0]
        for (next, last) in zip(taps.dropFirst(), taps) { numbers.append(numbers[numbers.count - 1] + max(1, ((next - last) / usual).rounded())) }
        let count = Double(taps.count), times = taps.map { $0 - first }, middle = (x: numbers.reduce(0, +) / count, y: times.reduce(0, +) / count)
        let spread = numbers.reduce(0) { $0 + ($1 - middle.x) * ($1 - middle.x) }
        let beat = zip(numbers, times).reduce(0) { $0 + ($1.0 - middle.x) * ($1.1 - middle.y) } / spread
        guard beat > 0 else { return nil }
        return KaraokeBeatGrid(bpm: 60_000 / beat, offsetMs: first + middle.y - beat * middle.x)
    }
}

/// The height of a voice over time.
public struct KaraokePitchContour: Equatable, Sendable {
    public static let stepMs = 10

    public var startMs: Int
    /// Hertz, one for each step. 0 where nobody sings a note.
    public var values: [Float]

    public init(startMs: Int, values: [Float]) { (self.startMs, self.values) = (startMs, values) }

    public var endMs: Int { startMs + values.count * Self.stepMs }

    /// Notes as a piano counts them, from 69 for an A of 440 Hz.
    public static func note(_ hertz: Double) -> Double { 69 + 12 * log2(hertz / 440) }

    /// `A4`, `F♯3`
    public static func name(_ hertz: Double) -> String {
        guard hertz > 0, hertz.isFinite else { return "–" }
        let note = Int(note(hertz).rounded()), names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]
        return "\(names[(note % 12 + 12) % 12])\(Int((Double(note) / 12).rounded(.down)) - 1)"
    }

    /// The lowest and the highest note, without the few that are far from all others.
    public var range: ClosedRange<Double>? {
        let notes = values.filter { $0 > 0 }.map { Self.note(Double($0)) }.sorted()
        guard let first = notes.first, let last = notes.last else { return nil }
        guard notes.count > 40 else { return first...last }
        return notes[notes.count / 50]...notes[notes.count - 1 - notes.count / 50]
    }

    public func hertz(atMs ms: Int) -> Double? {
        let place = (ms - startMs) / Self.stepMs
        return ms >= startMs && values.indices.contains(place) && values[place] > 0 ? Double(values[place]) : nil
    }

    /// Parts without a pause, as places in `values`.
    public var runs: [Range<Int>] {
        var runs: [Range<Int>] = [], start: Int?
        for place in 0...values.count {
            let isVoiced = place < values.count && values[place] > 0
            if isVoiced, start == nil { start = place }
            if !isVoiced, let from = start { (runs, start) = (runs + [from..<place], nil) }
        }
        return runs
    }
}

// MARK: - The mathematics

/// Tempo, pitch and loudness of a sound, with nothing but Accelerate. The same samples always give the same numbers.
public enum KaraokeAudioAnalysis {
    public static let sampleRate = 16_000
    /// 10 ms: how far apart two frames are, for everything here.
    static let hop = sampleRate / 100
    /// A song is never longer than this.
    public static let maxSpanMs = 360_000

    // MARK: Loudness

    /// The strength of every 10 ms, over the 30 ms around them.
    static func rms(_ samples: [Float]) throws -> [Float] {
        let wide = 3 * hop
        return try (0..<(samples.count / hop)).map { frame in
            if frame.isMultiple(of: 4_096) { try Task.checkCancellation() }
            let start = max(0, frame * hop - hop), end = min(samples.count, start + wide)
            return samples.withUnsafeBufferPointer { vDSP.rootMeanSquare(UnsafeBufferPointer(rebasing: $0[start..<end])) }
        }
    }

    /// From 0 to 1, where 1 is as loud as the loud parts of this sound. Ears hear twice the pressure as about half as loud again.
    static func loudness(_ rms: [Float]) -> [Double] {
        let sorted = rms.sorted()
        guard let peak = sorted.last, peak > 1e-5 else { return rms.map { _ in 0 } }
        let loud = Double(max(sorted[sorted.count * 95 / 100], peak / 8))
        return rms.map { min(1, pow(Double($0) / loud, 0.6)) }
    }

    /// Loudness of the voice and hits of the music, for effects that follow them.
    /// - Parameters:
    ///   - voice: The dry vocals, or the whole sound when nobody separated them.
    ///   - music: The whole sound. Empty for the same as `voice`.
    public static func envelope(voice: [Float], music: [Float] = [], startMs: Int, includePitch: Bool = false) throws -> KaraokeSoundEnvelope {
        let loud = try loudness(rms(voice)), onsets = try onsetStrength(music.isEmpty ? voice : music), sorted = onsets.filter { $0 > 0 }.sorted()
        let strong = Double(sorted.isEmpty ? 0 : sorted[sorted.count * 98 / 100]), each = KaraokeSoundEnvelope.stepMs / 10, count = (loud.count + each - 1) / each
        func steps(_ values: [Double]) -> [Double] { (0..<count).map { step in values[min(values.count, step * each)..<min(values.count, (step + 1) * each)].max() ?? 0 } }
        var result = KaraokeSoundEnvelope(startMs: startMs, loudness: steps(loud), accents: steps(strong > 0 ? onsets.map { Double($0) / strong } : onsets.map { _ in 0 }))
        if includePitch { result.keepPitch(try pitch(voice, startMs: startMs)) }
        return result
    }

    // MARK: Tempo

    private static let onsetWindow = 512
    /// The spectrum gets stronger as soon as a hit is in the window, which is this much before its middle.
    private static let onsetLeadMs = 6.0

    /// How much new sound there is every 10 ms: what got louder, in 24 bands, without what is there all the time.
    static func onsetStrength(_ samples: [Float]) throws -> [Float] {
        let size = onsetWindow, half = size / 2, frames = samples.count / hop
        guard frames > 2, let setup = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(size), .FORWARD) else { return [Float](repeating: 0, count: max(0, frames)) }
        defer { vDSP_DFT_DestroySetup(setup) }
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        // Every band is a little wider than the one below it.
        var edges = (0...24).map { Int((2 * pow(Double(half) / 2, Double($0) / 24)).rounded()) }
        for place in edges.indices.dropFirst() { edges[place] = min(half, max(edges[place], edges[place - 1] + 1)) }
        let bands = edges.count - 1
        var input = [Float](repeating: 0, count: size), even = [Float](repeating: 0, count: half), odd = even, real = even, imaginary = even
        var last = [Float](repeating: 0, count: bands), flux = [Float](repeating: 0, count: frames)
        for frame in 0..<frames {
            if frame.isMultiple(of: 512) { try Task.checkCancellation() }
            let first = frame * hop + hop / 2 - half
            for place in 0..<size { input[place] = samples.indices.contains(first + place) ? samples[first + place] * window[place] : 0 }
            for place in 0..<half { (even[place], odd[place]) = (input[2 * place], input[2 * place + 1]) }
            vDSP_DFT_Execute(setup, even, odd, &real, &imaginary)
            var gained: Float = 0
            for band in 0..<bands {
                var power: Float = 0
                for bin in edges[band]..<edges[band + 1] where bin > 0 { power += real[bin] * real[bin] + imaginary[bin] * imaginary[bin] }
                // Between the loudness and its logarithm: quiet hits count, and strong ones still stand out.
                let level = (power / Float(edges[band + 1] - edges[band])).squareRoot().squareRoot()
                if frame > 0 { gained += max(0, level - last[band]) }
                last[band] = level
            }
            flux[frame] = gained / Float(bands)
        }
        // What is left above the usual level of half a second around it.
        var sums = [Float](repeating: 0, count: frames + 1)
        for frame in 0..<frames { sums[frame + 1] = sums[frame] + flux[frame] }
        return flux.indices.map { frame in
            let start = max(0, frame - 25), end = min(frames, frame + 26)
            return max(0, flux[frame] - (sums[end] - sums[start]) / Float(end - start))
        }
    }

    /// The tempo and the first beat of a sound. Nil for one without a beat, or shorter than four seconds.
    public static func beatGrid(_ samples: [Float], startMs: Int) throws -> KaraokeBeatGrid? {
        try beatGrid(onsets: onsetStrength(samples), startMs: startMs)
    }

    static func beatGrid(onsets: [Float], startMs: Int) throws -> KaraokeBeatGrid? {
        let count = onsets.count, longest = 100
        guard count >= 400, vDSP.maximum(onsets) > 1e-3 else { return nil }
        // Without its usual level, so noise is not like itself at all.
        let changes = vDSP.add(-vDSP.mean(onsets), onsets)
        /// How much the sound is like itself some time later, against how much it is like itself.
        func similarity(_ lag: Int) -> Double {
            guard lag < count else { return 0 }
            return Double(changes.withUnsafeBufferPointer { vDSP.dot(UnsafeBufferPointer(rebasing: $0[0..<(count - lag)]), UnsafeBufferPointer(rebasing: $0[lag...])) }) / Double(count - lag)
        }
        let own = similarity(0)
        guard own > 0 else { return nil }
        // From 60 to 200 beats a minute, and two beats further. A hit is a few frames long.
        let raw = (0...(2 * longest + 3)).map { similarity($0) / own }
        try Task.checkCancellation()
        func likeness(_ lag: Int) -> Double { lag > 2 && lag < raw.count - 2 ? raw[(lag - 2)...(lag + 2)].reduce(0, +) : 0 }
        /// Most songs are around 120, so that decides between a tempo and its half.
        func score(_ lag: Int) -> Double {
            let octaves = log2(6_000 / Double(lag) / 120)
            return (likeness(lag) + 0.5 * likeness(2 * lag)) * exp(-0.5 * octaves * octaves / 0.81)
        }
        guard var best = (30...longest).max(by: { score($0) < score($1) }), likeness(best) > 0.1 else { return nil }
        // When every half beat is as strong as a whole one, the half ones are the beats. Three of them can look like two slower beats.
        for (share, needed) in [(1.0 / 2, 0.96), (2.0 / 3, 1.02)] {
            let middle = Int((Double(best) * share).rounded())
            if let faster = (max(30, middle - 1)...max(30, middle + 1)).max(by: { likeness($0) < likeness($1) }), middle >= 29, likeness(faster) > needed * likeness(best) { best = faster }
        }
        // Over a whole song, a tempo that is a little wrong gets out of step. The right one stays in step the longest.
        let usual = Double(best)
        func strength(_ period: Double) -> (sum: Double, turn: Double) {
            var sum = 0.0, turn = 0.0
            for harmonic in 1...4 {
                let step = 2 * Double.pi * Double(harmonic) / period
                var (x, y) = (0.0, 0.0)
                for (frame, value) in onsets.enumerated() where value > 0 { (x, y) = (x + Double(value) * cos(step * Double(frame)), y + Double(value) * sin(step * Double(frame))) }
                sum += (x * x + y * y).squareRoot()
                if harmonic == 1 { turn = atan2(y, x) }
            }
            return (sum, turn)
        }
        func refined(around middle: Double, by reach: Double, steps: Int) throws -> Double {
            try Task.checkCancellation()
            return (-steps...steps).map { middle + reach * Double($0) / Double(steps) }.max { strength($0).sum < strength($1).sum } ?? middle
        }
        var period = try refined(around: usual, by: 2, steps: 32)
        for reach in [0.0625, 0.01, 0.0015] { period = try refined(around: period, by: reach, steps: 6) }
        // Where the beats are: the place that collects the most.
        func collected(_ phase: Double) -> Double {
            var sum = 0.0, place = phase
            while place < Double(count - 1) {
                let frame = Int(place), part = Float(place - Double(frame))
                if frame >= 0 { sum += Double(onsets[frame] * (1 - part) + onsets[frame + 1] * part) }
                place += period
            }
            return sum
        }
        let steps = Int((period * 4).rounded()), phase = (0..<steps).map { period * Double($0) / Double(steps) }.max { collected($0) < collected($1) } ?? 0
        return KaraokeBeatGrid(bpm: 6_000 / period, offsetMs: Double(startMs) + phase * 10 + 5 + onsetLeadMs)
    }

    // MARK: Pitch

    /// What a voice sings, from the lowest bass to the highest soprano.
    static let voiceHertz = 65.0...1_050.0
    private static let pitchWindow = 640

    /// The fundamental frequency of a voice, after YIN: the shift at which a wave is most like itself. Best with dry vocals.
    public static func pitch(_ samples: [Float], startMs: Int) throws -> KaraokePitchContour {
        let frames = samples.count / hop, wide = pitchWindow, longest = Int(Double(sampleRate) / voiceHertz.lowerBound) + 1, shortest = Int(Double(sampleRate) / voiceHertz.upperBound)
        guard frames > 0 else { return KaraokePitchContour(startMs: startMs, values: []) }
        // A note is as long as its window, so what is before and after the sound counts as silence.
        let pad = (wide + longest) / 2, sound = [Float](repeating: 0, count: pad) + samples + [Float](repeating: 0, count: pad + hop + 1)
        let loud = try rms(samples), gate = max(1e-4, (loud.max() ?? 0) * 0.03)
        var values = [Float](repeating: 0, count: frames), products = [Float](repeating: 0, count: longest + 1), powers = products, difference = [Double](repeating: 1, count: longest + 1)
        var squares = [Float](repeating: 0, count: wide + longest)
        for frame in 0..<frames {
            if frame.isMultiple(of: 256) { try Task.checkCancellation() }
            guard loud[frame] > gate else { continue }
            sound.withUnsafeBufferPointer { sound in
                let start = sound.baseAddress! + frame * hop + hop / 2
                // The wave times itself, for every shift.
                vDSP_conv(start, 1, start, 1, &products, 1, vDSP_Length(longest + 1), vDSP_Length(wide))
                vDSP_vsq(start, 1, &squares, 1, vDSP_Length(wide + longest))
            }
            var power = vDSP.sum(squares[0..<wide])
            let own = Double(power)
            for lag in 0...longest {
                powers[lag] = power
                if lag < longest { power += squares[lag + wide] - squares[lag] }
            }
            var sum = 0.0
            for lag in 1...longest {
                let value = max(0, own + Double(powers[lag]) - 2 * Double(products[lag]))
                sum += value
                difference[lag] = sum > 0 ? value * Double(lag) / sum : 1
            }
            // The first valley that is deep enough. A deeper one further on is mostly an octave below.
            var found: Int?, lag = shortest
            while lag < longest, found == nil {
                if difference[lag] < 0.15 {
                    while lag + 1 < longest, difference[lag + 1] < difference[lag] { lag += 1 }
                    found = lag
                }
                lag += 1
            }
            if found == nil, let lowest = (shortest..<longest).min(by: { difference[$0] < difference[$1] }), difference[lowest] < 0.3 { found = lowest }
            guard let place = found, place > 1 else { continue }
            let (a, b, c) = (difference[place - 1], difference[place], difference[place + 1]), curve = a - 2 * b + c
            let exact = Double(place) + (curve > 0 ? min(0.5, max(-0.5, (a - c) / (2 * curve))) : 0), hertz = Double(sampleRate) / exact
            if voiceHertz.contains(hertz) { values[frame] = Float(hertz) }
        }
        return KaraokePitchContour(startMs: startMs, values: smooth(values))
    }

    /// Takes single jumps out, and notes that are too short to be sung.
    private static func smooth(_ values: [Float]) -> [Float] {
        var smooth = values
        for place in values.indices where values[place] > 0 {
            let near = values[max(0, place - 2)...min(values.count - 1, place + 2)].filter { $0 > 0 }.sorted()
            // Only a jump is wrong. A glide keeps its own values.
            if let middle = near.isEmpty ? nil : near[near.count / 2], abs(log2(values[place] / middle)) > 0.25 { smooth[place] = middle }
        }
        for run in KaraokePitchContour(startMs: 0, values: smooth).runs where run.count < 5 { for place in run { smooth[place] = 0 } }
        return smooth
    }
}

// MARK: - What was found already

/// Reads sounds away from the main thread and keeps what it found, so opening a line again costs nothing.
public actor KaraokeAudioAnalyzer {
    private struct Key: Hashable {
        var sources: [String]
        var revision: Int
        var startMs: Int
        var endMs: Int
    }

    private let capacity: Int
    private var pitches: [(key: Key, value: KaraokePitchContour)] = []
    private var envelopes: [(key: Key, value: KaraokeSoundEnvelope)] = []
    private var grids: [(key: Key, value: KaraokeBeatGrid?)] = []

    public init(capacity: Int = 48) { self.capacity = max(1, capacity) }

    /// Reads mono samples at `KaraokeAudioAnalysis.sampleRate` between two times.
    public typealias Reader = @Sendable (_ startMs: Int, _ endMs: Int) async throws -> [Float]

    public func pitch(of source: String, revision: Int = 0, fromMs start: Int, toMs end: Int, read: Reader) async throws -> KaraokePitchContour {
        let key = Key(sources: [source], revision: revision, startMs: start, endMs: end)
        if let known = pitches.first(where: { $0.key == key }) { return known.value }
        let found = try await Self.pitch(try await read(start, end), startMs: start)
        pitches = Array((pitches + [(key, found)]).suffix(capacity))
        return found
    }

    public func beatGrid(of source: String, revision: Int = 0, fromMs start: Int, toMs end: Int, read: Reader) async throws -> KaraokeBeatGrid? {
        let end = min(end, start + KaraokeAudioAnalysis.maxSpanMs), key = Key(sources: [source], revision: revision, startMs: start, endMs: end)
        if let known = grids.first(where: { $0.key == key }) { return known.value }
        let found = try await Self.beatGrid(try await read(start, end), startMs: start)
        grids = Array((grids + [(key, found)]).suffix(capacity))
        return found
    }

    /// - Parameter music: Nil for a sound whose voice nobody separated.
    public func envelope(
        ofVoice voice: String, music: String?, revision: Int = 0, fromMs start: Int, toMs end: Int, includePitch: Bool = false, readVoice: Reader, readMusic: Reader?
    ) async throws -> KaraokeSoundEnvelope {
        let end = min(end, start + KaraokeAudioAnalysis.maxSpanMs), key = Key(sources: [voice, music ?? ""], revision: revision, startMs: start, endMs: end)
        if let known = envelopes.first(where: { $0.key == key && ($0.value.notes != nil) == includePitch }) { return known.value }
        let found = try await Self.envelope(try await readVoice(start, end), music: try await readMusic?(start, end) ?? [], startMs: start, includePitch: includePitch)
        envelopes = Array((envelopes + [(key, found)]).suffix(capacity))
        return found
    }

    @concurrent private nonisolated static func pitch(_ samples: [Float], startMs: Int) async throws -> KaraokePitchContour { try KaraokeAudioAnalysis.pitch(samples, startMs: startMs) }
    @concurrent private nonisolated static func beatGrid(_ samples: [Float], startMs: Int) async throws -> KaraokeBeatGrid? { try KaraokeAudioAnalysis.beatGrid(samples, startMs: startMs) }
    @concurrent private nonisolated static func envelope(_ voice: [Float], music: [Float], startMs: Int, includePitch: Bool) async throws -> KaraokeSoundEnvelope {
        try KaraokeAudioAnalysis.envelope(voice: voice, music: music, startMs: startMs, includePitch: includePitch)
    }
}
