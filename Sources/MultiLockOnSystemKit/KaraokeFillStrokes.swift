import CoreGraphics
import Foundation

// MARK: - 19h How a syllable is drawn while it is sung

extension KaraokeLineAnimator {
    /// One copy of a syllable while it is sung. Most fills need one, and those that uncover a color need the text below it too.
    struct Stroke {
        enum Paint: Equatable {
            case sung, next
            /// One color for the letters and their edges, such as `&HFFFFFF&`.
            case solid(String)
        }

        /// Where it can be seen, in pixels of the script. Nil for everywhere.
        struct Clip {
            /// Along the direction of reading, and across it.
            var along: (from: KaraokeTrack, to: KaraokeTrack)?
            var across: (from: KaraokeTrack, to: KaraokeTrack)?
            /// Everywhere else: `\iclip`.
            var isInverse = false
        }

        static var usual: Self { Self() }

        var paint = Paint.sung
        /// Above the syllable.
        var layer = 0
        /// Whether it lights up at once, whatever tag the line has. A clip does the rest.
        var isInstant = false
        /// After all others, so they win.
        var tags = ""
        /// Pixels along the direction of reading.
        var slide: KaraokeTrack?
        /// For a band at a place of its row, from 0 to 1.
        var clip: ((Double) -> Clip)?
        /// How many bands it needs.
        var strips: Int?

        var isSolid: Bool { if case .solid = paint { true } else { false } }
        /// Whether it has the karaoke tag of the syllable.
        var hasTime: Bool { paint == .sung }
    }

    /// The copies of a text in one of its parts, from the lowest up.
    func strokes(of cell: Cell, phase: Int, look: Look) -> [Stroke] {
        guard phase == 1, let colors = look.colors, let effect = animation.fillEffect else { return [.usual] }
        let start = cell.piece.startCs * 10, end = cell.piece.endCs * 10, middle = isVertical ? cell.piece.center.y : cell.piece.center.x
        let pad = look.outline + look.shadow + 3 * unit, left = middle - cell.piece.length / 2 - pad, right = middle + cell.piece.length / 2 + pad
        let row = cell.reach.rows.first ?? across(box), top = row.lowerBound, bottom = row.upperBound
        func track(_ from: Double, _ to: Double) -> KaraokeTrack { KaraokeTrack([(start, from), (end, to)]) }
        let (before, after) = (KaraokeTrack.constant(-.greatestFiniteMagnitude), KaraokeTrack.constant(.greatestFiniteMagnitude))
        let waits = Stroke(paint: .next)
        func pixels(_ value: Double) -> String { Self.pixels(value * unit) }
        func blur(_ value: Double) -> String { Self.blurTag(value * unit) }
        /// From the top of the letters, or from the start of a column.
        func down(_ from: KaraokeTrack, _ to: KaraokeTrack) -> Stroke.Clip { isVertical ? Stroke.Clip(along: (from, to)) : Stroke.Clip(across: (from, to)) }
        let (first, last) = isVertical ? (left, right) : (top, bottom)
        switch effect {
        case .verticalGradient, .dualLayerGlow, .reverseFade, .bouncingBallGuide, .halftonePopFill: return [.usual]
        case .centerOutWipe:
            return [waits, Stroke(isInstant: true, clip: { _ in Stroke.Clip(along: (track(middle, left), track(middle, right))) })]
        case .liquidFill:
            return [waits, Stroke(isInstant: true, clip: { _ in down(track(last, first), after) })]
        case .glossLightSweep:
            let width = 12 * unit
            return [
                Stroke(isInstant: true),
                Stroke(paint: .solid("&HFFFFFF&"), tags: "\\bord0\\shad0\(blur(2))", clip: { _ in Stroke.Clip(along: (track(left - width, right), track(left, right + width))) }),
            ]
        case .chromaticSplitSweep:
            func ghost(_ color: String, _ side: Double) -> Stroke {
                Stroke(paint: .solid(color), tags: "\\shad0\\alpha&H40&", slide: track(3 * unit * side, 0))
            }
            return [ghost("&HFFFF00&", -1), ghost("&HFF00FF&", 1), .usual]
        case .dualBorderNeonTube:
            let halo = gain(.glow, of: cell.piece)
            return [
                Stroke(paint: .solid(colors.flashOutline), tags: "\\1a&HFF&\\3a&H60&\\shad0\\bord\(pixels(6 * halo))\(blur(5 * halo))"),
                Stroke(tags: "\\3c&HFFFFFF&\\bord\(pixels(1.5))"),
            ]
        case .spotlightCutout:
            let width = max(0.45 * (right - left), 24 * unit), light = (from: track(left - width, right), to: track(left, right + width)) // grid: ok a share of a syllable, not layout
            return [
                Stroke(paint: .next, tags: "\\1a&H70&\\3a&H40&", clip: { _ in Stroke.Clip(along: light, isInverse: true) }),
                Stroke(isInstant: true, clip: { _ in Stroke.Clip(along: light) }),
            ]
        case .laserScanline:
            let line = 1.5 * unit
            return [
                waits, Stroke(isInstant: true, clip: { _ in down(before, track(first, last)) }),
                Stroke(paint: .solid("&HFFFFFF&"), tags: blur(2), clip: { _ in down(track(first - line, last - line), track(first + line, last + line)) }),
            ]
        case .calligraphyBrushReveal:
            // Every strip starts a little after the one above it, like a brush that is held at an angle.
            return [waits, Stroke(isInstant: true, tags: blur(1), clip: { share in
                let lag = 0.3 * Double(end - start), from = start + Int(lag * share / 10) * 10, to = max(from + 10, end - Int(lag * (1 - share) / 10) * 10)
                return Stroke.Clip(along: (before, KaraokeTrack([(from, left), (to, right)])))
            }, strips: 3)]
        }
    }
}
