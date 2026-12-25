import CoreGraphics
import Foundation

// MARK: - 19g Copies below the line, and what floats above it

extension KaraokeLineAnimator {
    /// When the line is where it belongs. A glow or an afterimage of its own would not follow it before and after that.
    func settled(_ pieces: [KaraokeLineLayout.Piece]) -> Range<Int> {
        let effects: [(KaraokeLineEffect, Double)] = [
            (.scale, 300), (.tracking, 450), (.slide, 400), (.wipe, 500), (.flip3D, 420), (.dropBounce, 400), (.diagonalWipe, 550), (.splitHalfConverge, 420),
            // 19h
            (.shearSkewSlide, 450), (.zoomOutSlam, 320), (.elasticAccordion, 450), (.blurDissolveExit, 600), (.curtainSplitCenter, 500), (.blindsVenetian, 450),
            (.vhsTrackingWarp, 420), (.filmBurnFlicker, 600),
        ]
        func longest(_ amounts: [KaraokeLineEffect: KaraokeEffectAmount]) -> Int { effects.compactMap { effect, usual in amounts[effect].map { length($0, usual) } }.max() ?? 0 }
        // 19i: the row that a piece is on does not change its times.
        let passages = passages(pieces, rows: [])
        let start = max(longest(animation.entrances), passages.filter(\.isArrival).map(\.settles).max() ?? 0)
        return start..<max(start, min(durationMs - longest(animation.exits), passages.filter { !$0.isArrival }.map(\.settles).min() ?? durationMs))
    }

    /// Everything that is a blurred or faint copy of a sung syllable, around its middle.
    func echoes(_ pieces: [KaraokeLineLayout.Piece], look: Look, escape: (String) -> String) -> [KaraokeAnimatedEvent] {
        let ghost = animation.beats[.ghostAfterimage]?.safe, hasGlow = animation.fillEffect == .dualLayerGlow, stays = settled(pieces)
        let ribbon = animation.beats[.motionEchoRibbon]?.safe, hasInk = animation.beats[.inkBleedBloom] != nil, hasHalo = animation.popReturn?.kind == .popGlowHalo
        guard let colors = look.colors, hasGlow || hasInk || hasHalo || ghost != nil || ribbon != nil else { return [] }
        let shared = tags.joined() + (isVertical ? "\\frz-90" : "")
        func event(_ piece: KaraokeLineLayout.Piece, _ window: Range<Int>, from offset: Double = 0, _ tags: (Int) -> String) -> KaraokeAnimatedEvent? {
            let start = max(window.lowerBound, stays.lowerBound), end = min(window.upperBound, stays.upperBound), center = piece.center
            guard end - start >= 100 else { return nil }
            func point(_ along: Double) -> String { isVertical ? "\(Self.pixels(center.x)),\(Self.pixels(center.y + along))" : "\(Self.pixels(center.x + along)),\(Self.pixels(center.y))" }
            return KaraokeAnimatedEvent(
                startCs: start / 10, endCs: end / 10, layer: look.layer,
                text: "{\\an5\(offset == 0 ? "\\pos(\(point(0)))" : "\\move(\(point(offset)),\(point(0)))")\(shared)\(tags(end - start))}\(escape(piece.text))"
            )
        }
        func blur(_ size: Double) -> String { "\\blur\(Self.pixels(size * unit))" }
        func glow(_ piece: KaraokeLineLayout.Piece) -> KaraokeAnimatedEvent? {
            event(piece, (piece.startCs * 10)..<(piece.endCs * 10 + 200)) { length in
                // 19k: a loud syllable glows wider and brighter.
                let color = colors.flashOutline, half = length / 2, gain = gain(.glow, of: piece), peak = String(format: "&H%02X&", 255 - Int(min(255, 191 * gain).rounded()))
                return "\\1c\(color)\\3c\(color)\\1a&H80&\\3a&H80&\\shad0\\bord\(Self.pixels(look.outline + 2 * unit * gain))\(blur(4 * gain))"
                    + "\\t(0,\(half),\\3a\(peak)\(blur(7 * gain)))\\t(\(half),\(length),\\1a&HFF&\\3a&HFF&\(blur(4 * gain)))"
            }
        }
        /// A copy that grows and goes away, for as long as the syllable is sung.
        func echo(_ piece: KaraokeLineLayout.Piece, _ amount: KaraokeEffectAmount, grows: Double, _ look: String, _ last: String = "") -> KaraokeAnimatedEvent? {
            let start = piece.startCs * 10, length = Double(max(400, piece.endCs * 10 - start)) / amount.speed, size = Self.pixels(100 + grows * amount.intensity)
            return event(piece, start..<(start + Int(length / 10) * 10)) { _ in "\(look)\\t(\(last)\\fscx\(size)\\fscy\(size)\\alpha&HFF&)" }
        }
        /// Each copy starts a little later and catches up with the syllable.
        func trail(_ piece: KaraokeLineLayout.Piece, _ amount: KaraokeEffectAmount) -> [KaraokeAnimatedEvent?] {
            ["60", "90", "C0"].enumerated().map { number, alpha in
                let start = piece.startCs * 10 + 40 * number, length = Int(Double(min(500, max(240, (piece.endCs - piece.startCs) * 10))) / amount.speed / 10) * 10
                return event(piece, start..<(start + length), from: -7 * unit * Double(number + 1) * amount.intensity) { _ in
                    "\\1c\(colors.sung)\\bord0\\shad0\\alpha&H\(alpha)&\(blur(1))\\t(\\alpha&HFF&)"
                }
            }
        }
        return pieces.filter { $0.endCs > $0.startCs }.flatMap { piece in
            let accent = "\\1c\(colors.flashOutline)\\3c\(colors.flashOutline)\\shad0", own = reacting(to: piece).animation
            let ink = own.beats[.inkBleedBloom]?.safe, halo = hasHalo ? own.popReturn?.amount.safe : nil
            return ([
                hasGlow ? glow(piece) : nil, ghost.flatMap { echo(piece, $0, grows: 30, "\\1c\(colors.sung)\\3c\(colors.flashOutline)\\shad0\\alpha&H90&\(blur(2))") },
                ink.flatMap { echo(piece, $0, grows: 15, "\(accent)\\alpha&H50&\\blur0", blur(8)) },
                halo.flatMap { echo(piece, $0, grows: 40, "\(accent)\\1a&H90&\\3a&H70&\(blur(5))") },
            ] + (ribbon.map { trail(piece, $0) } ?? [])).compactMap(\.self)
        }
    }

    /// 19h: the line upside down below itself, or beside a column, while it comes and goes. A line in several rows has none, because
    /// the picture of a row would be on the next one.
    func reflection(_ syllables: [KaraokeTimedText], layout: KaraokeLineLayout, look: Look, escape: (String) -> String) -> [KaraokeAnimatedEvent] {
        let entrance = animation.entrances[.mirrorReflection], exit = animation.exits[.mirrorReflection], text = syllables.map(\.text).joined().trimmingCharacters(in: .whitespaces)
        guard entrance != nil || exit != nil, let colors = look.colors, let row = layout.rows.first, layout.rows.count == 1, !text.isEmpty else { return [] }
        let first = entrance.map { length($0, 900) }, last = exit.map { length($0, 900) }
        let window = (first == nil ? durationMs - (last ?? 0) : 0)..<(last == nil ? first ?? 0 : durationMs), height = across(row).upperBound - across(row).lowerBound
        // The feet of the letters meet.
        let far = 0.64 * height, near = 0.58 * height
        func point(_ away: Double) -> String {
            isVertical ? "\(Self.pixels(row.midX - away)),\(Self.pixels(row.midY))" : "\(Self.pixels(row.midX)),\(Self.pixels(row.midY + away))"
        }
        let fades = "\\fad(\(first.map { $0 / 2 } ?? 200),\(last.map { $0 / 2 } ?? (first ?? 0) / 2))"
        let sung = syllables.first.map { $0.startCs * 10 } ?? 0, ends = syllables.last.map { $0.endCs * 10 } ?? durationMs
        // As much of it is sung as of the line, about.
        let color = first == nil ? "\\1c\(colors.sung)" : last == nil || ends <= sung ? "\\1c\(colors.next)" : "\\1c\(colors.next)\\t(\(sung),\(ends),\\1c\(colors.sung))"
        return [KaraokeAnimatedEvent(
            startCs: window.lowerBound / 10, endCs: window.upperBound / 10, layer: look.layer,
            text: "{\\an5\\move(\(point(first == nil ? near : far)),\(point(first == nil ? far : near)))\(fades)\(tags.joined())\(isVertical ? "\\frz-90" : "")\\frx180"
                + "\\alpha&HB0&\\blur\(Self.pixels(2 * unit))\\3c\(colors.outline)\\shad0\(color)}\(escape(text))"
        )]
    }

    /// 19h: a ball that lands on each syllable when it is sung: up in one move and down in the next.
    func ball(_ pieces: [KaraokeLineLayout.Piece], look: Look) -> [KaraokeAnimatedEvent] {
        guard animation.fillEffect == .bouncingBallGuide, let colors = look.colors else { return [] }
        let sung = pieces.filter { $0.endCs > $0.startCs }, size = Self.pixels(60 * unit)
        // 19j: an icon is a little larger, so its colors can be seen. With less room for the line it has fewer of them.
        let icon = animation.guideIcon, inks = icon?.inks(limit: min(detail.bands, max(1, eventLimit / max(1, 4 * sung.count)))) ?? [], radius = (icon == nil ? 6 : 10) * unit
        let iconSize = Self.pixels(100 * unit / CompositeVectorIcon.sizeFactor)
        let balls: [(head: String, drawing: String)] = icon == nil
            ? [("\\fscx\(size)\\fscy\(size)\\1c\(colors.sung)\\3c&HFFFFFF&\\bord\(Self.pixels(1.5 * unit))\\shad0\\p1", Self.fromCorner(KaraokeParticleShape.bokeh.drawing))]
            : inks.map { ("\\fscx\(iconSize)\\fscy\(iconSize)\\1c\($0.color ?? colors.sung)\($0.opacity < 1 ? "\\1a\($0.alpha())" : "")\\bord0\\shad0\\p1", $0.drawing) }
        /// On top of a syllable, or to the right of it in a column.
        func spot(_ piece: KaraokeLineLayout.Piece, _ height: Double = 0) -> CGPoint {
            let away = 0.42 * fontSize + radius + height
            return isVertical ? CGPoint(x: piece.center.x + away, y: piece.center.y) : CGPoint(x: piece.center.x, y: piece.center.y - away)
        }
        func hop(_ from: CGPoint, _ to: CGPoint, _ startCs: Int, _ endCs: Int, _ fade: String = "") -> [KaraokeAnimatedEvent] {
            guard endCs > startCs, startCs >= 0, endCs <= durationCs else { return [] }
            return balls.map { ball in
                KaraokeAnimatedEvent(
                    startCs: startCs, endCs: endCs, layer: look.layer + 2,
                    text: "{\\an5\\move(\(Self.pixels(from.x)),\(Self.pixels(from.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\(fade)\(ball.head)}\(ball.drawing){\\p0}"
                )
            }
        }
        guard let first = sung.first, let last = sung.last else { return [] }
        let height = 16 * unit
        var events = hop(spot(first, 1.5 * height), spot(first), max(0, first.startCs - 25), first.startCs, "\\fad(100,0)")
        for (piece, next) in zip(sung, sung.dropFirst()) {
            let (from, to) = (spot(piece), spot(next)), top = isVertical ? CGPoint(x: max(from.x, to.x) + height, y: (from.y + to.y) / 2) : CGPoint(x: (from.x + to.x) / 2, y: min(from.y, to.y) - height)
            let middle = (piece.startCs + next.startCs) / 2
            events += hop(from, top, piece.startCs, middle) + hop(top, to, middle, next.startCs)
        }
        return events + hop(spot(last), spot(last, height), last.startCs, min(durationCs, last.startCs + 30), "\\fad(0,150)")
    }
}
