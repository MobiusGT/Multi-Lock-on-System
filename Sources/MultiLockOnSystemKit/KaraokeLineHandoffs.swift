import CoreGraphics
import Foundation

// MARK: - 20f Two-Line Handoffs (H1–H22)

extension KaraokeLineHandoffMode {
    /// How the editor groups handoffs in the menu.
    public enum Group: String, CaseIterable, Sendable {
        case classic = "Classic"
        case motion = "Motion & Physics"
        case stylized = "Stylized & Dramatic"

        public var modes: [KaraokeLineHandoffMode] {
            KaraokeLineHandoffMode.allCases.filter { $0 != .none && $0.group == self }
        }
    }

    public var group: Group {
        switch self {
        case .none, .knockOff, .slashIntoPieces: .classic
        case .batonPass, .sharedLetters, .zipper, .orbitSwap, .gearMesh, .dripAndPool, .eclipsePass, .tugOfWar, .tagTeamSwing, .seesawToss, .samePoleMagnets, .foldAndPass: .motion
        case .mirrorPoseFusion, .clapSwap, .twilightBodySwap, .otherSelf, .crossCounter, .equalTrade, .worldlineShift, .twoBirdsOneWing, .hotAndColdSplash, .purifyingArrow: .stylized
        }
    }

    /// True for the 22 handoffs added in 20f (`H1`–`H22`). Classic `.knockOff` and `.slashIntoPieces` stay untouched.
    public var isExtended: Bool {
        switch self {
        case .none, .knockOff, .slashIntoPieces: false
        default: true
        }
    }

    /// Whether the handoff uses `KaraokeEffectVariationEngine` to vary its drawings deterministically across lines.
    public var dealsDrawings: Bool { isExtended }

    /// Per-syllable or per-character unit breakdown when the handoff moves individual parts of the line.
    var ownUnit: CascadeUnit? {
        switch self {
        case .batonPass: .perSyllable
        case .sharedLetters: .perCharacter
        default: nil
        }
    }

    public var searchTheme: KaraokeSearchTheme {
        switch self {
        case .none, .knockOff, .slashIntoPieces, .batonPass, .tugOfWar, .tagTeamSwing, .seesawToss, .crossCounter, .clapSwap: .action
        case .sharedLetters, .zipper, .gearMesh, .samePoleMagnets, .foldAndPass, .worldlineShift: .mecha
        case .orbitSwap, .eclipsePass, .twilightBodySwap, .hotAndColdSplash, .dripAndPool: .nature
        case .mirrorPoseFusion, .otherSelf, .equalTrade, .twoBirdsOneWing, .purifyingArrow: .magic
        }
    }

    var searchTags: [String] {
        switch self {
        case .none: []
        case .knockOff: ["push", "bump", "impact", "collision", "classic"]
        case .slashIntoPieces: ["blade", "cut", "bands", "slice", "classic"]
        case .batonPass: ["relay", "arc", "syllable", "pass", "track", "toss"]
        case .sharedLetters: ["matching", "characters", "letters", "glide", "morph", "anagram"]
        case .zipper: ["zip", "metallic", "slider", "seam", "teeth", "close"]
        case .orbitSwap: ["orbit", "ellipse", "circle", "midpoint", "planets", "depth"]
        case .gearMesh: ["gears", "cogs", "clockwork", "interlock", "pivot", "roll"]
        case .dripAndPool: ["melt", "liquid", "droplets", "pool", "puddle", "rise"]
        case .eclipsePass: ["eclipse", "silhouette", "halo", "corona", "rim", "shadow"]
        case .tugOfWar: ["rope", "braided", "pull", "yank", "strain", "tug"]
        case .tagTeamSwing: ["hinge", "corner", "swing", "pivot", "relay", "pendulum"]
        case .seesawToss: ["seesaw", "fulcrum", "plank", "fling", "launch", "spin"]
        case .samePoleMagnets: ["magnet", "repel", "field", "pulse", "poles", "force"]
        case .foldAndPass: ["fold", "paper", "origami", "note", "unfold", "crease"]
        case .mirrorPoseFusion: ["mirror", "fusion", "pose", "converge", "flash", "duo"]
        case .clapSwap: ["clap", "instant", "swap", "shockwave", "snap", "teleport"]
        case .twilightBodySwap: ["twilight", "dusk", "amber", "violet", "veil", "swap"]
        case .otherSelf: ["phantom", "shadow", "double", "spirit", "outline", "doppelganger"]
        case .crossCounter: ["counter", "lunge", "diagonal", "clash", "strike", "recoil"]
        case .equalTrade: ["alchemy", "transmutation", "ring", "circle", "sparks", "dissolve"]
        case .worldlineShift: ["counter", "digits", "amber", "tubes", "timeline", "divergence"]
        case .twoBirdsOneWing: ["wings", "feathers", "crimson", "azure", "interlock", "duet"]
        case .hotAndColdSplash: ["splash", "water", "steam", "coral", "aqua", "droplets"]
        case .purifyingArrow: ["arrow", "bow", "rose", "pink", "petals", "bloom"]
        }
    }
}

// MARK: - H2 Shared Letters Matcher

/// Deterministic character matcher between two consecutive lines for `H2` **Shared Letters**.
enum KaraokeSharedLettersMatcher {
    /// Greedy nearest-slot match of alphanumeric/letter characters (case-insensitive) between two strings.
    static func sharedIndices(own: String, partner: String) -> [(ownIndex: Int, partnerIndex: Int)] {
        let ownChars = Array(own), partnerChars = Array(partner)
        guard !ownChars.isEmpty, !partnerChars.isEmpty else { return [] }
        let ownCount = max(1, ownChars.count - 1), partnerCount = max(1, partnerChars.count - 1)
        let partnerKeys: [String?] = partnerChars.map { ($0.isLetter || $0.isNumber) ? String($0).lowercased() : nil }
        var used = Array(repeating: false, count: partnerChars.count)
        var pairs: [(ownIndex: Int, partnerIndex: Int)] = []
        for (i, ch) in ownChars.enumerated() where ch.isLetter || ch.isNumber {
            let key = String(ch).lowercased()
            let ownNorm = Double(i) / Double(ownCount)
            var best: (index: Int, distance: Double)?
            for j in partnerChars.indices where !used[j] && partnerKeys[j] == key {
                let dist = abs(Double(j) / Double(partnerCount) - ownNorm)
                if best == nil || dist < best!.distance { best = (j, dist) }
            }
            if let best {
                used[best.index] = true
                pairs.append((i, best.index))
            }
        }
        return pairs
    }

    /// Along-axis pixel shifts (`partnerSlot - ownSlot`) keyed by unit index for matched characters in `ownUnits`.
    static func alongDeltas(
        ownUnits: [KaraokeLineAnimator.Unit], partnerText: String, ownLength: Double, partnerLength: Double, frame: CGRect, isVertical: Bool
    ) -> [Int: Double] {
        let partnerChars = partnerText.filter { !$0.isWhitespace }
        guard !ownUnits.isEmpty, !partnerChars.isEmpty else { return [:] }
        let partnerKeys: [String?] = partnerChars.map { ($0.isLetter || $0.isNumber) ? String($0).lowercased() : nil }
        let pLen = partnerLength > 1 ? partnerLength : max(ownLength, isVertical ? frame.height : frame.width)
        let pCount = partnerChars.count
        func partnerAlong(_ index: Int) -> Double {
            guard pCount > 1 else { return 0 }
            let share = Double(index) / Double(pCount - 1) * 2 - 1
            return share * pLen * 0.46
        }
        var used = Array(repeating: false, count: pCount)
        var deltas: [Int: Double] = [:]
        for (unitIndex, unit) in ownUnits.enumerated() {
            guard let ch = unit.letter, ch.isLetter || ch.isNumber else { continue }
            let key = String(ch).lowercased()
            let ownAlong = isVertical ? unit.box.midY - frame.midY : unit.box.midX - frame.midX
            var best: (index: Int, delta: Double, distance: Double)?
            for j in 0..<pCount where !used[j] && partnerKeys[j] == key {
                let delta = partnerAlong(j) - ownAlong
                let dist = abs(delta)
                if best == nil || dist < best!.distance { best = (j, delta, dist) }
            }
            if let best {
                used[best.index] = true
                deltas[unitIndex] = best.delta
            }
        }
        return deltas
    }
}

// MARK: - Motion choreography for H1–H22

extension KaraokeLineAnimator {
    /// True when the line participates in one of the 22 extended handoffs (`H1`–`H22`).
    var isExtendedHandoff: Bool {
        animation.choreography?.transition?.handoffMode.isExtended == true && (place.handoffBefore != nil || place.handoffAfter != nil)
    }

    /// Adds the motion, clip, rotation, tint and opacity tracks of `H1`–`H22` in orientation-agnostic `(along, across)` coordinates.
    func addExtendedHandoff(
        _ handoff: KaraokeLineHandoff, _ stage: Stage, _ passage: Passage, _ place: Int, at time: Int, isClear: Bool, to motion: inout Motion, center: CGPoint?
    ) {
        typealias Path = [(share: Double, value: Double)]
        let mode = handoff.config.handoffMode
        let length = passage.length, window = time..<(time + length), isArrival = stage.isArrival
        let frame = frameBox, unitBox = passage.units[place].box, px = unit
        let contact = Double(handoff.contactMs) / Double(max(1, handoff.lengthMs))
        let alongSpan = isVertical ? frame.height : frame.width
        let acrossSpan = max(isVertical ? frame.width : frame.height, 1.1 * fontSize)
        let partnerSpan = handoff.partnerLength > 1 ? handoff.partnerLength : alongSpan
        let farAlong = min(isVertical ? canvas.height : canvas.width, max(alongSpan, partnerSpan) + 120 * px)

        func track(_ points: Path) -> KaraokeTrack { Self.moments(points, from: time, length) }
        func show(_ points: Path) { motion.show(track(points)) }
        func veil(_ kind: Veil.Kind, _ open: Path) {
            motion.veils.append(Veil(kind: kind, isArrival: isArrival, window: window, frame: veiled(unitBox), open: track(open)))
            motion.show(.constant(1))
        }
        /// Orientation-agnostic translation: `along` follows reading direction (right / down); `across` is upward (horizontal) or rightward (vertical).
        func move(_ points: [(share: Double, along: Double, across: Double)]) {
            let way = isClear || points.count < 3 ? points : [points[0], points[points.count - 1]]
            let alongTrack = track(way.map { ($0.share, $0.along) })
            let acrossTrack = track(way.map { ($0.share, $0.across) })
            motion.add(\.slide, alongTrack)
            motion.add(\.hop, acrossTrack)
            if isClear { motion.cuts += alongTrack.points.map(\.ms).filter { $0 > window.lowerBound && $0 < window.upperBound } }
        }
        func scale(_ wide: Path, _ tall: Path) {
            let w = track(wide), h = track(tall)
            motion.stretch(w, h)
            guard let center else { return }
            let away = isVertical ? center.y - frame.midY : center.x - frame.midX
            if abs(away) > 0.5, isClear { motion.add(\.slide, w.map { away * ($0 - 1) }) }
        }
        /// Anchor point in script coordinates computed from `(alongShare, acrossShare)` in `0...1`.
        func framePoint(alongShare: Double, acrossShare: Double) -> CGPoint {
            if isVertical {
                return CGPoint(x: frame.minX + frame.width * acrossShare, y: frame.minY + frame.height * alongShare)
            }
            return CGPoint(x: frame.minX + frame.width * alongShare, y: frame.minY + frame.height * acrossShare)
        }
        func pivot(_ point: CGPoint, isForLean: Bool = false) {
            motion.pivots.append(Pivot(window: window, point: point, isForLean: isForLean))
        }
        func tint(_ hex: String, _ points: Path) {
            if let code = ASSExporter.assColorCode(fromHex: hex) { motion.tintColor = code }
            motion.tint = motion.tint.merged(with: track(points)) { max($0, $1) }
        }
        func spinAngle(_ value: Double) -> Double { isVertical ? -value : value }

        switch mode {
        // MARK: General Handoffs (H1–H12)

        case .batonPass:
            let totalUnits = passage.units.count
            let arcSpan = min(0.55 * (alongSpan + partnerSpan), 220 * px)
            let arcLift = 44 * px
            if isArrival {
                if place == 0 {
                    move([(0, arcSpan, arcLift * 0.65), (0.48, arcSpan * 0.42, arcLift), (0.86, -6 * px, 4 * px), (1, 0, 0)])
                    scale([(0, 1.12), (0.8, 1.06), (0.92, 0.94), (1, 1)], [(0, 1.12), (0.8, 1.06), (0.92, 1.08), (1, 1)])
                    motion.flash = motion.flash.merged(with: track([(0, 0.35), (0.78, 0.85), (1, 0)])) { max($0, $1) }
                    show([(0, 0), (0.28, 1)])
                } else {
                    let frac = Double(place) / Double(max(1, totalUnits - 1))
                    let delay = min(0.62, 0.38 + frac * 0.22)
                    move([(0, 20 * px, -4 * px), (delay, 18 * px, -4 * px), (1, 0, 0)])
                    show([(0, 0), (delay, 0), (min(1, delay + 0.3), 1)])
                }
            } else {
                if place == totalUnits - 1 {
                    move([(0, 0, 0), (0.45, -arcSpan * 0.35, arcLift), (1, -arcSpan * 0.85, arcLift * 0.55)])
                    scale([(0, 1), (0.4, 1.14), (1, 1.04)], [(0, 1), (0.4, 1.14), (1, 1.04)])
                    motion.flash = motion.flash.merged(with: track([(0, 0), (0.35, 0.85), (1, 0.2)])) { max($0, $1) }
                    show([(0, 1), (0.72, 1), (1, 0)])
                } else {
                    move([(0, 0, 0), (0.65, -14 * px, -8 * px), (1, -18 * px, -10 * px)])
                    show([(0, 1), (0.15, 0.85), (0.62, 0), (1, 0)])
                }
            }

        case .sharedLetters:
            let deltas = KaraokeSharedLettersMatcher.alongDeltas(
                ownUnits: passage.units, partnerText: handoff.partnerText, ownLength: alongSpan, partnerLength: partnerSpan, frame: frame, isVertical: isVertical
            )
            if let delta = deltas[place] {
                let clamped = min(max(delta, -0.65 * farAlong), 0.65 * farAlong)
                let arc = (place.isMultiple(of: 2) ? 1.0 : -1.0) * min(12 * px, max(3 * px, abs(clamped) * 0.08))
                if isArrival {
                    move([(0, clamped, 0), (0.5, clamped * 0.45, arc), (1, 0, 0)])
                    show([(0, 0), (0.18, 0.85), (0.42, 1)])
                } else {
                    move([(0, 0, 0), (0.5, clamped * 0.55, arc), (1, clamped, 0)])
                    show([(0, 1), (0.62, 1), (1, 0)])
                }
            } else if isArrival {
                move([(0, 0, -6 * px), (0.35, 0, -6 * px), (1, 0, 0)])
                show([(0, 0), (0.35, 0), (0.92, 1)])
            } else {
                move([(0, 0, 0), (0.6, 0, -6 * px), (1, 0, -8 * px)])
                show([(0, 1), (0.55, 0), (1, 0)])
            }

        case .zipper:
            if isArrival {
                veil(.edge(.left), [(0, 0), (contact, 0), (0.94, 1), (1, 1)])
                move([(0, 0, 6 * px), (contact, 0, 6 * px), (0.95, 0, 0), (1, 0, 0)])
                show([(0, 0), (contact, 0), (min(1, contact + 0.08), 1)])
            } else {
                veil(.edge(.right), [(0, 1), (0.86, 0), (1, 0)])
                move([(0, 0, 0), (0.86, 0, -6 * px), (1, 0, -8 * px)])
                show([(0, 1), (0.72, 1), (1, 0)])
            }

        case .orbitSwap:
            let radiusAlong = min(130 * px, max(54 * px, alongSpan * 0.24))
            let radiusAcross = max(28 * px, acrossSpan * 0.62)
            if isArrival {
                move([
                    (0, -radiusAlong * 0.65, -radiusAcross * 0.45),
                    (contact, radiusAlong * 0.72, -radiusAcross),
                    (0.78, radiusAlong * 0.28, -radiusAcross * 0.32),
                    (1, 0, 0),
                ])
                scale([(0, 0.82), (contact, 1.07), (0.82, 1.03), (1, 1)], [(0, 0.82), (contact, 1.07), (0.82, 1.03), (1, 1)])
                show([(0, 0), (min(0.24, contact), 0.75), (contact, 1)])
            } else {
                move([
                    (0, 0, 0),
                    (0.38, radiusAlong * 0.68, radiusAcross),
                    (0.74, -radiusAlong * 0.15, radiusAcross * 0.68),
                    (1, -radiusAlong * 0.62, 0),
                ])
                scale([(0, 1), (0.45, 0.86), (1, 0.76)], [(0, 1), (0.45, 0.86), (1, 0.76)])
                show([(0, 1), (0.55, 0.85), (1, 0)])
            }

        case .gearMesh:
            if isArrival {
                pivot(framePoint(alongShare: 0.06, acrossShare: 0.18))
                motion.add(\.angle, track([(0, 62), (contact, 46), (0.78, 12), (0.92, -2), (1, 0)]))
                move([(0, 22 * px, 14 * px), (contact, 12 * px, 6 * px), (1, 0, 0)])
                show([(0, 0), (contact * 0.7, 0.65), (min(1, contact + 0.15), 1)])
            } else {
                pivot(framePoint(alongShare: 0.94, acrossShare: 0.82))
                motion.add(\.angle, track([(0, 0), (0.28, -18), (0.68, -46), (1, -68)]))
                move([(0, 0, 0), (0.5, -10 * px, -8 * px), (1, -24 * px, -20 * px)])
                show([(0, 1), (0.62, 0.9), (1, 0)])
            }

        case .dripAndPool:
            if isArrival {
                veil(.edge(.down), [(0, 0), (contact, 0), (0.94, 1), (1, 1)])
                move([(0, 0, -16 * px), (contact, 0, -16 * px), (0.85, 0, 2 * px), (1, 0, 0)])
                scale([(0, 1.06), (contact, 1.04), (0.84, 0.97), (1, 1)], [(0, 0.82), (contact, 0.86), (0.84, 1.05), (1, 1)])
                show([(0, 0), (contact, 0), (min(1, contact + 0.12), 1)])
            } else {
                veil(.edge(.up), [(0, 1), (0.86, 0), (1, 0)])
                move([(0, 0, 0), (0.5, 0, -8 * px), (1, 0, -20 * px)])
                scale([(0, 1), (0.5, 0.95), (1, 0.9)], [(0, 1), (0.5, 1.12), (1, 1.2)])
                motion.add(\.blur, track([(0, 0), (1, 2.5 * px)]))
                show([(0, 1), (0.68, 0.95), (1, 0)])
            }

        case .eclipsePass:
            if isArrival {
                let sweep = min(180 * px, max(85 * px, alongSpan * 0.36))
                move([(0, sweep, 0), (contact, sweep * 0.25, 0), (0.82, -4 * px, 0), (1, 0, 0)])
                tint("#15111E", [(0, 0.95), (contact, 0.95), (0.76, 0.55), (1, 0)])
                motion.glowEdge = motion.glowEdge.merged(with: track([(0, 0.95), (contact, 1), (0.82, 0.4), (1, 0)])) { max($0, $1) }
                motion.outline = motion.outline.merged(with: track([(0, 2.2 * px), (contact, 2.4 * px), (1, 0)])) { max($0, $1) }
                motion.flash = motion.flash.merged(with: track([(0, 0), (0.76, 0.65), (1, 0)])) { max($0, $1) }
                show([(0, 0), (min(0.2, contact), 1)])
            } else {
                move([(0, 0, 0), (0.6, -16 * px, 0), (1, -28 * px, 0)])
                scale([(0, 1), (1, 0.93)], [(0, 1), (1, 0.93)])
                show([(0, 1), (0.35, 0.85), (1, 0)])
            }

        case .tugOfWar:
            let pull = min(farAlong * 0.72, 260 * px)
            if isArrival {
                move([(0, pull, 0), (contact, pull * 0.68, 0), (0.78, -12 * px, 0), (0.92, 4 * px, 0), (1, 0, 0)])
                motion.add(\.shear, track([(0, 0.16), (contact, 0.18), (0.78, -0.06), (1, 0)]))
                show([(0, 0), (min(0.22, contact), 1)])
            } else {
                move([(0, 0, 0), (0.18, -18 * px, 0), (0.34, -8 * px, 0), (0.72, -pull * 0.58, 0), (1, -pull, 0)])
                motion.add(\.shear, track([(0, 0), (0.2, -0.14), (0.7, -0.2), (1, -0.12)]))
                show([(0, 1), (0.68, 1), (1, 0)])
            }

        case .tagTeamSwing:
            let hinge = framePoint(alongShare: 0.03, acrossShare: 0.5)
            pivot(hinge)
            if isArrival {
                motion.add(\.angle, track([(0, 76), (contact, 58), (0.82, -4), (1, 0)]))
                show([(0, 0), (contact * 0.6, 0.7), (min(1, contact + 0.15), 1)])
            } else {
                motion.add(\.angle, track([(0, 0), (0.25, -14), (0.7, -56), (1, -82)]))
                show([(0, 1), (0.55, 0.9), (1, 0)])
            }

        case .seesawToss:
            let drop = min(0.28 * canvas.height, 105 * px)
            if isArrival {
                move([(0, -34 * px, drop), (contact, -30 * px, 0), (0.74, -14 * px, -8 * px), (0.9, -4 * px, 3 * px), (1, 0, 0)])
                scale([(0, 0.94), (contact, 1.09), (0.76, 0.97), (1, 1)], [(0, 1.06), (contact, 0.84), (0.76, 1.05), (1, 1)])
                show([(0, 0), (min(0.22, contact), 1)])
            } else {
                pivot(framePoint(alongShare: 0.5, acrossShare: 0.5))
                move([(0, 0, 0), (0.22, 16 * px, 38 * px), (0.62, 68 * px, 118 * px), (1, 138 * px, 72 * px)])
                motion.add(\.angle, track([(0, 0), (0.4, -75), (1, -205)]))
                show([(0, 1), (0.65, 0.95), (1, 0)])
            }

        case .samePoleMagnets:
            let push = min(farAlong * 0.78, 280 * px)
            if isArrival {
                move([(0, 165 * px, 0), (contact, 30 * px, 0), (0.72, 18 * px, 0), (1, 0, 0)])
                scale([(0, 1), (contact, 0.94), (0.76, 1.03), (1, 1)], [(0, 1), (contact, 1.06), (0.76, 0.98), (1, 1)])
                show([(0, 0), (min(0.22, contact), 1)])
            } else {
                move([(0, 0, 0), (0.16, -10 * px, 0), (0.48, -125 * px, 6 * px), (1, -push, 10 * px)])
                scale([(0, 1), (0.18, 0.92), (0.55, 1.08), (1, 1.04)], [(0, 1), (0.18, 1.08), (0.55, 0.94), (1, 0.96)])
                show([(0, 1), (0.6, 1), (1, 0)])
            }

        case .foldAndPass:
            pivot(framePoint(alongShare: 0.5, acrossShare: 0.5), isForLean: true)
            if isArrival {
                motion.add(\.lean, track([(0, -86), (contact, -86), (0.86, 6), (1, 0)]))
                scale([(0, 0.96), (contact, 0.96), (1, 1)], [(0, 0.16), (contact, 0.18), (0.86, 1.04), (1, 1)])
                move([(0, 32 * px, 10 * px), (contact, 0, 4 * px), (1, 0, 0)])
                show([(0, 0), (contact, 0), (min(1, contact + 0.16), 1)])
            } else {
                motion.add(\.lean, track([(0, 0), (0.52, 86), (1, 88)]))
                scale([(0, 1), (0.55, 0.94), (1, 0.88)], [(0, 1), (0.52, 0.14), (1, 0.12)])
                move([(0, 0, 0), (0.52, 0, 4 * px), (1, -30 * px, 10 * px)])
                show([(0, 1), (0.48, 0.9), (0.62, 0), (1, 0)])
            }

        // MARK: Stylized / Anime-Inspired Handoffs (H13–H22)

        case .mirrorPoseFusion:
            let spread = min(110 * px, max(48 * px, alongSpan * 0.22))
            if isArrival {
                move([(0, spread, 0), (contact, spread * 0.35, 0), (0.76, 0, 0), (1, 0, 0)])
                motion.add(\.spin, track([(0, spinAngle(-36)), (contact, spinAngle(-24)), (0.76, 0), (1, 0)]))
                scale([(0, 0.94), (0.74, 1.12), (1, 1)], [(0, 0.94), (0.74, 1.12), (1, 1)])
                motion.flash = motion.flash.merged(with: track([(0, 0), (0.68, 1), (1, 0)])) { max($0, $1) }
                show([(0, 0), (min(0.24, contact), 0.9), (0.7, 1)])
            } else {
                move([(0, 0, 0), (0.45, -spread * 0.55, 0), (0.75, 0, 0), (1, 0, 0)])
                motion.add(\.spin, track([(0, 0), (0.45, spinAngle(36)), (0.78, 0), (1, 0)]))
                motion.flash = motion.flash.merged(with: track([(0, 0), (0.65, 1), (1, 0.4)])) { max($0, $1) }
                show([(0, 1), (0.68, 1), (0.85, 0), (1, 0)])
            }

        case .clapSwap:
            let snap = min(0.96, contact + 0.04)
            if isArrival {
                motion.cuts.append(time + Int(Double(length) * contact / 10) * 10)
                scale([(0, 1.12), (contact, 1.12), (min(1, contact + 0.2), 0.97), (1, 1)], [(0, 1.12), (contact, 1.12), (min(1, contact + 0.2), 0.97), (1, 1)])
                motion.flash = motion.flash.merged(with: track([(0, 0), (contact, 0.8), (min(1, contact + 0.25), 0), (1, 0)])) { max($0, $1) }
                show([(0, 0), (contact, 0), (snap, 1)])
            } else {
                motion.cuts.append(time + max(10, Int(Double(length) * 0.16 / 10) * 10))
                scale([(0, 1), (0.16, 1.1), (0.3, 1.08), (1, 1.08)], [(0, 1), (0.16, 1.1), (0.3, 1.08), (1, 1.08)])
                show([(0, 1), (0.16, 1), (0.24, 0), (1, 0)])
            }

        case .twilightBodySwap:
            let drift = 48 * px
            if isArrival {
                move([(0, -drift, 0), (contact, -drift * 0.35, 4 * px), (1, 0, 0)])
                tint("#FFB878", [(0, 0.85), (contact, 0.85), (0.82, 0.35), (1, 0)])
                motion.glowEdge = motion.glowEdge.merged(with: track([(0, 0.75), (contact, 0.85), (1, 0)])) { max($0, $1) }
                motion.add(\.blur, track([(0, 2.2 * px), (contact, 1.8 * px), (1, 0)]))
                show([(0, 0), (contact * 0.65, 0.75), (0.85, 1)])
            } else {
                move([(0, 0, 0), (0.55, drift * 0.55, -4 * px), (1, drift, 0)])
                tint("#D890E8", [(0, 0), (0.4, 0.85), (1, 0.9)])
                motion.add(\.blur, track([(0, 0), (0.5, 1.8 * px), (1, 2.6 * px)]))
                show([(0, 1), (0.55, 0.85), (1, 0)])
            }

        case .otherSelf:
            if isArrival {
                move([(0, 0, 18 * px), (contact, 0, 12 * px), (0.88, 0, -2 * px), (1, 0, 0)])
                scale([(0, 1.07), (contact, 1.05), (1, 1)], [(0, 1.07), (contact, 1.05), (1, 1)])
                motion.hollow = motion.hollow.merged(with: track([(0, 0.9), (contact, 0.75), (0.82, 0), (1, 0)])) { max($0, $1) }
                motion.glowEdge = motion.glowEdge.merged(with: track([(0, 0.95), (contact, 0.85), (0.88, 0), (1, 0)])) { max($0, $1) }
                motion.add(\.blur, track([(0, 3 * px), (contact, 2 * px), (0.85, 0), (1, 0)]))
                show([(0, 0), (min(0.25, contact), 0.5), (0.82, 1)])
            } else {
                move([(0, 0, 0), (0.55, 0, -10 * px), (1, 0, -16 * px)])
                scale([(0, 1), (1, 0.93)], [(0, 1), (1, 0.93)])
                motion.hollow = motion.hollow.merged(with: track([(0, 0), (0.6, 0.85), (1, 0.95)])) { max($0, $1) }
                show([(0, 1), (0.5, 0.7), (1, 0)])
            }

        case .crossCounter:
            if isArrival {
                move([(0, 130 * px, 34 * px), (contact, -14 * px, -6 * px), (0.8, 5 * px, 2 * px), (1, 0, 0)])
                scale([(0, 0.96), (contact, 1.09), (0.82, 0.98), (1, 1)], [(0, 0.96), (contact, 0.95), (0.82, 1.02), (1, 1)])
                motion.flash = motion.flash.merged(with: track([(0, 0), (contact, 0.95), (min(1, contact + 0.3), 0), (1, 0)])) { max($0, $1) }
                show([(0, 0), (min(0.22, contact), 1)])
            } else {
                move([(0, 0, 0), (0.2, 28 * px, 10 * px), (0.55, -82 * px, -14 * px), (1, -160 * px, -66 * px)])
                motion.add(\.angle, track([(0, 0), (0.2, 4), (0.6, -15), (1, -26)]))
                motion.flash = motion.flash.merged(with: track([(0, 0), (0.22, 0.85), (0.55, 0), (1, 0)])) { max($0, $1) }
                show([(0, 1), (0.62, 0.95), (1, 0)])
            }

        case .equalTrade:
            if isArrival {
                veil(.edge(.down), [(0, 0), (contact, 0), (0.94, 1), (1, 1)])
                tint("#B8F0FF", [(0, 0.85), (contact, 0.85), (0.88, 0.25), (1, 0)])
                motion.glowEdge = motion.glowEdge.merged(with: track([(0, 0.95), (contact, 1), (0.9, 0.2), (1, 0)])) { max($0, $1) }
                motion.add(\.blur, track([(0, 3.2 * px), (contact, 2.6 * px), (1, 0)]))
                motion.flash = motion.flash.merged(with: track([(0, 0), (contact, 0.6), (0.9, 0), (1, 0)])) { max($0, $1) }
                show([(0, 0), (contact, 0), (min(1, contact + 0.14), 1)])
            } else {
                veil(.edge(.up), [(0, 1), (0.88, 0), (1, 0)])
                tint("#B8F0FF", [(0, 0), (0.45, 0.85), (1, 0.95)])
                motion.glowEdge = motion.glowEdge.merged(with: track([(0, 0), (0.4, 1), (1, 1)])) { max($0, $1) }
                motion.add(\.blur, track([(0, 0), (0.5, 2.2 * px), (1, 3.5 * px)]))
                show([(0, 1), (0.7, 0.9), (1, 0)])
            }

        case .worldlineShift:
            if isArrival {
                let lock = min(0.82, contact + 0.22)
                move([(0, 8 * px, 0), (lock, -6 * px, 0), (min(1, lock + 0.08), 0, 0), (1, 0, 0)])
                tint("#FFA852", [(0, 0.7), (lock, 0.65), (1, 0)])
                motion.flash = motion.flash.merged(with: track([(0, 0), (lock, 0.55), (1, 0)])) { max($0, $1) }
                show([(0, 0), (lock, 0), (min(1, lock + 0.1), 1)])
            } else {
                move([(0, 0, 0), (0.2, -8 * px, 0), (0.42, 10 * px, 0), (0.65, -5 * px, 0), (1, 0, 0)])
                tint("#FFA852", [(0, 0), (0.35, 0.75), (1, 0.85)])
                show([(0, 1), (0.52, 0.85), (0.78, 0), (1, 0)])
            }

        case .twoBirdsOneWing:
            if isArrival {
                move([(0, 68 * px, -14 * px), (contact, 30 * px, -6 * px), (1, 0, 0)])
                motion.add(\.angle, track([(0, 5), (contact, 3), (1, 0)]))
                show([(0, 0), (contact * 0.6, 0.75), (0.86, 1)])
            } else {
                move([(0, 0, 0), (0.5, -34 * px, 8 * px), (1, -68 * px, 16 * px)])
                motion.add(\.angle, track([(0, 0), (0.5, -3), (1, -6)]))
                show([(0, 1), (0.55, 0.9), (1, 0)])
            }

        case .hotAndColdSplash:
            if isArrival {
                veil(.edge(.left), [(0, 0), (contact, 0), (0.94, 1), (1, 1)])
                tint("#5EEBFF", [(0, 0.6), (contact, 0.55), (0.9, 0), (1, 0)])
                scale([(0, 0.96), (contact, 0.96), (0.86, 1.03), (1, 1)], [(0, 0.96), (contact, 0.96), (0.86, 1.03), (1, 1)])
                show([(0, 0), (contact, 0), (min(1, contact + 0.1), 1)])
            } else {
                veil(.edge(.right), [(0, 1), (0.86, 0), (1, 0)])
                tint("#FF7C64", [(0, 0), (0.4, 0.6), (1, 0.7)])
                move([(0, 0, 0), (1, 26 * px, 0)])
                show([(0, 1), (0.68, 0.95), (1, 0)])
            }

        case .purifyingArrow:
            if isArrival {
                scale([(0, 0.94), (contact, 0.95), (min(1, contact + 0.24), 1.05), (1, 1)], [(0, 0.94), (contact, 0.95), (min(1, contact + 0.24), 1.05), (1, 1)])
                tint("#FF96D0", [(0, 0.65), (contact, 0.65), (0.9, 0.15), (1, 0)])
                motion.flash = motion.flash.merged(with: track([(0, 0), (contact, 0.95), (min(1, contact + 0.3), 0.15), (1, 0)])) { max($0, $1) }
                show([(0, 0), (contact, 0), (min(1, contact + 0.16), 1)])
            } else {
                move([(0, 0, 0), (0.28, -18 * px, 0), (0.68, 22 * px, 0), (1, 26 * px, 0)])
                scale([(0, 1), (0.28, 0.94), (0.68, 1.04), (1, 1)], [(0, 1), (0.28, 1.03), (0.68, 0.98), (1, 1)])
                motion.flash = motion.flash.merged(with: track([(0, 0), (0.34, 0.55), (0.8, 0), (1, 0)])) { max($0, $1) }
                show([(0, 1), (0.62, 0.9), (1, 0)])
            }

        case .none, .knockOff, .slashIntoPieces:
            break
        }
    }
}
