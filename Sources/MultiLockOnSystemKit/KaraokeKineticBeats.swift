import CoreGraphics
import Foundation

// MARK: - 19h Pop & Return, Glow Outline

/// How a syllable jumps up and comes back.
public enum PopReturnVariant: String, CaseIterable, Codable, Sendable {
    case crispScalePop
    /// With white edges for a moment.
    case popWhiteBorderFlash
    /// Past its size and back a few times, like a spring.
    case elasticOvershoot
    /// With a soft glow below that spreads out.
    case popGlowHalo
    case tiltPop
    /// Letter after letter.
    case perCharacterWavePop
    /// Down first, then up.
    case squashPop
}

/// How a sung syllable loses its inside and keeps its glowing edges, until the end of the line.
public enum GlowOutlineVariant: String, CaseIterable, Codable, Sendable {
    /// Slowly, while it is sung.
    case softDissolveHollow
    /// Thick white edges first.
    case flashFlareToHollow
    case popPlusHollow
    /// The glow beats while the syllable is sung.
    case neonPulseHollow
    /// Only after it was sung.
    case lingerPostSyllable
}

// MARK: - 19h What a sung syllable does

extension KaraokeLineAnimator.Motion {
    mutating func grow(_ track: KaraokeTrack) { scale = scale.merged(with: track, *) }
    mutating func stretch(_ across: KaraokeTrack, _ up: KaraokeTrack) { (wide, tall) = (wide.merged(with: across, *), tall.merged(with: up, *)) }
    mutating func add(_ path: WritableKeyPath<Self, KaraokeTrack>, _ track: KaraokeTrack) { self[keyPath: path] = self[keyPath: path].merged(with: track, +) }
    /// Two effects can hide a text, and one of them is enough.
    /// - Parameter isNew: False for an effect of 19g, whose shadow stays as it was exported before.
    mutating func show(_ track: KaraokeTrack, isNew: Bool = true) { (presence, keepsShadow) = (presence?.merged(with: track, min) ?? track, keepsShadow || isNew) }
}

extension KaraokeLineAnimator {
    /// Values over the time of one syllable.
    private struct Pulse {
        /// Milliseconds of the line.
        let syllable: Range<Int>
        let amount: KaraokeEffectAmount

        /// Times are shares of how long it takes: as long as the syllable, but not much shorter or longer than what an eye follows.
        func curve(_ usual: ClosedRange<Double>, _ points: [(Double, Double)]) -> KaraokeTrack {
            let span = min(max(Double(syllable.count), usual.lowerBound), usual.upperBound) / amount.speed
            return KaraokeTrack(points.map { (syllable.lowerBound + Int(span * $0.0 / 10) * 10, $0.1) })
        }

        /// Around 1, more or less far with its strength.
        func size(_ usual: ClosedRange<Double>, _ points: [(Double, Double)]) -> KaraokeTrack {
            curve(usual, points.map { ($0.0, max(0.2, 1 + ($0.1 - 1) * amount.intensity)) })
        }

        /// Around 0.
        func swing(_ usual: ClosedRange<Double>, _ points: [(Double, Double)]) -> KaraokeTrack { curve(usual, points.map { ($0.0, $0.1 * amount.intensity) }) }
    }

    /// Whether the letters of a syllable go up and down on their own. The syllable then stays where it is.
    var hasRipple: Bool { animation.beats[.waveRipple] != nil && detail.hasLetters }

    func addSungEffects(_ syllable: Range<Int>, _ piece: KaraokeLineLayout.Piece, on line: Motion, _ motion: inout Motion) {
        guard !syllable.isEmpty else { return }
        let start = syllable.lowerBound, end = syllable.upperBound
        func pulse(_ beat: KaraokeBeatEffect) -> Pulse? { animation.beats[beat].map { Pulse(syllable: syllable, amount: $0.safe) } }
        if let swing = pulse(.pendulumSwing) {
            motion.add(\.angle, swing.swing(400...1_200, [(0, 0), (0.2, 12), (0.55, -8), (0.8, 3), (1, 0)]))
            motion.origin = CGPoint(x: piece.center.x, y: piece.center.y - 40 * unit)
        }
        if let heart = pulse(.heartbeatDoublePulse) { motion.grow(heart.size(480...1_200, [(0, 1), (0.12, 1.22), (0.25, 1.04), (0.36, 1.16), (0.5, 1)])) }
        if let strobe = pulse(.strobeFlash)?.amount {
            let beat = min(120, max(40, Int(Double(syllable.count) / 6 / strobe.speed / 10) * 10)), light = min(1, 0.9 * strobe.intensity)
            // A jump starts a hundredth of a second early, and the event before the syllable must not have it.
            let flashes = KaraokeTrack.steps(from: 0, (0..<6).map { (start + 10 + $0 * beat, $0.isMultiple(of: 2) ? light : 0) })
            motion.flash = motion.flash.merged(with: flashes, max)
        }
        if let jump = pulse(.typeJumpHold)?.amount, animation.beats[.hop] == nil, !hasRipple, syllable.count >= 60 {
            let rise = min(syllable.count / 20 * 10, max(20, Int(80 / jump.speed / 10) * 10)), height = 10 * unit * jump.intensity, window = start..<(end + rise)
            if line.slide.changes(in: window).isEmpty, line.hop.changes(in: window).isEmpty {
                motion.add(\.hop, KaraokeTrack([(start, 0), (start + rise, height), (end, height), (end + rise, 0)]))
            }
        }
        if let rubber = pulse(.rubberBandStretch) {
            func track(_ first: Double, _ second: Double) -> KaraokeTrack { rubber.size(240...700, [(0, 1), (0.3, first), (0.65, second), (1, 1)]) }
            motion.stretch(track(1.28, 0.88), track(0.82, 1.14))
        }
        if let jello = pulse(.wobbleJello) { motion.add(\.shear, jello.swing(300...900, [(0, 0), (0.2, 0.18), (0.5, -0.14), (0.78, 0.06), (1, 0)])) }
        if animation.fillEffect == .halftonePopFill {
            let snap = KaraokeTrack([(start, 0), (start + 30, 1)])
            motion.blackEdge = snap
            motion.add(\.outline, snap.map { $0 * 2 * unit })
            motion.drop = snap.map { $0 * 4 * unit }
        }
        pop(syllable, isOdd: !piece.startCs.isMultiple(of: 2), &motion)
        hollow(syllable, &motion)
    }

    private func pop(_ syllable: Range<Int>, isOdd: Bool, _ motion: inout Motion) {
        guard let kind = animation.popReturn?.kind, let amount = animation.popReturn?.amount.safe else { return }
        let pulse = Pulse(syllable: syllable, amount: amount), usual = 200.0...420
        func jump(_ peak: Double) -> KaraokeTrack { pulse.size(usual, [(0, 1), (0.35, peak), (1, 1)]) }
        switch kind {
        case .crispScalePop: motion.grow(jump(1.28))
        case .popWhiteBorderFlash:
            let flash = pulse.curve(usual, [(0, 0), (0.15, 1), (0.4, 1), (1, 0)])
            motion.grow(jump(1.3))
            motion.whiteEdge = flash
            motion.add(\.outline, flash.map { $0 * 2 * unit * amount.intensity })
            motion.add(\.blur, flash.map { $0 * 2 * unit })
        case .elasticOvershoot: motion.grow(pulse.size(320...700, [(0, 1), (0.25, 1.32), (0.5, 0.94), (0.75, 1.04), (1, 1)]))
        case .popGlowHalo: motion.grow(jump(1.2))
        case .tiltPop:
            motion.grow(jump(1.22))
            motion.add(\.angle, pulse.swing(usual, [(0, 0), (0.35, isOdd ? -8 : 8), (1, 0)]))
        // Letters have it one after the other. Without letters of their own, the syllable pops as a whole.
        case .perCharacterWavePop: if !detail.hasLetters { motion.grow(jump(1.28)) }
        case .squashPop:
            func track(_ first: Double, _ second: Double) -> KaraokeTrack { pulse.size(240...500, [(0, 1), (0.2, first), (0.55, second), (1, 1)]) }
            motion.stretch(track(1.12, 0.95), track(0.88, 1.24))
        }
    }

    /// Everything starts a hundredth of a second into the syllable, so the event before it still has all of its letters.
    private func hollow(_ syllable: Range<Int>, _ motion: inout Motion) {
        guard let kind = animation.glowOutline?.kind, let amount = animation.glowOutline?.amount.safe else { return }
        let start = syllable.lowerBound + 10, sung = max(80, syllable.count), blur = 2 * unit * amount.intensity
        func span(_ ms: Int) -> Int { max(30, Int(Double(ms) / amount.speed / 10) * 10) }
        /// From letters with an inside to those without.
        func empty(_ from: Int, _ length: Int) {
            motion.hollow = KaraokeTrack([(from, 0), (from + length, 1)])
            motion.glowEdge = motion.hollow
        }
        /// Thick white edges at once, which then get thin and glow.
        func flare(_ width: Double, _ length: Int) {
            let lit = start + 20, light = KaraokeTrack([(start, 0), (lit, 1), (lit + length / 30 * 10, 1), (lit + length, 0)])
            motion.whiteEdge = motion.whiteEdge.merged(with: light, max)
            motion.add(\.outline, KaraokeTrack([(start, 0), (lit, width * unit * amount.intensity), (lit + length, 0)]))
            motion.add(\.blur, KaraokeTrack([(start, 0), (lit, 3 * unit), (lit + length, blur)]))
        }
        switch kind {
        case .softDissolveHollow:
            empty(start, span(sung))
            motion.add(\.blur, motion.hollow.map { $0 * blur })
        case .flashFlareToHollow:
            let length = span(min(500, max(200, sung)))
            empty(start + 20, length)
            flare(4.5, length)
        case .popPlusHollow:
            let length = span(min(420, max(200, sung)))
            motion.grow(Pulse(syllable: syllable, amount: amount).size(200...420, [(0, 1), (0.35, 1.3), (1, 1)]))
            empty(start + length / 30 * 10, length / 20 * 10)
            flare(2, length)
        case .neonPulseHollow:
            let beat = span(300), beats = min(8, max(1, sung / (2 * beat))), lit = start + 80 // grid: ok milliseconds, not layout
            empty(start, 80)
            var glow: [(ms: Int, value: Double)] = [(start, 0), (lit, blur)]
            for number in 1...(2 * beats) { glow.append((lit + number * beat, number.isMultiple(of: 2) ? blur : 2.5 * blur)) }
            motion.add(\.blur, KaraokeTrack(glow))
        case .lingerPostSyllable:
            empty(syllable.upperBound, span(400))
            motion.add(\.blur, motion.hollow.map { $0 * blur })
        }
    }
}
