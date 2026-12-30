import Foundation

// MARK: - 19k Effects that follow the sound

/// How much a syllable has of the sound, from 0 to 1.
public struct KaraokeSoundLevel: Equatable, Hashable, Sendable {
    /// Of the voice, against the loud parts of its song.
    public var loudness: Double
    /// Of the strongest hit where the syllable starts.
    public var accent: Double

    public init(loudness: Double, accent: Double) { (self.loudness, self.accent) = (min(1, max(0, loudness)), min(1, max(0, accent))) }

    /// For a line whose sound nobody has read yet: long syllables are loud, the middle of a line is louder than its ends, and every other
    /// syllable has a hit. The same line always gets the same levels.
    static func sample(number: Int, startCs: Int, endCs: Int, ofCs total: Int) -> Self {
        let middle = Double(startCs + endCs) / 2 / Double(max(1, total)), length = min(1, Double(max(0, endCs - startCs)) / 60)
        return Self(loudness: 0.25 + 0.4 * sin(.pi * min(1, max(0, middle))) + 0.35 * length, accent: number.isMultiple(of: 2) ? 0.9 : 0.4)
    }
}

/// The loudness and the hits of a stretch of sound, small enough to be saved with a line. An export then needs no audio, and the same
/// line has the same events on every Mac.
public struct KaraokeSoundEnvelope: Codable, Equatable, Hashable, Sendable {
    /// Milliseconds of each value.
    public static let stepMs = 20

    /// When the first value starts: a time of the video, or one from the start of a line.
    public var startMs: Int
    /// From 0 to 100.
    public private(set) var loudness: Data
    public private(set) var accents: Data
    /// Staircase alone requests F0. One rounded MIDI note per step, zero for silence.
    public private(set) var notes: Data?

    public init(startMs: Int, loudness: [Double], accents: [Double]) {
        func bytes(_ values: [Double]) -> Data { Data(values.map { UInt8((100 * min(1, max(0, $0.isFinite ? $0 : 0))).rounded()) }) }
        (self.startMs, self.loudness, self.accents) = (startMs, bytes(loudness), bytes(accents))
    }

    private init(startMs: Int, loudness: Data, accents: Data, notes: Data?) {
        (self.startMs, self.loudness, self.accents) = (startMs, Data(loudness), Data(accents))
        self.notes = notes.map { Data($0) }
    }

    mutating func keepPitch(_ pitch: KaraokePitchContour) {
        notes = Data((0..<loudness.count).map { i in
            let ms = startMs + i * Self.stepMs
            guard let hz = pitch.hertz(atMs: ms) ?? pitch.hertz(atMs: ms + KaraokePitchContour.stepMs), hz.isFinite else { return 0 }
            return UInt8(clamping: Int(KaraokePitchContour.note(hz).rounded()))
        })
    }

    func stairHeight(atMs ms: Int) -> Double? {
        guard let notes, ms >= startMs else { return nil }
        let index = (ms - startMs) / Self.stepMs
        guard notes.indices.contains(index), notes[index] > 0 else { return nil }
        return 5 * min(8, max(1, ((Double(notes[index]) - 36) / 6).rounded()))
    }

    public var endMs: Int { startMs + loudness.count * Self.stepMs }

    /// The same sound for something that starts at a time, with that time as 0.
    public func from(_ ms: Int) -> Self {
        var copy = self
        copy.startMs -= ms
        return copy
    }

    /// What one line needs, with that much on both sides, so the line can still move a little. Its times count from `ms`.
    /// Nil when there is no sound at all.
    public func line(fromMs ms: Int, toMs end: Int, marginMs: Int = 1_000) -> Self? {
        let first = max(0, (ms - marginMs - startMs) / Self.stepMs), last = min(loudness.count, (end + marginMs - startMs) / Self.stepMs + 1)
        guard first < last else { return nil }
        func part(_ data: Data) -> Data { first < data.count ? data[(data.startIndex + first)..<(data.startIndex + min(last, data.count))] : Data() }
        return Self(startMs: startMs + first * Self.stepMs - ms, loudness: part(loudness), accents: part(accents), notes: notes.map(part))
    }

    /// Both sounds in the same times. Where they overlap, this one counts.
    func joined(with other: Self) -> Self {
        let start = min(startMs, other.startMs), count = (max(endMs, other.endMs) - start + Self.stepMs - 1) / Self.stepMs
        func bytes(_ read: (Self) -> Data?) -> Data {
            var all = Data(count: count)
            for part in [other, self] {
                let first = (part.startMs - start) / Self.stepMs
                guard let data = read(part) else { continue }
                for (place, value) in data.enumerated() where first + place < count { all[first + place] = value }
            }
            return all
        }
        let joinedNotes = notes == nil && other.notes == nil ? nil : bytes(\.notes)
        return Self(startMs: start, loudness: bytes { $0.loudness }, accents: bytes { $0.accents }, notes: joinedNotes)
    }

    /// Nil where nobody listened, or listened to less than half.
    public func level(fromMs: Int, toMs: Int) -> KaraokeSoundLevel? {
        func values(_ data: Data, _ from: Int, _ to: Int) -> [Double] {
            let first = max(0, (from - startMs) / Self.stepMs), last = min(data.count, (to - startMs + Self.stepMs - 1) / Self.stepMs)
            return first < last ? data[(data.startIndex + first)..<(data.startIndex + last)].map { Double($0) / 100 } : []
        }
        let length = max(Self.stepMs, toMs - fromMs), sung = values(loudness, fromMs, fromMs + length)
        guard toMs >= startMs, 2 * sung.count * Self.stepMs >= length, let peak = sung.max() else { return nil }
        // A held note that fades out is still a loud one. A hit a little before the letter belongs to it.
        return KaraokeSoundLevel(loudness: (peak + sung.reduce(0, +) / Double(sung.count)) / 2, accent: values(accents, fromMs - 40, min(toMs, fromMs + 160)).max() ?? 0)
    }
}

/// Lets effects of an animation follow the voice or the beat. Every syllable gets a factor for the strength of its effects: 1 for a usual
/// one, more for a loud one, less for a quiet one.
public struct KaraokeAudioReactiveConfig: Codable, Equatable, Hashable, Sendable {
    /// What the effects listen to.
    public enum Driver: String, CaseIterable, Codable, Sendable {
        case loudness, beat
        /// The stronger one of both.
        case both
    }

    /// What changes with it.
    public enum Target: String, CaseIterable, Codable, Sendable {
        /// The second slot, and every other glow: how wide and bright it is.
        case glow
        /// The third slot: how far a syllable grows or jumps.
        case pop
        /// The fourth slot: how many shapes there are, and their size.
        case particles
        /// The fifth slot: how large and clear the shape is.
        case backdrop
    }

    public static let sensitivityRange = 0.0...2.0
    public static let floorRange = 0.25...1.0
    public static let ceilingRange = 1.0...2.0

    public var driver: Driver
    public var targets: Set<Target>
    /// 0 leaves everything as it is.
    public var sensitivity: Double
    /// The factor never gets lower or higher than these.
    public var floor: Double
    public var ceiling: Double

    public init(driver: Driver = .loudness, targets: Set<Target> = Set(Target.allCases), sensitivity: Double = 1, floor: Double = 0.5, ceiling: Double = 1.75) {
        (self.driver, self.targets, self.sensitivity, self.floor, self.ceiling) = (driver, targets, sensitivity, floor, ceiling)
    }

    /// Also for values from a file that someone edited.
    var safe: Self {
        func clamped(_ value: Double, _ range: ClosedRange<Double>, _ usual: Double) -> Double { value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : usual }
        return Self(
            driver: driver, targets: targets, sensitivity: clamped(sensitivity, Self.sensitivityRange, 1), floor: clamped(floor, Self.floorRange, 0.5),
            ceiling: clamped(ceiling, Self.ceilingRange, 1.75)
        )
    }

    /// The factor for one syllable, in whole hundredths.
    public func gain(_ level: KaraokeSoundLevel) -> Double {
        let own = safe, strength = switch driver {
        case .loudness: level.loudness
        case .beat: level.accent
        case .both: max(level.loudness, level.accent)
        }
        return (100 * min(own.ceiling, max(own.floor, 1 + own.sensitivity * (2 * strength - 1)))).rounded() / 100
    }

    // MARK: Storage

    private enum CodingKeys: String, CodingKey { case driver, targets, sensitivity, floor, ceiling }

    /// What this version does not know is left out.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self), usual = Self()
        func number(_ key: CodingKeys, _ usual: Double) -> Double { (try? c.decodeIfPresent(Double.self, forKey: key)) ?? usual }
        self.init(
            driver: (try? c.decodeIfPresent(String.self, forKey: .driver)).flatMap(Driver.init) ?? usual.driver,
            targets: (try? c.decodeIfPresent([String].self, forKey: .targets)).map { Set($0.compactMap(Target.init)) } ?? usual.targets,
            sensitivity: number(.sensitivity, usual.sensitivity), floor: number(.floor, usual.floor), ceiling: number(.ceiling, usual.ceiling)
        )
        self = safe
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(driver, forKey: .driver)
        // In an order, so the same animation is always the same text.
        try c.encode(Target.allCases.filter(targets.contains), forKey: .targets)
        try c.encode(sensitivity, forKey: .sensitivity)
        try c.encode(floor, forKey: .floor)
        try c.encode(ceiling, forKey: .ceiling)
    }
}

// MARK: - In an animation

extension KaraokeAnimation {
    /// What this animation has that can follow the sound.
    public var reactiveTargets: Set<KaraokeAudioReactiveConfig.Target> {
        var targets: Set<KaraokeAudioReactiveConfig.Target> = []
        if !Self.glowBeats.isDisjoint(with: beats.keys) || glowOutline != nil || fillEffect == .dualLayerGlow || fillEffect == .dualBorderNeonTube { targets.insert(.glow) }
        if !Self.popBeats.isDisjoint(with: beats.keys) || popReturn != nil { targets.insert(.pop) }
        if particles != nil || !foodAnimalFX.isEmpty || !thematicFX.isEmpty || hasSyllableSungFX || (hasGuide && guideMotion?.trackKind.isAudioReactive == true) || bounceImpact != nil { targets.insert(.particles) }
        if backdrop != nil { targets.insert(.backdrop) }
        targets.formUnion(signatures.compactMap(\.kind.reactiveTarget))
        return targets
    }

    static let glowBeats: Set<KaraokeBeatEffect> = [.glow, .inkBleedBloom]
    static let popBeats: Set<KaraokeBeatEffect> = [
        .pop, .hop, .elasticSquashStretch, .waveRipple, .heartbeatDoublePulse, .typeJumpHold, .rubberBandStretch,
    ]

    /// The effects of a syllable with another strength. Which ones there are stays the same, and none gets stronger than its own slider goes.
    func scaled(by gain: Double, _ targets: Set<KaraokeAudioReactiveConfig.Target>) -> Self {
        func scaled(_ amount: KaraokeEffectAmount) -> KaraokeEffectAmount { KaraokeEffectAmount(intensity: amount.safe.intensity * gain, speed: amount.speed).safe }
        var copy = self
        for beat in beats.keys where targets.contains(.glow) && Self.glowBeats.contains(beat) || targets.contains(.pop) && Self.popBeats.contains(beat) {
            copy.beats[beat] = beats[beat].map(scaled)
        }
        if targets.contains(.glow) { copy.glowOutline = glowOutline.map { KaraokeVariant($0.kind, scaled($0.amount)) } }
        if targets.contains(.pop) { copy.popReturn = popReturn.map { KaraokeVariant($0.kind, scaled($0.amount)) } }
        // 19n
        copy.signatures = signatures.map { effect in effect.kind.reactiveTarget.map(targets.contains) == true ? effect.scaled(by: gain) : effect }
        // 19w / 19x
        if targets.contains(.particles) {
            copy.foodAnimalFX = foodAnimalFX.map { $0.scaled(by: gain) }
            copy.thematicFX = thematicFX.map { $0.scaled(by: gain) }
            // 20j: what is drawn once for the line is as strong as the line.
            if !packSungFX.isEmpty {
                copy.packSungFX = packSungFX.map { effect in
                    var scaled = effect
                    if !effect.isLineWide { scaled.intensity *= gain }
                    return scaled
                }
            }
            copy.sungFX = sungFX.map { $0.kind.isLineWide ? $0 : $0.scaled(by: gain) }
        }
        return copy
    }
}

extension KaraokeLineAnimator {
    /// How much stronger or weaker the effects of a syllable are. 1 without a sound to follow.
    func gain(_ target: KaraokeAudioReactiveConfig.Target, of piece: KaraokeLineLayout.Piece) -> Double {
        guard let config = animation.audioReactive, config.targets.contains(target) else { return 1 }
        return config.gain(level(of: piece))
    }

    func level(of piece: KaraokeLineLayout.Piece) -> KaraokeSoundLevel {
        sound?.level(fromMs: piece.startCs * 10, toMs: piece.endCs * 10) ?? .sample(number: piece.syllable, startCs: piece.startCs, endCs: piece.endCs, ofCs: durationCs)
    }

    /// The same line with the effects as strong as one syllable is sung.
    func reacting(to piece: KaraokeLineLayout.Piece) -> Self {
        guard let config = animation.audioReactive, piece.endCs > piece.startCs else { return self }
        let gain = config.gain(level(of: piece))
        guard gain != 1 else { return self }
        var copy = self
        copy.animation = animation.scaled(by: gain, config.targets)
        return copy
    }
}
