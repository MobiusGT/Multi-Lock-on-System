import CoreGraphics
import Foundation

// MARK: - 19h Gradients

/// What a gradient colors.
public enum GradientTarget: String, CaseIterable, Codable, Sendable {
    /// `\1c`: the letters.
    case fill
    /// 19n: `\2c`: the letters that come next.
    case secondary
    /// `\3c`: their edges.
    case outline
    case both

    var hasFill: Bool { self == .fill || self == .both }
    var hasOutline: Bool { self == .outline || self == .both }
    /// 19n
    var hasNext: Bool { self == .secondary }
}

/// Which way a gradient runs.
public enum GradientMode: String, CaseIterable, Codable, Sendable {
    /// From the top to the bottom: bands with a `\clip` each.
    case vertical
    /// From one end of a row to the other. A letter has the color of its place in the row.
    case horizontalLine
    /// All of it in every syllable.
    case horizontalPerSyllable
    /// The same step from letter to letter, also into the next row.
    case perCharacterStep
    // 19n
    /// From the top of the first letter to the foot of the last one: every letter has bands of its own.
    case diagonal
    /// From the top to the bottom, up and down along the row.
    case wave

    /// Whether single letters have colors of their own.
    var isAlong: Bool { self != .vertical }
    /// 19n: whether it needs bands with a `\clip` each.
    var isAcross: Bool { self == .vertical || self == .diagonal || self == .wave }

    /// 19n: the place in the colors for a place along the row and one across it, all from 0 to 1.
    func place(_ along: Double, _ across: Double) -> Double {
        switch self {
        case .vertical: across
        case .horizontalLine, .horizontalPerSyllable, .perCharacterStep: along
        case .diagonal: 0.65 * along + 0.35 * across
        case .wave: min(1, max(0, across + 0.35 * sin(4 * .pi * along)))
        }
    }
}

/// Two to five colors in place of the one color of sung syllables, of the edges, or of both.
public struct KaraokeGradientConfig: Codable, Equatable, Hashable, Sendable {
    public static let stopRange = 2...5
    /// Of a gradient from the top to the bottom.
    public static let bandCount = 8
    public static let ultraBandCount = 12
    /// 19n: of one with bands and letters at once.
    static let letterBandCount = 5
    /// 19n: seconds from the first color to the last one and back.
    public static let flowRange = 0.5...8.0
    public static let usualFlow = 2.4 // grid: ok seconds, not layout

    /// `#RRGGBB`, from the top or from the start of the line.
    public var stops: [String]
    /// For the edges when the gradient colors both. Empty for the same colors as the letters.
    public var outlineStops: [String]
    public var target: GradientTarget
    public var mode: GradientMode
    /// Twelve bands in place of eight.
    public var isUltra: Bool
    // 19n: all three are off in everything that was saved before.
    /// From the bottom to the top, or from the end of the line to its start.
    public var isReversed: Bool
    /// Seconds from the first color to the last one and back, while they run through the letters. Nil for colors that stay.
    public var flowSeconds: Double?
    /// Whether the bands go up and down with the letters, and make way for one color while the letters turn.
    public var isMotionSynced: Bool

    public init(
        stops: [String], outlineStops: [String] = [], target: GradientTarget = .fill, mode: GradientMode = .vertical, isUltra: Bool = false, isReversed: Bool = false,
        flowSeconds: Double? = nil, isMotionSynced: Bool = false
    ) {
        (self.stops, self.outlineStops, self.target, self.mode, self.isUltra) = (stops, outlineStops, target, mode, isUltra)
        (self.isReversed, self.flowSeconds, self.isMotionSynced) = (isReversed, flowSeconds, isMotionSynced)
    }

    public init(
        _ palette: KaraokeGradientPalette, target: GradientTarget = .fill, mode: GradientMode = .vertical, isUltra: Bool = false, isReversed: Bool = false,
        flowSeconds: Double? = nil, isMotionSynced: Bool = false
    ) {
        self.init(stops: palette.stops, target: target, mode: mode, isUltra: isUltra, isReversed: isReversed, flowSeconds: flowSeconds, isMotionSynced: isMotionSynced)
    }

    private enum CodingKeys: String, CodingKey { case stops, outlineStops, target, mode, isUltra, isReversed, flowSeconds, isMotionSynced }

    /// Without two colors there is no gradient, and the animation then goes without one.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func colors(_ key: CodingKeys) -> [String] {
            Array(((try? c.decodeIfPresent([String].self, forKey: key)) ?? []).filter { ASSExporter.assColorCode(fromHex: $0) != nil }.prefix(Self.stopRange.upperBound))
        }
        self.init(
            stops: colors(.stops), outlineStops: colors(.outlineStops), target: try c.decode(GradientTarget.self, forKey: .target),
            mode: try c.decode(GradientMode.self, forKey: .mode), isUltra: (try? c.decodeIfPresent(Bool.self, forKey: .isUltra)) ?? false,
            isReversed: (try? c.decodeIfPresent(Bool.self, forKey: .isReversed)) ?? false,
            flowSeconds: (try? c.decodeIfPresent(Double.self, forKey: .flowSeconds)).flatMap { $0.isFinite ? min(max($0, Self.flowRange.lowerBound), Self.flowRange.upperBound) : nil },
            isMotionSynced: (try? c.decodeIfPresent(Bool.self, forKey: .isMotionSynced)) ?? false
        )
        guard stops.count >= Self.stopRange.lowerBound else {
            throw DecodingError.dataCorruptedError(forKey: .stops, in: c, debugDescription: "A gradient has two to five colors")
        }
        if outlineStops.count < Self.stopRange.lowerBound { outlineStops = [] }
    }

    /// What it does not have is not written, so a gradient of before is the same text as before.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(stops, forKey: .stops)
        try c.encode(outlineStops, forKey: .outlineStops)
        try c.encode(target, forKey: .target)
        try c.encode(mode, forKey: .mode)
        try c.encode(isUltra, forKey: .isUltra)
        if isReversed { try c.encode(true, forKey: .isReversed) }
        try c.encodeIfPresent(flowSeconds, forKey: .flowSeconds)
        if isMotionSynced { try c.encode(true, forKey: .isMotionSynced) }
    }

    public var bands: Int { mode.isAlong ? Self.letterBandCount : isUltra ? Self.ultraBandCount : Self.bandCount }

    /// 19n: **Flip Direction**: the first color is where the last one was.
    public mutating func flip() { isReversed.toggle() }

    /// 19n: the place in the colors for one from the top or the start of the line.
    func place(_ share: Double) -> Double { isReversed ? 1 - share : share }

    /// One more color, halfway between the last two, so the others stay as they are.
    public static func addStop(to stops: inout [String]) {
        guard (stopRange.lowerBound..<stopRange.upperBound).contains(stops.count),
              let last = CharacterDialogueStyleOverride.parseColor(stops[stops.count - 1]), let before = CharacterDialogueStyleOverride.parseColor(stops[stops.count - 2])
        else { return }
        func middle(_ part: KeyPath<ASSColor, UInt8>) -> UInt8 { UInt8((Int(before[keyPath: part]) + Int(last[keyPath: part])) / 2) }
        stops.insert(CharacterDialogueStyleOverride.hexString(from: ASSColor(red: middle(\.red), green: middle(\.green), blue: middle(\.blue))), at: stops.count - 1)
    }

    /// Two always stay.
    public static func removeStop(at place: Int, from stops: inout [String]) {
        guard stops.count > stopRange.lowerBound, stops.indices.contains(place) else { return }
        stops.remove(at: place)
    }

    /// A color of `.ass` like `&H00FF00&`, for a place from 0 to 1.
    public func fillColor(at share: Double) -> String { Self.color(stops, at: share) }
    public func outlineColor(at share: Double) -> String { Self.color(outlineStops.count < 2 ? stops : outlineStops, at: share) }

    private static func color(_ stops: [String], at share: Double) -> String {
        let codes = stops.prefix(stopRange.upperBound).compactMap { ASSExporter.assColorCode(fromHex: $0) }
        guard let first = codes.first, let last = codes.last else { return "&HFFFFFF&" }
        let place = min(1, max(0, share.isFinite ? share : 0)) * Double(codes.count - 1), stop = Int(place)
        guard codes.count > 1, stop < codes.count - 1 else { return codes.count > 1 ? last : first }
        return KaraokeLineAnimator.mix(codes[stop], codes[stop + 1], place - Double(stop))
    }
}

/// Colors for a gradient under a name.
public struct KaraokeGradientPalette: Identifiable, Equatable, Hashable, Sendable {
    public let name: String
    public let stops: [String]

    public var id: String { name }

    public static let sunset = Self(name: "Sunset", stops: ["#FFD36E", "#FF7A59", "#C94B9B"])
    public static let neonCyber = Self(name: "Neon Cyber", stops: ["#3CF2FF", "#8A5CFF", "#FF4FD8"])
    public static let pastelMint = Self(name: "Pastel Mint", stops: ["#F0FFF8", "#A8F0D2", "#7FD8E8"])
    public static let rainbow = Self(name: "Rainbow", stops: ["#FF5E5E", "#FFC14D", "#6FE36F", "#4DB8FF", "#C77DFF"])
    public static let ice = Self(name: "Ice", stops: ["#FFFFFF", "#BFE9FF", "#5EA8FF"])
    public static let fire = Self(name: "Fire", stops: ["#FFF1A8", "#FF9A2E", "#E8321E"])
    public static let sakura = Self(name: "Sakura", stops: ["#FFFFFF", "#FFC4DC", "#FF7FAF"])
    public static let gold = Self(name: "Gold", stops: ["#FFF6C8", "#FFD24A", "#C0841A"])
    public static let twilight = Self(name: "Twilight", stops: ["#FFB38A", "#B57BE0", "#4C63D2"])
    public static let emerald = Self(name: "Emerald", stops: ["#D6FFC9", "#45D68A", "#12A07A"])
    public static let crimson = Self(name: "Crimson", stops: ["#FFC2B8", "#F0415A", "#A81840"])
    public static let hologram = Self(name: "Hologram", stops: ["#A6F7FF", "#D9B8FF", "#FFC2EC", "#C2FFE0"])

    public static let builtIn = [sunset, neonCyber, pastelMint, rainbow, ice, fire, sakura, gold, twilight, emerald, crimson, hologram]
}

// MARK: - The colors of letters

extension KaraokeLineAnimator {
    /// The fill and the edges of one letter or band, as colors of `.ass`.
    struct Ink: Equatable {
        var sung: String
        var outline: String
        // 19n
        /// Before the syllable is sung. Nil for the usual second color.
        var next: String?
        /// Its place in a gradient that flows.
        var place: Double?
    }

    /// The colors at a place of the gradient. What it does not color stays as it is.
    func ink(at share: Double, _ look: Look) -> Ink? {
        guard let colors = look.colors else { return nil }
        guard let gradient = animation.gradient else { return Ink(sung: colors.sung, outline: colors.outline) }
        return ink(gradient, at: gradient.place(share), colors)
    }

    /// 19n: at a place that is turned around already.
    func ink(_ gradient: KaraokeGradientConfig, at place: Double, _ colors: (sung: String, next: String, outline: String, flash: String, flashOutline: String)) -> Ink {
        Ink(
            sung: gradient.target.hasFill ? gradient.fillColor(at: place) : colors.sung,
            outline: gradient.target.hasOutline ? gradient.outlineColor(at: place) : colors.outline,
            next: gradient.target.hasNext ? gradient.fillColor(at: place) : nil, place: gradient.flowSeconds == nil ? nil : place
        )
    }

    /// Where each letter of the line is in a gradient along it, from 0 to 1, for every character of every piece. Nil without one.
    func shares(_ pieces: [KaraokeLineLayout.Piece], rows: [CGRect]) -> [[Double]]? {
        guard let mode = animation.gradient?.mode, mode.isAlong else { return nil }
        let total = pieces.reduce(0) { $0 + $1.text.count { !$0.isWhitespace } }
        var number = 0
        return pieces.map { piece in
            let edges = piece.edges(isVertical: isVertical), letters = Array(piece.text), visible = letters.count { !$0.isWhitespace }
            var left = (isVertical ? piece.center.y : piece.center.x) - piece.length / 2, own = 0
            return zip(letters, edges).map { letter, edge in
                let middle = (left + edge) / 2
                left = edge
                guard !letter.isWhitespace else { return 0 }
                defer { (number, own) = (number + 1, own + 1) }
                switch mode {
                case .vertical, .perCharacterStep: return total > 1 ? Double(number) / Double(total - 1) : 0
                case .horizontalPerSyllable: return visible > 1 ? Double(own) / Double(visible - 1) : 0.5
                case .horizontalLine, .diagonal, .wave:
                    let row = rows.first { $0.insetBy(dx: -1, dy: -1).contains(piece.center) } ?? box
                    let (low, length) = isVertical ? (row.minY, row.height) : (row.minX, row.width)
                    return length > 0 ? min(1, max(0, (middle - low) / length)) : 0
                }
            }
        }
    }

    /// A syllable of one letter has no letters to divide the colors between, so it is cut into slices instead.
    static func needsSlices(_ animation: KaraokeAnimation, _ layout: KaraokeLineLayout) -> Bool {
        animation.gradient?.mode == .horizontalPerSyllable && layout.pieces.contains { $0.text.count == 1 }
    }

    /// The colors of every letter of a line in one event, and how wide each letter is. Nil without a gradient along it.
    /// - Parameter across: 19n: where the band of the event is in its row, from 0 to 1.
    func lineInks(_ layout: KaraokeLineLayout, _ look: Look, across: Double = 0.5) -> (inks: [Ink], widths: [Double])? {
        guard look.colors != nil, let shares = shares(layout.pieces, rows: layout.rows) else { return nil }
        var inks: [Ink] = [], widths: [Double] = []
        for (piece, shares) in zip(layout.pieces, shares) {
            var left = (isVertical ? piece.center.y : piece.center.x) - piece.length / 2
            for ((letter, edge), share) in zip(zip(piece.text, piece.edges(isVertical: isVertical)), shares) {
                if !letter.isWhitespace, let ink = ink(at: animation.gradient?.mode.place(share, across) ?? share, look) {
                    inks.append(ink)
                    widths.append(edge - left)
                }
                left = edge
            }
        }
        return (Self.distinct(inks), widths)
    }

    /// The colors of every character of a text with a place of its own.
    /// - Parameter across: 19n: where the band of the event is in its row, from 0 to 1.
    func letterInks(of cell: Cell, _ shot: Shot, look: Look, across: Double = 0.5) -> [Ink]? {
        guard look.colors != nil, !shot.stroke.isSolid, let gradient = animation.gradient, shows(gradient, shot),
              let shares = cell.shares, shares.count == cell.text.count, slices(cell, shot, look: look).isEmpty else { return nil }
        return Self.distinct(shares.compactMap { ink(at: gradient.mode.place($0, across), look) })
    }

    /// 19n: whether anything of a gradient can be seen in an event.
    func shows(_ gradient: KaraokeGradientConfig, _ shot: Shot) -> Bool {
        gradient.target.hasOutline || !shot.isNext && gradient.target.hasFill || shot.showsNext && gradient.target.hasNext
    }

    /// How wide the characters of a text are, as shares of a sweep.
    func widths(of cell: Cell) -> [Double] {
        guard cell.reach.edges.count == cell.text.count, let first = cell.reach.edges.first else { return cell.text.map { _ in 1 } }
        let start = cell.text == cell.piece.text ? (isVertical ? cell.center.y : cell.center.x) - cell.piece.length / 2 : first - 1
        return zip([start] + cell.reach.edges, cell.reach.edges).map { max(0, $1 - $0) }
    }

    /// Letters with colors of their own, as they are written into an event. Each color starts a new part of the text, so the time of a
    /// sweep is divided between the letters. Without a sweep all of them light up together: only the last one has the time.
    ///
    /// - Parameters:
    ///   - inks: The tags of each letter.
    ///   - cs: How long the syllable is sung. Nil for a text that is not sung in this event.
    ///   - tag: `\k`, `\kf` or `\ko`.
    func letters(_ text: String, _ inks: [String], widths: [Double], cs: Int?, tag: String, escape: (String) -> String) -> String {
        let characters = Array(text), visible = characters.indices.filter { !characters[$0].isWhitespace }
        guard let last = visible.last, inks.count == characters.count else { return (cs.map { "{\(tag)\($0)}" } ?? "") + escape(text) }
        let whole = visible.reduce(0) { $0 + widths[$1] }
        var result = "", gone = 0.0, sung = 0
        for place in characters.indices {
            guard !characters[place].isWhitespace else {
                result += escape(String(characters[place]))
                continue
            }
            var time = ""
            if let cs {
                gone += widths[place]
                let end = place == last ? cs : tag != KaraokeTagStyle.kf.tag ? 0 : whole > 0 ? Int((Double(cs) * gone / whole).rounded()) : 0
                time = "\(tag)\(max(0, end - sung))"
                sung = max(sung, end)
            }
            result += "{\(time)\(inks[place])}\(escape(String(characters[place])))"
        }
        return result
    }

    /// Two letters with the same color are one part of the text for a player, and the second one would then not have a time of its own.
    static func distinct(_ inks: [Ink]) -> [Ink] {
        var last: Ink?
        return inks.map { ink in
            var own = ink
            if own == last, let blue = Int(own.sung.dropFirst(2).prefix(2), radix: 16) {
                own.sung = "&H" + String(format: "%02X", blue > 0 ? blue - 1 : 1) + own.sung.dropFirst(4)
            }
            last = own
            return own
        }
    }
}
