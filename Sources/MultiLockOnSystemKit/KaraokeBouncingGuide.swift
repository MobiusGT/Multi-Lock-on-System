import CoreGraphics
import Foundation

// MARK: - 19l What the guide does as it lands

/// How the ball or the icon of `KaraokeFillEffect.bouncingBallGuide` behaves on its way from syllable to syllable. Each part can be
/// turned on alone.
public struct KaraokeGuideMotion: Codable, Equatable, Hashable, Sendable {
    /// `\fscx` and `\fscy`: it gives way as it lands and gets tall as it leaves.
    public var squashes: Bool
    /// `\frz`: once around on every hop.
    public var spins: Bool
    /// A short white light where it lands.
    public var flashes: Bool
    /// `\frz`: it rocks from side to side on the last syllable, and three small stars fly up.
    public var wobbles: Bool
    /// It stands on a syllable for a moment and presses it down. The syllable springs back as the guide leaves.
    public var pushesDown: Bool

    /// 19q: its lowest painted point lands on the ink of each syllable, so it goes further down to an `a` than to an `h`. Off in
    /// everything that was saved before, which lands at one height for the whole line.
    public var opticalHitboxEnabled: Bool
    /// 19q: a gap between the two, in pixels of a 720p video. Below 0 it sinks in.
    public var contactOffsetPx: Double
    /// 19q: colors of its icon by the name of a part, such as `Top Dome`. A part without one keeps its own.
    public var guidePartColorOverrides: [String: ASSColor]
    /// 19w: optional line track or trail following the guide. `.none` in everything saved before.
    public var trackKind: KaraokeGuideTrackKind { didSet { packTrail = nil } }
    /// 19w: optional `#RRGGBB` override for the track color. Empty follows the track's palette or line sung color.
    public var trackColorHex: String
    /// 19w: opacity of the track (`0.15...1.0`).
    public var trackOpacity: Double
    /// 19w: base width of the track in 720p pixels (`1.0...10.0`).
    public var trackWidthPx: Double
    /// 19r: what jumps out of the point where it lands. `.none` in everything saved before.
    public var impact: KaraokeBounceImpact
    /// 19r: it flies like a butterfly from syllable to syllable. Nil in everything saved before.
    public var flutterDrop: KaraokeFlutterDrop?
    /// How to travel between contacts. Omitted for all pre-20d guides.
    public var movement: KaraokeGuideMovement { didSet { packMovement = nil } }
    /// Self-contained so saved songs keep playing after the source pack is removed.
    public var packMovement: KaraokePackMovement?
    public var packTrail: KaraokePackTrail?
    var hasTrack: Bool { packTrail != nil || trackKind != .none }

    public static let contactOffsetRange = -4.0...8.0
    public static let trackOpacityRange = 0.15...1.0
    public static let trackWidthRange = 1.0...10.0
    public static let defaultTrackOpacity = 0.85
    public static let defaultTrackWidthPx = 3.0
    /// Nothing of all this, as in everything that was saved before 19l.
    public static let plain = Self(opticalHitboxEnabled: false)

    public init(
        squashes: Bool = false, spins: Bool = false, flashes: Bool = false, wobbles: Bool = false, pushesDown: Bool = false, opticalHitboxEnabled: Bool = true, contactOffsetPx: Double = 0,
        guidePartColorOverrides: [String: ASSColor] = [:], trackKind: KaraokeGuideTrackKind = .none, trackColorHex: String = "", trackOpacity: Double = defaultTrackOpacity,
        trackWidthPx: Double = defaultTrackWidthPx, impact: KaraokeBounceImpact = .none, flutterDrop: KaraokeFlutterDrop? = nil, movement: KaraokeGuideMovement = .classicHop
    ) {
        (self.squashes, self.spins, self.flashes, self.wobbles, self.pushesDown) = (squashes, spins, flashes, wobbles, pushesDown)
        (self.opticalHitboxEnabled, self.contactOffsetPx, self.guidePartColorOverrides) = (opticalHitboxEnabled, contactOffsetPx, guidePartColorOverrides)
        self.movement = movement
        self.trackKind = trackKind
        self.trackColorHex = ASSExporter.assColorCode(fromHex: trackColorHex) == nil ? "" : trackColorHex
        self.trackOpacity = trackOpacity.isFinite ? min(max(trackOpacity, Self.trackOpacityRange.lowerBound), Self.trackOpacityRange.upperBound) : Self.defaultTrackOpacity
        self.trackWidthPx = trackWidthPx.isFinite ? min(max(trackWidthPx, Self.trackWidthRange.lowerBound), Self.trackWidthRange.upperBound) : Self.defaultTrackWidthPx
        (self.impact, self.flutterDrop) = (impact, flutterDrop)
    }

    public var isEmpty: Bool { self == .plain }
    /// Whether it does anything but hop.
    var moves: Bool { packMovement != nil || movement != .classicHop || squashes || spins || flashes || wobbles || pushesDown || flutterDrop != nil }
    /// Also for values from a file that someone edited.
    var contactOffset: Double { contactOffsetPx.isFinite ? min(max(contactOffsetPx, Self.contactOffsetRange.lowerBound), Self.contactOffsetRange.upperBound) : 0 }
    var safeTrackColorHex: String { ASSExporter.assColorCode(fromHex: trackColorHex) == nil ? "" : trackColorHex }
    var clampedTrackOpacity: Double { trackOpacity.isFinite ? min(max(trackOpacity, Self.trackOpacityRange.lowerBound), Self.trackOpacityRange.upperBound) : Self.defaultTrackOpacity }
    var clampedTrackWidth: Double { trackWidthPx.isFinite ? min(max(trackWidthPx, Self.trackWidthRange.lowerBound), Self.trackWidthRange.upperBound) : Self.defaultTrackWidthPx }

    // MARK: Storage

    private enum CodingKeys: String, CodingKey {
        case squashes, spins, flashes, wobbles, pushesDown, opticalHitboxEnabled, contactOffsetPx, guidePartColorOverrides
        case trackKind, trackColorHex, trackOpacity, trackWidthPx
        case impact, flutterDrop, movement, packMovement, packTrail
    }

    /// A color that can't be read is left out, and the others stay.
    private struct Readable: Decodable {
        var color: ASSColor?
        init(from decoder: Decoder) { color = try? ASSColor(from: decoder) }
    }

    /// A part that a file does not have is off.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func has(_ key: CodingKeys) -> Bool { (try? c.decodeIfPresent(Bool.self, forKey: key)) == true }
        let stored = (try? c.decodeIfPresent([String: Readable].self, forKey: .guidePartColorOverrides)) ?? [:]
        // An icon has no more parts than layers.
        let colors = stored.compactMap { name, value in value.color.map { (KaraokeGATXCodec.cleaned(name, CompositeVectorIcon.maxPartLabel), $0) } }.filter { !$0.0.isEmpty }.sorted { $0.0 < $1.0 }
        let track = (try? c.decodeIfPresent(String.self, forKey: .trackKind)).flatMap(KaraokeGuideTrackKind.init(rawValue:)) ?? .none
        self.init(
            squashes: has(.squashes), spins: has(.spins), flashes: has(.flashes), wobbles: has(.wobbles), pushesDown: has(.pushesDown), opticalHitboxEnabled: has(.opticalHitboxEnabled),
            contactOffsetPx: (try? c.decodeIfPresent(Double.self, forKey: .contactOffsetPx)) ?? 0,
            guidePartColorOverrides: Dictionary(colors.prefix(CompositeVectorIcon.maxLayers)) { first, _ in first },
            trackKind: track,
            trackColorHex: (try? c.decodeIfPresent(String.self, forKey: .trackColorHex)) ?? "",
            trackOpacity: (try? c.decodeIfPresent(Double.self, forKey: .trackOpacity)) ?? Self.defaultTrackOpacity,
            trackWidthPx: (try? c.decodeIfPresent(Double.self, forKey: .trackWidthPx)) ?? Self.defaultTrackWidthPx,
            impact: (try? c.decodeIfPresent(KaraokeBounceImpact.self, forKey: .impact)) ?? .none, flutterDrop: try? c.decodeIfPresent(KaraokeFlutterDrop.self, forKey: .flutterDrop),
            movement: (try? c.decode(KaraokeGuideMovement.self, forKey: .movement)) ?? .classicHop
        )
        contactOffsetPx = contactOffset
        if let spec = try? c.decode(KaraokePackMovement.self, forKey: .packMovement) {
            movement = .classicHop
            packMovement = spec.clamped()
        }
        if let spec = try? c.decode(KaraokePackTrail.self, forKey: .packTrail) {
            trackKind = .none
            packTrail = spec.clamped()
        }
    }

    /// What is new since 19q is only there when it is used, so a preset of before is the same file as before.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(squashes, forKey: .squashes)
        try c.encode(spins, forKey: .spins)
        try c.encode(flashes, forKey: .flashes)
        try c.encode(wobbles, forKey: .wobbles)
        try c.encode(pushesDown, forKey: .pushesDown)
        if opticalHitboxEnabled { try c.encode(true, forKey: .opticalHitboxEnabled) }
        if contactOffset != 0 { try c.encode(contactOffset, forKey: .contactOffsetPx) }
        if !guidePartColorOverrides.isEmpty { try c.encode(guidePartColorOverrides, forKey: .guidePartColorOverrides) }
        if trackKind != .none { try c.encode(trackKind, forKey: .trackKind) }
        if !safeTrackColorHex.isEmpty { try c.encode(safeTrackColorHex, forKey: .trackColorHex) }
        if abs(clampedTrackOpacity - Self.defaultTrackOpacity) > 1e-6 { try c.encode(clampedTrackOpacity, forKey: .trackOpacity) }
        if abs(clampedTrackWidth - Self.defaultTrackWidthPx) > 1e-6 { try c.encode(clampedTrackWidth, forKey: .trackWidthPx) }
        if impact.isActive { try c.encode(impact, forKey: .impact) }
        try c.encodeIfPresent(flutterDrop, forKey: .flutterDrop)
        if movement != .classicHop { try c.encode(movement, forKey: .movement) }
        try c.encodeIfPresent(packMovement, forKey: .packMovement)
        try c.encodeIfPresent(packTrail, forKey: .packTrail)
    }
}

extension KaraokeAnimation {
    /// Whether the syllables move below the guide, so each needs events of its own.
    var pushesDown: Bool { hasGuide && guideMotion?.pushesDown == true }
    /// 19q: whether the ink of the letters counts.
    var needsInk: Bool { hasGuide && guideMotion?.opticalHitboxEnabled == true }
    /// 19q: the icon of the guide in the colors that were chosen for its parts.
    public var paintedGuide: CompositeVectorIcon? { guideIcon?.painted(guideMotion?.guidePartColorOverrides ?? [:]) }

    // MARK: 21g Independent bouncing guide

    /// Enables or disables the bouncing guide independently of Syllable Fill (`fillEffect`).
    /// A freshly enabled guide lands on the ink of each syllable by default (`Optical Hitbox`).
    /// Disabling the guide turns it off completely and clears unused guide icon/motion settings without touching Syllable Fill.
    public mutating func setGuideEnabled(_ enabled: Bool) {
        if enabled {
            if !hasGuide {
                hasGuide = true
                if guideMotion == nil { guideMotion = KaraokeGuideMotion() }
            }
        } else {
            hasGuide = false
            guideIcon = nil
            guideMotion = nil
        }
    }

    // MARK: 19q Changes

    /// Changes one thing about the guide. One without anything left is the guide of before again.
    public mutating func setGuide<Value>(_ part: WritableKeyPath<KaraokeGuideMotion, Value>, _ value: Value) {
        var motion = guideMotion ?? .plain
        motion[keyPath: part] = value
        guideMotion = motion.isEmpty ? nil : motion
    }

    /// Another icon has other parts, so it comes in its own colors.
    public mutating func setGuideIcon(_ icon: CompositeVectorIcon?) {
        guideIcon = icon
        resetGuideColors()
    }

    /// The color that a part had before is no change.
    public mutating func setGuideColor(_ hex: String, ofPart label: String) {
        guard let part = guideIcon?.parts.first(where: { $0.label == label }), let color = CharacterDialogueStyleOverride.parseColor(hex) else { return }
        var colors = guideMotion?.guidePartColorOverrides ?? [:]
        colors[label] = CharacterDialogueStyleOverride.parseColor(part.colorHex) == color ? nil : color
        setGuide(\.guidePartColorOverrides, colors)
    }

    public mutating func resetGuideColors() {
        if guideMotion?.guidePartColorOverrides.isEmpty == false { setGuide(\.guidePartColorOverrides, [:]) }
    }

    public mutating func setGuidePackMovement(_ spec: KaraokePackMovement?) {
        setGuideEnabled(true)
        setGuide(\.movement, .classicHop)
        setGuide(\.packMovement, spec?.clamped())
    }

    public mutating func setGuidePackTrail(_ spec: KaraokePackTrail?) {
        setGuideEnabled(true)
        setGuideTrack(.none)
        setGuide(\.packTrail, spec?.clamped())
    }

    /// 19w: sets the optional bounce guide line track; returning to `.none` clears unused track styling so untouched motion stays empty.
    public mutating func setGuideTrack(_ kind: KaraokeGuideTrackKind) {
        var motion = guideMotion ?? .plain
        motion.trackKind = kind
        if kind == .none {
            motion.trackColorHex = ""
            motion.trackOpacity = KaraokeGuideMotion.defaultTrackOpacity
            motion.trackWidthPx = KaraokeGuideMotion.defaultTrackWidthPx
        }
        guideMotion = motion.isEmpty ? nil : motion
    }
}

// MARK: - The syllable below it

extension KaraokeLineAnimator {
    /// How long the guide stands on a syllable before it leaves, in hundredths of a second: a quarter of it.
    func contact(_ piece: KaraokeLineLayout.Piece) -> Int {
        guard let guide = animation.guideMotion, guide.squashes || guide.pushesDown, piece.endCs - piece.startCs >= 12 else { return 0 }
        return min(12, max(4, (piece.endCs - piece.startCs) / 4))
    }

    /// How far a syllable gives way. A little less than its outline and shadow need between two rows.
    var pressDepth: Double { 0.12 * fontSize }

    /// Down while the guide stands on the syllable, and back with a small jump as it leaves.
    ///
    /// One event moves only once, and a sweep must not be cut in two. So the syllable turns by a fraction of a degree around a point far
    /// to its side, which looks like a way straight down and leaves its `\move` free. Next to another turn it has to use the move, and
    /// a sweep then waits below until the syllable was sung.
    func press(_ syllable: Range<Int>, _ piece: KaraokeLineLayout.Piece, _ motion: inout Motion) {
        let stays = contact(piece) * 10
        guard animation.pushesDown, stays > 0 else { return }
        let start = syllable.lowerBound, down = start + stays / 20 * 10, leaves = start + stays
        let left = syllable.upperBound - leaves, over = leaves + min(80, left / 20 * 10), rests = leaves + min(160, left / 10 * 10)
        func track(_ rest: Double, _ low: Double, _ high: Double) -> KaraokeTrack { KaraokeTrack([(start, rest), (down, low), (leaves, low), (over, high), (rests, rest)]) }
        motion.stretch(track(1, 1.05, 0.98), track(1, 0.88, 1.04))
        motion.press = track(0, pressDepth, -0.25 * pressDepth)
        guard !isPressed(motion, in: syllable) else { return }
        motion.press = .constant(0)
        guard motion.slide.changes(in: syllable).isEmpty, motion.hop.changes(in: syllable).isEmpty else { return }
        let waits = fill == .kf && durationMs - syllable.upperBound >= 40, end = waits ? syllable.upperBound : leaves
        motion.add(\.hop, KaraokeTrack([(start, 0), (down, -pressDepth), (end, -pressDepth), (min(durationMs, end + (waits ? 80 : max(20, min(80, left)))), 0)]))
    }

    /// Whether a text goes down by a turn in a part of the line. Any other turn would throw it far away.
    func isPressed(_ motion: Motion, in window: Range<Int>) -> Bool {
        guard motion.press.points.count > 1, !motion.press.changes(in: window).isEmpty, motion.origin == nil, !motion.pivots.contains(where: { $0.window.overlaps(window) }) else { return false }
        return [motion.angle, motion.lean, motion.spin].allSatisfy { $0.value(at: window.lowerBound) == 0 && $0.changes(in: window).isEmpty }
    }

    private var pressReach: Double { 4_000 * unit }

    /// To the left of a text, or above a column.
    func pressOrigin(_ center: CGPoint) -> CGPoint { isVertical ? CGPoint(x: center.x, y: center.y - pressReach) : CGPoint(x: center.x - pressReach, y: center.y) }

    /// `\frz` for a way toward the line, in pixels.
    func pressAngle(_ depth: Double) -> Double { -asin(depth / pressReach) * 180 / .pi - (isVertical ? 90 : 0) }
}

// MARK: - The guide

extension KaraokeLineAnimator {
    /// 19h: a ball that lands on each syllable when it is sung: up in one move and down in the next.
    func ball(_ pieces: [KaraokeLineLayout.Piece], look: Look) -> [KaraokeAnimatedEvent] {
        guard animation.hasGuide, let colors = look.colors else { return [] }
        let sung = pieces.filter { $0.endCs > $0.startCs }
        if let guide = animation.guideMotion, !guide.isEmpty { return bounces(sung, guide, look: look, sungColor: colors.sung) }
        let size = Self.pixels(60 * unit)
        // 19j: an icon is a little larger, so its colors can be seen. With less room for the line it has fewer of them.
        let icon = animation.guideIcon, inks = icon.map { $0.inks(limit: guideLayers(of: $0, hops: sung.count, eventsEach: 4)) } ?? [], radius = (icon == nil ? 6 : 10) * unit
        let iconSize = Self.pixels(100 * unit / CompositeVectorIcon.sizeFactor)
        let balls: [(head: String, drawing: String)] = icon == nil
            ? [("\\fscx\(size)\\fscy\(size)\\1c\(colors.sung)\\3c&HFFFFFF&\\bord\(Self.pixels(1.5 * unit))\\shad0\\p1", Self.fromCorner(KaraokeParticleShape.bokeh.drawing))]
            : inks.map { ("\\fscx\(iconSize)\\fscy\(iconSize)\\1c\($0.color ?? colors.sung)\($0.opacity < 1 ? "\\1a\($0.alpha())" : "")\\bord0\\shad0\\p1", $0.drawing) }
        func hop(_ from: CGPoint, _ to: CGPoint, _ startCs: Int, _ endCs: Int, _ fade: String = "") -> [KaraokeAnimatedEvent] {
            guard endCs > startCs, startCs >= 0, endCs <= durationCs else { return [] }
            return balls.map { ball in
                KaraokeAnimatedEvent(
                    startCs: startCs, endCs: endCs, layer: look.layer + 2,
                    text: "{\\an5\\move(\(Self.pixels(from.x)),\(Self.pixels(from.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\(fade)\(ball.head)}\(ball.drawing){\\p0}"
                )
            }
        }
        func spot(_ piece: KaraokeLineLayout.Piece, _ height: Double = 0) -> CGPoint { above(piece, 0.42 * fontSize + radius + height) }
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

    /// 20b: how many layers of its icon the guide is drawn with: all of them while half of the line has room for that, whatever else the
    /// line goes without. Without its upper layers an icon has no face.
    private func guideLayers(of icon: CompositeVectorIcon, hops: Int, eventsEach: Int) -> Int {
        let all = icon.layers.count, room = eventLimit / 2 / max(1, hops * eventsEach)
        return all <= room ? all : min(all, detail.bands, max(1, room))
    }

    /// Over the middle of a syllable, or to the right of it in a column.
    private func above(_ piece: KaraokeLineLayout.Piece, _ away: Double) -> CGPoint {
        isVertical ? CGPoint(x: piece.center.x + away, y: piece.center.y) : CGPoint(x: piece.center.x, y: piece.center.y - away)
    }

    /// How far the ink of each syllable reaches away from its middle, with its outline: where a guide touches it.
    private func contactHeights(_ sung: [KaraokeLineLayout.Piece], _ guide: KaraokeGuideMotion, look: Look) -> [Double] {
        let heights = guide.opticalHitboxEnabled
            ? KaraokeOpticalHitbox.smooth(sung.map { $0.inkReach.map { $0 * (isVertical ? fontScale.width : fontScale.height) + look.outline } }, usual: 0.42 * fontSize)
            : Array(repeating: 0.42 * fontSize, count: sung.count)
        // Impacts and the guide share this plane, including the deliberate miss of M28.
        guard guide.movement == .neverQuiteLands else { return heights }
        return heights.map { $0 + (5 - min(0, guide.contactOffset)) * unit }
    }

    /// 19r: the point where the guide lands on each syllable.
    func guideContacts(_ sung: [KaraokeLineLayout.Piece], _ guide: KaraokeGuideMotion, look: Look) -> [CGPoint] {
        zip(sung, contactHeights(sung, guide, look: look)).map { above($0, $1) }
    }

    /// One straight part of the way of the guide. Sizes are shares of its own, and angles are degrees.
    struct Leg {
        var startCs: Int
        var endCs: Int
        var from: CGPoint
        var to: CGPoint
        /// How long the move takes, in milliseconds. Nil for all of it.
        var moveMs: Int?
        var size = CGSize(width: 1, height: 1)
        /// Each with its times in milliseconds of the leg.
        var sizes: [(from: Int, to: Int, size: CGSize)] = []
        var angle = 0.0
        var angles: [(from: Int, to: Int, angle: Double)] = []
        var fade = ""
        var transforms = ""
        /// 19r: how far its wings are open, from 1. Everything but its body gets as narrow as they are.
        var wing = 1.0
        var wings: [(from: Int, to: Int, share: Double)] = []
    }

    /// 19l: the guide with what its landings do. It flies along a parabola that is cut into straight parts, two for a line with many
    /// syllables or colors and up to four for the others.
    ///
    /// 19q: with an optical hitbox it lands on the ink of each syllable with its own lowest painted point.
    private func bounces(_ sung: [KaraokeLineLayout.Piece], _ guide: KaraokeGuideMotion, look: Look, sungColor: String) -> [KaraokeAnimatedEvent] {
        guard !sung.isEmpty else { return [] }
        // One that only hops is as large and as high as without any of this.
        let icon = animation.paintedGuide, radius = (icon == nil ? (guide.moves ? 7 : 6) : (guide.moves ? 13 : 10)) * unit, usual = 10 * radius / (icon == nil ? 1 : CompositeVectorIcon.sizeFactor)
        // Half of the line is for the guide with its track, and the rest for everything else.
        let totalRoom = max(1, eventLimit / 2)
        // 20b: a landing and two parts of a hop with every layer of its icon come first. The track gets what is left of that.
        let pack = guide.packMovement?.clamped()
        let movement = pack == nil ? guide.movement : .classicHop
        let staysOnPlane = pack?.staysOnPlane ?? movement.staysOnPlane
        // 20n: while one of the two that leapfrog lands, the other one waits behind it, and needs its own events for that.
        let waits = movement == .leapfrog && sung.count > 1 ? sung.count { contact($0) > 0 } : 0
        let minimum = movement == .classicHop ? 3 : (movement == .spinningClash ? 6 : (waits > 0 ? 5 : 4))
        var colors = icon.map { guideLayers(of: $0, hops: sung.count, eventsEach: minimum) } ?? 1
        let least = min(totalRoom, 3 * sung.count * colors)
        let wholeRoom = !guide.hasTrack ? totalRoom : max(least, totalRoom * 2 / 3)
        // 19r: the two butterflies that follow get what the first one leaves.
        let flutter = guide.flutterDrop, isSwarm = flutter?.flight == .trailingSwarm && sung.count > 1, room = isSwarm ? max(least, wholeRoom * 3 / 5) : wholeRoom
        // 20n: a catch needs both of its guides on each hop. On a long line they rather have fewer layers than one of them is missing.
        if movement == .catch { colors = min(colors, max(1, (room - (guide.flashes ? sung.count : 0)) / (3 * sung.count))) }
        let parts = (detail.bands > 4 && guide.moves ? [4, 3] : []).first { sung.count * ($0 + 1) * colors <= room } ?? 2
        let inks = icon?.inks(limit: colors) ?? [], rim = icon == nil ? 1.5 * unit : 0
        typealias Paint = (paint: String, drawing: String, hasWings: Bool)
        let layers: [Paint] = icon == nil
            ? [("\\1c\(sungColor)\\3c&HFFFFFF&\\bord\(Self.pixels(1.5 * unit))\\shad0", Self.fromCorner(KaraokeParticleShape.bokeh.drawing), true)]
            : inks.enumerated().map { number, ink in
                ("\\1c\(ink.color ?? sungColor)\(ink.opacity < 1 ? "\\1a\(ink.alpha())" : "")\\bord0\\shad0", ink.drawing, icon?.layers[number].partLabel != "Body")
            }

        func point(_ point: CGPoint) -> String { "\(Self.pixels(point.x)),\(Self.pixels(point.y))" }
        func size(_ size: CGSize) -> String { "\\fscx\(Self.pixels(usual * size.width))\\fscy\(Self.pixels(usual * size.height))" }
        /// 19r: the size of a butterfly. Its wings close while it gives way, so its width and its height each have changes of their own.
        func flapping(_ leg: Leg, _ paint: Paint, _ part: Double) -> (first: String, changes: [String]) {
            guard flutter != nil, paint.hasWings else {
                func own(_ size: CGSize) -> CGSize { CGSize(width: size.width * part, height: size.height * part) }
                return (size(own(leg.size)), leg.sizes.map { "\\t(\($0.from),\($0.to),\(size(own($0.size))))" })
            }
            return (
                size(CGSize(width: leg.wing * part, height: leg.size.height * part)),
                leg.wings.map { "\\t(\($0.from),\($0.to),\\fscx\(Self.pixels(usual * part * $0.share)))" } + leg.sizes.map { "\\t(\($0.from),\($0.to),\\fscy\(Self.pixels(usual * part * $0.size.height)))" }
            )
        }
        func fly(_ leg: Leg, as own: [Paint]? = nil, at part: Double = 1) -> [KaraokeAnimatedEvent] {
            guard leg.startCs >= 0, leg.endCs > leg.startCs, leg.endCs <= durationCs else { return [] }
            let place = leg.from == leg.to ? "\\pos(\(point(leg.from)))" : "\\move(\(point(leg.from)),\(point(leg.to))\(leg.moveMs.map { ",0,\($0)" } ?? ""))"
            let turns = guide.spins || !leg.angles.isEmpty ? "\\frz\(Self.pixels(leg.angle))" : ""
            let turning = leg.angles.map { "\\t(\($0.from),\($0.to),\\frz\(Self.pixels($0.angle)))" }
            return (own ?? layers).map { layer in
                let size = flapping(leg, layer, part)
                return KaraokeAnimatedEvent(
                    startCs: leg.startCs, endCs: leg.endCs, layer: look.layer + 2,
                    text: "{\\an5\(place)\(leg.fade)\(layer.paint)\(size.first)\(turns)\((size.changes + turning).joined())\(leg.transforms)\\p1}\(layer.drawing){\\p0}"
                )
            }
        }
        /// The wings go on beating from one part of a way to the next one.
        func flap(_ leg: inout Leg, from startCs: Int, to endCs: Int) {
            guard flutter != nil, leg.endCs > leg.startCs, endCs > startCs else { return }
            let beat = KaraokeFlutterDrop.flaps(over: (endCs - startCs) * 10, in: ((leg.startCs - startCs) * 10)..<((leg.endCs - startCs) * 10))
            (leg.wing, leg.wings) = (beat.first, beat.changes)
        }

        let height = (guide.moves ? 22 : 16) * unit, squashed = CGSize(width: 1.22, height: 0.78), tall = CGSize(width: 0.94, height: 1.08), whole = CGSize(width: 1, height: 1) // grid: ok shares of the size of a drawing
        // What touches: the paint of the guide, and the letters with their outline. Beside a column it is the left edge of the guide.
        let isOptical = guide.opticalHitboxEnabled, hitbox = !isOptical ? nil : icon == nil ? KaraokeOpticalHitbox.ball : icon.flatMap { KaraokeOpticalHitbox($0) }
        let heights = contactHeights(sung, guide, look: look)
        func reach(_ size: CGSize, _ angles: [Double]) -> Double {
            guard let hitbox else { return radius }
            let side = isVertical ? CGVector(dx: -1, dy: 0) : CGVector(dx: 0, dy: 1)
            return (angles.map { hitbox.extent(toward: side, at: $0, scale: size) }.max() ?? 0) * usual / 100 + rim + guide.contactOffset * unit
        }
        func spot(_ place: Int, _ height: Double = 0, _ size: CGSize = whole, angles: [Double] = [0]) -> CGPoint { above(sung[place], heights[place] + reach(size, angles) + height) }
        func isFlat(_ place: Int) -> Bool { guide.squashes && contact(sung[place]) > 0 }
        /// Where it leaves from: lower when the syllable gives way, and when it is flat itself.
        func low(_ place: Int) -> CGPoint {
            guard contact(sung[place]) > 0 else { return spot(place) }
            let press = guide.pushesDown && movement != .neverQuiteLands ? pressDepth : 0
            return isOptical ? spot(place, -press, isFlat(place) ? squashed : whole) : spot(place, -press - (guide.squashes ? 0.15 * radius : 0))
        }
        /// 20n: where the second guide of a leapfrog waits for its first jump: a little before the first syllable.
        func behind() -> CGPoint {
            let (from, to) = (low(0), spot(1)), back = -2.2 * radius
            let way = isVertical ? (to.y < from.y ? -1.0 : 1) : (to.x < from.x ? -1.0 : 1)
            return isVertical ? CGPoint(x: from.x, y: from.y + way * back) : CGPoint(x: from.x + way * back, y: from.y)
        }
        func land(_ place: Int) -> [KaraokeAnimatedEvent] {
            let piece = sung[place], stays = contact(piece), half = stays / 2 * 10
            var leg = Leg(startCs: piece.startCs, endCs: piece.startCs + stays, from: spot(place), to: low(place), moveMs: half)
            // An event moves only once. A guide that would get tall while it still stands there would sink into the letters.
            if guide.squashes { leg.sizes = [(0, half, squashed)] + (isOptical ? [] : [(half, stays * 10, tall)]) }
            // 19r: a butterfly folds its wings halfway while it sits.
            if flutter != nil { leg.wings = [(0, half, 0.7), (half, stays * 10, 1)] }
            if stays > 0, waits > 0 {
                // 20n: the other one stands where its next jump begins. It comes with the first landing and goes with the last one.
                let isFirst = place == 0
                var other = Leg(startCs: leg.startCs, endCs: leg.endCs, from: isFirst ? behind() : low(place - 1), to: isFirst ? behind() : spot(place - 1), moveMs: half)
                other.fade = isFirst ? "\\fad(\(half),0)" : place == last ? "\\fad(0,\(half))" : ""
                flap(&other, from: other.startCs, to: other.endCs)
                return (guide.flashes ? [light(at: above(piece, heights[place]), piece.startCs, look: look)].compactMap(\.self) : []) + fly(other) + fly(leg)
            }
            return (guide.flashes ? [light(at: above(piece, heights[place]), piece.startCs, look: look)].compactMap(\.self) : []) + (stays > 0 ? fly(leg) : [])
        }
        /// Out of its flat shape as it leaves.
        func springs(_ leg: inout Leg, over ms: Int) {
            leg.size = isOptical ? squashed : tall
            let half = movement == .classicHop ? ms / 2 : ms / 20 * 10
            leg.sizes = isOptical && half > 0 ? [(0, half, tall), (half, ms, whole)] : [(0, ms, whole)]
        }

        let last = sung.count - 1
        let entry = spot(0, staysOnPlane ? 0 : 1.5 * height)
        var arrival = Leg(startCs: max(0, sung[0].startCs - 25), endCs: sung[0].startCs, from: entry, to: spot(0), fade: "\\fad(100,0)")
        if flutter != nil {
            // 19r: down from the side that the line begins on.
            arrival.startCs = max(0, sung[0].startCs - 40)
            arrival.from = isVertical ? CGPoint(x: arrival.from.x + height, y: arrival.from.y - 2 * height) : CGPoint(x: arrival.from.x - 2 * height, y: arrival.from.y - height)
            flap(&arrival, from: arrival.startCs, to: arrival.endCs)
        }
        // A ricochet touches the same ceiling over tall and short syllables.
        func altitude(_ p: CGPoint) -> Double { isVertical ? p.x : -p.y }
        let ceiling = movement == .ceilingRicochet ? sung.indices.map { altitude(spot($0)) }.max() : nil
        var events = fly(arrival)
        var hopArcs: [KaraokeGuideHopArc] = []
        // Reserve contact, entry and exit layers first. The same allowance goes to every flight.
        let flightRoom = max(0, room - colors * (sung.count + waits + 2) - (guide.flashes ? sung.count : 0)) / max(1, last)
        for place in 0..<last {
            events += land(place)
            let (piece, next) = (sung[place], sung[place + 1])
            let start = piece.startCs + contact(piece), length = next.startCs - start, count = min(parts, max(1, length / 4)), (from, to) = (low(place), spot(place + 1))
            guard length > 0 else { continue }
            let turn = guide.spins && length >= 16 ? (isVertical || to.x >= from.x ? -360.0 : 360) : 0
            var arc = KaraokeGuideHopArc(
                hopIndex: place, startCs: start, endCs: next.startCs, from: from, to: to,
                contactFrom: above(piece, heights[place]), contactTo: above(next, heights[place + 1]),
                apexHeight: height, isVertical: isVertical
            )
            if movement != .classicHop || pack != nil {
                if let ceiling { arc.apexHeight = ceiling + 38 * unit - altitude(arc.middle) }
                let waiting = from
                if movement == .leapfrog {
                    // The waiting guide becomes the jumper on the following syllable.
                    arc.from = place == 0 ? behind() : spot(place - 1)
                }
                let slots = flightRoom / max(1, colors)
                let gap = piece.text.last?.isWhitespace == true || next.text.first?.isWhitespace == true
                    || next.startCs > piece.endCs || abs(arc.span) > (piece.length + next.length) / 2 + 2 * unit
                let legs: [Leg]
                if let pack {
                    arc.path = pack.frames(arc, unit: unit, slots: slots, spin: turn) { reach($0, [$1]) }
                    legs = packLegs(pack, arc: arc, slots: slots, radius: radius)
                    events += packProps(pack, arc: arc, radius: radius, layer: look.layer + 1, color: sungColor,
                                        limit: flightRoom - legs.count * colors)
                } else {
                    arc.path = movementPath(movement, arc: arc, limit: movement.legLimit(slots), gap: gap, final: place + 1 == last,
                                            spin: turn) { reach($0, [$1]) }
                    legs = movementLegs(movement, arc: arc, waiting: waiting, slots: slots)
                    events += movementProps(movement, arc: arc, radius: radius, final: place + 1 == last, layer: look.layer + 1,
                                            color: sungColor, limit: flightRoom - legs.count * colors)
                }
                hopArcs.append(arc)
                for (index, step) in legs.enumerated() {
                    var leg = step
                    if index == 0, isFlat(place), movement != .leapfrog, leg.sizes.isEmpty {
                        springs(&leg, over: (leg.endCs - leg.startCs) * 10)
                    }
                    flap(&leg, from: start, to: next.startCs)
                    events += fly(leg)
                }
                continue
            }
            // 19r: a butterfly leans into its way instead, and is level again as it lands.
            let bank = flutter != nil && turn == 0 ? (isVertical || to.x >= from.x ? -1 : 1) * KaraokeFlutterDrop.bank : 0
            func way(_ part: Int) -> (cs: Int, point: CGPoint, angle: Double) {
                let share = Double(part) / Double(count), up = 4 * height * share * (1 - share)
                let line = CGPoint(x: from.x + (to.x - from.x) * share, y: from.y + (to.y - from.y) * share)
                return (start + length * part / count, isVertical ? CGPoint(x: line.x + up, y: line.y) : CGPoint(x: line.x, y: line.y - up), turn == 0 && bank != 0 && part > 0 && part < count ? bank * sin(.pi * share) : turn * share)
            }
            // Follow the actual quantized legs, including uneven durations on short Classic hops.
            if guide.packTrail != nil {
                arc.path = (0...count).map {
                    let pose = way($0)
                    return KaraokeGuideFrame(cs: pose.cs, point: pose.point, angle: pose.angle, yaw: 0, scale: whole, alpha: 0)
                }
            }
            hopArcs.append(arc)
            for part in 0..<count {
                let (one, other) = (way(part), way(part + 1)), life = (other.cs - one.cs) * 10
                var leg = Leg(startCs: one.cs, endCs: other.cs, from: one.point, to: other.point, angle: one.angle)
                if turn != 0 || bank != 0 { leg.angles = [(0, life, other.angle)] }
                // A hop in one part has no end of its own to lean at.
                if bank != 0, count == 1 { leg.angles = [(0, life / 2, bank), (life / 2, life, 0)] }
                if part == 0, isFlat(place) { springs(&leg, over: life) }
                flap(&leg, from: start, to: next.startCs)
                events += fly(leg)
            }
        }
        // 19r: the others are behind the first one, so they come before it in the same layer.
        let followers = isSwarm ? swarm(behind: hopArcs, room: wholeRoom - events.count - 4 * colors) { step in
            var leg = Leg(startCs: step.startCs, endCs: step.endCs, from: step.from, to: step.to, fade: step.fade)
            (leg.wing, leg.wings, leg.angle) = (step.flaps.first, step.flaps.changes, step.angles.first)
            leg.angles = [(0, (step.endCs - step.startCs) * 10, step.angles.last)]
            return fly(leg, as: Array(layers.prefix(step.layers)), at: step.size)
        } : []
        if hopArcs.isEmpty, guide.hasTrack {
            // Single-syllable line: trace the entry drop into the syllable so tracks still preview cleanly.
            let entryStart = guide.packTrail == nil ? max(0, sung[0].startCs - 25) : arrival.startCs
            if sung[0].startCs > entryStart {
                hopArcs.append(KaraokeGuideHopArc(
                    hopIndex: 0, startCs: entryStart, endCs: sung[0].startCs, from: entry, to: spot(0),
                    contactFrom: entry, contactTo: above(sung[0], heights[0]),
                    apexHeight: staysOnPlane ? 0 : height * 0.5, isVertical: isVertical
                ))
                if guide.packTrail != nil {
                    hopArcs[0].path = [(entryStart, arrival.from), (arrival.endCs, arrival.to)].map {
                        KaraokeGuideFrame(cs: $0.0, point: $0.1, angle: 0, yaw: 0, scale: whole, alpha: 0)
                    }
                }
            }
        }
        let trackEvents: [KaraokeAnimatedEvent]
        if guide.hasTrack {
            let free = max(0, totalRoom - events.count - followers.count)
            let baseBudget = detail.bands <= 1 ? min(free, max(1, hopArcs.count)) : (detail.isThin ? free / 2 : free)
            // 21h: when a multi-guide movement + rich icon is already near the 1,500-event playback warning threshold,
            // trim segmented trail density gracefully while keeping >= 2 events per hop.
            let warningHeadroom = KaraokeEventBudget.playbackWarningThreshold - 120 - events.count - followers.count
            let budget = events.count > 650 ? min(baseBudget, max(hopArcs.count * 2, warningHeadroom)) : baseBudget
            if let trail = guide.packTrail {
                trackEvents = packTrailEvents(trail.clamped(), hops: hopArcs, layer: look.layer + 1, budget: budget)
            } else {
                trackEvents = guideTrackEvents(hops: hopArcs, guide: guide, look: look, sungColor: sungColor, budget: budget)
            }
        } else {
            trackEvents = []
        }
        events += land(last)
        let start = sung[last].startCs + contact(sung[last]), left = min(durationCs - start, 110)
        guard guide.wobbles, left >= 30 else {
            var leg = Leg(startCs: start, endCs: min(durationCs, start + 30), from: low(last), to: spot(last, staysOnPlane ? 0 : height), fade: "\\fad(0,150)")
            if isOptical, isFlat(last) { springs(&leg, over: 120) }
            flap(&leg, from: start, to: start + 30)
            return trackEvents + followers + events + fly(leg)
        }
        // Four times to the side and back, as fast as the line allows. 19q: high enough for its lowest corner on both sides.
        let swing = min(120, left * 6 / 50 * 10), lean = 18.0
        var rest = Leg(startCs: start, endCs: start + left, from: low(last), to: spot(last, angles: isOptical ? [0, lean, -lean] : [0]), moveMs: 60, fade: "\\fad(0,150)")
        rest.angles = [lean, -lean, lean, -lean, 0].enumerated().map { ($0.offset * swing, ($0.offset + 1) * swing, $0.element) }
        if isFlat(last) { springs(&rest, over: 60) }
        flap(&rest, from: start, to: start + left)
        return trackEvents + followers + events + fly(rest) + stars(around: spot(last, radius), start + 5 * swing / 10, until: start + left, look: look)
    }

    /// A white light that spreads out on the syllable.
    private func light(at center: CGPoint, _ startCs: Int, look: Look) -> KaraokeAnimatedEvent? {
        let end = min(durationCs, startCs + 18)
        guard end - startCs >= 6 else { return nil }
        func size(_ part: Double) -> String { "\\fscx\(Self.pixels(130 * unit * part))\\fscy\(Self.pixels(70 * unit * part))" }
        return KaraokeAnimatedEvent(
            startCs: startCs, endCs: end, layer: look.layer + 1,
            text: "{\\an5\\pos(\(Self.pixels(center.x)),\(Self.pixels(center.y)))\\1c&HFFFFFF&\\1a&H30&\\bord0\\shad0\(Self.blurTag(3 * unit))\(size(0.5))\\t(0,\((end - startCs) * 10),0.6,\(size(1.6))\\1a&HFF&)\\p1}\(Self.fromCorner(KaraokeParticleShape.bokeh.drawing)){\\p0}"
        )
    }

    /// Three small stars that say that something was caught.
    private func stars(around center: CGPoint, _ startCs: Int, until endCs: Int, look: Look) -> [KaraokeAnimatedEvent] {
        guard endCs - startCs >= 6 else { return [] }
        return [-50.0, 0, 50].map { degrees in
            let angle = degrees * .pi / 180, reach = 24 * unit, size = Self.pixels(34 * unit), small = Self.pixels(16 * unit)
            let from = CGPoint(x: center.x + sin(angle) * reach / 3, y: center.y - cos(angle) * reach / 3), to = CGPoint(x: center.x + sin(angle) * reach, y: center.y - cos(angle) * reach)
            return KaraokeAnimatedEvent(
                startCs: startCs, endCs: endCs, layer: look.layer + 2,
                text: "{\\an5\\move(\(Self.pixels(from.x)),\(Self.pixels(from.y)),\(Self.pixels(to.x)),\(Self.pixels(to.y)))\\1c&H5ED7FF&\\bord0\\shad0\(Self.blurTag(0.6 * unit))"
                    + "\\fscx\(size)\\fscy\(size)\\fad(0,120)\\t(\\frz\(Self.pixels(degrees))\\fscx\(small)\\fscy\(small))\\p1}\(Self.fromCorner(KaraokeParticleShape.star.drawing)){\\p0}"
            )
        }
    }
}
