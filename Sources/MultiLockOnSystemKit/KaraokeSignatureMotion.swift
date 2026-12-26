import CoreGraphics
import Foundation

// MARK: - 19n How the text moves with a signature effect

extension KaraokeLineAnimator {
    /// Points of a track in the line, without two at the same time. The later one wins.
    func course(_ points: [(ms: Int, value: Double)]) -> KaraokeTrack {
        var kept: [(ms: Int, value: Double)] = []
        for point in points {
            let ms = min(max(0, point.ms), durationMs) / 10 * 10
            if let last = kept.last, last.ms >= ms { kept[kept.count - 1].value = point.value } else { kept.append((ms, point.value)) }
        }
        return KaraokeTrack(kept)
    }

    // MARK: All of the line

    /// What the line does as one body on each of its syllables.
    func addLineSignature(_ motion: inout Motion) {
        guard let first = pulses.first, let last = pulses.last else { return }
        let start = first.startCs * 10, end = pulses.map(\.endCs).max().map { $0 * 10 } ?? last.endCs * 10
        if animation[signature: .cyberJack] != nil {
            let span = min(400, durationMs / 3)
            motion.stretch(course([(0, 0.02), (span, 1), (durationMs - span, 1), (durationMs, 0.02)]),
                           course([(0, 0.05), (span / 2, 1), (durationMs - span / 2, 1), (durationMs, 0.05)]))
        }
        if animation[signature: .powerAura]?.isOn == true, let peak = pulses.max(by: { $0.endCs - $0.startCs < $1.endCs - $1.startCs }) {
            let hit = peak.startCs * 10, step = min(40, max(10, (peak.endCs - peak.startCs) / 6 * 10))
            let shake = [0.0, -1, 2, -2, 1, -1, 0].enumerated().map { (hit + $0.offset * step, $0.element * unit) }
            motion.press = motion.press.merged(with: course(shake), +)
        }
        if let seesaw = animation[signature: .seesaw3D] {
            let angle = seesaw.value(.angle), beat = Int(seesaw.value(.beat) / 10) * 10
            var points: [(ms: Int, value: Double)] = [(start, 0)], side = 1.0
            func swing(_ ms: Int) {
                points.append((ms, side * angle))
                side = -side
            }
            if seesaw.option == .steadyBeat {
                // The first one is half as long, because it starts in the middle.
                for ms in stride(from: start + beat / 2, to: end, by: beat) { swing(ms) }
            } else {
                // Nobody can follow a line that turns more often than six times a second.
                for piece in pulses {
                    let ms = (piece.startCs + min(30, (piece.endCs - piece.startCs + 1) / 2)) * 10
                    if ms - points[points.count - 1].ms >= 160 { swing(ms) }
                }
            }
            // Back before the line leaves, if there is time for it.
            let rest = min(durationMs, max(end, points[points.count - 1].ms) + 300)
            motion.add(\.spin, course(points + [(rest, 0)]))
            motion.pivots.append(Pivot(window: start..<max(start + 10, rest), point: CGPoint(x: frameBox.midX, y: frameBox.midY)))
        }
        if let pulse = animation[signature: .cameraBeatPulse] {
            var points: [(ms: Int, value: Double)] = [(start, 1)]
            for (number, piece) in pulses.enumerated() {
                let own = reacting(to: piece).animation[signature: .cameraBeatPulse] ?? pulse
                // With its own switch, it needs no other setting to follow the sound.
                let gain = pulse.isOn && animation.audioReactive == nil ? KaraokeAudioReactiveConfig().gain(level(of: piece)) : 1
                let peak = 1 + (own.value(.size) / 100 - 1) * gain, hit = piece.startCs * 10, next = pulses.indices.contains(number + 1) ? pulses[number + 1].startCs * 10 : durationMs
                let room = min(320, max(next - hit, 20)), top = hit + max(10, room / 40 * 10)
                if points[points.count - 1].ms < hit { points.append((hit, 1)) }
                points += [(top, peak), (hit + room, 1)]
            }
            motion.grow(course(points))
        }
    }

    // MARK: One syllable

    /// What a syllable does. Copies of it are in `ghosts`, and shapes in `signatureShapes`.
    func addSignature(_ syllable: Range<Int>, _ piece: KaraokeLineLayout.Piece, on line: Motion, _ motion: inout Motion) {
        guard !animation.signatures.isEmpty, !syllable.isEmpty else { return }
        let start = syllable.lowerBound, end = syllable.upperBound, length = syllable.count, px = unit
        for effect in animation.signatures {
            switch effect.kind {
            case .doubleFlipVanish720:
                // Once it was sung. The last syllable of a line may have to start a little earlier.
                let time = Int(effect.value(.time) / 10) * 10, from = min(end, max(start + length / 20 * 10, durationMs - time)), to = min(durationMs, from + time)
                let turn = KaraokeTrack(points: [.init(ms: from, value: 0), .init(ms: max(from + 10, to), value: 360 * effect.value(.turns), accel: 1.3)])
                if effect.option == .aroundY { motion.add(\.spin, turn) } else { motion.add(\.lean, turn) }
                motion.grow(course([(from, 1), (to, 0.02)]))
                motion.show(course([(from, 1), (from + (to - from) * 6 / 100 * 10, 0.7), (to, 0)]))
            case .carouselOrbit3D:
                // It comes from the back on one side, is closest in the middle of its time, and goes away on the other side.
                let arc = effect.value(.angle), depth = effect.value(.depth) / 100, before = max(0, start - 200), middle = start + max(20, length / 20 * 10), after = max(middle + 20, end + 50)
                motion.add(\.spin, course([(before, 0), (max(before + 10, start), arc), (after, -arc), (after + 220, 0)]))
                motion.grow(course([(before, 1), (max(before + 10, start), 1 - depth / 2), (middle, 1 + depth), (after, 1 - depth / 2), (after + 220, 1)]))
            case .rotateDown360: rotateDown(effect, piece, start: start, end: end, &motion)
            case .dominoWaveFlip: domino(effect, piece, start: start, end: end, &motion)
            case .hollowOutlineFill:
                let back = effect.option == .hollowAgain, fades = min(150, max(10, length / 20 * 10))
                // A sweep fills the outline on its own. Everything else lets the inside in.
                let filled = start + (fill == .kf ? 10 : fades), empties = max(end, filled + 10)
                func track(_ until: Int) -> KaraokeTrack { course([(start, 1), (until, 0)] + (back ? [(max(empties, until + 10), 0), (max(empties, until + 10) + 200, 1)] : [])) }
                motion.hollow = motion.hollow.merged(with: track(filled), max)
                // Edges in the color of the glow, because dark ones alone cannot be read on a dark picture.
                motion.glowEdge = motion.glowEdge.merged(with: track(fill == .kf ? max(end, filled) : filled), max)
                (motion.isOpen, motion.leastOutline) = (true, effect.value(.width) * px)
            case .verticalRubberStretch:
                let span = min(max(length, 240), 600), high = effect.value(.stretch) / 100
                func track(_ first: Double, _ second: Double) -> KaraokeTrack { course([(start, 1), (start + span * 3 / 10, first), (start + span * 65 / 100, second), (start + span, 1)]) }
                motion.stretch(effect.isOn ? track(0.85, 1.05) : .constant(1), track(high, 0.92))
            case .slingshotDipBurst:
                let dip = effect.value(.dip) * px, low = start + min(90, max(20, length / 30 * 10)), up = low + min(80, max(20, length / 30 * 10))
                // Down and back without a cut in the event, as under the guide.
                motion.press = motion.press.merged(with: course([(start, 0), (low, dip), (up, -0.3 * dip), (up + 100, 0)]), +)
                motion.stretch(course([(start, 1), (low, 1.06), (up, 1)]), course([(start, 1), (low, 0.9), (up, 1)]))
                motion.alpha = motion.alpha.merged(with: course([(up, 0), (up + 200, 255 * (1 - effect.value(.anchor) / 100))]), max)
            case .rotatingMergeBackground:
                // Waits half there for the copy that becomes it.
                let hit = start + min(200, max(40, length / 20 * 10))
                motion.flash = motion.flash.merged(with: course([(max(0, hit - 10), 0), (hit, 0.6), (hit + 160, 0)]), max)
            case .dropInCollisionExplode:
                // Dark with a soft light around it, until something hits it.
                motion.tint = motion.tint.merged(with: course([(start, 0.72), (start + 60, 0)]), max)
                motion.tintColor = "&H241810&"
                motion.glowEdge = motion.glowEdge.merged(with: course([(start, 0.85), (start + 250, 0)]), max)
                motion.rim = effect.color()
                motion.add(\.blur, course([(start, 1.5 * px), (start + 160, 0)]))
                motion.flash = motion.flash.merged(with: course([(start, 0), (start + 40, 1), (start + 260, 0)]), max)
                motion.grow(course([(start, 1), (start + 40, 1.12), (start + 240, 1)]))
            case .syllableToMist:
                let from = start + length * 4 / 100 * 10, to = max(from + 160, end + 200), last = min(durationMs, to)
                let gone = course([(min(from, last - 20), 0), (last, 1)])
                motion.add(\.blur, gone.map { $0 * 8 * px })
                motion.add(\.spacing, gone.map { $0 * 0.18 * fontSize })
                motion.show(gone.map { 1 - $0 })
            case .driveParticleSurge:
                // What was sung goes back, so the light is where the voice is.
                motion.alpha = motion.alpha.merged(with: course([(end, 0), (end + 250, 120)]), max)
                motion.grow(course([(start, 1), (start + 80, 1.08), (max(start + 90, end), 1.04), (end + 200, 1)]))
            case .microJitterPop:
                let span = min(max(length, 200), 420), size = effect.value(.size) / 100, shake = effect.value(.jitter) * px, step = 40, count = max(4, span / step)
                motion.grow(KaraokeTrack(points: [.init(ms: start, value: 1), .init(ms: start + 30, value: size), .init(ms: min(durationMs, start + span), value: 1, accel: 0.6)].filter { $0.ms <= durationMs }))
                var dice = KaraokeDice(seed: seed, syllable: piece.startCs, particle: -8)
                // Up and down like the guide, and a little around its middle, because a move for each step would be an event for each step.
                motion.press = motion.press.merged(with: course((0...count).map { (start + $0 * step, $0 == 0 || $0 == count ? 0 : ($0.isMultiple(of: 2) ? shake : -shake) * dice.between(0.7, 1)) }), +)
                let flashes = KaraokeTrack.steps(from: 0, (0..<min(6, count)).map { (start + 10 + $0 * 60, $0.isMultiple(of: 2) ? 0.9 : 0) } + [(start + 10 + min(6, count) * 60, 0)])
                // The usual second color is the one of every flash, which is never the one of the letters.
                if let color = effect.color() { (motion.tint, motion.tintColor) = (motion.tint.merged(with: flashes, max), color) } else { motion.flash = motion.flash.merged(with: flashes, max) }
            case .seesaw3D, .cameraBeatPulse, .growingGlowWake, .ghostLaunchDirectional, .chromaticFanSplit, .detachingLetterAuras, .spiralVortexPeel, .mirrorFloorReflection, .echoStrobeTrail,
                 .windSweptStardust, .emblemBannerFrame: break
            case .octagonalBarrier, .prismaticWing, .plasmaWings, .orbitalPyramidShield, .cyberJack, .powerAura, .seraphPlume,
             .missileSwarm, .timeStopGears, .domainHorizon, .spiritChain, .cathedralMosaic, .mangaImpact: break
            // 19u
            case .balloonInflatePop, .neonTubeIgnite, .kintsugiCrackGlow, .terminalCursor, .mercuryDrip, .rubberHoseMarch: addCreative(effect, piece, start: start, end: end, &motion)
            case .elementalForce, .constellationMap, .spectrumBars: break
            }
        }
    }

    /// Like cards in a stadium: each syllable turns once, a little after the one before it.
    private func domino(_ effect: KaraokeSignatureFX, _ piece: KaraokeLineLayout.Piece, start: Int, end: Int, _ motion: inout Motion) {
        let count = max(1, pulses.count), number = pulses.firstIndex { $0.startCs == piece.startCs && $0.center == piece.center } ?? min(piece.syllable, count - 1)
        let half = durationCs / 2 * 10, life = min(420, half), step = min(effect.value(.stagger), Double(half - life) / Double(max(1, count - 1)))
        var turn = KaraokeTrack.constant(0)
        if effect.isOn {
            // From the first one on, but never before a syllable was sung.
            let from = max(durationMs - life - Int(step * Double(count - 1 - number) / 10) * 10, min(end, durationMs - 100))
            turn = course([(from, 0), (min(durationMs, from + life), 360)])
            motion.show(course([(from, 1), (from + (min(durationMs, from + life) - from) * 7 / 100 * 10, 1), (min(durationMs, from + life), 0)]))
        } else {
            let from = min(Int(step * Double(number) / 10) * 10, max(0, start - life)), to = max(from + 100, min(from + life, max(start, from + 100)))
            turn = course([(from, 0), (to, 360)])
            // Not even a hundredth of a second before its turn.
            motion.show(from > 0 ? course([(from - 10, 0), (from, 0), (from + 60, 1)]) : course([(0, 0), (60, 1)]))
        }
        if effect.option == .aroundY { motion.add(\.spin, turn) } else { motion.add(\.lean, turn) }
    }
}
